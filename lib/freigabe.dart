// Freigaben: Die App fragt die Lehrkraft, bevor sie in Moodle schreibt.
//
// Ein Werkzeug stellt eine Anfrage und wartet. Die Oberfläche zeigt sie als
// Dialog mit der Änderungsübersicht; die Lehrkraft entscheidet per Klick.
// Ohne Antwort innerhalb der Frist gilt die Anfrage als abgelehnt -- im
// Zweifel wird nichts geschrieben.
//
// WIE VIELE Anfragen kommen, stellt die Lehrkraft in der Titelzeile ein
// ([Bestaetigungen]). Entschieden wird das an einer Stelle: in [anfragen].
// Jede Anfrage nennt mit [FreigabeAnfrage.ab], ab welcher Stufe sie kommt;
// liegt die eingestellte Stufe darunter, gilt die Anfrage als erteilt, und
// das Protokoll hält fest, dass ohne Freigabe geschrieben wurde. So kann kein
// Aufrufer die Einstellung übersehen, und eine neue Freigabe ist von selbst
// dabei.
//
// Wartet der Client nicht mehr auf das Werkzeug (MCP: notifications/
// cancelled, etwa nach dem Zeitlimit des Clients), verfällt die Anfrage wie
// nach der Frist: Der Dialog schließt sich, nichts wird geschrieben. Sonst
// schriebe eine späte Freigabe, während die KI den Vorgang für gescheitert
// hält. Den Abbruch erfährt [Freigaben.anfragen] aus der Zone des
// Werkzeugaufrufs ([Freigaben.mitAbbruch]) -- auch das an einer Stelle, kein
// Werkzeug muss ihn durchreichen.

import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'moodle/zeilenvergleich.dart';
import 'plugin/feldform.dart';
import 'codewarnung.dart' show Codewarnung;
import 'datenschutzwarnung.dart' show Datenschutzwarnung;
import 'protokoll.dart';
import 'testschalter.dart';

/// Wie viele Bestätigungen die Lehrkraft vor Änderungen in Moodle will.
/// Die Reihenfolge ist die Mechanik: Gefragt wird, wenn die eingestellte
/// Stufe mindestens so hoch ist wie die der Anfrage ([FreigabeAnfrage.ab]).
enum Bestaetigungen {
  /// Schreibfreigaben entfallen; fachliche Karten-Zuordnungen und das Ersetzen
  /// eines Kurses (Wiederherstellung, die alle Inhalte löscht) fragen weiter. Die
  /// Freigabe je Bildschirmfoto bleibt davon unberührt: Sie entscheidet
  /// nicht über eine Änderung, sondern darüber, welches Bild aus dem Kurs an
  /// Claude geht (E18).
  keine('keine'),

  /// Alles, was Bestehendes anfasst oder sofort für Lernende sichtbar wird:
  /// Ändern, Verschieben, Sichtbarkeit, Löschen, sichtbar Anlegen. Was die
  /// App selbst gerade verborgen angelegt hat, ist kein Bestehendes; es zu
  /// füllen fragt erst bei [alle] (fuellenAb in moodle/kurs.dart).
  mittel('mittel'),

  /// Dazu jeder Vorgang, der in Moodle etwas erzeugt -- auch verborgen
  /// Angelegtes und sein Füllen, Kopien, importierte Fragen.
  alle('alle');

  const Bestaetigungen(this.text);

  /// Der Name in der Oberfläche und in den Einstellungen.
  final String text;

  static const Bestaetigungen vorgabe = mittel;

  /// Unbekanntes (alte oder beschädigte Einstellungen) wird zur Vorgabe --
  /// nie zu „keine": Eine Datei, die niemand lesen kann, schaltet keine
  /// Rückfragen ab.
  static Bestaetigungen ausText(String? t) =>
      values.where((x) => x.text == t).firstOrNull ?? vorgabe;
}

/// Ein Verweis in einer Freigabe: Die Lehrkraft öffnet das Ziel im Browser, um
/// vor ihrer Entscheidung nachzusehen (Moodle-Aktivität, die gelöscht wird).
class FreigabeLink {
  const FreigabeLink(this.text, this.adresse, {this.warnung});

  final String text;
  final Uri adresse;

  /// Warum die Zeile Aufmerksamkeit verlangt; null, wenn nicht.
  final String? warnung;
}

