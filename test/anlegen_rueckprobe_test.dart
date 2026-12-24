// aktivitaet_anlegen reads back module, course, section and visibility for every
// type (A3), without raising alarms where Moodle itself decides.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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

  Future<String> create(String type) async {
    String? folder;
    if (type == 'label') {
      folder = '${stand.arbeitsordner}/label';
      File('$folder/introeditor.html')
        ..createSync(recursive: true)
        ..writeAsStringSync('<p>ZZ Text</p>');
    }
    final result = await stand.mitFreigabe(
        'aktivitaet_anlegen',
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 1, 'typ': type, 'name': 'ZZ neu', 'sichtbar': true,
          'ordner': ?folder},
        ja: true);
    return result.antwort;
  }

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

  test('the activity lands in another section: verified: false', () async {
    doppel.elsewhere = true;
    final answer = await create('folder');
    expect(answer, contains('verified: false'));
    expect(answer, contains('Abschnitt in der Kursstruktur'));
  });

  test('in a hidden section Moodle hides the activity: no alarm', () async {
    doppel
      ..abschnittSichtbar = false
      ..forceHidden = true;
    expect(await create('folder'), contains('verified: true'));
  });
}
