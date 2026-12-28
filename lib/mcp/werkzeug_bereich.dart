// Was die Werkzeugbereiche der App gemeinsam haben: der Kontext, in dem ein
// Bereich seine Werkzeuge anmeldet, die Prüfung der Argumente und die
// Parameter, die viele Werkzeuge teilen.
import 'dart:async';

import 'package:mcp_dart/mcp_dart.dart';

import '../freigabe.dart';
import '../moodle/instance_offer.dart';
import '../moodle/moodle_zugang.dart';
import '../profil.dart';
import '../protokoll.dart';
import 'werkzeug_aufrufe.dart';

/// Der Kontext eines Werkzeugbereichs für einen Server, also eine Sitzung.
///
/// Ein Bereich ist eine Datei `lib/mcp/bereiche/<bereich>.dart` mit einer
/// Funktion, die seine Werkzeuge anmeldet:
///
/// ```dart
/// void testsRegistrieren(WerkzeugBereich bereich) {
///   final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben) = bereich;
///
///   aufrufe.registrieren(
///     server,
///     'test_lesen',
///     titel: 'Test lesen',
///     beschreibung: '…',
///     parameter: {'cmid': …},
///     pflicht: ['cmid'],
///     nurLesen: true,
///     ausfuehren: (a) async =>
///         (await testLesen(moodle, zahl(a, 'cmid'), banken: true)).text(),
///   );
/// }
/// ```
///
/// McpDienst._eingebauteWerkzeuge ruft die Funktion an der Stelle auf, an der
/// die Werkzeuge stehen: Die Reihenfolge der Aufrufe ist die der
/// Werkzeugliste (test/werkzeugliste_golden_test.dart). Angemeldet wird nur
/// über [WerkzeugAufrufe.registrieren]. Was nur ein Bereich braucht, bekommt
/// seine Funktion als eigenen Parameter; hier steht, was mehrere teilen.
///
/// [profil] und [fragenSicherungsOrdner] erst im Werkzeugaufruf lesen
/// (`bereich.profil`) und nicht beim Anmelden festhalten: Die Oberfläche
/// tauscht das Profil beim Bearbeiten aus, auch während eine Sitzung läuft.
class WerkzeugBereich {
  WerkzeugBereich({
    required this.server,
    required this.aufrufe,
    required this.moodle,
    required this.freigaben,
    required this.protokoll,
    required this.arbeitsordner,
    required this.antwortfrist,
    this.offer = InstanceOffer.unknown,
    this.antwortTimer = Timer.new,
    required this._profil,
    required this._fragenSicherungsOrdner,
  });

  final McpServer server;
  final WerkzeugAufrufe aufrufe;
  final MoodleZugang moodle;
  final Freigaben freigaben;
  final Protokoll protokoll;

  /// Pfad des Arbeitsordners (arbeitsordner.dart).
  final String arbeitsordner;

  /// What the instance does not offer (E47): selectable values and texts
  /// leave it out.
  final InstanceOffer offer;
  /// So lange wartet ein Werkzeug auf einen langen Vorgang ([mitZeitlimit]).
  final Duration antwortfrist;

  /// Stellt die [antwortfrist] ([mitZeitlimit]); die Vorgabe ist die Uhr des
  /// Rechners. Ein Test lässt die Frist damit selbst ablaufen, wenn der
  /// Vorgang an der Stelle angekommen ist, die er prüft (#502).
  final Timer Function(Duration dauer, void Function() ausloesen) antwortTimer;

  final Profil Function() _profil;

  /// Das Instanzprofil des Servers (E31), so wie es jetzt ist.
  Profil get profil => _profil();

  final String Function() _fragenSicherungsOrdner;

  /// Ordner der XML-Sicherungen vor dem Löschen von Fragen (E9).
  String get fragenSicherungsOrdner => _fragenSicherungsOrdner();
}

/// Die Zahl ab 0 im Argument [n]; fehlt sie, bricht das Werkzeug ab.
int zahl(Map<String, dynamic> a, String n) {
  final z = (a[n] as num?)?.toInt();
  if (z == null || z < 0) throw MoodleFehler('$n muss eine Zahl sein.');
  return z;
}

