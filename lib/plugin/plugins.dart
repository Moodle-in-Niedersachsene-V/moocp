// Die Plugins, die in `plugins/<name>` des Einstellungsordners liegen (E35):
// finden, ihre Beschreibungsdatei lesen, die Prüfsumme bilden und den Stand
// der Zustimmung festhalten. Nichts davon führt Code eines Plugins aus, und
// nichts davon startet eines: Das Gefundene ist nur das, worüber die
// Lehrkraft entscheidet und was spätere Schritte (Start, Werkzeuge, Skills)
// danach befragen -- [Plugins.aktivIn] sagt, welche Plugins in einem Profil
// zugestimmt und eingeschaltet sind.
//
// Die Zustimmung geben nur die Dialoge der App (plugin_verwaltung.dart),
// auf Klick der Lehrkraft. Es gibt keinen MCP-Weg dahin, und diese Datei wird
// von nichts unter lib/mcp oder lib/moodle eingebunden
// (test/plugin_zustimmung_test.dart).

import 'dart:io';

import 'package:path/path.dart' as p;

import '../einstellungen.dart';
import '../marketplace/vermerke.dart';
import '../mcp/werkzeugquelle.dart';
import '../protokoll.dart';
import 'beschreibung.dart';
import 'entscheidung.dart';
import 'plugin_update.dart' show PluginUpdatePruefung;
import 'program_path.dart';
import 'pruefsumme.dart';
import 'schnittstelle.dart';

/// Ein gefundener Plugin-Ordner: geladen oder mit dem Grund, warum nicht.
class PluginEintrag {
  const PluginEintrag({
    required this.ordner,
    required this.pfad,
    this.beschreibung,
    this.pruefsumme,
    this.verknuepfungen = const {},
    this.fehler,
    this.unpassend,
    this.verknuepfungsFehler = false,
  });

  /// Der Name des Ordners unter `plugins/`: Er ist der Schlüssel der Zustimmung
  /// in den Einstellungen und das, was das Protokoll nennt.
  final String ordner;

  /// Der Pfad des Plugin-Ordners.
  final String pfad;

  /// Gesetzt, wenn das Plugin lädt.
  final PluginBeschreibung? beschreibung;

  /// Die Prüfsumme (pruefsumme.dart); gesetzt, wenn das Plugin lädt.
  final String? pruefsumme;

  /// Die geprüften Verknüpfungen (`relativer Pfad -> normalisiertes Ziel`),
  /// gesetzt, wenn das Plugin lädt.
  final Map<String, String> verknuepfungen;

  /// Warum das Plugin nicht lädt, ein Satz auf Deutsch ohne Inhalte aus der
  /// Datei; null, wenn es lädt.
  final String? fehler;

  /// Gesetzt, wenn das Plugin nur deshalb nicht lädt, weil seine
  /// Schnittstellenversion nicht passt (schnittstelle.dart): welche Seite zu
  /// alt ist. [fehler] trägt dann den Satz dazu, und anders als bei jedem
  /// anderen Fehler sind [beschreibung] und [pruefsumme] gesetzt -- die
  /// Update-Prüfung braucht beide, um zu sehen, ob dem Stand zugestimmt war
  /// und woher ein Update käme (plugin_update.dart).
  final SchnittstellenUrteil? unpassend;

  /// Ob das Laden wegen einer ungültigen Verknüpfung im Plugin-Ordner gescheitert
  /// ist (E42, #437): Dann zeigt die App den Zustand „Problem“ mit [fehler].
  final bool verknuepfungsFehler;

  bool get ladbar => fehler == null;

  String get anzeigename => beschreibung?.name ?? ordner;

  /// Der Pfad des Programms, das ein Start ausführen würde; null, wenn das
  /// Plugin nicht lädt oder keines hat ([ohneProgramm]).
  String? get programmPfad => switch (beschreibung?.programm) {
    // A file that has vanished since the search keeps its named path: the start
    // then fails like any program that cannot be run.
    final String programm => resolveProgram(pfad, programm, windows: Platform.isWindows) ?? p.join(pfad, programm),
    null => null,
  };

  /// Ob das Plugin nur aus Skills besteht: moocp startet nichts.
  bool get ohneProgramm => beschreibung != null && beschreibung!.programm == null;
}

