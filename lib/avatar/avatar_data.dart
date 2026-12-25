// Avatar pictures in script blocks (E51): the AI works with the field texts as
// files, and the picture must never pass through its context. So in those files
// the data address of an avatar is a short token, and reading the files back
// puts the picture in again. Pure Dart.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../moodle/script_template.dart' show scriptBlockPattern;

/// What [AvatarData.collapse] and the template rendering know of the pictures
/// of this run of the app. The work folder lives no longer than the app, so
/// nothing has to be kept.
class AvatarData {
  AvatarData._();

  static final Map<String, String> _known = {};
  static final _inBlock = RegExp(r'data:image/png;base64,[A-Za-z0-9+/]+=*');

  static String _token(String uri) =>
      'moocp-avatar:${sha256.convert(utf8.encode(uri)).toString().substring(0, 16)}';

  static void register(String uri) => _known[_token(uri)] = uri;

  /// [html] with every known picture replaced by its token. Pictures that
  /// stand in a script block of moocp are learned first.
  static String collapse(String html) {
    for (final block in scriptBlockPattern().allMatches(html)) {
      for (final uri in _inBlock.allMatches(block.group(0)!)) {
        register(uri.group(0)!);
      }
    }
    var result = html;
    for (final MapEntry(key: token, value: uri) in _known.entries) {
      result = result.replaceAll(uri, token);
    }
    return result;
  }

  /// The reverse of [collapse].
  static String expand(String html) {
    if (!html.contains('moocp-avatar:')) return html;
    return html.replaceAllMapped(RegExp(r'moocp-avatar:[0-9a-f]{16}'), (m) => _known[m.group(0)] ?? m.group(0)!);
  }
}
