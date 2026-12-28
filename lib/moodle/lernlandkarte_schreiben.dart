part of 'lernlandkarte.dart';

/// Der gelesene Stand einer Lernlandkarte, in der Form, die der
/// [Schreibvorgang] von [lernlandkarteVerknuepfungenSetzen] braucht.
class _KartenStand {
  _KartenStand({
    required this.formular,
    required this.kurs,
    required this.original,
    required this.daten,
    required this.lesestand,
    required this.hintergrundVorher,
    required this.written,
    required this.struktur,
    required this.karte,
    required this.kursText,
  });

  final Formular formular;
  final int kurs;

  /// Der placestore, wie Moodle ihn zeigt.
  final String original;
  final Map<String, dynamic> daten;
  final FormularGelesen lesestand;

  /// Gleich beim Lesen gebildet: das spätere Lesen schreibt in denselben Ordner.
  final String? hintergrundVorher;

  /// The read state as aendern_status compares it, taken at the same time.
  final Map<String, String> written;
  final KursStruktur struktur;
  final KursAktivitaet karte;
  final String kursText;

  /// Der geplante placestore; entsteht beim Bauen der Aktion.
  String? neuerStore;

  /// Die Einzelurteile der Rückleseprobe für die Antwort.
  String pruefungen = '';
}

