// Die Adresse der App für Plugins (E35): ein eigener kleiner HTTP-Server auf
// 127.0.0.1, getrennt vom MCP-Server der KI-Werkzeuge, ein Server für alle
// Plugins und alle Instanzprofile. Hier erreicht ein Plugin, was die App ihm
// bietet; die Adresse geht beim initialize an das Plugin
// (verbindung.dart, vertragBeimInitialize).
//
// Form: JSON über POST, je Funktion ein Pfad unter einem versionierten
// Präfix; die Antwort ist JSON, ein Fehler hat einen HTTP-Status und das Feld
// `fehler` mit einem deutschen Satz, den die KI lesen kann. Kein zweiter
// MCP-Kanal: Was das Plugin hier tut, ist kein Werkzeug, sondern ein Dienst
// der App für die Dauer eines Aufrufs.
//
// Anmeldung: Jede Anfrage trägt `Authorization: Bearer <Schlüssel>`, den
// Schlüssel, mit dem sich die App beim Plugin anmeldet (laufende_plugins.dart,
// entwicklung.dart). Er bestimmt das Plugin; nach einem Neustart des Plugins
// gilt der neue, der alte nicht mehr. Verglichen wird in konstanter Zeit.
// Ohne gültigen Schlüssel kommt 401, ohne Auskunft, welche Pfade es gibt.
//
// Ein Plugin handelt nur, während die KI eines seiner Werkzeuge aufruft: Jede
// Anfrage außer der Protokollzeile braucht im Kopf `Moocp-Aufruf` das Token
// eines Aufrufs (`moocp/aufruf` aus `_meta`), der noch läuft, nicht
// abgebrochen ist und diesem Plugin gilt. Das Token wählt das Instanzprofil:
// dessen Protokoll, Arbeitsordner und eingebaute Werkzeuge. Ein Token im Kopf,
// das nicht (mehr) gilt, lehnt auch die Protokollzeile ab.
//
// Schlüssel und Token stehen in keinem Protokoll und in keiner Antwort.
// Zum Schutz gegen DNS-Rebinding gilt dieselbe Prüfung von Host und Origin wie
// beim MCP-Server (E6): Ein offener Port auf localhost ist auch für jede
// Webseite im Browser erreichbar, die es darauf anlegt.
//
// Dialoge und Freigaben: Ein Plugin öffnet keine Fenster. Es beschreibt
// einen Dialog (dialoge.dart) oder bittet um eine Freigabe, und moocp zeigt
// sie. Je Aufruf ist höchstens einer davon zugleich offen; ein zweiter wird
// abgewiesen, bis der erste beantwortet ist. Beide schließen sich, wenn der
// Aufruf endet oder der Client abbricht, und haben die Frist einer Freigabe.
// Ins Protokoll gehen Plugin, Art und Ausgang, nie die Werte, die die
// Lehrkraft eingibt oder wählt (A4, E11). Im Testbetrieb kann eine
// vorbereitete Antwort an die Stelle des Dialogs treten (testantworten.dart).
//
// Moodle: Ein Plugin liest Seiten und lädt Dateien über die App, mit der
// Sitzung des Profils des Aufrufs und nur in den Grenzen des lesenden Teils
// der Positivliste (moodle_lesen.dart). Was die Positivliste erlaubt, ändert
// es nur über die eingebauten Werkzeuge. Darüber hinaus schreibt es nur über
// eine seiner Zusatzadressen mit der Art „schreiben“, nach der Freigabestufe
// der Lehrkraft: gefragt wird auf „mittel“ und „alle“ immer, mit `ab: keine`
// auf jeder Stufe; `ab: alle` lehnt die App ab (moodle_schreiben.dart, zwei
// Schritte: Freigabe, dann Schreiben mit der Kennung). Über eine
// Zusatzadresse mit der Art „lesen“ liest es nur in einem Lauf (lauf.dart):
// Es beginnt ihn mit der Nummer einer Aktivität, die App ermittelt den Kurs,
// lädt die Namen seiner Teilnehmenden in die Datenschutzprüfung und bindet jede
// Anfrage des Laufs an Kurs und Aktivität. Was es dort herunterlädt, legt die
// App in den Ordner für Downloads (downloads.dart), nie in den Arbeitsordner;
// das Ende des Laufs löscht es. Die Antwort trägt nie Cookies oder
// Kopfzeilen von Moodle, nur Status, Inhaltstyp, den Pfad nach Umleitungen und
// den Inhalt, von einer Seite nur den Hauptbereich und nie den sesskey
// (moodle_lesen.dart, textFuerPlugin).
//
// Datenschutzprüfung (datenschutz.dart, E36): Ein Plugin nennt der App Namen
// zum Prüfen (/v1/namen), die App lädt beim Beginn eines Laufs die Namen der
// Teilnehmenden und, sobald sie ihn kennt, den Namen der angemeldeten
// Lehrkraft des Profils; von da an prüft sie bis zum Ende der App, was von
// diesem Plugin ins Protokoll ginge, gegen sie und gegen die Pfade, die nicht
// an die KI gehören (der Ordner für Downloads): Eine Protokollzeile des
// Plugins mit Treffer erscheint nur als gleichbleibender Platzhalter, ohne
// Rückfrage, und bleibt eine gewöhnliche Antwort (200). Anders der Name und die
// Argumente eines eingebauten Werkzeugs, das ein Plugin aufruft (beide stehen
// im Protokoll der Hülle), und Pfad, Parameternamen und Feldnamen einer
// Anfrage an Moodle: Sie lehnt die App bei einem Treffer ab, ohne Rückfrage,
// weil sie sonst unverändert im Protokoll stünden; dort steht nur, dass
// abgelehnt wurde. Was die App selbst schreibt (Dialog geöffnet, Ausgang einer
// Freigabe), prüft sie nicht: Darin steht kein Text des Plugins. Antworten an
// das Plugin prüft sie nicht, denn sie gehen nicht an die KI; was das Plugin
// daraus an die KI gibt, prüft laufende_plugins.dart und fragt dort die
// Lehrkraft (Datenschutzwarnung).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../freigabe.dart' show ApprovalOperation, Bestaetigungen, Freigaben, testfreigabeHinweis;
import '../codewarnung.dart' show CodeBefund, Codewarnung;
import '../mcp/werkzeugquelle.dart';
import '../moodle/codeausnahme.dart';
import '../moodle/elemente.dart' show codeImTextBefunde, codeMeldung;
import '../moodle/moodle_zugang.dart';
import '../moodle/sperrliste.dart' show adresseOhneWerte;
import '../moodle/wiederherstellung_regeln.dart' show archivGrenzeStandard;
import '../plattform/privater_ordner.dart' show PrivaterOrdnerFehler;
import '../profil.dart';
import '../protokoll.dart';
import 'ablage.dart';
import 'adressmuster.dart' show adminSettingsGesperrt, istAdminPfad;
import 'beschreibung.dart' show Zusatzadresse, ZugriffsArt;
import 'dialoge.dart';
import 'feldform.dart' show fieldNameShape;
import 'downloads.dart';
import 'klartext.dart';
import 'lauf.dart';
import 'moodle_lesen.dart';
import 'moodle_schreiben.dart';
import 'datenschutz.dart';
import '../namenssperre.dart' show Namenssperre, texteIn;
import 'testantworten.dart';
import 'zeitgrenze.dart';
import 'zustand.dart';

export 'klartext.dart' show einzeilig;

/// Der Kopf, in dem das Token eines Aufrufs (oder einer Aktion) mitgeht.
const aufrufKopf = 'Moocp-Aufruf';

/// Der Kopf, in dem das Token einer Plugin-Sitzung mitgeht.
const sitzungKopf = 'Moocp-Sitzung';

/// Die Funktionen der Adresse, je ein Pfad.
const pfadProfile = '/v1/profile';
const pfadSitzungBeginnen = '/v1/sitzung/beginnen';
const pfadSitzungBeenden = '/v1/sitzung/beenden';
const pfadProtokoll = '/v1/protokoll';
const pfadArbeitsordner = '/v1/arbeitsordner';
const pfadWerkzeug = '/v1/werkzeug';
const pfadAuswahl = '/v1/dialog/auswahl';
const pfadEingabe = '/v1/dialog/eingabe';
const pfadPfadwahl = '/v1/dialog/pfad';
const pfadHinweis = '/v1/dialog/hinweis';
const pfadFreigabe = '/v1/freigabe';
const pfadMoodleLesen = '/v1/moodle/lesen';
const pfadMoodleDatei = '/v1/moodle/datei';
const pfadZusatzFreigabe = '/v1/moodle/zusatz/freigabe';
const pathCollectiveApproval = '/v1/moodle/zusatz/sammelfreigabe';
const pfadZusatzSchreiben = '/v1/moodle/zusatz/schreiben';
const pfadLaufBeginnen = '/v1/moodle/lauf/beginnen';
const pfadLaufBeenden = '/v1/moodle/lauf/beenden';
const pfadZusatzLesen = '/v1/moodle/zusatz/lesen';
const pfadZusatzDatei = '/v1/moodle/zusatz/datei';
const pfadNamen = '/v1/namen';
const pfadPfade = '/v1/pfade';
const pfadDatenordner = '/v1/datenordner';
const pfadEinstellungenSetzen = '/v1/einstellungen/setzen';
const pfadEinstellungenLesen = '/v1/einstellungen/lesen';
const pfadGeheimnisSetzen = '/v1/geheimnis/setzen';
const pfadGeheimnisLesen = '/v1/geheimnis/lesen';
const pfadGeheimnisLoeschen = '/v1/geheimnis/loeschen';
const pfadZustand = '/v1/zustand';

/// Höchstens so viele Namen nimmt /v1/namen in einer Anfrage: genug für alle
/// Teilnehmenden einer großen Schule auf einmal.
const namenJeAnfrageHoechstens = 5000;

/// A collective approval (/v1/moodle/zusatz/sammelfreigabe) takes at most this
/// many operations per request: the teacher reads every line, and a list
/// beyond a few hundred lines is read by nobody. More is rejected, never cut
/// off.
const collectiveOperationsMax = 200;

/// Longest line of one operation in a collective approval, in characters.
/// Rejected above, never shortened: a cut line could say something else than
/// the operation does.
const collectiveLineMax = 200;

/// Höchstlänge eines Namens in Zeichen: Ein Name ist kein Text.
const nameHoechstens = 200;

/// Höchstens so viele verschiedene Namen hält die App je Plugin, bis sie
/// endet. Sie liegen im Arbeitsspeicher; die Grenze hält ein Plugin davon ab,
/// ihn zu füllen, und reicht für viele Kurse.
const namenJePluginHoechstens = 100000;

/// Höchstens so viele Pfade nimmt /v1/pfade in einer Anfrage.
const pfadeJeAnfrageHoechstens = 1000;

/// Höchstlänge eines gemeldeten Pfads in Zeichen.
const gemeldeterPfadHoechstens = 1000;

/// Höchstens so viele verschiedene Pfade hält die App je Plugin, bis sie
/// endet (Arbeitsspeicher, wie bei den Namen).
const pfadeJePluginHoechstens = 10000;

/// So lang darf eine Protokollzeile eines Plugins höchstens werden; was
/// darüber hinausgeht, schneidet die App ab.
const protokollzeileHoechstens = 500;

class _Plugin {
  _Plugin(this.kurzname, this.name, this.schluessel, this.zusatzadressen, {required this.hatWegZurKi});
  final String kurzname;
  final String name;

  /// Geheim: in keinem Protokoll und keiner Antwort.
  final List<int> schluessel;

  /// Die Zusatzadressen aus dem Stand, dem die Lehrkraft zugestimmt hat (beim
  /// Entwicklungs-Plugin: aus der Beschreibungsdatei, die der Dialog genannt
  /// hat). Sie gelten nur für dieses Plugin.
  final List<Zusatzadresse> zusatzadressen;

  /// Ob das Plugin einen Weg zur KI hat (`werkzeuge: true` oder `fuerKi`-Aktion
  /// außer `fenster`, E42). Ohne Weg zur KI liest und lädt es über
  /// Zusatzadressen ohne Lauf; `/v1/arbeitsordner` und eigener Text an
  /// `/v1/protokoll` werden abgelehnt.
  final bool hatWegZurKi;

  /// Wie das Plugin in Protokoll und Freigabe als Aufrufer heißt.
  String get aufrufer => 'Plugin „$name“';
}

/// Art eines gültigen Kontexts an der Adresse der App (Schnittstelle v2).
/// Aufruf und Aktion kommen mit [aufrufKopf], die Sitzung mit [sitzungKopf].
enum KontextArt {
  /// Die KI ruft ein Werkzeug (oder eine Aktion mit `fuerKi`) auf.
  aufruf,

  /// Die Lehrkraft klickt eine Aktion.
  aktion,

  /// Das Plugin beginnt die Sitzung selbst (`/v1/sitzung/beginnen`).
  sitzung,
}

extension _KontextText on KontextArt {
  String get zuEnde => switch (this) {
    KontextArt.aufruf => 'Der Aufruf, zu dem das Token gehört, ist zu Ende oder abgebrochen',
    KontextArt.aktion => 'Die Aktion, zu der das Token gehört, ist zu Ende oder abgebrochen',
    KontextArt.sitzung => 'Die Plugin-Sitzung, zu der das Token gehört, ist zu Ende oder abgebrochen',
  };

  String get dativ => switch (this) {
    KontextArt.aufruf => 'diesem Aufruf',
    KontextArt.aktion => 'dieser Aktion',
    KontextArt.sitzung => 'dieser Plugin-Sitzung',
  };

  String get genitiv => switch (this) {
    KontextArt.aufruf => 'dieses Aufrufs',
    KontextArt.aktion => 'dieser Aktion',
    KontextArt.sitzung => 'dieser Plugin-Sitzung',
  };

  String get je => switch (this) {
    KontextArt.aufruf => 'je Aufruf',
    KontextArt.aktion => 'je Aktion',
    KontextArt.sitzung => 'je Plugin-Sitzung',
  };

  String get imSelben => switch (this) {
    KontextArt.aufruf => 'im selben Aufruf',
    KontextArt.aktion => 'in derselben Aktion',
    KontextArt.sitzung => 'in derselben Plugin-Sitzung',
  };
}

/// Ein Instanzprofil, wie es die Adresse der App für `/v1/profile` und
/// Plugin-Sitzungen (`/v1/sitzung/beginnen`) sieht.
class PluginProfil {
  const PluginProfil({
    required this.profil,
    required this.kontext,
    required this.aktiv,
  });

  /// Das Instanzprofil (liefert `mcpName`, `kennung`, `name`).
  final Profil profil;

  /// Der Kontext dieses Profils (Protokoll, Arbeitsordner, Moodle-Zugang,
  /// eingebaute Werkzeuge, Freigaben).
  final AufrufKontext kontext;

  /// Ob das Plugin [kurzname] in diesem Profil eingeschaltet ist.
  final bool Function(String kurzname) aktiv;
}

class _Aufruf {
  _Aufruf(
    this.art,
    this.token,
    this.kurzname,
    this.werkzeug,
    this.kontext,
    this.profil, {
    this.aufraeumen,
    this.arbeitsordnerErlaubt = true,
    this.warAngemeldet = false,
    this.uhr,
  });

  final KontextArt art;

  /// Das Token dieses Kontexts (geheim: in keinem Protokoll, keiner Antwort).
  final String token;
  final String kurzname;

  /// Die Kennung des Instanzprofils, zu dem dieser Kontext gehört; sie wählt
  /// den Ordner für Downloads (downloads.dart).
  final String profil;

  /// Das Werkzeug des Plugins, das die KI aufgerufen hat; null in einer
  /// Plugin-Sitzung oder Aktion.
  final String? werkzeug;
  final AufrufKontext kontext;
  final void Function()? aufraeumen;

  /// Ob `/v1/arbeitsordner` in diesem Kontext erlaubt ist (false für die
  /// KI-Aktion `fenster`, da sie kein Weg zur KI ist).
  final bool arbeitsordnerErlaubt;

  /// Ob das Profil beim Start einer Aktion angemeldet war (für den Abgleich
  /// in [AppAdresse.sitzungenAbgleichen]).
  final bool warAngemeldet;

  /// Die pausierbare Zeitgrenzen-Uhr dieses Aufrufs oder dieser Aktion (E42,
  /// #436); null in einer Plugin-Sitzung (keine Zeitgrenze) oder ohne Uhr.
  final AufrufUhr? uhr;

  /// Erfüllt sich, wenn der Kontext endet oder abgebrochen wird; ab dann gilt
  /// das Token nicht mehr, und was das Plugin gerade über die Adresse tut,
  /// endet mit ihm.
  final _ende = Completer<void>();
  Future<void> get ende => _ende.future;
  bool get vorbei => _ende.isCompleted;

  /// Dateien, die in diesem Kontext über eine Zusatzadresse ohne Lauf
  /// heruntergeladen wurden (Plugin ohne Weg zur KI, E42); sie werden gelöscht,
  /// sobald der Kontext (Sitzung, Aktion) oder die App endet.
  final _dateien = <File>[];

  void dateiMerken(File datei) {
    _dateien.add(datei);
    if (vorbei) _dateienLoeschen();
  }

  void _dateienLoeschen() {
    for (final d in _dateien) {
      for (final f in [d, File('${d.path}.teil')]) {
        try {
          if (f.existsSync()) f.deleteSync();
        } on FileSystemException {
          // In Benutzung: Das Laden räumt seinen Teil selbst weg, und
          // spätestens das Beenden der App leert den Ordner.
        }
      }
    }
  }

  void beenden() {
    if (_ende.isCompleted) return;
    aufraeumen?.call();
    _ende.complete();
    _dateienLoeschen();
  }

  /// Ob gerade ein Dialog oder eine Freigabe dieses Aufrufs offen ist.
  bool dialogOffen = false;

  /// Die Freigaben zum Schreiben über eine Zusatzadresse, die in diesem
  /// Kontext erteilt wurden und noch nicht benutzt sind, nach ihrer Kennung:
  /// woran sie gebunden sind (moodle_schreiben.dart). Sie verfallen mit dem
  /// Kontext. Die Kennungen sind geheim wie das Token. [testlauf] ist bei
  /// einer automatischen Freigabe des Testbetriebs der Lauf, in dem sie
  /// erteilt wurde: Nur in ihm gilt sie. [ohneFrage] merkt, wenn die
  /// Freigabestufe der Lehrkraft die Frage ausgelassen hat.
  final kennungen = <String, ({String pfad, String summe, Lauf? testlauf, bool ohneFrage})>{};

