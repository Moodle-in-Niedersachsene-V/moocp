import 'package:material_ui/material_ui.dart';
import 'fonts.dart';
import 'section_input.dart';

class DruckFontsSection extends StatelessWidget {
  const DruckFontsSection({super.key, required this.input, required this.installedFonts});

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
