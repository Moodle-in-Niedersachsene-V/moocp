// The map format (lernlandkarte.json) and what the app makes of it. It is read
// and checked only here ([readMapDraft]); SVG and placestore are built only here
// ([lernlandkarteEntwurfErzeugen]), the way the editor of mod_learningmap
// writes them.

import 'dart:convert';

import 'package:xml/xml.dart';

import 'image_size.dart';
import 'lernlandkarte.dart' show titleNamesPlace;
import 'moodle_antwort.dart';

/// The plugin's unit: fixed width, the height follows the image.
const mapWidth = 800;

/// The activity a place links to, named as in Moodle.
typedef MapActivity = ({int cmid, String name});

/// [dx] and [dy] put the label relative to the centre of its place. [start] is
/// null if the file says nothing about it. A place without [activity] is a
/// planned one.
typedef MapPlace = ({String id, num x, num y, String title, num dx, num dy, bool? start, bool target, MapActivity? activity});

/// [bow] is the point the curve of a bent path runs through at its middle.
typedef MapPath = ({String from, String to, ({num x, num y})? bow});

/// Placestore entries the file decides: colours and switches, by their names in
/// the plugin.
typedef MapDraft = ({
  List<MapPlace> places,
  List<MapPath> paths,
  Map<String, Object> look,
  String altTitle,
  String altDescription,
});

const _colourKeys = {'ort': 'placecolor', 'besucht': 'visitedcolor', 'linie': 'strokecolor', 'text': 'textcolor'};
const _switchKeys = {
  'beschriftung': 'showtext',
  'alles_zeigen': 'showall',
  'wege_verbergen': 'hidepaths',
  'nebel': 'slicemode',
  'haekchen': 'usecheckmark',
  'pulsieren': 'pulse',
  'hervorheben': 'hover',
  'gegangener_weg': 'showwaygone',
  'umrandung_verbergen': 'strokeopacity',
};

const _shapeLimit = 'Orte sind Kreise in fester Größe; Form und Größe lassen sich nicht ändern.';
const _colourLimit = 'Eine Farbe je Ort oder Weg kann das Plugin nicht; Farben gelten für die ganze Karte ("farben").';
const _fontLimit = 'Schrift und Schriftgröße sind fest.';
const _lineLimit = 'Linienstärke und Strichart sind fest.';

const _targetLimit = 'Ein Ziel steht am Ort als "ziel": {"cmid", "name"}.';

/// Keys somebody would try, and why they are not there.
const _limits = {
  'linkedActivity': _targetLimit,
  'form': _shapeLimit,
  'radius': _shapeLimit,
  'groesse': _shapeLimit,
  'größe': _shapeLimit,
  'farbe': _colourLimit,
  'farben': _colourLimit,
  'schrift': _fontLimit,
  'schriftart': _fontLimit,
  'schriftgroesse': _fontLimit,
  'staerke': _lineLimit,
  'linienstaerke': _lineLimit,
  'strichart': _lineLimit,
  'boegen': 'Ein Weg hat höchstens einen Bogen ("bogen": {"x", "y"}).',
};

/// [value] as an object with no other keys than [allowed].
Map _object(Object? value, Set<String> allowed, String where) {
  if (value is! Map) throw MoodleFehler('$where muss ein JSON-Objekt sein.');
  for (final key in value.keys) {
    if (allowed.contains(key)) continue;
    throw MoodleFehler(
      '$where: "$key" gibt es nicht. ${_limits['$key'] ?? 'Erlaubt sind ${allowed.join(', ')}; was dort fehlt, '
              'kann die Lernlandkarte nicht (Orte sind gleich große Kreise, Schrift und Linien fest).'}',
    );
  }
  return value;
}