/// Sucht die Plugins in [ordner] (`plugins/` des Einstellungsordners): jeder
/// Unterordner ist eines, in der Reihenfolge der Namen ohne Rücksicht auf Groß-
/// und Kleinschreibung. Dateien daneben bleiben unbeachtet; ein Ordner, der
/// sich nicht lesen lässt oder eine Regel bricht, kommt mit dem Grund
/// ([PluginEintrag.fehler]) und lädt nicht. Gleicher Kurzname: Das spätere
/// Plugin in dieser Reihenfolge lädt nicht.
///
/// Ein Plugin, das nicht lädt, wird auch nicht gelesen: keine Prüfsumme. Die
/// Ausnahme ist eine Schnittstellenversion, die nicht zu [angeboten] passt
/// ([PluginEintrag.unpassend]): Dieses Plugin lädt nicht, behält aber
/// Beschreibung und Prüfsumme, weil ein Update es wieder passend machen kann.
Future<List<PluginEintrag>> pluginsFinden(
  Directory ordner, {
  Set<int> angeboten = angeboteneSchnittstellen,
  bool? windows,
}) async {
  final isWindows = windows ?? Platform.isWindows;
  if (!ordner.existsSync()) return [];
  final namen = <String, FileSystemEntity>{};
  for (final e in ordner.listSync(followLinks: false)) {
    // Nach dem Namen im Ordner, nicht nach dem ganzen Pfad.
    if (e is Directory || e is Link) namen[p.basename(e.path)] = e;
  }
  final sortiert = namen.keys.toList()
    ..sort((a, b) {
      final c = a.toLowerCase().compareTo(b.toLowerCase());
      return c != 0 ? c : a.compareTo(b);
    });
  final ergebnis = <PluginEintrag>[];
  final kurznamen = <String, String>{};
  for (final name in sortiert) {
    final pfad = namen[name]!.path;
    PluginEintrag fehler(String grund) => PluginEintrag(ordner: name, pfad: pfad, fehler: grund);
    if (namen[name] is Link) {
      ergebnis.add(fehler('Der Eintrag ist eine Verknüpfung; ein Plugin liegt als echter Ordner da.'));
      continue;
    }
    try {
      final beschreibung = beschreibungLesen(pfad);
      final vorher = kurznamen[beschreibung.kurzname];
      if (vorher != null) {
        ergebnis.add(fehler('Der Kurzname gehört schon zum Plugin im Ordner „$vorher“.'));
        continue;
      }
      final programm = beschreibung.programm;
      final programmPfad = programm == null ? null : resolveProgram(pfad, programm, windows: isWindows);
      if (programm != null && programmPfad == null) {
        ergebnis.add(fehler(missingProgramMessage('im Plugin-Ordner', windows: isWindows)));
        continue;
      }
      final geprueft = await pluginPruefsummeUndVerknuepfungen(Directory(pfad));
      if (programmPfad != null && !File(programmPfad).existsSync()) {
        ergebnis.add(fehler(missingProgramMessage('im Plugin-Ordner', windows: isWindows)));
        continue;
      }
      kurznamen[beschreibung.kurzname] = name;
      final urteil = schnittstelleUrteil(beschreibung.schnittstelle, angeboten: angeboten);
      ergebnis.add(PluginEintrag(
        ordner: name,
        pfad: pfad,
        beschreibung: beschreibung,
        pruefsumme: geprueft.summe,
        verknuepfungen: geprueft.verknuepfungen,
        fehler: urteil == SchnittstellenUrteil.passt
            ? null
            : schnittstelleGrund(urteil, beschreibung.schnittstelle, angeboten: angeboten),
        unpassend: urteil == SchnittstellenUrteil.passt ? null : urteil,
      ));
    } on PluginVerknuepfungsFehler catch (e) {
      ergebnis.add(PluginEintrag(ordner: name, pfad: pfad, fehler: e.grund, verknuepfungsFehler: true));
    } on PluginFehler catch (e) {
      ergebnis.add(fehler(e.grund));
    } on FileSystemException catch (e) {
      ergebnis.add(fehler('Die Dateien des Plugins lassen sich nicht lesen (${e.runtimeType}).'));
    }
  }
  return ergebnis;
}

/// Liest `plugin.json` im Plugin-Ordner [pfad]; wirft [PluginFehler]. Auch für
/// den Ordner eines Entwicklungs-Plugins (entwicklung.dart): Dort gilt die
/// Beschreibungsdatei wie bei einem installierten Plugin.
PluginBeschreibung beschreibungLesen(String pfad) {
  final datei = File(p.join(pfad, 'plugin.json'));
  if (!datei.existsSync()) throw const PluginFehler('Die Beschreibungsdatei plugin.json fehlt.');
  final String text;
  try {
    text = datei.readAsStringSync();
  } on FormatException {
    throw const PluginFehler('Die Beschreibungsdatei ist kein gültiger UTF-8-Text.');
  } on FileSystemException {
    throw const PluginFehler('Die Beschreibungsdatei lässt sich nicht lesen.');
  }
  return PluginBeschreibung.ausText(text);
}

enum PluginZustand {
  /// Zugestimmt, für genau diesen Stand.
  zugestimmt,

  /// Abgelehnt, für genau diesen Stand.
  abgelehnt,

  /// Für diesen Stand gibt es keine Entscheidung: neu, geändert oder neue
  /// Version. Die App fragt.
  offen,

