// aendern_mehrere und links_setzen über MCP gegen das Moodle-Doppel:
// die Falltabelle der Schreibvorgang-Migration (#231, #337), auf der Wurzel
// und unter einem Basispfad.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/codewarnung.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _ab1Cmid = 101;
const _info1Cmid = 102;
const _hilfe1Cmid = 103;

const _ab1Name = 'Arbeitsblatt 1: Auftrag';
const _info1Name = 'Infoblatt 1: Grundlagen';
const _hilfe1Name = 'Hilfe zu Arbeitsblatt 1: Tipps';

const _ab1Alt = '<p>Lies Infoblatt 1 und Hilfe zu Arbeitsblatt 1.</p>';
const _info1Alt = '<p>Siehe Arbeitsblatt 1.</p>';
const _hilfe1Alt = '<p>Zurück zu Infoblatt 1.</p>';

class _MehrereDoppel extends MoodleDoppel {
  final Map<int, ({String name, String html})> seitenStand = {
    _ab1Cmid: (name: _ab1Name, html: _ab1Alt),
    _info1Cmid: (name: _info1Name, html: _info1Alt),
    _hilfe1Cmid: (name: _hilfe1Name, html: _hilfe1Alt),
  };

  _MehrereDoppel({super.basispfad}) {
    seiten['/course/modedit.php'] = (q) => _seiteFormular(int.parse(q['update']!));
    formulare['/course/modedit.php'] = SeitenFormular(
      (_, f) {
        final cmid = int.parse(f['update']!.single);
        seitenStand[cmid] = (
          name: f['name']!.single,
          html: f['page[text]']!.single,
        );
      },
      ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}',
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
            {
              'id': 1,
              'number': 1,
              'title': 'ZZ Abschnitt',
              'visible': 1,
              'cmlist': [_ab1Cmid, _info1Cmid, _hilfe1Cmid],
            }
          ],
          'cm': [
            for (final e in seitenStand.entries)
              {'id': e.key, 'module': 'page', 'name': e.value.name, 'visible': 0, 'sectionid': 1},
          ],
        });
  }

  void setzeHtml(int cmid, String html) {
    final alt = seitenStand[cmid]!;
    seitenStand[cmid] = (name: alt.name, html: html);
  }

  String _seiteFormular(int cmid) {
    final s = seitenStand[cmid]!;
    return '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="page">'
        '<input type="hidden" name="_qf__mod_page_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="update" value="$cmid">'
        '<div class="fitem row"><label class="col-form-label">Name</label>'
        '<div class="felement" data-fieldtype="text">'
        '<input type="text" name="name" value="${const HtmlEscape(HtmlEscapeMode.attribute).convert(s.name)}">'
        '</div></div>'
        '<div class="fitem row"><label class="col-form-label">Seiteninhalt</label>'
        '<div class="felement" data-fieldtype="editor">'
        '<textarea name="page[text]">${const HtmlEscape().convert(s.html)}</textarea>'
        '<input type="hidden" name="page[itemid]" value="777">'
        '</div></div>'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>';
  }
}

late _MehrereDoppel _doppel;
late SchreibPruefstand _stand;

Future<List<String>> _seitenVorbereiten(Map<int, String> neueTexte) async {
  final ordner = <String>[];
  for (final e in neueTexte.entries) {
    final gelesen = await _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': e.key});
    final pfad = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(gelesen)![1]!;
    File('$pfad/page.html').writeAsStringSync(e.value);
    ordner.add(pfad);
  }
  return ordner;
}

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      setUp(() async {
        _doppel = _MehrereDoppel(basispfad: basispfad);
        _stand = await SchreibPruefstand.starten(_doppel);
      });
      tearDown(() => _stand.stoppen());

      group('aendern_mehrere', _aendernMehrere);
      group('links_setzen', _linksSetzen);
    });
  }
}

