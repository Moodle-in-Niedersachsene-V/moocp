// Einstellungen, die einen Neustart überleben: Moodle-Adressen der Profile,
// die gewählten Skills und die Update-Prüfung. Einen Zugangsschlüssel für die
// KI-Werkzeuge gibt es nicht (E6); die Datei gehört dem Konto allein (0600 auf
// Linux und Mac, [speichern]).
// Die Freigabestufe liegt je Moodle-Instanz im Profil; `bestaetigungen` bleibt
// für ältere Einstellungsdateien erhalten.
//
// Bewusst NICHT hier: Benutzername und Passwort. Die leben im Arbeitsspeicher,
// solange die App läuft -- und nur mit Haken „Anmeldedaten speichern" auch
// dauerhaft, siehe anmeldedaten.dart (Passwort mit DPAPI verschlüsselt).
// Ebenso wenig der Arbeitsordner: Der liegt fest und lebt nur so lange wie
// die App (arbeitsordner.dart).

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'einrichtung.dart' show SchoolSelection, werkzeugSkillGueltig;
import 'einstellungen_ort.dart';
import 'freigabe.dart';
import 'marketplace/liste.dart' show zielgruppen;
import 'plugin/entscheidung.dart';
import 'plattform/datei_rechte.dart';
import 'profil.dart';
import 'update/update_kanal.dart';
import 'window_placement.dart';

class Einstellungen {
  static const _bekannt = {
    // `schluessel` und `schluesselPlatzhalter` gehören [_platzhalter]: kein
    // unbekanntes Feld, das beim Speichern unverändert zurückkäme.
    'moodleAdresse', 'profile', 'port', 'schluessel', 'schluesselPlatzhalter', 'bestaetigungen',
    'wahlSkills', 'federalState', 'schoolTypes', 'werkzeugeAbgewaehlt', 'updatePruefen', 'updateZuletzt',
    'updateEtags', 'updateSeiten', 'updateKanal', 'nightlyHinweisGesehen', 'updateErwartet',
    'plugins', 'pluginUpdates', 'pluginHerkuenfte', 'pluginSkillOrdner',
    'fremdeSkillOrdner', 'skillFehlerGesehen', 'schnittstelleGesehen', 'printPreparationNoticesSeen', 'fensterlage',
    'einstellungenMenueEingeklappt', 'marketplaceZielgruppe', 'marketplaceZuletzt', 'pluginHinweiseGesehen',
  };
  static const _pluginFelder = {'version', 'pruefsumme', 'zugestimmt', 'profile', 'werkzeuge', 'verknuepfungen', 'rechte'};
  static const _updateFelder = {'aus', 'automatisch', 'zuletzt'};

  // Nur unbekannte Felder aufbewahren: bekannte, auch ungültige Werte dürfen
  // beim Speichern die validierten Werte oder deren Weglassen nicht überlagern.
  Map<String, Object?> _unbekannt = {};
  Map<String, Map<String, Object?>> _unbekanntePlugins = {};
  Map<String, Map<String, Object?>> _unbekannteUpdates = {};

  static Map<String, Object?> _rest(Object? wert, Set<String> bekannt) => wert is Map
      ? {for (final e in wert.entries) if (e.key is String && !bekannt.contains(e.key)) e.key as String: e.value}
      : {};

  static Map<String, Map<String, Object?>> _resteJeEintrag(Object? wert, Set<String> bekannt) => wert is Map
      ? {for (final e in wert.entries) if (e.key is String) e.key as String: _rest(e.value, bekannt)}
      : {};

  static Map<String, String> _zeichenfolgen(Object? wert) => wert is Map
      ? {for (final e in wert.entries) if (e.key is String && e.value is String) e.key as String: e.value as String}
      : {};

