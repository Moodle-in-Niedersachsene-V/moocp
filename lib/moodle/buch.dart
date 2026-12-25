// Bücher (mod_book): Werkzeuge buch_lesen, buchkapitel_anlegen,
// buchkapitel_loeschen, buchkapitel_verschieben, buch_ordnen,
// buchkapitel_sichtbarkeit_setzen. Ein Kapitel
// ändert das allgemeine aendern (ordner_aendern.dart), denn jedes
// Kapitel hat ein eigenes Bearbeitungsformular (/mod/book/edit.php).
//
// Die Kapitelliste kommt aus dem Inhaltsverzeichnis der Ansichtsseite
// (/mod/book/view.php): Wer verborgene Kapitel sehen darf, findet dort alle,
// verborgene mit der Klasse dimmed_text. Das gerade gezeigte Kapitel ist nicht
// verlinkt; seine id liefert ein zweiter Abruf mit einem anderen Kapitel. Im
// Bearbeitungsmodus trägt jede Zeile zusätzlich Links mit der id. Ebene ist die
// Verschachtelung der Liste, die Nummern davor stehen nur beim Buch mit
// Nummerierung. Die Druckansicht (/mod/book/tool/print/) liefert den Inhalt der
// sichtbaren Kapitel; verborgene lässt sie aus.
//
// Verbergen und Zeigen (/mod/book/show.php) schaltet nur um: Es wird erst
// gelesen und nur bei Abweichung gesendet. Ein Hauptkapitel gibt allen seinen
// Unterkapiteln denselben Zustand, und unter einem verborgenen Hauptkapitel
// hält Moodle jedes Unterkapitel verborgen (book_preload_chapters) -- auch
// eines, das dorthin verschoben oder dort angelegt wird. Welche Unterkapitel
// vorher einzeln verborgen waren, weiß danach nur noch die App, wenn sie das
// Hauptkapitel selbst verborgen hat (MoodleZugang.unterkapitelVorherVerborgen).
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
// Fehlt einem Konto das Recht auf verborgene Kapitel, wäre die Liste kürzer als
// das Buch und jede Position falsch. Alle schreibenden Werkzeuge belegen deshalb
// vor dem Schreiben und bei der Rückleseprobe an den Formularen, dass die Liste
// vollständig ist (_vollstaendigeKapitel), und brechen sonst ab.
//
// Die schreibenden Werkzeuge laufen durch den Schreibvorgang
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
import 'schutzdienst_uebergabe.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'schreibdatensatz.dart';
import 'formular_transport.dart';

class Kapitel {
  Kapitel(this.id, this.titel, this.unterkapitel, {this.html = '', this.verborgen = false});
  final int id;
  final String titel;
  final bool unterkapitel;

  /// Der Kasten des Kapitels, samt Überschrift. Bei verborgenen Kapiteln leer,
  /// solange niemand den Inhalt braucht (die Druckansicht lässt sie aus).
  final String html;
  final bool verborgen;

  Kapitel mit({bool? unterkapitel, String? html, bool? verborgen}) => Kapitel(id, titel,
      unterkapitel ?? this.unterkapitel,
      html: html ?? this.html, verborgen: verborgen ?? this.verborgen);

  Map<String, Object?> toJson() =>
      {'id': id, 'titel': titel, 'unterkapitel': unterkapitel, 'verborgen': verborgen};
}

/// Alle Kapitel eines Buchs, auch verborgene, in ihrer Reihenfolge. [bekannt]
/// ist eine Kapitel-id, die der Aufrufer schon nennt: Hat das Buch nur ein
/// Kapitel, belegt der Abruf damit, welches es ist.
Future<List<Kapitel>> kapitelLesen(MoodleZugang moodle, int cmid, {int? bekannt}) async {
  final druck = await _druckansicht(moodle, cmid);
  final gedruckt = {for (final k in _kapitelAus(druck)) k.id: k};
  if (gedruckt.isEmpty) {
    // Eine Seite ohne Kapitel zählt nur dann, wenn sie sich als Druckansicht zu
    // erkennen gibt. Sonst hieße jede andere Seite mit HTTP 200 „alles gelöscht".
    if (druck.querySelector('.book_title') == null) {
      throw MoodleFehler('Die Kapitel des Buchs cmid $cmid ließen sich nicht lesen.');
    }
    // Ein leeres Buch hat keine Ansichtsseite; ein Buch nur mit verborgenen
    // Kapiteln hat ein Kapitel an der ersten Stelle.
    if (!await _belegt(moodle, cmid, 1)) return [];
  }
  return [
    for (final e in await _verzeichnis(moodle, cmid, gedruckt.keys, bekannt))
      Kapitel(
        e.id,
        switch (gedruckt[e.id]?.titel) { final String t when t.isNotEmpty => t, _ => e.titel },
        e.unterkapitel,
        html: gedruckt[e.id]?.html ?? '',
        verborgen: e.verborgen,
      ),
  ];
}

