// Die Handler von mod_quiz für das [MoodleDoppel]: ein Test (cmid [testCmid]) im
// Testkurs mit zwei Fragen auf zwei Seiten und einem Testabschnitt.
import 'moodle_doppel.dart';

const testCmid = 103;
const testName = 'ZZ Test';
const testAbschnitt = 5;

typedef QuizPlatz = ({int id, int frage, String name, double punkte, int seite});

/// Ein Testabschnitt: [ab] ist die Platznummer (ab 1), mit der er beginnt.
typedef QuizAbschnitt = ({int id, String name, bool mischen, int ab});

class QuizDoppel extends MoodleDoppel {
  /// Die Plätze in der Reihenfolge des Tests.
  final plaetze = <QuizPlatz>[
    (id: 1, frage: 501, name: 'ZZ Frage A', punkte: 1, seite: 1),
    (id: 2, frage: 502, name: 'ZZ Frage B', punkte: 2, seite: 2),
  ];
  double beste = 10;

  /// `questionsperpage` des Tests, 0: ohne Begrenzung.
  int jeSeite = 0;
  final abschnitte = <QuizAbschnitt>[(id: testAbschnitt, name: '', mischen: false, ab: 1)];

  /// slotids mit „Bedingung zur vorigen Frage".
  final bedingungen = <int>{};

  /// Ob eine Frage schon während des Versuchs abgeschlossen werden kann.
  bool sofortAbschliessbar = true;
  bool hatVersuche = false;

  /// Moodle 4.5 versteckt die fehlende Überschrift mit `sr-only` statt `visually-hidden`.
  String versteckt = 'visually-hidden';
  int _naechste = 100;
  int _naechsterAbschnitt = testAbschnitt + 1;

  bool get mischen => abschnitte.first.mischen;

  QuizDoppel({super.basispfad}) {
    aktivitaet(testCmid, 'quiz', testName);
    seiten['/mod/quiz/edit.php'] = (_) => _zusammenstellung();
    schreibseiten['/mod/quiz/edit.php'] = SchreibSeite(
        (q) => q.containsKey('addsectionatpage')
            ? _abschnittAnlegen(int.parse(q['addsectionatpage']!))
            : _anhaengen(int.parse(q['addquestion']!), 'ZZ Frage ${q['addquestion']}', int.parse(q['addonpage']!)),
        wenn: (q) => q.containsKey('addquestion') || q.containsKey('addsectionatpage'));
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

  void entfernen(int id) {
    final i = _stelle(id);
    plaetze.removeAt(i);
    for (final (n, a) in abschnitte.indexed.toList()) {
      if (a.ab > i + 1) abschnitte[n] = (id: a.id, name: a.name, mischen: a.mischen, ab: a.ab - 1);
    }
  }

  void _abschnittAnlegen(int seite) {
    final ab = plaetze.indexWhere((x) => x.seite == seite) + 1;
    abschnitte
      ..add((id: _naechsterAbschnitt++, name: 'Neue Überschrift', mischen: false, ab: ab))
      ..sort((a, b) => a.ab - b.ab);
  }

  void _abschnittAendern(int id, {String? name, bool? mischen}) {
    final i = abschnitte.indexWhere((a) => a.id == id);
    final a = abschnitte[i];
    abschnitte[i] = (id: a.id, name: name ?? a.name, mischen: mischen ?? a.mischen, ab: a.ab);
  }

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
    var seite = 0, auf = 0;
    for (final (i, x) in plaetze.indexed.toList()) {
      if (abschnitte.any((a) => a.ab == i + 1)) (auf, seite) = (0, seite + 1);
      if (jeSeite > 0 && auf == jeSeite) (auf, seite) = (0, seite + 1);
      auf++;
      aendern(x.id, seite: seite);
    }
  }

  Map<String, Object?> _rest(Map<String, String> f) {
    if (f['class'] == 'section') {
      final abschnitt = int.parse(f['id']!);
      if (f['action'] == 'DELETE') {
        abschnitte.removeWhere((a) => a.id == abschnitt);
      } else if (f['field'] == 'updatesectiontitle') {
        _abschnittAendern(abschnitt, name: f['newheading']);
      } else {
        _abschnittAendern(abschnitt, mischen: f['newshuffle'] == '1');
      }
      return {};
    }
    final id = int.parse(f['id']!);
    if (f['action'] == 'DELETE') {
      entfernen(id);
    } else if (f['field'] == 'updatemaxmark') {
      aendern(id, punkte: double.parse(f['maxmark']!));
      return {'instancemaxmark': _komma(plaetze[_stelle(id)].punkte), 'newsummarks': _komma(_summe)};
    } else if (f['field'] == 'updatepagebreak') {
      // structure::update_page_break: der Platz und alle danach rücken um eins,
      // 1 verbindet, 2 trennt.
      final um = f['value'] == '1' ? -1 : 1;
      for (final x in plaetze.sublist(_stelle(id))) {
        aendern(x.id, seite: x.seite + um);
      }
    } else if (f['field'] == 'updatedependency') {
      f['value'] == '1' ? bedingungen.add(id) : bedingungen.remove(id);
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
    for (final (i, x) in plaetze.indexed) {
      for (final a in abschnitte.where((a) => a.ab == i + 1)) {
        if (i > 0) liste.write('</ul></li>');
        // Wie Moodle: data-sectionname maskiert die schon maskierte Überschrift ein zweites Mal.
        final name = (a.name.isEmpty ? 'Abschnitt ohne Titel' : a.name).replaceAll('&', '&amp;');
        liste.write('<li class="section" id="section-${a.id}" data-sectionname="${name.replaceAll('&', '&amp;')}">'
            '<span class="instancesection${a.name.isEmpty ? ' $versteckt' : ''}">$name</span>'
            '<input type="checkbox" data-action="shuffle_questions" id="shuffle-${a.id}"${a.mischen ? ' checked' : ''}><ul>');
      }
      if (x.seite != seite) liste.write('<li class="pagenumber" id="page-${seite = x.seite}"></li>');
      final geht = i > 0 && sofortAbschliessbar;
      final bedingung = hatVersuche
          ? ''
          : '<span class="question_dependency_wrapper${geht ? '' : ' question_dependency_cannot_depend'}">'
              '<a href="#" data-action="${bedingungen.contains(x.id) ? 'removedependency' : 'adddependency'}"></a></span>';
      liste.write('<li class="slot qtype_multichoice" id="slot-${x.id}">'
          '<a href="$basis/question/bank/editquestion/question.php?id=${x.frage}&amp;cmid=$testCmid">'
          '<span class="questionname">${x.name}</span></a>'
          '<span class="instancemaxmark">${_komma(x.punkte)}</span>$bedingung</li>');
    }
    return '<script>var quiz = {"quizid":7};</script>'
        '${hatVersuche ? '<p>Versuche: 1</p>' : ''}'
        '<p>Summe der Punkte: ${_komma(_summe)}</p><input name="maxgrade" value="${_komma(beste)}">'
        '<ul>$liste</ul></li></ul>';
  }
}