/// Eine Gruppe von Verweisen unter einer Überschrift. Eine Gruppe mit
/// [warnung] zeigt der Dialog hervorgehoben (Warnzeichen, Farbe).
class FreigabeLinkGruppe {
  const FreigabeLinkGruppe(this.titel, this.links, {this.warnung = false});

  final String titel;
  final List<FreigabeLink> links;
  final bool warnung;
}

/// One write operation of a collective approval: [address] and [fields] (the
/// distinct form field names of exactly this operation, in the order sent) as
/// moocp worked them out, [line] as the plugin wrote it.
typedef ApprovalOperation = ({String address, List<String> fields, String line});

/// What moocp itself works out over the operations of a collective approval,
/// so the teacher sees at the top how uniform the list is and which rows
/// differ. An operation "differs" when its combination of address (script with
/// parameter names) and field set is not the most frequent one; on a tie the
/// combination that appears first counts as the most frequent. The field set
/// is compared by the shapes of the names ([fieldNameShape]: running numbers
/// do not count) as a sorted list, not a set: an operation with one more
/// field of an already known shape is another field set.
class CollectiveSummary {
  CollectiveSummary(List<ApprovalOperation> operations) {
    final sets = [for (final o in operations) ([for (final f in o.fields) fieldNameShape(f)]..sort()).join('\u0000')];
    final order = <String>[];
    final counts = <String, int>{};
    final keys = <String>[];
    final addresses = <String>{};
    for (final (i, o) in operations.indexed) {
      addresses.add(o.address);
      final key = '${o.address}\u0001${sets[i]}';
      keys.add(key);
      if (!counts.containsKey(key)) order.add(key);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    var top = order.isEmpty ? '' : order.first;
    for (final k in order) {
      if (counts[k]! > counts[top]!) top = k;
    }
    final topIndex = keys.indexOf(top);
    final topOp = topIndex < 0 ? null : operations[topIndex];
    final topSet = topIndex < 0 ? '' : sets[topIndex];
    numbered = fieldNamesHaveNumbers([for (final o in operations) ...o.fields]);
    count = operations.length;
    addressCount = addresses.length;
    fieldSetCount = sets.toSet().length;
    deviations = [
      for (final (i, o) in operations.indexed)
        if (keys[i] == top)
          null
        else if (o.address != topOp!.address && sets[i] != topSet)
          'Adresse und Felder'
        else if (o.address != topOp.address)
          'Adresse'
        else
          'Felder',
    ];
  }

  late final int count;
  late final int addressCount;
  late final int fieldSetCount;

  /// Whether a field name carries a number, so the line says that numbers are
  /// not counted in the comparison.
  late final bool numbered;

  /// Per operation: null if it has the most frequent combination, otherwise
  /// what differs ("Adresse", "Felder" or "Adresse und Felder").
  late final List<String?> deviations;

  int get deviatingCount => deviations.where((d) => d != null).length;

  /// The line at the top of the dialog.
  String get line {
    final n = count == 1 ? '1 Vorgang' : '$count Vorgänge';
    final k = addressCount == 1 ? '1 Adresse' : '$addressCount verschiedenen Adressen';
    final m = fieldSetCount == 1 ? '1 Feldsatz' : '$fieldSetCount verschiedenen Feldsätzen';
    final a = deviatingCount;
    final note = numbered ? ' (Nummern in Feldnamen nicht mitgezählt)' : '';
    final tail = count == 1
        ? ''
        : a == 0
        ? '; keiner weicht vom häufigsten ab'
        : a == 1
        ? '; 1 weicht vom häufigsten ab'
        : '; $a weichen vom häufigsten ab';
    return '$n an $k, mit $m$note$tail';
  }
}

class FreigabeAnfrage {
  FreigabeAnfrage({
    this.testziel,
    required this.titel,
    required this.punkte,
    required this.vergleich,
    this.knopf = 'Speichern',
    this.ablehnen = 'Abbrechen',
    this.ohneEntscheidung = 'wird nichts gespeichert',
    this.bilder = const [],
    this.grund,
    this.kopieren = const [],
    this.abhaken = const [],
    this.schritteVerlangt = true,
    this.ordner,
    this.oeffnen,
    this.links = const [],
    this.ab = Bestaetigungen.mittel,
    this.bildschirmfoto = false,
    this.zusatzSchreiben = false,
    this.vomPlugin,
    this.operations = const [],
    this.protokolltitel,
    this.datenschutz,
    this.codewarnung,
  });

