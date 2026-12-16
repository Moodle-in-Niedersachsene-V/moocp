// fragen_verschieben, fragen_version_importieren und der Speicherschritt der
// Rundlaufprobe (E38) über MCP gegen das Moodle-Doppel: die Falltabelle der
// Schreibvorgang-Migration (#231, #340), auf der Wurzel und unter einem Basispfad.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _sammlung = 12;
const _zweiteSammlung = 13;

class _Version {
  _Version(this.id, this.nr, this.xml, {this.status = 'ready'});
  final int id;
  final int nr;
  String xml;
  String status;

  String get name => XmlDocument.parse('<r>$xml</r>').findAllElements('name').first.innerText.trim();
  String get questiontext =>
      XmlDocument.parse('<r>$xml</r>').findAllElements('questiontext').firstOrNull?.getElement('text')?.innerText ?? '';
}

class _Eintrag {
  _Eintrag(this.kategorie, this.idnummer, this.typ);
  int kategorie;
  String idnummer;
  final String typ;
  final List<_Version> versionen = [];
  _Version get neueste => versionen.last;
}

class _FragenDoppel extends MoodleDoppel {
  final Map<int, String> banken = {_sammlung: 'ZZ Bank', _zweiteSammlung: 'ZZ Zweite Bank'};
  final Map<int, String> kategorien = {1: 'ZZ Probe', 2: 'ZZ Ziel', 3: 'ZZ Ziel zwei'};
  final Map<int, int> bankVon = {1: _sammlung, 2: _sammlung, 3: _zweiteSammlung};
  final List<_Eintrag> eintraege = [];
  int _naechsteId = 100;
  List<int>? _hochgeladen;
  bool entwurfOhneNummer = false;
  bool pluginLegtNichtAn = false;
  String Function(String xml)? beimExport;
  void Function()? nachPluginImport;

  int _bank(int kat) => bankVon[kat] ?? _sammlung;
  static int _kontext(int bank) => bank == _sammlung ? 55 : 60 + bank;

  static String frageXml(String typ, String name, String idnummer, String antwort) => '''<question type="$typ">
  <name><text>$name</text></name>
  <questiontext format="html"><text><![CDATA[<p>Frage $name</p>]]></text></questiontext>
  <defaultgrade>1.0000000</defaultgrade>
  <hidden>0</hidden>
  <idnumber>$idnummer</idnumber>
  <answer fraction="100" format="html"><text>$antwort</text></answer>
</question>''';

  _Eintrag legeAn(String typ, String name, String idnummer, {String antwort = 'A', int kategorie = 1}) {
    final e = _Eintrag(kategorie, idnummer, typ);
    e.versionen.add(_Version(_naechsteId++, 1, frageXml(typ, name, idnummer, antwort)));
    eintraege.add(e);
    return e;
  }

  _Version neueVersion(_Eintrag e, {String? antwort, String status = 'ready'}) {
    final v = _Version(
      _naechsteId++,
      e.neueste.nr + 1,
      antwort == null
          ? e.neueste.xml
          : e.neueste.xml.replaceAll(RegExp(r'<text>[^<]*</text></answer>'), '<text>$antwort</text></answer>'),
      status: status,
    );
    e.versionen.add(v);
    return v;
  }

  _Version? _version(int id) {
    for (final e in eintraege) {
      for (final v in e.versionen) {
        if (v.id == id) return v;
      }
    }
    return null;
  }

  _Eintrag? _eintragVon(int versionId) => eintraege.where((e) => e.versionen.any((v) => v.id == versionId)).firstOrNull;

  int _anzahlIn(int kat) => eintraege.where((e) => e.kategorie == kat && e.versionen.isNotEmpty).length;

  String _optionen(int cmid) => [
        for (final k in kategorien.keys.where((k) => _bank(k) == cmid))
          '<option value="$k,${_kontext(cmid)}">${kategorien[k]} (${_anzahlIn(k)})</option>',
      ].join();

  String _ausgeliefert(_Version v) => beimExport?.call(v.xml) ?? v.xml;

