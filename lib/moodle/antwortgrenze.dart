// Die Antwortgrenze einer Anfrage an Moodle ([MoodleZugang]) über einen
// Zeitgeber statt über die Uhr des Rechners (#498). Beide Funktionen
// verhalten sich wie `Future.timeout` und `Stream.timeout` ohne `onTimeout`
// (gleiche TimeoutException, gleiche Grenze je Teil der Antwort); nur der
// Timer kommt von [timer]. Im Betrieb ist das `Timer.new`; ein Test lässt die
// Grenze damit selbst ablaufen, wenn die Anfrage an der Stelle hängt, die er
// prüft, statt in echter Zeit zu warten.
import 'dart:async';

/// Wie `f.timeout(grenze)`: Endet [f] nicht binnen [grenze], endet die
/// Zukunft mit einer [TimeoutException]; ein späteres Ergebnis von [f] wird
/// verworfen. Der Timer endet mit [f].
Future<T> mitAntwortgrenze<T>(
  Future<T> f,
  Duration grenze, {
  Timer Function(Duration dauer, void Function() ausloesen) timer = Timer.new,
}) {
  final c = Completer<T>();
  final uhr = timer(grenze, () {
    if (!c.isCompleted) c.completeError(TimeoutException('Future not completed', grenze));
  });
  unawaited(
    f.then(
      (wert) {
        uhr.cancel();
        if (!c.isCompleted) c.complete(wert);
      },
      onError: (Object fehler, StackTrace st) {
        uhr.cancel();
        if (!c.isCompleted) c.completeError(fehler, st);
      },
    ),
  );
  return c.future;
}

/// Wie `s.timeout(grenze)`: Kommt nach dem Abonnieren oder nach einem Teil
/// binnen [grenze] kein weiterer, gibt der Strom eine [TimeoutException] aus.
/// Solange der Abonnent pausiert (etwa während der Rumpf eines `await for`
/// läuft), zählt die Zeit nicht; danach beginnt sie neu.
/// Für Ströme mit einem Abonnenten wie `HttpClientResponse`; anders als
/// `Stream.timeout` ohne eigenen Zweig für Broadcast-Ströme.
Stream<T> stromMitAntwortgrenze<T>(
  Stream<T> s,
  Duration grenze, {
  Timer Function(Duration dauer, void Function() ausloesen) timer = Timer.new,
}) {
  final controller = StreamController<T>(sync: true);
  void ablaufen() => controller.addError(TimeoutException('No stream event', grenze));
  controller.onListen = () {
    var uhr = timer(grenze, ablaufen);
    final abo = s.listen(null);
    abo
      ..onData((T teil) {
        uhr.cancel();
        // Vor dem Weitergeben stellen: add kann den Strom schließen und dabei
        // den Timer beenden.
        uhr = timer(grenze, ablaufen);
        controller.add(teil);
      })
      ..onError((Object fehler, StackTrace st) {
        uhr.cancel();
        uhr = timer(grenze, ablaufen);
        controller.addError(fehler, st);
      })
      ..onDone(() {
        uhr.cancel();
        unawaited(controller.close());
      });
    controller
      ..onCancel = () {
        uhr.cancel();
        return abo.cancel();
      }
      ..onPause = () {
        uhr.cancel();
        abo.pause();
      }
      ..onResume = () {
        abo.resume();
        uhr = timer(grenze, ablaufen);
      };
  };
  return controller.stream;
}
