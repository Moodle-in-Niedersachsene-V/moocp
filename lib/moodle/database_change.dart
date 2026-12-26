// datenbank_aendern: request, approval, writing and read back
// (database_fields.dart).
part of 'database_fields.dart';

// ---- Request ---------------------------------------------------------------

/// A field as it will be after the actions so far. [before] is null for a new
/// one.
class _Planned {
  _Planned(this.before, this.type, this.values);
  final _Field? before;
  final String? type;
  Map<String, Object?> values;
  bool deleted = false;

  String get name => '${values['name']}';
}

class _Step {
  _Step(this.action);
  final String action;

  /// The field and its name when this step runs.
  _Planned? field;
  String fieldName = '';

  /// What the step sets; for a field like [_Field.values].
  Map<String, Object?> values = const {};
  String template = '';
  String text = '';
  bool descending = false;

  /// The options Moodle would no longer offer.
  List<String> removed = const [];
}

typedef _Plan = ({List<_Step> steps, List<_Planned> fields, List<String> hints});

void _allowed(String action, Map a, Iterable<String> keys) {
  final unknown = a.keys.where((k) => !keys.contains(k)).toList();
  if (unknown.isNotEmpty) {
    throw MoodleFehler('$action: ${unknown.join(', ')} gibt es hier nicht. Möglich: ${keys.join(', ')}.');
  }
}

String _line(String action, String key, Object? value, {bool empty = false}) {
  final s = '${value ?? ''}'.trim();
  if ((s.isEmpty && !empty) || s.length > 255 || RegExp(r'[\r\n]').hasMatch(s)) {
    throw MoodleFehler('$action: $key ist eine Zeile mit höchstens 255 Zeichen${empty ? '' : ', nicht leer'}.');
  }
  return s;
}

final _tag = RegExp(r'\[\[([^\[\]]+)\]\]');

/// The field values an action names; [form] is the form of this field type.
Map<String, Object?> _wished(String action, Map<String, Object?> a, String type, dom.Element form) {
  final out = <String, Object?>{};
  if (a.containsKey('name')) out['name'] = _line(action, 'name', a['name']);
  if (a.containsKey('beschreibung')) out['beschreibung'] = _line(action, 'beschreibung', a['beschreibung'], empty: true);
  if (a.containsKey('pflicht')) {
    out['pflicht'] = a['pflicht'] is bool ? a['pflicht'] : (throw MoodleFehler('$action: pflicht ist true oder false.'));
  }
  if (a.containsKey('optionen')) {
    if (!_optionTypes.contains(type)) {
      throw MoodleFehler('$action: optionen gibt es nur bei ${_optionTypes.join(', ')}.');
    }
    final o = a['optionen'];
    if (o is! List || o.isEmpty) throw MoodleFehler('$action: optionen ist eine Liste mit mindestens einem Eintrag.');
    out['optionen'] = [for (final x in o) _line(action, 'Option', x)];
  }
  if (a.containsKey('parameter')) {
    final p = a['parameter'];
    if (p is! Map || p.isEmpty) throw MoodleFehler('$action: parameter ist {"param1": …}.');
    out['parameter'] = <String, Object>{
      for (final e in p.entries)
        '${e.key}': () {
          final key = '${e.key}';
          final control = form.querySelector('[name="$key"]');
          if (!_parameterKey.hasMatch(key) ||
              control == null ||
              control.attributes['type'] == 'hidden' ||
              (key == 'param1' && _optionTypes.contains(type))) {
            throw MoodleFehler('$action: Den Parameter $key hat ein Feld vom Typ $type nicht.');
          }
          if (_isCheckbox(form, key)) {
            return e.value is bool ? e.value as Object : (throw MoodleFehler('$action: $key ist true oder false.'));
          }
          final value = _line(action, key, e.value, empty: true);
          if (control.localName == 'select' &&
              !control.querySelectorAll('option').any((o) => o.attributes['value'] == value)) {
            throw MoodleFehler('$action: $key ist eines von '
                '${control.querySelectorAll('option').map((o) => o.attributes['value']).join(', ')}.');
          }
          if (type == 'picture' && key != 'param3' && value.isNotEmpty && num.tryParse(value) == null) {
            throw MoodleFehler('$action: $key ist eine Zahl.');
          }
          return value as Object;
        }(),
    };
  }
  return out;
}

