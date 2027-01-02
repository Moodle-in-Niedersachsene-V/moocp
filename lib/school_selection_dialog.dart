// The query page for federal state and school types (E53): shown at the very
// start while there is no answer, and again to change it.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'einrichtung/school_selection.dart';
import 'freigabe_dialoge.dart' show imBrowserOeffnen;
import 'update/updateliste.dart' show herkuenfte;

/// Shows the page; null when the teacher leaves it with [cancelLabel].
Future<SchoolSelection?> showSchoolSelectionDialog(
  BuildContext context, {
  required String cancelLabel,
  SchoolSelection? initial,
}) => showDialog<SchoolSelection>(
  context: context,
  barrierDismissible: false,
  builder: (_) => SchoolSelectionDialog(initial: initial, cancelLabel: cancelLabel),
);

class SchoolSelectionDialog extends StatefulWidget {
  const SchoolSelectionDialog({required this.cancelLabel, this.initial, super.key});

  final String cancelLabel;
  final SchoolSelection? initial;

  @override
  State<SchoolSelectionDialog> createState() => _SchoolSelectionDialogState();
}

class _SchoolSelectionDialogState extends State<SchoolSelectionDialog> {
  late String? _state = widget.initial?.federalState;
  late final Set<String> _types = {...?widget.initial?.schoolTypes};

  SchoolSelection? get _selection {
    final state = _state;
    if (state == null) return null;
    final s = SchoolSelection(state, state == otherAnswer ? const {} : {..._types});
    return s.isComplete ? s : null;
  }

  /// What to say about a missing answer, null while nothing is missing.
  String? get _missingHint {
    final types = _types.contains(otherAnswer);
    if (_state != otherAnswer && !types) return null;
    final known = _state != otherAnswer && _types.any(schoolTypeNames.containsKey);
    return known
        ? 'Für die fehlende Schulform kommt kein Skill dazu. Die Ergänzung können Sie auf GitHub anregen.'
        : 'moocp läuft dann ohne Schulform-Skill. Die Ergänzung können Sie auf GitHub anregen.';
  }

  Widget _type(String id, String name) => CheckboxListTile(
    dense: true,
    visualDensity: const VisualDensity(vertical: -4),
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    value: _types.contains(id),
    onChanged: (on) => setState(() => on ?? false ? _types.add(id) : _types.remove(id)),
    title: Text(name),
  );

  Widget _stateChoice(String id, String name) => RadioListTile<String>(
    dense: true,
    visualDensity: const VisualDensity(vertical: -4),
    contentPadding: EdgeInsets.zero,
    value: id,
    title: Text(name),
  );

  @override
  Widget build(BuildContext context) {
    final heading = Theme.of(context).textTheme.titleSmall;
    final hint = _missingHint;
    final selection = _selection;
    return AlertDialog(
      title: const Text('Wo unterrichten Sie?'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Danach richtet sich, welche Skills Ihre KI-Werkzeuge bekommen. Ändern können Sie es '
                  'jederzeit in den Einstellungen unter „KI-Werkzeuge“.'),
              const SizedBox(height: 12),
              Text('Bundesland', style: heading),
              RadioGroup<String>(
                groupValue: _state,
                onChanged: (v) => setState(() => _state = v),
                child: Column(
                  children: [
                    for (final MapEntry(:key, :value) in federalStateNames.entries) _stateChoice(key, value),
                    _stateChoice(otherAnswer, 'Mein Bundesland fehlt'),
                  ],
                ),
              ),
              if (_state != null && _state != otherAnswer) ...[
                const SizedBox(height: 12),
                Text('Schulformen (mehrere möglich)', style: heading),
                for (final MapEntry(:key, :value) in schoolTypeNames.entries) _type(key, value),
                for (final name in schoolTypesNotYet)
                  CheckboxListTile(
                    dense: true,
                    visualDensity: const VisualDensity(vertical: -4),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: false,
                    onChanged: null,
                    title: Text('$name (zurzeit noch nicht dabei)'),
                  ),
                _type(otherAnswer, 'Meine Schulform fehlt'),
              ],
              if (hint != null) ...[
                const SizedBox(height: 8),
                Text(hint),
                TextButton.icon(
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Auf GitHub anregen'),
                  onPressed: () =>
                      unawaited(imBrowserOeffnen(Uri.parse('https://github.com/${herkuenfte.first}/issues'))),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(widget.cancelLabel)),
        FilledButton(
          key: const Key('schulauswahl-weiter'),
          onPressed: selection == null ? null : () => Navigator.pop(context, selection),
          child: const Text('Weiter'),
        ),
      ],
    );
  }
}
