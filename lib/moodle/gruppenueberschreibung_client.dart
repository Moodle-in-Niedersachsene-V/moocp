// Fach-Client für Gruppenüberschreibungen eines Tests (#567, E3).
//
// Der private Konstruktor von [Gruppenueberschreibung] bleibt bibliotheksprivat:
// Nur [GruppenueberschreibungClient.lesen] darf Instanzen erzeugen, nachdem es
// die Gruppenliste des Tests selbst gelesen hat.

import 'dart:io';

import 'gruppenueberschreibung_liste.dart';
import 'moodle_zugang.dart';
import 'sperrliste.dart';

/// Eine Gruppenüberschreibung eines Tests, die die App selbst in der
/// Gruppenliste gefunden hat (#567). Nur dafür lässt der Zugang das Formular
/// mit `id=` und das Löschen durch: An der Adresse ist nicht zu erkennen, ob
/// eine Nummer zu einer Gruppe oder zu einer Person gehört, und die Seite zu
/// einer Person nennt ihren Namen. Der Konstruktor ist privat, damit keine
/// Nummer von außen (etwa von der KI) eine solche Überschreibung werden kann.
class Gruppenueberschreibung {
  Gruppenueberschreibung._(this.cmid, GruppenListenZeile z)
      : id = z.id,
        gruppe = z.gruppe,
        gruppenName = z.name,
        werte = z.werte;

  final int cmid;
  final int id;
  final int gruppe;
  final String gruppenName;

  /// Die überschriebenen Einstellungen, wie die Liste sie zeigt.
  final List<(String, String)> werte;
}

/// Die eingebauten Werkzeuge für genau eine [Gruppenueberschreibung]: die
/// Überschreibungsregel der Sperrliste lässt ihr Formular und das Löschen
/// durch, die Positivliste hat dafür eigene Regeln
/// ([Erlaubt.nurGruppenueberschreibung]).
class _EineGruppenueberschreibung extends EingebauterAufrufer {
  _EineGruppenueberschreibung(super.zugang, this.id);

  final int id;

  @override
  String? gesperrtDurch(Uri uri) => sperrregelFuerGruppenueberschreibung(uri, id);

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      rumpf == null && anhang == null && zugang.erlaubtFuerGruppenueberschreibung(methode, uri, formular, id);
}

/// Transport-Client für Gruppenüberschreibungen auf [MoodleZugang].
class GruppenueberschreibungClient {
  const GruppenueberschreibungClient(this._moodle);

  final MoodleZugang _moodle;

  /// Die Gruppenüberschreibungen des Tests [cmid], aus der Liste im
  /// Gruppenmodus (#567). Nur diese lassen sich ändern und löschen.
  Future<List<Gruppenueberschreibung>> lesen(int cmid) async {
    final r = await _moodle.lesen('/mod/quiz/overrides.php?cmid=$cmid&mode=group');
    if (r.status != HttpStatus.ok) throw KeinZugriff('die Überschreibungen des Tests cmid $cmid', r.status);
    try {
      return [for (final z in gruppenListeAus(r.text)) Gruppenueberschreibung._(cmid, z)];
    } on FormatException catch (e) {
      throw MoodleFehler('Überschreibungen von cmid $cmid nicht gelesen: ${e.message}');
    }
  }

  /// Das Formular einer Gruppenüberschreibung.
  Future<Antwort> formular(Gruppenueberschreibung u) => _moodle.lesenAls(
      _EineGruppenueberschreibung(_moodle, u.id), Uri.parse('/mod/quiz/overrideedit.php?id=${u.id}'));

  /// Speichert das Formular einer Gruppenüberschreibung; folgt wie
  /// [MoodleZugang.senden] keiner Umleitung.
  Future<Antwort> speichern(Gruppenueberschreibung u, Felder formular) => _moodle.sendenAls(
      _EineGruppenueberschreibung(_moodle, u.id), Uri.parse('/mod/quiz/overrideedit.php?id=${u.id}'), formular);

  /// Löscht eine Gruppenüberschreibung: die Bestätigung selbst, ohne Moodles
  /// Rückfrageseite. Folgt keiner Umleitung.
  Future<Antwort> loeschen(Gruppenueberschreibung u, String sesskey) => _moodle.sendenAls(
      _EineGruppenueberschreibung(_moodle, u.id), Uri.parse('/mod/quiz/overridedelete.php'), [
        MapEntry('id', '${u.id}'),
        const MapEntry('confirm', '1'),
        MapEntry('sesskey', sesskey),
      ]);
}
