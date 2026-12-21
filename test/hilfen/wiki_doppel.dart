// Die Handler von mod_wiki für das [MoodleDoppel] (Vorbild: board_doppel.dart):
// ein gemeinsames Wiki ohne Gruppen im Testkurs, cmid [wikiCmid]. Die
// Startseite verweist auf die zweite Seite.
import 'dart:convert';
import 'dart:io';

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

  /// Die Dateiablage des Wikis (mod_wiki/attachments/swid): eine für alle
  /// Seiten. Name -> Bytes.
  final dateien = <String, List<int>>{};

  /// Der Entwurfsbereich des Bearbeitungsformulars: beim Abruf eine Kopie der
  /// Ablage; beim Speichern wird er die Ablage.
  Map<String, List<int>> _entwurf = {};

  /// Namen, die jemand hochgeladen hat (in der Reihenfolge).
  final hochgeladen = <String>[];

  /// Tags, die die Ansicht wegläßt (Moodle entfernt, was der Filter nicht kennt).
  final ansichtOhne = <String>{};

  /// Simuliert eine von Moodle veränderte Zieladresse.
  bool fremdlinkUmbiegen = false;

  /// Ob Lernende das Wiki sehen.
  bool sichtbar;

  /// Wiki mit festem Format (Format festlegen = ja): Schon der GET auf
  /// `create.php?action=new` legt die Seite an und leitet auf `edit.php`
  /// weiter; ein Erstellformular gibt es nicht.
  bool festesFormat = false;

  /// Moodle liefert beim Anlegen eine vorhandene Seite statt einer neuen (etwa
  /// bei Titeln, die sich nur in der Schreibweise unterscheiden).
  int? vorhandeneSeiteLiefern;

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
        (q, f) => aendern(int.parse(q['pageid']!), html: _speichern(f['newcontent_editor[text]']!.single)),
        ziel: (q) => '/mod/wiki/view.php?pageid=${q['pageid']}');
    schreibseiten['/mod/wiki/create.php'] = SchreibSeite(
        (q) {
          if (vorhandeneSeiteLiefern == null) wikiseiten[_naechste++] = (titel: q['title']!, html: '');
        },
        // Das Ziel steht fest, bevor angelegt wird.
        ziel: (_) => '/mod/wiki/edit.php?pageid=${vorhandeneSeiteLiefern ?? _naechste}',
        wenn: (q) => festesFormat && q['action'] == 'new');
    schreibseiten['/mod/wiki/admin.php'] = SchreibSeite((q) => wikiseiten.remove(int.parse(q['delete']!)));
  }

  /// Was beim Speichern aus dem Entwurf wird: Die Ablage ist danach der Entwurf,
  /// Entwurfsadressen im Text werden zu @@PLUGINFILE@@ (wie file_save_draft_area_files).
  String _speichern(String text) {
    dateien
      ..clear()
      ..addAll(_entwurf);
    if (fremdlinkUmbiegen) {
      text = text.replaceAll('$basis/pluginfile.php/66/mod_folder/content/0/x.pdf', '@@PLUGINFILE@@/x.pdf');
    }
    return text.replaceAllMapped(RegExp(r'''(?:https?://[^/"']+)?[^"'\s]*?/draftfile\.php/\d+/user/draft/\d+/([^"'\s]+)'''),
        (m) => '@@PLUGINFILE@@/${m[1]}');
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    final ablage = RegExp(r'^/pluginfile\.php/\d+/mod_wiki/attachments/\d+/(.+)$').firstMatch(pfad);
    if (ablage != null && r.method == 'GET') {
      final bytes = dateien[Uri.decodeComponent(ablage[1]!)];
      r.response.statusCode = bytes == null ? HttpStatus.notFound : HttpStatus.ok;
      r.response.add(bytes ?? utf8.encode('nicht gefunden'));
      await r.response.close();
      return true;
    }
    if (pfad == '/repository/draftfiles_ajax.php') {
      final k = Uri.splitQueryString(await utf8.decoder.bind(r).join());
      _entwurf.remove(k['filename']);
      r.response.headers.contentType = ContentType.json;
      r.response.write('true');
      await r.response.close();
      return true;
    }
    if (pfad == '/repository/repository_ajax.php') {
      final grenze = r.headers.contentType?.parameters['boundary'];
      final koerper = latin1.decode([for (final c in await r.toList()) ...c]);
      final teile = koerper.split('--$grenze');
      final datei = teile.firstWhere((t) => t.contains('name="repo_upload_file"'));
      // Der Körper ist als latin1 gelesen; der Dateiname darin ist UTF-8.
      final name = utf8.decode(latin1.encode(RegExp(r'filename="([^"]+)"').firstMatch(datei)![1]!));
      final anfang = datei.indexOf('\r\n\r\n') + 4;
      final bytes = latin1.encode(datei.substring(anfang, datei.length - 2));
      _entwurf[name] = bytes;
      hochgeladen.add(name);
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode({'url': '$basis/draftfile.php/55/user/draft/77/${Uri.encodeComponent(name)}'}));
      await r.response.close();
      return true;
    }
    return false;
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

  /// Ob ein Wiki ohne Seiten die Nummer des Wikis (swid) im Anlegeformular
  /// verschweigt.
  bool leeresWikiOhneSwid = false;

  /// Ein Wiki ohne Seiten zeigt statt der Startseite das Formular für die erste.
  String _start() => wikiseiten.isEmpty
      ? '<div id="region-main"><form class="mform" method="post" action="$basis/mod/wiki/create.php?action=create${leeresWikiOhneSwid ? '' : '&swid=5'}">'
          '<input type="hidden" name="_qf__mod_wiki_create_form" value="1">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<input type="text" name="pagetitle" value="ZZ Start">'
          '${leeresWikiOhneSwid ? '' : '<input type="hidden" name="subwikiid" value="5">'}'
          '<input type="submit" name="submitbutton" value="Anlegen"></form></div>'
      : _startMitSeite();

  String _startMitSeite() => '<div id="region-main">${_verweis(startseite, 'ZZ Start')}'
      '<input type="hidden" name="subwikiid" value="5"></div>';

  String _ansicht(int id) {
    final s = wikiseiten[id];
    if (s == null) return '<div id="region-main">ZZ keine Seite</div>';
    var inhalt = s.html.replaceAllMapped(RegExp(r'\[\[(.+?)\]\]'), (m) {
      final ziel = wikiseiten.entries.where((e) => e.value.titel == m[1]).firstOrNull;
      return ziel == null ? '<a class="wiki_newentry" href="#">${m[1]}</a>' : _verweis(ziel.key, m[1]!);
    }).replaceAll('@@PLUGINFILE@@/', '$basis/pluginfile.php/55/mod_wiki/attachments/5/');
    for (final t in ansichtOhne) {
      inhalt = inhalt.replaceAll(RegExp('<$t\\b[^>]*>'), '');
    }
    return '<div id="region-main"><div class="generalbox"><div class="no-overflow">$inhalt</div></div></div>';
  }

  String _bearbeiten(int id) {
    _entwurf = Map.of(dateien);
    return _bearbeitenForm(id);
  }

  String _bearbeitenForm(int id) => '<script>var quellen = [{"id":"4","name":"Datei hochladen","type":"upload"}];</script><form class="mform" method="post" action="$basis/mod/wiki/edit.php?pageid=$id">'
      '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
      '<input type="hidden" name="version" value="1">'
      '<input type="hidden" name="newcontent_editor[itemid]" value="77">'
      '<textarea name="newcontent_editor[text]">${const HtmlEscape().convert((wikiseiten[id]?.html ?? '').replaceAll('@@PLUGINFILE@@/', '$basis/draftfile.php/55/user/draft/77/'))}</textarea>'
      '<input type="hidden" name="newcontent_editor[format]" value="1">'
      '<input type="submit" id="save" name="editoption" value="Speichern"></form>';
}
