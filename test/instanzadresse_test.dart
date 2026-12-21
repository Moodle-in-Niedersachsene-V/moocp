// Die wwwroot einer Instanz und die Grenze zwischen Moodle-Pfaden und Adressen
// (E40, lib/moodle/instanzadresse.dart). Jede eingehende Adresse, die nicht zu
// dieser Instanz gehört, ist fremd: andere Herkunft, ein Pfad neben dem
// Basispfad oder ein Pfad, den ein Server anders lesen könnte als die App.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/instanzadresse.dart';

import 'hilfen/nur_code.dart';

Instanzadresse _i(String s) => Instanzadresse.ausEingabe(s)!;

const _h = 'https://moodle.schule.example';

/// Argumente der Aufrufe von `.relativ(` und `.relativImInhalt(` in [quelltext],
/// mit ausgeglichenen Klammern.
List<String> _argumente(String quelltext) {
  final ergebnis = <String>[];
  for (final m in RegExp(r'\.relativ(?:ImInhalt)?\(').allMatches(quelltext)) {
    var tiefe = 1;
    var i = m.end;
    while (i < quelltext.length && tiefe > 0) {
      if (quelltext[i] == '(') tiefe++;
      if (quelltext[i] == ')') tiefe--;
      i++;
    }
    ergebnis.add(quelltext.substring(m.end, i - 1));
  }
  return ergebnis;
}

/// Ob ein Argument geparsten oder aus einer Uri gewonnenen Text hineinreicht:
/// Uri.parse hat dann schon normalisiert, was abgelehnt gehört.
final RegExp _geparst = RegExp(r'Uri\.(?:parse|tryParse)\(|Uri\(|\.toString\(\)|\.resolve(?:Uri)?\(|\.replace\(');

/// Die Dateien, in denen aus der Adresse einer Antwort ein Anfrageziel wird.
const _formulardateien = [
  'bewertung.dart',
  'formular_schreiben.dart',
  'fragen.dart',
  'gruppierung.dart',
  'sicherung.dart',
  'wiederherstellung.dart',
  'wiki.dart',
];

/// Eine Antwortadresse als Quelle: `adresse.resolve(`, `adresse.resolveUri(`
/// (auch in `Uri.parse(x.adresse).resolve(`), `adresse.path` und
/// `seite.resolve(`.
///
/// Dokumentierte Lücke, für PR 2: Eine Adresse, die als Zeichenkette aus Moodles
/// Antwort (Link, Umleitung, JSON) unverändert in `lesen` geht, trifft kein
/// Muster. Quelle → Abruf: fragen.dart 94 → 97, 242 → 243, 547 → 548;
/// formular_lesen.dart 483 → 491; wiederherstellung_anhaenge.dart 354 → 361.
final RegExp _antwortadresse = RegExp(
    r'\b[Aa]dresse\s*\)?\s*[!?]?\.\s*(?:resolve(?:Uri)?\s*\(|path\b)|\bseite\s*[!?]?\.\s*resolve(?:Uri)?\s*\(');

/// [_antwortadresse] und dazu die Adresse einer Antwort als Argument oder
/// Wert (`r.adresse`, `ende.adresse`, `antwort.adresse`, `seite.adresse`, ohne
/// folgendes `.path` oder `resolve`): Wer mit ihr vergleicht oder sie
/// weiterreicht, sieht den Basispfad der Instanz mit (E40). Gemeint ist der
/// Moodle-Pfad der Antwort.
final RegExp _antwortadresseMitArgument = RegExp(
  '${_antwortadresse.pattern}|'
  r'\b(?:r|ende|antwort|seite)\s*[!?]?\.\s*adresse\b(?!\s*[!?]?\.\s*(?:path\b|resolve))',
);

/// Die Zeilen von [quelltext] mit Treffern von [muster] (sonst
/// [_antwortadresse]) außerhalb von Kommentaren und Zeichenketten; die Zeile
/// wie im Quelltext, damit Ausnahmen ihren Text sehen.
List<({int nr, String zeile})> _antwortadressen(String quelltext, {RegExp? muster}) {
  final code = nurCode(quelltext);
  final zeilen = quelltext.split('\n');
  int zeilennummer(int stelle) => '\n'.allMatches(code.substring(0, stelle)).length + 1;
  // Je Zeile ein Treffer, auch wenn sie das Muster zweimal enthält.
  return [
    for (final nr in {for (final m in (muster ?? _antwortadresse).allMatches(code)) zeilennummer(m.start)})
      (nr: nr, zeile: zeilen[nr - 1].trim()),
  ];
}

/// Erlaubte Treffer: Datei, Ausschnitt der Zeile, Grund. Höchstens sechs.
const _ausnahmen = [
  (datei: 'wiki.dart', ausschnitt: "liste.adresse.resolve('view.php')", grund: 'nur Vergleich, nichts wird gesendet'),
  (datei: 'wiki.dart', ausschnitt: 'liste.adresse.resolveUri(href)', grund: 'nur Vergleich, nichts wird gesendet'),
];

/// Erlaubte Treffer von [_antwortadresseMitArgument] in lib/: Datei,
/// Ausschnitt der Zeile, Grund. Höchstens zehn, jede genau einmal verwendet.
const _ausnahmenLib = [
  (datei: 'lib/moodle/wiki.dart', ausschnitt: "liste.adresse.resolve('view.php')", grund: 'nur Vergleich, nichts wird gesendet'),
  (datei: 'lib/moodle/wiki.dart', ausschnitt: 'liste.adresse.resolveUri(href)', grund: 'nur Vergleich, nichts wird gesendet'),
  (
    datei: 'lib/moodle/moodle_zugang.dart',
    ausschnitt: 'pfad = pfad ?? (adresse.hasQuery',
    grund: 'Fallback des Konstruktors von Antwort',
  ),
  (
    datei: 'lib/moodle/moodle_zugang.dart',
    ausschnitt: 'ziel = r.adresse.resolve(ort)',
    grund: 'SSO/Anmeldeseite, bei den Maintainern (#197)',
  ),
  (
    datei: 'lib/moodle/moodle_zugang.dart',
    ausschnitt: 'Anmeldeseite.ausUmleitung(r.adresse, ziel)',
    grund: 'SSO/Anmeldeseite, bei den Maintainern (#197)',
  ),
  (
    datei: 'lib/moodle/moodle_zugang.dart',
    ausschnitt: 'Anmeldeseite.ausText(r.adresse, r.text)',
    grund: 'SSO/Anmeldeseite, bei den Maintainern (#197)',
  ),
  (
    datei: 'lib/moodle/moodle_zugang.dart',
    ausschnitt: 'Anmeldeseite.ausText(seite.adresse, seite.text)',
    grund: 'SSO/Anmeldeseite, bei den Maintainern (#197)',
  ),
  (
    datei: 'lib/moodle/anmeldeseite.dart',
    ausschnitt: 'ziel = seite.resolve(href)',
    grund: 'SSO/Anmeldeseite, bei den Maintainern (#197)',
  ),
  (
    datei: 'lib/moodle/wiederherstellung.dart',
    ausschnitt: 'moodle.umleitungsziel(r) ?? r.adresse',
    grund: 'Nebenfund, eigenes Issue',
  ),
];

