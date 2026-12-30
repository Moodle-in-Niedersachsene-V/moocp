// Setzen von Steuerelementen und Einstellungen in Moodle-Bearbeitungsformularen.

import 'package:html/dom.dart' as dom;

import '../choice_options.dart';
import '../geheimfelder.dart';
import '../moodle_antwort.dart';
import '../overall_feedback.dart';
import '../profilfeld_werte.dart';
import '../seb.dart';
import 'gruppenwahl.dart';
import 'lesen.dart';
import 'seite.dart';

bool? _jaNein(Object? w) {
  if (w is bool) return w;
  final s = '$w'.trim().toLowerCase();
  if (const {'ja', 'true', '1', 'an', 'yes'}.contains(s)) return true;
  if (const {'nein', 'false', '0', 'aus', 'no'}.contains(s)) return false;
  return null;
}

/// Setzt ein einzelnes Steuerelement in [f]; gibt den neuen lesbaren Wert
/// zurück (wie [steuerWert]). Auswahl: Text oder value einer Option;
/// Kontrollkästchen: ja oder nein.
String steuerSetzen(dom.Element form, Felder f, dom.Element e, Object? wert, String wo, {String? feldname}) {
  final name = feldname ?? controlName(e) ?? '';
  if (istGeheim(form, e)) {
    throw MoodleFehler('$wo: Dieses Kennwort oder diesen Schlüssel setzt die App nicht; die KI erfährt nur, '
        'ob er gesetzt ist. Die Lehrkraft trägt ihn in Moodle ein. Nichts geändert.');
  }
  switch (e.localName) {
    case 'select':
      if (e.attributes.containsKey('multiple')) {
        throw MoodleFehler('$wo: Mehrfachauswahl wird nicht unterstützt.');
      }
      final optionen = e.querySelectorAll('option');
      final s = '$wert';
      var nachText = gleichnamigeOptionen(e, s);
      final jetzt = e.querySelectorAll('option').where((o) => o.attributes.containsKey('selected')).lastOrNull;
      if (jetzt != null && nachText.contains(jetzt) && domText(jetzt) == s.trim()) {
        // Unverändert: die gewählte Option bleibt, auch wenn andere gleich heißen.
        nachText = [jetzt];
      } else {
        nachText = eindeutigeTreffer(e, s);
      }
      if (istMehrdeutig(nachText)) {
        // Nie still eine wählen: Es würde unter Umständen das falsche Ziel.
        final werte = nachText.map((o) => o.attributes['value'] ?? domText(o)).join(', ');
        throw MoodleFehler('$wo: „$s" passt auf mehrere Möglichkeiten (Werte $werte). '
            'Nichts wurde geschrieben. Gib stattdessen den Wert der gemeinten Option an '
            '(einer der genannten Werte), oder mach den Namen in Moodle eindeutig.');
      }
      final o = nachText.firstOrNull ??
          optionen.where((o) => o.attributes['value'] == s).firstOrNull;
      if (o == null) {
        final moeglich = optionen.map(domText).take(20).join(' | ');
        throw MoodleFehler('$wo: „$s" ist keine der Möglichkeiten: $moeglich');
      }
      setze(f, name, o.attributes['value'] ?? domText(o));
      return domText(o);
    case 'textarea':
      setze(f, name, '$wert');
      return '$wert';
    default:
      final typ = (e.attributes['type'] ?? 'text').toLowerCase();
      if (typ == 'radio') {
        final optionen = radios(form, name);
        final treffer = optionen.where((o) => (o.attributes['value'] ?? 'on') == '$wert' ||
            textGleich(radioLabel(o, form), '$wert')).toList();
        if (treffer.length != 1 || treffer.single.attributes.containsKey('disabled')) {
          throw MoodleFehler('$wo: „$wert“ ist keine eindeutige, aktivierte Auswahl. Möglichkeiten: '
              '${optionen.where((o) => !o.attributes.containsKey('disabled')).map((o) => radioLabel(o, form)).join(' | ')}');
        }
        f.removeWhere((x) => x.key == name);
        f.add(MapEntry(name, treffer.single.attributes['value'] ?? 'on'));
        return radioLabel(treffer.single, form);
      }
      if (typ == 'checkbox') {
        final an = _jaNein(wert);
        if (an == null) throw MoodleFehler('$wo: ja oder nein erwartet, nicht „$wert".');
        final verdeckt = form
            .querySelectorAll('input')
            .where((x) => x.attributes['name'] == name && (x.attributes['type'] ?? '') == 'hidden')
            .firstOrNull;
        if (an) {
          setze(f, name, e.attributes['value'] ?? '1');
        } else if (verdeckt != null) {
          setze(f, name, verdeckt.attributes['value'] ?? '0');
        } else {
          f.removeWhere((x) => x.key == name);
        }
        return an ? 'ja' : 'nein';
      }
      setze(f, name, '$wert');
      return '$wert';
  }
}

