// Ein Thema samt Lernlandkarte in mehrere Zielkurse verteilen.
// Hauptprüfgrenze ist der öffentliche MCP-Aufruf `uebertragen` mit allen echten
// internen Abläufen (Sichern, Prüfen, Wiederherstellen, Verbergen, Kartenerfassung,
// Neuverknüpfung, Rücklesen, Protokoll); nur Moodle ist ein lokaler HTTP-Server
// mit erfundenen Daten. Der Server kopiert wirklich: Jedes Ziel bekommt neue,
// fortlaufende Aktivitätsnummern, in jedem zweiten Ziel in umgekehrter Reihenfolge.
//
// Zeitgrenze: Die meisten Tests fahren vollständige Übertragungen (Sichern,
// Prüfen, Wiederherstellen, Rücklesen). Unter Last kann dafür die Standardgrenze
// von 30 Sekunden zu knapp sein. Die Reihenfolge bestimmen Completer, nicht
// Wartezeiten. Die gemeinsame Grenze gilt zur Vereinfachung auch für die
// kürzeren Zielkontext- und Verknüpfungstests ohne Wiederherstellung; dort
// werden dadurch hängende Tests später erkannt.
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/mcp/mcp_dienst.dart';
import 'package:moocp/moodle/ordner_aendern.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/schreibdatensatz.dart';
import 'package:moocp/profil.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/testzugang.dart';
import 'package:path/path.dart' as p;

import 'hilfen/basispfad.dart';
import 'hilfen/fake_anmelde_browser.dart';
import 'hilfen/map_skeleton.dart';
import 'hilfen/notbremse.dart';
import 'mcp_client.dart';

class _Akt {
  _Akt(
    this.cmid,
    this.kurs,
    this.abschnitt,
    this.modul,
    this.name, {
    this.sichtbar = true,
    this.placestore,
  });

  final int cmid;
  final int kurs;
  final int abschnitt;
  final String modul;
  String name;
  bool sichtbar;
  String? placestore;
  String intro = '';
  String? html;
  String format = '1';
  bool backgroundImage = false;
  int? completionMinute;
  String? completion;
  bool completionFrozen = false;
  bool completionDisabled = false;
  String? gradePass;
  bool gradePassFrozen = false;
  String? idnummer;
  String svgcode =
      '<svg><circle id="p1" cx="120"/><circle id="p2" cx="480"/><title id="titlep1">ZZ Karte</title><text id="textp1">ZZ Karte</text><title id="titlep2">ZZ Karte</title><text id="textp2">ZZ Karte</text></svg>';
}

const _sk = 'sk';
const _id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

class _Moodle {
  _Moodle({this.basispfad = ''});

  /// Der Unterordner, unter dem dieses Moodle antwortet (E40); leer auf der Wurzel.
  final String basispfad;
  late HttpServer server;
  final akt = <_Akt>[];
  final kurse = <int, String>{
    12: 'ZZ Quelle',
    31: 'ZZ Ziel 1',
    32: 'ZZ Ziel 2',
    33: 'ZZ Ziel 3',
    34: 'ZZ Ziel 4',
    35: 'ZZ Ziel 5',
  };
  final abschnitte = <int, List<(int, String)>>{
    12: [(101, 'ZZ Thema'), (102, 'ZZ Rest')],
    for (final k in [31, 32, 33, 34, 35]) k: [(300 + k, 'ZZ Allgemein')],
  };
  int naechste = 1000;
  int restoreZiel = 0;
  bool nativeZielverweise = false;
  List<int> background = [1, 2, 3, 4];
  int erinnerungMinute = 23;
  bool erinnerungAktiv = false;
  String dateiInhalt = 'Eigene Dateiprobe';
  int backupStarts = 0;
  int backupVariation = 0;
  int restoreStarts = 0;
  bool duplikatNachRestore = false;
  bool duplikatErstellt = false;
  int kartenSpeicherungen = 0;
  bool restoreAntwortBlockieren = false;
  bool restoreBlockAufgebraucht = false;
  final restoreLaeuft = Completer<void>();
  final restoreFortsetzen = Completer<void>();
  void Function(_Akt)? kopieAendern;
  final startsJeZiel = <int, int>{};
  Set<int> gesichert = {};

  /// Wie Moodle das Speichern einer Karte beantwortet: `ablehnen` (Fehlerseite
  /// ohne Umleitung), `ohneAntwort` (Verbindung reißt ab, nichts gespeichert),
  /// `ohneWirkung` (Umleitung, aber nichts gespeichert), `sitzungAbgelaufen`
  /// (Umleitung zur Anmeldeseite); sonst normal.
  String? kartenSpeichern;

  /// Wie oft Moodle das Formular einer Karte mit `kartenSpeichern` bekam.
  int kartenSendungen = 0;

  /// Das Formular einer vorhandenen Karte lässt sich nicht lesen (HTTP 500).
  bool kartenLesenScheitert = false;

  /// Nach dem ersten Speichern einer Karte lässt sich ihr Formular nicht mehr lesen.
  bool kartenLesenScheitertNachSpeichern = false;

  bool kartenFormularAnhalten = false;
  final kartenFormularLaeuft = Completer<void>();
  final kartenFormularFortsetzen = Completer<void>();

  /// Ziele, deren Wiederherstellungsstart Moodle mit einem Serverfehler beantwortet.
  Set<int> serverFehlerBeiStart = {};

  /// Moodle schreibt beim Kopieren der Karte die Verweise nicht um (Annahme der App).
  Uri get basis => Uri.parse('http://127.0.0.1:${server.port}$basispfad');

  _Akt neu(
    int kurs,
    int abschnitt,
    String modul,
    String name, {
    String? placestore,
    bool sichtbar = true,
  }) {
    final a = _Akt(
      naechste++,
      kurs,
      abschnitt,
      modul,
      name,
      placestore: placestore,
      sichtbar: sichtbar,
    );
    akt.add(a);
    return a;
  }

  /// Quellkurs 12: Thema (101) mit zwei Seiten und der Karte; Rest (102) mit einer Außenseite.
  /// Ziele 31–35 enthalten je eine gleich benannte Altseite, die kein Nachweis ist.
  late _Akt seiteA, seiteB, karte, karteB, aussen;
  void aufbauen({bool verweisAufAussen = false, bool doppelterTitel = false}) {
    akt.clear();
    naechste = 200;
    seiteA = neu(12, 101, 'page', 'ZZ Seite A');
    seiteA.idnummer = 'zz-seite-a';
    seiteB = neu(12, 101, 'page', 'ZZ Seite B');
    seiteB.idnummer = 'zz-seite-b';
    if (doppelterTitel) neu(12, 101, 'page', 'ZZ Seite A');
    aussen = neu(12, 102, 'page', 'ZZ Außen');
    karte = neu(12, 101, 'learningmap', 'ZZ Karte');
    karte.idnummer = 'zz-karte';
    karte.placestore = jsonEncode({
      'mapid': 'm1',
      'editmode': false,
      'hidepaths': true,
      'places': [
        {
          'id': 'p1',
          'linkId': 'a1',
          'linkedActivity': seiteA.cmid,
          'placecolor': null,
          'visitedcolor': null,
        },
        {
          'id': 'p2',
          'linkId': 'a2',
          'linkedActivity': seiteB.cmid,
          'placecolor': null,
          'visitedcolor': null,
        },
        {
          'id': 'p3',
          'linkId': 'a3',
          'linkedActivity': verweisAufAussen ? aussen.cmid : null,
          'placecolor': 'red',
          'visitedcolor': null,
        },
      ],
      'paths': [
        {'id': 'p1_2', 'from': 'p1', 'to': 'p2'},
      ],
      'startingplaces': ['p1'],
      'targetplaces': ['p3'],
    });
    karteB = neu(12, 101, 'learningmap', 'ZZ Karte B');
    karteB.idnummer = 'zz-karte-b';
    karteB.placestore = jsonEncode({
      'mapid': 'm2',
      'places': [
        {'id': 'p1', 'linkedActivity': seiteA.cmid},
      ],
      'paths': [],
    });
    naechste = 5000;
    for (final k in [31, 32, 33, 34, 35]) {
      neu(k, 300 + k, 'page', 'ZZ Seite A').idnummer = 'alt-seite-a-$k';
    }
    naechste = 1000;
  }

  String svgFuer(_Akt a) => a.svgcode;

  String seite(String body) =>
      '<script>M.cfg = {"sesskey":"$_sk","courseId":12,"contextid":"55"}; var repo={"id":4,"type":"upload"};</script>$body';
  String formular(
    Iterable<MapEntry<String, String>> felder, {
    String pfad = '/backup/restore.php',
  }) => seite(
    '<form class="mform" action="$basispfad$pfad" method="post">${[const MapEntry('sesskey', _sk), ...felder].map((e) => '<input type="hidden" name="${e.key}" value="${const HtmlEscape().convert(e.value)}">').join()}</form>',
  );

  /// Liefert die Sicherung aus den beim letzten Backup gewählten Aktivitäten.
  List<int> archiv() {
    final a = Archive();
    final waehl = [
      for (final x in akt)
        if (gesichert.contains(x.cmid)) x,
    ];
    final eintraege = waehl
        .map(
          (x) =>
              '<activity><modulename>${x.modul}</modulename><title>${const HtmlEscape().convert(x.name)}</title>'
              '<directory>activities/${x.modul}_${x.cmid}</directory></activity>',
        )
        .join();
    a.addFile(
      ArchiveFile.bytes(
        'moodle_backup.xml',
        utf8.encode(
          '<moodle_backup><information><format>moodle2</format><type>course</type><variation>$backupVariation</variation></information>'
          '<activities>$eintraege</activities></moodle_backup>',
        ),
      ),
    );
    a.addFile(ArchiveFile.bytes('files.xml', utf8.encode('<files/>')));
    for (final x in waehl) {
      a.addFile(
        ArchiveFile.bytes(
          'activities/${x.modul}_${x.cmid}/inforef.xml',
          utf8.encode('<inforef/>'),
        ),
      );
    }
    return const GZipEncoder().encodeBytes(TarEncoder().encodeBytes(a));
  }

  Object zustand(int kurs) => {
    'section': [
      for (final (id, titel) in abschnitte[kurs] ?? const <(int, String)>[])
        {
          'id': id,
          'number': (abschnitte[kurs]!.indexWhere((s) => s.$1 == id)) + 1,
          'title': titel,
          'visible': 1,
          'cmlist': [
            for (final x in akt)
              if (x.kurs == kurs && x.abschnitt == id) x.cmid,
          ],
        },
    ],
    'cm': [
      for (final x in akt)
        if (x.kurs == kurs)
          {
            'id': x.cmid,
            'module': x.modul,
            'name': x.name,
            'visible': x.sichtbar ? 1 : 0,
            'sectionid': x.abschnitt,
          },
    ],
  };

  int entwurf = 100;
  String _completionHtml(_Akt x) {
    final gradePassHtml = x.gradePass == null
        ? ''
        : x.gradePassFrozen
        ? '<div class="fitem row" id="fitem_id_gradepass"><div class="col-form-label">Bestehensgrenze</div><div class="felement" data-fieldtype="static">${x.gradePass}</div></div>'
        : '<div class="fitem row" id="fitem_id_gradepass"><div class="col-form-label">Bestehensgrenze</div><div class="felement" data-fieldtype="text"><input type="text" name="gradepass" value="${x.gradePass}"></div></div>';
    final mode = x.completion;
    if (mode == null) return gradePassHtml;
    if (x.completionFrozen) {
      return '''
        $gradePassHtml
        <input type="hidden" name="completionunlocked" value="0">
        <input type="submit" name="unlockcompletion" value="Abschlussoptionen entsperren">
        <div class="fitem row" id="fitem_id_completion"><div class="col-form-label">Abschlussverfolgung</div><div class="felement" data-fieldtype="static">Abschluss bei erfüllten Bedingungen</div></div>
        <div class="fitem row" id="fgroup_id_conditionsgroup" data-groupname="conditionsgroup"><div class="col-form-label">Bedingungen</div><div class="felement" data-fieldtype="static">Aktivität muss angezeigt werden</div></div>
        ${x.modul == 'learningmap' ? '<div class="fitem row" id="fitem_id_completiontype"><div class="col-form-label">Abschlussregel</div><div class="felement" data-fieldtype="static">Ein Zielort</div></div>' : ''}
      ''';
    }
    if (x.completionDisabled) {
      return '''
        $gradePassHtml
        <div class="fitem row" id="fitem_id_completion"><div class="col-form-label">Abschlussverfolgung</div><div class="felement" data-fieldtype="radio">
          <label><input type="radio" name="completion" value="0" ${mode == '0' ? 'checked' : ''} disabled>Keine</label>
          <label><input type="radio" name="completion" value="2" ${mode == '2' ? 'checked' : ''} disabled>Automatisch</label>
        </div></div>
      ''';
    }
    return '''
      $gradePassHtml
      <input type="hidden" name="completionunlocked" value="1">
      <div class="fitem row" id="fitem_id_completion"><div class="col-form-label">Abschlussverfolgung</div><div class="felement" data-fieldtype="radio">
        <label><input type="radio" name="completion" value="0" ${mode == '0' ? 'checked' : ''}>Keine</label>
        <label><input type="radio" name="completion" value="2" ${mode == '2' ? 'checked' : ''}>Automatisch</label>
      </div></div>
      <div class="fitem row" id="fgroup_id_conditionsgroup" data-groupname="conditionsgroup"><div class="col-form-label">Bedingungen</div><div class="felement" data-fieldtype="group">
        <label><input type="checkbox" name="completionview" value="1" checked>Anzeigen</label>
      </div></div>
      ${x.modul == 'learningmap' ? '<div class="fitem row" id="fitem_id_completiontype"><div class="col-form-label">Abschlussregel</div><div class="felement" data-fieldtype="select"><select name="completiontype"><option value="1" selected>Ein Zielort</option></select></div></div>' : ''}
    ''';
  }

