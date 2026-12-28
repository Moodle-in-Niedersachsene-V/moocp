// Finding and repairing maps an earlier version wrote faulty (#806).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/lernlandkarte_entwurf.dart';

import 'hilfen/karten_doppel.dart';
import 'hilfen/map_skeleton.dart';
import 'hilfen/old_map.dart';
import 'hilfen/schreib_pruefstand.dart';

void main() {
  late KartenDoppel moodle;
  late SchreibPruefstand app;

  setUp(() async {
    moodle = KartenDoppel()
      ..svg = oldMapSvg()
      ..store = oldMapStore();
    app = await SchreibPruefstand.starten(moodle);
  });
  tearDown(() => app.stoppen());

  Future<String> read() => app.ohneFreigabe('aktivitaet_lesen', {'cmid': mapCmid});
  Map<String, dynamic> format() =>
      jsonDecode(File('${app.arbeitsordner}/cm-$mapCmid/lernlandkarte.json').readAsStringSync())
          as Map<String, dynamic>;
  Map<String, Object?> call([Map<String, Object?> args = const {'reparieren': true}]) => {
    'cmid': mapCmid,
    'name': mapName,
    ...args,
  };

  test('reading names what an old map lacks and shows its state', () async {
    final answer = await read();

    expect(
      answer,
      allOf(
        contains('Hintergrundbild nicht eingebunden'),
        contains('2 Wege in alter Form'),
        contains('Stilblock fehlt'),
        contains('Anzeigeschalter fehlen'),
        contains('altes Maß 1000 × 560'),
        contains('reparieren: true'),
      ),
    );
    expect(format()['wege'], hasLength(2));
    expect((format()['anzeige'] as Map)['beschriftung'], isTrue);
  });

  test('the repair rewrites an old map in place and keeps the old state', () async {
    final result = await app.mitFreigabe('lernlandkarte_aendern', call(), ja: true);

    expect(result.antwort, contains('verified: true'), reason: result.antwort);
    expect(result.anfrage.punkte.join('\n'), contains('1000 × 560 → 800 × 600'));
    expect(moodle.svg, allOf(contains('<image'), contains('@@PLUGINFILE@@/karte.png'), contains('<style')));
    expect(moodle.svg, contains('viewBox="0 0 800 600"'));
    expect(moodle.store, containsPair('mapid', oldMapMapid));
    expect(moodle.store, containsPair('usecheckmark', false));
    expect(moodle.store['paths'], [containsPair('fid', 'p1'), containsPair('sid', 'p3')]);
    expect([for (final o in moodle.store['places'] as List) (o as Map)['linkedActivity']], [102, 103, null]);
    expect(moodle.store['startingplaces'], ['p1']);
    expect(moodle.image.keys, ['karte.png']);

    await read();
    final state = format();
    // The places keep their spot in the picture: 1000 × 560 stretched to 800 × 600.
    expect([for (final o in state['orte'] as List) ((o as Map)['x'], o['y'])], [(80, 300), (400, 150), (720, 600)]);
    expect((state['orte'] as List).first['beschriftung'], {'dx': 27, 'dy': 6});
    expect((state['orte'] as List).last['titel'], 'ZZ Geplant');
    expect(state['farben'], {'ort': '#2563eb', 'besucht': '#26a269', 'linie': '#64748b', 'text': '#172554'});
    expect((state['anzeige'] as Map)['beschriftung'], isTrue);
    expect(await read(), isNot(contains('reparieren')));

    final backup = RegExp(r'liegt in (\S+) ').firstMatch(result.antwort)![1]!;
    expect(File('$backup/svgcode.svg').readAsStringSync(), contains('<rect id="learningmap-background-image"'));
    expect(File('$backup/placestore.json').readAsStringSync(), contains('"from":"p1"'));
    expect(File('$backup/bereiche/backgroundfile/karte.png').existsSync(), isTrue);

    expect(await app.ohneFreigabe('lernlandkarte_aendern', call()), startsWith('Nichts zu reparieren'));
  });

  test('after a save in Moodle the look stays the visible one, not the unused defaults of the editor', () async {
    moodle.store.addAll({'strokecolor': '#ffffff', 'textcolor': '#ffffff', 'showtext': false});

    await read();

    expect((format()['farben'] as Map)['linie'], '#64748b');
    expect((format()['anzeige'] as Map)['beschriftung'], isTrue);
  });

  test('changing an old map points to the repair', () async {
    final answer = await app.ohneFreigabe(
      'lernlandkarte_aendern',
      call({
        'karte': {
          'farben': {'linie': '#000000'},
        },
      }),
    );

    expect(answer, contains('reparieren: true'));
    expect(
      await app.ohneFreigabe('lernlandkarte_aendern', call({'reparieren': true, 'karte': <String, Object?>{}})),
      contains('reparieren steht allein'),
    );
    expect(moodle.schreibversuche, isEmpty);
  });

  test('hand-built maps, also from older plugin versions, and new maps are not reported', () async {
    final sound = KartenDoppel();
    final older = {...sound.store}..removeWhere((key, _) => const {'showtext', 'usecheckmark', 'pulse'}.contains(key));
    expect(mapDefects(sound.svg, sound.store), isEmpty);
    expect(mapDefects(sound.svg, older), isEmpty);

    final created = lernlandkarteEntwurfErzeugen(
      readMapDraft({
        'breite': 800,
        'orte': [
          {'id': 'p1', 'x': 1, 'y': 1},
        ],
        'wege': <Object?>[],
      }),
      skeleton: mapSkeleton(),
      nativesPlacestore: '{"mapid":"native-id","editmode":true}',
      imageUrl: 'karte.png',
      height: 450,
    );
    expect(mapDefects(created.svgcode, jsonDecode(created.placestore)), isEmpty);
  });
}
