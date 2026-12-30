// MCP tests for Lightbox Gallery image management (galerie_lesen, galerie_aendern, #862).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/lightbox_gallery_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _pngHeader = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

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
    expect(answer, contains('alpha.png — Beschriftung: „ZZ Erstes Bild mit langer Beschriftung“'));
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
    const bytes = [..._pngHeader, 9, 8, 7];
    _writeImage(app, 'bilder/gamma.png', bytes);

    final answer = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [
        {'art': 'hinzufuegen', 'datei': 'bilder/gamma.png', 'beschriftung': 'ZZ Drittes Bild'},
      ],
    });

    expect(answer, contains('verified: true'));
    expect(moodle.sentAddFields.single.keys, isNot(contains('resize')));
    expect(moodle.sentAddFields.single.keys, isNot(contains('resizedisabled')));
    expect(moodle.image('gamma.png').bytes, bytes);
    expect(moodle.image('gamma.png').caption, 'ZZ Drittes Bild');
  });

  test('hinzufuegen refuses duplicate filenames, ZIP files, and files outside the working folder', () async {
    final moodle = LightboxGalleryDoppel();
    final app = await SchreibPruefstand.starten(moodle);
    addTearDown(app.stoppen);
    _writeImage(app, 'alpha.png', const [..._pngHeader, 1, 2, 3]);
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
    final outsideFile = File('${outsideDir.path}/fremd.png')..writeAsBytesSync(const [..._pngHeader, 1, 2, 3]);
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
    _writeImage(app, 'neu.png', const [..._pngHeader, 5]);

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
    const newBytes = [..._pngHeader, 99, 100];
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
    expect(moodle.image('alpha.png').caption, 'ZZ Erstes Bild mit langer Beschriftung');
  });

  test('ersetzen leaves existing image intact when draft upload fails', () async {
    final moodle = LightboxGalleryDoppel()..failUpload = true;
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(app.stoppen);
    _writeImage(app, 'ersatz.png', const [..._pngHeader, 42]);

    final answer = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'ersetzen', 'bild': 'alpha.png', 'datei': 'ersatz.png'}],
    });

    expect(answer, isNot(contains('verified: true')));
    expect(moodle.image('alpha.png').bytes, const [..._pngHeader, 1]);
  });

  test('ersetzen saves backup of original in working folder and reports path if re-upload fails', () async {
    final moodle = LightboxGalleryDoppel(failAddSubmitStatus: HttpStatus.forbidden);
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(app.stoppen);
    _writeImage(app, 'ersatz.png', const [..._pngHeader, 42]);

    final answer = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'ersetzen', 'bild': 'alpha.png', 'datei': 'ersatz.png'}],
    });

    expect(answer, contains('verified: false'));
    expect(answer, contains('galerie-$galleryCmid-sicherung'));
    final backup = File('${app.arbeitsordner}/galerie-$galleryCmid-sicherung/alpha.png');
    expect(backup.existsSync(), isTrue);
    expect(backup.readAsBytesSync(), const [..._pngHeader, 1]);
  });

  test('ersetzen refuses mismatched extension and corrupt image bytes before deleting', () async {
    final moodle = LightboxGalleryDoppel();
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(app.stoppen);
    _writeImage(app, 'anders.jpg', const [0xFF, 0xD8, 0xFF, 0xE0, 1]);
    _writeImage(app, 'kaputt.png', const [0x00, 0x01, 0x02, 0x03]);

    final mismatch = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'ersetzen', 'bild': 'alpha.png', 'datei': 'anders.jpg'}],
    });
    expect(mismatch, contains('Dateiendung'));

    final corrupt = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'ersetzen', 'bild': 'alpha.png', 'datei': 'kaputt.png'}],
    });
    expect(corrupt, contains('gültiges'));
    expect(moodle.schreibversuche, isEmpty);
  });

  test('ersetzen aborts when delete has no effect (HTTP 200 without removal)', () async {
    final moodle = LightboxGalleryDoppel(ignoreDelete: true);
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(app.stoppen);
    _writeImage(app, 'ersatz.png', const [..._pngHeader, 77]);

    final answer = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'ersetzen', 'bild': 'alpha.png', 'datei': 'ersatz.png'}],
    });

    expect(answer, contains('verified: false'));
    expect(answer, contains('nicht entfernt'));
    expect(moodle.sentAddFields, isEmpty);
  });

  test('hinzufuegen with auto-resize on upload reports image bytes as not checked', () async {
    final moodle = LightboxGalleryDoppel(autoResize: '2', autoResizeDisabled: '0');
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(app.stoppen);
    _writeImage(app, 'gross.png', const [..._pngHeader, 9, 8, 7]);

    final answer = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'hinzufuegen', 'datei': 'gross.png'}],
    });

    expect(answer, contains('nicht geprüft'));
    expect(answer, contains('automatischer Größenänderung'));
  });

  test('galerie_lesen reads full captions via tab=caption when captionfull=0 (<=4.5.x)', () async {
    final moodle = LightboxGalleryDoppel(captionFull: '0');
    final app = await SchreibPruefstand.starten(moodle);
    addTearDown(app.stoppen);

    final answer = await app.ohneFreigabe('galerie_lesen', {'cmid': galleryCmid});

    expect(answer, contains('ZZ Erstes Bild mit langer Beschriftung'));
    expect(answer, isNot(contains('ZZ Erstes Bil…')));
  });

  test('ersetzen always reads back caption even when desired caption equals filename', () async {
    final moodle = LightboxGalleryDoppel()..overrideCaptionOnAdd = true;
    final app = await SchreibPruefstand.starten(moodle, stufe: Bestaetigungen.keine);
    addTearDown(app.stoppen);
    moodle.image('alpha.png').caption = 'alpha.png';
    _writeImage(app, 'ersatz.png', const [..._pngHeader, 88]);

    final answer = await app.ohneFreigabe('galerie_aendern', {
      'cmid': galleryCmid,
      'name': galleryName,
      'aktionen': [{'art': 'ersetzen', 'bild': 'alpha.png', 'datei': 'ersatz.png'}],
    });

    expect(answer, contains('verified: false'));
    expect(answer, contains('Beschriftung weicht ab'));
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
