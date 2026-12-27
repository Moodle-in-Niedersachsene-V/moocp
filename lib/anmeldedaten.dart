// Gespeicherte Anmeldedaten -- nur, wenn die Lehrkraft den Haken setzt.
//
// Wo was liegt:
//   - Haken und Benutzername: shared_preferences (Klartext-JSON im
//     Einstellungsordner, unter Windows %APPDATA%\moocp\moocp\). Kein Geheimnis.
//   - Passwort: flutter_secure_storage. Unter Windows mit DPAPI verschlüsselt
//     (flutter_secure_storage.dat im selben Ordner), auf dem Mac im
//     Schlüsselbund (E26). Entschlüsseln kann nur das Benutzerkonto des
//     Rechners; eine Kopie der Datei, ein Backup oder ein anderes Konto sieht
//     Datensalat.
//
// Grenze: Ein Programm, das unter demselben Benutzerkonto läuft, kann das
// Passwort gezielt entschlüsseln -- das gilt für jede Speicherung, die ohne
// Rückfrage auskommt. Das Passwort geht nie über MCP hinaus und nie ins
// Protokoll.
//
// Gespeichert wird nur nach einer ERFOLGREICHEN Anmeldung, damit sich kein
// Tippfehler festsetzt. Nimmt die Lehrkraft den Haken weg, werden
// Benutzername und Passwort sofort entfernt.
//
// Instanzadresse (E7, E40): Mit den Zugangsdaten steht je Profil die
// Instanzadresse, mit der die Anmeldung gelungen ist (Schema, Rechner, Port
// und Basispfad; Instanzadresse.anzeige, an der Wurzel ohne Pfad). Ein Format
// für alle Profile, mit und ohne Basispfad. Das gespeicherte Passwort wird nur
// gelesen, wenn die Instanzadresse des Profils heute gleich dieser ist
// ([passtZu]); sonst bleibt es im Speicher, geht an niemanden, und die
// Lehrkraft meldet sich von Hand an. Gesendet wird es nur, wenn die Instanzadresse
// beim Anmelden gleich ist (MoodleZugang.anmelden, `erwarteteInstanzadresse`). Gespeichert wird sie nur
// nach einer erfolgreichen Anmeldung ([speichern]); eine fehlgeschlagene
// ändert nichts. Sie hängt an der Profilkennung, ein Umbenennen ändert sie
// nicht.
//
// Schlüssel: [_instanzadresse], [_benutzer] und [_passwort] gehören
// zusammen. Ältere Versionen lesen sie nicht: 0.13 liest nur
// `anmeldung.herkunft` (fehlt der, gilt das Profil dort als Altbestand ohne
// Passwort), 0.12 liest `moodle.passwort` ohne jede Prüfung der Adresse.
// Bliebe das Passwort unter `moodle.passwort`, ginge es nach einer Rückkehr
// zu 0.12 bei einem Profil mit Basispfad an die Wurzel des Rechners. Die alten
// Schlüssel ([_alterBenutzer], [_alteHerkunft], [_altesPasswort]) liest diese Version nie; sie
// entfernt sie beim Speichern und Löschen (Aufräumen, keine Migration). Wer
// ein Passwort gespeichert hatte, gibt es nach dem Update einmal neu ein.
// Zurück zu 0.13 gilt dasselbe (E39); und weil 0.13 beim Abwählen des Hakens
// die neuen Schlüssel stehen ließe, entfernt [laden] sie, wenn der Haken aus
// ist.
//
// Gespeicherte SSO-Sitzung (E41): Mit dem Haken „Anmeldung aufrechterhalten“
// liegen die Cookies der Instanz samt ihrer Instanzadresse je Profil im selben
// sicheren Speicher wie die Passwörter ([_sitzung]). Die Instanzadresse ist
// alles, was zum sicheren Wiederherstellen nötig ist: Die App sendet ihre
// Cookies nur an sie. In shared_preferences steht nur, ob etwas dort liegt
// ([_sitzungStand]), damit ein Start ohne gespeicherte Sitzung den
// Schlüsselbund nicht anfasst.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'einstellungen_ort.dart';
import 'moodle/instanzadresse.dart';
import 'moodle/sso_anmeldung.dart' show SsoStand;
import 'plattform/linux_schluesselbund.dart';
import 'plattform/mac_schluesselbund.dart';
import 'profil.dart';
import 'testschalter.dart';
import 'testzugang.dart';

/// Die hinterlegten Zugangsdaten beim Anbieter der SSO-Anmeldung
/// (Ausfüllhilfe, E41). [herkunft]: die von der Lehrkraft bestätigte Herkunft
/// der Anmeldeseite des Anbieters, null vor der ersten Bestätigung. [knopf]:
/// der Anbieter-Knopf der letzten gelungenen Anmeldung (selbstanmeldung.dart).
typedef AnbieterZugang = ({String benutzer, String passwort, String? herkunft, String? knopf});

