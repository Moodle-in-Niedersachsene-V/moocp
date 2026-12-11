// Die Handler von mod_board und mod_kanban für das [MoodleDoppel]; zugleich
// das Vorbild für das Doppel eines weiteren Werkzeugs. Je eine Aktivität im
// Testkurs: Board cmid [boardCmid], Kanban-Board cmid [kanbanCmid].
import 'dart:convert';

import 'moodle_doppel.dart';

const boardCmid = 101;
const boardName = 'ZZ Board';

class BoardDoppel extends MoodleDoppel {
  /// Spalten in ihrer Reihenfolge; Notizen tragen ihre userid.
  final spalten = <({int id, String name, bool gesperrt, List<Map<String, Object?>> notizen})>[
    (id: 1, name: 'ZZ Offen', gesperrt: false, notizen: [notiz(11, MoodleDoppel.eigeneId, 'ZZ Eigene')]),
    (id: 2, name: 'ZZ Fertig', gesperrt: false, notizen: []),
  ];
  int _naechste = 100;

  static Map<String, Object?> notiz(int id, int userid, String titel, [String inhalt = 'ZZ Inhalt']) =>
      {'id': id, 'userid': userid, 'heading': titel, 'content': inhalt};

  BoardDoppel({super.basispfad}) {
    aktivitaet(boardCmid, 'board', boardName);
    seiten['/mod/board/view.php'] =
        (_) => '<script>require(["mod_board/main"], function(m) { m.initialize("7", 0, 0); });</script>';
    lesedienste['mod_board_get_board'] = (_) => [
          for (final s in spalten)
            {
              'id': s.id,
              'name': s.name,
              'locked': s.gesperrt,
              // Wie mod_board: Der Dienst liefert den Inhalt formatiert, nicht wie gespeichert.
              'notes': [
                for (final n in s.notizen) {...n, 'content': '<p>${const HtmlEscape().convert('${n['content']}')}</p>'}
              ],
            }
        ];
    schreibdienste['mod_board_delete_column'] = (a) {
      spalten.removeWhere((s) => s.id == a['id']);
      return null;
    };
    schreibdienste['mod_board_move_column'] = (a) {
      final s = spalten.removeAt(_stelle(a['id']));
      spalten.insert(a['sortorder'] as int, s);
      return null;
    };
    schreibdienste['mod_board_lock_column'] = (a) {
      aendern(a['id'], gesperrt: a['status'] as bool);
      return null;
    };
    schreibdienste['mod_board_delete_note'] = (a) {
      for (final s in spalten) {
        s.notizen.removeWhere((n) => n['id'] == a['id']);
      }
      return null;
    };
    ajaxFormulare['/mod/board/column_create_ajax.php'] = AjaxFormular(
        (_) => {'name': ''}, (_, w) => spalten.add((id: _naechste++, name: w['name']!, gesperrt: false, notizen: [])));
    ajaxFormulare['/mod/board/column_update_ajax.php'] =
        AjaxFormular((_) => {'name': ''}, (q, w) => aendern(int.parse(q['id']!), name: w['name']));
    ajaxFormulare['/mod/board/note_create_ajax.php'] = AjaxFormular(
        (_) => {'heading': '', 'content': '', 'mediatype': '0'},
        (q, w) => spalten[_stelle(int.parse(q['columnid']!))]
            .notizen
            .add(notiz(_naechste++, MoodleDoppel.eigeneId, w['heading']!, w['content']!)));
    // Wie mod_board: Das Bearbeiten-Formular kommt mit dem Gespeicherten vorbefüllt.
    ajaxFormulare['/mod/board/note_update_ajax.php'] = AjaxFormular((q) {
      final n = gespeichert(q['id']);
      return {
        'heading': '${n['heading']}',
        'content': '${n['content']}',
        'mediatype': '${n['type'] ?? 0}',
        'linkurl': '${n['url'] ?? ''}',
      };
    }, (q, w) {
      gespeichert(q['id'])
        ..['heading'] = w['heading']
        ..['content'] = w['content']
        ..['type'] = int.parse(w['mediatype']!)
        ..['url'] = w['linkurl'];
    });
  }

  /// Die Notiz, wie sie gespeichert ist, also unformatiert.
  Map<String, Object?> gespeichert(Object? id) =>
      spalten.expand((s) => s.notizen).firstWhere((n) => '${n['id']}' == '$id');

  int _stelle(Object? id) => spalten.indexWhere((s) => s.id == id);

  /// Ändert eine Spalte, auch „von Hand" während einer Freigabe.
  void aendern(Object? id, {String? name, bool? gesperrt}) {
    final i = _stelle(id);
    final s = spalten[i];
    spalten[i] = (id: s.id, name: name ?? s.name, gesperrt: gesperrt ?? s.gesperrt, notizen: s.notizen);
  }
}

const kanbanCmid = 102;
const kanbanName = 'ZZ Kanban';

