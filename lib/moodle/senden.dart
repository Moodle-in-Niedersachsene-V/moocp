// Sending a change to Moodle, shared by all writing tools (A3, E37). A clear
// refusal is a [FormularAbgelehnt]: nothing was saved, no lock. Every other
// failure stays unclear (fehlerfolge in schreiben.dart).
//
// HTTP 403 is always a refusal. For services [MoodleZugang.dienst] throws
// [DienstVerboten]; for plain requests use [formularSenden] or [verbotenAblehnen].

import 'formular_schreiben.dart';
import 'moodle_zugang.dart';

/// Refuses a writing request that Moodle (or a filter before it) answered with
/// HTTP 403.
void verbotenAblehnen(Antwort antwort) {
  if (antwort.status == 403) throw FormularAbgelehnt(formularAbgelehnt(403, const []));
}

/// [MoodleZugang.senden] for a change.
Future<Antwort> formularSenden(MoodleZugang moodle, String pfad, Felder formular) async {
  final antwort = await moodle.senden(pfad, formular);
  verbotenAblehnen(antwort);
  return antwort;
}

/// Nur die Vorabprüfungen der hier verwendeten Dienste belegen eine Ablehnung.
/// Moodles external_api::call_external_function prüft Login, sesskey und
/// Parameter vor dem Aufruf. Board (classes/external) und Kanban
/// (change_kanban_content, edit_card_form und edit_column_form) prüfen
/// Kontext und Rechte vor der jeweiligen Änderung.
/// Der Wrapper fängt auch Fehler nach dem Schreiben als error:true ab.
/// invalidrecord ist etwa beim Kanban-Kartenformular auch nach
/// file_save_draft_area_files möglich, vor update_card.
/// Die Fragenkategorien (fragen_kategorie.dart) und die Zufallsfragen
/// (test.dart) nutzen dieselbe Einordnung.
Future<Object?> dienstSchreiben(MoodleZugang moodle, String name, Map<String, Object?> args) async {
  try {
    return await moodle.dienst(name, args);
  } on MoodleFehler catch (x) {
    if (const {
      'servicerequireslogin',
      'invalidsesskey',
      'requireloginerror',
      'invalidparameter',
      'nopermissions',
      'requirecapability',
    }.contains(x.dienstFehlercode)) {
      throw FormularAbgelehnt(x.meldung);
    }
    rethrow;
  }
}
