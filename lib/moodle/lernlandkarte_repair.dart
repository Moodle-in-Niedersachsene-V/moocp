// Maps earlier versions of the app wrote faulty (#806): finding what deviates
// ([mapDefects]) and writing them anew ([repairMap]).

part of 'lernlandkarte_entwurf.dart';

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
  // A map nobody has drawn on yet is the bare skeleton, not a faulty one.
  if (paths.isEmpty && (store['places'] is! List || (store['places'] as List).isEmpty)) return const [];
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
