// The skeleton a new form of mod_learningmap 0.9.17 carries in `svgcode`
// (svgskeleton with editmode and mapid), reduced to the parts the app reads and
// changes. Written from scratch.

String mapSkeleton([String mapid = 'native-id']) =>
    '<svg id="learningmap-svgmap-$mapid" class="learningmap-scaling-svg" '
    'xmlns:xlink="http://www.w3.org/1999/xlink" xmlns="http://www.w3.org/2000/svg" version="1.1">\n'
    '<title id="title-$mapid"></title>\n<desc id="desc-$mapid"></desc>\n<defs></defs>\n'
    '<style id="learningmap-svgstyle" type="text/css">\n'
    '#learningmap-svgmap-$mapid .learningmap-place { fill: ; }\n</style>\n'
    '<g id="backgroundGroup">\n    <image x="0" y="0" width="800" height="600" '
    'class="learningmap-background-image" id="learningmap-background-image" xlink:href=""></image>\n</g>\n'
    '<g id="pathsGroup">\n</g>\n<g id="placesGroup">\n</g>\n</svg>';

/// Rewrites the style block from the placestore, as the plugin does on save.
String restyleLikeMoodle(String svg, Map<String, dynamic> s) => svg.replaceAll(
  RegExp(r'<style[\s\S]*style>'),
  '<style id="learningmap-svgstyle" type="text/css">\n'
  '#learningmap-svgmap-${s['mapid']} .learningmap-place {\n    fill: ${s['placecolor']};\n'
  '    stroke: ${s['strokecolor']};\n    stroke-opacity: ${s['strokeopacity']};\n}\n'
  '#learningmap-svgmap-${s['mapid']} .learningmap-place.learningmap-visited { fill: ${s['visitedcolor']}; }\n'
  '#learningmap-svgmap-${s['mapid']} .learningmap-path {\n    stroke: ${s['strokecolor']};\n    fill: none;\n}\n'
  '#learningmap-svgmap-${s['mapid']} text { fill: ${s['textcolor']}; '
  '${s['showtext'] == true ? '' : 'display: none;'} }\n</style>',
);

/// A minimal PNG header with the given size.
List<int> pngHeader(int width, int height) => [
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, //
  for (final n in [width, height]) ...[(n >> 24) & 255, (n >> 16) & 255, (n >> 8) & 255, n & 255],
  8, 6, 0, 0, 0,
];

/// A minimal JPEG: stored size and, if given, the EXIF [orientation].
List<int> jpegHeader(int width, int height, {int? orientation}) => [
  0xff, 0xd8, //
  if (orientation != null) ...[
    0xff, 0xe1, 0, 34, ...'Exif'.codeUnits, 0, 0, //
    0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0, 0, 0, 0, 0,
  ],
  0xff, 0xc0, 0, 11, 8, height >> 8, height & 255, width >> 8, width & 255, 1, 1, 0x11, 0,
  0xff, 0xd9,
];
