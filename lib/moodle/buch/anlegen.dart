import 'dart:io';
import 'lesen.dart';
import '../../freigabe.dart';
import '../formular.dart';
import '../elemente.dart';
import '../formular_lesen.dart';
import '../schutzdienst_uebergabe.dart';
import '../kurs.dart';
import '../moodle_zugang.dart';
import '../schreiben.dart';
import '../schreibdatensatz.dart';
import '../formular_transport.dart';

typedef _Anlegestand = ({List<Kapitel> kapitel, int pagenum, int? kurs, String name, KursAktivitaet? buch, bool verdeckt});

Future<String> buchkapitelAnlegen(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid,
    required String titel,
    required String arbeitsordner,
    int? nachKapitelId,
    bool unterkapitel = false,
    String? ordner}) async {
  final quelle = ordner == null ? null : imArbeitsordner(ordner, arbeitsordner);
  final inhalt = await quelleLesen(quelle, kopf: elementKopfFuer(moodle));
  final art = unterkapitel ? 'Unterkapitel' : 'Kapitel';

  Future<_Anlegestand> lesen() async {
    final kapitel = await buchVollstaendigeKapitel(moodle, cmid);
    // pagenum ist die Stelle, HINTER der eingefügt wird; 0 = an den Anfang.
    var pagenum = kapitel.length;
    if (nachKapitelId != null) pagenum = kapitel.indexOf(buchKapitel(kapitel, nachKapitelId)) + 1;
    if (unterkapitel && pagenum == 0) {
      throw MoodleFehler('Das erste Kapitel eines Buchs kann kein Unterkapitel sein.');
    }
    final f = await formularHolen(moodle, '/mod/book/edit.php?cmid=$cmid&pagenum=$pagenum');
    final kurs = f.kurs;
    final struktur = kurs == null ? null : await kursLesen(moodle, kurs);
    final buch = struktur?.nachCmid[cmid];
    return (
      kapitel: kapitel,
      pagenum: pagenum,
      kurs: kurs,
      name: buch?.name ?? f.name,
      buch: buch,
      verdeckt: buch != null && struktur!.verdeckt(buch),
    );
  }

  // Was beim Senden entsteht und die Rückleseprobe braucht.
  late _Anlegestand ausgang;
  late (Map<String, String>, List<Gesetzt>, Map<String, Map<String, String>>) geschrieben;
  SchutzPruefung? angehalten;
  int? angelegteId;

  // Ein Unterkapitel unter einem verborgenen Kapitel verbirgt Moodle selbst.
  bool wirdVerborgen(_Anlegestand s) =>
      unterkapitel && s.kapitel.take(s.pagenum).where((k) => !k.unterkapitel).lastOrNull?.verborgen == true;
  Kapitel? neu;
  var stelle = -1;
  var gleich = '';
  String? gelesenNach;
  List<Kapitel>? nachher;

  Future<Formular> fuellen(Map<String, String> felder) async {
    final f = await formularHolen(moodle, '/mod/book/edit.php?cmid=$cmid&pagenum=${ausgang.pagenum}');
    geschrieben = await formularFuellen(moodle, f,
        felder: felder, dateien: inhalt.dateien, bereiche: inhalt.bereiche, name: titel, was: 'einem Buchkapitel');
    // Ob Unterkapitel, entscheidet das Feld subchapter -- nicht die Adresse.
    f.felder
      ..removeWhere((x) => x.key == 'subchapter')
      ..add(MapEntry('subchapter', unterkapitel ? '1' : '0'));
    return f;
  }

  // Bei abgelaufener Sitzung einmal von vorn: frisches Formular, neuer
  // Entwurfsbereich, neuer sesskey (E7).
  Future<Formular> fuellenMitNeuanmeldung(Map<String, String> felder) async {
    try {
      return await fuellen(felder);
    } on SitzungAbgelaufen {
      return await fuellen(felder);
    }
  }

  // Hält der Schutzdienst das Anlegen an, mit Platzhalter anlegen und den
  // Inhalt danach übergeben (inhaltUebergeben, schutzdienst_uebergabe.dart).
  Future<Formular> vorbereiten() async {
    try {
      return await fuellenMitNeuanmeldung(inhalt.felder);
    } on SchutzPruefung catch (x) {
      angehalten = x;
      return fuellenMitNeuanmeldung(platzhalterFelder(inhalt.felder));
    }
  }

  // Nach einer Antwort, die belegt, dass Moodle nichts bekommen hat, ein
  // zweites Absenden. Scheitert schon sein Vorbereiten, gilt die erste Antwort:
  // Gespeichert ist nichts, also darf daraus keine Sperre werden.
  Future<Formular> neuVorbereiten(MoodleFehler erste, Map<String, String> felder) async {
    try {
      return await fuellen(felder);
    } on SchutzPruefung {
      rethrow;
    } catch (_) {
      throw erste;
    }
  }

  Future<void> senden(Formular f) async {
    var erneutAngemeldet = false;
    MoodleFehler? vorher;
    while (true) {
      try {
        if (vorher != null) {
          final felder = angehalten == null ? inhalt.felder : platzhalterFelder(inhalt.felder);
          f = await neuVorbereiten(vorher, felder);
        }
        final antwort = await absenden(moodle, f, knoepfe: const ['submitbutton'], pruefformular: buchBuchformular);
        final ziel = moodle.umleitungsziel(antwort);
        final query = ziel?.queryParametersAll;
        final id = int.tryParse(query?['chapterid']?.singleOrNull ?? '');
        // Nur das Ziel des angenommenen POST belegt, welches Kapitel dieser
        // Aufruf angelegt hat. Zeitgleich kann jemand ein anderes anlegen.
        if ((antwort.status != HttpStatus.found && antwort.status != HttpStatus.seeOther) ||
            ziel?.path != '/mod/book/view.php' ||
            query?['id']?.singleOrNull != '$cmid' ||
            id == null ||
            id <= 0 ||
            ausgang.kapitel.any((k) => k.id == id)) {
          throw MoodleFehler('Moodle hat nach dem Speichern kein neues Kapitel dieses Buchs als Ziel angegeben.');
        }
        angelegteId = id;
        return;
      } on SitzungAbgelaufen catch (x) {
        if (erneutAngemeldet) rethrow;
        erneutAngemeldet = true;
        vorher = x;
      } on SchutzPruefung catch (x) {
        if (angehalten != null) rethrow;
        angehalten = x;
        vorher = x;
      }
    }
  }

  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Anlegestand>(
      ziel: Formularziel.inhalt(cmid),
      name: const OhneNamenspruefung('das Kapitel entsteht erst'),
      lesen: lesen,
      stand: (s) => {
        'kapitel': buchGliederung(s.kapitel),
        'buch': s.name,
        'sichtbarkeit': '${s.buch?.sichtbarkeit.name}|${s.verdeckt}',
      },
      zielstand: (s) => {
        'neu': '$titel\n${s.pagenum}\n$unterkapitel',
        for (final e in inhalt.felder.entries) 'text:${e.key}': e.value,
      },
      anfrage: (s) async {
        // Ein neues Kapitel in einem Buch, das Lernende sehen, ist sofort
        // sichtbar: Dann fragt die App ab „mittel", sonst erst bei „alle".
        final buch = s.buch;
        final verborgen = wirdVerborgen(s);
        final sofort = !verborgen && buch != null && !s.verdeckt;
        final wo = 'Buch „${s.name}" (cmid $cmid'
            '${s.kurs == null ? '' : ', ${await kursBezeichnung(moodle, s.kurs!)}'})';
        return FreigabeAnfrage(
          testziel: Testziel(cmids: [cmid]),
          titel: sofort ? 'Kapitel in sichtbarem Buch anlegen?' : 'Buchkapitel anlegen?',
          punkte: [
            '$art „$titel" im $wo',
            verborgen
                ? 'Es steht unter einem verborgenen Kapitel und ist deshalb selbst verborgen.'
                : sofort
                ? 'Das Buch ist für Lernende ${buch.sichtbarkeit.text} -- das Kapitel erscheint SOFORT.'
                : buch == null
                    ? 'Ob das Buch für Lernende sichtbar ist, ließ sich nicht ermitteln.'
                    : buch.sichtbar
                        ? 'Das Buch liegt in einem verborgenen Abschnitt und erscheint mit ihm.'
                        : 'Das Buch ist für Lernende verborgen -- das Kapitel sieht niemand außer der Lehrkraft.',
          ],
          vergleich: const [],
          knopf: 'Anlegen',
          ohneEntscheidung: 'wird nichts angelegt',
          ab: sofort ? Bestaetigungen.mittel : Bestaetigungen.alle,
        );
      },
      aktionen: (s) {
        ausgang = s;
        return [
          Schreibaktion('$art „$titel" anlegen', () async {
            final f = await vorbereiten();
            return () => senden(f);
          }),
        ];
      },
      pruefen: (s) async {
        final liste = await buchVollstaendigeKapitel(moodle, cmid);
        nachher = liste;
        if (angelegteId == null) {
          return const Rueckprobe(abweichungen: ['Moodle hat kein neu angelegtes Kapitel bestätigt']);
        }
        final k = liste.where((k) => k.id == angelegteId).firstOrNull;
        if (k == null) {
          return Rueckprobe(abweichungen: ['Das neue Kapitel (id $angelegteId) steht nicht im Buch']);
        }
        neu = k;
        final g = await formularLesen(moodle, Formularziel.buchkapitel(cmid, k.id), arbeitsordner);
        final probe = await zuruecklesen(g,
            felder: geschrieben.$1,
            dateien: inhalt.dateien,
            bereiche: inhalt.bereiche,
            einstellungen: geschrieben.$2,
            name: titel);
        stelle = liste.indexWhere((x) => x.id == k.id);
        probe.pruefe(stelle == s.pagenum, 'Position (erwartet ${s.pagenum + 1}, ist ${stelle + 1})');
        probe.pruefe(k.unterkapitel == unterkapitel, 'Ebene (${k.unterkapitel ? "Unterkapitel" : "Kapitel"})');
        probe.pruefe(k.verborgen == wirdVerborgen(s), 'Sichtbarkeit (${k.verborgen ? "verborgen" : "sichtbar"})');
        gleich = '${probe.gleich} von ${probe.gesamt} Prüfungen gleich.';
        gelesenNach = g.ordner;
        return Rueckprobe(abweichungen: probe.abweichend);
      },
      meldung: (_, _) => neu == null
          ? 'NICHT eindeutig angelegt: $art „$titel" im Buch cmid $cmid.'
          : 'Angelegt: $art „${neu!.titel}" (id ${neu!.id}) im Buch cmid $cmid, an Stelle ${stelle + 1}. $gleich',
      nachsatz: (_) => [
        if (nachher != null) buchListe(nachher!),
        if (gelesenNach != null) 'Zurückgelesen nach: $gelesenNach',
      ].join('\n'),
    ),
  );
  final k = neu;
  if (angehalten == null) return ergebnis.text;
  if (ergebnis.sperrhinweis != null) {
    return '${ergebnis.text}\nMIT PLATZHALTER: Der Schutzdienst vor Moodle hat das Anlegen mit diesem Inhalt '
        'angehalten; versucht wurde es mit „Inhalt folgt.".';
  }
  if (k == null) return ergebnis.text;
  return inhaltUebergeben(moodle, freigaben,
      ziel: Formularziel.buchkapitel(cmid, k.id),
      felder: inhalt.felder,
      arbeitsordner: arbeitsordner,
      fehler: angehalten!,
      angelegt: ergebnis.text);
}
