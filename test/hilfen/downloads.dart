// The downloads folder of the plugins (lib/plugin/downloads.dart) for tests
// that run a plugin with downloads: test/plugin_download_test.dart,
// test/plugin_ohne_ki_test.dart, test/plugin_sitzung_test.dart and
// test/plugin_start_test.dart.
import 'dart:io';

import 'package:moocp/plugin/downloads.dart';

/// Sets up a downloads folder of the test's own under [basis], as
/// [PluginDownloads.einrichten] does at the start of the app, and empties it.
///
/// Without an environment of its own, `einrichten` reads the machine's
/// `XDG_RUNTIME_DIR` on Linux and then ignores [basis]: every test would share
/// `$XDG_RUNTIME_DIR/moocp/moocp_plugin_downloads`, and the setup of a test
/// running in parallel would empty it under another test's download (#468), or
/// under a moocp running on the same machine. With an empty environment Linux
/// uses `<basis>/moocp-<uid>`, which must have its parent, so [basis] is
/// created here. Which folder the app picks under `XDG_RUNTIME_DIR` is tested
/// in test/privater_ordner_test.dart.
(PluginDownloads, int) testDownloads(String basis) {
  Directory(basis).createSync(recursive: true);
  return PluginDownloads.einrichten(basis: basis, umgebung: const {});
}
