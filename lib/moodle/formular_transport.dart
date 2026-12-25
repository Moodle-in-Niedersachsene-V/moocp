// Allgemeiner Low-Level-Formular-Transport für Moodle-Schreibwerkzeuge (E2, E37).
//
// Kapselt das Formular-Datenmodell, Abrufen, Nachfordern wiederholter Felder
// (`repeat_elements`), Hochladen in Entwurfsbereiche, Setzen von Editorfeldern
// und Dateibereichen, Absenden (einschließlich `mod_subcourse`-Schutz nach E2
// und SCORM-Schutz), Senden einzelner Formulare/Dienste (ehemals `senden.dart`),
// Zurücklesen (`Probe`, `zuruecklesen`), `FormularAbgelehnt` (E37) sowie
// Pfad- und Editor-Helfer.
//
// Frei von den großen Werkzeug-Abläufen (Aktivität anlegen, Ordner ändern,
// E34-Übergabe) und frei von `formular_lesen.dart`, sodass Fachmodule azyklisch
// allein auf diesem Transport aufsetzen können.

import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../codewarnung.dart';
import 'artbeschreibung/arten.dart' show artbeschreibung;
import 'auswertung.dart';
import 'choice_options.dart';
import 'codeausnahme.dart';
import 'elemente.dart';
import 'formeln.dart';
import 'formular.dart';
import 'gruppen_ausgabe.dart';
import 'lokale_datei.dart';
import 'moodle_zugang.dart';
import 'overall_feedback.dart';
import 'schreibdatensatz.dart';
import 'scorm_schutz.dart';
import 'seb.dart';

export 'formular.dart' show istEntwurfsId;
export 'moodle_antwort.dart' show FormularAbgelehnt, aktionsPfad, linkPfad;
export 'schreibdatensatz.dart' show normalisiert;

String typName(String? typ) =>
    artbeschreibung(typ)?.bezeichnung ?? typ ?? '?';

// ---------------------------------------------------------------------------
// Pfad- und Editor-Helfer
// ---------------------------------------------------------------------------

final attrMuster = RegExp(r'''(src|href)\s*=\s*(["'])(.*?)\2''', dotAll: true);

bool _istDatei(String wert) =>
    wert.contains('/draftfile.php/') ||
    wert.contains('/pluginfile.php/') ||
    wert.startsWith('@@PLUGINFILE@@/');