  _FragenDoppel({super.basispfad}) {
    seiten['/question/banks.php'] = (_) => '<div id="region-main">${[
          for (final b in banken.entries) '<a href="$basis/mod/qbank/view.php?id=${b.key}">${b.value}</a>',
        ].join()}</div>';

    seiten['/question/bank/importquestions/import.php'] = (q) {
      final cmid = int.tryParse(q['cmid'] ?? '') ?? _sammlung;
      return '<form class="mform" method="post" action="$basis/question/bank/importquestions/import.php?cmid=$cmid">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<select name="category">${_optionen(cmid)}</select></form>';
    };

    seiten['/question/bank/exportquestions/export.php'] = (q) {
      final cmid = int.tryParse(q['cmid'] ?? '') ?? _sammlung;
      return '<form class="mform" method="post" action="$basis/question/bank/exportquestions/export.php?cmid=$cmid">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<input type="hidden" name="_qf__qbank_exportquestions_export_form" value="1">'
          '<select name="category">${_optionen(cmid)}</select>'
          '<select name="format"><option value="xml" selected>xml</option></select>'
          '<input type="hidden" name="cattofile" value="1">'
          '<input type="hidden" name="contexttofile" value="1"></form>';
    };

    leseFormulare['/question/bank/exportquestions/export.php'] = (q, felder) {
      final kat = int.parse((felder['category']?.first ?? '1,55').split(',').first);
      return '/pluginfile.php/${_kontext(_bank(kat))}/question/export/$kat/export.xml';
    };

    seiten['/question/bank/exporttoxml/exportone.php'] = (q) {
      final id = int.parse(q['id']!);
      final v = _version(id);
      if (v == null) {
        throw const SeitenFehler(
          500,
          '<div class="errormessage">Ungültiger Datensatz</div>'
          '<a href="https://docs.moodle.org/501/de/error/moodle/invalidrecord">Mehr</a>',
        );
      }
      return '<?xml version="1.0" encoding="UTF-8"?>\n<quiz>\n<!-- question: ${v.id}  -->\n${_ausgeliefert(v)}\n</quiz>';
    };

    seiten['/question/bank/importasversion/import.php'] = (q) {
      final id = int.parse(q['id']!);
      final cmid = int.tryParse(q['cmid'] ?? '') ?? _sammlung;
      return '<script>var r = {"id":"3","name":"x","type":"upload"};</script>'
          '<form class="mform" method="post" action="$basis/question/bank/importasversion/import.php">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<input type="hidden" name="_qf__qbank_importasversion_form_import_form" value="1">'
          '<input type="hidden" name="newfile" value="9">'
          '<input type="hidden" name="force" value="0">'
          '<input type="hidden" name="id" value="$id">'
          '<input type="hidden" name="courseid" value="0">'
          '<input type="hidden" name="cmid" value="$cmid">'
          '<input type="hidden" name="returnurl" value="/question/edit.php?cmid=$cmid">'
          '<input type="submit" name="submitbutton" value="Importieren"></form>';
    };

    formulare['/question/bank/importasversion/import.php'] = SeitenFormular(
      (q, felder) {
        final id = int.parse(felder['id']!.first);
        final e = _eintragVon(id);
        final xml = utf8.decode(_hochgeladen ?? const [], allowMalformed: true);
        final fragen = XmlDocument.parse(xml).rootElement.findElements('question').toList();
        if (e != null && fragen.length == 1 && !pluginLegtNichtAn) {
          e.versionen.add(_Version(_naechsteId++, e.neueste.nr + 1, fragen.single.toXmlString()));
          nachPluginImport?.call();
        }
      },
      ziel: (_) => '/question/edit.php?cmid=$_sammlung',
    );

    seiten['/question/bank/editquestion/question.php'] = (q) {
      final id = int.parse(q['id']!);
      final v = _version(id);
      if (v == null) throw const SeitenFehler(404, '<div class="errormessage">Nicht gefunden</div>');
      return '<script>var r = {"id":"3","name":"x","type":"upload"};</script>'
          '<form class="mform" method="post" action="$basis/question/bank/editquestion/question.php?cmid=$_sammlung&id=${v.id}">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<input type="hidden" name="id" value="${v.id}">'
          '<input type="hidden" name="cmid" value="$_sammlung">'
          '<input type="hidden" name="_qf__qtype_shortanswer_edit_form" value="1">'
          '<input type="text" name="name" value="${v.name}">'
          '<input type="hidden" name="questiontext[itemid]" value="7">'
          '<textarea name="questiontext[text]">${const HtmlEscape().convert(v.questiontext)}</textarea>'
          '<select name="status">'
          '<option value="ready"${v.status == 'ready' ? ' selected' : ''}>Bereit</option>'
          '<option value="draft"${v.status == 'draft' ? ' selected' : ''}>Entwurf</option>'
          '</select>'
          '<input type="submit" name="submitbutton" value="Änderungen speichern"></form>';
    };

    formulare['/question/bank/editquestion/question.php'] = SeitenFormular(
      (q, felder) {
        final id = int.parse(felder['id']!.first);
        final v = _version(id)!;
        final e = _eintragVon(id)!;
        final nv = _Version(_naechsteId++, e.neueste.nr + 1, v.xml, status: felder['status']?.first ?? 'ready');
        e.versionen.add(nv);
      },
      ziel: (_) => '/question/edit.php?cmid=$_sammlung${entwurfOhneNummer ? '' : '&lastchanged=$_naechsteId'}',
      abgelehnt: (_) =>
          '<form class="mform" method="post"><div class="fitem"><div class="col-form-label">Status</div>'
          '<div class="alert-danger">Nicht speicherbar</div></div></form>',
    );

    seiten['/question/bank/previewquestion/preview.php'] = (_) => '<div class="que"><p>Vorschau</p></div>';

    seiten['/question/bank/deletequestion/delete.php'] = (q) {
      final ids = q.keys.where((k) => RegExp(r'^q\d+$').hasMatch(k)).map((k) => k.substring(1)).join(',');
      final zeilen = [
        for (final s in ids.split(','))
          if (_version(int.parse(s)) case final v?) '${v.name} v${v.nr}',
      ].join('<br />');
      return '<div role="alert" id="modal-body" class="modal-body"><p>Die folgende Fragen und alle ihre Versionen werden gelöscht: '
          '<br /><br />$zeilen<br /><br /></p></div>'
          '<form method="post" action="$basis/question/bank/deletequestion/delete.php">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<input type="hidden" name="cmid" value="$_sammlung">'
          '<input type="hidden" name="deleteselected" value="$ids">'
          '<input type="hidden" name="deleteall" value="${q['deleteall'] ?? '0'}">'
          '<input type="hidden" name="confirm" value="${'a' * 32}">'
          '<input type="submit" name="x" value="Löschen"></form>';
    };

    formulare['/question/bank/deletequestion/delete.php'] = SeitenFormular(
      (q, felder) {
        final ids = (felder['deleteselected']?.first ?? '').split(',').where((s) => s.isNotEmpty);
        final alle = felder['deleteall']?.first == '1';
        for (final s in ids) {
          final id = int.parse(s);
          final e = _eintragVon(id);
          if (e == null) continue;
          if (alle) {
            e.versionen.clear();
          } else {
            e.versionen.removeWhere((v) => v.id == id);
          }
        }
      },
      ziel: (_) => '/question/edit.php?cmid=$_sammlung',
    );

    schreibdienste['core_question_move_questions'] = (args) {
      final kat = args['newcategoryid'] as int;
      for (final s in '${args['questionids']}'.split(',')) {
        final e = _eintragVon(int.parse(s));
        if (e != null) e.kategorie = kat;
      }
      return '/question/edit.php?cmid=${args['newcontextid']}&cat=$kat';
    };
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    if (pfad == '/repository/repository_ajax.php' && r.method == 'POST') {
      final bytes = await r.fold<List<int>>([], (a, b) => a..addAll(b));
      final s = utf8.decode(bytes, allowMalformed: true);
      final a = s.indexOf('<?xml');
      final b = s.lastIndexOf('</quiz>');
      if (a >= 0 && b > a) _hochgeladen = utf8.encode(s.substring(a, b + 7));
      final m = RegExp(r'filename="([^"]+)"').firstMatch(s)?.group(1) ?? 'f.xml';
      r.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'url': '$basis/draftfile.php/55/user/draft/9/$m'}));
      await r.response.close();
      return true;
    }
    if (RegExp(r'^/pluginfile\.php/\d+/question/export/').hasMatch(pfad) && r.method == 'GET') {
      final kat = int.parse(pfad.split('/')[5]);
      final b = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n<quiz>\n');
      for (final e in eintraege.where((e) => e.kategorie == kat && e.versionen.isNotEmpty)) {
        b.writeln('<!-- question: ${e.neueste.id}  -->');
        b.writeln(_ausgeliefert(e.neueste));
      }
      b.write('</quiz>');
      r.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType('application', 'xml', charset: 'utf-8')
        ..write(b.toString());
      await r.response.close();
      return true;
    }
    return false;
  }
}

