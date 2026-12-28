// The map prototype (lernlandkarte_prototyp): the AI writes the HTML freely and
// puts one data block per variant into it, in the map format
// (lernlandkarte_entwurf.dart). The app checks the blocks like the creation of
// a map, and builds its own code (assets/kartenprototyp/map_prototype.js) and
// the images into one file that runs without a network. Nothing is written to
// Moodle, and the code never reaches the AI.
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

import 'formular_transport.dart';
import 'kurs.dart';
import 'lernlandkarte_entwurf.dart';
import 'moodle_zugang.dart';
import 'schreibdatensatz.dart';

const mapPrototypeAsset = 'assets/kartenprototyp/map_prototype.js';

const _begin = '<!-- moocp:prototyp -->';
const _end = '<!-- /moocp:prototyp -->';

typedef _Target = ({int cmid, String name});
typedef _Variant = ({String id, MapDraft draft, int height, Map<String, _Target> targets, String image});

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
  final document = html_parser.parse(html);

  final errors = <String>[..._networkUse(document)];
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

  // Targets against the course, once for all variants.
  final activities = <int, KursAktivitaet>{};
  if (variants.any((v) => v.targets.isNotEmpty)) {
    if (course == null) {
      errors.add('Die Variante(n) nennen Ziele: kurs angeben.');
    } else {
      activities.addAll((await kursLesen(moodle, course)).nachCmid);
      for (final v in variants) {
        for (final MapEntry(key: place, value: target) in v.targets.entries) {
          final activity = activities[target.cmid];
          if (activity == null || activity.modul == 'learningmap') {
            errors.add('Variante ${v.id}: $place: cmid ${target.cmid} ist keine vorhandene Aktivität in Kurs $course.');
          } else if (nameNormal(activity.name) != nameNormal(target.name)) {
            errors.add(
              'Variante ${v.id}: $place: cmid ${target.cmid} heißt „${activity.name}“, nicht „${target.name}“.',
            );
          }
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
  };
  final hints = [for (final v in variants) ..._hints(v, hidden).map((h) => '${v.id}: $h')];
  final untracked = <String>[];
  for (final cmid in {for (final v in variants) ...v.targets.values.map((t) => t.cmid)}) {
    if (!await _completionTracked(moodle, cmid)) untracked.add('„${activities[cmid]!.name}“');
  }
  if (untracked.isNotEmpty) {
    hints.add('Ohne Abschlussverfolgung, dort kommen Lernende nicht weiter: ${untracked.join(', ')}');
  }

  final data = jsonEncode({
    'variants': {
      for (final v in variants) v.id: {'image': v.image, 'height': v.height, 'hidden': hidden.toList()},
    },
  }).replaceAll('<', r'\u003c');
  final script = await code();
  final block =
      '$_begin\n<script type="application/json" id="moocp-prototype-data">$data</script>\n'
      '<script>\n$script</script>\n$_end\n';
  final at = html.toLowerCase().lastIndexOf('</body>');
  final result = at < 0 ? '$html\n$block' : '${html.substring(0, at)}$block${html.substring(at)}';
  final target = p.join(
    folder,
    '${p.basenameWithoutExtension(path).replaceAll(RegExp(r'\.prototyp$'), '')}.prototyp.html',
  );
  await File(target).writeAsString(_inlineImages(result, folder, workFolder));

  return [
    'Kartenprototyp geschrieben: $target',
    'Varianten: ${variants.map((v) => v.id).join(', ')}',
    if (hints.isNotEmpty) 'Hinweise:\n- ${hints.join('\n- ')}',
    'Nicht geprüft: ob die übrige Darstellung der Datei zu den Datenblöcken passt.',
  ].join('\n');
}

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

  // `ziel` is checked here and against the course, the format check gets the
  // rest. Once readMapDraft takes `ziel` itself (#803), its places carry it.
  final targets = <String, _Target>{};
  Object? plain = json;
  if (json is Map && json['orte'] is List) {
    plain = {
      ...json,
      'orte': [
        for (final place in json['orte'] as List)
          if (place is Map && place['ziel'] != null) ...[
            {...place}..remove('ziel'),
          ] else
            place,
      ],
    };
    for (final place in (json['orte'] as List).whereType<Map>()) {
      final target = place['ziel'];
      if (target == null) continue;
      if (target case {'cmid': final int cmid, 'name': final String name} when cmid > 0 && target.length == 2) {
        targets['${place['id']}'] = (cmid: cmid, name: name);
      } else {
        throw MoodleFehler('Das Ziel von ${place['id']} steht als {"cmid": …, "name": "…"} da.');
      }
    }
  }
  return (id: id, draft: readMapDraft(plain, height: height), height: height, targets: targets, image: bytes.$2);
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
String _inlineImages(String html, String folder, String workFolder) => html.replaceAllMapped(
  RegExp(r'''(<img\b[^>]*?\ssrc\s*=\s*)(["'])(.*?)\2''', caseSensitive: false),
  (m) => m[3]!.startsWith('data:') ? m[0]! : '${m[1]}${m[2]}${_imageBytes(m[3]!, folder, workFolder).$2}${m[2]}',
);

/// What the file would load from the network.
Iterable<String> _networkUse(dom.Document document) sync* {
  final remote = RegExp(r'^\s*(https?:)?//', caseSensitive: false);
  for (final (selector, attribute) in const [('script', 'src'), ('img', 'src'), ('link', 'href'), ('iframe', 'src')]) {
    for (final element in document.querySelectorAll('$selector[$attribute]')) {
      if (remote.hasMatch(element.attributes[attribute]!)) {
        yield 'Die Datei muss ohne Netz laufen: <$selector $attribute="${element.attributes[attribute]}"> '
            'lädt aus dem Netz.';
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
Iterable<String> _hints(_Variant v, Set<int> hidden) sync* {
  final (:draft, :height, :targets, id: _, image: _) = v;
  final places = draft.places;
  if (draft.look['showtext'] == true) {
    for (final o in places) {
      // FreeSans at 20 px: about half the size per character.
      final width = 10.5 * (targets[o.id]?.name ?? o.title).runes.length;
      final left = o.x + o.dx, base = o.y + o.dy;
      if (width > 0 && (left < 0 || left + width > mapWidth || base < 15 || base > height)) {
        yield '${o.id}: Beschriftung ragt vermutlich über den Rand und wird abgeschnitten.';
      }
    }
  }
  final planned = [
    for (final o in places)
      if (!targets.containsKey(o.id)) o.id,
  ];
  if (planned.isNotEmpty) yield 'Orte ohne Ziel (geplant): ${planned.join(', ')} – Lernende sehen sie nicht.';
  for (final MapEntry(key: place, value: target) in targets.entries) {
    if (hidden.contains(target.cmid)) yield '$place: Ziel ist verborgen – Lernende sehen den Ort samt Wegen nicht.';
  }

  final starts = [
    for (final o in places)
      if (o.start == true) o.id,
    if (places.every((o) => o.start == null)) places.first.id,
  ];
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
  bool shown(String place) => targets[place] != null && !hidden.contains(targets[place]!.cmid);
  final open = reach({
    for (final o in places)
      if (shown(o.id)) o.id,
  });
  final behind = [
    for (final o in places)
      if (shown(o.id) && all.contains(o.id) && !open.contains(o.id)) o.id,
  ];
  if (behind.isNotEmpty) {
    final gaps = [
      for (final o in places)
        if (!shown(o.id) && all.contains(o.id)) o.id,
    ];
    yield 'Lücke: ${behind.join(', ')} erst hinter ${gaps.join(', ')} erreichbar; dorthin kommen Lernende nicht.';
  }
  // A direct path beside a place that has its activity may be left over.
  bool joined(String a, String b) => draft.paths.any((w) => w.from == a && w.to == b);
  for (final w in draft.paths) {
    for (final o in places) {
      if (shown(o.id) && joined(w.from, o.id) && joined(o.id, w.to)) {
        yield '${w.from}–${w.to}: mögliche Umgehung von ${o.id}.';
      }
    }
  }
}
