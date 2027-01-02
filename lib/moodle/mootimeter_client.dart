part of 'mootimeter.dart';

typedef _PageListEntry = ({
  int pageId,
  int pageNumber,
  String tool,
  bool hidden,
  String tooltip,
});

typedef _OptionState = ({int id, String text, bool isCorrect});

typedef _PageState = ({
  int pageId,
  int pageNumber,
  String tool,
  bool hidden,
  String question,
  bool anonymous,
  bool anonymousLocked,
  int? visualization,
  int? maxAnswers,
  int? maxInputs,
  bool? allowDuplicates,
  List<_OptionState> options,
  bool resultsVisible,
  bool correctionVisible,
});

typedef _MootimeterActivity = ({
  Formular settings,
  int course,
  int instance,
});

const _visualizationToId = <String, int>{
  'saeulen': 1,
  'balken': 2,
  'torte': 4,
};

const _idToVisualization = <int, String>{
  1: 'saeulen',
  2: 'balken',
  4: 'torte',
};

const _visualizationLabels = <String, String>{
  'saeulen': 'Säulendiagramm',
  'balken': 'Balkendiagramm',
  'torte': 'Tortendiagramm',
};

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

/// Checks Mootimeter's in-payload integer `code` (403/500 without `error: true`)
/// and discards `string` (which may carry a PHP stack trace).
Map<Object?, Object?> _checkMootimeterCode(String service, Object? raw) {
  if (raw is! Map) {
    throw MoodleFehler('$service: unerwartete Antwort.');
  }
  final code = _asInt(raw['code']);
  if (code == 403) throw DienstVerboten(service);
  if (code != 200) {
    throw MoodleFehler(
      '$service: Mootimeter meldete Fehlercode ${code ?? 'unbekannt'}.',
    );
  }
  return raw;
}

List<_PageListEntry> _projectPagesList(Object? raw) {
  final data = _checkMootimeterCode(mootimeterPagesListService, raw);
  final rawListJson = data['pagelist'];
  if (rawListJson is! String) {
    throw MoodleFehler('$mootimeterPagesListService: pagelist fehlt.');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(rawListJson);
  } catch (_) {
    throw MoodleFehler(
      '$mootimeterPagesListService: pagelist ist kein gültiges JSON.',
    );
  }
  if (decoded is! Map) {
    throw MoodleFehler('$mootimeterPagesListService: unerwartete pagelist.');
  }
  final rawPages = decoded['pageslist'];
  if (rawPages is! List) return const [];
  final pages = <_PageListEntry>[];
  for (final item in rawPages) {
    if (item is! Map) continue;
    final pageId = _asInt(item['pageid']);
    if (pageId == null || pageId < 1) continue;
    final icon = item['toolicon'] is String ? item['toolicon'] as String : '';
    final toolMatch = _toolFromIcon.firstMatch(icon);
    pages.add((
      pageId: pageId,
      pageNumber: _asInt(item['pagenumber']) ?? pages.length + 1,
      tool: toolMatch?.group(1) ?? '',
      hidden: item['pageunvisible'] is String &&
          (item['pageunvisible'] as String).isNotEmpty,
      tooltip: item['tooltip'] is String ? item['tooltip'] as String : '',
    ));
  }
  return pages;
}

