// Die Gruppenseiten für das [MoodleDoppel]: im Testkurs die Gruppierung
// [altName] mit der Gruppe [gruppeC]; die Gruppe [gruppeA] liegt in keiner.
import 'moodle_doppel.dart';

const altId = 10;
const altName = 'ZZ Alt';
const gruppeA = 'ZZ Gruppe A';
const gruppeC = 'ZZ Gruppe C';

class GruppierungDoppel extends MoodleDoppel {
  final gruppen = <int, String>{1: gruppeA, 2: gruppeC};
  final gruppierungen = <int, ({String name, Set<int> gruppen})>{
    altId: (name: altName, gruppen: {2}),
  };
  int _naechste = 20;

  /// Eine abgelehnte Gruppierung oder Gruppe zeigt nur eine allgemeine Meldung
  /// statt des Formulars mit dem Fehler am Feld.
  bool ablehnungOhneFormular = false;

  GruppierungDoppel({super.basispfad}) {
    const kurs = MoodleDoppel.kurs;
    seiten['/group/groupings.php'] = (_) => [
          for (final id in gruppierungen.keys)
            '<a href="$basis/group/grouping.php?id=$id">x</a><a href="$basis/group/assign.php?id=$id">y</a>'
        ].join();
    seiten['/group/grouping.php'] = (q) {
      final id = int.tryParse(q['id'] ?? '');
      return _anlegen('grouping', id ?? 0, id == null ? '' : gruppierungen[id]!.name);
    };
    formulare['/group/grouping.php'] =
        SeitenFormular((_, f) => gruppierungAnlegen(f['name']!.single), abgelehnt: (_) => _abgelehnt('grouping'));
    seiten['/group/group.php'] = (_) => _anlegen('group', 0, '');
    formulare['/group/group.php'] = SeitenFormular((_, f) => gruppen[_naechste++] = f['name']!.single,
        ziel: (_) => '/group/index.php?id=$kurs', abgelehnt: (_) => _abgelehnt('group'));
    seiten['/group/assign.php'] = (q) {
      final drin = gruppierungen[int.parse(q['id']!)]!.gruppen;
      String auswahl(String name, Iterable<int> ids) =>
          '<select name="$name" multiple>${[for (final g in ids) '<option value="$g." title="${gruppen[g]}">${gruppen[g]}</option>'].join()}</select>';
      return '<form id="assignform" method="post" action="">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '${auswahl('removeselect[]', drin)}${auswahl('addselect[]', gruppen.keys.where((g) => !drin.contains(g)))}'
          '<input name="add" type="submit" value="Hinzufügen"><input name="remove" type="submit" value="Entfernen"></form>';
    };
    // assign.php leitet nach dem Zuordnen nicht um, sondern zeigt die Seite neu.
    formulare['/group/assign.php'] = SeitenFormular(
        (q, f) => gruppierungen[int.parse(q['id']!)]!.gruppen.addAll(f['addselect[]']!.map((v) => int.parse(v.replaceAll('.', '')))),
        zeigtSeite: true);
  }

  /// Legt eine Gruppierung an, auch „von Hand" während einer Freigabe.
  void gruppierungAnlegen(String name) => gruppierungen[_naechste++] = (name: name, gruppen: {});

  void gruppierungUmbenennen(int id, String name) => gruppierungen[id] = (name: name, gruppen: gruppierungen[id]!.gruppen);

  /// Die Namen der Gruppen der Gruppierung [name].
  List<String> gruppenIn(String name) =>
      [for (final g in gruppierungen.values.singleWhere((g) => g.name == name).gruppen) gruppen[g]!];

  /// Wie moodleform eine Ablehnung zeigt: dasselbe Formular, der Fehler am Feld.
  String _abgelehnt(String art) => ablehnungOhneFormular
      ? '<div class="alert alert-danger">ZZ abgelehnt</div>'
      : _anlegen(art, 0, '', fehler: 'ZZ abgelehnt');

  String _anlegen(String art, int id, String name, {String? fehler}) =>
      '<form class="mform" method="post" action="$basis/group/$art.php?courseid=${MoodleDoppel.kurs}">'
      '<input type="hidden" name="_qf__${art}_form" value="1">'
      '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
      '<input type="hidden" name="id" value="$id"><input type="hidden" name="courseid" value="${MoodleDoppel.kurs}">'
      '<input type="text" name="name" value="$name">'
      '${fehler == null ? '' : '<div class="form-control-feedback invalid-feedback" id="id_error_name">$fehler</div>'}'
      '<input type="submit" name="submitbutton" value="Speichern"></form>';
}
