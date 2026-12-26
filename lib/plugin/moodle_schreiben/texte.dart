import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../moodle_schreiben.dart';
import '../../freigabe.dart' show Bestaetigungen;
import '../../moodle/moodle_zugang.dart';
import '../adressmuster.dart';
import '../beschreibung.dart';
import '../feldform.dart';
import '../klartext.dart';
import '../moodle_lesen.dart';

/// Die HTTP-Pfade des Schreibens über Zusatzadressen.
const pfadZusatzFreigabe = '/v1/moodle/zusatz/freigabe';
const pathCollectiveApproval = '/v1/moodle/zusatz/sammelfreigabe';
const pfadZusatzSchreiben = '/v1/moodle/zusatz/schreiben';

/// A collective approval (/v1/moodle/zusatz/sammelfreigabe) takes at most this
/// many operations per request: the teacher reads every line, and a list
/// beyond a few hundred lines is read by nobody. More is rejected, never cut
/// off.
const collectiveOperationsMax = 200;

/// Longest line of one operation in a collective approval, in characters.
/// Rejected above, never shortened: a cut line could say something else than
/// the operation does.
const collectiveLineMax = 200;

/// Liest `ab` aus einer Freigabeanfrage: „mittel“ (Vorgabe, wenn nicht
/// angegeben), „alle“ oder „keine“; bei einem ungültigen Wert null.
Bestaetigungen? abStufeAus(Map<String, Object?> daten) {
  final roh = daten['ab'];
  if (roh == null) return Bestaetigungen.mittel;
  if (roh is! String) return null;
  return Bestaetigungen.values.where((b) => b.text == roh).firstOrNull;
}

/// Höchstens so viele Formularfelder je Schreibvorgang; ein Formular von
/// Moodle hat weit weniger.
const felderHoechstens = 1000;

/// Höchstlänge eines Feldnamens in Zeichen.
const feldnameHoechstens = 200;

/// Ein Feldname: sichtbare ASCII-Zeichen ohne Leerraum. So liest PHP den
/// Namen so, wie er hier steht; Leerzeichen, Punkte und Klammern deutet PHP
/// sonst um, und ein Name hinter Leerraum könnte doch `sesskey` sein.
final RegExp _feldname = RegExp(r'^[\x21-\x7e]+$');

/// Die Formularfelder, wie ein Plugin sie nennt: eine Liste von Objekten
/// `{"name": …, "wert": …}`, beides Text, in der Reihenfolge, in der sie
/// gesendet werden; fehlt die Liste, keine Felder. Wirft [FormatException]
/// mit dem Grund; der Grund nennt die Nummer des Felds, nie Name oder Wert.
Felder felderAusJson(Object? json) {
  if (json == null) return const [];
  const form = 'felder ist eine Liste von Objekten mit „name“ und „wert“, beides Text.';
  if (json is! List) throw const FormatException(form);
  if (json.length > felderHoechstens) {
    throw const FormatException('Zu viele Formularfelder: höchstens $felderHoechstens.');
  }
  final felder = <MapEntry<String, String>>[];
  for (final (i, e) in json.indexed) {
    final nr = i + 1;
    if (e is! Map || e['name'] is! String || e['wert'] is! String) {
      throw FormatException('Feld Nr. $nr: $form');
    }
    final name = e['name'] as String;
    if (name.length > feldnameHoechstens || !_feldname.hasMatch(name)) {
      throw FormatException(
        'Feld Nr. $nr: Der Name besteht aus 1 bis $feldnameHoechstens sichtbaren ASCII-Zeichen ohne Leerraum.',
      );
    }
    if (istSesskey(name)) {
      throw FormatException('Feld Nr. $nr heißt sesskey. Den setzt moocp selbst ein; ein Plugin schickt ihn nie mit.');
    }
    felder.add(MapEntry(name, e['wert'] as String));
  }
  return felder;
}

/// Die Summe, an die eine Freigabe die Formularfelder bindet: SHA-256 über
/// Namen und Werte in ihrer Reihenfolge, als 64 Hexziffern. Die Reihenfolge
/// zählt mit, weil sie bei Feldern mit gleichem Namen (`tags[]`) die Bedeutung
/// trägt.
String felderSumme(Felder felder) =>
    sha256.convert(utf8.encode(jsonEncode([for (final f in felder) [f.key, f.value]]))).toString();

