// Glossar: die Aktivität und ihre Einstellungen. Einträge, Kategorien und
// Kommentare gibt die App nie an die KI (A1). Begriffe spielt sie ein
// (glossar_einspielen, glossar_import.dart); beim Export prüft sie die Einträge
// nur selbst (glossar_exportieren, glossary_export.dart).
// glossary_update_instance löscht nichts: Ohne Kommentare oder Bewertung bleibt
// das Gespeicherte liegen. Mit „Sofort freigeben“ gibt es bei jedem Speichern
// alle wartenden Einträge frei. „globalglossary“ zeigt das Formular nur mit dem
// Recht dazu. „mainglossary“ friert mod_form.php ein, sobald ein anderes
// Glossar des Kurses das Hauptglossar ist.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _bewertung = Einstellung.personen('Ändert, wie Einträge bewertet werden und wer was davon sieht; ohne Bewertung '
    'fehlt sie auch in der Bewertungsübersicht. Schon vergebene Bewertungen rechnet Moodle beim Speichern nicht neu.');
const _rss = Einstellung.personen('Ändert, was Teilnehmende als RSS-Feed aus dem Glossar abrufen können.');

const glossar = Artbeschreibung(
  modul: 'glossary',
  bezeichnung: 'Glossar',
  lesen: {'aktivitaet_lesen'},
  eigeneWerkzeuge: {'glossar_einspielen', 'glossar_exportieren'},
  anlegen: Anlegen.aktivitaetAnlegen,
  aendern: Aendern.alleEinstellungen,
  einstellungen: {
    ...gemeinsam,
    'globalglossary': Einstellung.personen(
        'Ändert, ob Moodle die Begriffe dieses Glossars auch in anderen Kursen der Website verlinkt.'),
    'mainglossary': Einstellung.personen(
        'Ändert, ob Begriffe aus den anderen Glossaren des Kurses in dieses übernommen werden können.'),
    'defaultapproval': Einstellung.personen(
        'Ändert, ob neue Einträge sofort oder erst nach Freigabe sichtbar sind; bei „Ja“ gibt Moodle beim Speichern '
        'auch alle wartenden Einträge frei.'),
    'editalways': Einstellung.personen('Ändert, wie lange Lernende eigene Einträge bearbeiten und löschen können.'),
    'allowduplicatedentries': Einstellung.personen('Ändert, ob derselbe Begriff mehrfach eingetragen werden kann.'),
    'allowcomments': Einstellung.personen('Ändert, ob Lernende Einträge kommentieren können.'),
    'usedynalink': Einstellung.personen('Ändert, ob Moodle die Begriffe in Texten automatisch verlinkt.'),
    'displayformat': Einstellung.personen(
        'Ändert, wie Lernende die Einträge sehen, je nach Format mit den Namen der Verfasser.'),
    'approvaldisplayformat': Einstellung.frei(),
    'entbypage': Einstellung.frei(),
    'showalphabet': Einstellung.frei(),
    'showall': Einstellung.frei(),
    'showspecial': Einstellung.frei(),
    'allowprintview': Einstellung.frei(),
    'rsstype': _rss,
    'rssarticles': _rss,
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
  wichtig: ['mainglossary', 'defaultapproval', 'editalways', 'allowcomments', 'usedynalink', 'displayformat', 'assessed'],
  sicherungstexte: [beschreibungstext],
  ungeleseneTexte: 'Einträge',
  // glossary_update_instance rechnet ohne Bewertung den Zeitraum zurück. Mit
  // der Bewertung entsteht oder verschwindet ihre Bestehensgrenze (leer oder 0).
  mitgeaendert: {
    'assessed': {r'^ratingtime$', r'^assesstime(start|finish)', r'^gradepass$'},
  },
  beleg: 'mod/glossary: mod_form.php, lib.php (glossary_update_instance, glossary_add_instance)',
);
