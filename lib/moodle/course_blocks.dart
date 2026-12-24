// Tools kursblock_lesen, kursblock_setzen and kursblock_entfernen: blocks of a
// course. So far one kind, block_completion_progress (#216, measured with
// version 2026101200 on Moodle 5.1).
//
// The block shows completion data of persons (A1). From the course page only
// the number and the kind of a block are taken, and from its settings form only
// the settings named in [_settings]; its content and its overview page are never
// read. The form also offers the groups of the course (config_group): the value
// goes back unchanged and is never named.
//
// Moodle adds, shows the settings form of and deletes blocks only while editing
// is on. That is a preference of the app's own session: it is switched on for
// the call and off again ([_whileEditing]).

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'senden.dart';
import 'zeilenvergleich.dart';

/// The kinds of blocks the tools know.
const courseBlockTypes = ['completion_progress'];

const _type = 'completion_progress';
const _label = 'Abschlussfortschritt';
const _marker = '_qf__block_completion_progress_edit_form';

const _notAddable = 'Der Block „$_label" (Plugin block_completion_progress) ist auf dieser Moodle-Instanz nicht '
    'installiert oder für dieses Konto in diesem Kurs nicht hinzufügbar. Installieren kann ihn nur die '
    'Administration; keinen Umweg suchen.';

const _completionOff = 'Die Abschlussverfolgung ist im Kurs ausgeschaltet: Der Block zeigt Lernenden keinen '
    'Fortschritt, bis die Lehrkraft sie in den Kurseinstellungen einschaltet.';

const _completionOffOnSite = 'Die Abschlussverfolgung ist auf dieser Moodle-Instanz abgeschaltet: Der Block zeigt '
    'Lernenden keinen Fortschritt.';

/// Argument of the tools -> field of the form, label and the values it takes.
/// An empty map of values means free text.
const _settings = <String, ({String field, String label, Map<Object, String> values})>{
  'titel': (field: 'config_progressTitle', label: 'Titel', values: {}),
  'reihenfolge': (
    field: 'config_orderby',
    label: 'Reihenfolge',
    values: {'kurs': 'orderbycourse', 'termin': 'orderbytime'},
  ),
  'lange_balken': (
    field: 'config_longbars',
    label: 'Lange Balken',
    values: {'skaliert': 'squeeze', 'scrollen': 'scroll', 'umbruch': 'wrap'},
  ),
  'symbole': (field: 'config_progressBarIcons', label: 'Symbole im Balken', values: {true: '1', false: '0'}),
  'prozent': (field: 'config_showpercentage', label: 'Prozentanzeige', values: {true: '1', false: '0'}),
  'erscheint': (
    field: 'bui_pagetypepattern',
    label: 'Erscheint',
    values: {'alle_seiten': '*', 'kursseiten': 'course-*', 'kursseite': 'course-view-*'},
  ),
};

const _shown = <Object, String>{
  'kurs': 'wie im Kurs',
  'termin': 'nach „Erinnerung in der Zeitleiste"',
  'skaliert': 'skaliert',
  'scrollen': 'scrollen',
  'umbruch': 'Umbruch',
  true: 'ja',
  false: 'nein',
  'alle_seiten': 'auf allen Seiten des Kurses (Kursseite und Aktivitätsseiten)',
  'kursseiten': 'auf allen Kursseiten, nicht in Aktivitäten',
  'kursseite': 'nur auf der Kursseite',
};

/// The fields of the form for [args] (only the settings named there).
Map<String, String> _fieldsFor(Map<String, Object?> args) {
  final out = <String, String>{};
  for (final MapEntry(key: name, value: setting) in _settings.entries) {
    final value = args[name];
    if (value == null) continue;
    if (setting.values.isEmpty) {
      final title = '$value'.trim();
      if (title.length > 255) throw MoodleFehler('$name darf höchstens 255 Zeichen haben.');
      out[setting.field] = title;
    } else {
      out[setting.field] = setting.values[value] ??
          (throw MoodleFehler('$name: erlaubt sind ${setting.values.keys.join(', ')}.'));
    }
  }
  return out;
}

