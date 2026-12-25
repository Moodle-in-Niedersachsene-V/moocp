import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import '../../freigabe.dart';
import '../artbeschreibung/arten.dart' show artbeschreibung;
import '../codeausnahme.dart';
import '../formular.dart';
import '../formular_lesen.dart';
import '../formular_transport.dart';
import '../kurs.dart';
import '../moodle_zugang.dart';
import '../name_gruppenmodus.dart';
import '../schreibdatensatz.dart';
import '../schreiben.dart';
import '../schutzdienst_uebergabe.dart';
import '../wirkung_pruefen.dart';
import 'stand_pruefen.dart';
import 'vorbereiten.dart';
import 'schreiben.dart';
import 'mehrere.dart';

class _KeineAenderung implements Exception {
  const _KeineAenderung();
}

class OrdnerOrdnerGeaendert implements Exception {
  const OrdnerOrdnerGeaendert(this.ordner);
  final String ordner;
}

String? _wirkungsHinweis(String? modul, List<Gesetzt> gesetzt) {
  final ungeprueft = ohneGepruefteWirkung(modul, gesetzt.map((g) => g.schluessel));
  return ungeprueft.isEmpty
      ? null
      : 'Wirkung nicht geprüft: ${[for (final g in gesetzt) if (ungeprueft.contains(g.schluessel)) g.label].join(', ')}.';
}

