// Bilder und Anhänge importierter Aktivitäten zurücklesen und vergleichen (E2, E3, E17).
//
// Quelle: die Sicherungsdatei im Sicherungsordner (vorgaenge.ordner/datei). Je
// eindeutig zugeordneter Aktivität nennt inforef.xml alle Dateien ihres Bereichs,
// files.xml gibt Name und contenthash (SHA-1 des Inhalts). Gezählt wird nur, was der
// Text der Aktivität einbindet oder was im Dateimanager liegt; eine im Bereich
// liegende, im Text nicht verwendete Datei gehört nicht zur Quelle. Nutzerdateien
// (component „user…") bleiben außen (A1); ihre Inhalte werden nie gelesen.
//
// Ziel: das Bearbeitungsformular der Aktivität (GET /course/modedit.php?update=cmid,
// Positivliste). Seine Verweise auf /pluginfile.php und /draftfile.php werden nur
// abgerufen, wenn die ganze Adresse zur Instanz gehört (E40), nie über einen
// anderen Host und nie als gleichnamige eigene Datei. Verglichen wird der Inhalt
// (SHA-1), nicht die Adresse: URLs allein beweisen keine Gleichheit.
//
// Die Prüfung repariert nichts und schreibt nie. Repariert wird nur mit dem eigenen
// Werkzeug anhaenge_reparieren (wiederherstellung_reparatur.dart), nach Freigabe.
//
// Dateimanager-Dateien ohne lesbaren Verweis in der Formularinitialisierung bleiben
// eine Prüflücke („nicht lesbar“); ihr Fehlen dort belegt keine fehlende Zieldatei.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import 'instanzadresse.dart';
import 'mbz_archiv.dart';
import 'moodle_zugang.dart';
import 'sicherung.dart';
import 'wiederherstellung_regeln.dart' show WiederhergestellteAktivitaet;
import 'formular.dart';

/// Eine Datei der Quellaufnahme.
///
/// [dateimanager]: Die Datei liegt im Dateimanager der Aktivität (Datei, Verzeichnis), nicht
/// als Verweis im Text. Das Bearbeitungsformular zeigt sie nicht als Verweis; ihr Fehlen
/// dort belegt darum nichts.
typedef QuellDatei = ({String name, String sha1, bool dateimanager});

/// Wie [QuellDatei], mit dem Ort in der Quelle: [pfad] im Dateibereich („/", „/Unterordner/")
/// und die [komponente] der Datei (etwa `mod_resource`). Die Reparatur braucht beides.
typedef QuellDateiOrt = ({String name, String sha1, bool dateimanager, String pfad, String komponente});

/// Ein abgerufener Verweis aus dem Formular. [status] null: keine Antwort (Netzfehler).
/// [sha1] nur bei HTTP 200.
typedef ZielAbruf = ({String name, bool entwurf, int? status, String? sha1});

/// Ergebnis für eine Aktivität oder für alle zusammen.
class AnhangPruefung {
  AnhangPruefung(this.befunde, {required this.vollstaendig, this.abweichend = false, this.comparedFiles = 0});

  /// Mindestens ein Fund ist ein Unterschied zur Quelle (geändert, fremd, fehlend im Ziel,
  /// Fehlerstatus), nicht nur eine Prüflücke (unlesbar, Quelle fehlt, Dateimanager).
  final bool abweichend;

  /// Leer, wenn alles übereinstimmt. Sonst je Fund ein Satz mit dem Namen.
  final List<String> befunde;

  /// Nur wahr, wenn jede Datei mit der Quellaufnahme übereinstimmt und nichts fehlt.
  final bool vollstaendig;

  /// Number of distinct file names the source lists for the checked activities. With zero
  /// there was no file to compare; a complete result then rests on no comparison, and [text]
  /// says so instead of claiming a match (#855).
  final int comparedFiles;

  String get text => vollstaendig
      ? comparedFiles == 0
          ? 'Anhänge und Bilder: keine Dateien zu vergleichen.'
          : 'Anhänge und Bilder: verglichen, übereinstimmend.'
      : 'Anhänge und Bilder nicht vollständig verifiziert: ${befunde.join('; ')}. '
          'Nichts wurde repariert; anhaenge_reparieren kann Fehlendes und Abweichendes nach Freigabe '
          'aus Dateien im Arbeitsordner ergänzen.';
}

