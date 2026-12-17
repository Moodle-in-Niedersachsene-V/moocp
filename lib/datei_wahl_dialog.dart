// Eingebauter Dateiwahl-Dialog (ohne fremdes File-Picker-Paket, wie PfadDialog
// in plugin_dialoge.dart): navigiert durch Ordner und wählt eine Datei mit einer
// der erlaubten Endungen aus. Benutzt für „Plugin aus Datei installieren“
// (E42, #438) und für das Logo der Druckaufbereitung (E44).

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'plattform/plattform.dart' show benutzerordner;

/// Wählt eine Datei; liefert beim Bestätigen die [File], sonst null.
class DateiWahlDialog extends StatefulWidget {
  const DateiWahlDialog({
    super.key,
    required this.titel,
    required this.endungen,
    required this.feldname,
    required this.bestaetigen,
    this.hinweis,
  });

  final String titel;

  /// Erlaubte Endungen mit Punkt, klein geschrieben (etwa `.zip`).
  final List<String> endungen;

  /// Beschriftung des Eingabefelds.
  final String feldname;

  /// Beschriftung des Knopfs zum Bestätigen.
  final String bestaetigen;

  final String? hinweis;

  @override
  State<DateiWahlDialog> createState() => _DateiWahlDialogState();
}

class _DateiWahlDialogState extends State<DateiWahlDialog> {
  static const _eintraegeHoechstens = 1000;
  final _eingabe = TextEditingController();
  String? _ordner;

  bool _passt(String pfad) {
    final klein = pfad.toLowerCase();
    return widget.endungen.any(klein.endsWith);
  }

  @override
  void initState() {
    super.initState();
    final heim = benutzerordner(Platform.environment);
    if (heim != null && Directory(heim).existsSync()) {
      _ordner = p.normalize(p.absolute(heim));
    }
  }

  @override
  void dispose() {
    _eingabe.dispose();
    super.dispose();
  }

  bool get _gueltig {
    final t = _eingabe.text.trim();
    return t.isNotEmpty && p.isAbsolute(t) && _passt(t) && File(t).existsSync();
  }

  @override
  Widget build(BuildContext context) {
    final ordner = _ordner;
    List<FileSystemEntity>? inhalt;
    if (ordner != null) {
      try {
        inhalt =
            Directory(ordner)
                .listSync(followLinks: false)
                .where((e) => e is Directory || (e is File && _passt(e.path)))
                .toList()
              ..sort((a, b) {
                if ((a is Directory) != (b is Directory)) return a is Directory ? -1 : 1;
                return p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase());
              });
      } on FileSystemException {
        inhalt = null;
      }
    }
    final eltern = ordner == null ? null : p.dirname(ordner);
    final hinweis = widget.hinweis;
    return AlertDialog(
      title: Text(widget.titel),
      content: SizedBox(
        width: 560,
        height: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hinweis != null) ...[
              Text(hinweis, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _eingabe,
              decoration: InputDecoration(
                labelText: widget.feldname,
                isDense: true,
                helperText: _eingabe.text.trim().isEmpty || _gueltig ? null : 'Diese Datei gibt es nicht.',
              ),
              onChanged: (t) => setState(() {
                final o = t.trim();
                if (p.isAbsolute(o) && Directory(o).existsSync()) _ordner = p.normalize(o);
              }),
            ),
            Row(
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  label: const Text('Übergeordneter Ordner'),
                  onPressed: eltern == null || eltern == ordner
                      ? null
                      : () => setState(() => _ordner = p.normalize(eltern)),
                ),
                Expanded(
                  child: Text(
                    ordner ?? '',
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(border: Border.all(color: Colors.black12)),
                child: inhalt == null
                    ? const Center(child: Text('Dieser Ordner lässt sich nicht lesen.'))
                    : ListView(
                        children: [
                          for (final e in inhalt.take(_eintraegeHoechstens))
                            ListTile(
                              dense: true,
                              leading: Icon(e is Directory ? Icons.folder : Icons.insert_drive_file_outlined, size: 20),
                              title: Text(p.basename(e.path)),
                              selected: p.equals(e.path, _eingabe.text.trim()),
                              onTap: () => e is Directory
                                  ? setState(() => _ordner = p.normalize(e.path))
                                  : setState(() => _eingabe.text = e.path),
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
          onPressed: _gueltig ? () => Navigator.pop(context, File(p.normalize(_eingabe.text.trim()))) : null,
          child: Text(widget.bestaetigen),
        ),
      ],
    );
  }
}
