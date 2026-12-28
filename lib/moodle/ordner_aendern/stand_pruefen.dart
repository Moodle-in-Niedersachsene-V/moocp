import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../artbeschreibung/arten.dart' show Aendern, artbeschreibung, artenMit, optionsOnlyTypes;
import '../choice_options.dart';
import '../elemente.dart';
import '../formular.dart';
import '../formular_lesen.dart';
import '../formular_transport.dart';
import '../geheimfelder.dart';
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';

/// Was beim Setzen von Gruppenauswahl und Gruppenlimits nicht offensichtlich ist.
String? ordnerLimitHinweis(String? modul, Map<String, Object?> einstellungen, Felder nachher) {
  if (modul == 'choice' && (einstellungen.containsKey(choiceOptionsKey) || einstellungen.containsKey('limitanswers'))) {
    return choiceLimitHint(nachher);
  }
  final wert = einstellungen[gruppenlimitsSchluessel];
  final auswahl = einstellungen.containsKey(gruppenauswahlSchluessel);
  if (modul != 'choicegroup' || (wert == null && !auswahl)) return null;
  final werte = [
    if (wert is Map) ...wert.values else ?wert,
    // Bei neuer Auswahl mit Begrenzung zählt jede gewählte Gruppe.
    if (auswahl && wertIn(nachher, 'limitanswers') == '1')
      for (final e in wahlgruppenWerte(nachher).entries)
        if (e.key != 'serializedselectedgroups') e.value,
  ];
  final hinweise = [
    if (wert != null && wertIn(nachher, 'limitanswers') != '1')
      'Hinweis: Die Limits wirken erst, wenn „limitanswers“ auf „Aktivieren“ steht.',
    if (werte.any((w) => int.tryParse('$w'.trim()) == 0))
      'Hinweis: Limit 0 heißt, in diese Gruppe kann sich niemand eintragen.',
  ];
  return hinweise.isEmpty ? null : hinweise.join('\n');
}

// Auch unreferenzierte Dateien prüfen: Ein Galerie-Upload darf nicht als
// erfolgreiche Beschreibungseinstellung verschwinden.
bool ordnerDateienGeaendert(String quelle, String stand) {
  Map<String, List<int>> lesen(String basis) => {
    for (final teil in ['dateien', 'bereiche'])
      if (Directory(p.join(basis, teil)).existsSync())
        for (final f in Directory(p.join(basis, teil)).listSync(recursive: true).whereType<File>())
          p.relative(f.path, from: basis): f.readAsBytesSync(),
  };
  final a = lesen(quelle), b = lesen(stand);
  return a.length != b.length || a.entries.any((e) =>
      !b.containsKey(e.key) || !gleicheBytes(e.value, b[e.key]!));
}

/// Whether the learning map in the folder was edited. `aendern` does not write
/// it and must not skip it silently.
bool ordnerKarteGeaendert(String quelle, String stand) {
  final lokal = File(p.join(quelle, 'lernlandkarte.json'));
  final gelesen = File(p.join(stand, 'lernlandkarte.json'));
  if (!lokal.existsSync() || !gelesen.existsSync()) return false;
  try {
    return jsonEncode(jsonDecode(lokal.readAsStringSync())) != jsonEncode(jsonDecode(gelesen.readAsStringSync()));
  } on FormatException {
    return true;
  }
}

String? ordnerElementText(List<int>? bytes) => bytes == null ? null : utf8.decode(bytes, allowMalformed: true);

