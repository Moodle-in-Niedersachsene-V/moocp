// Was die Lehrkraft über ein Plugin entschieden hat, so, wie es in den
// Einstellungen steht (einstellungen.dart): je Plugin-Ordner Version und
// Prüfsumme des Stands, über den entschieden wurde, die Entscheidung selbst und
// die Instanzprofile, in denen das Plugin eingeschaltet ist (E35). Bei einer
// Zustimmung kommt die Werkzeugliste dazu, die das Plugin beim Start genannt hat.
//
// Die Entscheidung gilt für GENAU diesen Stand: Weicht Version oder Prüfsumme
// ab, ist sie nichts wert, und es wird neu gefragt. Das gilt für eine
// Ablehnung genauso wie für eine Zustimmung -- und für die Werkzeugliste, die
// an der Entscheidung hängt.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../mcp/werkzeugquelle.dart';
import '../moodle/script_template.dart';
import 'beschreibung.dart';

/// Ein einzelner Zusatzadress-Eintrag als Recht (ohne `grund`): Muster und Art.
class ZusatzadresseRecht {
  const ZusatzadresseRecht(this.muster, this.art);

  final String muster;

  /// `lesen` oder `schreiben`.
  final String art;

  @override
  bool operator ==(Object other) => other is ZusatzadresseRecht && other.muster == muster && other.art == art;

  @override
  int get hashCode => Object.hash(muster, art);

  Map<String, String> toJson() => {'muster': muster, 'art': art};

  static ZusatzadresseRecht? ausJson(Object? j) {
    if (j is! Map) return null;
    final muster = j['muster'];
    final art = j['art'];
    if (muster is! String || muster.isEmpty) return null;
    if (art != 'lesen' && art != 'schreiben') return null;
    return ZusatzadresseRecht(muster, art as String);
  }
}

/// Ergebnis des Vergleichs zwischen bisher zugestimmten und neuen Rechten
/// eines Plugins (E42, #439).
enum PluginRechteVergleich {
  /// Zusatzadressen (Muster + Art), `werkzeuge`, `fuerKi`-Aktionen und
  /// Update-Quellen sind gleich.
  unveraendert,

  /// Kein Recht ist hinzugekommen oder geändert, mindestens eines fiel weg.
  verringert,

  /// Mindestens ein Recht ist hinzugekommen oder geändert (neue Zustimmung nötig).
  erweitert,
}

/// Die Rechte eines Plugins, die bei der Zustimmung festgehalten werden, um bei
/// einem geprüften Update zu entscheiden, ob eine neue Zustimmung nötig ist
/// (E42, #439): Zusatzadressen (Muster + Art, ohne `grund`), `werkzeuge`,
/// Aktionen mit `fuerKi: true` (Kennungen), `updateQuellen` und ob es ein
/// Programm hat (E46).
class PluginRechte {
  const PluginRechte({
    required this.werkzeuge,
    required this.zusatzadressen,
    required this.fuerKiAktionen,
    required this.updateQuellen,
    this.programm = true,
    this.scriptTemplates = const {},
  });

  factory PluginRechte.ausBeschreibung(PluginBeschreibung b) => PluginRechte(
        werkzeuge: b.werkzeuge,
        zusatzadressen: Set.unmodifiable({
          for (final z in b.zusatzadressen) ZusatzadresseRecht(z.muster.text, z.art.name),
        }),
        fuerKiAktionen: Set.unmodifiable({
          for (final a in b.aktionen)
            if (a.fuerKi) a.kennung,
        }),
        updateQuellen: List.unmodifiable(b.updateQuellen),
        programm: b.programm != null,
        scriptTemplates: Set.unmodifiable({for (final t in b.scriptTemplates) templateKey(t)}),
      );

  /// The key of one version of a script template in [scriptTemplates].
  static String templateKey(ScriptTemplate t) => '${t.id}:${sha256.convert(utf8.encode(t.fingerprint))}';

