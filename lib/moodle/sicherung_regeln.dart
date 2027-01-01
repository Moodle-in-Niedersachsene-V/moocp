// Regeln für die Sicherung einer Aktivität: reine Funktionen ohne Netz und ohne
// Datei. Die Positivliste in positivliste/ und der Ablauf in sicherung.dart
// prüfen dasselbe hier, und die Tests prüfen es gegen HTML-Vorlagen
// (test/sicherung_regeln_test.dart).
//
// Gemessen (docs/plans/moodle-sicherung-formulare.md): Die Schritte laufen über
// /backup/backup.php mit dem versteckten Feld stage (1, 2, 4). setting_root_users=0
// steht auf dem geprüften Konto bereits im Formular. Alles andere hier ist
// UNGEMESSEN und ist im Code als solches markiert.

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// Die Nutzerdaten-Optionen der Sicherung. Alle aus, sonst fällt die Sicherung
/// nicht unter „ohne Nutzerdaten". UNGEMESSEN außer users und enrolments; die
/// übrigen sind die Namen des Moodle-Kerns und stehen auf der Liste, damit sie
/// nicht still eingeschaltet bleiben. Steht ein Feld da und ist nicht 0, bricht
/// die Sicherung ab. Fehlt ein Feld, zählt es als aus: Die meisten hängen in
/// Moodle an `users` (UNGEMESSEN). Fehlt `users` selbst (Konto ohne Berechtigung),
/// ist das erlaubt, solange keine Option eingeschaltet ist ([nutzerdatenPflichtFehler]).
///
/// Was auf der Liste steht und warum:
///   - users, enrolments, groups, userscompletion, logs, grade_histories:
///     Personen und ihre Spuren (so seit der ersten Fassung).
///   - role_assignments: Rollenzuordnungen sind Zuordnungen von Personen.
///   - comments: Kommentare tragen die Kennung ihres Verfassers; Lernende können
///     in Kursinhalten kommentieren.
///   - calendarevents: Kalendereinträge tragen die Kennung ihres Anlegers, und
///     wer sie anlegen darf, bestimmt die Instanz; ob Lernende dabei sind, kann
///     die App nicht sehen. Der Preis: Termine, die die Lehrkraft im Kurs
///     angelegt hat, kommen nicht mit (die Freigabe sagt es).
///   - anonymize: gehört zu den Optionen mit Personenbezug (es wirkt nur mit
///     `users`); die App schaltet es mit aus, damit keine Sicherung mit
///     „anonymisierten" Nutzerdaten entsteht, die nach Nutzerdaten aussähe.
/// Bewusst nicht auf der Liste: `competencies` (die Zuordnung von Kompetenzen
/// zum Kurs ist Struktur; Einschätzungen einzelner Personen hängen laut Moodle
/// an `users`, UNGEMESSEN -- das Archiv wird darauf geprüft), `permissions`
/// (Rechte von Rollen, keine Personen) und `contentbankcontent` (Inhalte der
/// Lehrkraft). Ihr Fehlen hier ist keine Zusage, dass sie nie Namen tragen: Die
/// Prüfung des Archivs nennt, was sie nicht prüft (`archivAutorenHinweis`).
/// Course badges (`badges`) are deliberately not listed: they are course content
/// and travel with a backup of the whole course ([setCourseBadges], [courseBadgesNote]).
const Set<String> nutzerdatenOptionen = {
  'users', 'enrolments', 'groups', 'userscompletion', 'logs', 'grade_histories',
  'role_assignments', 'comments', 'calendarevents', 'anonymize',
};

/// Was die Freigabe der Sicherung über die ausgeschalteten Optionen sagt: Es
/// sind genau die von [nutzerdatenOptionen], auch dort, wo sie nur Inhalte der
/// Lehrkraft wären (Termine, Gruppen).
const sicherungAusgeschaltet = 'Ausgeschaltet, auch wo es nur Inhalte der Lehrkraft wären: Kalendereinträge, '
    'Kommentare, Gruppen, Rollenzuordnungen, Aktivitätsabschluss, Protokolle und Bewertungsverläufe.';

/// Switches course badges in [fields] on or off where [page] offers an editable
/// checkbox for them, for backup (first page) and restore (settings page) alike.
/// Only a whole course takes them along: the site default may leave them off for
/// it, or on for a part of the course. A locked or missing setting stays as it is.
void setCourseBadges(dom.Element page, List<MapEntry<String, String>> fields, {required bool on}) {
  const name = 'setting_root_badges';
  final offered = page
      .querySelectorAll('input[type="checkbox"][name="$name"]')
      .any((e) => !e.attributes.containsKey('disabled'));
  if (!offered) return;
  final value = MapEntry(name, on ? '1' : '0');
  final last = fields.lastIndexWhere((e) => e.key == name);
  last < 0 ? fields.add(value) : fields[last] = value;
}

/// What the approval says about course badges, read from the confirmation page
/// ([confirmation]): Moodle does not offer them for every backup.
String courseBadgesNote(List<MapEntry<String, String>> confirmation) =>
    letzteWerte(confirmation)['setting_root_badges'] == '1'
        ? 'Kursbadges kommen mit. Verleihungen von Hand entfernt die App nach dem Herunterladen aus der '
            'Datei; gelingt das nicht, sagt es die Antwort.'
        : 'Kursbadges sind in dieser Sicherung nicht dabei.';

