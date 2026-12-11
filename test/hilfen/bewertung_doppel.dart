// Die Handler der erweiterten Bewertung einer Aufgabe für das [MoodleDoppel]
// (Vorbild: board_doppel.dart): das Bearbeitungsformular der Aufgabe mit der
// Methode, die Verwaltungsseite und das Definitionsformular der Rubrik.
//
// Die Aufgabe ist nicht über [aktivitaet] angemeldet: Ihr Bearbeitungsformular
// braucht die Methode, die das allgemeine Formular des Doppels nicht kennt.
import 'dart:convert';

import 'moodle_doppel.dart';

const aufgabeCmid = 104;
const aufgabeName = 'ZZ Aufgabe';

typedef Stufe = ({String id, String text, String punkte});
typedef Kriterium = ({String id, String text, List<Stufe> stufen});

class BewertungDoppel extends MoodleDoppel {
  static const _formular = '/grade/grading/form/rubric/edit.php';
  static const verwaltung = '/grade/grading/manage.php';
  static const definition = _formular;
  static const aufgabenformular = '/course/modedit.php';

  /// Ob Moodle in Link und Formularziel die ganze Adresse nennt, wie in
  /// Wirklichkeit, oder den Pfad ab der Wurzel des Rechners (mit Basispfad).
  final bool ganzeAdressen;

  String name = aufgabeName;
  String methode = 'rubric';
  /// Wenn gesetzt, rendert das Aufgabenformular `advancedgradingmethod_submissions`
  /// als echtes `<select>` statt als verstecktes Feld.
  Map<String, String>? methodenOptionen;
  String rasterName = 'ZZ Raster';
  String beschreibung = '';
  bool vorschau = true;

  /// Optionaler HTML-Block für die Fehlermeldung bei abgelehntem Speichern.
  String? ablehnenFehlerHtml;

  final kriterien = <Kriterium>[
    (id: '12', text: 'ZZ Aufbau', stufen: [(id: '30', text: 'fehlt', punkte: '0'), (id: '31', text: 'gut', punkte: '2')]),
  ];
  int _naechste = 100;

  /// Moodle verwirft beim Speichern still die Beschreibung des Rasters.
  bool verwirftBeschreibung = false;

  BewertungDoppel({super.basispfad, bool? ganzeAdressen}) : ganzeAdressen = ganzeAdressen ?? basispfad.isEmpty {
    seiten[aufgabenformular] = (_) {
      const maske = HtmlEscape(HtmlEscapeMode.attribute);
      final methodeFeld = methodenOptionen == null
          ? _eingaben({'advancedgradingmethod_submissions': methode})
          : '<select name="advancedgradingmethod_submissions">'
              '${[
                for (final e in methodenOptionen!.entries)
                  '<option value="${maske.convert(e.key)}"${e.key == methode ? ' selected="selected"' : ''}>'
                      '${const HtmlEscape().convert(e.value)}</option>'
              ].join()}</select>';
      return '<form class="mform" method="post" action="${_adresse(aufgabenformular)}">'
          '${_eingaben({
            'sesskey': MoodleDoppel.sesskey,
            'modulename': 'assign',
            '_qf__mod_assign_mod_form': '1',
            'course': '${MoodleDoppel.kurs}',
            'update': '$aufgabeCmid',
            'name': name,
          })}$methodeFeld</form>';
    };
    seiten[verwaltung] =
        (_) => '<div id="region-main"><a href="${_adresse('$_formular?areaid=424')}">Definition bearbeiten</a></div>';
    seiten[definition] = (_) => _raster();
    // rubric/edit.php (Moodle 4.5) leitet nach jedem Speichern um; was es nicht
    // annimmt, beantwortet es mit dem Definitionsformular samt Meldung.
    formulare[definition] = SeitenFormular((_, felder) => _speichern(felder),
        abgelehnt: (_) => _raster(fehlerHtml: ablehnenFehlerHtml ?? '<span class="error">ZZ abgelehnt</span>'));
  }

  String _adresse(String moodlePfad) => ganzeAdressen ? '$basis$moodlePfad' : '$basispfad$moodlePfad';

  String _eingaben(Map<String, String> felder) {
    const maske = HtmlEscape(HtmlEscapeMode.attribute);
    return [
      for (final e in felder.entries) '<input type="hidden" name="${maske.convert(e.key)}" value="${maske.convert(e.value)}">'
    ].join();
  }

  String _raster({String? fehlerHtml}) {
    const maske = HtmlEscape();
    String feld(String n, String wert) => '<textarea name="$n">${maske.convert(wert)}</textarea>';
    return '<form class="mform" method="post" action="${_adresse('$_formular?areaid=424')}">'
        '${_eingaben({'sesskey': MoodleDoppel.sesskey, '_qf__gradingform_rubric_editrubric': '1', 'areaid': '424'})}'
        '${fehlerHtml ?? ''}'
        '${feld('name', rasterName)}${feld('description_editor[text]', beschreibung)}'
        '${[
          for (final (i, k) in kriterien.indexed) ...[
            _eingaben({'rubric[criteria][${k.id}][sortorder]': '${i + 1}'}),
            feld('rubric[criteria][${k.id}][description]', k.text),
            for (final s in k.stufen) ...[
              feld('rubric[criteria][${k.id}][levels][${s.id}][definition]', s.text),
              feld('rubric[criteria][${k.id}][levels][${s.id}][score]', s.punkte),
            ],
          ],
        ].join()}'
        '<input type="checkbox" id="vorschau" name="rubric[options][alwaysshowdefinition]" value="1"'
        '${vorschau ? ' checked="checked"' : ''}><label for="vorschau">Vorschau auf die Rubrik</label>'
        '<input type="submit" name="saverubric" value="Speichern"></form>';
  }

  void _speichern(Map<String, List<String>> felder) {
    final muster = RegExp(r'^rubric\[criteria\]\[([^\]]+)\](?:\[levels\]\[([^\]]+)\])?\[([a-z]+)\]$');
    final neu = <String, ({Map<String, String> werte, Map<String, Map<String, String>> stufen})>{};
    for (final e in felder.entries) {
      final x = muster.firstMatch(e.key);
      if (x == null) continue;
      final k = neu.putIfAbsent(x[1]!, () => (werte: {}, stufen: {}));
      (x[2] == null ? k.werte : k.stufen.putIfAbsent(x[2]!, () => {}))[x[3]!] = e.value.last;
    }
    String id(String alt) => alt.startsWith('NEWID') ? '${_naechste++}' : alt;
    final sortiert = neu.entries.toList()
      ..sort((a, b) => int.parse(a.value.werte['sortorder']!).compareTo(int.parse(b.value.werte['sortorder']!)));
    kriterien
      ..clear()
      ..addAll([
        for (final k in sortiert)
          (
            id: id(k.key),
            text: k.value.werte['description']!,
            stufen: [
              for (final s in k.value.stufen.entries) (id: id(s.key), text: s.value['definition']!, punkte: s.value['score']!)
            ],
          )
      ]);
    rasterName = felder['name']!.last;
    if (!verwirftBeschreibung) beschreibung = felder['description_editor[text]']!.last;
    vorschau = felder.containsKey('rubric[options][alwaysshowdefinition]');
  }

  /// Ändert den Text eines Kriteriums, auch „von Hand" während einer Freigabe.
  void kriteriumAendern(String id, String text) {
    final i = kriterien.indexWhere((k) => k.id == id);
    kriterien[i] = (id: id, text: text, stufen: kriterien[i].stufen);
  }
}
