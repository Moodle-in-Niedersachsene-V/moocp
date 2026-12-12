// Die Kursstruktur ändern: Werkzeuge abschnitt_anlegen, sichtbarkeit_setzen,
// verschieben, duplizieren und loeschen -- für Aktivitäten, Abschnitte und
// Unterabschnitte.
//
// Alles läuft über dieselbe Schnittstelle, mit der Moodle die Kursseite im
// Bearbeitungsmodus ändert (core_courseformat_update_course), mit den
// Aktionen aus MoodleZugang.kursAktionen. Eigenheiten, gemessen in den
// Browser-Skills an der Zielinstanz:
//   - Verschieben heißt „cm_move", nicht „cm_moveafter" -- letzteres fehlt in
//     manchen Kursformaten (im Kachelformat). cm_move kann beides: anderer
//     Abschnitt (targetsectionid) und Position (targetcmid = das Element,
//     VOR das eingefügt wird; ohne Angabe ans Ende).
//   - Bei einem Unterabschnitt nie cm_hide auf die Kopf-Aktivität: Moodle
//     führt es aus, meldet aber „Dieser Abschnitt existiert nicht"; ein
//     zweiter Versuch schaltet zurück. section_hide auf seinen Abschnitt
//     schaltet Abschnitt und Kopf gemeinsam.
//   - cm_delete auf einen Unterabschnitts-Kopf kann den Abschnitt als Waise
//     samt Inhalt stehen lassen; dann braucht es section_delete dazu.
//   - section_delete löscht den Abschnitt sofort, die Aktivitäten darin erst
//     im Hintergrund (course_delete_section mit async). Die Abschnitte von
//     Unterabschnitten darin stehen deshalb noch etwa eine Minute als leere
//     Abschnitte in der Kursstruktur, dann sind sie weg (gemessen im
//     Testkurs). Nachlöschen wäre überflüssig und kostete eine Freigabe.
//   - Kursformate sind Plugins; fehlt eine Aktion, antwortet Moodle mit
//     „Invalid course state action".
//
// Vorsicht, weil die App in jedem Kurs arbeiten darf, den die Lehrkraft
// bearbeiten darf: Jede Änderung nennt ihr Ziel mit Nummer UND Namen (passt
// der Name nicht, bricht sie ab, bevor gefragt wird), zeigt in der Freigabe
// Kursname und Inhalt, und prüft danach die Kursstruktur.

import 'dart:io';

import 'package:path/path.dart' as p;

import '../freigabe.dart';
import 'board.dart' show dienstSchreiben;
import 'elemente.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'fragen.dart';
import 'fragen_sicherung.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'test.dart';

Future<Object?> kursAktion(MoodleZugang moodle, int kurs, String aktion, List<int> ids,
    {int? zielAbschnitt, int? zielCmid}) async {
  try {
    return await dienstSchreiben(moodle, 'core_courseformat_update_course', {
      'action': aktion,
      'courseid': kurs,
      'ids': ids,
      'targetsectionid': ?zielAbschnitt,
      'targetcmid': ?zielCmid,
    });
  } on MoodleFehler catch (x) {
    if (x.meldung.contains('Invalid course state action')) {
      throw FormularAbgelehnt('Das Kursformat dieses Kurses kennt die Aktion $aktion nicht. Kursformate '
          'sind Plugins und können unterschiedlich viel. Der Weg bleibt die Moodle-Oberfläche.');
    }
    rethrow;
  }
}

String _nichtGefragt(Freigaben f) =>
    'in der App abgelehnt oder nicht innerhalb von ${f.frist.inMinutes} Minuten freigegeben. Nichts geändert.';

/// Ziel einer Strukturänderung: genau eines von beiden.
({KursAktivitaet? cm, KursAbschnitt? abschnitt}) _ziel(KursStruktur k, int? cmid, int? abschnittId, String name) {
  if ((cmid == null) == (abschnittId == null)) {
    throw MoodleFehler('Genau eines angeben: cmid (Aktivität) oder abschnitt_id (Abschnitt).');
  }
  if (cmid != null) {
    final c = k.nachCmid[cmid];
    if (c == null) throw MoodleFehler('cmid $cmid gibt es in Kurs ${k.kurs} nicht (kurs_uebersicht).');
    nameBestaetigen(name, c.name, 'cmid $cmid');
    return (cm: c, abschnitt: null);
  }
  final a = k.nachId[abschnittId];
  if (a == null) throw MoodleFehler('Abschnitt id $abschnittId gibt es in Kurs ${k.kurs} nicht (kurs_uebersicht).');
  nameBestaetigen(name, a.titel, 'Abschnitt id $abschnittId');
  return (cm: null, abschnitt: a);
}

/// Nach der Freigabe noch einmal gegen Moodle. Zwischen Dialog und Handlung
/// liegt die Frist -- bis zu 30 Minuten, in denen eine zweite Sitzung oder
/// die Lehrkraft selbst umbenennen, verschieben oder löschen kann. Gehandelt
/// wird nur, wenn das Ziel noch dasteht wie in der Freigabe; sonst ist der
/// Name, den der Dialog zeigte, nicht mehr der Name in Moodle (A3). `aendern`
/// prüft an derselben Stelle seinen Stand erneut.
Future<KursStruktur> _nachFreigabe(MoodleZugang moodle, int kurs, int? cmid, int? abschnittId, String name) async {
  final k = await kursLesen(moodle, kurs);
  try {
    _ziel(k, cmid, abschnittId, name);
  } on MoodleFehler catch (x) {
    throw MoodleFehler('Seit der Freigabe hat sich in Moodle etwas geändert: ${x.meldung} '
        'Nichts geändert -- bitte neu lesen und die Freigabe auf dem neuen Stand einholen.');
  }
  return k;
}

