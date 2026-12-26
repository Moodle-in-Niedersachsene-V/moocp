// Ein Lauf (E36): Ein Plugin meldet bei der App an, um welche Aktivität es
// gerade geht; erst dann liest es über seine Zusatzadressen mit der Art
// „lesen“. Hinter jeder Zusatzadresse ist mit Namen zu rechnen, denn sie hebt
// die Sperrliste auf. Darum ermittelt die App beim Beginn selbst den Kurs der
// Aktivität, liest selbst die Namen seiner Teilnehmenden, nur für die
// Datenschutzprüfung (namenssperre.dart), und bindet jede Anfrage des Laufs an diesen
// Kurs und diese Aktivität ([laufBindungVerletzt]).
//
// Ein Lauf gehört zu einem Plugin, einem Instanzprofil und einem Aufruf; je
// Aufruf läuft höchstens einer zugleich. Er endet, wenn das Plugin ihn beendet
// oder der Aufruf endet oder abgebrochen wird, auch weil das Plugin abstürzt.
// Die Namen bleiben danach für die Datenschutzprüfung geladen, bis die App endet;
// was der Lauf über Zusatzadressen heruntergeladen hat (downloads.dart),
// löscht sein Ende. Die Funktionen der Adresse der App stehen in
// app_adresse.dart, das Lesen selbst in moodle_schreiben.dart (ZusatzLeser);
// hier stehen der Beginn und die Regeln.
//
// Der Beginn hält sich an „im Zweifel kein Lauf“: Lässt sich der Kurs nicht
// ermitteln, die Teilnehmendenseite nicht lesen oder nicht sicher auswerten,
// beginnt kein Lauf, und lesende Zusatzadressen bleiben gesperrt. Ein Lauf mit
// unvollständiger Namensliste wäre schlimmer als keiner.
//
// Keine Meldung hier nennt einen Namen oder die Zahl der Teilnehmenden: Sie
// gehen an das Plugin und ins Protokoll.

import 'dart:async';
import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../moodle/formular.dart' show Seitenangaben;
import '../moodle/moodle_zugang.dart';
import '../moodle/teilnehmende.dart';
import '../moodle/wiederherstellung_regeln.dart' show archivGrenzeStandard;
import '../plattform/privater_ordner.dart' show PrivaterOrdnerFehler;
import '../protokoll.dart';
import 'adressmuster.dart';
import 'beschreibung.dart' show Zusatzadresse, ZugriffsArt;
import 'datenschutz.dart' show Herkunft;
import 'downloads.dart';
import 'moodle_lesen.dart';

export '../moodle/teilnehmende.dart';

/// Die HTTP-Pfade der Lauf-Steuerung und des Lesens/Herunterladens über
/// Zusatzadressen.
const pfadLaufBeginnen = '/v1/moodle/lauf/beginnen';
const pfadLaufBeenden = '/v1/moodle/lauf/beenden';
const pfadZusatzLesen = '/v1/moodle/zusatz/lesen';
const pfadZusatzDatei = '/v1/moodle/zusatz/datei';

/// Ein Lauf: Kurs und Aktivität, die die App selbst ermittelt hat, und die
/// Kontexte, die zu ihnen gehören, soweit Moodle sie genannt hat.
class Lauf {
  Lauf({required this.kurs, required this.cmid, this.kurskontext, this.modulkontext});

  final int kurs;
  final int cmid;

  /// Der Kontext des Kurses (aus der Teilnehmendenseite) und der Aktivität
  /// (aus ihrem Bearbeitungsformular); null, wenn die Seite ihn nicht nannte.
  /// Ohne ihn lehnt der Lauf jede Anfrage ab, die einen Kontext nennt.
  final int? kurskontext;
  final int? modulkontext;

  final _ende = Completer<void>();

  /// Erfüllt sich, wenn der Lauf endet; was das Plugin dann noch liest, geht
  /// nicht mehr hinaus.
  Future<void> get ende => _ende.future;
  bool get vorbei => _ende.isCompleted;

  /// Die Dateien, die dieser Lauf über Zusatzadressen lädt oder geladen hat
  /// (downloads.dart).
  final _dateien = <File>[];

  /// Merkt sich [datei], bevor sie geladen wird: [beenden] löscht sie und
  /// ihren unfertigen Teil (`.teil`). Ist der Lauf schon vorbei, gleich.
  void dateiMerken(File datei) {
    _dateien.add(datei);
    if (vorbei) _dateienLoeschen();
  }

  /// Beendet den Lauf und löscht, was er geladen hat, gleich und ohne zu
  /// warten: Wer danach nachsieht, findet nichts mehr. Eine Datei, die gerade
  /// noch geschrieben wird, löscht das Laden selbst, wenn es abbricht
  /// (MoodleZugang.herunterladenAls), oder die Adresse der App, wenn es im
  /// selben Augenblick fertig wurde (app_adresse.dart).
  void beenden() {
    if (!_ende.isCompleted) _ende.complete();
    _dateienLoeschen();
  }

  void _dateienLoeschen() {
    for (final d in _dateien) {
      for (final f in [d, File('${d.path}.teil')]) {
        try {
          if (f.existsSync()) f.deleteSync();
        } on FileSystemException {
          // In Benutzung: Das Laden räumt seinen Teil selbst weg, und spätestens
          // das Beenden der App leert den Ordner.
        }
      }
    }
  }
}

