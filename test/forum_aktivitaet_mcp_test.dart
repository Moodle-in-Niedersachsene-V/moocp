// Forum as an activity (E50, #655) through MCP against a double that behaves
// like Moodle's form (mod_forum/mod_form.php): the settings only. Posts are the
// business of forum_mcp_test.dart; here no forum page is ever loaded.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 40;

const _types = {'general': 'Standardforum', 'single': 'Eine einzelne Diskussion', 'qanda': 'Fragen und Antworten'};
const _subscription = {'0': 'Freiwillig', '1': 'Verpflichtend', '2': 'Automatisch', '3': 'Deaktiviert'};

class _ForumDoppel extends MoodleDoppel {
  _ForumDoppel() {
    seiten['/course/modedit.php'] = (q) => _form(neu: q.containsKey('add'));
  }

  bool created = false;
  int visible = 0;
  String name = 'ZZ Forum';
  final values = {'type': 'general', 'forcesubscribe': '0', 'assessed': '0'};
  final posts = <Map<String, List<String>>>[];
  final paths = <String>[];

  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode({
          'course': {'sectionlist': ['1']},
          'section': [
            {'id': 1, 'number': 0, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [if (created) _cmid]}
          ],
          'cm': [
            if (created) {'id': _cmid, 'module': 'forum', 'name': name, 'visible': visible, 'indent': 0, 'sectionid': 1}
          ],
        });
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    paths.add(pfad);
    if (pfad != '/course/modedit.php' || r.method != 'POST') return false;
    final f = Uri(query: await utf8.decoder.bind(r).join()).queryParametersAll;
    posts.add(f);
    schreibversuche.add('Speichern');
    // Rating is off, so Moodle refuses a grade for completion. A browser leaves
    // the select out, which is hidden without „completionusegrade“.
    if (f.containsKey('completiongradeitemnumber')) {
      r.response
        ..headers.contentType = ContentType.html
        ..write(_form(neu: f.containsKey('add')));
      await r.response.close();
      return true;
    }
    created = true;
    name = f['name']!.last;
    visible = int.parse(f['visible']!.last);
    for (final k in values.keys.toList()) {
      if (f.containsKey(k)) values[k] = f[k]!.last;
    }
    r.response
      ..statusCode = HttpStatus.seeOther
      ..headers.set('location', '$basis/course/view.php?id=${MoodleDoppel.kurs}');
    await r.response.close();
    return true;
  }

  String _form({required bool neu}) {
    const attr = HtmlEscape(HtmlEscapeMode.attribute);
    String row(String id, String label, String type, String inner) =>
        '<div class="fitem row" id="fitem_id_$id"><label class="col-form-label">$label</label>'
        '<div class="felement" data-fieldtype="$type">$inner</div></div>';
    String select(String name, String label, Map<String, String> choices, String now) =>
        row(name, label, 'select', '<select name="$name">${[
          for (final c in choices.entries)
            '<option value="${c.key}"${c.key == now ? ' selected' : ''}>${c.value}</option>'
        ].join()}</select>');

    return '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="forum">'
        '<input type="hidden" name="_qf__mod_forum_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '${neu ? '<input type="hidden" name="section" value="0"><input type="hidden" name="add" value="forum">' : '<input type="hidden" name="update" value="$_cmid">'}'
        '${row('name', 'Name', 'text', '<input type="text" name="name" value="${attr.convert(neu ? '' : name)}">')}'
        '${row('visible', 'Sichtbarkeit', 'select', '<select name="visible"><option value="1">Anzeigen</option><option value="0" selected>Verbergen</option></select>')}'
        '${select('type', 'Forumstyp', _types, values['type']!)}'
        '${select('forcesubscribe', 'Abonnement', _subscription, values['forcesubscribe']!)}'
        '${select('assessed', 'Bewertung', const {'0': 'Keine', '1': 'Mittelwert'}, values['assessed']!)}'
        // The grade item exists only with a rating, and with it its pass grade.
        '${row('gradepass', 'Bestehensgrenze', 'float', '<input type="text" name="gradepass" value="${values['assessed'] == '0' ? '' : '0,00'}">')}'
        '<input type="checkbox" name="completionusegrade" value="1">'
        '<select name="completiongradeitemnumber"><option value="0">Bewertung</option><option value="1">Forum</option></select>'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs">'
        '<input type="submit" name="submitbutton" value="Speichern und anzeigen">'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }
}

