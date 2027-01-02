// Checks Moodle's XML export of a glossary and builds the file the app stores
// (E29 item 15, #554). No requests and no files here.
//
// The export holds all approved entries, those of learners too, and may carry
// names in FILEAUTHOR and in the texts. So the result never contains anything
// of an entry but positions and counts, and the file is built anew from the
// fields named below: what the app does not know stays out (A1).
//
// Field names and structure: mod/glossary/lib.php, glossary_generate_export_file
// (the same in Moodle 4.5 and 5.1).
import 'dart:convert';

import 'package:xml/xml.dart';

import '../namenssperre.dart';

/// What the check says about an export.
sealed class GlossaryExportResult {
  const GlossaryExportResult(this.entries);

  /// How many entries the export holds.
  final int entries;
}

/// Nothing to hold back: [xml] is the file to store.
final class GlossaryExportReady extends GlossaryExportResult {
  const GlossaryExportReady(super.entries, {required this.xml, required this.files, required this.unknownFields});
  final String xml;

  /// How many images and attachments are in the file.
  final int files;

  /// How many elements the app does not know and left out.
  final int unknownFields;
}

/// What prevents the file: entries as positions in the export from 1 (an entry
/// can be in both lists), or the name of the glossary.
final class GlossaryExportHeldBack extends GlossaryExportResult {
  const GlossaryExportHeldBack(
    super.entries, {
    required this.notByTeacher,
    required this.withName,
    required this.nameInTitle,
  });

  /// TEACHERENTRY is not 1: Moodle says that no teacher created the entry.
  final List<int> notByTeacher;

  /// A text or the name, folder or license of a file contains a participant's name.
  final List<int> withName;

  /// The name of the glossary contains a participant's name.
  final bool nameInTitle;

  int get count => {...notByTeacher, ...withName}.length;
}

/// The export does not have the expected structure. [entry] is the position of
/// the entry, null outside of entries. Never carries content.
class GlossaryExportMalformed implements Exception {
  const GlossaryExportMalformed([this.entry]);
  final int? entry;

  @override
  String toString() => 'GlossaryExportMalformed';
}

/// Settings of the glossary that Moodle needs to create a new glossary from the
/// file, with the form of their values. Description (INTRO, INTROFORMAT,
/// INTROFILES) is left out: it is in the backup, and E29 does not cover it.
final _settings = {
  'ALLOWDUPLICATEDENTRIES': _number,
  'DISPLAYFORMAT': RegExp(r'^[a-z0-9_]{1,50}$'),
  'SHOWSPECIAL': _number,
  'SHOWALPHABET': _number,
  'SHOWALL': _number,
  'ALLOWCOMMENTS': _number,
  'USEDYNALINK': _number,
  'DEFAULTAPPROVAL': _number,
  'GLOBALGLOSSARY': _number,
  'ENTBYPAGE': _number,
};
const _leftOut = {'INTRO', 'INTROFORMAT', 'INTROFILES'};
const _entryFlags = ['FORMAT', 'DEFINITIONTRUST', 'USEDYNALINK', 'CASESENSITIVE', 'FULLMATCH'];
final _number = RegExp(r'^\d{1,6}$');
final _control = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]');

/// Names of HTML elements and attributes, and the value of lang, are markup.
/// They would hit for a participant called "Lang", "Alt" or "Anna B." in nearly
/// every entry. Only these known words; the rest of the HTML stays as it is.
/// An unclosed quote ends the match, so what follows is checked as it is.
final _knownElement = RegExp(
  r'<(/?)(?:a|abbr|audio|b|blockquote|br|caption|cite|code|col|colgroup|dd|del|div|dl|dt|em|figcaption|figure|'
  r'h[1-6]|hr|i|img|ins|kbd|li|ol|p|pre|q|s|small|source|span|strong|sub|sup|table|tbody|td|tfoot|th|thead|tr|'
  r'u|ul|var|video)(?=[\s/>])'
  r"""((?:[^<>"']+|"[^"]*"|'[^']*')*)""",
  caseSensitive: false,
);

/// A quoted value (group 1), which stays, or lang with its value, or the name
/// of a known attribute. The quoted value comes first: words in it are text.
final _valueOrMarkup = RegExp(
  r"""("[^"]*"|'[^']*')|\slang\s*=\s*(["']?)[a-z]{2}(?:-[a-z]{2})?\2(?=[\s/]|$)|"""
  r'\s(?:alt|class|dir|height|href|id|src|style|target|title|width)(?=\s*=)',
  caseSensitive: false,
);

/// [html] without the markup that is no text. Removing never joins two words.
String _withoutMarkup(String html) => html.replaceAllMapped(
  _knownElement,
  (tag) => '<${tag[1]}${tag[2]!.replaceAllMapped(_valueOrMarkup, (m) => m[1] ?? ' ')}',
);

