// What the app does with an existing map: reads it in the map format, lays the
// requested state over it and writes the differences into the drawing and the
// placestore.

part of 'lernlandkarte_entwurf.dart';

/// The current state of an existing map in the map format, as far as the format
/// can express it. Never fails: a map built differently (or broken) yields what
/// can be read. [activityNames] are the names of the linked activities.
/// [gaps] collects what of the map the format cannot show (#805): nothing is
/// left out silently.
Map<String, Object?> mapFormat(
  Object? svgcode,
  Object? placestore, {
  Map<int, String> activityNames = const {},
  List<String>? gaps,
}) {
  XmlDocument? svg;
  try {
    svg = XmlDocument.parse('$svgcode'.trim());
  } on FormatException {
    svg = null;
  }
  final store = placestore is Map ? placestore : const {};
  XmlElement? find(String tag, String id) => svg == null ? null : _element(svg, tag, id);
  List<Map> list(String key) => [for (final e in store[key] is List ? store[key] as List : const []) if (e is Map) e];
  Set<String> marked(String key) => {for (final id in store[key] is List ? store[key] as List : const []) '$id'};
  num? number(XmlElement? node, String name) {
    final value = num.tryParse(node?.getAttribute(name) ?? '');
    return value == null || value != value.roundToDouble() ? value : value.toInt();
  }

  String text(String tag, String id) => find(tag, id)?.innerText ?? '';
  final width = svg == null ? null : _viewBox(svg)?.width;
  final starting = marked('startingplaces'), targets = marked('targetplaces');
  final places = <Map<String, Object?>>[];
  for (final entry in list('places')) {
    final id = '${entry['id']}';
    final circle = find('circle', id);
    final x = number(circle, 'cx'), y = number(circle, 'cy');
    if (x == null || y == null) {
      gaps?.add('Der Ort $id hat keine lesbare Position und fehlt im Kartenformat.');
      continue;
    }
    final label = find('text', 'text$id');
    final cmid = ortsziel(entry['linkedActivity']) ?? 0;
    final title = svg == null || svgcode is! String ? '' : _placeName(svg, id);
    final linked = entry['linkedActivity'];
    if (cmid == 0 && linked != null && '$linked'.trim().isNotEmpty && ortsziel(linked) != 0) {
      gaps?.add('Die Verknüpfung von $id ist nicht lesbar und fehlt im Kartenformat.');
    }
    places.add({
      'id': id,
      'x': x,
      'y': y,
      // A linked place carries the name of its activity, no title of its own.
      if (cmid == 0 && title.isNotEmpty) 'titel': title,
      'beschriftung': {'dx': number(label, 'dx') ?? 15, 'dy': number(label, 'dy') ?? 15},
      'startort': starting.contains(id),
      'zielort': targets.contains(id),
      if (cmid != 0) 'ziel': {'cmid': cmid, 'name': activityNames[cmid] ?? '(nicht im Kurs)'},
    });
  }
  // Without the style block the attributes of the drawing decide the look (maps of
  // earlier versions, #806), and nothing hides the labels.
  final styled = svg != null && svg.rootElement.findAllElements('style').isNotEmpty;
  String? drawn(String css, String attribute) {
    final value = svg?.rootElement
        .findAllElements('*')
        .where((e) => e.getAttribute('class')?.split(' ').contains(css) ?? e.name.local == css)
        .firstOrNull
        ?.getAttribute(attribute);
    return !styled && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value ?? '') ? value : null;
  }

  String colour(String key, String fallback, [String? shown]) =>
      shown ?? (store[key] is String ? store[key] as String : fallback);
  final line = colour('strokecolor', '#ffffff', drawn('learningmap-path', 'stroke'));
  for (final path in list('paths')) {
    final from = path['fid'] ?? path['from'], to = path['sid'] ?? path['to'];
    final d = find('path', '${path['id']}')?.getAttribute('d');
    if (from is! String || to is! String) {
      gaps?.add('Ein Weg ohne Anfang oder Ende fehlt im Kartenformat.');
    } else if (d != null && !_pathShape.hasMatch(d)) {
      gaps?.add('Die Form des Wegs $from–$to kennt das Kartenformat nicht; sie geht verloren, wenn der Weg entfällt.');
    }
  }
  return {
    'breite': width == null || width == mapWidth ? mapWidth : width,
    'alternativtext': {
      'titel': text('title', 'title-${store['mapid']}').trim(),
      'beschreibung': text('desc', 'desc-${store['mapid']}').trim(),
    },
    'farben': {
      'ort': colour('placecolor', '#c01c28', drawn('learningmap-place', 'stroke')),
      'besucht': colour('visitedcolor', '#26a269'),
      'linie': line,
      'text': colour('textcolor', line, drawn('text', 'fill')),
    },
    'anzeige': {
      for (final MapEntry(key: name, value: key) in _switchKeys.entries)
        name: key == 'strokeopacity'
            ? (num.tryParse('${store[key]}') ?? 1) < 1
            : store[key] == true || (key == 'showtext' && !styled),
    },
    'orte': places,
    'wege': [
      for (final path in list('paths'))
        if ((path['fid'] ?? path['from']) is String && (path['sid'] ?? path['to']) is String)
          {
            'von': path['fid'] ?? path['from'],
            'nach': path['sid'] ?? path['to'],
            'bogen': ?_bowOf(find('path', '${path['id']}')?.getAttribute('d')),
          },
    ],
  };
}