  final String titel;

  /// Ab welcher Stufe diese Anfrage gestellt wird. Vorgabe ist „mittel" --
  /// alles, was Bestehendes anfasst oder sofort sichtbar wird. Wer nur bei
  /// „alle" fragen will (Anlegen, Duplizieren, Importieren), gibt
  /// [Bestaetigungen.alle] an; [Bestaetigungen.keine] heißt „immer fragen, auch
  /// bei keine" gilt für Bildschirmfotos, fachliche Karten-Zuordnungen, das
  /// Ersetzen eines Kurses (E20: Löschen fragt immer) und die
  /// Übergabe an die Lehrkraft, wenn ein Schutzdienst das Speichern anhält
  /// ([kopieren]; E34).
  final Bestaetigungen ab;

  /// Ob dies die Freigabe je Bildschirmfoto ist (E18). Nur im Testbetrieb
  /// ([testbetriebAktiv]) von Bedeutung: Dort wird automatisch freigegeben, was
  /// nicht „immer fragen" ist ([ab] über [Bestaetigungen.keine]) -- das
  /// Bildschirmfoto ist die einzige ausdrücklich benannte Ausnahme, weil es nur
  /// ein Bild des eigenen Testkurses betrifft. Übergabe-Bitten, fachliche
  /// Karten-Zuordnungen und die Rückfrage vor einer Wiederholung gehen im
  /// Testbetrieb wie sonst an die Lehrkraft.
  final bool bildschirmfoto;

  /// Ob dies die Freigabe zum Schreiben über eine Zusatzadresse eines Plugins
  /// ist (E36). Sie fragt auf jeder Stufe; im Testbetrieb ist sie die zweite
  /// benannte Ausnahme neben dem Bildschirmfoto. Automatisch freigegeben wird
  /// sie trotzdem nur, wenn der Aufrufer die Zone des Testbetriebs dafür
  /// öffnet ([Freigaben.imTest]): McpDienst tut das nur in einem Lauf, dessen
  /// Kurs ein gebundener Testkurs ist (E35).
  final bool zusatzSchreiben;

  /// Was ein Plugin zu seiner eigenen Freigabe schreibt (app_adresse.dart):
  /// reiner Text, bereinigt und begrenzt (klartext.dart). Der Dialog zeigt
  /// ihn als solchen gekennzeichnet, denn moocp hat ihn nicht geprüft; null
  /// bei jeder Freigabe der App selbst.
  final String? vomPlugin;

  /// The operations of a collective approval of a plugin
  /// (app_adresse.dart), one per write operation. The line is written by the
  /// plugin: same kind of text as [vomPlugin] (plain, checked, limited;
  /// klartext.dart), so the dialog marks it as unchecked. The address
  /// (method and script path with parameter names, no values) is what moocp
  /// itself found out for that operation; the dialog shows it next to the
  /// line and marks it as moocp's. Empty for every other approval.
  final List<ApprovalOperation> operations;

  /// Wie die Anfrage im Protokoll heißt, wenn nicht wie [titel]: Den Titel
  /// einer Freigabe, um die ein Plugin bittet, bestimmt das Plugin, und der
  /// gehört nicht ins Protokoll.
  final String? protokolltitel;

  /// Die Datenschutzwarnung, um die es geht (E36): Der Dialog zeigt dann statt
  /// einer Freigabe die Treffer in ihrer Umgebung (main.dart,
  /// datenschutz_dialog.dart); [knopf] gibt die Antwort an die KI weiter,
  /// [ablehnen] sperrt sie. Null bei jeder anderen Anfrage. Die Warnung fragt
  /// auf jeder Stufe ([ab] ist [Bestaetigungen.keine]); der Testbetrieb beantwortet
  /// sie nur aus vorbereiteten Dialogantworten (E20), nie von selbst.
  final Datenschutzwarnung? datenschutz;

  /// Die Codewarnung, um die es geht (E43): Der Dialog zeigt dann statt einer
  /// Freigabe die Befunde mit ihrem Risiko und die Begründung (main.dart,
  /// codewarnung_dialog.dart); [knopf] führt trotzdem aus, [ablehnen] bricht
  /// ab. Null bei jeder anderen Anfrage. Sie fragt auf jeder Stufe ([ab] ist
  /// [Bestaetigungen.keine]), und der Testbetrieb erteilt sie nie.
  final Codewarnung? codewarnung;

