import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:html/dom.dart' as dom;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../freigabe.dart';
import 'formular.dart';
import 'formular_kontrolle.dart';
import 'formular_lesen.dart';
import 'image_size.dart';
import 'kurs.dart';
import 'learningmap_checks.dart';
import 'lernlandkarte_entwurf.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'formular_transport.dart';
import 'schreibdatensatz.dart';

part 'lernlandkarte_aendern.dart';
part 'lernlandkarte_schreiben.dart';

/// The names of the activities the map's places link to, as Moodle shows them.
/// Each has to be an activity of course [kurs] with the stated name.
Map<int, String> mapTargetNames(Iterable<MapPlace> places, KursStruktur struktur, int kurs, {Set<int>? missing}) {
  final names = <int, String>{};
  for (final MapPlace(:id, :activity) in places) {
    if (activity == null) continue;
    final found = struktur.nachCmid[activity.cmid];
    if (found?.modul == 'learningmap') {
      throw MoodleFehler(
        'Ziel von $id: cmid ${activity.cmid} ist eine Lernlandkarte; eine Lernlandkarte kann kein Ziel sein',
      );
    }
    if (found == null) {
      // With [missing], a cmid without an activity is collected there instead.
      if (missing != null) {
        missing.add(activity.cmid);
        continue;
      }
      throw MoodleFehler('Ziel von $id: cmid ${activity.cmid} ist keine vorhandene Aktivität in Kurs $kurs');
    }
    if (nameNormal(found.name) != nameNormal(activity.name)) {
      throw MoodleFehler(
        'Ziel von $id: cmid ${activity.cmid} heißt in Moodle „${found.name}", nicht „${activity.name}"',
      );
    }
    names[activity.cmid] = found.name;
  }
  return names;
}

/// Whether [stored] is the background image the app sent: the same bytes, or
/// what Moodle makes of them on upload ([turnedUprightByMoodle]).
bool mapImageKept(List<int> sent, List<int> stored) => gleicheBytes(sent, stored) || turnedUprightByMoodle(sent, stored);

String _placestoreStruktur(Object? daten) {
  if (daten is Map) {
    final objekt = daten;
    final keys = objekt.keys.map((k) => '$k').toList()..sort();
    return keys
        .map((k) {
          final wert = objekt[k];
          final art = wert is List
              ? 'Liste(${wert.length})'
              : wert is Map
              ? 'Objekt'
              : wert?.runtimeType.toString() ?? 'null';
          return '$k:$art';
        })
        .join(', ');
  }
  if (daten is List) return 'Liste mit ${daten.length} Einträgen';
  return daten?.runtimeType.toString() ?? 'null';
}

/// Das Ziel eines Kartenorts als cmid. Moodle speichert `linkedActivity` je
/// nach Weg als Zahl oder als Zeichenkette („123"); ohne Ziel steht `null`
/// oder eine leere Zeichenkette. Alles andere gilt als ohne lesbares Ziel.
int? ortsziel(Object? linkedActivity) => switch (linkedActivity) {
  final num n => n.toInt(),
  final String s => int.tryParse(s.trim()),
  _ => null,
};

/// Verknüpfung eines Kartenorts, wie aktivitaet_lesen sie aus den gelesenen
/// Daten feststellt (Werkzeugausgabe, keine Ableitung der KI).
///
/// fehlend: kein Ziel gesetzt (Moodle speichert „(keine)" als 0 oder lässt es weg).
/// verknüpft: zeigt auf eine Aktivität dieses Kurses.
/// fremd: zeigt auf eine Aktivität eines anderen Kurses oder auf eine cmid,
/// die es im Kurs nicht gibt.
/// nicht prüfbar: das Ziel ist nicht lesbar, oder die Kursstruktur fehlt.
///
/// Ob das Ziel zum vorgesehenen Ziel passt, sagt das Werkzeug nicht: Dafür
/// braucht es die Quellkarte (lernlandkarte_zielkontext).
enum OrtVerknuepfung {
  verknuepft('verknüpft'),
  fehlend('fehlend'),
  fremd('fremd'),
  nichtPruefbar('nicht prüfbar');

