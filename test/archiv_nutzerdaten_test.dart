// Offline prüfbar: die erweiterte Archivprüfung (A1, E22) und die Formularregeln der Sicherung.
// Die Archive sind nachgebaut (gzip + Tar mit dem archive-Paket); die Elementnamen folgen dem
// Quelltext von Moodle und sind nicht an echten Sicherungen gemessen (UNGEMESSEN).
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart';
import 'package:moocp/moodle/elemente.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sicherung_regeln.dart';
import 'package:moocp/moodle/wiederherstellung_regeln.dart';
import 'package:moocp/protokoll.dart';

Uint8List _mbz(Map<String, String> dateien, {List<ArchiveFile> binaer = const []}) {
  final archive = Archive();
  for (final e in dateien.entries) {
    archive.addFile(ArchiveFile.bytes(e.key, utf8.encode(e.value)));
  }
  binaer.forEach(archive.addFile);
  return Uint8List.fromList(const GZipEncoder().encodeBytes(TarEncoder().encodeBytes(archive)));
}

String _backup({String aktivitaeten = '<activity><modulename>page</modulename><title>ZZ Seite</title></activity>', String einstellungen = ''}) =>
    '<moodle_backup><information><format>moodle2</format><type>activity</type>'
    '<activities>$aktivitaeten</activities><settings>$einstellungen</settings></information></moodle_backup>';

String _hash(String zeichen) => List.filled(40, zeichen).join();

/// files.xml mit einer Datei und die Datei selbst, so wie Moodle sie ablegt: unter ihrem Hash, ohne Endung.
({Map<String, String> xml, List<ArchiveFile> datei}) _datei(String name, String inhalt, {String hash = 'a'}) {
  final h = _hash(hash);
  return (
    xml: {
      'files.xml': '<files><file id="1"><contenthash>$h</contenthash><filename>$name</filename>'
          '<component>mod_page</component><userid>2</userid><author>E. Mustermann</author></file></files>',
    },
    datei: [ArchiveFile.bytes('files/${h.substring(0, 2)}/$h', utf8.encode(inhalt))],
  );
}

String _esc(String html) => html.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

String _seite(String html) => '<activity><page><content>${_esc(html)}</content></page></activity>';