  /// Lädt nicht ([PluginEintrag.fehler]); es wird nicht gefragt.
  nichtGeladen,

  /// Vom Marketplace zurückgerufen (E46): startet nicht, gleich woher es kommt
  /// und ob ihm zugestimmt ist; es wird nicht gefragt.
  zurueckgerufen,
}

/// Ergebnis beim Versuch, ein geprüftes Update (Archiv mit geprüfter
/// Prüfsumme, E42 #438/#439) ohne neue Zustimmung zu übernehmen.
enum PluginUpdateUebernahme {
  /// Keine Übernahme ohne neue Zustimmung: keine bisherige Zustimmung, alte
  /// Zustimmung ohne gespeicherte Rechte, erweiterte/geänderte Rechte oder
  /// Plugin nicht ladbar.
  neueZustimmungNoetig,

  /// Übernommen; die Rechte sind gleich geblieben.
  unveraendert,

  /// Übernommen; das Plugin verlangt weniger Rechte als bisher.
  verringert,
}

/// Was die App über ein von ihr geprüftes und eingesetztes Update weiß (E42,
/// #439): die Prüfsumme des Plugin-Ordners unmittelbar vor dem Einsetzen (null,
/// wenn sie sich nicht bilden ließ) und die des eingesetzten Archivs.
class PluginGepruefteInstallation {
  const PluginGepruefteInstallation({required this.vorher, required this.nachher, this.automatisch = false});

  /// Ohne Klick der Lehrkraft installiert (E46).
  final bool automatisch;

  final String? vorher;
  final String nachher;
}

/// Hinweis für die Lehrkraft nach einem geprüften Update ohne neue Zustimmung
/// (E42, #439).
String pluginUpdateHinweisText(PluginEintrag e, PluginUpdateUebernahme uebernahme, {bool automatisch = false}) {
  final name = e.anzeigename;
  final version = e.beschreibung?.version ?? '';
  final wurde = automatisch ? 'wurde automatisch' : 'wurde';
  return switch (uebernahme) {
    PluginUpdateUebernahme.verringert =>
      '„$name“ $wurde auf Version $version aktualisiert; es verlangt weniger Rechte als bisher.',
    PluginUpdateUebernahme.unveraendert =>
      '„$name“ $wurde auf Version $version aktualisiert; die Rechte sind gleich geblieben.',
    PluginUpdateUebernahme.neueZustimmungNoetig => '',
  };
}

/// Ein Plugin mit seinem Stand der Zustimmung.
class PluginStand {
  const PluginStand(this.eintrag, this.zustand, this.profile);

  final PluginEintrag eintrag;
  final PluginZustand zustand;

  /// Die Kennungen der Profile, in denen es eingeschaltet ist; nur bei
  /// [PluginZustand.zugestimmt] belegt.
  final Set<String> profile;

  /// Zugestimmt und in diesem Profil eingeschaltet.
  bool aktivIn(String profilKennung) => zustand == PluginZustand.zugestimmt && profile.contains(profilKennung);
}

/// Die gefundenen Plugins und die Entscheidungen der Lehrkraft darüber. Die
/// Entscheidungen stehen in [Einstellungen.plugins] und werden beim Ändern
/// gleich gespeichert.
class Plugins {
  Plugins(
    this._einstellungen,
    this._protokoll,
    this.eintraege, {
    Future<({String summe, Map<String, String> verknuepfungen})> Function(Directory ordner)? pruefsummeBilden,
  }) : _pruefsummeBilden = pruefsummeBilden ?? pluginPruefsummeUndVerknuepfungen;

  /// Bildet Prüfsumme und Verknüpfungen eines Plugin-Ordners neu, unmittelbar
  /// vor einer Zustimmung (#437). Tests ohne echten Ordner geben eine eigene an.
  final Future<({String summe, Map<String, String> verknuepfungen})> Function(Directory ordner) _pruefsummeBilden;

  /// Sucht in [ordner] und schreibt ins Protokoll, was nicht lädt (Ordner und
  /// Grund, nie Inhalte).
  static Future<Plugins> laden(Einstellungen einstellungen, Protokoll protokoll, Directory ordner) async {
    final eintraege = await pluginsFinden(ordner);
    for (final e in eintraege.where((e) => !e.ladbar)) {
      protokoll.eintrag(Art.fehler, 'Plugin im Ordner „${e.ordner}“ nicht geladen: ${e.fehler}');
    }
    return Plugins(einstellungen, protokoll, eintraege);
  }

  final Einstellungen _einstellungen;
  final Protokoll _protokoll;

  /// Wird gerufen, nachdem eine Entscheidung oder das Ein- oder Ausschalten in
  /// einem Profil gespeichert ist: Die Werkzeuge, die die Server der Profile
  /// anbieten, ändern sich damit (die App legt die Liste für die Brücke neu
  /// ab). Ein Fehler darin bleibt ohne Folge für die Entscheidung.
  void Function()? geaendert;

