import '../../freigabe.dart';
import '../formular_transport.dart';
import '../kurs.dart';
import '../learningmap_checks.dart';
import '../lernlandkarte.dart' show checkLearningMapWarnings, lernlandkarteLesen;
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';
import '../schreiben.dart';
import 'gemeinsam.dart';

Future<String?> _learningMapVisibilityWarnings(
  MoodleZugang moodle,
  KursAktivitaet mapActivity,
  KursStruktur structure, {
  bool includeName = false,
}) async {
  try {
    final form = await formularHolen(moodle, Formularziel.aktivitaet(mapActivity.cmid).adresse);
    final mapData = lernlandkarteLesen(form.form);
    final placestore = mapData?['placestore'];
    if (placestore is! Map<String, dynamic>) return null;
    final warnings = await checkLearningMapWarnings(
      moodle,
      LearningMapGraph.fromPlacestore(placestore),
      structure,
    );
    if (warnings.isEmpty) return null;
    final heading = includeName
        ? 'Hinweise zur Lernlandkarte „${mapActivity.name}“:'
        : 'Hinweise zur Lernlandkarte:';
    return '$heading\n- ${warnings.join('\n- ')}';
  } catch (_) {
    // Post-write warning collection must never turn a verified visibility
    // change into an unclear E37 lock.
    return 'Lernlandkarte „${mapActivity.name}“: Erreichbarkeit und Abschlussbedingungen nicht geprüft.';
  }
}

/// Die Aktivitäten, die „verfügbar ohne Link" eingestellt sind. In einem
/// verborgenen Abschnitt meldet Moodle das für jede nicht einzeln verborgene.
List<KursAktivitaet> _ohneLink(KursStruktur k, List<KursAktivitaet> inhalt) => [
      for (final c in inhalt)
        if (c.sichtbarkeit == Sichtbarkeit.ohneLink && !k.folgtAbschnitt(c)) c,
    ];

/// Was Lernende sehen, wenn der Abschnitt [a] sichtbar wird und [mit] mitgeschaltet
/// wird. Ob eine verborgene Aktivität einzeln oder nur mit dem Abschnitt verborgen
/// wurde (visibleold), nennt Moodles Kursstatus nicht.
List<String> _wirkungDesZeigens(KursStruktur k, KursAbschnitt a, List<KursAktivitaet> mit) {
  final mitIds = {for (final c in mit) c.cmid};
  final koepfe = {for (final c in k.inhalt(a)) c.unterabschnittId: c.cmid};
  bool offen(KursAktivitaet c) => k
      .abschnittKette(c.abschnittId)
      .takeWhile((x) => x.id != a.id)
      .every((x) => x.sichtbar || mitIds.contains(koepfe[x.id]));
  final inhalt = k.inhalt(a);
  final erscheint = [for (final c in inhalt) if ((c.sichtbar || mitIds.contains(c.cmid)) && offen(c)) c];
  final rest = [for (final c in inhalt) if (!erscheint.contains(c)) c];
  // Wieder sichtbar macht Moodle nur etwas in einem Abschnitt, den es jetzt zeigt.
  bool unberuehrt(KursAktivitaet c) => k.nachId[c.abschnittId]?.sichtbar ?? false;
  final bleibt = [for (final c in rest) if (unberuehrt(c)) c];
  final schutz = [for (final c in rest) if (!bleibt.contains(c) && !c.sichtbar && k.lehrermaterial(c)) c];
  final unklar = [for (final c in rest) if (!bleibt.contains(c) && !schutz.contains(c)) c];
  final verdacht = [for (final c in [...erscheint, ...unklar]) if (k.lehrermaterial(c)) c];
  final aussen = k.abschnittKette(a.id).skip(1).where((x) => !x.sichtbar).firstOrNull;
  return [
    if (inhalt.isEmpty) 'Der Abschnitt ist leer.',
    if (aussen != null) 'Auf der Kursseite erscheint alles erst mit dem verborgenen ${kursAbschnittText(aussen)}.',
    if (erscheint.isNotEmpty) 'Lernende sehen ${aussen == null ? 'danach' : 'dann'} auf der Kursseite (${erscheint.length}): ${kursAlleNamen(erscheint)}',
    if (mit.isNotEmpty) 'Davon bisher einzeln verborgen und jetzt mitgeschaltet (${mit.length}): ${kursAlleNamen(mit)}',
    if (bleibt.isNotEmpty) 'Bleibt verborgen (${bleibt.length}): ${kursAlleNamen(bleibt)}',
    if (schutz.isNotEmpty)
      'Bleibt verborgen, klingt nach Lehrermaterial (${schutz.length}): ${kursAlleNamen(schutz)}. Zeigt Moodle etwas '
          'davon mit dem Abschnitt, verbirgt die App es sofort wieder.',
    if (unklar.isNotEmpty)
      'Jetzt verborgen (${unklar.length}): ${kursAlleNamen(unklar)}. Einzeln Verborgenes bleibt es; was nur zusammen '
          'mit dem Abschnitt verborgen wurde, macht Moodle wieder sichtbar.',
    if (verdacht.isNotEmpty)
      'ACHTUNG, klingt nach Lehrermaterial und wird oder kann dabei sichtbar werden: ${kursAlleNamen(verdacht)}',
  ];
}