typedef _Eintrag = ({int? id, String titel, bool unterkapitel, bool verborgen});

Future<(dom.Document, List<_Eintrag>)> _ansicht(MoodleZugang moodle, int cmid, [int? kapitel]) async {
  final r = await moodle.lesen('/mod/book/view.php?id=$cmid${kapitel == null ? '' : '&chapterid=$kapitel'}');
  final d = html_parser.parse(r.text);
  final verzeichnis = d.querySelector('.book_toc');
  if (r.status != 200 || verzeichnis == null) {
    throw MoodleFehler('Das Inhaltsverzeichnis des Buchs cmid $cmid ließ sich nicht lesen (HTTP ${r.status}).');
  }
  final nummeriert = verzeichnis.classes.contains('book_toc_numbered');
  // Moodle verlinkt im Verzeichnis relativ („view.php?…“): Es zählt der Dateiname.
  int? parameter(dom.Element? a, String datei, String name) {
    final ziel = Uri.tryParse(a?.attributes['href'] ?? '');
    if (ziel == null || ziel.pathSegments.lastOrNull != datei) return null;
    return int.tryParse(ziel.queryParameters[name] ?? '');
  }

  final eintraege = <_Eintrag>[];
  for (final li in verzeichnis.querySelectorAll('li')) {
    // Der Titel: ein Link oder (beim gezeigten Kapitel) <strong>, im
    // Bearbeitungsmodus in einem Kasten neben den Knöpfen.
    bool titelArt(dom.Element e) => e.localName == 'a' || e.localName == 'strong';
    final kasten = li.children.where((e) => e.localName == 'div').firstOrNull;
    final titel = li.children.where(titelArt).firstOrNull ?? kasten?.children.where(titelArt).firstOrNull;
    if (titel == null) continue;
    var unter = false;
    for (var eltern = li.parent; eltern != null && eltern != verzeichnis; eltern = eltern.parent) {
      if (eltern.localName == 'li') unter = true;
    }
    var text = titel.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (nummeriert) text = text.replaceFirst(RegExp(r'^((\d+|x)\.)+\s*'), '');
    eintraege.add((
      id: parameter(titel, 'view.php', 'chapterid') ??
          kasten
              ?.querySelectorAll('a')
              .map((a) => parameter(a, 'edit.php', 'id'))
              .nonNulls
              .firstOrNull,
      titel: text,
      unterkapitel: unter,
      verborgen: titel.classes.contains('dimmed_text') || titel.querySelector('.dimmed_text') != null,
    ));
  }
  return (d, eintraege);
}

/// Das Inhaltsverzeichnis mit allen ids.
Future<List<({int id, String titel, bool unterkapitel, bool verborgen})>> _verzeichnis(
    MoodleZugang moodle, int cmid, Iterable<int> gedruckt, int? bekannt) async {
  var (seite, eintraege) = await _ansicht(moodle, cmid);
  var offen = eintraege.indexWhere((e) => e.id == null);
  int? gezeigt;
  if (offen >= 0) {
    final anderes = eintraege.map((e) => e.id).nonNulls.firstOrNull;
    if (anderes != null) {
      // Zeigt Moodle ein anderes Kapitel, ist das erste verlinkt.
      final (_, zweite) = await _ansicht(moodle, cmid, anderes);
      if (zweite.length == eintraege.length) gezeigt = zweite[offen].id;
    } else if (eintraege.length == 1) {
      // Nur ein Kapitel: der Link „Dieses Kapitel drucken", sonst die
      // Druckansicht, sonst die genannte id (Moodle weist eine fremde ab).
      final drucken = {
        for (final a in seite.querySelectorAll('a[href*="/mod/book/tool/print/"]'))
          int.tryParse(Uri.tryParse(a.attributes['href'] ?? '')?.queryParameters['chapterid'] ?? ''),
      }.nonNulls;
      gezeigt = drucken.singleOrNull ?? gedruckt.singleOrNull;
      if (gezeigt == null && bekannt != null) {
        await _ansicht(moodle, cmid, bekannt);
        gezeigt = bekannt;
      }
    }
  }
  return [
    for (final (i, e) in eintraege.indexed)
      (
        id: e.id ??
            (i == offen ? gezeigt : null) ??
            (throw MoodleFehler('Im Inhaltsverzeichnis des Buchs cmid $cmid ließ sich nicht jede Kapitelnummer lesen.')),
        titel: e.titel,
        unterkapitel: e.unterkapitel,
        verborgen: e.verborgen,
      ),
  ];
}

