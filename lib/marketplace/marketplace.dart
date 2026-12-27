// Der Marketplace (E46): holt die Liste und die Angaben der Plugins, merkt den
// letzten lesbaren Stand der Liste und lädt das Archiv für die Installation.
//
// Gefragt wird nur über die Update-Prüfung (update.dart): dieselbe
// Positivliste (updateliste.dart), eine eigene Verbindung ohne Sitzung bei
// Moodle, jede Anfrage im Protokoll. Alles sind Release-Downloads, keine
// GitHub-API: Eine Schule teilt sich eine Rechneradresse und damit deren
// Grenze.
//
// Ein MCP-Werkzeug dafür gibt es nicht (E19, E46): Plugins sind Sache der
// Lehrkraft. Diese Datei wird von nichts unter lib/mcp eingebunden.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../einstellungen.dart';
import '../einstellungen_ort.dart';
import '../plugin/archiv.dart';
import '../plugin/beschreibung.dart';
import '../plugin/schnittstelle.dart';
import '../protokoll.dart';
import '../update/update.dart';
import '../update/updateliste.dart';
import 'liste.dart';
import 'vermerke.dart';

enum MarketplaceStand {
  laedt,

  /// Gelesen, auch wenn nichts darin steht.
  geladen,

  keineVerbindung,

  /// Die Liste lässt sich nicht lesen; der gemerkte Stand bleibt.
  unlesbar,
}

/// Ein Plugin aus der Liste mit seinen Angaben aus dem neuesten Release.
class MarketplaceAngebot {
  const MarketplaceAngebot(this.eintrag, this.beschreibung);

  final MarketplaceEintrag eintrag;
  final PluginBeschreibung beschreibung;

  String get version => beschreibung.version;

  /// Warum sich das Plugin nicht installieren lässt; null, wenn es geht.
  String? get nichtInstallierbar {
    final rueckruf = eintrag.rueckrufFuer(version);
    if (rueckruf != null) return 'Version $version wurde zurückgerufen: ${rueckruf.grund}';
    final urteil = schnittstelleUrteil(beschreibung.schnittstelle);
    if (urteil != SchnittstellenUrteil.passt) return schnittstelleGrund(urteil, beschreibung.schnittstelle);
    return null;
  }
}

/// Größte Dateien, die der Marketplace in den Speicher liest.
const int _listeHoechstens = 1024 * 1024;
const int _beschreibungHoechstens = 64 * 1024;
const int _bildHoechstens = 4 * 1024 * 1024;

const _protokollName = 'Marketplace';

class Marketplace extends ChangeNotifier {
  /// [system] und [arch] bestimmen das Archiv; ohne Angabe die des laufenden
  /// Programms. [zwischenspeicher] ist nur für Tests anders.
  Marketplace(this.protokoll, {File? zwischenspeicher, this.system, this.arch})
      : _cache = zwischenspeicher ?? File(p.join(einstellungenOrdner, 'marketplace-liste.json')) {
    liste = _gemerkt();
  }

  final Protokoll protokoll;
  final File _cache;

  /// Rückrufe und „eingestellt“, neben der gemerkten Liste.
  late final PluginVermerke vermerke = PluginVermerke.neben(_cache, protokoll)..liste = () => liste;
  final String? system;
  final String? arch;

  MarketplaceStand stand = MarketplaceStand.laedt;

  /// Der letzte lesbare Stand, auch ohne Verbindung; null, wenn es nie einen
  /// gab.
  MarketplaceListe? liste;

  /// Was angeboten wird; leer, solange nicht geladen.
  List<MarketplaceAngebot> angebote = const [];

  /// Wie viele Einträge der Liste ihre Angaben nicht liefern.
  int nichtLesbar = 0;

  final _bilder = <String, Future<Uint8List?>>{};
  Future<void>? _laeuft;
  bool _zu = false;

  MarketplaceListe? _gemerkt() {
    try {
      return _cache.existsSync() ? MarketplaceListe.ausText(_cache.readAsStringSync()) : null;
    } catch (e) {
      protokoll.eintrag(Art.fehler, '$_protokollName: gemerkte Liste nicht lesbar (${e.runtimeType})');
      return null;
    }
  }