  String formFuer(_Akt x) {
    entwurf++;
    final completionHtml = _completionHtml(x);
    if (x.modul == 'learningmap') {
      final dateiliste = x.backgroundImage
          ? '"list":[{"type":"file","filepath":"/","filename":"background.png","size":${background.length},"datemodified":1,"url":"$basis/draftfile.php/55/user/draft/9/background.png"}]'
          : '"list":[]';
      return seite(
        '''<form class="mform" action="$basispfad/course/modedit.php" method="post">
        <input name="_qf__mod_learningmap_mod_form" value="1"><input name="sesskey" value="$_sk">
        <input name="course" value="${x.kurs}"><input name="update" value="${x.cmid}">
        <input name="modulename" value="learningmap"><input name="name" value="${x.name}"><input name="cmidnumber" value="${x.idnummer ?? ''}">
        <select name="visible"><option value="0" ${x.sichtbar ? '' : 'selected'}>Verborgen</option><option value="1" ${x.sichtbar ? 'selected' : ''}>Sichtbar</option></select>
        <textarea name="introeditor[text]">${const HtmlEscape().convert(x.intro)}</textarea><input name="introeditor[itemid]" value="$entwurf">
        <input type="hidden" name="backgroundfile" value="${entwurf + 1000}">
        <textarea name="svgcode">${const HtmlEscape().convert(svgFuer(x).replaceAll("ENTWURF", "$entwurf").replaceAll('/user/draft/9/', '/user/draft/${entwurf + 1000}/'))}</textarea>
        <input type="hidden" name="placestore" value='${const HtmlEscape().convert(x.placestore!)}'>
        <div class="fitem row" id="fitem_id_completionexpected"><div class="col-form-label">Erwarteter Abschluss</div><div class="felement" data-fieldtype="date_time_selector">
        <select name="completionexpected[year]"><option value="2026" selected>2026</option></select>
        <select name="completionexpected[month]"><option value="10" selected>10</option></select>
        <select name="completionexpected[day]"><option value="20" selected>20</option></select>
        <select name="completionexpected[hour]"><option value="12" selected>12</option></select>
        <select name="completionexpected[minute]"><option value="${x.completionMinute ?? erinnerungMinute}" selected>${x.completionMinute ?? erinnerungMinute}</option></select>
        <input type="hidden" name="completionexpected[enabled]" value="0"><input type="checkbox" name="completionexpected[enabled]" value="1" ${erinnerungAktiv ? 'checked' : ''}>
        </div></div>
        $completionHtml
        <input type="submit" name="submitbutton" value="Speichern"></form>''',
      ).replaceFirst(
        '</form>',
        '<script>M.form_filemanager.init(Y, {"target":"id_backgroundfile","itemid":$entwurf,"client_id":"c",$dateiliste});</script></form>',
      );
    }
    return seite(
      '''<form class="mform" action="$basispfad/course/modedit.php" method="post">
        <input name="_qf__mod_page_mod_form" value="1"><input name="sesskey" value="$_sk"><input name="course" value="${x.kurs}">
        <input name="update" value="${x.cmid}"><input name="modulename" value="page"><input name="name" value="${x.name}">
        <input name="cmidnumber" value="${x.idnummer ?? ''}">
        <select name="visible"><option value="0" ${x.sichtbar ? '' : 'selected'}>Verborgen</option><option value="1" ${x.sichtbar ? 'selected' : ''}>Sichtbar</option></select>
        <textarea name="page[text]">${const HtmlEscape().convert((x.html ?? '<p>${x.name}</p>').replaceAll('ENTWURF', '$entwurf'))}</textarea><input name="page[format]" value="${x.format}"><input name="page[itemid]" value="9">
        <div class="fitem row" id="fitem_id_completionexpected"><div class="col-form-label">Erwarteter Abschluss</div><div class="felement" data-fieldtype="date_time_selector">
        <select name="completionexpected[year]"><option value="2026" selected>2026</option></select>
        <select name="completionexpected[month]"><option value="10" selected>10</option></select>
        <select name="completionexpected[day]"><option value="20" selected>20</option></select>
        <select name="completionexpected[hour]"><option value="12" selected>12</option></select>
        <select name="completionexpected[minute]"><option value="$erinnerungMinute" selected>$erinnerungMinute</option></select>
        <input type="hidden" name="completionexpected[enabled]" value="0"><input type="checkbox" name="completionexpected[enabled]" value="1" ${erinnerungAktiv ? 'checked' : ''}>
        </div></div>
        $completionHtml
        <input type="submit" name="submitbutton" value="Speichern"></form>''',
    );
  }