final RegExp _verweis = RegExp(r'/(pluginfile|draftfile)\.php/[^\s"\x27<>]+');

/// Wo eine Adresse vor einem Treffer von [_verweis] beginnt: nach Leerraum,
/// Anführungszeichen, spitzer oder runder Klammer, „=“ oder Komma.
final RegExp _adressanfang = RegExp(r'[\s"\x27<>(=,]');

/// Einbindungen im Text der Sicherung (`$@FILEPHP@$`) und im Formular (`@@PLUGINFILE@@`,
/// Adressen unter /pluginfile.php und /draftfile.php).
final RegExp _einbindung =
    RegExp(r'(?:\$@FILEPHP@\$|@@PLUGINFILE@@|/pluginfile\.php|/draftfile\.php)/[^\s"\x27<>]+');

/// Moodle hängt bei Namensgleichheit im Bereich „ (n)“ vor die Endung an.
final RegExp _zaehlerName = RegExp(r'^(.*) \((\d+)\)(\.[^.]*)?$');

/// Löst escapetes HTML auf. Das `&amp;` kommt zuletzt, sonst würden doppelt escapete
/// Zeichen zu früh aufgelöst.
String _entschluesselt(String html) => html
    .replaceAll('&quot;', '"')
    .replaceAll('&#039;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&');

/// Der Dateiname einer Adresse: letztes Segment ohne Query und Anker, prozentkodiert
/// (Leerzeichen als %20, Klammern als %28/%29). Eine nicht dekodierbare Kodierung bleibt roh.
String _dateiname(String adresse) {
  var roh = adresse;
  final ende = roh.indexOf(RegExp(r'[?#]'));
  if (ende > 0) roh = roh.substring(0, ende);
  final letzter = roh.split('/').last;
  try {
    return Uri.decodeComponent(letzter);
  } on FormatException {
    return letzter;
  }
}

/// Die Dateinamen, die der Text der Aktivität einbindet. Gelesen wird nur die Datei
/// `<modul>.xml` der Aktivität: dort steht ihr Text (Intro, Inhalt, Kapitel). Die übrigen
/// Dateien des Verzeichnisses (Rollen, Noten, Fragen) gehören nicht zur Einbindung und
/// bleiben ungelesen (A1).
Set<String> _eingebundeneNamen(Uint8List? xml) {
  if (xml == null) return {};
  final text = _entschluesselt(utf8.decode(xml, allowMalformed: true));
  return {for (final m in _einbindung.allMatches(text)) _dateiname(m.group(0)!)};
}

/// Der Name der Quelle, zu dem ein Zielname gehört: der Name selbst, oder der Name ohne
/// Moodle-Zähler („bild (1).png“ zu „bild.png“). Nur wenn der Grundname in der Quelle
/// vorkommt; ähnliche Namen werden nie zugeordnet.
String? _quellname(String name, Map<String, Set<String>> namen) {
  if (namen.containsKey(name)) return name;
  final m = _zaehlerName.firstMatch(name);
  if (m == null) return null;
  final grundname = '${m.group(1)}${m.group(3) ?? ''}';
  return namen.containsKey(grundname) ? grundname : null;
}

/// Die Dateien einer Aktivität aus einem bereits geöffneten [MbzArchiv].
List<QuellDatei>? quelldateienAusArchiv(MbzArchiv archiv, {required String modul, required String titel}) {
  final mitOrt = quelldateienMitOrtAusArchiv(archiv, modul: modul, titel: titel);
  if (mitOrt == null) return null;
  return [for (final q in mitOrt) (name: q.name, sha1: q.sha1, dateimanager: q.dateimanager)];
}

