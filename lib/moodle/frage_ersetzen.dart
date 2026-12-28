// frage_ersetzen: eine Frage durch eine neu importierte ersetzen, in den
// genannten Tests an derselben Stelle, mit einer Freigabe.
//
// Gebraucht, wo das Formular der Frage nicht reicht: Aufbau geändert
// (weitere Antwort, Knoten, Eingabe), STACK-Testfälle geändert, oder das
// Formular wird abgewiesen (Schutzdienst vor der Instanz, Programmcode als
// Text). Sonst ist aendern der bessere Weg: neue Version, Tests folgen von
// selbst, Versuche bleiben bei ihrer Version.
//
// Reihenfolge so, dass bis zum Löschen nichts verloren geht: erst prüfen
// (Namen, Plätze, XML, Sachnummern), dann Freigabe, dann importieren und die
// Nachweise laufen lassen (STACK-Fragetests, CodeRunner-Musterlösung) --
// scheitert einer, kommt die neue Frage in keinen Test. Dann je Test der
// Platztausch (platzErsetzen, test.dart), dann erst das Löschen der alten
// Frage. Moodle hält Sachnummern eindeutig je Kategorie; trägt die neue
// Frage die der alten, wird sie ohne importiert und nach dem Löschen über
// das Formular gesetzt. Hält ein Schutzdienst dieses Formular an, bleibt die
// neue Frage ohne Sachnummer -- die Antwort sagt es.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../freigabe.dart';
import 'formular.dart';
import 'fragen.dart';
import 'fragen_sicherung.dart';
import 'codeausnahme.dart';
import 'elemente.dart' show elementKopfFuer;
import 'fragen_xml.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'rundlaufprobe.dart';
import 'test.dart';
import 'schreibdatensatz.dart';
import 'schreiben.dart';
import 'formular_transport.dart';

/// Leert die Sachnummer [idnummer] in den Fragen des XML (nicht in
/// Kategorien, die eine eigene tragen können).
String ohneSachnummer(String xml, String idnummer) {
  final doc = XmlDocument.parse(xml);
  for (final q in doc.rootElement.findElements('question')) {
    if (q.getAttribute('type') == 'category') continue;
    final e = q.getElement('idnumber');
    if (e != null && e.innerText.trim() == idnummer) e.innerText = '';
  }
  return doc.toXmlString();
}

