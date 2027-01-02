// Die Beschreibungsdatei eines Plugins, `plugin.json` im Plugin-Ordner (E35).
//
// Die App liest sie, ohne Code des Plugins auszuführen: Sie entscheidet vor
// dem Start, ob die Lehrkraft gefragt wird und was in der Frage steht. Eine
// Datei, die sich nicht lesen lässt oder eine Regel bricht, hält das Plugin
// vom Laden ab; der Grund ([PluginFehler.grund]) ist ein Satz auf Deutsch, der
// das Feld nennt, nie dessen Inhalt -- er geht ins Protokoll (E11), und
// Steuerzeichen in den Texten könnten dort Zeilen fälschen, deshalb gibt es
// keine.
//
// Unbekannte Felder werden überlesen. Ob die Schnittstellenversion zu dieser
// App passt, beurteilt dieser Schritt nicht (schnittstelle.dart).

import '../einrichtung/school_selection.dart';
import 'dart:convert';

import '../moodle/script_template.dart';
import '../update/updateliste.dart' show herkunftGueltig;
import 'adressmuster.dart';

/// Der Kurzname hat eine Höchstlänge, damit der Name, unter dem ein KI-Werkzeug
/// ein Werkzeug des Plugins sieht (`mcp__<Profil>__<Kurzname>_<Werkzeug>`), im
/// Standardprofil `moodle` in die 64 Zeichen passt, die Claude Code zulässt;
/// bei einem längeren Profilnamen fehlt ein zu langes Werkzeug in diesem
/// Profil (verbindung.dart, werkzeugnameZuLang).
const int kurznameHoechstens = 12;

/// Höchstlänge eines Werkzeugnamens (`<kurzname>_<werkzeug>` bzw.
/// `<kurzname>_<kennung>` bei Aktionen): Mit `mcp__<Profil>__` davor bleibt
/// der Name, den ein KI-Werkzeug sieht, bei einem Profilnamen bis 17 Zeichen
/// (etwa `moodle`; so lang ist höchstens der eines neuen Profils,
/// Profil.neuerMcpNameHoechstens) in den 64 Zeichen, die Claude Code zulässt.
/// Bei einem längeren Profilnamen prüft `werkzeugnameZuLang` je Werkzeug.
const int werkzeugnameHoechstens = 40;

final RegExp _kurzname = RegExp(r'^[a-z][a-z0-9]*$');
final RegExp _aktionsKennung = RegExp(r'^[a-z0-9_]+$');

/// Warum ein Plugin nicht geladen wird.
class PluginFehler implements Exception {
  const PluginFehler(this.grund);

  /// Ein Satz auf Deutsch für die Lehrkraft und das Protokoll, ohne Inhalte
  /// aus der Datei.
  final String grund;

  @override
  String toString() => grund;
}

enum ZugriffsArt {
  lesen,
  schreiben;

  static ZugriffsArt? ausText(String t) => values.where((a) => a.name == t).firstOrNull;
}

/// Eine Seite der Moodle-Instanz, die das Plugin über die Sperrliste der App
/// hinaus braucht (E36): ein Muster, ob es sie liest oder beschreibt, und ein
/// Grund in einem Satz, den die Lehrkraft vor ihrer Zustimmung liest.
class Zusatzadresse {
  const Zusatzadresse(this.muster, this.art, this.grund);

  final Adressmuster muster;
  final ZugriffsArt art;
  final String grund;

  /// Ob diese Zusatzadresse den Adminbereich (`/admin/`) betrifft (E42).
  bool get istAdmin => istAdminMuster(muster);
}

/// Eine benannte Aktion eines Plugins (E42): Knopf in der Oberfläche, wahlweise
/// auch als Werkzeug für die KI (`fuerKi`), mit eigener Zeitgrenze in Sekunden.
class PluginAktion {
  const PluginAktion({
    required this.kennung,
    required this.text,
    this.fuerKi = false,
    this.zeitgrenze,
  });