  /// Der Name im Protokoll.
  String get _imProtokoll => protokolltitel ?? titel;

  /// Wozu Claude das braucht, in Claudes eigenen Worten -- steht oben im
  /// Dialog (Bildschirmfotos).
  final String? grund;

  /// Beschriftung des Knopfs, der freigibt: „Speichern", „Löschen" …
  final String knopf;

  /// Beschriftung des Knopfs, der ablehnt.
  final String ablehnen;

  /// Was ohne Entscheidung geschieht, als Satzende: „Ohne Entscheidung
  /// innerhalb von 30 Minuten …".
  final String ohneEntscheidung;

  /// Kurze Zeilen: was, wo, welche Dateien.
  final List<String> punkte;

  /// Zeilenvergleich des Quelltexts, vorher gegen nachher; leer, wenn es
  /// keinen Text zu vergleichen gibt (Sichtbarkeit, Löschen).
  final List<Zeile> vergleich;

  /// Texte, die die Lehrkraft mit je einem Knopf in die Zwischenablage legt:
  /// (Beschriftung, Text). Für die Übergabe, wenn die App nicht selbst
  /// speichern kann (SchutzPruefung) -- die Lehrkraft fügt sie im Browser ein.
  /// Erst auf ihren Klick, damit nichts verloren geht, was sie gerade selbst
  /// kopiert hat.
  final List<(String, String)> kopieren;

  /// Schritte, die die Lehrkraft in der App abhakt. Bei der Übergabe sind es
  /// Schritte, die sie im Browser von Hand tut, etwa eine Einstellung setzen;
  /// ohne Übergabe eine ausdrückliche Bestätigung (etwa vor dem Löschen eines
  /// ganzen Kurses). Erst wenn jeder abgehakt und alles kopiert ist, geht der
  /// Abschlussknopf.
  final List<String> abhaken;

  /// Ob der Abschlussknopf erst nach allen Schritten geht. Nein beim zweiten
  /// Blick („Noch einmal prüfen"): Dann sind sie meist schon getan.
  final bool schritteVerlangt;

  /// Ein Ordner mit neuen Dateien, den der Dialog im Dateimanager öffnet: Die
  /// Lehrkraft zieht sie von dort in den Editor im Browser.
  final String? ordner;

  /// Eine Seite in Moodle, die der Dialog im Standardbrowser öffnet.
  final Uri? oeffnen;

  /// Verweise, die der Dialog anklickbar zeigt und im Standardbrowser öffnet:
  /// bei einer löschenden Wiederherstellung jede Aktivität, die verschwindet.
  /// Sie machen den Dialog nicht zur Übergabe ([uebergabe]): Die Lehrkraft
  /// sieht nach und entscheidet dann hier.
  final List<FreigabeLinkGruppe> links;

  /// Eine Übergabe an die Lehrkraft statt einer Freigabe: Sie arbeitet dabei
  /// im Browser, die App darf ihr Fenster also nicht oben halten.
  bool get uebergabe => kopieren.isNotEmpty || oeffnen != null;

  /// Bilder (PNG), die nach der Freigabe weitergehen -- die Lehrkraft sieht
  /// genau sie (Bildschirmfotos).
  final List<Uint8List> bilder;

  /// Wann die Frist endet; gesetzt von [Freigaben.anfragen]. Sie läuft ab der
  /// Anfrage, auch solange sie hinter einer anderen wartet -- der Dialog nennt
  /// deshalb, was davon noch bleibt.
  DateTime? get ablauf => _ablauf;
  DateTime? _ablauf;

  /// Das Plugin, das das Werkzeug aufgerufen hat („Plugin „Name““), wenn
  /// nicht die KI direkt fragt; gesetzt von [Freigaben.anfragen] aus dem
  /// Aufruf ([Freigaben.mitAbbruch]). Der Dialog zeigt es, damit die
  /// Lehrkraft sieht, wer fragt.
  String? get aufrufer => _aufrufer;
  String? _aufrufer;

  /// Was die Anfrage anfasst (Testbetrieb ohne Klicks); null heißt „fragen“.
  final Testziel? testziel;

  final Completer<bool> _antwort = Completer<bool>();
  bool get offen => !_antwort.isCompleted;

