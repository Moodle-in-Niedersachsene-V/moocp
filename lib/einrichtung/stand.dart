import 'dart:async';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../log.dart';
import 'umgebung.dart';
import 'werkzeug.dart';
import 'werkzeugwahl.dart';
import 'skills.dart';
import 'school_selection.dart';

/// Was nach dem Entfernen noch da ist.
class Entfernt {
  Entfernt({required this.eintragBleibt, required this.dateienBleiben});

  /// Werkzeuge, in denen der Eintrag „moodle" noch steht.
  final List<String> eintragBleibt;

  /// Dateien der Skills, die noch da sind, mit Werkzeug davor.
  final List<String> dateienBleiben;

  /// Der Exit-Code für die Deinstallation: 0 alles entfernt, Bit 1 ein
  /// Eintrag „moodle" steht noch, Bit 2 Dateien der Skills sind noch da.
  /// Leere Skill-Ordner zählen nicht: Ohne SKILL.md lädt kein Werkzeug etwas.
  int get code => (eintragBleibt.isEmpty ? 0 : 1) | (dateienBleiben.isEmpty ? 0 : 2);
}

/// Entfernt, was die App in den KI-Werkzeugen eingerichtet hat: die
/// Einträge [mcpNamen] (je Instanzprofil einer, E31) und die Skills
/// der App [skills] in jedem Werkzeug, dazu die gemerkten Ordner der Plugins
/// [pluginOrdner] ([pluginSkillsGemerkt]) nur in ihrem Werkzeug. Danach wird
/// nachgesehen, statt dem Ergebnis zu glauben. Ein Name, der kein Skill-Name
/// sein kann ([skillNameGueltig]), bildet keinen Pfad und wird übergangen,
/// ebenso ein fremder Ordner aus [auslassen] ([fremderOrdner]). Dazu geht der
/// umbenannte Skill `lernsituation`, wenn er von moocp stammt
/// ([isLegacyAppSkill]).
Future<Entfernt> einrichtungEntfernen({
  required EinrichtungsUmgebung umgebung,
  required List<String> skills,
  Set<String> pluginOrdner = const {},
  List<String> mcpNamen = const [mcpName],
  List<KiWerkzeug>? werkzeuge,
  Set<String> auslassen = const {},
}) async {
  final geblieben = <String>[];
  final eintraege = <String>[];
  for (final w in werkzeuge ?? alleWerkzeuge(umgebung)) {
    for (final eintrag in mcpNamen) {
      await w.austragen(name: eintrag);
      if (await _eintragDa(w, eintrag)) {
        eintraege.add(mcpNamen.length > 1 ? '${w.id} ($eintrag)' : w.id);
      }
    }
    final hier = {
      ...skills,
      if (isLegacyAppSkill(legacySkillDir(w))) legacySkillName,
      for (final e in pluginOrdner)
        if (werkzeugSkillGueltig(e) && e.split('/')[0] == w.id) e.split('/')[1],
    };
    for (final name in hier.where(skillNameGueltig)) {
      if (auslassen.contains(fremderOrdner(w.id, name))) continue;
      geblieben.addAll(skillEntfernen(Directory(p.join(w.skillOrdner.path, name))).map((f) => '${w.id}: $name/$f'));
    }
  }
  return Entfernt(eintragBleibt: eintraege, dateienBleiben: geblieben);
}

/// Entfernt den Eintrag eines gelöschten Profils in jedem Werkzeug und liest
/// danach nach. Was stehen bleibt, kommt als Zeile „Werkzeug (Name)" zurück,
/// damit die Lehrkraft es von Hand entfernen kann.
Future<List<String>> profilEintragEntfernen({
  required EinrichtungsUmgebung umgebung,
  required String name,
  List<KiWerkzeug>? werkzeuge,
}) async {
  final geblieben = <String>[];
  for (final w in werkzeuge ?? alleWerkzeuge(umgebung)) {
    if (!await _eintragDa(w, name)) continue;
    await w.austragen(name: name);
    if (await _eintragDa(w, name)) geblieben.add('${w.name} ($name)');
  }
  return geblieben;
}