  /// Technische Kennung (Kleinbuchstaben, Ziffern, „_“), je Plugin eindeutig.
  /// Die Kennung `fenster` ist fest für das eigene Fenster des Plugins.
  final String kennung;

  /// Anzeigetext für die Lehrkraft, höchstens [aktionTextHoechstens] Zeichen.
  final String text;

  /// Ob auch die KI diese Aktion auslösen darf (Vorgabe `false`).
  final bool fuerKi;

  /// Angabe aus `plugin.json` in Sekunden, auf [aktionZeitgrenzeHoechstens]
  /// gekappt; null, wenn nicht angegeben (dann gilt [aktionZeitgrenzeVorgabe]).
  final int? zeitgrenze;

  /// Die wirksame Zeitgrenze in Sekunden.
  int get wirksameZeitgrenze => zeitgrenze ?? aktionZeitgrenzeVorgabe;

  /// Ob dies die feste Aktion zum Öffnen des eigenen Fensters ist.
  bool get istFenster => kennung == 'fenster';
}

/// A skill of a plugin for a federal state, for school types or for both (E53).
typedef RegionalSkill = ({String name, SkillRegion region});

class PluginBeschreibung {
  const PluginBeschreibung({
    required this.name,
    required this.kurzname,
    required this.version,
    required this.schnittstelle,
    required this.herkunft,
    this.programm,
    this.argumente = const [],
    this.kurzbeschreibung,
    this.bild,
    this.werkzeuge = false,
    this.aktionen = const [],
    this.updateQuellen = const [],
    this.zusatzadressen = const [],
    this.skills = const [],
    this.regionalSkills = const [],
    this.entwicklungsPort,
    this.scriptTemplates = const [],
  });

  /// Der Anzeigename.
  final String name;

  /// Der technische Kurzname: jedes Werkzeug des Plugins beginnt mit
  /// `<kurzname>_`.
  final String kurzname;
  final String version;

  /// Die Version der Plugin-Schnittstelle, die das Plugin braucht.
  final int schnittstelle;

  /// Das Programm, relativ zum Plugin-Ordner, so geschrieben, wie es in der
  /// Datei steht (mit „/" oder „\"); es liegt sicher innerhalb des Ordners.
  /// Null bei einem Plugin ohne Programm (E46): moocp startet dann nichts, und
  /// das Plugin besteht nur aus Skills.
  final String? programm;

  /// Startargumente für [programm], vor `--port <Port>`; leer ohne die Angabe.
  /// Damit bringt ein Plugin seine Laufzeit mit, etwa Node oder Python.
  final List<String> argumente;

  /// Die Kurzbeschreibung für den Marketplace (Feld `description`); null ohne
  /// die Angabe.
  final String? kurzbeschreibung;

  /// Der Dateiname eines Bildes im Release für den Marketplace; null ohne die
  /// Angabe.
  final String? bild;

  /// Wer das Plugin herausgibt; steht im Dialog der Zustimmung.
  final String herkunft;

  /// Ob das Plugin Werkzeuge für die KI meldet (Vorgabe `false`, E42).
  final bool werkzeuge;

  /// Benannte Aktionen des Plugins aus `plugin.json` (E42).
  final List<PluginAktion> aktionen;

  /// GitHub-Repositorys `Besitzer/Name` in fester Reihenfolge, aus denen die
  /// Updates des Plugins kommen (plugin_update.dart); jedes ist eine gültige
  /// Herkunft der Update-Prüfung (updateliste.dart, herkunftGueltig).
  final List<String> updateQuellen;
  final List<Zusatzadresse> zusatzadressen;

  /// Die allgemeinen Skills mit ihrem Namen; jeder liegt im Plugin-Ordner
  /// unter `skills/<name>/` (plugin/skills.dart). Hier stehen auch die aus dem
  /// veralteten Feld `optionalSkills`. Ob ein Name den Regeln für Skills folgt
  /// (Kurzname vorn, kein Name eines Skills der App), prüft erst die
  /// Einrichtung: Ein falscher Name macht nur dieses Paket unbrauchbar, nicht
  /// das Plugin.
  final List<String> skills;

