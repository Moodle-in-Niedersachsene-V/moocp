// The verdict on a forum post read back from Moodle: what differs from what was
// sent. It names kinds of differences and sent element and attribute names, and
// never quotes anything that came from Moodle.
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// A subject as text. The service answers it HTML-escaped (measured), so both
/// sides resolve entities once; tags stay what they are.
String forumSubject(String subject) =>
    (html_parser.parseFragment(subject.replaceAll('<', '&lt;')).text ?? '').trim();

/// Empty when the post is as it was sent, null when it cannot be judged.
/// [subject] and [html] are Moodle's.
List<String>? forumDifferences({
  required String sentSubject,
  required String sentHtml,
  required String subject,
  required String html,
}) {
  final sent = _Post.sent(sentHtml);
  final stored = _Post.stored(html, sentHtml);
  final body = sent.canonical == stored.canonical ? <String>[] : _kinds(sent, stored);
  // Moodle shows a text smiley as an image, and which text it stood for is not
  // known: text and additions then prove nothing, what got lost still does.
  if (stored.smileys > sent.smileys) body.removeWhere((k) => k == 'Text' || k == _added || k == _structure);
  final result = [if (forumSubject(sentSubject) != forumSubject(subject)) 'Betreff', ...body];
  return result.isEmpty && stored.smileys > sent.smileys ? null : result;
}

const _added = 'Moodle hat Elemente hinzugefügt';
const _structure = 'Aufbau oder hinzugefügte Attribute';

List<String> _kinds(_Post sent, _Post stored) {
  List<String> missing(Map<String, int> a, Map<String, int> b) =>
      [for (final e in a.entries) if (e.value > (b[e.key] ?? 0)) e.key]..sort();
  final lostAnchors = missing(sent.anchors, stored.anchors);
  final lostElements = missing(sent.elements, stored.elements);
  final lostAttributes = {
    for (final key in missing(sent.attributes, stored.attributes)) key.split('\n')[1],
  }.toList()..sort();
  final kinds = [
    if (lostAnchors.isNotEmpty) 'Sprungmarken (id oder name) verloren',
    if (lostElements.isNotEmpty) 'Elemente entfernt: ${lostElements.join(', ')}',
    if (lostAttributes.isNotEmpty) 'Attribute entfernt oder geändert: ${lostAttributes.join(', ')}',
    if (sent.text != stored.text) 'Text',
    if (missing(stored.elements, sent.elements).isNotEmpty) _added,
  ];
  return kinds.isEmpty ? [_structure] : kinds;
}

/// A post without what Moodle 5.1 adds or rewrites when it displays one
/// (measured): filter wrappers, automatic links, `rel` beside `target`, the
/// spelling of `style`, comments and line breaks between elements.
class _Post {
  /// A post as sent: every element counts.
  _Post.sent(String source) : this._(html_parser.parseFragment(source), const {});

  /// A stored post: wrappers Moodle added around [sent] content are left out.
  _Post.stored(String source, String sent)
      : this._parsed(html_parser.parseFragment(source), html_parser.parseFragment(sent));

  _Post._parsed(dom.DocumentFragment stored, dom.DocumentFragment sent) : this._(stored, _addedWrappers(stored, sent));

  _Post._(dom.DocumentFragment fragment, this._unwrap) {
    _walk(fragment, false);
    _flush(false);
  }

  final Set<dom.Element> _unwrap;

  final _out = StringBuffer();
  final _text = StringBuffer();
  final _allText = <String>[];
  final anchors = <String, int>{};
  final elements = <String, int>{};

  /// Keys are `element\nattribute\nvalue`.
  final attributes = <String, int>{};

  int smileys = 0;

  String get canonical => _out.toString();
  String get text => _allText.join(' ');

  static final _space = RegExp(r'[ \t\r\n\f]+');

  void _flush(bool preformatted) {
    var text = _text.toString();
    _text.clear();
    if (!preformatted) text = text.replaceAll(_space, ' ').trim();
    if (text.isEmpty) return;
    _out.write(text);
    _allText.add(text);
  }

  /// The wrappers in [stored] that were not sent. A sent wrapper is recognised
  /// by tag, class and text, first with all its attributes; what it lost then
  /// shows up in the comparison.
  static Set<dom.Element> _addedWrappers(dom.DocumentFragment stored, dom.DocumentFragment sent) {
    String words(dom.Element e) => '${e.localName}\n${e.attributes['class']}\n${e.text.replaceAll(_space, ' ').trim()}';
    String exact(dom.Element e) =>
        [words(e), for (final a in e.attributes.entries) '${a.key}=${_value(e, '${a.key}', a.value)}']
            .join('\n');
    final candidates = stored.querySelectorAll('span, a').where(_isWrapper).toSet();
    final open = sent.querySelectorAll('span, a').where(_isWrapper).toList();
    for (final key in [exact, words]) {
      for (final e in candidates.toList()) {
        final i = open.indexWhere((s) => key(s) == key(e));
        if (i < 0) continue;
        open.removeAt(i);
        candidates.remove(e);
      }
    }
    return candidates;
  }

  /// A shape Moodle wraps content in; the author can send the same one.
  static bool _isWrapper(dom.Element e) {
    final classes = e.attributes['class'] ?? '';
    return switch (e.localName) {
      'span' => classes == 'filter_mathjaxloader_equation' || classes == 'nolink',
      'a' => e.classes.contains('autolink') ||
          // A written-out address Moodle turned into a link.
          (classes == '_blanktarget' && (e.attributes['href'] ?? '').endsWith(e.text)),
      _ => false,
    };
  }

  static String _value(dom.Element e, String name, String value) => name != 'style'
      ? value
      : value
          .split(';')
          .map((d) => d.trim().replaceFirst(RegExp(r'\s*:\s*'), ':'))
          .where((d) => d.isNotEmpty)
          .join(';');

  void _walk(dom.Node node, bool preformatted) {
    for (final child in node.nodes) {
      if (child is dom.Text) {
        _text.write(child.data);
      } else if (child is dom.Element && _unwrap.contains(child)) {
        _walk(child, preformatted);
      } else if (child is dom.Element) {
        _flush(preformatted);
        final tag = child.localName ?? '';
        elements[tag] = (elements[tag] ?? 0) + 1;
        if (tag == 'img' && child.classes.contains('emoticon')) smileys++;
        final own = <String>[];
        for (final entry in child.attributes.entries) {
          final name = '${entry.key}';
          if (name == 'rel' &&
              child.attributes['target'] == '_blank' &&
              entry.value.split(' ').every(const {'noreferrer', 'noopener'}.contains)) {
            continue;
          }
          final value = _value(child, name, entry.value);
          own.add('$name="$value"');
          if (name == 'id' || (tag == 'a' && name == 'name')) {
            anchors['$name=$value'] = (anchors['$name=$value'] ?? 0) + 1;
          } else {
            final key = '$tag\n$name\n$value';
            attributes[key] = (attributes[key] ?? 0) + 1;
          }
        }
        _out.write('<$tag ${(own..sort()).join(' ')}>');
        final inside = preformatted || tag == 'pre';
        _walk(child, inside);
        _flush(inside);
        _out.write('</$tag>');
      }
    }
  }
}