/// Was der Beginn eines Laufs ermittelt hat: der Lauf und die Namen der
/// Teilnehmenden für die Datenschutzprüfung. Die Namen gehen nur an die
/// Datenschutzprüfung, nie an das Plugin, in ein Protokoll oder eine Datei.
typedef LaufBeginn = ({Lauf lauf, List<String> namen});

/// Beginnt einen Lauf für die Aktivität [cmid] mit der Sitzung von [moodle]:
/// zuerst der Kurs ([kursAusFormular]), dann die Namen seiner Teilnehmenden
/// ([teilnehmendeAuswerten]). Wirft [LaufFehler], wenn etwas davon nicht
/// sicher gelingt, und [MoodleFehler], wenn Moodle nicht antwortet.
Future<LaufBeginn> laufVorbereiten(MoodleZugang moodle, int cmid) async {
  // Mit den eingebauten Werkzeugen der App: Das Bearbeitungsformular steht für
  // sie auf der Positivliste, und das Plugin sieht es nicht.
  final formular = await moodle.lesen('/course/modedit.php?update=$cmid');
  final (:kurs, :modulkontext) = kursAusFormular(formular, cmid);
  final seite = await moodle.teilnehmendenseiteLesen(kurs);
  final (:namen, :kurskontext) = teilnehmendeAuswerten(seite, kurs);
  return (
    lauf: Lauf(kurs: kurs, cmid: cmid, kurskontext: kurskontext, modulkontext: modulkontext),
    namen: namen,
  );
}

/// Der Kurs der Aktivität [cmid] aus ihrem Bearbeitungsformular
/// (`/course/modedit.php?update=<cmid>`), nie aus einer Angabe des Plugins.
/// Zwei Merkmale müssen übereinstimmen: `courseId` in `M.cfg` der Seite und
/// das versteckte Feld `course` des Formulars, das auch das Feld
/// `coursemodule` mit genau dieser Aktivität trägt (moodleform_mod setzt
/// beide). Dazu der Kontext der Aktivität aus `M.cfg` (`contextid`); fehlt er,
/// bleibt er unbekannt. Wirft [LaufFehler].
({int kurs, int? modulkontext}) kursAusFormular(Antwort r, int cmid) {
  if (r.status != 200 || moodleUri(r)?.path != '/course/modedit.php' || r.inhaltstyp != 'text/html') {
    throw LaufFehler(
      'Der Kurs der Aktivität ließ sich nicht ermitteln: Ihr Bearbeitungsformular ist nicht abrufbar '
      '(HTTP ${r.status}). Gibt es die Aktivität, und darf das angemeldete Konto sie bearbeiten?',
    );
  }
  final seite = Seitenangaben.aus(r.text);
  final doc = html_parser.parse(r.text);
  final formulare = [
    for (final f in doc.querySelectorAll('form'))
      if (f.querySelector('input[name="coursemodule"]') != null) f,
  ];
  String? wert(dom.Element f, String name) => f.querySelector('input[name="$name"]')?.attributes['value'];
  final kurs = seite.kurs;
  if (kurs == null ||
      formulare.length != 1 ||
      wert(formulare.single, 'coursemodule') != '$cmid' ||
      wert(formulare.single, 'course') != '$kurs') {
    throw const LaufFehler(
      'Der Kurs der Aktivität ließ sich nicht sicher ermitteln: Das Bearbeitungsformular nennt ihn nicht '
      'eindeutig.',
    );
  }
  return (kurs: kurs, modulkontext: _zahl(seite.kontext));
}

int? _zahl(String? s) => s != null && RegExp(r'^[1-9]\d{0,9}$').hasMatch(s) ? int.parse(s) : null;

const _kursParameter = {'course', 'courseid'};
const _aktivitaetParameter = {'cmid', 'cm', 'coursemodule', 'coursemoduleid'};
const _kontextParameter = {'contextid'};

/// Skripte, in denen `id` eine Person meint, keine Kurs- oder
/// Aktivitätsnummer. Dort zählt `id` nicht; die Anfrage braucht eine andere
/// Nummer, die zum Lauf passt (etwa `course`).
const _idIstPerson = {
  '/user/view.php',
  '/user/profile.php',
  '/report/log/user.php',
  '/report/outline/user.php',
};

/// Der Name eines Parameters, wie die Regel ihn vergleicht: Prozentkodierung
/// aufgelöst, klein geschrieben, ohne den Teil ab „[“ (PHP liest `course[]` als
/// `course`) und nur noch Buchstaben und Ziffern. So kommt ein Plugin mit
/// `Course`, `%63ourse` oder `course.` nicht an der Regel vorbei; dass dabei
/// auch Namen zählen, die PHP anders liest (`course_id`), ist strenger als
/// nötig und so gewollt.
String _parametername(String roh) => prozentAufgeloest(
  roh.replaceAll('+', ' '),
).toLowerCase().split('[').first.replaceAll(RegExp('[^a-z0-9]'), '');