  /// Skills for a federal state, for school types or for both (E53); they lie like
  /// [skills] under `skills/<name>/`. No name is in both.
  final List<RegionalSkill> regionalSkills;

  /// Every skill the plugin brings, wanted by this teacher or not.
  List<String> get allSkillNames => [...skills, for (final r in regionalSkills) r.name];

  /// Der feste Port, auf dem das Plugin im Debugger seines Entwicklers läuft.
  final int? entwicklungsPort;

  /// Fixed scripts with placeholders, which moocp puts into an activity when
  /// the AI asks for it (E51).
  final List<ScriptTemplate> scriptTemplates;

  /// Ob das Plugin einen Weg zur KI hat (E42): `werkzeuge: true` oder mindestens
  /// eine Aktion mit `fuerKi: true` außer `fenster` (bei `fenster` antwortet die
  /// App der KI selbst mit einem festen Satz).
  bool get hatWegZurKi => werkzeuge || aktionen.any((a) => a.fuerKi && !a.istFenster);

  /// Dieselbe Beschreibung mit anderen [updateQuellen].
  PluginBeschreibung mitUpdateQuellen(List<String> quellen) => PluginBeschreibung(
    name: name,
    kurzname: kurzname,
    version: version,
    schnittstelle: schnittstelle,
    herkunft: herkunft,
    programm: programm,
    argumente: argumente,
    kurzbeschreibung: kurzbeschreibung,
    bild: bild,
    werkzeuge: werkzeuge,
    aktionen: aktionen,
    updateQuellen: quellen,
    zusatzadressen: zusatzadressen,
    skills: skills,
    regionalSkills: regionalSkills,
    entwicklungsPort: entwicklungsPort,
    scriptTemplates: scriptTemplates,
  );

  /// Liest den Text der Datei. Eine Byte-Order-Mark am Anfang, wie sie
  /// Editoren unter Windows schreiben, stört nicht.
  static PluginBeschreibung ausText(String text) {
    final Object? json;
    try {
      json = jsonDecode(text.startsWith(String.fromCharCode(0xFEFF)) ? text.substring(1) : text);
    } on FormatException {
      throw const PluginFehler('Die Beschreibungsdatei ist keine gültige JSON-Datei.');
    }
    return ausJson(json);
  }