Map<String, Object?> _merged(Map<String, Object?> old, Map<String, Object?> changes) => {
      ...old,
      ...changes,
      if (changes['parameter'] case final Map<String, Object> p)
        'parameter': <String, Object>{...?old['parameter'] as Map<String, Object>?, ...p},
    };

/// The new texts of a field must not bring code: Moodle puts name and
/// description into the page as HTML where a template names them.
void _checkFieldTexts(Map<String, Object?> wished, Map<String, Object?>? old) {
  String all(Map<String, Object?>? v) => [
        ?v?['name'],
        ?v?['beschreibung'],
        ...?v?['optionen'] as List?,
        ...?(v?['parameter'] as Map?)?.values,
      ].whereType<String>().join('\n');
  checkEditorText(all(wished), all(old), where: 'Feldern');
}

/// [newForms]: the form of a new field per type the actions name.
_Plan _plan(_State state, Map<String, dom.Element> newForms, Map<int, dom.Element> forms,
    List<Map<String, Object?>> actions) {
  final fields = [for (final f in state.fields) _Planned(f, f.type, f.values)];
  final steps = <_Step>[];
  final hints = <String>[];
  var templatesStarted = false;

  List<_Planned> live() => [for (final f in fields) if (!f.deleted) f];

  _Planned find(String action, Object? raw) {
    final matches = [
      ...live().where((f) => '${f.before?.id}' == '$raw'),
      ...live().where((f) => f.name == '$raw'),
    ];
    return matches.firstOrNull ??
        (throw MoodleFehler('$action: Das Feld $raw gibt es nicht (datenbank_lesen).'));
  }

  void nameFree(String action, String name, _Planned? own) {
    if (live().any((f) => f != own && f.name.toLowerCase() == name.toLowerCase())) {
      throw MoodleFehler('$action: Ein Feld „$name" gibt es schon.');
    }
  }

  for (final a in actions) {
    final action = '${a['art']}';
    final step = _Step(action);
    steps.add(step);
    if (action.startsWith('feld_') && templatesStarted) {
      throw MoodleFehler('$action: Die Aktionen zu Feldern stehen vor denen zu Vorlagen; Moodle ändert sonst die '
          'gerade gespeicherte Vorlage.');
    }
    switch (action) {
      case 'feld_neu':
        _allowed(action, a, ['art', 'typ', 'name', 'beschreibung', 'pflicht', 'optionen', 'parameter']);
        final type = '${a['typ']}';
        final form = newForms[type];
        if (form == null) {
          throw MoodleFehler('$action: Den Feldtyp „$type" bietet die Instanz nicht an. Möglich: ${state.types.join(', ')}.');
        }
        if (!a.containsKey('name')) throw MoodleFehler('feld_neu braucht name.');
        if (_optionTypes.contains(type) && !a.containsKey('optionen')) {
          throw MoodleFehler('feld_neu: Ein Feld vom Typ $type braucht optionen.');
        }
        step.values = _wished(action, a, type, form);
        _checkFieldTexts(step.values, null);
        nameFree(action, '${step.values['name']}', null);
        final field = _Planned(null, type, step.values);
        fields.add(field);
        step.field = field;
        step.fieldName = field.name;
      case 'feld_aendern':
        _allowed(action, a, ['art', 'feld', 'name', 'beschreibung', 'pflicht', 'optionen', 'parameter']);
        final field = find(action, a['feld']);
        final form = field.before == null ? newForms[field.type] : forms[field.before!.id];
        if (field.type == null || form == null) {
          throw MoodleFehler('$action: Den Typ des Feldes „${field.name}" kennt die Instanz nicht.');
        }
        step.values = _wished(action, a, field.type!, form);
        if (step.values.isEmpty) throw MoodleFehler('feld_aendern nennt nichts, was sich ändern soll.');
        _checkFieldTexts(step.values, field.values);
        if (step.values['name'] case final String n) nameFree(action, n, field);
        step.field = field;
        step.fieldName = field.name;
        if (field.before != null) {
          if (step.values['optionen'] case final List<String> now) {
            step.removed = [for (final o in field.values['optionen'] as List<String>) if (!now.contains(o)) o];
          }
        }
        field.values = _merged(field.values, step.values);
      case 'feld_loeschen':
        _allowed(action, a, ['art', 'feld']);
        final field = find(action, a['feld']);
        step.field = field;
        step.fieldName = field.name;
        field.deleted = true;
      case 'sortierung':
        _allowed(action, a, ['art', 'feld', 'absteigend']);
        final down = a['absteigend'] ?? false;
        if (down is! bool) throw MoodleFehler('$action: absteigend ist true oder false.');
        step.descending = down;
        if ('${a['feld']}' != '0') {
          step.field = find(action, a['feld']);
          step.fieldName = step.field!.name;
        }
      case 'vorlage_speichern' || 'vorlage_zuruecksetzen':
        final save = action == 'vorlage_speichern';
        _allowed(action, a, ['art', 'vorlage', if (save) 'text']);
        templatesStarted = true;
        final name = '${a['vorlage']}';
        final possible = save ? _templates.keys.where((k) => k != 'css').toSet() : _resettable;
        if (!possible.contains(name)) {
          throw MoodleFehler('$action: vorlage ist eine von ${possible.join(', ')}. Die CSS-Vorlage liest die App nur, '
              'die JavaScript-Vorlage bleibt gesperrt (A8).');
        }
        if (live().isEmpty) throw MoodleFehler('$action: Vorlagen gibt es erst mit dem ersten Feld (feld_neu davor).');
        step.template = name;
        if (!save) break;
        step.text = _lines('${a['text'] ?? ''}');
        if (step.text.isEmpty) {
          throw MoodleFehler('$action: text darf nicht leer sein (Standard: vorlage_zuruecksetzen).');
        }
        checkEditorText(step.text, state.templates[name] ?? '', where: 'Datenbankvorlagen');
        final names = {for (final f in live()) f.name.toLowerCase(): f.name};
        final counts = <String, int>{};
        for (final m in _tag.allMatches(step.text)) {
          final tag = m.group(1)!;
          if (names.containsKey(tag.toLowerCase())) {
            counts[tag.toLowerCase()] = (counts[tag.toLowerCase()] ?? 0) + 1;
          } else if (!names.containsKey(tag.replaceFirst(RegExp(r'#(id|name|description)$'), '').toLowerCase())) {
            hints.add('Vorlage $name: Ein Feld „$tag" gibt es nicht; [[$tag]] bleibt als Text stehen.');
          }
        }
        final twice = [for (final e in counts.entries) if (e.value > 1) '[[${names[e.key]}]]'];
        if (name == 'eingabe' && twice.isNotEmpty) {
          throw MoodleFehler('$action: In der Eingabevorlage steht ${twice.join(', ')} mehrfach; Moodle speichert sie '
              'dann nicht, meldet aber Erfolg. Nichts geändert.');
        }
        if (name == 'eingabe') {
          for (final f in live()) {
            if (f.values['pflicht'] != true || counts.containsKey(f.name.toLowerCase())) continue;
            hints.add('Vorlage eingabe: Das Pflichtfeld „${f.name}" fehlt; so kann niemand einen Eintrag speichern.');
          }
        }
      default:
        throw MoodleFehler('art „$action" gibt es nicht. Möglich: feld_neu, feld_aendern, feld_loeschen, sortierung, '
            'vorlage_speichern, vorlage_zuruecksetzen.');
    }
  }
  return (steps: steps, fields: fields, hints: hints.toSet().toList());
}

