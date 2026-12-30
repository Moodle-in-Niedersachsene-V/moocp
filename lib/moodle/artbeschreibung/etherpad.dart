import 'artbeschreibung.dart';

const etherpadGroupPadWarning =
    'Achtung: Beim Abschalten des Gruppenmodus gehen die Gruppen-Pads samt ihren Texten verloren, '
    'wenn in Moodle die automatische Löschung eingerichtet ist.';

const etherpad = Artbeschreibung(
  modul: 'etherpadlite',
  bezeichnung: 'Etherpad Lite',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.nurOptionen,
  einstellungen: {
    'name': Einstellung.frei(),
    'groupmode': Einstellung.personen('Ändert, ob der Kurs gemeinsam oder in Gruppen am Pad arbeitet.'),
  },
  muster: {},
  inhaltsfelder: {},
  geheim: {},
  wegwerfkennwoerter: {},
  pflichtfeld: null,
  nurInhalte: false,
  inAktivitaetsauswahl: true,
  wichtig: ['groupmode'],
  sicherungstexte: [],
  ungeleseneTexte: 'Texte der Pads',
  beleg: 'grabs/moodle-mod_etherpadlite: mod_form.php, lib.php, '
      'classes/observer/group.php (course_module_updated) und classes/util.php (get_fullurl). '
      'Im Testkurs gemessen am 30.12.2026 (Anlegen, Ändern, Rücklesen).',
);

/// Moodle may queue deletion when switching an existing activity to no groups.
bool etherpadDeletesGroupPads(String? module, String? before, String? after) =>
    module == etherpad.modul && const {'1', '2'}.contains(before) && after == '0';
