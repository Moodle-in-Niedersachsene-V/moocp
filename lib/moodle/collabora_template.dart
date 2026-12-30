import 'package:html/parser.dart' as html;
import 'package:path/path.dart' as p;

import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_transport.dart';
import 'moodle_zugang.dart';

const collaboraTemplateField = 'initialfile_filemanager';

/// Validates the add form before approval and again before uploading to its draft area.
void checkCollaboraUpload(Formular form, String filename) {
  final format = form.form.querySelector('select[name="format"]');
  final upload = format?.querySelector('option[value="upload"]');
  if (upload == null || format!.attributes.containsKey('disabled') ||
      upload.attributes.containsKey('disabled')) {
    throw MoodleFehler('Im Collabora-Formular fehlt das Format für den Datei-Upload. Nichts angelegt.');
  }
  final manager = form.bereiche[collaboraTemplateField];
  final item = wertIn(form.felder, collaboraTemplateField);
  if (manager == null || item == null || (int.tryParse(item) ?? 0) <= 0 || '${manager['itemid']}' != item) {
    throw MoodleFehler('Im Collabora-Formular fehlt der Entwurfsbereich der Vorlagendatei. Nichts angelegt.');
  }
  if (form.seite.upload == null || form.seite.kontext == null) {
    throw MoodleFehler('Im Collabora-Formular fehlt die Upload-Quelle oder ihr Kontext. Nichts angelegt.');
  }
  if (form.form.querySelector('input[name="submitbutton2"], button[name="submitbutton2"]') == null) {
    throw MoodleFehler('Im Collabora-Formular fehlt „Speichern und zum Kurs“. Nichts angelegt.');
  }
  final types = manager['accepted_types'];
  final extension = p.extension(filename).toLowerCase();
  if (types != '*' && (types is! List || !types.any((type) =>
      type == '*' || type is String && type.toLowerCase() == extension))) {
    throw MoodleFehler('Das Collabora-Formular erlaubt den Dateityp der Vorlagendatei nicht. Nichts angelegt.');
  }
}

/// mod_collabora replaces the add-only file manager with a static link to the
/// initial file on modedit. Compare it in memory and leave the document view closed.
Future<bool> collaboraTemplateMatches(
  MoodleZugang moodle,
  FormularGelesen saved,
  MapEntry<String, List<int>> template,
) async {
  final instanz = moodle.instanz;
  final context = Seitenangaben.aus(saved.seite).kontext;
  if (instanz == null || context == null) return false;
  final form = hauptformular(html.parse(saved.seite));
  final href = form?.querySelector('#fitem_id_initialfile a[href]')?.attributes['href'];
  if (href == null) return false;
  final path = moodlePfadAufgeloest(instanz, saved.ziel.adresse, href);
  if (path == null) return false;
  final uri = Uri.tryParse(path);
  if (uri == null) return false;
  final filePath = '/pluginfile.php/$context/mod_collabora/initial/0${template.key}';
  if ('/${uri.pathSegments.join('/')}' != filePath ||
      uri.hasQuery && (uri.queryParameters.length != 1 || uri.queryParameters['forcedownload'] != '1')) {
    return false;
  }
  final response = await moodle.lesen(path);
  return response.status == 200 && gleicheBytes(response.bytes, template.value);
}
