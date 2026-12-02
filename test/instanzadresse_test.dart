// Die wwwroot einer Instanz und die Grenze zwischen Moodle-Pfaden und Adressen
// (E40, lib/moodle/instanzadresse.dart). Jede eingehende Adresse, die nicht zu
// dieser Instanz gehört, ist fremd: andere Herkunft, ein Pfad neben dem
// Basispfad oder ein Pfad, den ein Server anders lesen könnte als die App.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/instanzadresse.dart';

Instanzadresse _i(String s) => Instanzadresse.ausEingabe(s)!;

const _h = 'https://moodle.schule.example';

void main() {
  final wurzel = _i(_h);
  final schule = _i('$_h/schule');

  group('ausEingabe', () {
    test('Wurzel: leerer Basispfad, dieselbe Uri wie ohne Basispfad', () {
      for (final s in [_h, '$_h/', ' $_h ', '$_h:443', '$_h/?x=1#a', 'HTTPS://MOODLE.schule.example']) {
        final i = _i(s);
        expect(i.basispfad, '', reason: s);
        expect(i.wurzel, Uri(scheme: 'https', host: 'moodle.schule.example'), reason: s);
        expect(i.wurzel.toString(), _h, reason: s);
      }
      expect(_i('$_h:8443').wurzel.toString(), '$_h:8443');
    });

    test('Basispfad, mit und ohne „/“ am Ende dieselbe Instanz', () {
      for (final s in ['$_h/schule', '$_h/schule/', '$_h:443/schule', '$_h/schule?x=1#a']) {
        expect(_i(s), schule, reason: s);
        expect(_i(s).basispfad, '/schule', reason: s);
      }
      expect(_i('$_h/a/b.c/d_e~f-g').basispfad, '/a/b.c/d_e~f-g');
      expect(_i('$_h:8443/schule').wurzel.toString(), '$_h:8443/schule');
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
        'Punktsegment ..': '$_h/schule/../andere',
        'Punktsegment .': '$_h/schule/./',
        'Punktsegment am Ende': '$_h/schule/..',
        'Ordner mit Punkt vorn': '$_h/.hidden',
        'kodierter Punkt': '$_h/schule/%2E%2E/andere',
        'doppelt kodierter Punkt': '$_h/schule/%252e%252e/andere',
        'kodierter Schrägstrich': '$_h/sch%2Fule',
        'kodierter Schrägstrich am Ende': '$_h/schule%2F',
        'kodierter Backslash': '$_h/sch%5Cule',
        'Backslash': r'https://moodle.schule.example/sch\ule',
        '//': '$_h/a//b',
        '// am Ende': '$_h/schule//',
        'Leerzeichen': '$_h/sch ule',
        'anderes Zeichen': '$_h/schüle',
      };
      faelle.forEach((name, s) => expect(Instanzadresse.ausEingabe(s), isNull, reason: name));
    });

    test('der Wert aus M.cfg nach denselben Regeln', () {
      String? cfg(String wert) => wwwrootIn('<script>M.cfg = {"wwwroot":"$wert","sesskey":"x"};</script>');
      expect(Instanzadresse.ausEingabe(cfg(r'https:\/\/moodle.schule.example\/schule')!), schule);
      for (final w in [
        r'https:\/\/moodle.schule.example\/schule\/..\/andere',
        r'https:\/\/moodle.schule.example\/schule\/.',
        r'https:\/\/moodle.schule.example\/%2e%2e',
        r'https:\/\/a@moodle.schule.example\/schule',
      ]) {
        expect(Instanzadresse.ausEingabe(cfg(w)!), isNull, reason: w);
      }
    });
  });

  group('relativText', () {
    test('eigene Adressen werden Moodle-Pfade, Query bleibt', () {
      final faelle = <(Instanzadresse, String), String>{
        (schule, '$_h/schule/login/index.php?testsession=3'): '/login/index.php?testsession=3',
        (schule, '$_h/schule'): '/',
        (schule, '$_h/schule/'): '/',
        (schule, 'https://MOODLE.schule.example:443/schule/my/'): '/my/',
        (wurzel, '$_h/mod/page/view.php?id=5'): '/mod/page/view.php?id=5',
        (wurzel, _h): '/',
        (wurzel, '$_h/'): '/',
        (schule, '$_h/schule/pluginfile.php/5/mod_page/content/1/100%25.pdf'):
            '/pluginfile.php/5/mod_page/content/1/100%25.pdf',
        (schule, '$_h/schule/pluginfile.php/5/mod_page/content/1/a%20b.pdf'):
            '/pluginfile.php/5/mod_page/content/1/a%20b.pdf',
      };
      faelle.forEach((f, soll) => expect(f.$1.relativText(f.$2).toString(), soll, reason: f.$2));
    });

    test('Wurzel wie bisher: gleiche Herkunft, jeder normale Pfad', () {
      for (final p in ['/login/index.php', '/course/view.php?id=12', '/schule/x', '/schule2/x', '/admin/']) {
        expect(wurzel.relativText('$_h$p').toString(), p, reason: p);
      }
    });

    test('/schule ist nicht /schule2: Pfade neben dem Basispfad sind fremd', () {
      for (final s in [
        '$_h/schule2/login/index.php',
        '$_h/schule2',
        '$_h/schulen',
        '$_h/Schule/login/index.php',
        '$_h/login/index.php',
        '$_h/',
        _h,
      ]) {
        expect(schule.relativText(s), isNull, reason: s);
      }
      expect(_i('$_h/schule2').relativText('$_h/schule/login/index.php'), isNull);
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
      ];
      for (final p in pfade) {
        expect(schule.relativText('$_h/schule$p'), isNull, reason: '/schule$p');
        expect(wurzel.relativText('$_h$p'), isNull, reason: p);
      }
      expect(schule.relativText('$_h/schule%2Flogin/index.php'), isNull);
      expect(schule.relativText('$_h/schule%252Flogin/index.php'), isNull);
    });

    test('Benutzerkennung, anderer Rechner, Port oder Schema: fremd', () {
      final faelle = <String, String>{
        'Benutzerkennung': 'https://lehrkraft@moodle.schule.example/schule/login/index.php',
        'Benutzerkennung mit Passwort': 'https://a:b@moodle.schule.example/schule/',
        'anderer Rechner': 'https://fremd.example/schule/login/index.php',
        'anderer Port': '$_h:8443/schule/login/index.php',
        'anderes Schema': 'http://moodle.schule.example/schule/login/index.php',
        'ohne Schema': '//moodle.schule.example/schule/login/index.php',
        'nur Pfad': '/schule/login/index.php',
      };
      faelle.forEach((name, s) {
        expect(schule.relativText(s), isNull, reason: name);
        expect(wurzel.relativText(s.replaceFirst('/schule/', '/')), isNull, reason: 'Wurzel: $name');
      });
      expect(_i('$_h:8443').relativText('$_h/login/index.php'), isNull);
    });
  });

  group('relativ (Uri der App)', () {
    test('dieselben Grenzen für eine fertige Uri', () {
      expect(schule.relativ(Uri.parse('$_h/schule/my/')).toString(), '/my/');
      expect(schule.relativ(Uri.parse('$_h/schule2/my/')), isNull);
      expect(schule.relativ(Uri.parse('$_h:8443/schule/my/')), isNull);
      expect(schule.relativ(Uri.parse('https://a@moodle.schule.example/schule/my/')), isNull);
      // Ohne Parsen gebaut: kein Normalisieren unterwegs.
      expect(schule.relativ(Uri(scheme: 'https', host: 'moodle.schule.example', path: '/schule/%252e%252e/admin')),
          isNull);
    });

    test('pfadMitQuery', () {
      expect(schule.pfadMitQuery(Uri.parse('$_h/schule/course/view.php?id=12')), '/course/view.php?id=12');
      expect(schule.pfadMitQuery(Uri.parse('$_h/schule/my/')), '/my/');
      expect(schule.pfadMitQuery(Uri.parse('$_h/schule2/my/')), isNull);
    });
  });

  group('relativImInhalt', () {
    test('Links in Inhalten: nur gleiches Schema und gleicher Port', () {
      final eigen = <String, String>{
        '$_h/schule/mod/page/view.php?id=5': '/mod/page/view.php?id=5',
        '//moodle.schule.example/schule/mod/page/view.php?id=5': '/mod/page/view.php?id=5',
        '/schule/mod/page/view.php?id=5': '/mod/page/view.php?id=5',
      };
      eigen.forEach((s, soll) => expect(schule.relativImInhalt(s).toString(), soll, reason: s));
      for (final s in [
        'http://moodle.schule.example/schule/mod/page/view.php?id=5',
        '$_h:8443/schule/mod/page/view.php?id=5',
        '/mod/page/view.php?id=5',
        '/schule2/mod/page/view.php?id=5',
        'view.php?id=5',
        '//moodle.schule.example/schule/%252e%252e/admin/',
        '/schule/%2e%2e/admin/',
        r'/schule/..\admin/',
      ]) {
        expect(schule.relativImInhalt(s), isNull, reason: s);
      }
    });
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
    ];

    for (final (name, i) in [('Wurzel', wurzel), ('/schule', schule)]) {
      test('$name: relativ(absolut(p)) == p', () {
        for (final p in pfade) {
          expect(i.pfadMitQuery(i.absolut(p)), p, reason: p);
          expect(i.relativText(i.absolut(p).toString()).toString(), p, reason: p);
        }
      });

      test('$name: absolut(relativ(u)) == u', () {
        for (final p in pfade) {
          final u = '${i.anzeige}$p';
          expect(i.absolut(i.pfadMitQuery(Uri.parse(u))!).toString(), u, reason: u);
          expect(i.absolut(i.relativText(u).toString()).toString(), u, reason: u);
        }
      });
    }

    test('absolut setzt den Basispfad davor', () {
      expect(schule.absolut('/login/index.php').toString(), '$_h/schule/login/index.php');
      expect(schule.absolut('course/view.php').toString(), '$_h/schule/course/view.php');
      expect(wurzel.absolut('/login/index.php').toString(), '$_h/login/index.php');
    });

    test('eine ganze Adresse bleibt; die Prüfung vor dem Senden entscheidet', () {
      expect(schule.absolut('https://fremd.example/x').host, 'fremd.example');
      expect(schule.relativ(schule.absolut('https://fremd.example/x')), isNull);
      expect(schule.relativ(schule.absolut('//fremd.example/x')), isNull);
      expect(schule.relativ(schule.absolut('/../schule2/login/index.php')), isNull);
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
    test('liest M.cfg, wie Moodle es schreibt, mit maskierten Schrägstrichen', () {
      expect(
        wwwrootIn(r'<script>M.cfg = {"wwwroot":"https:\/\/moodle.schule.example\/schule","sesskey":"x"};</script>'),
        '$_h/schule',
      );
    });

    test('fehlendes oder kaputtes M.cfg: null', () {
      expect(wwwrootIn('<html><form><input name="logintoken"></form></html>'), isNull);
      expect(wwwrootIn(r'"wwwroot":"https:\/\/moodle.schule.example" <script>M.cfg = {"sesskey":"x"};</script>'),
          isNull);
      expect(wwwrootIn(r'<script>M.cfg = {"wwwroot":"\u12"};</script>'), isNull);
      expect(wwwrootIn('<script>M.cfg = {"wwwroot":""};</script>'), isNull);
      expect(wwwrootIn('<script>M.cfg = {"wwwroot":42};</script>'), isNull);
    });
  });
}
