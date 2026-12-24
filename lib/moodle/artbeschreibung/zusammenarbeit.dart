// Wiki, Board, Kanban-Board: `<art>_update_instance` speichert nur die
// Einstellungen und löscht keine Beiträge.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _beitraege = Einstellung.personen('Ändert, wer beitragen oder Beiträge ändern kann.');
const _sichtbar = Einstellung.personen('Ändert, was die Teilnehmenden voneinander sehen.');
const _darstellung = Einstellung.frei();
const _nurBeimAnlegen = Einstellung.gesperrt('Nur beim Anlegen wählbar; bei bestehenden Wikis sperrt Moodle das Feld.');

Artbeschreibung _zusammen(
  String modul,
  String bezeichnung, {
  required String lesen,
  required Set<String> eigeneWerkzeuge,
  required String ungeleseneTexte,
  required Map<String, Einstellung> einstellungen,
  Set<String> inhaltsfelder = const {'introeditor'},
  required String beleg,
  Map<String, Set<String>> mitgeaendert = const {},
}) =>
    Artbeschreibung(
      modul: modul,
      bezeichnung: bezeichnung,
      lesen: {'aktivitaet_lesen', lesen},
      eigeneWerkzeuge: eigeneWerkzeuge,
      anlegen: Anlegen.aktivitaetAnlegen,
      aendern: Aendern.alleEinstellungen,
      einstellungen: {...gemeinsam, ...einstellungen},
      muster: gemeinsameMuster,
      inhaltsfelder: inhaltsfelder,
      geheim: const {},
      wegwerfkennwoerter: const {},
      pflichtfeld: null,
      nurInhalte: false,
      inAktivitaetsauswahl: true,
      wichtig: const [],
      sicherungstexte: const [beschreibungstext],
      ungeleseneTexte: ungeleseneTexte,
      beleg: beleg,
      mitgeaendert: mitgeaendert,
    );

final wiki = _zusammen(
  'wiki',
  'Wiki',
  lesen: 'wiki_lesen',
  eigeneWerkzeuge: const {'wiki_lesen', 'wikiseite_schreiben', 'wikiseite_loeschen'},
  ungeleseneTexte: 'Wikiseiten',
  einstellungen: const {
    'wikimode': _nurBeimAnlegen,
    'firstpagetitle': _nurBeimAnlegen,
    'defaultformat': _darstellung,
    'forceformat': _darstellung,
  },
  beleg: 'mod/wiki: mod_form.php, lib.php (wiki_update_instance)',
);

final board = _zusammen(
  'board',
  'Board',
  lesen: 'board_lesen',
  eigeneWerkzeuge: const {'board_lesen', 'board_aendern'},
  ungeleseneTexte: 'Karten',
  inhaltsfelder: const {'introeditor', 'background_image'},
  einstellungen: const {
    'templateid': Einstellung.frei(nichtBelegt: 'Wirkung einer Vorlage auf ein bestehendes Board'),
    'background_color': _darstellung,
    'addrating': _sichtbar,
    'hideheaders': _darstellung,
    'sortby': _darstellung,
    'singleusermode': Einstellung.personen('Ändert, wessen Notizen wer sieht.',
        zeichen: 'Verstecktes Feld „hasnotes“; Moodle sperrt die Auswahl.'),
    'postbyenabled': _beitraege,
    'postby': _beitraege,
    'userscanedit': _beitraege,
    'embed': _darstellung,
    'enableblanktarget': _darstellung,
    'hidename': _darstellung,
  },
  // Kein Wert, sondern das Zeichen, dass es inzwischen Karten gibt (mod_form.php).
  mitgeaendert: {
    '': {r'^hasnotes$'},
  },
  beleg: 'brickfield/moodle-mod_board (MOODLE_405_STABLE): mod_form.php, lib.php (board_update_instance)',
);

final kanban = _zusammen(
  'kanban',
  'Kanban-Board',
  lesen: 'kanban_lesen',
  eigeneWerkzeuge: const {'kanban_lesen', 'kanban_aendern'},
  ungeleseneTexte: 'Karten',
  einstellungen: const {
    'userboards': Einstellung.personen('Ändert, wer ein eigenes Board hat.'),
    'history': Einstellung.personen('Schaltet das Protokoll der Karten ein oder aus.'),
    'usenumbers': _darstellung,
    'linknumbers': _darstellung,
    'showauthors': _sichtbar,
  },
  beleg: 'bycs-lp/moodle-mod_kanban: mod_form.php, lib.php (kanban_update_instance)',
);
