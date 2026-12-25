import 'dart:io';

import 'anmeldedaten.dart';
import 'freigabe.dart';
import 'mcp/kanal.dart';
import 'mcp/mcp_dienst.dart';
import 'moodle/moodle_zugang.dart';
import 'moodle/sso_anmeldung.dart' show SsoStand;
import 'plattform/linux_schluesselbund.dart';
import 'print_preparation/checker.dart';
import 'profil.dart';
import 'protokoll.dart';
import 'testschalter.dart';
import 'testzugang.dart';

/// Ein Profil zur Laufzeit: Zugang, Freigaben, MCP-Server (E31) und
/// Druckaufbereitungs-Prüfer (E44).
class Instanz {
  Instanz(this.moodle, this.freigaben, this.dienst, {PrintPreparationChecker? printPreparation})
      : printPreparation = printPreparation ?? PrintPreparationChecker(moodle);
  final MoodleZugang moodle;
  final Freigaben freigaben;
  final McpDienst dienst;
  final PrintPreparationChecker printPreparation;
}

/// Eingaben einer Anmeldung, festgehalten bevor sie asynchron beginnt.
class AnmeldeAuftrag {
  const AnmeldeAuftrag({
    required this.instanz,
    required this.profil,
    required this.adresse,
    required this.benutzer,
    required this.passwort,
    required this.merken,
  });
  final Instanz instanz;
  final Profil profil;
  final String adresse;
  final String benutzer;
  final String passwort;
  final bool merken;
}

/// Wie der Start bis zur Anmeldung ausgeht.
enum StartAusgang {
  /// Ein Update-Installer läuft: Die App beendet sich.
  beenden,

  /// Es geht nicht weiter: ohne Einrichtung (die App läuft dann nicht) oder
  /// weil die Oberfläche weg ist.
  abgebrochen,

  /// Eingerichtet; der Aufrufer meldet an.
  bereit,
}

/// Die Schritte des Starts bis zur Anmeldung in fester Reihenfolge (E13, E35):
///
/// 1. [update] der App. Liefert true, wenn ein Installer läuft; dann endet der
///    Start. Ein Update bringt auch neue Skills, und die Einrichtung soll nicht
///    die Version einrichten, die gleich ersetzt wird.
/// 2. [pluginPruefung]: je Plugin Schnittstelle und Update
///    (plugin/plugin_update.dart), nach dem Update der App, weil eine neue App
///    eine andere Schnittstelle bieten kann, und vor der Zustimmung, damit sie
///    nach einem Update des Plugins gleich dem neuen Stand gilt. Liefert true,
///    wenn der Installer von moocp läuft (ein Plugin verlangte eine neuere
///    Schnittstelle); dann endet der Start.
/// 3. [pluginZustimmung]: die Lehrkraft entscheidet über Plugins, die neu
///    oder geändert sind. Vor der Einrichtung, weil Plugins eigene Skills
///    mitbringen, die die Einrichtung behandelt.
/// 4. [pluginsStarten]: die angenommenen Plugins starten, einmal je App. Vor
///    der Einrichtung und vor dem MCP-Server, damit jede Sitzung ihre
///    Werkzeuge schon vorfindet.
/// 5. [einrichtungUndAnmeldung] ([testprofilVorEinrichtungStarten]): erst die
///    Einrichtung der KI-Werkzeuge, dann die Anmeldung.
///
/// [weiter] sagt vor jedem Schritt nach dem ersten, ob die Oberfläche noch da
/// ist; sonst stünde ein Dialog vor einem Fenster, das nicht mehr besteht.
Future<StartAusgang> startBisAnmeldung({
  required Future<bool> Function() update,
  required Future<bool> Function() pluginPruefung,
  required Future<void> Function() pluginZustimmung,
  required Future<void> Function() pluginsStarten,
  required Future<bool> Function() einrichtungUndAnmeldung,
  required bool Function() weiter,
}) async {
  if (await update()) return StartAusgang.beenden;
  if (!weiter()) return StartAusgang.abgebrochen;
  if (await pluginPruefung()) return StartAusgang.beenden;
  if (!weiter()) return StartAusgang.abgebrochen;
  await pluginZustimmung();
  if (!weiter()) return StartAusgang.abgebrochen;
  await pluginsStarten();
  if (!weiter()) return StartAusgang.abgebrochen;
  return await einrichtungUndAnmeldung() ? StartAusgang.bereit : StartAusgang.abgebrochen;
}

