// verschieben und sichtbarkeit_setzen über MCP gegen das Moodle-Doppel:
// die Falltabelle der Schreibvorgang-Migration (#231, #342), auf der Wurzel
// und unter einem Basispfad.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

class _Abschnitt {
  _Abschnitt({
    required this.id,
    required this.nummer,
    required this.titel,
    required this.cmlist,
  });

  final int id;
  final int nummer;
  String titel;
  bool sichtbar = true;
  final List<int> cmlist;
}

class _Aktivitaet {
  _Aktivitaet({
    required this.cmid,
    required this.name,
    required this.abschnittId,
    this.sichtbar = true,
    this.einzug = 0,
  });

  final int cmid;
  String name;
  int abschnittId;
  bool sichtbar;
  bool stealth = false;
  int einzug;
}

class _KursStrukturDoppel extends MoodleDoppel {
  late final List<_Abschnitt> abschnitte;
  late final Map<int, _Aktivitaet> cms;
  final Map<int, ({bool sichtbar, bool stealth})> _vorherSichtbar = {};
  ({bool sichtbar, bool stealth})? cmShowInVerborgenemAbschnitt;

  _KursStrukturDoppel({super.basispfad}) {
    abschnitte = [
      _Abschnitt(id: 1, nummer: 0, titel: 'Allgemeines', cmlist: []),
      _Abschnitt(id: 2, nummer: 1, titel: 'ZZ Abschnitt 1', cmlist: [11, 12]),
      _Abschnitt(id: 3, nummer: 2, titel: 'ZZ Abschnitt 2', cmlist: [13]),
    ];
    cms = {
      11: _Aktivitaet(cmid: 11, name: 'ZZ Seite A', abschnittId: 2, sichtbar: true, einzug: 0),
      12: _Aktivitaet(cmid: 12, name: 'ZZ Seite B', abschnittId: 2, sichtbar: false, einzug: 0),
      13: _Aktivitaet(cmid: 13, name: 'ZZ Seite C', abschnittId: 3, sichtbar: true, einzug: 1),
    };

    schreibdienste['core_courseformat_update_course'] = (args) {
      final aktion = args['action'] as String;
      final ids = (args['ids'] as List).cast<int>();
      switch (aktion) {
        case 'cm_hide':
          for (final id in ids) {
            cms[id]!
              ..sichtbar = false
              ..stealth = false;
          }
        case 'cm_show':
          for (final id in ids) {
            final c = cms[id]!;
            final a = _abschnitt(c.abschnittId);
            if (!a.sichtbar && cmShowInVerborgenemAbschnitt != null) {
              c
                ..sichtbar = cmShowInVerborgenemAbschnitt!.sichtbar
                ..stealth = cmShowInVerborgenemAbschnitt!.stealth;
            } else {
              c
                ..sichtbar = true
                ..stealth = false;
            }
          }
        case 'cm_stealth':
          for (final id in ids) {
            cms[id]!
              ..sichtbar = true
              ..stealth = true;
          }
        case 'section_hide':
          final a = _abschnitt(ids.single);
          a.sichtbar = false;
          for (final id in a.cmlist) {
            final c = cms[id]!;
            _vorherSichtbar[id] = (sichtbar: c.sichtbar, stealth: c.stealth);
            c
              ..sichtbar = false
              ..stealth = false;
          }
        case 'section_show':
          final a = _abschnitt(ids.single);
          a.sichtbar = true;
          for (final id in a.cmlist) {
            final c = cms[id]!;
            final davor = _vorherSichtbar[id] ?? (sichtbar: true, stealth: false);
            c
              ..sichtbar = davor.sichtbar
              ..stealth = false;
          }
        case 'cm_move':
          final cmid = ids.single;
          final zielAbschnittId = args['targetsectionid'] as int;
          final vorCmid = args['targetcmid'] as int?;
          final c = cms[cmid]!;
          _abschnitt(c.abschnittId).cmlist.remove(cmid);
          final ziel = _abschnitt(zielAbschnittId);
          if (vorCmid != null) {
            final i = ziel.cmlist.indexOf(vorCmid);
            ziel.cmlist.insert(i, cmid);
          } else {
            ziel.cmlist.add(cmid);
          }
          c.abschnittId = zielAbschnittId;
        case 'cm_moveright':
          final c = cms[ids.single]!;
          c.einzug = (c.einzug + 1).clamp(0, 1);
        case 'cm_moveleft':
          final c = cms[ids.single]!;
          c.einzug = (c.einzug - 1).clamp(0, 1);
        case 'section_move_after':
          final a = _abschnitt(ids.single);
          final hinterId = args['targetsectionid'] as int;
          abschnitte.remove(a);
          final idx = abschnitte.indexWhere((x) => x.id == hinterId);
          abschnitte.insert(idx + 1, a);
        default:
          throw StateError('Unerwartete Aktion $aktion');
      }
      return <String, Object?>{};
    };
  }

