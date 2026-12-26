import 'dart:convert';
import 'dart:io';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import '../formular_lesen.dart';
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';
import '../formular_transport.dart';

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

Future<(dom.Document, List<_Eintrag>)> buchAnsicht(MoodleZugang moodle, int cmid, [int? kapitel]) async {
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
  var (seite, eintraege) = await buchAnsicht(moodle, cmid);
  var offen = eintraege.indexWhere((e) => e.id == null);
  int? gezeigt;
  if (offen >= 0) {
    final anderes = eintraege.map((e) => e.id).nonNulls.firstOrNull;
    if (anderes != null) {
      // Zeigt Moodle ein anderes Kapitel, ist das erste verlinkt.
      final (_, zweite) = await buchAnsicht(moodle, cmid, anderes);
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
        await buchAnsicht(moodle, cmid, bekannt);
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

String buchListe(List<Kapitel> k) => [
      for (final (i, x) in k.indexed)
        '${i + 1}. ${x.unterkapitel ? '  ' : ''}${x.titel} [id ${x.id}]${x.verborgen ? ' (verborgen)' : ''}'
    ].join('\n');

const buchBuchformular = '_qf__book_chapter_edit_form';

Future<Formular> _kapitelFormular(
    MoodleZugang moodle, int cmid, String query, int seite, int id, Never Function() unvollstaendig) async {
  final f = await formularHolen(moodle, '/mod/book/edit.php?cmid=$cmid&$query', mitFeld: buchBuchformular);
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
Future<List<Kapitel>> buchVollstaendigeKapitel(MoodleZugang moodle, int cmid, {int? bekannt}) async {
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
List<Kapitel> buchErzwungen(List<Kapitel> liste) {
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
List<Kapitel> buchUnterkapitelVon(List<Kapitel> liste, Kapitel k) {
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
    ..writeln(buchListe(kapitel))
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
String buchGliederung(List<Kapitel> k) =>
    [
      for (final x in k)
        '${x.id} ${x.unterkapitel ? 'unter' : 'haupt'}${x.verborgen ? ' verborgen' : ''} ${x.titel}'
    ].join('\n');

Kapitel buchKapitel(List<Kapitel> liste, int id) =>
    liste.where((k) => k.id == id).firstOrNull ??
    (throw MoodleFehler('Kapitel $id gibt es in diesem Buch nicht.\n${buchListe(liste)}'));

/// Ruft einen Link auf, der in Moodle schreibt (Einordnung: Kopf der Datei).
Future<void> buchAufrufen(MoodleZugang moodle, String adresse, String was) async {
  final status = (await moodle.aufrufen(adresse)).status;
  if (status == HttpStatus.forbidden) throw FormularAbgelehnt(formularAbgelehnt(status, const []));
  if (status >= 400) throw MoodleFehler('Moodle antwortete beim $was mit HTTP $status.');
}
