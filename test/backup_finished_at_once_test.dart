// A backup or restore that Moodle runs at once instead of in the background
// (#594): core_backup_get_async_backup_progress then answers status 1000 with
// progress 0, because Moodle only moves the progress in a background task.
// Status 1000 alone says that the operation is finished.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/instanzadresse.dart';
import 'package:moocp/moodle/moodle_zugang.dart';
import 'package:moocp/moodle/sicherung.dart';
import 'package:moocp/moodle/sicherung_regeln.dart';
import 'package:moocp/moodle/wiederherstellung.dart';
import 'package:moocp/moodle/wiederherstellung_regeln.dart';
import 'package:moocp/protokoll.dart';
import 'package:path/path.dart' as p;

import 'hilfen/basispfad.dart';

const _id = 'zz';
const _context = 55;
const _archiveName = 'ZZ-sicherung.mbz';
const _archivePath = '/pluginfile.php/77/user/backup/$_archiveName?forcedownload=1';
const _restorePage = '/backup/restorefile.php?contextid=$_context';

Map<String, Object?> _answer(int status, num progress) =>
    {'backupid': _id, 'progress': progress, 'status': status};

/// A Moodle that ran the operation at once: always status 1000, progress 0.
class _MoodleAtOnce extends MoodleZugang {
  _MoodleAtOnce(this._instance) : super(Protokoll());

  final Instanzadresse _instance;
  int queries = 0;

  @override
  Instanzadresse? get instanz => _instance;

  @override
  Uri? get basis => _instance.wurzel;

  @override
  Future<Object?> dienst(String name, Map<String, Object?> args, {Future<void>? abbruch}) async {
    if (name != 'core_backup_get_async_backup_progress') throw MoodleFehler('Unexpected service: $name');
    queries++;
    return [_answer(1000, 0)];
  }

  @override
  Future<Antwort> lesen(String pfadMitQuery, {Future<void>? abbruch}) async {
    if (pfadMitQuery != _restorePage) throw MoodleFehler('Unexpected page: $pfadMitQuery');
    final html = '<a href="${_instance.absolut(_archivePath)}">Herunterladen</a>';
    return Antwort(200, Uri.parse(_instance.absolut(_restorePage)), Uint8List.fromList(utf8.encode(html)), 'text/html',
        pfad: _restorePage, instanz: _instance);
  }

  @override
  Future<int> herunterladen(String pfadMitQuery, File ziel, {int? maxBytes}) async {
    if (pfadMitQuery != _archivePath) throw MoodleFehler('Unexpected download: $pfadMitQuery');
    final description = utf8.encode('<moodle_backup><information><format>moodle2</format>'
        '<type>activity</type></information></moodle_backup>');
    final archive = Archive()..addFile(ArchiveFile.bytes('moodle_backup.xml', description));
    final bytes = const GZipEncoder().encodeBytes(TarEncoder().encodeBytes(archive));
    await ziel.writeAsBytes(bytes);
    return bytes.length;
  }
}

void main() {
  test('the three measured answers: finished at once, waiting for cron, finished by cron', () {
    SicherungStand rate(int status, num progress) => bewerteFortschritt([_answer(status, progress)], _id);
    expect(rate(1000, 0), SicherungStand.fertig, reason: 'run at once');
    expect(rate(700, 0), SicherungStand.laufend, reason: 'waiting for cron');
    expect(rate(1000, 1), SicherungStand.fertig, reason: 'finished by cron');
  });

  for (final basePath in basispfade) {
    group(unterBasispfad(basePath), () {
      late DateTime now;
      late Vorgaenge operations;
      late _MoodleAtOnce moodle;

      setUp(() {
        now = DateTime(2026, 12, 23, 9);
        jetzt = () => now;
        schlafe = (d) async => now = now.add(d);
        final folder = Directory.systemTemp.createTempSync('moocp_at_once_');
        addTearDown(() => folder.deleteSync(recursive: true));
        operations = Vorgaenge(folder.path);
        moodle = _MoodleAtOnce(instanzUnter(basePath));
      });
      tearDown(() {
        jetzt = DateTime.now;
        schlafe = (d) => Future<void>.delayed(d);
      });

      test('a backup stuck at 0 % for hours is fetched by the next status call', () async {
        final v = await operations.neu(kurs: 12, cmid: 5, datei: 'local.mbz');
        await operations.aktualisieren(v,
            stand: SicherungStand.laufend,
            backupid: _id,
            kontext: _context,
            dateiname: _archiveName,
            fortschritt: 0,
            fortschrittSeit: now.subtract(const Duration(hours: 10)));

        final text = await sicherungStatus(moodle, operations, id: v.id);

        expect(text, contains('verified: true'));
        expect(text, isNot(contains('Stillstand')));
        expect(moodle.queries, 1);
        final stored = (await operations.finde(v.id))!;
        expect(stored.stand, SicherungStand.fertig);
        expect(File(p.join(operations.ordner, v.datei)).existsSync(), isTrue);
      });

      test('a restore that Moodle ran at once is read as finished', () async {
        // Course 0: a new course whose number is unknown, so nothing is read back.
        final v = await operations.neuWiederherstellung(kurs: 0, datei: 'local.mbz');
        await operations.aktualisieren(v,
            wiederherstellung: WiederherstellungStand.laufend, backupid: _id, kontext: _context);

        final text = await wiederherstellungStatus(moodle, operations, id: v.id);

        expect(text, contains('Neuer Kurs angelegt'));
        expect(text, isNot(contains('Stillstand')));
        expect(moodle.queries, 1);
        expect((await operations.finde(v.id))!.wiederherstellung, WiederherstellungStand.fertig);
      });
    });
  }
}
