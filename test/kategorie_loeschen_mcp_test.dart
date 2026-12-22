// kategorie_loeschen über MCP gegen das Moodle-Doppel (#391): nur leere
// Kategorien, Namensprüfung, Stand-Prüfung, Rückleseprobe, unklarer Ausgang.
// Das Doppel folgt dem Quelltext von Moodle 5.1 (category.php); auf einer
// Instanz ist das Löschen nicht gemessen.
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

  _LoeschDoppel({super.basispfad}) {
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
    expect(a.antwort, contains('verborgene Fragen'));
    expect(doppel.kategorien.keys, [2, 3, 4, 5]);
    expect(doppel.schreibversuche, hasLength(1));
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

  test('Verborgene, unbenutzte Fragen räumt Moodle selbst weg: die Antwort nennt es „nicht geprüft"', () async {
    doppel.verborgenUnbenutzt[1] = 1;
    final a = await stand.mitFreigabe('kategorie_loeschen', args(1), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(a.antwort, contains('Nicht geprüft'));
    expect(doppel.verborgenUnbenutzt, isEmpty);
  });
}
