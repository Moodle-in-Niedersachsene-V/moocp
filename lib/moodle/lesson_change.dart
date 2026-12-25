// lektion_aendern: request, approval, writing and read back (lesson_pages.dart).
part of 'lesson_pages.dart';

// ---- Request ---------------------------------------------------------------

/// An answer to change or, without [number], to append.
typedef _Answer = ({int? number, bool remove, _Values values});

class _Step {
  _Step(this.action, {this.page, this.type, this.reference});
  final String action;
  final _Page? page;
  final _Type? type;
  final String? reference;

  /// 'titel', 'text', switches, 'sprung', 'punkte', 'richtig', 'falsch',
  /// 'andere_antworten'. Jumps are an int or „@verweis".
  final _Values values = {};
  final List<_Answer> answers = [];

  /// Where a new page goes: null (at the end), 0 (at the start), id or „@…".
  Object? after;
  List<Object> order = const [];

  /// The id of the new page, once created.
  int? id;

  /// Something of the new page could not be set while creating it.
  bool incomplete = false;
}

/// The app refuses code in texts (A8) and uploads no files here.
void _checkText(String text, String old) {
  final before = skriptstellen(old).toSet();
  if (skriptstellen(text).any((s) => !before.contains(s))) {
    throw MoodleFehler('Der Text enthält Code; den nimmt die App hier nicht an. Nichts geändert.');
  }
  formelnPruefen({'text': text});
  Set<String> files(String html) => {
        for (final e in html_parser.parseFragment(html).querySelectorAll('img, [src], [href]'))
          if (e.localName == 'img') 'img:${e.attributes['src']}',
        for (final m in RegExp(r'''@@PLUGINFILE@@/[^"'\s<>?#]+''').allMatches(html)) m.group(0)!,
      };
  if (files(_withoutDraft(text)).difference(files(_withoutDraft(old))).isNotEmpty) {
    throw MoodleFehler('Bilder und Dateien lädt die App in Lektionsseiten nicht hoch; das erledigt die Lehrkraft in '
        'Moodle. Nichts geändert.');
  }
}

/// Text for an editor field: plain text becomes a paragraph.
String _asHtml(String s) =>
    s.isEmpty || s.startsWith('<') ? s : '<p>${const HtmlEscape(HtmlEscapeMode.element).convert(s)}</p>';

/// Text for a single line: Moodle strips anything that looks like a tag.
String _line(String action, String key, Object? value) {
  final s = '${value ?? ''}'.trim();
  if (s.isEmpty || s.length > 255 || RegExp(r'[<>\r\n]').hasMatch(s)) {
    throw MoodleFehler('$action: $key ist eine Zeile mit höchstens 255 Zeichen ohne < und >, nicht leer.');
  }
  return s;
}

void _allowed(String action, Map a, Iterable<String> keys) {
  final unknown = a.keys.where((k) => !keys.contains(k)).toList();
  if (unknown.isNotEmpty) {
    throw MoodleFehler('$action: ${unknown.join(', ')} gibt es hier nicht. Möglich: ${keys.join(', ')}.');
  }
}