  /// [moodleAdresse] ist der Altbestand eines einzelnen Moodle und wird zum
  /// ersten Profil ([profile]). Mit [profile] gewinnt die Liste.
  Einstellungen({
    String moodleAdresse = '',
    List<Profil>? profile,
    this.bestaetigungen = Bestaetigungen.vorgabe,
    this.wahlSkills,
    this.schoolSelection,
    this.werkzeugeAbgewaehlt = const {},
    this.updatePruefen,
    UpdateKanal updateKanal = UpdateKanal.stabil,
    this.nightlyHinweisGesehen = false,
    Map<String, String>? updateEtags,
    Map<String, String>? updateSeiten,
    this.updateZuletzt,
    this.updateErwartet,
    Map<String, PluginEntscheidung>? plugins,
    Map<String, PluginUpdateStand>? pluginUpdates,
    Map<String, PluginInstallationsherkunft>? pluginHerkuenfte,
    Set<String> pluginSkillOrdner = const {},
    Set<String> fremdeSkillOrdner = const {},
    Set<String> skillFehlerGesehen = const {},
    Set<String> schnittstelleGesehen = const {},
    Set<String> printPreparationNoticesSeen = const {},
    this.windowPlacement,
  })  : _updateKanalWert = updateKanal.name,
        updateEtags = Map.of(updateEtags ?? const {}),
        updateSeiten = Map.of(updateSeiten ?? const {}),
        plugins = Map.of(plugins ?? const {}),
        pluginUpdates = Map.of(pluginUpdates ?? const {}),
        pluginHerkuenfte = Map.of(pluginHerkuenfte ?? const {}),
        pluginSkillOrdner = {...pluginSkillOrdner},
        schnittstelleGesehen = {...schnittstelleGesehen},
        printPreparationNoticesSeen = {...printPreparationNoticesSeen},
        fremdeSkillOrdner = {...fremdeSkillOrdner},
        skillFehlerGesehen = {...skillFehlerGesehen},
        profile = _verteilt(profile ?? (moodleAdresse.isEmpty ? [] : [Profil.migriert(moodleAdresse)]));

  /// Die Moodle-Instanzen, mit denen die App angemeldet sein kann. Das erste
  /// Profil hat die Kennung `standard` (profil.dart), wenn es aus dem
  /// Altbestand stammt oder als erstes angelegt wurde.
  List<Profil> profile;

  /// Port des MCP-Servers des ersten Profils, also des Altbestands (E31). Die
  /// weiteren Profile haben ihren Port in [profile].
  int get port => profile.isEmpty ? standardPort : profile.first.port;

  /// Vergibt fehlende Ports und Servernamen und macht beide eindeutig. Das
  /// erste Profil behält seinen Port; jedes weitere bekommt den nächsten freien
  /// Port ab [standardPort]. Doppelte Servernamen bekommen eine Zählnummer.
  /// Der Port dient dem MCP-Server nicht mehr (er hat einen Kanal nur für das
  /// Konto, mcp/kanal.dart), bleibt aber in der Datei und je Profil
  /// verschieden, damit auch die Version, zu der die Lehrkraft zurückkehrt
  /// (E39), die Datei so liest, wie sie sie braucht. Vollständige, eindeutige
  /// Profile bleiben unverändert.
  static List<Profil> _verteilt(List<Profil> liste) {
    final vergeben = <int>{for (final p in liste) if (p.port > 0) p.port};
    final namen = <String>{};
    int freierPort() {
      var n = standardPort;
      while (vergeben.contains(n)) {
        n++;
      }
      vergeben.add(n);
      return n;
    }

    final ergebnis = <Profil>[];
    for (final p in liste) {
      final port = p.port > 0 && !ergebnis.any((q) => q.port == p.port) ? p.port : freierPort();
      var mcp = p.mcpName;
      var zaehler = 2;
      final basis = mcp;
      while (namen.contains(mcp)) {
        mcp = '$basis-${zaehler++}';
      }
      namen.add(mcp);
      ergebnis.add(p.copyWith(port: port, mcpName: mcp));
    }
    return ergebnis;
  }

  /// Die Adresse des ersten Profils. Der Dialog und die Titelzeile arbeiten
  /// noch mit einer Adresse; ein zweites Profil kommt über [profile].
  String get moodleAdresse => profile.isEmpty ? '' : profile.first.adresse;

