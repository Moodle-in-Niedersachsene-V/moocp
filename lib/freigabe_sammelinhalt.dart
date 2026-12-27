import 'package:material_ui/material_ui.dart';

import 'freigabe.dart';

/// The content of a collective approval (FreigabeAnfrage.operations, E45),
/// used by FreigabeDialog (freigabe_dialoge.dart).
///
/// The line moocp works out stays fixed at the top. Everything else scrolls in
/// one single area with one scrollbar: the facts of moocp, the text of the
/// plugin and the list have neither a height nor a scroll of their own, so the
/// wheel and the bar lead from everywhere to the end. The facts of moocp come
/// first, so no text of the plugin can imitate them ahead of them or push them
/// out of sight, and the list comes last: the bottom of the area is always the
/// end of the list (E45).
///
/// [onListEnd] is called once the end of the list has really been on screen:
/// the bottom edge of the last row, judged by where it is painted. Without a
/// height of the area nothing is released.
///
/// All rows are laid out (at most 200), only the visible ones are painted:
/// with rows built on demand the length of the area would be an estimate, and
/// dragging the bar to the bottom could stop short of the end.
class CollectiveContent extends StatefulWidget {
  const CollectiveContent({
    required this.summary,
    required this.operations,
    required this.origin,
    required this.facts,
    required this.intro,
    required this.footer,
    required this.listNote,
    required this.onListEnd,
    super.key,
  });

  final CollectiveSummary summary;
  final List<ApprovalOperation> operations;

  /// First in the area: profile and calling plugin, if they do not stand
  /// under the title.
  final List<Widget> origin;

  /// What moocp itself knows.
  final Widget facts;

  /// After the facts: purpose and text of the plugin.
  final List<Widget> intro;

  /// Heads the list and says who wrote what.
  final String listNote;

  /// Deadline and waiting requests. Stays in view below the area unless the
  /// window is too small for it, then it scrolls, above the list.
  final List<Widget> footer;

  final VoidCallback onListEnd;

  @override
  State<CollectiveContent> createState() => _CollectiveContentState();
}

class _CollectiveContentState extends State<CollectiveContent> {
  final _scroll = ScrollController();
  final _view = GlobalKey();
  final _lastRow = GlobalKey();
  bool _reported = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Looks after the next layout where the last row is.
  void _checkAfterLayout() {
    if (_reported) return;
    // A post-frame callback does not ask for a frame by itself. No loop:
    // _check asks for nothing.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _check())
      ..ensureVisualUpdate();
  }

  void _check() {
    if (!mounted || _reported) return;
    final view = _view.currentContext?.findRenderObject();
    final row = _lastRow.currentContext?.findRenderObject();
    if (view is! RenderBox || row is! RenderBox || !row.attached || !row.hasSize) {
      return;
    }
    final height = view.size.height;
    final bottom = row.localToGlobal(Offset(0, row.size.height), ancestor: view).dy;
    if (height <= 0 || bottom <= 0 || bottom > height + 1) return;
    _reported = true;
    widget.onListEnd();
  }

  @override
  Widget build(BuildContext context) {
    final operations = widget.operations;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        _checkAfterLayout();
        final footerFixed = constraints.maxHeight >= 280 * scale;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // How uniform the list is, worked out by moocp itself and always
            // in view.
            Semantics(
              container: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.fact_check_outlined, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'moocp: ${widget.summary.line}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  _checkAfterLayout();
                  return false;
                },
                child: NotificationListener<ScrollNotification>(
                  onNotification: (_) {
                    _checkAfterLayout();
                    return false;
                  },
                  // Without the automatic bar of desktop platforms: there is
                  // exactly this one.
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                    child: Scrollbar(
                      controller: _scroll,
                      thumbVisibility: true,
                      child: CustomScrollView(
                        key: _view,
                        controller: _scroll,
                        scrollCacheExtent: const ScrollCacheExtent.pixels(double.maxFinite),
                        slivers: [
                          SliverPadding(
                            padding: const EdgeInsets.only(right: 16),
                            sliver: SliverMainAxisGroup(
                              slivers: [
                                SliverToBoxAdapter(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      ...widget.origin,
                                      Text(
                                        'Von moocp ermittelt:',
                                        style: Theme.of(context).textTheme.titleSmall
                                            ?.copyWith(fontWeight: FontWeight.bold),
                                      ),
                                      widget.facts,
                                      const SizedBox(height: 8),
                                      ...widget.intro,
                                      if (!footerFixed) ...[
                                        ...widget.footer,
                                        const SizedBox(height: 8),
                                      ],
                                      Text(
                                        widget.listNote,
                                        style: Theme.of(context).textTheme.bodySmall
                                            ?.copyWith(fontWeight: FontWeight.bold),
                                      ),
                                      const SizedBox(height: 4),
                                    ],
                                  ),
                                ),
                                // The list comes last, see above.
                                // Collective approval of a plugin (E45): one
                                // row per write operation, see _OperationRow.
                                SliverSemantics(
                                  container: true,
                                  label: operations.length == 1
                                      ? 'Liste mit 1 Vorgang'
                                      : 'Liste der ${operations.length} Vorgänge',
                                  sliver: DecoratedSliver(
                                    decoration: BoxDecoration(
                                      border: Border.all(color: Colors.black26),
                                    ),
                                    sliver: SliverPadding(
                                      padding: const EdgeInsets.all(8),
                                      sliver: SliverList.builder(
                                        itemCount: operations.length,
                                        itemBuilder: (_, i) {
                                          final row = _OperationRow(operations[i], i, widget.summary);
                                          return i == operations.length - 1
                                              ? KeyedSubtree(key: _lastRow, child: row)
                                              : row;
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (footerFixed) ...widget.footer,
          ],
        );
      },
    );
  }
}

/// One row of the list of a collective approval: the number in a column of
/// fixed width. What moocp worked out itself ("moocp: POST …", "moocp: Felder:
/// …") stands above the line of the plugin, which sits indented on its own
/// background ("Plugin: …"), so a line break in the plugin's text never looks
/// like another line of moocp. A row whose address or field names differ from
/// the most frequent combination says so in words ("weicht ab") and in bold,
/// not by colour alone.
class _OperationRow extends StatelessWidget {
  const _OperationRow(this.o, this.i, this.summary);
  final ApprovalOperation o;
  final int i;
  final CollectiveSummary summary;

  @override
  Widget build(BuildContext context) {
    final deviation = summary.deviations[i];
    final bold = const TextStyle(
      fontFamily: 'Consolas',
      fontWeight: FontWeight.bold,
    );
    return Semantics(
      container: true,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.all(4),
        decoration: deviation == null
            ? null
            : BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.18),
                border: Border.all(color: Colors.orange.shade800, width: 1.5),
              ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 44 * MediaQuery.textScalerOf(context).scale(1),
              child: Text(
                '${i + 1}.',
                textAlign: TextAlign.right,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (deviation != null)
                    Semantics(
                      container: true,
                      label:
                          'Vorgang ${i + 1} weicht vom häufigsten ab: $deviation',
                      excludeSemantics: true,
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber, size: 16),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'weicht ab ($deviation)',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Text('moocp: ${o.address}', style: bold),
                  Text(
                    'moocp: Felder: ${o.fields.isEmpty ? 'keine' : o.fields.join(', ')}',
                    style: bold,
                  ),
                  Container(
                    margin: const EdgeInsets.only(left: 16, top: 2),
                    padding: const EdgeInsets.all(4),
                    color: Colors.black12,
                    child: Text('Plugin: ${o.line}'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
