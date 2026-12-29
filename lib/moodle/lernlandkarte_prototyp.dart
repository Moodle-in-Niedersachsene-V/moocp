// The map prototype (lernlandkarte_prototyp): the AI writes the HTML freely and
// puts one data block per variant into it, in the map format
// (lernlandkarte_entwurf.dart). The app checks the blocks like the creation of
// a map, and builds its own code (assets/kartenprototyp/), the plugin's editor
// from the instance (lernlandkarte_editor.dart) and the images into one file
// that runs without a network. Nothing is written to Moodle, and the code never
// reaches the AI. Without a fitting editor the file is built all the same, and
// the answer says so.
//
// The contract between the free HTML and the code:
//   <any data-moocp-variante="id" data-moocp-titel="…">
//     <script type="application/json" data-moocp-bild="image.png">{map}</script>
//     <any data-moocp-karte></any>   the code draws the learners' view here
//   </any>
// The copy button gives back the text of the data block's object, so it can be
// created as lernlandkarte.json.

import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import 'lernlandkarte.dart' show mapTargetNames;
import 'formular_transport.dart';
import 'kurs.dart';
import 'lernlandkarte_editor.dart';
import 'lernlandkarte_entwurf.dart';
import 'lokale_datei.dart';
import 'moodle_zugang.dart';
import 'schreibdatensatz.dart';

/// The app's own code in a prototype, in this order.
const mapPrototypeAssets = ['assets/kartenprototyp/map_editor.js', 'assets/kartenprototyp/map_prototype.js'];

const _begin = '<!-- moocp:prototyp -->';
const _end = '<!-- /moocp:prototyp -->';

/// Keeps the finished file off the network and away from other files, whatever
/// the free HTML does.
const _policy =
    "default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; "
    "font-src data:; form-action 'none'; base-uri 'none'";

typedef _Variant = ({String id, MapDraft draft, int height, String image});

