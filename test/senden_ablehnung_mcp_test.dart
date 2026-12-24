// The common sender (#643, E37): HTTP 403 means refused, nothing changed, no
// lock. From HTTP 500 on and without an answer the outcome stays unclear.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'hilfen/befragung_doppel.dart';
import 'hilfen/board_doppel.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

void main() {
  late SchreibPruefstand stand;

  Future<String> senden(String werkzeug, int cmid, String name, Map<String, Object?> aktion) async =>
      (await stand.mitFreigabe(werkzeug, {'cmid': cmid, 'name': name, 'aktionen': [aktion]}, ja: true)).antwort;

  void ablehnen(MoodleDoppel doppel, int status) => doppel
    ..ablehnenAb = 1
    ..filterStatus = status;

  void erwarteAbgelehnt(String antwort) {
    expect(antwort, contains('403'));
    expect(antwort, contains('verified: false'));
    expect(antwort, isNot(contains('unklar')));
    expect(stand.sperren, isEmpty);
  }

  tearDown(() => stand.stoppen());

  group('befragung_aendern', () {
    late BefragungDoppel doppel;
    setUp(() async {
      doppel = BefragungDoppel();
      stand = await SchreibPruefstand.starten(doppel);
    });
    Future<String> befragung(Map<String, Object?> a) => senden('befragung_aendern', befragungCmid, befragungName, a);

    const aktionen = {
      'save': {'art': 'frage_aendern', 'frage': 1, 'text': 'ZZ neu'},
      'delete': {'art': 'loeschen', 'frage': 2},
      'reorder': {'art': 'ordnen', 'reihenfolge': [2, 1, 3]},
    };
    for (final MapEntry(key: was, value: aktion) in aktionen.entries) {
      test('$was: 403 is refused, not unclear', () async {
        ablehnen(doppel, HttpStatus.forbidden);
        erwarteAbgelehnt(await befragung(aktion));
      });

      test('$was: 500 stays unclear and locks', () async {
        ablehnen(doppel, HttpStatus.internalServerError);
        await befragung(aktion);
        expect(stand.sperren, hasLength(1));
      });

      test('$was: a dropped connection stays unclear and locks', () async {
        doppel.ohneAntwortAb = 1;
        await befragung(aktion);
        expect(stand.sperren, hasLength(1));
      });
    }
  });

  group('kanban_aendern', () {
    late KanbanDoppel doppel;
    setUp(() async {
      doppel = KanbanDoppel();
      stand = await SchreibPruefstand.starten(doppel);
    });
    Future<String> kanban(Map<String, Object?> a) => senden('kanban_aendern', kanbanCmid, kanbanName, a);

    test('service: 403 is refused, not unclear', () async {
      ablehnen(doppel, HttpStatus.forbidden);
      erwarteAbgelehnt(await kanban({'art': 'karte_loeschen', 'karte': 12}));
    });

    test('dynamic form: 403 is refused, not unclear', () async {
      ablehnen(doppel, HttpStatus.forbidden);
      erwarteAbgelehnt(await kanban({'art': 'spalte_umbenennen', 'spalte': 2, 'titel': 'ZZ Neu'}));
    });

    test('403 on the second step: the created card stays named, no lock', () async {
      doppel
        ..ablehnenAb = 2
        ..filterStatus = HttpStatus.forbidden;
      final antwort = await kanban({'art': 'karte_neu', 'spalte': 1, 'titel': 'ZZ Neu'});
      expect(antwort, contains('403'));
      expect(antwort, contains('neue Karte „ZZ Neu" fehlt'));
      expect(antwort, contains('Jetzt:'));
      expect(doppel.schreibversuche, hasLength(2));
      expect(stand.sperren, isEmpty);
    });
  });

  group('board_aendern', () {
    late BoardDoppel doppel;
    setUp(() async {
      doppel = BoardDoppel();
      stand = await SchreibPruefstand.starten(doppel);
    });
    Future<String> board(Map<String, Object?> a) => senden('board_aendern', boardCmid, boardName, a);

    test('service: 403 is refused, not unclear', () async {
      ablehnen(doppel, HttpStatus.forbidden);
      erwarteAbgelehnt(await board({'art': 'spalte_sperren', 'spalte': 1, 'gesperrt': true}));
    });

    test('form: 403 is refused, not unclear', () async {
      ablehnen(doppel, HttpStatus.forbidden);
      erwarteAbgelehnt(await board({'art': 'spalte_neu', 'name': 'ZZ Neu'}));
    });
  });
}
