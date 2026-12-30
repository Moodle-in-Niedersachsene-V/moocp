import '../../freigabe.dart';
import '../formular_transport.dart';
import '../kurs.dart';
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';
import '../schreiben.dart';
import 'gemeinsam.dart';

typedef _VerschiebenCmStand = ({
  KursStruktur k,
  KursAktivitaet c,
  KursAbschnitt? zielAbschnitt,
  KursAktivitaet? vor,
});

typedef _VerschiebenAbschnittStand = ({
  KursStruktur k,
  KursAbschnitt a,
  KursAbschnitt? hinter,
});

/// Was in einem verborgenen Abschnitt liegt oder selbst verborgen ist und durch
/// das Verschieben nach [ziel] sichtbar werden kann, samt dem Inhalt eines
/// Unterabschnitts. Moodle stellt dabei die Sichtbarkeit wieder her, die eine
/// Aktivität vor dem Verbergen ihres Abschnitts hatte (moveto_module).
List<KursAktivitaet> _kannErscheinen(KursStruktur k, KursAktivitaet c, KursAbschnitt? ziel) {
  if (ziel == null || ziel.id == c.abschnittId || k.abschnittKette(ziel.id).any((a) => !a.sichtbar)) return const [];
  final unter = k.nachId[c.unterabschnittId];
  return [for (final x in [c, if (unter != null) ...k.inhalt(unter)]) if (k.verdeckt(x)) x];
}

Future<String> verschieben(MoodleZugang moodle, Freigaben freigaben,
    {required int kurs,
    int? cmid,
    int? abschnittId,
    required String name,
    int? zielAbschnittId,
    int? vorCmid,
    int? nachAbschnittId,
    int? einrueckung}) async {
  if ((cmid == null) == (abschnittId == null)) {
    throw MoodleFehler('Genau eines angeben: cmid (Aktivität) oder abschnitt_id (Abschnitt).');
  }
  if (einrueckung != null) einrueckungPruefen(einrueckung);
  if (cmid != null) {
    return _aktivitaetVerschieben(
      moodle,
      freigaben,
      kurs: kurs,
      cmid: cmid,
      name: name,
      zielAbschnittId: zielAbschnittId,
      vorCmid: vorCmid,
      einrueckung: einrueckung,
    );
  }
  if (einrueckung != null) {
    throw MoodleFehler('einrueckung gilt nur für Aktivitäten, nicht für Abschnitte.');
  }
  return _abschnittVerschieben(
    moodle,
    freigaben,
    kurs: kurs,
    abschnittId: abschnittId!,
    name: name,
    nachAbschnittId: nachAbschnittId,
  );
}

