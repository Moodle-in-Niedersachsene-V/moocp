// Kennwort- und Schlüsselfelder (E49, E50, #642): Von geheimen erfährt die KI
// nur, ob sie gesetzt sind; Wegwerfkennwörter liest und setzt sie.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 30;
const _name = 'ZZ Werkzeug';
const _schluessel = 'zz-consumer-4711';
const _kennwort = 'Zz-Geheim-7!';

/// Eine Aktivität, deren Formular die Felder aus [felder] trägt:
/// Name -> (Art des Steuerelements wie in Moodle, Wert).
class _Doppel extends MoodleDoppel {
  _Doppel(this.modul, this.felder) {
    aktivitaet(_cmid, modul, _name);
    modeditZusatz[_cmid] = () {
      const esc = HtmlEscape(HtmlEscapeMode.attribute);
      return felder.entries.map((e) {
        final (art, wert) = e.value;
        final typ = art == 'passwordunmask' ? 'password' : art;
        return '<div class="row fitem" id="fitem_id_${e.key}"><label class="col-form-label">${e.key}</label>'
            '<div class="felement" data-fieldtype="$art"><input type="$typ" name="${e.key}" id="id_${e.key}" '
            'value="${esc.convert(wert)}" data-initial-value="${esc.convert(wert)}"></div></div>';
      }).join();
    };
    formulare['/course/modedit.php'] = SeitenFormular((_, f) {
      posts.add(f);
      for (final e in felder.entries.toList()) {
        if (f[e.key] case final wert?) felder[e.key] = (e.value.$1, wert.last);
      }
      umbenennen(_cmid, f['name']!.last);
    });
  }

  final String modul;
  final Map<String, (String, String)> felder;
  final posts = <Map<String, List<String>>>[];
}

void main() {
  SchreibPruefstand? stand;
  tearDown(() async {
    await stand?.stoppen();
    stand = null;
  });

  Future<(_Doppel, String antwort, String ordner)> lesen(String modul, Map<String, (String, String)> felder) async {
    final doppel = _Doppel(modul, felder);
    stand = await SchreibPruefstand.starten(doppel);
    final antwort = await stand!.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
    return (doppel, antwort, RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(antwort)![1]!);
  }

  /// Alles, was im Arbeitsordner liegt.
  String abgelegt() => Directory(stand!.arbeitsordner)
      .listSync(recursive: true)
      .whereType<File>()
      .map((f) => utf8.decode(f.readAsBytesSync(), allowMalformed: true))
      .join('\n');

  String protokoll() => [for (final art in Art.values) ...stand!.zeilen(art)].join('\n');

  Map<String, String> einstellungen(String ordner) => {
        for (final e in jsonDecode(File('$ordner/einstellungen.json').readAsStringSync()) as List)
          '${e['schluessel']}': '${e['wert']}',
      };

  test('externes Tool: Schlüssel und Kennwort stehen nirgends, nur ob sie gesetzt sind', () async {
    final (_, antwort, ordner) = await lesen('lti', {
      'resourcekey': ('text', _schluessel),
      'password': ('passwordunmask', _kennwort),
      'secureicon': ('text', 'https://tool.schule.example/i.png'),
    });
    expect(einstellungen(ordner), containsPair('resourcekey', 'gesetzt'));
    expect(einstellungen(ordner), containsPair('password', 'gesetzt'));
    expect(einstellungen(ordner), containsPair('secureicon', 'https://tool.schule.example/i.png'));
    final alles = [antwort, abgelegt(), protokoll()].join('\n');
    expect(alles, isNot(contains(_schluessel)));
    expect(alles, isNot(contains(_kennwort)));
  });

  test('unbekannte Aktivitätsart: jedes Kennwort- oder Schlüsselfeld ist geheim, leere heißen „nicht gesetzt"', () async {
    final (_, antwort, ordner) = await lesen('zzunbekannt', {
      'zugang': ('passwordunmask', _kennwort),
      'apikey': ('text', _schluessel),
      'password': ('passwordunmask', ''),
    });
    expect(einstellungen(ordner), {
      'zugang': 'gesetzt',
      'apikey': 'gesetzt',
      'password': 'nicht gesetzt',
    });
    final alles = [antwort, abgelegt(), protokoll()].join('\n');
    expect(alles, isNot(contains(_schluessel)));
    expect(alles, isNot(contains(_kennwort)));
  });

  for (final (modul, feld) in [('quiz', 'quizpassword'), ('quiz', 'seb_quitpassword'), ('lesson', 'password')]) {
    test('Wegwerfkennwort $modul/$feld: die KI liest es, das Protokoll nennt es nicht', () async {
      final (_, _, ordner) = await lesen(modul, {feld: ('passwordunmask', _kennwort)});
      expect(einstellungen(ordner), containsPair(feld, _kennwort));
      expect(protokoll(), isNot(contains(_kennwort)));
    });
  }

  test('ein Wegwerfkennwort setzt aendern; das Protokoll nennt es nicht', () async {
    final (doppel, _, ordner) = await lesen('quiz', {'quizpassword': ('passwordunmask', _kennwort)});
    final a = await stand!
        .mitFreigabe('aendern', {'ordner': ordner, 'einstellungen': {'quizpassword': 'Zz-Neu-9!'}}, ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(doppel.posts.single['quizpassword'], ['Zz-Neu-9!']);
    expect(protokoll(), isNot(contains('Zz-Neu-9!')));
    expect(protokoll(), isNot(contains(_kennwort)));
  });

  test('aendern setzt ein geheimes Feld nicht; der neue Wert steht in keinem Protokoll', () async {
    final (doppel, _, ordner) = await lesen('page', {
      'resourcekey': ('text', _schluessel),
      'password': ('passwordunmask', _kennwort),
    });
    for (final feld in ['resourcekey', 'password']) {
      final antwort = await stand!.ohneFreigabe('aendern', {'ordner': ordner, 'einstellungen': {feld: 'Zz-Neu-9!'}});
      expect(antwort, contains('Kennwort oder diesen Schlüssel setzt die App nicht'));
      expect(antwort, isNot(contains(_schluessel)));
      expect(antwort, isNot(contains(_kennwort)));
    }
    expect(doppel.posts, isEmpty);
    expect(stand!.sperren, isEmpty);
    expect(protokoll(), isNot(contains('Zz-Neu-9!')));
  });

  test('beim Speichern anderer Einstellungen bleibt der geheime Wert in Moodle erhalten', () async {
    final (doppel, _, ordner) = await lesen('page', {
      'resourcekey': ('text', _schluessel),
      'password': ('passwordunmask', _kennwort),
      'idnumber': ('text', ''),
    });
    final a = await stand!
        .mitFreigabe('aendern', {'ordner': ordner, 'einstellungen': {'idnumber': 'ZZ-1'}}, ja: true);
    expect(doppel.posts.single['resourcekey'], [_schluessel]);
    expect(doppel.posts.single['password'], [_kennwort]);
    final alles = [a.antwort, a.anfrage.titel, ...a.anfrage.punkte, abgelegt(), protokoll()].join('\n');
    expect(alles, isNot(contains(_schluessel)));
    expect(alles, isNot(contains(_kennwort)));
  });
}