/// Der letzte Schritt des Starts (E13, E31): Der MCP-Server eines Profils
/// startet erst, wenn die App eingerichtet ist ([eingerichtet]) und dieses
/// Profil angemeldet ist – ohne Ausnahme, auch wenn dort ein Plugin
/// eingeschaltet ist. Aufgerufen nach jeder Anmeldung (main.dart,
/// _mcpStarten); ein Server, der schon läuft, bleibt, wie er ist. Danach
/// bleibt er an, auch nach „Abmelden“: Ein Stopp risse laufenden Sitzungen
/// der KI-Werkzeuge die Verbindung ab; die Werkzeuge melden dann „Nicht
/// angemeldet“. Ein Server, der nicht startet, steht mit dem Typ des Fehlers
/// in [protokoll] und hält die übrigen nicht auf.
Future<void> mcpServerStarten(
  List<Instanz> instanzen, {
  required bool eingerichtet,
  required Protokoll protokoll,
}) async {
  if (!eingerichtet) return;
  for (final i in instanzen) {
    if (!i.moodle.angemeldet || i.dienst.laeuft) continue;
    try {
      await i.dienst.starten();
    } catch (e) {
      protokoll.eintrag(
        Art.fehler,
        'MCP-Server (${i.dienst.profil.name}) startet nicht: '
        // Die Meldungen des Kanals nennen nie einen Pfad (kanal.dart).
        '${e is KanalFehler ? e.text : e.runtimeType}',
      );
    }
  }
}

/// Hält den normalen Start bei der Einrichtung an; nur eine explizite
/// Testprofilbindung darf die Testanmeldung vor dem Einrichtungsdialog starten.
Future<bool> testprofilVorEinrichtungStarten({
  required bool gebunden,
  required Future<void> Function() anmelden,
  required Future<bool> Function() einrichtungPruefen,
}) async {
  if (gebunden) await anmelden();
  if (!await einrichtungPruefen()) return false;
  if (!gebunden) await anmelden();
  return true;
}

/// Gibt gespeicherte Zugangsdaten nur zurück, wenn das Profil nach dem Laden
/// noch ausgewählt ist.
Future<Anmeldedaten?> gespeicherteAnmeldedatenVerwenden({
  required Future<Anmeldedaten> Function() laden,
  required bool Function() zielIstAktiv,
  required void Function(Anmeldedaten) anwenden,
}) async {
  final daten = await laden();
  if (!zielIstAktiv()) return null;
  anwenden(daten);
  return daten;
}

/// Ein Profil wechselt auf die Anmeldung über die Moodle-Seite: Gespeichertes
/// (Haken, Benutzername, Passwort und Instanzadresse, E7, E40) wird gelöscht,
/// auf demselben Weg wie beim Abwählen von „Anmeldedaten speichern“ -- ein
/// SSO-Profil speichert nichts (E41).
Future<void> gespeicherteAnmeldedatenFuerSsoLoeschen(Profil profil, Protokoll protokoll) async {
  await Anmeldedaten.merkenSetzen(false, kennung: profil.kennung, adresse: profil.adresse);
  protokoll.eintrag(Art.anmeldung, 'Gespeicherte Anmeldedaten gelöscht (Anmeldung im Browser)');
}