/// Was das Plugin nach einem Schreibvorgang statt des Inhalts der Antwort
/// bekommt, wenn kein Lauf läuft oder die Seite nicht zu ihm passt
/// (app_adresse.dart): ein fester Satz ohne Werte.
const inhaltNurImLauf =
    'Geschrieben ist der Schreibvorgang; den Inhalt der Antwort liefert moocp nur in einem Lauf (/v1/moodle/lauf/beginnen '
    'mit der Nummer der Aktivität) und nur, wenn die Seite zu Kurs und Aktivität des Laufs passt. Hier stehen nur '
    'Status und Pfad bis zum Skriptnamen.';

/// Was der Freigabedialog außer Titel und Zusammenfassung des Plugins zeigt:
/// die Adresse ohne Werte, die Namen der Formularfelder und den Grund der
/// passenden Zusatzadresse aus der Beschreibungsdatei, dem die Lehrkraft mit
/// dem Plugin zugestimmt hat. Das Plugin als Aufrufer zeigt der Dialog selbst.
List<String> zusatzFreigabePunkte(Uri uri, Felder felder, Zusatzadresse zusatzadresse) => [
  if (istAdminPfad(uri.path) || zusatzadresse.istAdmin) _adminWarning,
  'Schreibt in Moodle über eine Zusatzadresse des Plugins: POST ${skriptAdresse(uri)}',
  felder.isEmpty
      ? 'Formularfelder: keine'
      : 'Formularfelder (nur die Namen): ${einzeilig(felder.map((f) => f.key).toSet().join(', '), 600)}',
  'Grund dieser Zusatzadresse aus der Beschreibungsdatei, dem Sie bei der Zustimmung zum Plugin zugestimmt '
      'haben: ${einzeilig(zusatzadresse.grund, 300)}',
  _valuesNote,
];

/// Upper limit of distinct shapes of form field names ([fieldNameShape]) over
/// all operations of a collective approval. The dialog names every one of
/// them and cuts none off, so a request with more is rejected before the
/// dialog (E45).
const collectiveFieldShapesMax = 100;

/// Upper limit of distinct form field names (repeats do not count) in one operation of a collective
/// approval: its row names them all, uncut, and stays readable (E45).
const collectiveFieldsPerOperationMax = 100;

/// What the dialog of a collective approval shows besides the title, the
/// summary and the operations list, summarised over all [operations]: each
/// distinct address up to the script name with the parameter names once, the
/// shapes of the form field names once each, uncut ([fieldNameShape]: a
/// running number in a name is `#`, so a hundred numbered fields are one line,
/// and a real `#` or `\` is written escaped, so a shape cannot be mistaken
/// for another), and the reason of each Zusatzadresse involved once, never
/// values. The rows show the real names; only this summary shows shapes.
List<String> collectiveApprovalFacts(List<({Uri uri, Felder felder, Zusatzadresse zusatzadresse})> operations) {
  final addresses = <String>{};
  final fieldNames = <String>{};
  final fieldShapes = <String>{};
  // Per Zusatzadresse (the same instance from the description file) the script
  // path of the first operation that matches it, so the teacher can tell
  // which address a reason belongs to.
  final reasons = <Zusatzadresse, String>{};
  for (final o in operations) {
    addresses.add(skriptAdresse(o.uri));
    for (final f in o.felder) {
      fieldNames.add(f.key);
      fieldShapes.add(fieldNameShape(f.key));
    }
    reasons.putIfAbsent(o.zusatzadresse, () => skriptPfad(o.uri));
  }
  final count = operations.length;
  final shapeNote = [
    if (fieldNamesHaveNumbers(fieldNames)) '# steht für eine Zahl',
    if (fieldNamesNeedEscapes(fieldNames)) 'ein wirkliches # oder \\ steht als \\# oder \\\\',
  ];
  return [
    if (operations.any((o) => istAdminPfad(o.uri.path) || o.zusatzadresse.istAdmin)) _adminWarning,
    'Diese Freigabe gilt für ${count == 1 ? '1 Schreibvorgang' : '$count Schreibvorgänge'}; '
        '${count == 1 ? 'er steht' : 'jeder steht'} mit Adresse und Feldern fest.',
    for (final a in addresses) 'Schreibt in Moodle über eine Zusatzadresse des Plugins: POST $a',
    fieldShapes.isEmpty ? 'Formularfelder: keine' : 'Formularfelder (nur die Namen): ${fieldShapes.join(', ')}',
    if (shapeNote.isNotEmpty) 'In den Feldnamen oben ${shapeNote.join('; ')}.',
    for (final MapEntry(key: z, value: path) in reasons.entries)
      'Grund der Zusatzadresse zu $path aus der Beschreibungsdatei, dem Sie bei der Zustimmung zum Plugin '
          'zugestimmt haben: ${einzeilig(z.grund, 300)}',
    _valuesNote,
  ];
}

