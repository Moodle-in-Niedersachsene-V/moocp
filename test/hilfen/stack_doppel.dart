// Die Variantenseiten von STACK für das [MoodleDoppel]: eine Frage
// ([stackFrage]) in der Sammlung [stackSammlung] mit einer eingesetzten Variante.
import 'moodle_doppel.dart';

const stackSammlung = 104;
const stackFrage = 700;

class StackDoppel extends MoodleDoppel {
  /// Die eingesetzten Varianten (Zufallszahlen).
  final varianten = <int>[11];

  /// So viele zufällige Varianten setzt STACK höchstens ein, bevor ein Testfall
  /// scheitert (deployhalt); null: alle verlangten.
  int? haltNach;

  /// Wird eine bestimmte Variante verlangt, setzt STACK stattdessen diese ein;
  /// null: die verlangte.
  int? stattdessen;
  int _naechste = 100;

  StackDoppel({super.basispfad}) {
    aktivitaet(stackSammlung, 'qbank', 'ZZ Sammlung');
    seiten['/question/type/stack/questiontestrun.php'] = (_) =>
        '<table class="stacktestsuite"><thead><tr><th>Seed</th><th>Hinweis</th><th>Notiz</th><th></th></tr></thead>'
        '<tbody>${[for (final v in varianten) '<tr><td>$v</td><td>ZZ Hinweis $v</td><td></td><td></td></tr>'].join()}</tbody></table>'
        '<input name="seed" value="$_naechste">';
    schreibseiten['/question/type/stack/deploy.php'] = SchreibSeite((q) {
      if (q['deploy'] case final seed?) {
        einsetzen(stattdessen ?? int.parse(seed));
        return;
      }
      final verlangt = int.parse(q['deploymany']!);
      for (var i = 0; i < verlangt && i < (haltNach ?? verlangt); i++) {
        einsetzen(_naechste++);
      }
    });
  }

  /// Setzt eine Variante ein, auch „von Hand" während einer Freigabe.
  void einsetzen(int seed) => varianten.add(seed);
}