Future<String> frageErsetzen(
  MoodleZugang moodle,
  Freigaben freigaben,
  String arbeitsordner, {
  required int sammlung,
  required String kategorie,
  required int frage,
  required String name,
  required String datei,
  required List<(int, String)> tests,
  required bool loeschen,
  required Future<String> Function(int frage) stackTesten,
  required String sicherungsOrdner,
}) async {
  // --- Prüfen; nichts wird geschrieben -----------------------------------
  if (tests.isEmpty) {
    throw MoodleFehler('tests: mindestens ein Test, in dem die Frage ersetzt wird. Nur importieren und löschen '
        'geht mit fragen_importieren und fragen_loeschen.');
  }
  if ({for (final (c, _) in tests) c}.length != tests.length) throw MoodleFehler('Ein Test ist doppelt genannt.');
  for (final cmid in [sammlung, for (final (c, _) in tests) c]) {
    final record = Schreibdatensatz(moodle, Formularziel.inhalt(cmid));
    if (record.offen) return record.blockedNotice;
  }
  final altGeprueft = (await loeschenPruefen(moodle, sammlung, [(frage, name)])).single;
  final alt = altGeprueft.frage;

  final pfad = imArbeitsordner(datei, arbeitsordner);
  if (!File(pfad).existsSync()) throw MoodleFehler('Datei $pfad gibt es nicht.');
  final geprueft = fragenXmlPruefen(await File(pfad).readAsString(encoding: utf8),
      dateiordner: p.join(p.dirname(pfad), 'dateien'), kopf: elementKopfFuer(moodle));
  await codeSchranke(geprueft.code, fragenCodeMeldung);
  var (xml, neu) = (geprueft.xml, geprueft.fragen);
  if (neu.length != 1) {
    throw MoodleFehler('Die Datei enthält ${neu.length} Fragen; zum Ersetzen genau eine.');
  }
  final ersatz = neu.single;

  final kats = await kategorienLesen(moodle, sammlung);
  final k = kategorieWaehlen(kats, kategorie);
  final inKategorie = fragenAusXml(await exportieren(moodle, sammlung, k));
  if (!inKategorie.any((f) => f.id == alt.id)) {
    throw MoodleFehler('Abgebrochen, nichts geändert: Frage ${alt.id} „${alt.name}" steht nicht in Kategorie '
        '„${k.name}". Die neue Frage kommt in die Kategorie der alten (fragen_lesen nennt sie).');
  }
  // Sachnummer: Trägt die neue die der alten, kommt sie nach dem Löschen.
  // Gehört sie einer anderen Frage der Kategorie, verwürfe Moodle sie still.
  final idn = ersatz.idnummer;
  final nachher = idn != null && idn == alt.idnummer;
  if (idn != null && !nachher) {
    final belegt = inKategorie.where((f) => f.idnummer == idn).toList();
    if (belegt.isNotEmpty) {
      throw MoodleFehler('Abgebrochen, nichts geändert: Die Sachnummer $idn trägt in „${k.name}" schon '
          '„${belegt.first.name}" (${belegt.first.id}).');
    }
  }
  if (nachher) xml = ohneSachnummer(xml, idn);

  final plaene = <(TestAufbau, KursAktivitaet, List<Platz>)>[];
  for (final (cmid, testname) in tests) {
    final (t, c) = await testMitNamen(moodle, cmid, testname);
    final plaetze = t.plaetze.where((x) => x.frage == alt.id).toList();
    if (plaetze.isEmpty) {
      throw MoodleFehler('Abgebrochen, nichts geändert: Frage ${alt.id} steht nicht in Test „${c.name}" '
          '(cmid $cmid). Plätze und questionids zeigt test_lesen.');
    }
    plaene.add((t, c, plaetze));
  }

  // Moodle blocks slot changes once a quiz has attempts (#607, #745). Reject
  // before backup, approval, and import so no orphaned question or E37 lock
  // is created.
  final withAttempts = [for (final (t, c, _) in plaene) if (t.hatVersuche) '„${c.name}" (cmid ${t.cmid})'];
  if (withAttempts.isNotEmpty) {
    final target = withAttempts.length == 1 ? 'Test ${withAttempts.single}' : 'den Tests ${withAttempts.join(', ')}';
    throw MoodleFehler('Abgebrochen, nichts geändert: Zu $target gibt es bereits Versuche: '
        'Moodle lässt keinen Fragentausch mehr zu (bei demselben Fragetyp stattdessen eine neue Fragenversion über '
        'fragen_version_importieren oder aendern anlegen).');
  }

  // Löscht der Aufruf die alte Frage, gilt dieselbe Regel wie bei fragen_loeschen (E20): Die
  // Sicherung der alten Frage liegt vor der Freigabe da, und die Freigabe fragt auf jeder Stufe.
  final sicherung =
      loeschen ? await fragenSichern(sicherungsOrdner, sammlung, [(id: alt.id!, xml: altGeprueft.xml)]) : null;
  void verwerfen() {
    if (sicherung != null && File(sicherung).existsSync()) File(sicherung).deleteSync();
  }

  // --- Freigabe ----------------------------------------------------------
  final bool ja;
  try {
    ja = await freigaben.anfragen(FreigabeAnfrage(
    testziel: Testziel(cmids: [sammlung, for (final (t, _, _) in plaene) t.cmid], loescht: [if (loeschen) alt.name]),
    titel: 'Frage ersetzen?',
    punkte: [
      'Fragensammlung cmid $sammlung, Kategorie „${k.name}"',
      'Alt: „${alt.name}" (${alt.typ}, questionid ${alt.id}${alt.idnummer == null ? '' : ', ${alt.idnummer}'})',
      'Neu aus ${p.basename(pfad)}: „${ersatz.name}" (${ersatz.typ}${idn == null ? '' : ', $idn'})',
      for (final (t, c, plaetze) in plaene)
        for (final x in plaetze)
          'Test „${c.name}" (cmid ${t.cmid}${t.kurs == null ? '' : ', ${await kursBezeichnung(moodle, t.kurs!)}'}): '
              'Platz ${t.plaetze.indexOf(x) + 1}, Seite ${x.seite ?? '?'}, ${_p(x.punkte)} Punkte -- die neue Frage an '
              'dieselbe Stelle mit denselben Punkten',
      loeschen
          ? 'Danach die alte Frage endgültig löschen, mit allen Versionen. Steckt sie noch in einem anderen Test, '
              'verbirgt Moodle sie nur. Vorher gesichert als XML: $sicherung -- gesichert ist die aktuelle '
              'Version, nicht ihr Verlauf.'
          : 'Die alte Frage bleibt in der Sammlung.',
      if (nachher)
        loeschen
            ? 'Die Sachnummer $idn geht nach dem Löschen an die neue Frage.'
            : 'Die Sachnummer $idn bleibt bei der alten Frage; die neue kommt ohne.',
    ],
    vergleich: const [],
    knopf: 'Ersetzen',
    ohneEntscheidung: 'wird nichts geändert',
    ab: loeschen ? Bestaetigungen.keine : Bestaetigungen.mittel,
    abhaken: [
      if (loeschen)
        'Ich habe geprüft: „${alt.name}" (${alt.typ}, questionid ${alt.id}) wird mit allen Versionen endgültig '
            'gelöscht; gesichert ist nur ihre aktuelle Version.',
    ],
  ));
  } catch (_) {
    verwerfen();
    rethrow;
  }
  if (!ja) verwerfen();
  if (!ja) return 'Nicht ersetzt: in der App abgelehnt oder nicht rechtzeitig freigegeben. Nichts geändert.';
  // Die Sicherung gehört zu einem Löschen: Kommt der Aufruf nicht bis dahin (Abbruch nach dem
  // Import, fehlgeschlagener Nachweis, geänderte alte Frage), bleibt keine Datei einer Frage
  // liegen, die nicht gelöscht wurde -- wie bei fragen_loeschen.
  var loeschenVersucht = false;
  try {

    for (final (t, c, _) in plaene) {
      final (fresh, activity) = await testMitNamen(moodle, t.cmid, c.name);
      if (!schreibStandGleich(testFreigabeStand(t, c), testFreigabeStand(fresh, activity))) {
        throw MoodleFehler('Seit der Freigabe hat sich Test „${c.name}“ geändert. Nichts geändert.');
      }
      final record = Schreibdatensatz(moodle, Formularziel.inhalt(t.cmid));
      if (record.offen) return record.blockedNotice;
    }

    // --- Ausführen ---------------------------------------------------------
    final b = StringBuffer();
    final i = await importAusfuehren(moodle, sammlung, k, p.basename(pfad), xml, 1,
        vorherIds: {for (final f in inKategorie) f.id});
    b.write(i.text);
    if (i.abgelehnt) return '$b\nNichts geändert: Tests und alte Frage unverändert.';
    if (i.beendet) return '$b\nAbgebrochen beim Import: Tests und alte Frage unverändert.';
    if (!i.ok || i.neu.length != 1 || i.neu.single.id == null) {
      return '${b}Abgebrochen nach dem Import: Tests und alte Frage unverändert. verified: false';
    }
    final n = await importNachweise(moodle, sammlung, i.neu, stackTesten);
    b.write(n.text);
    if (!n.ok) {
      return '$b\nAbgebrochen: Ein Nachweis ist nicht bestanden, deshalb steht die neue Frage in keinem Test. '
          'Tests und alte Frage unverändert; die neue (${i.neu.single.id}) liegt in „${k.name}". Sie mit '
          'fragen_loeschen entfernen, die Datei nachbessern und frage_ersetzen erneut aufrufen -- ein neuer Aufruf '
          'importiert neu. verified: false';
    }
    // Rundlaufprobe (E38): Besteht die neue Frage sie nicht, wird sie wieder
    // gelöscht, bevor sie in einen Test kommt.
    final probe = await importProben(moodle, arbeitsordner, sammlung, i, n.neueIds, i.xml);
    b.write(probe.text);
    if (!probe.ok || !probe.verified) {
      return '$b\nAbgebrochen: Die Rundlaufprobe der neuen Frage ist nicht vollständig bestanden, deshalb steht sie in keinem Test. '
          'Tests und alte Frage unverändert. verified: false';
    }
    var neueId = n.neueIds[i.neu.single.id] ?? i.neu.single.id!;

    // Was vom Auftrag abweicht; die Plätze stimmen hier schon alle.
    final abweichend = <String>[];
    b.writeln('\nPlätze:');
    for (final (t0, c, plaetze) in plaene) {
      var t = t0;
      final deviations = <String>[];
      final Schreibergebnis result;
      try {
        result = await schreibvorgangNachFreigabe(
          moodle,
          Schreibauftrag<(TestAufbau, KursAktivitaet)>(
            ziel: Formularziel.inhalt(t0.cmid),
            name: NameGeprueft(genannt: c.name, inMoodle: (s) => s.$2.name, was: 'cmid ${t0.cmid}'),
            lesen: () => testMitNamen(moodle, t0.cmid, c.name),
            stand: (s) => testFreigabeStand(s.$1, s.$2),
            zielstand: (_) => {'frage': '$neueId'},
            anfrage: (_) async => throw StateError('Already approved'),
            aktionen: (s) {
              t = s.$1;
              return [for (final x in plaetze) (() {
                late Schreibaktion action;
                action = Schreibaktion('Platz ${x.slotid} ersetzen', () async {
                  if (deviations.isNotEmpty) throw MoodleFehler('Der vorherige Platz wurde nicht wie geplant ersetzt.');
                  if (t.hatVersuche) {
                    throw MoodleFehler(
                      'Abgebrochen: Zu Test „${c.name}" gibt es Versuche: Moodle lässt keinen Fragentausch mehr zu.',
                    );
                  }
                  final key = await moodle.sesskey();
                  return () async {
                    final (next, line, ok) = await platzErsetzen(moodle, t, x, neueId,
                        sesskey: key, teilweise: () => action.teilweise = true);
                    t = next;
                    b.writeln('  Test „${c.name}": $line');
                    if (!ok) deviations.add(line);
                  };
                });
                return action;
              })()];
            },
            pruefen: (_) async {
              t = await testLesen(moodle, t0.cmid);
              return Rueckprobe(abweichungen: deviations);
            },
            meldung: (_, _) => 'Test „${c.name}“ zurückgelesen.',
          ),
          freigegeben: testFreigabeStand(t0, c),
        );
      } on MoodleFehler catch (error) {
        final detail = error is SchreibfehlerMitBericht ? (error as SchreibfehlerMitBericht).bericht.text : error.meldung;
        return '$b\nTest „${c.name}“: $detail '
            'Weitere Plätze und die alte Frage bleiben unverändert. verified: false';
      }
      if (!result.verified) {
        return '$b\n${result.text}\nAbgebrochen: Weitere Plätze und die alte Frage bleiben unverändert. verified: false';
      }
      final f = t.befunde();
      if (f.isNotEmpty) b.writeln('  Befunde zu „${c.name}": ${f.join(' ')}');
    }

    var weg = false;
    if (loeschen) {
      // Seit der Freigabe kann viel Zeit vergangen sein (Import, Nachweise, Tausch): Gelöscht wird
      // nur, was noch genau das Gesicherte ist (A3), sonst bleibt die alte Frage stehen.
      String? aenderung;
      try {
        final frisch = (await loeschenPruefen(moodle, sammlung, [(alt.id!, alt.name)])).single;
        if (frisch.xml != altGeprueft.xml) aenderung = 'sie ist nicht mehr, wie sie gesichert wurde';
      } on MoodleFehler catch (e) {
        aenderung = e.meldung;
      }
      if (aenderung != null) {
        abweichend.add('alte Frage nicht gelöscht');
        b.writeln('\nAlte Frage: NICHT gelöscht, weil sich seit der Freigabe etwas geändert hat ($aenderung). Sie bleibt '
            'in der Sammlung; mit fragen_lesen neu ansehen und bei Bedarf mit fragen_loeschen entfernen.');
      } else {
        loeschenVersucht = true;
        final (zeilen, alleWeg) = await loeschenOhneFreigabe(moodle, arbeitsordner, sammlung, [alt]);
        weg = alleWeg;
        if (!alleWeg) abweichend.add('alte Frage nicht gelöscht');
        b.writeln('\nAlte Frage:\n$zeilen'.trimRight());
      }
    }

    if (nachher) {
      if (!weg) {
        b.writeln('\nSachnummer $idn: bleibt bei der alten Frage, die neue ($neueId) hat keine.');
      } else {
        try {
          final f = await formularHolen(moodle, '/question/bank/editquestion/question.php?cmid=$sammlung&id=$neueId');
          if (wertIn(f.felder, 'idnumber') == null) throw MoodleFehler('Das Formular hat kein Feld idnumber.');
          setze(f.felder, 'idnumber', idn);
          await absenden(moodle, f, knoepfe: const ['submitbutton']);
          // Speichern legt eine neue Version an; die Sachnummer findet sie.
          final mit = fragenAusXml(await exportieren(moodle, sammlung, k)).where((x) => x.idnummer == idn).toList();
          final gesetzt = mit.length == 1;
          if (gesetzt) neueId = mit.single.id ?? neueId;
          if (!gesetzt) abweichend.add('Sachnummer nicht gesetzt');
          b.writeln('\nSachnummer $idn an die neue Frage: ${gesetzt ? 'gesetzt (neue Version $neueId)' : 'NICHT gefunden'}');
        } on MoodleFehler catch (x) {
          abweichend.add('Sachnummer nicht gesetzt');
          b.writeln('\nSachnummer $idn NICHT gesetzt: ${x.meldung}. Die neue Frage ($neueId) ist sonst fertig und '
              'steht in den Tests; die Sachnummer setzt die Lehrkraft im Formular der Frage.');
        }
      }
    }
    b.writeln('\nNeue Frage: questionid $neueId, in allen genannten Tests an der Stelle der alten. '
        '${abweichend.isEmpty ? '' : 'Abweichend vom Auftrag: ${abweichend.join('; ')}. '}verified: ${abweichend.isEmpty}');
    return b.toString();
  } finally {
    if (!loeschenVersucht) verwerfen();
  }
}

String _p(double? x) => x == null ? '?' : (x == x.roundToDouble() ? x.toInt().toString() : x.toString());