  set moodleAdresse(String a) {
    if (profile.isEmpty) {
      if (a.isNotEmpty) profile = [Profil.migriert(a)];
      return;
    }
    profile[0] = profile[0].copyWith(adresse: a);
  }

  /// Alte globale Freigabestufe, nur zur Migration und für ältere Versionen.
  Bestaetigungen bestaetigungen;

  /// The skills an earlier version let the teacher tick. Nothing here uses it
  /// any more (E53) except the preselection on the query page; it is written
  /// back unchanged so that a version the teacher returns to (E39) still finds
  /// its choice.
  Set<String>? wahlSkills;

  /// Federal state and school types (E53); null until the teacher has answered.
  /// Stored as `federalState` and `schoolTypes`.
  SchoolSelection? schoolSelection;

  /// Die KI-Werkzeuge, die die Lehrkraft im Dialog abgewählt hat
  /// (einrichtung.dart, KiWerkzeug.id). Gespeichert wird, was abgewählt
  /// ist, nicht was gewählt: So erscheint ein Werkzeug, das erst nach der
  /// App installiert wurde, von selbst im Dialog.
  Set<String> werkzeugeAbgewaehlt;

  /// Ob die App einmal täglich bei GitHub nach einer neuen Version sehen
  /// darf; null, solange nicht gefragt wurde (update.dart). Ohne
  /// ausdrückliches Ja fragt die App niemanden -- auch GitHub nicht.
  bool? updatePruefen;

  Object? _updateKanalWert;

  /// App-weit, unabhängig von Instanzprofilen und Plugins (E39). Unbekannte
  /// Werte wirken als Stabil und bleiben bis zur ausdrücklichen Wahl erhalten.
  UpdateKanal get updateKanal => UpdateKanal.aus(_updateKanalWert);
  set updateKanal(UpdateKanal kanal) => _updateKanalWert = kanal.name;
  bool nightlyHinweisGesehen;

  /// ETag je Release-Adresse; Kanäle und Herkünfte teilen keinen Cache.
  final Map<String, String> updateEtags;

  /// Zum ETag gehöriger Release-Inhalt samt Weiter-Link, je Seite als JSON.
  final Map<String, String> updateSeiten;

  /// Tag der letzten Prüfung (`2026-10-03`), gesetzt auch nach einem
  /// Fehlversuch: Sonst wartete jemand ohne Netz bei jedem Start erneut auf
  /// die Zeitgrenze.
  String? updateZuletzt;

  /// Die Version, deren Installer gerade gestartet wurde; der nächste Start
  /// vergleicht sie mit der eigenen und meldet Erfolg oder Fehlschlag. Die
  /// App ist währenddessen beendet und sieht sonst nichts davon.
  String? updateErwartet;

  /// Was die Lehrkraft über Plugins entschieden hat, je Plugin-Ordner
  /// (plugin/entscheidung.dart). Die Zustimmung steht hier und nicht neben dem
  /// Plugin: Sie gehört der Lehrkraft, und ein Plugin kann sie nicht selbst
  /// mitbringen. Wer die Map ändert, ersetzt sie als Ganzes (so lässt sich ein
  /// Speicherfehler zurückrollen).
  Map<String, PluginEntscheidung> plugins;

  /// Die Update-Prüfung je Plugin-Ordner (plugin/entscheidung.dart,
  /// PluginUpdateStand): ob sie abgeschaltet ist und wann zuletzt geprüft
  /// wurde. Ob überhaupt geprüft wird, entscheidet zuerst [updatePruefen]; ein
  /// eigenes Ja je Plugin gibt es nicht.
  Map<String, PluginUpdateStand> pluginUpdates;

  /// Über welchen Weg ein Plugin installiert wurde (E42, #438), je
  /// Plugin-Ordner. Fehlt ein Eintrag, gilt „Eigener Installer“.
  Map<String, PluginInstallationsherkunft> pluginHerkuenfte;

