// Das Bearbeitungsformular einer Seite mit Voraussetzungen für das
// [MoodleDoppel]: das Feld `availabilityconditionsjson` und, wie Moodle es in
// die Seite schreibt, der Aufruf `M.core_availability.form.init` mit dem
// Angebot (Gruppen, Gruppierungen, Bewertungen, Abschluss, Profilfelder, eine
// Art aus einem Plugin).
import 'dart:convert';

import 'moodle_doppel.dart';

const seiteCmid = 101;
const seiteName = 'ZZ Seite';

class VoraussetzungenDoppel extends MoodleDoppel {
  /// Der gespeicherte Baum (Text des Feldes); leer = keine Voraussetzungen.
  String voraussetzungen = '';

  /// Was die Seite als Angebot nennt.
  Map<String, Object?> angebot = {
    'completion': [
      'availability_completion',
      true,
      [
        [
          {'id': -1, 'name': 'Die vorige Aktivität', 'completiongradeitemnumber': -1},
          {'id': 102, 'name': 'ZZ Blatt', 'completiongradeitemnumber': null},
        ],
      ],
      '0',
    ],
    'date': ['availability_date', true, ['<span></span>', 1700000000], '0'],
    'grade': [
      'availability_grade',
      true,
      [
        [
          {'id': 31, 'name': 'ZZ Test'},
        ],
      ],
      '0',
    ],
    'group': [
      'availability_group',
      true,
      [
        [
          {'id': 1, 'name': 'ZZ Gruppe A', 'visibility': 0},
          {'id': 2, 'name': 'ZZ Gruppe B', 'visibility': 0},
        ],
      ],
      '0',
    ],
    'grouping': [
      'availability_grouping',
      true,
      [
        [
          {'id': 10, 'name': 'ZZ Gruppierung'},
        ],
      ],
      '0',
    ],
    'profile': [
      'availability_profile',
      true,
      [
        [
          {'field': 'email', 'display': 'E-Mail-Adresse'},
        ],
        [
          {'field': 'klasse', 'display': 'Klasse'},
        ],
      ],
      '0',
    ],
    'zusatz': ['availability_zusatz', true, [], '0'],
  };

  /// Moodle speichert, ändert aber den Baum (etwa ein anderer Inhalt als gesendet).
  String Function(String gesendet)? speichertAnders;

  VoraussetzungenDoppel({super.basispfad}) {
    aktivitaet(seiteCmid, 'page', seiteName);
    aktivitaet(102, 'page', 'ZZ Blatt');
    modeditZusatz[seiteCmid] = () =>
        '<textarea name="availabilityconditionsjson" id="id_availabilityconditionsjson" class="d-none">'
        '${const HtmlEscape().convert(voraussetzungen)}</textarea>'
        '<script>Y.use("moodle-core_availability-form",function() {M.core_availability.form.init(${jsonEncode(angebot)});});</script>';
    formulare['/course/modedit.php'] = SeitenFormular((_, f) {
      final gesendet = f['availabilityconditionsjson']!.single;
      voraussetzungen = speichertAnders?.call(gesendet) ?? gesendet;
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
  }
}