/// [settings]: What Moodle's page form will refuse is refused before the first
/// page is written; a call that stops halfway leaves pages behind.
List<_Step> _plan(Formular settings, List<_Page> pages, List<Map<String, Object?>> actions) {
  final custom = wertIn(settings.felder, 'custom') != '0';
  final maxAnswers = int.tryParse(wertIn(settings.felder, 'maxanswers') ?? '');
  final references = <String>{};
  for (final a in actions) {
    if (a['art'] == 'seite_neu' && a['verweis'] != null && !references.add('@${a['verweis']}')) {
      throw MoodleFehler('verweis „${a['verweis']}" kommt zweimal vor.');
    }
  }
  final deleted = <int>{
    for (final a in actions)
      if (a['art'] == 'loeschen') int.tryParse('${a['seite']}') ?? -1
  };

  _Page find(Object? id) =>
      pages.where((p) => '${p.id}' == '$id').firstOrNull ??
      (throw MoodleFehler('Die Seite $id gibt es nicht (lektion_lesen).'));

  /// A page as a target: an id that stays or the reference of a new page.
  Object target(String action, Object? raw) {
    if (references.contains('$raw')) return '$raw';
    final id = find(raw).id;
    if (deleted.contains(id)) throw MoodleFehler('$action: Die Seite $id wird in diesem Aufruf gelöscht.');
    return id;
  }

  Object jump(String action, Object? raw) {
    final word = _jumps['$raw' == 'naechste' ? 'nächste' : '$raw'];
    if (word != null) return word;
    final n = int.tryParse('$raw');
    if (n != null && _jumps.containsValue(n)) return n;
    if (n == null && !references.contains('$raw')) {
      throw MoodleFehler('$action: sprung ist ${_jumps.keys.join(', ')}, eine Seiten-id oder „@<verweis>" einer '
          'neuen Seite dieses Aufrufs.');
    }
    return target(action, raw);
  }

  /// The fields of one answer or side; [keys] say which exist.
  _Values outcome(String action, Map a, List<String> keys, _Type type) {
    _allowed(action, a, keys);
    return {
      for (final e in a.entries)
        if (e.key case final String k when k != 'nr' && k != 'entfernen')
          k: switch (k) {
            'text' when type == _Type.numerical => _number(_line(action, k, e.value)),
            'text' => type.htmlAnswers ? _asHtml(_line0(action, k, e.value)) : _line(action, k, e.value),
            'passt' => _line(action, k, e.value),
            'rueckmeldung' => _asHtml('${e.value ?? ''}'.trim()),
            'punkte' => e.value is int ? e.value : (throw MoodleFehler('$action: punkte ist eine ganze Zahl.')),
            _ => jump(action, e.value),
          },
    };
  }

  final out = <_Step>[];
  final touched = <int>{};
  for (final a in actions) {
    final action = '${a['art']}';
    switch (action) {
      case 'seite_neu' || 'seite_aendern':
        final isNew = action == 'seite_neu';
        final page = isNew ? null : find(a['seite']);
        final type = isNew ? _Type.values.where((t) => t.label == a['typ']).firstOrNull : page!.type;
        if (type == null) {
          throw MoodleFehler(isNew
              ? 'typ „${a['typ']}" gibt es nicht. Möglich: ${_Type.values.map((t) => t.label).join(', ')}.'
              : 'Den Seitentyp der Seite ${page!.id} kennt die App nicht.');
        }
        if (page != null && (!touched.add(page.id) || deleted.contains(page.id))) {
          throw MoodleFehler('Seite ${page.id} steht zweimal in diesem Aufruf.');
        }
        final keys = [
          'art',
          if (isNew) ...['typ', 'nach', 'verweis'] else 'seite',
          'titel',
          'text',
          for (final e in _switches.entries)
            if (e.value.$1 == type) e.key,
          if (type.hasAnswers) 'antworten',
          if (type == _Type.matching) ...['richtig', 'falsch'],
          if (type.hasOtherAnswers) 'andere_antworten',
          if (type == _Type.essay || type.isDirect) 'sprung',
          if (type == _Type.essay) 'punkte',
        ];
        _allowed(action, a, keys);
        final step = _Step(action, page: page, type: type, reference: isNew && a['verweis'] != null ? '@${a['verweis']}' : null);
        for (final MapEntry(key: k, value: w) in a.entries) {
          switch (k) {
            case 'titel':
              step.values[k] = _line(action, k, w);
            case 'text':
              final s = '${w ?? ''}'.trim();
              if (s.isEmpty) throw MoodleFehler('$action: text darf nicht leer sein.');
              step.values[k] = _asHtml(s);
            case 'mehrere_antworten' || 'regulaere_ausdruecke' || 'waagerecht' || 'im_menue':
              if (w is! bool) throw MoodleFehler('$action: $k ist true oder false.');
              step.values[k] = w;
            case 'sprung':
              step.values[k] = jump(action, w);
            case 'punkte':
              step.values[k] = w is int ? w : (throw MoodleFehler('$action: punkte ist eine ganze Zahl.'));
            case 'richtig' || 'falsch' || 'andere_antworten':
              if (k == 'andere_antworten' && w == false) {
                step.values[k] = false;
              } else if (w is Map) {
                step.values[k] = outcome('$action $k', w, ['rueckmeldung', 'punkte', 'sprung'], type);
              } else {
                throw MoodleFehler('$action: $k ist {rueckmeldung?, punkte?, sprung?}.');
              }
            case 'antworten':
              if (w is! List || w.any((x) => x is! Map)) throw MoodleFehler('$action: antworten ist eine Liste.');
              final fields = [
                if (!isNew) ...['nr', 'entfernen'],
                'text',
                ...switch (type) {
                  _Type.matching => ['passt'],
                  _Type.content => ['sprung'],
                  _ => ['rueckmeldung', 'punkte', 'sprung'],
                },
              ];
              final old = (page?.values['antworten'] as List?)?.length ?? 0;
              final numbers = <int>{};
              for (final x in w.cast<Map>()) {
                final number = x['nr'] == null ? null : int.tryParse('${x['nr']}') ?? 0;
                if (number != null && (number < 1 || number > old || !numbers.add(number))) {
                  throw MoodleFehler('$action: Antwort ${x['nr']} gibt es nicht (lektion_lesen).');
                }
                final remove = x['entfernen'] == true;
                if (remove && number == null) throw MoodleFehler('$action: entfernen braucht nr.');
                final values = remove ? <String, Object?>{} : outcome('$action antworten', x, fields, type);
                if (number == null &&
                    (!values.containsKey('text') || (type == _Type.matching && !values.containsKey('passt')))) {
                  throw MoodleFehler('$action: Eine neue Antwort braucht text'
                      '${type == _Type.matching ? ' und passt' : ''}.');
                }
                // Moodle's own default for the first button is „this page": a dead end.
                if (number == null && type == _Type.content) values.putIfAbsent('sprung', () => _jumps['nächste']);
                step.answers.add((number: number, remove: remove, values: values));
              }
          }
        }
        final count = ((page?.values['antworten'] as List?)?.length ?? 0) +
            step.answers.where((x) => x.number == null).length -
            step.answers.where((x) => x.remove).length;
        if (type.hasAnswers && (isNew || step.answers.isNotEmpty)) {
          if (count < type.minAnswers || (type == _Type.trueFalse && count != 2)) {
            throw MoodleFehler('$action: ${type.label} braucht ${type == _Type.trueFalse ? 'genau' : 'mindestens'} '
                '${type.minAnswers} antworten${type == _Type.trueFalse ? ' (erst die richtige, dann die falsche)' : ''}.');
          }
        }
        final capacity = page?.capacity ?? (type == _Type.trueFalse ? 2 : maxAnswers);
        if (type.hasAnswers && step.answers.any((x) => x.number == null) && capacity != null && count > capacity) {
          throw MoodleFehler('$action: $count Antworten, die Einstellung maxanswers der Lektion lässt $capacity zu '
              '(erst mit aendern erhöhen). Nichts geändert.');
        }
        if (!custom && (step.values.containsKey('punkte') || [
          for (final v in step.values.values) if (v is Map) v,
          for (final x in step.answers) x.values,
        ].any((v) => v.containsKey('punkte')))) {
          throw MoodleFehler('$action: Punkte gibt es nur, wenn die Einstellung custom der Lektion an ist (aendern). '
              'Nichts geändert.');
        }
        if (isNew) {
          if (!type.isDirect && (!step.values.containsKey('titel') || !step.values.containsKey('text'))) {
            throw MoodleFehler('seite_neu braucht titel und text.');
          }
          final after = a['nach'];
          step.after = after == null ? null : ('$after' == '0' ? 0 : target(action, after));
          if (step.after case final String r when !out.any((s) => s.reference == r)) {
            throw MoodleFehler('seite_neu: nach „$r" muss weiter vorn in diesem Aufruf angelegt werden.');
          }
          if (type.isDirect && type != _Type.cluster &&
              (step.after == 0 || step.after == null && pages.isEmpty && !out.any((s) => s.action == 'seite_neu'))) {
            throw MoodleFehler('${type.label} steht nie am Anfang. Nichts geändert.');
          }
        } else if (step.values.isEmpty && step.answers.isEmpty) {
          throw MoodleFehler('seite_aendern nennt nichts, was sich ändern soll.');
        }
        out.add(step);
      case 'loeschen':
        _allowed(action, a, ['art', 'seite']);
        final page = find(a['seite']);
        if (!touched.add(page.id)) throw MoodleFehler('Seite ${page.id} steht zweimal in diesem Aufruf.');
        out.add(_Step(action, page: page, type: page.type));
      case 'ordnen':
        _allowed(action, a, ['art', 'reihenfolge']);
        final raw = a['reihenfolge'];
        final order = raw is List ? [for (final x in raw) target(action, x)] : <Object>[];
        final all = <Object>{...references, for (final p in pages) if (!deleted.contains(p.id)) p.id};
        if (order.length != all.length || !order.toSet().containsAll(all)) {
          throw MoodleFehler('reihenfolge nennt jede Seite genau einmal: ${all.join(', ')}.');
        }
        if (actions.last != a) throw MoodleFehler('ordnen steht am Ende eines Aufrufs.');
        out.add(_Step(action)..order = order);
      default:
        throw MoodleFehler('art „$action" gibt es nicht. Möglich: seite_neu, seite_aendern, ordnen, loeschen.');
    }
  }
  _checkTexts(out);
  return out;
}

