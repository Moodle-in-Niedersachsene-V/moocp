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

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'moodle/instanzadresse.dart';
import 'plattform/zwischenablage.dart';
import 'print_preparation/logo.dart';
import 'print_preparation/snippets.dart';
import 'print_preparation/state.dart';
import 'print_preparation/section_input.dart';
export 'print_preparation/section_input.dart';
import 'print_preparation/section_logo.dart';
import 'print_preparation/section_fonts.dart';
import 'print_preparation/section_snippets.dart';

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
    this.pickLogoFile = druckPickLogoFile,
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
          DruckInputs(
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
class DruckInputs extends StatelessWidget {
  const DruckInputs({
    super.key,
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
        DruckLogoChoice(
          input: input,
          instance: instance,
          pickLogoFile: pickLogoFile,
          fetchMoodleLogo: fetchMoodleLogo,
        ),
        const SizedBox(height: 16),
        DruckFontsSection(input: input, installedFonts: installedFonts),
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
        DruckSnippetsBlock(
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

