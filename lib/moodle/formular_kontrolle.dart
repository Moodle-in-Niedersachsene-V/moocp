// Gespeichert wird nur, was geändert werden soll (E50): die letzte Kontrolle
// vor dem Absenden eines Einstellungsformulars und der Vergleich aller übrigen
// Felder danach. Was Moodle selbst neu vergibt oder mitändert, steht hier und
// in den Artbeschreibungen, sonst nirgends.

import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'artbeschreibung/arten.dart' show artbeschreibung;
import 'formular.dart';
import 'moodle_antwort.dart';

/// Was Moodle bei jedem Laden oder Speichern selbst vergibt.
bool _vonMoodleVergeben(String feld) =>
    // Schlüssel der Sitzung (lib/sessionlib.php, sesskey).
    feld == 'sesskey' ||
    // Kennzeichen, dass ein Formular abgeschickt wurde, und aufgeklappte
    // Bereiche (lib/formslib.php).
    feld.startsWith('_qf__') ||
    feld.startsWith('mform_isexpanded') ||
    // Nummer des Entwurfsbereichs, bei jedem Laden neu (file_prepare_draft_area).
    istEntwurfsId(feld) ||
    // Zählt beim Speichern hoch (page, folder, resource: `$data->revision++`).
    feld == 'revision' ||
    // 0 oder 1 je nachdem, ob es schon Abschlussstände gibt
    // (completion/classes/form/form_trait.php, definition_after_data).
    feld == 'completionunlocked';

/// Was Moodle mit einer Änderung zwangsläufig mitändert, bei jeder Art:
/// Ohne automatischen Abschluss fallen seine Regeln weg (course/modlib.php,
/// moodleform_mod::data_postprocessing).
const Map<String, Set<String>> _mitgeaendert = {
  'completion': {r'^completion(?!expected)'},
};

/// Editorbilder zeigen auf den Entwurfsbereich.
final _entwurf = RegExp(r'draftfile\.php/\d+/user/draft/\d+/');
final _datumsteil = RegExp(r'^(.*)\[(day|month|year|hour|minute)\]$');

bool _leererBaum(String wert) {
  try {
    if (jsonDecode(wert) case {'c': []}) return true;
    return false;
  } on FormatException {
    return false;
  }
}

/// Moodle speichert einen leeren Baum der Voraussetzungen als leeres Feld
/// (availability/classes/info.php).
String _wert(String feld, String wert) {
  if (feld == 'availabilityconditionsjson' && _leererBaum(wert)) return '';
  // Leer beim Anlegen; nach dem Nachladen weiterer Felder schreibt PARAM_INT
  // eine 0 hinein (course/moodleform_mod.php).
  if (wert == '0' && const {'coursemodule', 'instance'}.contains(feld)) return '';
  return wert.replaceAll(_entwurf, 'draftfile.php/');
}

/// Die Namen der Felder, deren Werte sich zwischen [vorher] und [nachher]
/// unterscheiden, ohne die Felder aus [aendert] (samt `name[…]`) und ohne das,
/// was Moodle selbst vergibt. [bereiche] sind die Dateibereiche: Ihr Feld
/// trägt nur die Entwurfsnummer. [gespeichert]: [nachher] ist nach dem
/// Speichern gelesen; dann zählt auch nicht, was Moodle dabei mitändert.
List<String> uebrigeFelderAbweichung(
  Felder vorher,
  Felder nachher, {
  Set<String> aendert = const {},
  Set<String> bereiche = const {},
  bool gespeichert = true,
}) {
  Map<String, List<String>> gruppiert(Felder f) {
    final m = <String, List<String>>{};
    for (final e in f) {
      (m[e.key] ??= []).add(_wert(e.key, e.value));
    }
    return m;
  }

  final a = gruppiert(vorher);
  final b = gruppiert(nachher);
  final modul = (a['modulename'] ?? b['modulename'])?.lastOrNull;
  final art = modul == null ? null : artbeschreibung(modul);
  final anlegen = !const {null, '', '0'}.contains(a['add']?.lastOrNull);
  final mit = [
    if (gespeichert)
      for (final m in [_mitgeaendert, ?art?.mitgeaendert])
        for (final e in m.entries)
          if (e.key.isEmpty || aendert.contains(e.key)) ...e.value.map(RegExp.new),
  ];

  bool zaehltNicht(String k) {
    if (_vonMoodleVergeben(k) || bereiche.contains(k)) return true;
    if (const {'submitbutton', 'submitbutton2'}.contains(k)) return true;
    if (aendert.any((n) => k == n || k.startsWith('$n['))) return true;
    if (anlegen && (art?.neuBeimAnlegen.contains(k) ?? false)) return true;
    // Ein ausgeschaltetes Datum zeigt die Uhrzeit des Ladens
    // (lib/form/datetimeselector.php). Ein- und Ausschalten zählt selbst.
    final datum = _datumsteil.firstMatch(k)?[1];
    final requiredRatingDate = modul == 'ratingallocate' &&
        const {'accesstimestart', 'accesstimestop'}.contains(datum);
    if (datum != null && !requiredRatingDate && !a.containsKey('$datum[enabled]') && !b.containsKey('$datum[enabled]')) return true;
    return mit.any((m) => m.hasMatch(k));
  }

  return [
    for (final k in {...a.keys, ...b.keys})
      if (a[k]?.join('\u0000') != b[k]?.join('\u0000') && !zaehltNicht(k)) k,
  ]..sort();
}

