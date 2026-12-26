import '../../freigabe.dart';
import '../elemente.dart';
import '../formular_lesen.dart';
import '../formular_transport.dart';
import '../kurs.dart';
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';
import '../schreiben.dart';
import 'gemeinsam.dart';

typedef _LoeschenStand = ({
  KursStruktur k,
  KursAktivitaet? cm,
  KursAbschnitt? abschnitt,
  KursAbschnitt? unter,
  Fragensammlung? sammlung,
});

Future<String> loeschen(MoodleZugang moodle, Freigaben freigaben,
    {required int kurs,
    int? cmid,
    int? abschnittId,
    required String name,
    required String sicherungsOrdner}) async {
  if ((cmid == null) == (abschnittId == null)) {
    throw MoodleFehler('Genau eines angeben: cmid (Aktivität) oder abschnitt_id (Abschnitt).');
  }

  KursSicherungen? sicherungen;
  var loeschungGesendet = false;
  var kursText = 'Kurs $kurs';
  Object? ersterFehler;
  var waiseNachgeloescht = false;
  var weg = false;
  var unterAnzahl = 0;

  try {
    final ergebnis = await schreibvorgang<_LoeschenStand>(
      moodle,
      freigaben,
      Schreibauftrag(
        ziel: cmid != null ? Formularziel.aktivitaet(cmid) : Formularziel.abschnitt(abschnittId!),
        name: NameGeprueft(
          genannt: name,
          inMoodle: (s) => s.sammlung?.name ?? s.cm?.name ?? s.abschnitt!.titel,
          was: cmid != null ? 'cmid $cmid' : 'Abschnitt id $abschnittId',
        ),
        lesen: () async {
          final k = await kursLesen(moodle, kurs);
          if (cmid != null) {
            final c = k.nachCmid[cmid];
            if (c != null) {
              if (sicherungen != null && !sicherungen!.leer) {
                await sicherungen!.nachpruefen(moodle);
              }
              return (
                k: k,
                cm: c,
                abschnitt: null,
                unter: c.unterabschnittId == null ? null : k.nachId[c.unterabschnittId],
                sammlung: null,
              );
            }
            // Eine geteilte Fragensammlung steht nicht in der Kursstruktur, sondern in der Sammlungsliste.
            final s = (await fragensammlungenLesen(moodle, kurs)).where((x) => x.cmid == cmid && x.geteilt).toList();
            if (s.length == 1) {
              if (sicherungen != null && !sicherungen!.leer) {
                await sicherungen!.nachpruefen(moodle);
              }
              return (k: k, cm: null, abschnitt: null, unter: null, sammlung: s.single);
            }
            throw MoodleFehler('cmid $cmid gibt es in Kurs $kurs nicht (kurs_uebersicht).');
          }
          final a = k.nachId[abschnittId];
          if (a == null) throw MoodleFehler('Abschnitt id $abschnittId gibt es in Kurs $kurs nicht (kurs_uebersicht).');
          if (sicherungen != null && !sicherungen!.leer) {
            await sicherungen!.nachpruefen(moodle);
          }
          return (k: k, cm: null, abschnitt: a, unter: null, sammlung: null);
        },
        stand: (s) {
          if (s.sammlung != null) {
            return {'sammlung': '${s.sammlung!.cmid}|${s.sammlung!.name}'};
          }
          if (s.cm != null) {
            final c = s.cm!;
            return {
              'name': c.name,
              'modul': c.modul,
              'abschnitt': '${c.abschnittId}',
              'unter': s.unter == null
                  ? ''
                  : '${s.unter!.id}|${s.unter!.titel}\n'
                      '${[for (final x in s.k.inhalt(s.unter!)) '${x.cmid}|${x.modul}|${x.name}'].join('\n')}',
            };
          }
          final a = s.abschnitt!;
          return {
            'titel': a.titel,
            'inhalt': [for (final c in s.k.inhalt(a)) '${c.cmid}|${c.modul}|${c.name}'].join('\n'),
          };
        },
        zielstand: (_) => {'geloescht': cmid != null ? 'cm:$cmid' : 'section:$abschnittId'},
        anfrage: (s) async {
          if (s.abschnitt != null && s.abschnitt!.nummer == 0 && !s.abschnitt!.istUnterabschnitt) {
            throw MoodleFehler('Den allgemeinen Abschnitt (Nummer 0) löscht Moodle nicht.');
          }
          kursText = await kursBezeichnung(moodle, kurs);
          final sammlungen = <(int, String)>[
            if (s.sammlung != null) (s.sammlung!.cmid, s.sammlung!.name),
            if (s.cm != null && s.cm!.modul == 'qbank') (s.cm!.cmid, s.cm!.name),
            if (s.unter != null) ...kursSammlungenIn(s.k, s.unter!),
            if (s.abschnitt != null) ...kursSammlungenIn(s.k, s.abschnitt!),
          ];
          sicherungen = await KursSicherungen.anlegen(moodle, sicherungsOrdner, s.k, sammlungen);

          if (s.sammlung != null) {
            return FreigabeAnfrage(
              testziel: Testziel(kurse: [kurs], loescht: [s.sammlung!.name, ...sicherungen!.fragenNamen]),
              titel: 'Fragensammlung endgültig löschen?',
              punkte: [
                'Fragensammlung „${s.sammlung!.name}" (cmid ${s.sammlung!.cmid}) in $kursText',
                'Mit allen Kategorien und Fragen darin, auch denen, die in Tests benutzt werden.',
                ...sicherungen!.punkte,
                'Zurückholen geht nur, wenn der Papierkorb des Kurses eingeschaltet ist.',
              ],
              vergleich: const [],
              knopf: 'Löschen',
              // Wer die Sammlung löscht, löscht ihre Fragen: wie fragen_loeschen auf jeder Stufe, je Kategorie (E20).
              ab: Bestaetigungen.keine,
              abhaken: sicherungen!.abhaken,
            );
          }
          if (s.cm != null) {
            final c = s.cm!;
            return FreigabeAnfrage(
              testziel: Testziel(kurse: [kurs], loescht: [c.name, if (s.unter != null) for (final x in s.k.inhalt(s.unter!)) x.name, ...sicherungen!.fragenNamen]),
              titel: 'Endgültig löschen?',
              punkte: [
                '${typName(c.modul)} „${c.name}" (cmid ${c.cmid}) in $kursText, Abschnitt „${s.k.nachId[c.abschnittId]?.titel ?? '?'}"',
                if (s.unter != null) kursInhaltText(s.k, s.unter!),
                'Mit allen Inhalten und Dateien. Zurückholen geht nur, wenn der Papierkorb des Kurses '
                    'eingeschaltet ist.',
                if (!sicherungen!.leer) ...sicherungen!.punkte,
              ],
              vergleich: const [],
              knopf: 'Löschen',
              ab: sicherungen!.leer ? Bestaetigungen.mittel : Bestaetigungen.keine,
              abhaken: sicherungen!.abhaken,
            );
          }
          final a = s.abschnitt!;
          return FreigabeAnfrage(
            testziel: Testziel(kurse: [kurs], loescht: [a.titel, for (final x in s.k.inhalt(a)) x.name, ...sicherungen!.fragenNamen]),
            titel: 'Abschnitt endgültig löschen?',
            punkte: [
              'Abschnitt „${a.titel}" (id ${a.id}) in $kursText',
              kursInhaltText(s.k, a),
              'Alles darin wird mitgelöscht, mit allen Inhalten und Dateien.',
              if (!sicherungen!.leer) ...sicherungen!.punkte,
            ],
            vergleich: const [],
            knopf: 'Löschen',
            ab: sicherungen!.leer ? Bestaetigungen.mittel : Bestaetigungen.keine,
            abhaken: sicherungen!.abhaken,
          );
        },
        aktionen: (s) {
          if (s.sammlung != null) {
            return [
              Schreibaktion(
                'Fragensammlung „${s.sammlung!.name}" löschen',
                () async => () async {
                  loeschungGesendet = true;
                  try {
                    await kursAktion(moodle, kurs, 'cm_delete', [s.sammlung!.cmid]);
                  } catch (x) {
                    ersterFehler = x;
                    rethrow;
                  }
                },
              ),
            ];
          }
          if (s.cm != null) {
            final c = s.cm!;
            return [
              Schreibaktion(
                '${typName(c.modul)} „${c.name}" löschen',
                () async => () async {
                  loeschungGesendet = true;
                  try {
                    await kursAktion(moodle, kurs, 'cm_delete', [c.cmid]);
                  } catch (x) {
                    ersterFehler = x;
                    rethrow;
                  }
                },
              ),
              if (s.unter != null)
                Schreibaktion(
                  'Verwaisten Abschnitt „${s.unter!.titel}" nachlöschen',
                  () async {
                    final k = await kursLesen(moodle, kurs);
                    if (!k.nachId.containsKey(s.unter!.id)) return () async {};
                    // Der Abschnitt des Unterabschnitts blieb stehen: gehört zum freigegebenen Löschen.
                    return () async {
                      await kursAktion(moodle, kurs, 'section_delete', [s.unter!.id]);
                      waiseNachgeloescht = true;
                    };
                  },
                ),
            ];
          }
          final a = s.abschnitt!;
          unterAnzahl = s.k.inhalt(a).where((c) => c.unterabschnittId != null).length;
          return [
            Schreibaktion(
              'Abschnitt „${a.titel}" löschen',
              () async => () async {
                loeschungGesendet = true;
                try {
                  await kursAktion(moodle, kurs, 'section_delete', [a.id]);
                } catch (x) {
                  ersterFehler = x;
                  rethrow;
                }
              },
            ),
          ];
        },
        pruefen: (s) async {
          if (ersterFehler != null && fehlerfolge(ersterFehler!) == Fehlerfolge.verwerfen) {
            return const Rueckprobe();
          }
          if (s.sammlung != null) {
            weg = !(await fragensammlungenLesen(moodle, kurs)).any((x) => x.cmid == s.sammlung!.cmid);
            if (ersterFehler != null) return const Rueckprobe();
            return Rueckprobe(
              abweichungen: [if (!weg) 'Fragensammlung „${s.sammlung!.name}" steht noch in der Liste'],
            );
          }
          final k = await kursLesen(moodle, kurs);
          if (s.cm != null) {
            weg = !k.nachCmid.containsKey(s.cm!.cmid) && (s.unter == null || !k.nachId.containsKey(s.unter!.id));
            if (ersterFehler != null) return const Rueckprobe();
            return Rueckprobe(
              abweichungen: [if (!weg) '„${s.cm!.name}" steht noch in der Kursstruktur'],
            );
          }
          weg = !k.nachId.containsKey(s.abschnitt!.id);
          if (ersterFehler != null) return const Rueckprobe();
          return Rueckprobe(
            abweichungen: [if (!weg) 'Abschnitt „${s.abschnitt!.titel}" steht noch in der Kursstruktur'],
          );
        },
        meldung: (s, _) {
          final was = s.sammlung != null
              ? 'Fragensammlung „${s.sammlung!.name}" (cmid ${s.sammlung!.cmid})'
              : s.cm != null
                  ? '${typName(s.cm!.modul)} „${s.cm!.name}" (cmid ${s.cm!.cmid})'
                  : 'Abschnitt „${s.abschnitt!.titel}"';
          if (ersterFehler != null && fehlerfolge(ersterFehler!) == Fehlerfolge.offenHalten) {
            return 'Ausgang unklar: $was in $kursText.';
          }
          if (ersterFehler != null) {
            return 'Nicht gelöscht: $was in $kursText.';
          }
          if (weg) {
            if (s.sammlung != null) return 'Gelöscht: $was in $kursText.';
            if (s.cm != null) {
              return 'Gelöscht: $was in $kursText.'
                  '${waiseNachgeloescht ? ' Sein Abschnitt blieb zunächst stehen und wurde nachgelöscht.' : ''}';
            }
            return 'Gelöscht: $was in $kursText, samt Inhalt.';
          }
          if (s.sammlung != null) {
            return 'Löschauftrag für „${s.sammlung!.name}" angenommen, aber die Sammlung steht noch in der Liste.';
          }
          if (s.cm != null) {
            return 'Löschauftrag für „${s.cm!.name}" angenommen, aber es steht noch in der Kursstruktur -- '
                'vermutlich löscht Moodle im Hintergrund.';
          }
          return 'Abschnitt „${s.abschnitt!.titel}" steht noch in der Kursstruktur.';
        },
        nachsatz: (s) {
          final teile = [
            if (s.abschnitt != null && weg && unterAnzahl > 0)
              'Die $unterAnzahl Unterabschnitt(e) darin löscht Moodle im Hintergrund; etwa eine '
                  'Minute lang stehen sie in kurs_uebersicht noch als leere Abschnitte. Nicht nachlöschen.',
            if (sicherungen != null && !sicherungen!.leer && loeschungGesendet) sicherungen!.antwort,
          ];
          return teile.isEmpty ? null : teile.join('\n');
        },
      ),
    );
    return ergebnis.text;
  } finally {
    if (!loeschungGesendet) sicherungen?.verwerfen();
  }
}