/// An optional text of the file, "" if it is missing. [lines]: line breaks and
/// tabs are allowed.
String _text(Object? value, int max, String what, {bool lines = false}) {
  value ??= '';
  if (value is! String ||
      value.runes.length > max ||
      value.runes.any((r) => r < 32 && !(lines && (r == 9 || r == 10)))) {
    final kind = lines ? 'druckbarer Text' : 'einzeiliger Text';
    throw MoodleFehler('$what ist kein $kind von höchstens $max Zeichen.');
  }
  return value;
}

bool _flag(Object? value, String what, {bool orElse = false}) {
  value ??= orElse;
  if (value is! bool) throw MoodleFehler('$what ist true oder false.');
  return value;
}

/// Colours and switches with the plugin's defaults, labels on.
Map<String, Object> _look(Object? colours, Object? switches) {
  final colourMap = _object(colours ?? const {}, _colourKeys.keys.toSet(), '"farben"');
  final switchMap = _object(switches ?? const {}, _switchKeys.keys.toSet(), '"anzeige"');
  String colour(String key, String fallback) {
    final value = colourMap[key] ?? fallback;
    if (value is! String || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
      throw MoodleFehler('Die Farbe "$key" steht als #rrggbb da.');
    }
    return value.toLowerCase();
  }

  final line = colour('linie', '#ffffff');
  final look = <String, Object>{
    'placecolor': colour('ort', '#c01c28'),
    'visitedcolor': colour('besucht', '#26a269'),
    'strokecolor': line,
    // Like the plugin: without its own value the text follows the line.
    'textcolor': colour('text', line),
  };
  for (final MapEntry(key: name, value: entry) in _switchKeys.entries) {
    final on = _flag(switchMap[name], '"$name"', orElse: name == 'beschriftung');
    // The outline is hidden by making it transparent.
    look[entry] = entry == 'strokeopacity' ? (on ? 0 : 1) : on;
  }
  return look;
}

/// Map height for the background image, rounded down like the plugin's editor.
int mapHeight(String name, List<int> bytes) {
  final size = imageSize(bytes);
  if (size == null) {
    throw MoodleFehler('Die Größe des Hintergrundbilds „$name" ist nicht zu lesen (PNG, JPG oder SVG).');
  }
  return mapWidth * size.height ~/ size.width;
}

