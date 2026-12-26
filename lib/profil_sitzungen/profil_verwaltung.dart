// Profil-Verwaltung (E20, E31, E32, E39): Profile hinzufügen, bearbeiten,
// löschen, Bestätigungsstufe ändern und Adressen in den Einstellungen sichern.

import 'dart:io';

import '../einstellungen.dart';
import '../einstellungen_ort.dart';
import '../freigabe.dart';
import '../mcp/kanal.dart';
import '../moodle/instanzadresse.dart';
import '../moodle/moodle_zugang.dart';
import '../moodle/schreibdatensatz.dart' show Schreibdatensatz;
import '../plugin/entscheidung.dart';
import '../plugin/laufende_plugins.dart';
import '../profil.dart';
import '../protokoll.dart';
import '../testschalter.dart';
import '../testzugang.dart';
import 'instanz_haken.dart';
import 'ports.dart';
import 'typen.dart';

/// Ergebnis von [ProfilVerwaltung.profilUebernehmen].
sealed class ProfilUebernahmeErgebnis {
  const ProfilUebernahmeErgebnis();
}

final class ProfilUebernahmeAbgebrochen extends ProfilUebernahmeErgebnis {
  const ProfilUebernahmeAbgebrochen();
}

final class ProfilUebernahmeFehler extends ProfilUebernahmeErgebnis {
  const ProfilUebernahmeFehler(this.meldung);
  final LoginMessage meldung;
}

final class ProfilUebernahmeErfolg extends ProfilUebernahmeErgebnis {
  const ProfilUebernahmeErfolg({required this.hinzugefuegt});
  final bool hinzugefuegt;
}

/// Ergebnis von [ProfilVerwaltung.profilLoeschen].
sealed class ProfilLoeschErgebnis {
  const ProfilLoeschErgebnis();
}

final class ProfilLoeschenAbgebrochen extends ProfilLoeschErgebnis {
  const ProfilLoeschenAbgebrochen();
}

final class ProfilLoeschenFehler extends ProfilLoeschErgebnis {
  const ProfilLoeschenFehler(this.meldung);
  final LoginMessage meldung;
}

final class ProfilLoeschenErfolg extends ProfilLoeschErgebnis {
  const ProfilLoeschenErfolg({required this.meldung});
  final LoginMessage meldung;
}

/// Kapselt das Hinzufügen, Ändern, Löschen und Speichern von Instanzprofilen
/// samt ihrer Einstellungen und Bestätigungsstufen (E20, E31, E32).
class ProfilVerwaltung {
  ProfilVerwaltung({
    required this.einstellungen,
    required this.protokoll,
    required this.speicher,
    required this.rueckfragen,
    required this.haken,
    required this.aufSitzungVerwerfen,
    required this.istDisposed,
    this.laufendePlugins,
  });

  final Einstellungen einstellungen;
  final Protokoll protokoll;
  final AnmeldedatenSpeicher speicher;
  final SitzungsRueckfragen rueckfragen;
  final InstanzHaken haken;
  final LaufendePlugins? laufendePlugins;
  final void Function(Instanz instanz) aufSitzungVerwerfen;
  final bool Function() istDisposed;

  /// Nächster freier Port für ein neues Profil (Kompatibilität E39).
  int naechsterFreierPort(List<Instanz> instanzen, [List<Profil>? weitereProfile]) {
    final profile = weitereProfile ?? einstellungen.profile;
    var port = standardPort;
    while (instanzen.any((i) => i.dienst.profil.port == port) || profile.any((p) => p.port == port)) {
      port++;
    }
    return port;
  }

  /// Aktualisiert die Adresse eines Profils in den Einstellungen und im Dienst.
  Future<void> adresseSpeichern(
    Profil zielProfil,
    String zielAdresse,
    Instanz instanz, {
    void Function()? vorDienstProfilAktualisieren,
  }) async {
    final profile = einstellungen.profile.isEmpty
        ? <Profil>[zielProfil]
        : List<Profil>.of(einstellungen.profile);
    final index = profile.indexWhere((p) => p.kennung == zielProfil.kennung);
    if (index < 0) {
      profile.add(zielProfil.copyWith(adresse: zielAdresse));
    } else {
      profile[index] = profile[index].copyWith(adresse: zielAdresse);
    }
    einstellungen.profile = profile;
    await einstellungen.speichern();
    vorDienstProfilAktualisieren?.call();
    instanz.dienst.profil = zielProfil.copyWith(adresse: zielAdresse);
  }

