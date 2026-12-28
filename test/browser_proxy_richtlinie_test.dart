// Eine Verwaltungsrichtlinie, die den Proxy des Browsers festlegt, überstimmt
// die Schalter der App (E28). Die Suche erkennt sie vor dem Start, unter
// Windows (Registry) und macOS (verwaltete Einstellungen) über nachgebaute
// Antworten der Systemprogramme, unter Linux mit Dateien in einem eigenen
// Ordner. Echte Registry und echtes macOS sind hier nicht geprüft.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/gesteuerter_browser.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plattform/browser_art.dart';
import 'package:moocp/plattform/browser_suche.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

ProcessResult _antwort(int code, String text) => ProcessResult(0, code, text, '');

void main() {

  group('Windows', () {
    Future<String?> frage(Map<String, String> registry, {BrowserArt art = BrowserArt.chrome}) {
      final fragen = <String>[];
      final s = WindowsBrowserSuche(
        ausfuehren: (programm, argumente) async {
          fragen.add('$programm ${argumente.join(' ')}');
          expect(programm, 'reg');
          expect(argumente.take(2), ['query', isNot(contains('/v'))]);
          return _antwort(registry.containsKey(argumente[1]) ? 0 : 1, registry[argumente[1]] ?? '');
        },
      );
      return s.proxyRichtlinie(art);
    }

    test('findet jede Richtlinie in HKLM und in HKCU', () async {
      for (final name in proxyRichtlinien) {
        const schluessel = r'SOFTWARE\Policies\Google\Chrome';
        expect(
          await frage({'HKLM\\$schluessel': '\r\nHKEY_LOCAL_MACHINE\\$schluessel\r\n    $name    REG_SZ    x\r\n'}),
          name,
        );
        expect(await frage({'HKCU\\$schluessel': '    $name    REG_DWORD    0x1\r\n'}), name);
      }
    });
  });

  group('macOS', () {
    Future<String?> frage(Map<String, String> plists, {BrowserArt art = BrowserArt.chrome}) {
      final s = MacBrowserSuche(
        ausfuehren: (programm, argumente) async {
          expect(programm, 'defaults');
          expect(argumente.first, 'read');
          final text = plists[argumente[1]];
          return _antwort(text == null ? 1 : 0, text ?? '');
        },
      );
      return s.proxyRichtlinie(art);
    }

    test('findet jede Richtlinie in den verwalteten Einstellungen', () async {
      for (final name in proxyRichtlinien) {
        expect(await frage({p.join('/Library/Managed Preferences', 'com.google.Chrome'): '{\n    $name = direct;\n}\n'}), name);
      }
    });

    test('auch in der Datei des Benutzers, und mit Namen in Anführungszeichen', () async {
      final benutzer = Platform.environment['USER'];
      if (benutzer == null || benutzer.isEmpty) return;
      expect(
        await frage({
          p.join('/Library/Managed Preferences', benutzer, 'org.chromium.Chromium'): '{\n    "ProxyMode" = system;\n}',
        }, art: BrowserArt.chromium),
        'ProxyMode',
      );
    });
  });

  group('Linux', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('proxyrichtlinie'));
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<String?> frage(Map<String, Object?> json) {
      final ordner = Directory(p.join(tmp.path, 'managed'))..createSync(recursive: true);
      File(p.join(ordner.path, 'a.json')).writeAsStringSync(jsonEncode(json));
      return LinuxBrowserSuche(pfad: const [], richtlinien: [ordner.path]).proxyRichtlinie(BrowserArt.chrome);
    }

    test('findet jede Richtlinie, auch mit jedem Wert', () async {
      for (final name in proxyRichtlinien) {
        expect(await frage({name: 'direct'}), name);
        expect(await frage({name: false}), name);
      }
    });

    test('andere Richtlinien und kaputtes JSON zählen nicht; ohne Ordner null', () async {
      expect(await frage({'RemoteDebuggingAllowed': true, 'HomepageLocation': 'x'}), isNull);
      File(p.join(tmp.path, 'managed', 'b.json')).writeAsStringSync('{kaputt');
      expect(await frage({'ProxyMode': 'direct'}), 'ProxyMode');
      expect(
        await LinuxBrowserSuche(
          pfad: const [],
          richtlinien: [p.join(tmp.path, 'fehlt')],
        ).proxyRichtlinie(BrowserArt.chrome),
        isNull,
      );
    });
  }, skip: Platform.isWindows ? 'Die Linux-Suche läuft hier nicht' : null);

  group('Wahl des Browsers', () {
    test('ein Browser mit Proxy-Richtlinie wird für das Bildschirmfoto übersprungen', () async {
      final f = _Fake(
        pfade: {BrowserArt.edge: '/x/Edge', BrowserArt.chrome: '/x/Chrome'},
        proxy: {BrowserArt.edge: 'ProxyMode'},
      );
      final w = await browserWaehlen(f, wozu: 'Bildschirmfotos', proxyRichtlinieSperrt: true);
      expect(w.art, BrowserArt.chrome);
    });

    test('ohne Wunsch nach der Sperre bleibt die Richtlinie unbeachtet (Anmeldung)', () async {
      final f = _Fake(pfade: {BrowserArt.edge: '/x/Edge'}, proxy: {BrowserArt.edge: 'ProxyMode'});
      expect((await browserWaehlen(f, wozu: 'Anmeldung')).art, BrowserArt.edge);
    });

    test('das Bildschirmfoto startet mit Proxy-Richtlinie keinen Browser', () async {
      final ordner = Directory.systemTemp.createTempSync('proxyrichtlinie_start');
      addTearDown(() => ordner.deleteSync(recursive: true));
      await expectLater(
        GesteuerterBrowser.starten(
          zweck: BrowserZweck.aufnahme,
          wozu: 'Bildschirmfotos',
          arbeitsordner: ordner.path,
          protokoll: Protokoll(),
          suche: _Fake(pfade: {BrowserArt.chrome: '/x/Chrome'}, proxy: {BrowserArt.chrome: 'ProxyMode'}),
        ),
        throwsA(isA<MoodleFehler>().having((e) => '$e', 'Text', contains('Google Chrome (ProxyMode)'))),
      );
      expect(ordner.listSync(), isEmpty, reason: 'nichts angelegt, nichts gestartet');
    });
  });
}

class _Fake implements BrowserSuche {
  _Fake({this.pfade = const {}, this.proxy = const {}});
  final Map<BrowserArt, String> pfade;
  final Map<BrowserArt, String> proxy;

  @override
  List<BrowserArt> get arten => BrowserArt.values;
  @override
  Future<String?> programm(BrowserArt art) async => pfade[art];
  @override
  Future<bool> fernsteuerungVerboten(BrowserArt art) async => false;
  @override
  Future<String?> proxyRichtlinie(BrowserArt art) async => proxy[art];
}