final _pathShape = RegExp(
  r'^\s*M\s+(-?[\d.]+)\s+(-?[\d.]+)\s+(?:L\s+(-?[\d.]+)\s+(-?[\d.]+)|Q\s+(-?[\d.]+)[\s,]+(-?[\d.]+)[\s,]+(-?[\d.]+)\s+(-?[\d.]+))\s*$',
);

/// The bow of a path as the editor draws it: the point the curve runs through
/// at its middle. Null for a straight line and for any other shape.
Map<String, num>? _bowOf(String? d) {
  final m = _pathShape.firstMatch(d ?? '');
  if (m == null || m[5] == null) return null;
  final n = [for (final i in const [1, 2, 5, 6, 7, 8]) num.parse(m[i]!)];
  num middle(num control, num a, num b) {
    final value = (control + (a + b) / 2) / 2;
    return value == value.roundToDouble() ? value.toInt() : value;
  }

  return {'x': middle(n[2], n[0], n[4]), 'y': middle(n[3], n[1], n[5])};
}

/// The [requested] state laid over the [current] one (both in the map format).
/// What is not named stays. With [complete], `orte` and `wege` are the whole
/// lists: what is missing is removed, and each entry counts as written.
Map<String, Object?> mergeMapFormat(Map<String, Object?> current, Map requested, {required bool complete}) {
  _object(requested, const {'breite', 'orte', 'wege', 'farben', 'anzeige', 'alternativtext'}, 'Die Karte');
  List<Map> entries(Object? value, String name) {
    if (value is! List || value.any((e) => e is! Map)) throw MoodleFehler('"$name" ist eine Liste von Objekten.');
    return value.cast<Map>();
  }

  List<Map> merged(String name, String Function(Map) key) {
    final before = entries(current[name], name);
    if (requested[name] == null) return before;
    final given = entries(requested[name], name);
    if (given.map(key).toSet().length != given.length) throw MoodleFehler('"$name" nennt einen Eintrag zweimal.');
    if (complete) return given;
    final result = {for (final e in before) key(e): {...e}};
    for (final e in given) {
      final entry = result[key(e)] ??= {};
      entry.addAll(e);
      // "ziel": null unlinks, "bogen": null straightens.
      entry.removeWhere((_, value) => value == null);
    }
    return result.values.toList();
  }

  Object? group(String name) {
    final given = requested[name];
    if (given != null && given is! Map) throw MoodleFehler('"$name" muss ein JSON-Objekt sein.');
    return {...?(current[name] as Map?), ...?(given as Map?)};
  }

  return {
    'breite': requested['breite'] ?? current['breite'],
    'orte': merged('orte', (e) => '${e['id']}'),
    'wege': merged('wege', (e) => '${e['von']} ${e['nach']}'),
    for (final name in const ['farben', 'anzeige', 'alternativtext']) name: group(name),
  };
}

