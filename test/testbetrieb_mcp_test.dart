import 'dart:async';
// Öffentliche MCP-Aufrufe; ausschließlich Moodle ist ein lokaler HTTP-Server.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/formular_schreiben.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreiben.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/testschalter.dart';
import 'package:moocp/testzugang.dart';

import 'mcp_client.dart';

class TestMoodle {
  late HttpServer server;
  bool vorhanden = false;
  int einzug = 0;
  bool einrueckungIgnorieren = false;
  bool globaleSuche = false;
  String suchformularAttribute = 'class="mform d-flex flex-wrap align-items-center searchform-navbar" action="/search/index.php"';
  bool bearbeitungsformularFehlt = false;
  Completer<void>? wartet;
  Completer<void>? fortsetzen;
  String name = 'ZZ Probe';
  String modul = 'page';
  String kurzname = 'ZZ';
  String gruppenmodus = '1';
  String gruppierung = '0';
  bool gruppenFelderAnzeigen = true;
  bool? gruppenFelderNachSpeichern;
  String erlaubteAenderung = '0';
  String limitAktiv = '0';
  String voraussetzung = '';
  bool optionIgnorieren = false;
  String ausgewaehlteGruppen = ';41;42';
  String gruppenLimit = '3';
  String gruppenLimitB = '0';
  String gruppenLimitC = '';
  String? auswahlNachSpeichern;
  bool limitsIgnorieren = false;
  bool gruppenNachSpeichernAendern = false;
  String projektGruppierung = '8';
  bool gruppierungIgnorieren = false;
  bool inhaltNachSpeichernAendern = false;
  // Ein Schutzdienst vor Moodle verlangt beim Speichern seine Prüfung.
  bool schutzPruefung = false;
  int formularSpeicherungen = 0;
  String inhalt = '<h3>ZZ Probe</h3><p>Vorher</p>';
  int objektKurs = 12;
  bool lernlandkarteVorhanden = false;
  bool lernlandkarteAnlegen = false;
  int lernlandkarteSpeicherungen = 0;
  String? kartenSichtbar;
  bool svgBeimRuecklesenAendern = false;
  bool ortsbeschriftungNeuSchreiben = false;
  String? ortsbeschriftungNachSpeichern;
  String introHtml =
      '<p><img src="http://127.0.0.1/draftfile.php/5/user/draft/9/karte.png">Beschreibung</p>';
  bool introTextNachSpeichernAendern = false;
  // Moodle speichert die Hintergrunddatei bei jedem Speichern neu; ihr
  // Änderungsdatum steigt, der Inhalt bleibt (Messung an der Spike-Instanz).
  int? hintergrundDatum;
  List<int> hintergrundBytes = [1, 2, 3];
  List<int>? hintergrundBytesNachSpeichern;
  int hintergrundStatus = 200;
  int hintergrundGroesse = 3;
  bool einstellungBeimRuecklesenAendern = false;
  String svg = '<svg><circle id="p1"/></svg>';
  String karteneinstellung = 'vorher';
  int kartenkurs = 12;
  bool doppelterOrt = false;
  bool entferneNeuesKartenziel = false;
  int entwurfsId = 100;
  String placestore =
      '{"places":[{"id":"p1","linkedActivity":70}],"paths":[{"id":"w1","from":"p1","to":"p1"}],"startingplaces":["p1"],"targetplaces":[]}';
  Uri get basis => Uri.parse('http://127.0.0.1:${server.port}');
  String get formularPlacestore {
    final daten = jsonDecode(placestore) as Map<String, dynamic>;
    if (doppelterOrt) (daten['places'] as List).add({'id': 'p1'});
    return jsonEncode(daten);
  }

  /// No participants: no group name matches.
  static const teilnehmendenseite = '<p data-region="participant-count">0 Teilnehmer/innen gefunden</p>';

