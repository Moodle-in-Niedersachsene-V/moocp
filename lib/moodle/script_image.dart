// Turns an image file from the work folder into an inline PNG data URI for a
// plugin script template placeholder (E51): checked by magic bytes, scaled down
// proportionally via dart:ui (no extra package) and encoded as PNG.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'formular_transport.dart';
import 'moodle_antwort.dart';

/// Larger input files are refused before reading or decoding.
const int scriptImageInputMaxBytes = 5 * 1024 * 1024;

/// Maximum width or height of the input image in pixels.
const int scriptImageInputMaxSide = 8000;

/// Maximum length of the longer side of the embedded PNG.
const int scriptImageMaxSide = 192;

/// Smaller fallback side if the PNG at [scriptImageMaxSide] exceeds
/// [scriptImageMaxBytes].
const int _fallbackMaxSide = 128;

/// Maximum byte size of the embedded PNG.
const int scriptImageMaxBytes = 100 * 1024;

bool _startsWith(List<int> bytes, List<int> head, [int offset = 0]) {
  if (bytes.length < offset + head.length) return false;
  for (var i = 0; i < head.length; i++) {
    if (bytes[offset + i] != head[i]) return false;
  }
  return true;
}

bool _isJpegPngOrWebp(List<int> bytes) =>
    _startsWith(bytes, const [0xFF, 0xD8, 0xFF]) ||
    _startsWith(bytes, const [0x89, 0x50, 0x4E, 0x47]) ||
    (_startsWith(bytes, const [0x52, 0x49, 0x46, 0x46]) && _startsWith(bytes, const [0x57, 0x45, 0x42, 0x50], 8));

/// Checks and scales [bytes] into a PNG no larger than [scriptImageMaxBytes];
/// throws [MoodleFehler] if the file is not a valid JPEG, PNG or WebP or
/// exceeds the limits.
Future<Uint8List> prepareScriptImage(List<int> bytes) async {
  if (bytes.length > scriptImageInputMaxBytes) {
    throw MoodleFehler('Die Bilddatei ist zu groß (höchstens 5 MB).');
  }
  if (!_isJpegPngOrWebp(bytes)) {
    throw MoodleFehler('Die Bilddatei ist kein JPEG, PNG oder WebP.');
  }
  final input = Uint8List.fromList(bytes);
  for (final maxSide in const [scriptImageMaxSide, _fallbackMaxSide]) {
    final png = await _scaleToPng(input, maxSide);
    if (png.length <= scriptImageMaxBytes) return png;
  }
  throw MoodleFehler('Das Bild lässt sich nicht klein genug speichern (höchstens 100 KB).');
}

/// Encodes PNG [bytes] as a data URI suitable for a `data-*` attribute.
String scriptImageDataUri(Uint8List bytes) => 'data:image/png;base64,${base64Encode(bytes)}';

/// Loads an image file from [workFolder], checks and scales it, and returns its
/// PNG data URI. Throws [MoodleFehler] if the path leaves [workFolder], the
/// file is missing or invalid.
Future<String> loadScriptImage(String given, String workFolder, String placeholder) async {
  final path = imArbeitsordner(given, workFolder);
  if (!FileSystemEntity.isFileSync(path)) {
    throw MoodleFehler('werte.$placeholder: Die Bilddatei gibt es im Arbeitsordner nicht. Nichts geschrieben.');
  }
  final file = File(path);
  if (await file.length() > scriptImageInputMaxBytes) {
    throw MoodleFehler('werte.$placeholder: Die Bilddatei ist zu groß (höchstens 5 MB). Nichts geschrieben.');
  }
  final bytes = await file.readAsBytes();
  try {
    return scriptImageDataUri(await prepareScriptImage(bytes));
  } on MoodleFehler catch (e) {
    throw MoodleFehler('werte.$placeholder: ${e.meldung} Nichts geschrieben.');
  }
}

Future<Uint8List> _scaleToPng(Uint8List bytes, int maxSide) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final longest = max(descriptor.width, descriptor.height);
    if (longest > scriptImageInputMaxSide) {
      throw MoodleFehler('Das Bild ist zu groß (höchstens $scriptImageInputMaxSide Pixel je Seite).');
    }
    final scale = min(1.0, maxSide / longest);
    codec = await descriptor.instantiateCodec(
      targetWidth: max(1, (descriptor.width * scale).round()),
      targetHeight: max(1, (descriptor.height * scale).round()),
    );
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw MoodleFehler('Das Bild lässt sich nicht lesen.');
    return data.buffer.asUint8List();
  } on MoodleFehler {
    rethrow;
  } catch (_) {
    throw MoodleFehler('Das Bild lässt sich nicht lesen.');
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}
