// Das Bearbeitungsformular einer Seite mit Voraussetzungen für das
// [MoodleDoppel]: das Feld `availabilityconditionsjson` und, wie Moodle es in
// die Seite schreibt, der Aufruf `M.core_availability.form.init` mit dem
// Angebot (Gruppen, Gruppierungen, Bewertungen, Abschluss, Profilfelder, eine
// Art aus einem Plugin).
import 'dart:convert';

import 'moodle_doppel.dart';

const seiteCmid = 101;
const seiteName = 'ZZ Seite';
const forumCmid = 103;
const wahlCmid = 104;
const aufgabeCmid = 105;
const abschnittId = 1;
const abschnittName = 'ZZ Abschnitt';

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

  /// Weitere Einstellung jedes Aktivitätsformulars und die Gruppenauswahl der
  /// Gruppenwahl; [speichernVerliert] lässt Moodle beides beim Speichern leeren.
  String weitere = 'ZZ Wert';
  String gruppenwahl = 'ZZ;1';
  bool speichernVerliert = false;

  String _voraussetzungsfeld() =>
      '<div class="fitem row d-none" id="fitem_id_availabilityconditionsjson">'
      '<label class="col-form-label">Voraussetzungen als JSON</label><div class="felement" data-fieldtype="textarea">'
      '<textarea name="availabilityconditionsjson" id="id_availabilityconditionsjson" class="d-none">'
      '${const HtmlEscape().convert(voraussetzungen)}</textarea></div></div>'
      '<script>Y.use("moodle-core_availability-form",function() {M.core_availability.form.init(${jsonEncode(angebot)});});</script>';

  /// Die Textseite zählt `revision` bei jedem Speichern hoch; die Aufgabe
  /// bekommt für ihren Dateibereich bei jedem Laden eine neue Entwurfsnummer.
  int revision = 1;
  int _entwurf = 1000;

  void _speichern(Map<String, List<String>> f) {
    revision++;
    final gesendet = f['availabilityconditionsjson']!.single;
    voraussetzungen = speichertAnders?.call(gesendet) ?? gesendet;
    if (speichernVerliert) {
      weitere = '';
      gruppenwahl = '';
    }
  }

  VoraussetzungenDoppel({super.basispfad}) {
    aktivitaet(seiteCmid, 'page', seiteName);
    aktivitaet(102, 'page', 'ZZ Blatt');
    aktivitaet(forumCmid, 'forum', 'ZZ Forum');
    aktivitaet(wahlCmid, 'choicegroup', 'ZZ Wahl');
    aktivitaet(aufgabeCmid, 'assign', 'ZZ Aufgabe');
    for (final cmid in [seiteCmid, forumCmid]) {
      modeditZusatz[cmid] = () => '<input type="hidden" name="weitere" value="$weitere">${_voraussetzungsfeld()}';
    }
    modeditZusatz[seiteCmid] = () => '<input type="hidden" name="weitere" value="$weitere">'
        '<input type="hidden" name="revision" value="$revision">${_voraussetzungsfeld()}';
    modeditZusatz[aufgabeCmid] = () {
      final itemid = ++_entwurf;
      return '<input type="hidden" name="introattachments" value="$itemid">'
          '<script>M.form_filemanager.init(Y, {"target":"id_introattachments","itemid":$itemid,"list":[]});</script>'
          '${_voraussetzungsfeld()}';
    };
    modeditZusatz[wahlCmid] = () => '<input type="hidden" name="serializedselectedgroups" value="$gruppenwahl">'
        '${_voraussetzungsfeld()}';
    formulare['/course/modedit.php'] =
        SeitenFormular((_, f) => _speichern(f), ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
    seiten['/course/editsection.php'] = (_) =>
        '<form class="mform" method="post" action="$basis/course/editsection.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}"><input type="hidden" name="id" value="$abschnittId">'
        '<input type="hidden" name="_qf__editsection_form" value="1">${_voraussetzungsfeld()}</form>';
    formulare['/course/editsection.php'] =
        SeitenFormular((_, f) => _speichern(f), ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
  }
}
