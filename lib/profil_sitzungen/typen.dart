// Typen und Start-Hilfen für die Instanzprofil-Sitzungen (E7, E13, E31, E35, E41).

import '../freigabe.dart';
import '../mcp/mcp_dienst.dart';
import '../moodle/account_privileges.dart';
import '../moodle/moodle_zugang.dart';
import '../print_preparation/checker.dart';
import '../profil.dart';
import '../testzugang.dart';

/// What kind of message the login card shows, most serious first: when text
/// is added to a message, the more serious kind of the two wins
/// ([LoginMessage.append]).
enum LoginMessageKind { error, warning, info, success, progress }

/// A message of the login card: its text and its kind, which sets colour and
/// symbol of the banner in the UI.
class LoginMessage {
  const LoginMessage(this.text, this.kind);
  const LoginMessage.error(this.text) : kind = LoginMessageKind.error;
  const LoginMessage.warning(this.text) : kind = LoginMessageKind.warning;
  const LoginMessage.info(this.text) : kind = LoginMessageKind.info;
  const LoginMessage.success(this.text) : kind = LoginMessageKind.success;
  const LoginMessage.progress(this.text) : kind = LoginMessageKind.progress;

  final String text;
  final LoginMessageKind kind;

  /// [message] with [more] added; [message] may be null.
  static LoginMessage append(LoginMessage? message, String more, LoginMessageKind kind) {
    if (message == null) return LoginMessage(more, kind);
    return LoginMessage('${message.text} $more', kind.index < message.kind.index ? kind : message.kind);
  }
}

/// Ein Profil zur Laufzeit: Zugang, Freigaben, MCP-Server (E31),
/// Druckaufbereitungs-Prüfer (E44) und Kontorechte (#328).
class Instanz {
  Instanz(this.moodle, this.freigaben, this.dienst, {PrintPreparationChecker? printPreparation})
      : printPreparation = printPreparation ?? PrintPreparationChecker(moodle),
        privileges = AccountPrivilegeChecker(moodle);
  final MoodleZugang moodle;
  final Freigaben freigaben;
  final McpDienst dienst;
  final PrintPreparationChecker printPreparation;
  final AccountPrivilegeChecker privileges;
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
/// 0. [schulauswahl]: Bundesland und Schulform, solange nicht beantwortet
///    (E53). Liefert false, wenn die Lehrkraft stattdessen beendet.
/// 1. [update] der App. Liefert true, wenn ein Installer läuft; dann endet der
///    Start.
/// 2. [pluginPruefung]: je Plugin Schnittstelle und Update. Liefert true, wenn
///    der Installer von moocp läuft; dann endet der Start.
/// 3. [pluginZustimmung]: die Lehrkraft entscheidet über Plugins, die neu oder
///    geändert sind.
/// 4. [pluginsStarten]: die angenommenen Plugins starten, einmal je App.
/// 5. [einrichtungUndAnmeldung] ([testprofilVorEinrichtungStarten]): erst die
///    Einrichtung der KI-Werkzeuge, dann die Anmeldung.
Future<StartAusgang> startBisAnmeldung({
  required Future<bool> Function() schulauswahl,
  required Future<bool> Function() update,
  required Future<bool> Function() pluginPruefung,
  required Future<void> Function() pluginZustimmung,
  required Future<void> Function() pluginsStarten,
  required Future<bool> Function() einrichtungUndAnmeldung,
  required bool Function() weiter,
}) async {
  if (!await schulauswahl()) return StartAusgang.beenden;
  if (!weiter()) return StartAusgang.abgebrochen;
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

/// Ob der Start im Testbetrieb dieses Profil mit seinem Testzugang anmeldet:
/// gebunden und kein SSO-Profil (E41).
bool testanmeldungBeimStart(Profil profil, Testzugang? zugang) =>
    zugang != null && profil.anmeldeart != Anmeldeart.sso;

/// Ein Satz je Freigabestufe, fürs Protokoll.
const stufeKurzText = {
  Bestaetigungen.keine: 'Änderungen in Moodle laufen ohne Rückfrage',
  Bestaetigungen.mittel: 'Freigabe vor Ändern, Verschieben, Sichtbarkeit, Löschen',
  Bestaetigungen.alle: 'Freigabe vor jedem Schreibvorgang, auch verborgen Angelegtem',
};