  /// Ob die Anfrage ohne Entscheidung endete: Frist abgelaufen, oder der
  /// Aufruf wartet nicht mehr ([Freigaben.mitAbbruch]). Dann ist sie nicht
  /// erteilt, aber auch nicht abgelehnt.
  bool get verfallen => _verfallen;
  bool _verfallen = false;
}

/// Was eine Anfrage anfasst. Nur der Testbetrieb ohne Klicks (E20) liest das:
/// Ohne diese Angabe, oder wenn sich darin etwas keinem Testkurs zuordnen
/// lässt, fragt die App wie sonst.
class Testziel {
  const Testziel({this.kurse = const [], this.cmids = const [], this.loescht = const []});

  /// Die betroffenen Kurse; ein null heißt „unbekannt“.
  final Iterable<int?> kurse;

  /// Aktivitäten, deren Kurs die App erst ermitteln muss.
  final Iterable<int?> cmids;

  /// Die Namen dessen, was gelöscht wird.
  final Iterable<String> loescht;
}

/// Der Satz, mit dem eine Antwort sagt, dass der Testbetrieb freigegeben hat:
/// in der Antwort eines Werkzeugs (werkzeug_aufrufe.dart) und in der Antwort
/// der Adresse der App an ein Plugin (plugin/app_adresse.dart).
const testfreigabeHinweis = 'Debug-Testbetrieb: automatisch freigegeben, ohne persönliche Freigabe.';

/// Was während eines Werkzeugaufrufs ohne persönliche Freigabe geschah. Der
/// MCP-Dienst legt einen an ([Freigaben.mitAbbruch]) und sagt Claude danach,
/// dass ohne Freigabe geschrieben wurde. Je Aufruf statt über die Zähler der
/// [Freigaben]: Liefen zwei Aufrufe gleichzeitig, bekäme sonst einer die
/// Auslassung des anderen gemeldet.
class AufrufZaehler {
  /// Freigaben, die die eingestellte Stufe ausgelassen hat.
  int ausgelassen = 0;

  /// Freigaben, die der Testbetrieb automatisch erteilt hat.
  int testfreigaben = 0;

  /// Das Plugin, in dessen Auftrag eine Freigabe ausgelassen wurde: bei einem
  /// eingebauten Werkzeug, das ein Plugin aufgerufen hat, oder einer Freigabe,
  /// um die ein Plugin selbst gebeten hat. Der Hinweis „ohne Freigabe
  /// ausgeführt“ in der Antwort an die KI nennt es (werkzeug_aufrufe.dart).
  String? aufrufer;
}

class _AbbruchStand {
  _AbbruchStand(this.signal, this.zaehler, this.aufrufer) {
    signal.then((_) => abgebrochen = true);
  }
  final Future<void> signal;
  final AufrufZaehler? zaehler;
  final String? aufrufer;
  bool abgebrochen = false;
}

class Freigaben extends ChangeNotifier {
  Freigaben(this.protokoll,
      {this.frist = fristVorgabe, this.stufe = Bestaetigungen.vorgabe, this._timer = Timer.new});

  static const _testfreigabe = #begrenzteTestfreigabe;

  /// Ob der Testbetrieb ohne Klicks [a] beantworten darf; setzt der
  /// MCP-Dienst, solange er läuft. Gefragt wird nur mit dem Bauschalter.
  Future<bool> Function(FreigabeAnfrage a)? ohneKlicks;
  int testfreigaben = 0;

  /// Nur der gebundene Testablauf darf seine eigenen Anfragen automatisch freigeben,
  /// und nur im Testbetrieb ([testbetriebAktiv]); sonst läuft [f] unverändert.
  Future<T> imTest<T>(Future<T> Function() f, {required Future<bool> Function() pruefen}) =>
      runZoned(f, zoneValues: {_testfreigabe: testbetriebAktiv ? (freigaben: this, pruefen: pruefen) : null});

  /// Kürzer als das Zeitlimit, das die App in ein KI-Werkzeug einträgt
  /// (`clientZeitlimit`, einrichtung.dart).
  static const fristVorgabe = Duration(minutes: 30);

  final Protokoll protokoll;
  final Duration frist;

  /// Stellt die [frist] jeder Anfrage (Parameter `timer`, die Vorgabe ist die
  /// Uhr des Rechners); ein Test lässt sie damit selbst ablaufen, statt in
  /// echter Zeit zu warten (wie `Zeitgeber` bei den Plugins, #498).
  final Timer Function(Duration dauer, void Function() ausloesen) _timer;