/// Ob eine Anfrage des Laufs [lauf] auf [uri] zu seinem Kurs und seiner
/// Aktivität passt; null, wenn ja, sonst der Grund (ohne Werte).
///
/// Die Regel (E36): Jede Nummer, die die App als Kurs-, Aktivitäts- oder
/// Kontextnummer erkennt, muss zum Lauf passen, jedes Vorkommen, auch doppelt
/// genannte Parameter; der Wert muss aus Ziffern bestehen. Und mindestens eine
/// muss da sein, sonst lässt sich die Anfrage keinem Kurs zuordnen, und die
/// App lehnt sie ab. Als solche Nummer gilt:
///
/// - Kurs: `course`, `courseid`; `id` in `/mod/<Modul>/index.php` (die Liste
///   der Aktivitäten eines Kurses) und in jedem Skript außerhalb von
///   `/mod/`, außer in denen aus [_idIstPerson], wo `id` eine Person meint.
/// - Aktivität: `cmid`, `cm`, `coursemodule`, `coursemoduleid`; `id` in jedem
///   anderen Skript unter `/mod/`.
/// - Kontext: `contextid`, die erste Zahl nach `/pluginfile.php/` oder
///   `/draftfile.php/` und nach `/` im Parameter `file` dieser beiden
///   Skripte. Erlaubt ist der Kontext des Kurses oder der Aktivität, soweit
///   Moodle ihn beim Beginn genannt hat.
///
/// Mehrdeutig ist bei Moodle vor allem `id`: Je nach Skript ist es Kurs,
/// Aktivität, Person oder ein Datensatz. Die Regel deutet `id` so, dass ein
/// Irrtum ablehnt statt durchlässt: Außerhalb von `/mod/` gilt `id` als
/// Kursnummer, auch wo es eine Person oder etwas anderes meint (dann lehnt die
/// App zu viel ab, nie zu wenig); nur wo `id` sicher eine Person ist, zählt
/// es nicht. Unter `/mod/` gilt es als Aktivität, außer in `index.php`.
///
/// Was die App an der Adresse nicht erkennen kann: Nummern anderer Art
/// (`d`, `f`, `a`, `instance`, `attempt`, `userid`, `groupid`, `itemid`,
/// `areaid` und alle, die ein Plugin-Skript selbst festlegt), Nummern in
/// einem Pfad hinter dem Skriptnamen außer bei Dateien, und ein Skript unter
/// `/mod/`, das `id` anders liest als Moodle üblich (etwa als Nummer einer
/// Instanz oder eines Kurses). Damit kann ein Plugin über eine seiner
/// Zusatzadressen an Daten eines anderen Kurses kommen, wenn das Skript dahinter
/// es zulässt; die Datenschutzprüfung kennt dann nur die Namen dieses Kurses. Dafür
/// steht das Plugin ein, das die Zusatzadresse angemeldet hat (E35).
///
/// [felder] sind die Formularfelder eines POST. Moodle liest ein Feld vor dem
/// gleichnamigen Parameter der Adresse (`optional_param` fragt `$_POST`
/// zuerst), also gilt für sie dieselbe Regel: Jedes Feld, dessen Name die App
/// als Kurs-, Aktivitäts- oder Kontextnummer erkennt, muss zum Lauf passen.
/// Bei der Klammerschreibweise zählt jeder Teil für sich (`data[course]`
/// prüft `data` und `course`): strenger als PHP, und so gewollt. Ein Feld
/// ersetzt nicht die Nummer in der Adresse; die braucht die Adresse selbst.
String? laufBindungVerletzt(Lauf lauf, Uri uri, {Felder felder = const []}) {
  final pfad = pfadNormalisieren(uri.path);
  final skript = _skriptKlein(pfad);
  final kontexte = {?lauf.kurskontext, ?lauf.modulkontext};
  var erkannt = 0;

  String? kontextPruefen(String? wert, [String wer = 'Die Adresse']) {
    erkannt++;
    final n = wert == null ? null : _zahl(wert);
    return n != null && kontexte.contains(n)
        ? null
        : '$wer nennt einen anderen Kontext als den des Kurses oder der Aktivität des Laufs.';
  }

  final datei = skript == '/pluginfile.php' || skript == '/draftfile.php';
  if (datei) {
    final m = RegExp(r'^/(?:pluginfile|draftfile)\.php/([^/]*)').firstMatch(pfad);
    if (m != null) {
      if (kontextPruefen(m[1]) case final grund?) return grund;
    }
  }
  final idArt = switch (skript) {
    final s when RegExp(r'^/mod/[^/]+/index\.php$').hasMatch(s) => _Art.kurs,
    final s when s.startsWith('/mod/') => _Art.aktivitaet,
    final s when _idIstPerson.contains(s) => null,
    _ => _Art.kurs,
  };

  // Prüft eine Nummer mit dem verglichenen Namen und ihrem Wert; `feld` sagt,
  // ob sie aus einem Formularfeld kommt statt aus der Adresse.
  String? nummerPruefen(String name, String wert, {bool feld = false}) {
    final wer = feld ? 'Ein Formularfeld' : 'Die Adresse';
    final woher = feld ? 'Feld' : 'Parameter';
    final art = _kursParameter.contains(name)
        ? _Art.kurs
        : _aktivitaetParameter.contains(name)
        ? _Art.aktivitaet
        : _kontextParameter.contains(name)
        ? _Art.kontext
        : name == 'id'
        ? idArt
        : datei && name == 'file'
        ? _Art.datei
        : null;
    switch (art) {
      case null:
        return null;
      case _Art.kurs:
        erkannt++;
        if (_zahl(wert) != lauf.kurs) {
          return '$wer nennt eine andere Kursnummer ($woher „$name“) als der Kurs der Aktivität des Laufs.';
        }
      case _Art.aktivitaet:
        erkannt++;
        if (_zahl(wert) != lauf.cmid) {
          return '$wer nennt eine andere Aktivität ($woher „$name“) als die des Laufs.';
        }
      case _Art.kontext:
        return kontextPruefen(wert, wer);
      case _Art.datei:
        return kontextPruefen(RegExp(r'^/([^/]*)').firstMatch(wert)?[1], wer);
    }
    return null;
  }

  if (uri.hasQuery) {
    for (final teil in uri.query.split('&')) {
      if (teil.isEmpty) continue;
      final i = teil.indexOf('=');
      final name = _parametername(i < 0 ? teil : teil.substring(0, i));
      final wert = prozentAufgeloest((i < 0 ? '' : teil.substring(i + 1)).replaceAll('+', ' '));
      if (nummerPruefen(name, wert) case final grund?) return grund;
    }
  }
  if (erkannt == 0) {
    return 'Die Adresse nennt keine Kurs-, Aktivitäts- oder Kontextnummer, an der moocp sie dem Kurs des Laufs '
        'zuordnen kann.';
  }
  for (final MapEntry(key: roh, value: wert) in felder) {
    for (final name in _feldnamen(roh)) {
      if (nummerPruefen(name, wert, feld: true) case final grund?) return grund;
    }
  }
  return null;
}

