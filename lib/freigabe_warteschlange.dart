import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'freigabe.dart';
import 'freigabe_dialoge.dart';

/// Zeigt die offene Freigabeanfrage als Dialog, immer genau einen. Die
/// Entscheidung geht an das wartende Werkzeug; beantwortet die App die Anfrage
/// selbst (Frist, Abbruch), schließt sich der Dialog, und die nächste
/// wartende Anfrage öffnet ihren.
class FreigabeDialoge extends StatefulWidget {
  const FreigabeDialoge({
    super.key,
    required this.freigaben,
    required this.nachVorn,
    required this.child,
    this.profilname,
    this.mcpName,
  });
  final Freigaben freigaben;

  /// Profilname und MCP-Name im Dialog, nur mit mehreren Profilen; sonst null,
  /// und der Dialog nennt kein Profil.
  final String? profilname;
  final String? mcpName;

  /// Nach vorn und dort bleiben, solange ein Dialog offen ist -- ein Dialog
  /// hinter anderen Fenstern wird übersehen, und dann läuft nur die Frist ab.
  final Future<void> Function(bool an) nachVorn;

  final Widget child;

  @override
  State<FreigabeDialoge> createState() => _FreigabeDialogeState();
}

class _FreigabeDialogeState extends State<FreigabeDialoge> {
  FreigabeAnfrage? _gezeigt;
  Route<bool>? _dialog;

  @override
  void initState() {
    super.initState();
    widget.freigaben.addListener(_zeigen);
  }

  @override
  void didUpdateWidget(covariant FreigabeDialoge oldWidget) {
    super.didUpdateWidget(oldWidget);
    final freigabenGewechselt = oldWidget.freigaben != widget.freigaben;
    final profilGewechselt =
        oldWidget.profilname != widget.profilname ||
        oldWidget.mcpName != widget.mcpName;
    if (!freigabenGewechselt && !profilGewechselt) return;
    if (freigabenGewechselt) {
      oldWidget.freigaben.removeListener(_zeigen);
      widget.freigaben.addListener(_zeigen);
    }
    _gezeigt = null;
    final alt = _dialog;
    _dialog = null;
    if (alt != null && alt.isActive) {
      alt.navigator!.removeRoute(alt);
      unawaited(widget.nachVorn(false));
    }
    _zeigen();
  }

  @override
  void dispose() {
    widget.freigaben.removeListener(_zeigen);
    super.dispose();
  }

  void _zeigen() {
    final a = widget.freigaben.aktuell;
    if (identical(a, _gezeigt)) return;
    // Die App hat die gezeigte Anfrage selbst beantwortet: genau deren Dialog
    // schließen. Ein pop() träfe, was gerade oben liegt, oder bliebe ganz
    // aus, wenn sich darüber inzwischen etwas geändert hat -- und die nächste
    // Anfrage kommt im selben Zug.
    final alt = _dialog;
    _gezeigt = null;
    _dialog = null;
    if (alt != null && alt.isActive) alt.navigator!.removeRoute(alt);
    if (a == null || !mounted) {
      if (alt != null) unawaited(widget.nachVorn(false));
      return;
    }
    _gezeigt = a;
    // Eine Übergabe kommt nach vorn, bleibt aber nicht oben: Die Lehrkraft
    // speichert dabei im Browser, und der muss über die App können.
    unawaited(widget.nachVorn(true).then((_) {
      if (a.uebergabe && identical(_gezeigt, a)) unawaited(widget.nachVorn(false));
    }));
    // Eine eigene Route statt showDialog, damit sich genau sie wieder
    // entfernen lässt; eingestellt wie bei showDialog.
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<bool>(
      context: context,
      builder: (_) => FreigabeDialog(
        a,
        widget.freigaben,
        profilname: widget.profilname,
        mcpName: widget.mcpName,
      ),
      barrierDismissible: false,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    );
    _dialog = route;
    unawaited(navigator.push(route).then((ja) {
      // Oben entfernt: Die Anfrage ist schon beantwortet.
      if (!identical(_dialog, route)) return;
      _gezeigt = null;
      _dialog = null;
      unawaited(widget.nachVorn(false));
      if (identical(widget.freigaben.aktuell, a)) {
        widget.freigaben.entscheiden(ja ?? false);
      }
    }));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
