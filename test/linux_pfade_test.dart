import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen_ort.dart';
import 'package:path/path.dart' as p;

void main() {
  String ort(Map<String, String> umgebung) =>
      einstellungenOrdnerFuer(umgebung, macos: false, linux: true);

  test('Linux: Sicherungen und Plugins liegen dauerhaft unter dem Einstellungsordner', () {
    const umgebung = {'HOME': '/heim'};
    expect(
      sicherungenOrdnerFuer(umgebung, macos: false, linux: true),
      p.join(ort(umgebung), 'sicherungen'),
    );
    expect(
      pluginsOrdnerFuer(umgebung, macos: false, linux: true),
      p.join(ort(umgebung), 'plugins'),
    );
  });
}
