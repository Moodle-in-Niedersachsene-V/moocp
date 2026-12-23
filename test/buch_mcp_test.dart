// Die vier schreibenden Buchwerkzeuge über MCP gegen das Moodle-Doppel: die
// Falltabelle der Schreibwerkzeuge (#230, #231).
//
// Bei Werkzeugen ohne `aktionen` zählt <n> in „Aktion <n>: …" die
// Schreibschritte in der Reihenfolge, in der sie gesendet werden; die
// Beschreibung nennt Objekt und Schritt (#243).
//
// buchkapitel_anlegen sendet ein Formular, dessen Ziel wie in Moodle die ganze
// Adresse ist. Die übrigen drei schreiben über Links.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/buch_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _druckansicht = '/mod/book/tool/print/index.php';
const _ausgang = [11, 12, 13, 14, 15];

late BuchDoppel _doppel;
late SchreibPruefstand _stand;

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      setUp(() async {
        _doppel = BuchDoppel(basispfad: basispfad);
        _stand = await SchreibPruefstand.starten(_doppel);
      });
      tearDown(() => _stand.stoppen());

      group('buchkapitel_anlegen', _anlegen);
      group('buchkapitel_loeschen', _loeschen);
      group('buchkapitel_verschieben', _verschieben);
      group('buch_ordnen', _ordnen);
      group('buch_lesen', _lesen);
      group('buchkapitel_sichtbarkeit_setzen', _sichtbarkeit);
    });
  }
}

String _verschiebeschritt(int kapitel) => '/mod/book/move.php?id=104&chapterid=$kapitel&up=1&sesskey=sk23';

/// Die Fälle, die für jedes Buchwerkzeug gleich aussehen. [schreiben] sind die
/// Schreibschritte, die Moodle sieht, [nachher] die Kapitel danach.
void _gemeinsam({
  required String werkzeug,
  required Map<String, Object?> auftrag,
  required String frage,
  required List<String> schreiben,
  required List<int> nachher,
}) {
  test('Abgelehnte Freigabe: nichts wird geschrieben, nichts gesperrt', () async {
    final a = await _stand.mitFreigabe(werkzeug, auftrag, ja: false);
    expect(a.anfrage.titel, frage);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
    expect(_doppel.ids, _ausgang);
  });

  test('Abgelehnte Freigabe antwortet wie jedes Schreibwerkzeug', () async {
    final a = await _stand.mitFreigabe(werkzeug, auftrag, ja: false);
    expect(a.antwort, abgelehnt);
  });

  test('Freigegeben: geschrieben, zurückgelesen, verified', () async {
    final a = await _stand.mitFreigabe(werkzeug, auftrag, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.schreibversuche, schreiben);
    expect(_doppel.gelesenNach(schreiben.length), contains(_druckansicht));
    expect(_doppel.ids, nachher);
    expect(_stand.sperren, isEmpty);
  });

  test('Moodle meldet Erfolg ohne Wirkung: nicht verified, nichts gesperrt', () async {
    _doppel.schreibenOhneWirkung = true;
    final a = await _stand.mitFreigabe(werkzeug, auftrag, ja: true);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_stand.sperren, isEmpty);
  });

  test('Fehler von Moodle vor dem Senden: nichts geschrieben, nichts gesperrt', () async {
    _doppel.lesenScheitert.add(_druckansicht);
    final antwort = await _stand.ohneFreigabe(werkzeug, auftrag);
    expect(antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Keine Antwort beim Senden: ein Versuch, keine Wiederholung', () async {
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe(werkzeug, auftrag, ja: true);
    expect(_doppel.schreibversuche, schreiben.take(1));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Senden: Ausgang unklar, das Buch ist gesperrt', () async {
    _doppel.ohneAntwortAb = 1;
    await _stand.mitFreigabe(werkzeug, auftrag, ja: true);
    expect(_stand.sperren, hasLength(1));
    // Ein zweiter Auftrag fragt nicht und schreibt nicht.
    final zweite = await _stand.ohneFreigabe(werkzeug, auftrag);
    expect(zweite, contains('aendern_status'));
    expect(_doppel.schreibversuche, hasLength(1));
  });

  test('Keine Antwort beim Zurücklesen: kein verified, keine Wiederholung', () async {
    _doppel.ruecklesenAbreissenAb = schreiben.length;
    final a = await _stand.mitFreigabe(werkzeug, auftrag, ja: true);
    expect(_doppel.schreibversuche, schreiben);
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Zurücklesen: das Buch ist gesperrt', () async {
    _doppel.ruecklesenAbreissenAb = schreiben.length;
    await _stand.mitFreigabe(werkzeug, auftrag, ja: true);
    expect(_stand.sperren, hasLength(1));
  });

  test('Stufe „keine": ohne Freigabe geschrieben, in Antwort und Protokoll vermerkt', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await _stand.ohneFreigabe(werkzeug, auftrag);
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(_stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): $frage')));
  });
}