/// Der Wechsel eines Profils auf die Anmeldung über die Moodle-Seite: erst
/// löschen, dann [umstellen] (die Anmeldeart setzen und speichern).
/// Andersherum bliebe bei einem Abbruch dazwischen ein SSO-Profil mit
/// gespeichertem Passwort, das nach der Rückkehr zu Benutzername und Passwort
/// wieder gelesen würde (E7, E41).
///
/// Scheitert das Löschen, wird nicht umgestellt und [sitzungBeenden] beendet
/// eine schon gelungene Anmeldung im Browser: In einem Passwort-Profil böte die
/// App nach ihrem Ablauf keine neue an. Liefert dann den Hinweis für die
/// Lehrkraft, sonst null.
Future<String?> aufSsoWechseln(
  Profil profil,
  Protokoll protokoll, {
  required Future<void> Function() umstellen,
  Future<void> Function()? sitzungBeenden,
}) async {
  try {
    await gespeicherteAnmeldedatenFuerSsoLoeschen(profil, protokoll);
  } catch (e) {
    protokoll.eintrag(
      Art.fehler,
      'Gespeicherte Anmeldedaten nicht gelöscht (${e.runtimeType}): Anmeldeart nicht gewechselt',
    );
    await sitzungBeenden?.call();
    return [
      'Die gespeicherten Anmeldedaten ließen sich nicht löschen; die Anmeldeart bleibt '
          '„Benutzername und Passwort“.',
      if (sitzungBeenden != null) 'Sie sind wieder abgemeldet.',
      if (e is SchluesselbundFehler) e.meldung,
    ].join(' ');
  }
  await umstellen();
  return null;
}