/// Was davon ohne den sicheren Speicher bekannt ist, für Anzeige und
/// Selbstanmeldung (E41). [automatik]: der Haken „moocp meldet sich selbst an“.
/// [ruht]: Ein abgesendetes Passwort brachte (noch) keine Anmeldung. [bereit]:
/// Rechner und Knopf sind aus einer gelungenen Anmeldung bekannt. Ältere
/// Versionen lesen nur Benutzername und Herkunft (E39).
typedef AnbieterStand = ({String benutzer, String? herkunft, bool automatik, bool ruht, bool bereit});

class Anmeldedaten {
  static const _merken = 'anmeldung.merken';
  static const _benutzer = 'anmeldung.instanzbenutzer';
  static const _instanzadresse = 'anmeldung.instanzadresse';
  static const _passwort = 'anmeldung.passwort';

  /// Die Zugangsdaten des Anbieters im sicheren Speicher (mit Herkunft und
  /// Instanzadresse) und, nur für die Anzeige, Benutzername und Herkunft in
  /// shared_preferences.
  static const _anbieter = 'anmeldung.anbieter';
  static const _anbieterStand = 'anmeldung.anbieter_stand';

  /// Die SSO-Sitzung im sicheren Speicher.
  static const _sitzung = 'anmeldung.sitzung';

  /// In shared_preferences: „gespeichert“, oder „verworfen“, solange das
  /// Löschen (oder ein Schreiben) nicht zu Ende ist -- dann wird nie gelesen.
  static const _sitzungStand = 'anmeldung.sitzung_stand';
  static const _gespeichert = 'gespeichert';
  static const _verworfen = 'verworfen';

  /// Schlüssel älterer Versionen: nie gelesen, nur beim Speichern und Löschen
  /// entfernt (siehe oben).
  static const _alterBenutzer = 'anmeldung.benutzer';
  static const _alteHerkunft = 'anmeldung.herkunft';
  static const _altesPasswort = 'moodle.passwort';

  /// Ob ein Passwort, das zur Instanzadresse [instanzadresse] gehört, für die
  /// Adresse [adresse] eines Profils gelesen werden darf: Die Instanzadresse
  /// der Adresse (wie bei der Anmeldung, [Instanzadresse.ausAnmeldung]: ein
  /// `/login` oder `/login/index.php` am Ende fällt weg) ist gleich
  /// [instanzadresse] – Schema, Rechner, Port und Pfad. `/schule/my` ist nicht
  /// `/schule`, `/schule2` auch nicht. Beides roh als Text gelesen.
  static bool passtZu(String instanzadresse, String adresse) {
    final w = Instanzadresse.ausEingabe(instanzadresse);
    final a = Instanzadresse.ausAnmeldung(adresse);
    return w != null && a != null && w == a;
  }

  /// Fester Text für die Lehrkraft, wenn gespeicherte Zugangsdaten nicht zur
  /// Adresse des Profils gehören (ohne Inhalte, E11).
  static const instanzHinweisText =
      'Die gespeicherten Anmeldedaten lassen sich dieser Moodle-Adresse nicht zuordnen '
      '(Adresse geändert oder Zuordnung unbekannt). Das gespeicherte Passwort wird nicht '
      'verwendet; bitte neu anmelden.';

  /// Fixed text when the checkbox is set but no usable password is stored,
  /// and neither the address nor the secure storage is the reason: no stored
  /// instance address (for example after the update to 0.15), no user name,
  /// or no password (for example discarded after Moodle rejected it) (#424).
  static const missingPasswordText =
      'Kein gespeichertes Passwort für dieses Profil; bitte das Passwort eingeben.';

  /// Schlüssel je Instanzprofil (profil.dart). Das Standardprofil behält die
  /// alten Schlüssel, damit gespeicherte Zugangsdaten nach dem Umstieg gelten;
  /// jedes weitere Profil bekommt die Kennung angehängt.
  static String _schluessel(String basis, String kennung) =>
      kennung == Profil.standardKennung ? basis : '$basis.$kennung';

  /// Wo das Passwort verschlüsselt liegt, für Protokoll und Hinweise. Auf dem
  /// Mac ist es der Schlüsselbund, unter Windows DPAPI.
  static String get schutz => Platform.isMacOS
      ? 'verschlüsselt im macOS-Schlüsselbund'
      : Platform.isLinux
      ? 'verschlüsselt im Schlüsselbund (Secret Service)'
      : 'verschlüsselt mit Windows-DPAPI';

  /// Wer das Passwort wieder lesen kann.
  static String get lesbarFuer => Platform.isMacOS || Platform.isLinux
      ? 'nur mit Ihrem Benutzerkonto lesbar'
      : 'nur mit Ihrem Windows-Konto lesbar';

  // Ohne Rückgriff auf die Windows-Anmeldeinformationsverwaltung älterer
  // Paketversionen: nur die DPAPI-verschlüsselte Datei. Der Mac steht in
  // plattform/mac_schluesselbund.dart.
  static final _sicher = FlutterSecureStorage(
    wOptions: const WindowsOptions(useBackwardCompatibility: false),
    mOptions: macSchluesselbundOptionen(),
  );