typedef _File = ({String name, String path, String contents, String license});
typedef _Category = ({String name, String? linked});

/// The named fields of an entry; nothing else of it is kept.
class _Entry {
  _Entry({
    required this.concept,
    required this.definition,
    required this.flags,
    required this.byTeacher,
    required this.aliases,
    required this.categories,
    required this.entryFiles,
    required this.attachments,
    required this.tags,
  });

  final String concept;
  final String definition;
  final Map<String, String> flags;
  final bool byTeacher;
  final List<String> aliases;
  final List<_Category> categories;
  final List<_File> entryFiles;
  final List<_File> attachments;
  final List<String> tags;

  /// Everything that is checked for names (E29).
  Iterable<String> get texts => [
    concept,
    _withoutMarkup(definition),
    ...aliases,
    for (final c in categories) c.name,
    ...tags,
    for (final f in [...entryFiles, ...attachments]) ...[f.name, f.path, f.license],
  ];
}

/// Checks the export [bytes] against the participants in [names]. Throws
/// [GlossaryExportMalformed] if anything is not as expected: a file that leaves
/// out something unnoticed would be worse than none.
GlossaryExportResult checkGlossaryExport(List<int> bytes, Namenssperre names) {
  final reader = _Reader();
  final String glossaryName;
  final settings = <String, String>{};
  final entries = <_Entry>[];
  try {
    final root = XmlDocument.parse(utf8.decode(bytes)).rootElement;
    if (root.name.local != 'GLOSSARY') throw const GlossaryExportMalformed();
    final info = reader.only(root, 'INFO') ?? (throw const GlossaryExportMalformed());
    reader.countUnknown(root, const {'INFO'});
    reader.countUnknown(info, {'NAME', 'ENTRIES', ..._settings.keys, ..._leftOut});
    glossaryName = reader.text(info, 'NAME') ?? (throw const GlossaryExportMalformed());
    for (final MapEntry(key: field, value: form) in _settings.entries) {
      final value = reader.plain(info, field, form);
      if (value != null) settings[field] = value;
    }
    final list = reader.only(info, 'ENTRIES');
    if (list != null) {
      reader.countUnknown(list, const {'ENTRY'});
      for (final (i, e) in list.findElements('ENTRY').indexed) {
        reader.position = i + 1;
        entries.add(reader.entry(e));
      }
    }
  } on XmlException {
    // Without the message: it could quote the text around the error.
    throw GlossaryExportMalformed(reader.position);
  } on FormatException {
    throw GlossaryExportMalformed(reader.position);
  }

  final notByTeacher = [
    for (final (i, e) in entries.indexed)
      if (!e.byTeacher) i + 1,
  ];
  final withName = [
    for (final (i, e) in entries.indexed)
      if (e.texts.any((t) => names.treffer(t) != null)) i + 1,
  ];
  final nameInTitle = names.treffer(glossaryName) != null;
  if (notByTeacher.isNotEmpty || withName.isNotEmpty || nameInTitle) {
    return GlossaryExportHeldBack(
      entries.length,
      notByTeacher: notByTeacher,
      withName: withName,
      nameInTitle: nameInTitle,
    );
  }
  return GlossaryExportReady(
    entries.length,
    xml: _build(glossaryName, settings, entries),
    files: entries.fold(0, (n, e) => n + e.entryFiles.length + e.attachments.length),
    unknownFields: reader.unknownFields,
  );
}

/// Reads named fields strictly: each at most once, text without elements in it.
class _Reader {
  int unknownFields = 0;

  /// The entry being read, for the error message.
  int? position;

  Never _malformed() => throw GlossaryExportMalformed(position);

  XmlElement? only(XmlElement parent, String name) {
    final found = parent.findElements(name).toList();
    if (found.length > 1) _malformed();
    return found.firstOrNull;
  }

  void countUnknown(XmlElement parent, Set<String> known) {
    unknownFields += parent.childElements.where((e) => !known.contains(e.name.local)).length;
  }

  String _content(XmlElement e) {
    if (e.childElements.isNotEmpty) _malformed();
    final s = e.innerText;
    if (_control.hasMatch(s)) _malformed();
    return s;
  }

  String? text(XmlElement parent, String name) => switch (only(parent, name)) {
    null => null,
    final e => _content(e),
  };

  /// A value of a fixed form, so that no free text passes unchecked.
  String? plain(XmlElement parent, String name, RegExp form) {
    final s = text(parent, name);
    if (s != null && !form.hasMatch(s)) _malformed();
    return s;
  }