/// A new background image of an existing map.
typedef MapImage = ({String name, int height, String url});

/// What is to be written into a map; [points] names each difference.
typedef MapChange = ({String svgcode, String placestore, List<String> points, bool placesChanged});

/// Writes the differences between [before] and [after] into the drawing and the
/// placestore of an existing map. Everything else stays as it is, including what
/// the map format does not know. [points] names each difference for the
/// approval; empty means nothing to write.
MapChange changeMap(
  MapDraft before,
  MapDraft after, {
  required String svgcode,
  required Map<String, dynamic> placestore,
  required bool complete,
  Map<int, String> activityNames = const {},
  MapImage? image,
}) {
  Never unfit(String what) => throw MoodleFehler(
    'Die Karte lässt sich so nicht ändern, ohne etwas zu verlieren: $what. Nichts geändert.',
  );
  final XmlDocument svg;
  try {
    svg = XmlDocument.parse(svgcode.trim());
  } on FormatException {
    unfit('die Zeichnung ist nicht lesbar');
  }
  final store = jsonDecode(jsonEncode(placestore)) as Map<String, dynamic>;
  final points = <String>[];
  var drawn = false, placesChanged = false;
  List list(String key) => store[key] as List;
  XmlElement need(String tag, String id) => _element(svg, tag, id) ?? unfit('<$tag id="$id"> fehlt');
  final entries = list('places').whereType<Map>().toList();
  if (entries.length != before.places.length) unfit('Orte in den Kartendaten fehlen in der Zeichnung');
  if (list('paths').any((e) => e is! Map || e['fid'] is! String || e['sid'] is! String)) {
    unfit('die Karte ist fehlerhaft angelegt (Wege in alter Form); erst mit reparieren: true reparieren');
  }

  final old = {for (final o in before.places) o.id: o};
  final now = {for (final o in after.places) o.id: o};
  String at(({num x, num y}) p) => '(${_numberText(p.x)}, ${_numberText(p.y)})';
  // Read once, before the drawing is changed below.
  final oldNames = {for (final o in before.places) o.id: _placeName(svg, o.id)};
  String labelOf(String id) => oldNames[id] ?? '';
  String named(String id) => labelOf(id).isEmpty ? id : '$id „${labelOf(id)}"';
  String target(MapActivity? a) => a == null ? 'ohne' : '„${_activityLabel(a, activityNames)}" (cmid ${a.cmid})';
  String yes(bool value) => value ? 'ja' : 'nein';
  void member(String key, String id, bool on) {
    if (list(key).contains(id) == on) return;
    on ? list(key).add(id) : list(key).remove(id);
  }

  Map path(MapPath w) => list('paths').cast<Map>().firstWhere((e) => e['fid'] == w.from && e['sid'] == w.to);
  bool same(MapPath a, MapPath b) => a.from == b.from && a.to == b.to;

  for (final w in before.paths) {
    if (after.paths.any((x) => same(w, x))) continue;
    final entry = path(w);
    _element(svg, 'path', '${entry['id']}')?.remove();
    list('paths').remove(entry);
    points.add('Weg ${w.from}–${w.to} entfernt');
    drawn = true;
  }

  for (final o in before.places) {
    if (now.containsKey(o.id)) continue;
    final circle = need('circle', o.id);
    final link = circle.parentElement;
    if (link != null && link.name.local == 'a') {
      link.remove();
    } else {
      circle.remove();
      _element(svg, 'title', 'title${o.id}')?.remove();
      _element(svg, 'text', 'text${o.id}')?.remove();
    }
    list('places').removeWhere((e) => e is Map && e['id'] == o.id);
    member('startingplaces', o.id, false);
    member('targetplaces', o.id, false);
    points.add('Ort ${named(o.id)} entfernt');
    drawn = placesChanged = true;
  }

  final starting = startingPlaces(after).toSet();
  for (final o in after.places) {
    final was = old[o.id];
    final start = was == null || after.places.any((p) => p.start != null) ? starting.contains(o.id) : was.start == true;
    if (was == null) {
      final label = switch (o.activity) {
        final a? => _activityLabel(a, activityNames),
        null => o.title,
      };
      need('g', 'placesGroup').children.add(_placeNode(o, label));
      list('places').add(_placeEntry(o));
      member('startingplaces', o.id, start);
      member('targetplaces', o.id, o.target);
      points.add(
        'Ort ${o.id} neu bei ${at((x: o.x, y: o.y))}, '
        '${o.activity == null ? 'geplant „${o.title}"' : 'Ziel ${target(o.activity)}'}',
      );
      drawn = placesChanged = true;
      continue;
    }
    final changes = <String>[];
    final moved = was.x != o.x || was.y != o.y;
    if (moved) changes.add('verschoben von ${at((x: was.x, y: was.y))} nach ${at((x: o.x, y: o.y))}');
    final shifted = was.dx != o.dx || was.dy != o.dy;
    if (shifted) changes.add('Beschriftung verschoben');
    final relinked = was.activity?.cmid != o.activity?.cmid;
    if (relinked) changes.add('Ziel ${target(was.activity)} → ${target(o.activity)}');
    final retitled =
        o.activity == null && (was.title != o.title || (complete && relinked)) && (complete || o.title.isNotEmpty || !relinked);
    final label = switch (o.activity) {
      final a? => relinked ? _activityLabel(a, activityNames) : null,
      null => retitled ? o.title : null,
    };
    if (retitled && label != labelOf(o.id)) changes.add('Beschriftung „${labelOf(o.id)}" → „$label"');
    final retargeted = was.target != o.target;
    if (retargeted) changes.add('Zielort ${yes(was.target)} → ${yes(o.target)}');
    final restarted = start != (was.start == true);
    if (restarted) changes.add('Startort ${yes(was.start == true)} → ${yes(start)}');
    if (changes.isEmpty) continue;
    points.add('Ort ${named(o.id)}: ${changes.join('; ')}');
    if (relinked || retargeted || restarted) placesChanged = true;
    member('startingplaces', o.id, start);
    member('targetplaces', o.id, o.target);
    if (relinked) entries.singleWhere((e) => e['id'] == o.id)['linkedActivity'] = o.activity?.cmid;
    if (!moved && !shifted && !relinked && !retargeted && label == null) continue;
    drawn = true;
    final circle = need('circle', o.id);
    if (moved) {
      circle
        ..setAttribute('cx', _numberText(o.x))
        ..setAttribute('cy', _numberText(o.y));
    }
    if (relinked || retargeted) {
      final classes = {...(circle.getAttribute('class') ?? '').split(' ')}
        ..removeAll(['learningmap-emptyplace', 'learningmap-targetplace', ''])
        ..addAll([if (o.activity == null) 'learningmap-emptyplace', if (o.target) 'learningmap-targetplace']);
      circle.setAttribute('class', classes.join(' '));
    }
    if (moved || shifted || label != null || retargeted) {
      final text = need('text', 'text${o.id}');
      if (moved) {
        text
          ..setAttribute('x', _numberText(o.x))
          ..setAttribute('y', _numberText(o.y));
      }
      if (shifted) {
        text
          ..setAttribute('dx', _numberText(o.dx))
          ..setAttribute('dy', _numberText(o.dy));
      }
      // The title of a target place carries the plugin's suffix; write it anew.
      final shown = label ?? (retargeted ? text.innerText : null);
      if (shown != null) {
        for (final node in [text, need('title', 'title${o.id}')]) {
          _setText(node, shown);
        }
      }
    }
  }

  for (final w in after.paths) {
    final was = before.paths.where((x) => same(w, x)).firstOrNull;
    final a = now[w.from]!, b = now[w.to]!;
    if (was == null) {
      need('g', 'pathsGroup').children.add(_pathNode(w, a, b));
      list('paths').add(_pathEntry(w));
      points.add('Weg ${w.from}–${w.to} neu${w.bow == null ? '' : ' mit Bogen durch ${at(w.bow!)}'}');
      drawn = true;
      continue;
    }
    final bent = was.bow != w.bow;
    if (bent) points.add('Weg ${w.from}–${w.to}: ${w.bow == null ? 'gerade' : 'Bogen durch ${at(w.bow!)}'}');
    bool moved(String id) => old[id]!.x != now[id]!.x || old[id]!.y != now[id]!.y;
    if (!bent && !moved(w.from) && !moved(w.to)) continue;
    final node = need('path', '${path(w)['id']}');
    if (!bent && !_pathShape.hasMatch(node.getAttribute('d') ?? '')) {
      unfit('Weg ${w.from}–${w.to} hat eine Form, die das Kartenformat nicht kennt, und sein Ort soll verschoben werden');
    }
    node.setAttribute('d', _pathData(a, b, w.bow));
    drawn = true;
  }

  const names = {'farben': _colourKeys, 'anzeige': _switchKeys};
  for (final MapEntry(key: group, value: keys) in names.entries) {
    for (final MapEntry(key: name, value: key) in keys.entries) {
      if (before.look[key] == after.look[key]) continue;
      store[key] = after.look[key];
      points.add(
        group == 'farben'
            ? 'Farbe $name: ${before.look[key]} → ${after.look[key]}'
            : 'Anzeige $name: ${after.look[key] == true || after.look[key] == 0 ? 'an' : 'aus'}',
      );
    }
  }

  for (final (tag, label, from, to) in [
    ('title', 'Alternativtext (Titel)', before.altTitle, after.altTitle),
    ('desc', 'Alternativtext (Beschreibung)', before.altDescription, after.altDescription),
  ]) {
    if (from.trim() == to.trim()) continue;
    _setAltText(svg, store['mapid'], tag, to);
    points.add('$label: „$to"');
    drawn = true;
  }

  if (image != null) {
    _setImage(svg, need('image', 'learningmap-background-image'), image.height, image.url);
    store['height'] = image.height;
    store['width'] = mapWidth;
    points.add('Neues Hintergrundbild „${image.name}" ($mapWidth × ${image.height})');
    drawn = true;
  }

  // The next free number for the editor of the plugin.
  if (after.places.any((o) => !old.containsKey(o.id))) {
    final next = _nextNumber(after.places);
    if ((store['id'] is num ? store['id'] as num : 0) < next) store['id'] = next;
  }
  return (
    svgcode: drawn ? svg.toXmlString() : svgcode,
    placestore: jsonEncode(store),
    points: points,
    placesChanged: placesChanged,
  );
}

/// viewBox width and height of the drawing, null if it has none.
({num width, num height})? _viewBox(XmlDocument svg) {
  final parts = (svg.rootElement.getAttribute('viewBox') ?? '').trim().split(RegExp(r'\s+'));
  final width = parts.length == 4 ? num.tryParse(parts[2]) : null, height = parts.length == 4 ? num.tryParse(parts[3]) : null;
  return width == null || height == null || width <= 0 || height <= 0 ? null : (width: width, height: height);
}
