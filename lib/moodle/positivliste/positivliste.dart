// Die Positivliste (E3): die Regeln aller Bereiche zusammengesetzt, und wie eine
// Anfrage gegen sie geprüft wird. Nur diese Anfragen gehen je raus -- auch als
// Umleitungsziel. Eine neue Funktion braucht eine Regel in der Datei ihres
// Bereichs, und das soll auffallen.
//
// Die Reihenfolge entscheidet nicht, ob eine Anfrage erlaubt ist (jede passende
// Regel erlaubt). Wo sich Regeln überlappen, steht die engere zuerst: Sie nennt
// den Zweck.
import 'aktivitaeten.dart';
import 'anmeldung.dart';
import 'befragung.dart';
import 'bewertung.dart';
import 'board_kanban.dart';
import 'buch.dart';
import 'dateien.dart';
import 'dienste.dart';
import 'erlaubt.dart';
import 'feedback.dart';
import 'fortschrittsliste.dart';
import 'forum.dart';
import 'fragen.dart';
import 'glossar.dart';
import 'gruppenueberschreibungen.dart';
import 'gruppierungen.dart';
import 'kurs.dart';
import 'kursbadges.dart';
import 'lightbox_gallery.dart';
import 'database.dart';
import 'lesson.dart';
import 'namenssperre.dart';
import 'privileges.dart';
import 'sicherung.dart';
import 'stack.dart';
import 'tests.dart';
import 'voraussetzungen.dart';
import 'wiederherstellung.dart';
import 'wiki.dart';

/// Die Regeln für den Zugang mit dem Stand [stand].
List<Erlaubt> moodlePositivliste(PositivStand stand) => [
  ...forumRegeln,
  ...glossarRegeln,
  ...namenssperreRegeln,
  ...voraussetzungenRegeln,
  ...gruppenueberschreibungRegeln,
  ...kursbadgeRegeln,
  ...lightboxGalleryRegeln,
  ...anmeldungRegeln,
  ...privilegeRegeln,
  ...kursRegeln(stand),
  ...fragenRegeln,
  ...testRegeln,
  ...stackRegeln,
  ...befragungRegeln,
  ...feedbackRegeln,
  ...lessonRegeln,
  ...databaseRegeln,
  ...fortschrittslisteRegeln,
  ...wikiRegeln,
  ...aktivitaetRegeln,
  ...boardKanbanRegeln,
  ...bewertungRegeln,
  ...buchRegeln,
  ...sicherungRegeln,
  ...dateiRegeln,
  ...dienstRegeln(stand),
  ...gruppierungRegeln,
  ...wiederherstellungRegeln,
];

/// Prüft eine Anfrage gegen die Regeln, die für die eingebauten Werkzeuge gelten.
bool istErlaubt(
  List<Erlaubt> regeln,
  String methode,
  Uri uri, [
  Felder? formular,
  String? rumpf,
  Anhang? anhang,
]) {
  for (final e in regeln) {
    if (e.nurNamenssperre || e.nurVoraussetzungen || e.nurGruppenueberschreibung || e.nurKursbadge || e.nurBildergalerie) continue;
    if (e.methode != methode || !RegExp(e.pfad).hasMatch(uri.path)) continue;
    if (e.parameter != null && !e.parameter!(uri.queryParameters)) continue;
    if (e.formular != null && (formular == null || !e.formular!(formular))) {
      continue;
    }
    if ((e.anhang == null) != (anhang == null)) continue;
    if (e.anhang != null && !e.anhang!(anhang!)) continue;
    if ((e.inhalt == null) != (rumpf == null)) continue;
    if (e.inhalt != null && !e.inhalt!(uri.queryParameters, rumpf!)) continue;
    return true;
  }
  return false;
}

/// Die Positivliste eines Plugins (`MoodleZugang.erlaubtZumLesen`).
bool istZumLesenErlaubt(List<Erlaubt> regeln, Uri uri) {
  for (final e in regeln) {
    if (e.nurNamenssperre || e.nurGruppenueberschreibung || e.nurKursbadge || e.nurBildergalerie || !e.lesend || e.methode != 'GET' || !RegExp(e.pfad).hasMatch(uri.path)) continue;
    if (e.formular != null || e.anhang != null || e.inhalt != null) continue;
    if (e.parameter != null && !e.parameter!(uri.queryParameters)) continue;
    return true;
  }
  return false;
}

/// `MoodleZugang.erlaubtFuerVoraussetzungen`.
bool istFuerVoraussetzungenErlaubt(List<Erlaubt> regeln, String methode, Uri uri, Felder? formular) {
  if (formular == null || uri.hasQuery) return false;
  return regeln.any((e) =>
      e.nurVoraussetzungen &&
      e.methode == methode &&
      RegExp(e.pfad).hasMatch(uri.path) &&
      e.formular!(formular));
}

/// `MoodleZugang.erlaubtFuerGruppenueberschreibung`.
bool istFuerGruppenueberschreibungErlaubt(
    List<Erlaubt> regeln, String methode, Uri uri, Felder? formular, int id) {
  final nummer = uri.hasQuery ? uri.queryParameters['id'] : (formular == null ? null : wertIn(formular, 'id'));
  if (nummer != '$id' || uri.query.split('&').length > 1) return false;
  return regeln.any((e) =>
      e.nurGruppenueberschreibung &&
      e.methode == methode &&
      RegExp(e.pfad).hasMatch(uri.path) &&
      e.parameter!(uri.queryParameters) &&
      (e.formular == null ? formular == null : formular != null && e.formular!(formular)));
}

/// `MoodleZugang.erlaubtFuerNamenssperre`.
bool istFuerNamenssperreErlaubt(List<Erlaubt> regeln, Uri uri) {
  for (final e in regeln) {
    if (!e.nurNamenssperre || e.methode != 'GET' || !RegExp(e.pfad).hasMatch(uri.path)) continue;
    // Die Parameter genau so, wie sie gesendet werden: Ein Name, der
    // doppelt vorkommt, fiele in queryParameters zusammen.
    if (uri.query.split('&').length != uri.queryParameters.length) continue;
    if (e.parameter != null && !e.parameter!(uri.queryParameters)) continue;
    return true;
  }
  return false;
}
