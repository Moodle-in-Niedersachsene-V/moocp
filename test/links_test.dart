import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/auswertung.dart' show VerweisArt, feldAuswerten;
import 'package:moocp/moodle/links.dart';

import 'hilfen/basispfad.dart';

final ziele = [
  LinkZiel(10, 'page', 'SchuCu'),
  LinkZiel(11, 'page', 'Lehrerhandreichung'),
  LinkZiel(12, 'label', 'Handlungssituation'),
  LinkZiel(13, 'page', 'Arbeitsblatt 1: Der Auftrag'),
  LinkZiel(14, 'page', 'Lösung zu Arbeitsblatt 1: Der Auftrag'),
  LinkZiel(15, 'page', 'Hilfe zu Arbeitsblatt 1: Planen'),
  LinkZiel(16, 'page', 'Infoblatt 1: VLAN-Grundlagen'),
  LinkZiel(17, 'assign', 'Arbeitsblatt 12: Abgabe'),
];

void main() {
  test('Kennung: vor dem Doppelpunkt, mit Buchstaben vorn und Zahl hinten', () {
    expect(kennungAus('Arbeitsblatt 1: Der Auftrag'), 'Arbeitsblatt 1');
    expect(kennungAus('Lösung zur Hilfe zu Arbeitsblatt 3: X'), 'Lösung zur Hilfe zu Arbeitsblatt 3');
    expect(kennungAus('Station  4 : Messen'), 'Station 4');
    expect(kennungAus('Test: Grundlagen'), isNull);
    expect(kennungAus('2024: Rückblick'), isNull);
    expect(kennungAus('Lehrerhandreichung'), isNull);
  });

  for (final b in basispfade) {
    group(unterBasispfad(b), () {
      final i = instanzUnter(b);

      String link(int cmid, String text, [String modul = 'page']) =>
          '<a href="$rechner$b/mod/$modul/view.php?id=$cmid">$text</a>';

      Verlinkung auf(String html, {int? eigen = 13, bool fuerLernende = false, List<LinkZiel>? mit}) =>
          verlinken(html, ziele: mit ?? ziele, instanz: i, eigen: eigen, fuerLernende: fuerLernende);

      test('jede Nennung wird ein Link mit genau diesem Text, die eigene nicht', () {
        final v = auf('<h3>Aufgabe 1</h3>\n<p>Lies Infoblatt 1, Abschnitt 2. Das ist Arbeitsblatt 1.</p>');
        expect(v.html,
            '<h3>Aufgabe 1</h3>\n<p>Lies ${link(16, 'Infoblatt 1')}, Abschnitt 2. Das ist Arbeitsblatt 1.</p>');
        expect(v.neu, ['Infoblatt 1']);
      });

      test('der längste Stamm zuerst, keine Zahl in einer längeren', () {
        final v = auf('<p>Hilfe zu Arbeitsblatt 1 und Arbeitsblatt 12, dann Arbeitsblatt 1.</p>', eigen: 16);
        expect(
            v.html,
            '<p>${link(15, 'Hilfe zu Arbeitsblatt 1')} und ${link(17, 'Arbeitsblatt 12', 'assign')}, '
            'dann ${link(13, 'Arbeitsblatt 1')}.</p>');
      });

      test('Zeilenumbruch, &nbsp; und Umlaut als Entity bleiben, wie sie sind', () {
        final v = auf('<p>siehe Infoblatt\n1 und L&ouml;sung zu Arbeitsblatt&nbsp;1</p>', eigen: 11);
        expect(v.html,
            '<p>siehe ${link(16, 'Infoblatt\n1')} und ${link(14, 'L&ouml;sung zu Arbeitsblatt&nbsp;1')}</p>');
      });

      test('nicht in Links, Attributen, script', () {
        const html = '<p><a href="https://example.org/x">Infoblatt 1</a> '
            '<img src="@@PLUGINFILE@@/a.svg" alt="Infoblatt 1" class="img-fluid"></p>'
            '<script>var s = "Infoblatt 1";</script>';
        expect(auf(html).geaendert, isFalse);
      });

      test('Materialübersicht: Zelle mit ganzem Namen, Leerraum bleibt draußen', () {
        final v = auf('<table class="table"><tr><td> Infoblatt 1: VLAN-Grundlagen </td><td>Infoblatt</td></tr>'
            '<tr><td>Lehrerhandreichung</td></tr></table>', eigen: 11);
        expect(
            v.html,
            '<table class="table"><tr><td> ${link(16, 'Infoblatt 1: VLAN-Grundlagen')} </td><td>Infoblatt</td></tr>'
            '<tr><td>Lehrerhandreichung</td></tr></table>');
      });

      test('ein Textfeld ist kein Ziel', () {
        final mit = [...ziele, LinkZiel(20, 'label', 'Station 1: Einstieg')];
        expect(auf('<p>Station 1</p>', mit: mit).geaendert, isFalse);
      });

      test('Link auf das Original wird auf das Gegenstück umgestellt', () {
        final v = auf('<p><a class="x" href="$rechner$b/mod/page/view.php?id=999">Infoblatt 1</a></p>');
        expect(v.html, '<p><a class="x" href="$rechner$b/mod/page/view.php?id=16">Infoblatt 1</a></p>');
        expect(v.umgestellt, ['Infoblatt 1']);
      });

      test('data-href vor href: umgestellt wird das echte href, data-href bleibt (#349)', () {
        final v = auf('<p><a data-href="$rechner$b/mod/page/view.php?id=999" '
            'href="$rechner$b/mod/page/view.php?id=999">Infoblatt 1</a></p>');
        expect(
            v.html,
            '<p><a data-href="$rechner$b/mod/page/view.php?id=999" '
            'href="$rechner$b/mod/page/view.php?id=16">Infoblatt 1</a></p>');
        expect(v.umgestellt, ['Infoblatt 1']);
      });

      test('Link im Abschnitt mit falschem Text: Hinweis, keine Änderung', () {
        final v = auf('<p>${link(15, 'Infoblatt 1')}</p>');
        expect(v.geaendert, isFalse);
        expect(v.hinweise.single, contains('zeigt auf „Hilfe zu Arbeitsblatt 1: Planen"'));
      });

      test('mehrdeutig, nicht im Abschnitt, Lösung von Lernendenseite: nicht verlinkt, mit Hinweis', () {
        final doppelt = [...ziele, LinkZiel(21, 'page', 'Infoblatt 1: Kopie')];
        final mehrdeutig = auf('<p>Infoblatt 1</p>', mit: doppelt);
        expect(mehrdeutig.geaendert, isFalse);
        expect(mehrdeutig.hinweise.single, contains('mehrdeutig'));

        final fehlend = auf('<p>Arbeitsblatt 5 und Hilfe zu Arbeitsblatt 2</p>');
        expect(fehlend.geaendert, isFalse);
        expect(fehlend.hinweise, hasLength(2));

        final loesung = auf('<p>Lösung zu Arbeitsblatt 1</p>', fuerLernende: true);
        expect(loesung.geaendert, isFalse);
        expect(loesung.hinweise.single, contains('klingt nach Lösung'));
      });

      test('ein Feld mit SchuCu-Tabelle bleibt unberührt', () {
        expect(auf('<table class="lernsituation"><tr><td>Arbeitsblatt 1</td></tr></table>', eigen: 10).geaendert,
            isFalse);
      });

      test('ein zweiter Durchgang ändert nichts', () {
        final einmal = auf('<p>Infoblatt 1, Hilfe zu Arbeitsblatt 1</p><table class="table"><tr>'
            '<td>Infoblatt 1: VLAN-Grundlagen</td></tr></table>');
        expect(einmal.neu, hasLength(3));
        expect(auf(einmal.html).geaendert, isFalse);
      });

      test('Zusicherung: nur Links auf Aktivitäten des Abschnitts kommen dazu', () {
        final erlaubt = {'$rechner$b/mod/page/view.php?id=16'};
        const alt = '<p>Infoblatt 1</p>';
        expect(nurLinksGeaendert(alt, '<p>${link(16, 'Infoblatt 1')}</p>', erlaubt), isNull);
        expect(nurLinksGeaendert(alt, '<p>${link(16, 'Infoblatt 2')}</p>', erlaubt), contains('Text'));
        expect(nurLinksGeaendert(alt, '<p>${link(99, 'Infoblatt 1')}</p>', erlaubt), contains('keine Aktivität'));
        expect(nurLinksGeaendert('<p>${link(16, 'Infoblatt 1')}</p>', alt, erlaubt), contains('entfernt'));
        final v = auf('<p>Infoblatt 1, Hilfe zu Arbeitsblatt 1</p>');
        expect(
            nurLinksGeaendert('<p>Infoblatt 1, Hilfe zu Arbeitsblatt 1</p>', v.html,
                {for (final z in ziele) if (z.hatSeite) linkAdresse(i, z)}),
            isNull);
      });

      group('Aktivitäten ohne Kennung: ganzer Name in Anführungszeichen', () {
        final mit = [
          ...ziele,
          LinkZiel(30, 'board', 'Unsere Aufteilung'),
          LinkZiel(31, 'quiz', 'Test'),
          LinkZiel(32, 'wiki', 'Begriffe zu Arbeitsblatt 1'),
          LinkZiel(33, 'label', 'Hinweis'),
        ];

        test('in Anführungszeichen ein Link, die Zeichen bleiben draußen; ohne kein Link', () {
          final v = auf('<p>Heftet sie an die Pinnwand „Unsere Aufteilung“. Unsere Aufteilung bleibt Text.</p>',
              mit: mit);
          expect(
              v.html,
              '<p>Heftet sie an die Pinnwand „${link(30, 'Unsere Aufteilung', 'board')}“. '
              'Unsere Aufteilung bleibt Text.</p>');
          expect(v.neu, ['Unsere Aufteilung']);
        });

        test('ein Name wie „Test" macht nicht jedes Wort zum Link', () {
          final v = auf('<p>Der Test „Test" folgt. Ein Test ist kein Link.</p>', mit: mit);
          expect(v.html, '<p>Der Test „${link(31, 'Test', 'quiz')}" folgt. Ein Test ist kein Link.</p>');
        });

        test('Anführungszeichen als Entity, Zeilenumbruch im Namen', () {
          final v = auf('<p>&bdquo;Unsere\nAufteilung&ldquo; und "Test"</p>', mit: mit);
          expect(v.html,
              '<p>&bdquo;${link(30, 'Unsere\nAufteilung', 'board')}&ldquo; und "${link(31, 'Test', 'quiz')}"</p>');
        });

        test('eine Kennung im zitierten Namen wird nicht noch einmal verlinkt', () {
          final v = auf('<p>Tragt es in „Begriffe zu Arbeitsblatt 1“ ein, wie auf Arbeitsblatt 1.</p>',
              eigen: 16, mit: mit);
          expect(
              v.html,
              '<p>Tragt es in „${link(32, 'Begriffe zu Arbeitsblatt 1', 'wiki')}“ ein, wie auf '
              '${link(13, 'Arbeitsblatt 1')}.</p>');
        });

        test('ein Textfeld ist auch in Anführungszeichen kein Ziel; die eigene Aktivität nicht', () {
          expect(auf('<p>siehe „Hinweis“</p>', mit: mit).geaendert, isFalse);
          expect(auf('<p>in „Unsere Aufteilung“</p>', eigen: 30, mit: mit).geaendert, isFalse);
        });

        test('Link auf das Original mit dem ganzen Namen wird umgestellt; zweiter Durchgang ändert nichts', () {
          final v = auf('<p>„<a href="$rechner$b/mod/board/view.php?id=999">Unsere Aufteilung</a>“</p>', mit: mit);
          expect(v.umgestellt, ['Unsere Aufteilung']);
          expect(auf(v.html, mit: mit).geaendert, isFalse);
          final w = auf('<p>„Unsere Aufteilung“</p>', mit: mit);
          expect(auf(w.html, mit: mit).geaendert, isFalse);
          expect(nurLinksGeaendert('<p>„Unsere Aufteilung“</p>', w.html, {linkAdresse(i, mit[8])}), isNull);
        });
      });

      group('Links bauen', () {
        test('linkAdresse: Schema, Rechner und Basispfad der Instanz, dann der Moodle-Pfad', () {
          expect(linkAdresse(i, LinkZiel(16, 'page', 'X')), '$rechner$b/mod/page/view.php?id=16');
        });

        test('linkAdresse: ein Port der Instanz bleibt stehen', () {
          expect(linkAdresse(instanzUnter(b, von: 'https://moodle.example:8443'), LinkZiel(16, 'page', 'X')),
              'https://moodle.example:8443$b/mod/page/view.php?id=16');
        });

        test('neue Links im Text zeigen unter die Instanz und stehen in der erlaubten Menge', () {
          const alt = '<p>Lies Infoblatt 1.</p>';
          final v = auf(alt);
          expect(v.html, '<p>Lies <a href="$rechner$b/mod/page/view.php?id=16">Infoblatt 1</a>.</p>');
          expect(nurLinksGeaendert(alt, v.html, erlaubteLinks(i, ziele)), isNull);
        });

        test('Aktivitätstyp, der kein schlichter Modulname ist: kein Link, ein Hinweis', () {
          final mit = [
            ...ziele,
            LinkZiel(40, '?', 'Infoblatt 7: Fremd'),
            LinkZiel(41, 'a/b', 'Infoblatt 8: Fremd'),
            LinkZiel(42, 'x"y', 'Infoblatt 9: Fremd'),
          ];
          const html = '<p>Lies Infoblatt 7, Infoblatt 8 und Infoblatt 9.</p>'
              '<table class="table"><tr><td>Infoblatt 7: Fremd</td></tr></table>';
          final v = auf(html, mit: mit);
          expect(v.html, html);
          // Drei Kennungen und ein ganzer Name.
          expect(v.hinweise.toList(), List.filled(4, contains('Aktivitätstyp unbekannt')));
        });

        test('erlaubteLinks: nur Ziele mit eigener Seite und schlichtem Modulnamen', () {
          expect(
              erlaubteLinks(i, [
                LinkZiel(12, 'label', 'Handlungssituation'),
                LinkZiel(16, 'page', 'Infoblatt 1: VLAN-Grundlagen'),
                LinkZiel(17, 'assign', 'Arbeitsblatt 12: Abgabe'),
                LinkZiel(40, '?', 'Infoblatt 7: Fremd'),
              ]),
              {'$rechner$b/mod/page/view.php?id=16', '$rechner$b/mod/assign/view.php?id=17'});
        });
      });

      // Der Linktext nennt immer Infoblatt 1 (cm 16); die 999 ist das Original
      // außerhalb des Abschnitts, die 15 eine andere Aktivität darin.
      group('Vorhandene Links erkennen', () {
        const original = '/mod/page/view.php?id=999';
        const originalMitQuery = '/mod/page/view.php?forceview=1&amp;id=999#teil';

        String anker(String href) => '<p><a href="$href">Infoblatt 1</a></p>';

        test('A, W, G, Schema groß, Standardport, Anker: Link auf das Original wird umgestellt', () {
          final f = adressformen(b, original);
          for (final form in eigeneFormen) {
            final v = auf('<p><a class="x" href="${f[form]}">Infoblatt 1</a></p>');
            expect(v.html, '<p><a class="x" href="$rechner$b/mod/page/view.php?id=16">Infoblatt 1</a></p>',
                reason: form);
          }
        });

        test('Entities in der Query: der Link wird erkannt, der übrige Quelltext bleibt', () {
          for (final (form, href) in [
            ('&amp; und Anker', '$rechner$b/mod/page/view.php?forceview=1&amp;id=999#teil'),
            ('&#38;', '$rechner$b/mod/page/view.php?forceview=1&#38;id=999'),
            ('&#x26; in W', '$b/mod/page/view.php?forceview=1&#x26;id=999'),
          ]) {
            final v = auf('<p><a class="x" href="$href" title="A &#38; B">Infoblatt 1</a></p>');
            expect(
                v.html,
                '<p><a class="x" href="$rechner$b/mod/page/view.php?id=16" title="A &#38; B">Infoblatt 1</a></p>',
                reason: form);
          }
        });

        test('Fremdes, auch mit Anker und &amp;: unverändert, ohne Hinweis', () {
          for (final pfad in [original, originalMitQuery]) {
            final f = adressformen(b, pfad);
            for (final form in fremdeFormen(b)) {
              final html = anker(f[form]!);
              final v = auf(html);
              expect(v.html, html, reason: '$form: $pfad');
              expect(v.hinweise.toList(), isEmpty, reason: '$form: $pfad');
            }
          }
        });

        test('Link im Abschnitt in Form W mit falschem Text: Hinweis, keine Änderung', () {
          final html = anker('$b/mod/page/view.php?id=15');
          final v = auf(html);
          expect(v.html, html);
          expect(v.hinweise.toList(), [contains('zeigt auf „Hilfe zu Arbeitsblatt 1: Planen"')]);
        });

        test('R und R.. zählen nicht als Link der Instanz', () {
          for (final (form, href) in [('R', 'view.php?id=999'), ('R..', '../mod/page/view.php?id=999')]) {
            final html = anker(href);
            final v = auf(html);
            expect(v.html, html, reason: form);
            expect(v.hinweise.toList(), isEmpty, reason: form);
          }
        });

        test('Leerraum am Rand des Werts zählt nicht, Leerraum innen schon', () {
          for (final (form, href) in [
            ('Rand, A', ' $rechner$b/mod/page/view.php?id=999 '),
            ('Rand, W, Entity', '&#32;$b/mod/page/view.php?id=999&#32;'),
          ]) {
            expect(auf(anker(href)).umgestellt, ['Infoblatt 1'], reason: form);
          }
          for (final (form, href) in [
            ('innen, Query', '$rechner$b/mod/page/view.php?x=a b&amp;id=999'),
            ('innen, Pfad', '$rechner$b/mod/page/view .php?id=999'),
          ]) {
            final html = anker(href);
            final v = auf(html);
            expect(v.umgestellt, isEmpty, reason: form);
            expect(v.html, html, reason: form);
          }
        });

        test('unlesbare Query: der Anker bleibt unverändert, nichts bricht ab', () {
          for (final (form, href) in [
            ('%FF, A', '$rechner$b/mod/page/view.php?id=%FF'),
            ('%FF, W', '$b/mod/page/view.php?id=%FF'),
            ('%FF neben der id', '$rechner$b/mod/page/view.php?id=999&amp;x=%FF'),
            // Die Zahl passt in keinen int; daran wirft der HTML-Parser.
            ('Zeichenreferenz über dem int-Bereich', '$rechner$b/mod/page/view.php?id=&#99999999999999999999;'),
          ]) {
            final html = anker(href);
            expect(() => auf(html), returnsNormally, reason: form);
            final v = auf(html);
            expect(v.html, html, reason: form);
            expect(v.umgestellt, isEmpty, reason: form);
            expect(v.hinweise.toList(), isEmpty, reason: form);
          }
        });

        test('Port über dem int-Bereich: der Anker bleibt unverändert, ein gültiger daneben wird umgestellt', () {
          final ungueltig = anker('$rechner:99999999999999999999$b$original');
          final html = '$ungueltig\n${anker('$rechner$b$original')}';
          expect(() => auf(html), returnsNormally);
          final v = auf(html);
          expect(v.html, '$ungueltig\n${anker('$rechner$b/mod/page/view.php?id=16')}');
          expect(v.umgestellt, ['Infoblatt 1']);
          expect(v.hinweise.toList(), isEmpty);
        });

        test('Linksetzer und Auswertung entscheiden über denselben Wert gleich', () {
          const aktivitaet = VerweisArt.aktivitaet, intern = VerweisArt.intern, extern = VerweisArt.extern;
          for (final (nr, href, cmid, art) in [
            (1, '$rechner$b/mod/page/view.php?id=999', 999, aktivitaet),
            (2, '$b/mod/page/view.php?forceview=1&amp;id=999', 999, aktivitaet),
            (3, '$rechner$b/mod/page/view.php?forceview=1&#38;id=999', 999, aktivitaet),
            (4, '$rechner$b/mod/page/view.php?forceview=1&#x26;id=999', 999, aktivitaet),
            (5, '&#32;$rechner$b/mod/page/view.php?id=999&#32;', 999, aktivitaet),
            (6, ' $b/mod/page/view.php?id=999 ', 999, aktivitaet),
            (7, '$rechner$b/mod/page/view.php?id=999&section=3', 999, aktivitaet),
            // Einmal dekodiert steht hier `&#38;`, der Rest ist Fragment; erst
            // zweimal dekodiert entstünde die 999.
            (8, '$rechner$b/mod/page/view.php?forceview=1&amp;#38;id=999', null, intern),
            (9, '$rechner$b/mod/page/view.php?x=a b&amp;id=999', null, extern),
            (10, '$rechner$b/mod/page/view.php?id=%FF', null, intern),
            (11, 'https://moodle.example:8443$b/mod/page/view.php?id=999', null, extern),
            (12, 'view.php?id=999', null, extern),
          ]) {
            final form = 'Zeile $nr: $href';
            final html = anker(href);
            expect(() => auf(html), returnsNormally, reason: form);
            expect(() => feldAuswerten('page', html, instanz: i), returnsNormally, reason: form);
            expect(auf(html).umgestellt.isNotEmpty, cmid != null, reason: form);
            final verweis = feldAuswerten('page', html, instanz: i).verweise.single;
            expect(verweis.cmid, cmid, reason: form);
            expect(verweis.art, art, reason: form);
          }
        });
      });
    });
  }
}
