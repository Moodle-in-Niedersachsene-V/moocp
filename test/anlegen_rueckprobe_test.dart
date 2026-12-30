// aktivitaet_anlegen reads back module, course, section and visibility for every
// type (A3), without raising alarms where Moodle itself decides.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _neu = 101;

class _Doppel extends MoodleDoppel {
  _Doppel({super.basispfad}) {
    seiten['/course/modedit.php'] = (q) =>
        '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="${q['add']}">'
        '<input type="hidden" name="_qf__mod_${q['add']}_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="section" value="${q['section']}">'
        '<input type="hidden" name="add" value="${q['add']}">'
        '${q['add'] == 'label' ? '<textarea name="introeditor[text]"></textarea><input type="hidden" name="introeditor[itemid]" value="4711">' : '<input type="text" name="name" value="">'}'
        '<input type="hidden" name="visible" value="0">'
        '<input type="submit" name="submitbutton2" value="Speichern"></form>';
    formulare['/course/modedit.php'] = SeitenFormular((_, f) {
      final type = f['modulename']!.single;
      aktivitaet(_neu, type, f['name']?.single ?? 'ZZ Text', sichtbar: !forceHidden && f['visible']!.single == '1');
      if (elsewhere) inAbschnittZwei.add(_neu);
      modeditZusatz[_neu] = () => '<input type="hidden" name="visible" value="0">'
          '${type == 'label' ? '<textarea name="introeditor[text]">${f['introeditor[text]']!.single}</textarea>' : ''}';
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
  }

  bool forceHidden = false;
  bool elsewhere = false;
}

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late _Doppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = _Doppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Future<({FreigabeAnfrage anfrage, String antwort})> anlegen(String type, {String name = 'ZZ neu', bool? sichtbar}) async {
    String? folder;
    if (type == 'label') {
      folder = '${stand.arbeitsordner}/label';
      File('$folder/introeditor.html')
        ..createSync(recursive: true)
        ..writeAsStringSync('<p>ZZ Text</p>');
    }
    return stand.mitFreigabe(
        'aktivitaet_anlegen',
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 1, 'typ': type, 'name': name, 'sichtbar': ?sichtbar,
          'ordner': ?folder},
        ja: true);
  }

  Future<String> create(String type) async => (await anlegen(type, sichtbar: true)).antwort;

  for (final type in ['folder', 'label', 'subsection']) {
    test('$type as requested: verified', () async {
      expect(await create(type), contains('verified: true'));
    });
  }

  test('Moodle ignores the visibility: verified: false', () async {
    doppel.forceHidden = true;
    final answer = await create('folder');
    expect(answer, contains('verified: false'));
    expect(answer, contains('Sichtbarkeit in der Kursstruktur'));
  });

  group('verborgener Abschnitt (#875)', () {
    setUp(() {
      doppel.abschnittSichtbar = false;
      stand.freigaben.stufe = Bestaetigungen.alle;
    });

    test('ohne Angabe folgt die Aktivität dem Abschnitt, und das fragt erst auf „alle“', () async {
      final a = await anlegen('folder');
      expect(a.anfrage.ab, Bestaetigungen.alle);
      expect(a.antwort, contains('folgt dem verborgenen Abschnitt „ZZ Abschnitt"'));
      expect(a.antwort, contains('verified: true'));
      expect(doppel.aktivitaeten[_neu]!.sichtbar, isTrue);
    });

    test('Lehrermaterial wird ohne Angabe einzeln verborgen, und die Antwort sagt es', () async {
      final a = await anlegen('folder', name: 'ZZ Lösung zu Arbeitsblatt 1');
      expect(a.antwort, contains('klingt'));
      expect(a.antwort, contains('verified: true'));
      expect(doppel.aktivitaeten[_neu]!.sichtbar, isFalse);
    });

    test('sichtbar: false verbirgt immer einzeln', () async {
      final a = await anlegen('folder', sichtbar: false);
      expect(a.antwort, contains('einzeln verborgen'));
      expect(doppel.aktivitaeten[_neu]!.sichtbar, isFalse);
    });
  });

  test('sichtbarer Abschnitt, ohne Angabe: verborgen wie bisher', () async {
    stand.freigaben.stufe = Bestaetigungen.alle;
    final a = await anlegen('folder');
    expect(a.antwort, contains('verified: true'));
    expect(doppel.aktivitaeten[_neu]!.sichtbar, isFalse);
  });

}
