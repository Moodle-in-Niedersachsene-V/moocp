// Positivliste, Bereich Fragen und Fragensammlungen (E3, E9). STACK steht in stack.dart.
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

/// Fragennummern, durch Komma getrennt, wie delete.php sie nimmt.
bool _fragenListe(String? s) =>
    s != null && RegExp(r'^\d+(,\d+)*$').hasMatch(s);

/// Die Rückfrage von delete.php: die Auswahl als `q<id>=1`, `deleteselected=1`.
/// Dazu returnurl, genau die Fragenübersicht der Sammlung: Ohne sie bricht
/// die Rückfrage in Moodle 5.1 mit einem PHP-Fehler ab (gemessen
/// 30.09.2026, „out_as_local_url() on int"). Aufgerufen wird sie nie -- sie
/// ist nur das Ziel der Umleitung nach dem Löschen, und der folgt die App
/// nicht.
bool _loeschRueckfrage(Map<String, String> q) {
  final auswahl = RegExp(r'^q\d+$');
  return q.keys.every(
        (k) =>
            const {
              'cmid',
              'deleteselected',
              'deleteall',
              'returnurl',
            }.contains(k) ||
            auswahl.hasMatch(k),
      ) &&
      istZahl(q['cmid']) &&
      q['returnurl'] == '/question/edit.php?cmid=${q['cmid']}' &&
      q['deleteselected'] == '1' &&
      const {'0', '1'}.contains(q['deleteall'] ?? '1') &&
      q.keys.any(auswahl.hasMatch) &&
      q.entries
          .where((e) => auswahl.hasMatch(e.key))
          .every((e) => e.value == '1');
}

/// Die Bestätigung von delete.php: nur diese Felder, confirm ist der
/// md5-Wert der Auswahl, den Moodle selbst in die Rückfrage schreibt.
bool _loeschBestaetigung(Map<String, String> w) =>
    w.keys.every(
      const {
        'cmid',
        'courseid',
        'deleteselected',
        'deleteall',
        'confirm',
        'sesskey',
        'returnurl',
      }.contains,
    ) &&
    _fragenListe(w['deleteselected']) &&
    RegExp(r'^[0-9a-f]{32}$').hasMatch(w['confirm'] ?? '') &&
    istGesetzt(w['sesskey']) &&
    (w['cmid'] == null || istZahl(w['cmid'])) &&
    (w['courseid'] == null || istZahl(w['courseid'])) &&
    const {'0', '1'}.contains(w['deleteall'] ?? '1');

