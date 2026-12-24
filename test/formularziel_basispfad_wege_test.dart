// Formularziele unter einem Basispfad (E40, #229), Fundstelle für Fundstelle,
// mit den bestehenden Signaturen. Die neuen Signaturen prüft
// formularziel_basispfad_test.dart; die Nummern der Gruppen sind die Zeilen
// der Testmatrix.
//
// Formen eines Ziels: A ganze Adresse, W ab der Wurzel des Rechners mit
// Basispfad, R relativ, L leer, F ab der Wurzel ohne Basispfad (fremd). F
// gibt es nur unter einem Basispfad; auf der Wurzel (Fall 0) ist dieselbe
// Zeichenfolge die Form W.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/formular_schreiben.dart' show formularHolen;
import 'package:moocp/moodle/fragen.dart' show loeschenOhneFreigabe;
import 'package:moocp/moodle/fragen_xml.dart' show FrageKurz;
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sicherung.dart' show seiteVon;
import 'package:moocp/moodle/wiederherstellung.dart' show restoreFormulare, restoreSeite, rollenzuordnung;
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/bewertung_doppel.dart';
import 'hilfen/gruppierung_doppel.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';
import 'hilfen/wiki_doppel.dart';

const _rechner = 'https://moodle.example';

Instanzadresse _instanz(String basispfad) => Instanzadresse.ausEingabe('$_rechner$basispfad')!;

Antwort _antwort(Instanzadresse i, String pfad, String html) => Antwort(
    200, Uri.parse(i.absolut(pfad)), Uint8List.fromList(utf8.encode(html)), 'text/html',
    pfad: pfad, instanz: i);

final _gesperrt = throwsA(isA<AnfrageGesperrt>());

/// Das Attribut action; null: ohne Attribut.
String _action(String? action) => action == null ? '' : ' action="$action"';

/// Die Anfrage, die hinausgegangen wäre; danach endet der Test-Aufruf.
class _Hinaus implements Exception {}

/// Ein Zugang, der jede Seite mit [seite] beantwortet und bei der ersten
/// Anfrage, die etwas ändert, festhält, wohin sie ginge.
class _Mitschrift extends MoodleZugang {
  _Mitschrift(this._i, this.seite) : super(Protokoll());

  final Instanzadresse _i;
  final String seite;
  final gelesen = <String>[];

  /// Die ganzen Adressen, so wie sie gesendet würden.
  final hinaus = <String>[];

  @override
  Instanzadresse? get instanz => _i;

  @override
  Uri? get basis => _i.wurzel;

  @override
  Future<Antwort> lesen(String pfadMitQuery, {Future<void>? abbruch}) async {
    gelesen.add(pfadMitQuery);
    return _antwort(_i, pfadMitQuery, seite);
  }

  @override
  Future<Antwort> senden(String pfad, Felder formular, {Set<String>? aendert, bool nurNachladen = false}) async {
    hinaus.add(_i.absolut(pfad));
    throw _Hinaus();
  }

  @override
  Future<Antwort> aufrufen(String pfadMitQuery) async {
    hinaus.add(_i.absolut(pfadMitQuery));
    throw _Hinaus();
  }
}

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      _formularHolen(basispfad);
      _sicherung(basispfad);
      _wiederherstellung(basispfad);
      _fragenLoeschen(basispfad);
      _wiki(basispfad);
      _gruppierung(basispfad);
      _bewertung(basispfad);
    });
  }
}

// ---------------------------------------------------------------------------
// Direkt aufrufbare Fundstellen

