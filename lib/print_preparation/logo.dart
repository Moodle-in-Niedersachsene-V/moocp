// Checks of the logo the teacher chooses for the print header (E44): a file
// (PNG, JPEG, SVG), an https address, or the logo of the Moodle site itself
// in original resolution. Pure logic, no request: moocp never loads a
// logo address the teacher typed; the Moodle logo it loads for the preview
// only through MoodleZugang.fetchMoodleLogo, never from here.

import 'dart:convert';

import 'package:html/parser.dart' as html_parser;

import '../moodle/instanzadresse.dart';
import 'snippets.dart';

/// From this size on the file gets a warning: it sits in the theme's CSS and
/// is loaded with every page.
const int logoWarnBytes = 50 * 1024;

/// Above this size the file is refused.
const int logoMaxBytes = 1024 * 1024;

/// Below this height in pixels a raster logo prints blurred: it is printed
/// about 1.7 cm high, which needs about 200 pixels at 300 dpi.
const int logoMinHeightPx = 200;

/// The verdict on a logo file.
sealed class LogoCheck {
  const LogoCheck();
}

/// The file is usable; [warnings] are hints on it.
class LogoAccepted extends LogoCheck {
  const LogoAccepted(this.logo, {this.warnings = const [], this.heightPx});

  final LogoFile logo;
  final List<String> warnings;

  /// Height of a raster image; null for SVG or when it could not be read.
  final int? heightPx;

  /// PNG and JPEG can be shown as a preview; SVG is not shown.
  bool get previewable => logo.mime != 'image/svg+xml';
}

/// The file is refused; [error] says why, in words for the teacher.
class LogoRejected extends LogoCheck {
  const LogoRejected(this.error);
  final String error;
}

String _kb(int bytes) => '${(bytes / 1024).round()} KB';

/// The refusal for a file of [bytes] above [logoMaxBytes], also used before
/// the file is read at all.
LogoRejected logoTooLarge(int bytes) => LogoRejected(
  'Die Datei ist mit ${_kb(bytes)} zu groß (höchstens ${_kb(logoMaxBytes)}). '
  'Bitte ein kleineres Logo wählen.',
);

/// Recognises the type by the first bytes (not by the file name) and checks
/// size and resolution.
LogoCheck checkLogoFile(List<int> bytes) {
  if (bytes.isEmpty) return const LogoRejected('Die Datei ist leer.');
  if (bytes.length > logoMaxBytes) return logoTooLarge(bytes.length);
  final String mime;
  int? height;
  if (_isPng(bytes)) {
    mime = 'image/png';
    height = _pngHeight(bytes);
  } else if (_isJpeg(bytes)) {
    mime = 'image/jpeg';
    height = _jpegHeight(bytes);
  } else if (_isSvg(bytes)) {
    mime = 'image/svg+xml';
  } else {
    return const LogoRejected('Die Datei ist kein PNG, JPEG oder SVG.');
  }
  final warnings = <String>[];
  if (bytes.length >= logoWarnBytes) {
    warnings.add(
      'Die Datei ist ${_kb(bytes.length)} groß. Sie steht im Stylesheet von Moodle und wird mit '
      'jeder Seite geladen; besser sind höchstens ${_kb(logoWarnBytes)}.',
    );
  }
  final hint = _heightHint(height);
  if (hint != null) warnings.add(hint);
  return LogoAccepted(
    LogoFile(mime, List.unmodifiable(bytes)),
    warnings: warnings,
    heightPx: height,
  );
}

/// The hint for a raster image of [height] pixels that prints blurred; null
/// if it is high enough or the height is unknown.
String? _heightHint(int? height) => height != null && height < logoMinHeightPx
    ? 'Das Bild ist nur $height Pixel hoch. Gedruckt ist das Logo etwa 1,7 cm hoch; für einen '
          'scharfen Druck braucht es etwa $logoMinHeightPx Pixel Höhe.'
    : null;

bool _isPng(List<int> b) =>
    b.length >= 8 &&
    b[0] == 0x89 &&
    b[1] == 0x50 &&
    b[2] == 0x4E &&
    b[3] == 0x47;

bool _isJpeg(List<int> b) =>
    b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;

bool _isSvg(List<int> b) {
  final head = utf8.decode(
    b.length > 4096 ? b.sublist(0, 4096) : b,
    allowMalformed: true,
  );
  return head.toLowerCase().contains('<svg');
}

/// IHDR: after signature (8), length (4) and "IHDR" (4) come width and height.
int? _pngHeight(List<int> b) {
  if (b.length < 24) return null;
  return (b[20] << 24) | (b[21] << 16) | (b[22] << 8) | b[23];
}