/// Checks the variants of [file] and writes the finished prototype next to it.
/// [course] is needed if a place has a target. Errors keep the file from being
/// written; hints do not.
Future<String> buildMapPrototype(
  MoodleZugang moodle, {
  required String workFolder,
  required String file,
  required int? course,
  required Future<String> Function() code,
}) async {
  final path = imArbeitsordner(file, workFolder);
  if (!File(path).existsSync()) throw MoodleFehler('Die Datei $path gibt es nicht.');
  var html = await File(path).readAsString();
  // A finished prototype may be passed again: the built part is renewed.
  html = html.replaceAll(RegExp('$_begin.*?$_end\n?', dotAll: true), '');
  // The parser's positions count line ends as one character.
  html = html.replaceAll(RegExp(r'\r\n?'), '\n');
  final document = html_parser.parse(html);

  final errors = <String>[..._notBuiltIn(document), ..._reservedEditorIds(document)];
  final folder = p.dirname(path);
  final variants = <_Variant>[];
  final elements = document.querySelectorAll('[data-moocp-variante]');
  if (elements.isEmpty) {
    errors.add('Keine Variante gefunden (Element mit data-moocp-variante).');
  }
  final seen = <String>{};
  for (final element in elements) {
    final id = element.attributes['data-moocp-variante']!;
    try {
      if (!RegExp(r'^[\w-]+$').hasMatch(id) || !seen.add(id)) {
        throw MoodleFehler('data-moocp-variante muss eindeutig sein und aus Buchstaben, Ziffern, _ oder - bestehen.');
      }
      variants.add(_readVariant(element, id, folder, workFolder));
    } on MoodleFehler catch (x) {
      errors.add('Variante $id: ${x.meldung}');
    }
  }

  // A missing picture is found before Moodle is asked. Errors of the variants
  // come first; the file is not built then.
  final inlined = errors.isEmpty ? _inlineImages(html, folder, workFolder) : html;

  // Targets against the course like on creation, the course read once.
  final activities = <int, KursAktivitaet>{};
  // Targets that are no activity of the course: an existing map read back may
  // name deleted or foreign ones. Learners do not see such a place.
  final missing = <int>{};
  if (variants.any((v) => v.draft.places.any((o) => o.activity != null))) {
    if (course == null) {
      errors.add('Die Variante(n) nennen Ziele: kurs angeben.');
    } else {
      final structure = await kursLesen(moodle, course);
      activities.addAll(structure.nachCmid);
      for (final v in variants) {
        try {
          mapTargetNames(v.draft.places, structure, course, missing: missing);
        } on MoodleFehler catch (x) {
          errors.add('Variante ${v.id}: ${x.meldung}');
        }
      }
    }
  }
  if (errors.isNotEmpty) {
    throw MoodleFehler('Kein Prototyp geschrieben:\n- ${errors.join('\n- ')}');
  }

  final hidden = {
    for (final a in activities.values)
      if (!a.sichtbarkeit.erreichbar) a.cmid,
    ...missing,
  };
  final hints = [for (final v in variants) ..._hints(v, hidden, missing).map((h) => '${v.id}: $h')];
  final untracked = <String>[], unchecked = <String>[];
  final targets = {
    for (final v in variants)
      for (final o in v.draft.places) ?o.activity?.cmid,
  }.difference(missing);
  var answers = true;
  for (final cmid in targets) {
    final name = '„${activities[cmid]!.name}“';
    // Once Moodle does not answer, each further request would only wait again.
    if (!answers) {
      unchecked.add(name);
      continue;
    }
    try {
      if (!await _completionTracked(moodle, cmid)) untracked.add(name);
    } on MoodleAbgebrochen {
      rethrow;
    } on SitzungAbgelaufen {
      rethrow;
    } on MoodleFehler catch (x) {
      // Only a hint depends on this form; the file does not.
      unchecked.add(name);
      answers = !moodleAntwortetNicht(x);
    }
  }
  if (unchecked.isNotEmpty) hints.add('Abschlussverfolgung nicht geprüft: ${unchecked.join(', ')}');
  if (untracked.isNotEmpty) {
    hints.add('Ohne Abschlussverfolgung, dort kommen Lernende nicht weiter: ${untracked.join(', ')}');
  }

  List<String>? editor;
  String? unfit;
  try {
    editor = await loadMapEditor(moodle);
  } on MapEditorUnfit catch (x) {
    unfit = x.message;
  }

  final data = jsonEncode({
    'editor': editor,
    'variants': {
      for (final v in variants) v.id: {'image': v.image, 'height': v.height, 'hidden': hidden.toList()},
    },
  }).replaceAll('<', r'\u003c');
  final script = await code();
  final block =
      '$_begin\n<script type="application/json" id="moocp-prototype-data">$data</script>\n'
      '<script>\n$script</script>\n$_end\n';
  var result = inlined;
  final at = result.toLowerCase().lastIndexOf('</body>');
  result = at < 0 ? '$result\n$block' : '${result.substring(0, at)}$block${result.substring(at)}';
  // Before everything else, so that it holds for everything.
  final start =
      RegExp(r'^(\s|<!--.*?-->)*<!doctype[^>]*>', caseSensitive: false, dotAll: true).firstMatch(result)?.end ?? 0;
  result =
      '${result.substring(0, start)}$_begin<meta http-equiv="Content-Security-Policy" content="$_policy">$_end\n'
      '${result.substring(start)}';
  final target = lokalerPfad(
    folder,
    '${p.basenameWithoutExtension(path).replaceAll(RegExp(r'\.prototyp$'), '')}.prototyp.html',
  );
  await File(target).writeAsString(result);

  return [
    'Kartenprototyp geschrieben: $target',
    'Varianten: ${variants.map((v) => v.id).join(', ')}',
    if (unfit != null) _withoutEditor(unfit),
    if (hints.isNotEmpty) 'Hinweise:\n- ${hints.join('\n- ')}',
    'Nicht geprüft: ob die übrige Darstellung der Datei zu den Datenblöcken passt.',
  ].join('\n');
}

/// What the AI does when the plugin's editor cannot be built in.
String _withoutEditor(String reason) =>
    'Ohne eingebauten Karteneditor: $reason Durchspielen und „Stand kopieren“ gehen, Verschieben nicht. '
    'Bau das Ziehen selbst einfach nach: ein eigenes Skript in deiner HTML-Datei, nach dem load-Ereignis über '
    'window.moocpPrototype.variants[n] (state, host, setState(state)), und dann neu bauen. Gib der Lehrkraft '
    'außerdem diesen Befundblock für ein Issue:\n'
    '```\n'
    'Kartenprototyp: Karteneditor nicht eingebaut\n'
    'Befund: $reason\n'
    'Version von mod_learningmap und von moocp: (bitte ergänzen)\n'
    '```';

