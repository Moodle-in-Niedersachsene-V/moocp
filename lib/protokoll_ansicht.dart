import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'protokoll.dart';

/// Das Protokoll im Fenster, der neueste Eintrag unten. Steht die Liste ganz
/// unten, folgt sie neuen Einträgen; wer hochscrollt, hält sie an, bis er
/// wieder ganz unten ist.
class ProtokollAnsicht extends StatefulWidget {
  const ProtokollAnsicht(this.protokoll, {super.key});
  final Protokoll protokoll;

  @override
  State<ProtokollAnsicht> createState() => _ProtokollAnsichtState();
}

class _ProtokollAnsichtState extends State<ProtokollAnsicht> {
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

  bool _rebuildScheduled = false;

  // Ob die Liste folgt, ändert sich mit jeder Bewegung (Mausrad,
  // Scrollbalken, Ziehen, eigener Sprung ans Ende). Ein neuer Eintrag ist
  // keine Bewegung: Er verschiebt nur das Ende, und die Liste folgt weiter.
  bool _folgen = true;

  bool get _unten =>
      _scroll.position.pixels >= _scroll.position.maxScrollExtent - 1;

  void _onLogChanged() {
    if (!mounted) return;
    // Defer during an active frame phase (before postFrameCallbacks) so
    // logging from build/layout does not throw setState-during-build and
    // re-enter via FlutterError.onError (#794).
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase != SchedulerPhase.idle && phase != SchedulerPhase.postFrameCallbacks) {
      if (_rebuildScheduled) return;
      _rebuildScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _rebuildScheduled = false;
        if (mounted) setState(() {});
      });
      return;
    }
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _folgen = _unten);
    widget.protokoll.addListener(_onLogChanged);
  }

  @override
  void didUpdateWidget(ProtokollAnsicht oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.protokoll != widget.protokoll) {
      oldWidget.protokoll.removeListener(_onLogChanged);
      widget.protokoll.addListener(_onLogChanged);
    }
  }

  @override
  void dispose() {
    widget.protokoll.removeListener(_onLogChanged);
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Row(
            children: [
              // Die Spalte hat nur, was neben den festen 460 px der linken
              // bleibt: Bei schmalem Fenster kürzt sich die Überschrift, der
              // Knopf „Leeren“ bleibt ganz.
              Expanded(
                child: Text(
                  'Protokoll',
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              TextButton(
                onPressed: widget.protokoll.leeren,
                child: const Text('Leeren'),
              ),
            ],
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
                    style: Theme.of(context).textTheme.bodySmall,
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