/// Die Namen, die ein Formularfeld für die Regel trägt: der Name vor der
/// ersten Klammer und jeder Schlüssel in Klammern (`data[course][]` ergibt
/// `data` und `course`), je wie [_parametername] sie vergleicht; leere
/// Schlüssel fallen weg.
Iterable<String> _feldnamen(String roh) sync* {
  final i = roh.indexOf('[');
  yield _parametername(i < 0 ? roh : roh.substring(0, i));
  if (i < 0) return;
  for (final m in RegExp(r'\[([^\]]*)\]').allMatches(roh.substring(i))) {
    final n = _parametername(m[1]!);
    if (n.isNotEmpty) yield n;
  }
}

enum _Art { kurs, aktivitaet, kontext, datei }

/// Der normalisierte Pfad bis zum Skriptnamen, klein geschrieben.
String _skriptKlein(String pfad) {
  final teile = <String>[];
  for (final t in pfad.split('/')) {
    teile.add(t);
    if (t.toLowerCase().endsWith('.php')) break;
  }
  return teile.join('/').toLowerCase();
}

/// Ein Plugin, das in einem Lauf über eine Zusatzadresse mit der Art „lesen“
/// liest, als Aufrufer des Moodle-Zugangs: nur GET, ohne sesskey; die Adresse
/// und jedes Umleitungsziel müssen zu Kurs und Aktivität des Laufs passen
/// ([laufBindungVerletzt]) und eine Zusatzadresse „lesen“ dieses Plugins sein,
/// für die die Sperrliste nicht gilt, oder nach den Regeln für das Lesen über
/// die Adresse der App lesbar sein. Endet der Lauf, lehnt der Aufrufer jede
/// weitere Anfrage ab.
class ZusatzLeser extends PluginAufrufer {
  ZusatzLeser(
    super.zugang,
    super.name,
    this.zusatzadressen, {
    this.lauf,
    super.ohneWegZurKi,
    this.safePathOnly = false,
  });

  final List<Zusatzadresse> zusatzadressen;

  /// Der Lauf des Aufrufs; null bei einem Plugin ohne Weg zur KI (E42), das
  /// ohne Lauf und ohne Bindung an Kurs oder Aktivität liest.
  final Lauf? lauf;

  /// Whether every log line and every message to the plugin shows only what
  /// [sichererPfadImProtokoll] keeps of the path: for the download, where the
  /// path behind the script name does not go through the privacy check
  /// ([MoodleLeser.adressePruefen]).
  final bool safePathOnly;

  /// Die Zusatzadresse mit der Art „lesen“, zu der [uri] passt.
  Zusatzadresse? leseadresse(Uri uri) => zusatzadresseFuer(zusatzadressen, uri, ZugriffsArt.lesen);

  @override
  bool sperrlisteAufgehoben(Uri uri) => leseadresse(uri) != null;

  @override
  String? zusatzpruefung(Uri uri) {
    if (!ohneWegZurKi && istAdminPfad(uri.path)) {
      return '${PluginAufrufer.regelLauf}Admin-Seiten (/admin/) liest nur ein Plugin ohne Weg zur KI.';
    }
    final l = lauf;
    if (l == null) return null;
    if (l.vorbei) return '${PluginAufrufer.regelLauf}Der Lauf ist beendet.';
    final grund = laufBindungVerletzt(l, uri);
    return grund == null ? null : '${PluginAufrufer.regelLauf}$grund';
  }

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      methode == 'GET' &&
      formular == null &&
      rumpf == null &&
      anhang == null &&
      !parameterNamen(uri).any(istSesskey) &&
      (leseadresse(uri) != null || super.erlaubt(methode, uri, null, null, null));

  static Uri _gekuerzt(Uri uri) => uri.replace(path: skriptPfad(uri));

  @override
  String logTarget(Uri uri) =>
      safePathOnly && !ohneWegZurKi ? safeAddressForLog(uri) : super.logTarget(uri);

