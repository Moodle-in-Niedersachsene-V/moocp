// kategorie_anlegen und kategorie_aendern über MCP gegen das Moodle-Doppel:
// die Falltabelle der Schreibvorgang-Migration (#231, #339), auf der Wurzel
// und unter einem Basispfad.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/moodle/fragen.dart' show kategorieFormular;
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _sammlung = 12;
const _zweiteSammlung = 13;

class _KategorieDoppel extends MoodleDoppel {
  final Map<int, String> banken = {_sammlung: 'ZZ Bank', _zweiteSammlung: 'ZZ Zweite Bank'};
  final Map<int, String> kategorien = {1: 'ZZ Probe', 2: 'ZZ Ziel', 3: 'ZZ Ziel zwei', 5: 'ZZ Unter', 6: 'ZZ Enkel'};
  final Map<int, int> bankVon = {
    1: _sammlung,
    2: _sammlung,
    3: _zweiteSammlung,
    5: _sammlung,
    6: _sammlung,
  };
  final Map<int, int> eltern = {5: 1, 6: 5};
  final Map<int, String> info = {5: '<p>Beschreibung</p>'};
  final Map<int, String> idnummer = {5: 'kat-5'};
  int _naechsteId = 20;

  static int _topId(int bank) => 900 + bank;
  static bool _istTop(int id) => id >= 900 && id < 1000;
  static int _kontext(int bank) => bank == _sammlung ? 55 : 60 + bank;
  int _bank(int kat) => bankVon[kat] ?? _sammlung;

  bool _unter(int kat, int vorfahr) {
    for (int? k = kat; k != null; k = eltern[k]) {
      if (k == vorfahr) return true;
    }
    return false;
  }

  _KategorieDoppel({super.basispfad}) {
    seiten['/question/banks.php'] = (_) => '<div id="region-main">${[
          for (final b in banken.entries) '<a href="$basis/mod/qbank/view.php?id=${b.key}">${b.value}</a>',
        ].join()}</div>';

    seiten['/question/bank/importquestions/import.php'] = (q) {
      final cmid = int.tryParse(q['cmid'] ?? '') ?? _sammlung;
      return '<form class="mform" method="post" action="$basis/question/bank/importquestions/import.php?cmid=$cmid">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<select name="category">${_optionen(cmid)}</select></form>';
    };

    seiten['/question/bank/exportquestions/export.php'] = (q) {
      final cmid = int.tryParse(q['cmid'] ?? '') ?? _sammlung;
      return '<form class="mform" method="post" action="$basis/question/bank/exportquestions/export.php?cmid=$cmid">'
          '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
          '<select name="category">${_optionen(cmid, top: true)}</select></form>';
    };

    dynamischeFormulare[kategorieFormular] = DynamischesFormular(
      (parameter) {
        if (parameter['actiontype'] == 'add') {
          final cmid = int.tryParse(parameter['cmid'] ?? '') ?? _sammlung;
          final kontext = _kontext(cmid);
          return {
            'contextid': '$kontext',
            'cmid': '$cmid',
            'courseid': '0',
            'id': '0',
            'parent': '${_topId(cmid)},$kontext',
            'name': '',
            'info[text]': '',
            'info[format]': '1',
            'idnumber': '',
          };
        }
        final id = int.parse(parameter['categoryid'] ?? parameter['id']!);
        final bank = _bank(id);
        final kontext = _kontext(bank);
        return {
          'contextid': '$kontext',
          'cmid': '$bank',
          'courseid': '0',
          'id': '$id',
          'parent': '${eltern[id] ?? _topId(bank)},$kontext',
          'name': kategorien[id]!,
          'info[text]': info[id] ?? '',
          'info[format]': '1',
          'idnumber': idnummer[id] ?? '',
        };
      },
      (werte) {
        final rawId = int.tryParse(werte['id'] ?? '');
        if (rawId == null || rawId == 0 || !kategorien.containsKey(rawId)) {
          final id = _naechsteId++;
          final cmid = int.tryParse(werte['cmid'] ?? '') ?? _sammlung;
          kategorien[id] = werte['name']!;
          bankVon[id] = cmid;
          info[id] = werte['info[text]'] ?? '';
          final parent = werte['parent'];
          if (parent != null && parent.isNotEmpty) {
            final elternId = int.parse(parent.split(',').first);
            if (!_istTop(elternId)) eltern[id] = elternId;
          }
          return;
        }
        kategorien[rawId] = werte['name']!;
        info[rawId] = werte['info[text]'] ?? '';
        idnummer[rawId] = werte['idnumber'] ?? '';
      },
    );

    schreibdienste['qbank_managecategories_move_category'] = (args) {
      final id = args['categoryid'] as int;
      final ziel = args['targetparentid'] as int;
      final zielBank = _istTop(ziel) ? ziel - 900 : _bank(ziel);
      for (final k in kategorien.keys.where((k) => _unter(k, id))) {
        bankVon[k] = zielBank;
      }
      if (_istTop(ziel)) {
        eltern.remove(id);
      } else {
        eltern[id] = ziel;
      }
      return <Object?>[];
    };
  }

  void fremdeKategorieAnlegen(int id, String name, {int bank = _sammlung, int? elternId}) {
    kategorien[id] = name;
    bankVon[id] = bank;
    if (elternId != null) eltern[id] = elternId;
  }

  String _optionen(int cmid, {bool top = false}) {
    final b = StringBuffer();
    if (top) b.write('<option value="${_topId(cmid)},${_kontext(cmid)}">Top für ZZ</option>');
    void ast(int k, int tiefe) {
      b.write('<option value="$k,${_kontext(cmid)}">${'\u00a0' * 3 * tiefe}${kategorien[k]} (0)</option>');
      for (final kind in kategorien.keys.where((x) => eltern[x] == k && _bank(x) == cmid)) {
        ast(kind, tiefe + 1);
      }
    }

    for (final k in kategorien.keys.where((k) => eltern[k] == null && _bank(k) == cmid)) {
      ast(k, 0);
    }
    return b.toString();
  }
}

