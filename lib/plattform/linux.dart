import 'dart:io';

import 'plattform.dart';

/// Linux: Prozesse des Browsers über `ps` und `kill`.
class LinuxProzesse implements PlattformProzesse {
  @override
  Future<int> prozesseBeenden(Directory profil, String programm) =>
      unixProzesseBeenden(profil);
}
