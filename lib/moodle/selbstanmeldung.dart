// Die Selbstanmeldung der SSO-Anmeldung (E41): Hat die Lehrkraft den
// Haken gesetzt, klickt die App im Anmelde-Browser ohne Fenster den gemerkten
// Anbieter-Knopf, füllt das Formular des Anbieters aus und sendet es ab. Alles
// andere (Schulauswahl, zweiter Faktor, CAPTCHA, Hinweisseite, Passwortwechsel)
// übernimmt die Lehrkraft: Die App gibt auf, oder die kurze Frist läuft ab.
//
// Die Grenzen:
//   - Geklickt wird nur auf der Anmeldeseite der Instanz und nur ein Knopf, der
//     eindeutig der gemerkte ist.
//   - Ausgefüllt und abgesendet wird nur auf der bestätigten Herkunft und nur,
//     wenn das Formular auch dorthin sendet; das Skript prüft beides
//     unmittelbar davor selbst.
//   - Das Passwort geht je Anmeldung höchstens einmal ab, und erst, nachdem
//     die Sperre gespeichert ist ([SelbstAuftrag.vorDemPasswort]).
//   - Ins Protokoll kommen nur feste Texte.

import 'dart:async';
import 'dart:convert';

import 'anmelde_browser.dart';
import 'ausfuellhilfe.dart';
import 'instanzadresse.dart';

/// So lange darf eine Selbstanmeldung dauern. Kurz: Wartende Aufrufe der KI
/// warten fünf Minuten, und danach muss die Lehrkraft es noch schaffen.
const selbstFristStandard = Duration(seconds: 60);

/// Was die App in einer Selbstanmeldung tun darf.
class SelbstAuftrag {
  SelbstAuftrag({
    required this.benutzer,
    required this.passwort,
    required this.herkunft,
    required this.knopf,
    required this.vorDemPasswort,
    this.meldung,
    this.frist = selbstFristStandard,
    this.takt = const Duration(milliseconds: 500),
  });

  final String benutzer;
  final String passwort;

  /// Die bestätigte Herkunft des Anbieters.
  final String herkunft;

  /// Der gemerkte Anbieter-Knopf ([anbieterKnopf]); leer, wenn die Anmeldeseite
  /// sofort zum Anbieter leitet.
  final String knopf;

  /// Speichert die Sperre, bevor das Passwort abgeht. Falsch: nicht absenden.
  final Future<bool> Function() vorDemPasswort;

  /// Ein fester Text für das Protokoll, nie mit Werten oder Adressen.
  final void Function(String text)? meldung;

  final Duration frist;
  final Duration takt;
}

/// Woran die App einen Anbieter-Knopf wiedererkennt: der Pfad unter
/// `/auth/<Plugin>/` samt dem, was ihn von anderen unterscheidet; ohne den
/// `sesskey` und das Rücksprungziel, die sich ändern. Null: kein solcher Knopf.
String? anbieterKnopf(String adresse, Instanzadresse instanz) {
  final pfad = instanz.relativ(adresse);
  if (pfad == null || !pfad.startsWith('/auth/')) return null;
  final frage = pfad.indexOf('?');
  if (frage < 0) return pfad;
  const wechselnd = {'sesskey', 'wantsurl', 'wants'};
  final rest = pfad
      .substring(frage + 1)
      .split('&')
      .where((t) => t.isNotEmpty && !wechselnd.contains(t.split('=').first));
  final query = (rest.toList()..sort()).join('&');
  return query.isEmpty ? pfad.substring(0, frage) : '${pfad.substring(0, frage)}?$query';
}