/// Was in [a] einzeln verborgen ist, getrennt nach Lehrermaterial.
List<String> _verborgenes(KursStruktur k, KursAbschnitt a, {required bool auchVerborgene}) {
  final verborgen = [for (final c in k.inhalt(a)) if (!c.sichtbar) c];
  final lehrer = [for (final c in verborgen) if (k.lehrermaterial(c)) c];
  final andere = [for (final c in verborgen) if (!k.lehrermaterial(c)) c];
  return [
    if (lehrer.isNotEmpty) 'Darin verborgen, klingt nach Lehrermaterial: ${kursAlleNamen(lehrer)}.',
    if (andere.isNotEmpty)
      'Darin noch einzeln verborgen: ${kursAlleNamen(andere)}.'
          '${auchVerborgene ? '' : ' Sind sie für Lernende, schaltet auch_verborgene: true sie mit einer Freigabe mit.'}',
  ];
}

typedef _SichtbarkeitStand = ({
  KursStruktur k,
  KursAktivitaet? cm,
  KursAbschnitt? abschnitt,
  String was,
});

Future<String> sichtbarkeitSetzen(MoodleZugang moodle, Freigaben freigaben,
    {required int kurs,
    int? cmid,
    int? abschnittId,
    required String name,
    required bool sichtbar,
    bool? ohneLink,
    bool auchVerborgene = false}) async {
  if ((cmid == null) == (abschnittId == null)) {
    throw MoodleFehler('Genau eines angeben: cmid (Aktivität) oder abschnitt_id (Abschnitt).');
  }
  if (ohneLink != null && !sichtbar) {
    throw MoodleFehler('ohne_link gehört nur zu sichtbar: true (verborgen hebt „verfügbar ohne Link" auf).');
  }
  if (auchVerborgene && (!sichtbar || abschnittId == null)) {
    throw MoodleFehler('auch_verborgene gehört nur zu sichtbar: true und einem Abschnitt (abschnitt_id).');
  }

  // Vom Beginn: Die Rückleseprobe leert den Merker, bevor sie die Listen unten vergleicht.
  final ohneLinkZuvor = {...moodle.ohneLinkVorherVerborgen};

  // Was auch_verborgene mitschaltet: die verborgenen Aktivitäten des Abschnitts
  // außer Lehrermaterial und dem, was vorher „ohne Link" war.
  List<KursAktivitaet> mitzuschalten(_SichtbarkeitStand s) => !auchVerborgene || s.abschnitt == null
      ? const []
      : [
          for (final c in s.k.inhalt(s.abschnitt!))
            if (!c.sichtbar && !s.k.lehrermaterial(c) && !ohneLinkZuvor.contains(c.cmid)) c,
        ];

  // Lehrermaterial, das vor dem Zeigen verborgen war: Erscheint es mit dem Abschnitt
  // (visibleold), verbirgt die App es sofort wieder.
  List<KursAktivitaet> zuSchuetzen(_SichtbarkeitStand s) => !sichtbar || s.abschnitt == null
      ? const []
      : [
          for (final c in s.k.inhalt(s.abschnitt!))
            if (!c.sichtbar && s.k.lehrermaterial(c) && !ohneLinkZuvor.contains(c.cmid)) c,
        ];

  Object? ersterFehler;
  Object? stealthFehler;
  List<KursAktivitaet> fehlenFuerStealth = const [];
  Sichtbarkeit? nachherAktivitaet;
  bool? nachherAbschnitt;
  KursAbschnitt? folgtJetzt;
  List<String> hinweise = const [];

  try {
    final ergebnis = await schreibvorgang<_SichtbarkeitStand>(
      moodle,
      freigaben,
      Schreibauftrag(
        ziel: cmid != null ? Formularziel.aktivitaet(cmid) : Formularziel.abschnitt(abschnittId!),
        name: NameGeprueft(
          genannt: name,
          inMoodle: (s) => s.cm != null ? s.cm!.name : s.abschnitt!.titel,
          was: cmid != null ? 'cmid $cmid' : 'Abschnitt id $abschnittId',
        ),
        lesen: () async {
          final k = await kursLesen(moodle, kurs);
          if (cmid != null) {
            final c = k.nachCmid[cmid];
            if (c == null) throw MoodleFehler('cmid $cmid gibt es in Kurs $kurs nicht (kurs_uebersicht).');
            // Ein Unterabschnitt wird über seinen Abschnitt geschaltet.
            final abschnitt = c.unterabschnittId == null ? null : k.nachId[c.unterabschnittId];
            return (k: k, cm: c, abschnitt: abschnitt, was: '${typName(c.modul)} „${c.name}"');
          }
          final a = k.nachId[abschnittId];
          if (a == null) throw MoodleFehler('Abschnitt id $abschnittId gibt es in Kurs $kurs nicht (kurs_uebersicht).');
          return (k: k, cm: null, abschnitt: a, was: 'Abschnitt „${a.titel}"');
        },
        stand: (s) {
          if (s.abschnitt != null) {
            final a = s.abschnitt!;
            return {
              'titel': a.titel,
              'sichtbar': '${a.sichtbar}',
              'inhalt': [
                for (final c in s.k.inhalt(a))
                  '${c.cmid}|${c.name}|${c.sichtbarkeit.name}|${moodle.ohneLinkVorherVerborgen.contains(c.cmid)}',
              ].join('\n'),
            };
          }
          final c = s.cm!;
          return {
            'name': c.name,
            'sichtbarkeit': c.sichtbarkeit.name,
            'abschnitt': '${c.abschnittId}|${kursVerborgenerAbschnitt(s.k, c)?.id ?? ''}',
            'allowstealth': '${c.ohneLinkMoeglich ?? ''}',
            'gemerkt': '${moodle.ohneLinkVorherVerborgen.contains(c.cmid)}',
          };
        },
        zielstand: (s) {
          if (s.abschnitt != null) {
            final a = s.abschnitt!;
            return {
              'sichtbar': '$sichtbar',
              'mitgeschaltet': [for (final c in mitzuschalten(s)) '${c.cmid}'].join(','),
              'wiederherzustellen': [
                for (final c in s.k.inhalt(a))
                  if (sichtbar && moodle.ohneLinkVorherVerborgen.contains(c.cmid)) '${c.cmid}',
              ].join(','),
            };
          }
          final c = s.cm!;
          final ziel = kursZielSichtbarkeit(c, sichtbar, ohneLink, moodle.ohneLinkVorherVerborgen.contains(c.cmid));
          return {'sichtbarkeit': ziel.name};
        },
        anfrage: (s) async {
          if (ohneLink != null && s.abschnitt != null) {
            throw MoodleFehler(
              'ohne_link gilt nur für eine einzelne Aktivität, nicht für einen Abschnitt oder Unterabschnitt: '
              'Dort stellt die App den früheren Zustand der Aktivitäten selbst wieder her.',
            );
          }
          if (s.abschnitt != null) {
            final a = s.abschnitt!;
            if (a.nummer == 0 && !a.istUnterabschnitt && a.sichtbar != sichtbar) {
              throw MoodleFehler('Den allgemeinen Abschnitt (Nummer 0) verbirgt Moodle nicht.');
            }
            final mit = mitzuschalten(s);
            if (a.sichtbar == sichtbar && mit.isEmpty) {
              throw KursNichtsZuAendern([
                '${s.was} ist schon ${sichtbar ? "sichtbar" : "verborgen"} -- nichts geändert.',
                if (sichtbar) ..._verborgenes(s.k, a, auchVerborgene: auchVerborgene),
              ].join('\n'));
            }
            final inhalt = s.k.inhalt(a);
            final ohneLinkJetzt = _ohneLink(s.k, inhalt);
            final wiederherzustellen = sichtbar
                ? [for (final c in inhalt) if (moodle.ohneLinkVorherVerborgen.contains(c.cmid)) c]
                : const <KursAktivitaet>[];
            return FreigabeAnfrage(
              testziel: Testziel(kurse: [kurs]),
              titel: sichtbar ? 'Für Lernende sichtbar machen?' : 'Für Lernende verbergen?',
              punkte: [
                '${s.was} in ${await kursBezeichnung(moodle, kurs)}',
                if (sichtbar)
                  ..._wirkungDesZeigens(s.k, a, mit)
                else ...[
                  kursInhaltText(s.k, a),
                  'Lernende sehen es danach nicht mehr auf der Kursseite, samt allem, was darin liegt.',
                ],
                if (!sichtbar && ohneLinkJetzt.isNotEmpty)
                  '${ohneLinkJetzt.length} Aktivität(en) darin sind „verfügbar ohne Link auf der Kursseite" (${kursNamenListe(ohneLinkJetzt)}). '
                      'Verbergen hebt das auf; beim Sichtbarmachen stellt die App es wieder her, solange sie läuft.',
                if (sichtbar && wiederherzustellen.isNotEmpty)
                  '${wiederherzustellen.length} Aktivität(en) darin waren vor dem Verbergen „verfügbar ohne Link auf der Kursseite" '
                      '(${kursNamenListe(wiederherzustellen)}). Wo sie wieder erscheinen, stellt die App das wieder her; sie sind '
                      'dazwischen kurz auf der Kursseite zu sehen.',
              ],
              vergleich: const [],
              knopf: sichtbar ? 'Sichtbar machen' : 'Verbergen',
            );
          }

          final c = s.cm!;
          final jetzt = c.sichtbarkeit;
          final verborgenVorher = kursVerborgenerAbschnitt(s.k, c);
          final gemerkt = moodle.ohneLinkVorherVerborgen.contains(c.cmid);
          final ziel = kursZielSichtbarkeit(c, sichtbar, ohneLink, gemerkt);
          // Vor jeder Freigabe: Bietet die Instanz den Zustand nicht an, machte cm_stealth die
          // Aktivität ganz sichtbar -- für Lernende auf der Kursseite, ohne dass es gewollt war.
          if (ziel == Sichtbarkeit.ohneLink && c.ohneLinkMoeglich == false) {
            throw MoodleFehler('${s.was}: Diese Moodle-Instanz bietet „verfügbar, aber nicht auf der Kursseite angezeigt" '
                'nicht an (Einstellung der Website). Nichts geändert. Frag die Lehrkraft, ob die Aktivität verborgen '
                'bleiben oder ganz sichtbar werden soll.');
          }
          final erreicht = switch (ziel) {
            Sichtbarkeit.verborgen => jetzt == Sichtbarkeit.verborgen,
            // In einem verborgenen Abschnitt meldet Moodle „ohne Link" für alles, was ihm folgt.
            Sichtbarkeit.ohneLink => jetzt == Sichtbarkeit.ohneLink && verborgenVorher == null,
            _ => kursAufDerSeite(jetzt) || (jetzt == Sichtbarkeit.ohneLink && ohneLink != false),
          };
          if (erreicht) {
            if (ziel == Sichtbarkeit.verborgen && verborgenVorher != null) {
              // cm_hide does nothing to an activity that is already hidden (cmactions::set_visibility).
              throw KursNichtsZuAendern(
                '${s.was} ist schon verborgen -- nichts geändert. Ob einzeln oder nur mit dem verborgenen '
                '${kursAbschnittText(verborgenVorher)}, nennt Moodle nicht: Im zweiten Fall erscheint sie mit ihm. Was '
                'nach Lehrermaterial klingt, verbirgt sichtbarkeit_setzen beim Zeigen des Abschnitts wieder; anderes '
                'danach einzeln verbergen.',
              );
            }
            if (ziel == Sichtbarkeit.sichtbar && verborgenVorher != null) {
              throw KursNichtsZuAendern(
                '${s.was} ist nicht einzeln verborgen: Sie erscheint mit dem verborgenen '
                '${kursAbschnittText(verborgenVorher)} -- nichts geändert.',
              );
            }
            if (ziel == Sichtbarkeit.sichtbar && jetzt == Sichtbarkeit.ohneLink) {
              throw KursNichtsZuAendern(
                '${s.was} ist schon erreichbar, als „verfügbar ohne Link auf der Kursseite" -- nichts geändert. '
                'Auf der Kursseite zeigt es ohne_link: false.',
              );
            }
            final schon = switch (ziel) {
              Sichtbarkeit.verborgen => 'verborgen',
              Sichtbarkeit.ohneLink => 'verfügbar ohne Link auf der Kursseite',
              _ => 'sichtbar',
            };
            throw KursNichtsZuAendern('${s.was} ist schon $schon -- nichts geändert.');
          }
          return FreigabeAnfrage(
            testziel: Testziel(kurse: [kurs]),
            titel: switch (ziel) {
              Sichtbarkeit.verborgen => 'Für Lernende verbergen?',
              Sichtbarkeit.ohneLink => 'Verfügbar machen, ohne Link auf der Kursseite?',
              _ => 'Für Lernende sichtbar machen?',
            },
            punkte: [
              '${s.was} in ${await kursBezeichnung(moodle, kurs)}',
              switch (ziel) {
                Sichtbarkeit.verborgen => verborgenVorher == null
                    ? 'Lernende sehen es danach nicht mehr.'
                    : 'Es wird einzeln verborgen und bleibt es auch, wenn der verborgene '
                        '${kursAbschnittText(verborgenVorher)} sichtbar wird.',
                Sichtbarkeit.ohneLink =>
                  'Lernende sehen es danach nicht auf der Kursseite, aber jeder, der die Adresse kennt, kommt hin: '
                      'Das schützt nichts.${ohneLink == null ? ' So war es vor dem Verbergen.' : ''}',
                _ => verborgenVorher == null
                    ? 'Lernende sehen es danach auf der Kursseite.'
                    : 'Der ${kursAbschnittText(verborgenVorher)} ist verborgen: Auf der Kursseite erscheint die '
                        'Aktivität erst mit ihm. Über ihre Adresse ist sie ab sofort erreichbar.',
              },
              if (sichtbar && s.k.lehrermaterial(c)) 'ACHTUNG: Name oder Abschnitt klingt nach Lehrermaterial.',
              if (ziel == Sichtbarkeit.verborgen && jetzt == Sichtbarkeit.ohneLink && verborgenVorher == null)
                'Es ist jetzt „verfügbar ohne Link auf der Kursseite". Verbergen hebt das auf; beim nächsten Sichtbarmachen '
                    'stellt die App es wieder her, solange sie läuft.',
              if (ziel == Sichtbarkeit.sichtbar && ohneLink == null && jetzt == Sichtbarkeit.verborgen)
                'Ob es vorher „verfügbar ohne Link" war, weiß die App nicht (sie merkt es nur im Speicher; nach einem Neustart '
                    'oder von Hand verborgen fehlt es). Es wird ganz sichtbar; mit ohne_link: true lässt sich der Zustand setzen.',
            ],
            vergleich: const [],
            knopf: switch (ziel) {
              Sichtbarkeit.verborgen => 'Verbergen',
              Sichtbarkeit.ohneLink => 'Ohne Link verfügbar machen',
              _ => 'Sichtbar machen',
            },
          );
        },
        aktionen: (s) {
          if (s.abschnitt != null) {
            final a = s.abschnitt!;
            final inhalt = s.k.inhalt(a);
            final wiederherzustellen = sichtbar
                ? [for (final c in inhalt) if (moodle.ohneLinkVorherVerborgen.contains(c.cmid)) c]
                : const <KursAktivitaet>[];
            return [
              if (a.sichtbar != sichtbar) Schreibaktion(
                '${s.was} ${sichtbar ? 'sichtbar machen' : 'verbergen'}',
                () async => () async {
                  try {
                    await kursAktion(moodle, kurs, sichtbar ? 'section_show' : 'section_hide', [a.id]);
                  } catch (x) {
                    ersterFehler = x;
                    rethrow;
                  }
                },
              ),
              if (mitzuschalten(s) case final mit when mit.isNotEmpty)
                Schreibaktion(
                  'einzeln Verborgenes mitschalten (${kursAlleNamen(mit)})',
                  () async {
                    final k = await kursLesen(moodle, kurs);
                    if (k.nachId[a.id]?.sichtbar != true) return () async {};
                    final offen = [for (final c in mit) if (k.nachCmid[c.cmid]?.sichtbar == false) c.cmid];
                    if (offen.isEmpty) return () async {};
                    return () async {
                      try {
                        await kursAktion(moodle, kurs, 'cm_show', offen);
                      } catch (x) {
                        ersterFehler ??= a.sichtbar ? x : null;
                        rethrow;
                      }
                    };
                  },
                ),
              if (zuSchuetzen(s) case final schutz when schutz.isNotEmpty)
                Schreibaktion(
                  'Lehrermaterial verborgen halten (${kursAlleNamen(schutz)})',
                  () async {
                    final k = await kursLesen(moodle, kurs);
                    final offen = [for (final c in schutz) if (k.nachCmid[c.cmid]?.sichtbar == true) c.cmid];
                    if (offen.isEmpty) return () async {};
                    return () => kursAktion(moodle, kurs, 'cm_hide', offen);
                  },
                ),
              if (sichtbar && wiederherzustellen.isNotEmpty)
                Schreibaktion(
                  '„verfügbar ohne Link" wiederherstellen (${kursNamenListe(wiederherzustellen)})',
                  () async {
                    final k = await kursLesen(moodle, kurs);
                    if (k.nachId[a.id]?.sichtbar != true) return () async {};
                    final fehlen = [
                      for (final c in wiederherzustellen)
                        if (k.nachCmid[c.cmid] != null && kursAufDerSeite(k.nachCmid[c.cmid]!.sichtbarkeit)) c,
                    ];
                    fehlenFuerStealth = fehlen;
                    if (fehlen.isEmpty) return () async {};
                    return () async {
                      try {
                        await kursAktion(moodle, kurs, 'cm_stealth', [for (final c in fehlen) c.cmid]);
                      } catch (x) {
                        stealthFehler = x;
                        rethrow;
                      }
                    };
                  },
                ),
            ];
          }
          final c = s.cm!;
          final ziel = kursZielSichtbarkeit(c, sichtbar, ohneLink, moodle.ohneLinkVorherVerborgen.contains(c.cmid));
          final aktionName = switch (ziel) {
            Sichtbarkeit.verborgen => 'cm_hide',
            Sichtbarkeit.ohneLink => 'cm_stealth',
            _ => 'cm_show',
          };
          final beschreibung = switch (ziel) {
            Sichtbarkeit.verborgen => '${s.was} verbergen',
            Sichtbarkeit.ohneLink => '${s.was} ohne Link verfügbar machen',
            _ => '${s.was} sichtbar machen',
          };
          return [
            Schreibaktion(
              beschreibung,
              () async => () async {
                try {
                  await kursAktion(moodle, kurs, aktionName, [c.cmid]);
                } catch (x) {
                  ersterFehler = x;
                  rethrow;
                }
              },
            ),
          ];
        },
        pruefen: (s) async {
          final k = await kursLesen(moodle, kurs);
          final neueHinweise = <String>[];

          if (s.abschnitt != null) {
            final a = s.abschnitt!;
            final inhalt = s.k.inhalt(a);
            final ohneLinkJetzt = _ohneLink(s.k, inhalt);
            final wiederherzustellen = sichtbar
                ? [for (final c in inhalt) if (moodle.ohneLinkVorherVerborgen.contains(c.cmid)) c]
                : const <KursAktivitaet>[];
            nachherAbschnitt = k.nachId[a.id]?.sichtbar;
            if (ersterFehler != null && fehlerfolge(ersterFehler!) == Fehlerfolge.verwerfen) {
              hinweise = neueHinweise;
              return const Rueckprobe();
            }
            final abweichungen = <String>[];
            final okAbschnitt = nachherAbschnitt == sichtbar;
            if (!okAbschnitt && ersterFehler == null) {
              abweichungen.add(
                '${s.was} ist in Moodle jetzt ${nachherAbschnitt == null ? '?' : nachherAbschnitt! ? 'sichtbar' : 'verborgen'}',
              );
            }
            if (!sichtbar) {
              // Der Merker nach dem Lesen: Wer aus „ohne Link" verborgen wurde, wird beim Sichtbarmachen wiederhergestellt.
              final danach = k.nachCmid;
              for (final c in inhalt) {
                final n = danach[c.cmid]?.sichtbarkeit;
                if (n == Sichtbarkeit.verborgen && ohneLinkJetzt.contains(c)) {
                  moodle.ohneLinkVorherVerborgen.add(c.cmid);
                } else if (n != null && n != Sichtbarkeit.verborgen) {
                  moodle.ohneLinkVorherVerborgen.remove(c.cmid);
                }
              }
              if (okAbschnitt && ohneLinkJetzt.isNotEmpty) {
                neueHinweise.add(
                  '${ohneLinkJetzt.length} Aktivität(en) darin waren „verfügbar ohne Link auf der Kursseite" '
                  '(${kursNamenListe(ohneLinkJetzt)}). Dieser Zustand ist mit dem Verbergen aufgehoben; beim Sichtbarmachen stellt die App '
                  'ihn wieder her, solange sie läuft.',
                );
              }
            } else if (okAbschnitt && wiederherzustellen.isNotEmpty) {
              final danach = k.nachCmid;
              final bleibenSichtbar = [
                for (final c in fehlenFuerStealth)
                  if (danach[c.cmid]?.sichtbarkeit != Sichtbarkeit.ohneLink) c,
              ];
              final wieder = [
                for (final c in wiederherzustellen)
                  if (danach[c.cmid]?.sichtbarkeit == Sichtbarkeit.ohneLink) c,
              ];
              for (final c in wiederherzustellen) {
                final n = danach[c.cmid]?.sichtbarkeit;
                if (n != null && n != Sichtbarkeit.verborgen) moodle.ohneLinkVorherVerborgen.remove(c.cmid);
              }
              if (bleibenSichtbar.isNotEmpty) {
                abweichungen.add(
                  '${bleibenSichtbar.length} Aktivität(en) nicht wieder „verfügbar ohne Link" (${kursNamenListe(bleibenSichtbar)})',
                );
                neueHinweise.add(
                  'Abweichung: ${bleibenSichtbar.length} Aktivität(en) waren vor dem Verbergen „verfügbar ohne Link auf der '
                  'Kursseite" und stehen jetzt auf der Kursseite (${kursNamenListe(bleibenSichtbar)})'
                  '${stealthFehler is MoodleFehler ? '; Moodle meldet: ${(stealthFehler as MoodleFehler).meldung}' : ''}. '
                  'Die Lehrkraft stellt den Zustand in Moodle selbst wieder her.',
                );
              }
              if (wieder.isNotEmpty) {
                neueHinweise.add('Wieder „verfügbar ohne Link auf der Kursseite": ${kursNamenListe(wieder)}.');
              }
            }
            if (sichtbar && okAbschnitt) {
              final offen = [for (final c in mitzuschalten(s)) if (k.nachCmid[c.cmid]?.sichtbar != true) c];
              if (offen.isNotEmpty) abweichungen.add('nicht mitgeschaltet: ${kursAlleNamen(offen)}');
              final erschienen = [for (final c in zuSchuetzen(s)) if (k.nachCmid[c.cmid]?.sichtbar == true) c];
              if (erschienen.isNotEmpty) abweichungen.add('Lehrermaterial nicht verborgen: ${kursAlleNamen(erschienen)}');
              final aussen = a.elternId == null
                  ? null
                  : k.abschnittKette(a.elternId!).where((x) => !x.sichtbar).firstOrNull;
              if (aussen != null) {
                neueHinweise.add('Auf der Kursseite erscheint es erst mit dem verborgenen ${kursAbschnittText(aussen)}.');
              }
              neueHinweise.addAll(_verborgenes(k, a, auchVerborgene: auchVerborgene));
              final gezeigt = [
                for (final c in k.inhalt(a))
                  if (!k.verdeckt(c) && k.lehrermaterial(c)) c,
              ];
              if (gezeigt.isNotEmpty) {
                neueHinweise.add('ACHTUNG, klingt nach Lehrermaterial und ist jetzt für Lernende sichtbar: '
                    '${kursAlleNamen(gezeigt)}. Der Lehrkraft nennen; verbergen mit sichtbarkeit_setzen je Aktivität.');
              }
              for (final mapActivity in k.inhalt(a)) {
                if (mapActivity.modul == 'learningmap' && mapActivity.sichtbarkeit.erreichbar) {
                  final mapNote = await _learningMapVisibilityWarnings(moodle, mapActivity, k, includeName: true);
                  if (mapNote != null) neueHinweise.add(mapNote);
                }
              }
            }
            hinweise = neueHinweise;
            return Rueckprobe(abweichungen: abweichungen);
          }

          final c = s.cm!;
          final jetzt = c.sichtbarkeit;
          final ziel = kursZielSichtbarkeit(c, sichtbar, ohneLink, moodle.ohneLinkVorherVerborgen.contains(c.cmid));
          final nachher = k.nachCmid[c.cmid]?.sichtbarkeit;
          nachherAktivitaet = nachher;

          // Der Merker folgt dem, was Moodle jetzt zeigt: Wer aus „ohne Link" verborgen wurde, kommt hinein; wer
          // irgendwie sichtbar geworden ist (oder aus einem anderen Zustand verborgen wurde), geht heraus.
          // In einem verborgenen Abschnitt heißt „ohne Link" nur, dass sie ihm folgt.
          final warOhneLink = _ohneLink(s.k, [c]).isNotEmpty;
          if (nachher == Sichtbarkeit.verborgen && warOhneLink) {
            moodle.ohneLinkVorherVerborgen.add(c.cmid);
          } else if (nachher != Sichtbarkeit.verborgen || jetzt != Sichtbarkeit.verborgen) {
            moodle.ohneLinkVorherVerborgen.remove(c.cmid);
          }

          if (ersterFehler != null && fehlerfolge(ersterFehler!) == Fehlerfolge.verwerfen) {
            if (ziel == Sichtbarkeit.ohneLink && nachher != Sichtbarkeit.ohneLink) {
              final grund = ersterFehler is MoodleFehler ? (ersterFehler as MoodleFehler).meldung : '$ersterFehler';
              neueHinweise.add(
                'Abweichung: Moodle hat „verfügbar ohne Link" nicht gesetzt ($grund). Vielleicht schaltet die Verwaltung '
                'der Instanz diesen Zustand aus; die Lehrkraft stellt ihn dann in Moodle selbst ein oder lässt es.',
              );
            }
            hinweise = neueHinweise;
            return const Rueckprobe();
          }

          final verborgenIn = ziel == Sichtbarkeit.sichtbar
              ? kursVerborgenerAbschnitt(k, k.nachCmid[c.cmid] ?? c)
              : null;
          folgtJetzt = verborgenIn != null && nachher != null && nachher.erreichbar ? verborgenIn : null;
          final ok = ersterFehler == null &&
              nachher != null &&
              (ziel == Sichtbarkeit.sichtbar ? kursAufDerSeite(nachher) || folgtJetzt != null : nachher == ziel);
          if (ok && verborgenIn != null) {
            neueHinweise.add('Auf der Kursseite erscheint sie, sobald der ${kursAbschnittText(verborgenIn)} '
                '(id ${verborgenIn.id}) sichtbar wird; über ihre Adresse ist sie schon jetzt erreichbar.');
          } else if (verborgenIn != null && ersterFehler == null) {
            neueHinweise.add('Der ${kursAbschnittText(verborgenIn)} (id ${verborgenIn.id}) ist verborgen.');
          }
          if (ok && ziel == Sichtbarkeit.verborgen && warOhneLink) {
            neueHinweise.add(
              'Der Zustand „verfügbar ohne Link" ist damit aufgehoben; beim Sichtbarmachen stellt die App ihn wieder her, '
              'solange sie läuft.',
            );
          }
          if (ok && ziel == Sichtbarkeit.ohneLink && ohneLink == null) {
            neueHinweise.add('Der frühere Zustand „verfügbar ohne Link" ist wiederhergestellt.');
          }
          if (ersterFehler == null && c.modul == 'learningmap' && nachher != null && nachher.erreichbar) {
            final mapNote = await _learningMapVisibilityWarnings(moodle, c, k);
            if (mapNote != null) neueHinweise.add(mapNote);
          }
          hinweise = neueHinweise;
          return Rueckprobe(
            abweichungen: [
              if (!ok && ersterFehler == null)
                'erwartet ${kursSichtbarText(ziel)}, in Moodle jetzt ${kursSichtbarText(nachher)}',
            ],
          );
        },
        meldung: (s, _) => s.abschnitt != null
            ? '${s.was} ist jetzt ${nachherAbschnitt == null ? "?" : nachherAbschnitt! ? "SICHTBAR" : "verborgen"}.'
            : folgtJetzt != null
                ? '${s.was} folgt jetzt dem verborgenen ${kursAbschnittText(folgtJetzt!)}.'
                : '${s.was} ist jetzt ${kursSichtbarText(nachherAktivitaet)}.',
        nachsatz: (_) => hinweise.isEmpty ? null : hinweise.join('\n'),
      ),
    );
    return ergebnis.text;
  } on KursNichtsZuAendern catch (x) {
    return x.antwort;
  }
}
