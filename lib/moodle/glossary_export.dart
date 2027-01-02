// Exports the entries of a glossary as Moodle XML into the backup folder (E29
// item 15, #554).
//
// The app alone reads the export. It checks every entry and builds the file
// from named fields (glossary_export_check.dart). What goes to the AI, into an
// error or into the protocol is the file name, counts and positions ("Eintrag
// 5"), never a concept, a text or the name of a file in the export.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../freigabe.dart';
import '../namenssperre.dart';
import 'formular_transport.dart';
import 'glossary_export_check.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'positivliste/glossar.dart';
import 'sicherung.dart';
import 'sicherung_regeln.dart';
import 'sperrliste.dart';
import 'teilnehmende.dart';

/// At most this much the app reads of an export. Files are in it as base64.
const _maxBytes = 64 * 1024 * 1024;

/// The one caller that may read the export, and only of the glossary with the
/// module context [context] (E3). Private, so that nobody else uses it.
class _GlossaryExportCaller extends EingebauterAufrufer {
  _GlossaryExportCaller(super.zugang, this.context);

  final int context;

  @override
  String? gesperrtDurch(Uri uri) => sperrregelFuerGlossarExport(uri, context: context);

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      formular == null &&
      rumpf == null &&
      anhang == null &&
      glossaryExportAllowed(methode, uri, context: context);
}

/// A glossary confirmed by its settings form. Only [_open] creates it, so the
/// context always belongs to a glossary the teacher named.
class _Glossary {
  _Glossary._(this.cmid, this.name, this.course, this.context);
  final int cmid;
  final String name;
  final int course;
  final int context;
}

Future<_Glossary> _open(MoodleZugang moodle, int cmid, String name) async {
  if (cmid <= 0) throw MoodleFehler('cmid muss positiv sein.');
  final settings = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
  if (settings.modul != 'glossary') throw MoodleFehler('cmid $cmid ist kein Glossar.');
  nameBestaetigen(name, settings.name, 'Glossar cmid $cmid');
  final course = settings.kurs;
  final context = int.tryParse(settings.seite.kontext ?? '');
  if (course == null || context == null || context <= 0) {
    throw MoodleFehler('Kurs oder Kontext des Glossars fehlt im Einstellungsformular. Nichts exportiert.');
  }
  return _Glossary._(cmid, settings.name, course, context);
}

Future<String> exportGlossary(
  MoodleZugang moodle,
  Freigaben approvals,
  Vorgaenge operations, {
  required int cmid,
  required String name,
  String? targetFolder,
}) async {
  final target = zielOrdnerPruefen(targetFolder);
  if (target == null) {
    throw MoodleFehler('ziel_ordner ist ungültig: nur Ordnernamen relativ zum Sicherungsordner, ohne „..", '
        'ohne Laufwerk und ohne Sonderzeichen.');
  }
  final glossary = await _open(moodle, cmid, name);
  final folder = p.join(operations.ordner, target);
  final approved = await approvals.anfragen(FreigabeAnfrage(
    testziel: Testziel(kurse: [glossary.course]),
    titel: 'Glossar exportieren?',
    punkte: [
      'Glossar „${glossary.name}“ (cmid $cmid), ${await kursBezeichnung(moodle, glossary.course)}: alle '
          'freigegebenen Einträge als Moodle-XML, zum Weitergeben und Importieren. In Moodle ändert sich nichts.',
      'Die App liest dafür alle Einträge und die Namen der Teilnehmenden. Die KI bekommt davon nichts, nur '
          'Zahlen und den Dateinamen.',
      'Ist ein Eintrag laut Moodle nicht von einer Lehrkraft angelegt oder steht darin oder im Namen des Glossars '
          'der Name einer Person aus dem Kurs, entsteht keine Datei.',
      'Nicht geprüft: Bilder und Anhänge auf Namen, und wer einen Text wirklich geschrieben hat.',
      'Nicht enthalten: Beschreibung des Glossars, Kommentare, Bewertungen und noch nicht freigegebene Einträge.',
      'Ziel: Sicherungsordner der App${target.isEmpty ? '' : '/$target'}',
    ],
    vergleich: const [],
    knopf: 'Exportieren',
    ohneEntscheidung: 'wird nichts exportiert',
  ));
  if (!approved) {
    return 'Nicht exportiert: in der App abgelehnt oder nicht innerhalb von ${approvals.frist.inMinutes} Minuten '
        'freigegeben. Keine Datei.';
  }

  // First the names: without them the app does not even ask for the entries.
  final names = await _participants(moodle, glossary.course);
  switch (_check(await _download(moodle, glossary), names)) {
    case GlossaryExportHeldBack held:
      return _heldBack(held);
    case GlossaryExportReady(entries: 0):
      return 'Keine Datei: Das Glossar hat keine freigegebenen Einträge.';
    case GlossaryExportReady ready:
      return _store(operations, glossary, folder, target, ready);
  }
}

Future<Namenssperre> _participants(MoodleZugang moodle, int course) async {
  const start = 'Keine Datei: Die Teilnehmenden des Kurses ließen sich nicht sicher lesen, und ohne sie prüft die '
      'App die Einträge nicht auf Namen.';
  try {
    return Namenssperre()..hinzufuegen(await laufTeilnehmendeLaden(moodle, course));
  } on LaufFehler catch (e) {
    // The reason is a fixed sentence without names or numbers of persons.
    throw MoodleFehler('$start ${e.grund}');
  } on SessionLost {
    rethrow;
  } on MoodleFehler {
    // No detail: it could carry text from the participants page.
    throw MoodleFehler(start);
  }
}