late _ForumDoppel _doppel;
late SchreibPruefstand _stand;

Future<String> _read() {
  _doppel.created = true;
  return _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
}

Map<String, Object?> _change(Map<String, Object?> settings) => {'ordner': 'cm-$_cmid', 'einstellungen': settings};

Map<String, Object?> _create([Map<String, Object?>? settings, bool visible = false]) => {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'forum',
      'name': 'ZZ Neues Forum',
      'einstellungen': ?settings,
      if (visible) 'sichtbar': true,
    };

const _subscribes = 'Moodle abonniert die Teilnehmenden';

void main() {
  setUp(() async {
    _doppel = _ForumDoppel();
    _stand = await SchreibPruefstand.starten(_doppel);
  });
  tearDown(() {
    expect(_doppel.paths.where((p) => p.startsWith('/mod/forum/')), isEmpty, reason: 'weder Übersicht noch Beiträge');
    return _stand.stoppen();
  });

  test('Anlegen: verborgen, mit Rückleseprobe, ohne Abonnement-Hinweis', () async {
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _create());
    expect(answer, allOf(contains('verified: true'), contains('verborgen'), isNot(contains(_subscribes))));
    expect(_doppel.posts.single['visible'], ['0']);
  });

  for (final mode in ['Verpflichtend', 'Automatisch']) {
    test('Anlegen mit Abonnement „$mode“: Freigabe und Antwort sagen, dass Moodle abonniert', () async {
      final a = await _stand.mitFreigabe('aktivitaet_anlegen', _create({'forcesubscribe': mode}, true), ja: true);
      expect(a.anfrage.punkte.join('\n'), contains(_subscribes));
      expect(a.antwort, allOf(contains('verified: true'), contains(_subscribes)));
    });

    test('Ändern auf „$mode“: die Freigabe sagt, dass Moodle abonniert', () async {
      await _read();
      final a = await _stand.mitFreigabe('aendern', _change({'forcesubscribe': mode}), ja: true);
      expect(a.anfrage.ab, Bestaetigungen.mittel);
      expect(a.anfrage.punkte.join('\n'), allOf(contains(_subscribes), isNot(contains('nicht geprüft'))));
      expect(a.antwort, contains('verified: true'), reason: a.antwort);
    });
  }

  test('Ändern: ein bestehendes Forum wird nie zur einzelnen Diskussion (Moodle überschriebe einen Beitrag)', () async {
    await _read();
    for (final value in ['single', 'Eine einzelne Diskussion']) {
      final answer = await _stand.ohneFreigabe('aendern', _change({'type': value}));
      expect(answer, allOf(contains('überschriebe'), contains('/course/modedit.php?update=$_cmid')));
    }
    expect(_doppel.posts, isEmpty);
  });

  test('Ändern: andere Typen gehen mit Wirkungssatz', () async {
    await _read();
    final a = await _stand.mitFreigabe('aendern', _change({'type': 'Fragen und Antworten'}), ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('Wirkung: '));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_doppel.values['type'], 'qanda');
  });

  test('Ändern: eine einzelne Diskussion bleibt änderbar', () async {
    _doppel.values['type'] = 'single';
    await _read();
    final a = await _stand.mitFreigabe('aendern', _change({'name': 'ZZ Anders'}), ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('auf Name und Beschreibung des Forums'));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
  });

  test('Ändern: Bewertung einschalten, Moodle ergänzt die Bestehensgrenze', () async {
    await _read();
    final a = await _stand.mitFreigabe('aendern', _change({'assessed': 'Mittelwert'}), ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
  });

  test('Ändern: in einem anderen Forum steht der Hinweis auf den ersten Beitrag nicht', () async {
    await _read();
    final a = await _stand.mitFreigabe('aendern', _change({'name': 'ZZ Anders'}), ja: false);
    expect(a.anfrage.punkte.join('\n'), isNot(contains('auf Name und Beschreibung des Forums')));
  });

  test('Anlegen als einzelne Diskussion geht: es gibt noch keine Beiträge', () async {
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _create({'type': 'single'}));
    expect(answer, contains('verified: true'));
    expect(_doppel.values['type'], 'single');
  });
}
