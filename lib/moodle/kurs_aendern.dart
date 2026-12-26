// Die Kursstruktur ändern: Werkzeuge abschnitt_anlegen, sichtbarkeit_setzen,
// verschieben, duplizieren und loeschen -- für Aktivitäten, Abschnitte und
// Unterabschnitte.
//
// Alles läuft über dieselbe Schnittstelle, mit der Moodle die Kursseite im
// Bearbeitungsmodus ändert (core_courseformat_update_course), mit den
// Aktionen aus MoodleZugang.kursAktionen. Eigenheiten, gemessen in den
// Browser-Skills an der Zielinstanz:
//   - Verschieben heißt „cm_move", nicht „cm_moveafter" -- letzteres fehlt in
//     manchen Kursformaten (im Kachelformat). cm_move kann beides: anderer
//     Abschnitt (targetsectionid) und Position (targetcmid = das Element,
//     VOR das eingefügt wird; ohne Angabe ans Ende).
//   - Bei einem Unterabschnitt nie cm_hide auf die Kopf-Aktivität: Moodle
//     führt es aus, meldet aber „Dieser Abschnitt existiert nicht"; ein
//     zweiter Versuch schaltet zurück. section_hide auf seinen Abschnitt
//     schaltet Abschnitt und Kopf gemeinsam.
//   - cm_delete auf einen Unterabschnitts-Kopf kann den Abschnitt als Waise
//     samt Inhalt stehen lassen; dann braucht es section_delete dazu.
//   - section_delete löscht den Abschnitt sofort, die Aktivitäten darin erst
//     im Hintergrund (course_delete_section mit async). Die Abschnitte von
//     Unterabschnitten darin stehen deshalb noch etwa eine Minute als leere
//     Abschnitte in der Kursstruktur, dann sind sie weg (gemessen im
//     Testkurs). Nachlöschen wäre überflüssig und kostete eine Freigabe.
//   - Kursformate sind Plugins; fehlt eine Aktion, antwortet Moodle mit
//     „Invalid course state action".
//
// Vorsicht, weil die App in jedem Kurs arbeiten darf, den die Lehrkraft
// bearbeiten darf: Jede Änderung nennt ihr Ziel mit Nummer UND Namen (passt
// der Name nicht, bricht sie ab, bevor gefragt wird), zeigt in der Freigabe
// Kursname und Inhalt, und prüft danach die Kursstruktur.

export 'kurs_aendern/sichtbarkeit.dart';
export 'kurs_aendern/verschieben.dart';
export 'kurs_aendern/duplizieren.dart';
export 'kurs_aendern/loeschen_und_anlegen.dart';

export 'kurs.dart' show einrueckungMax, einrueckungPruefen, kursAktion;
