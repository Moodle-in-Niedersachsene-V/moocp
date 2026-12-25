/// Removes manual badge awards from a downloaded backup, so that the file holds no numbers of
/// people (E29). The tar is spliced byte by byte via [MbzArchiv.tarEintraegeErsetzen]: only the
/// header and data of `badges.xml` are written anew, everything else stays as Moodle packed it.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'mbz_archiv.dart';

/// The awards could not be removed; the source bytes are to be kept as they are.
class BadgeStripFailed implements Exception {}

final RegExp _awardList = RegExp(r'<manual_awards>.*?</manual_awards>', dotAll: true);
final RegExp _award = RegExp(r'<manual_award[\s/>]');

/// The backup [mbz] without manual awards, or null if it has none. Throws
/// [BadgeStripFailed] if the file cannot be read or an award would remain.
Future<Uint8List?> stripManualAwards(Uint8List mbz) async {
  try {
    return MbzArchiv.tarEintraegeErsetzen(mbz, _stripped);
  } on MbzArchivFehler {
    throw BadgeStripFailed();
  } on FormatException {
    throw BadgeStripFailed();
  }
}

/// The new content of an entry, or null if it stays as it is.
Uint8List? _stripped(String pfad, Uint8List content) {
  if (pfad.startsWith('files/') || pfad.split('/').last != 'badges.xml') return null;
  // Strict decoding: what is not UTF-8 could not be written back unchanged.
  final text = utf8.decode(content);
  if (!_award.hasMatch(text)) return null;
  final result = text.replaceAll(_awardList, '<manual_awards></manual_awards>');
  if (_award.hasMatch(result)) throw BadgeStripFailed();
  // The decoder drops a byte order mark.
  final bom = content.length >= 3 && content[0] == 0xef && content[1] == 0xbb && content[2] == 0xbf;
  return Uint8List.fromList([if (bom) ...content.take(3), ...utf8.encode(result)]);
}
