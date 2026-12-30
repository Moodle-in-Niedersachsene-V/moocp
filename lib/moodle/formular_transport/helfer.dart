// Pfad-, Datei-, Vergleichs- und Editor-Helfer für den Formular-Transport.

import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../artbeschreibung/arten.dart' show artbeschreibung;
import '../auswertung.dart';
import '../formular.dart';
import '../lokale_datei.dart';
import '../moodle_antwort.dart';

String typName(String? typ) =>
    artbeschreibung(typ)?.bezeichnung ?? typ ?? '?';

final attrMuster = RegExp(r'''(src|href)\s*=\s*(["'])(.*?)\2''', dotAll: true);

bool istDatei(String wert) =>
    wert.contains('/draftfile.php/') ||
    wert.contains('/pluginfile.php/') ||
    wert.startsWith('@@PLUGINFILE@@/');

/// Namen der im Quelltext eingebundenen Dateien.
Set<String> eingebunden(String html) => {
  for (final m in attrMuster.allMatches(html))
    if (istDatei(m.group(3)!)) dateiname(m.group(3)!.replaceAll('&amp;', '&')),
};

/// Der Quelltext für die Zwischenablage der Übergabe: Eigene Dateien stehen
/// darin als Adresse im Entwurfsbereich der App, die im Formular des Browsers
/// nichts gilt -- dort hat es einen eigenen. Als `@@PLUGINFILE@@/<name>` ordnet
/// Moodle sie beim Speichern der Datei gleichen Namens zu, die das Formular
/// ohnehin mitbringt. Adressen auf pluginfile.php zeigen auf Dateien anderswo
/// und bleiben.
String fuerBrowser(String html) => html.replaceAllMapped(attrMuster, (m) {
  final wert = m.group(3)!.replaceAll('&amp;', '&');
  if (!wert.contains('/draftfile.php/')) return m.group(0)!;
  return '${m.group(1)}=${m.group(2)}@@PLUGINFILE@@/${dateiname(wert)}${m.group(2)}';
});

/// Der Quelltext so, wie ihn ein Editor im Browser gleichwertig schreibt:
/// Speichert die Lehrkraft nach einer Übergabe, ordnet TinyMCE die Attribute um
/// und setzt Zeilenumbrüche zwischen Absätze (gemessen am Abschnitt). Hier
/// zählt deshalb nur die Bedeutung: Elemente mit sortierten Attributen, Text
/// mit zusammengefasstem Leerraum, in `<pre>` Zeichen für Zeichen. Leerraum
/// zwischen zwei Tags fällt weg.
String wieImEditor(String html) {
  final b = StringBuffer();
  void knoten(dom.Node n, bool pre) {
    if (n is dom.Text) {
      final t = pre ? n.text : n.text.replaceAll(RegExp(r'\s+'), ' ');
      if (pre || t.trim().isNotEmpty) b.write(t);
    } else if (n is dom.Element) {
      // Eine eigene Datei als Entwurfsadresse oder als @@PLUGINFILE@@ ist
      // dieselbe: Übergeben wird die eine, zurück kommt die andere.
      String wert(String w) => w.contains('/draftfile.php/')
          ? '@@PLUGINFILE@@/${dateiname(w.replaceAll('&amp;', '&'))}'
          : w;
      final attrs = [
        for (final e in n.attributes.entries) '${e.key}="${wert(e.value)}"',
      ]..sort();
      b.write('<${n.localName}${attrs.map((a) => ' $a').join()}>');
      for (final c in n.nodes) {
        knoten(c, pre || n.localName == 'pre');
      }
      b.write('</${n.localName}>');
    }
  }

  for (final n in html_parser.parseFragment(html).nodes) {
    knoten(n, false);
  }
  return b.toString();
}

/// Größte Datei, die in der Freigabe noch zeilenweise verglichen wird.
const int _vergleichGrenze = 256 * 1024;

/// Der Inhalt als Text, oder null, wenn es keiner ist: Nullbytes oder kein
/// gültiges UTF-8 heißt Bilddatei, Schrift, Archiv -- dort zeigt ein
/// Zeilenvergleich nichts. Zeilenenden werden angeglichen, sonst stünde eine
/// Datei mit CRLF komplett als geändert da.
String? alsText(List<int> b) {
  if (b.length > _vergleichGrenze || b.contains(0)) return null;
  try {
    return utf8.decode(b).replaceAll('\r\n', '\n');
  } on FormatException {
    return null;
  }
}

bool gleicheBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String mimeTyp(String name) => switch (p.extension(name).toLowerCase()) {
  '.svg' => 'image/svg+xml',
  '.png' => 'image/png',
  '.jpg' || '.jpeg' => 'image/jpeg',
  '.gif' => 'image/gif',
  '.webp' => 'image/webp',
  '.pdf' => 'application/pdf',
  '.xml' => 'text/xml',
  _ => 'application/octet-stream',
};