  const OrtVerknuepfung(this.bezeichnung);
  final String bezeichnung;
}

/// Der Stand je Ziel-cmid: verknüpft oder fremd, je nachdem ob die cmid im
/// Kurs liegt. Ohne Kursstruktur ([kursCmids] null) ist nichts prüfbar.
Map<int, OrtVerknuepfung> zielStatusVon(Iterable<int> ziele, Set<int>? kursCmids) => {
  for (final cmid in ziele)
    cmid: kursCmids == null
        ? OrtVerknuepfung.nichtPruefbar
        : kursCmids.contains(cmid)
        ? OrtVerknuepfung.verknuepft
        : OrtVerknuepfung.fremd,
};

/// Die Verknüpfung eines Orts mit seinem [linkedActivity]-Wert, anhand des
/// Stands aus [zielStatusVon]. Ein Ziel, das im Stand fehlt, ist nicht prüfbar.
OrtVerknuepfung ortVerknuepfung(
  Object? linkedActivity,
  Map<int, OrtVerknuepfung> zielStatus,
) {
  if (linkedActivity == null ||
      (linkedActivity is String && linkedActivity.trim().isEmpty)) {
    return OrtVerknuepfung.fehlend;
  }
  final ziel = ortsziel(linkedActivity);
  if (ziel == null) return OrtVerknuepfung.nichtPruefbar;
  if (ziel == 0) return OrtVerknuepfung.fehlend;
  return zielStatus[ziel] ?? OrtVerknuepfung.nichtPruefbar;
}

/// Die gespeicherten Kartendaten aus dem Lernlandkarten-Formular.
///
/// SVG und Ortsdaten bleiben unverändert erhalten; die abgeleiteten Angaben
/// helfen beim Prüfen von Wegen und Aktivitätsverknüpfungen.
Map<String, Object?>? lernlandkarteLesen(dom.Element form) {
  final svgcode = form.querySelector('textarea[name="svgcode"]')?.text;
  final placestore = form
      .querySelector('input[name="placestore"]')
      ?.attributes['value'];
  if (svgcode == null || placestore == null) return null;
  Object? daten;
  try {
    daten = jsonDecode(placestore);
  } on FormatException catch (e) {
    final signatur = placestore.trimLeft().runes.take(24).map((r) {
      if ('{}[]:,"'.runes.contains(r)) return String.fromCharCode(r);
      if (r >= 48 && r <= 57) return '0';
      if ((r >= 65 && r <= 90) || (r >= 97 && r <= 122)) return 'a';
      if (r == 32 || r == 9 || r == 10 || r == 13) return ' ';
      return '?';
    }).join();
    throw MoodleFehler(
      'Das placestore-Format der Lernlandkarte ist kein gültiges JSON '
      '(Parserposition ${e.offset ?? -1} von ${placestore.length}; Signatur: $signatur).',
    );
  }
  final defaults =
      daten is Map<String, dynamic> &&
      daten['mapid'] is String &&
      daten['editmode'] is bool;
  final orte = daten is Map<String, dynamic>
      ? daten['places'] ?? (defaults ? const [] : null)
      : null;
  final wege = daten is Map<String, dynamic>
      ? daten['paths'] ?? (defaults ? const [] : null)
      : null;
  final startorte = daten is Map<String, dynamic>
      ? daten['startingplaces'] ?? const []
      : null;
  final zielorte = daten is Map<String, dynamic>
      ? daten['targetplaces'] ?? const []
      : null;
  if (daten is! Map<String, dynamic> ||
      orte is! List ||
      wege is! List ||
      startorte is! List ||
      zielorte is! List) {
    final struktur = _placestoreStruktur(daten);
    throw MoodleFehler(
      'Das placestore-Format der Lernlandkarte ist unbekannt (JSON-Struktur: $struktur).',
    );
  }
  final speicher = Map<String, dynamic>.from(daten)
    ..['places'] = orte
    ..['paths'] = wege
    ..['startingplaces'] = startorte
    ..['targetplaces'] = zielorte;
  return {
    'svgcode': svgcode,
    'orte': orte,
    'wege': wege,
    'startorte': startorte,
    'zielorte': zielorte,
    'placestore': speicher,
  };
}

