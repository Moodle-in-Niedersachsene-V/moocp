// Der Zugang zu Moodle über HTTP, mit der Sitzung der Lehrkraft.
//
// Drei Dinge passieren hier und nirgends sonst:
//
//  1. Anmelden mit den Zugangsdaten, die die Lehrkraft in der App eingegeben
//     hat. Sie liegen nur im Arbeitsspeicher und nur, solange die App läuft;
//     sie werden nie gespeichert, nie protokolliert und nie an MCP gegeben.
//  2. Jede Anfrage prüfen, bevor sie rausgeht -- auch jedes Umleitungsziel:
//     zuerst gegen die Sperrliste (sperrliste.dart), dann gegen die
//     Positivliste. Geprüft werden Methode, Pfad, Parameter und bei
//     Schreibvorgängen die Formularwerte (etwa: ist es das Formular eines
//     Typs, den die App kennt?). Welche Kurse die Sitzung bearbeiten darf,
//     entscheidet Moodle selbst -- die App darf genau, was die Lehrkraft darf.
//     Was nicht auf der Liste steht, wird nicht angefragt. Das ist die Grenze,
//     die im Skill bisher nur beschrieben war; hier ist sie erzwungen.
//     Welche Listen gelten und wie die Zeile im Protokoll lautet, bestimmt der
//     Aufrufer der Anfrage ([Aufrufer]); den Download eingeschlossen, geht
//     jede Anfrage dafür durch dieselben zwei Stellen.
//  3. Eine abgelaufene Sitzung erkennen (Umleitung auf die Anmeldeseite),
//     genau einmal neu anmelden. Lesen wird wiederholt; Schreiben meldet
//     SitzungAbgelaufen, und das Werkzeug baut den ganzen Vorgang neu auf.
//     Schlägt die Neuanmeldung fehl, werden die Zugangsdaten verworfen --
//     keine Schleife, denn Moodle sperrt Konten nach mehreren Fehlversuchen.
//     Nur wenn Moodle schon vor dem Senden des Passworts nicht erreichbar
//     war, bleiben sie: Das ist kein Fehlversuch, und die nächste Anfrage
//     versucht es wieder (etwa nach dem Aufwachen aus dem Standby).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:html/parser.dart' as html_parser;
import 'package:meta/meta.dart' show visibleForTesting;

import '../freigabe.dart' show Freigaben;
import '../protokoll.dart';
import '../einstellungen_ort.dart';
import 'package:path/path.dart' as p;
import '../testschalter.dart';
import 'anmelde_browser.dart' show AnmeldeBrowserStarter;
import 'antwortgrenze.dart';
import 'anmeldeseite.dart';
import 'browserliste.dart';
import 'instanzadresse.dart';
import 'wiederherstellung_regeln.dart';
import 'positivliste/dienste.dart' as moodle_dienste;
import 'positivliste/kursbadges.dart';
import 'positivliste/namenssperre.dart' as namenssperre;
import 'positivliste/positivliste.dart';
import 'formular.dart' show wieBrowser;
import 'moodle_antwort.dart';
import 'sperrliste.dart';
import 'sitzungs_waechter.dart';
import 'sso_anmeldung.dart';
import 'theme_stylesheet.dart';
import 'formular_kontrolle.dart';

export 'moodle_antwort.dart';
export 'theme_stylesheet.dart' show themeStylesheetIn;

/// Die Prüfung einer übernommenen Sitzung ([MoodleZugang._ssoPruefen]) hat
/// eindeutig ergeben, dass sie nicht angemeldet ist: Formular, Gast oder eine
/// Umleitung (#638).
class _SitzungNichtAngenommen extends MoodleFehler {
  _SitzungNichtAngenommen(super.meldung);
}

/// Gründe, die die Oberfläche beim Ablauf einer SSO-Sitzung nennt.
const _ssoAblaufGrund =
    'Moodle hat die Sitzung beendet, zum Beispiel weil die Sitzungszeit um ist oder der Rechner geschlafen hat.';
const _ssoAblaufGrundKurz = 'Moodle hat die Sitzung beendet, zum Beispiel weil der Rechner geschlafen hat.';

/// Die Namen der angemeldeten Person aus der Anmeldezeile einer Seite: der
/// Text jedes Links auf `/user/profile.php` im Element mit der Klasse
/// `logininfo` („Sie sind angemeldet als …“; bei „Anmelden als“ beide
/// Namen). Die Zeile setzt `core_renderer::login_info` in jede Seite mit
/// Standardlayout; im Theme Boost steht sie im Fuß. Der Text der Anmeldezeile
/// selbst hängt an der Sprache, der Link nicht; deshalb nur er. Ohne
/// Anmeldezeile leer. Gemessen ist der Aufbau nicht an einer Instanz: Findet
/// sich der Name nicht, bleibt die Liste leer, und für ein Plugin gilt dann nur,
/// dass es von einer Seite nur den Hauptbereich bekommt (E36).
List<String> lehrkraftNamenIn(String html) {
  if (!html.contains('logininfo')) return const [];
  final namen = <String>[];
  for (final m in RegExp(r'''<div\b[^>]*\bclass\s*=\s*["'][^"']*\blogininfo\b[^"']*["'][^>]*>''', caseSensitive: false)
      .allMatches(html)) {
    final ende = html.indexOf(RegExp('</div', caseSensitive: false), m.end);
    if (ende < 0) continue;
    for (final a in html_parser.parseFragment(html.substring(m.end, ende)).querySelectorAll('a[href]')) {
      final u = Uri.tryParse(a.attributes['href'] ?? '');
      if (u == null || !u.path.endsWith('/user/profile.php')) continue;
      final n = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (n.isNotEmpty && !namen.contains(n)) namen.add(n);
    }
  }
  return namen;
}

/// Die eingebauten Werkzeuge der App: Sperrliste (sperrliste.dart) und
/// Positivliste dieses Zugangs; im Protokoll stehen Methode, Pfad und Query
/// (ohne sesskey), bei gesperrten Anfragen nur die Namen der Parameter.
/// Basis für rollengebundene Aufrufer der Fach-Clients (Kursbadges,
/// Gruppenüberschreibungen).
class EingebauterAufrufer extends Aufrufer {
  EingebauterAufrufer(this.zugang);

  final MoodleZugang zugang;

  @override
  String? gesperrtDurch(Uri uri) => sperrregel(uri);

  @override
  bool erlaubt(
    String methode,
    Uri uri,
    Felder? formular,
    String? rumpf,
    Anhang? anhang,
  ) => zugang.erlaubt(methode, uri, formular, rumpf, anhang);

  // Parameterwerte gehören nicht ins Protokoll: studentid=45 wäre genau das
  // Datum, um das es geht.
  @override
  String sperrzeile(String methode, Uri uri, String regel) =>
      'Datenschutz-Sperre: $methode ${adresseOhneWerte(uri)} (Regel $regel)';

  // Zur Fehlersuche die NAMEN der Parameter und Felder, nie ihre Werte.
  @override
  String ablehnzeile(String methode, Uri uri, Felder? formular) =>
      'Gesperrt: $methode ${adresseOhneWerte(uri)}'
      '${formular == null ? '' : ' (Felder: ${formular.map((e) => e.key).toSet().join(', ')})'}'
      '${formular == null || !const {'/backup/restore.php', '/group/assign.php'}.contains(uri.path) ? '' : ' (Wertformen: ${formular.map((e) => '${e.key}=${MoodleZugang._wertform(e.value)}').join(', ')})'}';

  @override
  String anfragezeile(String methode, Uri uri, Anhang? anhang) =>
      '$methode ${uri.path}${MoodleZugang.querySicher(uri)}'
      '${anhang != null ? " (${anhang.dateiname})" : ""}';
}

/// `voraussetzungen_setzen`: dieselben Listen und Protokollzeilen wie
/// [EingebauterAufrufer], dazu die Regel für das Speichern der Voraussetzungen
/// an jeder Aktivität. Privat, damit niemand sonst ihn benutzt.
class _Voraussetzungen extends EingebauterAufrufer {
  _Voraussetzungen(super.zugang);

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      super.erlaubt(methode, uri, formular, rumpf, anhang) ||
      rumpf == null && anhang == null && zugang.erlaubtFuerVoraussetzungen(methode, uri, formular);
}

/// Die App selbst, wenn sie für die Datenschutzprüfung die Namen der Teilnehmenden
/// eines Kurses liest (E36, [MoodleZugang.teilnehmendenseiteLesen]). Nur
/// dieser Aufrufer kommt an der Sperrliste vorbei zur Teilnehmendenseite, und
/// nur in der einen Form, die [sperrregelFuerNamenssperre] durchlässt; die
/// Positivliste hat dafür eine eigene Regel ([Erlaubt.nurNamenssperre]), die
/// für keinen anderen Aufrufer gilt. Privat, damit niemand sonst ihn benutzt.
/// Im Protokoll nur Methode, Pfad und die Namen der Parameter.
class _Namenssperre extends Aufrufer {
  _Namenssperre(this._zugang);

  final MoodleZugang _zugang;

  static const _wer = 'Datenschutzprüfung, Namen der Teilnehmenden';

  @override
  String? gesperrtDurch(Uri uri) => sperrregelFuerNamenssperre(uri);

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      methode == 'GET' &&
      formular == null &&
      rumpf == null &&
      anhang == null &&
      _zugang.erlaubtFuerNamenssperre(uri);

  @override
  String sperrzeile(String methode, Uri uri, String regel) =>
      '$_wer: Datenschutz-Sperre: $methode ${adresseOhneWerte(uri)} (Regel $regel)';

  @override
  String ablehnzeile(String methode, Uri uri, Felder? formular) =>
      '$_wer: Gesperrt: $methode ${adresseOhneWerte(uri)}';

  @override
  String anfragezeile(String methode, Uri uri, Anhang? anhang) => '$_wer: $methode ${adresseOhneWerte(uri)}';
}

class MoodleZugang implements PositivStand {
  MoodleZugang(this.protokoll, {String? schreibvorgaengeOrdner})
      : schreibvorgaengeOrdner = schreibvorgaengeOrdner ?? p.join(einstellungenOrdner, 'schreibvorgaenge');

  /// Dauerhafte Prüfsummen offener Schreibvorgänge, außerhalb des Arbeitsordners.
  final String schreibvorgaengeOrdner;

  /// Zeitgrenzen: Aufbau der Verbindung, und bis die Antwort vollständig da
  /// ist. Ohne sie kann eine hängende Anfrage ein Werkzeug beliebig lange
  /// blockieren.
  ///
  /// Moodle sperrt die Sitzung, solange eine Anfrage läuft; jede weitere
  /// Anfrage derselben Sitzung wartet dahinter (gemessen in den
  /// Browser-Skills: 50 ms wurden zu über 45 s, weil ein nicht abgewarteter
  /// Aufruf die Sperre hielt). Deshalb wird hier jede Anfrage abgewartet --
  /// nie eine abschicken und liegen lassen.
  static const Duration verbindungsgrenze = Duration(seconds: 20);
  static const Duration antwortgrenze = Duration(minutes: 2);

  /// Ab dieser Dauer nennt das Protokoll bei einer Anfrage Dauer und Größe
  /// der Antwort; schnellere Anfragen bleiben unverändert.
  static const Duration langsamAbStandard = Duration(seconds: 5);

  // Nur der Testbau ändert die Fristen ([fuerTest]); sonst gelten die
  // Standardwerte.
  Duration _antwortgrenze = antwortgrenze;
  Duration _langsamAb = langsamAbStandard;

  /// Stellt die [_antwortgrenze] jeder Anfrage (antwortgrenze.dart); die
  /// Vorgabe ist die Uhr des Rechners. Nur der Testbau setzt einen eigenen
  /// ([fuerTest]), der die Grenze ablaufen lässt, wenn der Test es sagt.
  Timer Function(Duration dauer, void Function() ausloesen) _antwortTimer = Timer.new;

  final Protokoll protokoll;

  /// Nur die Form eines Werts für die Fehlersuche (nie der Wert): Zahl, Hex32, Text
  /// aus Buchstaben und Unterstrichen, sonst gemischt, jeweils mit Länge.
  static String _wertform(String v) {
    final art = v.isEmpty
        ? 'leer'
        : RegExp(r'^\d+$').hasMatch(v)
        ? 'Zahl'
        : RegExp(r'^[0-9a-f]{32}$').hasMatch(v)
        ? 'Hex32'
        : RegExp(r'^[A-Za-z_]+$').hasMatch(v)
        ? 'Text'
        : 'gemischt';
    return '$art(${v.length})';
  }

  // Die Aufzählungen stehen bei ihren Regeln (positivliste/); hier die Namen,
  // unter denen Werkzeuge und Oberfläche sie kennen.
  static const Set<String> schreibendeDienste = moodle_dienste.schreibendeDienste;
  static const Set<String> kursAktionen = moodle_dienste.kursAktionen;
  static const Set<String> dynamischeFormulare = moodle_dienste.dynamischeFormulare;

  /// Die Moodle-AJAX-Dienste, die aufgerufen werden dürfen (positivliste/dienste.dart).
  Map<String, bool Function(Map a)> get dienste => moodle_dienste.dienste(this);

  /// Die eigene Nutzer-ID, mitgelesen aus M.cfg. Dienste, die eine userid
  /// nehmen, dürfen nur mit dieser aufgerufen werden.
  int? _eigeneId;
  @override
  int? get eigeneId => _eigeneId;

  /// Die Aktivitäten, die die App seit der Anmeldung verborgen angelegt hat
  /// (aktivitaet_anlegen). Solange eine davon verborgen ist, gehört sie noch
  /// der Arbeitssitzung: Sie zu füllen fragt erst bei „alle", wie das Anlegen
  /// selbst ([fuellenAb] in kurs.dart). Nur im Speicher -- ein Neustart oder
  /// eine neue Anmeldung vergisst sie, dann fragt die App wieder ab „mittel".
  /// Kopien kommen nicht hinein: Bei ihnen ist der Zeilenvergleich zum
  /// Original der Sinn der Freigabe.
  final Set<int> selbstAngelegt = {};

  /// Die Aktivitäten, die die App seit der Anmeldung sichtbar geschaltet hat:
  /// Lernende konnten sie bearbeiten, auch wenn sie wieder verborgen ist
  /// (scorm_schutz.dart, lesson_change.dart).
  final Set<int> gezeigt = {};

  /// Die Aktivitäten, die `sichtbarkeit_setzen` verborgen hat, während sie „verfügbar
  /// ohne Link" waren. Verbergen hebt den Zustand in Moodle auf, und auch das
  /// Sichtbarmachen bringt ihn nicht zurück; beim nächsten Sichtbarmachen stellt die App ihn
  /// deshalb wieder her. Nur im Speicher und je Sitzung, wie [selbstAngelegt]: Ein
  /// Neustart oder eine neue Anmeldung vergisst ihn, dann macht die App sichtbar, ohne den
  /// Zustand zu kennen, und sagt das.
  final Set<int> ohneLinkVorherVerborgen = {};

  /// Je Buchkapitel, das `buchkapitel_sichtbarkeit_setzen` verborgen hat, die
  /// Unterkapitel, die davor schon einzeln verborgen waren. Moodle kennt das
  /// danach nicht mehr; beim nächsten Zeigen verbirgt die App sie wieder. Nur
  /// im Speicher und je Sitzung, wie [ohneLinkVorherVerborgen].
  final Map<int, Set<int>> unterkapitelVorherVerborgen = {};

  /// Die Kontextnummern, deren Filter `filter_setzen` schreiben darf: nur die
  /// eines Kurses oder einer Aktivität, die kursfilter.dart selbst aus Moodle
  /// ermittelt hat (M.cfg.contextid). Kursbereich, Website und der Kontext einer
  /// Fragensammlung kommen nie hinein. Nur im Speicher und je Sitzung.
  @override
  final Set<String> filterKontexte = {};

  /// Context numbers of courses whose letter steps `notenstufen_lesen` and
  /// `notenstufen_setzen` may read and save: only those letter_steps.dart took
  /// from Moodle itself (M.cfg.contextid of a section). Website and course
  /// category never get in. In memory only, per session.
  @override
  final Set<String> letterContexts = {};

  /// Completion progress blocks course_blocks.dart found on the course page.
  /// Only their settings form and their removal are open. In memory only, per
  /// session.
  @override
  final Set<({int course, int block})> courseBlocks = {};

