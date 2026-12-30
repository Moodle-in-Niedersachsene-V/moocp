// Restricted transport client for Lightbox Gallery (`mod_lightboxgallery`, E3, #862).
//
// `VerifiedGallery` has a library-private constructor so only [LightboxGalleryClient.open]
// can create one after freshly reading `modedit.php?update=<cmid>`.
// `view.php` is only ever requested when `comments == '0'` was freshly verified (A1).
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'formular.dart';
import 'formular_transport.dart';
import 'moodle_zugang.dart';
import 'sperrliste.dart';

/// A freshly inspected Lightbox Gallery settings state.
final class VerifiedGallery {
  VerifiedGallery._(this.cmid, this.form);

  final int cmid;
  final Formular form;

  String get name => form.name;
  int? get course => form.kurs;
  String? get comments => wertIn(form.felder, 'comments');
  String? get isPublic => wertIn(form.felder, 'ispublic');
  String? get rss => wertIn(form.felder, 'rss');
  String? get sortBy => wertIn(form.felder, 'sortby');
  String? get captionPos => wertIn(form.felder, 'captionpos');
  String? get captionFull => wertIn(form.felder, 'captionfull');
  String? get autoResize => wertIn(form.felder, 'autoresize');
  String? get autoResizeDisabled => wertIn(form.felder, 'autoresizedisabled');

  /// Only when `comments == '0'` is `view.php` guaranteed to render no learner comments.
  bool get commentsOff => comments == '0';

  /// View-only mode: comments off, public access off, RSS off (or not offered).
  bool get isViewOnly => commentsOff && isPublic == '0' && (rss == null || rss == '0');

  /// Whether Moodle automatically resizes images on upload (values 2=upload, 3=both).
  bool get resizesOnUpload =>
      autoResizeDisabled != '1' && (autoResize == '2' || autoResize == '3');

  /// Available `<select name="sortby">` options as `{value: label}`.
  Map<String, String> get sortOptions {
    final select = form.form.querySelector('select[name="sortby"]');
    if (select == null) return const {};
    return {
      for (final option in select.querySelectorAll('option'))
        ?option.attributes['value']: option.text.trim(),
    };
  }
}

/// One image listed on `view.php`.
class GalleryImage {
  const GalleryImage({
    required this.filename,
    required this.imagePath,
    required this.caption,
  });

  final String filename;

  /// Moodle path (`/pluginfile.php/<ctx>/mod_lightboxgallery/gallery_images/0/<name>`).
  final String imagePath;
  final String caption;
}

class _LightboxGalleryCaller extends EingebauterAufrufer {
  _LightboxGalleryCaller(super.zugang, {required this.cmid, this.viewPage});

  final int cmid;
  final Uri? viewPage;

  @override
  String? gesperrtDurch(Uri uri) => sperrregelFuerBildergalerie(uri, cmid: cmid);

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      anhang == null &&
      rumpf == null &&
      (uri.path != '/mod/lightboxgallery/view.php' || uri == viewPage) &&
      zugang.erlaubtFuerBildergalerie(methode, uri, cmid: cmid, formular: formular);
}

/// Transport client for Lightbox Gallery pages on [MoodleZugang].
class LightboxGalleryClient {
  const LightboxGalleryClient(this._moodle);

  final MoodleZugang _moodle;
  static const _maxPages = 50;
  static final _imagePathPattern = RegExp(r'^/pluginfile\.php/\d+/mod_lightboxgallery/gallery_images/0/([^/?#]+)$');

  /// Freshly reads `modedit.php?update=<cmid>` and confirms it is a Lightbox Gallery.
  Future<VerifiedGallery> open(int cmid) async {
    final form = await formularHolen(_moodle, '/course/modedit.php?update=$cmid');
    if (form.modul != 'lightboxgallery') {
      throw MoodleFehler('cmid $cmid ist ${typName(form.modul)}, keine Bildergalerie.');
    }
    return VerifiedGallery._(cmid, form);
  }

