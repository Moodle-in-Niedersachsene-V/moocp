// kanban_aendern über MCP gegen das Moodle-Doppel: die Falltabelle der
// Schreibwerkzeuge (A3, E37).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/board_doppel.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late KanbanDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = KanbanDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> auftrag(List<Map<String, Object?>> aktionen, {String name = kanbanName}) =>
      {'cmid': kanbanCmid, 'name': name, 'aktionen': aktionen};

  const verschieben = {'art': 'karte_verschieben', 'karte': 11, 'spalte': 2};
  const loeschen = {'art': 'karte_loeschen', 'karte': 12};
  const spalteWeg = {'art': 'spalte_loeschen', 'spalte': 1, 'mit_karten': true};
  const drei = [verschieben, loeschen, spalteWeg];

  /// Ein Auftrag mit mehreren Aktionen, die alle gelingen.
  const alle = [
    verschieben,
    loeschen,
    {'art': 'spalte_neu', 'titel': 'ZZ Neu'},
    {'art': 'karte_neu', 'spalte': 1, 'titel': 'ZZ Drei', 'beschreibung': 'ZZ Text'},
    {'art': 'spalte_umbenennen', 'spalte': 2, 'titel': 'ZZ Erledigt'},
  ];

  test('Falscher Name: nichts wird gefragt oder geschrieben', () async {
    final antwort = await stand.ohneFreigabe('kanban_aendern', auftrag([loeschen], name: 'ZZ Anderes'));
    expect(antwort, contains('Abgebrochen, nichts geändert'));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Abgelehnte Freigabe: nichts wird geschrieben, nichts gesperrt', () async {
    final a = await stand.mitFreigabe('kanban_aendern', auftrag([loeschen]), ja: false);
    expect(a.anfrage.titel, 'Kanban-Board ändern?');
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Abgelehnte Freigabe antwortet wie jedes Schreibwerkzeug', () async {
    final a = await stand.mitFreigabe('kanban_aendern', auftrag([loeschen]), ja: false);
    expect(a.antwort, abgelehnt);
  });

  test('Freigegeben: alle Aktionen geschrieben, zurückgelesen, verified', () async {
    final a = await stand.mitFreigabe('kanban_aendern', auftrag(alle), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.schreibversuche, [
      'mod_kanban_move_card',
      'mod_kanban_delete_card',
      'mod_kanban_add_column',
      r'mod_kanban\form\edit_column_form',
      'mod_kanban_add_card',
      r'mod_kanban\form\edit_card_form',
      r'mod_kanban\form\edit_column_form',
    ]);
    expect(stand.sperren, isEmpty);
  });

  test('Freigegeben: alle Aktionen als ausgeführt berichtet', () async {
    final a = await stand.mitFreigabe('kanban_aendern', auftrag(alle), ja: true);
    erwarteStatusJeAktion(a.antwort, List.filled(5, AktionsStatus.ausgefuehrt));
  });

  test('Moodle meldet Erfolg ohne Wirkung: die Antwort nennt die Abweichung', () async {
    doppel.schreibenOhneWirkung = true;
    final a = await stand.mitFreigabe('kanban_aendern', auftrag([loeschen]), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Karte 12 ist noch da'));
    expect(stand.sperren, isEmpty);
  });

  group('Stand während der Freigabe geändert: Abbruch vor dem ersten Schreiben', () {
    Future<void> abbruch(List<Map<String, Object?>> aktionen, void Function() vonHand) async {
      final a = await stand.mitFreigabe('kanban_aendern', auftrag(aktionen), ja: true, waehrenddessen: vonHand);
      expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, isEmpty);
    }

    test('Aktivität umbenannt', () => abbruch([loeschen], () => doppel.umbenennen(kanbanCmid, 'ZZ Von Hand')));

    test('betroffene Karte geändert', () => abbruch([loeschen], () => doppel.karteAendern(12, titel: 'ZZ Von Hand')));

    test('Spalte umbenannt', () => abbruch([spalteWeg], () => doppel.spalteBenennen(1, 'ZZ Von Hand')));

    test('Zielkarte für das Verschieben umbenannt', () => abbruch([
          {'art': 'karte_verschieben', 'karte': 11, 'spalte': 1, 'nach': 12},
        ], () => doppel.karteAendern(12, titel: 'ZZ Von Hand')));
  });

  test('Neue Karte anderer während der Freigabe hindert das Schreiben nicht', () async {
    final a = await stand.mitFreigabe('kanban_aendern', auftrag([loeschen]),
        ja: true, waehrenddessen: () => doppel.spalten[1].karten.add((id: 31, titel: 'ZZ Fremd', beschreibung: '')));
    expect(a.antwort, contains('verified: true'));
  });

  test('Zu löschende Spalte hat während der Freigabe eine Karte bekommen: Abbruch', () async {
    final a = await stand.mitFreigabe('kanban_aendern', auftrag([spalteWeg]),
        ja: true, waehrenddessen: () => doppel.spalten[0].karten.add((id: 31, titel: 'ZZ Fremd', beschreibung: '')));
    expect(a.antwort, contains('Seit der Freigabe'));
    expect(doppel.schreibversuche, isEmpty);
  });

  group('Gleichzeitige Ergänzung beim Anlegen', () {
    const neu = {'art': 'karte_neu', 'spalte': 1, 'titel': 'ZZ Neu', 'beschreibung': 'ZZ Text'};

    Future<String> anlegen({required bool mitUpdate}) async {
      const dienst = 'mod_kanban_add_card';
      final anlegen = doppel.schreibdienste[dienst]!;
      doppel.schreibdienste[dienst] = (args) {
        final update = anlegen(args);
        doppel.spalten[0].karten.add((id: 31, titel: 'ZZ Fremd', beschreibung: ''));
        return mitUpdate ? update : null;
      };
      final a = await stand.mitFreigabe('kanban_aendern', auftrag([neu]), ja: true);
      expect(doppel.karte(31).titel, 'ZZ Fremd');
      expect(stand.sperren, isEmpty, reason: a.antwort);
      return a.antwort;
    }

    test('Mit Update wird nur die zurückgegebene Karte bearbeitet', () async {
      expect(await anlegen(mitUpdate: true), contains('verified: true'));
      expect(doppel.karte(100).titel, 'ZZ Neu');
      expect(doppel.karte(100).beschreibung, 'ZZ Text');
    });

    test('Ohne eindeutige ID wird zurückgelesen und keine Karte bearbeitet', () async {
      final antwort = await anlegen(mitUpdate: false);
      expect(antwort, contains('verified: false'));
      expect(antwort, contains('Jetzt:'));
      expect(doppel.schreibversuche, ['mod_kanban_add_card']);
    });

    test('Gleichnamige fremde Karte bestätigt keinen fehlgeschlagenen Schreibschritt', () async {
      const dienst = 'mod_kanban_add_card';
      final anlegen = doppel.schreibdienste[dienst]!;
      doppel.schreibdienste[dienst] = (args) {
        final update = anlegen(args);
        doppel.spalten[0].karten.add((id: 31, titel: 'ZZ Neu', beschreibung: 'ZZ Text'));
        doppel.schreibenOhneWirkung = true;
        return update;
      };
      final a = await stand.mitFreigabe('kanban_aendern', auftrag([neu]), ja: true);
      expect(a.antwort, contains('verified: false'));
      expect(stand.sperren, isEmpty);
    });
  });

  group('Neue Spalte aus zwei Schreibschritten, der zweite scheitert', () {
    const neu = {'art': 'spalte_neu', 'titel': 'ZZ Neu'};

    test('abgelehnt: zurückgelesen, keine Sperre', () async {
      doppel.ablehnenAb = 2;
      final a = await stand.mitFreigabe('kanban_aendern', auftrag([neu]), ja: true);
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('neue Spalte „ZZ Neu" fehlt'));
      expect(doppel.schreibversuche, hasLength(2));
      expect(stand.sperren, isEmpty);
    });

    test('abgelehnt und nicht zurückzulesen: gesperrt, denn die Spalte ist angelegt', () async {
      doppel
        ..ablehnenAb = 2
        ..ruecklesenAbreissenAb = 2;
      await stand.mitFreigabe('kanban_aendern', auftrag([neu]), ja: true);
      expect(stand.sperren, hasLength(1));
    });

    test('ohne Antwort: gesperrt', () async {
      doppel.ohneAntwortAb = 2;
      final a = await stand.mitFreigabe('kanban_aendern', auftrag([neu]), ja: true);
      expect(a.antwort, contains('aendern_status'));
      expect(stand.sperren, hasLength(1));
    });
  });

  test('HTTP 403 beim Benennen: die angelegte Karte steht im Bericht, keine Sperre', () async {
    doppel
      ..ablehnenAb = 2
      ..filterStatus = HttpStatus.forbidden;
    final a = await stand.mitFreigabe(
        'kanban_aendern', auftrag([const {'art': 'karte_neu', 'spalte': 1, 'titel': 'ZZ Neu'}]), ja: true);
    expect(a.antwort, contains('403'));
    expect(a.antwort, contains('neue Karte „ZZ Neu" fehlt'));
    expect(a.antwort, contains('Jetzt:'));
    expect(doppel.schreibversuche, hasLength(2));
    expect(stand.sperren, isEmpty);
  });

  test('Fehler von Moodle vor dem Senden: nichts geschrieben, nichts gesperrt', () async {
    doppel.lesenScheitert.add('mod_kanban_get_kanban_content_init');
    final antwort = await stand.ohneFreigabe('kanban_aendern', auftrag([loeschen]));
    expect(antwort, contains('ZZ Fehler beim Lesen'));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('HTTP 500 mit erfolgreichem AJAX-Inhalt führt zu einer Sperre', () async {
    doppel.schreibdienstAntwortStatus = HttpStatus.internalServerError;
    final a = await stand.mitFreigabe(
      'kanban_aendern',
      auftrag([
        {'art': 'spalte_neu', 'titel': 'ZZ Neu'},
      ]),
      ja: true,
    );
    expect(doppel.schreibversuche, ['mod_kanban_add_column']);
    expect(doppel.spalten.any((s) => s.id == 100), isTrue);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('HTTP 500'));
    expect(stand.sperren, hasLength(1));
  });

  group('Beim Senden abgelehnt: keine Sperre, keine Wiederholung', () {
    Future<String> senden(Map<String, Object?> aktion) async {
      doppel.ablehnenAb = 1;
      final a = await stand.mitFreigabe('kanban_aendern', auftrag([aktion]), ja: true);
      expect(doppel.schreibversuche, hasLength(1));
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, isEmpty);
      return a.antwort;
    }

    test('Webservice', () async => expect(await senden(loeschen), contains('mod_kanban_delete_card abgelehnt')));

    test('dynamisches Formular',
        () async => expect(await senden({'art': 'karte_aendern', 'karte': 11, 'titel': 'ZZ Neu'}), contains('hat nicht gespeichert')));
  });

  test('Keine Antwort beim Senden: ein Versuch, keine Wiederholung', () async {
    doppel.ohneAntwortAb = 1;
    final a = await stand.mitFreigabe('kanban_aendern', auftrag([loeschen]), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Senden: Ausgang unklar, das Board ist gesperrt', () async {
    doppel.ohneAntwortAb = 1;
    await stand.mitFreigabe('kanban_aendern', auftrag([loeschen]), ja: true);
    expect(stand.sperren, hasLength(1));
    // Ein zweiter Auftrag fragt nicht und schreibt nicht.
    final zweite = await stand.ohneFreigabe('kanban_aendern', auftrag([loeschen]));
    expect(zweite, contains('aendern_status'));
    expect(doppel.schreibversuche, hasLength(1));
  });

  test('Keine Antwort beim Zurücklesen: kein verified, keine Wiederholung', () async {
    doppel.ruecklesenAbreissenAb = 1;
    final a = await stand.mitFreigabe('kanban_aendern', auftrag([loeschen]), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Zurücklesen: das Board ist gesperrt', () async {
    doppel.ruecklesenAbreissenAb = 1;
    await stand.mitFreigabe('kanban_aendern', auftrag([loeschen]), ja: true);
    expect(stand.sperren, hasLength(1));
  });

  test('Keine Antwort beim Zurücklesen nach mehreren Schritten: kein verified', () async {
    // Eine neue Spalte sind zwei Schreibschritte. Nur das abschließende
    // Rücklesen fehlt.
    doppel.ruecklesenAbreissenAb = 2;
    final a = await stand.mitFreigabe(
        'kanban_aendern',
        auftrag([
          {'art': 'spalte_neu', 'titel': 'ZZ Neu'}
        ]),
        ja: true);
    expect(doppel.schreibversuche, ['mod_kanban_add_column', r'mod_kanban\form\edit_column_form']);
    expect(doppel.gelesenNach(1), contains(r'mod_kanban\form\edit_column_form'));
    expect(doppel.gelesenNach(2), ['mod_kanban_get_kanban_content_init']);
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Zweite von drei Aktionen scheitert: die dritte wird nicht versucht', () async {
    doppel.ablehnenAb = 2;
    final a = await stand.mitFreigabe('kanban_aendern', auftrag(drei), ja: true);
    expect(doppel.schreibversuche, ['mod_kanban_move_card', 'mod_kanban_delete_card']);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(stand.sperren, isEmpty);
  });

  test('Zweite von drei Aktionen scheitert: zurückgelesen und je Aktion berichtet', () async {
    doppel.ablehnenAb = 2;
    final a = await stand.mitFreigabe('kanban_aendern', auftrag(drei), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(doppel.schreibversuche, hasLength(2));
    expect(doppel.gelesenNach(2), contains('mod_kanban_get_kanban_content_init'));
    erwarteStatusJeAktion(
        a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
    // Der zurückgelesene Stand: Karte 11 liegt jetzt in Spalte 2, Karte 12 noch in Spalte 1.
    expect(a.antwort, contains('Spalte 1 „ZZ Offen":\n    Karte 12 „ZZ Zwei"\n  Spalte 2 „ZZ Fertig":\n    Karte 11 „ZZ Eins"'));
  });

  group('Mehrere Änderungen an derselben Karte: der Endstand zählt', () {
    Future<String> aendern(List<Map<String, Object?>> aktionen) async =>
        (await stand.mitFreigabe('kanban_aendern', auftrag(aktionen), ja: true)).antwort;

    test('fehlt eine frühere Änderung, nennt die Antwort sie', () async {
      const formular = r'mod_kanban\form\edit_card_form';
      final echt = doppel.dynamischeFormulare[formular]!;
      var n = 0;
      // Das erste Speichern bleibt ohne Wirkung.
      doppel.dynamischeFormulare[formular] = DynamischesFormular(echt.felder, (w) {
        if (n++ > 0) echt.speichern(w);
      });
      final antwort = await aendern([
        {'art': 'karte_aendern', 'karte': 11, 'titel': 'ZZ Neu'},
        {'art': 'karte_aendern', 'karte': 11, 'beschreibung': 'ZZ Text'},
      ]);
      expect(antwort, contains('verified: false'));
      expect(antwort, contains('Karte 11: Titel'));
    });

    test('zweimal verschoben ist keine Abweichung', () async {
      final antwort = await aendern([
        {'art': 'karte_verschieben', 'karte': 11, 'spalte': 2},
        {'art': 'karte_verschieben', 'karte': 11, 'spalte': 1, 'nach': 12},
      ]);
      expect(antwort, contains('verified: true'));
    });

    test('eine später davor angelegte Karte ist keine Abweichung', () async {
      final antwort = await aendern([
        {'art': 'karte_verschieben', 'karte': 11, 'spalte': 2},
        {'art': 'karte_neu', 'spalte': 2, 'titel': 'ZZ Neu'},
      ]);
      expect(antwort, contains('verified: true'));
    });

    test('zwei Spalten nacheinander an den Anfang ist keine Abweichung', () async {
      final antwort = await aendern([
        {'art': 'spalte_verschieben', 'spalte': 2, 'nach': 0},
        {'art': 'spalte_verschieben', 'spalte': 1, 'nach': 0},
      ]);
      expect(antwort, contains('verified: true'));
    });
  });

  test('Stufe „keine": ohne Freigabe geschrieben, in Antwort und Protokoll vermerkt', () async {
    stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await stand.ohneFreigabe('kanban_aendern', auftrag([loeschen]));
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): Kanban-Board ändern?')));
  });
}
