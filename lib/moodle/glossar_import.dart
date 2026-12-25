// Import entries into an existing glossary (#325). The app builds the XML file
// itself and reads from Moodle only the settings form, the empty import form
// and, from the result page, the counts and the rejected concepts of this
// call. It never loads glossary entries (A1), so there is no read-back (E37:
// accepted, verified: false).
import 'dart:convert';
import 'dart:io';

import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../freigabe.dart';
import 'codeausnahme.dart';
import 'elemente.dart';
import 'formeln.dart';
import 'formular.dart';
import 'kurs.dart';
import 'lokale_datei.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'zeilenvergleich.dart';
import 'schreibdatensatz.dart';
import 'formular_transport.dart';

/// A checked entry of the call, with the bytes of its files.
class _Entry {
  _Entry(this.concept, this.html, this.aliases, this.categories, this.files, this.attachments);
  final String concept;
  final String html;
  final List<String> aliases;
  final List<String> categories;
  final Map<String, List<int>> files;
  final Map<String, List<int>> attachments;
}

typedef _State = ({Formular settings, String location});

/// A single-line name as Moodle stores it (column of 255 characters).
String _name(Object? value, String what) {
  final s = value is String ? value.trim() : '';
  if (s.isEmpty || s.length > 255 || s.contains(RegExp(r'[<>\x00-\x1f]'))) {
    throw MoodleFehler('$what muss eine nicht leere Zeile ohne < und > mit höchstens 255 Zeichen sein.');
  }
  return s;
}

List<String> _names(Object? value, String what) {
  if (value == null) return const [];
  if (value is! List) throw MoodleFehler('$what muss eine Liste sein.');
  return {for (final v in value) _name(v, what)}.toList();
}

/// Plain text becomes HTML; text containing tags is HTML.
String _asHtml(String s) => RegExp(r'<[a-zA-Z/!]').hasMatch(s)
    ? s
    : s
        .split(RegExp(r'\n\s*\n'))
        .map((a) => '<p>${const HtmlEscape(HtmlEscapeMode.element).convert(a.trim()).replaceAll('\n', '<br>')}</p>')
        .join();

Future<List<_Entry>> _read(List<Map<String, Object?>> input, String? folder, String workingFolder) async {
  if (input.isEmpty) throw MoodleFehler('eintraege ist leer.');
  final source = folder == null ? null : p.join(imArbeitsordner(folder, workingFolder), 'dateien');
  Map<String, List<int>> files(Iterable<String> names, String concept) => {
    for (final n in names)
      n: () {
        if (source == null) throw MoodleFehler('„$concept" nennt Dateien, aber ordner fehlt.');
        final file = File(lokaleDatei(source, n));
        if (!file.existsSync()) throw MoodleFehler('Datei $n fehlt in $folder/dateien/.');
        return file.readAsBytesSync();
      }(),
  };

  final entries = <_Entry>[];
  final seen = <String>{};
  for (final (i, e) in input.indexed) {
    final unknown = e.keys.toSet().difference(const {'begriff', 'erklaerung', 'synonyme', 'kategorien', 'anhaenge'});
    if (unknown.isNotEmpty) throw MoodleFehler('Unbekannte Angabe in eintraege: ${unknown.join(', ')}.');
    final concept = _name(e['begriff'], 'begriff (Eintrag ${i + 1})');
    if (!seen.add(concept.toLowerCase())) {
      throw MoodleFehler('„$concept" steht doppelt im Auftrag. Nichts gesendet.');
    }
    final text = e['erklaerung'];
    if (text is! String || text.trim().isEmpty || text.trim() == '0') {
      throw MoodleFehler('„$concept": erklaerung fehlt.');
    }
    final html = _asHtml(text.replaceAll('\r\n', '\n').trim());
    if (html.contains(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]'))) {
      throw MoodleFehler('„$concept": erklaerung enthält Steuerzeichen.');
    }
    if (html_parser.parseFragment(html).querySelector('iframe') != null || html.contains('@@ELEMENT@@')) {
      throw MoodleFehler('Glossarbegriffe unterstützen keine interaktiven Elemente oder Rahmen. Nichts gesendet.');
    }
    entries.add(_Entry(
      concept,
      html,
      _names(e['synonyme'], 'synonyme von „$concept"'),
      _names(e['kategorien'], 'kategorien von „$concept"'),
      files(eingebunden(html), concept),
      files(_names(e['anhaenge'], 'anhaenge von „$concept"'), concept),
    ));
  }
  return entries;
}

