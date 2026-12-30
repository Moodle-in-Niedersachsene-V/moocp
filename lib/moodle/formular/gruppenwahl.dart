// Gruppenwahl (mod_choicegroup): ausgewählte Gruppen und Obergrenze je Gruppe.

import 'package:html/dom.dart' as dom;

import '../gruppen_ausgabe.dart';
import '../moodle_antwort.dart';
import 'seite.dart';

/// Keine Felder des Formulars, sondern die Zusammenfassung der versteckten
/// Felder `serializedselectedgroups` und `group_<id>_limit` einer Gruppenwahl.
/// Als Einstellungen geführt, damit Lesen, Setzen, Rückleseprobe und die
/// Prüfung eines unklaren Ausgangs (E37) sie wie jede andere behandeln.
const String gruppenauswahlSchluessel = 'gruppenauswahl';
const String gruppenlimitsSchluessel = 'gruppenlimits';

typedef Wahlgruppe = ({String id, String name, String echt, String limit, bool gewaehlt});

/// Alle Gruppen des Kurses in der Reihenfolge der Liste `availableGroups`; die
/// Überschriften der Gruppierungen darin sind keine Gruppen. Ausgewählt ist,
/// was in `serializedselectedgroups` steht (die Liste `selectedGroups` füllt
/// erst JavaScript). Werte aus [f], ohne [f] aus dem Formular selbst. null,
/// wenn das Formular keine Gruppenwahl ist.
List<Wahlgruppe>? wahlgruppen(dom.Element form, [Felder? f]) {
  String? wert(String name) => f == null
      ? form.querySelector('input[name="$name"]')?.attributes['value']
      : f.where((e) => e.key == name).lastOrNull?.value;
  final auswahl = wert('serializedselectedgroups');
  if (auswahl == null) return null;
  final gewaehlt = auswahl.split(';').toSet();
  final namen = {
    for (final o in form.querySelectorAll('select[name="availableGroups"] option'))
      if (!o.classes.contains('grouping')) o.attributes['value'] ?? '': o,
  };
  return [
    for (final e in namen.entries)
      (
        id: e.key,
        name: domText(e.value),
        echt: optionsName(e.value),
        limit: wert('group_${e.key}_limit') ?? '',
        gewaehlt: gewaehlt.contains(e.key),
      ),
  ];
}

String auswahlText(Iterable<Wahlgruppe> gruppen) {
  final namen = [for (final g in gruppen) if (g.gewaehlt) g.name];
  return namen.isEmpty ? 'keine' : namen.join(' · ');
}

String limitText(Iterable<Wahlgruppe> gruppen) => [
      for (final g in gruppen)
        if (g.gewaehlt) '${g.name}: ${g.limit.isEmpty ? 'ohne Wert' : g.limit}',
    ].join(' · ');

/// [wert]: die Namen aller Gruppen, die danach ausgewählt sein sollen. Fehlt
/// eine davon im Kurs, wird nichts gespeichert und die Meldung nennt alle
/// fehlenden: Gruppen legt die App hier nie selbst an (E33).
Gesetzt gruppenauswahlSetzen(dom.Element form, Felder f, Object? wert, {bool allowRemoval = false}) {
  final gruppen = wahlgruppen(form, f);
  if (gruppen == null) {
    throw MoodleFehler('Gruppenauswahl: Dieses Formular ist keine Gruppenwahl. Nichts gespeichert.');
  }
  if (wert is! List || wert.isEmpty) {
    throw MoodleFehler('Gruppenauswahl: Liste der Gruppennamen erwartet, mindestens einer, '
        'etwa ["Gruppe A", "Gruppe B"]. Nichts gespeichert.');
  }
  final ids = <String>{};
  final fehlend = <String>[];
  for (final name in wert) {
    // A withheld group name (#569) matches as shown and as in Moodle.
    final treffer = gruppen.where((g) => textGleich(g.name, '$name') || textGleich(g.echt, '$name')).toList();
    if (treffer.isEmpty) {
      fehlend.add('$name');
    } else if (treffer.length > 1) {
      throw MoodleFehler('Gruppenauswahl: „$name" ist mehrfach vorhanden. Nichts gespeichert.');
    } else if (!ids.add(treffer.single.id)) {
      throw MoodleFehler('Gruppenauswahl: „$name" ist doppelt angegeben. Nichts gespeichert.');
    }
  }
  if (fehlend.isNotEmpty) {
    final vorhanden = [for (final g in gruppen) g.name];
    throw MoodleFehler('Rückfrage an die Lehrkraft, bevor es weitergeht: Diese Gruppen gibt es im Kurs nicht: '
        '${fehlend.join(', ')} '
        '(vorhanden: ${vorhanden.isEmpty ? 'keine' : vorhanden.join(', ')}). Nichts gespeichert. '
        'Frage, ob sie angelegt werden sollen. Nach dem Ja: in Moodle von Hand, oder mit gruppierung_anlegen '
        '(legt Gruppen nur zusammen mit einer Gruppierung an), danach diesen Aufruf wiederholen.');
  }
  // The form does not show whether learners have used an existing choice option.
  // Removing an option is only allowed while the group choice is untouched since hidden creation.
  final previous = wahlgruppenWerte(f)['serializedselectedgroups']!;
  final removed = previous.split(';').where((id) => id.isNotEmpty && !ids.contains(id));
  if (!allowRemoval && removed.isNotEmpty) {
    final labels = removed.map((id) =>
        gruppen.where((g) => g.id == id).firstOrNull?.name ?? 'Gruppe Nr. $id');
    throw MoodleFehler('Gruppenauswahl: Die bisherigen Optionen müssen enthalten bleiben: '
        '${labels.join(', ')}. Das Formular zeigt nicht, ob sie bereits gewählt wurden. '
        'Wenn diese Optionen entfallen sollen, entfernen Sie sie im Bearbeitungsformular in Moodle. Nichts gespeichert.');
  }
  final danach = [
    for (final g in gruppen)
      (
        id: g.id,
        name: g.name,
        echt: g.echt,
        gewaehlt: ids.contains(g.id),
        // Wie Moodle speichert: eine neu gewählte Gruppe ohne Angabe hat 0.
        limit: ids.contains(g.id) && g.limit.isEmpty ? '0' : g.limit,
      ),
  ];
  setze(f, 'serializedselectedgroups', [for (final g in danach) if (g.gewaehlt) ';${g.id}'].join());
  for (final g in danach) {
    if (g.gewaehlt) setze(f, 'group_${g.id}_limit', g.limit);
  }
  final nachher = auswahlText(danach);
  return Gesetzt(gruppenauswahlSchluessel, 'Gruppenauswahl', auswahlText(gruppen), nachher);
}