  Future<void> starten() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final body = await const Utf8Decoder(allowMalformed: true).bind(r).join();
      final moodlePfad = moodleAdresseVon(r, basispfad);
      if (moodlePfad == null) {
        // Außerhalb des Basispfads gibt es nichts: So fällt eine Anfrage auf,
        // die den Basispfad verloren hat.
        r.response.statusCode = HttpStatus.notFound;
        await r.response.close();
        return;
      }
      final path = Uri.parse(moodlePfad).path;
      String antwort;
      if (path == '/login/index.php') {
        if (r.method == 'POST' ||
            r.uri.queryParameters.containsKey('testsession')) {
          unawaited(r.response.redirect(
            Uri.parse(
              r.method == 'POST' ? '$basispfad/login/index.php?testsession=1' : '$basispfad/my/',
            ),
            status: 303,
          ));
          await r.response.close();
          return;
        }
        r.response.cookies.add(Cookie('MoodleSession', 'test'));
        antwort = r.cookies.isNotEmpty
            ? 'Sie sind bereits angemeldet.<script>M.cfg = {"sesskey":"$_sk","userId":42,"courseId":12,"contextid":"55"};</script>'
            : '<form><input name="logintoken" value="tok"></form>';
      } else if (path == '/my/' || path == '/course/view.php') {
        antwort = seite('<p>ZZ Kurs</p>');
      } else if (path == '/lib/ajax/service.php') {
        final call = (jsonDecode(body) as List).single as Map;
        final args = (call['args'] as Map?) ?? const {};
        final dynamic data = switch (call['methodname']) {
          'core_course_get_enrolled_courses_by_timeline_classification' => {
            'courses': [
              for (final e in kurse.entries)
                {'id': e.key, 'fullname': e.value, 'shortname': 'ZZ${e.key}'},
            ],
          },
          'core_courseformat_get_state' => () {
            final kurs = (args['courseid'] as num).toInt();
            return zustand(kurs);
          }(),
          'core_courseformat_update_course' => () {
            if (args['action'] == 'cm_delete') {
              akt.removeWhere((x) => (args['ids'] as List).contains(x.cmid));
            }
            if (args['action'] == 'cm_hide') {
              for (final x in akt) {
                if ((args['ids'] as List).contains(x.cmid)) x.sichtbar = false;
              }
            }
            return <String, Object?>{};
          }(),
          'core_backup_get_async_backup_progress' => () async {
            if (restoreAntwortBlockieren &&
                !restoreBlockAufgebraucht &&
                restoreStarts > 0) {
              restoreBlockAufgebraucht = true;
              if (!restoreLaeuft.isCompleted) restoreLaeuft.complete();
              await restoreFortsetzen.future;
            }
            return [
              {'backupid': _id, 'progress': 1, 'status': 1000},
            ];
          }(),
          // Die Restzeit-Abfrage der SSO-Sitzung (E41): noch lange gültig.
          'core_session_time_remaining' => {
            'userid': 42,
            'timeremaining': 28800,
          },
          'core_course_get_course_content_items' => {'content_items': []},
          _ => throw StateError('Unerwarteter Dienst: ${call['methodname']}'),
        };
        final result = (data is Future ? await data : data) as Object;
        antwort = jsonEncode([
          {'error': false, 'data': result},
        ]);
      } else if (path == '/backup/backup.php') {
        if (r.method == 'GET') {
          antwort = formular([
            const MapEntry('stage', '1'),
            const MapEntry('_qf__backup_initial_form', '1'),
            const MapEntry('setting_root_users', '0'),
          ], pfad: path);
        } else {
          final f = Uri.splitQueryString(body);
          if (f['stage'] == '1') {
            antwort = formular([
              const MapEntry('stage', '2'),
              const MapEntry('_qf__backup_schema_form', '1'),
              const MapEntry('setting_root_users', '0'),
              for (final (id, _) in abschnitte[12]!) ...[
                MapEntry('setting_section_section_${id}_included', '1'),
                for (final x in akt)
                  if (x.kurs == 12 && x.abschnitt == id)
                    MapEntry(
                      'setting_activity_${x.modul}_${x.cmid}_included',
                      '1',
                    ),
              ],
            ], pfad: path);
          } else if (f['stage'] == '2') {
            antwort = formular([
              const MapEntry('stage', '4'),
              const MapEntry('_qf__backup_confirmation_form', '1'),
              const MapEntry('backup', _id),
              const MapEntry('setting_root_filename', 'download.mbz'),
              for (final e in f.entries)
                if (e.key.startsWith('setting_')) MapEntry(e.key, e.value),
            ], pfad: path);
          } else {
            backupStarts++;
            gesichert = {
              for (final e in f.entries)
                if (e.value == '1' &&
                    RegExp(r'^setting_activity_[a-z]+_(\d+)_included$')
                        .hasMatch(e.key))
                  int.parse(
                    RegExp(r'^setting_activity_[a-z]+_(\d+)_included$')
                        .firstMatch(e.key)!
                        .group(1)!,
                  ),
            };
            antwort = seite('Gestartet');
          }
        }
      } else if (path == '/backup/restorefile.php') {
        if (r.method == 'POST') {
          unawaited(r.response.redirect(
            Uri.parse('$basispfad/backup/restore.php?contextid=55&filename=abc'),
            status: 303,
          ));
          await r.response.close();
          return;
        }
        antwort =
            '${formular([const MapEntry('_qf__course_restore_form', '1'), const MapEntry('backupfile', '9')], pfad: path)}'
            '<script>var repo = {"id":4,"type":"upload"};</script>'
            '<a href="$basispfad/pluginfile.php/55/user/backup/1/download.mbz?forcedownload=1">download.mbz</a>';
      } else if (path == '/repository/repository_ajax.php') {
        final datei = RegExp(r'filename="([^"]+)"').firstMatch(body)!.group(1)!;
        antwort = jsonEncode({
          'url': '$basis/draftfile.php/55/user/draft/9/$datei',
        });
      } else if (path == '/pluginfile.php/55/user/backup/1/download.mbz') {
        final bytes = archiv();
        r.response.contentLength = bytes.length;
        r.response.add(bytes);
        await r.response.close();
        return;
      } else if (path == '/backup/restore.php') {
        if (r.method == 'GET') {
          antwort = formular([
            const MapEntry('contextid', '55'),
            const MapEntry('filename', 'abc'),
            const MapEntry('stage', '2'),
          ]);
        } else {
          final f = Uri.splitQueryString(body);
          if (f.containsKey('_qf__restore_review_form')) {
            if (serverFehlerBeiStart.contains(restoreZiel)) {
              r.response.statusCode = 500;
              await r.response.close();
              return;
            }
            restoreStarts++;
            startsJeZiel[restoreZiel] = (startsJeZiel[restoreZiel] ?? 0) + 1;
            _kopieren(restoreZiel);
            antwort = seite('Gestartet');
          } else if (f.containsKey('_qf__restore_schema_form')) {
            antwort = formular([
              const MapEntry('_qf__restore_review_form', '1'),
              const MapEntry('stage', '16'),
              const MapEntry('restore', _id),
            ]);
          } else if (f.containsKey('_qf__restore_settings_form')) {
            antwort = formular([
              const MapEntry('_qf__restore_schema_form', '1'),
              const MapEntry('stage', '8'),
              const MapEntry('restore', _id),
            ]);
          } else if (f.containsKey('target')) {
            restoreZiel = int.parse(f['targetid']!);
            antwort = formular([
              const MapEntry('_qf__restore_settings_form', '1'),
              const MapEntry('stage', '4'),
              const MapEntry('restore', _id),
            ]);
          } else {
            antwort = formular([
              const MapEntry('contextid', '55'),
              const MapEntry('filename', 'abc'),
              const MapEntry('stage', '4'),
              const MapEntry('target', '1'),
              const MapEntry('targetid', '0'),
            ]);
          }
        }
      } else if (path == '/draftfile.php/55/user/draft/9/zz-owned.txt') {
        r.response.headers.contentType = ContentType.text;
        r.response.write(dateiInhalt);
        await r.response.close();
        return;
      } else if (path == '/draftfile.php/55/user/draft/9/background.png') {
        r.response.headers.contentType = ContentType.binary;
        r.response.add(background);
        await r.response.close();
        return;
      } else if (RegExp(r'^/draftfile\.php/55/user/draft/\d+/zz-bild\.png$').hasMatch(path)) {
        r.response.headers.contentType = ContentType.binary;
        r.response.add([5, 6, 7]);
        await r.response.close();
        return;
      } else if (path == '/repository/draftfiles_ajax.php') {
        antwort = jsonEncode({'list': []});
      } else if (path == '/course/modedit.php') {
        final ziel = int.tryParse(r.uri.queryParameters['update'] ?? '');
        if (r.method == 'GET' && ziel == karte.cmid && kartenFormularAnhalten) {
          kartenFormularAnhalten = false;
          kartenFormularLaeuft.complete();
          await kartenFormularFortsetzen.future;
        }
        if (r.method == 'POST') {
          final f = Uri.splitQueryString(body);
          if (f['modulename'] == 'learningmap' &&
              f['update'] != null &&
              kartenSpeichern != null) {
            kartenSendungen++;
            if (kartenSpeichern == 'sitzungAbgelaufen') {
              // Die Sitzung ist beim Speichern weg: Moodle schickt zur Anmeldung.
              unawaited(r.response.redirect(
                Uri.parse('$basispfad/login/index.php'),
                status: 303,
              ));
              await r.response.close();
              return;
            }
            if (kartenSpeichern == 'ablehnen') {
              r.response.headers.contentType = ContentType.html;
              r.response.write(
                seite(
                  '<form class="mform"><div class="fitem row"><div class="col-form-label">Name</div>'
                  '<div class="invalid-feedback" id="id_error_name">Erforderlich</div></div></form>',
                ),
              );
              await r.response.close();
              return;
            }
            if (kartenSpeichern == 'ohneAntwort') {
              (await r.response.detachSocket()).destroy();
              return;
            }
            if (kartenSpeichern == 'ohneWirkung') {
              unawaited(r.response.redirect(
                Uri.parse('$basispfad/course/modedit.php?update=${f['update']}'),
                status: 303,
              ));
              await r.response.close();
              return;
            }
          }
          final x = f['update'] == null
              ? neu(
                  int.parse(f['course']!),
                  101,
                  f['modulename']!,
                  f['name']!,
                  sichtbar: f['visible'] != '0',
                )
              : akt.firstWhere((a) => a.cmid == int.parse(f['update']!));
          if (x.modul == 'page') {
            x.html = f['page[text]'];
            x.format = f['page[format]'] ?? x.format;
          }
          x.intro = f['introeditor[text]'] ?? x.intro;
          if (x.modul == 'learningmap') {
            final vorherStore = x.placestore == null
                ? {'places': <Map<String, Object?>>[]}
                : jsonDecode(x.placestore!) as Map;
            final vorherLinks = {
              for (final ort in vorherStore['places'] as List)
                (ort as Map)['id']: (ort['linkedActivity'] as num?)?.toInt(),
            };
            x.placestore = f['placestore'];
            final karte = jsonDecode(x.placestore!) as Map<String, dynamic>;
            x.svgcode = restyleLikeMoodle(f['svgcode']!, karte);
            if (f['update'] == null) x.backgroundImage = true;
            for (final ort in karte['places'] as List) {
              // The plugin marks the title of a linked target place every
              // time it loads the form, in the teacher's language.
              final target = (karte['targetplaces'] as List?)?.contains(ort['id']) ?? false;
              if (!target && vorherLinks[ort['id']] == (ort['linkedActivity'] as num?)?.toInt()) {
                continue;
              }
              final cmid = (ort['linkedActivity'] as num?)?.toInt();
              if (cmid == null) continue;
              final ziel = akt.firstWhere((a) => a.cmid == cmid);
              final id = RegExp.escape('${ort['id']}');
              for (final tag in ['title', 'text']) {
                final beschriftung = RegExp(
                  '(<$tag id="$tag$id"[^>]*>)[^<]*(</$tag>)',
                );
                x.svgcode = x.svgcode.replaceAllMapped(
                  beschriftung,
                  (m) =>
                      '${m[1]}${const HtmlEscape(HtmlEscapeMode.element).convert(ziel.name)}'
                      '${target && tag == 'title' ? ' (Zielort)' : ''}${m[2]}',
                );
              }
            }
            kartenSpeicherungen++;
          }
          unawaited(r.response.redirect(
            Uri.parse('$basispfad/course/modedit.php?update=${x.cmid}'),
            status: 303,
          ));
          await r.response.close();
          return;
        }
        if (r.uri.queryParameters['add'] != null) {
          final typ = r.uri.queryParameters['add']!;
          final neuForm = _Akt(
            0,
            int.parse(r.uri.queryParameters['course']!),
            101,
            typ,
            '',
            placestore: '{"mapid":"native-test","editmode":true,"places":[],"paths":[],"startingplaces":[],"targetplaces":[]}',
          );
          if (typ == 'learningmap') neuForm.svgcode = mapSkeleton('native-test');
          antwort = formFuer(neuForm).replaceAll(
            '<input name="update" value="0">',
            '<input name="section" value="${r.uri.queryParameters['section']}">'
                '<input name="add" value="$typ">',
          );
          if (typ == 'learningmap') {
            antwort = antwort.replaceFirst(
              '</form>',
              '<script>M.form_filemanager.init(Y, {"target":"id_backgroundfile","itemid":9});</script></form>',
            );
          }
          r.response.headers.contentType = ContentType.html;
          r.response.write(antwort);
          await r.response.close();
          return;
        }
        final x = akt.where((a) => a.cmid == ziel).firstOrNull;
        if (x == null) {
          r.response.statusCode = 404;
          await r.response.close();
          return;
        }
        if (x.modul == 'learningmap' &&
            (kartenLesenScheitert ||
                (kartenLesenScheitertNachSpeichern &&
                    kartenSpeicherungen > 0))) {
          r.response.statusCode = 500;
          await r.response.close();
          return;
        }
        if (duplikatNachRestore && !duplikatErstellt && restoreStarts > 0) {
          duplikatErstellt = true;
          neu(31, 331, 'page', 'ZZ Seite A')
            ..idnummer = seiteA.idnummer
            ..html = seiteA.html;
        }
        antwort = formFuer(x);
      } else {
        throw StateError('Unerwartete Adresse: $path');
      }
      r.response.headers.contentType = ContentType.html;
      r.response.write(antwort);
      await r.response.close();
    });
  }

  /// Moodle legt die gesicherten Aktivitäten im Zielkurs neu an: neue Nummern, Quellsichtbarkeit,
  /// die Karte mit unveränderten (veralteten) Verweisen. Jedes zweite Ziel in umgekehrter Reihenfolge.
  void _kopieren(int ziel) {
    var quelle = [
      for (final x in akt)
        if (gesichert.contains(x.cmid)) x,
    ];
    if (ziel.isOdd) quelle = quelle.reversed.toList();
    final kopien = <int, _Akt>{};
    for (final x in quelle) {
      final kopie = neu(
        ziel,
        300 + ziel,
        x.modul,
        x.name,
        sichtbar: x.sichtbar,
        placestore: x.placestore,
      );
      kopie.svgcode = x.svgcode;
      kopie.intro = x.intro;
      kopie.backgroundImage = x.backgroundImage;
      kopie.completionMinute = x.completionMinute;
      kopie.completion = x.completion;
      kopie.gradePass = x.gradePass;
      kopie.idnummer = x.idnummer;
      kopie.html = x.html;
      kopien[x.cmid] = kopie;
    }
    for (final kopie in kopien.values) {
      if (nativeZielverweise && kopie.placestore != null) {
        final store = jsonDecode(kopie.placestore!) as Map;
        for (final ort in (store['places'] as List).cast<Map>()) {
          final neu = kopien[ort['linkedActivity']];
          if (neu != null) ort['linkedActivity'] = neu.cmid;
        }
        kopie.placestore = jsonEncode(store);
      }
      kopieAendern?.call(kopie);
    }
  }
}

void main() {
  for (final basispfad in werkzeugBasispfade) {
    group(unterBasispfad(basispfad), () => _tests(basispfad));
  }
}

