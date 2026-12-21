// wikiseite_loeschen und wikiseite_schreiben über MCP gegen das Moodle-Doppel.
//
// Bei Werkzeugen ohne `aktionen` zählt <n> in „Aktion <n>: …“ die
// Schreibschritte in der Reihenfolge, in der sie gesendet werden; die
// Beschreibung nennt Objekt und Schritt.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';
import 'hilfen/wiki_doppel.dart';

const _neuerInhalt = '<p>ZZ neuer Inhalt</p>';

late WikiDoppel _doppel;
late SchreibPruefstand _stand;

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      setUp(() async {
        _doppel = WikiDoppel(basispfad: basispfad);
        _stand = await SchreibPruefstand.starten(_doppel);
      });
      tearDown(() => _stand.stoppen());

      group('wikiseite_loeschen', _loeschen);
      group('wikiseite_schreiben, vorhandene Seite', _ueberschreiben);
      group('wikiseite_schreiben, neue Seite', _anlegen);
      group('wikiseite_schreiben, Dateien', _dateien);
      group('wikiseite_schreiben, Wiki mit festem Format', _festesFormat);
    });
  }
}

/// Der Auftrag an wikiseite_schreiben; die Datei liegt im Arbeitsordner, den
/// die App nur über eine Antwort verrät.
Future<Map<String, Object?>> _schreibauftrag(String titel) async {
  final gelesen = await _stand.ohneFreigabe('wiki_lesen', {'cmid': wikiCmid});
  final wikiordner = RegExp(r'gelesen nach (.+?wiki-\d+)').firstMatch(gelesen)![1]!;
  final datei = File('${Directory(wikiordner).parent.path}/zz-seite.html')..writeAsStringSync(_neuerInhalt);
  return {'cmid': wikiCmid, 'titel': titel, 'datei': datei.path};
}