/// Like [_line], but for an editor field, which may hold HTML.
String _line0(String action, String key, Object? value) {
  final s = '${value ?? ''}'.trim();
  return s.isEmpty ? (throw MoodleFehler('$action: $key darf nicht leer sein (entfernen: entfernen: true).')) : s;
}

void _checkTexts(List<_Step> plan) {
  for (final s in plan) {
    final old = s.page == null ? '' : [for (final e in s.page!.fields) e.value].join('\n');
    final texts = <String>[];
    void collect(Object? v) {
      if (v is String) texts.add(v);
      if (v is Map) v.values.forEach(collect);
    }

    collect(s.values);
    for (final a in s.answers) {
      collect(a.values);
    }
    if (texts.isNotEmpty) _checkText(texts.join('\n'), old);
  }
}

/// Why this step needs a lesson without attempts, or null. Structure pages have
/// neither attempts nor answers of learners.
String? _danger(_Step s) {
  if (s.action == 'loeschen') return s.type?.isDirect ?? false ? null : 'Eine Seite löschen';
  final page = s.page;
  if (s.action != 'seite_aendern' || page == null || !s.type!.isQuestion) return null;
  if (s.answers.any((a) => a.remove)) return 'Eine Antwort entfernen';
  if (s.values['andere_antworten'] == false && page.values['andere_antworten'] != false) {
    return '„andere Antworten" abschalten';
  }
  // Below the maximum Moodle creates that answer anew with every save. At the
  // maximum it goes to the next row, which holds a real answer if maxanswers
  // was lowered; the form does not show that one.
  if (page.values['andere_antworten'] is Map) {
    return 'Eine Seite mit „andere Antworten" speichern (Moodle legt diese Antwort dabei neu an)';
  }
  if (s.values['andere_antworten'] is Map && page.slots.length == page.capacity) {
    return '„andere Antworten" einschalten, wenn alle Antwortfelder belegt sind,';
  }
  return null;
}