/// Prüft, ob eine Ortskennung als Start oder Ziel der Karte markiert ist.
String? lernlandkarteRolle(Map karte, String id) {
  final start = (karte['startingplaces'] as List?)?.contains(id) ?? false;
  final ziel = (karte['targetplaces'] as List?)?.contains(id) ?? false;
  if (start && ziel) return 'Start- und Zielort';
  if (start) return 'Startort';
  if (ziel) return 'Zielort';
  return null;
}

/// Kennungen der Orte mit Ziel. Ein Ziel ist eine Nummer ungleich 0 oder, in
/// aufbereiteten Ständen, eine nicht leere Angabe (Modul, Titel).
Set<String> verknuepfteOrte(Iterable<Map> orte) => {
  for (final ort in orte)
    if ((ort['linkedActivity'] is List &&
            (ort['linkedActivity'] as List).isNotEmpty) ||
        (ortsziel(ort['linkedActivity']) ?? 0) != 0)
      '${ort['id']}',
};

/// Entfernt Ortsbeschriftungen für eine reine Darstellung. Ohne [nurOrte]
/// gehen alle weg; mit [nurOrte] nur die der genannten Orte (Kennungen wie in
/// `placestore`), alle anderen Beschriftungen bleiben Teil des Vergleichs. Die
/// Schreibprüfung verwendet stattdessen den engeren Vergleich
/// [_gleicheSvgMitNeubeschriftungen].
String? ohneOrtsbeschriftung(Object? svg, {Set<String>? nurOrte}) =>
    svg is String
    ? _openEmptyLabels(svg).replaceAllMapped(
        RegExp(r'(<(?:title|text) id="(title|text)([^"]*)"[^>]*>)[^<]*'),
        (m) => nurOrte == null || nurOrte.contains(m[3]) ? m[1]! : m[0]!,
      )
    : null;

/// Fingerabdruck des lesbaren Formularinhalts einer Lernlandkarte, einschließlich
/// Beschreibung, nativer Einstellungen und heruntergeladener Dateiinhalte.
/// Null bedeutet eine ausdrückliche Prüflücke.
/// With [ignoreCompletionRules], completion-rule settings that Moodle freezes
/// once learner completions exist are excluded from the fingerprint. With
/// [ignoreGradePass], `gradepass` (which Moodle freezes alongside pass-grade
/// completion) is excluded as well.
String? formularInhaltsstand(
  FormularGelesen f, {
  bool ignoreCompletionRules = false,
  bool ignoreGradePass = false,
}) {
  if (f.modul == null ||
      f.kurs == null ||
      f.name == null ||
      f.fehlend.isNotEmpty ||
      f.bereiche.any((b) => b.nichtGelesen.isNotEmpty)) {
    return null;
  }
  final dateien = <String, String>{};
  for (final wurzel in ['dateien', 'bereiche']) {
    final ordner = Directory(p.join(f.ordner, wurzel));
    if (!ordner.existsSync()) continue;
    for (final datei in ordner.listSync(recursive: true).whereType<File>()) {
      dateien['$wurzel/${p.relative(datei.path, from: ordner.path)}'] = sha256
          .convert(datei.readAsBytesSync())
          .toString();
    }
  }
  // Jedes Textfeld kann Dateien tragen, deren Adresse sich je Abruf ändert.
  return normalisiert(jsonEncode({
    'name': f.name,
    'modul': f.modul,
    'felder': [
      for (final feld in f.felder)
        if (feld.feld != 'svgcode' && feld.feld != 'placestore')
          [feld.feld, feld.html],
    ],
    'editorFormate': f.editorFormate,
    'einstellungen': {
      for (final e in f.einstellungen)
        if (!{'visible', 'backgroundfile', 'svgcode'}.contains(e.schluessel) &&
            !(ignoreCompletionRules && isCompletionRuleSetting(e.schluessel)) &&
            !(ignoreGradePass && e.schluessel == 'gradepass'))
          e.schluessel: e.wert,
    },
    'dateien': dateien,
    'bereiche': [
      for (final b in f.bereiche)
        [
          b.feld,
          b.label,
          for (final e in b.dateien.entries) [e.key, e.value.bytes],
        ],
    ],
  }));
}