/// Die Fälle, die für jedes der drei Schreiben gleich aussehen. [auftrag]
/// baut den Aufruf, [schreiben] sind die Schreibschritte, die Moodle sieht,
/// [unveraendert] prüft den Stand des Wikis.
void _gemeinsam({
  required String werkzeug,
  required Future<Map<String, Object?>> Function() auftrag,
  required String frage,
  required List<String> schreiben,
  required void Function() unveraendert,
}) {
  test('Abgelehnte Freigabe: nichts wird geschrieben, nichts gesperrt', () async {
    final a = await _stand.mitFreigabe(werkzeug, await auftrag(), ja: false);
    expect(a.anfrage.titel, frage);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
    unveraendert();
  });

  test('Abgelehnte Freigabe antwortet wie jedes Schreibwerkzeug', () async {
    final a = await _stand.mitFreigabe(werkzeug, await auftrag(), ja: false);
    expect(a.antwort, abgelehnt);
  });

  test('Freigegeben: geschrieben, zurückgelesen, verified', () async {
    final a = await _stand.mitFreigabe(werkzeug, await auftrag(), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.schreibversuche, schreiben);
    expect(_doppel.gelesenNach(schreiben.length), contains('/mod/wiki/view.php'));
    expect(_stand.sperren, isEmpty);
  });

  test('Moodle meldet Erfolg ohne Wirkung: verified: false, nichts gesperrt', () async {
    _doppel.schreibenOhneWirkung = true;
    final a = await _stand.mitFreigabe(werkzeug, await auftrag(), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_stand.sperren, isEmpty);
  });

  test('Fehler von Moodle vor dem Senden: nichts geschrieben, nichts gesperrt', () async {
    final args = await auftrag();
    _doppel.lesenScheitert.add('/mod/wiki/view.php');
    final antwort = await _stand.ohneFreigabe(werkzeug, args);
    expect(antwort, isNot(contains('verified: true')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Beim Senden abgelehnt: nicht verified, keine Sperre, keine Wiederholung', () async {
    _doppel.ablehnenAb = 1;
    final a = await _stand.mitFreigabe(werkzeug, await auftrag(), ja: true);
    expect(_doppel.schreibversuche, schreiben.take(1));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_stand.sperren, isEmpty);
    unveraendert();
  });

  test('Keine Antwort beim Senden: ein Versuch, keine Wiederholung', () async {
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe(werkzeug, await auftrag(), ja: true);
    expect(_doppel.schreibversuche, schreiben.take(1));
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Senden: Ausgang unklar, das Wiki ist gesperrt', () async {
    final args = await auftrag();
    _doppel.ohneAntwortAb = 1;
    await _stand.mitFreigabe(werkzeug, args, ja: true);
    expect(_stand.sperren, hasLength(1));
    // Ein zweiter Auftrag fragt nicht und schreibt nicht.
    final zweite = await _stand.ohneFreigabe(werkzeug, args);
    expect(zweite, contains('aendern_status'));
    expect(_doppel.schreibversuche, hasLength(1));
  });

  test('Keine Antwort beim Zurücklesen: kein verified, keine Wiederholung', () async {
    _doppel.ruecklesenAbreissenAb = schreiben.length;
    final a = await _stand.mitFreigabe(werkzeug, await auftrag(), ja: true);
    expect(_doppel.schreibversuche, schreiben);
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Keine Antwort beim Zurücklesen: das Wiki ist gesperrt', () async {
    _doppel.ruecklesenAbreissenAb = schreiben.length;
    await _stand.mitFreigabe(werkzeug, await auftrag(), ja: true);
    expect(_stand.sperren, hasLength(1));
  });

  test('Stufe „keine“: ohne Freigabe geschrieben, in Antwort und Protokoll vermerkt', () async {
    final args = await auftrag();
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await _stand.ohneFreigabe(werkzeug, args);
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

void _loeschen() {
  Map<String, Object?> args({int seite = zweiteSeite, String titel = 'ZZ Zwei'}) =>
      {'cmid': wikiCmid, 'seite': seite, 'titel': titel};

  _gemeinsam(
    werkzeug: 'wikiseite_loeschen',
    auftrag: () async => args(),
    frage: 'Wikiseite endgültig löschen?',
    schreiben: ['/mod/wiki/admin.php?pageid=1&delete=2&option=1&listall=1&sesskey=sk23'],
    unveraendert: () => expect(_doppel.wikiseiten.keys, [startseite, zweiteSeite]),
  );

  test('Falscher Titel: nichts wird gefragt oder geschrieben', () async {
    final antwort = await _stand.ohneFreigabe('wikiseite_loeschen', args(titel: 'ZZ Anderes'));
    expect(antwort, contains('Abgebrochen, nichts geändert'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Fehler von Moodle vor dem Senden: die Antwort nennt die Seite nicht fehlend', () async {
    _doppel.lesenScheitert.add('/mod/wiki/view.php');
    final antwort = await _stand.ohneFreigabe('wikiseite_loeschen', args());
    expect(antwort, isNot(contains('gibt es in diesem Wiki nicht')));
  });

  test('Die Startseite wird nicht gelöscht', () async {
    final antwort = await _stand.ohneFreigabe('wikiseite_loeschen', args(seite: startseite, titel: 'ZZ Start'));
    expect(antwort, contains('Die Startseite wird nicht gelöscht'));
    expect(_doppel.schreibversuche, isEmpty);
  });

  test('Die Antwort nennt die Seiten, die auf die gelöschte verweisen', () async {
    final a = await _stand.mitFreigabe('wikiseite_loeschen', args(), ja: true);
    expect(a.antwort, contains('Verweise darauf gleich richtigstellen'));
    expect(a.antwort, contains('„ZZ Start“'));
  });

  for (final status in [HttpStatus.forbidden]) {
    test('Moodle lehnt mit HTTP $status ab, Rücklesen scheitert: keine Sperre', () async {
      _doppel.ablehnenAb = 1;
      _doppel.ablehnenSeitenStatus = status;
      _doppel.ruecklesenAbreissenAb = 1;
      final a = await _stand.mitFreigabe('wikiseite_loeschen', args(), ja: true);
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('HTTP $status'));
      expect(_doppel.wikiseiten.keys, [startseite, zweiteSeite]);
      expect(_doppel.schreibversuche, hasLength(1));
      expect(_doppel.gelesenNach(1), contains('/mod/wiki/view.php'));
      expect(_stand.sperren, isEmpty);
    });
  }

  test('HTTP 200 mit Startseitenlink ohne Seitenliste bestätigt keine Löschung', () async {
    _doppel.schreibenOhneWirkung = true;
    final liste = _doppel.seiten['/mod/wiki/map.php']!;
    _doppel.seiten['/mod/wiki/map.php'] = (q) => _doppel.schreibversuche.isEmpty
        ? liste(q)
        : '<div id="region-main"><a href="${_doppel.basis}/mod/wiki/view.php?pageid=1">ZZ Start</a></div>';
    final a = await _stand.mitFreigabe('wikiseite_loeschen', args(), ja: true);
    expect(_doppel.wikiseiten.keys, [startseite, zweiteSeite]);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Seitenliste'));
    expect(_stand.sperren, hasLength(1));
  });

  test('Aktualisierte Seiten sind kein vollständiger Löschbeleg', () async {
    _doppel.schreibenOhneWirkung = true;
    final liste = _doppel.seiten['/mod/wiki/map.php']!;
    _doppel.seiten['/mod/wiki/map.php'] = (q) => _doppel.schreibversuche.isEmpty
        ? liste(q)
        : '<div id="region-main"><table class="generalbox table">'
            '<thead><tr><th>Aktualisierte Seiten<a class="btn btn-link p-0" role="button" data-toggle="popover" '
            'data-content="Hilfe" tabindex="0"><i class="icon fa fa-question-circle"></i></a></th></tr></thead>'
            '<tbody><tr><td><h4>03 Dec 2026</h4></td></tr><tr><td>'
            '<a href="${_doppel.basis}/user/view.php?id=7"><img class="userpicture" src="" alt=""></a>&nbsp;'
            '<a href="${_doppel.basis}/mod/wiki/view.php?pageid=1">ZZ Start</a>'
            '</td></tr></tbody></table></div>';
    final a = await _stand.mitFreigabe('wikiseite_loeschen', args(), ja: true);
    expect(_doppel.wikiseiten.keys, [startseite, zweiteSeite]);
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));
  });

  test('Allgemeine Meldung nach dem Löschen belegt keine Ablehnung', () async {
    _doppel.schreibseiten['/mod/wiki/admin.php'] = SchreibSeite((_) {
      _doppel.wikiseiten.remove(zweiteSeite);
      _doppel.lesenScheitert.add('/mod/wiki/view.php');
    }, wenn: (q) => q.containsKey('delete'), ziel: (_) => '/mod/wiki/admin.php?notice=1');
    _doppel.seiten['/mod/wiki/admin.php'] = (_) =>
        '<div id="region-main"><div class="alert alert-danger">ZZ andere Meldung</div></div>';
    final a = await _stand.mitFreigabe('wikiseite_loeschen', args(), ja: true);
    expect(_doppel.wikiseiten.keys, [startseite]);
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));
  });

  group('Stand während der Freigabe geändert: Abbruch vor dem Schreiben', () {
    test('Seite umbenannt',
        () => _abbruch('wikiseite_loeschen', args(), () => _doppel.aendern(zweiteSeite, titel: 'ZZ Von Hand')));

    test('Inhalt der Seite geändert',
        () => _abbruch('wikiseite_loeschen', args(), () => _doppel.aendern(zweiteSeite, html: '<p>ZZ von Hand</p>')));

    for (final attribut in ['id', 'aria-labelledby']) {
      test('Autorenattribut $attribut geändert', () async {
        _doppel.aendern(zweiteSeite, html: '<p $attribut="zz-alt">ZZ Abschnitt</p>');
        await _abbruch(
          'wikiseite_loeschen',
          args(),
          () => _doppel.aendern(zweiteSeite, html: '<p $attribut="zz-neu">ZZ Abschnitt</p>'),
        );
      });
    }
  });

  test('Neu vergebene VideoJS-ID ändert den freigegebenen Stand nicht', () async {
    String video(String id) => '<div class="mediaplugin mediaplugin_videojs d-block">'
        '<video class="video-js" data-setup-lazy="{}" id="id_videojs_${id}_1"></video></div>';
    _doppel.aendern(zweiteSeite, html: video('1234567890abc'));
    final a = await _stand.mitFreigabe(
      'wikiseite_loeschen',
      args(),
      ja: true,
      waehrenddessen: () => _doppel.aendern(zweiteSeite, html: video('1234567890def')),
    );
    expect(a.antwort, contains('verified: true'));
  });
}

void _ueberschreiben() {
  _gemeinsam(
    werkzeug: 'wikiseite_schreiben',
    auftrag: () => _schreibauftrag('ZZ Zwei'),
    frage: 'Wikiseite überschreiben?',
    schreiben: ['/mod/wiki/edit.php?pageid=2'],
    unveraendert: () => expect(_doppel.wikiseiten[zweiteSeite]!.html, '<p>ZZ alter Inhalt</p>'),
  );

  test('Freigegeben: die Seite trägt den neuen Inhalt', () async {
    await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Zwei'), ja: true);
    expect(_doppel.wikiseiten[zweiteSeite]!.html, _neuerInhalt);
  });

  test('HTTP 403 beim Speichern, Rücklesen scheitert: keine Sperre', () async {
    final args = await _schreibauftrag('ZZ Zwei');
    _doppel.ablehnenAb = 1;
    _doppel.ablehnenSeitenStatus = HttpStatus.forbidden;
    _doppel.ruecklesenAbreissenAb = 1;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('HTTP 403'));
    expect(_stand.sperren, isEmpty);
  });

  test('Allgemeine Meldung mit HTTP 200 belegt keine Ablehnung: ohne Rücklesen gesperrt', () async {
    final args = await _schreibauftrag('ZZ Zwei');
    _doppel.ablehnenAb = 1;
    _doppel.ruecklesenAbreissenAb = 1;
    await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(_stand.sperren, hasLength(1));
  });

  test('Eine Ansicht ohne Inhaltsrahmen ist kein Rücklesen: gesperrt', () async {
    final args = await _schreibauftrag('ZZ Zwei');
    final ansicht = _doppel.seiten['/mod/wiki/view.php']!;
    _doppel.seiten['/mod/wiki/view.php'] = (q) => _doppel.schreibversuche.isNotEmpty && q['pageid'] == '2'
        ? '<div id="region-main">ZZ etwas anderes</div>'
        : ansicht(q);
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));
  });

  group('Stand während der Freigabe geändert: Abbruch vor dem Schreiben', () {
    test('Wiki sichtbar geschaltet oder verborgen', () async {
      await _abbruch('wikiseite_schreiben', await _schreibauftrag('ZZ Zwei'), () => _doppel.sichtbar = false);
    });

    test('Inhalt der Seite geändert', () async {
      await _abbruch('wikiseite_schreiben', await _schreibauftrag('ZZ Zwei'),
          () => _doppel.aendern(zweiteSeite, html: '<p>ZZ von Hand</p>'));
      expect(_doppel.wikiseiten[zweiteSeite]!.html, '<p>ZZ von Hand</p>');
    });

    test('Seite umbenannt', () async {
      await _abbruch('wikiseite_schreiben', await _schreibauftrag('ZZ Zwei'),
          () => _doppel.aendern(zweiteSeite, titel: 'ZZ Von Hand'));
    });
  });
}

