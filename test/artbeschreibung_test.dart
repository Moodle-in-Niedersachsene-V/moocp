// Artbeschreibungen (E50): vollständig, passend zur Positivliste, und sie öffnen
// keine Adresse.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/artbeschreibung/arten.dart';
import 'package:moocp/moodle/formular.dart'
    show gruppenauswahlSchluessel, gruppenlimitsSchluessel, targetCourseKey;
import 'package:moocp/moodle/geheimfelder.dart';
import 'package:moocp/moodle/overall_feedback.dart' show overallFeedbackKey;
import 'package:moocp/moodle/positivliste/aktivitaeten.dart' as positivliste;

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

  test('eine Einstellung findet sich über Namen oder Muster, sonst ist sie nicht geprüft', () {
    final quiz = artbeschreibung('quiz')!;
    expect(quiz.einstellung('timeopen')!.wirkung, Wirkung.wirktAufPersonen);
    expect(quiz.einstellung('seb_requiresafeexambrowser'), isNotNull);
    expect(quiz.einstellung('erfunden'), isNull);
    expect(artbeschreibung('lti'), isNull);
  });

  // E50: Die Positivliste nennt ihre Modulnamen selbst; hier halten beide Seiten zusammen.
  test('die Positivliste öffnet die Formulare genau der beschriebenen Arten', () {
    expect({for (final b in artbeschreibungen) b.modul},
        {...positivliste.anlegbareModule, ...positivliste.optionsModule, ...positivliste.nurGruppenModule});
    expect(anlegbareArten, positivliste.anlegbareModule);
    expect(artenMit(Aendern.alleEinstellungen), positivliste.schreibbareModule);
    expect(artenMit(Aendern.nurOptionen), positivliste.optionsModule);
    expect(artenMit(Aendern.nurGruppen), positivliste.nurGruppenModule);
  });

  // Auch ein Kennwort öffnet keine Beschreibung: Die Menge steht in geheimfelder.dart.
  test('Wegwerfkennwörter sind genau die aus E49', () {
    expect(wegwerfkennwoerter, {
      'quiz': {'quizpassword', 'seb_quitpassword'},
      'lesson': {'password'},
    });
    for (final b in artbeschreibungen) {
      expect(b.wegwerfkennwoerter, wegwerfkennwoerter[b.modul] ?? <String>{}, reason: b.modul);
    }
  });

  test('was sich nur in Teilen ändern lässt, ist eng und ohne Muster', () {
    expect(artbeschreibung('collabora')!.aenderbar, {'groupmode', 'groupingid', 'availabilityconditionsjson'});
    expect(artbeschreibung('choicegroup')!.aenderbar, {
      'name', 'showdescription', 'multipleenrollmentspossible', 'maxenrollments', 'minenrollments', 'showresults',
      'publish',
      'allowupdate', 'showunanswered', 'onlyactive', 'limitanswers', 'sortgroupsby',
      'defaultgroupdescriptionstate', 'timerestrict', 'timeopen', 'timeclose', 'groupmode', 'groupingid',
      'gruppenauswahl', 'gruppenlimits', 'availabilityconditionsjson',
    });
    expect(artbeschreibung('lightboxgallery')!.aenderbar, {
      'name', 'showdescription', 'perpage', 'perrow', 'rss', 'captionfull', 'captionpos', 'sortby', 'autoresizegroup', 'resize',
      'comments', 'ispublic', 'extinfo', 'availabilityconditionsjson',
    });
    for (final m in [...artenMit(Aendern.nurOptionen), ...artenMit(Aendern.nurGruppen)]) {
      expect(artbeschreibung(m)!.muster, isEmpty, reason: m);
    }
  });

  test('die Schlüssel, die Werkzeuge neben den Formularfeldern setzen oder ablehnen, sind beschrieben', () {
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