/// The settings of [values] (field -> value) in words, one per line.
String _describe(Map<String, String> values) => [
      for (final setting in _settings.values)
        if (values[setting.field] case final value?)
          if (setting.values.isEmpty)
            value.isEmpty ? '${setting.label}: ohne eigenen Titel' : '${setting.label}: „$value"'
          else
            '${setting.label}: ${_shown[setting.values.entries.where((e) => e.value == value).firstOrNull?.key] ?? value}',
      if (values['bui_visible'] == '0') 'Auf der Kursseite verborgen',
    ].join('\n');

/// The settings the app reads from the form, and nothing else of it.
Map<String, String> _values(Felder fields) => {
      for (final field in [..._settings.values.map((s) => s.field), 'bui_visible'])
        field: ?wertIn(fields, field),
    };

typedef _Page = ({bool editing, String format, int context, List<int> blocks});

String _address(int course, [String more = '']) => '/course/view.php?id=$course$more';

/// Of the course page: editing state, format, context and the numbers of the
/// completion progress blocks. Its content is not looked at.
Future<_Page> _page(MoodleZugang moodle, int course) async {
  final response = await moodle.lesen(_address(course));
  final document = html_parser.parse(response.text);
  final classes = document.body?.classes ?? <String>{};
  int? number(String prefix) =>
      classes.map((c) => c.startsWith(prefix) ? int.tryParse(c.substring(prefix.length)) : null).nonNulls.firstOrNull;
  final context = number('context-');
  if (number('course-') != course || context == null) {
    throw MoodleFehler('Kurs $course ist nicht zu lesen (HTTP ${response.status}). Kurs-ID prüfen (meine_kurse).');
  }
  final blocks = [
    for (final element in document.querySelectorAll('[data-block="$_type"][data-instance-id]'))
      ?int.tryParse(element.attributes['data-instance-id'] ?? ''),
  ];
  for (final block in blocks) {
    moodle.courseBlocks.add((course: course, block: block));
  }
  return (
    editing: classes.contains('editing'),
    format: classes.map((c) => c.startsWith('format-') ? c.substring(7) : null).nonNulls.firstOrNull ?? 'topics',
    context: context,
    blocks: blocks,
  );
}

/// The editing mode belongs to the whole Moodle session, so the steps that need
/// it run one after the other.
const _editingLock = 'kursblock-bearbeitungsmodus';

/// Runs one step with editing on and switches it off again if it was off. Never
/// around an approval (the teacher may take long, and the session may be renewed
/// meanwhile) and never nested: the lock is not reentrant.
Future<T> _whileEditing<T>(MoodleZugang moodle, int course, Future<T> Function(_Page page) step) =>
    ordnerSperre(_editingLock, () async {
      var page = await _page(moodle, course);
      if (page.editing) return step(page);
      Future<void> edit(int on) async =>
          moodle.aufrufen(_address(course, '&edit=$on&sesskey=${await moodle.sesskey()}'));
      await edit(1);
      try {
        page = await _page(moodle, course);
        if (!page.editing) {
          throw MoodleFehler('Der Bearbeitungsmodus lässt sich in Kurs $course nicht einschalten. Darf dieses Konto '
              'den Kurs bearbeiten?');
        }
        return await step(page);
      } finally {
        try {
          await edit(0);
        } on MoodleFehler {
          // Only the display preference of the app's session stays on; the
          // result or error of the step matters more.
        }
      }
    });

/// Sends one write with editing on. If that cannot be switched on, nothing was
/// sent, so there is no unclear outcome (E37).
Future<void> _sendWhileEditing(MoodleZugang moodle, int course, Future<void> Function() send) async {
  var sending = false;
  try {
    await _whileEditing(moodle, course, (_) {
      sending = true;
      return send();
    });
  } on SitzungAbgelaufen {
    rethrow;
  } on SsoSitzungAbgelaufen {
    rethrow;
  } on SchutzPruefung {
    rethrow;
  } on MoodleFehler catch (e) {
    if (sending) rethrow;
    throw FormularAbgelehnt(e.meldung);
  }
}

Future<bool> _addable(MoodleZugang moodle, _Page page) async {
  final answer = await moodle.dienst('core_block_fetch_addable_blocks', {
    'pagecontextid': page.context,
    'pagetype': 'course-view-${page.format}',
    'pagelayout': 'course',
    'subpage': '',
    'pagehash': '',
  });
  if (answer is! List) throw MoodleFehler('Moodle nennt die hinzufügbaren Blöcke nicht.');
  return answer.any((b) => b is Map && b['name'] == _type);
}