late _FragenDoppel _doppel;
late SchreibPruefstand _stand;

String _arbeitsordner() => p.join(p.dirname(_stand.zugang.schreibvorgaengeOrdner), 'arbeit');

String _xmlDatei(List<(_Version, String)> fragen, {String name = 'neu.xml'}) {
  final b = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n<quiz>\n');
  for (final (v, antwort) in fragen) {
    b.writeln('<!-- question: ${v.id}  -->');
    b.writeln(v.xml.replaceAll(RegExp(r'<text>[^<]*</text></answer>'), '<text>$antwort</text></answer>'));
  }
  b.write('</quiz>');
  final ordner = Directory(_arbeitsordner())..createSync(recursive: true);
  File(p.join(ordner.path, name)).writeAsStringSync(b.toString());
  return name;
}

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      setUp(() async {
        _doppel = _FragenDoppel(basispfad: basispfad);
        _stand = await SchreibPruefstand.starten(_doppel);
      });

      tearDown(() => _stand.stoppen());

      group('fragen_verschieben', _fragenVerschieben);
      group('fragen_version_importieren', _fragenVersionImportieren);
      group('Rundlaufprobe Speicherschritt (E38)', _rundlaufprobeSpeichern);
    });
  }
}

void _fragenVerschieben() {
  Map<String, Object?> args(List<_Eintrag> fragen, {int ziel = _sammlung, String kategorie = 'ZZ Ziel'}) => {
        'kurs': MoodleDoppel.kurs,
        'sammlung': _sammlung,
        'fragen': [
          for (final e in fragen) {'id': e.neueste.id, 'name': e.neueste.name},
        ],
        'ziel_sammlung': ziel,
        'ziel_kategorie': kategorie,
      };

  test('Abgelehnte Freigabe: einheitliche Antwort, nichts geschrieben, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final a = await _stand.mitFreigabe('fragen_verschieben', args([e]), ja: false);
    expect(a.anfrage.titel, 'Frage verschieben?');
    expect(a.antwort, abgelehnt);
    expect(_doppel.schreibversuche, isEmpty);
    expect(e.kategorie, 1);
    expect(_stand.sperren, isEmpty);
  });

  test('Freigegeben, verschoben und verified', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final a = await _stand.mitFreigabe('fragen_verschieben', args([e]), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(e.kategorie, 2);
    expect(_doppel.schreibversuche, ['core_question_move_questions']);
    expect(_stand.sperren, isEmpty);
  });

  test('Stand während der Freigabe geändert: bricht ab, nichts geschrieben, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final a = await _stand.mitFreigabe(
      'fragen_verschieben',
      args([e]),
      ja: true,
      waehrenddessen: () => _doppel.legeAn('shortanswer', 'ZZ Fremd', 'zz-1', kategorie: 2),
    );
    expect(a.antwort, contains('Seit der Freigabe'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(e.kategorie, 1);
    expect(_stand.sperren, isEmpty);
  });

  test('Fehler vor dem Senden (Export scheitert): nichts geschrieben, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    _doppel.lesenScheitert.add('/question/bank/exportquestions/export.php');
    final antwort = await _stand.ohneFreigabe('fragen_verschieben', args([e]));
    expect(antwort, isNot(contains('verified: true')));
    expect(antwort, isNot(contains('Ausgang unklar')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Beim Senden von Moodle abgelehnt (nopermissions): nicht verified, keine falsche Abweichung, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    _doppel.ablehnenAb = 1;
    final a = await _stand.mitFreigabe('fragen_verschieben', args([e]), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(a.antwort, isNot(contains('Abweichend:')));
    expect(_doppel.schreibversuche, ['core_question_move_questions']);
    expect(_stand.sperren, isEmpty);
  });

  test('Keine Antwort beim Senden: Ausgang unklar, gesperrt, zweiter Aufruf blockiert', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('fragen_verschieben', args([e]), ja: true);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, isNot(contains('Nicht verschoben')));
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));

    _doppel.ohneAntwortAb = null;
    final zweiter = await _stand.ohneFreigabe('fragen_verschieben', args([e]));
    expect(zweiter, contains('Nicht erneut schreiben'));
    expect(_doppel.schreibversuche, hasLength(1));
  });

  test('Eine von mehreren Aktionen scheitert (Frage 1 ok, Frage 2 abgelehnt): Teilbericht, keine Sperre', () async {
    final e1 = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final e2 = _doppel.legeAn('shortanswer', 'ZZ Zwei', 'zz-2');
    final e3 = _doppel.legeAn('shortanswer', 'ZZ Drei', 'zz-3');
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('fragen_verschieben', args([e1, e2, e3]), ja: true);
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(e1.kategorie, 2);
    expect(e2.kategorie, 1);
    expect(e3.kategorie, 1);
    expect(_stand.sperren, isEmpty);
  });

  test('Eine von mehreren Aktionen ohne Antwort (Frage 1 ok, Frage 2 unklar): Teilbericht, gesperrt', () async {
    final e1 = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final e2 = _doppel.legeAn('shortanswer', 'ZZ Zwei', 'zz-2');
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('fragen_verschieben', args([e1, e2]), ja: true);
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar]);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Ausgang unklar'));
    expect(e1.kategorie, 2);
    expect(_stand.sperren, hasLength(1));
  });

  test('Stufe „keine": ohne Freigabe verschoben, in Antwort und Protokoll vermerkt', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final antwort = await _stand.ohneFreigabe('fragen_verschieben', args([e]));
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(_stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): Frage verschieben?')));
    expect(_stand.sperren, isEmpty);
  });
}

