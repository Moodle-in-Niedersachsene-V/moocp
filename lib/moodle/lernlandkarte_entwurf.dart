// The map format (lernlandkarte.json) and what the app makes of it. It is read
// and checked only here ([readMapDraft]); SVG and placestore are built only here
// ([lernlandkarteEntwurfErzeugen]), the way the editor of mod_learningmap
// writes them.

import 'dart:convert';

import 'package:xml/xml.dart';

import 'image_size.dart';
import 'lernlandkarte.dart' show ortsziel, titleNamesPlace;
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

/// The longest planned title of a place.
const _titleLimit = 80;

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

final _placeId = RegExp(r'^p(0|[1-9][0-9]{0,5})$');
int _number(String id) => int.parse(id.substring(1));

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
String _text(Object? value, int? max, String what, {bool lines = false}) {
  value ??= '';
  if (value is! String ||
      (max != null && value.runes.length > max) ||
      value.runes.any((r) => r < 32 && !(lines && (r == 9 || r == 10)))) {
    final kind = lines ? 'druckbarer Text' : 'einzeiliger Text';
    throw MoodleFehler('$what ist kein $kind${max == null ? '' : ' von höchstens $max Zeichen'}.');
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
/// [titleLimit] null: an existing map, whose titles are kept however long they are.
MapDraft readMapDraft(Object? template, {int? height, int? titleLimit = _titleLimit}) {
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
    final place = _object(raw, const {
      'id', 'x', 'y', 'titel', 'beschriftung', 'startort', 'zielort', 'ziel', //
    }, 'Ort ${i + 1}');
    // The editor of the plugin starts at p0 and leaves gaps after deleting.
    final id = place['id'];
    if (id is! String || !_placeId.hasMatch(id) || places.any((o) => o.id == id)) {
      throw MoodleFehler('Ort ${i + 1} braucht eine eigene Kennung "p<Nummer>", etwa "p${i + 1}".');
    }
    final at = point(place['x'], place['y'], id);
    final label = _object(place['beschriftung'] ?? const {'dx': 15, 'dy': 15}, const {
      'dx',
      'dy',
    }, 'Beschriftung von $id');
    final dx = label['dx'], dy = label['dy'];
    if (dx is! num || dy is! num || dx.abs() > mapWidth || dy.abs() > mapWidth) {
      throw MoodleFehler('Die Beschriftung von $id braucht dx und dy, den Abstand zur Mitte des Orts.');
    }
    MapActivity? activity;
    if (place['ziel'] case final raw?) {
      final link = _object(raw, const {'cmid', 'name'}, 'Ziel von $id');
      final cmid = link['cmid'];
      // The longest activity name Moodle stores.
      final name = _text(link['name'], 1333, 'Der Name des Ziels von $id');
      if (cmid is! int || cmid < 1 || name.trim().isEmpty) {
        throw MoodleFehler('Das Ziel von $id braucht "cmid" und "name", den Namen der Aktivität wie in Moodle.');
      }
      activity = (cmid: cmid, name: name);
    }
    places.add((
      id: id,
      x: at.x,
      y: at.y,
      title: _text(place['titel'], titleLimit, 'Der Titel von $id'),
      dx: dx,
      dy: dy,
      start: place['startort'] == null ? null : _flag(place['startort'], '"startort" von $id'),
      target: _flag(place['zielort'], '"zielort" von $id'),
      activity: activity,
    ));
  }

  final ids = [for (final o in places) o.id];
  final paths = <MapPath>[];
  for (final (i, raw) in rawPaths.indexed) {
    final path = _object(raw, const {'von', 'nach', 'bogen'}, 'Weg ${i + 1}');
    final from = path['von'], to = path['nach'];
    if (from is! String || to is! String || !ids.contains(from) || !ids.contains(to) || _number(from) >= _number(to)) {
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
    if (paths.any((w) => w.from == from && w.to == to)) {
      throw MoodleFehler('Der Weg von $from nach $to steht zweimal.');
    }
    paths.add((from: from, to: to, bow: bow));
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

int _nextNumber(List<MapPlace> places) => places.map((o) => _number(o.id)).reduce((a, b) => a > b ? a : b) + 1;
String _linkId(String id) => 'a${_number(id)}';
String _pathId(String from, String to) => 'p${_number(from)}_${_number(to)}';
String _numberText(num n) => n == n.roundToDouble() ? '${n.toInt()}' : '$n';

Map<String, Object?> _placeEntry(MapPlace o) => {
  'id': o.id,
  'linkId': _linkId(o.id),
  'linkedActivity': o.activity?.cmid,
  'placecolor': null,
  'visitedcolor': null,
};

Map<String, Object?> _pathEntry(MapPath w) => {
  'id': _pathId(w.from, w.to),
  'fid': w.from,
  'sid': w.to,
  'strokecolor': null,
  'strokedasharray': null,
  'hidepath': null,
};

/// If the file says nothing about starting, the first place is it, like in the
/// editor. A map without any start is possible there, too.
List<String> _startingPlaces(MapDraft draft) => [
  for (final o in draft.places)
    if (o.start == true) o.id,
  if (draft.places.every((o) => o.start == null)) draft.places.first.id,
];

XmlElement _tag(String tag, Map<String, String> attributes, [List<XmlNode> children = const []]) => XmlElement(
  XmlName(tag),
  [for (final a in attributes.entries) XmlAttribute(XmlName(a.key), a.value)],
  children,
  false,
);

/// The editor's spelling; the plugin reads it by splitting at blanks. The
/// control point lies twice as far out as the bow it produces.
String _pathData(MapPlace a, MapPlace b, ({num x, num y})? bow) => bow == null
    ? 'M ${_numberText(a.x)} ${_numberText(a.y)} L ${_numberText(b.x)} ${_numberText(b.y)}'
    : 'M ${_numberText(a.x)} ${_numberText(a.y)} Q ${_numberText(2 * bow.x - (a.x + b.x) / 2)} '
          '${_numberText(2 * bow.y - (a.y + b.y) / 2)}, ${_numberText(b.x)} ${_numberText(b.y)}';

String _placeClass(MapPlace o) => [
  'learningmap-place learningmap-draggable',
  if (o.activity == null) 'learningmap-emptyplace',
  if (o.target) 'learningmap-targetplace',
].join(' ');

XmlElement _placeNode(MapPlace o, String label) => _tag(
  'a',
  {'id': _linkId(o.id), 'xlink:href': '', 'tabindex': '0'},
  [
    _tag('circle', {'class': _placeClass(o), 'id': o.id, 'cx': _numberText(o.x), 'cy': _numberText(o.y), 'r': '10'}),
    _tag('title', {'id': 'title${o.id}'}, [XmlText(label)]),
    _tag(
      'text',
      {'id': 'text${o.id}', 'x': _numberText(o.x), 'y': _numberText(o.y), 'dx': _numberText(o.dx), 'dy': _numberText(o.dy)},
      [XmlText(label)],
    ),
  ],
);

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

  for (final (tag, text) in [('title', draft.altTitle), ('desc', draft.altDescription)]) {
    if (text.isEmpty) continue;
    var node = _element(svg, tag, '$tag-${store['mapid']}');
    if (node == null) {
      node = _tag(tag, {'id': '$tag-${store['mapid']}'});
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
    pathNodes.add(_tag('path', {'class': 'learningmap-path', 'id': _pathId(w.from, w.to), 'd': _pathData(a, b, w.bow)}));
  }
  final placeNodes = _element(svg, 'g', 'placesGroup')!.children..clear();
  for (final o in draft.places) {
    // A linked place is labelled with the name of its activity, as in the editor.
    final label = switch (o.activity) {
      final a? => activityNames[a.cmid] ?? a.name,
      null => o.title,
    };
    placeNodes.add(_placeNode(o, label));
  }

  store.addAll({
    // The next free number for the editor.
    'id': _nextNumber(draft.places),
    'places': [for (final o in draft.places) _placeEntry(o)],
    'paths': [for (final w in draft.paths) _pathEntry(w)],
    'startingplaces': _startingPlaces(draft),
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
      final name = _element(want, 'title', 'title$id')?.innerText;
      final target = (wantStore['targetplaces'] as List).contains(id);
      if (place['linkedActivity'] != null &&
          title != null &&
          name != null &&
          titleNamesPlace(title.innerText, name, target: target)) {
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
  // A map built with an older plugin may lack a colour; nothing to compare then.
  bool colour(String selector, String property, String key) =>
      wantStore[key] == null ||
      RegExp('(^|;)\\s*$property:\\s*${wantStore[key]}\\s*(;|\$)', caseSensitive: false).hasMatch(rules(selector));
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
    final title = mapPlaceName(svgcode, id);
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
      store[key] is String ? store[key] as String : shown ?? fallback;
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
            : store[key] == true || (key == 'showtext' && !styled && !store.containsKey(key)),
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

/// Writes the differences between [before] and [after] into the drawing and the
/// placestore of an existing map. Everything else stays as it is, including what
/// the map format does not know. [points] names each difference for the
/// approval; empty means nothing to write.
({String svgcode, String placestore, List<String> points, bool placesChanged}) changeMap(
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
  String labelOf(String id) => mapPlaceName(svgcode, id);
  String named(String id) => labelOf(id).isEmpty ? id : '$id „${labelOf(id)}"';
  String target(MapActivity? a) => a == null ? 'ohne' : '„${activityNames[a.cmid] ?? a.name}" (cmid ${a.cmid})';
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

  final starting = _startingPlaces(after).toSet();
  for (final o in after.places) {
    final was = old[o.id];
    final start = was == null || after.places.any((p) => p.start != null) ? starting.contains(o.id) : was.start == true;
    if (was == null) {
      final label = o.activity == null ? o.title : activityNames[o.activity!.cmid] ?? o.activity!.name;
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
    final label = o.activity != null
        ? (relinked ? activityNames[o.activity!.cmid] ?? o.activity!.name : null)
        : (retitled ? o.title : null);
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
          node.children
            ..clear()
            ..add(XmlText(shown));
        }
      }
    }
  }

  for (final w in after.paths) {
    final was = before.paths.where((x) => same(w, x)).firstOrNull;
    final a = now[w.from]!, b = now[w.to]!;
    if (was == null) {
      need('g', 'pathsGroup').children.add(
        _tag('path', {'class': 'learningmap-path', 'id': _pathId(w.from, w.to), 'd': _pathData(a, b, w.bow)}),
      );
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
    var node = _element(svg, tag, '$tag-${store['mapid']}');
    if (node == null) {
      node = _tag(tag, {'id': '$tag-${store['mapid']}'});
      svg.rootElement.children.insert(0, node);
    }
    node.children
      ..clear()
      ..add(XmlText(to));
    points.add('$label: „$to"');
    drawn = true;
  }

  if (image != null) {
    svg.rootElement.setAttribute('viewBox', '0 0 $mapWidth ${image.height}');
    need('image', 'learningmap-background-image')
      ..setAttribute('width', '$mapWidth')
      ..setAttribute('height', '${image.height}')
      ..setAttribute('xlink:href', image.url);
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

/// What of an existing map deviates from what the plugin reads, as earlier
/// versions of the app wrote it (#806). Empty for a sound map, also one saved by
/// an older plugin that does not know every switch.
List<String> mapDefects(Object? svgcode, Object? placestore) {
  final XmlDocument svg;
  try {
    svg = XmlDocument.parse('$svgcode'.trim());
  } on FormatException {
    return const [];
  }
  final store = placestore is Map ? placestore : const {};
  final image = _element(svg, 'image', 'learningmap-background-image');
  final paths = store['paths'] is List ? store['paths'] as List : const [];
  final old = paths.where((e) => e is Map && (e['fid'] == null || e['sid'] == null)).length;
  final size = _viewBox(svg);
  return [
    if ((image?.getAttribute('xlink:href') ?? image?.getAttribute('href') ?? '').isEmpty)
      'Hintergrundbild nicht eingebunden (es wird nicht gezeichnet)',
    if (old > 0)
      '$old ${old == 1 ? 'Weg' : 'Wege'} in alter Form (from/to): Nach einem Abschluss erscheint der nächste Ort nicht',
    if (svg.rootElement.findAllElements('style').isEmpty)
      'Stilblock fehlt: Farben, „besucht“ und Verbergen wirken nicht, alle Wege sind von Anfang an sichtbar',
    // Only both together: older plugin versions lack single switches.
    if (!store.containsKey('hidepaths') && !store.containsKey('usecheckmark')) 'Anzeigeschalter fehlen',
    if (size != null && size.width == 1000 && size.height == 560) 'altes Maß 1000 × 560',
  ];
}

/// The state of a faulty map, written anew like a created one: the same places,
/// paths, targets, roles, titles and look in the skeleton of the instance.
/// Places keep their spot in the picture: the old area is stretched to
/// [mapWidth] × [height], distances of labels only scale with the width.
({String svgcode, String placestore}) repairMap(
  String svgcode,
  Map<String, dynamic> placestore, {
  required String skeleton,
  required String skeletonPlacestore,
  required String imageUrl,
  required int height,
  Map<int, String> activityNames = const {},
}) {
  final gaps = <String>[];
  final state = mapFormat(svgcode, placestore, activityNames: activityNames, gaps: gaps);
  if (gaps.isNotEmpty) {
    throw MoodleFehler('Die Reparatur ginge mit Verlust: ${gaps.join(' ')} Nichts geändert.');
  }
  final size = _viewBox(XmlDocument.parse(svgcode.trim()));
  final fx = size == null ? 1 : mapWidth / size.width;
  final fy = size == null ? 1 : height / size.height;
  num scaled(Object? value, num factor) => factor == 1 ? value! as num : ((value! as num) * factor).round();
  final names = {...activityNames};
  final places = [
    for (final place in state['orte'] as List<Map<String, Object?>>)
      {
        ...place,
        'x': scaled(place['x'], fx),
        'y': scaled(place['y'], fy),
        'beschriftung': {
          for (final e in (place['beschriftung']! as Map).entries) e.key: scaled(e.value, fx),
        },
        if (place['titel'] case final String title) 'titel': title.replaceAll(RegExp(r'[\x00-\x1f]+'), ' '),
        if (place['ziel'] case final Map link)
          'ziel': {
            'cmid': link['cmid'],
            // A target outside the course keeps the name in the drawing.
            'name': names.putIfAbsent(link['cmid'] as int, () {
              final label = mapPlaceName(svgcode, place['id']! as String);
              return label.isEmpty ? link['name']! as String : label;
            }),
          },
      },
  ];
  final paths = [
    for (final path in state['wege'] as List<Map<String, Object?>>)
      {
        ...path,
        if (path['bogen'] case final Map bow) 'bogen': {'x': scaled(bow['x'], fx), 'y': scaled(bow['y'], fy)},
      },
  ];
  final draft = readMapDraft(
    {...state, 'breite': mapWidth, 'orte': places, 'wege': paths},
    height: height,
    titleLimit: null,
  );
  // The skeleton carries the id of a new map; this one keeps its own.
  final fresh = readMapSkeleton(skeleton, skeletonPlacestore).store['mapid'] as String;
  return lernlandkarteEntwurfErzeugen(
    draft,
    skeleton: skeleton.replaceAll(fresh, placestore['mapid'] as String),
    nativesPlacestore: jsonEncode(placestore),
    imageUrl: imageUrl,
    height: height,
    activityNames: names,
  );
}
