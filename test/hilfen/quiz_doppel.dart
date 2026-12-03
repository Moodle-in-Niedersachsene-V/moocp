// Die Handler von mod_quiz für das [MoodleDoppel]: ein Test (cmid [testCmid]) im
// Testkurs mit zwei Fragen auf zwei Seiten und einem Testabschnitt.
import 'moodle_doppel.dart';

const testCmid = 103;
const testName = 'ZZ Test';
const testAbschnitt = 5;

typedef QuizPlatz = ({int id, int frage, String name, double punkte, int seite});

class QuizDoppel extends MoodleDoppel {
  /// Die Plätze in der Reihenfolge des Tests.
  final plaetze = <QuizPlatz>[
    (id: 1, frage: 501, name: 'ZZ Frage A', punkte: 1, seite: 1),
    (id: 2, frage: 502, name: 'ZZ Frage B', punkte: 2, seite: 2),
  ];
  double beste = 10;

  /// `questionsperpage` des Tests, 0: ohne Begrenzung.
  int jeSeite = 0;
  bool mischen = false;
  int _naechste = 100;

  QuizDoppel({super.basispfad}) {
    aktivitaet(testCmid, 'quiz', testName);
    seiten['/mod/quiz/edit.php'] = (_) => _zusammenstellung();
    schreibseiten['/mod/quiz/edit.php'] = SchreibSeite(
        (q) => _anhaengen(int.parse(q['addquestion']!), 'ZZ Frage ${q['addquestion']}', int.parse(q['addonpage']!)),
        wenn: (q) => q.containsKey('addquestion'));
    schreibdienste['mod_quiz_add_random_questions'] = (a) {
      for (var i = 0; i < (a['randomcount'] as int); i++) {
        _anhaengen(600 + _naechste, 'ZZ Zufall', a['addonpage'] as int);
      }
      return null;
    };
    formulare['/mod/quiz/edit.php'] = SeitenFormular((_, felder) {
      if (felder['maxgrade'] case final wert?) beste = double.parse(wert.single.replaceAll(',', '.'));
      if (felder['questionsperpage'] case final wert?) _aufteilen(int.parse(wert.single));
    });
    jsonFormulare['/mod/quiz/edit_rest.php'] = JsonFormular(_rest);
  }

  /// Ändert einen Platz, auch „von Hand" während einer Freigabe.
  void aendern(int id, {double? punkte, int? seite}) {
    final i = _stelle(id);
    final x = plaetze[i];
    plaetze[i] = (id: id, frage: x.frage, name: x.name, punkte: punkte ?? x.punkte, seite: seite ?? x.seite);
  }

  void entfernen(int id) => plaetze.removeAt(_stelle(id));

  int _stelle(int id) => plaetze.indexWhere((x) => x.id == id);

  /// Seite 0 heißt: auf die letzte; ist sie voll, beginnt eine neue
  /// (quiz_add_quiz_question).
  void _anhaengen(int frage, String name, int seite) {
    var ziel = seite;
    if (ziel == 0) {
      ziel = plaetze.lastOrNull?.seite ?? 1;
      if (jeSeite > 0 && plaetze.where((x) => x.seite == ziel).length >= jeSeite) ziel++;
    }
    plaetze.add((id: _naechste++, frage: frage, name: name, punkte: 1, seite: ziel));
  }

  /// Leer gewordene Seiten entfallen, die folgenden rücken nach
  /// (structure::move_slot).
  void _leereSeitenEntfernen() {
    final seiten = {for (final x in plaetze) x.seite}.toList()..sort();
    for (final x in plaetze.toList()) {
      aendern(x.id, seite: seiten.indexOf(x.seite) + 1);
    }
  }

  void _aufteilen(int jeSeite) {
    this.jeSeite = jeSeite;
    for (final (i, x) in plaetze.indexed.toList()) {
      aendern(x.id, seite: jeSeite == 0 ? 1 : i ~/ jeSeite + 1);
    }
  }

  Map<String, Object?> _rest(Map<String, String> f) {
    if (f['class'] == 'section') {
      mischen = f['newshuffle'] == '1';
      return {};
    }
    final id = int.parse(f['id']!);
    if (f['action'] == 'DELETE') {
      entfernen(id);
    } else if (f['field'] == 'updatemaxmark') {
      aendern(id, punkte: double.parse(f['maxmark']!));
      return {'instancemaxmark': _komma(plaetze[_stelle(id)].punkte), 'newsummarks': _komma(_summe)};
    } else if (f['field'] == 'move') {
      final x = plaetze.removeAt(_stelle(id));
      plaetze.insert(_stelle(int.parse(f['previousid']!)) + 1, x);
      aendern(id, seite: int.parse(f['page']!));
      _leereSeitenEntfernen();
    }
    return {};
  }

  double get _summe => plaetze.fold(0, (s, x) => s + x.punkte);

  String _komma(double x) => x.toStringAsFixed(2).replaceAll('.', ',');

  String _zusammenstellung() {
    final liste = StringBuffer();
    var seite = 0;
    for (final x in plaetze) {
      if (x.seite != seite) liste.write('<li class="pagenumber" id="page-${seite = x.seite}"></li>');
      liste.write('<li class="slot qtype_multichoice" id="slot-${x.id}">'
          '<a href="$basis/question/bank/editquestion/question.php?id=${x.frage}&amp;cmid=$testCmid">'
          '<span class="questionname">${x.name}</span></a>'
          '<span class="instancemaxmark">${_komma(x.punkte)}</span></li>');
    }
    return '<script>var quiz = {"quizid":7};</script>'
        '<p>Summe der Punkte: ${_komma(_summe)}</p><input name="maxgrade" value="${_komma(beste)}">'
        '<ul><li class="section"><input type="checkbox" data-action="shuffle_questions" id="shuffle-$testAbschnitt"'
        '${mischen ? ' checked' : ''}><ul>$liste</ul></li></ul>';
  }
}