/// A lesson the app created hidden in this session, never shown since: nobody
/// but the app has seen it.
Future<bool> _untouched(MoodleZugang moodle, int cmid, int? course) async =>
    !moodle.gezeigt.contains(cmid) && await fuellenAb(moodle, course, [cmid]) == Bestaetigungen.alle;

Future<void> _requireUntouched(MoodleZugang moodle, int cmid, int? course, String what) async {
  if (await _untouched(moodle, cmid, course)) return;
  throw MoodleFehler('Abgebrochen, nichts geändert: $what kann Antworten von Lernenden zerstören, und ob es welche '
      'gibt, zeigt Moodle nicht. Das geht nur an einer Lektion, die die App in dieser Sitzung selbst verborgen '
      'angelegt hat und die noch verborgen ist. Titel, Texte, Punkte, Sprünge, neue Seiten und Antworten und die '
      'Reihenfolge gehen. Das erledigt die Lehrkraft in Moodle: ${moodle.basis}$_base/edit.php?id=$cmid');
}

// ---- Approval --------------------------------------------------------------

String _shownJump(Object? j, List<_Page> pages) =>
    j is String && j.startsWith('@') ? 'neue Seite $j' : _jumpText(j, pages);

String _short(Object? v) {
  final t = _plain('${v ?? ''}');
  return t.length <= 60 ? t : '${t.substring(0, 60)} …';
}

String _shownValues(_Values v, List<_Page> pages) => [
      for (final e in v.entries)
        switch (e.value) {
          final _Values side => '${e.key} (${_shownValues(side, pages)})',
          _ when e.key == 'sprung' => 'Sprung: ${_shownJump(e.value, pages)}',
          final String s => '${e.key}: „${_short(s)}"',
          _ => '${e.key}: ${e.value}',
        },
    ].join(', ');

String _describe(_Step s, List<_Page> pages) {
  String name(Object? o) => o is int ? (pages.where((p) => p.id == o).firstOrNull?.label ?? '$o') : '$o';
  switch (s.action) {
    case 'seite_neu':
      final where = switch (s.after) { null => 'am Ende', 0 => 'am Anfang', final o => 'nach ${name(o)}' };
      return 'Neue Seite $where (${s.type!.label}${s.reference == null ? '' : ', ${s.reference}'}): '
          '${_shownValues(s.values, pages)}'
          '${[for (final a in s.answers) '; Antwort ${_shownValues(a.values, pages)}'].join()}';
    case 'seite_aendern':
      return 'Seite ${s.page!.label} ändern: ${[
        if (s.values.isNotEmpty) _shownValues(s.values, pages),
        for (final a in s.answers)
          if (a.remove)
            'Antwort ${a.number} entfernen'
          else
            '${a.number == null ? 'neue Antwort' : 'Antwort ${a.number}'}: ${_shownValues(a.values, pages)}',
        if (s.values.containsKey('mehrere_antworten') || s.values.containsKey('regulaere_ausdruecke'))
          'ändert, wie Moodle neue Antworten auswertet; vorhandene bleiben',
      ].join('; ')}';
    case 'loeschen':
      final sources = [
        for (final p in pages)
          if (p.id != s.page!.id && _targets(p.values).contains(s.page!.id)) p.label
      ];
      return 'Seite ${s.page!.label} löschen (endgültig${s.type?.isDirect ?? false ? '' : ', samt allen Antworten von Lernenden auf dieser Seite'})'
          '${sources.isEmpty ? '' : '; Sprünge darauf von ${sources.join(', ')} laufen dann ins Leere'}';
    default:
      return 'Neue Reihenfolge: ${s.order.map(name).join(', ')}';
  }
}

Iterable<int> _targets(_Values v) sync* {
  for (final e in v.entries) {
    if (e.key == 'sprung' && e.value is int) yield e.value as int;
    if (e.value case final _Values side) yield* _targets(side);
    if (e.value case final List<_Values> list) {
      for (final a in list) {
        yield* _targets(a);
      }
    }
  }
}

// ---- Writing ---------------------------------------------------------------