  /// Die Ordner von Plugin-Skills, die die App in den KI-Werkzeugen
  /// installiert hat, je `<Werkzeug>/<Name>` (einrichtung.dart,
  /// pluginSkillsGemerkt, werkzeugSkill). Nur diese entfernt sie, wenn das
  /// Plugin abgelehnt, ausgeschaltet oder fort ist, und bei der
  /// Deinstallation (`--claude-entfernen`) -- die Plugins selbst sind dann
  /// vielleicht schon nicht mehr lesbar --, und nur im Werkzeug, in dem sie
  /// sie installiert hat. Beim Lesen fällt jeder Eintrag weg, der nicht diese
  /// Form hat: Aus ihm wird ein Pfad zum Löschen.
  Set<String> pluginSkillOrdner;

  /// Ordner in den Skill-Ordnern der KI-Werkzeuge, die den Namen eines
  /// Plugin-Skills tragen, aber nicht von moocp stammen, je `<Werkzeug>/<Name>`
  /// (einrichtung.dart, einrichtungPruefen, fremderOrdner). Die Einrichtung
  /// überschreibt und entfernt sie nicht.
  Set<String> fremdeSkillOrdner;

  /// Die Dialoge „Plugin bleibt aus“ (unpassende Schnittstelle), die die
  /// Lehrkraft schon gesehen hat: je Plugin-Ordner ein Eintrag aus Ordner,
  /// Version und Prüfsumme des Plugins und Version der App
  /// (plugin/plugin_update.dart, schnittstelleStand). Ein gesehener erscheint
  /// nicht noch einmal, außer er bietet ein Update an.
  Set<String> schnittstelleGesehen;

  /// The print preparation notices (E44) the teacher has already seen, one
  /// entry `<profile id>|<notice key>` each (print_preparation/state.dart,
  /// noticeKey). A seen key is never shown again for that profile; entries of
  /// profiles that no longer exist are dropped on saving.
  Set<String> printPreparationNoticesSeen;

  /// Die unbrauchbaren Skill-Pakete von Plugins, die die Lehrkraft im Dialog
  /// „KI-Werkzeuge einrichten“ schon gesehen hat, je Plugin ein Stand
  /// (plugin/skills.dart, PluginSkills.fehlerStand). Ein Stand, der hier
  /// fehlt, öffnet den Dialog beim Start; ein gesehener nicht noch einmal.
  Set<String> skillFehlerGesehen;

  /// Ob das Menü links in den Einstellungen nur Symbole zeigt; null, solange
  /// die Lehrkraft es nie gewählt hat (dann klappt es beim ersten Öffnen von
  /// „Plugins“ ein). Ältere Versionen behalten das Feld als unbekanntes.
  bool? einstellungenMenueEingeklappt;

  /// Die im Marketplace gewählte Zielgruppe (marketplace/liste.dart); null:
  /// alle.
  String? marketplaceZielgruppe;

  /// Tag des letzten Abrufs der Liste des Marketplace beim Start (E46), wie
  /// [updateZuletzt].
  String? marketplaceZuletzt;

  /// Die Hinweise zu Rückruf und „eingestellt“, die die Lehrkraft beim Start
  /// gesehen hat (plugin/plugin_update.dart); jeder erscheint einmal.
  Set<String> pluginHinweiseGesehen = {};

  /// Where the app window was last, once for the whole app and not per
  /// profile: there is one window (E32). Null until the window has been
  /// moved, resized or maximized once (plattform/window_placement_keeper.dart).
  /// Stored under `fensterlage`; older versions keep it as an unknown field.
  WindowPlacement? windowPlacement;

  static File get _datei => einstellungenDatei;

