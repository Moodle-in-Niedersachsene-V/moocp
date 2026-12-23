// E2, E3: Bilder und Anhänge importierter Aktivitäten
// zurücklesen und mit der Quellaufnahme im Archiv vergleichen.
//
// Die Moodle-Grenze ist ein Doppel (MoodleZugang mit vorgegebenen Antworten für
// Formulare und Dateiadressen). Geprüft wird über die öffentlichen Funktionen:
// die Regeln ohne Netz und der Statusaufruf, der nach der Verbergung den Bericht
// schreibt und später wieder ausgibt.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sicherung.dart';
import 'package:moocp/moodle/wiederherstellung.dart';
import 'package:moocp/moodle/wiederherstellung_anhaenge.dart';
import 'package:moocp/moodle/wiederherstellung_regeln.dart';
import 'package:moocp/moodle/wiederherstellung_texte.dart';
import 'package:moocp/protokoll.dart';

String _sha(List<int> bytes) => sha1.convert(bytes).toString();

Uint8List _mbz(Map<String, List<int>> dateien) {
  final archiv = Archive();
  dateien.forEach((name, inhalt) => archiv.addFile(ArchiveFile.bytes(name, inhalt)));
  final tar = TarEncoder().encodeBytes(archiv);
  return Uint8List.fromList(const GZipEncoder().encodeBytes(tar));
}

Antwort _antwort(int status, List<int> bytes) =>
    Antwort(status, Uri.parse('http://127.0.0.1/'), Uint8List.fromList(bytes), 'text/html');

/// Die Formularseite [pfad] mit ihrer Instanz, wie der echte Zugang sie
/// liefert: Die urls ihres Dateimanagers gehen über die Instanz (linkPfad, E40),
/// ohne sie wäre jede fremd.
Antwort _formularAntwort(String pfad, String html) => Antwort(
    200, Uri.parse('http://127.0.0.1$pfad'), Uint8List.fromList(utf8.encode(html)), 'text/html',
    pfad: pfad, instanz: Instanzadresse.ausEingabe('http://127.0.0.1', http: true));

/// Eine Sicherung mit einer Seite „Infoblatt" und einem Bild in ihrer Quellaufnahme.
Uint8List _archiv({required List<int> bild, bool mitNutzerdatei = false}) {
  const backup = '<moodle_backup><activities><activity><modulename>page</modulename>'
      '<title>Infoblatt</title><directory>activities/page_7</directory></activity></activities></moodle_backup>';
  final files = StringBuffer('<files>'
      '<file id="1"><contenthash>${_sha(bild)}</contenthash><filename>bild.png</filename>'
      '<filepath>/</filepath><component>mod_page</component><filearea>content</filearea></file>'
      '<file id="2"><contenthash>${_sha(const [1])}</contenthash><filename>eigen.png</filename>'
      '<filepath>/</filepath><component>user</component><filearea>draft</filearea></file>'
      '<file id="3"><contenthash>x</contenthash><filename>.</filename>'
      '<filepath>/</filepath><component>mod_page</component><filearea>content</filearea></file>'
      '</files>');
  return _mbz({
    'moodle_backup.xml': utf8.encode(backup),
    'activities/page_7/page.xml': utf8.encode(
        r'<page><content><![CDATA[<img src="$@FILEPHP@$/bild.png">]]></content></page>'),
    'activities/page_7/inforef.xml': utf8.encode(mitNutzerdatei
        ? '<inforef><fileref><file><id>1</id></file><file><id>2</id></file></fileref></inforef>'
        : '<inforef><fileref><file><id>1</id></file></fileref></inforef>'),
    'files.xml': utf8.encode(files.toString()),
  });
}

/// Eine Seite mit dem Text [text] und den Quelldateien (id, Name, Inhalt). inforef.xml nennt
/// alle Dateien des Dateibereichs; der Text bindet nur die ein, die er nennt.
Uint8List _seitenArchiv(String text, List<(int, String, List<int>)> dateien) {
  const backup = '<moodle_backup><activities><activity><modulename>page</modulename>'
      '<title>Infoblatt</title><directory>activities/page_7</directory></activity></activities></moodle_backup>';
  final files = StringBuffer('<files>');
  for (final (id, name, inhalt) in dateien) {
    files.write('<file id="$id"><contenthash>${_sha(inhalt)}</contenthash><filename>$name</filename>'
        '<filepath>/</filepath><component>mod_page</component><filearea>content</filearea></file>');
  }
  files.write('</files>');
  final refs = [for (final (id, _, _) in dateien) '<file><id>$id</id></file>'].join();
  return _mbz({
    'moodle_backup.xml': utf8.encode(backup),
    'activities/page_7/page.xml': utf8.encode('<page><content><![CDATA[$text]]></content></page>'),
    'activities/page_7/inforef.xml': utf8.encode('<inforef><fileref>$refs</fileref></inforef>'),
    'files.xml': utf8.encode(files.toString()),
  });
}

/// Moodle-Doppel: Fortschritt, Kursstruktur, Formulare und Dateiadressen.
class _Moodle extends MoodleZugang {
  _Moodle(this.seiten, {required this.neueCmids}) : super(Protokoll());

  /// Pfad (mit Query) -> Antwort. Fehlt ein Pfad, antwortet der Server mit 404.
  final Map<String, Antwort> seiten;