  /// The script templates the teacher has seen (E51). A new or changed one
  /// counts as extended.
  final Set<String> scriptTemplates;

  final bool werkzeuge;
  final Set<ZusatzadresseRecht> zusatzadressen;
  final Set<String> fuerKiAktionen;

  /// In der Reihenfolge der Beschreibungsdatei. Jede Änderung zählt als
  /// erweitert: Sonst könnte ein Update die Quelle aller künftigen umbiegen.
  final List<String> updateQuellen;

  /// Ob moocp ein Programm des Plugins startet. Kommt eines hinzu, läuft
  /// erstmals Code: Das zählt als erweitert. Ein Eintrag ohne die Angabe
  /// stammt aus der Zeit, in der jedes Plugin eines hatte.
  final bool programm;

  /// Ob das Plugin mit diesen Rechten einen Weg zur KI hat (E42):
  /// `werkzeuge: true` oder mindestens eine Aktion mit `fuerKi: true` außer
  /// `fenster`.
  bool get hatWegZurKi => werkzeuge || fuerKiAktionen.any((k) => k != 'fenster');

  /// Vergleicht diese (bisher zugestimmten) Rechte mit [neu]. Ein Wechsel von
  /// [hatWegZurKi] zählt in beide Richtungen als erweitert: Auch ohne Weg zur
  /// KI darf ein Plugin mehr in Moodle (Lesen ohne Lauf, Adminbereich).
  PluginRechteVergleich vergleichenMit(PluginRechte neu) {
    final hatNeueAdresse = neu.zusatzadressen.any((z) => !zusatzadressen.contains(z));
    final hatNeueWerkzeuge = neu.werkzeuge && !werkzeuge;
    final hatNeueAktion = neu.fuerKiAktionen.any((k) => !fuerKiAktionen.contains(k));
    final andereQuellen = jsonEncode(neu.updateQuellen) != jsonEncode(updateQuellen);
    final andererWegZurKi = neu.hatWegZurKi != hatWegZurKi;
    final hatNeuesProgramm = neu.programm && !programm;
    final newTemplate = neu.scriptTemplates.any((t) => !scriptTemplates.contains(t));
    if (newTemplate || hatNeueAdresse || hatNeueWerkzeuge || hatNeueAktion || hatNeuesProgramm || andererWegZurKi || andereQuellen) {
      return PluginRechteVergleich.erweitert;
    }
    final gleich = neu.werkzeuge == werkzeuge &&
        neu.programm == programm &&
        neu.zusatzadressen.length == zusatzadressen.length &&
        neu.fuerKiAktionen.length == fuerKiAktionen.length &&
        neu.scriptTemplates.length == scriptTemplates.length;
    return gleich ? PluginRechteVergleich.unveraendert : PluginRechteVergleich.verringert;
  }

  Map<String, Object?> toJson() {
    final adressen = zusatzadressen.toList()
      ..sort((a, b) {
        final c = a.muster.compareTo(b.muster);
        return c != 0 ? c : a.art.compareTo(b.art);
      });
    final aktionen = fuerKiAktionen.toList()..sort();
    return {
      'werkzeuge': werkzeuge,
      'zusatzadressen': [for (final z in adressen) z.toJson()],
      'fuerKiAktionen': aktionen,
      'updateQuellen': updateQuellen,
      'programm': programm,
      if (scriptTemplates.isNotEmpty) 'scriptTemplates': scriptTemplates.toList()..sort(),
    };
  }

