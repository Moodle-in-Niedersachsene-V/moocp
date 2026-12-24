// Adressen, die aus einer Antwort von Moodle GELESEN werden (E40, #322): Links
// im Export einer Frage oder Kategorie, Dateien im Dateimanager, Bilder und
// Links im Text eines Editorfelds, die CLAUDE.md eines Kurses und die Dateien
// im Ziel einer Wiederherstellung. Jede solche Adresse wird über die Instanz
// auf einen Moodle-Pfad abgebildet, bevor sie gelesen wird; eine fremde wird
// gesperrt oder ausgelassen, nie von der eigenen Instanz gelesen.
//
// Der Zugang schreibt jeden Aufruf von `lesen` als ganze Adresse mit.
// Beim Kategorieexport prüft er danach die produktive GET-Positivliste.
//
// Formen einer Adresse (P ein Moodle-Pfad, B der Basispfad): A ganze Adresse,
// W ab der Wurzel des Rechners mit Basispfad, F ab der Wurzel ohne Basispfad,
// R relativ zur Seite der Antwort, R.. mit Punktsegment, G ohne Schema
// (`//moodle.example`), H ohne Schema auf anderem Rechner, X anderer Rechner,
// S Nachbarordner `/schule2`, O ganze Adresse des Rechners ohne Basispfad,
// dazu Schema groß, Port, Standardport, Schema falsch, Benutzerkennung und
// Anker. Auf der Wurzel sind F und W dieselbe Zeichenfolge, O und A ebenso,
// und S ist ein gewöhnlicher Pfad der Instanz.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/formular_lesen.dart';
import 'package:moocp/moodle/formular_schreiben.dart' show linkPfad;
import 'package:moocp/moodle/fragen.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/kurs.dart';
import 'package:moocp/moodle/kurshinweise.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sicherung.dart';
import 'package:moocp/moodle/sicherung_loeschen.dart';
import 'package:moocp/moodle/sicherung_regeln.dart' show SicherungStand;
import 'package:moocp/moodle/wiederherstellung_anhaenge.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/basispfad.dart';
import 'hilfen/nur_code.dart';

final _gesperrt = throwsA(isA<AnfrageGesperrt>());

String _sha(String inhalt) => sha1.convert(utf8.encode(inhalt)).toString();

/// Eine Antwort der Instanz [i] auf den Moodle-Pfad [pfad]; sie kennt ihre
/// Instanz, sonst wäre jede Adresse darin fremd und jeder Test aus dem
/// falschen Grund grün oder rot.
Antwort _antwort(Instanzadresse i, String pfad, String inhalt, {int status = 200}) => Antwort(
    status, Uri.tryParse(i.absolut(pfad)) ?? i.wurzel, Uint8List.fromList(utf8.encode(inhalt)), 'text/html',
    pfad: pfad, instanz: i);

/// Ein Zugang, der Seiten aus [seiten] liefert (Moodle-Pfad samt Query ->
/// Inhalt, sonst 404) und jede Anfrage als ganze Adresse mitschreibt. Er
/// prüft auf Wunsch die GET-Positivliste des produktiven Zugangs.
class _Zugang extends MoodleZugang {
  _Zugang(this._i, this.seiten, {this.kurszustand, this.umleitungen = const {}, this.pruefeGetListe = false})
      : super(Protokoll());

  final Instanzadresse _i;
  final Map<String, String> seiten;
  final bool pruefeGetListe;

  /// Bei POST der rohe Location-Kopf eines 302, bei GET der Moodle-Pfad des
  /// Umleitungsziels, dem lesen folgt.
  final Map<String, String> umleitungen;
  final Map<String, Object?>? kurszustand;

  /// Die ganzen Adressen, die an lesen übergeben wurden, auch bei einer Sperre.
  final gelesen = <String>[];

  /// Die ganzen Adressen der POST-Anfragen.
  final gesendet = <String>[];

  @override
  Instanzadresse? get instanz => _i;

  @override
  Uri? get basis => _i.wurzel;

  @override
  Future<String> sesskey() async => 'sk';

  Antwort _seite(String pfadMitQuery) {
    final adresse = _i.absolut(pfadMitQuery);
    final pfad = _i.relativ(adresse);
    final inhalt = pfad == null ? null : seiten[pfad];
    return inhalt == null
        ? _antwort(_i, pfad ?? '/', 'nicht gefunden', status: 404)
        : _antwort(_i, pfad!, inhalt);
  }

  @override
  Future<Antwort> lesen(String pfadMitQuery, {Future<void>? abbruch}) async {
    final adresse = _i.absolut(pfadMitQuery);
    gelesen.add(adresse);
    if (pruefeGetListe) {
      final pfad = _i.relativ(adresse);
      if (pfad == null || !erlaubt('GET', Uri.parse(pfad))) {
        throw AnfrageGesperrt('GET für den Export nicht zugelassen');
      }
    }
    final ziel = umleitungen[pfadMitQuery];
    if (ziel != null) return lesen(ziel, abbruch: abbruch);
    return _seite(pfadMitQuery);
  }

  @override
  Future<Antwort> senden(String pfad, Felder formular, {Set<String>? aendert, bool nurNachladen = false}) async {
    gesendet.add(_i.absolut(pfad));
    final moodlePfad = _i.relativ(_i.absolut(pfad));
    final ort = umleitungen[moodlePfad];
    if (ort != null) {
      return Antwort(302, Uri.parse(_i.absolut(pfad)), Uint8List(0), null, ort: ort, pfad: moodlePfad, instanz: _i);
    }
    return _seite(pfad);
  }

  @override
  Future<Object?> dienst(String name, Map<String, Object?> args, {Future<void>? abbruch}) async {
    if (name == 'core_courseformat_get_state' && kurszustand != null) return kurszustand;
    throw MoodleFehler('Unerwarteter Dienst im Test: $name');
  }
}

// ---------------------------------------------------------------------------
// Seiten

const _archivName = 'ZZ-sicherung.mbz';
const _archivPfad = '/pluginfile.php/77/user/backup/$_archivName?forcedownload=1';
const _sicherungsSeite = '/backup/restorefile.php?contextid=55';

class _SicherungsZugang extends _Zugang {
  _SicherungsZugang(Instanzadresse i, String html) : super(i, {_sicherungsSeite: html});

  @override
  Future<Object?> dienst(String name, Map<String, Object?> args, {Future<void>? abbruch}) async {
    if (name == 'core_backup_get_async_backup_progress') {
      return {'backupid': 'zz', 'progress': 1, 'status': 1000};
    }
    return super.dienst(name, args, abbruch: abbruch);
  }

  @override
  Future<int> herunterladen(String pfadMitQuery, File ziel, {int? maxBytes}) async {
    gelesen.add(_i.absolut(pfadMitQuery));
    if (pfadMitQuery != _archivPfad) throw MoodleFehler('Unbekannter Archivpfad im Test');
    final beschreibung = utf8.encode('<moodle_backup><information><format>moodle2</format>'
        '<type>activity</type></information></moodle_backup>');
    final archiv = Archive()..addFile(ArchiveFile.bytes('moodle_backup.xml', beschreibung));
    final bytes = const GZipEncoder().encodeBytes(TarEncoder().encodeBytes(archiv));
    await ziel.writeAsBytes(bytes);
    return bytes.length;
  }
}

