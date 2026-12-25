import 'lesen.dart';
import 'umordnen.dart';
import '../../freigabe.dart';
import '../moodle_zugang.dart';
import '../schreiben.dart';
import '../schreibdatensatz.dart';

List<int> _koepfe(List<Kapitel> k) => [for (final x in k) if (!x.unterkapitel) x.id];

/// Die Schritte nach oben, die aus [koepfe] die [reihenfolge] machen, als
/// Kapitel-ids in der Reihenfolge des Sendens.
List<int> _ordnungsschritte(List<int> koepfe, List<int> reihenfolge) {
  final ist = [...koepfe];
  final aus = <int>[];
  for (var ziel = 0; ziel < reihenfolge.length; ziel++) {
    final id = reihenfolge[ziel];
    for (var jetzt = ist.indexOf(id); jetzt > ziel; jetzt--) {
      ist
        ..removeAt(jetzt)
        ..insert(jetzt - 1, id);
      aus.add(id);
    }
  }
  return aus;
}

Future<String> buchOrdnen(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required List<int> reihenfolge}) async {
  void reihenfolgePruefen(List<Kapitel> kapitel) {
    final koepfe = _koepfe(kapitel);
    final fehlt = koepfe.where((id) => !reihenfolge.contains(id)).toList();
    final fremd = reihenfolge.where((id) => !koepfe.contains(id)).toList();
    if (fehlt.isNotEmpty || fremd.isNotEmpty || reihenfolge.length != koepfe.length) {
      throw MoodleFehler('Die Reihenfolge muss genau die HAUPTkapitel enthalten, jedes einmal. '
          '${fehlt.isEmpty ? '' : 'Es fehlt: ${fehlt.join(", ")}. '}'
          '${fremd.isEmpty ? '' : 'Unbekannt oder Unterkapitel: ${fremd.join(", ")}. '}'
          'Unterkapitel wandern mit ihrem Hauptkapitel.\n${buchListe(kapitel)}');
    }
  }

  // Ist nichts zu tun, gibt es weder Freigabe noch Schreibvorgang.
  final jetzt = await buchVollstaendigeKapitel(moodle, cmid);
  reihenfolgePruefen(jetzt);
  if (_koepfe(jetzt).join(',') == reihenfolge.join(',')) return 'Die Reihenfolge stimmt schon -- nichts geändert.';

  List<Kapitel> geplant(List<Kapitel> liste) {
    var aus = liste;
    for (final id in _ordnungsschritte(_koepfe(liste), reihenfolge)) {
      aus = buchNachSchritt(aus, id, true);
    }
    return aus;
  }

  List<Kapitel>? nachher;
  var befund = '';
  var anzahl = 0;
  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<List<Kapitel>>(
      ziel: Formularziel.inhalt(cmid),
      name: const OhneNamenspruefung('der Auftrag nennt nur Nummern, die Freigabe zeigt die Titel'),
      lesen: () => buchVollstaendigeKapitel(moodle, cmid),
      stand: (s) => {'kapitel': buchGliederung(s)},
      zielstand: (s) => {'kapitel': buchGliederung(geplant(s))},
      anfrage: (s) async {
        reihenfolgePruefen(s);
        if (_koepfe(s).join(',') == reihenfolge.join(',')) {
          throw MoodleFehler('Die Reihenfolge stimmt inzwischen schon -- nichts geändert.');
        }
        final titel = {for (final k in s) k.id: k.titel};
        return FreigabeAnfrage(
          testziel: Testziel(cmids: [cmid]),
          titel: 'Buch neu ordnen?',
          punkte: [
            'Buch cmid $cmid, Hauptkapitel mit ihren Unterkapiteln',
            'vorher: ${_koepfe(s).map((id) => titel[id]).join(' · ')}',
            'nachher: ${reihenfolge.map((id) => titel[id]).join(' · ')}',
          ],
          vergleich: const [],
          knopf: 'Neu ordnen',
        );
      },
      aktionen: (s) {
        final schritte = _ordnungsschritte(_koepfe(s), reihenfolge);
        anzahl = schritte.length;
        return [for (final id in schritte) buchSchritt(moodle, cmid, buchKapitel(s, id), true)];
      },
      pruefen: (s) async {
        final liste = await buchVollstaendigeKapitel(moodle, cmid);
        nachher = liste;
        final reihenfolgeOk = _koepfe(liste).join(',') == reihenfolge.join(',');
        final alt = buchHierarchie(s), neu = buchHierarchie(liste);
        final hierarchieOk = _koepfe(s).every((id) => alt[id] == neu[id]);
        final verborgen = {for (final k in s) if (k.verborgen) k.id};
        final sichtbarkeitOk = liste.every((k) => k.verborgen == verborgen.contains(k.id));
        befund = 'Reihenfolge stimmt: $reihenfolgeOk; an jedem Hauptkapitel hängt noch dasselbe: $hierarchieOk.';
        return Rueckprobe(abweichungen: [
          if (!reihenfolgeOk) 'Die Hauptkapitel stehen nicht in der gewünschten Reihenfolge',
          if (!hierarchieOk) 'An mindestens einem Hauptkapitel hängen andere Unterkapitel',
          if (!sichtbarkeitOk) 'An mindestens einem Kapitel hat sich die Sichtbarkeit geändert',
        ]);
      },
      meldung: (_, wieGeplant) =>
          '${wieGeplant ? 'Neu geordnet in $anzahl Schritt(en).' : 'Nicht wie geplant geordnet.'} $befund',
      nachsatz: (_) => nachher == null ? null : buchListe(nachher!),
    ),
  );
  return ergebnis.text;
}

