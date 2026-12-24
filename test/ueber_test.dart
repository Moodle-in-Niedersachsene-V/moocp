// „Über moocp“ in den Einstellungen: Version, eigene Lizenz, deutsche Knöpfe,
// und die Lizenzseite führt die App mit ihrer Lizenz.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/ueber.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {

  test('Nightly heißt auf jeder Plattform gleich', () {
    // Windows und Linux lesen die Version aus pubspec.yaml, der Mac ohne „-nightly".
    final pubspec = PackageInfo(appName: '', packageName: '', version: '0.13.0-nightly.20261124.2', buildNumber: '2');
    final mac = PackageInfo(appName: '', packageName: '', version: '0.13.0.20261124.2', buildNumber: '2');
    expect(versionText(pubspec), '0.13.0.20261124.2+2');
    expect(versionText(mac), '0.13.0.20261124.2+2');
  });
}