  /// Weitere Hörer für Änderungen an Entscheidungen oder Profilen (etwa um
  /// Plugin-Sitzungen sofort zu beenden, wenn ein Plugin in einem Profil
  /// ausgeschaltet wird).
  final _aenderungsHoerer = <void Function()>[];

  void beiAenderung(void Function() h) {
    if (!_aenderungsHoerer.contains(h)) _aenderungsHoerer.add(h);
  }

  void aenderungsHoererEntfernen(void Function() h) => _aenderungsHoerer.remove(h);

  /// Alles, was gefunden wurde, auch was nicht lädt, nach Ordnernamen
  /// geordnet.
  final List<PluginEintrag> eintraege;

  /// Updates found, by plugin folder. Kept here rather than in the view, so
  /// they last as long as the app runs.
  final foundUpdates = <String, PluginUpdatePruefung>{};

  PluginVermerke? _vermerke;

  /// Rückrufe und „eingestellt“ aus dem Marketplace; ändern sie sich, meldet
  /// das wie eine Entscheidung.
  PluginVermerke? get vermerke => _vermerke;

  set vermerke(PluginVermerke? neu) {
    if (identical(neu, _vermerke)) return;
    _vermerke?.removeListener(_gemeldet);
    _vermerke = neu?..addListener(_gemeldet);
  }

  /// Woher die Updates von [e] kommen: seine `updateSources`, sonst das
  /// Repository, unter dem der Marketplace seinen Kurznamen führt (E46).
  List<String> updateQuellen(PluginEintrag e) {
    final b = e.beschreibung;
    if (b == null) return const [];
    if (b.updateQuellen.isNotEmpty) return b.updateQuellen;
    final repository = _vermerke?.repository(b.kurzname);
    return repository == null ? const [] : [repository];
  }

  /// Der Grund, wenn der Stand von [e] zurückgerufen ist.
  String? rueckrufGrund(PluginEintrag e) {
    final b = e.beschreibung;
    return b == null ? null : _vermerke?.rueckruf(b.kurzname, b.version);
  }

  /// Der Grund, wenn [e] nicht mehr angeboten wird.
  String? eingestelltGrund(PluginEintrag e) {
    final b = e.beschreibung;
    return b == null ? null : _vermerke?.eingestellt(b.kurzname);
  }

  PluginStand stand(PluginEintrag e) {
    final summe = e.pruefsumme;
    final b = e.beschreibung;
    if (rueckrufGrund(e) != null) return PluginStand(e, PluginZustand.zurueckgerufen, const {});
    if (!e.ladbar || summe == null || b == null) return PluginStand(e, PluginZustand.nichtGeladen, const {});
    final entscheidung = _einstellungen.plugins[e.ordner];
    if (entscheidung == null || !entscheidung.gilt(b.version, summe)) {
      return PluginStand(e, PluginZustand.offen, const {});
    }
    // An older version of moocp did not show script templates: its consent does
    // not cover them, so the teacher is asked again (E51).
    if (entscheidung.zugestimmt &&
        b.scriptTemplates.any((t) => !(entscheidung.rechte?.scriptTemplates.contains(PluginRechte.templateKey(t)) ?? false))) {
      return PluginStand(e, PluginZustand.offen, const {});
    }
    return entscheidung.zugestimmt
        ? PluginStand(e, PluginZustand.zugestimmt, entscheidung.profile)
        : PluginStand(e, PluginZustand.abgelehnt, const {});
  }

  List<PluginStand> get staende => [for (final e in eintraege) stand(e)];

  /// Die Prüfsumme des Stands, dem im Ordner [ordner] zugestimmt ist; null ohne
  /// Zustimmung.
  String? zugestimmtePruefsumme(String ordner) {
    final entscheidung = _einstellungen.plugins[ordner];
    return entscheidung != null && entscheidung.zugestimmt ? entscheidung.pruefsumme : null;
  }

  /// Ob die Lehrkraft dem jetzigen Stand von [e] (Version und Prüfsumme)
  /// zugestimmt hat -- auch wenn das Plugin wegen seiner Schnittstellenversion
  /// gerade nicht lädt ([PluginEintrag.unpassend]). Nur für die
  /// Update-Prüfung (plugin_update.dart): Ihre Quellen stehen in der
  /// Beschreibungsdatei, und die zählt nur, wenn ihr zugestimmt ist.
  bool zugestimmtFuerStand(PluginEintrag e) {
    final b = e.beschreibung;
    final summe = e.pruefsumme;
    final entscheidung = _einstellungen.plugins[e.ordner];
    return b != null && summe != null && entscheidung != null && entscheidung.zugestimmt && entscheidung.gilt(b.version, summe);
  }

