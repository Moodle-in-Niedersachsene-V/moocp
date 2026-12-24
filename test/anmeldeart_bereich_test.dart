// Der Anmeldebereich (lib/anmeldeart_bereich.dart): Aufbau wie eine
// Login-Seite, Knopf mit dem Text der Anmeldeseite, Bereich der Anmeldung im
// Browser. Gezeigt wird, was die Seite anbietet; geöffnet wird nichts.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/anmeldeart_bereich.dart';
import 'package:moocp/moodle/anmeldeseite.dart';
import 'package:moocp/profil.dart';

import 'hilfen/anmeldeseiten.dart';

Anmeldeseite _erkannt(String html) => Anmeldeseite.ausText(Uri.parse('$wurzel/login/index.php'), html);

void main() {
  Future<void> zeigen(
    WidgetTester t, {
    Anmeldeart art = Anmeldeart.passwort,
    Anmeldeseite? erkannt,
    bool angemeldet = false,
    bool aufrechterhalten = false,
    VoidCallback? browser,
    VoidCallback? abbrechen,
    void Function(Anmeldeart)? wechsel,
    void Function(bool)? haken,
    bool prueft = false,
    bool gesperrt = false,
  }) =>
      t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AnmeldeartBereich(
              art: art,
              passwortTeil: const Text('Passwortfelder'),
              erkannt: erkannt,
              erkennungLaeuft: prueft,
              gesperrt: gesperrt,
              angemeldet: angemeldet,
              anmeldungAufrechterhalten: aufrechterhalten,
              aufWechsel: wechsel ?? (_) {},
              aufAufrechterhalten: haken ?? (_) {},
              aufBrowserAnmelden: browser,
              aufAbbrechen: abbrechen,
            ),
          ),
        ),
      ));

  bool aktiv(WidgetTester t, String text) =>
      t.widget<ButtonStyleButton>(find.ancestor(of: find.text(text), matching: find.bySubtype<ButtonStyleButton>())).enabled;

  group('Anmeldung mit Passwort', () {
    testWidgets('ein Anbieter: sein Knopf trägt den Text der Seite und öffnet den Browser', (t) async {
      var klicks = 0;
      Anmeldeart? gewaehlt;
      await zeigen(t, erkannt: _erkannt(seite45([oauth2Anbieter])), browser: () => klicks++, wechsel: (a) => gewaehlt = a);
      expect(find.text('Passwortfelder'), findsOneWidget);
      expect(find.text('oder'), findsOneWidget);
      await t.tap(find.text(_erkannt(seite45([oauth2Anbieter])).optionen.single.name));
      expect(klicks, 1);
      // Gewechselt wird erst nach gelungener Anmeldung (main.dart).
      expect(gewaehlt, isNull);
    });

    testWidgets('sofortige Weiterleitung: nur der Browser, keine Passwortfelder', (t) async {
      await zeigen(t,
          browser: () {},
          erkannt: Anmeldeseite.ausUmleitung(Uri.parse('$wurzel/login/index.php'), Uri.parse('https://idp.schule.example/a')));
      expect(find.text('Passwortfelder'), findsNothing);
      expect(find.text('Im Browser anmelden'), findsOneWidget);
      expect(find.text('Stattdessen mit Moodle-Passwort'), findsNothing);
      expect(find.textContaining('idp.schule'), findsNothing);
    });

    testWidgets('offener Browser: Knopf aus, „Anmeldung abbrechen“ ruft den Abbruch', (t) async {
      var abbrueche = 0;
      await zeigen(t, gesperrt: true, browser: () {}, abbrechen: () => abbrueche++);
      expect(aktiv(t, 'Der Browser ist offen …'), isFalse);
      await t.tap(find.text('Anmeldung abbrechen'));
      expect(abbrueche, 1);
    });
  });

  group('Anmeldung im Browser', () {

    testWidgets('der Knopf löst den Rückruf aus, und nur dann', (t) async {
      var klicks = 0;
      await zeigen(t, art: Anmeldeart.sso, browser: () => klicks++);
      expect(klicks, 0);
      await t.tap(find.text('Im Browser anmelden'));
      expect(klicks, 1);
    });

    testWidgets('der Haken meldet seine Änderung', (t) async {
      bool? neu;
      await zeigen(t, art: Anmeldeart.sso, browser: () {}, haken: (v) => neu = v);
      await t.tap(find.byType(Checkbox));
      expect(neu, isTrue);
    });

    testWidgets('zurück zum Passwort', (t) async {
      Anmeldeart? gewaehlt;
      await zeigen(t, art: Anmeldeart.sso, browser: () {}, wechsel: (a) => gewaehlt = a);
      await t.tap(find.text('Stattdessen mit Moodle-Passwort'));
      expect(gewaehlt, Anmeldeart.passwort);
    });
  });

  group('LoginMessageBanner (#483)', () {

    test('appended text keeps the more serious kind', () {
      final rejected = LoginMessage.append(const LoginMessage.error('Abgelehnt.'), 'Ließ sich nicht verwerfen.',
          LoginMessageKind.warning);
      expect(rejected.text, 'Abgelehnt. Ließ sich nicht verwerfen.');
      expect(rejected.kind, LoginMessageKind.error);
      final saved = LoginMessage.append(const LoginMessage.success('Angemeldet.'), 'Nicht gespeichert.',
          LoginMessageKind.warning);
      expect(saved.kind, LoginMessageKind.warning);
      expect(LoginMessage.append(null, 'Allein.', LoginMessageKind.info).text, 'Allein.');
    });
  });
}