  /// The address up to the script name for a log line.
  String _scriptTarget(Uri uri) => ohneWegZurKi
      ? sichererPfadImProtokoll(uri)
      : safePathOnly
      ? safeAddressForLog(uri)
      : skriptAdresse(uri);

  @override
  String pfadImProtokoll(Uri uri) =>
      ohneWegZurKi || safePathOnly ? sichererPfadImProtokoll(uri) : skriptPfad(uri);

  @override
  String anfragezeile(String methode, Uri uri, Anhang? anhang) => leseadresse(uri) != null
      ? '$name, Zusatzadresse: $methode ${_scriptTarget(uri)}'
      : super.anfragezeile(methode, uri, anhang);

  @override
  String sperrzeile(String methode, Uri uri, String regel) => regel.startsWith(PluginAufrufer.regelLauf)
      ? '$name: Im Lauf abgewiesen: $methode ${safePathOnly ? _scriptTarget(uri) : skriptAdresse(uri)} (passt nicht zum Lauf)'
      : super.sperrzeile(methode, _gekuerzt(uri), regel);

  @override
  String ablehnzeile(String methode, Uri uri, Felder? formular) =>
      super.ablehnzeile(methode, _gekuerzt(uri), formular);

  /// With [safePathOnly], [message] with the path of [uri] in its safe form:
  /// a message goes to the plugin, which may hand it on to the AI.
  String _withSafePath(String message, Uri uri) =>
      safePathOnly && uri.path.length > 1 ? message.replaceAll(uri.path, sichererPfadImProtokoll(uri)) : message;

  @override
  String sperrmeldung(Uri uri, String regel) => _withSafePath(super.sperrmeldung(uri, regel), uri);

  @override
  String ablehnmeldung(String methode, Uri uri) {
    if (methode != 'GET') return 'Abgelehnt: $methode. In einem Lauf liest ein Plugin über eine Zusatzadresse nur.';
    if (parameterNamen(uri).any(istSesskey)) {
      return 'Abgelehnt: Die Adresse trägt den Parameter sesskey; mit ihm löst eine Adresse in Moodle eine Aktion '
          'aus. Lesen geht ohne ihn.';
    }
    return _withSafePath(super.ablehnmeldung(methode, uri), uri);
  }
}

/// Tiefes, zustandskapselndes Plugin-Laufzeitmodul für die Lauf-Steuerung
/// (`/v1/moodle/lauf/beginnen`, `/v1/moodle/lauf/beenden`,
/// `/v1/moodle/zusatz/lesen`, `/v1/moodle/zusatz/datei`): verwaltet den
/// aktiven Lauf je Kontext, die Gleichzeitigkeits-Sperre, die
/// 10-Minuten-Auffrischung der Teilnehmendennamen in Plugin-Sitzungen und das
/// Aufräumen heruntergeladener Dateien.
class LaufSteuerung {
  LaufSteuerung({
    required this._leser,
    this._downloads,
    DateTime Function()? jetzt,
  }) : _jetzt = jetzt ?? DateTime.now;

  /// Nach dieser Zeit lädt moocp in einer Plugin-Sitzung die Teilnehmendennamen
  /// eines laufenden Laufs beim nächsten Lesen oder Herunterladen über eine
  /// Zusatzadresse neu.
  static const namenAlter = Duration(minutes: 10);

  final MoodleLeser _leser;
  final PluginDownloads? _downloads;
  final DateTime Function() _jetzt;

  Lauf? _lauf;
  DateTime? _laufNamenStand;
  Future<PluginAntwort?>? _laufNamenAuffrischen;
  bool _laufBeginnt = false;
  final _dateienOhneLauf = <File>[];

  /// Der Lauf, wenn einer läuft; sonst null.
  Lauf? get laufend => switch (_lauf) {
    final l? when !l.vorbei => l,
    _ => null,
  };

  /// Beendet den aktiven Lauf und löscht alle ohne Lauf heruntergeladenen
  /// Dateien (etwa beim Ende des Aufrufs, der Aktion oder der Sitzung).
  void kontextBeenden() {
    _lauf?.beenden();
    _dateienOhneLaufLoeschen();
  }

  void _dateiOhneLaufMerken(File datei, PluginKontext kontext) {
    _dateienOhneLauf.add(datei);
    if (kontext.vorbei) _dateienOhneLaufLoeschen();
  }

  void _dateienOhneLaufLoeschen() {
    for (final d in _dateienOhneLauf) {
      for (final f in [d, File('${d.path}.teil')]) {
        try {
          if (f.existsSync()) f.deleteSync();
        } on FileSystemException {
          // In Benutzung: Das Laden räumt seinen Teil selbst weg, und
          // spätestens das Beenden der App leert den Ordner.
        }
      }
    }
  }

