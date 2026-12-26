// Der Schlüsselbund auf dem Mac (E26), je Instanz getrennt (E27).
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../einstellungen_ort.dart';

/// Optionen für jeden Zugriff auf den Schlüsselbund des Macs. Der alte
/// Schlüsselbund statt der Datenschutz-Schlüsselbundgruppe: Die verlangt eine
/// Team-ID zum Signieren, die ein Entwicklerbau ohne Konto nicht hat.
///
/// `accountName` ist der Dienstname (kSecAttrService) der Einträge. Ohne
/// MOOCP_INSTANZ bleibt es beim Standard des Pakets, damit gespeicherte
/// Einträge gelten; eine zweite Instanz hat einen eigenen und erreicht die der
/// normalen App weder lesend noch schreibend.
MacOsOptions macSchluesselbundOptionen([Map<String, String>? umgebung]) {
  final name = instanzName(umgebung ?? umgebungFuerOrte ?? Platform.environment, linux: false, macos: true);
  return MacOsOptions(
    usesDataProtectionKeychain: false,
    accountName: name == null ? AppleOptions.defaultAccountName : '${AppleOptions.defaultAccountName}.moocp-$name',
  );
}