enum _Completion { on, off, offOnSite, unknown }

/// Completion tracking as the course settings form shows it.
Future<_Completion> _completion(MoodleZugang moodle, int course) async {
  final document = html_parser.parse((await moodle.lesen('/course/edit.php?id=$course')).text);
  // Hidden field: completion tracking is off for the whole site.
  if (document.querySelector('input[type="hidden"][name="enablecompletion"]') != null) return _Completion.offOnSite;
  final selected = document.querySelector('select[name="enablecompletion"] option[selected]');
  if (selected == null) return _Completion.unknown;
  return selected.attributes['value'] == '1' ? _Completion.on : _Completion.off;
}

/// What to say if the block will show no progress; null otherwise.
String? _completionNote(_Completion completion) => switch (completion) {
      _Completion.off => _completionOff,
      _Completion.offOnSite => _completionOffOnSite,
      _Completion.on || _Completion.unknown => null,
    };

String _editAddress(int course, int block) => _address(course, '&bui_editid=$block');

/// The fields of the settings form of [block].
Future<Felder> _form(MoodleZugang moodle, int course, int block) async {
  final response = await moodle.lesen('${_editAddress(course, block)}&sesskey=${await moodle.sesskey()}');
  dom.Element? element = html_parser.parse(response.text).querySelector('input[name="$_marker"]');
  while (element != null && element.localName != 'form') {
    element = element.parent;
  }
  if (element == null) {
    throw MoodleFehler('Die Einstellungen von Block $block sind nicht lesbar (HTTP ${response.status}). Darf dieses '
        'Konto den Block bearbeiten?');
  }
  return formularFelder(element);
}

/// The fields that save the settings form of [block] with [wanted] instead of
/// its values, and the settings of [wanted] the form does not offer.
Future<({Felder fields, List<String> missing})> _newFields(
    MoodleZugang moodle, int course, int block, Map<String, String> wanted) async {
  final fields = await _form(moodle, course, block);
  final missing = [for (final key in wanted.keys) if (wertIn(fields, key) == null) key];
  for (final MapEntry(:key, :value) in wanted.entries) {
    if (!missing.contains(key)) setze(fields, key, value);
  }
  fields.add(const MapEntry('submitbutton', '1'));
  return (fields: fields, missing: missing);
}

Future<void> _save(MoodleZugang moodle, int course, int block, Felder fields) =>
    _sendWhileEditing(moodle, course, () async {
      // The session may have been renewed since the form was read.
      setze(fields, 'sesskey', await moodle.sesskey());
      final response = await moodle.senden(_editAddress(course, block), fields);
      if (moodle.umleitungsziel(response) != null) return;
      final shownAgain = html_parser.parse(response.text).querySelector('input[name="$_marker"]') != null;
      final message = 'Moodle hat die Einstellungen nicht angenommen (HTTP ${response.status}).';
      // Only the form shown again and a refusal by a filter prove that nothing
      // was saved (E37).
      throw response.status == 403 || (response.status == 200 && shownAgain)
          ? FormularAbgelehnt(message)
          : MoodleFehler(message);
    });

/// An action Moodle offers as a link with the session key.
Future<void> _link(MoodleZugang moodle, int course, String parameters) => _sendWhileEditing(moodle, course, () async {
      final response = await moodle.aufrufen(_address(course, '&sesskey=${await moodle.sesskey()}$parameters'));
      verbotenAblehnen(response);
      if (moodle.umleitungsziel(response) != null) return;
      throw MoodleFehler('Moodle hat die Aktion nicht bestätigt (HTTP ${response.status}).');
    });

List<String> _deviations(Map<String, String> wanted, Map<String, String> now) => [
      for (final MapEntry(:key, :value) in wanted.entries)
        if (now[key] != value) '$key: ${now[key] ?? 'fehlt'}',
    ];

String _missing(int block) => 'Block $block ist kein Block „$_label" in diesem Kurs (kursblock_lesen). Nichts geändert.';

