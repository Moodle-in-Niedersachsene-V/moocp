// Die Kategorie „Druckaufbereitung“ der Einstellungen (E44): oben der Zustand
// auf der Moodle-Instanz, darunter das, was die Moodle-Administration braucht
// -- zwei Snippets zum Einfügen (HTML und CSS), gebaut aus Schulname, Logo,
// zwei Schriften und zwei Schaltern.
//
// Nichts davon wird gespeichert: Beim ersten Öffnen werden die Eingaben aus
// dem gelesen, was auf der Instanz steht; bis zum Schließen der Einstellungen
// hält sie [PrintPreparationInput], die der Einstellungsdialog besitzt, damit
// sie den Wechsel der Kategorie überstehen.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'datei_wahl_dialog.dart';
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

/// A chosen logo file: its name and content.
class LogoDatei {
  const LogoDatei(this.name, this.bytes);
  final String name;
  final List<int> bytes;
}

/// Lets the teacher pick the logo file; null if they cancel. May throw a
/// [FileSystemException] if the file cannot be read.
typedef LogoDateiWahl = Future<LogoDatei?> Function(BuildContext context);

Future<LogoDatei?> _logoDateiWaehlen(BuildContext context) async {
  final datei = await showDialog<File>(
    context: context,
    builder: (_) => const DateiWahlDialog(
      titel: 'Logo wählen',
      hinweis:
          'Wählen Sie das Schullogo als PNG, JPEG oder SVG, möglichst nicht größer als 50 KB. '
          'Es steht danach im Stylesheet von Moodle.',
      feldname: 'Bilddatei (.png, .jpg, .svg)',
      endungen: ['.png', '.jpg', '.jpeg', '.svg'],
      bestaetigen: 'Wählen',
    ),
  );
  if (datei == null) return null;
  return LogoDatei(p.basename(datei.path), await datei.readAsBytes());
}

/// One font of the snippet: what the teacher typed, the kind for an unknown
/// font, and the chain that results (editable by hand).
class FontChoice extends ChangeNotifier {
  FontChoice();

  String _query = '';
  bool _serif = false;
  String _chain = themeFontChain;

  /// The name in the suggestion field; empty means the font of the theme.
  String get query => _query;

  /// For a font moocp does not know: serif (true) or sans serif (false).
  bool get serif => _serif;

  /// The chain that goes into the CSS snippet.
  String get chain => _chain;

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

  /// Why the typed name is no font name; null if it is one (or empty).
  String? get queryError {
    final name = _query.trim();
    if (name.isEmpty || name == themeFontLabel || name == futuraFontLabel) {
      return null;
    }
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
    if (name.isEmpty || name == themeFontLabel || name == futuraFontLabel) return false;
    if (!isValidFontName(name) || genericFamilies.contains(name.toLowerCase())) return false;
    return !fontSuggestions.any((s) => s.name.toLowerCase() == name.toLowerCase());
  }
}

enum LogoMode { file, url }

/// Everything the teacher enters in the category. Owned by the settings
/// dialog, so it survives a change of category; nothing is saved.
class PrintPreparationInput extends ChangeNotifier {
  PrintPreparationInput() {
    body.addListener(_changed);
    head.addListener(_changed);
  }

  final FontChoice body = FontChoice();
  final FontChoice head = FontChoice();

  String schoolName = '';
  bool courseWithSection = true;
  bool askOrientation = true;
  LogoMode logoMode = LogoMode.file;
  String? fileName;
  LogoCheck? fileCheck;
  String? fileError;
  String urlText = '';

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
  Future<List<String>> installedFonts(Future<List<String>> Function() load) =>
      _installed ??= load();

