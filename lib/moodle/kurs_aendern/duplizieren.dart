import '../../freigabe.dart';
import '../formular_lesen.dart';
import '../formular_transport.dart';
import '../kurs.dart';
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';
import '../schreiben.dart';
import '../test.dart';
import 'gemeinsam.dart';

// Moodle dupliziert über dieselbe Schnittstelle (cm_duplicate,
// section_duplicate). Was dabei geschieht, laut Quelltext von Moodle 5.1
// (course/lib.php duplicate_module, course/format/classes/base.php
// duplicate_section, backup/moodle2/restore_stepslib.php):
//   - Eine Aktivität wird gesichert und sofort wiederhergestellt, im
//     Import-Modus: ohne Nutzerdaten (keine Abgaben, Beiträge, Bewertungen).
//     Die Kopie heißt „… (Kopie)" und steht unter dem Original -- oder mit
//     targetsectionid/targetcmid gleich an der Zielstelle. Sie erbt die
//     Sichtbarkeit; Rechte-Überschreibungen kommen mit. Die Kennnummer
//     (cmidnumber) bleibt leer, weil sie im Kurs eindeutig sein muss.
//   - Ein Abschnitt: neuer Abschnitt direkt hinter dem Original, Name
//     „… (Kopie)" (ohne eigenen Namen bleibt er ohne), Beschreibung samt
//     Dateien, Sichtbarkeit und Voraussetzungen übernommen; dann jede
//     Aktivität wie oben, aber ohne „(Kopie)" im Namen.
//   - Bricht das Duplizieren einer Aktivität ab (Typ ohne Sicherung), bleibt
//     beim Abschnitt stehen, was bis dahin kopiert war.
// Gemessen im Testkurs (Moodle 5.1): Ein Unterabschnitt kommt samt Inhalt
// mit, einzeln wie im duplizierten Abschnitt; Quelltext, Bilder,
// Dateibereiche und Einstellungen sind gleich; eine Textseite braucht etwa
// drei Sekunden samt Vergleich.
// Eine Freigabe erst bei Bestätigungen „alle": Am Bestehenden ändert sich
// nichts, und die Kopie wird danach verborgen wie alles neu Angelegte (A3).
// Duplizieren ist nicht idempotent -- ein zweiter Aufruf legt eine zweite
// Kopie an.

typedef _DuplizierenCmStand = ({
  KursStruktur k,
  KursAktivitaet c,
  KursAbschnitt? ziel,
  KursAktivitaet? vor,
  KursAbschnitt? unter,
});

typedef _DuplizierenAbschnittStand = ({
  KursStruktur k,
  KursAbschnitt a,
});

Future<String> duplizieren(MoodleZugang moodle, Freigaben freigaben,
    {required int kurs,
    int? cmid,
    int? abschnittId,
    required String name,
    required String arbeitsordner,
    int? zielAbschnittId,
    int? vorCmid}) async {
  if ((cmid == null) == (abschnittId == null)) {
    throw MoodleFehler('Genau eines angeben: cmid (Aktivität) oder abschnitt_id (Abschnitt).');
  }
  if (cmid != null) {
    if (vorCmid != null && zielAbschnittId == null) {
      throw MoodleFehler('ziel_abschnitt_id fehlt: vor_cmid gilt nur zusammen mit dem Zielabschnitt.');
    }
    return _aktivitaetDuplizieren(
      moodle,
      freigaben,
      kurs: kurs,
      cmid: cmid,
      name: name,
      arbeitsordner: arbeitsordner,
      zielAbschnittId: zielAbschnittId,
      vorCmid: vorCmid,
    );
  }
  if (zielAbschnittId != null || vorCmid != null) {
    throw MoodleFehler('Ein Abschnitt kommt immer direkt hinter das Original; woandershin danach '
        'mit verschieben. ziel_abschnitt_id und vor_cmid gelten nur für Aktivitäten.');
  }
  return _abschnittDuplizieren(
    moodle,
    freigaben,
    kurs: kurs,
    abschnittId: abschnittId!,
    name: name,
    arbeitsordner: arbeitsordner,
  );
}

