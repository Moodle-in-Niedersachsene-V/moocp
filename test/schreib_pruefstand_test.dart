// Selbsttest von [erwarteStatusJeAktion]: Der Abgleich liest nur die Zeilen
// „Aktion <n>: <status> – <beschreibung>" und vergleicht das Statusfeld genau.
import 'package:flutter_test/flutter_test.dart';

import 'hilfen/schreib_pruefstand.dart';

const _drei = [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht];

void main() {
  void passtNicht(String antwort, List<AktionsStatus> soll) =>
      expect(() => erwarteStatusJeAktion(antwort, soll), throwsA(isA<TestFailure>()));

  test('Mehrere Namen in einer Zeile: jede Zeile zählt nur für ihre Aktion', () {
    erwarteStatusJeAktion(
        'verified: false\n'
        'Aktion 1: ausgeführt – Karte „ZZ Eins" nach Spalte „ZZ Fertig" verschoben\n'
        'Aktion 2: gescheitert – Karte „ZZ Zwei" in Spalte „ZZ Fertig" löschen: nicht ausgeführt\n'
        'Aktion 3: nicht versucht – Spalte „ZZ Offen" mit Karte „ZZ Eins" sperren\n'
        'Spalte 1 „ZZ Offen":\n    Karte 12 „ZZ Zwei"',
        _drei);
  });

  test('„nicht vollständig ausgeführt" ist nicht „ausgeführt"', () {
    passtNicht('Aktion 1: nicht vollständig ausgeführt – Spalte „ZZ Offen" sperren', [AktionsStatus.ausgefuehrt]);
    passtNicht('Aktion 1: nicht ausgeführt – Spalte „ZZ Offen" sperren', [AktionsStatus.ausgefuehrt]);
    // Eine Gesamtzeile mit diesem Wortlaut ist keine Aktionszeile.
    erwarteStatusJeAktion(
        'Der Auftrag wurde nicht vollständig ausgeführt.\nAktion 1: gescheitert – Spalte „ZZ Offen" sperren',
        [AktionsStatus.gescheitert]);
  });

  test('„unklar" ist ein eigener Status, weder „ausgeführt" noch „gescheitert"', () {
    const antwort = 'Aktion 1: unklar – Spalte „ZZ Offen" sperren';
    erwarteStatusJeAktion(antwort, [AktionsStatus.unklar]);
    passtNicht(antwort, [AktionsStatus.ausgefuehrt]);
    passtNicht(antwort, [AktionsStatus.gescheitert]);
    passtNicht('Aktion 1: Ausgang unklar – Spalte „ZZ Offen" sperren', [AktionsStatus.unklar]);
  });

  test('Eine fehlende Aktionszeile fällt auf', () {
    passtNicht('Aktion 1: ausgeführt – eins\nAktion 3: nicht versucht – drei', _drei);
    passtNicht('Aktion 1: ausgeführt – eins\nAktion 2: gescheitert – zwei', _drei);
    passtNicht('verified: false', _drei);
  });

  test('Doppelte, überzählige und unvollständige Aktionszeilen fallen auf', () {
    const eins = [AktionsStatus.ausgefuehrt];
    passtNicht('Aktion 1: ausgeführt – eins\nAktion 1: ausgeführt – eins', eins);
    passtNicht('Aktion 1: ausgeführt – eins\nAktion 2: ausgeführt – zwei', eins);
    passtNicht('Aktion 1: ausgeführt', eins);
    passtNicht('Aktion 1: Ausgeführt – eins', eins);
  });
}
