import 'dart:io';

import 'plattform.dart';

/// macOS: Prozesse des Browsers über `ps` und `kill`
/// ([unixProzesseBeenden]).
class MacProzesse implements PlattformProzesse {
  @override
  Future<int> prozesseBeenden(Directory profil, String programm) =>
      unixProzesseBeenden(profil);
}