/// Ob der Eintrag [name] (noch) steht, gleich mit welcher Adresse. Einen
/// halb geschriebenen Stand liest es kurz danach noch einmal; bleibt er
/// unlesbar, zählt der Eintrag als vorhanden.
Future<bool> _eintragDa(KiWerkzeug w, [String name = mcpName]) async {
  for (var i = 0; i < 3; i++) {
    final v = w.verbindung(name: name);
    if (v != Verbindung.unlesbar) return v != Verbindung.fehlt;
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  return true;
}

// Alles zusammen

/// Ein Instanzprofil, wie die Einrichtung es braucht: der Anzeigename für den
/// Dialog und der technische Name, unter dem sein Eintrag in jedem KI-Werkzeug
/// steht und den die Brücke als Profil bekommt (E31).
class Einrichtungsprofil {
  const Einrichtungsprofil(this.name, this.mcpName);
  final String name;
  final String mcpName;

  /// „Moodle Test (moodle-test)“.
  String get anzeige => '$name ($mcpName)';
}

/// Der Stand des MCP-Eintrags eines Profils in einem Werkzeug.
class Profilverbindung {
  Profilverbindung(this.profil, this.verbindung, {this.kanalUmstellen = false});
  final Einrichtungsprofil profil;
  final Verbindung verbindung;

  /// Ob ein veralteter Eintrag noch auf dem alten, ungeschützten Kanal liegt.
  final bool kanalUmstellen;
}

/// Der Stand eines Werkzeugs: was dort fehlt und was „Installieren" dort tun
/// würde.
class Werkzeugstand {
  Werkzeugstand({
    required this.werkzeug,
    required this.gewaehlt,
    required this.verbindungen,
    required this.skills,
    required this.stand,
    required this.entfernen,
  });

  final KiWerkzeug werkzeug;

  /// Ob die Lehrkraft dieses Werkzeug eingerichtet haben will.
  final bool gewaehlt;

  /// Der MCP-Eintrag je Instanzprofil, in der Reihenfolge der Profile.
  final List<Profilverbindung> verbindungen;

  /// Die Skills, die hier installiert sein sollen.
  final List<SkillPaket> skills;

  /// Stand je Skill, auch der nicht gewollten.
  final Map<String, SkillStand> stand;

  /// Skills, die hier weg sollen: die zur Auswahl von Bundesland und Schulform
  /// nicht passenden, bei einem abgewählten Werkzeug alle, und in jedem
  /// Werkzeug die verwaisten Skills von Plugins (`verwaist` in
  /// [einrichtungPruefen]) und der umbenannte `lernsituation`.
  final Set<String> entfernen;

  /// Ob die Einträge aller Profile stimmen.
  bool get verbunden => verbindungen.every((v) => v.verbindung == Verbindung.aktuell);

  /// Ob in diesem Werkzeug ein Eintrag irgendeines Profils steht.
  bool get eingetragen => verbindungen.any((v) => v.verbindung != Verbindung.fehlt);

  bool get _skillsStehen => skills.every((s) => stand[s.name]!.aktuell) && entfernen.isEmpty;

  /// Ob hier mit der App gearbeitet werden kann: die Skills der App aktuell
  /// und mindestens ein Profil verbunden. Skills von Plugins (noch nicht
  /// installiert oder zu entfernen) sperren nicht, sie bleiben zu erledigen
  /// ([fertig]). Das ist die Bedingung dafür, dass die App
  /// überhaupt läuft (ein Werkzeug reicht) -- ein Profil, dessen Eintrag
  /// scheitert, sperrt die übrigen nicht aus.
  bool get nutzbar => gewaehlt && verbindungen.any((v) => v.verbindung == Verbindung.aktuell) &&
      skills.every((s) => s.herkunft == SkillHerkunft.plugin || stand[s.name]!.aktuell);

  /// Ob hier alles steht, was es braucht, für jedes Profil.
  bool get fertig => gewaehlt && verbunden && _skillsStehen;

  /// Ob die App einen Eintrag in diesem Werkzeug selbst entfernen kann
  /// (Claude Code nur mit claude.exe).
  bool get austragbar => werkzeug.bedienbar;

  /// Ob „Installieren" hier etwas zu tun hat. Bei einem abgewählten Werkzeug
  /// zählt ein Eintrag nur, wenn die App ihn auch entfernen kann; sonst stünde
  /// der Dialog bei jedem Start da, und niemand könnte ihn mit einem Klick
  /// erledigen. Der Dialog sagt trotzdem, was von Hand zu tun ist.
  bool get brauchtEtwas => gewaehlt
      ? !fertig
      : (eingetragen && austragbar) || entfernen.isNotEmpty;

  /// Ob „Installieren" hier etwas bewirken kann: die Verbindung, wenn die
  /// App sie selbst einträgt, die Skills immer.
  bool get machbar =>
      (gewaehlt ? !verbunden && werkzeug.bedienbar : eingetragen && austragbar) ||
      skills.any((s) => !stand[s.name]!.aktuell) ||
      entfernen.isNotEmpty;
}

class Einrichtungsstand {
  Einrichtungsstand({
    required this.werkzeuge,
    required this.skills,
    this.profile = const [],
    this.selection,
    this.skillFehler = const [],
    this.skillFehlerNeu = false,
    this.fremdeOrdner = const {},
    this.konfliktStand = const {},
  });

  /// Die fremden Ordner mit dem Namen eines Plugin-Skills ([einrichtungPruefen],
  /// [fremderOrdner]): Die App merkt sie sich (Einstellungen.fremdeSkillOrdner)
  /// und gibt sie der nächsten Prüfung mit.
  final Set<String> fremdeOrdner;

  /// Je fremdem Ordner ein Stand für Einstellungen.skillFehlerGesehen; ein
  /// gesehener öffnet den Dialog nicht noch einmal.
  final Set<String> konfliktStand;

  /// Je gefundenes KI-Werkzeug ein Stand; leer, wenn keines gefunden wurde.
  final List<Werkzeugstand> werkzeuge;

  /// Alle Skills, die die Einrichtung kennt ([skillPaketeFinden]).
  final List<SkillPaket> skills;

  /// Die Instanzprofile, für die geprüft wurde.
  final List<Einrichtungsprofil> profile;

  /// Federal state and school types the check was made for (E53).
  final SchoolSelection? selection;

  /// Skill-Pakete von Plugins, die nicht installiert werden, weil sie sich
  /// nicht lesen lassen oder eine Regel brechen, und Plugin-Skills, die in
  /// einem Werkzeug wegen eines fremden Ordners gleichen Namens fehlen: je
  /// eines ein Satz mit Plugin und Grund, ohne Inhalte (E11). Sie halten
  /// nichts auf; der Dialog nennt sie nur.
  final List<String> skillFehler;

  /// Ob unter [skillFehler] etwas ist, das die Lehrkraft noch nicht gesehen
  /// hat (Einstellungen.skillFehlerGesehen): Dann erscheint der Dialog beim
  /// Start auch, wenn sonst alles eingerichtet ist.
  final bool skillFehlerNeu;

  /// Was installiert sein soll ([_gewollt]).
  List<SkillPaket> get gewollt => _gewollt(skills, selection);

  /// Ob mindestens ein Werkzeug nutzbar ist ([Werkzeugstand.nutzbar]). Nur dann läuft die
  /// App (einrichtung_dialog.dart): Für Claude, Codex und LM Studio
  /// zusammen gilt, was E13 für Claude Code allein sagte -- einen Zustand
  /// „die App läuft, aber kein KI-Werkzeug kann mit ihr arbeiten" gibt es
  /// nicht.
  bool get bereit => werkzeuge.any((w) => w.nutzbar);

  /// Ob an Verbindung oder Skills noch etwas zu tun ist.
  bool get brauchtEinrichtung => !bereit || werkzeuge.any((w) => w.brauchtEtwas);

  /// Ob der Dialog erscheinen muss: weil etwas zu tun ist oder weil ein
  /// unbrauchbares Skill-Paket eines Plugins noch nicht gesehen ist
  /// ([skillFehlerNeu]).
  bool get brauchtEtwas => brauchtEinrichtung || skillFehlerNeu;

  /// Ob „Installieren" etwas bewirken kann.
  bool get einrichtbar => werkzeuge.any((w) => w.brauchtEtwas && w.machbar);

  /// Ob in irgendeinem KI-Werkzeug schon etwas von der App steht: ein Eintrag
  /// (auch ein veralteter) oder der Ordner eines Skills. Dann heißt der Knopf
  /// im Dialog „Aktualisieren" statt „Installieren" -- er bringt auf Stand
  /// oder entfernt, statt zum ersten Mal einzurichten.
  bool get schonEingerichtet => werkzeuge.any(
        (w) => w.eingetragen || w.stand.values.any((s) => !s.ordnerFehlt),
      );
}

/// Was installiert sein soll: jeder allgemeine Skill und jeder Skill der App,
/// bei dem zu [selection] passt, was er an Bundesland und Schulform nennt
/// ([appSkillRegions]).
/// Skills von Plugins sind schon danach ausgewählt (plugin/skills.dart).
List<SkillPaket> _gewollt(List<SkillPaket> skills, SchoolSelection? selection) => [
      for (final s in skills)
        if (s.herkunft == SkillHerkunft.plugin || (appSkillRegions[s.name]?.matches(selection) ?? true)) s,
    ];

/// Prüft jedes gefundene KI-Werkzeug: den Eintrag jedes Profils in [profile]
/// und die Skills, die für alle Profile gemeinsam sind (E32). [skills] sind alle Skills, die es gibt
/// ([skillPaketeFinden] und die der Plugins); [selection] sind Bundesland und
/// Schulform der Lehrkraft (E53, [_gewollt]).
///
/// [verwaist] sind Skills, die die App für ein Plugin installiert hat, das
/// abgelehnt oder nicht mehr da ist (plugin/skills.dart, verwaisteSkills): Sie
/// werden in jedem Werkzeug, in dem sie stehen, zum Entfernen angeboten, auch
/// in einem abgewählten. [skillFehler] reicht der Dialog nur weiter;
/// [skillFehlerNeu] sagt, ob darunter Ungesehenes ist.
///
/// Fremde Ordner ([fremdeOrdner]): Im Skill-Ordner eines KI-Werkzeugs kann
/// schon ein Ordner mit dem Namen eines Plugin-Skills liegen, den nicht moocp
/// angelegt hat. Ihn überschreibt die Einrichtung nicht und räumt ihn nicht
/// auf; der Dialog nennt ihn, ohne die Einrichtung aufzuhalten, wie ein
/// unbrauchbares Paket. Fremd ist ein Ordner, wenn er vom Paket abweicht und
/// moocp ihn nicht in genau diesem Werkzeug installiert hat ([pluginSkills],
/// je Werkzeug, [werkzeugSkill], [pluginSkillsGemerkt]), oder wenn er in diesem Werkzeug
/// schon einmal fremd war ([fremd], die Liste aus der letzten Prüfung). Ein
/// verwaister Skill kommt nur dort zum Entfernen, wo moocp ihn installiert
/// hat. Eine Verknüpfung an seiner Stelle ist immer fremd; die App folgt ihr
/// nicht. Fremd ist er nicht mehr, wenn er fehlt
/// oder genau dem Paket entspricht. Für die Skills der App ändert sich nichts.
/// [gesehen] sind die Stände, die die Lehrkraft gesehen hat
/// (Einstellungen.skillFehlerGesehen); ein neuer fremder Ordner öffnet den
/// Dialog wie ein neues unbrauchbares Paket.
Future<Einrichtungsstand> einrichtungPruefen({
  required EinrichtungsUmgebung umgebung,
  List<Einrichtungsprofil> profile = const [Einrichtungsprofil('Moodle', mcpName)],
  required List<SkillPaket> skills,
  required SchoolSelection? selection,
  Set<String> abgewaehlt = const {},
  Set<String> verwaist = const {},
  Set<String> pluginSkills = const {},
  Set<String> fremd = const {},
  Set<String> gesehen = const {},
  List<String> skillFehler = const [],
  bool skillFehlerNeu = false,
  List<KiWerkzeug>? gefunden,
}) async {
  final gewollt = _gewollt(skills, selection);
  // Was als Paket da ist, entscheidet die Wahl, nicht die Liste der
  // Verwaisten; ein Name, der kein Skill-Name ist, bildet keinen Pfad.
  final weg = [
    for (final n in verwaist)
      if (skillNameGueltig(n) && !skills.any((s) => s.name == n)) n,
  ];
  final liste = gefunden ?? gefundeneWerkzeuge(umgebung);
  // Gewählt ist jedes gefundene Werkzeug, das die Lehrkraft nicht abgewählt
  // hat. Wer ein KI-Werkzeug auf dem Rechner hat, soll damit auch in Moodle
  // arbeiten können, ohne es erst zu erlauben -- auch eines, das erst nach
  // der App dazukam. Abwählen kann es jeder im Dialog, und die Wahl bleibt.
  final gewaehlteWerkzeuge = {for (final w in liste) if (!abgewaehlt.contains(w.id)) w.id};
  final fremdeOrdner = <String>{};
  final konflikte = <String>[];
  final werkzeuge = <Werkzeugstand>[];
  // Ob moocp den Ordner [n] in [w] für ein Plugin installiert hat (je
  // Werkzeug gemerkt).
  bool eigen(String w, String n) => pluginSkills.contains(werkzeugSkill(w, n));
  for (final w in liste) {
    final stand = {for (final s in skills) s.name: skillVergleichen(s, Directory(p.join(w.skillOrdner.path, s.name)))};
    bool istFremd(SkillPaket s) {
      if (s.herkunft != SkillHerkunft.plugin) return false;
      final pfad = p.join(w.skillOrdner.path, s.name);
      final typ = FileSystemEntity.typeSync(pfad, followLinks: false);
      if (typ == FileSystemEntityType.notFound) return false;
      if (typ != FileSystemEntityType.directory) return true;
      if (stand[s.name]!.aktuell) return false;
      return !eigen(w.id, s.name) || fremd.contains(fremderOrdner(w.id, s.name));
    }

    final fremdHier = {for (final s in skills) if (istFremd(s)) s.name};
    for (final s in skills.where((s) => fremdHier.contains(s.name))) {
      fremdeOrdner.add(fremderOrdner(w.id, s.name));
      konflikte.add(
        '${w.name}: Den Ordner ${s.name} im Skill-Ordner gibt es schon, und er stammt nicht von moocp. Der Skill '
        '${s.name} des Plugins „${s.plugin ?? s.name}“ wird dort nicht installiert; der Ordner bleibt, wie er ist.',
      );
    }
    werkzeuge.add(
      Werkzeugstand(
        werkzeug: w,
        gewaehlt: gewaehlteWerkzeuge.contains(w.id),
        verbindungen: [
          for (final pr in profile)
            Profilverbindung(pr, w.verbindung(name: pr.mcpName), kanalUmstellen: w.kanalVeraltet(name: pr.mcpName)),
        ],
        skills: gewaehlteWerkzeuge.contains(w.id) ? [for (final s in gewollt) if (!fremdHier.contains(s.name)) s] : const [],
        stand: stand,
        entfernen: {
          for (final s in skills)
            if (!fremdHier.contains(s.name) &&
                skillInstalliert(w, s.name) &&
                (!gewaehlteWerkzeuge.contains(w.id) || !gewollt.contains(s)))
              s.name,
          if (!skills.any((s) => s.name == legacySkillName) && isLegacyAppSkill(legacySkillDir(w))) legacySkillName,
          // Verwaiste Plugin-Skills nur aus einem echten Ordner, den moocp in
          // diesem Werkzeug installiert hat und der nicht als fremd bekannt
          // ist.
          for (final n in weg)
            if (skillInstalliert(w, n) &&
                eigen(w.id, n) &&
                echterOrdner(p.join(w.skillOrdner.path, n)) &&
                !fremd.contains(fremderOrdner(w.id, n)))
              n,
        },
      ),
    );
  }
  final konfliktStand = {for (final k in fremdeOrdner) 'fremd:$k'};
  return Einrichtungsstand(
    werkzeuge: werkzeuge,
    skills: skills,
    profile: profile,
    selection: selection,
    skillFehler: [...skillFehler, ...konflikte],
    skillFehlerNeu: (skillFehlerNeu && skillFehler.isNotEmpty) || !gesehen.containsAll(konfliktStand),
    fremdeOrdner: fremdeOrdner,
    konfliktStand: konfliktStand,
  );
}

/// Eine Protokollmeldung aus [einrichtungAnwenden]: Information oder Fehler,
/// ohne Inhalte oder Programmausgaben (E11).
class EinrichtungsMeldung {
  const EinrichtungsMeldung({required this.istFehler, required this.text});

  final bool istFehler;
  final String text;
}

/// Vorher/Nachher-Vergleich einer einzelnen Profilverbindung nach
/// [einrichtungAnwenden].
class VerbindungsDiff {
  const VerbindungsDiff({
    required this.profil,
    required this.vorher,
    required this.nachher,
    required this.soll,
    required this.text,
    this.fehler,
  });

  final Einrichtungsprofil profil;
  final Verbindung vorher;
  final Verbindung nachher;
  final Verbindung soll;
  final String text;
  final String? fehler;

  /// Erfolg richtet sich nach E13 ausschließlich nach dem erneut geprüften
  /// Stand [nachher], nie nach Exit-Codes oder Rückgabewerten.
  bool get erfolgreich => nachher == soll;
}

/// Vorher/Nachher-Vergleich der Skills eines Werkzeugs nach
/// [einrichtungAnwenden].
class SkillDiff {
  const SkillDiff({
    required this.installiert,
    required this.aktualisiert,
    required this.entfernt,
    required this.offen,
    required this.nichtEntfernbar,
    required this.text,
    this.fehler,
  });

  final List<String> installiert;
  final List<String> aktualisiert;
  final List<String> entfernt;
  final List<String> offen;
  final List<String> nichtEntfernbar;
  final String text;
  final String? fehler;

  bool get erfolgreich => offen.isEmpty;
}

/// Vorher/Nachher-Diff für ein einzelnes KI-Werkzeug.
class WerkzeugDiff {
  const WerkzeugDiff({
    required this.werkzeugId,
    required this.werkzeugName,
    required this.verbindungen,
    this.skills,
  });

  final String werkzeugId;
  final String werkzeugName;
  final List<VerbindungsDiff> verbindungen;
  final SkillDiff? skills;

  bool get erfolgreich =>
      verbindungen.every((v) => v.erfolgreich) && (skills?.erfolgreich ?? true);
}

/// Strukturiertes Ergebnis von [einrichtungAnwenden]: enthält den Stand vor
/// und nach dem Anwenden, den strukturierten Vorher/Nachher-Diff je Werkzeug
/// und die Meldungen für das Protokoll.
class EinrichtungsErgebnis {
  const EinrichtungsErgebnis({
    required this.vorher,
    required this.nachher,
    required this.werkzeuge,
    required this.meldungen,
    this.nachpruefungFehler,
    this.nachpruefungStack,
  });

  final Einrichtungsstand vorher;

  /// Stand aus der verbindlichen E13-Nachprüfung; null, wenn die Nachprüfung
  /// selbst fehlgeschlagen ist.
  final Einrichtungsstand? nachher;

  /// Diff je Werkzeug, das beim Anwenden angefasst wurde und nachher noch
  /// vorhanden war.
  final List<WerkzeugDiff> werkzeuge;

  /// Strukturierte Meldungen für das Protokoll.
  final List<EinrichtungsMeldung> meldungen;

  /// Ausnahme, falls die E13-Nachprüfung selbst fehlgeschlagen ist; sonst null.
  final Object? nachpruefungFehler;
  final StackTrace? nachpruefungStack;

  bool get nachpruefungErfolgreich => nachher != null;

  bool get alleErfolgreich =>
      nachher != null && werkzeuge.every((w) => w.erfolgreich);

  /// Ob das Anwenden mindestens ein sichtbares Ergebnis erzeugt hat.
  bool get hatErgebnisse =>
      werkzeuge.any((w) => w.verbindungen.isNotEmpty || w.skills != null);

  /// Liefert den Diff für das Werkzeug [werkzeugId], oder null.
  WerkzeugDiff? werkzeug(String werkzeugId) {
    for (final w in werkzeuge) {
      if (w.werkzeugId == werkzeugId) return w;
    }
    return null;
  }

  /// Liefert den Verbindungs-Diff für [werkzeugId] und [mcpName], oder null.
  VerbindungsDiff? verbindung(String werkzeugId, String mcpName) {
    final w = werkzeug(werkzeugId);
    if (w == null) return null;
    for (final v in w.verbindungen) {
      if (v.profil.mcpName == mcpName) return v;
    }
    return null;
  }
}

/// Wendet den geprüften [vorher]-Stand auf die KI-Werkzeuge an (Verbindungen
/// eintragen/austragen, Skills installieren/aktualisieren/entfernen) und
/// prüft den Erfolg anschließend verbindlich über [nachpruefen] nach (E13):
/// Maßgeblich ist ausschließlich der erneut geprüfte Stand, nie ein Exit-Code
/// oder Rückgabewert. Liefert einen strukturierten Vorher/Nachher-Diff.
Future<EinrichtungsErgebnis> einrichtungAnwenden({
  required Einrichtungsstand vorher,
  required Future<Einrichtungsstand> Function() nachpruefen,
}) async {
  final verbindungsFehler = <(String, String), String>{};
  final skillFehler = <String, String>{};
  final geblieben = <String, List<String>>{};
  final meldungen = <EinrichtungsMeldung>[];

  for (final ws in vorher.werkzeuge) {
    if (!ws.brauchtEtwas) continue;
    final w = ws.werkzeug;
    final soll = ws.gewaehlt;
    // Die Verbindung je Profil: eintragen, wenn gewählt, sonst austragen --
    // beides nur, wenn das Werkzeug es zulässt (Claude Code ohne claude.exe
    // nicht). Was bei einem Profil scheitert, hält die anderen nicht auf.
    for (final v in ws.verbindungen) {
      final noetig = soll
          ? w.bedienbar && v.verbindung != Verbindung.aktuell
          : ws.austragbar && v.verbindung != Verbindung.fehlt;
      if (!noetig) continue;
      final schluessel = (w.id, v.profil.mcpName);
      try {
        final f = soll
            ? await w.eintragen(name: v.profil.mcpName)
            : await w.austragen(name: v.profil.mcpName);
        if (f != null) verbindungsFehler[schluessel] = f;
      } catch (x, st) {
        verbindungsFehler[schluessel] = 'Fehler (${x.runtimeType})';
        meldungen.add(EinrichtungsMeldung(
          istFehler: true,
          text: '${w.name}, Verbindung ${v.profil.mcpName}: ${fehlerBeschreibung(x, st)}',
        ));
      }
    }
    final rest = <String>[];
    for (final paket in ws.skills) {
      if (ws.stand[paket.name]!.aktuell) continue;
      try {
        rest.addAll(skillInstallieren(paket, Directory(p.join(w.skillOrdner.path, paket.name))));
      } catch (x, st) {
        skillFehler[w.id] = 'Skill ${paket.name}: Fehler (${x.runtimeType})';
        meldungen.add(EinrichtungsMeldung(
          istFehler: true,
          text: '${w.name}, Skill ${paket.name}: ${fehlerBeschreibung(x, st)}',
        ));
      }
    }
    for (final name in ws.entfernen) {
      try {
        rest.addAll(skillEntfernen(Directory(p.join(w.skillOrdner.path, name))).map((f) => '$name/$f'));
      } catch (x, st) {
        skillFehler[w.id] = 'Skill $name entfernen: Fehler (${x.runtimeType})';
        meldungen.add(EinrichtungsMeldung(
          istFehler: true,
          text: '${w.name}, Skill $name entfernen: ${fehlerBeschreibung(x, st)}',
        ));
      }
    }
    geblieben[w.id] = rest;
  }

  // E13: Ob es angekommen ist, sagt dieselbe Prüfung wie beim Start, nicht der
  // Rückgabewert eines Programms oder Schreibvorgangs.
  Einrichtungsstand? nachher;
  Object? nachpruefungFehler;
  StackTrace? nachpruefungStack;
  try {
    nachher = await nachpruefen();
  } catch (x, st) {
    nachpruefungFehler = x;
    nachpruefungStack = st;
    meldungen.add(EinrichtungsMeldung(
      istFehler: true,
      text: 'Prüfung fehlgeschlagen (${x.runtimeType})',
    ));
  }

  final diffs = <WerkzeugDiff>[];
  if (nachher != null) {
    for (final wsVorher in vorher.werkzeuge) {
      if (!wsVorher.brauchtEtwas) continue;
      final w = wsVorher.werkzeug;
      final wsNachher = nachher.werkzeuge.where((x) => x.werkzeug.id == w.id).firstOrNull;
      if (wsNachher == null) continue;
      final verbindungSoll = wsVorher.gewaehlt ? Verbindung.aktuell : Verbindung.fehlt;
      final verbindungsDiffs = <VerbindungsDiff>[];
      for (final v in wsVorher.verbindungen) {
        // Nur, was die App versucht hat; was von Hand geht, steht als Hinweis
        // in der Zeile.
        if (v.verbindung == verbindungSoll || !(wsVorher.gewaehlt ? w.bedienbar : wsVorher.austragbar)) continue;
        final vNachher = wsNachher.verbindungen.where((x) => x.profil.mcpName == v.profil.mcpName).firstOrNull;
        if (vNachher == null) continue;
        final wo = '${w.name}${vorher.profile.length > 1 ? ', ${v.profil.anzeige}' : ''}: Verbindung';
        if (vNachher.verbindung == verbindungSoll) {
          final text = wsVorher.gewaehlt ? 'eingetragen' : 'ausgetragen';
          verbindungsDiffs.add(VerbindungsDiff(
            profil: v.profil,
            vorher: v.verbindung,
            nachher: vNachher.verbindung,
            soll: verbindungSoll,
            text: text,
          ));
          meldungen.add(EinrichtungsMeldung(istFehler: false, text: '$wo $text'));
        } else {
          final f = verbindungsFehler[(w.id, v.profil.mcpName)] ?? w.hindernis;
          final text = 'nicht angekommen${f == null ? '' : ' ($f)'}';
          verbindungsDiffs.add(VerbindungsDiff(
            profil: v.profil,
            vorher: v.verbindung,
            nachher: vNachher.verbindung,
            soll: verbindungSoll,
            text: text,
            fehler: f,
          ));
          meldungen.add(EinrichtungsMeldung(istFehler: true, text: '$wo $text'));
        }
      }

      SkillDiff? skillDiff;
      final skillsVorher =
          wsVorher.skills.any((x) => !wsVorher.stand[x.name]!.aktuell) || wsVorher.entfernen.isNotEmpty;
      if (skillsVorher) {
        final offen = [
          for (final x in wsNachher.skills)
            if (!wsNachher.stand[x.name]!.aktuell) x.name,
          ...wsNachher.entfernen,
        ];
        final weg = geblieben[w.id] ?? const <String>[];
        if (offen.isEmpty) {
          final neuDa = [
            for (final x in wsVorher.skills)
              if (wsVorher.stand[x.name]!.ordnerFehlt) x.name,
          ];
          final erneuert = [
            for (final x in wsVorher.skills)
              if (!wsVorher.stand[x.name]!.aktuell && !wsVorher.stand[x.name]!.ordnerFehlt) x.name,
          ];
          final entferntListe = wsVorher.entfernen.toList();
          final getan = [
            if (neuDa.isNotEmpty) 'installiert: ${neuDa.join(', ')}',
            if (erneuert.isNotEmpty) 'aktualisiert: ${erneuert.join(', ')}',
            if (entferntListe.isNotEmpty) 'entfernt: ${entferntListe.join(', ')}',
          ];
          final text = getan.isEmpty ? 'erledigt' : 'erledigt – ${getan.join('; ')}';
          skillDiff = SkillDiff(
            installiert: neuDa,
            aktualisiert: erneuert,
            entfernt: entferntListe,
            offen: const [],
            nichtEntfernbar: weg,
            text: text,
          );
          meldungen.add(EinrichtungsMeldung(istFehler: false, text: '${w.name}: Skills $text'));
        } else {
          final f = skillFehler[w.id];
          final text = f ??
              'weicht noch ab: ${offen.join(', ')}${weg.isEmpty ? '' : '; nicht entfernbar: ${weg.join(', ')}'}';
          skillDiff = SkillDiff(
            installiert: const [],
            aktualisiert: const [],
            entfernt: const [],
            offen: offen,
            nichtEntfernbar: weg,
            text: text,
            fehler: f,
          );
          meldungen.add(EinrichtungsMeldung(istFehler: true, text: '${w.name}: Skills $text'));
        }
      }

      diffs.add(WerkzeugDiff(
        werkzeugId: w.id,
        werkzeugName: w.name,
        verbindungen: verbindungsDiffs,
        skills: skillDiff,
      ));
    }
  }

  return EinrichtungsErgebnis(
    vorher: vorher,
    nachher: nachher,
    werkzeuge: diffs,
    meldungen: meldungen,
    nachpruefungFehler: nachpruefungFehler,
    nachpruefungStack: nachpruefungStack,
  );
}

/// Bringt ausschließlich die ausgewählten Plugin-Skills auf den geprüften
/// Stand. Verbindungen und App-Skills bleiben unberührt; fremde Ordner sind
/// bereits durch die Einrichtungsprüfung ausgeschlossen.
Future<bool> ausgewaehltePluginSkillsSynchronisieren({
  required Future<Einrichtungsstand> Function() pruefen,
  required Set<String> gemerkt,
}) async {
  final stand = await pruefen();
  final namen = {for (final s in stand.skills) if (s.herkunft == SkillHerkunft.plugin) s.name};
  bool gehoertDazu(Werkzeugstand ws, String name) => namen.contains(name) || gemerkt.contains(werkzeugSkill(ws.werkzeug.id, name));
  for (final ws in stand.werkzeuge) {
    for (final s in ws.skills.where((s) => s.herkunft == SkillHerkunft.plugin)) {
      if (ws.stand[s.name]?.aktuell == true) continue;
      skillInstallieren(s, Directory(p.join(ws.werkzeug.skillOrdner.path, s.name)));
    }
    for (final name in ws.entfernen.where((n) => gehoertDazu(ws, n))) {
      skillEntfernen(Directory(p.join(ws.werkzeug.skillOrdner.path, name)));
    }
  }
  final nachher = await pruefen();
  return nachher.skillFehler.isEmpty && nachher.werkzeuge.every((w) =>
    w.skills.where((s) => s.herkunft == SkillHerkunft.plugin).every((s) => w.stand[s.name]?.aktuell == true) &&
    !w.entfernen.any((n) => gehoertDazu(w, n)));
}
