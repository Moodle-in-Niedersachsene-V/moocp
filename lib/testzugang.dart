// Debug-Testzugänge: Zuordnung und Umfang, ohne Zugangsdaten zu lesen. Nur mit dem
// Bauschalter des Testbetriebs (testschalter.dart): Ohne ihn liest diese Datei
// die Umgebungsvariablen gar nicht erst.
import 'dart:convert';
import 'dart:io';

import 'moodle/instanzadresse.dart';
import 'profil.dart';
import 'testschalter.dart';

class Testzugang {
  const Testzugang({
    required this.kennung,
    required this.datei,
    required this.adresse,
    this.kurse = const {},
    this.bilder = false,
  });
  final String kennung;
  final String datei;
  final String adresse;
  final Set<int> kurse;
  final bool bilder;

  bool passt(Profil profil) =>
      testbetriebAktiv &&
      profil.kennung == kennung &&
      adresseSchluessel(adresse) != null &&
      adresseSchluessel(adresse) == adresseSchluessel(profil.adresse);

  /// Was ein Testprofil mit der Adresse eines Profils vergleicht: die
  /// Instanzadresse (Schema, Rechner, Port und Basispfad, E40), damit ein
  /// Testprofil für /schule nie zu einer Instanz unter /schule2 oder an der
  /// Wurzel desselben Rechners passt (A10, E31). Wie bei der Anmeldung roh als
  /// Text gelesen und um `/login` bzw. `/login/index.php` am Ende bereinigt
  /// ([Instanzadresse.ausAnmeldung], http erlaubt); null bei Benutzerkennung,
  /// Query, Fragment und bei einem Pfad, der kein schlichter Ordnerpfad ist.
  /// Ein „/“ am Ende zählt nicht.
  static String? adresseSchluessel(String adresse) {
    if (adresse.contains('?') || adresse.contains('#')) return null;
    return Instanzadresse.ausAnmeldung(adresse, http: true)?.anzeige;
  }

  static Testzugang? fuer(Profil profil) {
    final t = ausUmgebung()[profil.kennung];
    return t != null && t.passt(profil) ? t : null;
  }

  static Map<String, Testzugang> ausUmgebung() {
    if (!testbetriebAktiv) return const {};
    final result = <String, Testzugang>{};
    final roh = Platform.environment['MOOCP_TESTZUGANG_PROFILE'];
    if (roh != null && roh.isNotEmpty) {
      final json = jsonDecode(roh);
      if (json is! Map) {
        throw const FormatException(
          'MOOCP_TESTZUGANG_PROFILE muss ein JSON-Objekt sein.',
        );
      }
      for (final entry in json.entries) {
        final w = entry.value;
        if (entry.key is! String ||
            (entry.key as String).isEmpty ||
            w is! Map ||
            w['file'] is! String ||
            (w['file'] as String).trim().isEmpty ||
            w['address'] is! String ||
            adresseSchluessel(w['address'] as String) == null ||
            (w['courses'] != null &&
                (w['courses'] is! List ||
                    (w['courses'] as List).any((k) => k is! int || k <= 1))) ||
            (w['screenshots'] != null && w['screenshots'] is! bool)) {
          throw const FormatException(
            'MOOCP_TESTZUGANG_PROFILE enthält einen ungültigen Eintrag.',
          );
        }
        final k = entry.key as String;
        result[k] = Testzugang(
          kennung: k,
          datei: w['file'] as String,
          adresse: w['address'] as String,
          kurse: Set.unmodifiable(
            (w['courses'] as List? ?? const []).cast<int>(),
          ),
          bilder: w['screenshots'] == true,
        );
      }
    }
    final datei = Platform.environment['MOOCP_TESTZUGANG'];
    final adresse = Platform.environment['MOOCP_TESTZUGANG_ADRESSE'];
    if (datei != null &&
        datei.isNotEmpty &&
        adresse != null &&
        adresse.isNotEmpty) {
      result.putIfAbsent(
        Profil.standardKennung,
        () => Testzugang(
          kennung: Profil.standardKennung,
          datei: datei,
          adresse: adresse,
        ),
      );
    }
    return result;
  }
}