/// Why this step needs a database without entries, or null.
String? _danger(_Step s) {
  if (s.field?.before == null) return null;
  if (s.action == 'feld_loeschen') return 'Ein Feld löschen';
  return s.removed.isEmpty ? null : 'Optionen entfernen oder umbenennen';
}

Future<void> _requireUntouched(MoodleZugang moodle, int cmid, int? course, String what) async {
  if (await untouchedSinceCreated(moodle, cmid, course)) return;
  throw MoodleFehler('Abgebrochen, nichts geändert: $what kann Inhalte von Lernenden zerstören, und ob es Einträge '
      'gibt, zeigt Moodle nicht. Das geht nur an einer Datenbank, die die App in dieser Sitzung selbst verborgen '
      'angelegt hat und die noch verborgen ist. Neue Felder und Optionen, Namen, Vorlagen und die Sortierung gehen. '
      'Das erledigt die Lehrkraft in Moodle: ${moodle.basis}$_base/field.php?id=$cmid');
}

// ---- Approval --------------------------------------------------------------

const _templateNames = {
  'liste': 'Liste samt Kopf und Fuß',
  'einzel': 'Einzelansicht',
  'suche': 'erweiterte Suche',
  'eingabe': 'Eingabe',
  'rss': 'RSS samt Titel',
};