String _inhaltText(KursStruktur k, KursAbschnitt a) {
  final inhalt = k.inhalt(a);
  if (inhalt.isEmpty) return 'Der Abschnitt ist leer.';
  final zeilen = inhalt.take(12).map((c) => '${typName(c.modul)} „${c.name}"').join(', ');
  return 'Darin ${inhalt.length} Aktivität(en): $zeilen${inhalt.length > 12 ? ' …' : ''}';
}

// ---------------------------------------------------------------------------
// sichtbarkeit_setzen
// ---------------------------------------------------------------------------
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

String _sichtbarText(Sichtbarkeit? s) => switch (s) {
      null => '?',
      Sichtbarkeit.verborgen => 'verborgen',
      Sichtbarkeit.ohneLink => 'VERFÜGBAR OHNE LINK (nicht auf der Kursseite, aber über die Adresse erreichbar)',
      Sichtbarkeit.sichtbar || Sichtbarkeit.eingeschraenkt => 'SICHTBAR',
    };

bool _aufDerSeite(Sichtbarkeit s) => s == Sichtbarkeit.sichtbar || s == Sichtbarkeit.eingeschraenkt;

/// Der nächste verborgene Abschnitt, in dem [c] liegt (direkt oder über
/// einen Unterabschnitt), oder null, wenn alle umschließenden Abschnitte
/// sichtbar sind.
KursAbschnitt? _verborgenerAbschnitt(KursStruktur k, KursAktivitaet c) {
  final besucht = <int>{};
  int? id = c.abschnittId;
  while (id != null && besucht.add(id)) {
    final a = k.nachId[id];
    if (a == null) break;
    if (!a.sichtbar) return a;
    id = a.elternId;
  }
  return null;
}

class _NichtsZuAendern implements Exception {
  const _NichtsZuAendern(this.antwort);
  final String antwort;
}

Sichtbarkeit _zielSichtbarkeit(KursAktivitaet c, bool sichtbar, bool? ohneLink, bool gemerkt) {
  if (!sichtbar) return Sichtbarkeit.verborgen;
  if (ohneLink == true) return Sichtbarkeit.ohneLink;
  if (ohneLink == null && gemerkt && c.sichtbarkeit == Sichtbarkeit.verborgen) return Sichtbarkeit.ohneLink;
  return Sichtbarkeit.sichtbar;
}

String _namenListe(List<KursAktivitaet> l) =>
    l.take(8).map((c) => '„${c.name}"').join(', ') + (l.length > 8 ? ' und ${l.length - 8} weitere' : '');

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
            'abschnitt': '${c.abschnittId}|${_verborgenerAbschnitt(s.k, c)?.id ?? ''}',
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
          final ziel = _zielSichtbarkeit(c, sichtbar, ohneLink, moodle.ohneLinkVorherVerborgen.contains(c.cmid));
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
              throw _NichtsZuAendern('${s.was} ist schon ${sichtbar ? "sichtbar" : "verborgen"} -- nichts geändert.');
            }
            final inhalt = s.k.inhalt(a);
            final ohneLinkJetzt = [for (final c in inhalt) if (c.sichtbarkeit == Sichtbarkeit.ohneLink) c];
            final wiederherzustellen = sichtbar
                ? [for (final c in inhalt) if (moodle.ohneLinkVorherVerborgen.contains(c.cmid)) c]
                : const <KursAktivitaet>[];
            return FreigabeAnfrage(
              titel: sichtbar ? 'Für Lernende sichtbar machen?' : 'Für Lernende verbergen?',
              punkte: [
                '${s.was} in ${await kursBezeichnung(moodle, kurs)}',
                _inhaltText(s.k, a),
                sichtbar
                    ? 'Lernende sehen es danach auf der Kursseite (was darin verborgen angelegt wurde, bleibt verborgen).'
                    : 'Lernende sehen es danach nicht mehr, samt allem, was darin liegt.',
                if (!sichtbar && ohneLinkJetzt.isNotEmpty)
                  '${ohneLinkJetzt.length} Aktivität(en) darin sind „verfügbar ohne Link auf der Kursseite" (${_namenListe(ohneLinkJetzt)}). '
                      'Verbergen hebt das auf; beim Sichtbarmachen stellt die App es wieder her, solange sie läuft.',
                if (sichtbar && wiederherzustellen.isNotEmpty)
                  '${wiederherzustellen.length} Aktivität(en) darin waren vor dem Verbergen „verfügbar ohne Link auf der Kursseite" '
                      '(${_namenListe(wiederherzustellen)}). Wo sie wieder erscheinen, stellt die App das wieder her; sie sind '
                      'dazwischen kurz auf der Kursseite zu sehen.',
              ],
              vergleich: const [],
              knopf: sichtbar ? 'Sichtbar machen' : 'Verbergen',
            );
          }

          final c = s.cm!;
          final jetzt = c.sichtbarkeit;
          final gemerkt = moodle.ohneLinkVorherVerborgen.contains(c.cmid);
          final ziel = _zielSichtbarkeit(c, sichtbar, ohneLink, gemerkt);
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
            _ => _aufDerSeite(jetzt) || (jetzt == Sichtbarkeit.ohneLink && ohneLink != false),
          };
          if (erreicht) {
            if (ziel == Sichtbarkeit.sichtbar && jetzt == Sichtbarkeit.ohneLink) {
              throw _NichtsZuAendern(
                '${s.was} ist schon erreichbar, als „verfügbar ohne Link auf der Kursseite" -- nichts geändert. '
                'Auf der Kursseite zeigt es ohne_link: false.',
              );
            }
            final schon = switch (ziel) {
              Sichtbarkeit.verborgen => 'verborgen',
              Sichtbarkeit.ohneLink => 'verfügbar ohne Link auf der Kursseite',
              _ => 'sichtbar',
            };
            throw _NichtsZuAendern('${s.was} ist schon $schon -- nichts geändert.');
          }
          final verborgenVorher = ziel == Sichtbarkeit.sichtbar ? _verborgenerAbschnitt(s.k, c) : null;
          return FreigabeAnfrage(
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
                  '„verfügbar ohne Link" wiederherstellen (${_namenListe(wiederherzustellen)})',
                  () async {
                    final k = await kursLesen(moodle, kurs);
                    if (k.nachId[a.id]?.sichtbar != true) return () async {};
                    final fehlen = [
                      for (final c in wiederherzustellen)
                        if (k.nachCmid[c.cmid] != null && _aufDerSeite(k.nachCmid[c.cmid]!.sichtbarkeit)) c,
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
          final ziel = _zielSichtbarkeit(c, sichtbar, ohneLink, moodle.ohneLinkVorherVerborgen.contains(c.cmid));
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
                  '(${_namenListe(ohneLinkJetzt)}). Dieser Zustand ist mit dem Verbergen aufgehoben; beim Sichtbarmachen stellt die App '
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
                  '${bleibenSichtbar.length} Aktivität(en) nicht wieder „verfügbar ohne Link" (${_namenListe(bleibenSichtbar)})',
                );
                neueHinweise.add(
                  'Abweichung: ${bleibenSichtbar.length} Aktivität(en) waren vor dem Verbergen „verfügbar ohne Link auf der '
                  'Kursseite" und stehen jetzt auf der Kursseite (${_namenListe(bleibenSichtbar)})'
                  '${stealthFehler is MoodleFehler ? '; Moodle meldet: ${(stealthFehler as MoodleFehler).meldung}' : ''}. '
                  'Die Lehrkraft stellt den Zustand in Moodle selbst wieder her.',
                );
              }
              if (wieder.isNotEmpty) {
                neueHinweise.add('Wieder „verfügbar ohne Link auf der Kursseite": ${_namenListe(wieder)}.');
              }
            }
            hinweise = neueHinweise;
            return Rueckprobe(abweichungen: abweichungen);
          }

          final c = s.cm!;
          final jetzt = c.sichtbarkeit;
          final ziel = _zielSichtbarkeit(c, sichtbar, ohneLink, moodle.ohneLinkVorherVerborgen.contains(c.cmid));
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
              (ziel == Sichtbarkeit.sichtbar ? _aufDerSeite(nachher) : nachher == ziel);
          final verborgenIn = !ok && ersterFehler == null && ziel == Sichtbarkeit.sichtbar
              ? _verborgenerAbschnitt(k, k.nachCmid[c.cmid] ?? c)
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
          hinweise = neueHinweise;
          return Rueckprobe(
            abweichungen: [
              if (!ok && ersterFehler == null)
                'erwartet ${_sichtbarText(ziel)}, in Moodle jetzt ${_sichtbarText(nachher)}',
            ],
          );
        },
        meldung: (s, _) => s.abschnitt != null
            ? '${s.was} ist jetzt ${nachherAbschnitt == null ? "?" : nachherAbschnitt! ? "SICHTBAR" : "verborgen"}.'
            : '${s.was} ist jetzt ${_sichtbarText(nachherAktivitaet)}.',
        nachsatz: (_) => hinweise.isEmpty ? null : hinweise.join('\n'),
      ),
    );
    return ergebnis.text;
  } on _NichtsZuAendern catch (x) {
    return x.antwort;
  }
}