/// Meldet beim Start die Profile an, die nicht das sichtbare sind ([sichtbar]
/// meldet main.dart selbst an, mit den Feldern im Fenster): jedes mit Haken und
/// gespeicherten Anmeldedaten (E7, E32). Sonst wären sie erst erreichbar,
/// nachdem die Lehrkraft jedes einmal ausgewählt hat, und ihr MCP-Server
/// fehlte bis dahin. Es gelten dieselben Grenzen wie für das sichtbare Profil:
/// ein Versuch je Profil; lehnt Moodle das Passwort ab, wird es verworfen
/// ([passwortVerwerfen]), damit kein weiterer Start damit anmeldet; war Moodle
/// nicht erreichbar, bleibt es gespeichert. Ein Profil ohne Adresse, mit
/// Testzugang oder schon angemeldet bleibt, wie es ist. Ein Fehler steht mit
/// seiner Art im Protokoll des Profils, nie mit seinem Text, und hält die
/// übrigen Profile nicht auf. Den MCP-Server startet danach der Aufrufer.
/// Das gespeicherte Passwort geht nur an die Instanzadresse, zu der es gehört
/// ([Anmeldedaten.instanzadresse], E40).
///
/// Wählt die Lehrkraft ein Profil, während diese Runde läuft, gibt es trotzdem
/// nur einen Versuch je Profil (E7, #284): Unmittelbar vor dem Versuch fragt die
/// Runde [beanspruchen]; ist das Profil schon vergeben (die Oberfläche meldet
/// es selbst an), lässt sie es aus. Den laufenden Versuch reicht sie an
/// [versuchLaeuft], damit ein Profilwechsel nur auf ihn wartet. Lehnt Moodle
/// ab, erfährt es [abgelehnt] mit dem Passwort, auch wenn das Verwerfen im
/// Speicher scheitert; endet der Versuch ohne klaren Ausgang (weder angemeldet
/// noch abgelehnt noch „nicht erreichbar“), erfährt es [unklar]. Lässt sich
/// ein abgelehntes Passwort nicht verwerfen, erfährt es [discardFailed] (#423). Verworfen wird nur, solange noch genau das abgelehnte
/// Paar gespeichert ist (Anmeldedaten.passwortVerwerfenWennGleich); hat die
/// Lehrkraft inzwischen neue Anmeldedaten gespeichert, bleiben sie.
Future<void> weitereProfileAnmelden(
  List<Instanz> instanzen, {
  required Instanz sichtbar,
  Future<Anmeldedaten> Function(Profil profil)? laden,
  Future<void> Function(Profil profil)? passwortVerwerfen,
  Future<void> Function(Instanz instanz, String adresse, String benutzer, String passwort, String? instanzadresse)? anmelden,
  bool Function(Instanz instanz)? beanspruchen,
  void Function(Instanz instanz, Future<void> versuch)? versuchLaeuft,
  void Function(Instanz instanz, String passwort)? abgelehnt,
  void Function(Instanz instanz, String passwort)? unklar,
  void Function(Instanz instanz, Object error)? discardFailed,
  void Function(Instanz instanz, String hinweis)? sitzungHinweis,
}) async {
  laden ??= (p) => Anmeldedaten.laden(kennung: p.kennung, adresse: p.adresse);
  anmelden ??= (i, adresse, benutzer, passwort, instanzadresse) =>
      i.moodle.anmelden(adresse, benutzer, passwort, erwarteteInstanzadresse: instanzadresse);
  for (final instanz in instanzen) {
    final profil = instanz.dienst.profil;
    if (identical(instanz, sichtbar) || instanz.moodle.angemeldet) continue;
    if (profil.adresse.isEmpty || Testzugang.fuer(profil) != null) continue;
    // Ein SSO-Profil meldet nie von selbst an: Der Browser öffnet sich nur auf
    // einen Klick der Lehrkraft (E41). Nur eine gespeicherte Sitzung wird
    // wiederhergestellt, ein Versuch wie beim Passwort.
    if (profil.anmeldeart == Anmeldeart.sso) {
      if (beanspruchen != null && !beanspruchen(instanz)) continue;
      final versuch = ssoSitzungWiederherstellen(instanz).then((hinweis) {
        if (hinweis != null) sitzungHinweis?.call(instanz, hinweis);
      });
      versuchLaeuft?.call(instanz, versuch);
      await versuch;
      continue;
    }
    final protokoll = instanz.dienst.protokoll;
    final Anmeldedaten d;
    try {
      d = await laden(profil);
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Anmeldedaten: Speicher nicht erreichbar (${e.runtimeType})');
      continue;
    }
    if (!d.merken || d.benutzer == null) continue;
    if (d.passwort == null) {
      protokoll.eintrag(
        Art.anmeldung,
        d.instanzHinweis != null
            ? 'Gespeichertes Passwort nicht verwendet: Adresse passt nicht zur gespeicherten Instanzadresse -- bitte in der App anmelden'
            : d.speicherProblem == null
                ? 'Kein gespeichertes Passwort (nicht lesbar oder verworfen) -- bitte in der App anmelden'
                : 'Gespeichertes Passwort nicht gelesen: ${d.speicherProblem}',
      );
      continue;
    }
    // Nach dem Laden und ohne await bis zum Versuch: Was hier beansprucht
    // ist, kann die Oberfläche nicht mehr beanspruchen, und umgekehrt.
    if (beanspruchen != null && !beanspruchen(instanz)) continue;
    protokoll.eintrag(Art.anmeldung, 'Melde mit gespeicherten Anmeldedaten an');
    final versuch = _startversuch(
      instanz,
      d,
      anmelden: anmelden,
      passwortVerwerfen: passwortVerwerfen,
      abgelehnt: abgelehnt,
      unklar: unklar,
      discardFailed: discardFailed,
    );
    versuchLaeuft?.call(instanz, versuch);
    await versuch;
  }
}

/// Speichert oder löscht ([stand] null) die SSO-Sitzung dieses Profils
/// ([MoodleZugang.ssoStandGeaendert]). Der Zugriff auf den Speicher beginnt
/// sofort, ohne await davor: Die Reihenfolge der Aufrufe bleibt erhalten.
/// Liefert bei einem Fehler den Hinweis für die Lehrkraft; die laufende
/// Anmeldung gilt trotzdem. Weicht nie auf eine Datei aus.
Future<String?> ssoSitzungFesthalten(Instanz instanz, SsoStand? stand) async {
  final profil = instanz.dienst.profil;
  try {
    await (stand == null
        ? Anmeldedaten.sitzungLoeschen(kennung: profil.kennung, adresse: profil.adresse)
        : Anmeldedaten.sitzungSpeichern(stand, kennung: profil.kennung, adresse: profil.adresse));
    return null;
  } catch (e) {
    final was = stand == null ? 'gelöscht' : 'gespeichert';
    // Nur der Typ: Ein Fehlertext könnte Cookies enthalten (A4, E11).
    instanz.dienst.protokoll.eintrag(Art.fehler, 'SSO-Sitzung nicht $was: Speicher nicht erreichbar (${e.runtimeType})');
    final grund = e is SchluesselbundFehler ? ' ${e.meldung}' : '';
    return stand == null
        ? 'Die gespeicherte Anmeldung ließ sich nicht löschen; sie wird nicht mehr verwendet.$grund'
        : 'Die Anmeldung wird nicht gespeichert: Nach einem Neustart melden Sie sich neu an.$grund';
  }
}