String imArbeitsordner(String ordner, String arbeitsordner) {
  // Relativ heißt: relativ zum Arbeitsordner, nicht zum Startordner der App.
  final ao = echterPfad(arbeitsordner);
  final q = echterPfad(p.isAbsolute(ordner) ? ordner : p.join(ao, ordner));
  if (!p.isWithin(ao, q)) {
    throw MoodleFehler(
      'Gesperrt: Der Ordner muss im Arbeitsordner liegen ($arbeitsordner).',
    );
  }
  return q;
}

/// Liest eine Textdatei aus dem Arbeitsordner. Fehlt sie, sagt die Meldung
/// das, statt als „unerwarteter Fehler" mit Stack-Trace zu enden.
Future<String> dateiAusArbeitsordner(String datei, String arbeitsordner) async {
  final pfad = imArbeitsordner(datei, arbeitsordner);
  final f = File(pfad);
  if (!f.existsSync()) {
    throw MoodleFehler(
      'Die Datei $pfad gibt es nicht. Nach einem Neustart der App ist der Arbeitsordner leer -- '
      'dann die Datei neu schreiben.',
    );
  }
  return f.readAsString(encoding: utf8);
}

/// Editorfelder eines Ordners: `<feld>.html` -> Quelltext. Nicht dazu gehören
/// die Vorschauen und das in .stand abgelegte Formular.
///
/// Zeilenenden werden LF. Zurückgelesen kommt immer LF: Der HTML-Parser
/// macht aus CRLF und einzelnem CR ein LF, wie der HTML-Standard es verlangt.
/// Eine auf Windows geschriebene Datei (CRLF) fiele sonst in der
/// Rückleseprobe durch, und beim Ändern zeigte der Zeilenvergleich jede Zeile
/// als neu. Bedeutung hat CR im HTML keine, auch nicht in <pre>.
Map<String, String> felderIn(String ordner) {
  final d = Directory(ordner);
  if (!d.existsSync()) return {};
  return {
    for (final f in d.listSync().whereType<File>())
      if (f.path.endsWith('.html') && p.basename(f.path) != 'formular.html')
        p.basenameWithoutExtension(f.path): f
            .readAsStringSync(encoding: utf8)
            .replaceAll('\r\n', '\n')
            .replaceAll('\r', '\n'),
  };
}

/// Dateibereiche eines Ordners: Feld -> {„/pfad/name" -> Bytes}.
Map<String, Map<String, List<int>>> bereicheIn(String ordner, {String? workingFolder}) {
  String checkedPath(String path) =>
      workingFolder == null ? path : imArbeitsordner(path, workingFolder);
  final wurzel = Directory(p.join(ordner, 'bereiche'));
  if (!wurzel.existsSync()) return {};
  checkedPath(wurzel.path);
  final aus = <String, Map<String, List<int>>>{};
  for (final b in wurzel.listSync().whereType<Directory>()) {
    checkedPath(b.path);
    final dateien = <String, List<int>>{};
    for (final f in b.listSync(recursive: true).whereType<File>()) {
      dateien['/${p.relative(f.path, from: b.path).replaceAll(r'\', '/')}'] = File(checkedPath(f.path))
          .readAsBytesSync();
    }
    aus[p.basename(b.path)] = dateien;
  }
  return aus;
}

(String, String) pfadName(String schluessel) {
  final i = schluessel.lastIndexOf('/');
  return (schluessel.substring(0, i + 1), schluessel.substring(i + 1));
}

/// Vergleichbarer Name: Leerraum zusammengefasst.
String nameNormal(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Der sichtbare Text von [html] in der Form von [nameNormal].
String htmlName(String html) => nameNormal(html_parser.parseFragment(html).text ?? '');

/// Prüft den Namen, den das Modell nennt, gegen den in Moodle. So trifft eine
/// vertauschte Nummer nicht das Falsche.
void nameBestaetigen(String erwartet, String tatsaechlich, String was) {
  if (nameNormal(erwartet) != nameNormal(tatsaechlich)) {
    throw MoodleFehler(
      'Abgebrochen, nichts geändert: $was heißt in Moodle „$tatsaechlich", nicht '
      '„$erwartet". Nummer und Namen prüfen (kurs_uebersicht).',
    );
  }
}

/// Das Hauptformular aus dem gespeicherten Stand (`.stand`-Ordner); null, wenn es fehlt.
dom.Element? gespeichertesFormular(String stand) {
  final datei = File(p.join(stand, 'formular.html'));
  return datei.existsSync()
      ? hauptformular(html_parser.parse(datei.readAsStringSync()))
      : null;
}