void _anlegen() {
  const anlegen = '/mod/wiki/create.php?action=create&swid=5';
  const speichern = '/mod/wiki/edit.php?pageid=3';

  _gemeinsam(
    werkzeug: 'wikiseite_schreiben',
    auftrag: () => _schreibauftrag('ZZ Neu'),
    frage: 'Wikiseite anlegen?',
    schreiben: [anlegen, speichern],
    unveraendert: () => expect(_doppel.wikiseiten.keys, [startseite, zweiteSeite]),
  );

  test('Freigegeben: die neue Seite trägt Titel und Inhalt', () async {
    await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    expect(_doppel.wikiseiten[3], (titel: 'ZZ Neu', html: _neuerInhalt));
  });

  test('Verborgenes Wiki: auf Stufe „mittel“ ohne Freigabe angelegt', () async {
    _doppel.sichtbar = false;
    final antwort = await _stand.ohneFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'));
    expect(antwort, contains('verified: true'));
  });

  test('Stand während der Freigabe geändert: Seite gleichen Titels entstanden, Abbruch', () async {
    await _abbruch('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'),
        () => _doppel.neueSeite('ZZ Neu', '<p>ZZ von Hand</p>'));
  });

  test('Anlegen ohne Antwort: der Inhalt wird nicht mehr versucht, gesperrt', () async {
    final args = await _schreibauftrag('ZZ Neu');
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.unklar, AktionsStatus.nichtVersucht]);
    expect(_stand.sperren, hasLength(1));
  });

  test('Anlegen gelingt, die neue Seite bleibt ohne Inhalt: als leer gelesen, keine Sperre', () async {
    final args = await _schreibauftrag('ZZ Neu');
    // Moodle zeigt eine leere Seite mit dem Rahmen, aber ohne .no-overflow.
    final ansicht = _doppel.seiten['/mod/wiki/view.php']!;
    _doppel.seiten['/mod/wiki/view.php'] = (q) =>
        q['pageid'] == '3' ? '<div id="region-main"><div class="box py-3 generalbox"></div></div>' : ansicht(q);
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Abweichend:'));
    expect(_stand.sperren, isEmpty);
  });

  test('Anlegen gelingt, Speichern des Inhalts scheitert: nicht verified, keine Sperre', () async {
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    expect(_doppel.schreibversuche, [anlegen, speichern]);
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, isEmpty);
  });

  test('Anlegen gelingt, Speichern des Inhalts scheitert: zurückgelesen und je Schritt berichtet', () async {
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(_doppel.gelesenNach(2), contains('/mod/wiki/view.php'));
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
    expect(_stand.sperren, isEmpty);
  });

  test('Anlegen gelingt, Speichern des Inhalts ohne Antwort: kein verified, keine Wiederholung', () async {
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    expect(_doppel.schreibversuche, [anlegen, speichern]);
    expect(a.antwort, isNot(contains('verified: true')));
  });

  test('Anlegen gelingt, Speichern des Inhalts ohne Antwort: berichtet und gesperrt', () async {
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar]);
    expect(_stand.sperren, hasLength(1));
  });
}