  /// Takes up what the instance says, once and only while the teacher has
  /// not typed anything yet.
  void prefill(PrintPreparationState state) {
    if (_prefilled || _touched) return;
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
          if (check.accepted) {
            logoMode = LogoMode.file;
            fileCheck = check;
            fileName = 'Logo aus Moodle';
          }
        case LogoUrl():
          logoMode = LogoMode.url;
          urlText = logo.uri.toString();
        case null:
          break;
      }
      body.restore(css.bodyFont);
      head.restore(css.headFont);
    }
    _prefillRevision++;
    notifyListeners();
  }

  /// The logo as entered, or null while there is none (or it is refused).
  Logo? logo(Instanzadresse? instanz) => switch (logoMode) {
    LogoMode.file => fileCheck?.logo,
    LogoMode.url => checkLogoUrl(urlText, instanz).logo,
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

/// The content of the category „Druckaufbereitung“.
class PrintPreparationSection extends StatefulWidget {
  const PrintPreparationSection({
    super.key,
    required this.eingabe,
    required this.stand,
    required this.prueft,
    required this.vorlagenLaden,
    required this.schriftenLaden,
    this.zwischenablage = const Zwischenablage(mitHtml: false),
    this.erneutPruefen,
    this.themeStylesheet,
    this.instanz,
    this.nachUpdatesSuchen,
    this.logoDateiWaehlen = _logoDateiWaehlen,
  });

  final PrintPreparationInput eingabe;

  /// The verdict on the instance; null until the first check.
  final ValueListenable<PrintPreparationState?> stand;

  /// Whether a check runs just now.
  final ValueListenable<bool> prueft;

  /// Reads a template asset by its path.
  final Future<String> Function(String asset) vorlagenLaden;

  /// The fonts installed on this computer.
  final Future<List<String>> Function() schriftenLaden;
  final Zwischenablage zwischenablage;

  /// Checks the instance again; null without a login (no button then).
  final Future<void> Function()? erneutPruefen;

  /// The stylesheet path of the login page, for the hint where the CSS goes.
  final String? themeStylesheet;

  /// The instance, to tell a logo on it from one on another server.
  final Instanzadresse? instanz;

  /// Searches for a newer moocp; null if this moocp cannot search.
  final Future<void> Function()? nachUpdatesSuchen;
  final LogoDateiWahl logoDateiWaehlen;

  @override
  State<PrintPreparationSection> createState() => _PrintPreparationSectionState();
}

class _PrintPreparationSectionState extends State<PrintPreparationSection> {
  late final Future<({String js, String css})> _vorlagen = _laden();
  ({String js, String css})? _geladen;
  Object? _ladeFehler;
  List<String> _installiert = const [];

  /// The snippet text last copied, to show „Kopiert“ only while it is the
  /// one on screen.
  String? _kopiert;
  String? _kopierFehler;

  // Snippets are made again only when an input changed.
  int _gebautFuer = -1;
  ({String html, String css})? _gebaut;
  int _revision = 0;

  Future<({String js, String css})> _laden() async {
    final js = await widget.vorlagenLaden(printPreparationJsAsset);
    final css = await widget.vorlagenLaden(printPreparationCssAsset);
    return (js: js, css: css);
  }

  @override
  void initState() {
    super.initState();
    // Prefill before listening: the first build shows the values anyway.
    final s = widget.stand.value;
    if (s != null) widget.eingabe.prefill(s);
    widget.eingabe.addListener(_geaendert);
    widget.stand.addListener(_standGeaendert);
    widget.prueft.addListener(_geaendert);
    _vorlagen.then(
      (v) {
        if (mounted) setState(() => _geladen = v);
      },
      onError: (Object e) {
        if (mounted) setState(() => _ladeFehler = e);
      },
    );
    widget.eingabe.installedFonts(widget.schriftenLaden).then((liste) {
      if (mounted) setState(() => _installiert = liste);
    }, onError: (Object _) {});
  }

  @override
  void didUpdateWidget(PrintPreparationSection old) {
    super.didUpdateWidget(old);
    if (old.eingabe != widget.eingabe) {
      old.eingabe.removeListener(_geaendert);
      widget.eingabe.addListener(_geaendert);
      _revision++;
    }
    if (old.stand != widget.stand) {
      old.stand.removeListener(_standGeaendert);
      widget.stand.addListener(_standGeaendert);
    }
    if (old.prueft != widget.prueft) {
      old.prueft.removeListener(_geaendert);
      widget.prueft.addListener(_geaendert);
    }
  }

  @override
  void dispose() {
    widget.eingabe.removeListener(_geaendert);
    widget.stand.removeListener(_standGeaendert);
    widget.prueft.removeListener(_geaendert);
    super.dispose();
  }

  void _geaendert() {
    _revision++;
    if (mounted) setState(() {});
  }

  void _standGeaendert() {
    final s = widget.stand.value;
    if (s != null) widget.eingabe.prefill(s);
    _geaendert();
  }

  Future<void> _kopieren(String text) async {
    try {
      await widget.zwischenablage.ablegen(text);
      if (mounted) {
        setState(() {
          _kopiert = text;
          _kopierFehler = null;
        });
      }
    } on Object {
      if (mounted) {
        setState(() => _kopierFehler = 'Das Kopieren in die Zwischenablage ging nicht. Bitte noch einmal versuchen.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stand = widget.stand.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Zustand(
          stand: stand,
          prueft: widget.prueft.value,
          erneutPruefen: widget.erneutPruefen,
        ),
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
        if (stand != null && stand.status == PrintPreparationStatus.newer)
          _NeuerAlsMoocp(stand: stand, nachUpdatesSuchen: widget.nachUpdatesSuchen)
        else
          ..._eingaben(context),
      ],
    );
  }

  List<Widget> _eingaben(BuildContext context) {
    final eingabe = widget.eingabe;
    final logo = eingabe.logo(widget.instanz);
    final fehlt = <String>[
      if (!eingabe.schoolNameValid) 'Schulname',
      if (logo == null) 'Logo',
    ];
    final schriftenOk = eingabe.body.valid && eingabe.head.valid;
    return [
      const SizedBox(height: 16),
      _Schulname(eingabe: eingabe),
      const SizedBox(height: 16),
      _LogoWahl(
        eingabe: eingabe,
        instanz: widget.instanz,
        dateiWaehlen: widget.logoDateiWaehlen,
      ),
      const SizedBox(height: 16),
      _Schriften(eingabe: eingabe, installiert: _installiert),
      const SizedBox(height: 8),
      CheckboxListTile(
        key: const Key('druck-kopfzeile'),
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: eingabe.courseWithSection,
        onChanged: (v) => eingabe.edit(() => eingabe.courseWithSection = v ?? true),
        title: const Text('Kopfzeile: Kurs und Abschnitt zeigen'),
      ),
      CheckboxListTile(
        key: const Key('druck-ausrichtung'),
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: eingabe.askOrientation,
        onChanged: (v) => eingabe.edit(() => eingabe.askOrientation = v ?? true),
        title: const Text('Vor dem Druck nach Hochkant oder Quer fragen'),
      ),
      const SizedBox(height: 16),
      ..._snippets(context, logo, fehlt, schriftenOk),
    ];
  }

  ({String html, String css})? _snippetsBauen(Logo logo) {
    final v = _geladen;
    if (v == null) return null;
    if (_gebautFuer == _revision && _gebaut != null) return _gebaut;
    final e = widget.eingabe;
    final html = htmlSnippet(
      v.js,
      PrintPreparationValues(
        schoolName: e.schoolName.trim(),
        courseWithSection: e.courseWithSection,
        askOrientation: e.askOrientation,
        logo: logo,
      ),
    );
    final css = cssSnippet(v.css, logo, bodyFont: e.body.chain, headFont: e.head.chain);
    _gebautFuer = _revision;
    return _gebaut = (html: html, css: css);
  }

  List<Widget> _snippets(BuildContext context, Logo? logo, List<String> fehlt, bool schriftenOk) {
    final theme = Theme.of(context);
    if (_ladeFehler != null) {
      return [
        Text(
          'Die Vorlagen der Druckaufbereitung ließen sich nicht lesen; die Snippets können nicht erzeugt werden. '
          'Bitte moocp neu installieren.',
          style: TextStyle(color: theme.colorScheme.error),
        ),
      ];
    }
    final offen = [
      ...fehlt,
      if (!schriftenOk) 'gültige Schriften',
    ];
    if (offen.isNotEmpty || logo == null) {
      return [
        Text(
          'Die Snippets erscheinen, sobald ${offen.join(' und ')} ${offen.length > 1 ? 'angegeben sind' : 'angegeben ist'}.',
          key: const Key('druck-snippets-fehlen'),
          style: theme.textTheme.bodyMedium,
        ),
      ];
    }
    final gebaut = _snippetsBauen(logo);
    if (gebaut == null) {
      return const [Text('Die Snippets werden vorbereitet …')];
    }
    return [
      _Snippet(
        fieldKey: const Key('druck-html-snippet'),
        copyKey: const Key('druck-html-kopieren'),
        feedbackKey: const Key('druck-html-kopiert'),
        titel: 'HTML-Snippet',
        text: gebaut.html,
        hinweis: htmlPlacementHint(),
        kopiert: _kopiert == gebaut.html,
        onKopieren: () => _kopieren(gebaut.html),
      ),
      const SizedBox(height: 16),
      _Snippet(
        fieldKey: const Key('druck-css-snippet'),
        copyKey: const Key('druck-css-kopieren'),
        feedbackKey: const Key('druck-css-kopiert'),
        titel: 'CSS-Snippet',
        text: gebaut.css,
        hinweis: cssPlacementHint(widget.themeStylesheet),
        kopiert: _kopiert == gebaut.css,
        onKopieren: () => _kopieren(gebaut.css),
      ),
      if (_kopierFehler != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_kopierFehler!, style: TextStyle(color: theme.colorScheme.error)),
        ),
    ];
  }
}

