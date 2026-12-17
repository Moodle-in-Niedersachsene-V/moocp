// Die Druckaufbereitung (E44): Die App liest das Skript auf der Anmeldeseite
// und das Stylesheet des Themes, vergleicht mit der Version, die sie mitbringt,
// und meldet das in einer Protokollzeile. Gegen das Moodle-Doppel.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/print_preparation/state.dart';
import 'package:moocp/print_preparation/version.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/moodle_doppel.dart';

const _css = '/theme/styles.php/boost/1700000000_1/all';

String _skript(int? version) => '<script>(function () { var wurzel = document.getElementById("ab-print-root");'
    '${version == null ? '' : ' var AB_VERSION = $version;'} })();</script>';

String _stylesheet(int? version) => version == null
    ? 'body{color:#000}'
    : ':root{--ab-version:$version;--ab-logo:url("https://moodle.schule.example/logo.png")}.ab-print-root{x:y}';

void main() {
  late MoodleDoppel doppel;
  late Protokoll protokoll;
  late MoodleZugang zugang;

  setUp(() async {
    doppel = MoodleDoppel();
    protokoll = Protokoll();
    await doppel.starten();
    doppel.anmeldeseiteZusatz = '<link rel="stylesheet" href="${doppel.basis}$_css">';
  });

  tearDown(() async {
    await doppel.stoppen();
    zugang.abmelden(stillschweigend: true);
  });

  Future<void> anmelden() async {
    zugang = await MoodleZugang.fuerTest(protokoll, doppel.basis,
        benutzer: MoodleDoppel.benutzer, passwort: MoodleDoppel.passwort);
  }

  List<String> druckZeilen() =>
      [for (final e in protokoll.eintraege) if (e.text.startsWith('Druckaufbereitung')) e.text];

  group('Prüfung', () {
    test('Skript und Stylesheet in der erwarteten Version: aktuell, eine Protokollzeile, Anfrage im Protokoll', () async {
      doppel.anmeldeseiteZusatz += _skript(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      await anmelden();
      await zugang.druckaufbereitungPruefen();
      final stand = zugang.druckaufbereitungStand.value!;
      expect(stand.status, PrintPreparationStatus.current);
      expect(stand.cssChecked, isTrue);
      expect(druckZeilen(), ['Druckaufbereitung Version $printPreparationVersion eingerichtet (erwartet: $printPreparationVersion)']);
      expect(protokoll.eintraege.map((e) => e.text), contains(contains('GET $_css')));
      expect(zugang.druckaufbereitungPrueft.value, isFalse);
    });

    test('Skript ohne Versionszeile ist Version 0: veraltet', () async {
      doppel.anmeldeseiteZusatz += _skript(null);
      doppel.seiten[_css] = (_) => _stylesheet(0);
      await anmelden();
      await zugang.druckaufbereitungPruefen();
      expect(zugang.druckaufbereitungStand.value!.status, PrintPreparationStatus.outdated);
      expect(druckZeilen().single, startsWith('Druckaufbereitung veraltet: Version 0 eingerichtet'));
    });

    test('Skript da, Stylesheet ohne Marken: unvollständig', () async {
      doppel.anmeldeseiteZusatz += _skript(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(null);
      await anmelden();
      await zugang.druckaufbereitungPruefen();
      expect(zugang.druckaufbereitungStand.value!.status, PrintPreparationStatus.incomplete);
      expect(druckZeilen().single, contains('Stylesheet fehlt'));
    });

    test('Version neuer als moocp: neuer', () async {
      doppel.anmeldeseiteZusatz += _skript(printPreparationVersion + 1);
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion + 1);
      await anmelden();
      await zugang.druckaufbereitungPruefen();
      expect(zugang.druckaufbereitungStand.value!.status, PrintPreparationStatus.newer);
    });

    test('nichts eingerichtet', () async {
      doppel.seiten[_css] = (_) => _stylesheet(null);
      await anmelden();
      await zugang.druckaufbereitungPruefen();
      expect(zugang.druckaufbereitungStand.value!.status, PrintPreparationStatus.notSetUp);
      expect(druckZeilen().single, startsWith('Druckaufbereitung nicht eingerichtet'));
    });

    test('Stylesheet 404: nicht prüfbar, das Skript entscheidet allein, mit Vermerk im Protokoll', () async {
      doppel.anmeldeseiteZusatz += _skript(printPreparationVersion);
      await anmelden();
      await zugang.druckaufbereitungPruefen();
      final stand = zugang.druckaufbereitungStand.value!;
      expect(stand.cssChecked, isFalse);
      expect(stand.status, PrintPreparationStatus.current);
      expect(druckZeilen().single, contains('Stylesheet nicht prüfbar: Status 404'));
    });

    test('Anmeldeseite ohne Stylesheet-Verweis: nicht prüfbar, keine Anfrage an ein Stylesheet', () async {
      doppel.anmeldeseiteZusatz = _skript(printPreparationVersion);
      await anmelden();
      await zugang.druckaufbereitungPruefen();
      expect(zugang.druckaufbereitungStand.value!.cssChecked, isFalse);
      expect(protokoll.eintraege.map((e) => e.text), isNot(contains(contains('/theme/'))));
    });

    test('vorläufiges Stylesheet (nicht zwischenspeicherbar, ohne Marken): nicht prüfbar', () async {
      doppel.anmeldeseiteZusatz += _skript(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(null);
      doppel.seitenKoepfe[_css] = {'Cache-Control': 'no-store, no-cache, must-revalidate'};
      await anmelden();
      await zugang.druckaufbereitungPruefen();
      expect(druckZeilen().single, contains('vorläufiges Stylesheet'));
      expect(zugang.druckaufbereitungStand.value!.cssChecked, isFalse);
    });

    test('nicht zwischenspeicherbares Stylesheet mit den Marken gilt', () async {
      doppel.anmeldeseiteZusatz += _skript(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      doppel.seitenKoepfe[_css] = {'Cache-Control': 'no-cache'};
      await anmelden();
      await zugang.druckaufbereitungPruefen();
      expect(zugang.druckaufbereitungStand.value!.status, PrintPreparationStatus.current);
    });

    test('Erneut prüfen liest die Anmeldeseite neu und sieht die neue Version', () async {
      doppel.anmeldeseiteZusatz += _skript(null);
      doppel.seiten[_css] = (_) => _stylesheet(0);
      await anmelden();
      await zugang.druckaufbereitungPruefen();
      expect(zugang.druckaufbereitungStand.value!.status, PrintPreparationStatus.outdated);
      doppel.anmeldeseiteZusatz = '<link rel="stylesheet" href="${doppel.basis}$_css">${_skript(printPreparationVersion)}';
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      await zugang.druckaufbereitungPruefen(anmeldeseiteNeuLesen: true);
      expect(zugang.druckaufbereitungStand.value!.status, PrintPreparationStatus.current);
      expect(druckZeilen(), hasLength(2), reason: 'genau eine Zeile je Prüfung');
    });

    test('Abmelden setzt den Stand zurück; ohne Anmeldung geschieht nichts', () async {
      doppel.anmeldeseiteZusatz += _skript(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      await anmelden();
      await zugang.druckaufbereitungPruefen();
      zugang.abmelden(stillschweigend: true);
      expect(zugang.druckaufbereitungStand.value, isNull);
      final vorher = druckZeilen().length;
      await zugang.druckaufbereitungPruefen();
      expect(druckZeilen(), hasLength(vorher));
      expect(zugang.druckaufbereitungStand.value, isNull);
    });
  });

  group('Auslöser', () {
    test('die Anmeldung der Test-Hilfe (wie die stille Neuanmeldung) prüft nicht von selbst', () async {
      doppel.anmeldeseiteZusatz += _skript(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      await anmelden();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(zugang.druckaufbereitungStand.value, isNull);
      expect(druckZeilen(), isEmpty);
    });

    test('stille Neuanmeldung nach abgelaufener Sitzung prüft nicht', () async {
      doppel.anmeldeseiteZusatz += _skript(printPreparationVersion);
      doppel.seiten[_css] = (_) => _stylesheet(printPreparationVersion);
      doppel.seiten['/course/view.php?id=12'] = (_) => 'ZZ';
      await anmelden();
      zugang.sitzungVerwerfen();
      await zugang.lesen('/course/view.php?id=12');
      expect(protokoll.eintraege.map((e) => e.text), contains(contains('Sitzung abgelaufen')));
      expect(druckZeilen(), isEmpty);
      expect(zugang.druckaufbereitungStand.value, isNull);
    });
  });

  group('Positivliste', () {
    test('das Stylesheet des Themes ist für die App erlaubt, nicht für Plugins', () {
      final z = MoodleZugang(Protokoll());
      final u = Uri.parse('https://moodle.schule.example$_css');
      expect(z.erlaubt('GET', u), isTrue);
      expect(z.erlaubtZumLesen(u), isFalse);
    });
  });
}