/// Ändert den Stand während der offenen Freigabe: Dann wird nichts geschrieben.
Future<void> _abbruch(String werkzeug, Map<String, Object?> args, void Function() vonHand) async {
  final a = await _stand.mitFreigabe(werkzeug, args, ja: true, waehrenddessen: vonHand);
  expect(_doppel.schreibversuche, isEmpty, reason: a.antwort);
  expect(a.antwort, isNot(contains('verified: true')));
  expect(_stand.sperren, isEmpty);
}

Future<void> _falscherTitel(String werkzeug, Map<String, Object?> args) async {
  final antwort = await _stand.ohneFreigabe(werkzeug, {...args, 'titel': 'ZZ Anderes'});
  expect(antwort, contains('Abgebrochen, nichts geändert'));
  expect(_doppel.schreibversuche, isEmpty);
  expect(_stand.sperren, isEmpty);
}

/// Der eine Schreibschritt wird abgelehnt.
Future<void> _abgelehntBeimSenden(String werkzeug, Map<String, Object?> args, String schritt) async {
  _doppel.ablehnenAb = 1;
  final a = await _stand.mitFreigabe(werkzeug, args, ja: true);
  expect(_doppel.schreibversuche, [schritt]);
  expect(a.antwort, isNot(contains('verified: true')));
  expect(_stand.sperren, isEmpty);
  expect(_doppel.ids, _ausgang);
}

/// Ein Ordner im Arbeitsordner mit dem Inhalt eines neuen Kapitels.
Future<String> _quelle(String html) async {
  // Den Arbeitsordner verrät die App nur über eine Antwort.
  final gelesen = await _stand.ohneFreigabe('buch_lesen', {'cmid': buchCmid});
  final buchordner = RegExp(r'gelesen nach (.+?buch-\d+)').firstMatch(gelesen)![1]!;
  final quelle = Directory('${Directory(buchordner).parent.path}/zz-kapitel')..createSync();
  File('${quelle.path}/content_editor.html').writeAsStringSync(html);
  return quelle.path;
}

