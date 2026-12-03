// Was der Browser der Bildschirmfotos (bildschirmfoto.dart) und der Browser der
// SSO-Anmeldung (anmelde_browser.dart) gemeinsam brauchen: das Wegwerf-Profil
// anlegen, an die Seite anhängen, Browser beenden und das Profil löschen
// (E18, E28, E41). Beides läuft über die Pipe, nie über einen Port.

import 'dart:async';
import 'dart:io';

import '../plattform/browser_start.dart';
import '../protokoll.dart';
import 'cdp_pipe.dart';
import 'moodle_zugang.dart' show MoodleFehler;

/// Legt das Profil an; scheitert das, steht es als Fehler da (ein Profil
/// ohne private Rechte wird nie benutzt).
Future<Directory> browserProfilAnlegen(
  BrowserStarter st,
  String arbeitsordner,
) async {
  try {
    return await st.profilAnlegen(arbeitsordner);
  } on BrowserStartFehler catch (x) {
    throw MoodleFehler(
      'Das Profil des Browsers ließ sich nicht anlegen: ${x.meldung}',
    );
  }
}

/// Hängt sich an die Seite des Browsers an (Target.attachToTarget, flatten):
/// Befehle an die Seite laufen über dieselbe Pipe, mit der Nummer der Sitzung.
/// Die Seite kommt beim Start mit about:blank, aber nicht im selben Augenblick.
Future<CdpSitzung> browserSeiteAnhaengen(
  CdpPipe pipe,
  String browser,
  Duration grenze,
) async => (await browserSeiteAnhaengenMitZiel(pipe, browser, grenze)).$1;

/// Wie [browserSeiteAnhaengen], mit der Nummer des Ziels (`targetId`), an das
/// angehängt wurde.
Future<(CdpSitzung, String)> browserSeiteAnhaengenMitZiel(
  CdpPipe pipe,
  String browser,
  Duration grenze,
) async {
  final bis = DateTime.now().add(grenze);
  while (true) {
    final r = await pipe.senden('Target.getTargets');
    final seite = ((r['targetInfos'] as List?) ?? const [])
        .cast<Map>()
        .where((t) => t['type'] == 'page')
        .firstOrNull;
    if (seite != null) {
      final a = await pipe.senden('Target.attachToTarget', {
        'targetId': seite['targetId'],
        'flatten': true,
      });
      return (pipe.sitzung('${a['sessionId']}'), '${seite['targetId']}');
    }
    if (DateTime.now().isAfter(bis)) {
      throw MoodleFehler('$browser zeigt keine Seite.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Löscht den Profilordner; ein Browser, der gerade endet, hält ihn kurz fest,
/// darum mehrere [versuche] im Abstand von 500 ms. Gibt zurück, ob er weg ist.
Future<bool> browserProfilLoeschen(Directory profil, int versuche) async {
  for (var i = 0; i < versuche; i++) {
    try {
      if (await profil.exists()) await profil.delete(recursive: true);
      return true;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }
  return false;
}

/// Beendet den Browser samt Hilfsprozessen und löscht das Profil. Regulär
/// über die Pipe (Browser.close): Das beendet alle Prozesse und gibt das
/// Profil frei. Ging das nicht -- der Browser antwortet nicht, hängt --,
/// endet der gestartete Prozess hart ([BrowserProzess.beenden]) und, falls das
/// Profil dann noch festgehalten wird, jeder Prozess mit diesem Profil im
/// Aufruf ([hartBeenden], [PlattformBrowser.prozesseBeenden]): Edge startet
/// sich bisweilen neu und läuft in einem anderen Prozess weiter (gemessen),
/// die Nummer des gestarteten sagt dann nichts. Was dabei misslingt, steht im
/// Protokoll; ein Rest im Arbeitsordner verschwindet spätestens beim nächsten
/// Leeren.
Future<void> browserBeenden(
  CdpPipe? pipe,
  BrowserProzess? proz,
  Directory profil,
  String programm,
  Protokoll protokoll,
  Future<int> Function(Directory, String) hartBeenden,
) async {
  if (pipe != null && !pipe.geschlossen) {
    try {
      await pipe.senden('Browser.close').timeout(const Duration(seconds: 5));
    } catch (_) {
      // Dann eben hart, unten.
    }
  }
  try {
    await pipe?.schliessen().timeout(const Duration(seconds: 5));
  } catch (_) {
    // Die Pipe ist ohnehin gleich weg.
  }
  if (proz != null) {
    // Gibt der Browser sich selbst auf, spart das den harten Weg.
    await proz.beendet.timeout(const Duration(seconds: 3), onTimeout: () => -1);
    try {
      await proz.beenden();
    } catch (_) {
      // Unten kommt das Profil dran.
    }
  }
  if (await browserProfilLoeschen(profil, 10)) return;
  final n = await hartBeenden(profil, programm);
  if (n != 0) {
    protokoll.eintrag(
      Art.info,
      'Browser hart beendet: ${n < 0 ? 'Zahl unbekannt' : '$n Prozess(e)'}',
    );
  }
  if (await browserProfilLoeschen(profil, 20)) return;
  protokoll.eintrag(
    Art.fehler,
    'Browserprofil nicht gelöscht: ${profil.path} -- beim nächsten Leeren des Arbeitsordners',
  );
}
