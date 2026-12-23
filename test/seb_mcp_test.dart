// Safe Exam Browser (#567): die Einstellungen eines Tests über aktivitaet_lesen
// und aendern, gegen ein Doppel des Testformulars von Moodle.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 30;
const _name = 'ZZ Test';
const _kennwort = 'Zz-Geheim-7!';

class _SebDoppel extends MoodleDoppel {
  _SebDoppel({super.basispfad}) {
    aktivitaet(_cmid, 'quiz', _name);
    modeditZusatz[_cmid] = _felder;
    formulare['/course/modedit.php'] = SeitenFormular((_, f) {
      posts.add(f);
      for (final k in werte.keys.toList()) {
        if (f[k] case final wert?) werte[k] = wert.last;
      }
      // Wie quizaccess_seb::save_settings: außerhalb von Modus 3 geht die Datei.
      if (werte['seb_requiresafeexambrowser'] != '3') datei = null;
    });
  }

  final werte = <String, String>{
    'quizpassword': '',
    'seb_requiresafeexambrowser': '0',
    'seb_templateid': '0',
    'seb_showsebdownloadlink': '1',
    'seb_linkquitseb': '',
    'seb_userconfirmquit': '1',
    'seb_allowuserquitseb': '1',
    'seb_quitpassword': '',
    'seb_showsebtaskbar': '1',
    'seb_showtime': '1',
    'seb_allowedbrowserexamkeys': '',
  };
  final posts = <Map<String, List<String>>>[];

  /// Die Konfigurationsdatei im Dateimanager: (Name, Inhalt).
  (String, String)? datei;

  /// Mit Versuchen friert Moodle die Felder ein und zeigt sie nur noch an.
  bool eingefroren = false;

  String _felder() {
    const esc = HtmlEscape(HtmlEscapeMode.attribute);
    String zeile(String name, String typ, String steuer) =>
        '<div class="row fitem" id="fitem_id_$name"><label class="col-form-label">$name</label>'
        '<div class="felement" data-fieldtype="$typ">$steuer</div></div>';
    final aus = StringBuffer('<script>var repos = [{"id":"4","type":"upload"}];</script>');
    for (final e in werte.entries) {
      final name = e.key, wert = e.value;
      if (eingefroren && name.startsWith('seb_')) {
        aus.write(zeile(name, 'static', wert));
      } else if (name.endsWith('password')) {
        aus.write(zeile(name, 'passwordunmask',
            '<input type="password" name="$name" id="id_$name" value="${esc.convert(wert)}">'));
      } else if (name == 'seb_requiresafeexambrowser' || name == 'seb_templateid' || wert == '0' || wert == '1') {
        final optionen = name == 'seb_requiresafeexambrowser' ? 5 : 2;
        aus.write(zeile(name, 'select',
            '<select name="$name">${[for (var i = 0; i < optionen; i++) '<option value="$i"${'$i' == wert ? ' selected' : ''}>Wahl $i</option>'].join()}</select>'));
      } else {
        aus.write(zeile(name, 'text', '<input type="text" name="$name" value="${esc.convert(wert)}">'));
      }
    }
    final liste = [
      if (datei case (final n, final inhalt))
        {'type': 'file', 'filepath': '/', 'filename': n, 'size': inhalt.length, 'url': '$basis/draftfile.php/5/user/draft/91/$n'},
    ];
    aus.write(zeile('filemanager_sebconfigfile', 'filemanager',
        '<input type="hidden" name="filemanager_sebconfigfile" value="91">'));
    aus.write('<script>M.form_filemanager.init(Y, ${jsonEncode({'target': 'id_filemanager_sebconfigfile', 'itemid': 91, 'client_id': 'c', 'list': liste})});</script>');
    aus.write('<input type="submit" name="submitbutton2" value="Speichern und zum Kurs">');
    return '$aus';
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    Future<void> json(Object o) async {
      r.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(o));
      await r.response.close();
    }