  static PluginRechte? ausJson(Object? j) {
    if (j is! Map) return null;
    final werkzeuge = j['werkzeuge'];
    final adressenRoh = j['zusatzadressen'];
    final aktionenRoh = j['fuerKiAktionen'];
    final quellen = j['updateQuellen'];
    final programm = j['programm'] ?? true;
    if (programm is! bool) return null;
    final templates = j['scriptTemplates'] ?? const [];
    if (templates is! List || templates.any((t) => t is! String)) return null;
    if (werkzeuge is! bool || adressenRoh is! List || aktionenRoh is! List) return null;
    if (quellen is! List || quellen.any((q) => q is! String)) return null;
    final adressen = <ZusatzadresseRecht>{};
    for (final eintrag in adressenRoh) {
      final z = ZusatzadresseRecht.ausJson(eintrag);
      if (z == null) return null;
      adressen.add(z);
    }
    final aktionen = <String>{};
    for (final a in aktionenRoh) {
      if (a is! String || a.isEmpty) return null;
      aktionen.add(a);
    }
    return PluginRechte(
      werkzeuge: werkzeuge,
      zusatzadressen: Set.unmodifiable(adressen),
      fuerKiAktionen: Set.unmodifiable(aktionen),
      updateQuellen: List.unmodifiable(quellen.cast<String>()),
      programm: programm,
      scriptTemplates: Set.unmodifiable(templates.cast<String>()),
    );
  }
}

/// Die Entscheidung über einen Stand eines Plugins.
class PluginEntscheidung {
  const PluginEntscheidung({
    required this.version,
    required this.pruefsumme,
    required this.zugestimmt,
    this.profile = const {},
    this.werkzeuge,
    this.verknuepfungen = const {},
    this.rechte,
  });

  final String version;

  /// SHA-256 über alle Dateien des Plugin-Ordners (pruefsumme.dart).
  final String pruefsumme;

  /// Zugestimmt oder abgelehnt.
  final bool zugestimmt;

  /// Die Kennungen (Profil.kennung) der Instanzprofile, in denen das Plugin
  /// eingeschaltet ist. Bei einer Ablehnung leer. Gespeichert wird die
  /// ausdrückliche Menge; ein Profil, das später angelegt wird, kommt bei
  /// jeder Zustimmung hinzu ([pluginEntscheidungenMitProfil]).
  final Set<String> profile;

  /// Die Werkzeuge, die das Plugin beim letzten Start dieses Stands nannte,
  /// damit `moocp.exe --werkzeugliste` sie ohne das Plugin ausgeben kann
  /// (werkzeugliste.dart). Null, solange es nicht gestartet war, und nach
  /// jeder neuen Entscheidung über einen anderen Stand; nur bei einer
  /// Zustimmung belegt.
  final List<WerkzeugBeschreibung>? werkzeuge;

  /// Die geprüften Verknüpfungen des zugestimmten Stands (`relativer Pfad ->
  /// normalisiertes Ziel`), damit ein geändertes Verknüpfungsziel auch nach
  /// einem Neustart der App als Problem gemeldet werden kann (E42, #437).
  final Map<String, String> verknuepfungen;

  /// Die zugestimmten Rechte dieses Stands (Zusatzadressen ohne `grund`,
  /// `werkzeuge`, `fuerKi`-Aktionen, `updateQuellen`; E42, #439). Eine Ablehnung
  /// behält die zuletzt zugestimmten, damit der Ablage-Hinweis bei einer
  /// späteren Zustimmung bleibt. Null ohne frühere Zustimmung oder bei alten
  /// Einträgen; fehlt sie, gilt bei einem Update jede Änderung als
  /// Rechteänderung und verlangt eine neue Zustimmung.
  final PluginRechte? rechte;

  /// Ob die Entscheidung für diesen Stand gilt.
  bool gilt(String version, String pruefsumme) => this.version == version && this.pruefsumme == pruefsumme;

  /// Ob sich die Verknüpfungen gegenüber dem gespeicherten Stand geändert haben.
  bool verknuepfungenGeaendert(Map<String, String> aktuell) {
    if (verknuepfungen.length != aktuell.length) return true;
    for (final MapEntry(:key, :value) in verknuepfungen.entries) {
      if (aktuell[key] != value) return true;
    }
    return false;
  }

