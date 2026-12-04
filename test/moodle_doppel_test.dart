// Die Anmeldestellen des Moodle-Doppels für gewöhnliche Formulare und für
// GET-Aufrufe, die schreiben: Beide zählen als Schreiben und gehorchen den
// Fehlerschaltern, an der Wurzel und unter einem Basispfad (E40).
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late MoodleDoppel doppel;
  late MoodleZugang zugang;
  final geschrieben = <String>[];

  const loeschen = '/mod/book/delete.php?id=101&chapterid=5&confirm=1&sesskey=${MoodleDoppel.sesskey}';
  const speichern = '/grade/grading/form/rubric/edit.php?areaid=3';
  const felder = [
    MapEntry('_qf__gradingform_rubric_editrubric', '1'),
    MapEntry('areaid', '3'),
    MapEntry('sesskey', MoodleDoppel.sesskey),
    MapEntry('name', 'ZZ Raster'),
  ];

  setUp(() async {
    geschrieben.clear();
    doppel = MoodleDoppel(basispfad: basispfad);
    doppel.schreibseiten['/mod/book/delete.php'] = SchreibSeite((q) => geschrieben.add('Kapitel ${q['chapterid']}'));
    doppel.formulare['/grade/grading/form/rubric/edit.php'] =
        SeitenFormular((q, f) => geschrieben.add('${f['name']!.single} in ${q['areaid']}'));
    await doppel.starten();
    zugang = await MoodleZugang.fuerTest(Protokoll(), doppel.basis,
        benutzer: MoodleDoppel.benutzer, passwort: MoodleDoppel.passwort);
  });
  tearDown(() => doppel.stoppen());

  test('GET und POST schreiben, zählen mit und leiten um', () async {
    expect(zugang.umleitungsziel(await zugang.aufrufen(loeschen)), isNotNull);
    expect(zugang.umleitungsziel(await zugang.senden(speichern, felder)), isNotNull);
    expect(geschrieben, ['Kapitel 5', 'ZZ Raster in 3']);
    expect(doppel.schreibversuche, [loeschen, speichern]);
    expect(doppel.lesezugriffe.where((z) => z.was.startsWith('/mod/') || z.was.startsWith('/grade/')), isEmpty);
  });

  test('Abgelehnt: gezählt, ohne Wirkung und ohne Umleitung', () async {
    doppel.ablehnenAb = 1;
    expect(zugang.umleitungsziel(await zugang.aufrufen(loeschen)), isNull);
    expect(zugang.umleitungsziel(await zugang.senden(speichern, felder)), isNull);
    expect(geschrieben, isEmpty);
    expect(doppel.schreibversuche, hasLength(2));
  });

  test('Ohne Antwort: gezählt, der Aufrufer erfährt einen Fehler', () async {
    doppel.ohneAntwortAb = 1;
    await expectLater(zugang.aufrufen(loeschen), throwsA(anything));
    expect(doppel.schreibversuche, [loeschen]);
    expect(geschrieben, isEmpty);
  });
}