Future<List<int>> _download(MoodleZugang moodle, _Glossary glossary) async {
  final Antwort response;
  try {
    response = await moodle.lesenAls(
      _GlossaryExportCaller(moodle, glossary.context),
      Uri.parse(glossaryExportAddress(glossary.context)),
      hoechstens: _maxBytes,
    );
  } on AntwortZuGross {
    throw MoodleFehler('Keine Datei: Der Export ist größer als ${_maxBytes ~/ (1024 * 1024)} MB.');
  }
  if (response.status != 200 || response.inhaltstyp == 'text/html') {
    throw MoodleFehler('Keine Datei: Moodle liefert den Export nicht (HTTP ${response.status}). Das Konto braucht '
        'das Recht, Einträge zu exportieren (mod/glossary:export). $kontoHinweis');
  }
  return response.bytes;
}

GlossaryExportResult _check(List<int> export, Namenssperre names) {
  try {
    return checkGlossaryExport(export, names);
  } on GlossaryExportMalformed catch (e) {
    final where = e.entry == null ? '' : ' (Eintrag ${e.entry})';
    throw MoodleFehler('Keine Datei: Moodles Export hat nicht den erwarteten Aufbau$where. Das ist ein Fall für die '
        'Entwicklung von moocp; nicht wiederholen.');
  }
}

String _heldBack(GlossaryExportHeldBack held) {
  String line(String reason, List<int> positions) =>
      '$reason: ${positions.length == 1 ? 'Eintrag' : 'Einträge'} ${positions.join(', ')}.';
  return [
    if (held.nameInTitle)
      'Keine Datei: Der Name des Glossars enthält ein Wort, das auch Vor- oder Nachname einer Person aus dem Kurs '
          'ist.',
    if (held.count > 0) 'Keine Datei: ${held.count} von ${held.entries} Einträgen hält die App zurück.',
    if (held.notByTeacher.isNotEmpty) line('Laut Moodle nicht von einer Lehrkraft angelegt', held.notByTeacher),
    if (held.withName.isNotEmpty) ...[
      line('Name einer Person aus dem Kurs im Text oder bei einer Datei', held.withName),
      'Ein Treffer kann ein gewöhnliches Wort sein, das zugleich Vor- oder Nachname ist.',
    ],
    if (held.count > 0)
      'Gezählt ist in der Reihenfolge von Moodles Export. Einzeln freigeben lassen sich Einträge noch nicht.',
    'Die Lehrkraft kann aus einem Kurs ohne Lernende exportieren oder das Glossar ändern; unverändert nicht '
        'wiederholen.',
  ].join('\n');
}

/// Writes the checked file, reads it back and notes name and checksum, by which
/// the app recognises it later as its own (E29).
Future<String> _store(
  Vorgaenge operations,
  _Glossary glossary,
  String folder,
  String target,
  GlossaryExportReady ready,
) async {
  final content = utf8.encode(ready.xml);
  await Directory(folder).create(recursive: true);
  final fileName = await freierName(folder, glossaryExportName(glossary.cmid, DateTime.now()));
  final relative = target.isEmpty ? fileName : '$target/$fileName';
  final operation = await operations.neu(
    kurs: glossary.course,
    cmid: glossary.cmid,
    datei: relative,
    glossaryExport: true,
  );
  final file = File(p.join(folder, fileName));
  final part = File('${file.path}.teil');
  final String checksum;
  try {
    await part.writeAsBytes(content, flush: true);
    await part.rename(file.path);
    checksum = sha256.convert(await file.readAsBytes()).toString();
  } on FileSystemException catch (e) {
    if (await part.exists()) await part.delete();
    await operations.aktualisieren(operation,
        stand: SicherungStand.fehlgeschlagen, text: 'Die Datei ließ sich nicht speichern.');
    throw DownloadNotSaved(e);
  }
  final same = checksum == sha256.convert(content).toString();
  await operations.aktualisieren(
    operation,
    stand: same ? SicherungStand.fertig : SicherungStand.fehlgeschlagen,
    bytes: content.length,
    verified: same,
    pruefsumme: same ? checksum : null,
    text: same ? '' : 'Die Datei weicht nach dem Speichern vom geprüften Inhalt ab.',
  );
  if (!same) {
    return 'Die Datei $relative weicht nach dem Speichern vom geprüften Inhalt ab; nicht verwenden. verified: false';
  }
  return [
    'Exportiert: $relative im Sicherungsordner der App, ${ready.entries} Einträge, ${ready.files} Bilder und '
        'Anhänge, ${content.length} Bytes (Nummer ${operation.id}). verified: true',
    'verified heißt: Die App hat jeden Eintrag geprüft, und die Datei liegt so da, wie sie sie gebaut hat. Wer als '
        'Autor der Bilder und Anhänge eingetragen ist, steht nicht darin.',
    if (ready.unknownFields > 0)
      'Weggelassen: ${ready.unknownFields} Felder, die moocp nicht kennt. Die Lehrkraft sollte nach dem Import '
          'nachsehen, ob etwas fehlt.',
    'Nicht geprüft: Bilder und Anhänge auf Namen, und wer einen Text wirklich geschrieben hat.',
    'Nicht enthalten: Beschreibung des Glossars, Kommentare, Bewertungen und noch nicht freigegebene Einträge.',
    'Einspielen kann die Lehrkraft die Datei in Moodle, im Zielglossar über „Einträge importieren“.',
  ].join('\n');
}
