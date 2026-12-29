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
    bool? ohneLink}) async {
  if ((cmid == null) == (abschnittId == null)) {
    throw MoodleFehler('Genau eines angeben: cmid (Aktivität) oder abschnitt_id (Abschnitt).');
  }
  if (ohneLink != null && !sichtbar) {
    throw MoodleFehler('ohne_link gehört nur zu sichtbar: true (verborgen hebt „verfügbar ohne Link" auf).');
  }

  Object? ersterFehler;
  Object? stealthFehler;
  List<KursAktivitaet> fehlenFuerStealth = const [];
  Sichtbarkeit? nachherAktivitaet;
  bool? nachherAbschnitt;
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
            if (a.sichtbar == sichtbar) {
              throw KursNichtsZuAendern('${s.was} ist schon ${sichtbar ? "sichtbar" : "verborgen"} -- nichts geändert.');
            }
            final inhalt = s.k.inhalt(a);
            final ohneLinkJetzt = [for (final c in inhalt) if (c.sichtbarkeit == Sichtbarkeit.ohneLink) c];
            final wiederherzustellen = sichtbar
                ? [for (final c in inhalt) if (moodle.ohneLinkVorherVerborgen.contains(c.cmid)) c]
                : const <KursAktivitaet>[];
            return FreigabeAnfrage(
              testziel: Testziel(kurse: [kurs]),
              titel: sichtbar ? 'Für Lernende sichtbar machen?' : 'Für Lernende verbergen?',
              punkte: [
                '${s.was} in ${await kursBezeichnung(moodle, kurs)}',
                kursInhaltText(s.k, a),
                sichtbar
                    ? 'Lernende sehen es danach auf der Kursseite (was darin verborgen angelegt wurde, bleibt verborgen).'
                    : 'Lernende sehen es danach nicht mehr, samt allem, was darin liegt.',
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
            Sichtbarkeit.ohneLink => jetzt == Sichtbarkeit.ohneLink,
            _ => kursAufDerSeite(jetzt) || (jetzt == Sichtbarkeit.ohneLink && ohneLink != false),
          };
          if (erreicht) {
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
          final verborgenVorher = ziel == Sichtbarkeit.sichtbar ? kursVerborgenerAbschnitt(s.k, c) : null;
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
                Sichtbarkeit.verborgen => 'Lernende sehen es danach nicht mehr.',
                Sichtbarkeit.ohneLink =>
                  'Lernende sehen es danach nicht auf der Kursseite, aber jeder, der die Adresse kennt, kommt hin: '
                      'Das schützt nichts.${ohneLink == null ? ' So war es vor dem Verbergen.' : ''}',
                _ => 'Lernende sehen es danach auf der Kursseite.',
              },
              if (ziel == Sichtbarkeit.verborgen && jetzt == Sichtbarkeit.ohneLink)
                'Es ist jetzt „verfügbar ohne Link auf der Kursseite". Verbergen hebt das auf; beim nächsten Sichtbarmachen '
                    'stellt die App es wieder her, solange sie läuft.',
              if (ziel == Sichtbarkeit.sichtbar && ohneLink == null && jetzt == Sichtbarkeit.verborgen)
                'Ob es vorher „verfügbar ohne Link" war, weiß die App nicht (sie merkt es nur im Speicher; nach einem Neustart '
                    'oder von Hand verborgen fehlt es). Es wird ganz sichtbar; mit ohne_link: true lässt sich der Zustand setzen.',
              if (verborgenVorher != null)
                'Hinweis: Der ${verborgenVorher.istUnterabschnitt ? 'Unterabschnitt' : 'Abschnitt'} „${verborgenVorher.titel}" '
                    'ist verborgen – Moodle zeigt die Aktivität deshalb nicht auf der Kursseite '
                    '(höchstens ohne Link verfügbar, oder sie bleibt verborgen).',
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
              Schreibaktion(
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
            final ohneLinkJetzt = [for (final c in inhalt) if (c.sichtbarkeit == Sichtbarkeit.ohneLink) c];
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
                if (n == Sichtbarkeit.verborgen && c.sichtbarkeit == Sichtbarkeit.ohneLink) {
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
          if (nachher == Sichtbarkeit.verborgen && jetzt == Sichtbarkeit.ohneLink) {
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

          final ok = ersterFehler == null &&
              nachher != null &&
              (ziel == Sichtbarkeit.sichtbar ? kursAufDerSeite(nachher) : nachher == ziel);
          final verborgenIn = !ok && ersterFehler == null && ziel == Sichtbarkeit.sichtbar
              ? kursVerborgenerAbschnitt(k, k.nachCmid[c.cmid] ?? c)
              : null;
          if (verborgenIn != null) {
            neueHinweise.add(switch (nachher) {
              Sichtbarkeit.ohneLink =>
                'Grund: Der ${verborgenIn.istUnterabschnitt ? 'Unterabschnitt' : 'Abschnitt'} „${verborgenIn.titel}" '
                    '(id ${verborgenIn.id}) ist verborgen. In einem verborgenen Abschnitt zeigt Moodle Aktivitäten nicht '
                    'auf der Kursseite, sondern macht sie höchstens ohne Link verfügbar. Erst wenn der Abschnitt sichtbar '
                    'gemacht wird, erscheint die Aktivität auf der Kursseite.',
              Sichtbarkeit.verborgen =>
                'Grund: Der ${verborgenIn.istUnterabschnitt ? 'Unterabschnitt' : 'Abschnitt'} „${verborgenIn.titel}" '
                    '(id ${verborgenIn.id}) ist verborgen. In einem verborgenen Abschnitt bleibt die Aktivität für '
                    'Lernende verborgen, bis der Abschnitt sichtbar gemacht wird.',
              _ =>
                'Grund: Der ${verborgenIn.istUnterabschnitt ? 'Unterabschnitt' : 'Abschnitt'} „${verborgenIn.titel}" '
                    '(id ${verborgenIn.id}) ist verborgen; in einem verborgenen Abschnitt zeigt Moodle Aktivitäten nicht '
                    'auf der Kursseite.',
            });
          }
          if (ok && ziel == Sichtbarkeit.verborgen && jetzt == Sichtbarkeit.ohneLink) {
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
            : '${s.was} ist jetzt ${kursSichtbarText(nachherAktivitaet)}.',
        nachsatz: (_) => hinweise.isEmpty ? null : hinweise.join('\n'),
      ),
    );
    return ergebnis.text;
  } on KursNichtsZuAendern catch (x) {
    return x.antwort;
  }
}
