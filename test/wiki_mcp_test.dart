// wikiseite_loeschen und wikiseite_schreiben über MCP gegen das Moodle-Doppel.
//
// Bei Werkzeugen ohne `aktionen` zählt <n> in „Aktion <n>: …" die
// Schreibschritte in der Reihenfolge, in der sie gesendet werden; die
// Beschreibung nennt Objekt und Schritt.
//
// Das Schreiben sendet Formulare, deren Ziel wie in Moodle die ganze Adresse
// ist. Unter einem Basispfad verdoppelt die App ihn dabei noch, und die Anfrage
// wird gesperrt. Die Fälle, die bis zum Absenden kommen, setzen dort aus.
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

      final doppelt = basispfad.isEmpty ? null : 'Basispfad #229';
      group('wikiseite_loeschen', _loeschen);
      group('wikiseite_schreiben, vorhandene Seite', () => _ueberschreiben(doppelt));
      group('wikiseite_schreiben, neue Seite', () => _anlegen(doppelt));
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
/// [unveraendert] prüft den Stand des Wikis, [doppelt] setzt die Fälle mit
/// Absenden aus.
void _gemeinsam({
  required String werkzeug,
  required Future<Map<String, Object?>> Function() auftrag,
  required String frage,
  required List<String> schreiben,
  required void Function() unveraendert,
  String? doppelt,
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
  }, skip: doppelt);

  test('Moodle meldet Erfolg ohne Wirkung: verified: false, nichts gesperrt', () async {
    _doppel.schreibenOhneWirkung = true;
    final a = await _stand.mitFreigabe(werkzeug, await auftrag(), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(_stand.sperren, isEmpty);
  }, skip: doppelt);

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
  }, skip: doppelt);

  test('Keine Antwort beim Senden: ein Versuch, keine Wiederholung', () async {
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe(werkzeug, await auftrag(), ja: true);
    expect(_doppel.schreibversuche, schreiben.take(1));
    expect(a.antwort, isNot(contains('verified: true')));
  }, skip: doppelt);

  test('Keine Antwort beim Senden: Ausgang unklar, das Wiki ist gesperrt', () async {
    final args = await auftrag();
    _doppel.ohneAntwortAb = 1;
    await _stand.mitFreigabe(werkzeug, args, ja: true);
    expect(_stand.sperren, hasLength(1));
    // Ein zweiter Auftrag fragt nicht und schreibt nicht.
    final zweite = await _stand.ohneFreigabe(werkzeug, args);
    expect(zweite, contains('aendern_status'));
    expect(_doppel.schreibversuche, hasLength(1));
  }, skip: doppelt);

  test('Keine Antwort beim Zurücklesen: kein verified, keine Wiederholung', () async {
    _doppel.ruecklesenAbreissenAb = schreiben.length;
    final a = await _stand.mitFreigabe(werkzeug, await auftrag(), ja: true);
    expect(_doppel.schreibversuche, schreiben);
    expect(a.antwort, isNot(contains('verified: true')));
  }, skip: doppelt);

  test('Keine Antwort beim Zurücklesen: das Wiki ist gesperrt', () async {
    _doppel.ruecklesenAbreissenAb = schreiben.length;
    await _stand.mitFreigabe(werkzeug, await auftrag(), ja: true);
    expect(_stand.sperren, hasLength(1));
  }, skip: doppelt);

  test('Stufe „keine": ohne Freigabe geschrieben, in Antwort und Protokoll vermerkt', () async {
    final args = await auftrag();
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await _stand.ohneFreigabe(werkzeug, args);
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(_stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): $frage')));
  }, skip: doppelt);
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
    expect(a.antwort, contains('„ZZ Start"'));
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

