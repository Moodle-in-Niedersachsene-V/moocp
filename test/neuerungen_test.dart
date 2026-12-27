import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/update/neuerungen.dart';

void main() {
  test('Überschriften werden fett, die Zeichen der Auszeichnung fallen weg', () {
    final stuecke = neuerungsStuecke('### 🚀 Neu\r\n- **Foren**: `plugin.json` und `#12`');

    expect(stuecke.map((s) => s.text).join(), '🚀 Neu\n- Foren: plugin.json und #12');
    expect(stuecke.map((s) => s.fett), [true, false]);
  });
}