Future<String> _aktivitaetDuplizieren(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int kurs,
  required int cmid,
  required String name,
  required String arbeitsordner,
  required int? zielAbschnittId,
  required int? vorCmid,
}) async {
  var kursText = 'Kurs $kurs';
  Object? ersterFehler;
  int? kopieId;
  KursAktivitaet? kopieNachher;
  KursAbschnitt? kopieUnterNachher;
  KursStruktur? kNachher;
  var pos = -1;
  var anzahl = 0;
  FormularGelesen? gelesen;
  String? herkunft;

  // Wie beim Anlegen (E20): In einem verborgenen Abschnitt wird die Kopie nicht
  // zusätzlich einzeln verborgen, außer das Original ist es oder sie klingt nach
  // Lehrermaterial.
  KursAbschnitt? folgt(_DuplizierenCmStand s) {
    final kette = s.k.abschnittKette(zielAbschnittId ?? s.c.abschnittId);
    if (!(s.unter?.sichtbar ?? s.c.sichtbar)) return null;
    // Aus einem anderen Abschnitt verbirgt Moodle die Kopie eines Unterabschnitts beim Schieben.
    if (s.unter != null && zielAbschnittId != null && zielAbschnittId != s.c.abschnittId) return null;
    if (klingtNachLehrermaterial(s.c.name, kette.map((a) => a.titel))) return null;
    return kette.where((a) => !a.sichtbar).firstOrNull;
  }

  List<KursAktivitaet> neueIn(KursStruktur k, int stelle, Set<int> vorher, String modul) => [
        ...?k.nachId[stelle]?.aktivitaeten.where((x) => !vorher.contains(x.cmid) && x.modul == modul),
      ];

  final ergebnis = await schreibvorgang<_DuplizierenCmStand>(
    moodle,
    freigaben,
    Schreibauftrag(
      ziel: Formularziel.kurs(kurs),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.c.name, was: 'cmid $cmid'),
      lesen: () async {
        final k = await kursLesen(moodle, kurs);
        final c = k.nachCmid[cmid];
        if (c == null) throw MoodleFehler('cmid $cmid gibt es in Kurs $kurs nicht (kurs_uebersicht).');
        final ziel = zielAbschnittId == null ? null : k.nachId[zielAbschnittId];
        final vor = vorCmid == null || ziel == null
            ? null
            : ziel.aktivitaeten.where((x) => x.cmid == vorCmid).firstOrNull;
        final unter = c.unterabschnittId == null ? null : k.nachId[c.unterabschnittId];
        return (k: k, c: c, ziel: ziel, vor: vor, unter: unter);
      },
      stand: (s) {
        final stelle = zielAbschnittId ?? s.c.abschnittId;
        return {
          'name': s.c.name,
          'modul': s.c.modul,
          'abschnitt': '${s.c.abschnittId}',
          'sichtbarkeit': s.c.sichtbarkeit.name,
          'unter': s.unter == null
              ? ''
              : '${s.unter!.id}|${s.unter!.titel}|${s.unter!.sichtbar}\n'
                  '${[for (final x in s.k.inhalt(s.unter!)) '${x.cmid}|${x.modul}|${x.name}'].join('\n')}',
          'ziel': s.ziel == null
              ? ''
              : '${s.ziel!.id}|${s.ziel!.titel}\n'
                  '${[for (final x in s.ziel!.aktivitaeten) '${x.cmid}|${x.name}'].join('\n')}',
          'vor': s.vor == null ? '' : '${s.vor!.cmid}|${s.vor!.name}',
          'stelle': [
            for (final x in s.k.nachId[stelle]?.aktivitaeten ?? const <KursAktivitaet>[])
              '${x.cmid}|${x.modul}|${x.name}',
          ].join('\n'),
        };
      },
      zielstand: (s) => {
        'aktion': 'cm_duplicate',
        'cmid': '${s.c.cmid}',
        'zielAbschnitt': '${zielAbschnittId ?? s.c.abschnittId}',
        'vorCmid': '${vorCmid ?? ''}',
        'sichtbar': folgt(s) == null ? 'false' : 'folgt ${folgt(s)!.id}',
      },
      anfrage: (s) async {
        final c = s.c;
        if (zielAbschnittId != null) {
          final ziel = s.ziel;
          if (ziel == null) throw MoodleFehler('Abschnitt id $zielAbschnittId gibt es in Kurs $kurs nicht.');
          if (c.unterabschnittId == zielAbschnittId) {
            throw MoodleFehler('Ein Unterabschnitt kann nicht in sich selbst liegen.');
          }
          if (c.unterabschnittId != null && ziel.istUnterabschnitt) {
            throw MoodleFehler('Unterabschnitte lassen sich nicht ineinander schachteln.');
          }
          if (vorCmid != null && s.vor == null) {
            throw MoodleFehler('cmid $vorCmid liegt nicht im Abschnitt „${ziel.titel}".');
          }
        }
        kursText = await kursBezeichnung(moodle, kurs);
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [kurs]),
          titel: 'Duplizieren?',
          punkte: [
            '${typName(c.modul)} „${c.name}" (cmid ${c.cmid}) in $kursText',
            'Die Kopie kommt ${zielAbschnittId == null ? 'direkt unter das Original' : 'nach „${s.ziel!.titel}"'}, '
                'heißt „${c.name} (Kopie)" und '
                '${folgt(s) == null ? 'wird verborgen' : 'erscheint mit dem verborgenen ${kursAbschnittText(folgt(s)!)}'}.',
            if (folgt(s) != null) folgtHinweis,
            'Am Original ändert sich nichts. Ohne Daten von Lernenden.',
          ],
          vergleich: const [],
          knopf: 'Duplizieren',
          ohneEntscheidung: 'wird nichts kopiert',
          ab: Bestaetigungen.alle,
        );
      },
      aktionen: (s) {
        final stelle = zielAbschnittId ?? s.c.abschnittId;
        final vorher = s.k.nachCmid.keys.toSet();
        final folgtAbschnitt = folgt(s) != null;
        final mussVerbergen = !folgtAbschnitt && (s.unter != null ? s.unter!.sichtbar : s.c.sichtbar);
        return [
          Schreibaktion(
            '${typName(s.c.modul)} „${s.c.name}" duplizieren',
            () async => () async {
              try {
                await kursAktion(
                  moodle,
                  kurs,
                  'cm_duplicate',
                  [s.c.cmid],
                  zielAbschnitt: zielAbschnittId,
                  zielCmid: vorCmid,
                );
              } catch (x) {
                ersterFehler = x;
                rethrow;
              }
            },
          ),
          // Moodle verbirgt die Kopie womöglich, wenn es sie in einen verborgenen
          // Abschnitt schiebt (moveto_module). Unterabschnitte bleiben, wie sie sind.
          if (folgtAbschnitt && s.unter == null)
            Schreibaktion(
              'Kopie von „${s.c.name}" dem Abschnitt folgen lassen',
              () async {
                final k = await kursLesen(moodle, kurs);
                final neu = neueIn(k, stelle, vorher, s.c.modul);
                // Nicht eindeutig oder der Abschnitt ist inzwischen sichtbar: nichts zeigen.
                if (neu.length != 1 || neu.single.sichtbar || k.verborgenerAbschnitt(neu.single) == null) {
                  return () async {};
                }
                kopieId = neu.single.cmid;
                return () => kursAktion(moodle, kurs, 'cm_show', [kopieId!]);
              },
            ),
          if (mussVerbergen)
            Schreibaktion(
              'Kopie von „${s.c.name}" verbergen',
              () async {
                final k = await kursLesen(moodle, kurs);
                final neu = neueIn(k, stelle, vorher, s.c.modul);
                if (neu.length != 1) {
                  throw MoodleFehler(
                    'Dupliziert, aber die Kopie ist nicht eindeutig zu finden (${neu.length} neue '
                    '${typName(s.c.modul)}-Einträge in „${k.nachId[stelle]?.titel}"). Bitte mit kurs_uebersicht prüfen.',
                  );
                }
                kopieId = neu.single.cmid;
                final unter = neu.single.unterabschnittId == null ? null : k.nachId[neu.single.unterabschnittId];
                if (!(unter != null ? unter.sichtbar : neu.single.sichtbar)) return () async {};
                return () => kursAktion(
                      moodle,
                      kurs,
                      unter != null ? 'section_hide' : 'cm_hide',
                      [unter?.id ?? kopieId!],
                    );
              },
            ),
        ];
      },
      pruefen: (s) async {
        final stelle = zielAbschnittId ?? s.c.abschnittId;
        final vorher = s.k.nachCmid.keys.toSet();
        final k = await kursLesen(moodle, kurs);
        kNachher = k;
        if (ersterFehler != null) {
          if (fehlerfolge(ersterFehler!) != Fehlerfolge.offenHalten) return const Rueckprobe();
          final neu = neueIn(k, stelle, vorher, s.c.modul);
          if (neu.length == 1) {
            kopieId = neu.single.cmid;
            kopieNachher = neu.single;
          }
          return const Rueckprobe();
        }
        if (kopieId == null) {
          final neu = neueIn(k, stelle, vorher, s.c.modul);
          if (neu.length != 1) {
            return Rueckprobe(abweichungen: [
              'Kopie nicht eindeutig zu finden (${neu.length} neue ${typName(s.c.modul)}-Einträge in „${k.nachId[stelle]?.titel}")',
            ]);
          }
          kopieId = neu.single.cmid;
        }
        final kopie = k.nachCmid[kopieId!];
        if (kopie == null) {
          return Rueckprobe(abweichungen: ['Die Kopie (cmid $kopieId) steht nicht mehr in der Kursstruktur']);
        }
        kopieNachher = kopie;
        kopieUnterNachher = kopie.unterabschnittId == null ? null : k.nachId[kopie.unterabschnittId];

        final probe = Probe();
        probe.pruefe(nameNormal(kopie.name).startsWith(nameNormal(s.c.name)), 'Name (gelesen „${kopie.name}")');
        final liste = k.nachId[stelle]?.aktivitaeten.map((x) => x.cmid).toList() ?? const [];
        pos = liste.indexOf(kopieId!);
        anzahl = liste.length;
        final erwartet = vorCmid != null
            ? pos + 1 < liste.length && liste[pos + 1] == vorCmid
            : zielAbschnittId != null
                ? pos == liste.length - 1
                : pos > 0 && liste[pos - 1] == s.c.cmid;
        probe.pruefe(erwartet, 'Position (${pos + 1} von ${liste.length})');
        if (folgt(s) == null) {
          probe.pruefe(!(kopieUnterNachher?.sichtbar ?? kopie.sichtbar), 'verborgen');
        } else {
          probe.pruefe(k.verdeckt(kopie), 'Abschnitt noch verborgen');
          if (s.unter == null) probe.pruefe(kopie.sichtbar, 'folgt dem Abschnitt');
        }
        final origUnter = s.c.unterabschnittId == null ? null : k.nachId[s.c.unterabschnittId];
        if (origUnter != null && kopieUnterNachher != null) {
          kursInhaltVergleichen(probe, k, origUnter, kopieUnterNachher!, vorher);
        }

        gelesen = await kursFormulareVergleichen(
          moodle,
          probe,
          Formularziel.aktivitaet(s.c.cmid),
          Formularziel.aktivitaet(kopieId!),
          arbeitsordner,
          ohne: const {'name', 'visible', 'cmidnumber'},
        );
        // Bei einem Test: Liegen die Fragen der Kopie in derselben Bank und sind es dieselben Fragen
        // wie im Original? Scheitert das, bleibt die Kopie gültig und die Antwort sagt, dass es nicht geprüft ist.
        if (s.c.modul == 'quiz') {
          try {
            final kopieTest = await testLesen(moodle, kopieId!, banken: true);
            final quelleTest = await testLesen(moodle, s.c.cmid);
            herkunft = 'Herkunft der Fragen in der Kopie: ${kopieTest.herkunftText(quelle: quelleTest)}';
          } on MoodleFehler catch (e) {
            herkunft = 'Herkunft der Fragen nicht geprüft (${e.meldung}); mit test_lesen nachsehen.';
          }
        }
        return Rueckprobe(abweichungen: probe.abweichend, nichtGeprueft: probe.nichtGeprueft);
      },
      meldung: (s, _) {
        final stelle = zielAbschnittId ?? s.c.abschnittId;
        if (ersterFehler != null && fehlerfolge(ersterFehler!) == Fehlerfolge.offenHalten) {
          return 'Ausgang unklar: ${typName(s.c.modul)} „${s.c.name}" (cmid ${s.c.cmid}) in $kursText.';
        }
        if (ersterFehler != null) {
          return 'Nicht dupliziert: ${typName(s.c.modul)} „${s.c.name}" (cmid ${s.c.cmid}) in $kursText.';
        }
        if (kopieNachher == null) {
          return 'Dupliziert: ${typName(s.c.modul)} „${s.c.name}" (cmid ${s.c.cmid}) in $kursText, aber die Kopie ist nicht eindeutig zu finden.';
        }
        final istVerborgen = !(kopieUnterNachher?.sichtbar ?? kopieNachher!.sichtbar);
        return 'Dupliziert: ${typName(s.c.modul)} „${s.c.name}" (cmid ${s.c.cmid}) in $kursText. Kopie: „${kopieNachher!.name}", '
            'cmid $kopieId, in „${kNachher?.nachId[stelle]?.titel}", Position ${pos + 1} von $anzahl, '
            '${istVerborgen
                ? 'verborgen'
                : kNachher?.verborgenerAbschnitt(kopieNachher!) != null
                    ? 'folgt dem verborgenen Abschnitt'
                    : 'SICHTBAR'}.';
      },
      nachsatz: (s) {
        if (ersterFehler != null) {
          if (kopieNachher != null) {
            return 'Hinweis: In Moodle steht bereits eine Kopie „${kopieNachher!.name}" (cmid $kopieId).';
          }
          return null;
        }
        if (gelesen == null) return null;
        final origUnter = s.c.unterabschnittId == null ? null : kNachher?.nachId[s.c.unterabschnittId];
        return [
          ?herkunft,
          if (origUnter != null && kopieUnterNachher != null && kNachher != null)
            kursZuordnung(kNachher!, origUnter, kopieUnterNachher!),
          'Die Kopie ist gelesen, zum Bearbeiten: ${gelesen!.ordner} (Name ändern mit aendern, Einstellung name). '
              '${folgt(s) != null && (kopieUnterNachher?.sichtbar ?? kopieNachher?.sichtbar ?? false)
                  ? 'Sie erscheint mit dem Abschnitt. $folgtHinweis'
                  : 'Sichtbar machen mit sichtbarkeit_setzen, wenn sie fertig ist.'}',
        ].join('\n');
      },
    ),
  );
  return ergebnis.text;
}

