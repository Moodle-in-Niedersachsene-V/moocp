// datenbank_lesen and datenbank_aendern over MCP against the Moodle double
// (#658). The app never reads entries. What can destroy contents of learners
// only happens in a database the app created hidden in this session.
import 'package:moocp/moodle/zeilenvergleich.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/database_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

void main() {
  for (final basispfad in werkzeugBasispfade) {
    group(unterBasispfad(basispfad), () => _cases(basispfad));
  }
}

void _cases(String basispfad) {
  late DatabaseDoppel moodle;
  late SchreibPruefstand stand;

  setUp(() async {
    moodle = DatabaseDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(moodle);
  });
  tearDown(() async {
    // Never entries, views, imports, exports or presets (A1).
    expect(moodle.lesezugriffe.map((l) => '$l').join('\n'), isNot(matches(r'mod/data/(view|edit|export|import|preset)')));
    await stand.stoppen();
  });

  /// As if aktivitaet_anlegen had created the database, hidden.
  void created() => stand.zugang.selbstAngelegt.add(databaseCmid);

  Map<String, Object?> order(List<Map<String, Object?>> actions) =>
      {'cmid': databaseCmid, 'name': databaseName, 'aktionen': actions};

  Future<String> change(List<Map<String, Object?>> actions) async =>
      (await stand.mitFreigabe('datenbank_aendern', order(actions), ja: true)).antwort;

  Future<String> refused(List<Map<String, Object?>> actions) =>
      stand.ohneFreigabe('datenbank_aendern', order(actions));

  Future<String> read() => stand.ohneFreigabe('datenbank_lesen', {'cmid': databaseCmid});

  test('reading names fields, options, sorting, templates and the offered types', () async {
    moodle.templates['singletemplate'] = '<p>ZZ Eigen [[Titel]]</p>';
    moodle.templates['jstemplate'] = 'zzGeheim();';
    final answer = await read();
    expect(
        answer,
        allOf([
          contains('1. [id 1] text „Titel", Pflicht'),
          contains('2. [id 2] menu „Art"'),
          contains('optionen: ["Alt","Neu"]'),
          contains('Sortiert nach Zeitpunkt des Eintrags, aufsteigend.'),
          contains('--- Vorlage einzel\n<p>ZZ Eigen [[Titel]]</p>'),
          contains('--- Vorlage css (nur lesen): leer'),
          contains('Feldtypen dieser Instanz: checkbox, menu, picture, text, textarea'),
          isNot(contains('zzGeheim')),
        ]),
        reason: answer);
  });

  test('fields, the entry template and the sorting in an empty database, read back', () async {
    moodle.fields.clear();
    created();
    // Filling a database just created asks on „alle" only: no approval here.
    final answer = await refused([
          {'art': 'feld_neu', 'typ': 'text', 'name': 'Werkzeug', 'beschreibung': 'Name', 'pflicht': true},
          {'art': 'feld_neu', 'typ': 'menu', 'name': 'Zustand', 'optionen': ['gut', 'defekt']},
          {'art': 'feld_neu', 'typ': 'textarea', 'name': 'Notiz', 'parameter': {'param3': '8'}},
          {'art': 'vorlage_speichern', 'vorlage': 'eingabe', 'text': '<p>[[Werkzeug]]</p>\n<p>[[Zustand]]</p><p>[[Notiz]]</p>'},
          {'art': 'sortierung', 'feld': 'Werkzeug'},
    ]);
    expect(answer, contains('verified: true'), reason: answer);
    expect([for (final f in moodle.fields) (f.type, f.name, f.required)],
        [('text', 'Werkzeug', true), ('menu', 'Zustand', false), ('textarea', 'Notiz', false)]);
    expect(moodle.fields[1].params['param1'], 'gut\ndefekt');
    expect(moodle.fields[2].params, containsPair('param3', '8'));
    expect(moodle.sort, moodle.fields.first.id);
    expect(moodle.templates['addtemplate'], contains('[[Zustand]]'));
    // Only the template named is sent, never a reset of all or a setting.
    expect(moodle.sent.single.keys, unorderedEquals(['mode', 'sesskey', 'addtemplate']));
  });

  test('renaming keeps the parameters and says what happens to the templates', () async {
    moodle.templates['singletemplate'] = '<p>[[Art]]</p>';
    final r = await stand.mitFreigabe('datenbank_aendern',
        order([{'art': 'feld_aendern', 'feld': 'Art', 'name': 'Sorte', 'optionen': ['Neu', 'Alt', 'Mehr']}]), ja: true);
    expect(r.antwort, contains('verified: true'), reason: r.antwort);
    expect(r.anfrage.ab, Bestaetigungen.mittel);
    expect(r.anfrage.punkte.join('\n'), contains('Moodle ersetzt [[Art]] in den Vorlagen'));
    expect(moodle.field(2).params['param1'], 'Neu\nAlt\nMehr');
    expect(moodle.templates['singletemplate'], '<p>[[Sorte]]</p>');
  });

  test('deleting a field and removing options is refused in a database the app did not create', () async {
    for (final action in <Map<String, Object?>>[
      {'art': 'feld_loeschen', 'feld': 1},
      {'art': 'feld_aendern', 'feld': 2, 'optionen': ['Neu']},
    ]) {
      final answer = await refused([action]);
      expect(answer, allOf(contains('Abgebrochen, nichts geändert'), contains('/mod/data/field.php?id=501')),
          reason: answer);
    }
    expect(moodle.schreibversuche, isEmpty);
  });

  test('shown meanwhile or visible: no longer untouched', () async {
    created();
    stand.zugang.gezeigt.add(databaseCmid);
    expect(await refused([{'art': 'feld_loeschen', 'feld': 1}]), contains('Abgebrochen, nichts geändert'));
    stand.zugang.gezeigt.clear();
    moodle.aktivitaet(databaseCmid, 'data', databaseName, sichtbar: true);
    expect(await refused([{'art': 'feld_loeschen', 'feld': 1}]), contains('Abgebrochen, nichts geändert'));
  });

  test('a database created hidden: deleting and removing asks on every level and is read back', () async {
    created();
    final r = await stand.mitFreigabe(
        'datenbank_aendern',
        order([
          {'art': 'feld_loeschen', 'feld': 1},
          {'art': 'feld_aendern', 'feld': 2, 'optionen': ['Neu']},
        ]),
        ja: true);
    expect(r.anfrage.ab, Bestaetigungen.keine);
    expect(r.anfrage.punkte.join('\n'), allOf(contains('beim letzten Feld alle Einträge'), contains('Alt')));
    expect(r.antwort, contains('verified: true'), reason: r.antwort);
    expect([for (final f in moodle.fields) f.name], ['Art']);
  });

  test('a tag twice in the entry template is refused, an unknown tag only named', () async {
    final twice = await refused([
      {'art': 'vorlage_speichern', 'vorlage': 'eingabe', 'text': '<p>[[Titel]] [[titel]]</p>'}
    ]);
    expect(twice, contains('mehrfach'), reason: twice);
    expect(moodle.schreibversuche, isEmpty);
    final answer = await change([
      {'art': 'vorlage_speichern', 'vorlage': 'liste', 'text': '<p>[[Titel]] [[Titel#id]] [[Nichts]]</p>'}
    ]);
    expect(answer, allOf(contains('verified: true'), contains('„Nichts" gibt es nicht')), reason: answer);
  });

  test('code, CSS, JavaScript, unknown types and parameters are refused before anything is written', () async {
    for (final (action, sentence) in <(Map<String, Object?>, String)>[
      ({'art': 'vorlage_speichern', 'vorlage': 'einzel', 'text': '<p onclick="x()">a</p>'}, 'Code'),
      ({'art': 'vorlage_speichern', 'vorlage': 'einzel', 'text': '<img src="https://bild.example/a.png">'}, 'Bilder'),
      ({'art': 'vorlage_speichern', 'vorlage': 'css', 'text': 'a {}'}, 'CSS'),
      ({'art': 'vorlage_speichern', 'vorlage': 'js', 'text': 'x()'}, 'JavaScript'),
      ({'art': 'vorlage_zuruecksetzen', 'vorlage': 'alle'}, 'vorlage ist eine von'),
      ({'art': 'feld_neu', 'typ': 'latlong', 'name': 'Ort'}, 'bietet die Instanz nicht an'),
      ({'art': 'feld_neu', 'typ': 'menu', 'name': 'Leer'}, 'braucht optionen'),
      ({'art': 'feld_neu', 'typ': 'text', 'name': 'titel'}, 'gibt es schon'),
      ({'art': 'feld_aendern', 'feld': 1, 'beschreibung': '<img src=x onerror=a()>'}, 'Code'),
      ({'art': 'feld_aendern', 'feld': 1, 'name': '<img src=x onerror=a()>'}, 'Code'),
      ({'art': 'feld_neu', 'typ': 'text', 'name': '<script>a()</script>'}, 'Code'),
      ({'art': 'feld_aendern', 'feld': 1, 'parameter': {'param9': '1'}}, 'param9'),
      ({'art': 'feld_aendern', 'feld': 9, 'name': 'a'}, 'gibt es nicht'),
    ]) {
      final answer = await refused([action]);
      expect(answer, contains(sentence), reason: answer);
    }
    expect(moodle.schreibversuche, isEmpty);
  });

  test('the approval compares old and new template; a missing required field is named', () async {
    moodle.templates['addtemplate'] = '<p>[[Titel]]</p>';
    final r = await stand.mitFreigabe('datenbank_aendern',
        order([{'art': 'vorlage_speichern', 'vorlage': 'eingabe', 'text': '<p>[[Art]]</p>'}]), ja: true);
    expect([for (final z in r.anfrage.vergleich) (z.art, z.text)],
        [(ZeilenArt.weg, '<p>[[Titel]]</p>'), (ZeilenArt.neu, '<p>[[Art]]</p>')]);
    expect(r.anfrage.punkte.join('\n'), contains('Pflichtfeld „Titel" fehlt'));
    expect(r.antwort, contains('verified: true'), reason: r.antwort);
  });

  test('resetting one page: header and footer go with the list, read back', () async {
    moodle.templates.addAll({'listtemplate': 'eigen', 'listtemplateheader': 'kopf', 'singletemplate': 'bleibt'});
    final r = await stand.mitFreigabe(
        'datenbank_aendern', order([{'art': 'vorlage_zuruecksetzen', 'vorlage': 'liste'}]), ja: true);
    expect(r.anfrage.punkte.join('\n'), allOf(contains('Liste samt Kopf und Fuß'), contains('gehen verloren')));
    expect(r.antwort, contains('verified: true'), reason: r.antwort);
    expect(moodle.templates, {'singletemplate': 'bleibt'});
    expect(moodle.sent.single, {'mode': 'listtemplate', 'sesskey': 'sk23', 'defaultform': '1'});
  });

  test('a success that changes nothing is not verified, also for a reset', () async {
    moodle.templates['singletemplate'] = 'eigen';
    moodle.schreibenOhneWirkung = true;
    final answer = await change([{'art': 'vorlage_zuruecksetzen', 'vorlage': 'einzel'}]);
    expect(answer, contains('verified: false'), reason: answer);
  });
}
