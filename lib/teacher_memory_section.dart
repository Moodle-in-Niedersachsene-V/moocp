// The category „Was sich die KI merkt“ of the settings (E54): the consent, the
// remembered details and the operator lists. The AI tool may change the stored
// state while the page is open; typed text that has not been saved is never
// overwritten by that, and saving never overwrites a change unnoticed.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'einrichtung/school_selection.dart';
import 'protokoll.dart';
import 'teacher_memory.dart';

/// One text field and the stored text it was last filled with.
class _Field {
  _Field(this.stored);

  /// How the field shows the stored state.
  final String Function(TeacherMemory) stored;
  final controller = TextEditingController();
  String synced = '';

  bool get dirty => controller.text != synced;

  /// Whether the stored state changed under the teacher's unsaved input.
  bool conflicts(TeacherMemory memory) => dirty && stored(memory) != synced;

  void take(TeacherMemory memory) => controller.text = synced = stored(memory);
}

/// What the teacher has typed; the caller keeps it while the settings are
/// open, so it survives a change of category.
class TeacherMemoryForm extends ChangeNotifier {
  TeacherMemoryForm(this.store) {
    for (final field in _fields) {
      field.controller.addListener(notifyListeners);
    }
    store.addListener(_sync);
    _sync();
  }

  final TeacherMemoryStore store;
  final subjects = _Field((m) => m.subjects.join('\n'));
  final programs = _Field((m) => m.programs.join('\n'));
  final workStyle = _Field((m) => m.workStyle);
  List<_Field> get _fields => [subjects, programs, workStyle];

  TeacherMemory memory = const TeacherMemory();

  /// Set while the file cannot be read.
  String? damaged;

  /// Why the last action failed.
  String? error;

  bool get dirty => _fields.any((f) => f.dirty);
  bool get conflict => _fields.any((f) => f.conflicts(memory));

  void _sync() {
    try {
      memory = store.read();
      damaged = null;
    } on TeacherMemoryDamaged catch (x) {
      memory = const TeacherMemory();
      damaged = x.message;
    }
    for (final field in _fields) {
      if (!field.dirty || field.controller.text == field.stored(memory)) field.take(memory);
    }
    notifyListeners();
  }

  /// Runs [action] and keeps its failure for the page.
  void run(Protokoll log, void Function() action) {
    error = null;
    try {
      action();
    } on TeacherMemoryException catch (x) {
      error = x.message;
      log.eintrag(Art.fehler, 'Gemerkte Angaben nicht geändert (${x.runtimeType})');
    }
    _sync();
  }

  /// Saves only the fields the teacher changed, and nothing if one of them was
  /// changed elsewhere in the meantime.
  void save() {
    final changed = [for (final f in _fields) if (f.dirty) f];
    store.update((current) {
      if (changed.any((f) => f.conflicts(current))) {
        throw const TeacherMemoryException('Die Angaben wurden inzwischen geändert. Nichts wurde gespeichert.');
      }
      return current.withDetails(
        subjects: subjects.dirty ? subjects.controller.text.split('\n') : null,
        programs: programs.dirty ? programs.controller.text.split('\n') : null,
        workStyle: workStyle.dirty ? workStyle.controller.text : null,
      );
    });
    // What is stored now is what was typed, in its cleaned form.
    final stored = store.read();
    for (final f in changed) {
      f.take(stored);
    }
  }

  /// Drops the typed text in favour of the stored one.
  void takeStored() {
    for (final f in _fields) {
      f.take(memory);
    }
    error = null;
    notifyListeners();
  }

  /// The teacher keeps the typed text although the stored one changed.
  void saveAnyway(Protokoll log) => run(log, () {
    for (final f in _fields) {
      if (f.dirty) f.synced = f.stored(store.read());
    }
    save();
  });

  @override
  void dispose() {
    store.removeListener(_sync);
    for (final field in _fields) {
      field.controller.dispose();
    }
    super.dispose();
  }
}

class TeacherMemorySection extends StatelessWidget {
  const TeacherMemorySection({required this.form, required this.log, super.key});