/// Wie [quelldateienAusArchiv], mit Pfad und Komponente jeder Datei.
List<QuellDateiOrt>? quelldateienMitOrtAusArchiv(MbzArchiv archiv, {required String modul, required String titel}) {
  final eintraege = archiv.filesEintraege;
  if (archiv.moodleBackup == null || eintraege == null) return null;
  final verz = archiv.aktivitaetsVerzeichnis(modul: modul, titel: titel);
  if (verz == null) return null;
  final ids = archiv.inforefDateiIds(verz);
  if (ids == null) return null;
  // inforef.xml nennt alle Dateien des Bereichs, auch alte, die der Text nicht mehr
  // einbindet. Gezählt wird nur, was der Text einbindet oder im Dateimanager liegt.
  final eingebunden = _eingebundeneNamen(archiv.datei('$verz/$modul.xml'));
  final liste = <QuellDateiOrt>[];
  for (final f in eintraege) {
    // files.xml trägt die ID als Attribut; inforef.xml referenziert sie als Kindelement.
    if (!ids.contains(f.id)) continue;
    if (f.component.startsWith('user')) continue; // A1: Nutzerdateien nie
    if (f.filename.isEmpty || f.filename == '.') continue; // Verzeichniseinträge
    // Nur der Bereich `content` ist der Dateimanager der Aktivität. Ein Bild der
    // Beschreibung (`intro`) gehört zum Editorfeld, auch bei Datei und Verzeichnis:
    // Als Dateimanager-Datei geplant, käme es als Zusatzdatei in die Datei- oder
    // Verzeichnisliste, und das Bild im Text bliebe kaputt.
    final dateimanager =
        (f.component == 'mod_resource' || f.component == 'mod_folder') && f.filearea == 'content';
    if (!dateimanager && !eingebunden.contains(f.filename)) continue;
    liste.add((
      name: f.filename,
      sha1: f.contenthash,
      dateimanager: dateimanager,
      pfad: f.filepath,
      komponente: f.component,
    ));
  }
  return liste;
}

/// Die Dateien einer Aktivität aus der Quellaufnahme. null, wenn es keine gibt, weil
/// das Archiv unlesbar ist, die Aktivität nicht eindeutig darin vorkommt oder ihre
/// Dateiliste fehlt. Dann ist die Quelle „fehlend", nicht „leer".
List<QuellDatei>? quelldateienAus(Uint8List mbz, {required String modul, required String titel}) {
  final mitOrt = quelldateienMitOrt(mbz, modul: modul, titel: titel);
  if (mitOrt == null) return null;
  return [for (final q in mitOrt) (name: q.name, sha1: q.sha1, dateimanager: q.dateimanager)];
}

/// Wie [quelldateienAus], mit Pfad und Komponente jeder Datei.
List<QuellDateiOrt>? quelldateienMitOrt(Uint8List mbz, {required String modul, required String titel}) {
  final MbzArchiv archiv;
  try {
    archiv = MbzArchiv.oeffnen(mbz);
  } on MbzArchivFehler {
    // Jeder Fehler beim Entpacken heißt: keine Quellaufnahme. Der Aufrufer meldet null
    // als Prüflücke („Quellaufnahme fehlt"), nie als leere Dateiliste.
    return null;
  }
  return quelldateienMitOrtAusArchiv(archiv, modul: modul, titel: titel);
}

/// Die Verweise auf Dateien der [instanz] im Formular. Escapetes HTML wird zuerst
/// aufgelöst. Ob ein Verweis dazugehört, entscheidet die ganze Adresse samt dem, was
/// vor /pluginfile.php steht ([Instanzadresse.relativImInhalt]): Ein fremder Rechner,
/// ein anderer Port, ein anderes Schema, eine Benutzerkennung und ein Nachbarordner
/// (`/schule2`) werden nicht gelesen, auch nicht als gleichnamige eigene Datei (#349).
/// Ohne bekannte Instanz gehört keiner dazu. Gleiche Pfade einmal.
List<({bool entwurf, String pfad, String name})> verweiseAus(String html, Instanzadresse? instanz) {
  final text = _entschluesselt(html);
  final gesehen = <String>{};
  final liste = <({bool entwurf, String pfad, String name})>[];
  for (final m in _verweis.allMatches(text)) {
    var roh = m.group(0)!;
    final ende = roh.indexOf(RegExp(r'[?#]'));
    if (ende > 0) roh = roh.substring(0, ende);
    final anfang = m.start == 0 ? 0 : text.lastIndexOf(_adressanfang, m.start - 1) + 1;
    final pfad = instanz?.relativImInhalt(text.substring(anfang, m.start) + roh);
    if (pfad == null) continue;
    final entwurf = pfad.startsWith('/draftfile.php/');
    if (!entwurf && !pfad.startsWith('/pluginfile.php/')) continue;
    if (!gesehen.add(pfad)) continue;
    liste.add((entwurf: entwurf, pfad: pfad, name: _dateiname(pfad)));
  }
  return liste;
}