// ---------------------------------------------------------------------------
// buchkapitel_sichtbarkeit_setzen
// ---------------------------------------------------------------------------

typedef _Sichtstand = ({List<Kapitel> kapitel, Kapitel ziel, List<Kapitel> mit});

Future<String> buchkapitelSichtbarkeitSetzen(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required int kapitelId, required String titel, required bool sichtbar}) async {
  final zustand = sichtbar ? 'sichtbar' : 'verborgen';
  String schon(Kapitel k) => 'Kapitel „${k.titel}" ist schon $zustand -- nichts geändert.';

  Future<_Sichtstand> lesen() async {
    final kapitel = await buchVollstaendigeKapitel(moodle, cmid, bekannt: kapitelId);
    final k = buchKapitel(kapitel, kapitelId);
    return (kapitel: kapitel, ziel: k, mit: buchUnterkapitelVon(kapitel, k));
  }

  /// Moodle hält ein Unterkapitel unter einem verborgenen Kapitel verborgen.
  void moeglich(_Sichtstand s) {
    if (!sichtbar || !s.ziel.unterkapitel) return;
    final eltern = buchElternVon(s.kapitel, s.kapitel.indexOf(s.ziel));
    if (eltern != null && eltern.verborgen) {
      throw MoodleFehler('Abgebrochen: „${s.ziel.titel}" steht unter dem verborgenen Kapitel „${eltern.titel}" '
          '(id ${eltern.id}) und bleibt in Moodle verborgen, solange das so ist. Zuerst das Kapitel zeigen.');
    }
  }

  // Ist nichts zu tun, gibt es weder Freigabe noch Schreibvorgang.
  final jetzt = await lesen();
  if (jetzt.ziel.titel == titel) {
    if (jetzt.ziel.verborgen != sichtbar) return schon(jetzt.ziel);
    moeglich(jetzt);
  }

  /// Die Unterkapitel, die nach dem Zeigen wieder verborgen werden; null, wenn
  /// die App nicht weiß, welche einzeln verborgen waren.
  Set<int>? gemerkt() => moodle.unterkapitelVorherVerborgen[kapitelId];
  Set<int> wieder(_Sichtstand s) =>
      {for (final k in s.mit) if (sichtbar && gemerkt()?.contains(k.id) == true) k.id};

  List<Kapitel> geplant(_Sichtstand s) {
    final mit = {for (final k in s.mit) k.id};
    final erneut = wieder(s);
    return [
      for (final k in s.kapitel)
        if (k.id == kapitelId)
          k.mit(verborgen: !sichtbar)
        else if (mit.contains(k.id))
          k.mit(verborgen: !sichtbar || erneut.contains(k.id))
        else
          k
    ];
  }

  Schreibaktion umschalten(Kapitel k, {bool? nurWennSichtbar}) => Schreibaktion(
        '„${k.titel}" (id ${k.id}) ${nurWennSichtbar == true || !sichtbar ? 'verbergen' : 'zeigen'}',
        () async {
          // show.php schaltet nur um: Vor dem erneuten Verbergen frisch lesen.
          if (nurWennSichtbar == true && buchKapitel(await kapitelLesen(moodle, cmid), k.id).verborgen) {
            return () async {};
          }
          final sk = await moodle.sesskey();
          return () => buchAufrufen(moodle, '/mod/book/show.php?id=$cmid&chapterid=${k.id}&sesskey=$sk',
              'Umschalten der Sichtbarkeit');
        },
      );

  String namen(Iterable<Kapitel> k) => k.map((x) => '„${x.titel}"').join(', ');

  List<Kapitel>? nachher;
  Set<int>? vorherVerborgen;
  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Sichtstand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: titel, inMoodle: (s) => s.ziel.titel, was: 'Kapitel $kapitelId'),
      lesen: lesen,
      stand: (s) => {
        'kapitel': buchGliederung(s.kapitel),
        'gemerkt': '${(wieder(s).toList()..sort())} ${gemerkt() != null}',
      },
      zielstand: (s) => {'kapitel': buchGliederung(geplant(s))},
      anfrage: (s) async {
        if (s.ziel.verborgen != sichtbar) throw MoodleFehler(schon(s.ziel));
        moeglich(s);
        final erneut = wieder(s);
        return FreigabeAnfrage(
          testziel: Testziel(cmids: [cmid]),
          titel: sichtbar ? 'Buchkapitel sichtbar machen?' : 'Buchkapitel verbergen?',
          punkte: [
            '${s.ziel.unterkapitel ? 'Unterkapitel' : 'Kapitel'} „${s.ziel.titel}" im Buch cmid $cmid '
                '${sichtbar ? 'für Lernende sichtbar machen' : 'vor Lernenden verbergen'}',
            if (s.mit.isNotEmpty && !sichtbar)
              'Mit seinen Unterkapiteln: ${namen(s.mit)}',
            if (s.mit.isNotEmpty && sichtbar) 'Moodle zeigt dabei alle seine Unterkapitel: ${namen(s.mit)}',
            if (erneut.isNotEmpty)
              'Vorher einzeln verborgen und danach wieder verborgen: ${namen(s.mit.where((k) => erneut.contains(k.id)))}',
            if (s.mit.isNotEmpty && sichtbar && gemerkt() == null)
              'Welche davon vorher einzeln verborgen waren, ist nicht bekannt (die App hat das Kapitel nicht '
                  'selbst verborgen): Alle werden sichtbar.',
          ],
          vergleich: const [],
          knopf: sichtbar ? 'Sichtbar machen' : 'Verbergen',
        );
      },
      aktionen: (s) {
        vorherVerborgen = {for (final k in s.mit) if (k.verborgen) k.id};
        final erneut = wieder(s);
        return [
          umschalten(s.ziel),
          for (final k in s.mit)
            if (erneut.contains(k.id)) umschalten(k, nurWennSichtbar: true),
        ];
      },
      pruefen: (s) async {
        final liste = await buchVollstaendigeKapitel(moodle, cmid, bekannt: kapitelId);
        nachher = liste;
        final soll = geplant(s);
        final ok = buchGliederung(liste) == buchGliederung(soll);
        // Gemerkt wird erst, was belegt verborgen ist.
        if (ok && !s.ziel.unterkapitel) {
          if (sichtbar) {
            moodle.unterkapitelVorherVerborgen.remove(kapitelId);
          } else if (vorherVerborgen case final Set<int> v) {
            moodle.unterkapitelVorherVerborgen[kapitelId] = v;
          }
        }
        return Rueckprobe(abweichungen: [
          if (!ok)
            for (final k in soll)
              if (liste.where((x) => x.id == k.id).firstOrNull?.verborgen != k.verborgen)
                '„${k.titel}" ist nicht ${k.verborgen ? 'verborgen' : 'sichtbar'}',
          if (!ok && buchGliederung([for (final k in liste) k.mit(verborgen: false)]) !=
              buchGliederung([for (final k in soll) k.mit(verborgen: false)]))
            'Reihenfolge, Ebenen oder Titel haben sich geändert',
        ]);
      },
      meldung: (s, wieGeplant) => '${wieGeplant ? '' : 'NICHT wie geplant: '}„${s.ziel.titel}" '
          '${sichtbar ? 'sichtbar gemacht' : 'verborgen'}'
          '${s.mit.isEmpty ? '' : ', mit ${s.mit.length} Unterkapitel(n)'}.',
      nachsatz: (_) => nachher == null ? null : buchListe(nachher!),
    ),
  );
  return ergebnis.text;
}