Future<dom.Document> _druckansicht(MoodleZugang moodle, int cmid) async {
  final r = await moodle.lesen('/mod/book/tool/print/index.php?id=$cmid');
  if (r.status != 200) {
    throw MoodleFehler('Die Druckansicht des Buchs cmid $cmid ist nicht abrufbar (HTTP ${r.status}). '
        'Ohne sie fehlen die Kapitelnummern; sie kann von der Administration abgeschaltet sein.');
  }
  return html_parser.parse(r.text);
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
          html: el.innerHtml,
        )
  ];
}

String _liste(List<Kapitel> k) => [
      for (final (i, x) in k.indexed)
        '${i + 1}. ${x.unterkapitel ? '  ' : ''}${x.titel} [id ${x.id}]${x.verborgen ? ' (verborgen)' : ''}'
    ].join('\n');

const _buchformular = '_qf__book_chapter_edit_form';

Future<Formular> _kapitelFormular(
    MoodleZugang moodle, int cmid, String query, int seite, int id, Never Function() unvollstaendig) async {
  final f = await formularHolen(moodle, '/mod/book/edit.php?cmid=$cmid&$query', mitFeld: _buchformular);
  final formularId = wertIn(f.felder, 'id');
  if (wertIn(f.felder, 'cmid') != '$cmid' ||
      wertIn(f.felder, 'pagenum') != '$seite' ||
      (id == 0 ? !const {'', '0'}.contains(formularId) : formularId != '$id')) {
    unvollstaendig();
  }
  return f;
}

Never _unvollstaendig(int cmid) => throw MoodleFehler(
    'Die vollständige Kapitelliste des Buchs cmid $cmid ließ sich nicht belegen. '
    'Das Inhaltsverzeichnis kann verborgene Kapitel auslassen.');

/// Ob an der Stelle [seite] ein Kapitel steht: Beim Einfügen dahinter zeigt
/// Moodle in „details" den Vorgänger an, wenn diese Seitennummer belegt ist
/// (mod/book/edit.php und edit_form.php).
Future<bool> _belegt(MoodleZugang moodle, int cmid, int seite) async {
  final f = await _kapitelFormular(
      moodle, cmid, 'pagenum=$seite', seite + 1, 0, () => _unvollstaendig(cmid));
  return f.form.querySelector('#fitem_id_details, [data-name="details"]') != null;
}

/// Vor jedem Schreiben belegen die tatsächlichen Seitennummern, dass die Liste
/// keine Lücke hat und hinten nichts fehlt.
Future<List<Kapitel>> _vollstaendigeKapitel(MoodleZugang moodle, int cmid, {int? bekannt}) async {
  final kapitel = await kapitelLesen(moodle, cmid, bekannt: bekannt);
  Never unvollstaendig() => _unvollstaendig(cmid);

  final vollstaendig = <Kapitel>[];
  for (final (i, k) in kapitel.indexed) {
    final f = await _kapitelFormular(moodle, cmid, 'id=${k.id}', i + 1, k.id, unvollstaendig);
    final unter = f.felder.where((e) => e.key == 'subchapter').lastOrNull?.value;
    if (i > 0 && unter != '0' && unter != '1') unvollstaendig();
    vollstaendig.add(Kapitel(k.id, k.titel.isEmpty ? f.name : k.titel, i > 0 && unter == '1',
        html: k.html, verborgen: k.verborgen));
  }
  if (kapitel.isNotEmpty && !await _belegt(moodle, cmid, kapitel.length)) unvollstaendig();
  if (await _belegt(moodle, cmid, kapitel.length + 1)) unvollstaendig();
  return vollstaendig;
}