class KanbanDoppel extends MoodleDoppel {
  /// Spalten in ihrer Reihenfolge; `karten` ebenso.
  final spalten = <({int id, String titel, List<({int id, String titel, String beschreibung})> karten})>[
    (id: 1, titel: 'ZZ Offen', karten: [(id: 11, titel: 'ZZ Eins', beschreibung: ''), (id: 12, titel: 'ZZ Zwei', beschreibung: '')]),
    (id: 2, titel: 'ZZ Fertig', karten: []),
  ];
  int _naechste = 100;

  KanbanDoppel({super.basispfad}) {
    aktivitaet(kanbanCmid, 'kanban', kanbanName);
    seiten['/mod/kanban/view.php'] = (_) => '<div class="mod_kanban_render_container" data-id="9"></div>';
    lesedienste['mod_kanban_get_kanban_content_init'] = (_) => {
          'board': {'sequence': spalten.map((s) => s.id).join(',')},
          'columns': [
            for (final s in spalten) {'id': s.id, 'title': s.titel, 'sequence': s.karten.map((k) => k.id).join(',')}
          ],
          'cards': [
            for (final s in spalten)
              for (final k in s.karten)
                {'id': k.id, 'title': k.titel, 'kanban_column': s.id, 'description': k.beschreibung}
          ],
        };
    schreibdienste['mod_kanban_add_column'] = (a) {
      final d = a['data'] as Map;
      final id = _naechste++;
      spalten.insert(_hinter(spalten.map((s) => s.id), d['aftercol']), (id: id, titel: '', karten: []));
      return _update('columns', id);
    };
    _aktion('delete_column', (d) => spalten.removeWhere((s) => s.id == d['columnid']));
    _aktion('move_column', (d) {
      final s = spalten.removeAt(spalten.indexWhere((s) => s.id == d['columnid']));
      spalten.insert(_hinter(spalten.map((s) => s.id), d['aftercol']), s);
    });
    schreibdienste['mod_kanban_add_card'] = (a) {
      final d = a['data'] as Map;
      final id = _naechste++;
      _legen((id: id, titel: '', beschreibung: ''), d['columnid'], d['aftercard']);
      return _update('cards', id, vorher: {'name': 'columns', 'action': 'put', 'fields': {'id': d['columnid']}});
    };
    _aktion('delete_card', (d) => _nehmen(d['cardid']));
    _aktion('move_card', (d) => _legen(_nehmen(d['cardid']), d['columnid'], d['aftercard']));
    dynamischeFormulare[r'mod_kanban\form\edit_column_form'] = DynamischesFormular(
        (p) => {'id': p['id']!, 'title': ''}, (w) => spalteBenennen(int.parse(w['id']!), w['title']!));
    dynamischeFormulare[r'mod_kanban\form\edit_card_form'] = DynamischesFormular((p) {
      final k = karte(int.parse(p['id']!));
      return {'id': p['id']!, 'title': k.titel, 'description_editor[text]': k.beschreibung};
    }, (w) => karteAendern(int.parse(w['id']!), titel: w['title'], beschreibung: w['description_editor[text]']));
  }

  Map<String, Object?> _update(String was, int id, {Map<String, Object?>? vorher}) => {
    'success': true,
    'update': jsonEncode([
      ?vorher,
      {'name': was, 'action': 'put', 'fields': {'id': id}},
    ]),
  };

  void _aktion(String name, void Function(Map data) tun) => schreibdienste['mod_kanban_$name'] = (a) {
        tun(a['data'] as Map);
        return null;
      };

  /// Die Stelle hinter [id] in [ids]; 0 (an den Anfang) bei unbekannter.
  int _hinter(Iterable<int> ids, Object? id) => ids.toList().indexOf((id as int?) ?? 0) + 1;

  ({int id, String titel, String beschreibung}) karte(int id) =>
      spalten.expand((s) => s.karten).firstWhere((k) => k.id == id);

  ({int id, String titel, String beschreibung}) _nehmen(Object? id) {
    final k = karte(id as int);
    for (final s in spalten) {
      s.karten.removeWhere((x) => x.id == id);
    }
    return k;
  }

  void _legen(({int id, String titel, String beschreibung}) k, Object? spalte, Object? hinter) {
    final karten = spalten.firstWhere((s) => s.id == spalte).karten;
    karten.insert(_hinter(karten.map((x) => x.id), hinter), k);
  }

  void spalteBenennen(int id, String titel) {
    final i = spalten.indexWhere((s) => s.id == id);
    spalten[i] = (id: id, titel: titel, karten: spalten[i].karten);
  }

  /// Ändert eine Karte, auch „von Hand" während einer Freigabe.
  void karteAendern(int id, {String? titel, String? beschreibung}) {
    for (final s in spalten) {
      final i = s.karten.indexWhere((k) => k.id == id);
      if (i >= 0) {
        final k = s.karten[i];
        s.karten[i] = (id: id, titel: titel ?? k.titel, beschreibung: beschreibung ?? k.beschreibung);
      }
    }
  }
}
