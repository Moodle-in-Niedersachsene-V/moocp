import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plugin/app_adresse.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/laufende_plugins.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/plugin/zustand.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/plugin_adresse.dart';

PluginEintrag _eintrag({
  String ordner = 'beispiel',
  String kurzname = 'beispiel',
  String name = 'Beispiel-Plugin',
  String version = '2.0.0',
  List<String> updateQuellen = const ['beispiel-org/beispiel-plugin', 'zweite-org/alt'],
}) => PluginEintrag(
  ordner: ordner,
  pfad: '/tmp/$ordner',
  beschreibung: PluginBeschreibung(
    name: name,
    kurzname: kurzname,
    version: version,
    schnittstelle: 2,
    programm: 'beispiel',
    herkunft: 'Beispiel-Herkunft',
    updateQuellen: updateQuellen,
  ),
  pruefsumme: 'abc123',
);

void main() {
  group('PluginZustandsmeldung und Hilfen', () {
    test('abgelaufen ist vor und genau bei bis false, nach bis true', () {
      final bis = DateTime.utc(2026, 12, 15, 15, 30);
      final m = PluginZustandsmeldung(art: PluginZustandsart.inOrdnung, text: 'Angemeldet bis 15:30', bis: bis);
      expect(m.abgelaufen(DateTime.utc(2026, 12, 15, 15, 29, 59)), isFalse);
      expect(m.abgelaufen(DateTime.utc(2026, 12, 15, 15, 30, 0)), isFalse);
      expect(m.abgelaufen(DateTime.utc(2026, 12, 15, 15, 30, 1)), isTrue);
    });

    test('ohne bis läuft eine Meldung nie ab', () {
      const m = PluginZustandsmeldung(art: PluginZustandsart.hinweis, text: 'Hinweis');
      expect(m.abgelaufen(DateTime.utc(2099, 1, 1)), isFalse);
    });

    test('pluginTrackerLink nimmt die erste Update-Quelle', () {
      expect(
        pluginTrackerLink(const ['beispiel-org/beispiel-plugin', 'andere-org/andere']),
        Uri.parse('https://github.com/beispiel-org/beispiel-plugin/issues'),
      );
      expect(pluginTrackerLink(const []), isNull);
    });

    test('pluginProblemBericht enthält Plugin, Version, Text und optional bis', () {
      final eintrag = _eintrag();
      final meldung = PluginZustandsmeldung(
        art: PluginZustandsart.problem,
        text: 'Dienst nicht erreichbar',
        bis: DateTime.utc(2026, 12, 15, 15, 30),
      );
      final bericht = pluginProblemBericht(eintrag, meldung, jetzt: DateTime.utc(2026, 12, 15, 15, 0));
      expect(bericht, contains('Beispiel-Plugin'));
      expect(bericht, contains('2.0.0'));
      expect(bericht, contains('Dienst nicht erreichbar'));
    });
  });

  group('POST /v1/zustand an der Adresse der App', () {
    late Protokoll protokoll;
    late PluginZustaende zustaende;
    late AppAdresse adresse;

    setUp(() async {
      protokoll = Protokoll();
      zustaende = PluginZustaende();
      adresse = await AppAdresse.starten(protokoll, zustaende: zustaende);
      adresse.pluginAnmelden('beispiel', 'Beispiel', beispielSchluessel);
    });

    tearDown(() async {
      await adresse.beenden();
    });

    test('nimmt in_ordnung, hinweis und problem ohne Kontext an und schreibt Text nicht ins Protokoll', () async {
      final eintrag = _eintrag();
      final bis = '2026-12-15T15:30:00Z';

      for (final (wert, art, text) in [
        ('in_ordnung', PluginZustandsart.inOrdnung, 'Angemeldet bis 15:30 – geheim-token-1'),
        ('hinweis', PluginZustandsart.hinweis, 'Sitzung läuft bald ab – geheim-token-2'),
        ('problem', PluginZustandsart.problem, 'Verbindung fehlgeschlagen – geheim-token-3'),
      ]) {
        final r = await anAdresse(adresse.adresse, pfadZustand, {
          'zustand': wert,
          'text': text,
          'bis': bis,
        });
        expect(r.status, HttpStatus.ok);
        expect(r.json, isEmpty);

        final m = zustaende.fuer(eintrag);
        expect(m, isNotNull);
        expect(m!.art, art);
        expect(m.text, text);
        expect(m.bis, DateTime.parse(bis));
      }

      // Weder die Texte noch die Meldungen dürfen im Protokoll stehen.
      final alleZeilen = protokoll.eintraege.map((e) => e.text).join('\n');
      expect(alleZeilen, isNot(contains('geheim-token-1')));
      expect(alleZeilen, isNot(contains('geheim-token-2')));
      expect(alleZeilen, isNot(contains('geheim-token-3')));
      expect(alleZeilen, isNot(contains('Verbindung fehlgeschlagen')));
    });

    test('kürzt Texte über 500 Zeichen und entfernt Steuer- und Richtungszeichen', () async {
      final eintrag = _eintrag();
      final lang = 'a' * 650;
      final r = await anAdresse(adresse.adresse, pfadZustand, {
        'zustand': 'hinweis',
        'text': '\u202e$lang',
      });
      expect(r.status, HttpStatus.ok);
      final m = zustaende.fuer(eintrag)!;
      expect(m.text.length, zustandTextHoechstens);
      expect(m.text, endsWith('…'));
      expect(m.text, isNot(contains('\u202e')));
    });

    test('weist ungültige Angaben mit 400 ab und schreibt sie nicht ins Protokoll', () async {
      for (final body in [
        <String, Object?>{'text': 'ohne zustand'},
        <String, Object?>{'zustand': 'unbekannt', 'text': 'ungültige Art'},
        <String, Object?>{'zustand': 'problem'},
        <String, Object?>{'zustand': 'problem', 'text': '   '},
        <String, Object?>{'zustand': 'hinweis', 'text': 'ok', 'bis': 'morgen'},
        <String, Object?>{'zustand': 'hinweis', 'text': 'ok', 'bis': 12345},
      ]) {
        final r = await anAdresse(adresse.adresse, pfadZustand, body);
        expect(r.status, HttpStatus.badRequest, reason: '$body');
        expect(r.json['fehler'], isA<String>());
      }
      final alleZeilen = protokoll.eintraege.map((e) => e.text).join('\n');
      expect(alleZeilen, isNot(contains('ungültige Art')));
    });

    test('weist falschen Schlüssel mit 401 und ungültiges Aufruf-Token mit 403 ab', () async {
      final r1 = await anAdresse(
        adresse.adresse,
        pfadZustand,
        {'zustand': 'in_ordnung', 'text': 'ok'},
        schluessel: 'falsch',
      );
      expect(r1.status, HttpStatus.unauthorized);

      final r2 = await anAdresse(
        adresse.adresse,
        pfadZustand,
        {'zustand': 'in_ordnung', 'text': 'ok'},
        token: 'ungueltiges-token',
      );
      expect(r2.status, HttpStatus.forbidden);
    });

    test('Zustand verfällt beim Abmelden des Plugins und beim Beenden der Adresse', () async {
      final eintrag = _eintrag();
      await anAdresse(adresse.adresse, pfadZustand, {'zustand': 'in_ordnung', 'text': 'Läuft'});
      expect(zustaende.fuer(eintrag), isNotNull);

      adresse.pluginAbmelden('beispiel', beispielSchluessel);
      expect(zustaende.fuer(eintrag), isNull);

      adresse.pluginAnmelden('beispiel', 'Beispiel', beispielSchluessel);
      await anAdresse(adresse.adresse, pfadZustand, {'zustand': 'hinweis', 'text': 'Wieder da'});
      expect(zustaende.fuer(eintrag), isNotNull);

      await adresse.beenden();
      expect(zustaende.fuer(eintrag), isNull);
    });

    test('App-seitiger Zustand (#437) ist setzbar, abrufbar und übersteht pluginAbmelden', () {
      final laufende = LaufendePlugins(protokoll);
      final eintrag = _eintrag();

      expect(laufende.zustand(eintrag), isNull);
      laufende.zustandSetzen(
        eintrag,
        const PluginZustandsmeldung(
          art: PluginZustandsart.problem,
          text: 'Verknüpfung zeigt aus dem Plugin-Ordner hinaus.',
          vonApp: true,
        ),
      );
      final m = laufende.zustand(eintrag);
      expect(m, isNotNull);
      expect(m!.art, PluginZustandsart.problem);
      expect(m.text, contains('Verknüpfung'));

      laufende.zustandEntfernen(eintrag);
      expect(laufende.zustand(eintrag), isNull);
    });
  });
}
