// The category "Druckaufbereitung" of the settings (E44): at the top the state
// on the Moodle instance, below it what the Moodle administration needs --
// two snippets to paste (HTML and CSS), built from school name, logo, two
// fonts and two switches.
//
// Nothing of it is saved: the first time the category opens, the inputs are
// read back from what is on the instance; until the settings close they are
// held by [PrintPreparationInput], which the settings dialog owns, so they
// survive a change of category.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'file_picker_dialog.dart';
import 'moodle/instanzadresse.dart';
import 'plattform/zwischenablage.dart';
import 'print_preparation/fonts.dart';
import 'print_preparation/logo.dart';
import 'print_preparation/snippets.dart';
import 'print_preparation/state.dart';

/// Where the templates live (pubspec assets).
const String printPreparationJsAsset = 'assets/druckaufbereitung/druckaufbereitung.js';
const String printPreparationCssAsset = 'assets/druckaufbereitung/druckaufbereitung.css';

/// The names of the two fixed entries of the font suggestions.
const String themeFontLabel = 'Schrift des Moodle-Themes';
const String futuraFontLabel = 'Futura-Stil';

/// A logo file the teacher picked: its name and size, and a way to read it.
/// The size is known before the content is read, so a file that is far too
/// large is refused without loading it into memory.
class PickedLogoFile {
  const PickedLogoFile(this.name, this.sizeBytes, this.read);

  final String name;
  final int sizeBytes;

  /// Reads the content; may throw a [FileSystemException].
  final Future<List<int>> Function() read;
}

/// Lets the teacher pick the logo file; null if they cancel. May throw a
/// [FileSystemException] if the file cannot be inspected.
typedef LogoFilePicker = Future<PickedLogoFile?> Function(BuildContext context);

Future<PickedLogoFile?> _pickLogoFile(BuildContext context) async {
  final file = await showDialog<File>(
    context: context,
    builder: (_) => const FilePickerDialog(
      title: 'Logo wählen',
      hint:
          'Wählen Sie das Schullogo als PNG, JPEG oder SVG, möglichst nicht größer als 50 KB. '
          'Es steht danach im Stylesheet von Moodle.',
      fieldLabel: 'Bilddatei (.png, .jpg, .svg)',
      extensions: ['.png', '.jpg', '.jpeg', '.svg'],
      confirmLabel: 'Wählen',
    ),
  );
  if (file == null) return null;
  return PickedLogoFile(p.basename(file.path), await file.length(), file.readAsBytes);
}

/// One font of the snippet: what the teacher typed, the kind for an unknown
/// font, and the chain that results (editable by hand).
class FontChoice extends ChangeNotifier {
  /// [futuraChain] is what "Futura-Stil" gives for this font (text or
  /// headings).
  FontChoice({required this.futuraChain});

  final String futuraChain;

  String _query = '';
  bool _serif = false;
  String _chain = themeFontChain;

  /// The name in the suggestion field; empty means the font of the theme.
  String get query => _query;

  /// For a font moocp does not know: serif (true) or sans serif (false).
  bool get serif => _serif;

  /// The chain that goes into the CSS snippet.
  String get chain => _chain;

  /// Whether [name] stands for a preset chain, not for a font name: empty
  /// (the theme font is the default), the theme label or the Futura label.
  static bool _isPreset(String name) => name.isEmpty || name == themeFontLabel || name == futuraFontLabel;

  /// Back to the default: the font of the Moodle theme.
  void reset() {
    _query = '';
    _serif = false;
    _chain = themeFontChain;
    notifyListeners();
  }

  /// Takes up a chain found on the instance: the two known chains show under
  /// their name, any other valid chain under its first font, an invalid one
  /// falls back to the theme font.
  void restore(String? found) {
    _serif = false;
    if (found == null) {
      reset();
      return;
    }
    if (isThemeFontChain(found)) {
      reset();
    } else if (isFuturaChain(found)) {
      _query = futuraFontLabel;
      _chain = futuraChain;
      notifyListeners();
    } else if (fontChainError(found) == null) {
      _query = firstFamily(found) ?? '';
      _chain = found;
      notifyListeners();
    } else {
      reset();
    }
  }

  void setQuery(String text) {
    _query = text;
    final name = text.trim();
    if (name.isEmpty || name == themeFontLabel) {
      _chain = themeFontChain;
    } else if (name == futuraFontLabel) {
      _chain = futuraChain;
    } else if (isValidFontName(name)) {
      _chain = buildFontChain(name, serif: _serif);
    }
    notifyListeners();
  }

  void setSerif(bool serif) {
    _serif = serif;
    final name = _query.trim();
    if (needsKind) _chain = buildFontChain(name, serif: serif);
    notifyListeners();
  }

  void setChain(String chain) {
    _chain = chain;
    notifyListeners();
  }

  /// Why the typed name is no font name; null if it is one (or a preset).
  String? get queryError {
    final name = _query.trim();
    if (_isPreset(name)) return null;
    return isValidFontName(name)
        ? null
        : 'Ein Schriftname darf nur Buchstaben, Ziffern, Leerzeichen, - _ und . enthalten.';
  }

  /// Why the chain cannot go into the snippet; null if it can.
  String? get chainError => fontChainError(_chain);

  bool get valid => queryError == null && chainError == null;