final List<Erlaubt> fragenRegeln = List.unmodifiable([
  // Fragen und Tests: nie die Fragenübersicht (question/edit.php) -- sie
  // zeigt „Erstellt von" mit Klarnamen.
  Erlaubt(
    'GET',
    r'^/question/banks\.php$',
    'Fragensammlungen eines Kurses',
    parameter: (q) => q.length == 1 && istZahl(q['courseid']),
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/question/bank/importquestions/import\.php$',
    'Kategorien, Importformular',
    parameter: (q) => q.length == 1 && istZahl(q['cmid']),
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/question/bank/exportquestions/export\.php$',
    'Exportformular',
    parameter: (q) => q.length == 1 && istZahl(q['cmid']),
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/question/bank/exporttoxml/exportone\.php$',
    'eine Frage als XML',
    parameter: (q) =>
        q.length == 3 &&
        istZahl(q['id']) &&
        istZahl(q['cmid']) &&
        istGesetzt(q['sesskey']),
  ),
  Erlaubt(
    'GET',
    r'^/question/bank/editquestion/question\.php$',
    'Bearbeitungsformular einer Frage',
    parameter: (q) =>
        nurSchluessel(q, {
          'cmid',
          'id',
          'qtype',
          'category',
          'courseid',
          'returnurl',
        }) &&
        istZahl(q['cmid']),
    lesend: true,
  ),
  Erlaubt(
    'POST',
    r'^/question/bank/exportquestions/export\.php$',
    'Fragen exportieren',
    parameter: (q) => nurSchluessel(q, {'cmid'}),
    formular: (f) =>
        hatMarke(f, RegExp(r'^_qf__.*export.*form$')) &&
        wertIn(f, 'format') == 'xml',
  ),
  Erlaubt(
    'POST',
    r'^/question/bank/importquestions/import\.php$',
    'Fragen importieren (Moodle-XML)',
    parameter: (q) => nurSchluessel(q, {'cmid'}),
    formular: (f) =>
        hatMarke(f, RegExp(r'^_qf__.*import.*form$')) &&
        wertIn(f, 'format') == 'xml',
  ),
  // Speichern erzeugt eine neue Version -- nie mit makecopy, das legte
  // eine zweite Frage an.
  Erlaubt(
    'POST',
    r'^/question/bank/editquestion/question\.php$',
    'Frage speichern (neue Version)',
    parameter: (q) => nurSchluessel(q, {'cmid', 'id', 'courseid'}),
    formular: (f) =>
        istZahl(wertIn(f, 'id')) &&
        f.any(
          (e) => RegExp(r'^_qf__qtype_[a-z]+_edit_form$').hasMatch(e.key),
        ) &&
        (wertIn(f, 'makecopy') ?? '0') == '0',
  ),
  // Vorschau einer Frage (Rundlaufprobe, rundlaufprobe.dart): lädt sie ohne
  // Moodle-Fehler? Der erste Aufruf legt einen Vorschauversuch an und leitet
  // mit previewid um (wie beim Bildschirmfoto, browserliste.dart); die Seite
  // zeigt die Frage, keine Personendaten.
  Erlaubt(
    'GET',
    r'^/question/bank/previewquestion/preview\.php$',
    'Vorschau einer Frage (Rundlaufprobe)',
    parameter: (q) =>
        nurSchluessel(q, {'id', 'cmid', 'courseid', 'previewid', 'restartversion'}) &&
        istZahl(q['id']) &&
        istZahl(q['cmid']) &&
        q.values.every(istZahl),
  ),
  // Neue Version aus XML (fragen_version_importieren, fragen_version.dart):
  // die Seite des Plugins qbank_importasversion. Einziger Aufrufer; die
  // Seiten zum Verlauf einer Frage und die Fragenübersicht bleiben ungelesen,
  // sie zeigen Namen (A1). Aufbau der Seite: Quelltext des Plugins, import.php.
  // Ob es die Seite auf der Instanz gibt, zeigt der Aufruf selbst (404 oder
  // Fehlerseite statt Formular, fragen_version.dart).
  Erlaubt(
    'GET',
    r'^/question/bank/importasversion/import\.php$',
    'Plugin „Frage als neue Version importieren": Formular',
    parameter: (q) =>
        nurSchluessel(q, {'id', 'cmid', 'courseid', 'returnurl'}) && istZahl(q['id']) && istZahl(q['cmid']),
  ),
  // Nie force (ließe Warnungen des Plugins durch) und nie die Schaltfläche
  // „Schlagwörter zusammenführen": Es soll genau das in Moodle stehen, was
  // die Datei sagt, und die Rundlaufprobe prüft es.
  Erlaubt(
    'POST',
    r'^/question/bank/importasversion/import\.php$',
    'Plugin „Frage als neue Version importieren": Datei absenden',
    // Moodle-Formulare senden an die Adresse ohne Query; id und cmid stehen
    // als versteckte Felder im Formular.
    parameter: (q) => nurSchluessel(q, {'id', 'cmid', 'courseid', 'returnurl'}),
    formular: (f) =>
        istZahl(wertIn(f, 'cmid')) &&
        hatMarke(f, RegExp(r'^_qf__qbank_importasversion_form_import_form$')) &&
        istZahl(wertIn(f, 'newfile')) &&
        istZahl(wertIn(f, 'id')) &&
        const {'0', ''}.contains(wertIn(f, 'force') ?? '0') &&
        wertIn(f, 'mergetagsbutton') == null &&
        istGesetzt(wertIn(f, 'sesskey')),
  ),
  // Leere Fragenkategorie löschen (fragen_kategorie.dart, kategorieLoeschen):
  // Moodle löscht und leitet um; enthält die Kategorie Fragen, zeigt es das
  // Formular zum Umziehen, das die App nie absendet.
  Erlaubt(
    'GET',
    r'^/question/bank/managecategories/category\.php$',
    'Fragenkategorie löschen: leere Kategorie',
    parameter: (q) =>
        q.length == 3 &&
        istZahl(q['cmid']) &&
        istNummer(q['delete']) &&
        istGesetzt(q['sesskey']),
  ),
  // Fragen löschen (fragen.dart, fragenLoeschen). Ohne confirm zeigt
  // delete.php nur die Rückfrage und ändert nichts; bestätigt wird mit
  // deren Formular, so wie Moodle es ausgibt -- je nach Moodle als
  // Formular oder als Link, darum beide Wege, mit denselben Feldern.
  // Die Auswahl nimmt die Rückfrage wie das Formular der Sammlung als
  // q<id>=1 (gemessen 30.09.2026, Moodle 5.1: eine Liste in
  // deleteselected allein wählt nichts aus, Moodle leitet nur zurück).
  Erlaubt(
    'GET',
    r'^/question/bank/deletequestion/delete\.php$',
    'Fragen löschen: Rückfrage oder Bestätigung',
    parameter: (q) => _loeschRueckfrage(q) || _loeschBestaetigung(q),
  ),
  Erlaubt(
    'POST',
    r'^/question/bank/deletequestion/delete\.php$',
    'Fragen löschen: Bestätigung',
    parameter: (q) => q.isEmpty,
    formular: (f) => _loeschBestaetigung({for (final e in f) e.key: e.value}),
  ),
]);
