// Positivliste, Bereich Fortschrittsliste (E3).
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

final List<Erlaubt> fortschrittslisteRegeln = List.unmodifiable([
  Erlaubt(
    'GET',
    r'^/mod/checklist/edit\.php$',
    'Fortschrittsliste: die Einträge',
    parameter: (q) => q.length == 1 && istZahl(q['id']),
    lesend: true,
  ),
  Erlaubt(
    'POST',
    r'^/mod/checklist/edit\.php$',
    'Fortschrittsliste: Eintrag anlegen oder ändern',
    parameter: (q) => q.isEmpty,
    formular: (f) {
      final k = f.map((e) => e.key).toSet();
      final mitDatum = k.contains('editdates');
      final datumOk = !mitDatum
          ? !k.any(
              const {
                'duetime[day]',
                'duetime[month]',
                'duetime[year]',
                'duetimedisable',
              }.contains,
            )
          : (wertIn(f, 'editdates') == '1' ||
                wertIn(f, 'editdates') == 'on') &&
              ((k.contains('duetimedisable') &&
                      wertIn(f, 'duetimedisable') == '1' &&
                      !k.contains('duetime[day]') &&
                      !k.contains('duetime[month]') &&
                      !k.contains('duetime[year]')) ||
                  (!k.contains('duetimedisable') &&
                      istZahl(wertIn(f, 'duetime[day]')) &&
                      istZahl(wertIn(f, 'duetime[month]')) &&
                      istZahl(wertIn(f, 'duetime[year]'))));
      return istZahl(wertIn(f, 'id')) &&
          istGesetzt(wertIn(f, 'sesskey')) &&
          datumOk &&
          (!k.contains('openlinkinnewwindow') ||
              wertIn(f, 'openlinkinnewwindow') == '1') &&
          (k.containsAll({
                    'action',
                    'indent',
                    'displaytext',
                    'linkurl',
                    'additem',
                  }) &&
                  wertIn(f, 'action') == 'additem' ||
              k.containsAll({
                    'itemid',
                    'displaytext',
                    'linkurl',
                    'updateitem',
                  }) &&
                  !k.contains('action')) &&
          k.every(
            const {
              'id',
              'sesskey',
              'action',
              'indent',
              'displaytext',
              'linkurl',
              'openlinkinnewwindow',
              'additem',
              'itemid',
              'updateitem',
              'editdates',
              'duetime[day]',
              'duetime[month]',
              'duetime[year]',
              'duetimedisable',
            }.contains,
          );
    },
  ),
  Erlaubt(
    'POST',
    r'^/mod/checklist/edit\.php$',
    'Fortschrittsliste: übernommene Einträge aus- oder einblenden',
    parameter: (q) => q.isEmpty,
    formular: (f) {
      final eintraege = f.where((e) => e.key.startsWith('items['));
      return istZahl(wertIn(f, 'id')) &&
          istGesetzt(wertIn(f, 'sesskey')) &&
          wertIn(f, 'showhideitems') == '1' &&
          eintraege.isNotEmpty &&
          eintraege.every(
            (e) =>
                RegExp(r'^items\[\d+\]$').hasMatch(e.key) &&
                e.value == e.key.substring(6, e.key.length - 1),
          ) &&
          f.every(
            (e) =>
                e.key.startsWith('items[') ||
                const {'id', 'sesskey', 'showhideitems'}.contains(e.key),
          );
    },
  ),
  Erlaubt(
    'GET',
    r'^/mod/checklist/edit\.php$',
    'Fortschrittsliste: Eintrag bearbeiten, löschen, verschieben, einrücken, Art',
    parameter: (q) =>
        (q.length == 4 &&
            istZahl(q['id']) &&
            istZahl(q['itemid']) &&
            istGesetzt(q['sesskey']) &&
            const {
              'deleteitem',
              'moveitemup',
              'moveitemdown',
              'indentitem',
              'unindentitem',
              'makerequired',
              'makeoptional',
              'makeheading',
            }.contains(q['action'])) ||
        (q['action'] == 'edititem' &&
            istZahl(q['id']) &&
            istZahl(q['itemid']) &&
            istGesetzt(q['sesskey']) &&
            nurSchluessel(
              q,
              const {'id', 'itemid', 'sesskey', 'action', 'editdates'},
            ) &&
            (!q.containsKey('editdates') ||
                q['editdates'] == 'on' ||
                q['editdates'] == '1')),
  ),
]);
