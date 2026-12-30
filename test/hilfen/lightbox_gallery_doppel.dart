// Test double for Lightbox Gallery (`mod_lightboxgallery`, #862).
// Models `modedit.php`, `view.php`, `imageadd.php`, `imageedit.php` (caption
// and delete), draft uploads, and `pluginfile.php` image downloads.
import 'dart:convert';
import 'dart:io';

import 'moodle_doppel.dart';

const galleryCmid = 401;
const galleryName = 'ZZ Galerie';

const _viewPath = '/mod/lightboxgallery/view.php';
const _addPath = '/mod/lightboxgallery/imageadd.php';
const _editPath = '/mod/lightboxgallery/imageedit.php';
const _modeditPath = '/course/modedit.php';

class ZzGalleryImage {
  ZzGalleryImage({
    required this.filename,
    required this.bytes,
    required this.caption,
  });

  final String filename;
  List<int> bytes;
  String caption;
}

class LightboxGalleryDoppel extends MoodleDoppel {
  LightboxGalleryDoppel({
    super.basispfad = '/schule',
    this.comments = '0',
    this.isPublic = '0',
    this.rss = '0',
    this.rssAvailable = true,
    this.sortBy = '0',
    this.captionPos = '0',
    this.captionFull = '1',
    this.autoResize = '0',
    this.autoResizeDisabled = '1',
    this.silentSkipOnAdd = false,
    this.ignoreDelete = false,
    this.challengeAfterDelete = false,
    this.failAddSubmitStatus,
  }) {
    aktivitaet(galleryCmid, 'lightboxgallery', galleryName);
    modeditKontext[galleryCmid] = '71';
    modeditZusatz[galleryCmid] = _modeditFields;
    seiten[_viewPath] = _viewPage;
    seiten[_addPath] = _addPage;
    seiten[_editPath] = _editPage;
    formulare[_modeditPath] = SeitenFormular(_saveModedit, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
    formulare[_addPath] = SeitenFormular(_saveAdd, ziel: (_) => '$_viewPath?id=$galleryCmid');
    formulare[_editPath] = SeitenFormular(_saveEdit, ziel: (_) => '$_viewPath?id=$galleryCmid');
    images.addAll([
      ZzGalleryImage(
        filename: 'alpha.png',
        bytes: const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1],
        caption: 'ZZ Erstes Bild mit langer Beschriftung',
      ),
      ZzGalleryImage(
        filename: 'beta.png',
        bytes: const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 2],
        caption: 'ZZ Zweites Bild',
      ),
    ]);
  }

  String comments;
  String isPublic;
  String rss;
  bool rssAvailable;
  String sortBy;
  String captionPos;
  String captionFull;
  String autoResize;
  String autoResizeDisabled;
  bool silentSkipOnAdd;
  bool ignoreDelete;

  /// The protection service answers every page read after a delete with a challenge.
  bool challengeAfterDelete;
  bool _deleted = false;
  int? failAddSubmitStatus;
  bool failUpload = false;
  bool overrideCaptionOnAdd = false;
  bool skipNextAddOnly = false;

  final images = <ZzGalleryImage>[];
  final draftFiles = <String, ({String filename, List<int> bytes})>{};
  final sentAddFields = <Map<String, List<String>>>[];
  final captionGetRequests = <String>[];
  int viewRequests = 0;
  int _nextDraftId = 800;

  ZzGalleryImage image(String name) => images.firstWhere((img) => img.filename == name);

  static String _esc(String s) => const HtmlEscape().convert(s);
  static String _attr(String s) => const HtmlEscape(HtmlEscapeMode.attribute).convert(s);

  String _select(String name, String label, Map<String, String> options, String selected) =>
      '<div class="fitem row" id="fitem_id_$name"><label class="col-form-label" for="id_$name">$label</label>'
      '<div class="felement" data-fieldtype="select"><select id="id_$name" name="$name">'
      '${[
        for (final e in options.entries)
          '<option value="${_attr(e.key)}"${e.key == selected ? ' selected' : ''}>${_esc(e.value)}</option>',
      ].join()}</select></div></div>';

  String _modeditFields() {
    const yesNo = {'0': 'Nein', '1': 'Ja'};
    const sortOptions = {'0': 'Dateiname', '1': 'Beschriftung', '2': 'Dateiname (natürlich)'};
    const captionPosOptions = {'0': 'Unten', '1': 'Oben', '2': 'Aus'};
    const resizeOptions = {'0': 'Aus', '1': 'Bildschirm', '2': 'Hochladen', '3': 'Beides'};
    return '${_select('comments', 'Kommentare', yesNo, comments)}'
        '${_select('ispublic', 'Öffentlicher Zugriff', yesNo, isPublic)}'
        '${rssAvailable ? _select('rss', 'RSS', yesNo, rss) : '<div id="fitem_id_rssdisabled">RSS aus</div>'}'
        '${_select('sortby', 'Sortieren nach', sortOptions, sortBy)}'
        '${_select('captionpos', 'Beschriftungsposition', captionPosOptions, captionPos)}'
        '${_select('captionfull', 'Volle Beschriftung', yesNo, captionFull)}'
        '${_select('autoresize', 'Automatische Größe', resizeOptions, autoResize)}'
        '<input type="checkbox" name="autoresizedisabled" value="1"${autoResizeDisabled == '1' ? ' checked' : ''}>';
  }

  List<ZzGalleryImage> _sortedImages() {
    final copy = [...images];
    if (sortBy == '1') {
      copy.sort((a, b) => a.caption.compareTo(b.caption));
    } else {
      copy.sort((a, b) => a.filename.compareTo(b.filename));
    }
    return copy;
  }

  String _tileCaption(String full) {
    if (captionPos == '2') return '';
    // <=4.5.x truncates title and caption to 13 chars + ellipsis when captionfull=0.
    if (captionFull == '0' && full.length > 13) return '${full.substring(0, 13)}…';
    return full;
  }

  String _viewPage(Map<String, String> query) {
    viewRequests++;
    final tiles = [
      for (final img in _sortedImages())
        '<div class="lightbox-gallery-image-container"><div class="lightbox-gallery-image-frame">'
            '<a class="lightbox-gallery-image-thumbnail" '
            'href="$basis/pluginfile.php/71/mod_lightboxgallery/gallery_images/0/${Uri.encodeComponent(img.filename)}" '
            'rel="lightbox_gallery" title="${_attr(_tileCaption(img.caption))}">'
            '<span class="visually-hidden">${_esc(img.caption.isEmpty ? img.filename : _tileCaption(img.caption))}</span>'
            '</a>'
            '<div class="lightbox-gallery-image-caption bottom">${_esc(_tileCaption(img.caption))}</div>'
            '</div></div>',
    ].join();
    return '<div class="generalbox lightbox-gallery clearfix">$tiles</div>';
  }

  String _addPage(Map<String, String> query) {
    final draftId = '${_nextDraftId++}';
    return '<script>var repos = [{"id":"4","type":"upload"}];M.cfg={"sesskey":"${MoodleDoppel.sesskey}","contextid":71};</script>'
        '<form class="mform" method="post" action="$basis$_addPath">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="id" value="$galleryCmid">'
        '<input type="hidden" name="_qf__mod_lightboxgallery_imageadd_form" value="1">'
        '<input type="hidden" name="image" value="$draftId">'
        // Real mod_lightboxgallery_imageadd_form renders a JS-disabled select[name="resize"].
        '<select name="resize"><option value="1" selected>1280x1024</option><option value="2">1024x768</option></select>'
        '<input type="checkbox" name="resizedisabled" value="1" checked>'
        '</form>';
  }

  String _editPage(Map<String, String> query) {
    final name = query['image'] ?? '';
    final tab = query['tab'] ?? 'caption';
    if (tab == 'caption') captionGetRequests.add(name);
    final img = images.where((e) => e.filename == name).firstOrNull;
    if (img == null) return '<div class="alert alert-danger">Datei nicht gefunden</div>';
    if (tab == 'caption') {
      return '<form action="$basis$_editPath" method="post" class="mod-lightboxgallery-edit-form">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<input type="hidden" name="id" value="$galleryCmid">'
          '<input type="hidden" name="image" value="${_attr(img.filename)}">'
          '<input type="hidden" name="tab" value="caption">'
          '<input type="hidden" name="page" value="0">'
          '<input type="hidden" name="process" value="1">'
          '<textarea name="caption">${_esc(img.caption)}</textarea>'
          '</form>';
    }
    return '<form action="$basis$_editPath" method="post" class="mod-lightboxgallery-edit-form">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="id" value="$galleryCmid">'
        '<input type="hidden" name="image" value="${_attr(img.filename)}">'
        '<input type="hidden" name="tab" value="delete">'
        '<input type="hidden" name="page" value="0">'
        '<input type="hidden" name="process" value="1">'
        '</form>';
  }

  void _saveModedit(Map<String, String> query, Map<String, List<String>> fields) {
    if (fields['comments'] case [final v, ...]) comments = v;
    if (fields['ispublic'] case [final v, ...]) isPublic = v;
    if (fields['rss'] case [final v, ...]) rss = v;
    if (fields['sortby'] case [final v, ...]) sortBy = v;
    if (fields['captionpos'] case [final v, ...]) captionPos = v;
  }

  void _saveAdd(Map<String, String> query, Map<String, List<String>> fields) {
    sentAddFields.add(fields);
    if (skipNextAddOnly) {
      skipNextAddOnly = false;
      return;
    }
    if (silentSkipOnAdd) return;
    final draftId = fields['image']?.firstOrNull;
    final uploaded = draftId == null ? null : draftFiles.remove(draftId);
    if (uploaded == null) return;
    // Moodle silently skips files with an existing filename.
    if (images.any((img) => img.filename == uploaded.filename)) return;
    // Real imageadd.php checks isset($formdata->resize) or gallery autoresize (2/3) and resizes the image!
    final resized = fields.containsKey('resize') ||
        (autoResizeDisabled != '1' && (autoResize == '2' || autoResize == '3'));
    final storedBytes = resized ? [...uploaded.bytes, 0xFF] : uploaded.bytes;
    images.add(ZzGalleryImage(
      filename: uploaded.filename,
      bytes: storedBytes,
      caption: overrideCaptionOnAdd ? 'ZZ Unerwartete Beschriftung' : uploaded.filename,
    ));
  }

  void _saveEdit(Map<String, String> query, Map<String, List<String>> fields) {
    final name = fields['image']?.firstOrNull ?? '';
    final tab = fields['tab']?.firstOrNull ?? '';
    if (tab == 'caption') {
      final img = images.where((e) => e.filename == name).firstOrNull;
      if (img != null) img.caption = fields['caption']?.firstOrNull ?? '';
    } else if (tab == 'delete') {
      if (ignoreDelete) return;
      _deleted = true;
      images.removeWhere((e) => e.filename == name);
    }
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest request, String path, Map<String, String> query) async {
    if (_deleted && challengeAfterDelete && request.method == 'GET') {
      request.response
        ..statusCode = HttpStatus.forbidden
        ..headers.set('cf-mitigated', 'challenge')
        ..write('ZZ Prüfung');
      await request.response.close();
      return true;
    }
    if (request.method == 'POST' && path == _addPath && failAddSubmitStatus != null) {
      request.response
        ..statusCode = failAddSubmitStatus!
        ..write('Fehler beim Hinzufügen');
      await request.response.close();
      return true;
    }
    if (request.method == 'POST' &&
        path == '/repository/repository_ajax.php' &&
        request.uri.queryParameters['action'] == 'upload') {
      final bytes = await request.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
      if (failUpload) {
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'error': 'Upload fehlgeschlagen'}));
        await request.response.close();
        return true;
      }
      final body = latin1.decode(bytes);
      final itemId = RegExp(r'name="itemid"\r\n\r\n(\d+)').firstMatch(body)?.group(1) ?? '';
      final title = RegExp(r'name="title"\r\n\r\n([^\r\n]+)').firstMatch(body)?.group(1) ?? 'bild.png';
      final fileMatch = RegExp(
        r'name="repo_upload_file"; filename="[^"]+"\r\nContent-Type: [^\r\n]+\r\n\r\n([\s\S]*?)\r\n--',
      ).firstMatch(body);
      final content = fileMatch == null ? <int>[] : latin1.encode(fileMatch.group(1)!);
      draftFiles[itemId] = (filename: title, bytes: content);
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'url': '$basis/draftfile.php/71/user/draft/$itemId/${Uri.encodeComponent(title)}'}));
      await request.response.close();
      return true;
    }
    if (request.method == 'GET' && path.startsWith('/pluginfile.php/71/mod_lightboxgallery/gallery_images/0/')) {
      final encName = path.split('/').last;
      final name = Uri.decodeComponent(encName);
      final img = images.where((e) => e.filename == name).firstOrNull;
      if (img == null) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return true;
      }
      request.response
        ..headers.contentType = ContentType.binary
        ..add(img.bytes);
      await request.response.close();
      return true;
    }
    return false;
  }
}