  /// Reads all images of [gallery] in displayed order. Refuses unless `comments == '0'`.
  Future<List<GalleryImage>> readImages(VerifiedGallery gallery, {bool resolveHiddenCaptions = true}) async {
    void requireCommentsOff(VerifiedGallery checked) {
      if (checked.commentsOff) return;
      throw MoodleFehler(
        'Bildliste gesperrt: Die Bildergalerie „${checked.name}“ erlaubt Kommentare oder die Einstellung '
        'lässt sich nicht sicher als ausgeschaltet lesen. Schalte Kommentare zuerst aus.',
      );
    }
    requireCommentsOff(gallery);
    final images = <GalleryImage>[];
    final seen = <String>{};
    var lastPage = 0;
    for (var page = 0; page <= lastPage; page++) {
      final path = page == 0
          ? '/mod/lightboxgallery/view.php?id=${gallery.cmid}'
          : '/mod/lightboxgallery/view.php?id=${gallery.cmid}&page=$page';
      // Check at the point of use. A prior page or another operation can have
      // taken long enough for a teacher to turn comments back on.
      requireCommentsOff(await open(gallery.cmid));
      final uri = Uri.parse(path);
      final caller = _LightboxGalleryCaller(_moodle, cmid: gallery.cmid, viewPage: uri);
      final response = await _moodle.lesenAls(caller, uri);
      if (response.status != 200) {
        throw MoodleFehler('Moodle liefert für die Bildergalerie HTTP ${response.status}. $kontoHinweis');
      }
      final doc = html_parser.parse(response.text);
      for (final found in _parseTiles(doc, path)) {
        if (seen.add(found.filename)) images.add(found);
      }
      final discoveredLast = _lastPage(doc, gallery.cmid);
      if (discoveredLast > lastPage) lastPage = discoveredLast;
      if (lastPage > _maxPages) {
        throw MoodleFehler('Zu viele Seiten in der Bildergalerie cmid ${gallery.cmid}.');
      }
    }
    // When captions are hidden (captionpos=2) or potentially truncated on tiles
    // (captionfull!=1, e.g. <=4.5.x truncates title to 13 chars + ellipsis),
    // fetch the authoritative full caption via imageedit.php?tab=caption.
    if (resolveHiddenCaptions && (gallery.captionPos == '2' || gallery.captionFull != '1') && images.isNotEmpty) {
      final resolved = <GalleryImage>[];
      for (final image in images) {
        final caption = await readCaption(gallery, image.filename);
        resolved.add(GalleryImage(filename: image.filename, imagePath: image.imagePath, caption: caption));
      }
      return resolved;
    }
    return images;
  }

  /// Reads the stored caption of [filename] via `imageedit.php?tab=caption`.
  Future<String> readCaption(VerifiedGallery gallery, String filename) async {
    final caller = _LightboxGalleryCaller(_moodle, cmid: gallery.cmid);
    final uri = Uri(
      path: '/mod/lightboxgallery/imageedit.php',
      queryParameters: {'id': '${gallery.cmid}', 'image': filename, 'tab': 'caption'},
    );
    final response = await _moodle.lesenAls(caller, uri);
    if (response.status != 200) {
      throw MoodleFehler('Beschriftung von „$filename“ ließ sich nicht lesen (HTTP ${response.status}).');
    }
    final doc = html_parser.parse(response.text);
    final textarea = doc.querySelector('textarea[name="caption"]');
    if (textarea == null) {
      throw MoodleFehler('Beschriftungsformular für „$filename“ nicht gefunden.');
    }
    return textarea.text;
  }

  /// Saves [caption] for [filename] via `POST /mod/lightboxgallery/imageedit.php`.
  Future<Antwort> saveCaption(VerifiedGallery gallery, String filename, String caption) async {
    final sesskey = await _moodle.sesskey();
    final caller = _LightboxGalleryCaller(_moodle, cmid: gallery.cmid);
    return _moodle.sendenAls(
      caller,
      Uri.parse('/mod/lightboxgallery/imageedit.php'),
      [
        MapEntry('sesskey', sesskey),
        MapEntry('id', '${gallery.cmid}'),
        MapEntry('image', filename),
        const MapEntry('tab', 'caption'),
        const MapEntry('page', '0'),
        const MapEntry('process', '1'),
        MapEntry('caption', caption),
      ],
    );
  }

  /// Deletes [filename] as the first step of replacing an image.
  Future<Antwort> deleteImageForReplace(VerifiedGallery gallery, String filename) async {
    final sesskey = await _moodle.sesskey();
    final caller = _LightboxGalleryCaller(_moodle, cmid: gallery.cmid);
    return _moodle.sendenAls(
      caller,
      Uri.parse('/mod/lightboxgallery/imageedit.php'),
      [
        MapEntry('sesskey', sesskey),
        MapEntry('id', '${gallery.cmid}'),
        MapEntry('image', filename),
        const MapEntry('tab', 'delete'),
        const MapEntry('page', '0'),
        const MapEntry('process', '1'),
      ],
    );
  }

