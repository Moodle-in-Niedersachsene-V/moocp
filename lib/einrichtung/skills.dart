import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'umgebung.dart';
import 'werkzeug.dart';
import 'werkzeugwahl.dart';
import 'stand.dart';

/// Woher ein Skill-Paket kommt. Die Herkunft muss jedes Paket angeben, damit
/// kein Paket stillschweigend als das der App gilt.
enum SkillHerkunft {
  /// Die App selbst: die Pakete von skills/build.py unter [skillAssets].
  app,

  /// Ein Plugin, dem die Lehrkraft zugestimmt hat (plugin/skills.dart).
  plugin,
}

final RegExp _skillName = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');

/// Ob [name] als Name eines Skills taugt: Kleinbuchstaben, Ziffern und
/// einzelne Bindestriche, wie bei den Skills der App. Der Name wird zum
/// Ordnernamen im Skill-Ordner jedes KI-Werkzeugs; was hier durchgeht, kann
/// keinen Pfad nach außen bilden („..", Trenner, Laufwerk). Jeder Name, der
/// nicht von der App selbst kommt (Beschreibungsdatei eines Plugins, gemerkte
/// Namen in den Einstellungen), muss hier durch, bevor er einen Pfad bildet.
bool skillNameGueltig(String name) => name.length <= 64 && _skillName.hasMatch(name);

/// Ein Skill, wie ihn die Einrichtung installiert: Name, Herkunft und Dateien
/// (Pfad mit „/" relativ zum Skill-Ordner, Inhalt).
class SkillPaket {
  SkillPaket(this.name, this.dateien, {required this.herkunft, this.plugin});
  final String name;
  final Map<String, List<int>> dateien;
  final SkillHerkunft herkunft;

  /// Bei einem Skill eines Plugins dessen Anzeigename, für den Dialog.
  final String? plugin;

  /// Liest ein Paket von skills/build.py: ein ZIP mit dem Ordner `<name>/`.
  factory SkillPaket.ausZip(String name, List<int> zip, {required SkillHerkunft herkunft}) {
    final dateien = <String, List<int>>{};
    for (final f in ZipDecoder().decodeBytes(zip)) {
      if (!f.isFile || !f.name.startsWith('$name/')) continue;
      dateien[f.name.substring(name.length + 1)] = f.content;
    }
    return SkillPaket(name, dateien, herkunft: herkunft);
  }
}

/// Alle Skill-Pakete, die die Einrichtung kennt, aus jeder Herkunft: die
/// Einrichtung beim Start wie das Entfernen bei der Deinstallation
/// (`--claude-entfernen`) fragen hier und nirgends sonst, damit beide
/// dieselben Skills meinen.
///
/// Die Pakete der App sind die `*.skill` unter [skillAssets], der Name ist der
/// Dateiname ohne Endung. [appAssets] sind die Pfade aller Assets der App und
/// [laden] liest eines; beides reicht der Aufrufer herein (main.dart: das
/// AssetManifest und der rootBundle), weil dieser Code ohne Flutter laufen
/// muss -- die Brücke (mcp/bruecke.dart) bindet ihn ein.
Future<List<SkillPaket>> skillPaketeFinden({
  required Iterable<String> appAssets,
  required Future<List<int>> Function(String asset) laden,
}) async =>
    [
      for (final a in appAssets)
        if (a.startsWith(skillAssets) && a.endsWith('.skill'))
          SkillPaket.ausZip(p.basenameWithoutExtension(a), await laden(a), herkunft: SkillHerkunft.app),
    ];

/// The former name of the skill `bbs-niedersachsen`. The app removes it from
/// the tools, so the two never stand side by side.
const legacySkillName = 'lernsituation';

Directory legacySkillDir(KiWerkzeug w) => Directory(p.join(w.skillOrdner.path, legacySkillName));

/// Whether [dir] holds the skill `lernsituation` that moocp installed. The app
/// kept no record of its own skills, and „lernsituation“ is an ordinary word a
/// teacher's own skill may well carry (E35: never a foreign folder). So the
/// folder counts only if its SKILL.md still names it and begins its
/// description like every version of moocp did.
bool isLegacyAppSkill(Directory dir) {
  try {
    final lines = const LineSplitter()
        .convert(utf8.decode(File(p.join(dir.path, 'SKILL.md')).readAsBytesSync(), allowMalformed: true))
        .take(5);
    return lines.contains('name: $legacySkillName') &&
        lines.any((l) => l.startsWith(
            'description: "Handlungsorientierte Lernsituationen für berufsbildende Schulen entwerfen und ausarbeiten'));
  } on FileSystemException {
    return false;
  }
}