/// The verdict at the top, in words and with an icon (never colour alone).
class _Zustand extends StatelessWidget {
  const _Zustand({required this.stand, required this.prueft, required this.erneutPruefen});

  final PrintPreparationState? stand;
  final bool prueft;
  final Future<void> Function()? erneutPruefen;

  static String _skript(ScriptFinding s) {
    if (!s.present) return 'Skript fehlt';
    if (s.multiple) return 'Skript mehrfach eingefügt (Versionen ${s.versions.join(', ')})';
    return 'Skript Version ${s.versions.single}';
  }

  static String _css(PrintPreparationState s) {
    final css = s.css;
    return css == null || !css.present ? 'Stylesheet fehlt' : 'Stylesheet Version ${css.version}';
  }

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
        'Unvollständig: ${s.cssChecked ? '${_skript(s.script)}, ${_css(s)}' : _skript(s.script)}; '
            'moocp bringt Version $n mit. Der Ausdruck kann dadurch fehlerhaft sein.',
      PrintPreparationStatus.newer =>
        'Neuer als moocp: Auf der Moodle-Instanz ist Version $x eingerichtet, diese moocp kennt nur Version $n.',
      PrintPreparationStatus.notSetUp =>
        'Nicht eingerichtet: Auf dieser Moodle-Instanz gibt es die Druckaufbereitung noch nicht.',
    };
    return s.cssChecked ? base : '$base Das Stylesheet war nicht prüfbar (${s.cssNote}); das Urteil beruht auf dem Skript allein.';
  }

  static IconData _icon(PrintPreparationState s) => switch (s.status) {
    PrintPreparationStatus.current => Icons.check_circle_outline,
    PrintPreparationStatus.notSetUp => Icons.info_outline,
    _ => Icons.warning_amber_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final s = stand;
    final String message;
    final IconData icon;
    if (prueft) {
      message = 'Wird geprüft …';
      icon = Icons.hourglass_empty;
    } else if (s == null) {
      message = 'Erst nach der Anmeldung bekannt: Ob die Druckaufbereitung eingerichtet ist, liest moocp von der Moodle-Seite.';
      icon = Icons.info_outline;
    } else {
      message = text(s);
      icon = _icon(s);
    }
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
                Expanded(child: Text(message, key: const Key('druck-zustand'))),
              ],
            ),
          ),
        ),
        if (erneutPruefen != null)
          OutlinedButton.icon(
            key: const Key('druck-erneut-pruefen'),
            onPressed: prueft ? null : () => unawaited(erneutPruefen!()),
            icon: const Icon(Icons.refresh),
            label: const Text('Erneut prüfen'),
          ),
      ],
    );
  }
}