_Variant _readVariant(dom.Element element, String id, String folder, String workFolder) {
  final blocks = element.querySelectorAll('script[type="application/json"]');
  if (blocks.length != 1 || element.querySelectorAll('[data-moocp-karte]').length != 1) {
    throw MoodleFehler(
      'Die Variante braucht genau einen Datenblock (<script type="application/json">) '
      'und genau ein Element mit data-moocp-karte.',
    );
  }
  final Object? json;
  try {
    json = jsonDecode(blocks.single.text);
  } on FormatException {
    throw MoodleFehler('Der Datenblock ist ungültiges JSON.');
  }
  final imageName = blocks.single.attributes['data-moocp-bild'];
  if (imageName == null || imageName.isEmpty) {
    throw MoodleFehler('Am Datenblock fehlt data-moocp-bild, der Pfad des Hintergrundbilds neben der Datei.');
  }
  final bytes = _imageBytes(imageName, folder, workFolder);
  final height = mapHeight(imageName, bytes.$1);

  return (id: id, draft: readMapDraft(json, height: height, titleLimit: null), height: height, image: bytes.$2);
}

/// Bytes and data address of an image of the work folder.
(List<int>, String) _imageBytes(String name, String folder, String workFolder) {
  final path = imArbeitsordner(p.join(folder, Uri.decodeFull(name)), workFolder);
  final type = mimeTyp(path);
  if (!type.startsWith('image/') || !File(path).existsSync()) {
    throw MoodleFehler('Das Bild „$name“ gibt es neben der Datei nicht (PNG, JPG oder SVG).');
  }
  final bytes = File(path).readAsBytesSync();
  return (bytes, 'data:$type;base64,${base64Encode(bytes)}');
}

/// The pictures of the free HTML that lie next to it, built in.
String _inlineImages(String html, String folder, String workFolder) {
  const escape = HtmlEscape(HtmlEscapeMode.attribute);
  final images = html_parser
      .parse(html, generateSpans: true)
      .querySelectorAll('img[src]')
      .where((e) => !e.attributes['src']!.startsWith('data:'))
      .toList();
  // From the end, so that the earlier positions stay right.
  images.sort((a, b) => b.sourceSpan!.start.offset.compareTo(a.sourceSpan!.start.offset));
  for (final image in images) {
    final source = _imageBytes(image.attributes['src']!, folder, workFolder).$2;
    final attributes = {...image.attributes, 'src': source};
    final tag = '<img${[for (final a in attributes.entries) ' ${a.key}="${escape.convert(a.value)}"'].join()}>';
    html = html.replaceRange(image.sourceSpan!.start.offset, image.sourceSpan!.end.offset, tag);
  }
  return html;
}

/// Element ids used by the inline map editor via document.getElementById.
final _reservedEditorId = RegExp(
  r'^(?:(?:a|p)\d+(?:_\d+)?|(?:text|title)p?\d+|learningmap-.*|id_svgcode|placesGroup|pathsGroup|backgroundGroup|moocp-editor-root|moocp-place-name)$',
);

/// Rejects element ids reserved by the inline map editor so the plugin's
/// document-wide lookups never collide with the free HTML.
Iterable<String> _reservedEditorIds(dom.Document document) sync* {
  final seen = <String>{};
  for (final element in document.querySelectorAll('[id]')) {
    final id = element.attributes['id']!;
    if (_reservedEditorId.hasMatch(id) && seen.add(id)) {
      yield 'Die ID „$id“ ist für den Karteneditor reserviert; bitte im HTML umbenennen.';
    }
  }
}

/// What the file refers to and would not carry along. The policy blocks it in
/// the browser anyway; this says why something would be missing.
Iterable<String> _notBuiltIn(dom.Document document) sync* {
  final remote = RegExp(r'^\s*(https?:)?//', caseSensitive: false);
  String message(String what, String address) => remote.hasMatch(address)
      ? 'Die Datei muss ohne Netz laufen: $what lädt aus dem Netz.'
      : '$what wird nicht eingebaut. Schreib Stil und Skript ins HTML; eingebaut werden nur Bilder über <img src>.';
  final css = RegExp(r'''(url\(\s*(?!["']?(data:|#))|@import\s)[^;)}]*''', caseSensitive: false);
  for (final element in document.querySelectorAll('*')) {
    final tag = element.localName;
    for (final MapEntry(:key, value: address) in element.attributes.entries) {
      final name = '$key';
      final loads =
          name == 'src' ||
          name == 'srcset' ||
          (name.endsWith('href') &&
              (tag == 'image' || (tag == 'link' && '${element.attributes['rel']}'.contains('stylesheet'))));
      if (!loads || address.startsWith('data:') || address.startsWith('#')) continue;
      // Pictures next to the file are built in.
      if (tag == 'img' && name == 'src' && !remote.hasMatch(address)) continue;
      yield message('<$tag $name="$address">', address);
    }
    for (final style in [if (tag == 'style') element.text, ?element.attributes['style']]) {
      for (final match in css.allMatches(style)) {
        final found = match[0]!;
        yield message('„$found“', found.replaceFirst(RegExp(r'''^[^"'(]*[("']+'''), ''));
      }
    }
  }
}