  /// Whether the typed font is unknown to moocp, so the kind (with or
  /// without serifs) decides the last family of the chain.
  bool get needsKind {
    final name = _query.trim();
    if (_isPreset(name)) return false;
    if (!isValidFontName(name) || genericFamilies.contains(name.toLowerCase())) return false;
    return !fontSuggestions.any((s) => s.name.toLowerCase() == name.toLowerCase());
  }
}

/// Where the logo comes from: a file, an address, or the logo of the Moodle
/// site in original resolution.
enum LogoMode { file, url, moodle }

/// Everything the teacher enters in the category. Owned by the settings
/// dialog, so it survives a change of category; nothing is saved.
class PrintPreparationInput extends ChangeNotifier {
  PrintPreparationInput() {
    body.addListener(_changed);
    head.addListener(_changed);
  }

  final FontChoice body = FontChoice(futuraChain: futuraBodyChain);
  final FontChoice head = FontChoice(futuraChain: futuraHeadChain);

  String schoolName = '';
  bool courseWithSection = true;
  bool askOrientation = true;
  LogoMode logoMode = LogoMode.file;
  String? fileName;

  /// The verdict on the chosen file; a file that could not be read or is too
  /// large is a [LogoRejected] too.
  LogoCheck? fileCheck;
  String urlText = '';

  /// The logo of the Moodle site in original resolution: the one the login
  /// page shows, else the one a CSS snippet already carries; null if neither.
  MoodleLogo? moodleLogo;
  Future<MoodleLogoCheck>? _moodleLogoCheck;

  /// The state the Moodle logo was last taken from: a new check ("Erneut
  /// prüfen") loads the logo again, a change of category does not.
  PrintPreparationState? _moodleLogoState;

  bool _prefilled = false;
  bool _touched = false;
  int _prefillRevision = 0;
  Future<List<String>>? _installed;

  /// Counts the prefills; a field that shows a value from outside is rebuilt
  /// when it changes.
  int get prefillRevision => _prefillRevision;

  bool get prefilled => _prefilled;

  void _changed() {
    _touched = true;
    notifyListeners();
  }

  /// Applies a change from the teacher: marks the input as touched.
  void edit(VoidCallback change) {
    change();
    _changed();
  }

  /// The fonts installed on this computer, asked once.
  Future<List<String>> installedFonts(Future<List<String>> Function() load) => _installed ??= load();

  /// The loaded Moodle logo for the preview, loaded once per logo.
  Future<MoodleLogoCheck> moodleLogoCheck(MoodleLogo logo, MoodleLogoFetcher fetch) =>
      _moodleLogoCheck ??= fetch(logo);

  /// The Moodle logo the stylesheet of [state] carries, if it is one of
  /// [instance] in original resolution.
  static MoodleLogo? _moodleLogoInCss(PrintPreparationState state, Instanzadresse? instance) {
    final logo = state.css?.logo;
    return logo is LogoUrl && instance != null ? moodleLogoOf(logo.uri, instance) : null;
  }

  /// Takes up what the instance says: the Moodle logo every time (the login
  /// page may show another one after "Erneut prüfen"), everything else once
  /// and only while the teacher has not typed anything yet. [instance] tells a
  /// Moodle logo in the stylesheet from any other address.
  void prefill(PrintPreparationState state, {Instanzadresse? instance}) {
    final cssMoodleLogo = _moodleLogoInCss(state, instance);
    // The logo the page shows now wins over one an older snippet carries.
    final next = state.moodleLogo ?? cssMoodleLogo;
    final logoChanged = next != moodleLogo;
    if (logoChanged) moodleLogo = next;
    if (logoChanged || !identical(state, _moodleLogoState)) _moodleLogoCheck = null;
    _moodleLogoState = state;
    if (_prefilled || _touched) {
      if (logoChanged) notifyListeners();
      return;
    }
    _prefilled = true;
    final script = state.script;
    if (script.present) {
      schoolName = script.schoolName ?? '';
      courseWithSection = script.courseWithSection;
      askOrientation = script.askOrientation;
    }
    final css = state.css;
    if (css != null && css.present) {
      final logo = css.logo;
      switch (logo) {
        case LogoFile():
          final check = checkLogoFile(logo.bytes);
          if (check is LogoAccepted) {
            logoMode = LogoMode.file;
            fileCheck = check;
            fileName = 'Logo aus Moodle';
          }
        case LogoUrl():
          logoMode = cssMoodleLogo != null ? LogoMode.moodle : LogoMode.url;
          urlText = logo.uri.toString();
        case null:
          if (moodleLogo != null) logoMode = LogoMode.moodle;
      }
      body.restore(css.bodyFont);
      head.restore(css.headFont);
    } else if (moodleLogo != null) {
      logoMode = LogoMode.moodle;
    }
    _prefillRevision++;
    notifyListeners();
  }

  /// The logo as entered, or null while there is none (or it is refused).
  Logo? logo(Instanzadresse? instance) => switch (logoMode) {
    LogoMode.file => switch (fileCheck) {
      LogoAccepted(:final logo) => logo,
      _ => null,
    },
    LogoMode.url => switch (checkLogoUrl(urlText, instance)) {
      UrlAccepted(:final logo) => logo,
      UrlRejected() => null,
    },
    // Also when moocp could not load it for the preview: the browser that
    // prints may reach it, and without it the print only lacks the logo.
    LogoMode.moodle => switch ((moodleLogo, instance)) {
      (final MoodleLogo logo, final Instanzadresse instance) => LogoUrl(logo.url(instance)),
      _ => null,
    },
  };