  /// Prüft den Inhalt der Datei; wirft [PluginFehler].
  static PluginBeschreibung ausJson(Object? json) {
    if (json is! Map) {
      throw const PluginFehler('Die Beschreibungsdatei enthält kein JSON-Objekt.');
    }
    // German field names of interface 2: say what helps instead of „shortName fehlt“.
    if (json.containsKey('kurzname') && !json.containsKey('shortName')) {
      throw const PluginFehler(
        'Das Plugin ist für eine ältere Version der Schnittstelle gebaut; installieren Sie eine neue Version des Plugins mit „Plugin aus Datei installieren …“.',
      );
    }
    final kurzname = _pflichtText(json, 'shortName');
    if (kurzname.length > kurznameHoechstens) {
      throw const PluginFehler(
        'Der Kurzname ist zu lang: höchstens $kurznameHoechstens Zeichen, damit der Werkzeugname '
        'in die 64 Zeichen passt, die Claude Code zulässt.',
      );
    }
    if (!_kurzname.hasMatch(kurzname)) {
      throw const PluginFehler(
        'Der Kurzname besteht nur aus Kleinbuchstaben und Ziffern und beginnt mit einem Buchstaben.',
      );
    }
    final allgemein = _skills(json['skills']);
    final optional = _optionalSkills(json['optionalSkills']);
    if (allgemein.any(optional.contains)) {
      throw const PluginFehler('Ein Skill steht in „skills“ und in „optionalSkills“; er gehört nur in eines der Felder.');
    }
    final skills = [...allgemein, ...optional];
    final regionalSkills = _regionalSkills(json['regionalSkills']);
    if (regionalSkills.any((r) => skills.contains(r.name))) {
      throw const PluginFehler(
        'Ein Skill steht in „regionalSkills“ und zugleich in „skills“ oder „optionalSkills“; er gehört nur in eines der Felder.',
      );
    }
    final programm = json['program'] == null ? null : _programm(_pflichtText(json, 'program'));
    final argumente = _argumente(json['arguments']);
    final b = PluginBeschreibung(
      name: _pflichtText(json, 'name', hoechstens: nameHoechstens),
      kurzname: kurzname,
      version: _pflichtText(json, 'version', hoechstens: versionHoechstens),
      schnittstelle: _schnittstelle(json['apiVersion']),
      programm: programm,
      argumente: argumente,
      kurzbeschreibung: json['description'] == null
          ? null
          : _pflichtText(json, 'description', hoechstens: beschreibungHoechstens),
      bild: _bild(json),
      herkunft: _pflichtText(json, 'publisher', hoechstens: herkunftHoechstens),
      werkzeuge: _bool(json['tools'], 'tools'),
      aktionen: _aktionen(json['actions'], kurzname),
      updateQuellen: _updateQuellen(json['updateSources']),
      zusatzadressen: _zusatzadressen(json['additionalAddresses']),
      skills: skills,
      regionalSkills: regionalSkills,
      entwicklungsPort: _port(json['developmentPort']),
      scriptTemplates: _scriptTemplates(json['scriptTemplates']),
    );
    if (programm == null) _ohneProgrammPruefen(b);
    return b;
  }
}

/// Was einen laufenden Prozess braucht, gibt es ohne `program` nicht; und ein
/// Plugin ohne Programm, das auch keinen Skill bringt, täte nichts.
void _ohneProgrammPruefen(PluginBeschreibung b) {
  final felder = {
    'tools': b.werkzeuge,
    'actions': b.aktionen.isNotEmpty,
    'additionalAddresses': b.zusatzadressen.isNotEmpty,
    'arguments': b.argumente.isNotEmpty,
    'developmentPort': b.entwicklungsPort != null,
  };
  for (final MapEntry(key: feld, value: gesetzt) in felder.entries) {
    if (gesetzt) throw PluginFehler('Das Feld „$feld“ gibt es nur zusammen mit „program“.');
  }
  if (b.allSkillNames.isEmpty) {
    throw const PluginFehler(
      'Ohne „program“ braucht ein Plugin mindestens einen Skill („skills“ oder „regionalSkills“).',
    );
  }
}

/// Höchstlängen der Texte, die die Lehrkraft im Dialog der Zustimmung liest:
/// Ein überlanger Text schöbe dort den Satz zur Verantwortung oder eine
/// Zusatzadresse aus dem Blick.
const int nameHoechstens = 60;
const int versionHoechstens = 30;
const int herkunftHoechstens = 100;

/// Für den Grund einer Zusatzadresse und die Beschreibung unter
/// „optionalSkills“.
const int beschreibungHoechstens = 300;

/// Höchstzahl und Höchstlänge der Startargumente (Feld `arguments`).
const int argumenteHoechstens = 20;
const int argumentHoechstens = 200;

/// Höchstlänge des Dateinamens im Feld `image`.
const int bildnameHoechstens = 100;

/// Höchstlänge des Anzeigetexts einer Aktion (E42).
const int aktionTextHoechstens = 60;

/// Vorgabe und Obergrenze der Zeitgrenze einer Aktion in Sekunden (5 bzw. 60
/// Minuten, E42).
const int aktionZeitgrenzeVorgabe = 300;
const int aktionZeitgrenzeHoechstens = 3600;

