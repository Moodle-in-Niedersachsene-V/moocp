// Ablage für Plugins (E42, #434): Datenordner, Einstellungen je Plugin und
// Profil, Geheimnisse im Schlüsselbund des Systems, Datenschutzprüfung für den
// Datenordner und Aufräumen bei der Deinstallation. Die zugehörigen
// Widget-Tests (Eingabedialog „geheim“, Deinstallieren-Dialog und verwaiste
// Ablagen beim Start) stehen in test/plugin_ablage_dialog_test.dart.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/datenschutzwarnung.dart' show Herkunft, protokollPlatzhalterPfad;
import 'package:moocp/einstellungen_ort.dart';
import 'package:moocp/plattform/linux_schluesselbund.dart';
import 'package:moocp/plugin/ablage.dart';
import 'package:moocp/plugin/app_adresse.dart';
import 'package:moocp/plugin/dialoge.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/plugin_adresse.dart';

const _zweiterSchluessel = 'schluessel-des-zweiten-plugins-0123456789abcde';

void main() {
  group('Pfade im Einstellungsordner', () {
    test('pluginDatenOrdnerFuer liegt unter <Einstellungsordner>/plugin-daten auf allen Systemen', () {
      expect(
        pluginDatenOrdnerFuer({'APPDATA': r'C:\Users\t\AppData\Roaming'}, macos: false),
        p.join(r'C:\Users\t\AppData\Roaming', 'moocp', 'plugin-daten'),
      );
      expect(
        pluginDatenOrdnerFuer({'HOME': '/Users/t'}, macos: true),
        p.join('/Users/t', 'Library', 'Application Support', 'moocp', 'plugin-daten'),
      );
      expect(
        pluginDatenOrdnerFuer({'HOME': '/home/t', 'XDG_CONFIG_HOME': '/home/t/.cfg'}, macos: false, linux: true),
        p.join('/home/t/.cfg', 'moocp', 'plugin-daten'),
      );
    });
  });

  group('Adresse der App: /v1/datenordner, /v1/einstellungen/*, /v1/geheimnis/*', () {
    late Directory temp;
    late Protokoll protokoll;
    late SpeicherGeheimnisse geheimnisse;
    late PluginAblage ablage;
    late AppAdresse adresse;

    setUp(() async {
      temp = Directory.systemTemp.createTempSync('moocp_ablage_test_');
      protokoll = Protokoll();
      geheimnisse = SpeicherGeheimnisse();
      ablage = PluginAblage(
        datenWurzel: p.join(temp.path, 'plugin-daten'),
        einstellungenWurzel: p.join(temp.path, 'plugin-einstellungen'),
        geheimnisse: geheimnisse,
      );
      adresse = await AppAdresse.starten(protokoll, ablage: ablage);
      adresse.pluginAnmelden('alpha', 'Alpha-Plugin', beispielSchluessel);
      adresse.pluginAnmelden('beta', 'Beta-Plugin', _zweiterSchluessel);
    });

    tearDown(() async {
      await adresse.beenden();
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    test('/v1/datenordner liefert eigenen Ordner ohne Kontext, übersteht Neustart und zählt in der Datenschutzprüfung', () async {
      final a = await anAdresse(adresse.adresse, pfadDatenordner, {});
      expect(a.status, HttpStatus.ok);
      final pfadAlpha = a.json['pfad'] as String;
      expect(Directory(pfadAlpha).existsSync(), isTrue);
      expect(p.basename(pfadAlpha), 'alpha');
      expect(p.basename(p.dirname(pfadAlpha)), 'plugin-daten');

      // Datei hineinlegen: übersteht Neustart der Adresse / Ablage.
      final datei = File(p.join(pfadAlpha, 'zustand.txt'))..writeAsStringSync('bleibt');
      final b = await anAdresse(adresse.adresse, pfadDatenordner, {}, schluessel: _zweiterSchluessel);
      expect(b.status, HttpStatus.ok);
      expect(b.json['pfad'], isNot(pfadAlpha));

      // Datenschutzprüfung sperrt den Pfad des Datenordners wie den Ordner für Downloads.
      final funde = adresse.pruefung.pruefen('alpha', ['Siehe ${datei.path} für Details']);
      expect(funde, isNotEmpty);
      expect(funde.first.pfad, isTrue);
      expect(funde.first.herkunft, contains(Herkunft.datenOrdner));

      // Auch im Protokoll wird der Datenordner-Pfad durch den Platzhalter ersetzt.
      final logAntwort = await anAdresse(adresse.adresse, pfadProtokoll, {'text': 'Datei in $pfadAlpha'});
      expect(logAntwort.status, HttpStatus.ok);
      expect(protokoll.eintraege.last.text, contains(protokollPlatzhalterPfad));
      expect(protokoll.eintraege.last.text, isNot(contains(pfadAlpha)));

      // Neustart simuliert: neue AppAdresse auf derselben Ablage.
      await adresse.beenden();
      adresse = await AppAdresse.starten(protokoll, ablage: ablage);
      adresse.pluginAnmelden('alpha', 'Alpha-Plugin', beispielSchluessel);
      final nochmal = await anAdresse(adresse.adresse, pfadDatenordner, {});
      expect(nochmal.status, HttpStatus.ok);
      expect(nochmal.json['pfad'], pfadAlpha);
      expect(datei.readAsStringSync(), 'bleibt');
    });

    test('/v1/einstellungen/setzen und /lesen ohne Kontext, global und je Profil, je Plugin getrennt', () async {
      // Leer vor erstem Setzen
      final leer = await anAdresse(adresse.adresse, pfadEinstellungenLesen, {});
      expect(leer.status, HttpStatus.ok);
      expect(leer.json['werte'], isEmpty);

      // Global setzen
      final setzen = await anAdresse(adresse.adresse, pfadEinstellungenSetzen, {
        'werte': {'sprache': 'de', 'limit': 25, 'aktiv': true},
      });
      expect(setzen.status, HttpStatus.ok);

      // Je Profil setzen
      final setzenProfil = await anAdresse(adresse.adresse, pfadEinstellungenSetzen, {
        'profil': 'schule',
        'werte': {'sprache': 'en', 'kurs': 12},
      });
      expect(setzenProfil.status, HttpStatus.ok);

      // Global vs. Profil getrennt lesen
      final lesenGlobal = await anAdresse(adresse.adresse, pfadEinstellungenLesen, {});
      expect(lesenGlobal.status, HttpStatus.ok);
      expect(lesenGlobal.json['werte'], {'sprache': 'de', 'limit': 25, 'aktiv': true});

      final lesenProfil = await anAdresse(adresse.adresse, pfadEinstellungenLesen, {'profil': 'schule'});
      expect(lesenProfil.status, HttpStatus.ok);
      expect(lesenProfil.json['werte'], {'sprache': 'en', 'kurs': 12});

      // Zweites Plugin sieht nichts davon
      final betaLesen = await anAdresse(adresse.adresse, pfadEinstellungenLesen, {}, schluessel: _zweiterSchluessel);
      expect(betaLesen.status, HttpStatus.ok);
      expect(betaLesen.json['werte'], isEmpty);

      // Ungültige Eingaben -> 400
      final keinObjekt = await anAdresse(adresse.adresse, pfadEinstellungenSetzen, {'werte': 'falsch'});
      expect(keinObjekt.status, HttpStatus.badRequest);
      final leeresProfil = await anAdresse(adresse.adresse, pfadEinstellungenLesen, {'profil': '   '});
      expect(leeresProfil.status, HttpStatus.badRequest);
    });

    test('/v1/geheimnis/setzen, /lesen, /loeschen ohne Kontext, je Plugin und Profil getrennt, 404 ohne Eintrag, nie im Protokoll', () async {
      // Lesen und Löschen ohne Eintrag -> 404
      expect((await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api_key'})).status, HttpStatus.notFound);
      expect((await anAdresse(adresse.adresse, pfadGeheimnisLoeschen, {'name': 'api_key'})).status, HttpStatus.notFound);

      const geheimwert = 'streng-geheimer-schluessel-987654';
      const profilwert = 'profil-geheimnis-xyz';

      // Setzen global und je Profil
      final s1 = await anAdresse(adresse.adresse, pfadGeheimnisSetzen, {'name': 'api_key', 'wert': geheimwert});
      expect(s1.status, HttpStatus.ok);
      final s2 = await anAdresse(adresse.adresse, pfadGeheimnisSetzen, {
        'name': 'api_key',
        'wert': profilwert,
        'profil': 'schule',
      });
      expect(s2.status, HttpStatus.ok);

      // Lesen global und je Profil
      final l1 = await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api_key'});
      expect(l1.status, HttpStatus.ok);
      expect(l1.json['wert'], geheimwert);

      final l2 = await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api_key', 'profil': 'schule'});
      expect(l2.status, HttpStatus.ok);
      expect(l2.json['wert'], profilwert);

      // Zweites Plugin hat keinen Zugriff auf Geheimnisse von alpha
      final beta = await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api_key'}, schluessel: _zweiterSchluessel);
      expect(beta.status, HttpStatus.notFound);

      // Geheimnis steht weder im Protokoll noch in einer Datei unter plugin-einstellungen oder plugin-daten
      for (final e in protokoll.eintraege) {
        expect(e.text, isNot(contains(geheimwert)));
        expect(e.text, isNot(contains(profilwert)));
      }
      for (final f in temp.listSync(recursive: true).whereType<File>()) {
        final inhalt = f.readAsStringSync();
        expect(inhalt, isNot(contains(geheimwert)));
        expect(inhalt, isNot(contains(profilwert)));
      }

      // Löschen global lässt Profil-Geheimnis stehen
      final del = await anAdresse(adresse.adresse, pfadGeheimnisLoeschen, {'name': 'api_key'});
      expect(del.status, HttpStatus.ok);
      expect((await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api_key'})).status, HttpStatus.notFound);
      expect((await anAdresse(adresse.adresse, pfadGeheimnisLesen, {'name': 'api_key', 'profil': 'schule'})).json['wert'], profilwert);

      // Ungültige Eingaben -> 400
      expect((await anAdresse(adresse.adresse, pfadGeheimnisSetzen, {'name': '', 'wert': 'x'})).status, HttpStatus.badRequest);
      expect((await anAdresse(adresse.adresse, pfadGeheimnisSetzen, {'name': 'k', 'wert': ''})).status, HttpStatus.badRequest);
      expect((await anAdresse(adresse.adresse, pfadGeheimnisSetzen, {'name': '../hack', 'wert': 'x'})).status, HttpStatus.badRequest);
    });

    test('Linux-Schlüsselbund (Secret Service): gesperrt entsperrt oder meldet 503 ohne Geheimnis', () async {
      var entsperrVersuche = 0;
      final gesperrt = SystemGeheimnisSpeicher.fuerTest(
        linux: true,
        pruefer: () async => Schluesselbund.gesperrt,
        entsperrer: () async {
          entsperrVersuche++;
          return Schluesselbund.gesperrt;
        },
        innen: SpeicherGeheimnisse(),
      );
      final ablageGesperrt = PluginAblage(
        datenWurzel: p.join(temp.path, 'd2'),
        einstellungenWurzel: p.join(temp.path, 'e2'),
        geheimnisse: gesperrt,
      );
      final adr2 = await AppAdresse.starten(protokoll, ablage: ablageGesperrt);
      addTearDown(adr2.beenden);
      adr2.pluginAnmelden('alpha', 'Alpha-Plugin', beispielSchluessel);

      final r = await anAdresse(adr2.adresse, pfadGeheimnisSetzen, {'name': 'token', 'wert': 'geheim-123'});
      expect(entsperrVersuche, 1);
      expect(r.status, HttpStatus.serviceUnavailable);
      expect(r.json['fehler'], isA<String>());
      expect(r.json['fehler'] as String, isNot(contains('geheim-123')));
    });

    test('Linux-Schlüsselbund: fehlt liefert 503 beim Lesen/Setzen, Löschen ohne Bund scheitert nicht', () async {
      final fehlt = SystemGeheimnisSpeicher.fuerTest(
        linux: true,
        pruefer: () async => Schluesselbund.fehlt,
        entsperrer: () async => Schluesselbund.fehlt,
        innen: SpeicherGeheimnisse(),
      );
      await expectLater(fehlt.lesen('plugin.geheimnis.alpha.global.k'), throwsA(isA<SchluesselbundFehler>()));
      await expectLater(fehlt.schreiben('plugin.geheimnis.alpha.global.k', 'v'), throwsA(isA<SchluesselbundFehler>()));
      // Löschen ohne Bund: kein Fehler (fehltIstEgal: true)
      await fehlt.loeschen('plugin.geheimnis.alpha.global.k');
      await fehlt.loeschenMitPraefix('plugin.geheimnis.alpha.');
    });
  });

  group('Eingabedialog mit art: geheim (Modell)', () {
    test('EingabeDialog.ausJson akzeptiert art: geheim und prüft Antwort', () {
      final d = PluginDialog.ausJson(PluginDialogArt.eingabe, 'Plugin „Alpha“', {
        'titel': 'API-Schlüssel eingeben',
        'art': 'geheim',
      });
      expect(d, isA<EingabeDialog>());
      final e = d as EingabeDialog;
      expect(e.geheim, isTrue);
      expect(e.link, isFalse);
      expect(e.gueltig(''), isFalse);
      expect(e.gueltig('s3cr3t'), isTrue);
      expect(e.antwortPruefen({'text': 's3cr3t'}), {'text': 's3cr3t'});
    });
  });

  group('Ablage aufräumen (allesLoeschen und verwaisteKurznamen)', () {
    late Directory temp;
    late SpeicherGeheimnisse geheimnisse;
    late PluginAblage ablage;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('moocp_ablage_deinst_');
      geheimnisse = SpeicherGeheimnisse();
      ablage = PluginAblage(
        datenWurzel: p.join(temp.path, 'plugin-daten'),
        einstellungenWurzel: p.join(temp.path, 'plugin-einstellungen'),
        geheimnisse: geheimnisse,
      );
    });

    tearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    test('allesLoeschen entfernt Datenordner, Einstellungen und Geheimnisse nur für dieses Plugin', () async {
      final alphaPfad = await ablage.datenordner('alpha');
      File(p.join(alphaPfad, 'a.txt')).writeAsStringSync('a');
      await ablage.einstellungenSetzen('alpha', {'k': 1});
      await ablage.geheimnisSetzen('alpha', 'tok', 'geheim-a');
      await ablage.geheimnisSetzen('alpha', 'tok', 'geheim-a-profil', profil: 'schule');

      final betaPfad = await ablage.datenordner('beta');
      File(p.join(betaPfad, 'b.txt')).writeAsStringSync('b');
      await ablage.einstellungenSetzen('beta', {'k': 2});
      await ablage.geheimnisSetzen('beta', 'tok', 'geheim-b');

      expect(ablage.restePruefen('alpha').hatWelche, isTrue);
      await ablage.allesLoeschen('alpha');

      expect(Directory(alphaPfad).existsSync(), isFalse);
      expect(await ablage.einstellungenLesen('alpha'), isEmpty);
      expect(await ablage.geheimnisLesen('alpha', 'tok'), isNull);
      expect(await ablage.geheimnisLesen('alpha', 'tok', profil: 'schule'), isNull);
      expect(ablage.restePruefen('alpha').hatWelche, isFalse);

      // Beta unberührt
      expect(Directory(betaPfad).existsSync(), isTrue);
      expect(await ablage.einstellungenLesen('beta'), {'k': 2});
      expect(await ablage.geheimnisLesen('beta', 'tok'), 'geheim-b');
    });
  });
}
