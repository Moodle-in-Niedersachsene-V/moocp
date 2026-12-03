// Die Normalform von Pfaden (E40): Prozentkodierung in Runden aufgelöst, so
// wie ein Server sie lesen könnte. Geprüft wird, nie normalisiert: Was hier
// durchfällt, wird abgelehnt und nicht bereinigt weiterverwendet, denn ein
// Server könnte es anders lesen als die App (`/schule/%252e%252e/admin`).
// Liegt unter lib/moodle, weil die Moodle-Anbindung nichts aus lib/plugin
// importiert; die Adressmuster der Plugins (E36) können dieselbe Prüfung
// benutzen.

/// Höchstzahl der Dekodierrunden. Bleibt danach noch Kodiertes übrig, ist der
/// Pfad nicht in Normalform ([pfadInNormalform]).
const int _runden = 5;

final RegExp _kodiert = RegExp('%([0-9a-fA-F]{2})');

/// Der Text nach jeder Runde Prozentdekodierung, der erste unverändert. Mehrere
/// Runden, weil „%252e“ nach der ersten „%2e“ und nach der zweiten „.“ ist.
List<String> prozentStufen(String text) {
  final ergebnis = [text];
  for (var i = 0; i < _runden; i++) {
    final neu = ergebnis.last.replaceAllMapped(
      _kodiert,
      (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)),
    );
    if (neu == ergebnis.last) break;
    ergebnis.add(neu);
  }
  return ergebnis;
}

/// Ob [pfad] (roh, wie er in der Adresse stand) in jeder Runde von
/// [prozentStufen] in Normalform bleibt: Kein Segment ist leer (außer vor dem
/// ersten und nach dem letzten „/“), „.“ oder „..“, auch nicht vor einem „;“
/// („..;“, „%2e%2e%3b“: Manche Server lesen alles ab dem „;“ als Parameter des
/// Segments und das Segment dann als „..“), und keins enthält „/“ oder „\“.
/// Endet die Dekodierung nicht innerhalb der Runden, ist der Pfad
/// ebenfalls nicht in Normalform.
bool pfadInNormalform(String pfad) {
  final teile = pfad.split('/');
  for (var i = 0; i < teile.length; i++) {
    final roh = teile[i];
    if (roh.isEmpty && (i == 0 || i == teile.length - 1)) continue;
    final stufen = prozentStufen(roh);
    if (_kodiert.hasMatch(stufen.last)) return false;
    for (final s in stufen) {
      final vorSemikolon = s.split(';').first;
      if (s.isEmpty ||
          vorSemikolon == '.' ||
          vorSemikolon == '..' ||
          s.contains('/') ||
          s.contains(r'\')) {
        return false;
      }
    }
  }
  return true;
}
