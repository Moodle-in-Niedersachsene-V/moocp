// Abstimmung (choice, E50) through MCP against a double that behaves like
// Moodle's form (mod_choice/mod_form.php, choice_update_instance): answer
// options are repeated fields bound by `optionid`, an emptied option is deleted
// together with its answers, and with answers Moodle freezes „allowmultiple“.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:moocp/freigabe.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 40;

typedef _Option = ({int id, String text, int limit});

class _ChoiceDoppel extends MoodleDoppel {
  _ChoiceDoppel() {
    seiten['/course/modedit.php'] = (q) => _form(neu: q.containsKey('add'));
  }

  List<_Option> options = [(id: 11, text: 'ZZ Rot', limit: 0), (id: 12, text: 'ZZ Blau', limit: 0)];

  /// Option id → number of answers. Never part of any page.
  Map<int, int> answers = {};
  bool created = false;
  String name = 'ZZ Abstimmung';
  final values = {'allowmultiple': '0', 'limitanswers': '0', 'showresults': '0', 'showunanswered': '0'};
  final posts = <Map<String, List<String>>>[];
  int get saves => posts.where((p) => !p.containsKey('option_add_fields')).length;
  var _next = 20;

  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode({
          'course': {'sectionlist': ['1']},
          'section': [
            {'id': 1, 'number': 0, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [if (created) _cmid]}
          ],
          'cm': [
            if (created) {'id': _cmid, 'module': 'choice', 'name': name, 'visible': 0, 'indent': 0, 'sectionid': 1}
          ],
        });
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    if (pfad != '/course/modedit.php' || r.method != 'POST') return false;
    final f = Uri(query: await utf8.decoder.bind(r).join()).queryParametersAll;
    posts.add(f);
    final button = f.containsKey('option_add_fields');
    schreibversuche.add(button ? 'Knopf' : 'Speichern');
    final neu = f.containsKey('add');
    // Moodle requires the first option and shows the form again without it.
    if (button || (f['option[0]']?.last ?? '').isEmpty) {
      r.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.html
        ..write(_form(neu: neu, sent: f));
    } else {
      _save(f);
      r.response
        ..statusCode = HttpStatus.seeOther
        ..headers.set('location', '$basis/course/view.php?id=${MoodleDoppel.kurs}');
    }
    await r.response.close();
    return true;
  }

  /// PARAM_CLEANHTML: escapes `&` and drops what belongs into a head.
  String _clean(String text) {
    if (!text.contains(RegExp('[&<]'))) return text;
    final f = html.parseFragment(text);
    f.querySelectorAll('title').forEach((e) => e.remove());
    return f.outerHtml;
  }

  void _save(Map<String, List<String>> f) {
    String one(String k) => f[k]?.last ?? '';
    created = true;
    name = one('name');
    for (final k in values.keys.toList()) {
      if (f.containsKey(k)) values[k] = one(k);
    }
    final next = {for (final o in f.containsKey('add') ? <_Option>[] : options) o.id: o};
    for (var i = 0; f.containsKey('option[$i]'); i++) {
      final text = _clean(one('option[$i]')).trim();
      final limit = int.tryParse(one('limit[$i]')) ?? 0;
      final id = int.tryParse(one('optionid[$i]')) ?? 0;
      if (id != 0 && text.isEmpty) {
        next.remove(id);
        answers.remove(id);
      } else if (text.isNotEmpty) {
        final key = id != 0 ? id : ++_next;
        next[key] = (id: key, text: text, limit: limit);
      }
    }
    options = next.values.toList()..sort((a, b) => a.id - b.id);
  }

  String _form({required bool neu, Map<String, List<String>>? sent}) {
    const attr = HtmlEscape(HtmlEscapeMode.attribute);
    String value(String k, String fallback) => sent == null ? fallback : (sent[k]?.last ?? fallback);
    final stored = neu ? <_Option>[] : options;
    final slots = sent == null
        ? (neu ? 5 : stored.length + 2)
        : int.parse(sent['option_repeats']!.last) + (sent.containsKey('option_add_fields') ? 3 : 0);
    String row(String id, String label, String type, String inner) =>
        '<div class="fitem row" id="fitem_id_$id"><label class="col-form-label">$label</label>'
        '<div class="felement" data-fieldtype="$type">$inner</div></div>';
    String text(String name, String v) => '<input type="text" name="$name" value="${attr.convert(v)}">';
    String select(String name, String label, Map<String, String> choices) {
      final now = value(name, neu ? '0' : values[name]!);
      return row(name, label, 'selectyesno', '<select name="$name">${[
        for (final c in choices.entries)
          '<option value="${c.key}"${c.key == now ? ' selected' : ''}>${c.value}</option>'
      ].join()}</select>');
    }

    const yesNo = {'0': 'Nein', '1': 'Ja'};
    String option(int i) {
      final o = i < stored.length ? stored[i] : null;
      final option = row('option_$i', 'Option ${i + 1}', 'text', text('option[$i]', value('option[$i]', o?.text ?? '')));
      final limit = row('limit_$i', 'Obergrenze ${i + 1}', 'text', text('limit[$i]', value('limit[$i]', '${o?.limit ?? 0}')));
      return '$option$limit<input type="hidden" name="optionid[$i]" value="${value('optionid[$i]', '${o?.id ?? 0}')}">';
    }

    return '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="choice">'
        '<input type="hidden" name="_qf__mod_choice_mod_form" value="1">'
        // Empty for a new activity; submitting the form once makes it a 0 (PARAM_INT).
        '${[for (final k in ['coursemodule', 'instance']) '<input type="hidden" name="$k" value="${!neu ? _cmid : sent == null ? '' : 0}">'].join()}'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '${neu ? '<input type="hidden" name="section" value="0"><input type="hidden" name="add" value="choice">' : '<input type="hidden" name="update" value="$_cmid">'}'
        '${row('name', 'Name', 'text', text('name', value('name', neu ? '' : name)))}'
        '${row('visible', 'Sichtbarkeit', 'select', '<select name="visible"><option value="1">Anzeigen</option><option value="0" selected>Verbergen</option></select>')}'
        '${!neu && answers.isNotEmpty ? row('allowmultiple', 'Mehrfachauswahl', 'selectyesno', '<div class="form-control-static">Nein</div>') : select('allowmultiple', 'Mehrfachauswahl', yesNo)}'
        '${select('limitanswers', 'Antworten begrenzen', yesNo)}'
        '${select('showresults', 'Ergebnisse veröffentlichen', const {'0': 'Nie', '1': 'Nach der Antwort'})}'
        '${select('showunanswered', 'Spalte für Unbeantwortete', yesNo)}'
        '<input type="hidden" name="option_repeats" value="$slots">'
        '${[for (var i = 0; i < slots; i++) option(i)].join()}'
        '<input type="submit" name="option_add_fields" value="3 weitere Felder">'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs">'
        '<input type="submit" name="submitbutton" value="Speichern und anzeigen">'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }
}