  /// Zusätzliche neue Aktivitäten im Kurs (cmid, modul, titel).
  final List<(int, String, String)> neueCmids;
  final List<String> abrufe = [];

  /// Adresse der Zielinstanz, wie sie die angemeldete Sitzung kennt.
  Uri? zielBasis;
  @override
  Uri? get basis => zielBasis;
  final Map<int, bool> sichtbar = {1: true};
  final Map<int, String> namen = {1: 'Alt'};

  @override
  Future<Object?> dienst(String name, Map<String, Object?> args, {Future<void>? abbruch}) async {
    if (name == 'core_backup_get_async_backup_progress') {
      return [
        {'backupid': 'r-1', 'progress': 1, 'status': 1000},
      ];
    }
    if (name == 'core_courseformat_update_course') {
      for (final id in (args['ids'] as List).cast<int>()) {
        sichtbar[id] = false;
      }
      return null;
    }
    if (name == 'core_courseformat_get_state') {
      for (final (cmid, _, titel) in neueCmids) {
        sichtbar.putIfAbsent(cmid, () => true);
        namen[cmid] = titel;
      }
      final cms = <Map<String, Object?>>[];
      for (final id in sichtbar.keys) {
        final neu = neueCmids.where((c) => c.$1 == id).firstOrNull;
        cms.add({
          'id': id,
          'visible': sichtbar[id]! ? 1 : 0,
          'module': neu?.$2 ?? 'label',
          'name': namen[id],
          'sectionid': 1,
        });
      }
      return {
        'cm': cms,
        'section': [
          {'id': 1, 'cmlist': sichtbar.keys.toList()},
        ],
      };
    }
    throw MoodleFehler('Unerwarteter Dienst im Test: $name');
  }

  @override
  Future<Antwort> lesen(String pfadMitQuery, {Future<void>? abbruch}) async {
    abrufe.add(pfadMitQuery);
    return seiten[pfadMitQuery] ?? _antwort(404, utf8.encode('nicht gefunden'));
  }
}