void _anlegen() {
  const auftrag = {'cmid': buchCmid, 'titel': 'ZZ Neu'};
  const schritt = '/mod/book/edit.php';

  _gemeinsam(
    werkzeug: 'buchkapitel_anlegen',
    auftrag: auftrag,
    frage: 'Kapitel in sichtbarem Buch anlegen?',
    schreiben: [schritt],
    nachher: [..._ausgang, 100],
  );

  test('Beim Senden abgelehnt: nicht verified, keine Sperre, keine Wiederholung', () async {
    await _abgelehntBeimSenden('buchkapitel_anlegen', auftrag, schritt);
  });

  test('HTTP 403 beim Anlegen: keine Sperre und keine Wiederholung', () async {
    _doppel.ablehnenSeitenStatus = HttpStatus.forbidden;
    await _abgelehntBeimSenden('buchkapitel_anlegen', auftrag, schritt);
  });

  test('Moodle fügt das Kapitel ein und antwortet HTTP 404: gesperrt, kein zweiter POST', () async {
    _doppel.fehlerNachAnlegen = true;
    final a = await _stand.mitFreigabe('buchkapitel_anlegen', auftrag, ja: true);
    expect(a.antwort, contains('HTTP 404'));
    expect(a.antwort, contains('verified: false'));
    expect(_doppel.ids, [..._ausgang, 100]);
    expect(_stand.sperren, hasLength(1));
    final zweite = await _stand.ohneFreigabe('buchkapitel_anlegen', auftrag);
    expect(zweite, contains('aendern_status'));
    expect(_doppel.schreibversuche, [schritt]);
  });

  test('Abgelaufene Sitzung beim Absenden: neu angemeldet, genau einmal neu gesendet', () async {
    _doppel.sitzungAbgelaufenBei.add(1);
    final a = await _stand.mitFreigabe('buchkapitel_anlegen', auftrag, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.schreibversuche, [schritt, schritt]);
    expect(_doppel.ids, [..._ausgang, 100]);
    expect(_stand.sperren, isEmpty);
  });

  Future<({List<String> dialoge, List<Uri?> oeffnen, String antwort})> anlegenMitDialogen() async {
    final titel = <String>[];
    final oeffnen = <Uri?>[];
    void entscheiden() {
      final f = _stand.freigaben.aktuell;
      if (f == null) return;
      titel.add(f.titel);
      oeffnen.add(f.oeffnen);
      scheduleMicrotask(() => _stand.freigaben.entscheiden(titel.length == 1));
    }

    final quelle = await _quelle('<p>ZZ neuer Inhalt</p>');
    _stand.freigaben.addListener(entscheiden);
    try {
      final antwort = await _stand.client.tool('buchkapitel_anlegen', {...auftrag, 'ordner': quelle});
      return (dialoge: titel, oeffnen: oeffnen, antwort: antwort);
    } finally {
      _stand.freigaben.removeListener(entscheiden);
    }
  }

  const anlegedialog = 'Kapitel in sichtbarem Buch anlegen?';
  const uebergabe = 'Bitte selbst in Moodle speichern';

  test('Schutzdienst hält das Anlegen an: Platzhalter angelegt, Inhalt an die Lehrkraft übergeben', () async {
    _doppel.schutzBei.add(1);
    final a = await anlegenMitDialogen();
    expect(a.dialoge, [anlegedialog, uebergabe]);
    expect(a.antwort, contains('MIT PLATZHALTER'));
    expect(_doppel.schreibversuche, [schritt, schritt]);
    expect(_doppel.kapitel.last.html, '<p>Inhalt folgt.</p>');
    expect(_stand.sperren, isEmpty);
  });

  test('Schutzdienst hält das Anlegen an: die Übergabe öffnet das neue Kapitel unter der Instanz', () async {
    _doppel.schutzBei.add(1);
    final a = await anlegenMitDialogen();
    // Der Anlegedialog öffnet nichts, erst die Übergabe.
    expect(a.oeffnen, [null, Uri.parse('${_doppel.basis}/mod/book/edit.php?cmid=$buchCmid&id=100')]);
  });

  test('Platzhalter abgelehnt, fremdes Kapitel hinzugekommen: keine Übergabe', () async {
    _doppel.schutzBei.add(1);
    _doppel.ablehnenAb = 2;
    _doppel.beiAbgelehntemAnlegen = () => _doppel.kapitel.add(BuchDoppel.neuesKapitel(21, 'ZZ Von Hand'));
    final a = await anlegenMitDialogen();
    expect(a.dialoge, [anlegedialog]);
    expect(a.antwort, contains('ZZ Prüffehler'));
    expect(a.antwort, contains('verified: false'));
    expect(_doppel.schreibversuche, [schritt, schritt]);
    expect(_doppel.ids, [..._ausgang, 21]);
    expect(_stand.sperren, isEmpty);
  });

  test('Sitzung läuft beim Platzhalter-POST ab: nach Anmeldung genau einmal neu gesendet', () async {
    _doppel.schutzBei.add(1);
    _doppel.sitzungAbgelaufenBei.add(2);
    final a = await anlegenMitDialogen();
    expect(a.dialoge, [anlegedialog, uebergabe]);
    expect(_doppel.schreibversuche, [schritt, schritt, schritt]);
    expect(_doppel.ids, [..._ausgang, 100]);
    expect(_doppel.kapitel.last.html, '<p>Inhalt folgt.</p>');
    expect(_stand.sperren, isEmpty);
  });

  test('Schutzdienst hält auch den Platzhalter an: nichts angelegt, nichts gesperrt', () async {
    _doppel.schutzBei.addAll([1, 2]);
    final a = await _stand.mitFreigabe('buchkapitel_anlegen', auftrag, ja: true);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, [schritt, schritt]);
    expect(_doppel.ids, _ausgang);
    expect(_stand.sperren, isEmpty);
  });

  test('Mit Inhalt aus einem Ordner, als Unterkapitel hinter einem Kapitel', () async {
    final quelle = await _quelle('<p>ZZ neuer Inhalt</p>');
    final a = await _stand.mitFreigabe(
        'buchkapitel_anlegen', {...auftrag, 'ordner': quelle, 'nach_kapitel_id': 13, 'unterkapitel': true}, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.ids, [11, 12, 13, 100, 14, 15]);
    expect(_doppel.kapitel[3], (id: 100, titel: 'ZZ Neu', unter: true, html: '<p>ZZ neuer Inhalt</p>'));
  });

  test('Das erste Kapitel eines leeren Buchs', () async {
    _doppel.kapitel.clear();
    final a = await _stand.mitFreigabe('buchkapitel_anlegen', auftrag, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.ids, [100]);
  });

  test('Verborgenes Buch: auf Stufe „mittel" ohne Freigabe angelegt', () async {
    _doppel.aktivitaet(buchCmid, 'book', buchName);
    final antwort = await _stand.ohneFreigabe('buchkapitel_anlegen', auftrag);
    expect(antwort, contains('verified: true'));
  });

  test('Moodle meldet Erfolg ohne Wirkung: die Antwort sagt verified: false', () async {
    _doppel.schreibenOhneWirkung = true;
    final a = await _stand.mitFreigabe('buchkapitel_anlegen', auftrag, ja: true);
    expect(a.antwort, contains('verified: false'));
  });

  group('Stand während der Freigabe geändert: Abbruch vor dem Schreiben', () {
    test(
        'Kapitel dazugekommen',
        () => _abbruch('buchkapitel_anlegen', auftrag,
            () => _doppel.kapitel.add(BuchDoppel.neuesKapitel(21, 'ZZ Von Hand'))));

    test(
        'Kapitel, hinter dem eingefügt wird, umbenannt',
        () => _abbruch('buchkapitel_anlegen', {...auftrag, 'nach_kapitel_id': 13},
            () => _doppel.umbenennenKapitel(13, 'ZZ Von Hand')));
  });

  _verborgeneKapitel('buchkapitel_anlegen', auftrag, [..._ausgang, 100]);
}