/// Namen der im Quelltext eingebundenen Dateien.
Set<String> eingebunden(String html) => {
  for (final m in attrMuster.allMatches(html))
    if (_istDatei(m.group(3)!)) dateiname(m.group(3)!.replaceAll('&amp;', '&')),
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
Map<String, Map<String, List<int>>> bereicheIn(String ordner) {
  final wurzel = Directory(p.join(ordner, 'bereiche'));
  if (!wurzel.existsSync()) return {};
  final aus = <String, Map<String, List<int>>>{};
  for (final b in wurzel.listSync().whereType<Directory>()) {
    final dateien = <String, List<int>>{};
    for (final f in b.listSync(recursive: true).whereType<File>()) {
      dateien['/${p.relative(f.path, from: b.path).replaceAll(r'\', '/')}'] = f
          .readAsBytesSync();
    }
    aus[p.basename(b.path)] = dateien;
  }
  return aus;
}

(String, String) _pfadName(String schluessel) {
  final i = schluessel.lastIndexOf('/');
  return (schluessel.substring(0, i + 1), schluessel.substring(i + 1));
}

/// Vergleichbarer Name: Leerraum zusammengefasst.
String nameNormal(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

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

// ---------------------------------------------------------------------------
// Senden an Moodle (ehemals senden.dart, A3, E37)
// ---------------------------------------------------------------------------

/// Refuses a writing request that Moodle (or a filter before it) answered with
/// HTTP 403.
void verbotenAblehnen(Antwort antwort) {
  if (antwort.status == 403) throw FormularAbgelehnt(formularAbgelehnt(403, const []));
}

/// [MoodleZugang.senden] for a change.
Future<Antwort> formularSenden(MoodleZugang moodle, String pfad, Felder formular) async {
  final antwort = await moodle.senden(pfad, formular);
  verbotenAblehnen(antwort);
  return antwort;
}

/// Nur die Vorabprüfungen der hier verwendeten Dienste belegen eine Ablehnung.
/// Moodles external_api::call_external_function prüft Login, sesskey und
/// Parameter vor dem Aufruf. Board (classes/external) und Kanban
/// (change_kanban_content, edit_card_form und edit_column_form) prüfen
/// Kontext und Rechte vor der jeweiligen Änderung.
/// Der Wrapper fängt auch Fehler nach dem Schreiben als error:true ab.
/// invalidrecord ist etwa beim Kanban-Kartenformular auch nach
/// file_save_draft_area_files möglich, vor update_card.
/// Die Fragenkategorien (fragen_kategorie.dart) und die Zufallsfragen
/// (test.dart) nutzen dieselbe Einordnung.
Future<Object?> dienstSchreiben(MoodleZugang moodle, String name, Map<String, Object?> args) async {
  try {
    return await moodle.dienst(name, args);
  } on MoodleFehler catch (x) {
    if (const {
      'servicerequireslogin',
      'invalidsesskey',
      'requireloginerror',
      'invalidparameter',
      'nopermissions',
      'requirecapability',
    }.contains(x.dienstFehlercode)) {
      throw FormularAbgelehnt(x.meldung);
    }
    rethrow;
  }
}

// ---------------------------------------------------------------------------
// Formular abrufen, Felder nachfordern, Dateien hochladen, absenden
// ---------------------------------------------------------------------------

class Formular {
  Formular(this.form, this.felder, this.aktion, this.seite, this.bereiche, this.antwort);
  final dom.Element form;
  final Felder felder;

  /// Die Antwort, aus der das Formular stammt: Adressen darin (etwa die der
  /// Dateien im Dateimanager) werden gegen sie aufgelöst ([linkPfad]).
  final Antwort antwort;

  /// Wohin das Formular gesendet wird (Pfad samt Query).
  final String aktion;
  final Seitenangaben seite;

  /// Dateibereich -> Optionen des Dateimanagers (itemid, list …).
  final Map<String, Map<String, Object?>> bereiche;

  String? get sesskey => wertIn(felder, 'sesskey');
  int? get kurs => int.tryParse(wertIn(felder, 'course') ?? '') ?? seite.kurs;
  String? get modul => wertIn(felder, 'modulename') ?? wertIn(felder, 'qtype');
  String get name =>
      wertIn(felder, 'name') ??
      wertIn(felder, 'name[value]') ??
      wertIn(felder, 'title') ??
      '';
  String? text(String feld) => wertIn(felder, '$feld[text]');
  Set<String> get editoren => {
    for (final e in felder)
      if (e.key.endsWith('[text]'))
        e.key.substring(0, e.key.length - '[text]'.length),
  };
}

/// [mitFeld] wählt unter mehreren Formularen der Seite das, das dieses Feld
/// trägt; fehlt es, bricht die Auswahl ab. Ohne Feldwahl gilt das Hauptformular
/// (E17: die Seite ist maßgeblich, nicht die Reihenfolge der Formulare).
Future<Formular> formularHolen(
  MoodleZugang moodle,
  String adresse, {
  String? mitFeld,
  String? bei404,
}) async {
  final r = await moodle.lesen(adresse);
  // Erst der Status: Eine Fehlerseite trägt eigene Formulare -- etwa den
  // Schalter „Bearbeiten einschalten". Ohne diese Prüfung wurde das erstbeste
  // davon abgeschickt, und die Meldung zeigte auf eine ganz andere Adresse
  // als die, die fehlte.
  if (r.status != 200) {
    if (r.status == 404 && bei404 != null) throw MoodleFehler(bei404);
    throw MoodleFehler(
      'Moodle liefert für $adresse HTTP ${r.status} statt der Seite. Gibt es das '
      'Ziel, ist es für diesen Zweck die richtige Adresse, und darf das in moocp '
      'angemeldete Konto es öffnen? $kontoHinweis',
    );
  }
  final doc = html_parser.parse(r.text);
  final form = mitFeld == null
      ? hauptformular(doc)
      : doc.querySelectorAll('form')
          .where((f) => f.querySelector('[name="$mitFeld"]') != null)
          .firstOrNull;
  if (form == null) {
    if (mitFeld != null) {
      // Nur Feldnamen, keine Inhalte oder Formularwerte (E11).
      final namen = doc.querySelectorAll('form [name]')
          .map((e) => e.attributes['name']!)
          .toSet().take(30).join(', ');
      throw MoodleFehler('Moodle liefert kein Formular mit dem Feld $mitFeld '
          '(Felder: $namen). Nichts geändert.');
    }
    throw MoodleFehler(
      'Moodle liefert kein Bearbeitungsformular (HTTP ${r.status}). Gibt es das '
      'Ziel, und darf das in moocp angemeldete Konto es bearbeiten? $kontoHinweis',
    );
  }
  // Group names leave only through gruppen_ausgabe (#569).
  await gruppennamenImFormular(moodle, form, Seitenangaben.aus(r.text).kurs);
  return _formular(r, form);
}

Formular _formular(Antwort r, dom.Element form) {
  final felder = formularFelder(form);
  final action = form.attributes['action'];
  // Ohne action: der Pfad der Antwort ohne Query, schon ein Moodle-Pfad.
  final aktion = action == null ? r.pfad.split('?').first : aktionsPfad(r, action);
  final seite = Seitenangaben.aus(r.text);
  return Formular(
    form,
    felder,
    aktion,
    seite,
    {
      for (final b in dateibereiche(r.text))
        '${b['target'] ?? ''}'.replaceFirst('id_', ''): b,
    },
    r,
  );
}

/// Moodle did not answer a request for further fields with the form as
/// expected: whether it saved is unclear (E37).
class UnclearFieldRequest extends MoodleFehler {
  UnclearFieldRequest(super.meldung);
}

/// The buttons with which Moodle saves or cancels.
const _saveButtons = {'submitbutton', 'submitbutton2', 'cancel'};

/// Gets further fields into a form without saving (Moodle's `repeat_elements`):
/// presses [button] until the hidden [counter] is at least [atLeast] and returns
/// the form as read again. The values of the form go along unchanged, a save
/// button never.
///
/// Moodle's HTML does not mark such buttons as harmless, so the caller names
/// button and counter. A redirect means Moodle saved after all; like any other
/// unclear outcome it calls [onUnclear] and throws [UnclearFieldRequest].
/// [onUnclear] locks according to E37 and returns the hint about that
/// operation. Nothing is repeated.
Future<Formular> requestMoreFields(
  MoodleZugang moodle,
  Formular form, {
  required String button,
  required String counter,
  required int atLeast,
  required String Function() onUnclear,
}) async {
  if (_saveButtons.contains(button)) {
    throw MoodleFehler('„$button" speichert das Formular und fordert keine Felder an. Nichts gesendet.');
  }
  int count(Formular f) =>
      int.tryParse(wertIn(f.felder, counter) ?? '') ??
      (throw MoodleFehler('Dem Formular fehlt der Zähler $counter. Nichts gespeichert.'));
  var current = form;
  while (count(current) < atLeast) {
    final element = current.form.querySelector('input[name="$button"], button[name="$button"]');
    if (element == null) {
      throw MoodleFehler('Dem Formular fehlt der Knopf $button für weitere Felder. Nichts gespeichert.');
    }
    Never unclear(String what) {
      final hint = onUnclear();
      throw UnclearFieldRequest('Beim Anfordern weiterer Felder $what. Ausgang unklar.\n$hint');
    }

    final Antwort r;
    try {
      // Kein Speichern: Der Knopf holt nur weitere Felder.
      r = await moodle.senden(current.aktion, [...current.felder, MapEntry(button, element.attributes['value'] ?? '')],
          nurNachladen: true);
    } catch (e) {
      if (fehlerfolge(e) != Fehlerfolge.offenHalten) rethrow;
      unclear('kam keine Antwort (${e is MoodleFehler ? e.meldung : e.runtimeType})');
    }
    if (r.status >= 300 && r.status < 400) unclear('hat Moodle weitergeleitet, also doch gespeichert');
    if (r.status >= 500) unclear('antwortete Moodle mit HTTP ${r.status}');
    verbotenAblehnen(r);
    final answerForm = r.status == 200 ? hauptformular(html_parser.parse(r.text)) : null;
    if (answerForm == null) {
      throw MoodleFehler('Moodle liefert nach dem Knopf $button kein Formular (HTTP ${r.status}). '
          'Nichts gespeichert.');
    }
    // Group names leave only through gruppen_ausgabe (#569).
    await gruppennamenImFormular(moodle, answerForm, Seitenangaben.aus(r.text).kurs);
    final next = _formular(r, answerForm);
    if (count(next) <= count(current)) {
      throw MoodleFehler('Der Knopf $button liefert keine weiteren Felder. Nichts gespeichert.');
    }
    current = next;
  }
  return current;
}

/// A form with enough repeated fields for what [settings] ask for: ranges of the
/// overall feedback, answer options of a choice. They are checked first, before
/// any request.
Future<Formular> withRepeatedFields(
  MoodleZugang moodle,
  Formular form,
  Map<String, Object?> settings, {
  required String Function() onUnclear,
}) async {
  if (settings.containsKey(choiceOptionsKey) && hasChoiceOptions(form.form)) {
    return requestMoreFields(moodle, form,
        button: choiceOptionsButton,
        counter: choiceOptionsCounter,
        atLeast: choiceSlotsNeeded(form.form, form.felder, settings[choiceOptionsKey]),
        onUnclear: onUnclear);
  }
  if (!settings.containsKey(overallFeedbackKey)) return form;
  final value = settings[overallFeedbackKey];
  setOverallFeedback(form.form, [...form.felder], value);
  return requestMoreFields(moodle, form,
      button: overallFeedbackButton,
      counter: overallFeedbackCounter,
      atLeast: overallFeedbackBoundaries(value).length,
      onUnclear: onUnclear);
}

/// Lädt eine Datei in einen Entwurfsbereich, wie der Dateiauswahl-Dialog es
/// tut (repository_ajax.php?action=upload). Die Werte stammen aus der
/// Formularseite: itemid aus `<feld>[itemid]` bzw. dem Dateimanager, ctx_id
/// aus M.cfg.contextid, repo_id aus der Liste der Dateiquellen -- die Quelle
/// vom Typ „upload". Deren Nummer ist je Moodle-Installation eine andere
/// (auf der Testinstanz 4), deshalb wird sie gelesen, nicht gesetzt.
///
/// Eine Sicherungsdatei (.mbz) lädt nur die Wiederherstellung hoch ([sicherung]:
/// true, nach der Prüfung des Archivs); jeder andere Aufruf mit einer .mbz bricht
/// ab, bevor etwas gesendet wird (siehe `MoodleZugang.hochladen`).
Future<String> hochladen(
  MoodleZugang moodle,
  Formular f,
  String itemid,
  String pfad,
  String name,
  List<int> bytes, {
  bool sicherung = false,
}) async {
  final kontext = f.seite.kontext, repo = f.seite.upload, sesskey = f.sesskey;
  if (kontext == null || repo == null || sesskey == null) {
    throw MoodleFehler(
      'Im Formular fehlt sesskey, contextid oder der Upload-Dienst.',
    );
  }
  final a = await moodle.hochladen(
    '/repository/repository_ajax.php?action=upload',
    [
      MapEntry('itemid', itemid),
      MapEntry('ctx_id', kontext),
      MapEntry('sesskey', sesskey),
      MapEntry('repo_id', repo),
      MapEntry('savepath', pfad),
      MapEntry('title', name),
    ],
    Anhang('repo_upload_file', name, bytes, mimeTyp(name)),
    sicherung: sicherung,
  );
  final j = jsonDecode(a.text) as Map<String, dynamic>;
  if (j['error'] != null) {
    throw MoodleFehler('Upload von $name abgelehnt: ${j['error']}');
  }
  final url = j['url'] as String?;
  if (url == null || dateiname(url) != name) {
    throw MoodleFehler(
      'Upload von $name: unerwartete Antwort (${j.keys.join(", ")}).',
    );
  }
  return url;
}

/// Entfernt eine Datei aus einem Entwurfsbereich. Gibt es sie nicht,
/// antwortet Moodle mit false -- das ist in Ordnung.
Future<void> _entwurfEntfernen(
  MoodleZugang moodle,
  Formular f,
  String itemid,
  String pfad,
  String name,
) => moodle.senden('/repository/draftfiles_ajax.php?action=delete', [
  MapEntry('itemid', itemid),
  MapEntry('filepath', pfad),
  MapEntry('filename', name),
  MapEntry('sesskey', f.sesskey ?? ''),
]);

/// Setzt den Quelltext eines Editorfelds. Lädt eingebundene Dateien, die
/// noch nicht im Entwurfsbereich liegen oder in [ersetzen] stehen, hoch
/// (gleichnamige vorher entfernt) und ordnet alle Datei-Adressen über den
/// Namen zu -- die Adressen beim Lesen zeigen auf einen anderen
/// Entwurfsbereich. Hochgeladen werden die geprüften Bytes aus [dateien], nie
/// die Datei neu von der Platte (sie könnte nach der Prüfung getauscht sein);
/// fehlt ein Name dort, bricht es ab, bevor etwas hochgeladen ist. [bleiben]:
/// Namen, die schon in der Ablage des Feldes liegen und unverändert bleiben
/// (eine Ablage, die mehrere Seiten teilen, etwa im Wiki): Sie werden weder
/// hochgeladen noch in [dateien] verlangt, ihr Verweis bleibt im Text stehen,
/// und Moodle ordnet ihn beim Speichern der Ablage zu. Gibt den gesetzten
/// Quelltext zurück.
Future<String> feldSetzen(
  MoodleZugang moodle,
  Formular f,
  String feld,
  String html,
  Set<String> ersetzen, {
  required Map<String, List<int>> dateien,
  bool leer = false,
  Set<String> bleiben = const {},
  Set<String> unveraenderteNamen = const {},
}) async {
  final itemid = wertIn(f.felder, '$feld[itemid]');
  if (itemid == null) {
    throw MoodleFehler('Feld $feld hat keinen Entwurfsbereich.');
  }
  final adresse = <String, String>{
    for (final m in attrMuster.allMatches(f.text(feld) ?? ''))
      if (m.group(3)!.contains('/draftfile.php/'))
        dateiname(m.group(3)!.replaceAll('&amp;', '&')): m
            .group(3)!
            .replaceAll('&amp;', '&'),
  };
  final namen = eingebunden(html);
  final hoch = namen
      .where((n) => ersetzen.contains(n) || (!adresse.containsKey(n) && !bleiben.contains(n)))
      .toList();
  final fehlt = [for (final n in hoch) if (!dateien.containsKey(n)) n];
  if (fehlt.isNotEmpty) {
    throw MoodleFehler('Datei ${fehlt.join(", ")} fehlt unter den geprüften Dateien in Feld $feld; nichts hochgeladen.');
  }
  for (final n in hoch) {
    if (!leer) await _entwurfEntfernen(moodle, f, itemid, '/', n);
    adresse[n] = await hochladen(
      moodle,
      f,
      itemid,
      '/',
      n,
      dateien[n]!,
    );
  }
  final neu = html.replaceAllMapped(attrMuster, (m) {
    final wert = m.group(3)!.replaceAll('&amp;', '&');
    if (!_istDatei(wert)) return m.group(0)!;
    if (unveraenderteNamen.contains(dateiname(wert))) return m.group(0)!;
    final ziel = adresse[dateiname(wert)];
    return ziel == null
        ? m.group(0)!
        : '${m.group(1)}=${m.group(2)}$ziel${m.group(2)}';
  });
  setze(f.felder, '$feld[text]', neu);
  return neu;
}

class BereichAenderung {
  BereichAenderung(this.feld, this.lokal, this.stand);
  final String feld;
  final Map<String, List<int>> lokal;
  final Map<String, List<int>> stand;

  List<String> get neu => [
    for (final k in lokal.keys)
      if (!stand.containsKey(k)) k,
  ];
  List<String> get geaendert => [
    for (final k in lokal.keys)
      if (stand.containsKey(k) && !gleicheBytes(lokal[k]!, stand[k]!)) k,
  ];
  List<String> get weg => [
    for (final k in stand.keys)
      if (!lokal.containsKey(k)) k,
  ];
  bool get leer => neu.isEmpty && geaendert.isEmpty && weg.isEmpty;

  String beschreibung() => [
    if (neu.isNotEmpty) 'neu: ${neu.join(", ")}',
    if (geaendert.isNotEmpty) 'ersetzt: ${geaendert.join(", ")}',
    if (weg.isNotEmpty) 'entfernt: ${weg.join(", ")}',
  ].join('; ');
}

Future<void> bereichSetzen(
  MoodleZugang moodle,
  Formular f,
  BereichAenderung b,
) async {
  final opt = f.bereiche[b.feld];
  if (opt == null) {
    throw MoodleFehler(
      'Dateibereich ${b.feld} gibt es im Formular nicht '
      '(vorhanden: ${f.bereiche.keys.join(", ")}).',
    );
  }
  final itemid = '${opt['itemid']}';
  for (final k in [...b.weg, ...b.geaendert]) {
    final (pfad, name) = _pfadName(k);
    await _entwurfEntfernen(moodle, f, itemid, pfad, name);
  }
  for (final k in [...b.geaendert, ...b.neu]) {
    final (pfad, name) = _pfadName(k);
    await hochladen(moodle, f, itemid, pfad, name, b.lokal[k]!);
  }
}

/// Setzt den Namen, je nachdem, wie das Formular ihn führt: einfaches Feld
/// „name" oder „title" (Buchkapitel), oder -- im Abschnittsformular mancher
/// Kursformate -- „name[value]" mit Haken „name[customize]" bzw. dem Haken
/// „usedefaultname". Solange der Standardname angehakt ist, ignoriert Moodle
/// den eingetragenen Namen.
void nameSetzen(dom.Element form, Felder f, String name) {
  bool hat(String n) =>
      form.querySelectorAll('[name]').any((e) => e.attributes['name'] == n);
  if (hat('name[value]')) {
    setze(f, 'name[value]', name);
    f.removeWhere((e) => e.key == 'name[customize]');
    f.add(const MapEntry('name[customize]', '1'));
  } else if (hat('name')) {
    setze(f, 'name', name);
  } else if (hat('title')) {
    setze(f, 'title', name);
  } else {
    throw MoodleFehler('Das Formular hat kein Namensfeld.');
  }
  f.removeWhere((e) => e.key == 'usedefaultname' && e.value != '0');
}

/// Sendet das Formular mit „Speichern" (bei Aktivitäten „Speichern und zum
/// Kurs", das es bei jedem Typ gibt). Erfolg ist eine Umleitung; sonst
/// sammelt die Meldung Moodles Hinweise aus dem Formular. Ist [pruefformular]
/// gesetzt, belegen nur HTTP 403 oder Feldfehler in genau diesem Moodle-Formular
/// eine Ablehnung.
///
/// [aendert]: die Felder, die sich ändern sollen ([geaenderteFelder]). Ohne
/// diese Angabe speichert das Zugang kein Einstellungsformular einer Aktivität.
Future<Antwort> absenden(
  MoodleZugang moodle,
  Formular f, {
  List<String> knoepfe = const ['submitbutton2', 'submitbutton'],
  String? pruefformular,
  Set<String>? aendert,
  Future<Antwort> Function(String pfad, Felder felder, {Set<String>? aendert})? senden,
}) async {
  if (wertIn(f.felder, 'modulename') == 'subcourse') {
    if (targetCourseBlocker(f.form, f.felder) case final blocker?) throw FormularAbgelehnt(blocker);
  }
  scormSpeichernPruefen(f.felder);
  final felder = [...f.felder];
  final knopf = knoepfe
      .map(
        (n) => f.form
            .querySelectorAll('input, button')
            .where((e) => e.attributes['name'] == n)
            .firstOrNull,
      )
      .whereType<dom.Element>()
      .firstOrNull;
  if (knopf != null) {
    felder.add(
      MapEntry(knopf.attributes['name']!, knopf.attributes['value'] ?? ''),
    );
  }
  final antwort = await (senden ?? moodle.senden)(f.aktion, felder, aendert: aendert);
  if (moodle.umleitungsziel(antwort) != null) return antwort;
  final d = html_parser.parse(antwort.text);
  if (pruefformular != null && antwort.status != 403) {
    final formular = d.querySelectorAll('form.mform').where(
      (f) => f.querySelector('input[type="hidden"][name="$pruefformular"]') != null,
    ).firstOrNull;
    final feldfehler = formular?.querySelectorAll('.fitem.has-danger .invalid-feedback[id^="id_error_"]');
    if (antwort.status != 200 || feldfehler == null || !feldfehler.any((e) => e.text.trim().isNotEmpty)) {
      throw MoodleFehler('Moodle antwortete beim Speichern mit HTTP ${antwort.status}. Der Schreibausgang ist unklar.');
    }
  }
  // Jede Meldung mit dem Feld, zu dem sie gehört -- „Erforderlich" allein
  // sagt nicht, was fehlt.
  final meldungen = <String>{};
  for (final e in d.querySelectorAll(
    '.invalid-feedback, .form-control-feedback, .error, .alert-danger',
  )) {
    final text = e.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (text.isEmpty) continue;
    var zeile = e.parent;
    while (zeile != null && !zeile.classes.contains('fitem')) {
      zeile = zeile.parent;
    }
    final feld =
        zeile
            ?.querySelector('.col-form-label')
            ?.text
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim() ??
        '';
    final name = zeile?.querySelector('[name]')?.attributes['name'];
    meldungen.add(
      feld.isEmpty ? text : '„$feld"${name == null ? '' : ' ($name)'}: $text',
    );
  }
  final meldung = formularAbgelehnt(antwort.status, meldungen);
  // Ab 500 weiß niemand, ob der Server vorher gespeichert hat.
  throw antwort.status >= 500
      ? MoodleFehler(meldung)
      : FormularAbgelehnt(meldung);
}

/// Die Meldung, wenn Moodle ein Formular nicht annimmt. Bei HTTP 403 ohne
/// Hinweise aus dem Formular kann es Moodle selbst gewesen sein (ein Recht
/// fehlt) oder ein Filter vor der Instanz, der Formulare mit bestimmten
/// Inhalten abweist -- auf der Testinstanz etwa srcdoc und <script> in
/// Abschnitt und Buchkapitel (elemente.dart). Die Antwort selbst sagt dann
/// nichts Brauchbares. Gibt sich der Filter als Cloudflare zu erkennen
/// (Prüfung oder Sperre), kommt es gar nicht bis hier (SchutzPruefung,
/// moodle_zugang.dart).
String formularAbgelehnt(int status, Iterable<String> meldungen) =>
    'Moodle hat das Formular nicht angenommen (HTTP $status)'
    '${meldungen.isNotEmpty
        ? ': ${meldungen.join(' | ')}'
        : status == 403
        ? ': abgelehnt von Moodle, weil ein Recht '
              'fehlt, oder von einem Filter vor der Instanz, der Formulare mit bestimmten Inhalten abweist'
        : ''}';

// ---------------------------------------------------------------------------
// Rückleseprobe und Füllen
// ---------------------------------------------------------------------------

class Probe {
  final List<String> abweichend = [];
  final List<String> nichtGeprueft = [];
  int gleich = 0;
  int gesamt = 0;

  void pruefe(bool ok, String was) {
    gesamt++;
    if (ok) {
      gleich++;
    } else {
      abweichend.add(was);
    }
  }

  bool get ok => abweichend.isEmpty;
  String get text =>
      'Rückleseprobe (verified: $ok): $gleich von $gesamt Prüfungen gleich'
      '${abweichend.isEmpty ? '' : ' -- ABWEICHEND: ${abweichend.join("; ")}'}';
}

/// Schmale Sicht auf ein aus Moodle gelesenes Formular für [zuruecklesen],
/// damit der Formular-Transport nicht von `formular_lesen.dart` abhängt.
abstract interface class GelesenerStand {
  String? get name;
  String get ordner;
  Iterable<({String feld, String html})> get textFelder;
  Iterable<({String feld, Iterable<String> dateipfade})> get bereichsPfade;
  List<Einstellung> get einstellungen;
}

Future<Probe> zuruecklesen(
  GelesenerStand g, {
  required Map<String, String> felder,
  required Map<String, List<int>> dateien,
  required Map<String, Map<String, List<int>>> bereiche,
  required List<Gesetzt> einstellungen,
  String? name,
  bool wieEditor = false,
}) async {
  final probe = Probe();
  // [wieEditor]: Die Lehrkraft hat im Browser gespeichert, und dessen Editor
  // schreibt Gleichwertiges anders auf (wieImEditor).
  // Abschließender Leerraum (insbesondere ein Zeilenumbruch am Dateiende) wird
  // beim Vergleich ignoriert: Moodle kürzt ihn bei Fragen (questiontext u. a.)
  // beim Speichern, während Aktivitäten ihn teils behalten; für HTML hat er
  // keine Bedeutung.
  final vergleich = wieEditor
      ? wieImEditor
      : (String s) => normalisiert(s).trimRight();
  if (name != null) {
    probe.pruefe(
      nameNormal(g.name ?? '') == nameNormal(name),
      'Name (gelesen „${g.name}")',
    );
  }
  for (final e in felder.entries) {
    final gelesen =
        g.textFelder.where((x) => x.feld == e.key).firstOrNull?.html ?? '';
    probe.pruefe(
      vergleich(gelesen) == vergleich(e.value),
      'Quelltext ${e.key}',
    );
  }
  for (final e in dateien.entries) {
    final f = File(p.join(g.ordner, 'dateien', e.key));
    probe.pruefe(
      await f.exists() && gleicheBytes(await f.readAsBytes(), e.value),
      'Datei ${e.key}',
    );
  }
  for (final b in bereiche.entries) {
    for (final d in b.value.entries) {
      final f = File(
        p.joinAll([
          g.ordner,
          'bereiche',
          b.key,
          ...d.key.split('/').where((s) => s.isNotEmpty),
        ]),
      );
      probe.pruefe(
        await f.exists() && gleicheBytes(await f.readAsBytes(), d.value),
        'bereiche/${b.key}${d.key}',
      );
    }
    final gelesen = g.bereichsPfade.where((x) => x.feld == b.key).firstOrNull;
    final zuviel =
        gelesen?.dateipfade.where((k) => !b.value.containsKey(k)).toList() ??
        const [];
    probe.pruefe(
      zuviel.isEmpty,
      'bereiche/${b.key}: zusätzlich ${zuviel.join(", ")}',
    );
  }
  for (final s in einstellungen) {
    final gelesen = g.einstellungen.where((e) => e.schluessel == s.schluessel).firstOrNull;
    final w = gelesen?.wert ?? '';
    probe.pruefe(
      s.auswahlwert != null
          ? gelesen?.auswahlwert == s.auswahlwert
          : gelesen?.optionen != null ? w == s.nachher
          : s.erwartet.every((t) => w.toLowerCase().contains(t.toLowerCase())),
      'Einstellung ${s.label} (erwartet ${s.nachher}, gelesen $w)',
    );
  }
  return probe;
}

/// Die Art mit einer Paketdatei: [dateien] („/name“) ist genau eine davon.
void paketPruefen(String typ, Map<String, List<int>> dateien) {
  final paket = artbeschreibung(typ)!.paket!;
  final namen = dateien.keys.toList();
  if (namen.length != 1 || namen.single.lastIndexOf('/') != 0 || !namen.single.toLowerCase().endsWith(paket.endung)) {
    throw MoodleFehler('${typName(typ)}: In bereiche/${paket.feld}/ muss genau eine ${paket.endung}-Datei liegen '
        '(dort: ${namen.isEmpty ? 'keine' : namen.join(', ')}). Nichts geschrieben.');
  }
}

CodeBefund paketBefund(String pfad, String ordner) =>
    CodeBefund(CodeRegel.lernpaket, '$pfad: Lernpaket (ZIP) mit Code', ordner: ordner);

/// Liest den Inhalt eines Quellordners für ein neues Objekt und prüft, dass
/// jede eingebundene Datei da ist. Elementdateien bekommen dabei [kopf]
/// (elemente.dart). Code und Elemente, die gegen die Regeln für Code und
/// Elemente (E22) verstoßen, gehen einmal an [codeSchranke]: Ohne Codeausnahme
/// bricht sie ab, bevor etwas an Moodle geht.
Future<({
  Map<String, String> felder,
  Map<String, Map<String, List<int>>> bereiche,
  Map<String, List<int>> dateien,
})>
quelleLesen(String? quelle, {required String kopf, String? modul}) async {
  if (quelle == null) {
    return (felder: <String, String>{}, bereiche: <String, Map<String, List<int>>>{}, dateien: <String, List<int>>{});
  }
  final felder = felderIn(quelle);
  formelnPruefen(felder);
  final ordnerName = p.basename(quelle);
  final befunde = [
    ...codeImTextBefunde(felder, ort: (k) => '$ordnerName/$k.html', ordner: ordnerName, modul: modul),
  ];
  // Code a package brings along is a finding too (E43); a wrong file is refused
  // before anyone is asked.
  if (artbeschreibung(modul)?.paket case final paket? when paket.mitCode) {
    final dateien = bereicheIn(quelle)[paket.feld] ?? const <String, List<int>>{};
    paketPruefen(modul!, dateien);
    befunde.add(paketBefund('$ordnerName/bereiche/${paket.feld}${dateien.keys.single}', ordnerName));
  }
  final fehlend = {
    for (final h in felder.values)
      for (final n in eingebunden(h))
        if (!File(lokaleDatei(p.join(quelle, 'dateien'), n)).existsSync()) n,
  };
  if (fehlend.isNotEmpty) {
    throw MoodleFehler(
      'Im Quelltext eingebunden, aber nicht in dateien/: ${fehlend.join(", ")}',
    );
  }
  befunde.addAll(elementeVorbereiten(quelle, felder, kopf));
  final dateien = {
    for (final h in felder.values)
      for (final n in eingebunden(h))
        n: File(lokaleDatei(p.join(quelle, 'dateien'), n)).readAsBytesSync(),
  };
  final bereiche = bereicheIn(quelle);
  final elemente = {
    for (final h in felder.values)
      for (final r in elementRahmen(h)) r.datei,
  };
  befunde.addAll(dateienBefunde({
    for (final e in dateien.entries)
      if (!elemente.contains(e.key)) '$ordnerName/dateien/${e.key}': e.value,
    for (final b in bereiche.entries)
      for (final d in b.value.entries) '$ordnerName/bereiche/${b.key}${d.key}': d.value,
  }, ordner: ordnerName));
  await codeSchranke(befunde, codeMeldung);
  return (felder: felder, bereiche: bereiche, dateien: dateien);
}

/// Füllt ein frisch geholtes Formular mit Einstellungen, Name, Editorfeldern
/// und Dateibereichen aus einem Quellordner. Einstellungen zuerst: Unbekanntes
/// bricht ab, bevor etwas hochgeladen ist.
Future<(Map<String, String>, List<Gesetzt>)> formularFuellen(
  MoodleZugang moodle,
  Formular f, {
  Map<String, String> felder = const {},
  required Map<String, List<int>> dateien,
  Map<String, Map<String, List<int>>> bereiche = const {},
  Map<String, Object?> einstellungen = const {},
  String? name,
  String was = 'Formular',
}) async {
  gruppierungPruefen(f.form, einstellungen['groupingid'], f.kurs);
  final gesetzt = einstellungenSetzen(f.form, f.felder, einstellungen);
  if (name != null) nameSetzen(f.form, f.felder, name);
  sebPruefen(f.felder, bereiche.keys);
  final geschrieben = <String, String>{};
  for (final e in felder.entries) {
    if (!f.editoren.contains(e.key)) {
      if (e.value.trim().isEmpty) continue;
      throw MoodleFehler(
        'Feld ${e.key} gibt es in $was nicht (Felder: ${f.editoren.join(", ")}).',
      );
    }
    geschrieben[e.key] = await feldSetzen(
      moodle,
      f,
      e.key,
      e.value,
      const {},
      dateien: dateien,
      leer: true,
    );
  }
  for (final b in bereiche.entries) {
    await bereichSetzen(moodle, f, BereichAenderung(b.key, b.value, const {}));
  }
  return (geschrieben, gesetzt);
}
