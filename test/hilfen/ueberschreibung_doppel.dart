// Die Überschreibungsseiten von mod_quiz für das [QuizDoppel], nach dem
// Moodle-Quelltext (overrides.php, overrideedit.php, edit_override_form,
// overridedelete.php): die Gruppenliste, das Formular (Gruppe, Kennwort,
// Zeiten, Zeitbegrenzung, Versuche) und das Löschen. Gespeichert wird nur, was
// von der Testeinstellung abweicht (override_manager::parse_formdata).
import 'quiz_doppel.dart';
import 'moodle_doppel.dart';

typedef Testwerte = ({String timeopen, String timeclose, int timelimit, int attempts, String password});

class UeberschreibungDoppel extends QuizDoppel {
  /// Gruppen des Kurses: Nummer -> Name.
  final gruppen = <int, String>{3: 'ZZ Gruppe A', 4: 'ZZ Gruppe B'};

  /// Die Testeinstellungen: Zeiten „JJJJ-MM-TT SS:MM" oder „aus", Zeitbegrenzung in Sekunden.
  Testwerte test = (timeopen: 'aus', timeclose: 'aus', timelimit: 3600, attempts: 1, password: '');

  /// Überschreibungen: Nummer -> Gruppe und abweichende Werte.
  final ueberschreibungen = <int, ({int gruppe, Map<String, Object> werte})>{};
  int _naechsteUeberschreibung = 20;

  /// Was beim Speichern und Löschen ankam, je Feld der letzte Wert.
  final gesendet = <Map<String, String>>[];

  static const uebersicht = '/mod/quiz/overrides.php';
  static const formular = '/mod/quiz/overrideedit.php';
  static const loeschen = '/mod/quiz/overridedelete.php';

  UeberschreibungDoppel({super.basispfad}) {
    seiten[uebersicht] = (q) => q['mode'] == 'group' ? _liste() : throw StateError('Nur der Gruppenmodus');
    seiten[formular] = (q) => _formularSeite(int.tryParse(q['id'] ?? ''));
    formulare[formular] = SeitenFormular((q, felder) {
      final f = _werte(felder);
      _speichern(int.tryParse(q['id'] ?? ''), f);
    }, ziel: (_) => '$uebersicht?cmid=$testCmid');
    formulare[loeschen] = SeitenFormular((q, felder) {
      final f = _werte(felder);
      ueberschreibungen.remove(int.parse(f['id']!));
    }, ziel: (_) => '$uebersicht?cmid=$testCmid&mode=group');
  }

  Map<String, String> _werte(Map<String, List<String>> felder) {
    final f = {for (final e in felder.entries) e.key: e.value.last};
    gesendet.add(f);
    return f;
  }

  String _datum(Map<String, String> f, String n) => f['$n[enabled]'] != '1'
      ? 'aus'
      : '${f['$n[year]']}-${f['$n[month]']!.padLeft(2, '0')}-${f['$n[day]']!.padLeft(2, '0')} '
          '${f['$n[hour]']!.padLeft(2, '0')}:${f['$n[minute]']!.padLeft(2, '0')}';

  void _speichern(int? id, Map<String, String> f) {
    final neu = <String, Object>{
      'timeopen': _datum(f, 'timeopen'),
      'timeclose': _datum(f, 'timeclose'),
      'timelimit': f['timelimit[enabled]'] == '1'
          ? int.parse(f['timelimit[number]']!) * int.parse(f['timelimit[timeunit]']!)
          : 0,
      'attempts': int.parse(f['attempts']!),
      'password': f['password']!,
    };
    final standard = <String, Object>{
      'timeopen': test.timeopen,
      'timeclose': test.timeclose,
      'timelimit': test.timelimit,
      'attempts': test.attempts,
      'password': test.password,
    };
    // Wie override_manager::clear_unused_values bis Moodle 5.0: leer, 0 und
    // „aus" werden verworfen (die Gruppe erbt), nur bei den Versuchen zählt 0.
    neu.removeWhere((k, v) => v == standard[k] || k != 'attempts' && (v == 'aus' || v == 0 || v == ''));
    final gruppe = id == null ? int.parse(f['groupid']!) : ueberschreibungen[id]!.gruppe;
    ueberschreibungen[id ?? _naechsteUeberschreibung++] = (gruppe: gruppe, werte: neu);
  }

