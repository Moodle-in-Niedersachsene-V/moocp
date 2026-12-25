// Glossary as an activity (E50, #656) through MCP against a double that behaves
// like Moodle's form (mod_glossary/mod_form.php): the settings only. No
// glossary page is ever loaded, so no entry, name or comment reaches the app.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 40;

const _yesNo = {'0': 'Nein', '1': 'Ja'};
const _kind = {'1': 'Hauptglossar', '0': 'Nebenglossar'};
const _formats = {'dictionary': 'Einfach, Wörterbuch-Stil', 'fullwithauthor': 'Vollständig mit Autor'};

class _GlossaryDoppel extends MoodleDoppel {
  _GlossaryDoppel() {
    seiten['/course/modedit.php'] = (q) => _form(neu: q.containsKey('add'));
  }

  bool created = false;
  /// The course already has a main glossary, so Moodle freezes the choice.
  bool otherMainGlossary = false;
  int visible = 0;
  String name = 'ZZ Glossar';
  final values = {'mainglossary': '0', 'defaultapproval': '0', 'displayformat': 'dictionary', 'assessed': '0'};
  bool global = false;
  /// The completion rule: this many entries, 0 without the rule.
  int entries = 5;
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
            if (created)
              {'id': _cmid, 'module': 'glossary', 'name': name, 'visible': visible, 'indent': 0, 'sectionid': 1}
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
    created = true;
    name = f['name']!.last;
    visible = int.parse(f['visible']!.last);
    // glossary_update_instance: an unticked checkbox means not global.
    global = f.containsKey('globalglossary');
    // data_postprocessing: without its checkbox the rule is stored as 0.
    entries = f.containsKey('completionentriesenabled') ? int.parse(f['completionentries']!.last) : 0;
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
        '<input type="hidden" name="modulename" value="glossary">'
        '<input type="hidden" name="_qf__mod_glossary_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '${neu ? '<input type="hidden" name="section" value="0"><input type="hidden" name="add" value="glossary">' : '<input type="hidden" name="update" value="$_cmid">'}'
        '${row('name', 'Name', 'text', '<input type="text" name="name" value="${attr.convert(neu ? '' : name)}">')}'
        '${row('visible', 'Sichtbarkeit', 'select', '<select name="visible"><option value="1">Anzeigen</option><option value="0" selected>Verbergen</option></select>')}'
        '${row('globalglossary', 'Ist dieses Glossar global?', 'checkbox', '<input type="checkbox" name="globalglossary" value="1"${global ? ' checked' : ''}>')}'
        // A frozen select: the text and a hidden field, no control.
        '${otherMainGlossary ? row('mainglossary', 'Glossartyp', 'select', 'Nebenglossar<input type="hidden" name="mainglossary" value="0">') : select('mainglossary', 'Glossartyp', _kind, values['mainglossary']!)}'
        '${select('defaultapproval', 'Sofort freigeben', _yesNo, values['defaultapproval']!)}'
        '${select('displayformat', 'Anzeigeformat', _formats, values['displayformat']!)}'
        '${select('assessed', 'Bewertung', const {'0': 'Keine', '1': 'Mittelwert'}, values['assessed']!)}'
        // The grade item exists only with a rating, and with it its pass grade.
        '${row('gradepass', 'Bestehensgrenze', 'float', '<input type="text" name="gradepass" value="${values['assessed'] == '0' ? '' : '0,00'}">')}'
        // data_preprocessing: shows 1 when no number is stored.
        '${row('completionentriesgroup', 'Einträge erforderlich', 'group', '<label for="ce">Einträge anlegen:</label><input type="checkbox" id="ce" name="completionentriesenabled" value="1"${entries > 0 ? ' checked' : ''}><input type="text" name="completionentries" value="${entries > 0 ? entries : 1}">')}'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs">'
        '<input type="submit" name="submitbutton" value="Speichern und anzeigen">'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }
}

late _GlossaryDoppel _doppel;
late SchreibPruefstand _stand;

Future<String> _read() {
  _doppel.created = true;
  return _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
}

Map<String, Object?> _change(Map<String, Object?> settings) => {'ordner': 'cm-$_cmid', 'einstellungen': settings};