  Update _update([String? herkunft]) => Update(
        protokoll,
        quellen: [herkunft ?? marketplaceHerkunft],
        protokollName: _protokollName,
        testordnerErlaubt: true,
      );

  /// Holt Liste und Angaben. Ein Aufruf, während einer läuft, wartet auf den.
  Future<void> laden() => _laeuft ??= _laden().whenComplete(() => _laeuft = null);

  /// Holt nur die Liste und merkt sie samt Vermerken: für den täglichen Abruf
  /// beim Start, der von den Plugins selbst nichts wissen will. Antwortet mit
  /// [MarketplaceStand.geladen], wenn es gelungen ist oder es noch keine Liste
  /// gibt.
  Future<MarketplaceStand> listeHolen() async {
    final String text;
    try {
      final bytes = await _update().dateiLesen(
        neuesteReleaseDatei(marketplaceHerkunft, marketplaceListenDatei),
        maxBytes: _listeHoechstens,
      );
      text = utf8.decode(bytes);
    } on UpdateFehler catch (e) {
      // 404: Es gibt noch keine Liste, also noch kein Angebot.
      return e.status == HttpStatus.notFound ? MarketplaceStand.geladen : MarketplaceStand.keineVerbindung;
    } on FormatException {
      return MarketplaceStand.unlesbar;
    }
    final MarketplaceListe neu;
    try {
      neu = MarketplaceListe.ausText(text);
    } on FormatException {
      protokoll.eintrag(Art.fehler, '$_protokollName: Die Liste lässt sich nicht lesen.');
      return MarketplaceStand.unlesbar;
    }
    liste = neu;
    await _merken(text);
    try {
      await vermerke.uebernehmen(neu);
    } catch (e) {
      protokoll.eintrag(Art.fehler, '$_protokollName: Rückrufe nicht gemerkt (${e.runtimeType})');
    }
    return MarketplaceStand.geladen;
  }

  Future<void> _laden() async {
    stand = MarketplaceStand.laedt;
    _bilder.clear();
    _melden();
    final geholt = await listeHolen();
    if (geholt != MarketplaceStand.geladen) return _fertig(geholt);
    final eintraege = liste?.eintraege ?? const <MarketplaceEintrag>[];
    final gefragt = [for (final e in eintraege) if (e.eingestellt == null && !e.ganzZurueckgerufen) e];
    final gelesen = <MarketplaceAngebot?>[];
    // In kleinen Gruppen: viele Plugins, ohne GitHub zu überrennen.
    for (var i = 0; i < gefragt.length; i += 6) {
      gelesen.addAll(await Future.wait(gefragt.skip(i).take(6).map(_angebot)));
    }
    _fertig(MarketplaceStand.geladen, gelesen.whereType<MarketplaceAngebot>().toList(),
        gelesen.where((a) => a == null).length);
  }

  void _fertig(MarketplaceStand neu, [List<MarketplaceAngebot> gelesen = const [], int fehlend = 0]) {
    stand = neu;
    angebote = gelesen;
    nichtLesbar = fehlend;
    _melden();
  }

  Future<void> _merken(String text) async {
    try {
      await _cache.parent.create(recursive: true);
      final temp = File('${_cache.path}.tmp');
      await temp.writeAsString(text, flush: true);
      await temp.rename(_cache.path);
    } catch (e) {
      protokoll.eintrag(Art.fehler, '$_protokollName: Liste nicht gemerkt (${e.runtimeType})');
    }
  }

  Future<MarketplaceAngebot?> _angebot(MarketplaceEintrag e) async {
    try {
      final bytes = await _update(e.repository).dateiLesen(
        neuesteReleaseDatei(e.repository, 'plugin.json'),
        maxBytes: _beschreibungHoechstens,
      );
      final b = PluginBeschreibung.ausText(utf8.decode(bytes));
      if (b.kurzname != e.kurzname) {
        throw const PluginFehler('Der Kurzname passt nicht zum Eintrag der Liste.');
      }
      return MarketplaceAngebot(e, b);
    } catch (x) {
      protokoll.eintrag(Art.fehler, '$_protokollName: Angaben zu „${e.kurzname}“ nicht lesbar (${x is PluginFehler ? x.grund : x.runtimeType})');
      return null;
    }
  }