void _fragenVersionImportieren() {
  Map<String, Object?> args(String datei) => {
        'sammlung': _sammlung,
        'kategorie': 'ZZ Probe',
        'datei': datei,
      };

  test('Abgelehnte Freigabe: einheitliche Antwort, nichts geschrieben, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final d = _xmlDatei([(e.neueste, 'B')]);
    final a = await _stand.mitFreigabe('fragen_version_importieren', args(d), ja: false);
    expect(a.anfrage.titel, 'Neue Version einer Frage einspielen?');
    expect(a.antwort, abgelehnt);
    expect(_doppel.schreibversuche, isEmpty);
    expect(e.versionen, hasLength(1));
    expect(_stand.sperren, isEmpty);
  });

  test('Freigegeben, als neue Version eingespielt, Rundlaufprobe bestanden und verified', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final d = _xmlDatei([(e.neueste, 'B')]);
    final a = await _stand.mitFreigabe('fragen_version_importieren', args(d), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(e.versionen.map((v) => v.nr), [1, 2]);
    expect(e.neueste.xml, contains('<text>B</text></answer>'));
    expect(_stand.sperren, isEmpty);
  });

  test('Stand während der Freigabe geändert: bricht ab, nichts geschrieben, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final d = _xmlDatei([(e.neueste, 'B')]);
    final a = await _stand.mitFreigabe(
      'fragen_version_importieren',
      args(d),
      ja: true,
      waehrenddessen: () => _doppel.neueVersion(e, antwort: 'Von Hand'),
    );
    expect(a.antwort, contains('Seit der Freigabe'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(e.versionen, hasLength(2));
    expect(_stand.sperren, isEmpty);
  });

  test('Fehler vor dem Senden (Export scheitert): nichts geschrieben, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final d = _xmlDatei([(e.neueste, 'B')]);
    _doppel.lesenScheitert.add('/question/bank/exportquestions/export.php');
    final antwort = await _stand.ohneFreigabe('fragen_version_importieren', args(d));
    expect(antwort, isNot(contains('verified: true')));
    expect(antwort, isNot(contains('Ausgang unklar')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Beim Senden vom Plugin abgelehnt: nicht verified, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final d = _xmlDatei([(e.neueste, 'B')]);
    _doppel.ablehnenAb = 1;
    final a = await _stand.mitFreigabe('fragen_version_importieren', args(d), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(_doppel.schreibversuche, ['/question/bank/importasversion/import.php']);
    expect(_stand.sperren, isEmpty);
  });

  test('Keine Antwort beim Senden: Ausgang unklar, gesperrt, zweiter Aufruf blockiert vor Freigabe', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final d = _xmlDatei([(e.neueste, 'B')]);
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('fragen_version_importieren', args(d), ja: true);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));

    _doppel.ohneAntwortAb = null;
    final zweiter = await _stand.ohneFreigabe('fragen_version_importieren', args(d));
    expect(zweiter, contains('Nicht erneut schreiben'));
    expect(_doppel.schreibversuche, hasLength(1));
  });

  for (final fall in ['Verbindungsabbruch', 'HTTP 500']) {
    test('$fall nach dem Speichern: neue Version zurückgelesen, gesperrt, keine Rundlaufprobe', () async {
      final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
      final vorher = e.neueste.id;
      final d = _xmlDatei([(e.neueste, 'B')]);
      if (fall == 'HTTP 500') {
        const pfad = '/question/bank/importasversion/import.php';
        final f = _doppel.formulare[pfad]!;
        _doppel.formulare[pfad] = SeitenFormular((q, felder) {
          f.speichern(q, felder);
          throw const MoodleFehlerAntwort(500, 'Interner Fehler');
        });
      } else {
        _doppel
          ..ohneAntwortAb = 1
          ..ohneAntwortWendetAn = true;
      }
      final a = await _stand.mitFreigabe('fragen_version_importieren', args(d), ja: true);
      expect(a.antwort, contains('Ausgang unklar'));
      expect(a.antwort, contains('Moodle zeigt jetzt Version ${e.neueste.id} (vorher $vorher); ihr Inhalt entspricht der Datei.'));
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, isNot(contains('verified: true')));
      expect(_stand.sperren, hasLength(1));
      expect(_doppel.schreibversuche, hasLength(1));
    });
  }

  test('Verbindungsabbruch ohne Speichern: berichtet die unveränderte Version, gesperrt', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final d = _xmlDatei([(e.neueste, 'B')]);
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('fragen_version_importieren', args(d), ja: true);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, contains('Moodle zeigt weiterhin Version ${e.neueste.id}; eine neue Version ist nicht zu sehen.'));
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));
  });

  test('Eine von mehreren Fragen scheitert (Frage 1 ok, Frage 2 abgelehnt): Teilbericht, keine Sperre', () async {
    final e1 = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final e2 = _doppel.legeAn('shortanswer', 'ZZ Zwei', 'zz-2');
    final d = _xmlDatei([(e1.neueste, 'B'), (e2.neueste, 'C')]);
    // Frage 1: 1=import, 2=entwurf speichern, 3=probe löschen -> 4=import Frage 2.
    _doppel.ablehnenAb = 4;
    final a = await _stand.mitFreigabe('fragen_version_importieren', args(d), ja: true);
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(e1.versionen.map((v) => v.nr), [1, 2]);
    expect(e2.versionen.map((v) => v.nr), [1]);
    expect(_stand.sperren, isEmpty);
  });

  test('Stufe „keine": ohne Freigabe eingespielt, in Antwort und Protokoll vermerkt', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final d = _xmlDatei([(e.neueste, 'B')]);
    final antwort = await _stand.ohneFreigabe('fragen_version_importieren', args(d));
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(
      _stand.zeilen(Art.schreiben),
      contains(contains('Ohne Freigabe (Bestätigungen: keine): Neue Version einer Frage einspielen?')),
    );
    expect(_stand.sperren, isEmpty);
  });
}

