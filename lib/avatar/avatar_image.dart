// Turns a picture the teacher chose into an avatar: checked by its first bytes,
// scaled down and fitted into a transparent square, as PNG. Uses dart:ui, so no
// further package is needed.

import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Larger files are refused before they are decoded.
const int avatarInputMaxBytes = 5 * 1024 * 1024;

/// Width and height of the chosen picture, in pixels.
const int avatarInputMaxSide = 8000;

/// Side of the stored square: twice the size at which a chat window shows it.
const int avatarSide = 192;

/// The stored PNG is never larger.
const int avatarMaxBytes = 100 * 1024;

/// The smaller side used if a picture does not get below [avatarMaxBytes]; an
/// image of this size cannot exceed it even without compression.
const int _smallSide = 128;

/// A refusal, in words for the teacher.
class AvatarRejected implements Exception {
  const AvatarRejected(this.message);
  final String message;

  @override
  String toString() => message;
}

bool _starts(List<int> b, List<int> head, [int at = 0]) =>
    b.length >= at + head.length && [for (var i = 0; i < head.length; i++) b[at + i] == head[i]].every((x) => x);

bool _isJpegPngOrWebp(List<int> b) =>
    _starts(b, const [0xFF, 0xD8, 0xFF]) ||
    _starts(b, const [0x89, 0x50, 0x4E, 0x47]) ||
    (_starts(b, const [0x52, 0x49, 0x46, 0x46]) && _starts(b, const [0x57, 0x45, 0x42, 0x50], 8));

/// The avatar made from [bytes]; throws [AvatarRejected].
Future<Uint8List> prepareAvatar(List<int> bytes) async {
  if (bytes.length > avatarInputMaxBytes) {
    throw const AvatarRejected('Die Datei ist zu groß (höchstens 5 MB).');
  }
  if (!_isJpegPngOrWebp(bytes)) throw const AvatarRejected('Die Datei ist kein JPEG, PNG oder WebP.');
  for (final side in const [avatarSide, _smallSide]) {
    final png = await _square(Uint8List.fromList(bytes), side);
    if (png.length <= avatarMaxBytes) return png;
  }
  throw const AvatarRejected('Das Bild lässt sich nicht klein genug speichern.');
}

Future<Uint8List> _square(Uint8List bytes, int maxSide) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final longest = max(descriptor.width, descriptor.height);
    if (longest > avatarInputMaxSide) {
      throw const AvatarRejected('Das Bild ist zu groß (höchstens $avatarInputMaxSide Pixel je Seite).');
    }
    final scale = min(1.0, maxSide / longest);
    final codec = await descriptor.instantiateCodec(
      targetWidth: max(1, (descriptor.width * scale).round()),
      targetHeight: max(1, (descriptor.height * scale).round()),
    );
    final image = (await codec.getNextFrame()).image;
    final side = max(image.width, image.height);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImage(
      image,
      ui.Offset((side - image.width) / 2, (side - image.height) / 2),
      ui.Paint(),
    );
    final square = await recorder.endRecording().toImage(side, side);
    final data = await square.toByteData(format: ui.ImageByteFormat.png);
    for (final d in [image, square]) {
      d.dispose();
    }
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return data!.buffer.asUint8List();
  } on AvatarRejected {
    rethrow;
  } catch (_) {
    throw const AvatarRejected('Das Bild lässt sich nicht lesen.');
  }
}
