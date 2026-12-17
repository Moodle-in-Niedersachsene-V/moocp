// A built-in file picker dialog (without a file picker package, like PfadDialog
// in plugin_dialoge.dart): browses folders and picks a file with one of the
// allowed extensions. Used for "install a plugin from a file" (E42) and for
// the logo of the print preparation (E44).

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'plattform/plattform.dart' show benutzerordner;

/// Picks a file; returns the [File] when confirmed, null otherwise.
class FilePickerDialog extends StatefulWidget {
  const FilePickerDialog({
    super.key,
    required this.title,
    required this.extensions,
    required this.fieldLabel,
    required this.confirmLabel,
    this.hint,
    this.enforceExtensions = true,
  });

  final String title;

  /// The extensions the list shows, with a dot, lower case (e.g. `.zip`).
  final List<String> extensions;

  /// Label of the input field.
  final String fieldLabel;

  /// Label of the confirm button.
  final String confirmLabel;

  final String? hint;

  /// Whether a typed path must end in one of [extensions] too. The list shows
  /// only such files either way; a caller that took any existing file before
  /// the dialog was shared (the plugin installation) passes false.
  final bool enforceExtensions;

  @override
  State<FilePickerDialog> createState() => _FilePickerDialogState();
}

class _FilePickerDialogState extends State<FilePickerDialog> {
  static const _maxEntries = 1000;
  final _input = TextEditingController();
  String? _folder;

  bool _matches(String filePath) {
    final lower = filePath.toLowerCase();
    return widget.extensions.any(lower.endsWith);
  }

  @override
  void initState() {
    super.initState();
    final home = benutzerordner(Platform.environment);
    if (home != null && Directory(home).existsSync()) {
      _folder = p.normalize(p.absolute(home));
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  /// Why the typed path cannot be confirmed; null if it can (or nothing is
  /// typed yet).
  String? get _problem {
    final t = _input.text.trim();
    if (t.isEmpty) return null;
    if (!p.isAbsolute(t) || !File(t).existsSync()) return 'Diese Datei gibt es nicht.';
    if (widget.enforceExtensions && !_matches(t)) {
      return 'Diese Datei hat nicht die Endung ${widget.extensions.join(' oder ')}.';
    }
    return null;
  }

  bool get _valid => _input.text.trim().isNotEmpty && _problem == null;

  @override
  Widget build(BuildContext context) {
    final folder = _folder;
    List<FileSystemEntity>? content;
    if (folder != null) {
      try {
        content =
            Directory(folder)
                .listSync(followLinks: false)
                .where((e) => e is Directory || (e is File && _matches(e.path)))
                .toList()
              ..sort((a, b) {
                if ((a is Directory) != (b is Directory)) return a is Directory ? -1 : 1;
                return p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase());
              });
      } on FileSystemException {
        content = null;
      }
    }
    final parent = folder == null ? null : p.dirname(folder);
    final hint = widget.hint;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 560,
        height: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hint != null) ...[
              Text(hint, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _input,
              decoration: InputDecoration(
                labelText: widget.fieldLabel,
                isDense: true,
                helperText: _problem,
              ),
              onChanged: (t) => setState(() {
                final o = t.trim();
                if (p.isAbsolute(o) && Directory(o).existsSync()) _folder = p.normalize(o);
              }),
            ),
            Row(
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  label: const Text('Übergeordneter Ordner'),
                  onPressed: parent == null || parent == folder
                      ? null
                      : () => setState(() => _folder = p.normalize(parent)),
                ),
                Expanded(
                  child: Text(
                    folder ?? '',
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(border: Border.all(color: Colors.black12)),
                child: content == null
                    ? const Center(child: Text('Dieser Ordner lässt sich nicht lesen.'))
                    : ListView(
                        children: [
                          for (final e in content.take(_maxEntries))
                            ListTile(
                              dense: true,
                              leading: Icon(e is Directory ? Icons.folder : Icons.insert_drive_file_outlined, size: 20),
                              title: Text(p.basename(e.path)),
                              selected: p.equals(e.path, _input.text.trim()),
                              onTap: () => e is Directory
                                  ? setState(() => _folder = p.normalize(e.path))
                                  : setState(() => _input.text = e.path),
                            ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(
          onPressed: _valid ? () => Navigator.pop(context, File(p.normalize(_input.text.trim()))) : null,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
