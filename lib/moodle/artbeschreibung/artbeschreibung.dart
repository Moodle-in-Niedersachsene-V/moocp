// Artbeschreibung (E50): was moocp an einer Aktivitätsart lesen, anlegen und
// ändern darf und was eine Änderung bewirkt. Eine Beschreibung öffnet keine
// Adresse; das tut nur die Positivliste (E3). Bis #649 gelten die bisherigen
// Aufzählungen; test/artbeschreibung_test.dart hält beide gleich.
//
// Neue Art: eine Beschreibung anlegen, in arten.dart eintragen.

/// Was eine Änderung bewirkt (E50).
enum Wirkung { frei, wirktAufPersonen, kannDatenLoeschen, gesperrt }

/// Wer eine Aktivität dieser Art anlegt.
enum Anlegen { aktivitaetAnlegen, nein }

/// Was sich an einer bestehenden Aktivität ändern lässt.
enum Aendern {
  /// Alle beschriebenen Einstellungen und Inhalte.
  alleEinstellungen,
  /// Nur die beschriebenen Optionen, keine Dateien.
  nurOptionen,
  /// Nur Gruppenmodus, Gruppierung und Voraussetzungen.
  nurGruppen,
  /// Über ein eigenes Werkzeug, nicht über `aendern`.
  eigenesWerkzeug,
}

class Einstellung {
  const Einstellung.frei({this.folge, this.nichtBelegt})
      : wirkung = Wirkung.frei,
        zeichen = null;

  /// [folge]: der Satz, was geschieht.
  const Einstellung.personen(String this.folge, {this.zeichen, this.nichtBelegt})
      : wirkung = Wirkung.wirktAufPersonen;

  /// [zeichen]: woran das Formular zeigt, dass es schon Daten gibt.
  const Einstellung.loescht(String this.folge, {required String this.zeichen, this.nichtBelegt})
      : wirkung = Wirkung.kannDatenLoeschen;

  /// [folge]: warum moocp sie nie ändert. Beim Anlegen gilt das nicht von selbst.
  const Einstellung.gesperrt(String this.folge, {this.nichtBelegt})
      : wirkung = Wirkung.gesperrt,
        zeichen = null;

  final Wirkung wirkung;
  final String? folge;
  final String? zeichen;

  /// Was an der Wirkung nicht am Quelltext belegt ist; dann gilt die
  /// vorsichtigere.
  final String? nichtBelegt;
}

class Artbeschreibung {
  const Artbeschreibung({
    required this.modul,
    required this.bezeichnung,
    required this.lesen,
    required this.anlegen,
    required this.aendern,
    required this.einstellungen,
    required this.muster,
    required this.inhaltsfelder,
    required this.geheim,
    required this.wegwerfkennwoerter,
    required this.pflichtfeld,
    required this.nurInhalte,
    required this.inAktivitaetsauswahl,
    required this.wichtig,
    required this.beleg,
  });

  /// `modulename` in Moodle.
  final String modul;
  final String bezeichnung;

  /// Die Werkzeuge, mit denen die KI die Art liest.
  final Set<String> lesen;
  final Anlegen anlegen;
  final Aendern aendern;

  /// Schlüssel wie in einstellungen.json. Was weder hier noch in [muster]
  /// steht, ist zu.
  final Map<String, Einstellung> einstellungen;

  /// Schlüssel mit Nummer oder gemeinsamem Anfang, als regulärer Ausdruck.
  final Map<String, Einstellung> muster;

  /// Editortexte und Dateibereiche (`<feld>.html`, `bereiche/<feld>/`).
  final Set<String> inhaltsfelder;

  /// Felder, deren Wert die KI nie erfährt, und Wegwerfkennwörter (E49).
  final Set<String> geheim;
  final Set<String> wegwerfkennwoerter;

  /// Das Editorfeld, das eine neue Aktivität mindestens braucht.
  final String? pflichtfeld;

  /// Nimmt keine Daten von Lernenden auf.
  final bool nurInhalte;

  /// Ob Moodle die Art in der Aktivitätsauswahl führt (E47).
  final bool inAktivitaetsauswahl;

  /// Einstellungen, die die Übersicht nach dem Lesen zeigt.
  final List<String> wichtig;

  /// Woran die Wirkungen nachgesehen sind (Moodle 5.1 bzw. Plugin-Repository).
  final String beleg;

  Einstellung? einstellung(String schluessel) =>
      einstellungen[schluessel] ??
      muster.entries.where((m) => RegExp(m.key).hasMatch(schluessel)).firstOrNull?.value;
}
