// Öffentliche MCP-Aufrufe; nur die Moodle-HTTP-Grenze ist ersetzt.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'mcp_client.dart';

class _Moodle {
  late HttpServer server;
  int formularStatus = 403;
  String modul = 'page';
  bool formular = false;
  String inhalt = r'<h3>ZZ Inhalt</h3><p>\(x^2\)</p>';
  String? anzeige;
  bool weiterleitung = false;
  String? urlZiel;
  String? kachelHtml;
  String? druckHtml;
  bool ordnerInline = false;
  bool fremdesBuch = false;
  final anfragen = <String>[];

  Uri get basis => Uri.parse('http://127.0.0.1:${server.port}');
  String seite(String inhalt) =>
      '<script>M.cfg = {"sesskey":"sk","courseId":12,"contextid":"55","userId":8};</script>$inhalt';

  Future<void> starten() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final body = await utf8.decoder.bind(r).join();
      anfragen.add('${r.method} ${r.uri.path}${r.uri.hasQuery ? '?${r.uri.query}' : ''}');
      r.response.headers.contentType = ContentType.html;
      if (r.uri.path == '/login/index.php') {
        if (r.method == 'POST' || r.uri.queryParameters.containsKey('testsession')) {
          r.response.redirect(
            Uri.parse(r.method == 'POST' ? '/login/index.php?testsession=1' : '/my/'),
            status: 303,
          );
        } else {
          r.response.cookies.add(Cookie('MoodleSession', 'test'));
          r.response.write(
            r.cookies.isNotEmpty
                ? seite('Angemeldet')
                : '<form><input name="logintoken" value="tok"></form>',
          );
        }
      } else if (r.uri.path == '/course/modedit.php') {
        r.response.statusCode = formular ? 200 : formularStatus;
        r.response.write(
          seite(
            formular
                ? '<form class="mform"><input name="name" value="ZZ Seite">'
                    '<input name="modulename" value="$modul">'
                    '<input name="course" value="12">'
                    '<input name="coursemodule" value="70">'
                    '<textarea name="page[text]">${const HtmlEscape().convert(inhalt)}</textarea>'
                    '</form>'
                : '<p>Kein Bearbeitungsrecht</p>',
          ),
        );
      } else if (r.uri.path == '/mod/book/edit.php') {
        r.response.statusCode = formularStatus;
        r.response.write(seite('<p>Kein Bearbeitungsrecht</p>'));
      } else if (r.uri.path == '/mod/book/tool/print/index.php') {
        if (fremdesBuch && r.uri.queryParameters['id'] == '70') {
          r.response.redirect(Uri.parse('/mod/book/tool/print/index.php?id=71'), status: 303);
          await r.response.close();
          return;
        }
        r.response.write(
          seite(
            druckHtml ??
                '<div class="book_title">ZZ Buch</div>'
                    '<div class="book_chapter" id="ch101"><h2>1. Kapitel Eins</h2><p>ZZ Buchinhalt</p></div>'
                    '<div class="book_chapter" id="ch102"><h3>1.1. Unterkapitel</h3><p>ZZ Unterinhalt</p></div>',
          ),
        );
      } else if (r.uri.path == '/lib/ajax/service.php') {
        final call = (jsonDecode(body) as List).single as Map;
        if (call['methodname'] == 'core_courseformat_get_state') {
          r.response.write(
            jsonEncode([
              {
                'error': false,
                'data': {
                  'section': [
                    {'id': 1, 'number': 0, 'title': 'Allgemeines', 'visible': 1, 'cmlist': [70]},
                  ],
                  'cm': [
                    {'id': 70, 'module': modul, 'name': 'ZZ Aktivität', 'visible': 1, 'sectionid': 1},
                  ],
                },
              },
            ]),
          );
        } else if (call['methodname'] == 'core_course_get_module') {
          r.response.write(
            jsonEncode([
              {'error': false, 'data': kachelHtml ?? ''},
            ]),
          );
        } else {
          r.response.statusCode = 404;
        }
      } else if (r.uri.path == '/mod/page/view.php') {
        if (weiterleitung && r.uri.queryParameters['id'] == '70') {
          r.response.redirect(Uri.parse('/mod/page/view.php?id=71'), status: 303);
        } else {
          r.response.write(
            seite(
              anzeige ??
                  '<header>ZZ Kontomenü</header><aside>ZZ Online-Nutzer</aside>'
                      '<main id="region-main"><div class="generalbox center clearfix">$inhalt</div>'
                      '<div class="modified">ZZ Randinfo</div></main><footer>ZZ Fußzeile</footer>',
            ),
          );
        }
      } else if (r.uri.path == '/mod/folder/view.php') {
        if (ordnerInline) {
          r.response.redirect(Uri.parse('/course/view.php?id=12'), status: 303);
          await r.response.close();
          return;
        }
        r.response.write(
          seite(
            anzeige ??
                '<main id="region-main">'
                    '<div class="activity-description"><div class="no-overflow"><p>ZZ Ordnerbeschreibung</p></div></div>'
                    '<div class="foldertree"><span class="fp-filename">blatt1.pdf</span><span class="fp-filename">daten.csv</span></div>'
                    '</main>',
          ),
        );
      } else if (r.uri.path == '/mod/url/view.php') {
        if (urlZiel != null) {
          r.response.statusCode = 303;
          r.response.headers.set(HttpHeaders.locationHeader, urlZiel!);
        } else {
          r.response.write(
            seite(
              anzeige ??
                  '<main id="region-main">'
                      '<div class="activity-description"><div class="no-overflow"><p>ZZ Linkbeschreibung</p></div></div>'
                      '<div class="urlworkaround"><a href="https://schule.example/material">Material</a></div>'
                      '</main>',
            ),
          );
        }
      } else {
        r.response.statusCode = 404;
      }
      await r.response.close();
    });
  }
}

