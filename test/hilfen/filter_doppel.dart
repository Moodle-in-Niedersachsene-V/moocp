// Die Filterseiten für das [MoodleDoppel]: Kurs (Kontext 55) und die Seite
// 101 (Kontext 66), je mit den Filtern Glossar, MathJax und Autoverlinkung zu
// Aktivitäten. Aufbau wie filter/manage.php; Werte: 1 an, -1 aus, 0 Standard.
import 'moodle_doppel.dart';

const kursKontext = '55';
const seiteKontext = '66';
const seiteCmid = 101;
const seiteName = 'ZZ Textseite';

class FilterDoppel extends MoodleDoppel {
  /// Website-Standard je Filter (an = true).
  final standard = {'glossary': false, 'mathjaxloader': true, 'activitynames': false};
  final namen = {'glossary': 'Glossar', 'mathjaxloader': 'MathJax', 'activitynames': 'Autoverlinkung zu Aktivitäten'};

  /// Kontext -> Filter -> Wert; fehlt ein Eintrag, gilt 0.
  final werte = <String, Map<String, int>>{kursKontext: {}, seiteKontext: {}};

  /// Filter, die die Website abgeschaltet hat: sie fehlen in der Liste.
  final abgeschaltet = <String>{};

  /// Kontexte, deren Speichern Moodle mit Erfolg meldet, aber nicht ausführt.
  final ohneWirkung = <String>{};

  FilterDoppel({super.basispfad}) {
    aktivitaet(seiteCmid, 'page', seiteName);
    modeditKontext[seiteCmid] = seiteKontext;
    seiten['/course/editsection.php'] = (_) => '';
    seiten['/filter/manage.php'] = (q) => _seite(q['contextid']!);
    formulare['/filter/manage.php'] = SeitenFormular((query, f) {
      final kontext = f['contextid']!.single;
      if (ohneWirkung.contains(kontext)) return;
      for (final e in f.entries) {
        if (!namen.containsKey(e.key)) continue;
        werte[kontext]![e.key] = int.parse(e.value.single);
      }
    }, ziel: (_) => '/filter/manage.php?contextid=$kursKontext');
  }

  bool _kurs(String kontext) => kontext == kursKontext;

  /// Der Zustand, den ein Kontext für sich oder von oben hat.
  bool wirksam(String kontext, String filter) {
    final eigen = werte[kontext]![filter] ?? 0;
    if (eigen != 0) return eigen == 1;
    return _kurs(kontext) ? standard[filter]! : wirksam(kursKontext, filter);
  }

  String _seite(String kontext) {
    final zeilen = [
      for (final f in namen.keys)
        if (!abgeschaltet.contains(f))
          () {
            final w = werte[kontext]![f] ?? 0;
            final oben = _kurs(kontext) ? standard[f]! : wirksam(kursKontext, f);
            String o(int v, String t) => '<option ${w == v ? 'selected="selected" ' : ''}value="$v">$t</option>';
            return '<tr><td>${namen[f]}</td><td><label class="accesshide" for="menu$f">$w</label>'
                '<select id="menu$f" name="$f">${o(0, 'Standard (${oben ? 'An' : 'Aus'})')}${o(-1, 'Aus')}${o(1, 'An')}'
                '</select></td></tr>';
          }(),
    ];
    return '<div id="region-main"><form action="$basis/filter/manage.php" method="post"><div>'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="contextid" value="$kontext"><table><tbody>${zeilen.join()}</tbody></table>'
        '<input type="submit" name="savechanges" value="Änderungen speichern"></div></form></div>';
  }
}