void _formularHolen(String basispfad) {
  group('1 formularHolen', () {
    const von = '/course/modedit.php?update=7';
    _Mitschrift mitschrift(String? action) =>
        _Mitschrift(_instanz(basispfad), '<form class="mform" method="post"${_action(action)}></form>');

    /// Gelesen wird genau [von]; die Mitschrift selbst beantwortet jede Adresse.
    void nurGelesen(_Mitschrift moodle) {
      expect(moodle.gelesen, [von]);
      expect(moodle.hinaus, isEmpty);
    }

    Future<String> aktion(String? action) async {
      final moodle = mitschrift(action);
      final f = await formularHolen(moodle, von);
      nurGelesen(moodle);
      return f.aktion;
    }

    Future<void> gesperrt(String action) async {
      final moodle = mitschrift(action);
      await expectLater(formularHolen(moodle, von), _gesperrt);
      nurGelesen(moodle);
    }

    for (final (form, action) in [
      ('A', '$_rechner$basispfad$von'),
      ('W', '$basispfad$von'),
      ('R', 'modedit.php?update=7'),
      ('L', ''),
    ]) {
      test(form, () async => expect(await aktion(action), von));
    }

    test('ohne action: der Pfad der Antwort ohne Query', () async {
      expect(await aktion(null), '/course/modedit.php');
    });

    if (basispfad.isNotEmpty) {
      test('F: gesperrt', () => gesperrt('/course/modedit.php'));
    }

    test('fremder Rechner: gesperrt', () => gesperrt('https://other.example$basispfad/course/modedit.php'));
  });
}

void _sicherung(String basispfad) {
  group('3 seiteVon (Sicherung)', () {
    const von = '/backup/backup.php?id=12';
    String aktion(String? action) => seiteVon(_antwort(
            _instanz(basispfad), von, '<form class="mform" method="post"${_action(action)}></form>'))
        .aktion;

    for (final (form, action, erwartet) in [
      ('A', '$_rechner$basispfad/backup/backup.php', '/backup/backup.php'),
      ('W', '$basispfad/backup/backup.php', '/backup/backup.php'),
      ('R', 'backup.php', '/backup/backup.php'),
      ('L', '', von),
    ]) {
      test(form, () => expect(aktion(action), erwartet));
    }

    test('ohne action: ohne Query', () => expect(aktion(null), '/backup/backup.php'));

    if (basispfad.isNotEmpty) {
      test('F: gesperrt', () => expect(() => aktion('/backup/backup.php'), _gesperrt));
    }

    test('fremder Rechner: gesperrt', () {
      expect(() => aktion('https://other.example$basispfad/backup/backup.php'), _gesperrt);
    });
  });
}

void _wiederherstellung(String basispfad) {
  const von = '/backup/restore.php?contextid=55';
  const ziel = '/backup/restore.php';
  Antwort seite(String html) => _antwort(_instanz(basispfad), von, html);

  group('4 rollenzuordnung', () {
    String? aktion(String? action) => rollenzuordnung(seite('<form method="post"${_action(action)}>'
            '<input type="hidden" name="substage" value="2"><input type="hidden" name="mapping5" value="5"></form>'))
        ?.aktion;

    for (final (form, action, erwartet) in [
      ('A', '$_rechner$basispfad$ziel', ziel),
      ('W', '$basispfad$ziel', ziel),
      ('R', 'restore.php', ziel),
      ('L', '', von),
    ]) {
      test(form, () => expect(aktion(action), erwartet));
    }

    test('ohne action: ohne Query', () => expect(aktion(null), ziel));

    if (basispfad.isNotEmpty) {
      test('F: gesperrt', () => expect(() => aktion(ziel), _gesperrt));
    }
  });

  String formular(String? action) =>
      '<form class="mform" method="post"${_action(action)}><input type="hidden" name="stage" value="4"></form>';

  group('5 restoreFormulare', () {
    for (final (form, action) in [('A', '$_rechner$basispfad$ziel'), ('W', '$basispfad$ziel')]) {
      test(form, () => expect(restoreFormulare(seite(formular(action))).single.aktion, ziel));
    }

    test('relatives „restore.php", leer und ohne action zählen nicht, wie bisher', () {
      for (final action in ['restore.php', '', null]) {
        expect(restoreFormulare(seite(formular(action))), isEmpty, reason: '$action');
      }
    });

    if (basispfad.isNotEmpty) {
      test('F: gesperrt', () => expect(() => restoreFormulare(seite(formular(ziel))), _gesperrt));
    }

    test('fremder Rechner: gesperrt', () {
      expect(() => restoreFormulare(seite(formular('https://other.example$basispfad$ziel'))), _gesperrt);
    });
  });

  test('6 restoreSeite ohne passendes Formular: der Moodle-Pfad der Antwort ohne Query', () {
    expect(restoreSeite(seite(formular('$basispfad/anderswo.php'))).aktion, ziel);
  });
}

