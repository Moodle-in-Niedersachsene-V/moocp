// Bücher (mod_book): Werkzeuge buch_lesen, buchkapitel_anlegen,
// buchkapitel_loeschen, buchkapitel_verschieben, buch_ordnen. Ein Kapitel
// ändert das allgemeine aendern (formular_schreiben.dart), denn jedes
// Kapitel hat ein eigenes Bearbeitungsformular (/mod/book/edit.php).
//
// Die Kapitelliste kommt aus der Druckansicht (/mod/book/tool/print/): Sie
// zeigt sichtbare Kapitel mit ihrer chapterid auf einer Seite. Die normale
// Ansichtsseite verlinkt das gerade angezeigte Kapitel nicht, seine id fehlt
// dort. Unterkapitel erkennt man an der Überschriftenebene (Kapitel h2,
// Unterkapitel h3), nicht an der Nummerierung -- die lässt sich am Buch
// abschalten.
//
// Umsortieren (/mod/book/move.php, ein Schritt hoch oder runter), gemessen:
//   Hauptkapitel  bewegt sich als BLOCK mit seinen Unterkapiteln und springt
//                 über den ganzen Nachbarblock. Die Hierarchie bleibt.
//   Unterkapitel  bewegt sich um EINE Position und wechselt dabei
//                 stillschweigend den Elternteil. An erster Stelle macht
//                 Moodle ein Hauptkapitel daraus -- ohne Rückfrage.
// Deshalb ordnet buch_ordnen nur Hauptkapitel, und buchkapitel_verschieben
// bricht ab, bevor ein Unterkapitel den Elternteil oder die Ebene wechselt,
// es sei denn, das ist ausdrücklich gewollt. Die Rückleseprobe prüft
// Reihenfolge UND Hierarchie: Die Reihenfolge kann stimmen, während die
// Hierarchie zerfallen ist.
//
// Löschen (/mod/book/delete.php) braucht confirm=1: Ohne antwortet Moodle
// mit einer Umleitung auf die Buchseite und löscht nichts. Ein Hauptkapitel
// nimmt seine Unterkapitel mit.
//
// Die vier schreibenden Werkzeuge laufen durch den Schreibvorgang
// (schreiben.dart); die Sperre nach unklarem Ausgang (E37) gilt je Buch. Von
// den beiden Aufrufen per Link (delete.php, move.php) belegt nur HTTP 403 eine
// Ablehnung. Eine Fehlermeldung in einer Seite mit HTTP 200 belegt nichts; den
// Ausgang klärt dann die Rückleseprobe. Jeder andere HTTP-Fehler ist unklar.

import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../freigabe.dart';
import 'formular.dart';
import 'elemente.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'lesestand.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';

class Kapitel {
  Kapitel(this.id, this.titel, this.unterkapitel, [this.html = '']);
  final int id;
  final String titel;
  final bool unterkapitel;

  /// Der Kasten des Kapitels aus der Druckansicht, samt Überschrift.
  final String html;

  Map<String, Object?> toJson() => {'id': id, 'titel': titel, 'unterkapitel': unterkapitel};
}

/// Die Kapitel eines Buchs, in ihrer Reihenfolge.
Future<List<Kapitel>> kapitelLesen(MoodleZugang moodle, int cmid) async =>
    _kapitelAus(await _druckansicht(moodle, cmid));

Future<dom.Document> _druckansicht(MoodleZugang moodle, int cmid) async {
  final quelle = '/mod/book/tool/print/index.php?id=$cmid';
  final r = await moodle.lesen(quelle);
  if (r.pfad != quelle) {
    throw MoodleFehler('Die Druckansicht gehört nicht zum angefragten Buch cmid $cmid.');
  }
  if (r.status != 200) {
    throw MoodleFehler('Die Druckansicht des Buchs cmid $cmid ist nicht abrufbar (HTTP ${r.status}). '
        'Ohne sie fehlen die Kapitelnummern; sie kann von der Administration abgeschaltet sein.');
  }
  final d = html_parser.parse(r.text);
  if (d.querySelector('.book_title') == null && d.querySelector('.book_chapter') == null) {
    throw MoodleFehler('Die Antwort ist keine erkennbare Druckansicht des Buchs cmid $cmid.');
  }
  return d;
}

