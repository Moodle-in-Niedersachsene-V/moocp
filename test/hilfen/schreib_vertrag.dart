// Der gemeinsame Vertrag der Schreibwerkzeuge (#645, A3, E20, E37): dieselben
// Fälle für jedes Werkzeug. Ein neues Schreibwerkzeug meldet sich mit einem
// [Vertrag] in schreib_vertrag_mcp_test.dart an. Geprüft wird nur, was von
// außen zu sehen ist: Antwort, Freigabe, was Moodle erreicht, Sperren und
// Protokoll.
//
// Voraussetzungen an den Eintrag: Jede Aktion in [Vertrag.wege],
// [Vertrag.zwei] und [Vertrag.mehrfach] sendet genau eine schreibende Anfrage,
// sonst zählen die Fehlerschalter des Doppels falsch. Ausnahme: ein Weg, der
// anlegt und dann benennt (nur in [Vertrag.wege]; die Schalter treffen dann
// seinen ersten Schritt).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'moodle_doppel.dart';
import 'schreib_pruefstand.dart';

typedef Aktion = Map<String, Object?>;

/// Die Fälle des Vertrags. Passt einer zu einem Werkzeug nicht, steht er mit
/// Grund in [Vertrag.ohne] und wird als übersprungen gemeldet.
enum Fall {
  freigabeAbgelehnt,
  standGeaendert,
  abgelehnt403,
  unklar,
  teilausfall,
  erfolgOhneAenderung,
  mehrereAmSelbenObjekt,
}

/// Ein frisches Doppel samt dem, was nur das Werkzeug weiß.
typedef Aufbau = ({
  MoodleDoppel doppel,

  /// Ändert „von Hand", was die erste Aktion von [Vertrag.zwei] betrifft.
  void Function() vonHand,

  /// Prüft den Stand in Moodle nach allen Aktionen von [Vertrag.mehrfach].
  void Function() mehrfachStand,
});

class Vertrag {
  const Vertrag({
    required this.werkzeug,
    required this.cmid,
    required this.name,
    required this.aufbau,
    required this.wege,
    required this.zwei,
    required this.mehrfach,
    this.ohne = const {},
    this.auftrag,
    this.ab = Bestaetigungen.mittel,
  });

  final String werkzeug;
  final int cmid;
  final String name;
  final Aufbau Function() aufbau;

  /// Je Schreibweg (Dienst, Formular, Link …) eine Aktion.
  final Map<String, Aktion> wege;

  /// Zwei Aktionen an verschiedenen Objekten.
  final List<Aktion> zwei;

  /// Mehrere Aktionen am selben Objekt; ohne die letzte sähe Moodle anders aus.
  final List<Aktion> mehrfach;

  final Map<Fall, String> ohne;

  /// The arguments for the actions; by default `{cmid, name, aktionen}`.
  final Map<String, Object?> Function(List<Aktion> aktionen)? auftrag;
  /// The level of the approval for [zwei].
  final Bestaetigungen ab;
}

