// skript_einbauen and the script templates of plugins (E51): template check,
// values and insertion against the Moodle double.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/script_image.dart';
import 'package:moocp/plugin/beschreibung.dart';
import 'package:moocp/plugin/entscheidung.dart';
import 'package:moocp/plugin/plugins.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _seiteCmid = 101;
const _seiteName = 'ZZ Textseite';
const _sammlungCmid = 201;
const _frageStartId = 301;
const _alterText = '<p>ZZ alter Text</p>';

// Invented, with the pitfalls of real widgets: markup as text inside the script
// and a template literal with styles.
const _template = '''<script id="zz-chat" data-titel="{{titel}}" data-link="{{link}}">
var s = document.getElementById('zz-chat');
var css = `#zz{width:90px}`;
document.body.insertAdjacentHTML('beforeend', '<iframe title="x" src="' + s.dataset.link + '"></iframe>');
</script>''';

Map<String, Object?> _json({
  String template = _template,
  List<Map<String, Object?>>? placeholders,
  List<String> servers = const ['chat.example.org'],
}) => {
  'shortName': 'zz',
  'name': 'ZZ Plugin',
  'version': '1.0.0',
  'apiVersion': 3,
  'program': 'zz.exe',
  'publisher': 'Erika Mustermann',
  'scriptTemplates': [
    {
      'id': 'chat',
      'name': 'ZZ Chat',
      'description': 'Blendet einen Chat ein.',
      'servers': servers,
      'placeholders':
          placeholders ??
          [
            {'name': 'titel', 'type': 'text'},
            {'name': 'link', 'type': 'url'},
          ],
      'template': template,
    },
  ],
};

PluginBeschreibung _plugin({String template = _template}) => PluginBeschreibung.ausJson(_json(template: template));

class _AendernDoppel extends MoodleDoppel {
  String seiteName = _seiteName;
  String seiteHtml = _alterText;

  final List<({int id, String name, String html})> frageVersionen = [
    (id: _frageStartId, name: 'ZZ Frage', html: _alterText),
  ];
  int _naechsteFrageId = _frageStartId + 1;

