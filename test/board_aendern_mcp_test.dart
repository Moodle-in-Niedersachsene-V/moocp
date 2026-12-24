// board_aendern über MCP gegen das Moodle-Doppel: die Falltabelle der
// Schreibwerkzeuge (A3, E37).
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/board_doppel.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

void main() {
  for (final basispfad in werkzeugBasispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late BoardDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = BoardDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> auftrag(List<Map<String, Object?>> aktionen, {String name = boardName}) =>
      {'cmid': boardCmid, 'name': name, 'aktionen': aktionen};

  const sperren = {'art': 'spalte_sperren', 'spalte': 1, 'gesperrt': true};
  const loeschen = {'art': 'spalte_loeschen', 'spalte': 2};

  /// Ein Auftrag mit mehreren Aktionen, die alle gelingen.
  const alle = [
    sperren,
    {'art': 'spalte_neu', 'name': 'ZZ Neu'},
    {'art': 'notiz_neu', 'spalte': 2, 'titel': 'ZZ Notiz', 'inhalt': 'ZZ Text'},
    {'art': 'notiz_aendern', 'notiz': 11, 'titel': 'ZZ Umbenannt'},
    {'art': 'spalte_verschieben', 'spalte': 2, 'position': 0},
  ];

  test('Falscher Name: nichts wird gefragt oder geschrieben', () async {
    final antwort = await stand.ohneFreigabe('board_aendern', auftrag([sperren], name: 'ZZ Anderes'));
    expect(antwort, contains('Abgebrochen, nichts geändert'));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Freigegeben: alle Aktionen geschrieben, zurückgelesen, verified', () async {
    final a = await stand.mitFreigabe('board_aendern', auftrag(alle), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.schreibversuche, [
      'mod_board_lock_column',
      '/mod/board/column_create_ajax.php?boardid=7',
      '/mod/board/note_create_ajax.php?columnid=2&ownerid=0&groupid=0',
      '/mod/board/note_update_ajax.php?id=11',
      'mod_board_move_column',
    ]);
    expect(stand.sperren, isEmpty);
  });

  group('notiz_aendern mit nur einem Feld', () {
    const nurTitel = {'art': 'notiz_aendern', 'notiz': 11, 'titel': 'ZZ Neuer Titel'};
    const nurInhalt = {'art': 'notiz_aendern', 'notiz': 11, 'inhalt': 'ZZ Neuer Inhalt'};

    test('zwei Aktionen, je eine je Feld: beide Änderungen bleiben', () async {
      final a = await stand.mitFreigabe('board_aendern', auftrag([nurTitel, nurInhalt]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(doppel.gespeichert(11)['heading'], 'ZZ Neuer Titel');
      expect(doppel.gespeichert(11)['content'], 'ZZ Neuer Inhalt');
    });

    test('das nicht genannte Feld bleibt, wie es gespeichert ist', () async {
      doppel.gespeichert(11)['content'] = '**ZZ** fett';
      final a = await stand.mitFreigabe('board_aendern', auftrag([nurTitel]), ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(doppel.gespeichert(11)['content'], '**ZZ** fett');
    });

    test('Moodle verändert das nicht genannte Feld: die Antwort nennt es', () async {
      final echt = doppel.ajaxFormulare['/mod/board/note_update_ajax.php']!;
      doppel.ajaxFormulare['/mod/board/note_update_ajax.php'] =
          AjaxFormular(echt.felder, (q, w) => echt.speichern(q, {...w, 'content': 'ZZ Verändert'}));
      final a = await stand.mitFreigabe('board_aendern', auftrag([nurTitel]), ja: true);
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Notiz 11: Inhalt hat sich geändert, obwohl nicht genannt'));
    });
  });

  group('Mehrere Aktionen: der Endstand zählt', () {

    test('Notiz ändern und ihre Spalte danach löschen ist keine Abweichung', () async {
      final a = await stand.mitFreigabe(
          'board_aendern',
          auftrag([
            {'art': 'notiz_aendern', 'notiz': 11, 'titel': 'ZZ Neu'},
            {'art': 'spalte_loeschen', 'spalte': 1, 'mit_notizen': true},
          ]),
          ja: true);
      expect(a.antwort, contains('verified: true'));
    });
  });

  group('Stand während der Freigabe geändert: Abbruch vor dem ersten Schreiben', () {
    Future<void> abbruch(List<Map<String, Object?>> aktionen, void Function() vonHand) async {
      final a = await stand.mitFreigabe('board_aendern', auftrag(aktionen), ja: true, waehrenddessen: vonHand);
      expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, isEmpty);
    }

    test('zu löschende Spalte hat eine Notiz bekommen',
        () => abbruch([loeschen], () => doppel.spalten[1].notizen.add(BoardDoppel.notiz(21, 7, 'ZZ Fremd'))));
  });

  test('Neue Notiz anderer in der Zielspalte hindert das Schreiben nicht', () async {
    final a = await stand.mitFreigabe(
        'board_aendern',
        auftrag([
          {'art': 'notiz_neu', 'spalte': 2, 'titel': 'ZZ Notiz', 'inhalt': 'ZZ Text'}
        ]),
        ja: true,
        waehrenddessen: () => doppel.spalten[1].notizen.add(BoardDoppel.notiz(21, 7, 'ZZ Fremd')));
    expect(a.antwort, contains('verified: true'));
  });

  test('Fehler von Moodle vor dem Senden: nichts geschrieben, nichts gesperrt', () async {
    doppel.lesenScheitert.add('mod_board_get_board');
    final antwort = await stand.ohneFreigabe('board_aendern', auftrag([sperren]));
    expect(antwort, contains('ZZ Fehler beim Lesen'));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  group('Beim Senden abgelehnt: keine Sperre, keine Wiederholung', () {
    Future<String> senden(Map<String, Object?> aktion) async {
      doppel.ablehnenAb = 1;
      final a = await stand.mitFreigabe('board_aendern', auftrag([aktion]), ja: true);
      expect(doppel.schreibversuche, hasLength(1));
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, isEmpty);
      return a.antwort;
    }

    test('Webservice', () async => expect(await senden(sperren), contains('mod_board_lock_column abgelehnt')));
  });

  test('Keine Antwort beim Zurücklesen: kein verified, keine Wiederholung', () async {
    doppel.ruecklesenAbreissenAb = 1;
    final a = await stand.mitFreigabe('board_aendern', auftrag([sperren]), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Zurücklesen: das Board ist gesperrt', () async {
    doppel.ruecklesenAbreissenAb = 1;
    await stand.mitFreigabe('board_aendern', auftrag([sperren]), ja: true);
    expect(stand.sperren, hasLength(1));
  });

  test('Stufe „keine": ohne Freigabe geschrieben, in Antwort und Protokoll vermerkt', () async {
    stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await stand.ohneFreigabe('board_aendern', auftrag([sperren]));
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): Board ändern?')));
  });
}