// ---------------------------------------------------------------------------
// abschnitt_anlegen
// ---------------------------------------------------------------------------

/// Die Meldung, wenn der Abschnitt [id] angelegt ist, Name und Beschreibung
/// aber nicht gespeichert sind ([grund]: die Meldung des Formulars).
String halbAngelegt(int id, int kurs, String grund, {required bool verborgen}) =>
    'Abschnitt angelegt (id $id, ${verborgen ? 'verborgen' : 'SICHTBAR'}), aber Name und Beschreibung sind nicht '
    'gespeichert: $grund\n'
    'Er steht jetzt ohne Namen in Kurs $kurs. Nicht noch einmal anlegen: entweder mit abschnitt_lesen($id) lesen '
    'und mit aendern füllen, oder mit loeschen(kurs: $kurs, abschnitt_id: $id) entfernen -- beides gehört in den '
    'Plan.';

typedef _AbschnittAnlegenStand = ({
  KursStruktur k,
  KursAbschnitt? hinter,
});

Future<String> abschnittAnlegen(MoodleZugang moodle, Freigaben freigaben,
    {required int kurs,
    required String name,
    required String arbeitsordner,
    int? nachAbschnittId,
    String? ordner,
    bool sichtbar = false,
    Map<String, Object?> einstellungen = const {}}) async {
  final quelle = ordner == null ? null : imArbeitsordner(ordner, arbeitsordner);
  final inhalt = await quelleLesen(quelle, kopf: elementKopfFuer(moodle));

  var kursText = 'Kurs $kurs';
  Object? ersterFehler;
  Object? folgeFehler;
  int? neueId;
  var verborgen = false;
  (Map<String, String>, List<dynamic>)? gefuellt;
  FormularGelesen? gelesen;
  KursAbschnitt? abschnittNachher;

  Future<int> neuenAbschnittFinden(Set<int> vorher) async {
    final k = await kursLesen(moodle, kurs);
    final neu = k.abschnitte.where((a) => !vorher.contains(a.id)).toList();
    if (neu.length != 1) {
      throw MoodleFehler('Abschnitt angelegt, aber nicht eindeutig zu finden (${neu.length} neue). '
          'Bitte mit kurs_uebersicht prüfen.');
    }
    return neu.single.id;
  }

  final ergebnis = await schreibvorgang<_AbschnittAnlegenStand>(
    moodle,
    freigaben,
    Schreibauftrag(
      ziel: Formularziel.kurs(kurs),
      name: const OhneNamenspruefung('Der Abschnitt entsteht erst neu.'),
      lesen: () async {
        final k = await kursLesen(moodle, kurs);
        final hinter = nachAbschnittId == null ? null : k.nachId[nachAbschnittId];
        return (k: k, hinter: hinter);
      },
      stand: (s) => {
        'hinter': s.hinter == null ? 'fehlt' : '${s.hinter!.id}|${s.hinter!.titel}',
        'haupt': [for (final a in s.k.abschnitte) if (!a.istUnterabschnitt) '${a.id}|${a.titel}'].join('\n'),
      },
      zielstand: (_) => {
        'name': name,
        'nach': '${nachAbschnittId ?? ''}',
        'sichtbar': '$sichtbar',
      },
      anfrage: (s) async {
        if (nachAbschnittId != null && s.hinter == null) {
          throw MoodleFehler('Abschnitt id $nachAbschnittId gibt es in Kurs $kurs nicht.');
        }
        kursText = await kursBezeichnung(moodle, kurs);
        // Wie bei aktivitaet_anlegen: sichtbar ab „mittel", verborgen bei „alle".
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [kurs]),
          titel: sichtbar ? 'Abschnitt sichtbar anlegen?' : 'Abschnitt verborgen anlegen?',
          punkte: [
            'Abschnitt „$name" in $kursText${nachAbschnittId == null ? ', am Ende' : ', hinter „${s.hinter!.titel}"'}',
            sichtbar
                ? 'Für Lernende SOFORT SICHTBAR (sonst legt die App verborgen an).'
                : 'Für Lernende verborgen; sichtbar wird er erst mit sichtbarkeit_setzen.',
          ],
          vergleich: const [],
          knopf: sichtbar ? 'Sichtbar anlegen' : 'Anlegen',
          ohneEntscheidung: 'wird nichts angelegt',
          ab: sichtbar ? Bestaetigungen.mittel : Bestaetigungen.alle,
        );
      },
      aktionen: (s) {
        final vorher = s.k.nachId.keys.toSet();
        return [
          Schreibaktion(
            'Abschnitt anlegen',
            () async => () async {
              try {
                await kursAktion(moodle, kurs, 'section_add', const [], zielAbschnitt: nachAbschnittId);
              } catch (x) {
                ersterFehler = x;
                rethrow;
              }
            },
          ),
          // Sofort verbergen, noch bevor er einen Namen hat: Lernende sollen keinen
          // leeren „Thema 7" sehen.
          if (!sichtbar)
            Schreibaktion(
              'Abschnitt verbergen',
              () async {
                try {
                  neueId = await neuenAbschnittFinden(vorher);
                } catch (x) {
                  folgeFehler = x;
                  rethrow;
                }
                return () async {
                  try {
                    await kursAktion(moodle, kurs, 'section_hide', [neueId!]);
                    verborgen = true;
                  } catch (x) {
                    folgeFehler = x;
                    rethrow;
                  }
                };
              },
            ),
          Schreibaktion(
            'Name und Beschreibung von „$name" speichern',
            () async {
              Future<Formular> fuellen() async {
                final ziel = Formularziel.abschnitt(neueId!);
                final form = await formularHolen(moodle, ziel.adresse);
                gefuellt = await formularFuellen(
                  moodle,
                  form,
                  felder: inhalt.felder,
                  dateien: inhalt.dateien,
                  bereiche: inhalt.bereiche,
                  einstellungen: einstellungen,
                  name: name,
                  was: 'einem Abschnitt',
                );
                return form;
              }

              late Formular f;
              try {
                neueId ??= await neuenAbschnittFinden(vorher);
                try {
                  f = await fuellen();
                } on SitzungAbgelaufen {
                  // Einmal von vorn: frisches Formular, neuer sesskey (E7).
                  f = await fuellen();
                }
              } catch (x) {
                folgeFehler = x;
                rethrow;
              }
              return () async {
                try {
                  try {
                    await absenden(moodle, f);
                  } on SitzungAbgelaufen {
                    f = await fuellen();
                    await absenden(moodle, f);
                  }
                } catch (x) {
                  folgeFehler = x;
                  rethrow;
                }
              };
            },
          ),
        ];
      },
      pruefen: (s) async {
        final vorher = s.k.nachId.keys.toSet();
        final k = await kursLesen(moodle, kurs);
        if (ersterFehler != null) {
          if (fehlerfolge(ersterFehler!) != Fehlerfolge.offenHalten) return const Rueckprobe();
          final neu = k.abschnitte.where((a) => !vorher.contains(a.id)).toList();
          if (neu.length == 1) {
            neueId = neu.single.id;
            abschnittNachher = neu.single;
          }
          return const Rueckprobe();
        }
        if (neueId == null) {
          final neu = k.abschnitte.where((a) => !vorher.contains(a.id)).toList();
          if (neu.length == 1) neueId = neu.single.id;
        }
        if (neueId == null) {
          return const Rueckprobe(abweichungen: ['Abschnitt nach dem Anlegen nicht eindeutig zu finden']);
        }
        abschnittNachher = k.nachId[neueId!];
        if (folgeFehler != null) {
          return const Rueckprobe();
        }
        final ziel = Formularziel.abschnitt(neueId!);
        final g = await formularLesen(moodle, ziel, arbeitsordner);
        gelesen = g;
        final probe = await zuruecklesen(
          g,
          felder: gefuellt!.$1,
          dateien: inhalt.dateien,
          bereiche: inhalt.bereiche,
          einstellungen: gefuellt!.$2.cast(),
          name: name,
        );
        probe.pruefe(abschnittNachher?.sichtbar == sichtbar, 'Sichtbarkeit');
        return Rueckprobe(abweichungen: probe.abweichend);
      },
      meldung: (_, _) {
        if (ersterFehler != null && fehlerfolge(ersterFehler!) == Fehlerfolge.offenHalten) {
          return 'Ausgang unklar: Abschnitt „$name" in $kursText.';
        }
        if (ersterFehler != null) {
          return 'Nicht angelegt: Abschnitt „$name" in $kursText.';
        }
        if (folgeFehler != null && neueId != null) {
          final istVerborgen = abschnittNachher != null ? !abschnittNachher!.sichtbar : verborgen;
          if (fehlerfolge(folgeFehler!) == Fehlerfolge.offenHalten) {
            return 'Abschnitt angelegt (id $neueId, ${istVerborgen ? 'verborgen' : 'SICHTBAR'}) in $kursText, '
                'Ausgang des Folgeschritts unklar.';
          }
          return 'Abschnitt angelegt (id $neueId, ${istVerborgen ? 'verborgen' : 'SICHTBAR'}) in $kursText, '
              'aber Name und Beschreibung sind nicht gespeichert.';
        }
        return 'Angelegt: Abschnitt „${abschnittNachher?.titel ?? name}" (Nummer ${abschnittNachher?.nummer}, id $neueId) '
            'in $kursText, ${abschnittNachher?.sichtbar == true ? "SICHTBAR" : "verborgen"}.';
      },
      nachsatz: (_) {
        if (ersterFehler != null) {
          if (neueId != null) {
            return 'Hinweis: In Moodle steht bereits ein neuer Abschnitt (id $neueId).';
          }
          return null;
        }
        if (folgeFehler != null && neueId != null) {
          final istVerborgen = abschnittNachher != null ? !abschnittNachher!.sichtbar : verborgen;
          final grund = folgeFehler is MoodleFehler ? (folgeFehler as MoodleFehler).meldung : '${folgeFehler.runtimeType}';
          return halbAngelegt(neueId!, kurs, grund, verborgen: istVerborgen);
        }
        if (gelesen == null || neueId == null) return null;
        return [
          'Aktivitäten hinein mit aktivitaet_anlegen(kurs: $kurs, abschnitt_id: $neueId, …).',
          'Zurückgelesen nach: ${gelesen!.ordner}',
        ].join('\n');
      },
    ),
  );
  return ergebnis.text;
}