Future<String> readCourseBlocks(MoodleZugang moodle, int course) => _whileEditing(moodle, course, (page) async {
      final completion = await _completion(moodle, course);
      final out = [
        await kursBezeichnung(moodle, course),
        switch (completion) {
          _Completion.on => 'Abschlussverfolgung im Kurs: an',
          _Completion.off => 'Abschlussverfolgung im Kurs: aus',
          _Completion.offOnSite => _completionOffOnSite,
          _Completion.unknown => 'Abschlussverfolgung im Kurs: nicht geprüft',
        },
      ];
      if (page.blocks.isEmpty) {
        out.add(await _addable(moodle, page)
            ? 'Kein Block „$_label" im Kurs; er lässt sich hinzufügen (kursblock_setzen, aktion hinzufuegen).'
            : _notAddable);
      }
      for (final block in page.blocks) {
        final values = _values(await _form(moodle, course, block));
        out.add('Block $block – $_label ($_type)\n${_describe(values).replaceAll(RegExp('^', multiLine: true), '  ')}');
      }
      return out.join('\n');
    });

Future<String> setCourseBlock(MoodleZugang moodle, Freigaben freigaben,
    {required int course, required String action, int? block, required Map<String, Object?> settings}) {
  final given = _fieldsFor(settings);
  return switch (action) {
    'hinzufuegen' => _add(moodle, freigaben, course, given),
    'einstellen' when block != null => _configure(moodle, freigaben, course, block, given),
    'einstellen' => throw MoodleFehler('einstellen braucht blockid (kursblock_lesen).'),
    _ => throw MoodleFehler('aktion: erlaubt sind hinzufuegen, einstellen.'),
  };
}

Future<String> _add(MoodleZugang moodle, Freigaben freigaben, int course, Map<String, String> given) async {
  final before = await _whileEditing(moodle, course, (page) async => page);
  if (before.blocks.isNotEmpty) {
    return 'Nichts geändert: „$_label" ist schon im Kurs (Block ${before.blocks.join(', ')}). Kein zweiter Block; '
        'zum Ändern kursblock_setzen mit aktion einstellen.';
  }
  if (!await _addable(moodle, before)) return _notAddable;
  final wanted = {'config_orderby': 'orderbycourse', 'bui_pagetypepattern': '*', ...given};
  final completionNote = _completionNote(await _completion(moodle, course));
  final courseName = await kursBezeichnung(moodle, course);
  int? added(List<int> blocks) => blocks.where((b) => !before.blocks.contains(b)).firstOrNull;
  var missing = const <String>[];

  final result = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<List<int>>(
      ziel: Formularziel.kursblock(course),
      name: const OhneNamenspruefung('Der Block entsteht erst.'),
      lesen: () => _whileEditing(moodle, course, (page) async => page.blocks),
      stand: (blocks) => {'bloecke': blocks.join(',')},
      zielstand: (_) => {'bloecke': 'neu'},
      anfrage: (_) async => FreigabeAnfrage(
        testziel: Testziel(kurse: [course]),
        titel: 'Block „$_label" hinzufügen?',
        punkte: [
          courseName,
          'Lernende sehen den Block sofort.',
          ..._describe(wanted).split('\n'),
          ?completionNote,
        ],
        vergleich: const [],
        knopf: 'Block hinzufügen',
        ohneEntscheidung: 'wird nichts geändert',
        ab: Bestaetigungen.mittel,
      ),
      aktionen: (_) => [
        Schreibaktion('Block „$_label" in Kurs $course hinzufügen',
            () async => () => _link(moodle, course, '&bui_addblock=$_type')),
        Schreibaktion('Block einstellen', () async {
          final (block, form) = await _whileEditing(moodle, course, (page) async {
            final block = added(page.blocks);
            if (block == null) throw MoodleFehler('Der neue Block steht nicht im Kurs.');
            return (block, await _newFields(moodle, course, block, wanted));
          });
          missing = form.missing;
          return () => _save(moodle, course, block, form.fields);
        }),
      ],
      pruefen: (_) => _whileEditing(moodle, course, (page) async {
        final block = added(page.blocks);
        if (block == null) return const Rueckprobe(abweichungen: ['Der Block steht nicht im Kurs.']);
        final offered = {
          for (final e in wanted.entries)
            if (!missing.contains(e.key)) e.key: e.value,
        };
        return Rueckprobe(abweichungen: _deviations(offered, _values(await _form(moodle, course, block))));
      }),
      meldung: (_, asPlanned) => asPlanned ? 'Block hinzugefügt.' : 'Nicht wie geplant gespeichert.',
      nachsatz: (_) {
        final notes = [
          if (missing.isNotEmpty)
            'Diese Instanz bietet nicht an, deshalb ausgelassen: ${[
              for (final s in _settings.values)
                if (missing.contains(s.field)) s.label,
            ].join(', ')}.',
          ?completionNote,
        ];
        return notes.isEmpty ? null : notes.join('\n');
      },
    ),
  );
  return result.text;
}

