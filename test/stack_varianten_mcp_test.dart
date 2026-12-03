// stack_varianten über MCP gegen das Moodle-Doppel: die Falltabelle der
// Schreibwerkzeuge (#230, #231). Das Werkzeug nimmt keinen Namen, also gibt es
// keine Namensprüfung; ein Auftrag ist ein einziger Schreibschritt, also keinen
// Bericht je Aktion.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/schreib_pruefstand.dart';
import 'hilfen/stack_doppel.dart';

const _deploy = '/question/type/stack/deploy.php?questionid=$stackFrage&cmid=$stackSammlung&sesskey=';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late StackDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = StackDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> auftrag({int? anzahl, int? seed}) =>
      {'sammlung': stackSammlung, 'frage': stackFrage, 'anzahl': ?anzahl, 'seed': ?seed};

  test('Ohne anzahl und seed: nur gelesen, nichts gefragt', () async {
    final antwort = await stand.ohneFreigabe('stack_varianten', auftrag());
    expect(antwort, contains('11: ZZ Hinweis 11'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Abgelehnte Freigabe: nichts wird geschrieben, nichts gesperrt', () async {
    final a = await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 2), ja: false);
    expect(a.anfrage.titel, 'STACK-Varianten einsetzen?');
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Abgelehnte Freigabe antwortet wie jedes Schreibwerkzeug', () async {
    final a = await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 2), ja: false);
    expect(a.antwort, abgelehnt);
  });

  test('Freigegeben, zufällige Varianten: eingesetzt, zurückgelesen, verified', () async {
    final a = await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 2), ja: true);
    expect(a.antwort, contains('Varianten vorher 1, jetzt 3. verified: true'));
    expect(doppel.schreibversuche, [allOf(startsWith(_deploy), endsWith('&deploymany=2&deploymanybtn=1&deployhalt=on'))]);
    expect(stand.sperren, isEmpty);
  });

  test('Freigegeben, eine bestimmte Variante: eingesetzt, zurückgelesen, verified', () async {
    final a = await stand.mitFreigabe('stack_varianten', auftrag(seed: 42), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(a.antwort, contains('42: ZZ Hinweis 42'));
    expect(doppel.schreibversuche, [allOf(startsWith(_deploy), endsWith('&deploy=42&deploysinglebtn=1'))]);
  });

  test('Moodle meldet Erfolg ohne Wirkung: nicht verified', () async {
    doppel.schreibenOhneWirkung = true;
    final a = await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 2), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Keine Variante dazugekommen'));
    expect(stand.sperren, isEmpty);
  });

  test('Weniger Varianten als verlangt: nicht verified', () async {
    doppel.haltNach = 1;
    final a = await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 3), ja: true);
    expect(a.antwort, contains('verified: false'));
  });

  test('Verlangte Variante fehlt, eine andere kam dazu: nicht verified', () async {
    doppel.stattdessen = 99;
    final a = await stand.mitFreigabe('stack_varianten', auftrag(seed: 42), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, matches(RegExp(r'\b42\b[^\n]*fehlt|fehlt[^\n]*\b42\b')), reason: 'Abweichung: 42 fehlt');
  });

  test('Stand während der Freigabe geändert: Abbruch vor dem Schreiben', () async {
    final a = await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 2),
        ja: true, waehrenddessen: () => doppel.einsetzen(99));
    expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(stand.sperren, isEmpty);
  });

  test('Fehler von Moodle vor dem Senden: nichts gefragt, geschrieben oder gesperrt', () async {
    doppel.lesenScheitert.add('/question/type/stack/questiontestrun.php');
    final antwort = await stand.ohneFreigabe('stack_varianten', auftrag(anzahl: 2));
    expect(antwort, isNot(contains('verified: true')));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Beim Senden abgelehnt: keine Sperre, keine Wiederholung', () async {
    doppel.ablehnenAb = 1;
    final a = await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 2), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, isEmpty);
  });

  test('Keine Antwort beim Senden: ein Versuch, keine Wiederholung', () async {
    doppel.ohneAntwortAb = 1;
    final a = await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 2), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Senden: Ausgang unklar, die Frage ist gesperrt', () async {
    doppel.ohneAntwortAb = 1;
    await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 2), ja: true);
    expect(stand.sperren, hasLength(1));
    // Ein zweiter Auftrag fragt nicht und schreibt nicht.
    final zweite = await stand.ohneFreigabe('stack_varianten', auftrag(anzahl: 2));
    expect(zweite, contains('aendern_status'));
    expect(doppel.schreibversuche, hasLength(1));
  });

  test('Keine Antwort beim Zurücklesen: kein verified, keine Wiederholung', () async {
    doppel.ruecklesenAbreissenAb = 1;
    final a = await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 2), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Zurücklesen: die Frage ist gesperrt', () async {
    doppel.ruecklesenAbreissenAb = 1;
    await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 2), ja: true);
    expect(stand.sperren, hasLength(1));
  });

  test('Ohne anzahl und seed: eine Fehlerseite ist keine Frage ohne Varianten', () async {
    doppel.lesenScheitert.add('/question/type/stack/questiontestrun.php');
    final antwort = await stand.ohneFreigabe('stack_varianten', auftrag());
    expect(antwort, contains('HTTP 500'));
    expect(antwort, isNot(contains('Eingesetzte Varianten')));
  });

  test('Weniger Varianten als verlangt: die Antwort nennt, wie viele dazukamen', () async {
    doppel.haltNach = 1;
    final a = await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 3), ja: true);
    expect(a.antwort, contains('Abweichend: nur 1 von 3 Varianten dazugekommen'));
    expect(stand.sperren, isEmpty);
  });

  test('HTTP 403 beim Einsetzen: abgelehnt, keine Sperre', () async {
    doppel
      ..ablehnenAb = 1
      ..ablehnenSeitenStatus = 403;
    final a = await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 2), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, isEmpty);
  });

  test('HTTP 500 beim Einsetzen: Ausgang unklar, die Frage ist gesperrt', () async {
    doppel
      ..ablehnenAb = 1
      ..ablehnenSeitenStatus = 500;
    final a = await stand.mitFreigabe('stack_varianten', auftrag(anzahl: 2), ja: true);
    expect(doppel.schreibversuche, hasLength(1));
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, hasLength(1));
  });

  test('Stufe „keine": ohne Freigabe geschrieben, in Antwort und Protokoll vermerkt', () async {
    stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await stand.ohneFreigabe('stack_varianten', auftrag(anzahl: 2));
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(stand.zeilen(Art.schreiben),
        contains(contains('Ohne Freigabe (Bestätigungen: keine): STACK-Varianten einsetzen?')));
  });
}
