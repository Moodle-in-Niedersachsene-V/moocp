// Boundary filter for mod_mootimeter AJAX responses (A1, E3).
//
// Runs directly inside MoodleDienst.aufrufen before any Mootimeter payload
// leaves the transport layer:
// - Checks the in-payload integer `code` (Mootimeter reports 403/500 inside
//   `data.code` without Moodle's standard `error: true` flag) and drops
//   `data.string` on errors (which may carry a PHP stack trace).
// - Strips `pagecontent` (which contains the logged-in account's own answers)
//   and every unused field from `mod_mootimeter_get_pagecontentparams`.
// - Keeps only configuration fields from `colsettings` and teacher toggle
//   booleans from `contentmenu`.

import 'dart:convert';

import 'moodle_antwort.dart';
import 'positivliste/mootimeter.dart';

final _toolFromIcon = RegExp(r'/mod/mootimeter/tools/([a-z0-9_]+)/pix/');
final _visuIdPattern = RegExp(r'^visualization_(\d+)$');

int? _asInt(Object? v) => switch (v) {
      int i => i,
      String s => int.tryParse(s.trim()),
      _ => null,
    };

bool _isChecked(Object? v) =>
    v is String && v.split(RegExp(r'\s+')).contains('checked');

bool _isDisabled(Object? v) =>
    v is String && v.split(RegExp(r'\s+')).contains('disabled');

void _checkCode(String service, Map<Object?, Object?> data) {
  final code = _asInt(data['code']);
  if (code == 403) throw DienstVerboten(service);
  if (code != 200) {
    throw MoodleFehler(
      '$service: Mootimeter meldete Fehlercode ${code ?? 'unbekannt'}.',
    );
  }
}

/// Filters a Mootimeter AJAX response at the transport boundary.
/// Returns `null` if [service] is not a Mootimeter code-checked service.
Object? filterMootimeterServiceResponse(String service, Object? data) {
  if (!mootimeterCodeServices.contains(service)) return null;
  if (data is! Map) {
    throw MoodleFehler('$service: unerwartete Antwort.');
  }
  _checkCode(service, data);

  if (service == mootimeterPagesListService) {
    return _filterPagesList(service, data['pagelist']);
  }
  if (service == mootimeterPageParamsService) {
    return _filterPageParams(service, data['pageparams']);
  }
  // Write services with code: 200 only return the verified status code.
  return const <String, Object?>{'code': 200};
}

Map<String, Object?> _filterPagesList(String service, Object? raw) {
  if (raw is! String) throw MoodleFehler('$service: pagelist fehlt.');
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    throw MoodleFehler('$service: pagelist ist kein gültiges JSON.');
  }
  if (decoded is! Map) throw MoodleFehler('$service: unerwartete pagelist.');

  final pages = <Map<String, Object?>>[];
  final rawList = decoded['pageslist'];
  if (rawList is List) {
    for (final item in rawList) {
      if (item is! Map) continue;
      final pageId = _asInt(item['pageid']);
      if (pageId == null || pageId < 1) continue;
      final icon = item['toolicon'] is String ? item['toolicon'] as String : '';
      final toolMatch = _toolFromIcon.firstMatch(icon);
      pages.add({
        'pageid': pageId,
        'pagenumber': _asInt(item['pagenumber']) ?? pages.length + 1,
        'tool': toolMatch?.group(1) ?? '',
        'hidden': (item['pageunvisible'] is String &&
            (item['pageunvisible'] as String).isNotEmpty),
        'tooltip': item['tooltip'] is String ? item['tooltip'] as String : '',
      });
    }
  }
  return {
    'cmid': _asInt(decoded['cmid']),
    'instance': _asInt(decoded['instance']),
    'isediting': decoded['isediting'] == true || decoded['isediting'] == 1,
    'pages': pages,
  };
}

