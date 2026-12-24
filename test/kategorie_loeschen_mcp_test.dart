// kategorie_loeschen über MCP gegen das Moodle-Doppel (#391): nur leere
// Kategorien, Namensprüfung, Stand-Prüfung, Rückleseprobe, unklarer Ausgang.
// Das Doppel folgt dem Quelltext von Moodle 5.1 (category.php); auf einer
// Instanz ist das Löschen nicht gemessen.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _sammlung = 12;
const _seite = '/question/bank/managecategories/category.php';

class _LoeschDoppel extends MoodleDoppel {
  final Map<int, String> kategorien = {1: 'ZZ Leer', 2: 'ZZ Mit Fragen', 3: 'ZZ Eltern', 4: 'ZZ Kind', 5: 'ZZ Verborgen'};
  final Map<int, int> eltern = {4: 3};

  /// Fragen, die die Kategorieliste zählt.
  final Map<int, int> fragen = {2: 2};

  /// Verborgene Fragen (in einem Test benutzt und gelöscht): Die Liste zählt sie nicht.
  final Map<int, int> verborgenBenutzt = {5: 1};
  final Map<int, int> verborgenUnbenutzt = {};

  // --- Die Sicherung der Sammlung ohne Nutzerdaten -------------------------
  /// Was questions.xml je Kategorie führt: Name und Status jeder Frage.
  final Map<int, List<({String name, String status})>> inSicherung = {};

  /// Moodle meldet einen Fehler bei der Sicherung.
  bool sicherungScheitert = false;

  /// Die heruntergeladene Datei ist abgeschnitten.
  bool archivKaputt = false;

  /// Kategorien, die questions.xml auslässt.
  final Set<int> fehltInSicherung = {};

  /// questions.xml fehlt ganz.
  bool ohneFragenXml = false;

  /// Was während der Sicherung geschieht.
  void Function()? beimSichern;

  /// The start of the backup is answered with HTTP 403.
  bool sicherungVerboten = false;

  /// Wie oft Schritt 4 gestartet wurde und wie viele Löschversuche davor lagen.
  int sicherungen = 0;

  /// Alles, was die App in der Sicherung an Personen nie nennen darf.
  static const person = '4711';

  List<int> _archiv() {
    final xml = StringBuffer('<question_categories>');
    for (final id in kategorien.keys.where((k) => !fehltInSicherung.contains(k))) {
      xml.write('<question_category id="$id"><name>${kategorien[id]}</name><contextid>55</contextid>'
          '<question_bank_entries>');
      for (final (n, f) in (inSicherung[id] ?? const []).indexed) {
        xml.write('<question_bank_entry id="$id$n"><questioncategoryid>$id</questioncategoryid>'
            '<ownerid>$person</ownerid><question_version><question_versions id="$id$n">'
            '<version>1</version><status>${f.status}</status><questions><question id="$id$n">'
            '<parent>0</parent><name>${f.name}</name><createdby>$person</createdby>'
            '<modifiedby>$person</modifiedby></question></questions>'
            '</question_versions></question_version></question_bank_entry>');
      }
      xml.write('</question_bank_entries></question_category>');
    }
    xml.write('</question_categories>');
    final archiv = Archive();
    void datei(String name, String text) => archiv.addFile(ArchiveFile.bytes(name, utf8.encode(text)));
    datei('moodle_backup.xml',
        '<moodle_backup><information><format>moodle2</format><type>activity</type></information></moodle_backup>');
    if (!ohneFragenXml) datei('questions.xml', xml.toString());
    final bytes = const GZipEncoder().encodeBytes(TarEncoder().encodeBytes(archiv));
    return archivKaputt ? bytes.sublist(0, bytes.length ~/ 2) : bytes;
  }

  String _seiteMit(String felder) => '<script>M.cfg = {"sesskey":"${MoodleDoppel.sesskey}","courseId":12,"contextid":"55"};'
      '</script><form class="mform" action="$basis/backup/backup.php" method="post">$felder</form>';

  String _sicherungsFormular(String marke, Map<String, String> felder) => _seiteMit(
      {'sesskey': MoodleDoppel.sesskey, '_qf__backup_${marke}_form': '1', ...felder}
          .entries
          .map((e) => '<input type="hidden" name="${e.key}" value="${e.value}">')
          .join());

