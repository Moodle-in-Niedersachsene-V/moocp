// Described activities (E50, #674): a setting nobody has checked stays
// changeable if it is a switch, a number or a time, and says so; of choice
// lists and free texts only the label leaves the app. Locked settings stay
// unchanged on existing activities and can still be chosen when creating.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _seite = 101;
const _wiki = 102;

String _zeile(String id, String typ, String inhalt) =>
    '<div class="row fitem" id="fitem_id_$id"><label class="col-form-label">ZZ Feld $id</label>'
    '<div class="felement" data-fieldtype="$typ">$inhalt</div></div>';

String _wahl(String name, String wert, Map<String, String> optionen) =>
    _zeile(name, 'select', '<select name="$name">'
        '${[for (final o in optionen.entries) '<option value="${o.key}"${o.key == wert ? ' selected' : ''}>${o.value}</option>'].join()}</select>');

void main() {
  late MoodleDoppel doppel;
  late SchreibPruefstand stand;
  var schalter = '0', zahl = '3';
  Map<String, List<String>>? gesendet;

  setUp(() async {
    schalter = '0';
    zahl = '3';
    gesendet = null;
    doppel = MoodleDoppel()
      ..aktivitaet(_seite, 'page', 'ZZ Seite')
      ..aktivitaet(_wiki, 'wiki', 'ZZ Wiki');
    doppel.modeditZusatz[_seite] = () => [
          _wahl('neuwahl', '7', const {'7': 'Erika Mustermann', '8': 'ZZ Andere'}),
          _zeile('neutext', 'text', '<input type="text" name="neutext" value="ZZ Gruss Erika">'),
          '<fieldset><legend>ZZ Feld neuradio</legend>'
              '${_zeile('neuradio', 'radio', '<label><input type="radio" name="neuradio" value="1" checked>Erika Radio</label>')}'
              '</fieldset>',
          _zeile('neueditor', 'editor', '<textarea name="neueditor[text]">ZZ Verdeckt</textarea>'),
          _zeile('neuschalter', 'advcheckbox', '<input type="hidden" name="neuschalter" value="0">'
              '<input type="checkbox" name="neuschalter" value="1"${schalter == '1' ? ' checked' : ''}>'),
          _zeile('neuzahl', 'float', '<input type="number" name="neuzahl" value="$zahl">'),
        ].join();
    doppel.modeditZusatz[_wiki] = () =>
        _wahl('wikimode', 'collaborative', const {'collaborative': 'Gemeinsam', 'individual': 'Persönlich'}) +
        _wahl('groupmode', '0', const {'0': 'Keine Gruppen', '1': 'Getrennte Gruppen'}) +
        _wahl('groupingid', '0', const {'0': 'Keine', '5': 'ZZ Gruppierung'});
    doppel.formulare['/course/modedit.php'] = SeitenFormular((_, f) {
      gesendet = f;
      schalter = f['neuschalter']?.last ?? schalter;
      zahl = f['neuzahl']?.last ?? zahl;
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Future<String> lesen([int cmid = _seite]) => stand.ohneFreigabe('aktivitaet_lesen', {'cmid': cmid});

  String abgelegt() => Directory(stand.arbeitsordner)
      .listSync(recursive: true)
      .whereType<File>()
      .map((f) => utf8.decode(f.readAsBytesSync(), allowMalformed: true))
      .join('\n');

  Map<String, Object?> aufruf(Map<String, Object?> einstellungen, [int cmid = _seite]) =>
      {'ordner': 'cm-$cmid', 'einstellungen': einstellungen};

  test('Lesen: unbeschriebene Auswahl und Freitexte nur mit Beschriftung, Schalter und Zahlen mit Wert', () async {
    final antwort = await lesen();
    final alles = [antwort, abgelegt(), for (final art in Art.values) ...stand.zeilen(art)].join('\n');
    for (final k in const ['neuwahl', 'neutext', 'neuradio', 'neueditor']) {
      expect(alles, contains('ZZ Feld $k'));
    }
    expect(alles, isNot(matches(RegExp('Erika|ZZ Andere|ZZ Verdeckt'))));
    final werte = {
      for (final e in jsonDecode(File('${stand.arbeitsordner}/cm-$_seite/einstellungen.json').readAsStringSync()) as List)
        e['schluessel']: e['wert'],
    };
    expect(werte['neuschalter'], 'nein');
    expect(werte['neuzahl'], '3');
  });

  test('unbeschriebener Schalter: änderbar, Freigabe und Antwort sagen „Wirkung nicht geprüft“', () async {
    await lesen();
    final a = await stand.mitFreigabe('aendern', aufruf({'neuschalter': 'ja', 'neuzahl': '5'}), ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('Wirkung nicht geprüft'));
    expect(a.antwort, allOf(contains('verified: true'), contains('Wirkung nicht geprüft')), reason: a.antwort);
    expect([schalter, zahl], ['1', '5']);
    // What nobody has checked goes back to Moodle as the fresh form had it.
    expect(gesendet!['neuwahl'], ['7']);
    expect(gesendet!['neutext'], ['ZZ Gruss Erika']);
    expect(gesendet!['neueditor[text]'], ['ZZ Verdeckt']);
  });

  test('unbeschriebene Auswahl oder Freitext: abgelehnt mit dem Ort in Moodle, ohne Freigabe', () async {
    await lesen();
    for (final k in const ['neuwahl', 'neutext', 'neuradio']) {
      final a = await stand.ohneFreigabe('aendern', aufruf({k: '8'}));
      expect(a, allOf(contains('ZZ Feld $k'), contains('/course/modedit.php?update=$_seite'),
          isNot(matches(RegExp('Erika|ZZ Andere')))));
    }
    expect(gesendet, isNull);
  });

  test('gesperrte Einstellung: beim Ändern mit Grund und Ort abgelehnt', () async {
    await lesen(_wiki);
    final a = await stand.ohneFreigabe('aendern', aufruf({'wikimode': 'individual'}, _wiki));
    expect(a, allOf(contains('Nur beim Anlegen'), contains('/course/modedit.php?update=$_wiki')));
    expect(gesendet, isNull);
  });

  test('wirkt auf Personen: die Freigabe sagt die Folge in einem Satz, dieselbe nur einmal', () async {
    await lesen(_wiki);
    final a = await stand.mitFreigabe(
        'aendern', aufruf({'groupmode': 'Getrennte Gruppen', 'groupingid': 'ZZ Gruppierung'}, _wiki), ja: false);
    expect(a.anfrage.punkte.where((p) => p.startsWith('Wirkung: ')),
        ['Wirkung: Ändert, wer wessen Beiträge in der Aktivität sieht.']);
  });
}
