// aktivitaet_anlegen und claude_schreiben über MCP gegen das Moodle-Doppel:
// die Falltabelle der Schreibvorgang-Migration (#231, #338), auf der Wurzel
// und unter einem Basispfad.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _abschnittId = 1;
const _andereCmid = 10;
const _claudeCmid = 20;

class _AnlegenClaudeDoppel extends MoodleDoppel {
  String abschnittTitel = 'Allgemeines';
  int _naechsteCmid = 101;
  final Map<int, ({String modul, String name, bool sichtbar, int einzug, String html, String intro, String? claudeDatei})>
      module = {
    _andereCmid: (
      modul: 'page',
      name: 'ZZ Andere Seite',
      sichtbar: true,
      einzug: 0,
      html: '<p>Andere Seite</p>',
      intro: '',
      claudeDatei: null,
    ),
  };
  final List<int> reihenfolge = [_andereCmid];
  String _entwurfDatei = '';
  bool _entwurfGeloescht = false;

  _AnlegenClaudeDoppel({super.basispfad}) {
    seiten['/course/modedit.php'] = (q) {
      if (q.containsKey('add')) {
        final typ = q['add']!;
        if (typ == 'board') {
          throw const SeitenFehler(HttpStatus.notFound, 'Modul nicht installiert');
        }
        return _neuFormular(typ, q['section'] ?? '0');
      }
      final cmid = int.parse(q['update']!);
      return _bearbeitenFormular(cmid);
    };

    formulare['/course/modedit.php'] = SeitenFormular(
      (_, f) {
        final modul = f['modulename']!.single;
        final name = f['name']!.single;
        final sichtbar = (f['visible']?.single ?? '0') == '1';
        final updateRaw = f['update']?.single;
        final updateId = updateRaw == null || updateRaw.isEmpty || updateRaw == '0' ? null : int.parse(updateRaw);
        if (updateId == null) {
          final id = modul == 'folder' && name == 'CLAUDE' ? _claudeCmid : _naechsteCmid++;
          module[id] = (
            modul: modul,
            name: name,
            sichtbar: sichtbar,
            einzug: 0,
            html: f['page[text]']?.single ?? '',
            intro: f['introeditor[text]']?.single ?? '',
            claudeDatei: modul == 'folder' ? _entwurfDatei : null,
          );
          reihenfolge.add(id);
        } else {
          final alt = module[updateId]!;
          module[updateId] = (
            modul: alt.modul,
            name: name,
            sichtbar: f.containsKey('visible') ? sichtbar : alt.sichtbar,
            einzug: alt.einzug,
            html: f['page[text]']?.single ?? alt.html,
            intro: f['introeditor[text]']?.single ?? alt.intro,
            claudeDatei: alt.modul == 'folder' ? (_entwurfGeloescht ? _entwurfDatei : (_entwurfDatei.isNotEmpty ? _entwurfDatei : alt.claudeDatei)) : alt.claudeDatei,
          );
        }
      },
      ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}',
    );