/// Wie [zahl], aber ohne das Argument null.
int? zahlOder(Map<String, dynamic> a, String n) =>
    a[n] == null ? null : zahl(a, n);

/// Der Text im Argument [n] ohne Leerraum am Rand; leer bricht ab.
String text(Map<String, dynamic> a, String n) {
  final t = a[n];
  if (t is! String || t.trim().isEmpty) throw MoodleFehler('$n fehlt.');
  return t.trim();
}

/// Die Liste von Objekten [x] aus dem Argument [n].
List<Map<String, Object?>> objekte(Object? x, String n) {
  if (x is! List) {
    throw MoodleFehler('$n muss eine Liste von Objekten sein.');
  }
  return [for (final e in x) (e as Map).cast<String, Object?>()];
}

/// Das Argument `einstellungen` ([einstellungenSchema]); ohne Angabe leer.
Map<String, Object?> einstellungenParameter(Map<String, dynamic> a) {
  final e = a['einstellungen'];
  if (e == null) return const {};
  if (e is! Map) {
    throw MoodleFehler('einstellungen muss ein Objekt {Schlüssel: Wert} sein.');
  }
  return e.cast<String, Object?>();
}

/// Wartet höchstens [z] auf [f]. Danach kommt [weiter] als Text zurück, und
/// [f] läuft im Hintergrund weiter: Eine Sicherung verliert sich nicht, nur weil
/// der Client nicht mehr wartet. Nach dem Zeitlimit liefern die Statuswerkzeuge
/// den vom Hintergrundvorgang gespeicherten Stand und mögliche Fehler. [timer]
/// stellt das Zeitlimit (Vorgabe: die Uhr des Rechners).
Future<String> mitZeitlimit(
  Future<String> f,
  Duration z,
  String Function() weiter, {
  Timer Function(Duration dauer, void Function() ausloesen) timer = Timer.new,
}) {
  final c = Completer<String>();
  unawaited(f.then(
    (t) {
      if (!c.isCompleted) c.complete(t);
    },
    onError: (Object e, StackTrace st) {
      if (!c.isCompleted) c.completeError(e, st);
    },
  ));
  timer(z, () {
    if (!c.isCompleted) c.complete(weiter());
  });
  return c.future;
}

// Parameter, die viele Werkzeuge teilen.

final einstellungenSchema = JsonSchema.object(
  description:
      'Optional: Einstellungen nach Schlüssel wie in einstellungen.json. Ein '
      'Steuerelement: Wert als Text, so wie er angezeigt wird ("Nein", "20", "ja"). Datum: '
      '"JJJJ-MM-TT SS:MM" oder "aus". Mehrere Steuerelemente in einer Zeile: '
      '{Beschriftung: Wert}, etwa {"submissionplugins": {"Texteingabe online": "ja"}} oder '
      '{"grade": {"Maximalpunkte": "20"}}; ohne Beschriftung der Feldname. Unbekanntes bricht ab, bevor etwas geschrieben '
      'wird, und nennt die Möglichkeiten.',
  additionalProperties: true,
);

final kursSchema = JsonSchema.integer(
  description: 'Kurs-ID, die Zahl hinter course/view.php?id=',
);
final nameSchema = JsonSchema.string(
  description:
      'Der Name, wie er jetzt in Moodle steht (aus kurs_uebersicht). Passt er nicht '
      'zur Nummer, bricht das Werkzeug ab, bevor etwas geschieht.',
);
final cmidSchema = JsonSchema.integer(
  description: 'Aktivität: cmid, die Zahl hinter mod/<typ>/view.php?id= (oder aus kurs_uebersicht)',
);
final einrueckungSchema = JsonSchema.integer(
  description:
      'Aktivität: Einrückung auf der Kursseite, 0 oder 1 (0 = nicht eingerückt; Moodle kennt im Themenformat nur eine Stufe); die App liest danach zurück und meldet verified nur bei Gleichheit',
);
final abschnittIdSchema = JsonSchema.integer(
  description:
      'Abschnitt: seine id aus kurs_uebersicht („[id …]"), nicht die Nummer',
);
