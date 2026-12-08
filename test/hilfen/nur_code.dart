// Quelltext ohne Kommentare und ohne den Text von Zeichenketten, für Tests,
// die den Code der App lesen (instanzadresse_test.dart,
// adresse_aus_antwort_lesen_test.dart).

/// [quelltext] mit Leerzeichen statt Kommentaren und statt des Texts von
/// Zeichenketten (gewöhnlich, roh, mehrzeilig); Zeilen bleiben, wo sie sind, die
/// Anführungszeichen auch. Was in `${…}` steht, ist Code und bleibt; in rohen
/// Zeichenketten gibt es das nicht.
String nurCode(String quelltext) {
  final aus = quelltext.split('');
  var i = 0;
  bool bei(String s) => quelltext.startsWith(s, i);
  void leeren() {
    if (aus[i] != '\n') aus[i] = ' ';
    i++;
  }

  late void Function(bool inKlammer) code;
  void zeichenkette(String ende, bool roh) {
    while (i < quelltext.length && !bei(ende)) {
      if (!roh && bei(r'\')) {
        leeren();
        if (i < quelltext.length) leeren();
      } else if (!roh && bei(r'${')) {
        i += 2;
        code(true);
      } else {
        leeren();
      }
    }
    i += ende.length;
  }

  code = (inKlammer) {
    var tiefe = 0;
    while (i < quelltext.length) {
      if (bei('//')) {
        while (i < quelltext.length && !bei('\n')) {
          leeren();
        }
      } else if (bei('/*')) {
        // Blockkommentare dürfen in Dart geschachtelt sein.
        var offen = 0;
        do {
          if (bei('/*') || bei('*/')) {
            offen += bei('/*') ? 1 : -1;
            leeren();
          }
          if (offen > 0) leeren();
        } while (offen > 0 && i < quelltext.length);
      } else if (bei("'") || bei('"')) {
        final z = quelltext[i];
        final ende = bei(z * 3) ? z * 3 : z;
        final roh = i > 0 && quelltext[i - 1] == 'r';
        i += ende.length;
        zeichenkette(ende, roh);
      } else if (inKlammer && bei('}') && tiefe == 0) {
        i++;
        return;
      } else {
        if (bei('{')) tiefe++;
        if (bei('}')) tiefe--;
        i++;
      }
    }
  };
  code(false);
  return aus.join();
}