  _Abschnitt _abschnitt(int id) => abschnitte.firstWhere((a) => a.id == id);

  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode({
          'course': {
            'sectionlist': [for (final a in abschnitte) '${a.id}'],
          },
          'section': [
            for (final a in abschnitte)
              {
                'id': a.id,
                'number': a.nummer,
                'title': a.titel,
                'visible': a.sichtbar ? 1 : 0,
                'cmlist': a.cmlist,
              },
          ],
          'cm': [
            for (final c in cms.values)
              {
                'id': c.cmid,
                'module': 'page',
                'name': c.name,
                'visible': c.sichtbar ? 1 : 0,
                'stealth': c.stealth,
                'indent': c.einzug,
                'sectionid': c.abschnittId,
              },
          ],
        });
  }
}

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      _sichtbarkeitTests(basispfad);
      _verschiebenTests(basispfad);
    });
  }
}

void _sichtbarkeitTests(String basispfad) {
  group('sichtbarkeit_setzen', () {
    late _KursStrukturDoppel doppel;
    late SchreibPruefstand stand;

    setUp(() async {
      doppel = _KursStrukturDoppel(basispfad: basispfad);
      stand = await SchreibPruefstand.starten(doppel);
    });

    tearDown(() => stand.stoppen());

    test('Freigabe abgelehnt: einheitlicher Text, nichts geschrieben, keine Sperre', () async {
      final a = await stand.mitFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'sichtbar': false},
        ja: false,
      );
      expect(a.antwort, abgelehnt);
      expect(doppel.schreibversuche, isEmpty);
      expect(doppel.cms[11]!.sichtbar, isTrue);
      expect(stand.sperren, isEmpty);
    });

    test('freigegeben, geschrieben und zurückgelesen (Aktivität und Abschnitt)', () async {
      final cm = await stand.mitFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'sichtbar': false},
        ja: true,
      );
      expect(cm.antwort, contains('verified: true'));
      expect(cm.antwort, contains('verborgen'));
      expect(doppel.cms[11]!.sichtbar, isFalse);
      expect(stand.sperren, isEmpty);

      final sec = await stand.mitFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 2, 'name': 'ZZ Abschnitt 1', 'sichtbar': false},
        ja: true,
      );
      expect(sec.antwort, contains('verified: true'));
      expect(sec.antwort, contains('verborgen'));
      expect(doppel._abschnitt(2).sichtbar, isFalse);
      expect(stand.sperren, isEmpty);
    });

    test('Stand während der Freigabe geändert: bricht ab, schreibt nichts, keine Sperre', () async {
      final a = await stand.mitFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'sichtbar': false},
        ja: true,
        waehrenddessen: () => doppel.cms[11]!.sichtbar = false,
      );
      expect(a.antwort, contains('Seit der Freigabe hat sich in Moodle etwas geändert'));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Fehler vor dem Senden (Lesen scheitert): nichts geschrieben, keine Sperre', () async {
      doppel.lesenScheitert.add('core_courseformat_get_state');
      final antwort = await stand.ohneFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'sichtbar': false},
      );
      expect(antwort, isNot(contains('verified: true')));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Moodle lehnt ab: verified false, keine Sperre, keine falsche Abweichung', () async {
      doppel.ablehnenAb = 1;
      final a = await stand.mitFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'sichtbar': false},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ursache:'));
      expect(a.antwort, isNot(contains('Abweichend:')));
      expect(a.antwort, isNot(contains('Ausgang unklar')));
      expect(stand.sperren, isEmpty);
    });

    test('ohne Antwort: sperrt Aktivität, kein Widerspruch, Folgeaufruf vor Freigabe blockiert', () async {
      doppel.ohneAntwortAb = 1;
      final a = await stand.mitFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'sichtbar': false},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ausgang unklar'));
      expect(a.antwort, isNot(contains('Nicht geändert')));
      expect(stand.sperren, hasLength(1));
      expect(stand.sperren.single.ziel, '/course/modedit.php?update=11');

      final blockiert = await stand.ohneFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'sichtbar': false},
      );
      expect(blockiert, contains('Ausgang unklar'));
      expect(doppel.schreibversuche, hasLength(1));
    });

    test('eine von mehreren Aktionen scheitert (Abschnitt zeigen + cm_stealth abgelehnt): Teilbericht, keine Sperre',
        () async {
      doppel.cms[11]!
        ..sichtbar = true
        ..stealth = true;
      final weg = await stand.mitFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 2, 'name': 'ZZ Abschnitt 1', 'sichtbar': false},
        ja: true,
      );
      expect(weg.antwort, contains('verified: true'));
      doppel.schreibversuche.clear();

      doppel.ablehnenAb = 2;
      final da = await stand.mitFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 2, 'name': 'ZZ Abschnitt 1', 'sichtbar': true},
        ja: true,
      );
      expect(da.antwort, contains('verified: false'));
      erwarteStatusJeAktion(da.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
      expect(stand.sperren, isEmpty);
    });

    test('eine von mehreren Aktionen ohne Antwort (Abschnitt zeigen + cm_stealth bricht ab): sperrt Abschnitt',
        () async {
      doppel.cms[11]!
        ..sichtbar = true
        ..stealth = true;
      await stand.mitFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 2, 'name': 'ZZ Abschnitt 1', 'sichtbar': false},
        ja: true,
      );
      doppel.schreibversuche.clear();

      doppel.ohneAntwortAb = 2;
      final da = await stand.mitFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 2, 'name': 'ZZ Abschnitt 1', 'sichtbar': true},
        ja: true,
      );
      expect(da.antwort, contains('verified: false'));
      expect(da.antwort, contains('Ausgang unklar'));
      erwarteStatusJeAktion(da.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar]);
      expect(stand.sperren, hasLength(1));
      expect(stand.sperren.single.ziel, '/course/editsection.php?id=2');
    });

    test('Stufe „keine“: schreibt ohne Freigabe und vermerkt es im Protokoll', () async {
      stand.freigaben.stufe = Bestaetigungen.keine;
      final antwort = await stand.ohneFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'sichtbar': false},
      );
      expect(antwort, contains('verified: true'));
      expect(antwort, contains('Ohne Freigabe'));
      expect(doppel.cms[11]!.sichtbar, isFalse);
      expect(stand.zeilen(Art.schreiben).join('\n'), contains('Ohne Freigabe'));
      expect(stand.sperren, isEmpty);
    });

    test('Aktivität in verborgenem Abschnitt sichtbar machen: Hinweis in Freigabe und Grund in Antwort (#382)',
        () async {
      doppel._abschnitt(2).sichtbar = false;
      doppel.cmShowInVerborgenemAbschnitt = (sichtbar: true, stealth: true);

      final a = await stand.mitFreigabe(
        'sichtbarkeit_setzen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 12, 'name': 'ZZ Seite B', 'sichtbar': true},
        ja: true,
      );
      expect(a.anfrage.punkte.join(' '), contains('Abschnitt „ZZ Abschnitt 1" ist verborgen'));
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Abschnitt „ZZ Abschnitt 1" (id 2) ist verborgen'));
      expect(stand.sperren, isEmpty);
    });
  });
}

