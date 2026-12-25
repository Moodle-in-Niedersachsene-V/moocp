// Bücher (mod_book): Werkzeuge buch_lesen, buchkapitel_anlegen,
// buchkapitel_loeschen, buchkapitel_verschieben, buch_ordnen,
// buchkapitel_sichtbarkeit_setzen. Ein Kapitel
// ändert das allgemeine aendern (ordner_aendern.dart), denn jedes
// Kapitel hat ein eigenes Bearbeitungsformular (/mod/book/edit.php).
//
// Die Kapitelliste kommt aus dem Inhaltsverzeichnis der Ansichtsseite
// (/mod/book/view.php): Wer verborgene Kapitel sehen darf, findet dort alle,
// verborgene mit der Klasse dimmed_text. Das gerade gezeigte Kapitel ist nicht
// verlinkt; seine id liefert ein zweiter Abruf mit einem anderen Kapitel. Im
// Bearbeitungsmodus trägt jede Zeile zusätzlich Links mit der id. Ebene ist die
// Verschachtelung der Liste, die Nummern davor stehen nur beim Buch mit
// Nummerierung. Die Druckansicht (/mod/book/tool/print/) liefert den Inhalt der
// sichtbaren Kapitel; verborgene lässt sie aus.
//
// Verbergen und Zeigen (/mod/book/show.php) schaltet nur um: Es wird erst
// gelesen und nur bei Abweichung gesendet. Ein Hauptkapitel gibt allen seinen
// Unterkapiteln denselben Zustand, und unter einem verborgenen Hauptkapitel
// hält Moodle jedes Unterkapitel verborgen (book_preload_chapters) -- auch
// eines, das dorthin verschoben oder dort angelegt wird. Welche Unterkapitel
// vorher einzeln verborgen waren, weiß danach nur noch die App, wenn sie das
// Hauptkapitel selbst verborgen hat (MoodleZugang.unterkapitelVorherVerborgen).
//
// Umsortieren (/mod/book/move.php, ein Schritt hoch oder runter), gemessen:
//   Hauptkapitel  bewegt sich als BLOCK mit seinen Unterkapiteln und springt
//                 über den ganzen Nachbarblock. Die Hierarchie bleibt.
//   Unterkapitel  bewegt sich um EINE Position und wechselt dabei
//                 stillschweigend den Elternteil. An erster Stelle macht
//                 Moodle ein Hauptkapitel daraus -- ohne Rückfrage.
// Deshalb ordnet buch_ordnen nur Hauptkapitel, und buchkapitel_verschieben
// bricht ab, bevor ein Unterkapitel den Elternteil oder die Ebene wechselt,
// es sei denn, das ist ausdrücklich gewollt. Die Rückleseprobe prüft
// Reihenfolge UND Hierarchie: Die Reihenfolge kann stimmen, während die
// Hierarchie zerfallen ist.
//
// Löschen (/mod/book/delete.php) braucht confirm=1: Ohne antwortet Moodle
// mit einer Umleitung auf die Buchseite und löscht nichts. Ein Hauptkapitel
// nimmt seine Unterkapitel mit.
//
// Fehlt einem Konto das Recht auf verborgene Kapitel, wäre die Liste kürzer als
// das Buch und jede Position falsch. Alle schreibenden Werkzeuge belegen deshalb
// vor dem Schreiben und bei der Rückleseprobe an den Formularen, dass die Liste
// vollständig ist (buchVollstaendigeKapitel), und brechen sonst ab.
//
// Die schreibenden Werkzeuge laufen durch den Schreibvorgang
// (schreiben.dart); die Sperre nach unklarem Ausgang (E37) gilt je Buch. Von
// den beiden Aufrufen per Link (delete.php, move.php) belegt nur HTTP 403 eine
// Ablehnung. Eine Fehlermeldung in einer Seite mit HTTP 200 belegt nichts; den
// Ausgang klärt dann die Rückleseprobe. Jeder andere HTTP-Fehler ist unklar.

export 'buch/lesen.dart';
export 'buch/anlegen.dart';
export 'buch/umordnen.dart';
export 'buch/ordnen.dart';