/// Für die Rückleseprobe: Eine Seite ohne Kapitel zählt nur als leeres Buch,
/// wenn sie sich als Druckansicht zu erkennen gibt. Sonst hieße jede andere
/// Seite mit HTTP 200 „alles gelöscht".
Future<List<Kapitel>> _kapitelZuruecklesen(MoodleZugang moodle, int cmid) async {
  final d = await _druckansicht(moodle, cmid);
  final kapitel = _kapitelAus(d);
  if (kapitel.isEmpty && d.querySelector('.book_title') == null) {
    throw MoodleFehler('Die Kapitel des Buchs cmid $cmid ließen sich nicht lesen.');
  }
  return kapitel;
}

List<Kapitel> _kapitelAus(dom.Document d) {
  final roh = [
    for (final el in d.querySelectorAll('.book_chapter'))
      (el, el.querySelector('h1, h2, h3, h4, h5'))
  ];
  final stufen = [for (final (_, h) in roh) if (h != null) int.parse(h.localName!.substring(1))];
  final oben = stufen.isEmpty ? 2 : stufen.reduce((a, b) => a < b ? a : b);
  return [
    for (final (el, h) in roh)
      if (int.tryParse(el.id.replaceFirst('ch', '')) != null)
        Kapitel(
          int.parse(el.id.replaceFirst('ch', '')),
          // Die vorangestellte Nummer („1.2.") gehört nicht zum Titel.
          (h?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim().replaceFirst(RegExp(r'^(\d+\.)+\s*'), ''),
          h != null && int.parse(h.localName!.substring(1)) > oben,
          el.innerHtml,
        )
  ];
}

String _liste(List<Kapitel> k) =>
    [for (final (i, x) in k.indexed) '${i + 1}. ${x.unterkapitel ? '  ' : ''}${x.titel} [id ${x.id}]'].join('\n');

const _buchformular = '_qf__book_chapter_edit_form';

/// Die Druckansicht lässt verborgene Kapitel aus. Vor dem Löschen belegen die
/// tatsächlichen Seitennummern, dass es keine Lücke gibt. Beim Einfügen zeigt
/// Moodle in „details" den Vorgänger an, wenn diese Seitennummer belegt ist
/// (mod/book/edit.php und edit_form.php). So fällt auch ein verborgenes
/// Kapitel nach dem letzten gedruckten auf.
Future<List<Kapitel>> _vollstaendigeKapitel(MoodleZugang moodle, int cmid) async {
  final kapitel = await _kapitelZuruecklesen(moodle, cmid);
  Never unvollstaendig() => throw MoodleFehler(
      'Die vollständige Kapitelliste des Buchs cmid $cmid ließ sich nicht belegen. '
      'Die Druckansicht kann verborgene Kapitel auslassen.');

  Future<Formular> holen(String query, int seite, int id) async {
    final f = await formularHolen(moodle, '/mod/book/edit.php?cmid=$cmid&$query', mitFeld: _buchformular);
    final formularId = wertIn(f.felder, 'id');
    if (wertIn(f.felder, 'cmid') != '$cmid' ||
        wertIn(f.felder, 'pagenum') != '$seite' ||
        (id == 0 ? !const {'', '0'}.contains(formularId) : formularId != '$id')) {
      unvollstaendig();
    }
    return f;
  }

  final vollstaendig = <Kapitel>[];
  for (final (i, k) in kapitel.indexed) {
    final f = await holen('id=${k.id}', i + 1, k.id);
    final unter = f.felder.where((e) => e.key == 'subchapter').lastOrNull?.value;
    if (i > 0 && unter != '0' && unter != '1') unvollstaendig();
    vollstaendig.add(Kapitel(k.id, k.titel.isEmpty ? f.name : k.titel, i > 0 && unter == '1', k.html));
  }
  Future<bool> belegt(int seite) async {
    final f = await holen('pagenum=$seite', seite + 1, 0);
    return f.form.querySelector('#fitem_id_details, [data-name="details"]') != null;
  }

  if (kapitel.isNotEmpty && !await belegt(kapitel.length)) unvollstaendig();
  if (await belegt(kapitel.length + 1)) unvollstaendig();
  return vollstaendig;
}

// ---------------------------------------------------------------------------
// buch_lesen
// ---------------------------------------------------------------------------

Future<String> buchLesen(MoodleZugang moodle, int cmid, String arbeitsordner) async {
  final ziel = Directory(p.join(arbeitsordner, 'buch-$cmid'));
  return ordnerSperre(p.normalize(p.absolute(ziel.path)), () async {
    await Directory(arbeitsordner).create(recursive: true);
    final temp = await Directory(arbeitsordner).createTemp('.buch-lesen-$cmid-');
    final alt = Directory(p.join(temp.path, 'vorher'));
    try {
      final ergebnis = await _buchStandLesen(moodle, cmid, temp.path);
      final stand = Directory(p.join(temp.path, 'buch-$cmid'));
      final vorhanden = await ziel.exists();
      if (vorhanden) await ziel.rename(alt.path);
      try {
        await stand.rename(ziel.path);
      } catch (_) {
        if (vorhanden) await alt.rename(ziel.path);
        rethrow;
      }
      return ergebnis.replaceAll(temp.path, arbeitsordner);
    } finally {
      try {
        // Bei gescheitertem Rücktausch den alten Stand zur Wiederherstellung
        // behalten, statt ihn beim Aufräumen ebenfalls zu löschen.
        if (!await alt.exists() || await ziel.exists()) await temp.delete(recursive: true);
      } on FileSystemException {
        // Offene Dateien räumt der Arbeitsordner beim Beenden auf.
      }
    }
  });
}

Future<String> _buchStandLesen(MoodleZugang moodle, int cmid, String arbeitsordner) async {
  final kapitel = await kapitelLesen(moodle, cmid);
  final ordner = Directory(p.join(arbeitsordner, 'buch-$cmid'));
  await ordner.create(recursive: true);
  await File(p.join(ordner.path, 'kapitel.json'))
      .writeAsString(const JsonEncoder.withIndent('  ').convert([for (final k in kapitel) k.toJson()]));
  final b = StringBuffer()
    ..writeln('Buch cmid $cmid: ${kapitel.length} Kapitel, gelesen nach ${ordner.path}')
    ..writeln(_liste(kapitel))
    ..writeln();
  var nurLesen = false;
  for (final k in kapitel) {
    if (!nurLesen) {
      try {
        final g = await formularLesen(moodle, Formularziel.buchkapitel(cmid, k.id), arbeitsordner);
        // Je Kapitel die Übersicht, ohne den Hinweistext am Ende (steht unten einmal).
        final z = g.zusammenfassung();
        b.writeln('━━ ${k.unterkapitel ? 'Unterkapitel' : 'Kapitel'} „${k.titel}" ━━');
        b.writeln(z.substring(0, z.lastIndexOf('\nQuelltext unverändert')).trim());
        b.writeln();
        continue;
      } on BearbeitungsformularFehlt {
        // Wechselt ein Kapitel in den Lesemodus, werden auch bereits gelesene
        // Kapitel aus derselben Druckansicht neu aufgebaut: kein Mischstand.
        nurLesen = true;
        break;
      }
    }
  }
  if (nurLesen) {
    b.clear();
    b.writeln('Buch cmid $cmid: ${kapitel.length} Kapitel, Nur-Lese-Stand nach ${ordner.path}');
    b.writeln(_liste(kapitel));
    for (final k in kapitel) {
      final z = await NurLeseStand(
        ziel: Formularziel.buchkapitel(cmid, k.id),
        quelle: '/mod/book/tool/print/index.php?id=$cmid#ch${k.id}',
        name: k.titel,
        modul: 'book',
        felder: {'content_editor': k.html},
        hinweise: const [
          'Anzeigeinhalt aus der Druckansicht, kein gespeicherter Bearbeitungsquelltext. '
              'Aus diesem Ergebnis lässt sich keine bestimmte Moodle-Rolle ableiten.',
          'NICHT gelesen: Vollständigkeit hinsichtlich verborgener Kapitel, '
              'Buch-Einstellungen und eingebundene Dateien.',
        ],
      ).speichern(arbeitsordner);
      b.writeln('━━ ${k.unterkapitel ? 'Unterkapitel' : 'Kapitel'} „${k.titel}" (Nur-Lese-Stand) ━━');
      b.writeln(z);
      b.writeln();
    }
  }
  if (nurLesen) {
    b.writeln('Nur-Lese-Stand aus der Druckansicht: Je Kapitel ein Ordner kapitel-<id> mit '
        'content_editor.html und lesehinweis.txt. Diese Stände können nicht zurückgeschrieben werden. '
        'Vollständigkeit hinsichtlich verborgener Kapitel ist nicht zugesichert.');
  } else {
    b.writeln('Je Kapitel ein Ordner kapitel-<id> mit content_editor.html, dateien/ und einstellungen.json. '
        'Ändern: dort bearbeiten, dann aendern(ordner des Kapitels). Einstellungen des Buchs selbst: '
        'aktivitaet_lesen($cmid).');
  }
  return b.toString();
}

/// Reihenfolge, Titel und Ebenen eines Buchs im Klartext, für den Vergleich
/// nach der Freigabe.
String _gliederung(List<Kapitel> k) =>
    [for (final x in k) '${x.id} ${x.unterkapitel ? 'unter' : 'haupt'} ${x.titel}'].join('\n');

Kapitel _kapitel(List<Kapitel> liste, int id) =>
    liste.where((k) => k.id == id).firstOrNull ??
    (throw MoodleFehler('Kapitel $id gibt es in diesem Buch nicht.\n${_liste(liste)}'));

/// Ruft einen Link auf, der in Moodle schreibt (Einordnung: Kopf der Datei).
Future<void> _aufrufen(MoodleZugang moodle, String adresse, String was) async {
  final status = (await moodle.aufrufen(adresse)).status;
  if (status == HttpStatus.forbidden) throw FormularAbgelehnt(formularAbgelehnt(status, const []));
  if (status >= 400) throw MoodleFehler('Moodle antwortete beim $was mit HTTP $status.');
}

// ---------------------------------------------------------------------------
// buchkapitel_anlegen
// ---------------------------------------------------------------------------

typedef _Anlegestand = ({List<Kapitel> kapitel, int pagenum, int? kurs, String name, KursAktivitaet? buch});

Future<String> buchkapitelAnlegen(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid,
    required String titel,
    required String arbeitsordner,
    int? nachKapitelId,
    bool unterkapitel = false,
    String? ordner}) async {
  final quelle = ordner == null ? null : imArbeitsordner(ordner, arbeitsordner);
  final inhalt = quelleLesen(quelle, kopf: elementKopfFuer(moodle));
  final art = unterkapitel ? 'Unterkapitel' : 'Kapitel';

  Future<_Anlegestand> lesen() async {
    final kapitel = await kapitelLesen(moodle, cmid);
    // pagenum ist die Stelle, HINTER der eingefügt wird; 0 = an den Anfang.
    var pagenum = kapitel.length;
    if (nachKapitelId != null) pagenum = kapitel.indexOf(_kapitel(kapitel, nachKapitelId)) + 1;
    if (unterkapitel && pagenum == 0) {
      throw MoodleFehler('Das erste Kapitel eines Buchs kann kein Unterkapitel sein.');
    }
    final f = await formularHolen(moodle, '/mod/book/edit.php?cmid=$cmid&pagenum=$pagenum');
    final kurs = f.kurs;
    final buch = kurs == null ? null : (await kursLesen(moodle, kurs)).nachCmid[cmid];
    return (kapitel: kapitel, pagenum: pagenum, kurs: kurs, name: buch?.name ?? f.name, buch: buch);
  }

  // Was beim Senden entsteht und die Rückleseprobe braucht.
  late _Anlegestand ausgang;
  late (Map<String, String>, List<Gesetzt>) geschrieben;
  SchutzPruefung? angehalten;
  int? angelegteId;
  Kapitel? neu;
  var stelle = -1;
  var gleich = '';
  String? gelesenNach;
  List<Kapitel>? nachher;

  Future<Formular> fuellen(Map<String, String> felder) async {
    final f = await formularHolen(moodle, '/mod/book/edit.php?cmid=$cmid&pagenum=${ausgang.pagenum}');
    geschrieben = await formularFuellen(moodle, f,
        quelle: quelle, felder: felder, bereiche: inhalt.bereiche, name: titel, was: 'einem Buchkapitel');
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
  // Inhalt danach übergeben (inhaltUebergeben, formular_schreiben.dart).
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
        final antwort = await absenden(moodle, f, knoepfe: const ['submitbutton'], pruefformular: _buchformular);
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
        'kapitel': _gliederung(s.kapitel),
        'buch': s.name,
        'sichtbarkeit': '${s.buch?.sichtbarkeit.name}',
      },
      zielstand: (s) => {
        'neu': '$titel\n${s.pagenum}\n$unterkapitel',
        for (final e in inhalt.felder.entries) 'text:${e.key}': e.value,
      },
      anfrage: (s) async {
        // Ein neues Kapitel in einem Buch, das Lernende sehen, ist sofort
        // sichtbar: Dann fragt die App ab „mittel", sonst erst bei „alle".
        final buch = s.buch;
        final sofort = buch != null && buch.sichtbarkeit != Sichtbarkeit.verborgen;
        final wo = 'Buch „${s.name}" (cmid $cmid'
            '${s.kurs == null ? '' : ', ${await kursBezeichnung(moodle, s.kurs!)}'})';
        return FreigabeAnfrage(
          titel: sofort ? 'Kapitel in sichtbarem Buch anlegen?' : 'Buchkapitel anlegen?',
          punkte: [
            '$art „$titel" im $wo',
            sofort
                ? 'Das Buch ist für Lernende ${buch.sichtbarkeit.text} -- das Kapitel erscheint SOFORT.'
                : buch == null
                    ? 'Ob das Buch für Lernende sichtbar ist, ließ sich nicht ermitteln.'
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
        final liste = await _kapitelZuruecklesen(moodle, cmid);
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
        gleich = '${probe.gleich} von ${probe.gesamt} Prüfungen gleich.';
        gelesenNach = g.ordner;
        return Rueckprobe(abweichungen: probe.abweichend);
      },
      meldung: (_, _) => neu == null
          ? 'NICHT eindeutig angelegt: $art „$titel" im Buch cmid $cmid.'
          : 'Angelegt: $art „${neu!.titel}" (id ${neu!.id}) im Buch cmid $cmid, an Stelle ${stelle + 1}. $gleich',
      nachsatz: (_) => [
        if (nachher != null) _liste(nachher!),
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

// ---------------------------------------------------------------------------
// buchkapitel_loeschen
// ---------------------------------------------------------------------------

typedef _Loeschstand = ({List<Kapitel> kapitel, Kapitel ziel, List<Kapitel> mit});

Future<String> buchkapitelLoeschen(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required int kapitelId, required String titel}) async {
  Future<_Loeschstand> lesen() async {
    final kapitel = await _vollstaendigeKapitel(moodle, cmid);
    final k = _kapitel(kapitel, kapitelId);
    final mit = <Kapitel>[];
    if (!k.unterkapitel) {
      for (var j = kapitel.indexOf(k) + 1; j < kapitel.length && kapitel[j].unterkapitel; j++) {
        mit.add(kapitel[j]);
      }
    }
    return (kapitel: kapitel, ziel: k, mit: mit);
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
        'kapitel': _gliederung(s.kapitel),
        // Was verschwindet, samt Inhalt.
        for (final k in [s.ziel, ...s.mit]) 'inhalt:${k.id}': vergleichbaresHtml(k.html),
      },
      zielstand: (s) => {
        'kapitel': _gliederung([for (final k in s.kapitel) if (k.id != kapitelId && !s.mit.contains(k)) k]),
      },
      anfrage: (s) async => FreigabeAnfrage(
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
              _aufrufen(moodle, '/mod/book/delete.php?id=$cmid&chapterid=$kapitelId&confirm=1&sesskey=$sk', 'Löschen');
        }),
      ],
      pruefen: (s) async {
        final liste = await _vollstaendigeKapitel(moodle, cmid);
        nachher = liste;
        return Rueckprobe(abweichungen: [
          for (final k in [s.ziel, ...s.mit])
            if (liste.any((n) => n.id == k.id)) '„${k.titel}" (id ${k.id}) steht noch im Buch',
        ]);
      },
      meldung: (s, wieGeplant) => '${wieGeplant ? 'Gelöscht' : 'NICHT gelöscht'}: „${s.ziel.titel}"'
          '${s.mit.isEmpty ? '' : ' samt ${s.mit.length} Unterkapitel(n)'}.',
      nachsatz: (_) => nachher == null ? null : _liste(nachher!),
    ),
  );
  return ergebnis.text;
}