/// Setzt ein Datum: „aus" oder „JJJJ-MM-TT SS:MM" (ohne Uhrzeit: 00:00).
String _setzeDatum(Felder f, FormularZeile z, Object? wert) {
  final s = '$wert'.trim();
  final aktiv = datumsteil(z.steuer, 'enabled');
  if (s.toLowerCase() == 'aus') {
    if (aktiv == null) throw MoodleFehler('${z.label}: lässt sich nicht abschalten.');
    f.removeWhere((x) => x.key == aktiv.attributes['name']);
    return 'aus';
  }
  final m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})(?:[ T](\d{1,2}):(\d{2}))?$').firstMatch(s);
  if (m == null) throw MoodleFehler('${z.label}: „$s" ist kein Datum der Form JJJJ-MM-TT SS:MM oder „aus".');
  final teile = {
    'year': int.parse(m.group(1)!),
    'month': int.parse(m.group(2)!),
    'day': int.parse(m.group(3)!),
    'hour': int.parse(m.group(4) ?? '0'),
    'minute': int.parse(m.group(5) ?? '0'),
  };
  for (final t in teile.entries) {
    final sel = datumsteil(z.steuer, t.key);
    if (sel == null) continue;
    final ok = sel.querySelectorAll('option').any((o) => o.attributes['value'] == '${t.value}');
    if (!ok) throw MoodleFehler('${z.label}: ${t.key} ${t.value} ist nicht wählbar.');
    setze(f, sel.attributes['name']!, '${t.value}');
  }
  if (aktiv != null) setze(f, aktiv.attributes['name']!, aktiv.attributes['value'] ?? '1');
  String zwei(int n) => '$n'.padLeft(2, '0');
  final d = '${teile['year']}-${zwei(teile['month']!)}-${zwei(teile['day']!)}';
  return datumsteil(z.steuer, 'hour') == null ? d : '$d ${zwei(teile['hour']!)}:${zwei(teile['minute']!)}';
}

