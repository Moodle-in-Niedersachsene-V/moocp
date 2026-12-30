import 'dart:io';
import 'package:path/path.dart' as p;
import '../formular_lesen.dart';
import '../formular_transport.dart';
import '../fragen.dart';
import '../fragen_sicherung.dart';
import '../fragen_xml.dart';
import '../kurs.dart';
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';
import '../test.dart';

String kursInhaltText(KursStruktur k, KursAbschnitt a) {
  final inhalt = k.inhalt(a);
  if (inhalt.isEmpty) return 'Der Abschnitt ist leer.';
  final zeilen = inhalt.take(12).map((c) => '${typName(c.modul)} „${c.name}"').join(', ');
  return 'Darin ${inhalt.length} Aktivität(en): $zeilen${inhalt.length > 12 ? ' …' : ''}';
}

// sichtbarkeit_setzen
//
// Neben „sichtbar" und „verborgen" kennt Moodle für Aktivitäten „verfügbar, aber nicht
// auf der Kursseite angezeigt" (visible 1, visibleoncoursepage 0; kurs_uebersicht zeigt es als
// „ohne Link erreichbar"). Dieser Zustand überlebt das Umschalten nicht von selbst
// (beobachtet; nach dem Quelltext von Moodle setzt cm_hide visibleoncoursepage zurück, und
// cm_show setzt es auf 1). Darum merkt sich die App, welche Aktivitäten sie aus diesem Zustand
// verbirgt, und stellt ihn beim Sichtbarmachen mit cm_stealth wieder her; die Antwort sagt
// ausdrücklich, was herauskam, und verified vergleicht mit dem, was gewollt war.
//
// Entschieden:
//   - Beim Verbergen merkt sich die App den Zustand je Aktivität (auch alles, was in einem
//     Abschnitt liegt), nur im Speicher ([MoodleZugang.ohneLinkVorherVerborgen]).
//   - Beim Sichtbarmachen stellt sie ihn wieder her, wenn sie ihn kennt -- die Freigabe nennt
//     es vorher. Ohne Wissen (Neustart, von Hand verborgen) macht sie ganz sichtbar und sagt,
//     dass sie den früheren Zustand nicht kennt. Der Parameter `ohne_link` überstimmt: true
//     setzt den Zustand ausdrücklich (auch ohne Merker), false macht ganz sichtbar.
//   - Eine Aktivität ohne Link auf „sichtbar" zu stellen ist nur mit `ohne_link: false`
//     eine Änderung (cm_show); ohne den Parameter bleibt es bei „schon erreichbar", wie bisher.
//   - Bei einem Abschnitt ist die Aktion section_show; was Moodle dabei mit dem Zustand
//     macht, ist ungemessen. Die App liest zurück und setzt ihn für die gemerkten Aktivitäten
//     mit cm_stealth, wo er fehlt. Dazwischen sind sie für einen Augenblick auf der Kursseite
//     zu sehen; bei einer einzelnen Aktivität gibt es dieses Fenster nicht (cm_stealth geht
//     direkt von verborgen aus).
//   - Geht cm_stealth nicht (Aktion unbekannt, von der Verwaltung ausgeschaltet), bleibt die
//     Aktivität, wie sie ist -- bei einer einzelnen Aktivität wird gar nichts geändert, bei
//     einem Abschnitt ist sie dann ganz sichtbar --, und verified ist false mit dem Grund.

String kursSichtbarText(Sichtbarkeit? s) => switch (s) {
      null => '?',
      Sichtbarkeit.verborgen => 'verborgen',
      Sichtbarkeit.ohneLink => 'VERFÜGBAR OHNE LINK (nicht auf der Kursseite, aber über die Adresse erreichbar)',
      Sichtbarkeit.sichtbar || Sichtbarkeit.eingeschraenkt => 'SICHTBAR',
    };

bool kursAufDerSeite(Sichtbarkeit s) => s == Sichtbarkeit.sichtbar || s == Sichtbarkeit.eingeschraenkt;

/// Der nächste verborgene Abschnitt, in dem [c] liegt (direkt oder über
/// einen Unterabschnitt), oder null, wenn alle umschließenden Abschnitte
/// sichtbar sind.
KursAbschnitt? kursVerborgenerAbschnitt(KursStruktur k, KursAktivitaet c) => k.verborgenerAbschnitt(c);