  /// Reads the `imageadd.php` form and validates its draft filemanager.
  Future<Formular> readAddForm(VerifiedGallery gallery) async {
    final caller = _LightboxGalleryCaller(_moodle, cmid: gallery.cmid);
    final uri = Uri(path: '/mod/lightboxgallery/imageadd.php', queryParameters: {'id': '${gallery.cmid}'});
    final response = await _moodle.lesenAls(caller, uri);
    if (response.status != 200) {
      throw MoodleFehler('Upload-Formular der Bildergalerie ließ sich nicht lesen (HTTP ${response.status}).');
    }
    final doc = html_parser.parse(response.text);
    final formElement = doc
        .querySelectorAll('form')
        .where((f) => f.querySelector('input[name="_qf__mod_lightboxgallery_imageadd_form"]') != null)
        .firstOrNull;
    if (formElement == null) {
      throw MoodleFehler('Im Upload-Formular der Bildergalerie fehlt das erwartete Moodle-Formular.');
    }
    final fields = formularFelder(formElement);
    final pageInfo = Seitenangaben.aus(response.text);
    final form = Formular(
      formElement,
      fields,
      '/mod/lightboxgallery/imageadd.php',
      pageInfo,
      const {},
      response,
    );
    final itemId = wertIn(fields, 'image');
    if (itemId == null || (int.tryParse(itemId) ?? 0) <= 0 || pageInfo.kontext == null || pageInfo.upload == null) {
      throw MoodleFehler('Im Upload-Formular der Bildergalerie fehlt Entwurfsbereich, Kontext oder Upload-Quelle.');
    }
    return form;
  }

  /// Submits the prepared `imageadd.php` form.
  ///
  /// Drops `resize` and `resizedisabled` (plus any `resizegroup*` fields):
  /// `imageadd_form.php` disables `resize` only via JS (`disabledIf`), and
  /// `imageadd.php` checks `isset($formdata->resize)` and shrinks the image if
  /// `resize` is posted.
  Future<Antwort> submitAddForm(VerifiedGallery gallery, Formular addForm) async {
    final fields = [...addForm.felder]
      ..removeWhere((e) => e.key == 'resize' || e.key == 'resizedisabled' || e.key.startsWith('resizegroup'));
    _setField(fields, 'id', '${gallery.cmid}');
    final caller = _LightboxGalleryCaller(_moodle, cmid: gallery.cmid);
    return _moodle.sendenAls(
      caller,
      Uri.parse('/mod/lightboxgallery/imageadd.php'),
      wieBrowser(fields),
    );
  }

  void _setField(Felder fields, String name, String value) {
    fields.removeWhere((e) => e.key == name);
    fields.add(MapEntry(name, value));
  }

  List<GalleryImage> _parseTiles(dom.Document doc, String pagePath) {
    final instanz = _moodle.instanz;
    final result = <GalleryImage>[];
    for (final link in doc.querySelectorAll('a.lightbox-gallery-image-thumbnail, a[rel="lightbox_gallery"]')) {
      final href = link.attributes['href'];
      if (href == null || href.isEmpty) continue;
      final resolved = instanz == null ? _relativePath(href) : moodlePfadAufgeloest(instanz, pagePath, href);
      if (resolved == null) continue;
      final uri = Uri.tryParse(resolved);
      if (uri == null) continue;
      final match = _imagePathPattern.firstMatch(uri.path);
      if (match == null) continue;
      final filename = Uri.decodeComponent(match.group(1)!);
      final tileCaption = link.attributes['title']?.trim() ??
          link.parent?.querySelector('.lightbox-gallery-image-caption')?.text.trim() ??
          '';
      result.add(GalleryImage(filename: filename, imagePath: uri.path, caption: tileCaption));
    }
    return result;
  }

  String? _relativePath(String href) {
    final uri = Uri.tryParse(href);
    if (uri == null || uri.path.isEmpty) return null;
    return uri.path;
  }

  int _lastPage(dom.Document doc, int cmid) {
    var maxPage = 0;
    for (final link in doc.querySelectorAll('.pagination a[href], .paging a[href]')) {
      final href = link.attributes['href'];
      if (href == null) continue;
      final uri = Uri.tryParse(href);
      if (uri == null || !uri.path.endsWith('/mod/lightboxgallery/view.php')) continue;
      if (uri.queryParameters['id'] != '$cmid') continue;
      final page = int.tryParse(uri.queryParameters['page'] ?? '');
      if (page != null && page > maxPage) maxPage = page;
    }
    return maxPage;
  }
}
