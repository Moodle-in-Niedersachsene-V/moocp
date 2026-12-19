// Die Entscheidung über eine Anfrage des Browsers der Bildschirmfotos als
// Tabelle, ohne Browser (A1): Methode, Adresse, Art, Inhalt -> beantworten,
// sperren oder durchlassen. Mit Synthetikdaten.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/browser_entscheidung.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';

const _basis = 'https://moodle.schule.example';
const _seite = '/mod/page/view.php?id=7';
const _mathjax = 'https://cdn.example/npm/mathjax@3.2.2/';
const _dienste = '[{"methodname":"core_get_string","args":{}}]';

typedef _Zeile = ({
  String name,
  String methode,
  String adresse,
  RessourcenArt art,
  BrowserRumpf rumpf,
  Type erwartet,
  String? befund,
});

_Zeile _z(
  String name,
  String adresse,
  Type erwartet, {
  String methode = 'GET',
  RessourcenArt art = RessourcenArt.sonstiges,
  BrowserRumpf rumpf = const KeinRumpf(),
  String? befund,
}) => (name: name, methode: methode, adresse: adresse, art: art, rumpf: rumpf, erwartet: erwartet, befund: befund);

Aufnahmeentscheider _entscheider(
  String basis,
  List<String> geholt, {
  Antwort? antwort,
  void Function(String)? mathjaxErlauben,
}) => Aufnahmeentscheider(
  instanz: Instanzadresse.ausEingabe(basis)!,
  seite: _seite,
  mathjaxErlauben: mathjaxErlauben,
  holen: (methode, adresse, {required seiten, rumpf, dokument = false}) async {
    geholt.add('$methode $adresse');
    return antwort ??
        Antwort(
          200,
          Uri.parse(adresse),
          Uint8List.fromList(utf8.encode('<script>"src":"https:\\/\\/cdn.example\\/npm\\/mathjax@3.2.2\\/es5\\/x.js"</script>')),
          'text/html',
        );
  },
);

