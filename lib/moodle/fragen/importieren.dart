import 'dart:convert';
import 'dart:io';
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import '../fragen.dart';
import '../../freigabe.dart';
import '../formular.dart';
import '../codeausnahme.dart';
import '../elemente.dart' show elementKopfFuer;
import '../fragen_xml.dart';
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';
import '../schreiben.dart';
import '../formular_transport.dart';
import 'lesen.dart';

/// Ergebnis eines Imports, für die Nachweise danach (STACK, CodeRunner).
class Importiert {
  Importiert(this.text, this.neu, this.ok, this.xml, {this.beendet = false, this.abgelehnt = false});
  final String text;
  final List<FrageKurz> neu;
  final bool ok;

  /// Das geprüfte XML, das hochgeladen wurde (Eingabe der Rundlaufprobe).
  final String xml;

  /// true, wenn der Schreibvorgang schon die fertige Antwort liefert (etwa bei
  /// Ablehnung, offener Sperre, Ablehnung durch Moodle oder unklarem Ausgang)
  /// und keine Nachweise oder Rundlaufproben folgen.
  final bool beendet;

  /// true, wenn feststeht, dass Moodle nichts gespeichert hat (abgelehnt, keine Sperre).
  final bool abgelehnt;
}

Future<Importiert> fragenImportieren(MoodleZugang moodle, Freigaben freigaben, String arbeitsordner,
    {required int sammlung, required String kategorie, required String datei}) async {
  final pfad = imArbeitsordner(datei, arbeitsordner);
  final f0 = File(pfad);
  if (!f0.existsSync()) throw MoodleFehler('Datei $pfad gibt es nicht.');
  final geprueft = fragenXmlPruefen(await f0.readAsString(encoding: utf8),
      dateiordner: p.join(p.dirname(pfad), 'dateien'), kopf: elementKopfFuer(moodle));
  await codeSchranke(geprueft.code, fragenCodeMeldung);
  final (xml, fragen) = (geprueft.xml, geprueft.fragen);

  return _importVorgang(
    moodle,
    sammlung: sammlung,
    kategorie: kategorie,
    dateiname: p.basename(pfad),
    xml: xml,
    erwartet: fragen.length,
    // Eine Freigabe für die ganze Datei, nicht je Frage: Der Import ist ein
    // Vorgang, und er bricht beim ersten Fehler als Ganzes ab. Erst bei
    // Bestätigungen „alle" -- Lernende sehen eine Frage erst in einem Test.
    anfrage: (k) async => FreigabeAnfrage(
      testziel: Testziel(cmids: [sammlung]),
      titel: '${fragen.length} Frage(n) anlegen?',
      punkte: [
        'In Kategorie „${k.name}" der Fragensammlung cmid $sammlung',
        'Aus ${p.basename(pfad)}; die Fragen sind neu, vorhandene werden nicht ersetzt.',
        for (final f in fragen.take(20)) '${f.typ}: „${f.name}"',
        if (fragen.length > 20) '… und ${fragen.length - 20} weitere',
        'Lernende sehen eine Frage erst, wenn sie in einem Test steht.',
      ],
      vergleich: const [],
      knopf: 'Anlegen',
      ohneEntscheidung: 'wird nichts angelegt',
      ab: Bestaetigungen.alle,
    ),
    ausfuehren: (auftrag) => schreibvorgang(moodle, freigaben, auftrag),
  );
}

/// Der Import nach Freigabe durch den Aufrufer (frage_ersetzen), über denselben
/// E37-Weg wie fragen_importieren. [k] und [vorherIds] sind der Stand der
/// Kategorie, auf dem die Freigabe eingeholt wurde.
Future<Importiert> importAusfuehren(MoodleZugang moodle, int sammlung, Kategorie k, String dateiname, String xml,
    int erwartet, {required Set<int?> vorherIds}) {
  return _importVorgang(
    moodle,
    sammlung: sammlung,
    kategorie: k.wert,
    dateiname: dateiname,
    xml: xml,
    erwartet: erwartet,
    anfrage: (_) async => throw StateError('Already approved'),
    ausfuehren: (auftrag) =>
        schreibvorgangNachFreigabe(moodle, auftrag, freigegeben: auftrag.stand((k: k, vorherIds: vorherIds))),
  );
}