void _verschiebenTests(String basispfad) {
  group('verschieben', () {
    late _KursStrukturDoppel doppel;
    late SchreibPruefstand stand;

    setUp(() async {
      doppel = _KursStrukturDoppel(basispfad: basispfad);
      stand = await SchreibPruefstand.starten(doppel);
    });

    tearDown(() => stand.stoppen());

    test('Freigabe abgelehnt: einheitlicher Text, nichts geschrieben, keine Sperre', () async {
      final a = await stand.mitFreigabe(
        'verschieben',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'ziel_abschnitt_id': 3},
        ja: false,
      );
      expect(a.antwort, abgelehnt);
      expect(doppel.schreibversuche, isEmpty);
      expect(doppel.cms[11]!.abschnittId, 2);
      expect(stand.sperren, isEmpty);
    });

    test('freigegeben, geschrieben und zurückgelesen (Aktivität und Abschnitt)', () async {
      final cm = await stand.mitFreigabe(
        'verschieben',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'ziel_abschnitt_id': 3, 'vor_cmid': 13},
        ja: true,
      );
      expect(cm.antwort, contains('verified: true'));
      expect(doppel._abschnitt(3).cmlist, [11, 13]);
      expect(stand.sperren, isEmpty);

      final sec = await stand.mitFreigabe(
        'verschieben',
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 2, 'name': 'ZZ Abschnitt 1', 'nach_abschnitt_id': 3},
        ja: true,
      );
      expect(sec.antwort, contains('verified: true'));
      expect(doppel.abschnitte.map((a) => a.id).toList(), [1, 3, 2]);
      expect(stand.sperren, isEmpty);
    });

    test('Stand während der Freigabe geändert: bricht ab, schreibt nichts, keine Sperre', () async {
      final a = await stand.mitFreigabe(
        'verschieben',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'ziel_abschnitt_id': 3},
        ja: true,
        waehrenddessen: () => doppel.cms[11]!.name = 'ZZ Geändert',
      );
      expect(a.antwort, contains('Seit der Freigabe hat sich in Moodle etwas geändert'));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Fehler vor dem Senden (Lesen scheitert): nichts geschrieben, keine Sperre', () async {
      doppel.lesenScheitert.add('core_courseformat_get_state');
      final antwort = await stand.ohneFreigabe(
        'verschieben',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'ziel_abschnitt_id': 3},
      );
      expect(antwort, isNot(contains('verified: true')));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Moodle lehnt ab: verified false, keine Sperre, keine falsche Abweichung', () async {
      doppel.ablehnenAb = 1;
      final a = await stand.mitFreigabe(
        'verschieben',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'ziel_abschnitt_id': 3},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ursache:'));
      expect(a.antwort, isNot(contains('Abweichend:')));
      expect(a.antwort, isNot(contains('Ausgang unklar')));
      expect(stand.sperren, isEmpty);
    });

    test('ohne Antwort: sperrt Kurs, kein Widerspruch, Folgeaufruf vor Freigabe blockiert', () async {
      doppel.ohneAntwortAb = 1;
      final a = await stand.mitFreigabe(
        'verschieben',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'ziel_abschnitt_id': 3},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ausgang unklar'));
      expect(a.antwort, isNot(contains('Nicht verschoben')));
      expect(stand.sperren, hasLength(1));
      expect(stand.sperren.single.ziel, 'kurs:course=${MoodleDoppel.kurs}');

      final blockiert = await stand.ohneFreigabe(
        'verschieben',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'ziel_abschnitt_id': 3},
      );
      expect(blockiert, contains('Ausgang unklar'));
      expect(doppel.schreibversuche, hasLength(1));
    });

    test('eine von mehreren Aktionen scheitert (Verschieben + Einrückung abgelehnt): Teilbericht, keine Sperre',
        () async {
      doppel.ablehnenAb = 2;
      final a = await stand.mitFreigabe(
        'verschieben',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'ziel_abschnitt_id': 3, 'einrueckung': 1},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
      expect(doppel.cms[11]!.abschnittId, 3);
      expect(doppel.cms[11]!.einzug, 0);
      expect(stand.sperren, isEmpty);
    });

    test('eine von mehreren Aktionen ohne Antwort (Verschieben + Einrückung bricht ab): sperrt Kurs', () async {
      doppel.ohneAntwortAb = 2;
      final a = await stand.mitFreigabe(
        'verschieben',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'ziel_abschnitt_id': 3, 'einrueckung': 1},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ausgang unklar'));
      erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar]);
      expect(stand.sperren, hasLength(1));
      expect(stand.sperren.single.ziel, 'kurs:course=${MoodleDoppel.kurs}');
    });

    test('Stufe „keine“: verschiebt ohne Freigabe und vermerkt es im Protokoll', () async {
      stand.freigaben.stufe = Bestaetigungen.keine;
      final antwort = await stand.ohneFreigabe(
        'verschieben',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A', 'ziel_abschnitt_id': 3},
      );
      expect(antwort, contains('verified: true'));
      expect(antwort, contains('Ohne Freigabe'));
      expect(doppel.cms[11]!.abschnittId, 3);
      expect(stand.zeilen(Art.schreiben).join('\n'), contains('Ohne Freigabe'));
      expect(stand.sperren, isEmpty);
    });
  });
}
