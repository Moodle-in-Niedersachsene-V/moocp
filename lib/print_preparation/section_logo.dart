import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../moodle/instanzadresse.dart';
import 'logo.dart';
import 'section_input.dart';

class DruckLogoChoice extends StatelessWidget {
  const DruckLogoChoice({
    super.key,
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