Future<String> _configure(
    MoodleZugang moodle, Freigaben freigaben, int course, int block, Map<String, String> wanted) async {
  Future<Map<String, String>> read() => _whileEditing(moodle, course, (page) async {
        if (!page.blocks.contains(block)) throw MoodleFehler(_missing(block));
        return _values(await _form(moodle, course, block));
      });
  final current = await read();
  if (wanted.isEmpty) throw MoodleFehler('Nichts angegeben, was eingestellt werden soll.');
  if (_deviations(wanted, current).isEmpty) return 'Nichts geändert: Der Block steht schon so.';
  final courseName = await kursBezeichnung(moodle, course);

  final result = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<Map<String, String>>(
      ziel: Formularziel.kursblock(course),
      name: const OhneNamenspruefung('Die Blocknummer stammt aus dem Kurs; geändert werden nur Einstellungen.'),
      lesen: read,
      stand: (values) => values,
      zielstand: (values) => {...values, ...wanted},
      anfrage: (values) async => FreigabeAnfrage(
        testziel: Testziel(kurse: [course]),
        titel: 'Block „$_label" ändern?',
        punkte: [courseName, 'Lernende sehen die Änderung sofort.'],
        vergleich: zeilenVergleich(_describe(values), _describe({...values, ...wanted})).zeilen,
        knopf: 'Block ändern',
        ohneEntscheidung: 'wird nichts geändert',
        ab: Bestaetigungen.mittel,
      ),
      aktionen: (_) => [
        Schreibaktion('Block $block in Kurs $course einstellen', () async {
          final form = await _whileEditing(moodle, course, (_) => _newFields(moodle, course, block, wanted));
          if (form.missing.isNotEmpty) {
            throw MoodleFehler('Diese Instanz bietet „${form.missing.join(', ')}" im Formular nicht an.');
          }
          return () => _save(moodle, course, block, form.fields);
        }),
      ],
      pruefen: (_) async => Rueckprobe(abweichungen: _deviations(wanted, await read())),
      meldung: (_, asPlanned) => asPlanned ? 'Gespeichert.' : 'Nicht wie geplant gespeichert.',
    ),
  );
  return result.text;
}

Future<String> removeCourseBlock(MoodleZugang moodle, Freigaben freigaben,
    {required int course, required int block, required String title}) async {
  Future<Map<String, String>> read() => _whileEditing(moodle, course, (page) async {
        if (!page.blocks.contains(block)) throw MoodleFehler(_missing(block));
        return _values(await _form(moodle, course, block));
      });
  await read();
  final courseName = await kursBezeichnung(moodle, course);

  final result = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<Map<String, String>>(
      ziel: Formularziel.kursblock(course),
      name: NameGeprueft(genannt: title, inMoodle: (values) => values['config_progressTitle'] ?? '', was: 'Block $block'),
      lesen: read,
      stand: (values) => values,
      zielstand: (_) => {'bloecke': 'entfernt'},
      anfrage: (values) async => FreigabeAnfrage(
        testziel: Testziel(kurse: [course], loescht: [values['config_progressTitle'] ?? '']),
        titel: 'Block „$_label" entfernen?',
        punkte: [courseName, ..._describe(values).split('\n'), 'Seine Einstellungen gehen verloren.'],
        vergleich: const [],
        knopf: 'Block entfernen',
        ohneEntscheidung: 'wird nichts geändert',
        ab: Bestaetigungen.mittel,
      ),
      aktionen: (_) => [
        Schreibaktion('Block $block in Kurs $course entfernen',
            () async => () => _link(moodle, course, '&bui_deleteid=$block&bui_confirm=1')),
      ],
      // Read with editing on: without it a hidden block is not on the page.
      pruefen: (_) => _whileEditing(
          moodle,
          course,
          (page) async => Rueckprobe(abweichungen: [
                if (page.blocks.contains(block)) 'Der Block steht noch im Kurs.',
              ])),
      meldung: (_, asPlanned) => asPlanned ? 'Block entfernt.' : 'Der Block ist nicht entfernt.',
    ),
  );
  return result.text;
}