/// Status „neuer“: no snippets, moocp must be updated first (E44).
class _NeuerAlsMoocp extends StatelessWidget {
  const _NeuerAlsMoocp({required this.stand, required this.nachUpdatesSuchen});

  final PrintPreparationState stand;
  final Future<void> Function()? nachUpdatesSuchen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        key: const Key('druck-neuer'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Erst moocp aktualisieren', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          const Text(
            'Die Druckaufbereitung auf der Moodle-Instanz ist neuer als die, die diese moocp kennt. '
            'Snippets dieser Version würden sie durch eine ältere ersetzen; deshalb zeigt moocp sie nicht. '
            'Der Ausdruck in Moodle ist davon nicht betroffen.',
          ),
          if (nachUpdatesSuchen != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton(
                key: const Key('druck-nach-updates'),
                onPressed: () => unawaited(nachUpdatesSuchen!()),
                child: const Text('Nach Updates suchen'),
              ),
            ),
        ],
      ),
    );
  }
}

class _Schulname extends StatefulWidget {
  const _Schulname({required this.eingabe});
  final PrintPreparationInput eingabe;

  @override
  State<_Schulname> createState() => _SchulnameState();
}

class _SchulnameState extends State<_Schulname> {
  late final TextEditingController _controller = TextEditingController(text: widget.eingabe.schoolName);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.eingabe;
    // A prefill that arrives while the field is shown.
    if (_controller.text != e.schoolName) _controller.text = e.schoolName;
    return TextField(
      key: const Key('druck-schulname'),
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

class _LogoWahl extends StatefulWidget {
  const _LogoWahl({required this.eingabe, required this.instanz, required this.dateiWaehlen});

  final PrintPreparationInput eingabe;
  final Instanzadresse? instanz;
  final LogoDateiWahl dateiWaehlen;

  @override
  State<_LogoWahl> createState() => _LogoWahlState();
}

class _LogoWahlState extends State<_LogoWahl> {
  late final TextEditingController _url = TextEditingController(text: widget.eingabe.urlText);

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _waehlen() async {
    final e = widget.eingabe;
    LogoDatei? datei;
    try {
      datei = await widget.dateiWaehlen(context);
    } on FileSystemException {
      if (!mounted) return;
      e.edit(() {
        e.fileCheck = null;
        e.fileName = null;
        e.fileError = 'Die Datei ließ sich nicht lesen.';
      });
      return;
    }
    if (datei == null || !mounted) return;
    final gewaehlt = datei;
    e.edit(() {
      e.fileName = gewaehlt.name;
      e.fileCheck = checkLogoFile(gewaehlt.bytes);
      e.fileError = e.fileCheck?.error;
    });
  }

  static String _groesse(int bytes) =>
      bytes >= 1024 ? '${(bytes / 1024).round()} KB' : '$bytes Byte';

  @override
  Widget build(BuildContext context) {
    final e = widget.eingabe;
    final theme = Theme.of(context);
    if (_url.text != e.urlText) _url.text = e.urlText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text('Logo (Pflicht)', style: theme.textTheme.titleSmall)),
        const SizedBox(height: 8),
        SegmentedButton<LogoMode>(
          key: const Key('druck-logo-art'),
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: LogoMode.file, label: Text('Bilddatei')),
            ButtonSegment(value: LogoMode.url, label: Text('Adresse (URL)')),
          ],
          selected: {e.logoMode},
          onSelectionChanged: (s) => e.edit(() => e.logoMode = s.single),
        ),
        const SizedBox(height: 8),
        if (e.logoMode == LogoMode.file) ..._datei(context) else ..._adresse(context),
      ],
    );
  }

  List<Widget> _datei(BuildContext context) {
    final e = widget.eingabe;
    final theme = Theme.of(context);
    final check = e.fileCheck;
    return [
      Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton.icon(
            key: const Key('druck-logo-waehlen'),
            onPressed: _waehlen,
            icon: const Icon(Icons.image_outlined),
            label: const Text('Bilddatei wählen …'),
          ),
          if (e.fileName != null && check != null && check.accepted)
            Text('${e.fileName} (${_groesse(check.logo!.bytes.length)})', key: const Key('druck-logo-name')),
        ],
      ),
      if (e.fileError != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _Meldung(
            key: const Key('druck-logo-fehler'),
            text: e.fileError!,
            icon: Icons.error_outline,
            farbe: theme.colorScheme.error,
          ),
        ),
      if (check != null)
        for (final w in check.warnings)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _Meldung(key: const Key('druck-logo-warnung'), text: w, icon: Icons.warning_amber_outlined),
          ),
      if (check != null && check.previewable)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Image.memory(
            Uint8List.fromList(check.logo!.bytes),
            key: const Key('druck-logo-vorschau'),
            height: 56,
            alignment: Alignment.centerLeft,
            fit: BoxFit.contain,
            semanticLabel: 'Vorschau des gewählten Logos',
            errorBuilder: (_, _, _) => const Text('Das Bild ließ sich nicht anzeigen.'),
          ),
        ),
      if (check != null && check.accepted && !check.previewable)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Für SVG-Dateien zeigt moocp keine Vorschau.'),
        ),
    ];
  }

  List<Widget> _adresse(BuildContext context) {
    final e = widget.eingabe;
    final theme = Theme.of(context);
    final check = checkLogoUrl(e.urlText, widget.instanz);
    final leer = e.urlText.trim().isEmpty;
    return [
      TextField(
        key: const Key('druck-logo-url'),
        controller: _url,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          labelText: 'Adresse des Logos (https://…)',
          helperText: 'Das Logo muss öffentlich erreichbar sein; moocp lädt es nicht.',
          helperMaxLines: 2,
          errorText: leer ? null : check.error,
          errorMaxLines: 3,
        ),
        onChanged: (t) => e.edit(() => e.urlText = t),
      ),
      if (check.privacyWarning != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _Meldung(
            key: const Key('druck-logo-datenschutz'),
            text: check.privacyWarning!,
            icon: Icons.privacy_tip_outlined,
            farbe: theme.colorScheme.onSurface,
          ),
        ),
    ];
  }
}

