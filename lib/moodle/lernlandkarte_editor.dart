// The map editor of mod_learningmap, taken from the teacher's instance for the
// map prototype (lernlandkarte_prototyp.dart). moocp ships no copy of it; the
// inline mount that stands in for the Moodle form is assets/kartenprototyp/map_editor.js.
//
// Revision -1 is Moodle's developer mode of requirejs.php: it answers with just
// the one module, whatever the instance's cache settings are. With the real
// revision it would answer with one bundle of all modules of all plugins.

import 'moodle_zugang.dart';

/// The modules of the editor, in the order they are defined in: a module after
/// those it depends on.
const mapEditorModules = ['placestore', 'learningmap'];

String mapEditorModulePath(String module) => '/lib/requirejs.php/-1/mod_learningmap/$module.js';

/// What the inline mount provides for the editor's dependencies.
const _dependencies = {
  'placestore': {'exports'},
  'learningmap': {'exports', 'core/notification', 'core/templates', 'mod_learningmap/placestore', 'core/str'},
};

/// The elements of the form the editor looks up. The inline mount has those it needs;
/// the others (colours, advanced settings, file picker) the editor does without.
const _formIds = {
  'id_svgcode',
  'id_backgroundfile_fieldset',
  'placesGroup',
  'pathsGroup',
  'learningmap-editor-map',
  'learningmap-activity-setting',
  'learningmap-activity-selector',
  'learningmap-activity-starting',
  'learningmap-activity-target',
  'learningmap-activity-hidden-warning',
  'learningmap-advanced-settings',
  'learningmap-advanced-settings-close',
  'learningmap-advanced-settings-icon',
  'learningmap-background-image',
};

/// What the inline mount uses of the two modules; without it, it does not work.
const _needed = {
  'placestore': ['loadJSON', 'getPlacestore'],
  'learningmap': ['learningmap-editor-map', 'id_svgcode', 'placesGroup', 'pathsGroup'],
};

/// The editor does not fit; [message] names neither the instance nor the course,
/// so it can go into an issue.
class MapEditorUnfit implements Exception {
  MapEditorUnfit(this.message);
  final String message;
}

/// The sources of [mapEditorModules] from the instance.
Future<List<String>> loadMapEditor(MoodleZugang moodle) async {
  final sources = <String>[];
  for (final module in mapEditorModules) {
    final Antwort answer;
    try {
      answer = await moodle.lesen(mapEditorModulePath(module));
    } on MoodleAbgebrochen {
      rethrow;
    } on MoodleFehler {
      throw MapEditorUnfit('Das Modul mod_learningmap/$module ließ sich nicht laden.');
    }
    if (answer.status != 200) {
      throw MapEditorUnfit('Das Modul mod_learningmap/$module ließ sich nicht laden (HTTP ${answer.status}).');
    }
    // The source map comment names the instance's address.
    final source = answer.text.replaceAll(RegExp(r'//# sourceMappingURL=\S*'), '');
    checkMapEditorModule(module, source);
    sources.add(source);
  }
  return sources;
}

/// Whether [source] is the module the inline mount was made for, as far as its
/// text tells. What only shows when it runs, the inline mount reports itself.
void checkMapEditorModule(String module, String source) {
  Never unfit(String what) => throw MapEditorUnfit('Das Modul mod_learningmap/$module passt nicht zum Adapter: $what.');

  final definition = RegExp('define\\(\\s*["\']mod_learningmap/$module["\']\\s*,\\s*\\[([^\\]]*)\\]')
      .firstMatch(source);
  if (definition == null) unfit('es ist kein AMD-Modul dieses Namens');
  final wanted = RegExp('["\']([^"\']+)["\']').allMatches(definition[1]!).map((m) => m[1]!);
  for (final dependency in wanted) {
    if (!_dependencies[module]!.contains(dependency)) unfit('es braucht $dependency');
  }
  for (final match in RegExp('getElementById\\(["\']([\\w-]+)["\']\\)').allMatches(source)) {
    if (!_formIds.contains(match[1])) unfit('es sucht das Element ${match[1]}');
  }
  for (final name in _needed[module]!) {
    if (!source.contains(name)) unfit('$name kommt nicht mehr vor');
  }
}