/// Puts the wished values of [s] into the form fields. [ids] resolves the
/// references of new pages; what the form does not offer yet is left at its
/// default and reported through `incomplete`.
void _fill(_Step s, dom.Element form, Felder fields, _Page? page, Map<String, int> ids, {required bool creating}) {
  final type = s.type!;
  final names = {for (final e in fields) e.key};

  void set(String name, String value) {
    if (!names.contains(name)) {
      if (name.startsWith('score[')) {
        throw MoodleFehler('Punkte gibt es nur, wenn die Einstellung custom der Lektion an ist (aendern).');
      }
      if (!name.startsWith('enableotheranswers')) throw MoodleFehler('Das Formular der Seite hat kein Feld $name.');
    }
    setze(fields, name, value);
  }

  void html(String name, String value) {
    final old = wertIn(fields, name) ?? '';
    final prefix = _draftUrl.firstMatch(old)?.group(0);
    set(name, prefix == null ? value : value.replaceAll('@@PLUGINFILE@@/', prefix));
  }

  void jump(String name, Object? wanted) {
    final value = wanted is String ? ids[wanted] : wanted as int;
    final select = form.querySelector('select[name="$name"]');
    if (select == null) throw MoodleFehler('Das Formular der Seite hat kein Feld $name.');
    if (value != null && select.querySelectorAll('option').any((o) => o.attributes['value'] == '$value')) {
      set(name, '$value');
    } else if (creating) {
      s.incomplete = true;
    } else {
      throw MoodleFehler('Den Sprung „${_jumpText(wanted, const [])}" bietet Moodle auf dieser Seite nicht an.');
    }
  }

  void outcome(int slot, _Values v, {String? feedbackField}) {
    for (final e in v.entries) {
      switch (e.key) {
        case 'rueckmeldung':
          html(feedbackField ?? 'response_editor[$slot][text]', e.value as String);
        case 'punkte':
          set('score[$slot]', '${e.value}');
        case 'sprung':
          jump('jumpto[$slot]', e.value);
      }
    }
  }

  final values = s.values;
  if (values['titel'] case final String v) set('title', v);
  if (values['text'] case final String v) html('contents_editor[text]', v);
  for (final e in _switches.entries) {
    if (values[e.key] case final bool on) {
      fields.removeWhere((x) => x.key == e.value.$2);
      if (on) fields.add(MapEntry(e.value.$2, '1'));
    }
  }
  final capacity = page?.capacity ?? _capacity(type, names);
  String textField(int slot) => type.htmlAnswers ? 'answer_editor[$slot][text]' : 'answer_editor[$slot]';
  void answer(int slot, _Values v) {
    if (v['text'] case final String t) type.htmlAnswers ? html(textField(slot), t) : set(textField(slot), t);
    if (v['passt'] case final String t) set('response_editor[$slot]', t);
    outcome(slot, v);
  }

  final kept = [...?page?.slots];
  for (final a in s.answers) {
    if (a.number == null) continue;
    final slot = page!.slots[a.number! - 1];
    a.remove ? kept.remove(slot) : answer(slot, a.values);
  }
  // Moodle requires the first fields, so what follows a removed answer moves up.
  if (page != null && kept.length < page.slots.length) {
    final now = [...fields];
    for (final (i, from) in kept.indexed) {
      final to = type.firstSlot + i;
      for (final e in now) {
        if (e.key.contains('[$from]')) setze(fields, e.key.replaceFirst('[$from]', '[$to]'), e.value);
      }
    }
    for (var slot = type.firstSlot + kept.length; slot <= page.slots.last; slot++) {
      set(textField(slot), '');
    }
  }
  var next = kept.isEmpty ? type.firstSlot : (kept.length < (page?.slots.length ?? 0) ? type.firstSlot + kept.length : kept.last + 1);
  for (final a in s.answers) {
    if (a.number != null) continue;
    final slot = next++;
    if (slot >= type.firstSlot + capacity) {
      throw MoodleFehler('Mehr Antworten lässt die Einstellung maxanswers der Lektion nicht zu (aendern).');
    }
    answer(slot, a.values);
  }
  for (final (k, slot) in const [('richtig', 0), ('falsch', 1)]) {
    if (values[k] case final _Values v) outcome(slot, v, feedbackField: 'answer_editor[$slot][text]');
  }
  switch (values['andere_antworten']) {
    case false:
      set('enableotheranswers', '0');
    case final _Values v:
      set('enableotheranswers', '1');
      outcome(_otherSlot({for (final e in fields) e.key: e.value}), v);
  }
  if (type == _Type.essay || type.isDirect) {
    outcome(0, {if (values.containsKey('punkte')) 'punkte': values['punkte'], if (values.containsKey('sprung')) 'sprung': values['sprung']});
  }
}

int _capacity(_Type type, Set<String> names) {
  var n = 0;
  final suffix = type.htmlAnswers ? '[text]' : '';
  while (names.contains('answer_editor[${type.firstSlot + n}]$suffix')) {
    n++;
  }
  return n;
}

Future<void> Function() _send(MoodleZugang moodle, String page, Felder fields, String refused) => () async {
      final r = await formularSenden(moodle, '$_base/$page', fields);
      // If Moodle shows the form again, nothing was saved.
      if (r.status == 200 && _pageForm(html_parser.parse(r.text)) != null) throw FormularAbgelehnt(refused);
      if (r.status != 200 && r.status != 303) throw MoodleFehler('Moodle antwortete mit HTTP ${r.status}.');
    };

Future<Future<void> Function()> _save(MoodleZugang moodle, dom.Element form, Felder fields) async {
  // Without returnto, Moodle goes back to the list.
  fields.removeWhere((e) => e.key == 'returnto');
  final button = form.querySelector('input[name="submitbutton"]')?.attributes['value'] ?? '';
  return _send(moodle, 'editpage.php', [...fields, MapEntry('submitbutton', button)],
      'Moodle hat die Seite nicht angenommen.');
}