Map<String, Object?> _filterPageParams(String service, Object? raw) {
  if (raw is! String) throw MoodleFehler('$service: pageparams fehlen.');
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    throw MoodleFehler('$service: pageparams sind kein gültiges JSON.');
  }
  if (decoded is! Map) throw MoodleFehler('$service: unerwartete pageparams.');

  // Deliberately ignore `pagecontent` (contains the logged-in user's own
  // answers in quiz/poll/wordcloud). Only extract teacher configuration from
  // `colsettings` and teacher toggle flags from `contentmenu`.
  final colsettings = decoded['colsettings'];
  final contentmenu = decoded['contentmenu'];

  bool? resultsVisible;
  bool? correctionVisible;
  if (contentmenu is Map) {
    final eye = contentmenu['icon-eye'];
    if (eye is Map && eye['icon'] is String) {
      resultsVisible = eye['icon'] == 'fa-eye';
    }
    final check = contentmenu['icon-check'];
    if (check is Map && check['icon'] is String) {
      correctionVisible = check['icon'] == 'fa-check-square-o';
    }
  }

  if (colsettings is! Map || colsettings.isEmpty) {
    return {
      'pageid': _asInt(decoded['pageid']),
      'editing_settings_present': false,
      'results_visible': ?resultsVisible,
      'correction_visible': ?correctionVisible,
    };
  }

  final template =
      colsettings['template'] is String ? colsettings['template'] as String : '';
  final isPoll = colsettings['ispoll'] == true;
  final tool = switch (template) {
    'mootimetertool_quiz/view_settings' => isPoll ? 'poll' : 'quiz',
    'mootimetertool_wordcloud/view_settings' => 'wordcloud',
    _ => '',
  };

  bool? hidden;
  final visEye = colsettings['page_visibility-eye'];
  if (visEye is Map && visEye['icon'] is String) {
    hidden = visEye['icon'] == 'fa-eye-slash';
  }

  final questionMap = colsettings['question'];
  final question = questionMap is Map && questionMap['mtm-input-value'] is String
      ? questionMap['mtm-input-value'] as String
      : '';

  final out = <String, Object?>{
    'pageid': _asInt(colsettings['pageid']) ?? _asInt(decoded['pageid']),
    'editing_settings_present': true,
    'tool': tool,
    'hidden': ?hidden,
    'question': question,
    'results_visible': ?resultsVisible,
    'correction_visible': ?correctionVisible,
  };

  if (tool == 'poll' || tool == 'quiz') {
    final options = <Map<String, Object?>>[];
    final rawOptions = colsettings['answeroptions'];
    if (rawOptions is List) {
      for (final opt in rawOptions) {
        if (opt is! Map) continue;
        final aoid = _asInt(opt['aoid']);
        if (aoid == null || aoid < 1) continue;
        options.add({
          'aoid': aoid,
          'text': opt['mtm-input-value'] is String
              ? opt['mtm-input-value'] as String
              : '',
          if (tool == 'quiz')
            'is_correct': _isChecked(opt['mtm-cb-without-label-checked']),
        });
      }
    }
    out['options'] = options;

    int? visualization;
    final rawVisu = colsettings['visualization'];
    if (rawVisu is List) {
      for (final v in rawVisu) {
        if (v is! Map || v['mtm-button-icon-active'] != true) continue;
        final id = v['mtm-button-icon-id'];
        if (id is String) {
          final m = _visuIdPattern.firstMatch(id);
          if (m != null) visualization = int.tryParse(m.group(1)!);
        }
      }
    }
    if (visualization != null) out['visualization'] = visualization;

    final maxAnswersMap = colsettings['maxanswers'];
    if (maxAnswersMap is Map) {
      out['max_answers'] = _asInt(maxAnswersMap['value']) ?? 1;
    }

    final anonMap = colsettings['anonymousmode'];
    if (anonMap is Map) {
      final checkedStr = anonMap['cb_with_label_checked'];
      out['anonymous'] = _isChecked(checkedStr);
      out['anonymous_locked'] =
          _isDisabled(checkedStr) || _isDisabled(anonMap['cb_with_label_disabled']);
    }
  } else if (tool == 'wordcloud') {
    final maxInputsMap = colsettings['maxinputsperuser'];
    if (maxInputsMap is Map) {
      out['max_inputs'] = _asInt(maxInputsMap['value']) ?? 0;
    }
    final settingsMap = colsettings['settings'];
    if (settingsMap is Map) {
      final dupMap = settingsMap['allowduplicateanswers'];
      if (dupMap is Map) {
        out['allow_duplicates'] = _isChecked(dupMap['cb_with_label_checked']);
      }
      final anonMap = settingsMap['anonymousmode'];
      if (anonMap is Map) {
        final checkedStr = anonMap['cb_with_label_checked'];
        out['anonymous'] = _isChecked(checkedStr);
        out['anonymous_locked'] = _isDisabled(checkedStr) ||
            _isDisabled(anonMap['cb_with_label_disabled']);
      }
    }
  }

  return out;
}