/// Wiki mit festem Format: Moodle legt die Seite schon beim GET auf
/// create.php an und leitet auf das Bearbeitungsformular weiter (#287).
void _festesFormat() {
  setUp(() => _doppel.festesFormat = true);
  bool anlegenGelesen() => _doppel.gelesenNach(0).any((z) => z.contains('/mod/wiki/create.php'));
  bool istAnlegen(String z) => z.startsWith('/mod/wiki/create.php') && z.contains('action=new');

  test('Neue Seite: angelegt (Weiterleitung auf edit.php), Inhalt gespeichert, verified', () async {
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(_doppel.schreibversuche, hasLength(2));
    expect(istAnlegen(_doppel.schreibversuche.first), isTrue);
    expect(_doppel.schreibversuche.last, '/mod/wiki/edit.php?pageid=3');
    expect(_doppel.wikiseiten[3], (titel: 'ZZ Neu', html: _neuerInhalt));
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.ausgefuehrt]);
    expect(_stand.sperren, isEmpty);
  });

  test('Abgelehnte Freigabe: create.php wird nicht angefragt, keine Seite entsteht', () async {
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: false);
    expect(a.anfrage.titel, 'Wikiseite anlegen?');
    expect(_doppel.schreibversuche, isEmpty);
    expect(anlegenGelesen(), isFalse);
    expect(_doppel.wikiseiten.keys, [startseite, zweiteSeite]);
    expect(_stand.sperren, isEmpty);
  });

  test('Speichern scheitert nach dem Anlegen: Seite genannt, Inhalt nicht geschrieben, keine Wiederholung', () async {
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    expect(a.antwort, contains('verified: false'));
    // Die Seite ist da (Aktion 1 ausgeführt, pageid genannt); ihr Inhalt ist
    // nicht der geschriebene.
    expect(a.antwort, contains('(pageid 3)'));
    expect(a.antwort, contains('Der Inhalt der Seite 3 ist nicht der geschriebene'));
    expect(a.antwort, isNot(contains('Kein Erstellformular')));
    expect(_doppel.schreibversuche, hasLength(2));
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
    expect(_stand.sperren, isEmpty);
  });

  test('Vorhandene Seite überschreiben läuft über edit.php, nicht über create.php', () async {
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Zwei'), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.schreibversuche, ['/mod/wiki/edit.php?pageid=2']);
    expect(anlegenGelesen(), isFalse);
    expect(_doppel.wikiseiten[zweiteSeite]!.html, _neuerInhalt);
  });

  test('Moodle liefert eine vorhandene Seite statt einer neuen: nichts wird überschrieben', () async {
    _doppel.vorhandeneSeiteLiefern = zweiteSeite;
    final vorher = _doppel.wikiseiten[zweiteSeite]!.html;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    expect(a.antwort, contains('verified: false'), reason: a.antwort);
    expect(a.antwort, contains('nichts überschrieben'));
    expect(_doppel.schreibversuche, hasLength(1));
    expect(_doppel.wikiseiten[zweiteSeite]!.html, vorher);
  });

  test('Erste Seite eines leeren Wikis: wie bisher über das Formular der Startansicht', () async {
    final args = await _schreibauftrag('ZZ Start');
    _doppel.wikiseiten.clear();
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(anlegenGelesen(), isFalse);
  });
}

