// Gruppen- und Gruppierungsnamen in Aktivitätsformularen: aktivitaet_lesen,
// die Dateien im Arbeitsordner und aendern zeigen der KI bei einem Namensteil
// von Teilnehmenden nur die Nummer (#569).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/formular.dart';
import 'package:moocp/moodle/formular_schreiben.dart';
import 'package:path/path.dart' as p;

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _seite = 101;
const _wahl = 104;

void main() {
  late MoodleDoppel doppel;
  late SchreibPruefstand stand;
  var gruppierung = '0';
  var limit = '3';

  String zeile(String label, String inhalt) =>
      '<div class="fitem row" id="fitem_id_$label"><label class="col-form-label">$label</label>'
      '<div class="felement" data-fieldtype="select">$inhalt</div></div>';
  String option(String wert, String name) =>
      '<option value="$wert" ${gruppierung == wert ? 'selected' : ''}>$name</option>';
  String gruppierungen() => zeile('groupingid',
      '<select name="groupingid">${option('0', 'Keine')}${option('10', 'ZZ Muster')}${option('11', 'ZZ Alt')}</select>');

  setUp(() async {
    gruppierung = '0';
    limit = '3';
    doppel = MoodleDoppel()
      ..aktivitaet(_seite, 'page', 'ZZ Seite')
      ..aktivitaet(_wahl, 'choicegroup', 'ZZ Wahl')
      ..teilnehmende = ['Erika Muster'];
    doppel.modeditZusatz[_seite] = gruppierungen;
    doppel.modeditZusatz[_wahl] = () => '${gruppierungen()}'
        '<input type="hidden" name="serializedselectedgroups" value=";41;42">'
        '<input type="hidden" name="group_41_limit" value="$limit"><input type="hidden" name="group_42_limit" value="3">'
        '<select name="availableGroups" multiple><option value="41">ZZ Erika</option><option value="42">ZZ Blau (2)</option></select>';
    doppel.formulare['/course/modedit.php'] = SeitenFormular((_, f) {
      gruppierung = f['groupingid']?.single ?? gruppierung;
      limit = f['group_41_limit']?.single ?? limit;
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Future<(String, String)> lesen(int cmid) async {
    final text = await stand.ohneFreigabe('aktivitaet_lesen', {'cmid': cmid});
    final ordner = RegExp(r'Ordner: (.+)').firstMatch(text)!.group(1)!.trim();
    final dateien = [
      for (final f in Directory(ordner).listSync(recursive: true).whereType<File>())
        if (p.extension(f.path) != '.png') f.readAsStringSync(),
    ].join('\n');
    return (text, dateien);
  }

  test('Antwort und Arbeitsordner nennen bei einem Treffer nur die Nummer', () async {
    gruppierung = '10';
    final (text, dateien) = await lesen(_seite);
    expect(text, contains('groupingid: Gruppierung Nr. 10 (Name zurückgehalten)'));
    expect(text, isNot(contains('(Name zurückgehalten) (Nr. 10)')));
    expect(dateien, contains('ZZ Alt'));
    expect('$text$dateien', isNot(matches(RegExp('ZZ Muster|Erika'))));
  });

  test('Gruppenwahl: Gruppenlimits zeigen bei einem Treffer nur die Nummer', () async {
    final (text, dateien) = await lesen(_wahl);
    expect(text, contains('Gruppe Nr. 41 (Name zurückgehalten): 3 · ZZ Blau (2): 3'));
    expect('$text$dateien', isNot(matches(RegExp('ZZ Muster|ZZ Erika|Erika'))));
  });

  test('Teilnehmende nicht lesbar: alle Namen zurückgehalten', () async {
    doppel.teilnehmende = null;
    final (text, dateien) = await lesen(_wahl);
    expect('$text$dateien', isNot(matches(RegExp('ZZ Muster|ZZ Alt|ZZ Erika|ZZ Blau'))));
  });

  test('Ein Kurs ohne Gruppierungen und Gruppen liest keine Teilnehmenden', () async {
    doppel.modeditZusatz[_seite] = () => '';
    await lesen(_seite);
    expect(doppel.lesezugriffe.map((z) => z.was), isNot(contains('/user/index.php')));
  });

  test('aendern mit der Nummer einer zurückgehaltenen Gruppierung: verified', () async {
    await lesen(_seite);
    final a = await stand.mitFreigabe(
        'aendern', {'ordner': 'cm-$_seite', 'einstellungen': {'groupingid': '10'}}, ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(a.antwort, isNot(contains('ZZ Muster')));
    expect(gruppierung, '10');
  });

  test('aendern mit dem echten Namen (von der Lehrkraft genannt) setzt die Gruppierung', () async {
    await lesen(_seite);
    final a = await stand.mitFreigabe(
        'aendern', {'ordner': 'cm-$_seite', 'einstellungen': {'groupingid': 'ZZ Muster'}}, ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(gruppierung, '10');
  });

  test('gruppenlimits nach echtem Gruppennamen; die Antwort bleibt ohne ihn', () async {
    await lesen(_wahl);
    final a = await stand.mitFreigabe(
        'aendern', {'ordner': 'cm-$_wahl', 'einstellungen': {'gruppenlimits': {'ZZ Erika': 5}}}, ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(a.antwort, isNot(contains('Erika')));
    expect(limit, '5');
  });

  test('die Rückfrage zu einer fehlenden Gruppierung nennt keine Treffer', () async {
    await lesen(_seite);
    final a = await stand.ohneFreigabe(
        'aendern', {'ordner': 'cm-$_seite', 'einstellungen': {'groupingid': 'ZZ Fehlt'}});
    expect(a, contains('Gruppierung Nr. 10 (Name zurückgehalten), ZZ Alt'));
    expect(a, isNot(contains('ZZ Muster')));
  });

  test('nachgeladene Felder halten Treffer ebenso zurück', () async {
    gruppierung = '10';
    doppel.modeditZusatz[_seite] =
        () => '${gruppierungen()}<input type="hidden" name="repeats" value="1"><input type="submit" name="mehr" value="+">';
    doppel.formulare['/course/modedit.php'] = SeitenFormular((_, _) {}, zeigtSeite: true);
    doppel.seiten['/course/modedit.php'] = (_) => '<form class="mform" method="post" action="${doppel.basis}/course/modedit.php">'
        '${gruppierungen()}<input type="hidden" name="repeats" value="2"></form>';
    final form = await formularHolen(stand.zugang, '/course/modedit.php?update=$_seite');
    final neu = await requestMoreFields(stand.zugang, form,
        button: 'mehr', counter: 'repeats', atLeast: 2, onUnclear: () => '');
    expect(einstellungenLesen(neu.form).map((e) => e.wert).join(' '), 'Gruppierung Nr. 10 (Name zurückgehalten)');
  });

  test('die gespeicherte Formularkopie behält an Gruppenoptionen keine weiteren Attribute', () async {
    doppel.modeditZusatz[_seite] = () => zeile('groupingid', '<select name="groupingid">'
        '<option value="10" title="ZZ Muster" label="ZZ Muster" data-name="ZZ Muster" class="x" selected>ZZ Muster</option>'
        '<option value="11" title="Erika">ZZ Alt</option></select>');
    final (_, dateien) = await lesen(_seite);
    expect(dateien, contains('class="x"'));
    expect(dateien, isNot(matches(RegExp('ZZ Muster|Erika'))));
  });

  test('keine Teilnehmendennamen im Protokoll', () async {
    await lesen(_wahl);
    expect(stand.protokoll.eintraege.map((e) => e.text).join('\n'), isNot(matches(RegExp('Erika|Muster(?!mann)'))));
  });
}
