// Schreibablauf für Fortschrittslisten (`fortschrittsliste_aendern`).

import 'dart:convert';

import '../../freigabe.dart';
import '../formular_transport.dart';
import '../kurs.dart';
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';
import '../schreiben.dart';
import 'lesen.dart';
import 'modell.dart';
import 'planen.dart';

/// Sendet genau eine Anfrage und liest die Liste danach. Scheitert das Lesen,
/// ist der Ausgang unklar, gleich woran: Die Anfrage ist schon draußen.
Future<(Antwort, List<Eintrag>)> _sendenUndLesen(
    MoodleZugang moodle, int cmid, Future<Antwort> Function() senden) async {
  final antwort = await senden();
  // Auch ein schon sichtbarer Eintrag belegt bei HTTP 500 keinen abgeschlossenen
  // Auftrag. Vor weiteren Teilschritten stoppen; der Schreibvorgang liest zurück.
  if (antwort.status >= 500) throw MoodleFehler('Moodle antwortete beim Ändern der Liste mit HTTP ${antwort.status}.');
  try {
    return (antwort, await eintraegeLesen(moodle, cmid));
  } catch (x) {
    // Auch SitzungAbgelaufen und SchutzPruefung sind hier Rücklesefehler.
    // Der Schreibausgang bleibt offen (E37). Eine Übergabe nach E34 kann
    // diesen bereits gesendeten Schritt nicht fortsetzen.
    throw MoodleFehler('Nach dem Schreiben ließ sich die Liste nicht lesen: '
        '${x is MoodleFehler ? x.meldung : '${x.runtimeType}'}');
  }
}

/// Der Fehler einer Anfrage, nach der die Liste aussieht wie davor: Moodle hat
/// geantwortet und nichts getan. Ab HTTP 500 kann das Speichern noch laufen.
MoodleFehler _ohneWirkung(Antwort a) {
  final meldung = 'Moodle hat die Liste nicht geändert (HTTP ${a.status}).';
  return a.status >= 500 ? MoodleFehler(meldung) : FormularAbgelehnt(meldung);
}

typedef _Listenstand = ({
  Formular einstellungen,
  List<Eintrag> eintraege,
  bool hatAutomatische,
  Map<int, EintragsFormular> rohEintraege,
});

