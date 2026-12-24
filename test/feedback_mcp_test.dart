// Feedback (E50) through MCP against a double that behaves like Moodle's form
// (mod_feedback/mod_form.php, feedback_update_instance): with submitted
// feedbacks Moodle freezes „multiple_submit“ into a disabled text row beside a
// hidden field.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 41;

class _FeedbackDoppel extends MoodleDoppel {
  _FeedbackDoppel() {
    seiten['/course/modedit.php'] = (q) => _form(neu: q.containsKey('add'));
  }

  /// Submitted feedbacks. Their number never appears in any page.
  int completed = 0;
  bool created = false;
  final values = {
    'name': 'ZZ Feedback',
    'introeditor[text]': '',
    'anonymous': '1',
    'multiple_submit': '0',
    'email_notification': '0',
    'autonumbering': '1',
    'publish_stats': '0',
    'page_after_submit_editor[text]': '',
    'site_after_submit': '',
    'visible': '1',
  };
  final posts = <Map<String, List<String>>>[];

  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode({
          'course': {'sectionlist': ['1']},
          'section': [
            {'id': 1, 'number': 0, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [if (created) _cmid]}
          ],
          'cm': [
            if (created)
              {'id': _cmid, 'module': 'feedback', 'name': values['name'], 'visible': 0, 'indent': 0, 'sectionid': 1}
          ],
        });
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    if (pfad != '/course/modedit.php' || r.method != 'POST') return false;
    final f = Uri(query: await utf8.decoder.bind(r).join()).queryParametersAll;
    posts.add(f);
    schreibversuche.add('Speichern');
    created = true;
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
    String value(String k) => neu
        ? const {'anonymous': '1', 'autonumbering': '1', 'visible': '1'}[k] ??
            (const {'multiple_submit', 'email_notification', 'publish_stats'}.contains(k) ? '0' : '')
        : values[k]!;
    String row(String id, String label, String type, String inner) =>
        '<div class="fitem row" id="fitem_id_$id"><label class="col-form-label">$label</label>'
        '<div class="felement" data-fieldtype="$type">$inner</div></div>';
    String select(String name, String label, Map<String, String> choices, {String type = 'selectyesno'}) =>
        row(name, label, type, '<select name="$name">${[
          for (final c in choices.entries)
            '<option value="${c.key}"${c.key == value(name) ? ' selected' : ''}>${c.value}</option>'
        ].join()}</select>');
    String editor(String name, String label) => row(
        name,
        label,
        'editor',
        '<textarea name="$name[text]">${const HtmlEscape().convert(value('$name[text]'))}</textarea>'
            '<input type="hidden" name="$name[format]" value="1">'
            '<input type="hidden" name="$name[itemid]" value="777">');
    const yesNo = {'0': 'Nein', '1': 'Ja'};
    final multiple = !neu && completed > 0
        ? '${row('multiple_submit_static', 'Mehrfaches Ausfüllen', 'text', '<input type="text" name="multiple_submit_static" size="4" disabled="disabled" value="${values['multiple_submit'] == '1' ? 'Ja' : 'Nein'}">')}'
            '<input type="hidden" name="multiple_submit" value="${values['multiple_submit']}">'
        : select('multiple_submit', 'Mehrfaches Ausfüllen', yesNo);

    return '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="feedback">'
        '<input type="hidden" name="_qf__mod_feedback_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '${neu ? '<input type="hidden" name="section" value="0"><input type="hidden" name="add" value="feedback">' : '<input type="hidden" name="update" value="$_cmid">'}'
        '${row('name', 'Name', 'text', '<input type="text" name="name" value="${attr.convert(value('name'))}">')}'
        '${editor('introeditor', 'Beschreibung')}'
        '${select('anonymous', 'Anonym ausfüllen', const {'1': 'Anonym', '2': 'Mit Namen'}, type: 'select')}'
        '$multiple'
        '${select('email_notification', 'Benachrichtigung bei Abgaben', yesNo)}'
        '${select('autonumbering', 'Automatisch nummerieren', yesNo)}'
        '${select('publish_stats', 'Auswertung nach der Abgabe zeigen', yesNo)}'
        '${editor('page_after_submit_editor', 'Seite nach der Abgabe')}'
        '${row('site_after_submit', 'Ziel des Weiter-Knopfs', 'text', '<input type="text" name="site_after_submit" value="${attr.convert(value('site_after_submit'))}">')}'
        '${row('visible', 'Sichtbarkeit', 'select', '<select name="visible"><option value="1">Anzeigen</option><option value="0" selected>Verbergen</option></select>')}'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs">'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }
}

late _FeedbackDoppel _doppel;
late SchreibPruefstand _stand;

Future<String> _read() {
  _doppel.created = true;
  return _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
}

