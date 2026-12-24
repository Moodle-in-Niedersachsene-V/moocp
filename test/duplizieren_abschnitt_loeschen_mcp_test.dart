// duplizieren, abschnitt_anlegen und loeschen über MCP gegen das Moodle-Doppel:
// die Falltabelle der Schreibvorgang-Migration (#231, #343), auf der Wurzel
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
    this.sichtbar = true,
    this.beschreibung = '<p>Beschreibung</p>',
    this.istUnterabschnitt = false,
  });

  final int id;
  int nummer;
  String titel;
  bool sichtbar;
  String beschreibung;
  final bool istUnterabschnitt;
  final List<int> cmlist;
}

class _Aktivitaet {
  _Aktivitaet({
    required this.cmid,
    required this.modul,
    required this.name,
    required this.abschnittId,
    this.sichtbar = true,
    this.inhalt = '<p>Inhalt</p>',
    this.unterabschnittId,
  });

  final int cmid;
  final String modul;
  String name;
  int abschnittId;
  bool sichtbar;
  String inhalt;
  final int? unterabschnittId;
}

class _KursAenderungsDoppel extends MoodleDoppel {
  late final List<_Abschnitt> abschnitte;
  late final Map<int, _Aktivitaet> cms;

  /// Whether a copied workshop differs from its original in a setting.
  bool strategieJeKopie = false;
  int _naechsteCmid = 100;
  int _naechsteAbschnittId = 50;
  bool waiseBleibtStehen = false;

