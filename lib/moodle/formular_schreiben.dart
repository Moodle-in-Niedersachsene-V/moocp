// Formulare zurückschreiben und Aktivitäten anlegen: Werkzeuge aendern und
// aktivitaet_anlegen; dazu die Bausteine, die abschnitt_anlegen und
// buchkapitel_anlegen benutzen.
//
// Geschrieben wird über dieselben Formulare wie im Browser: Formular
// abrufen, ALLE Felder so übernehmen, wie ein Browser sie senden würde, nur
// die gewünschten ändern, absenden. Danach wird zurückgelesen und
// verglichen -- ein Schreibvorgang ohne Rückleseprobe gilt nicht als
// erledigt. Moodle meldet Erfolge, die keine sind: Ein Auswahlfeld nimmt
// einen Wert, den es nicht als Option hat, stillschweigend nicht an.
//
// Was geschrieben werden kann, liegt in einem Ordner, wie formularLesen ihn
// ablegt:
//   <feld>.html      Quelltext eines Editorfelds (page, introeditor,
//                    activityeditor, summary_editor …); Bilder als
//                    @@PLUGINFILE@@/<name>
//   dateien/<name>   die im Quelltext eingebundenen Dateien
//   bereiche/<feld>/ Dateibereiche, etwa Zusätzliche Dateien einer Aufgabe
// Einstellungen (Fristen, Abgabetypen, Punkte, Name …) kommen als Parameter,
// mit den Schlüsseln aus einstellungen.json.
//
// Grenzen, im Code und nicht nur in der Beschreibung:
//   - Dateien nur aus dem Arbeitsordner;
//   - neu Angelegtes ist verborgen; sichtbar nur nach Freigabe;
//   - Bestehendes ändern nur nach Freigabe in der App, mit
//     Änderungsübersicht und Zeilenvergleich;
//   - Ändern nur, wenn Moodle noch den Stand vom Lesen zeigt (.stand/).
// Welche Kurse die Sitzung bearbeiten darf, entscheidet Moodle.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../freigabe.dart';
import '../log.dart';
import '../plattform/plattform.dart' show zwischenablageMitHtml;
import 'choice_options.dart';
import 'codeausnahme.dart';
import 'script_template.dart';
import 'elemente.dart';
import 'formeln.dart';
import 'formular.dart';
import 'geheimfelder.dart';
import 'formular_lesen.dart';
import 'formular_transport.dart';
import 'fragen.dart';
import 'instanzadresse.dart';
import 'kurs.dart';
import 'artbeschreibung/forum.dart' show singleDiscussionNote, subscribingModes;
import 'artbeschreibung/arten.dart' show Aendern, anlegbareArten, artbeschreibung, artenMit, gruppenFelder;
import 'lernlandkarte_entwurf.dart';
import 'lokale_datei.dart';
import 'moodle_zugang.dart';
import 'name_gruppenmodus.dart';
import 'overall_feedback.dart';
import 'schreiben.dart';
import 'wirkung_pruefen.dart';
import 'voraussetzungen.dart' show voraussetzungenStand, voraussetzungenStandSchluessel;
import 'stack_skripte.dart';
import 'submission_block.dart';
import 'schreibdatensatz.dart';
import 'scorm_schutz.dart';
import 'seb.dart';
import 'zeilenvergleich.dart';
import 'profilfeld_werte.dart';
import 'formular_kontrolle.dart';

export 'formular_kontrolle.dart' show uebrigeFelderAbweichung;
export 'schreibdatensatz.dart' show normalisiert;

String wichtigeText(FormularGelesen g) {
  final zeigen = [...?artbeschreibung(g.modul)?.wichtig, ...gruppierungsSchluessel, ...immerZeigen];
  return [
    for (final k in zeigen)
      for (final e in g.einstellungen.where((e) => e.schluessel == k)) e.zeile,
  ].join('\n');
}

// ---------------------------------------------------------------------------
// aktivitaet_anlegen
// ---------------------------------------------------------------------------

/// Die neue Aktivität aus der Kursstruktur: cmid und Name, wie Moodle sie
/// jetzt führt.
Future<(int, String)> _neueAktivitaet(
  MoodleZugang moodle,
  int kurs,
  String typ,
  Set<int> vorher,
) async {
  final neu = (await kursLesen(moodle, kurs)).nachCmid.values
      .where((c) => !vorher.contains(c.cmid) && c.modul == typ)
      .toList();
  if (neu.length != 1) {
    throw MoodleFehler(
      'Gespeichert, aber die neue Aktivität ist nicht eindeutig zu finden '
      '(${neu.length} neue ${typName(typ)}-Einträge in Kurs $kurs). Bitte mit kurs_uebersicht prüfen.',
    );
  }
  return (neu.single.cmid, neu.single.name);
}

Future<String> aktivitaetAnlegen(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int kurs,
  required int abschnittId,
  required String typ,
  required String name,
  required String arbeitsordner,
  String? ordner,
  bool sichtbar = false,
  Map<String, Object?> einstellungen = const {},
  int? einrueckung,
}) async => (await aktivitaetAnlegenMitErgebnis(moodle, freigaben, kurs: kurs,
    abschnittId: abschnittId, typ: typ, name: name, arbeitsordner: arbeitsordner,
    ordner: ordner, sichtbar: sichtbar, einstellungen: einstellungen,
    einrueckung: einrueckung)).$1;

