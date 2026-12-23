// The badge pages of a course for [MoodleDoppel], built like badges/index.php
// (core_badges system report), edit.php and criteria.php (MOODLE_501_STABLE).
// Not measured on an instance.
//
// The pages carry bait that must never leave the app: numbers of recipients,
// links to recipients and to an issued badge, and the issuer fields.
import 'dart:convert';

import 'moodle_doppel.dart';

/// Data on the pages that no answer and no log line may contain.
const bait = [
  '4711', // recipients in the overview
  '4712', // recipients in the badge navigation
  'ZZ Issuer Person',
  'issuer@example.org',
  'https://issuer.example',
  'abc4713hash',
  'recipients.php',
];

class DoubleBadge {
  DoubleBadge(
    this.id,
    this.name, {
    this.description = 'Fixed description',
    this.status = 'Nicht verfügbar',
    this.inactive = true,
    this.awarded = false,
    this.criteria = 'Alle abschließen: <ul><li><b>"Test - ZZ LK"</b></li></ul>',
    this.frozen = false,
    this.expiry = '1',
  });
  final int id;
  String name;
  String description;
  String status;
  bool inactive;
  bool awarded;
  String criteria;

  /// Active or locked: Moodle renders the settings form as text.
  bool frozen;

  /// The checked radio of the editable form: 0 never, 1 fixed date, 2 relative.
  String expiry;
}

class CourseBadgeDouble extends MoodleDoppel {
  CourseBadgeDouble({super.basispfad}) {
    seiten['/badges/index.php'] = (q) => _overview(int.tryParse(q['page'] ?? '') ?? 0);
    seiten['/badges/edit.php'] = (q) => q['action'] == 'message' ? _message(_badge(q['id'])) : _settings(_badge(q['id']));
    seiten['/badges/criteria.php'] = (q) => _criteria(_badge(q['id']));
  }

  final badges = <DoubleBadge>[];

  /// Badges a page of the overview shows.
  int perPage = 30;

  /// Instead of the overview: a Moodle error page with this errorcode.
  String? errorCode;
  int errorStatus = 404;

  /// The account does not manage badges: no status and recipients columns.
  bool viewerOnly = false;

  DoubleBadge _badge(String? id) => badges.firstWhere((b) => '${b.id}' == id);

  static const _escape = HtmlEscape();

