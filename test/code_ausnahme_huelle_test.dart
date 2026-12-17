// Die Hülle der Werkzeuge und die Codeausnahme (E43): `code_ausnahme` steht nur
// im Schema der Werkzeuge, die sie annehmen; die Hülle bereinigt die
// Begründung, legt sie in die Zone des Aufrufs und hält sie aus dem Protokoll.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:moocp/codewarnung.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/werkzeug_aufrufe.dart';
import 'package:moocp/moodle/codeausnahme.dart';
import 'package:moocp/protokoll.dart';

const _grund = 'Das Element braucht Vollbild für den Schaltungseditor.';

void main() {
  late Protokoll protokoll;
  late Freigaben freigaben;
  late WerkzeugAufrufe aufrufe;
  late McpServer server;
  Codeausnahme? gesehen;
  var gelaufen = 0;

  setUp(() {
    protokoll = Protokoll();
    freigaben = Freigaben(protokoll);
    aufrufe = WerkzeugAufrufe(protokoll, freigaben, ausfuehren: (_, _, aufruf) => aufruf());
    server = McpServer(const Implementation(name: 'moocp', version: 'test'));
    gesehen = null;
    gelaufen = 0;
    for (final (name, flag) in [('mit', true), ('ohne', false)]) {
      aufrufe.registrieren(server, name, titel: name, beschreibung: name, codeAusnahme: flag, ausfuehren: (_) async {
        gelaufen++;
        gesehen = Codeausnahme.imAufruf;
        return 'ok';
      });
    }
  });

  Future<CallToolResult> rufen(String name, Map<String, dynamic> args) =>
      aufrufe.direktAufrufen(server, name, args, abbruch: Completer<void>().future, aufrufer: 'test')!;

  String text(CallToolResult r) => (r.content.single as TextContent).text;

  test('code_ausnahme steht nur mit dem Flag im Schema: ein Wert ohne Text wird nur dort abgewiesen', () async {
    final mit = await rufen('mit', {'code_ausnahme': 5});
    expect(mit.isError, isTrue);
    expect(text(mit), contains('Ungültige Argumente'));
    expect(gelaufen, 0);
    final ohne = await rufen('ohne', {'code_ausnahme': 5});
    expect(ohne.isError, isNot(true));
    expect(gesehen, isNull, reason: 'ohne Flag legt die Hülle nie eine Codeausnahme in die Zone');
  });

  test('eine leere oder zu lange Begründung: Fehlerantwort, das Werkzeug läuft nicht; eine kurze genügt', () async {
    final leer = await rufen('mit', {'code_ausnahme': ' \n\t '});
    expect(leer.isError, isTrue);
    expect(text(leer), contains('Die Begründung fehlt'));
    final lang = await rufen('mit', {'code_ausnahme': 'x' * (begruendungHoechstens + 1)});
    expect(lang.isError, isTrue);
    expect(text(lang), contains('höchstens $begruendungHoechstens Zeichen'));
    expect(gelaufen, 0);
    final kurz = await rufen('mit', {'code_ausnahme': 'x'});
    expect(kurz.isError, isNot(true));
    expect(gesehen?.begruendung, 'x');
    expect(gelaufen, 1);
  });

  test('ohne Weg zur KI: die Freigabe des Plugins nennt die Codeausnahme in einer eigenen Zeile', () async {
    final antwort = aufrufe.direktAufrufen(
      server,
      'mit',
      {'code_ausnahme': _grund},
      abbruch: Completer<void>().future,
      aufrufer: 'plugin',
      ohneWegZurKi: true,
    )!;
    while (freigaben.aktuell == null) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final punkte = freigaben.aktuell!.punkte;
    expect(punkte.where((p) => p.startsWith('code_ausnahme')), isEmpty);
    expect(punkte.any((p) => p.startsWith('Codeausnahme angefordert (Begründung des Plugins, ungeprüft: „$_grund“)')), isTrue);
    freigaben.entscheiden(false);
    expect((await antwort).isError, isTrue);
    expect(gelaufen, 0);
  });

  test('der Hinweis auf code_ausnahme steht nur bei Werkzeugen, die den Parameter anbieten', () async {
    for (final (name, flag) in [('sperre_mit', true), ('sperre_ohne', false)]) {
      aufrufe.registrieren(server, name, titel: name, beschreibung: name, codeAusnahme: flag, ausfuehren: (_) async {
        await codeSchranke(const [CodeBefund(CodeRegel.codeImText, 'a.html: <script>')], (b) => 'gesperrt');
        return 'geschrieben';
      });
    }
    final mit = await rufen('sperre_mit', {});
    expect(mit.isError, isTrue);
    expect(text(mit), contains(codeAusnahmeHinweis));
    final ohne = await rufen('sperre_ohne', {});
    expect(ohne.isError, isTrue);
    expect(text(ohne), contains('gesperrt'));
    expect(text(ohne), isNot(contains('code_ausnahme')));
  });

  test('mit gültiger Begründung findet das Werkzeug die Codeausnahme; ohne Parameter null', () async {
    final r = await rufen('mit', {'code_ausnahme': '  $_grund  '});
    expect(r.isError, isNot(true));
    expect(gesehen?.begruendung, _grund);
    expect(gesehen?.werkzeug, 'mit');
    // Nichts erteilt: kein Hinweis an die KI.
    expect(text(r), 'ok');

    await rufen('mit', {});
    expect(gesehen, isNull);
    expect(gelaufen, 2);
  });

  test('das Protokoll nennt die Begründung nie', () async {
    await rufen('mit', {'code_ausnahme': _grund});
    final alles = protokoll.eintraege.map((e) => e.text).join('\n');
    expect(alles, contains('[Begründung]'));
    expect(alles, isNot(contains('Vollbild')));
  });

  test('erteilt die Lehrkraft die Codewarnung, trägt die Antwort den Hinweis; sonst bricht das Werkzeug ab', () async {
    aufrufe.registrieren(server, 'sperre', titel: 's', beschreibung: 's', codeAusnahme: true, ausfuehren: (_) async {
      await codeSchranke(const [CodeBefund(CodeRegel.codeImText, 'a.html: <script>')], (b) => 'gesperrt');
      return 'geschrieben';
    });
    for (final ja in [true, false]) {
      final antwort = rufen('sperre', {'code_ausnahme': _grund});
      while (freigaben.aktuell == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(freigaben.aktuell!.codewarnung!.begruendung, _grund);
      freigaben.entscheiden(ja);
      final r = await antwort;
      if (ja) {
        expect(r.isError, isNot(true));
        expect(text(r), contains('geschrieben'));
        expect(text(r), contains('Codeausnahme: Die Lehrkraft hat in der App für diesen Aufruf zugestimmt (1 Befund).'));
      } else {
        expect(r.isError, isTrue);
        expect(text(r), contains('Nichts geschrieben'));
        expect(text(r), isNot(contains('zugestimmt')));
      }
    }
    // Ohne Parameter bricht dasselbe Werkzeug ab, ohne zu fragen.
    final r = await rufen('sperre', {});
    expect(r.isError, isTrue);
    expect(freigaben.aktuell, isNull);
  });
}
