import 'dart:io';
import '../../freigabe.dart';
import '../../log.dart';
import '../codeausnahme.dart';
import '../formular.dart';
import '../formular_transport.dart';
import '../kurs.dart';
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';
import '../schreiben.dart';
import '../schutzdienst_uebergabe.dart';
import '../zeilenvergleich.dart';
import 'vorbereiten.dart';
import 'schreiben.dart';
import 'ablauf.dart';

/// The folders of a batch over a whole course, see [aendernMehrere].
typedef CourseBatch = ({
  int id,

  /// folder -> name of the activity.
  Map<String, String> names,

  /// folder -> what else is written, added to the lines of the code warning.
  Map<String, String> codeNotes,

  /// The title of the approval, by the number of folders that are written.
  String Function(int count) title,

  /// The reason in the code warning, by the folders that are about to be
  /// written: what preparing dropped is not named.
  String Function(List<String> folders) reason,
});

/// Whether [x] ends a batch over many activities: Moodle does not answer, the
/// protection service stands before every page, or the session is gone. Each
/// further one would wait, ask or fail the same way.
bool endsTheBatch(MoodleFehler x) =>
    moodleAntwortetNicht(x) ||
    x is SitzungAbgelaufen ||
    x is SsoSitzungAbgelaufen ||
    x is MoodleAnmeldungAbgelehnt ||
    x is SessionLost ||
    x is NichtAngemeldet;

class _BatchStopped implements Exception {
  const _BatchStopped();
}

