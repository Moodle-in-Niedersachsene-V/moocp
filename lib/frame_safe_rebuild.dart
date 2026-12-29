import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Defers [setState] to a single coalesced post-frame callback whenever a
/// rebuild is requested during an active frame phase before
/// [SchedulerPhase.postFrameCallbacks], and suppresses re-entry caused by
/// notifications emitted during that deferred rebuild's own frame (#794).
mixin FrameSafeRebuild<T extends StatefulWidget> on State<T> {
  bool _rebuildScheduled = false;

  void scheduleSafeRebuild() {
    if (!mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase != SchedulerPhase.idle && phase != SchedulerPhase.postFrameCallbacks) {
      if (_rebuildScheduled) return;
      _rebuildScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          _rebuildScheduled = false;
          return;
        }
        setState(() {});
        // Keep _rebuildScheduled true across the deferred rebuild frame itself
        // so a persistent build/layout error below this widget cannot retrigger
        // a frame-by-frame loop.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _rebuildScheduled = false;
        });
      });
      return;
    }
    setState(() {});
  }
}
