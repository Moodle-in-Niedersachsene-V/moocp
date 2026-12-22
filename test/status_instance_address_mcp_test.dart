// `status` over MCP against the Moodle double, on the root and under a base
// path (#561): the line "Moodle:" names the whole instance address, and a link
// to an activity built from it, as the skills tell the model, is read as a
// reference to that activity. The skill texts must use that pattern.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _pageCmid = 101;
const _pageName = 'ZZ Textseite';
const _targetCmid = 102;
const _targetName = 'ZZ Infoblatt';
const _targetPath = '/mod/page/view.php?id=$_targetCmid';

/// The pattern the skills give for a link to an activity.
const _skillPattern = '<Instanzadresse aus status>/mod/<typ>/view.php?id=<cmid>';

/// The sources of the shared skill text and the files build.py writes from them.
const _skillSources = ['skills/gemeinsam/html.md', 'skills/gemeinsam/html-kurz.md'];
const _skillCopies = [
  'skills/moodle/references/html.md',
  'skills/moodle-fragen/references/html.md',
  'skills/lernsituation/references/html.md',
  'skills/moodle/SKILL.md',
  'skills/moodle-fragen/SKILL.md',
  'skills/lernsituation/SKILL.md',
];

/// A course with a page and a second page to link to.
class _PageDouble extends MoodleDoppel {
  String pageHtml = '<p>ZZ Text</p>';

  _PageDouble({super.basispfad}) {
    seiten['/course/modedit.php'] = (q) => _pageForm(int.parse(q['update']!));
    formulare['/course/modedit.php'] = SeitenFormular(
      (_, f) => pageHtml = f['page[text]']!.single,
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
            {'id': 1, 'number': 1, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [_pageCmid, _targetCmid]}
          ],
          'cm': [
            {'id': _pageCmid, 'module': 'page', 'name': _pageName, 'visible': 1, 'sectionid': 1},
            {'id': _targetCmid, 'module': 'page', 'name': _targetName, 'visible': 1, 'sectionid': 1},
          ],
        });
  }

  String _pageForm(int cmid) => '<form class="mform" method="post" action="$basis/course/modedit.php">'
      '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
      '<input type="hidden" name="modulename" value="page">'
      '<input type="hidden" name="_qf__mod_page_mod_form" value="1">'
      '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
      '<input type="hidden" name="update" value="$cmid">'
      '<div class="fitem row"><label class="col-form-label">Name</label>'
      '<div class="felement" data-fieldtype="text"><input type="text" name="name" value="$_pageName"></div></div>'
      '<div class="fitem row"><label class="col-form-label">Seiteninhalt</label>'
      '<div class="felement" data-fieldtype="editor">'
      '<textarea name="page[text]">${const HtmlEscape().convert(pageHtml)}</textarea>'
      '<input type="hidden" name="page[itemid]" value="777">'
      '</div></div>'
      '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>';
}

late _PageDouble _double;
late SchreibPruefstand _bench;

String _link(String href) => '<p><a href="$href">$_targetName</a></p>';

Future<String> _readPage() => _bench.ohneFreigabe('aktivitaet_lesen', {'cmid': _pageCmid});

void main() {
  for (final basePath in basispfade) {
    group(unterBasispfad(basePath), () {
      setUp(() async {
        _double = _PageDouble(basispfad: basePath);
        _bench = await SchreibPruefstand.starten(_double);
      });
      tearDown(() => _bench.stoppen());

      test('status names the full instance address', () async {
        final status = await _bench.ohneFreigabe('status', {});
        expect(status, contains('Moodle: ${_double.basis}\n'));
      });

      test('a link built from the status line is read as a reference to the activity', () async {
        final status = await _bench.ohneFreigabe('status', {});
        final address = RegExp(r'^Moodle: (.+)$', multiLine: true).firstMatch(status)![1]!;
        // As the skills say: <Instanzadresse aus status>/mod/<typ>/view.php?id=<cmid>.
        _double.pageHtml = _link('$address$_targetPath');
        expect(await _readPage(), contains('aktivitaet „$_targetName" → cm $_targetCmid'));
      });

      // On the root this address is the instance address itself.
      if (basePath.isNotEmpty) {
        // Records what the app does today (#561): it does not check links when
        // writing, and reads this one back as a foreign address.
        test('a link without the base path is written unchanged and read back as extern', () async {
          final withoutBasePath = '${_double.basis.origin}$_targetPath';
          final read = await _readPage();
          final folder = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(read)![1]!;
          File('$folder/page.html').writeAsStringSync(_link(withoutBasePath));

          final a = await _bench.mitFreigabe('aendern', {'ordner': folder}, ja: true);
          expect(a.antwort, contains('verified: true'));
          expect(_double.pageHtml, _link(withoutBasePath));
          expect(await _readPage(), contains('extern „$_targetName" → $withoutBasePath'));
        });
      }
    });
  }

  group('skill text', () {
    void expectPattern(String path) {
      final text = File(path).readAsStringSync();
      expect(text, contains(_skillPattern), reason: path);
      expect(text, isNot(contains('<Moodle aus status>')), reason: path);
      expect(text, isNot(contains('https://<')), reason: path);
    }

    test('shared skill text builds activity links from the instance address in status', () {
      for (final path in _skillSources) {
        expectPattern(path);
      }
    });

    test('generated skill copies carry the same activity link pattern', () {
      for (final path in _skillCopies) {
        expectPattern(path);
      }
    });
  });
}