/// Reads and checks lernlandkarte.json. [height] null: the image is missing, so
/// the vertical position of places stays unchecked.
MapDraft readMapDraft(Object? template, {int? height}) {
  if (template is! Map) {
    throw MoodleFehler('lernlandkarte.json muss ein JSON-Objekt sein.');
  }
  if (template['breite'] != mapWidth) {
    throw MoodleFehler(
      'lernlandkarte.json braucht "breite": $mapWidth. Das bisherige Format (1000 × 560) nimmt die App nicht '
      'mehr und rechnet es nicht um: x von 0 bis $mapWidth und y bis zur Höhe des Bilds bei dieser Breite neu '
      'angeben.',
    );
  }
  _object(template, const {'breite', 'orte', 'wege', 'farben', 'anzeige', 'alternativtext'}, 'lernlandkarte.json');
  final rawPlaces = template['orte'];
  final rawPaths = template['wege'];
  if (rawPlaces is! List || rawPlaces.isEmpty || rawPlaces.length > 64 || rawPaths is! List || rawPaths.length > 128) {
    throw MoodleFehler('Die Kartenvorlage braucht 1–64 Orte und höchstens 128 Wege.');
  }
  final alt = _object(template['alternativtext'] ?? const {}, const {'titel', 'beschreibung'}, '"alternativtext"');

  ({num x, num y}) point(Object? x, Object? y, String what) {
    if (x is! num || x < 0 || x > mapWidth || y is! num || y < 0 || (height != null && y > height)) {
      throw MoodleFehler('$what braucht x von 0 bis $mapWidth und y von 0 bis ${height ?? 'zur Höhe des Bilds'}.');
    }
    return (x: x, y: y);
  }

  final places = <MapPlace>[];
  for (final (i, raw) in rawPlaces.indexed) {
    final number = i + 1;
    final place = _object(raw, const {
      'id', 'x', 'y', 'titel', 'beschriftung', 'startort', 'zielort', 'ziel', //
    }, 'Ort $number');
    final id = place['id'];
    if (id != 'p$number') {
      throw MoodleFehler('Ort $number muss "p$number" heißen; die Kennungen laufen von p1 an ohne Lücke.');
    }
    final at = point(place['x'], place['y'], 'p$number');
    final label = _object(place['beschriftung'] ?? const {'dx': 15, 'dy': 15}, const {
      'dx',
      'dy',
    }, 'Beschriftung von p$number');
    final dx = label['dx'], dy = label['dy'];
    if (dx is! num || dy is! num || dx.abs() > mapWidth || dy.abs() > mapWidth) {
      throw MoodleFehler('Die Beschriftung von p$number braucht dx und dy, den Abstand zur Mitte des Orts.');
    }
    MapActivity? activity;
    if (place['ziel'] case final raw?) {
      final link = _object(raw, const {'cmid', 'name'}, 'Ziel von p$number');
      final cmid = link['cmid'];
      // The longest activity name Moodle stores.
      final name = _text(link['name'], 1333, 'Der Name des Ziels von p$number');
      if (cmid is! int || cmid < 1 || name.trim().isEmpty) {
        throw MoodleFehler('Das Ziel von p$number braucht "cmid" und "name", den Namen der Aktivität wie in Moodle.');
      }
      activity = (cmid: cmid, name: name);
    }
    places.add((
      id: 'p$number',
      x: at.x,
      y: at.y,
      title: _text(place['titel'], 80, 'Der Titel von p$number'),
      dx: dx,
      dy: dy,
      start: place['startort'] == null ? null : _flag(place['startort'], '"startort" von p$number'),
      target: _flag(place['zielort'], '"zielort" von p$number'),
      activity: activity,
    ));
  }

  final ids = [for (final o in places) o.id];
  final paths = <MapPath>[];
  for (final (i, raw) in rawPaths.indexed) {
    final path = _object(raw, const {'von', 'nach', 'bogen'}, 'Weg ${i + 1}');
    final from = path['von'], to = path['nach'];
    final a = from is String ? ids.indexOf(from) : -1;
    final b = to is String ? ids.indexOf(to) : -1;
    if (a < 0 || b <= a) {
      throw MoodleFehler(
        'Weg ${i + 1} ($from nach $to) verbindet keine zwei Orte der Karte, und "von" hat die kleinere Nummer.',
      );
    }
    ({num x, num y})? bow;
    if (path['bogen'] case final raw?) {
      if (raw is List) throw MoodleFehler('Weg ${i + 1}: Ein Weg hat höchstens einen Bogen ("bogen": {"x", "y"}).');
      final bend = _object(raw, const {'x', 'y'}, 'Bogen von Weg ${i + 1}');
      bow = point(bend['x'], bend['y'], 'Der Bogen von Weg ${i + 1}');
    }
    if (paths.any((w) => w.from == ids[a] && w.to == ids[b])) {
      throw MoodleFehler('Der Weg von $from nach $to steht zweimal.');
    }
    paths.add((from: ids[a], to: ids[b], bow: bow));
  }
  return (
    places: places,
    paths: paths,
    look: _look(template['farben'], template['anzeige']),
    altTitle: _text(alt['titel'], 200, 'Der Titel des Alternativtexts'),
    altDescription: _text(alt['beschreibung'], 1000, 'Die Beschreibung des Alternativtexts', lines: true),
  );
}