String _short(String s) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length <= 80 ? t : '${t.substring(0, 80)} …';
}

String _shownValues(Map<String, Object?> v) => [
      for (final e in v.entries)
        if (e.key != 'name') '${e.key}: ${e.value is String ? '„${_short(e.value as String)}"' : jsonEncode(e.value)}',
    ].join(', ');

String _describe(_Step s) {
  switch (s.action) {
    case 'feld_neu':
      final rest = _shownValues(s.values);
      return 'Neues Feld „${s.fieldName}" (${s.field!.type})${rest.isEmpty ? '' : ': $rest'}; Moodle hängt es an '
          'eigene Einzel-, Eingabe- und RSS-Vorlagen an';
    case 'feld_aendern':
      final name = s.values['name'];
      final picture = s.field!.type == 'picture' &&
          ((s.values['parameter'] as Map?)?.keys.any((k) => k == 'param4' || k == 'param5') ?? false);
      return [
        'Feld „${s.fieldName}" ändern: ${_shownValues(s.values)}',
        if (name != null && name != s.fieldName)
          'umbenennen in „$name": Moodle ersetzt [[${s.fieldName}]] in den Vorlagen Liste, Einzel, Suche, Eingabe und '
              'RSS durch [[$name]], nicht in Listenkopf und -fuß, CSS, JavaScript und RSS-Titel',
        if (s.removed.isNotEmpty)
          'nicht mehr angeboten: ${s.removed.join(', ')}; Einträge damit verlieren den Wert beim nächsten Speichern',
        if (picture) 'Moodle erzeugt die Vorschaubilder aller Einträge neu',
      ].join('; ');
    case 'feld_loeschen':
      return 'Feld „${s.fieldName}" löschen (endgültig, samt seinem Inhalt in allen Einträgen; beim letzten Feld alle '
          'Einträge; seine Platzhalter verschwinden aus den Vorlagen)';
    case 'sortierung':
      return 'Sortieren nach ${s.field == null ? 'Zeitpunkt des Eintrags' : 'Feld „${s.fieldName}"'}, '
          '${s.descending ? 'absteigend' : 'aufsteigend'}';
    case 'vorlage_speichern':
      return 'Vorlage ${s.template} ersetzen (der bisherige Text geht verloren): ${_short(s.text)}';
    default:
      return 'Vorlage zurücksetzen (${_templateNames[s.template]}): Moodles Standardvorlage ersetzt sie, eigene '
          'Anpassungen gehen verloren';
  }
}

// ---- Writing ---------------------------------------------------------------

/// Puts [values] into the fields of the field form.
void _fill(dom.Element form, Felder fields, Map<String, Object?> values) {
  void check(String name, bool on) {
    fields.removeWhere((e) => e.key == name);
    if (on) fields.add(MapEntry(name, '1'));
  }

  if (values['name'] case final String v) setze(fields, 'name', v);
  if (values['beschreibung'] case final String v) setze(fields, 'description', v);
  if (values['pflicht'] case final bool v) check('required', v);
  if (values['optionen'] case final List<String> v) setze(fields, 'param1', v.join('\n'));
  if (values['parameter'] case final Map<String, Object> p) {
    for (final e in p.entries) {
      e.value is bool ? check(e.key, e.value as bool) : setze(fields, e.key, '${e.value}');
    }
  }
}

Future<void> Function() _send(MoodleZugang moodle, String address, Felder fields) => () async {
      final r = await formularSenden(moodle, '$_base/$address', fields);
      if (r.status != 200 && r.status != 303) throw MoodleFehler('Moodle antwortete mit HTTP ${r.status}.');
      // If Moodle shows the field form again, nothing was saved.
      if (r.status == 200 && html_parser.parse(r.text).querySelector('form#editfield') != null) {
        throw FormularAbgelehnt('Moodle hat das Feld nicht angenommen.');
      }
    };