  /// `POST /v1/moodle/lauf/beginnen` `{"cmid": …}`: beginnt einen Lauf für
  /// die Aktivität `cmid`.
  Future<PluginAntwort> beginnen(
    PluginInfo plugin,
    PluginKontext kontext,
    Map<String, Object?> daten,
  ) async {
    final protokoll = kontext.kontext.protokoll;
    final cmid = daten['cmid'];
    if (cmid is! int || cmid <= 0 || cmid > 9999999999) {
      return pluginFehler(
        HttpStatus.badRequest,
        'cmid fehlt: die Nummer der Aktivität als Zahl, etwa die Zahl hinter /mod/…/view.php?id=.',
      );
    }
    if (laufend != null || _laufBeginnt) {
      return pluginFehler(
        HttpStatus.conflict,
        'In ${kontext.art.dativ} läuft schon ein Lauf; ${kontext.art.je} geht nur einer zugleich. Erst $pfadLaufBeenden.',
      );
    }
    final moodle = kontext.kontext.moodle;
    if (!moodle.anmeldungBesteht || moodle.basis == null) return MoodleLeser.nichtAngemeldet();
    _laufBeginnt = true;
    const ohne = 'Kein Lauf begonnen; lesende Zusatzadressen bleiben gesperrt.';
    try {
      final LaufBeginn? beginn;
      try {
        beginn = await Future.any<LaufBeginn?>([laufVorbereiten(moodle, cmid), kontext.ende.then((_) => null)]);
      } on LaufFehler catch (x) {
        protokoll.eintrag(Art.info, '${plugin.aufrufer}: Kein Lauf begonnen (${x.grund})');
        return pluginFehler(HttpStatus.badGateway, '${x.grund} $ohne');
      } on AntwortZuGross {
        protokoll.eintrag(Art.info, '${plugin.aufrufer}: Kein Lauf begonnen (Teilnehmendenseite zu groß)');
        return pluginFehler(HttpStatus.badGateway, 'Die Teilnehmendenseite des Kurses ist zu groß. $ohne');
      } on AnfrageGesperrt {
        if (kontext.vorbei) return kontext.abgebrochen();
        protokoll.eintrag(Art.info, '${plugin.aufrufer}: Kein Lauf begonnen (Umleitung auf eine gesperrte Adresse)');
        return pluginFehler(
          HttpStatus.badGateway,
          'Moodle hat beim Beginn auf eine Adresse umgeleitet, die moocp dafür nicht liest. $ohne',
        );
      } on MoodleFehler catch (x) {
        if (kontext.vorbei) return kontext.abgebrochen();
        final f = MoodleLeser.moodleFehlerAntwort(x);
        return pluginFehler(f.status, '${f.json['fehler']} $ohne');
      }
      if (beginn == null || kontext.vorbei) return kontext.abgebrochen();
      // Die Namen kommen in die Sperre, bevor das Plugin irgendetwas über den
      // Lauf liest; sie bleiben dort, bis die App endet.
      _leser.pruefung.namenHinzufuegen(plugin.kurzname, beginn.namen, herkunft: Herkunft.teilnehmende(beginn.lauf.kurs));
      _leser.lehrkraftSperren(plugin.kurzname, kontext.kontext, hatWegZurKi: plugin.hatWegZurKi);
      _lauf = beginn.lauf;
      _laufNamenStand = _jetzt();
      final n = beginn.namen.length;
      kontext.protokollzeile(plugin, 'Lauf begonnen, $n ${n == 1 ? 'Name' : 'Namen'} zum Sperren geladen');
      return (status: HttpStatus.ok, json: <String, Object?>{'kurs': beginn.lauf.kurs});
    } finally {
      _laufBeginnt = false;
    }
  }

  /// Lädt in einer Plugin-Sitzung die Teilnehmendennamen eines laufenden Laufs
  /// neu, wenn sie älter als [namenAlter] sind. Liefert null, wenn alles
  /// frisch ist oder das Nachladen gelang; sonst die Fehlerantwort.
  Future<PluginAntwort?> _namenAuffrischen(
    PluginInfo plugin,
    PluginKontext kontext,
    Lauf lauf,
  ) {
    if (kontext.art != KontextArt.sitzung) return Future.value(null);
    final stand = _laufNamenStand;
    if (stand != null && _jetzt().difference(stand) < namenAlter) return Future.value(null);
    final aktiv = _laufNamenAuffrischen;
    if (aktiv != null) return aktiv;
    final zukunft = () async {
      final moodle = kontext.kontext.moodle;
      final protokoll = kontext.kontext.protokoll;
      const ohne = 'Die Teilnehmendennamen des Laufs ließen sich nicht neu laden; Lesen über Zusatzadressen bleibt gesperrt.';
      final List<String>? namen;
      try {
        namen = await Future.any<List<String>?>([
          laufTeilnehmendeLaden(moodle, lauf.kurs),
          kontext.ende.then((_) => null),
          lauf.ende.then((_) => null),
        ]);
      } on LaufFehler catch (x) {
        protokoll.eintrag(Art.info, '${plugin.aufrufer}: Teilnehmendennamen des Laufs nicht neu geladen (${x.grund})');
        return pluginFehler(HttpStatus.badGateway, '${x.grund} $ohne');
      } on AntwortZuGross {
        protokoll.eintrag(Art.info, '${plugin.aufrufer}: Teilnehmendennamen des Laufs nicht neu geladen (Teilnehmendenseite zu groß)');
        return pluginFehler(HttpStatus.badGateway, 'Die Teilnehmendenseite des Kurses ist zu groß. $ohne');
      } on AnfrageGesperrt {
        if (kontext.vorbei) return kontext.abgebrochen();
        protokoll.eintrag(Art.info, '${plugin.aufrufer}: Teilnehmendennamen des Laufs nicht neu geladen (Umleitung auf eine gesperrte Adresse)');
        return pluginFehler(
          HttpStatus.badGateway,
          'Moodle hat beim Nachladen auf eine Adresse umgeleitet, die moocp dafür nicht liest. $ohne',
        );
      } on MoodleFehler catch (x) {
        if (kontext.vorbei) return kontext.abgebrochen();
        final f = MoodleLeser.moodleFehlerAntwort(x);
        return pluginFehler(f.status, '${f.json['fehler']} $ohne');
      } finally {
        _laufNamenAuffrischen = null;
      }
      if (kontext.vorbei) return kontext.abgebrochen();
      if (lauf.vorbei || namen == null) {
        return pluginFehler(HttpStatus.conflict, 'Abgebrochen: Der Lauf ist beendet; was danach kam, geht nicht hinaus.');
      }
      _leser.pruefung.namenHinzufuegen(plugin.kurzname, namen, herkunft: Herkunft.teilnehmende(lauf.kurs));
      _leser.lehrkraftSperren(plugin.kurzname, kontext.kontext, hatWegZurKi: plugin.hatWegZurKi);
      _laufNamenStand = _jetzt();
      final n = namen.length;
      kontext.protokollzeile(plugin, 'Lauf: $n ${n == 1 ? 'Name' : 'Namen'} zum Sperren neu geladen');
      return null;
    }();
    _laufNamenAuffrischen = zukunft;
    return zukunft;
  }

