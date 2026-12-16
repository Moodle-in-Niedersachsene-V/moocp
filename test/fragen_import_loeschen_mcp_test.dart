// fragen_importieren und fragen_loeschen über MCP gegen das Moodle-Doppel:
// die Falltabelle der Schreibvorgang-Migration (#231, #341), auf der Wurzel
// und unter einem Basispfad, mit allen Regeln aus E9, E20 und E38.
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
  final Map<int, String> kategorien = {1: 'ZZ Probe'};
  final List<_Eintrag> eintraege = [];
  final Set<int> verborgen = {};
  final List<int> geloescht = [];
  int _naechsteId = 100;
  List<int>? _hochgeladen;
  String Function(String xml)? beimImport;
  String? exportFehlerCode;

  static const _kontext = 55;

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

  _Version? _version(int id) {
    for (final e in eintraege) {
      for (final v in e.versionen) {
        if (v.id == id) return v;
      }
    }
    return null;
  }

  _Eintrag? _eintragVon(int versionId) => eintraege.where((e) => e.versionen.any((v) => v.id == versionId)).firstOrNull;

  int _anzahlIn(int kat) =>
      eintraege.where((e) => e.kategorie == kat && e.versionen.isNotEmpty && !verborgen.contains(e.neueste.id)).length;

  String _optionen() => [
        for (final k in kategorien.keys) '<option value="$k,$_kontext">${kategorien[k]} (${_anzahlIn(k)})</option>',
      ].join();

  _FragenDoppel({super.basispfad}) {
    seiten['/question/bank/importquestions/import.php'] = (q) {
      final cmid = int.tryParse(q['cmid'] ?? '') ?? _sammlung;
      return '<script>var r = {"id":"3","name":"x","type":"upload"};</script>'
          '<form class="mform" method="post" action="$basis/question/bank/importquestions/import.php?cmid=$cmid">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<input type="hidden" name="_qf__qbank_importquestions_form_import_form" value="1">'
          '<input type="hidden" name="newfile" value="9">'
          '<select name="category">${_optionen()}</select>'
          '<input type="hidden" name="format" value="xml">'
          '<input type="hidden" name="catfromfile" value="0">'
          '<input type="hidden" name="contextfromfile" value="0">'
          '<input type="hidden" name="matchgrades" value="error">'
          '<input type="hidden" name="stoponerror" value="1">'
          '<input type="submit" name="submitbutton" value="Importieren"></form>';
    };

    formulare['/question/bank/importquestions/import.php'] = SeitenFormular(
      (q, felder) {
        final kat = int.parse((felder['category']?.first ?? '1,55').split(',').first);
        final xml = utf8.decode(_hochgeladen ?? const [], allowMalformed: true);
        final doc = XmlDocument.parse(xml);
        for (final el in doc.rootElement.findElements('question')) {
          if (el.getAttribute('type') == 'category') continue;
          final typ = el.getAttribute('type') ?? 'shortanswer';
          final idn = el.getElement('idnumber')?.innerText.trim() ?? '';
          final gespeichertesXml = beimImport?.call(el.toXmlString()) ?? el.toXmlString();
          final e = _Eintrag(kat, idn, typ);
          e.versionen.add(_Version(_naechsteId++, 1, gespeichertesXml));
          eintraege.add(e);
        }
      },
      zeigtSeite: true,
      abgelehnt: (_) =>
          '<form class="mform" method="post"><div class="alert-danger">Importformular abgelehnt</div></form>',
    );

    seiten['/question/bank/exportquestions/export.php'] = (q) {
      final cmid = int.tryParse(q['cmid'] ?? '') ?? _sammlung;
      return '<form class="mform" method="post" action="$basis/question/bank/exportquestions/export.php?cmid=$cmid">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<input type="hidden" name="_qf__qbank_exportquestions_export_form" value="1">'
          '<select name="category">${_optionen()}</select>'
          '<select name="format"><option value="xml" selected>xml</option></select>'
          '<input type="hidden" name="cattofile" value="1">'
          '<input type="hidden" name="contexttofile" value="1"></form>';
    };

    leseFormulare['/question/bank/exportquestions/export.php'] = (q, felder) {
      final kat = int.parse((felder['category']?.first ?? '1,55').split(',').first);
      return '/pluginfile.php/$_kontext/question/export/$kat/export.xml';
    };

    seiten['/question/bank/exporttoxml/exportone.php'] = (q) {
      final id = int.parse(q['id']!);
      final v = _version(id);
      if (exportFehlerCode != null && geloescht.contains(id)) {
        throw SeitenFehler(
          500,
          '<div class="errormessage">Export abgelehnt</div>'
          '<a href="https://docs.moodle.org/501/de/error/moodle/$exportFehlerCode">Mehr</a>',
        );
      }
      if (v == null || verborgen.contains(id)) {
        throw const SeitenFehler(
          500,
          '<div class="errormessage">Ungültiger Datensatz</div>'
          '<a href="https://docs.moodle.org/501/de/error/moodle/invalidrecord">Mehr</a>',
        );
      }
      return '<?xml version="1.0" encoding="UTF-8"?>\n<quiz>\n<!-- question: ${v.id}  -->\n${v.xml}\n</quiz>';
    };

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
      ziel: (_) => '/question/edit.php?cmid=$_sammlung&lastchanged=$_naechsteId',
    );

    seiten['/question/bank/previewquestion/preview.php'] = (_) => '<div class="que"><p>Vorschau</p></div>';

    seiten['/question/bank/deletequestion/delete.php'] = (q) {
      final ids = q.keys.where((k) => RegExp(r'^q\d+$').hasMatch(k)).map((k) => k.substring(1)).join(',');
      final zeilen = [
        for (final s in ids.split(','))
          if (_version(int.parse(s)) case final v?) '${v.name} v${v.nr}',
      ].join('<br />');
      return '<div role="alert" id="modal-body" class="modal-body"><p>Die folgenden Fragen und alle ihre Versionen werden gelöscht: '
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
            geloescht.addAll([for (final v in e.versionen) v.id]);
            e.versionen.clear();
          } else {
            geloescht.add(id);
            e.versionen.removeWhere((v) => v.id == id);
          }
        }
      },
      ziel: (_) => '/question/edit.php?cmid=$_sammlung',
    );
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
        ..write(jsonEncode({'url': '$basis/draftfile.php/$_kontext/user/draft/9/$m'}));
      await r.response.close();
      return true;
    }
    if (RegExp(r'^/pluginfile\.php/\d+/question/export/').hasMatch(pfad) && r.method == 'GET') {
      final kat = int.parse(pfad.split('/')[5]);
      final b = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n<quiz>\n');
      for (final e in eintraege.where((e) => e.kategorie == kat && e.versionen.isNotEmpty && !verborgen.contains(e.neueste.id))) {
        b.writeln('<!-- question: ${e.neueste.id}  -->');
        b.writeln(e.neueste.xml);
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

List<File> _sicherungen() {
  final d = Directory(_stand.sicherungsOrdner);
  return d.existsSync() ? d.listSync(recursive: true).whereType<File>().toList() : const [];
}

String _importDatei(List<(String name, String idnummer)> fragen, {String dateiname = 'neu.xml'}) {
  final b = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n<quiz>\n');
  for (final (name, idnummer) in fragen) {
    b.writeln(_FragenDoppel.frageXml('shortanswer', name, idnummer, 'A'));
  }
  b.write('</quiz>');
  final ordner = Directory(_arbeitsordner())..createSync(recursive: true);
  File(p.join(ordner.path, dateiname)).writeAsStringSync(b.toString());
  return dateiname;
}

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      setUp(() async {
        _doppel = _FragenDoppel(basispfad: basispfad);
        _stand = await SchreibPruefstand.starten(_doppel);
      });

      tearDown(() => _stand.stoppen());

      group('fragen_importieren', _fragenImportieren);
      group('fragen_loeschen', _fragenLoeschen);
    });
  }
}