  void profilSetzen(Profil neu, Instanz instanz) {
    einstellungen.profile = einstellungen.profile.isEmpty
        ? <Profil>[neu]
        : [for (final x in einstellungen.profile) x.kennung == neu.kennung ? neu : x];
    instanz.dienst.profil = neu;
  }

  /// Übernimmt ein neues oder geändertes Profil aus dem Profil-Dialog.
  Future<ProfilUebernahmeErgebnis> profilUebernehmen({
    required List<Instanz> instanzen,
    required Profil aktuellesProfil,
    required Profil geaendert,
    required void Function(int) aufIndexGeaendert,
  }) async {
    final profile = einstellungen.profile.isEmpty
        ? <Profil>[aktuellesProfil]
        : List<Profil>.of(einstellungen.profile);
    final index = profile.indexWhere((p) => p.kennung == geaendert.kennung);
    var hinzugefuegt = false;
    if (index < 0) {
      final name = Profil.neuerMcpName(geaendert.mcpName, {for (final p in profile) p.mcpName});
      final naechsterPort = naechsterFreierPort(instanzen, profile);
      final neuProfil = geaendert.copyWith(mcpName: name, port: naechsterPort);
      profile.add(neuProfil);
      final instanz = rueckfragen.instanzErstellen?.call(neuProfil);
      if (instanz == null) return const ProfilUebernahmeAbgebrochen();
      instanzen.add(instanz);
      haken.anmelden(instanz);
      protokoll.profilnamenZeigen = instanzen.length > 1;
      aufIndexGeaendert(instanzen.length - 1);
      hinzugefuegt = true;
    } else {
      final laufend = instanzen.firstWhere((i) => i.dienst.profil.kennung == geaendert.kennung);
      if (laufend.moodle.angemeldet && laufend.dienst.profil.adresse != geaendert.adresse) {
        return const ProfilUebernahmeFehler(
          LoginMessage.error('Die Moodle-Adresse kann während einer Anmeldung nicht geändert werden.'),
        );
      }
      profile[index] = geaendert;
      if (Instanzadresse.ausAnmeldung(laufend.dienst.profil.adresse) !=
          Instanzadresse.ausAnmeldung(geaendert.adresse)) {
        aufSitzungVerwerfen(laufend);
      }
      laufend.dienst.profil = geaendert;
    }
    einstellungen.profile = profile;
    if (hinzugefuegt) {
      einstellungen.plugins = pluginEntscheidungenMitProfil(
        einstellungen.plugins,
        instanzen.last.dienst.profil.kennung,
      );
    }
    try {
      await einstellungen.speichern();
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Einstellungen nicht gespeichert (${e.runtimeType})');
    }
    if (hinzugefuegt) rueckfragen.aufListeAblegen?.call();
    return ProfilUebernahmeErfolg(hinzugefuegt: hinzugefuegt);
  }

