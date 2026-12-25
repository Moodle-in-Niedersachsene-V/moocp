// A glossary like mod/glossary/import.php: import form with file picker,
// upload into the draft area, result page with counts and rejected concepts.
// Foreign text is on the pages on purpose.
import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import 'moodle_doppel.dart';

const glossarCmid = 40;
const glossarName = 'ZZ Glossar';
const fremd = 'DO NOT DISCLOSE';

class GlossarDoppel extends MoodleDoppel {
  GlossarDoppel() {
    aktivitaet(glossarCmid, 'glossary', glossarName);
    modeditZusatz[glossarCmid] = () =>
        '<input name="allowduplicatedentries" value="${doppelteErlaubt ? 1 : 0}">'
        '<input name="usedynalink" value="${verlinkt ? 1 : 0}"><input name="visible" value="0">';
    seiten['/mod/glossary/import.php'] = (q) => q.isEmpty && ergebnis != null ? ergebnis! : _formularSeite();
    formulare['/mod/glossary/import.php'] = SeitenFormular((_, felder) {
      gesendet.add({for (final e in felder.entries) e.key: e.value.last});
      _einspielen();
    }, zeigtSeite: true);
  }

  bool doppelteErlaubt = false;
  bool verlinkt = false;
  /// Moodle names fewer rejected concepts than it counts.
  bool verschweigt = false;
  /// Concepts already in the glossary.
  final vorhanden = <String>{'ZZ Alt'};
  final gesendet = <Map<String, String>>[];
  /// The last uploaded import file.
  XmlDocument? datei;
  String? ergebnis;

  String _formularSeite() =>
      '<script>var r = {"id":"4","name":"x","type":"upload"};</script><p>$fremd</p>'
      '<form class="mform" method="post" action="$basis/mod/glossary/import.php">'
      '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
      '<input type="hidden" name="_qf__mod_glossary_import_form" value="1">'
      '<input type="hidden" name="id" value="$glossarCmid">'
      '<input type="hidden" name="file" value="700">'
      '<select name="dest"><option value="current" selected>Aktuelles Glossar</option>'
      '<option value="newglossary">Neues Glossar</option></select>'
      '<input type="checkbox" name="catsincl" value="1">'
      '<input type="submit" name="submitbutton" value="Speichern">'
      '<input type="submit" name="cancel" value="Abbrechen"></form>';

  void _einspielen() {
    final begriffe = datei!.findAllElements('CONCEPT').map((e) => e.innerText.trim()).toList();
    final abgelehnt = [
      for (final b in begriffe)
        if (!doppelteErlaubt && vorhanden.any((v) => v.toLowerCase() == b.toLowerCase())) b,
    ];
    final neu = begriffe.length - abgelehnt.length;
    vorhanden.addAll(begriffe);
    ergebnis = '<p>$fremd</p><table class="glossaryimportexport">'
        '<tr><td>Einträge insgesamt:</td><td>${begriffe.length}</td></tr>'
        '<tr><td>Eingespielte Einträge:</td><td>$neu'
        '${abgelehnt.isEmpty ? '' : ' <small>(Abgelehnt: ${abgelehnt.length})</small>'}</td></tr></table>'
        '${abgelehnt.isEmpty ? '' : '<table class="glossaryimportexport">${[
            // import.php prints the concept without escaping it.
            for (final b in abgelehnt.skip(verschweigt ? 1 : 0)) '<tr><td>$b</td><td>$fremd</td></tr>'
          ].join()}</table>'}';
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    if (pfad != '/repository/repository_ajax.php') return false;
    final body = utf8.decode(await r.expand((b) => b).toList(), allowMalformed: true);
    final start = body.indexOf('<?xml'), end = body.lastIndexOf('</GLOSSARY>');
    datei = XmlDocument.parse(body.substring(start, end + '</GLOSSARY>'.length));
    final name = RegExp(r'filename="([^"]+)"').firstMatch(body)![1];
    r.response.headers.contentType = ContentType.json;
    r.response.write(jsonEncode({'url': '$basis/draftfile.php/55/user/draft/700/$name'}));
    await r.response.close();
    return true;
  }
}