/// Ein Glied einer Kette: ein Bezeichner oder ein Aufruf ohne innere Klammern.
const _glied = r'[A-Za-z_$][\w$]*(?:\([^()]*\))?';
const _kette = '$_glied(?:\\s*[!?]?\\.\\s*$_glied)*!?';
const _operand = '(?:$_kette|' r"""'[^']*'|"[^"]*")""";

/// Ein Vergleich zweier Ketten oder Zeichenketten.
final RegExp _vergleich = RegExp('(?<![\\w\$])$_operand\\s*[!=]=\\s*$_operand');

/// Die Stellen in [quelltext], die eine Adresse selbst bauen oder ihre
/// Zugehörigkeit zur Instanz selbst beurteilen, statt über [Instanzadresse] zu
/// gehen (E40). Gesucht wird auf [nurCode]; der Schlüssel ist der Originaltext
/// der Stelle, [einzeilig]. Die Arten:
///
///  - `resolve`: `.resolve(`, `.resolveUri(`;
///  - `replace-pfad`: `.replace(` mit `path:` oder `pathSegments:` als eigenem
///    Argument;
///  - `uri-bau`: `Uri(`, `Uri.http(`, `Uri.https(`, auch hinter einem
///    Importpräfix (`core.Uri(`); ein `host:` darin zählt nicht extra;
///  - `origin`: `.origin`;
///  - `host-vergleich`: `==` oder `!=` mit `.host` in einem der Operanden;
///  - `host-argument`: ein Aufruf mit dem Argument `host:`.
///
/// Gefunden wird nur, was genau so geschrieben ist; das ist kein Dart-Parser.
/// Nicht gefunden werden: Leerraum vor der Klammer (`.resolve (`), ein Verweis
/// auf die Methode ohne Aufruf (`a.resolve`), ein anders benannter Typalias von
/// Uri, geschachtelte Klammern in einem Operanden, Verkettung in Zeichenketten
/// (`'$h$pfad'`) und `Uri.parse` darauf, Vergleiche über einen
/// zwischengespeicherten Rechner, `endsWith` und `contains`, `replace` ohne
/// Pfad. Für die Stellen, an denen das zählt, stehen die Verhaltenstests.
List<({int zeile, String art, String schluessel})> _adressbau(String quelltext) {
  final code = nurCode(quelltext);
  int zeile(int stelle) => '\n'.allMatches(code.substring(0, stelle)).length + 1;
  bool hatArgument(Aufruf a, String namen) =>
      a.argumente.any((x) => RegExp('^(?:$namen)\\s*:').hasMatch(x.code));
  // Ein Importpräfix (`core.Uri(`) gehört zum Schlüssel.
  final uriBau = aufrufe(quelltext, RegExp(r'(?:\b\w+\.)?\bUri(?:\.https?)?\('));
  final uriEnden = {for (final a in uriBau) a.ende};
  return [
    for (final a in aufrufe(quelltext, RegExp(r'\.resolve(?:Uri)?\(')))
      (zeile: a.zeile, art: 'resolve', schluessel: a.text),
    for (final a in aufrufe(quelltext, RegExp(r'\.replace\(')))
      if (hatArgument(a, 'path|pathSegments')) (zeile: a.zeile, art: 'replace-pfad', schluessel: a.text),
    for (final a in uriBau) (zeile: a.zeile, art: 'uri-bau', schluessel: a.text),
    for (final m in RegExp(r'\.origin\b').allMatches(code))
      (
        zeile: zeile(m.start),
        art: 'origin',
        schluessel: einzeilig(quelltext.substring(empfaengerAnfang(code, m.start), m.end)),
      ),
    for (final m in _vergleich.allMatches(code))
      if (RegExp(r'\.\s*host\b').hasMatch(m[0]!))
        (zeile: zeile(m.start), art: 'host-vergleich', schluessel: einzeilig(quelltext.substring(m.start, m.end))),
    // Auch mit Typargumenten: `f<int>(host: h)`.
    for (final a in aufrufe(quelltext, RegExp(r'\.?\b\w+(?:<[\w\s,.?<>]*>)?\(')))
      if (!uriEnden.contains(a.ende) && hatArgument(a, 'host'))
        (zeile: a.zeile, art: 'host-argument', schluessel: a.text),
  ];
}