const gruppierungsHinweis = 'Gruppen werden nicht mitgesichert. Die Zuordnung zu einer Gruppierung '
    'im Zielkurs ist nicht garantiert und wird nicht gegengeprüft. Vorhandene Gruppen und der '
    'Gruppenmodus ersetzen die Auswahl der Gruppierung nicht; nach der Wiederherstellung prüfen. '
    'Zuordnen: gruppierungen_lesen zeigt im Quellkurs, welche Gruppierungen mit welchen Gruppen '
    'gebraucht werden; aendern setzt groupingid je Aktivität. Fehlt die Gruppierung im Zielkurs, '
    'stellt aendern die Rückfrage, sie samt Gruppen mit gruppierung_anlegen anzulegen -- nicht '
    'still weglassen. Gruppenwahl (choicegroup): aktivitaet_lesen zeigt im Quellkurs Gruppenauswahl, '
    'Gruppenlimits und limitanswers; aendern setzt sie im Zielkurs.';

/// Das `_userinfo`-Feld je Aktivität und je Abschnitt (gemessen: jedes Abschnittsfeld hat eines).
final RegExp _nutzerdatenUserinfo = RegExp(r'^setting_(activity|section)_[a-z0-9_]+_\d+_userinfo$');
final RegExp _aktivitaetEingeschaltet = RegExp(r'^setting_activity_[a-z0-9_]+_(\d+)_included$');

/// Der letzte Wert je Feldname. Moodle setzt vor jedes Kontrollkästchen ein
/// verstecktes Feld mit 0, und PHP nimmt den letzten Wert.
Map<String, String> letzteWerte(List<MapEntry<String, String>> f) => {for (final e in f) e.key: e.value};

/// Die erste Nutzerdaten-Option, die eingeschaltet ist, oder null. Fehlende
/// Felder zählen als aus, ein eingeschaltetes Feld nicht. Der Name ist ein
/// Feldname von Moodle, kein Inhalt.
String? nutzerdatenEingeschaltet(List<MapEntry<String, String>> f) {
  for (final e in letzteWerte(f).entries) {
    final k = e.key;
    if (k.startsWith('setting_root_') &&
        nutzerdatenOptionen.contains(k.substring('setting_root_'.length)) &&
        e.value != '0') {
      return k;
    }
    if (_nutzerdatenUserinfo.hasMatch(k) && e.value != '0') return k;
  }
  return null;
}

/// Sind alle Nutzerdaten-Optionen aus? Fehlende Felder zählen als aus, ein
/// eingeschaltetes Feld nicht. Das gilt für die Wiederherstellung, wo das Archiv
/// selbst geprüft ist und Moodle `users` oft gar nicht anbietet. Die Sicherung
/// prüft zusätzlich [nutzerdatenPflichtFehler].
bool ohneNutzerdaten(List<MapEntry<String, String>> f) => nutzerdatenEingeschaltet(f) == null;

/// Ob die Seite einer Sicherung `setting_root_users` ausdrücklich auf 0 hat.
bool nutzerdatenAusdruecklichAus(List<MapEntry<String, String>> f) => letzteWerte(f)['setting_root_users'] == '0';

/// Die Pflicht zu `setting_root_users` vor dem Sichern. Hat das Feld einen Wert,
/// muss es 0 sein. Fehlt es, ist das für ein Konto ohne Berechtigung
/// `moodle/backup:userinfo` der normale Fall: Moodle lässt die Zeile dann weg und
/// sperrt `users` auf aus. Dann ist es in Ordnung, solange keine Nutzerdaten-Option
/// eingeschaltet ist. Eine eingeschaltete Option bricht ab, mit ihrem Namen.
/// Null heißt in Ordnung, sonst der Grund für den Abbruch vor dem Sichern.
String? nutzerdatenPflichtFehler(List<MapEntry<String, String>> f) {
  final w = letzteWerte(f)['setting_root_users'];
  if (w == null) {
    final an = nutzerdatenEingeschaltet(f);
    if (an != null) {
      return 'Die Einstellung „Nutzerdaten" (setting_root_users) fehlt auf dieser Seite, '
          'und $an ist eingeschaltet.';
    }
    return null;
  }
  if (w != '0') return 'Die Einstellung „Nutzerdaten" (setting_root_users) ist nicht ausgeschaltet.';
  return null;
}

/// Woher eine Sicherungsdatei im Sicherungsordner kommt.
enum SicherungsHerkunft {
  /// moocp hat sie heruntergeladen, geprüft, und sie hat sich seitdem nicht geändert.
  eigen,

  /// Es gibt eine Sicherung dieses Namens von moocp, aber die Datei ist eine andere (oder die
  /// Sicherung galt nicht als geprüft): Sie wurde ausgetauscht oder bearbeitet.
  geaendert,

  /// moocp kennt keine Sicherung dieses Namens: Die Datei kam von außen.
  fremd,
}