/// Dateiverweis einer Dateimanager-Liste. Die Query gehört zum Abruf.
({bool entwurf, String pfad, String name})? _listenVerweis(Antwort antwort, Object? url) {
  if (url is! String) return null;
  try {
    final pfad = linkPfad(antwort, url);
    final entwurf = pfad.startsWith('/draftfile.php/');
    if (!entwurf && !pfad.startsWith('/pluginfile.php/')) return null;
    final name = _dateiname(pfad);
    if (name.isEmpty) return null;
    return (entwurf: entwurf, pfad: pfad, name: name);
  } on AnfrageGesperrt {
    return null;
  }
}

/// Eine Datei in einem Dateibereich des Formulars (Dateimanager), mit dem Abruf ihres Inhalts.
typedef BereichDatei = ({String pfad, String name, int? status, String? sha1});

/// Was das Bearbeitungsformular einer Aktivität über ihre Dateien zeigt.
class ZielAufnahme {
  ZielAufnahme({
    this.fehler,
    this.abrufe = const [],
    this.feldNamen = const {},
    this.bereiche = const {},
    this.bereichsLuecken = const {},
    this.name,
    this.modul,
    this.kurs,
  });

  /// Der Grund, wenn das Formular nicht lesbar ist.
  final String? fehler;

  /// Jeder abgerufene Verweis (Text und Dateibereiche), je Pfad einmal.
  final List<ZielAbruf> abrufe;

  /// Editorfeld (Name ohne `[text]`) -> Dateinamen der Verweise in seinem Text.
  final Map<String, Set<String>> feldNamen;

  /// Dateibereich (Feldname ohne `id_`) -> seine Dateien. [BereichDatei.pfad] beginnt und endet mit „/".
  final Map<String, List<BereichDatei>> bereiche;

  /// Dateibereich -> warum seine Unterordner nicht gelesen sind. Das Formular zeigt nur die
  /// oberste Ebene; was in einem Ordner liegt, steht erst nach einer Abfrage des Ordners.
  final Map<String, String> bereichsLuecken;

  /// Name, Aktivitätsart und Kurs laut Formular (null, wenn es keines gab).
  final String? name, modul;
  final int? kurs;
}