/// Fetches the form afresh, sets the values and returns the sending.
Future<Future<void> Function()> _change(
    MoodleZugang moodle, int cmid, _Step s, int id, Map<String, int> ids) async {
  final page = await _page(moodle, cmid, id);
  final fields = [...page.fields];
  // Saving replaces a jump the form cannot show by the first one in the list.
  if (_usedSlots(page).difference(_setSlots(s, page)).any((slot) => _jump(page.form, 'jumpto[$slot]') == null &&
      page.form.querySelector('select[name="jumpto[$slot]"]') != null)) {
    throw MoodleFehler('Seite ${page.label} hat einen Sprung, den das Formular nicht mehr zeigt; beim Speichern '
        'ginge er verloren. Nenne sprung dafür mit.');
  }
  _fill(s, page.form, fields, page, ids, creating: false);
  return _save(moodle, page.form, fields);
}

int _other(_Page page) => _otherSlot({for (final e in page.fields) e.key: e.value});

/// The form slots whose jump Moodle saves.
Set<int> _usedSlots(_Page page) => {
      ...page.slots,
      if (page.type == _Type.matching) ...[0, 1],
      if (page.type == _Type.essay || (page.type?.isDirect ?? false)) 0,
      if (page.values['andere_antworten'] is Map) _other(page),
    };

/// The slots whose jump [s] sets or drops.
Set<int> _setSlots(_Step s, _Page page) {
  bool jumps(Object? side) => side is Map && side.containsKey('sprung');
  return {
    for (final a in s.answers)
      if (a.number != null && (a.remove || a.values.containsKey('sprung'))) page.slots[a.number! - 1],
    if (s.values.containsKey('sprung') || jumps(s.values['richtig'])) 0,
    if (jumps(s.values['falsch'])) 1,
    if (s.values['andere_antworten'] == false || jumps(s.values['andere_antworten'])) _other(page),
  };
}

/// The action that creates the page of [s] and notes its id.
Future<Future<void> Function()> _create(MoodleZugang moodle, int cmid, _Step s, Map<String, int> ids) async {
  final before = await _ids(moodle, cmid);
  final after = switch (s.after) {
    null => before.lastOrNull ?? 0,
    final int n => n,
    final r => ids['$r'] ?? (throw MoodleFehler('Die Seite $r ist nicht angelegt.')),
  };
  final first = before.isEmpty;
  final Future<void> Function() send;
  if (s.type!.isDirect) {
    if (after == 0 && s.type != _Type.cluster) {
      throw MoodleFehler('${s.type!.label} steht nie am Anfang.');
    }
    final sesskey = await moodle.sesskey();
    send = _send(
        moodle,
        'editpage.php',
        [
          MapEntry('id', '$cmid'),
          MapEntry('pageid', '$after'),
          MapEntry('qtype', '${s.type!.qtype}'),
          MapEntry('sesskey', sesskey),
          if (first) const MapEntry('firstpage', '1'),
        ],
        'Moodle hat die Seite nicht angelegt.');
    s.incomplete = s.values.isNotEmpty;
  } else {
    final form = _pageForm(await _document(moodle,
        '$_base/editpage.php?id=$cmid&pageid=$after&qtype=${s.type!.qtype}${first ? '&firstpage=1' : ''}'));
    if (form == null) throw MoodleFehler('Moodle zeigt kein Formular für eine neue Seite.');
    final fields = formularFelder(form);
    _fill(s, form, fields, null, ids, creating: true);
    send = await _save(moodle, form, fields);
  }
  return () async {
    await send();
    final added = [for (final id in await _ids(moodle, cmid)) if (!before.contains(id)) id];
    // A success without a page: the read back reports it.
    if (added.length != 1) return;
    s.id = added.single;
    if (s.reference != null) ids[s.reference!] = added.single;
  };
}

/// Moves page by page into the wished order.
Future<void> Function() _reorder(MoodleZugang moodle, int cmid, List<Object> order, Map<String, int> ids) => () async {
      final wanted = [for (final o in order) ?(o is int ? o : ids['$o'])];
      final sesskey = await moodle.sesskey();
      final now = await _ids(moodle, cmid);
      for (var i = 0; i < wanted.length; i++) {
        if (i < now.length && now[i] == wanted[i]) continue;
        await _send(
            moodle,
            'lesson.php',
            [
              MapEntry('id', '$cmid'),
              const MapEntry('action', 'moveit'),
              MapEntry('pageid', '${wanted[i]}'),
              MapEntry('after', '${i == 0 ? 0 : wanted[i - 1]}'),
              MapEntry('sesskey', sesskey),
            ],
            'Moodle hat die Seite nicht verschoben.')();
        now
          ..remove(wanted[i])
          ..insert(i, wanted[i]);
      }
    };

// ---- Read back -------------------------------------------------------------