/// „Abschnitt" oder „Unterabschnitt" mit Titel.
String kursAbschnittText(KursAbschnitt a) => '${a.istUnterabschnitt ? 'Unterabschnitt' : 'Abschnitt'} „${a.titel}"';

/// Was ein verborgener Abschnitt nicht verbirgt (cm_info::is_stealth und
/// calendar/classes/local/event/container.php; gelesen, nicht gemessen).
const folgtHinweis = 'Schon vorher ist sie über ihre Adresse erreichbar, und ihre Termine können im Kalender der '
    'Lernenden stehen.';

/// Alle Namen, ungekürzt: für Freigaben, die etwas sichtbar machen.
String kursAlleNamen(Iterable<KursAktivitaet> l) => l.map((c) => '„${c.name}"').join(', ');

class KursNichtsZuAendern implements Exception {
  const KursNichtsZuAendern(this.antwort);
  final String antwort;
}

Sichtbarkeit kursZielSichtbarkeit(KursAktivitaet c, bool sichtbar, bool? ohneLink, bool gemerkt) {
  if (!sichtbar) return Sichtbarkeit.verborgen;
  if (ohneLink == true) return Sichtbarkeit.ohneLink;
  if (ohneLink == null && gemerkt && c.sichtbarkeit == Sichtbarkeit.verborgen) return Sichtbarkeit.ohneLink;
  return Sichtbarkeit.sichtbar;
}

String kursNamenListe(List<KursAktivitaet> l) =>
    l.take(8).map((c) => '„${c.name}"').join(', ') + (l.length > 8 ? ' und ${l.length - 8} weitere' : '');

/// Dieselben Aktivitäten in derselben Reihenfolge, mit Typ und Name, auch in
/// Unterabschnitten -- und in der Kopie nur neue.
void kursInhaltVergleichen(Probe probe, KursStruktur s, KursAbschnitt a, KursAbschnitt b, Set<int> vorher) {
  final x = s.inhalt(a), y = s.inhalt(b);
  probe.pruefe(x.length == y.length, 'Anzahl der Aktivitäten (Original ${x.length}, Kopie ${y.length})');
  for (var i = 0; i < x.length && i < y.length; i++) {
    probe.pruefe(x[i].modul == y[i].modul && nameNormal(x[i].name) == nameNormal(y[i].name),
        'Aktivität ${i + 1}: ${typName(x[i].modul)} „${x[i].name}", Kopie ${typName(y[i].modul)} „${y[i].name}"');
  }
  final alt = y.where((c) => vorher.contains(c.cmid)).map((c) => c.cmid).toList();
  probe.pruefe(alt.isEmpty, 'in der Kopie nur neue Aktivitäten (schon vorher da: ${alt.join(", ")})');
}

String kursZuordnung(KursStruktur s, KursAbschnitt a, KursAbschnitt b) {
  final x = s.inhalt(a), y = s.inhalt(b);
  if (y.isEmpty) return 'Darin keine Aktivitäten.';
  return [
    'Aktivitäten, Original -> Kopie:',
    for (var i = 0; i < y.length; i++)
      '  ${i < x.length ? x[i].cmid : '?'} -> ${y[i].cmid} ${typName(y[i].modul)} „${y[i].name}"',
  ].join('\n');
}