/// „Abmelden“ per Klick: meldet ab und wartet, höchstens [frist], auf das
/// Löschen der gespeicherten Sitzung ([loeschen], nach dem Abmelden gefragt).
/// Liefert den Hinweis, wenn sie nicht gelöscht ist, sonst null.
Future<String?> abmeldenMitHinweis(
  MoodleZugang moodle,
  Future<String?>? Function() loeschen, {
  Duration frist = const Duration(seconds: 5),
}) async {
  await moodle.abmeldenInMoodle();
  return await loeschen()?.timeout(frist, onTimeout: () => 'Die gespeicherte Anmeldung ist noch nicht gelöscht.');
}

/// Stellt beim Start oder Profilwechsel die gespeicherte SSO-Sitzung dieses
/// Profils wieder her (E41, #638). Ein Profil mit Passwort oder ohne Haken hat
/// keine; was dort noch liegt, wird gelöscht. [beginnt] läuft, wenn etwas
/// gespeichert ist, vor dem Griff zum Schlüsselbund: Der kann auf das Entsperren
/// warten, und das Formular soll so lange nichts annehmen. Hat sich derweil
/// Profil oder Anmeldung trotzdem geändert, wird nichts wiederhergestellt. Liefert den Hinweis für die Lehrkraft, wenn die Anmeldung
/// nicht gelang, sonst null (auch ohne gespeicherte Sitzung). Endet nie mit
/// einem Fehler.
Future<String?> ssoSitzungWiederherstellen(Instanz instanz, {void Function()? beginnt}) async {
  final profil = instanz.dienst.profil;
  final protokoll = instanz.dienst.protokoll;
  // Auch eine abgelaufene, auf deren Neuanmeldung Aufrufe warten, bleibt.
  if (instanz.moodle.anmeldungBesteht) return null;
  if (profil.anmeldeart != Anmeldeart.sso || !profil.anmeldungAufrechterhalten) {
    return ssoSitzungFesthalten(instanz, null);
  }
  final anmeldeStand = instanz.moodle.anmeldeStand;
  final SsoStand? stand;
  try {
    if (!await Anmeldedaten.sitzungVorhanden(kennung: profil.kennung, adresse: profil.adresse)) return null;
    beginnt?.call();
    stand = await Anmeldedaten.sitzungLaden(kennung: profil.kennung, adresse: profil.adresse);
  } catch (e) {
    protokoll.eintrag(Art.fehler, 'Gespeicherte SSO-Sitzung nicht gelesen (${e.runtimeType})');
    final grund = e is SchluesselbundFehler ? ' ${e.meldung}' : '';
    return 'Die gespeicherte Anmeldung ließ sich nicht lesen; bitte im Browser anmelden.$grund';
  }
  final jetzt = instanz.dienst.profil;
  if (stand == null ||
      jetzt.anmeldeart != Anmeldeart.sso ||
      !jetzt.anmeldungAufrechterhalten ||
      jetzt.adresse != profil.adresse ||
      instanz.moodle.anmeldeStand != anmeldeStand) {
    return null;
  }
  instanz.moodle.ssoAufrechterhalten = true;
  protokoll.eintrag(Art.anmeldung, 'Melde mit der gespeicherten SSO-Sitzung an');
  try {
    if (await instanz.moodle.ssoWiederherstellen(profil.adresse, stand.cookies)) return null;
  } on NichtAngemeldet {
    return null;
  } catch (e) {
    protokoll.eintrag(Art.fehler, 'Gespeicherte SSO-Sitzung nicht geprüft (${e.runtimeType}), sie bleibt gespeichert');
    return 'Moodle war nicht erreichbar. Die Anmeldung bleibt gespeichert; '
        'ein Profilwechsel oder der nächste Start versucht es erneut.';
  }
  protokoll.eintrag(Art.anmeldung, 'Gespeicherte SSO-Sitzung abgelaufen, gelöscht');
  return await ssoSitzungFesthalten(instanz, null) ??
      'Die gespeicherte Anmeldung ist abgelaufen; bitte im Browser neu anmelden.';
}