  bool get schoolNameValid {
    final n = schoolName.trim();
    return n.isNotEmpty && n.length <= maxSchoolName;
  }

  @override
  void dispose() {
    body.removeListener(_changed);
    head.removeListener(_changed);
    body.dispose();
    head.dispose();
    super.dispose();
  }
}

/// The content of the category "Druckaufbereitung".
class PrintPreparationSection extends StatefulWidget {
  const PrintPreparationSection({
    super.key,
    required this.input,
    required this.state,
    required this.checking,
    required this.loadTemplate,
    required this.loadFonts,
    this.clipboard = const Zwischenablage(mitHtml: false),
    this.recheck,
    this.themeStylesheet,
    this.instance,
    this.searchUpdates,
    this.pickLogoFile = _pickLogoFile,
    this.fetchMoodleLogo,
  });

  final PrintPreparationInput input;

  /// The verdict on the instance; null until the first check.
  final ValueListenable<PrintPreparationState?> state;

  /// Whether a check runs just now.
  final ValueListenable<bool> checking;

  /// Reads a template asset by its path.
  final Future<String> Function(String asset) loadTemplate;

  /// The fonts installed on this computer.
  final Future<List<String>> Function() loadFonts;
  final Zwischenablage clipboard;

  /// Checks the instance again; null without a login (no button then).
  final Future<void> Function()? recheck;

  /// The stylesheet path of the login page, for the hint where the CSS goes.
  final String? themeStylesheet;

  /// The instance, to tell a logo on it from one on another server.
  final Instanzadresse? instance;

  /// Searches for a newer moocp; null if this moocp cannot search.
  final Future<void> Function()? searchUpdates;
  final LogoFilePicker pickLogoFile;

  /// Loads the Moodle logo for the preview; null without a login.
  final MoodleLogoFetcher? fetchMoodleLogo;

  @override
  State<PrintPreparationSection> createState() => _PrintPreparationSectionState();
}

class _PrintPreparationSectionState extends State<PrintPreparationSection> {
  List<String> _installed = const [];

  @override
  void initState() {
    super.initState();
    // Prefill before listening: the first build shows the values anyway.
    final s = widget.state.value;
    if (s != null) widget.input.prefill(s, instance: widget.instance);
    widget.input.addListener(_changed);
    widget.state.addListener(_stateChanged);
    widget.checking.addListener(_changed);
    unawaited(_loadInstalledFonts());
  }

  Future<void> _loadInstalledFonts() async {
    try {
      final fonts = await widget.input.installedFonts(widget.loadFonts);
      if (mounted) setState(() => _installed = fonts);
    } on Object {
      // Without the list the settings offer the fixed suggestions only.
    }
  }

  @override
  void didUpdateWidget(PrintPreparationSection old) {
    super.didUpdateWidget(old);
    if (old.input != widget.input) {
      old.input.removeListener(_changed);
      widget.input.addListener(_changed);
    }
    if (old.state != widget.state) {
      old.state.removeListener(_stateChanged);
      widget.state.addListener(_stateChanged);
    }
    if (old.checking != widget.checking) {
      old.checking.removeListener(_changed);
      widget.checking.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.input.removeListener(_changed);
    widget.state.removeListener(_stateChanged);
    widget.checking.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _stateChanged() {
    final s = widget.state.value;
    if (s != null) widget.input.prefill(s, instance: widget.instance);
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = widget.state.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StateSummary(state: state, checking: widget.checking.value, recheck: widget.recheck),
        const SizedBox(height: 24),
        Semantics(
          header: true,
          child: Text('Für die Moodle-Administration', style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: 8),
        Text(
          'Die Druckaufbereitung lässt ausgedruckte Moodle-Seiten wie ein Arbeitsblatt aussehen: oben Kurs, '
          'Titel und Schullogo, unten Schule, Seite x/y und Datum. Eingerichtet wird sie einmal von der '
          'Moodle-Administration Ihrer Schule; moocp erzeugt dafür zwei Snippets zum Einfügen. '
          'moocp speichert die Angaben hier nicht, sondern liest sie beim Öffnen aus Moodle zurück.',
          style: theme.textTheme.bodySmall,
        ),
        if (state != null && state.status == PrintPreparationStatus.newer)
          _NewerThanMoocp(state: state, searchUpdates: widget.searchUpdates)
        else
          _Inputs(
            input: widget.input,
            instance: widget.instance,
            installedFonts: _installed,
            pickLogoFile: widget.pickLogoFile,
            fetchMoodleLogo: widget.fetchMoodleLogo,
            loadTemplate: widget.loadTemplate,
            clipboard: widget.clipboard,
            themeStylesheet: widget.themeStylesheet,
          ),
      ],
    );
  }
}

/// The verdict at the top, in words and with an icon (never colour alone).
class _StateSummary extends StatelessWidget {
  const _StateSummary({required this.state, required this.checking, required this.recheck});

  final PrintPreparationState? state;
  final bool checking;
  final Future<void> Function()? recheck;