/// Baut den [Schreibauftrag] für eine einzelne vorbereitete Änderung: Füllen,
/// einmaliges Senden (mit Neuanmeldung bei abgelaufener Sitzung), Rückleseprobe
/// (bei Erfolg in den Arbeitsordner, sonst in ein Temp-Verzeichnis, damit der
/// bearbeitete Ordner bleibt) und Bericht. Geteilt von [aendernMitErgebnis] und
/// [aendernMehrere].
Schreibauftrag<Aenderung> ordnerAenderungAuftrag(
  MoodleZugang moodle, {
  required Formularziel ziel,
  required String schluessel,
  required String arbeitsordner,
  required Future<Aenderung> Function() lesen,
  required Future<FreigabeAnfrage> Function(Aenderung a) anfrage,
  required Formular? Function() aktuellesFormular,
  required void Function(Formular f, List<Gesetzt> g) setzeFormular,
  required List<Gesetzt> Function() aktuellesGesetzt,
}) {
  Map<String, String> geschrieben = const {};
  Antwort? antwort;
  FormularGelesen? gelesen;
  var zurueck = ziel;
  var gleich = '';
  Object? sendeFehler;

  Future<Formular> fuellen(Aenderung a, Formular? schonDa) async {
    if (schonDa == null) {
      final (f, g) = await ordnerFormularFuerAenderungPruefen(moodle, a);
      setzeFormular(f, g);
    }
    final f = aktuellesFormular()!;
    final neuGeschrieben = <String, String>{};
    for (final k in a.zuSchreiben) {
      neuGeschrieben[k] = await feldSetzen(moodle, f, k, a.lokal[k]!, {
        ...a.neu,
        ...a.geaendert,
      }, dateien: a.dateien);
    }
    for (final b in a.bereiche) {
      await bereichSetzen(moodle, f, b);
    }
    geschrieben = neuGeschrieben;
    return f;
  }

  Future<Formular> fuellenMitNeuanmeldung(Aenderung a, Formular? schonDa) async {
    try {
      return await fuellen(a, schonDa);
    } on SitzungAbgelaufen {
      // Einmal von vorn: frisches Formular, neuer Entwurfsbereich, neuer sesskey (E7).
      return fuellen(a, null);
    }
  }

  return Schreibauftrag<Aenderung>(
    ziel: ziel,
    name: const OhneNamenspruefung('Ordner aus dem Lesen gegen Moodle-Stand geprüft'),
    ordnerSperrpfad: schluessel,
    fertigePruefsummen: true,
    lesen: lesen,
    stand: (a) => schreibStand(a.stand),
    zielstand: (a) => ordnerNachherStand(a, geschrieben, aktuellesGesetzt()),
    anfrage: anfrage,
    aktionen: (a) => [
      Schreibaktion('${a.kopf()} speichern', () async {
        var f = await fuellenMitNeuanmeldung(a, aktuellesFormular());
        return () async {
          try {
            try {
              antwort = await absenden(moodle, f, aendert: a.aendert(f));
            } on SitzungAbgelaufen catch (abgelaufen, stack) {
              // Scheitert schon das erneute Füllen, kam nachweislich nichts an:
              // die Sitzungsmeldung weiterreichen, keine Sperre (E37).
              try {
                f = await fuellen(a, null);
              } on UnclearFieldRequest {
                rethrow;
              } catch (_) {
                Error.throwWithStackTrace(abgelaufen, stack);
              }
              antwort = await absenden(moodle, f, aendert: a.aendert(f));
            }
          } catch (x) {
            sendeFehler = x;
            rethrow;
          }
        };
      }),
    ],
    pruefen: (a) async {
      final aAntwort = antwort;
      if (aAntwort != null) {
        int? neueId;
        if (a.ziel.art == Zielart.frage) {
          neueId = int.tryParse(
            moodle.umleitungsziel(aAntwort)?.queryParameters['lastchanged'] ?? '',
          );
          if (neueId != null) zurueck = Formularziel.frage(a.ziel.cmid!, neueId);
        }
        final g = await formularLesenOhneSperre(moodle, zurueck, arbeitsordner);
        gelesen = g;
        final probe = await ordnerRueckleseProbe(
          a,
          g,
          felder: geschrieben,
          gesetzt: aktuellesGesetzt(),
          neueId: neueId,
          gesendet: aktuellesFormular(),
        );
        gleich = '${probe.gleich} von ${probe.gesamt} Prüfungen gleich.';
        return Rueckprobe(abweichungen: probe.abweichend);
      }
      // Nach Ablehnung oder Abbruch bleibt der bearbeitete Ordner im
      // Arbeitsordner unangetastet; gelesen wird in ein temporäres Verzeichnis.
      final temp = await Directory(arbeitsordner).createTemp('.aendern-probe-');
      try {
        final g = await formularLesenOhneSperre(moodle, a.ziel, temp.path);
        gelesen = g;
        final probe = await ordnerRueckleseProbe(
          a,
          g,
          felder: geschrieben.isEmpty
              ? {for (final k in a.zuSchreiben) k: a.lokal[k]!}
              : geschrieben,
          gesetzt: aktuellesGesetzt(),
          neueId: null,
          gesendet: aktuellesFormular(),
          erwarteNeueVersion: false,
        );
        return Rueckprobe(abweichungen: probe.abweichend);
      } finally {
        await temp.delete(recursive: true);
      }
    },
    meldung: (a, _) {
      final zielText = '${zielArtBezeichnung(a.ziel, a.vorab.modul)} „${gelesen!.name}" (${zurueck.bezeichnung}${a.wo}).';
      if (antwort != null) return 'Gespeichert: $zielText $gleich';
      if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.offenHalten) {
        return 'Ausgang unklar: $zielText';
      }
      return 'Nicht gespeichert: $zielText';
    },
    nachsatz: (a) {
      if (antwort == null) return null;
      final gesetzt = aktuellesGesetzt();
      final zeilen = [
        if (a.zuSchreiben.isNotEmpty) 'Felder: ${a.zuSchreiben.join(", ")}.',
        if (a.neu.isNotEmpty || a.geaendert.isNotEmpty)
          'Dateien ersetzt/neu: ${[...a.geaendert, ...a.neu].join(", ")}.',
        for (final b in a.bereiche) 'Dateibereich ${b.feld}: ${b.beschreibung()}.',
        if (gesetzt.isNotEmpty) 'Einstellungen: ${gesetzt.join("; ")}.',
        if (artbeschreibung(a.vorab.modul)?.paket case final paket? when a.tauschtPaket)
          paket.nichtGeprueft,
        ?_wirkungsHinweis(a.vorab.modul, gesetzt),
        ?a.limitHinweis,
        if (gelesen != null) 'Der Ordner ${gelesen!.ordner} zeigt jetzt den neuen Stand.',
      ];
      return zeilen.isEmpty ? null : zeilen.join('\n');
    },
  );
}