class SkillStand {
  SkillStand({this.fehlend = 0, this.abweichend = 0, this.ueberzaehlig = 0, this.ordnerFehlt = false});
  final int fehlend;
  final int abweichend;
  final int ueberzaehlig;
  final bool ordnerFehlt;

  bool get aktuell => !ordnerFehlt && fehlend + abweichend + ueberzaehlig == 0;

  /// Für die Anzeige im Dialog, in Worten, die auch ohne Technikwissen
  /// verständlich sind -- ob eine Datei fehlt oder abweicht, ändert nichts
  /// daran, was zu tun ist.
  String get text {
    if (ordnerFehlt) return 'nicht installiert';
    if (aktuell) return 'aktuell';
    return 'muss aktualisiert werden';
  }
}

// Windows unterscheidet bei Pfaden nicht nach Groß- und Kleinschreibung.
String _schluessel(String rel) => rel.replaceAll('\\', '/').toLowerCase();

/// Die Dateien in einem installierten Skill. Verknüpfungen darin folgt die
/// App nicht: Was hinter ihnen liegt, gehört nicht zum Skill, und Aufräumen
/// löschte sonst dort.
Map<String, File> _vorhandene(Directory ziel) => {
      for (final f in ziel.listSync(recursive: true, followLinks: false).whereType<File>())
        _schluessel(p.relative(f.path, from: ziel.path)): f,
    };

/// Ob unter [pfad] ein echter Ordner liegt, keine Verknüpfung und keine Datei.
bool echterOrdner(String pfad) =>
    FileSystemEntity.typeSync(pfad, followLinks: false) == FileSystemEntityType.directory;