  /// The sentence for the verdict.
  static String text(PrintPreparationState s) {
    final n = s.expected;
    final x = s.shownVersion;
    final base = switch (s.status) {
      PrintPreparationStatus.current => 'Eingerichtet: Version $x. moocp kennt Version $n.',
      PrintPreparationStatus.outdated =>
        'Veraltet: Auf der Moodle-Instanz ist Version $x eingerichtet, moocp bringt Version $n mit. '
            'Bitte die Moodle-Administration die neuen Snippets einfügen lassen.',
      PrintPreparationStatus.incomplete =>
        'Unvollständig: ${s.cssChecked ? '${scriptPart(s.script)}, ${cssPart(s)}' : scriptPart(s.script)}; '
            'moocp bringt Version $n mit. Der Ausdruck kann dadurch fehlerhaft sein.',
      PrintPreparationStatus.newer =>
        'Neuer als moocp: Auf der Moodle-Instanz ist Version $x eingerichtet, diese moocp kennt nur Version $n.',
      PrintPreparationStatus.notSetUp =>
        'Nicht eingerichtet: Auf dieser Moodle-Instanz gibt es die Druckaufbereitung noch nicht.',
    };
    return s.cssChecked
        ? base
        : '$base Das Stylesheet war nicht prüfbar (${s.cssNote}); das Urteil beruht auf dem Skript allein.';
  }

  static IconData _icon(PrintPreparationState s) => switch (s.status) {
    PrintPreparationStatus.current => Icons.check_circle_outline,
    PrintPreparationStatus.notSetUp => Icons.info_outline,
    _ => Icons.warning_amber_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final s = state;
    final String message;
    final IconData icon;
    if (checking) {
      message = 'Wird geprüft …';
      icon = Icons.hourglass_empty;
    } else if (s == null) {
      message = 'Erst nach der Anmeldung bekannt: Ob die Druckaufbereitung eingerichtet ist, liest moocp von der Moodle-Seite.';
      icon = Icons.info_outline;
    } else {
      message = text(s);
      icon = _icon(s);
    }
    final recheckNow = recheck;
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Semantics(
            liveRegion: true,
            container: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(message, key: const Key('print-state'))),
              ],
            ),
          ),
        ),
        if (recheckNow != null)
          OutlinedButton.icon(
            key: const Key('print-recheck'),
            onPressed: checking ? null : () => unawaited(recheckNow()),
            icon: const Icon(Icons.refresh),
            label: const Text('Erneut prüfen'),
          ),
      ],
    );
  }
}

/// Status "newer": no snippets, moocp must be updated first (E44).
class _NewerThanMoocp extends StatelessWidget {
  const _NewerThanMoocp({required this.state, required this.searchUpdates});

  final PrintPreparationState state;
  final Future<void> Function()? searchUpdates;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final search = searchUpdates;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        key: const Key('print-newer'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Erst moocp aktualisieren', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          const Text(
            'Die Druckaufbereitung auf der Moodle-Instanz ist neuer als die, die diese moocp kennt. '
            'Snippets dieser Version würden sie durch eine ältere ersetzen; deshalb zeigt moocp sie nicht. '
            'Der Ausdruck in Moodle ist davon nicht betroffen.',
          ),
          if (search != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton(
                key: const Key('print-search-updates'),
                onPressed: () => unawaited(search()),
                child: const Text('Nach Updates suchen'),
              ),
            ),
        ],
      ),
    );
  }
}

/// All inputs and, below them, the snippets.
class _Inputs extends StatelessWidget {
  const _Inputs({
    required this.input,
    required this.instance,
    required this.installedFonts,
    required this.pickLogoFile,
    required this.fetchMoodleLogo,
    required this.loadTemplate,
    required this.clipboard,
    required this.themeStylesheet,
  });

  final PrintPreparationInput input;
  final Instanzadresse? instance;
  final List<String> installedFonts;
  final LogoFilePicker pickLogoFile;
  final MoodleLogoFetcher? fetchMoodleLogo;
  final Future<String> Function(String asset) loadTemplate;
  final Zwischenablage clipboard;
  final String? themeStylesheet;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        _SchoolNameField(input: input),
        const SizedBox(height: 16),
        _LogoChoice(
          input: input,
          instance: instance,
          pickLogoFile: pickLogoFile,
          fetchMoodleLogo: fetchMoodleLogo,
        ),
        const SizedBox(height: 16),
        _FontsSection(input: input, installedFonts: installedFonts),
        const SizedBox(height: 8),
        CheckboxListTile(
          key: const Key('print-course-section'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: input.courseWithSection,
          onChanged: (v) => input.edit(() => input.courseWithSection = v ?? true),
          title: const Text('Kopfzeile: Kurs und Abschnitt zeigen'),
        ),
        CheckboxListTile(
          key: const Key('print-ask-orientation'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: input.askOrientation,
          onChanged: (v) => input.edit(() => input.askOrientation = v ?? true),
          title: const Text('Vor dem Druck nach Hochkant oder Quer fragen'),
        ),
        const SizedBox(height: 16),
        _SnippetsBlock(
          input: input,
          instance: instance,
          loadTemplate: loadTemplate,
          clipboard: clipboard,
          themeStylesheet: themeStylesheet,
        ),
      ],
    );
  }
}

/// The two snippets, once the inputs are complete. Each is built again only
/// when its own inputs changed: typing the school name must not make a logo of
/// up to 1 MB (more than a million characters as a data URI) go through the
/// CSS snippet again.
class _SnippetsBlock extends StatefulWidget {
  const _SnippetsBlock({
    required this.input,
    required this.instance,
    required this.loadTemplate,
    required this.clipboard,
    required this.themeStylesheet,
  });

  final PrintPreparationInput input;
  final Instanzadresse? instance;
  final Future<String> Function(String asset) loadTemplate;
  final Zwischenablage clipboard;
  final String? themeStylesheet;