/// Walks the segments to the first start-of-frame marker.
int? _jpegHeight(List<int> b) {
  var i = 2;
  while (i + 4 < b.length) {
    if (b[i] != 0xFF) {
      i++;
      continue;
    }
    final marker = b[i + 1];
    if (marker == 0xFF) {
      i++;
      continue;
    }
    if (marker == 0xD8 ||
        (marker >= 0xD0 && marker <= 0xD7) ||
        marker == 0x01) {
      i += 2;
      continue;
    }
    final length = (b[i + 2] << 8) | b[i + 3];
    final isFrame =
        marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isFrame) return i + 8 < b.length ? (b[i + 5] << 8) | b[i + 6] : null;
    if (marker == 0xDA) return null;
    i += 2 + length;
  }
  return null;
}

/// The verdict on a logo address.
sealed class UrlCheck {
  const UrlCheck();
}

/// The address is usable.
class UrlAccepted extends UrlCheck {
  const UrlAccepted(this.logo, {required this.external, this.privacyWarning});

  final LogoUrl logo;

  /// The address is not on the Moodle instance: every browser loads the logo
  /// from another server when printing.
  final bool external;

  /// The warning for the teacher when [external]; null otherwise.
  final String? privacyWarning;
}

/// The address is refused; [error] says why.
class UrlRejected extends UrlCheck {
  const UrlRejected(this.error);
  final String error;
}