bool _gleicheFelder(FormularGelesen vorher, FormularGelesen nachher) {
  final a = {
    for (final f in vorher.felder)
      if (f.feld != 'svgcode' && f.feld != 'placestore')
        f.feld: _vergleichHtml(f.feld, f.html),
  };
  final b = {
    for (final f in nachher.felder)
      if (f.feld != 'svgcode' && f.feld != 'placestore')
        f.feld: _vergleichHtml(f.feld, f.html),
  };
  return const JsonEncoder().convert(a) == const JsonEncoder().convert(b);
}

/// Moodle vergibt den Entwurfsbereich beim Lesen neu; Bildname und Inhalt
/// bleiben maßgeblich, die Bytes werden separat geprüft.
String lernlandkartenSvgVergleich(String svg) => normalisiert(svg);

String _vergleichHtml(String feld, String wert) =>
    const {'introeditor[text]', 'introeditor', 'svgcode'}.contains(feld)
    ? lernlandkartenSvgVergleich(wert)
    : wert;

// Moodle setzt den ausgeschalteten Abschlusstermin bei jedem GET auf „jetzt“.
bool _unwirksamerAbschlusswert(String key, bool aktiv) =>
    !aktiv && const {
      'completionexpected[year]', 'completionexpected[month]', 'completionexpected[day]',
      'completionexpected[hour]', 'completionexpected[minute]',
    }.contains(key);

/// Moodle writes an empty label as `<text/>`; compare it like an open and closed
/// pair, so that naming a place does not look like a changed drawing.
String _openEmptyLabels(String svg) => svg.replaceAllMapped(
  RegExp(r'<(title|text)( [^<>]*?)?\s*/>'),
  (m) => '<${m[1]}${m[2] ?? ''}></${m[1]}>',
);

/// Whether [title] names a place after the activity [name]. The plugin appends
/// " (…)" to the title of a target place, in the language of the form; the
/// label text stays the bare name.
bool titleNamesPlace(String title, String name, {required bool target}) =>
    title == name || (target && title.startsWith('$name (') && title.endsWith(')'));

/// Moodle darf nur die Beschriftung eines geänderten Orts aus dessen neuem
/// Aktivitätsnamen erzeugen. Alle anderen SVG-Texte bleiben Teil des Vergleichs.
bool _gleicheSvgMitNeubeschriftungen(
  Object? vorher,
  Object? nachher,
  Map<String, String> erwarteteNamen, {
  Set<String> targets = const {},
}) {
  if (vorher is! String || nachher is! String) return false;
  final before = _openEmptyLabels(vorher);
  var normalisiert = _openEmptyLabels(nachher);
  for (final e in erwarteteNamen.entries) {
    if (e.value.trim().isEmpty) return false;
    var ortsbeschriftungVorhanden = false;
    for (final tag in ['title', 'text']) {
      final id = RegExp.escape(e.key);
      final muster = RegExp('(<$tag id="$tag$id"[^>]*>)([^<]*)(</$tag>)');
      final vorherTreffer = muster.allMatches(before).toList();
      final nachherTreffer = muster.allMatches(normalisiert).toList();
      if (vorherTreffer.length > 1 || nachherTreffer.length > 1) {
        return false;
      }
      if (nachherTreffer.isEmpty) {
        if (vorherTreffer.isNotEmpty) return false;
        continue;
      }
      ortsbeschriftungVorhanden = true;
      // Moodle escapes the name in the drawing.
      final shown = const XmlDefaultEntityMapping.xml().decode(nachherTreffer.single.group(2)!);
      if (!titleNamesPlace(shown, e.value, target: tag == 'title' && targets.contains(e.key))) return false;
      final original = vorherTreffer.isEmpty
          ? null
          : vorherTreffer.single.group(2);
      normalisiert = normalisiert.replaceRange(
        nachherTreffer.single.start,
        nachherTreffer.single.end,
        original == null
            ? ''
            : '${nachherTreffer.single.group(1)}$original${nachherTreffer.single.group(3)}',
      );
    }
    if (!ortsbeschriftungVorhanden) return false;
  }
  return lernlandkartenSvgVergleich(before) ==
      lernlandkartenSvgVergleich(normalisiert);
}