/// Prüft ein frisch geholtes Formular gegen den Stand beim Lesen. Wirft,
/// wenn Moodle seither geändert wurde -- dann wird nichts überschrieben.
void ordnerPruefeStand(
  Formular f,
  Formularziel ziel,
  String stand,
  Map<String, String> standFelder,
  Iterable<String> bereiche,
  Iterable<String> einstellungen, {
  bool nurGruppeneinstellungen = false,
}) {
  final vorher = gespeichertesFormular(stand);
  final werte = vorher == null ? <MapEntry<String, String>>[] : formularFelder(vorher);
  final vorherModul = wertIn(werte, 'modulename');
  final nurGruppen = artenMit(Aendern.nurGruppen);
  final nurGruppenAenderung = nurGruppen.contains(f.modul) && vorherModul == f.modul &&
      nurGruppeneinstellungen && einstellungen.isNotEmpty &&
      einstellungen.every(artbeschreibung(f.modul)!.aenderbar.contains);
  if ((nurGruppen.contains(f.modul) || nurGruppen.contains(vorherModul)) && !nurGruppenAenderung) {
    throw MoodleFehler(
      '${typName(nurGruppen.contains(f.modul) ? f.modul : vorherModul)}: Nur Gruppenmodus (groupmode), Gruppierung (groupingid) und Voraussetzungen (availabilityconditionsjson) bestehender Aktivitäten können geändert werden; keine Texte, Dateien oder anderen Einstellungen. Bei geänderter Aktivitätsart neu lesen.',
    );
  }
  if (nurGruppenAenderung && (wertIn(werte, 'name') != f.name ||
      wertIn(werte, 'course') != '${f.kurs}' ||
      wertIn(f.felder, 'update') != '${ziel.id}')) {
    throw MoodleFehler(
      '${typName(f.modul)}: Name, Kurs oder Aktivitätsart stimmen nicht mehr mit dem gelesenen Stand überein. Nichts geändert.',
    );
  }
  if (ziel.art == Zielart.aktivitaet &&
      !artenMit(Aendern.alleEinstellungen).contains(f.modul) &&
      !optionsOnlyTypes.contains(f.modul) &&
      !nurGruppenAenderung) {
    throw MoodleFehler(
      // Unterabschnitt has next to nothing to change, so it is not advertised.
      'Ändern geht bisher für ${artenMit(Aendern.alleEinstellungen).where((m) => m != 'subsection').map(typName).join(", ")}; '
      '${ziel.bezeichnung} ist ${typName(f.modul)}.',
    );
  }
  if (fieldKind(ziel, wertIn(werte, 'qtype')) == Feldart.stackQuestion &&
      fieldKind(ziel, wertIn(f.felder, 'qtype')) != Feldart.stackQuestion) {
    throw MoodleFehler('${ziel.bezeichnung} ist in Moodle keine STACK-Frage. Neu lesen; nichts gespeichert.');
  }
  if (optionsOnlyTypes.contains(f.modul) || optionsOnlyTypes.contains(vorherModul)) {
    if (f.modul != vorherModul || vorher == null ||
        wertIn(werte, 'course') != '${f.kurs}' ||
        wertIn(f.felder, 'update') != '${ziel.id}') {
      throw MoodleFehler('Aktivitätsart oder Kurs geändert. Neu lesen; nichts gespeichert.');
    }
    if (f.modul == 'choicegroup' && einstellungen.contains('generallimitation')) {
      throw MoodleFehler(
        'Gruppenwahl: Das Feld „generallimitation“ speichert Moodle nicht – '
        'es füllt im Browser nur die Gruppenlimits. Stattdessen die Einstellung „gruppenlimits“ setzen '
        '(eine Zahl für alle ausgewählten Gruppen oder {Gruppenname: Zahl}). Nichts gespeichert.',
      );
    }
    if (bereiche.isNotEmpty) {
      throw MoodleFehler('${typName(f.modul)}: Bilder und Dateien können nicht geändert werden. Nichts gespeichert.');
    }
    if (f.modul == 'choicegroup' && !gleicheWahlgruppen(werte, f.felder)) {
      throw MoodleFehler('Gruppenauswahl oder Gruppenlimits seit dem Lesen geändert. Nichts gespeichert; neu lesen.');
    }
  }
  const hinweis =
      'Nichts überschrieben. Erst neu lesen und die Änderung auf dem neuen Stand aufbauen.';
  if (f.modul == 'subcourse') {
    // Before anyone is asked; [absenden] holds the same rule for every path.
    // A missing target may be chosen now, a lost one is never replaced.
    final blocker = targetCourseBlocker(f.form, f.felder);
    final picksNew = einstellungen.contains(targetCourseKey) &&
        f.form.querySelector('[name="refcoursecurrent"]') == null;
    if (blocker != null && !picksNew) throw MoodleFehler(blocker);
    final file = File(p.join(stand, 'einstellungen.json'));
    final readCourse = [
      if (file.existsSync())
        for (final e in jsonDecode(file.readAsStringSync()) as List)
          if (e['schluessel'] == targetCourseKey) e['auswahlwert'],
    ].firstOrNull;
    if (readCourse != null && readCourse != wertIn(f.felder, targetCourseKey)) {
      throw MoodleFehler('Der Zielkurs wurde in Moodle seit dem Lesen geändert. $hinweis');
    }
  }
  for (final e in standFelder.entries) {
    if (normalisiert(f.text(e.key) ?? '') != normalisiert(e.value)) {
      throw MoodleFehler(
        '${e.key} wurde in Moodle seit dem Lesen geändert. $hinweis',
      );
    }
  }
  if (bereiche.isNotEmpty) {
    final datei = File(p.join(stand, 'dateibereiche.json'));
    final alt = datei.existsSync()
        ? jsonDecode(datei.readAsStringSync()) as List
        : const [];
    // Name, Größe und Änderungszeit: Die Größe allein ließe eine Änderung
    // durch, die gleich lang ist -- bei einer Textdatei keine Seltenheit.
    // „datemodified" stammt von der Datei, nicht vom Entwurfsbereich, und
    // bleibt über mehrere Formularaufrufe gleich (gemessen 05.10.2026).
    String liste(Object? l) => [
      for (final e in (l as List?) ?? const [])
        if (e is Map)
          '${e['filepath']}${e['filename']}:${e['size']}:${e['datemodified']}',
    ].join('|');
    for (final b in bereiche) {
      final vorher = alt
          .whereType<Map>()
          .where((x) => '${x['target']}' == 'id_$b')
          .firstOrNull;
      if (liste(vorher?['list']) != liste(f.bereiche[b]?['list'])) {
        throw MoodleFehler(
          'Dateibereich $b wurde in Moodle seit dem Lesen geändert. $hinweis',
        );
      }
    }
  }
  if (einstellungen.isNotEmpty) {
    final datei = File(p.join(stand, 'einstellungen.json'));
    final alt = {
      if (datei.existsSync())
        for (final e in jsonDecode(datei.readAsStringSync()) as List)
          // An unchecked setting has no stored value to compare or to name (E50).
          if (e['ungeprueft'] != true) '${e['schluessel']}': '${e['wert']}',
    };
    final jetzt = {
      for (final e in einstellungenLesen(f.form)) e.schluessel: e.wert,
    };
    for (final k in einstellungen) {
      if (alt.containsKey(k) && alt[k] != jetzt[k]) {
        // The message reaches the log: never with a password (A4).
        final werte = kennwortSchluessel.hasMatch(k) ? '' : ' („${alt[k]}" -> „${jetzt[k]}")';
        throw MoodleFehler(
          'Einstellung $k wurde in Moodle seit dem Lesen geändert$werte. $hinweis',
        );
      }
    }
  }
}