    if (pfad == '/repository/draftfiles_ajax.php') {
      await utf8.decoder.bind(r).join();
      datei = null;
      await json({});
      return true;
    }
    if (pfad == '/repository/repository_ajax.php') {
      final body = utf8.decode(await r.fold<List<int>>([], (a, b) => a..addAll(b)), allowMalformed: true);
      final treffer = RegExp(r'filename="([^"]+)"[^\r\n]*\r\n(?:[^\r\n]+\r\n)*\r\n([\s\S]*?)\r\n--').firstMatch(body)!;
      datei = (treffer[1]!, treffer[2]!);
      await json({'url': '$basis/draftfile.php/5/user/draft/91/${treffer[1]}'});
      return true;
    }
    if (pfad.startsWith('/draftfile.php/')) {
      r.response
        ..headers.contentType = ContentType.binary
        ..add(utf8.encode(datei!.$2));
      await r.response.close();
      return true;
    }
    return false;
  }
}

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late _SebDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = _SebDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Future<String> ordner() async {
    final gelesen = await stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
    return RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(gelesen)![1]!;
  }

  Future<String> aendern(Map<String, Object?> einstellungen, {String? in_}) async {
    final a = await stand.mitFreigabe(
        'aendern', {'ordner': in_ ?? await ordner(), 'einstellungen': einstellungen}, ja: true);
    return a.antwort;
  }

  Future<void> abgewiesen(Map<String, Object?> einstellungen, String grund) async {
    final antwort = await stand.ohneFreigabe('aendern', {'ordner': await ordner(), 'einstellungen': einstellungen});
    expect(antwort, contains(grund));
    expect(doppel.posts, isEmpty);
    expect(stand.sperren, isEmpty);
  }

  test('aktivitaet_lesen: die SEB-Felder stehen in einstellungen.json', () async {
    final json = File('${await ordner()}/einstellungen.json').readAsStringSync();
    expect(json, contains('seb_requiresafeexambrowser'));
    expect(json, contains('seb_quitpassword'));
  });

  test('manuell einrichten samt Beenden-Kennwort in einem Aufruf; das Protokoll nennt es nicht', () async {
    final antwort = await aendern({
      'seb_requiresafeexambrowser': 1,
      'seb_quitpassword': _kennwort,
      'seb_showtime': 0,
    });
    expect(antwort, contains('verified: true'));
    expect(doppel.werte['seb_quitpassword'], _kennwort);
    expect(doppel.werte['seb_showtime'], '0');
    for (final art in Art.values) {
      expect(stand.zeilen(art).join('\n'), isNot(contains(_kennwort)), reason: art.name);
    }
  });

  test('Kennwort inzwischen geändert: weder Meldung noch Protokoll nennen die Werte (A4)', () async {
    const neu = 'Zz-Anders-8!';
    doppel.werte['seb_requiresafeexambrowser'] = '1';
    doppel.werte['seb_quitpassword'] = _kennwort;
    final o = await ordner();
    doppel.werte['seb_quitpassword'] = neu;
    final antwort = await stand.ohneFreigabe('aendern', {'ordner': o, 'einstellungen': {'seb_quitpassword': 'Zz-Dritt-9!'}});
    expect(antwort, contains('Einstellung seb_quitpassword wurde in Moodle seit dem Lesen geändert.'));
    final alles = [antwort, for (final art in Art.values) ...stand.zeilen(art)].join('\n');
    expect(alles, isNot(contains(_kennwort)));
    expect(alles, isNot(contains(neu)));
    expect(doppel.posts, isEmpty);
  });

  group('Werte, die Moodle im gewählten SEB-Modus nicht verwendet, werden abgewiesen', () {
    test('ohne SEB', () => abgewiesen({'seb_quitpassword': _kennwort}, 'seb_requiresafeexambrowser'));
    test('Prüfungsschlüssel beim manuellen Einrichten', () async {
      doppel.werte['seb_requiresafeexambrowser'] = '1';
      await abgewiesen({'seb_allowedbrowserexamkeys': 'abc'}, 'seb_allowedbrowserexamkeys');
    });
    test('Kennwort ohne erlaubtes Beenden', () => abgewiesen(
        {'seb_requiresafeexambrowser': 1, 'seb_allowuserquitseb': 0, 'seb_quitpassword': _kennwort},
        'seb_allowuserquitseb'));
    test('Uhrzeit ohne Taskleiste',
        () => abgewiesen({'seb_requiresafeexambrowser': 1, 'seb_showsebtaskbar': 0, 'seb_showtime': 1}, 'seb_showsebtaskbar'));
    test('Vorlage außerhalb des Vorlagen-Modus',
        () => abgewiesen({'seb_requiresafeexambrowser': 1, 'seb_templateid': 1}, 'seb_templateid'));
  });

  test('Bei Versuchen sind die Felder eingefroren: verständliche Meldung', () async {
    doppel.eingefroren = true;
    await abgewiesen({'seb_requiresafeexambrowser': 1}, 'Versuche');
  });

  group('Weg von Modus 3 mit hochgeladener Datei', () {
    setUp(() {
      doppel.werte['seb_requiresafeexambrowser'] = '3';
      doppel.datei = ('zz.seb', '<plist>ZZ</plist>');
    });

    for (final modus in [0, 1]) {
      test('nach $modus: die Freigabe nennt die Löschung der Datei', () async {
        final a = await stand.mitFreigabe(
            'aendern', {'ordner': await ordner(), 'einstellungen': {'seb_requiresafeexambrowser': modus}}, ja: true);
        expect(a.anfrage.punkte.join('\n'), contains('.seb-Datei wird von Moodle entfernt'));
        expect(a.antwort, contains('verified: true'));
        expect(doppel.datei, isNull);
      });

      test('nach $modus: die lokale Datei dabei zu löschen ist erlaubt', () async {
        final o = await ordner();
        File('$o/bereiche/filemanager_sebconfigfile/zz.seb').deleteSync();
        final antwort = await aendern({'seb_requiresafeexambrowser': modus}, in_: o);
        expect(antwort, contains('verified: true'));
        expect(doppel.datei, isNull);
      });
    }

    test('im Modus 3 bleibt die Freigabe ohne den Hinweis', () async {
      final a = await stand.mitFreigabe(
          'aendern', {'ordner': await ordner(), 'einstellungen': {'seb_showsebdownloadlink': 0}}, ja: true);
      expect(a.anfrage.punkte.join('\n'), isNot(contains('entfernt')));
    });
  });

  test('Fehlt die Modusauswahl im Formular, nennt die Meldung die Gründe', () async {
    doppel.werte.remove('seb_requiresafeexambrowser');
    await abgewiesen({'seb_showtime': 0}, 'lässt sich in diesem Formular nicht setzen');
  });

  group('Konfigurationsdatei', () {
    Future<String> mitDatei() async {
      final o = await ordner();
      File('$o/bereiche/filemanager_sebconfigfile/zz.seb')
        ..createSync(recursive: true)
        ..writeAsStringSync('<plist>ZZ</plist>');
      return o;
    }

    test('hochladen im Modus 3, zurückgelesen', () async {
      final o = await mitDatei();
      final antwort = await aendern({'seb_requiresafeexambrowser': 3}, in_: o);
      expect(antwort, contains('verified: true'));
      expect(doppel.datei, ('zz.seb', '<plist>ZZ</plist>'));
    });

    test('ohne Modus 3 wird nichts hochgeladen', () async {
      final o = await mitDatei();
      final antwort = await stand.ohneFreigabe('aendern', {'ordner': o});
      expect(antwort, contains('seb_requiresafeexambrowser'));
      expect(doppel.posts, isEmpty);
      expect(doppel.datei, isNull);
      expect(stand.sperren, isEmpty);
    });
  });
}
