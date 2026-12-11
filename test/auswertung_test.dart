// Offline prüfbar: die Auswertung beim Lesen, an erfundenen Seiten.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/auswertung.dart';

import 'hilfen/basispfad.dart';

Uint8List png(int b, int h) {
  final d = Uint8List(33);
  d.setAll(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52]);
  ByteData.view(d.buffer)
    ..setUint32(16, b)
    ..setUint32(20, h);
  return d;
}

void main() {
  test('Gliederung mit Zeitangaben, Tabellen, Bildern und Verweisen', () {
    const html = '''
<p class="lead">Eine erfundene Übungsseite zum Testen.</p>
<div class="d-flex"><h3 class="my-0">Aufgabe 1: Erste Übung</h3>
<div class="c4l-inline-group"><div class="c4lv-estimatedtime"><span>10</span> Minuten</div></div></div>
<p><img class="img-fluid" src="https://moodle.example/draftfile.php/5/user/draft/77/zz-probe.svg" alt="Probezeichnung" width="360"></p>
<h4>1a) Tabelle</h4>
<table class="table table-bordered"><thead><tr><th>A</th><th>B</th></tr></thead>
<tbody><tr><td>x</td><td> </td></tr><tr><td>y</td><td>&nbsp;</td></tr></tbody></table>
<p>Siehe <a href="https://moodle.example/mod/page/view.php?id=900">Info: Erfundene Hilfeseite</a>.</p>
<div class="d-flex"><h3>Aufgabe 2: Zweite Übung</h3><div class="c4lv-estimatedtime"><span>5</span> Minuten</div></div>
<ol><li>eins</li><li>zwei</li></ol>''';
    final a = feldAuswerten('page', html, instanz: instanzUnter(''));
    expect(a.einleitung, 'Eine erfundene Übungsseite zum Testen.');
    expect(a.minuten, 15);
    expect([for (final p in a.gliederung) '${p.ebene} ${p.titel} ${p.minuten} ${p.inhalt}'], [
      '3 Aufgabe 1: Erste Übung 10 [Bild zz-probe.svg]',
      '4 1a) Tabelle null [Tabelle 3×2 (2 Zellen leer), Verweis auf cm 900]',
      '3 Aufgabe 2: Zweite Übung 5 [nummerierte Liste (2)]',
    ]);
    expect(a.bilder.single.quelle, 'zz-probe.svg');
    expect(a.bilder.single.unter, 'Aufgabe 1: Erste Übung');
    expect(a.verweise.single.cmid, 900);
    expect(a.befunde.isEmpty, isTrue, reason: a.befunde.zeilen.join('\n'));
  });

  test('Befunde nach den Regeln der Skills', () {
    const html = '''
<h2>Zu hoch</h2>
<h4>Übersprungen?</h4>
<h3>Aufgabe</h3>
<p style="color:red">Rot</p>
<p></p><p>&nbsp;</p>
<p><img src="https://moodle.example/pluginfile.php/1/mod_page/content/1/a.png"></p>
<p><img class="img-fluid" src="https://moodle.example/pluginfile.php/1/mod_page/content/1/b.png" alt="b.png"></p>
<p><img class="img-fluid" src="https://fremd.example/c.png" alt="Fremdes Bild"></p>
<p>Mehr dazu <a href="https://example.org/x">hier</a> und <a href="//example.org/y">https://example.org/y</a>
und <a href="http://example.org/z">http://example.org/z</a>.</p>
<table><tr><td>ohne Klasse</td></tr></table>
<b>fett</b>''';
    final z = feldAuswerten('page', html, instanz: instanzUnter('')).befunde.zeilen;
    expect(z, containsAll([
      '[Überschrift] <h2> „Zu hoch": h1 und h2 sind Moodle vorbehalten, Inhalt beginnt bei h3',
      '[Überschrift] <h4> „Übersprungen?" folgt auf h2: Ebene übersprungen',
      '[Stil] style-Attribut an <p> unter „Aufgabe"',
      '[Leerer Absatz] leerer Absatz unter „Aufgabe" (2×)',
      '[Alternativtext] fehlt: a.png',
      '[Bild] ohne class="img-fluid" (skaliert nicht mit): a.png',
      '[Alternativtext] ist ein Dateiname: b.png',
      '[Hotlink] Bild von fremdem Server fremd.example unter „Aufgabe" -- lokale Kopie ablegen',
      '[Linktext] „hier" sagt auf Papier nichts unter „Aufgabe"',
      '[Adresse] protokollrelativ (//…): //example.org/y',
      '[Adresse] unverschlüsselt (http://): http://example.org/z',
      '[Tabelle] Tabelle ohne class="table" unter „Aufgabe"',
      '[Altlast] <b> unter „Aufgabe" -- <strong>/<em> oder nichts',
    ]));
  });

  test('SchuCu-Tabelle: style und &nbsp; sind dort Absicht', () {
    const html = '''
<table class="lernsituation" style="width: 100%;"><tbody>
<tr><td class="lshead" style="width: 20%;">Titel</td><td>&nbsp;&nbsp;</td></tr>
</tbody></table>
<h3>Einstieg</h3><p>Los geht es.</p>''';
    final a = feldAuswerten('page', html, instanz: instanzUnter(''));
    expect(a.schucu, isTrue);
    expect(a.befunde.isEmpty, isTrue, reason: a.befunde.zeilen.join('\n'));
    expect(a.einleitung, isNull, reason: 'Text der SchuCu-Tabelle ist keine Einleitung');
  });

  test('SchuCu-Tabelle: die Absätze der Vorlage darunter gehören dazu, spätere nicht', () {
    const html = '''
<table class="lernsituation"><tbody><tr><td class="lsdata">A B</td></tr></tbody></table>
<p style="font-size: 8pt;">A: Kommunizieren; B: Algorithmisieren</p>
<p>Inhalte können teilweise mit KI generiert sein.</p>
<h3>Danach</h3>
<p style="font-size: 8pt;">Kein Teil der Vorlage</p>''';
    final a = feldAuswerten('page', html, instanz: instanzUnter(''));
    expect(a.schucu, isTrue);
    expect(a.einleitung, isNull, reason: 'Absätze der Vorlage sind keine Einleitung');
    expect(a.befunde.zeilen, ['[Stil] style-Attribut an <p> unter „Danach"']);
  });

  test('Rahmenlinien an Tabellenelementen sind erlaubt, Farbe und alles andere nicht', () {
    const html = '''
<h3>T-Konto</h3>
<table class="table border-0"><tbody>
<tr><th style="border-bottom: 2px solid">Soll</th><th style="border-bottom:2px solid; border-left: 2px solid;">Haben</th></tr>
<tr><td style="border: 0">Anfangsbestand</td><td style="border-left-width: thick; border-left-style: solid">Abgang</td></tr>
<tr><td style="border-top: 2px double #000">Summe</td><td style="background: yellow; width: 50%">Summe</td></tr>
</tbody></table>
<p style="border-bottom: 1px solid">Kein Tabellenelement</p>''';
    expect(feldAuswerten('page', html, instanz: instanzUnter('')).befunde.zeilen, [
      '[Stil] style-Attribut an <td> mit mehr als Rahmenlinien (border-top: 2px double #000) unter „T-Konto"',
      '[Stil] style-Attribut an <td> mit mehr als Rahmenlinien (background, width) unter „T-Konto"',
      '[Stil] style-Attribut an <p> unter „T-Konto"',
    ]);
  });

  test('Linktext gegen den Titel der Aktivität', () {
    final a = feldAuswerten(
        'page',
        '<p><a href="https://moodle.example/mod/page/view.php?id=900">Hilfeseite</a> '
            '<a href="https://moodle.example/mod/page/view.php?id=901">ZZ Richtig benannt</a> '
            '<a href="https://moodle.example/mod/page/view.php?id=902">Infoblatt 1</a> '
            '<a href="https://moodle.example/mod/page/view.php?id=903">Infoblatt</a></p>',
        instanz: instanzUnter(''));
    verweiseAbgleichen(a, {
      900: ('ZZ Erfundene Hilfeseite', 'page'),
      901: ('ZZ Richtig benannt', 'page'),
      902: ('Infoblatt 1: VLAN-Grundlagen', 'page'),
      903: ('Infoblatt 1: VLAN-Grundlagen', 'page'),
    });
    expect(a.verweise.first.zielTitel, 'ZZ Erfundene Hilfeseite');
    // Die Kennung vor dem Doppelpunkt ist richtig, ein Teil davon nicht.
    expect(a.befunde.zeilen, [
      '[Linktext] Verweis auf cm 900 lautet „Hilfeseite", die Aktivität heißt „ZZ Erfundene Hilfeseite" '
          '-- Linktext = exakter Titel oder seine Kennung vor dem Doppelpunkt',
      '[Linktext] Verweis auf cm 903 lautet „Infoblatt", die Aktivität heißt „Infoblatt 1: VLAN-Grundlagen" '
          '-- Linktext = exakter Titel oder seine Kennung vor dem Doppelpunkt',
    ]);
  });

  test('Dateien: Maße und SVG-Inhalt', () {
    expect(dateiAuswerten('blatt.odt', Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 0, 0])).format, 'ODT');
    expect(dateiAuswerten('paket.circ', Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 0, 0])).format, 'ZIP');
    final p = dateiAuswerten('a.png', png(2559, 1229));
    expect('${p.format} ${p.breite}×${p.hoehe}', 'PNG 2559×1229');

    final gut = dateiAuswerten(
        'gut.svg',
        Uint8List.fromList(utf8.encode('<?xml version="1.0"?>\n'
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 480 240" width="480" height="240" '
            'role="img" aria-labelledby="t d"><title id="t">Probe</title><desc id="d">Zwei Kästen</desc>'
            '<text x="10" y="20">A1</text><text>A2</text><text>A1</text></svg>')));
    expect('${gut.format} ${gut.breite}×${gut.hoehe}', 'SVG 480×240');
    expect(gut.titel, 'Probe');
    expect(gut.beschreibung, 'Zwei Kästen');
    expect(gut.beschriftungen, ['A1', 'A2']);
    expect(gut.befunde.isEmpty, isTrue, reason: gut.befunde.zeilen.join('\n'));

    final schlecht = dateiAuswerten(
        'schlecht.svg',
        Uint8List.fromList(utf8.encode('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 50">'
            '<style>@import url("https://fonts.example/x.css");</style>'
            '<image href="data:image/png;base64,AAAA"/><path d="M0 0"/></svg>')));
    expect('${schlecht.breite}×${schlecht.hoehe}', '100×50');
    expect(schlecht.befunde.zeilen, containsAll([
      '[Zeichnung] schlecht.svg: kein role="img" am <svg>',
      '[Zeichnung] schlecht.svg: kein <title>',
      '[Zeichnung] schlecht.svg: kein <desc>',
      '[Zeichnung] schlecht.svg: eingebettetes Rasterbild (data:) -- dann gleich das Bild einbinden',
      '[Zeichnung] schlecht.svg: verweist auf externe Adressen (Schrift, Bild, Stil)',
      '[Zeichnung] schlecht.svg: keine <text>-Beschriftung -- Schrift in Pfade umgewandelt?',
    ]));
  });

  test('Dateiname: genau einmal entschlüsselt, kaputte %-Folgen bleiben stehen', () {
    const basis = '$rechner/pluginfile.php/7/mod_page/content/3';
    expect(dateiname('$basis/Rabatt%2010%25.png?forcedownload=1'), 'Rabatt 10%.png');
    expect(dateiname('$basis/Gr%C3%B6%C3%9Fe.svg#oben'), 'Größe.svg');
    expect(dateiname('$basis/L%C3%B6sung_Selbsthaltung.m4v'), 'Lösung_Selbsthaltung.m4v');
    expect(dateiname('@@PLUGINFILE@@/Lösung.png'), 'Lösung.png');
    expect(dateiname('$basis/50%.png'), '50%.png');
    expect(dateiname('$basis/a%FF.png'), 'a%FF.png');
    expect(dateiname('@@PLUGINFILE@@/Rabatt%2010%25.png'), 'Rabatt 10%.png');
  });

  for (final b in basispfade) {
    group(unterBasispfad(b), () {
      final i = instanzUnter(b);

      group('Verweise und Bilder der Instanz', () {
        const bildPfad = '/pluginfile.php/7/mod_page/content/1/bild.png';
        const blattPfad = '/pluginfile.php/7/mod_page/content/1/blatt.pdf';
        const seite = '/mod/page/view.php?id=900';
        const dateiQuery = '?forcedownload=1&amp;x=2#teil';

        Einbindung bild(String src) =>
            feldAuswerten('page', '<p><img src="$src" alt="Skizze" class="img-fluid"></p>', instanz: i).bilder.single;

        Iterable<String> hotlinks(String src) =>
            feldAuswerten('page', '<p><img src="$src" alt="Skizze" class="img-fluid"></p>', instanz: i)
                .befunde
                .zeilen
                .where((z) => z.startsWith('[Hotlink]'));

        Verweis verweis(String href) =>
            feldAuswerten('page', '<p><a href="$href">Blatt</a></p>', instanz: i).verweise.single;

        /// Die Formen von [pfad], die zur Instanz gehören: Form -> Attributwert.
        Map<String, String> eigene(String pfad) {
          final f = adressformen(b, pfad);
          return {for (final form in eigeneFormen) form: f[form]!};
        }

        /// Die fremden Formen von [pfade], dazu [relativ] als Form R.
        Map<String, String> fremde(List<String> pfade, String relativ) => {
              for (final pfad in pfade)
                for (final form in fremdeFormen(b)) '$form: $pfad': adressformen(b, pfad)[form]!,
              'R': relativ,
            };

        test(
            'Bild in A, W, G, Schema groß, Standardport, Anker und &amp;, draftfile und pluginfile: '
            'Datei der Instanz, kein Hotlink', () {
          for (final pfad in ['/draftfile.php/5/user/draft/77/bild.png', bildPfad]) {
            for (final e in {...eigene(pfad), '&amp; und Anker': '$rechner$b$pfad$dateiQuery'}.entries) {
              final form = '${e.key}: $pfad';
              expect(bild(e.value).lokal, isTrue, reason: form);
              expect(bild(e.value).quelle, 'bild.png', reason: form);
              expect(hotlinks(e.value), isEmpty, reason: form);
            }
          }
        });

        test('Link auf eine Datei in denselben Formen: Verweis „datei" mit lokalem Namen', () {
          for (final pfad in ['/draftfile.php/5/user/draft/77/blatt.pdf', blattPfad]) {
            for (final e in {...eigene(pfad), '&amp; und Anker': '$rechner$b$pfad$dateiQuery'}.entries) {
              final form = '${e.key}: $pfad';
              final v = verweis(e.value);
              expect(v.art, VerweisArt.datei, reason: form);
              expect(v.datei, 'blatt.pdf', reason: form);
            }
          }
        });

        test(
            'Bild und Link auf Fremdes (fremde Formen, R), auch mit Anker und &amp;: keine Datei, '
            'Hotlink bzw. „extern"', () {
          for (final e in fremde([bildPfad, '$bildPfad$dateiQuery'], 'bild.png').entries) {
            expect(bild(e.value).lokal, isFalse, reason: e.key);
            expect(hotlinks(e.value), hasLength(1), reason: e.key);
          }
          for (final e in fremde([blattPfad, '$blattPfad$dateiQuery'], 'blatt.pdf').entries) {
            final v = verweis(e.value);
            expect(v.art, VerweisArt.extern, reason: e.key);
            expect(v.datei, isNull, reason: e.key);
          }
        });

        test('Rahmen auf eine Elementdatei (w.html) in A und W wird als Element erkannt', () {
          final f = adressformen(b, '/pluginfile.php/7/mod_page/content/1/w.html');
          for (final form in ['A', 'W']) {
            final a = feldAuswerten(
                'page', '<iframe sandbox="allow-scripts" title="W" src="${f[form]}"></iframe>',
                instanz: i);
            expect(a.elemente, ['w.html'], reason: form);
          }
        });

        test('lokaler Name nach der rohen Adresse, ohne Eintrag der Dateiname ohne Query und Anker', () {
          final a = feldAuswerten(
              'page',
              '<p><img src="$rechner$b$bildPfad" alt="Form A">'
                  '<img src="$b$bildPfad" alt="Form W">'
                  '<img src="$rechner$b$bildPfad?forcedownload=1&amp;x=2" alt="Entity">'
                  '<img src="$rechner$b$bildPfad?download=1#teil" alt="Ohne Eintrag"></p>',
              instanz: i,
              lokalerName: {
                '$rechner$b$bildPfad': 'bild-2.png',
                '$b$bildPfad': 'bild.png',
                '$rechner$b$bildPfad?forcedownload=1&x=2': 'bild-3.png',
              });
          for (final (alt, quelle) in [
            ('Form A', 'bild-2.png'),
            ('Form W', 'bild.png'),
            ('Entity', 'bild-3.png'),
            ('Ohne Eintrag', 'bild.png'),
          ]) {
            final e = a.bilder.where((e) => e.alt == alt).single;
            expect(e.lokal, isTrue, reason: alt);
            expect(e.quelle, quelle, reason: alt);
          }
        });

        test(
            'Link auf eine Aktivität in A, W, G, Schema groß, Standardport, Anker und &amp;: '
            '„aktivitaet" mit cmid, Adresse roh', () {
          for (final e in {
            ...eigene(seite),
            '&amp; und Anker': '$rechner$b/mod/page/view.php?forceview=1&amp;id=900#teil',
          }.entries) {
            final v = verweis(e.value);
            expect(v.art, VerweisArt.aktivitaet, reason: e.key);
            expect(v.cmid, 900, reason: e.key);
            expect(v.adresse, e.value.replaceAll('&amp;', '&'), reason: e.key);
          }
        });

        test('course/view.php?id=12 und course/section.php?id=5 in A und W: „kurs"', () {
          for (final pfad in ['/course/view.php?id=12', '/course/section.php?id=5']) {
            final f = adressformen(b, pfad);
            for (final form in ['A', 'W']) {
              expect(verweis(f[form]!).art, VerweisArt.kurs, reason: '$form: $pfad');
            }
          }
        });

        test('andere Seiten der Instanz: „intern" ohne cmid; ein Nachbarordner gehört nicht dazu', () {
          for (final (adresse, art) in [
            if (b.isEmpty) ...[
              ('https://moodle.example/mod/page/index.php?id=12', VerweisArt.intern),
              ('https://moodle.example/schule2/mod/page/view.php?id=900', VerweisArt.intern),
            ] else ...[
              ('https://moodle.example/schule/mod/page/index.php?id=12', VerweisArt.intern),
              ('https://moodle.example/schule/schule2/mod/page/view.php?id=900', VerweisArt.intern),
              ('https://moodle.example/schule2/mod/page/view.php?id=900', VerweisArt.extern),
            ],
          ]) {
            final v = verweis(adresse);
            expect(v.art, art, reason: adresse);
            expect(v.cmid, isNull, reason: adresse);
          }
        });

        test(
            'Aktivitätslink in fremder Form (fremde Formen, R), auch mit Anker und &amp;: '
            '„extern" ohne cmid', () {
          for (final e
              in fremde([seite, '/mod/page/view.php?forceview=1&amp;id=900#teil'], 'view.php?id=900').entries) {
            final v = verweis(e.value);
            expect(v.art, VerweisArt.extern, reason: e.key);
            expect(v.cmid, isNull, reason: e.key);
          }
        });

        test(
            'Leerraum am Rand des Werts zählt nicht, Leerraum innen schon; '
            'eine Datei mit Rand-Leerraum ist „intern"', () {
          // Der Datei-Sammler trimmt nicht; eine Datei mit Leerraum am Rand liegt
          // deshalb nicht im Arbeitsordner und ist hier auch keine.
          for (final (form, href, art, cmid) in [
            ('Rand, A', ' $rechner$b$seite ', VerweisArt.aktivitaet, 900),
            ('Rand, W, Entity', '&#32;$b$seite&#32;', VerweisArt.aktivitaet, 900),
            ('innen', '$rechner$b/mod/page/view.php?x=a b&amp;id=900', VerweisArt.extern, null),
            ('Datei, A', ' $rechner$b$blattPfad ', VerweisArt.intern, null),
            ('Datei, W', ' $b$blattPfad ', VerweisArt.intern, null),
            ('Platzhalter', ' @@PLUGINFILE@@/blatt.pdf ', VerweisArt.extern, null),
          ]) {
            final v = verweis(href);
            expect(v.art, art, reason: form);
            expect(v.cmid, cmid, reason: form);
            expect(v.datei, isNull, reason: form);
            expect(v.adresse, href.replaceAll('&#32;', ' ').replaceAll('&amp;', '&'), reason: form);
          }
        });

        test('reiner Anker, mailto und Platzhalterdatei behalten ihre Art', () {
          expect(verweis('#teil').art, VerweisArt.anker);
          expect(verweis('mailto:e.mustermann@schule.example').art, VerweisArt.mail);
          final datei = verweis('@@PLUGINFILE@@/blatt.pdf');
          expect(datei.art, VerweisArt.datei);
          expect(datei.datei, 'blatt.pdf');
        });

        test('unlesbare Query: eine eigene Seite „intern" ohne cmid, nichts bricht ab', () {
          for (final (form, href) in [
            ('%FF, A', '$rechner$b/mod/page/view.php?id=%FF'),
            ('%FF, W', '$b/mod/page/view.php?id=%FF'),
            ('%FF neben der id', '$rechner$b/mod/page/view.php?id=900&amp;x=%FF'),
          ]) {
            expect(() => verweis(href), returnsNormally, reason: form);
            final v = verweis(href);
            expect(v.art, VerweisArt.intern, reason: form);
            expect(v.cmid, isNull, reason: form);
          }
        });

        test('Port über dem int-Bereich: der Verweis ist „extern", das übrige Feld wird ausgewertet', () {
          const ungueltig = '$rechner:99999999999999999999';
          final html = '<p><a href="$ungueltig$b/mod/page/view.php?id=5">Fremdes Blatt</a> '
              '<a href="$rechner$b$seite">Eigenes Blatt</a></p>';
          expect(() => feldAuswerten('page', html, instanz: i), returnsNormally);
          final verweise = feldAuswerten('page', html, instanz: i).verweise;
          expect([for (final v in verweise) (v.adresse, v.art, v.cmid)], [
            ('$ungueltig$b/mod/page/view.php?id=5', VerweisArt.extern, null),
            ('$rechner$b$seite', VerweisArt.aktivitaet, 900),
          ]);
        });
      });
    });
  }
}