  String _liste() {
    final zeilen = StringBuffer();
    for (final e in ueberschreibungen.entries) {
      final werte = e.value.werte.entries.toList();
      for (final (i, w) in werte.indexed) {
        zeilen.write('<tr>');
        if (i == 0) {
          zeilen.write('<td rowspan="${werte.length}"><a href="$basis/group/overview.php?id=${MoodleDoppel.kurs}'
              '&amp;group=${e.value.gruppe}">${gruppen[e.value.gruppe]}</a></td>');
        }
        zeilen.write('<td>${w.key}</td><td>${w.key == 'password' ? 'aktiviert' : w.value}</td>');
        if (i == 0) {
          zeilen.write('<td rowspan="${werte.length}">'
              '<a href="$basis/mod/quiz/overrideedit.php?id=${e.key}">ändern</a> '
              '<a href="$basis/mod/quiz/overrideedit.php?id=${e.key}&amp;action=duplicate">kopieren</a> '
              '<a href="$basis/mod/quiz/overridedelete.php?id=${e.key}&amp;sesskey=${MoodleDoppel.sesskey}">löschen</a></td>');
        }
        zeilen.write('</tr>');
      }
    }
    // Wie url_select oben auf der Seite: ein Formular mit derselben id.
    return '<form method="post" action="$basis/course/jumpto.php" id="quizoverrides">'
        '<select name="jump"><option>Gruppenänderungen</option></select></form>'
        '<div id="quizoverrides">'
        '${ueberschreibungen.isEmpty ? '<div class="alert">Keine</div>' : '<table><tbody>$zeilen</tbody></table>'}</div>';
  }

  String _auswahl(String name, Iterable<(int, String)> optionen, int gewaehlt) => '<select name="$name">'
      '${[for (final (w, t) in optionen) '<option value="$w"${w == gewaehlt ? ' selected' : ''}>$t</option>'].join()}'
      '</select>';

  String _zahlen(String name, int von, int bis, int gewaehlt) =>
      _auswahl(name, [for (var i = von; i <= bis; i++) (i, '$i')], gewaehlt);

  String _datumsfelder(String n, String wert) {
    final m = RegExp(r'^(\d+)-(\d+)-(\d+) (\d+):(\d+)$').firstMatch(wert);
    int t(int i, int sonst) => m == null ? sonst : int.parse(m.group(i)!);
    return '${_zahlen('$n[day]', 1, 31, t(3, 1))}'
        '${_zahlen('$n[month]', 1, 12, t(2, 1))}'
        '${_zahlen('$n[year]', 2024, 2030, t(1, 2026))}'
        '${_zahlen('$n[hour]', 0, 23, t(4, 0))}'
        '${_zahlen('$n[minute]', 0, 59, t(5, 0))}'
        '<input type="checkbox" name="$n[enabled]" value="1"${m == null ? '' : ' checked'}>';
  }

  String _formularSeite(int? id) {
    final eigene = id == null ? const <String, Object>{} : ueberschreibungen[id]!.werte;
    String datum(String n, String standard) => (eigene[n] as String?) ?? standard;
    final sekunden = (eigene['timelimit'] as int?) ?? test.timelimit;
    final gruppe = id == null ? null : ueberschreibungen[id]!.gruppe;
    final auswahl = [for (final g in gruppen.entries) if (gruppe == null || g.key == gruppe) (g.key, g.value)];
    String versteckt(String n, String w) => '<input type="hidden" name="$n" value="$w">';
    return '<form class="mform" method="post" action="$basis/mod/quiz/overrideedit.php">'
        '${id == null ? versteckt('action', 'addgroup') + versteckt('cmid', '$testCmid') : versteckt('id', '$id')}'
        '${versteckt('sesskey', MoodleDoppel.sesskey)}'
        '${versteckt('_qf__mod_quiz_form_edit_override_form', '1')}'
        '${_auswahl('groupid', auswahl, gruppe ?? auswahl.first.$1)}'
        '<input type="password" name="password" value="${(eigene['password'] as String?) ?? test.password}">'
        '${_datumsfelder('timeopen', datum('timeopen', test.timeopen))}'
        '${_datumsfelder('timeclose', datum('timeclose', test.timeclose))}'
        '<input type="text" name="timelimit[number]" value="${sekunden % 60 == 0 ? sekunden ~/ 60 : sekunden}">'
        '${_auswahl('timelimit[timeunit]', const [(1, 'Sekunden'), (60, 'Minuten'), (3600, 'Stunden')], sekunden % 60 == 0 ? 60 : 1)}'
        '<input type="checkbox" name="timelimit[enabled]" value="1"${sekunden > 0 ? ' checked' : ''}>'
        '${_zahlen('attempts', 0, 10, (eigene['attempts'] as int?) ?? test.attempts)}'
        '<input type="submit" name="resetbutton" value="Zurücksetzen">'
        '<input type="submit" name="submitbutton" value="Speichern">'
        '<input type="submit" name="againbutton" value="Speichern und weiter">'
        '<input type="submit" name="cancel" value="Abbrechen">'
        '</form>';
  }
}
