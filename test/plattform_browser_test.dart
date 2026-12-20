// Offline prüfbar, ohne Betriebssystem: die Browserarten und die Wahl eines
// Browsers gegen eine nachgebaute Suche. Die Suche unter Linux prüft
// linux_test.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/gesteuerter_browser.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/plattform/browser_art.dart';
import 'package:moocp/plattform/browser_suche.dart';

class _Fake implements BrowserSuche {
  _Fake({required this.arten, this.pfade = const {}, this.verboten = const {}});

  @override
  final List<BrowserArt> arten;
  final Map<BrowserArt, String> pfade;
  final Set<BrowserArt> verboten;

  @override
  Future<String?> programm(BrowserArt art) async => pfade[art];

  @override
  Future<bool> fernsteuerungVerboten(BrowserArt art) async => verboten.contains(art);

  @override
  Future<String?> proxyRichtlinie(BrowserArt art) async => null;
}

Future<(BrowserArt, String)> waehlen(BrowserSuche s) async {
  final w = await browserWaehlen(s, wozu: 'Bildschirmfotos');
  return (w.art, w.programm);
}

void main() {
  test('nimmt den ersten Browser der Suchreihenfolge, der da ist', () async {
    final f = _Fake(
      arten: BrowserArt.values,
      pfade: {BrowserArt.chrome: '/x/Chrome', BrowserArt.chromium: '/x/Chromium'},
    );
    expect(await waehlen(f), (BrowserArt.chrome, '/x/Chrome'));
  });

  test('überspringt einen Browser mit abgeschalteter Fernsteuerung', () async {
    final f = _Fake(
      arten: BrowserArt.values,
      pfade: {BrowserArt.edge: '/x/Edge', BrowserArt.chrome: '/x/Chrome'},
      verboten: {BrowserArt.edge},
    );
    expect(await waehlen(f), (BrowserArt.chrome, '/x/Chrome'));
  });

  test('nennt die Richtlinie, wenn alle da sind, aber gesperrt', () async {
    final f = _Fake(
      arten: BrowserArt.values,
      pfade: {BrowserArt.edge: '/x/Edge'},
      verboten: {BrowserArt.edge},
    );
    expect(
      () => waehlen(f),
      throwsA(isA<MoodleFehler>().having((e) => '$e', 'Text', contains('per Richtlinie abgeschaltet'))),
    );
  });

  test('zählt auf dieser Plattform nur die vorhandenen Arten auf', () async {
    final f = _Fake(arten: const [BrowserArt.edge, BrowserArt.chrome]);
    expect(
      () => waehlen(f),
      throwsA(isA<MoodleFehler>().having(
          (e) => '$e', 'Text', contains('Weder Microsoft Edge noch Google Chrome ist zu finden'))),
    );
  });

  test('nennt bei drei Arten alle drei in der Meldung', () async {
    final f = _Fake(arten: BrowserArt.values);
    expect(
      () => waehlen(f),
      throwsA(isA<MoodleFehler>().having(
          (e) => '$e', 'Text', contains('Weder Microsoft Edge, Google Chrome noch Chromium ist zu finden'))),
    );
  });

  test('die Meldung nennt die Richtlinie der betroffenen Art, einmal', () async {
    final f = _Fake(
      arten: BrowserArt.values,
      pfade: {BrowserArt.edge: '/x/Edge', BrowserArt.chrome: '/x/Chrome'},
      verboten: {BrowserArt.edge, BrowserArt.chrome},
    );
    expect(
      () => waehlen(f),
      throwsA(isA<MoodleFehler>().having(
          (e) => '$e', 'Text', contains('Microsoft Edge und Google Chrome per Richtlinie abgeschaltet (RemoteDebuggingAllowed)'))),
    );
  });

  test('Suchreihenfolge: Edge, Chrome, Chromium', () {
    expect(BrowserArt.values, [BrowserArt.edge, BrowserArt.chrome, BrowserArt.chromium]);
    expect(WindowsBrowserSuche().arten, [BrowserArt.edge, BrowserArt.chrome]);
    expect(MacBrowserSuche().arten, BrowserArt.values);
    expect(LinuxBrowserSuche(pfad: const []).arten, BrowserArt.values);
  });

  group('Schalter', () {
    for (final art in BrowserArt.values) {
      for (final zweck in BrowserZweck.values) {
        test('${art.name}, ${zweck.name}: Pipe, Wegwerf-Profil, nie ein Port, zuletzt about:blank', () {
          final a = art.schalter(zweck, profil: '/x/profil', proxy: 'http://127.0.0.1:1');
          expect(a, contains('--remote-debugging-pipe'));
          expect(a, contains('--user-data-dir=/x/profil'));
          expect(a.where((x) => x.startsWith('--remote-debugging-port') || x.startsWith('--remote-debugging-address')), isEmpty);
          expect(a.last, 'about:blank');
          expect(a.contains('--headless=new'), zweck == BrowserZweck.aufnahme, reason: 'die Anmeldung ist sichtbar');
        });
      }
    }

    test('Bildschirmfoto: nur der gesperrte Proxy der App, kein DNS, kein WebRTC-UDP, die Anmeldung unverändert', () {
      for (final art in BrowserArt.values) {
        final a = art.schalter(BrowserZweck.aufnahme, profil: '/x/profil', proxy: 'http://127.0.0.1:4711');
        expect(a, contains('--proxy-server=http://127.0.0.1:4711'));
        expect(a, contains('--proxy-bypass-list=<-loopback>'), reason: 'auch 127.0.0.1 geht an den Proxy');
        expect(a, contains('--force-webrtc-ip-handling-policy=disable_non_proxied_udp'));
        expect(a, contains('--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1'));
        expect(a.where((x) => x.startsWith('--disable-features=')).single, contains('DnsOverHttps'));
        final anmeldung = art.schalter(BrowserZweck.anmeldung, profil: '/x/profil', proxy: 'http://127.0.0.1:4711');
        expect(anmeldung.where((x) => x.contains('proxy') || x.contains('resolver') || x.contains('webrtc')), isEmpty);
      }
    });

    test('Bildschirmfoto unter macOS: kein Schlüsselbund; sonst und in der Anmeldung unverändert (#544)', () {
      for (final art in BrowserArt.values) {
        List<String> a(BrowserZweck z, bool mac) =>
            art.schalter(z, profil: '/x/profil', proxy: 'http://127.0.0.1:1', macos: mac);
        expect(a(BrowserZweck.aufnahme, true), containsAll(['--use-mock-keychain', '--password-store=basic']));
        final ohne = a(BrowserZweck.aufnahme, false);
        expect(ohne, isNot(contains('--use-mock-keychain')));
        expect(ohne, isNot(contains('--password-store=basic')));
        expect(a(BrowserZweck.anmeldung, true), isNot(contains('--use-mock-keychain')));
        expect(a(BrowserZweck.anmeldung, true), contains('--password-store=basic'));
        expect(a(BrowserZweck.anmeldung, false), a(BrowserZweck.anmeldung, true));
      }
    });

    test('ein Bildschirmfoto ohne gesperrten Proxy gibt es nicht', () {
      expect(() => BrowserArt.chrome.schalter(BrowserZweck.aufnahme, profil: '/x/profil'), throwsArgumentError);
    });

    test('ohne Fenster gibt es die Anmeldung nur auf Wunsch', () {
      expect(
        BrowserArt.chrome.schalter(BrowserZweck.anmeldung, profil: '/p', ohneFenster: true),
        contains('--headless=new'),
      );
    });
  });
}