/// Die Abweichungen [felder] für die Antwort, mit den Beschriftungen aus
/// [form]. Werte nur mit [nachher] und nur bei beschriebenen Einstellungen:
/// In anderen Feldern können Namen stehen (A1). Geheime Werte liest
/// [einstellungenLesen] gar nicht erst.
String abweichungsText(dom.Element form, List<String> felder, {List<Einstellung>? nachher}) {
  final zeilen = zeilenJeFeld(form);
  final art = artbeschreibung(formularFelder(form).where((e) => e.key == 'modulename').lastOrNull?.value ?? '');
  final vorher = nachher == null ? const <Einstellung>[] : einstellungenLesen(form);
  String? wert(List<Einstellung> e, String k) => e.where((x) => x.schluessel == k).firstOrNull?.wert;
  return {
    for (final feld in felder)
      if (zeilen[feld] case final z?)
        () {
          final name = '„${z.label}" (${z.schluessel})';
          if (nachher == null || art?.einstellung(z.schluessel) == null) return name;
          final alt = wert(vorher, z.schluessel), neu = wert(nachher, z.schluessel);
          return alt == null || neu == null || alt == neu ? name : '$name: $alt → $neu';
        }()
      else
        feld,
  }.join(', ');
}

/// Die letzte Kontrolle: Lädt das Formular, das [formular] speichern will,
/// frisch und bricht ab, wenn mehr abweicht als [aendert]. Alles, was hier
/// wirft, heißt: nichts gesendet. [ausgang]: Felder aus [aendert], die in
/// Moodle noch diesen Wert vor der Änderung haben müssen.
Future<void> letzteKontrolle(
  Future<Antwort> Function(String pfad) lesen,
  Felder formular,
  Set<String>? aendert, {
  Map<String, String> ausgang = const {},
}) async {
  Never ablehnen(String grund) => throw FormularAbgelehnt('Nichts gesendet: $grund');
  if (aendert == null) ablehnen('Für dieses Speichern fehlt die Angabe, welche Einstellungen sich ändern sollen.');
  final w = {for (final e in formular) e.key: e.value};
  final add = w['add'] ?? '';
  final String adresse;
  if (add.isNotEmpty && add != '0') {
    adresse = '/course/modedit.php?add=$add&type=&course=${w['course']}&section=${w['section']}&return=0&sr=0';
  } else if (w['update'] case final update? when update.isNotEmpty && update != '0') {
    adresse = '/course/modedit.php?update=$update';
  } else {
    ablehnen('Das Formular nennt nicht, welche Aktivität es speichert.');
  }
  final Antwort r;
  try {
    r = await lesen(adresse);
  } on SitzungAbgelaufen {
    rethrow;
  } on SsoSitzungAbgelaufen {
    rethrow;
  } on SchutzPruefung {
    rethrow;
  } on NichtAngemeldet {
    rethrow;
  } on MoodleFehler catch (x) {
    ablehnen('Das Formular ließ sich vor dem Absenden nicht noch einmal laden. ${x.meldung}');
  }
  final form = r.status == 200 ? hauptformular(html_parser.parse(r.text)) : null;
  if (form == null) ablehnen('Moodle liefert das Formular vor dem Absenden nicht noch einmal (HTTP ${r.status}).');
  final frisch = formularFelder(form);
  // Hat lesen neu angemeldet, gilt das ausgefüllte Formular nicht mehr.
  final sesskey = {for (final e in frisch) e.key: e.value}['sesskey'];
  if (sesskey != null && w['sesskey'] != null && sesskey != w['sesskey']) {
    throw SitzungAbgelaufen();
  }
  final abweichend = uebrigeFelderAbweichung(
    frisch,
    formular,
    aendert: aendert,
    bereiche: {for (final b in dateibereiche(r.text)) '${b['target'] ?? ''}'.replaceFirst('id_', '')},
    gespeichert: false,
  );
  final jetzt = {for (final e in frisch) e.key: e.value};
  abweichend.addAll([
    for (final e in ausgang.entries)
      if (_wert(e.key, jetzt[e.key] ?? '') != _wert(e.key, e.value)) e.key,
  ]);
  if (abweichend.isNotEmpty) {
    ablehnen('Außer den gewollten Einstellungen weichen weitere vom Formular in Moodle ab: '
        '${abweichungsText(form, abweichend)}. Neu lesen und neu planen.');
  }
}