/// Führt die Anmeldung im [browser] aus, bis [ende] sich erfüllt. Wahr: Die App
/// gibt auf, die Lehrkraft übernimmt. Wirft nie.
Future<bool> selbstAnmelden(
  AnmeldeBrowser browser,
  Instanzadresse instanz,
  SelbstAuftrag auftrag,
  Future<void> ende,
) async {
  var vorbei = false;
  unawaited(ende.whenComplete(() => vorbei = true));
  if (!herkunftErlaubt(auftrag.herkunft, instanz.wurzel)) return true;
  var geklickt = auftrag.knopf.isEmpty;
  var benutzerGesendet = false;
  var passwortGesendet = false;
  while (!vorbei) {
    try {
      if (!geklickt) {
        final seite = await browser.auswerten(_knoepfe);
        final j = seite is String && seite.isNotEmpty ? jsonDecode(seite) as Map<String, dynamic> : null;
        if (j != null && instanz.relativ(j['adresse'] as String)?.split('?').first == '/login/index.php') {
          final treffer = {
            for (final href in (j['ziele'] as List).cast<String>())
              if (anbieterKnopf(href, instanz) == auftrag.knopf) href,
          };
          if (treffer.length != 1) {
            auftrag.meldung?.call('Selbstanmeldung: Anbieter-Knopf nicht eindeutig gefunden');
            return true;
          }
          if (vorbei) break;
          geklickt = await browser.auswerten(_klickSkript(j['adresse'] as String, treffer.single)) == true;
          if (geklickt) auftrag.meldung?.call('Selbstanmeldung: Anbieter-Knopf geklickt');
        }
      }
      // Leer: (noch) kein Formular auf der Seite des Anbieters.
      final felder = await browser.auswerten(_bereit(auftrag.herkunft));
      if (felder == 'unklar') {
        auftrag.meldung?.call('Selbstanmeldung: Formular des Anbieters nicht eindeutig');
        return true;
      }
      if (felder is String && !vorbei) {
        if (felder.contains('p') && !passwortGesendet) {
          if (!await auftrag.vorDemPasswort()) return true;
          // Ab hier gibt es keinen zweiten Versuch, wie immer das Skript endet.
          passwortGesendet = true;
          if (vorbei) break;
          final ab = await browser.auswerten(
            _absendeSkript(auftrag.herkunft, benutzer: auftrag.benutzer, passwort: auftrag.passwort),
          );
          if (ab != 'ab') return true;
          auftrag.meldung?.call('Selbstanmeldung: Zugangsdaten abgesendet');
        } else if (felder == 'b' && !benutzerGesendet && !passwortGesendet) {
          benutzerGesendet = true;
          await browser.auswerten(_absendeSkript(auftrag.herkunft, benutzer: auftrag.benutzer));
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
  return false;
}

const _knoepfe = '''
(() => {
  if (window !== window.top || document.readyState !== 'complete') return '';
  return JSON.stringify({adresse: location.href, ziele: [...document.querySelectorAll('a[href]')].map(a => a.href)});
})()''';

String _klickSkript(String seite, String ziel) =>
    '''
(() => {
  const w = ${jsonEncode({'seite': seite, 'ziel': ziel})};
  if (window !== window.top || location.href !== w.seite) return false;
  const a = [...document.querySelectorAll('a[href]')].find(e => e.href === w.ziel);
  if (!a) return false;
  a.click();
  return true;
})()''';

/// Die Felder des Anmeldeformulars, sein einer Absende-Knopf und ob es an die
/// Herkunft der Seite sendet. Über `getAttribute`, weil ein Feld namens
/// `action` die Eigenschaft des Formulars verdeckt.
const _formular =
    '''
$felderSkript
  const formular = (p || b) ? (p || b).form : null;
  const knoepfe = formular ? [...formular.elements].filter(e => e.type === 'submit' &&
      e.getClientRects().length > 0 && getComputedStyle(e).visibility !== 'hidden') : [];
  const eigenesZiel = () => {
    const ziel = knoepfe[0].getAttribute('formaction') || formular.getAttribute('action');
    try {
      return !ziel || new URL(ziel, document.baseURI).origin === location.origin;
    } catch (_) {
      return false;
    }
  };
''';

String _bereit(String herkunft) =>
    '''
(() => {
  if (window !== window.top || location.origin !== ${jsonEncode(herkunft)} || document.readyState !== 'complete') {
    return '';
  }
  $_formular
  if (!p && !b) return '';
  return knoepfe.length === 1 && eigenesZiel() ? (b ? 'b' : '') + (p ? 'p' : '') : 'unklar';
})()''';

/// Füllt die leeren Felder und klickt den Absende-Knopf, in einem Zug: Die
/// Herkunft und Absendeziel werden unmittelbar davor geprüft.
String _absendeSkript(String herkunft, {required String benutzer, String? passwort}) {
  final werte = jsonEncode({'herkunft': herkunft, 'benutzer': benutzer, 'passwort': passwort});
  return '''
(() => {
  const w = $werte;
  if (window !== window.top || location.origin !== w.herkunft) return '';
  $_formular
  if (knoepfe.length !== 1 || !eigenesZiel() || (w.passwort === null) !== (p === null)) return '';
  const setzen = (e, wert) => {
    if (!e || wert === null || e.value !== '') return;
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(e, wert);
    e.dispatchEvent(new Event('input', {bubbles: true}));
    e.dispatchEvent(new Event('change', {bubbles: true}));
  };
  setzen(b, w.benutzer);
  setzen(p, w.passwort);
  knoepfe[0].click();
  return 'ab';
})()''';
}
