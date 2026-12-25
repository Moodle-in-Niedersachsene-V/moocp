// The check of a text an editor field gets through a tool of its own (lesson
// pages, database templates): no code (A8), no broken formulas, no new files.
import 'package:html/parser.dart' as html_parser;

import 'elemente.dart';
import 'formeln.dart';
import 'moodle_antwort.dart';

final draftFileUrl = RegExp(r'''https?://[^"'\s]*?/draftfile\.php/\d+/user/draft/\d+/''');

/// [html] with the files of the editor's draft area as the text names them.
String withoutDraftUrls(String html) => html.replaceAll(draftFileUrl, '@@PLUGINFILE@@/').trim();

/// Refuses in [text] what [old] did not have already: code and images or files.
/// [where]: the place in words.
void checkEditorText(String text, String old, {required String where}) {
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
  if (files(withoutDraftUrls(text)).difference(files(withoutDraftUrls(old))).isNotEmpty) {
    throw MoodleFehler('Bilder und Dateien lädt die App in $where nicht hoch; das erledigt die Lehrkraft in '
        'Moodle. Nichts geändert.');
  }
}