  @override
  State<_SnippetsBlock> createState() => _SnippetsBlockState();
}

class _SnippetsBlockState extends State<_SnippetsBlock> {
  String? _jsTemplate;
  String? _cssTemplate;
  Object? _loadError;

  /// The snippet text last copied, to show "Kopiert" only while it is the one
  /// on screen.
  String? _copied;
  String? _copyError;

  (String, bool, bool)? _htmlKey;
  String? _html;
  (Object, String, String)? _cssKey;
  String? _css;
  String? _cssShown;

  @override
  void initState() {
    super.initState();
    unawaited(_loadTemplates());
  }

  Future<void> _loadTemplates() async {
    try {
      final js = await widget.loadTemplate(printPreparationJsAsset);
      final css = await widget.loadTemplate(printPreparationCssAsset);
      if (!mounted) return;
      setState(() {
        _jsTemplate = js;
        _cssTemplate = css;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  String _htmlSnippetFor(PrintPreparationInput input, String template) {
    final key = (input.schoolName.trim(), input.courseWithSection, input.askOrientation);
    if (key != _htmlKey || _html == null) {
      _html = htmlSnippet(
        template,
        PrintPreparationValues(
          schoolName: key.$1,
          courseWithSection: key.$2,
          askOrientation: key.$3,
        ),
      );
      _htmlKey = key;
    }
    return _html!;
  }

  /// A file logo is told apart by identity (its data URI is made once per
  /// object), an address by its text.
  String _cssSnippetFor(PrintPreparationInput input, Logo logo, String template) {
    final key = (logo is LogoFile ? logo : logo.cssValue, input.body.chain, input.head.chain);
    if (key != _cssKey || _css == null) {
      final css = cssSnippet(template, logo, bodyFont: input.body.chain, headFont: input.head.chain);
      _css = css;
      _cssShown = shortenDataUris(css);
      _cssKey = key;
    }
    return _css!;
  }

  Future<void> _copy(String text) async {
    try {
      await widget.clipboard.ablegen(text);
      if (mounted) {
        setState(() {
          _copied = text;
          _copyError = null;
        });
      }
    } on Object {
      if (mounted) {
        setState(() => _copyError = 'Das Kopieren in die Zwischenablage ging nicht. Bitte noch einmal versuchen.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final input = widget.input;
    if (_loadError != null) {
      return Text(
        'Die Vorlagen der Druckaufbereitung ließen sich nicht lesen; die Snippets können nicht erzeugt werden. '
        'Bitte moocp neu installieren.',
        style: TextStyle(color: theme.colorScheme.error),
      );
    }
    final logo = input.logo(widget.instance);
    final missing = [
      if (!input.schoolNameValid) 'Schulname',
      if (logo == null) 'Logo',
      if (!(input.body.valid && input.head.valid)) 'gültige Schriften',
    ];
    if (missing.isNotEmpty || logo == null) {
      return Text(
        'Die Snippets erscheinen, sobald ${missing.join(' und ')} ${missing.length > 1 ? 'angegeben sind' : 'angegeben ist'}.',
        key: const Key('print-snippets-missing'),
        style: theme.textTheme.bodyMedium,
      );
    }
    final jsTemplate = _jsTemplate;
    final cssTemplate = _cssTemplate;
    if (jsTemplate == null || cssTemplate == null) {
      return const Text('Die Snippets werden vorbereitet …');
    }
    final html = _htmlSnippetFor(input, jsTemplate);
    final css = _cssSnippetFor(input, logo, cssTemplate);
    final cssShown = _cssShown ?? css;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SnippetField(
          fieldKey: const Key('print-html-snippet'),
          copyKey: const Key('print-html-copy'),
          feedbackKey: const Key('print-html-copied'),
          title: 'HTML-Snippet',
          text: html,
          shownText: html,
          hint: htmlPlacementHint(),
          copied: _copied == html,
          onCopy: () => unawaited(_copy(html)),
        ),
        const SizedBox(height: 16),
        _SnippetField(
          fieldKey: const Key('print-css-snippet'),
          copyKey: const Key('print-css-copy'),
          feedbackKey: const Key('print-css-copied'),
          title: 'CSS-Snippet',
          text: css,
          shownText: cssShown,
          hint: '${cssPlacementHint(widget.themeStylesheet)}'
              '${cssShown == css ? '' : ' Das Logo ist hier gekürzt; „Kopieren“ legt das ganze Snippet ab.'}',
          copied: _copied == css,
          onCopy: () => unawaited(_copy(css)),
        ),
        if (_copyError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_copyError!, style: TextStyle(color: theme.colorScheme.error)),
          ),
      ],
    );
  }
}

class _SchoolNameField extends StatefulWidget {
  const _SchoolNameField({required this.input});
  final PrintPreparationInput input;

  @override
  State<_SchoolNameField> createState() => _SchoolNameFieldState();
}

class _SchoolNameFieldState extends State<_SchoolNameField> {
  late final TextEditingController _controller = TextEditingController(text: widget.input.schoolName);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.input;
    // A prefill that arrives while the field is shown.
    if (_controller.text != e.schoolName) _controller.text = e.schoolName;
    return TextField(
      key: const Key('print-school-name'),
      controller: _controller,
      maxLength: maxSchoolName,
      decoration: InputDecoration(
        labelText: 'Schulname (Pflicht)',
        helperText: 'Steht unten links auf jedem Blatt.',
        helperMaxLines: 2,
        errorText: e.schoolName.isNotEmpty && e.schoolName.trim().isEmpty ? 'Bitte einen Schulnamen eintragen.' : null,
      ),
      onChanged: (t) => e.edit(() => e.schoolName = t),
    );
  }
}

class _LogoChoice extends StatelessWidget {
  const _LogoChoice({
    required this.input,
    required this.instance,
    required this.pickLogoFile,
    required this.fetchMoodleLogo,
  });

  final PrintPreparationInput input;
  final Instanzadresse? instance;
  final LogoFilePicker pickLogoFile;
  final MoodleLogoFetcher? fetchMoodleLogo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final moodleAvailable = input.moodleLogo != null && instance != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text('Logo (Pflicht)', style: theme.textTheme.titleSmall)),
        const SizedBox(height: 8),
        SegmentedButton<LogoMode>(
          key: const Key('print-logo-mode'),
          showSelectedIcon: false,
          segments: [
            const ButtonSegment(value: LogoMode.file, label: Text('Bilddatei')),
            const ButtonSegment(value: LogoMode.url, label: Text('Adresse (URL)')),
            ButtonSegment(
              value: LogoMode.moodle,
              label: const Text('Moodle-Logo'),
              enabled: moodleAvailable || input.logoMode == LogoMode.moodle,
            ),
          ],
          selected: {input.logoMode},
          onSelectionChanged: (s) => input.edit(() => input.logoMode = s.single),
        ),
        const SizedBox(height: 8),
        switch (input.logoMode) {
          LogoMode.file => _LogoFileChoice(input: input, pickLogoFile: pickLogoFile),
          LogoMode.url => _LogoUrlChoice(input: input, instance: instance),
          LogoMode.moodle => _MoodleLogoChoice(input: input, instance: instance, fetchMoodleLogo: fetchMoodleLogo),
        },
        if (!moodleAvailable && input.logoMode != LogoMode.moodle)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              instance == null
                  ? 'Nach der Anmeldung kann moocp auch das Logo der Moodle-Seite in Originalauflösung verwenden.'
                  : 'Auf den Seiten, die moocp bei der Anmeldung liest, zeigt Moodle kein Logo; '
                        '„Moodle-Logo“ ist deshalb nicht wählbar.',
              key: const Key('print-moodle-logo-none'),
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

class _LogoFileChoice extends StatefulWidget {
  const _LogoFileChoice({required this.input, required this.pickLogoFile});

  final PrintPreparationInput input;
  final LogoFilePicker pickLogoFile;

  @override
  State<_LogoFileChoice> createState() => _LogoFileChoiceState();
}

class _LogoFileChoiceState extends State<_LogoFileChoice> {
  static String _size(int bytes) => bytes >= 1024 ? '${(bytes / 1024).round()} KB' : '$bytes Byte';

  Future<void> _pick() async {
    final e = widget.input;
    PickedLogoFile? picked;
    LogoCheck? check;
    try {
      picked = await widget.pickLogoFile(context);
      if (picked != null && picked.sizeBytes > logoMaxBytes) {
        // Refused by its size alone: the content is never read.
        check = logoTooLarge(picked.sizeBytes);
      } else if (picked != null) {
        check = checkLogoFile(await picked.read());
      }
    } on FileSystemException {
      check = const LogoRejected('Die Datei ließ sich nicht lesen.');
    }
    if (!mounted || check == null) return;
    final chosen = check;
    final name = picked?.name;
    e.edit(() {
      e.fileName = name;
      e.fileCheck = chosen;
    });
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.input;
    final theme = Theme.of(context);
    final check = e.fileCheck;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              key: const Key('print-logo-pick'),
              onPressed: () => unawaited(_pick()),
              icon: const Icon(Icons.image_outlined),
              label: const Text('Bilddatei wählen …'),
            ),
            if (e.fileName != null && check is LogoAccepted)
              Text('${e.fileName} (${_size(check.logo.bytes.length)})', key: const Key('print-logo-name')),
          ],
        ),
        switch (check) {
          LogoRejected(:final error) => Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _Message(
              key: const Key('print-logo-error'),
              text: error,
              icon: Icons.error_outline,
              color: theme.colorScheme.error,
            ),
          ),
          LogoAccepted(:final warnings, :final previewable, :final logo) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final w in warnings)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _Message(key: const Key('print-logo-warning'), text: w, icon: Icons.warning_amber_outlined),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: previewable
                    ? Image.memory(
                        Uint8List.fromList(logo.bytes),
                        key: const Key('print-logo-preview'),
                        height: 56,
                        alignment: Alignment.centerLeft,
                        fit: BoxFit.contain,
                        semanticLabel: 'Vorschau des gewählten Logos',
                        errorBuilder: (_, _, _) => const Text('Das Bild ließ sich nicht anzeigen.'),
                      )
                    : const Text('Für SVG-Dateien zeigt moocp keine Vorschau.'),
              ),
            ],
          ),
          null => const SizedBox.shrink(),
        },
      ],
    );
  }
}