void main() {
  for (final basis in [_basis, '$_basis/schule']) {
    group('Tabelle, Moodle unter $basis', () {
      final tabelle = <_Zeile>[
        _z('die aufgenommene Seite', '$basis$_seite', Beantworten, art: RessourcenArt.dokument),
        _z('eine andere Seite im Rahmen', '$basis/mod/page/view.php?id=8', Sperren,
            art: RessourcenArt.dokument, befund: 'nicht die aufgenommene Seite'),
        _z('Rahmen mit keiner Ansicht', '$basis/user/profile.php?id=3', Sperren,
            art: RessourcenArt.dokument, befund: 'Datenschutz-Sperre'),
        _z('interaktives Element im abgeschotteten Rahmen', '$basis/pluginfile.php/5/mod_page/content/0/e.html',
            Beantworten, art: RessourcenArt.dokument),
        _z('Skript aus dem abgeschotteten Rahmen von STACK',
            '$basis/question/type/stack/corsscripts/cors.php?name=stackjsvle.js', Beantworten),
        _z('fremdes Skript aus dem abgeschotteten Rahmen', 'https://fremd.example/x.js', Sperren),
        _z('fremdes Bild', 'https://fremd.example/x.png', Sperren, art: RessourcenArt.bild, befund: 'fremder Rechner'),
        _z('derselbe Rechner unter anderem Port', 'https://moodle.schule.example:8443/theme/styles.php/boost/1/all',
            Sperren, art: RessourcenArt.stylesheet, befund: 'außerhalb der Moodle-Instanz'),
        _z('Bewertungen', '$basis/grade/report/grader/index.php?id=12', Sperren, befund: 'Datenschutz-Sperre'),
        _z('Profilbild', '$basis/pluginfile.php/1/user/icon/boost/f1', Sperren,
            art: RessourcenArt.bild, befund: 'Datenschutz-Sperre'),
        _z('eingebettete Daten', 'data:image/png;base64,AA==', Durchlassen, art: RessourcenArt.bild),
        _z('Dienst für Sprachtexte mit Inhalt', '$basis/lib/ajax/service.php', Beantworten,
            methode: 'POST', rumpf: const RumpfText(_dienste)),
        _z('anderer Dienst', '$basis/lib/ajax/service.php', Sperren,
            methode: 'POST', rumpf: const RumpfText('[{"methodname":"core_user_get_users"}]')),
        _z('Dienst ohne Inhalt', '$basis/lib/ajax/service.php', Sperren, methode: 'POST'),
        _z('Dienst mit unbekanntem Inhalt', '$basis/lib/ajax/service.php?info=core_get_string', Sperren,
            methode: 'POST', rumpf: const RumpfUnbekannt(), befund: rumpfUnbekannt),
        _z('Bewertungen mit unbekanntem Inhalt', '$basis/grade/report/grader/index.php', Sperren,
            methode: 'POST', rumpf: const RumpfUnbekannt(), befund: 'Datenschutz-Sperre'),
        _z('fremder Rechner mit unbekanntem Inhalt', 'https://fremd.example/sammeln', Sperren,
            methode: 'POST', rumpf: const RumpfUnbekannt(), befund: rumpfUnbekannt),
      ];
      for (final z in tabelle) {
        test('${z.name}: ${z.erwartet}', () async {
          final geholt = <String>[];
          final e = await _entscheider(basis, geholt).entscheiden(
            BrowserAnfrage(methode: z.methode, adresse: z.adresse, art: z.art, rumpf: z.rumpf),
          );
          expect(e.runtimeType, z.erwartet);
          expect(geholt, z.erwartet == Beantworten ? ['${z.methode} ${z.adresse}'] : isEmpty);
          if (z.befund != null) expect(e.befund, contains(z.befund));
        });
      }
    });
  }

  test('MathJax lädt der Browser erst selbst, wenn die Seite die Adresse genannt hat', () async {
    const anfrage = BrowserAnfrage(methode: 'GET', adresse: '${_mathjax}es5/tex.js', art: RessourcenArt.sonstiges);
    final e = _entscheider(_basis, []);
    expect(await e.entscheiden(anfrage), isA<Sperren>());
    await e.entscheiden(const BrowserAnfrage(methode: 'GET', adresse: '$_basis$_seite', art: RessourcenArt.dokument));
    final danach = await e.entscheiden(anfrage);
    expect(danach, isA<Durchlassen>());
    expect(danach.zeilen.single.art, Art.moodle);
    expect(danach.zeilen.single.text, contains('Browser direkt: GET cdn.example/npm/mathjax@3.2.2/es5/tex.js'));
    expect(e.direkt, 1);
    expect(e.ueberApp, 1);
  });

  test('MathJax: Der Tunnel der App wird geöffnet, bevor die Seite beim Browser ankommt', () async {
    final erlaubt = <String>[];
    final e = _entscheider(_basis, [], mathjaxErlauben: erlaubt.add);
    final r = await e.entscheiden(
      const BrowserAnfrage(methode: 'GET', adresse: '$_basis$_seite', art: RessourcenArt.dokument),
    );
    expect(r, isA<Beantworten>());
    expect(erlaubt, ['cdn.example:443']);
    // Nur die erste Seite sagt es; später ändert sich nichts.
    await e.entscheiden(
      const BrowserAnfrage(methode: 'GET', adresse: '$_basis$_seite', art: RessourcenArt.dokument),
    );
    expect(erlaubt, hasLength(1));
  });

  test('Datenschutz steht als Sperre im Protokoll, ohne Werte; Nebensachen nur als Hinweis', () async {
    final e = _entscheider(_basis, []);
    final schutz = await e.entscheiden(
      const BrowserAnfrage(methode: 'GET', adresse: '$_basis/user/view.php?id=4711', art: RessourcenArt.sonstiges),
    );
    expect(schutz.zeilen.single.art, Art.gesperrt);
    expect(schutz.zeilen.single.text, isNot(contains('4711')));
    final neben = await e.entscheiden(
      const BrowserAnfrage(methode: 'GET', adresse: '$_basis/lib/nirgends.php', art: RessourcenArt.sonstiges),
    );
    expect(neben.zeilen.single.art, Art.info);
    expect(neben.zeilen.single.text, contains('fürs Bild nicht nötig'));
    expect(neben.befund, isNull);
    expect(e.befunde, hasLength(1));
  });

  test('Umleitung der aufgenommenen Seite: Ziel darf als Seite geladen werden, Kopfzeile geht mit', () async {
    const vorschau = '$_basis/question/bank/previewquestion/preview.php?id=1&cmid=2&previewid=3';
    final geholt = <String>[];
    final e = _entscheider(
      _basis,
      geholt,
      antwort: Antwort(
        303,
        Uri.parse('$_basis$_seite'),
        Uint8List(0),
        'text/html',
        ort: vorschau,
        instanz: Instanzadresse.ausEingabe(_basis),
      ),
    );
    final erste = await e.entscheiden(
      const BrowserAnfrage(methode: 'GET', adresse: '$_basis$_seite', art: RessourcenArt.dokument),
    ) as Beantworten;
    expect(erste.status, 303);
    expect(erste.kopfzeilen, contains(('Location', vorschau)));
    expect(
      await e.entscheiden(const BrowserAnfrage(methode: 'GET', adresse: vorschau, art: RessourcenArt.dokument)),
      isA<Beantworten>(),
    );
  });

  test('STACK-Skripte bekommen Access-Control-Allow-Origin, andere Dateien nicht', () async {
    final e = _entscheider(_basis, []);
    Future<List<(String, String)>> kopf(String adresse) async => ((await e.entscheiden(
          BrowserAnfrage(methode: 'GET', adresse: adresse, art: RessourcenArt.sonstiges),
        ))
        as Beantworten)
        .kopfzeilen;
    expect(await kopf('$_basis/question/type/stack/corsscripts/cors.php?name=a.js'),
        contains(('Access-Control-Allow-Origin', '*')));
    expect((await kopf('$_basis/theme/styles.php/boost/1/all')).map((k) => k.$1), isNot(contains('Access-Control-Allow-Origin')));
  });

  test('scheitert das Holen: sperren, ein Befund je Adresse', () {
    final e = _entscheider(_basis, []);
    const anfrage = BrowserAnfrage(methode: 'GET', adresse: '$_basis/theme/image.php?image=a', art: RessourcenArt.bild);
    final erste = e.gescheitert(anfrage, MoodleFehler('Zeitüberschreitung')) as Sperren;
    expect(erste.gescheitert, isTrue);
    expect(erste.befund, contains('Zeitüberschreitung'));
    expect(e.gescheitert(anfrage, StateError('geheim')).befund, isNull);
    expect(e.befunde, hasLength(1));
  });
}