void main() {
  final bild = utf8.encode('PNG-Testinhalt');

  group('Quelldateien aus dem Archiv', () {
    test('nennt die Datei der Aktivität mit Prüfsumme; Nutzerdateien bleiben außen', () {
      final mbz = _archiv(bild: bild, mitNutzerdatei: true);

      final dateien = quelldateienAus(mbz, modul: 'page', titel: 'Infoblatt');

      expect(dateien, [(name: 'bild.png', sha1: _sha(bild), dateimanager: false)]);
    });

    test('Dateien einer Datei-Aktivität liegen im Dateimanager', () {
      final mbz = _mbz({
        'moodle_backup.xml': utf8.encode('<moodle_backup><activities><activity><modulename>resource</modulename>'
            '<title>Blatt</title><directory>activities/resource_3</directory></activity></activities></moodle_backup>'),
        'activities/resource_3/inforef.xml': utf8.encode('<inforef><fileref><file><id>1</id></file></fileref></inforef>'),
        'files.xml': utf8.encode('<files><file id="1"><contenthash>abc</contenthash><filename>blatt.pdf</filename>'
            '<component>mod_resource</component><filearea>content</filearea></file></files>'),
      });
      expect(quelldateienAus(mbz, modul: 'resource', titel: 'Blatt'),
          [(name: 'blatt.pdf', sha1: 'abc', dateimanager: true)]);
    });

    test('Bild der Beschreibung einer Datei-Aktivität liegt nicht im Dateimanager', () {
      final mbz = _mbz({
        'moodle_backup.xml': utf8.encode('<moodle_backup><activities><activity><modulename>resource</modulename>'
            '<title>Blatt</title><directory>activities/resource_3</directory></activity></activities></moodle_backup>'),
        'activities/resource_3/inforef.xml': utf8.encode('<inforef><fileref><file><id>1</id></file><file><id>2</id></file></fileref></inforef>'),
        'activities/resource_3/resource.xml': utf8.encode('<activity><resource><intro>&lt;img src="@@PLUGINFILE@@/skizze.png"&gt;</intro></resource></activity>'),
        'files.xml': utf8.encode('<files><file id="1"><contenthash>abc</contenthash><filename>blatt.pdf</filename>'
            '<component>mod_resource</component><filearea>content</filearea></file>'
            '<file id="2"><contenthash>def</contenthash><filename>skizze.png</filename>'
            '<component>mod_resource</component><filearea>intro</filearea></file></files>'),
      });
      expect(quelldateienAus(mbz, modul: 'resource', titel: 'Blatt'), [
        (name: 'blatt.pdf', sha1: 'abc', dateimanager: true),
        (name: 'skizze.png', sha1: 'def', dateimanager: false),
      ]);
    });

    test('fehlende Quellaufnahme ist null, nicht leer', () {
      final ohneInforef = _mbz({
        'moodle_backup.xml': utf8.encode('<moodle_backup><activities><activity><modulename>page</modulename>'
            '<title>Infoblatt</title><directory>activities/page_7</directory></activity></activities></moodle_backup>'),
        'files.xml': utf8.encode('<files/>'),
      });

      expect(quelldateienAus(ohneInforef, modul: 'page', titel: 'Infoblatt'), isNull);
      expect(quelldateienAus(_archiv(bild: bild), modul: 'page', titel: 'Unbekannt'), isNull);
      expect(quelldateienAus(Uint8List.fromList([1, 2, 3]), modul: 'page', titel: 'Infoblatt'), isNull);
    });
  });

  group('Verweise im Formular', () {
    test('escapetes HTML: Adresse ohne Query, Entwurf erkannt, fremder Rechner nicht gelesen', () {
      const html = '<textarea>&lt;img src=&quot;https://m.example/draftfile.php/12/user/draft/77/bild.png?x=1&quot;'
          '&gt; &lt;a href=&quot;https://fremd.example/pluginfile.php/9/mod_page/content/1/z.pdf&quot;&gt;</textarea>';

      final v = verweiseAus(html, Instanzadresse.ausEingabe('https://m.example'));

      expect(v, [
        (entwurf: true, pfad: '/draftfile.php/12/user/draft/77/bild.png', name: 'bild.png'),
      ]);
    });

    test('ohne bekannte Instanz gilt kein Verweis als eigen', () {
      const html = '<img src="/draftfile.php/12/user/draft/77/bild.png">';

      expect(verweiseAus(html, null), isEmpty);
    });
  });

  test('Zielprüfung liest Inhaltsbilder, aber keine Dateien der Seitenhülle', () async {
    const pfad = '/draftfile.php/12/user/draft/77/bild.png';
    final moodle = _Moodle({
      '/course/modedit.php?update=2': _formularAntwort(
        '/course/modedit.php?update=2',
        '<img src="/pluginfile.php/9/user/icon/boost/f2">'
        '<script src="/pluginfile.php/4/theme/assets/editor.js"></script>'
        '<form class="mform"><textarea name="page[text]">&lt;img src="$pfad"&gt;</textarea></form>',
      ),
      pfad: _antwort(200, bild),
    }, neueCmids: []);
    final ziel = await zielLesen(moodle, 2);
    final probe = vergleicheAnhaenge(
      quelle: [(name: 'bild.png', sha1: _sha(bild), dateimanager: false)],
      ziel: ziel.abrufe,
    );
    expect(probe.vollstaendig, isTrue);
    expect(moodle.abrufe, ['/course/modedit.php?update=2', pfad]);
  });

  for (final fall in ['gleich', 'geändert', 'fehlend']) {
    test('Dateibereich: $fall wird über Formular und Dateiabruf geprüft', () async {
      const pfad = '/draftfile.php/12/user/draft/77/bild.png';
      final moodle = _Moodle({
        '/course/modedit.php?update=2': _formularAntwort(
          '/course/modedit.php?update=2',
          '<form class="mform"><input id="id_files" name="files" value="77"></form>'
          '<script>M.form_filemanager.init(Y, {"target":"id_files","itemid":77,"list":[{"url":"$pfad"}]});</script>',
        ),
        pfad: _antwort(fall == 'fehlend' ? 404 : 200, fall == 'geändert' ? [9, 9] : bild),
      }, neueCmids: []);
      final ziel = await zielLesen(moodle, 2);
      final probe = vergleicheAnhaenge(
        quelle: [(name: 'bild.png', sha1: _sha(bild), dateimanager: true)],
        ziel: ziel.abrufe,
      );
      expect(probe.vollstaendig, fall == 'gleich');
      expect(moodle.abrufe, ['/course/modedit.php?update=2', pfad]);
      if (fall != 'gleich') expect(probe.abweichend, isTrue);
    });
  }

  test('Dateibereich ohne Zielelement im Formular ist eine Lücke, kein stilles Auslassen', () async {
    const pfad = '/draftfile.php/12/user/draft/77/bild.png';
    final moodle = _Moodle({
      '/course/modedit.php?update=2': _antwort(200, utf8.encode(
        '<form class="mform"><textarea name="page[text]">Ohne Verweis</textarea></form>'
        '<script>M.form_filemanager.init(Y, {"target":"id_files","itemid":77,"list":[{"url":"$pfad"}]});</script>',
      )),
      pfad: _antwort(200, bild),
    }, neueCmids: []);
    final ziel = await zielLesen(moodle, 2);
    expect(ziel.fehler, isNotNull);
    expect(ziel.abrufe, isEmpty);
    expect(moodle.abrufe, ['/course/modedit.php?update=2']);
  });

  group('Nur eingebundene Dateien zählen', () {
    final alt = utf8.encode('alte Fassung');
    const text = r'<img src="$@FILEPHP@$/bild.png">';

    test('Datei im Dateibereich, die der Text nicht einbindet, gehört nicht zur Quelle', () {
      final mbz = _seitenArchiv(text, [(1, 'bild.png', bild), (4, 'alt.png', alt)]);
      expect(quelldateienAus(mbz, modul: 'page', titel: 'Infoblatt'),
          [(name: 'bild.png', sha1: _sha(bild), dateimanager: false)]);
    });

    test('alte Datei im Dateibereich löst keinen Fehlalarm aus', () {
      final mbz = _seitenArchiv(text, [(1, 'bild.png', bild), (4, 'alt.png', alt)]);
      final p = vergleicheAnhaenge(
        quelle: quelldateienAus(mbz, modul: 'page', titel: 'Infoblatt'),
        ziel: [(name: 'bild.png', entwurf: false, status: 200, sha1: _sha(bild))],
      );
      expect(p.vollstaendig, isTrue);
      expect(p.befunde, isEmpty);
    });

    test('eingebundene Datei fehlt im Ziel: nicht vollständig und abweichend', () {
      final mbz = _seitenArchiv(text, [(1, 'bild.png', bild)]);
      final p = vergleicheAnhaenge(quelle: quelldateienAus(mbz, modul: 'page', titel: 'Infoblatt'), ziel: []);
      expect(p.vollstaendig, isFalse);
      expect(p.abweichend, isTrue);
      expect(p.text, contains('fehlend'));
    });

    test('zwei eingebundene Dateien mit gleichem Namen: mehrdeutig, nicht verifiziert', () {
      final mbz = _seitenArchiv('$text<img src="\$@FILEPHP@\$/bild.png">',
          [(1, 'bild.png', bild), (4, 'bild.png', alt)]);
      final p = vergleicheAnhaenge(
        quelle: quelldateienAus(mbz, modul: 'page', titel: 'Infoblatt'),
        ziel: [(name: 'bild.png', entwurf: false, status: 200, sha1: _sha(bild))],
      );
      expect(p.vollstaendig, isFalse);
      expect(p.text, contains('mehrdeutig'));
    });
  });

  group('Namen im Ziel', () {
    final quelle = _seitenArchiv(r'<img src="$@FILEPHP@$/bild.png">', [(1, 'bild.png', bild)]);
    final liste = quelldateienAus(quelle, modul: 'page', titel: 'Infoblatt');

    test('Zählersuffix und URL-Kodierung: bild%20%281%29.png gehört zu bild.png', () async {
      const pfad = '/draftfile.php/12/user/draft/77/bild%20%281%29.png';
      final moodle = _Moodle({
        '/course/modedit.php?update=2': _formularAntwort('/course/modedit.php?update=2',
            '<form class="mform"><textarea name="page[text]">&lt;img src=&quot;$pfad&quot;&gt;</textarea></form>'),
        pfad: _antwort(200, bild),
      }, neueCmids: []);
      final ziel = await zielLesen(moodle, 2);
      final p = vergleicheAnhaenge(quelle: liste, ziel: ziel.abrufe);
      expect(p.vollstaendig, isTrue);
      expect(p.befunde, isEmpty);
    });

    test('Zählersuffix mit anderem Inhalt: geändert, nicht verifiziert', () {
      final p = vergleicheAnhaenge(quelle: liste,
          ziel: [(name: 'bild (1).png', entwurf: false, status: 200, sha1: 'bbb')]);
      expect(p.vollstaendig, isFalse);
      expect(p.text, contains('geändert'));
    });

    test('ähnlicher Name ohne Zählersuffix wird nicht zugeordnet', () {
      final p = vergleicheAnhaenge(quelle: liste,
          ziel: [(name: 'bild-neu.png', entwurf: false, status: 200, sha1: _sha(bild))]);
      expect(p.vollstaendig, isFalse);
      expect(p.text, contains('fremd'));
    });
  });

  group('Vergleich', () {
    const quelle = [(name: 'bild.png', sha1: 'aaa', dateimanager: false)];
    ZielAbruf ok(String name, String sha) => (name: name, entwurf: false, status: 200, sha1: sha);

    test('identische Datei: vollständig, nichts zu melden', () {
      final p = vergleicheAnhaenge(quelle: quelle, ziel: [ok('bild.png', 'aaa')]);
      expect(p.vollstaendig, isTrue);
      expect(p.befunde, isEmpty);
    });

    test('Datei im Dateimanager ist nicht lesbar: Prüflücke, kein „fehlend im Ziel"', () {
      final p = vergleicheAnhaenge(
          quelle: [(name: 'blatt.pdf', sha1: 'bbb', dateimanager: true)], ziel: []);
      expect(p.vollstaendig, isFalse);
      expect(p.text, contains('Prüflücke'));
      expect(p.text, contains('blatt.pdf'));
      expect(p.text, contains('nicht lesbar'));
      expect(p.text, isNot(contains('fehlend')));
    });

    test('fehlende Datei: nicht vollständig', () {
      final p = vergleicheAnhaenge(quelle: quelle, ziel: []);
      expect(p.vollstaendig, isFalse);
      expect(p.text, contains('fehlend'));
    });

    test('geänderte Datei (anderer Inhalt bei gleichem Namen)', () {
      final p = vergleicheAnhaenge(quelle: quelle, ziel: [ok('bild.png', 'bbb')]);
      expect(p.vollstaendig, isFalse);
      expect(p.text, contains('geändert'));
    });

    test('HTTP 500 auf eine Datei verhindert die Verifikation', () {
      final p = vergleicheAnhaenge(quelle: quelle,
          ziel: [(name: 'bild.png', entwurf: false, status: 500, sha1: null)]);
      expect(p.vollstaendig, isFalse);
      expect(p.text, contains('HTTP 500'));
    });

    test('Entwurfsadresse, die ins Leere zeigt, ist verwaist', () {
      final p = vergleicheAnhaenge(quelle: quelle,
          ziel: [(name: 'bild.png', entwurf: true, status: 404, sha1: null)]);
      expect(p.vollstaendig, isFalse);
      expect(p.text, contains('verwaiste Entwurfsadresse'));
    });

    test('fremde Referenz, die die Quelle nicht kennt', () {
      final p = vergleicheAnhaenge(quelle: quelle, ziel: [ok('bild.png', 'aaa'), ok('fremd.png', 'ccc')]);
      expect(p.vollstaendig, isFalse);
      expect(p.text, contains('fremd'));
    });

    test('fehlende Quellaufnahme ist ausdrücklich genannt', () {
      final p = vergleicheAnhaenge(quelle: null, ziel: [ok('bild.png', 'aaa')]);
      expect(p.vollstaendig, isFalse);
      expect(p.text, contains('Quellaufnahme fehlt'));
    });
  });

  group('Statusaufruf mit Textprüfung', () {
    late Directory ordner;
    late DateTime nun;

    setUp(() {
      nun = DateTime(2026, 10, 18, 10, 0);
      ordner = Directory.systemTemp.createTempSync('texte');
      jetzt = () => nun;
      schlafe = (d) async => nun = nun.add(d);
    });

    tearDown(() {
      jetzt = DateTime.now;
      schlafe = (d) => Future<void>.delayed(d);
      ordner.deleteSync(recursive: true);
    });

    /// Eine Seite „Infoblatt" mit Beschreibung und Inhalt; Quellinstanz moodle.schule.example.
    Uint8List archivMit(String intro, String inhalt) => _mbz({
          'moodle_backup.xml': utf8.encode('<moodle_backup><information><original_wwwroot>'
              'https://moodle.schule.example</original_wwwroot></information><activities><activity>'
              '<modulename>page</modulename><title>Infoblatt</title><directory>activities/page_7</directory>'
              '</activity></activities></moodle_backup>'),
          'activities/page_7/page.xml': utf8.encode(
              '<activity><page><intro><![CDATA[$intro]]></intro><content><![CDATA[$inhalt]]></content></page></activity>'),
          'activities/page_7/inforef.xml': utf8.encode('<inforef><fileref><file><id>1</id></file></fileref></inforef>'),
          'files.xml': utf8.encode('<files><file id="1"><contenthash>${_sha(bild)}</contenthash>'
              '<filename>bild.png</filename><filepath>/</filepath><component>mod_page</component>'
              '<filearea>content</filearea></file></files>'),
        });

    Future<({String status, Vorgang? nachher})> lauf(Uint8List archiv, String? formular) async {
      final vg = Vorgaenge(ordner.path);
      File('${ordner.path}/b.mbz').writeAsBytesSync(archiv);
      final v = await vg.neuWiederherstellung(kurs: 12, datei: 'b.mbz',
          fingerabdruck: fingerabdruck(archiv, instanz: 'Test', kurs: 12, weg: Zielweg.aktuellerKursVerschmelzen));
      await vg.aktualisieren(v,
          wiederherstellung: WiederherstellungStand.laufend,
          backupid: 'r-1',
          kontext: 77,
          vorherCmids: [1],
          wiederherstellungAktivitaeten: [(modul: 'page', titel: 'Infoblatt')]);
      const bildPfad = '/draftfile.php/12/user/draft/77/bild.png';
      final moodle = _Moodle({
        if (formular != null) '/course/modedit.php?update=2': _antwort(200, utf8.encode(formular)),
        bildPfad: _antwort(200, bild),
      }, neueCmids: [(2, 'page', 'Infoblatt')])
        ..zielBasis = Uri.parse('https://m.example');
      final status = await wiederherstellungStatus(moodle, vg, id: v.id);
      return (status: status, nachher: await vg.finde(v.id));
    }

    String form(String intro, String inhalt) => '<form class="mform">'
        '<textarea name="introeditor[text]">${const HtmlEscape().convert(intro)}</textarea>'
        '<textarea name="page[text]">${const HtmlEscape().convert(inhalt)}</textarea></form>';

    const quellInhalt = r'<p>Siehe <a href="https://moodle.schule.example/mod/page/view.php?id=41">Blatt 2</a></p>'
        r'<img class="img-fluid" src="$@FILEPHP@$$@SLASH@$bild.png" alt="Bild">';
    const zielInhalt = '<p>Siehe <a href="https://m.example/mod/page/view.php?id=41">Blatt 2</a></p>\n'
        '<img class="img-fluid" src="@@PLUGINFILE@@/bild.png" alt="Bild">';

    test('kürzere Zieldomain, unveränderte Linkziele, Zeilenenden: keine falsche Differenz, verified', () async {
      final r = await lauf(archivMit('<p>Intro</p>', quellInhalt), form('<p>Intro</p>\r\n', zielInhalt));
      expect(r.nachher!.verified, isTrue, reason: r.status);
      expect(r.nachher!.text, contains('Texte: verglichen, übereinstimmend.'));
      expect(r.nachher!.text, contains('Einstellungen der Aktivitäten sind nicht gegengeprüft'));
    });

    test('echte Textabweichung: Abweichung mit Feldname, ohne Inhalt, nicht verified', () async {
      final r = await lauf(archivMit('<p>Intro</p>', quellInhalt),
          form('<p>Intro</p>', zielInhalt.replaceFirst('Siehe', 'Sehen Sie Geheimwort')));
      expect(r.nachher!.verified, isFalse);
      expect(r.nachher!.text, contains('„Infoblatt": Feld „Seiteninhalt" weicht von der Quelle ab'));
      expect(r.nachher!.text, isNot(contains('Geheimwort')));
    });

    for (final tag in ['pre', 'textarea']) {
      test('Bedeutender Leerraum in $tag bleibt beim Wiederherstellungsvergleich erhalten', () async {
        final r = await lauf(archivMit('', '<$tag>a\nb</$tag>'), form('', '<$tag>a b</$tag>'));
        expect(r.nachher!.verified, isFalse);
        expect(r.nachher!.text, contains('Feld „Seiteninhalt" weicht von der Quelle ab'));
      });
    }

    test('Zeilenenden in vorformatiertem Text sind weiterhin gleichwertig', () async {
      final r = await lauf(archivMit('', '<pre>a\r\nb</pre>'), form('', '<pre>a\nb</pre>'));
      expect(r.nachher!.verified, isTrue, reason: r.status);
    });

    test('Beschreibung weicht ab: Feld „Beschreibung" genannt', () async {
      final r = await lauf(archivMit('<p>Intro</p>', quellInhalt), form('<p>Anderes</p>', zielInhalt));
      expect(r.nachher!.verified, isFalse);
      expect(r.nachher!.text, contains('Feld „Beschreibung" weicht'));
    });

    test('anderes Linkziel (andere Art) ist eine Abweichung', () async {
      final r = await lauf(archivMit('', quellInhalt),
          form('', zielInhalt.replaceFirst('/mod/page/view.php', '/mod/url/view.php')));
      expect(r.nachher!.verified, isFalse);
      expect(r.nachher!.text, contains('Seiteninhalt'));
    });

    test('anderer Dateiname im Bild: Abweichung', () async {
      final r = await lauf(archivMit('', quellInhalt), form('', zielInhalt.replaceFirst('bild.png', 'anders.png')));
      expect(r.nachher!.verified, isFalse);
      expect(r.nachher!.text, contains('Feld „Seiteninhalt" weicht'));
    });

    test('Bild mit Zähler im Namen: kein Textunterschied', () async {
      final r = await lauf(archivMit('', quellInhalt),
          form('', zielInhalt.replaceFirst('bild.png', 'bild%20%281%29.png')));
      expect(r.nachher!.text, isNot(contains('weicht')));
    });

    test('Formular nicht lesbar: Prüflücke, nicht verified', () async {
      final r = await lauf(archivMit('', quellInhalt), null);
      expect(r.nachher!.verified, isFalse);
      expect(r.nachher!.text, contains('Texte nicht vollständig verifiziert'));
      expect(r.nachher!.text, contains('Prüflücke'));
    });

    test('Feld im Formular fehlt, Quelle hat Text: Prüflücke', () async {
      final r = await lauf(archivMit('', quellInhalt), '<form class="mform"><textarea name="page[text]"></textarea></form>');
      expect(r.nachher!.verified, isFalse);
    });

    test('unbekannter Platzhalter der Sicherung: Prüflücke, nie Gleichheit', () async {
      final r = await lauf(archivMit('', r'<p>$@UNBEKANNT*5@$</p>'), form('', '<p>x</p>'));
      expect(r.nachher!.verified, isFalse);
      expect(r.nachher!.text, contains('Platzhalter'));
    });
  });

  group('Texte im Archiv', () {
    test('mehrdeutige Aktivität im Archiv: Prüflücke', () {
      final mbz = _mbz({
        'moodle_backup.xml': utf8.encode('<moodle_backup><activities>'
            '<activity><modulename>page</modulename><title>A</title><directory>activities/page_1</directory></activity>'
            '<activity><modulename>page</modulename><title>A</title><directory>activities/page_2</directory></activity>'
            '</activities></moodle_backup>'),
      });
      expect(quelltexteAus(mbz, modul: 'page', titel: 'A').luecke, isNotNull);
    });

    test('nicht lesbare Aktivitäts-XML: Prüflücke', () {
      final mbz = _mbz({
        'moodle_backup.xml': utf8.encode('<moodle_backup><activities>'
            '<activity><modulename>page</modulename><title>A</title><directory>activities/page_1</directory></activity>'
            '</activities></moodle_backup>'),
        'activities/page_1/page.xml': utf8.encode('<activity><page>'),
      });
      expect(quelltexteAus(mbz, modul: 'page', titel: 'A').luecke, isNotNull);
    });

    test('Buchkapitel bleiben eine benannte Prüflücke', () {
      final mbz = _mbz({
        'moodle_backup.xml': utf8.encode('<moodle_backup><activities>'
            '<activity><modulename>book</modulename><title>B</title><directory>activities/book_1</directory></activity>'
            '</activities></moodle_backup>'),
        'activities/book_1/book.xml': utf8.encode('<activity><book><intro>x</intro></book></activity>'),
      });
      final q = quelltexteAus(mbz, modul: 'book', titel: 'B');
      final r = vergleicheTexte(modul: 'book', titel: 'B', quelle: q, ziel: {'introeditor[text]': 'x'});
      expect(r.befunde.single, contains('Kapitel nicht verglichen'));
    });

    test('the description of a subcourse is compared', () {
      final mbz = _mbz({
        'moodle_backup.xml': utf8.encode('<moodle_backup><activities>'
            '<activity><modulename>subcourse</modulename><title>U</title><directory>activities/subcourse_1</directory></activity>'
            '</activities></moodle_backup>'),
        'activities/subcourse_1/subcourse.xml': utf8.encode('<activity><subcourse><intro>x</intro></subcourse></activity>'),
      });
      final q = quelltexteAus(mbz, modul: 'subcourse', titel: 'U');
      expect(q.luecke, isNull);
      final same = vergleicheTexte(modul: 'subcourse', titel: 'U', quelle: q, ziel: {'introeditor[text]': 'x'});
      expect(same.befunde, isEmpty);
      final other = vergleicheTexte(modul: 'subcourse', titel: 'U', quelle: q, ziel: {'introeditor[text]': 'y'});
      expect(other.abweichend, isTrue);
    });

    test('Ziel unter einem Unterordner: Verweise auf die eigene Instanz sind keine Abweichung (#355)', () {
      final q = QuellTexte({'introeditor[text]': '<p><img src="@@PLUGINFILE@@/bild.png"></p>'},
          wwwroot: 'https://alt.schule.example/kurse');
      final r = vergleicheTexte(
        modul: 'label',
        titel: 'L',
        quelle: q,
        ziel: {
          'introeditor[text]':
              '<p><img src="https://moodle.schule.example/schule/pluginfile.php/12/mod_label/intro/0/bild.png"></p>',
        },
        zielInstanzen: zielInstanzenFuer(Uri.parse('https://moodle.schule.example/schule')),
      );
      expect(r.abweichend, isFalse, reason: r.befunde.join('; '));
      expect(r.befunde, isEmpty);
    });

    test('Quelle an der Wurzel, Ziel im Unterordner desselben Rechners: keine Abweichung (#355)', () {
      final q = QuellTexte({
        'introeditor[text]': '<p><a href="https://moodle.schule.example/mod/page/view.php?id=41">Blatt</a>'
            '<img src="@@PLUGINFILE@@/bild.png"></p>',
      }, wwwroot: 'https://moodle.schule.example');
      final r = vergleicheTexte(
        modul: 'label',
        titel: 'L',
        quelle: q,
        ziel: {
          'introeditor[text]': '<p><a href="https://moodle.schule.example/schule/mod/page/view.php?id=41">Blatt</a>'
              '<img src="https://moodle.schule.example/schule/pluginfile.php/12/mod_label/intro/0/bild.png"></p>',
        },
        zielInstanzen: zielInstanzenFuer(Uri.parse('https://moodle.schule.example/schule')),
      );
      expect(r.abweichend, isFalse, reason: r.befunde.join('; '));
    });

    test('Ziel an der Wurzel: Verweise auf die eigene Instanz sind keine Abweichung (#355, Gegenprobe)', () {
      final q = QuellTexte({'introeditor[text]': '<p><img src="@@PLUGINFILE@@/bild.png"></p>'},
          wwwroot: 'https://alt.schule.example');
      final r = vergleicheTexte(
        modul: 'label',
        titel: 'L',
        quelle: q,
        ziel: {
          'introeditor[text]': '<p><img src="https://moodle.schule.example/pluginfile.php/12/mod_label/intro/0/bild.png"></p>',
        },
        zielInstanzen: zielInstanzenFuer(Uri.parse('https://moodle.schule.example')),
      );
      expect(r.abweichend, isFalse, reason: r.befunde.join('; '));
    });

    test('ohne bestätigte Zielinstanz bleibt nur die Quelle (#355)', () {
      expect(zielInstanzenFuer(null), isEmpty);
    });

    test('Normalisierung unterdrückt keine Wortunterschiede', () {
      expect(textNormalisiert('<p>a</p>'), isNot(textNormalisiert('<p>b</p>')));
      expect(textNormalisiert('<a href="https://fremd.example/x">t</a>', instanzen: ['https://m.example']),
          contains('fremd.example'));
    });
  });

  group('Statusaufruf mit Anhangsprüfung', () {
    late Directory ordner;
    late DateTime nun;

    setUp(() {
      nun = DateTime(2026, 10, 18, 10, 0);
      ordner = Directory.systemTemp.createTempSync('anhaenge');
      jetzt = () => nun;
      schlafe = (d) async => nun = nun.add(d);
    });

    tearDown(() {
      jetzt = DateTime.now;
      schlafe = (d) => Future<void>.delayed(d);
      ordner.deleteSync(recursive: true);
    });

    /// Ein fertiger Wiederherstellungsvorgang; das Archiv liegt im Sicherungsordner.
    Future<Vorgang> fertigerVorgang(Vorgaenge vg, {Uint8List? archiv}) async {
      final bytes = archiv ?? _archiv(bild: bild);
      File('${ordner.path}/b.mbz').writeAsBytesSync(bytes);
      final v = await vg.neuWiederherstellung(kurs: 12, datei: 'b.mbz',
          fingerabdruck: fingerabdruck(bytes, instanz: 'Test', kurs: 12, weg: Zielweg.aktuellerKursVerschmelzen));
      await vg.aktualisieren(v,
          wiederherstellung: WiederherstellungStand.laufend,
          backupid: 'r-1',
          kontext: 77,
          vorherCmids: [1],
          wiederherstellungAktivitaeten: [(modul: 'page', titel: 'Infoblatt')]);
      return v;
    }

    Antwort formular(int cmid) => _formularAntwort('/course/modedit.php?update=$cmid',
        '<form class="mform"><textarea name="page[text]">&lt;img src=&quot;/draftfile.php/12/user/draft/77/bild.png&quot;&gt;</textarea></form>');

    test('identische Datei: verborgen und verified, Bericht im Status', () async {
      final vg = Vorgaenge(ordner.path);
      final v = await fertigerVorgang(vg);
      final moodle = _Moodle({
        '/course/modedit.php?update=2': formular(2),
        '/draftfile.php/12/user/draft/77/bild.png': _antwort(200, bild),
      }, neueCmids: [(2, 'page', 'Infoblatt')]);

      final text = await wiederherstellungStatus(moodle, vg, id: v.id);
      final nachher = await vg.finde(v.id);

      expect(text, contains('verglichen'));
      expect(nachher!.verified, isTrue);
      expect(nachher.text, contains('verglichen'));
    });

    test('eingebettetes Bild mit Zählersuffix im Ziel: Abschluss verifiziert', () async {
      final vg = Vorgaenge(ordner.path);
      final v = await fertigerVorgang(vg);
      const pfad = '/draftfile.php/12/user/draft/77/bild%20%281%29.png';
      final moodle = _Moodle({
        '/course/modedit.php?update=2': _formularAntwort('/course/modedit.php?update=2',
            '<form class="mform"><textarea name="page[text]">&lt;img src=&quot;$pfad&quot;&gt;</textarea></form>'),
        pfad: _antwort(200, bild),
      }, neueCmids: [(2, 'page', 'Infoblatt')]);

      await wiederherstellungStatus(moodle, vg, id: v.id);
      final nachher = await vg.finde(v.id);

      expect(nachher!.verified, isTrue);
      expect(nachher.text, contains('verglichen'));
    });

    test('HTTP-Fehler beim Lesen einer Datei: nicht verified, Status nennt den Fehler', () async {
      final vg = Vorgaenge(ordner.path);
      final v = await fertigerVorgang(vg);
      final moodle = _Moodle({
        '/course/modedit.php?update=2': formular(2),
        '/draftfile.php/12/user/draft/77/bild.png': _antwort(500, const []),
      }, neueCmids: [(2, 'page', 'Infoblatt')]);

      await wiederherstellungStatus(moodle, vg, id: v.id);
      final nachher = await vg.finde(v.id);

      expect(nachher!.verified, isFalse);
      final spaeter = await wiederherstellungStatus(moodle, vg, id: v.id);
      expect(spaeter, contains('HTTP 500'));
    });

    test('fehlende Quellaufnahme (Sicherung weg): nicht verified und ausdrücklich genannt', () async {
      final vg = Vorgaenge(ordner.path);
      final v = await fertigerVorgang(vg);
      File('${ordner.path}/b.mbz').deleteSync();
      final moodle = _Moodle({
        '/course/modedit.php?update=2': formular(2),
        '/draftfile.php/12/user/draft/77/bild.png': _antwort(200, bild),
      }, neueCmids: [(2, 'page', 'Infoblatt')]);

      await wiederherstellungStatus(moodle, vg, id: v.id);
      final nachher = await vg.finde(v.id);

      expect(nachher!.verified, isFalse);
      expect(nachher.text, contains('Quellaufnahme fehlt'));
    });

    test('unlesbares Archiv mit passendem Hash: Prüflücke „Quellaufnahme fehlt", nie verified', () async {
      final vg = Vorgaenge(ordner.path);
      final v = await fertigerVorgang(vg, archiv: Uint8List.fromList([1, 2, 3]));
      final moodle = _Moodle({
        '/course/modedit.php?update=2': formular(2),
        '/draftfile.php/12/user/draft/77/bild.png': _antwort(200, bild),
      }, neueCmids: [(2, 'page', 'Infoblatt')]);

      await wiederherstellungStatus(moodle, vg, id: v.id);
      final nachher = await vg.finde(v.id);

      expect(nachher!.verified, isFalse);
      expect(nachher.text, contains('Quellaufnahme fehlt'));
    });

    test('nicht schreibbarer Typ daneben: Anhänge der übrigen werden geprüft, die Prüflücke nennt nur das Ungeprüfte', () async {
      final vg = Vorgaenge(ordner.path);
      final v = await fertigerVorgang(vg);
      await vg.aktualisieren(v, wiederherstellungAktivitaeten: [
        (modul: 'page', titel: 'Infoblatt'),
        (modul: 'lernlandkarte', titel: 'Karte'),
      ]);
      final moodle = _Moodle({
        '/course/modedit.php?update=2': formular(2),
        '/draftfile.php/12/user/draft/77/bild.png': _antwort(200, bild),
      }, neueCmids: [(2, 'page', 'Infoblatt'), (3, 'lernlandkarte', 'Karte')]);

      await wiederherstellungStatus(moodle, vg, id: v.id);
      final nachher = await vg.finde(v.id);

      expect(nachher!.text, contains('Anhänge und Bilder: verglichen, übereinstimmend.'));
      expect(nachher.text, isNot(contains('HTTP 404')));
      expect(nachher.text, contains('lernlandkarte'));
      expect(nachher.text, contains('nicht gegengeprüft'));
      expect(nachher.verified, isFalse);
    });

    test('konkurrierende neue Aktivitäten: keine Zuordnung, keine Anhangsprüfung, nichts verborgen', () async {
      final vg = Vorgaenge(ordner.path);
      final v = await fertigerVorgang(vg);
      final moodle = _Moodle({
        '/course/modedit.php?update=2': formular(2),
      }, neueCmids: [(2, 'page', 'Infoblatt'), (3, 'page', 'Infoblatt')]);

      await wiederherstellungStatus(moodle, vg, id: v.id);
      final nachher = await vg.finde(v.id);

      expect(nachher!.verified, isFalse);
      expect(nachher.text, contains('nicht eindeutig'));
      expect(nachher.text, isNot(contains('verglichen')));
      expect(moodle.sichtbar[2], isTrue);
      expect(moodle.sichtbar[3], isTrue);
    });
  });
}