class _LogoUrlChoice extends StatefulWidget {
  const _LogoUrlChoice({required this.input, required this.instance});

  final PrintPreparationInput input;
  final Instanzadresse? instance;

  @override
  State<_LogoUrlChoice> createState() => _LogoUrlChoiceState();
}

class _LogoUrlChoiceState extends State<_LogoUrlChoice> {
  late final TextEditingController _url = TextEditingController(text: widget.input.urlText);

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.input;
    final theme = Theme.of(context);
    if (_url.text != e.urlText) _url.text = e.urlText;
    final check = checkLogoUrl(e.urlText, widget.instance);
    final empty = e.urlText.trim().isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const Key('print-logo-url'),
          controller: _url,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: 'Adresse des Logos (https://…)',
            helperText: 'Das Logo muss öffentlich erreichbar sein; moocp lädt es nicht.',
            helperMaxLines: 2,
            errorText: switch (check) {
              UrlRejected(:final error) when !empty => error,
              _ => null,
            },
            errorMaxLines: 3,
          ),
          onChanged: (t) => e.edit(() => e.urlText = t),
        ),
        if (check case UrlAccepted(:final privacyWarning?))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _Message(
              key: const Key('print-logo-privacy'),
              text: privacyWarning,
              icon: Icons.privacy_tip_outlined,
              color: theme.colorScheme.onSurface,
            ),
          ),
      ],
    );
  }
}