    schreibdienste['core_courseformat_update_course'] = (args) {
      final aktion = args['action'] as String;
      final ids = (args['ids'] as List).cast<int>();
      final cmid = ids.single;
      if (aktion == 'cm_moveright' || aktion == 'cm_moveleft') {
        final alt = module[cmid]!;
        module[cmid] = (
          modul: alt.modul,
          name: alt.name,
          sichtbar: alt.sichtbar,
          einzug: aktion == 'cm_moveright' ? alt.einzug + 1 : (alt.einzug > 0 ? alt.einzug - 1 : 0),
          html: alt.html,
          intro: alt.intro,
          claudeDatei: alt.claudeDatei,
        );
      } else if (aktion == 'cm_move') {
        final zielCmid = args['targetcmid'] as int;
        reihenfolge.remove(cmid);
        reihenfolge.insert(reihenfolge.indexOf(zielCmid), cmid);
      }
      return <String, Object?>{};
    };
  }

  void claudeVorhanden({String text = 'Alt', bool amAnfang = true}) {
    module[_claudeCmid] = (
      modul: 'folder',
      name: 'CLAUDE',
      sichtbar: false,
      einzug: 0,
      html: '',
      intro: '<p>Beschreibung</p>',
      claudeDatei: text,
    );
    reihenfolge.remove(_claudeCmid);
    if (amAnfang) {
      reihenfolge.insert(0, _claudeCmid);
    } else {
      reihenfolge.add(_claudeCmid);
    }
  }

  void fremdeAktivitaetHinzufuegen({int id = 99, bool amAnfang = false}) {
    module[id] = (
      modul: 'page',
      name: 'ZZ Fremd',
      sichtbar: true,
      einzug: 0,
      html: '<p>Fremd</p>',
      intro: '',
      claudeDatei: null,
    );
    if (amAnfang) {
      reihenfolge.insert(0, id);
    } else {
      reihenfolge.add(id);
    }
  }

  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode({
          'course': {
            'sectionlist': ['$_abschnittId']
          },
          'section': [
            {
              'id': _abschnittId,
              'number': 0,
              'title': abschnittTitel,
              'visible': 1,
              'cmlist': reihenfolge,
            }
          ],
          'cm': [
            for (final id in reihenfolge)
              {
                'id': id,
                'module': module[id]!.modul,
                'name': module[id]!.name,
                'visible': module[id]!.sichtbar ? 1 : 0,
                'indent': module[id]!.einzug,
                'sectionid': _abschnittId,
              }
          ],
        });
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    if (pfad == '/repository/draftfiles_ajax.php') {
      await utf8.decoder.bind(r).join();
      _entwurfGeloescht = true;
      r.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write('{}');
      await r.response.close();
      return true;
    }
    if (pfad == '/repository/repository_ajax.php') {
      final bytes = await r.fold<List<int>>([], (a, b) => a..addAll(b));
      final body = utf8.decode(bytes, allowMalformed: true);
      final match = RegExp(r'filename="CLAUDE\.md"[^\r\n]*\r\n(?:[^\r\n]+\r\n)*\r\n([\s\S]*?)\r\n--').firstMatch(body);
      _entwurfDatei = match?.group(1) ?? '';
      r.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'url': '$basis/draftfile.php/5/user/draft/9/CLAUDE.md'}));
      await r.response.close();
      return true;
    }
    if (pfad.startsWith('/draftfile.php/')) {
      r.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.text
        ..write(module[_claudeCmid]?.claudeDatei ?? '');
      await r.response.close();
      return true;
    }
    return false;
  }

  String _neuFormular(String typ, String section) {
    if (typ == 'folder') {
      return _folderFormular(updateId: null, name: '', intro: '', sichtbar: false, datei: null, section: section);
    }
    return '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="$typ">'
        '<input type="hidden" name="_qf__mod_${typ}_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="section" value="$section">'
        '<input type="hidden" name="add" value="$typ">'
        '<div class="fitem row"><label class="col-form-label">Name</label>'
        '<div class="felement" data-fieldtype="text"><input type="text" name="name" value=""></div></div>'
        '<div class="fitem row"><label class="col-form-label">Seiteninhalt</label>'
        '<div class="felement" data-fieldtype="editor">'
        '<textarea name="page[text]"></textarea>'
        '<input type="hidden" name="page[itemid]" value="777">'
        '</div></div>'
        '<div class="fitem row"><label class="col-form-label">Sichtbarkeit</label>'
        '<div class="felement" data-fieldtype="select">'
        '<select name="visible"><option value="1" selected>Anzeigen</option><option value="0">Verbergen</option></select>'
        '</div></div>'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>';
  }

  String _bearbeitenFormular(int cmid) {
    final m = module[cmid]!;
    if (m.modul == 'folder') {
      return _folderFormular(
        updateId: cmid,
        name: m.name,
        intro: m.intro,
        sichtbar: m.sichtbar,
        datei: m.claudeDatei,
        section: '0',
      );
    }
    return '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="${m.modul}">'
        '<input type="hidden" name="_qf__mod_${m.modul}_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="update" value="$cmid">'
        '<div class="fitem row"><label class="col-form-label">Name</label>'
        '<div class="felement" data-fieldtype="text">'
        '<input type="text" name="name" value="${const HtmlEscape(HtmlEscapeMode.attribute).convert(m.name)}">'
        '</div></div>'
        '<div class="fitem row"><label class="col-form-label">Seiteninhalt</label>'
        '<div class="felement" data-fieldtype="editor">'
        '<textarea name="page[text]">${const HtmlEscape().convert(m.html)}</textarea>'
        '<input type="hidden" name="page[itemid]" value="777">'
        '</div></div>'
        '<div class="fitem row"><label class="col-form-label">Sichtbarkeit</label>'
        '<div class="felement" data-fieldtype="select">'
        '<select name="visible">'
        '<option value="1"${m.sichtbar ? ' selected' : ''}>Anzeigen</option>'
        '<option value="0"${!m.sichtbar ? ' selected' : ''}>Verbergen</option>'
        '</select></div></div>'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>';
  }

  String _folderFormular({
    required int? updateId,
    required String name,
    required String intro,
    required bool sichtbar,
    required String? datei,
    required String section,
  }) =>
      '<script>var repos = [{"id":"4","type":"upload"}];</script>'
      '<form class="mform" method="post" action="$basis/course/modedit.php">'
      '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
      '<input type="hidden" name="modulename" value="folder">'
      '<input type="hidden" name="_qf__mod_folder_mod_form" value="1">'
      '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
      '${updateId == null ? '<input type="hidden" name="section" value="$section"><input type="hidden" name="add" value="folder">' : '<input type="hidden" name="update" value="$updateId">'}'
      '<input type="hidden" name="files" value="9">'
      '<div class="fitem row"><label class="col-form-label">Name</label>'
      '<div class="felement" data-fieldtype="text">'
      '<input type="text" name="name" value="${const HtmlEscape(HtmlEscapeMode.attribute).convert(name)}">'
      '</div></div>'
      '<div class="fitem row"><label class="col-form-label">Beschreibung</label>'
      '<div class="felement" data-fieldtype="editor">'
      '<textarea name="introeditor[text]">${const HtmlEscape().convert(intro)}</textarea>'
      '<input type="hidden" name="introeditor[itemid]" value="9">'
      '<input type="hidden" name="introeditor[format]" value="1">'
      '</div></div>'
      '<div class="fitem row"><label class="col-form-label">Sichtbarkeit</label>'
      '<div class="felement" data-fieldtype="select">'
      '<select name="visible">'
      '<option value="1"${sichtbar ? ' selected' : ''}>Anzeigen</option>'
      '<option value="0"${!sichtbar ? ' selected' : ''}>Verbergen</option>'
      '</select></div></div>'
      '<div class="row fitem" id="fitem_id_display"><label class="col-form-label">Anzeige</label>'
      '<div class="felement" data-fieldtype="select"><select name="display"><option value="1" selected>Inhalt anzeigen</option></select></div></div>'
      '<div class="row fitem" id="fitem_id_showdescription"><label class="col-form-label">Beschreibung anzeigen</label>'
      '<div class="felement" data-fieldtype="advcheckbox"><input type="checkbox" name="showdescription" value="1" checked></div></div>'
      '<script>M.form_filemanager.init(Y, {"target":"id_files","itemid":9,"client_id":"c","list":['
      '${datei == null ? '' : '{"type":"file","filepath":"/","filename":"CLAUDE.md","size":${utf8.encode(datei).length},"url":"$basis/draftfile.php/5/user/draft/9/CLAUDE.md"}'}'
      ']});</script>'
      '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>';
}

