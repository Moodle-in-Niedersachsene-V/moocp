// H5P: die Aktivität, ihre Einstellungen und die eine Paketdatei. Versuche und
// Berichte (/mod/h5pactivity/*) liest die App nicht (A1).
// h5pactivity_update_instance löscht keine Versuche: Es speichert das Paket neu
// und rechnet bei anderer Bewertungsmethode oder Aufzeichnung die Bewertungen
// aus den Versuchen neu; ohne Aufzeichnung oder mit manueller Bewertung
// verschwinden die berechneten. Öffnet jemand ein Paket, das bei gleichem Namen
// anderen Inhalt hat, stellt core_h5p es neu bereit und leert die gespeicherten
// Zwischenstände (framework.php, resetContentUserData; xAPI-State), nicht die
// Versuche.
// validation() prüft nur, dass eine Datei da ist; ob der Inhalt abspielt (etwa
// bei fehlender Bibliothek), zeigt Moodle erst beim Öffnen. Mit abgewählten
// Schaltflächen allesamt schreibt data_postprocessing wieder die Vorgabe.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';


const h5p = Artbeschreibung(
  modul: 'h5pactivity',
  bezeichnung: 'H5P-Aktivität',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'grade': Einstellung.personen('Ändert Höchstpunktzahl oder Skala; vergebene Noten können umgerechnet werden.'),
    'enabletracking': Einstellung.personen(
        'Ändert, ob Moodle Versuche speichert; bei „Nein“ gehen Ergebnisse ab jetzt verloren, Lernende sehen ihre '
        'Versuche nicht mehr, und die berechneten Bewertungen verschwinden aus der Bewertungsübersicht.'),
    'grademethod': Einstellung.personen(
        'Ändert, welcher Versuch zählt; bei einer Punktzahl rechnet Moodle die Bewertungen neu, ohne Berechnung '
        'verschwinden die berechneten aus der Bewertungsübersicht.'),
    'reviewmode': Einstellung.personen('Ändert, ob Lernende eigene Versuche ansehen können.'),
    'displayopt[export]': Einstellung.personen('Ändert, ob Lernende das Paket herunterladen können.'),
    'displayopt[embed]': Einstellung.personen('Ändert, ob Lernende den Inhalt anderswo einbetten können.'),
    'displayopt[copyright]': Einstellung.frei(),
  },
  muster: gemeinsameMuster,
  inhaltsfelder: {'introeditor', 'packagefile'},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: ['enabletracking', 'grademethod', 'reviewmode'],
  sicherungstexte: [beschreibungstext],
  ungeleseneTexte: null,
  paket: (
    feld: 'packagefile',
    endung: '.h5p',
    hinweis: 'Das Paket bringt interaktiven Inhalt mit; Moodle kann Bibliotheken daraus installieren, wenn das '
        'Konto das darf.',
    austausch: 'Versuche und Bewertungen bleiben; angefangene Zwischenstände kann Moodle beim nächsten Öffnen '
        'zurücksetzen.',
    nichtGeprueft: 'Ob Moodle den Inhalt abspielt, ist nicht geprüft.',
    mitCode: false,
  ),
  beleg: 'mod/h5pactivity: mod_form.php, lib.php (h5pactivity_update_instance), classes/local/grader.php; '
      'h5p/classes/api.php, framework.php',
);
