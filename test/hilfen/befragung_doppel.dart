// Die Handler von mod_questionnaire („Befragung") für das [MoodleDoppel]:
// Fragenübersicht, Bearbeitungsformular, Löschbestätigung, Speichern und der
// Dienst zum Umsortieren, so wie mod_questionnaire 5.3.3 sie zeigt (gemessen).
import 'dart:convert';

import 'moodle_doppel.dart';

const befragungCmid = 201;
const befragungName = 'ZZ Befragung';

/// Eine Frage, wie Moodle sie speichert: die Felder ihres Formulars.
class ZzFrage {
  ZzFrage(this.id, this.typ, {this.felder = const {}, this.bedingung, this.mitBedingungsFeldern = false});
  final int id;
  final int typ;
  Map<String, String> felder;

  /// Text der Abhängigkeit in der Übersicht, oder null.
  String? bedingung;
  bool mitBedingungsFeldern;
  bool get seitenumbruch => typ == 99;
}

const _seite = '/mod/questionnaire/questions.php';

class BefragungDoppel extends MoodleDoppel {
  final fragen = <ZzFrage>[];

  /// Fragen, zu denen es Antworten gibt.
  final antworten = <int>{};

  /// Wie das Einstellungsformular: „1" sperrt den Antworttyp (nur anonym).
  String gesperrtAnonym = '0';

  /// Fragen, deren Bedingte beim Löschen mitgenannt werden.
  final abhaengige = <int, String>{};

  /// Ersetzt die Löschbestätigung (etwa durch eine unlesbare Seite).
  String? bestaetigungErsatz;
  /// Läuft nach jedem Löschen (etwa: inzwischen antwortet jemand).
  void Function()? nachLoeschen;

  /// Räumt wie Moodle nach dem Umsortieren Umbrüche am Ende weg.
  bool raeumtUmbrueche = false;

  /// Form fields Moodle drops on saving.
  final verliert = <String>{};

  int _naechste = 100;

  /// Die Felder, mit denen das Anlege-Formular abgesendet wurde.
  final angelegt = <Map<String, String>>[];

  static String _zeile(String name, String steuer) =>
      '<div id="fitem_id_$name" class="row fitem"><div class="felement">$steuer</div></div>';