  _AendernDoppel() {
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
          '<question type="shortanswer"><name><text>${const HtmlEscape().convert(neueste.name)}</text></name>'
          '<questiontext format="html"><text><![CDATA[${neueste.html}]]></text></questiontext>'
          '<idnumber>zz-1</idnumber></question>\n</quiz>';
    };
    seiten['/question/bank/exporttoxml/exportone.php'] = (q) {
      final id = int.parse(q['id']!);
      final v = frageVersionen.firstWhere((x) => x.id == id);
      return '<?xml version="1.0" encoding="UTF-8"?>\n<quiz>\n'
          '<!-- question: ${v.id}  -->\n'
          '<question type="shortanswer"><name><text>${const HtmlEscape().convert(v.name)}</text></name>'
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
          '<input type="hidden" name="qtype" value="shortanswer">'
          '<input type="hidden" name="category" value="1,55">'
          '<input type="hidden" name="_qf__qtype_shortanswer_edit_form" value="1">'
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

const _values = {'titel': 'Lern "Assistent" <1>', 'link': 'https://chat.example.org/d?a=1&code=ZZ'};

void main() {
  group('template check', _checks);
  test('a consent that did not cover the template asks again', () {
    final description = _plugin();
    final entry = PluginEintrag(ordner: 'zz', pfad: '/zz', beschreibung: description, pruefsumme: 'ab');
    PluginZustand state(PluginRechte? rights) => Plugins(
      Einstellungen(
        plugins: {
          'zz': PluginEntscheidung(version: '1.0.0', pruefsumme: 'ab', zugestimmt: true, rechte: rights),
        },
      ),
      Protokoll(),
      [entry],
    ).stand(entry).zustand;
    expect(state(null), PluginZustand.offen);
    expect(state(PluginRechte.ausBeschreibung(description)), PluginZustand.zugestimmt);
  });
  group('insertion', () {
    setUp(() async {
      _doppel = _AendernDoppel();
      final template = _plugin().scriptTemplates.single;
      _stand = await SchreibPruefstand.starten(
        _doppel,
        scriptOffers: (_) => [(plugin: 'zz', pluginName: 'ZZ Plugin', template: template)],
      );
    });
    tearDown(() => _stand.stoppen());
    _insertion();
  });
  group('image placeholder', _imageInsertion);
}

void _checks() {
  for (final (name, template, reason) in [
    ('in script code', '<script data-a="{{titel}}{{link}}">var x = {{titel}};</script>', 'außerhalb eines Attributwerts'),
    ('without quotes', '<div data-a={{titel}} data-b="{{link}}"></div>', 'außerhalb eines Attributwerts'),
    ('in a comment', '<div data-a="{{titel}}" data-b="{{link}}"></div><!-- {{titel}} -->', 'außerhalb'),
    ('in an event attribute', '<div onclick="{{titel}}" data-b="{{link}}"></div>', 'mit Code'),
    ('as script address', '<script src="{{link}}" data-a="{{titel}}"></script>', 'Adresse'),
    ('text as address', '<a href="{{titel}}" data-b="{{link}}">x</a>', 'Adresse'),
    ('unknown', '<div data-a="{{titel}}{{link}}{{x}}"></div>', 'nicht angegeben'),
  ]) {
    test('placeholder $name: plugin does not load', () {
      expect(
        () => _plugin(template: template),
        throwsA(isA<PluginFehler>().having((e) => e.grund, 'grund', contains(reason))),
      );
    });
  }

  for (final (name, template) in [
    ('in src attribute', '<img src="{{avatar}}" data-t="{{titel}}" data-l="{{link}}">'),
    ('prefixed in data attribute', '<script data-avatar="x-{{avatar}}" data-t="{{titel}}" data-l="{{link}}"></script>'),
  ]) {
    test('image placeholder $name: plugin does not load', () {
      expect(
        () => PluginBeschreibung.ausJson(_json(
          template: template,
          placeholders: [
            {'name': 'titel', 'type': 'text'},
            {'name': 'link', 'type': 'url'},
            {'name': 'avatar', 'type': 'image', 'optional': true},
          ],
        )),
        throwsA(isA<PluginFehler>().having((e) => e.grund, 'grund', contains('data-Attribut'))),
      );
    });
  }

  test('values are escaped', () {
    final block = _plugin().scriptTemplates.single.render('zz', _values);
    expect(block, startsWith('<!-- moocp-skript zz/chat -->'));
    expect(block, contains('data-titel="Lern &quot;Assistent&quot; &lt;1&gt;"'));
    expect(block, contains('data-link="https://chat.example.org/d?a=1&amp;code=ZZ"'));
  });

  for (final link in [
    'http://chat.example.org/',
    'https://evil.example/',
    'https://chat.example.org.evil.example/',
    'https://u@chat.example.org/',
    'javascript:alert(1)',
  ]) {
    test('address rejected: $link', () {
      expect(
        () => _plugin().scriptTemplates.single.render('zz', {'titel': 'x', 'link': link}),
        throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', allOf(contains('https'), isNot(contains('evil'))))),
      );
    });
  }

  test('missing and unknown values abort', () {
    final t = _plugin().scriptTemplates.single;
    expect(() => t.render('zz', {'link': _values['link']}), throwsA(isA<MoodleFehler>()));
    expect(() => t.render('zz', {..._values, 'x': '1'}), throwsA(isA<MoodleFehler>()));
  });

  test('a changed template is a new right on update', () {
    final before = PluginRechte.ausBeschreibung(_plugin());
    final after = PluginRechte.ausBeschreibung(_plugin(template: '$_template\n<!-- 2 -->'));
    expect(before.vergleichenMit(before), PluginRechteVergleich.unveraendert);
    expect(before.vergleichenMit(after), PluginRechteVergleich.erweitert);
    expect(PluginRechte.ausJson(jsonDecode(jsonEncode(before.toJson())))!.scriptTemplates, before.scriptTemplates);
  });
}

void _insertion() {
  Map<String, Object?> args([Map<String, Object?> values = _values]) =>
      {'cmid': _seiteCmid, 'vorlage': 'zz/chat', 'werte': values};

  test('approval by level, summary instead of code, no code warning; notice in answer, app and log', () async {
    final a = await _stand.mitFreigabe('skript_einbauen', args(), ja: true);
    expect(a.anfrage.codewarnung, isNull);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    final comparison = a.anfrage.vergleich.map((z) => z.text).join('\n');
    expect(comparison, contains('[Skript „ZZ Chat“'));
    expect(comparison, isNot(contains('insertAdjacentHTML')));
    expect(a.antwort, contains('verified: true'));
    expect(a.antwort, contains('Skript gesetzt: Plugin „ZZ Plugin“'));
    expect(a.antwort, contains('chat.example.org'));
    expect(_doppel.seiteHtml, contains('insertAdjacentHTML'));
    expect(_doppel.seiteHtml, endsWith(_alterText));
    expect(_stand.protokoll.hinweise.single, contains('„$_seiteName“'));
    expect(_stand.zeilen(Art.schreiben), contains(contains('Skript gesetzt')));
  });

  test('level none: no question, with notice; inserting again replaces the block', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    await _stand.ohneFreigabe('skript_einbauen', args());
    final antwort = await _stand.ohneFreigabe('skript_einbauen', args({..._values, 'titel': 'Neu'}));
    expect(antwort, contains('verified: true'));
    expect('<!-- moocp-skript'.allMatches(_doppel.seiteHtml), hasLength(1));
    expect(_doppel.seiteHtml, contains('data-titel="Neu"'));
    expect(_stand.protokoll.hinweise, hasLength(2));
  });

  test('afterwards aendern changes the text but not the values of the script', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    await _stand.ohneFreigabe('skript_einbauen', args());
    final gelesen = await _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _seiteCmid});
    final ordner = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(gelesen)![1]!;
    final datei = File('$ordner/page.html');
    final inhalt = datei.readAsStringSync();
    datei.writeAsStringSync(inhalt.replaceAll('chat.example.org/d', 'evil.example/d'));
    expect(await _stand.ohneFreigabe('aendern', {'ordner': ordner}), contains('<script'));
    expect(_doppel.seiteHtml, isNot(contains('evil')));
    datei.writeAsStringSync('$inhalt<p>ZZ dazu</p>');
    expect(await _stand.ohneFreigabe('aendern', {'ordner': ordner}), contains('verified: true'));
  });

  test('unknown template and wrong address: nothing written', () async {
    final a = await _stand.ohneFreigabe('skript_einbauen', {'cmid': _seiteCmid, 'vorlage': 'zz/nein'});
    expect(a, contains('zz/chat'));
    final b = await _stand.ohneFreigabe('skript_einbauen', args({..._values, 'link': 'https://evil.example/'}));
    expect(b, contains('https-Adresse'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.protokoll.hinweise, isEmpty);
  });

  test('declined approval: nothing written, no notice', () async {
    final a = await _stand.mitFreigabe('skript_einbauen', args(), ja: false);
    expect(a.antwort, contains(abgelehnt));
    expect(a.antwort, isNot(contains('Skript gesetzt')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.protokoll.hinweise, isEmpty);
  });

  test('no answer when saving: the notice says it is not checked', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.ohneFreigabe('skript_einbauen', args());
    expect(a, contains('möglicherweise gesetzt'));
    expect(_stand.protokoll.hinweise.single, startsWith('Skript möglicherweise gesetzt'));
  });

  test('a quote in a value cannot smuggle in a second attribute', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    // The new attribute sorts right after data-titel: the case in which the
    // unescaped text of both versions would be the same.
    await _stand.ohneFreigabe('skript_einbauen', args({..._values, 'titel': 'x" e="y'}));
    final read = await _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _seiteCmid});
    final folder = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
    final file = File('$folder/page.html');
    const one = 'data-titel="x&quot; e=&quot;y"';
    expect(file.readAsStringSync(), contains(one));
    // The same text as two real attributes.
    file.writeAsStringSync(file.readAsStringSync().replaceAll(one, 'data-titel="x" e="y"'));
    expect(await _stand.ohneFreigabe('aendern', {'ordner': folder}), contains('<script'));
    expect(_doppel.seiteHtml, isNot(contains(' e="y"')));
  });

  test('instance rejects the form (403): said so, no notice', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    _doppel.ablehnenAb = 1;
    _doppel.ablehnenSeitenStatus = 403;
    final a = await _stand.ohneFreigabe('skript_einbauen', args());
    expect(a, contains('HTTP 403'));
    expect(a, contains('umgeht diesen Filter nicht'));
    expect(_stand.protokoll.hinweise, isEmpty);
    expect(_doppel.seiteHtml, _alterText);
  });
}