/// A message under a field: icon and words, never colour alone.
class _Meldung extends StatelessWidget {
  const _Meldung({super.key, required this.text, required this.icon, this.farbe});

  final String text;
  final IconData icon;
  final Color? farbe;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 18, color: farbe),
      const SizedBox(width: 8),
      Expanded(child: Text(text, style: farbe == null ? null : TextStyle(color: farbe))),
    ],
  );
}

class _Schriften extends StatelessWidget {
  const _Schriften({required this.eingabe, required this.installiert});

  final PrintPreparationInput eingabe;
  final List<String> installiert;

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
        _SchriftZeile(
          key: ValueKey('text-${eingabe.prefillRevision}'),
          fieldKey: 'druck-schrift-text',
          label: 'Schrift für Text',
          wahl: eingabe.body,
          installiert: installiert,
        ),
        const SizedBox(height: 16),
        _SchriftZeile(
          key: ValueKey('ueberschrift-${eingabe.prefillRevision}'),
          fieldKey: 'druck-schrift-ueberschrift',
          label: 'Schrift für Überschriften',
          wahl: eingabe.head,
          installiert: installiert,
        ),
      ],
    );
  }
}

class _SchriftZeile extends StatefulWidget {
  const _SchriftZeile({
    super.key,
    required this.fieldKey,
    required this.label,
    required this.wahl,
    required this.installiert,
  });

