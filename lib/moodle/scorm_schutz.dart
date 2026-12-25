// Was beim Lernpaket (SCORM) Daten von Lernenden löschen kann (#405).
// Austausch: Moodle löscht die Versuchsdaten aller Teile, deren Kennung im neuen
// Paket fehlt (scorm_parse_scorm, datamodels/scormlib.php). Ob es Versuche
// gibt, zeigt das Einstellungsformular nicht: Es friert nur die Abschlussregeln
// ein, und nur, wenn die Aktivität den Abschluss verfolgt. Darum tauscht die
// App nur an einer Aktivität, die sie in dieser Sitzung verborgen angelegt und
// seither nicht sichtbar geschaltet hat, und auch dort nicht, wenn die
// Abschlussregeln eingefroren sind.
// Pakete von außen (externe Adresse, AICC, Abgleich) lädt Moodle bei jedem
// Speichern neu; die App speichert deren Formular nicht.
import 'package:html/dom.dart' as dom;

import 'formular_schreiben.dart' show FormularAbgelehnt;
import 'moodle_zugang.dart';

/// Vor dem Absenden eines Einstellungsformulars: Wirft, wenn Moodle beim
/// Speichern ein Paket von außen nachlüde. [FormularAbgelehnt]: Gesendet ist
/// noch nichts, also bleibt keine Sperre (E37).
void scormSpeichernPruefen(Felder felder) {
  if (wertIn(felder, 'modulename') != 'scorm') return;
  if (const {null, '', '0'}.contains(wertIn(felder, 'update'))) return;
  if (wertIn(felder, 'scormtype') == 'local') return;
  throw FormularAbgelehnt('Lernpaket von außen (externe Adresse, AICC oder Abgleich): Moodle läse es beim Speichern neu '
      'ein und könnte dabei Versuchsdaten löschen. Diese Aktivität in Moodle selbst bearbeiten. Nichts gespeichert.');
}

/// Vor dem Anlegen: nur hochgeladene Pakete.
void scormAnlegenPruefen(Map<String, Object?> einstellungen) {
  final update = '${einstellungen['updatefreq'] ?? '0'}';
  if (einstellungen.containsKey('scormtype') ||
      einstellungen.containsKey('packageurl') ||
      !const {'0', 'Nie', 'Never'}.contains(update)) {
    throw MoodleFehler('Lernpaket: moocp bindet nur hochgeladene Pakete ein, ohne externe Adresse und ohne '
        'Nachladen (scormtype, packageurl, updatefreq nicht setzen). Nichts angelegt.');
  }
}

const _neu = 'Stattdessen mit aktivitaet_anlegen eine neue Aktivität mit dem neuen Paket anlegen (die alte bleibt '
    'samt Versuchen) oder in Moodle selbst tauschen. Nichts gespeichert.';

/// Vor dem Austausch der Paketdatei der Aktivität [cmid].
void scormAustauschPruefen(MoodleZugang moodle, int cmid, [dom.Element? form, Felder? felder]) {
  if (!moodle.selbstAngelegt.contains(cmid) || moodle.gezeigt.contains(cmid)) {
    throw MoodleFehler('Lernpaket: Beim Austausch löscht Moodle die Versuchsdaten aller Teile, die im neuen Paket '
        'fehlen, und ob es Versuche gibt, zeigt das Formular nicht. moocp tauscht deshalb nur an einer Aktivität, die '
        'es seit der Anmeldung verborgen angelegt und nicht sichtbar geschaltet hat. $_neu');
  }
  if (form == null || felder == null) return;
  if (wertIn(felder, 'visible') != '0' || form.querySelector('[name="unlockcompletion"]') != null) {
    throw MoodleFehler('Lernpaket: Die Aktivität ist sichtbar oder hat schon Abschlussstände; es kann Versuche '
        'geben, die der Austausch löschte. $_neu');
  }
}