/// Ein Auftrag mit [html] und den Dateien unter dateien/ neben der Seitendatei.
Future<Map<String, Object?>> _mitDateien(String titel, String html, Map<String, List<int>> lokal) async {
  final args = await _schreibauftrag(titel);
  final ordner = Directory('${File(args['datei']! as String).parent.path}/zz-dateien-${titel.hashCode.abs()}')
    ..createSync(recursive: true);
  final datei = File('${ordner.path}/seite.html')..writeAsStringSync(html);
  for (final e in lokal.entries) {
    File('${ordner.path}/dateien/${e.key}')
      ..createSync(recursive: true)
      ..writeAsBytesSync(e.value);
  }
  return {...args, 'datei': datei.path};
}

const _bild = '<p>ZZ Bild</p><img src="@@PLUGINFILE@@/bild.png" alt="ZZ">';

void _dateien() {
  test('Ein Bild aus dateien/: hochgeladen, in die Ablage gespeichert, zurückgelesen', () async {
    final args = await _mitDateien('ZZ Zwei', _bild, {'bild.png': [1, 2, 3]});
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(a.anfrage.punkte.join('\n'), contains('Dateien: neu bild.png'));
    expect(_doppel.hochgeladen, ['bild.png']);
    expect(_doppel.dateien['bild.png'], [1, 2, 3]);
    expect(_doppel.wikiseiten[zweiteSeite]!.html, _bild);
  });

  for (final rahmen in [
    '<iframe sandbox="allow-scripts" src="@@PLUGINFILE@@/w.html"></iframe>',
    '<iframe src="about:blank"></iframe>',
  ]) {
    test('Jeder Rahmen wird abgewiesen, bevor etwas gesendet wird: $rahmen', () async {
      final args = await _mitDateien('ZZ Zwei', '<p>ZZ</p>$rahmen', {'w.html': [60]});
      final antwort = await _stand.ohneFreigabe('wikiseite_schreiben', args);
      expect(antwort, contains('Rahmen in einer Wikiseite'));
      expect(antwort, isNot(contains('verified: true')));
      expect(_doppel.schreibversuche, isEmpty);
      expect(_doppel.hochgeladen, isEmpty);
    });
  }

  for (final adresse in ['..%2F..%2Fgeheim.png', '..%5Cgeheim.png']) {
    test('Name mit Pfad ($adresse): abgewiesen, bevor etwas gesendet wird', () async {
      final html = '<p>ZZ</p><img src="@@PLUGINFILE@@/$adresse" alt="ZZ">';
      final args = await _mitDateien('ZZ Zwei', html, {});
      final antwort = await _stand.ohneFreigabe('wikiseite_schreiben', args);
      expect(antwort, contains('kein einfacher Dateiname'));
      expect(antwort, isNot(contains('verified: true')));
      expect(_doppel.schreibversuche, isEmpty);
      expect(_doppel.hochgeladen, isEmpty);
    });
  }

  test('Namen mit Leerzeichen und Umlauten (%20, %C3%A4): hochgeladen und zurückgelesen', () async {
    final args = await _mitDateien(
      'ZZ Zwei',
      '<p>ZZ Bild</p><img src="@@PLUGINFILE@@/Bild%20Gr%C3%B6%C3%9Fe.png" alt="ZZ">',
      {'Bild Größe.png': [1, 2, 3]},
    );
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.hochgeladen, ['Bild Größe.png']);
    expect(_doppel.dateien['Bild Größe.png'], [1, 2, 3]);
  });

  test('Dieselbe eigene Datei als @@PLUGINFILE@@ und als Adresse der Ablage: einmal hochgeladen', () async {
    final html = '<p>ZZ</p><img src="@@PLUGINFILE@@/bild.png" alt="ZZ">'
        '<a href="${_doppel.basis}/pluginfile.php/55/mod_wiki/attachments/5/bild.png">ZZ Bild</a>';
    final args = await _mitDateien('ZZ Zwei', html, {'bild.png': [1, 2, 3]});
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.hochgeladen, ['bild.png']);
    expect(a.anfrage.punkte.join('\n'), contains('Dateien: neu bild.png'));
  });

  test('Ein Link auf ein PDF aus dateien/: hochgeladen und verified', () async {
    final args = await _mitDateien(
      'ZZ Zwei',
      '<p>ZZ <a href="@@PLUGINFILE@@/blatt.pdf">Blatt</a></p>',
      {'blatt.pdf': [37, 80, 68, 70]},
    );
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.hochgeladen, ['blatt.pdf']);
    expect(_doppel.dateien['blatt.pdf'], [37, 80, 68, 70]);
  });

  test('Erste Seite eines leeren Wikis mit Bild: angelegt, hochgeladen, verified', () async {
    final args = await _mitDateien('ZZ Start', _bild, {'bild.png': [1, 2, 3]});
    _doppel.wikiseiten.clear();
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.hochgeladen, ['bild.png']);
    expect(_doppel.dateien['bild.png'], [1, 2, 3]);
  });

  test('Nur Dateien, die in der Ablage bleiben (auch als Adresse der Ablage): nichts hochgeladen, verified', () async {
    _doppel.dateien['bild.png'] = [1, 2, 3];
    _doppel.dateien['zwei.png'] = [4];
    _doppel.aendern(
      startseite,
      html: '<p>ZZ Start</p><img src="@@PLUGINFILE@@/bild.png" alt="ZZ"><img src="@@PLUGINFILE@@/zwei.png" alt="ZZ">',
    );
    final html = '<p>ZZ</p><img src="${_doppel.basis}/pluginfile.php/55/mod_wiki/attachments/5/bild.png" alt="ZZ">'
        '<img src="@@PLUGINFILE@@/zwei.png" alt="ZZ">';
    final args = await _mitDateien('ZZ Zwei', html, {});
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.hochgeladen, isEmpty);
  });

  group('Dateien anderer Aktivitäten', () {
    String fremd() => '${_doppel.basis}/pluginfile.php/66/mod_folder/content/0/x.pdf';

    test('Fremdlink mit altem Dateinamen bleibt beim Bild-Upload erhalten', () async {
      _doppel.dateien['x.pdf'] = [1];
      _doppel.aendern(zweiteSeite, html: '<a href="@@PLUGINFILE@@/x.pdf">alt</a>');
      final html = '<a href="${fremd()}">neu</a><img src="@@PLUGINFILE@@/bild.png" alt="Bild">';
      final args = await _mitDateien('ZZ Zwei', html, {'bild.png': [1, 2, 3]});
      final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(_doppel.wikiseiten[zweiteSeite]!.html, contains(fremd()));
    });

    test('Veränderter Fremdlink wird bei der Rückleseprobe erkannt', () async {
      _doppel.fremdlinkUmbiegen = true;
      final html = '<a href="${fremd()}">neu</a><img src="@@PLUGINFILE@@/bild.png" alt="Bild">';
      final args = await _mitDateien('ZZ Zwei', html, {'bild.png': [1, 2, 3]});
      final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('fremde Dateiverweis'));
    });

    test('Gleiche Ablagenummern auf fremder Instanz bleiben unverändert', () async {
      final basis = _doppel.basis;
      for (final ursprung in [
        basis.replace(host: 'andere.example').toString(),
        basis.replace(port: basis.port + 1).toString(),
        '${basis.origin}/andere',
      ]) {
        final link = '$ursprung/pluginfile.php/55/mod_wiki/attachments/5/fremd.pdf';
        final html = '<p><a href="$link">Datei</a></p>';
        final args = await _mitDateien('ZZ Zwei', html, {});
        final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
        expect(a.antwort, contains('verified: true'));
        expect(_doppel.wikiseiten[zweiteSeite]!.html, html);
        expect(_doppel.hochgeladen, isEmpty);
      }
    });

    test('Ein Link auf eine fremde Datei: nicht eingeordnet, nicht hochgeladen, bleibt unverändert, verified', () async {
      final html = '<p>ZZ <a href="${fremd()}">x.pdf</a></p>';
      final args = await _mitDateien('ZZ Zwei', html, {});
      final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(_doppel.hochgeladen, isEmpty);
      expect(_doppel.wikiseiten[zweiteSeite]!.html, html);
    });

    test('Fremder Link neben einer hochgeladenen eigenen Datei: der Link bleibt, die Datei geht hoch', () async {
      final html = '<p>ZZ <a href="${fremd()}">x.pdf</a></p><img src="@@PLUGINFILE@@/bild.png" alt="ZZ">';
      final args = await _mitDateien('ZZ Zwei', html, {'bild.png': [1, 2, 3]});
      final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(_doppel.hochgeladen, ['bild.png']);
      expect(_doppel.wikiseiten[zweiteSeite]!.html, contains(fremd()));
    });

    test('Fremder Link mit dem Namen einer eigenen Datei: Abbruch vor dem Senden, beide genannt', () async {
      final html = '<p>ZZ <a href="${fremd()}">x.pdf</a></p><a href="@@PLUGINFILE@@/x.pdf">ZZ eigenes</a>';
      final args = await _mitDateien('ZZ Zwei', html, {'x.pdf': [1]});
      final antwort = await _stand.ohneFreigabe('wikiseite_schreiben', args);
      expect(antwort, contains('x.pdf'));
      expect(antwort, contains('mod_folder'));
      expect(antwort, contains('anderen Namen'));
      expect(_doppel.schreibversuche, isEmpty);
      expect(_doppel.hochgeladen, isEmpty);
    });

    test('Ablagepfad mit anderer swid ist keine Datei dieses Wikis', () async {
      _doppel.aendern(
        startseite,
        html: '<p>ZZ Start</p><img src="${_doppel.basis}/pluginfile.php/55/mod_wiki/attachments/9/bild.png" alt="ZZ">',
      );
      final args = await _mitDateien('ZZ Zwei', _bild, {});
      final antwort = await _stand.ohneFreigabe('wikiseite_schreiben', args);
      expect(antwort, contains('weder in'));
      expect(_doppel.schreibversuche, isEmpty);
    });

    test('Leeres Wiki, swid unbekannt: eine absolute Adresse der Ablage ist fremd, bleibt unberührt', () async {
      final html = '<p>ZZ</p><img src="${_doppel.basis}/pluginfile.php/55/mod_wiki/attachments/5/bild.png" alt="ZZ">';
      final args = await _mitDateien('ZZ Start', html, {});
      _doppel
        ..leeresWikiOhneSwid = true
        ..wikiseiten.clear();
      final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
      expect(a.antwort, isNot(contains('weder in')));
      expect(a.antwort, contains('verified: true'));
      expect(_doppel.hochgeladen, isEmpty);
      expect(_doppel.wikiseiten.values.single.html, html);
    });

    test('Ablagepfad mit anderer swid im Text: bleibt unberührt, nicht verlangt', () async {
      final html = '<p>ZZ</p><img src="${_doppel.basis}/pluginfile.php/55/mod_wiki/attachments/9/bild.png" alt="ZZ">';
      final args = await _mitDateien('ZZ Zwei', html, {});
      final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
      expect(a.antwort, contains('verified: true'));
      expect(_doppel.hochgeladen, isEmpty);
    });
  });

  test('Andere Bytes als in der Ablage: ersetzt, Freigabe ab „mittel“, die andere Seite genannt', () async {
    _doppel.dateien['bild.png'] = [9, 9];
    _doppel.aendern(startseite, html: '<p>ZZ Start</p><img src="@@PLUGINFILE@@/bild.png" alt="ZZ">');
    final args = await _mitDateien('ZZ Zwei', _bild, {'bild.png': [1, 2, 3]});
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.anfrage.punkte.join('\n'), contains('ersetzt bild.png (auch eingebunden in „ZZ Start“)'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.dateien['bild.png'], [1, 2, 3]);
  });

  test('Eine ersetzte Datei fragt auch beim Anlegen im verborgenen Wiki ab „mittel“', () async {
    _doppel.sichtbar = false;
    _doppel.dateien['bild.png'] = [9, 9];
    _doppel.aendern(startseite, html: '<p>ZZ Start</p><img src="@@PLUGINFILE@@/bild.png" alt="ZZ">');
    final args = await _mitDateien('ZZ Neu', _bild, {'bild.png': [1, 2, 3]});
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: false);
    expect(a.anfrage.titel, 'Wikiseite anlegen?');
    expect(a.anfrage.ab, Bestaetigungen.mittel);
  });

  test('Dieselben Bytes wie in der Ablage: nichts hochgeladen', () async {
    _doppel.dateien['bild.png'] = [1, 2, 3];
    _doppel.aendern(startseite, html: '<p>ZZ Start</p><img src="@@PLUGINFILE@@/bild.png" alt="ZZ">');
    final args = await _mitDateien('ZZ Zwei', _bild, {'bild.png': [1, 2, 3]});
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(a.anfrage.punkte.join('\n'), isNot(contains('Dateien:')));
    expect(_doppel.hochgeladen, isEmpty);
  });

  test('Nicht in dateien/, aber in der Ablage: nichts hochgeladen, verified', () async {
    _doppel.dateien['bild.png'] = [1, 2, 3];
    _doppel.aendern(startseite, html: '<p>ZZ Start</p><img src="@@PLUGINFILE@@/bild.png" alt="ZZ">');
    final args = await _mitDateien('ZZ Zwei', _bild, {});
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.hochgeladen, isEmpty);
    expect(_doppel.wikiseiten[zweiteSeite]!.html, _bild);
  });

  test('Weder in dateien/ noch in der Ablage: Fehler vor dem Senden', () async {
    final args = await _mitDateien('ZZ Zwei', _bild, {});
    final antwort = await _stand.ohneFreigabe('wikiseite_schreiben', args);
    expect(antwort, contains('bild.png'));
    expect(antwort, contains('weder in'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_doppel.hochgeladen, isEmpty);
  });

  test('Die Ansicht lässt das Bild weg: verified: false mit dem Befund', () async {
    _doppel.ansichtOhne.add('img');
    final args = await _mitDateien('ZZ Zwei', _bild, {'bild.png': [1, 2, 3]});
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Moodle hat <img> entfernt (geschrieben 1, in der Ansicht 0)'));
  });

  test('Code in einer hochgeladenen SVG: abgewiesen, nichts gesendet', () async {
    const svg = '<svg xmlns="http://www.w3.org/2000/svg"><script>x()</script></svg>';
    final args = await _mitDateien('ZZ Zwei', '<p>ZZ</p><img src="@@PLUGINFILE@@/z.svg" alt="ZZ">',
        {'z.svg': svg.codeUnits});
    final antwort = await _stand.ohneFreigabe('wikiseite_schreiben', args);
    expect(antwort, contains('Code in einer Datei'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_doppel.hochgeladen, isEmpty);
  });

  test('Die Datei in der Ablage ändert sich während der Freigabe: Abbruch vor dem Schreiben', () async {
    _doppel.dateien['bild.png'] = [9, 9];
    _doppel.aendern(startseite, html: '<p>ZZ Start</p><img src="@@PLUGINFILE@@/bild.png" alt="ZZ">');
    final args = await _mitDateien('ZZ Zwei', _bild, {'bild.png': [1, 2, 3]});
    await _abbruch('wikiseite_schreiben', args, () => _doppel.dateien['bild.png'] = [7, 7]);
    expect(_doppel.hochgeladen, isEmpty);
  });
}