/// The skeleton from the instance's new form and its placestore. If it does not
/// match what the app fills in, nothing is created.
({XmlDocument svg, Map<String, dynamic> store}) readMapSkeleton(String? svgcode, String? placestore) {
  Never mismatch(String what) => throw MoodleFehler(
    'Das Grundgerüst der Lernlandkarte auf dieser Instanz passt nicht zum Erwarteten ($what); nichts angelegt.',
  );
  final Object? store;
  final XmlDocument svg;
  try {
    store = jsonDecode(placestore ?? '');
    svg = XmlDocument.parse((svgcode ?? '').trim());
  } on FormatException {
    mismatch('svgcode oder placestore ist nicht lesbar');
  }
  if (store is! Map<String, dynamic> || store['mapid'] is! String || store['editmode'] is! bool) {
    mismatch('placestore ohne mapid und editmode');
  }
  if (svg.rootElement.getAttribute('id') != 'learningmap-svgmap-${store['mapid']}') {
    mismatch('die Kartenkennung im SVG ist eine andere');
  }
  for (final (tag, id) in const [
    ('style', 'learningmap-svgstyle'),
    ('g', 'backgroundGroup'),
    ('image', 'learningmap-background-image'),
    ('g', 'pathsGroup'),
    ('g', 'placesGroup'),
  ]) {
    if (_element(svg, tag, id) == null) mismatch('<$tag id="$id"> fehlt');
  }
  return (svg: svg, store: store);
}

/// The name a place carries in the drawing, "" if it has none. The label text
/// comes first: the title of a former target place keeps the plugin's suffix.
String mapPlaceName(Object? svgcode, String id) {
  if (svgcode is! String) return '';
  try {
    final svg = XmlDocument.parse(svgcode.trim());
    for (final tag in ['text', 'title']) {
      final name = _element(svg, tag, '$tag$id')?.innerText.trim() ?? '';
      if (name.isNotEmpty) return name;
    }
    return '';
  } on FormatException {
    return '';
  }
}

XmlElement? _element(XmlDocument svg, String tag, String id) =>
    svg.rootElement.findAllElements(tag).where((e) => e.getAttribute('id') == id).firstOrNull;

