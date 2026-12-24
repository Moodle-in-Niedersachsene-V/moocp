// For tests only: a second, independent encoder of the form in which the state of an element stands in the online text of an
// assignment (E51), the same as in the submission block
// (submission_block_script.dart): `MOOCP-STAND:<format>:<checksum>:<Base64>`.
//
// Base64, because Moodle cleans online text when it shows it and its filters may
// change raw JSON; the alphabet touches no filter and counts as one word. The
// checksum is CRC-32 over the Base64 text: It shows damage such as a shortened
// or edited text. It is no protection against a deliberate change, and none is
// possible, because the script and its method are readable for everybody. A
// cryptographic hash would suggest otherwise, and the browser offers one only
// asynchronously and only in a secure context.
import 'dart:convert';

import 'package:archive/archive.dart' show getCrc32;

const String submissionStateMark = 'MOOCP-STAND';
const String submissionStateFormat = '1';

/// The largest state in bytes (UTF-8).
const int submissionStateMaxBytes = 65536;

String _checksum(String data) => getCrc32(ascii.encode(data)).toRadixString(16).padLeft(8, '0');

/// [state] as a token; null if it is empty or too large.
String? encodeSubmissionState(String state) {
  final bytes = utf8.encode(state);
  if (bytes.isEmpty || bytes.length > submissionStateMaxBytes) return null;
  final data = base64.encode(bytes);
  return '$submissionStateMark:$submissionStateFormat:${_checksum(data)}:$data';
}

/// The state in [token]; null if it is damaged, too large or of another format.
String? decodeSubmissionState(String token) {
  final parts = token.trim().split(':');
  if (parts.length != 4 || parts[0] != submissionStateMark || parts[1] != submissionStateFormat) return null;
  try {
    if (_checksum(parts[3]) != parts[2]) return null;
    final bytes = base64.decode(parts[3]);
    if (bytes.isEmpty || bytes.length > submissionStateMaxBytes) return null;
    return utf8.decode(bytes);
  } on FormatException {
    return null;
  } on ArgumentError {
    return null; // Not ASCII.
  }
}