  final String fieldKey;
  final String label;
  final FontChoice wahl;
  final List<String> installiert;

  @override
  State<_SchriftZeile> createState() => _SchriftZeileState();
}

class _SchriftZeileState extends State<_SchriftZeile> {
  late final TextEditingController _kette = TextEditingController(text: widget.wahl.chain);

  @override
  void initState() {
    super.initState();
    widget.wahl.addListener(_geaendert);
  }

  @override
  void dispose() {
    widget.wahl.removeListener(_geaendert);
    _kette.dispose();
    super.dispose();
  }

  void _geaendert() {
    if (!mounted) return;
    // The chain was rebuilt from a typed name or a chosen kind.
    if (_kette.text != widget.wahl.chain) _kette.text = widget.wahl.chain;
    setState(() {});
  }

  List<String> _optionen(String eingabe) {
    final alle = <String>[
      themeFontLabel,
      futuraFontLabel,
      for (final s in fontSuggestions) s.name,
      ...widget.installiert,
    ];
    final gesehen = <String>{};
    final wanted = eingabe.trim().toLowerCase();
    return [
      for (final name in alle)
        if (gesehen.add(name.toLowerCase()) && (wanted.isEmpty || name.toLowerCase().contains(wanted))) name,
    ].take(80).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final w = widget.wahl;
    final chainError = w.chainError;
    final erste = firstFamily(w.chain);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Autocomplete<String>(
          initialValue: TextEditingValue(text: w.query),
          optionsBuilder: (v) => _optionen(v.text),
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
                  key: Key('${widget.fieldKey}-art'),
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
          key: Key('${widget.fieldKey}-kette'),
          controller: _kette,
          minLines: 1,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: 'Schriftkette (CSS)',
            helperText: 'Von moocp gebaut; für Fachleute bearbeitbar.',
            errorText: chainError,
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
                key: Key('${widget.fieldKey}-vorschau'),
                style: TextStyle(fontFamily: erste, fontSize: 16),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A snippet in a read-only, scrollable field with the button „Kopieren“ and
/// the hint where it goes.
class _Snippet extends StatefulWidget {
  const _Snippet({
    required this.fieldKey,
    required this.copyKey,
    required this.feedbackKey,
    required this.titel,
    required this.text,
    required this.hinweis,
    required this.kopiert,
    required this.onKopieren,
  });

  final Key fieldKey;
  final Key copyKey;
  final Key feedbackKey;
  final String titel;
  final String text;
  final String hinweis;
  final bool kopiert;
  final VoidCallback onKopieren;

  @override
  State<_Snippet> createState() => _SnippetState();
}

class _SnippetState extends State<_Snippet> {
  late final TextEditingController _controller = TextEditingController(text: widget.text);

  @override
  void didUpdateWidget(_Snippet old) {
    super.didUpdateWidget(old);
    if (_controller.text != widget.text) _controller.text = widget.text;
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
            Semantics(header: true, child: Text(widget.titel, style: theme.textTheme.titleSmall)),
            Semantics(
              label: '${widget.titel} kopieren',
              button: true,
              excludeSemantics: true,
              onTap: widget.onKopieren,
              child: OutlinedButton.icon(
                key: widget.copyKey,
                onPressed: widget.onKopieren,
                icon: const Icon(Icons.copy),
                label: const Text('Kopieren'),
              ),
            ),
            if (widget.kopiert)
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
        Text(widget.hinweis, style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        TextField(
          key: widget.fieldKey,
          controller: _controller,
          readOnly: true,
          minLines: 4,
          maxLines: 8,
          decoration: InputDecoration(labelText: widget.titel, border: const OutlineInputBorder()),
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
      ],
    );
  }
}