/// Schreibt mehrere gelesene Ordner eines Abschnitts mit EINER Freigabe
/// zurück. Gebraucht, wo eine Arbeit sich über Seiten zieht, die
/// zusammengehören: die Links einer Lernsituation, die sich erst setzen
/// lassen, wenn jede Aktivität ihre Nummer hat; das Nachziehen der Verweise
/// nach einem Umbenennen oder Duplizieren. Einzeln wären das so viele
/// Freigaben wie Seiten, jede mit wenigen eingefügten Links.
///
/// Die Grenze ist ein Abschnitt samt Unterabschnitten -- eine Lernsituation.
/// Die Freigabe zeigt jede Seite mit Namen und Zeilenvergleich. Nur Inhalte:
/// Einstellungen gehen einzeln über aendern, ebenso Fragen, bei denen jede
/// Änderung eine neue Version ist.
///
/// Jeder Stand wird vor der Freigabe gegen Moodle geprüft; stimmt einer
/// nicht, wird nichts gespeichert. Wie bei [aendern] liegt die Sperre jedes
/// Ordners nur um sein Vorbereiten samt Abdruck und um sein Schreiben, nicht
/// um die Freigabe; wurde ein Ordner währenddessen neu gelesen, wird nichts
/// des Stapels geschrieben (alle Abdrücke vor dem ersten Schreiben). Danach
/// wird der Reihe nach geschrieben und zurückgelesen. Beim ersten Fehler oder
/// verified: false hört es auf, und die Antwort sagt genau, was gespeichert ist
/// und was nicht -- ein halb gespeicherter Stapel, den niemand bemerkt, wäre
/// schlimmer als ein Abbruch.
///
/// [course] takes folders from the whole course instead of one section; for
/// writes whose content moocp itself decides. Then each folder is on its own: a
/// failure in preparing, checking or writing one is reported with its name,
/// neither stops the others nor undoes what is saved; only [endsTheBatch], a
/// write with an unclear outcome and a declined browser handover stop the
/// rest. The code warning names each
/// activity. [einstellungen]: settings to write along, by folder. [onSaved] is
/// called with the path of each folder that was written and read back.
///
/// [titel], [vorspann] und [anmerkungen] (Ordner -> Zeile) lassen einen
/// Aufrufer wie links_setzen in der Freigabe sagen, was er tut. [knapp]: Ist
/// alles gespeichert und zurückgelesen, genügt eine Zeile -- der Aufrufer hat
/// je Seite schon gesagt, was sich ändert. Bei einem Abbruch bleibt der
/// ausführliche Bericht.
Future<String> aendernMehrere(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required List<String> ordner,
  required String arbeitsordner,
  String? titel,
  List<String> vorspann = const [],
  Map<String, String> anmerkungen = const {},
  bool knapp = false,
  CourseBatch? course,
  Map<String, Map<String, Object?>> einstellungen = const {},
  void Function(String path)? onSaved,
}) async {
  if (ordner.isEmpty) throw MoodleFehler('Keine Ordner angegeben.');
  const nichts = 'Nichts gespeichert.';
  final alle = <Aenderung>[];
  final abdruecke = <String>[];
  // The entries of [ordner] behind [alle].
  final prepared = <String>[];
  final freigegebeneStaende = <Map<String, String>>[];
  final unveraendert = <String>[];
  // Only with [course]: what failed on its own, one line each.
  final failed = <String>[];
  final ziele = <String>{};
  // Vorbereiten aller Ordner, bevor irgendetwas freigegeben wird. Code und
  // Elemente, die gegen die Regeln (E22) verstoßen, merkt sich sammeln vor und
  // legt der Lehrkraft nach dem letzten Ordner in einer einzigen Codewarnung
  // vor; ohne ihr Ja kommt der Aufruf nicht über diese Stelle. Ohne
  // Codeausnahme bricht der erste Ordner mit Befund hart ab.
  String nameOf(String o) => course?.names[o] ?? o;
  Future<void> prepare() => Codeausnahme.sammeln(() async {
    for (final (index, o) in ordner.indexed) {
      final ziel = Formularziel.ausOrdner(imArbeitsordner(o, arbeitsordner));
      if (ziel.art == Zielart.frage) {
        throw MoodleFehler(
          '$o ist eine Frage; jede Änderung einer Frage ist eine neue Version. '
          'Fragen einzeln mit aendern. $nichts',
        );
      }
      if (!ziele.add(ziel.adresse)) {
        throw MoodleFehler('$o steht doppelt in der Liste. $nichts');
      }
      final Aenderung? a;
      final String abdruck;
      final Map<String, String> vorherStand;
      try {
        // Wie bei aendern: Vorbereiten und Abdruck unter der Sperre des
        // Ordners, die Freigabe danach ohne sie.
        (a, abdruck, vorherStand) = await Codeausnahme.nurBeiErfolg(() => ordnerSperre(
          ordnerSchluessel(ziel, arbeitsordner),
          () async {
            final a = await ordnerVorbereiten(
              moodle,
              ordner: o,
              arbeitsordner: arbeitsordner,
              einstellungen: einstellungen[o] ?? const {},
              label: course == null ? null : '${nameOf(o)}${course.codeNotes[o] ?? ''}',
            );
            if (a == null) return (null, '', const <String, String>{});
            if (course != null && a.vorab.kurs != course.id) {
              throw MoodleFehler('Das Formular nennt nicht den Kurs ${course.id}.');
            }
            return (a, await ordnerOrdnerAbdruck(a.quelle), schreibStand(a.stand));
          },
        ));
      } on MoodleFehler catch (x) {
        if (course == null) throw MoodleFehler('$o: ${x.meldung} $nichts');
        failed.add('${nameOf(o)}: ${x.meldung} Nicht gespeichert.');
        if (endsTheBatch(x)) {
          // Nothing is written yet, so nothing is asked any more either.
          for (final done in alle) {
            failed.add('${done.kopf(mitKurs: false)}: nicht versucht.');
          }
          failed.addAll([for (final rest in ordner.skip(index + 1)) '${nameOf(rest)}: nicht versucht.']);
          throw const _BatchStopped();
        }
        continue;
      } on FileSystemException catch (x) {
        if (course == null) rethrow;
        failed.add('${nameOf(o)}: ${x.message}. Nicht gespeichert.');
        continue;
      }
      if (a == null) {
        unveraendert.add(o);
      } else {
        alle.add(a);
        prepared.add(o);
        abdruecke.add(abdruck);
        freigegebeneStaende.add(vorherStand);
      }
    }
  }, reason: course == null ? null : () => course.reason(prepared));
  try {
    await prepare();
  } on _BatchStopped {
    return ['Abgebrochen, nichts geschrieben.', ...failed].join('\n');
  }
  if (alle.isEmpty) {
    return failed.isEmpty
        ? 'Keine Änderung gegenüber dem Stand beim Lesen -- nichts geschrieben.'
        : ['Nichts geschrieben.', ...failed].join('\n');
  }

  // Ein Kurs, ein Abschnitt. Ein Unterabschnitt gehört zu seinem Abschnitt.
  final kurse = course == null ? {for (final a in alle) a.vorab.kurs} : <int?>{course.id};
  if (kurse.length != 1 || kurse.single == null) {
    throw MoodleFehler('Die Ordner gehören nicht alle zu einem Kurs. $nichts');
  }
  // Where the batch is, for the texts below. Without [course] it must be one
  // section.
  var place = 'im Kurs';
  if (course == null) {
    final k = await kursLesen(moodle, kurse.single!);
    int? oben(int? id) {
      var s = k.nachId[id];
      while (s?.elternId != null) {
        s = k.nachId[s!.elternId];
      }
      return s?.id;
    }

    int? abschnittVon(Aenderung a) => switch (a.ziel.art) {
      Zielart.aktivitaet => oben(k.nachCmid[a.ziel.id]?.abschnittId),
      Zielart.abschnitt => oben(a.ziel.id),
      Zielart.buchkapitel => oben(k.nachCmid[a.ziel.cmid]?.abschnittId),
      Zielart.frage || Zielart.kategorie || Zielart.inhalt || Zielart.gruppierungen || Zielart.stackVarianten || Zielart.kurs || Zielart.forumAntwort || Zielart.filter || Zielart.notenstufen || Zielart.kursbadges || Zielart.kursblock => null,
    };
    final abschnitte = {for (final a in alle) abschnittVon(a)};
    if (abschnitte.length != 1 || abschnitte.single == null) {
      final welche = [
        for (final a in alle)
          '${a.ordner}: ${k.nachId[abschnittVon(a)]?.titel ?? "?"}',
      ];
      throw MoodleFehler(
        'Die Ordner liegen nicht in einem Abschnitt (${welche.join("; ")}). Eine '
        'Sammelfreigabe gilt für einen Abschnitt samt Unterabschnitten; anderes einzeln mit aendern. '
        '$nichts',
      );
    }
    place = 'in Abschnitt „${k.nachId[abschnitte.single]!.titel}"';
  }

  // Reads the course if the app created all these activities.
  final Bestaetigungen ab;
  try {
    ab = alle.any((a) => a.loescht)
        ? Bestaetigungen.keine
        : await fuellenAb(moodle, kurse.single, [for (final a in alle) a.cmid]);
  } on MoodleFehler catch (x) {
    if (course == null) rethrow;
    return [
      'Abgebrochen, nichts geschrieben.',
      x.meldung,
      ...failed,
      for (final a in alle) '${a.kopf(mitKurs: false)}: nicht versucht.',
    ].join('\n');
  }

  final ja = await freigaben.anfragen(
    FreigabeAnfrage(
      testziel: Testziel(kurse: kurse, loescht: [for (final a in alle) ...a.entfernt]),
      ab: ab,
      titel: course?.title(alle.length) ?? titel ?? '${alle.length} Änderungen speichern?',
      knopf: 'Alle speichern',
      punkte: [
        '${alle.length} Seiten $place${alle.first.wo}:',
        ...vorspann,
        for (final a in alle)
          '${a.kopf(mitKurs: false)}: ${[if (anmerkungen[a.ordner] != null) anmerkungen[a.ordner]!, ...a.einzelheiten].join("; ")}',
        if (unveraendert.isNotEmpty)
          'Unverändert, wird nicht gespeichert: ${unveraendert.join(", ")}',
        ...failed,
        'Alles andere bleibt, wie es ist.',
      ],
      vergleich: [
        for (final a in alle) ...[
          Zeile(ZeilenArt.ausgelassen, '════ ${a.kopf(mitKurs: false)} ════'),
          ...a.vergleich,
        ],
      ],
    ),
  );
  if (!ja) return nichtAusgefuehrt;

  // Vor dem ersten Schreiben alle Ordner prüfen: Wurde einer während der
  // Freigabe neu gelesen, gibt es seine freigegebene Änderung nicht mehr, und
  // der Stapel schreibt gar nichts, statt auf halbem Weg zu halten.
  final neuGelesen = <String>[];
  // Only with [course]: what is not written any more.
  final blocked = <Aenderung>{};
  for (var i = 0; i < alle.length; i++) {
    final a = alle[i];
    final gleich = await ordnerSperre(
      ordnerSchluessel(a.ziel, arbeitsordner),
      () async => await ordnerOrdnerAbdruck(a.quelle) == abdruecke[i],
    );
    if (gleich) continue;
    if (course == null) {
      neuGelesen.add(a.ordner);
    } else {
      blocked.add(a);
      failed.add('${a.kopf(mitKurs: false)}: Der Ordner wurde während der Freigabe neu gelesen oder verändert.');
    }
  }
  if (neuGelesen.isNotEmpty) {
    return 'Nicht gespeichert: ${neuGelesen.length == 1 ? "Der Ordner ${neuGelesen.single} wurde" : "Die Ordner ${neuGelesen.join(", ")} wurden"} '
        'während der Freigabe neu gelesen oder verändert; die freigegebene Änderung gibt es dort nicht '
        'mehr. Die Ordner und Moodle sind unverändert. Neu lesen und die Änderung noch einmal machen.';
  }

  // Eine während der Freigabe gesperrte oder geänderte spätere Seite darf auch
  // die erste Seite nicht mehr schreiben lassen. Unmittelbar vor jedem POST
  // prüft schreibvorgangNachFreigabe den Stand erneut unter der Objektsperre.
  var stopped = false;
  for (final a in alle) {
    if (blocked.contains(a)) continue;
    final datensatz = Schreibdatensatz(moodle, a.ziel);
    if (datensatz.offen) {
      final line = '${a.kopf(mitKurs: false)}: ${datensatz.blockedNotice}';
      if (course == null) return line;
      failed.add(line);
      blocked.add(a);
      continue;
    }
    try {
      await ordnerSperre(ordnerSchluessel(a.ziel, arbeitsordner), () async {
        final f = await formularHolen(moodle, a.ziel.adresse);
        ordnerPruefeAenderungsStand(f, a);
      });
    } on SchutzPruefung {
      // Diese Seite lässt sich vorab nicht prüfen; beim Schreiben unten übergibt
      // die App sie der Lehrkraft (E34), und die Prüfung vor dem POST bleibt.
      continue;
    } on MoodleFehler catch (x) {
      final nichtsHinweis = x.meldung.contains('Nichts gespeichert') ? '' : ' Nichts gespeichert.';
      final line = '${a.kopf(mitKurs: false)}: ${x.meldung}$nichtsHinweis';
      if (course == null) return '$line Die Ordner sind unverändert.';
      failed.add(line);
      blocked.add(a);
      if (endsTheBatch(x)) {
        stopped = true;
        break;
      }
    }
  }

  final berichte = <String>[];
  final status = List.filled(alle.length, Aktionsstatus.nichtVersucht);
  var erfolgreich = 0;
  for (var i = 0; !stopped && i < alle.length; i++) {
    final a = alle[i];
    if (blocked.contains(a)) continue;
    final schluessel = ordnerSchluessel(a.ziel, arbeitsordner);
    Formular? formular;
    List<Gesetzt> gesetzt = const [];
    String? abbruch;
    try {
      final ergebnis = await schreibvorgangNachFreigabe<Aenderung>(
        moodle,
        ordnerAenderungAuftrag(
          moodle,
          ziel: a.ziel,
          schluessel: schluessel,
          arbeitsordner: arbeitsordner,
          lesen: () async {
            if (await ordnerOrdnerAbdruck(a.quelle) != abdruecke[i]) {
              throw OrdnerOrdnerGeaendert(a.ordner);
            }
            final (f, g) = await ordnerFormularFuerAenderungPruefen(moodle, a);
            formular = f;
            gesetzt = g;
            return a;
          },
          anfrage: (_) => throw StateError('Gemeinsame Freigabe bereits erteilt.'),
          aktuellesFormular: () => formular,
          setzeFormular: (f, g) {
            formular = f;
            gesetzt = g;
          },
          aktuellesGesetzt: () => gesetzt,
        ),
        freigegeben: freigegebeneStaende[i],
      );
      berichte.add(ergebnis.text);
      if (ergebnis.verified) {
        status[i] = Aktionsstatus.ausgefuehrt;
        erfolgreich++;
      } else {
        status[i] = (ergebnis.sperrhinweis != null || ergebnis.aktionen.contains(Aktionsstatus.unklar))
            ? Aktionsstatus.unklar
            : Aktionsstatus.gescheitert;
        abbruch = '${a.kopf(mitKurs: false)}: nicht verifiziert; siehe Befund oben.';
        // A write without an answer: with saving timing out, each further one
        // would wait for its limit and end up locked (ADR 0052).
        stopped = course != null && status[i] == Aktionsstatus.unklar;
      }
    } on OrdnerOrdnerGeaendert {
      status[i] = Aktionsstatus.gescheitert;
      abbruch =
          '${a.kopf(mitKurs: false)}: Der Ordner wurde während des Schreibens neu gelesen oder '
          'verändert, nicht geschrieben.';
    } on SchutzPruefung catch (e) {
      // Der Schutzdienst prüft jede Anfrage für sich: Die übrigen Seiten
      // gehen meist durch, nur diese braucht die Lehrkraft. Zeigt Moodle
      // danach ihren Stand, geht es weiter, sonst Abbruch.
      try {
        final (text, ok) = await ordnerSperre(
          schluessel,
          () => imBrowserUebergeben(
            moodle,
            freigaben,
            a.zurUebergabe(),
            arbeitsordner,
            e,
            stelle: 'Seite ${i + 1} von ${alle.length}',
          ),
        );
        berichte.add(text);
        if (ok) {
          status[i] = Aktionsstatus.ausgefuehrt;
          erfolgreich++;
        } else {
          status[i] = Aktionsstatus.gescheitert;
          abbruch = '${a.kopf(mitKurs: false)}: nicht im Browser gespeichert (oben).';
          // The next page would bring the next handover dialog.
          stopped = course != null;
        }
      } catch (x, st) {
        if (course == null) rethrow;
        // The teacher may have saved it by hand before this failed.
        status[i] = Aktionsstatus.unklar;
        abbruch = '${a.kopf(mitKurs: false)}: ${x is MoodleFehler ? x.meldung : fehlerBeschreibung(x, st)}';
        stopped = true;
      }
    } on MoodleFehler catch (x) {
      status[i] = Aktionsstatus.gescheitert;
      abbruch = '${a.kopf(mitKurs: false)}: ${x.meldung}';
      stopped = course != null && endsTheBatch(x);
    } catch (x, st) {
      status[i] = Aktionsstatus.gescheitert;
      abbruch =
          '${a.kopf(mitKurs: false)}: unerwarteter Fehler ${fehlerBeschreibung(x, st)}';
    }
    if (status[i] == Aktionsstatus.ausgefuehrt) onSaved?.call(a.quelle);
    if (abbruch != null && course != null) {
      failed.add(abbruch);
    } else if (abbruch != null) {
      final aktionszeilen = [
        if (alle.length > 1)
          for (final (idx, r) in alle.indexed)
            'Aktion ${idx + 1}: ${status[idx].wortlaut} – ${r.kopf(mitKurs: false).replaceAll(RegExp(r'\s+'), ' ')} speichern',
      ];
      final rest = [for (final r in alle.skip(i + 1)) r.kopf(mitKurs: false)];
      return [
        'ABGEBROCHEN nach $erfolgreich von ${alle.length} Seiten $place.',
        if (aktionszeilen.isNotEmpty) aktionszeilen.join('\n'),
        ...berichte,
        abbruch,
        if (rest.isNotEmpty)
          'Nicht geschrieben: ${rest.join("; ")}. Ihre Ordner sind unverändert.',
      ].join('\n\n');
    }
  }
  if (failed.isNotEmpty) {
    return [
      'Gespeichert: $erfolgreich von ${alle.length} Seiten $place${alle.first.wo}.',
      for (final (i, a) in alle.indexed)
        '${a.kopf(mitKurs: false)}: ${blocked.contains(a) ? "nicht geschrieben" : status[i].wortlaut}'
            '${status[i] == Aktionsstatus.ausgefuehrt ? ", verified: true" : ""}',
      ...berichte,
      ...failed,
    ].join('\n\n');
  }
  return [
    'Gespeichert: ${alle.length} Seiten $place${alle.first.wo}'
        '${knapp ? ', jede mit Rückleseprobe (verified: true).' : '.'}',
    if (!knapp) ...berichte,
    if (unveraendert.isNotEmpty)
      'Unverändert, nicht gespeichert: ${unveraendert.join(", ")}.',
  ].join('\n\n');
}