// ---------------------------------------------------------------------------
// Einrückung
// ---------------------------------------------------------------------------
//
// Moodle rückt eine Aktivität je Aufruf um eine Stufe ein (cm_moveright) oder
// aus (cm_moveleft); es gibt keine Aktion „auf Stufe n". Die Zahl der Aufrufe
// folgt aus der Einrückung, die die Kursstruktur jetzt zeigt. Die Grenzen
// sind 0 und 1: Moodle lässt in Kursformaten mit Komponenten (Themenformat) nur
// eine Stufe zu; seit Moodle 5.0 setzt cm_moveright fest auf 1 (in 4.x gilt die
// Grenze 16 nur für Formate ohne Komponenten, die hier nicht unterstützt sind).
// Gemessen im Testkurs: Die Aktionen heißen so, die Einrückung bleibt beim
// Verschieben mit cm_move erhalten, und die Kursstruktur zeigt sie sofort.
// Darum entscheidet allein das Zurücklesen: Zeigt die Kursstruktur nicht die
// verlangte Einrückung, ist es verified: false, und es wird nicht wiederholt.

const int einrueckungMax = 1;

/// Bricht vor jeder Freigabe ab, wenn die verlangte Einrückung außerhalb von 0–1 liegt.
void einrueckungPruefen(int einrueckung) {
  if (einrueckung < 0 || einrueckung > einrueckungMax) {
    throw MoodleFehler('einrueckung muss zwischen 0 und $einrueckungMax liegen (verlangt: $einrueckung). Nichts geändert.');
  }
}