const _sammlung = 3;
const _frage = 9;
const _kategorie = '11,22';

/// P der Formentabelle: der Download eines Exports.
const _export = '/pluginfile.php/5/question/export/9/export.xml?x=1';

/// R gegen die Seite der Exportantwort aufgelöst.
const _exportR = '/question/bank/exportquestions/export.xml?x=1';
const _exportRoh = 'export.xml?x=1';

/// R und R.. so, wie die Fundstellen der Exporte sie wählen: mit
/// `pluginfile.php` im Pfad. R bleibt ohne Punktsegment unter dem Ordner der
/// Antwortseite und ergibt dort einen Pfad der Instanz. R.. ist die Form, mit
/// der eine Seite unter `/question/bank/<Ordner>/` den Download wirklich
/// erreichte; nach RFC 3986 aufgelöst wäre das genau [_export] (unter einem
/// Basispfad darunter), gesperrt wird sie wegen des Punktsegments.
const _exportRPlugin = '/question/bank/exportquestions/pluginfile.php/5/question/export/9/export.xml?x=1';
const _exportRPluginRoh = 'pluginfile.php/5/question/export/9/export.xml?x=1';
const _exportRPunkte = '../../../pluginfile.php/5/question/export/9/export.xml?x=1';
const _exportSeite = '/question/bank/exportquestions/export.php?cmid=$_sammlung';
const _exportZiel = '/question/bank/exportquestions/export.php';
const _exportone = '/question/bank/exporttoxml/exportone.php?id=$_frage&cmid=$_sammlung&sesskey=sk';
const _xml = '<?xml version="1.0" encoding="UTF-8"?>\n<quiz></quiz>\n';

/// Die Seite mit dem Download-Link [link], wie Moodle sie nach dem Export zeigt.
String _downloadSeite(String link) => '<div role="main"><a href="$link">Herunterladen</a></div>';

/// Ein Zugang für den Export einer Kategorie, dessen Antwort [link] nennt.
_Zugang _exportZugang(Instanzadresse i, String link) => _Zugang(i, {
      _exportSeite: '<form class="mform"><input type="hidden" name="sesskey" value="sk">'
          '<input type="hidden" name="category" value=""></form>',
      _exportZiel: _downloadSeite(link),
      _export: _xml,
    }, pruefeGetListe: true);

final _frageSeite = Formularziel.frage(_sammlung, _frage).adresse;

/// Ein Zugang für den Einzelexport einer Frage, dessen Antwort [link] nennt.
_Zugang _einzelZugang(Instanzadresse i, String link) => _Zugang(i, {
      _frageSeite: '<form class="mform"><input type="hidden" name="qtype" value="multichoice">'
          '<input type="hidden" name="name" value="ZZ Frage">'
          '<textarea name="questiontext[text]">Frage?</textarea></form>',
      _exportone: _downloadSeite(link),
      _export: _xml,
    });

const _cm = 7;
final _cmSeite = Formularziel.aktivitaet(_cm).adresse;
const _ajax = '/repository/draftfiles_ajax.php?action=list';

/// Eine Datei im Dateimanager, wie Moodle sie in der Liste führt.
Map<String, Object?> _datei(String name, String url, {String ordner = '/'}) =>
    {'filename': name, 'filepath': ordner, 'size': 9, 'type': 'file', 'mimetype': 'text/plain', 'url': url};

const Map<String, Object?> _unterordner = {'filename': 'sub', 'filepath': '/', 'type': 'folder'};

/// Das Bearbeitungsformular eines Verzeichnisses mit dem Dateimanager `files`
/// und der Liste [liste] seiner obersten Ebene; dazu [text] im Feld
/// `intro[text]`.
String _formularSeite(List<Map<String, Object?>> liste, {String text = ''}) =>
    '<form class="mform"><input type="hidden" name="sesskey" value="sk">'
    '<input type="hidden" name="course" value="12"><input type="hidden" name="modulename" value="folder">'
    '<input type="hidden" name="name" value="ZZ Verzeichnis">'
    '<textarea name="intro[text]">${const HtmlEscape(HtmlEscapeMode.element).convert(text)}</textarea>'
    '<input type="hidden" id="id_files" name="files" value="77"></form>'
    '<script>M.form_filemanager.init(Y, ${jsonEncode({
          'target': 'id_files',
          'itemid': 77,
          'client_id': 'c1',
          'list': liste
        })});</script>';

/// Die Antwort von draftfiles_ajax.php für einen Unterordner.
String _ordnerListe(List<Map<String, Object?>> liste) => jsonEncode({'list': liste});

const _dateiA = '/pluginfile.php/7/mod_folder/content/0/a.txt';
const _dateiB = '/pluginfile.php/7/mod_folder/content/0/sub/b.txt';
const _dateiFremd = '/pluginfile.php/7/mod_folder/content/0/fremd.txt';
const _dateiGut = '/pluginfile.php/7/mod_folder/content/0/gut.txt';
const _dateiSubFremd = '/pluginfile.php/7/mod_folder/content/0/sub/fremd.txt';
const _dateiSubGut = '/pluginfile.php/7/mod_folder/content/0/sub/gut.txt';

/// Jede Datei des Verzeichnisses ist auch unter ihrem Moodle-Pfad zu haben:
/// Wird eine fremde Adresse fälschlich auf die eigene Instanz umgedeutet, liest
/// der Test sie dort und sieht es.
const Map<String, String> _verzeichnisDateien = {
  _dateiA: 'Inhalt a',
  _dateiB: 'Inhalt b',
  _dateiFremd: 'Inhalt fremd',
  _dateiGut: 'Inhalt gut',
  _dateiSubFremd: 'Inhalt sub fremd',
  _dateiSubGut: 'Inhalt sub gut',
};

const _bild = '/pluginfile.php/7/mod_folder/intro/bild.png';
const _blatt = '/pluginfile.php/7/mod_folder/intro/blatt.pdf';

const _claudeCm = 1;
final _claudeSeite = Formularziel.aktivitaet(_claudeCm).adresse;
const _claude = '/pluginfile.php/30/mod_folder/content/0/CLAUDE.md';
const _konvention = 'Arbeitsblätter heißen AB-<Nr>.';

/// Kurs 12 mit dem Verzeichnis CLAUDE im Abschnitt „Allgemeines".
const Map<String, Object?> _kurszustand = {
  'course': {
    'id': 12,
    'sectionlist': [100]
  },
  'section': [
    {
      'id': '100',
      'number': 0,
      'title': 'Allgemeines',
      'visible': true,
      'cmlist': ['$_claudeCm']
    },
  ],
  'cm': [
    {
      'id': '$_claudeCm',
      'name': 'CLAUDE',
      'module': 'folder',
      'modname': 'Verzeichnis',
      'visible': true,
      'stealth': false,
      'hascmrestrictions': false,
      'sectionid': '100',
      'indent': 0,
    },
  ],
};

/// Ein Zugang für Kurs 12, dessen CLAUDE-Verzeichnis die CLAUDE.md unter [url] führt.
_Zugang _claudeZugang(Instanzadresse i, String url) => _Zugang(i, {
      _claudeSeite: _formularSeite([
        {
          'filename': claudeDateiname,
          'filepath': '/',
          'size': _konvention.length,
          'mimetype': 'text/markdown',
          'url': url,
        }
      ]),
      _claude: _konvention,
    }, kurszustand: _kurszustand);

