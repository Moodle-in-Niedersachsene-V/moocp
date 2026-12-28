// The repository is public (A11 in CLAUDE.md): no file tracked by git may carry
// a local path with a user name or the address of a real Moodle instance.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Invented or technical user names that examples and tests may use, compared
/// without case.
const _allowedUsers = {
  'a',
  'x',
  'y',
  'e',
  'e.mustermann',
  'erika',
  'lehrerin',
  'lehrkraft',
  'lehrkr~1',
  'runneradmin',
  'runner~1',
  'linuxbrew',
};

/// `/home/<name>`, `/Users/<name>` and `C:\Users\<name>`, also with doubled
/// backslashes. A placeholder such as `<name>` or `$USER` does not match.
final _userPath = RegExp(
  r'(?:(?<![\w.~-])/(?:home|Users)/|\b[A-Za-z]:[\\/]+Users[\\/]+)([\p{L}\p{N}_][\p{L}\p{N}_.~-]*)',
  unicode: true,
);

final _url = RegExp(r'''https?://([^/\s"'`<>()?#]+)(/[^\s"'`<>()]*)?''');

/// Scripts that a Moodle instance has, also below a base path. A directory
/// name alone (`/admin/`, `/course/`) is too common on other sites.
final _moodlePath = RegExp(
  r'/(?:(?:course|mod|admin|question|lib/ajax)/(?:[\w-]+/)*[\w-]+\.php|user/(?:profile|view)\.php'
  r'|my/(?:$|[?#]|[\w-]+\.php)|login/index\.php|pluginfile\.php)',
);

/// Public sites whose addresses may carry such a path: Moodle itself and the
/// code hosts that show its sources.
const _publicDomains = ['moodle.org', 'moodledev.io', 'github.com', 'githubusercontent.com'];

/// Reserved for examples (RFC 2606, RFC 6761).
const _reservedDomains = ['example', 'test', 'invalid', 'localhost', 'example.com', 'example.net', 'example.org'];

/// The forum of the project course is linked on purpose: the one address that
/// the report instructions name, there and in the README.
const _forumFiles = {'README.md', _forumSource};
const _forumSource = 'docs/projektbericht/auftrag.md';

String? _forumLink(String instructions) =>
    _url.allMatches(instructions).map((m) => m[0]!).where((url) => url.contains('/mod/forum/view.php?')).firstOrNull;

bool _below(String host, List<String> domains) => domains.any((d) => host == d || host.endsWith('.$d'));

bool _realInstance(String authority) {
  var host = authority.split('@').last;
  // An IPv6 address or a placeholder such as `$host`, `{wwwroot}` or `…`.
  if (host.startsWith('[') || RegExp(r'[${}*\\%…]').hasMatch(host)) return false;
  host = host.split(':').first.toLowerCase().replaceFirst(RegExp(r'[.,;]+$'), '');
  // A single word (`moodle`, `host`) is no public address.
  if (!host.contains('.') || RegExp(r'^[\d.]+$').hasMatch(host)) return false;
  return !_below(host, _reservedDomains) && !_below(host, _publicDomains);
}

/// What [line] of [file] must not contain, one message per finding.
List<String> _findings(String file, String line, {String? forumLink}) => [
  for (final m in _userPath.allMatches(line))
    if (!_allowedUsers.contains(m[1]!.toLowerCase().replaceFirst(RegExp(r'\.+$'), '')))
      'local path with a user name: use an invented one such as /home/lehrkraft or a placeholder',
  for (final m in _url.allMatches(line))
    if (_moodlePath.hasMatch(m[2] ?? '') && _realInstance(m[1]!) && !(_forumFiles.contains(file) && m[0] == forumLink))
      'address of a real Moodle instance: use a reserved host such as https://moodle.schule.example',
];

/// The tracked text files; binary files are left out.
Map<String, String> _trackedTexts() {
  final git = Process.runSync('git', ['ls-files', '-z'], stdoutEncoding: utf8);
  if (git.exitCode != 0) throw StateError('git ls-files failed: ${git.stderr}');
  final texts = <String, String>{};
  for (final path in (git.stdout as String).split('\x00')) {
    final file = File(path);
    if (path.isEmpty || !file.existsSync()) continue;
    final bytes = file.readAsBytesSync();
    if (!bytes.contains(0)) texts[path] = utf8.decode(bytes, allowMalformed: true);
  }
  return texts;
}

void main() {
  test('no tracked file names a local user path or a real Moodle instance', () {
    final found = <String>[];
    final texts = _trackedTexts();
    final forumLink = _forumLink(texts[_forumSource] ?? '');
    texts.forEach((path, text) {
      final lines = const LineSplitter().convert(text);
      for (var i = 0; i < lines.length; i++) {
        for (final finding in _findings(path, lines[i], forumLink: forumLink)) {
          found.add('$path:${i + 1}: $finding');
        }
      }
    });
    expect(found, isEmpty, reason: 'The repository is public (A11):\n${found.join('\n')}');
  });

  test('the check finds user paths and instance addresses, not examples', () {
    // Put together here so that this file passes its own check.
    const home =
            '/ho'
            'me',
        users =
            'Us'
            'ers',
        web =
            'https'
            '://';
    for (final bad in [
      '$home/anna/moocp',
      'C:\\$users\\anna\\moocp',
      '${web}lernen.schule.de/course/view.php?id=1',
      '${web}schule.de/moodle/login/index.php',
      '${web}schule.de/moodle/lib/ajax/service.php?sesskey=x',
      '${web}schule.de/question/bank/exportquestions/export.php?cmid=1',
      '${web}schule.de/my/',
      '${web}schule.de/user/profile.php?id=2',
    ]) {
      expect(_findings('notes.md', bad), hasLength(1), reason: bad);
    }
    for (final good in [
      '$home/lehrkraft/moocp',
      '${web}moodle.schule.example/course/view.php?id=12',
      '${web}docs.moodle.org/en/mod/assign',
      '$web\$host/course/view.php',
      '${web}lernen.schule.de/impressum',
      '${web}docs.djangoproject.com/en/5.0/ref/contrib/admin/',
      '${web}www.udemy.com/course/flutter/',
    ]) {
      expect(_findings('notes.md', good), isEmpty, reason: good);
    }
  });

  test('only the forum link of the report instructions is exempt', () {
    const web =
        'https'
        '://';
    const link = '${web}lernen.schule.de/mod/forum/view.php?id=1';
    expect(_findings('README.md', '[Forum]($link)', forumLink: link), isEmpty);
    expect(_findings('README.md', '${link}2', forumLink: link), hasLength(1));
    expect(_findings('notes.md', link, forumLink: link), hasLength(1));
  });
}