/// Bericht, neue cmid und Ergebnis der Rückleseprüfung.
Future<(String, int?, bool)> aktivitaetAnlegenMitErgebnis(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int kurs,
  required int abschnittId,
  required String typ,
  required String name,
  required String arbeitsordner,
  String? ordner,
  bool sichtbar = false,
  Map<String, Object?> einstellungen = const {},
  int? einrueckung,
}) async {
  if (einrueckung != null) {
    einrueckungPruefen(einrueckung);
    if (typ == 'qbank') {
      throw MoodleFehler('Eine Fragensammlung steht nicht auf der Kursseite; einrueckung gilt dafür nicht.');
    }
  }
  if (!anlegbareArten.contains(typ)) {
    throw MoodleFehler(
      'Typ „$typ" kann die App nicht anlegen. Möglich: '
      '${anlegbareArten.map((t) => '$t (${typName(t)})').join(", ")}.',
    );
  }
  if (typ == 'subcourse' && !einstellungen.containsKey(targetCourseKey)) {
    throw MoodleFehler('Ein Unterkurs braucht seinen Zielkurs: einstellungen.refcourse als '
        '{"kurs": Kursnummer, "name": "Kursname"}. Nichts angelegt.');
  }
  final quelle = ordner == null ? null : imArbeitsordner(ordner, arbeitsordner);
  if (typ == 'scorm') scormAnlegenPruefen(einstellungen);
  final inhalt = await quelleLesen(quelle, kopf: elementKopfFuer(moodle), modul: typ);
  Map<String, dynamic>? kartenVorlage;
  ({String svgcode, String placestore})? erwarteteKarte;
  if (typ == 'learningmap') {
    final datei = quelle == null ? null : File(p.join(quelle, 'lernlandkarte.json'));
    if (datei != null && datei.existsSync()) {
      final Object? json;
      try {
        json = jsonDecode(datei.readAsStringSync(encoding: utf8));
      } on FormatException {
        throw MoodleFehler('lernlandkarte.json ist ungültiges JSON; nichts angelegt.');
      }
      if (json is! Map<String, dynamic>) {
        throw MoodleFehler('lernlandkarte.json muss ein JSON-Objekt sein; nichts angelegt.');
      }
      kartenVorlage = json;
      // Die gleiche Validierung läuft vor der Freigabe mit einer neutralen
      // nativen Kennung; nach dem Laden des Formulars bleibt dessen mapid
      // erhalten.
      erwarteteKarte = lernlandkarteEntwurfErzeugen(
        kartenVorlage,
        '{"editmode":true,"mapid":"vorpruefung"}',
      );
    }
  }
  if (typ == 'choice' && !einstellungen.containsKey(choiceOptionsKey)) {
    throw MoodleFehler('Eine Abstimmung braucht Antwortoptionen: einstellungen.antwortoptionen als Liste, '
        'etwa ["Ja", "Nein"]. Nichts angelegt.');
  }
  if (typ == 'quiz') {
    final count = einstellungen.containsKey(overallFeedbackKey)
        ? overallFeedbackBoundaries(einstellungen[overallFeedbackKey]).length
        : 0;
    checkOverallFeedbackTexts(inhalt.felder, count);
  }
  final pflicht = artbeschreibung(typ)?.pflichtfeld;
  if (pflicht != null && (inhalt.felder[pflicht] ?? '').trim().isEmpty) {
    throw MoodleFehler(
      'Im Ordner fehlt $pflicht.html -- der Inhalt der ${typName(typ)}.',
    );
  }

  final paket = artbeschreibung(typ)?.paket;
  if (paket != null) paketPruefen(typ, inhalt.bereiche[paket.feld] ?? const {});

  // New questionnaires are anonymous unless the request says otherwise (A1).
  if (typ == 'questionnaire') einstellungen = {'respondenttype': 'anonymous', ...einstellungen};

  final istSammlung = typ == 'qbank';
  var wo = 'Kurs $kurs';
  Map<String, String> geschrieben = const {};
  List<Gesetzt> gesetzt = const [];
  String? limitHinweis;
  String? subscriptionNote;
  SchutzPruefung? angehalten;
  Object? sendeFehler;
  int? neueCmid;
  String? angelegtName;
  FormularGelesen? gelesen;
  String gleich = '';
  int? einzugVorher;
  String? einrText;

  Future<({KursStruktur struktur, KursAbschnitt abschnitt, Set<int> vorher})> lesen() async {
    final struktur = await kursLesen(moodle, kurs);
    final abschnitt = struktur.nachId[abschnittId];
    if (abschnitt == null) {
      throw MoodleFehler(
        'Abschnitt id $abschnittId gibt es in Kurs $kurs nicht (kurs_uebersicht).',
      );
    }
    final vorher = istSammlung
        ? (await fragensammlungenLesen(moodle, kurs)).map((s) => s.cmid).toSet()
        : struktur.nachCmid.keys.toSet();
    return (struktur: struktur, abschnitt: abschnitt, vorher: vorher);
  }

  // An unclear request for further fields locks like the save itself (E37).
  var lockUnclear = () => '';

  Future<Formular> vorbereitenFormular(
    KursAbschnitt abschnitt,
    Map<String, String> felder,
  ) async {
    var f = await formularHolen(
      moodle,
      '/course/modedit.php?add=$typ&type=&course=$kurs'
      '&section=${istSammlung ? 0 : abschnitt.nummer}&return=0&sr=0',
      bei404: 'Moodle liefert beim Anlegen von ${typName(typ)} („$typ") HTTP 404. '
          'Wahrscheinlich ist diese Aktivitätsart (Moodle-Plugin „mod_$typ") auf dieser Moodle-Instanz '
          'nicht installiert oder abgeschaltet, oder sie darf in diesem Kurs nicht angelegt werden. '
          'Nichts angelegt.',
    );
    if (typ == 'learningmap' &&
        (f.modul != typ || f.kurs != kurs ||
            wertIn(f.felder, 'section') != '${abschnitt.nummer}' ||
            wertIn(f.felder, '_qf__mod_learningmap_mod_form') == null ||
            wertIn(f.felder, 'placestore') == null ||
            f.form.querySelector('textarea[name="svgcode"]') == null ||
            f.form.querySelector('[name="visible"]') == null ||
            (f.form.querySelector('select[name="visible"]') != null &&
                f.form.querySelector('select[name="visible"] option[value="0"]') ==
                    null) ||
            !f.bereiche.containsKey('backgroundfile'))) {
      throw MoodleFehler(
        'Das native Moodle-Formular passt nicht zur angeforderten Lernlandkarte, '
        'ihrem Kursabschnitt, Sichtbarkeit oder Hintergrundbild; nichts angelegt.',
      );
    }
    f = await withRepeatedFields(moodle, f, einstellungen, onUnclear: lockUnclear);
    final (neuGeschrieben, neuGesetzt) = await formularFuellen(
      moodle,
      f,
      felder: felder,
      dateien: inhalt.dateien,
      bereiche: inhalt.bereiche,
      einstellungen: einstellungen,
      name: f.form.querySelector('input[name="name"]') != null ? name : null,
      was: 'einer ${typName(typ)}',
    );
    if (typ == 'learningmap' && kartenVorlage != null) {
      erwarteteKarte = lernlandkarteEntwurfErzeugen(
        kartenVorlage,
        wertIn(f.felder, 'placestore')!,
      );
      setze(f.felder, 'svgcode', erwarteteKarte!.svgcode);
      setze(f.felder, 'placestore', erwarteteKarte!.placestore);
    }
    if (typ == 'assign') {
      checkSubmissionBlockSetup(
          f.form, f.felder, inhalt.felder['introeditor'] ?? '', (file) => _elementText(inhalt.dateien[file]));
    }
    setze(f.felder, 'visible', sichtbar ? '1' : '0');
    if (typ == 'choice') limitHinweis = choiceLimitHint(f.felder);
    if (typ == 'forum') subscriptionNote = _subscriptionNote(f.felder);
    geschrieben = neuGeschrieben;
    gesetzt = neuGesetzt;
    return f;
  }

  Future<Formular> vorbereitenMitNeuanmeldung(
    KursAbschnitt abschnitt,
    Map<String, String> felder,
  ) async {
    try {
      return await vorbereitenFormular(abschnitt, felder);
    } on SitzungAbgelaufen {
      return vorbereitenFormular(abschnitt, felder);
    }
  }

  final ergebnis = await schreibvorgang<({KursStruktur struktur, KursAbschnitt abschnitt, Set<int> vorher})>(
    moodle,
    freigaben,
    Schreibauftrag(
      ziel: Formularziel.kurs(kurs),
      name: const OhneNamenspruefung('die Aktivität entsteht erst'),
      lesen: lesen,
      stand: (s) => {
        'abschnitt': '${s.abschnitt.nummer}|${s.abschnitt.titel}|${s.abschnitt.sichtbar}',
        'vorher': ([...s.vorher]..sort()).join(','),
      },
      zielstand: (s) => {
        'abschnitt': '${s.abschnitt.nummer}|${s.abschnitt.titel}|${s.abschnitt.sichtbar}',
        'neu': '$typ|$name|${sichtbar ? 1 : 0}|${einrueckung ?? ''}',
        for (final e in inhalt.felder.entries) 'text:${e.key}': e.value,
        for (final e in einstellungen.entries) 'einstellung:${e.key}': '${e.value}',
      },
      anfrage: (s) async {
        // Eine Fragensammlung ist eine Aktivität, aber keine Kursseite: Moodle nimmt
        // sie nur im allgemeinen Abschnitt an (gemessen: add=qbank&section=0 -> 200,
        // jeder andere Abschnitt -> 404), und sie steht nicht in der Kursstruktur.
        wo = istSammlung
            ? '${await kursBezeichnung(moodle, kurs)}, allgemeiner Abschnitt'
            : '${await kursBezeichnung(moodle, kurs)}, Abschnitt „${s.abschnitt.titel}"';
        // These checks need the empty form. A wrong target course or settings that
        // do not fit the submission block stop here, before anyone is asked.
        String? targetCourse;
        var anonymous = false;
        final blockIntro = typ == 'assign' ? inhalt.felder['introeditor'] ?? '' : '';
        String? subscribes;
        final ungeprueft = ohneGepruefteWirkung(typ, einstellungen.keys);
        if (typ == 'subcourse' || typ == 'questionnaire' || typ == 'choice' || typ == 'forum' ||
            carriesSubmissionBlock(blockIntro) || ungeprueft.isNotEmpty) {
          final probe = await formularHolen(
              moodle, '/course/modedit.php?add=$typ&type=&course=$kurs&section=${s.abschnitt.nummer}&return=0&sr=0');
          final probeFields = [...probe.felder];
          einstellungenZulassen(typ, probe.form, einstellungen.keys);
          if (typ == 'subcourse') {
            einstellungenSetzen(probe.form, probeFields, {targetCourseKey: einstellungen[targetCourseKey]});
            targetCourse = targetCourseText(probe.form, probeFields);
          } else if (typ == 'assign') {
            einstellungenSetzen(probe.form, probeFields, einstellungen);
            checkSubmissionBlockSetup(
                probe.form, probeFields, blockIntro, (file) => _elementText(inhalt.dateien[file]));
          } else if (typ == 'choice') {
            einstellungenSetzen(probe.form, probeFields, einstellungen);
          } else if (typ == 'forum') {
            // The site may preset a subscribing mode, so the form decides.
            einstellungenSetzen(probe.form, probeFields, einstellungen);
            subscribes = _subscriptionNote(probeFields);
          } else if (typ == 'questionnaire') {
            // Decide by the form value: `einstellungen` also takes the label.
            einstellungenSetzen(probe.form, probeFields, einstellungen);
            anonymous = wertIn(probeFields, 'respondenttype') == 'anonymous';
          }
        }
        // Sichtbar anlegen fragt ab „mittel", verborgen anlegen erst bei „alle":
        // Verborgenes sieht niemand außer der Lehrkraft (A3).
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [kurs]),
          titel: sichtbar ? 'Sichtbar anlegen?' : 'Verborgen anlegen?',
          punkte: [
            '${typName(typ)} „$name" in $wo',
            sichtbar
                ? 'Für Lernende SOFORT SICHTBAR (sonst legt die App verborgen an).'
                : 'Für Lernende verborgen; sichtbar wird es erst mit sichtbarkeit_setzen.',
            for (final e in inhalt.felder.entries)
              if (e.value.trim().isNotEmpty) '${e.key}: ${e.value.length} Zeichen',
            if (targetCourse != null) 'Zielkurs: $targetCourse',
            for (final e in einstellungen.entries)
              if (e.key != targetCourseKey || targetCourse == null)
                'Einstellung ${e.key}: ${e.key == choiceOptionsKey ? choiceOptionsText(e.value) : e.value}${ungeprueft.contains(e.key) ? ' (Wirkung nicht geprüft)' : ''}',
            if (typ == 'questionnaire')
              anonymous
                  ? 'Antworten anonym (respondenttype: anonymous).'
                  : 'Antworten NICHT anonym: Bei jeder Antwort steht, von wem sie ist.',
            ?subscribes,
            ?paket?.hinweis,
            if (einrueckung != null) 'Einrückung: Stufe $einrueckung (gehört zum Anlegen)',
            if (kartenVorlage != null)
              'Kartenvorlage: ${(kartenVorlage['orte'] as List).length} Orte, '
                  '${(kartenVorlage['wege'] as List).length} Wege; Ziele bleiben zunächst leer.',
          ],
          vergleich: const [],
          knopf: sichtbar ? 'Sichtbar anlegen' : 'Anlegen',
          ohneEntscheidung: 'wird nichts angelegt',
          ab: sichtbar ? Bestaetigungen.mittel : Bestaetigungen.alle,
        );
      },
      aktionen: (s) => [
        Schreibaktion('${typName(typ)} „$name" anlegen', () async {
          lockUnclear = () {
            // The new activity has no state yet that aendern_status could compare.
            final datensatz = Schreibdatensatz(moodle, Formularziel.kurs(kurs));
            if (!datensatz.offen) datensatz.beginnen(const {}, const {});
            return datensatz.hinweis;
          };
          Formular aktuell;
          try {
            aktuell = await vorbereitenMitNeuanmeldung(s.abschnitt, inhalt.felder);
          } on UnclearFieldRequest catch (e) {
            sendeFehler = e;
            rethrow;
          }
          return () async {
            var erneutAngemeldet = false;
            try {
              while (true) {
                try {
                  await absenden(moodle, aktuell, aendert: {
                    ...geaenderteFelder(aktuell.form,
                        einstellungen: einstellungen.keys, editoren: geschrieben.keys, name: true),
                    'visible',
                    if (erwarteteKarte != null) ...['svgcode', 'placestore'],
                  });
                  return;
                } on SitzungAbgelaufen catch (abgelaufen, stack) {
                  if (erneutAngemeldet) rethrow;
                  erneutAngemeldet = true;
                  // Scheitert schon das erneute Holen, kam nachweislich nichts an:
                  // die Sitzungsmeldung weiterreichen, keine Sperre (E37).
                  try {
                    aktuell = await vorbereitenFormular(
                      s.abschnitt,
                      angehalten == null ? inhalt.felder : platzhalterFelder(inhalt.felder),
                    );
                  } on UnclearFieldRequest {
                    rethrow;
                  } catch (_) {
                    Error.throwWithStackTrace(abgelaufen, stack);
                  }
                } on SchutzPruefung catch (x, stack) {
                  if (angehalten != null) rethrow;
                  // Abgelehnt, bevor etwas gespeichert wurde: scheitert das
                  // Neuholen, bleibt die Schutzmeldung die Ursache.
                  try {
                    aktuell = await vorbereitenFormular(s.abschnitt, platzhalterFelder(inhalt.felder));
                  } on UnclearFieldRequest {
                    rethrow;
                  } catch (_) {
                    Error.throwWithStackTrace(x, stack);
                  }
                  angehalten = x;
                }
              }
            } catch (x) {
              sendeFehler = x;
              rethrow;
            }
          };
        }),
        if (einrueckung != null)
          Schreibaktion('Einrückung auf Stufe $einrueckung setzen', () async {
            final (cmid, angelegt) = await _neueAktivitaet(moodle, kurs, typ, s.vorher);
            neueCmid = cmid;
            angelegtName = angelegt;
            if (!sichtbar) moodle.selbstAngelegt.add(cmid);
            final k = await kursLesen(moodle, kurs);
            final jetzt = k.nachCmid[cmid]?.einzug;
            if (jetzt == null) {
              throw MoodleFehler('Einrückung: Aktivität $cmid in der Kursstruktur nicht gefunden.');
            }
            einzugVorher = jetzt;
            final schritte = einrueckung - jetzt;
            return () async {
              for (var i = 0; i < schritte.abs(); i++) {
                await kursAktion(moodle, kurs, schritte > 0 ? 'cm_moveright' : 'cm_moveleft', [cmid]);
              }
            };
          }),
      ],
      pruefen: (s) async {
        if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.verwerfen) {
          return const Rueckprobe();
        }
        KursStruktur? struktur;
        if (neueCmid == null) {
          if (istSammlung) {
            final neu = (await fragensammlungenLesen(moodle, kurs))
                .where((x) => !s.vorher.contains(x.cmid))
                .toList();
            if (neu.isEmpty) {
              return Rueckprobe(abweichungen: ['Die neue Fragensammlung „$name" steht nicht im Kurs']);
            }
            if (neu.length > 1) {
              return Rueckprobe(
                abweichungen: ['Mehrere neue Fragensammlungen (${neu.length}) in Kurs $kurs, nicht eindeutig zuordenbar'],
              );
            }
            neueCmid = neu.single.cmid;
            angelegtName = neu.single.name;
          } else {
            struktur = await kursLesen(moodle, kurs);
            final neu = struktur.nachCmid.values
                .where((c) => !s.vorher.contains(c.cmid) && c.modul == typ)
                .toList();
            if (neu.isEmpty) {
              return Rueckprobe(abweichungen: ['Die neue ${typName(typ)} „$name" steht nicht im Kurs']);
            }
            if (neu.length > 1) {
              return Rueckprobe(
                abweichungen: ['Mehrere neue ${typName(typ)}-Einträge (${neu.length}) in Kurs $kurs, nicht eindeutig zuordenbar'],
              );
            }
            neueCmid = neu.single.cmid;
            angelegtName = neu.single.name;
          }
          if (!sichtbar) moodle.selbstAngelegt.add(neueCmid!);
        }
        final cmid = neueCmid!;
        final g = await formularLesen(moodle, Formularziel.aktivitaet(cmid), arbeitsordner);
        gelesen = g;
        final probe = await zuruecklesen(
          g,
          felder: geschrieben,
          dateien: inhalt.dateien,
          bereiche: inhalt.bereiche,
          einstellungen: gesetzt,
          // Der Name immer, sonst prüfte die Probe bei einer Aktivität ohne Text und
          // Einstellungen nichts, und „verified: true" hieße 0 von 0. Ein Textfeld
          // hat keinen eigenen Namen; Moodle bildet ihn aus dem Text.
          name: typ == 'label' ? null : name,
        );
        if (einrueckung != null) {
          final k = await kursLesen(moodle, kurs);
          struktur ??= k;
          final danach = k.nachCmid[cmid]?.einzug;
          final ok = danach == einrueckung;
          einrText = ok
              ? 'Einrückung von ${einzugVorher ?? danach} auf $einrueckung gesetzt'
              : 'Einrückung: verlangt $einrueckung, in Moodle jetzt ${danach ?? '?'} (vorher ${einzugVorher ?? '?'}). '
                  'Nicht wiederholt; die Einrückung ist mit dem Kursformat oder den Moodle-Grenzen so nicht erreichbar';
          probe.pruefe(ok, 'Einrückung');
        }
        // A question bank is not on the course page. What cannot be read is not
        // compared.
        if (!istSammlung) {
          struktur ??= await kursLesen(moodle, kurs);
          final neu = struktur.nachCmid[cmid];
          if (typ == 'learningmap' || typ == 'subcourse') {
            probe.pruefe(nameNormal(angelegtName ?? '') == nameNormal(name), 'Name in der Kursstruktur');
          }
          probe.pruefe(neu?.modul == typ, 'Modultyp in der Kursstruktur');
          // In a hidden section Moodle decides the visibility itself.
          final parent = s.struktur.nachId[s.abschnitt.elternId];
          final sectionHidden = !s.abschnitt.sichtbar || parent?.sichtbar == false;
          if (!sichtbar || !sectionHidden) {
            probe.pruefe(neu?.sichtbar == sichtbar, 'Sichtbarkeit in der Kursstruktur');
          }
          if (neu?.abschnittId != 0) {
            probe.pruefe(neu?.abschnittId == s.abschnitt.id, 'Abschnitt in der Kursstruktur');
          }
          if (g.modul != null) probe.pruefe(g.modul == typ, 'Modultyp (gelesen ${g.modul})');
          if (g.kurs != null) probe.pruefe(g.kurs == kurs, 'Kurs (gelesen ${g.kurs})');
        }
        if (typ == 'learningmap') {
          probe.pruefe(
            g.lernlandkarte != null,
            'native svgcode-/placestore-Felder zurückgelesen',
          );
          if (erwarteteKarte != null) {
            probe.pruefe(
              lernlandkarteSvgVergleichswert(
                    '${g.lernlandkarte?['svgcode'] ?? ''}',
                  ) ==
                  lernlandkarteSvgVergleichswert(erwarteteKarte!.svgcode),
              'Kartengrafik zurückgelesen',
            );
            probe.pruefe(
              const JsonEncoder().convert(g.lernlandkarte?['placestore']) ==
                  const JsonEncoder().convert(
                    jsonDecode(erwarteteKarte!.placestore),
                  ),
              'Orte und Wege zurückgelesen',
            );
          }
        }
        gleich = '${probe.gleich} von ${probe.gesamt} Prüfungen gleich.';
        return Rueckprobe(abweichungen: probe.abweichend);
      },
      meldung: (_, _) {
        if (neueCmid != null) {
          return 'Angelegt: ${typName(typ)} „${angelegtName ?? name}" in $wo, cmid $neueCmid, '
              '${sichtbar ? "SICHTBAR" : "verborgen"}.${gleich.isEmpty ? '' : ' $gleich'}';
        }
        if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.offenHalten) {
          return 'Ausgang unklar: ${typName(typ)} „$name" in $wo.';
        }
        return 'Nicht angelegt: ${typName(typ)} „$name" in $wo.';
      },
      nachsatz: (s) {
        if (neueCmid == null) return null;
        if (gelesen == null) {
          return [
            'Die Aktivität ist bereits angelegt (${typName(typ)}, cmid $neueCmid, '
                '${sichtbar ? 'SICHTBAR' : 'verborgen'}). Nicht erneut anlegen; mit aktivitaet_lesen nachsehen.',
            if (einrText != null) '$einrText.',
          ].join('\n');
        }
        return [
          if (istSammlung && s.abschnitt.nummer != 0)
            'Hinweis: Moodle legt Fragensammlungen nur im allgemeinen Abschnitt an; '
                'der gewünschte Abschnitt „${s.abschnitt.titel}" wurde nicht verwendet.',
          if (geschrieben.isNotEmpty ||
              inhalt.dateien.isNotEmpty ||
              inhalt.bereiche.isNotEmpty)
            'Geschrieben: ${[if (geschrieben.isNotEmpty) geschrieben.keys.map((k) => '$k.html').join(", "), if (inhalt.dateien.isNotEmpty) 'Dateien: ${inhalt.dateien.keys.join(", ")}', if (inhalt.bereiche.isNotEmpty) 'Dateibereiche: ${inhalt.bereiche.entries.map((b) => '${b.key} (${b.value.length})').join(", ")}'].join('; ')}.',
          if (gesetzt.isNotEmpty)
            'Einstellungen: ${gesetzt.map((x) => '${x.label}: ${x.nachher}').join("; ")}.',
          ?_wirkungsHinweis(typ, gesetzt),
          ?limitHinweis,
          ?subscriptionNote,
          ?paket?.nichtGeprueft,
          if (einrText != null) '$einrText.',
          'Einstellungen jetzt:',
          wichtigeText(gelesen!),
          'Zurückgelesen nach: ${gelesen!.ordner}',
        ].join('\n');
      },
    ),
  );
  if (angehalten == null) return (ergebnis.text, neueCmid, ergebnis.verified);
  if (ergebnis.sperrhinweis != null) {
    return (
      '${ergebnis.text}\nMIT PLATZHALTER: Der Schutzdienst vor Moodle hat das Anlegen mit diesem Inhalt '
      'angehalten; versucht wurde es mit „Inhalt folgt.".',
      neueCmid,
      false,
    );
  }
  if (neueCmid == null) return (ergebnis.text, null, false);
  final (bericht, ok) = await _inhaltUebergebenMitErgebnis(
    moodle,
    freigaben,
    ziel: Formularziel.aktivitaet(neueCmid!),
    felder: inhalt.felder,
    arbeitsordner: arbeitsordner,
    fehler: angehalten!,
    angelegt: ergebnis.text,
  );
  return (bericht, neueCmid, ok && ergebnis.verified);
}

// ---------------------------------------------------------------------------
// aendern: jedes gelesene Formular zurückschreiben
// ---------------------------------------------------------------------------

/// What a new forum with these [fields] does to persons (forum_instance_created).
String? _subscriptionNote(Felder fields) => subscribingModes.contains(wertIn(fields, 'forcesubscribe'))
    ? 'Wirkung: Moodle abonniert die Teilnehmenden; sie bekommen Beiträge per Mail.'
    : null;

/// Was beim Setzen von Gruppenauswahl und Gruppenlimits nicht offensichtlich ist.
String? _limitHinweis(String? modul, Map<String, Object?> einstellungen, Felder nachher) {
  if (modul == 'choice' && (einstellungen.containsKey(choiceOptionsKey) || einstellungen.containsKey('limitanswers'))) {
    return choiceLimitHint(nachher);
  }
  final wert = einstellungen[gruppenlimitsSchluessel];
  final auswahl = einstellungen.containsKey(gruppenauswahlSchluessel);
  if (modul != 'choicegroup' || (wert == null && !auswahl)) return null;
  final werte = [
    if (wert is Map) ...wert.values else ?wert,
    // Bei neuer Auswahl mit Begrenzung zählt jede gewählte Gruppe.
    if (auswahl && wertIn(nachher, 'limitanswers') == '1')
      for (final e in wahlgruppenWerte(nachher).entries)
        if (e.key != 'serializedselectedgroups') e.value,
  ];
  final hinweise = [
    if (wert != null && wertIn(nachher, 'limitanswers') != '1')
      'Hinweis: Die Limits wirken erst, wenn „limitanswers“ auf „Aktivieren“ steht.',
    if (werte.any((w) => int.tryParse('$w'.trim()) == 0))
      'Hinweis: Limit 0 heißt, in diese Gruppe kann sich niemand eintragen.',
  ];
  return hinweise.isEmpty ? null : hinweise.join('\n');
}

