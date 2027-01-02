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
//
// Die Umsetzung ist nach Aufgaben in lib/moodle/moodle_zugang/ geschnitten:
// sitzung.dart (Zustand), transport.dart (HTTP, Sperr-/Positivliste,
// Schutzdienst), dienst.dart (AJAX-Dienste & Proben) und anmeldung.dart
// (Passwort, SSO, Neuanmelde-Weiche). [MoodleZugang] hält diese Komponenten
// und bildet die stabile öffentliche und vererbbare Schnittstelle.

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:meta/meta.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../einstellungen_ort.dart';
import '../protokoll.dart';
import '../testschalter.dart';
import 'anmelde_browser.dart' show AnmeldeBrowserStarter;
import 'ausfuellhilfe.dart' show AusfuellAuftrag;
import 'selbstanmeldung.dart' show SelbstAuftrag;
import 'anmeldeseite.dart';
import 'formular.dart' show wieBrowser;
import 'formular_kontrolle.dart';
import 'instanzadresse.dart';
import 'moodle_antwort.dart';
import 'moodle_zugang/anmeldung.dart';
import 'moodle_zugang/dienst.dart';
import 'moodle_zugang/sitzung.dart';
import 'moodle_zugang/sso.dart';
import 'moodle_zugang/transport.dart';
import 'positivliste/dienste.dart' as moodle_dienste;
import 'positivliste/kursbadges.dart';
import 'positivliste/lightbox_gallery.dart';
import 'positivliste/namenssperre.dart' as namenssperre;
import 'positivliste/positivliste.dart';
import 'sitzungs_waechter.dart';
import 'sperrliste.dart';
import 'sso_anmeldung.dart';
import 'wiederherstellung_regeln.dart';

