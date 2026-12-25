// aendern über MCP gegen das Moodle-Doppel: die Falltabelle der
// Schreibvorgang-Migration (#231, #336) für Aktivitäten und Fragen,
// auf der Wurzel und unter einem Basispfad.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _seiteCmid = 101;
const _seiteName = 'ZZ Textseite';
const _sammlungCmid = 201;
const _frageStartId = 301;
const _alterText = '<p>ZZ alter Text</p>';
const _neuerText = '<p>ZZ neuer Text</p>';
const _drawing = '<p>ZZ</p>[[jsxgraph]]<b onclick="x()">ZZ</b>[[/jsxgraph]]';

class _AendernDoppel extends MoodleDoppel {
  String seiteName = _seiteName;
  String seiteHtml = _alterText;
  String questionType = 'shortanswer';

  final List<({int id, String name, String html})> frageVersionen = [
    (id: _frageStartId, name: 'ZZ Frage', html: _alterText),
  ];
  int _naechsteFrageId = _frageStartId + 1;

  _AendernDoppel({super.basispfad}) {
    seiten['/course/modedit.php'] = (q) => _seiteFormular(int.parse(q['update']!));
    formulare['/course/modedit.php'] = SeitenFormular(
      (_, f) {
        seiteName = f['name']!.single;
        seiteHtml = f['page[text]']!.single;
      },
      ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}',
    );