bool _gleich(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Vergleicht den installierten Skill Datei für Datei mit dem Paket. Am
/// Inhalt, nicht an einer Versionsnummer: So fällt auch eine Handänderung
/// im installierten Ordner auf.
SkillStand skillVergleichen(SkillPaket paket, Directory ziel) {
  if (!ziel.existsSync()) return SkillStand(ordnerFehlt: true);
  final da = _vorhandene(ziel);
  var fehlend = 0, abweichend = 0;
  final gesehen = <String>{};
  for (final e in paket.dateien.entries) {
    final k = _schluessel(e.key);
    gesehen.add(k);
    final f = da[k];
    if (f == null) {
      fehlend++;
    } else if (!_gleich(f.readAsBytesSync(), e.value)) {
      abweichend++;
    }
  }
  return SkillStand(
      fehlend: fehlend, abweichend: abweichend, ueberzaehlig: da.keys.where((k) => !gesehen.contains(k)).length);
}

/// Installiert einen Skill so, wie ihn das Paket enthält. Datei für Datei
/// statt den Ordner zu löschen: Ein laufendes KI-Werkzeug hält den
/// Skill-Ordner offen, Löschen scheitert dann (WinError 32). Dateien, die
/// nicht zum Paket gehören (etwa aus der alten Browser-Version), werden
/// einzeln entfernt, leer gewordene Unterordner danach. Liefert die Pfade,
/// die sich nicht entfernen ließen.
///
/// Ist [ziel] selbst eine Verknüpfung, schreibt es durch sie hindurch: Für die
/// Skills der App ist das gewollt (ein Entwickler legt den Skill-Ordner etwa
/// auf das Repository und bekommt dort die Dateien des Pakets); bei Skills von
/// Plugins kommt es nicht dazu, denn dort gilt eine Verknüpfung an der Stelle
/// des Skill-Ordners als fremder Ordner ([einrichtungPruefen]). Beim
/// Auflisten und Aufräumen darin folgt es keiner Verknüpfung ([_vorhandene]).
List<String> skillInstallieren(SkillPaket paket, Directory ziel) {
  ziel.createSync(recursive: true);
  final gewollt = <String>{};
  for (final e in paket.dateien.entries) {
    final f = File(p.joinAll([ziel.path, ...e.key.split('/')]));
    // Steht an der Stelle einer Datei des Pakets eine Verknüpfung, schriebe
    // die App sonst durch sie hindurch; entfernt wird nur die Verknüpfung.
    if (FileSystemEntity.isLinkSync(f.path)) Link(f.path).deleteSync();
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(e.value, flush: true);
    gewollt.add(_schluessel(e.key));
  }
  return _aufraeumen(ziel, gewollt);
}

/// Entfernt einen installierten Skill: jede Datei einzeln, dann den Ordner,
/// wenn er leer ist -- ein laufendes KI-Werkzeug hält ihn offen, leer schadet
/// er nicht. Liefert die Dateien, die sich nicht löschen ließen. Ist der
/// Skill-Ordner selbst eine Verknüpfung, entfernt es nur sie, nie, was
/// dahinter liegt.
List<String> skillEntfernen(Directory ziel) {
  if (FileSystemEntity.isLinkSync(ziel.path)) {
    try {
      Link(ziel.path).deleteSync();
      return const [];
    } on FileSystemException {
      return [p.basename(ziel.path)];
    }
  }
  if (!ziel.existsSync()) return const [];
  final geblieben = _aufraeumen(ziel, const {});
  try {
    if (ziel.listSync().isEmpty) ziel.deleteSync();
  } on FileSystemException {
    // bleibt leer stehen
  }
  return geblieben;
}

/// Löscht in [ziel] jede Datei, die nicht in [behalten] steht, einzeln, dann
/// die leer gewordenen Unterordner. Liefert die Dateien, die sich nicht
/// löschen ließen. Verknüpfungen folgt es nicht; es entfernt sie selbst, nie,
/// was dahinter liegt.
List<String> _aufraeumen(Directory ziel, Set<String> behalten) {
  final geblieben = <String>[];
  for (final e in _vorhandene(ziel).entries) {
    if (behalten.contains(e.key)) continue;
    try {
      e.value.deleteSync();
    } on FileSystemException {
      geblieben.add(e.key);
    }
  }
  for (final l in ziel.listSync(recursive: true, followLinks: false).whereType<Link>()) {
    try {
      l.deleteSync();
    } on FileSystemException {
      geblieben.add(_schluessel(p.relative(l.path, from: ziel.path)));
    }
  }
  final ordner = ziel.listSync(recursive: true, followLinks: false).whereType<Directory>().toList()
    ..sort((a, b) => b.path.length.compareTo(a.path.length));
  for (final d in ordner) {
    try {
      if (d.listSync().isEmpty) d.deleteSync();
    } on FileSystemException {
      // bleibt eben stehen
    }
  }
  return geblieben;
}

/// Ein Ordner im Skill-Ordner eines KI-Werkzeugs, wie er in den Einstellungen
/// steht: Werkzeug und Skill-Name, `<Werkzeug>/<Name>`
/// (Einstellungen.pluginSkillOrdner, Einstellungen.fremdeSkillOrdner).
String werkzeugSkill(String werkzeug, String skill) => '$werkzeug/$skill';

/// Wie ein fremder Ordner ([einrichtungPruefen]) in den Einstellungen steht
/// ([werkzeugSkill]).
String fremderOrdner(String werkzeug, String skill) => werkzeugSkill(werkzeug, skill);

/// Ob [eintrag] die Form von [werkzeugSkill] hat: eine Werkzeug-Kennung aus
/// Kleinbuchstaben und Ziffern und ein gültiger Skill-Name. Aus einem solchen
/// Eintrag wird ein Pfad zum Löschen; anderes fällt beim Lesen weg.
bool werkzeugSkillGueltig(String eintrag) {
  final teile = eintrag.split('/');
  return teile.length == 2 && RegExp(r'^[a-z0-9]+$').hasMatch(teile[0]) && skillNameGueltig(teile[1]);
}

/// Die Skill-Namen in Einträgen der Form [werkzeugSkill].
Set<String> skillNamen(Iterable<String> eintraege) => {
  for (final e in eintraege)
    if (werkzeugSkillGueltig(e)) e.split('/')[1],
};

/// Die Ordner von Plugin-Skills, die die App in den KI-Werkzeugen installiert
/// hat, je Werkzeug ([werkzeugSkill], Einstellungen.pluginSkillOrdner), nach
/// der Prüfung [stand]: Dazu kommt jeder Skill eines Plugins, der in einem
/// Werkzeug genau so steht wie im Paket -- so installiert ihn die
/// Einrichtung --, und es bleibt jeder gemerkte, der in seinem Werkzeug noch
/// installiert ist. Vergessen wird ein Eintrag erst, wenn der Ordner dort
/// fehlt. Nur was hier steht, entfernt die App später ungefragt bei der
/// Deinstallation oder bietet es zum Entfernen an, wenn das Plugin fort ist,
/// und nur in diesem Werkzeug: Ein fremder Ordner gleichen Namens, der vom
/// Paket abweicht, kommt nicht hinein, auch wenn moocp denselben Skill in
/// einem anderen Werkzeug installiert hat.
Set<String> pluginSkillsGemerkt({
  required Set<String> gemerkt,
  required Einrichtungsstand stand,
  required List<KiWerkzeug> werkzeuge,
}) =>
    {
      for (final ws in stand.werkzeuge)
        for (final s in stand.skills)
          if (s.herkunft == SkillHerkunft.plugin && (ws.stand[s.name]?.aktuell ?? false))
            werkzeugSkill(ws.werkzeug.id, s.name),
      for (final e in gemerkt)
        if (werkzeugSkillGueltig(e) &&
            werkzeuge.any((w) => w.id == e.split('/')[0] && skillInstalliert(w, e.split('/')[1])))
          e,
    };