/// Checks the logo address [text]: https only, a host, no user info, no
/// white space, no `"` or `\`. [instanz] (null while not logged in) tells
/// whether the address lies on the Moodle instance itself.
UrlCheck checkLogoUrl(String text, Instanzadresse? instance) {
  final value = text.trim();
  if (value.isEmpty) {
    return const UrlRejected('Bitte eine Adresse eintragen.');
  }
  if (RegExp(r'\s').hasMatch(value) ||
      value.contains('"') ||
      value.contains(r'\')) {
    return const UrlRejected(
      'Die Adresse darf keine Leerzeichen, Anführungszeichen oder Rückstriche enthalten.',
    );
  }
  if (!RegExp(r'^https://', caseSensitive: false).hasMatch(value)) {
    return const UrlRejected('Die Adresse muss mit https:// beginnen.');
  }
  final Uri uri;
  try {
    uri = Uri.parse(value);
  } on FormatException {
    return const UrlRejected('Die Adresse ist ungültig.');
  }
  if (uri.host.isEmpty) {
    return const UrlRejected('In der Adresse fehlt der Rechnername.');
  }
  final authority = RegExp(
    r'^https://([^/?#]*)',
    caseSensitive: false,
  ).firstMatch(value)!.group(1)!;
  if (uri.userInfo.isNotEmpty || authority.contains('@')) {
    return const UrlRejected('Die Adresse darf keine Benutzerkennung enthalten.');
  }
  final external = instance?.relativImInhalt(value) == null;
  return UrlAccepted(
    LogoUrl(uri),
    external: external,
    privacyWarning: external
        ? 'Beim Drucken lädt jeder Browser das Logo von ${uri.host}. Dabei erfährt dieser Server die '
              'IP-Adresse der druckenden Person. Prüfen Sie, ob das in der Datenschutzerklärung Ihrer Schule '
              'steht. moocp selbst lädt das Logo nicht.'
        : null,
  );
}

// ---------------------------------------------------------------------------
// The Moodle logo in original resolution
// ---------------------------------------------------------------------------

/// The two file areas in which Moodle keeps the logos of the site
/// (`core_admin_pluginfile` in `admin/lib.php`): the logo and the compact
/// logo. The favicon and every other area do not count.
enum MoodleLogoArea { logo, logocompact }

/// The Moodle path of a core logo in original resolution: the size segment
/// `0x0`, then the revision and the file name. The allowlist
/// (moodle/positivliste/dateien.dart) lets exactly these paths through, for the preview in
/// the settings.
const String moodleLogoPattern =
    r'^/pluginfile\.php/\d+/core_admin/(?:logo|logocompact)/0x0/-?\d+/[^/?#]+$';

/// A core logo in any size: group 1 is everything before the size segment,
/// group 2 the file area, group 3 revision and file name.
final RegExp _coreLogo = RegExp(
  r'^(/pluginfile\.php/\d+/core_admin/(logo|logocompact)/)\d+x\d+(/-?\d+/[^/?#]+)$',
);

/// At most this many bytes of the Moodle logo are read for the preview.
const int moodleLogoMaxBytes = 5 * 1024 * 1024;

/// The logo of the Moodle site in original resolution.
class MoodleLogo {
  const MoodleLogo._(this.area, this.path);

  final MoodleLogoArea area;

  /// The Moodle path (without base path) with the size segment `0x0`; context,
  /// revision and file name as Moodle wrote them, the encoding untouched.
  final String path;

  /// The whole address on [instance], for the CSS snippet.
  Uri url(Instanzadresse instance) => Uri.parse(instance.absolut(path));

  /// The name of the file area in words for the teacher.
  String get areaName => switch (area) {
    MoodleLogoArea.logo => 'Logo',
    MoodleLogoArea.logocompact => 'Kompaktes Logo',
  };

  @override
  bool operator ==(Object other) => other is MoodleLogo && other.path == path;

  @override
  int get hashCode => path.hashCode;
}

/// The original of the core logo at the Moodle path [path] in any size; null
/// if [path] is no core logo. Only the size segment changes.
MoodleLogo? _original(String? path) {
  if (path == null) return null;
  final m = _coreLogo.firstMatch(path);
  if (m == null) return null;
  return MoodleLogo._(
    m.group(2) == 'logo' ? MoodleLogoArea.logo : MoodleLogoArea.logocompact,
    '${m.group(1)}0x0${m.group(3)}',
  );
}

/// The Moodle logo the page [html] of [instance] shows (an `img` with a core
/// logo of this instance as its source), in original resolution. The logo
/// comes before the compact logo; null if the page shows neither. Nothing is
/// guessed: no other file name, no other file area.
MoodleLogo? moodleLogoIn(String html, Instanzadresse instance) {
  MoodleLogo? compact;
  for (final img in html_parser.parse(html).querySelectorAll('img[src]')) {
    final logo = _original(instance.relativImInhalt(img.attributes['src'] ?? ''));
    if (logo == null) continue;
    if (logo.area == MoodleLogoArea.logo) return logo;
    compact ??= logo;
  }
  return compact;
}

/// The Moodle logo the raw [address] (as it stands in a CSS snippet moocp
/// made) stands for, if it is a core logo of [instance] in original
/// resolution; null otherwise. Raw text, never a parsed [Uri]: parsing would
/// normalise the encoding.
MoodleLogo? moodleLogoOf(String address, Instanzadresse instance) {
  final path = instance.relativImInhalt(address);
  if (path == null || !RegExp(moodleLogoPattern).hasMatch(path)) return null;
  return _original(path);
}

/// Loads a Moodle logo for the preview (MoodleZugang.fetchMoodleLogo).
typedef MoodleLogoFetcher = Future<MoodleLogoCheck> Function(MoodleLogo logo);

/// The verdict on the Moodle logo moocp loaded for the preview.
sealed class MoodleLogoCheck {
  const MoodleLogoCheck();
}

/// The logo is an image; [warnings] are hints on it. Its size draws no
/// warning: it is not embedded, the browser loads it from Moodle.
class MoodleLogoImage extends MoodleLogoCheck {
  const MoodleLogoImage(this.mime, this.bytes, {this.heightPx, this.warnings = const []});

  final String mime;
  final List<int> bytes;

  /// Height of a raster image; null for SVG or when it could not be read.
  final int? heightPx;
  final List<String> warnings;

  /// PNG and JPEG can be shown as a preview; SVG is not shown.
  bool get previewable => mime != 'image/svg+xml';
}

/// The logo could not be loaded or is no image; [message] says so in words
/// for the teacher.
class MoodleLogoUnavailable extends MoodleLogoCheck {
  const MoodleLogoUnavailable(this.message);
  final String message;
}

/// Recognises the loaded Moodle logo [bytes] by their first bytes.
MoodleLogoCheck checkMoodleLogoImage(List<int> bytes) {
  final String mime;
  int? height;
  if (_isPng(bytes)) {
    mime = 'image/png';
    height = _pngHeight(bytes);
  } else if (_isJpeg(bytes)) {
    mime = 'image/jpeg';
    height = _jpegHeight(bytes);
  } else if (bytes.isNotEmpty && _isSvg(bytes)) {
    mime = 'image/svg+xml';
  } else {
    return const MoodleLogoUnavailable('Moodle liefert unter dieser Adresse kein PNG, JPEG oder SVG.');
  }
  final hint = _heightHint(height);
  return MoodleLogoImage(
    mime,
    List.unmodifiable(bytes),
    heightPx: height,
    warnings: [?hint],
  );
}