// ---------------------------------------------------------------------------
// Umsortieren
// ---------------------------------------------------------------------------

/// Ein Schritt (move.php) als Aktion des Schreibvorgangs.
Schreibaktion _schritt(MoodleZugang moodle, int cmid, Kapitel k, bool hoch) => Schreibaktion(
      '„${k.titel}" (id ${k.id}) einen Schritt ${hoch ? 'nach oben' : 'nach unten'}',
      () async {
        final s = await moodle.sesskey();
        return () => _aufrufen(
            moodle, '/mod/book/move.php?id=$cmid&chapterid=${k.id}&up=${hoch ? 1 : 0}&sesskey=$s', 'Verschieben');
      },
    );

/// [liste] nach einem Schritt von [id], so wie move.php ihn ausführt (Kopf der
/// Datei). Am Rand bleibt alles stehen.
List<Kapitel> _nachSchritt(List<Kapitel> liste, int id, bool hoch) {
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
    if (erstes.unterkapitel) aus[0] = Kapitel(erstes.id, erstes.titel, false, erstes.html);
    return aus;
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

Kapitel? _elternVon(List<Kapitel> liste, int index) {
  for (var x = index - 1; x >= 0; x--) {
    if (!liste[x].unterkapitel) return liste[x];
  }
  return null;
}

/// Hauptkapitel -> seine Unterkapitel (ids), zur Prüfung der Hierarchie.
Map<int, String> _hierarchie(List<Kapitel> k) {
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
      aus = _nachSchritt(aus, kapitelId, hoch);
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
        final kapitel = await kapitelLesen(moodle, cmid);
        return (kapitel: kapitel, ziel: _kapitel(kapitel, kapitelId));
      },
      stand: (s) => {'kapitel': _gliederung(s.kapitel)},
      zielstand: (s) => {'kapitel': _gliederung(geplant(s.kapitel))},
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
          final alt = _elternVon(s.kapitel, i), neu = _elternVon(sim, pos);
          if (alt != null && neu != null && alt.id != neu.id && !elternwechselOk) {
            throw MoodleFehler('Abgebrochen: Das Unterkapitel „${k.titel}" wanderte damit von „${alt.titel}" unter '
                '„${neu.titel}". Moodle sagt dazu nichts. Wenn das gewollt ist: elternwechsel_ok.');
          }
        }
        return FreigabeAnfrage(
          titel: 'Buchkapitel verschieben?',
          punkte: [
            '${k.unterkapitel ? 'Unterkapitel' : 'Kapitel'} „${k.titel}" im Buch cmid $cmid',
            '$schritte Schritt(e) ${hoch ? 'nach oben' : 'nach unten'}'
                '${k.unterkapitel ? '' : ' -- als Block mit seinen Unterkapiteln'}',
          ],
          vergleich: const [],
          knopf: 'Verschieben',
        );
      },
      aktionen: (s) => [for (var n = 0; n < schritte; n++) _schritt(moodle, cmid, s.ziel, hoch)],
      pruefen: (s) async {
        final liste = await _kapitelZuruecklesen(moodle, cmid);
        nachher = liste;
        an = liste.indexWhere((x) => x.id == kapitelId);
        final soll = geplant(s.kapitel);
        return Rueckprobe(abweichungen: [
          if (_gliederung(soll) == _gliederung(s.kapitel))
            '„${s.ziel.titel}" steht schon ganz ${hoch ? 'oben' : 'unten'}, nichts zu bewegen'
          else if (_gliederung(liste) != _gliederung(soll))
            'Reihenfolge oder Ebenen sind nicht wie angekündigt (Stelle: erwartet '
                '${soll.indexWhere((x) => x.id == kapitelId) + 1}, ist ${an + 1})',
        ]);
      },
      meldung: (s, _) => '„${s.ziel.titel}" stand an Stelle ${s.kapitel.indexOf(s.ziel) + 1}, jetzt an ${an + 1}.',
      nachsatz: (_) => nachher == null ? null : _liste(nachher!),
    ),
  );
  return ergebnis.text;
}

