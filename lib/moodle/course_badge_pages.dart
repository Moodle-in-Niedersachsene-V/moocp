// The pages of course badges (#584), parsed without requests. Checked in the
// Moodle source (badges/, MOODLE_501_STABLE); not measured on an instance with
// issued badges.
//
// Only named fields are read. The settings form also holds the issuer
// (issuername, issuerurl, issuercontact) and the pages link to recipients with
// their number: none of that is read, and the number of recipients only ever
// becomes "issued: yes or no".

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// One badge as the overview of a course shows it.
typedef BadgeRow = ({int id, String name, String status, bool inactive, String criteria, bool? awarded});

/// One page of the badge overview of a course; [lastPage] is the highest page
/// number its pagination names (0 without pagination).
typedef BadgeOverview = ({List<BadgeRow> rows, int lastPage});

/// The settings of a badge that leave the app.
typedef BadgeSettings = ({String name, String version, String description, String caption, String language, String expiry});

/// The message of a badge.
typedef BadgeMessage = ({String subject, String body, String notification, bool attachment});

/// One criterion as the criteria page shows it.
typedef BadgeCriterion = ({String title, String details});

/// Why Moodle refused a badge page, or null.
String? badgeAccessProblem(int status, String html) {
  final doc = html_parser.parse(html);
  final error = doc.querySelector('[data-rel="fatalerror"], .errorbox, .errormessage') != null;
  if (status == 200 && !error) return null;
  final codes = {
    for (final a in doc.querySelectorAll('a[href*="/error/"]'))
      Uri.tryParse(a.attributes['href'] ?? '')?.pathSegments.lastOrNull,
  };
  const adminOnly = 'Einschalten kann das nur die Administration der Instanz; die App ändert das nicht.';
  if (codes.contains('coursebadgesdisabled')) return 'Badges für Kurse sind auf dieser Instanz abgeschaltet. $adminOnly';
  if (codes.contains('badgesdisabled')) return 'Badges sind auf dieser Instanz abgeschaltet. $adminOnly';
  if (codes.contains('nopermissions')) return 'Dem in moocp angemeldeten Konto fehlt das Recht dazu.';
  return 'Moodle zeigt die Seite nicht${status == 200 ? '' : ' (HTTP $status)'}: Badges sind abgeschaltet, '
      'oder dem in moocp angemeldeten Konto fehlt das Recht.';
}