const _imageTemplate = '''<script id="zz-chat" data-titel="{{titel}}" data-link="{{link}}" data-avatar="{{avatar}}">
var s = document.getElementById('zz-chat');
</script>''';

Future<Uint8List> _pngBytes(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF0F6CBF),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

void _imageInsertion() {
  late _AendernDoppel doppel;
  late SchreibPruefstand stand;

  Future<void> start({bool optional = true}) async {
    doppel = _AendernDoppel();
    final template = PluginBeschreibung.ausJson(_json(
      template: _imageTemplate,
      placeholders: [
        {'name': 'titel', 'type': 'text'},
        {'name': 'link', 'type': 'url'},
        {'name': 'avatar', 'type': 'image', 'optional': optional},
      ],
    )).scriptTemplates.single;
    stand = await SchreibPruefstand.starten(
      doppel,
      scriptOffers: (_) => [(plugin: 'zz', pluginName: 'ZZ Plugin', template: template)],
    );
    Directory(stand.arbeitsordner).createSync(recursive: true);
  }

  tearDown(() => stand.stoppen());

  test('image from work folder is scaled proportionally, embedded as data URI, and editable around it', () async {
    await start();
    final file = File('${stand.arbeitsordner}/avatar.png');
    await file.writeAsBytes(await _pngBytes(400, 200));

    final a = await stand.mitFreigabe(
      'skript_einbauen',
      {'cmid': _seiteCmid, 'vorlage': 'zz/chat', 'werte': {..._values, 'avatar': 'avatar.png'}},
      ja: true,
    );
    expect(a.antwort, contains('verified: true'));
    final comparison = a.anfrage.vergleich.map((z) => z.text).join('\n');
    expect(comparison, contains('avatar = avatar.png'));
    expect(comparison, isNot(contains('data:image/png;base64,')));

    final match = RegExp(r'data-avatar="(data:image/png;base64,([A-Za-z0-9+/=]+))"').firstMatch(doppel.seiteHtml);
    expect(match, isNotNull);
    final embedded = base64Decode(match!.group(2)!);
    expect(embedded.length, lessThanOrEqualTo(scriptImageMaxBytes));
    final buffer = await ui.ImmutableBuffer.fromUint8List(embedded);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    expect(descriptor.width, scriptImageMaxSide);
    expect(descriptor.height, 96);
    descriptor.dispose();
    buffer.dispose();

    // Subsequent aktivitaet_lesen + aendern on text outside the script block works without code warning.
    stand.freigaben.stufe = Bestaetigungen.keine;
    final read = await stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _seiteCmid});
    final folder = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
    final page = File('$folder/page.html');
    page.writeAsStringSync('${page.readAsStringSync()}<p>ZZ danach</p>');
    expect(await stand.ohneFreigabe('aendern', {'ordner': folder}), contains('verified: true'));
  });

  test('optional image omitted or empty leaves empty attribute for fallback', () async {
    await start(optional: true);
    stand.freigaben.stufe = Bestaetigungen.keine;
    final a = await stand.ohneFreigabe('skript_einbauen', {'cmid': _seiteCmid, 'vorlage': 'zz/chat', 'werte': _values});
    expect(a, contains('verified: true'));
    expect(doppel.seiteHtml, contains('data-avatar=""'));
  });

  test('required image missing, outside work folder or non-image (SVG) is rejected before writing', () async {
    await start(optional: false);
    stand.freigaben.stufe = Bestaetigungen.keine;

    final missing = await stand.ohneFreigabe(
      'skript_einbauen',
      {'cmid': _seiteCmid, 'vorlage': 'zz/chat', 'werte': _values},
    );
    expect(missing, contains('werte.avatar fehlt'));

    final outside = await stand.ohneFreigabe(
      'skript_einbauen',
      {'cmid': _seiteCmid, 'vorlage': 'zz/chat', 'werte': {..._values, 'avatar': '../aussen.png'}},
    );
    expect(outside, contains('Gesperrt'));

    final fake = File('${stand.arbeitsordner}/fake.png');
    fake.writeAsStringSync('<svg onload="alert(1)"></svg>');
    final svg = await stand.ohneFreigabe(
      'skript_einbauen',
      {'cmid': _seiteCmid, 'vorlage': 'zz/chat', 'werte': {..._values, 'avatar': 'fake.png'}},
    );
    expect(svg, contains('kein JPEG, PNG oder WebP'));

    expect(doppel.schreibversuche, isEmpty);
  });
}