  _KursAenderungsDoppel({super.basispfad}) {
    abschnitte = [
      _Abschnitt(id: 1, nummer: 0, titel: 'Allgemeines', cmlist: []),
      _Abschnitt(id: 2, nummer: 1, titel: 'ZZ Abschnitt 1', cmlist: [11, 14]),
      _Abschnitt(id: 3, nummer: 2, titel: 'ZZ Abschnitt 2', cmlist: [12]),
      _Abschnitt(
        id: 4,
        nummer: 3,
        titel: 'ZZ Unterabschnitt',
        cmlist: [15],
        istUnterabschnitt: true,
      ),
    ];
    cms = {
      11: _Aktivitaet(cmid: 11, modul: 'page', name: 'ZZ Seite A', abschnittId: 2, sichtbar: true, inhalt: '<p>Text A</p>'),
      12: _Aktivitaet(cmid: 12, modul: 'page', name: 'ZZ Seite B', abschnittId: 3, sichtbar: false, inhalt: '<p>Text B</p>'),
      14: _Aktivitaet(cmid: 14, modul: 'subsection', name: 'ZZ Unterabschnitt', abschnittId: 2, sichtbar: true, unterabschnittId: 4),
      15: _Aktivitaet(cmid: 15, modul: 'page', name: 'ZZ Kindseite', abschnittId: 4, sichtbar: true, inhalt: '<p>Kind</p>'),
    };

    schreibdienste['core_courseformat_update_course'] = (args) {
      final aktion = args['action'] as String;
      final ids = (args['ids'] as List).cast<int>();
      switch (aktion) {
        case 'cm_duplicate':
          final orig = cms[ids.single]!;
          final zielId = (args['targetsectionid'] as int?) ?? orig.abschnittId;
          final vorCmid = args['targetcmid'] as int?;
          final neueId = _naechsteCmid++;
          final kopie = _Aktivitaet(
            cmid: neueId,
            modul: orig.modul,
            name: '${orig.name} (Kopie)',
            abschnittId: zielId,
            sichtbar: orig.sichtbar,
            inhalt: orig.inhalt,
          );
          cms[neueId] = kopie;
          final ziel = _abschnitt(zielId);
          if (vorCmid != null) {
            final idx = ziel.cmlist.indexOf(vorCmid);
            ziel.cmlist.insert(idx, neueId);
          } else if (args['targetsectionid'] != null) {
            ziel.cmlist.add(neueId);
          } else {
            final idx = ziel.cmlist.indexOf(orig.cmid);
            ziel.cmlist.insert(idx + 1, neueId);
          }
        case 'section_duplicate':
          final orig = _abschnitt(ids.single);
          final neueAbschnittId = _naechsteAbschnittId++;
          final kopierteCms = <int>[];
          for (final cmid in orig.cmlist) {
            final c = cms[cmid]!;
            if (c.unterabschnittId != null) continue;
            final neueCmId = _naechsteCmid++;
            cms[neueCmId] = _Aktivitaet(
              cmid: neueCmId,
              modul: c.modul,
              name: c.name,
              abschnittId: neueAbschnittId,
              sichtbar: c.sichtbar,
              inhalt: c.inhalt,
            );
            kopierteCms.add(neueCmId);
          }
          final kopie = _Abschnitt(
            id: neueAbschnittId,
            nummer: orig.nummer + 1,
            titel: '${orig.titel} (Kopie)',
            cmlist: kopierteCms,
            sichtbar: orig.sichtbar,
            beschreibung: orig.beschreibung,
          );
          final idx = abschnitte.indexOf(orig);
          abschnitte.insert(idx + 1, kopie);
          _nummernAktualisieren();
        case 'section_add':
          final nachId = args['targetsectionid'] as int?;
          final neueId = _naechsteAbschnittId++;
          final neu = _Abschnitt(
            id: neueId,
            nummer: abschnitte.length,
            titel: 'Neues Thema',
            cmlist: [],
            sichtbar: true,
            beschreibung: '',
          );
          if (nachId != null) {
            final idx = abschnitte.indexWhere((a) => a.id == nachId);
            abschnitte.insert(idx + 1, neu);
          } else {
            abschnitte.add(neu);
          }
          _nummernAktualisieren();
        case 'cm_hide':
          for (final id in ids) {
            cms[id]!.sichtbar = false;
          }
        case 'section_hide':
          for (final id in ids) {
            _abschnitt(id).sichtbar = false;
          }
        case 'cm_delete':
          for (final id in ids) {
            final c = cms.remove(id);
            if (c != null) {
              _abschnittOderNull(c.abschnittId)?.cmlist.remove(id);
              if (c.unterabschnittId != null && !waiseBleibtStehen) {
                final unter = _abschnittOderNull(c.unterabschnittId!);
                if (unter != null) {
                  for (final kind in [...unter.cmlist]) {
                    cms.remove(kind);
                  }
                  abschnitte.remove(unter);
                }
              }
            }
          }
        case 'section_delete':
          for (final id in ids) {
            final a = _abschnittOderNull(id);
            if (a != null) {
              for (final cmid in [...a.cmlist]) {
                cms.remove(cmid);
              }
              abschnitte.remove(a);
            }
          }
        default:
          throw StateError('Unerwartete Aktion $aktion');
      }
      return <String, Object?>{};
    };

    seiten['/course/modedit.php'] = (query) {
      final id = int.parse(query['update']!);
      final c = cms[id];
      if (c == null) throw const MoodleFehlerAntwort(404, 'Not found');
      return _modeditFormular(c);
    };

    seiten['/course/editsection.php'] = (query) {
      final id = int.parse(query['id']!);
      final a = _abschnittOderNull(id);
      if (a == null) throw const MoodleFehlerAntwort(404, 'Not found');
      return _editsectionFormular(a);
    };

    formulare['/course/editsection.php'] = SeitenFormular(
      (query, felder) {
        final id = int.parse(felder['id']!.first);
        final a = _abschnitt(id);
        final neuerName = felder['name[value]']?.firstOrNull ?? felder['name']?.firstOrNull;
        if (neuerName != null && neuerName.isNotEmpty) a.titel = neuerName;
        final beschreibung = felder['summary_editor[text]']?.firstOrNull;
        if (beschreibung != null) a.beschreibung = beschreibung;
      },
      ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}',
    );
  }

  _Abschnitt _abschnitt(int id) => abschnitte.firstWhere((a) => a.id == id);
  _Abschnitt? _abschnittOderNull(int id) => abschnitte.where((a) => a.id == id).firstOrNull;

  void _nummernAktualisieren() {
    var nr = 0;
    for (final a in abschnitte) {
      if (!a.istUnterabschnitt) a.nummer = nr++;
    }
  }

  String _modeditFormular(_Aktivitaet c) => '''
<form class="mform" action="$basispfad/course/modedit.php" method="post">
  <input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">
  <input type="hidden" name="course" value="${MoodleDoppel.kurs}">
  <input type="hidden" name="update" value="${c.cmid}">
  <input type="hidden" name="modulename" value="${c.modul}">
  <input type="text" name="name" value="${const HtmlEscape().convert(c.name)}">
  <select name="visible">
    <option value="0"${!c.sichtbar ? ' selected' : ''}>Verborgen</option>
    <option value="1"${c.sichtbar ? ' selected' : ''}>Sichtbar</option>
  </select>
  <textarea name="page[text]">${const HtmlEscape().convert(c.inhalt)}</textarea>
  <input type="hidden" name="page[itemid]" value="10">
  ${c.modul == 'workshop' ? '''
  <div class="row fitem" id="fitem_id_strategy"><label class="col-form-label">Strategie</label>
    <div class="felement" data-fieldtype="text"><input type="text" name="strategy" value="ZZ Wert ${strategieJeKopie ? c.cmid : ''}"></div></div>
  <div class="row fitem" id="fitem_id_instructeditor"><label class="col-form-label">Anleitung</label>
    <div class="felement" data-fieldtype="editor"><textarea name="instructeditor[text]">ZZ Verdeckt</textarea></div></div>''' : ''}
  <input type="submit" name="submitbutton" value="Speichern">
</form>''';

  String _editsectionFormular(_Abschnitt a) => '''
<form class="mform" action="$basispfad/course/editsection.php" method="post">
  <input type="hidden" name="_qf__editsection_form" value="1">
  <input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">
  <input type="hidden" name="course" value="${MoodleDoppel.kurs}">
  <input type="hidden" name="id" value="${a.id}">
  <input type="text" name="name" value="${const HtmlEscape().convert(a.titel)}">
  <textarea name="summary_editor[text]">${const HtmlEscape().convert(a.beschreibung)}</textarea>
  <input type="hidden" name="summary_editor[itemid]" value="20">
  <input type="submit" name="submitbutton" value="Speichern">
</form>''';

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
                if (a.istUnterabschnitt) 'component': 'mod_subsection',
              },
          ],
          'cm': [
            for (final c in cms.values)
              {
                'id': c.cmid,
                'module': c.modul,
                'name': c.name,
                'visible': c.sichtbar ? 1 : 0,
                'sectionid': c.abschnittId,
                if (c.unterabschnittId != null) 'delegatesectionid': c.unterabschnittId,
              },
          ],
        });
  }
}

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () {
      _duplizierenTests(basispfad);
      _abschnittAnlegenTests(basispfad);
      _loeschenTests(basispfad);
    });
  }
}