String _dateiSchluessel(String d) => d.replaceAll(r'\', '/').replaceFirst(RegExp(r'^\./'), '');

/// Ob [datei] eine eigene Sicherung ist. [eigene] sind die Sicherungsvorgänge der App mit dem
/// Dateinamen (relativ zum Sicherungsordner) und der Prüfsumme (SHA-256) der geprüften
/// Datei -- null, wenn der Vorgang nicht fertig und geprüft ist. Eigen ist eine Datei nur mit
/// gleichem Namen UND gleicher Prüfsumme: Der Name allein belegt nichts, jeder kann eine Datei
/// so nennen oder die eigene austauschen (A1: Dann kann sie Nutzerdaten und Inhalte
/// enthalten, die moocp beim Schreiben sonst abweist).
SicherungsHerkunft sicherungsHerkunft(
  Iterable<({String datei, String? pruefsumme})> eigene,
  String datei,
  String pruefsumme,
) {
  final name = _dateiSchluessel(datei);
  var bekannt = false;
  for (final e in eigene) {
    if (_dateiSchluessel(e.datei) != name) continue;
    bekannt = true;
    if (e.pruefsumme == pruefsumme) return SicherungsHerkunft.eigen;
  }
  return bekannt ? SicherungsHerkunft.geaendert : SicherungsHerkunft.fremd;
}

/// Die Stufe der Seite (stage), als Text, oder null.
String? schrittVon(List<MapEntry<String, String>> f) => letzteWerte(f)['stage'];

/// Die Aktivitäten, die die Seite einschließt: cmid -> Wert ('1' oder '0').
/// Auf der Schema- und der Bestätigungsseite sind das die versteckten
/// `setting_activity_<art>_<cmid>_included`-Felder.
Map<int, String> eingeschlosseneAktivitaeten(List<MapEntry<String, String>> f) {
  final aus = <int, String>{};
  letzteWerte(f).forEach((k, v) {
    final m = _aktivitaetEingeschaltet.firstMatch(k);
    if (m != null) aus[int.parse(m.group(1)!)] = v;
  });
  return aus;
}

/// Prüft die Bestätigungsseite (Schritt 4) gegen die Bestellung, bevor etwas
/// ausgeführt wird: genau diese Aktivität ist eingeschaltet, keine andere, und
/// keine Nutzerdaten. Null heißt in Ordnung, sonst der Grund für den Abbruch.
String? bestaetigungFehler(List<MapEntry<String, String>> f, {required int cmid}) {
  if (schrittVon(f) != '4') {
    return 'Die Seite ist keine Bestätigung (Schritt ${schrittVon(f) ?? 'unbekannt'}).';
  }
  final auswahl = eingeschlosseneAktivitaeten(f);
  if (auswahl[cmid] != '1') {
    return 'Die Bestätigung nennt nicht die gewählte Aktivität (cmid $cmid).';
  }
  for (final e in auswahl.entries) {
    if (e.key != cmid && e.value == '1') {
      return 'Die Bestätigung nimmt eine weitere Aktivität mit (cmid ${e.key}).';
    }
  }
  return bestaetigungNutzerdatenFehler(f);
}

/// Die Bestätigungsseite einer Sicherung muss `users` ausdrücklich aus haben und
/// darf sonst keine Nutzerdaten-Option eingeschaltet lassen. Der Grund nennt den
/// Feldnamen.
String? bestaetigungNutzerdatenFehler(List<MapEntry<String, String>> f) {
  final pflicht = nutzerdatenPflichtFehler(f);
  if (pflicht != null) return 'Die Bestätigung nennt die Nutzerdaten nicht ausgeschaltet. $pflicht';
  final an = nutzerdatenEingeschaltet(f);
  if (an != null) return 'Die Bestätigung schaltet Nutzerdaten ein ($an).';
  return null;
}

final RegExp _abschnittEingeschaltet = RegExp(r'^setting_section_section_(\d+)_included$');

/// Die Abschnitte, die die Seite einschließt: id -> Wert ('1' oder '0').
/// Gemessen ist nur der Feldname (`setting_section_section_ABSCHNITTSID_included`).
Map<int, String> eingeschlosseneAbschnitte(List<MapEntry<String, String>> f) {
  final aus = <int, String>{};
  letzteWerte(f).forEach((k, v) {
    final m = _abschnittEingeschaltet.firstMatch(k);
    if (m != null) aus[int.parse(m.group(1)!)] = v;
  });
  return aus;
}

/// Was die Feldreihenfolge der Auswahlseite nicht hergibt und die Kursübersicht
/// weiß: der Abschnitt je Aktivität ([abschnittJe], cmid -> Abschnittsid) und je
/// Unterabschnitt die Aktivität, die ihn trägt ([traeger], Abschnittsid -> cmid).
typedef Gliederung = ({Map<int, int> abschnittJe, Map<int, int> traeger});

const Gliederung ohneGliederung = (abschnittJe: {}, traeger: {});

/// Zu welchem Abschnitt jede Aktivität der Seite gehört: cmid -> Abschnittsid. Es
/// gilt die [gliederung]. Nur für Aktivitäten, die sie nicht kennt, zählt die
/// Reihenfolge der Felder: Moodle setzt jede Aktivität hinter das Feld ihres
/// Abschnitts (gemessen). Hinter einem Unterabschnitt trägt das nicht, denn der
/// Elternabschnitt geht ohne eigenes Feld weiter (Quelltext von Moodle 4.5 und
/// 5.1, backup_plan_builder; nicht gemessen). Eine Aktivität vor dem ersten
/// Abschnittsfeld hat ohne Gliederung keinen Eintrag.
Map<int, int> abschnittJeAktivitaet(List<MapEntry<String, String>> f, [Gliederung gliederung = ohneGliederung]) {
  final aus = <int, int>{};
  int? abschnitt;
  for (final e in f) {
    final s = _abschnittEingeschaltet.firstMatch(e.key);
    if (s != null) {
      abschnitt = int.parse(s.group(1)!);
      continue;
    }
    final a = _aktivitaetEingeschaltet.firstMatch(e.key);
    if (a == null) continue;
    final cmid = int.parse(a.group(1)!);
    final zu = gliederung.abschnittJe[cmid] ?? abschnitt;
    if (zu != null) aus.putIfAbsent(cmid, () => zu);
  }
  return aus;
}

/// Was für eine Bestellung auf der Seite eingeschaltet wird: das Gewählte
/// ([aktivitaeten], [abschnitte]) und die Rahmen darum.
typedef Wahl = ({
  Set<int> aktivitaeten,
  Set<int> abschnitte,
  Set<int> rahmenAktivitaeten,
  Set<int> rahmenAbschnitte,
});

/// Ein gewählter Abschnitt bringt seine Aktivitäten mit, ein gewählter
/// Unterabschnitt (als Aktivität oder als Abschnitt) seinen ganzen Inhalt.
/// Rahmen sind, was Moodle zusätzlich verlangt, damit das Gewählte mitkommt
/// (gemessen für den Abschnitt, für Unterabschnitte aus dem Quelltext): der
/// Abschnitt jeder gewählten Aktivität und bei einem Unterabschnitt dessen
/// Aktivität samt Elternabschnitt, jeweils ohne die übrigen Aktivitäten.
Wahl auswahlAufSeite(
  List<MapEntry<String, String>> f, {
  required Set<int> cmids,
  required Set<int> abschnitte,
  Gliederung gliederung = ohneGliederung,
}) {
  final zu = abschnittJeAktivitaet(f, gliederung);
  final akt = {...cmids};
  final sek = {...abschnitte};
  var gewachsen = true;
  while (gewachsen) {
    gewachsen = false;
    for (final t in gliederung.traeger.entries) {
      if (akt.contains(t.value) && sek.add(t.key)) gewachsen = true;
    }
    for (final e in zu.entries) {
      if (sek.contains(e.value) && akt.add(e.key)) gewachsen = true;
    }
  }
  final rahmenAkt = <int>{};
  final rahmenSek = <int>{};
  final offen = [...sek, for (final c in akt) if (zu[c] != null) zu[c]!];
  while (offen.isNotEmpty) {
    final id = offen.removeLast();
    if (!sek.contains(id) && !rahmenSek.add(id)) continue;
    final traeger = gliederung.traeger[id];
    if (traeger == null || akt.contains(traeger) || !rahmenAkt.add(traeger)) continue;
    final eltern = zu[traeger];
    if (eltern != null) offen.add(eltern);
  }
  return (aktivitaeten: akt, abschnitte: sek, rahmenAktivitaeten: rahmenAkt, rahmenAbschnitte: rahmenSek);
}

/// Die Auswahl, wie sie auf der Schema-Seite (Schritt 2) stehen soll: das
/// Gewählte und seine Rahmen ([auswahlAufSeite]). Alle übrigen Aktivitäten und
/// Abschnitte aus, `_userinfo` und Nutzerdaten aus. Null, wenn eine Nummer auf
/// der Seite fehlt oder eine gewählte Aktivität zu keinem Abschnitt der Seite
/// gehört. Die Seite wird nicht erweitert; jedes Feld behält seine Stelle, nur
/// der Wert ändert sich.
List<MapEntry<String, String>>? schemaWahl(
  List<MapEntry<String, String>> f, {
  required Set<int> cmids,
  required Set<int> abschnitte,
  Gliederung gliederung = ohneGliederung,
}) {
  final akt = eingeschlosseneAktivitaeten(f).keys.toSet();
  final sek = eingeschlosseneAbschnitte(f).keys.toSet();
  if (!cmids.every(akt.contains) || !abschnitte.every(sek.contains)) return null;
  if (!cmids.every(abschnittJeAktivitaet(f, gliederung).containsKey)) return null;
  final wahl = auswahlAufSeite(f, cmids: cmids, abschnitte: abschnitte, gliederung: gliederung);
  final aktWahl = {...wahl.aktivitaeten, ...wahl.rahmenAktivitaeten};
  final sekWahl = {...wahl.abschnitte, ...wahl.rahmenAbschnitte};
  return [
    for (final e in f)
      MapEntry(e.key, _wahlWert(e.key, e.value, aktWahl, sekWahl)),
  ];
}

String _wahlWert(String k, String v, Set<int> aktWahl, Set<int> sekWahl) {
  final a = _aktivitaetEingeschaltet.firstMatch(k);
  if (a != null) return aktWahl.contains(int.parse(a.group(1)!)) ? '1' : '0';
  final s = _abschnittEingeschaltet.firstMatch(k);
  if (s != null) return sekWahl.contains(int.parse(s.group(1)!)) ? '1' : '0';
  if (_nutzerdatenUserinfo.hasMatch(k)) return '0';
  if (k.startsWith('setting_root_') && nutzerdatenOptionen.contains(k.substring('setting_root_'.length))) {
    return '0';
  }
  return v;
}

/// Prüft die Bestätigungsseite (Schritt 4) einer Auswahl gegen die Bestellung.
/// Erwartet eingeschaltet sind das Gewählte und seine Rahmen
/// ([auswahlAufSeite]), sonst nichts, und keine Nutzerdaten. Null heißt in Ordnung, sonst der Grund für den Abbruch vor der
/// Ausführung.
String? bestaetigungWahlFehler(
  List<MapEntry<String, String>> f, {
  required Set<int> cmids,
  required Set<int> abschnitte,
  Gliederung gliederung = ohneGliederung,
}) {
  if (schrittVon(f) != '4') {
    return 'Die Seite ist keine Bestätigung (Schritt ${schrittVon(f) ?? 'unbekannt'}).';
  }
  final wahl = auswahlAufSeite(f, cmids: cmids, abschnitte: abschnitte, gliederung: gliederung);
  final erwartetAkt = {...wahl.aktivitaeten, ...wahl.rahmenAktivitaeten};
  final erwartetSek = {...wahl.abschnitte, ...wahl.rahmenAbschnitte};
  final akt = {
    for (final e in eingeschlosseneAktivitaeten(f).entries)
      if (e.value == '1') e.key,
  };
  final sek = {
    for (final e in eingeschlosseneAbschnitte(f).entries)
      if (e.value == '1') e.key,
  };
  if (akt.length != erwartetAkt.length || !akt.containsAll(erwartetAkt)) {
    final mehr = akt.difference(erwartetAkt).toList()..sort();
    final weniger = erwartetAkt.difference(akt).toList()..sort();
    return 'Die Bestätigung weicht bei den Aktivitäten ab (zu viel: ${mehr.join(', ')}; '
        'fehlt: ${weniger.join(', ')}).';
  }
  if (sek.length != erwartetSek.length || !sek.containsAll(erwartetSek)) {
    final mehr = sek.difference(erwartetSek).toList()..sort();
    final weniger = erwartetSek.difference(sek).toList()..sort();
    return 'Die Bestätigung weicht bei den Abschnitten ab (zu viel: ${mehr.join(', ')}; '
        'fehlt: ${weniger.join(', ')}).';
  }
  return bestaetigungNutzerdatenFehler(f);
}

/// What a backup without user data lacks, per module type. The text is meant for the
/// approval window.
///
/// Measured for glossary, database, wiki and forum (Moodle 4.5 and 5.1, backup without
/// user data): all entries, pages and posts are missing, the teacher's own included,
/// because Moodle stores them with an author (#554, #854). UNGEMESSEN for the other
/// types: their lines err on the side of naming too much.
const Map<String, String> _inhaltsLuecke = {
  'glossary': 'Glossar: alle Einträge',
  'data': 'Datenbank: alle Einträge',
  'forum': 'Forum: alle Beiträge',
  'wiki': 'Wiki: alle Seiten',
  'assign': 'Aufgabe: Abgaben und Bewertungen',
  'feedback': 'Feedback: Antworten',
  'questionnaire': 'Fragebogen: Antworten',
  'quiz': 'Test: Versuche und Antworten',
  'lesson': 'Lektion: Versuche und Antworten',
  'workshop': 'Workshop: Beiträge und Bewertungen',
  'choice': 'Abstimmung: Antworten',
  'chat': 'Chat: Nachrichten',
  'journal': 'Journal: Einträge',
  'h5pactivity': 'H5P: Ergebnisse',
  'scorm': 'SCORM: Versuche',
};

/// The module types whose content itself is missing in a backup without user data, not
/// only what learners handed in (measured, see [_inhaltsLuecke]).
const Set<String> _contentBehindUserData = {'glossary', 'data', 'wiki', 'forum'};

/// The start of the line that names a gap, in the approval window and in the final report.
const contentGapPrefix = 'Nicht mitgesichert, weil ohne Nutzerdaten: ';

/// One sentence for the final report of a restore or transfer: which content of the
/// module types [modules] the backup did not carry. Null when no such type is among them.
/// Only the types that lose their content are named; a test without attempts or an
/// assignment without submissions is what a teacher expects.
String? missingContentNote(Iterable<String> modules) {
  final gaps = inhaltsLuecken(modules.where(_contentBehindUserData.contains));
  return gaps.isEmpty ? null : '$contentGapPrefix${gaps.join('; ')}.';
}

/// Die Lücken zu den Modultypen [module], ohne Doppelte, in Reihenfolge.
List<String> inhaltsLuecken(Iterable<String> module) {
  final aus = <String>[];
  for (final m in module) {
    final t = _inhaltsLuecke[m];
    if (t != null && !aus.contains(t)) aus.add(t);
  }
  return aus;
}

/// Die Art einer Sicherung, wie sie in Freigabe und Protokoll steht. Eine
/// Einschränkung macht den ganzen Kurs nicht zu einer Auswahl: Der Typ hängt
/// nur am Kennzeichen „ganzer Kurs" und an der Zahl der gewählten Teile (null
/// oder nicht), nie an der Anzahl der Aktivitäten.
enum AuswahlArt {
  /// Der ganze Kurs, nichts eingeschränkt.
  ganzerKurs,

  /// Der ganze Kurs, aber nur die genannten Teile.
  ganzerKursEingeschraenkt,

  /// Teile eines Kurses, ohne Kennzeichen „ganzer Kurs".
  auswahl;

  String get text => switch (this) {
        ganzerKurs => 'ganzer Kurs',
        ganzerKursEingeschraenkt => 'ganzer Kurs, eingeschränkt auf die Auswahl',
        auswahl => 'Auswahl',
      };
}

AuswahlArt auswahlArt({required bool ganzerKurs, required bool nurGenannte}) {
  if (!ganzerKurs) return AuswahlArt.auswahl;
  return nurGenannte ? AuswahlArt.ganzerKursEingeschraenkt : AuswahlArt.ganzerKurs;
}

/// Schaltet auf einer Seite alle Nutzerdaten-Optionen aus, die sie schon
/// enthält (Schritt 1). Fehlende Felder bleiben fehlend.
List<MapEntry<String, String>> nutzerdatenAus(List<MapEntry<String, String>> f) {
  final neu = [...f];
  for (final k in letzteWerte(f).keys) {
    final rootOption = k.startsWith('setting_root_') && nutzerdatenOptionen.contains(k.substring('setting_root_'.length));
    if (rootOption || _nutzerdatenUserinfo.hasMatch(k)) {
      for (var i = 0; i < neu.length; i++) {
        if (neu[i].key == k) neu[i] = MapEntry(k, '0');
      }
    }
  }
  return neu;
}

/// Setzt auf der Schema-Seite (Schritt 2) genau die eine Aktivität ein und
/// alle anderen aus. Gibt die Felder zurück, die gesendet werden. Nutzerdaten
/// werden ausgeschaltet. Null, wenn die Aktivität auf der Seite fehlt.
List<MapEntry<String, String>>? schemaAuswahl(List<MapEntry<String, String>> f, {required int cmid}) {
  if (!eingeschlosseneAktivitaeten(f).containsKey(cmid)) return null;
  final neu = [...f];
  void setze(String name, String wert) {
    for (var i = neu.length - 1; i >= 0; i--) {
      if (neu[i].key == name) {
        neu[i] = MapEntry(name, wert);
        return;
      }
    }
    neu.add(MapEntry(name, wert));
  }

  for (final k in letzteWerte(f).keys) {
    final m = _aktivitaetEingeschaltet.firstMatch(k);
    if (m != null) setze(k, int.parse(m.group(1)!) == cmid ? '1' : '0');
    if (_nutzerdatenUserinfo.hasMatch(k)) setze(k, '0');
    if (k.startsWith('setting_root_') && nutzerdatenOptionen.contains(k.substring('setting_root_'.length))) {
      setze(k, '0');
    }
  }
  return neu;
}

// Zustand und Fortschritt

/// Der Stand eines Sicherungsvorgangs. „unklar" heißt: Moodle hat etwas
/// geantwortet, das die App nicht zuordnen kann. Es heißt nicht „fehlgeschlagen".
enum SicherungStand {
  /// Bestellt, Moodle hat noch nicht angefangen.
  anstehend,

  /// Läuft im Hintergrund.
  laufend,

  /// Moodle meldet Ende, und der Downloadlink ist da.
  fertig,

  /// Moodle meldet einen Fehler, oder die heruntergeladene Datei besteht die Prüfung nicht
  /// (Nutzerdaten: gelöscht; sonst bleibt sie liegen und gilt nicht als geprüft).
  fehlgeschlagen,

  /// Die Antwort passt auf kein bekanntes Muster; sicherung_status prüft erneut.
  unklar;

  String get text => switch (this) {
        anstehend => 'anstehend',
        laufend => 'laufend',
        fertig => 'fertig',
        fehlgeschlagen => 'fehlgeschlagen',
        unklar => 'unklar',
      };

  static SicherungStand? aus(String? s) {
    for (final v in values) {
      if (v.name == s) return v;
    }
    return null;
  }
}

/// Frist für den Stillstandshinweis: so lange ohne neuen
/// Fortschrittswert gilt ein laufender Vorgang als möglicherweise hängend. Die
/// Lehrkraft hat 15 Minuten bestätigt. Ungemessen ist, wie lange Moodle für eine
/// Sicherung oder Wiederherstellung braucht; 15 Minuten sind ein Vielfaches des
/// 60-Sekunden-Zeitlimits des Werkzeugs und geben Cron oder einer Ad-hoc-Aufgabe
/// Zeit, weiterzulaufen, bevor die Lehrkraft die Administration bittet zu prüfen.
const Duration stillstandsFrist = Duration(minutes: 15);

/// Gilt ein laufender Vorgang als Stillstand: seit [seit] kein neuer Fortschritt,
/// mindestens [stillstandsFrist] lang. Ohne bekannten Zeitpunkt nie.
bool istStillstand(DateTime jetzt, DateTime? seit) =>
    seit != null && jetzt.difference(seit) >= stillstandsFrist;

/// Muss der Zeitpunkt der letzten Beobachtung neu gesetzt werden: bei geändertem Wert
/// und bei der ersten Beobachtung, auch ohne Fortschrittswert (null, und war schon null).
/// Sonst bliebe [seit] leer und ein Stillstand würde nie erkannt.
bool fortschrittNeuBeobachtet(double? alt, double? neu, DateTime? seit) => neu != alt || seit == null;

/// Der Hinweistext bei Stillstand. Feste Worte und Kennzahlen, keine
/// Moodle-Inhalte. Stillstand ist keine Aussage über Erfolg oder Fehler: Die letzte
/// Abfrage nannte weder Ende noch Fehler (oder die Angaben fehlten), und ob der
/// Vorgang hängt, ist nicht belegt.
String stillstandText({
  required String nummer,
  required String werkzeug,
  required double? fortschritt,
  required Duration seit,
  required String ursachen,
}) {
  final prozent = fortschritt == null ? 'unbekannt' : '${(fortschritt * 100).round()} %';
  return 'Stillstand (Nummer $nummer): Seit ${seit.inMinutes} Minuten kein neuer Fortschritt, '
      'letzte Beobachtung $prozent. Die letzte Abfrage nannte kein Ende und keinen Fehler; ob der Vorgang '
      'hängt, ist nicht belegt. Mögliche Ursachen: $ursachen '
      'Mit $werkzeug später erneut prüfen.';
}

/// Der Fortschrittswert (0 bis 1) des Vorgangs [backupid] aus der Antwort, oder null.
double? fortschrittswert(Object? antwort, String backupid) {
  final p = _eintrag(antwort, backupid)?['progress'];
  return p is num ? p.toDouble() : null;
}

Map? _eintrag(Object? antwort, String backupid) {
  Map? eintrag;
  final kandidaten = antwort is List ? antwort : [antwort];
  for (final x in kandidaten) {
    if (x is Map && '${x['backupid']}' == backupid) eintrag = x;
  }
  return eintrag;
}

/// Liest den Eintrag der Sicherung [backupid] aus der Antwort von
/// core_backup_get_async_backup_progress.
///
/// The answer is a list of entries with backupid, progress (0 to 1) and status.
/// Measured for backups (#594): run at once instead of in the background,
/// status 1000 with progress 0 (Moodle 4.5 and 5.1); waiting for cron, 700 with 0;
/// finished by cron, 1000 with 1 (both 4.5). So status 1000 alone means finished: Moodle
/// moves the progress only in a background task. An error field (error or
/// errorcode) counts as failed. Anything else that neither runs nor ends clearly
/// is unclear.
SicherungStand bewerteFortschritt(Object? antwort, String backupid) {
  final eintrag = _eintrag(antwort, backupid);
  if (eintrag == null) return SicherungStand.unklar;
  if (eintrag['error'] != null || eintrag['errorcode'] != null) return SicherungStand.fehlgeschlagen;
  final p = eintrag['progress'];
  final s = eintrag['status'];
  if (s == 900) return SicherungStand.fehlgeschlagen;
  if (s == 1000) return SicherungStand.fertig;
  if (p is num && p < 1) return SicherungStand.laufend;
  return SicherungStand.unklar;
}

/// Ob Moodle den Vorgang als beendet mit Fehler führt (Status 900, `backup::STATUS_FINISHED_ERR`;
/// ungemessen). Ein Fehlerfeld allein belegt das Ende nicht: Ohne diesen Status kann der
/// Hintergrundauftrag noch laufen oder hängen.
bool fehlerBeendet(Object? antwort, String backupid) {
  final s = _eintrag(antwort, backupid)?['status'];
  return s is num && s == 900;
}

/// Die Art des gemeldeten Fehlers, nur als kurzer Bezeichner (Fehlercode, sonst das Fehlerfeld,
/// wenn es ein solcher ist). Freitext kann Inhalte tragen (E11) und wird nie übernommen.
String fehlerArt(Object? antwort, String backupid) {
  final eintrag = _eintrag(antwort, backupid);
  final bezeichner = RegExp(r'^[A-Za-z0-9_.\-]{1,80}$');
  for (final feld in ['errorcode', 'error']) {
    final w = eintrag?[feld];
    if (w is String && bezeichner.hasMatch(w)) return w;
  }
  return 'nicht benannt';
}

/// Downloadlinks im persönlichen Sicherungsbereich. Bei einer Moodle-Antwort
/// prüft [pfadVon] das ganze href gegen die liefernde Seite. Ohne Auflöser
/// wird nur die Pfadform im HTML ausgewertet, ohne Prüfung der Herkunft.
Iterable<({String pfad, String kontext, String name})> sicherungsDateilinks(
    String html, {String? Function(String href)? pfadVon}) sync* {
  final muster = RegExp(r'''^/pluginfile\.php/(\d+)/user/backup/(?:\d+/)?([^/?#"'\s<>]+)\?forcedownload=1$''');
  for (final link in html_parser.parse(html).querySelectorAll('a[href]')) {
    final href = link.attributes['href']!;
    final pfad = pfadVon == null ? href.replaceFirst(RegExp(r'^https?://[^/?#]+'), '') : pfadVon(href);
    if (pfad == null) continue;
    final m = muster.firstMatch(pfad);
    if (m != null) yield (pfad: pfad, kontext: m.group(1)!, name: m.group(2)!);
  }
}

/// Die Downloadpfade (von /pluginfile.php an, mit Query) der Sicherung
/// [dateiname] auf der Seite /backup/restorefile.php. Gesucht wird genau der
/// eigene Dateiname; andere Sicherungen auf derselben Seite bleiben außen vor.
/// Die App nimmt nur einen Treffer; keiner oder mehrere heißen: nicht raten.
///
/// Warum diese Seite und nicht core_backup_get_async_backup_links_backup: Der
/// Dienst meldet für eine fertige Sicherung `backup_controller_dbops_loading_
/// invalid_controller` (Messung auf der Testinstanz). Die Seite listet dieselbe
/// Datei mit Downloadlink.
///
/// UNGEMESSEN: ob die Seite die Datei immer listet (Rechte, Papierkorb,
/// Abstände); das zeigt die Messung im Testkurs.
List<String> sicherungsLinks(String html, String dateiname, {String? Function(String href)? pfadVon}) => {
  for (final link in sicherungsDateilinks(html, pfadVon: pfadVon))
    if (link.name == dateiname) link.pfad,
}.toList();

/// Der Dateiname im Sicherungsordner: Modul und cmid, Zeitpunkt. Kein Name
/// aus Moodle, kein Kursname, keine Person.
String sicherungsName(String modul, int cmid, DateTime zeit) {
  final modulTeil = modul.replaceAll(RegExp(r'[^a-z0-9_]'), '');
  return '$modulTeil-cm$cmid-${_stempel(zeit)}.mbz';
}

/// The file name of a glossary export (E29): module, cmid and time, like
/// [sicherungsName]. No name from Moodle.
String glossaryExportName(int cmid, DateTime time) => 'glossary-cm$cmid-${_stempel(time)}.xml';

/// Der Dateiname einer Auswahl aus dem Kurs: die Kursnummer und der Zeitpunkt.
/// Kein Kursname, keine Person.
String kursSicherungsName(int kurs, DateTime zeit) => 'kurs-k$kurs-${_stempel(zeit)}.mbz';

String _stempel(DateTime zeit) {
  String zwei(int n) => n.toString().padLeft(2, '0');
  return '${zeit.year}-${zwei(zeit.month)}-${zwei(zeit.day)}_'
      '${zwei(zeit.hour)}${zwei(zeit.minute)}${zwei(zeit.second)}';
}

/// Ein Zielordner im Sicherungsordner. Nur relative Pfade ohne „..", ohne
/// Laufwerk und ohne Sonderzeichen; sonst null.
String? zielOrdnerPruefen(String? ordner) {
  if (ordner == null || ordner.trim().isEmpty) return '';
  final t = ordner.trim().replaceAll('\\', '/');
  if (t.startsWith('/') || t.contains(':') || t.contains('\u0000')) return null;
  final teile = t.split('/').where((s) => s.isNotEmpty).toList();
  if (teile.any((s) => s == '..' || s == '.')) return null;
  if (!teile.every((s) => RegExp(r'^[A-Za-z0-9_ äöüÄÖÜß-]+$').hasMatch(s))) return null;
  return teile.join('/');
}

/// Der Text, den ein Werkzeug bei Zeitlimit zurückgibt. Ist die
/// Nummer schon vergeben, nennt er sie und genau einen Folgeaufruf. Ist sie es
/// nicht, sagt er das, und es gibt keinen Folgeaufruf mit einer Nummer, die es
/// noch nicht gibt. In beiden Fällen ist nichts neu gestartet.
String laufText(String was, String? nummer, String werkzeug) => nummer == null
    ? '$was läuft noch. Die normale Antwortfrist des Werkzeugaufrufs ist erreicht; das ist kein Fehler '
        'und kein Abbruch. Die Nummer steht noch nicht fest; es ist noch nichts gestartet. '
        'Gegebenenfalls die Freigabe in der App beantworten. Den Auftrag nicht erneut senden.'
    : '$was läuft weiter (Nummer $nummer). Die normale Antwortfrist des Werkzeugaufrufs ist erreicht; '
        'das ist kein Fehler und kein Abbruch. Die Arbeit läuft im Hintergrund weiter. '
        'Mit $werkzeug und der Nummer $nummer in Abständen bis zu 30 Minuten weiterfragen. '
        'Den Auftrag nicht erneut senden; echte Fehler oder Stillstandshinweise des Statuswerkzeugs weitergeben.';
