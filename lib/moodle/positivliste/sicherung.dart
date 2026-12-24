// Positivliste, Bereich Sicherungen (E3, E29).
import '../browserliste.dart' show istZahl;
import '../sicherung_regeln.dart';
import 'erlaubt.dart';

final List<Erlaubt> sicherungRegeln = List.unmodifiable([
  // Sicherung einer Aktivität (sicherung.dart). Nur die gemessenen Schritte
  // der Assistenten; Nutzerdaten bleiben aus (sicherung_regeln.dart).
  Erlaubt(
    'GET',
    r'^/backup/backup\.php$',
    'Sicherung: Einstiegsseite einer Aktivität',
    parameter: (q) =>
        nurSchluessel(q, {'id', 'cm'}) &&
        istZahl(q['id']) &&
        (q['cm'] == null || istZahl(q['cm'])),
  ),
  // Dateimanager des persönlichen Sicherungsbereichs (sicherung_loeschen,
  // sicherung_loeschen.dart). Nur dieser Bereich (component=user, filearea=backup),
  // und die Rücksprungadresse ist die Seite Wiederherstellen desselben Kontexts.
  // Das Speichern schreibt den GANZEN Bereich neu; die Regel kann den Stand nicht
  // vergleichen, das tut der Aufrufer vor und nach dem Speichern. Dass `contextid` der
  // eigene Benutzerkontext ist, prüft die Regel nicht (nur eine Zahl): Der Aufrufer liest sie
  // von der eigenen Seite Wiederherstellen, und Moodles Rechteprüfung bleibt maßgeblich.
  Erlaubt(
    'GET',
    r'^/backup/backupfilesedit\.php$',
    'Sicherungsbereich: Dateimanager öffnen',
    parameter: (q) =>
        nurSchluessel(q, {'currentcontext', 'contextid', 'filearea', 'component', 'returnurl'}) &&
        istZahl(q['currentcontext']) &&
        istZahl(q['contextid']) &&
        q['filearea'] == 'backup' &&
        q['component'] == 'user' &&
        q['returnurl'] == '/backup/restorefile.php?contextid=${q['currentcontext']}',
  ),
  Erlaubt(
    'POST',
    r'^/backup/backupfilesedit\.php$',
    'Sicherungsbereich: Dateimanager speichern',
    // Gemessen (Spike, Moodle 4.5): Das Formular sendet ohne Query (moodleform schneidet
    // sie von der Adresse ab); Kontext, Bereich und Rücksprung stehen nur in den Feldern.
    // Mit Query gelten dieselben Werte wie beim Öffnen.
    parameter: (q) =>
        q.isEmpty ||
        (nurSchluessel(q, {'currentcontext', 'contextid', 'filearea', 'component', 'returnurl'}) &&
            istZahl(q['currentcontext']) &&
            istZahl(q['contextid']) &&
            q['filearea'] == 'backup' &&
            q['component'] == 'user'),
    formular: (f) =>
        f.every(
          (e) => const {
            'sesskey',
            '_qf__backup_files_edit_form',
            'files_filemanager',
            'contextid',
            'currentcontext',
            'filearea',
            'component',
            'returnurl',
            'submitbutton',
          }.contains(e.key),
        ) &&
        istGesetzt(wertIn(f, 'sesskey')) &&
        istZahl(wertIn(f, 'files_filemanager')) &&
        wertIn(f, 'filearea') == 'backup' &&
        wertIn(f, 'component') == 'user' &&
        istZahl(wertIn(f, 'contextid')) &&
        istZahl(wertIn(f, 'currentcontext')) &&
        wertIn(f, 'returnurl') == '/backup/restorefile.php?contextid=${wertIn(f, 'currentcontext')}',
  ),
  Erlaubt(
    'GET',
    r'^/pluginfile\.php/\d+/user/backup/(?:\d+/)?[^/?#]+\.mbz$',
    'Sicherungsdatei',
    parameter: (q) => q.length == 1 && q['forcedownload'] == '1',
  ),
  // Sicherung: die Schritte 1, 2 und 4 des Assistenten, nur ohne
  // Nutzerdaten. Schritt 4 startet die Sicherung (sicherung.dart).
  Erlaubt(
    'POST',
    r'^/backup/backup\.php$',
    'Sicherung: Schritte 1, 2 und 4 (ohne Nutzerdaten)',
    parameter: (q) => q.isEmpty,
    formular: (f) {
      final schritt = wertIn(f, 'stage');
      return const {'1', '2', '4'}.contains(schritt) &&
          (hatMarke(
            f,
            RegExp(r'^_qf__backup_(initial|schema|confirmation)_form$'),
          )) &&
          istGesetzt(wertIn(f, 'sesskey')) &&
          // Anders als bei der Wiederherstellung reicht „fehlt = aus" hier nicht:
          // hat setting_root_users einen Wert, muss es 0 sein, und keine
          // Nutzerdaten-Option darf an sein (nutzerdatenPflichtFehler). Fehlt das
          // Feld, ist das das Konto ohne Nutzerdaten-Recht; das Archiv prüft dann.
          nutzerdatenPflichtFehler(f) == null &&
          ohneNutzerdaten(f);
    },
  ),
]);