  /// Ob [liste] dieselben Werkzeuge beschreibt wie die gemerkten.
  bool hatWerkzeuge(List<WerkzeugBeschreibung> liste) =>
      werkzeuge != null && jsonEncode(_werkzeugeZuJson(werkzeuge!)) == jsonEncode(_werkzeugeZuJson(liste));

  PluginEntscheidung mitProfilen(Set<String> neu) => PluginEntscheidung(
        version: version,
        pruefsumme: pruefsumme,
        zugestimmt: zugestimmt,
        profile: neu,
        werkzeuge: werkzeuge,
        verknuepfungen: verknuepfungen,
        rechte: rechte,
      );

  /// Mit der Werkzeugliste [neu]; null verwirft sie.
  PluginEntscheidung mitWerkzeugen(List<WerkzeugBeschreibung>? neu) => PluginEntscheidung(
        version: version,
        pruefsumme: pruefsumme,
        zugestimmt: zugestimmt,
        profile: profile,
        werkzeuge: neu,
        verknuepfungen: verknuepfungen,
        rechte: rechte,
      );

  Map<String, Object?> toJson() => {
        'version': version,
        'pruefsumme': pruefsumme,
        'zugestimmt': zugestimmt,
        'profile': profile.toList()..sort(),
        if (werkzeuge != null) 'werkzeuge': _werkzeugeZuJson(werkzeuge!),
        if (verknuepfungen.isNotEmpty) 'verknuepfungen': verknuepfungen,
        if (rechte != null) 'rechte': rechte!.toJson(),
      };

  /// Null, wenn die Angabe beschädigt ist. Ein beschädigter Eintrag zählt als
  /// „nicht entschieden“ und wird nie zur Zustimmung: Die Lehrkraft wird
  /// gefragt, statt dass etwas Unleserliches als Ja gelesen wird. Eine
  /// beschädigte Werkzeugliste dagegen fällt allein weg: Sie ist nur ein
  /// Zwischenspeicher, und der nächste Start des Plugins legt sie neu an.
  static PluginEntscheidung? ausJson(Object? j) {
    if (j is! Map) return null;
    final version = j['version'];
    final summe = j['pruefsumme'];
    final zugestimmt = j['zugestimmt'];
    if (version is! String || version.isEmpty) return null;
    if (summe is! String || summe.isEmpty) return null;
    if (zugestimmt is! bool) return null;
    final profile = j['profile'];
    if (profile != null && profile is! List) return null;
    return PluginEntscheidung(
      version: version,
      pruefsumme: summe,
      zugestimmt: zugestimmt,
      profile: profile is List ? profile.whereType<String>().toSet() : const {},
      werkzeuge: _werkzeugeAus(j['werkzeuge']),
      verknuepfungen: _verknuepfungenAus(j['verknuepfungen']),
      rechte: PluginRechte.ausJson(j['rechte']),
    );
  }
}

Map<String, String> _verknuepfungenAus(Object? j) {
  if (j is! Map) return const {};
  return Map<String, String>.unmodifiable({
    for (final MapEntry(:key, :value) in j.entries)
      if (key is String && value is String) key: value,
  });
}

List<Map<String, Object?>> _werkzeugeZuJson(List<WerkzeugBeschreibung> liste) => [
      for (final w in liste)
        {
          'name': w.name,
          'beschreibung': w.beschreibung,
          'eingabeSchema': w.eingabeSchema,
          if (w.titel != null) 'titel': w.titel,
          if (w.nurLesen) 'nurLesen': true,
          if (w.zerstoerend) 'zerstoerend': true,
        },
    ];