void pruefeVertrag(Vertrag v) {
  group(v.werkzeug, () {
    late Aufbau a;
    late SchreibPruefstand stand;
    MoodleDoppel doppel() => a.doppel;

    setUp(() async {
      a = v.aufbau();
      stand = await SchreibPruefstand.starten(a.doppel);
    });
    tearDown(() async {
      // A4: in keinem Fall gehören Kennwort oder sesskey ins Protokoll.
      final protokoll = stand.protokoll.eintraege.map((e) => e.text).join('\n');
      expect(protokoll, isNot(contains(MoodleDoppel.sesskey)));
      expect(protokoll, isNot(contains(MoodleDoppel.passwort)));
      await stand.stoppen();
    });

    Map<String, Object?> auftrag(List<Aktion> aktionen) =>
        v.auftrag?.call(aktionen) ?? {'cmid': v.cmid, 'name': v.name, 'aktionen': aktionen};

    /// A2: Auch eine Fehlermeldung zitiert weder sesskey noch Kennwort.
    void ohneGeheimnis(String antwort) {
      expect(antwort, isNot(contains(MoodleDoppel.sesskey)));
      expect(antwort, isNot(contains(MoodleDoppel.passwort)));
    }

    Future<String> senden(List<Aktion> aktionen, {void Function()? waehrenddessen}) async {
      final f = await stand.mitFreigabe(v.werkzeug, auftrag(aktionen), ja: true, waehrenddessen: () {
        expect(doppel().schreibversuche, isEmpty, reason: 'vor der Freigabe gesendet');
        waehrenddessen?.call();
      });
      ohneGeheimnis(f.antwort);
      return f.antwort;
    }

    void fall(Fall f, String titel, Future<void> Function() tu) =>
        test(titel, tu, skip: v.ohne[f] ?? false);

    /// Gesperrt heißt: Ein zweiter Auftrag fragt nicht und schreibt nicht.
    Future<void> erwarteSperre(List<Aktion> aktionen) async {
      expect(stand.sperren, hasLength(1));
      final bisher = doppel().schreibversuche.length;
      expect(await stand.ohneFreigabe(v.werkzeug, auftrag(aktionen)), contains('aendern_status'));
      expect(doppel().schreibversuche, hasLength(bisher));
    }

    /// Die Antwort sagt selbst, dass der Ausgang unklar ist und wie es weitergeht.
    void erwarteUnklar(String antwort) {
      expect(antwort, isNot(contains('verified: true')));
      expect(antwort, contains('unklar'));
      expect(antwort, contains('aendern_status'));
    }

    void filter(int ab, int status) => doppel()
      ..ablehnenAb = ab
      ..filterStatus = status;

    fall(Fall.freigabeAbgelehnt, 'Freigabe abgelehnt: nichts gesendet, nichts gesperrt', () async {
      final f = await stand.mitFreigabe(v.werkzeug, auftrag(v.zwei), ja: false);
      expect(f.anfrage.ab, v.ab);
      expect(f.anfrage.punkte, hasLength(1 + v.zwei.length), reason: 'Objekt und je Aktion ein Punkt');
      expect(f.anfrage.punkte.first, contains(v.name));
      expect(f.antwort, abgelehnt);
      expect(doppel().schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    Future<void> abbruch(void Function() vonHand) async {
      final antwort = await senden(v.zwei, waehrenddessen: vonHand);
      expect(antwort, contains('Nichts geändert'));
      expect(doppel().schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    }

    fall(Fall.standGeaendert, 'Aktivität während der Freigabe umbenannt: nichts gesendet',
        () => abbruch(() => doppel().umbenennen(v.cmid, 'ZZ Von Hand')));
    fall(Fall.standGeaendert, 'Objekt während der Freigabe geändert: nichts gesendet', () => abbruch(a.vonHand));

    for (final MapEntry(key: weg, value: aktion) in v.wege.entries) {
      group(weg, () {
        fall(Fall.abgelehnt403, '403: abgelehnt, keine Sperre, keine Wiederholung', () async {
          filter(1, HttpStatus.forbidden);
          final antwort = await senden([aktion]);
          expect(antwort, contains('403'));
          expect(antwort, contains('verified: false'));
          expect(antwort, isNot(contains('unklar')));
          expect(doppel().schreibversuche, hasLength(1));
          expect(stand.sperren, isEmpty);
          expect(stand.protokoll.eintraege.map((e) => e.text), contains(endsWith('403')));
        });

        fall(Fall.unklar, '500: unklar, gesperrt', () async {
          filter(1, HttpStatus.internalServerError);
          erwarteUnklar(await senden([aktion]));
          expect(doppel().schreibversuche, hasLength(1));
          await erwarteSperre([aktion]);
        });

        fall(Fall.unklar, 'Verbindung bricht ab: unklar, gesperrt', () async {
          doppel().ohneAntwortAb = 1;
          erwarteUnklar(await senden([aktion]));
          expect(doppel().schreibversuche, hasLength(1));
          await erwarteSperre([aktion]);
        });

        fall(Fall.erfolgOhneAenderung, 'Erfolg ohne Änderung: verified false, keine Sperre', () async {
          doppel().schreibenOhneWirkung = true;
          final antwort = await senden([aktion]);
          expect(antwort, contains('verified: false'));
          expect(doppel().schreibversuche, hasLength(1));
          expect(stand.sperren, isEmpty);
        });
      });
    }

    group('Teilausfall', () {
      for (final (was, soll, stoeren) in <(String, AktionsStatus, void Function())>[
        ('403', AktionsStatus.gescheitert, () => filter(1, HttpStatus.forbidden)),
        ('500', AktionsStatus.unklar, () => filter(1, HttpStatus.internalServerError)),
        ('Abbruch', AktionsStatus.unklar, () => doppel().ohneAntwortAb = 1),
      ]) {
        fall(Fall.teilausfall, '$was beim ersten Schritt: der zweite wird nicht gesendet', () async {
          stoeren();
          erwarteStatusJeAktion(await senden(v.zwei), [soll, AktionsStatus.nichtVersucht]);
          expect(doppel().schreibversuche, hasLength(1));
        });
      }

      Future<String> zweite(void Function() stoeren) async {
        stoeren();
        final antwort = await senden(v.zwei);
        expect(antwort, contains('verified: false'));
        expect(doppel().schreibversuche, hasLength(2));
        return antwort;
      }

      fall(Fall.teilausfall, '403 beim zweiten Schritt: je Aktion berichtet, keine Sperre', () async {
        final antwort = await zweite(() => filter(2, HttpStatus.forbidden));
        erwarteStatusJeAktion(antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
        expect(antwort, contains('403'));
        expect(stand.sperren, isEmpty);
      });

      for (final (was, stoeren) in <(String, void Function())>[
        ('500', () => filter(2, HttpStatus.internalServerError)),
        ('Abbruch', () => doppel().ohneAntwortAb = 2),
      ]) {
        fall(Fall.teilausfall, '$was beim zweiten Schritt: je Aktion berichtet, gesperrt', () async {
          erwarteStatusJeAktion(await zweite(stoeren), [AktionsStatus.ausgefuehrt, AktionsStatus.unklar]);
          await erwarteSperre(v.zwei);
        });
      }
    });

    fall(Fall.mehrereAmSelbenObjekt, 'Mehrere Änderungen am selben Objekt: Endstand bestätigt', () async {
      final antwort = await senden(v.mehrfach);
      expect(antwort, contains('verified: true'));
      expect(doppel().schreibversuche, hasLength(v.mehrfach.length));
      a.mehrfachStand();
      expect(stand.sperren, isEmpty);
      expect(stand.zeilen(Art.fehler), isEmpty);
    });

    fall(Fall.mehrereAmSelbenObjekt, 'Mehrere Änderungen am selben Objekt, die letzte fehlt: verified false', () async {
      doppel().ohneWirkungAb = v.mehrfach.length;
      expect(await senden(v.mehrfach), contains('verified: false'));
      expect(stand.sperren, isEmpty);
    });
  });
}
