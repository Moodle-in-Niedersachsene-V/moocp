// Changing an existing Lernlandkarte through `lernlandkarte_aendern` (#805).
// Name check, state check, E37 and the refused approval: schreib_vertrag.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/karten_doppel.dart';
import 'hilfen/map_skeleton.dart';
import 'hilfen/schreib_pruefstand.dart';

void main() {
  late KartenDoppel moodle;
  late SchreibPruefstand app;

  setUp(() async {
    moodle = KartenDoppel();
    app = await SchreibPruefstand.starten(moodle);
    await app.ohneFreigabe('aktivitaet_lesen', {'cmid': mapCmid});
  });
  tearDown(() => app.stoppen());

  String folder() => '${app.arbeitsordner}/cm-$mapCmid';
  Map<String, dynamic> read() =>
      jsonDecode(File('${folder()}/lernlandkarte.json').readAsStringSync()) as Map<String, dynamic>;
  void write(Map<String, dynamic> state) => File('${folder()}/lernlandkarte.json').writeAsStringSync(jsonEncode(state));
  Map<String, Object?> call(Map<String, Object?> args) => {'cmid': mapCmid, 'name': mapName, ...args};

  test('read and written back unchanged: nothing is sent', () async {
    final state = read();
    expect(state['orte'], hasLength(3));
    expect((state['wege'] as List).first['bogen'], {'x': 200, 'y': 75});

    for (final args in [
      {'ordner': folder()},
      {'ordner': folder(), 'vollstaendig': true},
      {'karte': state},
    ]) {
      expect(await app.ohneFreigabe('lernlandkarte_aendern', call(args)), startsWith('Nichts zu ändern'));
    }
    expect(moodle.schreibversuche, isEmpty);
  });

  test('a hand-built map changes only where asked, and the old state can be written back', () async {
    final before = read();
    final state = read();
    final places = state['orte'] as List;
    (places[1] as Map)['x'] = 320;
    places.removeAt(2);
    places.add({
      'id': 'p4',
      'x': 700,
      'y': 400,
      'ziel': {'cmid': 103, 'name': 'ZZ Zweite Seite'},
    });
    (state['wege'] as List)
      ..removeAt(1)
      ..add({'von': 'p2', 'nach': 'p4'});
    (state['farben'] as Map)['linie'] = '#222222';
    write(state);

    final result = await app.mitFreigabe(
      'lernlandkarte_aendern',
      call({'ordner': folder(), 'vollstaendig': true}),
      ja: true,
    );

    expect(result.antwort, contains('verified: true'), reason: result.antwort);
    expect(
      result.anfrage.punkte.join('\n'),
      allOf(
        contains('eigene Abschlussregel'),
        contains('Weg p2–p3 entfernt'),
        contains('Ort p3 entfernt'),
        contains('Ort p2 „ZZ Geplant": verschoben von (300, 100) nach (320, 100)'),
        contains('Ort p4 neu'),
        contains('ZZ Zweite Seite'),
        contains('Farbe linie: #ffffff → #222222'),
      ),
    );
    expect(moodle.store['zzEigenes'], 'bleibt');
    expect(moodle.store['targetplaces'], isEmpty);
    expect(moodle.svg, allOf(contains('zzDeko'), contains('data-zz="1"'), isNot(contains('id="p3"'))));
    // The bent path follows the moved place and keeps its bow.
    expect(read()['wege'], [
      {
        'von': 'p0',
        'nach': 'p2',
        'bogen': {'x': 200, 'y': 75},
      },
      {'von': 'p2', 'nach': 'p4'},
    ]);

    final backup = RegExp(r': (\S+) — zurück').firstMatch(result.antwort)![1]!;
    expect(File('$backup/bereiche/backgroundfile/karte.png').existsSync(), isTrue);
    final restored = await app.mitFreigabe(
      'lernlandkarte_aendern',
      call({'ordner': backup, 'vollstaendig': true}),
      ja: true,
    );
    expect(restored.antwort, contains('verified: true'), reason: restored.antwort);
    expect(read(), before);
  });

  test('a target outside the course stays while something else changes', () async {
    ((moodle.store['places'] as List).first as Map)['linkedActivity'] = 999;
    await app.ohneFreigabe('aktivitaet_lesen', {'cmid': mapCmid});

    final result = await app.mitFreigabe(
      'lernlandkarte_aendern',
      call({
        'karte': {
          'orte': [
            {'id': 'p2', 'x': 320},
          ],
        },
      }),
      ja: true,
    );

    expect(result.antwort, contains('verified: true'), reason: result.antwort);
    expect((moodle.store['places'] as List).first, containsPair('linkedActivity', 999));
  });

  test('a new background image replaces the old one and sets the height', () async {
    final image = File('${folder()}/bereiche/backgroundfile/karte.png');
    image.writeAsBytesSync(pngHeader(800, 450));

    final result = await app.mitFreigabe('lernlandkarte_aendern', call({'ordner': folder()}), ja: true);

    expect(result.antwort, contains('verified: true'), reason: result.antwort);
    expect(result.anfrage.punkte.last, contains('Neues Hintergrundbild „karte.png" (800 × 450)'));
    expect(moodle.image['karte.png'], pngHeader(800, 450));
    expect(moodle.store['height'], 450);
  });

  test('a map changed in Moodle since the reading is not overwritten', () async {
    final state = read();
    (state['orte'] as List).first['x'] = 150;
    write(state);
    moodle.store['showall'] = true;

    final answer = await app.ohneFreigabe('lernlandkarte_aendern', call({'ordner': folder()}));

    expect(answer, contains('seit dem Lesen geändert'));
    expect(moodle.schreibversuche, isEmpty);
  });

  test('what the format cannot keep stops the change before writing', () async {
    for (final (change, message) in [
      (
        {
          'orte': [
            {
              'id': 'p0',
              'ziel': {'cmid': 104, 'name': 'ZZ Andere Karte'},
            },
          ],
        },
        'eine Lernlandkarte kann kein Ziel sein',
      ),
      ({'breite': 1000}, 'braucht "breite": 800'),
    ]) {
      expect(await app.ohneFreigabe('lernlandkarte_aendern', call({'karte': change})), contains(message));
    }
    moodle.svg = moodle.svg.replaceFirst('L 500 100', 'C 1 2 3 4 500 100');
    final answer = await app.ohneFreigabe(
      'lernlandkarte_aendern',
      call({
        'karte': {
          'orte': [
            {'id': 'p3', 'x': 600},
          ],
        },
      }),
    );
    expect(answer, contains('eine Form, die das Kartenformat nicht kennt'));
    expect(moodle.schreibversuche, isEmpty);
  });

  test('a long title survives the reading and the way back', () async {
    final title = 'ZZ ${'lang ' * 30}';
    moodle.svg = moodle.svg.replaceAll('>ZZ Geplant<', '>$title<');
    await app.ohneFreigabe('aktivitaet_lesen', {'cmid': mapCmid});
    final before = read();
    expect((before['orte'] as List)[1]['titel'], title.trim());

    final result = await app.mitFreigabe(
      'lernlandkarte_aendern',
      call({
        'karte': {
          'orte': [
            {'id': 'p2', 'titel': 'ZZ Kurz'},
          ],
        },
      }),
      ja: true,
    );
    final backup = RegExp(r': (\S+) — zurück').firstMatch(result.antwort)![1]!;
    final restored = await app.mitFreigabe(
      'lernlandkarte_aendern',
      call({'ordner': backup, 'vollstaendig': true}),
      ja: true,
    );

    expect(restored.antwort, contains('verified: true'), reason: restored.antwort);
    expect(read(), before);
  });

  test('what the format cannot show is named when reading', () async {
    moodle.svg = moodle.svg.replaceFirst('L 500 100', 'C 1 2 3 4 500 100').replaceFirst('cx="500"', 'cx=""');

    final answer = await app.ohneFreigabe('aktivitaet_lesen', {'cmid': mapCmid});

    expect(answer, allOf(contains('Ort p3 hat keine lesbare Position'), contains('Form des Wegs p2–p3')));
  });

  test('karte with a full state is checked against the last reading', () async {
    final state = read();
    moodle.store['showall'] = true;

    for (final args in [
      {'karte': state, 'vollstaendig': true},
      {
        'karte': {
          'orte': [
            {'id': 'p0', 'x': 150},
          ],
        },
      },
    ]) {
      expect(await app.ohneFreigabe('lernlandkarte_aendern', call(args)), contains('seit dem Lesen geändert'));
    }
    Directory(folder()).deleteSync(recursive: true);
    expect(
      await app.ohneFreigabe('lernlandkarte_aendern', call({'karte': state, 'vollstaendig': true})),
      contains('mit aktivitaet_lesen lesen'),
    );
    expect(moodle.schreibversuche, isEmpty);
  });

  test('a map changed during the image upload is not saved', () async {
    File('${folder()}/bereiche/backgroundfile/karte.png').writeAsBytesSync(pngHeader(800, 450));
    moodle.onUpload = () => moodle.store['showall'] = true;

    final result = await app.mitFreigabe('lernlandkarte_aendern', call({'ordner': folder()}), ja: true);

    expect(result.antwort, contains('Nichts gesendet'), reason: result.antwort);
    expect(moodle.schreibversuche.where((r) => r.contains('modedit')), isEmpty);
  });

  test('aendern_status confirms a save whose answer was lost', () async {
    for (final image in [false, true]) {
      moodle.ohneAntwortAb = null;
      await app.ohneFreigabe('aktivitaet_lesen', {'cmid': mapCmid});
      if (image) File('${folder()}/bereiche/backgroundfile/karte.png').writeAsBytesSync(pngHeader(800, 450));
      final state = read();
      (state['orte'] as List).first['x'] = image ? 160 : 150;
      write(state);
      moodle
        ..ohneAntwortAb = moodle.schreibversuche.length + 1
        ..ohneAntwortWendetAn = true;

      final lost = await app.mitFreigabe('lernlandkarte_aendern', call({'ordner': folder()}), ja: true);
      final number = RegExp(r'[a-f0-9]{64}').firstMatch(lost.antwort)![0]!;
      moodle.ohneAntwortAb = null;
      final status = await app.ohneFreigabe('aendern_status', {'vorgang': number});

      expect(status, contains('Zielstand bestätigt'), reason: '${lost.antwort}\n$status');
    }
  });

  test('without automatic completion no rule is mentioned', () async {
    moodle.completion = '1';

    final result = await app.mitFreigabe(
      'lernlandkarte_aendern',
      call({
        'karte': {
          'orte': [
            {'id': 'p3', 'x': 600},
          ],
        },
      }),
      ja: false,
    );

    expect(result.anfrage.punkte.join('\n'), isNot(contains('Abschlussregel')));
  });

  test('on „keine" nothing is asked', () async {
    app.freigaben.stufe = Bestaetigungen.keine;

    final answer = await app.ohneFreigabe(
      'lernlandkarte_aendern',
      call({
        'karte': {
          'orte': [
            {'id': 'p0', 'x': 150},
          ],
        },
      }),
    );

    expect(answer, contains('verified: true'), reason: answer);
  });

  // Added in Moodle by name and image only: the skeleton of the plugin, no places.
  test('an empty map from Moodle is filled, and no places cannot be wanted', () async {
    moodle
      ..store = {'mapid': 'm1', 'editmode': true}
      ..svg = mapSkeleton('m1');
    final reading = await app.ohneFreigabe('aktivitaet_lesen', {'cmid': mapCmid});
    expect(reading, allOf(contains('0 Orte'), isNot(contains('Fehlerhaft angelegt'))));

    final none = await app.ohneFreigabe('lernlandkarte_aendern', call({'karte': {'orte': <Object>[]}}));
    expect(none, contains('mindestens einen Ort'));
    expect(moodle.schreibversuche, isEmpty);

    final result = await app.mitFreigabe(
      'lernlandkarte_aendern',
      call({
        'karte': {
          'orte': [
            {'id': 'p1', 'x': 100, 'y': 500},
            {'id': 'p2', 'x': 700, 'y': 100, 'ziel': {'cmid': 103, 'name': 'ZZ Zweite Seite'}},
          ],
          'wege': [
            {'von': 'p1', 'nach': 'p2'},
          ],
        },
      }),
      ja: true,
    );

    expect(result.antwort, contains('verified: true'), reason: result.antwort);
    expect(moodle.store, containsPair('startingplaces', ['p1']));
    expect(moodle.store, containsPair('height', 600));
    expect(moodle.store.keys, containsAll(['hidepaths', 'usecheckmark']));
    expect(moodle.svg, allOf(contains('viewBox="0 0 800 600"'), contains('@@PLUGINFILE@@/karte.png')));
    expect(await app.ohneFreigabe('aktivitaet_lesen', {'cmid': mapCmid}), isNot(contains('Fehlerhaft angelegt')));
  });

  test('aendern_status confirms new place links whose answer was lost', () async {
    moodle
      ..ohneAntwortAb = 1
      ..ohneAntwortWendetAn = true;

    final lost = await app.mitFreigabe(
      'lernlandkarte_verknuepfungen_setzen',
      call({
        'zuordnungen': [
          {'ort': 'p0', 'aktuell': 102, 'ziel': 0},
          {'ort': 'p2', 'aktuell': 0, 'ziel': 103},
        ],
      }),
      ja: true,
    );
    final number = RegExp(r'[a-f0-9]{64}').firstMatch(lost.antwort)![0]!;
    moodle.ohneAntwortAb = null;
    final status = await app.ohneFreigabe('aendern_status', {'vorgang': number});

    expect(status, contains('Zielstand bestätigt'), reason: '${lost.antwort}\n$status');
  });

  // Silently skipping the edited file would look like a saved change.
  test('aendern refuses an edited lernlandkarte.json', () async {
    final state = read();
    (state['orte'] as List).first['x'] = 150;
    write(state);

    final answer = await app.ohneFreigabe('aendern', {'ordner': folder()});

    expect(answer, allOf(contains('lernlandkarte_aendern'), contains('Nichts gespeichert')));
    expect(moodle.schreibversuche, isEmpty);
  });
}