  String _overview(int page) {
    if (errorCode case final code?) {
      throw SeitenFehler(
          errorStatus,
          '<div class="box errorbox alert alert-danger" data-rel="fatalerror"><p class="errormessage">ZZ Fehler</p>'
          '<p><a href="https://docs.moodle.org/501/en/error/$code">Mehr Informationen</a></p></div>');
    }
    final pages = (badges.length + perPage - 1) ~/ perPage;
    final shown = badges.skip(page * perPage).take(perPage);
    final url = '$basis/badges';
    return '<div id="region-main"><div data-region="core_reportbuilder/report">'
        '<table class="reportbuilder-table"><tbody>'
        '${[
          for (final b in shown)
            viewerOnly
                ? '<tr><td><img src="$url/x.png" alt=""> <a href="$url/overview.php?id=${b.id}">${_escape.convert(b.name)}</a></td>'
                    '<td>${b.criteria}</td><td></td></tr>'
                : '<tr class="${b.inactive ? 'text-muted' : ''}">'
                    '<td><img src="$basis/pluginfile.php/55/badges/badgeimage/${b.id}/f2" alt=""> '
                    '<a href="$url/overview.php?id=${b.id}">${_escape.convert(b.name)}</a></td>'
                    '<td>${b.status}</td><td>${b.criteria}</td>'
                    '<td><a href="$url/recipients.php?id=${b.id}">${b.awarded ? '4711' : '0'}</a></td>'
                    '<td>${b.awarded ? '<a href="$url/badge.php?hash=abc4713hash">✓</a>' : ''}</td>'
                    '<td><a href="$url/edit.php?id=${b.id}&amp;action=badge">Bearbeiten</a>'
                    '<a href="$url/index.php?delete=${b.id}&amp;type=2&amp;id=12">Löschen</a></td></tr>',
        ].join()}'
        '</tbody></table>'
        '${pages > 1 ? [for (var p = 0; p < pages; p++) '<a href="$url/index.php?type=2&amp;id=12&amp;page=$p">${p + 1}</a>'].join() : ''}'
        '</div></div>';
  }

  String _row(String name, String inner, {String type = 'text'}) =>
      '<div id="fitem_id_$name" class="row fitem"><label class="col-form-label">$name</label>'
      '<div class="felement" data-fieldtype="$type">$inner</div></div>';

  /// The tertiary navigation of one badge, with the number of recipients.
  String _navigation(DoubleBadge b) =>
      '<select><option value="$basis/badges/recipients.php?id=${b.id}">Empfänger/innen (4712)</option></select>';

  String _settings(DoubleBadge b) {
    String text(String name, String value) => b.frozen
        ? _row(name, '<div class="form-control-static">${_escape.convert(value)}</div>', type: 'static')
        : _row(name, '<input type="text" name="$name" value="${_escape.convert(value)}">');
    final expiry = b.frozen
        ? '<div id="fgroup_id_expirydategr" class="row fitem"><div class="felement" data-fieldtype="group">'
            '(x) Nie: Dieser Badge läuft nie ab. ( ) Fester Zeitpunkt ( ) Relativ</div></div>'
        : '${[
                for (final v in ['0', '1', '2'])
                  '<input type="radio" name="expiry" value="$v"${v == b.expiry ? ' checked="checked"' : ''}>',
              ].join()}'
            '<input type="text" name="expireperiod[number]" value="30">'
            '<select name="expireperiod[timeunit]"><option value="86400" selected="selected">Tage</option></select>'
            '<select name="expiredate[day]"><option value="3" selected="selected">3</option></select>'
            '<select name="expiredate[month]"><option value="7" selected="selected">Juli</option></select>'
            '<select name="expiredate[year]"><option value="2027" selected="selected">2027</option></select>';
    return '<div id="region-main">${_navigation(b)}<form>'
        '<input type="hidden" name="id" value="${b.id}">'
        '${text('name', b.name)}'
        '${text('version', '1.0')}'
        '${b.frozen ? text('description', b.description) : _row('description', '<textarea name="description">${_escape.convert(b.description)}</textarea>')}'
        '${text('imagecaption', 'Ein Stern')}'
        '${text('issuername', 'ZZ Issuer Person')}'
        '${text('issuercontact', 'issuer@example.org')}'
        '<input type="hidden" name="issuerurl" value="https://issuer.example">'
        '$expiry</form></div>';
  }

  String _message(DoubleBadge b) => '<div id="region-main">${_navigation(b)}<form>'
      '${_row('messagesubject', '<input type="text" name="messagesubject" value="Glückwunsch">')}'
      '<textarea name="message_editor[text]">&lt;p&gt;Du hast den Badge %badgename%.&lt;/p&gt;</textarea>'
      '<input type="checkbox" name="attachment" value="1">'
      '<select name="notification"><option value="0">Nie</option>'
      '<option value="1" selected="selected">Bei jeder Verleihung</option></select>'
      '</form></div>';

  String _criteria(DoubleBadge b) => '<div id="region-main">${_navigation(b)}'
      '<div class="box generalbox statusbox inactive">Dieser Badge ist nicht verfügbar.</div>'
      '${b.criteria.isEmpty ? '<div class="box">Noch keine Kriterien</div>' : '<div class="box generalbox">'
          '<div class="box criteria-header"><a href="$basis/badges/criteria_action.php?badgeid=${b.id}&amp;delete=1">x</a></div>'
          '<h3>Aktivitätsabschluss <a class="btn btn-link" role="button"><span class="sr-only">Hilfe</span></a></h3>'
          '<div class="box clearfix">Folgende Aktivität ist abzuschließen:</div>'
          '<div class="box clearfix"><ul><li><b>"Test - ZZ LK"</b></li></ul></div></div>'}'
      '</div>';
}