// Auch unreferenzierte Dateien prüfen: Ein Galerie-Upload darf nicht als
// erfolgreiche Beschreibungseinstellung verschwinden.
bool _dateienGeaendert(String quelle, String stand) {
  Map<String, List<int>> lesen(String basis) => {
    for (final teil in ['dateien', 'bereiche'])
      if (Directory(p.join(basis, teil)).existsSync())
        for (final f in Directory(p.join(basis, teil)).listSync(recursive: true).whereType<File>())
          p.relative(f.path, from: basis): f.readAsBytesSync(),
  };
  final a = lesen(quelle), b = lesen(stand);
  return a.length != b.length || a.entries.any((e) =>
      !b.containsKey(e.key) || !gleicheBytes(e.value, b[e.key]!));
}

String? _elementText(List<int>? bytes) => bytes == null ? null : utf8.decode(bytes, allowMalformed: true);

/// Prüft ein frisch geholtes Formular gegen den Stand beim Lesen. Wirft,
/// wenn Moodle seither geändert wurde -- dann wird nichts überschrieben.
void _pruefeStand(
  Formular f,
  Formularziel ziel,
  String stand,
  Map<String, String> standFelder,
  Iterable<String> bereiche,
  Iterable<String> einstellungen, {
  bool nurGruppeneinstellungen = false,
}) {
  final vorher = gespeichertesFormular(stand);
  final werte = vorher == null ? <MapEntry<String, String>>[] : formularFelder(vorher);
  final vorherModul = wertIn(werte, 'modulename');
  final nurGruppen = artenMit(Aendern.nurGruppen);
  final nurGruppenAenderung = nurGruppen.contains(f.modul) && vorherModul == f.modul &&
      nurGruppeneinstellungen && einstellungen.isNotEmpty &&
      einstellungen.every(artbeschreibung(f.modul)!.aenderbar.contains);
  if ((nurGruppen.contains(f.modul) || nurGruppen.contains(vorherModul)) && !nurGruppenAenderung) {
    throw MoodleFehler(
      '${typName(nurGruppen.contains(f.modul) ? f.modul : vorherModul)}: Nur Gruppenmodus (groupmode), Gruppierung (groupingid) und Voraussetzungen (availabilityconditionsjson) bestehender Aktivitäten können geändert werden; keine Texte, Dateien oder anderen Einstellungen. Bei geänderter Aktivitätsart neu lesen.',
    );
  }
  if (nurGruppenAenderung && (wertIn(werte, 'name') != f.name ||
      wertIn(werte, 'course') != '${f.kurs}' ||
      wertIn(f.felder, 'update') != '${ziel.id}')) {
    throw MoodleFehler(
      '${typName(f.modul)}: Name, Kurs oder Aktivitätsart stimmen nicht mehr mit dem gelesenen Stand überein. Nichts geändert.',
    );
  }
  if (ziel.art == Zielart.aktivitaet &&
      !artenMit(Aendern.alleEinstellungen).contains(f.modul) &&
      !artenMit(Aendern.nurOptionen).contains(f.modul) &&
      !nurGruppenAenderung) {
    throw MoodleFehler(
      'Ändern geht bisher für ${artenMit(Aendern.alleEinstellungen).map(typName).join(", ")}; '
      '${ziel.bezeichnung} ist ${typName(f.modul)}.',
    );
  }
  if (fieldKind(ziel, wertIn(werte, 'qtype')) == Feldart.stackQuestion &&
      fieldKind(ziel, wertIn(f.felder, 'qtype')) != Feldart.stackQuestion) {
    throw MoodleFehler('${ziel.bezeichnung} ist in Moodle keine STACK-Frage. Neu lesen; nichts gespeichert.');
  }
  final nurOptionen = artenMit(Aendern.nurOptionen);
  if (nurOptionen.contains(f.modul) || nurOptionen.contains(vorherModul)) {
    if (f.modul != vorherModul || vorher == null ||
        wertIn(werte, 'course') != '${f.kurs}' ||
        wertIn(f.felder, 'update') != '${ziel.id}') {
      throw MoodleFehler('Aktivitätsart oder Kurs geändert. Neu lesen; nichts gespeichert.');
    }
    if (f.modul == 'choicegroup' && einstellungen.contains('generallimitation')) {
      throw MoodleFehler(
        'Gruppenwahl: Das Feld „generallimitation“ speichert Moodle nicht – '
        'es füllt im Browser nur die Gruppenlimits. Stattdessen die Einstellung „gruppenlimits“ setzen '
        '(eine Zahl für alle ausgewählten Gruppen oder {Gruppenname: Zahl}). Nichts gespeichert.',
      );
    }
    if (bereiche.isNotEmpty) {
      throw MoodleFehler('${typName(f.modul)}: Bilder und Dateien können nicht geändert werden. Nichts gespeichert.');
    }
    if (f.modul == 'choicegroup' && !gleicheWahlgruppen(werte, f.felder)) {
      throw MoodleFehler('Gruppenauswahl oder Gruppenlimits seit dem Lesen geändert. Nichts gespeichert; neu lesen.');
    }
  }
  const hinweis =
      'Nichts überschrieben. Erst neu lesen und die Änderung auf dem neuen Stand aufbauen.';
  if (f.modul == 'subcourse') {
    // Before anyone is asked; [absenden] holds the same rule for every path.
    // A missing target may be chosen now, a lost one is never replaced.
    final blocker = targetCourseBlocker(f.form, f.felder);
    final picksNew = einstellungen.contains(targetCourseKey) &&
        f.form.querySelector('[name="refcoursecurrent"]') == null;
    if (blocker != null && !picksNew) throw MoodleFehler(blocker);
    final file = File(p.join(stand, 'einstellungen.json'));
    final readCourse = [
      if (file.existsSync())
        for (final e in jsonDecode(file.readAsStringSync()) as List)
          if (e['schluessel'] == targetCourseKey) e['auswahlwert'],
    ].firstOrNull;
    if (readCourse != null && readCourse != wertIn(f.felder, targetCourseKey)) {
      throw MoodleFehler('Der Zielkurs wurde in Moodle seit dem Lesen geändert. $hinweis');
    }
  }
  for (final e in standFelder.entries) {
    if (normalisiert(f.text(e.key) ?? '') != normalisiert(e.value)) {
      throw MoodleFehler(
        '${e.key} wurde in Moodle seit dem Lesen geändert. $hinweis',
      );
    }
  }
  if (bereiche.isNotEmpty) {
    final datei = File(p.join(stand, 'dateibereiche.json'));
    final alt = datei.existsSync()
        ? jsonDecode(datei.readAsStringSync()) as List
        : const [];
    // Name, Größe und Änderungszeit: Die Größe allein ließe eine Änderung
    // durch, die gleich lang ist -- bei einer Textdatei keine Seltenheit.
    // „datemodified" stammt von der Datei, nicht vom Entwurfsbereich, und
    // bleibt über mehrere Formularaufrufe gleich (gemessen 05.10.2026).
    String liste(Object? l) => [
      for (final e in (l as List?) ?? const [])
        if (e is Map)
          '${e['filepath']}${e['filename']}:${e['size']}:${e['datemodified']}',
    ].join('|');
    for (final b in bereiche) {
      final vorher = alt
          .whereType<Map>()
          .where((x) => '${x['target']}' == 'id_$b')
          .firstOrNull;
      if (liste(vorher?['list']) != liste(f.bereiche[b]?['list'])) {
        throw MoodleFehler(
          'Dateibereich $b wurde in Moodle seit dem Lesen geändert. $hinweis',
        );
      }
    }
  }
  if (einstellungen.isNotEmpty) {
    final datei = File(p.join(stand, 'einstellungen.json'));
    final alt = {
      if (datei.existsSync())
        for (final e in jsonDecode(datei.readAsStringSync()) as List)
          // An unchecked setting has no stored value to compare or to name (E50).
          if (e['ungeprueft'] != true) '${e['schluessel']}': '${e['wert']}',
    };
    final jetzt = {
      for (final e in einstellungenLesen(f.form)) e.schluessel: e.wert,
    };
    for (final k in einstellungen) {
      if (alt.containsKey(k) && alt[k] != jetzt[k]) {
        // The message reaches the log: never with a password (A4).
        final werte = kennwortSchluessel.hasMatch(k) ? '' : ' („${alt[k]}" -> „${jetzt[k]}")';
        throw MoodleFehler(
          'Einstellung $k wurde in Moodle seit dem Lesen geändert$werte. $hinweis',
        );
      }
    }
  }
}

String _was(Formularziel z, Formular f) => switch (z.art) {
  Zielart.aktivitaet => typName(f.modul),
  Zielart.abschnitt => 'Abschnitt',
  Zielart.buchkapitel => 'Buchkapitel',
  Zielart.frage => 'Frage (${f.modul ?? "?"})',
  Zielart.kategorie => 'Kategorie',
  Zielart.inhalt => 'Inhalt einer Aktivität',
  Zielart.gruppierungen => 'Gruppierungen',
  Zielart.stackVarianten => 'STACK-Varianten',
  Zielart.kurs => 'Kurs',
    Zielart.forumAntwort => 'Forumsantwort',
    Zielart.filter => 'Textfilter',
    Zielart.notenstufen => 'Notenstufen',
    Zielart.kursbadges => 'Kursbadges',
    Zielart.kursblock => 'Kursblöcke',
};

/// Eine vorbereitete Änderung an einem gelesenen Ordner: gegen den Stand in
/// Moodle geprüft, mit allem, was die Freigabe zeigt. Geschrieben ist noch
/// nichts -- so gehen eine Änderung (aendern) und mehrere mit einer Freigabe
/// (aendernMehrere) denselben Weg.
class Aenderung {
  Aenderung({
    required this.ordner,
    required this.quelle,
    required this.ziel,
    required this.lokal,
    required this.zuSchreiben,
    required this.neu,
    required this.geaendert,
    required this.dateien,
    required this.bereiche,
    required this.einstellungen,
    required this.vorab,
    required this.gruppenStand,
    required this.gruppenWahl,
    required this.wahlSoll,
    required this.limitHinweis,
    required this.wo,
    required this.einzelheiten,
    required this.vergleich,
    required this.gesetzt,
  });

  /// Wie der Aufrufer den Ordner genannt hat.
  final String ordner;
  final String quelle;
  final Formularziel ziel;
  final Map<String, String> lokal;
  final List<String> zuSchreiben;
  final Set<String> neu, geaendert;
  final Map<String, List<int>> dateien;
  final List<BereichAenderung> bereiche;
  final Map<String, Object?> einstellungen;
  final Formular vorab;

  /// Gruppeneinstellungen, wie Moodle sie beim Planen zeigte (vor der Änderung).
  /// `null` bedeutet, dass das Formular das Feld nicht anbietet (etwa `choicegroup`
  /// ohne Gruppenmodus/Gruppierung).
  final Map<String, String?> gruppenStand;

  /// Gruppeneinstellungen, wie sie nach der Änderung stehen sollen (Rücklesung).
  final Map<String, String?> gruppenWahl;

  /// Gruppenwahl: ausgewählte Gruppen und Limits, wie sie nach dem Speichern
  /// stehen sollen; Limits weichen nur ab, wenn `gruppenlimits` gesetzt ist.
  final Map<String, String> wahlSoll;
  final String? limitHinweis;

  /// ", Kurs 12 „…"" oder leer.
  final String wo;

  /// Je geschriebenes Feld, Datei, Bereich und Einstellung eine Zeile.
  final List<String> einzelheiten;
  final List<Zeile> vergleich;

  /// Die Einstellungen, probehalber am Formular vom Prüfen gesetzt: Label,
  /// vorher, nachher -- was die Lehrkraft bei einer Übergabe von Hand setzt.
  final List<Gesetzt> gesetzt;

  String get stand => p.join(quelle, '.stand');

  /// Die Felder, die diese Änderung im Formular [f] setzt.
  Set<String> aendert(Formular f) =>
      geaenderteFelder(f.form, einstellungen: einstellungen.keys, editoren: zuSchreiben);

  /// Die Namen der Dateien, die aus Dateibereichen verschwinden (Testziel).
  List<String> get entfernteDateien => [for (final b in bereiche) for (final k in b.weg) p.url.basename(k)];

  /// Whether this change can delete data of learners: then approval is asked at
  /// every level (E20).
  bool get loescht => loeschende(vorab.modul, gesetzt).isNotEmpty || tauschtPaket;

  /// Moodle resets what learners have begun once the package is another one.
  bool get tauschtPaket {
    final feld = artbeschreibung(vorab.modul)?.paket?.feld;
    return feld != null && bereiche.any((b) => b.feld == feld);
  }

  /// What disappears in Moodle, for the test mode (E20).
  List<String> get entfernt => [...entfernteDateien, for (final g in gesetzt) ...?g.entfernt];

  /// Die Aktivität, die sich ändert -- bei einem Buchkapitel das Buch; null
  /// bei Abschnitt und Frage. Danach richtet sich, ob die Änderung noch der
  /// Arbeitssitzung gehört ([fuellenAb]).
  int? get cmid => switch (ziel.art) {
    Zielart.aktivitaet || Zielart.inhalt => ziel.id,
    Zielart.buchkapitel => ziel.cmid,
    Zielart.abschnitt || Zielart.frage || Zielart.kategorie || Zielart.gruppierungen || Zielart.stackVarianten || Zielart.kurs || Zielart.forumAntwort || Zielart.filter || Zielart.notenstufen || Zielart.kursbadges || Zielart.kursblock => null,
  };

  String kopf({bool mitKurs = true}) =>
      '${_was(ziel, vorab)} „${vorab.name}" (${ziel.bezeichnung}${mitKurs ? wo : ''})';
}