  /// `POST /v1/moodle/lauf/beenden` `{}`: beendet den Lauf dieses Kontexts.
  PluginAntwort beenden(PluginInfo plugin, PluginKontext kontext) {
    final lauf = laufend;
    if (lauf == null) return pluginFehler(HttpStatus.conflict, 'In ${kontext.art.dativ} läuft kein Lauf.');
    lauf.beenden();
    kontext.protokollzeile(plugin, 'Lauf beendet');
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/moodle/zusatz/lesen` `{"pfad": "/…?…"}`: liest eine
  /// Zusatzadresse dieses Plugins mit der Art „lesen“.
  Future<PluginAntwort> zusatzLesen(
    PluginInfo plugin,
    PluginKontext kontext,
    Map<String, Object?> daten,
  ) async {
    final adresse = _leser.adressePruefen(plugin, kontext, daten);
    if (adresse case final PluginAntwort fehler) return fehler;
    final uri = adresse as Uri;
    final protokoll = kontext.kontext.protokoll;
    final lauf = laufend;
    if (plugin.hatWegZurKi && lauf == null) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Lesen über eine Zusatzadresse außerhalb eines Laufs abgewiesen: GET ${skriptAdresse(uri)}',
      );
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: Über eine Zusatzadresse liest ein Plugin nur in einem Lauf ($pfadLaufBeginnen mit der Nummer '
        'der Aktivität). Erst dann kennt moocp den Kurs und hat die Namen seiner Teilnehmenden für die letzte '
        'Sperre geladen.',
      );
    }
    if (zusatzadresseFuer(plugin.zusatzadressen, uri, ZugriffsArt.lesen) == null) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Gesperrt: GET ${plugin.hatWegZurKi ? skriptAdresse(uri) : sichererPfadImProtokoll(uri)} '
        '(keine Zusatzadresse „lesen“ dieses Plugins)',
      );
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: ${uri.path} ist keine Zusatzadresse dieses Plugins mit der Art „lesen“. Seiten, die die '
        'Positivliste von moocp erlaubt, liest ein Plugin über $pfadMoodleLesen.',
      );
    }
    final wirksamerLauf = plugin.hatWegZurKi ? lauf : null;
    if (wirksamerLauf != null) {
      final frischFehler = await _namenAuffrischen(plugin, kontext, wirksamerLauf);
      if (frischFehler != null) return frischFehler;
    }
    final moodle = kontext.kontext.moodle;
    try {
      final r = await Future.any<Antwort?>([
        moodle.lesenAls(
          ZusatzLeser(
            moodle,
            plugin.aufrufer,
            plugin.zusatzadressen,
            lauf: wirksamerLauf,
            ohneWegZurKi: !plugin.hatWegZurKi,
          ),
          uri,
          hoechstens: textHoechstens,
        ),
        kontext.ende.then((_) => null),
        if (wirksamerLauf != null) wirksamerLauf.ende.then((_) => null),
      ]);
      if (kontext.vorbei) return kontext.abgebrochen();
      if ((wirksamerLauf?.vorbei ?? false) || r == null) {
        return pluginFehler(HttpStatus.conflict, 'Abgebrochen: Der Lauf ist beendet; was danach kam, geht nicht hinaus.');
      }
      return await _leser.seiteFuerPlugin(plugin, kontext, r, zusatzadresse: true);
    } on AntwortZuGross catch (x) {
      if (kontext.vorbei) return kontext.abgebrochen();
      return pluginFehler(
        HttpStatus.requestEntityTooLarge,
        '${x.meldung} Größere Inhalte einer Zusatzadresse lädt ein Plugin '
        '${wirksamerLauf != null ? 'im Lauf ' : ''}über $pfadZusatzDatei.',
      );
    } on MoodleFehler catch (x) {
      return kontext.vorbei ? kontext.abgebrochen() : MoodleLeser.moodleFehlerAntwort(x);
    }
  }

  /// `POST /v1/moodle/zusatz/datei` `{"pfad": "/…?…"}`: lädt eine Datei über
  /// eine Zusatzadresse dieses Plugins mit der Art „lesen“ herunter.
  ///
  /// The file never lands in the working folder and is stored under a
  /// running number. So a name behind the script name (the file name of a
  /// submission) does not block the download (E36), and every log line and
  /// message here shows the path only up to the script name.
  Future<PluginAntwort> zusatzDatei(
    PluginInfo plugin,
    PluginKontext kontext,
    Map<String, Object?> daten,
  ) async {
    final adresse = _leser.adressePruefen(plugin, kontext, daten, safePathOnly: true);
    if (adresse case final PluginAntwort fehler) return fehler;
    final uri = adresse as Uri;
    final protokoll = kontext.kontext.protokoll;
    final lauf = laufend;
    if (plugin.hatWegZurKi && lauf == null) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Herunterladen über eine Zusatzadresse außerhalb eines Laufs abgewiesen: '
        'GET ${safeAddressForLog(uri)}',
      );
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: Über eine Zusatzadresse lädt ein Plugin nur in einem Lauf herunter ($pfadLaufBeginnen mit der '
        'Nummer der Aktivität). Erst dann kennt moocp den Kurs und hat die Namen seiner Teilnehmenden für die '
        'Datenschutzprüfung geladen.',
      );
    }
    if (zusatzadresseFuer(plugin.zusatzadressen, uri, ZugriffsArt.lesen) == null) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Gesperrt: '
        'GET ${plugin.hatWegZurKi ? safeAddressForLog(uri) : sichererPfadImProtokoll(uri)} '
        '(keine Zusatzadresse „lesen“ dieses Plugins)',
      );
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: ${sichererPfadImProtokoll(uri)} ist keine Zusatzadresse dieses Plugins mit der Art „lesen“. Dateien, die die '
        'Positivliste von moocp erlaubt, lädt ein Plugin über $pfadMoodleDatei.',
      );
    }
    final downloads = _downloads;
    if (downloads == null) {
      return pluginFehler(HttpStatus.serviceUnavailable, 'moocp hat hier keinen Ordner für Downloads von Plugins.');
    }
    final wirksamerLauf = plugin.hatWegZurKi ? lauf : null;
    if (wirksamerLauf != null) {
      final frischFehler = await _namenAuffrischen(plugin, kontext, wirksamerLauf);
      if (frischFehler != null) return frischFehler;
    }
    final File ziel;
    try {
      ziel = downloads.neueDatei(plugin.kurzname, kontext.profil, uri);
    } on FileSystemException catch (x) {
      return pluginFehler(
        HttpStatus.internalServerError,
        'Der Ordner für Downloads ließ sich nicht anlegen (${x.runtimeType}).',
      );
    } on PrivaterOrdnerFehler {
      return pluginFehler(
        HttpStatus.internalServerError,
        'Der Ordner für Downloads ist nicht privat; moocp schreibt dort nichts.',
      );
    }
    if (wirksamerLauf != null) {
      wirksamerLauf.dateiMerken(ziel);
    } else {
      _dateiOhneLaufMerken(ziel, kontext);
    }
    final moodle = kontext.kontext.moodle;
    final laden = moodle.herunterladenAls(
      ZusatzLeser(
        moodle,
        plugin.aufrufer,
        plugin.zusatzadressen,
        lauf: wirksamerLauf,
        ohneWegZurKi: !plugin.hatWegZurKi,
        safePathOnly: true,
      ),
      uri,
      ziel,
      abbruch: wirksamerLauf != null ? Future.any([kontext.ende, wirksamerLauf.ende]) : kontext.ende,
      groesseNoetig: false,
      umleitungenFolgen: true,
    );
    unawaited(
      laden.then(
        (_) async {
          if ((wirksamerLauf?.vorbei ?? false) || kontext.vorbei) {
            await ziel.delete().then((_) {}, onError: (Object _) {});
          }
        },
        onError: (Object _) {},
      ),
    );
    try {
      final bytes = await Future.any<int?>([
        laden,
        kontext.ende.then((_) => null),
        if (wirksamerLauf != null) wirksamerLauf.ende.then((_) => null),
      ]);
      if (kontext.vorbei) return kontext.abgebrochen();
      if ((wirksamerLauf?.vorbei ?? false) || bytes == null) {
        return pluginFehler(HttpStatus.conflict, 'Abgebrochen: Der Lauf ist beendet; die Datei ist gelöscht.');
      }
      return (status: HttpStatus.ok, json: {'datei': ziel.path, 'bytes': bytes});
    } on DownloadZuGross {
      if (kontext.vorbei) return kontext.abgebrochen();
      return pluginFehler(
        HttpStatus.requestEntityTooLarge,
        'Die Datei ist größer als ${archivGrenzeStandard ~/ (1024 * 1024)} MB; nicht heruntergeladen.',
      );
    } on MoodleFehler catch (x) {
      if (kontext.vorbei) return kontext.abgebrochen();
      if (wirksamerLauf?.vorbei ?? false) {
        return pluginFehler(HttpStatus.conflict, 'Abgebrochen: Der Lauf ist beendet; keine Datei geladen.');
      }
      return MoodleLeser.moodleFehlerAntwort(x);
    }
  }
}