void _tests(String basispfad) {
  late _Moodle moodle;
  late Directory ordner;
  late McpDienst dienst;
  late McpTestClient client;
  late Freigaben freigaben;
  late Protokoll protokoll;
  late Profil profil;
  late MoodleZugang zugang;
  final freigabeTitel = <String>[];
  final kartenAntworten = <bool>[];
  var kartenDialoge = 0;
  void Function()? beiKartenfreigabe;
  var kartenFreigabe = true;
  var normaleFreigabe = true;
  var testbindung = false;

  Future<void> dienstStarten() async {
    protokoll = Protokoll();
    dienst = McpDienst(
      Einstellungen(profile: [profil]),
      zugang,
      protokoll,
      freigaben,
      ordner.path,
      profil: profil,
      testzugang: testbindung
          ? Testzugang(
              kennung: profil.kennung,
              datei: 'unused.env',
              adresse: profil.adresse,
              kurse: {12, 31, 32, 33, 34, 35},
              bilder: true,
            )
          : null,
      sicherungsordner: ordner.path,
      uebertragungsprotokollPfad: p.join(ordner.path, 'uebertragungen.json'),
      antwortfrist: const Duration(seconds: 20),
    );
    await dienst.starten();
    client = McpTestClient(profil.port);
    await client.initialize();
  }

  setUp(() async {
    moodle = _Moodle(basispfad: basispfad)..aufbauen();
    await moodle.starten();
    ordner = Directory.systemTemp.createTempSync('verteilen-');
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    profil = Profil(
      kennung: 'stabil',
      name: 'Test',
      adresse: moodle.basis.toString(),
      port: port,
      mcpName: 'test',
    );
    // Mittlere Stufe: Übertragung, Sicherung, Wiederherstellung und jede Kartenänderung fragen.
    freigaben = Freigaben(Protokoll(), stufe: Bestaetigungen.mittel);
    freigabeTitel.clear();
    kartenAntworten.clear();
    kartenDialoge = 0;
    beiKartenfreigabe = null;
    kartenFreigabe = true;
    normaleFreigabe = true;
    testbindung = false;
    freigaben.addListener(() {
      final a = freigaben.aktuell;
      if (a == null || !a.offen) return;
      freigabeTitel.add(a.titel);
      final istKartenfreigabe = a.titel == 'Lernlandkarte ändern?';
      final ja =
          normaleFreigabe &&
          (!istKartenfreigabe ||
              (kartenDialoge < kartenAntworten.length
                  ? kartenAntworten[kartenDialoge]
                  : kartenFreigabe));
      if (istKartenfreigabe) {
        kartenDialoge++;
        beiKartenfreigabe?.call();
      }
      scheduleMicrotask(() => freigaben.entscheiden(ja));
    });
    zugang = await MoodleZugang.fuerTest(
      Protokoll(),
      moodle.basis,
      benutzer: 'e.mustermann',
      passwort: 'test',
      schreibvorgaengeOrdner: p.join(ordner.path, 'vorgaenge'),
    );
    await dienstStarten();
  });

  tearDown(() async {
    await dienst.stoppen();
    await client.schliessen();
    await moodle.server.close(force: true);
    ordner.deleteSync(recursive: true);
  });

  Map<String, Object?> auftrag({
    List<int> ziele = const [31, 32, 33, 34, 35],
  }) => {
    'sichtbarkeit': 'verborgen',
    'kurs': 12,
    'name_des_kurses': 'ZZ Quelle',
    'abschnitte': [
      {'id': 101, 'name': 'ZZ Thema'},
    ],
    'ziele': [
      for (final k in ziele)
        {
          'kurs': k,
          'name': moodle.kurse[k],
          'weg': 'aktueller_kurs_verschmelzen',
        },
    ],
  };

  Map<String, int?> links(_Akt karte) => {
    for (final o in (jsonDecode(karte.placestore!) as Map)['places'] as List)
      '${o['id']}': (o['linkedActivity'] as num?)?.toInt(),
  };
  _Akt inZiel(int kurs, String modul, String name, {bool neu = true}) =>
      moodle.akt.singleWhere(
        (a) =>
            a.kurs == kurs &&
            a.modul == modul &&
            a.name == name &&
            (neu ? a.cmid < 5000 : a.cmid >= 5000),
      );

  test('a candidate from the target context is linked without approval on "keine"', () async {
    freigaben.stufe = Bestaetigungen.keine;
    final vorher = moodle.karte.placestore;
    final text = await client.tool('lernlandkarte_zielkontext', {
      'cmid': moodle.karte.cmid,
      'ort': 'p1',
      'kandidaten': [moodle.seiteB.cmid],
    });
    final kontext = jsonDecode(text) as Map;
    expect(kontext['quelle']['cmid'], moodle.seiteA.cmid);
    expect(kontext['kandidaten'].single['name'], 'ZZ Seite B');
    expect(kontext['kandidaten'].single['inhalt'], contains('ZZ Seite B'));
    expect(moodle.karte.placestore, vorher);
    expect(kartenDialoge, 0);
    final ergebnis = await client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': moodle.karte.cmid,
      'name': moodle.karte.name,
      'kontext': kontext['kontext'],
      'begruendung': 'Die Seite führt das Thema weiter.',
      'zuordnungen': [
        {
          'ort': 'p1',
          'aktuell': moodle.seiteA.cmid,
          'ziel': moodle.seiteB.cmid,
        },
      ],
    });
    expect(ergebnis, isNot(contains('bestätigt')));
    expect(ergebnis, contains('Ohne Freigabe ausgeführt'));
    expect(ergebnis, contains('verified: true'));
    expect(ergebnis, contains('Verknüpfungen der Karte ok'));
    expect(ergebnis, isNot(contains('abweichend')));
    expect(links(moodle.karte)['p1'], moodle.seiteB.cmid);
    expect(kartenDialoge, 0);
    expect(moodle.restoreStarts, 0);
  });

  test('the suffix of a target place title does not spoil relinking and unlinking', () async {
    freigaben.stufe = Bestaetigungen.keine;
    moodle.seiteB.name = 'ZZ Seite & B';
    final store = jsonDecode(moodle.karte.placestore!) as Map<String, dynamic>;
    moodle.karte.placestore = jsonEncode({...store, 'targetplaces': ['p1']});
    Future<String> link(int from, int to) => client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': moodle.karte.cmid,
      'name': moodle.karte.name,
      'zuordnungen': [
        {'ort': 'p1', 'aktuell': from, 'ziel': to},
      ],
    });
    for (final (from, to) in [(moodle.seiteA.cmid, moodle.seiteB.cmid), (moodle.seiteB.cmid, 0)]) {
      final result = await link(from, to);
      expect(result, contains('verified: true'), reason: result);
    }
    expect(moodle.karte.svgcode, contains('(Zielort)</title>'));
  });

  test('auch eine direkte fachliche Zuordnung prüft den Zielinhalt nach der Entscheidung', () async {
    beiKartenfreigabe = () =>
        moodle.seiteB.html = '<p>Anderer Lerngegenstand</p>';
    final ergebnis = await client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': moodle.karte.cmid,
      'name': moodle.karte.name,
      'zuordnungen': [
        {
          'ort': 'p1',
          'aktuell': moodle.seiteA.cmid,
          'ziel': moodle.seiteB.cmid,
        },
      ],
    });
    expect(ergebnis, contains('Zielinhalt'));
    expect(moodle.kartenSpeicherungen, 0);
    expect(links(moodle.karte)['p1'], moodle.seiteA.cmid);
  });

  Future<Map> zielkontext({List<int>? kandidaten, int? quellkarte}) async =>
      jsonDecode(
        await client.tool('lernlandkarte_zielkontext', {
          'cmid': moodle.karte.cmid,
          'ort': 'p1',
          'kandidaten': ?kandidaten,
          'quellkarte': ?quellkarte,
        }),
      ) as Map;

  Future<String> kandidatSetzen(Map kontext, int ziel) =>
      client.tool('lernlandkarte_verknuepfungen_setzen', {
        'cmid': moodle.karte.cmid,
        'name': moodle.karte.name,
        'kontext': kontext['kontext'],
        'begruendung': 'Das gelesene Blatt behandelt denselben Lerngegenstand.',
        'zuordnungen': [
          {'ort': 'p1', 'aktuell': moodle.seiteA.cmid, 'ziel': ziel},
        ],
      });

  test('mehrere gleichnamige Kandidaten ändern ohne Entscheidung nichts und die Lehrkraft kann den zweiten wählen', () async {
    final zweiter = moodle.neu(12, 101, 'page', moodle.seiteB.name)
      ..html = '<p>Vertiefung zum Lerngegenstand</p>';
    final kontext = await zielkontext(
      kandidaten: [moodle.seiteB.cmid, zweiter.cmid],
    );
    expect((kontext['kandidaten'] as List).map((k) => k['cmid']), [
      moodle.seiteB.cmid,
      zweiter.cmid,
    ]);
    expect(moodle.kartenSpeicherungen, 0);
    expect(kartenDialoge, 0);
    final ergebnis = await kandidatSetzen(kontext, zweiter.cmid);
    expect(ergebnis, contains('verified: true'));
    expect(links(moodle.karte)['p1'], zweiter.cmid);
    expect(moodle.restoreStarts, 0);
  });

  test('kein passendes Ziel bleibt ohne Zusatzkopie offen und eine erfundene Nummer wird abgewiesen', () async {
    final kontext = await zielkontext(kandidaten: []);
    expect(kontext['kandidaten'], isEmpty);
    expect(kontext['status'], contains('kein passendes Ziel bleibt offen'));
    final ergebnis = await kandidatSetzen(kontext, 999999);
    expect(ergebnis, contains('nicht zum gelesenen Zielkontext'));
    expect(moodle.kartenSpeicherungen, 0);
    expect(moodle.restoreStarts, 0);
  });

  for (final zeitpunkt in ['vor', 'während']) {
    test(
      'veränderter Kandidateninhalt $zeitpunkt der Entscheidung verhindert Zuordnung',
      () async {
        final kontext = await zielkontext(kandidaten: [moodle.seiteB.cmid]);
        void aendern() => moodle.seiteB.html = '<p>Anderer Lerngegenstand</p>';
        if (zeitpunkt == 'vor') {
          aendern();
        } else {
          beiKartenfreigabe = aendern;
        }
        final ergebnis = await kandidatSetzen(kontext, moodle.seiteB.cmid);
        expect(ergebnis, contains('seit dem Vorschlag geändert'));
        expect(moodle.kartenSpeicherungen, 0);
        expect(links(moodle.karte)['p1'], moodle.seiteA.cmid);
      },
    );
  }

  test('kursfremder Kandidat wird bereits beim Lesen zurückgewiesen', () async {
    final fremd = moodle.akt.firstWhere((a) => a.kurs == 31);
    final ergebnis = await client.tool('lernlandkarte_zielkontext', {
      'cmid': moodle.karte.cmid,
      'ort': 'p1',
      'kandidaten': [fremd.cmid],
    });
    expect(ergebnis, contains('keine Zielaktivität dieses Kurses'));
    expect(moodle.kartenSpeicherungen, 0);
  });

  test(
    'Profilwechsel während fachlicher Entscheidung schreibt nichts',
    () async {
      final kontext = await zielkontext(kandidaten: [moodle.seiteB.cmid]);
      beiKartenfreigabe = () => dienst.profil = Profil(
        kennung: 'fremd',
        name: 'Fremd',
        adresse: profil.adresse,
        port: profil.port,
        mcpName: 'fremd',
      );
      final ergebnis = await kandidatSetzen(kontext, moodle.seiteB.cmid);
      expect(ergebnis, contains('Profil oder Instanz'));
      expect(moodle.kartenSpeicherungen, 0);
    },
  );

  test('Neustart verwirft alte Kandidatenbelege', () async {
    final kontext = await zielkontext(kandidaten: [moodle.seiteB.cmid]);
    await dienst.stoppen();
    await client.schliessen();
    await dienstStarten();
    final ergebnis = await kandidatSetzen(kontext, moodle.seiteB.cmid);
    expect(ergebnis, contains('Zielkontext fehlt'));
    expect(moodle.kartenSpeicherungen, 0);
  });

  test('nicht mitkopiertes Quellziel wird über belegten Kontext auf vorhandenen Zielinhalt geklärt', () async {
    final kopiert = await client.tool('uebertragen', {
      'sichtbarkeit': 'wie_quelle',
      'kurs': 12, 'name_des_kurses': 'ZZ Quelle',
      'aktivitaeten': [{'cmid': moodle.karte.cmid, 'name': moodle.karte.name}],
      'ziele': [{'kurs': 31, 'name': 'ZZ Ziel 1', 'weg': 'aktueller_kurs_verschmelzen'}],
    });
    expect(kopiert, contains('1 offen'));
    final karte = inZiel(31, 'learningmap', 'ZZ Karte');
    final kandidat = inZiel(31, 'page', 'ZZ Seite A', neu: false);
    final kontext = jsonDecode(await client.tool('lernlandkarte_zielkontext', {
      'cmid': karte.cmid, 'ort': 'p1', 'quellkarte': moodle.karte.cmid,
      'kandidaten': [kandidat.cmid],
    })) as Map;
    expect(kontext['quelle']['cmid'], moodle.seiteA.cmid);
    expect(kontext['karte']['kurs'], 31);
    final ergebnis = await client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': karte.cmid, 'name': karte.name, 'kontext': kontext['kontext'],
      'begruendung': 'Das vorhandene Blatt behandelt denselben Lerngegenstand.',
      'zuordnungen': [{'ort': 'p1', 'aktuell': moodle.seiteA.cmid, 'ziel': kandidat.cmid}],
    });
    expect(ergebnis, contains('verified: true'));
    expect(ergebnis, contains('ungelöste andere Ziele'));
    expect(links(karte)['p1'], kandidat.cmid);
    expect(links(karte)['p2'], moodle.seiteB.cmid);
    expect(moodle.restoreStarts, 1, reason: 'kein zusätzlicher Kopierauftrag');
    expect(moodle.akt.where((a) => a.kurs == 31 && a.modul == 'page').length, 1);
  });

  // #760: Moodle vergibt die Entwurfsnummer der Bildadresse bei jedem Lesen neu.
  String mitBild(String text) =>
      '<p>$text</p><img src="${moodle.basis}/draftfile.php/55/user/draft/ENTWURF/zz-bild.png" alt="ZZ Bild">';

  test('ein Ziel mit Bild im Text lässt sich trotz neuer Entwurfsnummer zuordnen', () async {
    moodle.seiteB.html = mitBild('ZZ Lerngegenstand');
    final kontext = await zielkontext(kandidaten: [moodle.seiteB.cmid]);
    final ergebnis = await kandidatSetzen(kontext, moodle.seiteB.cmid);
    expect(ergebnis, contains('verified: true'));
    expect(links(moodle.karte)['p1'], moodle.seiteB.cmid);
  });

  test('eine echte Änderung an einem Ziel mit Bild verhindert die Zuordnung', () async {
    moodle.seiteB.html = mitBild('ZZ Lerngegenstand');
    final kontext = await zielkontext(kandidaten: [moodle.seiteB.cmid]);
    beiKartenfreigabe = () => moodle.seiteB.html = mitBild('ZZ Anderer Lerngegenstand');
    final ergebnis = await kandidatSetzen(kontext, moodle.seiteB.cmid);
    expect(ergebnis, contains('seit dem Vorschlag geändert'));
    expect(moodle.kartenSpeicherungen, 0);
    expect(links(moodle.karte)['p1'], moodle.seiteA.cmid);
  });

  test('auch ohne Zielkontext gelingt die Zuordnung zu einem Ziel mit Bild', () async {
    moodle.seiteB.html = mitBild('ZZ Lerngegenstand');
    final ergebnis = await client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': moodle.karte.cmid,
      'name': moodle.karte.name,
      'zuordnungen': [
        {'ort': 'p1', 'aktuell': moodle.seiteA.cmid, 'ziel': moodle.seiteB.cmid},
      ],
    });
    expect(ergebnis, contains('verified: true'));
    expect(links(moodle.karte)['p1'], moodle.seiteB.cmid);
  });

  test('ein Hintergrundbild im SVG der Karte verhindert die Zuordnung über den Zielkontext nicht', () async {
    moodle.karte
      ..backgroundImage = true
      ..svgcode = moodle.karte.svgcode.replaceFirst(
        '<svg>',
        '<svg><image href="${moodle.basis}/draftfile.php/55/user/draft/ENTWURF/background.png"/>',
      );
    final kontext = await zielkontext(kandidaten: [moodle.seiteB.cmid]);
    final ergebnis = await kandidatSetzen(kontext, moodle.seiteB.cmid);
    expect(ergebnis, contains('verified: true'));
    expect(links(moodle.karte)['p1'], moodle.seiteB.cmid);
  });

  test('ein veränderter aktiver Abschlusstermin verhindert weiterhin die Zuordnung', () async {
    moodle.erinnerungAktiv = true;
    final kontext = await zielkontext(kandidaten: [moodle.seiteB.cmid]);
    beiKartenfreigabe = () => moodle.erinnerungMinute = 24;
    final ergebnis = await kandidatSetzen(kontext, moodle.seiteB.cmid);
    expect(ergebnis, matches(RegExp('[Ss]eit der Freigabe')));
    expect(moodle.kartenSpeicherungen, 0);
    expect(links(moodle.karte)['p1'], moodle.seiteA.cmid);
  });

  test('Übertragung mit wie_quelle erhält sichtbare Karten und verborgene Blätter beim Neuverknüpfen', () async {
    moodle.seiteB.sichtbar = false;
    final args = auftrag(ziele: [31])..['sichtbarkeit'] = 'wie_quelle';
    final ergebnis = await client.tool('uebertragen', args);
    final karte = inZiel(31, 'learningmap', 'ZZ Karte');
    expect(ergebnis, contains('1 verknüpft, 0 offen, 0 unklar'), reason: ergebnis);
    expect(karte.sichtbar, isTrue);
    expect(inZiel(31, 'page', 'ZZ Seite A').sichtbar, isTrue);
    expect(inZiel(31, 'page', 'ZZ Seite B').sichtbar, isFalse);
    expect(links(karte)['p1'], inZiel(31, 'page', 'ZZ Seite A').cmid);
    expect(links(karte)['p2'], inZiel(31, 'page', 'ZZ Seite B').cmid);
    expect(ergebnis, contains('Sichtbarkeit und Voraussetzungen nicht gegengeprüft'));
  });

  test('Thema samt Karte in fünf Zielkurse: jede Karte zeigt nur auf die Kopien ihres Zielkurses', () async {
    final ergebnis = await client.tool('uebertragen', auftrag());

    expect(ergebnis, contains('5 fertig'), reason: ergebnis);
    expect(
      ergebnis,
      contains('Lernlandkarten je Ziel: 5 verknüpft, 0 offen, 0 unklar'),
    );
    expect(moodle.backupStarts, 1);
    expect(moodle.startsJeZiel, {31: 1, 32: 1, 33: 1, 34: 1, 35: 1});
    final alleNeuen = <int>{};
    for (final k in [31, 32, 33, 34, 35]) {
      final a = inZiel(k, 'page', 'ZZ Seite A');
      final b = inZiel(k, 'page', 'ZZ Seite B');
      final karte = inZiel(k, 'learningmap', 'ZZ Karte');
      expect(links(karte), {
        'p1': a.cmid,
        'p2': b.cmid,
        'p3': null,
      }, reason: 'Ziel $k');
      // Die Altseite gleichen Titels im Ziel (cmid ab 5000) ist kein Nachweis.
      expect(links(karte)['p1'], lessThan(5000));
      expect(
        alleNeuen.add(a.cmid) && alleNeuen.add(b.cmid),
        isTrue,
        reason: 'Nummern sind je Ziel verschieden',
      );
      // Geometrie und übrige Einstellungen bleiben erhalten.
      final store = jsonDecode(karte.placestore!) as Map;
      expect(store['mapid'], 'm1');
      expect(store['hidepaths'], true);
      expect(store['paths'], [
        {'id': 'p1_2', 'from': 'p1', 'to': 'p2'},
      ]);
      expect(store['startingplaces'], ['p1']);
      expect(store['targetplaces'], ['p3']);
      expect((store['places'] as List)[2]['placecolor'], 'red');
      expect(
        moodle.svgFuer(karte),
        '<svg><circle id="p1" cx="120"/><circle id="p2" cx="480"/><title id="titlep1">ZZ Seite A</title><text id="textp1">ZZ Seite A</text><title id="titlep2">ZZ Seite B</title><text id="textp2">ZZ Seite B</text></svg>',
      );
      // Alles Kopierte bleibt verborgen; die Karte wird nie sichtbar.
      expect([a, b, karte].every((x) => !x.sichtbar), isTrue);
    }
    // Die Quelle ist unberührt.
    expect(links(moodle.karte), {
      'p1': moodle.seiteA.cmid,
      'p2': moodle.seiteB.cmid,
      'p3': null,
    });
    expect(moodle.kartenSpeicherungen, 10);
    // Jede Kartenänderung wurde in der App freigegeben (je Ziel eine), dazu die übrigen Freigaben.
    expect(freigabeTitel.where((t) => t == 'Lernlandkarte ändern?').length, 10);
    // Der Protokollstand ist je Ziel getrennt und endet bei „verknüpft".
    final protokoll = (jsonDecode(
      File(p.join(ordner.path, 'uebertragungen.json')).readAsStringSync(),
    ) as List).cast<Map>();
    for (final k in [31, 32, 33, 34, 35]) {
      final eintraege = protokoll.where((e) => e['kurs'] == k).toList();
      expect(eintraege.last['karten'], 'verknüpft');
      expect(eintraege.last['stand'], 'fertig');
    }
  });

  test(
    'fremde gleichnamige Ersatzaktivität wird nicht als Kopie verknüpft',
    () async {
      moodle.kopieAendern = (a) {
        if (a.kurs == 31 && a.modul == 'page' && a.name == 'ZZ Seite A') {
          a.idnummer = 'fremde-identitaet';
          a.html = '<p>Fremder Inhalt</p>';
        }
      };
      final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));

      expect(
        ergebnis,
        contains('ist nicht mit übereinstimmendem Inhalt belegt'),
      );
      expect(ergebnis, contains('0 verknüpft, 1 offen'));
      final karte = inZiel(31, 'learningmap', 'ZZ Karte');
      expect(links(karte)['p1'], moodle.seiteA.cmid);
      expect(links(karte)['p2'], isNot(moodle.seiteB.cmid));
      expect(moodle.kartenSpeicherungen, 1);
    },
  );

  test('doppelte identische Zielkopien bleiben mehrdeutig', () async {
    // Das Ziel erhält nach der Wiederherstellungsprüfung eine zweite, in
    // Titel, cmidnumber und Inhalt identische Seite. Die Kartenzuordnung muss
    // diese echte Mehrdeutigkeit offenlassen.
    moodle.duplikatNachRestore = true;
    final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));

    expect(
      moodle.akt.where(
        (a) => a.kurs == 31 && a.modul == 'page' && a.name == 'ZZ Seite A',
      ),
      hasLength(3),
    );
    expect(
      ergebnis,
      contains('Mehrere neue Aktivitäten belegen das Ziel identisch'),
    );
    expect(ergebnis, contains('0 verknüpft, 1 offen'));
    final karte = inZiel(31, 'learningmap', 'ZZ Karte');
    expect(links(karte)['p1'], moodle.seiteA.cmid);
    expect(links(karte)['p2'], isNot(moodle.seiteB.cmid));
    expect(moodle.kartenSpeicherungen, 1);
  });

  test('Zusammenfassung vor dem Kopieren nennt die Karte und ihre ungelösten Verweise', () async {
    moodle.aufbauen(verweisAufAussen: true);
    final texte = <String>[];
    freigaben.addListener(() {
      final a = freigaben.aktuell;
      if (a != null && a.offen && a.titel.startsWith('Übertragung')) {
        texte.add(a.punkte.join('\n'));
      }
    });
    await client.tool('uebertragen', auftrag(ziele: [31]));
    expect(texte.single, contains('Lernlandkarte „ZZ Karte"'));
    expect(texte.single, contains('3 verknüpfte Orte'));
    expect(
      texte.single,
      contains('Ort p3 zeigt auf „ZZ Außen", das nicht mitkopiert wird'),
    );
  });

  test('gleich benannte Quellaktivitäten: vor dem Kopieren stoppen, keine sichtbare ungeklärte Karte erzeugen', () async {
    moodle.aufbauen(doppelterTitel: true);
    final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));
    expect(ergebnis, contains('nicht eindeutig 1:1'));
    expect(moodle.backupStarts, 0);
    expect(moodle.restoreStarts, 0);
    expect(moodle.kartenSpeicherungen, 0);
    expect(
      moodle.akt.where((a) => a.kurs == 31 && a.modul == 'learningmap'),
      isEmpty,
    );
  });

  test('Teilfehler: erfolgreiche Ziele bleiben, ein unklares Ziel startet nichts neu; Wiederholung und Neustart doppeln nichts', () async {
    moodle.serverFehlerBeiStart = {33};
    final ergebnis = await client.tool('uebertragen', auftrag());

    expect(
      ergebnis,
      contains('4 fertig, 1 fehlgeschlagen oder unklar'),
      reason: ergebnis,
    );
    expect(
      ergebnis,
      contains('Lernlandkarten je Ziel: 4 verknüpft, 0 offen, 0 unklar'),
    );
    expect(moodle.startsJeZiel, {31: 1, 32: 1, 34: 1, 35: 1});
    expect(moodle.akt.where((a) => a.kurs == 33 && a.cmid < 5000), isEmpty);
    expect(ergebnis, contains('Nicht erneut gesendet'));
    final startsVorher = moodle.restoreStarts;
    final speicherVorher = moodle.kartenSpeicherungen;

    // Wiederholung im selben Lauf der App.
    final wieder = await client.tool('uebertragen', auftrag());
    expect(wieder, contains('schon einmal übertragen'));
    expect(moodle.restoreStarts, startsVorher);
    expect(moodle.backupStarts, 1);

    // Nach einem Neustart der App: derselbe Schutz aus der gespeicherten Datei.
    await dienst.stoppen();
    await client.schliessen();
    await dienstStarten();
    final nachNeustart = await client.tool('uebertragen', auftrag());
    expect(nachNeustart, contains('schon einmal übertragen'));
    expect(moodle.restoreStarts, startsVorher);
    expect(moodle.kartenSpeicherungen, speicherVorher);
    expect(
      moodle.backupStarts,
      1,
      reason: 'auch eine neue Sicherung wird nicht begonnen',
    );
  });

  test('Neustart während laufender Wiederherstellung sperrt neue Sicherung desselben Quellziels', () async {
    moodle.restoreAntwortBlockieren = true;
    final ersterAufruf = client.tool('uebertragen', auftrag(ziele: [31]));
    await moodle.restoreLaeuft.future;
    expect(moodle.restoreStarts, 1);

    final ersterFehler = ersterAufruf.then<void>(
      (_) {},
      onError: (Object _) {},
    );
    // stoppen() beendet nur die Sitzung, der Aufruf läuft im Server weiter.
    // Sein Ende steht allein im Protokoll des gestoppten Servers.
    final alterAufrufBeendet = Completer<void>();
    final altesProtokoll = protokoll;
    altesProtokoll.addListener(() {
      if (!alterAufrufBeendet.isCompleted &&
          altesProtokoll.eintraege.last.text.startsWith('uebertragen: ')) {
        alterAufrufBeendet.complete();
      }
    });
    await dienst.stoppen();
    await client.schliessen();
    await dienstStarten();
    moodle.backupVariation++;

    final nachNeustart = await client.tool('uebertragen', auftrag(ziele: [31]));
    expect(nachNeustart, contains('schon einmal übertragen'));
    expect(
      moodle.backupStarts,
      1,
      reason: 'die neue Sicherung hätte einen anderen Hash',
    );
    expect(moodle.restoreStarts, 1);

    moodle.restoreFortsetzen.complete();
    await ersterFehler;
    // Erst danach darf tearDown Moodle und Ordner abbauen.
    await alterAufrufBeendet.future;
  });

  test('abgelehnte Kartenänderung: Karte bleibt unverknüpft, offen, Wiederholung nur über die Karte selbst', () async {
    kartenFreigabe = false;
    final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));

    expect(ergebnis, contains('1 fertig'));
    expect(
      ergebnis,
      contains('Lernlandkarten je Ziel: 0 verknüpft, 1 offen, 0 unklar'),
    );
    expect(ergebnis, contains('nicht freigegeben, nichts geändert'));
    expect(moodle.kartenSpeicherungen, 0);
    final wieder = await client.tool('uebertragen', auftrag(ziele: [31]));
    expect(wieder, contains('Die Lernlandkarten dieses Ziels sind „offen"'));
    expect(wieder, contains('lernlandkarte_verknuepfungen_setzen'));
    expect(moodle.restoreStarts, 1);
  });

  test(
    'Ablehnung der ersten Karte stoppt alle folgenden Karten und Zielkurse',
    () async {
      kartenAntworten.addAll([false, true]);
      final ergebnis = await client.tool(
        'uebertragen',
        auftrag(ziele: [31, 32]),
      );

      expect(ergebnis, contains('abgelehnt'));
      expect(moodle.startsJeZiel, {31: 1});
      expect(moodle.restoreStarts, 1);
      expect(moodle.kartenSpeicherungen, 0);
      expect(kartenDialoge, 1);
      expect(ergebnis, contains('nicht begonnen'));
      expect(
        moodle.akt.where((a) => a.kurs == 31 && a.modul == 'learningmap'),
        hasLength(2),
      );
      expect(moodle.akt.where((a) => a.kurs == 32 && a.cmid < 5000), isEmpty);
    },
  );

  test(
    'ändert sich Zielinhalt während Kartenfreigabe, wird nicht verknüpft',
    () async {
      beiKartenfreigabe = () {
        for (final a in moodle.akt.where(
          (a) => a.kurs == 31 && a.modul == 'page' && a.cmid >= 1000,
        )) {
          a.html = '<p>Inhalt während der Freigabe geändert</p>';
        }
      };
      final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));

      expect(ergebnis, contains('offen'));
      expect(
        ergebnis,
        contains('Inhalt des Zieles hat sich seit der Kopierprüfung geändert'),
      );
      expect(moodle.kartenSpeicherungen, 0);
      expect(kartenDialoge, 2);
    },
  );

  test('während der Kartenfreigabe ist das kopierte Ziel dauerhaft als ausstehend gespeichert', () async {
    final staende = <String>[];
    freigaben.addListener(() {
      if (freigaben.aktuell?.titel != 'Lernlandkarte ändern?') return;
      final protokoll = (jsonDecode(
        File(p.join(ordner.path, 'uebertragungen.json')).readAsStringSync(),
      ) as List).cast<Map>();
      staende.add(
        protokoll.where((e) => e['kurs'] == 31).last['karten'] as String,
      );
    });
    kartenFreigabe = false;
    final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));
    expect(staende, ['ausstehend']);
    expect(ergebnis, contains('1 offen'));
    expect(moodle.restoreStarts, 1);
  });

  test('wechselnde Entwurfsadresse im Kartenhintergrund verhindert keine Übertragung', () async {
    moodle.karte.svgcode = moodle.karte.svgcode.replaceFirst(
      '</svg>',
      '<image href="${moodle.basis}/draftfile.php/55/user/draft/ENTWURF/background.png"/></svg>',
    );
    final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));
    expect(
      ergebnis,
      isNot(contains('Quellauswahl wurde seit dem Erfassen geändert')),
    );
    expect(moodle.restoreStarts, 1);
    expect(ergebnis, contains('1 verknüpft'));
  });

  test('Beschreibung der Quellkarte während der Startfreigabe geändert: Abbruch mit der Kategorie Formularinhalt', () async {
    freigaben.addListener(() {
      if (freigaben.aktuell?.titel.startsWith('Übertragung') != true) return;
      moodle.karte.intro = '${moodle.karte.intro} geändert';
    });
    final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));
    expect(ergebnis, contains('Quellauswahl wurde seit dem Erfassen geändert'));
    expect(ergebnis, contains('Formularinhalt, Einstellungen oder Bilddateien der Lernlandkarte weichen ab'));
    expect(ergebnis, isNot(contains('Aktivitätsauswahl oder Kartendaten')));
    expect(moodle.restoreStarts, 0);
    expect(moodle.kartenSpeicherungen, 0);
  });

  test(
    'zusätzliche fremde Verknüpfung an ursprünglich freiem Ort bleibt offen',
    () async {
      moodle.kopieAendern = (a) {
        if (a.modul != 'learningmap') return;
        final daten = jsonDecode(a.placestore!) as Map;
        for (final place in (daten['places'] as List).cast<Map>()) {
          if (place['id'] == 'p3') place['linkedActivity'] = 999999;
        }
        a.placestore = jsonEncode(daten);
      };
      final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));
      expect(ergebnis, contains('0 verknüpft, 1 offen'));
      expect(
        ergebnis,
        contains(
          'Kartendaten oder Ortsziele weichen von der Quellerfassung ab',
        ),
      );
      expect(moodle.kartenSpeicherungen, 1);
    },
  );

  test(
    'Profilwechsel während Kartenfreigabe schreibt keine Verknüpfung',
    () async {
      freigaben.addListener(() {
        if (freigaben.aktuell?.titel != 'Lernlandkarte ändern?') return;
        dienst.profil = Profil(
          kennung: 'fremd',
          name: 'Anderes Profil',
          adresse: moodle.basis.toString(),
          port: profil.port,
          mcpName: 'anderes',
        );
      });
      final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));
      expect(ergebnis, contains('1 unklar'));
      expect(moodle.kartenSpeicherungen, 0);
    },
  );

  test('Moodle ergänzt beim Wiederherstellen technische Kartenkennung, Formatversion und Standarddeckkraft', () async {
    moodle.kopieAendern = (a) {
      if (a.modul != 'learningmap') return;
      final daten = jsonDecode(a.placestore!) as Map;
      daten['mapid'] = 'neue-kartenkennung';
      daten['version'] = 2024072201;
      daten['strokeopacity'] = 1;
      a.placestore = jsonEncode(daten);
    };
    final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));
    expect(ergebnis, contains('1 verknüpft, 0 offen'));
    expect(
      links(inZiel(31, 'learningmap', 'ZZ Karte'))['p1'],
      inZiel(31, 'page', 'ZZ Seite A').cmid,
    );
    final daten =
        jsonDecode(inZiel(31, 'learningmap', 'ZZ Karte').placestore!) as Map;
    expect(daten['mapid'], 'neue-kartenkennung');
    expect(daten['version'], 2024072201);
    expect(daten['strokeopacity'], 1);
  });

  test(
    'abweichende Kartenbeschreibung bleibt vor dem Verknüpfen offen',
    () async {
      moodle.kopieAendern = (a) {
        if (a.modul == 'learningmap') a.intro = 'Fremde Beschreibung';
      };
      final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));

      expect(
        ergebnis,
        contains('Formularinhalte oder Kartendaten weichen von der Quelle ab'),
      );
      expect(ergebnis, contains('0 verknüpft, 1 offen'));
      expect(moodle.kartenSpeicherungen, 0);
    },
  );

  test(
    'frozen completion fields on source targets and map match unlocked restored copies',
    () async {
      moodle.seiteA
        ..completion = '2'
        ..completionFrozen = true;
      moodle.seiteB
        ..completion = '2'
        ..completionDisabled = true;
      moodle.karte
        ..completion = '2'
        ..completionFrozen = true;
      moodle.nativeZielverweise = true;

      final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));

      expect(ergebnis, contains('1 verknüpft, 0 offen'), reason: ergebnis);
      expect(
        ergebnis,
        allOf(
          contains('Abschlusseinstellungen nicht geprüft'),
          contains('„ZZ Karte“'),
          contains('„ZZ Seite A“'),
          contains('„ZZ Seite B“'),
        ),
        reason: ergebnis,
      );
      final mapLinks = links(inZiel(31, 'learningmap', 'ZZ Karte'));
      expect(mapLinks['p1'], inZiel(31, 'page', 'ZZ Seite A').cmid);
      expect(mapLinks['p2'], inZiel(31, 'page', 'ZZ Seite B').cmid);
    },
  );

  test(
    'frozen gradepass alongside pass-grade completion matches unlocked copy while editable gradepass still rejects mismatches',
    () async {
      // Frozen gradepass in source matches unlocked copy with editable gradepass.
      moodle.seiteA
        ..completion = '2'
        ..completionFrozen = true
        ..gradePass = '5,00'
        ..gradePassFrozen = true;
      moodle.nativeZielverweise = true;

      final ok = await client.tool('uebertragen', auftrag(ziele: [31]));
      expect(ok, contains('1 verknüpft, 0 offen'), reason: ok);

      // Editable gradepass in source (even with frozen completion) is still compared.
      moodle.seiteA.gradePassFrozen = false;
      moodle.kopieAendern = (a) {
        if (a.name == 'ZZ Seite A') a.gradePass = '8,00';
      };

      final mismatch = await client.tool('uebertragen', auftrag(ziele: [32]));
      expect(mismatch, contains('0 verknüpft, 1 offen'), reason: mismatch);
    },
  );

  test(
    'frozen source completion still keeps map open when target course has completion tracking off',
    () async {
      moodle.seiteA
        ..completion = '2'
        ..completionFrozen = true;
      moodle.kopieAendern = (a) {
        if (a.name == 'ZZ Seite A') a.completion = null;
      };

      final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));

      expect(ergebnis, contains('0 verknüpft, 1 offen'), reason: ergebnis);
      expect(
        ergebnis,
        contains('Das Ziel ist nicht mit übereinstimmendem Inhalt belegt'),
      );
    },
  );

  test(
    'frozen completion still rejects genuine content differences on restored targets',
    () async {
      moodle.seiteA
        ..completion = '2'
        ..completionFrozen = true;
      moodle.nativeZielverweise = true;
      moodle.kopieAendern = (a) {
        if (a.name == 'ZZ Seite A') a.html = '<p>Geänderter Inhalt</p>';
      };

      final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));

      expect(ergebnis, contains('0 verknüpft, 1 offen'), reason: ergebnis);
      expect(moodle.kartenSpeicherungen, 0);
    },
  );

  test(
    'non-frozen completion setting difference on unlocked source keeps map open',
    () async {
      moodle.seiteA.completion = '2';
      moodle.kopieAendern = (a) {
        if (a.name == 'ZZ Seite A') a.completion = '0';
      };

      final ergebnis = await client.tool('uebertragen', auftrag(ziele: [31]));

      expect(ergebnis, contains('0 verknüpft, 1 offen'), reason: ergebnis);
      expect(
        ergebnis,
        contains('Das Ziel ist nicht mit übereinstimmendem Inhalt belegt'),
      );
    },
  );

  test('gebundener Testbetrieb verteilt nur eigene ZZ-Proben und übernimmt ihre belegten Kopien für Folgeaktionen', () async {
    await dienst.stoppen();
    await client.schliessen();
    testbindung = true;
    normaleFreigabe = false;
    freigaben.stufe = Bestaetigungen.alle;
    await dienstStarten();
    final entwurf = Directory(p.join(ordner.path, 'eigen'))..createSync();
    final eigene = <_Akt>[];
    for (final name in ['ZZ Eigene A', 'ZZ Eigene B']) {
      final dateiLink = name.endsWith('A')
          ? '<a href="@@PLUGINFILE@@/zz-owned.txt">Datei</a>'
          : '';
      File(p.join(entwurf.path, 'page.html'))
          .writeAsStringSync('<p>$name</p>$dateiLink');
      final dateien = Directory(p.join(entwurf.path, 'dateien'))..createSync();
      File(p.join(dateien.path, 'zz-owned.txt'))
          .writeAsStringSync(moodle.dateiInhalt);
      final angelegt = await client.tool('aktivitaet_anlegen', {
        'kurs': 12,
        'abschnitt_id': 101,
        'typ': 'page',
        'name': name,
        'ordner': 'eigen',
      });
      expect(angelegt, contains('verified: true'), reason: angelegt);
      eigene.add(moodle.akt.singleWhere((a) => a.kurs == 12 && a.name == name));
    }
    final karteOrdner = Directory(p.join(ordner.path, 'eigene-karte'))
      ..createSync();
    moodle.background = pngHeader(1600, 900);
    File(p.join(karteOrdner.path, 'bereiche', 'backgroundfile', 'background.png'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(moodle.background);
    File(p.join(karteOrdner.path, 'lernlandkarte.json')).writeAsStringSync(
      jsonEncode({
        'breite': 800,
        'orte': [
          {'id': 'p1', 'x': 120, 'y': 200},
          {'id': 'p2', 'x': 700, 'y': 200},
        ],
        'wege': [
          {'von': 'p1', 'nach': 'p2'},
        ],
      }),
    );
    final angelegteKarte = await client.tool('aktivitaet_anlegen', {
      'kurs': 12,
      'abschnitt_id': 101,
      'typ': 'learningmap',
      'name': 'ZZ Eigene Karte',
      'ordner': 'eigene-karte',
    });
    expect(angelegteKarte, contains('verified: true'), reason: angelegteKarte);
    final quellKarte = moodle.akt.singleWhere(
      (a) => a.kurs == 12 && a.name == 'ZZ Eigene Karte',
    );
    final kartenEntwurf = File(
      p.join(ordner.path, 'cm-${quellKarte.cmid}', 'introeditor.html'),
    );
    kartenEntwurf.writeAsStringSync('<p>ZZ unverlorener Entwurf</p>');
    // Editing the description of the own ZZ map is a follow-up action too.
    final entwurfGespeichert = await client.tool('aendern', {
      'ordner': 'cm-${quellKarte.cmid}',
    });
    expect(entwurfGespeichert, contains('verified: true'), reason: entwurfGespeichert);
    // Die eigene Karte zu verknüpfen ist Ändern wie jedes andere.
    final automatischVorKarte = freigaben.testfreigaben;
    final verknuepft = await client.tool(
      'lernlandkarte_verknuepfungen_setzen',
      {
        'cmid': quellKarte.cmid,
        'name': quellKarte.name,
        'zuordnungen': [
          {'ort': 'p1', 'aktuell': 0, 'ziel': eigene[0].cmid},
          {'ort': 'p2', 'aktuell': 0, 'ziel': eigene[1].cmid},
        ],
      },
    );
    expect(verknuepft, contains('verified: true'), reason: verknuepft);
    expect(verknuepft, contains('automatisch freigegeben'));
    expect(freigaben.testfreigaben, automatischVorKarte + 1);
    expect(freigabeTitel, isNot(contains('Lernlandkarte ändern?')));
    freigabeTitel.clear();
    eigene.add(quellKarte);
    moodle.erinnerungMinute =
        24; // ausgeschaltetes Datum ist kein geänderter Inhalt
    moodle.nativeZielverweise = true;
    final ergebnis = await client.tool('uebertragen', {
      'sichtbarkeit': 'wie_quelle',
      'kurs': 12,
      'name_des_kurses': 'ZZ Quelle',
      'aktivitaeten': [
        for (final x in eigene) {'cmid': x.cmid, 'name': x.name},
      ],
      'ziele': [
        {'kurs': 31, 'name': 'ZZ Ziel 1', 'weg': 'aktueller_kurs_verschmelzen'},
      ],
    });
    expect(ergebnis, contains('1 fertig'), reason: ergebnis);
    expect(
      freigabeTitel,
      isEmpty,
      reason: 'keine persönliche Freigabe im begrenzten eigenen Testablauf',
    );
    final kartenKopie = inZiel(31, 'learningmap', 'ZZ Eigene Karte');
    final kopieLink = await client.tool('lernlandkarte_verknuepfungen_setzen', {
      'cmid': kartenKopie.cmid,
      'name': kartenKopie.name,
      'zuordnungen': [
        {
          'ort': 'p2',
          'aktuell': inZiel(31, 'page', 'ZZ Eigene B').cmid,
          'ziel': 0,
        },
      ],
    });
    expect(
      kopieLink,
      contains('verified: true'),
      reason: 'An unlinked place keeps its old label: $kopieLink',
    );
    expect(kopieLink, contains('Rückleseprüfung:'));
    expect(kopieLink, contains('Kartenzeichnung (SVG) ok'));
    expect(kopieLink, contains('Formularfelder ok'));
    final kopierterStore =
        jsonDecode(kartenKopie.placestore!) as Map<String, dynamic>;
    expect(
      (kopierterStore['places'] as List).singleWhere(
        (ort) => (ort as Map)['id'] == 'p2',
      ),
      isNot(contains('linkedActivity')),
    );
    expect(kopieLink, contains('automatisch freigegeben'));
    expect(freigabeTitel, isEmpty);
    final kopie = inZiel(31, 'page', 'ZZ Eigene A');
    moodle.dateiInhalt = 'Fremder ausgetauschter Dateiinhalt';
    final dateiGeaendert = await client.tool('loeschen', {
      'kurs': 31,
      'cmid': kopie.cmid,
      'name': kopie.name,
    });
    expect(
      dateiGeaendert,
      contains('Nicht ausgeführt'),
      reason: 'Dateibytes sind Teil des Testbesitzes',
    );
    moodle.dateiInhalt = 'Eigene Dateiprobe';
    freigabeTitel.clear();
    moodle.erinnerungAktiv = true;
    final terminGeaendert = await client.tool('loeschen', {
      'kurs': 31,
      'cmid': kopie.cmid,
      'name': kopie.name,
    });
    expect(
      terminGeaendert,
      contains('Nicht ausgeführt'),
      reason: 'Aktivierter Termin ist eine echte Änderung',
    );
    moodle.erinnerungAktiv = false;
    freigabeTitel.clear();
    final geloescht = await client.tool('loeschen', {
      'kurs': 31,
      'cmid': kopie.cmid,
      'name': kopie.name,
    });
    expect(geloescht, contains('verified: true'), reason: geloescht);
    expect(geloescht, contains('automatisch freigegeben'));
    final fremd = await client.tool('loeschen', {
      'kurs': 31,
      'cmid': 5000,
      'name': 'ZZ Seite A',
    });
    expect(fremd, contains('Nicht ausgeführt'));
    expect(moodle.akt.any((a) => a.cmid == 5000), isTrue);
    // Ein weiteres gebundenes Profil darf nur die in dieser App-Sitzung belegte Sicherung übernehmen.
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final profil2 = Profil(
      kennung: 'zweites',
      name: 'Zweites Testprofil',
      adresse: moodle.basis.toString(),
      port: socket.port,
      mcpName: 'zweites',
    );
    await socket.close();
    final freigaben2 = Freigaben(
      Protokoll(),
      stufe: Bestaetigungen.alle,
      frist: const Duration(milliseconds: 150),
    );
    final dienst2 = McpDienst(
      Einstellungen(profile: [profil2]),
      zugang,
      Protokoll(),
      freigaben2,
      ordner.path,
      profil: profil2,
      testzugang: Testzugang(
        kennung: profil2.kennung,
        datei: 'unused.env',
        adresse: profil2.adresse,
        kurse: {32, 33, 34},
        bilder: true,
      ),
      sicherungsordner: ordner.path,
    );
    await dienst2.starten();
    final client2 = McpTestClient(profil2.port);
    try {
      await client2.initialize();
      final datei = RegExp(r'Datei ([^\s]+\.mbz)')
          .firstMatch(ergebnis)!
          .group(1)!;
      moodle.nativeZielverweise = true;
      final uebernommen = await client2.tool('wiederherstellen_datei', {
        'datei': datei,
        'kurs': 32,
        'name': 'ZZ Ziel 2',
        'weg': 'aktueller_kurs_verschmelzen',
        'sichtbarkeit': 'wie_quelle',
      });
      expect(uebernommen, contains('Wiederhergestellt'), reason: uebernommen);
      expect(uebernommen, contains('Belegte eigene ZZ-Kopien'));
      expect(uebernommen, contains('automatisch freigegeben'));
      final karte2 = inZiel(32, 'learningmap', 'ZZ Eigene Karte');
      final gesetzt = await client2.tool(
        'lernlandkarte_verknuepfungen_setzen',
        {
          'cmid': karte2.cmid,
          'name': karte2.name,
          'zuordnungen': [
            {
              'ort': 'p1',
              'aktuell': inZiel(32, 'page', 'ZZ Eigene A').cmid,
              'ziel': 0,
            },
          ],
        },
      );
      expect(gesetzt, contains('automatisch freigegeben'));
      final nummer = RegExp(r'Nummer ([a-z0-9]+)')
          .firstMatch(uebernommen)!
          .group(1)!;
      karte2.svgcode = '<svg><circle id="extern-geaendert"/></svg>';
      await client2.tool('wiederherstellung_status', {'id': nummer});
      final vorher = freigaben2.testfreigaben;
      final stale = await client2.tool('loeschen', {
        'kurs': 32,
        'cmid': karte2.cmid,
        'name': karte2.name,
      });
      expect(stale, contains('Nicht ausgeführt'));
      expect(
        freigaben2.testfreigaben,
        vorher,
        reason: 'Status liest keine fremde Änderung als neuen Testbesitz ein',
      );
      // Fertig, aber inhaltlich abweichend: niemals neuen Testbesitz ableiten.
      moodle.kopieAendern = (a) {
        if (a.modul == 'learningmap') {
          a.svgcode = '<svg><circle id="fremder-inhalt"/></svg>';
        }
      };
      final abweichend = await client2.tool('wiederherstellen_datei', {
        'datei': datei,
        'kurs': 33,
        'name': 'ZZ Ziel 3',
        'weg': 'aktueller_kurs_verschmelzen',
        'sichtbarkeit': 'wie_quelle',
      });
      expect(abweichend, contains('Wiederhergestellt'), reason: abweichend);
      expect(abweichend, isNot(contains('Belegte eigene ZZ-Kopien')));
      final abweichendeKarte = inZiel(33, 'learningmap', 'ZZ Eigene Karte');
      final automatikVorher = freigaben2.testfreigaben;
      final nichtEigen = await client2.tool('loeschen', {
        'kurs': 33,
        'cmid': abweichendeKarte.cmid,
        'name': abweichendeKarte.name,
      });
      expect(nichtEigen, contains('Nicht ausgeführt'));
      expect(freigaben2.testfreigaben, automatikVorher);
      moodle.kopieAendern = null;
      moodle.kopieAendern = (a) {
        if (a.modul == 'learningmap') a.placestore = quellKarte.placestore;
      };
      final alteVerweise = await client2.tool('wiederherstellen_datei', {
        'datei': datei,
        'kurs': 34,
        'name': 'ZZ Ziel 4',
        'weg': 'aktueller_kurs_verschmelzen',
        'sichtbarkeit': 'wie_quelle',
      });
      expect(alteVerweise, contains('Wiederhergestellt'));
      expect(alteVerweise, isNot(contains('Belegte eigene ZZ-Kopien')));
      final alteKarte = inZiel(34, 'learningmap', 'ZZ Eigene Karte');
      final alteAutomatik = freigaben2.testfreigaben;
      final alteLoeschen = await client2.tool('loeschen', {
        'kurs': 34,
        'cmid': alteKarte.cmid,
        'name': alteKarte.name,
      });
      expect(alteLoeschen, contains('Nicht ausgeführt'));
      expect(freigaben2.testfreigaben, alteAutomatik);
      moodle.kopieAendern = null;
      final gesichert = moodle.gesichert;
      moodle.gesichert = {moodle.aussen.cmid};
      File(p.join(ordner.path, 'fremde-zz.mbz'))
          .writeAsBytesSync(moodle.archiv());
      moodle.gesichert = gesichert;
      final fremdeDatei = await client2.tool('wiederherstellen_datei', {
        'datei': 'fremde-zz.mbz',
        'kurs': 32,
        'name': 'ZZ Ziel 2',
        'weg': 'aktueller_kurs_verschmelzen',
        'sichtbarkeit': 'wie_quelle',
      });
      expect(fremdeDatei, contains('Nicht wiederhergestellt'));
      expect(
        freigaben2.testfreigaben,
        alteAutomatik,
        reason: 'ZZ-Namen im Archiv genügen nicht',
      );
    } finally {
      await dienst2.stoppen();
      await client2.schliessen();
    }
  });

  // Falltabelle der Schreibvorgang-Migration (#231, #344) für
  // lernlandkarte_verknuepfungen_setzen.
  group('lernlandkarte_verknuepfungen_setzen: Schreibvorgang', () {
    const abgelehntText =
        'Nicht ausgeführt: in der App abgelehnt oder nicht rechtzeitig freigegeben.';

    Future<String> setzen({int? ziel, String? name, int? aktuell}) =>
        client.tool('lernlandkarte_verknuepfungen_setzen', {
          'cmid': moodle.karte.cmid,
          'name': name ?? moodle.karte.name,
          'zuordnungen': [
            {
              'ort': 'p1',
              'aktuell': aktuell ?? moodle.seiteA.cmid,
              'ziel': ziel ?? moodle.seiteB.cmid,
            },
          ],
        });

    int sperren() => offeneSperren(zugang).length;

    test('abgelehnt: nichts geschrieben, keine Sperre, die eine Ablehnung', () async {
      kartenFreigabe = false;
      final antwort = await setzen();
      expect(antwort, contains(abgelehntText));
      expect(moodle.kartenSpeicherungen, 0);
      expect(links(moodle.karte)['p1'], moodle.seiteA.cmid);
      expect(sperren(), 0);
      expect(kartenDialoge, 1);
    });

    test('geschrieben und verifiziert: ein Speichern, zurückgelesen, keine Sperre', () async {
      final antwort = await setzen();
      expect(antwort, contains('verified: true'), reason: antwort);
      expect(antwort, contains('Verknüpfungen der Karte ok'));
      expect(moodle.kartenSpeicherungen, 1);
      expect(links(moodle.karte)['p1'], moodle.seiteB.cmid);
      expect(links(moodle.karte)['p2'], moodle.seiteB.cmid);
      expect(sperren(), 0);
    });

    test('Gleichzeitiges Schreiben und aendern_status schließen ohne gegenseitiges Warten ab', () async {
      expect(await setzen(), contains('verified: true'));
      final vorgang = Schreibdatensatz(zugang, Formularziel.aktivitaet(moodle.karte.cmid)).id;
      // Das erste Lesen nach der Freigabe hält Moodle an. Gleichzeitig fragt
      // die Lehrkraft den vorherigen Schreibausgang derselben Karte ab.
      beiKartenfreigabe = () => moodle.kartenFormularAnhalten = true;
      final schreiben = setzen(ziel: moodle.seiteA.cmid, aktuell: moodle.seiteB.cmid);
      await moodle.kartenFormularLaeuft.future;
      final status = aendernStatus(zugang, vorgang: vorgang, arbeitsordner: ordner.path);
      moodle.kartenFormularFortsetzen.complete();

      var schreibenFertig = false, statusFertig = false;
      unawaited(schreiben.then((_) => schreibenFertig = true, onError: (_) => schreibenFertig = true));
      unawaited(status.then((_) => statusFertig = true, onError: (_) => statusFertig = true));
      final antworten = await bisEreignis(
        Future.wait([schreiben, status]),
        was: 'Writing and aendern_status both finishing',
        diagnose: () => 'writing finished: $schreibenFertig; status finished: $statusFertig; '
            'open locks: ${sperren()}\nLog:\n${protokoll.eintraege.map((e) => e.text).join('\n')}',
      );
      expect(antworten[0], contains('verified: true'));
      expect(antworten[1], contains('abgeschlossen (verified: true)'));
      expect(moodle.kartenSpeicherungen, 2);
      expect(links(moodle.karte)['p1'], moodle.seiteA.cmid);
      expect(sperren(), 0);
    });

    test('Name stimmt nicht: abgebrochen vor der Freigabe', () async {
      final antwort = await setzen(name: 'ZZ Falscher Name');
      expect(antwort, contains('Abgebrochen, nichts geändert'), reason: antwort);
      expect(antwort, contains('heißt in Moodle „ZZ Karte"'), reason: antwort);
      expect(antwort, isNot(contains('verified: true')));
      expect(kartenDialoge, 0);
      expect(moodle.kartenSpeicherungen, 0);
      expect(sperren(), 0);
    });

    test('Stand während der Freigabe geändert: nichts geschrieben, keine Sperre', () async {
      beiKartenfreigabe = () => moodle.karte.intro = '<p>Anders</p>';
      final antwort = await setzen();
      expect(antwort, matches(RegExp('[Ss]eit der Freigabe')));
      expect(moodle.kartenSpeicherungen, 0);
      expect(links(moodle.karte)['p1'], moodle.seiteA.cmid);
      expect(sperren(), 0);
    });

    test('von Moodle abgelehnt: keine Sperre, nichts geändert', () async {
      moodle.kartenSpeichern = 'ablehnen';
      final antwort = await setzen();
      expect(antwort, contains('verified: false'), reason: antwort);
      expect(antwort, contains('Moodle hat das Formular nicht angenommen'), reason: antwort);
      expect(antwort, isNot(contains('verified: true')));
      expect(moodle.kartenSpeicherungen, 0);
      expect(links(moodle.karte)['p1'], moodle.seiteA.cmid);
      expect(sperren(), 0);
      // Eine Ablehnung sperrt nicht: Der nächste Versuch kommt bis zur Freigabe.
      moodle.kartenSpeichern = null;
      final nochmal = await setzen();
      expect(nochmal, contains('verified: true'), reason: nochmal);
    });

    test('keine Antwort beim Senden: unklarer Ausgang sperrt die Karte (E37)', () async {
      moodle.kartenSpeichern = 'ohneAntwort';
      final antwort = await setzen();
      expect(antwort, contains('Ausgang unklar'), reason: antwort);
      expect(antwort, contains('Nicht erneut schreiben'), reason: antwort);
      expect(antwort, contains('aendern_status'), reason: antwort);
      expect(antwort, isNot(contains('verified: true')));
      expect(sperren(), 1);
      moodle.kartenSpeichern = null;
      final dialoge = kartenDialoge;
      final nochmal = await setzen();
      expect(nochmal, contains('Nicht erneut schreiben'));
      expect(kartenDialoge, dialoge, reason: 'gesperrt: keine neue Freigabe');
      expect(moodle.kartenSpeicherungen, 0);
    });

    test('gespeichert, aber Zurücklesen scheitert: unklar, Sperre', () async {
      moodle.kartenLesenScheitertNachSpeichern = true;
      final antwort = await setzen();
      expect(antwort, contains('verified: false'), reason: antwort);
      expect(moodle.kartenSpeicherungen, 1);
      expect(sperren(), 1);
    });

    test('Moodle meldet Erfolg, speichert aber nichts: verified false, keine Sperre', () async {
      moodle.kartenSpeichern = 'ohneWirkung';
      final antwort = await setzen();
      expect(antwort, contains('verified: false'), reason: antwort);
      expect(antwort, contains('abweichend'));
      expect(links(moodle.karte)['p1'], moodle.seiteA.cmid);
      expect(sperren(), 0);
    });

    test('Sitzung beim Senden abgelaufen: ein Senden, Meldung, nichts gespeichert, keine Sperre', () async {
      moodle.kartenSpeichern = 'sitzungAbgelaufen';
      final antwort = await setzen();
      expect(antwort, contains('Sitzung während des Schreibens abgelaufen.'), reason: antwort);
      expect(antwort, isNot(contains('verified: true')));
      expect(antwort, isNot(contains('Ausgang unklar')));
      expect(moodle.kartenSendungen, 1, reason: 'nie wiederholt');
      expect(moodle.kartenSpeicherungen, 0);
      expect(links(moodle.karte)['p1'], moodle.seiteA.cmid);
      expect(sperren(), 0, reason: 'abgelaufene Sitzung sperrt nicht');
      // Nach der neuen Anmeldung geht der Auftrag von vorn.
      moodle.kartenSpeichern = null;
      final nochmal = await setzen();
      expect(nochmal, contains('verified: true'), reason: nochmal);
      expect(links(moodle.karte)['p1'], moodle.seiteB.cmid);
    });

    test('SSO-Sitzung beim Senden abgelaufen: ein Senden, Bitte um neue Anmeldung, keine Sperre', () async {
      await dienst.stoppen();
      await client.schliessen();
      zugang = MoodleZugang.fuerTestOhneAnmeldung(
        Protokoll(),
        moodle.basis,
        schreibvorgaengeOrdner: p.join(ordner.path, 'vorgaenge-sso'),
      );
      await zugang.ssoAnmeldenFuerTest(
        starter: FakeAnmeldeStarter(
          cookies: {'MoodleSession': 'test'},
          skript: (b) => b.navigiere('${moodle.basis}/my/'),
        ),
      );
      await dienstStarten();
      moodle.kartenSpeichern = 'sitzungAbgelaufen';
      final antwort = await setzen();
      expect(antwort, contains('Die Sitzung ist abgelaufen.'), reason: antwort);
      expect(antwort, contains('Im Browser anmelden'), reason: antwort);
      expect(antwort, isNot(contains('verified: true')));
      expect(antwort, isNot(contains('Ausgang unklar')));
      expect(moodle.kartenSendungen, 1, reason: 'unter SSO nie wiederholt');
      expect(moodle.kartenSpeicherungen, 0);
      expect(links(moodle.karte)['p1'], moodle.seiteA.cmid);
      expect(sperren(), 0);
      zugang.abmelden(stillschweigend: true);
    });

    test('mehrere Zuordnungen, eine ungültig: nichts geschrieben', () async {
      final antwort = await client.tool('lernlandkarte_verknuepfungen_setzen', {
        'cmid': moodle.karte.cmid,
        'name': moodle.karte.name,
        'zuordnungen': [
          {'ort': 'p1', 'aktuell': moodle.seiteA.cmid, 'ziel': moodle.seiteB.cmid},
          {'ort': 'p2', 'aktuell': moodle.seiteA.cmid, 'ziel': moodle.seiteA.cmid},
        ],
      });
      expect(antwort, contains('Die Verknüpfung von Ort „p2" ist seit dem Lesen anders'), reason: antwort);
      expect(antwort, isNot(contains('verified: true')));
      expect(kartenDialoge, 0);
      expect(moodle.kartenSpeicherungen, 0);
      expect(sperren(), 0);
    });

    test('mehrere Zuordnungen in einem Aufruf: ein Speichern, alle zurückgelesen', () async {
      final antwort = await client.tool('lernlandkarte_verknuepfungen_setzen', {
        'cmid': moodle.karte.cmid,
        'name': moodle.karte.name,
        'zuordnungen': [
          {'ort': 'p1', 'aktuell': moodle.seiteA.cmid, 'ziel': moodle.seiteB.cmid},
          {'ort': 'p2', 'aktuell': moodle.seiteB.cmid, 'ziel': moodle.seiteA.cmid},
        ],
      });
      expect(antwort, contains('verified: true'), reason: antwort);
      expect(moodle.kartenSpeicherungen, 1);
      expect(links(moodle.karte)['p1'], moodle.seiteB.cmid);
      expect(links(moodle.karte)['p2'], moodle.seiteA.cmid);
    });

    test('level "keine": written without approval, with notice and log entry', () async {
      freigaben.stufe = Bestaetigungen.keine;
      final antwort = await setzen();
      expect(antwort, contains('verified: true'), reason: antwort);
      expect(antwort, contains('Ohne Freigabe ausgeführt'), reason: antwort);
      expect(kartenDialoge, 0);
      expect(links(moodle.karte)['p1'], moodle.seiteB.cmid);
      expect(
        freigaben.protokoll.eintraege.map((e) => e.text),
        contains(startsWith('Ohne Freigabe (Bestätigungen: keine): Lernlandkarte ändern?')),
      );
    });

    // Zu füllen, was die App gerade selbst verborgen angelegt hat, gehört zum Anlegen (E20).
    test('map created hidden by the app: no approval on "mittel"', () async {
      zugang.selbstAngelegt.add(moodle.karte.cmid);
      moodle.karte.sichtbar = false;
      final antwort = await setzen();
      expect(antwort, contains('verified: true'), reason: antwort);
      expect(kartenDialoge, 0);
    });

    for (final stufe in [Bestaetigungen.mittel, Bestaetigungen.alle]) {
      test('level "${stufe.text}": asks, a refusal writes nothing', () async {
        freigaben.stufe = stufe;
        kartenFreigabe = false;
        expect(await setzen(), contains(abgelehntText));
        expect(kartenDialoge, 1);
        expect(moodle.kartenSpeicherungen, 0);
      });
    }
  });
}
