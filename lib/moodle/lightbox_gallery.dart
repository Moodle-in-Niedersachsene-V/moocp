// Lightbox Gallery image management (`galerie_lesen`, `galerie_aendern`, #862).
//
// - Privacy (A1): `view.php` is only loaded after freshly checking `comments=0`.
// - View-only mode: derived strictly from freshly read settings (`comments=0`,
//   `ispublic=0`, `rss=0` or unavailable), never claiming anything about past
//   comments or access logs.
// - Replacing an image: Moodle only supports delete + upload, so approval is
//   always at least `Bestaetigungen.mittel` (like delete) and warns that
//   caption and tags are lost (caption is restored or set afterwards).
// - Ordering: only via the plugin's `sortby` setting (no manual drag-and-drop).
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../freigabe.dart';
import 'elemente.dart' show codeInDatei;
import 'formular.dart';
import 'formular_transport.dart';
import 'kurs.dart';
import 'lightbox_gallery_client.dart';
import 'moodle_zugang.dart';
import 'schreibdatensatz.dart';
import 'schreiben.dart';

const _allowedImageExtensions = {'.png', '.jpg', '.jpeg', '.gif', '.svg'};

const _sortAliases = {
  'dateiname': '0',
  'beschriftung': '1',
  'natuerlich': '2',
  'natürlich': '2',
};

typedef _GalleryState = ({
  VerifiedGallery gallery,
  List<GalleryImage>? images,
  Map<String, String> captions,
});

typedef _PreparedImage = ({
  String sourcePath,
  String sourceName,
  List<int> bytes,
});

/// Reads a Lightbox Gallery's freshly fetched settings (view-only mode, `sortby`)
/// and, if `comments == '0'`, its images and captions.
Future<String> readGallery(MoodleZugang moodle, int cmid) async {
  final client = LightboxGalleryClient(moodle);
  final gallery = await client.open(cmid);
  final courseLabel = gallery.course == null ? '' : ', ${await kursBezeichnung(moodle, gallery.course!)}';
  final buf = StringBuffer()
    ..writeln('Bildergalerie „${gallery.name}“ (cmid $cmid$courseLabel)')
    ..writeln(_formatViewOnlyStatus(gallery))
    ..writeln(_formatSortStatus(gallery));

  if (!gallery.commentsOff) {
    buf.writeln(
      'Bildliste gesperrt (Datenschutz, A1): Kommentare sind eingeschaltet '
      '(oder nicht sicher als ausgeschaltet lesbar). Schalte Kommentare zuerst aus '
      '(mit galerie_aendern und Aktion „betrachtungsmodus“ oder über aendern).',
    );
    return buf.toString().trimRight();
  }

  final images = await client.readImages(gallery);
  if (images.isEmpty) {
    buf.writeln('Bilder: noch keine Bilder in der Galerie.');
  } else {
    buf.writeln('Bilder (${images.length}, in der aktuell angezeigten Reihenfolge):');
    for (final (index, image) in images.indexed) {
      buf.writeln(
        '  ${index + 1}. ${image.filename}'
        '${image.caption.isEmpty ? ' (ohne Beschriftung)' : ' — Beschriftung: „${image.caption}“'}',
      );
    }
  }
  return buf.toString().trimRight();
}

String _formatViewOnlyStatus(VerifiedGallery gallery) {
  String flag(String? value, {bool optional = false}) => switch (value) {
        '0' => 'aus',
        '1' => 'an',
        null when optional => 'auf dieser Instanz nicht angeboten',
        _ => 'nicht lesbar',
      };
  final details = 'Kommentare: ${flag(gallery.comments)}, '
      'Öffentlicher Zugriff: ${flag(gallery.isPublic)}, '
      'RSS: ${flag(gallery.rss, optional: true)}';
  return 'Reiner Betrachtungsmodus: ${gallery.isViewOnly ? 'ja' : 'nein'} ($details; frisch aus dem Formular gelesen, '
      'ohne Aussage über frühere Beiträge oder Zugriffsprotokolle).';
}