/// Verborgene Kapitel stehen im Inhaltsverzeichnis: Die Positionen bleiben
/// belegt. [nachher] sind die Kapitel danach, wenn [id] verborgen ist.
void _verborgeneKapitel(String werkzeug, Map<String, Object?> auftrag, List<int> nachher) {
  for (final id in [12, 15]) {
    test('works with hidden chapter $id', () async {
      _doppel.verborgeneKapitel.add(id);
      final a = await _stand.mitFreigabe(werkzeug, auftrag, ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(_doppel.ids, nachher);
      expect(_doppel.verborgeneKapitel, {id});
      expect(_stand.sperren, isEmpty);
    });
  }

  test('table of contents without hidden chapters: nothing asked or written', () async {
    _doppel.verborgeneKapitel.add(12);
    _doppel.verzeichnisOhneVerborgene = true;
    final antwort = await _stand.ohneFreigabe(werkzeug, auftrag);
    expect(antwort, contains('vollständige Kapitelliste'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Kapitel während der Freigabe verborgen: Abbruch vor dem Schreiben',
      () => _abbruch(werkzeug, auftrag, () => _doppel.verborgeneKapitel.add(12)));
}

void _loeschen() {
  const auftrag = {'cmid': buchCmid, 'kapitel_id': 11, 'titel': 'ZZ Eins'};
  const schritt = '/mod/book/delete.php?id=104&chapterid=11&confirm=1&sesskey=sk23';

  _gemeinsam(
    werkzeug: 'buchkapitel_loeschen',
    auftrag: auftrag,
    frage: 'Buchkapitel endgültig löschen?',
    schreiben: [schritt],
    nachher: [13, 14, 15],
  );

  test('Falscher Titel: nichts wird gefragt oder geschrieben',
      () => _falscherTitel('buchkapitel_loeschen', auftrag));

  test('Beim Senden abgelehnt: nicht verified, keine Sperre, keine Wiederholung',
      () => _abgelehntBeimSenden('buchkapitel_loeschen', auftrag, schritt));

  test('Anderer HTTP-Fehler beim Senden: Ausgang unklar, das Buch ist gesperrt', () async {
    _doppel.ablehnenAb = 1;
    _doppel.ablehnenSeitenStatus = HttpStatus.internalServerError;
    _doppel.ruecklesenAbreissenAb = 1;
    final a = await _stand.mitFreigabe('buchkapitel_loeschen', auftrag, ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));
  });

  test('Eine Seite ohne Druckansicht beim Zurücklesen bestätigt keine Löschung', () async {
    _doppel.kapitel.removeRange(2, _doppel.kapitel.length);
    final liste = _doppel.seiten[_druckansicht]!;
    _doppel.seiten[_druckansicht] =
        (q) => _doppel.schreibversuche.isEmpty ? liste(q) : '<div id="region-main">ZZ Hinweis</div>';
    final a = await _stand.mitFreigabe('buchkapitel_loeschen', auftrag, ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));
  });

  test('Das letzte Kapitel gelöscht: die leere Druckansicht bestätigt es', () async {
    _doppel.kapitel.removeRange(2, _doppel.kapitel.length);
    final a = await _stand.mitFreigabe('buchkapitel_loeschen', auftrag, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.ids, isEmpty);
  });

  for (final amEnde in [false, true]) {
    test('deletes a hidden subchapter with its chapter (${amEnde ? 'end of book' : 'before next chapter'})',
        () async {
      if (amEnde) _doppel.kapitel.removeRange(2, _doppel.kapitel.length);
      _doppel.verborgeneKapitel.add(12);
      final a = await _stand.mitFreigabe('buchkapitel_loeschen', auftrag, ja: true);
      expect(a.anfrage.punkte.join(' '), contains('ZZ Eins a'));
      expect(a.antwort, contains('verified: true'));
      expect(_doppel.ids, amEnde ? <int>[] : [13, 14, 15]);
    });
  }

  test('content of a hidden chapter changed during approval: nothing written', () async {
    _doppel.verborgeneKapitel.add(12);
    await _abbruch('buchkapitel_loeschen', auftrag, () => _doppel.inhaltAendern(12, '<p>ZZ von Hand</p>'));
  });

  group('Stand während der Freigabe geändert: Abbruch vor dem Schreiben', () {
    test('Inhalt des Kapitels geändert',
        () => _abbruch('buchkapitel_loeschen', auftrag, () => _doppel.inhaltAendern(11, '<p>ZZ von Hand</p>')));

    test('Inhalt eines mitgelöschten Unterkapitels geändert',
        () => _abbruch('buchkapitel_loeschen', auftrag, () => _doppel.inhaltAendern(12, '<p>ZZ von Hand</p>')));

    test('Kapitel umbenannt',
        () => _abbruch('buchkapitel_loeschen', auftrag, () => _doppel.umbenennenKapitel(11, 'ZZ Von Hand')));

    test(
        'Kapitel hat ein weiteres Unterkapitel bekommen',
        () => _abbruch('buchkapitel_loeschen', auftrag,
            () => _doppel.kapitel.insert(2, BuchDoppel.neuesKapitel(21, 'ZZ Von Hand', unter: true))));

    test('Ein mitbetroffenes Unterkapitel wurde verborgen',
        () => _abbruch('buchkapitel_loeschen', auftrag, () => _doppel.verborgeneKapitel.add(12)));
  });
}

void _verschieben() {
  const auftrag = {'cmid': buchCmid, 'kapitel_id': 13, 'titel': 'ZZ Zwei', 'richtung': 'hoch'};
  const dreiSchritte = {'cmid': buchCmid, 'kapitel_id': 15, 'titel': 'ZZ Vier', 'richtung': 'hoch', 'schritte': 3};

  _gemeinsam(
    werkzeug: 'buchkapitel_verschieben',
    auftrag: auftrag,
    frage: 'Buchkapitel verschieben?',
    schreiben: [_verschiebeschritt(13)],
    nachher: [13, 11, 12, 14, 15],
  );

  test('Falscher Titel: nichts wird gefragt oder geschrieben',
      () => _falscherTitel('buchkapitel_verschieben', auftrag));

  test('Schon ganz oben: nichts bewegt, nicht verified', () async {
    final a = await _stand.mitFreigabe(
        'buchkapitel_verschieben', {...auftrag, 'kapitel_id': 11, 'titel': 'ZZ Eins'}, ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(_doppel.ids, _ausgang);
    expect(_stand.sperren, isEmpty);
  });

  test('Unterkapitel an die erste Stelle: Abbruch ohne Freigabe', () async {
    final antwort = await _stand.ohneFreigabe(
        'buchkapitel_verschieben', {...auftrag, 'kapitel_id': 12, 'titel': 'ZZ Eins a'});
    expect(antwort, contains('zu_hauptkapitel_ok'));
    expect(_doppel.schreibversuche, isEmpty);
  });

  test('Beim Senden abgelehnt: nicht verified, keine Sperre, keine Wiederholung',
      () => _abgelehntBeimSenden('buchkapitel_verschieben', auftrag, _verschiebeschritt(13)));

  group('Stand während der Freigabe geändert: Abbruch vor dem ersten Schreiben', () {
    test('Kapitel umbenannt',
        () => _abbruch('buchkapitel_verschieben', auftrag, () => _doppel.umbenennenKapitel(13, 'ZZ Von Hand')));

    test('Reihenfolge geändert', () => _abbruch('buchkapitel_verschieben', auftrag, () => _doppel.hochVonHand(14)));
  });

  test('Zweiter von drei Schritten abgelehnt: keine Sperre', () async {
    _doppel.ablehnenAb = 2;
    await _stand.mitFreigabe('buchkapitel_verschieben', dreiSchritte, ja: true);
    expect(_doppel.ids, [11, 12, 13, 15, 14]);
    expect(_stand.sperren, isEmpty);
  });

  test('Zweiter von drei Schritten abgelehnt: der dritte wird nicht versucht, Bericht je Schritt', () async {
    _doppel.ablehnenAb = 2;
    // Nur HTTP 403 belegt die Ablehnung eines Aufrufs per Link.
    _doppel.ablehnenSeitenStatus = HttpStatus.forbidden;
    final a = await _stand.mitFreigabe('buchkapitel_verschieben', dreiSchritte, ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(_doppel.schreibversuche, hasLength(2));
    expect(_doppel.gelesenNach(2), contains(_druckansicht));
    erwarteStatusJeAktion(
        a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
  });

  test('Zweiter von drei Schritten ohne Antwort: kein verified, keine Wiederholung', () async {
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('buchkapitel_verschieben', dreiSchritte, ja: true);
    expect(_doppel.schreibversuche, hasLength(2));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Zweiter von drei Schritten ohne Antwort: berichtet und gesperrt', () async {
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('buchkapitel_verschieben', dreiSchritte, ja: true);
    erwarteStatusJeAktion(
        a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar, AktionsStatus.nichtVersucht]);
    expect(_stand.sperren, hasLength(1));
  });

  _verborgeneKapitel('buchkapitel_verschieben', auftrag, [13, 11, 12, 14, 15]);
}

/// Jede der [anzahl] Zeilen „Aktion `n`: …" in [antwort] nennt [titel].
void _erwarteKapitelJeAktion(String antwort, String titel, int anzahl) {
  for (var n = 1; n <= anzahl; n++) {
    expect(const LineSplitter().convert(antwort).where((z) => z.startsWith('Aktion $n:')).single, contains(titel),
        reason: 'Kapitel in Aktion $n:\n$antwort');
  }
}

void _ordnen() {
  const auftrag = {
    'cmid': buchCmid,
    'reihenfolge': [13, 11, 14, 15]
  };
  // „ZZ Vier" nach vorn: drei Schritte.
  const dreiSchritte = {
    'cmid': buchCmid,
    'reihenfolge': [15, 11, 13, 14]
  };

  _gemeinsam(
    werkzeug: 'buch_ordnen',
    auftrag: auftrag,
    frage: 'Buch neu ordnen?',
    schreiben: [_verschiebeschritt(13)],
    nachher: [13, 11, 12, 14, 15],
  );

  test('Die Reihenfolge stimmt schon: weder Freigabe noch Schreiben', () async {
    final antwort = await _stand.ohneFreigabe('buch_ordnen', {
      'cmid': buchCmid,
      'reihenfolge': [11, 13, 14, 15]
    });
    expect(antwort, contains('nichts geändert'));
    expect(_doppel.schreibversuche, isEmpty);
  });

  test('Beim Senden abgelehnt: nicht verified, keine Sperre, keine Wiederholung',
      () => _abgelehntBeimSenden('buch_ordnen', auftrag, _verschiebeschritt(13)));

  group('Stand während der Freigabe geändert: Abbruch vor dem ersten Schreiben', () {
    test(
        'Kapitel dazugekommen',
        () => _abbruch(
            'buch_ordnen', auftrag, () => _doppel.kapitel.add(BuchDoppel.neuesKapitel(21, 'ZZ Von Hand'))));

    test('Reihenfolge geändert', () => _abbruch('buch_ordnen', auftrag, () => _doppel.hochVonHand(15)));
  });

  test('Zweiter von drei Schritten abgelehnt: nicht verified, keine Sperre', () async {
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('buch_ordnen', dreiSchritte, ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, isEmpty);
  });

  test('Zweiter von drei Schritten abgelehnt: der dritte wird nicht versucht, Bericht je Schritt', () async {
    _doppel.ablehnenAb = 2;
    // Nur HTTP 403 belegt die Ablehnung eines Aufrufs per Link.
    _doppel.ablehnenSeitenStatus = HttpStatus.forbidden;
    final a = await _stand.mitFreigabe('buch_ordnen', dreiSchritte, ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(_doppel.schreibversuche, hasLength(2));
    expect(_doppel.gelesenNach(2), contains(_druckansicht));
    erwarteStatusJeAktion(
        a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert, AktionsStatus.nichtVersucht]);
    _erwarteKapitelJeAktion(a.antwort, 'ZZ Vier', 3);
  });

  test('Zweiter von drei Schritten ohne Antwort: kein verified, keine Wiederholung', () async {
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('buch_ordnen', dreiSchritte, ja: true);
    expect(_doppel.schreibversuche, hasLength(2));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Zweiter von drei Schritten ohne Antwort: berichtet und gesperrt', () async {
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('buch_ordnen', dreiSchritte, ja: true);
    erwarteStatusJeAktion(
        a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar, AktionsStatus.nichtVersucht]);
    _erwarteKapitelJeAktion(a.antwort, 'ZZ Vier', 3);
    expect(_stand.sperren, hasLength(1));
  });

  _verborgeneKapitel('buch_ordnen', auftrag, [13, 11, 12, 14, 15]);
}

void _lesen() {
  Future<String> lesen() => _stand.ohneFreigabe('buch_lesen', {'cmid': buchCmid});

  test('lists all chapters and marks hidden ones', () async {
    _doppel.verborgeneKapitel.addAll([13, 12]);
    final antwort = await lesen();
    expect(antwort, contains('5 Kapitel'));
    expect(antwort, contains('1. ZZ Eins [id 11]'));
    expect(antwort, contains('2.   ZZ Eins a [id 12] (verborgen)'));
    expect(antwort, contains('3. ZZ Zwei [id 13] (verborgen)'));
    final ordner = RegExp(r'gelesen nach (.+?buch-\d+)').firstMatch(antwort)![1]!;
    final json = jsonDecode(File('$ordner/kapitel.json').readAsStringSync()) as List;
    expect([for (final k in json) (k as Map)['verborgen']], [false, true, true, false, false]);
    expect(File('$ordner/kapitel-13/content_editor.html').existsSync(), isTrue);
  });

  test('a hidden first chapter keeps its id', () async {
    _doppel.verborgeneKapitel.add(11);
    expect(await lesen(), contains('1. ZZ Eins [id 11] (verborgen)'));
  });

  test('a single hidden chapter keeps its id', () async {
    _doppel.kapitel.removeRange(1, _doppel.kapitel.length);
    _doppel.verborgeneKapitel.add(11);
    expect(await lesen(), contains('1. ZZ Eins [id 11] (verborgen)'));
  });

  test('numbering is not part of the title', () async {
    _doppel.nummeriert = true;
    _doppel.verborgeneKapitel.add(12);
    final antwort = await lesen();
    expect(antwort, contains('ZZ Eins a [id 12] (verborgen)'));
    expect(antwort, isNot(contains('x. ZZ')));
  });

  test('reads the table of contents in edit mode', () async {
    _doppel.bearbeitungsmodus = true;
    _doppel.verborgeneKapitel.add(11);
    final antwort = await lesen();
    expect(antwort, contains('1. ZZ Eins [id 11] (verborgen)'));
    expect(antwort, contains('2.   ZZ Eins a [id 12] (verborgen)'));
    expect(antwort, contains('3. ZZ Zwei [id 13]'));
  });

  for (final edit in [false, true]) {
    test('reads absolute links in the table of contents (edit mode: $edit)', () async {
      _doppel.absoluteLinks = true;
      _doppel.bearbeitungsmodus = edit;
      expect(await lesen(), contains('3. ZZ Zwei [id 13]'));
    });
  }

  test('an empty book', () async {
    _doppel.kapitel.clear();
    expect(await lesen(), contains('0 Kapitel'));
  });
}

void _sichtbarkeit() {
  const werkzeug = 'buchkapitel_sichtbarkeit_setzen';
  Map<String, Object?> auftrag(int id, String titel, bool sichtbar) =>
      {'cmid': buchCmid, 'kapitel_id': id, 'titel': titel, 'sichtbar': sichtbar};
  String schritt(int id) => '/mod/book/show.php?id=104&chapterid=$id&sesskey=sk23';

  _gemeinsam(
    werkzeug: werkzeug,
    auftrag: auftrag(13, 'ZZ Zwei', false),
    frage: 'Buchkapitel verbergen?',
    schreiben: [schritt(13)],
    nachher: _ausgang,
  );

  test('hides a single chapter', () async {
    final a = await _stand.mitFreigabe(werkzeug, auftrag(12, 'ZZ Eins a', false), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.verborgeneKapitel, {12});
  });

  test('target state already reached: neither approval nor write', () async {
    _doppel.verborgeneKapitel.add(13);
    for (final (id, titel, sichtbar) in [(13, 'ZZ Zwei', false), (14, 'ZZ Drei', true)]) {
      final antwort = await _stand.ohneFreigabe(werkzeug, auftrag(id, titel, sichtbar));
      expect(antwort, contains('nichts geändert'));
    }
    expect(_doppel.schreibversuche, isEmpty);
  });

  test('wrong title: nothing asked or written', () => _falscherTitel(werkzeug, auftrag(13, 'ZZ Zwei', false)));

  test('hiding a chapter names its subchapters and hides them', () async {
    final a = await _stand.mitFreigabe(werkzeug, auftrag(11, 'ZZ Eins', false), ja: true);
    expect(a.anfrage.punkte.join(' '), contains('„ZZ Eins a"'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.verborgeneKapitel, {11, 12});
    expect(_doppel.schreibversuche, [schritt(11)]);
  });

  test('showing a chapter hides subchapters again that were hidden before', () async {
    _doppel.kapitel.insert(2, BuchDoppel.neuesKapitel(16, 'ZZ Eins b', unter: true));
    _doppel.verborgeneKapitel.add(12);
    await _stand.mitFreigabe(werkzeug, auftrag(11, 'ZZ Eins', false), ja: true);
    final a = await _stand.mitFreigabe(werkzeug, auftrag(11, 'ZZ Eins', true), ja: true);
    expect(a.anfrage.punkte.join(' '), allOf(contains('„ZZ Eins a"'), contains('„ZZ Eins b"')));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.verborgeneKapitel, {12});
    expect(_doppel.schreibversuche, [schritt(11), schritt(11), schritt(12)]);
  });

  test('hiding again after showing by hand announces no re-hiding', () async {
    _doppel.verborgeneKapitel.add(12);
    await _stand.mitFreigabe(werkzeug, auftrag(11, 'ZZ Eins', false), ja: true);
    _doppel.umschalten(11);
    final a = await _stand.mitFreigabe(werkzeug, auftrag(11, 'ZZ Eins', false), ja: true);
    expect(a.anfrage.punkte.join(' '), isNot(contains('wieder verborgen')));
    expect(a.antwort, contains('verified: true'));
  });

  test('showing a chapter hidden by hand shows all subchapters and says so', () async {
    _doppel.verborgeneKapitel.addAll([11, 12]);
    final a = await _stand.mitFreigabe(werkzeug, auftrag(11, 'ZZ Eins', true), ja: true);
    expect(a.anfrage.punkte.join(' '), contains('nicht bekannt'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.verborgeneKapitel, isEmpty);
  });

  test('moving a subchapter below a hidden chapter hides it and says so', () async {
    _doppel.verborgeneKapitel.add(13);
    final a = await _stand.mitFreigabe(
        'buchkapitel_verschieben',
        {'cmid': buchCmid, 'kapitel_id': 12, 'titel': 'ZZ Eins a', 'richtung': 'runter', 'elternwechsel_ok': true},
        ja: true);
    expect(a.anfrage.punkte.join(' '), contains('wird dabei verborgen'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.verborgeneKapitel, {12, 13});
  });

  test('a new subchapter below a hidden chapter is hidden', () async {
    _doppel.verborgeneKapitel.add(13);
    final antwort = await _stand.ohneFreigabe(
        'buchkapitel_anlegen', {'cmid': buchCmid, 'titel': 'ZZ Neu', 'nach_kapitel_id': 13, 'unterkapitel': true});
    expect(antwort, contains('verified: true'));
    expect(_doppel.verborgeneKapitel, {13, 100});
  });

  test('a subchapter cannot be shown below a hidden chapter', () async {
    _doppel.verborgeneKapitel.add(11);
    final antwort = await _stand.ohneFreigabe(werkzeug, auftrag(12, 'ZZ Eins a', true));
    expect(antwort, contains('„ZZ Eins"'));
    expect(_doppel.schreibversuche, isEmpty);
  });

  test('somebody else switches during approval: nothing written', () async {
    await _abbruch(werkzeug, auftrag(13, 'ZZ Zwei', false), () => _doppel.verborgeneKapitel.add(13));
  });

  test('asks from „mittel" even in a hidden book, like sichtbarkeit_setzen', () async {
    _doppel.aktivitaet(buchCmid, 'book', buchName);
    final a = await _stand.mitFreigabe(werkzeug, auftrag(13, 'ZZ Zwei', false), ja: true);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
  });
}