void _duplizierenTests(String basispfad) {
  group('duplizieren', () {
    late _KursAenderungsDoppel doppel;
    late SchreibPruefstand stand;

    setUp(() async {
      doppel = _KursAenderungsDoppel(basispfad: basispfad);
      stand = await SchreibPruefstand.starten(doppel, stufe: Bestaetigungen.alle);
    });

    tearDown(() => stand.stoppen());

    test('Freigabe abgelehnt: einheitlicher Text, nichts geschrieben, keine Sperre', () async {
      final a = await stand.mitFreigabe(
        'duplizieren',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
        ja: false,
      );
      expect(a.antwort, abgelehnt);
      expect(doppel.schreibversuche, isEmpty);
      expect(doppel.cms.containsKey(100), isFalse);
      expect(stand.sperren, isEmpty);
    });

    test('freigegeben, geschrieben und zurückgelesen (Aktivität und Abschnitt, Kopie verborgen)', () async {
      final cm = await stand.mitFreigabe(
        'duplizieren',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
        ja: true,
      );
      expect(cm.antwort, contains('verified: true'));
      expect(cm.antwort, contains('verborgen'));
      expect(doppel.cms[100], isNotNull);
      expect(doppel.cms[100]!.sichtbar, isFalse);
      expect(stand.sperren, isEmpty);

      final sec = await stand.mitFreigabe(
        'duplizieren',
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 3, 'name': 'ZZ Abschnitt 2'},
        ja: true,
      );
      expect(sec.antwort, contains('verified: true'));
      expect(sec.antwort, contains('verborgen'));
      expect(doppel._abschnittOderNull(50), isNotNull);
      expect(doppel._abschnitt(50).sichtbar, isFalse);
      expect(stand.sperren, isEmpty);
    });

    test('Art ohne Beschreibung: Einstellungen verglichen ohne Wert, Texte als nicht geprüft genannt (E50)', () async {
      doppel.cms[12] = _Aktivitaet(cmid: 12, modul: 'workshop', name: 'ZZ Workshop', abschnittId: 3);
      const aufruf = {'kurs': MoodleDoppel.kurs, 'cmid': 12, 'name': 'ZZ Workshop'};
      final gleich = await stand.mitFreigabe('duplizieren', aufruf, ja: true);
      expect(gleich.antwort, allOf(contains('verified: true'), contains('Nicht geprüft: Anleitung')));
      doppel.strategieJeKopie = true;
      final anders = await stand.mitFreigabe('duplizieren', aufruf, ja: true);
      expect(anders.antwort, allOf(contains('verified: false'), contains('Einstellung Strategie')));
      expect(anders.antwort, isNot(matches(RegExp('ZZ Wert|ZZ Verdeckt'))));
    });

    test('Stand während der Freigabe geändert: bricht ab, schreibt nichts, keine Sperre', () async {
      final a = await stand.mitFreigabe(
        'duplizieren',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
        ja: true,
        waehrenddessen: () => doppel.cms[11]!.name = 'ZZ Umbenannt',
      );
      expect(a.antwort, contains('Seit der Freigabe hat sich in Moodle etwas geändert'));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Fehler vor dem Senden (Lesen scheitert): nichts geschrieben, keine Sperre', () async {
      doppel.lesenScheitert.add('core_courseformat_get_state');
      final antwort = await stand.ohneFreigabe(
        'duplizieren',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
      );
      expect(antwort, isNot(contains('verified: true')));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Moodle lehnt ab: verified false, keine Sperre, keine falsche Abweichung', () async {
      doppel.ablehnenAb = 1;
      final a = await stand.mitFreigabe(
        'duplizieren',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ursache'));
      expect(a.antwort, isNot(contains('Abweichend:')));
      expect(a.antwort, isNot(contains('Ausgang unklar')));
      expect(stand.sperren, isEmpty);
    });

    test('ohne Antwort: sperrt Kurs, kein Widerspruch, Folgeaufruf vor Freigabe blockiert', () async {
      doppel.ohneAntwortAb = 1;
      final a = await stand.mitFreigabe(
        'duplizieren',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ausgang unklar'));
      expect(a.antwort, isNot(contains('Nicht dupliziert')));
      expect(stand.sperren, hasLength(1));
      expect(stand.sperren.single.ziel, 'kurs:course=${MoodleDoppel.kurs}');

      final blockiert = await stand.ohneFreigabe(
        'duplizieren',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
      );
      expect(blockiert, contains('Ausgang unklar'));
      expect(doppel.schreibversuche, hasLength(1));
    });

    test('eine von mehreren Aktionen scheitert (Duplizieren + Verbergen abgelehnt): Teilbericht, keine Sperre',
        () async {
      doppel.ablehnenAb = 2;
      final a = await stand.mitFreigabe(
        'duplizieren',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
      expect(doppel.cms[100]!.sichtbar, isTrue);
      expect(stand.sperren, isEmpty);
    });

    test('eine von mehreren Aktionen ohne Antwort (Duplizieren + Verbergen bricht ab): sperrt Kurs', () async {
      doppel.ohneAntwortAb = 2;
      final a = await stand.mitFreigabe(
        'duplizieren',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ausgang unklar'));
      erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar]);
      expect(stand.sperren, hasLength(1));
      expect(stand.sperren.single.ziel, 'kurs:course=${MoodleDoppel.kurs}');
    });

    test('Stufe „keine“: dupliziert ohne Freigabe und vermerkt es im Protokoll', () async {
      stand.freigaben.stufe = Bestaetigungen.keine;
      final antwort = await stand.ohneFreigabe(
        'duplizieren',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
      );
      expect(antwort, contains('verified: true'));
      expect(antwort, contains('Ohne Freigabe'));
      expect(doppel.cms[100]!.sichtbar, isFalse);
      expect(stand.zeilen(Art.schreiben).join('\n'), contains('Ohne Freigabe'));
      expect(stand.sperren, isEmpty);
    });
  });
}

void _abschnittAnlegenTests(String basispfad) {
  group('abschnitt_anlegen', () {
    late _KursAenderungsDoppel doppel;
    late SchreibPruefstand stand;

    setUp(() async {
      doppel = _KursAenderungsDoppel(basispfad: basispfad);
      stand = await SchreibPruefstand.starten(doppel, stufe: Bestaetigungen.alle);
    });

    tearDown(() => stand.stoppen());

    test('Freigabe abgelehnt: einheitlicher Text, nichts geschrieben, keine Sperre', () async {
      final a = await stand.mitFreigabe(
        'abschnitt_anlegen',
        {'kurs': MoodleDoppel.kurs, 'name': 'ZZ Neu'},
        ja: false,
      );
      expect(a.antwort, abgelehnt);
      expect(doppel.schreibversuche, isEmpty);
      expect(doppel._abschnittOderNull(50), isNull);
      expect(stand.sperren, isEmpty);
    });

    test('freigegeben, geschrieben und zurückgelesen (verborgen als Standard und sichtbar)', () async {
      final verborgen = await stand.mitFreigabe(
        'abschnitt_anlegen',
        {'kurs': MoodleDoppel.kurs, 'name': 'ZZ Neu Verborgen', 'nach_abschnitt_id': 2},
        ja: true,
      );
      expect(verborgen.antwort, contains('verified: true'));
      expect(verborgen.antwort, contains('verborgen'));
      expect(doppel._abschnitt(50).titel, 'ZZ Neu Verborgen');
      expect(doppel._abschnitt(50).sichtbar, isFalse);
      expect(stand.sperren, isEmpty);

      final sichtbar = await stand.mitFreigabe(
        'abschnitt_anlegen',
        {'kurs': MoodleDoppel.kurs, 'name': 'ZZ Neu Sichtbar', 'sichtbar': true},
        ja: true,
      );
      expect(sichtbar.antwort, contains('verified: true'));
      expect(sichtbar.antwort, contains('SICHTBAR'));
      expect(doppel._abschnitt(51).titel, 'ZZ Neu Sichtbar');
      expect(doppel._abschnitt(51).sichtbar, isTrue);
      expect(stand.sperren, isEmpty);
    });

    test('Stand während der Freigabe geändert: bricht ab, schreibt nichts, keine Sperre', () async {
      final a = await stand.mitFreigabe(
        'abschnitt_anlegen',
        {'kurs': MoodleDoppel.kurs, 'name': 'ZZ Neu', 'nach_abschnitt_id': 2},
        ja: true,
        waehrenddessen: () => doppel._abschnitt(2).titel = 'ZZ Geändert',
      );
      expect(a.antwort, contains('Seit der Freigabe hat sich in Moodle etwas geändert'));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Fehler vor dem Senden (Lesen scheitert): nichts geschrieben, keine Sperre', () async {
      doppel.lesenScheitert.add('core_courseformat_get_state');
      final antwort = await stand.ohneFreigabe(
        'abschnitt_anlegen',
        {'kurs': MoodleDoppel.kurs, 'name': 'ZZ Neu'},
      );
      expect(antwort, isNot(contains('verified: true')));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Moodle lehnt ab: verified false, keine Sperre, keine falsche Abweichung', () async {
      doppel.ablehnenAb = 1;
      final a = await stand.mitFreigabe(
        'abschnitt_anlegen',
        {'kurs': MoodleDoppel.kurs, 'name': 'ZZ Neu'},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ursache'));
      expect(a.antwort, isNot(contains('Abweichend:')));
      expect(a.antwort, isNot(contains('Ausgang unklar')));
      expect(stand.sperren, isEmpty);
    });

    test('ohne Antwort: sperrt Kurs, kein Widerspruch, Folgeaufruf vor Freigabe blockiert', () async {
      doppel.ohneAntwortAb = 1;
      final a = await stand.mitFreigabe(
        'abschnitt_anlegen',
        {'kurs': MoodleDoppel.kurs, 'name': 'ZZ Neu'},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ausgang unklar'));
      expect(a.antwort, isNot(contains('Nicht angelegt')));
      expect(stand.sperren, hasLength(1));
      expect(stand.sperren.single.ziel, 'kurs:course=${MoodleDoppel.kurs}');

      final blockiert = await stand.ohneFreigabe(
        'abschnitt_anlegen',
        {'kurs': MoodleDoppel.kurs, 'name': 'ZZ Neu'},
      );
      expect(blockiert, contains('Ausgang unklar'));
      expect(doppel.schreibversuche, hasLength(1));
    });

    test('eine von mehreren Aktionen scheitert (Anlegen + Verbergen, Formular abgelehnt): Teilbericht, keine Sperre',
        () async {
      doppel.ablehnenAb = 3;
      final a = await stand.mitFreigabe(
        'abschnitt_anlegen',
        {'kurs': MoodleDoppel.kurs, 'name': 'ZZ Neu'},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      erwarteStatusJeAktion(
        a.antwort,
        [AktionsStatus.ausgefuehrt, AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert],
      );
      expect(a.antwort, contains('Nicht noch einmal anlegen'));
      expect(doppel._abschnitt(50).sichtbar, isFalse);
      expect(stand.sperren, isEmpty);
    });

    test('eine von mehreren Aktionen ohne Antwort (Anlegen + Verbergen, Formular bricht ab): sperrt Kurs', () async {
      doppel.ohneAntwortAb = 3;
      final a = await stand.mitFreigabe(
        'abschnitt_anlegen',
        {'kurs': MoodleDoppel.kurs, 'name': 'ZZ Neu'},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ausgang unklar'));
      erwarteStatusJeAktion(
        a.antwort,
        [AktionsStatus.ausgefuehrt, AktionsStatus.ausgefuehrt, AktionsStatus.unklar],
      );
      expect(stand.sperren, hasLength(1));
      expect(stand.sperren.single.ziel, 'kurs:course=${MoodleDoppel.kurs}');
    });

    test('Stufe „keine“: legt ohne Freigabe an und vermerkt es im Protokoll', () async {
      stand.freigaben.stufe = Bestaetigungen.keine;
      final antwort = await stand.ohneFreigabe(
        'abschnitt_anlegen',
        {'kurs': MoodleDoppel.kurs, 'name': 'ZZ Neu'},
      );
      expect(antwort, contains('verified: true'));
      expect(antwort, contains('Ohne Freigabe'));
      expect(doppel._abschnitt(50).titel, 'ZZ Neu');
      expect(doppel._abschnitt(50).sichtbar, isFalse);
      expect(stand.zeilen(Art.schreiben).join('\n'), contains('Ohne Freigabe'));
      expect(stand.sperren, isEmpty);
    });
  });
}

void _loeschenTests(String basispfad) {
  group('loeschen', () {
    late _KursAenderungsDoppel doppel;
    late SchreibPruefstand stand;

    setUp(() async {
      doppel = _KursAenderungsDoppel(basispfad: basispfad);
      stand = await SchreibPruefstand.starten(doppel);
    });

    tearDown(() => stand.stoppen());

    test('Freigabe abgelehnt: einheitlicher Text, nichts geschrieben, keine Sperre', () async {
      final a = await stand.mitFreigabe(
        'loeschen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
        ja: false,
      );
      expect(a.antwort, abgelehnt);
      expect(doppel.schreibversuche, isEmpty);
      expect(doppel.cms.containsKey(11), isTrue);
      expect(stand.sperren, isEmpty);
    });

    test('freigegeben, geschrieben und zurückgelesen (Aktivität und Abschnitt)', () async {
      final cm = await stand.mitFreigabe(
        'loeschen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
        ja: true,
      );
      expect(cm.antwort, contains('verified: true'));
      expect(doppel.cms.containsKey(11), isFalse);
      expect(stand.sperren, isEmpty);

      final sec = await stand.mitFreigabe(
        'loeschen',
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 3, 'name': 'ZZ Abschnitt 2'},
        ja: true,
      );
      expect(sec.antwort, contains('verified: true'));
      expect(doppel._abschnittOderNull(3), isNull);
      expect(stand.sperren, isEmpty);
    });

    test('Stand während der Freigabe geändert: bricht ab, schreibt nichts, keine Sperre', () async {
      final a = await stand.mitFreigabe(
        'loeschen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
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
        'loeschen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
      );
      expect(antwort, isNot(contains('verified: true')));
      expect(doppel.schreibversuche, isEmpty);
      expect(stand.sperren, isEmpty);
    });

    test('Moodle lehnt ab: verified false, keine Sperre, keine falsche Abweichung', () async {
      doppel.ablehnenAb = 1;
      final a = await stand.mitFreigabe(
        'loeschen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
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
        'loeschen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ausgang unklar'));
      expect(a.antwort, isNot(contains('Nicht gelöscht')));
      expect(stand.sperren, hasLength(1));
      expect(stand.sperren.single.ziel, '/course/modedit.php?update=11');

      final blockiert = await stand.ohneFreigabe(
        'loeschen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
      );
      expect(blockiert, contains('Ausgang unklar'));
      expect(doppel.schreibversuche, hasLength(1));
    });

    test('ohne Antwort beim Löschen eines Abschnitts: sperrt Abschnitt', () async {
      doppel.ohneAntwortAb = 1;
      final a = await stand.mitFreigabe(
        'loeschen',
        {'kurs': MoodleDoppel.kurs, 'abschnitt_id': 3, 'name': 'ZZ Abschnitt 2'},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ausgang unklar'));
      expect(a.antwort, isNot(contains('Nicht gelöscht')));
      expect(stand.sperren, hasLength(1));
      expect(stand.sperren.single.ziel, '/course/editsection.php?id=3');
    });

    test('eine von mehreren Aktionen scheitert (Unterabschnitt + verwaisten Abschnitt nachlöschen abgelehnt): Teilbericht, keine Sperre',
        () async {
      doppel.waiseBleibtStehen = true;
      doppel.ablehnenAb = 2;
      final a = await stand.mitFreigabe(
        'loeschen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 14, 'name': 'ZZ Unterabschnitt'},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.gescheitert]);
      expect(doppel.cms.containsKey(14), isFalse);
      expect(doppel._abschnittOderNull(4), isNotNull);
      expect(stand.sperren, isEmpty);
    });

    test('eine von mehreren Aktionen ohne Antwort (Unterabschnitt + Nachlöschen bricht ab): sperrt Aktivität',
        () async {
      doppel.waiseBleibtStehen = true;
      doppel.ohneAntwortAb = 2;
      final a = await stand.mitFreigabe(
        'loeschen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 14, 'name': 'ZZ Unterabschnitt'},
        ja: true,
      );
      expect(a.antwort, contains('verified: false'));
      expect(a.antwort, contains('Ausgang unklar'));
      erwarteStatusJeAktion(a.antwort, [AktionsStatus.ausgefuehrt, AktionsStatus.unklar]);
      expect(stand.sperren, hasLength(1));
      expect(stand.sperren.single.ziel, '/course/modedit.php?update=14');
    });

    test('Stufe „keine“: löscht normale Aktivität ohne Freigabe und vermerkt es im Protokoll', () async {
      stand.freigaben.stufe = Bestaetigungen.keine;
      final antwort = await stand.ohneFreigabe(
        'loeschen',
        {'kurs': MoodleDoppel.kurs, 'cmid': 11, 'name': 'ZZ Seite A'},
      );
      expect(antwort, contains('verified: true'));
      expect(antwort, contains('Ohne Freigabe'));
      expect(doppel.cms.containsKey(11), isFalse);
      expect(stand.zeilen(Art.schreiben).join('\n'), contains('Ohne Freigabe'));
      expect(stand.sperren, isEmpty);
    });
  });
}