/// Ändert ausschließlich die angegebenen Ortsziele und erhält den übrigen
/// placestore-Stand unverändert. Läuft als [schreibvorgang] (A3, E37).
///
/// Die Antwort nennt `verified: true` nur, wenn die Rückleseprobe nichts
/// Abweichendes fand; eine Ablehnung der Freigabe gibt [nichtAusgefuehrt] zurück.
Future<String> lernlandkarteVerknuepfungenSetzen(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required String arbeitsordner,
  required int cmid,
  required String name,
  required List<Map<String, Object?>> zuordnungen,
  void Function()? pruefeBindung,
  Future<void> Function()? pruefeZielInhalte,
  bool checkTargetContent = false,
  String? begruendung,
}) async {
  if (zuordnungen.isEmpty) {
    throw MoodleFehler('Mindestens eine Ortszuordnung angeben.');
  }
  final ziel = Formularziel.aktivitaet(cmid);
  // Die Inhaltsstände der Ziele, wie die Lehrkraft sie vor der Freigabe sah.
  final zielInhalte = <int, String>{};

  int? zielVon(Map<String, Object?> a) {
    final z = (a['ziel'] as num?)?.toInt();
    return z == 0 ? null : z;
  }

  int? aktuellVon(Map<String, Object?> a) {
    final z = (a['aktuell'] as num?)?.toInt();
    return z == 0 ? null : z;
  }

  /// Alle Aktivitäten, auf die sich die Entscheidung stützt: bisherige und neue Ziele.
  Set<int> beteiligte() => {
    for (final a in zuordnungen) ...[
      if (aktuellVon(a) != null) aktuellVon(a)!,
      if (zielVon(a) != null) zielVon(a)!,
    ],
  };

  String aktivitaetsStand(_KartenStand s, int id) {
    final a = s.struktur.nachCmid[id];
    return a == null ? 'fehlt' : '${a.name}|${a.modul}|${a.abschnittId}';
  }

  String neuerStore(_KartenStand s) {
    // Tiefe Kopie: der gelesene Stand bleibt der, den Moodle zeigte.
    final store = jsonDecode(jsonEncode(s.daten)) as Map<String, dynamic>;
    final places = (store['places'] as List).whereType<Map>().toList();
    for (final a in zuordnungen) {
      final place = places.singleWhere((o) => o['id'] == a['ort']);
      final neu = zielVon(a);
      if (neu == null) {
        place.remove('linkedActivity');
      } else {
        place['linkedActivity'] = neu;
      }
    }
    return jsonEncode(store);
  }

  final ergebnis = await schreibvorgang<_KartenStand>(
    moodle,
    freigaben,
    Schreibauftrag<_KartenStand>(
      ziel: ziel,
      ordnerSperrpfad: ordnerSchluessel(ziel, arbeitsordner),
      name: NameGeprueft<_KartenStand>(
        genannt: name,
        inMoodle: (s) => s.formular.name,
        was: 'Lernlandkarte',
      ),
      lesen: () async {
        pruefeBindung?.call();
        final vorher = await formularHolen(moodle, ziel.adresse);
        if (vorher.modul != 'learningmap') {
          throw MoodleFehler('Die Aktivität ist keine Lernlandkarte.');
        }
        final kurs = vorher.kurs;
        if (kurs == null) {
          throw MoodleFehler(
            'Das Formular nennt keinen Kurs; nichts geändert.',
          );
        }
        final raw = wertIn(vorher.felder, 'placestore');
        if (raw == null) {
          throw MoodleFehler(
            'Das Lernlandkarten-Formular enthält kein placestore-Feld.',
          );
        }
        final karte = lernlandkarteLesen(vorher.form);
        if (karte == null) {
          throw MoodleFehler(
            'Das Lernlandkarten-Formular enthält keine lesbaren Kartendaten; nichts geändert.',
          );
        }
        final lesestand = await formularLesenOhneSperre(moodle, ziel, arbeitsordner);
        final hintergrundVorher = _hintergrundHashes(lesestand);
        final written = schreibStand(p.join(lesestand.ordner, '.stand'));
        final struktur = await kursLesen(moodle, kurs);
        final aktivitaet = struktur.nachCmid[cmid];
        if (aktivitaet == null ||
            aktivitaet.modul != 'learningmap' ||
            aktivitaet.name != vorher.name) {
          throw MoodleFehler(
            'Die Lernlandkarte stimmt nicht mehr mit der Kursübersicht überein; nichts geändert.',
          );
        }
        return _KartenStand(
          formular: vorher,
          kurs: kurs,
          original: raw,
          daten: karte['placestore'] as Map<String, dynamic>,
          lesestand: lesestand,
          hintergrundVorher: hintergrundVorher,
          written: written,
          struktur: struktur,
          karte: aktivitaet,
          kursText: await kursBezeichnung(moodle, kurs),
        );
      },
      fertigePruefsummen: true,
      // Alles, worauf sich die Freigabe bezieht: weicht es nach der Freigabe ab,
      // wird nichts geschrieben.
      stand: (s) => {
        for (final e in {
          'modul': '${s.formular.modul}',
          'name': s.formular.name,
          'kurs': '${s.kurs}',
          'kursText': s.kursText,
          'karte': '${s.karte.modul}|${s.karte.name}|${s.karte.abschnittId}',
          'placestore': s.original,
          'felder': _formularFelderStand(s.formular),
          for (final id in beteiligte()..removeWhere((x) => x == cmid))
            'aktivitaet $id': aktivitaetsStand(s, id),
        }.entries)
          e.key: schreibPruefsumme(e.value),
      },
      ausgangsstand: (s) => s.written,
      zielstand: (s) => _mapTarget(s.written, wertIn(s.formular.felder, 'svgcode') ?? '', s.neuerStore ?? neuerStore(s)),
      anfrage: (s) async {
        final orte = (s.daten['places'] as List).whereType<Map>().toList();
        final ids = orte.map((o) => '${o['id'] ?? ''}').toList();
        final gesehen = <String>{};
        for (final a in zuordnungen) {
          final ort = '${a['ort'] ?? ''}';
          if (ort.isEmpty ||
              !gesehen.add(ort) ||
              ids.where((id) => id == ort).length != 1) {
            throw MoodleFehler(
              'Ort „$ort" fehlt oder kommt mehrfach vor; nichts geändert.',
            );
          }
          final place = orte.singleWhere((o) => o['id'] == ort);
          if (ortsziel(place['linkedActivity']) != aktuellVon(a)) {
            throw MoodleFehler(
              'Die Verknüpfung von Ort „$ort" ist seit dem Lesen anders. '
              'Lernlandkarte neu lesen und die Entscheidung erneut prüfen.',
            );
          }
          final neu = zielVon(a);
          if (neu != null) {
            final aktivitaet = s.struktur.nachCmid[neu];
            if (aktivitaet?.modul == 'learningmap') {
              throw MoodleFehler('Ziel cm $neu ist eine Lernlandkarte; eine Lernlandkarte kann kein Ziel sein.');
            }
            if (aktivitaet == null) {
              throw MoodleFehler(
                'Ziel cm $neu ist keine vorhandene Aktivität in diesem Kurs.',
              );
            }
          }
        }
        String zielText(int? id) {
          if (id == null) return 'ohne Verknüpfung';
          final aktivitaet = s.struktur.nachCmid[id];
          return aktivitaet == null
              ? 'ungeklärtes Ziel cm $id'
              : '„${aktivitaet.name}" (cmid $id)';
        }

        if (checkTargetContent) {
          for (final a in zuordnungen) {
            final id = zielVon(a);
            if (id == null || zielInhalte.containsKey(id)) continue;
            final gelesen = await formularLesen(
              moodle,
              Formularziel.aktivitaet(id),
              arbeitsordner,
            );
            final inhalt = formularInhaltsstand(gelesen);
            if (inhalt == null || gelesen.kurs != s.kurs) {
              throw MoodleFehler(
                'Zielinhalt nicht vollständig im Kartenkurs lesbar. Nichts geändert.',
              );
            }
            zielInhalte[id] = inhalt;
          }
        }
        return FreigabeAnfrage(
          testziel: Testziel(cmids: [cmid]),
          titel: 'Lernlandkarte ändern?',
          ab: fuellenAbIn(s.struktur, moodle.selbstAngelegt, [cmid]),
          punkte: [
            'Lernlandkarte „${s.formular.name}" (cmid $cmid, ${s.kursText})',
            for (final a in zuordnungen)
              'Ort ${a['ort']}: ${zielText(aktuellVon(a))} → ${zielText(zielVon(a))}',
            if (begruendung != null)
              'Begründung der KI (Vorschlag): $begruendung',
            'SVG, Wege, Ortsdarstellung und andere Kartendaten bleiben erhalten.',
          ],
          vergleich: const [],
        );
      },
      aktionen: (s) {
        s.neuerStore = neuerStore(s);
        return [
          Schreibaktion(
            'Lernlandkarte „${s.formular.name}" (cmid $cmid): Ortsziele speichern',
            () async {
              pruefeBindung?.call();
              await pruefeZielInhalte?.call();
              for (final e in zielInhalte.entries) {
                final gelesen = await formularLesen(
                  moodle,
                  Formularziel.aktivitaet(e.key),
                  arbeitsordner,
                );
                if (gelesen.kurs != s.kurs ||
                    formularInhaltsstand(gelesen) != e.value) {
                  throw MoodleFehler(
                    'Der Zielinhalt hat sich seit der Entscheidungsvorlage geändert. Nichts zugeordnet; neu lesen und entscheiden.',
                  );
                }
              }
              setze(s.formular.felder, 'placestore', s.neuerStore!);
              // Vor dem Senden: Scheitert die Bindung später, hat Moodle nichts gesehen.
              pruefeBindung?.call();
              return () async {
                await absenden(moodle, s.formular, aendert: const {'placestore'});
              };
            },
          ),
        ];
      },
      pruefen: (s) async {
        pruefeBindung?.call();
        final rueckForm = await formularHolen(moodle, ziel.adresse);
        final gelesen = await formularLesenOhneSperre(moodle, ziel, arbeitsordner);
        final rueck = gelesen.lernlandkarte?['placestore'];
        final erwarteteOrtsbeschriftungen = <String, String>{};
        var beschriftungenBekannt = true;
        for (final a in zuordnungen) {
          final z = zielVon(a);
          // An unlinked place keeps its old label in the plugin, so it has to
          // be unchanged like every other place without a new target.
          if (z == null) continue;
          final aktivitaet = s.struktur.nachCmid[z];
          if (aktivitaet == null) {
            beschriftungenBekannt = false;
          } else {
            erwarteteOrtsbeschriftungen['${a['ort']}'] = aktivitaet.name;
          }
        }
        final svgGleich =
            beschriftungenBekannt &&
            _gleicheSvgMitNeubeschriftungen(
              s.lesestand.lernlandkarte?['svgcode'],
              gelesen.lernlandkarte?['svgcode'],
              erwarteteOrtsbeschriftungen,
              targets: {for (final id in s.daten['targetplaces'] as List) '$id'},
            );
        final speicherOk =
            const JsonEncoder().convert(rueck) ==
            const JsonEncoder().convert(jsonDecode(s.neuerStore!));
        final nameOk =
            gelesen.name == s.formular.name && gelesen.kurs == s.kurs;
        final felderOk = _gleicheFormularFelder(
          s.formular,
          rueckForm,
          nachSpeichern: true,
        );
        final hintergrundOk = _gleicheHintergrund(s.hintergrundVorher, gelesen);
        final textfelderOk = _gleicheFelder(s.lesestand, gelesen);
        final einstellungenOk = _gleicheEinstellungen(
          s.lesestand,
          gelesen,
          beschriftungenNeu: true,
        );
        // Jede Teilprüfung einzeln, damit ein verified: false zu erklären ist.
        final teile = <(String, bool)>[
          ('Verknüpfungen der Karte', speicherOk),
          ('Kartenzeichnung (SVG)', svgGleich),
          ('Name und Kurs', nameOk),
          (
            felderOk
                ? 'Formularfelder'
                : 'Formularfelder ${abweichungsText(s.formular.form, uebrigeFelderAbweichung(formularFelder(s.formular.form), rueckForm.felder, aendert: const {'placestore'}, bereiche: rueckForm.bereiche.keys.toSet()))}'
                    .trim(),
            felderOk
          ),
          ('Hintergrundbild', hintergrundOk),
          ('Textfelder', textfelderOk),
          ('Einstellungen', einstellungenOk),
        ];
        s.pruefungen = [
          for (final (bezeichnung, ok) in teile)
            '$bezeichnung ${ok ? 'ok' : 'abweichend'}'
                '${bezeichnung == 'Kartenzeichnung (SVG)' && !beschriftungenBekannt ? ' (Beschriftung eines Ziels nicht bekannt, nicht geprüft)' : ''}',
        ].join('; ');
        return Rueckprobe(
          abweichungen: [
            for (final (bezeichnung, ok) in teile)
              if (!ok) bezeichnung,
          ],
        );
      },
      meldung: (s, wieGeplant) =>
          'Lernlandkarte „${s.formular.name}" zurückgelesen; Ortszuordnungen',
      nachsatz: (s) =>
          'Rückleseprüfung: ${s.pruefungen}. '
          'Das gilt nur für die beauftragten Orte; ungelöste andere Ziele und der Übertragungsbericht bleiben offen.',
    ),
  );
  return ergebnis.text;
}