/// [wert]: eine Zahl für alle ausgewählten Gruppen oder {Gruppenname: Zahl}.
Gesetzt gruppenlimitsSetzen(dom.Element form, Felder f, Object? wert) {
  final alleGruppen = wahlgruppen(form, f) ?? const <Wahlgruppe>[];
  final gruppen = [for (final g in alleGruppen) if (g.gewaehlt) g];
  if (gruppen.isEmpty) {
    throw MoodleFehler('Gruppenlimits: Dieses Formular hat keine ausgewählten Gruppen. Nichts gespeichert.');
  }
  String zahl(Object? w) {
    final s = '$w'.trim();
    if (!RegExp(r'^\d{1,6}$').hasMatch(s)) {
      throw MoodleFehler('Gruppenlimits: „$w" ist keine ganze Zahl ab 0. Nichts gespeichert.');
    }
    return '${int.parse(s)}';
  }

  final neu = <String, String>{};
  if (wert is Map) {
    for (final e in wert.entries) {
      final treffer = gruppen.where((g) => textGleich(g.name, '${e.key}') || textGleich(g.echt, '${e.key}')).toList();
      if (treffer.length != 1) {
        throw MoodleFehler('Gruppenlimits: „${e.key}" '
            '${treffer.isEmpty ? 'ist keine ausgewählte Gruppe' : 'ist mehrfach vorhanden'} '
            '(ausgewählt: ${gruppen.map((g) => g.name).join(', ')}). Nichts gespeichert.');
      }
      if (neu.containsKey(treffer.single.id)) {
        throw MoodleFehler('Gruppenlimits: „${e.key}" ist doppelt angegeben. Nichts gespeichert.');
      }
      neu[treffer.single.id] = zahl(e.value);
    }
  } else {
    final alle = zahl(wert);
    for (final g in gruppen) {
      neu[g.id] = alle;
    }
  }
  if (neu.isEmpty) throw MoodleFehler('Gruppenlimits: keine Gruppe angegeben. Nichts gespeichert.');
  for (final e in neu.entries) {
    setze(f, 'group_${e.key}_limit', e.value);
  }
  final nachher = limitText([
    for (final g in gruppen) (id: g.id, name: g.name, echt: g.echt, gewaehlt: true, limit: neu[g.id] ?? g.limit),
  ]);
  return Gesetzt(gruppenlimitsSchluessel, 'Gruppenlimits', limitText(gruppen), nachher);
}

/// Die Gruppenlisten einer Gruppenwahl aus den Hidden-Feldern, ohne Reihenfolge.
Map<String, String> wahlgruppenWerte(Felder felder) {
  final auswahl = wertIn(felder, 'serializedselectedgroups');
  if (auswahl == null) return const {};
  final ids = auswahl.split(';').where((id) => id.isNotEmpty).toList()..sort();
  return {
    'serializedselectedgroups': ids.join(';'),
    for (final id in ids) 'group_${id}_limit': wertIn(felder, 'group_${id}_limit') ?? '',
  };
}

/// Ob zwei Formulare einer Gruppenwahl dieselbe Gruppenauswahl samt Limits tragen.
bool gleicheWahlgruppen(Felder a, Felder b) =>
    gleicheWerte(wahlgruppenWerte(a), wahlgruppenWerte(b));

bool gleicheWerte(Map<String, String> a, Map<String, String> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

/// Explains when group limits apply and what a limit of zero means.
String? groupLimitHint(Map<String, Object?> settings, Felder fields) {
  final requested = settings[gruppenlimitsSchluessel];
  final limited = wertIn(fields, 'limitanswers') == '1';
  final limits = [
    if (requested is Map) ...requested.values else ?requested,
    if (limited && (settings.containsKey(gruppenauswahlSchluessel) ||
        settings.containsKey('limitanswers')))
      for (final e in wahlgruppenWerte(fields).entries)
        if (e.key != 'serializedselectedgroups') e.value,
  ];
  final notes = [
    if (requested != null && !limited)
      'Hinweis: Die Limits wirken erst, wenn „limitanswers“ auf „Aktivieren“ steht.',
    // choicegroup_user_submit_response rejects a new membership above maxanswers.
    if (limits.any((limit) => int.tryParse('$limit'.trim()) == 0))
      'Hinweis: Bei aktiver Begrenzung verhindert Limit 0 einen neuen Beitritt zur Gruppe.',
  ];
  return notes.isEmpty ? null : notes.join('\n');
}