/// Ein Versuch der Startrunde ([weitereProfileAnmelden]); endet nie mit einem
/// Fehler.
Future<void> _startversuch(
  Instanz instanz,
  Anmeldedaten d, {
  required Future<void> Function(Instanz instanz, String adresse, String benutzer, String passwort, String? instanzadresse) anmelden,
  required Future<void> Function(Profil profil)? passwortVerwerfen,
  void Function(Instanz instanz, String passwort)? abgelehnt,
  void Function(Instanz instanz, String passwort)? unklar,
  void Function(Instanz instanz, Object error)? discardFailed,
}) async {
  final profil = instanz.dienst.profil;
  final protokoll = instanz.dienst.protokoll;
  try {
    await anmelden(instanz, profil.adresse, d.benutzer!, d.passwort!, d.instanzadresse);
  } on MoodleNichtErreichbar {
    protokoll.eintrag(Art.fehler, 'Anmeldung beim Start: Moodle nicht erreichbar -- im Profil „Anmelden“ versucht es erneut');
  } on MoodleAnmeldungAbgelehnt {
    abgelehnt?.call(instanz, d.passwort!);
    try {
      var verworfen = true;
      if (passwortVerwerfen != null) {
        await passwortVerwerfen(profil);
      } else {
        verworfen = await Anmeldedaten.passwortVerwerfenWennGleich(
          kennung: profil.kennung,
          adresse: profil.adresse,
          benutzer: d.benutzer!,
          passwort: d.passwort!,
          instanzadresse: d.instanzadresse,
        );
      }
      if (verworfen) {
        protokoll.eintrag(
          Art.anmeldung,
          'Gespeichertes Passwort verworfen: Moodle hat es abgelehnt -- kein weiterer Versuch damit',
        );
      }
    } catch (e) {
      protokoll.eintrag(
        Art.fehler,
        'Gespeichertes Passwort nicht verworfen: Speicher nicht erreichbar (${e.runtimeType})',
      );
      // The window shows it when the profile is chosen (#423).
      discardFailed?.call(instanz, e);
    }
  } catch (e) {
    unklar?.call(instanz, d.passwort!);
    protokoll.eintrag(Art.fehler, 'Anmeldung beim Start fehlgeschlagen (${e.runtimeType})');
  }
}

/// Meldet mit [anmelden] an und sagt danach, ob und wie die Anmeldedaten
/// gespeichert werden (E7, E40): nur nach einer erfolgreichen Anmeldung, nur
/// mit Haken ([merken]) und nicht bei einer automatischen Anmeldung mit
/// gespeicherten Daten ([gespeichert]: sie stehen schon da, und ein Fehler des
/// Speichers soll sie nicht kosten). [anmelden] liefert die Instanzadresse,
/// mit der diese Anmeldung gelang, als Text
/// (MoodleZugang.instanz); zu ihr wird das Passwort gespeichert. Scheitert die
/// Anmeldung, wirft es, und nichts wird gespeichert: Ein Fehlversuch setzt und
/// ersetzt nie Gespeichertes. Liefert das Speichern als Funktion, damit der
/// Aufrufer es starten, darauf warten und einen Fehler des Speichers selbst
/// melden kann (main.dart); null heißt: nichts zu speichern.
Future<Future<void> Function()?> anmeldenUndSpeichern({
  required Future<String> Function() anmelden,
  required bool merken,
  required bool gespeichert,
  required String benutzer,
  required String passwort,
  required String kennung,
  required String adresse,
}) async {
  final instanzadresse = await anmelden();
  if (!merken || gespeichert) return null;
  return () => Anmeldedaten.speichern(benutzer, passwort, kennung: kennung, adresse: adresse, instanzadresse: instanzadresse);
}

