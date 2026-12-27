// Die Schutzgrenzen der Ausfüllhilfe (E41, A2): nur auf der bestätigten
// Herkunft, nie auf der Moodle-Seite, nie ohne Ja. Das Skript in der Seite
// prüft test/sso_browser_integration_test.dart mit echtem Chrome.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/ausfuellhilfe.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/selbstanmeldung.dart';

import 'hilfen/fake_anmelde_browser.dart';

const _passwort = 'geheim-1';

void main() {
  /// Zeigt nacheinander ein Anmeldeformular auf jeder Herkunft der [seiten] und
  /// liefert, auf welchen ausgefüllt und auf welchen gefragt wurde.
  Future<({List<String> ausgefuellt, List<String> gefragt})> lauf(
    List<String> seiten, {
    String? herkunft,
    bool ja = true,
  }) async {
    final instanz = Uri.parse('https://moodle.schule.example/');
    final browser = FakeAnmeldeBrowser(instanz, const {});
    final ende = Completer<void>();
    final ausgefuellt = <String>[];
    final gefragt = <String>[];
    var i = 0;
    browser.seite = (js) async {
      if (js.contains(_passwort) || js.contains('"herkunft"')) {
        ausgefuellt.add(seiten[i - 1]);
        return '';
      }
      if (i == seiten.length) {
        if (!ende.isCompleted) ende.complete();
        return '';
      }
      return seiten[i++];
    };
    await ausfuellhilfe(
      browser,
      instanz,
      AusfuellAuftrag(
        benutzer: 'e.mustermann',
        passwort: _passwort,
        herkunft: herkunft,
        bestaetigen: (h, _) async {
          gefragt.add(h);
          return ja;
        },
        merken: (_) async {},
        takt: Duration.zero,
      ),
      ende.future,
    );
    return (ausgefuellt: ausgefuellt, gefragt: gefragt);
  }

  test('der Anbieter-Knopf wird ohne sesskey und Rücksprungziel wiedererkannt', () {
    final instanz = Instanzadresse.ausEingabe('https://moodle.schule.example/schule')!;
    String? knopf(String pfad) => anbieterKnopf('https://moodle.schule.example/schule$pfad', instanz);
    expect(knopf('/auth/oauth2/login.php?sesskey=alt&wantsurl=%2F&id=2'), '/auth/oauth2/login.php?id=2');
    expect(knopf('/auth/oauth2/login.php?id=1&sesskey=neu'), isNot('/auth/oauth2/login.php?id=2'));
    expect(knopf('/login/forgot_password.php'), isNull);
    expect(anbieterKnopf('https://fremd.example/schule/auth/oidc/', instanz), isNull);
  });

  test('nur auf der bestätigten Herkunft, nie auf Moodle, nie ohne https', () async {
    final r = await lauf([
      'https://moodle.schule.example',
      'http://sso.schule.example',
      'https://fremd.example',
      'https://sso.schule.example',
    ], herkunft: 'https://sso.schule.example');
    expect(r.ausgefuellt, ['https://sso.schule.example']);
    expect(r.gefragt, isEmpty);
  });

  test('abgelehnt: nichts ausgefüllt und je Seite nur eine Frage', () async {
    final r = await lauf(['https://sso.schule.example', 'https://sso.schule.example'], ja: false);
    expect(r.ausgefuellt, isEmpty);
    expect(r.gefragt, ['https://sso.schule.example']);
  });
}