typedef _ImportStand = ({Kategorie k, Set<int?> vorherIds});

/// Der Schreibvorgang des Imports (E37): hochladen, absenden, nachzählen.
Future<Importiert> _importVorgang(
  MoodleZugang moodle, {
  required int sammlung,
  required String kategorie,
  required String dateiname,
  required String xml,
  required int erwartet,
  required Future<FreigabeAnfrage> Function(Kategorie k) anfrage,
  required Future<Schreibergebnis> Function(Schreibauftrag<_ImportStand> auftrag) ausfuehren,
}) async {
  Object? sendeFehler;
  var probleme = '';
  var neu = <FrageKurz>[];
  Kategorie? zielKategorie;

  final ergebnis = await ausfuehren(
    Schreibauftrag<_ImportStand>(
      ziel: Formularziel.inhalt(sammlung),
      name: const OhneNamenspruefung('Neue Fragen werden erst angelegt.'),
      lesen: () async {
        final kats = await kategorienLesen(moodle, sammlung);
        final k = kategorieWaehlen(kats, kategorie);
        final vorherIds = k.anzahl == 0 ? <int?>{} : {for (final f in fragenAusXml(await exportieren(moodle, sammlung, k))) f.id};
        return (k: k, vorherIds: vorherIds);
      },
      stand: (s) => {
        'kategorie': '${s.k.wert}|${s.k.name}|${s.k.anzahl}',
        'fragen': (s.vorherIds.whereType<int>().toList()..sort()).join(','),
      },
      zielstand: (s) => {
        'kategorie': s.k.wert,
        'datei': dateiname,
        'xml': xml,
      },
      anfrage: (s) => anfrage(s.k),
      aktionen: (s) => [
        Schreibaktion('$erwartet Frage(n) in Kategorie „${s.k.name}" importieren', () async {
          Future<Formular> vorbereiten() async {
            final f = await formularHolen(moodle, '/question/bank/importquestions/import.php?cmid=$sammlung');
            final itemid = wertIn(f.felder, 'newfile');
            if (itemid == null) throw MoodleFehler('Im Importformular fehlt der Entwurfsbereich (newfile).');
            await hochladen(moodle, f, itemid, '/', dateiname, utf8.encode(xml));
            setze(f.felder, 'format', 'xml');
            setze(f.felder, 'category', s.k.wert);
            // Kategorie aus dem Formular, nicht aus der Datei; bei unpassenden
            // Punkten abbrechen statt runden; beim ersten Fehler aufhören.
            setze(f.felder, 'catfromfile', '0');
            setze(f.felder, 'contextfromfile', '0');
            setze(f.felder, 'matchgrades', 'error');
            setze(f.felder, 'stoponerror', '1');
            return f;
          }

          Future<void> absenden(Formular f) async {
            final a = await moodle.senden(f.aktion, [...f.felder, const MapEntry('submitbutton', '1')]);
            if (a.status == HttpStatus.forbidden) {
              throw FormularAbgelehnt(formularAbgelehnt(a.status, const []));
            }
            if (a.status >= 500) {
              throw MoodleFehler('Moodle antwortete beim Import mit HTTP ${a.status}.');
            }
            final d = html_parser.parse(a.text);
            probleme = d
                .querySelectorAll('.alert-danger, .notifyproblem, .errorbox, .error')
                .map((e) => e.text.replaceAll(RegExp(r'\s+'), ' ').trim())
                .where((t) => t.isNotEmpty)
                .join(' | ');
            if (probleme.isNotEmpty && d.querySelector('form.mform') != null) {
              throw FormularAbgelehnt('Moodle hat das Importformular nicht angenommen: $probleme');
            }
          }

          // Einmal von vorn wie vor E37: Eine abgelaufene Sitzung heißt, dass
          // nichts ankam (E7).
          Formular f;
          try {
            f = await vorbereiten();
          } on SitzungAbgelaufen {
            f = await vorbereiten();
          }
          return () async {
            try {
              try {
                await absenden(f);
              } on SitzungAbgelaufen catch (abgelaufen, stack) {
                // Scheitert schon das erneute Holen, kam nachweislich nichts an:
                // die Sitzungsmeldung weiterreichen, keine Sperre.
                try {
                  f = await vorbereiten();
                } catch (_) {
                  Error.throwWithStackTrace(abgelaufen, stack);
                }
                await absenden(f);
              }
            } catch (x) {
              sendeFehler = x;
              rethrow;
            }
          };
        }),
      ],
      pruefen: (s) async {
        zielKategorie = s.k;
        // Bei Ablehnung oder E34-Fehler steht fest, dass nichts ankam.
        if (sendeFehler != null && fehlerfolge(sendeFehler!) != Fehlerfolge.offenHalten) return const Rueckprobe();
        // Nachzählen ist der eigentliche Nachweis: Moodle meldet Erfolge, die keine sind.
        final nachher = fragenAusXml(await exportieren(moodle, sammlung, s.k));
        neu = nachher.where((f) => !s.vorherIds.contains(f.id)).toList();
        // Nach unklarem Ausgang ist das nur eine Beobachtung für die Antwort, kein Urteil (E37).
        if (sendeFehler != null) return const Rueckprobe();
        final abweichungen = <String>[
          if (neu.length != erwartet)
            'Import unvollständig: ${neu.length} von $erwartet Fragen in „${s.k.name}" angelegt.',
          if (probleme.isNotEmpty) 'Moodle meldet: $probleme',
        ];
        return Rueckprobe(abweichungen: abweichungen);
      },
      meldung: (s, wieGeplant) {
        if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.offenHalten) {
          final namen = [for (final f in neu) '„${f.name}" (questionid ${f.id})'].join(', ');
          return 'Ausgang unklar beim Importieren in „${s.k.name}" (Sammlung cmid $sammlung). '
              'Moodle zeigt jetzt ${neu.length} von $erwartet Fragen neu in der Kategorie${namen.isEmpty ? '' : ': $namen'}.';
        }
        if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.verwerfen) {
          return 'Nicht importiert in „${s.k.name}" (Sammlung cmid $sammlung).';
        }
        if (wieGeplant && sendeFehler == null) {
          return 'Importiert: ${neu.length} von $erwartet Fragen in „${s.k.name}" (Sammlung cmid $sammlung). nachgezählt: true';
        }
        return 'Import UNVOLLSTÄNDIG: ${neu.length} von $erwartet Fragen in „${s.k.name}" (Sammlung cmid $sammlung). nachgezählt: false';
      },
    ),
  );

  if (ergebnis.aktionen.isEmpty ||
      ergebnis.sperrhinweis != null ||
      (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.verwerfen)) {
    return Importiert(ergebnis.text, const [], false, xml,
        beendet: true, abgelehnt: sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.verwerfen);
  }

  final b = StringBuffer()
    ..writeln('${ergebnis.verified ? 'Importiert' : 'Import UNVOLLSTÄNDIG'}: ${neu.length} von $erwartet Fragen in '
        '„${zielKategorie!.name}" (Sammlung cmid $sammlung). nachgezählt: ${ergebnis.verified}')
    ..writeln([for (final f in neu) '  ${f.zeile()}'].join('\n'));
  if (probleme.isNotEmpty) b.writeln('Moodle meldet: $probleme');
  return Importiert(b.toString(), neu, ergebnis.verified, xml);
}
