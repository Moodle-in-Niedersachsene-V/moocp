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
            // Beide Zeichen des Zeichenpaars, auch beim letzten `*/`.
            offen += bei('/*') ? 1 : -1;
            leeren();
            if (i < quelltext.length) leeren();
          } else {
            leeren();
          }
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

/// [text] auf einer Zeile: Leerraum zusammengezogen, an den Rändern weg.
String einzeilig(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Ein Aufruf im Quelltext: die Zeile des Treffers, Anfang (mit Empfänger) und
/// Ende (hinter der schließenden Klammer) als Stellen, der Originaltext
/// dazwischen und seine Argumente, je im Original und als [nurCode] (dort
/// verdeckt kein Kommentar den Namen eines Arguments). Alle Texte sind
/// [einzeilig].
typedef Aufruf = ({int zeile, int anfang, int ende, String text, List<({String text, String code})> argumente});

/// Die Aufrufe in [quelltext], deren Anfang auf [beginn] passt. [beginn] endet
/// mit der öffnenden Klammer; beginnt der Treffer mit einem Punkt, gehört der
/// Empfänger davor zum Aufruf. Gesucht und gezählt wird auf [nurCode], die
/// Texte sind die des Originals.
List<Aufruf> aufrufe(String quelltext, RegExp beginn) {
  final code = nurCode(quelltext);
  final aus = <Aufruf>[];
  var zeile = 1;
  var gezaehltBis = 0;
  for (final m in beginn.allMatches(code)) {
    zeile += '\n'.allMatches(code.substring(gezaehltBis, m.start)).length;
    gezaehltBis = m.start;
    final argumente = <({String text, String code})>[];
    var tiefe = 0;
    var i = m.end;
    var ab = i;
    void argumentBis(int stelle) {
      final text = einzeilig(quelltext.substring(ab, stelle));
      if (text.isNotEmpty) argumente.add((text: text, code: einzeilig(code.substring(ab, stelle))));
      ab = stelle + 1;
    }

    while (i < code.length) {
      final c = code[i];
      if (c == '(' || c == '[' || c == '{') {
        tiefe++;
      } else if (c == ')' || c == ']' || c == '}') {
        if (tiefe == 0) break;
        tiefe--;
      } else if (c == ',' && tiefe == 0) {
        argumentBis(i);
      }
      i++;
    }
    argumentBis(i);
    final anfang = code[m.start] == '.' ? empfaengerAnfang(code, m.start) : m.start;
    final ende = i < code.length ? i + 1 : i;
    aus.add((
      zeile: zeile,
      anfang: anfang,
      ende: ende,
      text: einzeilig(quelltext.substring(anfang, ende)),
      argumente: argumente,
    ));
  }
  return aus;
}

/// Wo der Empfänger vor dem Punkt an der Stelle [punkt] in [code] ([nurCode])
/// beginnt: die Kette aus Bezeichnern, Aufrufen und Indizes, auch mit `?.`, `!`
/// und Leerraum vor einem Punkt. Vor `..` und `...` endet sie. Ohne Empfänger
/// ist es [punkt] selbst.
int empfaengerAnfang(String code, int punkt) {
  int ohneLeerraum(int i) {
    while (i > 0 && code[i - 1].trim().isEmpty) {
      i--;
    }
    return i;
  }

  final bezeichner = RegExp(r'[\w$]');
  var anfang = punkt;
  while (true) {
    final gliedEnde = ohneLeerraum(anfang);
    var i = gliedEnde;
    while (i > 0 && '?!)]'.contains(code[i - 1])) {
      if (code[i - 1] == '?' || code[i - 1] == '!') {
        i--;
        continue;
      }
      var tiefe = 0;
      do {
        i--;
        if (')]}'.contains(code[i])) tiefe++;
        if ('([{'.contains(code[i])) tiefe--;
      } while (i > 0 && tiefe > 0);
    }
    while (i > 0 && bezeichner.hasMatch(code[i - 1])) {
      i--;
    }
    if (i == gliedEnde) return anfang;
    anfang = i;
    final davor = ohneLeerraum(i);
    if (davor == 0 || code[davor - 1] != '.') return anfang;
    if (davor > 1 && code[davor - 2] == '.') return anfang;
    anfang = davor - 1;
  }
}
