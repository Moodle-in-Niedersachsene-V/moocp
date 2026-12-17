// feldSetzen lädt die geprüften Bytes hoch, die ihm der Aufrufer gibt, und liest
// die Datei nicht neu von der Platte: Wird sie nach der Prüfung getauscht, geht
// trotzdem nur der geprüfte Inhalt an Moodle (E43, E22).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/formular_schreiben.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/moodle_doppel.dart';

class _Doppel extends MoodleDoppel {
  /// Die Bytes aller Uploads, als Text (nur ASCII-Marker im Test).
  final uploads = <String>[];

  _Doppel() {
    seiten['/course/modedit.php'] = (_) => '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<script>var repos = [{"id":"3","name":"Upload","type":"upload"}];</script>'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="page">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<div class="fitem row"><div class="felement" data-fieldtype="editor">'
        '<textarea name="page[text]"></textarea><input type="hidden" name="page[itemid]" value="777">'
        '</div></div></form>';
  }

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    if (pfad == '/repository/draftfiles_ajax.php' || pfad == '/repository/repository_ajax.php') {
      final body = utf8.decode(await r.fold<List<int>>([], (a, b) => a..addAll(b)), allowMalformed: true);
      if (pfad == '/repository/repository_ajax.php') uploads.add(body);
      r.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(pfad == '/repository/repository_ajax.php'
            ? jsonEncode({'url': '$basis/draftfile.php/5/user/draft/777/bild.png'})
            : '{}');
      await r.response.close();
      return true;
    }
    return false;
  }
}

void main() {
  late _Doppel doppel;
  late MoodleZugang zugang;
  late Directory quelle;

  setUp(() async {
    doppel = _Doppel();
    await doppel.starten();
    zugang = await MoodleZugang.fuerTest(Protokoll(), doppel.basis,
        benutzer: MoodleDoppel.benutzer, passwort: MoodleDoppel.passwort);
    quelle = Directory.systemTemp.createTempSync('feld_setzen_');
    File(p.join(quelle.path, 'dateien', 'bild.png'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('GETAUSCHT');
  });

  tearDown(() async {
    await doppel.stoppen();
    quelle.deleteSync(recursive: true);
  });

  const html = '<p><img src="@@PLUGINFILE@@/bild.png" alt="x"></p>';

  test('lädt die geprüften Bytes hoch, nicht die Datei, die inzwischen auf der Platte liegt', () async {
    final f = await formularHolen(zugang, '/course/modedit.php?update=101');
    await feldSetzen(zugang, f, 'page', html, const {},
        dateien: {'bild.png': utf8.encode('GEPRUEFT')}, leer: true);
    expect(doppel.uploads, hasLength(1));
    expect(doppel.uploads.single, contains('GEPRUEFT'));
    expect(doppel.uploads.single, isNot(contains('GETAUSCHT')));
  });

  test('fehlt der Name unter den geprüften Dateien: Abbruch, bevor etwas hochgeladen ist', () async {
    final f = await formularHolen(zugang, '/course/modedit.php?update=101');
    await expectLater(
      feldSetzen(zugang, f, 'page', html, const {}, dateien: const {}, leer: true),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('bild.png'))),
    );
    expect(doppel.uploads, isEmpty);
  });
}