/// Liest das Formular der Kopie in den Arbeitsordner (zum Weiterarbeiten)
/// und das des Originals in einen Ordner außerhalb -- ein Ordner `cm-<cmid>`
/// im Arbeitsordner kann gerade bearbeitet werden und darf nicht
/// überschrieben werden. Verglichen werden Quelltext der Editorfelder,
/// eingebundene Dateien, Dateibereiche und Einstellungen außer [ohne].
Future<FormularGelesen> kursFormulareVergleichen(MoodleZugang moodle, Probe probe, Formularziel original,
    Formularziel kopie, String arbeitsordner,
    {required Set<String> ohne}) async {
  final tmp = await Directory.systemTemp.createTemp('moocp_');
  try {
    final a = await formularLesen(moodle, original, tmp.path);
    final b = await formularLesen(moodle, kopie, arbeitsordner);
    String text(FormularGelesen g, String feld) => g.felder.where((x) => x.feld == feld).firstOrNull?.html ?? '';
    for (final f in {...a.felder.map((x) => x.feld), ...b.felder.map((x) => x.feld)}) {
      probe.pruefe(normalisiert(text(a, f)) == normalisiert(text(b, f)), 'Quelltext $f');
    }
    for (final n in {...a.dateien.map((d) => d.name), ...b.dateien.map((d) => d.name)}) {
      final x = File(p.join(a.ordner, 'dateien', n)), y = File(p.join(b.ordner, 'dateien', n));
      probe.pruefe(
          x.existsSync() && y.existsSync() && gleicheBytes(x.readAsBytesSync(), y.readAsBytesSync()), 'Datei $n');
    }
    final ba = bereicheIn(a.ordner), bb = bereicheIn(b.ordner);
    for (final feld in {...ba.keys, ...bb.keys}) {
      final da = ba[feld] ?? const <String, List<int>>{}, db = bb[feld] ?? const <String, List<int>>{};
      for (final pfad in {...da.keys, ...db.keys}) {
        probe.pruefe(da[pfad] != null && db[pfad] != null && gleicheBytes(da[pfad]!, db[pfad]!),
            'bereiche/$feld$pfad');
      }
    }
    final eb = {for (final e in b.einstellungen) e.schluessel: e.vergleichswert};
    for (final e in a.einstellungen.where((e) => !ohne.contains(e.schluessel))) {
      if (e.vergleichswert == null) {
        probe.nichtGeprueft.add(e.label);
        continue;
      }
      // Unchecked settings are compared, but their values stay here (E50).
      probe.pruefe(
          eb[e.schluessel] == e.vergleichswert,
          e.ungeprueft
              ? 'Einstellung ${e.label}'
              : 'Einstellung ${e.label} (Original „${e.wert}", Kopie „${eb[e.schluessel] ?? "fehlt"}")');
    }
    return b;
  } finally {
    try {
      await tmp.delete(recursive: true);
    } on FileSystemException {
      // Bleibt im temporären Ordner des Systems liegen; kein Grund abzubrechen.
    }
  }
}

// loeschen

/// Die Sicherungen der Fragensammlungen, die ein Löschen mitnimmt (E9, E20): Wer eine Sammlung löscht,
/// löscht alle ihre Fragen, also gilt dasselbe wie bei fragen_loeschen -- Freigabe auf jeder Stufe mit einem
/// Haken je Kategorie, vorher eine XML-Sicherung in den dauerhaften Ordner. Auch eine Sammlung in einem
/// Abschnitt, der gelöscht wird, zählt dazu.
class KursSicherungen {
  KursSicherungen._(this._sammlungen);
  final List<_GesicherteSammlung> _sammlungen;

  bool get leer => _sammlungen.isEmpty;

  /// Liest die Tests des Kurses und sichert jede Sammlung; scheitert etwas, bleiben die Dateien nicht liegen.
  static Future<KursSicherungen> anlegen(
      MoodleZugang moodle, String ordner, KursStruktur kurs, List<(int, String)> sammlungen) async {
    final s = KursSicherungen._([]);
    try {
      final tests = sammlungen.isEmpty ? const <int, List<_TestNutzung>>{} : await _testsLesen(moodle, kurs, {for (final (c, _) in sammlungen) c});
      for (final (cmid, name) in sammlungen) {
        late final List<SammlungsKategorie> stand;
        try {
          stand = await sammlungExportieren(moodle, cmid);
        } on MoodleFehler catch (e) {
          throw MoodleFehler('Abgebrochen, nichts gelöscht: Die Fragen der Sammlung „$name" (cmid $cmid) lassen sich '
              'nicht sichern (${e.meldung}). Ohne Sicherung löscht die App nicht.');
        }
        final datei = await sammlungSichern(ordner, cmid, [for (final k in stand) (pfad: k.pfad, xml: k.xml)]);
        s._sammlungen.add(_GesicherteSammlung(cmid, name, stand, datei, tests[cmid] ?? const []));
      }
    } catch (_) {
      s.verwerfen();
      rethrow;
    }
    return s;
  }

  void verwerfen() {
    for (final x in _sammlungen) {
      final d = File(x.datei);
      if (d.existsSync()) d.deleteSync();
    }
  }

  bool get _testsBetroffen => _sammlungen.any((x) => x.tests.isNotEmpty);