  final TeacherMemoryForm form;
  final Protokoll log;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: form, builder: _content);

  Future<bool> _confirm(BuildContext context, String title, String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: SizedBox(width: 420, child: Text(text)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
            FilledButton(key: const Key('memory-confirm'), onPressed: () => Navigator.pop(c, true), child: const Text('Löschen')),
          ],
        ),
      ) ==
      true;

  Future<void> _discard(BuildContext context) async {
    if (!await _confirm(context, 'Datei löschen?', 'Alles, was sich moocp über Sie gemerkt hat, geht verloren.')) return;
    form.run(log, form.store.discard);
  }

  Future<void> _deleteAll(BuildContext context) async {
    final ok = await _confirm(
      context,
      'Alles löschen?',
      'Fächer, Bildungsgänge oder Berufe, Arbeitsweise und alle Operatorenlisten werden gelöscht. '
          'Das lässt sich nicht rückgängig machen. Ihre Antwort auf die Frage, ob sich moocp etwas merken darf, bleibt.',
    );
    if (!ok) return;
    form.run(log, () {
      form.store.update((m) => m.cleared());
      form.takeStored();
    });
  }

  Future<void> _deleteList(BuildContext context, OperatorList list) async {
    final ok = await _confirm(
      context,
      'Operatorenliste löschen?',
      '${list.subject} · ${_schoolType(list.schoolType)}, Stand ${list.asOf}',
    );
    if (!ok) return;
    form.run(
      log,
      () => form.store.update((m) {
        // Only the list the teacher saw, not one that replaced it meanwhile.
        if (m.operatorList(list.subject, list.schoolType)?.text != list.text) {
          throw const TeacherMemoryException('Die Liste wurde inzwischen geändert. Nichts wurde gelöscht.');
        }
        return m.withoutOperatorList(list.subject, list.schoolType);
      }),
    );
  }

  static String _schoolType(String id) => schoolTypeNames[id] ?? 'andere Schulform';

  Widget _content(BuildContext context, Widget? _) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final memory = form.memory;
    final damaged = form.damaged;
    final error = form.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Damit Sie nicht in jedem Kurs dasselbe sagen müssen, kann sich moocp merken, was bei Ihnen meist gleich '
          'bleibt. Gespeichert wird das nur auf diesem Rechner, für alle Kurse. Ihr KI-Werkzeug bekommt es beim '
          'Planen zu lesen. Bitte tragen Sie keine Namen ein und nichts über Lernende oder einzelne Klassen.',
          style: small,
        ),
        const SizedBox(height: 12),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(error, style: TextStyle(color: theme.colorScheme.error)),
          ),
        if (damaged != null) ...[
          Text('$damaged Sie bleibt unverändert, und moocp merkt sich nichts Neues.'),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('memory-discard'),
            onPressed: () => _discard(context),
            child: const Text('Datei löschen und neu beginnen …'),
          ),
        ] else ...[
          SwitchListTile(
            key: const Key('memory-consent'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Die KI darf sich Angaben merken'),
            subtitle: Text(
              switch (memory.consent) {
                MemoryConsent.ja => 'Eingeschaltet.',
                MemoryConsent.nein =>
                  'Ausgeschaltet. Die KI liest nichts von dem, was unten steht, und merkt sich nichts Neues.',
                MemoryConsent.ungefragt => 'Noch nicht entschieden. Die KI fragt Sie beim nächsten Planen.',
              },
            ),
            value: memory.consent == MemoryConsent.ja,
            onChanged: (on) => form.run(
              log,
              () => form.store.update((m) => m.withConsent(on ? MemoryConsent.ja : MemoryConsent.nein)),
            ),
          ),
          const SizedBox(height: 8),
          _Input('memory-subjects', form.subjects, 'Fächer', 'Eines je Zeile'),
          _Input('memory-programs', form.programs, 'Bildungsgänge oder Berufe', 'Eines je Zeile'),
          _Input('memory-work-style', form.workStyle, 'Wie Sie meistens arbeiten', 'Etwa: meist am Rechner, oft zu zweit'),
          if (form.conflict) ...[
            const Text('Die KI hat die Angaben geändert, während Sie geschrieben haben.'),
            Wrap(
              spacing: 8,
              children: [
                TextButton(onPressed: form.takeStored, child: const Text('Neuen Stand anzeigen')),
                TextButton(onPressed: () => form.saveAnyway(log), child: const Text('Meine Eingabe speichern')),
              ],
            ),
          ],
          OutlinedButton(
            key: const Key('memory-save'),
            onPressed: form.dirty && !form.conflict ? () => form.run(log, form.save) : null,
            child: const Text('Angaben speichern'),
          ),
          const SizedBox(height: 16),
          Text('Operatorenlisten', style: theme.textTheme.titleMedium),
          if (memory.operatorLists.isEmpty) Text('Keine.', style: small),
          for (final list in memory.operatorLists)
            ExpansionTile(
              key: ValueKey('memory-list-${list.schoolType}-${list.subject}'),
              tilePadding: EdgeInsets.zero,
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: Text('${list.subject} · ${_schoolType(list.schoolType)}'),
              subtitle: Text('Quelle: ${list.source} · Stand: ${list.asOf}'),
              children: [
                SelectableText(list.text),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _deleteList(context, list),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Diese Liste löschen …'),
                ),
              ],
            ),
          const SizedBox(height: 16),
          OutlinedButton(
            key: const Key('memory-delete-all'),
            onPressed: memory.hasContent ? () => _deleteAll(context) : null,
            child: const Text('Alles löschen …'),
          ),
        ],
      ],
    );
  }

}

class _Input extends StatelessWidget {
  const _Input(this.id, this.field, this.label, this.helper);

  final String id;
  final _Field field;
  final String label;
  final String helper;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      key: Key(id),
      controller: field.controller,
      minLines: 1,
      maxLines: 6,
      decoration: InputDecoration(labelText: label, helperText: helper, border: const OutlineInputBorder()),
    ),
  );
}