/// Der [_adressbau] aller Dateien in lib/moodle/ außer lib/moodle/instanzadresse.dart
/// (genau dieser relative Pfad), der einen Stelle, die Adressen übersetzt.
List<({String datei, int zeile, String art, String schluessel})> _adressbauInMoodle() => [
      for (final f in Directory('lib/moodle').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && f.path.replaceAll(r'\', '/') != 'lib/moodle/instanzadresse.dart')
          for (final t in _adressbau(f.readAsStringSync()))
            (
              datei: f.path.replaceAll(r'\', '/').substring('lib/moodle/'.length),
              zeile: t.zeile,
              art: t.art,
              schluessel: t.schluessel,
            ),
    ];

/// Erlaubter Adressbau: (Datei, Art, Schlüssel) -> wie oft er vorkommt und
/// warum. Die Anzahl fängt eine weitere Stelle mit demselben Text.
final Map<(String, String, String), ({int soll, String grund})> _adressbauAusnahmen = {
  ('anmeldeseite.dart', 'resolve', 'seite.resolve(href)'): (
    soll: 1,
    grund: 'SSO: Ziel eines Links der Anmeldeseite, nur zum Erkennen der Knöpfe, nie geöffnet (E41, #197)'
  ),
  ('anmeldeseite.dart', 'host-vergleich', 'ziel.host != seite.host'): (
    soll: 1,
    grund: 'SSO: ob die Anmeldeseite auf einen anderen Rechner umleitet, nur Einordnung (E41, #197)'
  ),
  ('anmeldeseite.dart', 'host-vergleich', 'ziel.host == seite.host'): (
    soll: 1,
    grund: 'SSO: ob ein Knopf auf den Rechner der Anmeldeseite zeigt; den Pfad unter dem Basispfad '
        'prüft _moodlePfad (#197)'
  ),
  ('browserliste.dart', 'host-vergleich', 'Uri.tryParse(adresse)?.host.toLowerCase() == instanz.host'): (
    soll: 1,
    grund: 'wählt nur den Meldungstext'
  ),
  ('elemente.dart', 'origin', 'instanz.wurzel.origin'): (
    soll: 1,
    grund: 'eine Quelle der CSP ist eine Herkunft, kein Pfad (E22, E40)'
  ),
  ('gesteuerter_browser.dart', 'replace-pfad', "instanz.replace(path: pfad, query: '')"): (
    soll: 1,
    grund: 'Cookie-Abfrage für den Pfad der Instanz; Moodle setzt das Sitzungscookie auf den Pfad der wwwroot (#197)'
  ),
  ('moodle_zugang.dart', 'replace-pfad', "b.wurzel.replace(path: '')"): (
    soll: 1,
    grund: 'SSO: absichtlich die Wurzel des Rechners (E41)'
  ),
  ('moodle_zugang.dart', 'resolve', 'r.adresse.resolve(ort)'): (soll: 1, grund: 'SSO, nur Einordnung (#197)'),
  ('moodle_zugang.dart', 'host-vergleich', "basis.host != '127.0.0.1'"): (
    soll: 2,
    grund: 'Rechner des Testzugangs'
  ),
  ('moodle_zugang.dart', 'host-vergleich', 'rechner.toLowerCase() == instanz.host'): (
    soll: 1,
    grund: 'wählt nur den Meldungstext'
  ),
  (
    'sicherung.dart',
    'uri-bau',
    'Uri(scheme: basis.scheme, host: basis.host, port: basis.hasPort ? basis.port : null, path: pfad)'
  ): (soll: 1, grund: 'Kennung der Instanz samt Basispfad, bindet den Vorgang an sie'),
  ('sso_anmeldung.dart', 'replace-pfad', 'basis.replace(path: anmeldeseite)'): (
    soll: 1,
    grund: 'SSO: die Anmeldeseite unter dem Basispfad der Instanz, die der Browser öffnet (#197)'
  ),
  ('sso_anmeldung.dart', 'host-vergleich', 'navigation.host.toLowerCase() != basis.host.toLowerCase()'): (
    soll: 1,
    grund: 'SSO: ob der Browser wieder auf der Instanz steht, Ende der Anmeldung; den Pfad unter dem '
        'Basispfad prüft ssoAbgeschlossen selbst (#197)'
  ),
  ('wiki.dart', 'resolve', "liste.adresse.resolve('view.php')"): (
    soll: 1,
    grund: 'nur Vergleich, nichts wird gesendet'
  ),
  ('wiki.dart', 'resolve', 'liste.adresse.resolveUri(href)'): (
    soll: 1,
    grund: 'nur Vergleich, nichts wird gesendet'
  ),
};

void main() {
  final wurzel = _i(_h);
  final schule = _i('$_h/schule');

  group('ausEingabe', () {
    test('Wurzel: leerer Basispfad, dieselbe Uri wie ohne Basispfad', () {
      for (final s in [_h, '$_h/', ' $_h ', '$_h:443', '$_h:443/', '$_h/?x=1#a', 'HTTPS://MOODLE.schule.example']) {
        final i = _i(s);
        expect(i, wurzel, reason: s);
        expect(i.basispfad, '', reason: s);
        expect(i.wurzel, Uri(scheme: 'https', host: 'moodle.schule.example'), reason: s);
        expect(i.wurzel.toString(), _h, reason: s);
      }
      expect(_i('$_h:8443').wurzel.toString(), '$_h:8443');
    });

    test('Basispfad, mit und ohne „/“ am Ende, mit und ohne :443 dieselbe Instanz', () {
      for (final s in ['$_h/schule', '$_h/schule/', '$_h:443/schule', '$_h:443/schule/', '$_h/schule?x=1#a']) {
        expect(_i(s), schule, reason: s);
        expect(_i(s).basispfad, '/schule', reason: s);
        expect(_i(s).anzeige, '$_h/schule', reason: s);
      }
      expect(_i('$_h/a/b.c/d_e~f-g').basispfad, '/a/b.c/d_e~f-g');
      expect(_i('$_h:8443/schule').wurzel.toString(), '$_h:8443/schule');
    });

    test('IPv6 und Punycode', () {
      final v6 = _i('https://[::1]:8443/schule');
      expect(v6.host, '::1');
      expect(v6.port, 8443);
      expect(v6.anzeige, 'https://[::1]:8443/schule');
      final idn = _i('https://xn--mdl-0na.schule.example/schule');
      expect(idn.host, 'xn--mdl-0na.schule.example');
      expect(idn.anzeige, 'https://xn--mdl-0na.schule.example/schule');
    });

    test('Testinstanz: http nur mit Erlaubnis', () {
      expect(Instanzadresse.ausEingabe('http://moodle.schule.example/schule'), isNull);
      expect(Instanzadresse.ausEingabe('http://127.0.0.1:8080/schule', http: true)?.basispfad, '/schule');
    });

    test('abgelehnt, nicht aufgelöst', () {
      final faelle = <String, String>{
        'ohne Schema': 'moodle.schule.example/schule',
        'anderes Schema': 'ftp://moodle.schule.example/schule',
        'ohne Rechner': 'https:///schule',
        'Benutzerkennung': 'https://lehrkraft@moodle.schule.example/schule',
        'Benutzerkennung mit Passwort': 'https://a:b@moodle.schule.example/',
        'leere Benutzerkennung': 'https://@moodle.schule.example/',
        'Rechner mit Punkt am Ende': 'https://moodle.schule.example./schule',
        'Rechner nicht in Punycode': 'https://mödl.schule.example/schule',
        'Punktsegment ..': '$_h/schule/../andere',
        'Punktsegment .': '$_h/schule/./',
        'Punktsegment am Ende': '$_h/schule/..',
        'Ordner mit Punkt vorn': '$_h/.hidden',
        'breite Punkte U+FF0E': '$_h/schule/．．/andere',
        'kodierter Punkt': '$_h/schule/%2E%2E/andere',
        'doppelt kodierter Punkt': '$_h/schule/%252e%252e/andere',
        'kodierter Buchstabe': '$_h/sch%75le',
        'kodierter Schrägstrich': '$_h/sch%2Fule',
        'kodierter Schrägstrich am Ende': '$_h/schule%2F',
        'kodierter Backslash': '$_h/sch%5Cule',
        'Backslash': r'https://moodle.schule.example/sch\ule',
        '//': '$_h/a//b',
        '// am Ende': '$_h/schule//',
        'Leerzeichen': '$_h/sch ule',
        'Tab': '$_h/sch\tule',
        'Zeilenumbruch': '$_h/schule\n/x',
        'Umlaut': '$_h/schüle',
      };
      faelle.forEach((name, s) => expect(Instanzadresse.ausEingabe(s), isNull, reason: name));
    });

    // Wie bei relativImInhalt: Uri.parse nimmt den Port an, der Zugriff wirft.
    for (final (name, pfad) in [('Wurzel', ''), ('/schule', '/schule')]) {
      test('$name: Port über dem int-Bereich wird abgelehnt, nichts bricht ab', () {
        final s = '$_h:99999999999999999999$pfad';
        expect(() => Instanzadresse.ausEingabe(s), returnsNormally);
        expect(Instanzadresse.ausEingabe(s), isNull);
      });
    }

    test('der Wert aus M.cfg nach denselben Regeln', () {
      String? cfg(String wert) => wwwrootIn('<script>M.cfg = {"wwwroot":"$wert","sesskey":"x"};</script>');
      expect(Instanzadresse.ausEingabe(cfg(r'https:\/\/moodle.schule.example\/schule')!), schule);
      for (final w in [
        r'https:\/\/moodle.schule.example\/schule\/..\/andere',
        r'https:\/\/moodle.schule.example\/schule\/.',
        r'https:\/\/moodle.schule.example\/%2e%2e',
        r'https:\/\/a@moodle.schule.example\/schule',
        r'https:\/\/@moodle.schule.example\/schule',
      ]) {
        expect(Instanzadresse.ausEingabe(cfg(w)!), isNull, reason: w);
      }
    });
  });

  group('inputProblem', () {
    test('a valid address has no problem', () {
      expect(Instanzadresse.inputProblem(_h), isNull);
      expect(Instanzadresse.inputProblem(' $_h/schule/ '), isNull);
    });

    test('an empty field asks for the address with an example', () {
      for (final eingabe in ['', '   ']) {
        expect(
          Instanzadresse.inputProblem(eingabe),
          'Bitte die Moodle-Adresse eintragen, wie sie im Browser steht, zum Beispiel https://moodle.schule.example.',
        );
      }
    });

    test('without https it says the address must begin with https', () {
      for (final eingabe in ['moodle.schule.example', 'http://moodle.schule.example']) {
        expect(Instanzadresse.inputProblem(eingabe), 'Die Moodle-Adresse muss mit https:// beginnen.');
      }
    });

    test('with https but not an instance address it says the address is invalid', () {
      expect(Instanzadresse.inputProblem('https://e.mustermann@moodle.schule.example'),
          startsWith('Die Moodle-Adresse ist ungültig.'));
    });
  });

  group('relativ', () {
    test('eigene Adressen werden Moodle-Pfade, Pfad und Query roh', () {
      final faelle = <(Instanzadresse, String), String>{
        (schule, '$_h/schule/login/index.php?testsession=3'): '/login/index.php?testsession=3',
        (schule, '$_h/schule'): '/',
        (schule, '$_h/schule/'): '/',
        (schule, '$_h/schule/x#anker'): '/x',
        (schule, 'https://MOODLE.schule.example:443/schule/my/'): '/my/',
        (schule, '$_h:443/schule/my/'): '/my/',
        (wurzel, '$_h/mod/page/view.php?id=5'): '/mod/page/view.php?id=5',
        (wurzel, '$_h:443/mod/page/view.php?id=5'): '/mod/page/view.php?id=5',
        (wurzel, _h): '/',
        (wurzel, '$_h/'): '/',
        (schule, '$_h/schule/datei%41%7E.pdf'): '/datei%41%7E.pdf',
        (schule, '$_h/schule/x?weiter=%2Fmy%2F&n=%41%25'): '/x?weiter=%2Fmy%2F&n=%41%25',
        (schule, '$_h/schule/x?f[]=1&f[]=2'): '/x?f[]=1&f[]=2',
      };
      faelle.forEach((f, soll) => expect(f.$1.relativ(f.$2), soll, reason: f.$2));
    });

    test('Query und Fragment mit ../ sind zulässig: der Pfad entscheidet', () {
      expect(schule.relativ('$_h/schule/x?a=../../admin/&b=..%2F#../c'), '/x?a=../../admin/&b=..%2F');
      expect(wurzel.relativ('$_h/x?return=/../admin'), '/x?return=/../admin');
      expect(schule.relativ('$_h/schule2/x?a=/schule/'), isNull);
    });

    test('Wurzel wie bisher: gleiche Herkunft, jeder normale Pfad', () {
      for (final p in ['/login/index.php', '/course/view.php?id=12', '/schule/x', '/schule2/x', '/admin/']) {
        expect(wurzel.relativ('$_h$p'), p, reason: p);
      }
    });

    test('/schule ist nicht /schule2: Pfade neben dem Basispfad sind fremd', () {
      for (final s in [
        '$_h/schule2/login/index.php',
        '$_h/schule2',
        '$_h/schulen',
        '$_h/Schule/login/index.php',
        '$_h/sch%75le/login/index.php',
        '$_h/login/index.php',
        '$_h/',
        _h,
      ]) {
        expect(schule.relativ(s), isNull, reason: s);
      }
      expect(_i('$_h/schule2').relativ('$_h/schule/login/index.php'), isNull);
    });

    test('kodiert und mehrfach kodiert: /, \\, ., .. und // abgelehnt', () {
      // Jeder Fall unter /schule und an der Wurzel.
      const pfade = [
        '/../admin/index.php',
        '/./login/index.php',
        '/%2e/login/index.php',
        '/%2E%2E/admin/index.php',
        '/%2e%2e/schule2/',
        '/%252e%252e/admin/index.php',
        '/%252E%252e/admin/index.php',
        '/%25252e%25252e/admin/',
        '/%252e/login/index.php',
        '/x%2Fy',
        '/x%2fy',
        '/x%252Fy',
        '/x%25252F%25252e%25252e',
        r'/x\y',
        '/x%5Cy',
        '/x%5cy',
        '/x%255Cy',
        '/x%255cy',
        '//login/index.php',
        '/a//b',
        '/a/%2F..%2Fb',
        '/%25252525252e',
        '/x%zz',
        '/..;/admin/index.php',
        '/x/..;/..;/admin/',
        '/%2e%2e%3b/admin/index.php',
        '/%2E%2e%3B/admin/index.php',
        '/.%2e;/admin/index.php',
        '/%252e%252e%253b/admin/index.php',
        '/.;/login/index.php',
      ];
      for (final p in pfade) {
        expect(schule.relativ('$_h/schule$p'), isNull, reason: '/schule$p');
        expect(wurzel.relativ('$_h$p'), isNull, reason: p);
      }
      expect(schule.relativ('$_h/schule%2Flogin/index.php'), isNull);
      expect(schule.relativ('$_h/schule%252Flogin/index.php'), isNull);
    });

    test('Tab, Zeilenumbruch, Leerzeichen und Nicht-ASCII: fremd', () {
      for (final p in [
        '/lo\tgin/index.php',
        '/login/\nindex.php',
        '/login/index.php?x=\t1',
        '/x#a\nb',
        '/a b',
        '/．．/admin/',
        '/x/．．',
        '/dateiä.pdf',
      ]) {
        expect(schule.relativ('$_h/schule$p'), isNull, reason: p);
        expect(wurzel.relativ('$_h$p'), isNull, reason: p);
      }
      // Kodiert sind breite Punkte und Umlaute gewöhnliche Zeichen eines Namens.
      expect(wurzel.relativ('$_h/%EF%BC%8E%EF%BC%8E/x'), '/%EF%BC%8E%EF%BC%8E/x');
      expect(wurzel.relativ('$_h/datei%C3%A4.pdf'), '/datei%C3%A4.pdf');
    });

    test('Benutzerkennung, anderer Rechner, Port oder Schema: fremd', () {
      final faelle = <String, String>{
        'Benutzerkennung': 'https://lehrkraft@moodle.schule.example/schule/login/index.php',
        'Benutzerkennung mit Passwort': 'https://a:b@moodle.schule.example/schule/',
        'leere Benutzerkennung': 'https://@moodle.schule.example/schule/login/index.php',
        'anderer Rechner': 'https://fremd.example/schule/login/index.php',
        'Rechner mit Punkt am Ende': 'https://moodle.schule.example./schule/login/index.php',
        'Rechner mit breitem Punkt': 'https://moodle．schule.example/schule/login/index.php',
        'anderer Port': '$_h:8443/schule/login/index.php',
        'anderes Schema': 'http://moodle.schule.example/schule/login/index.php',
        'ohne Schema': '//moodle.schule.example/schule/login/index.php',
        'nur Pfad': '/schule/login/index.php',
      };
      faelle.forEach((name, s) {
        expect(schule.relativ(s), isNull, reason: name);
        expect(wurzel.relativ(s.replaceFirst('/schule/', '/')), isNull, reason: 'Wurzel: $name');
      });
      expect(_i('$_h:8443').relativ('$_h/login/index.php'), isNull);
    });

    test('IPv6 und Punycode', () {
      final v6 = _i('https://[::1]:8443/schule');
      expect(v6.relativ('https://[::1]:8443/schule/my/'), '/my/');
      expect(v6.relativ('https://[::2]:8443/schule/my/'), isNull);
      expect(v6.relativ('https://[::1]/schule/my/'), isNull);
      final idn = _i('https://xn--mdl-0na.schule.example');
      expect(idn.relativ('https://XN--MDL-0NA.schule.example/my/'), '/my/');
      expect(idn.relativ('https://mödl.schule.example/my/'), isNull);
    });
  });

  group('relativImInhalt', () {
    test('Links in Inhalten: nur gleiches Schema und gleicher Port', () {
      final eigen = <String, String>{
        '$_h/schule/mod/page/view.php?id=5': '/mod/page/view.php?id=5',
        '//moodle.schule.example/schule/mod/page/view.php?id=5': '/mod/page/view.php?id=5',
        '/schule/mod/page/view.php?id=5': '/mod/page/view.php?id=5',
        '/schule/datei%41.pdf': '/datei%41.pdf',
      };
      eigen.forEach((s, soll) => expect(schule.relativImInhalt(s), soll, reason: s));
      for (final s in [
        'http://moodle.schule.example/schule/mod/page/view.php?id=5',
        '$_h:8443/schule/mod/page/view.php?id=5',
        '//@moodle.schule.example/schule/mod/page/view.php?id=5',
        '/mod/page/view.php?id=5',
        '/schule2/mod/page/view.php?id=5',
        'view.php?id=5',
        '//moodle.schule.example/schule/%252e%252e/admin/',
        '/schule/%2e%2e/admin/',
        r'/schule/..\admin/',
        '/schule/\tmod/page/view.php',
      ]) {
        expect(schule.relativImInhalt(s), isNull, reason: s);
      }
    });

    test('IPv6: ab der Wurzel mit Herkunft samt Port', () {
      expect(_i('https://[::1]:8443/schule').relativImInhalt('/schule/my/'), '/my/');
    });

    // Uri.parse nimmt den Port an; erst der Zugriff auf ihn wirft.
    for (final (name, i) in [('Wurzel', wurzel), ('/schule', schule)]) {
      test('$name: Port über dem int-Bereich ist fremd, nichts bricht ab', () {
        final s = '$_h:99999999999999999999${i.basispfad}/mod/page/view.php?id=5';
        expect(() => i.relativImInhalt(s), returnsNormally);
        expect(i.relativImInhalt(s), isNull);
      });
    }
  });

  group('absolut und relativ sind invers', () {
    const pfade = [
      '/',
      '/login/index.php',
      '/my/',
      '/course/view.php?id=12',
      '/mod/page/view.php?id=5&forceview=1',
      '/pluginfile.php/5/mod_page/content/1/a%20b.pdf',
      '/pluginfile.php/5/mod_page/content/1/100%25.pdf',
      '/datei%41%7E%7e.pdf',
      '/x?weiter=%2Fmy%2F',
      '/x?n=%41%7E&p=100%25&q=a%2Bb%3D%26',
      '/x?a=../b',
      '/x?',
    ];

    for (final (name, i) in [('Wurzel', wurzel), ('/schule', schule), ('IPv6', _i('https://[::1]:8443/schule'))]) {
      test('$name: relativ(absolut(p)) == p', () {
        for (final p in pfade) {
          expect(i.relativ(i.absolut(p)), p, reason: p);
        }
      });

      test('$name: absolut(relativ(u)) == u', () {
        for (final p in pfade) {
          final u = '${i.anzeige}$p';
          expect(i.absolut(i.relativ(u)!), u, reason: u);
        }
      });
    }

    test('absolut setzt den Basispfad davor und ändert sonst nichts', () {
      expect(schule.absolut('/login/index.php'), '$_h/schule/login/index.php');
      expect(schule.absolut('course/view.php'), '$_h/schule/course/view.php');
      expect(schule.absolut('/x%41?y=%7E'), '$_h/schule/x%41?y=%7E');
      expect(wurzel.absolut('/login/index.php'), '$_h/login/index.php');
    });

    test('eine ganze Adresse bleibt; die Prüfung vor dem Senden entscheidet', () {
      expect(schule.absolut('https://fremd.example/x'), 'https://fremd.example/x');
      expect(schule.relativ(schule.absolut('https://fremd.example/x')), isNull);
      expect(schule.relativ(schule.absolut('//fremd.example/x')), isNull);
      expect(schule.relativ(schule.absolut('/../schule2/login/index.php')), isNull);
    });

    test('ein Moodle-Pfad mit „..“ kommt durch absolut, relativ lehnt ihn ab', () {
      for (final i in [wurzel, schule]) {
        for (final p in ['/../admin', 'x/../../admin', '/x/../../admin/index.php', '/..;/admin']) {
          final a = i.absolut(p);
          expect(a, contains('..'), reason: 'absolut normalisiert nicht: $p');
          expect(i.relativ(a), isNull, reason: '${i.anzeige} $p');
        }
      }
    });
  });

  group('ausAnmeldung: Moodles feste Anmeldeadressen am Ende abschneiden', () {
    Instanzadresse? a(String s) => Instanzadresse.ausAnmeldung(s);

    test('/login/index.php und /login, mit und ohne Basispfad, mit „/“ am Ende', () {
      final faelle = <String, Instanzadresse>{
        '$_h/login/index.php': wurzel,
        '$_h/login/index.php/': wurzel,
        '$_h/login': wurzel,
        '$_h/login/': wurzel,
        '$_h/login?x=1#a': wurzel,
        '$_h/schule/login/index.php': schule,
        '$_h/schule/login': schule,
        '$_h/schule/login/': schule,
        '$_h/schule/login/index.php?x=1': schule,
        '$_h/a/b/login': _i('$_h/a/b'),
      };
      faelle.forEach((s, erwartet) => expect(a(s), erwartet, reason: s));
    });

    test('nur einmal: eine bereinigte Adresse wird nicht noch einmal gekürzt', () {
      expect(a('$_h/login/login')?.basispfad, '/login');
      expect(a('$_h/schule/login/login')?.basispfad, '/schule/login');
      expect(a('$_h/login/index.php/login')?.basispfad, '/login/index.php');
      // Die Bereinigung ist keine Schleife: das Ergebnis bleibt, wie es ist.
      final einmal = a('$_h/schule/login/index.php')!;
      expect(a(einmal.anzeige), einmal);
    });

    test('nur am Ende, nur als ganzes Segment', () {
      expect(a('$_h/login/schule')?.basispfad, '/login/schule');
      expect(a('$_h/schule/login/kurs')?.basispfad, '/schule/login/kurs');
      expect(a('$_h/schule/mylogin')?.basispfad, '/schule/mylogin');
      expect(a('$_h/schule/login2')?.basispfad, '/schule/login2');
      expect(a('$_h/schule/login/index.php5')?.basispfad, '/schule/login/index.php5');
      expect(a('$_h/schule/my')?.basispfad, '/schule/my');
    });

    test('alles andere gilt unverändert als Basispfad, die übrige Prüfung bleibt', () {
      expect(a('$_h/schule'), schule);
      expect(a(_h), wurzel);
      for (final s in [
        'http://moodle.schule.example/schule/login',
        'https://e.mustermann@moodle.schule.example/login',
        '$_h/schule/../login',
        '$_h/schule/%2e%2e/login',
        '$_h//login',
        'moodle.schule.example/login',
      ]) {
        expect(a(s), isNull, reason: s);
      }
      expect(Instanzadresse.ausAnmeldung('http://127.0.0.1:8080/schule/login', http: true)?.anzeige,
          'http://127.0.0.1:8080/schule');
    });

    test('ausEingabe bleibt, wie sie ist: Der Wert aus Moodle und eine gespeicherte Adresse werden nie gekürzt', () {
      expect(_i('$_h/schule/login').basispfad, '/schule/login');
    });
  });

  test('kandidaten: die Eingabe, dann jeder Ordner darüber bis zur Wurzel', () {
    expect(_i('$_h/schule/login/index.php').kandidaten().map((k) => k.basispfad).toList(),
        ['/schule/login/index.php', '/schule/login', '/schule', '']);
    expect(wurzel.kandidaten().map((k) => k.basispfad).toList(), ['']);
  });

  test('umfasst: gleiche Herkunft und Pfad am oder unter dem Basispfad', () {
    expect(schule.umfasst(_i('$_h/schule')), isTrue);
    expect(schule.umfasst(_i('$_h/schule/login')), isTrue);
    expect(schule.umfasst(_i('$_h/schule2')), isFalse);
    expect(schule.umfasst(wurzel), isFalse);
    expect(schule.umfasst(_i('$_h:8443/schule')), isFalse);
    expect(schule.umfasst(_i('https://fremd.example/schule')), isFalse);
    expect(wurzel.umfasst(schule), isTrue);
    expect(_i('$_h/schule2').umfasst(schule), isFalse);
  });

  group('wwwrootIn', () {
    const echt = r'<script>M.cfg = {"wwwroot":"https:\/\/moodle.schule.example\/schule","sesskey":"x",'
        r'"themerev":"1","js":{"a":"}"}};</script>';
    String block(String inhalt) => '<script>M.cfg = {$inhalt};</script>';

    test('liest M.cfg, wie Moodle es schreibt, mit maskierten Schrägstrichen', () {
      expect(wwwrootIn('<html><head>$echt</head><body><p>Anmelden</p></body></html>'), '$_h/schule');
      expect(wwwrootIn('<SCRIPT type="text/javascript">\n//<![CDATA[\nM.cfg = {"wwwroot":"https:\\/\\/x.example"};\n//]]>\n</SCRIPT>'),
          'https://x.example');
    });

    test('gefälschtes früheres oder späteres Vorkommen in einem Skript: mehrdeutig, null', () {
      const falschCfg = r'<script>M.cfg = {"wwwroot":"https:\/\/moodle.schule.example"};</script>';
      const falschWert = r'<script>var x = {"wwwroot":"https:\/\/moodle.schule.example"};</script>';
      for (final html in [
        '$falschCfg$echt',
        '$echt$falschCfg',
        '$falschWert$echt',
        '$echt$falschWert',
        // Die Angabe außerhalb des Blocks, aber in einem Skript.
        r'<script>var a = {"wwwroot":"https:\/\/moodle.schule.example\/schule"}; M.cfg = {"sesskey":"x"};</script>',
      ]) {
        expect(wwwrootIn(html), isNull, reason: html);
      }
    });

    test('doppelte Schlüssel im Block, auch erst nach Dekodierung: null', () {
      for (final inhalt in [
        r'"wwwroot":"https:\/\/moodle.schule.example\/schule","wwwroot":"https:\/\/moodle.schule.example"',
        r'"wwwroot":"https:\/\/moodle.schule.example\/schule","\u0077wwroot":"https:\/\/moodle.schule.example"',
        r'"\u0077wwroot":"https:\/\/moodle.schule.example","wwwroot":"https:\/\/moodle.schule.example\/schule"',
        r'"wwwroot":"https:\/\/moodle.schule.example\/schule","sesskey":"a","sesskey":"b"',
        r'"wwwroot":"https:\/\/moodle.schule.example\/schule","s\u0065sskey":"a","sesskey":"b"',
        r'"wwwroot":"https:\/\/moodle.schule.example\/schule","js":{"a":1,"a":2}',
        r'"wwwroot":"https:\/\/moodle.schule.example\/schule","l":[{"a":1,"\u0061":2}]',
      ]) {
        expect(wwwrootIn(block(inhalt)), isNull, reason: inhalt);
      }
      // Gleiche Schlüssel in verschiedenen Objekten sind keine Doppelung.
      expect(wwwrootIn(block(r'"wwwroot":"https:\/\/x.example","js":{"sesskey":1},"l":[{"a":1},{"a":2}],"sesskey":"y"')),
          'https://x.example');
    });

    test('ein maskierter Schlüssel „wwwroot“ gilt nie, auch allein nicht', () {
      expect(wwwrootIn(block(r'"\u0077wwroot":"https:\/\/x.example"')), isNull);
      expect(wwwrootIn(block(r'"ww\u0077root":"https:\/\/x.example","sesskey":"x"')), isNull);
      // Unmaskiert gilt derselbe Block.
      expect(wwwrootIn(block(r'"wwwroot":"https:\/\/x.example","sesskey":"x"')), 'https://x.example');
    });

    test('nur in Skripten: Text der Seite außerhalb davon ist kein Treffer', () {
      const textCfg = r'<p>M.cfg = {"wwwroot":"https:\/\/moodle.schule.example"};</p>';
      const textWert = r'<p>{"wwwroot":"https:\/\/moodle.schule.example"}</p>';
      for (final html in ['$textCfg$echt', '$echt$textCfg', '$textWert$echt', '$echt$textWert']) {
        expect(wwwrootIn(html), '$_h/schule', reason: html);
      }
      expect(wwwrootIn(textCfg), isNull);
      expect(wwwrootIn('<p>$textCfg</p><script>var a = 1;</script>'), isNull);
    });

    // Die Erkennung ist kein HTML- oder JS-Leser. Jedes weitere Vorkommen
    // neben dem echten Block macht die Seite mehrdeutig: null.
    test('Grenzen der Mustererkennung: weiteres Vorkommen neben dem echten Block, null', () {
      const fremd = r'{"wwwroot":"https:\/\/moodle.schule.example"}';
      final faelle = <String, String>{
        'M.cfg in einem JS-Kommentar //': '<script>// M.cfg = $fremd;\nvar a = 1;</script>$echt',
        'M.cfg in einem JS-Kommentar /* */': '$echt<script>/* M.cfg = $fremd; */</script>',
        '"wwwroot" nur in einer JS-Zeichenkette': "<script>var s = '$fremd';</script>$echt",
        '<script> in einem HTML-Kommentar': '<!-- <script>M.cfg = $fremd;</script> -->$echt',
        '<script> und M.cfg in einer textarea': '$echt<textarea><script>M.cfg = $fremd;</script></textarea>',
        // Wie im Browser endet das Skript am ersten „</script>“, auch mitten in
        // einer Zeichenkette; der echte Block dahinter ist kein Skript mehr.
        '"</script>" in einer JS-Zeichenkette':
            r'<script>var s = "</script>"; M.cfg = {"wwwroot":"https:\/\/moodle.schule.example\/schule"};</script>',
      };
      faelle.forEach((name, html) => expect(wwwrootIn(html), isNull, reason: name));
    });

    test('„>“ in einem Attributwert des Skript-Tags: der Rest des Tags gilt als Inhalt', () {
      // Das Muster endet am ersten „>“. Der Rest des Attributs steht dann vor
      // dem Block im Inhalt und stört nicht; deterministisch, kein Absturz.
      const html = r'<script data-x="a>b">M.cfg = {"wwwroot":"https:\/\/moodle.schule.example\/schule"};</script>';
      expect(wwwrootIn(html), '$_h/schule');
      // Steht im Rest ein weiteres Vorkommen, ist die Seite mehrdeutig.
      expect(wwwrootIn(r"""<script data-x='>"wwwroot":1'>M.cfg = {"wwwroot":"https:\/\/x.example"};</script>"""),
          isNull);
    });

    test('tiefe Verschachtelung im Block: kein Absturz, deterministisch', () {
      for (final tiefe in [200, 2000]) {
        final html = '<script>M.cfg = {"wwwroot":"https://x.example","n":'
            '${'{"a":[' * tiefe}1${']}' * tiefe}};</script>';
        final eins = wwwrootIn(html);
        expect(eins, 'https://x.example', reason: '$tiefe');
        expect(wwwrootIn(html), eins, reason: '$tiefe');
        // Mit einer Doppelung ganz innen: null.
        final doppelt = html.replaceFirst('1]}', '1,{"b":1,"b":2}]}');
        expect(wwwrootIn(doppelt), isNull, reason: '$tiefe');
      }
    });

    test('fehlendes oder kaputtes M.cfg: null', () {
      expect(wwwrootIn('<html><form><input name="logintoken"></form></html>'), isNull);
      expect(wwwrootIn(r'<script>M.cfg = {"wwwroot":"\u12"};</script>'), isNull);
      expect(wwwrootIn('<script>M.cfg = {"wwwroot":""};</script>'), isNull);
      expect(wwwrootIn('<script>M.cfg = {"wwwroot":42};</script>'), isNull);
      expect(wwwrootIn('<script>M.cfg = {"wwwroot":"https://x"'), isNull);
      // Der Block endet mit dem Skript, nicht dahinter.
      expect(wwwrootIn('<script>M.cfg = {"wwwroot":"https://x"</script><script>}</script>'), isNull);
    });
  });

  group('Aufrufer in lib/', () {
    test('die Suche erkennt geparsten Text', () {
      const beispiel = 'a.relativ(Uri.parse(x).toString()); b.relativ(antwort.headers[ort]!); '
          'c.relativImInhalt(u.resolve(h).toString()); d.relativ(Uri(path: p).toString());';
      final args = _argumente(beispiel);
      expect(args, hasLength(4));
      expect(args.where(_geparst.hasMatch), hasLength(3));
    });

    test('keiner reicht geparsten Text an relativ oder relativImInhalt', () {
      final befunde = <String>[];
      for (final datei in Directory('lib').listSync(recursive: true).whereType<File>()) {
        if (!datei.path.endsWith('.dart')) continue;
        for (final arg in _argumente(datei.readAsStringSync())) {
          if (_geparst.hasMatch(arg)) befunde.add('${datei.path}: $arg');
        }
      }
      expect(befunde, isEmpty);
    });

    test('die Suche nach Antwortadressen trifft Code und übergeht Kommentare', () {
      const beispiel = r'''
final a = r.adresse.resolve(x);
final b = liste.adresse.resolveUri(href);
final c = r.adresse.path;
final d = Uri.parse(s.adresse).resolve(x);
final e = seite.resolve(a);
final f = r.adresse
    .resolve(x);
// r.adresse.resolve(x)
/// r.adresse.path
/* r.adresse.resolve(x)
   /* geschachtelt */ r.adresse.path */
final g = 'https://x'; final h = r.adresse.path;
final i = '${m['//']}'; final j = r.adresse.path;
final k = datei.resolveSymbolicLinks();
final l = r.adresse.pathSegments;
final m2 = basis.resolve('/x'); // seite.resolve(a)
''';
      // Das alte Muster übergeht r.adresse.pathSegments (Zeile 15).
      expect(_antwortadressen(beispiel).map((t) => t.nr), [1, 2, 3, 4, 5, 6, 12, 13]);
      // Mit Argument trifft die Suche auch r.adresse.pathSegments (Zeile 15).
      expect(
        _antwortadressen(beispiel, muster: _antwortadresseMitArgument).map((t) => t.nr),
        [1, 2, 3, 4, 5, 6, 12, 13, 15],
      );
    });

    test('die Suche übergeht den Text von Zeichenketten, nicht aber den Code darin', () {
      const beispiel = r"""
final a = 'r.adresse.path';
final b = "seite.resolve(x)";
final c = r'r.adresse.resolve(x) \'; final d = r.adresse.path;
final e = 'it\'s r.adresse.path';
final f = '''
r.adresse.resolve(x)
''';
final g = r'''
r.adresse.path ${r.adresse.path}
''';
final h = 'Ziel: ${r.adresse.path}';
final i = '''
${r.adresse
    .resolve(x)}
''';
final j = '$r.adresse.path';
""";
      expect(_antwortadressen(beispiel).map((t) => t.nr), [3, 11, 13]);
    });

    test('die Suche übergeht mehrzeilige Zeichenketten mit doppelten Anführungszeichen', () {
      const beispiel = r'''
final a = """
r.adresse.path
""";
final b = r"""
seite.resolve(x)""";
final c = r.adresse.path;
''';
      expect(_antwortadressen(beispiel).map((t) => t.nr), [6]);
    });

    test('keine Formularziele aus der Adresse einer Antwort', () {
      expect(_ausnahmen.length, lessThanOrEqualTo(6));
      final befunde = <String>[];
      final genutzt = List.filled(_ausnahmen.length, 0);
      for (final name in _formulardateien) {
        for (final t in _antwortadressen(File('lib/moodle/$name').readAsStringSync())) {
          final i = _ausnahmen.indexWhere((a) => a.datei == name && t.zeile.contains(a.ausschnitt));
          if (i < 0) {
            befunde.add('$name:${t.nr}: ${t.zeile}');
          } else {
            genutzt[i]++;
          }
        }
      }
      expect(befunde, isEmpty, reason: 'Ziele über aktionsPfad bilden (E40)');
      for (final (i, a) in _ausnahmen.indexed) {
        expect(genutzt[i], 1, reason: 'Ausnahme ${a.datei}: ${a.ausschnitt} (${a.grund})');
      }
    });

    test('nirgends in lib/ die Adresse einer Antwort statt ihres Moodle-Pfads', () {
      expect(_ausnahmenLib.length, lessThanOrEqualTo(10));
      final befunde = <String>[];
      final genutzt = List.filled(_ausnahmenLib.length, 0);
      for (final datei in Directory('lib').listSync(recursive: true).whereType<File>()) {
        if (!datei.path.endsWith('.dart')) continue;
        final name = datei.path.replaceAll(r'\', '/');
        for (final t in _antwortadressen(datei.readAsStringSync(), muster: _antwortadresseMitArgument)) {
          final i = _ausnahmenLib.indexWhere((a) => a.datei == name && t.zeile.contains(a.ausschnitt));
          if (i < 0) {
            befunde.add('$name:${t.nr}: ${t.zeile}');
          } else {
            genutzt[i]++;
          }
        }
      }
      expect(befunde, isEmpty, reason: 'den Moodle-Pfad der Antwort nehmen, nicht ihre Adresse (E40)');
      for (final (i, a) in _ausnahmenLib.indexed) {
        expect(genutzt[i], 1, reason: 'Ausnahme ${a.datei}: ${a.ausschnitt} (${a.grund})');
      }
    });

    test(
        'die Suche nach Adressbau trifft die erfassten Formen und übergeht Kommentare, Zeichenketten '
        'und innere Aufrufe', () {
      for (final (beispiel, treffer) in [
        ('ziel.host != seite.host', [('host-vergleich', 'ziel.host != seite.host')]),
        (
          'Uri.tryParse(adresse)?.host.toLowerCase() == instanz.host',
          [('host-vergleich', 'Uri.tryParse(adresse)?.host.toLowerCase() == instanz.host')]
        ),
        ("basis.host != '127.0.0.1'", [('host-vergleich', "basis.host != '127.0.0.1'")]),
        (
          'navigation.host.toLowerCase() != basis.host.toLowerCase()',
          [('host-vergleich', 'navigation.host.toLowerCase() != basis.host.toLowerCase()')]
        ),
        (
          'feldAuswerten(f.feld, f.html, host: basis.host)',
          [('host-argument', 'feldAuswerten(f.feld, f.html, host: basis.host)')]
        ),
        (
          'Uri(scheme: s, host: h.host, port: h.hasPort ? h.port : null, path: p)',
          [('uri-bau', 'Uri(scheme: s, host: h.host, port: h.hasPort ? h.port : null, path: p)')]
        ),
        ("Uri.https('moodle.example', '/x')", [('uri-bau', "Uri.https('moodle.example', '/x')")]),
        ("core.Uri.https('moodle.example', '/x')", [('uri-bau', "core.Uri.https('moodle.example', '/x')")]),
        ('f(/* Grund */ host: h)', [('host-argument', 'f(/* Grund */ host: h)')]),
        ('a.replace(/* Grund */ path: p)', [('replace-pfad', 'a.replace(/* Grund */ path: p)')]),
        ('f<int>(host: h)', [('host-argument', 'f<int>(host: h)')]),
        ('f(x ? host : y)', <(String, String)>[]),
        ("a.replace(pathSegments: ['x'])", [('replace-pfad', "a.replace(pathSegments: ['x'])")]),
        (r"'${x.replace(path: '/a')}'", [('replace-pfad', "x.replace(path: '/a')")]),
        ('a.resolveUri(b)', [('resolve', 'a.resolveUri(b)')]),
        ('a\n    .resolve(\n  x,\n)', [('resolve', 'a .resolve( x, )')]),
        ('a.wurzel.origin', [('origin', 'a.wurzel.origin')]),
        ('a.replace(query: f(path: x))', <(String, String)>[]),
        ('// a.resolve(b)', <(String, String)>[]),
        ('/* a.resolve(b)\n   a.host == b */', <(String, String)>[]),
        ("'text .resolve( text'", <(String, String)>[]),
        // Grenzen der Suche, siehe _adressbau.
        ('a.resolve (b)', <(String, String)>[]),
        ('final f = a.resolve;', <(String, String)>[]),
        ('final h = u.host; final g = h == x;', <(String, String)>[]),
        ('h.endsWith(u.host)', <(String, String)>[]),
        (r"'$h$pfad'", <(String, String)>[]),
        (r"Uri.parse('$h/x')", <(String, String)>[]),
      ]) {
        expect([for (final t in _adressbau(beispiel)) (t.art, t.schluessel)], treffer, reason: beispiel);
      }
    });

    test('jeder Adressbau der erfassten Formen in lib/moodle/ steht mit Grund in der Liste', () {
      final befunde = [
        for (final t in _adressbauInMoodle())
          if (!_adressbauAusnahmen.containsKey((t.datei, t.art, t.schluessel)))
            '${t.datei}:${t.zeile}: ${t.art}: ${t.schluessel}',
      ];
      expect(befunde, isEmpty, reason: 'Adressen baut und beurteilt nur Instanzadresse (E40)');
      expect(
        [
          for (final MapEntry(key: k, value: a) in _adressbauAusnahmen.entries)
            if (a.grund.trim().isEmpty) '${k.$1}: ${k.$3}',
        ],
        isEmpty,
        reason: 'jede Ausnahme nennt ihren Grund',
      );
    });

    test('jede Ausnahme des Adressbaus kommt genau so oft vor wie angegeben', () {
      final anzahl = <(String, String, String), int>{};
      for (final t in _adressbauInMoodle()) {
        anzahl.update((t.datei, t.art, t.schluessel), (n) => n + 1, ifAbsent: () => 1);
      }
      expect(
          {
            for (final MapEntry(key: k, value: a) in _adressbauAusnahmen.entries)
              if ((anzahl[k] ?? 0) != a.soll) '${k.$1}: ${k.$3} (${a.grund})': '${anzahl[k] ?? 0} statt ${a.soll}',
          },
          isEmpty);
    });
  });
}
