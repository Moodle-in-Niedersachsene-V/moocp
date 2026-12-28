// Width and height of an image as a browser shows it: PNG, JPEG (with EXIF
// orientation) and SVG. Null if they cannot be read.

import 'dart:convert';

import 'package:xml/xml.dart';

({num width, num height})? imageSize(List<int> bytes) {
  final size = _png(bytes) ?? _upright(_jpeg(bytes)) ?? _svg(bytes);
  return size == null || size.width <= 0 || size.height <= 0 ? null : size;
}

/// EXIF orientation of a JPEG; 1 for upright and for everything else.
int exifOrientation(List<int> bytes) => _jpeg(bytes)?.orientation ?? 1;

/// Whether [stored] is what Moodle makes of [source] on upload: a JPEG with an
/// EXIF rotation is saved anew, turned upright and without the rotation. Only a
/// quarter turn (5 to 8) shows in the swapped sides; 2 to 4 cannot be proven.
bool turnedUprightByMoodle(List<int> source, List<int> stored) {
  final a = _jpeg(source), b = _jpeg(stored);
  return a != null && b != null && a.orientation >= 5 && a.orientation <= 8 && b.orientation == 1 && _upright(a) == _upright(b);
}

/// EXIF orientation 5 to 8: the image is shown rotated by 90 degrees.
({num width, num height})? _upright(({num width, num height, int orientation})? jpeg) {
  if (jpeg == null) return null;
  return jpeg.orientation >= 5 && jpeg.orientation <= 8
      ? (width: jpeg.height, height: jpeg.width)
      : (width: jpeg.width, height: jpeg.height);
}

int _number(List<int> b, int at, int size, {bool littleEndian = false}) {
  var n = 0;
  for (var i = 0; i < size; i++) {
    n = (n << 8) | b[at + (littleEndian ? size - 1 - i : i)];
  }
  return n;
}

// IHDR: after signature (8), length (4) and "IHDR" (4) come width and height.
({num width, num height})? _png(List<int> b) =>
    b.length >= 24 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4e && b[3] == 0x47
    ? (width: _number(b, 16, 4), height: _number(b, 20, 4))
    : null;

// Stored size and EXIF orientation (1 if none).
({num width, num height, int orientation})? _jpeg(List<int> b) {
  if (b.length < 4 || b[0] != 0xff || b[1] != 0xd8) return null;
  var orientation = 1;
  var i = 2;
  while (i + 4 <= b.length && b[i] == 0xff) {
    final marker = b[i + 1];
    final end = i + 2 + _number(b, i + 2, 2);
    // The length counts its own two bytes.
    if (end < i + 4 || end > b.length) return null;
    // SOF0 to SOF15 without DHT (C4), JPG (C8) and DAC (CC).
    if (marker >= 0xc0 && marker <= 0xcf && marker != 0xc4 && marker != 0xc8 && marker != 0xcc) {
      if (end < i + 9) return null;
      final height = _number(b, i + 5, 2), width = _number(b, i + 7, 2);
      return (width: width, height: height, orientation: orientation);
    }
    if (marker == 0xe1 && orientation == 1) orientation = _orientation(b.sublist(i + 4, end));
    i = end;
  }
  return null;
}

int _orientation(List<int> app1) {
  if (app1.length < 16 || String.fromCharCodes(app1.take(4)) != 'Exif') return 1;
  final tiff = app1.sublist(6);
  final little = tiff[0] == 0x49;
  int read(int at, int size) => _number(tiff, at, size, littleEndian: little);
  final ifd = read(4, 4);
  if (ifd + 2 > tiff.length) return 1;
  for (var n = 0, e = ifd + 2; n < read(ifd, 2) && e + 12 <= tiff.length; n++, e += 12) {
    if (read(e, 2) == 0x0112) return read(e + 8, 2);
  }
  return 1;
}

/// Fixed `width`/`height` take precedence over `viewBox`, as in a browser.
({num width, num height})? _svg(List<int> bytes) {
  final XmlElement root;
  try {
    root = XmlDocument.parse(utf8.decode(bytes)).rootElement;
  } on FormatException {
    return null;
  }
  if (root.name.local != 'svg') return null;
  const units = {'': 1.0, 'px': 1.0, 'pt': 4 / 3, 'pc': 16.0, 'in': 96.0, 'cm': 96 / 2.54, 'mm': 96 / 25.4};
  double? length(String? value) {
    final m = RegExp(r'^\s*([0-9]*\.?[0-9]+)\s*(px|pt|pc|in|cm|mm)?\s*$').firstMatch(value ?? '');
    return m == null ? null : double.parse(m[1]!) * units[m[2] ?? '']!;
  }

  final width = length(root.getAttribute('width')), height = length(root.getAttribute('height'));
  if (width != null && height != null) return (width: width, height: height);
  final box = root.getAttribute('viewBox')?.trim().split(RegExp(r'[\s,]+'));
  if (box == null || box.length != 4) return null;
  final b = double.tryParse(box[2]), h = double.tryParse(box[3]);
  return b == null || h == null ? null : (width: b, height: h);
}
