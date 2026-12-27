// Die Ausfüllhilfe der SSO-Anmeldung (E41): Hat die Lehrkraft Benutzername und
// Passwort ihres Anbieters hinterlegt, trägt die App sie im sichtbaren
// Anmelde-Browser ein. Sie klickt dabei nichts und sendet nichts ab; das tut
// die Lehrkraft. Absenden kann nur die Selbstanmeldung (selbstanmeldung.dart).
//
// Ohne hinterlegte Daten läuft hier kein Skript. Ausgefüllt wird nur im
// obersten Rahmen, nur auf genau der Herkunft (Schema, Rechner, Port), die die
// Lehrkraft beim ersten Mal in der App bestätigt hat, nie auf der Herkunft der
// Moodle-Instanz (ihr Anmeldeformular ist nicht das des Anbieters) und je Feld
// höchstens einmal je Anmeldung. Ins Protokoll kommt davon nur ein fester Text,
// nie die Adresse des Anbieters (A4) und nie ein Wert (A2).

import 'dart:async';
import 'dart:convert';

import 'anmelde_browser.dart';

/// Was die App in einer Anmeldung ausfüllen darf.
class AusfuellAuftrag {
  AusfuellAuftrag({
    required this.benutzer,
    required this.passwort,
    required this.herkunft,
    required this.bestaetigen,
    required this.merken,
    this.ausgefuellt,
    this.takt = const Duration(milliseconds: 500),
  });

  final String benutzer;
  final String passwort;

  /// Die bestätigte Herkunft des Anbieters (`https://sso.example`), sonst null.
  final String? herkunft;

  /// Fragt die Lehrkraft, ob auf [herkunft] ausgefüllt werden darf. [ende]
  /// erfüllt sich, wenn die Anmeldung vorbei ist; dann ist die Antwort egal.
  final Future<bool> Function(String herkunft, Future<void> ende) bestaetigen;

  /// Merkt sich die bestätigte Herkunft.
  final Future<void> Function(String herkunft) merken;

  /// Einmal, nachdem das erste Feld ausgefüllt wurde.
  final void Function()? ausgefuellt;

  /// Abstand, in dem die Seite auf ein Anmeldeformular geprüft wird; ein
  /// Anbieter kann es erst nach dem Laden aufbauen.
  final Duration takt;

  /// Ergebnis für die Selbstanmeldung: ob das Passwort ausgefüllt wurde, und
  /// der Anbieter-Knopf, über den die gelungene Anmeldung ging
  /// (selbstanmeldung.dart); leer: ohne Knopf, null: nicht erkannt.
  bool passwortAusgefuellt = false;
  String? knopf;
}

/// Prüft die Seite im [browser], bis [ende] sich erfüllt oder beide Felder
/// ausgefüllt sind. [instanz] ist die Adresse der Moodle-Instanz; ist sie eine
/// https-Adresse, wird nur auf https ausgefüllt. Wirft nie.
Future<void> ausfuellhilfe(AnmeldeBrowser browser, Uri instanz, AusfuellAuftrag auftrag, Future<void> ende) async {
  var vorbei = false;
  unawaited(ende.whenComplete(() => vorbei = true));
  var herkunft = auftrag.herkunft;
  final abgelehnt = <String>{};
  var benutzerDa = false;
  var passwortDa = false;
  var gemeldet = false;
  while (!vorbei && !(benutzerDa && passwortDa)) {
    try {
      // Leer, wenn die Seite kein Anmeldeformular zeigt.
      final seite = await browser.auswerten(_pruefen);
      if (seite is String && !vorbei && herkunftErlaubt(seite, instanz) && !abgelehnt.contains(seite)) {
        if (herkunft == null) {
          if (await auftrag.bestaetigen(seite, ende) && !vorbei) {
            herkunft = seite;
            await auftrag.merken(seite);
          } else {
            abgelehnt.add(seite);
          }
        }
        if (!vorbei && herkunft == seite) {
          final getan = await browser.auswerten(
            ausfuellSkript(
              herkunft: seite,
              benutzer: benutzerDa ? null : auftrag.benutzer,
              passwort: passwortDa ? null : auftrag.passwort,
            ),
          );
          if (getan is String) {
            benutzerDa = benutzerDa || getan.contains('b');
            passwortDa = passwortDa || getan.contains('p');
            auftrag.passwortAusgefuellt = passwortDa;
            if (!gemeldet && getan.isNotEmpty) {
              gemeldet = true;
              auftrag.ausgefuellt?.call();
            }
          }
        }
      }
    } catch (_) {
      // Die Seite wechselt gerade oder der Browser ist zu: nächster Takt.
    }
    if (vorbei) break;
    final pause = Completer<void>();
    final uhr = Timer(auftrag.takt, pause.complete);
    await Future.any([pause.future, ende]);
    uhr.cancel();
  }
}