/// Prüft einen Ordner gegen den Stand in Moodle und baut, was die Freigabe
/// zeigt. null: nichts geändert.
Future<Aenderung?> _vorbereiten(
  MoodleZugang moodle, {
  required String ordner,
  required String arbeitsordner,
  Map<String, Object?> einstellungen = const {},
  bool neuSpeichern = false,
  String? label,
}) async {
  final quelle = imArbeitsordner(ordner, arbeitsordner);
  final ziel = Formularziel.ausOrdner(quelle);
  final vorgang = Schreibdatensatz(moodle, ziel);
  if (vorgang.offen) throw MoodleFehler(vorgang.hinweis);
  final stand = p.join(quelle, '.stand');
  final gespeichert = gespeichertesFormular(stand);
  final gespeicherteFelder = gespeichert == null ? null : formularFelder(gespeichert);
  final gespeicherteArt = gespeicherteFelder == null ? null : wertIn(gespeicherteFelder, 'modulename');
  if (artenMit(Aendern.nurOptionen).contains(gespeicherteArt) &&
      _dateienGeaendert(quelle, stand)) {
    throw MoodleFehler('${typName(gespeicherteArt)}: Bilder und Dateien ändern wird nicht unterstützt. Nichts gespeichert.');
  }
  final lokal = felderIn(quelle);
  final alt = felderIn(stand);
  // Overall feedback: new ranges have no field yet, dropped ones lose their text.
  int? boundaryCount;
  if (einstellungen.containsKey(overallFeedbackKey) && alt.containsKey('feedbacktext[0]')) {
    boundaryCount = overallFeedbackBoundaries(einstellungen[overallFeedbackKey]).length;
    checkOverallFeedbackTexts({
      for (final e in lokal.entries)
        if (normalisiert(alt[e.key] ?? '') != normalisiert(e.value)) e.key: e.value,
    }, boundaryCount);
    // Files of dropped ranges may still lie in the folder; their images must
    // not count as part of this change.
    lokal.removeWhere((k, _) => (overallFeedbackRange(k) ?? 0) > boundaryCount!);
    for (var i = 0; i <= boundaryCount; i++) {
      alt.putIfAbsent('feedbacktext[$i]', () => '');
    }
  }
  final unbekannt = lokal.keys.where((k) => !alt.containsKey(k)).toList();
  if (unbekannt.isNotEmpty) {
    throw MoodleFehler(
      '${unbekannt.map((k) => '$k.html').join(", ")}: kein Editorfeld dieses Formulars '
      '(vorhanden: ${alt.keys.join(", ")}).',
    );
  }

  if (artenMit(Aendern.nurOptionen).contains(gespeicherteArt)) {
    String medien(String text) => html_parser.parseFragment(text)
        .querySelectorAll('img, iframe, video, audio, source, picture, object, embed, svg')
        .map((e) => e.outerHtml).join('\u0000');
    if (lokal.entries.any((e) =>
        (e.key != 'introeditor' && e.value != alt[e.key]) ||
        medien(e.value) != medien(alt[e.key] ?? ''))) {
      throw MoodleFehler('${typName(gespeicherteArt)}: Nur Beschreibungstext und normale Optionen; Bilder und Dateien ändern wird nicht unterstützt. Nichts gespeichert.');
    }
  }

  // Eingebundene Dateien einordnen.
  final namen = {for (final h in lokal.values) ...eingebunden(h)};
  final fehlend = [
    for (final n in namen)
      if (!File(lokaleDatei(p.join(quelle, 'dateien'), n)).existsSync()) n,
  ];
  if (fehlend.isNotEmpty) {
    throw MoodleFehler(
      'Im Quelltext eingebunden, aber nicht in dateien/: ${fehlend.join(", ")}',
    );
  }
  // Kein neuer Code im Text, und Elemente nur im abgeschotteten Rahmen, mit
  // dem Kopf der App -- eingesetzt, bevor verglichen wird (elemente.dart).
  // In einer Frage gibt es keine Elemente; dort zeichnet STACK.
  final istFrage = ziel.art == Zielart.frage;
  // The type in the folder is only a claim; [_pruefeStand] holds it against the
  // form in Moodle.
  final feldart = fieldKind(ziel, gespeicherteFelder == null ? null : wertIn(gespeicherteFelder, 'qtype'));
  final ordnerName = p.basename(quelle);
  // A block the app has just built itself from a script template (E51) is not
  // code of the AI.
  final text = codeImTextBefunde(
    {for (final e in lokal.entries) e.key: ScriptBlocks.without(e.value)},
    alt: alt,
    feldart: feldart,
    ort: (k) => label == null ? '$ordnerName/$k.html' : '$label, $ordnerName/$k.html',
    ordner: ordnerName,
    modul: ziel.art == Zielart.aktivitaet ? gespeicherteArt : null,
  );
  final codeBefunde = [...text];
  codeBefunde.addAll(elementeVorbereiten(quelle, lokal, elementKopfFuer(moodle), stand: stand, feldart: feldart));
  final neu = <String>{}, geaendert = <String>{};
  final dateien = <String, List<int>>{};
  for (final n in namen) {
    final b = await File(lokaleDatei(p.join(quelle, 'dateien'), n)).readAsBytes();
    dateien[n] = b;
    final s = File(lokaleDatei(p.join(stand, 'dateien'), n));
    if (!await s.exists()) {
      neu.add(n);
    } else if (!gleicheBytes(b, await s.readAsBytes())) {
      geaendert.add(n);
    }
  }
  // Geschrieben wird ein Feld, wenn sein Text sich geändert hat oder eine
  // darin eingebundene Datei neu oder geändert ist.
  final zuSchreiben = [
    for (final e in lokal.entries)
      if (normalisiert(alt[e.key]!) != normalisiert(e.value) ||
          eingebunden(e.value)
              .any((n) => neu.contains(n) || geaendert.contains(n)))
        e.key,
  ];
  // Ein Feld, das geschrieben wird, darf keinen Formelfehler haben -- auch
  // keinen, der schon in Moodle stand (formeln.dart).
  formelnPruefen({for (final k in zuSchreiben) k: ScriptBlocks.without(lokal[k]!)});
  // In einer Frage wirken STACK-Blöcke; nichts davon darf von außen laden
  // (stack_skripte.dart).
  if (istFrage) {
    stackSkriptePruefen({for (final k in zuSchreiben) k: lokal[k]!});
  }
  final nichtMehr = {
    for (final h in alt.values) ...eingebunden(h),
  }.difference(namen).toList()..sort();

  final lokaleBereiche = bereicheIn(quelle);
  final standBereiche = bereicheIn(stand);
  final bereiche = [
    for (final b in {...lokaleBereiche.keys, ...standBereiche.keys})
      BereichAenderung(
        b,
        lokaleBereiche[b] ?? const {},
        standBereiche[b] ?? const {},
      ),
  ].where((b) => !b.leer).toList();
  // The type's package is exchanged, never removed or joined by a second file.
  final paketAenderung = [
    for (final b in bereiche)
      if (b.feld == artbeschreibung(gespeicherteArt)?.paket?.feld) b,
  ];
  for (final b in paketAenderung) {
    paketPruefen(gespeicherteArt!, b.lokal);
  }
  final mitCode = paketAenderung.isNotEmpty && artbeschreibung(gespeicherteArt)!.paket!.mitCode;
  // Checked before anyone is asked about the code, and once more with the form.
  if (mitCode) scormAustauschPruefen(moodle, ziel.id);
  // Kein Code in einer neuen oder geänderten Datei, die kein Element ist;
  // was schon in Moodle stand, bleibt (elemente.dart).
  final elemente = {
    for (final h in lokal.values)
      for (final r in elementRahmen(h, feldart: feldart)) r.datei,
  };
  codeBefunde.addAll(dateienBefunde({
    for (final n in [...neu, ...geaendert])
      if (!elemente.contains(n)) '$ordnerName/dateien/$n': dateien[n]!,
    for (final b in bereiche)
      for (final k in [...b.neu, ...b.geaendert])
        '$ordnerName/bereiche/${b.feld}$k': b.lokal[k]!,
  }, ordner: ordnerName));
  if (mitCode) {
    final b = paketAenderung.single;
    codeBefunde.add(paketBefund('$ordnerName/bereiche/${b.feld}${b.lokal.keys.single}', ordnerName));
  }
  // Eine neue oder geänderte Elementdatei hinter einem Rahmen ohne Abschottung
  // (in einer Frage: hinter jedem Rahmen) ist ein Befund, auch wenn der Rahmen
  // schon in Moodle stand -- die frühere Zustimmung galt der früheren Datei.
  codeBefunde.addAll(elementDateiRahmenBefunde(
    lokal,
    {...neu, ...geaendert},
    alt: alt,
    feldart: feldart,
    ordner: ordnerName,
  ));

  if (zuSchreiben.isEmpty &&
      bereiche.isEmpty &&
      einstellungen.isEmpty &&
      !neuSpeichern) {
    return null;
  }
  // Die Schranke für Code und Elemente, bevor etwas an Moodle geht (auch das
  // Holen des Formulars unten ist nur Lesen; geschrieben wird erst nach der
  // Freigabe). Ohne Codeausnahme bricht sie ab.
  await codeSchranke(codeBefunde, codeMeldung);

  // Prüfen, bevor gefragt wird -- und die Einstellungen probehalber setzen:
  // Unbekanntes fällt hier auf, nicht erst nach der Freigabe.
  final vorab = await formularHolen(moodle, ziel.adresse);
  _pruefeStand(
    vorab,
    ziel,
    stand,
    alt,
    bereiche.map((b) => b.feld),
    einstellungen.keys,
    nurGruppeneinstellungen:
        zuSchreiben.isEmpty &&
        bereiche.isEmpty &&
        neu.isEmpty &&
        geaendert.isEmpty &&
        nichtMehr.isEmpty &&
        !neuSpeichern,
  );
  if (ziel.art == Zielart.aktivitaet) {
    einstellungenZulassen(vorab.modul, vorab.form, einstellungen.keys,
        url: '${moodle.basis}/course/modedit.php?update=${ziel.id}', bereiche: bereiche.map((b) => b.feld));
  }
  if (vorab.modul == 'scorm' && ziel.art == Zielart.aktivitaet) {
    scormSpeichernPruefen(vorab.felder);
    if (mitCode) scormAustauschPruefen(moodle, ziel.id, vorab.form, vorab.felder);
  }
  // Visible once means learners may have worked with it.
  if (ziel.art == Zielart.aktivitaet &&
      (wertIn(vorab.felder, 'visible') != '0' || einstellungen.containsKey('visible'))) {
    moodle.gezeigt.add(ziel.id);
  }
  await _pruefeNeuesteVersion(moodle, ziel, vorab);
  // Fehlt ein Gruppenfeld im Formular (Upstream-choicegroup ohne FEATURE_GROUPS /
  // FEATURE_GROUPINGS), bleibt der Wert null statt '' -- alle drei Prüfstellen
  // vergleichen so einheitlich gegen wertIn, und ein neu auftauchendes oder
  // verschwindendes Feld bricht weiter sicher ab.
  String? droppedRangesHint;
  final gruppenStand = <String, String?>{
    if (artenMit(Aendern.nurGruppen).contains(vorab.modul) || vorab.modul == 'choicegroup')
      for (final k in gruppenFelder) k: wertIn(vorab.felder, k),
  };
  gruppierungPruefen(vorab.form, einstellungen['groupingid'], vorab.kurs);
  final probeFelder = [...vorab.felder];
  final probeSetzen = einstellungenSetzen(vorab.form, probeFelder, einstellungen);
  if (vorab.modul == 'assign' && (zuSchreiben.contains('introeditor') || einstellungen.isNotEmpty)) {
    checkSubmissionBlockSetup(vorab.form, probeFelder, lokal['introeditor'] ?? '', (file) => _elementText(dateien[file]));
  }
  if (ziel.art == Zielart.aktivitaet) {
    loeschenZulassen(vorab.modul, vorab.form, probeSetzen, probeFelder,
        url: '${moodle.basis}/course/modedit.php?update=${ziel.id}');
  }
  // Nur Hochladen braucht den passenden Modus; lokales Aufräumen ist erlaubt.
  sebPruefen(probeFelder, [for (final b in bereiche) if (b.neu.isNotEmpty || b.geaendert.isNotEmpty) b.feld]);
  if (boundaryCount != null) {
    final dropped = [
      for (final e in alt.entries)
        if (overallFeedbackRange(e.key) case final i? when i > boundaryCount && e.value.trim().isNotEmpty) i + 1,
    ]..sort();
    if (dropped.isNotEmpty) {
      droppedRangesHint = 'Gesamtfeedback: Stufe ${dropped.join(', ')} entfällt samt Text.';
    }
  }
  final gruppenWahl = <String, String?>{
    if (artenMit(Aendern.nurGruppen).contains(vorab.modul) || vorab.modul == 'choicegroup')
      for (final k in gruppenFelder) k: wertIn(probeFelder, k),
  };
  final wahlSoll = wahlgruppenWerte(probeFelder);
  final kurs = vorab.kurs;
  final wo = kurs == null ? '' : ', ${await kursBezeichnung(moodle, kurs)}';

  final vergleich = <Zeile>[];
  final einzelheiten = <String>[?droppedRangesHint];
  for (final k in zuSchreiben) {
    final v = zeilenVergleich(normalisiert(ScriptBlocks.summarized(alt[k]!)), normalisiert(ScriptBlocks.summarized(lokal[k]!)));
    einzelheiten.add(
      '$k: ${v.gleich ? "Text unverändert" : "${v.neu} Zeile(n) neu, ${v.weg} Zeile(n) weg"}',
    );
    if (!v.gleich) {
      vergleich
        ..add(Zeile(ZeilenArt.ausgelassen, '──── $k ────'))
        ..addAll(v.zeilen);
    }
  }
  if (neu.isNotEmpty) einzelheiten.add('Neue Dateien: ${neu.join(", ")}');
  if (geaendert.isNotEmpty) {
    einzelheiten.add(
      'Geänderte Dateien (werden ersetzt): ${geaendert.join(", ")}',
    );
  }
  // Ein Element ist Code, der bei jedem Betrachter läuft: Die Freigabe zeigt
  // seine Zeilen wie die einer Seite, nicht nur den Namen.
  for (final n in [...geaendert, ...neu].where(istElementdatei)) {
    final s = File(lokaleDatei(p.join(stand, 'dateien'), n));
    final vorher = s.existsSync() ? alsText(await s.readAsBytes()) : '';
    final jetzt = alsText(dateien[n]!);
    if (vorher == null || jetzt == null) continue;
    final v = zeilenVergleich(vorher, jetzt);
    if (v.gleich) continue;
    vergleich
      ..add(Zeile(ZeilenArt.ausgelassen, '──── dateien/$n ────'))
      ..addAll(v.zeilen);
  }
  if (nichtMehr.isNotEmpty) {
    einzelheiten.add(
      'Nicht mehr eingebunden (bleiben in Moodle gespeichert): ${nichtMehr.join(", ")}',
    );
  }
  if (sebDateiEntfaellt(vorab.felder, probeFelder, vorab.bereiche)) {
    einzelheiten.add('Die hochgeladene .seb-Datei wird von Moodle entfernt (nur im Modus 3 bleibt sie).');
  }
  for (final b in bereiche) {
    einzelheiten.add('Dateibereich ${b.feld}: ${b.beschreibung()}');
    // Bei einer Textdatei zeigt die Freigabe auch, welche Zeilen sich ändern.
    // „ersetzt: CLAUDE.md" allein sagt der Lehrkraft nicht, was sie freigibt;
    // der Zeilenvergleich ist bei einer Seite die eigentliche Kontrolle, und
    // eine Datei ist nicht weniger wert. Bilder, Schriften und große Dateien
    // bleiben bei Name und Größe.
    for (final n in [...b.geaendert, ...b.neu]) {
      final jetzt = alsText(b.lokal[n]!);
      final vorher = b.stand.containsKey(n) ? alsText(b.stand[n]!) : '';
      if (jetzt == null || vorher == null) continue;
      final v = zeilenVergleich(vorher, jetzt);
      if (v.gleich) continue;
      vergleich
        ..add(Zeile(ZeilenArt.ausgelassen, '──── ${b.feld}$n ────'))
        ..addAll(v.zeilen);
    }
  }
  final ungeprueft = ohneGepruefteWirkung(vorab.modul, einstellungen.keys);
  for (final s in probeSetzen) {
    einzelheiten.add('Einstellung ${s.freigabe}${ungeprueft.contains(s.schluessel) ? ' (Wirkung nicht geprüft)' : ''}');
  }
  for (final s in probeSetzen) {
    if (s.entfernt case final weg? when weg.isNotEmpty) einzelheiten.add('Entfernt: ${weg.join(', ')}');
  }
  if (ziel.art == Zielart.aktivitaet) einzelheiten.addAll(folgen(vorab.modul, probeSetzen));
  if (vorab.modul == 'forum' && wertIn(probeFelder, 'type') == 'single') einzelheiten.add(singleDiscussionNote);
  if (paketAenderung.isNotEmpty) {
    final paket = artbeschreibung(vorab.modul)!.paket!;
    einzelheiten.addAll([paket.hinweis, paket.austausch]);
  }
  if (vorab.modul == 'subcourse') {
    if (targetCourseText(vorab.form, probeFelder) case final target?) einzelheiten.add('Zielkurs: $target');
  }
  final limitHinweis = _limitHinweis(vorab.modul, einstellungen, probeFelder);
  if (limitHinweis != null) einzelheiten.add(limitHinweis);
  if (einstellungen.containsKey(gruppenauswahlSchluessel)) {
    final weg = abgewaehlteGruppen(vorab.form, probeFelder);
    if (weg.isNotEmpty) {
      einzelheiten.add('Aus der Auswahl fallen: ${weg.join(', ')} -- dort nicht mehr wählbar; '
          'die Gruppen selbst bleiben im Kurs.');
    }
  }
  if (neuSpeichern &&
      zuSchreiben.isEmpty &&
      bereiche.isEmpty &&
      probeSetzen.isEmpty) {
    einzelheiten.add(
      'Unverändert neu speichern (Moodle prüft dabei, was es nur im Formular prüft).',
    );
  }
  if (ziel.art == Zielart.frage) {
    einzelheiten.add('Moodle legt dafür eine neue Version der Frage an.');
  }

  return Aenderung(
    ordner: ordner,
    quelle: quelle,
    ziel: ziel,
    lokal: lokal,
    zuSchreiben: zuSchreiben,
    neu: neu,
    geaendert: geaendert,
    dateien: dateien,
    bereiche: bereiche,
    einstellungen: einstellungen,
    vorab: vorab,
    gruppenStand: gruppenStand,
    gruppenWahl: gruppenWahl,
    wahlSoll: wahlSoll,
    limitHinweis: limitHinweis,
    wo: wo,
    einzelheiten: einzelheiten,
    vergleich: vergleich,
    gesetzt: probeSetzen,
  );
}