const _zielCm = 2;
final _zielSeite = Formularziel.aktivitaet(_zielCm).adresse;
const _zFremd = '/pluginfile.php/40/mod_folder/content/0/fremd.pdf';
const _zGut = '/pluginfile.php/40/mod_folder/content/0/gut.pdf';
const _zSubFremd = '/pluginfile.php/40/mod_folder/content/0/sub/fremd.pdf';
const _zSubGut = '/pluginfile.php/40/mod_folder/content/0/sub/gut.pdf';
const Map<String, String> _zielDateien = {
  _zFremd: 'Ziel fremd',
  _zGut: 'Ziel gut',
  _zSubFremd: 'Ziel sub fremd',
  _zSubGut: 'Ziel sub gut',
};

/// Das Formular im Ziel einer Wiederherstellung, wie zielAufnahmeLesen es liest.
String _zielFormular(List<Map<String, Object?>> liste) =>
    '<form class="mform"><input type="hidden" name="sesskey" value="sk">'
    '<input type="hidden" id="id_files" name="files" value="77"></form>'
    '<script>M.form_filemanager.init(Y, ${jsonEncode({
          'target': 'id_files',
          'itemid': 77,
          'client_id': 'c1',
          'list': liste
        })});</script>';

// ---------------------------------------------------------------------------
// Quellcode: jede Lese-Senke der Dateien von PR 2a

/// Die Dateien, deren Adressen aus Antworten in dieser Datei geprüft werden.
const _dateien2a = [
  'fragen.dart',
  'formular_lesen.dart',
  'formular_schreiben.dart',
  'kurshinweise.dart',
  'wiederherstellung_anhaenge.dart',
];

/// Jedes Argument von `.lesen(`, das kein fester Moodle-Pfad ist, mit der Zahl
/// seiner Aufrufe in der Datei und dem Grund, warum es zur Instanz gehört:
/// (Datei, Argument) -> (Anzahl, Grund). Die Anzahl fängt einen weiteren Aufruf
/// mit derselben Argumentform, der sonst unter dem vorhandenen Eintrag
/// verschwände; er braucht eine eigene Prüfung, bevor die Zahl steigt.
final Map<(String, String), ({int anzahl, String grund})> _gepruefteSenken = {
  ('fragen.dart', 'linkPfad(antwort, link)'):
      (anzahl: 1, grund: 'Download-Link aus der Exportantwort, gegen sie abgebildet (Kategorie exportieren)'),
  ('fragen.dart', 'linkPfad(r, link)'): (
    anzahl: 2,
    grund: 'Download-Link aus der Antwort des Einzelexports, gegen sie abgebildet (frage.xml, frageExport)'
  ),
  ('formular_lesen.dart', 'linkPfad(antwortDerListe, url)'):
      (anzahl: 1, grund: 'url aus der Dateiliste des Dateimanagers, gegen die Antwort der Liste abgebildet'),
  ('formular_lesen.dart', 'e.value.pfad'):
      (anzahl: 1, grund: 'Moodle-Pfad, den die Erkennung im Text des Editorfelds über die Instanz gebildet hat'),
  ('formular_lesen.dart', 'ziel.adresse'):
      (anzahl: 1, grund: 'Moodle-Pfad aus dem Ziel des Auftrags (Formularziel)'),
  ('formular_schreiben.dart', 'adresse'):
      (anzahl: 1, grund: 'Moodle-Pfad, den der Aufrufer an formularHolen übergibt'),
  ('kurshinweise.dart', 'linkPfad(antwort, d.url)'):
      (anzahl: 1, grund: 'url der CLAUDE.md aus der Dateiliste, gegen die Formularantwort abgebildet'),
  ('wiederherstellung_anhaenge.dart', 'url.pfad'): (
    anzahl: 1,
    grund: 'Datei eines Unterordners, nach linkPfad gegen die Antwort der Liste auf den Moodle-Pfad gebracht'
  ),
  ('wiederherstellung_anhaenge.dart', 'v.pfad'): (
    anzahl: 1,
    grund: 'urls der Wurzelliste nach linkPfad; Verweise im freien HTML der Felder nur, wenn '
        'Instanzadresse.relativImInhalt sie der Instanz zuordnet (verweiseAus, #349)'
  ),
};

/// Je `.lesen(` im Code von [quelltext] (ohne Kommentare und Zeichenketten,
/// [nurCode]) der erste Positionsparameter, wie er im Quelltext steht, mit
/// zusammengezogenem Leerraum, und seine Zeile. Ohne Positionsparameter (kein
/// Argument oder nur benannte) kein Eintrag.
List<({int zeile, String argument})> _leseAufrufe(String quelltext) => [
      for (final a in aufrufe(quelltext, RegExp(r'\.lesen\(')))
        if (a.argumente.isNotEmpty && !RegExp(r'^[A-Za-z_]\w*\s*:').hasMatch(a.argumente.first.text))
          (zeile: a.zeile, argument: a.argumente.first.text),
    ];

/// Ein fester Moodle-Pfad: eine Zeichenkette, die mit „/" beginnt.
bool _fest(String argument) => argument.startsWith("'/") || argument.startsWith('"/');