void main() {
  late _Moodle extern;
  late MoodleZugang moodle;
  late Directory arbeitsordner;
  late McpDienst dienst;
  late McpTestClient client;

  setUp(() async {
    extern = _Moodle();
    await extern.starten();
    arbeitsordner = await Directory.systemTemp.createTemp('moocp-lesemodus-');
    final protokoll = Protokoll();
    moodle = await MoodleZugang.fuerTest(protokoll, extern.basis, benutzer: 'e.mustermann', passwort: 'erfunden');
    final port = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final profil = Profil(kennung: 'test', name: 'Test', adresse: extern.basis.toString(), port: port.port, mcpName: 'test');
    await port.close();
    dienst = McpDienst(Einstellungen(), moodle, protokoll, Freigaben(protokoll), arbeitsordner.path, profil: profil);
    await dienst.starten();
    client = McpTestClient(profil.port);
    await client.initialize();
    extern.anfragen.clear();
  });

  tearDown(() async {
    await client.schliessen();
    await dienst.stoppen();
    moodle.abmelden();
    await extern.server.close(force: true);
    await arbeitsordner.delete(recursive: true);
  });

  test('Textseite ohne Bearbeitungsrecht liefert nur den Inhaltskasten als Nur-Lese-Stand', () async {
    final antwort = await client.tool('aktivitaet_lesen', {'cmid': 70});

    expect(antwort, contains('Nur-Lese-Stand'));
    final gelesen = await File(p.join(arbeitsordner.path, 'cm-70', 'page.html')).readAsString();
    expect(gelesen, extern.inhalt);
    expect(gelesen, isNot(contains('ZZ Online-Nutzer')));
    expect(gelesen, isNot(contains('ZZ Kontomenü')));
    expect(gelesen, isNot(contains('ZZ Randinfo')));
    expect(gelesen, isNot(contains('ZZ Fußzeile')));
    expect(File(p.join(arbeitsordner.path, 'cm-70', '.stand', 'ziel.json')).existsSync(), isFalse);
  });

  test('Textseite mit Bearbeitungsrecht nutzt unverändert das Bearbeitungsformular', () async {
    extern.formular = true;

    final antwort = await client.tool('aktivitaet_lesen', {'cmid': 70});

    expect(antwort, isNot(contains('Nur-Lese-Stand')));
    expect(File(p.join(arbeitsordner.path, 'cm-70', '.stand', 'ziel.json')).existsSync(), isTrue);
    expect(File(p.join(arbeitsordner.path, 'cm-70', '.nur-lesen.json')).existsSync(), isFalse);
  });

  test('Weiterleitung auf eine andere Textseite wird nicht als angefragter Inhalt gespeichert', () async {
    extern.weiterleitung = true;

    final antwort = await client.tool('aktivitaet_lesen', {'cmid': 70});

    expect(antwort, contains('angefragten Aktivität'));
    expect(Directory(p.join(arbeitsordner.path, 'cm-70')).existsSync(), isFalse);
  });

  test('Verzeichnis ohne Bearbeitungsrecht liefert Beschreibung und Dateiliste als Nur-Lese-Stand', () async {
    extern.modul = 'folder';

    final antwort = await client.tool('aktivitaet_lesen', {'cmid': 70});

    expect(antwort, contains('Nur-Lese-Stand'));
    expect(antwort, contains('blatt1.pdf'));
    expect(antwort, contains('daten.csv'));
    expect(await File(p.join(arbeitsordner.path, 'cm-70', 'intro.html')).readAsString(), '<p>ZZ Ordnerbeschreibung</p>');
    expect(File(p.join(arbeitsordner.path, 'cm-70', '.nur-lesen.json')).existsSync(), isTrue);
  });

  test('Link liest nur die Beschreibung und fragt keine personalisierte Weiterleitung ab', () async {
    extern.modul = 'url';
    extern.urlZiel = 'https://schule.example/extern?person=Erika%20Mustermann&token=geheim';
    extern.kachelHtml = '<li class="activity"><div class="activity-altcontent"><div class="no-overflow"><p>ZZ Kachel-Intro</p></div></div></li>';

    final antwort = await client.tool('aktivitaet_lesen', {'cmid': 70});

    expect(antwort, contains('Nur-Lese-Stand'));
    expect(antwort, contains('Zieladresse nicht gelesen'));
    expect(extern.anfragen.any((a) => a.contains('/mod/url/view.php')), isFalse);
    expect(antwort, isNot(contains('Mustermann')));
    expect(antwort, isNot(contains('geheim')));
    expect(await File(p.join(arbeitsordner.path, 'cm-70', 'uebersicht.json')).readAsString(), isNot(contains('Mustermann')));
    expect(await File(p.join(arbeitsordner.path, 'cm-70', 'intro.html')).readAsString(), '<p>ZZ Kachel-Intro</p>');
  });

  test('Inline-Verzeichnis liest den Dateibaum aus der Kachel ohne die ganze Kursseite', () async {
    extern.modul = 'folder';
    extern.ordnerInline = true;
    extern.kachelHtml = '<div id="intro"><p>ZZ Inline</p></div>'
        '<div id="folder_tree0"><span class="fp-filename">blatt.pdf</span></div>';
    final antwort = await client.tool('aktivitaet_lesen', {'cmid': 70});
    expect(antwort, contains('blatt.pdf'));
    expect(antwort, contains('Nur-Lese-Stand'));
    expect(extern.anfragen.any((a) => a.contains('/course/view.php')), isFalse);
  });

  test('Inline-Verzeichnis zählt Wurzel und Unterverzeichnisse nicht als Dateien', () async {
    extern.modul = 'folder';
    extern.ordnerInline = true;
    extern.kachelHtml = '<ul><li class="activity folder"><div id="folder_tree0"><ul><li><div class="fp-filename-icon"><a href="#">'
        '<span class="fp-filename">ZZ Ordner</span></a></div><ul>'
        '<li><div class="fp-filename-icon"><a href="#"><span class="fp-filename">Unter</span></a>'
        '</div><ul><li><a href="https://x.example/pluginfile.php/1/mod_folder/content/0/tief.pdf">'
        '<span class="fp-filename">tief.pdf</span></a></li></ul></li>'
        '<li><a href="https://x.example/pluginfile.php/1/mod_folder/content/0/blatt.pdf">'
        '<span class="fp-filename">blatt.pdf</span></a></li></ul></li></ul></div></li></ul>';
    final antwort = await client.tool('aktivitaet_lesen', {'cmid': 70});
    expect(antwort, contains('blatt.pdf'));
    expect(antwort, contains('Unter/tief.pdf'));
    expect(antwort, isNot(contains('ZZ Ordner/')));
    expect(antwort, isNot(contains('"Unter"')));
    expect(antwort, isNot(contains('"ZZ Ordner"')));
  });

  test('Fremde Druckansicht überschreibt den vorhandenen Buchstand nicht', () async {
    final datei = File(p.join(arbeitsordner.path, 'buch-70', 'vorhanden.txt'));
    await datei.parent.create(recursive: true);
    await datei.writeAsString('vorher');
    extern.fremdesBuch = true;
    final antwort = await client.tool('buch_lesen', {'cmid': 70});
    expect(antwort, contains('Druckansicht'));
    expect(antwort, isNot(contains('ZZ Buchinhalt')));
    expect(datei.existsSync(), isTrue);
  });

  test('Fehler im Buchlesen erhält den vorherigen vollständigen Stand', () async {
    final datei = File(p.join(arbeitsordner.path, 'buch-70', 'vorhanden.txt'));
    await datei.parent.create(recursive: true);
    await datei.writeAsString('vorher');
    extern.formularStatus = 500;
    final antwort = await client.tool('buch_lesen', {'cmid': 70});
    expect(antwort, contains('HTTP 500'));
    expect(datei.existsSync(), isTrue);
  });

  test('Link ohne Kursbeschreibung bleibt ungelesen und ruft keine eingebettete Ansicht ab', () async {
    extern.modul = 'url';
    extern.kachelHtml = '<li class="activity"><div class="activity-basis">ZZ Titel</div></li>';

    final antwort = await client.tool('aktivitaet_lesen', {'cmid': 70});

    expect(antwort, contains('keine Beschreibung'));
    expect(extern.anfragen.any((a) => a.contains('/mod/url/view.php')), isFalse);
    expect(Directory(p.join(arbeitsordner.path, 'cm-70')).existsSync(), isFalse);
  });

  test('Textfeld ohne Bearbeitungsrecht liest Inhalt aus Kurskachel ohne Nebenelemente', () async {
    extern.modul = 'label';
    extern.kachelHtml =
        '<li class="activity"><div class="activity-completion">ZZ Abschluss</div>'
        '<div class="activity-altcontent"><div class="no-overflow"><h3>ZZ Hinweis</h3><p>Text</p></div></div></li>';

    final antwort = await client.tool('aktivitaet_lesen', {'cmid': 70});

    expect(antwort, contains('Nur-Lese-Stand'));
    final gelesen = await File(p.join(arbeitsordner.path, 'cm-70', 'intro.html')).readAsString();
    expect(gelesen, '<h3>ZZ Hinweis</h3><p>Text</p>');
    expect(gelesen, isNot(contains('ZZ Abschluss')));
  });

  test('Glossar ohne Bearbeitungsrecht liest nur die auf der Kursseite angezeigte Beschreibung', () async {
    extern.modul = 'glossary';
    extern.kachelHtml =
        '<li class="activity"><div class="activity-basis">ZZ Titel</div>'
        '<div class="activity-altcontent"><div class="no-overflow"><p>ZZ Glossarbeschreibung</p></div></div></li>';

    final antwort = await client.tool('aktivitaet_lesen', {'cmid': 70});

    expect(antwort, contains('Nur-Lese-Stand'));
    expect(antwort, contains('Aktivitätsbeschreibung'));
    expect(await File(p.join(arbeitsordner.path, 'cm-70', 'intro.html')).readAsString(), '<p>ZZ Glossarbeschreibung</p>');
    expect(extern.anfragen.any((a) => a.contains('/mod/glossary/')), isFalse);
  });

  test('Glossar ohne sichtbare Kursseiten-Beschreibung ruft keine Aktivitätsansicht ab', () async {
    extern.modul = 'glossary';
    extern.kachelHtml = '<li class="activity"><div class="activity-basis">ZZ Titel</div></li>';

    final antwort = await client.tool('aktivitaet_lesen', {'cmid': 70});

    expect(antwort, contains('keine Beschreibung'));
    expect(extern.anfragen.any((a) => a.contains('/mod/glossary/')), isFalse);
    expect(Directory(p.join(arbeitsordner.path, 'cm-70')).existsSync(), isFalse);
  });

  test('Forum wird ohne Bearbeitungsrecht weder per Ansicht noch per Kurskachel abgerufen', () async {
    extern.modul = 'forum';

    final antwort = await client.tool('aktivitaet_lesen', {'cmid': 70});

    expect(antwort, contains('forum'));
    expect(antwort, contains('beitragsfreie'));
    expect(extern.anfragen.any((a) => a.contains('core_course_get_module')), isFalse);
    expect(extern.anfragen.any((a) => a.contains('/mod/forum/')), isFalse);
  });

  test('Buch ohne Bearbeitungsrecht liefert Kapitel aus Druckansicht als schreibgeschützten Nur-Lese-Stand', () async {
    extern.modul = 'book';

    final antwort = await client.tool('buch_lesen', {'cmid': 70});

    expect(antwort, contains('Nur-Lese-Stand'));
    expect(antwort, contains('Kapitel Eins'));
    expect(antwort, contains('Unterkapitel'));
    expect(await File(p.join(arbeitsordner.path, 'buch-70', 'kapitel-101', 'content_editor.html')).readAsString(), contains('ZZ Buchinhalt'));
    expect(File(p.join(arbeitsordner.path, 'buch-70', 'kapitel-101', '.nur-lesen.json')).existsSync(), isTrue);
    expect(await client.tool('aendern', {'ordner': 'buch-70/kapitel-101'}), contains('nicht zurückgeschrieben'));
  });
}
