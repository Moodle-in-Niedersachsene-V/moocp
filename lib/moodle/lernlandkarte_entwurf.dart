// The map format (lernlandkarte.json) and what the app makes of it. It is read
// and checked only here ([readMapDraft]); SVG and placestore are built only here
// ([lernlandkarteEntwurfErzeugen]), the way the editor of mod_learningmap
// writes them.

import 'dart:convert';

import 'package:xml/xml.dart';

import 'image_size.dart';
import 'moodle_antwort.dart';

/// The plugin's unit: fixed width, the height follows the image.
const mapWidth = 800;

typedef MapPlace = ({String id, num x, num y, String title});
typedef MapPath = ({String from, String to});
typedef MapDraft = ({List<MapPlace> places, List<MapPath> paths});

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
  final rawPlaces = template['orte'];
  final rawPaths = template['wege'];
  if (template.keys.any((k) => !const {'breite', 'orte', 'wege'}.contains(k)) ||
      rawPlaces is! List ||
      rawPlaces.isEmpty ||
      rawPlaces.length > 64 ||
      rawPaths is! List ||
      rawPaths.length > 128) {
    throw MoodleFehler(
      'Die Kartenvorlage braucht 1–64 Orte und höchstens 128 Wege; erlaubt sind nur die Felder breite, orte und wege.',
    );
  }

  final places = <MapPlace>[];
  for (final (i, place) in rawPlaces.indexed) {
    final number = i + 1;
    if (place is! Map || place.keys.any((k) => !const {'id', 'x', 'y', 'titel'}.contains(k))) {
      throw MoodleFehler(
        'Ort $number darf nur id, x, y und titel enthalten; Ziele stehen nicht in lernlandkarte.json.',
      );
    }
    final id = place['id'], x = place['x'], y = place['y'], title = place['titel'] ?? '';
    if (id != 'p$number') {
      throw MoodleFehler('Ort $number muss "p$number" heißen; die Kennungen laufen von p1 an ohne Lücke.');
    }
    if (x is! num || x < 0 || x > mapWidth || y is! num || y < 0 || (height != null && y > height)) {
      throw MoodleFehler('$id braucht x von 0 bis $mapWidth und y von 0 bis ${height ?? 'zur Höhe des Bilds'}.');
    }
    if (title is! String || title.runes.length > 80 || title.runes.any((r) => r < 32 && r != 9 && r != 10)) {
      throw MoodleFehler('Der Titel von $id ist kein druckbarer Text von höchstens 80 Zeichen.');
    }
    places.add((id: 'p$number', x: x, y: y, title: title));
  }

  final ids = [for (final o in places) o.id];
  final paths = <MapPath>[];
  for (final (i, path) in rawPaths.indexed) {
    if (path is! Map || path.keys.any((k) => !const {'von', 'nach'}.contains(k))) {
      throw MoodleFehler('Weg ${i + 1} darf nur von und nach enthalten.');
    }
    final from = path['von'], to = path['nach'];
    final a = from is String ? ids.indexOf(from) : -1;
    final b = to is String ? ids.indexOf(to) : -1;
    if (a < 0 || b <= a) {
      throw MoodleFehler(
        'Weg ${i + 1} ($from nach $to) verbindet keine zwei Orte der Karte, und "von" hat die kleinere Nummer.',
      );
    }
    final next = (from: ids[a], to: ids[b]);
    if (paths.contains(next)) throw MoodleFehler('Der Weg von $from nach $to steht zweimal.');
    paths.add(next);
  }
  return (places: places, paths: paths);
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

XmlElement? _element(XmlDocument svg, String tag, String id) =>
    svg.rootElement.findAllElements(tag).where((e) => e.getAttribute('id') == id).firstOrNull;

/// Fills the skeleton like the plugin's editor: background image, paths, places
/// and every placestore entry. Colours and switches are its defaults, labels
/// are on. Moodle rewrites the style block from the placestore when saving.
({String svgcode, String placestore}) lernlandkarteEntwurfErzeugen(
  MapDraft draft, {
  required String skeleton,
  required String nativesPlacestore,
  required String imageUrl,
  required int height,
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

  final pathNodes = _element(svg, 'g', 'pathsGroup')!.children..clear();
  for (final w in draft.paths) {
    final a = draft.places.singleWhere((o) => o.id == w.from);
    final b = draft.places.singleWhere((o) => o.id == w.to);
    pathNodes.add(
      element('path', {
        'class': 'learningmap-path',
        'id': pathId(w),
        'd': 'M ${number(a.x)} ${number(a.y)} L ${number(b.x)} ${number(b.y)}',
      }),
    );
  }
  final placeNodes = _element(svg, 'g', 'placesGroup')!.children..clear();
  for (final o in draft.places) {
    placeNodes.add(
      element(
        'a',
        {'id': linkId(o), 'xlink:href': '', 'tabindex': '0'},
        [
          element('circle', {
            'class': 'learningmap-place learningmap-draggable learningmap-emptyplace',
            'id': o.id,
            'cx': number(o.x),
            'cy': number(o.y),
            'r': '10',
          }),
          element('title', {'id': 'title${o.id}'}, [XmlText(o.title)]),
          element(
            'text',
            {'id': 'text${o.id}', 'x': number(o.x), 'y': number(o.y), 'dx': '15', 'dy': '15'},
            [XmlText(o.title)],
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
        {'id': o.id, 'linkId': linkId(o), 'linkedActivity': null, 'placecolor': null, 'visitedcolor': null},
    ],
    'paths': [
      for (final w in draft.paths)
        {'id': pathId(w), 'fid': w.from, 'sid': w.to, 'strokecolor': null, 'strokedasharray': null, 'hidepath': null},
    ],
    'startingplaces': [draft.places.first.id],
    'targetplaces': <String>[],
    'placecolor': '#c01c28',
    'strokecolor': '#ffffff',
    'strokeopacity': 1,
    'textcolor': '#ffffff',
    'visitedcolor': '#26a269',
    'height': height,
    'width': mapWidth,
    'hidepaths': false,
    'usecheckmark': false,
    'version': 2024072201,
    'pulse': false,
    'hover': false,
    'showall': false,
    'showtext': true,
    'slicemode': false,
    'showwaygone': false,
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
        colour('.learningmap-place.learningmap-visited', 'fill', 'visitedcolor') &&
        colour('.learningmap-path', 'stroke', 'strokecolor') &&
        colour('text', 'fill', 'textcolor') &&
        !rules('text').contains('display: none'),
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
