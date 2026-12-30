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

  Future<List<_PageListEntry>> pagesList() async {
    final data = await moodle.dienst(mootimeterPagesListService, {
      'pageid': 0,
      'cmid': cmid,
      'dataset': jsonEncode({'pageid': 0}),
    });
    if (data is! Map) {
      throw MoodleFehler('Mootimeter-Seitenliste hat ein unerwartetes Format.');
    }
    final rawPages = data['pages'];
    if (rawPages is! List) return const [];
    return [
      for (final p in rawPages)
        if (p is Map && p['pageid'] is int)
          (
            pageId: p['pageid'] as int,
            pageNumber: p['pagenumber'] is int ? p['pagenumber'] as int : 0,
            tool: p['tool'] is String ? p['tool'] as String : '',
            hidden: p['hidden'] == true,
            tooltip: p['tooltip'] is String ? p['tooltip'] as String : '',
          ),
    ];
  }

  Future<_PageState> pageDetails(_PageListEntry entry) async {
    final data = await moodle.dienst(mootimeterPageParamsService, {
      'pageid': entry.pageId,
      'cmid': cmid,
      'dataset': '',
    });
    if (data is! Map) {
      throw MoodleFehler(
        'Mootimeter-Seite ${entry.pageId} hat ein unerwartetes Format.',
      );
    }
    if (data['editing_settings_present'] != true) {
      throw MoodleFehler(
        'Mootimeter-Einstellungen der Seite ${entry.pageId} waren im '
        'Bearbeitungsmodus nicht abrufbar. Hat dieses Konto Moderatorrechte?',
      );
    }
    final rawOptions = data['options'];
    final options = <_OptionState>[
      if (rawOptions is List)
        for (final opt in rawOptions)
          if (opt is Map && opt['aoid'] is int)
            (
              id: opt['aoid'] as int,
              text: opt['text'] is String ? opt['text'] as String : '',
              isCorrect: opt['is_correct'] == true,
            ),
    ];
    final tool = data['tool'] is String && (data['tool'] as String).isNotEmpty
        ? data['tool'] as String
        : entry.tool;
    return (
      pageId: entry.pageId,
      pageNumber: entry.pageNumber,
      tool: tool,
      hidden: data['hidden'] is bool ? data['hidden'] as bool : entry.hidden,
      question: data['question'] is String ? data['question'] as String : '',
      anonymous: data['anonymous'] == true,
      anonymousLocked: data['anonymous_locked'] == true,
      visualization: data['visualization'] is int
          ? data['visualization'] as int
          : null,
      maxAnswers: data['max_answers'] is int ? data['max_answers'] as int : null,
      maxInputs: data['max_inputs'] is int ? data['max_inputs'] as int : null,
      allowDuplicates: data['allow_duplicates'] is bool
          ? data['allow_duplicates'] as bool
          : null,
      options: options,
      resultsVisible: data['results_visible'] == true,
      correctionVisible: data['correction_visible'] == true,
    );
  }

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

  Future<int> addNewPage(int instance, String tool) async {
    final data = await moodle.dienst(mootimeterAddPageService, {
      'tool': tool,
      'instance': instance,
    });
    if (data is! Map || data['pageid'] is! int || (data['pageid'] as int) < 1) {
      throw MoodleFehler(
        'Mootimeter hat beim Anlegen der Seite keine gültige Seitennummer geliefert.',
      );
    }
    return data['pageid'] as int;
  }

  Future<void> hidePage(int pageId) async {
    await moodle.dienst(mootimeterStorePageDetailsService, {
      'pageid': pageId,
      'inputname': 'visible',
      'inputvalue': '0',
      'thisDataset': '',
    });
  }

  Future<void> storeSetting(int pageId, String name, String value) async {
    await moodle.dienst(mootimeterStoreSettingService, {
      'pageid': pageId,
      'inputname': name,
      'inputvalue': value,
      'thisDataset': '',
    });
  }

  Future<int> newAnswerOption(int pageId) async {
    final data = await moodle.dienst(mootimeterQuizNewOptionService, {
      'pageid': pageId,
    });
    if (data is! Map || data['aoid'] is! int || (data['aoid'] as int) < 1) {
      throw MoodleFehler(
        'Mootimeter hat beim Anlegen der Antwortoption keine gültige Nummer geliefert.',
      );
    }
    return data['aoid'] as int;
  }

  Future<void> storeOptionText(int pageId, int aoid, String text) async {
    await moodle.dienst(mootimeterQuizStoreOptionTextService, {
      'pageid': pageId,
      'inputname': 'ao_text',
      'inputvalue': text,
      'thisDataset': jsonEncode({'aoid': aoid}),
    });
  }

  Future<void> storeOptionCorrect(int pageId, int aoid, bool isCorrect) async {
    await moodle.dienst(mootimeterQuizStoreOptionCorrectService, {
      'pageid': pageId,
      'inputname': 'ao_iscorrect',
      'inputvalue': isCorrect ? '1' : '0',
      'thisDataset': jsonEncode({'aoid': aoid}),
    });
  }

  Future<void> storeVisualization(int pageId, int visuId) async {
    await moodle.dienst(mootimeterQuizStoreVisualizationService, {
      'pageid': pageId,
      'visuid': visuId,
    });
  }
}
