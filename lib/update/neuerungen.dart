// Die Neuerungen eines Releases sind ein Abschnitt des CHANGELOG, also
// Markdown. Der Update-Dialog zeigt sie als Text: Überschriften fett, ohne
// die Zeichen der Auszeichnung (#778).

/// Ein Stück der Neuerungen; [fett] ist eine Überschrift.
typedef NeuerungsStueck = ({String text, bool fett});

final _ueberschrift = RegExp(r'^#{1,6}\s+');
final _auszeichnung = RegExp(r'`|\*\*');

/// Zerlegt [markdown] in Stücke, die aneinandergehängt den Text ergeben.
List<NeuerungsStueck> neuerungsStuecke(String markdown) {
  final zeilen = markdown.replaceAll('\r\n', '\n').split('\n');
  return [
    for (final (i, zeile) in zeilen.indexed)
      (
        text: '${i == 0 ? '' : '\n'}${zeile.replaceFirst(_ueberschrift, '').replaceAll(_auszeichnung, '')}',
        fett: _ueberschrift.hasMatch(zeile),
      ),
  ];
}