/// Setzt Einstellungen nach Schlüssel (wie in einstellungen.json):
///   Zeile mit einem Steuerelement: Wert als Text („Nein", „20", „ja");
///   Datum: „JJJJ-MM-TT SS:MM" oder „aus";
///   Zeile mit mehreren Steuerelementen: {Beschriftung: Wert, …}.
/// Wirft MoodleFehler bei Unbekanntem -- dann wird gar nichts geschrieben.
List<Gesetzt> einstellungenSetzen(
  dom.Element form,
  Felder f,
  Map<String, Object?> aenderungen, {
  bool allowGroupChoiceRemoval = false,
}) {
  // Questionnaire: no public or foreign templates, and nothing that lets Moodle
  // delete responses later.
  if (wertIn(f, 'modulename') == 'questionnaire') {
    for (final k in const ['create', 'removeafter']) {
      if (aenderungen.containsKey(k)) {
        throw MoodleFehler('Die Einstellung „$k" einer Befragung setzt die App nicht. Nichts geändert.');
      }
    }
  }
  final zeilen = {for (final z in formularZeilen(form)) z.schluessel: z};
  final aus = <Gesetzt>[];
  // Die Auswahl zuerst: Die Limits gelten für die Gruppen, die danach gewählt sind.
  final geordnet = [
    ...aenderungen.entries.where((e) => e.key == gruppenauswahlSchluessel),
    ...aenderungen.entries.where((e) => e.key != gruppenauswahlSchluessel),
  ];
  for (final a in geordnet) {
    if (a.key == gruppenauswahlSchluessel) {
      aus.add(gruppenauswahlSetzen(form, f, a.value, allowRemoval: allowGroupChoiceRemoval));
      continue;
    }
    if (a.key == gruppenlimitsSchluessel) {
      aus.add(gruppenlimitsSetzen(form, f, a.value));
      continue;
    }
    if (a.key == targetCourseKey && zeilen[a.key] != null) {
      aus.add(_setTargetCourse(form, f, zeilen[a.key]!, a.value));
      continue;
    }
    if (a.key == choiceOptionsKey) {
      aus.add(setChoiceOptions(form, f, a.value));
      continue;
    }
    if (a.key == overallFeedbackKey) {
      aus.add(setOverallFeedback(form, f, a.value));
      continue;
    }
    final z = zeilen[a.key];
    if (z == null) {
      if (a.key.startsWith('seb_')) throw MoodleFehler(sebFehltText(a.key));
      throw MoodleFehler('Einstellung „${a.key}" gibt es in diesem Formular nicht. '
          'Schlüssel stehen in einstellungen.json.');
    }
    final vorher = zeilenwert(z, form);
    if (z.istDatum) {
      final n = _setzeDatum(f, z, a.value);
      aus.add(Gesetzt(z.schluessel, z.label, vorher, n));
    } else if (z.steuer.length == 1 || z.typ == 'radio') {
      var n = steuerSetzen(form, f, z.steuer.first, a.value, z.label, feldname: z.typ == 'radio' ? z.schluessel : null);
      ({String vorher, String nachher})? klar;
      // Verglichen wird, was beim Zurücklesen dasteht -- sonst schlüge das
      // Entfernen immer fehl, und ein ignoriertes bestünde.
      if (z.schluessel == 'availabilityconditionsjson') {
        final feld = z.steuer.single.attributes['name']!;
        final aktuell = z.steuer.single.text;
        final gesendet = profilwerteEinsetzen(n, aktuell);
        setze(f, feld, gesendet);
        n = voraussetzungenFormatieren(gesendet);
        if (n.contains(verborgenerWert) || vorher.contains(verborgenerWert)) {
          klar = (vorher: aktuell.trim(), nachher: gesendet);
        }
      }
      aus.add(Gesetzt(z.schluessel, z.label, vorher, n, klar: klar,
          auswahlwert: z.typ == 'radio' ? f.lastWhere((e) => e.key == z.schluessel).value : null));
    } else {
      final werte = a.value;
      if (werte is! Map) {
        final moeglich = z.steuer.map((s) => nameInZeile(s, form, z.steuer)).join(', ');
        throw MoodleFehler('${z.label}: mehrere Angaben -- als {Beschriftung: Wert} übergeben ($moeglich).');
      }
      final teile = <String, String>{};
      for (final w in werte.entries) {
        final s = z.steuer.where((s) => textGleich(nameInZeile(s, form, z.steuer), '${w.key}')).firstOrNull;
        if (s == null) {
          final moeglich = z.steuer.map((s) => nameInZeile(s, form, z.steuer)).join(', ');
          throw MoodleFehler('${z.label}: „${w.key}" gibt es nicht ($moeglich).');
        }
        teile[nameInZeile(s, form, z.steuer)] = steuerSetzen(form, f, s, w.value, '${z.label}/${w.key}');
      }
      final nachher = [for (final t in teile.entries) '${t.key}: ${t.value}'].join(' · ');
      aus.add(Gesetzt(z.schluessel, z.label, vorher, nachher, teile: teile));
    }
  }
  // Erst wenn alles gesetzt ist: Modus und abhängige Felder kommen oft zusammen.
  sebPruefen(f, aenderungen.keys);
  return aus;
}

/// The control [name] as [einstellungenSetzen] expects it: the key of its row
/// and [value], or `{label: value}` if the row holds several controls. Null if
/// the form offers no such control, for example because Moodle has frozen it.
({String key, Object value})? settingOfControl(dom.Element form, String name, String value) {
  for (final z in formularZeilen(form)) {
    for (final s in z.steuer) {
      if (s.attributes['name'] != name) continue;
      return (key: z.schluessel, value: z.steuer.length == 1 ? value : {nameInZeile(s, form, z.steuer): value});
    }
  }
  return null;
}