void main() {
  for (final b in basispfade) {
    group(unterBasispfad(b), () {
      final i = instanzUnter(b);

      group('Sicherung', () {
        Future<(Vorgaenge, Vorgang)> vorgang(SicherungStand stand) async {
          final ordner = Directory.systemTemp.createTempSync('moocp_322_');
          addTearDown(() => ordner.deleteSync(recursive: true));
          final vorgaenge = Vorgaenge(ordner.path);
          final v = await vorgaenge.neu(kurs: 12, cmid: 5, datei: 'lokal.mbz');
          await vorgaenge.aktualisieren(v, stand: stand, backupid: 'zz', kontext: 55, dateiname: _archivName);
          return (vorgaenge, v);
        }

        final fremdeZiele = ['https://fremd.example$b', if (b.isNotEmpty) '/andere'];

        test('Fremder Archivlink mit erwartetem Namen löst keinen Download aus', () async {
          for (final basis in fremdeZiele) {
            final (vorgaenge, v) = await vorgang(SicherungStand.laufend);
            final moodle = _SicherungsZugang(i, _downloadSeite('$basis$_archivPfad'));
            try {
              await sicherungStatus(moodle, vorgaenge, id: v.id);
            } on AnfrageGesperrt {
              // Auch eine ausdrückliche Sperre darf den Dateiabruf nicht erreichen.
            }
            expect(moodle.gelesen, [i.absolut(_sicherungsSeite)], reason: basis);
            expect(File(p.join(vorgaenge.ordner, v.datei)).existsSync(), isFalse, reason: basis);
          }
        });

        test('Eigener Archivlink lädt die erwartete Sicherung samt Query', () async {
          final (vorgaenge, v) = await vorgang(SicherungStand.laufend);
          final moodle = _SicherungsZugang(i, _downloadSeite(i.absolut(_archivPfad)));
          await sicherungStatus(moodle, vorgaenge, id: v.id);
          expect(moodle.gelesen, [i.absolut(_sicherungsSeite), i.absolut(_archivPfad)]);
          expect((await vorgaenge.finde(v.id))!.verified, isTrue);
        });

        test('Sicherungsbereich übernimmt nur Dateinamen und Benutzerkontext eigener Links', () async {
          for (final basis in fremdeZiele) {
            final (vorgaenge, v) = await vorgang(SicherungStand.fertig);
            final moodle = _SicherungsZugang(i,
                '<a href="${i.absolut(_archivPfad)}">eigene Sicherung</a>'
                '<a href="$basis/pluginfile.php/77/user/backup/fremd.mbz?forcedownload=1">fremde Datei</a>'
                '<a href="$basis/pluginfile.php/99/user/backup/andere.mbz?forcedownload=1">fremder Kontext</a>');
            final freigaben = Freigaben(Protokoll());
            final punkte = <String>[];
            freigaben.addListener(() {
              final anfrage = freigaben.aktuell;
              if (anfrage == null) return;
              punkte.addAll(anfrage.punkte);
              freigaben.entscheiden(true);
            });
            // Für den Dateimanager gibt es im Doppel keine Seite. Sein GET zeigt,
            // welchen Benutzerkontext das Lesen des Bereichs ergeben hat.
            await expectLater(sicherungLoeschen(moodle, freigaben, vorgaenge, id: v.id, name: _archivName),
                throwsA(isA<MoodleFehler>()), reason: basis);
            expect(punkte, contains('Der Bereich enthält danach keine Datei mehr.'), reason: basis);
            expect(moodle.gelesen, [
              i.absolut(_sicherungsSeite),
              i.absolut(_sicherungsSeite),
              i.absolut(dateimanagerAdresse(kontext: 55, benutzerKontext: 77)),
            ], reason: basis);
            expect(moodle.gesendet, isEmpty, reason: basis);
          }
        });
      });

      group('linkPfad', () {
        final r = _antwort(i, _exportZiel, '');
        final f = adressformen(b, _export);

        test('A, W, G, Schema groß, Standardport und Anker geben den Moodle-Pfad', () {
          for (final form in ['A', 'W', 'G', 'Schema groß', 'Standardport', 'Anker']) {
            expect(linkPfad(r, f[form]!), _export, reason: form);
          }
        });

        test('R gibt den Pfad gegen die Seite der Antwort, R.. wird gesperrt', () {
          expect(linkPfad(r, _exportRoh), _exportR, reason: 'R');
          expect(() => linkPfad(r, '../export.xml'), _gesperrt, reason: 'R..');
        });

        test('Fremdes wird gesperrt: X, H, Port, Schema, Benutzerkennung, unter /schule auch F und S', () {
          for (final form in fremdeFormen(b)) {
            expect(() => linkPfad(r, f[form]!), _gesperrt, reason: form);
          }
          if (b.isEmpty) {
            // Auf der Wurzel ist F die Form W, O die Form A und S ein gewöhnlicher
            // Pfad der Instanz.
            expect(linkPfad(r, f['F']!), _export, reason: 'F');
            expect(linkPfad(r, f['O']!), _export, reason: 'O');
            expect(linkPfad(r, f['S']!), '/schule2$_export', reason: 'S');
          }
        });

        test('Prozentkodierung: gültige bleibt, ungültige und kodierte Punktsegmente werden gesperrt', () {
          const gueltig = '/pluginfile.php/5/mod_page/content/1/ein%20bild.png';
          expect(linkPfad(r, '$b$gueltig'), gueltig, reason: 'gültig');
          for (final roh in [
            '$b/pluginfile.php/5/mod_page/content/1/x%zz',
            '$b/pluginfile.php/5/mod_page/content/%2e%2e/1/x.png',
            '$b/pluginfile.php/5/mod_page/content/%252e%252e/1/x.png',
          ]) {
            expect(() => linkPfad(r, roh), _gesperrt, reason: roh);
          }
        });

        test('leere Adresse wird gesperrt', () {
          for (final roh in ['', '   ']) {
            expect(() => linkPfad(r, roh), _gesperrt, reason: '„$roh"');
          }
        });

        test('die Meldung nennt weder Pfad noch Werte (E11)', () {
          final roh = 'https://fremd.example$b/pluginfile.php/5/geheim/export.xml?token=wert123';
          try {
            linkPfad(r, roh);
            fail('nicht gesperrt');
          } on AnfrageGesperrt catch (x) {
            expect(x.meldung, startsWith('Gesperrt:'));
            for (final teil in ['fremd.example', 'pluginfile', 'geheim', 'export.xml', 'token', 'wert123']) {
              expect(x.meldung, isNot(contains(teil)), reason: teil);
            }
          }
        });
      });

      group('exportieren', () {
        final f = adressformen(b, _export);
        final kategorie = Kategorie(_kategorie, 'ZZ Kategorie', 1, 0);

        test('Link in A, W, G und R wird als Moodle-Pfad gelesen, nie unter /schule/schule', () async {
          for (final (form, link, pfad) in [
            ('A', f['A']!, _export),
            ('W', f['W']!, _export),
            ('G', f['G']!, _export),
            ('R', _exportRPluginRoh, _exportRPlugin),
          ]) {
            final moodle = _exportZugang(i, link);
            final export = exportieren(moodle, _sammlung, kategorie);
            if (form == 'R') {
              await expectLater(export, _gesperrt, reason: form);
            } else {
              await export;
            }
            expect(moodle.gelesen, [i.absolut(_exportSeite), i.absolut(pfad)], reason: form);
            expect(moodle.gelesen.where((a) => a.contains('/schule/schule')), isEmpty, reason: form);
          }
        });

        test('Link auf /pluginfile.php liefert das exportierte XML', () async {
          final moodle = _exportZugang(i, f['W']!);
          expect(await exportieren(moodle, _sammlung, kategorie), _xml);
          expect(moodle.gelesen, [i.absolut(_exportSeite), i.absolut(_export)]);
        });

        test('fremder Link wird gesperrt, danach wird nichts gelesen', () async {
          for (final form in [...fremdeFormen(b), 'R..']) {
            final moodle = _exportZugang(i, form == 'R..' ? _exportRPunkte : f[form]!);
            await expectLater(exportieren(moodle, _sammlung, kategorie), _gesperrt, reason: form);
            expect(moodle.gelesen, [i.absolut(_exportSeite)], reason: form);
          }
        });

        /// Ein Export, den Moodle mit einer Umleitung auf [ort] beantwortet.
        _Zugang umleitungZugang(String ort) => _Zugang(
            i,
            {
              _exportSeite: '<form class="mform"><input type="hidden" name="sesskey" value="sk">'
                  '<input type="hidden" name="category" value=""></form>',
              _export: _xml,
            },
            umleitungen: {_exportZiel: ort});

        test('Umleitung auf eine pluginfile-Adresse: A und W geben den Moodle-Pfad an lesen', () async {
          for (final (form, ort) in [('A', f['A']!), ('W', f['W']!)]) {
            final moodle = umleitungZugang(ort);
            expect(await exportieren(moodle, _sammlung, kategorie), _xml, reason: form);
            expect(moodle.gelesen, [i.absolut(_exportSeite), i.absolut(_export)], reason: form);
            expect(moodle.gelesen.where((a) => a.contains('/schule/schule')), isEmpty, reason: form);
          }
        });

        test('Umleitung auf einen fremden Rechner: gesperrt, danach wird nichts gelesen', () async {
          final moodle = umleitungZugang(f['X']!);
          // umleitungsziel wirft vor linkPfad: MoodleFehler, nicht AnfrageGesperrt.
          await expectLater(exportieren(moodle, _sammlung, kategorie), throwsA(allOf(
            isNot(isA<AnfrageGesperrt>()),
            isA<MoodleFehler>().having((e) => e.meldung, 'Meldung',
                'Moodle leitet auf eine Adresse außerhalb dieser Moodle-Instanz um; nicht gefolgt.'),
          )));
          expect(moodle.gesendet, [i.absolut(_exportZiel)]);
          expect(moodle.gelesen, [i.absolut(_exportSeite)]);
        });
      });

      group('Einzelexport', () {
        final f = adressformen(b, _export);

        test('Link in A, W und G wird gelesen, frage.xml entsteht', () async {
          for (final form in ['A', 'W', 'G']) {
            final ordner = Directory.systemTemp.createTempSync('moocp_322_');
            addTearDown(() => ordner.deleteSync(recursive: true));
            final moodle = _einzelZugang(i, f[form]!);
            await frageLesen(moodle, ordner.path, sammlung: _sammlung, frage: _frage);
            final xml = File(p.join(ordner.path, Formularziel.frage(_sammlung, _frage).ordnerName, 'frage.xml'));
            expect(xml.existsSync(), isTrue, reason: form);
            expect(xml.readAsStringSync(), _xml, reason: form);
            expect(moodle.gelesen, [i.absolut(_frageSeite), i.absolut(_exportone), i.absolut(_export)],
                reason: form);
          }
        });

        test('fremder Link: Hinweis nennt die Sperre, die Frage wird trotzdem gelesen', () async {
          for (final form in [...fremdeFormen(b), 'R..']) {
            final ordner = Directory.systemTemp.createTempSync('moocp_322_');
            addTearDown(() => ordner.deleteSync(recursive: true));
            final moodle = _einzelZugang(i, form == 'R..' ? _exportRPunkte : f[form]!);
            final text = await frageLesen(moodle, ordner.path, sammlung: _sammlung, frage: _frage);
            expect(text, contains('Gelesen: ZZ Frage'), reason: form);
            expect(text, contains('Einzelexport nicht abgerufen: Gesperrt:'), reason: form);
            final frageOrdner = p.join(ordner.path, Formularziel.frage(_sammlung, _frage).ordnerName);
            expect(Directory(frageOrdner).existsSync(), isTrue, reason: form);
            expect(File(p.join(frageOrdner, 'frage.xml')).existsSync(), isFalse, reason: form);
            expect(moodle.gelesen, [i.absolut(_frageSeite), i.absolut(_exportone)], reason: form);
          }
        });
      });

      group('frageExport', () {
        final f = adressformen(b, _export);

        test('Link in A, W und G wird gelesen', () async {
          for (final form in ['A', 'W', 'G']) {
            final moodle = _einzelZugang(i, f[form]!);
            final e = await frageExport(moodle, _sammlung, _frage);
            expect(e.xml, _xml, reason: form);
            expect(moodle.gelesen, [i.absolut(_exportone), i.absolut(_export)], reason: form);
          }
        });

        test('fremder Link wirft AnfrageGesperrt, kein weiterer Dateiabruf', () async {
          for (final form in [...fremdeFormen(b), 'R..']) {
            final moodle = _einzelZugang(i, form == 'R..' ? _exportRPunkte : f[form]!);
            await expectLater(frageExport(moodle, _sammlung, _frage), _gesperrt, reason: form);
            expect(moodle.gelesen, [i.absolut(_exportone)], reason: form);
          }
        });
      });

      group('Dateibereich', () {
        /// Liest das Verzeichnis [_cm] mit der Wurzelliste [liste] und, wenn
        /// gegeben, der Liste [unter] des Unterordners `sub`.
        Future<(FormularGelesen, _Zugang)> lesen(List<Map<String, Object?>> liste,
            {List<Map<String, Object?>>? unter}) async {
          final ordner = Directory.systemTemp.createTempSync('moocp_322_');
          addTearDown(() => ordner.deleteSync(recursive: true));
          final moodle = _Zugang(i, {
            _cmSeite: _formularSeite(liste),
            if (unter != null) _ajax: _ordnerListe(unter),
            ..._verzeichnisDateien,
          });
          return (await formularLesen(moodle, Formularziel.aktivitaet(_cm), ordner.path), moodle);
        }

        test('Wurzel-Liste: url in A, W und G wird gelesen und liegt in bereiche/', () async {
          final f = adressformen(b, _dateiA);
          for (final form in ['A', 'W', 'G']) {
            final (g, moodle) = await lesen([_datei('a.txt', f[form]!)]);
            final bereich = g.bereiche.single;
            expect(bereich.nichtGelesen, isEmpty, reason: form);
            expect(bereich.dateien.keys, ['/a.txt'], reason: form);
            expect(File(p.join(g.ordner, 'bereiche', 'files', 'a.txt')).readAsStringSync(), 'Inhalt a',
                reason: form);
            expect(moodle.gelesen, [i.absolut(_cmSeite), i.absolut(_dateiA)], reason: form);
          }
        });

        test('Reine Anker lösen keinen zweiten GET auf das Formular aus', () async {
          for (final anker in ['#', '#abschnitt']) {
            final (g, moodle) = await lesen([_datei('a.txt', anker)]);
            expect(moodle.gelesen, [i.absolut(_cmSeite)], reason: anker);
            expect(g.bereiche.single.dateien, isEmpty, reason: anker);
            expect(g.bereiche.single.nichtGelesen.single, startsWith('/a.txt (Gesperrt:'), reason: anker);
            expect(File(p.join(g.ordner, 'bereiche', 'files', 'a.txt')).existsSync(), isFalse, reason: anker);
          }
        });

        test('Dateipfad mit #x lädt die Datei ohne Anker', () async {
          final (g, moodle) = await lesen([_datei('a.txt', '$b$_dateiA#x')]);
          expect(moodle.gelesen, [i.absolut(_cmSeite), i.absolut(_dateiA)]);
          expect(File(p.join(g.ordner, 'bereiche', 'files', 'a.txt')).readAsStringSync(), 'Inhalt a');
        });

        test('Wurzel-Liste: fremde url steht in nichtGelesen, die übrigen Dateien werden gelesen', () async {
          final fremd = adressformen(b, _dateiFremd);
          for (final form in fremdeFormen(b)) {
            final (g, moodle) = await lesen([
              _datei('fremd.txt', fremd[form]!),
              _datei('gut.txt', '$rechner$b$_dateiGut'),
            ]);
            final bereich = g.bereiche.single;
            expect(bereich.nichtGelesen, hasLength(1), reason: form);
            expect(bereich.nichtGelesen.single, startsWith('/fremd.txt (Gesperrt:'), reason: form);
            expect(bereich.dateien.keys, ['/gut.txt'], reason: form);
            expect(moodle.gelesen, [i.absolut(_cmSeite), i.absolut(_dateiGut)], reason: form);
          }
        });

        test('Pfad oder Name aus Moodle mit .. oder /: nicht gespeichert, nichts außerhalb, der Rest wird gelesen', () async {
          final f = adressformen(b, _dateiA), gut = adressformen(b, _dateiGut);
          final (g, moodle) = await lesen([
            _datei('x.txt', f['A']!, ordner: '/../../'),
            _datei('a\\b.txt', f['A']!),
            _datei('..', f['A']!),
            _datei('gut.txt', gut['A']!),
          ]);
          final bereich = g.bereiche.single;
          expect(bereich.dateien.keys, ['/gut.txt']);
          expect(bereich.nichtGelesen, hasLength(3));
          expect(bereich.nichtGelesen.every((e) => e.contains('kein einfacher Dateiname')), isTrue);
          expect(File(p.join(g.ordner, 'x.txt')).existsSync(), isFalse);
          expect(File(p.join(g.ordner, 'bereiche', 'x.txt')).existsSync(), isFalse);
          expect(moodle.gelesen, [i.absolut(_cmSeite), i.absolut(_dateiGut)]);
        });

        test('Unterordner: url in A und W wird gelesen', () async {
          final f = adressformen(b, _dateiB);
          for (final form in ['A', 'W']) {
            final (g, moodle) = await lesen([_unterordner], unter: [_datei('b.txt', f[form]!, ordner: '/sub/')]);
            final bereich = g.bereiche.single;
            expect(bereich.nichtGelesen, isEmpty, reason: form);
            expect(bereich.dateien.keys, ['/sub/b.txt'], reason: form);
            expect(File(p.join(g.ordner, 'bereiche', 'files', 'sub', 'b.txt')).readAsStringSync(), 'Inhalt b',
                reason: form);
            expect(moodle.gelesen, [i.absolut(_cmSeite), i.absolut(_dateiB)], reason: form);
            expect(moodle.gesendet, [i.absolut(_ajax)], reason: form);
          }
        });

        test('Unterordner: seitenrelative url wird gegen die AJAX-Antwort aufgelöst', () async {
          final (g, moodle) = await lesen([_unterordner], unter: [_datei('b.txt', 'b.txt', ordner: '/sub/')]);
          expect(moodle.gesendet, [i.absolut(_ajax)]);
          expect(moodle.gelesen, [i.absolut(_cmSeite), i.absolut('/repository/b.txt')]);
          expect(g.bereiche.single.nichtGelesen, ['/sub/b.txt (HTTP 404)']);
        });

        test('Unterordner: fremde url steht in nichtGelesen, der Lauf geht weiter', () async {
          final fremd = adressformen(b, _dateiSubFremd);
          for (final form in fremdeFormen(b)) {
            final (g, moodle) = await lesen([_unterordner], unter: [
              _datei('fremd.txt', fremd[form]!, ordner: '/sub/'),
              _datei('gut.txt', '$rechner$b$_dateiSubGut', ordner: '/sub/'),
            ]);
            final bereich = g.bereiche.single;
            expect(bereich.nichtGelesen, hasLength(1), reason: form);
            expect(bereich.nichtGelesen.single, startsWith('/sub/fremd.txt (Gesperrt:'), reason: form);
            expect(bereich.dateien.keys, ['/sub/gut.txt'], reason: form);
            expect(moodle.gelesen, [i.absolut(_cmSeite), i.absolut(_dateiSubGut)], reason: form);
          }
        });
      });

      group('Feld-HTML', () {
        /// Liest das Verzeichnis [_cm] mit [text] im Editorfeld.
        Future<(FormularGelesen, _Zugang)> lesen(String text) async {
          final ordner = Directory.systemTemp.createTempSync('moocp_322_');
          addTearDown(() => ordner.deleteSync(recursive: true));
          final moodle = _Zugang(i, {
            _cmSeite: _formularSeite(const [], text: text),
            _bild: 'Bildinhalt',
            _blatt: 'Blattinhalt',
          });
          return (await formularLesen(moodle, Formularziel.aktivitaet(_cm), ordner.path), moodle);
        }

        String text(String bild, String blatt) =>
            '<p><img src="$bild" alt="Skizze" class="img-fluid"> <a href="$blatt">Blatt</a></p>';

        test('Bild und Link in A, W und G werden mit dem Moodle-Pfad gelesen', () async {
          final bild = adressformen(b, _bild), blatt = adressformen(b, _blatt);
          for (final form in ['A', 'W', 'G']) {
            final (g, moodle) = await lesen(text(bild[form]!, blatt[form]!));
            expect(g.fehlend, isEmpty, reason: form);
            expect(g.dateien.map((d) => d.name), ['bild.png', 'blatt.pdf'], reason: form);
            expect(moodle.gelesen, [i.absolut(_cmSeite), i.absolut(_bild), i.absolut(_blatt)], reason: form);
          }
        });

        test('Bild mit ..%2F oder ..%5C im Namen: nichts außerhalb gespeichert, das andere Bild kommt', () async {
          final bild = adressformen(b, _bild);
          for (final name in ['..%2F..%2Fx.png', '..%5C..%5Cx.png']) {
            final boese = adressformen(b, '/pluginfile.php/7/mod_x/content/0/$name');
            final (g, moodle) = await lesen(
                '<p><img src="${boese['A']}" alt="böse" class="img-fluid"><img src="${bild['A']}" alt="gut" class="img-fluid"></p>');
            expect(g.dateien.map((d) => d.name), ['bild.png'], reason: name);
            expect(File(p.join(g.ordner, 'x.png')).existsSync(), isFalse, reason: name);
            expect(File(p.join(g.ordner, '.stand', 'x.png')).existsSync(), isFalse, reason: name);
            expect(moodle.gelesen, [i.absolut(_cmSeite), i.absolut(_bild)], reason: name);
          }
        });

        test('Fremdes wird nicht gesammelt und nie gelesen', () async {
          final bild = adressformen(b, _bild), blatt = adressformen(b, _blatt);
          for (final form in fremdeFormen(b)) {
            final (g, moodle) = await lesen(text(bild[form]!, blatt[form]!));
            expect(g.fehlend, isEmpty, reason: form);
            expect(g.dateien, isEmpty, reason: form);
            expect(moodle.gelesen, [i.absolut(_cmSeite)], reason: form);
          }
        });

        test('A und W derselben Datei bleiben unter ihrer rohen Adresse zugeordnet', () async {
          final bild = adressformen(b, _bild);
          // W zuerst: Es bekommt den Namen bild.png, A danach bild-2.png.
          final (g, moodle) = await lesen('<p><img src="${bild['W']}" alt="Form W" class="img-fluid">'
              '<img src="${bild['A']}" alt="Form A" class="img-fluid"></p>');
          expect(g.fehlend, isEmpty);
          expect(g.dateien.map((d) => d.name), ['bild.png', 'bild-2.png']);
          expect(moodle.gelesen, [i.absolut(_cmSeite), i.absolut(_bild), i.absolut(_bild)]);
          // Die Auswertung schlägt den lokalen Namen unter der rohen Adresse nach.
          for (final (form, name) in [('Form W', 'bild.png'), ('Form A', 'bild-2.png')]) {
            final bild = g.auswertungen.single.bilder.where((e) => e.alt == form).single;
            expect(bild.lokal, isTrue, reason: form);
            expect(bild.quelle, name, reason: form);
          }
        });
      });

      group('kurs_hinweise', () {
        final f = adressformen(b, _claude);

        test('Reine Anker lösen keinen zweiten GET auf das CLAUDE-Formular aus', () async {
          for (final anker in ['#', '#abschnitt']) {
            final moodle = _claudeZugang(i, anker);
            await expectLater(kursHinweise(moodle, 12), _gesperrt, reason: anker);
            expect(moodle.gelesen, [i.absolut(_claudeSeite)], reason: anker);
          }
        });

        test('Dateipfad mit #x lädt die CLAUDE.md ohne Anker', () async {
          final moodle = _claudeZugang(i, '$b$_claude#x');
          expect(await kursHinweise(moodle, 12), contains(_konvention));
          expect(moodle.gelesen, [i.absolut(_claudeSeite), i.absolut(_claude)]);
        });

        test('CLAUDE.md mit url in A, W und G wird gelesen', () async {
          for (final form in ['A', 'W', 'G']) {
            final moodle = _claudeZugang(i, f[form]!);
            expect(await kursHinweise(moodle, 12), contains(_konvention), reason: form);
            expect(moodle.gelesen, [i.absolut(_claudeSeite), i.absolut(_claude)], reason: form);
          }
        });

        test('fremde url: kurs_hinweise bricht mit AnfrageGesperrt ab, kein weiterer Dateiabruf', () async {
          for (final form in fremdeFormen(b)) {
            final moodle = _claudeZugang(i, f[form]!);
            await expectLater(kursHinweise(moodle, 12), _gesperrt, reason: form);
            expect(moodle.gelesen, [i.absolut(_claudeSeite)], reason: form);
          }
        });

        test('claudeMitreiten macht aus der Sperre eine Zeile', () async {
          for (final form in fremdeFormen(b)) {
            final moodle = _claudeZugang(i, f[form]!);
            final zeile = await claudeMitreiten(moodle, kursAuswerten(12, _kurszustand));
            expect(zeile, contains('ließ sich nicht lesen (Gesperrt:'), reason: form);
            expect(zeile, isNot(contains(_konvention)), reason: form);
            expect(moodle.gelesen, [i.absolut(_claudeSeite)], reason: form);
          }
        });
      });

      group('zielAufnahmeLesen', () {
        _Zugang zugang(List<Map<String, Object?>> liste, {List<Map<String, Object?>>? unter}) => _Zugang(i, {
              _zielSeite: _zielFormular(liste),
              if (unter != null) _ajax: _ordnerListe(unter),
              ..._zielDateien,
            });

        for (final (ebene, unterordner) in [('Wurzel-Liste', false), ('Unterordner', true)]) {
          final ordner = unterordner ? '/sub/' : '/';
          final pfad = unterordner ? _zSubGut : _zGut;
          _Zugang mitDatei(String url) {
            final datei = _datei('gut.pdf', url, ordner: ordner);
            return unterordner ? zugang([_unterordner], unter: [datei]) : zugang([datei]);
          }

          test('$ebene: Datei unter /course/pluginfile.php bleibt ohne Abruf und Status', () async {
            final moodle = mitDatei(unterordner ? '$b/course$pfad' : pfad.substring(1));
            final z = await zielAufnahmeLesen(moodle, _zielCm, unterordner: unterordner);
            expect(z.fehler, isNull);
            expect(z.bereichsLuecken, isEmpty);
            expect(moodle.gelesen, [i.absolut(_zielSeite)]);
            expect(z.bereiche['files'], [(pfad: ordner, name: 'gut.pdf', status: null, sha1: null)]);
            if (!unterordner) {
              expect(z.abrufe, [(name: 'gut.pdf', entwurf: false, status: null, sha1: null)]);
            }
          });

          test('$ebene: gültiger Dateiabruf erhält die Query', () async {
            final mitQuery = '$pfad?forcedownload=1&revision=17';
            final moodle = mitDatei('$b$mitQuery');
            moodle.seiten[mitQuery] = 'Datei mit Query';
            final z = await zielAufnahmeLesen(moodle, _zielCm, unterordner: unterordner);
            expect(z.fehler, isNull);
            expect(z.bereichsLuecken, isEmpty);
            expect(moodle.gelesen, [i.absolut(_zielSeite), i.absolut(mitQuery)]);
            expect(z.bereiche['files'],
                [(pfad: ordner, name: 'gut.pdf', status: 200, sha1: _sha('Datei mit Query'))]);
          });
        }

        test('Wurzel-Liste, fremde url: nicht abgerufen, ohne Status behalten, Prüfung nicht vollständig',
            () async {
          final fremd = adressformen(b, _zFremd);
          for (final form in fremdeFormen(b)) {
            final moodle = zugang([_datei('fremd.pdf', fremd[form]!)]);
            final z = await zielAufnahmeLesen(moodle, _zielCm);
            expect(z.fehler, isNull, reason: form);
            expect(moodle.gelesen, [i.absolut(_zielSeite)], reason: form);
            expect(z.bereiche['files'], [(pfad: '/', name: 'fremd.pdf', status: null, sha1: null)], reason: form);
            expect(z.abrufe, [(name: 'fremd.pdf', entwurf: false, status: null, sha1: null)], reason: form);
            final probe = vergleicheAnhaenge(
              quelle: [(name: 'fremd.pdf', sha1: _sha('Ziel fremd'), dateimanager: true)],
              ziel: z.abrufe,
            );
            expect(probe.vollstaendig, isFalse, reason: form);
            expect(probe.befunde, contains('„fremd.pdf": Abruf fehlgeschlagen'), reason: form);
          }
        });

        test('Wurzel-Liste mit zwei Dateien, eine fremd: nur diese fehlt, die andere wird abgerufen', () async {
          final fremd = adressformen(b, _zFremd);
          for (final form in fremdeFormen(b)) {
            final moodle = zugang([
              _datei('fremd.pdf', fremd[form]!),
              _datei('gut.pdf', '$rechner$b$_zGut'),
            ]);
            final z = await zielAufnahmeLesen(moodle, _zielCm);
            expect(z.fehler, isNull, reason: form);
            expect(moodle.gelesen, [i.absolut(_zielSeite), i.absolut(_zGut)], reason: form);
            expect(
                z.bereiche['files'],
                [
                  (pfad: '/', name: 'fremd.pdf', status: null, sha1: null),
                  (pfad: '/', name: 'gut.pdf', status: 200, sha1: _sha('Ziel gut')),
                ],
                reason: form);
            expect(
                z.abrufe,
                unorderedEquals([
                  (name: 'fremd.pdf', entwurf: false, status: null, sha1: null),
                  (name: 'gut.pdf', entwurf: false, status: 200, sha1: _sha('Ziel gut')),
                ]),
                reason: form);
          }
        });

        test('Unterordner, fremde url: nicht abgerufen, ohne Status, der Lauf geht weiter', () async {
          final fremd = adressformen(b, _zSubFremd);
          for (final form in fremdeFormen(b)) {
            final moodle = zugang([_unterordner], unter: [
              _datei('fremd.pdf', fremd[form]!, ordner: '/sub/'),
              _datei('gut.pdf', '$rechner$b$_zSubGut', ordner: '/sub/'),
            ]);
            final z = await zielAufnahmeLesen(moodle, _zielCm, unterordner: true);
            expect(z.fehler, isNull, reason: form);
            expect(z.bereichsLuecken, isEmpty, reason: form);
            expect(moodle.gelesen, [i.absolut(_zielSeite), i.absolut(_zSubGut)], reason: form);
            expect(moodle.gesendet, [i.absolut(_ajax)], reason: form);
            expect(
                z.bereiche['files'],
                [
                  (pfad: '/sub/', name: 'fremd.pdf', status: null, sha1: null),
                  (pfad: '/sub/', name: 'gut.pdf', status: 200, sha1: _sha('Ziel sub gut')),
                ],
                reason: form);
          }
        });

        test('Wurzel-Liste: leere url wird nicht abgerufen und bleibt als Abruf ohne Status stehen', () async {
          final moodle = zugang([_datei('leer.pdf', '')]);
          final z = await zielAufnahmeLesen(moodle, _zielCm);
          expect(z.fehler, isNull);
          expect(moodle.gelesen, [i.absolut(_zielSeite)]);
          expect(z.abrufe, [(name: 'leer.pdf', entwurf: false, status: null, sha1: null)]);
          expect(vergleicheAnhaenge(quelle: [], ziel: z.abrufe).vollstaendig, isFalse);
        });

        for (final (form, datei) in [
          ('fehlendes Feld url', _datei('leer.pdf', '')..remove('url')),
          ('url null', {..._datei('leer.pdf', ''), 'url': null}),
        ]) {
          test('Wurzel-Liste: $form bleibt ohne Status und verhindert vollständig bei leerer Quelle', () async {
            final moodle = zugang([datei]);
            final z = await zielLesen(moodle, _zielCm);
            expect(z.fehler, isNull);
            expect(moodle.gelesen, [i.absolut(_zielSeite)]);
            expect(z.abrufe, [(name: 'leer.pdf', entwurf: false, status: null, sha1: null)]);
            expect(vergleicheAnhaenge(quelle: [], ziel: z.abrufe).vollstaendig, isFalse);
          });
        }

        test('Wurzel-Liste: ein Ordner mit url wird nicht abgerufen', () async {
          final moodle = zugang([
            {..._unterordner, 'url': '$rechner$b$_zGut'},
          ]);
          final z = await zielAufnahmeLesen(moodle, _zielCm);
          expect(z.fehler, isNull);
          expect(moodle.gelesen, [i.absolut(_zielSeite)]);
          expect(z.abrufe, isEmpty);
        });

        test('url in A und W: genau ein Abruf je Datei mit dem Moodle-Pfad', () async {
          final gut = adressformen(b, _zGut), sub = adressformen(b, _zSubGut);
          for (final form in ['A', 'W']) {
            final moodle = zugang([_datei('gut.pdf', gut[form]!), _unterordner],
                unter: [_datei('gut.pdf', sub[form]!, ordner: '/sub/')]);
            final z = await zielAufnahmeLesen(moodle, _zielCm, unterordner: true);
            expect(z.fehler, isNull, reason: form);
            expect(z.bereichsLuecken, isEmpty, reason: form);
            expect(moodle.gelesen, [i.absolut(_zielSeite), i.absolut(_zGut), i.absolut(_zSubGut)], reason: form);
            expect(
                z.bereiche['files'],
                [
                  (pfad: '/', name: 'gut.pdf', status: 200, sha1: _sha('Ziel gut')),
                  (pfad: '/sub/', name: 'gut.pdf', status: 200, sha1: _sha('Ziel sub gut')),
                ],
                reason: form);
          }
        });

        test('Unterordner: seitenrelative Datei verwendet die AJAX-Antwort als Basis', () async {
          // lesen folgt GET-Umleitungen. Unter der Adresse dieser Formularantwort
          // wäre gut.pdf abrufbar, unter /repository/ aus der AJAX-Antwort hingegen nicht.
          const formular = '/pluginfile.php/40/mod_folder/content/0/sub/formular.html';
          final moodle = _Zugang(i, {
            formular: _zielFormular([_unterordner]),
            _ajax: _ordnerListe([_datei('gut.pdf', 'gut.pdf', ordner: '/sub/')]),
            _zSubGut: 'Datei neben dem Formular',
          }, umleitungen: {_zielSeite: formular});
          final z = await zielAufnahmeLesen(moodle, _zielCm, unterordner: true);
          expect(z.fehler, isNull);
          expect(z.bereichsLuecken, isEmpty);
          expect(moodle.gesendet, [i.absolut(_ajax)]);
          expect(moodle.gelesen, [i.absolut(_zielSeite), i.absolut(formular)]);
          expect(z.bereiche['files'], [(pfad: '/sub/', name: 'gut.pdf', status: null, sha1: null)]);
        });
      });
    });
  }

  group('ohne Basispfad', () {
    group('linkPfad', () {
      test('Antwort ohne Instanz: gesperrt', () {
        // Absichtlich ohne instanz: Eine Antwort, die ihre Instanz nicht kennt,
        // bildet nichts ab.
        final r = Antwort(200, Uri.parse('$rechner$_exportZiel'), Uint8List(0), 'text/html');
        expect(() => linkPfad(r, '$rechner$_export'), _gesperrt);
      });
    });

    group('Quellcode', () {
      test('jedes lesen() der Dateien von 2a mit nicht festem Argument steht in der geprüften Liste', () {
        final ungeprueft = <String>[];
        final anzahl = <(String, String), int>{};
        for (final datei in _dateien2a) {
          for (final a in _leseAufrufe(File('lib/moodle/$datei').readAsStringSync())) {
            if (_fest(a.argument)) continue;
            if (!_gepruefteSenken.containsKey((datei, a.argument))) {
              ungeprueft.add('$datei:${a.zeile} lesen(${a.argument})');
            } else {
              anzahl.update((datei, a.argument), (n) => n + 1, ifAbsent: () => 1);
            }
          }
        }
        expect(ungeprueft, isEmpty,
            reason: 'Jede Adresse aus einer Antwort geht vor dem Lesen über die Instanz (linkPfad); '
                'eine neue Senke kommt mit Grund in die Liste');
        expect(
            {
              for (final e in _gepruefteSenken.entries)
                if ((anzahl[e.key] ?? 0) != e.value.anzahl)
                  '${e.key.$1}: lesen(${e.key.$2})': '${anzahl[e.key] ?? 0} statt ${e.value.anzahl}',
            },
            isEmpty,
            reason: 'Ein weiterer Aufruf mit derselben Argumentform ist eine neue Senke: erst prüfen, '
                'dann die Anzahl erhöhen');
      });

      test('die geprüfte Liste enthält nur Aufrufe, die es noch gibt', () {
        final gefunden = {
          for (final datei in _dateien2a)
            for (final a in _leseAufrufe(File('lib/moodle/$datei').readAsStringSync())) (datei, a.argument),
        };
        expect(_gepruefteSenken.keys.where((k) => !gefunden.contains(k)).map((k) => '${k.$1}: lesen(${k.$2})'),
            isEmpty);
      });
    });
  });
}