  /// Die Update-Stufe von [e] (E46).
  PluginUpdateStufe updateStufe(PluginEintrag e) =>
      _einstellungen.pluginUpdates[e.ordner]?.stufe ?? PluginUpdateStufe.benachrichtigen;

  /// Über welchen Weg [e] installiert wurde (E42, #438). Ohne gespeicherten
  /// Eintrag gilt „Eigener Installer“.
  PluginInstallationsherkunft herkunft(PluginEintrag e) =>
      _einstellungen.pluginHerkuenfte[e.ordner] ?? PluginInstallationsherkunft.eigenerInstaller;

  /// Speichert die Installationsherkunft für den Plugin-Ordner [ordner].
  Future<void> herkunftSetzen(String ordner, PluginInstallationsherkunft herkunft) async {
    _einstellungen.pluginHerkuenfte = {..._einstellungen.pluginHerkuenfte, ordner: herkunft};
    await _speichern('Installationsherkunft eines Plugins');
  }

  /// Liest [pluginsOrdner] neu ein und aktualisiert [eintraege] in place
  /// (z. B. nach „Plugin aus Datei installieren“). Liefert den Eintrag für
  /// [ordner], sofern vorhanden.
  Future<PluginEintrag?> neuLaden(Directory pluginsOrdner, {String? ordner}) async {
    final neu = await pluginsFinden(pluginsOrdner);
    eintraege
      ..clear()
      ..addAll(neu);
    _gemeldet();
    if (ordner == null) return null;
    return eintraege.where((e) => e.ordner == ordner).firstOrNull;
  }

  /// Setzt die Update-Stufe von [e] und speichert.
  Future<void> updateStufeSetzen(PluginEintrag e, PluginUpdateStufe stufe) async {
    if (updateStufe(e) == stufe) return;
    final alt = _einstellungen.pluginUpdates[e.ordner] ?? const PluginUpdateStand();
    _einstellungen.pluginUpdates = {..._einstellungen.pluginUpdates, e.ordner: alt.mit(stufe: stufe)};
    _protokoll.eintrag(Art.info, 'Plugin im Ordner „${e.ordner}“: Updates „${stufe.text}“');
    await _speichern('Update-Stufe eines Plugins');
  }

  /// Die Rechte, denen im Ordner [ordner] zugestimmt ist; null ohne
  /// Zustimmung oder ohne gespeicherte Rechte.
  PluginRechte? zugestimmteRechte(String ordner) {
    final entscheidung = _einstellungen.plugins[ordner];
    return entscheidung != null && entscheidung.zugestimmt ? entscheidung.rechte : null;
  }

  /// Ob die Plugins nach dem Laden eine Abweichung zur früheren Zustimmung
  /// zeigen, die (auch) auf geänderte Verknüpfungsziele zurückgeht (E42, #437).
  bool verknuepfungenSeitZustimmungGeaendert(PluginEintrag e) {
    final alt = _einstellungen.plugins[e.ordner];
    if (alt == null || !alt.zugestimmt) return false;
    final b = e.beschreibung;
    final summe = e.pruefsumme;
    if (!e.ladbar || b == null || summe == null) return false;
    if (alt.gilt(b.version, summe)) return false;
    return alt.verknuepfungenGeaendert(e.verknuepfungen);
  }

  /// Die Plugins, über deren jetzigen Stand noch nicht entschieden ist.
  List<PluginStand> get offene => staende.where((s) => s.zustand == PluginZustand.offen).toList();

  /// Die Plugins, die in dem Profil mit dieser Kennung zugestimmt und
  /// eingeschaltet sind. Gefragt wird nach der Prüfsumme, die beim Start
  /// gebildet wurde: Wer ein Plugin startet, bildet sie unmittelbar davor noch
  /// einmal und vergleicht, denn in der Zeit dazwischen kann jemand Dateien
  /// austauschen.
  List<PluginStand> aktivIn(String profilKennung) => staende.where((s) => s.aktivIn(profilKennung)).toList();