/// Whether the activity's form tracks completion. A form that does not show
/// the field at all belongs to a course without completion.
Future<bool> _completionTracked(MoodleZugang moodle, int cmid) async {
  final form = await formularHolen(moodle, Formularziel.aktivitaet(cmid).adresse);
  final value = wertIn(form.felder, 'completion');
  if (value != null) return value != '0';
  // Locked fields are only shown, because completions exist already.
  return form.form.querySelector('[name="unlockcompletion"], #fitem_id_completion') != null;
}

/// What works but is unfavourable, for the teacher to decide.
Iterable<String> _hints(_Variant v, Set<int> hidden, Set<int> missing) sync* {
  final (:draft, :height, id: _, image: _) = v;
  final places = draft.places;
  for (final o in places) {
    // An existing map may hold it; only creating refuses it.
    if (o.title.runes.length > mapTitleLimit) {
      yield '${o.id}: Titel länger als $mapTitleLimit Zeichen; so lässt sich keine neue Karte anlegen.';
    }
  }
  if (draft.look['showtext'] == true) {
    for (final o in places) {
      // FreeSans at 20 px: about half the size per character.
      final width = 10.5 * (o.activity?.name ?? o.title).runes.length;
      final left = o.x + o.dx, base = o.y + o.dy;
      if (width > 0 && (left < 0 || left + width > mapWidth || base < 15 || base > height)) {
        yield '${o.id}: Beschriftung ragt vermutlich über den Rand und wird abgeschnitten.';
      }
    }
  }
  final planned = [
    for (final o in places)
      if (o.activity == null) o.id,
  ];
  if (planned.isNotEmpty) yield 'Orte ohne Ziel (geplant): ${planned.join(', ')} – Lernende sehen sie nicht.';
  for (final MapPlace(id: place, activity: target) in places) {
    if (target != null && hidden.contains(target.cmid)) {
      final why = missing.contains(target.cmid)
          ? 'cmid ${target.cmid} ist keine Aktivität des Kurses'
          : 'ist verborgen';
      yield '$place: Ziel $why – Lernende sehen den Ort samt Wegen nicht.';
    }
  }

  final starts = startingPlaces(draft);
  if (starts.isEmpty) yield 'Kein Startort: Lernende sehen anfangs nichts.';
  Set<String> reach(Set<String> usable) {
    final found = {...starts.where(usable.contains)};
    final open = [...found];
    while (open.isNotEmpty) {
      final at = open.removeLast();
      for (final w in draft.paths) {
        final other = w.from == at ? w.to : (w.to == at ? w.from : null);
        if (other != null && usable.contains(other) && found.add(other)) open.add(other);
      }
    }
    return found;
  }

  final all = reach({for (final o in places) o.id});
  for (final o in places) {
    if (starts.isNotEmpty && !all.contains(o.id)) yield '${o.id} ist von keinem Startort aus erreichbar.';
  }
  bool shown(MapPlace o) => switch (o.activity) {
    final a? => !hidden.contains(a.cmid),
    null => false,
  };
  final open = reach({
    for (final o in places)
      if (shown(o)) o.id,
  });
  final behind = [
    for (final o in places)
      if (shown(o) && all.contains(o.id) && !open.contains(o.id)) o.id,
  ];
  if (behind.isNotEmpty) {
    final gaps = [
      for (final o in places)
        if (!shown(o) && all.contains(o.id)) o.id,
    ];
    yield 'Lücke: ${behind.join(', ')} erst hinter ${gaps.join(', ')} erreichbar; dorthin kommen Lernende nicht.';
  }
  // A direct path beside a place that has its activity may be left over.
  bool joined(String a, String b) => draft.paths.any((w) => w.from == a && w.to == b);
  for (final w in draft.paths) {
    for (final o in places) {
      if (shown(o) && joined(w.from, o.id) && joined(o.id, w.to)) {
        yield '${w.from}–${w.to}: mögliche Umgehung von ${o.id}.';
      }
    }
  }
}