/// Steuerzeichen (C0, DEL, C1), Zeilen- und Absatztrenner (U+2028, U+2029),
/// Richtungszeichen (U+200E, U+200F, U+202A–U+202E, U+2066–U+2069) und
/// Nullbreitenzeichen (U+200B–U+200D, U+2060, U+FEFF). Sie fälschten Zeilen
/// im Protokoll oder stellten im Dialog der Zustimmung Text unsichtbar um.
bool _hatSteuerzeichen(String s) => s.codeUnits.any(
  (c) =>
      c < 0x20 ||
      (c >= 0x7f && c <= 0x9f) ||
      (c >= 0x200B && c <= 0x200F) ||
      (c >= 0x2028 && c <= 0x202E) ||
      c == 0x2060 ||
      (c >= 0x2066 && c <= 0x2069) ||
      c == 0xFEFF,
);

const _unsichtbar = 'ein Steuerzeichen oder ein unsichtbares Zeichen (Umbruch-, Richtungs- oder Nullbreitenzeichen)';

/// Ein Text, der da sein muss, nicht leer ist, keine Steuerzeichen hat und,
/// mit [hoechstens], nicht länger ist.
String _pflichtText(Map j, String feld, {int? hoechstens}) {
  final w = j[feld];
  if (w == null) throw PluginFehler('Das Feld „$feld“ fehlt.');
  if (w is! String) throw PluginFehler('Das Feld „$feld“ muss ein Text sein.');
  final t = w.trim();
  if (t.isEmpty) throw PluginFehler('Das Feld „$feld“ ist leer.');
  if (_hatSteuerzeichen(t)) throw PluginFehler('Das Feld „$feld“ enthält $_unsichtbar.');
  if (hoechstens != null && t.length > hoechstens) {
    throw PluginFehler('Das Feld „$feld“ ist zu lang: höchstens $hoechstens Zeichen.');
  }
  return t;
}

int _schnittstelle(Object? w) {
  if (w == null) throw const PluginFehler('Das Feld „apiVersion“ fehlt.');
  if (w is! int || w < 1) throw const PluginFehler('Das Feld „apiVersion“ muss eine ganze Zahl ab 1 sein.');
  return w;
}

/// Das Programm muss innerhalb des Plugin-Ordners liegen: relativ, ohne
/// Laufwerk oder Datenstrom („:"), ohne „..", und eine Datei, kein Ordner.
/// Beide Schrägstriche gelten als Trenner; sonst käme „bin\..\..\x" an einer
/// Prüfung vorbei, die nur „/" kennt.
String _programm(String p) {
  const regel = 'Das Feld „program“ nennt eine Datei innerhalb des Plugin-Ordners, relativ und ohne „..“.';
  if (p.contains(':') || p.startsWith('/') || p.startsWith(r'\') || p.endsWith('/') || p.endsWith(r'\')) {
    throw const PluginFehler(regel);
  }
  final segmente = p.split(RegExp(r'[/\\]'));
  if (segmente.contains('..')) throw const PluginFehler(regel);
  if (segmente.every((s) => s.isEmpty || s == '.')) throw const PluginFehler(regel);
  return p;
}

List<String> _argumente(Object? w) {
  if (w == null) return const [];
  const regel =
      'Das Feld „arguments“ ist eine Liste von höchstens $argumenteHoechstens Texten, keiner leer, länger als '
      '$argumentHoechstens Zeichen oder mit Steuerzeichen.';
  if (w is! List || w.length > argumenteHoechstens) throw const PluginFehler(regel);
  final ergebnis = <String>[];
  for (final a in w) {
    if (a is! String || a.trim().isEmpty || a.length > argumentHoechstens || _hatSteuerzeichen(a)) {
      throw const PluginFehler(regel);
    }
    ergebnis.add(a);
  }
  return ergebnis;
}

/// Nur ein Name, wie er als Datei im Release steht: Buchstaben, Ziffern, „.“,
/// „_“ und „-“ (andere Zeichen benennt GitHub beim Hochladen um), ohne Pfad.
final RegExp _bildname = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]*\.(png|jpe?g|webp)$', caseSensitive: false);

