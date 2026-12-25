import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../moodle/instanzadresse.dart';
import '../plattform/zwischenablage.dart';
import 'snippets.dart';
import 'section_input.dart';

/// The two snippets, once the inputs are complete. Each is built again only
/// when its own inputs changed: typing the school name must not make a logo of
/// up to 1 MB (more than a million characters as a data URI) go through the
/// CSS snippet again.
class DruckSnippetsBlock extends StatefulWidget {
  const DruckSnippetsBlock({
    super.key,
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
  State<DruckSnippetsBlock> createState() => _SnippetsBlockState();
}

class _SnippetsBlockState extends State<DruckSnippetsBlock> {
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
