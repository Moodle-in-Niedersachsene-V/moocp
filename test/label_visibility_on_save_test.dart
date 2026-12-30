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
      if (refuseShow) return <String, Object?>{};
      aktivitaet(_cmid, 'label', 'ZZ Text', sichtbar: true);
      return <String, Object?>{};
    };
  }
  final actions = <String>[];
  bool refuseShow = false;
}

void main() {
  late _Doppel moodle;
  late SchreibPruefstand stand;

  setUp(() async {
    moodle = _Doppel();
    stand = await SchreibPruefstand.starten(moodle);
  });
  tearDown(() => stand.stoppen());

  Future<Formular> save() async {
    final f = await formularHolen(stand.zugang, '/course/modedit.php?update=$_cmid');
    await absenden(stand.zugang, f, aendert: const {'introeditor[text]'});
    return f;
  }

  test('a label that follows its hidden section still follows it after saving', () async {
    await save();
    expect(moodle.actions, ['cm_show [$_cmid]']);
    expect(moodle.aktivitaeten[_cmid]!.sichtbar, isTrue);
  });

  test('a lost visibility is reported instead of thrown: the form is stored', () async {
    moodle.refuseShow = true;
    expect((await save()).visibilityLost, contains('einzeln verborgen'));
  });

  test('a failed read before saving counts as not sent', () async {
    final f = await formularHolen(stand.zugang, '/course/modedit.php?update=$_cmid');
    moodle.lesenScheitert.add('core_courseformat_get_state');
    await expectLater(absenden(stand.zugang, f, aendert: const {'introeditor[text]'}),
        throwsA(isA<FormularAbgelehnt>()));
    expect(moodle.schreibversuche, isEmpty);
  });

  test('a label hidden on its own stays hidden', () async {
    moodle.aktivitaet(_cmid, 'label', 'ZZ Text', sichtbar: false);
    await save();
    expect(moodle.actions, isEmpty);
  });
}