Map<String, Object?> _create([Map<String, Object?>? settings, bool visible = false]) => {
      'kurs': MoodleDoppel.kurs,
      'abschnitt_id': 1,
      'typ': 'glossary',
      'name': 'ZZ Neues Glossar',
      'einstellungen': ?settings,
      if (visible) 'sichtbar': true,
    };

void main() {
  setUp(() async {
    _doppel = _GlossaryDoppel();
    _stand = await SchreibPruefstand.starten(_doppel);
  });
  tearDown(() {
    expect(_doppel.paths.where((p) => p.startsWith('/mod/glossary/')), isEmpty,
        reason: 'weder Einträge noch Kommentare noch Berichte');
    return _stand.stoppen();
  });

  test('Lesen: nur das Einstellungsformular', () async {
    await _read();
    expect(_doppel.paths.where((p) => p.startsWith('/mod/')), isEmpty);
    expect(_doppel.paths, contains('/course/modedit.php'));
  });

  test('Anlegen: verborgen, mit Rückleseprobe', () async {
    final answer = await _stand.ohneFreigabe('aktivitaet_anlegen', _create());
    expect(answer, allOf(contains('verified: true'), contains('verborgen')));
    expect(_doppel.posts.single['visible'], ['0']);
  });

  test('Anlegen sichtbar als Hauptglossar: Freigabe, Rückleseprobe', () async {
    final a = await _stand.mitFreigabe('aktivitaet_anlegen', _create({'mainglossary': 'Hauptglossar'}, true), ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('mainglossary'));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_doppel.values['mainglossary'], '1');
  });

  test('Ändern „Sofort freigeben“: die Freigabe sagt, dass wartende Einträge sichtbar werden', () async {
    await _read();
    final a = await _stand.mitFreigabe('aendern', _change({'defaultapproval': 'Ja'}), ja: true);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.anfrage.punkte.join('\n'),
        allOf(contains('alle wartenden Einträge frei'), isNot(contains('nicht geprüft'))));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
  });

  test('Ändern: global ein- und wieder ausschalten', () async {
    await _read();
    final a = await _stand.mitFreigabe('aendern', _change({'globalglossary': 'ja'}), ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('in anderen Kursen der Website'));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_doppel.global, isTrue);
    await _read();
    final b = await _stand.mitFreigabe('aendern', _change({'globalglossary': 'nein'}), ja: true);
    expect(b.antwort, contains('verified: true'), reason: b.antwort);
    expect(_doppel.global, isFalse);
  });

  test('Ändern: Anzeigeformat mit Hinweis auf die Namen', () async {
    await _read();
    final a = await _stand.mitFreigabe('aendern', _change({'displayformat': 'Vollständig mit Autor'}), ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('mit den Namen der Verfasser'));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
  });

  test('Ändern: Bewertung einschalten, Moodle ergänzt die Bestehensgrenze', () async {
    await _read();
    final a = await _stand.mitFreigabe('aendern', _change({'assessed': 'Mittelwert'}), ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('Ändert, wie Einträge bewertet werden'));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
  });

  test('Ändern: Abschluss nach Einträgen, die Zahl ohne Beschriftung heißt wie ihr Feld', () async {
    _doppel.entries = 0;
    await _read();
    final a = await _stand.mitFreigabe(
        'aendern',
        _change({
          'completionentriesgroup': {'Einträge anlegen:': 'ja', 'completionentries': '5'}
        }),
        ja: true);
    expect(a.antwort, allOf(contains('verified: true'), contains('completionentries: 1')), reason: a.antwort);
    expect(_doppel.entries, 5);
    await _read();
    final b = await _stand.mitFreigabe(
        'aendern',
        _change({
          'completionentriesgroup': {'Einträge anlegen:': 'nein'}
        }),
        ja: true);
    expect(b.antwort, contains('verified: true'), reason: b.antwort);
    expect(_doppel.entries, 0);
  });

  test('Gibt es schon ein Hauptglossar, wird kein zweites gesetzt', () async {
    _doppel.otherMainGlossary = true;
    await _read();
    final answer = await _stand.ohneFreigabe('aendern', _change({'mainglossary': 'Hauptglossar'}));
    expect(answer, contains('mainglossary'));
    expect(_doppel.posts, isEmpty);
  });
}