  /// Unter Linux wartet libsecret bei einem gesperrten oder fehlenden
  /// Schlüsselbund auf einen Dialog und blockiert dabei die ganze App
  /// (plattform/linux_schluesselbund.dart). Darum wird vor jedem Zugriff
  /// gefragt, ob der Bund benutzbar ist; ein gesperrter wird über einen
  /// eigenen Prozess zum Entsperren aufgefordert, ohne die App anzuhalten.
  /// Bleibt er unbenutzbar, scheitert der Zugriff mit einem
  /// [SchluesselbundFehler], und es geht ohne gespeichertes Passwort weiter;
  /// die App legt das Passwort nie auf eine andere Art ab (A2). Unter Windows
  /// und auf dem Mac gibt es keinen solchen Dialog.
  /// [fehltIstEgal]: Zum Löschen genügt es, wenn es gar keinen Bund gibt;
  /// dann liegt auch kein Passwort darin.
  static Future<T?> _zugriff<T>(Future<T> Function() zugriff, {bool fehltIstEgal = false}) async {
    if (Platform.isLinux) {
      var zustand = await schluesselbundPruefer();
      if (zustand == Schluesselbund.gesperrt) zustand = await schluesselbundEntsperrer();
      switch (zustand) {
        case Schluesselbund.bereit:
          break;
        case Schluesselbund.fehlt when fehltIstEgal:
          return null;
        default:
          throw SchluesselbundFehler(zustand);
      }
    }
    return zugriff();
  }

  /// Nur für Tests: ersetzt die Abfrage des Secret Service, die es auf dem
  /// Testrechner nicht gibt (test/flutter_test_config.dart setzt „bereit").
  @visibleForTesting
  static Future<Schluesselbund> Function() schluesselbundPruefer = schluesselbundPruefen;

  /// Nur für Tests, wie [schluesselbundPruefer].
  @visibleForTesting
  static Future<Schluesselbund> Function() schluesselbundEntsperrer = schluesselbundEntsperren;

  final bool merken;
  final String? benutzer;
  final String? passwort;

  /// [speicherProblem]: Warum das gespeicherte Passwort nicht gelesen wurde,
  /// wenn es an einem unbenutzbaren Schlüsselbund liegt (nur Linux); fester
  /// Text für die Lehrkraft, ohne Inhalte (E11).
  const Anmeldedaten(this.merken, this.benutzer, this.passwort,
      {this.speicherProblem, this.instanzHinweis, this.missingPasswordHint, this.instanzadresse});

  final String? speicherProblem;

  /// Set when the stored password was deliberately not read because the
  /// address of the profile does not fit the stored instance address (or one
  /// of them cannot be read). Missing data is [missingPasswordHint] (#424).
  final String? instanzHinweis;

  /// [missingPasswordText] when the checkbox is set but there is no usable
  /// stored password for another reason than [instanzHinweis] or
  /// [speicherProblem] (#424).
  final String? missingPasswordHint;

  /// Die Instanzadresse, zu der das gelesene [passwort] gehört, als Text
  /// ([Instanzadresse.anzeige]). Die Anmeldung sendet das Passwort nur, wenn
  /// die Instanzadresse des Profils gleich ist (MoodleZugang.anmelden,
  /// `erwarteteInstanzadresse`). Null ohne gelesenes Passwort und beim
  /// Testzugang aus einer Datei: Dort gilt die Zuordnung des Testzugangs
  /// (testzugang.dart).
  final String? instanzadresse;

  /// Nur für Tests: ersetzt die Testzugänge aus der Umgebung (die ein Test
  /// nicht setzen kann). Ohne Wert gilt die Umgebung (Testzugang.ausUmgebung).
  @visibleForTesting
  static Map<String, ({String datei, String adresse})>? testprofileErsatz;

  static Map<String, ({String datei, String adresse})> get _testprofile =>
      testprofileErsatz ??
      {
        for (final t in Testzugang.ausUmgebung().values)
          t.kennung: (datei: t.datei, adresse: t.adresse),
      };

  static bool testzugangZuordnungPasst(Profil profil, Map<String, ({String datei, String adresse})> testprofile) =>
      _testprofilPasst(profil.kennung, profil.adresse, testprofile);

  static bool _testprofilPasst(String kennung, String adresse, Map<String, ({String datei, String adresse})> testprofile) {
    final test = testprofile[kennung];
    if (test == null) return false;
    final testAdresse = Testzugang.adresseSchluessel(test.adresse);
    final profilAdresse = Testzugang.adresseSchluessel(adresse);
    return testAdresse != null && profilAdresse != null && testAdresse == profilAdresse;
  }

  static bool testzugangAktivFuer(Profil profil) => testzugangZuordnungPasst(profil, _testprofile);

  /// Ob für dieses Profil nichts gespeichert, geändert oder gelöscht wird:
  /// beim Testzugang und in einer zweiten Instanz (MOOCP_INSTANZ), die
  /// shared_preferences (und unter Linux den Schlüsselbund) mit der normalen
  /// App teilte.
  static bool _ohneSpeicher(String kennung, String? adresse) =>
      zweiteInstanz || (adresse != null && _testprofilPasst(kennung, adresse, _testprofile));

