// Alle Artbeschreibungen (E50). Eine Art, die hier fehlt, ist unbekannt.
import 'artbeschreibung.dart';
import 'aufgabe.dart';
import 'befragung.dart';
import 'bildergalerie.dart';
import 'fortschrittsliste.dart';
import 'gruppen.dart';
import 'inhalte.dart';
import 'lernlandkarte.dart';
import 'quiz.dart';
import 'unterkurs.dart';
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
  lernlandkarte,
  gruppenwahl,
  collabora,
  bildergalerie,
]);

/// Null: unbekannte Aktivitätsart.
Artbeschreibung? artbeschreibung(String? modul) => artbeschreibungen.where((b) => b.modul == modul).firstOrNull;

/// Die Arten mit [aendern], in der Reihenfolge von [artbeschreibungen].
Set<String> artenMit(Aendern aendern) =>
    {for (final b in artbeschreibungen) if (b.aendern == aendern) b.modul};

/// Die Arten, die ein Werkzeug anlegen kann.
final Set<String> anlegbareArten = Set.unmodifiable(
    [for (final b in artbeschreibungen) if (b.anlegen != Anlegen.nein) b.modul]);
