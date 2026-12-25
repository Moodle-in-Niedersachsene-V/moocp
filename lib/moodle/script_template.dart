// Script templates of plugins (E51): fixed program code of a plugin with
// placeholders, which the teacher saw when allowing the plugin. The AI only
// names the template and the values; the app checks and escapes them, puts the
// block into the activity and lets exactly this block pass the code gate
// (elemente.dart, codeausnahme.dart).
//
// A placeholder of type `avatar` takes the name of a picture the teacher keeps
// in moocp (avatar/avatar_store.dart); the app puts it in as a data address, so
// the picture never passes through the AI.
//
// Placeholders `{{name}}` are allowed only inside quoted attribute values: only
// there does escaping turn every value into plain text. In script code, comments
// or text the template check rejects them.

import 'dart:async';
import 'dart:convert';

import 'package:html/parser.dart' as html_parser;

import '../avatar/avatar_data.dart';
import 'moodle_zugang.dart';

enum PlaceholderType { text, url, avatar }

class ScriptPlaceholder {
  const ScriptPlaceholder(this.name, this.type, {this.label, this.optional = false});

  final String name;
  final PlaceholderType type;
  final String? label;
  final bool optional;
}

class ScriptTemplate {
  const ScriptTemplate({
    required this.id,
    required this.name,
    required this.description,
    required this.servers,
    required this.placeholders,
    required this.template,
  });

  final String id;
  final String name;

  /// What the script does, as stated by the plugin.
  final String description;

  /// The servers the script loads from, as stated by the plugin. Addresses in
  /// values have to be on one of them.
  final List<String> servers;
  final List<ScriptPlaceholder> placeholders;
  final String template;

  /// Everything the teacher sees when consenting, in one text: if any of it
  /// changes, moocp asks again (entscheidung.dart).
  String get fingerprint => jsonEncode([
        id,
        name,
        description,
        servers,
        [for (final p in placeholders) [p.name, p.type.name, p.label, p.optional]],
        template,
      ]);

  String get serversText => servers.isEmpty ? 'keine' : servers.join(', ');

  /// The names of the avatars among [values], for the notice.
  List<String> avatarNames(Map<String, Object?> values) => [
        for (final p in placeholders)
          if (p.type == PlaceholderType.avatar && '${values[p.name] ?? ''}'.trim().isNotEmpty)
            '${values[p.name]}'.trim(),
      ];

  /// The finished block with the markers by which a later insertion replaces it.
  /// Throws [MoodleFehler] for missing, unknown or inadmissible values; the
  /// message does not repeat the value.
  String render(String plugin, Map<String, Object?> values, {AvatarSource? avatars}) {
    final unknown = values.keys.where((k) => !placeholders.any((p) => p.name == k)).toList();
    if (unknown.isNotEmpty) {
      throw MoodleFehler('werte: ${unknown.join(", ")} gibt es in der Vorlage nicht '
          '(Platzhalter: ${placeholders.map((p) => p.name).join(", ")}). Nichts geschrieben.');
    }
    final escaped = <String, String>{
      for (final p in placeholders)
        p.name: p.type == PlaceholderType.avatar
            ? _avatar(p, values[p.name], avatars)
            : _escape.convert(_value(p, values[p.name])),
    };
    final body = template.replaceAllMapped(_placeholder, (m) => escaped[m.group(1)]!);
    final block = '$plugin/$id';
    return '<!-- moocp-skript $block -->\n$body\n<!-- /moocp-skript $block -->';
  }

  /// The data address of the named avatar; empty without a name. It needs no
  /// escaping: base64 has no character that leaves an attribute value.
  String _avatar(ScriptPlaceholder p, Object? raw, AvatarSource? avatars) {
    if (raw != null && raw is! String) throw MoodleFehler('werte.${p.name} muss ein Text sein. Nichts geschrieben.');
    final name = (raw as String? ?? '').trim();
    if (name.isEmpty) return '';
    final uri = avatars?.dataUri(name);
    if (uri == null) {
      final names = avatars?.names ?? const [];
      throw MoodleFehler('werte.${p.name}: Diesen Avatar gibt es nicht. ${names.isEmpty ? 'In moocp ist noch '
          'keiner angelegt (Einstellungen, „Avatare“); ohne Wert bleibt das neutrale Symbol.' : 'Vorhanden: '
          '${names.map((n) => '„$n“').join(', ')}.'} Nichts geschrieben.');
    }
    AvatarData.register(uri);
    return uri;
  }

  String _value(ScriptPlaceholder p, Object? raw) {
    if (raw != null && raw is! String) throw MoodleFehler('werte.${p.name} muss ein Text sein. Nichts geschrieben.');
    final value = (raw as String? ?? '').trim();
    if (value.isEmpty) {
      if (p.optional) return '';
      throw MoodleFehler('werte.${p.name} fehlt. Nichts geschrieben.');
    }
    if (value.length > maxValueLength || _controlCharacters.hasMatch(value) || value.contains('@@')) {
      throw MoodleFehler('werte.${p.name}: höchstens $maxValueLength Zeichen, eine Zeile, ohne „@@“. Nichts geschrieben.');
    }
    if (p.type == PlaceholderType.url) {
      final uri = Uri.tryParse(value);
      if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty || (uri.hasPort && uri.port != 443) ||
          !servers.contains(uri.host) || value.contains(RegExp(r'[\s\\]'))) {
        throw MoodleFehler('werte.${p.name}: nur eine https-Adresse auf $serversText. Nichts geschrieben.');
      }
    }
    return value;
  }
}

const int maxValueLength = 500;
const int maxTemplateLength = 100000;