  /// Das freiwillige Bild des Plugins; null ohne eines oder wenn es sich nicht
  /// holen lässt.
  Future<Uint8List?> bild(MarketplaceAngebot a) {
    final name = a.beschreibung.bild;
    if (name == null) return Future.value();
    final key = '${a.eintrag.repository}/$name';
    return _bilder[key] ??= () async {
      try {
        return await _update(a.eintrag.repository).dateiLesen(
          neuesteReleaseDatei(a.eintrag.repository, name),
          maxBytes: _bildHoechstens,
        );
      } catch (_) {
        // Bis zum nächsten [laden] gemerkt: Sonst fragte jedes Neuzeichnen wieder.
        return null;
      }
    }();
  }

  /// Lädt das Archiv samt `.sha256` der neuesten Version in einen eigenen
  /// Temp-Ordner und prüft die Prüfsumme; erst das für dieses System, dann das
  /// für alle. Wirft [UpdateFehler]. Den Ordner der Datei räumt der Aufrufer
  /// weg.
  Future<File> herunterladen(MarketplaceAngebot a) async {
    final grund = a.nichtInstallierbar;
    if (grund != null) throw UpdateFehler(grund);
    final ziel = system != null && arch != null
        ? PluginSystemZiel(system: system!, arch: arch!)
        : aktuellesPluginSystem();
    if (ziel == null) throw UpdateFehler('Für dieses System gibt es keine Plugins.');
    final b = a.beschreibung;
    final update = Update(
      protokoll,
      quellen: [a.eintrag.repository],
      dateiPraefix: '${pluginDateiPraefix}_${b.kurzname}_marketplace',
      protokollName: _protokollName,
      testordnerErlaubt: true,
    );
    for (final name in [
      pluginArchivName(b.kurzname, ziel.system, ziel.arch, b.version),
      pluginArchivNameAlle(b.kurzname, b.version),
    ]) {
      final Uri datei;
      final Uri pruefsumme;
      try {
        datei = neuesteReleaseDatei(a.eintrag.repository, name);
        pruefsumme = neuesteReleaseDatei(a.eintrag.repository, '$name.sha256');
      } on ArgumentError {
        throw UpdateFehler('Die Version des Plugins ergibt keinen gültigen Dateinamen.');
      }
      try {
        return await update.herunterladen(
          NeueVersion(version: b.version, datei: datei, dateiname: name, pruefsummeDatei: pruefsumme),
          (_, _) {},
        );
      } on UpdateFehler catch (e) {
        if (e.status != HttpStatus.notFound) rethrow;
      }
    }
    throw UpdateFehler('Im neuesten Release des Plugins liegt kein Archiv für dieses System (Version ${b.version}).');
  }

  void _melden() {
    if (!_zu) notifyListeners();
  }

  @override
  void dispose() {
    _zu = true;
    super.dispose();
  }
}

/// Der Abruf der Liste beim Start, sobald ein Plugin installiert ist: höchstens
/// einmal am Tag, auch ohne Ja zur Update-Suche (E46); mit `--kein-update` ruft
/// ihn niemand. Der Tag wird vorher gemerkt, auch wenn der Abruf scheitert.
Future<void> marketplaceBeimStart(Marketplace markt, Einstellungen einstellungen, {DateTime? jetzt}) async {
  final tag = tagesdatum(jetzt ?? DateTime.now());
  if (einstellungen.marketplaceZuletzt == tag) return;
  einstellungen.marketplaceZuletzt = tag;
  try {
    await einstellungen.speichern();
  } catch (e) {
    markt.protokoll.eintrag(Art.fehler, 'Einstellungen nicht gespeichert (${e.runtimeType})');
  }
  await markt.listeHolen();
}