/// Ob der Start im Testbetrieb dieses Profil mit seinem Testzugang anmeldet:
/// gebunden und kein SSO-Profil. Ein SSO-Profil meldet nie von selbst an
/// (E41) -- sonst ginge das Passwort aus der Zugangsdatei an das
/// Moodle-Formular neben den Anbietern. main.dart behandelt es als sichtbares
/// Profil wie im normalen Start.
bool testanmeldungBeimStart(Profil profil, Testzugang? zugang) =>
    zugang != null && profil.anmeldeart != Anmeldeart.sso;

/// Meldet gebundene Debug-Testprofile unabhängig von der sichtbaren Auswahl an,
/// SSO-Profile ausgenommen ([testanmeldungBeimStart]).
/// Ohne den Bauschalter des Testbetriebs (testschalter.dart) tut es nichts.
Future<void> testprofileStarten(
  List<Instanz> instanzen,
  Protokoll protokoll, {
  Testzugang? Function(Profil profil)? testzugang,
  Future<Anmeldedaten> Function(Profil profil)? laden,
  Future<void> Function(Instanz instanz, String adresse, String benutzer, String passwort)? anmelden,
}) async {
  if (!testbetriebAktiv) return;
  testzugang ??= Testzugang.fuer;
  laden ??= (p) => Anmeldedaten.laden(kennung: p.kennung, adresse: p.adresse);
  anmelden ??= (i, adresse, benutzer, passwort) => i.moodle.anmelden(adresse, benutzer, passwort);
  for (final instanz in instanzen) {
    final profil = instanz.dienst.profil;
    final zugang = testzugang(profil);
    if (zugang == null) continue;
    if (!testanmeldungBeimStart(profil, zugang)) {
      protokoll.eintrag(
        Art.anmeldung,
        'Testprofil „${profil.name}“: Anmeldung über die Moodle-Seite, keine Anmeldung aus der Zugangsdatei [${profil.kennung}]',
      );
      continue;
    }
    try {
      final daten = await laden(profil);
      if (daten.benutzer == null || daten.passwort == null) {
        throw StateError('Gebundener Testzugang fehlt');
      }
      await anmelden(
        instanz,
        profil.adresse,
        daten.benutzer!,
        daten.passwort!,
      );
      await instanz.dienst.starten();
      protokoll.eintrag(
        Art.anmeldung,
        'Testprofil „${profil.name}“: Anmeldung und MCP-Server bereit [${profil.kennung}]',
      );
    } catch (e) {
      // Feste Kategorien nennen Voraussetzungen, ohne Dateiinhalte oder Eingaben zu übernehmen.
      final grund = switch (e) {
        FileSystemException() => 'Zugangsdatei fehlt oder ist nicht lesbar; Pfad und Dateirechte prüfen',
        StateError() => 'Zugangsdatei unvollständig; TEACHER_USERNAME und TEACHER_PASSWORD müssen gesetzt sein',
        MoodleNichtErreichbar() => 'Moodle nicht erreichbar; Instanzadresse und Netzwerkzugang prüfen',
        MoodleFehler() => 'Moodle-Anmeldung abgelehnt; Dateizugang und Anmeldemöglichkeit prüfen',
        KanalFehler() || SocketException() => 'MCP-Kanal nicht verfügbar; ${e is KanalFehler ? e.text : 'Ordner des Kanals prüfen'}',
        _ => 'Startvoraussetzung fehlgeschlagen (${e.runtimeType})',
      };
      protokoll.eintrag(Art.fehler, 'Testprofil „${profil.name}“ nicht bereit: $grund');
    }
  }
}