late _ChoiceDoppel _doppel;
late SchreibPruefstand _stand;

Future<String> _read() async {
  _doppel.created = true;
  return _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
}

Map<String, Object?> _change(Object? options, [Map<String, Object?> more = const {}]) => {
      'ordner': 'cm-$_cmid',
      'einstellungen': {'antwortoptionen': ?options, ...more},
    };

Map<String, Object?> _create(Object? options) => {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'choice',
      'name': 'ZZ Neue Abstimmung',
      if (options != null) 'einstellungen': {'antwortoptionen': options},
    };

List<String> _texts() => [for (final o in _doppel.options) o.text];

void main() {
  setUp(() async {
    _doppel = _ChoiceDoppel();
    _stand = await SchreibPruefstand.starten(_doppel);
  });
  tearDown(() => _stand.stoppen());

  test('Lesen: Antwortoptionen als eine Einstellung mit Nummer, Text und Obergrenze', () async {
    _doppel.answers = {11: 3};
    await _read();
    final file = File('${_stand.arbeitsordner}/cm-$_cmid/einstellungen.json').readAsStringSync();
    final entry = (jsonDecode(file) as List).singleWhere((e) => e['schluessel'] == 'antwortoptionen') as Map;
    expect(entry['wert'], 'ZZ Rot · ZZ Blau');
    expect(entry['optionen'], [
      {'id': 11, 'text': 'ZZ Rot', 'obergrenze': 0},
      {'id': 12, 'text': 'ZZ Blau', 'obergrenze': 0},
    ]);
    expect(file, isNot(matches(RegExp('"option_|"limit_|optionid'))));
  });

  test('Anlegen: mit mehr Optionen als das Formular Felder hat, verborgen, ohne Wirkungshinweis', () async {
    final options = [for (var i = 1; i <= 7; i++) 'ZZ Option $i'];
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _create(options));
    expect(answer, allOf(contains('verified: true'), contains('verborgen'), isNot(contains('Wirkung:'))));
    expect(_texts(), options);
    expect(_doppel.saves, 1);
  });

  test('Anlegen ohne Antwortoption: abgelehnt, nichts gesendet', () async {
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _create(null));
    expect(answer, contains('antwortoptionen'));
    expect(_doppel.posts, isEmpty);
  });

  test('Ändern: umbenennen und ergänzen, jede Antwort bleibt bei ihrer Option', () async {
    _doppel.answers = {11: 3, 12: 1};
    await _read();
    final a = await _stand.mitFreigabe(
        'aendern',
        _change([
          {'id': 12, 'text': 'ZZ Dunkelblau'},
          'ZZ Grün',
          {'text': 'ZZ Gelb', 'obergrenze': 4},
        ], {'limitanswers': 'Ja'}),
        ja: true);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    final points = a.anfrage.punkte.join('\n');
    expect(points, contains('ZZ Rot · ZZ Blau → ZZ Rot · ZZ Dunkelblau · ZZ Grün · ZZ Gelb [max. 4]'));
    expect(points, allOf(contains('Ändert, was zur Wahl steht'), contains('je Option nur begrenzt viele')));
    expect('Wirkung: '.allMatches(points), hasLength(2));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_doppel.options.map((o) => '${o.id} ${o.text}'), ['11 ZZ Rot', '12 ZZ Dunkelblau', '21 ZZ Grün', '22 ZZ Gelb']);
    expect(_doppel.answers, {11: 3, 12: 1});
  });

  test('Ändern: Entfernen ohne Antworten fragt auf jeder Stufe, auch die erste Option', () async {
    await _read();
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final a = await _stand.mitFreigabe(
        'aendern',
        _change([
          {'id': 11, 'entfernen': true},
        ]),
        ja: true);
    expect(a.anfrage.ab, Bestaetigungen.keine);
    expect(a.anfrage.punkte.join('\n'), allOf(contains('Entfernt: ZZ Rot'), contains('Wirkung:')));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_texts(), ['ZZ Blau']);
  });

  for (final (name, entry) in [
    ('entfernen', {'id': 12, 'entfernen': true}),
    ('leeren', {'id': 12, 'text': ''}),
  ]) {
    test('Ändern: $name mit abgegebenen Antworten lehnt die App ab, ohne zu fragen', () async {
      _doppel.answers = {11: 3};
      await _read();
      final answer = await _stand.ohneFreigabe('aendern', _change([entry]));
      expect(answer, allOf(contains('abgestimmt'), contains('/course/modedit.php?update=$_cmid')));
      expect(_doppel.posts, isEmpty);
    });
  }

  test('Ändern: Antworten während der Freigabe zum Entfernen halten das Speichern auf', () async {
    await _read();
    final a = await _stand.mitFreigabe(
        'aendern',
        _change([
          {'id': 12, 'entfernen': true},
        ]),
        ja: true,
        waehrenddessen: () => _doppel.answers = {12: 1});
    expect(a.antwort, contains('abgestimmt'));
    expect(_doppel.saves, 0);
    expect(_texts(), ['ZZ Rot', 'ZZ Blau']);
  });

  test('Ändern: Texte mit Antworten zu tauschen vertauschte die Antworten: abgelehnt', () async {
    _doppel.answers = {11: 3};
    await _read();
    final answer = await _stand.ohneFreigabe(
        'aendern',
        _change([
          {'id': 11, 'text': 'ZZ Blau'},
          {'id': 12, 'text': 'ZZ Rot'},
        ]));
    expect(answer, contains('Reihenfolge'));
    expect(_doppel.posts, isEmpty);
  });

  test('Ändern: der alte Text einer umbenannten Option als neue Option deutete Antworten um: abgelehnt', () async {
    _doppel.answers = {12: 3};
    await _read();
    final answer = await _stand.ohneFreigabe(
        'aendern',
        _change([
          {'id': 12, 'text': 'ZZ Grün'},
          'ZZ Blau',
        ]));
    expect(answer, contains('Reihenfolge'));
    expect(_doppel.posts, isEmpty);
  });

  test('Ändern: „<title>" und „&" kommen als Text an, Moodle leert die Option nicht', () async {
    _doppel.answers = {12: 3};
    await _read();
    final a = await _stand.mitFreigabe(
        'aendern',
        _change([
          {'id': 12, 'text': '<title>'},
          'ZZ Tag & Nacht',
        ]),
        ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('ZZ Rot · <title> · ZZ Tag & Nacht'));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_texts(), ['ZZ Rot', '&lt;title&gt;', 'ZZ Tag &amp; Nacht']);
    expect(_doppel.answers, {12: 3});
  });

  test('Ändern: der Text einer Option mit HTML bleibt, wie er ist', () async {
    _doppel.options = [(id: 11, text: '<b>ZZ</b> Rot', limit: 0), (id: 12, text: 'ZZ Blau', limit: 0)];
    await _read();
    final answer = await _stand.ohneFreigabe('aendern', _change([{'id': 11, 'text': 'ZZ Rot'}]));
    expect(answer, contains('HTML'));
    final a = await _stand.mitFreigabe('aendern', _change(['ZZ Grün']), ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_texts(), ['<b>ZZ</b> Rot', 'ZZ Blau', 'ZZ Grün']);
  });

  for (final (name, value, part) in <(String, Object, String)>[
    ('unbekannte Nummer', [{'id': 99, 'text': 'ZZ x'}], '99'),
    ('neue Option mit vorhandenem Text', ['ZZ Rot'], 'gibt es schon'),
    ('letzte Option weg', [{'id': 11, 'entfernen': true}, {'id': 12, 'entfernen': true}], 'mindestens eine'),
    ('keine Liste', 'ZZ Rot', 'Liste'),
  ]) {
    test('Ändern: $name wird vor dem Schreiben gemeldet', () async {
      await _read();
      final answer = await _stand.ohneFreigabe('aendern', _change(value));
      expect(answer, contains(part));
      expect(_doppel.posts, isEmpty);
    });
  }

  test('Ändern: zwei Einstellungen mit derselben Folge nennen sie nur einmal', () async {
    await _read();
    final a = await _stand.mitFreigabe('aendern', _change(null, {'showresults': 'Nach der Antwort', 'showunanswered': 'Ja'}), ja: false);
    expect('Wirkung: '.allMatches(a.anfrage.punkte.join('\n')), hasLength(1));
  });

  test('Ändern: eingefrorene Mehrfachauswahl wird mit Grund abgelehnt', () async {
    _doppel.answers = {11: 1};
    await _read();
    final answer = await _stand.ohneFreigabe('aendern', _change(null, {'allowmultiple': 'Ja'}));
    expect(answer, contains('eingefroren'));
    expect(_doppel.posts, isEmpty);
  });
}
