// Positivliste, Bereich Mootimeter (E3): enge AJAX-Dienste für mod_mootimeter.
//
// A1: mod_mootimeter_get_pagecontentparams wird ausschließlich mit leerem
// dataset ('') erlaubt. Andere dataset-Werte (z. B. r/o oder
// action=showresults/showansweroverview) liefern Antworten mit Klarnamen.
// Lösch- und Antwortdienste sind dauerhaft ausgeschlossen.
import 'dart:convert';

import 'erlaubt.dart';

const mootimeterPagesListService = 'mod_mootimeter_get_pages_list';
const mootimeterPageParamsService = 'mod_mootimeter_get_pagecontentparams';
const mootimeterAddPageService = 'mod_mootimeter_add_new_page';
const mootimeterStoreSettingService = 'mod_mootimeter_store_setting';
const mootimeterStorePageDetailsService = 'mod_mootimeter_store_page_details';
const mootimeterQuizNewOptionService = 'mootimetertool_quiz_new_answeroption';
const mootimeterQuizStoreOptionTextService =
    'mootimetertool_quiz_store_answeroption_text';
const mootimeterQuizStoreOptionCorrectService =
    'mootimetertool_quiz_store_answeroption_is_correct';
const mootimeterQuizStoreVisualizationService =
    'mootimetertool_quiz_store_visualizationtype';

/// Supported Mootimeter subplugin tool names.
const Set<String> mootimeterAllowedTools = {'poll', 'wordcloud', 'quiz'};

/// Supported visualization IDs for poll/quiz (1 pillar, 2 bar, 4 pie).
const Set<int> mootimeterAllowedVisualizations = {1, 2, 4};

/// Setting keys allowed for mod_mootimeter_store_setting.
const Set<String> mootimeterAllowedSettings = {
  'question',
  'anonymousmode',
  'maxanswersperuser',
  'maxinputsperuser',
  'allowduplicateanswers',
};

/// Writing Mootimeter services (for protocol classification).
const Set<String> mootimeterWriteServices = {
  mootimeterAddPageService,
  mootimeterStoreSettingService,
  mootimeterStorePageDetailsService,
  mootimeterQuizNewOptionService,
  mootimeterQuizStoreOptionTextService,
  mootimeterQuizStoreOptionCorrectService,
  mootimeterQuizStoreVisualizationService,
};

/// Services that report errors via an in-payload integer `code` (200 = ok,
/// 403/500 = error without Moodle's standard `error: true` flag).
const Set<String> mootimeterCodeServices = {
  mootimeterPagesListService,
  mootimeterPageParamsService,
  mootimeterStoreSettingService,
  mootimeterStorePageDetailsService,
  mootimeterQuizStoreOptionTextService,
  mootimeterQuizStoreOptionCorrectService,
  mootimeterQuizStoreVisualizationService,
};

bool _onlyKeys(Map a, Set<String> keys) =>
    a.length == keys.length && a.keys.every(keys.contains);

bool _positiveInt(Object? v) => v is int && v > 0;

bool _nonNegativeInt(Object? v) => v is int && v >= 0;

bool _nonNegativeNumericString(Object? v) =>
    v is String && RegExp(r'^\d+$').hasMatch(v);

bool _boolFlagString(Object? v) => v == '0' || v == '1';

bool _isAoidDataset(Object? v) {
  if (v is! String) return false;
  try {
    final decoded = jsonDecode(v);
    return decoded is Map &&
        decoded.length == 1 &&
        _positiveInt(decoded['aoid']);
  } catch (_) {
    return false;
  }
}

bool _isPageListDataset(Object? v, Object? pageid) {
  if (v is! String || !_nonNegativeInt(pageid)) return false;
  try {
    final decoded = jsonDecode(v);
    return decoded is Map &&
        decoded.length == 1 &&
        decoded['pageid'] == pageid;
  } catch (_) {
    return false;
  }
}

bool _validSettingValue(Object? name, Object? value) => switch (name) {
      'question' => value is String,
      'anonymousmode' => _boolFlagString(value),
      'maxanswersperuser' => _nonNegativeNumericString(value),
      'maxinputsperuser' => _nonNegativeNumericString(value),
      'allowduplicateanswers' => _boolFlagString(value),
      _ => false,
    };

/// Allowed Mootimeter AJAX services and their strict argument checks.
Map<String, bool Function(Map a)> mootimeterServices(PositivStand stand) => {
      mootimeterPagesListService: (a) =>
          _onlyKeys(a, {'pageid', 'cmid', 'dataset'}) &&
          _nonNegativeInt(a['pageid']) &&
          _positiveInt(a['cmid']) &&
          _isPageListDataset(a['dataset'], a['pageid']),
      // A1 narrow exception: dataset MUST be empty string so Moodle never
      // returns result pages or answer overviews with participant names.
      mootimeterPageParamsService: (a) =>
          _onlyKeys(a, {'pageid', 'cmid', 'dataset'}) &&
          _positiveInt(a['pageid']) &&
          _positiveInt(a['cmid']) &&
          a['dataset'] == '',
      mootimeterAddPageService: (a) =>
          _onlyKeys(a, {'tool', 'instance'}) &&
          mootimeterAllowedTools.contains(a['tool']) &&
          _positiveInt(a['instance']),
      mootimeterStoreSettingService: (a) =>
          _onlyKeys(a, {'pageid', 'inputname', 'inputvalue', 'thisDataset'}) &&
          _positiveInt(a['pageid']) &&
          mootimeterAllowedSettings.contains(a['inputname']) &&
          _validSettingValue(a['inputname'], a['inputvalue']) &&
          a['thisDataset'] == '',
      // Only hiding a page ('visible' -> '0') or setting its title; never
      // publishing a page or permuting arbitrary columns.
      mootimeterStorePageDetailsService: (a) =>
          _onlyKeys(a, {'pageid', 'inputname', 'inputvalue', 'thisDataset'}) &&
          _positiveInt(a['pageid']) &&
          a['thisDataset'] == '' &&
          ((a['inputname'] == 'visible' && a['inputvalue'] == '0') ||
              (a['inputname'] == 'title' && a['inputvalue'] is String)),
      mootimeterQuizNewOptionService: (a) =>
          _onlyKeys(a, {'pageid'}) && _positiveInt(a['pageid']),
      mootimeterQuizStoreOptionTextService: (a) =>
          _onlyKeys(a, {'pageid', 'inputname', 'inputvalue', 'thisDataset'}) &&
          _positiveInt(a['pageid']) &&
          a['inputname'] == 'ao_text' &&
          a['inputvalue'] is String &&
          _isAoidDataset(a['thisDataset']),
      mootimeterQuizStoreOptionCorrectService: (a) =>
          _onlyKeys(a, {'pageid', 'inputname', 'inputvalue', 'thisDataset'}) &&
          _positiveInt(a['pageid']) &&
          a['inputname'] == 'ao_iscorrect' &&
          _boolFlagString(a['inputvalue']) &&
          _isAoidDataset(a['thisDataset']),
      mootimeterQuizStoreVisualizationService: (a) =>
          _onlyKeys(a, {'pageid', 'visuid'}) &&
          _positiveInt(a['pageid']) &&
          mootimeterAllowedVisualizations.contains(a['visuid']),
    };