    // Fragensammlung + Frage für frage_lesen, neuesteFragen und aendern.
    seiten['/question/bank/importquestions/import.php'] = (q) =>
        '<form class="mform" method="post" action="$basis/question/bank/importquestions/import.php?cmid=${q['cmid']}">'
        '<select name="category"><option value="1,55" selected>ZZ Kategorie (1)</option></select></form>';
    seiten['/question/bank/exportquestions/export.php'] = (q) =>
        '<form class="mform" method="post" action="$basis/question/bank/exportquestions/export.php?cmid=${q['cmid']}">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="_qf__qbank_exportquestions_export_form" value="1">'
        '<select name="category"><option value="1,55" selected>ZZ Kategorie (1)</option></select>'
        '<select name="format"><option value="xml" selected>xml</option></select>'
        '<input type="hidden" name="cattofile" value="1"><input type="hidden" name="contexttofile" value="1"></form>';
    leseFormulare['/question/bank/exportquestions/export.php'] = (_, _) =>
        '/pluginfile.php/55/question/export/1/export.xml';
    seiten['/pluginfile.php/55/question/export/1/export.xml'] = (_) {
      final neueste = frageVersionen.last;
      return '<?xml version="1.0" encoding="UTF-8"?>\n<quiz>\n'
          '<!-- question: ${neueste.id}  -->\n'
          '<question type="$questionType"><name><text>${const HtmlEscape().convert(neueste.name)}</text></name>'
          '<questiontext format="html"><text><![CDATA[${neueste.html}]]></text></questiontext>'
          '<idnumber>zz-1</idnumber></question>\n</quiz>';
    };
    seiten['/question/bank/exporttoxml/exportone.php'] = (q) {
      final id = int.parse(q['id']!);
      final v = frageVersionen.firstWhere((x) => x.id == id);
      return '<?xml version="1.0" encoding="UTF-8"?>\n<quiz>\n'
          '<!-- question: ${v.id}  -->\n'
          '<question type="$questionType"><name><text>${const HtmlEscape().convert(v.name)}</text></name>'
          '<questiontext format="html"><text><![CDATA[${v.html}]]></text></questiontext>'
          '<idnumber>zz-1</idnumber></question>\n</quiz>';
    };
    seiten['/question/bank/editquestion/question.php'] = (q) {
      final id = int.parse(q['id']!);
      final v = frageVersionen.firstWhere((x) => x.id == id);
      return '<form class="mform" method="post" action="$basis/question/bank/editquestion/question.php?cmid=$_sammlungCmid&id=${v.id}">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<input type="hidden" name="id" value="${v.id}">'
          '<input type="hidden" name="cmid" value="$_sammlungCmid">'
          '<input type="hidden" name="qtype" value="$questionType">'
          '<input type="hidden" name="category" value="1,55">'
          '<input type="hidden" name="_qf__qtype_${questionType}_edit_form" value="1">'
          '<div class="fitem row"><label class="col-form-label">Fragetitel</label>'
          '<div class="felement" data-fieldtype="text"><input type="text" name="name" value="${const HtmlEscape(HtmlEscapeMode.attribute).convert(v.name)}"></div></div>'
          '<div class="fitem row"><label class="col-form-label">Fragetext</label>'
          '<div class="felement" data-fieldtype="editor">'
          '<textarea name="questiontext[text]">${const HtmlEscape().convert(v.html)}</textarea>'
          '<input type="hidden" name="questiontext[itemid]" value="7">'
          '</div></div>'
          '<input type="submit" name="submitbutton" value="Änderungen speichern"></form>';
    };
    formulare['/question/bank/editquestion/question.php'] = SeitenFormular(
      (_, f) {
        final neu = (
          id: _naechsteFrageId++,
          name: f['name']!.single,
          // Moodle kürzt abschließenden Leerraum beim Speichern von Fragenfeldern (#378).
          html: f['questiontext[text]']!.single.trimRight(),
        );
        frageVersionen.add(neu);
      },
      ziel: (_) => '/question/edit.php?cmid=$_sammlungCmid&lastchanged=$_naechsteFrageId',
    );
  }

  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode({
          'course': {
            'sectionlist': ['1']
          },
          'section': [
            {'id': 1, 'number': 1, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [_seiteCmid]}
          ],
          'cm': [
            {'id': _seiteCmid, 'module': 'page', 'name': seiteName, 'visible': 1, 'sectionid': 1}
          ],
        });
  }

  /// Legt „von Hand" eine neuere Version der Frage an.
  void neuereFrageVersion() => frageVersionen.add((
        id: _naechsteFrageId++,
        name: frageVersionen.last.name,
        html: '<p>ZZ von Hand geändert</p>',
      ));

  String _seiteFormular(int cmid) => '<form class="mform" method="post" action="$basis/course/modedit.php">'
      '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
      '<input type="hidden" name="modulename" value="page">'
      '<input type="hidden" name="_qf__mod_page_mod_form" value="1">'
      '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
      '<input type="hidden" name="update" value="$cmid">'
      '<div class="fitem row"><label class="col-form-label">Name</label>'
      '<div class="felement" data-fieldtype="text"><input type="text" name="name" value="${const HtmlEscape(HtmlEscapeMode.attribute).convert(seiteName)}"></div></div>'
      '<div class="fitem row"><label class="col-form-label">Seiteninhalt</label>'
      '<div class="felement" data-fieldtype="editor">'
      '<textarea name="page[text]">${const HtmlEscape().convert(seiteHtml)}</textarea>'
      '<input type="hidden" name="page[itemid]" value="777">'
      '</div></div>'
      '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>';
}

late _AendernDoppel _doppel;
late SchreibPruefstand _stand;

Future<Map<String, Object?>> _seiteVorbereiten({String text = _neuerText}) async {
  final gelesen = await _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _seiteCmid});
  final ordner = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(gelesen)![1]!;
  File('$ordner/page.html').writeAsStringSync(text);
  return {'ordner': ordner};
}

Future<Map<String, Object?>> _frageVorbereiten({String text = '$_neuerText\n'}) async {
  final gelesen = await _stand.ohneFreigabe('frage_lesen', {'sammlung': _sammlungCmid, 'frage': _frageStartId});
  final ordner = RegExp(r'Ordner: (.+?frage-\d+)').firstMatch(gelesen)![1]!;
  File('$ordner/questiontext.html').writeAsStringSync(text);
  return {'ordner': ordner};
}

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      setUp(() async {
        _doppel = _AendernDoppel(basispfad: basispfad);
        _stand = await SchreibPruefstand.starten(_doppel);
      });
      tearDown(() => _stand.stoppen());

      group('Aktivität ändern', _aktivitaet);
      group('Frage ändern', _frage);
    });
  }
}

