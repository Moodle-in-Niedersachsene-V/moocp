// „Über moocp“ in den Einstellungen: Version, Lizenz der App und die Lizenzen
// aller eingebundenen Pakete. Die Lizenzen der Pakete (MIT, BSD, Apache 2.0)
// verlangen, dass ihre Hinweise mit der fertigen App weitergegeben werden. Die Lizenzseite von
// Flutter zeigt sie alle; Flutter sammelt sie beim Bauen selbst ein (die
// Datei NOTICES in den Assets), auch die der Engine.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

const appName = 'moocp';

/// Die eigene Lizenz als Asset (pubspec.yaml). Flutter nimmt nur Dateien, die
/// genau LICENSE heißen, von selbst in die Lizenzseite auf.
const lizenzAsset = 'LICENSE.md';

/// Meldet die Lizenz der App bei der Lizenzseite an. Vor
/// `WidgetsFlutterBinding.ensureInitialized()` aufrufen: Die Lizenzseite
/// stellt das zuerst gemeldete Paket an den Anfang, und die Bindung meldet
/// beim Start die gesammelten Lizenzen der Pakete.
void lizenzAnmelden() {
  LicenseRegistry.addLicense(() async* {
    // Ohne das BOM, mit dem die Datei beginnt (es steht dort für den
    // Installer, siehe installer/moocp.nsi).
    final text = await rootBundle.loadString(lizenzAsset);
    yield LicenseEntryWithLineBreaks([appName], text.replaceFirst('\uFEFF', ''));
  });
}

/// Die Version, wie sie in pubspec.yaml steht („1.0.0+1"). Unter Windows liest
/// package_info_plus sie aus der exe, in die Flutter sie beim Bauen schreibt;
/// der Installer nimmt sie von dort (installer/moocp.nsi).
///
/// Eine Nightly heißt auf jeder Plattform gleich, „0.13.0.20261124.2+2", ohne
/// „-nightly": macOS erlaubt in der Version der App nur Ziffern und Punkte, und
/// Flutter macht dort aus „0.13.0-nightly.20261124.2" schon beim Bauen
/// „0.13.0.20261124.2". Erkennbar ist die Nightly am Datum dahinter (E39).
/// Für den Vergleich mit einem Release ist das gleich: [versionVergleich]
/// erkennt die Nightly in beiden Formen.
String versionText(PackageInfo info) {
  final version = versionOhneBuild(info);
  return info.buildNumber.isEmpty ? version : '$version+${info.buildNumber}';
}

/// Die Version ohne Buildnummer, auf jeder Plattform gleich geschrieben (siehe
/// [versionText]); so steht sie im Protokoll und geht in die Update-Prüfung.
String versionOhneBuild(PackageInfo info) => info.version.replaceFirst('-nightly.', '.');

/// Licence and rights holder, in „Über moocp“ and on the licence page.
const ueberRechtshinweis =
    '© 2026 Moodle in Niedersachsen e. V., Tobias Steinmann, Matthias Grünwald und weitere Mitwirkende\n'
    'GNU AGPLv3 oder später';

/// The category „Über moocp“ of the settings: name, version (selectable, to
/// copy it into a report), licence and „Lizenzen ansehen“.
class UeberBereich extends StatefulWidget {
  const UeberBereich({super.key});

  @override
  State<UeberBereich> createState() => _UeberBereichState();
}

class _UeberBereichState extends State<UeberBereich> {
  String? _version;

  @override
  void initState() {
    super.initState();
    unawaited(_laden());
  }

  Future<void> _laden() async {
    try {
      final v = versionText(await PackageInfo.fromPlatform());
      if (mounted) setState(() => _version = v);
    } catch (_) {
      // Without a version the category still shows the rest.
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(appName, style: Theme.of(context).textTheme.titleMedium),
          if (_version != null) SelectableText('Version $_version'),
          const SizedBox(height: 8),
          const Text(ueberRechtshinweis),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => showLicensePage(
              context: context,
              applicationName: appName,
              applicationVersion: _version,
              applicationLegalese: ueberRechtshinweis,
            ),
            child: const Text('Lizenzen ansehen'),
          ),
        ],
      );
}
