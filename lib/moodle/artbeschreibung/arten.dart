// Alle Artbeschreibungen (E50). Eine Art, die hier fehlt, ist unbekannt.
import 'abstimmung.dart';
import 'artbeschreibung.dart';
import 'attendance.dart';
import 'aufgabe.dart';
import 'befragung.dart';
import 'bildergalerie.dart';
import 'datenbank.dart';
import 'etherpad.dart';
import 'feedback.dart';
import 'forum.dart';
import 'fortschrittsliste.dart';
import 'gemeinsam.dart';
import 'glossar.dart';
import 'gruppen.dart';
import 'h5p.dart';
import 'hot_question.dart';
import 'inhalte.dart';
import 'lektion.dart';
import 'lernlandkarte.dart';
import 'mootimeter.dart';
import 'quiz.dart';
import 'ratingallocate.dart';
import 'scorm.dart';
import 'sticky_notes.dart';
import 'unterkurs.dart';
import 'workshop.dart';
import 'zusammenarbeit.dart';

export 'artbeschreibung.dart';
export 'gemeinsam.dart' show gemeinsam, gemeinsameMuster, gruppenFelder;

final List<Artbeschreibung> artbeschreibungen = List.unmodifiable([
  textseite,
  textfeld,
  aufgabe,
  verzeichnis,
  unterabschnitt,
  buch,
  test,
  fragensammlung,
  fortschrittsliste,
  wiki,
  board,
  kanban,
  link,
  datei,
  unterkurs,
  befragung,
  abstimmung,
  feedback,
  forum,
  glossar,
  h5p,
  scorm,
  lektion,
  workshop,
  datenbank,
  lernlandkarte,
  gruppenwahl,
  collabora,
  bildergalerie,
  etherpad,
  hotQuestion,
  ratingallocate,
  mootimeter,
  attendance,
  stickyNotes,
]);

/// Null: unbekannte Aktivitätsart.
Artbeschreibung? artbeschreibung(String? modul) => artbeschreibungen.where((b) => b.modul == modul).firstOrNull;

/// The effect of changing [schluessel] on an activity of [b]; what moodleform_mod
/// gives every activity counts for each type. Null: nobody has checked it.
Einstellung? wirkungVon(Artbeschreibung b, String schluessel) =>
    b.einstellung(schluessel) ??
    gemeinsam[schluessel] ??
    gemeinsameMuster.entries.where((m) => RegExp(m.key).hasMatch(schluessel)).firstOrNull?.value;

/// The editors and file areas of [b] that moocp reads and writes; every other
/// one is a free text or file list nobody has checked.
Set<String> offeneInhaltsfelder(Artbeschreibung b) => {'introeditor', ...b.inhaltsfelder};

/// Die Arten mit [aendern], in der Reihenfolge von [artbeschreibungen].
Set<String> artenMit(Aendern aendern) =>
    {for (final b in artbeschreibungen) if (b.aendern == aendern) b.modul};

/// Types where `aendern` writes description and options, never files.
final optionsOnlyTypes = {...artenMit(Aendern.nurOptionen), ...artenMit(Aendern.eigenesWerkzeug)};

/// Die Arten, die ein Werkzeug anlegen kann.
final Set<String> anlegbareArten = Set.unmodifiable(
    [for (final b in artbeschreibungen) if (b.anlegen != Anlegen.nein) b.modul]);