  /// The only fields of a post that leave [_dienst].
  static const _postFields = ['id', 'discussionid', 'parentid', 'subject', 'message', 'messageformat'];

  static Map<String, Object?> _postOnly(Map<Object?, Object?> post) =>
      {for (final key in _postFields) key: post[key]};

  /// Die Positivliste dieses Zugangs ([moodlePositivliste]).
  List<Erlaubt> get positivliste => moodlePositivliste(this);

  /// Prüft eine Anfrage gegen die Positivliste, ohne sie zu senden.
  bool erlaubt(
    String methode,
    Uri uri, [
    Felder? formular,
    String? rumpf,
    Anhang? anhang,
  ]) =>
      istErlaubt(positivliste, methode, uri, formular, rumpf, anhang);

  /// Ob eine Regel der Positivliste, die nur liest ([Erlaubt.lesend]), ein GET
  /// auf [uri] erlaubt. Das ist die Positivliste eines Plugins (E36): dieselben
  /// Regeln wie für die eingebauten Werkzeuge, ohne die Schritte von
  /// Schreibvorgängen.
  bool erlaubtZumLesen(Uri uri) => istZumLesenErlaubt(positivliste, uri);

  /// Ob die Regel für `voraussetzungen_setzen` ([Erlaubt.nurVoraussetzungen])
  /// dieses Speichern erlaubt. Nur dessen Aufrufer fragt das.
  bool erlaubtFuerVoraussetzungen(String methode, Uri uri, Felder? formular) =>
      istFuerVoraussetzungenErlaubt(positivliste, methode, uri, formular);

  late final Aufrufer _voraussetzungen = _Voraussetzungen(this);

