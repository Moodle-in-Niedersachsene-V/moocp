// Text von einem Plugin als reiner Text: für Protokollzeilen und für alles,
// was ein Plugin in einem Dialog oder einer Freigabe zeigen lässt
// (app_adresse.dart, dialoge.dart). Ein Plugin bestimmt so keine Formatierung
// und fälscht keine Zeile: Steuerzeichen und Richtungszeichen fallen weg, die
// Länge ist begrenzt. Angezeigt wird das Ergebnis als schlichter Text, nie
// als Markdown, HTML oder Link.

/// Steuerzeichen außer Zeilenwechseln, die unsichtbaren Zeichen, die die
/// Schreibrichtung umstellen, und die Nullbreitenzeichen (U+200B–U+200D,
/// U+2060, U+FEFF): Mit ihnen ließe sich ein Text anders anzeigen, als er im
/// Protokoll steht, oder ein Wort unsichtbar teilen.
const _unsichtbar =
    '\\x00-\\x09\\x0b-\\x1f\\x7f-\\x9f\\u061c\\u200b-\\u200f\\u202a-\\u202e\\u2060\\u2066-\\u2069\\ufeff';

/// Die Nullbreitenzeichen aus [_unsichtbar].
const _nullbreite = '\\u200b-\\u200d\\u2060\\ufeff';

/// Zeilenwechsel in allen Schreibweisen außer `\n`.
final _zeilenwechsel = RegExp('\\r\\n|[\\r\\x0b\\x0c\\x85\\u2028\\u2029]');

/// Kürzt [t] auf höchstens [hoechstens] Zeichen; was abgeschnitten ist,
/// endet mit „…“.
String _gekuerzt(String t, int hoechstens) {
  final zeichen = t.runes.toList();
  if (zeichen.length <= hoechstens) return t;
  return '${String.fromCharCodes(zeichen.take(hoechstens - 1))}…';
}

/// Categories that never belong in the one visible line of a collective
/// approval: format characters (direction marks, zero width, soft hyphen,
/// joiners), controls (also tab and line breaks), private use, unassigned,
/// surrogates and the line and paragraph separators. Emoji sequences with a
/// zero width joiner (Cf) are rejected on purpose; a variation selector
/// (U+FE0F, a mark) is fine.
final _forbiddenCategories = RegExp(r'[\p{Cf}\p{Cc}\p{Co}\p{Cn}\p{Cs}\p{Zl}\p{Zp}]', unicode: true);

/// Letters and symbols that are no format characters but render as blank:
/// Hangul fillers (U+115F, U+1160, U+3164, U+FFA0) and the Braille blank
/// (U+2800). The only entries that are not covered by a category.
final _blankLookalikes = RegExp('[\u115f\u1160\u3164\uffa0\u2800]');

/// A run of more than two combining marks (stacked "zalgo" marks).
final _markRun = RegExp(r'\p{M}{3,}', unicode: true);

final _visible = RegExp(r'[\p{L}\p{N}\p{P}\p{S}]', unicode: true);

/// What mimics the label of moocp in a line of the plugin ("moocp:", in any
/// case, also with white space before the colon).
final _moocpLabel = RegExp(r'moocp\s*[:\uff1a]', caseSensitive: false);

/// Whether [text] contains a character that does not belong in the one
/// visible line of a collective approval (see [_forbiddenCategories],
/// [_blankLookalikes], more than two combining marks in a row). Where a text
/// belongs in a dialog only as it is, the caller rejects it with this instead
/// of cleaning it; [einzeilig] keeps its behaviour for every other caller.
bool hasForbiddenCharacters(String text) =>
    _forbiddenCategories.hasMatch(text) || _blankLookalikes.hasMatch(text) || _markRun.hasMatch(text);

/// Whether [text] has no letter, digit, punctuation or symbol at all.
bool lacksVisibleCharacter(String text) => !_visible.hasMatch(text);

/// Whether [text] contains the label "moocp:" (see [_moocpLabel]).
bool mimicsMoocpLabel(String text) => _moocpLabel.hasMatch(text);

/// Bringt einen Text von außen auf eine Zeile: Steuerzeichen, Zeilen- und
/// Absatztrenner und Richtungszeichen werden zu Leerzeichen, Leerraum fällt
/// zusammen, und was über [hoechstens] Zeichen hinausgeht, endet mit „…“. So
/// fälscht ein Plugin keine Zeile im Protokoll.
String einzeilig(String text, int hoechstens) => _gekuerzt(
  text
      // Nullbreitenzeichen fallen ganz weg, statt ein Wort zu trennen.
      .replaceAll(RegExp('[$_nullbreite]'), '')
      .replaceAll(RegExp('[$_unsichtbar\\n\\u2028\\u2029]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim(),
  hoechstens,
);

/// Ein mehrzeiliger Text von außen: Zeilenwechsel bleiben (einheitlich als
/// `\n`, höchstens eine Leerzeile in Folge), Tabulatoren werden zu
/// Leerzeichen, andere Steuerzeichen und Richtungszeichen fallen weg, und was
/// über [hoechstens] Zeichen hinausgeht, endet mit „…“.
String mehrzeilig(String text, int hoechstens) => _gekuerzt(
  text
      .replaceAll(_zeilenwechsel, '\n')
      .replaceAll('\t', ' ')
      .replaceAll(RegExp('[$_unsichtbar]'), '')
      .replaceAll(RegExp(r'[ ]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim(),
  hoechstens,
);
