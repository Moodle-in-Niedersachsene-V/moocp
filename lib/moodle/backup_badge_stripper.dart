/// Removes manual badge awards from a downloaded backup, so that the file holds no numbers of
/// people (E29). The tar is spliced byte by byte: only the header and data of `badges.xml` are
/// written anew, everything else stays as Moodle packed it.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'wiederherstellung_regeln.dart';

/// The awards could not be removed; the source bytes are to be kept as they are.
class BadgeStripFailed implements Exception {}

final RegExp _awardList = RegExp(r'<manual_awards>.*?</manual_awards>', dotAll: true);
final RegExp _award = RegExp(r'<manual_award[\s/>]');

/// The backup [mbz] without manual awards, or null if it has none. Throws
/// [BadgeStripFailed] if the file cannot be read or an award would remain.
Future<Uint8List?> stripManualAwards(Uint8List mbz) async {
  try {
    final tar = await _unpack(mbz);
    final out = BytesBuilder(copy: false);
    var copied = 0;
    var pos = 0;
    while (pos + 512 <= tar.length) {
      final header = Uint8List.sublistView(tar, pos, pos + 512);
      if (header.every((b) => b == 0)) break;
      final size = int.parse(_field(header, 124, 136).trim(), radix: 8);
      final data = pos + 512;
      final next = data + (size + 511) ~/ 512 * 512;
      if (size < 0 || data + size > tar.length || next > tar.length) throw BadgeStripFailed();
      final stripped = _stripped(header, Uint8List.sublistView(tar, data, data + size));
      if (stripped != null) {
        out.add(Uint8List.sublistView(tar, copied, pos));
        out.add(_header(header, stripped.length));
        out.add(stripped);
        out.add(Uint8List((512 - stripped.length % 512) % 512));
        copied = next;
      }
      pos = next;
    }
    if (copied == 0) return null;
    out.add(Uint8List.sublistView(tar, copied));
    return Uint8List.fromList(gzip.encode(out.takeBytes()));
  } on FormatException {
    throw BadgeStripFailed();
  }
}

/// Unpacks with the size limit of the archive check.
Future<Uint8List> _unpack(Uint8List mbz) async {
  final out = BytesBuilder(copy: false);
  await for (final chunk in gzip.decoder.bind(Stream.value(mbz))) {
    if (out.length + chunk.length > entpacktGrenzeStandard) throw BadgeStripFailed();
    out.add(chunk);
  }
  if (out.length < 512) throw BadgeStripFailed();
  return out.takeBytes();
}

/// The new content of an entry, or null if it stays as it is.
Uint8List? _stripped(Uint8List header, Uint8List content) {
  final name = _field(header, 0, 100);
  if (name.startsWith('files/') || name.split('/').last != 'badges.xml') return null;
  // Strict decoding: what is not UTF-8 could not be written back unchanged.
  final text = utf8.decode(content);
  if (!_award.hasMatch(text)) return null;
  final result = text.replaceAll(_awardList, '<manual_awards></manual_awards>');
  if (_award.hasMatch(result)) throw BadgeStripFailed();
  // The decoder drops a byte order mark.
  final bom = content.length >= 3 && content[0] == 0xef && content[1] == 0xbb && content[2] == 0xbf;
  return Uint8List.fromList([if (bom) ...content.take(3), ...utf8.encode(result)]);
}

/// A copy of [header] with [size] and the matching checksum.
Uint8List _header(Uint8List header, int size) {
  final copy = Uint8List.fromList(header);
  copy.setRange(124, 135, latin1.encode(size.toRadixString(8).padLeft(11, '0')));
  copy.fillRange(148, 156, 0x20);
  final sum = copy.fold(0, (a, b) => a + b);
  copy.setRange(148, 155, [...latin1.encode(sum.toRadixString(8).padLeft(6, '0')), 0]);
  return copy;
}

String _field(Uint8List header, int from, int to) =>
    latin1.decode(header.sublist(from, to).takeWhile((b) => b != 0).toList());
