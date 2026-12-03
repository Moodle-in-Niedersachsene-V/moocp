// Normalform von Pfaden (E40, lib/moodle/normalform.dart): geprüft auf jeder
// Stufe der Prozentdekodierung, nie normalisiert.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/normalform.dart';

void main() {
  test('prozentStufen: jede Runde einzeln, die erste unverändert', () {
    expect(prozentStufen('a'), ['a']);
    expect(prozentStufen('%252e'), ['%252e', '%2e', '.']);
    expect(prozentStufen('100%25.pdf'), ['100%25.pdf', '100%.pdf']);
  });

  test('in Normalform', () {
    for (final p in [
      '',
      '/',
      '/login/index.php',
      '/my/',
      '/a.b/c',
      '/a;b/c',
      '/...;/c',
      '/..a;/c',
      '/pluginfile.php/5/mod_page/content/1/a%20b.pdf',
      '/pluginfile.php/5/mod_page/content/1/100%25.pdf',
      '/datei%C3%A4.pdf',
    ]) {
      expect(pfadInNormalform(p), isTrue, reason: p);
    }
  });

  test('nicht in Normalform, roh und auf jeder Stufe der Dekodierung', () {
    for (final p in [
      '//a',
      '/a//b',
      '/a//',
      '/./a',
      '/a/..',
      '/a/../b',
      r'/a\b',
      '/a%2Fb',
      '/a%2fb',
      '/a%5Cb',
      '/%2e/a',
      '/%2E%2E/a',
      '/%252e%252e/a',
      '/a%252Fb',
      '/a%255cb',
      '/%25252e%25252e/a',
      // „..“ oder „.“ vor einem „;“, roh, kodiert und gemischt.
      '/..;/admin',
      '/.;/admin',
      '/..;x=1/admin',
      '/a/..;',
      '/%2e%2e%3b/admin',
      '/%2E%2E%3B/admin',
      '/.%2e;/admin',
      '/%2e.%3B/admin',
      '/..%3b/admin',
      '/%252e%252e%253b/admin',
      '/%2e%252e%3b/admin',
      // Endet die Dekodierung nicht in fünf Runden, gilt das ebenfalls.
      '/%25252525252e',
    ]) {
      expect(pfadInNormalform(p), isFalse, reason: p);
    }
  });
}
