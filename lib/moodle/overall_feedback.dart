// Overall feedback of a quiz (mod_quiz) with any number of ranges. The top is
// fixed at 100 %, the bottom at 0 %; in between there is one boundary field
// (`feedbackboundaries[i]`) per border and one editor field (`feedbacktext[i]`)
// per range: n boundaries, n + 1 texts, from top to bottom.
//
// The boundaries form one setting ([overallFeedbackKey]), so reading, writing,
// the read-back check and the check after an unclear write (E37) treat them like
// any other. Moodle stores each boundary as a percentage of the maximum grade.

import 'package:html/dom.dart' as dom;

import 'formular.dart';
import 'moodle_antwort.dart';

const String overallFeedbackKey = 'gesamtfeedback_grenzen';

/// Counter and button with which Moodle adds further ranges to the form.
const String overallFeedbackCounter = 'boundary_repeats';
const String overallFeedbackButton = 'boundary_add_fields';

const _label = 'Gesamtfeedback: Grenzen';

final _boundaryField = RegExp(r'^feedbackboundaries\[(\d+)\]$');
final _textField = RegExp(r'^feedbacktext\[(\d+)\](\[text\])?$');

bool hasOverallFeedback(dom.Element form) => form.querySelector('input[name="$overallFeedbackCounter"]') != null;

bool isBoundaryField(String name) => _boundaryField.hasMatch(name);

/// Position (from 0) of a text field `feedbacktext[i]`, otherwise null.
int? overallFeedbackRange(String field) {
  final m = _textField.firstMatch(field);
  return m == null ? null : int.parse(m[1]!);
}

double? _maxGrade(Felder fields) => double.tryParse(wertIn(fields, 'grade') ?? '');

/// The boundaries in the form up to the first empty field, which is how Moodle
/// reads them when saving.
List<String> _boundariesInForm(Felder fields) {
  final values = <int, String>{
    for (final e in fields)
      if (_boundaryField.firstMatch(e.key) case final m?) int.parse(m[1]!): e.value.trim(),
  };
  return [for (var i = 0; (values[i] ?? '').isNotEmpty; i++) values[i]!];
}

/// Percentage of the maximum grade; null if [boundary] is no number.
double? _percent(String boundary, double? maxGrade) {
  final isPercent = boundary.endsWith('%');
  final number = double.tryParse((isPercent ? boundary.substring(0, boundary.length - 1) : boundary).trim());
  if (number == null || !number.isFinite) return null;
  if (isPercent) return number;
  return maxGrade == null || maxGrade <= 0 ? null : number * 100 / maxGrade;
}

/// Value to compare, independent of notation and of Moodle's rounding.
String _comparable(List<String> boundaries, double? maxGrade) =>
    [for (final b in boundaries) _percent(b, maxGrade)?.toStringAsFixed(3) ?? b].join(';');

/// How approval and answer show the boundaries: points always with the
/// percentage Moodle stores and shows again.
String _shown(List<String> boundaries, double? maxGrade) => boundaries.isEmpty
    ? 'keine'
    : [
        for (final b in boundaries)
          if (b.endsWith('%') || _percent(b, maxGrade) == null)
            b
          else
            '$b Punkte (${_number((_percent(b, maxGrade)! * 1000).round() / 1000)}%)',
      ].join(' · ');

String _number(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';

Einstellung readOverallFeedback(Felder fields) {
  final boundaries = _boundariesInForm(fields);
  final maxGrade = _maxGrade(fields);
  return Einstellung(
      overallFeedbackKey, _label, boundaries.isEmpty ? 'keine' : boundaries.join(' · '),
      auswahlwert: _comparable(boundaries, maxGrade));
}

/// The requested boundaries in Moodle's notation (`80%`, or points `8`).
List<String> overallFeedbackBoundaries(Object? value) {
  final list = value is String
      ? (value.trim() == 'keine' || value.trim().isEmpty ? const <Object?>[] : value.split(RegExp('[·;]')))
      : value;
  if (list is! List) {
    throw MoodleFehler('$overallFeedbackKey erwartet eine Liste von oben nach unten, etwa '
        '["80%", "50%"] (Prozent) oder [8, 5] (Punkte). Nichts gespeichert.');
  }
  return [for (final b in list) '$b'.replaceAll(RegExp(r'\s'), '').replaceAll(',', '.')];
}

/// Checks the boundaries the way Moodle does and puts them into [fields].
/// Leftovers in fields beyond them are cleared, otherwise Moodle rejects the form.
Gesetzt setOverallFeedback(dom.Element form, Felder fields, Object? value) {
  if (!hasOverallFeedback(form)) {
    throw MoodleFehler('$overallFeedbackKey gibt es nur im Formular eines Tests. Nichts gespeichert.');
  }
  final boundaries = overallFeedbackBoundaries(value);
  final maxGrade = _maxGrade(fields);
  if (boundaries.isNotEmpty && (maxGrade == null || maxGrade <= 0)) {
    throw MoodleFehler('Gesamtfeedback: Der Test hat keine Bestbewertung über 0; damit gibt es nur eine Stufe. '
        'Nichts gespeichert.');
  }
  double? above;
  for (final (i, b) in boundaries.indexed) {
    final percent = _percent(b, maxGrade);
    if (percent == null) {
      throw MoodleFehler('Gesamtfeedback, Grenze ${i + 1}: „$b" ist keine Zahl (Punkte) und kein Prozentsatz. '
          'Nichts gespeichert.');
    }
    if (percent <= 0 || percent >= 100) {
      throw MoodleFehler('Gesamtfeedback, Grenze ${i + 1}: „$b" muss zwischen 0 und der Bestbewertung liegen '
          '(mehr als 0 % und weniger als 100 %, Bestbewertung ${_number(maxGrade!)}). Nichts gespeichert.');
    }
    if (above != null && percent >= above - 0.000001) {
      throw MoodleFehler('Gesamtfeedback, Grenze ${i + 1}: „$b" muss kleiner sein als die Grenze darüber '
          '(„${boundaries[i - 1]}"). Nichts gespeichert.');
    }
    above = percent;
  }

  final before = _boundariesInForm(fields);
  for (var i = 0; i < fields.length; i++) {
    final name = fields[i].key;
    final boundary = _boundaryField.firstMatch(name);
    final text = _textField.firstMatch(name);
    if (boundary != null && int.parse(boundary[1]!) >= boundaries.length ||
        text != null && text[2] != null && int.parse(text[1]!) > boundaries.length) {
      fields[i] = MapEntry(name, '');
    }
  }
  for (final (i, b) in boundaries.indexed) {
    setze(fields, 'feedbackboundaries[$i]', b);
  }
  return Gesetzt(overallFeedbackKey, _label, _shown(before, maxGrade), _shown(boundaries, maxGrade), const [],
      auswahlwert: _comparable(boundaries, maxGrade));
}

/// Throws if [fields] (name -> source) carry text for a range that does not
/// exist with [boundaryCount] boundaries.
void checkOverallFeedbackTexts(Map<String, String> fields, int boundaryCount) {
  for (final e in fields.entries) {
    final i = overallFeedbackRange(e.key);
    if (i != null && i > boundaryCount && e.value.trim().isNotEmpty) {
      throw MoodleFehler('${e.key}.html: Stufe ${i + 1} gibt es nicht; mit $boundaryCount Grenzen sind es '
          '${boundaryCount + 1} Stufen (feedbacktext[0] bis feedbacktext[$boundaryCount]). Die Grenzen stehen '
          'in der Einstellung $overallFeedbackKey. Nichts gespeichert.');
    }
  }
}
