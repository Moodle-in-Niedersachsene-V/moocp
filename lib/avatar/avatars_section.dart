// The category „Avatare“ of the settings: the pictures the teacher keeps for
// script templates of plugins (E51). Everything saves at once.

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../file_picker_dialog.dart';
import '../print_preparation_section.dart' show PickedLogoFile;
import 'avatar_image.dart';
import 'avatar_store.dart';

/// Lets the teacher pick a picture; null if they cancel.
typedef AvatarFilePicker = Future<PickedLogoFile?> Function(BuildContext context);

Future<PickedLogoFile?> _pickAvatarFile(BuildContext context) async {
  final file = await showDialog<File>(
    context: context,
    builder: (_) => const FilePickerDialog(
      title: 'Bild wählen',
      hint: 'JPEG, PNG oder WebP, am besten quadratisch. moocp verkleinert das Bild.',
      fieldLabel: 'Bilddatei (.png, .jpg, .webp)',
      extensions: ['.png', '.jpg', '.jpeg', '.webp'],
      confirmLabel: 'Wählen',
    ),
  );
  if (file == null) return null;
  return PickedLogoFile(p.basename(file.path), await file.length(), file.readAsBytes);
}

class AvatarsSection extends StatefulWidget {
  const AvatarsSection({super.key, required this.store, this.pickFile = _pickAvatarFile});

  final AvatarStore store;
  final AvatarFilePicker pickFile;

  @override
  State<AvatarsSection> createState() => _AvatarsSectionState();
}

class _AvatarsSectionState extends State<AvatarsSection> {
  String? _error;

  /// The bytes of a picked file; null if cancelled or refused.
  Future<({String name, List<int> bytes})?> _pick() async {
    setState(() => _error = null);
    try {
      final file = await widget.pickFile(context);
      if (file == null) return null;
      // Before reading: a huge file is not loaded into memory.
      if (file.sizeBytes > avatarInputMaxBytes) {
        _show('Die Datei ist zu groß (höchstens 5 MB).');
        return null;
      }
      return (name: file.name, bytes: await file.read());
    } on FileSystemException {
      _show('Die Datei lässt sich nicht lesen.');
      return null;
    }
  }

  void _show(String error) {
    if (mounted) setState(() => _error = error);
  }

  Future<void> _try(Future<void> Function() change) async {
    try {
      await change();
      if (mounted) setState(() {});
    } on AvatarRejected catch (e) {
      _show(e.message);
    } on FileSystemException {
      _show('Speichern ist nicht gelungen.');
    }
  }

  Future<String?> _askName(String title, {required String initial, String? current}) => showDialog<String>(
        context: context,
        builder: (_) => _NameDialog(store: widget.store, title: title, initial: initial, current: current),
      );

  Future<void> _add() async {
    final picked = await _pick();
    if (picked == null || !mounted) return;
    final suggestion = p.basenameWithoutExtension(picked.name);
    final name = await _askName('Name des Avatars',
        initial: suggestion.substring(0, suggestion.length.clamp(0, maxAvatarName)));
    if (name == null) return;
    await _try(() => widget.store.add(name, picked.bytes));
  }

  Future<void> _replace(Avatar avatar) async {
    final picked = await _pick();
    if (picked == null) return;
    await _try(() => widget.store.replaceImage(avatar.name, picked.bytes));
  }

  Future<void> _rename(Avatar avatar) async {
    final name = await _askName('Avatar umbenennen', initial: avatar.name, current: avatar.name);
    if (name == null) return;
    await _try(() async => widget.store.rename(avatar.name, name));
  }

  Future<void> _remove(Avatar avatar) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Avatar „${avatar.name}“ löschen?'),
        content: const Text('In Moodle schon eingebaute Bilder bleiben dort.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Löschen')),
        ],
      ),
    );
    if (yes != true) return;
    await _try(() async => widget.store.remove(avatar.name));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final avatars = widget.store.avatars;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Bilder für Chatfenster und andere Skripte von Plugins. Die KI erfährt nur den Namen; das Bild setzt '
          'moocp ein. Wählen Sie den Namen so, dass die KI ihn kennen darf.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (avatars.isEmpty) const Text('Noch kein Avatar angelegt.'),
        for (final a in avatars)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ClipOval(
                  child: Image.memory(a.png, width: 48, height: 48, fit: BoxFit.cover, gaplessPlayback: true),
                ),
                SizedBox(width: 200, child: Text(a.name)),
                TextButton(onPressed: () => _replace(a), child: const Text('Bild ersetzen …')),
                TextButton(onPressed: () => _rename(a), child: const Text('Umbenennen …')),
                TextButton(onPressed: () => _remove(a), child: const Text('Löschen …')),
              ],
            ),
          ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: avatars.length >= maxAvatars ? null : _add,
          child: const Text('Avatar hinzufügen …'),
        ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(error, style: TextStyle(color: theme.colorScheme.error)),
          ),
      ],
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.store, required this.title, required this.initial, this.current});

  final AvatarStore store;
  final String title;
  final String initial;
  final String? current;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.store.nameError(_name.text, current: widget.current);
    void confirm() {
      if (error == null) Navigator.pop(context, _name.text.trim());
    }

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 360,
        child: TextField(
          controller: _name,
          autofocus: true,
          decoration: InputDecoration(labelText: 'Name', errorText: error),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => confirm(),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(onPressed: error == null ? confirm : null, child: const Text('Speichern')),
      ],
    );
  }
}
