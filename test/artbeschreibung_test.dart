// Artbeschreibungen (E50, #648): vollständig, deckungsgleich mit den bisherigen
// Aufzählungen, und sie öffnen keine Adresse.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/artbeschreibung/arten.dart';
import 'package:moocp/moodle/formular.dart'
    show gruppenauswahlSchluessel, gruppenlimitsSchluessel, targetCourseKey, wichtigeEinstellungen;
import 'package:moocp/moodle/formular_schreiben.dart' show pflichtfeld, typName;
import 'package:moocp/moodle/geheimfelder.dart';
import 'package:moocp/moodle/instance_offer.dart' show neverInChooser;
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/overall_feedback.dart' show overallFeedbackKey;
import 'package:moocp/moodle/wiederherstellung_regeln.dart' show inhaltsModule;

Set<String> _mit(Aendern a) => {
      for (final b in artbeschreibungen)
        if (b.aendern == a) b.modul,
    };

void main() {
  test('jede Artbeschreibung nennt jede Angabe', () {
    expect({for (final b in artbeschreibungen) b.modul}, hasLength(artbeschreibungen.length));
    for (final b in artbeschreibungen) {
      expect(b.bezeichnung, isNotEmpty, reason: b.modul);
      expect(b.lesen, isNotEmpty, reason: '${b.modul}: lesen');
      expect(b.beleg, isNotEmpty, reason: '${b.modul}: Beleg der Wirkungen');
      expect(b.einstellungen, isNotEmpty, reason: '${b.modul}: Einstellungen');
      final alle = {...b.einstellungen, ...b.muster};
      for (final MapEntry(:key, value: e) in alle.entries) {
        final wo = '${b.modul}.$key';
        if (e.wirkung != Wirkung.frei) expect(e.folge, isNotNull, reason: '$wo: was geschieht');
        // E50: ohne Zeichen für vorhandene Daten bleibt Löschendes gesperrt.
        if (e.wirkung == Wirkung.kannDatenLoeschen) expect(e.zeichen, isNotNull, reason: '$wo: Datenzeichen');
        if (kennwortSchluessel.hasMatch(key)) {
          expect(b.geheim.contains(key) || b.wegwerfkennwoerter.contains(key), isTrue,
              reason: '$wo: Kennwort, weder geheim noch Wegwerfkennwort');
        }
      }
      expect(b.geheim.intersection(b.wegwerfkennwoerter), isEmpty, reason: b.modul);
      for (final muster in b.muster.keys) {
        expect(muster, allOf(startsWith('^'), isNot(equals('^'))), reason: '${b.modul}: $muster');
      }
    }
  });

  test('eine Einstellung findet sich über Namen oder Muster, sonst ist sie zu', () {
    final quiz = artbeschreibung('quiz')!;
    expect(quiz.einstellung('timeopen')!.wirkung, Wirkung.wirktAufPersonen);
    expect(quiz.einstellung('seb_requiresafeexambrowser'), isNotNull);
    expect(quiz.einstellung('erfunden'), isNull);
    expect(artbeschreibung('lti'), isNull);
  });

  test('Artbeschreibungen und bisherige Aufzählungen stimmen überein', () {
    final beschrieben = {for (final b in artbeschreibungen) b.modul};
    expect(beschrieben, {
      ...MoodleZugang.anlegbareModule,
      ...MoodleZugang.optionsModule.keys,
      ...MoodleZugang.nurGruppenModule,
    });
    expect({
      for (final b in artbeschreibungen)
        if (b.anlegen != Anlegen.nein) b.modul,
    }, MoodleZugang.anlegbareModule);
    expect(_mit(Aendern.alleEinstellungen), MoodleZugang.schreibbareModule);
    expect(_mit(Aendern.nurOptionen), MoodleZugang.optionsModule.keys.toSet());
    expect(_mit(Aendern.nurGruppen), MoodleZugang.nurGruppenModule);

    for (final b in artbeschreibungen) {
      final m = b.modul;
      final aenderbar = {
        for (final MapEntry(:key, :value) in b.einstellungen.entries)
          if (value.wirkung != Wirkung.gesperrt) key,
      };
      if (b.aendern == Aendern.nurOptionen) {
        expect(aenderbar, MoodleZugang.optionsModule[m], reason: m);
        expect(b.muster, isEmpty, reason: m);
      }
      if (b.aendern == Aendern.nurGruppen) {
        expect(aenderbar, MoodleZugang.nurGruppenAenderbar.toSet(), reason: m);
        expect(b.muster, isEmpty, reason: m);
      }
      expect(typName(m), b.bezeichnung);
      expect(b.wegwerfkennwoerter, wegwerfkennwoerter[m] ?? <String>{}, reason: m);
      expect(b.pflichtfeld, pflichtfeld[m], reason: m);
      expect(b.nurInhalte, inhaltsModule.contains(m), reason: m);
      expect(!b.inAktivitaetsauswahl, neverInChooser.contains(m), reason: m);
      expect(b.wichtig, wichtigeEinstellungen[m] ?? const <String>[], reason: m);
    }
    // Was die Werkzeuge heute neben den Formularfeldern setzen oder ablehnen.
    expect(artbeschreibung('choicegroup')!.einstellungen.keys,
        containsAll([gruppenauswahlSchluessel, gruppenlimitsSchluessel]));
    expect(artbeschreibung('subcourse')!.einstellungen.keys, contains(targetCourseKey));
    expect(artbeschreibung('quiz')!.einstellungen.keys, contains(overallFeedbackKey));
    final befragung = artbeschreibung('questionnaire')!.einstellungen;
    for (final k in const ['create', 'removeafter']) {
      expect(befragung[k]!.wirkung, Wirkung.gesperrt, reason: k);
    }
  });

  test('eine Artbeschreibung öffnet keine Adresse', () {
    final listen = [
      File('lib/moodle/sperrliste.dart'),
      File('lib/moodle/moodle_zugang.dart'),
      File('lib/moodle/browserliste.dart'),
      ...Directory('lib/moodle/positivliste').listSync().whereType<File>(),
    ];
    for (final f in listen) {
      expect(f.readAsStringSync(), isNot(contains('artbeschreibung')), reason: f.path);
    }
    for (final f in Directory('lib/moodle/artbeschreibung').listSync().whereType<File>()) {
      final importe = RegExp(r'''^(?:import|export) ['"]([^'"]+)''', multiLine: true)
          .allMatches(f.readAsStringSync())
          .map((m) => m.group(1)!);
      for (final i in importe) {
        expect(i, isNot(contains('/')), reason: '${f.path}: nur Dateien der Artbeschreibungen, nicht $i');
      }
    }
  });
}
