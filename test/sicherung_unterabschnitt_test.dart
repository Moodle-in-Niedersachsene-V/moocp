// Offline prüfbar: sichern_auswahl in Abschnitten mit Unterabschnitten.
// Die Feldreihenfolge der Auswahlseite folgt dem Quelltext des Sicherungsplans von
// Moodle 4.5 und 5.1 (backup_plan_builder), nicht einer Messung: Unterabschnitt als
// Aktivität, dann sein Abschnitt mit seinen Aktivitäten, dann ohne Trennfeld weiter
// der Elternabschnitt.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/kurs.dart';
import 'package:moocp/moodle/sicherung.dart';
import 'package:moocp/moodle/sicherung_regeln.dart';

/// Abschnitt 200: Forum 1201, Unterabschnitt 1210 (Abschnitt 250: Seiten 1211,
/// 1212), Seite 1202, Unterabschnitt 1230 (Abschnitt 260: Seite 1231), Seite 1203.
/// Abschnitt 201: Seite 1220.
final kurs = kursAuswerten(12, {
  'cm': [
    for (final (id, modul, abschnitt, delegiert) in [
      (1201, 'forum', 200, 0),
      (1210, 'subsection', 200, 250),
      (1211, 'page', 250, 0),
      (1212, 'page', 250, 0),
      (1202, 'page', 200, 0),
      (1230, 'subsection', 200, 260),
      (1231, 'page', 260, 0),
      (1203, 'page', 200, 0),
      (1220, 'page', 201, 0),
    ])
      {'id': id, 'module': modul, 'name': 'ZZ $id', 'visible': true, 'sectionid': abschnitt, 'delegatesectionid': delegiert},
  ],
  'section': [
    {'id': 200, 'number': 1, 'title': 'Thema 1', 'visible': true, 'cmlist': [1201, 1210, 1202, 1230, 1203]},
    {'id': 201, 'number': 2, 'title': 'Thema 2', 'visible': true, 'cmlist': [1220]},
    {'id': 250, 'number': 3, 'title': 'Teil A', 'component': 'mod_subsection', 'visible': true, 'cmlist': [1211, 1212]},
    {'id': 260, 'number': 4, 'title': 'Teil B', 'component': 'mod_subsection', 'visible': true, 'cmlist': [1231]},
  ],
});

List<MapEntry<String, String>> seite({String stage = '2'}) {
  MapEntry<String, String> e(String k, String v) => MapEntry(k, v);
  Iterable<MapEntry<String, String>> teil(String name) =>
      [e('setting_${name}_included', '1'), e('setting_${name}_userinfo', '0')];
  return [
    e('stage', stage),
    e('setting_root_users', '0'),
    for (final name in [
      'section_section_200',
      'activity_forum_1201',
      'activity_subsection_1210',
      'section_section_250',
      'activity_page_1211',
      'activity_page_1212',
      'activity_page_1202',
      'activity_subsection_1230',
      'section_section_260',
      'activity_page_1231',
      'activity_page_1203',
      'section_section_201',
      'activity_page_1220',
    ])
      ...teil(name),
  ];
}

void main() {
  /// Was auf der Seite eingeschaltet ist, nach der Auswahl.
  ({Set<int> akt, Set<int> sek}) wahl({Set<int> cmids = const {}, Set<int> abschnitte = const {}}) {
    final g = gliederungVon(kurs);
    final neu = schemaWahl(seite(), cmids: cmids, abschnitte: abschnitte, gliederung: g)!;
    // Die Bestätigung (Schritt 4) mit genau diesen Werten muss zur Bestellung passen.
    final bestaetigt = [for (final x in neu) x.key == 'stage' ? const MapEntry('stage', '4') : x];
    expect(bestaetigungWahlFehler(bestaetigt, cmids: cmids, abschnitte: abschnitte, gliederung: g), isNull);
    Set<int> an(Map<int, String> m) => {for (final x in m.entries) if (x.value == '1') x.key};
    return (akt: an(eingeschlosseneAktivitaeten(neu)), sek: an(eingeschlosseneAbschnitte(neu)));
  }

  test('vor einem Unterabschnitt: nur die Aktivität und ihr Abschnitt', () {
    final w = wahl(cmids: {1201});
    expect(w.akt, {1201});
    expect(w.sek, {200});
  });

  test('hinter einem Unterabschnitt: der Elternabschnitt, nicht der Unterabschnitt', () {
    for (final cmid in [1202, 1203]) {
      final w = wahl(cmids: {cmid});
      expect(w.akt, {cmid});
      expect(w.sek, {200});
    }
  });

  test('in einem Unterabschnitt: Unterabschnitt und Elternabschnitt als Rahmen', () {
    final w = wahl(cmids: {1212});
    expect(w.akt, {1212, 1210});
    expect(w.sek, {250, 200});
  });

  test('zweiter Unterabschnitt hängt nicht am ersten', () {
    final w = wahl(cmids: {1231});
    expect(w.akt, {1231, 1230});
    expect(w.sek, {260, 200});
  });

  test('Unterabschnitt, als Aktivität oder als Abschnitt gewählt: samt Inhalt', () {
    for (final w in [wahl(cmids: {1230}), wahl(abschnitte: {260})]) {
      expect(w.akt, {1230, 1231});
      expect(w.sek, {260, 200});
    }
  });

  test('ganzer Elternabschnitt: alles darin, auch die Unterabschnitte', () {
    final w = wahl(abschnitte: {200});
    expect(w.akt, {1201, 1210, 1211, 1212, 1202, 1230, 1231, 1203});
    expect(w.sek, {200, 250, 260});
  });

  test('Aktivitäten, die die Auswahlseite nicht führt, werden nicht erwartet', () {
    final ohne = [for (final x in seite()) if (!x.key.contains('_1203_')) x];
    final w = auswahlAufSeite(ohne, cmids: {}, abschnitte: {200}, gliederung: gliederungVon(kurs));
    expect(w.aktivitaeten, isNot(contains(1203)));
  });

  test('ein gewählter Unterabschnitt bringt seinen Inhalt auch für die Lernlandkarten', () {
    expect(kurs.auswahlInhalt([1210], []), {1210, 1211, 1212});
    expect(kurs.auswahlInhalt([1202], [260]), {1202, 1231});
  });

  test('Rahmen wird getrennt vom Gewählten genannt', () {
    final w = auswahlAufSeite(seite(), cmids: {1212}, abschnitte: {}, gliederung: gliederungVon(kurs));
    expect(w.aktivitaeten, {1212});
    expect(w.abschnitte, isEmpty);
    expect(w.rahmenAktivitaeten, {1210});
    expect(w.rahmenAbschnitte, {250, 200});
  });
}