/// Prüft einen gelesenen Ordner gegen Moodle und baut die Änderung samt dem, was eine
/// Freigabe zeigt; geschrieben wird nichts. null: nichts zu ändern. Für Werkzeuge, die
/// den Ordner wie [aendern] schreiben, aber vorher selbst begrenzen, was er enthalten darf
/// (anhaenge_reparieren). Innerhalb der [ordnerSperre] des Ordners aufrufen.
Future<Aenderung?> aenderungVorbereiten(
  MoodleZugang moodle, {
  required String ordner,
  required String arbeitsordner,
}) => _vorbereiten(moodle, ordner: ordner, arbeitsordner: arbeitsordner);

/// Schreibt eine mit [aenderungVorbereiten] gebaute und freigegebene Änderung: frisches
/// Formular, erneute Prüfung des Stands, Schreiben, Rückleseprobe. Innerhalb der
/// [ordnerSperre] des Ordners aufrufen. Bei einem Schutzdienst wirft es [SchutzPruefung].
Future<(String, bool)> aenderungSchreiben(
  MoodleZugang moodle,
  Aenderung a,
  String arbeitsordner,
) => _schreibenOhneSperre(moodle, a, arbeitsordner);

/// Schreibt eine freigegebene Änderung -- mit frischem Formular, denn die
/// Freigabe kann gedauert haben; der Stand wird dabei noch einmal geprüft --
/// und liest zurück. Gibt den Bericht und das Ergebnis der Rückleseprobe.
/// Innerhalb der [ordnerSperre] des Ordners aufrufen.
Future<(String, bool)> _schreibenOhneSperre(
  MoodleZugang moodle,
  Aenderung a,
  String arbeitsordner,
) async {
  final vorgang = Schreibdatensatz(moodle, a.ziel);
  return ordnerSperre(vorgang.sperrpfad, () async {
    if (vorgang.offen) return (vorgang.hinweis, false);
    try {
      final ergebnis = await _schreibenMitProbe(
        moodle,
        a,
        arbeitsordner,
        vorgang,
      );
      if (ergebnis.$2) {
        vorgang.abschliessen();
        return ergebnis;
      }
      // Die Rückleseprobe hat gelesen und Abweichungen gefunden: Der Stand
      // in Moodle ist bekannt, der Ausgang nicht unklar. Der Vorgang bleibt
      // dokumentiert, sperrt aber nicht; vor jeder weiteren Änderung wird
      // frisch gelesen (E17).
      vorgang.rueckgelesen();
      return (
        '${ergebnis.$1}\nMoodle zeigt einen abweichenden Stand (verified: false). '
            'Frisch lesen und neu planen; der Ordner zeigt den gelesenen Stand.',
        false,
      );
    } catch (e) {
      // Vor dem letzten POST gibt es noch keinen Vorgang. Nach seinem Beginn
      // ist auch ein Fehler beim Rücklesen kein Nachweis eines Misserfolgs.
      if (vorgang.offen) {
        return (
          '${vorgang.hinweis}\nUrsache: ${e is MoodleFehler ? e.meldung : e.runtimeType}',
          false,
        );
      }
      rethrow;
    }
  });
}

/// Eine Frage: Die gelesene questionid muss noch die neueste Version sein. Das
/// Formular einer alten Version bleibt unverändert, [_pruefeStand] allein
/// überschriebe die neuere (A3).
Future<void> _pruefeNeuesteVersion(MoodleZugang moodle, Formularziel ziel, Formular formular) async {
  if (ziel.art != Zielart.frage) return;
  // „<kategorie>,<kontext>"; nicht jeder Fragetyp führt das Feld, dann alle der Reihe nach.
  final kategorie = int.tryParse(wertIn(formular.felder, 'category')?.split(',').first ?? '');
  if (await neuesteFragen(moodle, ziel.cmid!, zuerst: kategorie).any((f) => f.id == ziel.id)) return;
  throw MoodleFehler('Nichts gespeichert: ${ziel.bezeichnung} ist nicht die neueste Version einer Frage dieser '
      'Sammlung (inzwischen neu gespeichert, verborgen oder verschoben). Mit fragen_lesen neu lesen, die aktuelle '
      'questionid mit frage_lesen holen und die Änderung dort wiederholen. '
      'Fehlt sie dort, ist sie verborgen oder weg: das der Lehrkraft sagen.');
}

/// Prüft den geplanten Stand ohne Mutation, im Stapel auch vor dem ersten POST.
void _pruefeAenderungsStand(Formular f, Aenderung a) {
  _pruefeStand(
    f,
    a.ziel,
    a.stand,
    felderIn(a.stand),
    a.bereiche.map((b) => b.feld),
    a.einstellungen.keys,
    nurGruppeneinstellungen:
        artenMit(Aendern.nurGruppen).contains(a.vorab.modul) &&
        a.zuSchreiben.isEmpty &&
        a.bereiche.isEmpty &&
        a.neu.isEmpty &&
        a.geaendert.isEmpty,
  );
  // Vor der Mutation: Moodle zeigt noch den Stand von der Planung.
  if (a.gruppenStand.entries.any((e) => wertIn(f.felder, e.key) != e.value)) {
    throw MoodleFehler('${typName(a.vorab.modul)}: Die Gruppeneinstellungen haben sich seit dem Planen geändert. Nichts gespeichert; neu lesen und planen.');
  }
}

Future<(Formular, List<Gesetzt>)> _formularFuerAenderungPruefen(
  MoodleZugang moodle,
  Aenderung a,
) async {
  // Vor dem Formular: Hält ein Schutzdienst dessen Abruf an, ist vor der Übergabe geprüft.
  await _pruefeNeuesteVersion(moodle, a.ziel, a.vorab);
  var f = await formularHolen(moodle, a.ziel.adresse);
  _pruefeAenderungsStand(f, a);
  f = await withRepeatedFields(moodle, f, a.einstellungen, onUnclear: () {
    final datensatz = Schreibdatensatz(moodle, a.ziel);
    if (!datensatz.offen) datensatz.beginnen(schreibStand(a.stand), _nachherStand(a, const {}, a.gesetzt));
    return datensatz.hinweis;
  });
  final gesetzt = einstellungenSetzen(f.form, f.felder, a.einstellungen);
  if (a.ziel.art == Zielart.aktivitaet) {
    loeschenZulassen(a.vorab.modul, f.form, gesetzt, f.felder, url: '${moodle.basis}/course/modedit.php?update=${a.ziel.id}');
  }
  // Nach der Mutation: der Name ist jetzt auf eine ID aufgelöst; passt sie nicht zur geplanten, wird nichts gespeichert.
  if (a.gruppenWahl.entries.any((e) => wertIn(f.felder, e.key) != e.value)) {
    throw MoodleFehler('${typName(a.vorab.modul)}: Die freigegebene Gruppenwahl hat sich seit der Freigabe geändert. Nichts gespeichert; neu lesen und planen.');
  }
  if (a.vorab.modul == 'choicegroup' && !gleicheWerte(a.wahlSoll, wahlgruppenWerte(f.felder))) {
    throw MoodleFehler('Gruppenwahl: Die freigegebene Gruppenauswahl mit ihren Limits passt nicht mehr zu den Gruppen. Nichts gespeichert; neu lesen und planen.');
  }
  return (f, gesetzt);
}

Map<String, String> _nachherStand(
  Aenderung a,
  Map<String, String> geschrieben,
  List<Gesetzt> gesetzt,
) {
  final nachher = {...schreibStand(a.stand)};
  for (final e in geschrieben.entries) {
    nachher['text:${e.key}.html'] = schreibPruefsumme(normalisiert(e.value));
  }
  nachher.removeWhere((k, _) => k.startsWith('datei:dateien/'));
  for (final e in a.dateien.entries) {
    nachher['datei:dateien/${e.key}'] = sha256.convert(e.value).toString();
  }
  for (final b in a.bereiche) {
    nachher.removeWhere((k, _) => k.startsWith('datei:bereiche/${b.feld}/'));
    for (final e in b.lokal.entries) {
      final pfad = e.key.split('/').where((s) => s.isNotEmpty).join('/');
      nachher['datei:bereiche/${b.feld}/$pfad'] = sha256.convert(e.value).toString();
    }
  }
  for (final e in gesetzt) {
    nachher['einstellung:${e.schluessel}'] = schreibPruefsumme(ohneMarken(e.auswahlwert ?? e.nachher));
  }
  if (a.einstellungen.containsKey(overallFeedbackKey)) {
    final count = overallFeedbackBoundaries(a.einstellungen[overallFeedbackKey]).length;
    nachher.removeWhere((k, _) => (overallFeedbackRange(k.replaceAll(RegExp(r'^text:|\.html$'), '')) ?? 0) > count);
    for (var i = 0; i <= count; i++) {
      nachher.putIfAbsent('text:feedbacktext[$i].html', () => schreibPruefsumme(''));
    }
  }
  return nachher;
}

Future<Probe> _rueckleseProbe(
  Aenderung a,
  FormularGelesen g, {
  required Map<String, String> felder,
  required List<Gesetzt> gesetzt,
  required int? neueId,
  required Formular? gesendet,
  bool erwarteNeueVersion = true,
}) async {
  final probe = await zuruecklesen(
    g,
    felder: felder,
    dateien: a.dateien,
    bereiche: {for (final b in a.bereiche) b.feld: b.lokal},
    einstellungen: gesetzt,
    // Der Name ist immer zu prüfen: Wer unverändert neu speichert, hat sonst
    // nichts, was die Probe vergleicht, und „verified: true" hieße 0 von 0.
    // Nicht, wenn Einstellungen gesetzt sind -- eine davon kann der Name sein.
    name: a.einstellungen.isEmpty ? a.vorab.name : null,
  );
  // Ohne neue Version läse die Probe die alte und fände dort den alten Stand.
  if (a.ziel.art == Zielart.frage && erwarteNeueVersion) {
    probe.pruefe(neueId != null, 'neue Version der Frage (lastchanged fehlt)');
  }
  if (a.gruppenWahl.isNotEmpty) {
    final rueckWerte = g.werte;
    probe.pruefe(
        g.modul == a.vorab.modul &&
            g.kurs == a.vorab.kurs &&
            (a.einstellungen.containsKey('name') || g.name == a.vorab.name),
        '${typName(a.vorab.modul)}: Aktivitätsart, Kurs und Name');
    for (final e in a.gruppenWahl.entries) {
      probe.pruefe(
          wertIn(rueckWerte, e.key) == e.value,
          '${typName(a.vorab.modul)}: exakter Wert ${e.key}');
    }
  }
  // Alle übrigen Einstellungen einer Aktivität stehen wie vor dem Speichern.
  if (a.ziel.art == Zielart.aktivitaet) {
    final f = gesendet;
    final anders = g.werte.isEmpty || f == null
        ? ['Formular fehlt']
        : uebrigeFelderAbweichung(formularFelder(f.form), g.werte,
            aendert: a.aendert(f), bereiche: f.bereiche.keys.toSet());
    probe.pruefe(g.modul == a.vorab.modul && g.kurs == a.vorab.kurs, 'Aktivitätsart und Kurs unverändert');
    probe.pruefe(
        anders.isEmpty,
        'übrige Felder unverändert${anders.isEmpty ? '' : ' (abweichend: '
            '${f == null ? anders.join(', ') : abweichungsText(f.form, anders, nachher: g.einstellungen)})'}');
  }
  if (a.vorab.modul == 'subcourse' && !a.einstellungen.containsKey(targetCourseKey)) {
    probe.pruefe(
        wertIn(g.werte, targetCourseKey) == wertIn(a.vorab.felder, targetCourseKey), 'Zielkurs unverändert');
  }
  if (a.vorab.modul == 'choicegroup') {
    probe.pruefe(
        g.werte.isNotEmpty && gleicheWerte(a.wahlSoll, wahlgruppenWerte(g.werte)),
        a.einstellungen.containsKey(gruppenauswahlSchluessel)
            ? 'Gruppenauswahl und Gruppenlimits wie verlangt'
            : a.einstellungen.containsKey(gruppenlimitsSchluessel)
            ? 'Gruppenauswahl unverändert, Gruppenlimits wie verlangt'
            : 'Gruppenauswahl und Gruppenlimits unverändert');
  }
  return probe;
}

Future<(String, bool)> _schreibenMitProbe(
  MoodleZugang moodle,
  Aenderung a,
  String arbeitsordner,
  Schreibdatensatz vorgang,
) async {
  Formular? gesendet;
  Future<(Map<String, String>, List<Gesetzt>, Antwort)> schreiben() async {
    final (f, gesetzt) = await _formularFuerAenderungPruefen(moodle, a);
    final geschrieben = <String, String>{};
    for (final k in a.zuSchreiben) {
      geschrieben[k] = await feldSetzen(moodle, f, k, a.lokal[k]!, {
        ...a.neu,
        ...a.geaendert,
      }, dateien: a.dateien);
    }
    for (final b in a.bereiche) {
      await bereichSetzen(moodle, f, b);
    }
    final vorher = schreibStand(a.stand);
    final nachher = _nachherStand(a, geschrieben, gesetzt);
    vorgang.beginnen(vorher, nachher);
    gesendet = f;
    final Antwort antwort;
    try {
      antwort = await absenden(moodle, f, aendert: a.aendert(f));
    } on SitzungAbgelaufen {
      vorgang.verwerfen();
      rethrow;
    } on SsoSitzungAbgelaufen {
      // Moodle hat das Formular zur Anmeldeseite geschickt: nichts gespeichert.
      vorgang.verwerfen();
      rethrow;
    } on SchutzPruefung {
      vorgang.verwerfen();
      rethrow;
    } on FormularAbgelehnt {
      vorgang.verwerfen();
      rethrow;
    } on AnfrageGesperrt {
      // Moodle hat die Anfrage nie gesehen.
      vorgang.verwerfen();
      rethrow;
    } on NichtAngemeldet {
      vorgang.verwerfen();
      rethrow;
    }
    return (geschrieben, gesetzt, antwort);
  }

  (Map<String, String>, List<Gesetzt>, Antwort) ergebnis;
  try {
    ergebnis = await schreiben();
  } on SitzungAbgelaufen {
    ergebnis = await schreiben();
  }
  final (geschrieben, gesetzt, antwort) = ergebnis;

  // Zurücklesen. Eine Frage hat danach eine neue Version mit neuer id --
  // Moodle leitet auf die Fragenliste; die neue id steht nicht in der
  // Umleitung. Fragen liest frage_lesen über die Sachnummer neu.
  var zurueck = a.ziel;
  int? neueId;
  if (a.ziel.art == Zielart.frage) {
    neueId = int.tryParse(
      moodle.umleitungsziel(antwort)?.queryParameters['lastchanged'] ?? '',
    );
    if (neueId != null) zurueck = Formularziel.frage(a.ziel.cmid!, neueId);
  }
  final g = await formularLesenOhneSperre(moodle, zurueck, arbeitsordner);
  final probe = await _rueckleseProbe(
    a,
    g,
    felder: geschrieben,
    gesetzt: gesetzt,
    neueId: neueId,
    gesendet: gesendet,
  );
  final text = [
    'Gespeichert: ${_was(a.ziel, a.vorab)} „${g.name}" (${zurueck.bezeichnung}${a.wo}).',
    if (a.zuSchreiben.isNotEmpty) 'Felder: ${a.zuSchreiben.join(", ")}.',
    if (a.neu.isNotEmpty || a.geaendert.isNotEmpty)
      'Dateien ersetzt/neu: ${[...a.geaendert, ...a.neu].join(", ")}.',
    for (final b in a.bereiche) 'Dateibereich ${b.feld}: ${b.beschreibung()}.',
    if (gesetzt.isNotEmpty) 'Einstellungen: ${gesetzt.join("; ")}.',
    probe.text,
    ?a.limitHinweis,
    'Der Ordner ${g.ordner} zeigt jetzt den neuen Stand.',
  ].join('\n');
  return (text, probe.ok);
}

/// Hält ein Schutzdienst das Anlegen an, legt die App mit diesem Platzhalter
/// an und übergibt den Inhalt danach ([inhaltUebergeben]): Angehalten wird
/// wegen des Textes, nicht wegen des Anlegens. Je eingebundene Datei ein
/// Link auf sie -- so liegen Bilder und Elemente schon in Moodle, und der
/// übergebene Text findet sie (fuerBrowser). Leere Felder bleiben leer.
Map<String, String> platzhalterFelder(Map<String, String> felder) => {
  for (final e in felder.entries)
    e.key: e.value.trim().isEmpty
        ? e.value
        : '<p>Inhalt folgt.</p>${[for (final n in eingebunden(e.value)) '<p><a href="@@PLUGINFILE@@/$n">$n</a></p>'].join()}',
};

/// Nach dem Anlegen mit Platzhalter: den eigentlichen Inhalt an die Lehrkraft
/// übergeben, wie bei aendern. Gelesen wird frisch, damit Stand und Dateien
/// aus Moodle kommen; der Inhalt kommt in den gelesenen Ordner. Lässt die
/// Lehrkraft es bleiben, steht das Objekt mit Platzhalter verborgen im Kurs --
/// die App löscht es nicht ungefragt, das entscheidet die Lehrkraft.
Future<String> inhaltUebergeben(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required Formularziel ziel,
  required Map<String, String> felder,
  required String arbeitsordner,
  required SchutzPruefung fehler,
  required String angelegt,
}) async => (await _inhaltUebergebenMitErgebnis(moodle, freigaben, ziel: ziel,
    felder: felder, arbeitsordner: arbeitsordner, fehler: fehler, angelegt: angelegt)).$1;