/// Fills the skeleton like the plugin's editor: background image, alternative
/// text, paths, places and every placestore entry. Moodle rewrites the style
/// block from the placestore when saving.
({String svgcode, String placestore}) lernlandkarteEntwurfErzeugen(
  MapDraft draft, {
  required String skeleton,
  required String nativesPlacestore,
  required String imageUrl,
  required int height,
  Map<int, String> activityNames = const {},
}) {
  final (:svg, :store) = readMapSkeleton(skeleton, nativesPlacestore);
  svg.rootElement.setAttribute('viewBox', '0 0 $mapWidth $height');
  _element(svg, 'image', 'learningmap-background-image')!
    ..setAttribute('width', '$mapWidth')
    ..setAttribute('height', '$height')
    ..setAttribute('xlink:href', imageUrl);

  String number(num n) => n == n.roundToDouble() ? '${n.toInt()}' : '$n';
  XmlElement element(String tag, Map<String, String> attributes, [List<XmlNode> children = const []]) => XmlElement(
    XmlName(tag),
    [for (final a in attributes.entries) XmlAttribute(XmlName(a.key), a.value)],
    children,
    false,
  );
  String pathId(MapPath w) => 'p${w.from.substring(1)}_${w.to.substring(1)}';
  String linkId(MapPlace o) => 'a${o.id.substring(1)}';

  for (final (tag, text) in [('title', draft.altTitle), ('desc', draft.altDescription)]) {
    if (text.isEmpty) continue;
    var node = _element(svg, tag, '$tag-${store['mapid']}');
    if (node == null) {
      node = element(tag, {'id': '$tag-${store['mapid']}'});
      svg.rootElement.children.insert(0, node);
    }
    node.children
      ..clear()
      ..add(XmlText(text));
  }

  final pathNodes = _element(svg, 'g', 'pathsGroup')!.children..clear();
  for (final w in draft.paths) {
    final a = draft.places.singleWhere((o) => o.id == w.from);
    final b = draft.places.singleWhere((o) => o.id == w.to);
    pathNodes.add(
      element('path', {
        'class': 'learningmap-path',
        'id': pathId(w),
        // The editor's spelling; the plugin reads it by splitting at blanks.
        // The control point lies twice as far out as the bow it produces.
        'd': switch (w.bow) {
          null => 'M ${number(a.x)} ${number(a.y)} L ${number(b.x)} ${number(b.y)}',
          final bow =>
            'M ${number(a.x)} ${number(a.y)} Q ${number(2 * bow.x - (a.x + b.x) / 2)} '
                '${number(2 * bow.y - (a.y + b.y) / 2)}, ${number(b.x)} ${number(b.y)}',
        },
      }),
    );
  }
  final placeNodes = _element(svg, 'g', 'placesGroup')!.children..clear();
  for (final o in draft.places) {
    // A linked place is labelled with the name of its activity, as in the editor.
    final label = switch (o.activity) {
      final a? => activityNames[a.cmid] ?? a.name,
      null => o.title,
    };
    placeNodes.add(
      element(
        'a',
        {'id': linkId(o), 'xlink:href': '', 'tabindex': '0'},
        [
          element('circle', {
            'class': [
              'learningmap-place learningmap-draggable',
              if (o.activity == null) 'learningmap-emptyplace',
              if (o.target) 'learningmap-targetplace',
            ].join(' '),
            'id': o.id,
            'cx': number(o.x),
            'cy': number(o.y),
            'r': '10',
          }),
          element('title', {'id': 'title${o.id}'}, [XmlText(label)]),
          element(
            'text',
            {'id': 'text${o.id}', 'x': number(o.x), 'y': number(o.y), 'dx': number(o.dx), 'dy': number(o.dy)},
            [XmlText(label)],
          ),
        ],
      ),
    );
  }

  store.addAll({
    // The next free number for the editor.
    'id': draft.places.length + 1,
    'places': [
      for (final o in draft.places)
        {
          'id': o.id,
          'linkId': linkId(o),
          'linkedActivity': o.activity?.cmid,
          'placecolor': null,
          'visitedcolor': null,
        },
    ],
    'paths': [
      for (final w in draft.paths)
        {'id': pathId(w), 'fid': w.from, 'sid': w.to, 'strokecolor': null, 'strokedasharray': null, 'hidepath': null},
    ],
    // If the file says nothing about starting, the first place is it, like in
    // the editor. A map without any start is possible there, too.
    'startingplaces': [
      for (final o in draft.places)
        if (o.start == true) o.id,
      if (draft.places.every((o) => o.start == null)) draft.places.first.id,
    ],
    'targetplaces': [
      for (final o in draft.places)
        if (o.target) o.id,
    ],
    ...draft.look,
    'height': height,
    'width': mapWidth,
    'version': 2024072201,
  });
  return (svgcode: svg.toXmlString(), placestore: jsonEncode(store));
}