String? _bild(Map j) {
  if (j['image'] == null) return null;
  final name = _pflichtText(j, 'image', hoechstens: bildnameHoechstens);
  if (!_bildname.hasMatch(name) || name.contains('..')) {
    throw const PluginFehler(
      'Das Feld „image“ nennt einen einfachen Dateinamen aus Buchstaben, Ziffern, „.“, „_“ und „-“ mit der '
      'Endung .png, .jpg, .jpeg oder .webp.',
    );
  }
  return name;
}

List<String> _updateQuellen(Object? w) {
  if (w == null) return const [];
  const regel = 'Das Feld „updateSources“ ist eine Liste von GitHub-Repositorys der Form Besitzer/Name.';
  if (w is! List) throw const PluginFehler(regel);
  final quellen = <String>[];
  for (final q in w) {
    if (q is! String || !herkunftGueltig(q)) throw const PluginFehler(regel);
    quellen.add(q);
  }
  return quellen;
}

List<Zusatzadresse> _zusatzadressen(Object? w) {
  if (w == null) return const [];
  if (w is! List) throw const PluginFehler('Das Feld „additionalAddresses“ ist eine Liste.');
  final ergebnis = <Zusatzadresse>[];
  for (final (i, eintrag) in w.indexed) {
    try {
      ergebnis.add(_zusatzadresse(eintrag));
    } on PluginFehler catch (e) {
      throw PluginFehler('Zusatzadresse ${i + 1}: ${e.grund}');
    }
  }
  return ergebnis;
}

Zusatzadresse _zusatzadresse(Object? w) {
  if (w is! Map) throw const PluginFehler('Eine Zusatzadresse ist ein Objekt mit „pattern“, „access“ und „reason“.');
  final Adressmuster muster;
  try {
    muster = Adressmuster.parsen(_pflichtText(w, 'pattern'));
  } on FormatException catch (e) {
    throw PluginFehler(e.message);
  }
  final bereich = sperrbereichBeruehrt(muster);
  if (bereich != null) {
    throw PluginFehler(
      'Das Muster kann Adressen im gesperrten Bereich „${bereich.name}“ treffen; '
      'dorthin darf kein Plugin.',
    );
  }
  final art = ZugriffsArt.ausText(_pflichtText(w, 'access'));
  if (art == null) throw const PluginFehler('Das Feld „access“ ist „lesen“ oder „schreiben“.');
  return Zusatzadresse(muster, art, _pflichtText(w, 'reason', hoechstens: beschreibungHoechstens));
}

List<String> _skills(Object? w) {
  if (w == null) return const [];
  const regel = 'Das Feld „skills“ ist eine Liste von Skill-Namen.';
  if (w is! List) throw const PluginFehler(regel);
  final namen = <String>[];
  for (final n in w) {
    if (n is! String || n.isEmpty || _hatSteuerzeichen(n)) throw const PluginFehler(regel);
    if (namen.contains(n)) throw const PluginFehler('Das Feld „skills“ nennt einen Skill zweimal.');
    namen.add(n);
  }
  return namen;
}

/// The deprecated field `optionalSkills`: an object of skill name and
/// description. Its skills count as general ones (E53); the rules of the field
/// stay, so an old plugin is read as before.
List<String> _optionalSkills(Object? w) {
  if (w == null) return const [];
  const regel = 'Das Feld „optionalSkills“ ist ein Objekt aus Skill-Name und Beschreibung, beides Text.';
  if (w is! Map) throw const PluginFehler(regel);
  final namen = <String>[];
  for (final MapEntry(:key, :value) in w.entries) {
    if (key is! String || key.isEmpty || value is! String || value.trim().isEmpty) throw const PluginFehler(regel);
    if (_hatSteuerzeichen(key) || _hatSteuerzeichen(value)) {
      throw const PluginFehler('Das Feld „optionalSkills“ enthält $_unsichtbar.');
    }
    if (value.trim().length > beschreibungHoechstens) {
      throw const PluginFehler(
        'Das Feld „optionalSkills“ enthält eine zu lange Beschreibung: höchstens $beschreibungHoechstens Zeichen.',
      );
    }
    namen.add(key);
  }
  return namen;
}

