// The shape of a form field name, for comparing field sets of the operations
// of a collective approval (E45): Moodle forms often carry a running number in
// their field names (`q5605:1_-comment`, `q5606:1_-comment`), so every
// operation would have a field set of its own.

/// [name] with every run of ASCII digits replaced by `#`
/// (`q5605:1_-comment` and `q5606:2_-comment` both become `q#:#_-comment`).
///
/// Only decimal digit runs count: no hex runs, no other running parts, so what
/// is the same shape is decided by one fixed rule of moocp and never by the
/// plugin.
///
/// A real `#` or `\` in [name] is written `\#` and `\\`, so a shape never
/// reads like another one: an unescaped `#` always stands for a number, and
/// two different names never share a shape by way of a `#` they carry.
String fieldNameShape(String name) => name.replaceAllMapped(RegExp(r'[0-9]+|[\\#]'), (m) {
  final run = m[0]!;
  return run == '\\' || run == '#' ? '\\$run' : '#';
});

/// Whether [fieldNameShape] of one of [names] needs the explanation that `#`
/// stands for a number (some name has a digit).
bool fieldNamesHaveNumbers(Iterable<String> names) => names.any((n) => RegExp(r'[0-9]').hasMatch(n));

/// Whether one of [names] carries a real `#` or `\`, which a shape writes
/// escaped.
bool fieldNamesNeedEscapes(Iterable<String> names) => names.any((n) => n.contains('#') || n.contains('\\'));