  @override
  Future<bool> sonderAnfrage(HttpRequest r, String pfad, Map<String, String> query) async {
    const datei = '/pluginfile.php/55/user/backup/1/pruefung.mbz';
    Future<bool> html(String text) async {
      r.response
        ..headers.contentType = ContentType.html
        ..write(text);
      await r.response.close();
      return true;
    }

    if (pfad == '/backup/backup.php') {
      if (r.method == 'GET') {
        return html(_sicherungsFormular('initial', {'stage': '1', 'setting_root_users': '1'}));
      }
      final f = Uri.splitQueryString(await utf8.decoder.bind(r).join());
      switch (f['stage']) {
        case '1':
          return html(_sicherungsFormular('schema',
              {'stage': '2', 'setting_root_users': '0', 'setting_activity_qbank_${_sammlung}_included': '1'}));
        case '2':
          return html(_sicherungsFormular('confirmation', {
            'stage': '4',
            'backup': 'b' * 32,
            'setting_root_filename': 'pruefung.mbz',
            'setting_root_users': '0',
            'setting_activity_qbank_${_sammlung}_included': '1',
          }));
        default:
          if (sicherungVerboten) {
            r.response.statusCode = 403;
            return html('ZZ abgelehnt');
          }
          sicherungen++;
          beimSichern?.call();
          return html('Gestartet');
      }
    }
    if (pfad == '/backup/restorefile.php') {
      return html('<a href="$basis$datei?forcedownload=1">pruefung.mbz</a>');
    }
    if (pfad == datei) {
      final bytes = _archiv();
      r.response.contentLength = bytes.length;
      r.response.add(bytes);
      await r.response.close();
      return true;
    }
    return false;
  }

  _LoeschDoppel({super.basispfad}) {
    lesedienste['core_backup_get_async_backup_progress'] = (_) => [
          {'backupid': 'b' * 32, 'progress': 1, 'status': sicherungScheitert ? 900 : 1000},
        ];
    seiten['/question/banks.php'] = (_) =>
        '<div id="region-main"><a href="$basis/mod/qbank/view.php?id=$_sammlung">ZZ Bank</a></div>';
    seiten['/question/bank/importquestions/import.php'] = (_) =>
        '<form class="mform" method="post"><select name="category">${_optionen()}</select></form>';
    // Enthält die Kategorie noch Fragen, zeigt Moodle das Formular zum Umziehen.
    seiten[_seite] = (q) {
      final id = int.tryParse(q['delete'] ?? '');
      if (id != null && kategorien.containsKey(id) && _alle(id) > 0) {
        return '<form class="mform"><input type="hidden" name="_qf__qbank_managecategories_form_question_move_form" value="1"></form>';
      }
      return '<div>Kategorien</div>';
    };
    schreibseiten[_seite] = SchreibSeite((q) {
      final id = int.parse(q['delete']!);
      // Moodle räumt zuerst die unbenutzten verborgenen Fragen der Kategorie weg.
      verborgenUnbenutzt.remove(id);
      if (_alle(id) > 0 || q['sesskey'] != MoodleDoppel.sesskey) return;
      for (final k in kategorien.keys.where((k) => eltern[k] == id)) {
        final oben = eltern[id];
        oben == null ? eltern.remove(k) : eltern[k] = oben;
      }
      kategorien.remove(id);
    }, wenn: (q) => q.containsKey('delete'), zeigtSeite: true);
  }

  int _alle(int id) => (fragen[id] ?? 0) + (verborgenBenutzt[id] ?? 0);