void _ueberschreiben(String? doppelt) {
  _gemeinsam(
    werkzeug: 'wikiseite_schreiben',
    auftrag: () => _schreibauftrag('ZZ Zwei'),
    frage: 'Wikiseite überschreiben?',
    schreiben: ['/mod/wiki/edit.php?pageid=2'],
    unveraendert: () => expect(_doppel.wikiseiten[zweiteSeite]!.html, '<p>ZZ alter Inhalt</p>'),
    doppelt: doppelt,
  );

  test('Freigegeben: die Seite trägt den neuen Inhalt', () async {
    await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Zwei'), ja: true);
    expect(_doppel.wikiseiten[zweiteSeite]!.html, _neuerInhalt);
  }, skip: doppelt);

  test('HTTP 403 beim Speichern, Rücklesen scheitert: keine Sperre', () async {
    final args = await _schreibauftrag('ZZ Zwei');
    _doppel.ablehnenAb = 1;
    _doppel.ablehnenSeitenStatus = HttpStatus.forbidden;
    _doppel.ruecklesenAbreissenAb = 1;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('HTTP 403'));
    expect(_stand.sperren, isEmpty);
  }, skip: doppelt);

  test('Allgemeine Meldung mit HTTP 200 belegt keine Ablehnung: ohne Rücklesen gesperrt', () async {
    final args = await _schreibauftrag('ZZ Zwei');
    _doppel.ablehnenAb = 1;
    _doppel.ruecklesenAbreissenAb = 1;
    await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(_stand.sperren, hasLength(1));
  }, skip: doppelt);

  test('Eine Ansicht ohne Inhaltsrahmen ist kein Rücklesen: gesperrt', () async {
    final args = await _schreibauftrag('ZZ Zwei');
    final ansicht = _doppel.seiten['/mod/wiki/view.php']!;
    _doppel.seiten['/mod/wiki/view.php'] = (q) => _doppel.schreibversuche.isNotEmpty && q['pageid'] == '2'
        ? '<div id="region-main">ZZ etwas anderes</div>'
        : ansicht(q);
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));
  }, skip: doppelt);

  group('Stand während der Freigabe geändert: Abbruch vor dem Schreiben', () {
    test('Wiki sichtbar geschaltet oder verborgen', () async {
      await _abbruch('wikiseite_schreiben', await _schreibauftrag('ZZ Zwei'), () => _doppel.sichtbar = false);
    }, skip: doppelt);

    test('Inhalt der Seite geändert', () async {
      await _abbruch('wikiseite_schreiben', await _schreibauftrag('ZZ Zwei'),
          () => _doppel.aendern(zweiteSeite, html: '<p>ZZ von Hand</p>'));
      expect(_doppel.wikiseiten[zweiteSeite]!.html, '<p>ZZ von Hand</p>');
    }, skip: doppelt);

    test('Seite umbenannt', () async {
      await _abbruch('wikiseite_schreiben', await _schreibauftrag('ZZ Zwei'),
          () => _doppel.aendern(zweiteSeite, titel: 'ZZ Von Hand'));
    }, skip: doppelt);
  });
}

void _anlegen(String? doppelt) {
  const anlegen = '/mod/wiki/create.php?action=create&swid=5';
  const speichern = '/mod/wiki/edit.php?pageid=3';

  _gemeinsam(
    werkzeug: 'wikiseite_schreiben',
    auftrag: () => _schreibauftrag('ZZ Neu'),
    frage: 'Wikiseite anlegen?',
    schreiben: [anlegen, speichern],
    unveraendert: () => expect(_doppel.wikiseiten.keys, [startseite, zweiteSeite]),
    doppelt: doppelt,
  );

  test('Freigegeben: die neue Seite trägt Titel und Inhalt', () async {
    await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    expect(_doppel.wikiseiten[3], (titel: 'ZZ Neu', html: _neuerInhalt));
  }, skip: doppelt);

  test('Verborgenes Wiki: auf Stufe „mittel" ohne Freigabe angelegt', () async {
    _doppel.sichtbar = false;
    final antwort = await _stand.ohneFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'));
    expect(antwort, contains('verified: true'));
  }, skip: doppelt);

  test('Stand während der Freigabe geändert: Seite gleichen Titels entstanden, Abbruch', () async {
    await _abbruch('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'),
        () => _doppel.neueSeite('ZZ Neu', '<p>ZZ von Hand</p>'));
  }, skip: doppelt);

  test('Anlegen ohne Antwort: der Inhalt wird nicht mehr versucht, gesperrt', () async {
    final args = await _schreibauftrag('ZZ Neu');
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', args, ja: true);
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.unklar, AktionsStatus.nichtVersucht]);
    expect(_stand.sperren, hasLength(1));
  }, skip: doppelt);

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
  }, skip: doppelt);

  test('Anlegen gelingt, Speichern des Inhalts scheitert: nicht verified, keine Sperre', () async {
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    expect(_doppel.schreibversuche, [anlegen, speichern]);
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, isEmpty);
  }, skip: doppelt);

  test('Anlegen gelingt, Speichern des Inhalts scheitert: zurückgelesen und je Schritt berichtet', () async {
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(_doppel.gelesenNach(2), contains('/mod/wiki/view.php'));
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
    expect(_stand.sperren, isEmpty);
  }, skip: doppelt);

  test('Anlegen gelingt, Speichern des Inhalts ohne Antwort: kein verified, keine Wiederholung', () async {
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    expect(_doppel.schreibversuche, [anlegen, speichern]);
    expect(a.antwort, isNot(contains('verified: true')));
  }, skip: doppelt);

  test('Anlegen gelingt, Speichern des Inhalts ohne Antwort: berichtet und gesperrt', () async {
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('wikiseite_schreiben', await _schreibauftrag('ZZ Neu'), ja: true);
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar]);
    expect(_stand.sperren, hasLength(1));
  }, skip: doppelt);
}