/// Zeilen 7 bis 9: Moodles Rückfrage vor dem Löschen von Fragen. Erreicht wird
/// sie über [loeschenOhneFreigabe]; nach der ersten ändernden Anfrage endet der
/// Aufruf.
void _fragenLoeschen(String basispfad) {
  const ziel = '/question/bank/deletequestion/delete.php';
  final ganz = '$_rechner$basispfad';
  // Die Rückfrage, die [loeschenOhneFreigabe] für Frage 5 der Sammlung 3 liest.
  const rueckfragePfad = '$ziel?cmid=3&deleteselected=1&deleteall=1'
      '&returnurl=%2Fquestion%2Fedit.php%3Fcmid%3D3&q5=1';

  /// Führt das Löschen gegen die Rückfrage [rueckfrage] bis zur ersten
  /// ändernden Anfrage und gibt den Zugang zurück.
  Future<_Mitschrift> loeschen(String rueckfrage) async {
    final moodle = _Mitschrift(_instanz(basispfad), '<div id="modal-body">ZZ Eins v1</div>$rueckfrage');
    final ordner = Directory.systemTemp.createTempSync('formularziel-');
    addTearDown(() => ordner.deleteSync(recursive: true));
    final frage = FrageKurz(5, null, 'shortanswer', 'ZZ Eins', null, '', 0, 0, false);
    await expectLater(loeschenOhneFreigabe(moodle, ordner.path, 3, [frage]), throwsA(isA<_Hinaus>()));
    expect(moodle.gelesen, [rueckfragePfad]);
    return moodle;
  }

  Future<void> gesperrt(String rueckfrage) async {
    final moodle = _Mitschrift(_instanz(basispfad), rueckfrage);
    final ordner = Directory.systemTemp.createTempSync('formularziel-');
    addTearDown(() => ordner.deleteSync(recursive: true));
    final frage = FrageKurz(5, null, 'shortanswer', 'ZZ Eins', null, '', 0, 0, false);
    await expectLater(loeschenOhneFreigabe(moodle, ordner.path, 3, [frage]), _gesperrt);
    expect(moodle.gelesen, [rueckfragePfad]);
    expect(moodle.hinaus, isEmpty);
  }

  String formular(String methode, String? action) => '<form method="$methode"${_action(action)}>'
      '<input type="hidden" name="deleteselected" value="5"><input type="hidden" name="confirm" value="abc"></form>';

  const formen = ['A', 'W', 'R', 'L', 'ohne action'];
  String? action(String form) => switch (form) {
        'A' => '$ganz$ziel',
        'W' => '$basispfad$ziel',
        'R' => 'delete.php',
        'L' => '',
        _ => null,
      };

  group('7 Rückfrage als POST-Formular', () {
    for (final form in formen) {
      test(form, () async {
        final moodle = await loeschen(formular('post', action(form)));
        // Leer oder ohne action: an die Adresse der Rückfrage samt Query.
        final pfad = form == 'L' || form == 'ohne action' ? rueckfragePfad : ziel;
        expect(moodle.hinaus, ['$ganz$pfad']);
      });
    }

    if (basispfad.isNotEmpty) {
      test('F: gesperrt', () => gesperrt(formular('post', ziel)));
    }

    test('fremder Rechner: gesperrt', () => gesperrt(formular('post', 'https://other.example$basispfad$ziel')));
  });

  group('8 Rückfrage als GET-Formular', () {
    for (final form in formen) {
      test(form, () async {
        final moodle = await loeschen(formular('get', action(form)));
        final u = Uri.parse(moodle.hinaus.single);
        expect('${u.origin}${u.path}', '$ganz$ziel');
        // Die Felder ersetzen die Query.
        expect(u.queryParameters, {'deleteselected': '5', 'confirm': 'abc'});
      });
    }

    if (basispfad.isNotEmpty) {
      test('F: gesperrt', () => gesperrt(formular('get', ziel)));
    }

    test('fremder Rechner: gesperrt', () => gesperrt(formular('get', 'https://other.example$basispfad$ziel')));
  });

  // Form R (bloßer Dateiname wie „delete.php") kommt nicht vor und wird deshalb
  // nicht getestet: Die App wählt den Link mit
  // `a[href*="deletequestion/delete.php"]`. Das gilt ebenso für L.
  group('9 Rückfrage als Bestätigungslink', () {
    const query = '?deleteselected=5&confirm=abc';
    String link(String href) => '<a href="$href">ZZ</a>';

    for (final (form, href) in [('A', '$ganz$ziel$query'), ('W', '$basispfad$ziel$query')]) {
      test(form, () async => expect((await loeschen(link(href))).hinaus, ['$ganz$ziel$query']));
    }

    if (basispfad.isNotEmpty) {
      test('F: gesperrt', () => gesperrt(link('$ziel$query')));
    }

    test('fremder Rechner: gesperrt', () => gesperrt(link('https://other.example$basispfad$ziel$query')));

    test('ein fremder Link ohne confirm stört nicht', () async {
      final moodle =
          await loeschen('${link('https://other.example$ziel?abbrechen=1')}${link('$ganz$ziel$query')}');
      expect(moodle.hinaus, ['$ganz$ziel$query']);
    });
  });
}

// ---------------------------------------------------------------------------
// Über MCP gegen die Doppel: was Moodle erreicht

/// Gibt dem Formular der Seite [seite] eine andere action; null: ohne.
void _umstellen(MoodleDoppel doppel, String seite, String? action) {
  final alt = doppel.seiten[seite]!;
  doppel.seiten[seite] = (q) => alt(q).replaceFirst(RegExp(r' action="[^"]*"'), _action(action));
}

const _meldung = 'außerhalb dieser Moodle-Instanz';

/// Startet [doppel] mit der App davor und räumt nach dem Test auf.
Future<SchreibPruefstand> _starten(MoodleDoppel doppel, {Bestaetigungen stufe = Bestaetigungen.mittel}) async {
  final stand = await SchreibPruefstand.starten(doppel, stufe: stufe);
  addTearDown(stand.stoppen);
  return stand;
}

Future<Map<String, Object?>> _wikiauftrag(SchreibPruefstand stand, String titel) async {
  final gelesen = await stand.ohneFreigabe('wiki_lesen', {'cmid': wikiCmid});
  final wikiordner = RegExp(r'gelesen nach (.+?wiki-\d+)').firstMatch(gelesen)![1]!;
  final datei = File('${Directory(wikiordner).parent.path}/zz-seite.html')..writeAsStringSync('<p>ZZ neu</p>');
  return {'cmid': wikiCmid, 'titel': titel, 'datei': datei.path};
}

/// Erwartet: gesperrt, nichts hat Moodle erreicht, keine Sperre nach E37.
void _erwarteGesperrt(SchreibPruefstand stand, String antwort) {
  expect(stand.doppel.schreibversuche, isEmpty, reason: antwort);
  expect(antwort, contains(_meldung));
  expect(antwort, isNot(contains('verified: true')));
  expect(stand.sperren, isEmpty);
}

void _wiki(String basispfad) {
  for (final (zeile, seite, titel, ziel, relativ, leer) in [
    (
      '2a Wiki, Seite speichern',
      '/mod/wiki/edit.php',
      'ZZ Zwei',
      '/mod/wiki/edit.php?pageid=2',
      'edit.php?pageid=2',
      '/mod/wiki/edit.php?pageid=2',
    ),
    (
      '2b Wiki, Seite anlegen',
      '/mod/wiki/create.php',
      'ZZ Neu',
      '/mod/wiki/create.php?action=create&swid=5',
      'create.php?action=create&swid=5',
      '/mod/wiki/create.php?swid=5&title=ZZ+Neu&action=new',
    ),
  ]) {
    group(zeile, () {
      Future<(SchreibPruefstand, String)> schreiben(String? Function(WikiDoppel d) action) async {
        final doppel = WikiDoppel(basispfad: basispfad);
        final stand = await _starten(doppel);
        _umstellen(doppel, seite, action(doppel));
        final a = await stand.mitFreigabe('wikiseite_schreiben', await _wikiauftrag(stand, titel), ja: true);
        return (stand, a.antwort);
      }

      for (final (form, action, erwartet) in <(String, String Function(WikiDoppel), String)>[
        ('A', (d) => '${d.basis}$ziel', ziel),
        ('W', (_) => '$basispfad$ziel', ziel),
        ('R', (_) => relativ, ziel),
        ('L', (_) => '', leer),
      ]) {
        test(form, () async {
          final (stand, antwort) = await schreiben(action);
          expect(stand.doppel.schreibversuche.take(1), [erwartet], reason: antwort);
        });
      }

      test('ohne action', () async {
        final doppel = WikiDoppel(basispfad: basispfad);
        final stand = await _starten(doppel);
        _umstellen(doppel, seite, null);
        // Ohne Query findet das Doppel die Seite nicht; hier zählt nur, was ankommt.
        if (seite == '/mod/wiki/edit.php') doppel.formulare[seite] = SeitenFormular((_, _) {});
        final a = await stand.mitFreigabe('wikiseite_schreiben', await _wikiauftrag(stand, titel), ja: true);
        expect(doppel.schreibversuche.take(1), [seite], reason: a.antwort);
      });

      if (basispfad.isNotEmpty) {
        test('F: gesperrt', () async {
          final (stand, antwort) = await schreiben((_) => ziel);
          _erwarteGesperrt(stand, antwort);
        });
      }
    });
  }
}

void _gruppierung(String basispfad) {
  for (final (zeile, seite, auftrag, ziel, relativ) in [
    (
      '10a Gruppierung anlegen',
      '/group/grouping.php',
      <String, Object?>{'kurs': MoodleDoppel.kurs, 'name': 'ZZ Neu', 'gruppen': [gruppeA]},
      '/group/grouping.php?courseid=12',
      'grouping.php?courseid=12',
    ),
    (
      '10b Gruppen zuordnen',
      '/group/assign.php',
      <String, Object?>{'kurs': MoodleDoppel.kurs, 'name': altName, 'gruppen': [gruppeA]},
      '/group/assign.php?id=$altId',
      'assign.php?id=$altId',
    ),
  ]) {
    group(zeile, () {
      Future<(SchreibPruefstand, String)> schreiben(String Function(GruppierungDoppel d) action) async {
        final doppel = GruppierungDoppel(basispfad: basispfad);
        final stand = await _starten(doppel, stufe: Bestaetigungen.alle);
        _umstellen(doppel, seite, action(doppel));
        final a = await stand.mitFreigabe('gruppierung_anlegen', auftrag, ja: true);
        return (stand, a.antwort);
      }

      for (final (form, action) in <(String, String Function(GruppierungDoppel))>[
        ('A', (d) => '${d.basis}$ziel'),
        ('W', (_) => '$basispfad$ziel'),
        ('R', (_) => relativ),
        ('L', (_) => ''),
      ]) {
        test(form, () async {
          final (stand, antwort) = await schreiben(action);
          expect(stand.doppel.schreibversuche.take(1), [ziel], reason: antwort);
        });
      }

      if (basispfad.isNotEmpty) {
        test('F: gesperrt', () async {
          final (stand, antwort) = await schreiben((_) => ziel);
          _erwarteGesperrt(stand, antwort);
        });
      }
    });
  }
}

Future<Map<String, Object?>> _bewertungsauftrag(SchreibPruefstand stand) async {
  final antwort = await stand.ohneFreigabe('bewertungsschema_lesen', {'cmid': aufgabeCmid});
  final pfad = RegExp(r'Texten der Stufen: (.+?\.json)\. Ändern').firstMatch(antwort)?[1];
  expect(pfad, isNotNull, reason: antwort);
  final datei = File(pfad!);
  final schema = jsonDecode(datei.readAsStringSync()) as Map<String, dynamic>;
  ((schema['kriterien'] as List).first as Map)['description'] = 'ZZ Gliederung';
  datei.writeAsStringSync(jsonEncode(schema));
  return {'cmid': aufgabeCmid, 'name': aufgabeName, 'datei': pfad};
}

void _bewertung(String basispfad) {
  const ziel = '${BewertungDoppel.definition}?areaid=424';

  BewertungDoppel neu() => BewertungDoppel(basispfad: basispfad, ganzeAdressen: true);

  group('11 Bewertungsschema, Formularziel', () {
    for (final (form, action) in <(String, String? Function(BewertungDoppel))>[
      ('A', (d) => '${d.basis}$ziel'),
      ('W', (_) => '$basispfad$ziel'),
      ('R', (_) => 'edit.php?areaid=424'),
      ('L', (_) => ''),
      ('ohne action', (_) => null),
    ]) {
      test(form, () async {
        final doppel = neu();
        final stand = await _starten(doppel);
        _umstellen(doppel, BewertungDoppel.definition, action(doppel));
        final a = await stand.mitFreigabe('bewertungsschema_setzen', await _bewertungsauftrag(stand), ja: true);
        expect(doppel.schreibversuche, [ziel], reason: a.antwort);
      });
    }

    if (basispfad.isNotEmpty) {
      test('F: gesperrt', () async {
        final doppel = neu();
        final stand = await _starten(doppel);
        _umstellen(doppel, BewertungDoppel.definition, ziel);
        final a = await stand.mitFreigabe('bewertungsschema_setzen', await _bewertungsauftrag(stand), ja: true);
        _erwarteGesperrt(stand, a.antwort);
      });
    }
  });

  // Der Link der Verwaltungsseite. Form R kommt nicht vor und wird deshalb nicht
  // getestet: Die App wählt den Link mit
  // `#region-main a[href*="/grade/grading/form/"]`. Das gilt ebenso für L.
  group('12 Bewertungsschema, Link zum Definitionsformular', () {
    void link(BewertungDoppel doppel, String href) => doppel.seiten[BewertungDoppel.verwaltung] =
        (_) => '<div id="region-main"><a href="$href">Definition bearbeiten</a></div>';

    for (final (form, href) in <(String, String Function(BewertungDoppel))>[
      ('A', (d) => '${d.basis}$ziel'),
      ('W', (_) => '$basispfad$ziel'),
    ]) {
      test(form, () async {
        final doppel = neu();
        final stand = await _starten(doppel);
        link(doppel, href(doppel));
        final a = await stand.mitFreigabe('bewertungsschema_setzen', await _bewertungsauftrag(stand), ja: true);
        expect(a.antwort, contains('verified: true'));
        expect(doppel.schreibversuche, [ziel]);
      });
    }

    if (basispfad.isNotEmpty) {
      test('F: gesperrt, schon vor der Freigabe', () async {
        final doppel = neu();
        final stand = await _starten(doppel);
        // Die Datei entsteht mit dem richtigen Link, erst danach wird er fremd.
        final auftrag = await _bewertungsauftrag(stand);
        link(doppel, ziel);
        _erwarteGesperrt(stand, await stand.ohneFreigabe('bewertungsschema_setzen', auftrag));
      });
    }
  });
}
