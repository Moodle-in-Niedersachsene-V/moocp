// Die Handler von mod_wiki für das [MoodleDoppel] (Vorbild: board_doppel.dart):
// ein gemeinsames Wiki ohne Gruppen im Testkurs, cmid [wikiCmid]. Die
// Startseite verweist auf die zweite Seite.
import 'dart:convert';

import 'moodle_doppel.dart';

const wikiCmid = 103;
const wikiName = 'ZZ Wiki';
const startseite = 1;
const zweiteSeite = 2;

class WikiDoppel extends MoodleDoppel {
  /// pageid -> Titel und Quelltext, in der Reihenfolge des Anlegens.
  final wikiseiten = <int, ({String titel, String html})>{
    startseite: (titel: 'ZZ Start', html: '<p>ZZ Anfang, weiter bei [[ZZ Zwei]].</p>'),
    zweiteSeite: (titel: 'ZZ Zwei', html: '<p>ZZ alter Inhalt</p>'),
  };
  int _naechste = 3;

  /// Ob Lernende das Wiki sehen.
  bool sichtbar;

  WikiDoppel({super.basispfad, this.sichtbar = true}) {
    seiten['/course/modedit.php'] = (_) => _einstellungen();
    seiten['/mod/wiki/view.php'] = (q) => q['pageid'] == null ? _start() : _ansicht(int.parse(q['pageid']!));
    seiten['/mod/wiki/map.php'] = (_) => '<div id="region-main"><table class="generalbox table">'
        '<thead><tr><th>Seitenliste<a class="btn btn-link p-0" role="button" data-toggle="popover" '
        'data-content="Hilfe" tabindex="0"><i class="icon fa fa-question-circle" title="Hilfe"></i></a></th></tr></thead>'
        '<tbody><tr><td>Z</td></tr>'
        '${[for (final e in wikiseiten.entries) '<tr><td>${_verweis(e.key, e.value.titel)}</td></tr>'].join()}'
        '</tbody></table></div>';
    seiten['/mod/wiki/edit.php'] = (q) => _bearbeiten(int.parse(q['pageid']!));
    seiten['/mod/wiki/create.php'] = (q) => '<form class="mform" method="post" action="$basis/mod/wiki/create.php?action=create&swid=5">'
        '<input type="hidden" name="_qf__mod_wiki_create_form" value="1">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="text" name="pagetitle" value="${q['title']}">'
        '<input type="submit" name="submitbutton" value="Anlegen"></form>';
    formulare['/mod/wiki/create.php'] = SeitenFormular(
        (_, f) => wikiseiten[_naechste++] = (titel: f['pagetitle']!.single, html: ''),
        // Das Ziel steht fest, bevor gespeichert wird.
        ziel: (_) => '/mod/wiki/edit.php?pageid=$_naechste');
    formulare['/mod/wiki/edit.php'] = SeitenFormular(
        (q, f) => aendern(int.parse(q['pageid']!), html: f['newcontent_editor[text]']!.single),
        ziel: (q) => '/mod/wiki/view.php?pageid=${q['pageid']}');
    schreibseiten['/mod/wiki/admin.php'] = SchreibSeite((q) => wikiseiten.remove(int.parse(q['delete']!)));
  }

  // Das Doppel führt das Wiki selbst in der Kursstruktur: Sein
  // Einstellungsformular braucht die Auswahl wikimode, die das allgemeine
  // Formular aus [MoodleDoppel.aktivitaet] nicht hat.
  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode({
          'course': {
            'sectionlist': ['1']
          },
          'section': [
            {'id': 1, 'number': 1, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [wikiCmid]}
          ],
          'cm': [
            {'id': wikiCmid, 'module': 'wiki', 'name': wikiName, 'visible': sichtbar ? 1 : 0, 'sectionid': 1}
          ],
        });
  }

  /// Ändert eine Seite, auch „von Hand" während einer Freigabe.
  void aendern(int id, {String? titel, String? html}) {
    final s = wikiseiten[id];
    if (s == null) return;
    wikiseiten[id] = (titel: titel ?? s.titel, html: html ?? s.html);
  }

  /// Legt eine Seite „von Hand" an.
  void neueSeite(String titel, String html) => wikiseiten[_naechste++] = (titel: titel, html: html);

  String _einstellungen() => '<form class="mform" method="post" action="$basis/course/modedit.php">'
      '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
      '<input type="hidden" name="modulename" value="wiki">'
      '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
      '<input type="text" name="name" value="$wikiName">'
      '<select name="wikimode" disabled><option value="collaborative" selected>ZZ gemeinsam</option></select>'
      '<select name="groupmode"><option value="0" selected>ZZ keine</option></select></form>';

  String _verweis(int id, String titel) => '<a href="$basis/mod/wiki/view.php?pageid=$id">$titel</a>';

  String _start() => '<div id="region-main">${_verweis(startseite, 'ZZ Start')}'
      '<input type="hidden" name="subwikiid" value="5"></div>';

  String _ansicht(int id) {
    final s = wikiseiten[id];
    if (s == null) return '<div id="region-main">ZZ keine Seite</div>';
    final inhalt = s.html.replaceAllMapped(RegExp(r'\[\[(.+?)\]\]'), (m) {
      final ziel = wikiseiten.entries.where((e) => e.value.titel == m[1]).firstOrNull;
      return ziel == null ? '<a class="wiki_newentry" href="#">${m[1]}</a>' : _verweis(ziel.key, m[1]!);
    });
    return '<div id="region-main"><div class="generalbox"><div class="no-overflow">$inhalt</div></div></div>';
  }

  String _bearbeiten(int id) => '<form class="mform" method="post" action="$basis/mod/wiki/edit.php?pageid=$id">'
      '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
      '<input type="hidden" name="version" value="1">'
      '<textarea name="newcontent_editor[text]">${const HtmlEscape().convert(wikiseiten[id]?.html ?? '')}</textarea>'
      '<input type="hidden" name="newcontent_editor[format]" value="1">'
      '<input type="submit" id="save" name="editoption" value="Speichern"></form>';
}