/// The file in the form of Moodle's glossary export (mod/glossary/lib.php).
/// [link]: Moodle links an entry only if the entry says so too, and without the
/// tag it takes the default of the site, which is off.
String _xml(List<_Entry> entries, {required bool link}) {
  String tag(String name, String content) => '<$name>$content</$name>';
  String text(String name, String value) => tag(name, const HtmlEscape(HtmlEscapeMode.element).convert(value));
  String files(String name, Map<String, List<int>> files) => files.isEmpty
      ? ''
      : tag(name, [
          for (final f in files.entries)
            tag('FILE', text('FILENAME', f.key) + text('FILEPATH', '/') + tag('CONTENTS', base64Encode(f.value))),
        ].join());

  final body = [
    for (final e in entries)
      tag('ENTRY', [
        text('CONCEPT', e.concept),
        text('DEFINITION', e.html),
        tag('FORMAT', '1'),
        tag('USEDYNALINK', link ? '1' : '0'),
        if (e.aliases.isNotEmpty) tag('ALIASES', [for (final a in e.aliases) tag('ALIAS', text('NAME', a))].join()),
        if (e.categories.isNotEmpty)
          tag('CATEGORIES', [
            for (final c in e.categories) tag('CATEGORY', text('NAME', c) + tag('USEDYNALINK', '0')),
          ].join()),
        files('ENTRYFILES', e.files),
        files('ATTACHMENTFILES', e.attachments),
      ].join()),
  ].join('\n');
  return '<?xml version="1.0" encoding="UTF-8"?>\n'
      '${tag('GLOSSARY', tag('INFO', tag('ENTRIES', body)))}';
}

String _preview(_Entry e) => [
  'Begriff: ${e.concept}',
  if (e.aliases.isNotEmpty) 'Synonyme: ${e.aliases.join(', ')}',
  if (e.categories.isNotEmpty) 'Kategorien: ${e.categories.join(', ')}',
  e.html,
  if (e.attachments.isNotEmpty) 'Anhänge: ${e.attachments.keys.join(', ')}',
  '',
].join('\n');

/// What the result page of import.php shows: the counts and the rejected
/// concepts, as far as they are our own. Nothing else of the page leaves this
/// function. [rejected] null: cannot be assigned unambiguously.
typedef _Answer = ({int total, int imported, Set<String>? rejected});

_Answer? _answer(String page, List<_Entry> entries) {
  final tables = html_parser.parse(page).querySelectorAll('table.glossaryimportexport');
  if (tables.isEmpty) return null;
  final rows = tables.first.querySelectorAll('tr');
  if (rows.length < 2) return null;
  int? number(String? s) => int.tryParse(RegExp(r'\d+').firstMatch(s ?? '')?.group(0) ?? '');
  final total = number(rows[0].querySelectorAll('td').lastOrNull?.text);
  final cell = rows[1].querySelectorAll('td').lastOrNull;
  final imported = number(cell?.text);
  if (total == null || imported == null) return null;
  final small = cell?.querySelector('small')?.text;
  final rejectedCount = small == null ? 0 : number(small);
  final named = [
    if (tables.length > 1)
      for (final row in tables[1].querySelectorAll('tr')) row.querySelector('td')?.text.trim() ?? '',
  ];
  final own = {for (final e in entries) e.concept};
  final rejected = named.toSet();
  final clear =
      total == entries.length &&
      rejectedCount == total - imported &&
      rejected.length == named.length &&
      rejected.length == rejectedCount &&
      own.containsAll(rejected);
  return (total: total, imported: imported, rejected: clear ? rejected : null);
}