/// Liest die gemerkte Werkzeugliste; null, wenn sie fehlt oder auch nur ein
/// Werkzeug unbrauchbar ist. Ein Werkzeug braucht einen Namen, eine
/// Beschreibung und ein Eingabeschema, dessen Wurzel ein Objekt ist (so
/// verlangt es der MCP-Server, werkzeug_aufrufe.dart): Eine halbe Liste gäbe
/// der Brücke Werkzeuge, die der Server nicht kennt.
List<WerkzeugBeschreibung>? _werkzeugeAus(Object? j) {
  if (j is! List) return null;
  final ergebnis = <WerkzeugBeschreibung>[];
  for (final w in j) {
    if (w is! Map) return null;
    final name = w['name'];
    final beschreibung = w['beschreibung'];
    final schema = w['eingabeSchema'];
    final titel = w['titel'];
    if (name is! String || name.isEmpty) return null;
    if (beschreibung is! String) return null;
    if (schema is! Map || schema['type'] != 'object') return null;
    if (titel != null && titel is! String) return null;
    ergebnis.add(
      WerkzeugBeschreibung(
        name: name,
        beschreibung: beschreibung,
        eingabeSchema: schema.cast<String, dynamic>(),
        titel: titel as String?,
        nurLesen: w['nurLesen'] == true,
        zerstoerend: w['zerstoerend'] == true,
      ),
    );
  }
  return ergebnis;
}

/// Liest den Abschnitt `plugins` der Einstellungen; Beschädigtes fällt weg.
Map<String, PluginEntscheidung> pluginEntscheidungenAus(Object? j) {
  if (j is! Map) return {};
  final ergebnis = <String, PluginEntscheidung>{};
  for (final MapEntry(:key, :value) in j.entries) {
    final e = PluginEntscheidung.ausJson(value);
    if (key is String && e != null) ergebnis[key] = e;
  }
  return ergebnis;
}

/// Was moocp mit einem Update eines Plugins tut (E46).
enum PluginUpdateStufe {
  automatisch('automatisch'),
  benachrichtigen('benachrichtigen'),
  nichtSuchen('nicht suchen');

  const PluginUpdateStufe(this.text);

  final String text;
}

/// Die Update-Prüfung eines Plugins (plugin_update.dart), je Plugin-Ordner in
/// den Einstellungen unter `pluginUpdates`. Anders als [PluginEntscheidung]
/// hängt sie nicht an einem Stand: Wer die Prüfung für ein Plugin abschaltet,
/// will das auch nach dessen nächstem Update noch, und der Tag der letzten
/// Prüfung gilt für das Plugin, nicht für eine Version.
class PluginUpdateStand {
  const PluginUpdateStand({this.stufe = PluginUpdateStufe.benachrichtigen, this.zuletzt});

  /// „nicht suchen“ steht als `aus` in der Datei, wie der frühere Haken: So
  /// liest es auch eine ältere Version (E39).
  final PluginUpdateStufe stufe;

  /// Tag der letzten Prüfung (`2026-10-03`), wie `updateZuletzt` für moocp:
  /// gesetzt auch nach einem Fehlversuch.
  final String? zuletzt;

  PluginUpdateStand mit({PluginUpdateStufe? stufe, String? zuletzt}) =>
      PluginUpdateStand(stufe: stufe ?? this.stufe, zuletzt: zuletzt ?? this.zuletzt);

  Map<String, Object?> toJson() => {
        if (stufe == PluginUpdateStufe.nichtSuchen) 'aus': true,
        if (stufe == PluginUpdateStufe.automatisch) 'automatisch': true,
        if (zuletzt != null) 'zuletzt': zuletzt,
      };

  /// Beschädigtes fällt auf die Vorgabe zurück: benachrichtigen, noch nie
  /// geprüft. Mehr als eine Anfrage an GitHub am Tag, die die Lehrkraft erlaubt
  /// hat, kann daraus nicht werden, und installiert wird nichts ungefragt.
  static PluginUpdateStand ausJson(Object? j) {
    if (j is! Map) return const PluginUpdateStand();
    final zuletzt = j['zuletzt'];
    return PluginUpdateStand(
      stufe: j['aus'] == true
          ? PluginUpdateStufe.nichtSuchen
          : j['automatisch'] == true
              ? PluginUpdateStufe.automatisch
              : PluginUpdateStufe.benachrichtigen,
      zuletzt: zuletzt is String ? zuletzt : null,
    );
  }
}