/// Bericht und ob der Inhalt bestätigt oder unverändert ist.
Future<(String, bool)> aendernMitErgebnis(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required String ordner,
  required String arbeitsordner,
  Map<String, Object?> einstellungen = const {},
  bool neuSpeichern = false,
}) async {
  final outcome = await aendernMitAusgang(moodle, freigaben,
      ordner: ordner, arbeitsordner: arbeitsordner, einstellungen: einstellungen, neuSpeichern: neuSpeichern);
  return (outcome.text, outcome.verified);
}

/// [aendernMitErgebnis] that also tells whether Moodle has taken the change:
/// `executed` is false after a refused or expired approval, a changed folder, a
/// rejected or unclear request, or with nothing to change.
Future<({String text, bool verified, bool executed})> aendernMitAusgang(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required String ordner,
  required String arbeitsordner,
  Map<String, Object?> einstellungen = const {},
  bool neuSpeichern = false,
}) async {
  final quelle = imArbeitsordner(ordner, arbeitsordner);
  final ziel = Formularziel.ausOrdner(quelle);
  final schluessel = ordnerSchluessel(ziel, arbeitsordner);

  // An activity moocp has no description for (E50): its form is never saved.
  if (ziel.art == Zielart.aktivitaet) {
    final stand = p.join(quelle, '.stand');
    final form = gespeichertesFormular(stand);
    final modul = form == null ? null : wertIn(formularFelder(form), 'modulename');
    if (modul != null && artbeschreibung(modul) == null) {
      final vorher = felderIn(stand), jetzt = felderIn(quelle);
      final (text, verified) = await nameUndGruppenmodusAendern(
        moodle,
        freigaben,
        quelle: quelle,
        ziel: ziel,
        modul: modul,
        arbeitsordner: arbeitsordner,
        einstellungen: einstellungen,
        inhaltGeaendert: neuSpeichern ||
            jetzt.length != vorher.length ||
            jetzt.entries.any((e) => normalisiert(vorher[e.key] ?? '') != normalisiert(e.value)) ||
            ordnerDateienGeaendert(quelle, stand),
      );
      return (text: text, verified: verified, executed: verified);
    }
  }

  Aenderung? geplant;
  String? ersterAbdruck;
  var nachFreigabe = false;
  var ersteLesungGeschehen = false;
  Formular? formular;
  List<Gesetzt> gesetzt = const [];

  try {
    // Vorbereiten und Abdruck unter der Sperre des Ordners (wie bei
    // aendernMehrere); die Codewarnung, die sammeln erst danach stellt, läuft
    // ohne Sperre und nach dem Abdruck: Ändert sich der Ordner, während sie
    // offen ist, zeigt das der Abdruck beim ersten Lesen unter der Sperre.
    // Ohne Codeausnahme bricht codeSchranke weiter sofort ab.
    // Ein offener Vorgang (E37) antwortet schreibvorgang selbst, ohne Lesen.
    if (!Schreibdatensatz(moodle, ziel).offen) {
      await Codeausnahme.sammeln(() => ordnerSperre(schluessel, () async {
        final a = await ordnerVorbereiten(
          moodle,
          ordner: ordner,
          arbeitsordner: arbeitsordner,
          einstellungen: einstellungen,
          neuSpeichern: neuSpeichern,
        );
        if (a == null) throw const _KeineAenderung();
        geplant = a;
        ersterAbdruck = await ordnerOrdnerAbdruck(a.quelle);
      }));
    }
    final ergebnis = await schreibvorgang<Aenderung>(
      moodle,
      freigaben,
      ordnerAenderungAuftrag(
        moodle,
        ziel: ziel,
        schluessel: schluessel,
        arbeitsordner: arbeitsordner,
        // Der erste Aufruf (unter der Sperre) prüft den Ordnerabdruck gegen den
        // vor der Codewarnung; der zweite nach der Freigabe zusätzlich das
        // frische Moodle-Formular über ordnerFormularFuerAenderungPruefen.
        lesen: () async {
          // Übersprungen, weil ein Vorgang offen war, der inzwischen geendet hat:
          // nichts vorbereitet, also nichts schreiben.
          final a = geplant;
          if (a == null) {
            throw MoodleFehler('Ein offener Schreibvorgang für ${ziel.adresse} hat sich während des Aufrufs '
                'geklärt. Nichts geschrieben; aendern noch einmal aufrufen.');
          }
          if (await ordnerOrdnerAbdruck(a.quelle) != ersterAbdruck) {
            throw OrdnerOrdnerGeaendert(a.ordner);
          }
          if (!ersteLesungGeschehen) {
            ersteLesungGeschehen = true;
            return a;
          }
          nachFreigabe = true;
          final (f, g) = await ordnerFormularFuerAenderungPruefen(moodle, a);
          formular = f;
          gesetzt = g;
          return a;
        },
        anfrage: (a) async => FreigabeAnfrage(
            testziel: Testziel(kurse: [a.vorab.kurs], loescht: a.entfernt),
          titel: 'Änderung speichern?',
          punkte: [a.kopf(), ...a.einzelheiten, 'Alles andere bleibt, wie es ist.'],
          vergleich: a.vergleich,
          ab: a.loescht ? Bestaetigungen.keine : await fuellenAb(moodle, a.vorab.kurs, [a.cmid]),
        ),
        aktuellesFormular: () => formular,
        setzeFormular: (f, g) {
          formular = f;
          gesetzt = g;
        },
        aktuellesGesetzt: () => gesetzt,
      ),
    );
    return (
      text: ergebnis.text,
      verified: ergebnis.verified,
      executed: ergebnis.aktionen.contains(Aktionsstatus.ausgefuehrt),
    );
  } on _KeineAenderung {
    return (
      text: 'Keine Änderung gegenüber dem Stand beim Lesen -- nichts geschrieben.',
      verified: true,
      executed: false,
    );
  } on OrdnerOrdnerGeaendert catch (e) {
    return (
      text: 'Nicht gespeichert: Der Ordner ${e.ordner} wurde während der Freigabe neu gelesen oder '
          'verändert; die freigegebene Änderung gibt es dort nicht mehr. Der Ordner und Moodle sind '
          'unverändert. Neu lesen und die Änderung noch einmal machen.',
      verified: false,
      executed: false,
    );
  } on SchutzPruefung catch (e) {
    if (!nachFreigabe || geplant == null) rethrow;
    // Übergabe läuft nach dem Ende von schreibvorgang unter einer neuen
    // Ordnersperre; die Freigabe ist bereits erteilt.
    final (text, verified) = await ordnerSperre(
      schluessel,
      () => imBrowserUebergeben(moodle, freigaben, geplant!.zurUebergabe(), arbeitsordner, e),
    );
    // Only a confirmed handover says that the teacher has saved it by hand.
    return (text: text, verified: verified, executed: verified);
  }
}

/// Prüfsumme über Namen und Inhalt aller Dateien des Ordners. Zeigt, ob der
/// Ordner seit dem Vorbereiten derselbe geblieben ist ([aendern]).
Future<String> ordnerOrdnerAbdruck(String ordner) async {
  final wurzel = Directory(ordner);
  if (!await wurzel.exists()) return 'fehlt';
  final dateien = [
    await for (final e in wurzel.list(recursive: true, followLinks: false))
      if (e is File) e.path,
  ]..sort();
  final zeilen = StringBuffer();
  for (final d in dateien) {
    zeilen.writeln(
      '${p.relative(d, from: ordner)}:${sha256.convert(await File(d).readAsBytes())}',
    );
  }
  return sha256.convert(utf8.encode(zeilen.toString())).toString();
}