// ---------------------------------------------------------------------------
// buch_ordnen
// ---------------------------------------------------------------------------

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
          'Unterkapitel wandern mit ihrem Hauptkapitel.\n${_liste(kapitel)}');
    }
  }

  // Ist nichts zu tun, gibt es weder Freigabe noch Schreibvorgang.
  final jetzt = await kapitelLesen(moodle, cmid);
  reihenfolgePruefen(jetzt);
  if (_koepfe(jetzt).join(',') == reihenfolge.join(',')) return 'Die Reihenfolge stimmt schon -- nichts geändert.';

  List<Kapitel> geplant(List<Kapitel> liste) {
    var aus = liste;
    for (final id in _ordnungsschritte(_koepfe(liste), reihenfolge)) {
      aus = _nachSchritt(aus, id, true);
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
      lesen: () => kapitelLesen(moodle, cmid),
      stand: (s) => {'kapitel': _gliederung(s)},
      zielstand: (s) => {'kapitel': _gliederung(geplant(s))},
      anfrage: (s) async {
        reihenfolgePruefen(s);
        if (_koepfe(s).join(',') == reihenfolge.join(',')) {
          throw MoodleFehler('Die Reihenfolge stimmt inzwischen schon -- nichts geändert.');
        }
        final titel = {for (final k in s) k.id: k.titel};
        return FreigabeAnfrage(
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
        return [for (final id in schritte) _schritt(moodle, cmid, _kapitel(s, id), true)];
      },
      pruefen: (s) async {
        final liste = await _kapitelZuruecklesen(moodle, cmid);
        nachher = liste;
        final reihenfolgeOk = _koepfe(liste).join(',') == reihenfolge.join(',');
        final alt = _hierarchie(s), neu = _hierarchie(liste);
        final hierarchieOk = _koepfe(s).every((id) => alt[id] == neu[id]);
        befund = 'Reihenfolge stimmt: $reihenfolgeOk; an jedem Hauptkapitel hängt noch dasselbe: $hierarchieOk.';
        return Rueckprobe(abweichungen: [
          if (!reihenfolgeOk) 'Die Hauptkapitel stehen nicht in der gewünschten Reihenfolge',
          if (!hierarchieOk) 'An mindestens einem Hauptkapitel hängen andere Unterkapitel',
        ]);
      },
      meldung: (_, wieGeplant) =>
          '${wieGeplant ? 'Neu geordnet in $anzahl Schritt(en).' : 'Nicht wie geplant geordnet.'} $befund',
      nachsatz: (_) => nachher == null ? null : _liste(nachher!),
    ),
  );
  return ergebnis.text;
}