/// Sets the target course of a subcourse. [value] names its number and its name;
/// both must meet in one choice the form offers. Never a silent choice, never
/// the own course, never none (#212).
Gesetzt _setTargetCourse(dom.Element form, Felder f, FormularZeile z, Object? value) {
  final number = value is Map ? int.tryParse('${value['kurs']}') : null;
  final name = value is Map ? value['name'] : null;
  if (number == null || name is! String || name.trim().isEmpty) {
    throw MoodleFehler('${z.label} (refcourse): Kursnummer und Kursname verlangt, als '
        '{"kurs": 12, "name": "Kursname"}. Nichts gespeichert.');
  }
  if ('$number' == f.where((e) => e.key == 'course').lastOrNull?.value) {
    throw MoodleFehler('${z.label}: Kurs $number ist der eigene Kurs. Nichts gespeichert.');
  }
  final select = z.steuer.single;
  final option = number <= 0
      ? null
      : select.querySelectorAll('option').where((o) => o.attributes['value'] == '$number').firstOrNull;
  if (option == null) {
    throw MoodleFehler('${z.label}: Kurs $number steht in diesem Formular nicht zur Auswahl '
        '(nicht vorhanden oder nicht erlaubt). Nichts gespeichert.');
  }
  final offered = _courseNameOfOption(domText(option));
  if (offered == null || !(textGleich(offered, name) || offered.toLowerCase().endsWith(' / ${name.trim().toLowerCase()}'))) {
    throw MoodleFehler('${z.label}: Der Name „$name" passt nicht zu Kurs $number, der hier „${domText(option)}" '
        'heißt. Nichts gespeichert.');
  }
  final before = steuerWert(select);
  setze(f, select.attributes['name']!, '$number');
  return Gesetzt(z.schluessel, z.label, before, domText(option), auswahlwert: '$number');
}

/// „Category / full name" of an option „Category / full name (short name)",
/// with white space joined; null without a short name. Hidden courses carry a
/// translated suffix after the short name („*hidden*"), so everything after the
/// last parenthesis goes. A suffix with parentheses of its own would leave the
/// short name standing: then no name matches, never a wrong one.
String? _courseNameOfOption(String option) {
  final s = option.replaceAll(RegExp(r'\s+'), ' ').trim();
  var depth = 0;
  for (var i = s.lastIndexOf(')'); i >= 0; i--) {
    if (s[i] == ')') depth++;
    if (s[i] == '(' && --depth == 0) return s.substring(0, i).trim();
  }
  return null;
}

/// The chosen target course in [f] as an approval shows it; null if the form
/// offers no such choice.
String? targetCourseText(dom.Element form, Felder f) {
  final number = f.where((e) => e.key == targetCourseKey).lastOrNull?.value;
  final option = form
      .querySelectorAll('select[name="$targetCourseKey"] option')
      .where((o) => o.attributes['value'] == number)
      .firstOrNull;
  return option == null ? null : '${domText(option)} (Kursnummer $number)';
}

/// Why a subcourse form must not be saved with the values [f], or null.
String? targetCourseBlocker(dom.Element form, Felder f) {
  String? value(String k) => f.where((e) => e.key == k).lastOrNull?.value;
  if (form.querySelector('[name="refcoursecurrent"]') != null) {
    return 'Unterkurs: Der bisherige Zielkurs ist nicht mehr wählbar. moocp ändert diesen Unterkurs nicht, '
        'damit der Zielkurs nicht still wechselt; die Lehrkraft ändert ihn in Moodle. Nichts gespeichert.';
  }
  final number = int.tryParse(value(targetCourseKey) ?? '') ?? 0;
  if (number <= 0 || '$number' == value('course')) {
    return 'Unterkurs: Es ist kein Zielkurs gewählt; den verlangt die Einstellung refcourse als '
        '{"kurs": Kursnummer, "name": "Kursname"}. Nichts gespeichert.';
  }
  return null;
}

/// Die Felder, die ein Speichern ändern soll: die von [einstellungenSetzen]
/// (Schlüssel wie dort), die Editorfelder [editoren] und mit [name] die von
/// [nameSetzen]. Alles andere hält die letzte Kontrolle an.
Set<String> geaenderteFelder(
  dom.Element form, {
  Iterable<String> einstellungen = const [],
  Iterable<String> editoren = const [],
  bool name = false,
}) {
  final zeilen = {for (final z in formularZeilen(form)) z.schluessel: z};
  return {
    for (final k in einstellungen) ...[
      k,
      for (final e in zeilen[k]?.steuer ?? const <dom.Element>[]) ?controlName(e),
      if (k == overallFeedbackKey) ...['feedbacktext', 'feedbackboundaries', overallFeedbackCounter],
      if (k == choiceOptionsKey) ...['option', 'limit', 'optionid', choiceOptionsCounter],
      if (k == gruppenauswahlSchluessel || k == gruppenlimitsSchluessel) ...[
        'serializedselectedgroups',
        for (final g in wahlgruppen(form) ?? const <Wahlgruppe>[]) 'group_${g.id}_limit',
      ],
    ],
    for (final k in editoren) '$k[text]',
    if (name) ...['name', 'title', 'name[value]', 'name[customize]', 'usedefaultname'],
  };
}
