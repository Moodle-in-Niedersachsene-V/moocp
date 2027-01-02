import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'frame_safe_rebuild.dart';
import 'plattform/zwischenablage.dart';
import 'protokoll.dart';

/// Das Protokoll im Fenster, der neueste Eintrag unten. Steht die Liste ganz
/// unten, folgt sie neuen Einträgen; wer hochscrollt, hält sie an, bis er
/// wieder ganz unten ist.
class ProtokollAnsicht extends StatefulWidget {
  const ProtokollAnsicht(this.protokoll, {this.clipboard = const Zwischenablage(mitHtml: false), super.key});
  final Protokoll protokoll;

  /// Where "Kopieren" puts the log (text only); tests pass their own.
  final Zwischenablage clipboard;

  @override
  State<ProtokollAnsicht> createState() => _ProtokollAnsichtState();
}

class _ProtokollAnsichtState extends State<ProtokollAnsicht> with FrameSafeRebuild {
  static const _symbole = {
    Art.werkzeug: (Icons.smart_toy_outlined, Colors.indigo),
    Art.moodle: (Icons.public, Colors.blueGrey),
    Art.schreiben: (Icons.edit_note, Colors.deepPurple),
    Art.anmeldung: (Icons.key, Colors.teal),
    Art.gesperrt: (Icons.block, Colors.red),
    Art.fehler: (Icons.error_outline, Colors.orange),
    Art.info: (Icons.info_outline, Colors.grey),
  };

  String _zeit(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

  final _scroll = ScrollController();

  // Ob die Liste folgt, ändert sich mit jeder Bewegung (Mausrad,
  // Scrollbalken, Ziehen, eigener Sprung ans Ende). Ein neuer Eintrag ist
  // keine Bewegung: Er verschiebt nur das Ende, und die Liste folgt weiter.
  bool _folgen = true;

  bool get _unten =>
      _scroll.position.pixels >= _scroll.position.maxScrollExtent - 1;

  // "Kopiert" stands only as long as the clipboard holds the log as shown:
  // every change of the log ends it, also one while the copy is under way.
  bool _copied = false;
  bool _copyFailed = false;
  int _changes = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _folgen = _unten);
    widget.protokoll.addListener(_logChanged);
  }

  void _logChanged() {
    _changes++;
    _copied = false;
    scheduleSafeRebuild();
  }

  Future<void> _copy() async {
    final changes = _changes;
    try {
      await widget.clipboard.ablegen(widget.protokoll.asText());
      if (!mounted) return;
      setState(() {
        _copied = changes == _changes;
        _copyFailed = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _copied = false;
        _copyFailed = true;
      });
    }
  }

  @override
  void didUpdateWidget(ProtokollAnsicht oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.protokoll != widget.protokoll) {
      oldWidget.protokoll.removeListener(_logChanged);
      widget.protokoll.addListener(_logChanged);
      _changes++;
      _copied = false;
    }
  }

  @override
  void dispose() {
    widget.protokoll.removeListener(_logChanged);
    _scroll.dispose();
    super.dispose();
  }

  // Kommt nach dem Bild, in dem sich Länge oder Höhe der Liste geändert
  // haben (neuer Eintrag, Leeren, Fenstergröße). Die Länge ist nur geschätzt,
  // solange nicht alle Einträge gebaut sind; landet der Sprung zu früh, kommt
  // die nächste Meldung und springt weiter.
  bool _groesseGeaendert(ScrollMetricsNotification _) {
    if (!_scroll.hasClients) return false;
    if (_unten) {
      _folgen = true;
    } else if (_folgen) {
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Row(
            children: [
              // Die Spalte hat nur, was neben den festen 460 px der linken
              // bleibt: Bei schmalem Fenster kürzt sich die Überschrift, die
              // Knöpfe bleiben ganz.
              Expanded(
                child: Text(
                  'Protokoll',
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              TextButton(
                // A new button instead of a changed one: otherwise Flutter fades
                // between disabled and enabled, and the first entry after an
                // empty log would request further frames (#794).
                key: ValueKey(widget.protokoll.eintraege.isEmpty),
                onPressed: widget.protokoll.eintraege.isEmpty ? null : () => unawaited(_copy()),
                child: Text(_copied ? 'Kopiert' : 'Kopieren'),
              ),
              TextButton(
                onPressed: widget.protokoll.leeren,
                child: const Text('Leeren'),
              ),
            ],
          ),
        ),
        if (_copyFailed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Semantics(
              liveRegion: true,
              child: Text(
                'Das Kopieren in die Zwischenablage ging nicht. Bitte noch einmal versuchen.',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ),
        Expanded(
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _groesseGeaendert,
            child: ListView.builder(
              controller: _scroll,
              itemCount: widget.protokoll.eintraege.length,
              itemBuilder: (context, i) {
                final x = widget.protokoll.eintraege[i];
                final (symbol, farbe) = _symbole[x.art]!;
                return ListTile(
                  dense: true,
                  leading: Icon(symbol, color: farbe, size: 18),
                  title: SelectableText(
                    x.text,
                    style: const TextStyle(
                      fontFamily: 'Consolas',
                      fontSize: 12.5,
                    ),
                  ),
                  trailing: Text(
                    _zeit(x.zeit),
                    style: theme.textTheme.bodySmall,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