  /// Die eingestellte Stufe (Titelzeile, gespeichert in den Einstellungen).
  /// Bewusst ohne notifyListeners: Die Zuhörer folgen den Anfragen und dem
  /// Zähler [wartend], und die Oberfläche, die die Stufe setzt, baut sich
  /// selbst neu auf.
  Bestaetigungen stufe;

  /// Wie oft eine Freigabe wegen der Stufe ausgelassen wurde. Der MCP-Dienst
  /// vergleicht den Zähler vor und nach einem Werkzeug und sagt Claude, dass
  /// ohne Freigabe geschrieben wurde -- sonst kündigt der Skill eine
  /// Rückfrage an, die nie kommt.
  int ausgelassen = 0;

  /// Wie viele Werkzeugaufrufe gerade laufen, gleich ob sie auf eine Freigabe
  /// warten (WerkzeugAufrufe). Die App fragt vor einem Neustart danach (#539).
  int laufendeAufrufe = 0;

  FreigabeAnfrage? _aktuell;
  FreigabeAnfrage? get aktuell => _aktuell;

  /// Die Anfragen hinter der offenen, in der Reihenfolge, in der sie kamen.
  final _warteschlange = Queue<FreigabeAnfrage>();

  /// Wie viele Anfragen hinter der offenen warten. Der Dialog zeigt es, damit
  /// die Lehrkraft weiß, dass nach ihrer Entscheidung noch etwas kommt;
  /// Zuhörer erfahren jede Änderung.
  int get wartend => _warteschlange.length;

  static const _abbruch = #freigabenAbbruch;
  static const _wartezeit = #freigabenWartezeit;

  /// Führt [f] so aus, dass eine äußere Zeitgrenzen-Uhr (Plugins, E42)
  /// angehalten wird, solange [anfragen] auf eine Entscheidung der Lehrkraft
  /// wartet, und danach fortgesetzt wird. Arbeit vor oder nach dem Dialog
  /// läuft weiter mit.
  static Future<T> mitWartezeit<T>(
    Future<T> Function() f, {
    required void Function() anhalten,
    required void Function() fortsetzen,
  }) => runZoned(f, zoneValues: {_wartezeit: (anhalten: anhalten, fortsetzen: fortsetzen)});

  /// Führt [f] so aus, dass seine Freigaben verfallen, sobald sich [abbruch]
  /// erfüllt: Dann wartet der Client nicht mehr auf das Ergebnis. Mit [zaehler]
  /// zählt [anfragen] mit, was in diesem Aufruf ohne persönliche Freigabe lief.
  /// [aufrufer] nennt das Plugin, wenn ein Plugin das Werkzeug aufgerufen hat
  /// ([FreigabeAnfrage.aufrufer]); null bei einem KI-Werkzeug.
  static Future<T> mitAbbruch<T>(Future<void> abbruch, Future<T> Function() f,
          {AufrufZaehler? zaehler, String? aufrufer}) =>
      runZoned(f, zoneValues: {_abbruch: _AbbruchStand(abbruch, zaehler, aufrufer)});

  /// Der Zähler des Werkzeugaufrufs, in dessen Zone das läuft
  /// ([mitAbbruch]); null außerhalb eines Aufrufs. So zählt eine Freigabe,
  /// die nicht in dieser Zone gestellt wird (die eines Plugins, über die
  /// Adresse der App), doch für den Aufruf, zu dem sie gehört.
  static AufrufZaehler? get zaehlerImAufruf => (Zone.current[_abbruch] as _AbbruchStand?)?.zaehler;

  /// Erfüllt sich, wenn der Client des Werkzeugaufrufs nicht mehr wartet
  /// ([mitAbbruch]); null außerhalb eines Aufrufs. Wer lange arbeitet (der
  /// Browser der Bildschirmfotos), hört darauf und räumt auf.
  static Future<void>? get abbruchImAufruf => (Zone.current[_abbruch] as _AbbruchStand?)?.signal;

  /// Das Plugin, das das Werkzeug aufgerufen hat, in dessen Zone das läuft
  /// ([mitAbbruch]); null bei einem KI-Werkzeug und außerhalb eines Aufrufs.
  /// `status` nennt es als Verbindung (mcp_dienst.dart).
  static String? get aufruferImAufruf => (Zone.current[_abbruch] as _AbbruchStand?)?.aufrufer;