Future<String> _aktivitaetVerschieben(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int kurs,
  required int cmid,
  required String name,
  required int? zielAbschnittId,
  required int? vorCmid,
  required int? einrueckung,
}) async {
  // Nur die Einrückung ändern: Die Aktivität bleibt, wo sie ist (kein cm_move).
  final nurEinrueckung = zielAbschnittId == null && einrueckung != null;
  if (nurEinrueckung && vorCmid != null) {
    throw MoodleFehler('vor_cmid braucht ziel_abschnitt_id: In welchen Abschnitt?');
  }
  if (zielAbschnittId == null && !nurEinrueckung) {
    throw MoodleFehler('ziel_abschnitt_id fehlt: In welchen Abschnitt? (Oder nur einrueckung angeben.)');
  }

  Object? ersterFehler;
  int? einzugVorher;
  KursStruktur? kNachher;
  var pos = -1;
  var anzahl = 0;
  int? danachEinzug;
  var einzugOk = false;

  try {
    final ergebnis = await schreibvorgang<_VerschiebenCmStand>(
      moodle,
      freigaben,
      Schreibauftrag(
        ziel: Formularziel.kurs(kurs),
        name: NameGeprueft(genannt: name, inMoodle: (s) => s.c.name, was: 'cmid $cmid'),
        lesen: () async {
          final k = await kursLesen(moodle, kurs);
          final c = k.nachCmid[cmid];
          if (c == null) throw MoodleFehler('cmid $cmid gibt es in Kurs $kurs nicht (kurs_uebersicht).');
          final zielId = zielAbschnittId ?? c.abschnittId;
          final ziel = k.nachId[zielId];
          final vor = vorCmid == null || ziel == null
              ? null
              : ziel.aktivitaeten.where((x) => x.cmid == vorCmid).firstOrNull;
          return (k: k, c: c, zielAbschnitt: ziel, vor: vor);
        },
        stand: (s) => {
          'name': s.c.name,
          'abschnitt': '${s.c.abschnittId}',
          'sichtbar': [
            '${s.c.sichtbarkeit.name}|${s.k.verborgenerAbschnitt(s.c)?.id ?? ''}',
            if (s.zielAbschnitt case final z?) '${s.k.abschnittKette(z.id).every((a) => a.sichtbar)}',
            for (final x in _kannErscheinen(s.k, s.c, s.zielAbschnitt)) '${x.cmid}|${x.name}|${x.sichtbarkeit.name}',
          ].join('\n'),
          'einzug': '${s.c.einzug}',
          'quelle': [
            for (final x in s.k.nachId[s.c.abschnittId]?.aktivitaeten ?? const <KursAktivitaet>[])
              '${x.cmid}|${x.name}',
          ].join('\n'),
          'ziel': s.zielAbschnitt == null
              ? 'fehlt'
              : '${s.zielAbschnitt!.id}|${s.zielAbschnitt!.titel}\n'
                  '${[for (final x in s.zielAbschnitt!.aktivitaeten) '${x.cmid}|${x.name}'].join('\n')}',
          'vor': s.vor == null ? '' : '${s.vor!.cmid}|${s.vor!.name}',
        },
        zielstand: (s) => {
          'cmid': '${s.c.cmid}',
          'zielAbschnitt': '${s.zielAbschnitt?.id ?? ''}',
          'vorCmid': '${vorCmid ?? ''}',
          'einrueckung': '${einrueckung ?? s.c.einzug}',
        },
        anfrage: (s) async {
          final c = s.c;
          if (nurEinrueckung && einrueckung == c.einzug) {
            throw KursNichtsZuAendern(
              '${typName(c.modul)} „${c.name}" ist schon auf Einrückung $einrueckung; nichts geändert. verified: true',
            );
          }
          final zielId = zielAbschnittId ?? c.abschnittId;
          final ziel = s.zielAbschnitt;
          if (ziel == null) throw MoodleFehler('Abschnitt id $zielId gibt es in Kurs $kurs nicht.');
          if (c.unterabschnittId == zielId) {
            throw MoodleFehler('Ein Unterabschnitt kann nicht in sich selbst liegen.');
          }
          if (vorCmid != null && s.vor == null) {
            throw MoodleFehler('cmid $vorCmid liegt nicht im Abschnitt „${ziel.titel}".');
          }
          final kursText = await kursBezeichnung(moodle, kurs);
          return FreigabeAnfrage(
            testziel: Testziel(kurse: [kurs]),
            titel: 'Verschieben?',
            punkte: [
              '${typName(c.modul)} „${c.name}" in $kursText',
              if (nurEinrueckung)
                'bleibt in „${ziel.titel}" an seiner Stelle'
              else
                'von „${s.k.nachId[c.abschnittId]?.titel ?? '?'}" nach „${ziel.titel}", '
                    '${s.vor == null ? 'ans Ende' : 'vor „${s.vor!.name}"'}',
              if (_kannErscheinen(s.k, c, ziel) case final l when l.isNotEmpty) ...[
                if ([for (final x in l) if (x.sichtbar) x] case final sofort when sofort.isNotEmpty)
                  'Damit für Lernende SOFORT SICHTBAR, bisher verbarg es nur der Abschnitt: ${kursAlleNamen(sofort)}',
                if ([for (final x in l) if (!x.sichtbar) x] case final vielleicht when vielleicht.isNotEmpty)
                  'Jetzt verborgen: ${kursAlleNamen(vielleicht)}. Wurde es nur zusammen mit seinem Abschnitt verborgen, '
                      'macht Moodle es am Ziel wieder sichtbar.',
                if ([for (final x in l) if (s.k.lehrermaterial(x)) x] case final v when v.isNotEmpty)
                  'ACHTUNG, klingt nach Lehrermaterial: ${kursAlleNamen(v)}',
              ],
              if (einrueckung != null && einrueckung != c.einzug) 'Einrückung von ${c.einzug} auf $einrueckung',
            ],
            vergleich: const [],
            knopf: nurEinrueckung ? 'Einrücken' : 'Verschieben',
          );
        },
        aktionen: (s) => [
          if (!nurEinrueckung)
            Schreibaktion(
              '${typName(s.c.modul)} „${s.c.name}" nach „${s.zielAbschnitt!.titel}" verschieben',
              () async => () async {
                // Before sending: it may be visible even with an unclear outcome.
                moodle.gezeigt.addAll([for (final x in _kannErscheinen(s.k, s.c, s.zielAbschnitt)) x.cmid]);
                try {
                  await kursAktion(
                    moodle,
                    kurs,
                    'cm_move',
                    [s.c.cmid],
                    zielAbschnitt: s.zielAbschnitt!.id,
                    zielCmid: vorCmid,
                  );
                } catch (x) {
                  ersterFehler = x;
                  rethrow;
                }
              },
            ),
          if (einrueckung != null)
            Schreibaktion(
              'Einrückung von „${s.c.name}" auf Stufe $einrueckung setzen',
              () async {
                final k = nurEinrueckung ? s.k : await kursLesen(moodle, kurs);
                final jetzt = k.nachCmid[s.c.cmid]?.einzug;
                if (jetzt == null) {
                  throw MoodleFehler('Einrückung: Aktivität ${s.c.cmid} in der Kursstruktur nicht gefunden.');
                }
                einzugVorher = jetzt;
                final schritte = einrueckung - jetzt;
                return () async {
                  try {
                    for (var i = 0; i < schritte.abs(); i++) {
                      await kursAktion(moodle, kurs, schritte > 0 ? 'cm_moveright' : 'cm_moveleft', [s.c.cmid]);
                    }
                  } catch (x) {
                    if (nurEinrueckung) ersterFehler = x;
                    rethrow;
                  }
                };
              },
            ),
        ],
        pruefen: (s) async {
          final k = await kursLesen(moodle, kurs);
          kNachher = k;
          final zielId = s.zielAbschnitt!.id;
          final liste = k.nachId[zielId]?.aktivitaeten.map((x) => x.cmid).toList() ?? const [];
          pos = liste.indexOf(s.c.cmid);
          anzahl = liste.length;
          danachEinzug = k.nachCmid[s.c.cmid]?.einzug;
          einzugOk = einrueckung == null || danachEinzug == einrueckung;

          if (ersterFehler != null && fehlerfolge(ersterFehler!) == Fehlerfolge.verwerfen) {
            return const Rueckprobe();
          }

          final abweichungen = <String>[];
          if (!nurEinrueckung) {
            final ortOk = pos >= 0 && (vorCmid == null ? pos == liste.length - 1 : pos + 1 < liste.length && liste[pos + 1] == vorCmid);
            if (!ortOk && ersterFehler == null) {
              abweichungen.add(
                pos < 0
                    ? '${typName(s.c.modul)} „${s.c.name}" in „${k.nachId[zielId]?.titel ?? s.zielAbschnitt!.titel}" nicht gefunden'
                    : 'Position ${pos + 1} von $anzahl statt erwartet',
              );
            }
          }
          if (einrueckung != null && !einzugOk) {
            abweichungen.add(
              'Einrückung: verlangt $einrueckung, in Moodle jetzt ${danachEinzug ?? '?'} (vorher ${einzugVorher ?? s.c.einzug}). '
              'Nicht wiederholt; die Einrückung ist mit dem Kursformat oder den Moodle-Grenzen so nicht erreichbar',
            );
          }
          return Rueckprobe(abweichungen: abweichungen);
        },
        meldung: (s, _) {
          if (nurEinrueckung) {
            return einzugOk
                ? '${typName(s.c.modul)} „${s.c.name}": Einrückung von ${einzugVorher ?? s.c.einzug} auf $einrueckung gesetzt.'
                : '${typName(s.c.modul)} „${s.c.name}": Einrückung ist jetzt ${danachEinzug ?? '?'} (vorher ${einzugVorher ?? s.c.einzug}).';
          }
          final zielTitel = kNachher?.nachId[s.zielAbschnitt!.id]?.titel ?? s.zielAbschnitt!.titel;
          final ort = '${typName(s.c.modul)} „${s.c.name}" liegt jetzt in „$zielTitel"'
              '${pos < 0 ? ' -- NICHT gefunden' : ', Position ${pos + 1} von $anzahl'}';
          if (einrueckung != null && einzugOk) {
            return '$ort; Einrückung von ${einzugVorher ?? s.c.einzug} auf $einrueckung gesetzt.';
          }
          return '$ort.';
        },
        nachsatz: (s) {
          final k = kNachher;
          if (k == null) return null;
          final erschienen = [
            for (final x in _kannErscheinen(s.k, s.c, s.zielAbschnitt))
              if (k.nachCmid[x.cmid] case final n? when !k.verdeckt(n)) n,
          ];
          if (erschienen.isEmpty) return null;
          return 'Durch das Verschieben jetzt für Lernende SICHTBAR: ${kursAlleNamen(erschienen)}.'
              '${erschienen.any(k.lehrermaterial) ? ' ACHTUNG, darunter klingt etwas nach Lehrermaterial: der Lehrkraft nennen.' : ''}';
        },
      ),
    );
    return ergebnis.text;
  } on KursNichtsZuAendern catch (x) {
    return x.antwort;
  }
}