String _formatSortStatus(VerifiedGallery gallery) {
  final options = gallery.sortOptions;
  final current = gallery.sortBy;
  final label = current == null ? 'nicht angeboten' : (options[current] ?? current);
  final available = options.isEmpty
      ? 'nicht angeboten'
      : [for (final e in options.entries) '${e.value} (${e.key})'].join(', ');
  return 'Sortierung (sortby): $label'
      '${current == null ? '' : ' ($current)'}. '
      'Verfügbar: $available. (Das Plugin kennt keine freie Einzelreihenfolge.)';
}

String _resolveSortValue(VerifiedGallery gallery, Object? raw) {
  final options = gallery.sortOptions;
  if (options.isEmpty) {
    throw MoodleFehler('Das Formular dieser Instanz bietet keine Einstellung „sortby“ an.');
  }
  final requested = '$raw'.trim();
  if (requested.isEmpty) {
    throw MoodleFehler('Sortierung „nach“ fehlt.');
  }
  if (options.containsKey(requested)) return requested;
  final lower = requested.toLowerCase();
  if (_sortAliases[lower] case final mapped? when options.containsKey(mapped)) {
    return mapped;
  }
  for (final entry in options.entries) {
    if (entry.value.toLowerCase() == lower) return entry.key;
  }
  final choices = [for (final e in options.entries) '${e.value} (${e.key})'].join(', ');
  throw MoodleFehler('Unbekannte Sortierung „$requested“. Im Formular verfügbar: $choices.');
}

String _canonicalExtension(String pathOrName) {
  final ext = p.extension(pathOrName).toLowerCase();
  return ext == '.jpeg' ? '.jpg' : ext;
}

bool _matchesImageSignature(String ext, List<int> bytes) {
  switch (ext) {
    case '.png':
      const sig = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
      return bytes.length >= sig.length &&
          List.generate(sig.length, (i) => bytes[i] == sig[i]).every((ok) => ok);
    case '.jpg' || '.jpeg':
      return bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    case '.gif':
      if (bytes.length < 6) return false;
      final header = ascii.decode(bytes.sublist(0, 6), allowInvalid: true);
      return header == 'GIF87a' || header == 'GIF89a';
    case '.svg':
      // Reject gzipped SVGZ (0x1F 0x8B), which mod_lightboxgallery rejects.
      if (bytes.length >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B) return false;
      final text = utf8.decode(bytes, allowMalformed: true);
      return text.toLowerCase().contains('<svg');
    default:
      return false;
  }
}

_PreparedImage _prepareImageFile(Object? rawPath, String workingFolder) {
  final pathText = '$rawPath'.trim();
  if (pathText.isEmpty) {
    throw MoodleFehler('Dateipfad im Arbeitsordner („datei“) fehlt.');
  }
  final candidate = imArbeitsordner(pathText, workingFolder);
  final file = File(candidate);
  if (!file.existsSync()) {
    throw MoodleFehler('Datei im Arbeitsordner nicht gefunden: $pathText');
  }
  final rootReal = Directory(workingFolder).resolveSymbolicLinksSync();
  final fileReal = file.resolveSymbolicLinksSync();
  if (!p.isWithin(rootReal, fileReal)) {
    throw MoodleFehler('Datei liegt außerhalb des Arbeitsordners: $pathText');
  }
  final ext = p.extension(candidate).toLowerCase();
  if (ext == '.zip') {
    throw MoodleFehler('ZIP-Archive sind beim Hochladen in Bildergalerien nicht erlaubt: ${p.basename(candidate)}.');
  }
  if (!_allowedImageExtensions.contains(ext)) {
    throw MoodleFehler(
      'Nicht unterstützter Bildtyp „$ext“ (${p.basename(candidate)}). '
      'Erlaubt: ${_allowedImageExtensions.join(', ')}.',
    );
  }
  final bytes = file.readAsBytesSync();
  if (bytes.isEmpty) {
    throw MoodleFehler('Bilddatei ist leer: ${p.basename(candidate)}.');
  }
  if (!_matchesImageSignature(ext, bytes)) {
    throw MoodleFehler(
      'Datei „${p.basename(candidate)}“ enthält kein gültiges ${ext.substring(1).toUpperCase()}-Bild.',
    );
  }
  final codeFindings = codeInDatei(p.basename(candidate), bytes);
  if (codeFindings.isNotEmpty) {
    throw MoodleFehler(
      'Datei „${p.basename(candidate)}“ enthält unzulässigen Code (${codeFindings.join(', ')}). Nichts hochgeladen.',
    );
  }
  return (sourcePath: candidate, sourceName: p.basename(candidate), bytes: bytes);
}

