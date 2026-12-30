// Die Bausteine der Positivliste (E3): was eine Regel ist und was die Regeln
// aller Bereiche gemeinsam prüfen. Die Regeln selbst stehen je Bereich in einer
// Datei daneben; die Sperrliste (../sperrliste.dart) greift davor.
import '../browserliste.dart' show istZahl;

typedef Felder = List<MapEntry<String, String>>;

/// Eine Datei für einen Upload.
class Anhang {
  Anhang(this.feld, this.dateiname, this.bytes, this.mime);
  final String feld;
  final String dateiname;
  final List<int> bytes;
  final String mime;
}

/// Eine Regel der Positivliste.
class Erlaubt {
  const Erlaubt(
    this.methode,
    this.pfad,
    this.zweck, {
    this.parameter,
    this.formular,
    this.inhalt,
    this.anhang,
    this.lesend = false,
    this.nurNamenssperre = false,
    this.nurVoraussetzungen = false,
    this.nurGruppenueberschreibung = false,
    this.nurKursbadge = false,
    this.nurBildergalerie = false,
  });
  final String methode;
  final String pfad;
  final String zweck;

  /// Ob die Regel nur für den einen Aufrufer gilt, mit dem die App selbst die
  /// Namen der Teilnehmenden eines Kurses für die Datenschutzprüfung liest (E36,
  /// [MoodleZugang.teilnehmendenseiteLesen]). Für die eingebauten Werkzeuge
  /// ([MoodleZugang.erlaubt]) und für Plugins ([MoodleZugang.erlaubtZumLesen])
  /// gibt es eine solche Regel nicht.
  final bool nurNamenssperre;

  /// Ob die Regel nur für den einen Aufrufer gilt, mit dem `voraussetzungen_setzen`
  /// das Formular einer bestehenden Aktivität speichert
  /// ([MoodleZugang.voraussetzungenSpeichern]). [MoodleZugang.erlaubt] kennt sie
  /// nicht: Für `aendern` bleiben die Aktivitätsarten beschränkt.
  final bool nurVoraussetzungen;

  /// Ob die Regel nur für den einen Aufrufer gilt, mit dem eine bestehende
  /// Gruppenüberschreibung eines Tests geändert oder gelöscht wird
  /// ([Gruppenueberschreibung]). [MoodleZugang.erlaubt] kennt sie nicht.
  final bool nurGruppenueberschreibung;

  /// Whether the rule applies only to the one caller that reads course badges
  /// ([CourseBadge]). [MoodleZugang.erlaubt] and [MoodleZugang.erlaubtZumLesen]
  /// do not know it, so it never reaches a plugin.
  final bool nurKursbadge;

  /// Whether the rule applies only to the dedicated Lightbox Gallery caller
  /// after freshly checking `comments=0` (#862). Neither general tools nor
  /// plugins can use it.
  final bool nurBildergalerie;

  /// Ob die Regel eine Seite oder Datei nur liest: ein GET, das Inhalt oder
  /// Einstellungen zeigt, ohne in Moodle etwas zu ändern, und nicht nur als
  /// Schritt eines Schreibvorgangs da ist (Formular für Neues, Rückfrage vor dem
  /// Löschen, Aktion mit sesskey). Nur solche Regeln gelten für Plugins
  /// ([MoodleZugang.erlaubtZumLesen]): Ein Plugin schreibt nur über die
  /// eingebauten Werkzeuge, mit Freigabe, Namensprüfung, Stand-Prüfung und
  /// Rücklesen (E36). Für die eingebauten Werkzeuge ändert die Angabe nichts.
  /// Im Zweifel bleibt sie false: Ein GET mit Nebenwirkung (eine Sperre, ein
  /// angelegter Datensatz) ist kein Lesen.
  final bool lesend;
  final bool Function(Map<String, String> q)? parameter;
  final bool Function(Felder f)? formular;

  /// Prüft die hochgeladene Datei. Eine Regel mit diesem Prüfer passt nur auf
  /// Anfragen mit Datei.
  final bool Function(Anhang a)? anhang;

  /// Prüft einen JSON-Rumpf (Moodle-AJAX-Dienste), mit den Parametern der Adresse.
  final bool Function(Map<String, String> q, String rumpf)? inhalt;
}

String? wertIn(Felder f, String name) {
  for (final e in f) {
    if (e.key == name) return e.value;
  }
  return null;
}

/// Eine Nummer ab 1: `update=0` bei einem Bearbeitungsformular wäre kein Bearbeiten
/// einer bestehenden Aktivität, und Anlegen ist für diese Typen nicht erlaubt.
bool istNummer(String? s) => istZahl(s) && (int.tryParse(s!) ?? 0) > 0;

bool istGesetzt(String? s) => s != null && s.isNotEmpty;

/// Das Formular trägt die Marke seiner Klasse (`_qf__<klasse>`). Die Klassen
/// wandern zwischen Moodle-Versionen den Namensraum (question_export_form
/// wurde qbank_exportquestions\form\export_form), deshalb ein Muster.
bool hatMarke(Felder f, RegExp muster) => f.any((e) => muster.hasMatch(e.key));

bool nurSchluessel(Map<String, String> q, Set<String> erlaubt) =>
    q.keys.every(erlaubt.contains);

/// Was die Regeln über die Sitzung des Zugangs wissen müssen. Der Zugang führt
/// diesen Stand, die Regeln lesen ihn nur.
abstract interface class PositivStand {
  int? get eigeneId;
  Set<String> get filterKontexte;
  Set<String> get letterContexts;
  Set<({int course, int block})> get courseBlocks;
}
