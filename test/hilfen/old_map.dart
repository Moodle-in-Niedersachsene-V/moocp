// A Lernlandkarte as moocp wrote it before #800 (commit e9acce0a): 1000 × 560, a
// rectangle instead of the image, no style block, paths as from/to and none of
// the colours and switches in the placestore.
const oldMapMapid = 'm1';

String _place(String n, int x, int y, String title) =>
    '<a id="a$n" xlink:href="" tabindex="0">'
    '<circle id="p$n" class="learningmap-place learningmap-draggable learningmap-emptyplace" '
    'cx="$x" cy="$y" r="22" fill="#fff" stroke="#2563eb" stroke-width="6"/>'
    '<title id="titlep$n">$title</title>'
    '<text id="textp$n" x="$x" y="$y" dx="34" dy="8" fill="#172554" font-family="sans-serif" font-size="20">$title</text>'
    '</a>';

String _path(String id, String d) =>
    '<path id="$id" class="learningmap-path" d="$d" fill="none" stroke="#64748b" stroke-width="8" stroke-linecap="round"/>';

String oldMapSvg() =>
    '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="1000" height="560" viewBox="0 0 1000 560">\n'
    '<rect id="learningmap-background-image" class="learningmap-background-image" x="0" y="0" width="1000" height="560" fill="#f4f7fb"/>\n'
    '<g id="pathsGroup">${_path('p1_2', 'M 100 280 L 500 140')}${_path('p2_3', 'M 500 140 L 900 560')}</g>'
    '<g id="placesGroup">${_place('1', 100, 280, 'ZZ Seite')}${_place('2', 500, 140, 'ZZ Zweite Seite')}'
    '${_place('3', 900, 560, 'ZZ Geplant')}</g></svg>';

Map<String, dynamic> oldMapStore() => {
  'mapid': oldMapMapid,
  'editmode': true,
  'places': [
    for (final (n, cmid) in const [('1', 102), ('2', 103), ('3', null)])
      {'id': 'p$n', 'linkId': 'a$n', 'linkedActivity': cmid, 'placecolor': null, 'visitedcolor': null},
  ],
  'paths': [
    {'id': 'p1_2', 'from': 'p1', 'to': 'p2'},
    {'id': 'p2_3', 'from': 'p2', 'to': 'p3'},
  ],
  'startingplaces': ['p1'],
  'targetplaces': <String>[],
};