  /// Führt [f] so aus, dass der Testbetrieb darin nichts automatisch
  /// freigibt, auch wenn ein Aufrufer weiter außen ihn eingeschaltet hat
  /// ([imTest]). Für die Freigaben eines Plugins: Für sie gibt es im
  /// Testbetrieb keine automatische Freigabe, außer beim Schreiben über eine
  /// Zusatzadresse in einem Lauf im gebundenen Testkurs (McpDienst).
  static Future<T> ohneTestfreigabe<T>(Future<T> Function() f) => runZoned(f, zoneValues: {_testfreigabe: null});

  /// Ob [a] bei der eingestellten Stufe überhaupt gefragt wird.
  bool fragt(FreigabeAnfrage a) => stufe.index >= a.ab.index;

  /// Stellt eine Anfrage und wartet auf die Entscheidung, höchstens [frist]
  /// und nur, solange der Client wartet ([mitAbbruch]). Es gibt immer nur eine
  /// offene Anfrage; eine zweite reiht sich ein ([wartend], mit Eintrag im
  /// Protokoll) und ist dran, sobald die erste beantwortet ist.
  ///
  /// Die Frist läuft ab der Anfrage, auch während sie wartet. Sie soll vor dem
  /// Zeitlimit des Clients enden (`clientZeitlimit`, einrichtung.dart), und
  /// das läuft ab dem Werkzeugaufruf; begänne sie erst mit dem Dialog, könnte
  /// eine lange wartende Anfrage noch freigegeben werden, wenn der Client
  /// schon aufgibt, und Moodle würde geändert, während die KI den Vorgang für
  /// gescheitert hält.
  ///
  /// Liegt die eingestellte Stufe unter der der Anfrage, wird nicht gefragt:
  /// Die Lehrkraft hat das so eingestellt, das Protokoll hält es fest (A4),
  /// und der Werkzeugaufruf läuft durch. Entschieden wird das beim Anfragen;
  /// für Wartende ändert sich daran nichts mehr, und das muss es auch nicht:
  /// Solange ein Freigabedialog offen ist, sperrt er die Titelzeile mit dem
  /// Feld für die Stufe, und ohne offenen Dialog wartet keine Anfrage.
  Future<bool> anfragen(FreigabeAnfrage a) async {
    final abbruch = Zone.current[_abbruch] as _AbbruchStand?;
    a._aufrufer = abbruch?.aufrufer;
    // Hinter dem Titel im Protokoll: wer gefragt hat, wenn es ein Plugin war.
    final titel = a._aufrufer == null ? a._imProtokoll : '${a._imProtokoll} (Aufrufer: ${a._aufrufer})';
    bool abgebrochen() {
      if (abbruch?.abgebrochen != true) return false;
      protokoll.eintrag(Art.info, 'Die KI wartet nicht mehr -- nicht gespeichert');
      a._verfallen = true;
      a._antwort.complete(false);
      return true;
    }
    if (abgebrochen()) return false;
    // Testbetrieb ohne Klicks: auch „immer fragen", nie eine Übergabe (dort
    // muss jemand im Browser arbeiten) und nie die Datenschutzwarnung (A1).
    if (testbetriebOhneKlicks && ohneKlicks != null && a.testziel != null && !a.uebergabe && a.datenschutz == null) {
      final erlaubt = await ohneKlicks!(a);
      if (abgebrochen()) return false;
      if (erlaubt) {
        testfreigaben++;
        abbruch?.zaehler?.testfreigaben++;
        protokoll.eintrag(Art.schreiben, 'Testbetrieb ohne Klicks, automatisch freigegeben: $titel');
        a._antwort.complete(true);
        return true;
      }
    }
    // Testbetrieb: Automatisch freigegeben wird nur, was nicht „immer fragen"
    // ist. Eine Anfrage mit `ab: keine` (Übergabe-Bitte, fachliche Zuordnung,
    // Wiederholung) geht wie im Normalbetrieb an die Lehrkraft; Ausnahmen
    // sind das Bildschirmfoto (FreigabeAnfrage.bildschirmfoto) und das
    // Schreiben eines Plugins über eine Zusatzadresse in einem Lauf im
    // gebundenen Testkurs (FreigabeAnfrage.zusatzSchreiben).
    final test = Zone.current[_testfreigabe] as ({Freigaben freigaben, Future<bool> Function() pruefen})?;
    if (testbetriebAktiv &&
        test != null &&
        identical(test.freigaben, this) &&
        (a.ab != Bestaetigungen.keine || a.bildschirmfoto || a.zusatzSchreiben)) {
      final erlaubt = await test.pruefen();
      if (abgebrochen()) return false;
      if (erlaubt) {
        testfreigaben++;
        abbruch?.zaehler?.testfreigaben++;
        protokoll.eintrag(Art.schreiben, 'Testmodus, automatisch freigegeben: $titel');
        a._antwort.complete(true);
        return true;
      }
    }
    if (!fragt(a)) {
      ausgelassen++;
      abbruch?.zaehler?.ausgelassen++;
      protokoll.eintrag(Art.schreiben, 'Ohne Freigabe (Bestätigungen: ${stufe.text}): $titel');
      a._antwort.complete(true);
      return true;
    }
    a._ablauf = DateTime.now().add(frist);
    // Die Frist hängt an einem eigenen Timer, nicht am Warten auf die Antwort:
    // So läuft sie sicher ab, auch wenn niemand den Dialog sieht.
    final uhr = _timer(frist, () => _verfallen(a, 'Frist abgelaufen'));
    unawaited(abbruch?.signal.then((_) => _verfallen(a, 'Die KI wartet nicht mehr')));
    if (_aktuell == null) {
      _oeffnen(a);
    } else {
      final davor = 1 + _warteschlange.length;
      protokoll.eintrag(Art.info,
          'Freigabe wartet hinter ${davor == 1 ? 'einer anderen' : '$davor anderen'}: $titel');
      _warteschlange.add(a);
    }
    notifyListeners();
    final wartezeit = Zone.current[_wartezeit] as ({void Function() anhalten, void Function() fortsetzen})?;
    wartezeit?.anhalten();
    try {
      return await a._antwort.future;
    } finally {
      uhr.cancel();
      wartezeit?.fortsetzen();
    }
  }

