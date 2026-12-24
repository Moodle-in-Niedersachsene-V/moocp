// Der Anmeldebereich (lib/anmeldeart_bereich.dart): Aufbau wie eine
// Login-Seite, Knopf mit dem Text der Anmeldeseite, Bereich der Anmeldung im
// Browser. Gezeigt wird, was die Seite anbietet; geöffnet wird nichts.

import 'dart:math' as math;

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

    testWidgets('mehrere Anbieter: ein allgemeiner Knopf, die Namen stehen darunter', (t) async {
      await zeigen(t, erkannt: _erkannt(seite45([oauth2Anbieter, oidcAnbieter])), browser: () {});
      expect(find.text('Über Anbieter anmelden'), findsOneWidget);
      expect(find.textContaining('Muster-Bildungscloud'), findsOneWidget);
      expect(find.textContaining('IServ (Muster)'), findsOneWidget);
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

    testWidgets('kein Anbieter erkannt: nur ein unauffälliger Weg zum Browser', (t) async {
      var klicks = 0;
      await zeigen(t, erkannt: _erkannt(seiteOhneSso()), browser: () => klicks++);
      expect(find.text('oder'), findsNothing);
      await t.tap(find.text('Anders anmelden (im Browser)'));
      expect(klicks, 1);
    });

    testWidgets('angemeldet mit Passwort: kein zweiter Weg', (t) async {
      await zeigen(t, angemeldet: true, erkannt: _erkannt(seite45([oauth2Anbieter])), browser: () {});
      expect(find.text('oder'), findsNothing);
      expect(find.text('Anders anmelden (im Browser)'), findsNothing);
    });

    testWidgets('offener Browser: Knopf aus, „Anmeldung abbrechen“ ruft den Abbruch', (t) async {
      var abbrueche = 0;
      await zeigen(t, gesperrt: true, browser: () {}, abbrechen: () => abbrueche++);
      expect(aktiv(t, 'Der Browser ist offen …'), isFalse);
      await t.tap(find.text('Anmeldung abbrechen'));
      expect(abbrueche, 1);
    });

    testWidgets('während der Prüfung steht ein Hinweis', (t) async {
      await zeigen(t, prueft: true);
      expect(find.textContaining('Anmeldeseite wird geprüft'), findsOneWidget);
    });
  });

  group('Anmeldung im Browser', () {
    testWidgets('Knopf, Haken und keine Passwortfelder', (t) async {
      await zeigen(t, art: Anmeldeart.sso, browser: () {});
      expect(find.text('Im Browser anmelden'), findsOneWidget);
      expect(find.text('Anmeldung aufrechterhalten (auch nach einem Neustart)'), findsOneWidget);
      expect(find.text('Passwortfelder'), findsNothing);
    });

    testWidgets('der Knopf löst den Rückruf aus, und nur dann', (t) async {
      var klicks = 0;
      await zeigen(t, art: Anmeldeart.sso, browser: () => klicks++);
      expect(klicks, 0);
      await t.tap(find.text('Im Browser anmelden'));
      expect(klicks, 1);
    });

    testWidgets('ohne Rückruf (Einrichtung steht aus): Knopf aus', (t) async {
      await zeigen(t, art: Anmeldeart.sso);
      expect(aktiv(t, 'Im Browser anmelden'), isFalse);
    });

    testWidgets('während der Anmeldung: Knopf und Haken aus, Abbruch möglich', (t) async {
      var abbrueche = 0;
      await zeigen(t, art: Anmeldeart.sso, gesperrt: true, browser: () {}, abbrechen: () => abbrueche++);
      expect(aktiv(t, 'Der Browser ist offen …'), isFalse);
      expect(t.widget<Checkbox>(find.byType(Checkbox)).onChanged, isNull);
      expect(aktiv(t, 'Stattdessen mit Moodle-Passwort'), isFalse);
      await t.tap(find.text('Anmeldung abbrechen'));
      expect(abbrueche, 1);
    });

    testWidgets('ohne offenen Browser gibt es keinen Abbrechen-Knopf', (t) async {
      await zeigen(t, art: Anmeldeart.sso, browser: () {});
      expect(find.text('Anmeldung abbrechen'), findsNothing);
    });

    testWidgets('der Haken meldet seine Änderung', (t) async {
      bool? neu;
      await zeigen(t, art: Anmeldeart.sso, browser: () {}, haken: (v) => neu = v);
      await t.tap(find.byType(Checkbox));
      expect(neu, isTrue);
    });

    testWidgets('angemeldet: Status ohne Namen, Knopf aus', (t) async {
      await zeigen(t, art: Anmeldeart.sso, angemeldet: true, browser: () {});
      expect(find.text('Im Browser angemeldet'), findsOneWidget);
      expect(aktiv(t, 'Im Browser anmelden'), isFalse);
    });

    testWidgets('zurück zum Passwort', (t) async {
      Anmeldeart? gewaehlt;
      await zeigen(t, art: Anmeldeart.sso, browser: () {}, wechsel: (a) => gewaehlt = a);
      await t.tap(find.text('Stattdessen mit Moodle-Passwort'));
      expect(gewaehlt, Anmeldeart.passwort);
    });
  });

  group('LoginMessageBanner (#483)', () {
    Future<void> show(WidgetTester t, LoginMessage message, {VoidCallback? onClose}) => t.pumpWidget(MaterialApp(
          home: Scaffold(body: LoginMessageBanner(message: message, onClose: onClose)),
        ));

    Icon symbol(WidgetTester t) => t.widget<Icon>(find.byType(Icon).first);

    testWidgets('each kind has its own symbol, and text and symbol share its colour', (t) async {
      final expected = {
        LoginMessageKind.error: Icons.error_outline,
        LoginMessageKind.warning: Icons.warning_amber,
        LoginMessageKind.info: Icons.info_outline,
        LoginMessageKind.success: Icons.check_circle_outline,
        LoginMessageKind.progress: Icons.hourglass_empty,
      };
      final scheme = ThemeData().colorScheme;
      for (final MapEntry(key: kind, value: icon) in expected.entries) {
        await show(t, LoginMessage('Meldung', kind), onClose: () {});
        expect(symbol(t).icon, icon, reason: '$kind');
        final (_, foreground) = LoginMessageBanner.colors(kind, scheme);
        expect(symbol(t).color, foreground, reason: '$kind');
        expect(t.widget<Text>(find.text('Meldung')).style!.color, foreground, reason: '$kind');
      }
    });

    test('text and background of every kind have a contrast of at least 4.5:1', () {
      double contrast(Color a, Color b) {
        final (l1, l2) = (a.computeLuminance(), b.computeLuminance());
        return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
      }

      for (final kind in LoginMessageKind.values) {
        final (background, foreground) = LoginMessageBanner.colors(kind, ThemeData().colorScheme);
        expect(contrast(background, foreground), greaterThanOrEqualTo(4.5), reason: '$kind');
      }
    });

    testWidgets('„Meldung schließen“ calls onClose; a progress message has no close button', (t) async {
      var closed = 0;
      await show(t, const LoginMessage.error('Anmeldung fehlgeschlagen.'), onClose: () => closed++);
      await t.tap(find.byTooltip('Meldung schließen'));
      expect(closed, 1);

      await show(t, const LoginMessage.progress('Der Browser ist offen.'), onClose: () => closed++);
      expect(find.byTooltip('Meldung schließen'), findsNothing);
    });

    testWidgets('screen readers announce it as a live region', (t) async {
      final semantics = t.ensureSemantics();
      await show(t, const LoginMessage.warning('Achtung'), onClose: () {});
      expect(
        t.getSemantics(find.text('Achtung')),
        matchesSemantics(label: 'Achtung', isLiveRegion: true),
      );
      semantics.dispose();
    });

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