/// The logo of the Moodle site in original resolution: which one, its
/// address, and a preview that moocp loads through the allowlist.
class _MoodleLogoChoice extends StatelessWidget {
  const _MoodleLogoChoice({required this.input, required this.instance, required this.fetchMoodleLogo});

  final PrintPreparationInput input;
  final Instanzadresse? instance;
  final MoodleLogoFetcher? fetchMoodleLogo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final logo = input.moodleLogo;
    final instance = this.instance;
    if (logo == null || instance == null) {
      return _Message(
        key: const Key('print-moodle-logo-missing'),
        text: 'moocp kennt kein Logo der Moodle-Seite. Bitte eine Bilddatei oder eine Adresse wählen.',
        icon: Icons.error_outline,
        color: theme.colorScheme.error,
      );
    }
    final fetch = fetchMoodleLogo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${logo.areaName} der Moodle-Seite in Originalauflösung. Es liegt auf Ihrer Moodle-Instanz; '
          'beim Drucken lädt der Browser es von dort.',
        ),
        const SizedBox(height: 4),
        SelectableText(
          logo.url(instance).toString(),
          key: const Key('print-moodle-logo-url'),
          style: theme.textTheme.bodySmall,
        ),
        if (fetch != null)
          FutureBuilder<MoodleLogoCheck>(
            future: input.moodleLogoCheck(logo, fetch),
            builder: (context, snapshot) => switch (snapshot.data) {
              null => const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Das Logo wird für die Vorschau geladen …'),
              ),
              MoodleLogoUnavailable(:final message) => Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _Message(
                  key: const Key('print-moodle-logo-error'),
                  text: '$message Die Snippets lassen sich trotzdem erzeugen. Erreicht der Browser das Logo '
                      'beim Drucken nicht, bleibt die Stelle für das Logo leer; gedruckt wird trotzdem.',
                  icon: Icons.warning_amber_outlined,
                ),
              ),
              MoodleLogoImage(:final warnings, :final previewable, :final bytes, :final heightPx) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final w in warnings)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: _Message(key: const Key('print-logo-warning'), text: w, icon: Icons.warning_amber_outlined),
                    ),
                  if (heightPx != null && warnings.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Das Bild ist $heightPx Pixel hoch.'),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: previewable
                        ? Image.memory(
                            Uint8List.fromList(bytes),
                            key: const Key('print-moodle-logo-preview'),
                            height: 56,
                            alignment: Alignment.centerLeft,
                            fit: BoxFit.contain,
                            semanticLabel: 'Vorschau des Moodle-Logos',
                            errorBuilder: (_, _, _) => const Text('Das Bild ließ sich nicht anzeigen.'),
                          )
                        : const Text('Für SVG-Dateien zeigt moocp keine Vorschau.'),
                  ),
                ],
              ),
            },
          ),
      ],
    );
  }
}

/// A message under a field: icon and words, never colour alone.
class _Message extends StatelessWidget {
  const _Message({super.key, required this.text, required this.icon, this.color});

  final String text;
  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 18, color: color),
      const SizedBox(width: 8),
      Expanded(child: Text(text, style: color == null ? null : TextStyle(color: color))),
    ],
  );
}

class _FontsSection extends StatelessWidget {
  const _FontsSection({required this.input, required this.installedFonts});

  final PrintPreparationInput input;
  final List<String> installedFonts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text('Schriften', style: theme.textTheme.titleSmall)),
        const SizedBox(height: 4),
        Text(
          'Die Schrift muss auf allen Rechnern installiert sein, an denen gedruckt wird; '
          'sonst druckt der Browser mit der Ersatzschrift. moocp bindet keine Schriften ein.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        _FontRow(
          key: ValueKey('body-${input.prefillRevision}'),
          fieldKey: 'print-font-body',
          label: 'Schrift für Text',
          choice: input.body,
          installedFonts: installedFonts,
        ),
        const SizedBox(height: 16),
        _FontRow(
          key: ValueKey('head-${input.prefillRevision}'),
          fieldKey: 'print-font-head',
          label: 'Schrift für Überschriften',
          choice: input.head,
          installedFonts: installedFonts,
        ),
      ],
    );
  }
}

class _FontRow extends StatefulWidget {
  const _FontRow({
    super.key,
    required this.fieldKey,
    required this.label,
    required this.choice,
    required this.installedFonts,
  });

  final String fieldKey;
  final String label;
  final FontChoice choice;
  final List<String> installedFonts;

  @override
  State<_FontRow> createState() => _FontRowState();
}