/// Liest das Formular einer Aktivität und ruft jeden Verweis ab. Nur Lesen -- mit einer
/// Ausnahme: Mit [unterordner] fragt es auch Ordner im Dateimanager ab (eine POST-Anfrage
/// an den Entwurfsbereich, die nichts ändert, wie beim Lesen eines Ordners von aktivitaet_lesen).
/// Die reine Prüfung braucht das nicht und lässt es.
Future<ZielAufnahme> zielAufnahmeLesen(MoodleZugang moodle, int cmid, {bool unterordner = false}) async {
  final Antwort form;
  try {
    form = await moodle.lesen('/course/modedit.php?update=$cmid');
  } on MoodleFehler {
    return ZielAufnahme(fehler: 'Bearbeitungsformular nicht lesbar');
  }
  if (form.status != 200) {
    return ZielAufnahme(fehler: 'Bearbeitungsformular nicht lesbar (HTTP ${form.status})');
  }
  final haupt = hauptformular(html_parser.parse(form.text));
  if (haupt == null) {
    return ZielAufnahme(fehler: 'Bearbeitungsformular nicht gefunden');
  }
  final bereiche = dateibereiche(form.text);
  // Ein Dateibereich ohne Zielelement würde still ausgelassen und die Prüfung läse sich vollständig.
  if (bereiche.any((b) => haupt.querySelector('[id="${b['target']}"]') == null)) {
    return ZielAufnahme(fehler: 'Dateibereich im Formular nicht gefunden');
  }
  String? wert(String n) =>
      haupt.querySelectorAll('input').where((e) => e.attributes['name'] == n).firstOrNull?.attributes['value'];
  // Die Seitenhülle trägt Logos, Editorressourcen und Profilbilder, keine Inhaltsdateien.
  final textFelder = [
    for (final feld in haupt.querySelectorAll('textarea[name]'))
      if (feld.attributes['name']!.endsWith('[text]') || feld.attributes['name'] == 'svgcode') feld,
  ];
  final abrufe = <ZielAbruf>[];
  final verweise = verweiseAus(textFelder.map((feld) => feld.text).join('\n'), form.instanz).toSet();
  for (final bereich in bereiche) {
    for (final datei in (bereich['list'] as List? ?? const []).whereType<Map>()) {
      if (datei['type'] == 'folder') continue; // ein Ordner ist keine Datei
      final verweis = _listenVerweis(form, datei['url']);
      if (verweis != null) {
        verweise.add(verweis);
      } else {
        // Auch bei leerer Quelle muss der Vergleich die Prüflücke sehen.
        abrufe.add((name: '${datei['filename']}', entwurf: false, status: null, sha1: null));
      }
    }
  }
  final nachPfad = <String, ZielAbruf>{};
  for (final v in verweise) {
    int? status;
    String? sha;
    try {
      final r = await moodle.lesen(v.pfad);
      status = r.status;
      if (r.status == 200) sha = sha1.convert(r.bytes).toString();
    } on MoodleFehler {
      status = null;
    }
    final abruf = (name: v.name, entwurf: v.entwurf, status: status, sha1: sha);
    abrufe.add(abruf);
    nachPfad[v.pfad] = abruf;
  }
  final feldNamen = <String, Set<String>>{
    for (final feld in textFelder)
      if (feld.attributes['name']!.endsWith('[text]'))
        feld.attributes['name']!.replaceFirst(RegExp(r'\[text\]$'), ''): {
          for (final v in verweiseAus(feld.text, form.instanz)) v.name,
        },
  };
  final dateien = <String, List<BereichDatei>>{};
  final luecken = <String, String>{};
  final sesskey = wert('sesskey');
  BereichDatei eintrag(Map datei, ZielAbruf? abruf) {
    var pfad = '${datei['filepath'] ?? '/'}';
    if (!pfad.startsWith('/')) pfad = '/$pfad';
    if (!pfad.endsWith('/')) pfad = '$pfad/';
    return (pfad: pfad, name: '${datei['filename']}', status: abruf?.status, sha1: abruf?.sha1);
  }

  for (final bereich in bereiche) {
    final feld = '${bereich['target']}'.replaceFirst('id_', '');
    final liste = <BereichDatei>[];
    // Je Liste die Antwort, in der sie stand (die Formularseite oder die
    // Abfrage des Unterordners): Gegen sie wird die url aufgelöst (linkPfad).
    final offen = <(Antwort, List)>[(form, (bereich['list'] as List?) ?? const [])];
    var runden = 0;
    while (offen.isNotEmpty && runden++ < 200) {
      final (antwortDerListe, dateienDerListe) = offen.removeAt(0);
      for (final datei in dateienDerListe.whereType<Map>()) {
        final name = '${datei['filename'] ?? ''}';
        if (name.isEmpty || name == '.') continue; // Verzeichniseinträge ohne Name
        if (datei['type'] == 'folder') {
          if (!unterordner || sesskey == null) {
            luecken[feld] = 'Ordner „$name" nicht gelesen';
            continue;
          }
          try {
            final unter = await moodle.senden('/repository/draftfiles_ajax.php?action=list', [
              MapEntry('itemid', '${bereich['itemid'] ?? ''}'),
              MapEntry('filepath', '${datei['filepath'] ?? '/'}$name/'.replaceAll('//', '/')),
              MapEntry('client_id', '${bereich['client_id'] ?? ''}'),
              MapEntry('sesskey', sesskey),
            ]);
            final j = jsonDecode(unter.text);
            offen.add((unter, ((j as Map)['list'] as List?) ?? const []));
          } catch (_) {
            luecken[feld] = 'Ordner „$name" nicht lesbar';
          }
          continue;
        }
        final url = _listenVerweis(antwortDerListe, datei['url']);
        var abruf = url == null ? null : nachPfad[url.pfad];
        if (abruf == null && url != null) {
          // Eine Datei aus einem Unterordner steht nicht im Formular: einzeln abrufen.
          int? status;
          String? sha;
          try {
            final r = await moodle.lesen(url.pfad);
            status = r.status;
            if (r.status == 200) sha = sha1.convert(r.bytes).toString();
          } on MoodleFehler {
            status = null;
          }
          abruf = (name: url.name, entwurf: url.entwurf, status: status, sha1: sha);
          nachPfad[url.pfad] = abruf;
        }
        liste.add(eintrag(datei, abruf));
      }
    }
    if (offen.isNotEmpty) luecken[feld] = 'zu viele Ordner';
    dateien[feld] = liste;
  }
  return ZielAufnahme(
    abrufe: abrufe,
    feldNamen: feldNamen,
    bereiche: dateien,
    bereichsLuecken: luecken,
    name: wert('name'),
    modul: wert('modulename'),
    kurs: int.tryParse(wert('course') ?? ''),
  );
}