const _adminWarning =
    'Achtung – Adminbereich: Diese Adresse liegt im Adminbereich (/admin/) und betrifft die ganze Moodle-Instanz, '
    'nicht nur einen einzelnen Kurs.';

const _valuesNote =
    'moocp prüft die Formularwerte nur auf Code ohne Abschottung, sonst nicht, und liest nicht zurück; das tut das Plugin.';

/// Was moocp vor die Antwort eines Werkzeugs eines Plugins an die KI setzt,
/// wenn das Plugin in diesem Aufruf [anzahl] Schreibvorgänge über eine
/// Zusatzadresse gesendet hat (laufende_plugins.dart). Ein fester Satz ohne
/// Text des Plugins; er sagt, dass moocp nichts geprüft hat, und sieht nie wie
/// das `verified` der eingebauten Werkzeuge aus.
/// [automatisch] davon hat der Testbetrieb freigegeben (E35), [ohneFrage]
/// davon hat die Freigabestufe der Lehrkraft ohne Dialog zugelassen (E42);
/// dann sagt der Satz das statt „mit Freigabe der Lehrkraft“.
String zusatzKennzeichnung(String plugin, int anzahl, {int automatisch = 0, int ohneFrage = 0}) {
  final auto = automatisch.clamp(0, anzahl);
  final ohne = ohneFrage.clamp(0, anzahl - auto);
  final mit = anzahl - auto - ohne;
  final String freigabe;
  if (auto == 0 && ohne == 0) {
    freigabe = 'mit Freigabe der Lehrkraft';
  } else if (auto == anzahl) {
    freigabe = 'im Debug-Testbetrieb automatisch freigegeben, ohne persönliche Freigabe der Lehrkraft';
  } else if (ohne == anzahl) {
    freigabe = 'ohne Freigabe, nach der Freigabestufe der Lehrkraft';
  } else if (auto > 0 && ohne == 0) {
    freigabe =
        'davon $auto im Debug-Testbetrieb automatisch freigegeben, ohne persönliche Freigabe, die übrigen mit '
        'Freigabe der Lehrkraft';
  } else if (auto == 0) {
    freigabe =
        'davon $ohne ohne Freigabe nach der Freigabestufe der Lehrkraft, die übrigen mit Freigabe der Lehrkraft';
  } else if (mit == 0) {
    freigabe =
        'davon $auto im Debug-Testbetrieb automatisch freigegeben und $ohne ohne Freigabe nach der Freigabestufe der '
        'Lehrkraft';
  } else {
    freigabe =
        'davon $auto im Debug-Testbetrieb automatisch freigegeben, $ohne ohne Freigabe nach der Freigabestufe der '
        'Lehrkraft, die übrigen mit Freigabe der Lehrkraft';
  }
  return 'Hinweis von moocp: Über eine Zusatzadresse des Plugins „$plugin“ hat moocp in diesem Aufruf '
      '${anzahl == 1 ? 'einen Schreibvorgang' : '$anzahl Schreibvorgänge'} an Moodle gesendet, $freigabe. '
      'Geprüft vom Plugin, nicht von moocp: Ob und was Moodle gespeichert hat, hat moocp nicht zurückgelesen. '
      'Es folgt die Antwort des Plugins.';
}

/// Was moocp vor die Antwort eines Werkzeugs eines Plugins an die KI setzt,
/// wenn der Testbetrieb in diesem Aufruf [anzahl] Dialoge des Plugins aus
/// vorbereiteten Antworten beantwortet hat (testantworten.dart).
String testantwortenKennzeichnung(String plugin, int anzahl) =>
    'Hinweis von moocp: Debug-Testbetrieb: ${anzahl == 1 ? 'Einen Dialog' : '$anzahl Dialoge'} des Plugins „$plugin“ '
    'hat moocp in diesem Aufruf aus vorbereiteten Antworten beantwortet, ohne die Lehrkraft.';

/// Was moocp vor die Antwort eines Werkzeugs eines Plugins an die KI setzt,
/// wenn der Testbetrieb die Datenschutzwarnung zu ihr aus einer vorbereiteten
/// Antwort beantwortet hat (E20). Ein fester Satz ohne Wort und ohne Pfad.
String datenschutzAutomatischKennzeichnung(String plugin, {required bool gesendet}) =>
    'Hinweis von moocp: Debug-Testbetrieb: Die Datenschutzwarnung zu dieser Antwort des Plugins „$plugin“ '
    'hat moocp aus einer vorbereiteten Antwort beantwortet, ohne die Lehrkraft: '
    '${gesendet ? 'Die Antwort geht unverändert hinaus.' : 'Die Antwort ist gesperrt.'}';