  void _oeffnen(FreigabeAnfrage a) {
    _aktuell = a;
    protokoll.eintrag(
        Art.info,
        'Freigabe angefragt: ${a._imProtokoll} (${a.aufrufer == null ? '' : 'Aufrufer: ${a.aufrufer}, '}'
        'Frist ${_dauer(a._ablauf!.difference(DateTime.now()))})');
  }

  /// Beantwortet [a], ob offen oder wartend; ist sie die offene, ist die
  /// nächste wartende dran. Im selben Zug, damit die Oberfläche nie „keine
  /// Anfrage offen" sieht, während noch eine wartet.
  void _beantworten(FreigabeAnfrage a, bool speichern) {
    a._antwort.complete(speichern);
    if (identical(a, _aktuell)) {
      _aktuell = null;
      if (_warteschlange.isNotEmpty) _oeffnen(_warteschlange.removeFirst());
    } else {
      _warteschlange.remove(a);
    }
    notifyListeners();
  }

  /// Frist oder Abbruch: Eine wartende Anfrage wird gar nicht erst gefragt.
  void _verfallen(FreigabeAnfrage a, String grund) {
    if (!a.offen) return;
    protokoll.eintrag(
        Art.info,
        identical(a, _aktuell)
            ? '$grund -- nicht gespeichert'
            : '$grund -- nicht gefragt, nicht gespeichert: ${a._imProtokoll}');
    a._verfallen = true;
    _beantworten(a, false);
  }

  void entscheiden(bool speichern) {
    final a = _aktuell;
    if (a != null && a.offen) {
      protokoll.eintrag(speichern ? Art.schreiben : Art.info,
          'Freigabe ${speichern ? "erteilt" : "abgelehnt"}');
      _beantworten(a, speichern);
    }
  }

  /// Gerundet: Die Restfrist einer Anfrage, die gerade drankommt, ist um
  /// Bruchteile kürzer als [frist] und soll trotzdem „30 min" heißen.
  static String _dauer(Duration d) {
    final s = (d.inMilliseconds / 1000).round();
    return s >= 60 ? '${(s / 60).round()} min' : '$s s';
  }
}

/// Was von der Frist bleibt: Sie läuft ab der Anfrage, und wer gewartet hat,
/// hat weniger. Ohne [ablauf] (nicht über Freigaben.anfragen gestellt, etwa im
/// Bild fürs Handbuch) die volle [frist].
String restfristText(DateTime? ablauf, Duration frist) {
  final rest = ablauf?.difference(DateTime.now()) ?? frist;
  final minuten = (rest.inSeconds / 60).round();
  return minuten <= 1 ? 'einer Minute' : '$minuten Minuten';
}
