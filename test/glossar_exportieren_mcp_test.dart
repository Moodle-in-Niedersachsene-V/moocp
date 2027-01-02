// glossar_exportieren (#554, E29 item 15) through MCP: the app alone reads the
// export. All names are invented. Whatever must not leave the app carries
// [_secret] or is the name of a participant.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:xml/xml.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 40;
const _name = 'ZZ Glossar';
const _export = '/pluginfile.php/71/mod_glossary/export/0/0/export.xml';
const _secret = 'DO NOT DISCLOSE';
const _args = {'cmid': _cmid, 'name': _name};

late MoodleDoppel _moodle;
late SchreibPruefstand _stand;

String _tag(String name, String value) => '<$name>${const HtmlEscape(HtmlEscapeMode.element).convert(value)}</$name>';

/// An entry as glossary_generate_export_file writes it.
String _entry(
  String concept, {
  String definition = '<p>ZZ Text</p>',
  String teacher = '1',
  String format = '1',
  String alias = 'ZZ Synonym',
  String category = 'ZZ Kategorie',
  String file = 'zz-skizze.png',
  String folder = '/',
  String license = 'unknown',
  String tag = 'zz-schlagwort',
  String more = '',
}) =>
    '<ENTRY>${_tag('CONCEPT', concept)}${_tag('DEFINITION', definition)}${_tag('FORMAT', format)}'
    '<DEFINITIONTRUST>0</DEFINITIONTRUST><USEDYNALINK>1</USEDYNALINK><CASESENSITIVE>0</CASESENSITIVE>'
    '<FULLMATCH>1</FULLMATCH>${_tag('TEACHERENTRY', teacher)}'
    '<ALIASES><ALIAS>${_tag('NAME', alias)}</ALIAS></ALIASES>'
    '<CATEGORIES><CATEGORY>${_tag('NAME', category)}<USEDYNALINK>1</USEDYNALINK></CATEGORY></CATEGORIES>'
    '<ENTRYFILES><FILE>${_tag('FILENAME', file)}${_tag('FILEPATH', folder)}'
    '<CONTENTS>${base64Encode([1, 2, 3])}</CONTENTS>${_tag('FILEAUTHOR', 'Erika Mustermann')}'
    '${_tag('FILELICENSE', license)}${_tag('FILEOWNER', _secret)}</FILE></ENTRYFILES>'
    '<TAGS>${_tag('TAG', tag)}</TAGS>$more</ENTRY>';

String _glossary(List<String> entries, {String name = _name}) =>
    '<?xml version="1.0" encoding="UTF-8"?>\n<GLOSSARY><INFO>${_tag('NAME', name)}'
    '${_tag('INTRO', '<p>$_secret</p>')}<INTROFORMAT>1</INTROFORMAT>'
    '<ALLOWDUPLICATEDENTRIES>0</ALLOWDUPLICATEDENTRIES><DISPLAYFORMAT>dictionary</DISPLAYFORMAT>'
    '<ENTBYPAGE>10</ENTBYPAGE><INTROFILES><FILE>${_tag('FILEAUTHOR', 'Erika Mustermann')}</FILE></INTROFILES>'
    '<ENTRIES>${entries.join('\n')}</ENTRIES></INFO></GLOSSARY>';

void _exports(List<String> entries) => _moodle.seiten[_export] = (_) => _glossary(entries);

Iterable<File> _files(String folder) =>
    Directory(folder).existsSync() ? Directory(folder).listSync(recursive: true).whereType<File>() : const [];

/// The exported files, without the list of operations.
List<File> get _stored => [
  for (final f in _files(_stand.sicherungsOrdnerMbz))
    if (!f.path.contains('vorgaenge.json')) f,
];

/// Nothing of the entries and no name reached anything the AI can read.
void _expectNothingLeaked(String answer, [List<String> more = const []]) {
  final readable = [
    answer,
    for (final e in _stand.protokoll.eintraege) e.text,
    for (final f in _files(_stand.arbeitsordner)) '${f.path} ${latin1.decode(f.readAsBytesSync())}',
  ].join('\n').toLowerCase();
  for (final s in [_secret, 'Erika', 'Mustermann', 'zz-skizze', 'ZZ Text', 'ZZ Synonym', 'zz-schlagwort', ...more]) {
    expect(readable, isNot(contains(s.toLowerCase())), reason: s);
  }
}

Future<String> _run() async => (await _stand.mitFreigabe('glossar_exportieren', _args, ja: true)).antwort;

