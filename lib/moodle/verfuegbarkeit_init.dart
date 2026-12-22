// What a form page offers for access restrictions ("Zugriff einschränken").
//
// Moodle puts the offered condition types into the page of every activity and
// section form, as the argument of `M.core_availability.form.init({...})`:
// per type the component, whether it may be added, the numbers and names the
// type needs (groups, groupings, grade items, profile fields, activities) and
// the default display mode. Reading that argument needs no further page and
// shows names and numbers only: no members, no values, no grades (A1).
//
// Not checked on an instance: whether a restricted account sees every group
// in the list (no right "accessallgroups"); the lists are read as they come.

import 'dart:convert';

import 'package:html/parser.dart' as html_parser;

import 'gruppen_ausgabe.dart';
import 'moodle_zugang.dart';

/// One condition type of the form: `completion`, `date`, `grade`, `group`,
/// `grouping`, `profile` or one of a third-party plugin.
class Voraussetzungsart {
  Voraussetzungsart({required this.art, required this.komponente, required this.angeboten, required this.parameter});

  final String art;
  final String komponente;

  /// Whether the form lets the teacher add a condition of this type.
  final bool angeboten;

  /// What the type's own JavaScript needs; the shape differs per type.
  final List<Object?> parameter;

  /// The first parameter as a list of objects (`id`/`name` lists of most types).
  List<Map<String, Object?>> get liste => [
    for (final e in (parameter.firstOrNull is List ? parameter.first as List : const []))
      if (e is Map) e.cast<String, Object?>(),
  ];
}

typedef Nummernname = ({int id, String name});

class Voraussetzungsangebot {
  Voraussetzungsangebot(this.arten);

  final Map<String, Voraussetzungsart> arten;

  /// Which group and grouping names may be shown to the AI (#569); withholds
  /// all of them until the caller has read the participants.
  GruppenNamen gruppenNamen = GruppenNamen.unbekannt;

  /// The types of Moodle's core; everything else comes from a plugin.
  static const kern = {'completion', 'date', 'grade', 'group', 'grouping', 'profile'};

  List<String> get unbekannteArten => [
    for (final a in arten.keys)
      if (!kern.contains(a)) a,
  ];

  /// The names arrive as `format_string` output, so with HTML entities.
  List<Nummernname> _nummern(String art) => [
    for (final e in arten[art]?.liste ?? const <Map<String, Object?>>[])
      if (int.tryParse('${e['id']}') case final id? when e['name'] != null)
        (id: id, name: html_parser.parseFragment('${e['name']}').text ?? ''),
  ];

  /// All groups of the course with Moodle's internal number (never the free text field "Gruppen-ID").
  List<Nummernname> get gruppen => _nummern('group');
  List<Nummernname> get gruppierungen => _nummern('grouping');

  /// Grade items; the number is the grade item's, not an activity's.
  List<Nummernname> get bewertungen => _nummern('grade');

  /// Activities with completion; `-1` is "the previous activity".
  List<Nummernname> get abschlussAktivitaeten => _nummern('completion');

  /// Standard (`sf`) and custom (`cf`) profile fields: key and display name.
  ({List<({String schluessel, String name})> standard, List<({String schluessel, String name})> eigene}) get profilfelder {
    List<({String schluessel, String name})> feld(int i) {
      final p = arten['profile']?.parameter;
      if (p == null || p.length <= i || p[i] is! List) return const [];
      return [
        for (final e in p[i] as List)
          if (e is Map && e['field'] != null) (schluessel: '${e['field']}', name: '${e['display'] ?? e['field']}'),
      ];
    }

    return (standard: feld(0), eigene: feld(1));
  }
}

/// Reads the offer out of a form page; null if the page has no such call
/// (a form without restrictions, an error page, a changed Moodle).
Voraussetzungsangebot? voraussetzungsangebotLesen(String seite) {
  const marke = 'M.core_availability.form.init(';
  final start = seite.indexOf(marke);
  if (start < 0) return null;
  final von = seite.indexOf('{', start + marke.length);
  if (von < 0) return null;
  final bis = _objektEnde(seite, von);
  if (bis == null) return null;
  final Object? roh;
  try {
    roh = jsonDecode(seite.substring(von, bis + 1));
  } on FormatException {
    return null;
  }
  if (roh is! Map) return null;
  final arten = <String, Voraussetzungsart>{};
  for (final e in roh.entries) {
    final w = e.value;
    if (w is! List || w.length < 3 || w[2] is! List) continue;
    arten['${e.key}'] = Voraussetzungsart(
      art: '${e.key}',
      komponente: '${w[0]}',
      angeboten: w[1] == true,
      parameter: List<Object?>.from(w[2] as List),
    );
  }
  return Voraussetzungsangebot(arten);
}

/// The index of the brace that closes the object opened at [von], reading strings.
int? _objektEnde(String s, int von) {
  var tiefe = 0;
  var imText = false;
  for (var i = von; i < s.length; i++) {
    final c = s[i];
    if (imText) {
      if (c == r'\') {
        i++;
      } else if (c == '"') {
        imText = false;
      }
    } else if (c == '"') {
      imText = true;
    } else if (c == '{') {
      tiefe++;
    } else if (c == '}' && --tiefe == 0) {
      return i;
    }
  }
  return null;
}

/// The offer of a course from the form for a new activity -- a page that exists for every course and
/// needs no activity or section number. Null if the page does not show it.
Future<Voraussetzungsangebot?> voraussetzungsangebotDesKurses(MoodleZugang moodle, int kurs) async {
  final r = await moodle.lesen('/course/modedit.php?add=page&course=$kurs&section=0');
  return voraussetzungsangebotLesen(r.text);
}