/// Read-back check of a created map, one verdict per part. Moodle reshapes it on
/// save: it rewrites the style block from the placestore, gives the image a new
/// draft address on every load and re-indents the SVG. So the check compares
/// meaning, the file name for the image, and for the style whether each selector
/// carries its colour and labels are shown. [draft] is the draft area of the
/// read-back form's background field; the image must point into it.
Map<String, bool> checkMapReadback(
  ({String svgcode, String placestore}) expected,
  String? svgcode,
  Object? placestore, {
  required String? draft,
}) {
  final want = XmlDocument.parse(expected.svgcode);
  final wantStore = jsonDecode(expected.placestore) as Map<String, dynamic>;
  XmlDocument? got;
  try {
    got = XmlDocument.parse((svgcode ?? '').trim());
  } on FormatException {
    got = null;
  }
  final gotStore = placestore is Map ? placestore : const {};
  // On reload the plugin appends its suffix to the title of a linked target place.
  if (got != null) {
    for (final place in wantStore['places'] as List) {
      final id = (place as Map)['id'] as String;
      final title = _element(got, 'title', 'title$id');
      final name = _element(want, 'title', 'title$id')!.innerText;
      final target = (wantStore['targetplaces'] as List).contains(id);
      if (place['linkedActivity'] != null && title != null && titleNamesPlace(title.innerText, name, target: target)) {
        title.innerText = name;
      }
    }
  }

  bool same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);
  bool part(String tag, String id) {
    final a = _element(want, tag, id), b = got == null ? null : _element(got, tag, id);
    return a != null && b != null && same(_canonical(a), _canonical(b));
  }

  bool entries(List<String> keys) => keys.every((k) => same(wantStore[k], gotStore[k]));

  const placeKeys = ['places', 'startingplaces', 'targetplaces'];
  final style = got == null ? '' : _element(got, 'style', 'learningmap-svgstyle')?.innerText ?? '';
  final image = got == null ? null : _element(got, 'image', 'learningmap-background-image');
  final ownImage = draft != null && (image?.getAttribute('xlink:href') ?? '').contains('/user/draft/$draft/');
  // The declarations of one selector of this map, over all its rules.
  String rules(String selector) => [
    for (final rule in RegExp(r'([^{}]+)\{([^{}]*)\}').allMatches(style))
      if (rule[1]!.split(',').any((s) => s.trim() == '#learningmap-svgmap-${wantStore['mapid']} $selector')) rule[2]!,
  ].join(';');
  bool colour(String selector, String property, String key) => RegExp(
    '(^|;)\\s*$property:\\s*${wantStore[key]}\\s*(;|\$)',
    caseSensitive: false,
  ).hasMatch(rules(selector));
  Object rest(XmlDocument d) => _canonical(d.rootElement, skip: const {'pathsGroup', 'placesGroup', 'backgroundGroup'});

  return {
    'Hintergrundbild der Karte': part('g', 'backgroundGroup') && ownImage,
    'Orte der Karte': part('g', 'placesGroup') && entries(placeKeys),
    'Wege der Karte': part('g', 'pathsGroup') && entries(const ['paths']),
    'Aussehen der Karte':
        got != null &&
        same(rest(want), rest(got)) &&
        entries([
          for (final k in wantStore.keys)
            if (!placeKeys.contains(k) && k != 'paths') k,
        ]) &&
        colour('.learningmap-place', 'fill', 'placecolor') &&
        colour('.learningmap-place', 'stroke', 'strokecolor') &&
        colour('.learningmap-place', 'stroke-opacity', 'strokeopacity') &&
        colour('.learningmap-place.learningmap-visited', 'fill', 'visitedcolor') &&
        colour('.learningmap-path', 'stroke', 'strokecolor') &&
        colour('text', 'fill', 'textcolor') &&
        rules('text').contains('display: none') == (wantStore['showtext'] != true),
  };
}

/// Element, attributes and content regardless of spelling: indentation,
/// attribute order and `<g></g>`/`<g/>` do not count, nor do the style and the
/// children of the groups in [skip].
Object _canonical(XmlElement e, {Set<String> skip = const {}}) {
  final attributes = {
    for (final a in e.attributes)
      if (a.name.prefix != 'xmlns' && a.name.qualified != 'xmlns')
        a.name.qualified: e.name.local == 'image' && a.name.qualified == 'xlink:href' ? _fileName(a.value) : a.value,
  };
  return [
    e.name.qualified,
    for (final name in attributes.keys.toList()..sort()) '$name=${attributes[name]}',
    if (e.name.local != 'style' && !skip.contains(e.getAttribute('id')))
      for (final k in e.children)
        if (k is XmlElement)
          _canonical(k, skip: skip)
        else if ((k is XmlText || k is XmlCDATA) && (k.value ?? '').trim().isNotEmpty)
          k.value!.trim(),
  ];
}

/// The file behind the image address; an address that does not point to a file
/// of the map stays as it is.
String _fileName(String address) =>
    address.contains('draftfile.php/') || address.contains('pluginfile.php/') || address.startsWith('@@PLUGINFILE@@/')
    ? address.split('?').first.split('/').last
    : address;