  /// Zufallswerte, die nur für ältere Versionen in der Datei stehen (E39):
  /// Eine Version vor dem Kanal (E6) erzeugte ohne `schluessel` bei jedem
  /// Start einen neuen und trüge ihn in die Einträge der KI-Werkzeuge ein, die
  /// dann bei jedem Start veralteten. Mit den Platzhaltern bleibt der Wert
  /// stabil. **Sie sind kein Zugangsschlüssel**: Kein Kanal und kein Server liest
  /// sie, und sie gewähren nichts. Der Wert hat keine Wirkung und kann einer
  /// sein, den eine ältere Version erzeugt hat (sie schreibt ihn bei jedem
  /// Speichern zurück); eine Datei ohne die Marke `schluesselPlatzhalter` bekommt
  /// beim Laden neue Werte.
  /// Der Schlüssel `''` ist der globale, sonst die Kennung des Profils.
  final Map<String, String> _platzhalter = {};

  static String _zufall() {
    final r = Random.secure();
    return List.generate(32, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  /// Ergänzt fehlende Platzhalter und verwirft die von Profilen, die es nicht gibt.
  void _platzhalterErgaenzen() {
    _platzhalter.putIfAbsent('', _zufall);
    final kennungen = {for (final p in profile) if (!p.istStandard) p.kennung};
    _platzhalter.removeWhere((k, _) => k.isNotEmpty && !kennungen.contains(k));
    for (final k in kennungen) {
      _platzhalter.putIfAbsent(k, _zufall);
    }
  }

  static Future<Einstellungen> laden({File? datei}) async {
    final quelle = datei ?? _datei;
    final standard = Einstellungen(moodleAdresse: '');
    try {
      if (await quelle.exists()) {
        final j = jsonDecode(await quelle.readAsString()) as Map<String, dynamic>;
        final e = Einstellungen.aus(j, standard);
        // Eine Datei ohne die Marke wird mit neuen Platzhaltern geschrieben
        // ([_platzhalter]): Ein Zugangsschlüssel aus einer Datei ohne Marke bleibt
        // nirgends stehen (E6). Auch eine Datei, die schon stimmt,
        // bekommt die Rechte, die ihr zustehen.
        if (schluesselErneuern(j)) {
          try {
            await e._speichern(quelle);
          } catch (_) {
            // Nicht schreibbar: Gelesen wird sie ohne die Schlüssel trotzdem.
          }
        } else {
          dateiRechteSetzen(quelle);
        }
        return e;
      }
    } catch (_) {
      // Kaputte Datei: mit den Standardwerten weiter und beim Speichern ersetzen.
    }
    await standard._speichern(quelle);
    return standard;
  }

  /// Ob die Datei neu geschrieben werden muss, damit die Werte für ältere
  /// Versionen stimmen: Ohne die Marke `schluesselPlatzhalter` stammt ein
  /// Schlüssel aus einer früheren Version, und es fehlt der globale oder der
  /// eines nicht-Standard-Profils.
  static bool schluesselErneuern(Map<String, dynamic> j) {
    if (j['schluesselPlatzhalter'] != true || j['schluessel'] is! String) return true;
    final liste = j['profile'];
    if (liste is! List) return false;
    return liste.any((e) =>
        e is Map && e['kennung'] != Profil.standardKennung && e['kennung'] is String && e['schluessel'] is! String);
  }

  /// Nur das Konto liest und schreibt die Datei und betritt ihren Ordner:
  /// 0600 und 0700 auf Linux und Mac (unter Windows liegt alles im
  /// Benutzerprofil). Gelingt das nicht, bleiben die Rechte, wie sie sind, und
  /// das Protokoll nennt es ([rechteMelder]): Die Datei kann dann für andere
  /// Konten lesbar sein, und das soll die Lehrkraft nicht erst bemerken, wenn
  /// etwas geschieht. Die Antwort sind die Sätze dazu (leer: alles gesetzt).
  static List<String> dateiRechteSetzen(File ziel, {DateiRechte? rechte}) {
    if (Platform.isWindows) return const [];
    final r = rechte ?? const UnixDateiRechte();
    final meldungen = <String>[];
    final datei = dateiPrivat(ziel.path, rechte: r);
    if (datei != null) meldungen.add(datei);
    try {
      r.chmod(ziel.parent.path, 0x1c0);
    } catch (e) {
      meldungen.add(
        'Die Rechte des Ordners „${ziel.parent.path}“ ließen sich nicht auf „nur für dieses Konto“ setzen '
        '(${e.runtimeType}): Er kann für andere Konten dieses Rechners betretbar sein.',
      );
    }
    meldungen.forEach(_rechteMelden);
    return meldungen;
  }

  /// Wohin die Sätze aus [dateiRechteSetzen] kommen (das Protokoll). Die
  /// Einstellungen werden geladen, bevor es das Protokoll gibt: Was bis dahin
  /// gemeldet wurde, geht an den Melder, sobald er gesetzt ist.
  static set rechteMelder(void Function(String)? melder) {
    _rechteMelder = melder;
    if (melder == null) return;
    for (final m in _rechteVorher) {
      melder(m);
    }
    _rechteVorher.clear();
  }

  static void Function(String)? _rechteMelder;
  static final List<String> _rechteVorher = [];

  static void _rechteMelden(String m) {
    final melder = _rechteMelder;
    if (melder == null) {
      _rechteVorher.add(m);
    } else {
      melder(m);
    }
  }

  /// Liest den Inhalt der Datei. Ohne `profile` (Stand vor den Profilen) wird die
  /// Adresse `moodleAdresse` mit dem alten Port `port` zum ersten Profil; beim
  /// nächsten Speichern kommt `profile` dazu, `moodleAdresse` und `port`
  /// bleiben für ältere Versionen stehen.
  static Einstellungen aus(Map<String, dynamic> j, Einstellungen standard) {
    final liste = (j['profile'] as List?)?.map(Profil.ausJson).whereType<Profil>().toList();
    final altAdresse = j['moodleAdresse'] as String? ?? standard.moodleAdresse;
    final altPort = j['port'] as int?;
    final alteStufe = Bestaetigungen.ausText(j['bestaetigungen'] as String?);
    final profile = liste ??
        (altAdresse.isEmpty ? <Profil>[] : [Profil.migriert(altAdresse, port: altPort ?? standardPort)]);
    final gespeicherteProfile = j['profile'] as List?;
    for (var i = 0; i < profile.length; i++) {
      final gespeichertesProfil = gespeicherteProfile != null && i < gespeicherteProfile.length
          ? gespeicherteProfile[i]
          : null;
      if ((gespeichertesProfil is! Map || !gespeichertesProfil.containsKey('bestaetigungen')) &&
          alteStufe != Bestaetigungen.vorgabe) {
        profile[i] = profile[i].mitBestaetigungen(alteStufe);
      }
    }
    final ergebnis = Einstellungen(
      moodleAdresse: altAdresse,
      profile: profile,
      bestaetigungen: alteStufe,
      wahlSkills: (j['wahlSkills'] as List?)?.whereType<String>().toSet(),
      schoolSelection: SchoolSelection.parse(j['federalState'], j['schoolTypes']),
      werkzeugeAbgewaehlt: (j['werkzeugeAbgewaehlt'] as List?)?.whereType<String>().toSet() ?? const {},
      updatePruefen: j['updatePruefen'] as bool?,
      updateEtags: _zeichenfolgen(j['updateEtags']),
      updateKanal: UpdateKanal.aus(j['updateKanal']),
      updateSeiten: _zeichenfolgen(j['updateSeiten']),
      nightlyHinweisGesehen: j['nightlyHinweisGesehen'] == true,
      updateZuletzt: j['updateZuletzt'] as String?,
      updateErwartet: j['updateErwartet'] as String?,
      plugins: pluginEntscheidungenAus(j['plugins']),
      pluginUpdates: pluginUpdatesAus(j['pluginUpdates']),
      pluginHerkuenfte: pluginHerkuenfteAus(j['pluginHerkuenfte']),
      pluginSkillOrdner:
          (j['pluginSkillOrdner'] as List?)?.whereType<String>().where(werkzeugSkillGueltig).toSet() ?? const {},
      fremdeSkillOrdner: (j['fremdeSkillOrdner'] as List?)?.whereType<String>().toSet() ?? const {},
      skillFehlerGesehen: (j['skillFehlerGesehen'] as List?)?.whereType<String>().toSet() ?? const {},
      schnittstelleGesehen: (j['schnittstelleGesehen'] as List?)?.whereType<String>().toSet() ?? const {},
      printPreparationNoticesSeen: (j['printPreparationNoticesSeen'] as List?)?.whereType<String>().toSet() ?? const {},
      windowPlacement: WindowPlacement.fromJson(j['fensterlage']),
    );
    final eingeklappt = j['einstellungenMenueEingeklappt'];
    ergebnis.einstellungenMenueEingeklappt = eingeklappt is bool ? eingeklappt : null;
    final gruppe = j['marketplaceZielgruppe'];
    ergebnis.marketplaceZielgruppe = zielgruppen.contains(gruppe) ? gruppe as String : null;
    final marktTag = j['marketplaceZuletzt'];
    ergebnis.marketplaceZuletzt = marktTag is String ? marktTag : null;
    ergebnis.pluginHinweiseGesehen = (j['pluginHinweiseGesehen'] as List?)?.whereType<String>().toSet() ?? {};
    if (!schluesselErneuern(j)) {
      ergebnis._platzhalter['' ] = j['schluessel'] as String;
      for (final e in (j['profile'] as List? ?? const [])) {
        if (e is Map && e['kennung'] is String && e['schluessel'] is String) {
          ergebnis._platzhalter[e['kennung'] as String] = e['schluessel'] as String;
        }
      }
    }
    if (j.containsKey('updateKanal')) ergebnis._updateKanalWert = j['updateKanal'];
    ergebnis._unbekannt = _rest(j, _bekannt);
    ergebnis._unbekanntePlugins = _resteJeEintrag(j['plugins'], _pluginFelder);
    ergebnis._unbekannteUpdates = _resteJeEintrag(j['pluginUpdates'], _updateFelder);
    return ergebnis;
  }

  /// Der Inhalt der Datei, wie ihn [speichern] schreibt.
  Map<String, Object?> zuJson() {
    _platzhalterErgaenzen();
    final ids = {for (final p in profile) p.kennung};
    printPreparationNoticesSeen.removeWhere((e) => !ids.contains(e.split('|').first));
    return _json();
  }

  Map<String, Object?> _json() => {
        ..._unbekannt,
        'moodleAdresse': moodleAdresse,
        'profile': [
          for (final p in profile) {...p.toJson(), if (!p.istStandard) 'schluessel': _platzhalter[p.kennung]},
        ],
        'port': port,
        'schluessel': _platzhalter[''],
        'schluesselPlatzhalter': true,
        'bestaetigungen': bestaetigungen.text,
        if (wahlSkills != null) 'wahlSkills': (wahlSkills!.toList()..sort()),
        if (schoolSelection case final s?) ...{'federalState': s.federalState, 'schoolTypes': s.schoolTypes.toList()..sort()},
        if (werkzeugeAbgewaehlt.isNotEmpty) 'werkzeugeAbgewaehlt': (werkzeugeAbgewaehlt.toList()..sort()),
        if (updateEtags.isNotEmpty) 'updateEtags': updateEtags,
        if (updateSeiten.isNotEmpty) 'updateSeiten': updateSeiten,
        'updateKanal': _updateKanalWert,
        'nightlyHinweisGesehen': nightlyHinweisGesehen,
        if (updatePruefen != null) 'updatePruefen': updatePruefen,
        if (updateZuletzt != null) 'updateZuletzt': updateZuletzt,
        if (updateErwartet != null) 'updateErwartet': updateErwartet,
        if (plugins.isNotEmpty) 'plugins': {for (final e in plugins.entries) e.key: {...?_unbekanntePlugins[e.key], ...e.value.toJson()}},
        if (pluginUpdates.isNotEmpty)
          'pluginUpdates': {for (final e in pluginUpdates.entries) e.key: {...?_unbekannteUpdates[e.key], ...e.value.toJson()}},
        if (pluginHerkuenfte.isNotEmpty)
          'pluginHerkuenfte': {for (final e in pluginHerkuenfte.entries) e.key: e.value.schluessel},
        if (pluginSkillOrdner.isNotEmpty) 'pluginSkillOrdner': (pluginSkillOrdner.toList()..sort()),
        if (fremdeSkillOrdner.isNotEmpty) 'fremdeSkillOrdner': (fremdeSkillOrdner.toList()..sort()),
        if (skillFehlerGesehen.isNotEmpty) 'skillFehlerGesehen': (skillFehlerGesehen.toList()..sort()),
        if (schnittstelleGesehen.isNotEmpty) 'schnittstelleGesehen': (schnittstelleGesehen.toList()..sort()),
        if (printPreparationNoticesSeen.isNotEmpty) 'printPreparationNoticesSeen': (printPreparationNoticesSeen.toList()..sort()),
        if (windowPlacement != null) 'fensterlage': windowPlacement?.toJson(),
        if (einstellungenMenueEingeklappt != null) 'einstellungenMenueEingeklappt': einstellungenMenueEingeklappt,
        if (marketplaceZielgruppe != null) 'marketplaceZielgruppe': marketplaceZielgruppe,
        if (marketplaceZuletzt != null) 'marketplaceZuletzt': marketplaceZuletzt,
        if (pluginHinweiseGesehen.isNotEmpty) 'pluginHinweiseGesehen': (pluginHinweiseGesehen.toList()..sort()),
      };

  /// Speichert die ausdrückliche Kanalwahl samt Hinweis und neuer Suchfrist.
  /// Bei Schreibfehlern bleibt auch ein unbekannter bisheriger Rohwert erhalten.
  Future<void> updateKanalSpeichern(UpdateKanal kanal) async {
    final vorher = _updateKanalWert;
    final hinweisVorher = nightlyHinweisGesehen;
    final zuletzt = updateZuletzt;
    updateKanal = kanal;
    if (kanal == UpdateKanal.nightly) nightlyHinweisGesehen = true;
    // Der neue Kanal darf heute noch gefragt werden, auch nach einer Suche.
    updateZuletzt = null;
    try {
      await speichern();
    } catch (_) {
      _updateKanalWert = vorher;
      nightlyHinweisGesehen = hinweisVorher;
      updateZuletzt = zuletzt;
      rethrow;
    }
  }

  Future<void> speichern() => _speichern(_datei);

  /// Wie [speichern], in eine andere Datei (für die Tests und [laden]).
  Future<void> speichernNach(File ziel) => _speichern(ziel);

  /// The ending of the temporary file a save writes first ([_speichern]); a
  /// leftover from a crash is never read, and the next save overwrites it.
  static const _tempEndung = '.tmp';

  /// The save running last; the next one waits for it.
  Future<void> _lastSave = Future<void>.value();

  /// Writes one save after the other, never two at once. The content goes to
  /// a temporary file next to [ziel] first and replaces it by a rename, so a
  /// crash or power cut during the write leaves the old file whole instead of
  /// broken JSON (which [laden] would replace by the defaults, losing the
  /// profiles, plugin consents and approval level). The window place
  /// (windowPlacement) is saved after every move, alongside every other save.
  Future<void> _speichern(File ziel) {
    final save = _lastSave.catchError((Object _) {}).then((_) async {
      await ziel.parent.create(recursive: true);
      final temp = File('${ziel.path}$_tempEndung');
      try {
        await temp.writeAsString(const JsonEncoder.withIndent('  ').convert(zuJson()), flush: true);
        dateiRechteSetzen(temp);
        await temp.rename(ziel.path);
      } catch (_) {
        try {
          if (await temp.exists()) await temp.delete();
        } catch (_) {
          // The first error is the one to report; a leftover is replaced by the next save.
        }
        rethrow;
      }
    });
    _lastSave = save;
    return save;
  }
}