  /// Hält die Entscheidung über den jetzigen Stand von [e] fest und speichert
  /// sie. [profile] sind bei einer Zustimmung die Profile, in denen das Plugin
  /// eingeschaltet ist. Scheitert das Speichern, gilt die Entscheidung für
  /// diesen Lauf, das Protokoll nennt den Fehlertyp, und beim nächsten Start
  /// wird wieder gefragt. [vorSpeichern] läuft, wenn die Prüfungen bestanden
  /// sind und die Entscheidung noch nicht gilt; wirft es, bleibt alles, wie es
  /// war, und der Fehler geht an den Aufrufer.
  Future<void> entscheiden(
    PluginEintrag e, {
    required bool zugestimmt,
    Set<String> profile = const {},
    Future<void> Function()? vorSpeichern,
  }) async {
    final b = e.beschreibung;
    final summe = e.pruefsumme;
    if (!e.ladbar || b == null || summe == null) {
      throw StateError('Über ein Plugin, das nicht lädt, wird nicht entschieden.');
    }
    Map<String, String> verknuepfungen = const {};
    if (zugestimmt) {
      // Unmittelbar bei der Zustimmung noch einmal prüfen (E42, #437): Zwischen
      // dem Laden und dem Klick auf „Zustimmen“ kann eine Verknüpfung oder
      // Datei geändert worden sein.
      final ({String summe, Map<String, String> verknuepfungen}) aktuell;
      try {
        aktuell = await _pruefsummeBilden(Directory(e.pfad));
      } on PluginFehler catch (f) {
        _protokoll.eintrag(Art.fehler, 'Plugin im Ordner „${e.ordner}“ nicht zugestimmt: ${f.grund}');
        rethrow;
      } on FileSystemException catch (x) {
        final grund = 'Die Dateien des Plugins lassen sich nicht lesen (${x.runtimeType}).';
        _protokoll.eintrag(Art.fehler, 'Plugin im Ordner „${e.ordner}“ nicht zugestimmt: $grund');
        throw PluginFehler(grund);
      }
      if (aktuell.summe != summe) {
        const grund =
            'Die Dateien oder Verknüpfungen des Plugins haben sich geändert; '
            'starten Sie moocp neu, dann fragt moocp erneut.';
        _protokoll.eintrag(Art.fehler, 'Plugin im Ordner „${e.ordner}“ nicht zugestimmt: $grund');
        throw const PluginFehler(grund);
      }
      verknuepfungen = aktuell.verknuepfungen;
    }
    await vorSpeichern?.call();
    // Die Werkzeugliste gehört zum Stand, dem zugestimmt war: Wer demselben
    // Stand noch einmal zustimmt (etwa mit anderen Profilen), behält sie, jede
    // andere Entscheidung beginnt ohne.
    final alt = _einstellungen.plugins[e.ordner];
    final behalten = zugestimmt && alt != null && alt.zugestimmt && alt.gilt(b.version, summe) ? alt.werkzeuge : null;
    _einstellungen.plugins = {
      ..._einstellungen.plugins,
      e.ordner: PluginEntscheidung(
        version: b.version,
        pruefsumme: summe,
        zugestimmt: zugestimmt,
        profile: zugestimmt ? {...profile} : const {},
        werkzeuge: behalten,
        verknuepfungen: verknuepfungen,
        rechte: zugestimmt ? PluginRechte.ausBeschreibung(b) : alt?.rechte,
      ),
    };
    _protokoll.eintrag(Art.info, 'Plugin im Ordner „${e.ordner}“: ${zugestimmt ? 'Zustimmung erteilt' : 'abgelehnt'}');
    await _speichern();
    _gemeldet();
  }