/// What differs between the wished and the read [actual], field by field.
List<String> _differences(Object? wanted, Object? actual, String where, Map<String, int> ids) {
  switch (wanted) {
    case final Map map:
      if (actual is! Map) return ['$where ist „$actual"'];
      return [for (final e in map.entries) ..._differences(e.value, actual[e.key], '$where ${e.key}', ids)];
    case final List list:
      if (actual is! List || actual.length != list.length) {
        return ['$where: ${actual is List ? actual.length : 0} statt ${list.length}'];
      }
      return [for (var i = 0; i < list.length; i++) ..._differences(list[i], actual[i], '$where ${i + 1}', ids)];
  }
  final key = where.split(' ').last;
  final same = switch (key) {
    'sprung' => actual == (wanted is String ? ids[wanted] : wanted),
    'titel' || 'passt' => _plain('${wanted ?? ''}') == _plain('${actual ?? ''}'),
    'text' || 'rueckmeldung' => _comparableHtml(wanted) == _comparableHtml(actual) ||
        // A single-line answer is plain text, which Moodle may escape.
        _plain('${wanted ?? ''}') == _plain('${actual ?? ''}') && !'$wanted'.contains('<'),
    _ => wanted == actual,
  };
  return same ? const [] : ['$where ist „${actual ?? '(leer)'}"'];
}

/// The wished state of a page: the old one with the changes of [s].
_Values _expected(_Step s) {
  final old = s.page?.values;
  final out = <String, Object?>{...?old};
  for (final e in s.values.entries) {
    final before = out[e.key];
    out[e.key] = e.value is Map && before is Map ? {...before, ...e.value as Map} : e.value;
  }
  if (s.answers.isNotEmpty) {
    final answers = [for (final a in (old?['antworten'] as List<_Values>?) ?? const <_Values>[]) {...a}];
    final removed = <int>{};
    for (final a in s.answers) {
      if (a.number == null) {
        answers.add({...a.values});
      } else if (a.remove) {
        removed.add(a.number! - 1);
      } else {
        answers[a.number! - 1].addAll(a.values);
      }
    }
    out['antworten'] = [for (final (i, a) in answers.indexed) if (!removed.contains(i)) a];
  }
  return out;
}

List<String> _deviations(List<_Page> before, List<_Step> plan, List<_Page> after, Map<String, int> ids) {
  final out = <String>[];
  final now = {for (final p in after) p.id: p};
  final gone = {for (final s in plan) if (s.action == 'loeschen') s.page!.id};
  for (final s in plan) {
    if (s.action == 'loeschen' && now.containsKey(s.page!.id)) out.add('Seite ${s.page!.id} ist noch da');
    if (s.action == 'seite_neu') {
      final page = now[s.id];
      if (page == null) {
        out.add('Die neue Seite „${s.values['titel'] ?? s.type!.label}" ist nicht da oder nicht zuzuordnen; vor einem neuen Versuch lektion_lesen');
      } else {
        if (page.type != s.type) out.add('Neue Seite ${page.id}: Typ ist ${page.type?.label}');
        out.addAll(_differences(_expected(s), page.values, 'Neue Seite ${page.id}', ids));
      }
    }
  }
  // Jumps to a deleted page have no target any more.
  Object? dangling(Object? v) => switch (v) {
        final _Values m => {
            for (final e in m.entries) e.key: e.key == 'sprung' && gone.contains(e.value) ? null : dangling(e.value)
          },
        final List<_Values> l => [for (final a in l) dangling(a)],
        _ => v,
      };
  for (final old in before) {
    if (gone.contains(old.id)) continue;
    final page = now[old.id];
    if (page == null) {
      out.add('Seite ${old.id} fehlt');
      continue;
    }
    final step = plan.where((s) => s.action == 'seite_aendern' && s.page!.id == old.id).firstOrNull;
    final wanted = dangling(step == null ? old.values : _expected(step));
    out.addAll(_differences(wanted, page.values, 'Seite ${old.id}', ids));
  }
  final order = plan.where((s) => s.action == 'ordnen').firstOrNull;
  final kept = [for (final p in before) if (!gone.contains(p.id)) p.id];
  final ids0 = [for (final p in after) p.id];
  if (order != null) {
    final wanted = [for (final o in order.order) o is int ? o : ids['$o']];
    if (jsonEncode(wanted) != jsonEncode(ids0)) out.add('Die Reihenfolge ist jetzt ${ids0.join(', ')}');
  } else {
    if (jsonEncode(kept) != jsonEncode([for (final i in ids0) if (kept.contains(i)) i])) {
      out.add('Die Reihenfolge ist jetzt ${ids0.join(', ')}');
    }
    for (final s in plan.where((s) => s.action == 'seite_neu' && s.id != null)) {
      final at = ids0.indexOf(s.id!);
      final wanted = switch (s.after) { 0 => null, final int n => n, final String r => ids[r], _ => -1 };
      // Another new page may have gone to the same place afterwards.
      if (wanted != -1 && at >= 0) {
        final from = wanted == null ? -1 : ids0.indexOf(wanted);
        final between = ids0.sublist(from + 1, at < from + 1 ? from + 1 : at);
        final newIds = {for (final x in plan) x.id};
        if (at <= from || !between.every(newIds.contains)) out.add('Neue Seite ${s.id} steht an anderer Stelle');
      }
    }
  }
  return out;
}

