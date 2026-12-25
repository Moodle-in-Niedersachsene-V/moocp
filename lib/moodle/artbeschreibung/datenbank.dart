// Datenbank: die Aktivität und ihre Einstellungen. Felder und Vorlagen stehen
// in keinem Formular von modedit, sondern in database_fields.dart; Einträge
// liest die App nie (A1). data_update_instance löscht keine Daten von Lernenden: Es speichert die
// Einstellungen, die Kalendereinträge und das Bewertungsobjekt. Bewertungen
// rechnet es dabei nicht neu; ohne Bewertung verschwindet sie aus der
// Bewertungsübersicht, die vergebenen Bewertungen bleiben gespeichert. Ein
// neuer Eintrag von Lernenden gilt auch ohne Freigabepflicht als nicht
// freigegeben (data_add_record); wer sie einschaltet, verbirgt ihn also.
// „notification“ steht in keinem Formular, wird bei jedem Speichern auf 0
// gesetzt und nirgends gelesen. „comments“ friert Moodle ein, wenn Kommentare
// auf der Website aus sind; „requiredentries“ zeigt das Formular nur, solange
// ein alter Wert darin steht.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _verfuegbar = Einstellung.personen(
    'Ändert, wann Lernende die Datenbank benutzen können; außerhalb sehen sie auch vorhandene Einträge nicht.');
const _nurLesen = Einstellung.personen(
    'Ändert, wann die Datenbank für Lernende schreibgeschützt ist: Sie können Einträge dann nur ansehen, nicht '
    'anlegen, ändern oder löschen.');
const _bewertung = Einstellung.personen('Ändert, wie Einträge bewertet werden und wer was davon sieht; ohne Bewertung '
    'fehlt sie auch in der Bewertungsübersicht. Schon vergebene Bewertungen rechnet Moodle beim Speichern nicht neu.');

const datenbank = Artbeschreibung(
  modul: 'data',
  bezeichnung: 'Datenbank',
  lesen: {'aktivitaet_lesen', 'datenbank_lesen'},
  eigeneWerkzeuge: {'datenbank_lesen', 'datenbank_aendern'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'approval': Einstellung.personen(
        'Ändert, ob Einträge erst nach Freigabe für andere sichtbar sind; beim Einschalten werden alle Einträge '
        'verborgen, die noch nie freigegeben wurden (auch alle, die Lernende ohne Freigabepflicht angelegt haben), '
        'beim Ausschalten werden alle sichtbar.'),
    'manageapproved': Einstellung.personen(
        'Ändert, ob Lernende eigene freigegebene Einträge noch bearbeiten und löschen können (nur mit Freigabe).'),
    'comments': Einstellung.personen(
        'Ändert, ob Lernende Einträge kommentieren und Kommentare sehen können; vorhandene bleiben gespeichert.'),
    'requiredentries': Einstellung.personen(
        'Ändert den Hinweis, wie viele Einträge Lernende noch anlegen sollen (alte Einstellung, nicht der Abschluss).'),
    'requiredentriestoview': Einstellung.personen(
        'Ändert, wie viele eigene Einträge Lernende brauchen, bevor sie Einträge anderer sehen.'),
    'maxentries': Einstellung.personen('Ändert, wie viele Einträge Lernende anlegen können; vorhandene bleiben.'),
    'timeavailablefrom': _verfuegbar,
    'timeavailableto': _verfuegbar,
    'timeviewfrom': _nurLesen,
    'timeviewto': _nurLesen,
    'rssarticles': Einstellung.personen('Ändert, was Teilnehmende als RSS-Feed aus der Datenbank abrufen können.'),
    'assessed': _bewertung,
    'scale': _bewertung,
    'ratingtime': _bewertung,
    'assesstimestart': _bewertung,
    'assesstimefinish': _bewertung,
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: [
    'approval', 'comments', 'requiredentriestoview', 'maxentries', 'timeavailablefrom', 'timeavailableto', //
    'timeviewfrom', 'timeviewto', 'assessed',
  ],
  sicherungstexte: [beschreibungstext],
  ungeleseneTexte: 'Felder, Vorlagen und Einträge',
  // data_update_instance rechnet ohne Bewertung den Zeitraum zurück. Mit der
  // Bewertung entsteht oder verschwindet ihre Bestehensgrenze (leer oder 0).
  mitgeaendert: {
    'assessed': {r'^ratingtime$', r'^assesstime(start|finish)', r'^gradepass$'},
  },
  beleg: 'mod/data: mod_form.php, lib.php (data_update_instance, data_add_record, data_user_can_manage_entry, '
      'data_in_readonly_period), locallib.php (data_get_time_availability_status)',
);