_PageState _projectPageState(_PageListEntry entry, Object? raw) {
  final data = _checkMootimeterCode(mootimeterPageParamsService, raw);
  final rawParamsJson = data['pageparams'];
  if (rawParamsJson is! String) {
    throw MoodleFehler('$mootimeterPageParamsService: pageparams fehlen.');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(rawParamsJson);
  } catch (_) {
    throw MoodleFehler(
      '$mootimeterPageParamsService: pageparams sind kein gültiges JSON.',
    );
  }
  if (decoded is! Map) {
    throw MoodleFehler('$mootimeterPageParamsService: unerwartete pageparams.');
  }

  // Deliberately ignore `pagecontent` (contains the logged-in user's own
  // answers in quiz/poll/wordcloud) and all unknown fields. Only extract
  // teacher configuration from `colsettings` and toggles from `contentmenu`.
  final colsettings = decoded['colsettings'];
  final contentmenu = decoded['contentmenu'];

  var resultsVisible = false;
  var correctionVisible = false;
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
    throw MoodleFehler(
      'Mootimeter-Einstellungen der Seite ${entry.pageId} waren im '
      'Bearbeitungsmodus nicht abrufbar. Hat dieses Konto Moderatorrechte?',
    );
  }

  final template =
      colsettings['template'] is String ? colsettings['template'] as String : '';
  final isPoll = colsettings['ispoll'] == true;
  final parsedTool = switch (template) {
    'mootimetertool_quiz/view_settings' => isPoll ? 'poll' : 'quiz',
    'mootimetertool_wordcloud/view_settings' => 'wordcloud',
    _ => '',
  };
  final tool = parsedTool.isNotEmpty ? parsedTool : entry.tool;

  bool? hidden;
  final visEye = colsettings['page_visibility-eye'];
  if (visEye is Map && visEye['icon'] is String) {
    hidden = visEye['icon'] == 'fa-eye-slash';
  }

  final questionMap = colsettings['question'];
  final question = questionMap is Map && questionMap['mtm-input-value'] is String
      ? questionMap['mtm-input-value'] as String
      : '';

  final options = <_OptionState>[];
  int? visualization;
  int? maxAnswers;
  int? maxInputs;
  bool? allowDuplicates;
  var anonymous = false;
  var anonymousLocked = false;

  if (parsedTool == 'poll' || parsedTool == 'quiz') {
    final rawOptions = colsettings['answeroptions'];
    if (rawOptions is List) {
      for (final opt in rawOptions) {
        if (opt is! Map) continue;
        final aoid = _asInt(opt['aoid']);
        if (aoid == null || aoid < 1) continue;
        options.add((
          id: aoid,
          text: opt['mtm-input-value'] is String
              ? opt['mtm-input-value'] as String
              : '',
          isCorrect: parsedTool == 'quiz' &&
              _isChecked(opt['mtm-cb-without-label-checked']),
        ));
      }
    }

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

    final maxAnswersMap = colsettings['maxanswers'];
    if (maxAnswersMap is Map) {
      maxAnswers = _asInt(maxAnswersMap['value']) ?? 1;
    }

    final anonMap = colsettings['anonymousmode'];
    if (anonMap is Map) {
      final checkedStr = anonMap['cb_with_label_checked'];
      anonymous = _isChecked(checkedStr);
      anonymousLocked = _isDisabled(checkedStr) ||
          _isDisabled(anonMap['cb_with_label_disabled']);
    }
  } else if (parsedTool == 'wordcloud') {
    final maxInputsMap = colsettings['maxinputsperuser'];
    if (maxInputsMap is Map) {
      maxInputs = _asInt(maxInputsMap['value']) ?? 0;
    }
    final settingsMap = colsettings['settings'];
    if (settingsMap is Map) {
      final dupMap = settingsMap['allowduplicateanswers'];
      if (dupMap is Map) {
        allowDuplicates = _isChecked(dupMap['cb_with_label_checked']);
      }
      final anonMap = settingsMap['anonymousmode'];
      if (anonMap is Map) {
        final checkedStr = anonMap['cb_with_label_checked'];
        anonymous = _isChecked(checkedStr);
        anonymousLocked = _isDisabled(checkedStr) ||
            _isDisabled(anonMap['cb_with_label_disabled']);
      }
    }
  }

  return (
    pageId: entry.pageId,
    pageNumber: entry.pageNumber,
    tool: tool,
    hidden: hidden ?? entry.hidden,
    question: question,
    anonymous: anonymous,
    anonymousLocked: anonymousLocked,
    visualization: visualization,
    maxAnswers: maxAnswers,
    maxInputs: maxInputs,
    allowDuplicates: allowDuplicates,
    options: options,
    resultsVisible: resultsVisible,
    correctionVisible: correctionVisible,
  );
}

int _projectNewPageId(Object? raw) {
  final id = raw is Map ? raw['pageid'] : null;
  if (id is! int || id < 1) {
    throw MoodleFehler(
      'Mootimeter hat beim Anlegen der Seite keine gültige Seitennummer geliefert.',
    );
  }
  return id;
}

int _projectNewOptionId(Object? raw) {
  final id = raw is Map ? raw['aoid'] : null;
  if (id is! int || id < 1) {
    throw MoodleFehler(
      'Mootimeter hat beim Anlegen der Antwortoption keine gültige Nummer geliefert.',
    );
  }
  return id;
}

class _MootimeterClient {
  _MootimeterClient(this.moodle, this.cmid);

  final MoodleZugang moodle;
  final int cmid;