Future<String> fortschrittslisteAendern(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required String name, required List<Map<String, Object?>> aktionen}) async {
  if (aktionen.isEmpty) throw MoodleFehler('Keine Aktionen angegeben.');
  final zeilen = <String>[];
  // Je Aktion, was an ihr abweicht; null heißt zurückgelesen und wie geplant.
  // Was gar nicht an die Reihe kam, bleibt „nicht bestätigt".
  final offen = List<String?>.generate(aktionen.length, (i) => 'Aktion ${i + 1}: nicht bestätigt');
  List<Eintrag>? zuletzt;

  String text(List<Eintrag> l, Object? id) =>
      l.where((e) => '${e.id}' == '$id').firstOrNull?.text ?? '(Eintrag $id gibt es nicht!)';

  String beschreibung(List<Eintrag> l, Map<String, Object?> a) => switch (a['art']) {
        'neu' => 'neu „${a['text']}"',
        _ => '${a['art']} ${a['eintrag']} („${text(l, a['eintrag'])}")',
      };

  Eintrag vorhanden(List<Eintrag> l, Object? id) =>
      l.where((e) => '${e.id}' == '$id').firstOrNull ?? (throw MoodleFehler('Eintrag $id gibt es nicht.'));

  Future<Future<void> Function()> vorbereiten(int i, Schreibaktion aktion) async {
    final a = aktionen[i];
    final s = await moodle.sesskey();
    final gelesen = await listeLesen(moodle, cmid);
    final jetzt = gelesen.eintraege;
    Future<Antwort> aktionslink(int id, String art) =>
        moodle.aufrufen('/mod/checklist/edit.php?id=$cmid&sesskey=$s&itemid=$id&action=${listenAktionen[art]}');

    /// Hält die Abweichung fest und stoppt die Liste der Aktionen.
    void urteil(bool ok, String zeile, Antwort antwort, List<Eintrag> davor, List<Eintrag> danach) {
      zeilen.add(zeile);
      offen[i] = ok ? null : zeile;
      if (ok) return;
      if (eintraegeAbbild(davor) == eintraegeAbbild(danach)) throw _ohneWirkung(antwort);
      aktion.teilweise = true;
      // Bei einem Serverfehler ab HTTP 500 kann die Anfrage trotz des
      // abweichenden Zwischenstands noch wirken (E37).
      throw antwort.status >= 500 ? MoodleFehler(zeile) : FormularAbgelehnt(zeile);
    }

    switch (a['art']) {
      case 'neu':
        final hoechstens = jetzt.isEmpty ? 0 : jetzt.last.tiefe + 1;
        final tiefe = ((a['tiefe'] as num?)?.toInt() ?? 0).clamp(0, hoechstens);
        final datum = a.containsKey('faellig') ? faelligPruefen(a['faellig']) : null;
        final felder = datumFelder(a, istNeu: true);
        final rohLink = '${a['link'] ?? ''}'.trim();
        final sollLink = linkNormalisieren(rohLink);
        return () async {
          final (antwort, nach) = await _sendenUndLesen(
              moodle,
              cmid,
              () => moodle.senden('/mod/checklist/edit.php', [
                    MapEntry('id', '$cmid'),
                    MapEntry('sesskey', s),
                    const MapEntry('action', 'additem'),
                    MapEntry('indent', '$tiefe'),
                    MapEntry('displaytext', '${a['text']}'),
                    MapEntry('linkurl', rohLink),
                    ...felder,
                    const MapEntry('additem', '1'),
                  ]));
          final neu = nach.where((e) => !jetzt.any((v) => v.id == e.id)).toList();
          var tatsaechlichFaellig = neu.length == 1 ? neu.single.faellig : null;
          if (datum != null &&
              neu.length == 1 &&
              tatsaechlichFaellig != null &&
              tatsaechlichFaellig != datum.iso &&
              !istIsoDatum(tatsaechlichFaellig)) {
            final nachFormular = await eintragsFormularNachSchreibenLesen(moodle, cmid, s, neu.single.id);
            tatsaechlichFaellig = nachFormular.faellig;
          }
          final faelligOk = datum == null || (neu.length == 1 && tatsaechlichFaellig == datum.iso);
          final linkOk = neu.length == 1 && neu.single.link == sollLink;
          final ok = neu.length == 1 && faelligOk && linkOk;
          final abweichungen = <String>[
            if (!faelligOk) 'Fälligkeitsdatum abweichend (${tatsaechlichFaellig ?? 'keines'} statt ${datum.iso})',
            if (neu.length == 1 && !linkOk) 'Link abweichend (${neu.single.link ?? 'keiner'} statt ${sollLink ?? 'keiner'})',
          ];
          final hinweis = neu.length != 1
              ? 'NICHT eindeutig angekommen'
              : ok
                  ? 'id ${neu.single.id}, Tiefe ${neu.single.tiefe}${datum == null ? '' : ', fällig ${datum.iso}'}'
                  : 'id ${neu.single.id}, ${abweichungen.join('; ')}';
          urteil(ok, 'Neu „${a['text']}": $hinweis', antwort, jetzt, nach);
          aktion.teilweise = true;
          // Die Art setzt Moodle nicht beim Anlegen, sondern über dieselbe
          // Aktion wie bei einem vorhandenen Eintrag -- jetzt, wo die id
          // bekannt ist. So braucht eine Liste mit Überschriften keinen
          // zweiten Aufruf und keine zweite Freigabe.
          final zustand = neuerZustand(a);
          if (zustand == null || neu.single.zustand == zustand) return;
          final id = neu.single.id;
          offen[i] = '$zustand $id: nicht bestätigt';
          final (antwort2, danach) = await _sendenUndLesen(moodle, cmid, () => aktionslink(id, zustand));
          final r = listenaktionPruefen(zustand, id, nach, danach);
          urteil(r == 'ausgeführt', '$zustand $id: $r', antwort2, nach, danach);
        };
      case 'aendern':
        final alt = vorhanden(jetzt, a['eintrag']);
        aenderbarPruefen(alt);
        final ohneText = !a.containsKey('text') || a['text'] == null;
        final ohneFaellig = !a.containsKey('faellig');
        final brauchtVorherFormular =
            ohneText || (ohneFaellig && alt.faellig != null && !istIsoDatum(alt.faellig));
        final vorherFormular =
            brauchtVorherFormular ? await eintragsFormularLesen(moodle, cmid, s, alt.id) : null;
        final neuText = ohneText ? vorherFormular!.displaytext : aendernText(alt, a);
        final hatLink = a.containsKey('link');
        final neuLink = (hatLink ? '${a['link'] ?? ''}' : alt.link ?? '').trim();
        final sollLink = hatLink ? linkNormalisieren(neuLink) : alt.link;
        final sollNeuesFenster = alt.neuesFenster && sollLink != null;
        final felder = datumFelder(a, istNeu: false);
        final sollFaellig = a.containsKey('faellig')
            ? faelligPruefen(a['faellig'])?.iso
            : (vorherFormular != null ? vorherFormular.faellig : alt.faellig);
        return () async {
          final (antwort, nach) = await _sendenUndLesen(
              moodle,
              cmid,
              () => moodle.senden('/mod/checklist/edit.php', [
                    MapEntry('id', '$cmid'),
                    MapEntry('itemid', '${alt.id}'),
                    MapEntry('sesskey', s),
                    MapEntry('displaytext', neuText),
                    MapEntry('linkurl', neuLink),
                    if (sollNeuesFenster) const MapEntry('openlinkinnewwindow', '1'),
                    ...felder,
                    const MapEntry('updateitem', '1'),
                  ]));
          final danach = nach.where((e) => e.id == alt.id).firstOrNull;
          final brauchtNachFormular = danach != null &&
              (ohneText ||
                  (danach.faellig != sollFaellig &&
                      danach.faellig != null &&
                      !istIsoDatum(danach.faellig)));
          final nachFormular = brauchtNachFormular
              ? await eintragsFormularNachSchreibenLesen(moodle, cmid, s, alt.id)
              : null;
          final textOk = danach != null &&
              (ohneText ? nachFormular!.displaytext == neuText : danach.text == nameNormal(neuText));
          final faelligOk = danach != null &&
              (danach.faellig == sollFaellig ||
                  (nachFormular != null && nachFormular.faellig == sollFaellig));
          final linkOk = danach != null && danach.link == sollLink;
          final fensterOk = danach != null && danach.neuesFenster == sollNeuesFenster;
          final abweichungen = <String>[
            if (danach == null)
              'Eintrag nicht mehr vorhanden'
            else ...[
              if (!textOk)
                'Text abweichend (${ohneText ? nachFormular!.displaytext : danach.text} statt ${ohneText ? neuText : nameNormal(neuText)})',
              if (!faelligOk)
                'Fälligkeitsdatum abweichend (${nachFormular?.faellig ?? danach.faellig ?? 'keines'} statt ${sollFaellig ?? 'keines'})',
              if (!linkOk) 'Link abweichend (${danach.link ?? 'keiner'} statt ${sollLink ?? 'keiner'})',
              if (!fensterOk)
                'Neues Fenster abweichend (${danach.neuesFenster ? 'ja' : 'nein'} statt ${sollNeuesFenster ? 'ja' : 'nein'})',
            ],
          ];
          final ok = abweichungen.isEmpty;
          urteil(
            ok,
            'Eintrag ${alt.id}: ${ok ? 'geändert' : 'NICHT wie gewünscht (${abweichungen.join('; ')})'}',
            antwort,
            jetzt,
            nach,
          );
        };
      case 'ausblenden' || 'einblenden':
        final plan = sichtPlanen(jetzt, a);
        final ausblenden = a['art'] == 'ausblenden';
        return () async {
          if (plan.senden.isEmpty) {
            zeilen.add('${a['art']}: schon so, nichts gesendet');
            offen[i] = null;
            return;
          }
          // Ein Aufruf für alle: Moodle schaltet je Nummer um (showhideitems).
          final (antwort, nach) = await _sendenUndLesen(
              moodle,
              cmid,
              () => moodle.senden('/mod/checklist/edit.php', [
                    MapEntry('id', '$cmid'),
                    MapEntry('sesskey', s),
                    for (final id in plan.senden) MapEntry('items[$id]', '$id'),
                    const MapEntry('showhideitems', '1'),
                  ]));
          final erwartet = sichtErwartet(jetzt, plan);
          final abweichungen = <String>[
            for (final e in nach)
              if (e.uebernommen && plan.soll[e.id] != null && e.sicht != plan.soll[e.id])
                'Eintrag ${e.id} („${e.text}"): ${e.sicht} statt ${plan.soll[e.id]}',
          ];
          final ok = abweichungen.isEmpty && eintraegeAbbild(nach) == eintraegeAbbild(erwartet);
          final umfang = '${plan.senden.length} ${plan.senden.length == 1 ? 'Eintrag' : 'Einträge'}'
              '${plan.mitbetroffen.isEmpty ? '' : ', mitbetroffen ${plan.mitbetroffen.length}'}';
          urteil(
            ok,
            ok
                ? '${ausblenden ? 'ausgeblendet' : 'eingeblendet'}: $umfang'
                : '${a['art']} NICHT wie gewünscht (${abweichungen.isEmpty ? 'die Liste weicht sonst ab' : abweichungen.join('; ')})',
            antwort,
            jetzt,
            nach,
          );
        };
      case 'block_verschieben':
        if (gelesen.hatAutomatische) {
          throw MoodleFehler(
            'Blockverschieben ist in Fortschrittslisten mit automatisch übernommenen Kursaktivitäten '
            '(autopopulate) nicht möglich.',
          );
        }
        final zug = blockPlanen(jetzt, a);
        return () async {
          if (zug.schritte == 0) {
            zeilen.add('Block ${zug.blockIds.first} (${zug.blockIds.length}): bereits an Zielposition');
            offen[i] = null;
            return;
          }
          // mod_checklist bietet per HTTP nur Einzelschritte (moveitemup /
          // moveitemdown) und erhält dabei alle IDs und den Lernfortschritt.
          // Nach oben: vom ersten zum letzten Eintrag; nach unten: umgekehrt.
          final reihenfolge = zug.richtung == 'hoch' ? zug.blockIds : zug.blockIds.reversed.toList();
          var aktuell = jetzt;
          late Antwort letzteAntwort;
          for (final id in reihenfolge) {
            for (var schritt = 0; schritt < zug.schritte; schritt++) {
              final posVor = aktuell.indexWhere((e) => e.id == id);
              final antwort = await aktionslink(id, zug.richtung);
              letzteAntwort = antwort;
              if (antwort.status >= 500) {
                throw MoodleFehler('Moodle antwortete beim Verschieben des Blocks mit HTTP ${antwort.status}.');
              }
              Future<List<Eintrag>> frischLesen() async {
                try {
                  return await eintraegeLesen(moodle, cmid);
                } catch (x) {
                  throw MoodleFehler('Nach dem Verschieben ließ sich die Liste nicht lesen: '
                      '${x is MoodleFehler ? x.meldung : '${x.runtimeType}'}');
                }
              }

              final List<Eintrag> danach =
                  antwort.status == 200 ? eintraegeAuswerten(antwort.text) : await frischLesen();
              final zielPos = zug.richtung == 'hoch' ? posVor - 1 : posVor + 1;
              final erwartet = [...aktuell];
              if (posVor >= 0 && zielPos >= 0 && zielPos < erwartet.length) {
                erwartet.insert(zielPos, erwartet.removeAt(posVor));
              }
              final schrittOk = posVor >= 0 &&
                  zielPos >= 0 &&
                  zielPos < aktuell.length &&
                  eintraegeAbbild(danach) == eintraegeAbbild(erwartet);
              if (!schrittOk) {
                final frisch = antwort.status == 200 ? await frischLesen() : danach;
                final posNach = frisch.indexWhere((e) => e.id == id);
                urteil(
                  false,
                  'Block ${zug.blockIds.first}: Schritt für Eintrag $id abweichend '
                      '(Position ${posVor + 1} -> ${posNach + 1})',
                  antwort,
                  jetzt,
                  frisch,
                );
              }
              aktion.teilweise = true;
              aktuell = danach;
            }
          }
          final ({List<Eintrag> eintraege, bool hatAutomatische}) nachStand;
          try {
            nachStand = await listeLesen(moodle, cmid);
          } catch (x) {
            throw MoodleFehler('Nach dem Verschieben ließ sich die Liste nicht lesen: '
                '${x is MoodleFehler ? x.meldung : '${x.runtimeType}'}');
          }
          final nach = nachStand.eintraege;
          final sollListe = [for (final id in zug.sollIds) jetzt.firstWhere((e) => e.id == id)];
          final ok = !nachStand.hatAutomatische && eintraegeAbbild(nach) == eintraegeAbbild(sollListe);
          urteil(
            ok,
            'Block ${zug.blockIds.first} (${zug.blockIds.length} '
                '${zug.blockIds.length == 1 ? 'Eintrag' : 'Einträge'}): '
                '${ok ? 'verschoben' : 'Stand nach dem Verschieben NICHT wie geplant'}',
            letzteAntwort,
            jetzt,
            nach,
          );
        };
      default:
        final art = '${a['art']}';
        final ziel = vorhanden(jetzt, a['eintrag']);
        final id = ziel.id;
        uebernommenPruefen(ziel, art);
        // Bei übernommenen Einträgen wechselt Moodle bei jedem Aufruf: nur senden,
        // wenn der Eintrag noch nicht im Zielzustand ist.
        if (ziel.uebernommen && ziel.zustand == art) {
          return () async {
            zeilen.add('$art $id: schon so, nichts gesendet');
            offen[i] = null;
          };
        }
        return () async {
          final (antwort, nach) = await _sendenUndLesen(moodle, cmid, () => aktionslink(id, art));
          final r = listenaktionPruefen(art, id, jetzt, nach);
          urteil(r == 'ausgeführt' || r == 'gelöscht', '$art $id: $r', antwort, jetzt, nach);
        };
    }
  }

  Schreibaktion listenaktion(List<Eintrag> eintraege, int i, Map<String, Object?> a) {
    late final Schreibaktion aktion;
    aktion = Schreibaktion(beschreibung(eintraege, a), () => vorbereiten(i, aktion));
    return aktion;
  }

  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Listenstand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.einstellungen.name, was: 'cmid $cmid'),
      lesen: () async {
        final liste = await listeLesen(moodle, cmid);
        final rohIds = <int>{};
        for (final a in aktionen) {
          if (a['art'] != 'aendern') continue;
          final alt = liste.eintraege.where((e) => '${e.id}' == '${a['eintrag']}').firstOrNull;
          if (alt == null) continue;
          final ohneText = !a.containsKey('text') || a['text'] == null;
          final ohneFaellig = !a.containsKey('faellig');
          if (ohneText || (ohneFaellig && alt.faellig != null && !istIsoDatum(alt.faellig))) {
            rohIds.add(alt.id);
          }
        }
        final rohEintraege = <int, EintragsFormular>{};
        if (rohIds.isNotEmpty) {
          final s = await moodle.sesskey();
          for (final id in rohIds) {
            rohEintraege[id] = await eintragsFormularLesen(moodle, cmid, s, id);
          }
        }
        return (
          einstellungen: await formularHolen(moodle, '/course/modedit.php?update=$cmid'),
          eintraege: liste.eintraege,
          hatAutomatische: liste.hatAutomatische,
          rohEintraege: rohEintraege,
        );
      },
      // Die ganze Liste: Position und Einrücktiefe eines Schritts hängen an den
      // Nachbarn; bei aendern ohne text/ISO-Datum auch die Rohwerte im Formular.
      stand: (s) => {
        'eintraege': eintraegeAbbild(s.eintraege),
        'hatAutomatische': '${s.hatAutomatische}',
        if (s.rohEintraege.isNotEmpty)
          'rohEintraege': jsonEncode({
            for (final e in s.rohEintraege.entries) '${e.key}': [e.value.displaytext, e.value.faellig],
          }),
      },
      zielstand: (_) => {'aktionen': jsonEncode(aktionen)},
      anfrage: (s) async {
        final kurs = s.einstellungen.kurs;
        final blockAnzahl = aktionen.where((a) => a['art'] == 'block_verschieben').length;
        if (blockAnzahl > 0) {
          const strukturAktionen = {'neu', 'loeschen', 'hoch', 'runter', 'einruecken', 'ausruecken'};
          if (blockAnzahl > 1 || aktionen.any((a) => strukturAktionen.contains(a['art']))) {
            throw MoodleFehler(
              'block_verschieben lässt sich nicht mit weiteren Strukturänderungen (neu, loeschen, hoch, runter, '
              'einruecken, ausruecken oder einem zweiten block_verschieben) im selben Aufruf kombinieren.',
            );
          }
        }
        final geloescht = <int>{};
        var standVorschau = s.eintraege;
        Eintrag zielPruefen(Object? id) {
          final e = vorhanden(s.eintraege, id);
          if (geloescht.contains(e.id)) {
            throw MoodleFehler('Eintrag ${e.id} wird bereits durch eine frühere Aktion im selben Aufruf gelöscht.');
          }
          return vorhanden(standVorschau, id);
        }

        final punkte = <String>[
          'Fortschrittsliste „${s.einstellungen.name}" (cmid $cmid'
              '${kurs == null ? '' : ', ${await kursBezeichnung(moodle, kurs)}'})',
        ];
        for (final a in aktionen) {
          punkte.add(switch (a['art']) {
              'neu' => () {
                  final d = a.containsKey('faellig') ? faelligPruefen(a['faellig']) : null;
                  final z = neuerZustand(a);
                  final linkText = '${a['link'] ?? ''}'.trim();
                  return 'Neuer Eintrag „${a['text']}"'
                      '${linkText.isEmpty ? '' : ' mit Link $linkText'}'
                      '${d == null ? '' : ' (fällig ${d.iso})'}'
                      '${z == null ? '' : ' ($z)'}';
                }(),
              'aendern' => aendernPunkt(zielPruefen(a['eintrag']), a),
              'ausblenden' || 'einblenden' => sichtPunkt(standVorschau, a),
              'block_verschieben' => () {
                  if (s.hatAutomatische) {
                    throw MoodleFehler(
                      'Blockverschieben ist in Fortschrittslisten mit automatisch übernommenen Kursaktivitäten '
                      '(autopopulate) nicht möglich.',
                    );
                  }
                  final zug = blockPlanen(s.eintraege, a);
                  final hatVor = a.containsKey('vor') && a['vor'] != null;
                  final ziel = text(s.eintraege, hatVor ? a['vor'] : a['nach']);
                  final n = zug.blockIds.length;
                  return 'Block „${text(s.eintraege, a['eintrag'])}" ($n ${n == 1 ? 'Eintrag' : 'Einträge'}) '
                      '${hatVor ? 'vor' : 'nach'} „$ziel" verschieben';
                }(),
              final String art when listenAktionen.containsKey(art) => () {
                  final e = zielPruefen(a['eintrag']);
                  uebernommenPruefen(e, art);
                  if (art == 'loeschen') geloescht.add(e.id);
                  return e.uebernommen
                      ? '$art: „${e.text}" (aus einer Kursaktivität übernommen; Moodle berechnet danach die Wertung der Liste neu)'
                      : '$art: „${e.text}"';
                }(),
              _ => throw MoodleFehler(
                  'Unbekannte Aktion „${a['art']}". Möglich: neu, aendern, block_verschieben, ausblenden, einblenden, ${listenAktionen.keys.join(", ")}.'),
          });
          standVorschau = vorschau(standVorschau, a);
        }
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [kurs], loescht: [for (final id in geloescht) vorhanden(s.eintraege, id).text]),
            titel: 'Fortschrittsliste ändern?',
            punkte: punkte,
            vergleich: const [],
            knopf: 'Ändern',
            ab: blockAnzahl > 0 || aktionen.any((a) => a['art'] == 'ausblenden' || a['art'] == 'einblenden')
                ? Bestaetigungen.mittel
                : await fuellenAb(moodle, kurs, [cmid]));
      },
      aktionen: (s) => [
        for (final (i, a) in aktionen.indexed)
          listenaktion(s.eintraege, i, a),
      ],
      pruefen: (_) async {
        zuletzt = await eintraegeLesen(moodle, cmid);
        return Rueckprobe(abweichungen: [...offen.nonNulls]);
      },
      meldung: (_, wieGeplant) => 'Fortschrittsliste cmid $cmid ${wieGeplant ? 'geändert' : 'nicht wie geplant'}.',
      nachsatz: (_) => [
        ...zeilen,
        if (zuletzt case final l?) '\nJetzt:\n${listeFormatieren(l)}',
      ].join('\n'),
    ),
  );
  return ergebnis.text;
}