void _aktivitaet() {
  test('Abgelehnte Freigabe: nichts wird geschrieben, nichts gesperrt, einheitliche Antwort', () async {
    final a = await _stand.mitFreigabe('aendern', await _seiteVorbereiten(), ja: false);
    expect(a.anfrage.titel, 'Änderung speichern?');
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.antwort, abgelehnt);
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
    expect(_doppel.seiteHtml, _alterText);
  });

  test('Freigegeben: geschrieben, zurückgelesen, verified', () async {
    final a = await _stand.mitFreigabe('aendern', await _seiteVorbereiten(), ja: true);
    expect(a.antwort, contains('Gespeichert:'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.schreibversuche, ['/course/modedit.php']);
    expect(_doppel.gelesenNach(1), contains('/course/modedit.php'));
    expect(_doppel.seiteHtml, _neuerText);
    expect(_stand.sperren, isEmpty);
  });

  test('course content is read as HTML, a drawing included: stopped before anything is sent', () async {
    final args = await _seiteVorbereiten(text: _drawing);
    final antwort = await _stand.ohneFreigabe('aendern', args);
    expect(antwort, contains('Code ohne Abschottung'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_doppel.seiteHtml, _alterText);
  });

  test('Eingebundener Name mit ..%2F: Abbruch, bevor etwas gesendet wird', () async {
    final args = await _seiteVorbereiten(text: '<p><img src="@@PLUGINFILE@@/..%2F..%2Fgeheim.json" alt="ZZ"></p>');
    final antwort = await _stand.ohneFreigabe('aendern', args);
    expect(antwort, contains('kein einfacher Dateiname'));
    expect(antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Moodle meldet Erfolg ohne Wirkung: verified: false, nichts gesperrt', () async {
    _doppel.schreibenOhneWirkung = true;
    final a = await _stand.mitFreigabe('aendern', await _seiteVorbereiten(), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_stand.sperren, isEmpty);
  });

  test('Stand in Moodle während der Freigabe geändert: Abbruch vor dem Schreiben', () async {
    final a = await _stand.mitFreigabe(
      'aendern',
      await _seiteVorbereiten(),
      ja: true,
      waehrenddessen: () => _doppel.seiteHtml = '<p>ZZ von Hand</p>',
    );
    expect(a.antwort, contains('seit dem Lesen geändert'));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
    expect(_doppel.seiteHtml, '<p>ZZ von Hand</p>');
  });

  test('Fehler von Moodle vor dem Senden: nichts geschrieben, nichts gesperrt', () async {
    final args = await _seiteVorbereiten();
    _doppel.lesenScheitert.add('/course/modedit.php');
    final antwort = await _stand.ohneFreigabe('aendern', args);
    expect(antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  for (final status in [HttpStatus.ok, HttpStatus.forbidden]) {
    test('Beim Senden abgelehnt (HTTP $status): nicht verified, keine Sperre, Ordner bleibt', () async {
      final args = await _seiteVorbereiten();
      _doppel.ablehnenAb = 1;
      _doppel.ablehnenSeitenStatus = status;
      final a = await _stand.mitFreigabe('aendern', args, ja: true);
      expect(_doppel.schreibversuche, ['/course/modedit.php']);
      expect(a.antwort, isNot(contains('verified: true')));
      expect(a.antwort, isNot(contains('Ausgang unklar')));
      expect(_stand.sperren, isEmpty);
      expect(_doppel.seiteHtml, _alterText);
      expect(File('${args['ordner']}/page.html').readAsStringSync(), _neuerText);
    });
  }

  test('Keine Antwort beim Senden: ein Versuch, Ausgang unklar, gesperrt', () async {
    final args = await _seiteVorbereiten();
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('aendern', args, ja: true);
    expect(_doppel.schreibversuche, ['/course/modedit.php']);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, isNot(contains('Nicht gespeichert')));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_stand.sperren, hasLength(1));
    final zweite = await _stand.ohneFreigabe('aendern', args);
    expect(zweite, contains('aendern_status'));
    expect(_doppel.schreibversuche, hasLength(1));
  });

  test('Keine Antwort beim Zurücklesen: kein verified, gesperrt', () async {
    _doppel.ruecklesenAbreissenAb = 1;
    final a = await _stand.mitFreigabe('aendern', await _seiteVorbereiten(), ja: true);
    expect(_doppel.schreibversuche, ['/course/modedit.php']);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(a.antwort, contains('Ausgang unklar'));
    expect(_stand.sperren, hasLength(1));
  });

  test('Stufe „keine": ohne Freigabe geschrieben, in Antwort und Protokoll vermerkt', () async {
    final args = await _seiteVorbereiten();
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await _stand.ohneFreigabe('aendern', args);
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(_stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): Änderung speichern?')));
  });

  test('Sitzung beim Senden abgelaufen: einmal neu angemeldet, gespeichert, keine Sperre', () async {
    _doppel.sitzungAbgelaufenBei.add(1);
    final a = await _stand.mitFreigabe('aendern', await _seiteVorbereiten(), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.seiteHtml, _neuerText);
    expect(_stand.sperren, isEmpty);
  });

  test('Sitzung abgelaufen, beim Neuversuch hat sich der Stand geändert: nichts gespeichert, keine Sperre', () async {
    final args = await _seiteVorbereiten();
    final form = _doppel.seiten['/course/modedit.php']!;
    _doppel.seiten['/course/modedit.php'] = (q) {
      // Nach dem abgelaufenen Senden hat jemand die Seite geändert.
      if (_doppel.schreibversuche.isNotEmpty) _doppel.seiteHtml = '<p>ZZ von Hand geändert</p>';
      return form(q);
    };
    _doppel.sitzungAbgelaufenBei.add(1);
    final a = await _stand.mitFreigabe('aendern', args, ja: true);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(_doppel.schreibversuche, ['/course/modedit.php'], reason: 'nichts doppelt gesendet');
    expect(_doppel.seiteHtml, '<p>ZZ von Hand geändert</p>');
    expect(_stand.sperren, isEmpty);
  });

  test('Schutzdienst beim Senden: Übergabe an die Lehrkraft, keine Sperre', () async {
    final args = await _seiteVorbereiten();
    _doppel.schutzBei.add(1);
    final dialoge = <String>[];
    void horchen() {
      final aktuell = _stand.freigaben.aktuell;
      if (aktuell == null || !aktuell.offen) return;
      dialoge.add(aktuell.titel);
      // Erste Freigabe annehmen, Übergabe-Bitte ablehnen („Lassen").
      scheduleMicrotask(() => _stand.freigaben.entscheiden(dialoge.length == 1));
    }

    _stand.freigaben.addListener(horchen);
    try {
      final antwort = await _stand.client.tool('aendern', args);
      expect(dialoge, ['Änderung speichern?', 'Bitte selbst in Moodle speichern']);
      expect(antwort, contains('gelassen'));
      expect(antwort, isNot(contains('verified: true')));
      expect(_stand.sperren, isEmpty);
    } finally {
      _stand.freigaben.removeListener(horchen);
    }
  });
}

void _frage() {
  test('STACK question: the code of a drawing is not read as HTML', () async {
    _doppel.questionType = 'stack';
    final a = await _stand.mitFreigabe('aendern', await _frageVorbereiten(text: _drawing), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.frageVersionen.last.html, _drawing);
  });

  for (final type in ['shortanswer', 'multichoice']) {
    test('$type question: a drawing is read as HTML, stopped before anything is sent', () async {
      _doppel.questionType = type;
      final antwort = await _stand.ohneFreigabe('aendern', await _frageVorbereiten(text: _drawing));
      expect(antwort, contains('Code ohne Abschottung'));
      expect(_doppel.schreibversuche, isEmpty);
    });
  }

  test('STACK question: a file named only in a drawing is checked as a file, not as an element', () async {
    const drawing = '[[jsxgraph]]<iframe src="@@PLUGINFILE@@/w.html"></iframe>[[/jsxgraph]]';
    const file = '<!DOCTYPE html><html><head><title>ZZ</title></head><body><script>x()</script></body></html>';
    _doppel.questionType = 'stack';
    _doppel.frageVersionen[0] = (id: _frageStartId, name: 'ZZ Frage', html: drawing);
    final args = await _frageVorbereiten(text: '<p>ZZ neu</p>$drawing');
    final path = '${args['ordner']}/dateien/w.html';
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(file);
    final antwort = await _stand.ohneFreigabe('aendern', args);
    expect(antwort, contains('Code in einer Datei, die kein Element ist'));
    expect(antwort, isNot(contains('nicht abgeschotteten Rahmen')));
    expect(File(path).readAsStringSync(), file);
    expect(_doppel.schreibversuche, isEmpty);
  });

  test('the type in the folder has to be the one in Moodle', () async {
    _doppel.questionType = 'stack';
    final args = await _frageVorbereiten(text: _drawing);
    _doppel.questionType = 'shortanswer';
    final antwort = await _stand.ohneFreigabe('aendern', args);
    expect(antwort, contains('keine STACK-Frage'));
    expect(_doppel.schreibversuche, isEmpty);
  });

  test('Reading collects the files of a drawing except in a STACK question', () async {
    const path = '/pluginfile.php/9/zz/zz/1/zz-punkt.svg';
    _doppel.seiten[path] = (_) => '<svg xmlns="http://www.w3.org/2000/svg"></svg>';
    final html = '[[jsxgraph]]<img src="${_doppel.basis}$path" alt="ZZ" onclick="x()">[[/jsxgraph]]';
    _doppel.seiteHtml = html;
    _doppel.frageVersionen.add((id: _frageStartId, name: 'ZZ Frage', html: html));
    _doppel.frageVersionen.removeAt(0);
    Future<(bool, bool)> read(String tool, Map<String, Object?> args) async {
      final answer = await _stand.ohneFreigabe(tool, args);
      final folder = RegExp(r'Ordner: (.+?(?:cm|frage)-\d+)').firstMatch(answer)![1]!;
      return (File('$folder/dateien/zz-punkt.svg').existsSync(), answer.contains('ohne Abschottung'));
    }

    const question = {'sammlung': _sammlungCmid, 'frage': _frageStartId};
    expect(await read('aktivitaet_lesen', {'cmid': _seiteCmid}), (true, true));
    expect(await read('frage_lesen', question), (true, true));
    _doppel.questionType = 'stack';
    Directory(_stand.arbeitsordner).listSync(recursive: true).whereType<File>()
        .where((f) => f.path.endsWith('.svg')).forEach((f) => f.deleteSync());
    expect(await read('frage_lesen', question), (false, false));
  });

  test('Freigegeben: neue Version mit abschließendem Zeilenumbruch verified', () async {
    final a = await _stand.mitFreigabe('aendern', await _frageVorbereiten(), ja: true);
    expect(a.antwort, contains('Gespeichert:'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.frageVersionen, hasLength(2));
    expect(_doppel.frageVersionen.last.html, _neuerText);
    expect(_stand.sperren, isEmpty);
  });

  test('Neuere Fragenversion während der Freigabe: Abbruch vor dem Schreiben', () async {
    final a = await _stand.mitFreigabe(
      'aendern',
      await _frageVorbereiten(),
      ja: true,
      waehrenddessen: _doppel.neuereFrageVersion,
    );
    expect(a.antwort, allOf(contains('neueste Version'), contains('Nichts gespeichert')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

}