  Future<_MootimeterActivity> activity() async {
    final form = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
    if (form.modul != 'mootimeter') {
      throw MoodleFehler(
        'cmid $cmid ist kein Mootimeter, sondern ${form.modul}.',
      );
    }
    final course = form.kurs;
    final instance = int.tryParse(wertIn(form.felder, 'instance') ?? '');
    if (course == null || instance == null || instance < 1) {
      throw MoodleFehler(
        'Mootimeter cmid $cmid liefert keine gültige Kurs- oder Instanznummer.',
      );
    }
    return (settings: form, course: course, instance: instance);
  }

  Future<List<_PageListEntry>> pagesList() => moodle.dienstProjiziert(
        mootimeterPagesListService,
        {
          'pageid': 0,
          'cmid': cmid,
          'dataset': jsonEncode({'pageid': 0}),
        },
        projizieren: _projectPagesList,
      );

  Future<_PageState> pageDetails(_PageListEntry entry) =>
      moodle.dienstProjiziert(
        mootimeterPageParamsService,
        {
          'pageid': entry.pageId,
          'cmid': cmid,
          'dataset': '',
        },
        projizieren: (raw) => _projectPageState(entry, raw),
      );

  /// Reads all (or one specific) page(s) while Moodle's editing mode is active.
  Future<({List<_PageListEntry> entries, Map<int, _PageState> pages})> readPages(
    int course, {
    int? pageId,
  }) =>
      whileEditing(moodle, course, (_) async {
        final entries = await pagesList();
        if (pageId != null && !entries.any((e) => e.pageId == pageId)) {
          throw MoodleFehler(
            'Seite $pageId gehört nicht zum Mootimeter cmid $cmid.',
          );
        }
        final targetEntries = pageId == null
            ? entries
            : entries.where((e) => e.pageId == pageId);
        final pages = <int, _PageState>{};
        for (final entry in targetEntries) {
          pages[entry.pageId] = await pageDetails(entry);
        }
        return (entries: entries, pages: pages);
      });

  Future<int> addNewPage(int instance, String tool) => moodle.dienstProjiziert(
        mootimeterAddPageService,
        {
          'tool': tool,
          'instance': instance,
        },
        projizieren: _projectNewPageId,
      );

  Future<void> hidePage(int pageId) => moodle.dienstProjiziert<void>(
        mootimeterStorePageDetailsService,
        {
          'pageid': pageId,
          'inputname': 'visible',
          'inputvalue': '0',
          'thisDataset': '',
        },
        projizieren: (raw) =>
            _checkMootimeterCode(mootimeterStorePageDetailsService, raw),
      );

  Future<void> storeSetting(int pageId, String name, String value) =>
      moodle.dienstProjiziert<void>(
        mootimeterStoreSettingService,
        {
          'pageid': pageId,
          'inputname': name,
          'inputvalue': value,
          'thisDataset': '',
        },
        projizieren: (raw) =>
            _checkMootimeterCode(mootimeterStoreSettingService, raw),
      );

  Future<int> newAnswerOption(int pageId) => moodle.dienstProjiziert(
        mootimeterQuizNewOptionService,
        {'pageid': pageId},
        projizieren: _projectNewOptionId,
      );

  Future<void> storeOptionText(int pageId, int aoid, String text) =>
      moodle.dienstProjiziert<void>(
        mootimeterQuizStoreOptionTextService,
        {
          'pageid': pageId,
          'inputname': 'ao_text',
          'inputvalue': text,
          'thisDataset': jsonEncode({'aoid': aoid}),
        },
        projizieren: (raw) =>
            _checkMootimeterCode(mootimeterQuizStoreOptionTextService, raw),
      );

  Future<void> storeOptionCorrect(int pageId, int aoid, bool isCorrect) =>
      moodle.dienstProjiziert<void>(
        mootimeterQuizStoreOptionCorrectService,
        {
          'pageid': pageId,
          'inputname': 'ao_iscorrect',
          'inputvalue': isCorrect ? '1' : '0',
          'thisDataset': jsonEncode({'aoid': aoid}),
        },
        projizieren: (raw) =>
            _checkMootimeterCode(mootimeterQuizStoreOptionCorrectService, raw),
      );

  Future<void> storeVisualization(int pageId, int visuId) =>
      moodle.dienstProjiziert<void>(
        mootimeterQuizStoreVisualizationService,
        {
          'pageid': pageId,
          'visuid': visuId,
        },
        projizieren: (raw) =>
            _checkMootimeterCode(mootimeterQuizStoreVisualizationService, raw),
      );
}