Future<(String, bool)> _inhaltUebergebenMitErgebnis(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required Formularziel ziel,
  required Map<String, String> felder,
  required String arbeitsordner,
  required SchutzPruefung fehler,
  required String angelegt,
}) => ordnerSperre(ordnerSchluessel(ziel, arbeitsordner), () async {
  final g = await formularLesenOhneSperre(moodle, ziel, arbeitsordner);
  for (final e in felder.entries) {
    await File(p.join(g.ordner, '${e.key}.html'))
        .writeAsString(e.value, encoding: utf8);
  }
  final Aenderung? a;
  try {
    a = await _vorbereiten(
      moodle,
      ordner: g.ordner,
      arbeitsordner: arbeitsordner,
    );
  } on MoodleFehler catch (x) {
    // Das Objekt steht schon mit Platzhalter im Kurs: Der Fehler (auch eine
    // abgelehnte Codewarnung) darf das nicht verschweigen.
    throw MoodleFehler('${x.meldung}\n$angelegt\nMIT PLATZHALTER: Der Inhalt ist nicht gespeichert; das Objekt '
        'steht weiter mit Platzhalter im Kurs. Die Lehrkraft fragen, ob es gelöscht werden soll; nicht '
        'ungefragt löschen.');
  }
  if (a == null) return ('$angelegt\nDer Inhalt steht schon so in Moodle.', true);
  final (text, ok) = await _uebergeben(
    moodle,
    freigaben,
    a,
    arbeitsordner,
    fehler,
  );
  return ([
    '$angelegt\nMIT PLATZHALTER: Der Schutzdienst vor Moodle hat das Anlegen mit diesem Inhalt '
        'angehalten; angelegt ist es mit „Inhalt folgt.", der Inhalt ging an die Lehrkraft.',
    text,
    if (!ok)
      '${a.kopf()} steht weiter mit Platzhalter im Kurs. Die Lehrkraft fragen, ob es gelöscht '
          'werden soll; nicht ungefragt löschen.',
  ].join('\n'), ok);
});

/// Die Adresse, unter der die Lehrkraft das Formular [ziel] bei einer Übergabe
/// im Browser öffnet. Null, wenn [ziel] keines hat: Seine Adresse ist dann nur
/// eine Kennung (`inhalt:cmid=5`) und liegt nicht in der Instanz.
@visibleForTesting
Uri? uebergabeAdresse(Instanzadresse instanz, Formularziel ziel) {
  final roh = instanz.absolut(ziel.adresse);
  if (instanz.relativ(roh) == null) return null;
  return Uri.parse(roh);
}

/// Hält ein Schutzdienst das Speichern an (SchutzPruefung), kann die App es
/// nicht -- die Lehrkraft im Browser schon: Sie besteht die Prüfung selbst,
/// so wie der Betreiber es vorsieht (E34). Der Dialog öffnet das Formular und
/// legt je geändertes Editorfeld den Inhalt als HTML und als Text in die
/// Zwischenablage; Strg+A, Strg+V in der gewöhnlichen Editoransicht behält
/// Kästen, Tabellen, Bilder und Code-Blöcke (gemessen). Wo die Zwischenablage
/// kein HTML trägt (zwischenablageMitHtml), liegt der Quelltext als Text
/// darin, und die Lehrkraft fügt ihn in der Quelltextansicht des Editors ein.
///
/// Neue Dateien zieht die Lehrkraft aus neue-dateien/ in den Editor,
/// geänderte Einstellungen setzt sie von Hand; beides hakt sie ab. Ersetzte
/// Dateien, Dateibereiche, Gruppeneinstellungen und neue Elemente gehen nicht
/// (siehe ungeeignet), dann sagt die Antwort nur, was in Moodle von Hand zu
/// tun bleibt (A6). Bilder, die schon in Moodle stehen, gehen mit
/// (fuerBrowser; Moodle ordnet `@@PLUGINFILE@@/<name>` beim Speichern aus dem
/// Browser der Datei zu, gemessen).
///
/// „Im Browser gespeichert" heißt, die Lehrkraft sagt, sie habe gespeichert;
/// die Probe liest danach zurück (verified wie sonst auch, A3), bei einer
/// Frage die neue Version. Gibt den Bericht und ob Moodle den übergebenen
/// Stand zeigt -- ein Stapel (aendernMehrere) schreibt nur dann weiter.
/// [stelle]: „Seite 2 von 5".
///
/// Nur innerhalb der [ordnerSperre] des Ordners aufrufen: Gelesen wird ohne
/// Sperre (formularLesenOhneSperre).
Future<(String, bool)> _uebergeben(
  MoodleZugang moodle,
  Freigaben freigaben,
  Aenderung a,
  String arbeitsordner,
  SchutzPruefung e, {
  String? stelle,
}) async {
  final felder = {for (final k in a.zuSchreiben) k: a.lokal[k]!};
  // Eine Datei gleichen Namens zu ersetzen hieße, im Editor erst die alte zu
  // löschen, sonst legt Moodle „name (1).png" an; ein Dateibereich hat einen
  // eigenen Dateimanager. Beides wäre von Hand fehleranfällig -- dafür nur
  // die genaue Auskunft, was wohin gehört. Neue Dateien dagegen zieht die
  // Lehrkraft in den Editor, und Moodle legt sie unter ihrem Namen ab
  // (gemessen); ein Element nicht, das bände der Editor als Link ein, nicht
  // im abgeschotteten Rahmen (E22). Die Gruppeneinstellungen liest die Probe
  // unten nicht von Hand Gesetztem zurück, also gehen sie nicht mit.
  final elemente = [
    for (final n in a.neu)
      if (istElementdatei(n)) n,
  ];
  final ungeeignet = [
    if (elemente.isNotEmpty) 'neue interaktive Elemente ${elemente.join(", ")}',
    if (a.geaendert.isNotEmpty) 'ersetzte Dateien ${a.geaendert.join(", ")}',
    for (final b in a.bereiche) 'Dateibereich ${b.feld}: ${b.beschreibung()}',
    if (a.gruppenWahl.isNotEmpty) 'Gruppeneinstellungen',
  ];
  if (ungeeignet.isNotEmpty || (felder.isEmpty && a.gesetzt.isEmpty)) {
    return (
      '${e.meldung}\nDie App kann diese Änderung auch nicht an die Lehrkraft übergeben: Sie enthält '
          '${ungeeignet.isEmpty ? 'nichts, was sich übertragen ließe' : ungeeignet.join('; ')}. Wie bei jeder Lücke: '
          'Die Lehrkraft ändert ${a.kopf()} selbst in Moodle (die Dateien liegen in ${p.join(a.quelle, 'dateien')}), '
          'oder es bleibt, wie es ist. Der Ordner ist unverändert.',
      false,
    );
  }
  final adresse = uebergabeAdresse(moodle.instanz!, a.ziel);
  // Die neuen Dateien in einen eigenen Ordner: Im Ordner dateien/ lägen sie
  // zwischen denen, die Moodle schon hat. Vor jedem Dialog neu: Das
  // Rücklesen nach einem Blick, der noch nicht passt, schreibt den Ordner aus
  // Moodle neu, und neue-dateien/ wäre weg.
  final neueDateien = a.neu.isEmpty ? null : p.join(a.quelle, 'neue-dateien');
  Future<void> neueAblegen() async {
    if (neueDateien == null) return;
    await Directory(neueDateien).create(recursive: true);
    for (final n in a.neu) {
      await File(p.join(neueDateien, n)).writeAsBytes(a.dateien[n]!);
    }
  }

  // Setzt die Lehrkraft einen neuen Namen, heißt es danach so.
  final name =
      a.gesetzt.where((s) => s.schluessel == 'name').firstOrNull?.nachher ??
      a.vorab.name;
  // Bei einer Frage: welche Nummern es vorher gibt -- die neue Version ist
  // danach die eine, die dazukam (fragenNamens).
  final vorher = a.ziel.art == Zielart.frage
      ? await fragenNamens(moodle, sammlung: a.ziel.cmid!, name: a.vorab.name)
      : const <int>{};
  final wo = stelle == null ? '' : ' ($stelle)';
  final strg = Platform.isMacOS ? 'Cmd' : 'Strg';
  FreigabeAnfrage bitte({required bool nochmal}) => FreigabeAnfrage(
    titel: nochmal
        ? 'Moodle zeigt den neuen Stand noch nicht$wo'
        : 'Bitte selbst in Moodle speichern$wo',
    // Die Schritte zeigt der Dialog selbst, mit Haken je erledigtem.
    punkte: [
      a.kopf(),
      nochmal
          ? 'Ist das Speichern im Browser noch nicht fertig, etwa weil der Schutzdienst noch prüft? Dann '
                'abwarten und noch einmal prüfen. Sonst die Schritte wiederholen.'
          : e.sperre
          ? 'Der Schutzdienst vor Moodle hat das Speichern abgewiesen, wohl wegen Code im Text. Versuchen '
                'Sie es im Browser; weist er es auch dort ab („Sorry, you have been blocked"), wählen Sie '
                '„Lassen".'
          : 'Der Schutzdienst vor Moodle hat das Speichern angehalten. Seine Prüfung kann die App nicht '
                'bestehen, Sie im Browser schon.',
      if (!zwischenablageMitHtml)
        'Auf diesem Rechner liegt der Quelltext als Text in der Zwischenablage: im Editor die '
            'Quelltextansicht (<>) öffnen, mit $strg+A alles markieren und mit $strg+V einfügen.',
    ],
    vergleich: a.vergleich,
    kopieren: [for (final k in felder.keys) (k, fuerBrowser(felder[k]!))],
    abhaken: [
      for (final n in a.neu)
        'Datei „$n" aus dem Ordner irgendwo in den Editor ziehen; die Stelle ist egal, das Einfügen setzt sie an ihren Platz',
      for (final s in a.gesetzt)
        'Im Formular „${s.label}" auf „${s.klar?.nachher ?? s.nachher}" setzen',
    ],
    // Beim zweiten Mal sind die Schritte meist schon getan.
    schritteVerlangt: !nochmal,
    oeffnen: adresse,
    ordner: neueDateien,
    knopf: nochmal ? 'Noch einmal prüfen' : 'Im Browser gespeichert',
    ablehnen: 'Lassen',
    ohneEntscheidung: 'gilt es als nicht gespeichert',
    // Keine Freigabe, sondern eine Bitte an die Lehrkraft: Sie kommt auf
    // jeder Stufe, sonst bliebe das Speichern still liegen.
    ab: Bestaetigungen.keine,
  );

  // Liest zurück. Der dritte Wert: ob ein neuer Blick lohnt -- Moodle zeigt
  // noch nicht, was übergeben wurde, und das Speichern kann noch laufen.
  Future<(String, bool, bool)> pruefen() async {
    // Eine Frage hat danach eine neue Version mit neuer Nummer: die, die
    // gegenüber vorher dazukam.
    var zurueck = a.ziel;
    if (a.ziel.art == Zielart.frage) {
      final neu = (await fragenNamens(
        moodle,
        sammlung: a.ziel.cmid!,
        name: name,
      )).difference(vorher);
      if (neu.isEmpty) {
        return (
          '${e.meldung}\nDie Lehrkraft hat „Im Browser gespeichert" gewählt, aber Moodle zeigt keine neue Version '
              'von ${a.kopf()} -- nichts gespeichert (verified: false). Der Ordner ist unverändert.',
          false,
          true,
        );
      }
      if (neu.length > 1) {
        return (
          'Laut Lehrkraft im Browser gespeichert: ${a.kopf()}. Seitdem sind ${neu.length} Fragen dieses Namens '
              'neu (${neu.join(", ")}) -- nicht zurückgelesen (verified: false). Mit fragen_lesen die Sammlung '
              'neu lesen und die richtige mit frage_lesen prüfen.',
          false,
          false,
        );
      }
      zurueck = Formularziel.frage(a.ziel.cmid!, neu.single);
    }
    final g = await formularLesenOhneSperre(moodle, zurueck, arbeitsordner);
    final probe = await zuruecklesen(
      g,
      felder: felder,
      dateien: {for (final n in a.neu) n: a.dateien[n]!},
      bereiche: const {},
      einstellungen: a.gesetzt,
      name: name,
      wieEditor: true,
    );
    return (
      [
        'Laut Lehrkraft im Browser gespeichert: ${_was(a.ziel, a.vorab)} „${g.name}" (${zurueck.bezeichnung}${a.wo}).',
        'Felder: ${felder.keys.join(", ")}.',
        probe.text,
        if (!probe.ok) 'Moodle zeigt nicht den übergebenen Stand: Die Lehrkraft hat vermutlich nicht oder anders gespeichert.',
        'Der Ordner ${g.ordner} zeigt jetzt den Stand in Moodle.',
      ].join('\n'),
      probe.ok,
      !probe.ok,
    );
  }

  // Gespeichert wird im Browser, und das kann dauern: Klickt die Lehrkraft,
  // während der Schutzdienst noch prüft, zeigt Moodle den alten Stand
  // (gemessen am Buchkapitel, am Abschnitt erst beim dritten Blick). Dann
  // noch einmal fragen statt aufzugeben, so oft die Lehrkraft will: Sie
  // beendet es mit „Lassen", und das Zeitlimit des Clients beendet es
  // ohnehin (Freigaben.mitAbbruch).
  for (var mal = 0; ; mal++) {
    await neueAblegen();
    if (!await freigaben.anfragen(bitte(nochmal: mal > 0))) {
      return (
        '${e.meldung}\nDie Lehrkraft hat es gelassen oder nicht innerhalb der Frist erledigt. '
            'Der Ordner ist unverändert. Vor einem neuen Versuch frisch lesen: Sie kann trotzdem gespeichert haben.',
        false,
      );
    }
    final (text, ok, nochmal) = await pruefen();
    if (ok || !nochmal) return (text, ok);
  }
}

