// Fortschrittsliste mit aus Kursaktivitäten übernommenen Einträgen (#143):
// lesen, aus- und einblenden (gebündelt), Pflicht/optional, Abweisungen.
// Der Aufbau der Seite folgt dem Quelltext von mod_checklist; auf einer Instanz
// ist er nicht gemessen.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/fortschrittsliste_doppel.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _seite = '/mod/checklist/edit.php';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late FortschrittslisteDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = FortschrittslisteDoppel(basispfad: basispfad);
    // Eine gemischte Liste: eigene Einträge (1 bis 3) und übernommene.
    doppel.uebernommenAnlegen(10, 'ZZ Thema A', zustand: 'ueberschrift');
    doppel.uebernommenAnlegen(11, 'ZZ Aufgabe 1', cmid: 4101);
    doppel.uebernommenAnlegen(12, 'ZZ Aufgabe 2', zustand: 'optional', cmid: 4102);
    doppel.uebernommenAnlegen(13, 'ZZ Thema B', zustand: 'ueberschrift');
    doppel.uebernommenAnlegen(14, 'ZZ Aufgabe 3', cmid: 4103);
    doppel.uebernommenAnlegen(15, 'ZZ Verborgene Aktivität', sicht: 'moodle', cmid: 4104);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> auftrag(List<Map<String, Object?>> aktionen) =>
      {'cmid': listeCmid, 'name': listeName, 'aktionen': aktionen};

  Future<({FreigabeAnfrage anfrage, String antwort})> mit(List<Map<String, Object?>> aktionen, {bool ja = true}) =>
      stand.mitFreigabe('fortschrittsliste_aendern', auftrag(aktionen), ja: ja);

  String sicht(int id) => doppel.uebernommen[id]!;

  test('Lesen: eigene und übernommene Einträge mit Herkunft, Aktivität und Sichtbarkeit', () async {
    doppel.uebernommen[12] = 'ausgeblendet';
    final antwort = await stand.ohneFreigabe('fortschrittsliste_lesen', {'cmid': listeCmid});
    expect(antwort, contains('9 Einträge, davon 6 aus Kursaktivitäten übernommen'));
    expect(antwort, contains('1 „ZZ Planen" [pflicht]\n'));
    expect(antwort, contains('10 „ZZ Thema A" [ueberschrift] übernommen\n'));
    expect(antwort, contains('11 „ZZ Aufgabe 1" [pflicht] übernommen (Aktivität 4101)'));
    expect(antwort, contains('12 „ZZ Aufgabe 2" [optional] übernommen (Aktivität 4102), ausgeblendet'));
    expect(antwort, contains('15 „ZZ Verborgene Aktivität" [pflicht] übernommen (Aktivität 4104), durch Moodle verborgen'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Ausblenden gebündelt: eine Anfrage für alle, zurückgelesen, verified', () async {
    final a = await mit([
      {'art': 'ausblenden', 'eintraege': [11, 14]},
    ]);
    expect(a.antwort, contains('verified: true'));
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.anfrage.punkte.join('\n'), contains('Aus der Liste ausblenden: „ZZ Aufgabe 1", „ZZ Aufgabe 3"'));
    expect(a.anfrage.punkte.join('\n'), contains('Wertung der Liste neu'));
    expect(doppel.schreibversuche, [_seite]);
    expect([sicht(11), sicht(12), sicht(14)], ['ausgeblendet', 'sichtbar', 'ausgeblendet']);
  });

  test('Schon ausgeblendete werden nicht noch einmal umgeschaltet', () async {
    doppel.uebernommen[11] = 'ausgeblendet';
    final a = await mit([
      {'art': 'ausblenden', 'eintraege': [11, 12]},
    ]);
    expect(a.antwort, contains('verified: true'));
    expect([sicht(11), sicht(12)], ['ausgeblendet', 'ausgeblendet']);
    expect(doppel.schreibversuche, [_seite]);
  });

  test('Alles schon im Zielzustand: nichts gesendet, verified', () async {
    final a = await mit([
      {'art': 'einblenden', 'eintraege': [11, 12]},
    ]);
    expect(a.antwort, contains('verified: true'));
    expect(a.antwort, contains('schon so, nichts gesendet'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Einblenden stellt den Zustand wieder her', () async {
    doppel.uebernommen[11] = 'ausgeblendet';
    final a = await mit([
      {'art': 'einblenden', 'eintrag': 11},
    ]);
    expect(a.antwort, contains('verified: true'));
    expect(sicht(11), 'sichtbar');
  });

  test('Eine Überschrift nimmt ihre Einträge mit; die Freigabe nennt sie', () async {
    final a = await mit([
      {'art': 'ausblenden', 'eintraege': [10]},
    ]);
    expect(a.anfrage.punkte.join('\n'), contains('Mitbetroffen, weil eine Überschrift ihre Einträge mitnimmt: „ZZ Aufgabe 1", „ZZ Aufgabe 2"'));
    expect(a.antwort, contains('verified: true'));
    expect([sicht(10), sicht(11), sicht(12), sicht(13), sicht(14)],
        ['ausgeblendet', 'ausgeblendet', 'ausgeblendet', 'sichtbar', 'sichtbar']);
  });

  test('Überschrift und ihr Eintrag zusammen: der Eintrag wird nicht zurückgeschaltet', () async {
    final a = await mit([
      {'art': 'ausblenden', 'eintraege': [11, 10]},
    ]);
    expect(a.antwort, contains('verified: true'));
    expect([sicht(10), sicht(11), sicht(12)], ['ausgeblendet', 'ausgeblendet', 'ausgeblendet']);
    expect(doppel.schreibversuche, [_seite]);
  });

  for (final (art, start, ziel) in [
    ('einblenden', 'sichtbar', 'sichtbar'),
    ('ausblenden', 'ausgeblendet', 'ausgeblendet'),
  ]) {
    test('Überschrift schon im Ziel: $art nimmt abweichende Einträge trotzdem mit', () async {
      final anders = start == 'sichtbar' ? 'ausgeblendet' : 'sichtbar';
      doppel.uebernommen.addAll({10: start, 11: anders, 12: start});
      final a = await mit([
        {'art': art, 'eintraege': [10]},
      ]);
      expect(a.anfrage.punkte.join('\n'), contains('Mitbetroffen, weil eine Überschrift ihre Einträge mitnimmt: „ZZ Aufgabe 1"'));
      expect(a.antwort, contains('verified: true'));
      expect([sicht(10), sicht(11), sicht(12)], [ziel, ziel, ziel]);
      expect(doppel.schreibversuche, [_seite]);
    });
  }

  test('Freigabe rechnet mit dem Stand nach den vorherigen Aktionen', () async {
    doppel.uebernommen[11] = 'ausgeblendet';
    final a = await mit([
      {'art': 'einblenden', 'eintraege': [11]},
      {'art': 'optional', 'eintrag': 11},
      {'art': 'einblenden', 'eintraege': [10]},
      {'art': 'ausblenden', 'eintraege': [11, 12]},
    ]);
    // Aktion 3 ist wirklich schon so, Aktion 4 schaltet um.
    expect(a.anfrage.punkte[3], contains('Schon so'));
    expect(a.anfrage.punkte.last, isNot(contains('Schon so')));
    expect(a.antwort, contains('verified: true'));
    expect(doppel.eintrag(11).zustand, 'optional');
    expect([sicht(11), sicht(12)], ['ausgeblendet', 'ausgeblendet']);
  });

  test('Pflicht und optional bei übernommenen Einträgen; schon so wird nicht gesendet', () async {
    final a = await mit([
      {'art': 'optional', 'eintrag': 11},
      {'art': 'pflicht', 'eintrag': 12},
      {'art': 'optional', 'eintrag': 14},
      {'art': 'optional', 'eintrag': 14},
    ]);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.eintrag(11).zustand, 'optional');
    expect(doppel.eintrag(12).zustand, 'pflicht');
    expect(doppel.eintrag(14).zustand, 'optional');
    expect(doppel.schreibversuche, hasLength(3));
  });

  group('Abweisungen vor der Freigabe, nichts geschrieben', () {
    Future<void> abgewiesen(List<Map<String, Object?>> aktionen, Matcher text) async {
      final antwort = await stand.ohneFreigabe('fortschrittsliste_aendern', auftrag(aktionen));
      expect(antwort, text);
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    }

    test('loeschen verweist auf ausblenden', () => abgewiesen([
          {'art': 'loeschen', 'eintrag': 11},
        ], allOf(contains('lässt sich nicht löschen'), contains('ausblenden'))));

    test('aendern, hoch und ueberschrift gehen nicht', () async {
      for (final a in [
        {'art': 'aendern', 'eintrag': 11, 'text': 'ZZ Neu'},
        {'art': 'hoch', 'eintrag': 11},
        {'art': 'ueberschrift', 'eintrag': 11},
      ]) {
        await abgewiesen([a], contains('Kursaktivität'));
      }
    });

    test('eigener Eintrag: ausblenden gibt es nicht', () => abgewiesen([
          {'art': 'ausblenden', 'eintraege': [1]},
        ], contains('eigener Eintrag')));

    test('Aktivität in Moodle verborgen: nur anzeigen', () => abgewiesen([
          {'art': 'einblenden', 'eintraege': [15]},
        ], contains('in Moodle verborgen')));

    test('Eintrag gibt es nicht', () => abgewiesen([
          {'art': 'ausblenden', 'eintraege': [99]},
        ], contains('Eintrag 99 gibt es nicht')));

    test('Überschrift bleibt Überschrift', () => abgewiesen([
          {'art': 'optional', 'eintrag': 10},
        ], contains('bleibt eine Überschrift')));

    test('in Moodle verborgen: auch pflicht und optional abgewiesen', () async {
      for (final zustand in ['pflicht', 'optional']) {
        doppel.aendern(15, zustand: zustand);
        for (final art in ['pflicht', 'optional']) {
          await abgewiesen([
            {'art': art, 'eintrag': 15},
          ], allOf(contains('in Moodle verborgen'), isNot(contains('Erst einblenden'))));
        }
      }
    });

    test('ausgeblendeter Pflichteintrag: erst einblenden', () async {
      doppel.uebernommen[11] = 'ausgeblendet';
      await abgewiesen([
        {'art': 'optional', 'eintrag': 11},
      ], contains('Erst einblenden'));
    });
  });

  test('Abgelehnte Freigabe: nichts geschrieben', () async {
    final a = await mit([
      {'art': 'ausblenden', 'eintraege': [11]},
    ], ja: false);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(doppel.schreibversuche, isEmpty);
    expect(sicht(11), 'sichtbar');
  });

  test('Stand während der Freigabe geändert: Abbruch vor dem Schreiben', () async {
    final a = await stand.mitFreigabe(
      'fortschrittsliste_aendern',
      auftrag([
        {'art': 'ausblenden', 'eintraege': [11]},
      ]),
      ja: true,
      waehrenddessen: () => doppel.uebernommen[14] = 'ausgeblendet',
    );
    expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Moodle meldet Erfolg ohne Wirkung: die Antwort nennt die Abweichung', () async {
    doppel.schreibenOhneWirkung = true;
    final a = await mit([
      {'art': 'ausblenden', 'eintraege': [11]},
    ]);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Moodle hat die Liste nicht geändert'));
    expect(stand.sperren, isEmpty);
  });

  test('Moodle blendet einen anderen Eintrag aus: berichtet, verified: false', () async {
    final alt = doppel.formulare[_seite]!;
    doppel.formulare[_seite] = SeitenFormular((q, felder) {
      alt.speichern(q, felder);
      doppel.uebernommen[14] = 'ausgeblendet';
    }, zeigtSeite: true);
    final a = await mit([
      {'art': 'ausblenden', 'eintraege': [11]},
    ]);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Eintrag 14'));
  });

  test('Keine Antwort beim Senden: Ausgang unklar, gesperrt, keine Wiederholung', () async {
    doppel.ohneAntwortAb = 1;
    final a = await mit([
      {'art': 'ausblenden', 'eintraege': [11]},
    ]);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(stand.sperren, hasLength(1));
    final zweite = await stand.ohneFreigabe('fortschrittsliste_aendern', auftrag([
      {'art': 'ausblenden', 'eintraege': [11]},
    ]));
    expect(zweite, contains('aendern_status'));
    expect(doppel.schreibversuche, hasLength(1));
  });
}