  _Entry entry(XmlElement e) {
    countUnknown(e, {
      'CONCEPT', 'DEFINITION', 'TEACHERENTRY', ..._entryFlags, //
      'ALIASES', 'CATEGORIES', 'ENTRYFILES', 'ATTACHMENTFILES', 'TAGS',
    });
    final flags = <String, String>{};
    for (final f in _entryFlags) {
      final value = plain(e, f, _number);
      if (value != null) flags[f] = value;
    }
    if (!flags.containsKey('FORMAT')) _malformed();
    return _Entry(
      concept: text(e, 'CONCEPT') ?? _malformed(),
      definition: text(e, 'DEFINITION') ?? _malformed(),
      flags: flags,
      byTeacher: text(e, 'TEACHERENTRY') == '1',
      aliases: [
        for (final a in _items(e, 'ALIASES', 'ALIAS', const {'NAME'})) text(a, 'NAME') ?? _malformed(),
      ],
      categories: [
        for (final c in _items(e, 'CATEGORIES', 'CATEGORY', const {'NAME', 'USEDYNALINK'}))
          (name: text(c, 'NAME') ?? _malformed(), linked: plain(c, 'USEDYNALINK', _number)),
      ],
      entryFiles: _files(e, 'ENTRYFILES'),
      attachments: _files(e, 'ATTACHMENTFILES'),
      tags: [for (final t in _items(e, 'TAGS', 'TAG', const {})) _content(t)],
    );
  }

  /// The elements [item] in the list [list]; [fields] are the known fields of one.
  List<XmlElement> _items(XmlElement parent, String list, String item, Set<String> fields) {
    final container = only(parent, list);
    if (container == null) return const [];
    countUnknown(container, {item});
    final items = container.findElements(item).toList();
    for (final i in items) {
      countUnknown(i, fields);
    }
    return items;
  }

  List<_File> _files(XmlElement parent, String list) => [
    // FILEAUTHOR is known and never read: it usually is the full name of whoever
    // uploaded the file.
    for (final f in _items(parent, list, 'FILE', const {
      'FILENAME', 'FILEPATH', 'CONTENTS', 'FILELICENSE', 'FILEAUTHOR', //
    }))
      (
        name: text(f, 'FILENAME') ?? _malformed(),
        path: text(f, 'FILEPATH') ?? _malformed(),
        contents: base64Encode(base64Decode((text(f, 'CONTENTS') ?? _malformed()).replaceAll(RegExp(r'\s'), ''))),
        license: text(f, 'FILELICENSE') ?? '',
      ),
  ];
}

String _tag(String name, String content) => '<$name>$content</$name>';
String _text(String name, String value) => _tag(name, const HtmlEscape(HtmlEscapeMode.element).convert(value));
String _list(String name, Iterable<String> items) => items.isEmpty ? '' : _tag(name, items.join());

String _buildFiles(String name, List<_File> files) => _list(name, [
  for (final f in files)
    _tag('FILE', [
      _text('FILENAME', f.name),
      _text('FILEPATH', f.path),
      _tag('CONTENTS', f.contents),
      // Empty if Moodle has none. Sites can add their own short names, so it is
      // checked for names like the other texts.
      if (f.license.isNotEmpty) _text('FILELICENSE', f.license),
    ].join()),
]);

/// The file in the form of Moodle's own export, from the named fields only.
String _build(String name, Map<String, String> settings, List<_Entry> entries) {
  final body = [
    for (final e in entries)
      _tag('ENTRY', [
        _text('CONCEPT', e.concept),
        _text('DEFINITION', e.definition),
        for (final f in e.flags.entries) _tag(f.key, f.value),
        _tag('TEACHERENTRY', '1'),
        _list('ALIASES', [for (final a in e.aliases) _tag('ALIAS', _text('NAME', a))]),
        _list('CATEGORIES', [
          for (final c in e.categories)
            _tag('CATEGORY', _text('NAME', c.name) + _tag('USEDYNALINK', c.linked ?? '0')),
        ]),
        _buildFiles('ENTRYFILES', e.entryFiles),
        _buildFiles('ATTACHMENTFILES', e.attachments),
        _list('TAGS', [for (final t in e.tags) _text('TAG', t)]),
      ].join()),
  ].join('\n');
  return '<?xml version="1.0" encoding="UTF-8"?>\n'
      '${_tag('GLOSSARY', _tag('INFO', [
        _text('NAME', name),
        // Empty on purpose: Moodle reads the field when it creates a new glossary.
        _tag('INTRO', ''),
        _tag('INTROFORMAT', '1'),
        for (final s in settings.entries) _tag(s.key, s.value),
        _tag('ENTRIES', body),
      ].join()))}\n';
}
