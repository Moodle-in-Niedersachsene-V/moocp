// Artbeschreibung (E50): was moocp an einer Aktivitätsart lesen, anlegen und
// ändern darf und was eine Änderung bewirkt. Eine Beschreibung öffnet keine
// Adresse; das tut nur die Positivliste (E3), deren Modulnamen
// test/artbeschreibung_test.dart mit den Beschreibungen gleich hält.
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

/// Ein Textfeld, das nach dem Wiederherstellen verglichen wird: Element in
/// `<modul>.xml`, Feld im Formular, Anzeigename im Bericht.
typedef Sicherungstext = ({String element, String formular, String anzeige});

/// Die eine Datei, aus der eine Art besteht: genau eine mit [endung] im
/// Dateibereich [feld], Pflicht beim Anlegen. [hinweis] und [austausch] (nur
/// beim Ändern) stehen in der Freigabe, [nichtGeprueft] in der Antwort.
typedef Paket = ({String feld, String endung, String hinweis, String austausch, String nichtGeprueft});

class Einstellung {
  const Einstellung.frei({this.folge, this.nichtBelegt})
      : wirkung = Wirkung.frei,
        zeichen = null,
        ohneDaten = null,
        sonst = null,
        nieAuf = null,
        nimmtWeg = null,
        grundNieAuf = null;

  /// [folge]: der Satz, was geschieht.
  const Einstellung.personen(String this.folge, {this.zeichen, this.nieAuf,
      this.nimmtWeg, this.grundNieAuf, this.nichtBelegt})
      : wirkung = Wirkung.wirktAufPersonen,
        ohneDaten = null,
        sonst = null;

  /// [zeichen]: woran das Formular zeigt, dass es schon Daten gibt.
  /// [ohneDaten]: CSS-Selektor, den das Formular nur hat, solange es keine
  /// gibt; fehlt er, gelten Daten als vorhanden. Eine Einstellung ohne solches
  /// Zeichen ist [Einstellung.gesperrt]. [sonst]: die Folge einer Änderung, die
  /// nichts entfernt.
  const Einstellung.loescht(String this.folge,
      {required String this.zeichen, required String this.ohneDaten, this.sonst, this.nichtBelegt})
      : wirkung = Wirkung.kannDatenLoeschen,
        nieAuf = null,
        nimmtWeg = null,
        grundNieAuf = null;

  /// [folge]: warum moocp sie nie ändert. Beim Anlegen gilt das nicht von selbst.
  const Einstellung.gesperrt(String this.folge, {this.nichtBelegt})
      : wirkung = Wirkung.gesperrt,
        zeichen = null,
        ohneDaten = null,
        sonst = null,
        nieAuf = null,
        nimmtWeg = null,
        grundNieAuf = null;

  final Wirkung wirkung;
  final String? folge;
  final String? zeichen;
  final String? ohneDaten;
  final String? sonst;

  /// Der eine Wert (value im Formular), auf den die App eine bestehende
  /// Aktivität nie umstellt, weil Moodle dabei Daten löschte; [grundNieAuf]
  /// sagt, welche.
  final String? nieAuf;

  /// Wie [nieAuf] für eine Richtung: ob die Änderung von den Formularfeldern
  /// [alt] zu [neu] wegnimmt, was Lernende beim nächsten Speichern verlören.
  final bool Function(List<MapEntry<String, String>> alt, List<MapEntry<String, String>> neu)? nimmtWeg;
  final String? grundNieAuf;

  /// Was an der Wirkung nicht am Quelltext belegt ist; dann gilt die
  /// vorsichtigere.
  final String? nichtBelegt;
}

class Artbeschreibung {
  const Artbeschreibung({
    required this.modul,
    required this.bezeichnung,
    required this.lesen,
    required this.eigeneWerkzeuge,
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
    required this.sicherungstexte,
    required this.ungeleseneTexte,
    required this.beleg,
    this.mitgeaendert = const {},
    this.neuBeimAnlegen = const {},
    this.paket,
  });

  /// `modulename` in Moodle.
  final String modul;
  final String bezeichnung;

  /// Die Werkzeuge, mit denen die KI die Art liest.
  final Set<String> lesen;

  /// Die Werkzeuge, die es nur wegen dieser Art gibt; sie verschwinden, wenn
  /// die Instanz die Art nicht anbietet (E47).
  final Set<String> eigeneWerkzeuge;
  final Anlegen anlegen;
  final Aendern aendern;

  /// Schlüssel wie in einstellungen.json. Was weder hier noch in [muster]
  /// steht, hat niemand geprüft: Schalter, Zahlen und Zeiten bleiben änderbar
  /// („Wirkung nicht geprüft“), von Auswahllisten und Freitexten erfährt die
  /// KI nur die Beschriftung (E50, wirkung_pruefen.dart).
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

  /// Die Texte, die nach dem Wiederherstellen mit der Quelle verglichen werden;
  /// leer: keine.
  final List<Sicherungstext> sicherungstexte;

  /// Wie Texte heißen, die nicht im Formular stehen und deshalb ungeprüft bleiben.
  final String? ungeleseneTexte;

  final Paket? paket;

  /// Woran die Wirkungen nachgesehen sind (Moodle 5.1 bzw. Plugin-Repository).
  final String beleg;

  /// Feld → Felder (regulärer Ausdruck), die Moodle mit ihm zwangsläufig
  /// mitändert; unter '' die, die sich bei jedem Speichern ändern dürfen
  /// (formular_kontrolle.dart).
  final Map<String, Set<String>> mitgeaendert;

  /// Felder, die das Anlege-Formular bei jedem Laden neu vergibt.
  final Set<String> neuBeimAnlegen;

  /// Die Schlüssel aus [einstellungen], die nicht gesperrt sind.
  Set<String> get aenderbar =>
      {for (final e in einstellungen.entries) if (e.value.wirkung != Wirkung.gesperrt) e.key};

  Einstellung? einstellung(String schluessel) =>
      einstellungen[schluessel] ??
      muster.entries.where((m) => RegExp(m.key).hasMatch(schluessel)).firstOrNull?.value;
}
