// Gemeinsamer Sitzungszustand und Hilfsfunktionen von MoodleZugang.
//
// Hält die Laufzeitdaten einer Sitzung (Instanzadresse, Cookies, Zugangsdaten
// im Arbeitsspeicher, sesskey, Nutzer-ID, Hörer und sitzungsgebundene Mengen),
// ohne selbst Anfragen zu senden.

import 'dart:async';

import 'package:html/parser.dart' as html_parser;

import '../instanzadresse.dart';
import '../moodle_antwort.dart';
import '../sitzungs_waechter.dart';
import '../sso_anmeldung.dart' show SsoStand;

/// Gründe, die die Oberfläche beim Ablauf einer SSO-Sitzung nennt.
const ssoAblaufGrund =
    'Moodle hat die Sitzung beendet, zum Beispiel weil die Sitzungszeit um ist oder der Rechner geschlafen hat.';
const ssoAblaufGrundKurz = 'Moodle hat die Sitzung beendet, zum Beispiel weil der Rechner geschlafen hat.';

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

/// Laufzeitdaten einer [MoodleZugang]-Sitzung, geteilt zwischen Transport,
/// Anmeldung und Dienstaufrufen.
class SitzungsStand {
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
  static const Duration antwortgrenzeStandard = Duration(minutes: 2);

  /// Ab dieser Dauer nennt das Protokoll bei einer Anfrage Dauer und Größe
  /// der Antwort; schnellere Anfragen bleiben unverändert.
  static const Duration langsamAbStandard = Duration(seconds: 5);

  // Nur der Testbau ändert die Fristen ([MoodleZugang.fuerTest]); sonst gelten
  // die Standardwerte.
  Duration antwortgrenze = antwortgrenzeStandard;
  Duration langsamAb = langsamAbStandard;

  /// Stellt die [antwortgrenze] jeder Anfrage (antwortgrenze.dart); die
  /// Vorgabe ist die Uhr des Rechners. Nur der Testbau setzt einen eigenen
  /// ([MoodleZugang.fuerTest]), der die Grenze ablaufen lässt, wenn der Test es
  /// sagt.
  Timer Function(Duration dauer, void Function() ausloesen) antwortTimer = Timer.new;

  /// Die eigene Nutzer-ID, mitgelesen aus M.cfg. Dienste, die eine userid
  /// nehmen, dürfen nur mit dieser aufgerufen werden.
  int? eigeneId;

  /// Die Aktivitäten, die die App seit der Anmeldung einzeln verborgen oder in
  /// einem verborgenen Abschnitt angelegt hat (aktivitaet_anlegen). Solange eine
  /// davon so verborgen ist, gehört sie noch
  /// der Arbeitssitzung: Sie zu füllen fragt erst bei „alle", wie das Anlegen
  /// selbst ([fuellenAb] in kurs.dart). Nur im Speicher -- ein Neustart oder
  /// eine neue Anmeldung vergisst sie, dann fragt die App wieder ab „mittel".
  /// Kopien kommen nicht hinein: Bei ihnen ist der Zeilenvergleich zum
  /// Original der Sinn der Freigabe.
  final Set<int> selbstAngelegt = {};

  /// Kursnummer -> voller Name aus der eigenen Kursliste dieses Zugangs
  /// (kurs.dart). Je Zugang: Zwei Instanzen vergeben dieselben Nummern. Nur im
  /// Speicher, bis zum Abmelden oder zur nächsten Anmeldung.
  final Map<int, String> kursnamen = {};

  /// Die Aktivitäten, die die App seit der Anmeldung sichtbar geschaltet oder
  /// nicht einzeln verborgen angelegt hat (über die Adresse erreichbar, auch in
  /// einem verborgenen Abschnitt):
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
  final Set<String> filterKontexte = {};

  /// Context numbers of courses whose letter steps `notenstufen_lesen` and
  /// `notenstufen_setzen` may read and save: only those letter_steps.dart took
  /// from Moodle itself (M.cfg.contextid of a section). Website and course
  /// category never get in. In memory only, per session.
  final Set<String> letterContexts = {};