Future<String> _abschnittVerschieben(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int kurs,
  required int abschnittId,
  required String name,
  required int? nachAbschnittId,
}) async {
  Object? ersterFehler;
  KursStruktur? kNachher;
  var pos = -1;

  final ergebnis = await schreibvorgang<_VerschiebenAbschnittStand>(
    moodle,
    freigaben,
    Schreibauftrag(
      ziel: Formularziel.kurs(kurs),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.a.titel, was: 'Abschnitt id $abschnittId'),
      lesen: () async {
        final k = await kursLesen(moodle, kurs);
        final a = k.nachId[abschnittId];
        if (a == null) throw MoodleFehler('Abschnitt id $abschnittId gibt es in Kurs $kurs nicht (kurs_uebersicht).');
        final hinter = nachAbschnittId == null ? null : k.nachId[nachAbschnittId];
        return (k: k, a: a, hinter: hinter);
      },
      stand: (s) => {
        'titel': s.a.titel,
        'hinter': s.hinter == null ? 'fehlt' : '${s.hinter!.id}|${s.hinter!.titel}',
        'haupt': [for (final x in s.k.abschnitte) if (!x.istUnterabschnitt) '${x.id}|${x.titel}'].join('\n'),
        'inhalt': [for (final c in s.k.inhalt(s.a)) '${c.cmid}|${c.name}'].join('\n'),
      },
      zielstand: (s) => {
        'abschnitt': '${s.a.id}',
        'nach': '${nachAbschnittId ?? ''}',
      },
      anfrage: (s) async {
        final a = s.a;
        if (a.istUnterabschnitt) {
          throw MoodleFehler('Einen Unterabschnitt verschiebt man über seine Kopf-Aktivität (cmid, Typ subsection).');
        }
        if (nachAbschnittId == null) throw MoodleFehler('nach_abschnitt_id fehlt: Hinter welchen Abschnitt?');
        final hinter = s.hinter;
        if (hinter == null || hinter.istUnterabschnitt) {
          throw MoodleFehler('Abschnitt id $nachAbschnittId gibt es in Kurs $kurs nicht als Hauptabschnitt.');
        }
        if (a.nummer == 0) throw MoodleFehler('Den allgemeinen Abschnitt (Nummer 0) verschiebt Moodle nicht.');
        final kursText = await kursBezeichnung(moodle, kurs);
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [kurs]),
          titel: 'Abschnitt verschieben?',
          punkte: [
            'Abschnitt „${a.titel}" in $kursText',
            'hinter „${hinter.titel}"',
            kursInhaltText(s.k, a),
            'Abschnitte mit Standardnamen („Thema 5") heißen danach nach ihrer neuen Position.',
          ],
          vergleich: const [],
          knopf: 'Verschieben',
        );
      },
      aktionen: (s) => [
        Schreibaktion(
          'Abschnitt „${s.a.titel}" hinter „${s.hinter!.titel}" verschieben',
          () async => () async {
            try {
              await kursAktion(moodle, kurs, 'section_move_after', [s.a.id], zielAbschnitt: nachAbschnittId);
            } catch (x) {
              ersterFehler = x;
              rethrow;
            }
          },
        ),
      ],
      pruefen: (s) async {
        final k = await kursLesen(moodle, kurs);
        kNachher = k;
        final haupt = k.abschnitte.where((x) => !x.istUnterabschnitt).map((x) => x.id).toList();
        pos = haupt.indexOf(s.a.id);
        if (ersterFehler != null && fehlerfolge(ersterFehler!) == Fehlerfolge.verwerfen) {
          return const Rueckprobe();
        }
        final ok = pos > 0 && haupt[pos - 1] == nachAbschnittId;
        return Rueckprobe(
          abweichungen: [
            if (!ok && ersterFehler == null)
              'Abschnitt „${k.nachId[s.a.id]?.titel ?? s.a.titel}" steht an Position $pos statt hinter „${s.hinter!.titel}"',
          ],
        );
      },
      meldung: (s, _) => 'Abschnitt „${kNachher?.nachId[s.a.id]?.titel ?? s.a.titel}" steht jetzt an Position $pos.',
    ),
  );
  return ergebnis.text;
}