/// Liest das Formular einer Aktivität und ruft jeden Verweis ab. [fehler] nennt den
/// Grund, wenn das Formular selbst nicht lesbar ist.
Future<({String? fehler, List<ZielAbruf> abrufe})> zielLesen(MoodleZugang moodle, int cmid) async {
  final z = await zielAufnahmeLesen(moodle, cmid);
  return (fehler: z.fehler, abrufe: z.abrufe);
}

/// Vergleicht Quelle und Ziel einer Aktivität. [quelle] null heißt: Quellaufnahme fehlt.
AnhangPruefung vergleicheAnhaenge({required List<QuellDatei>? quelle, required List<ZielAbruf> ziel,
    String? formularFehler}) {
  final befunde = <String>[];
  var abweichend = false;
  if (formularFehler != null) befunde.add(formularFehler);
  if (quelle == null) {
    befunde.add('Quellaufnahme fehlt: Vergleich nicht möglich');
    return AnhangPruefung(befunde, vollstaendig: false);
  }

  final namen = <String, Set<String>>{};
  final imManager = <String>{for (final q in quelle) if (q.dateimanager) q.name};
  for (final q in quelle) {
    namen.putIfAbsent(q.name, () => {}).add(q.sha1);
  }
  final gelesen = <String>{};
  // Welcher Quellname zu einem Zielnamen gehört (Moodle-Zähler „ (n)“ eingeschlossen).
  final imZiel = <String>{};
  for (final z in ziel) {
    final quellname = _quellname(z.name, namen);
    if (quellname != null) imZiel.add(quellname);
    if (z.status == null) {
      befunde.add('„${z.name}": Abruf fehlgeschlagen');
      continue;
    }
    if (z.status != 200) {
      abweichend = true;
      if (z.entwurf) {
        befunde.add('„${z.name}": verwaiste Entwurfsadresse (HTTP ${z.status})');
      } else {
        befunde.add('„${z.name}": HTTP ${z.status}');
      }
      continue;
    }
    final erwartet = quellname == null ? null : namen[quellname];
    if (erwartet == null) {
      abweichend = true;
      befunde.add('„${z.name}": fremd, die Quellaufnahme kennt die Datei nicht');
      continue;
    }
    if (erwartet.length > 1) {
      abweichend = true;
      befunde.add('„${z.name}": mehrdeutig, gleicher Name mit verschiedenem Inhalt in der Quelle');
      continue;
    }
    if (z.sha1 != erwartet.single) {
      abweichend = true;
      befunde.add('„${z.name}": geändert, Inhalt weicht von der Quelle ab');
      continue;
    }
    gelesen.add(quellname!);
  }
  for (final name in namen.keys) {
    if (!gelesen.contains(name) && !imZiel.contains(name)) {
      if (!imManager.contains(name)) abweichend = true;
      befunde.add(imManager.contains(name)
          ? 'Prüflücke: „$name" liegt im Dateimanager und ist nicht lesbar'
          : '„$name": fehlend im Ziel');
    }
  }
  return AnhangPruefung(befunde,
      vollstaendig: befunde.isEmpty, abweichend: abweichend, comparedFiles: namen.length);
}