late _KategorieDoppel _doppel;
late SchreibPruefstand _stand;

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      setUp(() async {
        _doppel = _KategorieDoppel(basispfad: basispfad);
        _stand = await SchreibPruefstand.starten(_doppel);
      });

      tearDown(() => _stand.stoppen());

      group('kategorie_anlegen', _kategorieAnlegen);
      group('kategorie_aendern', _kategorieAendern);
    });
  }
}

void _kategorieAnlegen() {
  test('Abgelehnte Freigabe auf Stufe „alle": einheitliche Antwort, nichts geschrieben, keine Sperre', () async {
    _stand.freigaben.stufe = Bestaetigungen.alle;
    final a = await _stand.mitFreigabe(
      'kategorie_anlegen',
      {'sammlung': _sammlung, 'name': 'ZZ Neu'},
      ja: false,
    );
    expect(a.anfrage.titel, 'Kategorie anlegen?');
    expect(a.anfrage.ab, Bestaetigungen.alle);
    expect(a.antwort, abgelehnt);
    expect(_doppel.schreibversuche, isEmpty);
    expect(_doppel.kategorien.values, isNot(contains('ZZ Neu')));
    expect(_stand.sperren, isEmpty);
  });

  test('Freigegeben auf Stufe „alle", angelegt und verified (unter Elternkategorie)', () async {
    _stand.freigaben.stufe = Bestaetigungen.alle;
    final a = await _stand.mitFreigabe(
      'kategorie_anlegen',
      {'sammlung': _sammlung, 'name': 'ZZ Neu', 'eltern': 'ZZ Ziel', 'beschreibung': '<p>Hallo</p>'},
      ja: true,
    );
    expect(a.antwort, contains('Angelegt: Kategorie „ZZ Neu"'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.kategorien.values, contains('ZZ Neu'));
    final neuId = _doppel.kategorien.entries.singleWhere((e) => e.value == 'ZZ Neu').key;
    expect(_doppel.eltern[neuId], 2);
    expect(_stand.sperren, isEmpty);
  });

  test('Stand während der Freigabe geändert: bricht ab, nichts geschrieben, keine Sperre', () async {
    _stand.freigaben.stufe = Bestaetigungen.alle;
    final a = await _stand.mitFreigabe(
      'kategorie_anlegen',
      {'sammlung': _sammlung, 'name': 'ZZ Neu'},
      ja: true,
      waehrenddessen: () => _doppel.fremdeKategorieAnlegen(99, 'ZZ Fremd'),
    );
    expect(a.antwort, contains('Seit der Freigabe hat sich in Moodle etwas geändert'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_doppel.kategorien.values, isNot(contains('ZZ Neu')));
    expect(_stand.sperren, isEmpty);
  });

  test('Fehler vor dem Senden (Formular lädt nicht): nichts geschrieben, keine Sperre', () async {
    _stand.freigaben.stufe = Bestaetigungen.alle;
    final a = await _stand.mitFreigabe(
      'kategorie_anlegen',
      {'sammlung': _sammlung, 'name': 'ZZ Neu'},
      ja: true,
      waehrenddessen: () => _doppel.lesenScheitert.add(kategorieFormular),
    );
    expect(a.antwort, isNot(contains('verified: true')));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Beim Senden von Moodle abgelehnt: nicht verified, keine falsche Abweichung, keine Sperre', () async {
    _doppel.ablehnenAb = 1;
    final antwort = await _stand.ohneFreigabe('kategorie_anlegen', {'sammlung': _sammlung, 'name': 'ZZ Neu'});
    expect(antwort, contains('Nicht angelegt:'));
    expect(antwort, contains('verified: false'));
    expect(antwort, isNot(contains('Ausgang unklar')));
    expect(antwort, isNot(contains('Abweichend:')));
    expect(_doppel.schreibversuche, [kategorieFormular]);
    expect(_stand.sperren, isEmpty);
  });

  test('Keine Antwort beim Senden: Ausgang unklar, gesperrt, zweiter Aufruf blockiert', () async {
    _doppel.ohneAntwortAb = 1;
    final antwort = await _stand.ohneFreigabe('kategorie_anlegen', {'sammlung': _sammlung, 'name': 'ZZ Neu'});
    expect(antwort, contains('Ausgang unklar'));
    expect(antwort, isNot(contains('Nicht angelegt')));
    expect(antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));

    _doppel.ohneAntwortAb = null;
    final zweiter = await _stand.ohneFreigabe('kategorie_anlegen', {'sammlung': _sammlung, 'name': 'ZZ Neu 2'});
    expect(zweiter, contains('Nicht erneut schreiben'));
    expect(_doppel.schreibversuche, hasLength(1));
  });

  test('Stufe „keine": ohne Freigabe angelegt, in Antwort und Protokoll vermerkt', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await _stand.ohneFreigabe('kategorie_anlegen', {'sammlung': _sammlung, 'name': 'ZZ Neu'});
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(_stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): Kategorie anlegen?')));
    expect(_stand.sperren, isEmpty);
  });
}