  /// Liest ausschließlich den ausdrücklich gebundenen Zugang dieses Profils.
  static Future<(String, String)?> _testzugang(String kennung, String? adresse) async {
    final test = _testprofile[kennung];
    if (test == null ||
        adresse == null ||
        !_testprofilPasst(kennung, adresse, _testprofile)) {
      return null;
    }
    final pfad = test.datei;
    // Nur die Namen stehen in Fehlermeldungen, nie die Werte.
    final werte = <String, String>{};
    for (final zeile in await File(pfad).readAsLines()) {
      final t = zeile.trim();
      if (t.isEmpty || t.startsWith('#')) continue;
      final gleich = t.indexOf('=');
      if (gleich < 0) continue;
      final wert = t.substring(gleich + 1).trim();
      werte[t.substring(0, gleich).trim()] = wert.replaceAll(RegExp(r'''^["']|["']$'''), '');
    }
    final benutzer = werte['TEACHER_USERNAME'];
    final passwort = werte['TEACHER_PASSWORD'];
    if (benutzer == null || passwort == null) {
      throw StateError('Testzugang: TEACHER_USERNAME oder TEACHER_PASSWORD fehlt in $pfad');
    }
    return (benutzer, passwort);
  }

  // Lesen und Schreiben je Profil nacheinander: Beim Lesen darf zwischen
  // Benutzername und Passwort kein anderer Vorgang die Daten ersetzen.
  static final _speicherVorgaenge = <String, Future<void>>{};

  static Future<T> _nacheinander<T>(String kennung, Future<T> Function() vorgang) async {
    final ergebnis = (_speicherVorgaenge[kennung] ?? Future<void>.value()).then((_) => vorgang());
    final fertig = ergebnis.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _speicherVorgaenge[kennung] = fertig;
    try {
      return await ergebnis;
    } finally {
      // Only drops the bookkeeping entry. Do not await the removed future here:
      // inside `finally` that would wait for the queued job.
      if (identical(_speicherVorgaenge[kennung], fertig)) unawaited(_speicherVorgaenge.remove(kennung));
    }
  }

  static Future<Anmeldedaten> laden({String kennung = Profil.standardKennung, String? adresse}) => _nacheinander(kennung, () async {
    final test = await _testzugang(kennung, adresse);
    if (test != null) return Anmeldedaten(true, test.$1, test.$2);
    if (zweiteInstanz) return const Anmeldedaten(false, null, null);
    final prefs = await SharedPreferences.getInstance();
    final merken = prefs.getBool(_schluessel(_merken, kennung)) ?? false;
    final gespeichert = prefs.getString(_schluessel(_instanzadresse, kennung));
    final benutzer = prefs.getString(_schluessel(_benutzer, kennung));
    if (!merken) {
      // Haken aus, aber noch etwas im neuen Format: Das ließ eine ältere
      // Version stehen, die nur die alten Schlüssel löscht (0.13). Nur dann
      // wird der sichere Speicher berührt -- sonst fragte unter Linux jeder
      // Start nach dem Schlüsselbund. Ein Fehler hier hält das Laden nicht auf.
      if (gespeichert != null || benutzer != null) {
        try {
          await _neueSchluesselEntfernen(prefs, kennung);
        } catch (_) {}
      }
      return const Anmeldedaten(false, null, null);
    }
    // Vor jedem Lesen des Passworts: nur, wenn die Adresse des Profils unter
    // der gespeicherten Instanzadresse liegt (E7, E40).
    // No stored instance address: nothing was assigned yet (old format
    // before 0.15, or saving did not finish). That is a missing password for
    // the teacher, not a changed address (#424).
    if (gespeichert == null) {
      return Anmeldedaten(true, benutzer, null, missingPasswordHint: missingPasswordText);
    }
    final instanzadresse = Instanzadresse.ausEingabe(gespeichert)?.anzeige;
    if (instanzadresse == null || adresse == null || !passtZu(instanzadresse, adresse)) {
      return Anmeldedaten(true, benutzer, null, instanzHinweis: instanzHinweisText);
    }
    if (benutzer == null || benutzer.trim().isEmpty) {
      return const Anmeldedaten(true, null, null, missingPasswordHint: missingPasswordText);
    }
    String? passwort;
    String? problem;
    try {
      passwort = await _zugriff<String?>(() => _sicher.read(key: _schluessel(_passwort, kennung)));
    } on SchluesselbundFehler catch (e) {
      // Unter Linux: Der Bund ist gesperrt oder fehlt. Die Lehrkraft erfährt
      // den Grund, statt vor einem leeren Passwortfeld zu stehen.
      problem = e.meldung;
    } catch (_) {
      // Nicht zu entschlüsseln (etwa anderes Windows-Konto): dann eben eintippen.
    }
    if (passwort == null || passwort.isEmpty) {
      return Anmeldedaten(
        true,
        benutzer,
        null,
        speicherProblem: problem,
        missingPasswordHint: problem == null ? missingPasswordText : null,
      );
    }
    return Anmeldedaten(
      true,
      benutzer,
      passwort,
      instanzadresse: instanzadresse,
    );
  });

  /// Wartet, bis alle begonnenen Lese- und Schreibvorgänge zu Ende sind (vor
  /// dem Beenden der App).
  static Future<void> vorgaengeAbwarten() => Future.wait(_speicherVorgaenge.values);