late _AnlegenClaudeDoppel _doppel;
late SchreibPruefstand _stand;

Future<String> _entwurfOrdner({String html = '<p>ZZ Inhalt</p>'}) async {
  // Arbeitsordner über aktivitaet_lesen ermitteln.
  final gelesen = await _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _andereCmid});
  final cmOrdner = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(gelesen)![1]!;
  final arbeitsordner = Directory(cmOrdner).parent.path;
  final entwurf = Directory('$arbeitsordner/zz-entwurf')..createSync(recursive: true);
  File('${entwurf.path}/page.html').writeAsStringSync(html);
  return 'zz-entwurf';
}

Map<String, Object?> _anlegenArgs(String ordner, {bool sichtbar = false, int? einrueckung, String typ = 'page'}) => {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': _abschnittId,
      'typ': typ,
      'name': 'ZZ Neue Seite',
      if (typ == 'page') 'ordner': ordner,
      if (sichtbar) 'sichtbar': true,
      'einrueckung': ?einrueckung,
    };

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      setUp(() async {
        _doppel = _AnlegenClaudeDoppel(basispfad: basispfad);
        _stand = await SchreibPruefstand.starten(_doppel);
      });
      tearDown(() => _stand.stoppen());

      group('aktivitaet_anlegen', _aktivitaetAnlegen);
      group('claude_schreiben', _claudeSchreiben);
    });
  }
}

