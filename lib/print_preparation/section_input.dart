import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import '../file_picker_dialog.dart';
import '../moodle/instanzadresse.dart';
import 'fonts.dart';
import 'logo.dart';
import 'snippets.dart';
import 'state.dart';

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

Future<PickedLogoFile?> druckPickLogoFile(BuildContext context) async {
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
    final text = state.css?.logoText;
    return text != null && instance != null ? moodleLogoOf(text, instance) : null;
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
