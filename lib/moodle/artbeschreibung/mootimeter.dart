import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const mootimeter = Artbeschreibung(
  modul: 'mootimeter',
  bezeichnung: 'Mootimeter',
  lesen: {'aktivitaet_lesen', 'mootimeter_lesen'},
  eigeneWerkzeuge: {'mootimeter_lesen', 'mootimeter_seite_setzen'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.nurOptionen,
  einstellungen: gemeinsam,
  muster: gemeinsameMuster,
  inhaltsfelder: {},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: [],
  sicherungstexte: [],
  ungeleseneTexte: 'Antworten, Ergebnisse und Teilnehmendennamen',
  beleg:
      'bycs-lp/moodle-mod_mootimeter: mod_form.php, db/services.php, classes/helper.php, '
      'classes/local/pagelist.php, tools/poll/classes/poll.php, '
      'tools/wordcloud/classes/wordcloud.php und tools/quiz/classes/quiz.php. '
      'Im Testkurs gemessen am 30.12.2026 (Anlegen, Ändern, Rücklesen).',
);