  /// Die Tests, die Plätze aus einer der Sammlungen haben, für Freigabe und Antwort.
  List<String> get _testZeilen => [
        for (final x in _sammlungen)
          for (final t in x.tests)
            'Test „${t.name}" (cmid ${t.cmid}): ${t.plaetze} ${t.plaetze == 1 ? 'Platz' : 'Plätze'} aus der Sammlung '
                '„${x.name}"${t.unbekannt == 0 ? '' : ' und ${t.unbekannt} mit nicht lesbarer Herkunft'}',
      ];

  static const _verborgenHinweis =
      'Fragen, die in diesen Tests benutzt werden, können verborgen sein: Sie sind in den Zahlen oben nicht '
      'mitgezählt und nicht in der Sicherung. Moodle behält sie aber: Nach kurzer Zeit verschiebt es sie in eine '
      'geteilte Fragensammlung des Kurses („System geteilte Fragensammlung“ oder ähnlich), und die Tests benutzen '
      'sie von dort weiter. Fragen, die in keinem Test stecken, werden mit der Sammlung gelöscht. '
      'Tests in anderen Kursen sieht moocp nicht.';

  /// Die Zeilen der Freigabe zu den Sicherungen.
  List<String> get punkte => [
        for (final x in _sammlungen) ...[
          'Fragensammlung „${x.name}" (cmid ${x.cmid}) mit ${x.stand.length} Kategorie(n) und '
              '${x.stand.fold<int>(0, (a, k) => a + k.kat.anzahl)} Frage(n); vorher gesichert als XML: ${x.datei} -- '
              'gesichert ist die aktuelle Version jeder Frage, nicht ihr Verlauf. Die gesicherten Fragen lassen sich '
              'mit fragen_importieren wieder einspielen.',
          if (x.stand.any((k) => k.exportiert < k.kat.anzahl))
            'Die Kategorieliste nennt mehr Fragen, als die Sicherung enthält: ${[
              for (final k in x.stand)
                if (k.exportiert < k.kat.anzahl) '„${k.pfad.join(' / ')}" (${k.exportiert} von ${k.kat.anzahl})'
            ].join(', ')}.',
        ],
        if (_testsBetroffen) ...[..._testZeilen, _verborgenHinweis] else 'Verborgene Fragen stehen in keiner Sicherung.',
      ];

  /// Die Namen aller Fragen, die mit den Sammlungen gelöscht werden (Testziel);
  /// leer, wo die Sicherung nicht alle Fragen enthält, und damit nie eine
  /// eigene Probe.
  List<String> get fragenNamen => [
        for (final x in _sammlungen)
          for (final k in x.stand) ...[
            if (k.xml != null) for (final f in fragenAusXml(k.xml!)) f.name,
            if (k.exportiert < k.kat.anzahl) '',
          ],
      ];

  /// Ein Haken je Kategorie; eine Sammlung ohne Kategorie hakt die Sammlung selbst ab.
  List<String> get abhaken => [
        for (final x in _sammlungen)
          if (x.stand.isEmpty)
            'Ich habe geprüft: Die Fragensammlung „${x.name}" (cmid ${x.cmid}) wird endgültig gelöscht.'
          else
            for (final k in x.stand)
              'Ich habe geprüft: Kategorie „${k.pfad.join(' / ')}" (${k.kat.anzahl} ${k.kat.anzahl == 1 ? 'Frage' : 'Fragen'}) '
                  'der Fragensammlung „${x.name}" (cmid ${x.cmid}) wird mit allen Fragen darin endgültig gelöscht.',
      ];

  /// Lesen wie vor der Freigabe: Was jetzt in den Sammlungen steht, muss das Gesicherte und Freigegebene sein (A3).
  Future<void> nachpruefen(MoodleZugang moodle) async {
    for (final x in _sammlungen) {
      final String jetzt;
      try {
        jetzt = _stand(await sammlungExportieren(moodle, x.cmid));
      } on MoodleFehler catch (e) {
        throw MoodleFehler('Abgebrochen, nichts gelöscht: Seit der Freigabe lässt sich Sammlung „${x.name}" nicht mehr '
            'lesen (${e.meldung}). Neu lesen und neu freigeben lassen.');
      }
      if (jetzt != _stand(x.stand)) {
        throw MoodleFehler('Abgebrochen, nichts gelöscht: Seit der Freigabe hat sich in der Fragensammlung „${x.name}" '
            '(cmid ${x.cmid}) etwas geändert (Kategorien oder Fragen). Neu lesen und neu freigeben lassen.');
      }
    }
  }

  static String _stand(List<SammlungsKategorie> s) => [for (final k in s) '${k.kat.wert}|${k.pfad.join('/')}|${k.kat.anzahl}|${k.xml}'].join('\n');

  /// Der Satz für die Antwort, der die Sicherung und die betroffenen Tests nennt.
  String get antwort => [
        for (final x in _sammlungen) 'Sicherung der Fragen von „${x.name}" (cmid ${x.cmid}), vor dem Löschen angelegt: ${x.datei}',
        if (_testsBetroffen) ...[..._testZeilen, _verborgenHinweis] else 'Verborgene Fragen stehen in keiner Sicherung.',
      ].join('\n');
}