  /// Wie viele Schreibvorgänge über eine Zusatzadresse in diesem Aufruf an
  /// Moodle gesendet sind (auch solche, bei denen unklar ist, ob sie
  /// ankamen); für die Kennzeichnung der Antwort an die KI.
  int zusatzSchreibvorgaenge = 0;

  /// Wie viele davon der Testbetrieb automatisch freigegeben hat.
  int zusatzTestSchreibvorgaenge = 0;

  /// Wie viele davon wegen der Freigabestufe der Lehrkraft ohne Dialog
  /// gesendet wurden.
  int zusatzOhneFrageSchreibvorgaenge = 0;

  /// Wie viele Dialoge der Testbetrieb in diesem Aufruf aus vorbereiteten
  /// Antworten beantwortet hat (testantworten.dart).
  int testDialogantworten = 0;

  /// Der Lauf dieses Kontexts (lauf.dart); null ohne. Höchstens einer
  /// zugleich; er endet spätestens mit dem Kontext.
  Lauf? lauf;

  /// Wann die Teilnehmendennamen für [lauf] zuletzt geladen wurden (für das
  /// Nachladen nach [AppAdresse.laufNamenAlter] in einer Plugin-Sitzung).
  DateTime? laufNamenStand;

  /// Ein laufendes Nachladen der Teilnehmendennamen dieses Laufs, damit
  /// gleichzeitige Anfragen es teilen statt doppelt zu laden.
  Future<_Antwort?>? laufNamenAuffrischen;

  /// Ob gerade ein Lauf beginnt; ein zweiter Beginn wartet nicht, sondern
  /// wird abgewiesen.
  bool laufBeginnt = false;

  /// Der Lauf, wenn einer läuft; sonst null.
  Lauf? get laufend => switch (lauf) {
    final l? when !l.vorbei => l,
    _ => null,
  };
}

/// Ein angemeldeter Aufruf ([AppAdresse.aufrufAnmelden]): [ende] beendet
/// ihn, und er sagt, ob das Plugin darin über eine Zusatzadresse geschrieben
/// hat.
class AngemeldeterAufruf {
  AngemeldeterAufruf._(this.ende, this._aufruf);

  /// Der Aufruf ist fertig; sein Token und seine Kennungen gelten nicht mehr.
  final void Function() ende;
  final _Aufruf? _aufruf;

  /// Erfüllt sich, sobald der Kontext endet oder abgebrochen wird (auch von
  /// außen, etwa beim Ausschalten im Profil oder Abmelden).
  Future<void> get endeFuture => _aufruf?.ende ?? Completer<void>().future;

  /// Wie viele Schreibvorgänge das Plugin in diesem Aufruf über eine
  /// Zusatzadresse an Moodle gesendet hat.
  int get zusatzSchreibvorgaenge => _aufruf?.zusatzSchreibvorgaenge ?? 0;

  /// Wie viele davon der Testbetrieb automatisch freigegeben hat.
  int get zusatzTestSchreibvorgaenge => _aufruf?.zusatzTestSchreibvorgaenge ?? 0;

  /// Wie viele davon wegen der Freigabestufe der Lehrkraft ohne Dialog
  /// gesendet wurden.
  int get zusatzOhneFrageSchreibvorgaenge => _aufruf?.zusatzOhneFrageSchreibvorgaenge ?? 0;

  /// Wie viele Dialoge des Plugins der Testbetrieb in diesem Aufruf aus
  /// vorbereiteten Antworten beantwortet hat.
  int get testDialogantworten => _aufruf?.testDialogantworten ?? 0;
}

/// Eine Antwort: Status und JSON.
typedef _Antwort = ({int status, Map<String, Object?> json});

_Antwort _fehler(int status, String text) => (status: status, json: {'fehler': text});

/// Eine geprüfte Anfrage zum Schreiben über eine Zusatzadresse.
typedef _Geprueft = ({Uri uri, Felder felder, Zusatzadresse zusatzadresse});

/// The checked head of an approval request: title, summary, level.
typedef _ApprovalHead = ({String titel, String zusammenfassung, Bestaetigungen ab});

/// Die Adresse der App für Plugins: der Server, die angemeldeten Plugins mit
/// ihren Schlüsseln und die laufenden Aufrufe mit ihren Token.
class AppAdresse {
  AppAdresse._(
    this._server,
    this._protokoll,
    this.anfrageHoechstens,
    this._dialoge,
    this.pruefung,
    this._downloads,
    this._ablage,
    this._profileQuelle,
    this._jetzt,
    this.zustaende,
  );

  /// Nach dieser Zeit lädt moocp in einer Plugin-Sitzung die Teilnehmendennamen
  /// eines laufenden Laufs beim nächsten Lesen oder Herunterladen über eine
  /// Zusatzadresse neu.
  static const laufNamenAlter = Duration(minutes: 10);

