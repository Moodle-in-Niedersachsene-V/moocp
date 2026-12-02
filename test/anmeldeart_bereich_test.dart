// Die Wahl der Anmeldeart im Anmeldebereich (lib/anmeldeart_bereich.dart):
// Vorschlag nach der Erkennung, Wechsel in beide Richtungen, Bereich für die
// SSO-Anmeldung. Gezeigt wird, was die Seite anbietet; geöffnet wird nichts.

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

  group('Anmeldung mit Passwort', () {
    testWidgets('Anbieter erkannt: Vorschlag nennt die Knöpfe, ein Klick wechselt', (t) async {
      Anmeldeart? gewaehlt;
      await zeigen(t,
          erkannt: _erkannt(seite45([oauth2Anbieter, oidcAnbieter])), wechsel: (a) => gewaehlt = a);
      expect(find.textContaining('Muster-Bildungscloud'), findsOneWidget);
      expect(find.textContaining('IServ (Muster)'), findsOneWidget);
      await t.tap(find.text('Über die Moodle-Seite anmelden'));
      expect(gewaehlt, Anmeldeart.sso);
    });

    testWidgets('sofortige Weiterleitung: eigene klare Meldung', (t) async {
      await zeigen(t,
          erkannt: Anmeldeseite.ausUmleitung(Uri.parse('$wurzel/login/index.php'), Uri.parse('https://idp.schule.example/a')));
      expect(find.textContaining('leitet sofort'), findsOneWidget);
      expect(find.textContaining('idp.schule'), findsNothing);
      expect(find.text('Über die Moodle-Seite anmelden'), findsOneWidget);
    });

    testWidgets('kein Anbieter: kein Vorschlag, die Wahl bleibt trotzdem', (t) async {
      await zeigen(t, erkannt: _erkannt(seiteOhneSso()));
      expect(find.textContaining('bietet'), findsNothing);
      expect(find.text('Über die Moodle-Seite anmelden'), findsNothing);
      // Wechsel über die beiden Reiter ist immer möglich (kein „Falle“).
      expect(find.byType(SegmentedButton<Anmeldeart>), findsOneWidget);
    });

    testWidgets('noch nichts erkannt: kein Vorschlag', (t) async {
      await zeigen(t);
      expect(find.textContaining('bietet'), findsNothing);
    });

    testWidgets('während der Prüfung steht ein Hinweis', (t) async {
      await zeigen(t, prueft: true);
      expect(find.textContaining('Anmeldeseite wird geprüft'), findsOneWidget);
    });
  });

  group('SSO-Anmeldung', () {
    testWidgets('Knopf „Im Browser anmelden“, Haken und kein Passwortfeld', (t) async {
      await zeigen(t, art: Anmeldeart.sso, browser: () {});
      expect(find.text('Im Browser anmelden'), findsOneWidget);
      expect(find.text('Anmeldung aufrechterhalten (solange die App läuft)'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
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
      final knopf = t.widget<FilledButton>(find.ancestor(of: find.text('Im Browser anmelden'), matching: find.byType(FilledButton)));
      expect(knopf.onPressed, isNull);
      expect(find.textContaining('noch nicht'), findsNothing);
    });

    testWidgets('während der Anmeldung: Knopf aus, „Anmeldung abbrechen“ ruft den Abbruch', (t) async {
      var abbrueche = 0;
      await zeigen(t, art: Anmeldeart.sso, gesperrt: true, browser: () {}, abbrechen: () => abbrueche++);
      final knopf = t.widget<FilledButton>(find.ancestor(of: find.text('Der Browser ist offen …'), matching: find.byType(FilledButton)));
      expect(knopf.onPressed, isNull);
      await t.tap(find.text('Anmeldung abbrechen'));
      expect(abbrueche, 1);
    });

    testWidgets('ohne laufende Anmeldung gibt es keinen Abbrechen-Knopf', (t) async {
      await zeigen(t, art: Anmeldeart.sso, browser: () {}, abbrechen: () {});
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
      expect(find.text('Über die Moodle-Seite angemeldet'), findsOneWidget);
      final knopf = t.widget<FilledButton>(find.ancestor(of: find.text('Im Browser anmelden'), matching: find.byType(FilledButton)));
      expect(knopf.onPressed, isNull);
    });

    testWidgets('erkannte Knöpfe werden genannt: die Lehrkraft wählt sie auf der Seite selbst', (t) async {
      await zeigen(t, art: Anmeldeart.sso, browser: () {}, erkannt: _erkannt(seite45([oauth2Anbieter, oidcAnbieter])));
      expect(find.textContaining('Muster-Bildungscloud'), findsOneWidget);
      expect(find.textContaining('selbst'), findsWidgets);
    });

    testWidgets('Seite ohne Anbieter, aber mit Formular: Hinweis auf die Anmeldung mit Passwort, Wechsel möglich', (t) async {
      Anmeldeart? gewaehlt;
      await zeigen(t, art: Anmeldeart.sso, browser: () {}, erkannt: _erkannt(seiteOhneSso()), wechsel: (a) => gewaehlt = a);
      expect(find.textContaining('keine Anmeldung über einen Anbieter'), findsOneWidget);
      await t.tap(find.text('Mit Benutzername und Passwort anmelden'));
      expect(gewaehlt, Anmeldeart.passwort);
    });

    testWidgets('Seite ohne erkannte Knöpfe darf trotzdem genutzt werden', (t) async {
      var klicks = 0;
      await zeigen(t, art: Anmeldeart.sso, browser: () => klicks++, erkannt: _erkannt('<html></html>'));
      await t.tap(find.text('Im Browser anmelden'));
      expect(klicks, 1);
    });
  });

  testWidgets('während einer Anmeldung sind Wechsel und Haken aus', (t) async {
    Anmeldeart? gewaehlt;
    bool? haken;
    await zeigen(t,
        art: Anmeldeart.sso, gesperrt: true, browser: () {}, wechsel: (a) => gewaehlt = a, haken: (v) => haken = v);
    await t.tap(find.byType(Checkbox), warnIfMissed: false);
    await t.tap(find.textContaining('Benutzername und Passwort'), warnIfMissed: false);
    expect(haken, isNull);
    expect(gewaehlt, isNull);
    final cb = t.widget<Checkbox>(find.byType(Checkbox));
    expect(cb.onChanged, isNull);
  });

  testWidgets('beide Arten sind über den Wechsler erreichbar', (t) async {
    Anmeldeart? gewaehlt;
    await zeigen(t, wechsel: (a) => gewaehlt = a);
    await t.tap(find.textContaining('Über die Moodle-Seite (z. B.'));
    expect(gewaehlt, Anmeldeart.sso);
  });
}