String _oneLine(String? s) => (s ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// The text of [node] with line breaks for blocks and list items, without
/// help icons, forms and text for screen readers only.
String _blockText(dom.Node node) {
  final out = StringBuffer();
  void walk(dom.Node n) {
    if (n is dom.Text) {
      out.write(n.text.replaceAll(RegExp(r'\s+'), ' '));
      return;
    }
    if (n is! dom.Element) return;
    if (const {'script', 'style', 'select', 'button', 'form'}.contains(n.localName) ||
        n.classes.any(const {'visually-hidden', 'sr-only', 'btn'}.contains)) {
      return;
    }
    final block = const {'p', 'div', 'ul', 'ol', 'li', 'br', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6'}.contains(n.localName);
    if (block) out.write('\n');
    if (n.localName == 'li') out.write('- ');
    n.nodes.forEach(walk);
    if (block) out.write('\n');
  }

  walk(node);
  return out.toString().split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty && l != '-').join('\n');
}

/// The query of a link to [script], or null.
Map<String, String>? _linkTo(dom.Element a, String script) {
  final u = Uri.tryParse(a.attributes['href'] ?? '');
  return u != null && u.path.endsWith(script) ? u.queryParameters : null;
}

/// Parses a page of the badge overview of [course]. Throws [FormatException]
/// if it is not the report, or if the account does not see the status and
/// recipients columns (no right to manage badges).
BadgeOverview parseBadgeOverview(String html, {required int course}) {
  final doc = html_parser.parse(html);
  final rows = <BadgeRow>[];
  for (final tr in doc.querySelectorAll('tr')) {
    final cells = [for (final c in tr.children) if (c.localName == 'td' || c.localName == 'th') c];
    for (var i = 0; i < cells.length; i++) {
      final link = cells[i]
          .querySelectorAll('a[href]')
          .where((a) => _linkTo(a, '/badges/overview.php') != null)
          .firstOrNull;
      if (link == null) continue;
      final id = int.tryParse(_linkTo(link, '/badges/overview.php')?['id'] ?? '');
      if (id == null || id < 1) break;
      // Name, status, criteria, recipients, issued to me.
      if (cells.length - i < 5) {
        throw const FormatException('Die Liste zeigt weder Status noch Verleihungen. Dem in moocp angemeldeten '
            'Konto fehlt das Recht, die Badges dieses Kurses zu verwalten.');
      }
      final recipients = int.tryParse(_oneLine(cells[i + 3].text));
      rows.add((
        id: id,
        name: _oneLine(link.text),
        status: _oneLine(cells[i + 1].text),
        inactive: tr.classes.contains('text-muted'),
        criteria: _blockText(cells[i + 2]),
        awarded: recipients == null ? null : recipients > 0,
      ));
      break;
    }
  }
  if (rows.isEmpty && doc.querySelector('[data-region="core_reportbuilder/report"], .reportbuilder-report') == null) {
    throw const FormatException('Die Seite ist keine Badge-Liste.');
  }
  var lastPage = 0;
  for (final a in doc.querySelectorAll('a[href]')) {
    final q = _linkTo(a, '/badges/index.php');
    if (q == null || q['type'] != '2' || q['id'] != '$course') continue;
    final page = int.tryParse(q['page'] ?? '');
    if (page != null && page > lastPage) lastPage = page;
  }
  return (rows: rows, lastPage: lastPage);
}

/// The control [name] of a form, but never a hidden one.
dom.Element? _control(dom.Document doc, String name) => doc
    .querySelectorAll('input[name="$name"], textarea[name="$name"], select[name="$name"]')
    .where((e) => e.attributes['type'] != 'hidden')
    .firstOrNull;

/// The shown value of a field: of its control, or the text of its row if Moodle
/// freezes the form (active or locked badge). Null without either.
String? _field(dom.Document doc, String name) {
  final e = _control(doc, name);
  if (e == null) {
    final frozen = doc.querySelector('#fitem_id_$name .felement');
    return frozen == null ? null : _blockText(frozen);
  }
  return switch (e.localName) {
    'select' => _oneLine(e.querySelectorAll('option').where((o) => o.attributes.containsKey('selected')).firstOrNull?.text),
    'textarea' => e.text.trim(),
    _ => (e.attributes['value'] ?? '').trim(),
  };
}

String _expiry(dom.Document doc) {
  final radios = doc.querySelectorAll('input[name="expiry"][type="radio"]');
  if (radios.isEmpty) {
    final group = doc.querySelector('#fgroup_id_expirydategr, #fitem_id_expirydategr');
    final text = _oneLine(group?.querySelector('.felement')?.text ?? group?.text);
    if (text.isEmpty) return 'nicht lesbar';
    // Frozen radios show as "(x)" and "( )".
    final chosen = RegExp(r'\(x\)\s*(.*?)(?=\( \)|$)').firstMatch(text)?.group(1);
    return 'wie Moodle es anzeigt: ${_oneLine(chosen ?? text)}';
  }
  final kind = radios.where((r) => r.attributes.containsKey('checked')).firstOrNull?.attributes['value'];
  String part(String n) => _field(doc, 'expiredate[$n]') ?? '';
  return switch (kind) {
    '0' => 'läuft nie ab',
    '1' => 'fest bis ${part('day')} ${part('month')} ${part('year')}'
            '${part('hour').isEmpty ? '' : ', ${part('hour')}:${part('minute').padLeft(2, '0')}'}',
    '2' => 'läuft ab ${_field(doc, 'expireperiod[number]') ?? '?'} ${_field(doc, 'expireperiod[timeunit]') ?? ''} '
        'nach der Verleihung',
    _ => 'nicht lesbar',
  };
}

/// Parses `edit.php?id=…&action=badge`. The issuer fields are never looked at.
BadgeSettings parseBadgeSettings(String html) {
  final doc = html_parser.parse(html);
  final name = _field(doc, 'name');
  final description = _field(doc, 'description');
  if (name == null || description == null) throw const FormatException('Das Formular des Badges fehlt.');
  return (
    name: name,
    version: _field(doc, 'version') ?? '',
    description: description,
    caption: _field(doc, 'imagecaption') ?? '',
    language: _field(doc, 'language') ?? '',
    expiry: _expiry(doc),
  );
}

/// Parses `edit.php?id=…&action=message`.
BadgeMessage parseBadgeMessage(String html) {
  final doc = html_parser.parse(html);
  final subject = _field(doc, 'messagesubject');
  if (subject == null) throw const FormatException('Das Formular der Benachrichtigung fehlt.');
  final body = doc.querySelector('textarea[name="message_editor[text]"]')?.text ?? '';
  return (
    subject: subject,
    body: badgeMessagePlain(body),
    notification: _field(doc, 'notification') ?? '',
    attachment: doc.querySelector('input[name="attachment"][type="checkbox"][checked]') != null,
  );
}

/// Parses `criteria.php?id=…`: one box per criterion, headed by an h3.
List<BadgeCriterion> parseBadgeCriteria(String html) {
  final criteria = <BadgeCriterion>[];
  for (final h3 in html_parser.parse(html).querySelectorAll('h3')) {
    final box = h3.parent;
    if (box == null || !box.classes.contains('generalbox')) continue;
    final title = _blockText(h3.clone(true)..querySelectorAll('a').forEach((a) => a.remove()));
    final rest = box.clone(true)
      ..querySelectorAll('h3, .criteria-header, a.btn').forEach((e) => e.remove());
    criteria.add((title: _oneLine(title), details: _blockText(rest)));
  }
  return criteria;
}

/// The types of the criteria of a badge, from the links that remove them. The
/// links are only there while the badge can be changed and do not depend on the
/// language.
Set<int> storedCriterionTypes(String html) => {
      for (final a in html_parser.parse(html).querySelectorAll('a[href]'))
        if (_linkTo(a, '/badges/criteria_action.php') case final q? when q['delete'] != null)
          ?int.tryParse(q['type'] ?? ''),
    };

/// Whether all (true) or any of the criteria have to be met. Moodle only offers
/// the choice with at least two criteria of a badge that can be changed; null
/// without it.
bool? overallAggregation(String html) {
  final value = html_parser
      .parse(html)
      .querySelector('select[name="update"]')
      ?.querySelectorAll('option')
      .where((o) => o.attributes.containsKey('selected'))
      .firstOrNull
      ?.attributes['value'];
  return switch (value) { '1' => true, '2' => false, _ => null };
}

/// The visible text of a message, as [parseBadgeMessage] gives it.
String badgeMessagePlain(String html) => _blockText(html_parser.parse(html).body!);

/// The expiry fields of the editable badge form, for the read-back (#585).
typedef BadgeExpiryFields = ({String kind, String day, String month, String year, String number, String unit});

/// Null if the form is frozen or not the badge form.
BadgeExpiryFields? parseBadgeExpiryFields(String html) {
  final doc = html_parser.parse(html);
  final radios = doc.querySelectorAll('input[name="expiry"][type="radio"]');
  final kind = radios.where((r) => r.attributes.containsKey('checked')).firstOrNull?.attributes['value'];
  if (kind == null) return null;
  String value(String name) {
    final e = _control(doc, name);
    if (e == null) return '';
    if (e.localName != 'select') return (e.attributes['value'] ?? '').trim();
    return e.querySelectorAll('option').where((o) => o.attributes.containsKey('selected')).firstOrNull?.attributes['value'] ??
        '';
  }

  return (
    kind: kind,
    day: value('expiredate[day]'),
    month: value('expiredate[month]'),
    year: value('expiredate[year]'),
    number: value('expireperiod[number]'),
    unit: value('expireperiod[timeunit]'),
  );
}
