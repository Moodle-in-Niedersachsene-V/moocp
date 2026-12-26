// Handlers of mod_feedback for the [MoodleDoppel]: the list of questions
// (edit.php), the form of a question (edit_item.php), deleting, page breaks,
// the reorder service and the overview with the number of submissions
// (view.php). Built after the source of Moodle 5.1, not measured. The double
// has no page that shows answers.
import 'dart:convert';
import 'dart:io';

import 'moodle_doppel.dart';

const feedbackCmid = 301;
const feedbackName = 'ZZ Feedback';

const _list = '/mod/feedback/edit.php';
const _item = '/mod/feedback/edit_item.php';
const _overview = '/mod/feedback/view.php';

/// An item as Moodle stores it: typ and the values of its form.
class ZzItem {
  ZzItem(this.id, this.typ, [Map<String, String> fields = const {}]) : fields = {...fields};
  final int id;
  final String typ;
  Map<String, String> fields;
}

class FeedbackDoppel extends MoodleDoppel {
  FeedbackDoppel({super.basispfad}) {
    aktivitaet(feedbackCmid, 'feedback', feedbackName);
    seiten[_list] = (_) => _questions();
    seiten[_item] = _form;
    seiten[_overview] = (_) => overviewOverride ?? _view();
    formulare[_item] = SeitenFormular(_save, ziel: (_) => '$_list?id=$feedbackCmid');
    formulare[_list] = SeitenFormular((_, f) => _delete(int.parse(f['deleteitem']!.single)),
        ziel: (_) => '$_list?id=$feedbackCmid');
    schreibdienste['mod_feedback_questions_reorder'] = (a) {
      final order = '${a['itemorder']}'.split(',').map(int.parse).toList();
      items.sort((x, y) => order.indexOf(x.id).compareTo(order.indexOf(y.id)));
      return true;
    };
    items.addAll([
      ZzItem(1, 'multichoice', {
        'name': 'ZZ Wie war es?', 'label': 'f1', 'required': '1', 'subtype': 'r', 'horizontal': '0',
        'hidenoselect': '1', 'ignoreempty': '0', 'values': 'Gut\nSchlecht',
      }),
      ZzItem(2, 'textarea', {'name': 'ZZ Was fehlt?', 'label': '', 'required': '0', 'itemwidth': '30', 'itemheight': '5'}),
      ZzItem(3, 'label', {'name': 'label', 'label': '', 'required': '0', 'presentation_editor[text]': '<p>ZZ Hinweis</p>'}),
    ]);
  }

  final items = <ZzItem>[];

  /// Submitted feedbacks. Only the overview shows their number.
  int completed = 0;

  /// The group menu of the overview, if any.
  String groupMenu = '';
  String? overviewOverride;

  /// Moodle puts new items here instead of where the form says.
  int? newItemsAt;

  /// Runs after every deletion (for instance: meanwhile somebody submits).
  void Function()? afterDelete;

  /// The fields of every saved item form.
  final sent = <Map<String, String>>[];

  int _next = 100;

  ZzItem item(int id) => items.firstWhere((i) => i.id == id);

  static String _esc(String s) => const HtmlEscape().convert(s);
  static String _attr(String s) => const HtmlEscape(HtmlEscapeMode.attribute).convert(s);

  /// Like action_menu export: the links of an item inside a data attribute.
  String _menu(ZzItem i) => jsonEncode({
        'secondary': {
          'items': [
            if (!const {'pagebreak', 'captcha'}.contains(i.typ)) {'url': '$basis$_item?id=${i.id}'},
            {'url': '$basis$_list?id=$feedbackCmid&deleteitem=${i.id}&sesskey=${MoodleDoppel.sesskey}'},
          ]
        }
      });

  String _questions() {
    final rows = [
      for (final i in items)
        '<div id="fitem_feedback_item_${i.id}" class="row fitem feedback_itemlist">'
            '<div class="col-form-label"><span data-item-actions-menu="${_attr(_menu(i))}">'
            '${_esc(i.fields['name'] ?? '')}'
            '${(i.fields['dependitem'] ?? '0') == '0' ? '' : '<span class="feedback_depend"> (x-&gt;y)</span>'}'
            '</span></div>'
            '${i.typ == 'pagebreak' ? '<hr class="feedback_pagebreak" id="feedback_item_${i.id}">' : ''}</div>',
    ].join();
    return '<form id="feedback_edit_form" class="mform"><input type="hidden" name="id" value="$feedbackCmid">'
        '<div data-region="questions-sortable-list">$rows</div></form>';
  }

  String _view() => '<div class="groupselector-wrapper">$groupMenu</div>'
      '<div class="feedback_info"><span class="feedback_info">Ausgefüllte Feedbacks: </span>'
      '<span class="feedback_info_value">$completed</span></div>'
      '<div class="feedback_info"><span class="feedback_info">Fragen: </span>'
      '<span class="feedback_info_value">${items.where((i) => !const {'label', 'pagebreak'}.contains(i.typ)).length}</span></div>';

