// Der Marketplace gegen ein nachgestelltes GitHub (E46): Liste, Angaben der
// Plugins, gemerkter Stand, Fehler und das Archiv für die Installation.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/marketplace/marketplace.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/update/update.dart';
import 'package:moocp/update/updateliste.dart';
import 'package:path/path.dart' as p;

import 'hilfen/github_doppel.dart';

void main() {
  late Directory ordner;
  late File cache;
  late HttpOverrides? vorher;
  late GitHubDoppel github;
  late Protokoll protokoll;
  const repo = 'beispiel-org/moocp-beispiel';

  setUp(() {
    ordner = Directory.systemTemp.createTempSync('moocp_marketplace_');
    cache = File(p.join(ordner.path, 'marketplace-liste.json'));
    vorher = HttpOverrides.current;
    github = GitHubDoppel();
    HttpOverrides.global = github;
    protokoll = Protokoll();
  });
  tearDown(() {
    HttpOverrides.global = vorher;
    ordner.deleteSync(recursive: true);
  });

  Marketplace markt() => Marketplace(protokoll, zwischenspeicher: cache, system: 'linux', arch: 'x64');

  void eins({List<Map<String, Object?>> weitere = const [], Map<String, Object?> extra = const {}}) {
    github.liste([
      {'kurzname': 'beispiel', 'repository': repo, ...extra},
      ...weitere,
    ]);
    github.plugin(repo, beispielBeschreibung(beschreibung: 'Tut etwas.', bild: 'bild.png'),
        bild: einPixelPng, archiv: pluginArchivBytes(beispielBeschreibung()));
  }

  test('lädt Liste und Angaben; jede Anfrage steht mit Status im Protokoll, ohne API von GitHub', () async {
    eins();
    final m = markt();
    await m.laden();
    expect(m.stand, MarketplaceStand.geladen);
    final a = m.angebote.single;
    expect(a.beschreibung.name, 'Muster-Beispiel');
    expect(a.beschreibung.kurzbeschreibung, 'Tut etwas.');
    expect(a.nichtInstallierbar, isNull);
    expect(github.gefragt.every((u) => u.startsWith('https://github.com/')), isTrue, reason: '$github.gefragt');
    expect(
      protokoll.eintraege.map((e) => e.text),
      contains(contains('Marketplace: GET github.com/$marketplaceHerkunft/releases/latest/download/moocp-plugins.json → 200')),
    );
    expect(await m.bild(a), einPixelPng);
  });

  test('der gelesene Stand bleibt ohne Verbindung; ein kaputter ersetzt ihn nicht', () async {
    eins();
    await markt().laden();
    github.offline = true;
    final ohne = markt();
    expect(ohne.liste?.eintrag('beispiel')?.repository, repo, reason: 'schon vor der Anfrage');
    await ohne.laden();
    expect(ohne.stand, MarketplaceStand.keineVerbindung);
    expect(ohne.angebote, isEmpty);
    expect(ohne.liste?.eintraege, hasLength(1));

    github.offline = false;
    for (final kaputt in ['{', '{"format":2,"plugins":[]}']) {
      github.antworten['${neuesteReleaseDatei(marketplaceHerkunft, marketplaceListenDatei)}'] = kaputt;
      final m = markt();
      await m.laden();
      expect(m.stand, MarketplaceStand.unlesbar);
      expect(m.liste?.eintraege, hasLength(1));
    }
  });

  test('eine leere Liste und eine noch nicht veröffentlichte Liste sind kein Fehler', () async {
    github.liste([]);
    final leer = markt();
    await leer.laden();
    expect((leer.stand, leer.angebote.length), (MarketplaceStand.geladen, 0));

    github.antworten.clear();
    final keine = markt();
    await keine.laden();
    expect((keine.stand, keine.angebote.length), (MarketplaceStand.geladen, 0));
  });

  test('ein Plugin ohne lesbare Angaben fehlt allein, auch mit fremdem Kurznamen', () async {
    eins(weitere: [
      {'kurzname': 'fehlt', 'repository': 'beispiel-org/moocp-fehlt'},
      {'kurzname': 'anders', 'repository': 'beispiel-org/moocp-anders'},
    ]);
    github.plugin('beispiel-org/moocp-anders', beispielBeschreibung(kurzname: 'sonst'));
    final m = markt();
    await m.laden();
    expect(m.angebote.map((a) => a.eintrag.kurzname), ['beispiel']);
    expect(m.nichtLesbar, 2);
  });

  test('„eingestellt“ und ganz Zurückgerufenes wird nicht angeboten', () async {
    for (final extra in [
      {'eingestellt': {'grund': 'Ende.'}},
      {'rueckrufe': [{'grund': 'Gefahr.'}]},
    ]) {
      eins(extra: extra);
      final m = markt();
      await m.laden();
      expect(m.angebote, isEmpty, reason: '$extra');
    }
  });

  test('eine zurückgerufene neueste Version oder neuere Schnittstelle lässt sich nicht installieren', () async {
    eins(extra: {'rueckrufe': [{'versionen': ['1.0.0'], 'grund': 'Gefahr.'}]});
    var m = markt();
    await m.laden();
    expect(m.angebote.single.nichtInstallierbar, contains('Gefahr.'));

    eins();
    github.plugin(repo, {...beispielBeschreibung(), 'schnittstelle': 99});
    m = markt();
    await m.laden();
    expect(m.angebote.single.nichtInstallierbar, isNotNull);
  });

  test('lädt das Archiv und prüft die Prüfsumme; das für das eigene System geht vor', () async {
    eins();
    final m = markt();
    await m.laden();
    final datei = await m.herunterladen(m.angebote.single);
    expect(p.basename(datei.path), 'beispiel_1.0.0.moocp');
    expect(File('${datei.path}.sha256').existsSync(), isTrue);
    expect(github.gefragt.join('\n'), contains('beispiel_linux_x64_1.0.0.moocp'), reason: 'erst das eigene System');
    datei.parent.deleteSync(recursive: true);

    github.antworten['${neuesteReleaseDatei(repo, 'beispiel_1.0.0.moocp.sha256')}'] = '${'0' * 64}  beispiel_1.0.0.moocp\n';
    await expectLater(m.herunterladen(m.angebote.single), throwsA(isA<UpdateFehler>()));
  });

  test('ohne passendes Archiv sagt es das', () async {
    eins();
    final m = markt();
    await m.laden();
    github.antworten.removeWhere((k, _) => k.contains('.moocp') && !k.contains('moocp-plugins'));
    await expectLater(
      m.herunterladen(m.angebote.single),
      throwsA(isA<UpdateFehler>().having((e) => e.meldung, 'meldung', contains('dieses System'))),
    );
  });

  test('ein fehlendes Bild wird bis zum nächsten Laden nicht noch einmal gefragt', () async {
    eins();
    github.antworten.remove('${neuesteReleaseDatei(repo, 'bild.png')}');
    final m = markt();
    await m.laden();
    int anfragen() => github.gefragt.where((u) => u.endsWith('/bild.png')).length;
    expect(await m.bild(m.angebote.single), isNull);
    expect(await m.bild(m.angebote.single), isNull);
    expect(anfragen(), 1);
    await m.laden();
    expect(await m.bild(m.angebote.single), isNull);
    expect(anfragen(), 2);
  });

  test('dateiLesen verwirft, was größer als erlaubt ist', () async {
    final adresse = neuesteReleaseDatei(repo, 'datei.bin');
    github.antworten['$adresse'] = [1, 2, 3, 4];
    Update update() => Update(protokoll, quellen: [repo]);
    expect(await update().dateiLesen(adresse, maxBytes: 4), [1, 2, 3, 4]);
    await expectLater(
      update().dateiLesen(adresse, maxBytes: 3),
      throwsA(isA<UpdateFehler>().having((e) => e.meldung, 'meldung', contains('größer'))),
    );
  });
}