  static String _neuFormular() => '<form class="mform" method="post" action="modedit.php">'
      '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
      '<input type="hidden" name="modulename" value="questionnaire">'
      '<input type="hidden" name="_qf__mod_questionnaire_mod_form" value="1">'
      '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
      '<input type="hidden" name="section" value="0"><input type="hidden" name="add" value="questionnaire">'
      '<input type="text" name="name" value="">'
      '${_zeile('respondenttype', '<select name="respondenttype"><option value="fullname" selected>Vollständiger Name</option>'
          '<option value="anonymous">Anonym</option></select>')}'
      '${_zeile('removeafter', '<select name="removeafter"><option value="0" selected>Nie</option><option value="1">1</option></select>')}'
      '${_zeile('create', '<input type="radio" name="create" value="new-0" checked><input type="radio" name="create" value="public-7">')}'
      '<input type="hidden" name="visible" value="0">'
      '<input type="submit" name="submitbutton2" value="Speichern"></form>';

  BefragungDoppel({super.basispfad}) {
    seiten['/course/modedit.php'] = (_) => _neuFormular();
    formulare['/course/modedit.php'] = SeitenFormular(
      (_, f) => angelegt.add({for (final e in f.entries) e.key: e.value.last}),
      ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}',
    );
    aktivitaet(befragungCmid, 'questionnaire', befragungName);
    modeditZusatz[befragungCmid] =
        () => '<input type="hidden" name="cannotchangerespondenttype" value="$gesperrtAnonym">';
    seiten[_seite] = _zeige;
    formulare[_seite] = SeitenFormular(_speichern, ziel: (_) => '$_seite?id=$befragungCmid');
    schreibdienste['mod_questionnaire_question_reorder'] = (a) {
      final neu = '${a['itemorder']}'.split(',').map(int.parse).toList();
      fragen.sort((x, y) => neu.indexOf(x.id).compareTo(neu.indexOf(y.id)));
      while (raeumtUmbrueche && fragen.last.seitenumbruch) {
        fragen.removeLast();
      }
      return {'warnings': '', 'reload': false};
    };
    fragen.addAll([
      ZzFrage(1, 1, felder: {'name': 'q1', 'required': 'y', 'content': '<p>ZZ Ja oder nein?</p>'}),
      ZzFrage(2, 4, felder: {'name': 'q2', 'required': 'n', 'content': '<p>ZZ Wahl eins</p>', 'allchoices': 'Rot\nBlau'}),
      ZzFrage(3, 100, felder: {'name': '', 'content': '<p>ZZ Zwischentext</p>'}),
    ]);
  }

  ZzFrage frage(int id) => fragen.firstWhere((f) => f.id == id);

  String _zeige(Map<String, String> q) {
    switch (q['action']) {
      case 'question':
        return _formular(q['qid'] == null ? null : frage(int.parse(q['qid']!)), int.tryParse(q['typeid'] ?? ''));
      case 'confirmdelquestion':
        return bestaetigungErsatz ?? _bestaetigung(frage(int.parse(q['qid']!)));
    }
    return _uebersicht();
  }

  String _uebersicht() {
    final zeilen = [
      for (final f in fragen)
        '<li data-question-id="${f.id}" data-name="x" class="'
            '${f.seitenumbruch ? 'qn-pagebreak-row' : 'qn-manage-row${f.bedingung == null ? '' : ' qn-indent'}'}">'
            '<div class="qn-label">[x]</div>'
            '${f.bedingung == null ? '' : '<div class="qn-dependency">${f.bedingung}</div>'}</li>',
    ].join();
    return '<div class="mod_questionnaire_question_manager">'
        '<div id="questionnaire-questionlist"><ul data-region="question-list">$zeilen</ul></div>'
        '<div id="questionnaire-recyclebin"><ul><li data-question-id="999" class="qn-recyclebin-row"></li></ul></div>'
        '</div>';
  }

  static String _esc(String s) => const HtmlEscape().convert(s);

  String _formular(ZzFrage? f, int? typ) {
    final t = f?.typ ?? typ!;
    final w = f?.felder ?? const <String, String>{};
    String eingabe(String n, String v, {String art = 'text'}) => '<input type="$art" name="$n" value="${_esc(v)}">';
    final pflicht = t == 100
        ? ''
        : '<input type="radio" name="required" value="y"${w['required'] == 'y' ? ' checked' : ''}>'
            '<input type="radio" name="required" value="n"${w['required'] == 'y' ? '' : ' checked'}>';
    final text = w['content'] ?? '';
    return '<form class="mform" method="post" action="questions.php">'
        '${eingabe('sesskey', MoodleDoppel.sesskey, art: 'hidden')}'
        '${eingabe('id', '$befragungCmid', art: 'hidden')}'
        '${eingabe('qid', '${f?.id ?? 0}', art: 'hidden')}'
        '${eingabe('sid', '1', art: 'hidden')}'
        '${eingabe('typeid', '$t', art: 'hidden')}'
        '${eingabe('action', 'question', art: 'hidden')}'
        '${eingabe('_qf__mod_questionnaire_edit_question_form', '1', art: 'hidden')}'
        // Empty for questions from before plugin version 2018110103 (NULL).
        '${eingabe('extradata', w['extradata'] ?? '', art: 'hidden')}'
        '${eingabe('name', w['name'] ?? '')}$pflicht'
        '${eingabe('length', w['length'] ?? (t == 8 ? '5' : '0'))}'
        '${eingabe('precise', w['precise'] ?? '0')}'
        '<textarea name="content[text]">${_esc(text)}</textarea>'
        '${eingabe('content[format]', '1', art: 'hidden')}'
        '${eingabe('content[itemid]', '4711', art: 'hidden')}'
        '${const {4, 5, 6, 8}.contains(t) ? '<textarea name="allchoices">${_esc(w['allchoices'] ?? '')}</textarea>' : ''}'
        '${t == 8 ? '<textarea name="allnameddegrees">${_esc(w['allnameddegrees'] ?? '')}</textarea>' : ''}'
        '<input type="submit" name="submitbutton" value="Speichern">'
        '<input type="submit" name="makecopy" value="Kopie">'
        '<input type="submit" name="cancel" value="Abbrechen">'
        '</form>';
  }

  String _bestaetigung(ZzFrage f) => '<div role="alertdialog"><div class="warning centerpara">'
      '<p>Wirklich in den Löschbereich verschieben?</p>'
      '${antworten.contains(f.id) ? '<p>Dies wird auch die 1 Antwort(en) löschen.</p>' : ''}'
      '</div><div class="qn-container">Position ${fragen.indexOf(f) + 1}</div>'
      '${abhaengige[f.id] == null ? '' : '<div class="warning">Abhängigkeiten werden entfernt.</div>'
          '<div class="qn-container"><div>${abhaengige[f.id]}</div></div>'}'
      '<form method="post" action="$basis$_seite"><input type="hidden" name="id" value="$befragungCmid">'
      '<input type="hidden" name="delq" value="${f.id}"></form></div>';

  void _speichern(Map<String, String> query, Map<String, List<String>> felder) {
    String? v(String n) => felder[n]?.last;
    if (v('delq') case final id?) {
      fragen.removeWhere((f) => f.id == int.parse(id));
      nachLoeschen?.call();
      return;
    }
    if (v('addqbutton') != null) {
      fragen.add(ZzFrage(_naechste++, 99));
      return;
    }
    final werte = {
      for (final n in ['name', 'required', 'length', 'precise', 'allchoices', 'allnameddegrees'])
        if (v(n) != null && !verliert.contains(n)) n: v(n)!,
      'content': v('content[text]')!,
      // PARAM_INT: saving turns the empty value into 0.
      'extradata': '${int.tryParse(v('extradata') ?? '') ?? 0}',
    };
    final qid = int.parse(v('qid')!);
    if (qid == 0) {
      fragen.add(ZzFrage(_naechste++, int.parse(v('typeid')!), felder: werte));
    } else {
      frage(qid).felder = werte;
    }
  }
}