/// Unter einem verborgenen Hauptkapitel ist jedes Unterkapitel verborgen, und
/// Moodle speichert das bei jedem Laden.
List<Kapitel> _erzwungen(List<Kapitel> liste) {
  var haupt = false;
  return [
    for (final k in liste)
      if (!k.unterkapitel)
        () {
          haupt = k.verborgen;
          return k;
        }()
      else if (haupt)
        k.mit(verborgen: true)
      else
        k
  ];
}

/// Die Unterkapitel des Kapitels [k]; leer bei einem Unterkapitel.
List<Kapitel> _unterkapitelVon(List<Kapitel> liste, Kapitel k) {
  final aus = <Kapitel>[];
  if (!k.unterkapitel) {
    for (var j = liste.indexWhere((x) => x.id == k.id) + 1; j < liste.length && liste[j].unterkapitel; j++) {
      aus.add(liste[j]);
    }
  }
  return aus;
}

// ---------------------------------------------------------------------------
// buch_lesen
// ---------------------------------------------------------------------------

Future<String> buchLesen(MoodleZugang moodle, int cmid, String arbeitsordner) async {
  final kapitel = await kapitelLesen(moodle, cmid);
  final ordner = Directory(p.join(arbeitsordner, 'buch-$cmid'));
  if (await ordner.exists()) await ordner.delete(recursive: true);
  await ordner.create(recursive: true);
  await File(p.join(ordner.path, 'kapitel.json'))
      .writeAsString(const JsonEncoder.withIndent('  ').convert([for (final k in kapitel) k.toJson()]));
  final b = StringBuffer()
    ..writeln('Buch cmid $cmid: ${kapitel.length} Kapitel, gelesen nach ${ordner.path}')
    ..writeln(_liste(kapitel))
    ..writeln();
  for (final k in kapitel) {
    final g = await formularLesen(moodle, Formularziel.buchkapitel(cmid, k.id), arbeitsordner);
    // Je Kapitel die Übersicht, ohne den Hinweistext am Ende (steht unten einmal).
    final z = g.zusammenfassung();
    b.writeln('━━ ${k.unterkapitel ? 'Unterkapitel' : 'Kapitel'} „${k.titel}" ━━');
    b.writeln(z.substring(0, z.lastIndexOf('\nQuelltext unverändert')).trim());
    b.writeln();
  }
  b.writeln('Je Kapitel ein Ordner kapitel-<id> mit content_editor.html, dateien/ und einstellungen.json. '
      'Ändern: dort bearbeiten, dann aendern(ordner des Kapitels). Einstellungen des Buchs selbst: '
      'aktivitaet_lesen($cmid).');
  return b.toString();
}

