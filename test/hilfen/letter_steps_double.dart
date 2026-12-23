// The letter steps form for [MoodleDoppel], built like
// grade/edit/letter/edit_form.php (MOODLE_501_STABLE): gradeletter[i] and
// gradeboundary[i] per step, gradeentrycount and the checkbox override.
// Course 12 has context 55, which the section page names in M.cfg.contextid.
import 'moodle_doppel.dart';

const letterContext = '55';
const letterPath = '/grade/edit/letter/index.php';

class LetterStepsDouble extends MoodleDoppel {
  LetterStepsDouble({super.basispfad}) {
    seiten['/course/editsection.php'] = (_) => '';
    seiten[letterPath] = (_) => _formular();
    formulare[letterPath] = SeitenFormular(_speichern,
        ziel: (q) => '$letterPath?id=${q['id']}', abgelehnt: (_) => _formular());
  }

  /// Site default: boundary -> step.
  final standard = {90.0: 'A', 50.0: 'B', 0.0: 'F'};

  /// Own steps of the course; empty means it uses the default.
  final eigene = <double, String>{};

  /// Moodle reports success but saves nothing.
  bool ohneWirkung = false;

  /// Fields of the last save.
  Map<String, List<String>> gesendet = {};

  Map<double, String> get wirksam => eigene.isEmpty ? standard : eigene;

  void _speichern(Map<String, String> query, Map<String, List<String>> f) {
    gesendet = f;
    if (ohneWirkung) return;
    eigene.clear();
    if (!f.containsKey('override')) return;
    final zahl = int.parse(f['gradeentrycount']!.single);
    for (var i = 0; i < zahl; i++) {
      final stufe = f['gradeletter[$i]']!.single;
      if (stufe.isNotEmpty) eigene[double.parse(f['gradeboundary[$i]']!.single)] = stufe;
    }
  }

  String _formular() {
    final grenzen = wirksam.keys.toList()..sort((a, b) => b.compareTo(a));
    String feld(String name, String wert) => '<input type="text" name="$name" value="$wert">';
    return '<div id="region-main"><form action="$basis$letterPath?id=$letterContext&amp;edit=1" method="post">'
        '<input type="hidden" name="id" value="$letterContext">'
        '<input type="hidden" name="gradeentrycount" value="${grenzen.length}">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="_qf__edit_letter_form" value="1">'
        '<input type="hidden" name="mform_isexpanded_id_gradeletters" value="1">'
        '<input type="checkbox" name="override" value="1"${eigene.isEmpty ? '' : ' checked="checked"'}>'
        '${[
          for (final (i, g) in grenzen.indexed)
            '${feld('gradeletter[$i]', wirksam[g]!)}${feld('gradeboundary[$i]', g.toStringAsFixed(2).replaceAll('.', ','))}',
        ].join()}'
        '<input type="submit" name="gradeentryadd" value="3 Felder hinzufügen">'
        '<input type="submit" name="submitbutton" value="Änderungen speichern">'
        '<input type="submit" name="cancel" value="Abbrechen"></form></div>';
  }
}