/// The id of the field of [s], also of one created a step before.
Future<int> _id(MoodleZugang moodle, int cmid, _Step s) async {
  if (s.field!.before case final f?) return f.id;
  final now = (await _read(moodle, cmid)).fields.where((f) => f.name == s.fieldName).firstOrNull;
  return now?.id ?? (throw MoodleFehler('Das Feld „${s.fieldName}" ist nicht angelegt.'));
}

Future<Future<void> Function()> _prepare(MoodleZugang moodle, int cmid, _Step s) async {
  final base = [MapEntry('id', '$cmid'), MapEntry('sesskey', await moodle.sesskey())];
  switch (s.action) {
    case 'feld_neu' || 'feld_aendern':
      final (:form, :fields) = s.action == 'feld_neu'
          ? await _fieldForm(moodle, cmid, type: s.field!.type)
          : await _fieldForm(moodle, cmid, id: await _id(moodle, cmid, s));
      _fill(form, fields, s.values);
      return _send(moodle, 'field.php', fields);
    case 'feld_loeschen':
      return _send(moodle, 'field.php', [
        ...base,
        const MapEntry('mode', 'delete'),
        MapEntry('fid', '${await _id(moodle, cmid, s)}'),
        const MapEntry('confirm', '1'),
      ]);
    case 'sortierung':
      return _send(moodle, 'field.php', [
        ...base,
        const MapEntry('mode', 'sort'),
        MapEntry('defaultsort', '${s.field == null ? 0 : await _id(moodle, cmid, s)}'),
        MapEntry('defaultsortdir', s.descending ? '1' : '0'),
      ]);
    default:
      final (mode, field) = _templates[s.template]!;
      return _send(moodle, 'templates.php?id=$cmid&mode=$mode', [
        base.last,
        s.action == 'vorlage_speichern' ? MapEntry(field, s.text) : const MapEntry('defaultform', '1'),
      ]);
  }
}

// ---- Read back -------------------------------------------------------------

/// The names of what differs between [wanted] and [actual].
List<String> _differences(Map<String, Object?> wanted, Map<String, Object?> actual) => [
      for (final e in wanted.entries)
        if (e.value case final Map<String, Object> parameters)
          for (final p in parameters.entries)
            if ((actual[e.key] as Map?)?[p.key] != p.value) '${p.key} ist „${(actual[e.key] as Map?)?[p.key]}"'
            else
              ...const <String>[]
        else if (jsonEncode(e.value) != jsonEncode(actual[e.key]))
          '${e.key} ist ${jsonEncode(actual[e.key])}',
    ];

List<String> _deviations(_State before, _Plan plan, _State after) {
  final out = <String>[];
  final old = {for (final f in before.fields) f.id};
  int? idOf(_Planned f) =>
      f.before?.id ?? after.fields.where((x) => !old.contains(x.id) && x.name == f.name).firstOrNull?.id;
  for (final f in plan.fields) {
    final id = idOf(f);
    final now = after.fields.where((x) => x.id == id).firstOrNull;
    if (f.deleted) {
      if (now != null) out.add('Feld „${f.name}" ist noch da');
    } else if (now == null) {
      out.add('Feld „${f.name}" fehlt');
    } else {
      if (now.type != f.type) out.add('Feld „${f.name}": Typ ist ${now.type}');
      out.addAll([for (final d in _differences(f.values, now.values)) 'Feld „${f.name}": $d']);
    }
  }
  if (plan.steps.where((s) => s.action == 'sortierung').lastOrNull case final sort?) {
    final wanted = sort.field == null ? 0 : idOf(sort.field!);
    if (after.sort != wanted || after.descending != sort.descending) out.add('Die Sortierung ist nicht wie geplant');
  }
  // What each template held before the step, and what is wanted in the end.
  final held = <String, String?>{...before.templates};
  final wanted = <String, String? Function(String now)>{};
  for (final s in plan.steps) {
    if (s.action == 'vorlage_speichern') {
      held[s.template] = s.text;
      wanted[s.template] = (now) => now == s.text ? null : 'Vorlage ${s.template} hat nicht den gesendeten Text';
    } else if (s.action == 'vorlage_zuruecksetzen') {
      final page = _page(s.template);
      final changed = page.any((t) => held[t] == null || held[t] != after.templates[t]);
      for (final t in page) {
        // Header, footer and RSS title are empty by default. A reset stores an
        // empty main template (manager::reset_template) and the page then shows
        // Moodle's default built from the current fields -- just like a stored
        // text of the same content. Nothing tells the two apart, so an unchanged
        // text cannot be judged as „already default" beforehand or afterwards.
        wanted[t] = t != s.template
            ? (now) => now.isEmpty ? null : 'Vorlage $t ist nicht leer'
            : (now) => changed
                ? null
                : 'Vorlage $t zeigt denselben Text wie vorher (war sie schon die Standardvorlage, ist nichts zu tun)';
        held[t] = after.templates[t];
      }
    }
  }
  for (final e in wanted.entries) {
    if (e.value(after.templates[e.key] ?? '') case final difference?) out.add(difference);
  }
  return out;
}