void _rundlaufprobeSpeichern() {
  Map<String, Object?> args(String datei) => {
        'sammlung': _sammlung,
        'kategorie': 'ZZ Probe',
        'datei': datei,
      };

  test('Entwurfs-Speichern von Moodle abgelehnt: nicht verified, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final d = _xmlDatei([(e.neueste, 'B')]);
    // 1 = Plugin-Import, 2 = Entwurfs-Speichern der Rundlaufprobe.
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('fragen_version_importieren', args(d), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Speichern'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(_stand.sperren, isEmpty);
  });

  test('Keine Antwort beim Entwurfs-Speichern: Ausgang unklar, gesperrt', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final d = _xmlDatei([(e.neueste, 'B')]);
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('fragen_version_importieren', args(d), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Ausgang unklar'));
    expect(_stand.sperren, hasLength(1));
  });

  test('Fehlende Probeversions-Nummer beim Entwurfs-Speichern: Ausgang unklar, gesperrt', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final d = _xmlDatei([(e.neueste, 'B')]);
    _doppel.entwurfOhneNummer = true;
    final a = await _stand.mitFreigabe('fragen_version_importieren', args(d), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Ausgang unklar'));
    expect(_stand.sperren, hasLength(1));
  });

  test('HTML-Zeichenverweise in der Rundlaufprobe bleiben ohne falschen Befund (#142)', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final d = _xmlDatei([(e.neueste, '&#10003; richtig')]);
    // Moodle exportiert das Zeichen dekodiert statt als numerische Referenz.
    _doppel.beimExport = (xml) => xml.replaceAll('&#10003;', '✓');
    final a = await _stand.mitFreigabe('fragen_version_importieren', args(d), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_stand.sperren, isEmpty);
  });
}
