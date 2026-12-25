import '../buch.dart';
import '../../freigabe.dart';
import '../moodle_zugang.dart';
import '../schreiben.dart';
import '../schreibdatensatz.dart';
import 'lesen.dart';

typedef _Loeschstand = ({List<Kapitel> kapitel, Kapitel ziel, List<Kapitel> mit});

Future<String> buchkapitelLoeschen(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required int kapitelId, required String titel}) async {
  Future<_Loeschstand> lesen() async {
    final kapitel = await buchVollstaendigeKapitel(moodle, cmid);
    final k = buchKapitel(kapitel, kapitelId);
    // Den Inhalt verborgener Kapitel zeigt nur die Ansichtsseite.
    Future<Kapitel> mitInhalt(Kapitel x) async {
      if (!x.verborgen) return x;
      final (seite, _) = await buchAnsicht(moodle, cmid, x.id);
      final box = seite.querySelector('#mod_book-chapter');
      if (box == null) throw MoodleFehler('Der Inhalt des verborgenen Kapitels „${x.titel}" ließ sich nicht lesen.');
      return x.mit(html: box.innerHtml);
    }

    final mit = [for (final x in buchUnterkapitelVon(kapitel, k)) await mitInhalt(x)];
    return (kapitel: kapitel, ziel: await mitInhalt(k), mit: mit);
  }

  List<Kapitel>? nachher;
  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Loeschstand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: titel, inMoodle: (s) => s.ziel.titel, was: 'Kapitel $kapitelId'),
      lesen: lesen,
      stand: (s) => {
        'kapitel': buchGliederung(s.kapitel),
        // Was verschwindet, samt Inhalt.
        for (final k in [s.ziel, ...s.mit]) 'inhalt:${k.id}': vergleichbaresHtml(k.html),
      },
      zielstand: (s) => {
        'kapitel': buchGliederung([for (final k in s.kapitel) if (k.id != kapitelId && !s.mit.any((m) => m.id == k.id)) k]),
      },
      anfrage: (s) async => FreigabeAnfrage(
          testziel: Testziel(cmids: [cmid], loescht: [s.ziel.titel, for (final x in s.mit) x.titel]),
        titel: 'Buchkapitel endgültig löschen?',
        punkte: [
          '${s.ziel.unterkapitel ? 'Unterkapitel' : 'Kapitel'} „${s.ziel.titel}" im Buch cmid $cmid',
          if (s.mit.isNotEmpty) 'Mit seinen Unterkapiteln: ${s.mit.map((x) => '„${x.titel}"').join(', ')}',
          'Mit Inhalt und Bildern; nicht über den Papierkorb zurückzuholen.',
        ],
        vergleich: const [],
        knopf: 'Löschen',
      ),
      aktionen: (s) => [
        Schreibaktion('Kapitel „${s.ziel.titel}" löschen', () async {
          final sk = await moodle.sesskey();
          return () =>
              buchAufrufen(moodle, '/mod/book/delete.php?id=$cmid&chapterid=$kapitelId&confirm=1&sesskey=$sk', 'Löschen');
        }),
      ],
      pruefen: (s) async {
        final liste = await buchVollstaendigeKapitel(moodle, cmid);
        nachher = liste;
        return Rueckprobe(abweichungen: [
          for (final k in [s.ziel, ...s.mit])
            if (liste.any((n) => n.id == k.id)) '„${k.titel}" (id ${k.id}) steht noch im Buch',
        ]);
      },
      meldung: (s, wieGeplant) => '${wieGeplant ? 'Gelöscht' : 'NICHT gelöscht'}: „${s.ziel.titel}"'
          '${s.mit.isEmpty ? '' : ' samt ${s.mit.length} Unterkapitel(n)'}.',
      nachsatz: (_) => nachher == null ? null : buchListe(nachher!),
    ),
  );
  return ergebnis.text;
}

// ---------------------------------------------------------------------------
// Umsortieren
// ---------------------------------------------------------------------------

/// Ein Schritt (move.php) als Aktion des Schreibvorgangs.
Schreibaktion buchSchritt(MoodleZugang moodle, int cmid, Kapitel k, bool hoch) => Schreibaktion(
      '„${k.titel}" (id ${k.id}) einen Schritt ${hoch ? 'nach oben' : 'nach unten'}',
      () async {
        final s = await moodle.sesskey();
        return () => buchAufrufen(
            moodle, '/mod/book/move.php?id=$cmid&chapterid=${k.id}&up=${hoch ? 1 : 0}&sesskey=$s', 'Verschieben');
      },
    );

/// [liste] nach einem Schritt von [id], so wie move.php ihn ausführt (Kopf der
/// Datei). Am Rand bleibt alles stehen.
List<Kapitel> buchNachSchritt(List<Kapitel> liste, int id, bool hoch) {
  final aus = [...liste];
  final i = aus.indexWhere((k) => k.id == id);
  // Das Ende des Blocks, der an [von] beginnt.
  int blockende(int von) {
    var j = von + 1;
    while (j < aus.length && aus[j].unterkapitel) {
      j++;
    }
    return j;
  }

  final k = aus[i];
  if (k.unterkapitel) {
    final ziel = hoch ? i - 1 : i + 1;
    if (ziel < 0 || ziel >= aus.length) return aus;
    aus
      ..removeAt(i)
      ..insert(ziel, k);
    final erstes = aus.first;
    if (erstes.unterkapitel) aus[0] = erstes.mit(unterkapitel: false);
    return buchErzwungen(aus);
  }
  final ende = blockende(i);
  if (hoch ? i == 0 : ende == aus.length) return aus;
  var davor = i - 1;
  while (davor > 0 && aus[davor].unterkapitel) {
    davor--;
  }
  final block = aus.sublist(i, ende);
  final ziel = hoch ? davor : blockende(ende) - block.length;
  return aus
    ..removeRange(i, ende)
    ..insertAll(ziel, block);
}

