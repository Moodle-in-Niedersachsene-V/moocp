// Positivliste, Bereich Wiederherstellen (E3, E29).
import '../browserliste.dart' show istZahl;
import '../sicherung_regeln.dart';
import '../wiederherstellung_regeln.dart';
import 'erlaubt.dart';

final List<Erlaubt> wiederherstellungRegeln = List.unmodifiable([
  Erlaubt(
    'GET',
    r'^/backup/restorefile\.php$',
    'Sicherung: Seite Wiederherstellen (Downloadlink suchen)',
    parameter: (q) =>
        nurSchluessel(q, {'contextid'}) && istZahl(q['contextid']),
  ),
  // Nur diese Felder: Marke, Sitzung, Draft-Itemid und ggf. der Absendeknopf und die Kurs-ID.
  // Jedes andere Feld lehnt die Regel ab (UNGEMESSEN: Feldnamen).
  Erlaubt(
    'POST',
    r'^/backup/restorefile\.php$',
    'Wiederherstellen: Datei hochladen (Formular)',
    parameter: (q) =>
        nurSchluessel(q, {'contextid'}) &&
        (q['contextid'] == null || istZahl(q['contextid'])),
    formular: (f) =>
        f.every(
          (e) => const {
            'contextid',
            'sesskey',
            '_qf__course_restore_form',
            'backupfile',
            'submitbutton',
          }.contains(e.key),
        ) &&
        hatMarke(f, RegExp(r'^_qf__course_restore_form$')) &&
        istGesetzt(wertIn(f, 'sesskey')) &&
        istZahl(wertIn(f, 'backupfile')) &&
        (wertIn(f, 'contextid') == null || istZahl(wertIn(f, 'contextid'))),
  ),
  Erlaubt(
    'GET',
    r'^/backup/restore\.php$',
    'Wiederherstellen: Seite des Assistenten',
    parameter: (q) =>
        nurSchluessel(q, {'contextid', 'filename'}) &&
        istZahl(q['contextid']) &&
        RegExp(r'^[A-Za-z0-9_.-]{1,200}$').hasMatch(q['filename'] ?? ''),
  ),
  // Weiterleitung nach dem Hochladen (UNGEMESSEN): Moodle nennt die Datei über ihren Dateiablagen-Hash.
  Erlaubt(
    'GET',
    r'^/backup/restore\.php$',
    'Wiederherstellen: Weiterleitung nach dem Hochladen (UNGEMESSEN)',
    parameter: (q) =>
        nurSchluessel(q, {
          'contextid',
          'pathnamehash',
          'component',
          'filearea',
        }) &&
        istZahl(q['contextid']) &&
        RegExp(r'^[a-f0-9]{40}$').hasMatch(q['pathnamehash'] ?? '') &&
        RegExp(r'^[a-z_]{1,50}$').hasMatch(q['component'] ?? 'backup') &&
        RegExp(r'^[a-z_]{1,50}$').hasMatch(q['filearea'] ?? 'draft'),
  ),
  // Sicherungsdetails (gemessen auf der Testinstanz): das Weiter-Formular trägt nur diese Felder und stage=2.
  Erlaubt(
    'POST',
    r'^/backup/restore\.php$',
    'Wiederherstellen: Sicherungsdetails bestätigen',
    parameter: (q) => nurSchluessel(q, {'contextid', 'filename'}),
    formular: (f) =>
        f.every(
          (e) => const {
            'contextid',
            'filepath',
            'filename',
            'stage',
            'sesskey',
          }.contains(e.key),
        ) &&
        wertIn(f, 'stage') == '2' &&
        istGesetzt(wertIn(f, 'sesskey')),
  ),
  // Zielwahl je Zielweg (E9): jeder Weg hat eine eigene, enge Schlüsselmenge.
  // Der Wert target ist der gemessene Moodle-Wert des Weges; ein anderer wird abgelehnt.
  // Kein _qf__-Feld auf dieser Seite (gemessen). Die Felder search (Kurssuche) und
  // catsearch (Kategoriesuche) gehören je nur zu den Wegen, die sie brauchen.
  for (final ziel in Zielweg.values)
    Erlaubt(
      'POST',
      r'^/backup/restore\.php$',
      'Wiederherstellen: Ziel „${ziel.nennung}" (Formular mit stage=2 oder 4)',
      parameter: (q) => nurSchluessel(q, {'contextid', 'filename'}),
      formular: (f) {
        final erlaubt = {
          'contextid',
          'filepath',
          'filename',
          'stage',
          'sesskey',
          'target',
          'targetid',
          if (ziel == Zielweg.neuerKurs) 'catsearch',
          if (ziel == Zielweg.anderKursVerschmelzen ||
              ziel == Zielweg.anderKursErsetzen)
            'search',
        };
        return const {'2', '4'}.contains(wertIn(f, 'stage')) &&
            wertIn(f, 'target') == '${ziel.moodle}' &&
            istZahl(wertIn(f, 'targetid')) &&
            istGesetzt(wertIn(f, 'sesskey')) &&
            f.every((e) => erlaubt.contains(e.key));
      },
    ),
  // Einstellungen, Schema und Prüfung: ohne Nutzerdaten, mit dem Schalter „restore".
  for (final (schritt, form) in const [
    ('4', 'settings'),
    ('8', 'schema'),
    ('16', 'review'),
  ])
    Erlaubt(
      'POST',
      r'^/backup/restore\.php$',
      'Wiederherstellen: Schritt $schritt ($form)',
      parameter: (q) => nurSchluessel(q, {'contextid', 'filename'}),
      formular: (f) =>
          wertIn(f, 'stage') == schritt &&
          hatMarke(f, RegExp('^_qf__restore_${form}_form\$')) &&
          wertIn(f, 'restore') != null &&
          istGesetzt(wertIn(f, 'sesskey')) &&
          ohneNutzerdaten(f),
    ),
  // Rollenzuordnung nach dem Prüfen (gemessen auf einer Produktivinstanz): Moodle hält
  // an und wartet auf „Weiter". Nur die Felder dieser Seite; Moodle kann
  // technische Zuordnungskennungen statt reiner Rollennummern verwenden.
  // Die Werte bleiben auf kurze Kennungen begrenzt, Nutzerdaten ausgeschlossen.
  Erlaubt(
    'POST',
    r'^/backup/restore\.php$',
    'Wiederherstellen: Rollenzuordnung bestätigen',
    parameter: (q) => nurSchluessel(q, {'contextid', 'filename'}),
    formular: (f) =>
        istZahl(wertIn(f, 'stage')) &&
        RegExp(r'^[A-Za-z0-9_.-]{1,40}$').hasMatch(wertIn(f, 'substage') ?? '') &&
        RegExp(r'^[0-9a-f]{32}$').hasMatch(wertIn(f, 'restore') ?? '') &&
        istGesetzt(wertIn(f, 'sesskey')) &&
        f.any((e) => e.key.startsWith('mapping')) &&
        f.every(
          (e) => switch (e.key) {
            'stage' || 'contextid' => istZahl(e.value),
            'substage' || 'restore' || 'sesskey' => true,
            'context' || 'q' || 'pageurl' => true,
            final k when RegExp(r'^mapping\d+$').hasMatch(k) =>
              RegExp(r'^[A-Za-z0-9_.-]{1,60}$').hasMatch(e.value),
            _ => false,
          },
        ) &&
        ohneNutzerdaten(f),
  ),
]);