Map<String, Object?> _change(Map<String, Object?> settings) => {'ordner': 'cm-$_cmid', 'einstellungen': settings};

void main() {
  setUp(() async {
    _doppel = _FeedbackDoppel();
    _stand = await SchreibPruefstand.starten(_doppel);
  });
  tearDown(() => _stand.stoppen());

  test('Anlegen: verborgen, mit Einstellungen und der Seite nach der Abgabe aus dem Ordner', () async {
    Directory('${_stand.arbeitsordner}/neu').createSync(recursive: true);
    File('${_stand.arbeitsordner}/neu/page_after_submit_editor.html').writeAsStringSync('<p>ZZ Danke</p>');
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'feedback',
      'name': 'ZZ Neues Feedback',
      'ordner': 'neu',
      'einstellungen': {'publish_stats': 'Ja'},
    });
    expect(answer, allOf(contains('verified: true'), contains('verborgen'), isNot(contains('nicht geprüft'))));
    expect(_doppel.values['name'], 'ZZ Neues Feedback');
    expect(_doppel.values['publish_stats'], '1');
    expect(_doppel.values['anonymous'], '1');
    expect(_doppel.values['page_after_submit_editor[text]'], '<p>ZZ Danke</p>');
  });

  test('Lesen: die Seite nach der Abgabe als Datei, das Weiterleitungsziel als Einstellung', () async {
    _doppel.completed = 2;
    _doppel.values['page_after_submit_editor[text]'] = '<p>ZZ Danke</p>';
    _doppel.values['site_after_submit'] = 'https://example.org/zz';
    await _read();
    final folder = '${_stand.arbeitsordner}/cm-$_cmid';
    expect(File('$folder/page_after_submit_editor.html').readAsStringSync(), contains('ZZ Danke'));
    final settings = {
      for (final e in jsonDecode(File('$folder/einstellungen.json').readAsStringSync()) as List)
        e['schluessel']: e['wert']
    };
    expect(settings['site_after_submit'], 'https://example.org/zz');
    expect(settings['multiple_submit_static'], 'Nein');
  });

  test('Ändern: Freigabe mit je einem Wirkungssatz, verified', () async {
    await _read();
    final a = await _stand.mitFreigabe(
        'aendern',
        _change({
          'anonymous': 'Mit Namen',
          'multiple_submit': 'Ja',
          'email_notification': 'Ja',
          'publish_stats': 'Ja',
          'site_after_submit': 'https://example.org/zz',
          'autonumbering': 'Nein',
        }),
        ja: true);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.anfrage.punkte.where((p) => p.startsWith('Wirkung: ')), [
      'Wirkung: Ändert, ob neue Antworten mit Namen gespeichert werden; schon begonnene und abgegebene bleiben, wie sie begonnen wurden. '
          'Mit Namen zeigt Moodle auch, wer noch fehlt, anonyme Abgaben eingerechnet.',
      'Wirkung: Ändert, ob Lernende mehrmals ausfüllen können.',
      'Wirkung: Ändert, wer bei Abgaben benachrichtigt wird.',
      'Wirkung: Ändert, ob Lernende nach der Abgabe die Auswertung sehen, auch über schon Abgegebenes.',
      'Wirkung: Ändert, wohin Lernende nach der Abgabe weitergeleitet werden.',
    ]);
    expect(a.antwort, allOf(contains('verified: true'), isNot(contains('nicht geprüft'))), reason: a.antwort);
    expect(_doppel.values['anonymous'], '2');
  });

  test('Ändern: die Seite nach der Abgabe einer bestehenden Aktivität', () async {
    await _read();
    File('${_stand.arbeitsordner}/cm-$_cmid/page_after_submit_editor.html').writeAsStringSync('<p>ZZ Neuer Dank</p>');
    final a = await _stand.mitFreigabe('aendern', {'ordner': 'cm-$_cmid'}, ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_doppel.posts.last['page_after_submit_editor[text]'], ['<p>ZZ Neuer Dank</p>']);
  });

  test('Ändern: eingefrorenes mehrfaches Ausfüllen wird mit Grund abgelehnt', () async {
    _doppel.completed = 1;
    await _read();
    final answer = await _stand.ohneFreigabe('aendern', _change({'multiple_submit': 'Ja'}));
    expect(answer, allOf(contains('eingefroren'), contains('/course/modedit.php?update=$_cmid')));
    expect(_doppel.posts, isEmpty);
  });

  test('Ändern: mit Abgaben bleiben die übrigen Einstellungen änderbar, multiple_submit unverändert', () async {
    _doppel.completed = 1;
    _doppel.values['multiple_submit'] = '1';
    await _read();
    final a = await _stand.mitFreigabe('aendern', _change({'publish_stats': 'Ja'}), ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_doppel.values['multiple_submit'], '1');
  });
}
