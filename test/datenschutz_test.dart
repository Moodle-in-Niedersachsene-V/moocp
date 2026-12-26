// Die Prüfung hinter der Datenschutzwarnung (E36, lib/plugin/datenschutz.dart):
// Was sie als Treffer liefert (Wort, Herkunft, Umgebung), wie Namen und Pfade
// zusammenkommen, was nicht mehr geprüft wird (Prozentkodierung) und dass
// nichts Konkretes in einer Ausgabe der Klassen steht. Alle Namen sind
// erfunden. Die Regel für Wörter selbst steht in namenssperre_test.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plugin/datenschutz.dart';

void main() {
  const pfad = r'C:\Temp\moocp_plugin_downloads';

  Datenschutzpruefung pruefung() => Datenschutzpruefung()
    ..namenHinzufuegen('a', ['Erika Mustermann'], herkunft: const Herkunft.teilnehmende(12))
    ..namenHinzufuegen('a', ['Lotte Lehrerin'], herkunft: Herkunft.lehrkraft)
    ..namenHinzufuegen('a', ['Paula Probe'])
    ..pfadSperren(pfad);

  group('Treffer', () {

    test('ein Name: Wort wie im Text, Herkunft und Umgebung', () {
      final f = pruefung().pruefen('a', ['Abgabe von ERIKA liegt vor.']).single;

      expect(f.wort, 'ERIKA');
      expect(f.pfad, isFalse);
      expect(f.herkunft, [const Herkunft.teilnehmende(12)]);
      expect(f.davor, 'Abgabe von ');
      expect(f.danach, ' liegt vor.');
      expect(f.davorGekuerzt, isFalse);
      expect(f.danachGekuerzt, isFalse);
    });

    test('mehrere Treffer, jeder mit eigener Umgebung; gleicher Treffer im selben Satz zählt einmal je Stelle', () {
      final funde = pruefung().pruefen('a', ['Erika und Lotte, später Erika mit Paula.']);
      expect([for (final f in funde) f.wort], ['Erika', 'Lotte', 'Erika', 'Paula']);
      expect(funde[1].herkunft, [Herkunft.lehrkraft]);
      expect(funde[3].herkunft, [Herkunft.pluginName]);
    });

    test('ein Teil, der aus mehreren Quellen stammt, nennt alle', () {
      final p = Datenschutzpruefung()
        ..namenHinzufuegen('a', ['Erika Mustermann'], herkunft: const Herkunft.teilnehmende(12))
        ..namenHinzufuegen('a', ['Erika Beispiel']);
      final f = p.pruefen('a', ['Erika']).single;
      expect(f.herkunft.toSet(), {const Herkunft.teilnehmende(12), Herkunft.pluginName});
    });

    test('Namen eines Plugins gelten nur für dessen Texte', () {
      expect(pruefung().pruefen('b', ['Erika']), isEmpty);
    });

    test('Unicode-Escapes und HTML-Referenzen werden aufgelöst, das Wort steht aufgelöst da', () {
      final funde = pruefung().pruefen('a', [r'{"name":"\u0045rika"}', 'Must&#101;rmann']);
      expect([for (final f in funde) f.wort], ['Erika', 'Mustermann']);
    });
  });

  group('Pfade', () {
    test('der Ordner für Downloads trifft für jedes Plugin, in jeder Schreibweise, mit Umgebung', () {
      for (final t in [
        'Datei: $pfad\\beispiel\\1.pdf fertig',
        'Datei: ${pfad.toUpperCase().replaceAll(r'\', '/')}/beispiel/1.pdf fertig',
        'Datei: ${pfad.replaceAll(r'\', r'\\')}\\\\x fertig',
      ]) {
        final f = pruefung().pruefen('b', [t]).single;
        expect(f.pfad, isTrue, reason: t);
        expect(f.wort.toLowerCase().replaceAll(RegExp(r'[\\/]+'), '/'), 'c:/temp/moocp_plugin_downloads', reason: t);
        expect(f.herkunft, [Herkunft.downloadOrdner]);
        expect(f.davor, 'Datei: ');
        expect(f.danach, endsWith(' fertig'));
      }
    });

    test('ein vom Plugin gemeldeter Pfad trifft nur dessen Texte und kommt als eigene Herkunft', () {
      final p = Datenschutzpruefung()..pfadHinzufuegen('a', '/home/lehrerin/Klasse 9b/Abgaben');
      final f = p.pruefen('a', ['siehe /home/lehrerin/klasse 9b/abgaben/x.pdf']).single;
      expect(f.pfad, isTrue);
      expect(f.herkunft, [Herkunft.pluginPfad]);
      expect(p.pruefen('b', ['siehe /home/lehrerin/klasse 9b/abgaben/x.pdf']), isEmpty);
    });
  });

  group('Nichts Konkretes in Ausgaben', () {
    test('toString nennt weder Wort noch Umgebung noch Pfad', () {
      final funde = pruefung().pruefen('a', ['Erika in $pfad']);
      final warnung = Datenschutzwarnung(plugin: 'Beispiel', werkzeug: 'beispiel_x', funde: funde);
      for (final s in [funde.first.toString(), funde.last.toString(), warnung.toString(), pruefung().toString()]) {
        expect(s.toLowerCase(), isNot(contains('erika')));
        expect(s.toLowerCase(), isNot(contains('moocp_plugin')));
      }
    });
  });

  group('Datenschutzwarnung', () {
    test('zählt Treffer und unterscheidet Namen und Pfade', () {
      final w = Datenschutzwarnung(
        plugin: 'Beispiel',
        werkzeug: 'beispiel_x',
        funde: pruefung().pruefen('a', ['Erika Lotte $pfad']),
      );
      expect(w.anzahl, 3);
      expect(w.hatNamen, isTrue);
      expect(w.hatPfade, isTrue);
      final nur = Datenschutzwarnung(plugin: 'B', werkzeug: null, funde: pruefung().pruefen('a', ['Erika']));
      expect([nur.hatNamen, nur.hatPfade], [true, false]);
    });

    test('pruefenAsync liefert bei großem Text (>64 KiB) im Isolate dieselben Treffer wie pruefen', () async {
      final p = pruefung();
      final fueller = 'Ohne Treffer &amp; Text f&uuml;r die Aufgabe. ' * 2000;
      final gross = '$fueller Erika in $pfad\\1.pdf $fueller';
      final synchron = p.pruefen('a', [gross]);
      final asynchron = await p.pruefenAsync('a', [gross]);
      expect(asynchron.length, synchron.length);
      expect([for (final f in asynchron) (f.wort, f.pfad)], [for (final f in synchron) (f.wort, f.pfad)]);
    });
  });
}