export 'moodle_antwort.dart';
export 'moodle_zugang/sitzung.dart' show lehrkraftNamenIn;
export 'theme_stylesheet.dart' show themeStylesheetIn;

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
      '${formular == null || !const {'/backup/restore.php', '/group/assign.php'}.contains(uri.path) ? '' : ' (Wertformen: ${formular.map((e) => '${e.key}=${SitzungsStand.wertform(e.value)}').join(', ')})'}';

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

  final Protokoll protokoll;

  /// Zeitgrenzen: Aufbau der Verbindung, und bis die Antwort vollständig da ist.
  static const Duration verbindungsgrenze = SitzungsStand.verbindungsgrenze;
  static const Duration antwortgrenze = SitzungsStand.antwortgrenzeStandard;

  /// Ab dieser Dauer nennt das Protokoll bei einer Anfrage Dauer und Größe
  /// der Antwort; schnellere Anfragen bleiben unverändert.
  static const Duration langsamAbStandard = SitzungsStand.langsamAbStandard;

  // Die Aufzählungen stehen bei ihren Regeln (positivliste/); hier die Namen,
  // unter denen Werkzeuge und Oberfläche sie kennen.
  static const Set<String> schreibendeDienste = moodle_dienste.schreibendeDienste;
  static const Set<String> kursAktionen = moodle_dienste.kursAktionen;
  static const Set<String> dynamischeFormulare = moodle_dienste.dynamischeFormulare;

  static const teilnehmendeHoechstens = namenssperre.teilnehmendeHoechstens;

  /// Höchstens so viele Bytes liest die App von der Teilnehmendenseite; bei
  /// [teilnehmendeHoechstens] Zeilen ist sie weit kleiner.
  static const teilnehmendenseiteHoechstens = 64 * 1024 * 1024;

  /// Wie vielen Umleitungen ein Download mit `umleitungenFolgen` höchstens
  /// folgt; so viele wie das Lesen und das Schreiben eines Plugins über eine
  /// Zusatzadresse.
  static const umleitungenHoechstens = MoodleTransport.umleitungenHoechstens;

  /// Ab dieser Größe von gesendeter oder empfangener Nutzlast nennt das
  /// Protokoll Dauer und Größen (#89).
  static const int nutzlastAb = MoodleTransport.nutzlastAb;

  final SitzungsStand _stand = SitzungsStand();

  /// Der Aufrufer jeder Anfrage dieses Zugangs ([Aufrufer]).
  late final Aufrufer _werkzeuge = EingebauterAufrufer(this);
  late final Aufrufer _voraussetzungen = _Voraussetzungen(this);
  late final Aufrufer _namenssperre = _Namenssperre(this);

  late final MoodleTransport _transport = MoodleTransport(_stand, protokoll, werkzeuge: () => _werkzeuge);
  late final MoodleDienst _dienst = MoodleDienst(
    _stand,
    _transport,
    sesskey: sesskey,
    neuAnmelden: ({abbruch}) => _anmeldung.neuAnmelden(abbruch: abbruch),
    ssoAbgelaufenMelden: _sso.ssoAbgelaufenMelden,
    werkzeuge: () => _werkzeuge,
  );
  late final MoodleSso _sso = MoodleSso(
    _stand,
    _transport,
    protokoll,
    dienst: () => _dienst,
    abmelden: ({stillschweigend = false, wartendeBehalten = false}) =>
        _anmeldung.abmelden(stillschweigend: stillschweigend, wartendeBehalten: wartendeBehalten),
  );
  late final MoodleAnmeldung _anmeldung = MoodleAnmeldung(
    _stand,
    _transport,
    protokoll,
    sso: () => _sso,
  );

  // ---------------------------------------------------------------------
  // Sitzungszustand & Positivliste
  // ---------------------------------------------------------------------

  /// Die Moodle-AJAX-Dienste, die aufgerufen werden dürfen (positivliste/dienste.dart).
  Map<String, bool Function(Map a)> get dienste => moodle_dienste.dienste(this);

  @override
  int? get eigeneId => _stand.eigeneId;

  Set<int> get selbstAngelegt => _stand.selbstAngelegt;
  Map<int, String> get kursnamen => _stand.kursnamen;
  Set<int> get gezeigt => _stand.gezeigt;
  Set<int> get ohneLinkVorherVerborgen => _stand.ohneLinkVorherVerborgen;
  Map<int, Set<int>> get unterkapitelVorherVerborgen => _stand.unterkapitelVorherVerborgen;

  @override
  Set<String> get filterKontexte => _stand.filterKontexte;

  @override
  Set<String> get letterContexts => _stand.letterContexts;

  @override
  Set<({int course, int block})> get courseBlocks => _stand.courseBlocks;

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

  /// Speichert wie [senden] das Formular einer Aktivität für
  /// `voraussetzungen_setzen`: auch für Arten, deren übrige Einstellungen die App
  /// nicht ändert.
  Future<Antwort> voraussetzungenSpeichern(String pfad, Felder formular, {Set<String>? aendert}) async {
    _stand.pruefeAngemeldet();
    await _vorDemSpeichern(pfad, formular, aendert);
    final r = await _transport.roh('POST', _stand.adresse(pfad), formular: formular, aufrufer: _voraussetzungen);
    await _anmeldung.pruefeSitzungNachSchreiben(r);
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
  bool erlaubtFuerKursbadge(
    String methode,
    Uri uri, {
    int? badge,
    int? course,
    Set<int> otherBadges = const {},
    int? newBadgeCourse,
    Set<int> related = const {},
    BadgeRemoval? removal,
    Felder? formular,
    String? rumpf,
  }) =>
      kursbadgeErlaubt(
        methode,
        uri,
        badge: badge,
        course: course,
        otherBadges: otherBadges,
        newBadgeCourse: newBadgeCourse,
        related: related,
        removal: removal,
        formular: formular,
        rumpf: rumpf,
      );

  /// [lightboxGalleryErlaubt] (positivliste/lightbox_gallery.dart). Only the
  /// dedicated Lightbox Gallery caller asks after checking `comments=0`.
  bool erlaubtFuerBildergalerie(String methode, Uri uri, {required int cmid, Felder? formular}) =>
      lightboxGalleryErlaubt(methode, uri, cmid: cmid, formular: formular);

  /// Ob die Regel für die Datenschutzprüfung ([Erlaubt.nurNamenssperre]) ein GET
  /// auf [uri] erlaubt. Nur der Aufrufer der Datenschutzprüfung fragt das.
  bool erlaubtFuerNamenssperre(Uri uri) => istFuerNamenssperreErlaubt(positivliste, uri);

  /// Liest die Teilnehmendenseite des Kurses [kurs] für die Datenschutzprüfung
  /// (E36), mit der Sitzung dieses Zugangs: `/user/index.php` mit der
  /// Kursnummer, der Seitengröße [teilnehmendeHoechstens] und leerem Filter
  /// nach Anfangsbuchstaben. Nur diese eine Adresse; jedes Umleitungsziel
  /// prüft derselbe Aufrufer, und was nicht genau diese Adresse ist, sperrt
  /// er. Der Inhalt trägt die Namen von Personen: Er geht nur an die Auswertung
  /// in teilnehmende.dart, die daraus die Namen der Prüfungen macht, und in
  /// kein Protokoll, keine Datei, keine Antwort.
  Future<Antwort> teilnehmendenseiteLesen(int kurs) async {
    _stand.pruefeAngemeldet();
    return _lesen(
      _stand.adresse('/user/index.php?id=$kurs&perpage=$teilnehmendeHoechstens&tifirst=&tilast='),
      _namenssperre,
      hoechstens: teilnehmendenseiteHoechstens,
    );
  }

  bool get ssoSitzung => _stand.sso;

  bool get ssoAufrechterhalten => _stand.ssoAufrechterhalten;
  set ssoAufrechterhalten(bool v) => _stand.ssoAufrechterhalten = v;

  void Function(SsoStand? stand)? get ssoStandGeaendert => _stand.ssoStandGeaendert;
  set ssoStandGeaendert(void Function(SsoStand? stand)? v) => _stand.ssoStandGeaendert = v;

  int get anmeldeStand => _stand.anmeldeStand;

  /// Der Haken wurde gesetzt oder weggenommen.
  void ssoAufrechterhaltenAendern(bool an) => _sso.ssoAufrechterhaltenAendern(an);

  Future<bool> Function(Duration verbleibend, Future<void> abbruch)? get ssoWarnung => _stand.ssoWarnung;
  set ssoWarnung(Future<bool> Function(Duration verbleibend, Future<void> abbruch)? v) => _stand.ssoWarnung = v;

  Future<void> Function(String benutzer, String passwort, String instanzadresse)? get neuanmeldungAbgelehnt =>
      _stand.neuanmeldungAbgelehnt;
  set neuanmeldungAbgelehnt(Future<void> Function(String benutzer, String passwort, String instanzadresse)? v) =>
      _stand.neuanmeldungAbgelehnt = v;

  Future<void> Function(String grund, Future<void> erledigt)? get ssoAbgelaufenHinweis => _stand.ssoAbgelaufenHinweis;
  set ssoAbgelaufenHinweis(Future<void> Function(String grund, Future<void> erledigt)? v) =>
      _stand.ssoAbgelaufenHinweis = v;

  @visibleForTesting
  Duration get ssoWartefrist => _stand.ssoWartefrist;
  @visibleForTesting
  set ssoWartefrist(Duration v) => _stand.ssoWartefrist = v;

  @visibleForTesting
  TimerFabrik get timerFabrik => _stand.timerFabrik;
  @visibleForTesting
  set timerFabrik(TimerFabrik v) => _stand.timerFabrik = v;

  /// Der sesskey, soweit er schon bekannt ist, ohne eine Anfrage; null sonst.
  /// Nur, um ihn aus einer Antwort an ein Plugin zu entfernen
  /// (plugin/moodle_lesen.dart): Ein Plugin bekommt ihn auf keinem Weg.
  String? get sesskeyBekannt => _stand.sesskey;

  /// Siehe [SitzungsStand.lehrkraft]; leer, solange keine Seite mit der Anmeldezeile
  /// gelesen ist.
  List<String> get lehrkraftNamen => List.unmodifiable(_stand.lehrkraft);

  /// Hörer, die nach einer erfolgreichen Anmeldung benachrichtigt werden
  /// (etwa um Plugins über `notifications/moocp/profil` zu informieren, E42).
  void anmeldeHoererHinzufuegen(void Function() h) {
    if (!_stand.anmeldeHoerer.contains(h)) _stand.anmeldeHoerer.add(h);
  }

  /// Entfernt einen zuvor angemeldeten Anmelde-Hörer.
  void anmeldeHoererEntfernen(void Function() h) => _stand.anmeldeHoerer.remove(h);

  void Function()? get sessionRenewed => _stand.sessionRenewed;
  set sessionRenewed(void Function()? v) => _stand.sessionRenewed = v;

  /// Hörer, die beim endgültigen Abmelden benachrichtigt werden (etwa um
  /// Plugin-Sitzungen dieses Profils sofort zu beenden).
  void abmeldeHoererHinzufuegen(void Function() h) {
    if (!_stand.abmeldeHoerer.contains(h)) _stand.abmeldeHoerer.add(h);
  }

  /// Entfernt einen zuvor angemeldeten Abmelde-Hörer.
  void abmeldeHoererEntfernen(void Function() h) => _stand.abmeldeHoerer.remove(h);

  /// Angemeldet und die Sitzung gilt. Während eine SSO-Sitzung abgelaufen ist
  /// und die Neuanmeldung der Lehrkraft aussteht, ist es falsch (die
  /// Oberfläche bietet dann die Anmeldung an).
  bool get angemeldet => _stand.angemeldet;

  /// Die Anmeldung besteht, auch während eine SSO-Sitzung abgelaufen ist und die
  /// Neuanmeldung aussteht: Prüfungen von Bindung, Plugin und Vorgängen scheitern
  /// dann nicht sofort, der Aufruf selbst wartet ([MoodleSso.ssoNeuAnmelden]).
  bool get anmeldungBesteht => _stand.istAngemeldet;

  /// Die SSO-Sitzung ist abgelaufen, die Neuanmeldung steht aus.
  bool get ssoAbgelaufen => _stand.ssoErneuerung != null;

  /// Kennung des laufenden Ablaufs der SSO-Sitzung: bleibt über missglückte
  /// Anmeldeversuche gleich, sonst null.
  Object? get ssoAblauf => _stand.ssoErneuerung;

  /// Die Instanzadresse (Schema, Rechner, Port, Basispfad), sobald die
  /// Anmeldeseite unter ihr geprüft ist; vorher null. Ohne Basispfad dieselbe Uri wie ohne E40.
  Uri? get basis => _stand.anmeldeseiteGeprueft ? _stand.instanz?.wurzel : null;

  /// Die Instanzadresse (nach der Prüfung der Anmeldeseite) als [Instanzadresse], zum Bilden und Abbilden von
  /// Adressen; vorher null.
  Instanzadresse? get instanz => _stand.anmeldeseiteGeprueft ? _stand.instanz : null;

  /// Quelltext der zuletzt gelesenen Anmeldeseite (für die Prüfung der
  /// Druckaufbereitung in `print_preparation/checker.dart`, E44); null vor der
  /// Anmeldung und nach dem Abmelden.
  String? get anmeldeseiteHtml => _stand.anmeldeseiteHtml;

  /// Pfad des Theme-Stylesheets (/theme/styles.php/…), gesehen auf der
  /// Anmeldeseite ([themeStylesheetIn]); interaktive Elemente binden es ein
  /// (elemente.dart). null: keins gefunden.
  String? get themeStylesheet => _stand.themeStylesheet;

  // ---------------------------------------------------------------------
  // Test-Fabriken
  // ---------------------------------------------------------------------

  /// Ein Zugang gegen eine lokale Testinstanz (Test-Doppel auf 127.0.0.1), mit
  /// derselben Anmeldung wie [anmelden], aber ohne die https-Pflicht. Der
  /// einzige Weg, http zu erlauben; die Prüfung vor dem Senden lässt http nur
  /// für genau diese Adresse und diesen Port zu ([Instanzadresse.relativ]).
  /// [basis] darf einen Basispfad tragen und wird wie bei [anmelden] bereinigt.
  /// Mit [anmeldeseiteVorPruefen] prüft die Anmeldung die Anmeldeseite wie
  /// [anmelden] (`_anmeldeseiteFuerPasswort` (anmeldung.dart)); ohne gilt sie als geprüft.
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
    final z = MoodleZugang(
      protokoll,
      schreibvorgaengeOrdner: schreibvorgaengeOrdner ??
          p.join(
            Directory.systemTemp.path,
            'moocp-test-schreibvorgaenge',
            '${basis.port}-${Random.secure().nextInt(1 << 32)}',
          ),
    );
    z._stand.testInstanz = true;
    if (antwortfrist != null) z._stand.antwortgrenze = antwortfrist;
    if (langsamAb != null) z._stand.langsamAb = langsamAb;
    if (antwortTimer != null) z._stand.antwortTimer = antwortTimer;
    z._stand.instanz = instanz;
    z._stand.anmeldeseiteGeprueft = !anmeldeseiteVorPruefen;
    z._stand.erwarteteInstanzadresse = erwarteteInstanzadresse == null
        ? null
        : Instanzadresse.ausEingabe(erwarteteInstanzadresse, http: true) ??
            (throw ArgumentError('erwarteteInstanzadresse ist keine Instanzadresse.'));
    z._stand.benutzer = benutzer;
    z._stand.passwort = passwort;
    await z._anmeldung.passwortAnmelden();
    return z;
  }

  /// Wie [fuerTest], aber ohne Anmeldung: für die Erkennung der Anmeldeart
  /// ([anmeldeseiteLesen]) gegen ein Fake-Moodle.
  static MoodleZugang fuerTestOhneAnmeldung(Protokoll protokoll, Uri basis, {String? schreibvorgaengeOrdner}) {
    if (!testbetriebAktiv) throw StateError('Testzugang nur im Testbau verfügbar.');
    if (basis.scheme != 'http' || basis.host != '127.0.0.1') {
      throw ArgumentError('Testzugang nur über http://127.0.0.1.');
    }
    final z = MoodleZugang(
      protokoll,
      schreibvorgaengeOrdner: schreibvorgaengeOrdner ??
          p.join(Directory.systemTemp.path, 'moocp-test-schreibvorgaenge', 'ohne-anmeldung'),
    );
    z._stand
      ..testInstanz = true
      ..instanz = Instanzadresse.ausEingabe('$basis', http: true)!
      ..anmeldeseiteGeprueft = true;
    return z;
  }

  // ---------------------------------------------------------------------
  // Anmelden und Abmelden
  // ---------------------------------------------------------------------

  /// Liest `/login/index.php` noch einmal roh ab (ohne Umleitung zu folgen),
  /// für „Erneut prüfen“ der Druckaufbereitung (E44).
  Future<Antwort> anmeldeseiteAbrufen() => _anmeldung.anmeldeseiteAbrufen();

  /// Meldet an [adresse] an. Die Adresse wird roh gelesen und um ein `/login`
  /// oder `/login/index.php` am Ende bereinigt ([Instanzadresse.ausAnmeldung]);
  /// sie ist die Instanzadresse. Bevor das Passwort hinausgeht, liest die App
  /// die Anmeldeseite unter ihr (`_anmeldeseiteFuerPasswort` (anmeldung.dart)).
  /// [erwarteteInstanzadresse]: Kommt das Passwort aus dem Speicher, die
  /// Instanzadresse, zu der es gehört (anmeldedaten.dart, als Text); ist die
  /// des Profils eine andere, bricht die Anmeldung ab, bevor das Passwort
  /// gesendet ist. Das ist kein Fehlversuch (E7, E40).
  Future<void> anmelden(
    String adresse,
    String benutzer,
    String passwort, {
    String? erwarteteInstanzadresse,
  }) =>
      _anmeldung.anmelden(
        adresse,
        benutzer,
        passwort,
        erwarteteInstanzadresse: erwarteteInstanzadresse,
      );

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
    final z = MoodleZugang(protokoll);
    z._stand.instanz = MoodleSso.instanzFuerAdresse(adresse, http: http);
    return await z.anmeldeseiteLesen();
  }

  /// Liest `/login/index.php` der gesetzten Instanz genau einmal (E41).
  Future<Anmeldeseite> anmeldeseiteLesen() => _anmeldung.anmeldeseiteLesen();

  /// Meldet über den Browser der App an (E41): Der Browser öffnet die
  /// Anmeldeseite von [adresse], die Lehrkraft meldet sich dort an, die App
  /// nimmt die Cookies der Instanz und prüft sie mit einer eigenen Anfrage.
  /// Gelingt das nicht, bleibt nichts zurück; ein zweiter Versuch geschieht
  /// nie von selbst. Ein Passwort kennt der Zugang auf diesem Weg nicht; das des
  /// Anbieters geht nur in den Browser.
  Future<void> ssoAnmelden(
    String adresse, {
    required AnmeldeBrowserStarter starter,
    Future<void>? abbruch,
    AusfuellAuftrag? ausfuellen,
    SelbstAuftrag? selbst,
  }) =>
      _sso.ssoAnmelden(adresse, starter: starter, abbruch: abbruch, ausfuellen: ausfuellen, selbst: selbst);

  /// Wie [ssoAnmelden] gegen die Testinstanz von [fuerTestOhneAnmeldung]. Mit
  /// [adresse] wie [ssoAnmelden] (`instanzFuerAdresse` (sso.dart)), hier mit http; ohne gilt die
  /// Instanz des Testzugangs.
  @visibleForTesting
  Future<void> ssoAnmeldenFuerTest({
    required AnmeldeBrowserStarter starter,
    Future<void>? abbruch,
    Duration frist = ssoFristStandard,
    String? adresse,
    AusfuellAuftrag? ausfuellen,
    SelbstAuftrag? selbst,
  }) =>
      _sso.ssoAnmeldenFuerTest(
        starter: starter,
        abbruch: abbruch,
        frist: frist,
        adresse: adresse,
        ausfuellen: ausfuellen,
        selbst: selbst,
      );

  /// Stellt eine gespeicherte SSO-Sitzung wieder her (E41, #638).
  Future<bool> ssoWiederherstellen(String adresse, Map<String, String> cookies) =>
      _sso.ssoWiederherstellen(adresse, cookies);

  @visibleForTesting
  void sesskeyVergessenFuerTest() => _stand.sesskey = null;

  /// Meldet ab; beendet eine SSO-Sitzung auch in Moodle.
  Future<void> abmeldenInMoodle() => _anmeldung.abmeldenInMoodle();

  /// Verwirft Sitzung und Zugangsdaten.
  void abmelden({bool stillschweigend = false, bool wartendeBehalten = false}) =>
      _anmeldung.abmelden(stillschweigend: stillschweigend, wartendeBehalten: wartendeBehalten);

  /// Nur zum Testen der Neuanmeldung: vergisst die Sitzung, behält aber die
  /// Zugangsdaten.
  void sitzungVerwerfen() => _anmeldung.sitzungVerwerfen();

  // ---------------------------------------------------------------------
  // Lesen & Dienste
  // ---------------------------------------------------------------------

  /// Liest eine Adresse mit der Sitzung. Landet die Anfrage auf der
  /// Anmeldeseite, wird einmal neu angemeldet und wiederholt.
  ///
  /// [abbruch]: Erfüllt es sich, schließt die App die laufende Anfrage und
  /// bricht mit [MoodleAbgebrochen] ab, statt bis zur Zeitgrenze zu warten.
  Future<Antwort> lesen(String pfadMitQuery, {Future<void>? abbruch}) async {
    _stand.pruefeAngemeldet();
    return _lesen(_stand.adresse(pfadMitQuery), _werkzeuge, abbruch: abbruch);
  }

  /// Liest [uri] wie [lesen], für [aufrufer]: Die Adresse und jedes
  /// Umleitungsziel prüft dessen Listen, und die Protokollzeilen nennt er. Mehr
  /// als [hoechstens] Bytes liest es nicht ([AntwortZuGross]). Eine abgelaufene
  /// Sitzung meldet die App selbst neu an, genau einmal, wie bei [lesen].
  Future<Antwort> lesenAls(Aufrufer aufrufer, Uri uri, {int? hoechstens}) async {
    _stand.pruefeAngemeldet();
    return _lesen(_stand.ausUri(uri), aufrufer, hoechstens: hoechstens);
  }

  Future<Antwort> _lesen(String adresse, Aufrufer aufrufer, {int? hoechstens, Future<void>? abbruch}) async {
    var r = await _transport.mitUmleitungen(adresse, aufrufer, hoechstens, abbruch);
    if (_stand.istAnmeldeseite(r.pfad)) {
      await _anmeldung.neuAnmelden(abbruch: abbruch);
      r = await _transport.mitUmleitungen(adresse, aufrufer, hoechstens, abbruch);
      if (_stand.istAnmeldeseite(r.pfad)) {
        throw SessionLost(
          'Nach der Neuanmeldung landet die Anfrage wieder auf der Anmeldeseite.',
        );
      }
    }
    return r;
  }

  /// Der sesskey der Sitzung.
  Future<String> sesskey() => _anmeldung.sesskey();

  /// Liest die eigene Nutzer-ID aus M.cfg der Anmeldeseite nach.
  Future<void> eigeneIdErmitteln() async {
    _stand.sesskey = null;
    await sesskey();
  }

  /// Ruft einen Moodle-AJAX-Dienst auf (lib/ajax/service.php) und projiziert
  /// die Antwort noch an der Transportgrenze auf das Zielmodell [T] (#919).
  Future<T> dienstProjiziert<T>(
    String name,
    Map<String, Object?> args, {
    required T Function(Object? roh) projizieren,
    Future<void>? abbruch,
  }) =>
      _dienst.aufrufenProjiziert(name, args, projizieren: projizieren, abbruch: abbruch);

  /// Wie [dienstProjiziert], für [aufrufer] (z. B. Kursbadge-Schaltdienste).
  Future<T> dienstAlsProjiziert<T>(
    Aufrufer aufrufer,
    String name,
    Map<String, Object?> args, {
    required T Function(Object? roh) projizieren,
    Future<void>? abbruch,
  }) =>
      _dienst.aufrufenProjiziert(name, args, projizieren: projizieren, abbruch: abbruch, aufrufer: aufrufer);

  /// Ruft einen Moodle-AJAX-Dienst auf (lib/ajax/service.php) und gibt das
  /// Ergebnis zurück. Nur Dienste aus [dienste]. Vorübergehender unprojizierter
  /// Aufruf (Expand-Phase, #919), bis alle Aufrufer auf [dienstProjiziert]
  /// umgestellt sind.
  Future<Object?> dienst(String name, Map<String, Object?> args, {Future<void>? abbruch}) =>
      _dienst.aufrufen(name, args, abbruch: abbruch);

  /// Wie [dienst], für [aufrufer]: Dessen Listen prüfen die Anfrage und der
  /// Aufrufer bestimmt die Protokollzeile (z. B. Kursbadge-Schaltdienste).
  Future<Object?> dienstAls(Aufrufer aufrufer, String name, Map<String, Object?> args, {Future<void>? abbruch}) =>
      _dienst.aufrufen(name, args, abbruch: abbruch, aufrufer: aufrufer);

  Future<Object?> probeCourses(Map<String, Object?> args) => _dienst.probeCourses(args);

  Future<Object?> probeRecentCourses(Map<String, Object?> args) => _dienst.probeRecentCourses(args);

  Future<Object?> probeSystemSearch() => _dienst.probeSystemSearch();

  Future<Antwort> probeRead(Uri uri, {Aufrufer? caller}) => _dienst.probeRead(uri, caller: caller);

  Future<Object?> contentItems(int course) => _dienst.contentItems(course);

  // ---------------------------------------------------------------------
  // Schreiben, Hochladen & Download
  // ---------------------------------------------------------------------

  /// Sendet ein Formular (application/x-www-form-urlencoded). Folgt keiner
  /// Umleitung -- die Antwort samt Location-Kopf geht an den Aufrufer.
  /// Landet es auf der Anmeldeseite: neu anmelden und SitzungAbgelaufen
  /// werfen; der Aufrufer baut den Vorgang neu auf.
  ///
  /// Ein Einstellungsformular einer Aktivität geht nur durch die letzte
  /// Kontrolle (formular_kontrolle.dart): [aendert] nennt die Felder, die sich
  /// ändern sollen. [nurNachladen]: Der gedrückte Knopf speichert nicht.
  Future<Antwort> senden(
    String pfad,
    Felder formular, {
    Set<String>? aendert,
    bool nurNachladen = false,
    Map<String, String> ausgang = const {},
  }) async {
    _stand.pruefeAngemeldet();
    if (!nurNachladen) await _vorDemSpeichern(pfad, formular, aendert, ausgang);
    final r = await _transport.roh('POST', _stand.adresse(pfad), formular: wieBrowser(formular));
    await _anmeldung.pruefeSitzungNachSchreiben(r);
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
    _stand.pruefeAngemeldet();
    final r = await _transport.roh('POST', _stand.ausUri(uri), formular: formular, aufrufer: aufrufer, hoechstens: hoechstens);
    await _anmeldung.pruefeSitzungNachSchreiben(r);
    return r;
  }

  Future<void> _vorDemSpeichern(
    String pfad,
    Felder formular,
    Set<String>? aendert, [
    Map<String, String> ausgang = const {},
  ]) async {
    if (pfad.split('?').first.endsWith('/course/modedit.php')) {
      await letzteKontrolle(lesen, formular, aendert, ausgang: ausgang);
    }
  }

  /// Ruft eine Adresse per GET auf, ohne Umleitungen zu folgen: für Aktionen,
  /// die Moodle als Link mit sesskey anbietet und nach denen es auf eine
  /// Ansichtsseite umleitet (etwa Buchkapitel löschen). Der Umleitung zu
  /// folgen hieße, eine Seite abzurufen, die niemand braucht.
  Future<Antwort> aufrufen(String pfadMitQuery) async {
    _stand.pruefeAngemeldet();
    final r = await _transport.roh('GET', _stand.adresse(pfadMitQuery));
    await _anmeldung.pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// Wie [aufrufen], für [aufrufer].
  Future<Antwort> aufrufenAls(Aufrufer aufrufer, Uri uri) async {
    _stand.pruefeAngemeldet();
    final r = await _transport.roh('GET', _stand.ausUri(uri), aufrufer: aufrufer);
    await _anmeldung.pruefeSitzungNachSchreiben(r);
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
      throw MoodleFehler(
        istSicherung
            ? 'Eine Sicherungsdatei (.mbz) lädt nur die Wiederherstellung hoch, nach der Prüfung des Archivs; '
                'an eine Aktivität gehört sie nicht. Nichts gesendet.'
            : 'Als Sicherung hochgeladen wird nur eine .mbz-Datei. Nichts gesendet.',
      );
    }
    _stand.pruefeAngemeldet();
    final r = await _transport.roh(
      'POST',
      _stand.adresse(pfadMitQuery),
      formular: felder,
      anhang: datei,
    );
    await _anmeldung.pruefeSitzungNachSchreiben(r);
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
    _stand.pruefeAngemeldet();
    return _transport.herunterladen(_stand.adresse(pfadMitQuery), ziel, maxBytes, _werkzeuge, null);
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
    _stand.pruefeAngemeldet();
    return _transport.herunterladen(
      _stand.ausUri(uri),
      ziel,
      maxBytes,
      aufrufer,
      abbruch,
      groesseNoetig: groesseNoetig,
      umleitungen: umleitungenFolgen ? umleitungenHoechstens : 0,
    );
  }

  /// Das Ziel einer Umleitung als Moodle-Pfad (ohne Rechner und Basispfad),
  /// null ohne Umleitung.
  Uri? umleitungsziel(Antwort r) => _transport.umleitungsziel(r);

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
  }) =>
      _transport.fuerBrowser(methode, adresse, seiten: seiten, rumpf: rumpf, dokument: dokument);

  /// Die Query einer Adresse für das Protokoll, mit „?“ davor: der sesskey als
  /// „…“, die Query der Anmeldeseite ganz als „…“.
  static String querySicher(Uri uri) => SitzungsStand.querySicher(uri);
}