/// The field `regionalSkills`. What an entry leaves out does not matter, but it
/// names one of both. An unknown federal state or school type is no error:
/// the skill then fits nowhere, and a newer moocp may know it.
List<RegionalSkill> _regionalSkills(Object? w) {
  if (w == null) return const [];
  const regel = 'Das Feld „regionalSkills“ ist eine Liste von Objekten mit „name“ und '
      '„federalState“, „schoolTypes“ (mindestens eine) oder beidem; was immer dabei ist, steht in „skills“.';
  if (w is! List) throw const PluginFehler(regel);
  bool text(Object? t) => t is String && t.isNotEmpty && !_hatSteuerzeichen(t);
  final ergebnis = <RegionalSkill>[];
  for (final e in w) {
    if (e is! Map) throw const PluginFehler(regel);
    final name = e['name'];
    final land = e['federalState'];
    final formen = e['schoolTypes'];
    if (!text(name) ||
        (land == null && formen == null) ||
        (land != null && !text(land)) ||
        (formen != null && (formen is! List || formen.isEmpty || !formen.every(text)))) {
      throw const PluginFehler(regel);
    }
    if (ergebnis.any((r) => r.name == name)) {
      throw const PluginFehler('Das Feld „regionalSkills“ nennt einen Skill zweimal.');
    }
    ergebnis.add((
      name: name as String,
      region: SkillRegion(federalState: land as String?, schoolTypes: (formen as List?)?.cast<String>().toSet()),
    ));
  }
  return ergebnis;
}

/// Maxima per plugin and template.
const int maxScriptTemplates = 5;
const int maxPlaceholders = 10;

final RegExp _placeholderName = RegExp(r'^[a-z][a-z0-9_]*$');
final RegExp _serverName = RegExp(r'^[a-z0-9-]+(\.[a-z0-9-]+)+$');

List<ScriptTemplate> _scriptTemplates(Object? w) {
  if (w == null) return const [];
  if (w is! List || w.length > maxScriptTemplates) {
    throw const PluginFehler('Das Feld „scriptTemplates“ ist eine Liste von höchstens $maxScriptTemplates Vorlagen.');
  }
  final result = <ScriptTemplate>[];
  for (final (i, entry) in w.indexed) {
    try {
      final template = _scriptTemplate(entry);
      if (result.any((t) => t.id == template.id)) {
        throw const PluginFehler('Die Kennung kommt schon in einer früheren Vorlage vor.');
      }
      result.add(template);
    } on PluginFehler catch (e) {
      throw PluginFehler('Skript-Vorlage ${i + 1}: ${e.grund}');
    }
  }
  return result;
}