void main() {
  setUp(() async {
    _moodle = MoodleDoppel(basispfad: '/schule')
      ..aktivitaet(_cmid, 'glossary', _name)
      ..modeditKontext[_cmid] = '71'
      ..teilnehmende = ['Erika Mustermann', 'Yusuf Özgür'];
    _stand = await SchreibPruefstand.starten(_moodle);
    await _stand.ohneFreigabe('status', {});
  });
  tearDown(() => _stand.stoppen());

  test('a teaching template: the file holds the named fields only, nothing of it leaves the app', () async {
    _exports([
      _entry('ZZ Ohm & Volt', license: 'ZZ_intern', more: _tag('AUTHORNAME', _secret)),
      _entry('ZZ Zweiter', definition: '<p>a &lt; b</p>'),
    ]);
    final a = await _stand.mitFreigabe('glossar_exportieren', {..._args, 'ziel_ordner': 'Vorlagen'}, ja: true);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.anfrage.punkte.join('\n'), allOf(contains(_name), contains('ZZ Testkurs'), contains('keine Datei')));

    final file = _stored.single;
    final text = file.readAsStringSync();
    for (final s in [_secret, 'Erika', 'FILEAUTHOR', 'FILEOWNER', 'AUTHORNAME', 'INTROFILES']) {
      expect(text, isNot(contains(s)), reason: s);
    }
    final xml = XmlDocument.parse(text);
    final info = xml.rootElement.findElements('INFO').single;
    expect(info.findElements('NAME').single.innerText, _name);
    expect(info.findElements('DISPLAYFORMAT').single.innerText, 'dictionary');
    final entries = xml.findAllElements('ENTRY').toList();
    String value(XmlElement e, String name) => e.findAllElements(name).first.innerText;
    expect([for (final e in entries) value(e, 'CONCEPT')], ['ZZ Ohm & Volt', 'ZZ Zweiter']);
    expect(value(entries[1], 'DEFINITION'), '<p>a &lt; b</p>');
    expect(value(entries[0], 'FULLMATCH'), '1');
    expect(value(entries[0], 'ALIAS'), 'ZZ Synonym');
    expect(entries[0].findAllElements('CATEGORY').single.findElements('NAME').single.innerText, 'ZZ Kategorie');
    expect(value(entries[0], 'TAG'), 'zz-schlagwort');
    final image = entries[0].findElements('ENTRYFILES').single;
    expect(image.findAllElements('FILENAME').single.innerText, 'zz-skizze.png');
    // The site's own license, which Moodle would otherwise lose without a word.
    expect(image.findAllElements('FILELICENSE').single.innerText, 'ZZ_intern');
    expect(base64Decode(image.findAllElements('CONTENTS').single.innerText), [1, 2, 3]);

    final fileName = 'Vorlagen/${file.uri.pathSegments.last}';
    // Two in the entries' files, one in an entry.
    expect(
      a.antwort,
      allOf(contains(fileName), contains('2 Einträge'), contains('2 Bilder'), contains('verified: true'),
          contains('3 Felder')),
    );
    _expectNothingLeaked(a.antwort, ['ZZ Ohm', 'AUTHORNAME', 'FILEOWNER']);

    // Name and checksum make the file the app's own (E29).
    final operation =
        (jsonDecode(File('${_stand.sicherungsOrdnerMbz}/vorgaenge.json').readAsStringSync()) as List).single as Map;
    expect(operation['datei'], fileName);
    expect(operation['pruefsumme'], '${sha256.convert(file.readAsBytesSync())}');
    expect(operation['verified'], isTrue);
    expect(await _stand.ohneFreigabe('sicherung_status', {}), contains('Glossar-Export cmid $_cmid'));
  });

  test('an entry not created by a teacher: no file, only counts and positions', () async {
    _exports([_entry('ZZ Eins'), _entry('ZZ Zwei', teacher: '0'), _entry('ZZ Drei')]);
    final answer = await _run();
    expect(answer, allOf(contains('Keine Datei: 1 von 3'), contains('nicht von einer Lehrkraft angelegt: Eintrag 2.')));
    expect(_stored, isEmpty);
    _expectNothingLeaked(answer, ['ZZ Zwei']);
  });

  test('a participant name in any checked field holds the entry back', () async {
    for (final (field, entry) in [
      ('concept', _entry('Satz von Mustermann')),
      ('definition', _entry('ZZ A', definition: '<p>Idee: &Ouml;zg&uuml;r</p>')),
      ('alias', _entry('ZZ A', alias: 'Erikas Regel, Erika')),
      ('category', _entry('ZZ A', category: 'Gruppe Yusuf')),
      ('tag', _entry('ZZ A', tag: 'erika')),
      ('file name', _entry('ZZ A', file: 'foto_mustermann.png')),
      ('folder', _entry('ZZ A', folder: '/Yusuf/')),
      ('license', _entry('ZZ A', license: 'mustermann_lizenz')),
    ]) {
      _exports([_entry('ZZ Eins'), entry]);
      final answer = await _run();
      expect(answer, allOf(contains('Keine Datei: 1 von 2'), contains('bei einer Datei: Eintrag 2.')), reason: field);
      expect(_stored, isEmpty, reason: field);
      _expectNothingLeaked(answer, ['Yusuf', 'zg&uuml;r']);
    }
  });

  test('HTML markup is no name, but everything else in the HTML is checked', () async {
    _moodle.teilnehmende = ['Anna B.', 'Li Lang', 'Jo Alt'];
    _exports([
      _entry('ZZ Eins',
          definition: '<p lang="de"><b>fett</b></p><UL><li>Punkt</li></UL><img src="zz.png" alt="Skizze" />'),
    ]);
    expect(await _run(), contains('verified: true'));
    expect(_stored.single.readAsStringSync(), contains('lang="de"'));

    for (final html in [
      '<p>B</p>',
      '<li>Lang</li>',
      '<img src="zz.png" alt="Li" />',
      '<b title="Anna">fett</b>',
      '<a href="zz.html" title="Projekt: Alt = Redaktion">Verweis</a>',
      '<a href="https://example.org/li.html">Verweis</a>',
      '<p lang="Anna">Text</p>',
      '<!-- Jo --><p>Text</p>',
      '<p Anna>Text</p>',
      '<anna>Text</anna>',
    ]) {
      _exports([_entry('ZZ Eins', definition: html)]);
      expect(await _run(), contains('bei einer Datei: Eintrag 1.'), reason: html);
      expect(_stored, hasLength(1), reason: html);
    }
  });

  test('a participant name in the name of the glossary: no file', () async {
    _moodle.seiten[_export] = (_) => _glossary([_entry('ZZ Eins')], name: 'Glossar von Erika');
    final answer = await _run();
    expect(answer, allOf(contains('Keine Datei'), contains('Name des Glossars'), isNot(contains('0 von 1'))));
    expect(_stored, isEmpty);
    _expectNothingLeaked(answer, ['ZZ Eins']);
  });

  test('participants not readable: the app does not even request the export', () async {
    _exports([_entry('ZZ Eins')]);
    _moodle.teilnehmende = null;
    final answer = await _run();
    expect(answer, allOf(contains('Keine Datei'), contains('nicht sicher lesen')));
    expect([for (final r in _moodle.lesezugriffe) r.was], isNot(contains(_export)));
    expect(_stored, isEmpty);
  });

  test('declined: neither participants nor entries are requested', () async {
    _exports([_entry('ZZ Eins')]);
    final a = await _stand.mitFreigabe('glossar_exportieren', _args, ja: false);
    expect(a.antwort, contains('Nicht exportiert'));
    expect([for (final r in _moodle.lesezugriffe) r.was], isNot(anyOf(contains(_export), contains('/user/index.php'))));
    expect(_stored, isEmpty);
  });

  test('an unexpected export: no file, and the message holds nothing of it', () async {
    final whole = _glossary([_entry('ZZ Eins')]);
    for (final (what, export, expected) in [
      ('a page', '<p>$_secret</p>', 'liefert den Export nicht'),
      ('cut off', whole.substring(0, whole.indexOf('<FULLMATCH>')), 'erwarteten Aufbau'),
      ('text in a number field', _glossary([_entry('ZZ Eins'), _entry('ZZ Zwei', format: _secret)]), '(Eintrag 2)'),
      ('a field twice', _glossary([_entry('ZZ Eins', more: _tag('CONCEPT', _secret))]), '(Eintrag 1)'),
      ('no entries', _glossary([]), 'keine freigegebenen Einträge'),
    ]) {
      _moodle.seiten[_export] = (_) => export;
      final answer = await _run();
      expect(answer, allOf(contains('Keine Datei'), contains(expected)), reason: what);
      expect(_stored, isEmpty, reason: what);
      _expectNothingLeaked(answer);
    }
  });
}
