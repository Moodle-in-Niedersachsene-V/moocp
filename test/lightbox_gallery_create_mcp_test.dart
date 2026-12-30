import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/read_back_tampering.dart';
import 'hilfen/schreib_pruefstand.dart';

const _editPath = '/course/modedit.php';
const _cmid = 104;
const _description = '<p>Vergleiche die Musteraufbauten.</p>';
const _creation = {
  'kurs': MoodleDoppel.kurs,
  'abschnitt_id': 1,
  'typ': 'lightboxgallery',
  'name': 'ZZ Musteraufbauten',
  'ordner': 'entwurf',
  'einstellungen': {'perpage': '25', 'sortby': '2'},
};

class _GalleryDouble extends MoodleDoppel {
  _GalleryDouble({this.rssAvailable = true, this.commentsFrozen = false}) : super(basispfad: '/schule') {
    seiten[_editPath] = (query) =>
        '<form class="mform" method="post" action="$basis$_editPath">'
        '${_hidden('sesskey', MoodleDoppel.sesskey)}${_hidden('modulename', 'lightboxgallery')}'
        '${_hidden('_qf__mod_lightboxgallery_mod_form', '1')}${_hidden('course', '${MoodleDoppel.kurs}')}'
        '${_hidden('add', 'lightboxgallery')}${_hidden('section', query['section']!)}'
        '<input type="text" name="name"><select name="visible">'
        '<option value="1">Anzeigen</option><option value="0">Verbergen</option></select>'
        '${_galleryFields()}</form>';
    modeditZusatz[_cmid] = _galleryFields;
    formulare[_editPath] = SeitenFormular((_, fields) {
      saved = fields.map((name, values) => MapEntry(name, values.last));
      aktivitaet(_cmid, 'lightboxgallery', saved['name']!, sichtbar: saved['visible'] != '0');
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
  }

  final bool rssAvailable;
  final bool commentsFrozen;
  Map<String, String> saved = {};

  String _hidden(String name, String value) => '<input type="hidden" name="$name" value="$value">';

  String _select(String name, String label, Map<String, String> options, String fallback) =>
      '<div class="fitem row" id="fitem_id_$name"><label>$label</label>'
      '<div class="felement" data-fieldtype="select"><select name="$name">'
      '${options.entries.map((e) => '<option value="${e.key}"'
          '${(saved[name] ?? fallback) == e.key ? ' selected' : ''}>${e.value}</option>').join()}'
      '</select></div></div>';

  String _galleryFields() {
    const yesNo = {'0': 'Nein', '1': 'Ja'};
    final description = const HtmlEscape().convert(saved['introeditor[text]'] ?? '');
    return '<textarea name="introeditor[text]">$description</textarea>'
        '${_hidden('introeditor[format]', '1')}${_hidden('introeditor[itemid]', '9')}'
        '${_select('perpage', 'Bilder pro Seite', {'10': '10', '25': '25'}, '10')}'
        '${_select('sortby', 'Sortierung', {'0': 'Dateiname', '2': 'Natürlich'}, '0')}'
        '${commentsFrozen ? _hidden('comments', '1') : _select('comments', 'Kommentare', yesNo, '1')}'
        '${_select('ispublic', 'Öffentlicher Zugriff', yesNo, '1')}'
        '${rssAvailable ? _select('rss', 'RSS', yesNo, '1') : '<div id="fitem_id_rssdisabled">RSS deaktiviert</div>'}';
  }
}

void _writeDescription(SchreibPruefstand app) {
  File('${app.arbeitsordner}/entwurf/introeditor.html')
    ..createSync(recursive: true)
    ..writeAsStringSync(_description);
}

void main() {
  test('creating a hidden gallery reads back its description, display and interaction settings', () async {
    await expectEveryWrittenFieldRead(
      moodle: _GalleryDouble.new,
      form: (_) => '$_editPath?add=lightboxgallery&type=&course=${MoodleDoppel.kurs}&section=1&return=0&sr=0',
      prepare: (app, _) async => _writeDescription(app),
      write: (app, moodle) async {
        final answer = await app.ohneFreigabe('aktivitaet_anlegen', _creation);
        expect(moodle.schreibversuche, hasLength(1), reason: answer);
        if (answer.contains('verified: true')) {
          expect(moodle.saved, containsPair('introeditor[text]', _description));
          expect(moodle.saved, containsPair('perpage', '25'));
          expect(moodle.saved, containsPair('sortby', '2'));
          for (final field in ['visible', 'comments', 'ispublic', 'rss']) {
            expect(moodle.saved, containsPair(field, '0'));
          }
        }
        return answer;
      },
    );
  });

  test('approval lists only the interaction switches the native form offers', () async {
    final moodle = _GalleryDouble(rssAvailable: false);
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.alle);
    addTearDown(app.stoppen);
    _writeDescription(app);

    final result = await app.mitFreigabe('aktivitaet_anlegen', _creation, ja: true);

    expect(result.anfrage.punkte, containsAll(['Kommentare: Nein', 'Öffentlicher Zugriff: Nein']));
    expect(result.anfrage.punkte, isNot(contains('RSS: Nein')));
    expect(result.antwort, contains('verified: true'));
    expect(moodle.saved, isNot(contains('rss')));
  });

  test('refuses creation when Moodle freezes comments on', () async {
    final moodle = _GalleryDouble(commentsFrozen: true);
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.alle);
    addTearDown(app.stoppen);
    _writeDescription(app);

    final answer = await app.ohneFreigabe('aktivitaet_anlegen', _creation);

    expect(answer, contains('Kommentare lässt sich im Formular nicht ausschalten'));
    expect(moodle.schreibversuche, isEmpty);
  });

  test('stays individually hidden inside a hidden section (#875)', () async {
    final moodle = _GalleryDouble()..abschnittSichtbar = false;
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.mittel);
    addTearDown(app.stoppen);
    _writeDescription(app);

    final answer = await app.ohneFreigabe('aktivitaet_anlegen', _creation);

    expect(moodle.saved['visible'], '0', reason: answer);
    expect(answer, contains('verified: true'));
  });

  test('refuses visible creation, interaction overrides and file uploads before writing', () async {
    final moodle = _GalleryDouble();
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.alle);
    addTearDown(app.stoppen);
    _writeDescription(app);

    final visible = await app.ohneFreigabe('aktivitaet_anlegen', {..._creation, 'sichtbar': true});
    expect(visible, contains('nur verborgen'));
    final comments = await app.ohneFreigabe('aktivitaet_anlegen', {
      ..._creation, 'einstellungen': {'comments': '1'},
    });
    expect(comments, contains('schaltet die App Kommentare'));
    File('${app.arbeitsordner}/entwurf/bereiche/gallery_images/muster.png').createSync(recursive: true);
    final upload = await app.ohneFreigabe('aktivitaet_anlegen', _creation);
    expect(upload, contains('galerie_aendern'));
    expect(moodle.schreibversuche, isEmpty);
  });
}