  String _form(Map<String, String> q) {
    final ZzItem? old = q['id'] == null ? null : item(int.parse(q['id']!));
    final typ = old?.typ ?? q['typ']!;
    // Moodle shows a notice instead of a form for an existing captcha.
    if (typ == 'captcha') return '<div class="alert">Für reCAPTCHA gibt es keine Einstellungen.</div>';
    final v = old?.fields ?? const <String, String>{};
    String w(String n, [String d = '']) => v[n] ?? d;
    String hidden(String n, String value) => '<input type="hidden" name="$n" value="${_attr(value)}">';
    String text(String n, [String d = '']) => '<input type="text" name="$n" value="${_attr(w(n, d))}">';
    String area(String n) => '<textarea name="$n">${_esc(w(n))}</textarea>';
    String select(String n, Map<String, String> options, String d) => '<select name="$n">${[
          for (final o in options.entries)
            '<option value="${o.key}"${o.key == w(n, d) ? ' selected' : ''}>${o.value}</option>'
        ].join()}</select>';
    Map<String, String> range(int a, int b) => {for (var i = a; i <= b; i++) '$i': '$i'};
    const yesNo = {'0': 'Nein', '1': 'Ja'};
    String required() => '${hidden('required', '0')}<input type="checkbox" name="required" value="1"'
        '${w('required') == '1' ? ' checked' : ''}>';
    final own = switch (typ) {
      'multichoice' => '${required()}${text('name')}${text('label')}'
          '${select('subtype', const {'r': 'Eine', 'c': 'Mehrere', 'd': 'Liste'}, 'r')}'
          '${select('horizontal', const {'0': 'Senkrecht', '1': 'Waagerecht'}, '0')}'
          '${select('hidenoselect', yesNo, '0')}${select('ignoreempty', yesNo, '0')}${area('values')}',
      'multichoicerated' => '${required()}${text('name')}${text('label')}'
          '${select('subtype', const {'r': 'Eine', 'd': 'Liste'}, 'r')}'
          '${select('horizontal', const {'0': 'Senkrecht', '1': 'Waagerecht'}, '0')}'
          '${select('hidenoselect', yesNo, '0')}${select('ignoreempty', yesNo, '0')}${area('values')}',
      'numeric' => '${required()}${text('name')}${text('label')}${text('rangefrom', '-')}${text('rangeto', '-')}',
      'textfield' => '${required()}${text('name')}${text('label')}'
          '${select('itemsize', range(5, 255), '30')}${text('itemmaxlength', '255')}',
      'textarea' => '${required()}${text('name')}${text('label')}'
          '${select('itemwidth', range(5, 80), '30')}${select('itemheight', range(5, 40), '5')}',
      'info' => '${hidden('required', '0')}${text('name')}${text('label')}'
          '${select('presentation', const {'2': 'Kurs', '3': 'Kursbereich'}, '2')}',
      'label' => '${hidden('required', '0')}${hidden('name', 'label')}${hidden('label', '')}'
          '<textarea name="presentation_editor[text]">${_esc(w('presentation_editor[text]'))}</textarea>'
          '${hidden('presentation_editor[format]', '1')}${hidden('presentation_editor[itemid]', '555')}',
      _ => '',
    };
    final count = items.length;
    final position = old == null ? count + 1 : items.indexOf(old) + 1;
    return '<form class="mform" method="post" action="edit_item.php">'
        '${hidden('sesskey', MoodleDoppel.sesskey)}'
        '${hidden('_qf__feedback_${typ}_form', '1')}$own'
        '${hidden('dependitem', w('dependitem', '0'))}${hidden('dependvalue', w('dependvalue'))}'
        '<select name="position">${[
          for (var p = 1; p <= (old == null ? count + 1 : count); p++)
            '<option value="$p"${p == position ? ' selected' : ''}>$p</option>'
        ].join()}</select>'
        '${hidden('cmid', '$feedbackCmid')}${hidden('id', old == null ? '' : '${old.id}')}'
        '${hidden('feedback', '7')}${hidden('template', '0')}${hidden('typ', typ)}'
        '${hidden('hasvalue', '0')}${hidden('options', '')}'
        '${old == null ? '${hidden('clone_item', '0')}<input type="submit" name="save_item" value="Speichern">' : '<input type="submit" name="update_item" value="Aktualisieren"><input type="submit" name="clone_item" value="Als neu">'}'
        '<input type="submit" name="cancel" value="Abbrechen"></form>';
  }

  void _save(Map<String, String> query, Map<String, List<String>> f) {
    final flat = {for (final e in f.entries) e.key: e.value.last};
    sent.add(flat);
    final typ = flat['typ']!;
    if (typ == 'pagebreak') {
      // feedback_create_pagebreak: not behind a page break, not as first item.
      if (items.isNotEmpty && items.last.typ != 'pagebreak') items.add(ZzItem(_next++, 'pagebreak'));
      return;
    }
    const meta = {
      'sesskey', 'position', 'cmid', 'id', 'feedback', 'template', 'typ', 'hasvalue', 'options',
      'clone_item', 'save_item', 'update_item',
    };
    final fields = {
      for (final e in flat.entries)
        if (!meta.contains(e.key) && !e.key.startsWith('_qf__') && !e.key.endsWith('[itemid]') && !e.key.endsWith('[format]'))
          e.key: e.value,
    };
    // get_data() of the item forms fills what the browser left out.
    if (typ == 'multichoice' || typ == 'multichoicerated') {
      fields.putIfAbsent('horizontal', () => '0');
      fields.putIfAbsent('hidenoselect', () => '1');
      fields.putIfAbsent('ignoreempty', () => '0');
      fields['values'] = fields['values']!.replaceAll('\r', '').trim();
    }
    final position = int.parse(flat['position']!);
    final id = int.tryParse(flat['id'] ?? '');
    final ZzItem target;
    if (id == null) {
      target = ZzItem(_next++, typ, fields);
    } else {
      target = item(id)..fields = fields;
      items.remove(target);
    }
    items.insert(((id == null ? newItemsAt : null) ?? position - 1).clamp(0, items.length), target);
  }

  void _delete(int id) {
    items.removeWhere((i) => i.id == id);
    for (final i in items) {
      if (i.fields['dependitem'] == '$id') i.fields.addAll({'dependitem': '0', 'dependvalue': ''});
    }
    afterDelete?.call();
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async => false;
}
