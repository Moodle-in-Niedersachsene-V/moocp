// The one place where group and grouping names leave the app towards the AI.
//
// Group names are free text and may be names of learners (E33). Before a tool
// shows one, the app checks it against the names of the course's participants,
// with the same word rule as for plugin answers (E36, namenssperre.dart). A hit
// keeps only Moodle's internal number; if the participants cannot be read for
// sure, every name is withheld. The participants' names stay in memory, never
// reach an answer, an error or the protocol, and are read again on every tool
// call. The teacher's approval dialog shows the real names.

import 'package:html/dom.dart' as dom;

import '../namenssperre.dart';
import 'moodle_zugang.dart';
import 'teilnehmende.dart';

/// What stands in place of a withheld name; never a name to create.
const nameZurueckgehalten = '(Name zurückgehalten)';

/// The selects of a form whose options are group or grouping names, with the
/// word for their replacement.
const _auswahlfelder = {
  'groupingid': 'Gruppierung',
  'teamsubmissiongroupingid': 'Gruppierung',
  'availableGroups': 'Gruppe',
  'selectedGroups': 'Gruppe',
};

/// Where a rewritten option keeps the name Moodle shows; in memory only.
const _echt = 'data-moocp-echt';

/// The name of an option as Moodle shows it. Only for matching what the caller
/// names; never for output.
String optionsName(dom.Element option) =>
    option.attributes[_echt] ?? option.text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Replaces in [form] every group or grouping name that must not go to the AI,
/// before anything reads it: the settings, the files in the work folder, error
/// messages. Values stay, so writing is unaffected. Reads the participants only
/// if the form offers such a name.
Future<void> gruppennamenImFormular(MoodleZugang moodle, dom.Element form, int? kurs) async {
  final optionen = [
    for (final s in form.querySelectorAll('select'))
      if (_auswahlfelder[s.attributes['name']] case final art?)
        for (final o in s.querySelectorAll('option'))
          // "0" is "none".
          if (!const {null, '', '0'}.contains(o.attributes['value'])) (art, o),
  ];
  if (optionen.isEmpty) return;
  final namen = await GruppenNamen.laden(moodle, kurs);
  for (final (art, o) in optionen) {
    final name = optionsName(o);
    if (!namen.zurueckhalten(name)) continue;
    o.attributes[_echt] = name;
    // The headings in the list of a group choice are groupings.
    o.text = GruppenNamen._ersatz(
        o.classes.contains('grouping') ? 'Gruppierung' : art, int.tryParse(o.attributes['value']!));
  }
}

/// Removes the real names from a copy of a form that is written to a file.
void echteNamenEntfernen(dom.Element form) {
  for (final s in form.querySelectorAll('select')) {
    if (!_auswahlfelder.containsKey(s.attributes['name'])) continue;
    // Besides the text, attributes such as title, label or data-* may carry the
    // name; keep only those without free text, hit or not.
    for (final o in s.querySelectorAll('option')) {
      o.attributes.removeWhere((k, _) => !const {'value', 'selected', 'disabled', 'class'}.contains('$k'));
    }
  }
  // Moodle puts the offer of the access restrictions, with all group names,
  // into a script; it belongs to the page, not to the saved form.
  for (final s in form.querySelectorAll('script')) {
    if (s.text.contains('core_availability')) s.remove();
  }
}

/// Which group and grouping names of a course may go to the AI (#569).
class GruppenNamen {
  const GruppenNamen._(this._sperre);

  /// Participants unknown: every name is withheld.
  static const unbekannt = GruppenNamen._(null);

  final Namenssperre? _sperre;

  /// Reads the participants of [kurs]. Whatever fails short of a lost session
  /// withholds all names instead of showing one unchecked.
  static Future<GruppenNamen> laden(MoodleZugang moodle, int? kurs) async {
    if (kurs == null) return unbekannt;
    try {
      final namen = await laufTeilnehmendeLaden(moodle, kurs);
      return GruppenNamen._(Namenssperre()..hinzufuegen(namen));
    } on SitzungAbgelaufen {
      rethrow;
    } catch (_) {
      // No detail: it could carry text from the participants page.
      return unbekannt;
    }
  }

  bool get geprueft => _sperre != null;

  bool zurueckhalten(String name) => _sperre == null || _sperre.treffer(name) != null;

  static String _ersatz(String art, int? id) => id == null ? '$art $nameZurueckgehalten' : '$art Nr. $id $nameZurueckgehalten';

  /// A group name as it may be shown to the AI.
  String gruppe(String name, int? id) => zurueckhalten(name) ? _ersatz('Gruppe', id) : name;

  /// A group with Moodle's internal number: `Name (Nr. 5)`. The free text field
  /// "Gruppen-ID" (`idnumber`) is never read or shown.
  String gruppeMitNummer(String name, int? id) =>
      zurueckhalten(name) ? _ersatz('Gruppe', id) : id == null ? name : '$name (Nr. $id)';

  /// A grouping name as it may be shown to the AI.
  String gruppierung(String name, int? id) => zurueckhalten(name) ? _ersatz('Gruppierung', id) : name;
}
