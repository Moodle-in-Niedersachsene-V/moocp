part of 'lernlandkarte.dart';

/// Thrown from the approval step when the requested state is the current one.
class _NothingToChange implements Exception {}

/// What [lernlandkarteAendern] read from the working folder before its first
/// request: reading the map writes into the working folder again.
typedef _MapRequest = ({Map state, (String, List<int>)? image, Map? readState, List<int>? readImage});

class _MapState {
  _MapState(
    this.form,
    this.course,
    this.courseText,
    this.structure,
    this.read,
    this.map,
    this.images,
    this.written, [
    this.skeleton,
  ]);
  final Formular form;
  final int course;
  final String courseText;
  final KursStruktur structure;

  /// The read into the backup folder: the state before the write.
  final FormularGelesen read;
  final Map<String, Object?> map;

  /// The background image files of the map now.
  final Map<String, List<int>> images;

  /// The read state as aendern_status compares it.
  final Map<String, String> written;

  /// The form of a new map in the same section, only for a repair.
  final Formular? skeleton;

  /// The names of the activities the map links to, as the read found them.
  late final activityNames = {for (final e in read.lernlandkarteTitel.entries) e.key: e.value.$1};
}

/// The address of the background image in the draft area of the form, which
/// holds the image the map already has.
String _imageUrl(Formular form) {
  final files = (form.bereiche['backgroundfile']?['list'] as List? ?? const []).whereType<Map>();
  final url = files.map((f) => '${f['url']}'.split('?').first).singleOrNull;
  if (url == null) throw MoodleFehler('Die Adresse des Hintergrundbilds ist nicht zu lesen; nichts geändert.');
  return url;
}

/// The planned state as aendern_status compares it.
Map<String, String> _mapTarget(Map<String, String> written, String svgcode, String placestore) => {
  ...written,
  'karte': kartenPruefsumme(mapFormat(svgcode, jsonDecode(placestore))),
};