  String seite(String text) =>
      '<script>M.cfg = {"sesskey":"sk","courseId":12,"contextid":"55"};</script>'
      '${globaleSuche ? '<form $suchformularAttribute><input type="hidden" name="context" value="55"><input name="q"><button type="submit">Suchen</button></form>' : ''}$text';
  // Every request with its time since the start, printed when a wait fails
  // (logDiagnosis in main).
  final requests = <String>[];
  final _clock = Stopwatch();
  Future<void> starten() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _clock.start();
    server.listen((r) async {
      requests.add('${_clock.elapsedMilliseconds} ms ${r.method} ${r.uri.path}');
      final body = await utf8.decoder.bind(r).join();
      String antwort;
      if (r.uri.path == '/login/index.php') {
        if (r.method == 'POST' ||
            r.uri.queryParameters.containsKey('testsession')) {
          unawaited(r.response.redirect(
            Uri.parse(
              r.method == 'POST' ? '/login/index.php?testsession=1' : '/my/',
            ),
            status: 303,
          ));
          await r.response.close();
          return;
        }
        r.response.cookies.add(Cookie('MoodleSession', 'test'));
        antwort = r.cookies.isNotEmpty
            ? seite('Angemeldet')
            : '<form><input name="logintoken" value="tok"></form>';
      } else if (r.uri.path == '/lib/ajax/service.php') {
        final call = (jsonDecode(body) as List).single as Map;
        if (call['methodname'] == 'core_courseformat_get_state' &&
            wartet != null &&
            !wartet!.isCompleted) {
          wartet!.complete();
          await fortsetzen!.future;
        }
        final data = switch (call['methodname']) {
          'core_course_get_enrolled_courses_by_timeline_classification' => {
            'courses': [
              {'id': 12, 'fullname': 'ZZ Kurs', 'shortname': kurzname},
            ],
          },
          'core_courseformat_get_state' => {
            'section': [
              {
                'id': 1,
                'number': 0,
                'title': 'Allgemeines',
                'visible': 1,
                'cmlist': [
                  if (vorhanden || lernlandkarteVorhanden) 70,
                  if (lernlandkarteVorhanden) 71,
                  if (lernlandkarteVorhanden && !entferneNeuesKartenziel) 72,
                ],
              },
            ],
            'cm': [
              if (vorhanden || lernlandkarteVorhanden)
                {
                  'id': 70,
                  'module': modul,
                  'name': lernlandkarteVorhanden ? 'ZZ Ziel' : name,
                  'indent': einzug,
                  'visible': 0,
                  'sectionid': 1,
                },
              if (lernlandkarteVorhanden) ...[
                {
                  'id': 71,
                  'module': 'learningmap',
                  'name': 'ZZ Karte',
                  'visible': 0,
                  'sectionid': 1,
                },
                if (!entferneNeuesKartenziel)
                  {
                    'id': 72,
                    'module': 'page',
                    'name': 'ZZ Ziel',
                    'visible': 0,
                    'sectionid': 1,
                  },
              ],
            ],
          },
          'core_courseformat_update_course' => () {
            final aktion = (call['args'] as Map)['action'];
            if (aktion == 'cm_moveleft' || aktion == 'cm_moveright') {
              if (!einrueckungIgnorieren) einzug = aktion == 'cm_moveleft' ? 0 : 1;
            } else {
              vorhanden = false;
            }
            return <String, Object?>{};
          }(),
          'core_course_get_course_content_items' => {'content_items': []},
          _ => throw StateError('Unerwarteter Moodle-Dienst'),
        };
        antwort = jsonEncode([
          {'error': false, 'data': data},
        ]);
      } else if (r.uri.path == '/course/modedit.php') {
        if (r.method == 'POST' && schutzPruefung) {
          r.response
            ..statusCode = 403
            ..headers.set('cf-mitigated', 'challenge')
            ..headers.contentType = ContentType.html
            ..write('<html>Just a moment...</html>');
          await r.response.close();
          return;
        }
        if (r.method == 'POST') {
          final f = Uri.splitQueryString(body);
          if (f['modulename'] == 'learningmap') {
            lernlandkarteVorhanden = true;
            kartenSichtbar = f['visible'];
            placestore = f['placestore']!;
            svg = f['svgcode']!;
            if (svgBeimRuecklesenAendern) {
              svg = '<svg><circle id="fremd"/></svg>';
            }
            if (ortsbeschriftungNeuSchreiben) {
              // Moodle übernimmt den Namen der verknüpften Aktivität.
              final label = ortsbeschriftungNachSpeichern ?? 'ZZ Ziel';
              final beschriftung = RegExp(
                r'(<(?:title|text) id="(?:title|text)p1"[^>]*>)[^<]*(</(?:title|text)>)',
              );
              svg = beschriftung.hasMatch(svg)
                  ? svg.replaceAllMapped(
                      beschriftung,
                      (m) => '${m[1]}$label${m[2]}',
                    )
                  : svg.replaceFirst(
                      '</svg>',
                      '<title id="titlep1">$label</title></svg>',
                    );
            }
            if (introTextNachSpeichernAendern) {
              introHtml = introHtml.replaceFirst('Beschreibung', 'Geändert');
            }
            if (einstellungBeimRuecklesenAendern) {
              karteneinstellung = 'nach dem Speichern geändert';
            }
            lernlandkarteSpeicherungen++;
            if (hintergrundDatum != null) {
              hintergrundDatum = hintergrundDatum! + 15;
              hintergrundBytes =
                  hintergrundBytesNachSpeichern ?? hintergrundBytes;
            }
            unawaited(r.response.redirect(
              Uri.parse('/course/modedit.php?update=71'),
              status: 303,
            ));
            await r.response.close();
            return;
          }
          vorhanden = true;
          name = f['name']!;
          inhalt = f[const {'choicegroup', 'lightboxgallery'}.contains(modul) ? 'introeditor[text]' : 'page[text]']!;
          if (const {'choicegroup', 'lightboxgallery'}.contains(modul) && !optionIgnorieren) {
            erlaubteAenderung = f[modul == 'choicegroup' ? 'allowupdate' : 'captionfull']!;
            if (modul == 'choicegroup') {
              limitAktiv = f['limitanswers']!;
            }
          }
          if (modul == 'choicegroup') {
            ausgewaehlteGruppen = gruppenNachSpeichernAendern ? ';41' : auswahlNachSpeichern ?? f['serializedselectedgroups']!;
            if (!limitsIgnorieren) {
              gruppenLimit = f['group_41_limit']!;
              gruppenLimitB = f['group_42_limit']!;
              gruppenLimitC = f['group_43_limit']!;
              // Wie Moodle: Für nicht gewählte Gruppen steht danach kein Limit mehr da.
              final gewaehlt = ausgewaehlteGruppen.split(';');
              if (!gewaehlt.contains('41')) gruppenLimit = '';
              if (!gewaehlt.contains('42')) gruppenLimitB = '';
              if (!gewaehlt.contains('43')) gruppenLimitC = '';
            }
          }
          formularSpeicherungen++;
          // Wie Moodle: Ein leerer Baum steht danach als leeres Feld da.
          if (!optionIgnorieren) {
            final v = f['availabilityconditionsjson'] ?? voraussetzung;
            voraussetzung = v.contains('"c":[]') ? '' : v;
          }
          if (const {'collabora', 'choicegroup'}.contains(modul)) {
            if (inhaltNachSpeichernAendern) inhalt = '$inhalt fremd';
            if (gruppenFelderAnzeigen) {
              gruppenmodus = f['groupmode']!;
              if (!gruppierungIgnorieren) gruppierung = f['groupingid']!;
            }
            if (gruppenFelderNachSpeichern != null) {
              gruppenFelderAnzeigen = gruppenFelderNachSpeichern!;
            }
          }
          unawaited(r.response.redirect(
            Uri.parse('/mod/page/view.php?id=70'),
            status: 303,
          ));
          await r.response.close();
          return;
        }
        if (r.uri.queryParameters['add'] == 'learningmap' &&
            lernlandkarteAnlegen) {
          placestore = '{"editmode":true,"mapid":"native-test-map"}';
          antwort = seite(
            '''<form class="mform" action="/course/modedit.php" method="post">
          <input name="_qf__mod_learningmap_mod_form" value="1"><input name="sesskey" value="sk">
          <input name="course" value="${r.uri.queryParameters['course']}"><input name="section" value="${r.uri.queryParameters['section']}">
          <input name="modulename" value="learningmap"><input name="name" value="">
          <select name="visible"><option value="0">Verborgen</option><option value="1" selected>Sichtbar</option></select>
          <input name="karteneinstellung" value="vorher">
          <textarea name="svgcode">&lt;svg&gt;&lt;circle id="p1"/&gt;&lt;/svg&gt;</textarea>
          <input type="hidden" name="placestore" value='${const HtmlEscape().convert(placestore)}'>
          <script>M.form_filemanager.init(Y, {"target":"id_backgroundfile","itemid":9});</script>
          <input type="submit" name="submitbutton" value="Speichern"></form>''',
          );
        } else if (r.uri.queryParameters['update'] == '71') {
          // Moodle vergibt bei jedem Laden neue Entwurfs-IDs; sie sind kein Stand.
          entwurfsId++;
          antwort = seite(
            '''<form class="mform" action="/course/modedit.php" method="post">
          <input name="_qf__mod_learningmap_mod_form" value="1"><input name="sesskey" value="sk">
          <input name="course" value="$kartenkurs"><input name="update" value="71">
          <input name="modulename" value="learningmap"><input name="name" value="ZZ Karte">
          <input name="karteneinstellung" value="$karteneinstellung">
          <textarea name="introeditor[text]">${const HtmlEscape().convert(introHtml.replaceAll(RegExp(r'/user/draft/\d+/'), '/user/draft/$entwurfsId/'))}</textarea><input name="introeditor[itemid]" value="$entwurfsId">
          <input type="hidden" name="backgroundfile" value="${entwurfsId + 1000}">
          ${hintergrundDatum == null ? '' : '<div id="fitem_id_backgroundfile"><label class="col-form-label">Hintergrundbild</label></div><script>M.form_filemanager.init(Y, {"target":"id_backgroundfile","itemid":${entwurfsId + 1000},"client_id":"c","list":[{"type":"file","filepath":"/","filename":"bg.png","size":$hintergrundGroesse,"datemodified":$hintergrundDatum,"url":"$basis/draftfile.php/5/user/draft/9/bg.png"}]});</script>'}
          <textarea name="svgcode">${const HtmlEscape().convert(svg)}</textarea>
          <input type="hidden" name="placestore" value='${const HtmlEscape().convert(formularPlacestore)}'>
          <input type="submit" name="submitbutton" value="Speichern"></form>''',
          );
        } else {
          antwort = seite(
            '''<form class="mform" action="/course/modedit.php" method="post">
          <input name="_qf__mod_${modul}_mod_form" value="1"><input name="sesskey" value="sk"><input name="course" value="$objektKurs">
          <input name="modulename" value="$modul"><input name="update" value="70"><input name="name" value="$name">
          ${const {'collabora', 'choicegroup'}.contains(modul) && gruppenFelderAnzeigen ? '<div class="fitem row"><label class="col-form-label">Gruppenmodus</label><div class="felement" data-fieldtype="select"><select name="groupmode"><option value="0" ${gruppenmodus == "0" ? "selected" : ""}>Keine Gruppen</option><option value="1" ${gruppenmodus == "1" ? "selected" : ""}>Getrennte Gruppen</option></select></div></div><div class="fitem row"><label class="col-form-label">Gruppierung</label><div class="felement" data-fieldtype="select"><select name="groupingid"><option value="0" ${gruppierung == "0" ? "selected" : ""}>Keine</option><option value="$projektGruppierung" ${gruppierung == projektGruppierung ? "selected" : ""}>ZZ Projektgruppen</option><option value="9" ${gruppierung == "9" ? "selected" : ""}>ZZ Projektgruppen erweitert</option></select></div></div>' : ""}
          <select name="visible"><option value="0" selected>Verborgen</option><option value="1">Sichtbar</option></select>
          <div class="fitem row d-none"><label class="col-form-label">Voraussetzungen als JSON</label><div class="felement" data-fieldtype="textarea"><textarea name="availabilityconditionsjson">${const HtmlEscape().convert(voraussetzung)}</textarea></div></div>
          ${const {'choicegroup', 'lightboxgallery'}.contains(modul) ? '<div class="fitem row"><label class="col-form-label">Änderung</label><div class="felement" data-fieldtype="select"><select name="${modul == 'choicegroup' ? 'allowupdate' : 'captionfull'}"><option value="0" ${erlaubteAenderung == '0' ? 'selected' : ''}>Nein</option><option value="1" ${erlaubteAenderung == '1' ? 'selected' : ''}>Ja</option></select></div></div>' : ''}
          ${modul == 'choicegroup' ? '<div class="fitem row"><label class="col-form-label">Antworten begrenzen</label><div class="felement" data-fieldtype="select"><select name="limitanswers"><option value="0" ${limitAktiv == '0' ? 'selected' : ''}>Deaktivieren</option><option value="1" ${limitAktiv == '1' ? 'selected' : ''}>Aktivieren</option></select></div></div><div class="fitem row"><label class="col-form-label">Allgemeines Limit</label><div class="felement" data-fieldtype="text"><input type="text" name="generallimitation" value="0"></div></div><input type="hidden" name="serializedselectedgroups" value="$ausgewaehlteGruppen"><input type="hidden" name="group_41_limit" value="$gruppenLimit"><input type="hidden" name="group_42_limit" value="$gruppenLimitB"><input type="hidden" name="group_43_limit" value="$gruppenLimitC"><select name="availableGroups" multiple><option value="41" class="grouping">ZZ Gruppierung</option><option value="41" class="group nested">&nbsp;&nbsp;&nbsp;&nbsp;ZZ Gruppe A</option><option value="42" class="group toplevel">ZZ Gruppe B</option><option value="43" class="group toplevel">ZZ Gruppe C</option></select><select name="selectedGroups" multiple></select>' : ''}
          <textarea name="${const {'choicegroup', 'lightboxgallery'}.contains(modul) ? 'introeditor' : 'page'}[text]">${const HtmlEscape().convert(inhalt)}</textarea>
          <input name="${const {'choicegroup', 'lightboxgallery'}.contains(modul) ? 'introeditor' : 'page'}[format]" value="1"><input name="${const {'choicegroup', 'lightboxgallery'}.contains(modul) ? 'introeditor' : 'page'}[itemid]" value="9">
          <input type="submit" name="submitbutton" value="Speichern"></form>''',
          );
        }
        if (bearbeitungsformularFehlt) antwort = seite('');
      } else if (r.uri.path.startsWith('/draftfile.php/')) {
        r.response.statusCode = hintergrundStatus;
        r.response.add(hintergrundBytes);
        await r.response.close();
        return;
      } else if (r.uri.path == '/user/index.php') {
        // Read only to withhold group names (#569).
        antwort = seite(teilnehmendenseite);
      } else if (r.uri.path == '/mod/page/view.php') {
        antwort = seite(
          '<p>Außerhalb des Inhalts</p><main id="region-main"><div class="generalbox center">$inhalt</div></main>',
        );
      } else {
        antwort = seite('ZZ Kurs');
      }
      r.response.headers.contentType = ContentType.html;
      r.response.write(antwort);
      await r.response.close();
    });
  }
}