void _fragenImportieren() {
  Map<String, Object?> args(String datei) => {
        'sammlung': _sammlung,
        'kategorie': 'ZZ Probe',
        'datei': datei,
      };

  test('Abgelehnte Freigabe (Stufe „alle"): einheitliche Antwort, nichts geschrieben, keine Sperre', () async {
    _stand.freigaben.stufe = Bestaetigungen.alle;
    final d = _importDatei([('ZZ Neu', 'zz-neu')]);
    final a = await _stand.mitFreigabe('fragen_importieren', args(d), ja: false);
    expect(a.anfrage.titel, '1 Frage(n) anlegen?');
    expect(a.antwort, abgelehnt);
    expect(_doppel.schreibversuche, isEmpty);
    expect(_doppel.eintraege, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Freigegeben (Stufe „alle"), importiert, Rundlaufprobe bestanden und verified', () async {
    _stand.freigaben.stufe = Bestaetigungen.alle;
    final d = _importDatei([('ZZ Neu', 'zz-neu')]);
    final a = await _stand.mitFreigabe('fragen_importieren', args(d), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.eintraege, hasLength(1));
    expect(_doppel.eintraege.single.versionen, hasLength(1));
    expect(_stand.sperren, isEmpty);
  });

  test('Stand während der Freigabe geändert: bricht ab, nichts geschrieben, keine Sperre', () async {
    _stand.freigaben.stufe = Bestaetigungen.alle;
    final d = _importDatei([('ZZ Neu', 'zz-neu')]);
    final a = await _stand.mitFreigabe(
      'fragen_importieren',
      args(d),
      ja: true,
      waehrenddessen: () => _doppel.legeAn('shortanswer', 'ZZ Dazwischen', 'zz-dazw'),
    );
    expect(a.antwort, contains('Seit der Freigabe'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_doppel.eintraege, hasLength(1));
    expect(_doppel.eintraege.single.neueste.name, 'ZZ Dazwischen');
    expect(_stand.sperren, isEmpty);
  });

  test('Fehler vor dem Senden (Export scheitert): nichts geschrieben, keine Sperre', () async {
    _stand.freigaben.stufe = Bestaetigungen.alle;
    _doppel.legeAn('shortanswer', 'ZZ Alt', 'zz-alt');
    final d = _importDatei([('ZZ Neu', 'zz-neu')]);
    _doppel.lesenScheitert.add('/question/bank/exportquestions/export.php');
    final antwort = await _stand.ohneFreigabe('fragen_importieren', args(d));
    expect(antwort, isNot(contains('verified: true')));
    expect(antwort, isNot(contains('Ausgang unklar')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Beim Senden von Moodle abgelehnt: nicht verified, keine falsche Abweichung, keine Sperre', () async {
    _stand.freigaben.stufe = Bestaetigungen.alle;
    final d = _importDatei([('ZZ Neu', 'zz-neu')]);
    _doppel.ablehnenAb = 1;
    final a = await _stand.mitFreigabe('fragen_importieren', args(d), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(a.antwort, isNot(contains('Abweichend:')));
    expect(_doppel.schreibversuche, ['/question/bank/importquestions/import.php?cmid=$_sammlung']);
    expect(_stand.sperren, isEmpty);
  });

  test('Sitzung beim ersten Senden abgelaufen: ein Neuversuch gelingt, verified, keine Sperre', () async {
    final d = _importDatei([('ZZ Neu', 'zz-neu')]);
    _doppel.sitzungAbgelaufenBei.add(1);
    final antwort = await _stand.ohneFreigabe('fragen_importieren', args(d));
    expect(antwort, contains('verified: true'));
    expect(_doppel.schreibversuche.where((x) => x.contains('/importquestions/')), hasLength(2));
    expect(_doppel.eintraege, hasLength(1), reason: 'nichts doppelt angelegt');
    expect(_stand.sperren, isEmpty);
  });

  test('Sitzung auch beim zweiten Senden abgelaufen: weitergereicht, nichts importiert, keine Sperre', () async {
    final d = _importDatei([('ZZ Neu', 'zz-neu')]);
    _doppel.sitzungAbgelaufenBei.addAll([1, 2]);
    final antwort = await _stand.ohneFreigabe('fragen_importieren', args(d));
    expect(antwort, isNot(contains('verified: true')));
    expect(antwort, isNot(contains('Ausgang unklar')));
    expect(_doppel.schreibversuche, hasLength(2));
    expect(_doppel.eintraege, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Keine Antwort beim Senden: Ausgang unklar, gesperrt, zweiter Aufruf blockiert vor Freigabe', () async {
    _stand.freigaben.stufe = Bestaetigungen.alle;
    final d = _importDatei([('ZZ Neu', 'zz-neu')]);
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('fragen_importieren', args(d), ja: true);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, isNot(contains('Nicht importiert')));
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));

    _doppel.ohneAntwortAb = null;
    final zweiter = await _stand.ohneFreigabe('fragen_importieren', args(d));
    expect(zweiter, contains('Nicht erneut schreiben'));
    expect(_doppel.schreibversuche, hasLength(1));
  });

  for (final fall in ['Verbindungsabbruch', 'HTTP 500']) {
    test('$fall nach dem Speichern: zurückgelesen und berichtet, gesperrt, keine Rundlaufprobe', () async {
      final d = _importDatei([('ZZ Neu', 'zz-neu')]);
      _doppel.antwortVerlorenNachSpeichern('/question/bank/importquestions/import.php', status: fall == 'HTTP 500' ? 500 : null);
      final antwort = await _stand.ohneFreigabe('fragen_importieren', args(d));
      expect(antwort, contains('Ausgang unklar'));
      expect(antwort, contains('Moodle zeigt jetzt 1 von 1 Fragen neu'));
      expect(antwort, contains('ZZ Neu'));
      expect(antwort, contains('verified: false'));
      expect(antwort, isNot(contains('verified: true')));
      expect(_stand.sperren, hasLength(1));
      expect(_doppel.schreibversuche, hasLength(1));
    });
  }

  test('Verbindung bleibt nach dem Abbruch weg: Zurücklesen scheitert, gesperrt, nichts behauptet', () async {
    final d = _importDatei([('ZZ Neu', 'zz-neu')]);
    _doppel
      ..ohneAntwortAb = 1
      ..ruecklesenAbreissenAb = 1;
    final antwort = await _stand.ohneFreigabe('fragen_importieren', args(d));
    expect(antwort, contains('ließ sich nicht zurücklesen. verified: false'));
    expect(antwort, isNot(contains('Moodle zeigt jetzt')));
    expect(_stand.sperren, hasLength(1));
    expect(_doppel.schreibversuche, hasLength(1));
  });

  test('Verbindungsabbruch ohne Speichern: berichtet, dass nichts Neues zu sehen ist, gesperrt', () async {
    final d = _importDatei([('ZZ Neu', 'zz-neu')]);
    _doppel.ohneAntwortAb = 1;
    final antwort = await _stand.ohneFreigabe('fragen_importieren', args(d));
    expect(antwort, contains('Ausgang unklar'));
    expect(antwort, contains('Moodle zeigt jetzt 0 von 1 Fragen neu'));
    expect(antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));
  });

  test('Stufe „keine": ohne Freigabe importiert, in Antwort und Protokoll vermerkt', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final d = _importDatei([('ZZ Neu', 'zz-neu')]);
    final antwort = await _stand.ohneFreigabe('fragen_importieren', args(d));
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(_stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): 1 Frage(n) anlegen?')));
    expect(_stand.sperren, isEmpty);
  });

  test('Rundlaufprobe nicht bestanden (E38): Frage bleibt geschützt, verified false, keine Sperre', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    _doppel.beimImport = (x) => x.replaceAll(RegExp(r'<answer.*?</answer>', dotAll: true), '');
    final d = _importDatei([('ZZ Neu', 'zz-neu')]);
    final antwort = await _stand.ohneFreigabe('fragen_importieren', args(d));
    expect(antwort, contains('verified: false'));
    expect(antwort, contains('NICHT bestanden'));
    expect(antwort, contains('kann in Tests aktiv sein'));
    expect(_doppel.geloescht, isEmpty);
    expect(_doppel.eintraege, hasLength(1));
    expect(_stand.sperren, isEmpty);
  });
}

void _fragenLoeschen() {
  Map<String, Object?> args(List<_Eintrag> fragen) => {
        'sammlung': _sammlung,
        'fragen': [
          for (final e in fragen) {'id': e.neueste.id, 'name': e.neueste.name},
        ],
      };

  test('Abgelehnte Freigabe: einheitliche Antwort, nichts gelöscht, Sicherung verworfen, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final a = await _stand.mitFreigabe('fragen_loeschen', args([e]), ja: false);
    expect(a.anfrage.titel, 'Frage endgültig löschen?');
    expect(a.anfrage.ab, Bestaetigungen.keine);
    expect(a.anfrage.abhaken, hasLength(1));
    expect(a.antwort, abgelehnt);
    expect(_doppel.schreibversuche, isEmpty);
    expect(_doppel.geloescht, isEmpty);
    expect(_sicherungen(), isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Freigegeben, gelöscht und verified, XML-Sicherung bleibt erhalten', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final id = e.neueste.id;
    final a = await _stand.mitFreigabe('fragen_loeschen', args([e]), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(a.antwort, contains(_stand.sicherungsOrdner));
    expect(_doppel.geloescht, [id]);
    expect(_sicherungen(), hasLength(1));
    expect(_stand.sperren, isEmpty);
  });

  test('Stand während der Freigabe geändert: bricht ab, nichts gelöscht, Sicherung verworfen, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final a = await _stand.mitFreigabe(
      'fragen_loeschen',
      args([e]),
      ja: true,
      waehrenddessen: () => e.neueste.xml = e.neueste.xml.replaceAll('ZZ Eins', 'ZZ Anders'),
    );
    expect(a.antwort, contains('Seit der Freigabe'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_doppel.geloescht, isEmpty);
    expect(_sicherungen(), isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Fehler vor dem Senden (Export scheitert): keine Freigabe, nichts gelöscht, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    _doppel.lesenScheitert.add('/question/bank/exporttoxml/exportone.php');
    final antwort = await _stand.ohneFreigabe('fragen_loeschen', args([e]));
    expect(antwort, isNot(contains('verified: true')));
    expect(antwort, isNot(contains('Ausgang unklar')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_sicherungen(), isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Beim Senden von Moodle abgelehnt (403): nicht verified, keine falsche Abweichung, keine Sperre', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    _doppel.ablehnenAb = 1;
    _doppel.ablehnenSeitenStatus = HttpStatus.forbidden;
    final a = await _stand.mitFreigabe('fragen_loeschen', args([e]), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(a.antwort, isNot(contains('Abweichend:')));
    expect(_doppel.schreibversuche, ['/question/bank/deletequestion/delete.php']);
    expect(_doppel.geloescht, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Keine Antwort beim Senden: Ausgang unklar, gesperrt, zweiter Aufruf blockiert vor Freigabe', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('fragen_loeschen', args([e]), ja: true);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, isNot(contains('Nicht gelöscht')));
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));

    _doppel.ohneAntwortAb = null;
    final zweiter = await _stand.ohneFreigabe('fragen_loeschen', args([e]));
    expect(zweiter, contains('Nicht erneut schreiben'));
    expect(_doppel.schreibversuche, hasLength(1));
  });

  for (final fall in ['Verbindungsabbruch', 'HTTP 500']) {
    test('$fall nach dem Löschen: zurückgelesen und berichtet, gesperrt', () async {
      final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
      _doppel.antwortVerlorenNachSpeichern('/question/bank/deletequestion/delete.php', status: fall == 'HTTP 500' ? 500 : null);
      final a = await _stand.mitFreigabe('fragen_loeschen', args([e]), ja: true);
      expect(a.antwort, contains('Ausgang unklar'));
      expect(a.antwort, contains('Moodle zeigt jetzt: gelöscht: „ZZ Eins"'));
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, isNot(contains('verified: true')));
      expect(_stand.sperren, hasLength(1));
    });
  }

  test('Verbindungsabbruch ohne Löschen: berichtet, dass die Frage noch da ist, gesperrt', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('fragen_loeschen', args([e]), ja: true);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, contains('Moodle zeigt jetzt: NOCH DA: „ZZ Eins"'));
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));
  });

  test('Eine von mehreren Fragen scheitert (Frage 1 ok, Frage 2 abgelehnt): Teilbericht, keine Sperre', () async {
    final e1 = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final e2 = _doppel.legeAn('shortanswer', 'ZZ Zwei', 'zz-2');
    final e3 = _doppel.legeAn('shortanswer', 'ZZ Drei', 'zz-3');
    final id1 = e1.neueste.id;
    _doppel.ablehnenAb = 2;
    _doppel.ablehnenSeitenStatus = HttpStatus.forbidden;
    final a = await _stand.mitFreigabe('fragen_loeschen', args([e1, e2, e3]), ja: true);
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(_doppel.geloescht, [id1]);
    expect(e2.versionen, hasLength(1));
    expect(e3.versionen, hasLength(1));
    expect(_stand.sperren, isEmpty);
  });

  test('Eine von mehreren Fragen ohne Antwort (Frage 1 ok, Frage 2 unklar): Teilbericht, gesperrt', () async {
    final e1 = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final e2 = _doppel.legeAn('shortanswer', 'ZZ Zwei', 'zz-2');
    final e3 = _doppel.legeAn('shortanswer', 'ZZ Drei', 'zz-3');
    final id1 = e1.neueste.id;
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('fragen_loeschen', args([e1, e2, e3]), ja: true);
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar, AktionsStatus.nichtVersucht]);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Ausgang unklar'));
    expect(_doppel.geloescht, [id1]);
    expect(_stand.sperren, hasLength(1));
  });

  test('Stufe „keine": fragt trotzdem in der App mit Haken je Frage (E20), keine Sperre', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final e1 = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    final e2 = _doppel.legeAn('shortanswer', 'ZZ Zwei', 'zz-2');
    final a = await _stand.mitFreigabe('fragen_loeschen', args([e1, e2]), ja: true);
    expect(a.anfrage.ab, Bestaetigungen.keine);
    expect(a.anfrage.abhaken, hasLength(2));
    expect(a.antwort, contains('verified: true'));
    expect(a.antwort, isNot(contains('Ohne Freigabe ausgeführt')));
    expect(_doppel.geloescht, hasLength(2));
    expect(_sicherungen(), hasLength(1));
    expect(_stand.sperren, isEmpty);
  });

  test('Unlesbare Rückleseprobe nach Löschen (unbekannter Export-Fehlercode): Ausgang unklar, gesperrt', () async {
    final e = _doppel.legeAn('shortanswer', 'ZZ Eins', 'zz-1');
    _doppel.exportFehlerCode = 'nopermissions';
    final a = await _stand.mitFreigabe('fragen_loeschen', args([e]), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, isNot(contains('Nicht gelöscht')));
    expect(_stand.sperren, hasLength(1));
  });
}
