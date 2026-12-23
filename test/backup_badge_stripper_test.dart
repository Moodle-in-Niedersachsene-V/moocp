// Removing manual badge awards from a downloaded backup (E29). The archives are built with the
// archive package; the element names follow Moodle's source and are not measured on real backups.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/backup_badge_stripper.dart';
import 'package:moocp/moodle/wiederherstellung_regeln.dart';

const _backupXml = '<moodle_backup><information><format>moodle2</format><type>course</type></information></moodle_backup>';
const _awarded = '<badges><badge id="1"><name>ZZ Ümlaut</name><manual_awards>\n'
    '<manual_award id="3"><recipientid>41</recipientid><issuerid>2</issuerid></manual_award>\n'
    '<manual_award id="4"><recipientid>42</recipientid><issuerid>2</issuerid></manual_award>\n'
    '</manual_awards></badge>'
    '<badge id="2"><manual_awards><manual_award id="5"><recipientid>43</recipientid></manual_award></manual_awards></badge></badges>';
const _emptied = '<badges><badge id="1"><name>ZZ Ümlaut</name><manual_awards></manual_awards></badge>'
    '<badge id="2"><manual_awards></manual_awards></badge></badges>';

Uint8List _mbz(Map<String, List<int>> files) {
  final archive = Archive();
  for (final e in files.entries) {
    archive.addFile(ArchiveFile.bytes(e.key, e.value));
  }
  return Uint8List.fromList(const GZipEncoder().encodeBytes(TarEncoder().encodeBytes(archive)));
}

/// The raw tar entries (header and padded data) by name, read independently of the code under test.
Map<String, List<int>> _entries(List<int> mbz) {
  final tar = gzip.decode(mbz);
  final result = <String, List<int>>{};
  var pos = 0;
  while (pos + 512 <= tar.length && tar[pos] != 0) {
    final name = latin1.decode(tar.sublist(pos, pos + 100).takeWhile((b) => b != 0).toList());
    final size = int.parse(latin1.decode(tar.sublist(pos + 124, pos + 135)).trim(), radix: 8);
    final end = pos + 512 + (size + 511) ~/ 512 * 512;
    result[name] = tar.sublist(pos, end);
    pos = end;
  }
  return result;
}

void main() {
  final files = {
    'moodle_backup.xml': utf8.encode(_backupXml),
    'badges.xml': utf8.encode(_awarded),
    'files/ab/abcdef': List<int>.generate(1300, (i) => i % 256),
    'files.xml': utf8.encode('<files/>'),
  };

  test('empties manual awards and keeps every other entry byte-identical', () async {
    final source = _mbz(files);

    final stripped = await stripManualAwards(source);

    final before = _entries(source);
    final after = _entries(stripped!);
    expect(after.keys.toList(), before.keys.toList());
    for (final name in before.keys.where((n) => n != 'badges.xml')) {
      expect(after[name], before[name], reason: name);
    }
    final badges = TarDecoder().decodeBytes(gzip.decode(stripped)).findFile('badges.xml')!;
    expect(utf8.decode(badges.content), _emptied);
    expect((await archivPruefen(stripped)).grund, isNull);
  });

  for (final (name, content) in [
    ('empty manual awards', '<badges><badge id="1"><manual_awards></manual_awards></badge></badges>'),
    ('a self-closing element', '<badges><badge id="1"><manual_awards/></badge></badges>'),
    ('no badges.xml', null),
  ]) {
    test('leaves an archive with $name alone', () async {
      final source = _mbz({
        'moodle_backup.xml': utf8.encode(_backupXml),
        'badges.xml': ?(content == null ? null : utf8.encode(content)),
      });
      expect(await stripManualAwards(source), isNull);
    });
  }

  for (final (name, content) in <(String, List<int>)>[
    ('badges.xml that is not UTF-8', [...utf8.encode(_awarded), 0xff]),
    ('an award outside its list', utf8.encode('<badges><manual_award id="3"/></badges>')),
  ]) {
    test('fails on $name', () async {
      final source = _mbz({'moodle_backup.xml': utf8.encode(_backupXml), 'badges.xml': content});
      await expectLater(stripManualAwards(source), throwsA(isA<BadgeStripFailed>()));
    });
  }

  test('fails on a file that is not a packed backup', () async {
    await expectLater(stripManualAwards(Uint8List.fromList([1, 2, 3])), throwsA(isA<BadgeStripFailed>()));
  });
}