/// Klärt einen offenen Vorgang lesend. Ein unveränderter Stand beweist nicht,
/// dass Moodle einen noch laufenden POST später nicht ausführt; er hebt die
/// Sperre darum nicht von selbst auf. Mit [aufheben] fragt die App die
/// Lehrkraft (auf jeder Stufe, E20): Sie entscheidet, ob sie in Moodle
/// nachgesehen hat und die Sperre fällt -- der Ausweg, wenn die Anfrage nie
/// ankam, die Lehrkraft das Objekt von Hand in Ordnung gebracht hat oder der
/// Stand nicht prüfbar ist (Fragen).
Future<String> aendernStatus(
  MoodleZugang moodle, {
  required String vorgang,
  required String arbeitsordner,
  Freigaben? freigaben,
  bool aufheben = false,
}) async {
  final v = Schreibdatensatz.laden(moodle, vorgang);
  final ziel = v.ziel;
  return ordnerSperre(
    ordnerSchluessel(ziel, arbeitsordner),
    () => ordnerSperre(v.sperrpfad, () async {
      final j = v.lesen()!;
      if (j.status == Schreibstatus.bestaetigt) {
        return 'Vorgang $vorgang abgeschlossen (verified: true).';
      }
      if (j.status == Schreibstatus.angenommen) {
        return 'Vorgang $vorgang: Moodle hat das Schreiben beantwortet; Inhalt, Darstellung und Mailversand '
            'nicht zurückgelesen, nicht geprüft (verified: false). Nicht allein deshalb wiederholen.';
      }
      if (j.status == Schreibstatus.nichtGespeichert) return 'Vorgang $vorgang: ausdrücklich nicht gespeichert (verified: false).';
      if (j.status == Schreibstatus.aufgehoben) {
        return 'Vorgang $vorgang: Die Lehrkraft hat die Sperre in der App aufgehoben (verified: false). Neu lesen, '
            'bevor etwas geändert wird.';
      }
      if (j.status == Schreibstatus.rueckgelesen) {
        return 'Vorgang $vorgang: Moodle wurde nach dem Senden gelesen und weicht vom Ziel ab (verified: false). '
            'Keine Sperre; frisch lesen und neu planen.';
      }

      Future<String> ungeklaert(String befund) async {
        if (!aufheben) {
          return '${v.hinweis}\n$befund'
              '${freigaben == null ? '' : '\nHat die Lehrkraft in Moodle nachgesehen und ist die Sperre nicht mehr nötig, '
                  'aendern_status mit sperre_aufheben aufrufen: Die Lehrkraft entscheidet dann in der App.'}';
        }
        if (freigaben == null) return '${v.hinweis}\n$befund\nDie Sperre lässt sich hier nicht aufheben.';
        final frei = await freigaben.anfragen(FreigabeAnfrage(
          testziel: Testziel(
          kurse: [if (ziel.art == Zielart.kurs) ziel.id],
          cmids: [if (ziel.art == Zielart.aktivitaet) ziel.id, ?ziel.cmid],
        ),
          titel: 'Sperre nach unklarem Speichern aufheben',
          punkte: [
            ziel.bezeichnung,
            befund,
            'Beim Speichern ist der Ausgang unklar geblieben. Hebt die Sperre auf, wer in Moodle nachgesehen hat '
                'und weiß, dass die Änderung nicht (mehr) kommt oder nicht mehr gilt.',
            'Wurde die Anfrage doch noch verarbeitet, kann die Änderung später oder doppelt erscheinen.',
          ],
          vergleich: const [],
          abhaken: const ['Ich habe in Moodle nachgesehen und will dieses Objekt wieder ändern lassen.'],
          knopf: 'Sperre aufheben',
          ablehnen: 'Gesperrt lassen',
          ohneEntscheidung: 'bleibt das Objekt gesperrt',
          // Eine Entscheidung der Lehrkraft, keine Freigabe zum Schreiben.
          ab: Bestaetigungen.keine,
        ));
        if (!frei) return '${v.hinweis}\n$befund\nDie Lehrkraft hat die Sperre bestehen lassen.';
        // Aufgehoben, nicht verworfen: Der Ausgang bleibt unklar.
        sperreAufheben(moodle, vorgang);
        return 'Vorgang $vorgang: Sperre auf Entscheidung der Lehrkraft aufgehoben (verified: false, nichts als gespeichert belegt). '
            'Vor einer weiteren Änderung frisch lesen und planen.';
      }

      // Diese Ziele sind nur Kennungen: nie als Formular anfragen.
      if (!ziel.hatFormular) {
        return ungeklaert('Der Stand lässt sich hier nicht prüfen; in Moodle nachsehen: ${ziel.bezeichnung}.');
      }
      // Ohne Umleitungsziel fehlt bei Fragen die neue Versionsnummer. Die alte
      // Frage zurückzulesen wäre ein falscher Nachweis.
      if (ziel.art == Zielart.frage) {
        return ungeklaert('Neue Fragenversion nicht sicher zuordenbar; durch die Lehrkraft prüfen lassen.');
      }
      // voraussetzungen_setzen hält nur den Baum fest, nicht den ganzen Stand:
      // Dafür braucht es keinen gelesenen Ordner.
      final nurBaum = j.nachher.containsKey(voraussetzungenStandSchluessel);
      final temp = nurBaum ? null : await Directory(arbeitsordner).createTemp('.aendern-status-');
      try {
        final aktuell = temp == null
            ? await voraussetzungenStand(moodle, ziel)
            : schreibStand(p.join((await formularLesen(moodle, ziel, temp.path)).ordner, '.stand'));
        final vorher = j.vorher;
        final nachher = j.nachher;
        final gleichVorher = schreibStandGleich(aktuell, vorher);
        if (!gleichVorher && schreibStandGleich(aktuell, nachher)) {
          v.abschliessen();
          return 'Vorgang $vorgang: Zielstand bestätigt (verified: true). '
              'Vor einer weiteren Änderung frisch lesen und planen. Kein POST wiederholt.';
        }
        return await ungeklaert('${gleichVorher ? 'Ausgangsstand unverändert' : 'Stand weicht vom Ausgangs- und Zielstand ab'}. '
            'Prozessende nicht belegt.');
      } on MoodleFehler catch (e) {
        return ungeklaert('Status nicht lesbar: ${e.meldung}');
      } finally {
        await temp?.delete(recursive: true);
      }
    }),
  );
}

/// Schreibt einen gelesenen und bearbeiteten Ordner zurück. [neuSpeichern]:
/// auch ohne Änderung einmal über das Formular speichern (CodeRunner prüft
/// seine Musterlösung nur dort).
///
/// Die Sperre des Ordners ([ordnerSperre]) schützt dessen Dateien: Ein Lesen
/// löscht und füllt den Ordner, ein Schreiben liest `.stand` und `dateien/`.
/// Sie liegt deshalb nur um das Vorbereiten (Dateien lesen, Abdruck des
/// Ordners bilden) und um das Schreiben, nicht um die Freigabe, die bis zur
/// Frist (30 Minuten) auf die Lehrkraft wartet. Wird der Ordner während der
/// Freigabe neu gelesen, ist die Änderung samt `.stand` weg; der Abdruck
/// zeigt das unter der Sperre, und es wird nichts geschrieben. Dass Moodle
/// selbst noch den gelesenen Stand zeigt, prüft das Schreiben unter der
/// Sperre mit frisch geholtem Formular (E17, [_pruefeStand]).
Future<String> aendern(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required String ordner,
  required String arbeitsordner,
  Map<String, Object?> einstellungen = const {},
  bool neuSpeichern = false,
}) async => (await aendernMitErgebnis(moodle, freigaben, ordner: ordner,
    arbeitsordner: arbeitsordner, einstellungen: einstellungen, neuSpeichern: neuSpeichern)).$1;

class _KeineAenderung implements Exception {
  const _KeineAenderung();
}