void main() {
  late TestMoodle extern;
  late Directory ordner;
  late McpDienst dienst;
  late McpTestClient client;
  late Freigaben freigaben;
  late MoodleZugang moodle;
  late Profil profil;

  // Emergency brake: the tests wait for the event itself (an approval opens,
  // the app logs something), not for a point in time. The limit only applies
  // when something really hangs and turns the hang into a clear failure with
  // a diagnosis. It stays below the default timeout of 30 s per test, so this
  // message appears instead of the generic one. Under load the wait for an
  // approval took up to 0.8 s (#481); the earlier limit was 2 s.
  const emergencyBrake = Duration(seconds: 20);

  void logDiagnosis(String what, Stopwatch clock) {
    printOnFailure('$what: ${clock.elapsedMilliseconds} ms elapsed; '
        'open approval: ${freigaben.aktuell?.titel}; waiting behind it: ${freigaben.wartend}');
    printOnFailure('Approval log:\n${freigaben.protokoll.eintraege.map((e) => e.text).join('\n')}');
    printOnFailure('Moodle requests:\n${extern.requests.join('\n')}');
  }

  // Waits until [event] completes, at most [emergencyBrake].
  Future<void> untilEvent(Future<void> event, String what) async {
    final clock = Stopwatch()..start();
    try {
      await event.timeout(emergencyBrake);
    } on TimeoutException {
      logDiagnosis(what, clock);
      fail('$what did not happen within ${emergencyBrake.inSeconds} s (emergency brake)');
    }
  }

  // Waits until an approval opens (with [title], or any). Fails at once with
  // the tool's answer if [call] finishes first, and with a diagnosis if it
  // returns an error or the emergency brake applies. Decide right after it
  // returns, without awaiting I/O first: the approval frist of 150 ms (setUp)
  // runs on a real timer and fires only once the test yields to the event loop.
  Future<void> untilApproval(Future<String> call, {String? title}) async {
    final clock = Stopwatch()..start();
    final opened = Completer<void>();
    void listener() {
      final open = freigaben.aktuell;
      if (open != null && (title == null || open.titel == title) && !opened.isCompleted) {
        opened.complete();
      }
    }

    freigaben.addListener(listener);
    listener();
    try {
      await Future.any([
        opened.future,
        call.then((text) => fail('No approval ${title ?? '(any)'}; the tool answered: $text')),
      ]).timeout(emergencyBrake);
    } on TimeoutException {
      logDiagnosis('Waiting for approval ${title ?? '(any)'}', clock);
      fail('No approval ${title ?? '(any)'} within ${emergencyBrake.inSeconds} s (emergency brake)');
    } catch (_) {
      logDiagnosis('Waiting for approval ${title ?? '(any)'}', clock);
      rethrow;
    } finally {
      freigaben.removeListener(listener);
    }
  }
  Future<void> starten({
    String? kennung,
    String? adresse,
    Set<int> kurse = const {12},
    bool bilder = true,
  }) async {
    final port = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    profil = Profil(
      kennung: 'test',
      name: 'Test',
      adresse: extern.basis.toString(),
      port: port.port,
      mcpName: 'test',
    );
    await port.close();
    dienst = McpDienst(
      Einstellungen(),
      moodle,
      Protokoll(),
      freigaben,
      ordner.path,
      profil: profil,
      testzugang: Testzugang(
        kennung: kennung ?? 'test',
        datei: 'unused.env',
        adresse: adresse ?? profil.adresse,
        kurse: kurse,
        bilder: bilder,
      ),
    );
    await dienst.starten();
    client = McpTestClient(profil.port);
    await client.initialize();
  }

  Future<String> anlegen({int kurs = 12, String name = 'ZZ Probe'}) =>
      client.tool('aktivitaet_anlegen', {
        'kurs': kurs,
        'abschnitt_id': 1,
        'typ': 'page',
        'name': name,
        'ordner': 'entwurf',
      });
  setUp(() async {
    extern = TestMoodle();
    await extern.starten();
    ordner = await Directory.systemTemp.createTemp('moocp-testbetrieb-');
    await Directory('${ordner.path}/entwurf').create();
    await File('${ordner.path}/entwurf/page.html').writeAsString(extern.inhalt);
    freigaben = Freigaben(
      Protokoll(),
      stufe: Bestaetigungen.alle,
      frist: const Duration(milliseconds: 150),
    );
    // Diese Rückleseszenarien legen Zustimmung ausdrücklich im Testtreiber fest.
    freigaben.addListener(() {
      if (freigaben.stufe == Bestaetigungen.keine &&
          freigaben.aktuell?.titel == 'Lernlandkarte ändern?') {
        scheduleMicrotask(() => freigaben.entscheiden(true));
      }
    });
    moodle = await MoodleZugang.fuerTest(
      Protokoll(),
      extern.basis,
      benutzer: 'e.mustermann',
      passwort: 'erfunden',
    );
  });
  tearDown(() async {
    await client.schliessen();
    await dienst.stoppen();
    moodle.abmelden();
    await extern.server.close(force: true);
    await ordner.delete(recursive: true);
  });

  group('Testbetrieb ohne Klicks', () {
    setUp(() {
      testbetriebOhneKlicksFuerTestsSetzen(true);
      addTearDown(() => testbetriebOhneKlicksFuerTestsSetzen(false));
      freigaben.stufe = Bestaetigungen.mittel;
      extern.vorhanden = true;
      extern.kurzname = 'moocp-test-1';
    });

    // Die Seite hat die App nicht selbst angelegt: Ohne den zweiten Schalter
    // fragt das Löschen.
    Future<String> loeschen() => client.tool('loeschen', {'kurs': 12, 'cmid': 70, 'name': extern.name});

    test('gibt im Testkurs das Löschen einer ZZ-Probe frei und sagt es', () async {
      await starten();
      final text = await loeschen();
      expect(text, contains('verified: true'));
      expect(text, contains(testfreigabeHinweis));
      expect(freigaben.testfreigaben, 1);
      expect(freigaben.protokoll.eintraege.map((e) => e.text),
          contains(startsWith('Testbetrieb ohne Klicks, automatisch freigegeben:')));
    });

    for (final (fall, vorbereiten, kurse) in <(String, void Function(), Set<int>)>[
      ('der Kurzname nicht mit moocp-test beginnt', () => extern.kurzname = 'Mathe 7', {12}),
      ('der Kurs nicht gebunden ist', () {}, {13}),
      ('der Name nicht mit ZZ beginnt', () => extern.name = 'Klassenarbeit', {12}),
      ('nur der erste Schalter gebaut ist', () => testbetriebOhneKlicksFuerTestsSetzen(false), {12}),
    ]) {
      test('fragt, wenn $fall', () async {
        vorbereiten();
        await starten(kurse: kurse);
        expect(await loeschen(), contains(nichtAusgefuehrt));
        expect(freigaben.testfreigaben, 0);
      });
    }
  });

  test('Anlegen mit Einrückung 0 verweigert Erfolg bei ignorierter Ausrückung', () async {
    extern.einzug = 1;
    extern.einrueckungIgnorieren = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    final ergebnis = await aktivitaetAnlegen(moodle, freigaben,
        kurs: 12, abschnittId: 1, typ: 'page', name: 'ZZ Probe',
        ordner: 'entwurf', arbeitsordner: ordner.path, einrueckung: 0);
    expect(ergebnis, contains('verified: false'));
    expect(ergebnis, contains('in Moodle jetzt 1'));
  });

  for (final einrueckung in [0, 1]) {
    test('Anlegen prüft die gewünschte Einrückung $einrueckung nach dem Speichern', () async {
      extern.einzug = einrueckung == 0 ? 1 : 0;
      freigaben.stufe = Bestaetigungen.keine;
      await starten();
      final ergebnis = await aktivitaetAnlegen(moodle, freigaben,
          kurs: 12, abschnittId: 1, typ: 'page', name: 'ZZ Probe',
          ordner: 'entwurf', arbeitsordner: ordner.path, einrueckung: einrueckung);
      expect(ergebnis, contains('verified: true'));
      expect(ergebnis, contains('auf $einrueckung gesetzt'));
    });
  }

  Future<void> collaboraLesen() async {
    extern.modul = 'collabora';
    extern.vorhanden = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    expect(
      await client.tool('aktivitaet_lesen', {'cmid': 70}),
      contains('collabora'),
    );
  }

  test(
    'Collabora-Gruppierung wird über MCP geändert und zurückgelesen',
    () async {
      await collaboraLesen();
      final text = await client.tool('aendern', {
        'ordner': 'cm-70',
        'einstellungen': {
          'groupmode': 'Getrennte Gruppen',
          'groupingid': 'ZZ Projektgruppen',
        },
      });
      expect(text, contains('verified: true'));
      expect(extern.gruppierung, '8');
      expect(extern.formularSpeicherungen, 1);
    },
  );

  test('Gruppenwahl: Beschreibung und Option über MCP mit Freigabe speichern', () async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    await starten(kurse: {});
    await client.tool('aktivitaet_lesen', {'cmid': 70});
    await File('${ordner.path}/cm-70/introeditor.html').writeAsString('<p>Neue Beschreibung</p>');
    final aufruf = client.tool('aendern', {'ordner': 'cm-70', 'einstellungen': {'allowupdate': 'Ja'}});
    await untilApproval(aufruf);
    expect(extern.formularSpeicherungen, 0);
    freigaben.entscheiden(true);
    final text = await aufruf;
    expect(text, contains('verified: true'), reason: text);
    expect(extern.inhalt, '<p>Neue Beschreibung</p>');
    expect(extern.erlaubteAenderung, '1');
    expect(extern.ausgewaehlteGruppen, ';41;42');
    expect(extern.gruppenLimit, '3');
  });

  for (final art in ['choicegroup', 'lightboxgallery']) {
    test('$art: Ignorierte Option ist nicht verifiziert', () async {
      extern.modul = art;
      extern.vorhanden = true;
      extern.optionIgnorieren = true;
      freigaben.stufe = Bestaetigungen.keine;
      await starten();
      await client.tool('aktivitaet_lesen', {'cmid': 70});
      final text = await client.tool('aendern', {'ordner': 'cm-70', 'einstellungen': {art == 'choicegroup' ? 'allowupdate' : 'captionfull': 'Ja'}});
      expect(text, contains('verified: false'), reason: text);
      expect(extern.erlaubteAenderung, '0');
    });
    test('$art: Bildänderung hinter größer-Zeichen im Attribut wird abgelehnt', () async {
      extern.modul = art;
      extern.vorhanden = true;
      extern.inhalt = '<p><img alt=">" src="${extern.basis}/draftfile.php/5/user/draft/9/a.png">'
          '<img alt=">" src="${extern.basis}/draftfile.php/5/user/draft/9/b.png"></p>';
      freigaben.stufe = Bestaetigungen.keine;
      await starten();
      await client.tool('aktivitaet_lesen', {'cmid': 70});
      final datei = File('${ordner.path}/cm-70/introeditor.html');
      final vorher = await datei.readAsString();
      await datei.writeAsString(vorher.replaceAll('a.png', 'tausch.png').replaceAll('b.png', 'a.png').replaceAll('tausch.png', 'b.png'));
      final text = await client.tool('aendern', {'ordner': 'cm-70'});
      expect(text, contains('Bilder und Dateien ändern wird nicht unterstützt'), reason: text);
      expect(extern.formularSpeicherungen, 0);
    });
    test('$art: Anlegen über MCP bleibt gesperrt', () async {
      await starten();
      final liste = await client.call('tools/list');
      final tool = (liste['tools'] as List).cast<Map>().singleWhere((t) => t['name'] == 'aktivitaet_anlegen');
      final arten = ((tool['inputSchema'] as Map)['properties'] as Map)['typ'] as Map;
      expect(arten['enum'], isNot(contains(art)));
      final fehler = await client.call('tools/call', {
        'name': 'aktivitaet_anlegen',
        'arguments': {'kurs': 12, 'abschnitt_id': 1, 'typ': art, 'name': 'ZZ Probe', 'ordner': 'entwurf'},
      }, -32602);
      expect(fehler['message'], contains('at typ'));

      expect(extern.formularSpeicherungen, 0);
    });
    test('$art: Auch unreferenzierte Bilddateien werden vor dem Schreiben abgelehnt', () async {
      extern.modul = art;
      extern.vorhanden = true;
      await starten();
      await client.tool('aktivitaet_lesen', {'cmid': 70});
      await Directory('${ordner.path}/cm-70/dateien').create(recursive: true);
      await File('${ordner.path}/cm-70/dateien/neu.png').writeAsBytes([1, 2, 3]);
      final text = await client.tool('aendern', {'ordner': 'cm-70', 'einstellungen': {art == 'choicegroup' ? 'allowupdate' : 'captionfull': 'Ja'}});
      expect(text, contains('Bilder und Dateien ändern wird nicht unterstützt'));
      expect(extern.formularSpeicherungen, 0);
    });
  }

  for (final art in ['choicegroup', 'lightboxgallery', 'collabora']) {
    test('$art: Voraussetzung setzen, ändern und entfernen', () async {
      extern.modul = art;
      extern.vorhanden = true;
      freigaben.stufe = Bestaetigungen.keine;
      await starten();
      await client.tool('aktivitaet_lesen', {'cmid': 70});
      final vorher = extern.inhalt;
      for (final json in [
        '{"op":"&","c":[{"type":"completion","cm":5,"e":1}],"showc":[true]}',
        '{"op":"&","c":[{"type":"completion","cm":6,"e":1}],"showc":[false]}',
        '{"op":"&","c":[],"showc":[]}',
        '{"op":"&","c":[{"type":"completion","cm":5,"e":1}],"showc":[true]}',
        '',
      ]) {
        final text = await client.tool('aendern', {
          'ordner': 'cm-70',
          'einstellungen': {'availabilityconditionsjson': json},
        });
        expect(text, contains('verified: true'), reason: text);
        expect(extern.voraussetzung, json.contains('"c":[]') ? '' : json);
      }
      expect(extern.formularSpeicherungen, 5);
      expect(extern.inhalt, vorher);
      expect(extern.gruppierung, '0');
      if (art == 'choicegroup') {
        expect(extern.ausgewaehlteGruppen, ';41;42');
        expect(extern.gruppenLimit, '3');
      }
    });
    test('$art: Ignoriertes Entfernen ist nicht verifiziert', () async {
      extern.modul = art;
      extern.vorhanden = true;
      extern.optionIgnorieren = true;
      extern.voraussetzung = '{"op":"&","c":[{"type":"completion","cm":5,"e":1}],"showc":[true]}';
      freigaben.stufe = Bestaetigungen.keine;
      await starten();
      await client.tool('aktivitaet_lesen', {'cmid': 70});
      final text = await client.tool('aendern', {
        'ordner': 'cm-70',
        'einstellungen': {'availabilityconditionsjson': ''},
      });
      expect(text, contains('verified: false'), reason: text);
    });
    test('$art: Ignorierte Voraussetzung ist nicht verifiziert', () async {
      extern.modul = art;
      extern.vorhanden = true;
      extern.optionIgnorieren = true;
      freigaben.stufe = Bestaetigungen.keine;
      await starten();
      await client.tool('aktivitaet_lesen', {'cmid': 70});
      final text = await client.tool('aendern', {
        'ordner': 'cm-70',
        'einstellungen': {'availabilityconditionsjson': '{"op":"&","c":[{"type":"completion","cm":5,"e":1}],"showc":[true]}'},
      });
      expect(text, contains('verified: false'), reason: text);
    });
  }

  test('Bildergalerie: Beschreibung und normale Option werden zurückgelesen', () async {
    extern.modul = 'lightboxgallery';
    extern.vorhanden = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    await client.tool('aktivitaet_lesen', {'cmid': 70});
    await File('${ordner.path}/cm-70/introeditor.html').writeAsString('<p>Galeriebeschreibung</p>');
    final text = await client.tool('aendern', {'ordner': 'cm-70', 'einstellungen': {'captionfull': 'Ja'}});
    expect(text, contains('verified: true'), reason: text);
    expect(extern.inhalt, '<p>Galeriebeschreibung</p>');
    expect(extern.erlaubteAenderung, '1');
  });

  test('Gruppenwahl: Geänderte Gruppenauswahl beim Speichern ist nicht verifiziert', () async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    extern.gruppenNachSpeichernAendern = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    await client.tool('aktivitaet_lesen', {'cmid': 70});
    final text = await client.tool('aendern', {'ordner': 'cm-70', 'einstellungen': {'allowupdate': 'Ja'}});
    expect(text, contains('verified: false'), reason: text);
    expect(text, contains('Gruppenauswahl und Gruppenlimits unverändert'));
  });

  test('Gruppenwahl: Das rohe Auswahlfeld zu setzen wird vor dem Schreiben abgelehnt', () async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    await starten();
    await client.tool('aktivitaet_lesen', {'cmid': 70});
    final text = await client.tool('aendern', {'ordner': 'cm-70', 'einstellungen': {'serializedselectedgroups': ';41'}});
    expect(text, contains('nur über die Einstellung gruppenauswahl'));
    expect(extern.formularSpeicherungen, 0);
  });

  test('Gruppenwahl: generallimitation wird vor Freigabe und Schreiben klar abgelehnt', () async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    await starten(kurse: {});
    await client.tool('aktivitaet_lesen', {'cmid': 70});
    var freigabeAngefragt = false;
    freigaben.addListener(() {
      if (freigaben.aktuell != null) {
        freigabeAngefragt = true;
        freigaben.entscheiden(false);
      }
    });
    final text = await client.tool('aendern', {
      'ordner': 'cm-70',
      'einstellungen': {'generallimitation': '5'},
    });
    expect(text, contains('generallimitation'), reason: text);
    expect(text, contains('speichert Moodle nicht'), reason: text);
    expect(text, contains('Browser'), reason: text);
    expect(text, contains('gruppenlimits'), reason: text);
    expect(freigabeAngefragt, isFalse);
    expect(extern.formularSpeicherungen, 0);
    expect(extern.gruppenLimit, '3');
    expect(extern.gruppenLimitB, '0');
  });

  test('Gruppenwahl: limitanswers bleibt änderbar und erhält Gruppenauswahl und Gruppenlimits', () async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    extern.gruppenLimit = '3';
    extern.gruppenLimitB = '5';
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    await client.tool('aktivitaet_lesen', {'cmid': 70});
    final text = await client.tool('aendern', {
      'ordner': 'cm-70',
      'einstellungen': {'limitanswers': 'Aktivieren'},
    });
    expect(text, contains('verified: true'), reason: text);
    expect(extern.formularSpeicherungen, 1);
    expect(extern.limitAktiv, '1');
    expect(extern.ausgewaehlteGruppen, ';41;42');
    expect(extern.gruppenLimit, '3');
    expect(extern.gruppenLimitB, '5');
  });

  Future<String> limitsSetzen(Object wert) async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    final gelesen = await client.tool('aktivitaet_lesen', {'cmid': 70});
    expect(gelesen, contains('Gruppenlimits: ZZ Gruppe A: 3 · ZZ Gruppe B: 0'), reason: gelesen);
    return client.tool('aendern', {'ordner': 'cm-70', 'einstellungen': {'gruppenlimits': wert}});
  }

  test('Gruppenwahl: Limit einer Gruppe nach Name setzen lässt die andere unverändert', () async {
    final text = await limitsSetzen({'ZZ Gruppe B': 2});
    expect(text, contains('verified: true'), reason: text);
    expect(text, contains('wirken erst'), reason: text);
    expect(extern.gruppenLimit, '3');
    expect(extern.gruppenLimitB, '2');
    expect(extern.ausgewaehlteGruppen, ';41;42');
  });

  test('Gruppenwahl: eine Zahl gilt für alle ausgewählten Gruppen, 0 wird benannt', () async {
    final text = await limitsSetzen(0);
    expect(text, contains('verified: true'), reason: text);
    expect(text, contains('niemand eintragen'), reason: text);
    expect(extern.gruppenLimit, '0');
    expect(extern.gruppenLimitB, '0');
  });

  for (final falsch in <Object>[{'ZZ Gruppe C': 2}, {'ZZ Gruppe A': -1}, {'ZZ Gruppe A': 'viele'}, <String, Object>{}]) {
    test('Gruppenwahl: ungültige Gruppenlimits $falsch schreiben nichts', () async {
      final text = await limitsSetzen(falsch);
      expect(text, contains('Nichts gespeichert'), reason: text);
      expect(extern.formularSpeicherungen, 0);
    });
  }

  test('Gruppenwahl: nicht übernommenes Gruppenlimit ist nicht verifiziert', () async {
    extern.limitsIgnorieren = true;
    final text = await limitsSetzen({'ZZ Gruppe B': 2});
    expect(text, contains('verified: false'), reason: text);
  });

  // Eine in einen anderen Kurs kopierte Gruppenwahl: dort ist nichts ausgewählt.
  Future<String> auswahlSetzen(Map<String, Object> einstellungen, {String vorher = '', Bestaetigungen stufe = Bestaetigungen.keine}) async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    extern.ausgewaehlteGruppen = vorher;
    if (vorher.isEmpty) extern.gruppenLimit = extern.gruppenLimitB = '';
    freigaben.stufe = stufe;
    await starten(kurse: stufe == Bestaetigungen.keine ? const {12} : const {});
    await client.tool('aktivitaet_lesen', {'cmid': 70});
    return client.tool('aendern', {'ordner': 'cm-70', 'einstellungen': einstellungen});
  }

  test('Gruppenwahl kopieren: Auswahl nach Namen, Limits je Gruppe und Begrenzung in einem Auftrag', () async {
    final text = await auswahlSetzen({
      'gruppenlimits': {'ZZ Gruppe A': 2, 'ZZ Gruppe C': 5},
      'gruppenauswahl': ['ZZ Gruppe C', 'zz gruppe a'],
      'limitanswers': 'Aktivieren',
    });
    expect(text, contains('verified: true'), reason: text);
    expect(extern.ausgewaehlteGruppen, ';41;43');
    expect(extern.gruppenLimit, '2');
    expect(extern.gruppenLimitC, '5');
    expect(extern.limitAktiv, '1');
  });

  test('Gruppenwahl lesen: Auswahl und Begrenzung stehen in der Zusammenfassung', () async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    await starten();
    final gelesen = await client.tool('aktivitaet_lesen', {'cmid': 70});
    expect(gelesen, contains('Gruppenauswahl: ZZ Gruppe A · ZZ Gruppe B'), reason: gelesen);
    expect(gelesen, contains('Antworten begrenzen'), reason: gelesen);
  });

  test('Gruppenwahl kopieren: fehlende Gruppen werden alle genannt, nichts wird gespeichert', () async {
    final text = await auswahlSetzen({'gruppenauswahl': ['ZZ Gruppe A', 'ZZ Gruppe X', 'ZZ Gruppe Y']});
    expect(text, contains('ZZ Gruppe X, ZZ Gruppe Y'), reason: text);
    expect(text, contains('Rückfrage an die Lehrkraft'), reason: text);
    expect(text, contains('Nichts gespeichert'), reason: text);
    expect(extern.formularSpeicherungen, 0);
  });

  test('Gruppenwahl: Die Gruppierungsüberschrift der Auswahlliste ist keine Gruppe', () async {
    final text = await auswahlSetzen({'gruppenauswahl': ['ZZ Gruppierung']});
    expect(text, contains('Nichts gespeichert'), reason: text);
    expect(extern.formularSpeicherungen, 0);
  });

  for (final falsch in <Object>[<String>[], 'ZZ Gruppe A', ['ZZ Gruppe A', 'ZZ Gruppe A']]) {
    test('Gruppenwahl: ungültige Gruppenauswahl $falsch schreibt nichts', () async {
      final text = await auswahlSetzen({'gruppenauswahl': falsch});
      expect(text, contains('Nichts gespeichert'), reason: text);
      expect(extern.formularSpeicherungen, 0);
    });
  }

  test('Gruppenwahl: Die Freigabe nennt Gruppen, die aus der Auswahl fallen', () async {
    extern.gruppenLimitB = '4';
    final aufruf = auswahlSetzen({'gruppenauswahl': ['ZZ Gruppe A']}, vorher: ';41;42', stufe: Bestaetigungen.mittel);
    await untilApproval(aufruf);
    expect(freigaben.aktuell!.punkte.join('\n'), contains('Aus der Auswahl fallen: ZZ Gruppe B'));
    freigaben.entscheiden(true);
    final text = await aufruf;
    expect(text, contains('verified: true'), reason: text);
    expect(extern.ausgewaehlteGruppen, ';41');
    expect(extern.gruppenLimit, '3');
  });

  test('Gruppenwahl: neu gewählte Gruppe ohne Limit wird bei Begrenzung benannt', () async {
    final text = await auswahlSetzen({'gruppenauswahl': ['ZZ Gruppe A'], 'limitanswers': 'Aktivieren'});
    expect(text, contains('verified: true'), reason: text);
    expect(text, contains('niemand eintragen'), reason: text);
    expect(extern.gruppenLimit, '0');
  });

  test('Gruppenwahl: andere Reihenfolge beim Zurücklesen ist kein Fehler', () async {
    extern.auswahlNachSpeichern = ';43;41';
    final text = await auswahlSetzen({'gruppenauswahl': ['ZZ Gruppe A', 'ZZ Gruppe C']});
    expect(text, contains('verified: true'), reason: text);
  });

  test('Gruppenwahl: nicht übernommene Gruppenauswahl ist nicht verifiziert', () async {
    extern.auswahlNachSpeichern = ';41';
    final text = await auswahlSetzen({'gruppenauswahl': ['ZZ Gruppe A', 'ZZ Gruppe C']});
    expect(text, contains('verified: false'), reason: text);
  });

  for (final zustimmen in [false, true]) {
    test('Gruppenwahl: ${zustimmen ? 'Gruppenänderung während Freigabe' : 'Ablehnung'} verhindert Speichern', () async {
      extern.modul = 'choicegroup';
      extern.vorhanden = true;
      await starten(kurse: {});
      await client.tool('aktivitaet_lesen', {'cmid': 70});
      final aufruf = client.tool('aendern', {'ordner': 'cm-70', 'einstellungen': {'allowupdate': 'Ja'}});
      await untilApproval(aufruf);
      if (zustimmen) extern.gruppenLimit = '7';
      freigaben.entscheiden(zustimmen);
      final text = await aufruf;
      expect(text, contains(zustimmen ? 'Gruppenauswahl oder Gruppenlimits seit dem Lesen geändert' : 'Nicht ausgeführt'));
      expect(extern.formularSpeicherungen, 0);
      expect(extern.erlaubteAenderung, '0');
    });
  }

  test('Gruppenwahl: Gruppenmodus und Gruppierung werden über MCP geändert und zurückgelesen', () async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    final gelesen = await client.tool('aktivitaet_lesen', {'cmid': 70});
    expect(gelesen, contains('choicegroup'));
    expect(gelesen, contains('Beschreibung und normale Optionen'));
    final text = await client.tool('aendern', {
      'ordner': 'cm-70',
      'einstellungen': {'groupmode': 'Getrennte Gruppen', 'groupingid': 'ZZ Projektgruppen'},
    });
    expect(text, contains('verified: true'), reason: text);
    expect(extern.gruppierung, '8');
    expect(extern.formularSpeicherungen, 1);
  });

  test('Gruppenwahl: Ändert Moodle beim Speichern etwas anderes, ist das nicht verifiziert', () async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    extern.inhaltNachSpeichernAendern = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    await client.tool('aktivitaet_lesen', {'cmid': 70});
    final text = await client.tool('aendern', {
      'ordner': 'cm-70',
      'einstellungen': {'groupingid': 'ZZ Projektgruppen'},
    });
    expect(text, contains('verified: false'), reason: text);
    expect(text, contains('übrige Felder unverändert'));
    expect(text, contains('introeditor[text]'));
  });

  test('Gruppenwahl: Nicht gemessene Optionen bleiben gesperrt', () async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    await client.tool('aktivitaet_lesen', {'cmid': 70});
    final text = await client.tool('aendern', {
      'ordner': 'cm-70',
      'einstellungen': {'visible': 'Sichtbar'},
    });
    expect(text, contains('Nur Beschreibung und normale Optionen'));
    expect(extern.formularSpeicherungen, 0);
  });

  test('Gruppenwahl ohne Gruppenmodus/Gruppierung: reine Beschreibungsänderung gelingt', () async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    extern.gruppenFelderAnzeigen = false;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    await client.tool('aktivitaet_lesen', {'cmid': 70});
    await File('${ordner.path}/cm-70/introeditor.html').writeAsString('<p>Aktualisierte Beschreibung</p>');
    final text = await client.tool('aendern', {'ordner': 'cm-70'});
    expect(text, contains('verified: true'), reason: text);
    expect(extern.formularSpeicherungen, 1);
    expect(extern.inhalt, '<p>Aktualisierte Beschreibung</p>');
    expect(extern.ausgewaehlteGruppen, ';41;42');
    expect(extern.gruppenLimit, '3');
  });

  for (final feld in ['groupmode', 'groupingid']) {
    test('Gruppenwahl ohne Gruppenmodus/Gruppierung: $feld setzen scheitert klar ohne zu schreiben', () async {
      extern.modul = 'choicegroup';
      extern.vorhanden = true;
      extern.gruppenFelderAnzeigen = false;
      freigaben.stufe = Bestaetigungen.keine;
      await starten();
      await client.tool('aktivitaet_lesen', {'cmid': 70});
      final text = await client.tool('aendern', {
        'ordner': 'cm-70',
        'einstellungen': {feld: feld == 'groupmode' ? 'Getrennte Gruppen' : 'ZZ Projektgruppen'},
      });
      expect(text, contains('Einstellung „$feld" gibt es in diesem Formular nicht'), reason: text);
      expect(extern.formularSpeicherungen, 0);
    });
  }

  for (final vorherDa in [false, true]) {
    test('Gruppenwahl: ${vorherDa ? 'verschwindende' : 'neu auftauchende'} Gruppenfelder während Freigabe brechen ab', () async {
      extern.modul = 'choicegroup';
      extern.vorhanden = true;
      extern.gruppenFelderAnzeigen = vorherDa;
      await starten(kurse: {});
      await client.tool('aktivitaet_lesen', {'cmid': 70});
      await File('${ordner.path}/cm-70/introeditor.html').writeAsString('<p>Aktualisierte Beschreibung</p>');
      final aufruf = client.tool('aendern', {'ordner': 'cm-70'});
      await untilApproval(aufruf);
      extern.gruppenFelderAnzeigen = !vorherDa;
      freigaben.entscheiden(true);
      final text = await aufruf;
      expect(text, contains('Die Gruppeneinstellungen haben sich seit dem Planen geändert'), reason: text);
      expect(extern.formularSpeicherungen, 0);
    });
  }

  test('Gruppenwahl ohne Gruppenmodus/Gruppierung: beim Rücklesen auftauchende Gruppenfelder sind nicht verifiziert', () async {
    extern.modul = 'choicegroup';
    extern.vorhanden = true;
    extern.gruppenFelderAnzeigen = false;
    extern.gruppenFelderNachSpeichern = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    await client.tool('aktivitaet_lesen', {'cmid': 70});
    await File('${ordner.path}/cm-70/introeditor.html').writeAsString('<p>Aktualisierte Beschreibung</p>');
    final text = await client.tool('aendern', {'ordner': 'cm-70'});
    expect(text, contains('verified: false'), reason: text);
    expect(text, contains('exakter Wert groupmode'));
    expect(text, contains('exakter Wert groupingid'));
  });

  test(
    'Collabora meldet ignorierte Gruppierung als nicht verifiziert',
    () async {
      await collaboraLesen();
      extern.gruppierungIgnorieren = true;
      final text = await client.tool('aendern', {
        'ordner': 'cm-70',
        'einstellungen': {'groupingid': 'ZZ Projektgruppen'},
      });
      expect(text, contains('verified: false'));
      expect(extern.gruppierung, '0');
    },
  );

  test('Collabora verifiziert keine andere Gruppierung mit ähnlichem Namen', () async {
    await collaboraLesen();
    extern.gruppierung = '9';
    await client.tool('aktivitaet_lesen', {'cmid': 70});
    extern.gruppierungIgnorieren = true;
    final text = await client.tool('aendern', {'ordner': 'cm-70', 'einstellungen': {'groupingid': 'ZZ Projektgruppen'}});
    expect(text, contains('verified: false'));
    expect(extern.gruppierung, '9');
  });

  test('Collabora bindet die freigegebene Gruppierung an ihre ID', () async {
    await collaboraLesen();
    freigaben.stufe = Bestaetigungen.alle;
    freigaben.addListener(() {
      if (freigaben.aktuell?.offen != true) return;
      extern.projektGruppierung = '10';
      scheduleMicrotask(() => freigaben.entscheiden(true));
    });
    final text = await client.tool('aendern', {'ordner': 'cm-70', 'einstellungen': {'groupingid': 'ZZ Projektgruppen'}});
    expect(text, isNot(contains('verified: true')));
    expect(extern.formularSpeicherungen, 0);
  });

  test('Collabora bricht ab, wenn sich die Gruppierung während der Freigabe ändert', () async {
    await collaboraLesen();
    freigaben.stufe = Bestaetigungen.alle;
    freigaben.addListener(() {
      if (freigaben.aktuell?.offen != true) return;
      extern.gruppierung = '9';
      scheduleMicrotask(() => freigaben.entscheiden(true));
    });
    final text = await client.tool('aendern', {'ordner': 'cm-70', 'einstellungen': {'groupingid': 'ZZ Projektgruppen'}});
    expect(text, isNot(contains('verified: true')));
    expect(extern.formularSpeicherungen, 0);
    expect(extern.gruppierung, '9');
  });

  test('Eine fehlende Gruppierung bricht nicht still ab, sondern stellt die Rückfrage', () async {
    await collaboraLesen();
    final text = await client.tool('aendern', {
      'ordner': 'cm-70',
      'einstellungen': {'groupmode': 'Getrennte Gruppen', 'groupingid': 'ZZ Gibt es nicht'},
    });
    expect(
      text,
      allOf(
        contains('Rückfrage an die Lehrkraft'),
        contains('„ZZ Gibt es nicht" gibt es in Kurs 12 nicht'),
        contains('ZZ Projektgruppen'),
        contains('gruppierung_anlegen'),
        contains('Nichts gespeichert'),
      ),
    );
    expect(extern.formularSpeicherungen, 0);
    expect(extern.gruppierung, '0');
  });

  for (final fall in [
    'Text',
    'Name',
    'unbekannte Gruppierung',
    'neu speichern',
    'Kurswechsel',
    'Namenswechsel',
    'Aktivitätsartwechsel',
    'Ablehnung',
    'Standwechsel',
  ]) {
    test('Collabora: $fall führt zu keiner Speicherung', () async {
      await collaboraLesen();
      final args = <String, Object?>{
        'ordner': 'cm-70',
        'einstellungen': {'groupingid': 'ZZ Projektgruppen'},
      };
      if (fall == 'Text') {
        await File('${ordner.path}/cm-70/page.html')
            .writeAsString('<p>Unbeauftragter Inhalt</p>');
      }
      if (fall == 'Name') args['einstellungen'] = {'name': 'Anders'};
      if (fall == 'unbekannte Gruppierung') {
        args['einstellungen'] = {'groupingid': 'Fremde Gruppierung'};
      }
      if (fall == 'neu speichern') args['neu_speichern'] = true;
      if (fall == 'Kurswechsel') extern.objektKurs = 13;
      if (fall == 'Namenswechsel') extern.name = 'ZZ Anders';
      if (fall == 'Aktivitätsartwechsel') extern.modul = 'page';
      if (fall == 'Ablehnung' || fall == 'Standwechsel') {
        freigaben.stufe = Bestaetigungen.alle;
        freigaben.addListener(() {
          if (freigaben.aktuell?.offen != true) return;
          if (fall == 'Standwechsel') extern.gruppierung = '8';
          scheduleMicrotask(() => freigaben.entscheiden(fall != 'Ablehnung'));
        });
      }
      final text = await client.tool('aendern', args);
      expect(text, isNot(contains('verified: true')));
      expect(extern.formularSpeicherungen, 0);
    });
  }

  test('eigene ZZ-Textseite wird über MCP angelegt, geändert, zurückgelesen und aufgeräumt', () async {
    await starten();
    expect(await anlegen(), contains('verified: true'));
    await File('${ordner.path}/cm-70/page.html')
        .writeAsString('<h3>ZZ Probe</h3><p>Nachher</p>');
    expect(
      await client.tool('aendern', {'ordner': 'cm-70'}),
      contains('verified: true'),
    );
    expect(
      await client.tool('aktivitaet_lesen', {'cmid': 70}),
      contains('Gelesen: ZZ Probe'),
    );
    expect(
      await File('${ordner.path}/cm-70/page.html').readAsString(),
      contains('Nachher'),
    );
    expect(
      await client.tool('loeschen', {
        'kurs': 12,
        'cmid': 70,
        'name': 'ZZ Probe',
      }),
      contains('verified: true'),
    );
    expect(
      await client.tool('kurs_uebersicht', {'kurs': 12}),
      isNot(contains('ZZ Probe')),
    );
  });

  test('Übergabe-Bitte eines Schutzdienstes geht auch im Testbetrieb an die Lehrkraft', () async {
    await starten();
    expect(await anlegen(), contains('verified: true'));
    final automatischVorher = freigaben.testfreigaben;
    await File('${ordner.path}/cm-70/page.html')
        .writeAsString('<h3>ZZ Probe</h3><p>Nachher</p>');
    extern.schutzPruefung = true;
    // Die Lehrkraft lässt es: Entscheiden darf nur sie, nicht die Testautomatik.
    final dialoge = <String>[];
    freigaben.addListener(() {
      final a = freigaben.aktuell;
      if (a == null || !a.offen) return;
      dialoge.add(a.titel);
      scheduleMicrotask(() => freigaben.entscheiden(false));
    });
    final text = await client.tool('aendern', {'ordner': 'cm-70'});
    expect(
      dialoge.where((t) => t.startsWith('Bitte selbst in Moodle speichern')),
      isNotEmpty,
      reason: 'Die Bitte landet im normalen Dialog: $dialoge',
    );
    expect(
      freigaben.testfreigaben,
      automatischVorher + 1,
      reason: 'Automatisch geht nur „Änderung speichern?", nicht die Bitte',
    );
    expect(text, contains('gelassen'), reason: text);
    expect(text, isNot(contains('verified: true')));
  });

  for (final fall in <String, String?>{
    'mit Suchklasse und Suchpfad': 'class="mform searchform-navbar" action="/search/index.php"',
    'ohne Suchleiste': null,
    'nur mit Suchpfad, Installationspräfix und Query': 'class="mform" action="/moodle/search/index.php?context=55"',
    'nur mit Suchklasse': 'class="mform searchform-navbar" action="/suche"',
  }.entries) {
    test('Aktivität ${fall.key} wird über MCP gelesen und geändert', () async {
      extern.globaleSuche = fall.value != null;
      if (fall.value != null) extern.suchformularAttribute = fall.value!;
      extern.vorhanden = true;
      freigaben.stufe = Bestaetigungen.keine;
      await starten();
      final gelesen = await client.tool('aktivitaet_lesen', {'cmid': 70});
      expect(gelesen, contains('Gelesen: ZZ Probe (page, cmid 70, Kurs 12)'));
      final datei = File('${ordner.path}/cm-70/page.html');
      expect(await datei.readAsString(), contains('Vorher'));
      await datei.writeAsString('<h3>ZZ Probe</h3><p>Nachher</p>');
      final gespeichert = await client.tool('aendern', {'ordner': 'cm-70'});
      expect(gespeichert, contains('verified: true'));
      expect(extern.inhalt, '<h3>ZZ Probe</h3><p>Nachher</p>');
    });
  }

  test('globale Suche allein wird nicht als Bearbeitungsformular gemeldet', () async {
    extern.globaleSuche = true;
    extern.bearbeitungsformularFehlt = true;
    extern.vorhanden = true;
    await starten();
    final gelesen = await client.tool('aktivitaet_lesen', {'cmid': 70});
    expect(gelesen, contains('kein Bearbeitungsformular'));
    expect(gelesen, isNot(contains('Gelesen:')));
  });

  test(
    'von Moodle neu geschriebene Ortsbeschriftung ist kein Rücklesefehler',
    () async {
      extern.lernlandkarteVorhanden = true;
      extern.ortsbeschriftungNeuSchreiben = true;
      extern.hintergrundDatum = 1000;
      extern.svg =
          '<svg><circle id="p1"/><title id="titlep1">Etikett 0</title></svg>';
      freigaben.stufe = Bestaetigungen.keine;
      await starten();
      final geschrieben = await client.tool(
        'lernlandkarte_verknuepfungen_setzen',
        {
          'cmid': 71,
          'name': 'ZZ Karte',
          'zuordnungen': [
            {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
          ],
        },
      );
      expect(extern.svg, contains('ZZ Ziel'));
      expect(geschrieben, contains('verified: true'));
    },
  );

  test(
    'nur der erwartete Zielname darf eine Ortsbeschriftung ersetzen',
    () async {
      extern.lernlandkarteVorhanden = true;
      extern.ortsbeschriftungNeuSchreiben = true;
      extern.ortsbeschriftungNachSpeichern = 'ZZ Ziel';
      extern.placestore = '{"places":[{"id":"p1","linkedActivity":70},{"id":"p2","linkedActivity":70}],"paths":[{"id":"w1","from":"p1","to":"p2"}],"startingplaces":[],"targetplaces":[]}';
      extern.svg = '<svg><circle id="p1"/><text id="freie">Bleibt</text><title id="titlep1">Alt</title><title id="titlep2">Unverändert</title></svg>';
      freigaben.stufe = Bestaetigungen.keine;
      await starten();
      final geschrieben = await client.tool(
        'lernlandkarte_verknuepfungen_setzen',
        {
          'cmid': 71,
          'name': 'ZZ Karte',
          'zuordnungen': [
            {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
          ],
        },
      );
      expect(extern.svg, contains('<text id="freie">Bleibt</text>'));
      expect(extern.svg, contains('<title id="titlep2">Unverändert</title>'));
      expect(geschrieben, contains('verified: true'));
    },
  );

  test('leere oder falsche Ortsbeschriftung wird nicht verified', () async {
    await starten();
    for (final label in ['', 'falsch']) {
      extern.lernlandkarteVorhanden = true;
      extern.ortsbeschriftungNeuSchreiben = true;
      extern.ortsbeschriftungNachSpeichern = label;
      extern.placestore = '{"places":[{"id":"p1","linkedActivity":70}],"paths":[{"id":"w1","from":"p1","to":"p1"}],"startingplaces":["p1"],"targetplaces":[]}';
      extern.svg =
          '<svg><circle id="p1"/><title id="titlep1">Alt</title></svg>';
      freigaben.stufe = Bestaetigungen.keine;
      final geschrieben = await client.tool(
        'lernlandkarte_verknuepfungen_setzen',
        {
          'cmid': 71,
          'name': 'ZZ Karte',
          'zuordnungen': [
            {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
          ],
        },
      );
      expect(geschrieben, contains('verified: false'));
    }
  });

  test('Beschreibung mit eingebettetem Bild bleibt bei wechselnder Draft-ID prüfbar', () async {
    extern.lernlandkarteVorhanden = true;
    extern.ortsbeschriftungNeuSchreiben = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    final geschrieben = await client.tool(
      'lernlandkarte_verknuepfungen_setzen',
      {
        'cmid': 71,
        'name': 'ZZ Karte',
        'zuordnungen': [
          {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
        ],
      },
    );
    expect(geschrieben, contains('verified: true'));
  });

  test('echter Textwechsel in der Beschreibung wird nicht verified', () async {
    extern.lernlandkarteVorhanden = true;
    extern.ortsbeschriftungNeuSchreiben = true;
    extern.introTextNachSpeichernAendern = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    final geaendert = await client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': 71,
      'name': 'ZZ Karte',
      'zuordnungen': [
        {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
      ],
    });
    expect(geaendert, contains('verified: false'));
  });

  Future<String> hintergrundSetzen() async {
    extern.lernlandkarteVorhanden = true;
    extern.ortsbeschriftungNeuSchreiben = true;
    extern.hintergrundDatum = 1000;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    return client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': 71,
      'name': 'ZZ Karte',
      'zuordnungen': [
        {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
      ],
    });
  }

  test('Hintergrund neu abgelegt, gleiche Bytes: verified', () async {
    expect(await hintergrundSetzen(), contains('verified: true'));
  });

  test('Hintergrund mit ausgetauschten Bytes: nicht verified', () async {
    extern.hintergrundBytesNachSpeichern = [9, 9, 9];
    expect(await hintergrundSetzen(), contains('verified: false'));
  });

  test('Hintergrund nicht lesbar: nicht verified', () async {
    extern.hintergrundStatus = 500;
    expect(await hintergrundSetzen(), contains('verified: false'));
  });

  test('Hintergrund zu groß zum Lesen: nicht verified', () async {
    extern.hintergrundGroesse = 500 * 1048576;
    expect(await hintergrundSetzen(), contains('verified: false'));
  });

  test('Lernlandkarte wird über MCP gelesen, ein Ziel freigegeben geschrieben und zurückgelesen', () async {
    extern.lernlandkarteVorhanden = true;
    extern.ortsbeschriftungNeuSchreiben = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    final gelesen = await client.tool('aktivitaet_lesen', {'cmid': 71});
    expect(gelesen, contains('Ort p1'));
    expect(gelesen, contains('Aktivität 70'));
    final geschrieben = await client.tool(
      'lernlandkarte_verknuepfungen_setzen',
      {
        'cmid': 71,
        'name': 'ZZ Karte',
        'zuordnungen': [
          {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
        ],
      },
    );
    expect(geschrieben, contains('verified: true'));
    expect(
      (jsonDecode(extern.placestore) as Map)['places'][0]['linkedActivity'],
      72,
    );
    final stale = await client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': 71,
      'name': 'ZZ Karte',
      'zuordnungen': [
        {'ort': 'p1', 'aktuell': 70, 'ziel': 70},
      ],
    });
    expect(stale, contains('seit dem Lesen anders'));
    expect((jsonDecode(extern.placestore) as Map)['paths'], [
      {'id': 'w1', 'from': 'p1', 'to': 'p1'},
    ]);
  });

  test('eigene ZZ-Lernlandkarte wird verborgen über MCP angelegt und zurückgelesen', () async {
    extern.lernlandkarteAnlegen = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    await Directory('${ordner.path}/karte').create();
    await File('${ordner.path}/karte/lernlandkarte.json').writeAsString(
      jsonEncode({
        'orte': [
          {'id': 'p1', 'x': 120, 'y': 280, 'titel': 'Start'},
          {'id': 'p2', 'x': 880, 'y': 280, 'titel': 'Ziel'},
        ],
        'wege': [
          {'von': 'p1', 'nach': 'p2'},
        ],
      }),
    );
    final angelegt = await client.tool('aktivitaet_anlegen', {
      'kurs': 12,
      'abschnitt_id': 1,
      'typ': 'learningmap',
      'name': 'ZZ Karte',
      'ordner': 'karte',
    });
    expect(angelegt, contains('verified: true'));
    expect(angelegt, contains('verborgen'));
    expect(extern.lernlandkarteSpeicherungen, 1);
    expect(extern.kartenSichtbar, '0');
    expect(
      await client.tool('aktivitaet_lesen', {'cmid': 71}),
      contains('Lernlandkarte (2 Orte, 1 Wege)'),
    );
    expect(extern.svg, contains('id="p2"'));
    expect((jsonDecode(extern.placestore) as Map)['startingplaces'], ['p1']);
    extern.ortsbeschriftungNeuSchreiben = true;
    final link = await client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': 71,
      'name': 'ZZ Karte',
      'zuordnungen': [
        {'ort': 'p1', 'aktuell': 0, 'ziel': 72},
      ],
    });
    expect(link, contains('verified: true'));
    expect(
      ((jsonDecode(extern.placestore) as Map)['places'] as List)
          .first['linkedActivity'],
      72,
    );
  });

  test(
    'fehlendes Ziel und abgelehnte Freigabe ändern die Karte nicht',
    () async {
      extern.lernlandkarteVorhanden = true;
      await starten();
      final fehlend = await client.tool('lernlandkarte_verknuepfungen_setzen', {
        'cmid': 71,
        'name': 'ZZ Karte',
        'zuordnungen': [
          {'ort': 'p1', 'aktuell': 70, 'ziel': 999},
        ],
      });
      expect(fehlend, contains('keine vorhandene Aktivität'));

      final aufruf = client.tool('lernlandkarte_verknuepfungen_setzen', {
        'cmid': 71,
        'name': 'ZZ Karte',
        'zuordnungen': [
          {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
        ],
      });
      await untilApproval(aufruf, title: 'Lernlandkarte ändern?');
      freigaben.entscheiden(false);
      expect(await aufruf, contains('Nicht ausgeführt'));
      expect(extern.lernlandkarteSpeicherungen, 0);
      expect(
        (jsonDecode(extern.placestore) as Map)['places'][0]['linkedActivity'],
        70,
      );
    },
  );

  test(
    'entferntes Ziel während der Freigabe wird vor dem POST erkannt',
    () async {
      extern.lernlandkarteVorhanden = true;
      await starten();
      final aufruf = client.tool('lernlandkarte_verknuepfungen_setzen', {
        'cmid': 71,
        'name': 'ZZ Karte',
        'zuordnungen': [
          {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
        ],
      });
      await untilApproval(aufruf, title: 'Lernlandkarte ändern?');
      expect(freigaben.aktuell!.punkte.join('\n'), contains('ZZ Ziel'));
      expect(freigaben.aktuell!.punkte.join('\n'), contains('ZZ Kurs'));
      expect(freigaben.aktuell!.punkte.join('\n'), contains('cmid 70'));
      expect(freigaben.aktuell!.punkte.join('\n'), contains('cmid 72'));
      extern.entferneNeuesKartenziel = true;
      freigaben.entscheiden(true);
      final ergebnis = await aufruf;

      expect(ergebnis, matches(RegExp('[Ss]eit der Freigabe')));
      expect(extern.lernlandkarteSpeicherungen, 0);
    },
  );

  test(
    'geänderte Karteneinstellung während der Freigabe verhindert den POST',
    () async {
      extern.lernlandkarteVorhanden = true;
      await starten();
      final aufruf = client.tool('lernlandkarte_verknuepfungen_setzen', {
        'cmid': 71,
        'name': 'ZZ Karte',
        'zuordnungen': [
          {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
        ],
      });
      await untilApproval(aufruf, title: 'Lernlandkarte ändern?');
      extern.karteneinstellung = 'zwischenzeitlich geändert';
      freigaben.entscheiden(true);
      expect(await aufruf, matches(RegExp('[Ss]eit der Freigabe')));
      expect(extern.lernlandkarteSpeicherungen, 0);
    },
  );

  test('Kurswechsel während der Freigabe verhindert den POST', () async {
    extern.lernlandkarteVorhanden = true;
    await starten();
    final aufruf = client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': 71,
      'name': 'ZZ Karte',
      'zuordnungen': [
        {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
      ],
    });
    await untilApproval(aufruf, title: 'Lernlandkarte ändern?');
    extern.kartenkurs = 34;
    freigaben.entscheiden(true);
    expect(await aufruf, matches(RegExp('[Ss]eit der Freigabe')));
    expect(extern.lernlandkarteSpeicherungen, 0);
  });

  test(
    'mehrdeutige Ortskennung wird über MCP vor einer Freigabe abgelehnt',
    () async {
      extern.lernlandkarteVorhanden = true;
      extern.doppelterOrt = true;
      await starten();
      final ergebnis = await client.tool(
        'lernlandkarte_verknuepfungen_setzen',
        {
          'cmid': 71,
          'name': 'ZZ Karte',
          'zuordnungen': [
            {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
          ],
        },
      );
      expect(ergebnis, contains('fehlt oder kommt mehrfach vor'));
      expect(extern.lernlandkarteSpeicherungen, 0);
      expect(freigaben.aktuell, isNull);
    },
  );

  test('ungeklärtes Altziel steht ausdrücklich in der Freigabe', () async {
    extern.lernlandkarteVorhanden = true;
    extern.placestore = extern.placestore.replaceFirst(
      '"linkedActivity":70',
      '"linkedActivity":404',
    );
    await starten();
    final aufruf = client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': 71,
      'name': 'ZZ Karte',
      'zuordnungen': [
        {'ort': 'p1', 'aktuell': 404, 'ziel': 72},
      ],
    });
    await untilApproval(aufruf, title: 'Lernlandkarte ändern?');
    expect(
      freigaben.aktuell!.punkte.join('\n'),
      contains('ungeklärtes Ziel cm 404'),
    );
    freigaben.entscheiden(false);
    expect(await aufruf, contains('Nicht ausgeführt'));
  });

  test('veränderte SVG-Rückleseprobe bleibt unverifiziert', () async {
    extern.lernlandkarteVorhanden = true;
    extern.svgBeimRuecklesenAendern = true;
    freigaben.stufe = Bestaetigungen.keine;
    await starten();
    final ergebnis = await client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': 71,
      'name': 'ZZ Karte',
      'zuordnungen': [
        {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
      ],
    });
    expect(ergebnis, contains('verified: false'));
  });

  test(
    'veränderte Einstellung nach dem Schreiben bleibt unverifiziert',
    () async {
      extern.lernlandkarteVorhanden = true;
      extern.einstellungBeimRuecklesenAendern = true;
      freigaben.stufe = Bestaetigungen.keine;
      await starten();
      final ergebnis = await client.tool(
        'lernlandkarte_verknuepfungen_setzen',
        {
          'cmid': 71,
          'name': 'ZZ Karte',
          'zuordnungen': [
            {'ort': 'p1', 'aktuell': 70, 'ziel': 72},
          ],
        },
      );
      expect(ergebnis, contains('verified: false'));
    },
  );
  for (final fall in ['Profil', 'Adresse', 'Kurs', 'Name']) {
    test('falscher $fall erhält keine automatische Schreibfreigabe', () async {
      await starten(
        kennung: fall == 'Profil' ? 'fremd' : null,
        adresse: fall == 'Adresse' ? 'https://fremd.schule.example' : null,
        kurse: fall == 'Kurs' ? {34} : {12},
      );
      expect(
        await anlegen(name: fall == 'Name' ? 'Fremde Seite' : 'ZZ Probe'),
        contains('Nicht ausgeführt'),
      );
      expect(
        await client.tool('kurs_uebersicht', {'kurs': 12}),
        isNot(contains('cmid 70')),
      );
      expect(freigaben.testfreigaben, 0);
    });
  }

  test('vorhandene fremde ZZ-Seite wird nicht automatisch gelöscht', () async {
    extern.vorhanden = true;
    await starten();
    expect(
      await client.tool('loeschen', {
        'kurs': 12,
        'cmid': 70,
        'name': 'ZZ Probe',
      }),
      nichtAusgefuehrt,
    );
    expect(
      await client.tool('kurs_uebersicht', {'kurs': 12}),
      contains('ZZ Probe'),
    );
    expect(freigaben.testfreigaben, 0);
  });

  for (final fall in ['Inhalt', 'Kurs', 'Name']) {
    test(
      'nachträglich fremder $fall hebt die automatische Objektfreigabe auf',
      () async {
        await starten();
        expect(await anlegen(), contains('verified: true'));
        switch (fall) {
          case 'Inhalt':
            extern.inhalt = '<p>Fremder Inhalt</p>';
          case 'Kurs':
            extern.objektKurs = 34;
          case 'Name':
            extern.name = 'ZZ Fremd';
        }
        expect(
          await client.tool('loeschen', {
            'kurs': 12,
            'cmid': 70,
            'name': extern.name,
          }),
          nichtAusgefuehrt,
        );
        expect(
          await client.tool('kurs_uebersicht', {'kurs': 12}),
          contains(extern.name),
        );
        expect(
          freigaben.testfreigaben,
          1,
          reason: 'Nur das Anlegen war automatisch freigegeben',
        );
      },
    );
  }
  test(
    'MCP-Abbruch während der Vorprüfung erzeugt keine automatische Probe',
    () async {
      await starten();
      extern.wartet = Completer<void>();
      extern.fortsetzen = Completer<void>();
      final beendet = Completer<void>();
      void protokollGeaendert() {
        if (!beendet.isCompleted &&
            freigaben.protokoll.eintraege.any(
              (e) => e.text == 'Die KI wartet nicht mehr -- nicht gespeichert',
            )) {
          beendet.complete();
        }
      }

      freigaben.protokoll.addListener(protokollGeaendert);
      // Nach MCP-Abbruch gibt es keine Antwort mehr. Der echte Protokolleintrag
      // synchronisiert nur das Ende; das Ergebnis prüfen wir erneut über MCP.
      final verworfen = anlegen().then<void>(
        (_) {},
        onError: (Object e) {
          if (e is! HttpException && e is! SocketException) throw e;
        },
      );
      await untilEvent(extern.wartet!.future, 'The preliminary check reaching Moodle');
      await client.notification('notifications/cancelled', {
        'requestId': client.id,
        'reason': 'Testabbruch',
      });
      extern.fortsetzen!.complete();
      await untilEvent(beendet.future, 'The log entry for the cancelled call');
      freigaben.protokoll.removeListener(protokollGeaendert);
      expect(
        await client.tool('kurs_uebersicht', {'kurs': 12}),
        isNot(contains('ZZ Probe')),
      );
      expect(freigaben.testfreigaben, 0);
      await client.schliessen();
      await verworfen;
    },
  );
}