// ---- Tool ------------------------------------------------------------------

Future<String> changeDatabase(MoodleZugang moodle, Freigaben approvals,
    {required int cmid, required String name, required List<Map<String, Object?>> actions}) async {
  if (actions.isEmpty) throw MoodleFehler('Keine Aktion genannt -- nichts geändert.');
  _State? after;
  // The plan of the last read.
  late _Plan plan;
  final result = await schreibvorgang(
    moodle,
    approvals,
    Schreibauftrag<_State>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.settings.name, was: 'cmid $cmid'),
      lesen: () async {
        final state = await _read(moodle, cmid);
        // The forms say which parameters a field type has.
        final newForms = <String, dom.Element>{
          for (final a in actions)
            if (a['art'] == 'feld_neu' && state.types.contains(a['typ']))
              '${a['typ']}': (await _fieldForm(moodle, cmid, type: '${a['typ']}')).form,
        };
        final forms = <int, dom.Element>{
          for (final f in state.fields)
            if (f.type != null && actions.any((a) => a['art'] == 'feld_aendern'))
              f.id: (await _fieldForm(moodle, cmid, id: f.id)).form,
        };
        // Runs before the approval and once more right before writing.
        plan = _plan(state, newForms, forms, actions);
        for (final s in plan.steps) {
          if (_danger(s) case final what?) await _requireUntouched(moodle, cmid, state.settings.kurs, what);
        }
        return state;
      },
      stand: (s) => {
        'felder': jsonEncode([for (final f in s.fields) [f.id, f.type, f.values]]),
        'sortierung': '${s.sort} ${s.descending}',
        'vorlagen': jsonEncode(s.templates),
      },
      zielstand: (_) => {'aktionen': jsonEncode(actions)},
      anfrage: (s) async {
        final form = s.settings;
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [form.kurs], loescht: [
            for (final x in plan.steps)
              if (x.action == 'feld_loeschen') x.fieldName,
          ]),
          titel: 'Felder und Vorlagen ändern?',
          punkte: [
            'Datenbank „${form.name}" (cmid $cmid${form.kurs == null ? '' : ', ${await kursBezeichnung(moodle, form.kurs!)}'})',
            for (final x in plan.steps) _describe(x),
            ...plan.hints,
          ],
          vergleich: [
            for (final x in plan.steps)
              if (x.action == 'vorlage_speichern')
                ...zeilenVergleich(s.templates[x.template] ?? '', x.text).zeilen,
          ],
          knopf: 'Ändern',
          // What can delete contents asks on every level (E20, E50).
          ab: plan.steps.any((x) => _danger(x) != null)
              ? Bestaetigungen.keine
              : await fuellenAb(moodle, form.kurs, [cmid]),
        );
      },
      aktionen: (s) => [
        for (final x in plan.steps)
          Schreibaktion(_describe(x), () async {
            // A batch takes a while; check again right before.
            if (_danger(x) case final what?) await _requireUntouched(moodle, cmid, s.settings.kurs, what);
            return _prepare(moodle, cmid, x);
          }),
      ],
      pruefen: (s) async {
        final readBack = after = await _read(moodle, cmid);
        return Rueckprobe(abweichungen: _deviations(s, plan, readBack));
      },
      meldung: (_, ok) => ok ? 'Datenbank geändert.' : 'Datenbank nicht wie geplant geändert.',
      nachsatz: (_) => [
        ...plan.hints,
        if (after != null) 'Jetzt (Vorlagen: datenbank_lesen):\n${_listed(after!, templates: false)}',
      ].join('\n'),
    ),
  );
  return result.text;
}