  /// Speichert die SSO-Sitzung dieses Profils. Scheitert der sichere Speicher,
  /// wirft es, und nichts davon wird später gelesen.
  static Future<void> sitzungSpeichern(SsoStand stand, {required String kennung, required String adresse}) =>
      _nacheinander(kennung, () async {
        if (_ohneSpeicher(kennung, adresse)) return;
        final prefs = await SharedPreferences.getInstance();
        await _geschrieben(prefs.setString(_schluessel(_sitzungStand, kennung), _verworfen));
        await _zugriff(() => _sicher.write(
          key: _schluessel(_sitzung, kennung),
          value: jsonEncode({'instanzadresse': stand.instanzadresse, 'cookies': stand.cookies}),
        ));
        await _geschrieben(prefs.setString(_schluessel(_sitzungStand, kennung), _gespeichert));
      });

  /// Ob für dieses Profil eine SSO-Sitzung gespeichert ist, ohne den sicheren
  /// Speicher anzufassen.
  static Future<bool> sitzungVorhanden({required String kennung, required String adresse}) =>
      _nacheinander(kennung, () async {
        if (_ohneSpeicher(kennung, adresse)) return false;
        final prefs = await SharedPreferences.getInstance();
        return prefs.getString(_schluessel(_sitzungStand, kennung)) != null;
      });

  /// Die gespeicherte SSO-Sitzung, nur wenn sie zur Instanzadresse von
  /// [adresse] gehört; gehört sie nicht dazu oder ist sie unbrauchbar, wird sie
  /// gelöscht. Wirft [SchluesselbundFehler] bei unbenutzbarem Schlüsselbund.
  static Future<SsoStand?> sitzungLaden({required String kennung, required String adresse}) =>
      _nacheinander(kennung, () async {
        if (_ohneSpeicher(kennung, adresse)) return null;
        final prefs = await SharedPreferences.getInstance();
        final stand = prefs.getString(_schluessel(_sitzungStand, kennung));
        if (stand == null) return null;
        if (stand == _gespeichert) {
          final text = await _zugriff<String?>(() => _sicher.read(key: _schluessel(_sitzung, kennung)));
          try {
            final j = jsonDecode(text!) as Map<String, dynamic>;
            final gespeichert = j['instanzadresse'] as String;
            // http nur für das Moodle-Doppel der Tests.
            final alt = Instanzadresse.ausEingabe(gespeichert, http: testbetriebAktiv);
            if (alt != null && alt == Instanzadresse.ausAnmeldung(adresse, http: testbetriebAktiv)) {
              return (instanzadresse: gespeichert, cookies: Map<String, String>.from(j['cookies'] as Map));
            }
          } catch (_) {
            // Unbrauchbar: wie eine fremde Adresse.
          }
        }
        await _sitzungEntfernen(prefs, kennung);
        return null;
      });

  /// Was zur Ausfüllhilfe dieses Profils gespeichert ist, ohne den sicheren
  /// Speicher anzufassen. Null auch, wenn es nicht gelesen werden darf.
  static Future<AnbieterStand?> anbieterStand({required String kennung, required String adresse}) =>
      _nacheinander(kennung, () async {
        if (_ohneSpeicher(kennung, adresse)) return null;
        return _anbieterStandLesen(await SharedPreferences.getInstance(), kennung);
      });