Future<String> importGlossaryEntries(
  MoodleZugang moodle,
  Freigaben approvals, {
  required int cmid,
  required String name,
  required List<Map<String, Object?>> entries,
  required String? folder,
  required String workingFolder,
}) async {
  if (cmid <= 0) throw MoodleFehler('cmid muss positiv sein.');
  final own = await _read(entries, folder, workingFolder);
  formelnPruefen({for (final e in own) e.concept: e.html});
  await codeSchranke([
    ...codeImTextBefunde({for (final e in own) e.concept: e.html}, ort: (c) => 'Erklärung „$c"'),
    ...dateienBefunde({for (final e in own) ...e.files, for (final e in own) ...e.attachments}),
  ], codeMeldung);
  Future<_State> read() async {
    final settings = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
    if (settings.modul != 'glossary') throw MoodleFehler('cmid $cmid ist kein Glossar.');
    final course = settings.kurs;
    if (course == null) throw MoodleFehler('Die Kursnummer fehlt im Einstellungsformular. Nichts gesendet.');
    return (settings: settings, location: await kursBezeichnung(moodle, course));
  }

  String? setting(_State s, String key) => wertIn(s.settings.felder, key);
  bool linked(_State s) => setting(s, 'usedynalink') == '1';
  List<int> file(_State s) => utf8.encode(_xml(own, link: linked(s)));
  var confirmed = false;
  var rejectedByMoodle = false;
  _Answer? answer;

  final result = await schreibvorgang(
    moodle,
    approvals,
    Schreibauftrag<_State>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft<_State>(genannt: name, inMoodle: (s) => s.settings.name, was: 'Glossar cmid $cmid'),
      lesen: read,
      stand: (s) => {
        'name': s.settings.name,
        'course': '${s.settings.kurs}',
        'allowduplicatedentries': setting(s, 'allowduplicatedentries') ?? '',
        'usedynalink': setting(s, 'usedynalink') ?? '',
        'visible': setting(s, 'visible') ?? '',
      },
      zielstand: (s) => {'entries': utf8.decode(file(s))},
      anfrage: (s) async {
        final duplicates = switch (setting(s, 'allowduplicatedentries')) {
          '0' => 'Begriffe, die es im Glossar schon gibt, lehnt Moodle ab.',
          '1' => 'Das Glossar erlaubt doppelte Einträge: Schon vorhandene Begriffe entstehen ein zweites Mal.',
          _ => 'Ob Moodle schon vorhandene Begriffe ablehnt, zeigt das Formular nicht.',
        };
        return FreigabeAnfrage(
          testziel: Testziel(cmids: [cmid]),
          titel: 'Begriffe in das Glossar einspielen?',
          punkte: [
            'Glossar „${s.settings.name}“ (cmid $cmid), ${s.location}: ${own.length} Begriff(e)'
                '${setting(s, 'visible') == '0' ? ' (Glossar ist verborgen)' : ''}.\n$duplicates\n'
                'Eingespielte Einträge gibt Moodle sofort frei, auch wenn „Sofort freigeben“ aus ist.'
                '${linked(s) ? ' Moodle verlinkt sie in den Texten des Kurses.' : ''}',
            for (final e in own) e.concept,
          ],
          vergleich: zeilenVergleich('', own.map(_preview).join('\n')).zeilen,
          knopf: 'Einspielen',
          ohneEntscheidung: 'wird nichts eingespielt',
        );
      },
      aktionen: (s) => [
        Schreibaktion('${own.length} Begriff(e) einspielen', () async {
          final form = await formularHolen(moodle, '/mod/glossary/import.php?id=$cmid', mitFeld: 'dest');
          final itemid = wertIn(form.felder, 'file');
          if (form.aktion.split('?').first != '/mod/glossary/import.php' ||
              wertIn(form.felder, 'id') != '$cmid' ||
              itemid == null) {
            throw MoodleFehler('Kein eindeutiges Importformular. Nichts gesendet.');
          }
          await hochladen(moodle, form, itemid, '/', 'glossar.xml', file(s));
          final fields = [...form.felder]..removeWhere((e) => e.key == 'catsincl');
          setze(fields, 'dest', 'current');
          if (own.any((e) => e.categories.isNotEmpty)) fields.add(const MapEntry('catsincl', '1'));
          setze(fields, 'submitbutton', '1');
          return () async {
            final response = await moodle.senden('/mod/glossary/import.php', fields);
            if (response.status == 403) {
              rejectedByMoodle = true;
              throw FormularAbgelehnt('Moodle hat den Import abgelehnt (HTTP 403).');
            }
            if (response.status == 200) {
              answer = _answer(response.text, own);
              // The form again: Moodle did not accept the input.
              if (answer == null &&
                  html_parser.parse(response.text).querySelector('form select[name="dest"]') != null) {
                rejectedByMoodle = true;
                throw FormularAbgelehnt('Moodle hat das Importformular nicht angenommen.');
              }
            }
            if (answer == null) {
              throw MoodleFehler('Moodle hat den Import nicht mit seinen Zahlen bestätigt (HTTP ${response.status}).');
            }
            confirmed = true;
          };
        }),
      ],
      pruefen: (_) async {
        if (rejectedByMoodle) return const Rueckprobe.antwort(nichtGeprueft: []);
        if (!confirmed) throw MoodleFehler('Kein bestätigter Schreibausgang; nicht erneut einspielen.');
        return const Rueckprobe.antwort(
          nichtGeprueft: ['Inhalt: Einträge, Kategorien, Synonyme und Dateien liest die App nicht zurück'],
        );
      },
      meldung: (s, _) {
        final a = answer;
        if (a == null) return 'Nichts eingespielt in „${s.settings.name}“ (cmid $cmid).';
        final rejected = a.rejected;
        return [
          'Angenommen: Moodle meldet ${a.imported} von ${a.total} Begriffen eingespielt in „${s.settings.name}“ (cmid $cmid).',
          if (rejected == null)
            'Welche Begriffe abgelehnt wurden, ist aus der Antwort nicht eindeutig.'
          else ...[
            for (final e in own) '„${e.concept}“: ${rejected.contains(e.concept) ? 'abgelehnt' : 'eingespielt'}',
          ],
        ].join('\n');
      },
      nachsatz: (_) => confirmed
          ? 'Nicht allein wegen verified: false erneut einspielen. Abgelehnte Begriffe prüft die Lehrkraft im Glossar.'
          : null,
    ),
  );
  return result.text;
}