void _aktivitaetAnlegen() {
  test('Abgelehnte Freigabe (sichtbar): nichts geschrieben, nichts gesperrt, einheitliche Antwort', () async {
    final ordner = await _entwurfOrdner();
    final a = await _stand.mitFreigabe('aktivitaet_anlegen', _anlegenArgs(ordner, sichtbar: true), ja: false);
    expect(a.anfrage.titel, 'Sichtbar anlegen?');
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.antwort, abgelehnt);
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
    expect(_doppel.module.keys, [_andereCmid]);
  });

  test('Standard verborgen auf Stufe mittel: ohne Freigabe verborgen angelegt, verified', () async {
    final ordner = await _entwurfOrdner();
    final antwort = await _stand.ohneFreigabe('aktivitaet_anlegen', _anlegenArgs(ordner));
    expect(antwort, contains('Angelegt:'));
    expect(antwort, contains('verborgen'));
    expect(antwort, contains('verified: true'));
    expect(_doppel.schreibversuche, ['/course/modedit.php']);
    expect(_doppel.module[101]?.sichtbar, isFalse);
    expect(_stand.sperren, isEmpty);
  });

  test('Freigegeben (sichtbar): angelegt, zurückgelesen, verified', () async {
    final ordner = await _entwurfOrdner();
    final a = await _stand.mitFreigabe('aktivitaet_anlegen', _anlegenArgs(ordner, sichtbar: true), ja: true);
    expect(a.antwort, contains('Angelegt:'));
    expect(a.antwort, contains('SICHTBAR'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.module[101]?.sichtbar, isTrue);
    expect(_doppel.gelesenNach(1), contains('/course/modedit.php'));
    expect(_stand.sperren, isEmpty);
  });

  test('Stand in Moodle während der Freigabe geändert: Abbruch vor dem Schreiben', () async {
    final ordner = await _entwurfOrdner();
    final a = await _stand.mitFreigabe(
      'aktivitaet_anlegen',
      _anlegenArgs(ordner, sichtbar: true),
      ja: true,
      waehrenddessen: () => _doppel.fremdeAktivitaetHinzufuegen(),
    );
    expect(a.antwort, contains('Seit der Freigabe hat sich in Moodle etwas geändert'));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Fehler vor dem Senden (HTTP 404 fehlendes Plugin): klare Meldung, nichts gesperrt', () async {
    final antwort = await _stand.ohneFreigabe('aktivitaet_anlegen', _anlegenArgs('', typ: 'board'));
    expect(antwort, allOf(contains('HTTP 404'), contains('mod_board'), contains('nicht installiert')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  for (final status in [HttpStatus.ok, HttpStatus.forbidden]) {
    test('Beim Senden abgelehnt (HTTP $status): nicht verified, keine Sperre', () async {
      final ordner = await _entwurfOrdner();
      _doppel.ablehnenAb = 1;
      _doppel.ablehnenSeitenStatus = status;
      final a = await _stand.mitFreigabe('aktivitaet_anlegen', _anlegenArgs(ordner, sichtbar: true), ja: true);
      expect(_doppel.schreibversuche, ['/course/modedit.php']);
      expect(a.antwort, isNot(contains('verified: true')));
      expect(a.antwort, isNot(contains('Ausgang unklar')));
      expect(_stand.sperren, isEmpty);
    });
  }

  test('Keine Antwort beim Senden: ein Versuch, Ausgang unklar, gesperrt', () async {
    final ordner = await _entwurfOrdner();
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('aktivitaet_anlegen', _anlegenArgs(ordner, sichtbar: true), ja: true);
    expect(_doppel.schreibversuche, ['/course/modedit.php']);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, isNot(contains('Nicht angelegt')));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_stand.sperren, hasLength(1));
    final zweite = await _stand.ohneFreigabe('aktivitaet_anlegen', _anlegenArgs(ordner, sichtbar: true));
    expect(zweite, contains('aendern_status'));
    expect(_doppel.schreibversuche, hasLength(1));
  });

  test('Keine Antwort beim Zurücklesen: kein verified, gesperrt', () async {
    final ordner = await _entwurfOrdner();
    _doppel.ruecklesenAbreissenAb = 1;
    final a = await _stand.mitFreigabe('aktivitaet_anlegen', _anlegenArgs(ordner, sichtbar: true), ja: true);
    expect(_doppel.schreibversuche, ['/course/modedit.php']);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(a.antwort, isNot(contains('Nicht angelegt')));
    expect(a.antwort, contains('Ausgang unklar'));
    expect(_stand.sperren, hasLength(1));
  });

  test('Eine von mehreren Aktionen scheitert (Einrückung abgelehnt): Teilbericht, Rückleseprobe, keine Sperre',
      () async {
    final ordner = await _entwurfOrdner();
    _doppel.ablehnenAb = 2;
    final antwort = await _stand.ohneFreigabe('aktivitaet_anlegen', _anlegenArgs(ordner, einrueckung: 1));
    erwarteStatusJeAktion(antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
    expect(antwort, contains('verified: false'));
    expect(antwort, contains('cmid 101'));
    expect(_doppel.gelesenNach(2), contains('/course/modedit.php'));
    expect(_stand.sperren, isEmpty);
  });

  test('Stufe „keine": sichtbar ohne Freigabe angelegt, in Antwort und Protokoll vermerkt', () async {
    final ordner = await _entwurfOrdner();
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await _stand.ohneFreigabe('aktivitaet_anlegen', _anlegenArgs(ordner, sichtbar: true));
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(_stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): Sichtbar anlegen?')));
  });

  test('Sitzung beim Senden abgelaufen: einmal neu angemeldet, angelegt, keine Sperre', () async {
    final ordner = await _entwurfOrdner();
    _doppel.sitzungAbgelaufenBei.add(1);
    final a = await _stand.mitFreigabe('aktivitaet_anlegen', _anlegenArgs(ordner, sichtbar: true), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.module[101]?.name, 'ZZ Neue Seite');
    expect(_stand.sperren, isEmpty);
  });

  test('Sitzung abgelaufen, das erneute Holen des Formulars scheitert: nichts angelegt, keine Sperre', () async {
    final ordner = await _entwurfOrdner();
    final form = _doppel.seiten['/course/modedit.php']!;
    _doppel.seiten['/course/modedit.php'] = (q) {
      if (q.containsKey('add') && _doppel.schreibversuche.isNotEmpty) {
        throw const SeitenFehler(HttpStatus.internalServerError, 'ZZ Fehler');
      }
      return form(q);
    };
    _doppel.sitzungAbgelaufenBei.add(1);
    final a = await _stand.mitFreigabe('aktivitaet_anlegen', _anlegenArgs(ordner, sichtbar: true), ja: true);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(_doppel.schreibversuche, ['/course/modedit.php'], reason: 'nichts doppelt gesendet');
    expect(_doppel.module.containsKey(101), isFalse);
    expect(_stand.sperren, isEmpty);
  });

  test('Schutzdienst beim Senden: Platzhalter angelegt, Übergabe an Lehrkraft, keine Sperre', () async {
    final ordner = await _entwurfOrdner();
    _doppel.schutzBei.add(1);
    final dialoge = <String>[];
    void horchen() {
      final aktuell = _stand.freigaben.aktuell;
      if (aktuell == null || !aktuell.offen) return;
      dialoge.add(aktuell.titel);
      scheduleMicrotask(() => _stand.freigaben.entscheiden(dialoge.length == 1));
    }

    _stand.freigaben.addListener(horchen);
    try {
      final antwort = await _stand.client.tool('aktivitaet_anlegen', _anlegenArgs(ordner, sichtbar: true));
      expect(dialoge, ['Sichtbar anlegen?', 'Bitte selbst in Moodle speichern']);
      expect(antwort, contains('gelassen'));
      expect(_stand.sperren, isEmpty);
    } finally {
      _stand.freigaben.removeListener(horchen);
    }
  });
}

void _claudeSchreiben() {
  test('Bestehendes CLAUDE: abgelehnte Freigabe liefert einheitliche Antwort, nichts gesperrt', () async {
    _doppel.claudeVorhanden(text: 'Alt', amAnfang: true);
    final a = await _stand.mitFreigabe('claude_schreiben', {'kurs': MoodleDoppel.kurs, 'inhalt': 'Neu'}, ja: false);
    expect(a.anfrage.titel, 'Änderung speichern?');
    expect(a.antwort, abgelehnt);
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
    expect(_doppel.module[_claudeCmid]?.claudeDatei, 'Alt');
  });

  test('Bestehendes CLAUDE am Anfang: freigegeben, geschrieben, verified', () async {
    _doppel.claudeVorhanden(text: 'Alt', amAnfang: true);
    final a = await _stand.mitFreigabe('claude_schreiben', {'kurs': MoodleDoppel.kurs, 'inhalt': 'Neu'}, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.module[_claudeCmid]?.claudeDatei, 'Neu');
    expect(_stand.sperren, isEmpty);
  });

  test('Bestehendes CLAUDE: Stand in Moodle während der Freigabe geändert bricht ab', () async {
    _doppel.claudeVorhanden(text: 'Alt', amAnfang: true);
    final a = await _stand.mitFreigabe(
      'claude_schreiben',
      {'kurs': MoodleDoppel.kurs, 'inhalt': 'Neu'},
      ja: true,
      waehrenddessen: () => _doppel.claudeVorhanden(text: 'Von Hand', amAnfang: true),
    );
    expect(a.antwort, contains('seit dem Lesen geändert'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Bestehendes CLAUDE: beim Senden abgelehnt, nicht verified, keine Sperre', () async {
    _doppel.claudeVorhanden(text: 'Alt', amAnfang: true);
    _doppel.ablehnenAb = 1;
    final a = await _stand.mitFreigabe('claude_schreiben', {'kurs': MoodleDoppel.kurs, 'inhalt': 'Neu'}, ja: true);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(_stand.sperren, isEmpty);
  });

  test('Bestehendes CLAUDE: keine Antwort beim Senden sperrt das Verzeichnis', () async {
    _doppel.claudeVorhanden(text: 'Alt', amAnfang: true);
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('claude_schreiben', {'kurs': MoodleDoppel.kurs, 'inhalt': 'Neu'}, ja: true);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, isNot(contains('Nicht angelegt')));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_stand.sperren, hasLength(1));
  });

  test('Neues CLAUDE auf Stufe „alle": abgelehnte Neuanlage liefert einheitliche Antwort, keine Sperre', () async {
    _stand.freigaben.stufe = Bestaetigungen.alle;
    final a = await _stand.mitFreigabe('claude_schreiben', {'kurs': MoodleDoppel.kurs, 'inhalt': 'Neu'}, ja: false);
    expect(a.anfrage.titel, 'Verborgen anlegen?');
    expect(a.antwort, abgelehnt);
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Neues CLAUDE auf Stufe „mittel": verborgen angelegt, Verschieben freigegeben, verified', () async {
    final a = await _stand.mitFreigabe('claude_schreiben', {'kurs': MoodleDoppel.kurs, 'inhalt': 'Neu'}, ja: true);
    expect(a.anfrage.titel, 'Verschieben?');
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.reihenfolge, [_claudeCmid, _andereCmid]);
    expect(_doppel.module[_claudeCmid]?.claudeDatei, 'Neu');
    expect(_stand.sperren, isEmpty);
  });

  test('Neues CLAUDE: Verschieben während der Freigabe geändert bricht ab, nichts gesperrt', () async {
    final a = await _stand.mitFreigabe(
      'claude_schreiben',
      {'kurs': MoodleDoppel.kurs, 'inhalt': 'Neu'},
      ja: true,
      waehrenddessen: () => _doppel.fremdeAktivitaetHinzufuegen(amAnfang: true),
    );
    expect(a.antwort, contains('Seit der Freigabe hat sich in Moodle etwas geändert'));
    expect(_doppel.schreibversuche, ['/course/modedit.php']);
    expect(_stand.sperren, isEmpty);
  });

  test('Neues CLAUDE: Verschieben von Moodle abgelehnt, nicht verified, keine Sperre', () async {
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('claude_schreiben', {'kurs': MoodleDoppel.kurs, 'inhalt': 'Neu'}, ja: true);
    expect(a.antwort, contains('Position des Verzeichnisses am Abschnittsanfang: verified: false'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(_stand.sperren, isEmpty);
  });

  test('Neues CLAUDE: keine Antwort beim Verschieben sperrt die Kursstruktur', () async {
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('claude_schreiben', {'kurs': MoodleDoppel.kurs, 'inhalt': 'Neu'}, ja: true);
    expect(a.antwort, contains('Position des Verzeichnisses am Abschnittsanfang: verified: false'));
    expect(a.antwort, contains('Ausgang unklar'));
    expect(_stand.sperren, hasLength(1));
  });

  test('Stufe „keine": neues CLAUDE ohne Freigabe angelegt und verschoben, in Antwort und Protokoll vermerkt', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await _stand.ohneFreigabe('claude_schreiben', {'kurs': MoodleDoppel.kurs, 'inhalt': 'Neu'});
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(_doppel.reihenfolge, [_claudeCmid, _andereCmid]);
    expect(_stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): Verschieben?')));
    expect(_stand.sperren, isEmpty);
  });
}
