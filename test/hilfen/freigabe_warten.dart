// Waiting for an approval request in a plain `test` (#496): the test listens
// to the approvals and continues the moment the request is open, instead of
// polling a fixed number of times. The limit in real time is only the
// emergency brake of bisEreignis.
import 'dart:async';

import 'package:moocp/freigabe.dart';

import 'notbremse.dart';

/// Waits until [freigaben] has an open request that matches [passt] (any
/// request without it) and returns it.
///
/// If [vorgang] (the call that should ask) ends first, with a value or an
/// error, the test fails at once and names that outcome: the request can no
/// longer come. Otherwise the emergency brake ends the wait, with [diagnose]
/// via `printOnFailure`.
Future<FreigabeAnfrage> bisFreigabe(
  Freigaben freigaben, {
  String was = 'The approval request',
  Future<Object?>? vorgang,
  bool Function(FreigabeAnfrage a)? passt,
  String Function()? diagnose,
}) async {
  FreigabeAnfrage? offen() {
    final a = freigaben.aktuell;
    return a != null && (passt == null || passt(a)) ? a : null;
  }

  final da = offen();
  if (da != null) return da;
  final gefunden = Completer<FreigabeAnfrage>();
  void pruefen() {
    final a = offen();
    if (a != null && !gefunden.isCompleted) gefunden.complete(a);
  }

  freigaben.addListener(pruefen);
  try {
    return await bisEreignis(
      gefunden.future,
      was: was,
      frueherAusgang: vorgang,
      diagnose: () => [
        'open request: ${freigaben.aktuell?.titel}; waiting: ${freigaben.wartend}',
        if (diagnose != null) diagnose(),
      ].join('\n'),
    );
  } finally {
    freigaben.removeListener(pruefen);
  }
}