  /// Übernimmt ein aus einer Update-Quelle mit geprüfter Prüfsumme
  /// installiertes Update von [e] ohne neue Zustimmung, wenn dem Stand vor dem
  /// Einsetzen zugestimmt war, [e] genau das eingesetzte Archiv ist
  /// ([installation]) und die Rechte nicht gewachsen sind (E42, #439).
  ///
  /// Aktualisiert Version, Prüfsumme, Verknüpfungen und Rechte bei
  /// unveränderten Profilen und verwirft die gemerkte Werkzeugliste des alten
  /// Stands. Liefert [PluginUpdateUebernahme.neueZustimmungNoetig], wenn eine
  /// neue Zustimmung nötig ist (dann bleibt der Stand offen).
  Future<PluginUpdateUebernahme> geprueftesUpdateUebernehmen(
    PluginEintrag e,
    PluginGepruefteInstallation installation,
  ) async {
    final b = e.beschreibung;
    final summe = e.pruefsumme;
    if (!e.ladbar || b == null || summe == null || summe != installation.nachher) {
      return PluginUpdateUebernahme.neueZustimmungNoetig;
    }
    final alt = _einstellungen.plugins[e.ordner];
    if (alt == null || !alt.zugestimmt || alt.pruefsumme != installation.vorher) {
      return PluginUpdateUebernahme.neueZustimmungNoetig;
    }
    final alteRechte = alt.rechte;
    if (alteRechte == null) {
      return PluginUpdateUebernahme.neueZustimmungNoetig;
    }
    final neueRechte = PluginRechte.ausBeschreibung(b);
    final vergleich = alteRechte.vergleichenMit(neueRechte);
    if (vergleich == PluginRechteVergleich.erweitert) {
      return PluginUpdateUebernahme.neueZustimmungNoetig;
    }
    if (alt.gilt(b.version, summe)) {
      return PluginUpdateUebernahme.unveraendert;
    }

    // Wie bei entscheiden(): Prüfsumme und Verknüpfungen unmittelbar vor der
    // Übernahme gegen den Ordner auf Platte prüfen.
    final ({String summe, Map<String, String> verknuepfungen}) aktuell;
    try {
      aktuell = await _pruefsummeBilden(Directory(e.pfad));
    } on PluginFehler catch (f) {
      _protokoll.eintrag(Art.fehler, 'Plugin im Ordner „${e.ordner}“: Update nicht übernommen (${f.grund})');
      return PluginUpdateUebernahme.neueZustimmungNoetig;
    } on FileSystemException catch (x) {
      _protokoll.eintrag(
        Art.fehler,
        'Plugin im Ordner „${e.ordner}“: Update nicht übernommen (${x.runtimeType})',
      );
      return PluginUpdateUebernahme.neueZustimmungNoetig;
    }
    if (aktuell.summe != summe) {
      _protokoll.eintrag(
        Art.fehler,
        'Plugin im Ordner „${e.ordner}“: Update nicht übernommen (Dateien haben sich zwischenzeitlich geändert)',
      );
      return PluginUpdateUebernahme.neueZustimmungNoetig;
    }

    _einstellungen.plugins = {
      ..._einstellungen.plugins,
      e.ordner: PluginEntscheidung(
        version: b.version,
        pruefsumme: summe,
        zugestimmt: true,
        profile: {...alt.profile},
        werkzeuge: null,
        verknuepfungen: aktuell.verknuepfungen,
        rechte: neueRechte,
      ),
    };
    final zusatz = vergleich == PluginRechteVergleich.verringert ? 'Rechte verringert' : 'Rechte unverändert';
    _protokoll.eintrag(
      Art.info,
      'Plugin im Ordner „${e.ordner}“: Update auf Version ${b.version} ohne neue Zustimmung übernommen ($zusatz)',
    );
    await _speichern();
    _gemeldet();
    return vergleich == PluginRechteVergleich.verringert
        ? PluginUpdateUebernahme.verringert
        : PluginUpdateUebernahme.unveraendert;
  }

  /// Ob das Plugin [e] gegenüber seiner bisherigen Zustimmung von „ohne Weg
  /// zur KI“ auf einen Weg zur KI wechselt (z. B. `werkzeuge: true`, E42 #439).
  /// Dann weist die neue Zustimmung auf eine vorhandene Ablage hin und bietet
  /// an, sie zu löschen.
  bool wechseltAufWegZurKi(PluginEintrag e) {
    final b = e.beschreibung;
    if (!e.ladbar || b == null || !b.hatWegZurKi) return false;
    final alt = _einstellungen.plugins[e.ordner];
    // Auch nach einer Ablehnung: Sie behält die zuletzt zugestimmten Rechte.
    final alteRechte = alt?.rechte;
    if (alteRechte == null) return false;
    return !alteRechte.hatWegZurKi;
  }

  /// Merkt die Werkzeugliste, die das gestartete Plugin [e] genannt hat, bei
  /// seiner Zustimmung in den Einstellungen, damit `moocp.exe
  /// --werkzeugliste` sie ohne das Plugin ausgeben kann (werkzeugliste.dart).
  /// Ohne Zustimmung für den jetzigen Stand geschieht nichts; ist die Liste
  /// dieselbe wie die gemerkte, wird nichts geschrieben (die Brücke liest die
  /// Datei, und ein Schreiben bei jedem Start brächte ihr nichts).
  Future<void> werkzeugeMerken(PluginEintrag e, List<WerkzeugBeschreibung> werkzeuge) async {
    if (stand(e).zustand != PluginZustand.zugestimmt) return;
    final alt = _einstellungen.plugins[e.ordner]!;
    if (alt.hatWerkzeuge(werkzeuge)) return;
    _einstellungen.plugins = {..._einstellungen.plugins, e.ordner: alt.mitWerkzeugen(werkzeuge)};
    _protokoll.eintrag(
      Art.info,
      'Plugin im Ordner „${e.ordner}“: Werkzeugliste gemerkt (${werkzeuge.length} ${werkzeuge.length == 1 ? 'Werkzeug' : 'Werkzeuge'})',
    );
    await _speichern('Werkzeugliste eines Plugins');
  }