class _OrdnerGeaendert implements Exception {
  const _OrdnerGeaendert(this.ordner);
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
Schreibauftrag<Aenderung> _aenderungAuftrag(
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
      final (f, g) = await _formularFuerAenderungPruefen(moodle, a);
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
    zielstand: (a) => _nachherStand(a, geschrieben, aktuellesGesetzt()),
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
        final probe = await _rueckleseProbe(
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
        final probe = await _rueckleseProbe(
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
      final zielText = '${_was(a.ziel, a.vorab)} „${gelesen!.name}" (${zurueck.bezeichnung}${a.wo}).';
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
            _dateienGeaendert(quelle, stand),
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
        final a = await _vorbereiten(
          moodle,
          ordner: ordner,
          arbeitsordner: arbeitsordner,
          einstellungen: einstellungen,
          neuSpeichern: neuSpeichern,
        );
        if (a == null) throw const _KeineAenderung();
        geplant = a;
        ersterAbdruck = await _ordnerAbdruck(a.quelle);
      }));
    }
    final ergebnis = await schreibvorgang<Aenderung>(
      moodle,
      freigaben,
      _aenderungAuftrag(
        moodle,
        ziel: ziel,
        schluessel: schluessel,
        arbeitsordner: arbeitsordner,
        // Der erste Aufruf (unter der Sperre) prüft den Ordnerabdruck gegen den
        // vor der Codewarnung; der zweite nach der Freigabe zusätzlich das
        // frische Moodle-Formular über _formularFuerAenderungPruefen.
        lesen: () async {
          // Übersprungen, weil ein Vorgang offen war, der inzwischen geendet hat:
          // nichts vorbereitet, also nichts schreiben.
          final a = geplant;
          if (a == null) {
            throw MoodleFehler('Ein offener Schreibvorgang für ${ziel.adresse} hat sich während des Aufrufs '
                'geklärt. Nichts geschrieben; aendern noch einmal aufrufen.');
          }
          if (await _ordnerAbdruck(a.quelle) != ersterAbdruck) {
            throw _OrdnerGeaendert(a.ordner);
          }
          if (!ersteLesungGeschehen) {
            ersteLesungGeschehen = true;
            return a;
          }
          nachFreigabe = true;
          final (f, g) = await _formularFuerAenderungPruefen(moodle, a);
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
  } on _OrdnerGeaendert catch (e) {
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
    final (text, verified) =
        await ordnerSperre(schluessel, () => _uebergeben(moodle, freigaben, geplant!, arbeitsordner, e));
    // Only a confirmed handover says that the teacher has saved it by hand.
    return (text: text, verified: verified, executed: verified);
  }
}

/// Prüfsumme über Namen und Inhalt aller Dateien des Ordners. Zeigt, ob der
/// Ordner seit dem Vorbereiten derselbe geblieben ist ([aendern]).
Future<String> _ordnerAbdruck(String ordner) async {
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

/// The folders of a batch over a whole course, see [aendernMehrere].
typedef CourseBatch = ({
  int id,

  /// folder -> name of the activity.
  Map<String, String> names,

  /// folder -> what else is written, added to the lines of the code warning.
  Map<String, String> codeNotes,

  /// The title of the approval, by the number of folders that are written.
  String Function(int count) title,
});

/// Whether [x] ends a batch over many activities: Moodle does not answer, the
/// protection service stands before every page, or the session is gone. Each
/// further one would wait, ask or fail the same way.
bool endsTheBatch(MoodleFehler x) =>
    moodleAntwortetNicht(x) ||
    x is SitzungAbgelaufen ||
    x is SsoSitzungAbgelaufen ||
    x is MoodleAnmeldungAbgelehnt ||
    x is SessionLost ||
    x is NichtAngemeldet;

class _BatchStopped implements Exception {
  const _BatchStopped();
}

/// Schreibt mehrere gelesene Ordner eines Abschnitts mit EINER Freigabe
/// zurück. Gebraucht, wo eine Arbeit sich über Seiten zieht, die
/// zusammengehören: die Links einer Lernsituation, die sich erst setzen
/// lassen, wenn jede Aktivität ihre Nummer hat; das Nachziehen der Verweise
/// nach einem Umbenennen oder Duplizieren. Einzeln wären das so viele
/// Freigaben wie Seiten, jede mit wenigen eingefügten Links.
///
/// Die Grenze ist ein Abschnitt samt Unterabschnitten -- eine Lernsituation.
/// Die Freigabe zeigt jede Seite mit Namen und Zeilenvergleich. Nur Inhalte:
/// Einstellungen gehen einzeln über aendern, ebenso Fragen, bei denen jede
/// Änderung eine neue Version ist.
///
/// Jeder Stand wird vor der Freigabe gegen Moodle geprüft; stimmt einer
/// nicht, wird nichts gespeichert. Wie bei [aendern] liegt die Sperre jedes
/// Ordners nur um sein Vorbereiten samt Abdruck und um sein Schreiben, nicht
/// um die Freigabe; wurde ein Ordner währenddessen neu gelesen, wird nichts
/// des Stapels geschrieben (alle Abdrücke vor dem ersten Schreiben). Danach
/// wird der Reihe nach geschrieben und zurückgelesen. Beim ersten Fehler oder
/// verified: false hört es auf, und die Antwort sagt genau, was gespeichert ist
/// und was nicht -- ein halb gespeicherter Stapel, den niemand bemerkt, wäre
/// schlimmer als ein Abbruch.
///
/// [course] takes folders from the whole course instead of one section; for
/// writes whose content moocp itself decides. Then each folder is on its own: a
/// failure in preparing, checking or writing one is reported with its name,
/// neither stops the others nor undoes what is saved; only [endsTheBatch], a
/// write with an unclear outcome and a declined browser handover stop the
/// rest. The code warning names each
/// activity. [einstellungen]: settings to write along, by folder. [onSaved] is
/// called with the path of each folder that was written and read back.
///
/// [titel], [vorspann] und [anmerkungen] (Ordner -> Zeile) lassen einen
/// Aufrufer wie links_setzen in der Freigabe sagen, was er tut. [knapp]: Ist
/// alles gespeichert und zurückgelesen, genügt eine Zeile -- der Aufrufer hat
/// je Seite schon gesagt, was sich ändert. Bei einem Abbruch bleibt der
/// ausführliche Bericht.
Future<String> aendernMehrere(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required List<String> ordner,
  required String arbeitsordner,
  String? titel,
  List<String> vorspann = const [],
  Map<String, String> anmerkungen = const {},
  bool knapp = false,
  CourseBatch? course,
  Map<String, Map<String, Object?>> einstellungen = const {},
  void Function(String path)? onSaved,
}) async {
  if (ordner.isEmpty) throw MoodleFehler('Keine Ordner angegeben.');
  const nichts = 'Nichts gespeichert.';
  final alle = <Aenderung>[];
  final abdruecke = <String>[];
  final freigegebeneStaende = <Map<String, String>>[];
  final unveraendert = <String>[];
  // Only with [course]: what failed on its own, one line each.
  final failed = <String>[];
  final ziele = <String>{};
  // Vorbereiten aller Ordner, bevor irgendetwas freigegeben wird. Code und
  // Elemente, die gegen die Regeln (E22) verstoßen, merkt sich sammeln vor und
  // legt der Lehrkraft nach dem letzten Ordner in einer einzigen Codewarnung
  // vor; ohne ihr Ja kommt der Aufruf nicht über diese Stelle. Ohne
  // Codeausnahme bricht der erste Ordner mit Befund hart ab.
  String nameOf(String o) => course?.names[o] ?? o;
  Future<void> prepare() => Codeausnahme.sammeln(() async {
    for (final (index, o) in ordner.indexed) {
      final ziel = Formularziel.ausOrdner(imArbeitsordner(o, arbeitsordner));
      if (ziel.art == Zielart.frage) {
        throw MoodleFehler(
          '$o ist eine Frage; jede Änderung einer Frage ist eine neue Version. '
          'Fragen einzeln mit aendern. $nichts',
        );
      }
      if (!ziele.add(ziel.adresse)) {
        throw MoodleFehler('$o steht doppelt in der Liste. $nichts');
      }
      final Aenderung? a;
      final String abdruck;
      final Map<String, String> vorherStand;
      try {
        // Wie bei aendern: Vorbereiten und Abdruck unter der Sperre des
        // Ordners, die Freigabe danach ohne sie.
        (a, abdruck, vorherStand) = await Codeausnahme.nurBeiErfolg(() => ordnerSperre(
          ordnerSchluessel(ziel, arbeitsordner),
          () async {
            final a = await _vorbereiten(
              moodle,
              ordner: o,
              arbeitsordner: arbeitsordner,
              einstellungen: einstellungen[o] ?? const {},
              label: course == null ? null : '${nameOf(o)}${course.codeNotes[o] ?? ''}',
            );
            if (a == null) return (null, '', const <String, String>{});
            if (course != null && a.vorab.kurs != course.id) {
              throw MoodleFehler('Das Formular nennt nicht den Kurs ${course.id}.');
            }
            return (a, await _ordnerAbdruck(a.quelle), schreibStand(a.stand));
          },
        ));
      } on MoodleFehler catch (x) {
        if (course == null) throw MoodleFehler('$o: ${x.meldung} $nichts');
        failed.add('${nameOf(o)}: ${x.meldung} Nicht gespeichert.');
        if (endsTheBatch(x)) {
          // Nothing is written yet, so nothing is asked any more either.
          for (final done in alle) {
            failed.add('${done.kopf(mitKurs: false)}: nicht versucht.');
          }
          failed.addAll([for (final rest in ordner.skip(index + 1)) '${nameOf(rest)}: nicht versucht.']);
          throw const _BatchStopped();
        }
        continue;
      } on FileSystemException catch (x) {
        if (course == null) rethrow;
        failed.add('${nameOf(o)}: ${x.message}. Nicht gespeichert.');
        continue;
      }
      if (a == null) {
        unveraendert.add(o);
      } else {
        alle.add(a);
        abdruecke.add(abdruck);
        freigegebeneStaende.add(vorherStand);
      }
    }
  });
  try {
    await prepare();
  } on _BatchStopped {
    return ['Abgebrochen, nichts geschrieben.', ...failed].join('\n');
  }
  if (alle.isEmpty) {
    return failed.isEmpty
        ? 'Keine Änderung gegenüber dem Stand beim Lesen -- nichts geschrieben.'
        : ['Nichts geschrieben.', ...failed].join('\n');
  }

  // Ein Kurs, ein Abschnitt. Ein Unterabschnitt gehört zu seinem Abschnitt.
  final kurse = course == null ? {for (final a in alle) a.vorab.kurs} : <int?>{course.id};
  if (kurse.length != 1 || kurse.single == null) {
    throw MoodleFehler('Die Ordner gehören nicht alle zu einem Kurs. $nichts');
  }
  // Where the batch is, for the texts below. Without [course] it must be one
  // section.
  var place = 'im Kurs';
  if (course == null) {
    final k = await kursLesen(moodle, kurse.single!);
    int? oben(int? id) {
      var s = k.nachId[id];
      while (s?.elternId != null) {
        s = k.nachId[s!.elternId];
      }
      return s?.id;
    }

    int? abschnittVon(Aenderung a) => switch (a.ziel.art) {
      Zielart.aktivitaet => oben(k.nachCmid[a.ziel.id]?.abschnittId),
      Zielart.abschnitt => oben(a.ziel.id),
      Zielart.buchkapitel => oben(k.nachCmid[a.ziel.cmid]?.abschnittId),
      Zielart.frage || Zielart.kategorie || Zielart.inhalt || Zielart.gruppierungen || Zielart.stackVarianten || Zielart.kurs || Zielart.forumAntwort || Zielart.filter || Zielart.notenstufen || Zielart.kursbadges || Zielart.kursblock => null,
    };
    final abschnitte = {for (final a in alle) abschnittVon(a)};
    if (abschnitte.length != 1 || abschnitte.single == null) {
      final welche = [
        for (final a in alle)
          '${a.ordner}: ${k.nachId[abschnittVon(a)]?.titel ?? "?"}',
      ];
      throw MoodleFehler(
        'Die Ordner liegen nicht in einem Abschnitt (${welche.join("; ")}). Eine '
        'Sammelfreigabe gilt für einen Abschnitt samt Unterabschnitten; anderes einzeln mit aendern. '
        '$nichts',
      );
    }
    place = 'in Abschnitt „${k.nachId[abschnitte.single]!.titel}"';
  }

  // Reads the course if the app created all these activities.
  final Bestaetigungen ab;
  try {
    ab = alle.any((a) => a.loescht)
        ? Bestaetigungen.keine
        : await fuellenAb(moodle, kurse.single, [for (final a in alle) a.cmid]);
  } on MoodleFehler catch (x) {
    if (course == null) rethrow;
    return [
      'Abgebrochen, nichts geschrieben.',
      x.meldung,
      ...failed,
      for (final a in alle) '${a.kopf(mitKurs: false)}: nicht versucht.',
    ].join('\n');
  }

  final ja = await freigaben.anfragen(
    FreigabeAnfrage(
      testziel: Testziel(kurse: kurse, loescht: [for (final a in alle) ...a.entfernt]),
      ab: ab,
      titel: course?.title(alle.length) ?? titel ?? '${alle.length} Änderungen speichern?',
      knopf: 'Alle speichern',
      punkte: [
        '${alle.length} Seiten $place${alle.first.wo}:',
        ...vorspann,
        for (final a in alle)
          '${a.kopf(mitKurs: false)}: ${[if (anmerkungen[a.ordner] != null) anmerkungen[a.ordner]!, ...a.einzelheiten].join("; ")}',
        if (unveraendert.isNotEmpty)
          'Unverändert, wird nicht gespeichert: ${unveraendert.join(", ")}',
        ...failed,
        'Alles andere bleibt, wie es ist.',
      ],
      vergleich: [
        for (final a in alle) ...[
          Zeile(ZeilenArt.ausgelassen, '════ ${a.kopf(mitKurs: false)} ════'),
          ...a.vergleich,
        ],
      ],
    ),
  );
  if (!ja) return nichtAusgefuehrt;

  // Vor dem ersten Schreiben alle Ordner prüfen: Wurde einer während der
  // Freigabe neu gelesen, gibt es seine freigegebene Änderung nicht mehr, und
  // der Stapel schreibt gar nichts, statt auf halbem Weg zu halten.
  final neuGelesen = <String>[];
  // Only with [course]: what is not written any more.
  final blocked = <Aenderung>{};
  for (var i = 0; i < alle.length; i++) {
    final a = alle[i];
    final gleich = await ordnerSperre(
      ordnerSchluessel(a.ziel, arbeitsordner),
      () async => await _ordnerAbdruck(a.quelle) == abdruecke[i],
    );
    if (gleich) continue;
    if (course == null) {
      neuGelesen.add(a.ordner);
    } else {
      blocked.add(a);
      failed.add('${a.kopf(mitKurs: false)}: Der Ordner wurde während der Freigabe neu gelesen oder verändert.');
    }
  }
  if (neuGelesen.isNotEmpty) {
    return 'Nicht gespeichert: ${neuGelesen.length == 1 ? "Der Ordner ${neuGelesen.single} wurde" : "Die Ordner ${neuGelesen.join(", ")} wurden"} '
        'während der Freigabe neu gelesen oder verändert; die freigegebene Änderung gibt es dort nicht '
        'mehr. Die Ordner und Moodle sind unverändert. Neu lesen und die Änderung noch einmal machen.';
  }

  // Eine während der Freigabe gesperrte oder geänderte spätere Seite darf auch
  // die erste Seite nicht mehr schreiben lassen. Unmittelbar vor jedem POST
  // prüft schreibvorgangNachFreigabe den Stand erneut unter der Objektsperre.
  var stopped = false;
  for (final a in alle) {
    if (blocked.contains(a)) continue;
    final datensatz = Schreibdatensatz(moodle, a.ziel);
    if (datensatz.offen) {
      final line = '${a.kopf(mitKurs: false)}: ${datensatz.hinweis}';
      if (course == null) return line;
      failed.add(line);
      blocked.add(a);
      continue;
    }
    try {
      await ordnerSperre(ordnerSchluessel(a.ziel, arbeitsordner), () async {
        final f = await formularHolen(moodle, a.ziel.adresse);
        _pruefeAenderungsStand(f, a);
      });
    } on SchutzPruefung {
      // Diese Seite lässt sich vorab nicht prüfen; beim Schreiben unten übergibt
      // die App sie der Lehrkraft (E34), und die Prüfung vor dem POST bleibt.
      continue;
    } on MoodleFehler catch (x) {
      final nichtsHinweis = x.meldung.contains('Nichts gespeichert') ? '' : ' Nichts gespeichert.';
      final line = '${a.kopf(mitKurs: false)}: ${x.meldung}$nichtsHinweis';
      if (course == null) return '$line Die Ordner sind unverändert.';
      failed.add(line);
      blocked.add(a);
      if (endsTheBatch(x)) {
        stopped = true;
        break;
      }
    }
  }

  final berichte = <String>[];
  final status = List.filled(alle.length, Aktionsstatus.nichtVersucht);
  var erfolgreich = 0;
  for (var i = 0; !stopped && i < alle.length; i++) {
    final a = alle[i];
    if (blocked.contains(a)) continue;
    final schluessel = ordnerSchluessel(a.ziel, arbeitsordner);
    Formular? formular;
    List<Gesetzt> gesetzt = const [];
    String? abbruch;
    try {
      final ergebnis = await schreibvorgangNachFreigabe<Aenderung>(
        moodle,
        _aenderungAuftrag(
          moodle,
          ziel: a.ziel,
          schluessel: schluessel,
          arbeitsordner: arbeitsordner,
          lesen: () async {
            if (await _ordnerAbdruck(a.quelle) != abdruecke[i]) {
              throw _OrdnerGeaendert(a.ordner);
            }
            final (f, g) = await _formularFuerAenderungPruefen(moodle, a);
            formular = f;
            gesetzt = g;
            return a;
          },
          anfrage: (_) => throw StateError('Gemeinsame Freigabe bereits erteilt.'),
          aktuellesFormular: () => formular,
          setzeFormular: (f, g) {
            formular = f;
            gesetzt = g;
          },
          aktuellesGesetzt: () => gesetzt,
        ),
        freigegeben: freigegebeneStaende[i],
      );
      berichte.add(ergebnis.text);
      if (ergebnis.verified) {
        status[i] = Aktionsstatus.ausgefuehrt;
        erfolgreich++;
      } else {
        status[i] = (ergebnis.sperrhinweis != null || ergebnis.aktionen.contains(Aktionsstatus.unklar))
            ? Aktionsstatus.unklar
            : Aktionsstatus.gescheitert;
        abbruch = '${a.kopf(mitKurs: false)}: nicht verifiziert; siehe Befund oben.';
        // A write without an answer: with saving timing out, each further one
        // would wait for its limit and end up locked (ADR 0052).
        stopped = course != null && status[i] == Aktionsstatus.unklar;
      }
    } on _OrdnerGeaendert {
      status[i] = Aktionsstatus.gescheitert;
      abbruch =
          '${a.kopf(mitKurs: false)}: Der Ordner wurde während des Schreibens neu gelesen oder '
          'verändert, nicht geschrieben.';
    } on SchutzPruefung catch (e) {
      // Der Schutzdienst prüft jede Anfrage für sich: Die übrigen Seiten
      // gehen meist durch, nur diese braucht die Lehrkraft. Zeigt Moodle
      // danach ihren Stand, geht es weiter, sonst Abbruch.
      try {
        final (text, ok) = await ordnerSperre(
          schluessel,
          () => _uebergeben(
            moodle,
            freigaben,
            a,
            arbeitsordner,
            e,
            stelle: 'Seite ${i + 1} von ${alle.length}',
          ),
        );
        berichte.add(text);
        if (ok) {
          status[i] = Aktionsstatus.ausgefuehrt;
          erfolgreich++;
        } else {
          status[i] = Aktionsstatus.gescheitert;
          abbruch = '${a.kopf(mitKurs: false)}: nicht im Browser gespeichert (oben).';
          // The next page would bring the next handover dialog.
          stopped = course != null;
        }
      } catch (x, st) {
        if (course == null) rethrow;
        // The teacher may have saved it by hand before this failed.
        status[i] = Aktionsstatus.unklar;
        abbruch = '${a.kopf(mitKurs: false)}: ${x is MoodleFehler ? x.meldung : fehlerBeschreibung(x, st)}';
        stopped = true;
      }
    } on MoodleFehler catch (x) {
      status[i] = Aktionsstatus.gescheitert;
      abbruch = '${a.kopf(mitKurs: false)}: ${x.meldung}';
      stopped = course != null && endsTheBatch(x);
    } catch (x, st) {
      status[i] = Aktionsstatus.gescheitert;
      abbruch =
          '${a.kopf(mitKurs: false)}: unerwarteter Fehler ${fehlerBeschreibung(x, st)}';
    }
    if (status[i] == Aktionsstatus.ausgefuehrt) onSaved?.call(a.quelle);
    if (abbruch != null && course != null) {
      failed.add(abbruch);
    } else if (abbruch != null) {
      final aktionszeilen = [
        if (alle.length > 1)
          for (final (idx, r) in alle.indexed)
            'Aktion ${idx + 1}: ${status[idx].wortlaut} – ${r.kopf(mitKurs: false).replaceAll(RegExp(r'\s+'), ' ')} speichern',
      ];
      final rest = [for (final r in alle.skip(i + 1)) r.kopf(mitKurs: false)];
      return [
        'ABGEBROCHEN nach $erfolgreich von ${alle.length} Seiten $place.',
        if (aktionszeilen.isNotEmpty) aktionszeilen.join('\n'),
        ...berichte,
        abbruch,
        if (rest.isNotEmpty)
          'Nicht geschrieben: ${rest.join("; ")}. Ihre Ordner sind unverändert.',
      ].join('\n\n');
    }
  }
  if (failed.isNotEmpty) {
    return [
      'Gespeichert: $erfolgreich von ${alle.length} Seiten $place${alle.first.wo}.',
      for (final (i, a) in alle.indexed)
        '${a.kopf(mitKurs: false)}: ${blocked.contains(a) ? "nicht geschrieben" : status[i].wortlaut}'
            '${status[i] == Aktionsstatus.ausgefuehrt ? ", verified: true" : ""}',
      ...berichte,
      ...failed,
    ].join('\n\n');
  }
  return [
    'Gespeichert: ${alle.length} Seiten $place${alle.first.wo}'
        '${knapp ? ', jede mit Rückleseprobe (verified: true).' : '.'}',
    if (!knapp) ...berichte,
    if (unveraendert.isNotEmpty)
      'Unverändert, nicht gespeichert: ${unveraendert.join(", ")}.',
  ].join('\n\n');
}