Kapitel? buchElternVon(List<Kapitel> liste, int index) {
  for (var x = index - 1; x >= 0; x--) {
    if (!liste[x].unterkapitel) return liste[x];
  }
  return null;
}

/// Hauptkapitel -> seine Unterkapitel (ids), zur Prüfung der Hierarchie.
Map<int, String> buchHierarchie(List<Kapitel> k) {
  final aus = <int, String>{};
  int? kopf;
  for (final x in k) {
    if (!x.unterkapitel) {
      kopf = x.id;
      aus[kopf] = '';
    } else if (kopf != null) {
      aus[kopf] = '${aus[kopf]},${x.id}';
    }
  }
  return aus;
}

typedef _Schiebestand = ({List<Kapitel> kapitel, Kapitel ziel});

Future<String> buchkapitelVerschieben(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid,
    required int kapitelId,
    required String titel,
    required bool hoch,
    int schritte = 1,
    bool elternwechselOk = false,
    bool zuHauptkapitelOk = false}) async {
  List<Kapitel> geplant(List<Kapitel> liste) {
    var aus = liste;
    for (var n = 0; n < schritte; n++) {
      aus = buchNachSchritt(aus, kapitelId, hoch);
    }
    return aus;
  }

  List<Kapitel>? nachher;
  var an = -1;
  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Schiebestand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: titel, inMoodle: (s) => s.ziel.titel, was: 'Kapitel $kapitelId'),
      lesen: () async {
        final kapitel = await buchVollstaendigeKapitel(moodle, cmid);
        return (kapitel: kapitel, ziel: buchKapitel(kapitel, kapitelId));
      },
      stand: (s) => {'kapitel': buchGliederung(s.kapitel)},
      zielstand: (s) => {'kapitel': buchGliederung(geplant(s.kapitel))},
      anfrage: (s) async {
        final k = s.ziel;
        if (schritte < 1 || schritte > s.kapitel.length) throw MoodleFehler('schritte: 1 bis ${s.kapitel.length}.');
        // Nur Unterkapitel können dabei die Hierarchie verlieren; Hauptkapitel
        // nehmen ihre Unterkapitel mit. Vorher durchrechnen, was die Schritte
        // bewirken würden.
        if (k.unterkapitel) {
          final i = s.kapitel.indexOf(k);
          final pos = (i + (hoch ? -schritte : schritte)).clamp(0, s.kapitel.length - 1);
          if (pos == 0 && !zuHauptkapitelOk) {
            throw MoodleFehler('Abgebrochen: Das Unterkapitel „${k.titel}" käme an die erste Stelle -- und Moodle '
                'macht daraus ohne Rückfrage ein Hauptkapitel. Wenn genau das gewollt ist: zu_hauptkapitel_ok.');
          }
          final sim = [...s.kapitel]
            ..removeAt(i)
            ..insert(pos, k);
          final alt = buchElternVon(s.kapitel, i), neu = buchElternVon(sim, pos);
          if (alt != null && neu != null && alt.id != neu.id && !elternwechselOk) {
            throw MoodleFehler('Abgebrochen: Das Unterkapitel „${k.titel}" wanderte damit von „${alt.titel}" unter '
                '„${neu.titel}". Moodle sagt dazu nichts. Wenn das gewollt ist: elternwechsel_ok.');
          }
        }
        return FreigabeAnfrage(
          testziel: Testziel(cmids: [cmid]),
          titel: 'Buchkapitel verschieben?',
          punkte: [
            for (final x in geplant(s.kapitel))
              if (x.verborgen && !buchKapitel(s.kapitel, x.id).verborgen)
                '„${x.titel}" wird dabei verborgen: Es steht dann unter einem verborgenen Kapitel.',
            '${k.unterkapitel ? 'Unterkapitel' : 'Kapitel'} „${k.titel}" im Buch cmid $cmid',
            '$schritte Schritt(e) ${hoch ? 'nach oben' : 'nach unten'}'
                '${k.unterkapitel ? '' : ' -- als Block mit seinen Unterkapiteln'}',
          ],
          vergleich: const [],
          knopf: 'Verschieben',
        );
      },
      aktionen: (s) => [for (var n = 0; n < schritte; n++) buchSchritt(moodle, cmid, s.ziel, hoch)],
      pruefen: (s) async {
        final liste = await buchVollstaendigeKapitel(moodle, cmid);
        nachher = liste;
        an = liste.indexWhere((x) => x.id == kapitelId);
        final soll = geplant(s.kapitel);
        return Rueckprobe(abweichungen: [
          if (buchGliederung(soll) == buchGliederung(s.kapitel))
            '„${s.ziel.titel}" steht schon ganz ${hoch ? 'oben' : 'unten'}, nichts zu bewegen'
          else if (buchGliederung(liste) != buchGliederung(soll))
            'Reihenfolge, Ebenen oder Sichtbarkeit sind nicht wie angekündigt (Stelle: erwartet '
                '${soll.indexWhere((x) => x.id == kapitelId) + 1}, ist ${an + 1})',
        ]);
      },
      meldung: (s, _) => '„${s.ziel.titel}" stand an Stelle ${s.kapitel.indexOf(s.ziel) + 1}, jetzt an ${an + 1}.',
      nachsatz: (_) => nachher == null ? null : buchListe(nachher!),
    ),
  );
  return ergebnis.text;
}