  /// Completion progress blocks course_blocks.dart found on the course page.
  /// Only their settings form and their removal are open. In memory only, per
  /// session.
  final Set<({int course, int block})> courseBlocks = {};

  /// Die Instanzadresse (E40): die eingegebene, bereinigte Adresse
  /// ([Instanzadresse.ausAnmeldung]), bei der Anmeldung mit Passwort wie im
  /// Browser. [anmeldeseiteGeprueft] sagt, ob die Anmeldeseite unter ihr
  /// geprüft ist: mit Passwort vor dem Senden (`_anmeldeseiteFuerPasswort` (anmeldung.dart)), im
  /// Browser an der übernommenen Sitzung (`_ssoPruefen` (sso.dart)).
  Instanzadresse? instanz;
  bool anmeldeseiteGeprueft = false;

  /// Die Instanzadresse, zu der ein gespeichertes Passwort gehört
  /// (anmeldedaten.dart, [anmelden]); null bei einem eingetippten. Ist die
  /// Instanzadresse des Profils eine andere, geht das Passwort nicht hinaus (E40).
  Instanzadresse? erwarteteInstanzadresse;
  String? benutzer;
  String? passwort;
  final Map<String, String> cookies = {};
  bool istAngemeldet = false;
  Completer<void>? anmeldungLaeuft;

  /// Die Sitzung stammt aus einer SSO-Anmeldung im Browser (E41): kein Passwort,
  /// keine stille Neuanmeldung, Abmelden auch in Moodle.
  bool sso = false;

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
  bool sitzungEndet = false;

  /// Die gespeicherte Sitzung ist noch nicht bestätigt
  /// ([ssoWiederherstellen]).
  bool sitzungWirdGeprueft = false;

  /// Zählt Abmeldungen: Eine Antwort aus einer beendeten Sitzung ändert nichts
  /// mehr.
  int abmeldungen = 0;

  int anmeldungen = 0;

  /// Ändert sich mit jedem Anmeldeversuch und jedem Abmelden: Wer vorher
  /// gewartet hat, sieht daran, dass er überholt ist.
  int get anmeldeStand => anmeldungen + abmeldungen;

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
  /// Oberfläche öffnet den Browser sichtbar nur nach dem Klick der Lehrkraft;
  /// ohne Fenster nur für deren Selbstanmeldung (E41).
  ///
  /// Der Rückgabewert erfüllt sich, wenn der Dialog zu ist (beantwortet,
  /// verworfen oder geschlossen). Ist er zu, die Sitzung aber noch abgelaufen,
  /// holt der nächste Aufruf, der die Sitzung braucht, den Hinweis noch einmal
  /// (ein „Später“ der Lehrkraft gilt nicht für immer).
  Future<void> Function(String grund, Future<void> erledigt)? ssoAbgelaufenHinweis;

  /// Ob der Dialog zum Ablauf gerade offen ist.
  bool hinweisOffen = false;

  /// Wie lange ein Werkzeugaufruf auf die neue Anmeldung wartet: fünf Minuten,
  /// weniger als das Zeitlimit der KI-Werkzeuge (E21). Nur Tests ändern sie.
  Duration ssoWartefrist = const Duration(minutes: 5);

  /// Die Uhr dieses Zugangs; Tests stellen sie vor.
  TimerFabrik timerFabrik = Timer.new;

  SitzungsWaechter? waechter;

  /// Gesetzt, solange die SSO-Sitzung abgelaufen ist und die Neuanmeldung der
  /// Lehrkraft aussteht.
  Completer<void>? ssoErneuerung;

  /// Nur gesetzt von `fuerTest`: Die Instanz ist eine lokale Testadresse mit
  /// http. Sonst gilt überall https.
  bool testInstanz = false;

  /// Der sesskey der Sitzung, mitgelesen aus jeder HTML-Antwort (M.cfg).
  String? sesskey;

