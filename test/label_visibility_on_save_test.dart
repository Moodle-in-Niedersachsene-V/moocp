// Moodle's form for a label in a hidden section offers only „verborgen": every save
// hides it on its own, and it would no longer appear with its section (#875).
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/formular_transport.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 102;

class _Doppel extends MoodleDoppel {
  _Doppel() {
    abschnittSichtbar = false;
    aktivitaet(_cmid, 'label', 'ZZ Text', sichtbar: true);
    modeditZusatz[_cmid] = () => '<textarea name="introeditor[text]">ZZ</textarea>'
        '<select name="visible"><option value="0" selected>Verborgen</option></select>'
        '<input type="submit" name="submitbutton2" value="Speichern">';
    formulare['/course/modedit.php'] = SeitenFormular(
        (_, _) => aktivitaet(_cmid, 'label', 'ZZ Text', sichtbar: false),
        ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
    schreibdienste['core_courseformat_update_course'] = (args) {
      actions.add('${args['action']} ${args['ids']}');
      aktivitaet(_cmid, 'label', 'ZZ Text', sichtbar: true);
      return <String, Object?>{};
    };
  }
  final actions = <String>[];
}

void main() {
  late _Doppel moodle;
  late SchreibPruefstand stand;

  setUp(() async {
    moodle = _Doppel();
    stand = await SchreibPruefstand.starten(moodle);
  });
  tearDown(() => stand.stoppen());

  Future<void> save() async {
    final f = await formularHolen(stand.zugang, '/course/modedit.php?update=$_cmid');
    await absenden(stand.zugang, f, aendert: const {'introeditor[text]'});
  }

  test('a label that follows its hidden section still follows it after saving', () async {
    await save();
    expect(moodle.actions, ['cm_show [$_cmid]']);
    expect(moodle.aktivitaeten[_cmid]!.sichtbar, isTrue);
  });

  test('a label hidden on its own stays hidden', () async {
    moodle.aktivitaet(_cmid, 'label', 'ZZ Text', sichtbar: false);
    await save();
    expect(moodle.actions, isEmpty);
  });
}