Map<String, List<int>> _imagesIn(String folder) {
  final directory = Directory(p.join(folder, 'bereiche', 'backgroundfile'));
  if (!directory.existsSync()) return {};
  return {
    for (final file in directory.listSync(recursive: true).whereType<File>())
      p.relative(file.path, from: directory.path).replaceAll(r'\', '/'): file.readAsBytesSync(),
  };
}

_MapRequest _mapRequest(int cmid, Object? karte, String? ordner, String arbeitsordner, bool complete, bool repair) {
  if (repair) {
    if (karte != null || ordner != null || complete) {
      throw MoodleFehler('reparieren steht allein (ohne karte, ordner und vollstaendig); Änderungen danach.');
    }
    return (state: const {}, image: null, readState: null, readImage: null);
  }
  if ((karte == null) == (ordner == null)) {
    throw MoodleFehler('Entweder karte oder ordner angeben.');
  }
  Map? json(String folder, String path) {
    final file = File(p.join(folder, path));
    if (!file.existsSync()) return null;
    try {
      return jsonDecode(file.readAsStringSync()) as Map;
    } catch (_) {
      throw MoodleFehler('$path ist kein JSON-Objekt; nichts geändert.');
    }
  }

  // The state last read: of the folder given, otherwise of the last
  // aktivitaet_lesen. A successful write reads the map there again.
  ({Map? state, List<int>? image}) read(String? folder) {
    for (final stand in [
      if (folder != null) p.join(folder, '.stand'),
      p.join(arbeitsordner, 'cm-$cmid', '.stand'),
    ]) {
      final state = json(stand, 'lernlandkarte.json');
      if (state != null) return (state: state, image: _imagesIn(stand).values.firstOrNull);
    }
    if (complete) {
      throw MoodleFehler('Vor vollstaendig: true die Karte mit aktivitaet_lesen lesen; nichts geändert.');
    }
    return (state: null, image: null);
  }

  if (karte != null) {
    if (karte is! Map) throw MoodleFehler('karte ist ein JSON-Objekt im Kartenformat.');
    final last = read(null);
    return (state: karte, image: null, readState: last.state, readImage: last.image);
  }
  final folder = imArbeitsordner(ordner!, arbeitsordner);
  final state = json(folder, 'lernlandkarte.json');
  final images = _imagesIn(folder);
  if (images.length > 1) {
    throw MoodleFehler('In bereiche/backgroundfile/ liegt mehr als ein Bild; nichts geändert.');
  }
  if (state == null && images.isEmpty) {
    throw MoodleFehler('Im Ordner fehlen lernlandkarte.json und das Hintergrundbild; nichts geändert.');
  }
  final last = read(folder);
  return (
    state: state ?? const {},
    image: images.isEmpty ? null : (images.keys.single, images.values.single),
    readState: last.state,
    readImage: last.image,
  );
}

/// Changes an existing map to the requested state, given in the map format
/// (lernlandkarte.json). Only the differences are written; SVG parts and
/// placestore entries the format does not know stay. Before the approval the old
/// state lands with its image in the working folder, in a form this function
/// takes back. With [reparieren] a map written faulty by an earlier version
/// ([mapDefects]) is written anew with the same content (#806). Runs as
/// [schreibvorgang] (A3, E37).
Future<String> lernlandkarteAendern(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required String arbeitsordner,
  required int cmid,
  required String name,
  Object? karte,
  String? ordner,
  bool vollstaendig = false,
  bool reparieren = false,
  void Function()? pruefeBindung,
}) async {
  final request = _mapRequest(cmid, karte, ordner, arbeitsordner, vollstaendig, reparieren);
  final ziel = Formularziel.aktivitaet(cmid);
  final backupRoot = p.join(arbeitsordner, 'karte-vorher-$cmid-${DateTime.now().microsecondsSinceEpoch}');
  var backup = '';
  String? checks;
  var mapWarnings = const <String>[];

  Future<_MapState> lesen() async {
    pruefeBindung?.call();
    final form = await formularHolen(moodle, ziel.adresse);
    if (form.modul != 'learningmap') throw MoodleFehler('Die Aktivität ist keine Lernlandkarte.');
    final course = form.kurs;
    final map = lernlandkarteLesen(form.form);
    if (course == null || map == null) {
      throw MoodleFehler('Das Lernlandkarten-Formular enthält keine lesbaren Kartendaten; nichts geändert.');
    }
    final read = await formularLesenOhneSperre(moodle, ziel, backupRoot);
    backup = read.ordner;
    final written = schreibStand(p.join(read.ordner, '.stand'));
    // Without the read state the backup is taken back as it is, older or not.
    final marker = File(p.join(read.ordner, '.stand', 'lernlandkarte.json'));
    if (marker.existsSync()) marker.deleteSync();
    final images = _imagesIn(read.ordner);
    if (images.length != 1) {
      throw MoodleFehler(
        'Das Hintergrundbild der Karte ließ sich nicht sichern (${images.length} Dateien gelesen); nichts geändert.',
      );
    }
    final title = await kursBezeichnung(moodle, course);
    final structure = await kursLesen(moodle, course);
    Formular? skeleton;
    if (reparieren && mapDefects(map['svgcode'], map['placestore']).isNotEmpty) {
      // The raw data: the map format cannot show a faulty state completely.
      File(p.join(read.ordner, 'svgcode.svg')).writeAsStringSync('${map['svgcode']}');
      File(p.join(read.ordner, 'placestore.json')).writeAsStringSync(jsonEncode(map['placestore']));
      final section = structure.nachId[structure.nachCmid[cmid]?.abschnittId]?.nummer ?? 0;
      skeleton = await formularHolen(
        moodle,
        '/course/modedit.php?add=learningmap&type=&course=$course&section=$section&return=0&sr=0',
      );
    }
    return _MapState(form, course, title, structure, read, map, images, written, skeleton);
  }

  Map<String, Object?> current(_MapState s) =>
      mapFormat(s.map['svgcode'], s.map['placestore'], activityNames: s.activityNames);

  MapChange repair(_MapState s) {
    final store = s.map['placestore'] as Map<String, dynamic>;
    final defects = mapDefects(s.map['svgcode'], store);
    if (defects.isEmpty) throw _NothingToChange();
    final image = s.images.entries.single;
    final height = mapHeight(image.key, image.value);
    final url = _imageUrl(s.form);
    final skeleton = s.skeleton!;
    final changed = repairMap(
      s.map['svgcode'] as String,
      store,
      skeleton: wertIn(skeleton.felder, 'svgcode') ?? '',
      skeletonPlacestore: wertIn(skeleton.felder, 'placestore') ?? '',
      imageUrl: url,
      height: height,
      activityNames: s.activityNames,
    );
    final before = current(s);
    final after = mapFormat(changed.svgcode, jsonDecode(changed.placestore));
    final colours = after['farben'] as Map;
    return (
      svgcode: changed.svgcode,
      placestore: changed.placestore,
      points: [
        for (final defect in defects) 'Behoben: $defect',
        if (before['breite'] != mapWidth)
          'Maß 1000 × 560 → $mapWidth × $height: Orte, Bögen und Beschriftungsabstände umgerechnet, '
              'die Orte behalten ihre Lage im Bild',
        'Orte, Ziele, Rollen und Titel bleiben; Farben: Ort ${colours['ort']}, Linie ${colours['linie']}, '
            'Text ${colours['text']}',
      ],
      placesChanged: false,
    );
  }

  bool replacesImage(_MapState s) => request.image != null && !gleicheBytes(request.image!.$2, s.images.values.single);

  // The planned change; the image address is only known after the upload.
  MapChange plan(_MapState s, {String? imageUrl}) {
    if (reparieren) return repair(s);
    final before = current(s);
    if (before['breite'] != mapWidth) {
      final faulty = mapDefects(s.map['svgcode'], s.map['placestore']).isNotEmpty;
      throw MoodleFehler(
        'Diese Karte ist ${before['breite']} breit, das Kartenformat arbeitet mit $mapWidth. Nichts geändert; '
        '${faulty ? 'sie ist fehlerhaft angelegt: erst mit reparieren: true reparieren.' : 'ändern lässt sie sich in Moodle.'}',
      );
    }
    if (request.readState case final read?) {
      if (jsonEncode(read) != jsonEncode(before) ||
          (request.readImage != null && !gleicheBytes(request.readImage!, s.images.values.single))) {
        throw MoodleFehler('Die Karte hat sich seit dem Lesen geändert. Nichts geändert; neu lesen.');
      }
    }
    final wanted = mergeMapFormat(before, request.state, complete: vollstaendig);
    // Null: the background image stays.
    final image = replacesImage(s) ? request.image : null;
    var height = image == null ? null : mapHeight(image.$1, image.$2);
    final MapDraft old;
    try {
      old = readMapDraft(before, titleLimit: null, allowEmpty: true);
    } on MoodleFehler catch (x) {
      throw MoodleFehler('Diese Karte lässt sich im Kartenformat nicht ändern: ${x.meldung} Nichts geändert.');
    }
    // The bare skeleton of an empty map knows nothing of its image yet.
    final empty = old.places.isEmpty;
    if (empty) height ??= mapHeight(s.images.keys.single, s.images.values.single);
    if ((wanted['orte'] as List).isEmpty) {
      throw MoodleFehler(
        'Das Kartenformat schreibt mindestens einen Ort; eine leere Karte stellt die App nicht her. Nichts geändert.',
      );
    }
    final draft = readMapDraft(wanted, height: height, titleLimit: null);
    // With the image unchanged, places set by hand may lie below it and stay.
    final store = s.map['placestore'] as Map<String, dynamic>;
    final limit = store['height'];
    if (height == null && limit is num) {
      final points = [
        for (final o in draft.places)
          if (!old.places.any((w) => w.id == o.id && w.y == o.y)) (o.id, o.y),
        for (final w in draft.paths)
          if (w.bow case final bow? when !old.paths.any((x) => x.bow == bow)) ('Bogen ${w.from}–${w.to}', bow.y),
      ];
      for (final (what, y) in points) {
        if (y > limit) throw MoodleFehler('$what liegt mit y $y unter dem Bild (Höhe $limit); nichts geändert.');
      }
    }
    final relinked = [
      for (final o in draft.places)
        if (o.activity != null && !old.places.any((w) => w.id == o.id && w.activity?.cmid == o.activity!.cmid)) o,
    ];
    final Map<int, String> targetNames;
    try {
      targetNames = mapTargetNames(relinked, s.structure, s.course);
    } on MoodleFehler catch (x) {
      throw MoodleFehler('${x.meldung}; nichts geändert.');
    }
    final changed = changeMap(
      old,
      draft,
      svgcode: s.map['svgcode'] as String,
      placestore: store,
      complete: vollstaendig,
      activityNames: targetNames,
      image: image == null ? null : (name: image.$1, height: height!, url: imageUrl ?? ''),
    );
    if (!empty) return changed;
    // Filled like a new map: image, size and every switch belong to it.
    final filled = lernlandkarteEntwurfErzeugen(
      draft,
      skeleton: s.map['svgcode'] as String,
      nativesPlacestore: jsonEncode(store),
      imageUrl: imageUrl ?? _imageUrl(s.form),
      height: height!,
      activityNames: targetNames,
    );
    return (
      svgcode: filled.svgcode,
      placestore: filled.placestore,
      points: changed.points,
      placesChanged: changed.placesChanged,
    );
  }

  MapChange? sent;
  final Schreibergebnis result;
  try {
    result = await schreibvorgang<_MapState>(
      moodle,
      freigaben,
      Schreibauftrag<_MapState>(
        ziel: ziel,
        ordnerSperrpfad: ordnerSchluessel(ziel, arbeitsordner),
        name: NameGeprueft<_MapState>(genannt: name, inMoodle: (s) => s.form.name, was: 'Lernlandkarte'),
        lesen: lesen,
        fertigePruefsummen: true,
        stand: (s) => {
          for (final e in {
            'name': s.form.name,
            'kurs': '${s.course} ${s.courseText}',
            'formular': _formularFelderStand(s.form),
            'bild': _hintergrundHashes(s.read) ?? '?',
            'aktivitaeten': [
              for (final a in s.structure.nachCmid.values) '${a.cmid} ${a.modul} ${a.name}',
            ].join('|'),
          }.entries)
            e.key: schreibPruefsumme(e.value),
        },
        ausgangsstand: (s) => s.written,
        zielstand: (s) {
          final change = sent ?? plan(s);
          return _mapTarget(
            {
              for (final e in s.written.entries)
                if (!replacesImage(s) || !e.key.startsWith('datei:bereiche/backgroundfile/')) e.key: e.value,
              if (replacesImage(s))
                'datei:bereiche/backgroundfile/${request.image!.$1}': sha256.convert(request.image!.$2).toString(),
            },
            change.svgcode,
            change.placestore,
          );
        },
        anfrage: (s) async {
          final planned = plan(s);
          if (planned.points.isEmpty) throw _NothingToChange();
          // Moodle applies the rule of the map only with automatic completion;
          // a frozen completion setting is not among the fields.
          final completion = wertIn(s.form.felder, 'completion');
          final rule = (wertIn(s.form.felder, 'completiontype') ?? '0') != '0' &&
              (completion == '2' ||
                  completion == null && s.form.form.querySelector('[name="unlockcompletion"]') != null);
          return FreigabeAnfrage(
            testziel: Testziel(cmids: [cmid]),
            titel: reparieren ? 'Lernlandkarte reparieren?' : 'Lernlandkarte ändern?',
            ab: fuellenAbIn(s.structure, moodle.selbstAngelegt, [cmid]),
            punkte: [
              'Lernlandkarte „${s.form.name}" (cmid $cmid, ${s.courseText})'
                  '${planned.placesChanged && rule ? ' – hat eine eigene Abschlussregel, ihr Abschluss kann sich ändern' : ''}',
              ...planned.points,
            ],
            vergleich: const [],
          );
        },
        aktionen: (s) => [
          Schreibaktion('Lernlandkarte „${s.form.name}" (cmid $cmid) speichern', () async {
            pruefeBindung?.call();
            String? url;
            if (replacesImage(s)) {
              final urls = await bereichSetzen(
                moodle,
                s.form,
                BereichAenderung('backgroundfile', {request.image!.$1: request.image!.$2}, s.images),
              );
              url = urls.values.single;
            }
            final before = {
              for (final field in const ['svgcode', 'placestore']) field: wertIn(s.form.felder, field) ?? '',
            };
            final change = sent = plan(s, imageUrl: url);
            setze(s.form.felder, 'svgcode', change.svgcode);
            setze(s.form.felder, 'placestore', change.placestore);
            pruefeBindung?.call();
            return () async {
              await absenden(
                moodle,
                s.form,
                aendert: const {'svgcode', 'placestore'},
                senden: (pfad, felder, {aendert}) => moodle.senden(pfad, felder, aendert: aendert, ausgang: before),
              );
            };
          }),
        ],
        pruefen: (s) async {
          pruefeBindung?.call();
          final change = sent;
          if (change == null) return const Rueckprobe(abweichungen: ['nichts gesendet']);
          final form = await formularHolen(moodle, ziel.adresse);
          final read = await formularLesenOhneSperre(moodle, ziel, arbeitsordner);
          final newImage = replacesImage(s);
          final images = _imagesIn(read.ordner);
          final source = request.image?.$2;
          final imageOk = !newImage
              ? _gleicheHintergrund(_hintergrundHashes(s.read), read)
              : images.length == 1 && mapImageKept(source!, images.values.single);
          final parts = <String, bool>{
            ...checkMapReadback(
              (svgcode: change.svgcode, placestore: change.placestore),
              read.lernlandkarte?['svgcode'] as String?,
              read.lernlandkarte?['placestore'],
              draft: wertIn(read.werte, 'backgroundfile'),
            ),
            'Hintergrunddatei': imageOk,
            'Name und Kurs': read.name == s.form.name && read.kurs == s.course,
            'Formularfelder': _gleicheFormularFelder(s.form, form, nachSpeichern: true, dateiliste: !newImage),
            'Textfelder': _gleicheFelder(s.read, read),
            'Einstellungen': _gleicheEinstellungen(s.read, read, beschriftungenNeu: true, bildNeu: newImage),
          };
          checks = parts.entries.map((e) => '${e.key} ${e.value ? 'ok' : 'abweichend'}').join('; ');
          final placestore = read.lernlandkarte?['placestore'];
          if (placestore is Map<String, dynamic>) {
            mapWarnings = await checkLearningMapWarnings(
              moodle,
              LearningMapGraph.fromPlacestore(placestore),
              s.structure,
            );
          }
          return Rueckprobe(abweichungen: [for (final e in parts.entries) if (!e.value) e.key]);
        },
        meldung: (s, _) => 'Lernlandkarte „${s.form.name}" zurückgelesen',
        nachsatz: (s) => [
          [
            if (checks != null) 'Rückleseprüfung: $checks.',
            reparieren
                ? 'Der alte Stand samt Bild, svgcode.svg und placestore.json (bis zum Beenden der App) liegt in $backup .'
                : ((s.map['placestore'] as Map)['places'] as List).isEmpty
                ? 'Die Karte war vorher leer; zu einer leeren Karte führt die App nicht zurück.'
                : 'Alter Stand samt Hintergrundbild (bis zum Beenden der App): $backup — zurück mit '
                      'lernlandkarte_aendern(ordner, vollstaendig: true).',
          ].join(' '),
          if (mapWarnings.isNotEmpty) 'Hinweise zur Lernlandkarte:\n- ${mapWarnings.join('\n- ')}',
        ].join('\n'),
      ),
    );
  } on _NothingToChange {
    return reparieren
        ? 'Nichts zu reparieren: Die Karte weicht nicht vom Erwarteten des Plugins ab. Nichts gesendet.'
        : 'Nichts zu ändern: Die Karte zeigt diesen Stand schon. Nichts gesendet.';
  }
  return result.text;
}