  /// Speichert wie [senden] das Formular einer Aktivität für
  /// `voraussetzungen_setzen`: auch für Arten, deren übrige Einstellungen die App
  /// nicht ändert.
  Future<Antwort> voraussetzungenSpeichern(String pfad, Felder formular, {Set<String>? aendert}) async {
    _pruefeAngemeldet();
    await _vorDemSpeichern(pfad, formular, aendert);
    final r = await _roh('POST', _adresse(pfad), formular: formular, aufrufer: _voraussetzungen);
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// Ob eine Regel für die eine Gruppenüberschreibung [id]
  /// ([Erlaubt.nurGruppenueberschreibung]) diese Anfrage erlaubt: die Nummer in
  /// der Adresse oder, beim Löschen, im Formular muss [id] sein. Nur deren
  /// Aufrufer fragt das.
  bool erlaubtFuerGruppenueberschreibung(String methode, Uri uri, Felder? formular, int id) =>
      istFuerGruppenueberschreibungErlaubt(positivliste, methode, uri, formular, id);

  /// [kursbadgeErlaubt] (positivliste/kursbadges.dart). Only the caller for
  /// course badges asks.
  bool erlaubtFuerKursbadge(String methode, Uri uri,
      {int? badge,
      int? course,
      Set<int> otherBadges = const {},
      int? newBadgeCourse,
      Set<int> related = const {},
      BadgeRemoval? removal,
      Felder? formular,
      String? rumpf}) =>
      kursbadgeErlaubt(methode, uri,
          badge: badge,
          course: course,
          otherBadges: otherBadges,
          newBadgeCourse: newBadgeCourse,
          related: related,
          removal: removal,
          formular: formular,
          rumpf: rumpf);

  /// Ob die Regel für die Datenschutzprüfung ([Erlaubt.nurNamenssperre]) ein GET
  /// auf [uri] erlaubt. Nur der Aufrufer der Datenschutzprüfung fragt das.
  bool erlaubtFuerNamenssperre(Uri uri) => istFuerNamenssperreErlaubt(positivliste, uri);

  static const teilnehmendeHoechstens = namenssperre.teilnehmendeHoechstens;

  /// Höchstens so viele Bytes liest die App von der Teilnehmendenseite; bei
  /// [teilnehmendeHoechstens] Zeilen ist sie weit kleiner.
  static const teilnehmendenseiteHoechstens = 64 * 1024 * 1024;

  late final Aufrufer _namenssperre = _Namenssperre(this);

  /// Liest die Teilnehmendenseite des Kurses [kurs] für die Datenschutzprüfung
  /// (E36), mit der Sitzung dieses Zugangs: `/user/index.php` mit der
  /// Kursnummer, der Seitengröße [teilnehmendeHoechstens] und leerem Filter
  /// nach Anfangsbuchstaben. Nur diese eine Adresse; jedes Umleitungsziel
  /// prüft derselbe Aufrufer, und was nicht genau diese Adresse ist, sperrt
  /// er. Der Inhalt trägt die Namen von Personen: Er geht nur an die Auswertung
  /// in teilnehmende.dart, die daraus die Namen der Prüfungen macht, und in
  /// kein Protokoll, keine Datei, keine Antwort.
  Future<Antwort> teilnehmendenseiteLesen(int kurs) async {
    _pruefeAngemeldet();
    return _lesen(
      _adresse('/user/index.php?id=$kurs&perpage=$teilnehmendeHoechstens&tifirst=&tilast='),
      _namenssperre,
      hoechstens: teilnehmendenseiteHoechstens,
    );
  }

  /// Die Instanzadresse (E40): die eingegebene, bereinigte Adresse
  /// ([Instanzadresse.ausAnmeldung]), bei der Anmeldung mit Passwort wie im
  /// Browser. [_anmeldeseiteGeprueft] sagt, ob die Anmeldeseite unter ihr
  /// geprüft ist: mit Passwort vor dem Senden ([_anmeldeseiteFuerPasswort]), im
  /// Browser an der übernommenen Sitzung ([_ssoPruefen]).
  Instanzadresse? _instanz;
  bool _anmeldeseiteGeprueft = false;

  /// Die Instanzadresse, zu der ein gespeichertes Passwort gehört
  /// (anmeldedaten.dart, [anmelden]); null bei einem eingetippten. Ist die
  /// Instanzadresse des Profils eine andere, geht das Passwort nicht hinaus (E40).
  Instanzadresse? _erwarteteInstanzadresse;
  String? _benutzer;
  String? _passwort;
  final Map<String, String> _cookies = {};
  bool _angemeldet = false;
  Completer<void>? _anmeldungLaeuft;

  /// Die Sitzung stammt aus einer SSO-Anmeldung im Browser (E41): kein Passwort,
  /// keine stille Neuanmeldung, Abmelden auch in Moodle.
  bool _sso = false;
  bool get ssoSitzung => _sso;

  /// Der Haken „Anmeldung aufrechterhalten“ des Profils (E41). Der Wächter liest
  /// ihn bei jedem Schritt; ohne Haken fragt er die Lehrkraft vor dem Ablauf
  /// ([ssoWarnung]), mit Haken verlängert er selbst.
  bool ssoAufrechterhalten = false;

  /// Sagt der Oberfläche, was von der SSO-Sitzung zu speichern ist (E41): den
  /// neuen Stand, oder null zum Löschen. Gerufen wird es sofort im Moment der
  /// Änderung, damit ein späteres Löschen nie von einem früheren Speichern
  /// überholt wird. Der Stand enthält Cookies: nie protokollieren.
  void Function(SsoStand? stand)? ssoStandGeaendert;

  /// Die Sitzung wird gerade beendet: nichts mehr speichern.
  bool _sitzungEndet = false;

  /// Die gespeicherte Sitzung ist noch nicht bestätigt
  /// ([ssoWiederherstellen]).
  bool _sitzungWirdGeprueft = false;

  /// Zählt [abmelden]: Eine Antwort aus einer beendeten Sitzung ändert nichts
  /// mehr.
  int _abmeldungen = 0;

  int _anmeldungen = 0;

  /// Ändert sich mit jedem Anmeldeversuch und jedem Abmelden: Wer vorher
  /// gewartet hat, sieht daran, dass er überholt ist.
  int get anmeldeStand => _anmeldungen + _abmeldungen;

  /// Der Haken wurde gesetzt oder weggenommen.
  void ssoAufrechterhaltenAendern(bool an) {
    ssoAufrechterhalten = an;
    if (an) {
      _ssoStandMelden();
    } else {
      ssoStandGeaendert?.call(null);
    }
  }

  void _ssoStandMelden() {
    if (!ssoAufrechterhalten || !_sso || !angemeldet || _sitzungEndet || _cookies.isEmpty) return;
    ssoStandGeaendert?.call((instanzadresse: _instanz!.anzeige, cookies: Map.of(_cookies)));
  }

  /// Fragt die Lehrkraft kurz vor dem Ablauf, ob sie weiterarbeitet (wahr =
  /// „Weiterarbeiten“). Der zweite Wert erfüllt sich, wenn die Frage
  /// gegenstandslos ist; der Dialog schließt sich dann. Ohne Antwort-Weg
  /// (null) wird nur gewartet.
  Future<bool> Function(Duration verbleibend, Future<void> abbruch)? ssoWarnung;

  /// Moodle hat bei der stillen Neuanmeldung das Passwort abgelehnt (E7). Die
  /// Oberfläche, der das Profil gehört, verwirft dann das gespeicherte Passwort,
  /// wenn es noch genau dieses ist (Anmeldedaten.passwortVerwerfenWennGleich):
  /// Sonst versuchte der nächste Start es wieder. Bekommt den gesendeten
  /// Benutzernamen, das Passwort und die Instanzadresse
  /// ([Instanzadresse.anzeige]); nichts davon geht ins Protokoll.
  Future<void> Function(String benutzer, String passwort, String instanzadresse)? neuanmeldungAbgelehnt;

  /// Sagt der Oberfläche, dass die SSO-Sitzung abgelaufen ist (einmal je
  /// Ablauf, auch bei mehreren wartenden Aufrufen), mit dem Grund. [erledigt]
  /// erfüllt sich, wenn die Lehrkraft sich neu angemeldet hat, abgemeldet wurde
  /// oder die Lage sich sonst erledigt hat: Der Dialog schließt sich dann. Die
  /// Oberfläche öffnet den Browser nie selbst, nur nach dem Klick der Lehrkraft.
  ///
  /// Der Rückgabewert erfüllt sich, wenn der Dialog zu ist (beantwortet,
  /// verworfen oder geschlossen). Ist er zu, die Sitzung aber noch abgelaufen,
  /// holt der nächste Aufruf, der die Sitzung braucht, den Hinweis noch einmal
  /// (ein „Später“ der Lehrkraft gilt nicht für immer).
  Future<void> Function(String grund, Future<void> erledigt)? ssoAbgelaufenHinweis;

  /// Ob der Dialog zum Ablauf gerade offen ist ([ssoAbgelaufenHinweis]).
  bool _hinweisOffen = false;

  /// Wie lange ein Werkzeugaufruf auf die neue Anmeldung wartet: fünf Minuten,
  /// weniger als das Zeitlimit der KI-Werkzeuge (E21). Nur Tests ändern sie.
  @visibleForTesting
  Duration ssoWartefrist = const Duration(minutes: 5);

  /// Die Uhr dieses Zugangs; Tests stellen sie vor.
  @visibleForTesting
  TimerFabrik timerFabrik = Timer.new;

  SitzungsWaechter? _waechter;

  /// Gesetzt, solange die SSO-Sitzung abgelaufen ist und die Neuanmeldung der
  /// Lehrkraft aussteht. Wartende Aufrufe hängen daran ([_ssoNeuAnmelden]).
  Completer<void>? _ssoErneuerung;

  /// Nur gesetzt von [fuerTest]: Die Instanz ist eine lokale Testadresse mit
  /// http. Sonst gilt überall https.
  bool _testInstanz = false;

  /// Der Aufrufer jeder Anfrage dieses Zugangs ([Aufrufer]).
  late final Aufrufer _werkzeuge = EingebauterAufrufer(this);

  /// Ein Zugang gegen eine lokale Testinstanz (Test-Doppel auf 127.0.0.1), mit
  /// derselben Anmeldung wie [anmelden], aber ohne die https-Pflicht. Der
  /// einzige Weg, http zu erlauben; die Prüfung vor dem Senden lässt http nur
  /// für genau diese Adresse und diesen Port zu ([Instanzadresse.relativ]).
  /// [basis] darf einen Basispfad tragen und wird wie bei [anmelden] bereinigt.
  /// Mit [anmeldeseiteVorPruefen] prüft die Anmeldung die Anmeldeseite wie
  /// [anmelden] ([_anmeldeseiteFuerPasswort]); ohne gilt sie als geprüft.
  /// [erwarteteInstanzadresse] wie bei [anmelden], hier auch mit http.
  ///
  /// Ohne den Bauschalter des Testbetriebs (testschalter.dart) wirft die Methode,
  /// bevor etwas geschieht -- im Release-Bau ohnehin, im Debug-Bau der
  /// Lehrkraft auch.
  @visibleForTesting
  static Future<MoodleZugang> fuerTest(
    Protokoll protokoll,
    Uri basis, {
    required String benutzer,
    required String passwort,
    String? schreibvorgaengeOrdner,
    Duration? antwortfrist,
    Duration? langsamAb,
    Timer Function(Duration dauer, void Function() ausloesen)? antwortTimer,
    bool anmeldeseiteVorPruefen = false,
    String? erwarteteInstanzadresse,
  }) async {
    if (!testbetriebAktiv) throw StateError('Testzugang nur im Testbau verfügbar.');
    final instanz = Instanzadresse.ausAnmeldung('$basis', http: true);
    if (basis.scheme != 'http' || basis.host != '127.0.0.1' || instanz == null) {
      throw ArgumentError('Testzugang nur über http://127.0.0.1.');
    }
    final z = MoodleZugang(protokoll, schreibvorgaengeOrdner: schreibvorgaengeOrdner ??
        p.join(Directory.systemTemp.path, 'moocp-test-schreibvorgaenge', '${basis.port}-${Random.secure().nextInt(1 << 32)}'));
    z._testInstanz = true;
    if (antwortfrist != null) z._antwortgrenze = antwortfrist;
    if (langsamAb != null) z._langsamAb = langsamAb;
    if (antwortTimer != null) z._antwortTimer = antwortTimer;
    z._instanz = instanz;
    z._anmeldeseiteGeprueft = !anmeldeseiteVorPruefen;
    z._erwarteteInstanzadresse = erwarteteInstanzadresse == null
        ? null
        : Instanzadresse.ausEingabe(erwarteteInstanzadresse, http: true) ??
            (throw ArgumentError('erwarteteInstanzadresse ist keine Instanzadresse.'));
    z._benutzer = benutzer;
    z._passwort = passwort;
    await z._anmelden();
    return z;
  }

  /// Wie [fuerTest], aber ohne Anmeldung: für die Erkennung der Anmeldeart
  /// ([anmeldeseiteLesen]) gegen ein Fake-Moodle.
  static MoodleZugang fuerTestOhneAnmeldung(Protokoll protokoll, Uri basis, {String? schreibvorgaengeOrdner}) {
    if (!testbetriebAktiv) throw StateError('Testzugang nur im Testbau verfügbar.');
    if (basis.scheme != 'http' || basis.host != '127.0.0.1') {
      throw ArgumentError('Testzugang nur über http://127.0.0.1.');
    }
    return MoodleZugang(protokoll, schreibvorgaengeOrdner: schreibvorgaengeOrdner ?? p.join(Directory.systemTemp.path, 'moocp-test-schreibvorgaenge', 'ohne-anmeldung'))
      .._testInstanz = true
      .._instanz = Instanzadresse.ausEingabe('$basis', http: true)!
      .._anmeldeseiteGeprueft = true;
  }

  /// Der sesskey der Sitzung, mitgelesen aus jeder HTML-Antwort (M.cfg).
  String? _sesskey;

  /// Der sesskey, soweit er schon bekannt ist, ohne eine Anfrage; null sonst.
  /// Nur, um ihn aus einer Antwort an ein Plugin zu entfernen
  /// (plugin/moodle_lesen.dart): Ein Plugin bekommt ihn auf keinem Weg.
  String? get sesskeyBekannt => _sesskey;

  /// Der Name der angemeldeten Lehrkraft, mitgelesen aus der ersten Seite mit
  /// der Anmeldezeile ([lehrkraftNamenIn]); bei „Anmelden als“ beide Namen.
  /// Nur im Arbeitsspeicher, bis zum Abmelden, und nur für die Datenschutzprüfung
  /// der Plugins (E36, plugin/app_adresse.dart): nie in Protokoll, Datei,
  /// `status` oder einer Antwort.
  final Set<String> _lehrkraft = {};

  /// Siehe [_lehrkraft]; leer, solange keine Seite mit der Anmeldezeile
  /// gelesen ist.
  List<String> get lehrkraftNamen => List.unmodifiable(_lehrkraft);

  /// Hörer, die nach einer erfolgreichen Anmeldung benachrichtigt werden
  /// (etwa um Plugins über `notifications/moocp/profil` zu informieren, E42).
  final _anmeldeHoerer = <void Function()>[];

  /// Meldet [h] für jede erfolgreiche Anmeldung an, bis er entfernt wird.
  void anmeldeHoererHinzufuegen(void Function() h) {
    if (!_anmeldeHoerer.contains(h)) _anmeldeHoerer.add(h);
  }

  /// Entfernt einen zuvor angemeldeten Anmelde-Hörer.
  void anmeldeHoererEntfernen(void Function() h) => _anmeldeHoerer.remove(h);

  void _anmeldungMelden() {
    for (final h in List.of(_anmeldeHoerer)) {
      h();
    }
  }

  /// Called after a silent new login with the stored password (the account
  /// rights are checked again, #328). Not a sign-in by the teacher, so the
  /// listeners above are not called.
  void Function()? sessionRenewed;

  /// Hörer, die beim endgültigen Abmelden benachrichtigt werden (etwa um
  /// Plugin-Sitzungen dieses Profils sofort zu beenden).
  final _abmeldeHoerer = <void Function()>[];

  /// Meldet [h] für jedes endgültige Abmelden an, bis er entfernt wird.
  void abmeldeHoererHinzufuegen(void Function() h) {
    if (!_abmeldeHoerer.contains(h)) _abmeldeHoerer.add(h);
  }

  /// Entfernt einen zuvor angemeldeten Abmelde-Hörer.
  void abmeldeHoererEntfernen(void Function() h) => _abmeldeHoerer.remove(h);

  /// Angemeldet und die Sitzung gilt. Während eine SSO-Sitzung abgelaufen ist
  /// und die Neuanmeldung der Lehrkraft aussteht, ist es falsch (die
  /// Oberfläche bietet dann die Anmeldung an).
  bool get angemeldet => _angemeldet && _ssoErneuerung == null && !_sitzungWirdGeprueft;

  /// Die Anmeldung besteht, auch während eine SSO-Sitzung abgelaufen ist und die
  /// Neuanmeldung aussteht: Prüfungen von Bindung, Plugin und Vorgängen scheitern
  /// dann nicht sofort, der Aufruf selbst wartet ([_ssoNeuAnmelden]).
  bool get anmeldungBesteht => _angemeldet;

  /// Die SSO-Sitzung ist abgelaufen, die Neuanmeldung steht aus.
  bool get ssoAbgelaufen => _ssoErneuerung != null;

  /// Die Instanzadresse (Schema, Rechner, Port, Basispfad), sobald die
  /// Anmeldeseite unter ihr geprüft ist; vorher null. Ohne Basispfad dieselbe Uri wie ohne E40.
  Uri? get basis => _anmeldeseiteGeprueft ? _instanz?.wurzel : null;

  /// Die Instanzadresse (nach der Prüfung der Anmeldeseite) als [Instanzadresse], zum Bilden und Abbilden von
  /// Adressen; vorher null.
  Instanzadresse? get instanz => _anmeldeseiteGeprueft ? _instanz : null;

  /// Quelltext der zuletzt gelesenen Anmeldeseite (für die Prüfung der
  /// Druckaufbereitung in `print_preparation/checker.dart`, E44); null vor der
  /// Anmeldung und nach dem Abmelden.
  String? get anmeldeseiteHtml => _anmeldeseiteHtml;
  String? _anmeldeseiteHtml;

  /// Liest `/login/index.php` noch einmal roh ab (ohne Umleitung zu folgen),
  /// für „Erneut prüfen“ der Druckaufbereitung (E44). Aktualisiert bei Status
  /// 200 [anmeldeseiteHtml] und [themeStylesheet].
  Future<Antwort> anmeldeseiteAbrufen() async {
    _pruefeAngemeldet();
    final r = await _roh('GET', _adresse('/login/index.php'));
    if (r.status == 200 && _instanz != null) {
      _anmeldeseiteHtml = r.text;
      _themeStylesheet = themeStylesheetIn(html_parser.parse(r.text), _instanz!) ?? _themeStylesheet;
    }
    return r;
  }

  /// Pfad des Theme-Stylesheets (/theme/styles.php/…), gesehen auf der
  /// Anmeldeseite ([themeStylesheetIn]); interaktive Elemente binden es ein
  /// (elemente.dart). null: keins gefunden.
  String? get themeStylesheet => _themeStylesheet;
  String? _themeStylesheet;

  // ---------------------------------------------------------------------
  // Anmelden und Abmelden
  // ---------------------------------------------------------------------

  /// Meldet an [adresse] an. Die Adresse wird roh gelesen und um ein `/login`
  /// oder `/login/index.php` am Ende bereinigt ([Instanzadresse.ausAnmeldung]);
  /// sie ist die Instanzadresse. Bevor das Passwort hinausgeht, liest die App
  /// die Anmeldeseite unter ihr ([_anmeldeseiteFuerPasswort]).
  /// [erwarteteInstanzadresse]: Kommt das Passwort aus dem Speicher, die
  /// Instanzadresse, zu der es gehört (anmeldedaten.dart, als Text); ist die
  /// des Profils eine andere, bricht die Anmeldung ab, bevor das Passwort
  /// gesendet ist. Das ist kein Fehlversuch (E7, E40).
  Future<void> anmelden(
    String adresse,
    String benutzer,
    String passwort, {
    String? erwarteteInstanzadresse,
  }) async {
    _anmeldungen++;
    final b = Instanzadresse.ausAnmeldung(adresse);
    if (b == null) throw MoodleFehler(Instanzadresse.inputProblem(adresse)!);
    // Ohne Angaben gar nicht erst fragen: Jeder Fehlversuch zählt bei Moodle
    // gegen die Kontosperre -- und eine bestehende Sitzung ginge verloren.
    if (benutzer.trim().isEmpty || passwort.isEmpty) {
      throw MoodleFehler('Benutzername und Passwort eingeben.');
    }
    // Eine gespeicherte Instanzadresse, die sich nicht lesen lässt, gilt für
    // keine Instanz: Dann geht das gespeicherte Passwort an niemanden.
    final erwartet = erwarteteInstanzadresse == null ? null : Instanzadresse.ausEingabe(erwarteteInstanzadresse);
    if (erwarteteInstanzadresse != null && erwartet == null) throw MoodleFehler(_andereInstanzadresse);
    // Wer jetzt mit Passwort anmeldet, beendet das Warten auf eine SSO-Anmeldung.
    if (_ssoErneuerung != null) abmelden(stillschweigend: true);
    _instanz = b;
    _anmeldeseiteGeprueft = false;
    _erwarteteInstanzadresse = erwartet;
    _benutzer = benutzer.trim();
    _passwort = passwort;
    try {
      await _anmelden();
    } catch (_) {
      abmelden(stillschweigend: true);
      rethrow;
    }
    _anmeldungMelden();
  }

  /// Liest die Anmeldeseite der Instanz [adresse] und erkennt, wie man sich
  /// dort anmelden kann (SSO-Knöpfe, Formular, sofortige Weiterleitung),
  /// ohne sich anzumelden. Für den Vorschlag der Anmeldeart beim Eingeben der
  /// Adresse (E41). Läuft über einen eigenen, danach verworfenen Zugang: Eine
  /// laufende Anmeldung oder Sitzung eines Profils (Adresse, Cookies,
  /// sesskey, Stylesheet) bleibt unberührt, auch wenn beides gleichzeitig läuft.
  static Future<Anmeldeseite> anmeldeseitePruefen(Protokoll protokoll, String adresse) =>
      _anmeldeseitePruefen(protokoll, adresse, http: false);

  /// Das Erkennen der Anmeldeseite für das Adressfeld des Anmeldefensters:
  /// [anmeldeseitePruefen] mit eigenem Zugang, nie mit der Sitzung dieses
  /// Zugangs. Eine Methode, damit ein Test-Doppel sie ersetzen kann.
  Future<Anmeldeseite> anmeldeseiteErkennen(String adresse) => anmeldeseitePruefen(protokoll, adresse);

  /// Wie [anmeldeseitePruefen] gegen eine Testinstanz auf http://127.0.0.1.
  @visibleForTesting
  static Future<Anmeldeseite> anmeldeseitePruefenFuerTest(Protokoll protokoll, String adresse) {
    if (!testbetriebAktiv) throw StateError('Testzugang nur im Testbau verfügbar.');
    return _anmeldeseitePruefen(protokoll, adresse, http: true);
  }

  static Future<Anmeldeseite> _anmeldeseitePruefen(Protokoll protokoll, String adresse, {required bool http}) async {
    final z = MoodleZugang(protokoll).._instanz = _ssoInstanz(adresse, http: http);
    return await z.anmeldeseiteLesen();
  }

  /// Die Instanz zu [adresse] für jeden Weg der SSO-Anmeldung (E41): die
  /// Anmeldung im Browser ([ssoAnmelden]) und das Erkennen der Anbieter-Knöpfe
  /// ([anmeldeseitePruefen]). Wie bei der Passwort-Anmeldung ist es die
  /// eingegebene, bereinigte Adresse ([Instanzadresse.ausAnmeldung]); Moodle
  /// wird dafür nicht gefragt (E40).
  static Instanzadresse _ssoInstanz(String adresse, {required bool http}) =>
      Instanzadresse.ausAnmeldung(adresse, http: http) ??
      (throw MoodleFehler(
        Instanzadresse.inputProblem(adresse) ??
            'Die Moodle-Adresse muss mit https:// beginnen und so aussehen, wie Moodle sie im Browser zeigt.',
      ));

  /// Die Anmeldeseite, wenn [r] statt ihrer eine Umleitung ist; sonst null. Das
  /// Ziel dient nur der Einordnung und der Meldung, gefragt wird es nie.
  static Anmeldeseite? _alsWeiterleitung(Antwort r) {
    final ort = r.ort;
    if (r.status < 300 || r.status >= 400 || ort == null) return null;
    final Uri ziel;
    try {
      ziel = r.adresse.resolve(ort);
    } on FormatException {
      return null;
    }
    return Anmeldeseite.ausUmleitung(r.adresse, ziel);
  }

  /// Liest `/login/index.php` der gesetzten Instanz genau einmal, ohne eine
  /// Umleitung zu verfolgen und ohne die Adresse eines Knopfs auf der Seite zu
  /// öffnen. Die Anfrage ist die der Passwort-Anmeldung (erster Schritt), nur
  /// ohne Formular. Nur auf einem Zugang für diesen Zweck aufrufen
  /// ([anmeldeseitePruefen]): Die Antwort setzt Cookies (Gastsitzung) in
  /// dessen Sitzung. Dient nur Vorschlägen und Meldungen (E41).
  Future<Anmeldeseite> anmeldeseiteLesen() async {
    if (_instanz == null) throw NichtAngemeldet();
    final Antwort r;
    try {
      r = await _roh('GET', _adresse('/login/index.php'));
    } on SchutzPruefung {
      throw MoodleNichtErreichbar(_schutzBeiAnmeldung);
    }
    final umgeleitet = _alsWeiterleitung(r);
    final Anmeldeseite seite;
    if (umgeleitet != null) {
      seite = umgeleitet;
      if (!seite.leitetAufSsoWeiter) {
        throw AnmeldeseiteFehler(
          AnmeldeseiteProblem.weiterleitung,
          'Die Anmeldeseite leitet innerhalb von Moodle weiter (Status ${r.status}); die Anmeldeart ist so nicht zu erkennen.',
        );
      }
    } else if (r.status == 200) {
      seite = Anmeldeseite.ausText(r.adresse, r.text);
      // Jede Moodle-Seite trägt `M.cfg`; eine Antwort ohne Formular, ohne
      // Anbieter und ohne `M.cfg` ist die Seite eines anderen Servers.
      if (!seite.hatFormular && !seite.bietetSso && !r.text.contains('M.cfg')) {
        throw AnmeldeseiteFehler(AnmeldeseiteProblem.nichtGefunden, 'Die Antwort ist keine Moodle-Anmeldeseite.');
      }
    } else {
      throw AnmeldeseiteFehler(
        r.status == 404 ? AnmeldeseiteProblem.nichtGefunden : AnmeldeseiteProblem.andere,
        'Die Anmeldeseite antwortet mit Status ${r.status}.',
      );
    }
    // Nur Arten und Zahl: Namen und Adressen der Anbieter gehören nicht ins
    // Protokoll (A4).
    protokoll.eintrag(
      Art.info,
      seite.leitetAufSsoWeiter
          ? 'Anmeldeseite von ${_instanz!.host}: leitet sofort weiter (${seite.weiterleitung!.art.name})'
          : 'Anmeldeseite von ${_instanz!.host}: ${seite.optionen.length} SSO-Knöpfe'
              '${seite.optionen.isEmpty ? '' : ' (${seite.optionen.map((o) => o.art.name).join(', ')})'}'
              ', Anmeldeformular ${seite.hatFormular ? 'da' : 'fehlt'}',
    );
    return seite;
  }

  /// Meldet über den Browser der App an (E41): Der Browser öffnet die
  /// Anmeldeseite von [adresse], die Lehrkraft meldet sich dort an, die App
  /// nimmt die Cookies der Instanz und prüft sie mit einer eigenen Anfrage.
  /// Gelingt das nicht, bleibt nichts zurück; ein zweiter Versuch geschieht
  /// nie von selbst. Ein Passwort gibt es auf diesem Weg nicht.
  Future<void> ssoAnmelden(
    String adresse, {
    required AnmeldeBrowserStarter starter,
    Future<void>? abbruch,
  }) async {
    _ssoInstanzSetzen(_ssoInstanz(adresse, http: false));
    await _ssoDurchfuehren(starter, abbruch);
  }

  /// Setzt die Instanz der SSO-Anmeldung. Eine andere als die, auf deren
  /// Anmeldung Aufrufe warten: Diese Aufrufe warten nicht länger auf sie.
  void _ssoInstanzSetzen(Instanzadresse neu) {
    if (neu == _instanz) return;
    if (_ssoErneuerung != null) abmelden(stillschweigend: true);
    _anmeldeseiteGeprueft = false;
    _instanz = neu;
  }

  /// Wie [ssoAnmelden] gegen die Testinstanz von [fuerTestOhneAnmeldung]. Mit
  /// [adresse] wie [ssoAnmelden] ([_ssoInstanz]), hier mit http; ohne gilt die
  /// Instanz des Testzugangs.
  @visibleForTesting
  Future<void> ssoAnmeldenFuerTest({
    required AnmeldeBrowserStarter starter,
    Future<void>? abbruch,
    Duration frist = ssoFristStandard,
    String? adresse,
  }) async {
    if (!_testInstanz || _instanz == null) {
      throw StateError('Nur für den Testzugang.');
    }
    if (adresse != null) _ssoInstanzSetzen(_ssoInstanz(adresse, http: true));
    await _ssoDurchfuehren(starter, abbruch, frist: frist);
  }

  /// Stellt eine gespeicherte SSO-Sitzung wieder her (E41, #638): Cookies
  /// setzen und mit derselben Prüfung wie nach der Rückkehr aus dem Browser
  /// bestätigen; einer Umleitung folgt die App nicht. Wahr: angemeldet. Falsch:
  /// Die Sitzung gilt eindeutig nicht mehr. Wirft bei einem Ausgang, der nichts
  /// darüber sagt (Netz, Schutzdienst, Serverfehler), und [NichtAngemeldet],
  /// wenn währenddessen abgemeldet oder neu angemeldet wurde. Ein Browser
  /// öffnet sich nie.
  Future<bool> ssoWiederherstellen(String adresse, Map<String, String> cookies) async {
    _ssoInstanzSetzen(_ssoInstanz(adresse, http: _testInstanz));
    abmelden(stillschweigend: true);
    final abmeldungen = _abmeldungen;
    _sitzungWirdGeprueft = true;
    _cookies.addAll(cookies);
    _sso = true;
    try {
      await _ssoPruefen();
    } catch (e) {
      if (abmeldungen != _abmeldungen) throw NichtAngemeldet();
      abmelden(stillschweigend: true);
      if (e is _SitzungNichtAngenommen) return false;
      rethrow;
    } finally {
      _sitzungWirdGeprueft = false;
    }
    if (abmeldungen != _abmeldungen) throw NichtAngemeldet();
    _waechterStarten();
    protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung wiederhergestellt: angemeldet bei ${_instanz!.host}');
    _ssoStandMelden();
    _anmeldungMelden();
    return true;
  }

  @visibleForTesting
  void sesskeyVergessenFuerTest() => _sesskey = null;

  Future<void> _ssoDurchfuehren(
    AnmeldeBrowserStarter starter,
    Future<void>? abbruch, {
    Duration frist = ssoFristStandard,
  }) async {
    // Nur Anfang, Ende und Grund; Adressen des Anbieters, Codes und Cookies
    // sieht die App hier nicht und schreibt sie nie ins Protokoll (A4, E11).
    protokoll.eintrag(
      Art.anmeldung,
      'SSO-Anmeldung gestartet (${_instanz!.host})',
    );
    // Läuft schon ein Aufruf in Wartestellung, weil die Sitzung abgelaufen ist,
    // bleibt er in Wartestellung: Er wartet auf genau diese Anmeldung, und ein
    // missglückter Versuch beendet sein Warten nicht.
    final erneuerung = _ssoErneuerung != null;
    abmelden(stillschweigend: true, wartendeBehalten: erneuerung);
    try {
      final cookies = await ssoBrowserAnmelden(
        basis: _instanz!.wurzel,
        starter: starter,
        abbruch: abbruch,
        frist: frist,
      );
      _cookies
        ..clear()
        ..addAll(cookies);
      _sso = true;
      await _ssoPruefen();
      final wartend = _ssoErneuerung;
      _ssoErneuerung = null;
      if (wartend != null && !wartend.isCompleted) wartend.complete();
      _waechterStarten();
      protokoll.eintrag(
        Art.anmeldung,
        'SSO-Anmeldung abgeschlossen: angemeldet bei ${_instanz!.host}',
      );
      // Ohne Haken ist ein Stand von früher damit auch weg.
      ssoAufrechterhaltenAendern(ssoAufrechterhalten);
      _anmeldungMelden();
    } on SsoAbgebrochen catch (e) {
      abmelden(stillschweigend: true, wartendeBehalten: erneuerung);
      protokoll.eintrag(
        Art.anmeldung,
        'SSO-Anmeldung abgebrochen (${e.grund.text})',
      );
      rethrow;
    } catch (e) {
      abmelden(stillschweigend: true, wartendeBehalten: erneuerung);
      protokoll.eintrag(
        Art.anmeldung,
        'SSO-Anmeldung fehlgeschlagen (${e is MoodleFehler ? e.meldung : e.runtimeType})',
      );
      rethrow;
    }
  }

  /// Prüft die übernommene Sitzung mit einer eigenen Anfrage: Die Anmeldeseite
  /// zeigt einem Angemeldeten keine Anmeldung, sondern M.cfg mit sesskey und der
  /// Nutzer-ID (größer als 1; 0 ist niemand, 1 der Gast). Fehlt eines davon,
  /// hat Moodle die Sitzung nicht angenommen.
  Future<void> _ssoPruefen() async {
    _angemeldet = true;
    _sesskey = null;
    _eigeneId = null;
    final Antwort r;
    try {
      r = await _roh('GET', _adresse('/login/index.php'));
    } on SchutzPruefung {
      throw MoodleNichtErreichbar(_schutzBeiAnmeldung);
    }
    // Auf dieser Seite: Moodles login/index.php zeigt einem angemeldeten
    // Nutzer, der kein Gast ist, die Bestätigungsseite „Sie sind bereits
    // angemeldet“ mit Status 200 und keine Anmeldung (Kern, login/index.php:
    // `isloggedin() and !isguestuser()`); ein Gast oder niemand bekommt das
    // Formular. Den Namen der Lehrkraft liest die Zugangsschicht dabei wie von
    // jeder Seite in den Arbeitsspeicher, nur für die Namenssperre der Plugins
    // (E36, [_lehrkraft]); er wird nicht angezeigt, protokolliert oder gespeichert.
    if (r.status == 200 &&
        (r.text.contains('name="logintoken"') ||
            RegExp(r'"userId":1\b').hasMatch(r.text))) {
      throw _SitzungNichtAngenommen(
        'Moodle zeigt weiter die Anmeldeseite: Der Browser war nur als Gast bei Moodle angemeldet. '
        'Bitte noch einmal im Browser anmelden und dabei bis auf eine Seite von Moodle warten.',
      );
    }
    if (r.status != 200 || _sesskey == null || _eigeneId == null) {
      const meldung =
          'Moodle hat die Anmeldung nicht bestätigt. Bitte noch einmal im Browser anmelden und '
          'dabei bis auf eine Seite von Moodle warten.';
      // Eine Umleitung heißt abgemeldet (zum Anbieter); alles andere sagt
      // darüber nichts.
      if (r.status >= 300 && r.status < 400) throw _SitzungNichtAngenommen(meldung);
      throw MoodleFehler(meldung);
    }
    _anmeldeseiteGeprueft = true;
    _anmeldeseiteHtml = r.text;
    _themeStylesheet = themeStylesheetIn(html_parser.parse(r.text), _instanz!);
  }

  /// Meldet ab. Eine SSO-Sitzung beendet es auch in Moodle (mit dem sesskey);
  /// dem Ziel der Umleitung folgt es nie, es kann ein Anbieter sein. Kennt die
  /// App den sesskey nicht, bleibt es beim Verwerfen hier. Fehler dabei sind
  /// kein Grund, die Sitzung hier zu behalten.
  Future<void> abmeldenInMoodle() async {
    // Zuerst: Weder der Cookie aus der Abmeldeantwort noch eine gleichzeitige
    // Anfrage darf das Gespeicherte wiederbeleben.
    _sitzungEndet = true;
    ssoStandGeaendert?.call(null);
    // Bei abgelaufener Sitzung gibt es in Moodle nichts mehr abzumelden.
    if (_sso && _angemeldet && _ssoErneuerung == null && _instanz != null) {
      final key = _sesskey;
      if (key != null) {
        try {
          await _roh('GET', _adresse('/login/logout.php?sesskey=$key'));
          protokoll.eintrag(Art.anmeldung, 'In Moodle abgemeldet');
        } catch (e) {
          protokoll.eintrag(
            Art.anmeldung,
            'Abmelden in Moodle nicht möglich (${e.runtimeType})',
          );
        }
      }
    }
    abmelden();
  }

  /// Verwirft Sitzung und Zugangsdaten. Aufrufe, die auf eine neue SSO-Anmeldung
  /// warten, scheitern damit; nur [wartendeBehalten] (der Beginn einer neuen
  /// SSO-Anmeldung, [_ssoDurchfuehren]) lässt sie weiter warten und behält dafür
  /// auch die Anmeldeart.
  void abmelden({bool stillschweigend = false, bool wartendeBehalten = false}) {
    _abmeldungen++;
    _sitzungEndet = false;
    _waechter?.stoppen();
    _waechter = null;
    if (!wartendeBehalten) {
      final wartend = _ssoErneuerung;
      _ssoErneuerung = null;
      if (wartend != null && !wartend.isCompleted) wartend.completeError(NichtAngemeldet());
    }
    _cookies.clear();
    _sesskey = null;
    _eigeneId = null;
    _lehrkraft.clear();
    selbstAngelegt.clear();
    gezeigt.clear();
    ohneLinkVorherVerborgen.clear();
    unterkapitelVorherVerborgen.clear();
    filterKontexte.clear();
    letterContexts.clear();
    courseBlocks.clear();
    _benutzer = null;
    _passwort = null;
    _erwarteteInstanzadresse = null;
    _sso = wartendeBehalten && _sso;
    _angemeldet = false;
    _anmeldeseiteHtml = null;
    _themeStylesheet = null;
    if (!stillschweigend) {
      protokoll.eintrag(Art.anmeldung, 'Abgemeldet, Zugangsdaten verworfen');
    }
    if (!wartendeBehalten) {
      for (final h in List.of(_abmeldeHoerer)) {
        h();
      }
    }
  }

  /// Nur zum Testen der Neuanmeldung: vergisst die Sitzung, behält aber die
  /// Zugangsdaten. Die nächste Anfrage landet auf der Anmeldeseite.
  void sitzungVerwerfen() {
    _cookies.clear();
    _sesskey = null;
    protokoll.eintrag(
      Art.anmeldung,
      'Sitzung verworfen (Test) -- nächste Anfrage meldet neu an',
    );
  }

  /// [gesendet] erfährt Benutzername und Passwort genau so, wie sie im
  /// Anmeldeformular an Moodle gehen ([_neuAnmelden]).
  Future<void> _anmelden({void Function(String benutzer, String passwort)? gesendet}) async {
    if (_benutzer == null || _passwort == null) {
      throw NichtAngemeldet();
    }
    _cookies.clear();
    _sesskey = null;
    _angemeldet = false;

    // Ein gespeichertes Passwort nur an die Instanzadresse, zu der es gehört
    // (E40): Ist die des Profils eine andere, geht es nicht hinaus. Kein
    // Fehlversuch, und es fragt auch nichts an.
    final erwartet = _erwarteteInstanzadresse;
    if (erwartet != null && erwartet != _instanz) throw MoodleFehler(_andereInstanzadresse);

    // 1. Anmeldeseite: setzt das Sitzungs-Cookie und liefert den logintoken.
    //    Beim ersten Mal prüft sie auch, dass unter der Instanzadresse eine
    //    Moodle-Anmeldeseite antwortet (_anmeldeseiteFuerPasswort).
    final erstmals = !_anmeldeseiteGeprueft;
    final Antwort seite;
    try {
      seite = erstmals
          ? await _anmeldeseiteFuerPasswort()
          : await _roh('GET', _adresse('/login/index.php'));
    } on SchutzPruefung {
      // Das Passwort ist noch nicht gesendet: kein Fehlversuch (_neuAnmelden).
      throw MoodleNichtErreichbar(_schutzBeiAnmeldung);
    }
    // Vor dem Senden des Passworts: Leitet die Seite sofort zu einem Anbieter
    // weiter oder gibt es kein Formular, ist die Passwort-Anmeldung hier der
    // falsche Weg -- das sagt die Meldung, statt „fehlt das Formular“ oder
    // eines Fehlers wegen eines fremden Rechners.
    final erkannt = _alsWeiterleitung(seite) ?? Anmeldeseite.ausText(seite.adresse, seite.text);
    if (erstmals) {
      if (!erkannt.hatFormular && !erkannt.bietetSso) _keineAnmeldeseiteMelden('weder Formular noch Anbieter');
      _anmeldeseiteGeprueft = true;
    }
    final doc = html_parser.parse(seite.text);
    final token = doc
        .querySelector('input[name="logintoken"]')
        ?.attributes['value'];
    // Nur ohne Moodle-Formular ist die Passwort-Anmeldung hier aussichtslos.
    // Gibt es eines, geht es mit dem Passwort weiter, auch wenn die Seite
    // zusätzlich Anbieter anbietet; das Protokoll hält den Hinweis fest.
    if (!erkannt.hatFormular && erkannt.bietetSso) {
      protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: die Anmeldeseite hat kein Formular, nur Anbieter');
      throw MoodleFehler(_ssoHinweis(erkannt));
    }
    if (erkannt.bietetSso) {
      protokoll.eintrag(Art.info, 'Die Anmeldeseite bietet auch Anbieter an; die Anmeldung mit Passwort läuft weiter');
    }
    if (token == null) {
      throw MoodleFehler('Auf der Anmeldeseite fehlt das Anmeldeformular.');
    }
    // Die Anmeldeseite ist die einzige ganze Seite, die hier ohnehin geladen
    // wird; nachzusehen kostet keine weitere Anfrage.
    final loginHtml = seite.text;
    final stylesheet = themeStylesheetIn(doc, _instanz!);

    // 2. Formular senden. Moodle antwortet bei Erfolg mit einer Umleitung auf
    //    /login/index.php?testsession=…, bei Misserfolg wieder auf die
    //    Anmeldeseite ohne testsession.
    final formular = [
      MapEntry('username', _benutzer!),
      MapEntry('password', _passwort!),
      MapEntry('logintoken', token),
      const MapEntry('anchor', ''),
    ];
    gesendet?.call(_benutzer!, _passwort!);
    Antwort r;
    try {
      r = await _roh('POST', _adresse('/login/index.php'), formular: formular);
    } on SchutzPruefung {
      // Antwortet der Schutzdienst, kam die Anfrage nie bei Moodle an: Das
      // Passwort wurde dort nicht geprüft, also auch nicht abgelehnt -- kein
      // Fehlversuch, die Zugangsdaten bleiben (_neuAnmelden).
      throw MoodleNichtErreichbar(_schutzBeiAnmeldung);
    } on MoodleNichtErreichbar catch (e) {
      // Ob das Passwort angekommen und abgelehnt worden ist, weiß hier niemand:
      // zählt wie ein Fehlversuch, nicht wie „nicht erreichbar" (_neuAnmelden).
      throw MoodleFehler(e.meldung);
    }
    // Ab hier ist das Passwort gesendet. Eine Umleitung aus der Instanz
    // hinaus oder eine, die die Prüfung nicht besteht, ist darum kein Fehler
    // wie sonst: Sie zählt wie ein abgelehntes Passwort (E7, [_fehlversuch]),
    // damit ein gespeichertes verworfen und nicht beim nächsten Start noch
    // einmal versucht wird. Gefolgt wird ihr nie. Das gilt für beide
    // Umleitungen, die nach dem POST und die nach testsession.
    String? ziel;
    var testsession = false;
    try {
      ziel = _umleitung(r);
      testsession = ziel != null &&
          _istAnmeldeseite(ziel) &&
          _alsUri(ziel).queryParameters.containsKey('testsession');
    } on MoodleFehler {
      testsession = false;
    } on FormatException {
      // queryParameters dekodiert: prozentkodierte Bytes ohne gültiges UTF-8
      // (`?testsession=%FF`) werfen hier, nicht schon beim Lesen der Adresse.
      testsession = false;
    }
    if (!testsession) _fehlversuch('Anmeldung fehlgeschlagen', erkannt);

    // 3. testsession bestätigt, dass das Cookie ankommt; danach leitet Moodle
    //    auf die Startseite um. Der wird NICHT gefolgt -- das Dashboard
    //    enthält Daten, die hier niemand braucht.
    try {
      r = await _roh('GET', _adresse(ziel!));
    } on SchutzPruefung {
      // Das Passwort ist hier schon angenommen (Moodle hat auf testsession
      // umgeleitet); der Schutzdienst hält nur den letzten Schritt an. Das ist
      // kein Fehlversuch und kein falsches Passwort: nicht erreichbar, die
      // Zugangsdaten bleiben (_neuAnmelden). Die Meldung sagt es anders als
      // bei den ersten beiden Schritten, wo das Passwort noch nicht geprüft ist.
      throw MoodleNichtErreichbar(_schutzBeimLetztenSchritt);
    } on AnfrageGesperrt {
      // Die Prüfung vor dem Senden lehnt das Ziel von testsession ab.
      _fehlversuch('Anmeldung fehlgeschlagen (Umleitung nicht geprüft)', erkannt);
    }
    final String? weiter;
    try {
      weiter = _umleitung(r);
    } on MoodleFehler {
      _fehlversuch('Anmeldung fehlgeschlagen (Umleitung außerhalb der Instanz)', erkannt);
    }
    if (weiter == null || _istAnmeldeseite(weiter)) {
      protokoll.eintrag(
        Art.anmeldung,
        'Anmeldung fehlgeschlagen (Sitzung nicht bestätigt)',
      );
      throw MoodleFehler(
        'Anmeldung fehlgeschlagen: Moodle hat die Sitzung nicht bestätigt.',
      );
    }
    _angemeldet = true;
    protokoll.eintrag(Art.anmeldung, 'Angemeldet bei ${_instanz!.host}');
    _anmeldeseiteHtml = loginHtml;
    _themeStylesheet = stylesheet;
  }

  /// Ein Fehlversuch nach gesendetem Passwort (E7): wie ein abgelehntes
  /// Passwort, damit ein gespeichertes verworfen wird ([_anmelden]).
  /// Bietet die Anmeldeseite auch SSO an ([erkannt]), sagt die Meldung,
  /// wohin, wer kein Moodle-Passwort hat ([_ssoZusatz], E41).
  Never _fehlversuch(String zeile, Anmeldeseite erkannt) {
    protokoll.eintrag(Art.anmeldung, zeile);
    throw MoodleAnmeldungAbgelehnt(
      'Anmeldung fehlgeschlagen. Benutzername oder Passwort prüfen.'
      '${erkannt.bietetSso ? ' ${_ssoZusatz(erkannt)}' : ''}',
    );
  }

  /// Der Hinweis, wenn die Anmeldeseite SSO anbietet und ein Passwort nicht
  /// ankam oder nicht reichte. Nennt nur, was die Lehrkraft auf der Seite
  /// ohnehin sieht (die Namen der Knöpfe), nie eine Adresse.
  static String _ssoZusatz(Anmeldeseite a) {
    final namen = a.optionen.map((o) => '„${o.name}“').join(', ');
    return a.optionen.isEmpty
        ? 'Diese Moodle-Seite meldet über einen Anbieter an: Dann den Browser-Knopf unter „Anmelden“ verwenden.'
        : 'Diese Moodle-Seite bietet auch die Anmeldung über $namen an. Wer kein Moodle-Passwort hat, '
            'verwendet den Browser-Knopf unter „Anmelden“.';
  }

  static String _ssoHinweis(Anmeldeseite a) => a.leitetAufSsoWeiter
      ? 'Die Anmeldeseite leitet zu einem anderen Rechner weiter – meist ein Anbieter für die SSO-Anmeldung. '
          'Mit Benutzername und Passwort in der App ist hier keine Anmeldung möglich; '
          'den Browser-Knopf darunter verwenden.'
      : 'Diese Moodle-Instanz hat auf der Anmeldeseite kein Formular für Benutzername und Passwort, '
          'nur ${a.optionen.map((o) => '„${o.name}“').join(', ')}. Den Browser-Knopf darunter verwenden.';

  /// Die Anmeldeseite beim ersten Anmelden mit Passwort (E40): genau eine
  /// Anfrage, `GET <Instanzadresse>/login/index.php`, ohne Zugangsdaten und ohne
  /// einer Umleitung zu folgen. Die Instanzadresse ist die eingegebene,
  /// bereinigte Adresse ([Instanzadresse.ausAnmeldung]); die App rät keinen
  /// Ordner darüber und geht nach keiner Antwort, auch nach einem 404 nicht,
  /// zu einer anderen Adresse. Gilt nur eine Antwort mit Status 200, `text/html`
  /// und Moodle-Anmeldeformular oder Anbieter-Auswahl ([Anmeldeseite]); den
  /// Inhalt prüft [_anmelden] mit der Seite, die es ohnehin liest.
  /// Leitet die Seite sofort zu einem Anbieter weiter, sagt es der Hinweis auf
  /// die Anmeldung im Browser; leitet sie sonst um (Alias, `www.`, http zu
  /// https), sagt die Meldung, die Adresse so einzugeben, wie Moodle sie im
  /// Browser zeigt. Jedes Scheitern bricht ab, bevor das Passwort gesendet ist,
  /// als [MoodleFehler], kein Fehlversuch (E7).
  Future<Antwort> _anmeldeseiteFuerPasswort() async {
    final seite = await _roh('GET', _adresse('/login/index.php'));
    final umgeleitet = _alsWeiterleitung(seite);
    if (umgeleitet != null && umgeleitet.leitetAufSsoWeiter) {
      protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: die Anmeldeseite leitet zu einem Anbieter weiter');
      throw MoodleFehler(_ssoHinweis(umgeleitet));
    }
    if (seite.status >= 300 && seite.status < 400) {
      protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: die Anmeldeseite leitet auf eine andere Adresse um');
      throw MoodleFehler(_anmeldeseiteLeitetUm);
    }
    if (seite.status == 429 || (seite.status >= 500 && seite.status < 600)) {
      protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: Anmeldeseite antwortet mit Status ${seite.status}');
      throw MoodleFehler(_moodleAntwortetNichtRichtig(seite.status));
    }
    if (seite.status != 200) {
      _keineAnmeldeseiteMelden('Status ${seite.status}');
    }
    if (seite.inhaltstyp != 'text/html') {
      _keineAnmeldeseiteMelden('kein HTML');
    }
    return seite;
  }

  Never _keineAnmeldeseiteMelden(String grund) {
    protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: keine Anmeldeseite unter der Instanzadresse ($grund)');
    throw MoodleFehler(_keineAnmeldeseite);
  }

  static String _moodleAntwortetNichtRichtig(int status) =>
      'Moodle antwortet gerade nicht richtig (Status $status). Später noch einmal versuchen; die Adresse ist vermutlich in Ordnung.';

  static const _andereInstanzadresse =
      'Die Moodle-Adresse des Profils ist eine andere als die, zu der das gespeicherte Passwort gehört. '
      'Das Passwort wurde nicht gesendet; bitte in der App von Hand anmelden.';

  static const _keineAnmeldeseite =
      'Unter dieser Adresse antwortet kein Moodle (keine Anmeldeseite gefunden). Die Adresse so '
      'eingeben, wie Moodle sie im Browser zeigt, zum Beispiel https://moodle.schule.example.';

  static const _anmeldeseiteLeitetUm =
      'Moodle leitet auf eine andere Adresse um. Die Adresse so eingeben, wie Moodle sie im Browser zeigt '
      '(Rechner, Ordner und https), zum Beispiel https://moodle.schule.example. Es wurde kein Passwort gesendet.';

  static const _schutzBeiAnmeldung =
      'Der Schutzdienst vor Moodle lässt die App gerade nicht zur Anmeldung. '
      'Das Passwort ist nicht geprüft worden. Später noch einmal versuchen.';

  static const _schutzBeimLetztenSchritt =
      'Der Schutzdienst vor Moodle hat den letzten Schritt der Anmeldung angehalten. '
      'Das Passwort ist angenommen worden, die Anmeldung aber nicht abgeschlossen. '
      'Später noch einmal versuchen.';

  /// Genau eine Neuanmeldung, auch wenn mehrere Anfragen gleichzeitig
  /// merken, dass die Sitzung weg ist.
  Future<void> _neuAnmelden({Future<void>? abbruch}) async {
    // Die einzige Stelle, an der sich entscheidet, wie eine abgelaufene
    // Sitzung erneuert wird: mit dem Passwort, still und genau einmal (unten),
    // oder, ohne Passwort, nur durch die Lehrkraft im Browser (E41).
    if (_sso) return _ssoNeuAnmelden(abbruch);
    final laufend = _anmeldungLaeuft;
    if (laufend != null) return laufend.future;
    final c = Completer<void>();
    _anmeldungLaeuft = c;
    // Was diese Neuanmeldung wirklich sendet, im Moment des Sendens
    // festhalten: Meldet sich die Lehrkraft währenddessen neu an, gehört eine
    // Ablehnung trotzdem zu genau diesem Paar ([neuanmeldungAbgelehnt]).
    String? gesendetBenutzer;
    String? gesendetPasswort;
    final gesendetInstanz = _instanz?.anzeige;
    try {
      protokoll.eintrag(Art.anmeldung, 'Sitzung abgelaufen -- melde neu an');
      await _anmelden(
        gesendet: (benutzer, passwort) {
          gesendetBenutzer = benutzer;
          gesendetPasswort = passwort;
        },
      );
      c.complete();
      sessionRenewed?.call();
    } on MoodleNichtErreichbar catch (e) {
      // Das Passwort ist nicht gesendet (_anmelden): Die Zugangsdaten bleiben,
      // die App gilt weiter als angemeldet, und die nächste Anfrage meldet
      // neu an.
      _angemeldet = true;
      protokoll.eintrag(
        Art.anmeldung,
        'Neuanmeldung: Moodle nicht erreichbar -- die nächste Anfrage versucht es wieder',
      );
      c.completeError(e);
    } on MoodleAnmeldungAbgelehnt {
      // Moodle hat das Passwort abgelehnt (inzwischen geändert): wie unten,
      // und die Oberfläche verwirft das gespeicherte, wenn es noch dieses ist
      // ([neuanmeldungAbgelehnt]), mit genau dem gesendeten Paar, auch wenn
      // eine andere Anmeldung inzwischen andere Werte gesetzt hat. Verwerfen
      // trifft nur, was noch genau so gespeichert ist.
      final benutzer = gesendetBenutzer;
      final passwort = gesendetPasswort;
      final instanzadresse = gesendetInstanz;
      abmelden(stillschweigend: true);
      protokoll.eintrag(
        Art.anmeldung,
        'Neuanmeldung fehlgeschlagen -- Zugangsdaten verworfen',
      );
      final melden = neuanmeldungAbgelehnt;
      if (melden != null && benutzer != null && passwort != null && instanzadresse != null) {
        try {
          await melden(benutzer, passwort, instanzadresse);
        } catch (e) {
          // Nur der Typ; die Oberfläche hat es selbst protokolliert. Die
          // Neuanmeldung endet trotzdem für alle, die auf sie warten.
          protokoll.eintrag(Art.fehler, 'Gespeichertes Passwort nicht geprüft (${e.runtimeType})');
        }
      }
      c.completeError(
        SessionLost(
          'Sitzung abgelaufen und Neuanmeldung fehlgeschlagen. Bitte in der App neu anmelden.',
        ),
      );
    } catch (e) {
      // Keine zweite Chance: Zugangsdaten verwerfen, damit kein Konto
      // durch wiederholte Fehlversuche gesperrt wird.
      abmelden(stillschweigend: true);
      protokoll.eintrag(
        Art.anmeldung,
        'Neuanmeldung fehlgeschlagen -- Zugangsdaten verworfen',
      );
      c.completeError(
        SessionLost(
          'Sitzung abgelaufen und Neuanmeldung fehlgeschlagen. Bitte in der App neu anmelden.',
        ),
      );
    } finally {
      _anmeldungLaeuft = null;
    }
    return c.future;
  }

  /// Die SSO-Sitzung ist weg. Es gibt kein Passwort für eine stille
  /// Neuanmeldung; die Oberfläche bittet die Lehrkraft, sich im Browser neu
  /// anzumelden ([ssoAbgelaufenHinweis]), und jeder Aufruf, der die Sitzung
  /// braucht, wartet höchstens [ssoWartefrist] darauf. Ein Browser öffnet sich
  /// nie von selbst.
  Future<void> _ssoNeuAnmelden(Future<void>? abbruch) async {
    _ssoAbgelaufenMelden(_ssoAblaufGrund);
    final wartend = _ssoErneuerung;
    if (wartend == null) throw SsoSitzungAbgelaufen();
    // Ohne eigenen Abbruch gilt der des Werkzeugaufrufs: Wartet der Client
    // nicht mehr, endet auch dieses Warten, wo immer es begann.
    abbruch ??= Freigaben.abbruchImAufruf;
    final frist = Completer<void>();
    final timer = timerFabrik(ssoWartefrist, () {
      if (!frist.isCompleted) frist.complete();
    });
    try {
      final ende = await Future.any<String>([
        wartend.future.then((_) => 'neu'),
        frist.future.then((_) => 'frist'),
        if (abbruch != null) abbruch.then((_) => 'abbruch'),
      ]);
      if (ende == 'frist') {
        protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung abgelaufen: keine neue Anmeldung binnen fünf Minuten');
        throw SsoSitzungAbgelaufen.nachWarten();
      }
      if (ende == 'abbruch') throw MoodleAbgebrochen();
    } finally {
      timer.cancel();
    }
  }

  /// Merkt den Ablauf der SSO-Sitzung, einmal je Ablauf, und sagt es der
  /// Oberfläche. Die Sitzung gilt von da an als nicht angemeldet
  /// ([angemeldet]), bis die Lehrkraft sich neu angemeldet oder abgemeldet hat.
  void _ssoAbgelaufenMelden(String grund) {
    if (!_sso) return;
    var c = _ssoErneuerung;
    if (c == null) {
      // Beim Abmelden scheitert das Warten auch dann, wenn niemand wartet.
      c = Completer<void>()..future.ignore();
      _ssoErneuerung = c;
      _waechter?.stoppen();
      ssoStandGeaendert?.call(null);
      protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung abgelaufen -- neue Anmeldung im Browser nötig');
    } else if (_hinweisOffen) {
      return;
    }
    final hinweis = ssoAbgelaufenHinweis;
    if (hinweis == null) return;
    // Der Fehler beim Abmelden kommt bei den Wartenden an, nicht beim Hinweis.
    final erledigt = c.future.then<void>((_) {}, onError: (_) {});
    _hinweisOffen = true;
    hinweis(grund, erledigt).whenComplete(() => _hinweisOffen = false);
  }

  /// Startet den Wächter dieser SSO-Sitzung: Moodles Restzeit, Verlängern,
  /// Warnen (sitzungs_waechter.dart).
  void _waechterStarten() {
    _waechter?.stoppen();
    _waechter = SitzungsWaechter(_SsoQuelle(this), timer: (d, f) => timerFabrik(d, f))..starten();
  }

  void _pruefeAngemeldet() {
    if (_instanz == null || (_passwort == null && !_sso)) throw NichtAngemeldet();
  }

  // ---------------------------------------------------------------------
  // Lesen
  // ---------------------------------------------------------------------

  /// Liest eine Adresse mit der Sitzung. Landet die Anfrage auf der
  /// Anmeldeseite, wird einmal neu angemeldet und wiederholt.
  ///
  /// [abbruch]: Erfüllt es sich, schließt die App die laufende Anfrage und
  /// bricht mit [MoodleAbgebrochen] ab, statt bis zur Zeitgrenze zu warten.
  Future<Antwort> lesen(String pfadMitQuery, {Future<void>? abbruch}) async {
    _pruefeAngemeldet();
    return _lesen(_adresse(pfadMitQuery), _werkzeuge, abbruch: abbruch);
  }

  /// Liest [uri] wie [lesen], für [aufrufer]: Die Adresse und jedes
  /// Umleitungsziel prüft dessen Listen, und die Protokollzeilen nennt er. Mehr
  /// als [hoechstens] Bytes liest es nicht ([AntwortZuGross]). Eine abgelaufene
  /// Sitzung meldet die App selbst neu an, genau einmal, wie bei [lesen].
  Future<Antwort> lesenAls(Aufrufer aufrufer, Uri uri, {int? hoechstens}) async {
    _pruefeAngemeldet();
    return _lesen(_ausUri(uri), aufrufer, hoechstens: hoechstens);
  }

  Future<Antwort> _lesen(String adresse, Aufrufer aufrufer, {int? hoechstens, Future<void>? abbruch}) async {
    var r = await _mitUmleitungen(adresse, aufrufer, hoechstens, abbruch);
    if (_istAnmeldeseite(r.pfad)) {
      await _neuAnmelden(abbruch: abbruch);
      r = await _mitUmleitungen(adresse, aufrufer, hoechstens, abbruch);
      if (_istAnmeldeseite(r.pfad)) {
        throw SessionLost(
          'Nach der Neuanmeldung landet die Anfrage wieder auf der Anmeldeseite.',
        );
      }
    }
    return r;
  }

  /// Der sesskey der Sitzung. Steht er noch nicht fest, liefert ihn die
  /// Anmeldeseite: Angemeldeten zeigt sie nur „Sie sind bereits angemeldet"
  /// -- ohne Blöcke, ohne Kursdaten.
  Future<String> sesskey() async {
    _pruefeAngemeldet();
    final bekannt = _sesskey;
    if (bekannt != null) return bekannt;
    if (_sso) {
      // Ohne bekannten sesskey ist die SSO-Sitzung nicht mehr zu gebrauchen:
      // Die Anmeldeseite würde zu einem Anbieter weiterleiten.
      await _neuAnmelden();
      final neu = _sesskey;
      if (neu != null) return neu;
      _ssoAbgelaufenMelden(_ssoAblaufGrund);
      throw SessionLost('Sitzung abgelaufen, in moocp neu anmelden');
    }
    for (var versuch = 0; versuch < 2; versuch++) {
      final r = await _roh('GET', _adresse('/login/index.php'));
      final ziel = _umleitung(r);
      if (ziel != null && !_istAnmeldeseite(ziel)) {
        throw MoodleFehler('Der sesskey der Sitzung ist nicht zu ermitteln (Weiterleitung auf ${Uri.parse(ziel).path}).');
      }
      if (ziel != null || r.text.contains('name="logintoken"')) {
        if (versuch == 0) {
          try {
            await _neuAnmelden();
            continue;
          } on MoodleNichtErreichbar {
            rethrow;
          } on MoodleFehler {
            throw SessionLost('Sitzung abgelaufen, in moocp neu anmelden');
          }
        }
        abmelden(stillschweigend: true);
        throw SessionLost('Sitzung abgelaufen, in moocp neu anmelden');
      }
      final s = _sesskey;
      if (s != null) return s;
      break;
    }
    throw MoodleFehler('Der sesskey der Sitzung ist nicht zu ermitteln.');
  }

  /// Liest die eigene Nutzer-ID aus M.cfg der Anmeldeseite nach.
  Future<void> eigeneIdErmitteln() async {
    _sesskey = null;
    await sesskey();
  }

  /// Ruft einen Moodle-AJAX-Dienst auf (lib/ajax/service.php) und gibt das
  /// Ergebnis zurück. Nur Dienste aus [dienste]. Bei abgelaufener Sitzung
  /// einmal neu anmelden und wiederholen, außer mit `wiederanmelden: false`
  /// (der Wächter der SSO-Sitzung will den Ablauf erfahren, nicht warten).
  Future<Object?> dienst(String name, Map<String, Object?> args, {Future<void>? abbruch}) =>
      _dienst(name, args, abbruch: abbruch);

  /// Wie [dienst], für [aufrufer]: Dessen Listen prüfen die Anfrage und der
  /// Aufrufer bestimmt die Protokollzeile (z. B. Kursbadge-Schaltdienste).
  Future<Object?> dienstAls(Aufrufer aufrufer, String name, Map<String, Object?> args, {Future<void>? abbruch}) =>
      _dienst(name, args, abbruch: abbruch, aufrufer: aufrufer);

  // The requests that find out what the instance offers (E47) run beside the
  // teacher's work. None of them logs in again, ends the session or repeats:
  // whatever goes wrong only means "unknown".

  /// The own courses, for [meineKurse] during that search.
  Future<Object?> probeCourses(Map<String, Object?> args) =>
      _probeService('core_course_get_enrolled_courses_by_timeline_classification', args);

  /// The courses visited last, for [zuletztBesucht] during that search.
  Future<Object?> probeRecentCourses(Map<String, Object?> args) async {
    _pruefeAngemeldet();
    if (_eigeneId == null && !_sso) await _roh('GET', _adresse('/login/index.php'));
    if (_eigeneId == null) throw MoodleFehler('core_course_get_recent_courses: ohne eigene Nummer.');
    return _probeService('core_course_get_recent_courses', {'userid': _eigeneId, ...args});
  }

  /// A service during that search. [sesskey] would log in again, or log out,
  /// if the login page shows no session, so the key is fetched here.
  Future<Object?> _probeService(String name, Map<String, Object?> args) async {
    _pruefeAngemeldet();
    if (_sesskey == null && !_sso) await _roh('GET', _adresse('/login/index.php'));
    if (_sesskey == null) throw MoodleFehler('$name: ohne sesskey.');
    return _dienst(name, args, wiederanmelden: false);
  }

  /// The course search only site administrators may run (#328), without a new
  /// login like the requests above.
  Future<Object?> probeSystemSearch() =>
      _probeService(moodle_dienste.systemSearchService, moodle_dienste.systemSearchArgs);

  /// Reads [uri] for [caller] during that search; the login page is an error.
  Future<Antwort> probeRead(Uri uri, {Aufrufer? caller}) async {
    _pruefeAngemeldet();
    final r = await _mitUmleitungen(_ausUri(uri), caller ?? _werkzeuge, null, null);
    if (_istAnmeldeseite(r.pfad)) throw MoodleFehler('Sitzung abgelaufen.');
    return r;
  }

  /// The activity chooser of [course] (E47). Without a new login: a course
  /// that refuses the account must not end or renew the session.
  Future<Object?> contentItems(int course) =>
      _probeService('core_course_get_course_content_items', {'courseid': course});

  Future<Object?> _dienst(
    String name,
    Map<String, Object?> args, {
    Future<void>? abbruch,
    bool wiederanmelden = true,
    Aufrufer? aufrufer,
  }) async {
    for (var versuch = 0; versuch < 2; versuch++) {
      final key = await sesskey();
      final rumpf = jsonEncode([
        {'index': 0, 'methodname': name, 'args': args},
      ]);
      // Moodle verlängert die Sitzung bei jeder Anfrage, auch bei der Frage nach
      // der Restzeit selbst; `nosessionupdate` (so senden es Moodles Seiten)
      // verhindert das. Ohne den Parameter käme nie die Vorwarnung, und die
      // Sitzung liefe ohne den Haken „aufrechterhalten“ weiter.
      final ohneVerlaengern = name == moodle_dienste.restzeitDienst ? '&nosessionupdate=true' : '';
      final r = await _roh(
        'POST',
        _adresse('/lib/ajax/service.php?sesskey=$key&info=$name$ohneVerlaengern'),
        rumpf: rumpf,
        abbruch: abbruch,
        aufrufer: aufrufer,
      );
      if (!wiederanmelden) {
        // Statt der JSON-Antwort schickt Moodle eine abgelaufene Sitzung auch
        // auf die Anmeldeseite.
        final ziel = _umleitung(r);
        if (ziel != null && _istAnmeldeseite(ziel)) throw SsoSitzungAbgelaufen();
      } else if (_sso) {
        // Ein Dienst kann schreiben (ein Aufruf mit Wirkung): Unter SSO wartet
        // und wiederholt er nie, die Lehrkraft bekommt die Bitte (E41, E37).
        final ziel = _umleitung(r);
        if (ziel != null && _istAnmeldeseite(ziel)) {
          _ssoAbgelaufenMelden(_ssoAblaufGrund);
          throw SsoSitzungAbgelaufen();
        }
      }
      if (r.status == 403) throw DienstVerboten(name);
      // Bei einem Serverfehler kann Moodle schon geschrieben haben (E37).
      // Der JSON-Inhalt darf weder Erfolg noch eine Wiederholung auslösen.
      if (r.status >= 500) throw MoodleFehler('$name: HTTP ${r.status}.');
      Object? j;
      try {
        j = jsonDecode(r.text);
      } catch (_) {
        throw MoodleFehler('$name: keine JSON-Antwort (HTTP ${r.status}).');
      }
      final eintrag = j is List && j.isNotEmpty && j.first is Map ? j.first as Map : null;
      final fehler = eintrag?['error'] == true && eintrag?['exception'] is Map
          ? eintrag!['exception'] as Map
          : j is Map && j['error'] != null
          ? j
          : null;
      if (fehler == null && eintrag != null && eintrag['error'] != true) {
        if (name == 'mod_forum_add_discussion_post') {
          // The write response exports only the newly created post, including
          // author metadata. Keep only the fields needed for its verdict.
          final data = eintrag['data'];
          final post = data is Map ? data['post'] : null;
          return <String, Object?>{
            'postid': data is Map ? data['postid'] : null,
            if (post is Map) 'post': _postOnly(post),
          };
        }
        if (name == moodle_dienste.ownPostsService) {
          // Keep the own posts only, before anything else sees the answer.
          final data = eintrag['data'];
          final discussions = data is Map ? data['discussions'] : null;
          if (discussions is! List) throw MoodleFehler('$name: unerwartete Antwort.');
          final own = <Map<String, Object?>>[];
          for (final discussion in discussions) {
            final posts = discussion is Map ? discussion['posts'] : null;
            final mine = posts is Map ? posts['userposts'] : null;
            if (mine is! List) throw MoodleFehler('$name: unerwartete Antwort.');
            own.addAll([for (final post in mine) if (post is Map) _postOnly(post)]);
          }
          return own;
        }
        if (badgeServices.contains(name)) {
          // The answer names the number of awards (and messages with numbers):
          // only the codes of the warnings leave this method.
          final data = eintrag['data'];
          final warnings = data is Map ? data['warnings'] : null;
          if (warnings is! List) throw MoodleFehler('$name: unerwartete Antwort.');
          return <String>[
            for (final w in warnings)
              if (w is Map) '${w['warningcode']}',
          ];
        }
        return eintrag['data'];
      }
      final code = fehler?['errorcode'] is String ? fehler!['errorcode'] as String : null;
      if (versuch == 0 &&
          const {
            'servicerequireslogin',
            'requireloginerror',
            'invalidsesskey',
          }.contains(code)) {
        if (!wiederanmelden) throw SsoSitzungAbgelaufen();
        if (_sso) {
          _ssoAbgelaufenMelden(_ssoAblaufGrund);
          throw SsoSitzungAbgelaufen();
        }
        _sesskey = null;
        await _neuAnmelden(abbruch: abbruch);
        continue;
      }
      // Auch nach der einen Neuanmeldung kein Zugang: kein Sitzungsproblem,
      // sondern ein Recht, das diesem Konto fehlt (siehe kontoHinweis).
      final zugang = const {'requireloginerror', 'nopermissions', 'requirecapability'}.contains(code)
          ? ' Moodle verweigert dem in moocp angemeldeten Konto den Zugriff. $kontoHinweis'
          : '';
      if (name == 'mod_forum_add_discussion_post') {
        // An exception can contain names or server-side content. Also an error
        // after insertion is possible: leave the outcome unknown (E37).
        throw MoodleFehler('Moodle hat die Forumsantwort nicht bestätigt (HTTP ${r.status}).', dienstFehlercode: code);
      }
      if (badgeServices.contains(name)) {
        // The text of an exception can carry server-side content.
        throw MoodleFehler('Moodle hat das Schalten des Badges nicht bestätigt (HTTP ${r.status}'
            '${code == null ? '' : ', Fehlercode $code'}).$zugang', dienstFehlercode: code);
      }
      throw MoodleFehler('$name abgelehnt: ${fehler?['message'] ?? r.text}$zugang', dienstFehlercode: code);
    }
    throw MoodleFehler('$name: Sitzung nicht wiederherzustellen.');
  }

  // ---------------------------------------------------------------------
  // Schreiben
  // ---------------------------------------------------------------------

  /// Sendet ein Formular (application/x-www-form-urlencoded). Folgt keiner
  /// Umleitung -- die Antwort samt Location-Kopf geht an den Aufrufer.
  /// Landet es auf der Anmeldeseite: neu anmelden und SitzungAbgelaufen
  /// werfen; der Aufrufer baut den Vorgang neu auf.
  ///
  /// Ein Einstellungsformular einer Aktivität geht nur durch die letzte
  /// Kontrolle (formular_kontrolle.dart): [aendert] nennt die Felder, die sich
  /// ändern sollen. [nurNachladen]: Der gedrückte Knopf speichert nicht.
  Future<Antwort> senden(String pfad, Felder formular, {Set<String>? aendert, bool nurNachladen = false}) async {
    _pruefeAngemeldet();
    if (!nurNachladen) await _vorDemSpeichern(pfad, formular, aendert);
    final r = await _roh('POST', _adresse(pfad), formular: wieBrowser(formular));
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// Sendet ein Formular wie [senden], für [aufrufer] (ein Plugin, das über
  /// eine Zusatzadresse schreibt, plugin/moodle_schreiben.dart): Dessen Listen
  /// prüfen die Adresse, seine Zeile steht im Protokoll, und mehr als
  /// [hoechstens] Bytes Antwort liest es nicht. Folgt keiner Umleitung und
  /// wiederholt nichts: Ob ein Formular angekommen ist, weiß nach einem Fehler
  /// niemand. Landet es auf der Anmeldeseite, meldet die App neu an und wirft
  /// [SitzungAbgelaufen]; gesendet wird dann nichts mehr.
  Future<Antwort> sendenAls(Aufrufer aufrufer, Uri uri, Felder formular, {int? hoechstens}) async {
    _pruefeAngemeldet();
    final r = await _roh('POST', _ausUri(uri), formular: formular, aufrufer: aufrufer, hoechstens: hoechstens);
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  Future<void> _vorDemSpeichern(String pfad, Felder formular, Set<String>? aendert) async {
    if (pfad.split('?').first.endsWith('/course/modedit.php')) await letzteKontrolle(lesen, formular, aendert);
  }

  /// Ruft eine Adresse per GET auf, ohne Umleitungen zu folgen: für Aktionen,
  /// die Moodle als Link mit sesskey anbietet und nach denen es auf eine
  /// Ansichtsseite umleitet (etwa Buchkapitel löschen). Der Umleitung zu
  /// folgen hieße, eine Seite abzurufen, die niemand braucht.
  Future<Antwort> aufrufen(String pfadMitQuery) async {
    _pruefeAngemeldet();
    final r = await _roh('GET', _adresse(pfadMitQuery));
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// Wie [aufrufen], für [aufrufer]: Dessen Listen prüfen die Adresse.
  Future<Antwort> aufrufenAls(Aufrufer aufrufer, Uri uri) async {
    _pruefeAngemeldet();
    final r = await _roh('GET', _ausUri(uri), aufrufer: aufrufer);
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// Lädt eine Datei hoch (multipart/form-data). Eine Sicherungsdatei (.mbz) darf
  /// nur die Wiederherstellung hochladen ([sicherung]: true), und dann muss es auch
  /// eine sein: Sonst hinge der allgemeine Upload eine Sicherung an eine Aktivität,
  /// an der Prüfung des Archivs vorbei. Die Positivliste sieht das Ziel nicht.
  Future<Antwort> hochladen(
    String pfadMitQuery,
    Felder felder,
    Anhang datei, {
    bool sicherung = false,
  }) async {
    final istSicherung = datei.dateiname.toLowerCase().endsWith('.mbz');
    if (istSicherung != sicherung) {
      throw MoodleFehler(istSicherung
          ? 'Eine Sicherungsdatei (.mbz) lädt nur die Wiederherstellung hoch, nach der Prüfung des Archivs; '
              'an eine Aktivität gehört sie nicht. Nichts gesendet.'
          : 'Als Sicherung hochgeladen wird nur eine .mbz-Datei. Nichts gesendet.');
    }
    _pruefeAngemeldet();
    final r = await _roh(
      'POST',
      _adresse(pfadMitQuery),
      formular: felder,
      anhang: datei,
    );
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// Downloads a backup file (path with `?forcedownload=1`) as a stream to
  /// [ziel]. It is written to `<ziel>.teil` first and renamed only when the
  /// response has ended properly: with an announced size, the bytes received
  /// must match it; without one, the file is taken only from a chunked
  /// response, whose end mark shows that the connection was not cut off. That
  /// does not prove that the server sent the whole file; the caller checks the
  /// archive (`archivPruefen`). On every error the part file is removed. An
  /// existing file is never overwritten. Returns the number of bytes. It loads
  /// no more than [maxBytes]: an announced size is checked before loading, and
  /// every piece counts while loading, so that a file delivering more than
  /// announced cannot fill the disk ([DownloadZuGross]).
  ///
  Future<int> herunterladen(String pfadMitQuery, File ziel, {int maxBytes = archivGrenzeStandard}) async {
    _pruefeAngemeldet();
    return _herunterladen(_adresse(pfadMitQuery), ziel, maxBytes, _werkzeuge, null);
  }

  /// Wie [herunterladen], für [aufrufer] (ein Plugin, plugin/moodle_lesen.dart):
  /// Dessen Listen prüfen die Adresse, und seine Zeile steht im Protokoll.
  /// Erfüllt sich [abbruch], hört das Laden beim nächsten Stück auf, und der
  /// Teil verschwindet. Mit [groesseNoetig] false nimmt es auch eine Datei
  /// ohne angekündigte Größe an (ein Skript, das eine Datei erzeugt, nennt
  /// sie oft nicht); [maxBytes] zählt dann beim Laden mit. Mit
  /// [umleitungenFolgen] folgt es Umleitungen, höchstens
  /// [umleitungenHoechstens], und prüft jedes Ziel vor dem Senden mit den
  /// Listen des [aufrufer], wie die Adresse selbst; ein Ziel, das sie nicht
  /// zulassen, oder die Anmeldeseite beendet den Download als Fehler, bevor
  /// etwas abgelegt ist. Ohne folgt es keiner, wie [herunterladen].
  Future<int> herunterladenAls(
    Aufrufer aufrufer,
    Uri uri,
    File ziel, {
    int maxBytes = archivGrenzeStandard,
    Future<void>? abbruch,
    bool groesseNoetig = true,
    bool umleitungenFolgen = false,
  }) async {
    _pruefeAngemeldet();
    return _herunterladen(
      _ausUri(uri),
      ziel,
      maxBytes,
      aufrufer,
      abbruch,
      groesseNoetig: groesseNoetig,
      umleitungen: umleitungenFolgen ? umleitungenHoechstens : 0,
    );
  }

  /// Wie vielen Umleitungen ein Download mit `umleitungenFolgen` höchstens
  /// folgt; so viele wie das Lesen ([_mitUmleitungen]) und das Schreiben
  /// eines Plugins über eine Zusatzadresse.
  static const umleitungenHoechstens = 8;

  Future<int> _herunterladen(
    String adresse,
    File ziel,
    int maxBytes,
    Aufrufer aufrufer,
    Future<void>? abbruch, {
    bool groesseNoetig = true,
    int umleitungen = 0,
  }) async {
    var abgebrochen = false;
    unawaited(abbruch?.then((_) => abgebrochen = true));
    final startPfad = _pruefePositivliste(aufrufer, 'GET', adresse, null, null);
    if (await ziel.exists()) {
      throw MoodleFehler('Zieldatei existiert schon; nichts überschrieben.');
    }
    final teil = File('${ziel.path}.teil');
    final client = HttpClient()
      ..userAgent = 'moocp (lokal)'
      ..connectionTimeout = verbindungsgrenze;
    RandomAccessFile? senke;
    var fertig = false;
    // Die Adresse der Anfrage, die gerade läuft, und ihr Moodle-Pfad; nach
    // einer Umleitung das Ziel.
    var aktuell = adresse;
    var aktuellPfad = startPfad;
    try {
      HttpClientResponse res;
      for (var gefolgt = 0;; gefolgt++) {
        final req = await client.getUrl(Uri.parse(aktuell));
        req.followRedirects = false;
        _cookies.forEach((k, v) => req.cookies.add(Cookie(k, v)));
        res = await mitAntwortgrenze(req.close(), _antwortgrenze, timer: _antwortTimer);
        _protokolliere(aufrufer, Art.moodle, 'GET', aktuellPfad, res.statusCode);
        final ort = res.statusCode >= 300 && res.statusCode < 400 ? res.headers.value(HttpHeaders.locationHeader) : null;
        if (umleitungen == 0 || ort == null) break;
        await mitAntwortgrenze(res.drain<void>(), _antwortgrenze, timer: _antwortTimer);
        if (gefolgt >= umleitungen) throw MoodleFehler('Zu viele Umleitungen ab ${aufrufer.pfadImProtokoll(startPfad)}; nichts übernommen.');
        // Der Location-Kopf roh, gegen den Moodle-Pfad aufgelöst: Was nicht
        // zur Instanz gehört, wird nicht gefragt.
        final naechste = moodlePfadAufgeloest(_instanz!, _instanz!.relativ(aktuell)!, ort);
        if (naechste == null) {
          throw AnfrageGesperrt('Der Download leitet auf eine Adresse außerhalb dieser Moodle-Instanz um; nichts übernommen.');
        }
        if (_istAnmeldeseite(naechste)) {
          throw MoodleFehler('Der Download leitet auf die Anmeldeseite um (Sitzung abgelaufen?); nichts übernommen.');
        }
        // Jedes Ziel wie die Adresse selbst, bevor es gefragt wird.
        aktuell = _adresse(naechste);
        aktuellPfad = _pruefePositivliste(aufrufer, 'GET', aktuell, null, null);
      }
      if (res.statusCode != 200) {
        throw MoodleFehler('Download abgelehnt (HTTP ${res.statusCode}).');
      }
      if (res.headers.contentType?.mimeType == 'text/html') {
        throw MoodleFehler(
          'Download liefert eine Seite statt einer Datei (Anmeldung abgelaufen?).',
        );
      }
      final erwartet = res.contentLength;
      // A chunked body carries its own end mark, and dart:io reports a
      // connection that closes before it: a connection that was cut off is
      // noticed without an announced size (#595). Without a size and without
      // an end mark nothing shows where the file ends; then nothing is taken.
      if (erwartet < 0 && groesseNoetig && !res.headers.chunkedTransferEncoding) {
        throw MoodleFehler(
          'Moodle nennt die Größe der Datei nicht; nicht übernommen.',
        );
      }
      if (erwartet > maxBytes) throw DownloadZuGross(maxBytes);
      // Opened and written with await, not through an IOSink: an IOSink
      // opens the file in the background, and a failure there (folder gone,
      // no rights) surfaced as an uncaught error beside the one close()
      // reports. Here every failure reaches the FileSystemException branch.
      senke = await teil.open(mode: FileMode.writeOnly);
      var gelesen = 0;
      await for (final d in stromMitAntwortgrenze(res, _antwortgrenze, timer: _antwortTimer)) {
        if (abgebrochen) throw MoodleFehler('Abgebrochen; nichts übernommen.');
        gelesen += d.length;
        if (gelesen > maxBytes) throw DownloadZuGross(maxBytes);
        await senke.writeFrom(d);
      }
      final s = senke;
      senke = null;
      await s.close();
      if (erwartet >= 0 && gelesen != erwartet) {
        throw MoodleFehler(
          'Die Datei ist unvollständig ($gelesen von $erwartet Bytes).',
        );
      }
      if (abgebrochen) throw MoodleFehler('Abgebrochen; nichts übernommen.');
      await teil.rename(ziel.path);
      fertig = true;
      return gelesen;
    } on SocketException catch (e) {
      protokoll.eintrag(Art.fehler, 'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: nicht erreichbar');
      throw MoodleNichtErreichbar('Moodle nicht erreichbar: ${e.message}');
    } on TimeoutException {
      protokoll.eintrag(
        Art.fehler,
        'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: keine Antwort innerhalb der Zeitgrenze',
      );
      throw MoodleNichtErreichbar(
        'Moodle antwortet nicht (${startPfad.path}). Später noch einmal versuchen.',
      );
    } on FileSystemException catch (e) {
      // Writing the part file or renaming it failed on this computer. Before
      // the IOException branch: that one would blame Moodle and suggest a
      // retry. Only the type goes into the log, no path (downloads folder).
      protokoll.eintrag(
        Art.fehler,
        'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: Datei nicht gespeichert (${e.runtimeType})',
      );
      throw DownloadNotSaved(e);
    } on IOException catch (e) {
      protokoll.eintrag(
        Art.fehler,
        'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: Verbindung abgebrochen (${e.runtimeType})',
      );
      throw MoodleNichtErreichbar(
        'Verbindung zu Moodle abgebrochen (${e.runtimeType}). Später noch einmal versuchen.',
      );
    } finally {
      client.close(force: true);
      try {
        await senke?.close();
      } catch (_) {}
      // A failure here (a locked part file on Windows) must not replace the
      // error that ended the download; it is logged, and that error stays.
      try {
        if (!fertig && await teil.exists()) await teil.delete();
      } on FileSystemException catch (e) {
        protokoll.eintrag(
          Art.fehler,
          'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: unvollständige Datei nicht gelöscht (${e.runtimeType})',
        );
      }
    }
  }

  Future<void> _pruefeSitzungNachSchreiben(Antwort r) async {
    // Hier ohne Ausnahme für ein fremdes Ziel: Gesendet ist schon. Ein
    // fremdes Ziel ist keine Anmeldeseite; [umleitungsziel] meldet es dem
    // Aufrufer.
    final ort = r.status >= 300 && r.status < 400 ? r.ort : null;
    final ziel = ort == null ? null : r.moodlePfadVon(ort);
    final json = (r.inhaltstyp ?? '').contains('json') ? r.text : '';
    if ((ziel != null && _istAnmeldeseite(ziel)) ||
        json.contains('requireloginerror') ||
        json.contains('invalidsesskey')) {
      // Eine SSO-Sitzung erneuert nur die Lehrkraft, und das Formular ging
      // schon hinaus: Hier wartet nichts (der Ausgang bleibt für E37 so, wie
      // ihn der Schreibvorgang kennt), die Lehrkraft bekommt die Bitte, und
      // der Vorgang beginnt nach der neuen Anmeldung von vorn.
      if (_sso) {
        _ssoAbgelaufenMelden(_ssoAblaufGrund);
        throw SsoSitzungAbgelaufen();
      }
      await _neuAnmelden();
      throw SitzungAbgelaufen();
    }
  }

  /// Ob der Moodle-Pfad [moodlePfad] die Anmeldeseite ist, mit oder ohne Query.
  bool _istAnmeldeseite(String moodlePfad) => moodlePfad.split('?').first == '/login/index.php';

  Future<Antwort> _mitUmleitungen(String start, Aufrufer aufrufer, int? hoechstens, [Future<void>? abbruch]) async {
    var adresse = start;
    String? startPfad;
    // Die erste Anfrage und danach höchstens [umleitungenHoechstens] Ziele.
    for (var i = 0; i <= umleitungenHoechstens; i++) {
      final r = await _roh('GET', adresse, aufrufer: aufrufer, hoechstens: hoechstens, abbruch: abbruch);
      startPfad ??= r.pfad;
      // Gelesen wird nur: Ein Ziel außerhalb der Instanz wird nie gefragt,
      // wie jede andere Adresse außerhalb ([_ausserhalb]).
      final ort = r.status >= 300 && r.status < 400 ? r.ort : null;
      if (ort != null && r.moodlePfadVon(ort) == null) throw _ausserhalb(ort);
      final ziel = _umleitung(r);
      if (ziel == null) return r;
      // Umleitung auf die Anmeldeseite: nicht folgen, Aufrufer entscheidet.
      if (_istAnmeldeseite(ziel)) {
        return Antwort(r.status, Uri.parse(_adresse(ziel)), Uint8List(0), null, pfad: ziel, instanz: _instanz);
      }
      adresse = _adresse(ziel);
    }
    throw MoodleFehler('Zu viele Umleitungen ab ${startPfad?.split('?').first}');
  }

  /// Das Ziel einer Umleitung als Moodle-Pfad (ohne Rechner und Basispfad),
  /// null ohne Umleitung. Zeigt sie aus der Instanz hinaus, wirft es: Gefolgt
  /// wird dorthin nie. Kein [AnfrageGesperrt], denn die Anfrage davor hat
  /// Moodle gesehen -- nach einem Schreibvorgang ist der Ausgang offen (E37).
  Uri? umleitungsziel(Antwort r) {
    final ziel = _umleitung(r);
    return ziel == null ? null : _alsUri(ziel);
  }

  /// Der Location-Kopf roh, gegen den Moodle-Pfad der Antwort aufgelöst
  /// ([Antwort.moodlePfadVon]); null ohne Umleitung.
  String? _umleitung(Antwort r) {
    if (r.status < 300 || r.status >= 400) return null;
    final ort = r.ort;
    if (ort == null) return null;
    return r.moodlePfadVon(ort) ??
        (throw MoodleFehler('Moodle leitet auf eine Adresse außerhalb dieser Moodle-Instanz um; nicht gefolgt.'));
  }

  /// Die Adresse, die für den Moodle-Pfad [pfadMitQuery] hinausgeht
  /// ([Instanzadresse.absolut]); eine ganze Adresse bleibt, wie sie ist, und
  /// die Prüfung vor dem Senden entscheidet über sie.
  String _adresse(String pfadMitQuery) => _instanz!.absolut(pfadMitQuery);

  /// Eine Uri, die ein Plugin über die App reicht (lesenAls, sendenAls,
  /// herunterladenAls), als Adresse: Ohne Schema ist sie ein Moodle-Pfad. Den
  /// rohen Pfad hat pluginAdresse (plugin/moodle_lesen.dart) vorher in
  /// Normalform geprüft; die Prüfung vor dem Senden gilt danach wie für jede
  /// Adresse.
  String _ausUri(Uri uri) => _adresse('$uri');

  /// Ein Moodle-Pfad als Uri, für die Listen und das Protokoll. Er hat die
  /// Prüfung der Instanz bestanden (Normalform, nur erlaubte Zeichen); was
  /// Uri.parse trotzdem nicht liest, ist gesperrt.
  static Uri _alsUri(String moodlePfad) {
    try {
      return Uri.parse(moodlePfad);
    } on FormatException {
      throw AnfrageGesperrt('Gesperrt: Adresse nicht lesbar.');
    }
  }

  // ---------------------------------------------------------------------
  // Eine einzelne Anfrage -- hier sitzt die Positivliste
  // ---------------------------------------------------------------------

  /// Die Sperre für eine Adresse, die nicht zur Instanz gehört, ohne ihren
  /// Pfad im Text: Er kann Daten tragen. Der Rechner nur zur Unterscheidung
  /// in der Meldung, nicht zur Entscheidung.
  AnfrageGesperrt _ausserhalb(String adresse) {
    final rechner = Uri.tryParse(adresse)?.host ?? '';
    final instanz = _instanz;
    return AnfrageGesperrt(
      instanz != null && (rechner.isEmpty || rechner.toLowerCase() == instanz.host)
          ? 'Gesperrt: Adresse außerhalb dieser Moodle-Instanz (anderer Port, anderes Schema, '
              'anderer Ordner, Benutzerkennung oder Pfad nicht in Normalform).'
          : 'Gesperrt: fremder Rechner oder kein https ($rechner).',
    );
  }

  /// Die Prüfung vor dem Senden, für jede Anfrage dieselbe -- auch für den
  /// Download. Zuerst die Instanz (E40): [adresse] geht roh an
  /// [Instanzadresse.relativ], das Schema, Rechner, Port und Basispfad
  /// vergleicht und nicht normalisierte Pfade ablehnt (https ist Pflicht,
  /// http nur für die Testinstanz aus [fuerTest]). Dann sehen die Listen des
  /// [aufrufer] den Moodle-Pfad ohne Basispfad; was auf ihnen steht und wie
  /// die Ablehnung im Protokoll lautet, sagt er. Liefert diesen Pfad.
  Uri _pruefePositivliste(
    Aufrufer aufrufer,
    String methode,
    String adresse,
    Felder? formular,
    String? rumpf, [
    Anhang? anhang,
  ]) {
    final eigen = _instanz?.relativ(adresse);
    if (eigen == null) throw _ausserhalb(adresse);
    final uri = _alsUri(eigen);
    final regel = aufrufer.gesperrtDurch(uri);
    if (regel != null) {
      protokoll.eintrag(Art.gesperrt, aufrufer.sperrzeile(methode, uri, regel));
      throw AnfrageGesperrt(aufrufer.sperrmeldung(uri, regel));
    }
    if (aufrufer.erlaubt(methode, uri, formular, rumpf, anhang)) return uri;
    protokoll.eintrag(
      Art.gesperrt,
      aufrufer.ablehnzeile(methode, uri, formular),
    );
    throw AnfrageGesperrt(aufrufer.ablehnmeldung(methode, uri));
  }

  /// Ab dieser Größe von gesendeter oder empfangener Nutzlast nennt das
  /// Protokoll Dauer und Größen (#89); kleine, schnelle Anfragen bleiben eine
  /// kurze Zeile. Nur Zahlen, nie Inhalte (A4).
  static const int nutzlastAb = 100 * 1024;

  /// Der Zusatz zur Protokollzeile mit Dauer sowie gesendeten und empfangenen
  /// Byte, wenn die Anfrage langsam war oder eine Nutzlast ab [nutzlastAb]
  /// hatte; sonst leer.
  String _nutzlastHinweis(Duration dauer, int gesendet, int empfangen) {
    final langsam = dauer >= _langsamAb;
    if (!langsam && gesendet < nutzlastAb && empfangen < nutzlastAb) return '';
    return ' (${langsam ? 'langsam: ' : ''}${dauer.inMilliseconds} ms, gesendet $gesendet Byte, empfangen $empfangen Byte)';
  }

  /// Trägt eine gestellte Anfrage ins Protokoll ein, für jede Anfrage
  /// dieselbe -- auch für den Download: die Zeile des [aufrufer], der Status
  /// und, was ein Schutzdienst dazu sagt ([hinweis]).
  void _protokolliere(
    Aufrufer aufrufer,
    Art art,
    String methode,
    Uri uri,
    int status, {
    Anhang? anhang,
    bool browser = false,
    String hinweis = '',
  }) {
    protokoll.eintrag(
      art,
      '${browser ? 'Browser: ' : ''}${aufrufer.anfragezeile(methode, uri, anhang)}'
      ' → $status$hinweis',
    );
  }

  /// Eine Anfrage des Browsers für ein Bildschirmfoto (bildschirmfoto.dart):
  /// geprüft gegen die Liste für Bildschirmfotos (browserliste.dart) statt
  /// gegen die Positivliste, gestellt mit der Sitzung der App -- das Cookie
  /// verlässt die App nicht. Umleitungen gehen an den Browser zurück; er
  /// folgt ihnen mit einer neuen Anfrage, die wieder hier geprüft wird.
  Future<Antwort> fuerBrowser(
    String methode,
    String adresse, {
    required Set<String> seiten,
    String? rumpf,
    bool dokument = false,
  }) {
    _pruefeAngemeldet();
    final (weg, grund) = browserPruefen(
      methode,
      adresse,
      instanz: _instanz!,
      seiten: seiten,
      dokument: dokument,
      rumpf: rumpf,
    );
    if (weg != BrowserWeg.ueberApp) {
      // Eine Adresse außerhalb der Instanz ohne Pfad: Er kann Daten tragen.
      final eigen = _instanz!.relativ(adresse);
      final wo = eigen == null ? '(außerhalb der Instanz)' : adresseOhneWerte(_alsUri(eigen));
      protokoll.eintrag(Art.gesperrt, 'Browser gesperrt: $methode $wo ($grund)');
      throw MoodleFehler('Gesperrt: $methode ${wo.split('?').first} ($grund).');
    }
    return _roh(methode, adresse, rumpf: rumpf, browser: true);
  }

  /// Ob sich [f] schon erfüllt hat, ohne zu warten.
  static Future<bool> _erfuellt(Future<void> f) async {
    var fertig = false;
    unawaited(f.then((_) => fertig = true, onError: (_) => fertig = true));
    await Future<void>.delayed(Duration.zero);
    return fertig;
  }

  Future<Antwort> _roh(
    String methode,
    String adresse, {
    Felder? formular,
    Anhang? anhang,
    String? rumpf,
    bool browser = false,
    Aufrufer? aufrufer,
    int? hoechstens,
    Future<void>? abbruch,
  }) async {
    // Ohne Angabe die App selbst -- auch die Anmeldung, wenn ein Plugin sie
    // ausgelöst hat.
    aufrufer ??= _werkzeuge;
    // Anfragen des Browsers sind in fuerBrowser geprüft, gegen ihre eigene
    // Liste; die Sperrliste gilt dort zuerst wie hier. Die Zuordnung zur
    // Instanz gilt für beide. [pfad] ist der Moodle-Pfad ohne Basispfad: für
    // die Listen, das Protokoll und die Antwort.
    final Uri pfad;
    if (browser) {
      final eigen = _instanz?.relativ(adresse);
      if (eigen == null) throw AnfrageGesperrt('Gesperrt: Adresse außerhalb dieser Moodle-Instanz.');
      pfad = _alsUri(eigen);
    } else {
      pfad = _pruefePositivliste(aufrufer, methode, adresse, formular, rumpf, anhang);
    }
    final uri = Uri.parse(adresse);
    final client = HttpClient()
      ..userAgent = 'moocp (lokal)'
      ..connectionTimeout = verbindungsgrenze;
    final dauer = Stopwatch()..start();
    final abmeldungen = _abmeldungen;
    var phase = 'Verbindung';
    var empfangen = 0;
    var gesendet = 0;
    final dienst = pfad.queryParameters['info'];
    final schreibt = rumpf != null
        ? schreibendeDienste.contains(dienst)
        : methode != 'GET' || pfad.queryParameters.containsKey('sesskey');
    // Nur eine lesende Anfrage lässt sich abbrechen: Eine schreibende, mitten
    // im Senden geschlossen, hätte einen unklaren Ausgang (E37).
    var abgebrochen = false;
    if (abbruch != null && !schreibt) {
      unawaited(
        abbruch.then((_) {
          abgebrochen = true;
          client.close(force: true);
        }),
      );
    }
    MoodleAbgebrochen abbruchFehler() {
      protokoll.eintrag(Art.info, '$methode ${aufrufer!.pfadImProtokoll(pfad)}: abgebrochen, niemand wartet mehr auf die Antwort (Phase $phase, ${dauer.elapsedMilliseconds} ms)');
      return MoodleAbgebrochen();
    }
    // [schicht] nennt, wer abgebrochen hat, soweit der Fehler es belegt. Drei
    // Schichten können einen langen Vorgang beenden: die Zeitgrenze dieser App
    // je Anfrage ([_antwortgrenze], 2 min), Moodle oder das Netz dazwischen
    // und das Zeitlimit des KI-Werkzeugs für den ganzen Aufruf
    // ([clientZeitlimit] in einrichtung.dart, 65 min). Das Letzte sieht die App
    // nicht; kommt ein Fehler von hier, war es nicht dieses Limit. Ohne Beleg
    // steht „Schicht nicht ermittelbar“ da (#89).
    MoodleNichtErreichbar transportFehler(String grund, {String schicht = 'Schicht nicht ermittelbar'}) {
      final diagnose = '$grund ($schicht; Phase $phase, ${dauer.elapsedMilliseconds} ms, gesendet $gesendet Byte, empfangen $empfangen Byte)';
      protokoll.eintrag(Art.fehler, '$methode ${aufrufer!.pfadImProtokoll(pfad)}: $diagnose');
      return MoodleNichtErreichbar('$diagnose. ${schreibt
          ? 'Ausgang unklar: Moodle kann bereits gespeichert haben. Nicht blind wiederholen; den Vorgang beziehungsweise Speicherstand lesend prüfen.'
          : 'Moodle nicht erreichbar. Später erneut lesen.'}');
    }
    try {
      if (abgebrochen || (abbruch != null && !schreibt && await _erfuellt(abbruch))) throw abbruchFehler();
      final req = await client.openUrl(methode, uri);
      req.followRedirects = false;
      _cookies.forEach((k, v) => req.cookies.add(Cookie(k, v)));
      if (anhang != null) {
        final grenze =
            'moocp${Random.secure().nextInt(1 << 32).toRadixString(16)}';
        req.headers.contentType = ContentType(
          'multipart',
          'form-data',
          parameters: {'boundary': grenze},
        );
        final b = BytesBuilder();
        void zeile(String s) => b.add(utf8.encode('$s\r\n'));
        for (final e in formular ?? const <MapEntry<String, String>>[]) {
          zeile('--$grenze');
          zeile('Content-Disposition: form-data; name="${e.key}"');
          zeile('');
          zeile(e.value);
        }
        zeile('--$grenze');
        zeile(
          'Content-Disposition: form-data; name="${anhang.feld}"; '
          'filename="${anhang.dateiname.replaceAll('"', '')}"',
        );
        zeile('Content-Type: ${anhang.mime}');
        zeile('');
        b.add(anhang.bytes);
        zeile('');
        zeile('--$grenze--');
        final body = b.takeBytes();
        req.contentLength = body.length;
        gesendet = body.length;
        req.add(body);
      } else if (rumpf != null) {
        final body = utf8.encode(rumpf);
        req.headers.contentType = ContentType(
          'application',
          'json',
          charset: 'utf-8',
        );
        req.contentLength = body.length;
        gesendet = body.length;
        req.add(body);
      } else if (formular != null) {
        final body = utf8.encode(
          formular
              .map(
                (e) =>
                    '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
              )
              .join('&'),
        );
        req.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
          charset: 'utf-8',
        );
        req.contentLength = body.length;
        gesendet = body.length;
        req.add(body);
      }
      phase = 'Senden/Antwortkopf';
      final res = await mitAntwortgrenze(req.close(), _antwortgrenze, timer: _antwortTimer);
      phase = 'Antwortinhalt';
      // Abgebrochen, etwa durch Abmelden: keine Cookies der beendeten Sitzung
      // übernehmen.
      if (abgebrochen) throw abbruchFehler();
      var neuerStand = false;
      if (abmeldungen == _abmeldungen) {
        for (final c in res.cookies) {
          if (c.value.isEmpty || c.value == 'deleted') {
            neuerStand |= _cookies.remove(c.name) != null;
          } else {
            neuerStand |= _cookies[c.name] != c.value;
            _cookies[c.name] = c.value;
          }
        }
      }
      if (neuerStand) _ssoStandMelden();
      final bytes = BytesBuilder(copy: false);
      var zuGross = false;
      await for (final d in stromMitAntwortgrenze(res, _antwortgrenze, timer: _antwortTimer)) {
        if (hoechstens != null && bytes.length + d.length > hoechstens) {
          // Nicht weiterlesen: Das Verlassen der Schleife beendet die Antwort,
          // und die Verbindung schließt finally.
          zuGross = true;
          break;
        }
        bytes.add(d);
        empfangen += d.length;
      }
      if (zuGross) {
        _protokolliere(aufrufer, Art.moodle, methode, pfad, res.statusCode, hinweis: ' (zu groß, abgebrochen)');
        throw AntwortZuGross(hoechstens!, res.statusCode);
      }
      if (abgebrochen) throw abbruchFehler();
      final roh = bytes.takeBytes();
      final schutz = schutzErkennen(
        res.statusCode,
        server: res.headers.value(HttpHeaders.serverHeader),
        mitigated: res.headers.value('cf-mitigated'),
        text: utf8.decode(roh, allowMalformed: true),
      );
      // Ray-ID nur aus dem Kopf, keine Werte aus Anfrage oder Antwort.
      final ray = res.headers.value('cf-ray');
      final a = Antwort(
        res.statusCode,
        uri,
        roh,
        res.headers.contentType?.mimeType,
        ort: res.headers.value(HttpHeaders.locationHeader),
        schutz: schutz,
        pfad: _instanz!.relativ(adresse),
        instanz: _instanz,
        notCacheable: res.headers[HttpHeaders.cacheControlHeader]?.any(
              (v) => RegExp(r'\bno-(cache|store)\b', caseSensitive: false).hasMatch(v),
            ) ??
            false,
      );
      if (a.inhaltstyp == 'text/html' && _angemeldet) {
        final s = RegExp(r'"sesskey":"(\w+)"').firstMatch(a.text)?.group(1);
        if (s != null) _sesskey = s;
        final id = int.tryParse(
          RegExp(r'"userId":(\d+)').firstMatch(a.text)?.group(1) ?? '',
        );
        if (id != null && id > 1) _eigeneId = id;
        if (_lehrkraft.isEmpty) _lehrkraft.addAll(lehrkraftNamenIn(a.text));
      }
      // Ins Protokoll: Methode, Pfad, Status. Keine Formularwerte, keine
      // Cookies, keine Parameterwerte der Anmeldung.
      // Lesende Dienstaufrufe (JSON-Rumpf) sind zwar POST, schreiben aber
      // nichts; ein GET mit sesskey dagegen ist eine Aktion.
      _protokolliere(
        aufrufer,
        schreibt ? Art.schreiben : Art.moodle,
        methode,
        pfad,
        res.statusCode,
        anhang: anhang,
        browser: browser,
        hinweis:
            '${_nutzlastHinweis(dauer.elapsed, gesendet, empfangen)}${switch (schutz) {
              Schutz.pruefung => ' (Schutzdienst: Prüfung verlangt',
              Schutz.sperre => ' (Schutzdienst: abgewiesen',
              null => '',
            }}${schutz == null ? '' : '${ray == null ? '' : ', Ray-ID $ray'})'}',
      );
      // Die Seite des Schutzdienstes ist keine Antwort von Moodle; als solche
      // gelesen, sähe sie wie ein fehlendes Recht oder eine leere Seite aus.
      // Der Browser für Bildschirmfotos bekommt sie wie jede Antwort.
      if (schutz != null && !browser) {
        throw SchutzPruefung(sperre: schutz == Schutz.sperre);
      }
      return a;
    } on MoodleAbgebrochen {
      rethrow;
    } on SocketException {
      if (abgebrochen) throw abbruchFehler();
      // In der Phase „Verbindung“ wurde nichts getrennt: Sie kam nie zustande
      // (verweigert, Name nicht aufgelöst, Netz weg).
      throw transportFehler(
        'Verbindung abgebrochen (SocketException)',
        schicht: phase == 'Verbindung'
            ? 'Schicht: Verbindung nicht aufgebaut (Netz oder Moodle-Server)'
            : 'Schicht: Netz oder Moodle-Server, die Verbindung wurde getrennt',
      );
    } on TimeoutException {
      if (abgebrochen) throw abbruchFehler();
      throw transportFehler(
        'Keine Antwort innerhalb der Zeitgrenze (${_antwortgrenze.inSeconds} s)',
        schicht: 'Schicht: Zeitgrenze der App je Anfrage, Moodle oder das Netz antwortete nicht rechtzeitig',
      );
    } on IOException catch (e) {
      if (abgebrochen) throw abbruchFehler();
      // Nur der Typ: Betriebssystemmeldungen können Instanzadressen enthalten.
      // Eine Gegenseite, die mitten in der Antwort schließt (HttpException),
      // ist Netz oder Moodle-Server; bei anderen Fehlern bleibt es offen.
      throw transportFehler(
        'Verbindung abgebrochen (${e.runtimeType})',
        schicht: e is HttpException ? 'Schicht: Netz oder Moodle-Server, die Verbindung wurde getrennt' : 'Schicht nicht ermittelbar',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Die Query einer Adresse für das Protokoll, mit „?“ davor: der sesskey als
  /// „…“, die Query der Anmeldeseite ganz als „…“.
  static String querySicher(Uri uri) {
    if (uri.query.isEmpty) return '';
    if (uri.path == '/login/index.php') return '?…';
    // Der sesskey ist ein Schlüssel der Sitzung: nicht ins Protokoll.
    return '?${uri.query.replaceAll(RegExp(r'sesskey=[^&]*'), 'sesskey=…')}';
  }
}

/// Der Wächter einer SSO-Sitzung ([SitzungsWaechter]) fragt Moodles eigene
/// Sitzungsdienste (E41) über den Zugang.
class _SsoQuelle implements SitzungsQuelle {
  _SsoQuelle(this._z);

  final MoodleZugang _z;

  @override
  bool get aufrechterhalten => _z.ssoAufrechterhalten;

  @override
  Future<Duration?> verbleibend(Future<void> abbruch) async {
    final Object? a;
    try {
      // `core_session_time_remaining` liefert {userid, timeremaining} in
      // Sekunden; userid 0 oder keine Restzeit heißt: nicht mehr angemeldet.
      a = await _z._dienst(moodle_dienste.restzeitDienst, {}, abbruch: abbruch, wiederanmelden: false);
    } on SsoSitzungAbgelaufen {
      _z._ssoAbgelaufenMelden(_ssoAblaufGrundKurz);
      return null;
    }
    final id = a is Map ? a['userid'] : null;
    final sekunden = a is Map ? a['timeremaining'] : null;
    if (id is! int || sekunden is! int) {
      throw MoodleFehler('core_session_time_remaining: unerwartete Antwort.');
    }
    if (id <= 0 || sekunden <= 0) {
      _z._ssoAbgelaufenMelden('Die Sitzungszeit bei Moodle ist abgelaufen.');
      return null;
    }
    _z.protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung: noch ${sekunden ~/ 60} Minuten');
    return Duration(seconds: sekunden);
  }

  @override
  Future<void> beruehren(Future<void> abbruch) async {
    try {
      await _z._dienst('core_session_touch', {}, abbruch: abbruch, wiederanmelden: false);
    } on SsoSitzungAbgelaufen {
      _z._ssoAbgelaufenMelden(_ssoAblaufGrundKurz);
      rethrow;
    }
    _z.protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung verlängert');
  }

  @override
  void fehlerMelden(Object fehler) => _z.protokoll.eintrag(
    Art.anmeldung,
    'SSO-Sitzung: Moodle-Dienst nicht erreicht (${fehler.runtimeType}) -- neuer Versuch',
  );

  @override
  Future<bool> warnen(Duration verbleibend, Future<void> abbruch) async {
    final f = _z.ssoWarnung;
    if (f == null) return false;
    return f(verbleibend, abbruch);
  }
}
