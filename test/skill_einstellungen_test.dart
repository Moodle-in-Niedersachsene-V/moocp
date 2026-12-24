// The skill advises on the settings of the described activities (E50, #674):
// every key it names exists, it proposes no locked one, and it names the
// consequence of every setting that works on persons.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/artbeschreibung/arten.dart';

const _bearbeiten = 'skills/moodle/references/bearbeiten.md';
const _tests = 'skills/moodle-fragen/references/tests.md';

/// The text under the heading that names [modul], up to the next heading.
String? _abschnitt(String datei, String modul) {
  final zeilen = File(datei).readAsLinesSync();
  final start = zeilen.indexWhere((z) => z.startsWith('#') && RegExp('[(, ]`$modul`').hasMatch(z));
  if (start < 0) return null;
  return zeilen.skip(start + 1).takeWhile((z) => !z.startsWith('## ') && !z.startsWith('### ') && !z.startsWith('#### ')).join('\n');
}

/// Key and whole row of every table row that starts with a setting.
Iterable<(String, String)> _zeilen(String text) sync* {
  for (final z in text.split('\n').where((z) => z.startsWith('| `'))) {
    for (final m in RegExp(r'`([a-z][a-z0-9_-]*)`').allMatches(z.split('|')[1])) {
      yield (m[1]!, z);
    }
  }
}

void main() {
  // The quiz has its table in the skill moodle-fragen.
  final abschnitte = {
    for (final b in artbeschreibungen)
      b.modul: b.modul == 'quiz'
          ? File(_tests).readAsStringSync().split('## Testeinstellungen')[1].split('## Gesamtfeedback')[0]
          : _abschnitt(_bearbeiten, b.modul),
  };

  test('jeder Schlüssel einer Tabelle steht in der Artbeschreibung; gesperrte schlägt der Skill nicht vor', () {
    for (final b in artbeschreibungen) {
      for (final (k, zeile) in _zeilen(abschnitte[b.modul] ?? '')) {
        final wirkung = wirkungVon(b, k);
        expect(wirkung, isNotNull, reason: '${b.modul}: $k');
        if (wirkung!.wirkung == Wirkung.gesperrt) {
          expect(zeile, contains(RegExp('[Nn]ur beim Anlegen|setzt die App nicht')), reason: '${b.modul}: $k');
        }
      }
    }
  });

  test('was auf Personen wirkt, nennt der Skill', () {
    final ueberall = _abschnittNach(_bearbeiten, '### Überall');
    for (final e in gemeinsam.entries.where((e) => e.value.wirkung == Wirkung.wirktAufPersonen)) {
      expect(ueberall, contains('`${e.key}`'), reason: e.key);
    }
    for (final b in artbeschreibungen.where((b) => b.aendern != Aendern.eigenesWerkzeug && b.aendern != Aendern.nurGruppen)) {
      for (final e in b.einstellungen.entries) {
        if (e.value.wirkung != Wirkung.wirktAufPersonen || gemeinsam.containsKey(e.key)) continue;
        expect(abschnitte[b.modul] ?? '', contains('`${e.key}`'), reason: '${b.modul}: ${e.key}');
      }
    }
  });
}

String _abschnittNach(String datei, String ueberschrift) =>
    File(datei).readAsStringSync().split(ueberschrift)[1].split('\n### ')[0];