/// Der Formularstand ohne Entwurfs-IDs als Text, zum Vergleichen; der
/// Hintergrund steht mit seiner Dateiliste darin, wie beim Ändern.
String _formularFelderStand(Formular f, {bool nachSpeichern = false, bool dateiliste = true}) {
  // SVG-Beschriftungen prüft der Aufrufer anhand der Zielnamen. Moodle ändert
  // außerdem das Änderungsdatum der Hintergrunddatei; ihren Inhalt vergleicht
  // _gleicheHintergrund.
  final aktiv = f.felder.any(
    (e) =>
        e.key == 'completionexpected[enabled]' &&
        const {'1', 'on'}.contains(e.value),
  );
  final felder = [
    for (final e in f.felder)
      if (e.key != 'sesskey' &&
          !istEntwurfsId(e.key) &&
          !_unwirksamerAbschlusswert(e.key, aktiv) &&
          !(nachSpeichern && e.key == 'svgcode'))
        [e.key, _vergleichHtml(e.key, e.value)],
  ];
  final liste = [
    for (final e in (dateiliste ? (f.bereiche['backgroundfile']?['list'] as List?) ?? const [] : const []))
      if (e is Map)
        '${e['filepath']}${e['filename']}:${e['size']}'
            '${nachSpeichern ? '' : ':${e['datemodified']}'}',
  ].join('|');
  return '${const JsonEncoder().convert(felder)}\n$liste';
}

/// Gleicher Formularstand ohne Entwurfs-IDs. Der Hintergrund wird über seine
/// Dateiliste geprüft, wie beim Ändern.
bool _gleicheFormularFelder(
  Formular vorher,
  Formular nachher, {
  bool nachSpeichern = false,
  bool dateiliste = true,
}) =>
    _formularFelderStand(vorher, nachSpeichern: nachSpeichern, dateiliste: dateiliste) ==
    _formularFelderStand(nachher, nachSpeichern: nachSpeichern, dateiliste: dateiliste);

/// Inhalt der Hintergrunddateien (SHA-256) eines gelesenen Stands; null, wenn
/// eine Datei nicht gelesen werden konnte (zu groß, Abruf gescheitert). Sie
/// fehlte sonst in beiden Ständen und sähe „gleich" aus.
String? _hintergrundHashes(FormularGelesen f) {
  if (f.bereiche.any(
    (b) => b.feld == 'backgroundfile' && b.nichtGelesen.isNotEmpty,
  )) {
    return null;
  }
  final wurzel = Directory(p.join(f.ordner, 'bereiche', 'backgroundfile'));
  if (!wurzel.existsSync()) return '{}';
  final hashes = {
    for (final d in wurzel.listSync(recursive: true).whereType<File>())
      p.relative(d.path, from: wurzel.path): sha256
          .convert(d.readAsBytesSync())
          .toString(),
  };
  return const JsonEncoder().convert(hashes);
}

/// Hintergrund nach dem Speichern gegen den Stand von vorher ([vorher] aus
/// [_hintergrundHashes]); nicht lesbar gilt nie als gleich.
bool _gleicheHintergrund(String? vorher, FormularGelesen nachher) {
  final jetzt = _hintergrundHashes(nachher);
  return vorher != null && jetzt != null && vorher == jetzt;
}