/// Reihenfolge, Titel und Ebenen eines Buchs im Klartext, für den Vergleich
/// nach der Freigabe.
String _gliederung(List<Kapitel> k) =>
    [
      for (final x in k)
        '${x.id} ${x.unterkapitel ? 'unter' : 'haupt'}${x.verborgen ? ' verborgen' : ''} ${x.titel}'
    ].join('\n');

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
  final inhalt = await quelleLesen(quelle, kopf: elementKopfFuer(moodle));
  final art = unterkapitel ? 'Unterkapitel' : 'Kapitel';

  Future<_Anlegestand> lesen() async {
    final kapitel = await _vollstaendigeKapitel(moodle, cmid);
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
        final verborgen = wirdVerborgen(s);
        final sofort = !verborgen && buch != null && buch.sichtbarkeit != Sichtbarkeit.verborgen;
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
        final liste = await _vollstaendigeKapitel(moodle, cmid);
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
    // Den Inhalt verborgener Kapitel zeigt nur die Ansichtsseite.
    Future<Kapitel> mitInhalt(Kapitel x) async {
      if (!x.verborgen) return x;
      final (seite, _) = await _ansicht(moodle, cmid, x.id);
      final box = seite.querySelector('#mod_book-chapter');
      if (box == null) throw MoodleFehler('Der Inhalt des verborgenen Kapitels „${x.titel}" ließ sich nicht lesen.');
      return x.mit(html: box.innerHtml);
    }

    final mit = [for (final x in _unterkapitelVon(kapitel, k)) await mitInhalt(x)];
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
        'kapitel': _gliederung(s.kapitel),
        // Was verschwindet, samt Inhalt.
        for (final k in [s.ziel, ...s.mit]) 'inhalt:${k.id}': vergleichbaresHtml(k.html),
      },
      zielstand: (s) => {
        'kapitel': _gliederung([for (final k in s.kapitel) if (k.id != kapitelId && !s.mit.any((m) => m.id == k.id)) k]),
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
    if (erstes.unterkapitel) aus[0] = erstes.mit(unterkapitel: false);
    return _erzwungen(aus);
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
        final kapitel = await _vollstaendigeKapitel(moodle, cmid);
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
          testziel: Testziel(cmids: [cmid]),
          titel: 'Buchkapitel verschieben?',
          punkte: [
            for (final x in geplant(s.kapitel))
              if (x.verborgen && !_kapitel(s.kapitel, x.id).verborgen)
                '„${x.titel}" wird dabei verborgen: Es steht dann unter einem verborgenen Kapitel.',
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
        final liste = await _vollstaendigeKapitel(moodle, cmid);
        nachher = liste;
        an = liste.indexWhere((x) => x.id == kapitelId);
        final soll = geplant(s.kapitel);
        return Rueckprobe(abweichungen: [
          if (_gliederung(soll) == _gliederung(s.kapitel))
            '„${s.ziel.titel}" steht schon ganz ${hoch ? 'oben' : 'unten'}, nichts zu bewegen'
          else if (_gliederung(liste) != _gliederung(soll))
            'Reihenfolge, Ebenen oder Sichtbarkeit sind nicht wie angekündigt (Stelle: erwartet '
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
  final jetzt = await _vollstaendigeKapitel(moodle, cmid);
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
      lesen: () => _vollstaendigeKapitel(moodle, cmid),
      stand: (s) => {'kapitel': _gliederung(s)},
      zielstand: (s) => {'kapitel': _gliederung(geplant(s))},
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
        return [for (final id in schritte) _schritt(moodle, cmid, _kapitel(s, id), true)];
      },
      pruefen: (s) async {
        final liste = await _vollstaendigeKapitel(moodle, cmid);
        nachher = liste;
        final reihenfolgeOk = _koepfe(liste).join(',') == reihenfolge.join(',');
        final alt = _hierarchie(s), neu = _hierarchie(liste);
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
      nachsatz: (_) => nachher == null ? null : _liste(nachher!),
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
    final kapitel = await _vollstaendigeKapitel(moodle, cmid, bekannt: kapitelId);
    final k = _kapitel(kapitel, kapitelId);
    return (kapitel: kapitel, ziel: k, mit: _unterkapitelVon(kapitel, k));
  }

  /// Moodle hält ein Unterkapitel unter einem verborgenen Kapitel verborgen.
  void moeglich(_Sichtstand s) {
    if (!sichtbar || !s.ziel.unterkapitel) return;
    final eltern = _elternVon(s.kapitel, s.kapitel.indexOf(s.ziel));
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
          if (nurWennSichtbar == true && _kapitel(await kapitelLesen(moodle, cmid), k.id).verborgen) {
            return () async {};
          }
          final sk = await moodle.sesskey();
          return () => _aufrufen(moodle, '/mod/book/show.php?id=$cmid&chapterid=${k.id}&sesskey=$sk',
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
        'kapitel': _gliederung(s.kapitel),
        'gemerkt': '${(wieder(s).toList()..sort())} ${gemerkt() != null}',
      },
      zielstand: (s) => {'kapitel': _gliederung(geplant(s))},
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
        final liste = await _vollstaendigeKapitel(moodle, cmid, bekannt: kapitelId);
        nachher = liste;
        final soll = geplant(s);
        final ok = _gliederung(liste) == _gliederung(soll);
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
          if (!ok && _gliederung([for (final k in liste) k.mit(verborgen: false)]) !=
              _gliederung([for (final k in soll) k.mit(verborgen: false)]))
            'Reihenfolge, Ebenen oder Titel haben sich geändert',
        ]);
      },
      meldung: (s, wieGeplant) => '${wieGeplant ? '' : 'NICHT wie geplant: '}„${s.ziel.titel}" '
          '${sichtbar ? 'sichtbar gemacht' : 'verborgen'}'
          '${s.mit.isEmpty ? '' : ', mit ${s.mit.length} Unterkapitel(n)'}.',
      nachsatz: (_) => nachher == null ? null : _liste(nachher!),
    ),
  );
  return ergebnis.text;
}
