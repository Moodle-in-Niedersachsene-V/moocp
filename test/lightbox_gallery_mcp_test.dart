// MCP tests for Lightbox Gallery image management (galerie_lesen, galerie_aendern, #862).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/lightbox_gallery_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

File _writeImage(SchreibPruefstand app, String relativePath, List<int> bytes) {
  final file = File('${app.arbeitsordner}/$relativePath')
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);
  return file;
}

void main() {
  test('galerie_lesen reports view-only mode, sortby, and images when comments are off', () async {
    final moodle = LightboxGalleryDoppel();
    final app = await SchreibPruefstand.starten(moodle);
    addTearDown(app.stoppen);

    final answer = await app.ohneFreigabe('galerie_lesen', {'cmid': galleryCmid});

    expect(answer, contains('Reiner Betrachtungsmodus: ja'));
    expect(answer, contains('Sortierung (sortby): Dateiname (0)'));
    expect(answer, contains('alpha.png — Beschriftung: „ZZ Erstes Bild“'));
    expect(answer, contains('beta.png — Beschriftung: „ZZ Zweites Bild“'));
    expect(moodle.viewRequests, 1);
  });

  test('galerie_lesen blocks view.php when comments are enabled (A1)', () async {
    final moodle = LightboxGalleryDoppel(comments: '1');
    final app = await SchreibPruefstand.starten(moodle);
    addTearDown(app.stoppen);

    final answer = await app.ohneFreigabe('galerie_lesen', {'cmid': galleryCmid});

    expect(answer, contains('Reiner Betrachtungsmodus: nein'));
    expect(answer, contains('Bildliste gesperrt'));
    expect(moodle.viewRequests, 0);
  });

  test('galerie_aendern can switch on view-only mode without loading view.php when comments are on', () async {
    final moodle = LightboxGalleryDoppel(comments: '1', isPublic: '1', rss: '1');
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(app.stoppen);

    final answer = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'betrachtungsmodus'}],
    });

    expect(answer, contains('verified: true'));
    expect(answer, contains('Reiner Betrachtungsmodus: ja'));
    expect(moodle.comments, '0');
    expect(moodle.isPublic, '0');
    expect(moodle.rss, '0');
    expect(moodle.viewRequests, 0);
  });

  test('hinzufuegen uploads an image from the working folder, sets caption, and verifies bytes', () async {
    final moodle = LightboxGalleryDoppel();
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(app.stoppen);
    const bytes = [137, 80, 78, 71, 9, 8, 7];
    _writeImage(app, 'bilder/gamma.png', bytes);

    final answer = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [
        {'art': 'hinzufuegen', 'datei': 'bilder/gamma.png', 'beschriftung': 'ZZ Drittes Bild'},
      ],
    });

    expect(answer, contains('verified: true'));
    expect(moodle.image('gamma.png').bytes, bytes);
    expect(moodle.image('gamma.png').caption, 'ZZ Drittes Bild');
  });

  test('hinzufuegen refuses duplicate filenames, ZIP files, and files outside the working folder', () async {
    final moodle = LightboxGalleryDoppel();
    final app = await SchreibPruefstand.starten(moodle);
    addTearDown(app.stoppen);
    _writeImage(app, 'alpha.png', const [1, 2, 3]);
    _writeImage(app, 'archiv.zip', const [80, 75, 3, 4]);

    final dup = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'hinzufuegen', 'datei': 'alpha.png'}],
    });
    expect(dup, contains('still überspringen'));

    final zip = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'hinzufuegen', 'datei': 'archiv.zip'}],
    });
    expect(zip, contains('ZIP-Archive'));

    final outsideDir = Directory.systemTemp.createTempSync('zz-gallery-out-');
    addTearDown(() => outsideDir.deleteSync(recursive: true));
    final outsideFile = File('${outsideDir.path}/fremd.png')..writeAsBytesSync(const [1, 2, 3]);
    Link('${app.arbeitsordner}/link.png').createSync(outsideFile.path);
    final escaped = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'hinzufuegen', 'datei': 'link.png'}],
    });
    expect(escaped, contains('im Arbeitsordner liegen'));
    expect(moodle.schreibversuche, isEmpty);
  });

  test('hinzufuegen detects silent skip on read-back', () async {
    final moodle = LightboxGalleryDoppel(silentSkipOnAdd: true);
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(app.stoppen);
    _writeImage(app, 'neu.png', const [137, 80, 78, 71, 5]);

    final answer = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'hinzufuegen', 'datei': 'neu.png'}],
    });

    expect(answer, contains('verified: false'));
    expect(answer, contains('still übersprungen'));
  });

  test('ersetzen asks at level mittel even for a newly created gallery, warns about caption/tags, and preserves caption', () async {
    final moodle = LightboxGalleryDoppel();
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.mittel);
    addTearDown(app.stoppen);
    app.zugang.selbstAngelegt.add(galleryCmid);
    const newBytes = [137, 80, 78, 71, 99, 100];
    _writeImage(app, 'ersatz.png', newBytes);

    final result = await app.mitFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'ersetzen', 'bild': 'alpha.png', 'datei': 'ersatz.png'}],
    }, ja: true);

    expect(result.anfrage.ab, Bestaetigungen.mittel);
    expect(result.anfrage.punkte.join('\n'), contains('Beschriftung und Schlagwörter gehen dabei verloren'));
    expect(result.antwort, contains('verified: true'));
    expect(moodle.image('alpha.png').bytes, newBytes);
    expect(moodle.image('alpha.png').caption, 'ZZ Erstes Bild');
  });

  test('ersetzen leaves existing image intact when draft upload fails', () async {
    final moodle = LightboxGalleryDoppel()..failUpload = true;
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(app.stoppen);
    _writeImage(app, 'ersatz.png', const [137, 80, 78, 71, 42]);

    final answer = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'ersetzen', 'bild': 'alpha.png', 'datei': 'ersatz.png'}],
    });

    expect(answer, isNot(contains('verified: true')));
    expect(moodle.image('alpha.png').bytes, const [137, 80, 78, 71, 1]);
  });

  test('refuses standalone delete action', () async {
    final moodle = LightboxGalleryDoppel();
    final app = await SchreibPruefstand.starten(moodle);
    addTearDown(app.stoppen);

    final answer = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'loeschen', 'bild': 'alpha.png'}],
    });

    expect(answer, contains('einzelnes Löschen'));
    expect(moodle.schreibversuche, isEmpty);
  });
}