class _FontRowState extends State<_FontRow> {
  late final TextEditingController _chain = TextEditingController(text: widget.choice.chain);

  @override
  void initState() {
    super.initState();
    widget.choice.addListener(_changed);
  }

  @override
  void dispose() {
    widget.choice.removeListener(_changed);
    _chain.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    // The chain was rebuilt from a typed name or a chosen kind.
    if (_chain.text != widget.choice.chain) _chain.text = widget.choice.chain;
    setState(() {});
  }

  List<String> _options(String typed) {
    final all = <String>[
      themeFontLabel,
      futuraFontLabel,
      for (final s in fontSuggestions) s.name,
      ...widget.installedFonts,
    ];
    final seen = <String>{};
    final wanted = typed.trim().toLowerCase();
    return [
      for (final name in all)
        if (seen.add(name.toLowerCase()) && (wanted.isEmpty || name.toLowerCase().contains(wanted))) name,
    ].take(80).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final w = widget.choice;
    final first = firstFamily(w.chain);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Autocomplete<String>(
          initialValue: TextEditingValue(text: w.query),
          optionsBuilder: (v) => _options(v.text),
          onSelected: w.setQuery,
          fieldViewBuilder: (context, controller, focusNode, onSubmitted) => TextField(
            key: Key(widget.fieldKey),
            controller: controller,
            focusNode: focusNode,
            decoration: InputDecoration(
              labelText: widget.label,
              hintText: themeFontLabel,
              helperText: 'Vorgabe: $themeFontLabel. Ein Name darf auch frei getippt werden.',
              helperMaxLines: 2,
              errorText: w.queryError,
              errorMaxLines: 2,
              suffixIcon: const Icon(Icons.arrow_drop_down),
            ),
            onChanged: w.setQuery,
            onSubmitted: (_) => onSubmitted(),
          ),
          optionsViewBuilder: (context, onSelected, options) => Align(
            alignment: Alignment.topLeft,
            child: Material(
              elevation: 4,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240, maxWidth: 360),
                child: ListView.builder(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  itemCount: options.length,
                  itemBuilder: (context, i) {
                    final o = options.elementAt(i);
                    return ListTile(dense: true, title: Text(o), onTap: () => onSelected(o));
                  },
                ),
              ),
            ),
          ),
        ),
        if (w.needsKind)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Diese Schrift kennt moocp nicht. Welche Art ist sie?'),
                SegmentedButton<bool>(
                  key: Key('${widget.fieldKey}-kind'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('Ohne Serifen')),
                    ButtonSegment(value: true, label: Text('Mit Serifen')),
                  ],
                  selected: {w.serif},
                  onSelectionChanged: (s) => w.setSerif(s.single),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        TextField(
          key: Key('${widget.fieldKey}-chain'),
          controller: _chain,
          minLines: 1,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: 'Schriftkette (CSS)',
            helperText: 'Von moocp gebaut; für Fachleute bearbeitbar.',
            errorText: w.chainError,
            errorMaxLines: 3,
          ),
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          onChanged: w.setChain,
        ),
        const SizedBox(height: 4),
        Semantics(
          label: 'Vorschau der Schrift: So sieht es auf diesem Rechner aus',
          excludeSemantics: true,
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text('So sieht es auf diesem Rechner aus:', style: theme.textTheme.bodySmall),
              Text(
                'Arbeitsblatt 1 – Übung zu Größe und Gewicht',
                key: Key('${widget.fieldKey}-preview'),
                style: TextStyle(fontFamily: first, fontSize: 16),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A snippet in a read-only, scrollable field with the button "Kopieren" and
/// the hint where it goes. [text] is what the button copies; [shownText] is
/// what the field shows (the CSS snippet with its logo shortened).
class _SnippetField extends StatefulWidget {
  const _SnippetField({
    required this.fieldKey,
    required this.copyKey,
    required this.feedbackKey,
    required this.title,
    required this.text,
    required this.shownText,
    required this.hint,
    required this.copied,
    required this.onCopy,
  });

  final Key fieldKey;
  final Key copyKey;
  final Key feedbackKey;
  final String title;
  final String text;
  final String shownText;
  final String hint;
  final bool copied;
  final VoidCallback onCopy;

  @override
  State<_SnippetField> createState() => _SnippetFieldState();
}

class _SnippetFieldState extends State<_SnippetField> {
  late final TextEditingController _controller = TextEditingController(text: widget.shownText);

  @override
  void didUpdateWidget(_SnippetField old) {
    super.didUpdateWidget(old);
    if (_controller.text != widget.shownText) _controller.text = widget.shownText;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(header: true, child: Text(widget.title, style: theme.textTheme.titleSmall)),
            Semantics(
              label: '${widget.title} kopieren',
              button: true,
              excludeSemantics: true,
              onTap: widget.onCopy,
              child: OutlinedButton.icon(
                key: widget.copyKey,
                onPressed: widget.onCopy,
                icon: const Icon(Icons.copy),
                label: const Text('Kopieren'),
              ),
            ),
            if (widget.copied)
              Semantics(
                liveRegion: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.check, size: 18),
                    const SizedBox(width: 4),
                    Text('Kopiert', key: widget.feedbackKey),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(widget.hint, style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        TextField(
          key: widget.fieldKey,
          controller: _controller,
          readOnly: true,
          minLines: 4,
          maxLines: 8,
          decoration: InputDecoration(labelText: widget.title, border: const OutlineInputBorder()),
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
      ],
    );
  }
}