  String _optionen() {
    final b = StringBuffer();
    void ast(int k, int tiefe) {
      b.write('<option value="$k,55">${'\u00a0' * 3 * tiefe}${kategorien[k]} (${fragen[k] ?? 0})</option>');
      for (final kind in kategorien.keys.where((x) => eltern[x] == k)) {
        ast(kind, tiefe + 1);
      }
    }

    for (final k in kategorien.keys.where((k) => eltern[k] == null)) {
      ast(k, 0);
    }
    return b.toString();
  }
}

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late _LoeschDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = _LoeschDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  /// Sicherungsdateien, die auf dem Rechner liegen geblieben sind.
  List<String> pruefdateien() {
    final ordner = Directory(stand.sicherungsOrdnerMbz);
    if (!ordner.existsSync()) return const [];
    return [
      for (final f in ordner.listSync(recursive: true))
        if (f.path.endsWith('.mbz') || f.path.endsWith('.teil')) f.path,
    ];
  }

  Map<String, Object?> args(int id, [String? name]) =>
      {'kurs': MoodleDoppel.kurs, 'sammlung': _sammlung, 'kategorie': id, 'name': name ?? doppel.kategorien[id]};

  test('Falscher Name: nichts gefragt, nichts gesendet', () async {
    final antwort = await stand.ohneFreigabe('kategorie_loeschen', args(1, 'ZZ Anders'));
    expect(antwort, contains('Abgebrochen, nichts geändert'));
    expect(doppel.schreibversuche, isEmpty);
    expect(doppel.kategorien, contains(1));
    expect(stand.sperren, isEmpty);
  });

  test('Abgelehnte Freigabe: nichts gesendet, keine Sperre', () async {
    final a = await stand.mitFreigabe('kategorie_loeschen', args(1), ja: false);
    expect(a.anfrage.titel, 'Leere Fragenkategorie löschen?');
    expect(a.anfrage.ab, Bestaetigungen.mittel);
    expect(a.antwort, abgelehnt);
    expect(doppel.schreibversuche, isEmpty);
    expect(doppel.kategorien, contains(1));
    expect(stand.sperren, isEmpty);
  });

  test('Freigegeben: gelöscht, zurückgelesen, verified; übrige Kategorien unverändert', () async {
    final a = await stand.mitFreigabe('kategorie_loeschen', args(1), ja: true);
    expect(a.antwort, contains('Gelöscht: Kategorie „ZZ Leer" (id 1)'));
    expect(a.antwort, contains('verified: true'));
    expect(a.antwort, isNot(contains('Nicht geprüft')));
    expect(a.antwort, contains('sicherung_loeschen'));
    expect(a.antwort, contains('pruefung.mbz'));
    expect(doppel.sicherungen, 1);
    expect(pruefdateien(), isEmpty);
    expect(doppel.kategorien.keys, [2, 3, 4, 5]);
    expect(doppel.schreibversuche, hasLength(1));
    expect(stand.sperren, isEmpty);
  });

  test('403 beim Start der Prüfsicherung: abgelehnt, nichts gelöscht, keine Sperre', () async {
    doppel.sicherungVerboten = true;
    final a = await stand.mitFreigabe('kategorie_loeschen', args(1), ja: true);
    expect(a.antwort, contains('HTTP 403'));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('Keine Freigabe auf der Stufe „keine": die Freigabe fragt nicht', () async {
    stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await stand.ohneFreigabe('kategorie_loeschen', args(1));
    expect(antwort, contains('verified: true'));
    expect(doppel.kategorien, isNot(contains(1)));
  });

  group('Abbruch vor der Freigabe, nichts gesendet', () {
    Future<String> abgebrochen(int id) async {
      final antwort = await stand.ohneFreigabe('kategorie_loeschen', args(id));
      expect(antwort, contains('Abgebrochen, nichts gelöscht'));
      expect(doppel.schreibversuche, isEmpty);
      expect(doppel.kategorien, contains(id));
      expect(stand.sperren, isEmpty);
      return antwort;
    }

    test('mit Fragen: verweist auf fragen_verschieben und fragen_loeschen', () async {
      final antwort = await abgebrochen(2);
      expect(antwort, contains('2 Fragen'));
      expect(antwort, contains('fragen_verschieben'));
      expect(antwort, contains('fragen_loeschen'));
    });

    test('mit Unterkategorie: nennt sie beim Namen', () async {
      final antwort = await abgebrochen(3);
      expect(antwort, contains('„ZZ Kind" (id 4)'));
    });

    test('die einzige oberste Kategorie', () async {
      doppel.kategorien.removeWhere((id, _) => id != 1);
      final antwort = await abgebrochen(1);
      expect(antwort, contains('einzige oberste Kategorie'));
    });

    test('eine Kategorie, die es nicht gibt', () async {
      final antwort = await stand.ohneFreigabe('kategorie_loeschen', args(99, 'ZZ Gibt es nicht'));
      expect(antwort, contains('Kategorie 99 gibt es in Sammlung $_sammlung nicht'));
      expect(doppel.schreibversuche, isEmpty);
    });
  });

  group('Stand während der Freigabe geändert: Abbruch, nichts gelöscht', () {
    test('inzwischen gefüllt', () async {
      final a = await stand.mitFreigabe('kategorie_loeschen', args(1), ja: true, waehrenddessen: () => doppel.fragen[1] = 1);
      expect(a.antwort, contains('Seit der Freigabe hat sich in Moodle etwas geändert'));
      expect(doppel.schreibversuche, isEmpty);
      expect(doppel.kategorien, contains(1));
      expect(stand.sperren, isEmpty);
    });

    test('inzwischen umbenannt', () async {
      final a = await stand.mitFreigabe('kategorie_loeschen', args(1), ja: true, waehrenddessen: () => doppel.kategorien[1] = 'ZZ Von Hand');
      expect(doppel.schreibversuche, isEmpty, reason: a.antwort);
      expect(doppel.kategorien, contains(1));
    });
  });

  test('Moodle zeigt das Umzugsformular (verborgene, benutzte Frage): nicht abgesendet, keine Sperre', () async {
    final a = await stand.mitFreigabe('kategorie_loeschen', args(5), ja: true);
    expect(a.antwort, contains('Formular zum Umziehen der Fragen'));
    expect(a.antwort, contains('NICHT gelöscht'));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(doppel.schreibversuche, hasLength(1));
    expect(doppel.kategorien, contains(5));
    expect(stand.sperren, isEmpty);
  });

  test('Moodle meldet Erfolg ohne Wirkung: verified false', () async {
    doppel.schreibenOhneWirkung = true;
    final a = await stand.mitFreigabe('kategorie_loeschen', args(1), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('steht noch in Sammlung'));
    expect(doppel.kategorien, contains(1));
  });

  test('Beim Senden abgelehnt (HTTP 403): keine Sperre, keine Wiederholung', () async {
    doppel.ablehnenAb = 1;
    final a = await stand.mitFreigabe('kategorie_loeschen', args(1), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(doppel.schreibversuche, hasLength(1));
    expect(stand.sperren, isEmpty);
  });

  test('Keine Antwort beim Senden: Ausgang unklar, gesperrt, keine Wiederholung', () async {
    doppel.ohneAntwortAb = 1;
    final a = await stand.mitFreigabe('kategorie_loeschen', args(1), ja: true);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, isNot(contains('verified: true')));
    expect(stand.sperren, hasLength(1));
    final zweite = await stand.ohneFreigabe('kategorie_loeschen', args(1));
    expect(zweite, contains('aendern_status'));
    expect(doppel.schreibversuche, hasLength(1));
  });

  group('Sicherung der Sammlung vor dem Senden', () {
    Future<String> abgebrochen({bool kopie = true}) async {
      final a = await stand.mitFreigabe('kategorie_loeschen', args(1), ja: true);
      expect(a.antwort, contains('Abgebrochen, nichts gelöscht'));
      expect(doppel.schreibversuche, isEmpty, reason: 'keine Löschanfrage');
      expect(doppel.kategorien, contains(1));
      expect(stand.sperren, isEmpty);
      expect(pruefdateien(), isEmpty, reason: 'die Prüfsicherung ist entfernt');
      expect(a.antwort, isNot(contains(_LoeschDoppel.person)));
      if (kopie) expect(a.antwort, contains('sicherung_loeschen'));
      return a.antwort;
    }

    test('nur eine verborgene, unbenutzte Frage: Abbruch mit Zahl, Name und Weg in Moodle', () async {
      doppel.verborgenUnbenutzt[1] = 1;
      doppel.inSicherung[1] = [(name: 'ZZ Alt', status: 'hidden')];
      final antwort = await abgebrochen();
      expect(antwort, contains('1 Frage'));
      expect(antwort, contains('„ZZ Alt" (verborgen)'));
      expect(antwort, contains('wiederherstellen'));
      expect(doppel.verborgenUnbenutzt, {1: 1}, reason: 'Moodle hat nichts abgeräumt');
    });

    test('auf der Stufe „keine" ebenso', () async {
      stand.freigaben.stufe = Bestaetigungen.keine;
      doppel.inSicherung[1] = [(name: 'ZZ Alt', status: 'hidden')];
      final antwort = await stand.ohneFreigabe('kategorie_loeschen', args(1));
      expect(antwort, contains('„ZZ Alt" (verborgen)'));
      expect(doppel.schreibversuche, isEmpty);
    });

    test('Entwurfsfrage', () async {
      doppel.inSicherung[1] = [(name: 'ZZ Neu', status: 'draft'), (name: 'ZZ Alt', status: 'hidden')];
      final antwort = await abgebrochen();
      expect(antwort, contains('2 Fragen'));
      expect(antwort, contains('„ZZ Neu" (Entwurf)'));
    });

    test('Moodle meldet einen Fehler bei der Sicherung', () async {
      doppel.sicherungScheitert = true;
      expect(await abgebrochen(kopie: false), contains('Sicherung'));
    });

    test('Nach der Prüfung lädt sicherung_status die Datei nicht erneut', () async {
      doppel.sicherungScheitert = true;
      await abgebrochen(kopie: false);
      final liste = await stand.ohneFreigabe('sicherung_status', const {});
      expect(liste, contains('Prüfsicherung'));
      expect(liste, isNot(contains('Folgeaufruf')));
      expect(pruefdateien(), isEmpty);
    });

    test('abgeschnittene Datei', () async {
      doppel.archivKaputt = true;
      await abgebrochen(kopie: false);
    });

    test('questions.xml fehlt', () async {
      doppel.ohneFragenXml = true;
      expect(await abgebrochen(), contains('questions.xml'));
    });

    test('die Kategorie fehlt in questions.xml', () async {
      doppel.fehltInSicherung.add(1);
      expect(await abgebrochen(), contains('nennt die Kategorie nicht'));
    });

    test('während der Sicherung gefüllt', () async {
      doppel.beimSichern = () => doppel.fragen[1] = 1;
      expect(await abgebrochen(), contains('während der Sicherung'));
    });
  });
}