/// Ergebnis beim einmaligen Öffnen einer Sicherungsdatei für das Gegenlesen.
typedef SicherungsQuelle = ({MbzArchiv? archiv, String? grund});

/// Öffnet die Sicherungsdatei, gegen die verglichen wird, genau einmal (Größenprüfung,
/// SHA-256 gegen Start-Inhalt, begrenztes Entpacken). Der Dateiname ist veränderlich, die vor
/// dem Hochladen aufgenommene Quelle hingegen nicht: Ein später ersetztes Archiv kann keinen
/// Vergleich belegen. [grund] nennt, warum es keine Quellaufnahme gibt (Anhänge und Texte).
Future<SicherungsQuelle> sicherungsArchivOeffnen(Vorgaenge vorgaenge, Vorgang vg) async {
  final datei = File(p.join(vorgaenge.ordner, vg.datei));
  if (!await datei.exists()) {
    return (archiv: null, grund: 'Quellaufnahme fehlt; die Sicherungsdatei ist nicht mehr vorhanden');
  }
  final startHash = vg.fingerabdruck?.split('|').first;
  if (startHash == null || !RegExp(r'^[0-9a-f]{64}$').hasMatch(startHash)) {
    return (archiv: null, grund: 'Quellaufnahme ist nicht an den Start-Inhalt gebunden (Inhalts-Hash fehlt)');
  }
  try {
    final archiv = await MbzArchiv.ausDatei(datei, erwarteterSha256: startHash);
    return (archiv: archiv, grund: null);
  } on FileSystemException {
    return (archiv: null, grund: 'Quellaufnahme fehlt; die Sicherungsdatei ist nicht mehr vorhanden');
  } on MbzArchivFehler catch (e) {
    return (
      archiv: null,
      grund: e.art == MbzFehlerArt.sha256Abweichung ? e.meldung : 'Quellaufnahme fehlt (${e.meldung})',
    );
  }
}

/// Prüft die Anhänge der eindeutig zugeordneten Aktivitäten. Liest nur Quelle und
/// Formulare; schreibt nie. Ein bereits geöffnetes [quelle]-Archiv wird wiederverwendet.
Future<AnhangPruefung> anhaengePruefen(
  MoodleZugang moodle,
  Vorgaenge vorgaenge,
  Vorgang vg,
  List<WiederhergestellteAktivitaet> aktivitaeten, {
  SicherungsQuelle? quelle,
}) async {
  final geladen = quelle ?? await sicherungsArchivOeffnen(vorgaenge, vg);
  final archiv = geladen.archiv;
  if (archiv == null) {
    return AnhangPruefung(['Prüflücke: ${geladen.grund}; Anhänge nicht verglichen'], vollstaendig: false);
  }

  final befunde = <String>[];
  var vollstaendig = true;
  var abweichend = false;
  var comparedFiles = 0;
  for (final a in aktivitaeten) {
    final quellDateien = quelldateienAusArchiv(archiv, modul: a.modul, titel: a.titel);
    vorgaenge.pruefeBindung(vg);
    final ziel = await zielLesen(moodle, a.cmid);
    final pruefung = vergleicheAnhaenge(quelle: quellDateien, ziel: ziel.abrufe, formularFehler: ziel.fehler);
    comparedFiles += pruefung.comparedFiles;
    if (!pruefung.vollstaendig) {
      vollstaendig = false;
      abweichend = abweichend || pruefung.abweichend;
      befunde.add('„${a.titel}": ${pruefung.befunde.join('; ')}');
    }
  }
  return AnhangPruefung(befunde,
      vollstaendig: vollstaendig && aktivitaeten.isNotEmpty, abweichend: abweichend, comparedFiles: comparedFiles);
}

/// Wie [sicherungsArchivOeffnen], mit der Prüflücke als fertigem Satz für die Anhangsprüfung
/// und die Reparatur.
Future<({MbzArchiv? archiv, String? luecke})> quelleLaden(Vorgaenge vorgaenge, Vorgang vg) async {
  final q = await sicherungsArchivOeffnen(vorgaenge, vg);
  return (archiv: q.archiv, luecke: q.grund == null ? null : 'Prüflücke: ${q.grund}; Anhänge nicht verglichen');
}