void _kategorieAendern() {
  Map<String, Object?> umbenennenArgs() => {
        'kurs': MoodleDoppel.kurs,
        'sammlung': _sammlung,
        'kategorie': 5,
        'name': 'ZZ Unter',
        'neuer_name': 'ZZ Unter neu',
      };

  Map<String, Object?> verschiebenArgs() => {
        'kurs': MoodleDoppel.kurs,
        'sammlung': _sammlung,
        'kategorie': 5,
        'name': 'ZZ Unter',
        'ziel_eltern': 'ZZ Ziel',
      };

  Map<String, Object?> beidesArgs() => {
        'kurs': MoodleDoppel.kurs,
        'sammlung': _sammlung,
        'kategorie': 5,
        'name': 'ZZ Unter',
        'neuer_name': 'ZZ Unter neu',
        'ziel_eltern': 'ZZ Ziel',
      };

  test('Abgelehnte Freigabe: einheitliche Antwort, nichts geschrieben, keine Sperre', () async {
    final a = await _stand.mitFreigabe('kategorie_aendern', verschiebenArgs(), ja: false);
    expect(a.anfrage.titel, 'Kategorie verschieben?');
    expect(a.antwort, abgelehnt);
    expect(_doppel.schreibversuche, isEmpty);
    expect(_doppel.eltern[5], 1);
    expect(_stand.sperren, isEmpty);
  });

  test('Freigegeben, umbenannt und verified', () async {
    final a = await _stand.mitFreigabe('kategorie_aendern', umbenennenArgs(), ja: true);
    expect(a.antwort, contains('Geändert: Kategorie „ZZ Unter neu"'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.kategorien[5], 'ZZ Unter neu');
    expect(_stand.sperren, isEmpty);
  });

  test('Freigegeben, verschoben und umbenannt, verified', () async {
    final a = await _stand.mitFreigabe('kategorie_aendern', beidesArgs(), ja: true);
    expect(a.antwort, contains('Geändert: Kategorie „ZZ Unter neu"'));
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.eltern[5], 2);
    expect(_doppel.kategorien[5], 'ZZ Unter neu');
    expect(_doppel.schreibversuche, ['qbank_managecategories_move_category', kategorieFormular]);
    expect(_stand.sperren, isEmpty);
  });

  test('Stand während der Freigabe geändert: bricht ab, nichts geschrieben, keine Sperre', () async {
    final a = await _stand.mitFreigabe(
      'kategorie_aendern',
      verschiebenArgs(),
      ja: true,
      waehrenddessen: () => _doppel.fremdeKategorieAnlegen(99, 'ZZ Unter', elternId: 2),
    );
    expect(a.antwort, contains('Seit der Freigabe hat sich in Moodle etwas geändert'));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_doppel.eltern[5], 1);
    expect(_stand.sperren, isEmpty);
  });

  for (final geaendert in ['Zielkategorie', 'Quell-Unterkategorie']) {
    test('Verschieben und Umbenennen: Sachnummer-Kollision durch $geaendert meldet Abbruch ohne Änderung', () async {
      _doppel.idnummer[6] = 'kat-unter';
      _doppel.idnummer[3] = 'kat-ziel';
      final a = await _stand.mitFreigabe(
        'kategorie_aendern',
        {...beidesArgs(), 'ziel_sammlung': _zweiteSammlung, 'ziel_eltern': 'ZZ Ziel zwei'},
        ja: true,
        waehrenddessen: () {
          if (geaendert == 'Zielkategorie') {
            _doppel.idnummer[3] = 'kat-unter';
          } else {
            _doppel.idnummer[6] = 'kat-ziel';
          }
        },
      );
      expect(a.antwort, startsWith('Abgebrochen, nichts geändert'));
      expect(a.antwort, contains('Sachnummer'));
      expect(a.antwort, isNot(contains('Abweichend:')));
      expect(a.antwort, isNot(contains('Ausgang unklar')));
      expect(_doppel.schreibversuche, isEmpty);
      expect(_doppel.bankVon[5], _sammlung);
      expect(_doppel.bankVon[6], _sammlung);
      expect(_doppel.kategorien[5], 'ZZ Unter');
      expect(_stand.sperren, isEmpty);
    });
  }

  test('Fehler vor dem Senden (Formular lädt nicht): nichts geschrieben, keine Sperre', () async {
    final a = await _stand.mitFreigabe(
      'kategorie_aendern',
      umbenennenArgs(),
      ja: true,
      waehrenddessen: () {
        // Erst nach der erneuten Standprüfung: nicht beim zweiten Lesen, sondern beim Vorbereiten.
        // Ein Fehler beim Laden des Formulars nach Freigabe sperrt nicht.
        _doppel.lesenScheitert.add(kategorieFormular);
      },
    );
    expect(a.antwort, isNot(contains('verified: true')));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Verschieben von Moodle abgelehnt: nicht verified, keine falsche Abweichung, keine Sperre', () async {
    _doppel.ablehnenAb = 1;
    final a = await _stand.mitFreigabe('kategorie_aendern', verschiebenArgs(), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(a.antwort, isNot(contains('Abweichend:')));
    expect(_stand.sperren, isEmpty);
  });

  test('Umbenennen von Moodle abgelehnt: nicht verified, keine falsche Abweichung, keine Sperre', () async {
    _doppel.ablehnenAb = 1;
    final a = await _stand.mitFreigabe('kategorie_aendern', umbenennenArgs(), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(a.antwort, isNot(contains('Abweichend:')));
    expect(_stand.sperren, isEmpty);
  });

  test('Keine Antwort beim Verschieben: Ausgang unklar, gesperrt, zweiter Aufruf blockiert', () async {
    _doppel.ohneAntwortAb = 1;
    final a = await _stand.mitFreigabe('kategorie_aendern', verschiebenArgs(), ja: true);
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, isNot(contains('Nicht wie freigegeben')));
    expect(a.antwort, isNot(contains('Nicht gespeichert')));
    expect(a.antwort, contains('verified: false'));
    expect(_stand.sperren, hasLength(1));

    _doppel.ohneAntwortAb = null;
    final zweiter = await _stand.ohneFreigabe('kategorie_aendern', verschiebenArgs());
    expect(zweiter, contains('Nicht erneut schreiben'));
    expect(_doppel.schreibversuche, hasLength(1));
  });

  test('Eine von mehreren Aktionen scheitert (Verschieben ok, Umbenennen abgelehnt): Teilbericht, keine Sperre',
      () async {
    _doppel.ablehnenAb = 2;
    final a = await _stand.mitFreigabe('kategorie_aendern', beidesArgs(), ja: true);
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, isNot(contains('Ausgang unklar')));
    expect(_doppel.eltern[5], 2);
    expect(_doppel.kategorien[5], 'ZZ Unter');
    expect(_stand.sperren, isEmpty);
  });

  test('Eine von mehreren Aktionen ohne Antwort (Verschieben ok, Umbenennen unklar): Teilbericht, gesperrt', () async {
    _doppel.ohneAntwortAb = 2;
    final a = await _stand.mitFreigabe('kategorie_aendern', beidesArgs(), ja: true);
    erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar]);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Ausgang unklar'));
    expect(a.antwort, isNot(contains('Nicht wie freigegeben')));
    expect(_doppel.eltern[5], 2);
    expect(_stand.sperren, hasLength(1));
  });

  test('Stufe „keine": ohne Freigabe verschoben, in Antwort und Protokoll vermerkt', () async {
    _stand.freigaben.stufe = Bestaetigungen.keine;
    final antwort = await _stand.ohneFreigabe('kategorie_aendern', verschiebenArgs());
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('Ohne Freigabe ausgeführt'));
    expect(_stand.zeilen(Art.schreiben), contains(contains('Ohne Freigabe (Bestätigungen: keine): Kategorie verschieben?')));
    expect(_stand.sperren, isEmpty);
  });
}