bool _gleicheEinstellungen(
  FormularGelesen vorher,
  FormularGelesen nachher, {
  bool beschriftungenNeu = false,
  bool bildNeu = false,
}) {
  final a = {
    for (final e in vorher.einstellungen)
      if (!(beschriftungenNeu && e.schluessel == 'svgcode') && !(bildNeu && e.schluessel == 'backgroundfile'))
        e.schluessel: e.wert,
  };
  final b = {
    for (final e in nachher.einstellungen)
      if (!(beschriftungenNeu && e.schluessel == 'svgcode') && !(bildNeu && e.schluessel == 'backgroundfile'))
        e.schluessel: e.wert,
  };
  return const JsonEncoder().convert(a) == const JsonEncoder().convert(b);
}

/// Whether the activity's edit form tracks completion. A form that does not
/// show the field at all belongs to a course without completion.
Future<bool> _activityCompletionTracked(MoodleZugang moodle, int cmid) async {
  final form = await formularHolen(moodle, Formularziel.aktivitaet(cmid).adresse);
  final value = wertIn(form.felder, 'completion');
  if (value != null) return value != '0';
  // Locked fields are only shown because completions exist already.
  return form.form.querySelector('[name="unlockcompletion"], #fitem_id_completion') != null;
}

/// Checks completion tracking for each distinct cmid in [targetCmids].
/// Form errors are reported as [unchecked] rather than failing the caller;
/// if Moodle stops answering, remaining targets are marked unchecked without
/// further requests. When [propagateInterrupts] is false (post-write warning
/// paths), cancellation and session-expiry errors are also caught so they never
/// turn a verified write into an unclear E37 lock.
Future<({Set<int> untracked, Set<int> unchecked})> checkLearningMapCompletion(
  MoodleZugang moodle,
  Iterable<int> targetCmids, {
  bool propagateInterrupts = true,
}) async {
  final untracked = <int>{};
  final unchecked = <int>{};
  final seen = <int>{};
  var answers = true;
  for (final cmid in targetCmids) {
    if (!seen.add(cmid)) continue;
    if (!answers) {
      unchecked.add(cmid);
      continue;
    }
    try {
      if (!await _activityCompletionTracked(moodle, cmid)) untracked.add(cmid);
    } on MoodleAbgebrochen {
      if (propagateInterrupts) rethrow;
      unchecked.add(cmid);
      answers = false;
    } on SitzungAbgelaufen {
      if (propagateInterrupts) rethrow;
      unchecked.add(cmid);
      answers = false;
    } on MoodleFehler catch (x) {
      unchecked.add(cmid);
      answers = !moodleAntwortetNicht(x);
    } catch (_) {
      if (propagateInterrupts) rethrow;
      unchecked.add(cmid);
      answers = false;
    }
  }
  return (untracked: untracked, unchecked: unchecked);
}

/// Runs reachability and completion-condition checks for [graph] against
/// [structure] and Moodle, returning German warnings (empty when clean).
/// Never throws so post-write warning collection cannot disturb read-back
/// verification or trigger an E37 lock.
Future<List<String>> checkLearningMapWarnings(
  MoodleZugang moodle,
  LearningMapGraph graph,
  KursStruktur structure,
) async {
  final missing = {
    for (final cmid in graph.linkedCmids)
      if (!structure.nachCmid.containsKey(cmid)) cmid,
  };
  final hidden = {
    for (final a in structure.nachCmid.values)
      if (!a.sichtbarkeit.erreichbar) a.cmid,
    ...missing,
  };
  final activityNames = {for (final a in structure.nachCmid.values) a.cmid: a.name};
  final completion = await checkLearningMapCompletion(
    moodle,
    graph.linkedCmids.difference(missing),
    propagateInterrupts: false,
  );
  return learningMapWarnings(
    graph,
    hiddenCmids: hidden,
    activityNames: activityNames,
    untrackedCmids: completion.untracked,
    uncheckedCmids: completion.unchecked,
  );
}
