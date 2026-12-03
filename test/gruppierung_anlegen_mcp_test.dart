// gruppierung_anlegen über MCP gegen das Moodle-Doppel: die Falltabelle der
// Schreibwerkzeuge (#230, #231). Das Werkzeug nimmt keine Nummer eines
// bestehenden Objekts, also gibt es keine Namensprüfung. Fälle mit `skip`
// warten auf den Basispfad in den Formularzielen.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/gruppierung_doppel.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _neu = 'ZZ Neu';
const _gruppeNeu = 'ZZ Gruppe N';
const _speichern = '/group/grouping.php?courseid=12';
const _gruppeSpeichern = '/group/group.php?courseid=12';

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late GruppierungDoppel doppel;
  late SchreibPruefstand stand;

  // Unter einem Basispfad speichert das Werkzeug heute nichts: Der Basispfad
  // steht doppelt im Ziel der Formulare, und die Positivliste sperrt es (E40).
  final unterOrdner = basispfad.isEmpty ? null : 'Basispfad #229';

  // Anlegen fragt erst auf „alle" (E20).
  setUp(() async {
    doppel = GruppierungDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel, stufe: Bestaetigungen.alle);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> auftrag({String name = _neu, List<String> gruppen = const [gruppeA, _gruppeNeu]}) =>
      {'kurs': MoodleDoppel.kurs, 'name': name, 'gruppen': gruppen};

  /// Ergänzt die bestehende Gruppierung um eine Gruppe: ein einziger Schreibschritt.
  Map<String, Object?> ergaenzen() => auftrag(name: altName, gruppen: [gruppeA]);
  const zuordnen = '/group/assign.php?id=$altId';

  test('Abgelehnte Freigabe: nichts wird geschrieben, nichts gesperrt', () async {
    final a = await stand.mitFreigabe('gruppierung_anlegen', auftrag(), ja: false);
    expect(a.anfrage.titel, 'Gruppierung anlegen?');
    expect(a.anfrage.ab, Bestaetigungen.alle);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Abgelehnte Freigabe antwortet wie jedes Schreibwerkzeug', () async {
    final a = await stand.mitFreigabe('gruppierung_anlegen', auftrag(), ja: false);
    expect(a.antwort, abgelehnt);
  });

  test('Freigegeben: Gruppierung, Gruppe und Zuordnung geschrieben, zurückgelesen, verified', () async {
    final a = await stand.mitFreigabe('gruppierung_anlegen', auftrag(), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.schreibversuche, [_speichern, _gruppeSpeichern, startsWith('/group/assign.php?id=')]);
    expect(doppel.gruppenIn(_neu), [gruppeA, _gruppeNeu]);
    expect(stand.sperren, isEmpty);
  }, skip: unterOrdner);

  test('Stufe „mittel": Anlegen ohne Freigabe', () async {
    stand.freigaben.stufe = Bestaetigungen.mittel;
    final antwort = await stand.ohneFreigabe('gruppierung_anlegen', ergaenzen());
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
  }, skip: unterOrdner);

  test('Moodle meldet Erfolg ohne Wirkung: die Antwort nennt die Abweichung', () async {
    doppel.schreibenOhneWirkung = true;
    final a = await stand.mitFreigabe('gruppierung_anlegen', ergaenzen(), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('In der Gruppierung fehlen: $gruppeA'));
    expect(stand.sperren, isEmpty);
  }, skip: unterOrdner);

  group('Stand während der Freigabe geändert: Abbruch vor dem ersten Schreiben', () {
    Future<void> abbruch(Map<String, Object?> args, void Function() vonHand) async {
      final a = await stand.mitFreigabe('gruppierung_anlegen', args, ja: true, waehrenddessen: vonHand);
      expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
      // Abgebrochen wegen des Stands, nicht erst an der Positivliste.
      expect(a.antwort, isNot(startsWith('Gesperrt:')));
      expect(a.antwort, isNot(contains('verified: true')));
      expect(stand.sperren, isEmpty);
    }

    test('die Gruppierung wurde inzwischen angelegt',
        () => abbruch(auftrag(), () => doppel.gruppierungAnlegen(_neu)));

    test('die zu ergänzende Gruppierung wurde umbenannt',
        () => abbruch(ergaenzen(), () => doppel.gruppierungUmbenennen(altId, 'ZZ Von Hand')));
  });

  group('Fehler von Moodle vor dem Senden: nichts gefragt, geschrieben oder gesperrt', () {
    Future<void> fehler(String seite) async {
      doppel.lesenScheitert.add(seite);
      final antwort = await stand.ohneFreigabe('gruppierung_anlegen', auftrag());
      expect(antwort, isNot(contains('verified: true')));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    }

    test('Formular einer Gruppierung', () => fehler('/group/grouping.php'));

    test('Übersicht der Gruppierungen', () => fehler('/group/groupings.php'));

    test('gruppierungen_lesen meldet die Fehlerseite statt eines Kurses ohne Gruppierungen', () async {
      doppel.lesenScheitert.add('/group/groupings.php');
      final antwort = await stand.ohneFreigabe('gruppierungen_lesen', {'kurs': MoodleDoppel.kurs});
      expect(antwort, contains('HTTP 500'));
      expect(antwort, isNot(startsWith('Gruppierungen in')));
    });
  });

  test('Beim Senden abgelehnt: keine Sperre, keine Wiederholung', () async {
    doppel.ablehnenAb = 1;
    final a = await stand.mitFreigabe('gruppierung_anlegen', auftrag(), ja: true);
    expect(doppel.schreibversuche, [_speichern]);
    expect(a.antwort, contains('nicht angenommen: ZZ abgelehnt'));
    expect(stand.sperren, isEmpty);
  }, skip: unterOrdner);

  test('Keine Antwort beim Senden: ein Versuch, keine Wiederholung', () async {
    doppel.ohneAntwortAb = 1;
    final a = await stand.mitFreigabe('gruppierung_anlegen', auftrag(), ja: true);
    expect(doppel.schreibversuche, [_speichern]);
    expect(a.antwort, isNot(contains('verified: true')));
  }, skip: unterOrdner);

  test('Keine Antwort beim Senden: Ausgang unklar, die Gruppierung ist gesperrt', () async {
    doppel.ohneAntwortAb = 1;
    await stand.mitFreigabe('gruppierung_anlegen', auftrag(), ja: true);
    expect(stand.sperren, hasLength(1));
    // Ein zweiter Auftrag fragt nicht und schreibt nicht.
    final zweite = await stand.ohneFreigabe('gruppierung_anlegen', auftrag());
    expect(zweite, contains('aendern_status'));
    expect(doppel.schreibversuche, hasLength(1));
  }, skip: unterOrdner);

  test('Keine Antwort beim Zurücklesen: kein verified, keine Wiederholung', () async {
    doppel.ruecklesenAbreissenAb = 1;
    final a = await stand.mitFreigabe('gruppierung_anlegen', ergaenzen(), ja: true);
    expect(doppel.schreibversuche, [zuordnen]);
    expect(a.antwort, isNot(contains('verified: true')));
  }, skip: unterOrdner);

  test('Keine Antwort beim Zurücklesen: die Gruppierung ist gesperrt', () async {
    doppel.ruecklesenAbreissenAb = 1;
    await stand.mitFreigabe('gruppierung_anlegen', ergaenzen(), ja: true);
    expect(stand.sperren, hasLength(1));
  }, skip: unterOrdner);

  test('Keine Antwort beim Zurücklesen nach mehreren Schritten: kein verified', () async {
    doppel.ruecklesenAbreissenAb = 3;
    final a = await stand.mitFreigabe('gruppierung_anlegen', auftrag(), ja: true);
    expect(doppel.schreibversuche, hasLength(3));
    expect(doppel.gelesenNach(3), ['/group/groupings.php']);
    expect(a.antwort, isNot(contains('verified: true')));
  }, skip: unterOrdner);

  test('Zweiter von drei Schritten scheitert: der dritte wird nicht versucht', () async {
    doppel.ablehnenAb = 2;
    final a = await stand.mitFreigabe('gruppierung_anlegen', auftrag(), ja: true);
    expect(doppel.schreibversuche, [_speichern, _gruppeSpeichern]);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(stand.sperren, isEmpty);
  }, skip: unterOrdner);

  test('Zweiter von drei Schritten scheitert: zurückgelesen und berichtet', () async {
    doppel.ablehnenAb = 2;
    final a = await stand.mitFreigabe('gruppierung_anlegen', auftrag(), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(doppel.schreibversuche, hasLength(2));
    expect(doppel.gelesenNach(2), contains('/group/assign.php'));
    // Der zurückgelesene Stand: Die Gruppierung steht, ihre Gruppen fehlen.
    expect(a.antwort, allOf(contains(_neu), contains(gruppeA), contains(_gruppeNeu)));
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
  }, skip: unterOrdner);

  test('Eine Meldung ohne das Formular belegt keine Ablehnung: Ausgang unklar, gesperrt', () async {
    doppel
      ..ablehnenAb = 1
      ..ablehnungOhneFormular = true;
    final a = await stand.mitFreigabe('gruppierung_anlegen', auftrag(), ja: true);
    expect(doppel.schreibversuche, [_speichern]);
    expect(a.antwort, contains('verified: false'));
    expect(stand.sperren, hasLength(1));
  }, skip: unterOrdner);

  test('Ohne Gruppierung im Kurs: Eine vorhandene Gruppe wird nur zugeordnet, nicht neu angelegt', () async {
    doppel.gruppierungen.clear();
    final a = await stand.mitFreigabe('gruppierung_anlegen', auftrag(), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(a.antwort, contains('Neu angelegte Gruppen: $_gruppeNeu.'));
    expect(doppel.schreibversuche, [_speichern, _gruppeSpeichern, startsWith('/group/assign.php?id=')]);
    expect(doppel.gruppenIn(_neu), [gruppeA, _gruppeNeu]);
  }, skip: unterOrdner);

  test('Stufe „keine": ohne Freigabe geschrieben, in Antwort und Protokoll vermerkt', () async {
    stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await stand.ohneFreigabe('gruppierung_anlegen', auftrag());
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): Gruppierung anlegen?')));
  }, skip: unterOrdner);
}