// ---- Tool ------------------------------------------------------------------

Future<String> changeLesson(MoodleZugang moodle, Freigaben approvals,
    {required int cmid, required String name, required List<Map<String, Object?>> actions}) async {
  if (actions.isEmpty) throw MoodleFehler('Keine Aktion genannt -- nichts geändert.');
  List<_Page>? after;
  // The plan of the last read; its new pages get their ids while writing.
  late List<_Step> plan;
  final ids = <String, int>{};
  final result = await schreibvorgang(
    moodle,
    approvals,
    Schreibauftrag<_State>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.settings.name, was: 'cmid $cmid'),
      lesen: () async {
        final state = (settings: await _settings(moodle, cmid), pages: await _pages(moodle, cmid));
        // Runs before the approval and once more right before writing.
        plan = _plan(state.settings, state.pages, actions);
        for (final s in plan) {
          if (_danger(s) case final what?) await _requireUntouched(moodle, cmid, state.settings.kurs, what);
        }
        return state;
      },
      stand: (s) => {
        'seiten': jsonEncode([for (final p in s.pages) [p.id, p.type?.label, p.values]]),
      },
      zielstand: (_) => {'aktionen': jsonEncode(actions)},
      anfrage: (s) async {
        final form = s.settings;
        final untouched = await _untouched(moodle, cmid, form.kurs);
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [form.kurs], loescht: [
            for (final x in plan)
              if (x.action == 'loeschen') x.page!.title,
          ]),
          titel: 'Lektionsseiten ändern?',
          punkte: [
            'Lektion „${form.name}" (cmid $cmid${form.kurs == null ? '' : ', ${await kursBezeichnung(moodle, form.kurs!)}'})'
                '${untouched ? '' : '. Wer sie schon bearbeitet hat: Antworten bleiben und stehen dann unter den neuen '
                    'Texten, Punkten und Sprüngen; gespeicherte Noten rechnet Moodle nicht neu.'}',
            for (final x in plan) _describe(x, s.pages),
          ],
          vergleich: const [],
          knopf: 'Ändern',
          // What can delete answers asks on every level (E20, E50).
          ab: plan.any((x) => _danger(x) != null)
              ? Bestaetigungen.keine
              : await fuellenAb(moodle, form.kurs, [cmid]),
        );
      },
      aktionen: (s) => [
        // New pages first, then what of them needed the others to exist.
        for (final x in plan)
          if (x.action == 'seite_neu') Schreibaktion(_describe(x, s.pages), () => _create(moodle, cmid, x, ids)),
        for (final x in plan)
          if (x.action == 'seite_neu' && (x.type!.isDirect ? x.values.isNotEmpty : _pending(x)))
            Schreibaktion('Neue Seite „${x.values['titel'] ?? x.type!.label}" vervollständigen', () async {
              if (!x.incomplete || x.id == null) return () async {};
              // The answers exist now: set them in place instead of appending.
              final step = _Step('seite_aendern', type: x.type)
                ..values.addAll(x.values)
                ..answers.addAll([
                  for (final (i, a) in x.answers.indexed) (number: i + 1, remove: false, values: a.values)
                ]);
              return _change(moodle, cmid, step, x.id!, ids);
            }),
        for (final x in plan)
          if (x.action != 'seite_neu')
            Schreibaktion(_describe(x, s.pages), () async {
              // A batch takes a while; check again right before.
              if (_danger(x) case final what?) await _requireUntouched(moodle, cmid, s.settings.kurs, what);
              switch (x.action) {
                case 'seite_aendern':
                  return _change(moodle, cmid, x, x.page!.id, ids);
                case 'ordnen':
                  return _reorder(moodle, cmid, x.order, ids);
                default:
                  final sesskey = await moodle.sesskey();
                  return _send(
                      moodle,
                      'lesson.php',
                      [
                        MapEntry('id', '$cmid'),
                        const MapEntry('action', 'delete'),
                        MapEntry('pageid', '${x.page!.id}'),
                        MapEntry('sesskey', sesskey),
                      ],
                      'Moodle hat die Seite nicht gelöscht.');
              }
            }),
      ],
      pruefen: (s) async {
        final readBack = after = await _pages(moodle, cmid);
        return Rueckprobe(abweichungen: _deviations(s.pages, plan, readBack, ids));
      },
      meldung: (_, ok) => ok ? 'Lektion geändert.' : 'Lektion nicht wie geplant geändert.',
      nachsatz: (_) => after == null ? null : 'Jetzt:\n${_list(after!)}',
    ),
  );
  return result.text;
}

/// Whether creating alone may not have set every jump.
bool _pending(_Step s) {
  bool jumps(Object? v) => switch (v) {
        final Map m => m.entries.any((e) => e.key == 'sprung' || jumps(e.value)),
        _ => false,
      };
  return jumps(s.values) || s.answers.any((a) => jumps(a.values));
}