/// Ein Test des Kurses mit Plätzen aus einer Sammlung: [plaetze] mit dieser Sammlung als Herkunft (feste und
/// Zufallsplätze), [unbekannt] Plätze, deren Herkunft Moodle ohne Link nennt (dann nicht lesbar).
typedef _TestNutzung = ({int cmid, String name, int plaetze, int unbekannt});

/// Liest jeden Test des Kurses (die Zusammenstellungsseite, wie test_lesen) und sammelt je Sammlung die Tests, die
/// Plätze aus ihr haben. Verborgene Fragen zählt Moodles Kategorieliste nicht (auf Moodle 5.1 gemessen), und der
/// Export liefert sie nicht: Die Plätze sind der einzige Hinweis, dass eine Sammlung solche Fragen haben kann.
/// Beim Löschen der Sammlung zerstört Moodle sie nicht: Das Löschen der Aktivität läuft im Hintergrund (gleich
/// danach zeigt der Platz im Test noch auf die alte cmid), und nach einigen Minuten liegt die benutzte Frage in
/// einer neu angelegten geteilten Fragensammlung des Kurses („System geteilte Fragensammlung“), die der Platz
/// weiter benutzt (auf Moodle 5.1 gemessen); nicht benutzte Fragen werden mit der Sammlung gelöscht.
/// Tests anderer Kurse sind für moocp nicht sichtbar. Lässt sich ein Test nicht lesen, bricht das Löschen ab.
Future<Map<int, List<_TestNutzung>>> _testsLesen(MoodleZugang moodle, KursStruktur kurs, Set<int> sammlungen) async {
  final aus = <int, List<_TestNutzung>>{};
  for (final c in kurs.nachCmid.values.where((c) => c.modul == 'quiz')) {
    final TestAufbau t;
    try {
      t = await testLesen(moodle, c.cmid);
    } on SchutzPruefung {
      rethrow;
    } on SitzungAbgelaufen {
      rethrow;
    } on MoodleFehler catch (e) {
      throw MoodleFehler('Abgebrochen, nichts gelöscht: Der Test „${c.name}" (cmid ${c.cmid}) lässt sich nicht lesen '
          '(${e.meldung}). Ohne zu wissen, welche Tests Fragen aus der Sammlung benutzen, löscht die App nicht.');
    }
    final unbekannt = t.plaetze.where((p) => p.bankOhneLink).length;
    for (final bank in sammlungen) {
      final n = t.plaetze.where((p) => (p.zufall ? p.zufallBankCmid : p.bankCmid) == bank).length;
      if (n > 0 || unbekannt > 0) aus.putIfAbsent(bank, () => []).add((cmid: c.cmid, name: c.name, plaetze: n, unbekannt: unbekannt));
    }
  }
  return aus;
}

class _GesicherteSammlung {
  _GesicherteSammlung(this.cmid, this.name, this.stand, this.datei, this.tests);
  final int cmid;
  final String name;
  final List<SammlungsKategorie> stand;
  final String datei;
  final List<_TestNutzung> tests;
}

/// Die Fragensammlungen, die im Abschnitt [a] stehen, auch in seinen Unterabschnitten. UNGEMESSEN: ob die
/// Kursstruktur eine Fragensammlung je in einem Abschnitt zeigt (Moodle 5 führt sie auf einer eigenen Seite);
/// der Weg gilt vorsorglich.
List<(int, String)> kursSammlungenIn(KursStruktur k, KursAbschnitt a) =>
    // `inhalt` geht schon durch die Unterabschnitte; jede Sammlung nur einmal.
    {for (final c in k.inhalt(a)) if (c.modul == 'qbank') c.cmid: c.name}.entries.map((e) => (e.key, e.value)).toList();
