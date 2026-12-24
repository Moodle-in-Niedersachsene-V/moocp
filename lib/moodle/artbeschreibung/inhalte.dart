// Arten, die nur Inhalte der Lehrkraft tragen: Textseite, Textfeld, Link, Datei,
// Verzeichnis, Buch, Unterabschnitt, Fragensammlung. `<art>_update_instance`
// speichert dort nur die Einstellungen und löscht keine Daten von Lernenden.
import 'artbeschreibung.dart';
import 'gemeinsam.dart';

const _darstellung = Einstellung.frei();

Artbeschreibung _inhalt(
  String modul,
  String bezeichnung, {
  Set<String> lesen = const {'aktivitaet_lesen'},
  Set<String> eigeneWerkzeuge = const {},
  List<Sicherungstext> sicherungstexte = const [beschreibungstext],
  String? ungeleseneTexte,
  Map<String, Einstellung> einstellungen = const {},
  Map<String, Einstellung> muster = const {},
  Set<String> inhaltsfelder = const {'introeditor'},
  String? pflichtfeld,
  bool inAktivitaetsauswahl = true,
}) =>
    Artbeschreibung(
      modul: modul,
      bezeichnung: bezeichnung,
      lesen: lesen,
      eigeneWerkzeuge: eigeneWerkzeuge,
      anlegen: Anlegen.aktivitaetAnlegen,
      aendern: Aendern.alleEinstellungen,
      einstellungen: {...gemeinsam, ...einstellungen},
      muster: {...gemeinsameMuster, ...muster},
      inhaltsfelder: inhaltsfelder,
      geheim: const {},
      wegwerfkennwoerter: const {},
      pflichtfeld: pflichtfeld,
      nurInhalte: true,
      inAktivitaetsauswahl: inAktivitaetsauswahl,
      wichtig: const [],
      sicherungstexte: sicherungstexte,
      ungeleseneTexte: ungeleseneTexte,
      beleg: 'mod/$modul: mod_form.php, lib.php (${modul}_update_instance)',
    );

final textseite = _inhalt(
  'page',
  'Textseite',
  inhaltsfelder: const {'introeditor', 'page'},
  sicherungstexte: const [
    beschreibungstext,
    (element: 'content', formular: 'page[text]', anzeige: 'Seiteninhalt'),
  ],
  pflichtfeld: 'page',
  einstellungen: const {
    'display': _darstellung,
    'popupwidth': _darstellung,
    'popupheight': _darstellung,
    'printintro': _darstellung,
    'printlastmodified': _darstellung,
    'legacyfiles': _darstellung,
  },
);

final textfeld = _inhalt('label', 'Textfeld', pflichtfeld: 'introeditor');

final link = _inhalt(
  'url',
  'Link',
  einstellungen: const {
    'externalurl': Einstellung.frei(),
    'display': _darstellung,
    'popupwidth': _darstellung,
    'popupheight': _darstellung,
    'printintro': _darstellung,
  },
  muster: const {
    r'^(pargroup|parameter|variable)_\d+$': Einstellung.personen(
        'Moodle hängt Angaben an die Adresse an, auch solche über die aufrufende Person.'),
  },
);

final datei = _inhalt(
  'resource',
  'Datei',
  inhaltsfelder: const {'introeditor', 'files'},
  einstellungen: const {
    'legacyfiles': _darstellung,
    'display': _darstellung,
    'showsize': _darstellung,
    'showtype': _darstellung,
    'showdate': _darstellung,
    'popupwidth': _darstellung,
    'popupheight': _darstellung,
    'printintro': _darstellung,
    'filterfiles': _darstellung,
  },
);

final verzeichnis = _inhalt(
  'folder',
  'Verzeichnis',
  inhaltsfelder: const {'introeditor', 'files'},
  einstellungen: const {
    'display': _darstellung,
    'showexpanded': _darstellung,
    'showdownloadfolder': _darstellung,
    'forcedownload': _darstellung,
  },
);

final buch = _inhalt(
  'book',
  'Buch',
  lesen: const {'aktivitaet_lesen', 'buch_lesen'},
  eigeneWerkzeuge: const {'buch_lesen', 'buch_ordnen', 'buchkapitel_anlegen', 'buchkapitel_loeschen', 'buchkapitel_verschieben', 'buchkapitel_sichtbarkeit_setzen'},
  ungeleseneTexte: 'Kapitel',
  einstellungen: const {'numbering': _darstellung, 'customtitles': _darstellung},
);

// subsection_update_instance überträgt die Voraussetzungen auf den Abschnitt.
final unterabschnitt = _inhalt('subsection', 'Unterabschnitt', inhaltsfelder: const {}, inAktivitaetsauswahl: false);

final fragensammlung = _inhalt(
  'qbank',
  'Fragensammlung',
  lesen: const {'aktivitaet_lesen', 'fragen_lesen'},
  inAktivitaetsauswahl: false,
);