void _aendernMehrere() {
  const neu1 = '<p>ZZ neu 1</p>';
  const neu2 = '<p>ZZ neu 2</p>';
  const neu3 = '<p>ZZ neu 3</p>';

  test('Abgelehnte Freigabe: nichts geschrieben, nichts gesperrt, einheitliche Antwort', () async {
    final ordner = await _seitenVorbereiten({_ab1Cmid: neu1, _info1Cmid: neu2});
    final a = await _stand.mitFreigabe('aendern_mehrere', {'ordner': ordner}, ja: false);
    expect(a.anfrage.titel, '2 Änderungen speichern?');
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.antwort, abgelehnt);
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
    expect(_doppel.seitenStand[_ab1Cmid]!.html, _ab1Alt);
    expect(_doppel.seitenStand[_info1Cmid]!.html, _info1Alt);
  });

  group('Codeausnahme', () {
    const grund = 'Das Element braucht Vollbild für den Schaltungseditor.';
    const code1 = '<p>ZZ eins</p><script>eins()</script>';
    const code2 = '<p>ZZ zwei</p><script>zwei()</script>';

    /// Beantwortet jede Frage: Codewarnungen mit [codeJa] (und gezählt), alles andere mit Ja.
    List<Codewarnung> antworten({required bool codeJa}) {
      final gesehen = <Codewarnung>[];
      _stand.freigaben.addListener(() {
        final a = _stand.freigaben.aktuell;
        if (a == null || !a.offen) return;
        if (a.codewarnung != null) gesehen.add(a.codewarnung!);
        final ja = a.codewarnung == null || codeJa;
        scheduleMicrotask(() => _stand.freigaben.entscheiden(ja));
      });
      return gesehen;
    }

    test('ohne Anforderung bricht der Stapel beim ersten Ordner mit Code ab, ohne Dialog', () async {
      final ordner = await _seitenVorbereiten({_ab1Cmid: code1, _info1Cmid: code2});
      final antwort = await _stand.ohneFreigabe('aendern_mehrere', {'ordner': ordner});
      expect(antwort, contains('Code ohne Abschottung'));
      expect(antwort, contains('Nichts gespeichert'));
      expect(_doppel.schreibversuche, isEmpty);
    });

    test('mit Anforderung: eine Codewarnung für alle Ordner, danach die Sammelfreigabe', () async {
      final ordner = await _seitenVorbereiten({_ab1Cmid: code1, _info1Cmid: code2});
      final gesehen = antworten(codeJa: true);
      final antwort = await _stand.client.tool('aendern_mehrere', {'ordner': ordner, 'code_ausnahme': grund});
      expect(gesehen, hasLength(1));
      expect(gesehen.single.anzahl, 2);
      expect(gesehen.single.befunde.map((b) => b.zeile), everyElement(contains('/')));
      expect(antwort, contains('verified: true'));
      expect(_doppel.schreibversuche, hasLength(2));
    });

    test('ein Nein in der Codewarnung: nichts geschrieben, keine Sammelfreigabe', () async {
      final ordner = await _seitenVorbereiten({_ab1Cmid: code1, _info1Cmid: code2});
      final gesehen = antworten(codeJa: false);
      final antwort = await _stand.client.tool('aendern_mehrere', {'ordner': ordner, 'code_ausnahme': grund});
      expect(gesehen, hasLength(1));
      expect(antwort, contains('Abgelehnt'));
      expect(_doppel.schreibversuche, isEmpty);
      expect(_stand.freigaben.aktuell, isNull);
    });
  });

  test('Freigegeben: alle Seiten geschrieben, zurückgelesen, verified', () async {
    final ordner = await _seitenVorbereiten({_ab1Cmid: neu1, _info1Cmid: neu2});
    final a = await _stand.mitFreigabe('aendern_mehrere', {'ordner': ordner}, ja: true);
    expect(a.antwort, contains('Gespeichert: 2 Seiten'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.schreibversuche, ['/course/modedit.php', '/course/modedit.php']);
    expect(_doppel.gelesenNach(2), contains('/course/modedit.php'));
    expect(_doppel.seitenStand[_ab1Cmid]!.html, neu1);
    expect(_doppel.seitenStand[_info1Cmid]!.html, neu2);
    expect(_stand.sperren, isEmpty);
  });

  test('Stand einer späteren Seite während der Freigabe geändert: Abbruch vor dem ersten POST', () async {
    final ordner = await _seitenVorbereiten({_ab1Cmid: neu1, _info1Cmid: neu2});
    final a = await _stand.mitFreigabe(
      'aendern_mehrere',
      {'ordner': ordner},
      ja: true,
      waehrenddessen: () => _doppel.setzeHtml(_info1Cmid, '<p>ZZ von Hand</p>'),
    );
    expect(a.antwort, contains('seit dem Lesen geändert'));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
    expect(_doppel.seitenStand[_ab1Cmid]!.html, _ab1Alt);
  });

  test('Fehler von Moodle vor dem Senden: keine Freigabe, nichts geschrieben, nichts gesperrt', () async {
    final ordner = await _seitenVorbereiten({_ab1Cmid: neu1, _info1Cmid: neu2});
    _doppel.lesenScheitert.add('/course/modedit.php');
    final antwort = await _stand.ohneFreigabe('aendern_mehrere', {'ordner': ordner});
    expect(antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  for (final status in [HttpStatus.ok, HttpStatus.forbidden]) {
    test('Erste Seite beim Senden abgelehnt (HTTP $status): zurückgelesen, keine Sperre, Ordner bleibt', () async {
      final ordner = await _seitenVorbereiten({_ab1Cmid: neu1, _info1Cmid: neu2});
      _doppel.ablehnenAb = 1;
      _doppel.ablehnenSeitenStatus = status;
      final a = await _stand.mitFreigabe('aendern_mehrere', {'ordner': ordner}, ja: true);
      expect(_doppel.schreibversuche, ['/course/modedit.php']);
      expect(_doppel.gelesenNach(1), contains('/course/modedit.php'));
      expect(a.antwort, contains('ABGEBROCHEN nach 0 von 2 Seiten'));
      expect(a.antwort, isNot(contains('verified: true')));
      expect(a.antwort, isNot(contains('Ausgang unklar')));
      erwarteStatusJeAktion(a.antwort, [AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
      expect(_stand.sperren, isEmpty);
      expect(File('${ordner[0]}/page.html').readAsStringSync(), neu1);
      expect(File('${ordner[1]}/page.html').readAsStringSync(), neu2);
    });
  }

  test('Keine Antwort beim Senden der ersten Seite: ein Versuch, Ausgang unklar, gesperrt', () async {
    final ordner = await _seitenVorbereiten({_ab1Cmid: neu1, _info1Cmid: neu2});
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('aendern_mehrere', {'ordner': ordner}, ja: true);
    expect(_doppel.schreibversuche, ['/course/modedit.php']);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, isNot(contains('verified: true')));
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.unklar, AktionsStatus.nichtVersucht]);
    expect(_stand.sperren, hasLength(1));
    final zweite = await _stand.ohneFreigabe('aendern_mehrere', {'ordner': ordner});
    expect(zweite, contains('aendern_status'));
    expect(_doppel.schreibversuche, hasLength(1));
  });

  test('Teilausfall: Seite 2 von 3 abgelehnt -> Seite 1 gespeichert, Rückleseprobe, Seite 3 nicht versucht, keine Sperre', () async {
    final ordner = await _seitenVorbereiten({_ab1Cmid: neu1, _info1Cmid: neu2, _hilfe1Cmid: neu3});
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('aendern_mehrere', {'ordner': ordner}, ja: true);
    expect(_doppel.schreibversuche, ['/course/modedit.php', '/course/modedit.php']);
    expect(_doppel.gelesenNach(2), contains('/course/modedit.php'));
    expect(_doppel.seitenStand[_ab1Cmid]!.html, neu1);
    expect(_doppel.seitenStand[_info1Cmid]!.html, _info1Alt);
    expect(_doppel.seitenStand[_hilfe1Cmid]!.html, _hilfe1Alt);
    expect(a.antwort, contains('ABGEBROCHEN nach 1 von 3 Seiten'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    erwarteStatusJeAktion(
      a.antwort,
      [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht],
    );
    expect(_stand.sperren, isEmpty);
  });

  test('Teilausfall: Seite 2 von 3 ohne Antwort -> Seite 1 gespeichert, nur Seite 2 gesperrt, Seite 3 nicht versucht', () async {
    final ordner = await _seitenVorbereiten({_ab1Cmid: neu1, _info1Cmid: neu2, _hilfe1Cmid: neu3});
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('aendern_mehrere', {'ordner': ordner}, ja: true);
    expect(_doppel.schreibversuche, ['/course/modedit.php', '/course/modedit.php']);
    expect(_doppel.seitenStand[_ab1Cmid]!.html, neu1);
    expect(_doppel.seitenStand[_hilfe1Cmid]!.html, _hilfe1Alt);
    expect(a.antwort, contains('ABGEBROCHEN nach 1 von 3 Seiten'));
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, contains('aendern_status'));
    erwarteStatusJeAktion(
      a.antwort,
      [AktionsStatus.ausgefuehrt, AktionsStatus.unklar, AktionsStatus.nichtVersucht],
    );
    expect(_stand.sperren, hasLength(1));
    expect(_stand.sperren.single.ziel, contains('update=$_info1Cmid'));
  });

  test('Keine Antwort beim Zurücklesen von Seite 1: Ausgang unklar, gesperrt, Seite 2 nicht versucht', () async {
    final ordner = await _seitenVorbereiten({_ab1Cmid: neu1, _info1Cmid: neu2});
    _doppel.ruecklesenAbreissenAb = 1;
    final a = await _stand.mitFreigabe('aendern_mehrere', {'ordner': ordner}, ja: true);
    expect(_doppel.schreibversuche, ['/course/modedit.php']);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_stand.sperren, hasLength(1));
  });

  test('Stufe „keine": ohne Freigabe geschrieben, in Antwort und Protokoll vermerkt', () async {
    final ordner = await _seitenVorbereiten({_ab1Cmid: neu1, _info1Cmid: neu2});
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await _stand.ohneFreigabe('aendern_mehrere', {'ordner': ordner});
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(_doppel.seitenStand[_ab1Cmid]!.html, neu1);
    expect(_doppel.seitenStand[_info1Cmid]!.html, neu2);
    expect(
      _stand.zeilen(Art.schreiben),
      contains(contains('Ohne Freigabe (Bestätigungen: keine): 2 Änderungen speichern?')),
    );
  });

  test('Schutzdienst beim Senden von Seite 2: Übergabe an die Lehrkraft, keine Sperre', () async {
    final ordner = await _seitenVorbereiten({_ab1Cmid: neu1, _info1Cmid: neu2});
    _doppel.schutzBei.add(2);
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
      final antwort = await _stand.client.tool('aendern_mehrere', {'ordner': ordner});
      expect(dialoge, ['2 Änderungen speichern?', 'Bitte selbst in Moodle speichern (Seite 2 von 2)']);
      expect(antwort, contains('ABGEBROCHEN nach 1 von 2 Seiten'));
      expect(antwort, contains('gelassen'));
      expect(_doppel.seitenStand[_ab1Cmid]!.html, neu1);
      expect(_doppel.seitenStand[_info1Cmid]!.html, _info1Alt);
      expect(_stand.sperren, isEmpty);
    } finally {
      _stand.freigaben.removeListener(horchen);
    }
  });
}

void _linksSetzen() {
  const args = {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 1};

  test('Abgelehnte Freigabe: nichts geschrieben, nichts gesperrt, einheitliche Antwort', () async {
    final a = await _stand.mitFreigabe('links_setzen', args, ja: false);
    expect(a.anfrage.titel, 'Links setzen: 3 Seiten speichern?');
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.antwort, abgelehnt);
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
    expect(_doppel.seitenStand[_ab1Cmid]!.html, _ab1Alt);
  });

  test('Freigegeben: Links mit Basispfad gesetzt, zurückgelesen, verified', () async {
    final a = await _stand.mitFreigabe('links_setzen', args, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.schreibversuche, hasLength(3));
    expect(
      _doppel.seitenStand[_ab1Cmid]!.html,
      '<p>Lies <a href="${_doppel.basis}/mod/page/view.php?id=$_info1Cmid">Infoblatt 1</a> '
      'und <a href="${_doppel.basis}/mod/page/view.php?id=$_hilfe1Cmid">Hilfe zu Arbeitsblatt 1</a>.</p>',
    );
    expect(
      _doppel.seitenStand[_info1Cmid]!.html,
      '<p>Siehe <a href="${_doppel.basis}/mod/page/view.php?id=$_ab1Cmid">Arbeitsblatt 1</a>.</p>',
    );
    expect(
      _doppel.seitenStand[_hilfe1Cmid]!.html,
      '<p>Zurück zu <a href="${_doppel.basis}/mod/page/view.php?id=$_info1Cmid">Infoblatt 1</a>.</p>',
    );
    expect(_stand.sperren, isEmpty);
  });

  test('Stand während der Freigabe geändert: Abbruch vor dem ersten POST', () async {
    final a = await _stand.mitFreigabe(
      'links_setzen',
      args,
      ja: true,
      waehrenddessen: () => _doppel.setzeHtml(_info1Cmid, '<p>ZZ von Hand geändert</p>'),
    );
    expect(a.antwort, contains('seit dem Lesen geändert'));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
    expect(_doppel.seitenStand[_ab1Cmid]!.html, _ab1Alt);
  });

  test('Fehler von Moodle vor dem Senden: keine Freigabe, nichts geschrieben, nichts gesperrt', () async {
    _doppel.lesenScheitert.add('/course/modedit.php');
    final antwort = await _stand.ohneFreigabe('links_setzen', args);
    expect(antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Teilausfall: Seite 2 von 3 abgelehnt -> Seite 1 verlinkt, Rückleseprobe, keine Sperre', () async {
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('links_setzen', args, ja: true);
    expect(_doppel.schreibversuche, hasLength(2));
    expect(_doppel.gelesenNach(2), contains('/course/modedit.php'));
    expect(_doppel.seitenStand[_ab1Cmid]!.html, contains('href="${_doppel.basis}/mod/page/view.php?id=$_info1Cmid"'));
    expect(_doppel.seitenStand[_info1Cmid]!.html, _info1Alt);
    expect(_doppel.seitenStand[_hilfe1Cmid]!.html, _hilfe1Alt);
    expect(a.antwort, contains('ABGEBROCHEN nach 1 von 3 Seiten'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    erwarteStatusJeAktion(
      a.antwort,
      [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht],
    );
    expect(_stand.sperren, isEmpty);
  });

  test('Teilausfall: Seite 2 von 3 ohne Antwort -> Ausgang unklar, nur Seite 2 gesperrt', () async {
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('links_setzen', args, ja: true);
    expect(_doppel.schreibversuche, hasLength(2));
    expect(_doppel.seitenStand[_ab1Cmid]!.html, contains('href="${_doppel.basis}/mod/page/view.php?id=$_info1Cmid"'));
    expect(_doppel.seitenStand[_hilfe1Cmid]!.html, _hilfe1Alt);
    expect(a.antwort, contains('ABGEBROCHEN nach 1 von 3 Seiten'));
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, contains('aendern_status'));
    erwarteStatusJeAktion(
      a.antwort,
      [AktionsStatus.ausgefuehrt, AktionsStatus.unklar, AktionsStatus.nichtVersucht],
    );
    expect(_stand.sperren, hasLength(1));
    expect(_stand.sperren.single.ziel, contains('update=$_info1Cmid'));
  });

  test('Stufe „keine": ohne Freigabe verlinkt, in Antwort und Protokoll vermerkt', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await _stand.ohneFreigabe('links_setzen', args);
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(_doppel.seitenStand[_ab1Cmid]!.html, contains('href="${_doppel.basis}/mod/page/view.php?id=$_info1Cmid"'));
    expect(
      _stand.zeilen(Art.schreiben),
      contains(contains('Ohne Freigabe (Bestätigungen: keine): Links setzen: 3 Seiten speichern?')),
    );
  });
}