  /// Null, wenn nichts hinterlegt ist oder das Speichern nicht zu Ende kam.
  static AnbieterStand? _anbieterStandLesen(SharedPreferences prefs, String kennung) {
    try {
      final j = jsonDecode(prefs.getString(_schluessel(_anbieterStand, kennung)) ?? '') as Map<String, dynamic>;
      return (
        benutzer: j['benutzer'] as String,
        herkunft: j['herkunft'] as String?,
        automatik: j['automatik'] == true,
        ruht: j['ruht'] == true,
        bereit: j['bereit'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  /// Die Zugangsdaten beim Anbieter, nur für die Instanzadresse, für die sie
  /// hinterlegt wurden; bei einer anderen werden sie gelöscht.
  static Future<AnbieterZugang?> anbieterLaden({required String kennung, required String adresse}) =>
      _nacheinander(kennung, () async {
        if (_ohneSpeicher(kennung, adresse)) return null;
        final prefs = await SharedPreferences.getInstance();
        if (_anbieterStandLesen(prefs, kennung) == null) return null;
        final text = await _zugriff<String?>(() => _sicher.read(key: _schluessel(_anbieter, kennung)));
        try {
          final j = jsonDecode(text ?? '') as Map<String, dynamic>;
          final instanz = Instanzadresse.ausEingabe(j['instanzadresse'] as String, http: testbetriebAktiv);
          if (instanz != null && instanz == Instanzadresse.ausAnmeldung(adresse, http: testbetriebAktiv)) {
            return (
              benutzer: j['benutzer'] as String,
              passwort: j['passwort'] as String,
              herkunft: j['herkunft'] as String?,
              knopf: j['knopf'] as String?,
            );
          }
        } catch (_) {
          // Unbrauchbar: wie eine fremde Adresse.
        }
        await _anbieterEntfernen(prefs, kennung);
        return null;
      });

  /// Hinterlegt die Zugangsdaten beim Anbieter für die Instanz unter
  /// [adresse], ohne Selbstanmeldung. Falsch: Nichts gespeichert (Testzugang,
  /// zweite Instanz oder keine gültige Adresse).
  static Future<bool> anbieterSpeichern(AnbieterZugang z, {required String kennung, required String adresse}) =>
      _nacheinander(kennung, () async {
        if (_ohneSpeicher(kennung, adresse)) return false;
        final instanz = Instanzadresse.ausAnmeldung(adresse, http: testbetriebAktiv)?.anzeige;
        if (instanz == null) return false;
        final prefs = await SharedPreferences.getInstance();
        await _anbieterSchreiben(prefs, kennung, z, instanz, automatik: false, ruht: false);
        return true;
      });

  /// Merkt sich aus einer Anmeldung die bestätigte Herkunft und den
  /// Anbieter-Knopf; Haken und Ruhe bleiben. Nur, solange noch hinterlegt ist,
  /// was [z] nennt.
  static Future<void> anbieterMerken(AnbieterZugang z, {required String kennung, required String adresse}) =>
      _nacheinander(kennung, () async {
        if (_ohneSpeicher(kennung, adresse)) return;
        final instanz = Instanzadresse.ausAnmeldung(adresse, http: testbetriebAktiv)?.anzeige;
        final prefs = await SharedPreferences.getInstance();
        final stand = _anbieterStandLesen(prefs, kennung);
        if (instanz == null || stand == null || stand.benutzer != z.benutzer) return;
        await _anbieterSchreiben(prefs, kennung, z, instanz, automatik: stand.automatik, ruht: stand.ruht);
      });

  static Future<void> _anbieterSchreiben(
    SharedPreferences prefs,
    String kennung,
    AnbieterZugang z,
    String instanz, {
    required bool automatik,
    required bool ruht,
  }) async {
    // Erst als unvollständig merken: Scheitert das Schreiben, gilt nichts als
    // hinterlegt, und Löschen findet trotzdem den Rest.
    await _geschrieben(prefs.setString(_schluessel(_anbieterStand, kennung), '{}'));
    await _zugriff(() => _sicher.write(
          key: _schluessel(_anbieter, kennung),
          value: jsonEncode({
            'benutzer': z.benutzer,
            'passwort': z.passwort,
            'herkunft': z.herkunft,
            'knopf': z.knopf,
            'instanzadresse': instanz,
          }),
        ));
    await _anbieterStandSchreiben(prefs, kennung, (
      benutzer: z.benutzer,
      herkunft: z.herkunft,
      automatik: automatik,
      ruht: ruht,
      bereit: z.herkunft != null && z.knopf != null,
    ));
  }

  static Future<void> _anbieterStandSchreiben(SharedPreferences prefs, String kennung, AnbieterStand s) =>
      _geschrieben(prefs.setString(
        _schluessel(_anbieterStand, kennung),
        jsonEncode({
          'benutzer': s.benutzer,
          'herkunft': s.herkunft,
          'automatik': s.automatik,
          'ruht': s.ruht,
          'bereit': s.bereit,
        }),
      ));

  /// Setzt den Haken „moocp meldet sich selbst an“; nur mit hinterlegten Daten.
  static Future<void> anbieterAutomatik(bool an, {required String kennung, required String adresse}) =>
      _nacheinander(kennung, () async {
        if (_ohneSpeicher(kennung, adresse)) return;
        final prefs = await SharedPreferences.getInstance();
        final s = _anbieterStandLesen(prefs, kennung);
        if (s == null) return;
        await _anbieterStandSchreiben(
            prefs, kennung, (benutzer: s.benutzer, herkunft: s.herkunft, automatik: an, ruht: s.ruht, bereit: s.bereit));
      });

  /// Sperrt die Selbstanmeldung ([ruht] wahr, vor dem Absenden des Passworts)
  /// oder hebt die Sperre auf. Prüfen und Schreiben in einem Vorgang: Wahr
  /// nur, wenn sich damit etwas geändert hat, also höchstens einer von zwei
  /// gleichzeitigen Versuchen absenden darf; gesperrt wird nur mit dem Haken.
  static Future<bool> anbieterRuhe(bool ruht, {required String kennung, required String adresse}) =>
      _nacheinander(kennung, () async {
        if (_ohneSpeicher(kennung, adresse)) return false;
        final prefs = await SharedPreferences.getInstance();
        final s = _anbieterStandLesen(prefs, kennung);
        if (s == null || s.ruht == ruht || (ruht && !s.automatik)) return false;
        await _anbieterStandSchreiben(
            prefs, kennung, (benutzer: s.benutzer, herkunft: s.herkunft, automatik: s.automatik, ruht: ruht, bereit: s.bereit));
        return true;
      });

  static Future<void> anbieterLoeschen({required String kennung, String? adresse}) => _nacheinander(kennung, () async {
        if (_ohneSpeicher(kennung, adresse)) return;
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getString(_schluessel(_anbieterStand, kennung)) == null) return;
        await _anbieterEntfernen(prefs, kennung);
      });

  static Future<void> _anbieterEntfernen(SharedPreferences prefs, String kennung) async {
    await _zugriff(() => _sicher.delete(key: _schluessel(_anbieter, kennung)), fehltIstEgal: true);
    await _geschrieben(prefs.remove(_schluessel(_anbieterStand, kennung)));
  }

  /// Entfernt die gespeicherte SSO-Sitzung.
  static Future<void> sitzungLoeschen({required String kennung, String? adresse}) =>
      _nacheinander(kennung, () async {
        if (_ohneSpeicher(kennung, adresse)) return;
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getString(_schluessel(_sitzungStand, kennung)) == null) return;
        await _sitzungEntfernen(prefs, kennung);
      });

  static Future<void> _sitzungEntfernen(SharedPreferences prefs, String kennung) async {
    await _geschriebenMitWiederholung(() => prefs.setString(_schluessel(_sitzungStand, kennung), _verworfen));
    await _zugriff(() => _sicher.delete(key: _schluessel(_sitzung, kennung)), fehltIstEgal: true);
    await _geschrieben(prefs.remove(_schluessel(_sitzungStand, kennung)));
  }

  // Im Testbetrieb mit Testzugang (testzugang.dart) kommen die Zugangsdaten
  // aus der Datei, nicht aus dem Speicher, und das Testprofil trägt oft die
  // Kennung des Standardprofils: Haken, Benutzername und Passwort lägen unter
  // denselben Schlüsseln wie die der echten Anmeldung. Darum schreiben und
  // löschen die Methoden unten dort nichts -- weder in die gemeinsamen
  // shared_preferences noch in den sicheren Speicher. Ebenso in einer zweiten
  // Instanz (MOOCP_INSTANZ).

  /// Merkt sich den Haken.
  ///
  /// [onFlagWritten] runs as soon as the flag itself is stored. If a later
  /// step fails (removing the stored data after unticking), the caller still
  /// knows that the stored flag is [an] (#422).
  static Future<void> merkenSetzen(bool an,
      {String kennung = Profil.standardKennung, String? adresse, void Function()? onFlagWritten}) async {
    if (!an) return loeschen(kennung: kennung, adresse: adresse, onFlagWritten: onFlagWritten);
    if (_ohneSpeicher(kennung, adresse)) return;
    await _nacheinander(kennung, () async {
      final prefs = await SharedPreferences.getInstance();
      await _geschrieben(prefs.setBool(_schluessel(_merken, kennung), true));
      onFlagWritten?.call();
    });
  }

  /// Nach erfolgreicher Anmeldung, nur mit gesetztem Haken
  /// (anmeldung.dart, [anmeldenUndSpeichern]). [instanzadresse]: die
  /// Instanzadresse, mit der diese Anmeldung gelang, als Text
  /// (MoodleZugang.instanz). [adresse]: die Adresse des Profils, nur für die
  /// Zuordnung des Testzugangs. Ist [instanzadresse] keine https-Adresse einer
  /// Instanz, wird sie nicht gespeichert, und das Passwort lässt sich nie lesen.
  static Future<void> speichern(String benutzer, String passwort,
      {String kennung = Profil.standardKennung, String? adresse, required String instanzadresse}) => _nacheinander(kennung, () async {
    if (_ohneSpeicher(kennung, adresse)) return;
    final prefs = await SharedPreferences.getInstance();
    // Die Instanzadresse gibt das Paar zum Lesen frei. Erst entfernen,
    // dann Benutzername und Passwort erneuern, zuletzt die Adresse schreiben.
    await _geschrieben(prefs.remove(_schluessel(_instanzadresse, kennung)));
    await _geschrieben(prefs.setBool(_schluessel(_merken, kennung), true));
    await _alteSchluesselEntfernen(prefs, kennung);
    await _geschrieben(prefs.setString(_schluessel(_benutzer, kennung), benutzer));
    await _zugriff(() => _sicher.write(key: _schluessel(_passwort, kennung), value: passwort));
    final neu = Instanzadresse.ausEingabe(instanzadresse)?.anzeige;
    if (neu != null) {
      await _geschrieben(prefs.setString(_schluessel(_instanzadresse, kennung), neu));
    }
  });

  /// Entfernt Benutzername und Passwort ausdrücklich. [onFlagWritten]: see
  /// [merkenSetzen].
  static Future<void> loeschen({String kennung = Profil.standardKennung, String? adresse, void Function()? onFlagWritten}) =>
      _nacheinander(kennung, () async {
    if (_ohneSpeicher(kennung, adresse)) return;
    final prefs = await SharedPreferences.getInstance();
    await _geschriebenMitWiederholung(() => prefs.setBool(_schluessel(_merken, kennung), false));
    onFlagWritten?.call();
    await _neueSchluesselEntfernen(prefs, kennung);
    await _alteSchluesselEntfernen(prefs, kennung);
  });

  static Future<void> _neueSchluesselEntfernen(SharedPreferences prefs, String kennung) async {
    // Bleibt das Passwort liegen, muss der nächste Start erneut aufräumen.
    await _zugriff(() => _sicher.delete(key: _schluessel(_passwort, kennung)), fehltIstEgal: true);
    await _geschrieben(prefs.remove(_schluessel(_instanzadresse, kennung)));
    await _geschrieben(prefs.remove(_schluessel(_benutzer, kennung)));
  }

  /// Räumt die Schlüssel älterer Versionen weg (siehe oben): gelesen werden
  /// sie nie, so gibt es je Profil genau ein gespeichertes Passwort.
  static Future<void> _alteSchluesselEntfernen(SharedPreferences prefs, String kennung) async {
    await _geschrieben(prefs.remove(_schluessel(_alterBenutzer, kennung)));
    await _geschrieben(prefs.remove(_schluessel(_alteHerkunft, kennung)));
    await _zugriff(() => _sicher.delete(key: _schluessel(_altesPasswort, kennung)), fehltIstEgal: true);
  }

  /// shared_preferences meldet eine Datei, die sich nicht schreiben lässt, oft
  /// nur mit false. Der Vorgang muss dann als Fehler gemeldet werden.
  static Future<void> _geschrieben(Future<bool> vorgang) async {
    if (!await vorgang) throw const FileSystemException('Einstellungen nicht geschrieben');
  }

  /// Beim Ausschalten des Hakens gab es in der bisherigen Oberfläche zwei
  /// Schreibchancen für `false`. Eine erste `false`-Rückgabe darf daher nicht
  /// verhindern, dass das Löschen versucht wird.
  static Future<void> _geschriebenMitWiederholung(
    Future<bool> Function() vorgang,
  ) async {
    if (await vorgang()) return;
    if (!await vorgang()) throw const FileSystemException('Einstellungen nicht geschrieben');
  }

  /// Verwirft nur das Passwort, nachdem Moodle es abgelehnt hat (E7). Haken
  /// und Benutzername bleiben: Die Lehrkraft muss nur das Passwort neu
  /// eingeben, und eine Anmeldung mit Haken speichert es wieder. Ohne
  /// Passwort meldet weder der Start noch ein Profilwechsel von selbst an --
  /// sonst erzeugte jeder weitere Versuch mit dem veralteten Passwort einen
  /// Fehlversuch mehr, bis Moodle das Konto sperrt.
  static Future<void> passwortVerwerfen({String kennung = Profil.standardKennung, String? adresse}) =>
      _nacheinander(kennung, () async {
    if (_ohneSpeicher(kennung, adresse)) return;
    await _zugriff(() => _sicher.delete(key: _schluessel(_passwort, kennung)), fehltIstEgal: true);
  });

  /// Verwirft das Passwort nur, wenn noch genau dieses Paar gespeichert ist:
  /// derselbe Benutzername, dasselbe Passwort, dieselbe Instanzadresse. Hat die
  /// Lehrkraft inzwischen neue Anmeldedaten gespeichert, bleiben sie. Liefert,
  /// ob verworfen wurde.
  ///
  /// The stored instance address goes first, then the password (#423):
  /// without the address, [laden] never reads the password again, so a
  /// deletion that fails (locked keyring) cannot send it again after a
  /// restart. true means: the rejected password is not used again. Throws
  /// only if neither the address nor the password could be removed.
  static Future<bool> passwortVerwerfenWennGleich({
    String kennung = Profil.standardKennung,
    String? adresse,
    required String benutzer,
    required String passwort,
    required String? instanzadresse,
  }) =>
      // Vergleichen und Löschen in einem Vorgang: Dazwischen darf kein
      // Speichern neuer Anmeldedaten liegen (_nacheinander).
      _nacheinander(kennung, () async {
        if (_ohneSpeicher(kennung, adresse)) return false;
        final prefs = await SharedPreferences.getInstance();
        if (!(prefs.getBool(_schluessel(_merken, kennung)) ?? false)) return false;
        if (prefs.getString(_schluessel(_benutzer, kennung)) != benutzer) return false;
        final gespeichert = prefs.getString(_schluessel(_instanzadresse, kennung));
        final abgelehnt = instanzadresse == null ? null : Instanzadresse.ausEingabe(instanzadresse)?.anzeige;
        if (abgelehnt == null || gespeichert == null || Instanzadresse.ausEingabe(gespeichert)?.anzeige != abgelehnt) {
          return false;
        }
        // Compare, so that a newer password saved in the meantime stays. If
        // the secure storage cannot be read (locked keyring), the rejected
        // password may still be stored: invalidate anyway (#423).
        try {
          if (await _zugriff<String?>(() => _sicher.read(key: _schluessel(_passwort, kennung))) != passwort) return false;
        } catch (_) {}
        Object? bindingError;
        try {
          await _geschriebenMitWiederholung(() => prefs.remove(_schluessel(_instanzadresse, kennung)));
        } catch (e) {
          bindingError = e;
        }
        try {
          await _zugriff(() => _sicher.delete(key: _schluessel(_passwort, kennung)), fehltIstEgal: true);
        } catch (_) {
          // Without the address the password is never read again; the next
          // saving overwrites it, unticking deletes it.
          if (bindingError != null) rethrow;
        }
        return true;
      });
}