ScriptTemplate _scriptTemplate(Object? w) {
  if (w is! Map) {
    throw const PluginFehler(
      'Eine Vorlage ist ein Objekt mit „id“, „name“, „description“, „servers“, „placeholders“ und „template“.',
    );
  }
  final id = _pflichtText(w, 'id', hoechstens: werkzeugnameHoechstens);
  if (!_aktionsKennung.hasMatch(id)) {
    throw const PluginFehler('Das Feld „id“ besteht nur aus Kleinbuchstaben, Ziffern und „_“.');
  }
  final servers = w['servers'] ?? const [];
  if (servers is! List || servers.length > 10 || servers.any((s) => s is! String || !_serverName.hasMatch(s))) {
    throw const PluginFehler('Das Feld „servers“ ist eine Liste von höchstens 10 Rechnernamen wie „chat.example.org“.');
  }
  final raw = w['placeholders'] ?? const [];
  if (raw is! List || raw.length > maxPlaceholders) {
    throw const PluginFehler('Das Feld „placeholders“ ist eine Liste von höchstens $maxPlaceholders Platzhaltern.');
  }
  final placeholders = <ScriptPlaceholder>[];
  for (final p in raw) {
    if (p is! Map) throw const PluginFehler('Ein Platzhalter ist ein Objekt mit „name“ und „type“.');
    final name = _pflichtText(p, 'name', hoechstens: werkzeugnameHoechstens);
    final type = PlaceholderType.values.where((t) => t.name == p['type']).firstOrNull;
    if (!_placeholderName.hasMatch(name) || type == null) {
      throw const PluginFehler(
        'Ein Platzhalter hat „name“ aus Kleinbuchstaben, Ziffern und „_“ und „type“ „text“, „url“ oder „image“.',
      );
    }
    placeholders.add(ScriptPlaceholder(
      name,
      type,
      label: p['label'] == null ? null : _pflichtText(p, 'label', hoechstens: nameHoechstens),
      optional: _bool(p['optional'], 'optional'),
    ));
  }
  final template = w['template'];
  if (template is! String) throw const PluginFehler('Das Feld „template“ fehlt oder ist kein Text.');
  final serverNames = servers.cast<String>();
  if (scriptTemplateError(template, placeholders, serverNames) case final reason?) {
    throw PluginFehler('Das Feld „template“ $reason.');
  }
  return ScriptTemplate(
    id: id,
    name: _pflichtText(w, 'name', hoechstens: nameHoechstens),
    description: _pflichtText(w, 'description', hoechstens: beschreibungHoechstens),
    servers: List.unmodifiable(serverNames),
    placeholders: List.unmodifiable(placeholders),
    template: template,
  );
}

int? _port(Object? w) {
  if (w == null) return null;
  if (w is! int || w < 1 || w > 65535) {
    throw const PluginFehler('Das Feld „developmentPort“ ist eine Portnummer von 1 bis 65535.');
  }
  return w;
}

bool _bool(Object? w, String feld) {
  if (w == null) return false;
  if (w is! bool) throw PluginFehler('Das Feld „$feld“ muss ein Wahrheitswert (true oder false) sein.');
  return w;
}

List<PluginAktion> _aktionen(Object? w, String kurzname) {
  if (w == null) return const [];
  if (w is! List) throw const PluginFehler('Das Feld „actions“ ist eine Liste.');
  final ergebnis = <PluginAktion>[];
  final kennungen = <String>{};
  for (final (i, eintrag) in w.indexed) {
    try {
      final aktion = _aktion(eintrag, kurzname);
      if (!kennungen.add(aktion.kennung)) {
        throw const PluginFehler('Die Kennung kommt schon in einer früheren Aktion vor.');
      }
      ergebnis.add(aktion);
    } on PluginFehler catch (e) {
      throw PluginFehler('Aktion ${i + 1}: ${e.grund}');
    }
  }
  return ergebnis;
}

PluginAktion _aktion(Object? w, String kurzname) {
  if (w is! Map) throw const PluginFehler('Eine Aktion ist ein Objekt mit „id“ und „text“.');
  final kennung = _pflichtText(w, 'id');
  if (!_aktionsKennung.hasMatch(kennung)) {
    throw const PluginFehler('Das Feld „id“ besteht nur aus Kleinbuchstaben, Ziffern und „_“.');
  }
  if ('${kurzname}_$kennung'.length > werkzeugnameHoechstens) {
    throw const PluginFehler(
      'Das Feld „id“ ist zu lang: „<shortName>_<id>“ darf höchstens $werkzeugnameHoechstens Zeichen haben.',
    );
  }
  return PluginAktion(
    kennung: kennung,
    text: _pflichtText(w, 'text', hoechstens: aktionTextHoechstens),
    fuerKi: _bool(w['forAi'], 'forAi'),
    zeitgrenze: _zeitgrenze(w['timeout']),
  );
}

int? _zeitgrenze(Object? w) {
  if (w == null) return null;
  if (w is! int || w < 1) {
    throw const PluginFehler('Das Feld „timeout“ muss eine ganze Zahl ab 1 (in Sekunden) sein.');
  }
  return w > aktionZeitgrenzeHoechstens ? aktionZeitgrenzeHoechstens : w;
}