  /// Verwirft jede gemerkte Werkzeugliste, die zu keinem zugestimmten Stand
  /// mehr gehört: Das Plugin gibt es nicht mehr oder lädt nicht, es ist
  /// abgelehnt, oder sein Stand (Version, Prüfsumme) ist ein anderer als der,
  /// dem zugestimmt war. Die Zustimmung selbst bleibt dabei unberührt, mit
  /// einer Ausnahme: Gibt es den Ordner des Plugins nicht mehr, vergisst die
  /// App die ganze Entscheidung (Zustimmung oder Ablehnung, Profile). Wer ein
  /// Plugin deinstalliert, zieht seine Zustimmung zurück; nach einer
  /// Neuinstallation fragt die App wieder, auch bei unverändertem Stand. Ohne
  /// etwas zu verwerfen wird nichts geschrieben.
  Future<void> werkzeugeAufraeumen() async {
    final verworfen = <String>[];
    final vergessen = <String>[];
    final neu = <String, PluginEntscheidung>{};
    for (final MapEntry(:key, :value) in _einstellungen.plugins.entries) {
      final eintrag = eintraege.where((e) => e.ordner == key).firstOrNull;
      if (eintrag == null) {
        vergessen.add(key);
        continue;
      }
      final gilt = stand(eintrag).zustand == PluginZustand.zugestimmt;
      if (gilt || value.werkzeuge == null) {
        neu[key] = value;
      } else {
        neu[key] = value.mitWerkzeugen(null);
        verworfen.add(key);
      }
    }
    if (verworfen.isEmpty && vergessen.isEmpty) return;
    _einstellungen.plugins = neu;
    if (vergessen.isNotEmpty) {
      final h = {..._einstellungen.pluginHerkuenfte};
      for (final ordner in vergessen) {
        h.remove(ordner);
      }
      _einstellungen.pluginHerkuenfte = h;
    }
    for (final ordner in verworfen) {
      _protokoll.eintrag(Art.info, 'Plugin im Ordner „$ordner“: Werkzeugliste verworfen');
    }
    for (final ordner in vergessen) {
      _protokoll.eintrag(Art.info, 'Plugin im Ordner „$ordner“: Ordner fehlt, Entscheidung vergessen');
    }
    await _speichern('Werkzeugliste eines Plugins');
  }

  /// Schaltet ein zugestimmtes Plugin in einem Profil ein oder aus, ohne neue
  /// Zustimmung. Ohne Zustimmung für den jetzigen Stand geschieht nichts: Was
  /// nicht angenommen ist, lässt sich auch nicht einschalten.
  Future<void> profilSchalten(PluginEintrag e, String profilKennung, bool an) async {
    final s = stand(e);
    if (s.zustand != PluginZustand.zugestimmt || s.profile.contains(profilKennung) == an) return;
    final neu = {...s.profile};
    an ? neu.add(profilKennung) : neu.remove(profilKennung);
    _einstellungen.plugins = {
      ..._einstellungen.plugins,
      e.ordner: _einstellungen.plugins[e.ordner]!.mitProfilen(neu),
    };
    _protokoll.eintrag(
      Art.info,
      'Plugin im Ordner „${e.ordner}“: in Profil $profilKennung ${an ? 'eingeschaltet' : 'ausgeschaltet'}',
    );
    await _speichern();
    _gemeldet();
  }

  /// Deinstalliert das Plugin [e]: löscht seinen Plugin-Ordner, entfernt seine
  /// Zustimmung und Update-Einstellung und meldet die Änderung. Läuft das
  /// Plugin, muss der Aufrufer es vorher beenden (`LaufendePlugins.pluginBeenden`).
  Future<void> deinstallieren(PluginEintrag e) async {
    final dir = Directory(e.pfad);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    eintraege.removeWhere((x) => x.ordner == e.ordner);
    if (_einstellungen.plugins.containsKey(e.ordner)) {
      _einstellungen.plugins = {..._einstellungen.plugins}..remove(e.ordner);
    }
    if (_einstellungen.pluginUpdates.containsKey(e.ordner)) {
      _einstellungen.pluginUpdates = {..._einstellungen.pluginUpdates}..remove(e.ordner);
    }
    if (_einstellungen.pluginHerkuenfte.containsKey(e.ordner)) {
      _einstellungen.pluginHerkuenfte = {..._einstellungen.pluginHerkuenfte}..remove(e.ordner);
    }
    _protokoll.eintrag(Art.info, 'Plugin im Ordner „${e.ordner}“ deinstalliert');
    await _speichern('Plugin-Deinstallation');
    _gemeldet();
  }

  void _gemeldet() {
    try {
      geaendert?.call();
    } catch (e) {
      _protokoll.eintrag(Art.fehler, 'Änderung eines Plugins nicht weitergegeben (${e.runtimeType})');
    }
    for (final h in List.of(_aenderungsHoerer)) {
      try {
        h();
      } catch (e) {
        _protokoll.eintrag(Art.fehler, 'Änderung eines Plugins nicht weitergegeben (${e.runtimeType})');
      }
    }
  }

  Future<void> _speichern([String was = 'Plugin-Entscheidung']) async {
    try {
      await _einstellungen.speichern();
    } catch (e) {
      _protokoll.eintrag(Art.fehler, '$was nicht gespeichert (${e.runtimeType})');
    }
  }
}