/// Liest den Abschnitt `pluginUpdates` der Einstellungen.
Map<String, PluginUpdateStand> pluginUpdatesAus(Object? j) {
  if (j is! Map) return {};
  return {
    for (final MapEntry(:key, :value) in j.entries)
      if (key is String) key: PluginUpdateStand.ausJson(value),
  };
}

/// Über welchen Weg ein Plugin installiert wurde (E42, #438).
///
/// Steht in der Zustimmung und in der Liste „Plugins“; „geprüft“ steht dort
/// nie. Ohne gespeicherten Eintrag (z. B. Installation durch einen eigenen
/// Installer oder manuelles Ablegen) gilt [eigenerInstaller].
enum PluginInstallationsherkunft {
  /// Aus dem Marketplace installiert (E46). Der gespeicherte Wert heißt aus
  /// früheren Versionen „katalog“.
  katalog('katalog', 'Marketplace'),

  /// Über „Plugin aus Datei installieren“ installiert (#438).
  datei('datei', 'Datei'),

  /// Über einen eigenen Installer oder direkt im Plugin-Ordner abgelegt.
  eigenerInstaller('eigener_installer', 'Eigener Installer');

  const PluginInstallationsherkunft(this.schluessel, this.anzeige);

  final String schluessel;
  final String anzeige;

  static PluginInstallationsherkunft? ausJson(Object? j) {
    if (j is! String) return null;
    for (final w in values) {
      if (w.schluessel == j) return w;
    }
    return null;
  }
}

/// Liest den Abschnitt `pluginHerkuenfte` der Einstellungen; Unbekanntes fällt
/// weg (und gilt dann als [PluginInstallationsherkunft.eigenerInstaller]).
Map<String, PluginInstallationsherkunft> pluginHerkuenfteAus(Object? j) {
  if (j is! Map) return {};
  final ergebnis = <String, PluginInstallationsherkunft>{};
  for (final MapEntry(:key, :value) in j.entries) {
    final h = PluginInstallationsherkunft.ausJson(value);
    if (key is String && h != null) ergebnis[key] = h;
  }
  return ergebnis;
}

/// Die Entscheidungen mit dem neu angelegten Profil [kennung]: Jedes Plugin,
/// dem zugestimmt ist, ist dort eingeschaltet, wie bei der Zustimmung in jedem
/// Profil vorgewählt (E35); abschalten lässt es sich im Dialog „Plugins“. Ein
/// abgelehntes bleibt aus. [alt] bleibt unverändert, damit der Aufrufer
/// zurückrollen kann, wenn das Speichern scheitert.
Map<String, PluginEntscheidung> pluginEntscheidungenMitProfil(Map<String, PluginEntscheidung> alt, String kennung) => {
      for (final MapEntry(:key, :value) in alt.entries)
        key: value.zugestimmt ? value.mitProfilen({...value.profile, kennung}) : value,
    };

/// Die Entscheidungen ohne das gelöschte Profil [kennung]: Die Zustimmung
/// bleibt, das Plugin ist dort nur nicht mehr eingeschaltet. [alt] bleibt
/// unverändert, damit der Aufrufer zurückrollen kann, wenn das Speichern
/// scheitert.
Map<String, PluginEntscheidung> pluginEntscheidungenOhneProfil(Map<String, PluginEntscheidung> alt, String kennung) => {
      for (final MapEntry(:key, :value) in alt.entries)
        key: value.profile.contains(kennung) ? value.mitProfilen({...value.profile}..remove(kennung)) : value,
    };