  /// Der Name der angemeldeten Lehrkraft, mitgelesen aus der ersten Seite mit
  /// der Anmeldezeile ([lehrkraftNamenIn]); bei „Anmelden als“ beide Namen.
  /// Nur im Arbeitsspeicher, bis zum Abmelden, und nur für die Datenschutzprüfung
  /// der Plugins (E36, plugin/app_adresse.dart): nie in Protokoll, Datei,
  /// `status` oder einer Antwort.
  final Set<String> lehrkraft = {};

  /// Hörer für erfolgreiche Anmeldungen.
  final List<void Function()> anmeldeHoerer = [];

  /// Called after a silent new login with the stored password (the account
  /// rights are checked again, #328). Not a sign-in by the teacher, so the
  /// listeners above are not called.
  void Function()? sessionRenewed;

  /// Hörer für endgültiges Abmelden.
  final List<void Function()> abmeldeHoerer = [];

  /// Quelltext der zuletzt gelesenen Anmeldeseite (E44).
  String? anmeldeseiteHtml;

  /// Pfad des Theme-Stylesheets (/theme/styles.php/…), gesehen auf der
  /// Anmeldeseite.
  String? themeStylesheet;

  bool get angemeldet => istAngemeldet && ssoErneuerung == null && !sitzungWirdGeprueft;

  void ssoStandMelden() {
    if (!ssoAufrechterhalten || !sso || !angemeldet || sitzungEndet || cookies.isEmpty) return;
    ssoStandGeaendert?.call((instanzadresse: instanz!.anzeige, cookies: Map.of(cookies)));
  }

  void anmeldungMelden() {
    // Eine Anmeldung kann ein anderes Konto sein, auch ohne Abmelden davor.
    kursnamen.clear();
    for (final h in List.of(anmeldeHoerer)) {
      h();
    }
  }

  void pruefeAngemeldet() {
    if (instanz == null || (passwort == null && !sso)) throw NichtAngemeldet();
  }

  /// Ob der Moodle-Pfad [moodlePfad] die Anmeldeseite ist, mit oder ohne Query.
  bool istAnmeldeseite(String moodlePfad) => moodlePfad.split('?').first == '/login/index.php';

  /// Die Adresse, die für den Moodle-Pfad [pfadMitQuery] hinausgeht
  /// ([Instanzadresse.absolut]); eine ganze Adresse bleibt, wie sie ist, und
  /// die Prüfung vor dem Senden entscheidet über sie.
  String adresse(String pfadMitQuery) => instanz!.absolut(pfadMitQuery);

  /// Eine Uri, die ein Plugin über die App reicht (lesenAls, sendenAls,
  /// herunterladenAls), als Adresse: Ohne Schema ist sie ein Moodle-Pfad. Den
  /// rohen Pfad hat pluginAdresse (plugin/moodle_lesen.dart) vorher in
  /// Normalform geprüft; die Prüfung vor dem Senden gilt danach wie für jede
  /// Adresse.
  String ausUri(Uri uri) => adresse('$uri');

  /// Ein Moodle-Pfad als Uri, für die Listen und das Protokoll. Er hat die
  /// Prüfung der Instanz bestanden (Normalform, nur erlaubte Zeichen); was
  /// Uri.parse trotzdem nicht liest, ist gesperrt.
  static Uri alsUri(String moodlePfad) {
    try {
      return Uri.parse(moodlePfad);
    } on FormatException {
      throw AnfrageGesperrt('Gesperrt: Adresse nicht lesbar.');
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

  /// Nur die Form eines Werts für die Fehlersuche (nie der Wert): Zahl, Hex32,
  /// Text aus Buchstaben und Unterstrichen, sonst gemischt, jeweils mit Länge.
  static String wertform(String v) {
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
}

/// Meldung, wenn der Schutzdienst schon die Anmeldung abweist.
const schutzBeiAnmeldung =
    'Der Schutzdienst vor Moodle lässt die App gerade nicht zur Anmeldung. '
    'Das Passwort ist nicht geprüft worden. Später noch einmal versuchen.';