void main() {
  group('Einträge zu Personen', () {
    for (final (datei, eintrag) in const [
      ('comments.xml', '<comments><comment id="1"><userid>5</userid></comment></comments>'),
      ('logs.xml', '<logs><log id="1"><userid>5</userid></log></logs>'),
      ('course/enrolments.xml', '<enrolments><enrols><enrol id="1"><user_enrolments><enrolment id="1"><userid>5</userid></enrolment></user_enrolments></enrol></enrols></enrolments>'),
      ('gradebook.xml', '<gradebook><grade_grades><grade_grade id="1"><userid>5</userid></grade_grade></grade_grades></gradebook>'),
      ('activities/page_1/grades.xml', '<activity_gradebook><grade_grades><grade_grade id="1"/></grade_grades></activity_gradebook>'),
      ('activities/page_1/roles.xml', '<roles><role_assignments><assignment id="1"><userid>5</userid></assignment></role_assignments></roles>'),
      ('activities/page_1/completion.xml', '<completions><completion id="1"><userid>5</userid></completion></completions>'),
      ('groups.xml', '<groups><group id="1"><members><member id="1"><userid>5</userid></member></members></group></groups>'),
      ('badges.xml', '<badges><badge id="1"><userid>5</userid></badge></badges>'),
    ]) {
      test('$datei mit Einträgen: Nutzerdaten, abgelehnt', () async {
        final b = await archivPruefen(_mbz({'moodle_backup.xml': _backup(), datei: eintrag}));
        expect(b.ok, isFalse);
        expect(b.nutzerdaten, isTrue, reason: 'nur dann löscht die Sicherung die Datei');
        expect(b.grund, isNot(contains('5')), reason: 'keine Inhalte in der Meldung');
      });
    }

    test('leere Dateien derselben Namen (Platzhalter) werden angenommen', () async {
      final b = await archivPruefen(_mbz({
        'moodle_backup.xml': _backup(),
        'comments.xml': '<comments></comments>',
        'logs.xml': '<logs></logs>',
        'course/enrolments.xml': '<enrolments><enrols><enrol id="1"><user_enrolments></user_enrolments></enrol></enrols></enrolments>',
        'gradebook.xml': '<gradebook><grade_items></grade_items><grade_grades></grade_grades></gradebook>',
        'activities/page_1/grades.xml': '<activity_gradebook><grade_grades></grade_grades></activity_gradebook>',
        'activities/page_1/roles.xml': '<roles><role_assignments></role_assignments></roles>',
        'activities/page_1/completion.xml': '<completions></completions>',
      }));
      expect(b.ok, isTrue, reason: b.grund);
    });

    test('files.xml und questions.xml mit Kennungen der Lehrkraft sind keine Nutzerdaten von Lernenden', () async {
      final b = await archivPruefen(_mbz({
        'moodle_backup.xml': _backup(),
        'files.xml': '<files><file id="1"><userid>2</userid><author>E. Mustermann</author></file></files>',
        'questions.xml':
            '<questions><question_bank_entry id="1"><question_version><question_versions><questions><question><createdby>2</createdby><modifiedby>2</modifiedby></question></questions></question_versions></question_version></question_bank_entry></questions>',
        'calendar.xml': '<events><event id="1"><userid>2</userid></event></events>',
      }));
      expect(b.ok, isTrue, reason: b.grund);
      expect(b.nutzerdaten, isFalse);
      // Die App liest die Kennungen nicht und sagt das (archivAutorenHinweis).
      expect(archivPruefbericht(b.ungeprueft), contains(archivAutorenHinweis));
    });

    for (final (art, datei, inhalt) in const [
      ('forum', 'forum.xml', '<activity><forum id="1"><discussions><discussion id="1"><posts><post id="1"><message>x</message></post></posts></discussion></discussions></forum></activity>'),
      ('glossary', 'glossary.xml', '<activity><glossary id="1"><entries><entry id="1"><concept>x</concept></entry></entries></glossary></activity>'),
      ('data', 'data.xml', '<activity><data id="1"><records><record id="1"/></records></data></activity>'),
      ('wiki', 'wiki.xml', '<activity><wiki id="1"><subwikis><subwiki id="1"><userid>5</userid></subwiki></subwikis></wiki></activity>'),
      ('assign', 'assign.xml', '<activity><assign id="1"><submissions><submission id="1"/></submissions></assign></activity>'),
      ('quiz', 'quiz.xml', '<activity><quiz id="1"><attempts><attempt id="1"/></attempts></quiz></activity>'),
    ]) {
      test('$art mit Beiträgen oder Einträgen von Lernenden: abgelehnt', () async {
        final b = await archivPruefen(_mbz({
          'moodle_backup.xml': _backup(aktivitaeten: '<activity><modulename>$art</modulename><title>ZZ</title></activity>'),
          'activities/${art}_1/$datei': inhalt,
        }));
        expect(b.ok, isFalse);
        expect(b.nutzerdaten, isTrue);
        expect(b.grund, contains(art));
      });

      test('$art ohne Beiträge (leere Hüllen): angenommen', () async {
        final leer = inhalt.replaceAll(RegExp(r'<(discussion|post|entry|record|subwiki|submission|attempt)\b.*?(/>|</\1>)'), '');
        final b = await archivPruefen(_mbz({
          'moodle_backup.xml': _backup(aktivitaeten: '<activity><modulename>$art</modulename><title>ZZ</title></activity>'),
          'activities/${art}_1/$datei': leer,
        }));
        expect(b.ok, isTrue, reason: b.grund);
      });
    }

    test('ein Beitrag in einer Aktivitätsdatei, die sich nicht als XML lesen lässt, wird am Rohtext erkannt', () async {
      final b = await archivPruefen(_mbz({
        'moodle_backup.xml': _backup(aktivitaeten: '<activity><modulename>forum</modulename><title>ZZ</title></activity>'),
        'activities/forum_1/forum.xml': '<activity><forum><discussions><discussion id="1"><posts><post id="1">',
      }));
      expect(b.ok, isFalse);
      expect(b.nutzerdaten, isTrue);
    });

    test('Arten ohne eigenen Dateiaufbau erscheinen als nicht geprüft, reine Inhaltsarten nicht', () async {
      final b = await archivPruefen(_mbz({
        'moodle_backup.xml': _backup(
            aktivitaeten: '<activity><modulename>page</modulename><title>A</title></activity>'
                '<activity><modulename>board</modulename><title>B</title></activity>'
                '<activity><modulename>forum</modulename><title>C</title></activity>'),
      }));
      expect(b.ok, isTrue, reason: b.grund);
      expect(b.ungeprueft, ['board']);
      final bericht = archivPruefbericht(b.ungeprueft);
      expect(bericht, contains('Eingaben von Lernenden in board'));
      expect(bericht, contains('Nicht geprüft:'));
      expect(bericht, isNot(contains('nicht enthalten (geprüft)')));
    });

    test('die erweiterten Optionen in moodle_backup.xml zählen als Nutzerdaten', () async {
      for (final name in ['comments', 'role_assignments', 'calendarevents', 'anonymize']) {
        final b = await archivPruefen(_mbz({
          'moodle_backup.xml': _backup(
              einstellungen: '<setting><level>root</level><name>$name</name><value>1</value></setting>'),
        }));
        expect(b.ok, isFalse, reason: name);
        expect(b.nutzerdaten, isTrue, reason: name);
      }
    });
  });

  group('Code im Archiv (E22)', () {
    Future<ArchivBefund> pruefe(Map<String, String> dateien, {List<ArchiveFile> binaer = const [], bool ablehnen = true}) =>
        archivPruefen(_mbz({'moodle_backup.xml': _backup(), ...dateien}, binaer: binaer), codeAblehnen: ablehnen);

    test('<script>, Ereignis-Attribute, javascript: und srcdoc im Text eines Felds: abgelehnt, ohne Inhalt in der Meldung', () async {
      for (final html in [
        '<p>Hallo</p><script>alert(1)</script>',
        '<p onclick="tuWas()">Hallo</p>',
        '<a href="javascript:tuWas()">Hallo</a>',
        '<iframe srcdoc="<p>x</p>"></iframe>',
      ]) {
        final b = await pruefe({'activities/page_1/page.xml': _seite(html)});
        expect(b.ok, isFalse, reason: html);
        expect(b.nutzerdaten, isFalse, reason: 'Code ist kein Grund, die Sicherung zu löschen');
        expect(b.grund, contains('activities/page_1/page.xml'));
        expect(b.grund, isNot(contains('tuWas')));
        expect(b.grund, isNot(contains('alert')));
        expect(b.code, isNotEmpty);
      }
    });

    test('ein Rahmen ohne genau die Abschottung wird abgelehnt, ein abgeschotteter nicht', () async {
      final offen = await pruefe({
        'activities/page_1/page.xml':
            _seite('<iframe sandbox="allow-scripts allow-same-origin" src="@@PLUGINFILE@@/spiel.html"></iframe>'),
      });
      expect(offen.ok, isFalse);
      expect(offen.grund, contains('Rahmen ohne Abschottung'));
      final zu = await pruefe({
        'activities/page_1/page.xml': _seite('<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/spiel.html"></iframe>'),
      });
      expect(zu.ok, isTrue, reason: zu.grund);
    });

    test('ein Element in einer Frage ist nicht vorgesehen', () async {
      final b = await pruefe({
        'questions.xml':
            '<questions><question><questiontext>${_esc('<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/spiel.html"></iframe>')}</questiontext></question></questions>',
      });
      expect(b.ok, isFalse);
      expect(b.grund, contains('Element in einer Frage'));
    });

    test('HTML-Datei mit Code, die kein Element ist: abgelehnt', () async {
      final d = _datei('infoblatt.html', '<html><body><script>x()</script></body></html>');
      final b = await pruefe(d.xml, binaer: d.datei);
      expect(b.ok, isFalse);
      expect(b.grund, contains('.html-Datei mit Code'));
      expect(b.grund, isNot(contains('infoblatt')), reason: 'der Dateiname steht nicht in der Meldung');
    });

    test('SVG und XML mit Code: abgelehnt; SVG ohne Code: angenommen', () async {
      final svg = _datei('bild.svg', '<svg xmlns="http://www.w3.org/2000/svg"><script>x()</script></svg>', hash: 'b');
      expect((await pruefe(svg.xml, binaer: svg.datei)).ok, isFalse);
      final ohne = _datei('bild.svg', '<svg xmlns="http://www.w3.org/2000/svg"><circle r="3"/></svg>', hash: 'c');
      expect((await pruefe(ohne.xml, binaer: ohne.datei)).ok, isTrue);
    });

    test('ein Element der App (Kopf, abgeschotteter Rahmen, Regeln eingehalten) darf Code haben', () async {
      final kopf = elementKopf(Instanzadresse.ausEingabe('https://moodle.schule.example')!);
      final html = '<!DOCTYPE html><html lang="de"><head>\n$kopf\n</head><body><button id="b">Los</button>'
          '<script>document.getElementById("b").onclick = function () { this.textContent = "Fertig"; };</script></body></html>';
      final d = _datei('uebung.html', html, hash: 'e');
      final ok = await pruefe({
        ...d.xml,
        'activities/page_1/page.xml': _seite('<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/uebung.html"></iframe>'),
      }, binaer: d.datei);
      expect(ok.ok, isTrue, reason: ok.grund);

      // Dieselbe Datei ohne Rahmen, der sie einbindet, ist kein Element.
      final ohneRahmen = await pruefe(d.xml, binaer: d.datei);
      expect(ohneRahmen.ok, isFalse);

      // Ohne den Kopf der App ebenso, auch mit Rahmen.
      final ohneKopf = _datei('uebung.html', '<html><head></head><body><script>x()</script></body></html>', hash: 'f');
      final b = await pruefe({
        ...ohneKopf.xml,
        'activities/page_1/page.xml': _seite('<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/uebung.html"></iframe>'),
      }, binaer: ohneKopf.datei);
      expect(b.ok, isFalse);
    });

    test('die Befunde tragen die Regel je Art, die Zeilen bleiben wie bisher, kein Inhalt aus dem Archiv', () async {
      final skript = _datei('hilfe.js', 'geheimeFunktion();', hash: '2');
      final html = _datei('blatt.html', '<html><body><script>geheimerCode()</script></body></html>', hash: '3');
      final files = '<files>'
          '<file id="1"><contenthash>${_hash('2')}</contenthash><filename>hilfe.js</filename></file>'
          '<file id="2"><contenthash>${_hash('3')}</contenthash><filename>blatt.html</filename></file>'
          '</files>';
      final b = await pruefe({
        'files.xml': files,
        'activities/page_1/page.xml': _seite('<p>Hallo</p><script>geheimerText()</script>'),
        'activities/page_2/page.xml':
            _seite('<iframe sandbox="allow-scripts allow-same-origin" src="@@PLUGINFILE@@/x.html"></iframe>'),
      }, binaer: [...skript.datei, ...html.datei], ablehnen: false);
      expect(b.ok, isTrue, reason: b.grund);
      final regeln = {for (final x in b.codeBefunde) x.regel};
      expect(regeln, {CodeRegel.codeImText, CodeRegel.rahmen, CodeRegel.skriptdatei, CodeRegel.dokumentdatei});
      expect(b.code, [for (final x in b.codeBefunde) x.zeile]);
      expect(b.code, contains('activities/page_1/page.xml: Code im Text (1 Stelle)'));
      expect(b.code, contains('activities/page_2/page.xml: Rahmen ohne Abschottung (1)'));
      expect(b.code.any((z) => z.contains('Skriptdatei (.js)')), isTrue);
      expect(b.code.any((z) => z.contains('.html-Datei mit Code, kein abgeschottetes Element')), isTrue);
      expect(b.code.join(), isNot(anyOf(contains('geheim'), contains('hilfe'), contains('blatt'))));
      final rahmen = b.codeBefunde.firstWhere((x) => x.regel == CodeRegel.rahmen);
      expect(rahmen.risiken.single, contains('nennt die Prüfung einer Sicherung nicht'));
    });

    test('nicht lesbares XML und Element in einer Frage geben ungeprueft und elementInFrage', () async {
      final b = await pruefe({
        'activities/page_1/page.xml': '<activity><page><content>&lt;script&gt;x()&lt;/script&gt;</content></page>',
        'questions.xml':
            '<questions><question><questiontext>${_esc('<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/spiel.html"></iframe>')}</questiontext></question></questions>',
      }, ablehnen: false);
      expect({for (final x in b.codeBefunde) x.regel}, {CodeRegel.ungeprueft, CodeRegel.elementInFrage});
    });

    group('questions by type', () {
      Future<List<String>> found(String qtype, String html) async => (await pruefe({
            'questions.xml': '<question_categories><question_category><info>ZZ</info><questions><question>$qtype'
                '<questiontext>${_esc(html)}</questiontext></question></questions></question_category></question_categories>',
          }, ablehnen: false))
              .code;

      const drawing = '[[jsxgraph]]<script>x()</script>[[/jsxgraph]]';
      const one = ['questions.xml: Code im Text (1 Stelle)'];

      test('program code and Maxima code with a comparison or a matrix are clean', () async {
        final b = await pruefe({
          'questions.xml': '<questions><question><qtype>coderunner</qtype><coderunner_testcases><coderunner_testcase>'
              '<testcode>${_esc('if (i<n && once) p->x = 1;')}</testcode>'
              '</coderunner_testcase></coderunner_testcases></question><question><qtype>stack</qtype>'
              '<questionvariables>${_esc('/* n<m, so only one root */ m: [[style, 1], [include, 2]]; ta: x>1;')}'
              '</questionvariables></question></questions>',
        });
        expect(b.ok, isTrue, reason: b.grund);
      });

      test('the note under a backup names what is in it', () {
        const loads = CodeBefund(CodeRegel.stackLoads, 'questions.xml: x'), code = CodeBefund(CodeRegel.codeImText, 'y');
        expect(archivCodeHinweis([loads]), allOf(contains('STACK-Fragen'), isNot(contains('Code'))));
        expect(archivCodeHinweis([code]), allOf(contains('Code im Text'), isNot(contains('STACK'))));
        expect(archivCodeHinweis([loads, code]), allOf(contains('STACK-Fragen'), contains('Code im Text')));
      });

      test('the code of a drawing is not read as HTML in a STACK question only', () async {
        expect(await found('<qtype>stack</qtype>', drawing), isEmpty);
        for (final qtype in ['<qtype>shortanswer</qtype>', '<qtype>multichoice</qtype>', '']) {
          expect(await found(qtype, drawing), one, reason: qtype);
        }
        expect(await found('<qtype>stack</qtype>', '<script>x()</script>'), one);
      });

      test('course content and the description of a category are read as HTML', () async {
        final page = await pruefe({'activities/page_1/page.xml': _seite(drawing)}, ablehnen: false);
        expect(page.code, ['activities/page_1/page.xml: Code im Text (1 Stelle)']);
        final category = await pruefe({
          'questions.xml': '<question_categories><question_category><info>${_esc(drawing)}</info></question_category>'
              '</question_categories>',
        }, ablehnen: false);
        expect(category.code, one);
      });

      test('a block that loads from outside is a finding in a STACK question, without its content', () async {
        for (final html in ['[[geogebra]][[/geogebra]]', '[[jsxgraph version="cdn"]]var a;[[/jsxgraph]]']) {
          expect(await found('<qtype>stack</qtype>', html), ['questions.xml: STACK-Frage lädt von außen (1)']);
          expect(await found('<qtype>essay</qtype>', html), isEmpty, reason: 'only STACK runs the block');
        }
      });
    });

    test('an address is checked as the browser reads it', () async {
      for (final address in ['&#106;avascript:x()', 'javas&#10;cript:x()']) {
        final b = await pruefe({'activities/page_1/page.xml': _seite('<a href="$address">a</a>')}, ablehnen: false);
        expect(b.code, ['activities/page_1/page.xml: Code im Text (1 Stelle)'], reason: address);
      }
    });

    test('codeAblehnen: true lehnt ab, mit dem Text aus archivCodeGrund', () async {
      final b = await pruefe({'activities/page_1/page.xml': _seite('<script>x()</script>')});
      expect(b.ok, isFalse);
      expect(b.grund, archivCodeGrund(b.code));
      expect(b.codeBefunde.single.regel, CodeRegel.codeImText);
    });

    test('Text ohne Code und eine HTML-Datei ohne Code bleiben unberührt', () async {
      final d = _datei('blatt.html', '<html><body><p>Hallo</p></body></html>', hash: '1');
      final b = await pruefe({
        ...d.xml,
        'activities/page_1/page.xml': _seite('<p>Ein <b>Text</b> mit On = Off und Manuskript.</p>'),
      }, binaer: d.datei);
      expect(b.ok, isTrue, reason: b.grund);
      expect(b.code, isEmpty);
    });
  });

  group('course badges', () {
    const badges = '<badges><badge id="1"><name>ZZ Badge</name><usercreated>2</usercreated>'
        '<manual_awards><manual_award id="1"><recipientid>5</recipientid><issuerid>2</issuerid></manual_award>'
        '</manual_awards></badge></badges>';

    test('a foreign archive with manual awards is accepted', () async {
      final b = await archivPruefen(_mbz({'moodle_backup.xml': _backup(), 'badges.xml': badges}));
      expect(b.ok, isTrue, reason: b.grund);
      expect(b.nutzerdaten, isFalse);
      expect(archivPruefbericht(b.ungeprueft), contains('Verleihungen von Hand'));
    });

    test('manual awards do not excuse other user data', () async {
      final b = await archivPruefen(_mbz({'moodle_backup.xml': _backup(), 'badges.xml': badges, 'users.xml': '<users/>'}));
      expect(b.ok, isFalse);
      expect(b.nutzerdaten, isTrue);
    });
  });

  group('Formularfelder der Sicherung', () {
    MapEntry<String, String> e(String k, String v) => MapEntry(k, v);

    test('setting_root_users mit 1 oder einem unbekannten Wert ist ein Abbruch', () {
      expect(nutzerdatenPflichtFehler([e('setting_root_users', '1')]), isNotNull);
      expect(nutzerdatenPflichtFehler([e('setting_root_users', 'x')]), isNotNull);
      expect(nutzerdatenPflichtFehler([e('setting_root_users', '0')]), isNull);
      // Der letzte Wert zählt (Moodle setzt vor das Kontrollkästchen ein verstecktes Feld).
      expect(nutzerdatenPflichtFehler([e('setting_root_users', '0'), e('setting_root_users', '1')]), isNotNull);
      expect(nutzerdatenAusdruecklichAus([e('setting_root_users', '0')]), isTrue);
    });

    test('fehlt setting_root_users und ist keine Nutzerdaten-Option eingeschaltet: kein Abbruch (Lehrkraft ohne Nutzerdaten-Recht)', () {
      expect(nutzerdatenPflichtFehler([e('stage', '1')]), isNull);
      expect(nutzerdatenPflichtFehler([e('stage', '1'), e('setting_activity_page_7_userinfo', '0')]), isNull);
      expect(nutzerdatenPflichtFehler([e('stage', '1'), e('setting_root_logs', '0')]), isNull);
    });

    test('fehlt setting_root_users, aber eine Nutzerdaten-Option ist eingeschaltet: Abbruch', () {
      expect(nutzerdatenPflichtFehler([e('stage', '1'), e('setting_root_enrolments', '1')]), contains('setting_root_enrolments'));
      expect(nutzerdatenPflichtFehler([e('stage', '1'), e('setting_activity_page_7_userinfo', '1')]), contains('userinfo'));
    });

    test('die Bestätigung einer Sicherung ohne setting_root_users besteht, solange keine Nutzerdaten eingeschaltet sind', () {
      Felder seite({String? users, String? userinfo}) => [
            e('stage', '4'),
            e('setting_activity_page_7_included', '1'),
            if (users != null) e('setting_root_users', users),
            if (userinfo != null) e('setting_activity_page_7_userinfo', userinfo),
          ];
      expect(bestaetigungFehler(seite(users: '0'), cmid: 7), isNull);
      expect(bestaetigungFehler(seite(), cmid: 7), isNull);
      expect(bestaetigungFehler(seite(userinfo: '1'), cmid: 7), contains('userinfo'));
      expect(bestaetigungFehler(seite(users: '1'), cmid: 7), contains('setting_root_users'));
    });

    test('weitere Optionen mit Personenbezug werden auf 0 gesetzt und von der Bestätigung geprüft', () {
      const optionen = ['role_assignments', 'comments', 'calendarevents', 'anonymize'];
      for (final o in optionen) {
        expect(nutzerdatenOptionen, contains(o));
      }
      final vorher = [for (final o in optionen) e('setting_root_$o', '1'), e('setting_root_users', '1')];
      final nachher = nutzerdatenAus(vorher);
      for (final o in optionen) {
        expect(letzteWerte(nachher)['setting_root_$o'], '0', reason: o);
      }
      expect(nutzerdatenEingeschaltet(vorher), isNotNull);
      expect(nutzerdatenEingeschaltet(nachher), isNull);
      // Fehlt eine dieser Optionen, zählt sie als aus (sie hängen an users); nur users selbst ist Pflicht.
      expect(ohneNutzerdaten([e('setting_root_users', '0')]), isTrue);
    });

    test('competencies, permissions und contentbankcontent sind bewusst keine Nutzerdaten-Optionen', () {
      for (final o in ['competencies', 'permissions', 'contentbankcontent']) {
        expect(nutzerdatenOptionen, isNot(contains(o)), reason: o);
      }
    });

    test('die Positivliste lässt ein Formular der Sicherung ohne setting_root_users durch, solange keine Nutzerdaten eingeschaltet sind', () {
      final z = MoodleZugang(Protokoll());
      bool post(List<MapEntry<String, String>> f) =>
          z.erlaubt('POST', Uri.parse('https://m.example/backup/backup.php'), f);
      final voll = [
        e('stage', '2'),
        e('_qf__backup_schema_form', '1'),
        e('sesskey', 'abc'),
        e('setting_root_users', '0'),
      ];
      expect(post(voll), isTrue);
      // Lehrkraft ohne Nutzerdaten-Recht: Moodle lässt das Feld weg.
      expect(post([for (final x in voll) if (x.key != 'setting_root_users') x]), isTrue);
      // Fehlt das Feld, aber eine Nutzerdaten-Option ist an, bleibt es ein Abbruch.
      expect(post([for (final x in voll) if (x.key != 'setting_root_users') x, e('setting_root_logs', '1')]), isFalse);
      expect(post([for (final x in voll) x.key == 'setting_root_users' ? e(x.key, '1') : x]), isFalse);
    });
  });

  group('Herkunft einer Sicherungsdatei', () {
    Iterable<({String datei, String? pruefsumme})> eigene() => [
          (datei: 'kurs-k12-2026-11-05_090000.mbz', pruefsumme: 'abc'),
          (datei: 'unterordner/seite.mbz', pruefsumme: null),
        ];

    test('gleicher Name und gleiche Prüfsumme: eigen, auch mit anderem Trennzeichen', () {
      expect(sicherungsHerkunft(eigene(), 'kurs-k12-2026-11-05_090000.mbz', 'abc'), SicherungsHerkunft.eigen);
      expect(sicherungsHerkunft([(datei: r'unter\ordner.mbz', pruefsumme: 'x')], 'unter/ordner.mbz', 'x'),
          SicherungsHerkunft.eigen);
    });

    test('gleicher Name, andere Prüfsumme oder nicht geprüfter Vorgang: geändert', () {
      expect(sicherungsHerkunft(eigene(), 'kurs-k12-2026-11-05_090000.mbz', 'xyz'), SicherungsHerkunft.geaendert);
      expect(sicherungsHerkunft(eigene(), 'unterordner/seite.mbz', 'abc'), SicherungsHerkunft.geaendert);
    });

    test('kein Vorgang mit diesem Namen: fremd', () {
      expect(sicherungsHerkunft(eigene(), 'woanders.mbz', 'abc'), SicherungsHerkunft.fremd);
      expect(sicherungsHerkunft(const [], 'a.mbz', 'abc'), SicherungsHerkunft.fremd);
    });
  });
}