// ---------------------------------------------------------------------------
// verschieben
// ---------------------------------------------------------------------------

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
            throw _NichtsZuAendern(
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
            titel: 'Verschieben?',
            punkte: [
              '${typName(c.modul)} „${c.name}" in $kursText',
              if (nurEinrueckung)
                'bleibt in „${ziel.titel}" an seiner Stelle'
              else
                'von „${s.k.nachId[c.abschnittId]?.titel ?? '?'}" nach „${ziel.titel}", '
                    '${s.vor == null ? 'ans Ende' : 'vor „${s.vor!.name}"'}',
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
      ),
    );
    return ergebnis.text;
  } on _NichtsZuAendern catch (x) {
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
          titel: 'Abschnitt verschieben?',
          punkte: [
            'Abschnitt „${a.titel}" in $kursText',
            'hinter „${hinter.titel}"',
            _inhaltText(s.k, a),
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

// ---------------------------------------------------------------------------
// duplizieren
// ---------------------------------------------------------------------------
//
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

Future<String> duplizieren(MoodleZugang moodle, Freigaben freigaben,
    {required int kurs,
    int? cmid,
    int? abschnittId,
    required String name,
    required String arbeitsordner,
    int? zielAbschnittId,
    int? vorCmid}) async {
  final k = await kursLesen(moodle, kurs);
  final z = _ziel(k, cmid, abschnittId, name);
  final kursText = await kursBezeichnung(moodle, kurs);
  if (z.cm != null) {
    return _aktivitaetDuplizieren(
        moodle, freigaben, k, z.cm!, kursText, arbeitsordner, zielAbschnittId, vorCmid);
  }
  if (zielAbschnittId != null || vorCmid != null) {
    throw MoodleFehler('Ein Abschnitt kommt immer direkt hinter das Original; woandershin danach '
        'mit verschieben. ziel_abschnitt_id und vor_cmid gelten nur für Aktivitäten.');
  }
  return _abschnittDuplizieren(moodle, freigaben, k, z.abschnitt!, kursText, arbeitsordner);
}

/// Führt eine Duplizier-Aktion aus. Ein Fehler zählt erst, wenn danach auch
/// nichts Neues in der Kursstruktur steht: Beim Abschnitt bleibt stehen, was
/// bis zum Fehler kopiert war, und nach einer Zeitüberschreitung arbeitet
/// Moodle womöglich weiter.
Future<(KursStruktur, MoodleFehler?)> _duplizierAktion(
    MoodleZugang moodle, int kurs, String aktion, List<int> ids, bool Function(KursStruktur) nichtsNeues,
    {int? zielAbschnitt, int? zielCmid}) async {
  MoodleFehler? fehler;
  try {
    await kursAktion(moodle, kurs, aktion, ids, zielAbschnitt: zielAbschnitt, zielCmid: zielCmid);
  } on MoodleFehler catch (x) {
    fehler = x;
  }
  final k = await kursLesen(moodle, kurs);
  if (fehler != null && nichtsNeues(k)) {
    throw MoodleFehler('${fehler.meldung}\nIn der Kursstruktur steht keine Kopie. Moodle kann nach '
        'einer Zeitüberschreitung noch weiterarbeiten: nicht gleich erneut duplizieren, sondern in ein '
        'paar Minuten mit kurs_uebersicht nachsehen.');
  }
  return (k, fehler);
}

Future<String> _aktivitaetDuplizieren(MoodleZugang moodle, Freigaben freigaben, KursStruktur k,
    KursAktivitaet c, String kursText, String arbeitsordner, int? zielAbschnittId, int? vorCmid) async {
  final kurs = k.kurs;
  if (vorCmid != null && zielAbschnittId == null) {
    throw MoodleFehler('ziel_abschnitt_id fehlt: vor_cmid gilt nur zusammen mit dem Zielabschnitt.');
  }
  if (zielAbschnittId != null) {
    final ziel = k.nachId[zielAbschnittId];
    if (ziel == null) throw MoodleFehler('Abschnitt id $zielAbschnittId gibt es in Kurs $kurs nicht.');
    if (c.unterabschnittId == zielAbschnittId) {
      throw MoodleFehler('Ein Unterabschnitt kann nicht in sich selbst liegen.');
    }
    if (c.unterabschnittId != null && ziel.istUnterabschnitt) {
      throw MoodleFehler('Unterabschnitte lassen sich nicht ineinander schachteln.');
    }
    if (vorCmid != null && !ziel.aktivitaeten.any((x) => x.cmid == vorCmid)) {
      throw MoodleFehler('cmid $vorCmid liegt nicht im Abschnitt „${ziel.titel}".');
    }
  }
  // Erst nach den Prüfungen oben: Ein Dialog zu einem Aufruf, der ohnehin
  // abbricht, kostete die Lehrkraft eine Entscheidung für nichts.
  final ja = await freigaben.anfragen(FreigabeAnfrage(
    titel: 'Duplizieren?',
    punkte: [
      '${typName(c.modul)} „${c.name}" (cmid ${c.cmid}) in $kursText',
      'Die Kopie kommt ${zielAbschnittId == null ? 'direkt unter das Original' : 'nach „${k.nachId[zielAbschnittId]!.titel}"'}, '
          'heißt „${c.name} (Kopie)" und wird verborgen.',
      'Am Original ändert sich nichts. Ohne Daten von Lernenden.',
    ],
    vergleich: const [],
    knopf: 'Duplizieren',
    ohneEntscheidung: 'wird nichts kopiert',
    ab: Bestaetigungen.alle,
  ));
  if (!ja) return 'Nicht dupliziert: ${_nichtGefragt(freigaben)}';

  final stelle = zielAbschnittId ?? c.abschnittId;
  final vorher = k.nachCmid.keys.toSet();
  // Nur in der Zielstelle suchen: Beim Unterabschnitt kommen auch neue
  // Aktivitäten in seinem neuen Abschnitt hinzu.
  List<KursAktivitaet> neue(KursStruktur s) => [
        ...?s.nachId[stelle]?.aktivitaeten.where((x) => !vorher.contains(x.cmid) && x.modul == c.modul)
      ];
  var (s, fehler) = await _duplizierAktion(moodle, kurs, 'cm_duplicate', [c.cmid], (s) => neue(s).isEmpty,
      zielAbschnitt: zielAbschnittId, zielCmid: vorCmid);
  final neu = neue(s);
  if (neu.length != 1) {
    throw MoodleFehler('Dupliziert, aber die Kopie ist nicht eindeutig zu finden (${neu.length} neue '
        '${typName(c.modul)}-Einträge in „${s.nachId[stelle]?.titel}"). Bitte mit kurs_uebersicht prüfen.');
  }
  final kopieId = neu.single.cmid;

  // Verbergen; einen Unterabschnitt über seinen Abschnitt (siehe oben).
  final unter = neu.single.unterabschnittId == null ? null : s.nachId[neu.single.unterabschnittId];
  if (unter != null ? unter.sichtbar : neu.single.sichtbar) {
    await kursAktion(moodle, kurs, unter != null ? 'section_hide' : 'cm_hide', [unter?.id ?? kopieId]);
    s = await kursLesen(moodle, kurs);
  }
  final kopie = s.nachCmid[kopieId];
  if (kopie == null) throw MoodleFehler('Die Kopie (cmid $kopieId) steht nicht mehr in der Kursstruktur.');
  final kopieUnter = kopie.unterabschnittId == null ? null : s.nachId[kopie.unterabschnittId];

  final probe = Probe();
  probe.pruefe(nameNormal(kopie.name).startsWith(nameNormal(c.name)), 'Name (gelesen „${kopie.name}")');
  final liste = s.nachId[stelle]?.aktivitaeten.map((x) => x.cmid).toList() ?? const [];
  final i = liste.indexOf(kopieId);
  final erwartet = vorCmid != null
      ? i + 1 < liste.length && liste[i + 1] == vorCmid
      : zielAbschnittId != null
          ? i == liste.length - 1
          : i > 0 && liste[i - 1] == c.cmid;
  probe.pruefe(erwartet, 'Position (${i + 1} von ${liste.length})');
  probe.pruefe(!(kopieUnter?.sichtbar ?? kopie.sichtbar), 'verborgen');
  final origUnter = c.unterabschnittId == null ? null : s.nachId[c.unterabschnittId];
  if (origUnter != null && kopieUnter != null) _inhaltVergleichen(probe, s, origUnter, kopieUnter, vorher);

  final g = await _formulareVergleichen(moodle, probe, Formularziel.aktivitaet(c.cmid),
      Formularziel.aktivitaet(kopieId), arbeitsordner, ohne: const {'name', 'visible', 'cmidnumber'});
  // Bei einem Test: Liegen die Fragen der Kopie in derselben Bank und sind es dieselben Fragen
  // wie im Original? Zwei Lesezugriffe auf die Zusammenstellung und eine auf die Bankliste;
  // scheitert das, bleibt die Kopie gültig und die Antwort sagt, dass es nicht geprüft ist.
  String? herkunft;
  if (c.modul == 'quiz') {
    try {
      final kopieTest = await testLesen(moodle, kopieId, banken: true);
      final quelleTest = await testLesen(moodle, c.cmid);
      herkunft = 'Herkunft der Fragen in der Kopie: ${kopieTest.herkunftText(quelle: quelleTest)}';
    } on MoodleFehler catch (e) {
      herkunft = 'Herkunft der Fragen nicht geprüft (${e.meldung}); mit test_lesen nachsehen.';
    }
  }
  return [
    'Dupliziert: ${typName(c.modul)} „${c.name}" (cmid ${c.cmid}) in $kursText. Kopie: „${kopie.name}", '
        'cmid $kopieId, in „${s.nachId[stelle]?.titel}", Position ${i + 1} von ${liste.length}, verborgen.',
    if (fehler != null) 'Moodle meldete dabei: ${fehler.meldung}',
    probe.text,
    ?herkunft,
    if (origUnter != null && kopieUnter != null) _zuordnung(s, origUnter, kopieUnter),
    'Die Kopie ist gelesen, zum Bearbeiten: ${g.ordner} (Name ändern mit aendern, Einstellung name). '
        'Sichtbar machen mit sichtbarkeit_setzen, wenn sie fertig ist.',
  ].join('\n');
}

Future<String> _abschnittDuplizieren(MoodleZugang moodle, Freigaben freigaben, KursStruktur k,
    KursAbschnitt a, String kursText, String arbeitsordner) async {
  final kurs = k.kurs;
  if (a.istUnterabschnitt) {
    throw MoodleFehler('Einen Unterabschnitt dupliziert man über seine Kopf-Aktivität (cmid, Typ subsection).');
  }
  if (a.nummer == 0) {
    throw MoodleFehler('Den allgemeinen Abschnitt (Nummer 0) dupliziert die App nicht.');
  }
  final ja = await freigaben.anfragen(FreigabeAnfrage(
    titel: 'Abschnitt duplizieren?',
    punkte: [
      'Abschnitt „${a.titel}" (id ${a.id}) in $kursText',
      _inhaltText(k, a),
      'Die Kopie kommt direkt dahinter, heißt „${a.titel} (Kopie)" und wird verborgen.',
      'Am Original ändert sich nichts. Ohne Daten von Lernenden.',
    ],
    vergleich: const [],
    knopf: 'Duplizieren',
    ohneEntscheidung: 'wird nichts kopiert',
    ab: Bestaetigungen.alle,
  ));
  if (!ja) return 'Nicht dupliziert: ${_nichtGefragt(freigaben)}';
  final vorher = k.nachId.keys.toSet();
  final vorherCms = k.nachCmid.keys.toSet();
  List<KursAbschnitt> neue(KursStruktur s) =>
      s.abschnitte.where((x) => !vorher.contains(x.id) && !x.istUnterabschnitt).toList();
  var (s, fehler) =
      await _duplizierAktion(moodle, kurs, 'section_duplicate', [a.id], (s) => neue(s).isEmpty);
  final neu = neue(s);
  if (neu.length != 1) {
    throw MoodleFehler('Dupliziert, aber die Kopie ist nicht eindeutig zu finden (${neu.length} neue '
        'Abschnitte). Bitte mit kurs_uebersicht prüfen.');
  }
  final kopieId = neu.single.id;
  if (neu.single.sichtbar) {
    await kursAktion(moodle, kurs, 'section_hide', [kopieId]);
    s = await kursLesen(moodle, kurs);
  }
  final kopie = s.nachId[kopieId];
  if (kopie == null) throw MoodleFehler('Die Kopie (Abschnitt id $kopieId) steht nicht mehr in der Kursstruktur.');
  final original = s.nachId[a.id] ?? a;

  final probe = Probe();
  final haupt = s.abschnitte.where((x) => !x.istUnterabschnitt).map((x) => x.id).toList();
  final i = haupt.indexOf(kopieId);
  probe.pruefe(i > 0 && haupt[i - 1] == a.id, 'direkt hinter dem Original');
  probe.pruefe(!kopie.sichtbar, 'verborgen');
  _inhaltVergleichen(probe, s, original, kopie, vorherCms);
  // Die Beschreibung mit ihren Dateien. Nicht jede Aktivität einzeln: das
  // wären zwei Formularabrufe je Aktivität.
  final g = await _formulareVergleichen(
      moodle, probe, Formularziel.abschnitt(a.id), Formularziel.abschnitt(kopieId), arbeitsordner,
      ohne: const {'name'});
  return [
    'Dupliziert: Abschnitt „${a.titel}" (id ${a.id}) in $kursText. Kopie: „${kopie.titel}", '
        'id $kopieId, Nummer ${kopie.nummer}, direkt dahinter, verborgen.',
    if (fehler != null) 'Moodle meldete dabei: ${fehler.meldung}',
    probe.text,
    _zuordnung(s, original, kopie),
    'Beschreibung der Kopie gelesen nach: ${g.ordner}. Sichtbar machen mit sichtbarkeit_setzen, wenn '
        'die Kopie fertig ist.',
  ].join('\n');
}

/// Dieselben Aktivitäten in derselben Reihenfolge, mit Typ und Name, auch in
/// Unterabschnitten -- und in der Kopie nur neue.
void _inhaltVergleichen(Probe probe, KursStruktur s, KursAbschnitt a, KursAbschnitt b, Set<int> vorher) {
  final x = s.inhalt(a), y = s.inhalt(b);
  probe.pruefe(x.length == y.length, 'Anzahl der Aktivitäten (Original ${x.length}, Kopie ${y.length})');
  for (var i = 0; i < x.length && i < y.length; i++) {
    probe.pruefe(x[i].modul == y[i].modul && nameNormal(x[i].name) == nameNormal(y[i].name),
        'Aktivität ${i + 1}: ${typName(x[i].modul)} „${x[i].name}", Kopie ${typName(y[i].modul)} „${y[i].name}"');
  }
  final alt = y.where((c) => vorher.contains(c.cmid)).map((c) => c.cmid).toList();
  probe.pruefe(alt.isEmpty, 'in der Kopie nur neue Aktivitäten (schon vorher da: ${alt.join(", ")})');
}

String _zuordnung(KursStruktur s, KursAbschnitt a, KursAbschnitt b) {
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
Future<FormularGelesen> _formulareVergleichen(MoodleZugang moodle, Probe probe, Formularziel original,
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
    final eb = {for (final e in b.einstellungen) e.schluessel: e.wert};
    for (final e in a.einstellungen.where((e) => !ohne.contains(e.schluessel))) {
      probe.pruefe(eb[e.schluessel] == e.wert,
          'Einstellung ${e.label} (Original „${e.wert}", Kopie „${eb[e.schluessel] ?? "fehlt"}")');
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

// ---------------------------------------------------------------------------
// loeschen
// ---------------------------------------------------------------------------

/// Die Sicherungen der Fragensammlungen, die ein Löschen mitnimmt (E9, E20): Wer eine Sammlung löscht,
/// löscht alle ihre Fragen, also gilt dasselbe wie bei fragen_loeschen -- Freigabe auf jeder Stufe mit einem
/// Haken je Kategorie, vorher eine XML-Sicherung in den dauerhaften Ordner. Auch eine Sammlung in einem
/// Abschnitt, der gelöscht wird, zählt dazu.
class _Sicherungen {
  _Sicherungen._(this._sammlungen);
  final List<_GesicherteSammlung> _sammlungen;

  bool get leer => _sammlungen.isEmpty;

  /// Liest die Tests des Kurses und sichert jede Sammlung; scheitert etwas, bleiben die Dateien nicht liegen.
  static Future<_Sicherungen> anlegen(
      MoodleZugang moodle, String ordner, KursStruktur kurs, List<(int, String)> sammlungen) async {
    final s = _Sicherungen._([]);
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
List<(int, String)> _sammlungenIn(KursStruktur k, KursAbschnitt a) =>
    // `inhalt` geht schon durch die Unterabschnitte; jede Sammlung nur einmal.
    {for (final c in k.inhalt(a)) if (c.modul == 'qbank') c.cmid: c.name}.entries.map((e) => (e.key, e.value)).toList();

/// Eine Fragensammlung löschen. Eigener Weg, weil sie nicht in der
/// Kursstruktur steht (kurs.dart): Ohne ihn liefe jedes Aufräumen in „cmid …
/// gibt es in Kurs … nicht", und die Lehrkraft müsste in Moodle nachsehen.
Future<String> _fragensammlungLoeschen(
    MoodleZugang moodle, Freigaben freigaben, int kurs, Fragensammlung s, String name, String sicherungsOrdner) async {
  nameBestaetigen(name, s.name, 'cmid ${s.cmid}');
  final sicherungen = await _Sicherungen.anlegen(moodle, sicherungsOrdner, await kursLesen(moodle, kurs), [(s.cmid, s.name)]);
  final bool ja;
  try {
    ja = await freigaben.anfragen(FreigabeAnfrage(
      titel: 'Fragensammlung endgültig löschen?',
      punkte: [
        'Fragensammlung „${s.name}" (cmid ${s.cmid}) in ${await kursBezeichnung(moodle, kurs)}',
        'Mit allen Kategorien und Fragen darin, auch denen, die in Tests benutzt werden.',
        ...sicherungen.punkte,
        'Zurückholen geht nur, wenn der Papierkorb des Kurses eingeschaltet ist.',
      ],
      vergleich: const [],
      knopf: 'Löschen',
      // Wer die Sammlung löscht, löscht ihre Fragen: wie fragen_loeschen auf jeder Stufe, je Kategorie (E20).
      ab: Bestaetigungen.keine,
      abhaken: sicherungen.abhaken,
    ));
    if (ja) {
      // Dieselbe Nachprüfung wie bei den Aktivitäten, nur über die Sammlungsliste.
      final jetzt = (await fragensammlungenLesen(moodle, kurs)).where((x) => x.cmid == s.cmid).toList();
      if (jetzt.length != 1 || jetzt.single.name != s.name) {
        throw MoodleFehler('Seit der Freigabe hat sich in Moodle etwas geändert: Die Fragensammlung cmid '
            '${s.cmid} heißt nicht mehr „${s.name}" oder ist weg. Nichts gelöscht.');
      }
      await sicherungen.nachpruefen(moodle);
    }
  } catch (_) {
    sicherungen.verwerfen();
    rethrow;
  }
  if (!ja) {
    sicherungen.verwerfen();
    return 'Nicht gelöscht: ${_nichtGefragt(freigaben)}';
  }
  await kursAktion(moodle, kurs, 'cm_delete', [s.cmid]);
  final weg = !(await fragensammlungenLesen(moodle, kurs)).any((x) => x.cmid == s.cmid);
  return weg
      ? 'Gelöscht: Fragensammlung „${s.name}" (cmid ${s.cmid}) in ${await kursBezeichnung(moodle, kurs)}. '
          'verified: true\n${sicherungen.antwort}'
      : 'Löschauftrag für „${s.name}" angenommen, aber die Sammlung steht noch in der Liste. verified: false\n'
          '${sicherungen.antwort}';
}

Future<String> loeschen(MoodleZugang moodle, Freigaben freigaben,
    {required int kurs,
    int? cmid,
    int? abschnittId,
    required String name,
    required String sicherungsOrdner}) async {
  var k = await kursLesen(moodle, kurs);
  if (cmid != null && !k.nachCmid.containsKey(cmid)) {
    final s = (await fragensammlungenLesen(moodle, kurs)).where((x) => x.cmid == cmid && x.geteilt).toList();
    if (s.length == 1) return _fragensammlungLoeschen(moodle, freigaben, kurs, s.single, name, sicherungsOrdner);
  }
  final z = _ziel(k, cmid, abschnittId, name);
  final kursText = await kursBezeichnung(moodle, kurs);

  if (z.cm != null) {
    final c = z.cm!;
    final unter = c.unterabschnittId == null ? null : k.nachId[c.unterabschnittId];
    // Eine Fragensammlung (auch im Unterabschnitt) nimmt ihre Fragen mit: Sicherung und Haken je Kategorie.
    final sicherungen = await _Sicherungen.anlegen(moodle, sicherungsOrdner, k, [
      if (c.modul == 'qbank') (c.cmid, c.name),
      if (unter != null) ..._sammlungenIn(k, unter),
    ]);
    final bool ja;
    try {
      ja = await freigaben.anfragen(FreigabeAnfrage(
        titel: 'Endgültig löschen?',
        punkte: [
          '${typName(c.modul)} „${c.name}" (cmid ${c.cmid}) in $kursText, Abschnitt „${k.nachId[c.abschnittId]?.titel ?? '?'}"',
          if (unter != null) _inhaltText(k, unter),
          'Mit allen Inhalten und Dateien. Zurückholen geht nur, wenn der Papierkorb des Kurses '
              'eingeschaltet ist.',
          if (!sicherungen.leer) ...sicherungen.punkte,
        ],
        vergleich: const [],
        knopf: 'Löschen',
        ab: sicherungen.leer ? Bestaetigungen.mittel : Bestaetigungen.keine,
        abhaken: sicherungen.abhaken,
      ));
      if (ja) {
        await _nachFreigabe(moodle, kurs, cmid, abschnittId, name);
        await sicherungen.nachpruefen(moodle);
      }
    } catch (_) {
      sicherungen.verwerfen();
      rethrow;
    }
    if (!ja) {
      sicherungen.verwerfen();
      return 'Nicht gelöscht: ${_nichtGefragt(freigaben)}';
    }
    await kursAktion(moodle, kurs, 'cm_delete', [c.cmid]);
    k = await kursLesen(moodle, kurs);
    var waise = '';
    if (unter != null && k.nachId.containsKey(unter.id)) {
      // Der Abschnitt des Unterabschnitts blieb stehen: gehört zum freigegebenen Löschen.
      await kursAktion(moodle, kurs, 'section_delete', [unter.id]);
      k = await kursLesen(moodle, kurs);
      waise = ' Sein Abschnitt blieb zunächst stehen und wurde nachgelöscht.';
    }
    final weg = !k.nachCmid.containsKey(c.cmid) && (unter == null || !k.nachId.containsKey(unter.id));
    final sicherung = sicherungen.leer ? '' : '\n${sicherungen.antwort}';
    return weg
        ? 'Gelöscht: ${typName(c.modul)} „${c.name}" (cmid ${c.cmid}) in $kursText.$waise verified: true$sicherung'
        : 'Löschauftrag für „${c.name}" angenommen, aber es steht noch in der Kursstruktur -- '
            'vermutlich löscht Moodle im Hintergrund. verified: false$sicherung';
  }

  final a = z.abschnitt!;
  if (a.nummer == 0 && !a.istUnterabschnitt) {
    throw MoodleFehler('Den allgemeinen Abschnitt (Nummer 0) löscht Moodle nicht.');
  }
  final sicherungen = await _Sicherungen.anlegen(moodle, sicherungsOrdner, k, _sammlungenIn(k, a));
  final bool ja;
  try {
    ja = await freigaben.anfragen(FreigabeAnfrage(
      titel: 'Abschnitt endgültig löschen?',
      punkte: [
        'Abschnitt „${a.titel}" (id ${a.id}) in $kursText',
        _inhaltText(k, a),
        'Alles darin wird mitgelöscht, mit allen Inhalten und Dateien.',
        if (!sicherungen.leer) ...sicherungen.punkte,
      ],
      vergleich: const [],
      knopf: 'Löschen',
      ab: sicherungen.leer ? Bestaetigungen.mittel : Bestaetigungen.keine,
      abhaken: sicherungen.abhaken,
    ));
    if (ja) {
      k = await _nachFreigabe(moodle, kurs, cmid, abschnittId, name);
      await sicherungen.nachpruefen(moodle);
    }
  } catch (_) {
    sicherungen.verwerfen();
    rethrow;
  }
  if (!ja) {
    sicherungen.verwerfen();
    return 'Nicht gelöscht: ${_nichtGefragt(freigaben)}';
  }
  final unter = k.inhalt(a).where((c) => c.unterabschnittId != null).length;
  await kursAktion(moodle, kurs, 'section_delete', [a.id]);
  k = await kursLesen(moodle, kurs);
  final weg = !k.nachId.containsKey(a.id);
  final sicherung = sicherungen.leer ? '' : '\n${sicherungen.antwort}';
  return weg
      ? 'Gelöscht: Abschnitt „${a.titel}" in $kursText, samt Inhalt. verified: true'
          '${unter == 0 ? '' : '\nDie $unter Unterabschnitt(e) darin löscht Moodle im Hintergrund; etwa eine '
              'Minute lang stehen sie in kurs_uebersicht noch als leere Abschnitte. Nicht nachlöschen.'}$sicherung'
      : 'Abschnitt „${a.titel}" steht noch in der Kursstruktur. verified: false$sicherung';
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

Future<String> abschnittAnlegen(MoodleZugang moodle, Freigaben freigaben,
    {required int kurs,
    required String name,
    required String arbeitsordner,
    int? nachAbschnittId,
    String? ordner,
    bool sichtbar = false,
    Map<String, Object?> einstellungen = const {}}) async {
  final quelle = ordner == null ? null : imArbeitsordner(ordner, arbeitsordner);
  final inhalt = quelleLesen(quelle, kopf: elementKopfFuer(moodle));
  var k = await kursLesen(moodle, kurs);
  if (nachAbschnittId != null && k.nachId[nachAbschnittId] == null) {
    throw MoodleFehler('Abschnitt id $nachAbschnittId gibt es in Kurs $kurs nicht.');
  }
  final kursText = await kursBezeichnung(moodle, kurs);
  // Wie bei aktivitaet_anlegen: sichtbar ab „mittel", verborgen bei „alle".
  final ja = await freigaben.anfragen(FreigabeAnfrage(
    titel: sichtbar ? 'Abschnitt sichtbar anlegen?' : 'Abschnitt verborgen anlegen?',
    punkte: [
      'Abschnitt „$name" in $kursText${nachAbschnittId == null ? ', am Ende' : ', hinter „${k.nachId[nachAbschnittId]!.titel}"'}',
      sichtbar
          ? 'Für Lernende SOFORT SICHTBAR (sonst legt die App verborgen an).'
          : 'Für Lernende verborgen; sichtbar wird er erst mit sichtbarkeit_setzen.',
    ],
    vergleich: const [],
    knopf: sichtbar ? 'Sichtbar anlegen' : 'Anlegen',
    ohneEntscheidung: 'wird nichts angelegt',
    ab: sichtbar ? Bestaetigungen.mittel : Bestaetigungen.alle,
  ));
  if (!ja) return 'Nicht angelegt: ${_nichtGefragt(freigaben)}';
  final vorher = k.nachId.keys.toSet();
  await kursAktion(moodle, kurs, 'section_add', const [], zielAbschnitt: nachAbschnittId);
  k = await kursLesen(moodle, kurs);
  final neu = k.abschnitte.where((a) => !vorher.contains(a.id)).toList();
  if (neu.length != 1) {
    throw MoodleFehler('Abschnitt angelegt, aber nicht eindeutig zu finden (${neu.length} neue). '
        'Bitte mit kurs_uebersicht prüfen.');
  }
  final id = neu.single.id;

  final ziel = Formularziel.abschnitt(id);
  Future<(Map<String, String>, List<dynamic>)> fuellen() async {
    final f = await formularHolen(moodle, ziel.adresse);
    final e = await formularFuellen(moodle, f,
        quelle: quelle,
        felder: inhalt.felder,
        bereiche: inhalt.bereiche,
        einstellungen: einstellungen,
        name: name,
        was: 'einem Abschnitt');
    await absenden(moodle, f);
    return e;
  }

  // Der Abschnitt steht schon im Kurs, ohne Namen. Scheitert das Verbergen
  // oder das Füllen -- die Verbindung reißt ab, eine unbekannte Einstellung
  // (das Formular gibt es erst jetzt), HTTP 403, weil ein Filter vor der
  // Instanz den Inhalt abweist --, muss die Meldung das sagen; sonst hält die
  // KI den Abschnitt für nicht angelegt und legt beim nächsten Versuch einen
  // zweiten an.
  var verborgen = false;
  (Map<String, String>, List<dynamic>) e;
  try {
    // Sofort verbergen, noch bevor er einen Namen hat: Lernende sollen keinen
    // leeren „Thema 7" sehen.
    if (!sichtbar) {
      await kursAktion(moodle, kurs, 'section_hide', [id]);
      verborgen = true;
    }
    try {
      e = await fuellen();
    } on SitzungAbgelaufen {
      e = await fuellen();
    }
  } on MoodleFehler catch (x) {
    throw MoodleFehler(halbAngelegt(id, kurs, x.meldung, verborgen: verborgen));
  }
  final g = await formularLesen(moodle, ziel, arbeitsordner);
  final probe = await zuruecklesen(g,
      felder: e.$1, dateien: inhalt.dateien, bereiche: inhalt.bereiche, einstellungen: e.$2.cast(), name: name);
  k = await kursLesen(moodle, kurs);
  final a = k.nachId[id];
  probe.pruefe(a?.sichtbar == sichtbar, 'Sichtbarkeit');
  return [
    'Angelegt: Abschnitt „${a?.titel ?? name}" (Nummer ${a?.nummer}, id $id) in $kursText, '
        '${a?.sichtbar == true ? "SICHTBAR" : "verborgen"}.',
    probe.text,
    'Aktivitäten hinein mit aktivitaet_anlegen(kurs: $kurs, abschnitt_id: $id, …).',
    'Zurückgelesen nach: ${g.ordner}',
  ].join('\n');
}
