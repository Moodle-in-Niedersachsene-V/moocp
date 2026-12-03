// Was die Werkzeugbereiche gemeinsam nutzen (mcp/werkzeug_bereich.dart): die
// Prüfung der Argumente, die Frist einer Antwort und der Kontext eines Bereichs.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/werkzeug_aufrufe.dart';
import 'package:moocp/mcp/werkzeug_bereich.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';

Matcher _meldet(String meldung) =>
    throwsA(isA<MoodleFehler>().having((f) => f.meldung, 'meldung', meldung));

void main() {
  group('Argumente', () {
    test('zahl nimmt Zahlen ab 0, auch als Kommazahl ohne Bruchteil', () {
      expect(zahl({'kurs': 12}, 'kurs'), 12);
      expect(zahl({'kurs': 0}, 'kurs'), 0);
      expect(zahl({'kurs': 12.0}, 'kurs'), 12);
    });

    test('zahl weist Fehlendes und Negatives mit dem Namen ab', () {
      expect(() => zahl({}, 'kurs'), _meldet('kurs muss eine Zahl sein.'));
      expect(() => zahl({'kurs': -1}, 'kurs'), _meldet('kurs muss eine Zahl sein.'));
    });

    test('zahlOder lässt Fehlendes als null durch', () {
      expect(zahlOder({}, 'seite'), isNull);
      expect(zahlOder({'seite': 3}, 'seite'), 3);
      expect(() => zahlOder({'seite': -3}, 'seite'), _meldet('seite muss eine Zahl sein.'));
    });

    test('text schneidet Ränder ab und weist Leeres ab', () {
      expect(text({'name': '  ZZ Probe '}, 'name'), 'ZZ Probe');
      expect(() => text({'name': '  '}, 'name'), _meldet('name fehlt.'));
      expect(() => text({'name': 3}, 'name'), _meldet('name fehlt.'));
    });

    test('objekte verlangt eine Liste', () {
      expect(objekte([{'art': 'neu'}], 'aktionen'), [{'art': 'neu'}]);
      expect(() => objekte('neu', 'aktionen'), _meldet('aktionen muss eine Liste von Objekten sein.'));
    });

    test('einstellungenParameter ist ohne Angabe leer und verlangt ein Objekt', () {
      expect(einstellungenParameter({}), isEmpty);
      expect(einstellungenParameter({'einstellungen': {'grade': '20'}}), {'grade': '20'});
      expect(
        () => einstellungenParameter({'einstellungen': 'grade'}),
        _meldet('einstellungen muss ein Objekt {Schlüssel: Wert} sein.'),
      );
    });
  });

  group('mitZeitlimit', () {
    test('gibt das Ergebnis weiter, wenn es rechtzeitig kommt', () async {
      expect(await mitZeitlimit(Future.value('fertig'), const Duration(seconds: 5), () => 'läuft'), 'fertig');
    });

    test('antwortet nach der Frist mit dem Ersatztext, die Arbeit läuft weiter', () async {
      final arbeit = Completer<String>();
      expect(await mitZeitlimit(arbeit.future, Duration.zero, () => 'läuft'), 'läuft');
      arbeit.complete('fertig');
    });

    test('reicht einen Fehler vor der Frist durch', () async {
      await expectLater(
        mitZeitlimit(Future<String>.error(MoodleFehler('abgelehnt')), const Duration(seconds: 5), () => 'läuft'),
        _meldet('abgelehnt'),
      );
    });
  });

  test('ein Bereich registriert durch die Hülle und sieht beim Aufruf das jetzige Profil', () async {
    final protokoll = Protokoll();
    var profil = Profil.migriert('');
    final aufrufe = WerkzeugAufrufe(protokoll, Freigaben(protokoll), ausfuehren: (_, _, aufruf) => aufruf());
    final server = McpServer(const Implementation(name: 'moocp', version: 'test'));
    final bereich = WerkzeugBereich(
      server: server,
      aufrufe: aufrufe,
      moodle: MoodleZugang(protokoll),
      freigaben: Freigaben(protokoll),
      protokoll: protokoll,
      arbeitsordner: 'ordner',
      profil: () => profil,
      antwortfrist: const Duration(minutes: 1),
      fragenSicherungsOrdner: () => 'sicherungen/${profil.name}',
    );
    bereich.aufrufe.registrieren(
      bereich.server,
      'probe',
      titel: 'Probe',
      beschreibung: 'Probe',
      parameter: {'kurs': kursSchema},
      pflicht: ['kurs'],
      ausfuehren: (a) async => '${zahl(a, 'kurs')} ${bereich.profil.name} ${bereich.fragenSicherungsOrdner}',
    );
    // Die Oberfläche tauscht das Profil beim Bearbeiten aus.
    profil = Profil(kennung: 'neu', name: 'Neu', adresse: '', port: 0, mcpName: 'neu');

    final r = await aufrufe.direktAufrufen(
      server,
      'probe',
      {'kurs': 12},
      abbruch: Completer<void>().future,
      aufrufer: 'test',
    )!;
    expect((r.content.single as TextContent).text, '12 Neu sicherungen/Neu');
  });
}