  /// Löscht das gewählte Profil nach Bestätigung über [SitzungsRueckfragen] (E32).
  Future<ProfilLoeschErgebnis> profilLoeschen({
    required List<Instanz> instanzen,
    required Profil zielProfil,
    required void Function(int) aufIndexGeaendert,
  }) async {
    final letztes = instanzen.length <= 1;
    final bestaetigt = await (rueckfragen.profilLoeschenBestaetigen?.call(zielProfil, letztes: letztes) ??
        Future.value(false));
    if (!bestaetigt || istDisposed()) return const ProfilLoeschenAbgebrochen();

    final index = instanzen.indexWhere((i) => i.dienst.profil.kennung == zielProfil.kennung);
    if (index < 0) return const ProfilLoeschenAbgebrochen();
    final instanz = instanzen[index];
    final alteProfile = einstellungen.profile;
    final neueProfile = alteProfile.where((p) => p.kennung != zielProfil.kennung).toList();
    final altePlugins = einstellungen.plugins;
    einstellungen.profile = neueProfile;
    einstellungen.plugins = pluginEntscheidungenOhneProfil(altePlugins, zielProfil.kennung);
    try {
      await einstellungen.speichern();
    } catch (e) {
      einstellungen.profile = alteProfile;
      einstellungen.plugins = altePlugins;
      protokoll.eintrag(Art.fehler, 'Profil nicht gelöscht: Einstellungen nicht gespeichert (${e.runtimeType})');
      return const ProfilLoeschenFehler(
        LoginMessage.error('Profil nicht gelöscht: Einstellungen konnten nicht gespeichert werden.'),
      );
    }

    await instanz.dienst.stoppen();
    await laufendePlugins?.profilEntfernt(zielProfil.kennung, mcpName: zielProfil.mcpName);
    rueckfragen.aufListeEntfernen?.call(zielProfil);
    Schreibdatensatz.abgeschlosseneLoeschen(instanz.moodle, dieserInstanz: true);
    try {
      await instanz.moodle.abmeldenInMoodle();
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Abmelden in Moodle fehlgeschlagen (${e.runtimeType})');
    } finally {
      haken.entfernen(instanz);
    }
    try {
      await speicher.loeschen(kennung: zielProfil.kennung, adresse: zielProfil.adresse);
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Gespeicherte Anmeldedaten nicht gelöscht (${e.runtimeType})');
    }
    try {
      await speicher.anbieterLoeschen(kennung: zielProfil.kennung, adresse: zielProfil.adresse);
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Hinterlegte Anbieter-Zugangsdaten nicht gelöscht (${e.runtimeType})');
    }
    try {
      await speicher.sitzungLoeschen(kennung: zielProfil.kennung, adresse: zielProfil.adresse);
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Gespeicherte SSO-Sitzung nicht gelöscht (${e.runtimeType})');
    }

    instanzen.removeAt(index);
    if (letztes) {
      final leer = rueckfragen.instanzErstellen!(Profil.migriert(''));
      instanzen.add(leer);
      haken.anmelden(leer);
    }
    protokoll.profilnamenZeigen = instanzen.length > 1;
    aufIndexGeaendert(index < instanzen.length ? index : instanzen.length - 1);
    final eintraegeRest =
        await (rueckfragen.werkzeugEintraegeEntfernen?.call(zielProfil) ?? Future.value(const <String>[]));
    if (istDisposed()) return const ProfilLoeschenAbgebrochen();
    if (letztes) rueckfragen.aufListeAblegen?.call();

    final meldung = eintraegeRest.isEmpty
        ? LoginMessage.success('Profil „${zielProfil.name}“ gelöscht.')
        : LoginMessage.warning(
            'Profil „${zielProfil.name}“ gelöscht. Nicht entfernt, bitte von Hand austragen: '
            '${eintraegeRest.join(', ')}.',
          );
    return ProfilLoeschenErfolg(meldung: meldung);
  }

  /// Schreibt abweichende Freigabestufen aller Profile beim Start ins Protokoll (E20).
  void freigabestufenProtokollieren(List<Instanz> instanzen) {
    for (final i in instanzen) {
      final stufe = i.freigaben.stufe;
      if (stufe == Bestaetigungen.mittel) continue;
      i.dienst.protokoll.eintrag(
        stufe == Bestaetigungen.keine ? Art.gesperrt : Art.info,
        'Bestätigungen: ${stufe.text} -- ${stufeKurzText[stufe]!}',
      );
    }
  }