  /// Öffnet den Server auf 127.0.0.1 mit einem freien Port. [protokoll] ist
  /// das Protokoll der App ohne Profilbezug: Dorthin geht eine Protokollzeile
  /// ohne Token. [anfrageHoechstens] begrenzt den Inhalt einer Anfrage in
  /// Bytes. [dialoge] zeigt die Dialoge der Plugins; ohne sie lehnt die
  /// Adresse jeden Dialog ab. [pruefung] hält die Namen der Datenschutzprüfung für
  /// die ganze App (laufende_plugins.dart); ohne Angabe eine eigene.
  /// [downloads] ist der Ordner für Downloads über Zusatzadressen; sein Pfad
  /// kommt in die Datenschutzprüfung. Ohne ihn gibt es keinen solchen Download.
  /// [ablage] stellt Datenordner, Einstellungen und Geheimnisse bereit (E42).
  /// [profile] liefert die Instanzprofile für `/v1/profile` und Plugin-Sitzungen.
  /// [jetzt] liefert die aktuelle Uhrzeit (einstellbar für Tests).
  /// [zustaende] hält die gemeldeten Zustände der Plugins (zustand.dart); ohne
  /// Angabe eine eigene Instanz.
  static Future<AppAdresse> starten(
    Protokoll protokoll, {
    int anfrageHoechstens = 1024 * 1024,
    PluginDialoge? dialoge,
    Datenschutzpruefung? pruefung,
    PluginDownloads? downloads,
    PluginAblage? ablage,
    Iterable<PluginProfil> Function()? profile,
    DateTime Function()? jetzt,
    PluginZustaende? zustaende,
  }) async {
    final s = pruefung ?? Datenschutzpruefung();
    for (final f in downloads?.pfadformen ?? const <String>{}) {
      s.pfadSperren(f);
    }
    for (final f in ablage?.pfadformen ?? const <String>{}) {
      s.pfadSperren(f, herkunft: Herkunft.datenOrdner);
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final a = AppAdresse._(
      server,
      protokoll,
      anfrageHoechstens,
      dialoge,
      s,
      downloads,
      ablage,
      profile,
      jetzt ?? DateTime.now,
      zustaende ?? PluginZustaende(),
    );
    server.listen(a._bearbeiten, onError: (Object _) {});
    protokoll.eintrag(Art.info, 'Adresse der App für Plugins: ${a.adresse}');
    return a;
  }

  final HttpServer _server;
  final Protokoll _protokoll;
  final int anfrageHoechstens;
  final PluginDialoge? _dialoge;
  final PluginDownloads? _downloads;
  final PluginAblage? _ablage;
  final Iterable<PluginProfil> Function()? _profileQuelle;
  final DateTime Function() _jetzt;

  Iterable<PluginProfil> _profile() => _profileQuelle?.call() ?? const [];

  /// Die gemeldeten Zustände der Plugins (zustand.dart).
  final PluginZustaende zustaende;

  /// Die Namen und Pfade der Datenschutzprüfung, je Plugin; sie bleiben, auch wenn sich ein
  /// Plugin mit neuem Schlüssel anmeldet.
  final Datenschutzpruefung pruefung;

  /// Die Adresse, wie sie beim initialize an das Plugin geht.
  Uri get adresse => Uri.parse('http://127.0.0.1:${_server.port}');

  /// Die angemeldeten Plugins nach Kurzname.
  final _plugins = <String, _Plugin>{};

  /// Die laufenden Aufrufe und Aktionen nach Token (`Moocp-Aufruf`).
  final _aufrufe = <String, _Aufruf>{};

  /// Die laufenden Plugin-Sitzungen nach Token (`Moocp-Sitzung`).
  final _sitzungen = <String, _Aufruf>{};

  bool _beendet = false;

  /// Meldet das Plugin [kurzname] mit seinem [schluessel] an, unter [name]
  /// für Protokoll und Freigabe, mit den [zusatzadressen] seines
  /// zugestimmten Stands. Ein früherer Schlüssel und frühere Plugin-Sitzungen
  /// desselben Plugins gelten danach nicht mehr.
  void pluginAnmelden(
    String kurzname,
    String name,
    String schluessel, {
    List<Zusatzadresse> zusatzadressen = const [],
    bool hatWegZurKi = true,
  }) {
    sitzungenFuerPluginBeenden(kurzname);
    _plugins[kurzname] = _Plugin(
      kurzname,
      name,
      utf8.encode(schluessel),
      List.unmodifiable(zusatzadressen),
      hatWegZurKi: hatWegZurKi,
    );
    zustaende.entfernen(kurzname);
  }

  /// Meldet das Plugin [kurzname] ab, wenn [schluessel] noch der angemeldete
  /// ist: Sein Programm ist zu Ende. Alle seine Plugin-Sitzungen enden damit,
  /// und der gemeldete Zustand des Plugins verfällt. Ein schon neu
  /// angemeldeter Schlüssel bleibt.
  void pluginAbmelden(String kurzname, String schluessel) {
    final pl = _plugins[kurzname];
    if (pl != null && _gleich(pl.schluessel, utf8.encode(schluessel))) {
      _plugins.remove(kurzname);
      sitzungenFuerPluginBeenden(kurzname);
      zustaende.entfernen(kurzname);
    }
  }

  /// Beendet alle laufenden Plugin-Sitzungen und Aktionen des Plugins [kurzname].
  void sitzungenFuerPluginBeenden(String kurzname) {
    for (final s in _sitzungen.values.where((s) => s.kurzname == kurzname).toList()) {
      _sitzungBeenden(s);
    }
    for (final a in _aufrufe.values.where((a) => a.art == KontextArt.aktion && a.kurzname == kurzname).toList()) {
      _aufrufBeenden(a);
    }
  }

  /// Beendet alle laufenden Plugin-Sitzungen und Aktionen im Instanzprofil
  /// [profilKennung] (etwa beim Abmelden oder Entfernen des Profils).
  void sitzungenFuerProfilBeenden(String profilKennung) {
    for (final s in _sitzungen.values.where((s) => s.profil == profilKennung).toList()) {
      _sitzungBeenden(s);
    }
    for (final a in _aufrufe.values.where((a) => a.art == KontextArt.aktion && a.profil == profilKennung).toList()) {
      _aufrufBeenden(a);
    }
  }

  /// Prüft alle laufenden Plugin-Sitzungen und Aktionen gegen die aktuellen
  /// Profile und beendet jede, deren Profil fehlt, nicht mehr angemeldet ist
  /// oder in dem das Plugin ausgeschaltet wurde.
  void sitzungenAbgleichen() {
    final aktionen = _aufrufe.values.where((a) => a.art == KontextArt.aktion).toList();
    if (_sitzungen.isEmpty && aktionen.isEmpty) return;
    final nachKennung = {for (final p in _profile()) p.profil.kennung: p};
    for (final s in _sitzungen.values.toList()) {
      final p = nachKennung[s.profil];
      if (p == null ||
          !p.aktiv(s.kurzname) ||
          !p.kontext.moodle.anmeldungBesteht ||
          p.kontext.moodle.basis == null) {
        _sitzungBeenden(s);
      }
    }
    for (final a in aktionen) {
      final p = nachKennung[a.profil];
      if (p == null ||
          !p.aktiv(a.kurzname) ||
          (a.warAngemeldet && (!p.kontext.moodle.anmeldungBesteht || p.kontext.moodle.basis == null))) {
        _aufrufBeenden(a);
      }
    }
  }

  void _sitzungBeenden(_Aufruf s) {
    s.beenden();
    s.lauf?.beenden();
    s.kennungen.clear();
    if (identical(_sitzungen[s.token], s)) _sitzungen.remove(s.token);
  }

  void _aufrufBeenden(_Aufruf a) {
    a.uhr?.stoppen();
    a.beenden();
    a.lauf?.beenden();
    a.kennungen.clear();
    if (identical(_aufrufe[a.token], a)) _aufrufe.remove(a.token);
  }

  /// Meldet einen Aufruf des Plugins [kurzname] an: Sein Token gilt von nun
  /// an für dieses Plugin, bis [AngemeldeterAufruf.ende] gerufen wird (der
  /// Aufruf ist fertig) oder der Client abbricht. Ohne [WerkzeugAufruf.kontext]
  /// gilt das Token nie.
  AngemeldeterAufruf aufrufAnmelden(
    String kurzname,
    WerkzeugAufruf aufruf, {
    bool arbeitsordnerErlaubt = true,
    AufrufUhr? uhr,
  }) {
    final kontext = aufruf.kontext;
    if (kontext == null || aufruf.token.isEmpty || _beendet) return AngemeldeterAufruf._(() {}, null);
    final a = _Aufruf(
      KontextArt.aufruf,
      aufruf.token,
      kurzname,
      aufruf.name,
      kontext,
      aufruf.profil.kennung,
      arbeitsordnerErlaubt: arbeitsordnerErlaubt,
      uhr: uhr,
    );
    _aufrufe[aufruf.token] = a;
    _lehrkraftSperren(kurzname, a);
    void ende() => _aufrufBeenden(a);

    unawaited(aufruf.abbruch.then((_) => ende()));
    return AngemeldeterAufruf._(ende, a);
  }

  /// Meldet eine Aktion des Plugins [kurzname] an (Klick der Lehrkraft,
  /// Kontext „Aktion“): Das [token] gilt im Kopf `Moocp-Aufruf` für dieses
  /// Plugin und das Instanzprofil [profil], bis [AngemeldeterAufruf.ende]
  /// gerufen wird, [abbruch] eintritt, das Profil abgemeldet oder entfernt
  /// oder das Plugin ausgeschaltet, beendet oder neu gestartet wird.
  AngemeldeterAufruf aktionAnmelden(
    String kurzname, {
    required String token,
    required Profil profil,
    required AufrufKontext kontext,
    Future<void>? abbruch,
    AufrufUhr? uhr,
  }) {
    if (token.isEmpty || _beendet) return AngemeldeterAufruf._(() {}, null);
    final moodle = kontext.moodle;
    late final _Aufruf a;
    void beiAbmeldung() => _aufrufBeenden(a);
    a = _Aufruf(
      KontextArt.aktion,
      token,
      kurzname,
      null,
      kontext,
      profil.kennung,
      aufraeumen: () => moodle.abmeldeHoererEntfernen(beiAbmeldung),
      warAngemeldet: moodle.anmeldungBesteht && moodle.basis != null,
      uhr: uhr,
    );
    _aufrufe[token] = a;
    moodle.abmeldeHoererHinzufuegen(beiAbmeldung);
    _lehrkraftSperren(kurzname, a);
    void ende() => _aufrufBeenden(a);

    if (abbruch != null) unawaited(abbruch.then((_) => ende()));
    return AngemeldeterAufruf._(ende, a);
  }

  /// Schließt den Server; jedes Token und jeder Schlüssel gilt danach nicht
  /// mehr.
  Future<void> beenden() async {
    if (_beendet) return;
    _beendet = true;
    for (final a in _aufrufe.values) {
      a.beenden();
      a.lauf?.beenden();
      a.kennungen.clear();
    }
    _aufrufe.clear();
    for (final s in _sitzungen.values.toList()) {
      _sitzungBeenden(s);
    }
    _sitzungen.clear();
    _plugins.clear();
    zustaende.allePluginMeldungenEntfernen();
    await _server.close(force: true);
  }

  Future<void> _bearbeiten(HttpRequest r) async {
    _Antwort antwort;
    try {
      antwort = await _antwort(r);
    } catch (x) {
      // Nur der Typ (E11): Der Text eines Fehlers könnte Inhalte tragen.
      _protokoll.eintrag(Art.fehler, 'Adresse der App für Plugins: unerwarteter Fehler (${x.runtimeType})');
      antwort = _fehler(500, 'Unerwarteter Fehler in moocp.');
    }
    try {
      final res = r.response
        ..statusCode = antwort.status
        ..headers.contentType = ContentType.json
        ..headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (antwort.status == HttpStatus.unauthorized) {
        res.headers.set(HttpHeaders.wwwAuthenticateHeader, 'Bearer');
      }
      res.write(jsonEncode(antwort.json));
      await res.close();
    } catch (_) {
      // Das Plugin wartet nicht mehr auf die Antwort.
    }
  }

  Future<_Antwort> _antwort(HttpRequest r) async {
    if (!_hostErlaubt(r)) {
      _protokoll.eintrag(Art.gesperrt, 'Anfrage an die Adresse der App für Plugins abgewiesen (Host oder Origin)');
      r.response.persistentConnection = false;
      return _fehler(HttpStatus.forbidden, 'Abgewiesen: Host oder Origin ist nicht erlaubt.');
    }
    final plugin = _pluginAus(r);
    if (plugin == null) {
      _protokoll.eintrag(Art.gesperrt, 'Anfrage an die Adresse der App für Plugins ohne gültigen Schlüssel abgewiesen');
      r.response.persistentConnection = false;
      return _fehler(HttpStatus.unauthorized, 'Nicht angemeldet.');
    }
    final funktion = _funktionen[r.uri.path];
    if (funktion == null) {
      r.response.persistentConnection = false;
      return _fehler(HttpStatus.notFound, 'Diese Funktion gibt es nicht.');
    }
    if (r.method != 'POST') {
      r.response.persistentConnection = false;
      return _fehler(HttpStatus.methodNotAllowed, 'Nur POST.');
    }
    final daten = await _inhalt(r);
    if (daten case final _Antwort fehler) return fehler;
    final kopf = _kontextAus(r, plugin);
    if (kopf.doppelt) {
      _protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Anfrage an ${r.uri.path} mit beiden Kontext-Köpfen abgewiesen',
      );
      return _fehler(HttpStatus.badRequest, 'Entweder $aufrufKopf oder $sitzungKopf senden, nicht beides zugleich.');
    }
    if (kopf.token != null && kopf.kontext == null || kopf.token == null && funktion.mitAufruf) {
      _protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Anfrage an ${r.uri.path} ohne gültiges '
        '${kopf.kopf == sitzungKopf ? 'Sitzungs-Token' : 'Aufruf-Token'} abgewiesen',
      );
      return _fehler(
        HttpStatus.forbidden,
        kopf.token == null
            ? 'Diese Funktion braucht im Kopf $aufrufKopf das Token des Aufrufs (moocp/aufruf aus _meta) '
                  'oder im Kopf $sitzungKopf das Token einer Plugin-Sitzung.'
            : kopf.kopf == sitzungKopf
            ? 'Das Token gehört zu keiner laufenden Plugin-Sitzung dieses Plugins; es gilt nur, solange die Sitzung '
                  'besteht.'
            : 'Das Token gehört zu keinem laufenden Aufruf dieses Plugins; es gilt nur, solange der Aufruf '
                  'läuft und nicht abgebrochen ist.',
      );
    }
    return funktion.ausfuehren(this, plugin, kopf.kontext, daten as Map<String, Object?>);
  }

  static const _erlaubteHosts = {'127.0.0.1', 'localhost'};

  /// Host und Origin wie beim MCP-Server (mcp_dart, allowedHosts): Der Host
  /// muss 127.0.0.1 oder localhost heißen; ein Origin, wenn es einen gibt,
  /// ebenso, und „null“ nie.
  static bool _hostErlaubt(HttpRequest r) {
    final host = r.headers.value(HttpHeaders.hostHeader)?.trim().toLowerCase();
    if (host == null || host.isEmpty) return false;
    final i = host.indexOf(':');
    final name = i >= 0 && i == host.lastIndexOf(':') ? host.substring(0, i) : host;
    if (!_erlaubteHosts.contains(name)) return false;
    final origin = r.headers.value('origin')?.trim();
    if (origin == null || origin.isEmpty) return true;
    if (origin.toLowerCase() == 'null') return false;
    final u = Uri.tryParse(origin);
    return u != null && u.host.isNotEmpty && _erlaubteHosts.contains(u.host.toLowerCase());
  }

  /// Das Plugin zum Schlüssel im Kopf; null ohne Schlüssel oder mit einem,
  /// den die App nicht kennt. Jeder angemeldete Schlüssel wird ganz
  /// verglichen, ohne früh abzubrechen.
  _Plugin? _pluginAus(HttpRequest r) {
    final kopf = r.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (!kopf.startsWith('Bearer ')) return null;
    final schluessel = utf8.encode(kopf.substring('Bearer '.length));
    if (schluessel.isEmpty) return null;
    _Plugin? treffer;
    for (final pl in _plugins.values) {
      if (_gleich(pl.schluessel, schluessel)) treffer = pl;
    }
    return treffer;
  }

  /// Das Token aus `Moocp-Aufruf` oder `Moocp-Sitzung` und der gültige Kontext
  /// dieses Plugins (Aufruf, Aktion oder Plugin-Sitzung).
  ({String? kopf, String? token, _Aufruf? kontext, bool doppelt}) _kontextAus(HttpRequest r, _Plugin plugin) {
    final aToken = r.headers.value(aufrufKopf)?.trim();
    final sToken = r.headers.value(sitzungKopf)?.trim();
    final hatA = aToken != null && aToken.isNotEmpty;
    final hatS = sToken != null && sToken.isNotEmpty;
    if (hatA && hatS) return (kopf: null, token: null, kontext: null, doppelt: true);
    if (hatA) {
      final a = _aufrufe[aToken];
      return (
        kopf: aufrufKopf,
        token: aToken,
        kontext: a != null && !a.vorbei && a.kurzname == plugin.kurzname ? a : null,
        doppelt: false,
      );
    }
    if (hatS) {
      final s = _sitzungen[sToken];
      return (
        kopf: sitzungKopf,
        token: sToken,
        kontext: s != null && !s.vorbei && s.kurzname == plugin.kurzname ? s : null,
        doppelt: false,
      );
    }
    return (kopf: null, token: null, kontext: null, doppelt: false);
  }

  /// Der Inhalt der Anfrage als JSON-Objekt, höchstens [anfrageHoechstens]
  /// Bytes; ein leerer Inhalt gilt als `{}`. Sonst die Antwort mit dem Fehler.
  ///
  /// Wird die Grenze überschritten, auch ohne Längenangabe im Kopf (chunked),
  /// hört die App sofort auf zu lesen und antwortet mit 413; die Verbindung
  /// schließt sie danach (dart:io verwirft eine Verbindung, deren Inhalt nicht
  /// zu Ende gelesen ist). So kann ein Plugin sie nicht mit einem Inhalt ohne
  /// Ende beschäftigen. Angehalten wird das Lesen, nicht abgebrochen: Ein
  /// Abbruch schlösse die Verbindung, bevor die Antwort hinausgeht.
  Future<Object> _inhalt(HttpRequest r) async {
    if (r.contentLength > anfrageHoechstens) {
      r.response.persistentConnection = false;
      return _zuGross();
    }
    final bytes = BytesBuilder(copy: false);
    final fertig = Completer<bool>();
    // Absichtlich nie abgebrochen: Ein Abbruch schlösse die Verbindung, bevor die
    // 413-Antwort hinausgeht (siehe Doku oben); sonst endet es über onDone/onError.
    // ignore: cancel_subscriptions
    late final StreamSubscription<List<int>> abo;
    abo = r.listen(
      (teil) {
        if (fertig.isCompleted) return;
        if (bytes.length + teil.length > anfrageHoechstens) {
          bytes.clear();
          abo.pause();
          fertig.complete(false);
          return;
        }
        bytes.add(teil);
      },
      onDone: () {
        if (!fertig.isCompleted) fertig.complete(true);
      },
      onError: (Object x) {
        if (!fertig.isCompleted) fertig.completeError(x);
      },
      cancelOnError: true,
    );
    if (!await fertig.future) {
      r.response.persistentConnection = false;
      return _zuGross();
    }
    if (bytes.isEmpty) return <String, Object?>{};
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes.takeBytes()));
    } on FormatException {
      return _fehler(HttpStatus.badRequest, 'Der Inhalt der Anfrage ist kein gültiges JSON in UTF-8.');
    }
    if (json is! Map<String, Object?>) {
      return _fehler(HttpStatus.badRequest, 'Der Inhalt der Anfrage muss ein JSON-Objekt sein.');
    }
    return json;
  }

  _Antwort _zuGross() =>
      _fehler(HttpStatus.requestEntityTooLarge, 'Die Anfrage ist größer als $anfrageHoechstens Bytes.');

  /// Jede Protokollzeile, die mit dem Namen eines Plugins beginnt, geht hier
  /// durch, mit und ohne Token. Den Text, den das Plugin selbst schreibt,
  /// prüft [_protokollSchreiben] vorher gegen die Datenschutzprüfung; was die App
  /// hier selbst schreibt, trägt keinen Text des Plugins.
  void _protokollzeile(_Plugin plugin, Protokoll ziel, String zeile) {
    ziel.eintrag(Art.info, '${plugin.aufrufer}: $zeile');
  }

  /// Der Name der angemeldeten Lehrkraft des Profils des Aufrufs kommt in die
  /// Namen der Datenschutzprüfung dieses Plugins (E36), sobald die App ihn kennt
  /// (MoodleZugang.lehrkraftNamen): beim Anmelden eines Aufrufs, vor jeder
  /// Prüfung und nach jeder Anfrage an Moodle. Nur im Arbeitsspeicher, wie
  /// alle Namen der Prüfung. Kennt die App ihn nicht, bleibt es dabei, dass ein
  /// Plugin von einer Seite nur den Hauptbereich bekommt.
  void _lehrkraftSperren(String kurzname, _Aufruf aufruf) {
    if (_plugins[kurzname]?.hatWegZurKi == false) return;
    final namen = aufruf.kontext.moodle.lehrkraftNamen;
    if (namen.isNotEmpty) pruefung.namenHinzufuegen(kurzname, namen, herkunft: Herkunft.lehrkraft);
  }

  /// Prüft [texte] des Plugins gegen seine Namen und Pfade (E36), wo ein
  /// Treffer nicht an die Lehrkraft gehen kann, weil der Text gleich ins
  /// Protokoll käme (Aufruf eines eingebauten Werkzeugs, Anfrage an Moodle).
  /// Bei einem Treffer steht im Protokoll [ziel], was abgelehnt ist, mit
  /// Plugin und Werkzeug, nie das Wort oder ein Auszug. Liefert true, wenn
  /// abgelehnt ist.
  bool _gesperrt(_Plugin plugin, _Aufruf? aufruf, Iterable<String> texte, String was, Protokoll ziel) {
    if (aufruf != null) _lehrkraftSperren(plugin.kurzname, aufruf);
    final t = pruefung.trifft(plugin.kurzname, texte);
    if (!t.name && !t.pfad) return false;
    final zusatz = switch (aufruf) {
      null => '',
      _ when aufruf.werkzeug != null => ', Werkzeug ${aufruf.werkzeug}',
      _ when aufruf.art == KontextArt.sitzung => ', Plugin-Sitzung',
      _ => ', Aktion',
    };
    ziel.eintrag(
      Art.gesperrt,
      '${plugin.aufrufer}$zusatz: '
      '$was abgelehnt (Datenschutzsperre: könnte personenbezogene Daten enthalten)',
    );
    return true;
  }

  static final _funktionen = <String, _Funktion>{
    pfadProfile: const _Funktion(mitAufruf: false, ausfuehren: _profileGeben),
    pfadSitzungBeginnen: const _Funktion(mitAufruf: false, ausfuehren: _sitzungBeginnen),
    pfadSitzungBeenden: const _Funktion(mitAufruf: false, ausfuehren: _sitzungBeendenFunktion),
    pfadProtokoll: const _Funktion(mitAufruf: false, ausfuehren: _protokollSchreiben),
    pfadArbeitsordner: const _Funktion(mitAufruf: true, ausfuehren: _arbeitsordnerGeben),
    pfadWerkzeug: const _Funktion(mitAufruf: true, ausfuehren: _werkzeugAufrufen),
    for (final (pfad, art) in [
      (pfadAuswahl, PluginDialogArt.auswahl),
      (pfadEingabe, PluginDialogArt.eingabe),
      (pfadPfadwahl, PluginDialogArt.pfad),
      (pfadHinweis, PluginDialogArt.hinweis),
    ])
      pfad: _Funktion(mitAufruf: true, ausfuehren: (a, pl, au, d) => _dialogZeigen(art, a, pl, au, d)),
    pfadFreigabe: const _Funktion(mitAufruf: true, ausfuehren: _freigabeAnfragen),
    pfadMoodleLesen: const _Funktion(mitAufruf: true, ausfuehren: _moodleLesen),
    pfadMoodleDatei: const _Funktion(mitAufruf: true, ausfuehren: _moodleDatei),
    pfadZusatzFreigabe: const _Funktion(mitAufruf: true, ausfuehren: _zusatzFreigabeAnfragen),
    pathCollectiveApproval: const _Funktion(mitAufruf: true, ausfuehren: _collectiveApprovalRequest),
    pfadZusatzSchreiben: const _Funktion(mitAufruf: true, ausfuehren: _zusatzSchreiben),
    pfadLaufBeginnen: const _Funktion(mitAufruf: true, ausfuehren: _laufBeginnen),
    pfadLaufBeenden: const _Funktion(mitAufruf: true, ausfuehren: _laufBeenden),
    pfadZusatzLesen: const _Funktion(mitAufruf: true, ausfuehren: _zusatzLesen),
    pfadZusatzDatei: const _Funktion(mitAufruf: true, ausfuehren: _zusatzDatei),
    pfadNamen: const _Funktion(mitAufruf: true, ausfuehren: _namenSperren),
    pfadPfade: const _Funktion(mitAufruf: true, ausfuehren: _pfadeSperren),
    pfadDatenordner: _Funktion(mitAufruf: false, ausfuehren: (a, pl, _, _) => ablageDatenordner(a._ablage, a.pruefung, pl.kurzname)),
    pfadEinstellungenSetzen: _Funktion(mitAufruf: false, ausfuehren: (a, pl, _, d) => ablageEinstellungenSetzen(a._ablage, pl.kurzname, d)),
    pfadEinstellungenLesen: _Funktion(mitAufruf: false, ausfuehren: (a, pl, _, d) => ablageEinstellungenLesen(a._ablage, pl.kurzname, d)),
    pfadGeheimnisSetzen: _Funktion(mitAufruf: false, ausfuehren: (a, pl, _, d) => ablageGeheimnisSetzen(a._ablage, pl.kurzname, d)),
    pfadGeheimnisLesen: _Funktion(mitAufruf: false, ausfuehren: (a, pl, _, d) => ablageGeheimnisLesen(a._ablage, pl.kurzname, d)),
    pfadGeheimnisLoeschen: _Funktion(mitAufruf: false, ausfuehren: (a, pl, _, d) => ablageGeheimnisLoeschen(a._ablage, pl.kurzname, d)),
    pfadZustand: const _Funktion(mitAufruf: false, ausfuehren: _zustandMelden),
  };

  /// `POST /v1/profile` `{}`: die Instanzprofile, in denen dieses Plugin
  /// eingeschaltet ist, mit technischem Namen (`profil`), Kennung, Anzeigename
  /// und aktuellem Anmeldestatus. Braucht keinen Kontext.
  static Future<_Antwort> _profileGeben(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    return (
      status: HttpStatus.ok,
      json: {
        'profile': [
          for (final p in a._profile())
            if (p.aktiv(plugin.kurzname))
              {
                'profil': p.profil.mcpName,
                'kennung': p.profil.kennung,
                'name': p.profil.name,
                'angemeldet': p.kontext.moodle.angemeldet && p.kontext.moodle.basis != null,
              },
        ],
      },
    );
  }

  /// `POST /v1/sitzung/beginnen` `{"profil": "moodle"}`: beginnt eine
  /// Plugin-Sitzung für das genannte Instanzprofil (technischer Name wie in
  /// `/v1/profile`). Voraussetzung: Das Plugin ist dort eingeschaltet (sonst
  /// 403) und das Profil ist angemeldet (sonst 503; moocp meldet nie für ein
  /// Plugin an). Antwort `{"token": "…"}`.
  static Future<_Antwort> _sitzungBeginnen(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final profilName = daten['profil'];
    if (profilName is! String || profilName.trim().isEmpty) {
      return _fehler(
        HttpStatus.badRequest,
        'profil fehlt: der technische Name des Instanzprofils (wie in $pfadProfile).',
      );
    }
    final gesucht = profilName.trim();
    final treffer = a._profile().where((p) => p.profil.mcpName == gesucht && p.aktiv(plugin.kurzname)).firstOrNull;
    if (treffer == null) {
      a._protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Plugin-Sitzung abgewiesen (Profil nicht vorhanden oder Plugin dort ausgeschaltet)',
      );
      return _fehler(
        HttpStatus.forbidden,
        'Abgelehnt: Das Plugin ist in diesem Instanzprofil nicht eingeschaltet oder das Profil gibt es nicht.',
      );
    }
    final moodle = treffer.kontext.moodle;
    if (!moodle.angemeldet || moodle.basis == null) return _nichtAngemeldet();
    final token = aufrufToken();
    late final _Aufruf sitzung;
    void beiAbmeldung() => a._sitzungBeenden(sitzung);
    sitzung = _Aufruf(
      KontextArt.sitzung,
      token,
      plugin.kurzname,
      null,
      treffer.kontext,
      treffer.profil.kennung,
      aufraeumen: () => moodle.abmeldeHoererEntfernen(beiAbmeldung),
    );
    a._sitzungen[token] = sitzung;
    moodle.abmeldeHoererHinzufuegen(beiAbmeldung);
    a._lehrkraftSperren(plugin.kurzname, sitzung);
    a._protokollzeile(plugin, treffer.kontext.protokoll, 'Plugin-Sitzung begonnen');
    return (status: HttpStatus.ok, json: {'token': token});
  }

  /// `POST /v1/sitzung/beenden` `{}` (mit Kopf `Moocp-Sitzung`) oder
  /// `{"token": "…"}`: beendet die Plugin-Sitzung; danach gilt das Token nicht
  /// mehr (403).
  static Future<_Antwort> _sitzungBeendenFunktion(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final _Aufruf? ziel;
    if (aufruf != null && aufruf.art == KontextArt.sitzung) {
      final feld = daten['token'];
      if (feld != null && feld != aufruf.token) {
        return _fehler(HttpStatus.badRequest, 'token im Inhalt passt nicht zum Kopf $sitzungKopf.');
      }
      ziel = aufruf;
    } else {
      final t = daten['token'];
      if (t is! String || t.trim().isEmpty) {
        return _fehler(HttpStatus.badRequest, 'token fehlt: im Kopf $sitzungKopf oder als Feld „token“.');
      }
      final s = a._sitzungen[t.trim()];
      ziel = s != null && !s.vorbei && s.kurzname == plugin.kurzname ? s : null;
    }
    if (ziel == null) {
      return _fehler(
        HttpStatus.forbidden,
        'Das Token gehört zu keiner laufenden Plugin-Sitzung dieses Plugins; es gilt nur, solange die Sitzung besteht.',
      );
    }
    a._sitzungBeenden(ziel);
    a._protokollzeile(plugin, ziel.kontext.protokoll, 'Plugin-Sitzung beendet');
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// Die Antwort, wenn die Datenschutzsperre etwas abgelehnt hat, das gleich
  /// ins Protokoll käme: ohne das Wort. Das Plugin kennt seine Namen.
  static _Antwort _sperrAntwort(String was) => _fehler(
    HttpStatus.unprocessableEntity,
    'Gesperrt: $was enthält ein Wort, das ein Name sein könnte, den dieses Plugin genannt hat, '
    'oder den Pfad eines Ordners, den die KI nicht kennen soll (etwa den Ordner, in dem moocp die Downloads '
    'über Zusatzadressen ablegt). Nichts davon steht im Protokoll.',
  );

  /// `POST /v1/namen` `{"namen": ["…", …]}`: Namen, die die App von nun an
  /// für dieses Plugin sperrt, bis sie endet (namenssperre.dart): in jeder
  /// Antwort an die KI und jeder Protokollzeile dieses Plugins, über alle
  /// Instanzprofile. Für ein Plugin, das ohne Moodle mit Personen arbeitet.
  /// Namen lassen sich nur hinzufügen, nie entfernen oder abfragen. Grenzen:
  /// [namenJeAnfrageHoechstens] je Anfrage, [nameHoechstens] Zeichen je Name,
  /// [namenJePluginHoechstens] verschiedene Namen je Plugin; darüber lehnt die
  /// App die ganze Anfrage ab und nimmt keinen davon auf. Ein Name ohne
  /// Buchstaben und Ziffern sperrt nichts und ist ein Fehler. Antwort `{}`;
  /// ins Protokoll geht nur die Zahl, keine Fehlermeldung nennt einen Namen.
  static Future<_Antwort> _namenSperren(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final liste = daten['namen'];
    if (liste is! List || liste.isEmpty) {
      return _fehler(HttpStatus.badRequest, 'namen fehlt: eine Liste mit mindestens einem Namen als Text.');
    }
    if (liste.length > namenJeAnfrageHoechstens) {
      return _fehler(
        HttpStatus.requestEntityTooLarge,
        'Zu viele Namen: höchstens $namenJeAnfrageHoechstens je Anfrage; nichts aufgenommen.',
      );
    }
    final namen = <String>[];
    for (final (i, n) in liste.indexed) {
      final nr = i + 1;
      if (n is! String) return _fehler(HttpStatus.badRequest, 'Name Nr. $nr ist kein Text; nichts aufgenommen.');
      if (n.length > nameHoechstens) {
        return _fehler(
          HttpStatus.badRequest,
          'Name Nr. $nr ist länger als $nameHoechstens Zeichen; nichts aufgenommen.',
        );
      }
      if (!Namenssperre.hatTeile(n)) {
        return _fehler(
          HttpStatus.badRequest,
          'Name Nr. $nr enthält keinen Buchstaben und keine Ziffer; nichts aufgenommen.',
        );
      }
      namen.add(n);
    }
    final neu = Namenssperre()..hinzufuegen(namen);
    if (a.pruefung.anzahl(plugin.kurzname) + neu.anzahl > namenJePluginHoechstens) {
      return _fehler(
        HttpStatus.requestEntityTooLarge,
        'Zu viele Namen: Je Plugin hält moocp höchstens $namenJePluginHoechstens verschiedene; nichts aufgenommen.',
      );
    }
    a.pruefung.namenHinzufuegen(plugin.kurzname, namen);
    aufruf!.kontext.protokoll.eintrag(
      Art.info,
      '${plugin.aufrufer}: ${namen.length} ${namen.length == 1 ? 'Name' : 'Namen'} zum Sperren genannt',
    );
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/pfade` `{"pfade": ["…", …]}`: Pfade von Ordnern oder Dateien,
  /// die nicht an die KI gehören (etwa ein Ordner mit Abgaben, den das Plugin
  /// selbst angelegt hat). Die App sperrt sie von nun an für dieses Plugin, bis
  /// sie endet, wie die Namen (datenschutz.dart): in jeder Antwort an die KI
  /// (mit Datenschutzwarnung, zusammen mit Namen und dem Ordner für Downloads)
  /// und jeder Protokollzeile (Platzhalter). Nur hinzufügen, nie entfernen oder
  /// abfragen. Grenzen: [pfadeJeAnfrageHoechstens] je Anfrage, [gemeldeterPfadHoechstens]
  /// Zeichen je Pfad, [pfadeJePluginHoechstens] verschiedene je Plugin; ein
  /// Pfad braucht mindestens zwei Teile. Verstößt etwas, nimmt die App keinen
  /// auf. Antwort `{}`; ins Protokoll geht nur die Zahl, keine Meldung nennt
  /// einen Pfad.
  static Future<_Antwort> _pfadeSperren(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final liste = daten['pfade'];
    if (liste is! List || liste.isEmpty) {
      return _fehler(HttpStatus.badRequest, 'pfade fehlt: eine Liste mit mindestens einem Pfad als Text.');
    }
    if (liste.length > pfadeJeAnfrageHoechstens) {
      return _fehler(
        HttpStatus.requestEntityTooLarge,
        'Zu viele Pfade: höchstens $pfadeJeAnfrageHoechstens je Anfrage; nichts aufgenommen.',
      );
    }
    final pfade = <String>[];
    for (final (i, x) in liste.indexed) {
      final nr = i + 1;
      if (x is! String) return _fehler(HttpStatus.badRequest, 'Pfad Nr. $nr ist kein Text; nichts aufgenommen.');
      if (x.length > gemeldeterPfadHoechstens) {
        return _fehler(
          HttpStatus.badRequest,
          'Pfad Nr. $nr ist länger als $gemeldeterPfadHoechstens Zeichen; nichts aufgenommen.',
        );
      }
      if (!Datenschutzpruefung.pfadTaugt(x)) {
        return _fehler(
          HttpStatus.badRequest,
          'Pfad Nr. $nr hat weniger als zwei Teile (ein Laufwerk, die Wurzel oder ein einzelner Name sperrte zu viel); '
          'nichts aufgenommen.',
        );
      }
      pfade.add(x);
    }
    if (a.pruefung.pfadAnzahl(plugin.kurzname) + a.pruefung.pfadeNeu(plugin.kurzname, pfade) > pfadeJePluginHoechstens) {
      return _fehler(
        HttpStatus.requestEntityTooLarge,
        'Zu viele Pfade: Je Plugin hält moocp höchstens $pfadeJePluginHoechstens verschiedene; nichts aufgenommen.',
      );
    }
    a.pruefung.pfadeHinzufuegen(plugin.kurzname, pfade);
    aufruf!.kontext.protokoll.eintrag(
      Art.info,
      '${plugin.aufrufer}: ${pfade.length} ${pfade.length == 1 ? 'Pfad' : 'Pfade'} zum Sperren genannt',
    );
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// Moodle braucht die Anmeldung, und das Profil ist nicht angemeldet
  /// (praktisch: nach einem Abmelden, denn vorher läuft kein MCP-Server und
  /// damit kein Aufruf, E13): 503 mit dem Satz, den dann auch die eingebauten
  /// Werkzeuge melden ([NichtAngemeldet]) -- ein Wortlaut aus einer Quelle.
  /// Moodle wird dabei nicht gefragt, und angemeldet wird auch nicht (A2, E7).
  static _Antwort _nichtAngemeldet() => _fehler(HttpStatus.serviceUnavailable, NichtAngemeldet().meldung);

  static _Antwort _abgebrochen(_Aufruf aufruf) => _fehler(
    HttpStatus.conflict,
    'Abgebrochen: ${aufruf.art.zuEnde}.',
  );

  /// An error of the Moodle access as a response: refused (403), not logged
  /// in (503), too large (413), a download that could not be stored on this
  /// computer (500, not Moodle's fault), otherwise an error of Moodle or the
  /// connection (502). The messages name no parameter values.
  static _Antwort _moodleFehler(MoodleFehler x) => switch (x) {
    DownloadNotSaved() => _fehler(HttpStatus.internalServerError, x.meldung),
    AnfrageGesperrt() => _fehler(HttpStatus.forbidden, x.meldung),
    NichtAngemeldet() => _nichtAngemeldet(),
    AntwortZuGross() => _fehler(
      HttpStatus.requestEntityTooLarge,
      '${x.meldung} Größere Inhalte über $pfadMoodleDatei in den Ordner des Plugins laden.',
    ),
    DownloadZuGross() => _fehler(HttpStatus.requestEntityTooLarge, x.meldung),
    _ => _fehler(HttpStatus.badGateway, x.meldung),
  };

  /// Prüft `pfad` und `methode` einer Anfrage an Moodle und liefert den
  /// Moodle-Pfad ([pluginAdresse]); sonst die Antwort mit dem Fehler. Eine andere
  /// Methode als GET lehnt die App ab, bevor sie etwas fragt: Ein Plugin liest
  /// hier nur.
  static Object _moodleAdresse(AppAdresse a, _Plugin plugin, _Aufruf aufruf, Map<String, Object?> daten) {
    final moodle = aufruf.kontext.moodle;
    final basis = moodle.basis;
    if (!moodle.anmeldungBesteht || basis == null) return _nichtAngemeldet();
    final Uri uri;
    try {
      uri = pluginAdresse(daten['pfad']);
    } on FormatException catch (x) {
      aufruf.kontext.protokoll.eintrag(Art.gesperrt, '${plugin.aufrufer}: Anfrage an Moodle abgewiesen (Pfad ungültig)');
      return _fehler(HttpStatus.badRequest, x.message);
    }
    // Pfad und Parameternamen stehen gleich im Protokoll: Sie kommen vom
    // Plugin und gehen durch die Datenschutzprüfung, roh und dekodiert.
    final namen = uri.hasQuery ? uri.query.split('&').map((t) => t.split('=').first) : const <String>[];
    if (a._gesperrt(
      plugin,
      aufruf,
      [uri.path, _dekodiert(uri.path), for (final n in namen) ...[n, _dekodiert(n)]],
      'Anfrage an Moodle',
      aufruf.kontext.protokoll,
    )) {
      return _sperrAntwort('Der Pfad');
    }
    final methode = daten['methode'] ?? 'GET';
    if (methode != 'GET') {
      // Nur bekannte Methoden ins Protokoll: Der Text kommt vom Plugin.
      final m = _methoden.contains(methode) ? methode as String : '?';
      final ziel = plugin.hatWegZurKi ? adresseOhneWerte(uri) : sichererPfadImProtokoll(uri);
      aufruf.kontext.protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Gesperrt: $m $ziel (nur Lesen)',
      );
      return _fehler(
        HttpStatus.methodNotAllowed,
        'Abgelehnt: Ein Plugin liest über die Adresse der App nur (GET). Ändern in Moodle geht über die '
        'eingebauten Werkzeuge ($pfadWerkzeug), mit Freigabe, Namensprüfung und Rücklesen.',
      );
    }
    return uri;
  }

  static const _methoden = {'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD', 'OPTIONS'};

  /// Prozentkodierung aufgelöst; was sich nicht auflösen lässt, bleibt roh.
  static String _dekodiert(String s) {
    try {
      return Uri.decodeComponent(s.replaceAll('+', ' '));
    } on ArgumentError {
      return s;
    } on FormatException {
      return s;
    }
  }

  /// `POST /v1/moodle/lesen` `{"pfad": "/…?…"}`: liest eine Seite oder Datei
  /// der Instanz des Profils des Aufrufs, mit dessen Sitzung, und folgt
  /// Umleitungen, jede geprüft wie die Adresse selbst. Antwort `{"status": …,
  /// "inhaltstyp": …, "pfad": …, "text": …}`: der Status von Moodle, der
  /// Inhaltstyp, der Pfad nach den Umleitungen (ohne Rechner) und der Inhalt
  /// als Text, höchstens [textHoechstens] Bytes: von einer HTML-Seite nur
  /// ihr Hauptbereich, aus jedem Text der sesskey entfernt
  /// (moodle_lesen.dart, [textFuerPlugin]); eine HTML-Seite ohne Hauptbereich
  /// gibt es nicht (502). Nie Cookies oder andere Kopfzeilen von Moodle.
  /// Endet der äußere Aufruf, geht nichts mehr hinaus.
  static Future<_Antwort> _moodleLesen(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final adresse = _moodleAdresse(a, plugin, aufruf!, daten);
    if (adresse case final _Antwort fehler) return fehler;
    final moodle = aufruf.kontext.moodle;
    try {
      final r = await Future.any<Antwort?>([
        moodle.lesenAls(
          PluginAufrufer(moodle, plugin.aufrufer, ohneWegZurKi: !plugin.hatWegZurKi),
          adresse as Uri,
          hoechstens: textHoechstens,
        ),
        aufruf.ende.then((_) => null),
      ]);
      if (aufruf.vorbei || r == null) return _abgebrochen(aufruf);
      return _seiteFuerPlugin(a, plugin, aufruf, r, zusatzadresse: false);
    } on MoodleFehler catch (x) {
      return aufruf.vorbei ? _abgebrochen(aufruf) : _moodleFehler(x);
    }
  }

  /// Die Antwort mit einer gelesenen Seite: Status, Inhaltstyp, Pfad nach den
  /// Umleitungen und der Text, wie ihn ein Plugin bekommt ([textFuerPlugin]).
  /// Vorher kommt der Name der Lehrkraft in die Datenschutzprüfung, falls die App
  /// ihn gerade auf dieser Seite erst gefunden hat.
  static _Antwort _seiteFuerPlugin(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf aufruf,
    Antwort r, {
    required bool zusatzadresse,
  }) {
    a._lehrkraftSperren(plugin.kurzname, aufruf);
    // Pfad und Protokoll nennen den Moodle-Pfad, ohne Basispfad (E40).
    final u = moodleUri(r);
    final String text;
    try {
      text = textFuerPlugin(r, zusatzadresse: zusatzadresse, sesskeys: [aufruf.kontext.moodle.sesskeyBekannt]);
    } on KeinHauptbereich {
      final ziel = u == null ? '?' : (plugin.hatWegZurKi ? skriptPfad(u) : sichererPfadImProtokoll(u));
      aufruf.kontext.protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Seite nicht geliefert (kein Hauptbereich): GET $ziel',
      );
      return _fehler(HttpStatus.badGateway, KeinHauptbereich.meldung);
    }
    if (u == null) return _fehler(HttpStatus.badGateway, 'Moodle-Pfad der Antwort nicht lesbar.');
    return (
      status: HttpStatus.ok,
      json: {
        'status': r.status,
        'inhaltstyp': r.inhaltstyp,
        'pfad': '${u.path}${MoodleZugang.querySicher(u)}',
        'text': text,
      },
    );
  }

  /// `POST /v1/moodle/datei` `{"pfad": "/…", "dateiname": …}`: lädt eine
  /// Datei der Instanz in den Unterordner des Plugins im Arbeitsordner des
  /// Profils (`plugin-<Kurzname>`, wie /v1/arbeitsordner) -- bzw. bei einem
  /// Plugin ohne Weg zur KI in dessen Datenordner (ablage.dart, E42) --, mit
  /// denselben Prüfungen wie /v1/moodle/lesen und den Grenzen des Downloads
  /// der eingebauten Werkzeuge (Größe, keine Seite statt einer Datei, keine
  /// Umleitung). `dateiname` ist optional, sonst der letzte Teil des Pfads.
  /// Eine vorhandene Datei wird nie überschrieben. Antwort `{"datei": …,
  /// "bytes": …}`. Endet der äußere Aufruf, bricht das Laden ab, und es bleibt
  /// keine Datei liegen.
  static Future<_Antwort> _moodleDatei(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final adresse = _moodleAdresse(a, plugin, aufruf!, daten);
    if (adresse case final _Antwort fehler) return fehler;
    final uri = adresse as Uri;
    final name = _dateiname(daten['dateiname'], uri);
    if (name == null) {
      return _fehler(
        HttpStatus.badRequest,
        'dateiname ist ein einfacher Dateiname ohne Ordner, ohne Steuerzeichen und ohne \\ / : * ? " < > |, '
        'höchstens 120 Zeichen, nicht mit „.“ am Anfang.',
      );
    }
    final String ordner;
    if (plugin.hatWegZurKi) {
      ordner = p.normalize(p.absolute(aufruf.kontext.arbeitsordner, 'plugin-${plugin.kurzname}'));
    } else {
      final ablage = a._ablage;
      if (ablage == null) {
        return _fehler(HttpStatus.serviceUnavailable, 'moocp hat hier keinen Datenordner für Plugins.');
      }
      try {
        ordner = await ablage.datenordner(plugin.kurzname);
      } on FileSystemException catch (x) {
        return _fehler(HttpStatus.internalServerError, 'Der Datenordner ließ sich nicht anlegen (${x.runtimeType}).');
      } on PrivaterOrdnerFehler {
        return _fehler(
          HttpStatus.internalServerError,
          'Der Datenordner ist nicht privat; moocp schreibt dort nichts.',
        );
      }
    }
    final ziel = File(p.join(ordner, name));
    if (!p.isWithin(ordner, ziel.path)) return _fehler(HttpStatus.badRequest, 'dateiname ist ungültig.');
    try {
      await Directory(ordner).create(recursive: true);
      if (await ziel.exists()) {
        return _fehler(HttpStatus.conflict, 'Die Datei $name liegt schon im Ordner des Plugins; nichts überschrieben.');
      }
    } on FileSystemException catch (x) {
      return _fehler(HttpStatus.internalServerError, 'Der Ordner $ordner ließ sich nicht anlegen (${x.runtimeType}).');
    }
    final moodle = aufruf.kontext.moodle;
    final laden = moodle.herunterladenAls(
      PluginAufrufer(moodle, plugin.aufrufer, ohneWegZurKi: !plugin.hatWegZurKi),
      uri,
      ziel,
      abbruch: aufruf.ende,
    );
    // Wurde die Datei im selben Augenblick fertig, in dem der Aufruf endete,
    // bleibt sie nicht liegen.
    unawaited(
      laden.then(
        (_) async {
          if (aufruf.vorbei) await ziel.delete().then((_) {}, onError: (Object _) {});
        },
        onError: (Object _) {},
      ),
    );
    try {
      final bytes = await Future.any<int?>([laden, aufruf.ende.then((_) => null)]);
      if (aufruf.vorbei || bytes == null) return _abgebrochen(aufruf);
      return (status: HttpStatus.ok, json: {'datei': ziel.path, 'bytes': bytes});
    } on MoodleFehler catch (x) {
      return aufruf.vorbei ? _abgebrochen(aufruf) : _moodleFehler(x);
    }
  }

  /// Prüft eine Anfrage zum Schreiben über eine Zusatzadresse
  /// (moodle_schreiben.dart), für die Freigabe wie für das Schreiben, in
  /// dieser Reihenfolge: angemeldet, Methode, Pfad, Formularfelder, die
  /// Datenschutzprüfung gegen Pfad, Parameter- und Feldnamen (sie stehen im
  /// Protokoll und im Dialog), sesskey vom Plugin, dann die Adresse
  /// ([ZusatzAufrufer]). Liefert Adresse, Felder und die passende
  /// Zusatzadresse; sonst die Antwort mit dem Fehler. Moodle wird dabei nicht
  /// gefragt, und niemand sieht einen Dialog.
  static Object _zusatzPruefen(AppAdresse a, _Plugin plugin, _Aufruf aufruf, Map<String, Object?> daten) {
    final moodle = aufruf.kontext.moodle;
    final basis = moodle.basis;
    final protokoll = aufruf.kontext.protokoll;
    if (!moodle.anmeldungBesteht || basis == null) return _nichtAngemeldet();
    if (daten['methode'] != 'POST') {
      protokoll.eintrag(Art.gesperrt, '${plugin.aufrufer}: Schreiben über eine Zusatzadresse abgewiesen (Methode)');
      return _fehler(
        HttpStatus.methodNotAllowed,
        'methode ist „POST“: Über eine Zusatzadresse schreibt ein Plugin nur mit POST und Formularfeldern. '
        'Dateien hochladen geht nicht.',
      );
    }
    final Uri uri;
    final Felder felder;
    try {
      uri = pluginAdresse(daten['pfad']);
      felder = felderAusJson(daten['felder']);
    } on FormatException catch (x) {
      protokoll.eintrag(Art.gesperrt, '${plugin.aufrufer}: Schreiben über eine Zusatzadresse abgewiesen (Anfrage ungültig)');
      return _fehler(HttpStatus.badRequest, x.message);
    }
    if (a._gesperrt(
      plugin,
      aufruf,
      [
        uri.path,
        _dekodiert(uri.path),
        for (final n in parameterNamen(uri)) ...[n, _dekodiert(n)],
        for (final f in felder) f.key,
      ],
      'Anfrage an Moodle',
      protokoll,
    )) {
      return _sperrAntwort('Der Pfad, ein Parametername oder ein Feldname');
    }
    final pruefer = ZusatzAufrufer(
      moodle,
      plugin.aufrufer,
      plugin.zusatzadressen,
      umleitung: false,
      ohneLauf: !plugin.hatWegZurKi,
    );
    final settingsBereich = adminSettingsGesperrt(uri, felder: felder);
    final regel = pruefer.gesperrtDurch(uri) ?? (settingsBereich == null ? null : 'Bereich $settingsBereich');
    if (regel != null) {
      protokoll.eintrag(Art.gesperrt, pruefer.sperrzeile('POST', uri, regel));
      return _fehler(HttpStatus.forbidden, pruefer.sperrmeldung(uri, regel));
    }
    final zusatzadresse = pruefer.zusatzadresse(uri);
    if (zusatzadresse == null || !pruefer.erlaubt('POST', uri, felder, null, null)) {
      protokoll.eintrag(Art.gesperrt, pruefer.ablehnzeile('POST', uri, felder));
      return _fehler(HttpStatus.forbidden, pruefer.ablehnmeldung('POST', uri));
    }
    return (uri: uri, felder: felder, zusatzadresse: zusatzadresse);
  }

  /// `POST /v1/moodle/zusatz/freigabe` `{"methode": "POST", "pfad": "/…?…",
  /// "felder": [{"name": …, "wert": …}, …], "titel": …, "zusammenfassung":
  /// …, "ab": …}`: Schritt 1 eines Schreibvorgangs über eine Zusatzadresse
  /// (moodle_schreiben.dart). Was nicht erlaubt ist, lehnt die App ohne Dialog
  /// ab. Sonst fragt sie die Lehrkraft nach ihrer Freigabestufe im Profil
  /// (`ab`: „mittel“ als Vorgabe oder „keine“ für immer fragen; „alle“ wird
  /// abgelehnt, denn das Plugin darf nur strenger fragen lassen), mit
  /// dem Plugin als Aufrufer. Antwort `{"ausgang": "freigegeben", "kennung":
  /// …}` (mit `"ohneFrage": true`, wenn die Stufe die Frage ausgelassen hat)
  /// oder `{"ausgang": "abgelehnt" | "abgebrochen"}`. Die Kennung gilt einmal,
  /// nur in diesem Kontext, und bleibt an Methode, Pfad samt Parametern und
  /// Formularfelder gebunden.
  ///
  /// Code-Prüfung (E43): Enthält ein Formularwert Code ohne Abschottung
  /// (`<script>`, `on…`, `javascript:` …; jede Stelle zählt als neu), lehnt die
  /// App ohne Dialog ab, außer die Anfrage trägt `"code_ausnahme"` (die
  /// Begründung). Dann fragt sie die Lehrkraft zuerst in der Codewarnung, auf
  /// jeder Stufe und auch im Testbetrieb; die Antwort trägt bei Erfolg
  /// `"code_ausnahme": true`.
  ///
  /// Testbetrieb (E35): Läuft ein Lauf und passen die Adresse und die
  /// Formularfelder zu seinem Kurs und seiner Aktivität
  /// (laufBindungVerletzt), geht der Kurs des Laufs mit
  /// an die Freigabe; ist er ein gebundener Testkurs, gibt der Testbetrieb
  /// frei (McpDienst). Dann trägt die Antwort `"testbetrieb": true` und einen
  /// Hinweis, und die Kennung gilt nur in diesem Lauf. Außerhalb eines Laufs
  /// kennt die App den Kurs nicht, und es kommt der Dialog.
  static Future<_Antwort> _zusatzFreigabeAnfragen(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final geprueft = _zusatzPruefen(a, plugin, aufruf!, daten);
    if (geprueft case final _Antwort fehler) return fehler;
    final operation = geprueft as _Geprueft;
    final (:uri, :felder, :zusatzadresse) = operation;
    final head = _approvalHead(daten);
    if (head case final _Antwort headError) return headError;
    final (:titel, :zusammenfassung, ab: abAnfrage) = head as _ApprovalHead;
    final istAdmin = istAdminPfad(uri.path) || zusatzadresse.istAdmin;
    // Adminbereich: immer fragen, auf jeder Stufe und auch im Testbetrieb nie
    // automatisch freigeben (E42).
    final ab = istAdmin ? Bestaetigungen.keine : abAnfrage;
    // Code in den Formularwerten (E43): Das Plugin sendet sie ungeprüft an
    // Moodle, also prüft moocp sie hier auf dieselben Regeln wie jeden Text.
    final code = _codeFindings(felder);
    // Ist code_ausnahme gesetzt, wird die Begründung vorab geprüft, wie bei den
    // Werkzeugen, auch wenn sie ohne Befund nichts bewirkt.
    String? begruendung;
    if (daten['code_ausnahme'] != null) {
      try {
        begruendung = begruendungAus(daten['code_ausnahme']);
      } on MoodleFehler catch (x) {
        return _fehler(HttpStatus.badRequest, x.meldung);
      }
    }
    if (code.isEmpty) {
      begruendung = null;
    } else if (begruendung == null) {
      a._protokollzeile(plugin, aufruf.kontext.protokoll, 'Schreiben über eine Zusatzadresse abgewiesen (Code in den Formularfeldern)');
      return _fehler(
        HttpStatus.forbidden,
        'Abgelehnt, nichts gesendet: Code ohne Abschottung in den Formularfeldern.\n'
        '${codeMeldung(code)}\n$codeAusnahmeHinweis\n'
        'Eine Codeausnahme fordert ein Plugin mit dem Feld code_ausnahme (Begründung) in dieser Anfrage an.',
      );
    }
    return _einzeln(a, plugin, aufruf, () async {
      var codeausnahme = false;
      if (begruendung != null) {
        Future<CodewarnungAusgang> codeFragen() => aufruf.kontext.codewarnung(
          warnung: Codewarnung(
            // Der Name steht auch im Protokoll (codewarnungFragen): für ein Plugin
            // ohne Weg zur KI also nur der sichere Pfad (E42).
            werkzeug: 'Schreiben über eine Zusatzadresse (POST '
                '${plugin.hatWegZurKi ? skriptAdresse(uri) : sichererPfadImProtokoll(uri)})',
            befunde: code,
            begruendung: begruendung!,
          ),
          abbruch: aufruf.ende,
          aufrufer: plugin.aufrufer,
        );
        final codeAusgang = await (aufruf.uhr?.waehrendPause(codeFragen) ?? codeFragen());
        codeausnahme = codeAusgang == CodewarnungAusgang.erteilt && !aufruf.vorbei;
        final verworfen = codeAusgang == CodewarnungAusgang.abgelehnt && !aufruf.vorbei ? 'abgelehnt' : 'abgebrochen';
        // Der Ausgang steht schon im Protokoll (codewarnungFragen); diese Zeile
        // nennt zusätzlich das Plugin.
        a._protokollzeile(
          plugin,
          aufruf.kontext.protokoll,
          'Codeausnahme zum Schreiben über eine Zusatzadresse -- ${codeausnahme ? 'erteilt' : verworfen}',
        );
        if (!codeausnahme) {
          return (status: HttpStatus.ok, json: <String, Object?>{'ausgang': verworfen});
        }
      }
      // Nur ein Lauf, zu dem Adresse und Formularfelder passen, bringt den
      // Kurs mit, den die App selbst ermittelt hat; nur dann kann der
      // Testbetrieb freigeben. Die Felder zählen mit, weil Moodle sie vor den
      // Parametern der Adresse liest. Im Adminbereich gibt der Testbetrieb
      // nie automatisch frei.
      final lauf = _testRunFor(aufruf, istAdmin, [operation]);
      Future<PluginFreigabeAusgang> fragen() => aufruf.kontext.pluginFreigabe(
        titel: titel,
        zusammenfassung: zusammenfassung,
        ab: ab,
        abbruch: aufruf.ende,
        aufrufer: plugin.aufrufer,
        punkte: zusatzFreigabePunkte(uri, felder, zusatzadresse),
        protokolltitel: istAdmin
            ? 'Schreiben im Adminbereich über eine Zusatzadresse eines Plugins'
            : 'Schreiben über eine Zusatzadresse eines Plugins',
        laufKurs: lauf?.kurs,
      );
      final ausgang = await (aufruf.uhr?.waehrendPause(fragen) ?? fragen());
      final (:erteilt, :automatisch, :ohneFrage, :wort, :ausgangText) = _approvalOutcome(
        ausgang,
        ab: ab,
        istAdmin: istAdmin,
        lauf: lauf,
        aufruf: aufruf,
      );
      a._protokollzeile(
        plugin,
        aufruf.kontext.protokoll,
        'Freigabe zum Schreiben über eine Zusatzadresse (POST '
        '${plugin.hatWegZurKi ? skriptAdresse(uri) : sichererPfadImProtokoll(uri)}) -- $wort',
      );
      if (!erteilt) return (status: HttpStatus.ok, json: <String, Object?>{'ausgang': ausgangText});
      final kennung = aufrufToken();
      aufruf.kennungen[kennung] = (
        pfad: daten['pfad'] as String,
        summe: felderSumme(felder),
        testlauf: automatisch ? lauf : null,
        ohneFrage: ohneFrage,
      );
      return (
        status: HttpStatus.ok,
        json: <String, Object?>{
          'ausgang': ausgangText,
          'kennung': kennung,
          if (ohneFrage) 'ohneFrage': true,
          if (codeausnahme) 'code_ausnahme': true,
          if (automatisch) ...{'testbetrieb': true, 'hinweis': testfreigabeHinweis},
        },
      );
    });
  }

  /// The head of an approval request for writing through a Zusatzadresse, the
  /// same for the single and the collective approval: title and summary as
  /// plain text, and `ab` (never "alle": a plugin may only make moocp ask
  /// more). Returns the three values or the error answer.
  static Object _approvalHead(Map<String, Object?> daten) {
    final t = daten['titel'];
    final z = daten['zusammenfassung'];
    final titel = t is String ? einzeilig(t, dialogTitelHoechstens) : '';
    final zusammenfassung = z is String ? mehrzeilig(z, dialogTextHoechstens) : '';
    if (titel.isEmpty) return _fehler(HttpStatus.badRequest, 'titel fehlt: eine Zeile Text als Überschrift.');
    if (zusammenfassung.isEmpty) {
      return _fehler(HttpStatus.badRequest, 'zusammenfassung fehlt: was geschrieben werden soll, als Text.');
    }
    final ab = _abAus(daten);
    if (ab == null || ab == Bestaetigungen.alle) return _fehler(HttpStatus.badRequest, _abZusatzFehler);
    return (titel: titel, zusammenfassung: zusammenfassung, ab: ab);
  }

  /// Code in the form values (E43): the plugin sends them to Moodle unchecked,
  /// so moocp checks them with the same rules as any text, for the single and
  /// the collective approval alike.
  static List<CodeBefund> _codeFindings(Felder felder) => codeImTextBefunde(
    {for (final (i, f) in felder.indexed) '$i': f.value},
    ort: (k) => 'Feld ${felder[int.parse(k)].key}',
  );

  /// The run the test mode may approve for: only outside the admin area and
  /// only if the run's course and activity fit the address and the form fields
  /// of every one of [vorgaenge], so a collective approval is approved
  /// automatically only if the test mode would approve each operation alone.
  static Lauf? _testRunFor(_Aufruf aufruf, bool istAdmin, Iterable<_Geprueft> vorgaenge) {
    final lauf = aufruf.laufend;
    if (istAdmin || lauf == null) return null;
    return vorgaenge.every((v) => laufBindungVerletzt(lauf, v.uri, felder: v.felder) == null) ? lauf : null;
  }

  /// What an outcome of the approval means, for the single and the collective
  /// approval alike. With "ab: keine" no level skips the question, so an
  /// `ohneFrage` that arrives anyway is no approval. The automatic approval of
  /// the test mode holds only while the run in which it came is running, and
  /// never for the admin area.
  static ({bool erteilt, bool automatisch, bool ohneFrage, String wort, String ausgangText}) _approvalOutcome(
    PluginFreigabeAusgang ausgang, {
    required Bestaetigungen ab,
    required bool istAdmin,
    required Lauf? lauf,
    required _Aufruf aufruf,
  }) {
    final automatisch = !istAdmin && ausgang == PluginFreigabeAusgang.automatisch && lauf != null && !lauf.vorbei;
    final ohneFrage = ausgang == PluginFreigabeAusgang.ohneFrage && ab != Bestaetigungen.keine;
    final erteilt = (ausgang == PluginFreigabeAusgang.freigegeben || ohneFrage || automatisch) && !aufruf.vorbei;
    final (wort, ausgangText) = switch (ausgang) {
      _ when erteilt && automatisch => ('im Testbetrieb automatisch erteilt', 'freigegeben'),
      _ when erteilt && ohneFrage => ('ohne Frage erteilt', 'freigegeben'),
      _ when erteilt => ('erteilt', 'freigegeben'),
      PluginFreigabeAusgang.abgelehnt => ('abgelehnt', 'abgelehnt'),
      _ => ('abgebrochen', 'abgebrochen'),
    };
    return (erteilt: erteilt, automatisch: automatisch, ohneFrage: ohneFrage, wort: wort, ausgangText: ausgangText);
  }

  /// `POST /v1/moodle/zusatz/sammelfreigabe` with `{"titel": …,
  /// "zusammenfassung": …, "ab": …, "vorgaenge": [{"methode": "POST", "pfad":
  /// "/…?…", "felder": […], "zeile": …}, …]}`: step 1 for several writes
  /// through Zusatzadressen in a single dialog (E45). On approval the answer
  /// is `{"ausgang": "freigegeben", "kennungen": […]}`, one id per operation
  /// in the order of the request (plus `"ohneFrage": true` as in
  /// [_zusatzFreigabeAnfragen]), otherwise `{"ausgang": "abgelehnt" |
  /// "abgebrochen"}` without ids.
  ///
  /// Each operation goes through the very same checks as a single approval
  /// ([_zusatzPruefen], [_codeFindings]) before any dialog; the first one that
  /// fails rejects the whole request and names its 1-based place in the list
  /// ("Vorgang 3: …"). Nothing is approved in advance: every id is bound
  /// exactly like a single one (path character by character, sum over the
  /// fields of its own operation) and is spent by `/zusatz/schreiben`. The
  /// binding to the course and activity of a run is, as with the single
  /// approval, a condition of the test mode's automatic approval only, not a
  /// check before the dialog.
  ///
  /// Stricter than the single approval, by decision: at most
  /// [collectiveOperationsMax] operations, [collectiveFieldShapesMax] distinct
  /// shapes of field names over all of them (running numbers in a name do not
  /// count, [fieldNameShape]) and [collectiveFieldsPerOperationMax] fields in
  /// one operation, `zeile` one visible line of at most
  /// [collectiveLineMax] characters, all rejected and never cut off, and no
  /// code exception: an operation with code in its form values fails the whole
  /// request (whoever needs `code_ausnahme` uses the single approval). Title
  /// and summary are treated as in the single approval.
  static Future<_Antwort> _collectiveApprovalRequest(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final protokoll = aufruf!.kontext.protokoll;
    final moodle = aufruf.kontext.moodle;
    if (!moodle.anmeldungBesteht || moodle.basis == null) return _nichtAngemeldet();
    final head = _approvalHead(daten);
    if (head case final _Antwort headError) return headError;
    final (:titel, :zusammenfassung, ab: requestedAb) = head as _ApprovalHead;
    final raw = daten['vorgaenge'];
    if (raw is! List || raw.isEmpty) {
      return _fehler(HttpStatus.badRequest, 'vorgaenge fehlt: eine Liste mit mindestens einem Schreibvorgang.');
    }
    if (raw.length > collectiveOperationsMax) {
      return _fehler(
        HttpStatus.badRequest,
        'Zu viele Vorgänge: höchstens $collectiveOperationsMax in einer Sammelfreigabe, es sind ${raw.length}. '
        'moocp kürzt nichts; das Plugin teilt sie auf mehrere Sammelfreigaben auf.',
      );
    }
    _Antwort rejected(int status, int nr, String text) {
      a._protokollzeile(plugin, protokoll, 'Sammelfreigabe abgewiesen (Vorgang $nr)');
      return _fehler(status, 'Vorgang $nr: $text');
    }

    final checked = <_Geprueft>[];
    final operations = <ApprovalOperation>[];
    for (final (i, o) in raw.indexed) {
      final nr = i + 1;
      if (o is! Map) {
        return rejected(HttpStatus.badRequest, nr, 'Ein Vorgang ist ein Objekt mit methode, pfad, felder und zeile.');
      }
      final line = o['zeile'];
      if (line is! String || lacksVisibleCharacter(line)) {
        return rejected(HttpStatus.badRequest, nr, 'zeile fehlt: eine Zeile Text, die sagt, was dieser Vorgang tut.');
      }
      final length = line.runes.length;
      if (length > collectiveLineMax) {
        return rejected(
          HttpStatus.badRequest,
          nr,
          'zeile ist zu lang: höchstens $collectiveLineMax Zeichen, es sind $length. moocp kürzt nichts.',
        );
      }
      if (hasForbiddenCharacters(line)) {
        return rejected(
          HttpStatus.badRequest,
          nr,
          'zeile ist eine einzelne Zeile ohne Zeilenwechsel, Steuer-, Format- und Trennzeichen, ohne leer '
          'aussehende Zeichen und mit höchstens zwei Akzentzeichen hintereinander.',
        );
      }
      if (mimicsMoocpLabel(line)) {
        return rejected(
          HttpStatus.badRequest,
          nr,
          'zeile darf nicht „moocp:“ enthalten: Mit diesem Wort kennzeichnet moocp, was es selbst ermittelt hat.',
        );
      }
      final r = _zusatzPruefen(a, plugin, aufruf, o.cast<String, Object?>());
      if (r case final _Antwort error) return rejected(error.status, nr, error.json['fehler'] as String);
      final g = r as _Geprueft;
      final fieldCount = {...g.felder.map((f) => f.key)}.length;
      if (fieldCount > collectiveFieldsPerOperationMax) {
        return rejected(
          HttpStatus.badRequest,
          nr,
          'Zu viele verschiedene Feldnamen: höchstens $collectiveFieldsPerOperationMax in einem Vorgang einer '
          'Sammelfreigabe, es sind $fieldCount. moocp kürzt nichts.',
        );
      }
      final code = _codeFindings(g.felder);
      if (code.isNotEmpty) {
        return rejected(
          HttpStatus.forbidden,
          nr,
          'Abgelehnt, nichts gesendet: Code ohne Abschottung in den Formularfeldern.\n'
          '${codeMeldung(code)}\n'
          'Eine Sammelfreigabe kennt keine Codeausnahme (code_ausnahme wird nicht gelesen); ein Vorgang mit Code '
          'geht nur einzeln über $pfadZusatzFreigabe.',
        );
      }
      checked.add(g);
      operations.add((
        address: 'POST ${skriptAdresse(g.uri)}',
        fields: [...{...g.felder.map((f) => f.key)}],
        line: einzeilig(line, collectiveLineMax),
      ));
    }
    final fieldShapes = {for (final g in checked) ...g.felder.map((f) => fieldNameShape(f.key))};
    if (fieldShapes.length > collectiveFieldShapesMax) {
      a._protokollzeile(plugin, protokoll, 'Sammelfreigabe abgewiesen (zu viele Formen von Feldnamen)');
      return _fehler(
        HttpStatus.badRequest,
        'Zu viele verschiedene Formen von Feldnamen: höchstens $collectiveFieldShapesMax über alle Vorgänge, es '
        'sind ${fieldShapes.length}. Zwei Namen, die sich nur in Zahlen unterscheiden (feld12_wert und '
        'feld13_wert), haben dieselbe Form. moocp kürzt nichts; das Plugin teilt die Vorgänge auf mehrere '
        'Sammelfreigaben auf.',
      );
    }
    final istAdmin = checked.any((g) => istAdminPfad(g.uri.path) || g.zusatzadresse.istAdmin);
    // Adminbereich: immer fragen, auf jeder Stufe und auch im Testbetrieb nie
    // automatisch freigeben (E42), schon wenn nur ein Vorgang dort liegt.
    final ab = istAdmin ? Bestaetigungen.keine : requestedAb;
    final count = checked.length;
    final countText = count == 1 ? '1 Vorgang' : '$count Vorgänge';
    return _einzeln(a, plugin, aufruf, () async {
      final lauf = _testRunFor(aufruf, istAdmin, checked);
      Future<PluginFreigabeAusgang> fragen() => aufruf.kontext.pluginFreigabe(
        titel: titel,
        zusammenfassung: zusammenfassung,
        ab: ab,
        abbruch: aufruf.ende,
        aufrufer: plugin.aufrufer,
        punkte: collectiveApprovalFacts(checked),
        operations: operations,
        protokolltitel: istAdmin
            ? 'Schreiben im Adminbereich über Zusatzadressen eines Plugins ($countText)'
            : 'Schreiben über Zusatzadressen eines Plugins ($countText)',
        laufKurs: lauf?.kurs,
      );
      final ausgang = await (aufruf.uhr?.waehrendPause(fragen) ?? fragen());
      final (:erteilt, :automatisch, :ohneFrage, :wort, :ausgangText) = _approvalOutcome(
        ausgang,
        ab: ab,
        istAdmin: istAdmin,
        lauf: lauf,
        aufruf: aufruf,
      );
      a._protokollzeile(
        plugin,
        protokoll,
        'Sammelfreigabe zum Schreiben über Zusatzadressen ($countText) -- $wort',
      );
      if (!erteilt) return (status: HttpStatus.ok, json: <String, Object?>{'ausgang': ausgangText});
      final ids = <String>[];
      for (final (i, g) in checked.indexed) {
        final id = aufrufToken();
        aufruf.kennungen[id] = (
          pfad: (raw[i] as Map)['pfad'] as String,
          summe: felderSumme(g.felder),
          testlauf: automatisch ? lauf : null,
          ohneFrage: ohneFrage,
        );
        ids.add(id);
      }
      return (
        status: HttpStatus.ok,
        json: <String, Object?>{
          'ausgang': ausgangText,
          'kennungen': ids,
          if (ohneFrage) 'ohneFrage': true,
          if (automatisch) ...{'testbetrieb': true, 'hinweis': testfreigabeHinweis},
        },
      );
    });
  }

  /// `POST /v1/moodle/zusatz/schreiben` `{"kennung": …, "methode": "POST",
  /// "pfad": "/…?…", "felder": [{"name": …, "wert": …}, …]}`: Schritt 2. Die
  /// Kennung muss zu einer Freigabe dieses Aufrufs gehören, und Methode, Pfad
  /// und Felder müssen genau dem entsprechen, was freigegeben ist; jeder
  /// Versuch verbraucht die Kennung. Ohne gültige Kennung sendet die App
  /// nichts, auf keiner Stufe. Gesendet wird mit der Sitzung des Profils, den
  /// sesskey setzt die App ein; einer Umleitung folgt sie nach den Regeln in
  /// moodle_schreiben.dart. Antwort `{"geschrieben": true, "status": …,
  /// "inhaltstyp": …, "pfad": …, "text": …}`, nie Cookies oder Kopfzeilen,
  /// mit Inhalt nur in einem Lauf, zu dem die Seite passt; sonst nur
  /// `status`, `pfad` bis zum Skriptnamen und `hinweis` ([inhaltNurImLauf]);
  /// dazu `umleitungNichtGelesen`, wenn einer Umleitung nicht gefolgt wurde,
  /// oder nur `{"geschrieben": true, "hinweis": …}`, wenn die Antwort zu groß
  /// war. Ein Fehler, nach dem nichts geschrieben ist: 403, 409, 502, 503;
  /// 502 auch, wenn unklar ist, ob der Schreibvorgang ankam (die Meldung sagt
  /// es). Wiederholt wird nichts, auch nicht nach einer Neuanmeldung.
  static Future<_Antwort> _zusatzSchreiben(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final protokoll = aufruf!.kontext.protokoll;
    final k = daten['kennung'];
    // Verbraucht, bevor irgendetwas anderes geprüft wird: Auch ein Versuch,
    // der nicht passt, kostet die Freigabe.
    final freigabe = k is String ? aufruf.kennungen.remove(k) : null;
    if (freigabe == null) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Schreiben über eine Zusatzadresse ohne gültige Freigabe abgewiesen',
      );
      return _fehler(
        HttpStatus.forbidden,
        'Abgelehnt: Ohne gültige Kennung schreibt moocp nicht über eine Zusatzadresse. '
        'Erst $pfadZusatzFreigabe oder $pathCollectiveApproval; die Kennung daraus gilt einmal und nur in '
        '${aufruf.art.dativ}. Nichts gesendet.',
      );
    }
    final geprueft = _zusatzPruefen(a, plugin, aufruf, daten);
    if (geprueft case final _Antwort fehler) return fehler;
    final (:uri, :felder, zusatzadresse: _) = geprueft as _Geprueft;
    if (daten['pfad'] != freigabe.pfad || felderSumme(felder) != freigabe.summe) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Schreiben über eine Zusatzadresse abgewiesen: POST '
        '${plugin.hatWegZurKi ? skriptAdresse(uri) : sichererPfadImProtokoll(uri)} passt nicht zur Freigabe',
      );
      return _fehler(
        HttpStatus.forbidden,
        'Abgelehnt: Pfad, Parameter oder Formularfelder passen nicht zu dem, was die Lehrkraft freigegeben hat. '
        'Die Kennung ist verbraucht. Nichts gesendet.',
      );
    }
    final testlauf = freigabe.testlauf;
    if (testlauf != null && !identical(aufruf.laufend, testlauf)) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Schreiben über eine Zusatzadresse abgewiesen: Der Lauf der automatischen Freigabe '
        'des Testbetriebs ist zu Ende',
      );
      return _fehler(
        HttpStatus.forbidden,
        'Abgelehnt: Die automatische Freigabe des Testbetriebs galt nur in dem Lauf, in dem sie erteilt wurde, und '
        'der ist zu Ende. Die Kennung ist verbraucht. Nichts gesendet.',
      );
    }
    if (aufruf.vorbei) return _abgebrochen(aufruf);
    final moodle = aufruf.kontext.moodle;
    final String sesskey;
    try {
      sesskey = await moodle.sesskey();
    } on MoodleFehler catch (x) {
      return aufruf.vorbei ? _abgebrochen(aufruf) : _moodleFehler(x);
    }
    if (aufruf.vorbei) return _abgebrochen(aufruf);
    final schreiber = ZusatzAufrufer(
      moodle,
      plugin.aufrufer,
      plugin.zusatzadressen,
      umleitung: false,
      ohneLauf: !plugin.hatWegZurKi,
    );
    // Ab hier gilt der Schreibvorgang als gesendet, bis feststeht, dass er
    // Moodle nicht erreicht hat. Schreibt das Plugin aus einer Plugin-Sitzung
    // oder Aktion, während ein KI-Aufruf desselben Plugins im selben Profil
    // läuft, zählt dieser Schreibvorgang dort mit, damit die KI die
    // Kennzeichnung bekommt.
    final mitbetroffen = aufruf.art != KontextArt.aufruf
        ? [
            for (final x in a._aufrufe.values)
              if (!x.vorbei &&
                  x.art == KontextArt.aufruf &&
                  x.kurzname == plugin.kurzname &&
                  x.profil == aufruf.profil)
                x,
          ]
        : const <_Aufruf>[];
    final ohneFrage = freigabe.ohneFrage;
    aufruf.zusatzSchreibvorgaenge++;
    if (testlauf != null) aufruf.zusatzTestSchreibvorgaenge++;
    if (ohneFrage) aufruf.zusatzOhneFrageSchreibvorgaenge++;
    for (final x in mitbetroffen) {
      x.zusatzSchreibvorgaenge++;
      if (testlauf != null) x.zusatzTestSchreibvorgaenge++;
      if (ohneFrage) x.zusatzOhneFrageSchreibvorgaenge++;
    }
    const verbraucht = 'Die Freigabe ist verbraucht; ein neuer Versuch braucht eine neue.';
    _Antwort nichtGeschrieben(int status, String text) {
      aufruf.zusatzSchreibvorgaenge--;
      if (testlauf != null) aufruf.zusatzTestSchreibvorgaenge--;
      if (ohneFrage) aufruf.zusatzOhneFrageSchreibvorgaenge--;
      for (final x in mitbetroffen) {
        x.zusatzSchreibvorgaenge--;
        if (testlauf != null) x.zusatzTestSchreibvorgaenge--;
        if (ohneFrage) x.zusatzOhneFrageSchreibvorgaenge--;
      }
      return _fehler(status, text);
    }

    final Antwort r;
    try {
      r = await moodle.sendenAls(schreiber, uri, [...felder, MapEntry('sesskey', sesskey)], hoechstens: textHoechstens);
    } on AntwortZuGross catch (x) {
      return _geschrieben(aufruf, {
        'hinweis': 'Geschrieben ist schon: Der Schreibvorgang ist gesendet, Moodle hat geantwortet. ${x.meldung}',
      });
    } on SitzungAbgelaufen {
      return nichtGeschrieben(
        HttpStatus.serviceUnavailable,
        'Nicht geschrieben: Die Sitzung war abgelaufen, Moodle hat auf die Anmeldung umgeleitet. moocp hat neu '
        'angemeldet und wiederholt nichts. $verbraucht',
      );
    } on SchutzPruefung catch (x) {
      return nichtGeschrieben(HttpStatus.badGateway, '${x.meldung} $verbraucht');
    } on AnfrageGesperrt catch (x) {
      return nichtGeschrieben(HttpStatus.forbidden, x.meldung);
    } on NichtAngemeldet catch (x) {
      return nichtGeschrieben(HttpStatus.serviceUnavailable, x.meldung);
    } on MoodleNichtErreichbar catch (x) {
      return _fehler(
        HttpStatus.badGateway,
        '${x.meldung} Ob der Schreibvorgang Moodle erreicht hat, ist unklar. moocp wiederholt ihn nicht; das Plugin '
        'prüft selbst nach. $verbraucht',
      );
    } on MoodleFehler catch (x) {
      // Nach einer Umleitung auf die Anmeldung, wenn die Neuanmeldung
      // scheiterte: Moodle hat das Formular nicht angenommen.
      return nichtGeschrieben(HttpStatus.badGateway, 'Nicht geschrieben. ${x.meldung} $verbraucht');
    }
    var ende = r;
    String? nichtGelesen;
    // Auch eine Umleitung aus der Instanz hinaus ist nach dem POST kein
    // Fehler des Schreibvorgangs: Gesendet ist schon, das Plugin muss das
    // erfahren und darf nicht wiederholen (E36, E37). Gefolgt wird ihr nie.
    Uri? ziel;
    try {
      ziel = moodle.umleitungsziel(r);
    } on MoodleFehler catch (x) {
      nichtGelesen =
          'Geschrieben ist schon: Der Schreibvorgang ist gesendet, Moodle hat mit einer Umleitung geantwortet. '
          'Ihr Ziel liegt außerhalb dieser Moodle-Instanz; moocp folgt ihr nicht. ${x.meldung}';
    }
    if (ziel != null && !aufruf.vorbei) {
      try {
        ende = await moodle.lesenAls(
          ZusatzAufrufer(
            moodle,
            plugin.aufrufer,
            plugin.zusatzadressen,
            umleitung: true,
            lauf: aufruf.laufend,
            ohneLauf: !plugin.hatWegZurKi,
          ),
          ziel,
          hoechstens: textHoechstens,
        );
      } on AnfrageGesperrt catch (x) {
        nichtGelesen =
            'Geschrieben ist schon: Der Schreibvorgang ist gesendet, Moodle hat mit einer Umleitung geantwortet. '
            'Deren Ziel durfte moocp nicht lesen. ${x.meldung}';
      } on MoodleFehler catch (x) {
        nichtGelesen =
            'Geschrieben ist schon: Der Schreibvorgang ist gesendet, Moodle hat mit einer Umleitung geantwortet. '
            'Deren Ziel ließ sich nicht lesen. ${x.meldung}';
      }
    }
    // Den Inhalt bekommt das Plugin nur in einem Lauf (und nur, wenn die Seite
    // zu Kurs und Aktivität des Laufs passt) oder ohne Weg zur KI (E42).
    // Für ein Plugin mit Weg zur KI liefert moocp nach dem Schreiben keinen
    // Inhalt, wenn POST- oder Zielpfad im Adminbereich liegt.
    final lauf = aufruf.laufend;
    final u = moodleUri(ende);
    final adminInhaltGesperrt =
        plugin.hatWegZurKi && (istAdminPfad(uri.path) || (u != null && istAdminPfad(u.path)));
    final passt =
        !adminInhaltGesperrt &&
        (!plugin.hatWegZurKi ||
            (lauf != null &&
                (identical(ende, r)
                    ? laufBindungVerletzt(lauf, uri, felder: felder) == null
                    : u != null && laufBindungVerletzt(lauf, u) == null)));
    if (!passt) {
      return _geschrieben(aufruf, {
        'status': ende.status,
        'pfad': u == null ? '' : skriptPfad(u),
        'hinweis': inhaltNurImLauf,
        'umleitungNichtGelesen': ?nichtGelesen,
      });
    }
    // Was das Plugin von der Seite bekommt, wie beim Lesen über eine
    // Zusatzadresse: von einer ganzen Seite nur der Hauptbereich, nie der
    // sesskey (moodle_lesen.dart).
    final seite = _seiteFuerPlugin(a, plugin, aufruf, ende, zusatzadresse: true);
    if (seite.status != HttpStatus.ok) {
      return _geschrieben(aufruf, {
        'hinweis': 'Geschrieben ist schon: Der Schreibvorgang ist gesendet, Moodle hat geantwortet. '
            '${KeinHauptbereich.meldung}',
      });
    }
    return _geschrieben(aufruf, {...seite.json, 'umleitungNichtGelesen': ?nichtGelesen});
  }

  /// Die Antwort nach einem gesendeten Schreibvorgang. Ist der Kontext
  /// inzwischen zu Ende, sagt sie das und dass schon gesendet ist.
  static _Antwort _geschrieben(_Aufruf aufruf, Map<String, Object?> json) => aufruf.vorbei
      ? _fehler(
          HttpStatus.conflict,
          '${aufruf.art.zuEnde}. Der Schreibvorgang war da schon gesendet.',
        )
      : (status: HttpStatus.ok, json: {'geschrieben': true, ...json});

  /// `POST /v1/moodle/lauf/beginnen` `{"cmid": …}`: beginnt einen Lauf für
  /// die Aktivität `cmid` (lauf.dart). Die App ermittelt mit der Sitzung des
  /// Profils des Aufrufs selbst den Kurs der Aktivität und liest die Namen
  /// seiner Teilnehmenden in die Datenschutzprüfung dieses Plugins; ins Protokoll
  /// geht nur ihre Zahl, an das Plugin weder Namen noch Zahl. Antwort
  /// `{"kurs": …}`, die Nummer des Kurses. Der Lauf hängt am Aufruf-Token und
  /// braucht keine eigene Kennung; je Aufruf läuft höchstens einer (sonst
  /// 409). Gelingt etwas davon nicht sicher, beginnt kein Lauf (502 mit dem
  /// Grund), und lesende Zusatzadressen bleiben gesperrt.
  static Future<_Antwort> _laufBeginnen(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final protokoll = aufruf!.kontext.protokoll;
    final cmid = daten['cmid'];
    if (cmid is! int || cmid <= 0 || cmid > 9999999999) {
      return _fehler(
        HttpStatus.badRequest,
        'cmid fehlt: die Nummer der Aktivität als Zahl, etwa die Zahl hinter /mod/…/view.php?id=.',
      );
    }
    if (aufruf.laufend != null || aufruf.laufBeginnt) {
      return _fehler(
        HttpStatus.conflict,
        'In ${aufruf.art.dativ} läuft schon ein Lauf; ${aufruf.art.je} geht nur einer zugleich. Erst $pfadLaufBeenden.',
      );
    }
    final moodle = aufruf.kontext.moodle;
    if (!moodle.anmeldungBesteht || moodle.basis == null) return _nichtAngemeldet();
    aufruf.laufBeginnt = true;
    const ohne = 'Kein Lauf begonnen; lesende Zusatzadressen bleiben gesperrt.';
    try {
      final LaufBeginn? beginn;
      try {
        beginn = await Future.any<LaufBeginn?>([laufVorbereiten(moodle, cmid), aufruf.ende.then((_) => null)]);
      } on LaufFehler catch (x) {
        protokoll.eintrag(Art.info, '${plugin.aufrufer}: Kein Lauf begonnen (${x.grund})');
        return _fehler(HttpStatus.badGateway, '${x.grund} $ohne');
      } on AntwortZuGross {
        protokoll.eintrag(Art.info, '${plugin.aufrufer}: Kein Lauf begonnen (Teilnehmendenseite zu groß)');
        return _fehler(HttpStatus.badGateway, 'Die Teilnehmendenseite des Kurses ist zu groß. $ohne');
      } on AnfrageGesperrt {
        // Eine Umleitung auf eine andere Adresse: Die Sperre steht schon mit
        // ihrer Zeile im Protokoll; ihre Meldung ist für die KI geschrieben.
        if (aufruf.vorbei) return _abgebrochen(aufruf);
        protokoll.eintrag(Art.info, '${plugin.aufrufer}: Kein Lauf begonnen (Umleitung auf eine gesperrte Adresse)');
        return _fehler(
          HttpStatus.badGateway,
          'Moodle hat beim Beginn auf eine Adresse umgeleitet, die moocp dafür nicht liest. $ohne',
        );
      } on MoodleFehler catch (x) {
        if (aufruf.vorbei) return _abgebrochen(aufruf);
        final f = _moodleFehler(x);
        return _fehler(f.status, '${f.json['fehler']} $ohne');
      }
      if (beginn == null || aufruf.vorbei) return _abgebrochen(aufruf);
      // Die Namen kommen in die Sperre, bevor das Plugin irgendetwas über den
      // Lauf liest; sie bleiben dort, bis die App endet.
      a.pruefung.namenHinzufuegen(plugin.kurzname, beginn.namen, herkunft: Herkunft.teilnehmende(beginn.lauf.kurs));
      a._lehrkraftSperren(plugin.kurzname, aufruf);
      aufruf.lauf = beginn.lauf;
      aufruf.laufNamenStand = a._jetzt();
      final n = beginn.namen.length;
      a._protokollzeile(plugin, protokoll, 'Lauf begonnen, $n ${n == 1 ? 'Name' : 'Namen'} zum Sperren geladen');
      return (status: HttpStatus.ok, json: <String, Object?>{'kurs': beginn.lauf.kurs});
    } finally {
      aufruf.laufBeginnt = false;
    }
  }

  /// Lädt in einer Plugin-Sitzung die Teilnehmendennamen eines laufenden Laufs
  /// neu, wenn sie älter als [laufNamenAlter] sind. Liefert null, wenn alles
  /// frisch ist oder das Nachladen gelang; sonst die Fehlerantwort.
  static Future<_Antwort?> _laufNamenAuffrischen(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf aufruf,
    Lauf lauf,
  ) {
    if (aufruf.art != KontextArt.sitzung) return Future.value(null);
    final stand = aufruf.laufNamenStand;
    if (stand != null && a._jetzt().difference(stand) < laufNamenAlter) return Future.value(null);
    final laufend = aufruf.laufNamenAuffrischen;
    if (laufend != null) return laufend;
    final zukunft = () async {
      final moodle = aufruf.kontext.moodle;
      final protokoll = aufruf.kontext.protokoll;
      const ohne = 'Die Teilnehmendennamen des Laufs ließen sich nicht neu laden; Lesen über Zusatzadressen bleibt gesperrt.';
      final List<String>? namen;
      try {
        namen = await Future.any<List<String>?>([
          laufTeilnehmendeLaden(moodle, lauf.kurs),
          aufruf.ende.then((_) => null),
          lauf.ende.then((_) => null),
        ]);
      } on LaufFehler catch (x) {
        protokoll.eintrag(Art.info, '${plugin.aufrufer}: Teilnehmendennamen des Laufs nicht neu geladen (${x.grund})');
        return _fehler(HttpStatus.badGateway, '${x.grund} $ohne');
      } on AntwortZuGross {
        protokoll.eintrag(Art.info, '${plugin.aufrufer}: Teilnehmendennamen des Laufs nicht neu geladen (Teilnehmendenseite zu groß)');
        return _fehler(HttpStatus.badGateway, 'Die Teilnehmendenseite des Kurses ist zu groß. $ohne');
      } on AnfrageGesperrt {
        if (aufruf.vorbei) return _abgebrochen(aufruf);
        protokoll.eintrag(Art.info, '${plugin.aufrufer}: Teilnehmendennamen des Laufs nicht neu geladen (Umleitung auf eine gesperrte Adresse)');
        return _fehler(
          HttpStatus.badGateway,
          'Moodle hat beim Nachladen auf eine Adresse umgeleitet, die moocp dafür nicht liest. $ohne',
        );
      } on MoodleFehler catch (x) {
        if (aufruf.vorbei) return _abgebrochen(aufruf);
        final f = _moodleFehler(x);
        return _fehler(f.status, '${f.json['fehler']} $ohne');
      } finally {
        aufruf.laufNamenAuffrischen = null;
      }
      if (aufruf.vorbei) return _abgebrochen(aufruf);
      if (lauf.vorbei || namen == null) {
        return _fehler(HttpStatus.conflict, 'Abgebrochen: Der Lauf ist beendet; was danach kam, geht nicht hinaus.');
      }
      a.pruefung.namenHinzufuegen(plugin.kurzname, namen, herkunft: Herkunft.teilnehmende(lauf.kurs));
      a._lehrkraftSperren(plugin.kurzname, aufruf);
      aufruf.laufNamenStand = a._jetzt();
      final n = namen.length;
      a._protokollzeile(plugin, protokoll, 'Lauf: $n ${n == 1 ? 'Name' : 'Namen'} zum Sperren neu geladen');
      return null;
    }();
    aufruf.laufNamenAuffrischen = zukunft;
    return zukunft;
  }

  /// `POST /v1/moodle/lauf/beenden` `{}`: beendet den Lauf dieses Kontexts.
  /// Danach liest das Plugin keine Zusatzadresse mit der Art „lesen“ mehr;
  /// die Namen bleiben für die Datenschutzprüfung geladen. Ohne Lauf 409.
  static Future<_Antwort> _laufBeenden(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final lauf = aufruf!.laufend;
    if (lauf == null) return _fehler(HttpStatus.conflict, 'In ${aufruf.art.dativ} läuft kein Lauf.');
    lauf.beenden();
    a._protokollzeile(plugin, aufruf.kontext.protokoll, 'Lauf beendet');
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/moodle/zusatz/lesen` `{"pfad": "/…?…"}`: liest eine
  /// Zusatzadresse dieses Plugins mit der Art „lesen“, mit GET und der Sitzung
  /// des Profils des Aufrufs (moodle_schreiben.dart, [ZusatzLeser]). Bei einem
  /// Plugin mit Weg zur KI nur in einem Lauf, wobei Adresse und jedes
  /// Umleitungsziel zu Kurs und Aktivität des Laufs passen müssen (ohne Lauf
  /// 403); ein Plugin ohne Weg zur KI liest ohne Lauf (E42). Antwort wie bei
  /// /v1/moodle/lesen; von einer ganzen HTML-Seite nur der Hauptbereich, nie
  /// der sesskey. Größer als [textHoechstens] Bytes ist 413; heruntergeladen
  /// wird über /v1/moodle/zusatz/datei. Endet der Lauf oder der Kontext, geht
  /// nichts mehr hinaus (409).
  static Future<_Antwort> _zusatzLesen(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final adresse = _moodleAdresse(a, plugin, aufruf!, daten);
    if (adresse case final _Antwort fehler) return fehler;
    final uri = adresse as Uri;
    final protokoll = aufruf.kontext.protokoll;
    final lauf = aufruf.laufend;
    if (plugin.hatWegZurKi && lauf == null) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Lesen über eine Zusatzadresse außerhalb eines Laufs abgewiesen: GET ${skriptAdresse(uri)}',
      );
      return _fehler(
        HttpStatus.forbidden,
        'Abgelehnt: Über eine Zusatzadresse liest ein Plugin nur in einem Lauf ($pfadLaufBeginnen mit der Nummer '
        'der Aktivität). Erst dann kennt moocp den Kurs und hat die Namen seiner Teilnehmenden für die letzte '
        'Sperre geladen.',
      );
    }
    if (zusatzadresseFuer(plugin.zusatzadressen, uri, ZugriffsArt.lesen) == null) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Gesperrt: GET ${plugin.hatWegZurKi ? skriptAdresse(uri) : sichererPfadImProtokoll(uri)} '
        '(keine Zusatzadresse „lesen“ dieses Plugins)',
      );
      return _fehler(
        HttpStatus.forbidden,
        'Abgelehnt: ${uri.path} ist keine Zusatzadresse dieses Plugins mit der Art „lesen“. Seiten, die die '
        'Positivliste von moocp erlaubt, liest ein Plugin über $pfadMoodleLesen.',
      );
    }
    final wirksamerLauf = plugin.hatWegZurKi ? lauf : null;
    if (wirksamerLauf != null) {
      final frischFehler = await _laufNamenAuffrischen(a, plugin, aufruf, wirksamerLauf);
      if (frischFehler != null) return frischFehler;
    }
    final moodle = aufruf.kontext.moodle;
    try {
      final r = await Future.any<Antwort?>([
        moodle.lesenAls(
          ZusatzLeser(moodle, plugin.aufrufer, plugin.zusatzadressen, wirksamerLauf, !plugin.hatWegZurKi),
          uri,
          hoechstens: textHoechstens,
        ),
        aufruf.ende.then((_) => null),
        if (wirksamerLauf != null) wirksamerLauf.ende.then((_) => null),
      ]);
      if (aufruf.vorbei) return _abgebrochen(aufruf);
      if ((wirksamerLauf?.vorbei ?? false) || r == null) {
        return _fehler(HttpStatus.conflict, 'Abgebrochen: Der Lauf ist beendet; was danach kam, geht nicht hinaus.');
      }
      return _seiteFuerPlugin(a, plugin, aufruf, r, zusatzadresse: true);
    } on AntwortZuGross catch (x) {
      if (aufruf.vorbei) return _abgebrochen(aufruf);
      return _fehler(
        HttpStatus.requestEntityTooLarge,
        '${x.meldung} Größere Inhalte einer Zusatzadresse lädt ein Plugin '
        '${wirksamerLauf != null ? 'im Lauf ' : ''}über $pfadZusatzDatei.',
      );
    } on MoodleFehler catch (x) {
      return aufruf.vorbei ? _abgebrochen(aufruf) : _moodleFehler(x);
    }
  }

  /// `POST /v1/moodle/zusatz/datei` `{"pfad": "/…?…"}`: lädt eine Datei über
  /// eine Zusatzadresse dieses Plugins mit der Art „lesen“ herunter -- bei
  /// einem Plugin mit Weg zur KI nur in einem Lauf, bei einem Plugin ohne Weg
  /// zur KI auch ohne Lauf (E42) --, mit denselben Prüfungen wie
  /// /v1/moodle/zusatz/lesen, in den Ordner für Downloads (downloads.dart),
  /// nie in den Arbeitsordner: in den Unterordner dieses Plugins und des
  /// Profils des Aufrufs, unter einem Namen, den die App vergibt. Grenzen wie
  /// beim Download der eingebauten Werkzeuge (höchstens 200 MB, keine Seite
  /// statt einer Datei), nur darf die Größe ungenannt sein, und Umleitungen
  /// folgt er, jedes Ziel geprüft wie die Adresse selbst; ein Ziel, das nicht
  /// passt, ist ein Fehler, ohne dass etwas abgelegt wird. Antwort `{"datei":
  /// …, "bytes": …}`: Den Pfad bekommt nur das Plugin; er steht in keinem
  /// Protokoll, und die Datenschutzprüfung hält jeden Text an, der ihn nennt.
  /// Endet der Lauf -- bzw. ohne Lauf die Sitzung, Aktion oder App --, löscht
  /// die App die Datei; endet der Lauf oder Kontext während des Ladens, bricht
  /// es ab (409), und keine Datei bleibt.
  static Future<_Antwort> _zusatzDatei(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final adresse = _moodleAdresse(a, plugin, aufruf!, daten);
    if (adresse case final _Antwort fehler) return fehler;
    final uri = adresse as Uri;
    final protokoll = aufruf.kontext.protokoll;
    final lauf = aufruf.laufend;
    if (plugin.hatWegZurKi && lauf == null) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Herunterladen über eine Zusatzadresse außerhalb eines Laufs abgewiesen: '
        'GET ${skriptAdresse(uri)}',
      );
      return _fehler(
        HttpStatus.forbidden,
        'Abgelehnt: Über eine Zusatzadresse lädt ein Plugin nur in einem Lauf herunter ($pfadLaufBeginnen mit der '
        'Nummer der Aktivität). Erst dann kennt moocp den Kurs und hat die Namen seiner Teilnehmenden für die '
        'Datenschutzprüfung geladen.',
      );
    }
    if (zusatzadresseFuer(plugin.zusatzadressen, uri, ZugriffsArt.lesen) == null) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Gesperrt: GET ${plugin.hatWegZurKi ? skriptAdresse(uri) : sichererPfadImProtokoll(uri)} '
        '(keine Zusatzadresse „lesen“ dieses Plugins)',
      );
      return _fehler(
        HttpStatus.forbidden,
        'Abgelehnt: ${skriptPfad(uri)} ist keine Zusatzadresse dieses Plugins mit der Art „lesen“. Dateien, die die '
        'Positivliste von moocp erlaubt, lädt ein Plugin über $pfadMoodleDatei.',
      );
    }
    final downloads = a._downloads;
    if (downloads == null) {
      return _fehler(HttpStatus.serviceUnavailable, 'moocp hat hier keinen Ordner für Downloads von Plugins.');
    }
    final wirksamerLauf = plugin.hatWegZurKi ? lauf : null;
    if (wirksamerLauf != null) {
      final frischFehler = await _laufNamenAuffrischen(a, plugin, aufruf, wirksamerLauf);
      if (frischFehler != null) return frischFehler;
    }
    final File ziel;
    try {
      ziel = downloads.neueDatei(plugin.kurzname, aufruf.profil, uri);
    } on FileSystemException catch (x) {
      // Ohne Pfad: Auch die Meldung an das Plugin kann weitergehen.
      return _fehler(
        HttpStatus.internalServerError,
        'Der Ordner für Downloads ließ sich nicht anlegen (${x.runtimeType}).',
      );
    } on PrivaterOrdnerFehler {
      // Nicht mehr privat (Linux): nichts schreiben. Die Meldung nennt keinen
      // Pfad, die Antwort an das Plugin auch nicht.
      return _fehler(HttpStatus.internalServerError, 'Der Ordner für Downloads ist nicht privat; moocp schreibt dort nichts.');
    }
    // Gemerkt, bevor geladen wird: Endet Lauf bzw. Kontext (Sitzung/Aktion),
    // ist auch ein halber Teil weg.
    if (wirksamerLauf != null) {
      wirksamerLauf.dateiMerken(ziel);
    } else {
      aufruf.dateiMerken(ziel);
    }
    final moodle = aufruf.kontext.moodle;
    final laden = moodle.herunterladenAls(
      ZusatzLeser(moodle, plugin.aufrufer, plugin.zusatzadressen, wirksamerLauf, !plugin.hatWegZurKi),
      uri,
      ziel,
      abbruch: wirksamerLauf != null ? Future.any([aufruf.ende, wirksamerLauf.ende]) : aufruf.ende,
      groesseNoetig: false,
      // Skripte, die eine Datei erzeugen, leiten oft erst auf sie um. Jedes
      // Ziel prüft ZusatzLeser wie die Adresse selbst: Zusatzadresse „lesen“
      // dieses Plugins oder lesender Teil der Positivliste, hinter den
      // gesperrten Bereichen und (bei Lauf) passend zum Lauf.
      umleitungenFolgen: true,
    );
    // Wurde die Datei im selben Augenblick fertig, in dem Lauf oder Kontext
    // endeten, bleibt sie nicht liegen.
    unawaited(
      laden.then(
        (_) async {
          if ((wirksamerLauf?.vorbei ?? false) || aufruf.vorbei) {
            await ziel.delete().then((_) {}, onError: (Object _) {});
          }
        },
        onError: (Object _) {},
      ),
    );
    try {
      final bytes = await Future.any<int?>([
        laden,
        aufruf.ende.then((_) => null),
        if (wirksamerLauf != null) wirksamerLauf.ende.then((_) => null),
      ]);
      if (aufruf.vorbei) return _abgebrochen(aufruf);
      if ((wirksamerLauf?.vorbei ?? false) || bytes == null) {
        return _fehler(HttpStatus.conflict, 'Abgebrochen: Der Lauf ist beendet; die Datei ist gelöscht.');
      }
      return (status: HttpStatus.ok, json: {'datei': ziel.path, 'bytes': bytes});
    } on DownloadZuGross {
      if (aufruf.vorbei) return _abgebrochen(aufruf);
      return _fehler(
        HttpStatus.requestEntityTooLarge,
        'Die Datei ist größer als ${archivGrenzeStandard ~/ (1024 * 1024)} MB; nicht heruntergeladen.',
      );
    } on MoodleFehler catch (x) {
      if (aufruf.vorbei) return _abgebrochen(aufruf);
      if (wirksamerLauf?.vorbei ?? false) {
        return _fehler(HttpStatus.conflict, 'Abgebrochen: Der Lauf ist beendet; keine Datei geladen.');
      }
      return _moodleFehler(x);
    }
  }

  /// Der Dateiname für einen Download: der genannte, wenn er gültig ist,
  /// sonst null; ohne Angabe der letzte Teil des Pfads, mit „_“ statt
  /// Zeichen, die in keinen Dateinamen gehören.
  static String? _dateiname(Object? genannt, Uri uri) {
    final verboten = RegExp(r'[\x00-\x1f\x7f\\/:*?"<>|]');
    bool gueltig(String n) => n.isNotEmpty && n.length <= 120 && !n.startsWith('.') && !verboten.hasMatch(n);
    if (genannt != null) return genannt is String && gueltig(genannt) ? genannt : null;
    final letzter = uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
    var n = letzter.replaceAll(verboten, '_');
    while (n.startsWith('.')) {
      n = n.substring(1);
    }
    if (n.length > 120) n = n.substring(n.length - 120);
    return n.isEmpty ? 'datei' : n;
  }

  /// Höchstens ein Dialog oder eine Freigabe je Aufruf zugleich: Wer einen
  /// zweiten will, solange der erste offen ist, bekommt 409. Ein Plugin mit
  /// mehreren Fragen stellt sie nacheinander; die Lehrkraft sieht nie zwei
  /// Fenster eines Aufrufs übereinander.
  static Future<_Antwort> _einzeln(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf aufruf,
    Future<_Antwort> Function() f,
  ) async {
    if (aufruf.dialogOffen) {
      a._protokollzeile(plugin, aufruf.kontext.protokoll, 'zweiter Dialog ${aufruf.art.imSelben} abgewiesen');
      return _fehler(
        HttpStatus.conflict,
        'Es ist schon ein Dialog oder eine Freigabe ${aufruf.art.genitiv} offen; ${aufruf.art.je} geht nur einer zugleich. '
        'Erst die Antwort abwarten.',
      );
    }
    aufruf.dialogOffen = true;
    try {
      return await f();
    } finally {
      aufruf.dialogOffen = false;
    }
  }

  /// `POST /v1/dialog/<art>`: zeigt einen Dialog der Art [art] (dialoge.dart,
  /// Felder je Art) und wartet auf die Antwort: `{"abgebrochen": false, …}`
  /// mit den Feldern der Art, oder `{"abgebrochen": true}`, wenn die
  /// Lehrkraft abbricht, die Frist abläuft oder der Aufruf endet -- ein
  /// Ausgang, kein Fehler. Ins Protokoll gehen nur Plugin, Art und Ausgang.
  ///
  /// Testbetrieb (E35): Nennt der Kontext eine Datei mit vorbereiteten
  /// Antworten (AufrufKontext.testDialogantworten) und passt darin eine
  /// geprüfte Antwort (testantworten.dart), erscheint kein Dialog; die
  /// Antwort trägt `"testbetrieb": true`, das Protokoll sagt es, und die KI
  /// erfährt es (laufende_plugins.dart). Sonst erscheint er wie immer.
  static Future<_Antwort> _dialogZeigen(
    PluginDialogArt art,
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final dialoge = a._dialoge;
    if (dialoge == null) return _fehler(HttpStatus.serviceUnavailable, 'moocp kann hier keine Dialoge zeigen.');
    final PluginDialog dialog;
    try {
      dialog = PluginDialog.ausJson(art, plugin.aufrufer, daten);
    } on FormatException catch (x) {
      return _fehler(HttpStatus.badRequest, x.message);
    }
    return _einzeln(a, plugin, aufruf!, () async {
      final protokoll = aufruf.kontext.protokoll;
      final datei = aufruf.kontext.testDialogantworten;
      switch (datei == null ? null : testantwortSuchen(datei, plugin.kurzname, dialog)) {
        case TestantwortGegeben(:final antwort):
          aufruf.testDialogantworten++;
          a._protokollzeile(
            plugin,
            protokoll,
            'Dialog „${art.name}“ im Testbetrieb aus einer vorbereiteten Antwort '
            '${antwort == null ? 'abgebrochen' : 'beantwortet'}, ohne Lehrkraft',
          );
          return (status: HttpStatus.ok, json: {'abgebrochen': antwort == null, ...?antwort, 'testbetrieb': true});
        case TestantwortUngueltig(:final grund):
          a._protokollzeile(plugin, protokoll, 'Testbetrieb: $grund; der Dialog „${art.name}“ erscheint');
        case null:
      }
      a._protokollzeile(plugin, protokoll, 'Dialog „${art.name}“ geöffnet');
      Future<Map<String, Object?>?> zeigen() => dialoge.zeigen(dialog, ende: aufruf.ende);
      final antwort = await (aufruf.uhr?.waehrendPause(zeigen) ?? zeigen());
      a._protokollzeile(plugin, protokoll, 'Dialog „${art.name}“ ${antwort == null ? 'abgebrochen' : 'beantwortet'}');
      return (status: HttpStatus.ok, json: {'abgebrochen': antwort == null, ...?antwort});
    });
  }

  static const _abFehler =
      'ab ist ungültig: erlaubt sind „mittel“ (Vorgabe), „alle“ oder „keine“ (auf jeder Stufe fragen).';

  static const _abZusatzFehler =
      'ab ist ungültig: erlaubt sind „mittel“ (Vorgabe) oder „keine“ (auf jeder Stufe fragen). '
      'Schreiben über eine Zusatzadresse fragt immer mindestens ab „mittel“.';

  /// Liest `ab` aus einer Freigabeanfrage: „mittel“ (Vorgabe, wenn nicht
  /// angegeben), „alle“ oder „keine“; bei einem ungültigen Wert null.
  static Bestaetigungen? _abAus(Map<String, Object?> daten) {
    final roh = daten['ab'];
    if (roh == null) return Bestaetigungen.mittel;
    if (roh is! String) return null;
    return Bestaetigungen.values.where((b) => b.text == roh).firstOrNull;
  }

  /// `POST /v1/freigabe` `{"titel": …, "zusammenfassung": …, "ab": …}`: bittet
  /// um eine Freigabe im Profil des Aufrufs, durch die eine Stelle für
  /// Freigaben (AufrufKontext.pluginFreigabe), mit dem Plugin als Aufrufer.
  /// `ab` ist die Stufe, ab der gefragt wird: „mittel“ (Vorgabe, wenn nicht
  /// angegeben), „alle“ oder „keine“ (auf jeder Stufe). Antwort `{"ausgang":
  /// "freigegeben" | "abgelehnt" | "abgebrochen", "ohneFrage": …}`;
  /// `ohneFrage` ist true, wenn die Stufe der Lehrkraft die Frage ausgelassen
  /// hat und deshalb freigegeben ist.
  static Future<_Antwort> _freigabeAnfragen(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final t = daten['titel'];
    final z = daten['zusammenfassung'];
    final titel = t is String ? einzeilig(t, dialogTitelHoechstens) : '';
    final zusammenfassung = z is String ? mehrzeilig(z, dialogTextHoechstens) : '';
    if (titel.isEmpty) return _fehler(HttpStatus.badRequest, 'titel fehlt: eine Zeile Text als Überschrift.');
    if (zusammenfassung.isEmpty) {
      return _fehler(HttpStatus.badRequest, 'zusammenfassung fehlt: was freigegeben werden soll, als Text.');
    }
    final ab = _abAus(daten);
    if (ab == null) return _fehler(HttpStatus.badRequest, _abFehler);
    return _einzeln(a, plugin, aufruf!, () async {
      Future<PluginFreigabeAusgang> fragen() => aufruf.kontext.pluginFreigabe(
        titel: titel,
        zusammenfassung: zusammenfassung,
        ab: ab,
        abbruch: aufruf.ende,
        aufrufer: plugin.aufrufer,
      );
      final ausgang = await (aufruf.uhr?.waehrendPause(fragen) ?? fragen());
      final ohneFrage = ausgang == PluginFreigabeAusgang.ohneFrage && ab != Bestaetigungen.keine;
      final (wort, ausgangText) = switch (ausgang) {
        PluginFreigabeAusgang.freigegeben => ('erteilt', 'freigegeben'),
        PluginFreigabeAusgang.ohneFrage when ohneFrage => ('ohne Frage erteilt', 'freigegeben'),
        PluginFreigabeAusgang.abgelehnt => ('abgelehnt', 'abgelehnt'),
        // Ohne laufKurs gibt der Testbetrieb eine Freigabe eines Plugins nie
        // frei (AufrufKontext.pluginFreigabe); käme es doch, gälte es nicht.
        // Mit „ab: keine“ lässt keine Stufe die Frage aus.
        PluginFreigabeAusgang.ohneFrage ||
        PluginFreigabeAusgang.automatisch ||
        PluginFreigabeAusgang.abgebrochen => ('abgebrochen', 'abgebrochen'),
      };
      a._protokollzeile(plugin, aufruf.kontext.protokoll, 'Freigabe ab Stufe „${ab.text}“ -- $wort');
      return (
        status: HttpStatus.ok,
        json: {'ausgang': ausgangText, 'ohneFrage': ohneFrage},
      );
    });
  }

  /// `POST /v1/zustand` mit `zustand` (`in_ordnung`, `hinweis` oder `problem`),
  /// `text` und optional `bis` (ISO-8601): Zustand des Plugins für die
  /// Lehrkraft (zustand.dart, E42). Geht auch ohne Kontext (nur Schlüssel). Der
  /// Text erreicht weder die KI noch das Protokoll und braucht deshalb keine
  /// Datenschutzprüfung.
  static Future<_Antwort> _zustandMelden(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final (:meldung, :fehler) = PluginZustandsmeldung.parsen(daten);
    if (fehler != null) return _fehler(HttpStatus.badRequest, fehler);
    a.zustaende.melden(plugin.kurzname, meldung!);
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/protokoll` `{"text": …}`: eine Zeile ins Protokoll der App,
  /// mit dem Namen des Plugins davor, einzeilig und gekürzt. Mit Token ins
  /// Protokoll des Profils des Aufrufs, ohne ins Protokoll der App.
  static Future<_Antwort> _protokollSchreiben(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final ziel = aufruf?.kontext.protokoll ?? a._protokoll;
    if (!plugin.hatWegZurKi) {
      ziel.eintrag(Art.gesperrt, '${plugin.aufrufer}: Anfrage an $pfadProtokoll abgewiesen (kein Weg zur KI)');
      return _fehler(
        HttpStatus.forbidden,
        'Abgelehnt: Ein Plugin ohne Weg zur KI schreibt keinen eigenen Text ins Protokoll von moocp. '
        'Anfragen an Moodle protokolliert moocp selbst.',
      );
    }
    final text = daten['text'];
    final roh = text is String ? text : '';
    final bereinigt = a._ablage?.geheimnisseEntfernen(plugin.kurzname, roh) ?? roh;
    final zeile = einzeilig(bereinigt, protokollzeileHoechstens);
    if (zeile.isEmpty) return _fehler(HttpStatus.badRequest, 'text fehlt: eine Zeile Text für das Protokoll.');
    // Geprüft wird die Zeile, wie sie kam, nicht nur, was nach dem Kürzen
    // bliebe. Mit Treffer erscheint nur ein Platzhalter, der nichts verrät
    // (weder Länge noch Anfang), ohne Rückfrage; für das Plugin ist die Zeile
    // geschrieben.
    if (aufruf != null) a._lehrkraftSperren(plugin.kurzname, aufruf);
    final t = a.pruefung.trifft(plugin.kurzname, [bereinigt]);
    if (t.name || t.pfad) {
      a._protokollzeile(plugin, ziel, t.name ? protokollPlatzhalterName : protokollPlatzhalterPfad);
      return (status: HttpStatus.ok, json: <String, Object?>{});
    }
    a._protokollzeile(plugin, ziel, zeile);
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/arbeitsordner` `{}`: der Pfad des Unterordners dieses Plugins
  /// im Arbeitsordner des Profils des Aufrufs (`plugin-<Kurzname>`; die App
  /// legt dort sonst nichts mit diesem Anfang ab). Die App legt ihn an, das
  /// Plugin schreibt selbst hinein; er wird mit dem Arbeitsordner geleert
  /// (E5).
  static Future<_Antwort> _arbeitsordnerGeben(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    if (!plugin.hatWegZurKi) {
      aufruf!.kontext.protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Anfrage an $pfadArbeitsordner abgewiesen (kein Weg zur KI)',
      );
      return _fehler(
        HttpStatus.forbidden,
        'Abgelehnt: Ein Plugin ohne Weg zur KI bekommt keinen Unterordner im Arbeitsordner.',
      );
    }
    if (!aufruf!.arbeitsordnerErlaubt) {
      return _fehler(
        HttpStatus.forbidden,
        'Abgelehnt: In der Aktion „fenster“ steht kein Unterordner im Arbeitsordner zur Verfügung.',
      );
    }
    final pfad = p.normalize(p.absolute(aufruf.kontext.arbeitsordner, 'plugin-${plugin.kurzname}'));
    try {
      await Directory(pfad).create(recursive: true);
    } on FileSystemException catch (x) {
      return _fehler(HttpStatus.internalServerError, 'Der Ordner $pfad ließ sich nicht anlegen (${x.runtimeType}).');
    }
    return (status: HttpStatus.ok, json: {'pfad': pfad});
  }

  /// `POST /v1/werkzeug` `{"name": …, "argumente": {…}}`: ein eingebautes
  /// Werkzeug im Profil des Aufrufs, zu denselben Regeln wie für ein
  /// KI-Werkzeug (AufrufKontext.eingebautAufrufen), mit dem Plugin als
  /// Aufrufer. Endet der äußere Aufruf oder bricht der Client ab, endet auch
  /// dieser: Offene Freigaben verfallen, und die Antwort ist 409.
  static Future<_Antwort> _werkzeugAufrufen(
    AppAdresse a,
    _Plugin plugin,
    _Aufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final name = daten['name'];
    final args = daten['argumente'] ?? <String, Object?>{};
    if (name is! String || name.isEmpty) {
      return _fehler(HttpStatus.badRequest, 'name fehlt: der Name eines eingebauten Werkzeugs.');
    }
    if (args is! Map<String, Object?>) {
      return _fehler(HttpStatus.badRequest, 'argumente muss ein JSON-Objekt sein.');
    }
    // Name und Argumente stehen im Protokoll der Hülle: nur, was die
    // Datenschutzsperre durchlässt.
    if (a._gesperrt(plugin, aufruf, [name, ...texteIn(args)], 'Aufruf eines Werkzeugs von moocp', aufruf!.kontext.protokoll)) {
      return _sperrAntwort('Der Aufruf');
    }
    final abgebrochen = _abgebrochen(aufruf);
    Future<EingebautErgebnis> ausfuehren() => aufruf.kontext.eingebautAufrufen(
      name,
      args,
      abbruch: aufruf.ende,
      aufrufer: plugin.aufrufer,
      ohneWegZurKi: !plugin.hatWegZurKi,
    );
    final uhr = aufruf.uhr;
    try {
      final antwort = await Future.any<_Antwort>([
        (uhr == null
                ? ausfuehren()
                : Freigaben.mitWartezeit(ausfuehren, anhalten: uhr.anhalten, fortsetzen: uhr.fortsetzen))
            .then((e) => (status: HttpStatus.ok, json: {'text': e.text, 'fehlgeschlagen': e.fehlgeschlagen})),
        aufruf.ende.then((_) => abgebrochen),
      ]);
      // Wie bei einem Client, der abbricht: Nach dem Ende geht kein Ergebnis
      // mehr hinaus, auch wenn das Werkzeug im selben Augenblick fertig wurde.
      return aufruf.vorbei ? abgebrochen : antwort;
    } on MoodleFehler catch (x) {
      return aufruf.vorbei ? abgebrochen : _fehler(HttpStatus.badRequest, x.meldung);
    }
  }
}

class _Funktion {
  const _Funktion({required this.mitAufruf, required this.ausfuehren});

  /// Ob die Funktion das Token eines laufenden Aufrufs verlangt.
  final bool mitAufruf;
  final Future<_Antwort> Function(AppAdresse a, _Plugin plugin, _Aufruf? aufruf, Map<String, Object?> daten)
  ausfuehren;
}

/// Vergleicht zwei Schlüssel in einer Zeit, die nur von der Länge von [a]
/// abhängt, nicht davon, wo sie sich unterscheiden.
bool _gleich(List<int> a, List<int> b) {
  if (a.isEmpty || b.isEmpty) return false;
  var d = a.length ^ b.length;
  for (var i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i < b.length ? i : 0];
  }
  return d == 0;
}