const _escape = HtmlEscape(HtmlEscapeMode(escapeLtGt: true, escapeQuot: true, escapeApos: true));
final _placeholder = RegExp(r'\{\{([a-z][a-z0-9_]*)\}\}');
final _controlCharacters =
    RegExp('[\\x00-\\x1f\\x7f-\\x9f\\u200b-\\u200f\\u2028-\\u202e\\u2060\\u2066-\\u2069\\ufeff]');

/// Like [_controlCharacters], but tabs and line breaks belong to program code.
final _controlCharactersInCode =
    RegExp('[\\x00-\\x08\\x0b\\x0c\\x0e-\\x1f\\x7f-\\x9f\\u200b-\\u200f\\u202a-\\u202e\\u2060\\u2066-\\u2069\\ufeff]');

/// Attributes whose value the browser loads or opens as an address.
const _addressAttributes = {'src', 'href', 'action', 'formaction', 'data', 'poster', 'xlink:href', 'srcset'};

/// Why the template will not do, as the second half of a German sentence; null
/// if it is fine.
String? scriptTemplateError(String template, List<ScriptPlaceholder> placeholders, List<String> servers) {
  if (template.trim().isEmpty) return 'ist leer';
  if (template.length > maxTemplateLength) return 'ist länger als $maxTemplateLength Zeichen';
  if (_controlCharactersInCode.hasMatch(template)) return 'enthält Steuerzeichen oder unsichtbare Zeichen';
  if (template.contains('moocp-skript') || template.contains('@@PLUGINFILE@@')) {
    return 'darf weder „moocp-skript“ noch „@@PLUGINFILE@@“ enthalten';
  }
  final byName = {for (final p in placeholders) p.name: p};
  if (byName.length != placeholders.length) return 'nennt einen Platzhalter zweimal';
  final used = _placeholder.allMatches(template).map((m) => m.group(1)!).toList();
  if (used.any((n) => !byName.containsKey(n))) return 'enthält einen Platzhalter, der nicht angegeben ist';
  if (byName.keys.any((n) => !used.contains(n))) return 'benutzt einen angegebenen Platzhalter nicht';
  if (placeholders.any((p) => p.type == PlaceholderType.url) && servers.isEmpty) {
    return 'braucht „servers“, weil sie Adressen als Werte nimmt';
  }
  // A marker containing spaces: without quotes the value would fall apart.
  var i = 0;
  final markers = <String, String>{};
  final probe = template.replaceAllMapped(_placeholder, (m) {
    final marker = 'moocp value${i++} end';
    markers[marker] = m.group(1)!;
    return marker;
  });
  var found = 0;
  for (final element in html_parser.parseFragment(probe).querySelectorAll('*')) {
    for (final a in element.attributes.entries) {
      final attribute = '${a.key}'.toLowerCase();
      for (final MapEntry(key: marker, value: name) in markers.entries) {
        if (!a.value.contains(marker)) continue;
        found++;
        if (attribute.startsWith('on') || attribute == 'style' || attribute == 'srcdoc') {
          return 'setzt einen Platzhalter in ein Attribut mit Code';
        }
        // Empty without a value: only the script itself can then show a
        // neutral symbol, so the picture reaches it through a data- attribute.
        if (byName[name]!.type == PlaceholderType.avatar && (!attribute.startsWith('data-') || a.value != marker)) {
          return 'setzt einen avatar-Platzhalter nicht als ganzen Wert in ein data-Attribut';
        }
        if (_addressAttributes.contains(attribute) &&
            (byName[name]!.type != PlaceholderType.url || element.localName == 'script' || !a.value.startsWith(marker))) {
          return 'setzt einen Platzhalter falsch in eine Adresse (nur ein ganzer url-Wert, nie beim Skript selbst)';
        }
      }
    }
  }
  if (found != used.length) return 'hat einen Platzhalter außerhalb eines Attributwerts in Anführungszeichen';
  return null;
}

/// A block as [ScriptTemplate.render] builds it; group 1: `plugin/template`.
RegExp scriptBlockPattern([String? block]) => RegExp(
      '<!-- moocp-skript (${block == null ? r'[a-z0-9]+/[a-z0-9_]+' : RegExp.escape(block)}) -->'
      r'[\s\S]*?<!-- /moocp-skript \1 -->',
    );

/// The block that may pass the code gate in this call: exactly the one the app
/// has just built itself, with the sentence that stands for it in the approval.
/// Outside such a call there is none.
class ScriptBlocks {
  ScriptBlocks._();

  static const _key = #scriptBlock;

  static Future<T> allow<T>(String block, String summary, Future<T> Function() f) =>
      runZoned(f, zoneValues: {_key: (block: block, summary: summary)});

  static ({String block, String summary})? get _inCall => Zone.current[_key] as ({String block, String summary})?;

  /// [html] without the allowed block, for the checks for code and formulas.
  static String without(String html) {
    final b = _inCall;
    return b == null ? html : html.replaceAll(b.block, '');
  }

  /// [html] for the comparison in the approval: instead of the program code it
  /// says which template it is.
  static String summarized(String html) {
    final b = _inCall;
    if (b == null) return html;
    return html
        .replaceAll(b.block, b.summary)
        .replaceAllMapped(scriptBlockPattern(), (m) => '[bisheriges Skript der Vorlage ${m.group(1)}]');
  }
}

/// The pictures a template can take: the names, and the data address of one.
typedef AvatarSource = ({List<String> names, String? Function(String name) dataUri});

/// A template of an allowed plugin, as the tool gets it offered.
typedef ScriptOffer = ({String plugin, String pluginName, ScriptTemplate template});