/// Ob auf [herkunft] ausgefüllt werden darf: https und nie die der Instanz.
bool herkunftErlaubt(String herkunft, Uri instanz) {
  final u = Uri.tryParse(herkunft);
  if (u == null || u.host.isEmpty) return false;
  if (u.scheme != 'https' && !(u.scheme == 'http' && instanz.scheme == 'http')) return false;
  return u.origin != instanz.origin;
}

/// Findet die Felder eines Anmeldeformulars: genau ein sichtbares Passwortfeld
/// (zwei oder mehr sind ein Passwortwechsel) mit dem Textfeld davor, oder, bei
/// Anbietern mit zwei Schritten, ein als Benutzername erkennbares Feld allein.
const felderSkript = r'''
  const sichtbar = e => !e.disabled && !e.readOnly && e.getClientRects().length > 0 &&
      getComputedStyle(e).visibility !== 'hidden';
  const alle = [...document.querySelectorAll('input')].filter(sichtbar);
  const art = e => (e.getAttribute('type') || 'text').toLowerCase();
  const textfeld = e => art(e) === 'text' || art(e) === 'email';
  const namen = /^_?(username|user|login|loginfmt|j_username|identifier)$/i;
  const passwoerter = alle.filter(e => art(e) === 'password' && e.autocomplete !== 'new-password');
  let p = null, b = null;
  if (passwoerter.length === 1) {
    p = passwoerter[0];
    b = alle.filter(e => textfeld(e) && (!p.form || e.form === p.form) &&
        (e.compareDocumentPosition(p) & Node.DOCUMENT_POSITION_FOLLOWING)).pop() || null;
  } else if (passwoerter.length === 0) {
    b = alle.find(e => textfeld(e) &&
        ((e.getAttribute('autocomplete') || '').split(' ').includes('username') ||
         namen.test(e.name) || namen.test(e.id))) || null;
  }
''';

const _pruefen = '(() => {$felderSkript return window === window.top && (p || b) ? location.origin : "";})()';

/// Trägt die Werte in leere Felder ein und meldet, welche Felder gesetzt sind
/// (`b`, `p`). Die Herkunft prüft das Skript selbst noch einmal, damit ein
/// Seitenwechsel dazwischen nichts an eine andere Seite gibt.
String ausfuellSkript({required String herkunft, String? benutzer, String? passwort}) {
  final werte = jsonEncode({'herkunft': herkunft, 'benutzer': benutzer, 'passwort': passwort});
  return '''
(() => {
  const w = $werte;
  if (window !== window.top || location.origin !== w.herkunft) return '';
  $felderSkript
  const setzen = (e, wert) => {
    if (!e || wert === null) return false;
    if (e.value === '') {
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(e, wert);
      e.dispatchEvent(new Event('input', {bubbles: true}));
      e.dispatchEvent(new Event('change', {bubbles: true}));
    }
    return true;
  };
  return (setzen(b, w.benutzer) ? 'b' : '') + (setzen(p, w.passwort) ? 'p' : '');
})()''';
}