Future<String> _abschnittDuplizieren(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int kurs,
  required int abschnittId,
  required String name,
  required String arbeitsordner,
}) async {
  var kursText = 'Kurs $kurs';
  Object? ersterFehler;
  int? kopieId;
  KursAbschnitt? kopieNachher;
  KursStruktur? kNachher;
  FormularGelesen? gelesen;

  List<KursAbschnitt> neueIn(KursStruktur k, Set<int> vorher) =>
      k.abschnitte.where((x) => !vorher.contains(x.id) && !x.istUnterabschnitt).toList();

  final ergebnis = await schreibvorgang<_DuplizierenAbschnittStand>(
    moodle,
    freigaben,
    Schreibauftrag(
      ziel: Formularziel.kurs(kurs),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.a.titel, was: 'Abschnitt id $abschnittId'),
      lesen: () async {
        final k = await kursLesen(moodle, kurs);
        final a = k.nachId[abschnittId];
        if (a == null) throw MoodleFehler('Abschnitt id $abschnittId gibt es in Kurs $kurs nicht (kurs_uebersicht).');
        return (k: k, a: a);
      },
      stand: (s) => {
        'titel': s.a.titel,
        'sichtbar': '${s.a.sichtbar}',
        'haupt': [for (final x in s.k.abschnitte) if (!x.istUnterabschnitt) '${x.id}|${x.titel}'].join('\n'),
        'inhalt': [for (final c in s.k.inhalt(s.a)) '${c.cmid}|${c.modul}|${c.name}'].join('\n'),
      },
      zielstand: (s) => {
        'aktion': 'section_duplicate',
        'abschnitt': '${s.a.id}',
        'sichtbar': 'false',
      },
      anfrage: (s) async {
        final a = s.a;
        if (a.istUnterabschnitt) {
          throw MoodleFehler('Einen Unterabschnitt dupliziert man über seine Kopf-Aktivität (cmid, Typ subsection).');
        }
        if (a.nummer == 0) {
          throw MoodleFehler('Den allgemeinen Abschnitt (Nummer 0) dupliziert die App nicht.');
        }
        kursText = await kursBezeichnung(moodle, kurs);
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [kurs]),
          titel: 'Abschnitt duplizieren?',
          punkte: [
            'Abschnitt „${a.titel}" (id ${a.id}) in $kursText',
            kursInhaltText(s.k, a),
            'Die Kopie kommt direkt dahinter, heißt „${a.titel} (Kopie)" und wird verborgen.',
            'Am Original ändert sich nichts. Ohne Daten von Lernenden.',
          ],
          vergleich: const [],
          knopf: 'Duplizieren',
          ohneEntscheidung: 'wird nichts kopiert',
          ab: Bestaetigungen.alle,
        );
      },
      aktionen: (s) {
        final vorher = s.k.nachId.keys.toSet();
        return [
          Schreibaktion(
            'Abschnitt „${s.a.titel}" duplizieren',
            () async => () async {
              try {
                await kursAktion(moodle, kurs, 'section_duplicate', [s.a.id]);
              } catch (x) {
                ersterFehler = x;
                rethrow;
              }
            },
          ),
          if (s.a.sichtbar)
            Schreibaktion(
              'Kopie von Abschnitt „${s.a.titel}" verbergen',
              () async {
                final k = await kursLesen(moodle, kurs);
                final neu = neueIn(k, vorher);
                if (neu.length != 1) {
                  throw MoodleFehler(
                    'Dupliziert, aber die Kopie ist nicht eindeutig zu finden (${neu.length} neue '
                    'Abschnitte). Bitte mit kurs_uebersicht prüfen.',
                  );
                }
                kopieId = neu.single.id;
                if (!neu.single.sichtbar) return () async {};
                return () => kursAktion(moodle, kurs, 'section_hide', [kopieId!]);
              },
            ),
        ];
      },
      pruefen: (s) async {
        final vorher = s.k.nachId.keys.toSet();
        final vorherCms = s.k.nachCmid.keys.toSet();
        final k = await kursLesen(moodle, kurs);
        kNachher = k;
        if (ersterFehler != null) {
          if (fehlerfolge(ersterFehler!) != Fehlerfolge.offenHalten) return const Rueckprobe();
          final neu = neueIn(k, vorher);
          if (neu.length == 1) {
            kopieId = neu.single.id;
            kopieNachher = neu.single;
          }
          return const Rueckprobe();
        }
        if (kopieId == null) {
          final neu = neueIn(k, vorher);
          if (neu.length != 1) {
            return Rueckprobe(abweichungen: ['Kopie nicht eindeutig zu finden (${neu.length} neue Abschnitte)']);
          }
          kopieId = neu.single.id;
        }
        final kopie = k.nachId[kopieId!];
        if (kopie == null) {
          return Rueckprobe(abweichungen: ['Die Kopie (Abschnitt id $kopieId) steht nicht mehr in der Kursstruktur']);
        }
        kopieNachher = kopie;
        final original = k.nachId[s.a.id] ?? s.a;

        final probe = Probe();
        final haupt = k.abschnitte.where((x) => !x.istUnterabschnitt).map((x) => x.id).toList();
        final i = haupt.indexOf(kopieId!);
        probe.pruefe(i > 0 && haupt[i - 1] == s.a.id, 'direkt hinter dem Original');
        probe.pruefe(!kopie.sichtbar, 'verborgen');
        kursInhaltVergleichen(probe, k, original, kopie, vorherCms);
        // Die Beschreibung mit ihren Dateien. Nicht jede Aktivität einzeln: das
        // wären zwei Formularabrufe je Aktivität.
        gelesen = await kursFormulareVergleichen(
          moodle,
          probe,
          Formularziel.abschnitt(s.a.id),
          Formularziel.abschnitt(kopieId!),
          arbeitsordner,
          ohne: const {'name'},
        );
        return Rueckprobe(abweichungen: probe.abweichend);
      },
      meldung: (s, _) {
        if (ersterFehler != null && fehlerfolge(ersterFehler!) == Fehlerfolge.offenHalten) {
          return 'Ausgang unklar: Abschnitt „${s.a.titel}" (id ${s.a.id}) in $kursText.';
        }
        if (ersterFehler != null) {
          return 'Nicht dupliziert: Abschnitt „${s.a.titel}" (id ${s.a.id}) in $kursText.';
        }
        if (kopieNachher == null) {
          return 'Dupliziert: Abschnitt „${s.a.titel}" (id ${s.a.id}) in $kursText, aber die Kopie ist nicht eindeutig zu finden.';
        }
        return 'Dupliziert: Abschnitt „${s.a.titel}" (id ${s.a.id}) in $kursText. Kopie: „${kopieNachher!.titel}", '
            'id $kopieId, Nummer ${kopieNachher!.nummer}, direkt dahinter, '
            '${kopieNachher!.sichtbar ? 'SICHTBAR' : 'verborgen'}.';
      },
      nachsatz: (s) {
        if (ersterFehler != null) {
          if (kopieNachher != null) {
            return 'Hinweis: In Moodle steht bereits eine Kopie „${kopieNachher!.titel}" (Abschnitt id $kopieId).';
          }
          return null;
        }
        if (gelesen == null || kopieNachher == null || kNachher == null) return null;
        final original = kNachher!.nachId[s.a.id] ?? s.a;
        return [
          kursZuordnung(kNachher!, original, kopieNachher!),
          'Beschreibung der Kopie gelesen nach: ${gelesen!.ordner}. Sichtbar machen mit sichtbarkeit_setzen, wenn '
              'die Kopie fertig ist.',
        ].join('\n');
      },
    ),
  );
  return ergebnis.text;
}
