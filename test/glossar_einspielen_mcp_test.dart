// glossar_einspielen (#325) through MCP against a double of Moodle's import
// page. No entry, list or export page is ever loaded.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:xml/xml.dart';

import 'hilfen/glossar_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

late GlossarDoppel _doppel;
late SchreibPruefstand _stand;

Map<String, Object?> _args(List<Map<String, Object?>> entries, {String? folder}) =>
    {'cmid': glossarCmid, 'name': glossarName, 'eintraege': entries, 'ordner': ?folder};

Map<String, Object?> _entry(String concept, [String text = 'ZZ Text']) => {'begriff': concept, 'erklaerung': text};

void _file(String relative, List<int> bytes) => File('${_stand.arbeitsordner}/$relative')
  ..parent.createSync(recursive: true)
  ..writeAsBytesSync(bytes);

void main() {
  setUp(() async {
    _doppel = GlossarDoppel();
    _stand = await SchreibPruefstand.starten(_doppel);
    await _stand.ohneFreigabe('status', {});
  });
  tearDown(() => _stand.stoppen());

  test('approval, file with aliases, categories, image and attachment, result per entry', () async {
    _file('glossar/dateien/zz-bild.png', [1, 2, 3]);
    _file('glossar/dateien/zz-blatt.pdf', [4, 5]);
    final a = await _stand.mitFreigabe(
      'glossar_einspielen',
      _args([
        {
          'begriff': 'Ohm & Volt',
          'erklaerung': '<p>ZZ <img class="img-fluid" src="@@PLUGINFILE@@/zz-bild.png" alt="ZZ"></p>',
          'synonyme': ['ZZ Synonym'],
          'kategorien': ['ZZ Kategorie'],
          'anhaenge': ['zz-blatt.pdf'],
        },
        _entry('zz alt', 'Zeile <1>\n\nzwei'),
      ], folder: 'glossar'),
      ja: true,
    );
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(
      a.anfrage.punkte.join('\n'),
      allOf(contains('ZZ Testkurs'), contains(glossarName), contains('2 Begriff'), contains('Ohm & Volt'),
          contains('lehnt Moodle ab'), contains('sofort frei'), contains('verborgen')),
    );
    final xml = _doppel.datei!;
    final first = xml.findAllElements('ENTRY').first;
    expect(first.findAllElements('CONCEPT').single.innerText, 'Ohm & Volt');
    expect(first.findAllElements('ALIAS').single.innerText, 'ZZ Synonym');
    expect(first.findAllElements('CATEGORY').single.findElements('NAME').single.innerText, 'ZZ Kategorie');
    final files = first.findElements('ENTRYFILES').single;
    expect(files.findAllElements('FILENAME').single.innerText, 'zz-bild.png');
    expect(base64Decode(files.findAllElements('CONTENTS').single.innerText), [1, 2, 3]);
    expect(first.findElements('ATTACHMENTFILES').single.findAllElements('FILENAME').single.innerText, 'zz-blatt.pdf');
    expect(xml.findAllElements('DEFINITION').last.innerText, '<p>Zeile &lt;1&gt;</p><p>zwei</p>');
    expect(_doppel.gesendet.single, allOf(containsPair('dest', 'current'), containsPair('catsincl', '1')));
    expect(
      a.antwort,
      allOf(contains('Angenommen'), contains('1 von 2'), contains('„Ohm & Volt“: eingespielt'),
          contains('„zz alt“: abgelehnt'), contains('verified: false'), contains('Nicht geprüft: Inhalt')),
    );
    expect(a.antwort, isNot(contains(fremd)));
    expect(_stand.protokoll.eintraege.map((e) => e.text).join('\n'), isNot(contains(fremd)));
    expect(_stand.sperren, isEmpty);
  });

  test('duplicates allowed: the approval says so, a second call works', () async {
    _doppel.doppelteErlaubt = true;
    for (var i = 0; i < 2; i++) {
      final a = await _stand.mitFreigabe('glossar_einspielen', _args([_entry('ZZ Alt')]), ja: true);
      expect(a.anfrage.punkte.first, contains('ein zweites Mal'));
      expect(a.antwort, contains('„ZZ Alt“: eingespielt'));
    }
    expect(_doppel.gesendet.last, isNot(contains('catsincl')));
  });

  test('entries are linked if the glossary links', () async {
    for (final on in [false, true]) {
      _doppel.verlinkt = on;
      final a = await _stand.mitFreigabe('glossar_einspielen', _args([_entry('ZZ Link $on')]), ja: true);
      expect(_doppel.datei!.findAllElements('USEDYNALINK').first.innerText, on ? '1' : '0');
      expect(a.anfrage.punkte.join('\n').contains('verlinkt sie in den Texten'), on);
    }
  });

  test('rejected concept with a raw ampersand is recognised', () async {
    _doppel.vorhanden.add('ZZ R&D');
    final a = await _stand.mitFreigabe('glossar_einspielen', _args([_entry('ZZ R&D'), _entry('ZZ Neu')]), ja: true);
    expect(a.antwort, allOf(contains('„ZZ R&D“: abgelehnt'), contains('„ZZ Neu“: eingespielt')));
  });

  test('counts and names do not fit: no concept is called imported', () async {
    _doppel.verschweigt = true;
    final a = await _stand.mitFreigabe('glossar_einspielen', _args([_entry('ZZ Alt'), _entry('ZZ Neu')]), ja: true);
    expect(a.antwort, allOf(contains('1 von 2'), contains('nicht eindeutig'), isNot(contains('“: eingespielt'))));
  });

  test('refused before sending: duplicate, code, frame, file, wrong name', () async {
    for (final (args, expected) in [
      (_args([_entry('ZZ A'), _entry('zz a')]), 'doppelt im Auftrag'),
      (_args([_entry('ZZ A', '<p onclick="x()">ZZ</p>')]), 'Code'),
      (_args([_entry('ZZ A', '<iframe src="https://moodle.schule.example"></iframe>')]), 'Rahmen'),
      (_args([_entry('<b>ZZ</b>')]), 'ohne < und >'),
      (_args([_entry('ZZ A', '<img src="@@PLUGINFILE@@/fehlt.png">')], folder: 'leer'), 'fehlt.png fehlt'),
      ({..._args([_entry('ZZ A')]), 'name': 'ZZ Anderes'}, 'ZZ Anderes'),
    ]) {
      expect(await _stand.ohneFreigabe('glossar_einspielen', args), contains(expected));
    }
    expect(_doppel.gesendet, isEmpty);
    expect(_doppel.datei, isNull);
  });
}