String _validateCaption(Object? raw) {
  if (raw is! String) throw MoodleFehler('Beschriftung muss Text sein.');
  if (raw.contains('<') || raw.contains('>')) {
    throw MoodleFehler('Beschriftungen sind reiner Text ohne HTML-Tags (PARAM_NOTAGS).');
  }
  return raw;
}

bool _needsImageAccess(List<Map<String, Object?>> actions) =>
    actions.any((a) => !const {'sortierung', 'betrachtungsmodus'}.contains(a['art']));

/// Modifies images, captions, sorting (`sortby`), or view-only mode of a Lightbox Gallery.
Future<String> changeGallery(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int cmid,
  required String name,
  required List<Map<String, Object?>> actions,
  required String workingFolder,
}) async {
  if (actions.isEmpty) throw MoodleFehler('Keine Aktionen angegeben.');
  final client = LightboxGalleryClient(moodle);
  final needsImages = _needsImageAccess(actions);
  final preparedFiles = <int, _PreparedImage>{};
  final lines = <String>[];
  final notChecked = <String>[];
  final backupPaths = <String>[];
  final open = List<String?>.generate(actions.length, (i) => 'Aktion ${i + 1}: nicht bestätigt');
  VerifiedGallery? finalGallery;
  List<GalleryImage>? finalImages;

  for (final (i, action) in actions.indexed) {
    final kind = action['art'];
    if (kind == 'loeschen') {
      throw MoodleFehler(
        'Ein einzelnes Löschen von Galeriebildern bietet die App nicht an. '
        'Möglich: hinzufuegen, ersetzen, beschriftung, sortierung, betrachtungsmodus.',
      );
    }
    if (!const {'hinzufuegen', 'ersetzen', 'beschriftung', 'sortierung', 'betrachtungsmodus'}.contains(kind)) {
      throw MoodleFehler(
        'Unbekannte Aktion „$kind“. Möglich: hinzufuegen, ersetzen, beschriftung, sortierung, betrachtungsmodus.',
      );
    }
    if (kind == 'hinzufuegen' || kind == 'ersetzen') {
      preparedFiles[i] = _prepareImageFile(action['datei'], workingFolder);
    }
    if (kind == 'ersetzen') {
      final target = '${action['bild'] ?? ''}'.trim();
      final targetExt = _canonicalExtension(target);
      final sourceExt = _canonicalExtension(preparedFiles[i]!.sourceName);
      if (targetExt.isNotEmpty && targetExt != sourceExt) {
        throw MoodleFehler(
          'Beim Ersetzen von „$target“ muss die neue Datei dieselbe Dateiendung ($targetExt) haben, '
          'nicht ${p.extension(preparedFiles[i]!.sourceName).toLowerCase()}. Nichts geändert.',
        );
      }
    }
    if (kind == 'beschriftung') {
      _validateCaption(action['text']);
    } else if ((kind == 'hinzufuegen' || kind == 'ersetzen') && action.containsKey('beschriftung') && action['beschriftung'] != null) {
      _validateCaption(action['beschriftung']);
    }
  }

  Future<_GalleryState> readState() async {
    final gallery = await client.open(cmid);
    if (!needsImages) {
      return (gallery: gallery, images: null, captions: const <String, String>{});
    }
    // Never fetch captions for untouched images via imageedit in the write path (S6).
    final images = await client.readImages(gallery, resolveHiddenCaptions: false);
    final captions = <String, String>{};
    final captionTargets = {
      for (final a in actions)
        if ((a['art'] == 'beschriftung' || a['art'] == 'ersetzen') && a['bild'] is String)
          a['bild']! as String,
    };
    for (final target in captionTargets) {
      if (images.any((img) => img.filename == target)) {
        captions[target] = await client.readCaption(gallery, target);
      }
    }
    return (gallery: gallery, images: images, captions: captions);
  }

  Map<String, String> snapshot(_GalleryState state) => {
        'name': state.gallery.name,
        'comments': state.gallery.comments ?? '',
        'ispublic': state.gallery.isPublic ?? '',
        'rss': state.gallery.rss ?? '',
        'sortby': state.gallery.sortBy ?? '',
        if (state.images case final imgs?)
          'images': jsonEncode([for (final img in imgs) '${img.filename}|${img.caption}']),
        if (state.captions.isNotEmpty) 'captions': jsonEncode(state.captions),
      };

  Future<bool> verifyBytes(GalleryImage image, List<int> expected, VerifiedGallery gallery) async {
    final response = await moodle.lesen(image.imagePath);
    if (response.status != 200 || response.bytes.isEmpty) return false;
    if (gallery.resizesOnUpload) return true;
    return gleicheBytes(response.bytes, expected);
  }

  void setField(Felder fields, String key, String value) {
    fields.removeWhere((e) => e.key == key);
    fields.add(MapEntry(key, value));
  }

  Future<void> saveModeditOption(
    VerifiedGallery gallery,
    Map<String, String> updates, {
    required String actionLabel,
    required int index,
  }) async {
    final fields = [...gallery.form.felder];
    for (final entry in updates.entries) {
      setField(fields, entry.key, entry.value);
    }
    final response = await moodle.senden(
      '/course/modedit.php',
      fields,
      aendert: updates.keys.toSet(),
    );
    if (response.status >= 500) {
      throw MoodleFehler('Moodle antwortete beim Speichern der Galerie mit HTTP ${response.status}.');
    }
    if (response.status == 403 || (response.status >= 400 && response.status < 500)) {
      final msg = 'Moodle lehnte das Speichern ab (HTTP ${response.status}).';
      lines.add('$actionLabel: $msg');
      open[index] = '$actionLabel: $msg';
      throw FormularAbgelehnt(msg);
    }
    final after = await client.open(cmid);
    final diffs = <String>[
      for (final entry in updates.entries)
        if (wertIn(after.form.felder, entry.key) != entry.value)
          '${entry.key}: ${wertIn(after.form.felder, entry.key)} statt ${entry.value}',
    ];
    final ok = diffs.isEmpty;
    final line = ok ? '$actionLabel: gespeichert und zurückgelesen' : '$actionLabel: weicht ab (${diffs.join('; ')})';
    lines.add(line);
    open[index] = ok ? null : line;
    if (!ok) {
      throw FormularAbgelehnt(line);
    }
  }

  Future<void> checkHttpError(Antwort response, String actionLabel, int index, {String? backupPath}) async {
    final backupNote = backupPath == null ? '' : ' Sicherung des Originals im Arbeitsordner: $backupPath';
    if (response.status >= 500) {
      throw MoodleFehler('Moodle antwortete bei „$actionLabel“ mit HTTP ${response.status}.$backupNote');
    }
    if (response.status >= 400) {
      final msg = 'Moodle lehnte „$actionLabel“ ab (HTTP ${response.status}).$backupNote';
      lines.add('$actionLabel: $msg');
      open[index] = '$actionLabel: $msg';
      throw FormularAbgelehnt(msg);
    }
  }

  Future<({String path, List<int> bytes})> backupOriginalImage(GalleryImage image) async {
    final response = await moodle.lesen(image.imagePath);
    if (response.status != 200 || response.bytes.isEmpty) {
      throw MoodleFehler(
        'Das bisherige Bild „${image.filename}“ ließ sich vor dem Ersetzen nicht als Sicherung herunterladen '
        '(HTTP ${response.status}). Nichts gelöscht.',
      );
    }
    final dir = Directory(p.join(workingFolder, 'galerie-$cmid-sicherung'))..createSync(recursive: true);
    final baseName = p.basename(image.filename);
    var seq = 1;
    late File backupFile;
    while (true) {
      final prefix = seq.toString().padLeft(3, '0');
      backupFile = File(p.join(dir.path, '${prefix}_$baseName'));
      if (!backupFile.existsSync()) break;
      seq++;
    }
    backupFile.writeAsBytesSync(response.bytes);
    backupPaths.add(backupFile.path);
    return (path: backupFile.path, bytes: response.bytes);
  }

  Future<Future<void> Function()> prepareAction(
    int index,
    Map<String, Object?> action,
    Schreibaktion writeAction,
    String label,
  ) async {
    final kind = action['art']! as String;
    switch (kind) {
      case 'beschriftung':
        final target = '${action['bild'] ?? ''}'.trim();
        final caption = _validateCaption(action['text']);
        final gallery = await client.open(cmid);
        return () async {
          final response = await client.saveCaption(gallery, target, caption);
          await checkHttpError(response, label, index);
          final freshGallery = await client.open(cmid);
          final afterCaption = await client.readCaption(freshGallery, target);
          final ok = afterCaption == caption;
          final line = ok
              ? '$label: „$caption“'
              : '$label: Beschriftung weicht ab („$afterCaption“ statt „$caption“)';
          lines.add(line);
          open[index] = ok ? null : line;
          if (!ok) throw FormularAbgelehnt(line);
        };

      case 'sortierung':
        final gallery = await client.open(cmid);
        final sortValue = _resolveSortValue(gallery, action['nach']);
        return () => saveModeditOption(
              gallery,
              {'sortby': sortValue},
              actionLabel: label,
              index: index,
            );

      case 'betrachtungsmodus':
        final gallery = await client.open(cmid);
        final updates = <String, String>{
          if (settingOfControl(gallery.form.form, 'comments', '0') != null) 'comments': '0',
          if (settingOfControl(gallery.form.form, 'ispublic', '0') != null) 'ispublic': '0',
          if (settingOfControl(gallery.form.form, 'rss', '0') != null) 'rss': '0',
        };
        if (gallery.comments != '0' && !updates.containsKey('comments')) {
          throw MoodleFehler('Kommentare lassen sich im Formular nicht ausschalten. Nichts geändert.');
        }
        if (gallery.isPublic != '0' && !updates.containsKey('ispublic')) {
          throw MoodleFehler('Öffentlicher Zugriff lässt sich im Formular nicht ausschalten. Nichts geändert.');
        }
        if (gallery.rss != null && gallery.rss != '0' && !updates.containsKey('rss')) {
          throw MoodleFehler('RSS lässt sich im Formular nicht ausschalten. Nichts geändert.');
        }
        return () => saveModeditOption(
              gallery,
              updates,
              actionLabel: label,
              index: index,
            );

      case 'hinzufuegen':
        final file = preparedFiles[index]!;
        final customCaption = action['beschriftung'] is String ? _validateCaption(action['beschriftung']) : null;
        final gallery = await client.open(cmid);
        final beforeImages = await client.readImages(gallery, resolveHiddenCaptions: false);
        if (beforeImages.any((img) => img.filename == file.sourceName)) {
          throw MoodleFehler(
            'Ein Bild mit dem Dateinamen „${file.sourceName}“ gibt es in der Galerie schon. '
            'Moodle würde es beim Hochladen still überspringen. Zum Austauschen „ersetzen“ verwenden.',
          );
        }
        final addForm = await client.readAddForm(gallery);
        final draftItemId = wertIn(addForm.felder, 'image')!;
        // Draft upload runs during prepare so a rejected upload never sets an E37 lock (S3).
        await hochladen(moodle, addForm, draftItemId, '/', file.sourceName, file.bytes);
        return () async {
          final response = await client.submitAddForm(gallery, addForm);
          await checkHttpError(response, label, index);
          writeAction.teilweise = true;
          final afterGallery = await client.open(cmid);
          final afterImages = await client.readImages(afterGallery, resolveHiddenCaptions: false);
          final uploaded = afterImages.where((img) => img.filename == file.sourceName).firstOrNull;
          if (uploaded == null) {
            final msg = '$label: Bild erscheint nach dem Hochladen nicht in der Galerie (möglicherweise still übersprungen oder abgewiesen)';
            lines.add(msg);
            open[index] = msg;
            throw FormularAbgelehnt(msg);
          }
          final bytesOk = await verifyBytes(uploaded, file.bytes, afterGallery);
          if (!bytesOk) {
            final msg = '$label: gespeicherte Bildbytes weichen von der hochgeladenen Datei ab';
            lines.add(msg);
            open[index] = msg;
            throw FormularAbgelehnt(msg);
          }
          var captionOk = true;
          if (customCaption != null) {
            final capResponse = await client.saveCaption(afterGallery, file.sourceName, customCaption);
            await checkHttpError(capResponse, '$label (Beschriftung)', index);
            final capGallery = await client.open(cmid);
            final readBackCaption = await client.readCaption(capGallery, file.sourceName);
            captionOk = readBackCaption == customCaption;
          }
          if (afterGallery.resizesOnUpload) {
            notChecked.add(
              'Bildinhalt von „${file.sourceName}“ wegen automatischer Größenänderung beim Hochladen nicht auf Byte-Gleichheit geprüft',
            );
          }
          final line = !captionOk
              ? '$label: hochgeladen, aber Beschriftung weicht ab'
              : afterGallery.resizesOnUpload
                  ? '$label: vorhanden (Bildbytes wegen automatischer Größenänderung beim Hochladen nicht geprüft)'
                  : '$label: hochgeladen und zurückgelesen';
          lines.add(line);
          open[index] = captionOk ? null : line;
          if (!captionOk) throw FormularAbgelehnt(line);
        };

      case 'ersetzen':
        final target = '${action['bild'] ?? ''}'.trim();
        final file = preparedFiles[index]!;
        final customCaption = action['beschriftung'] is String ? _validateCaption(action['beschriftung']) : null;
        final gallery = await client.open(cmid);
        final beforeImages = await client.readImages(gallery, resolveHiddenCaptions: false);
        final existing = beforeImages.where((img) => img.filename == target).firstOrNull;
        if (existing == null) {
          throw MoodleFehler('Bild „$target“ gibt es in der Galerie nicht.');
        }
        final originalCaption = await client.readCaption(gallery, target);
        final desiredCaption = customCaption ?? originalCaption;
        // Download backup of the original image to the working folder BEFORE deleting anything (S5).
        final backup = await backupOriginalImage(existing);
        // Upload the new file into a fresh draft area during prepare so a rejected upload
        // leaves the gallery untouched and creates no E37 lock (S3).
        final addForm = await client.readAddForm(gallery);
        final draftItemId = wertIn(addForm.felder, 'image')!;
        await hochladen(moodle, addForm, draftItemId, '/', target, file.bytes);
        return () async {
          final deleteResponse = await client.deleteImageForReplace(gallery, target);
          await checkHttpError(deleteResponse, '$label (Entfernen)', index, backupPath: backup.path);
          // From here on the old image may be gone: a failing read-back (protection page,
          // expired session) must not be reported as "nothing saved".
          final partlyBefore = writeAction.teilweise;
          writeAction.teilweise = true;
          // Verify deletion actually happened before submitting the replacement.
          final afterDeleteGallery = await client.open(cmid);
          final afterDeleteImages = await client.readImages(afterDeleteGallery, resolveHiddenCaptions: false);
          if (afterDeleteImages.any((img) => img.filename == target)) {
            final msg = '$label: bisheriges Bild wurde von Moodle nicht entfernt (HTTP ${deleteResponse.status}). '
                'Nichts neu hochgeladen. Sicherung des Originals im Arbeitsordner: ${backup.path}';
            lines.add(msg);
            open[index] = msg;
            writeAction.teilweise = partlyBefore;
            throw FormularAbgelehnt(msg);
          }
          final addResponse = await client.submitAddForm(afterDeleteGallery, addForm);
          await checkHttpError(addResponse, '$label (Neu-Hochladen)', index, backupPath: backup.path);
          final afterAddGallery = await client.open(cmid);
          final afterImages = await client.readImages(afterAddGallery, resolveHiddenCaptions: false);
          final uploaded = afterImages.where((img) => img.filename == target).firstOrNull;
          if (uploaded == null) {
            // Replacement was missing after submit (e.g. >40 MP or invalid dimensions rejected on POST):
            // automatically restore original image and caption from the backup and read back (S4).
            var restoreNote = 'Wiederherstellung des Originals fehlgeschlagen';
            try {
              final restoreForm = await client.readAddForm(afterAddGallery);
              final restoreDraftId = wertIn(restoreForm.felder, 'image')!;
              await hochladen(moodle, restoreForm, restoreDraftId, '/', target, backup.bytes);
              final restoreResponse = await client.submitAddForm(afterAddGallery, restoreForm);
              if (restoreResponse.status < 400) {
                final afterRestoreGallery = await client.open(cmid);
                final restoredImages = await client.readImages(afterRestoreGallery, resolveHiddenCaptions: false);
                final restored = restoredImages.where((img) => img.filename == target).firstOrNull;
                if (restored != null) {
                  if (originalCaption != target) {
                    await client.saveCaption(afterRestoreGallery, target, originalCaption);
                  }
                  final verifyRestoreGallery = await client.open(cmid);
                  final restoredBytesOk = await verifyBytes(restored, backup.bytes, verifyRestoreGallery);
                  final restoredCaption = await client.readCaption(verifyRestoreGallery, target);
                  restoreNote = restoredBytesOk && restoredCaption == originalCaption
                      ? 'Originalbild samt Beschriftung automatisch wiederhergestellt und zurückgelesen'
                      : 'Originalbild wieder hochgeladen, Rückleseprüfung unvollständig';
                }
              }
            } catch (_) {
              restoreNote = 'Automatische Wiederherstellung des Originals fehlgeschlagen';
            }
            final msg = '$label: neues Bild erscheint nach dem Ersetzen nicht in der Galerie ($restoreNote). '
                'Sicherung des Originals im Arbeitsordner: ${backup.path}';
            lines.add(msg);
            open[index] = msg;
            throw FormularAbgelehnt(msg);
          }
          final bytesOk = await verifyBytes(uploaded, file.bytes, afterAddGallery);
          if (!bytesOk) {
            final msg = '$label: gespeicherte Bildbytes weichen von der hochgeladenen Datei ab. '
                'Sicherung des Originals im Arbeitsordner: ${backup.path}';
            lines.add(msg);
            open[index] = msg;
            throw FormularAbgelehnt(msg);
          }
          if (desiredCaption != target) {
            final capResponse = await client.saveCaption(afterAddGallery, target, desiredCaption);
            await checkHttpError(capResponse, '$label (Beschriftung)', index, backupPath: backup.path);
          }
          // Always read back and compare the caption after replacing, even if desiredCaption == target.
          final afterCaptionGallery = await client.open(cmid);
          final readBackCaption = await client.readCaption(afterCaptionGallery, target);
          final captionOk = readBackCaption == desiredCaption;
          if (afterAddGallery.resizesOnUpload) {
            notChecked.add(
              'Bildinhalt von „$target“ wegen automatischer Größenänderung beim Hochladen nicht auf Byte-Gleichheit geprüft',
            );
          }
          final line = !captionOk
              ? '$label: Bild ersetzt, aber Beschriftung weicht ab („$readBackCaption“ statt „$desiredCaption“). '
                  'Sicherung des Originals im Arbeitsordner: ${backup.path}'
              : afterAddGallery.resizesOnUpload
                  ? '$label: ersetzt, vorhanden (Bildbytes wegen automatischer Größenänderung beim Hochladen nicht geprüft; Schlagwörter gehen beim Ersetzen verloren; Sicherung: ${backup.path})'
                  : '$label: ersetzt und zurückgelesen (Schlagwörter gehen beim Ersetzen verloren; Sicherung: ${backup.path})';
          lines.add(line);
          open[index] = captionOk ? null : line;
          if (!captionOk) throw FormularAbgelehnt(line);
        };

      default:
        throw MoodleFehler('Unbekannte Aktion „$kind“.');
    }
  }

  Schreibaktion buildAction(int index, Map<String, Object?> action) {
    final kind = action['art']! as String;
    final label = switch (kind) {
      'hinzufuegen' => 'Bild hinzufügen „${preparedFiles[index]!.sourceName}“',
      'ersetzen' => 'Bild ersetzen „${action['bild']}“',
      'beschriftung' => 'Beschriftung setzen „${action['bild']}“',
      'sortierung' => 'Sortierung setzen (${action['nach']})',
      'betrachtungsmodus' => 'Reinen Betrachtungsmodus einschalten',
      _ => kind,
    };
    late final Schreibaktion writeAction;
    writeAction = Schreibaktion(label, () => prepareAction(index, action, writeAction, label));
    return writeAction;
  }

  final result = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_GalleryState>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.gallery.name, was: 'cmid $cmid'),
      lesen: readState,
      stand: snapshot,
      zielstand: (_) => {'aktionen': jsonEncode(actions)},
      anfrage: (s) async {
        final course = s.gallery.course;
        final courseText = course == null ? '' : ', ${await kursBezeichnung(moodle, course)}';
        final points = <String>[
          'Bildergalerie „${s.gallery.name}“ (cmid $cmid$courseText)',
        ];
        final knownImages = {
          for (final img in s.images ?? const <GalleryImage>[]) img.filename,
        };
        var hasReplace = false;
        final replacedNames = <String>[];
        for (final (i, action) in actions.indexed) {
          switch (action['art']) {
            case 'hinzufuegen':
              final file = preparedFiles[i]!;
              if (knownImages.contains(file.sourceName)) {
                throw MoodleFehler(
                  'Ein Bild mit dem Dateinamen „${file.sourceName}“ gibt es in der Galerie schon. '
                  'Moodle würde es beim Hochladen still überspringen. Zum Austauschen „ersetzen“ verwenden. '
                  'Nichts geändert.',
                );
              }
              knownImages.add(file.sourceName);
              final cap = action['beschriftung'] is String ? ' mit Beschriftung „${action['beschriftung']}“' : '';
              points.add('Bild hinzufügen: ${file.sourceName}$cap');
            case 'ersetzen':
              final target = '${action['bild'] ?? ''}'.trim();
              if (target.isEmpty || !knownImages.contains(target)) {
                throw MoodleFehler('Bild „$target“ gibt es in der Galerie nicht. Nichts geändert.');
              }
              hasReplace = true;
              replacedNames.add(target);
              final file = preparedFiles[i]!;
              final hasCustomCap = action['beschriftung'] is String;
              points.add(
                'Bild ersetzen: „$target“ durch ${file.sourceName} '
                '(Löschen und Neu-Hochladen: bisherige Beschriftung und Schlagwörter gehen dabei verloren; '
                '${hasCustomCap ? 'Beschriftung wird auf „${action['beschriftung']}“ gesetzt' : 'Beschriftung wird nach Möglichkeit neu gesetzt'})',
              );
            case 'beschriftung':
              final target = '${action['bild'] ?? ''}'.trim();
              if (target.isEmpty || !knownImages.contains(target)) {
                throw MoodleFehler('Bild „$target“ gibt es in der Galerie nicht. Nichts geändert.');
              }
              final cap = _validateCaption(action['text']);
              points.add('Beschriftung von „$target“ ändern auf „$cap“');
            case 'sortierung':
              final sortValue = _resolveSortValue(s.gallery, action['nach']);
              final sortLabel = s.gallery.sortOptions[sortValue] ?? sortValue;
              points.add('Sortierung (sortby) auf „$sortLabel“ setzen');
            case 'betrachtungsmodus':
              points.add('Reinen Betrachtungsmodus einschalten (Kommentare, öffentlicher Zugriff und RSS aus)');
          }
        }
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [course], loescht: replacedNames),
          titel: 'Bildergalerie ändern?',
          punkte: points,
          vergleich: const [],
          knopf: 'Ändern',
          // Replacing deletes and re-uploads: always ask from level "mittel" (like delete).
          ab: hasReplace ? Bestaetigungen.mittel : await fuellenAb(moodle, course, [cmid]),
        );
      },
      aktionen: (_) => [for (final (i, a) in actions.indexed) buildAction(i, a)],
      pruefen: (_) async {
        finalGallery = await client.open(cmid);
        if (needsImages && finalGallery!.commentsOff) {
          finalImages = await client.readImages(finalGallery!, resolveHiddenCaptions: false);
        }
        return Rueckprobe(abweichungen: [...open.nonNulls], nichtGeprueft: [...notChecked]);
      },
      meldung: (_, ok) => 'Bildergalerie cmid $cmid ${ok ? 'geändert' : 'nicht wie geplant'}.',
      nachsatz: (_) => [
        ...lines,
        if (backupPaths.isNotEmpty) 'Sicherung(en) im Arbeitsordner: ${backupPaths.join(', ')}',
        if (finalGallery case final g?) _formatViewOnlyStatus(g),
        if (finalGallery case final g?) _formatSortStatus(g),
        if (finalImages case final imgs?)
          'Bilder jetzt (${imgs.length}): ${imgs.map((e) => e.filename).join(', ')}',
      ].join('\n'),
    ),
  );
  return result.text;
}