  /// Meldet gebundene Debug-Testprofile unabhängig von der sichtbaren Auswahl
  /// an, SSO-Profile ausgenommen (E41). Ohne Testbetrieb-Schalter geschieht
  /// nichts.
  Future<void> testprofileStarten(
    List<Instanz> instanzen, {
    required Testzugang? Function(Profil profil) testzugangFuer,
  }) async {
    if (!testbetriebAktiv) return;
    for (final instanz in [...instanzen]) {
      final p = instanz.dienst.profil;
      final zugang = testzugangFuer(p);
      if (zugang == null) continue;
      if (!testanmeldungBeimStart(p, zugang)) {
        protokoll.eintrag(
          Art.anmeldung,
          'Testprofil „${p.name}“: Anmeldung über die Moodle-Seite, keine Anmeldung aus der Zugangsdatei [${p.kennung}]',
        );
        continue;
      }
      try {
        final daten = await speicher.laden(kennung: p.kennung, adresse: p.adresse);
        if (daten.benutzer == null || daten.passwort == null) {
          throw StateError('Gebundener Testzugang fehlt');
        }
        await instanz.moodle.anmelden(p.adresse, daten.benutzer!, daten.passwort!);
        await instanz.dienst.starten();
        protokoll.eintrag(
          Art.anmeldung,
          'Testprofil „${p.name}“: Anmeldung und MCP-Server bereit [${p.kennung}]',
        );
      } catch (e) {
        final grund = switch (e) {
          FileSystemException() => 'Zugangsdatei fehlt oder ist nicht lesbar; Pfad und Dateirechte prüfen',
          StateError() => 'Zugangsdatei unvollständig; TEACHER_USERNAME und TEACHER_PASSWORD müssen gesetzt sein',
          MoodleNichtErreichbar() => 'Moodle nicht erreichbar; Instanzadresse und Netzwerkzugang prüfen',
          MoodleFehler() => 'Moodle-Anmeldung abgelehnt; Dateizugang und Anmeldemöglichkeit prüfen',
          KanalFehler() || SocketException() =>
            'MCP-Kanal nicht verfügbar; ${e is KanalFehler ? e.text : 'Ordner des Kanals prüfen'}',
          _ => 'Startvoraussetzung fehlgeschlagen (${e.runtimeType})',
        };
        protokoll.eintrag(Art.fehler, 'Testprofil „${p.name}“ nicht bereit: $grund');
      }
    }
  }

  /// Startet die MCP-Server aller angemeldeten Profile (E13, E31).
  Future<void> mcpServerStarten(
    List<Instanz> instanzen, {
    required String Function() profilStaende,
    required bool eingerichtet,
  }) async {
    for (final i in instanzen) {
      i.dienst.profilStaende = profilStaende;
    }
    if (!eingerichtet) return;
    for (final i in [...instanzen]) {
      if (!i.moodle.angemeldet || i.dienst.laeuft) continue;
      try {
        await i.dienst.starten();
      } catch (e) {
        protokoll.eintrag(
          Art.fehler,
          'MCP-Server (${i.dienst.profil.name}) startet nicht: '
          '${e is KanalFehler ? e.text : e.runtimeType}',
        );
      }
    }
  }

  /// Stellt die Bestätigungsstufe des aktiven Profils um (E20, E31, E39).
  Future<void> stufeAendern({
    required Instanz aktiv,
    required Profil profil,
    required Bestaetigungen stufe,
    required void Function() aufGeaendert,
  }) async {
    if (stufe == aktiv.freigaben.stufe) return;
    aktiv.freigaben.stufe = stufe;
    if (profil.istStandard) einstellungen.bestaetigungen = stufe;
    final index = einstellungen.profile.indexWhere((p) => p.kennung == profil.kennung);
    if (index >= 0) {
      einstellungen.profile[index] = profil.mitBestaetigungen(stufe);
    } else {
      einstellungen.profile = [profil.mitBestaetigungen(stufe)];
    }
    aufGeaendert();
    aktiv.dienst.protokoll.eintrag(
      stufe == Bestaetigungen.keine ? Art.gesperrt : Art.info,
      'Bestätigungen: ${stufe.text} -- ${stufeKurzText[stufe]!}',
    );
    try {
      await einstellungen.speichern();
    } catch (e) {
      protokoll.eintrag(Art.fehler, 'Einstellungen nicht gespeichert (${e.runtimeType})');
    }
  }
}
