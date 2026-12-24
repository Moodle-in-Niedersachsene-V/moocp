// Activities moocp has no description for (E50, #650): `aendern` changes name and
// group mode through Moodle's single-value actions, the settings form is never
// saved, and of unchecked fields only the label leaves the app.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/protokoll.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _forum = 30;
const _bbb = 31;
const _name = 'ZZ Forum';

const _modi = ['Keine Gruppen', 'Getrennte Gruppen', 'Sichtbare Gruppen'];

String _zeile(String id, String label, String typ, String inhalt) =>
    '<div class="row fitem" id="fitem_id_$id"><label class="col-form-label">$label</label>'
    '<div class="felement" data-fieldtype="$typ">$inhalt</div></div>';

/// How the form shows the group mode: the select, frozen by the course, or
/// not at all (no group support).
enum _Gruppen { waehlbar, erzwungen, keine }

class _Doppel extends MoodleDoppel {
  _Doppel() {
    aktivitaet(_forum, 'glossary', _name);
    aktivitaet(_bbb, 'bigbluebuttonbn', 'ZZ Konferenz');
    gruppenmodus[_forum] = 0;
    gruppenmodus[_bbb] = 0;
    modeditZusatz[_forum] = () => _felder(_forum);
    modeditZusatz[_bbb] = () => _felder(_bbb);
    schreibdienste['core_update_inplace_editable'] = (args) {
      argumente.add(args);
      umbenennen(int.parse('${args['itemid']}'), '${args['value']}');
      return {'displayvalue': '${args['value']}'};
    };
    schreibdienste['core_courseformat_update_course'] = (args) {
      argumente.add(args);
      final modus = const {'cm_nogroups': 0, 'cm_separategroups': 1, 'cm_visiblegroups': 2}[args['action']]!;
      gruppenmodus[(args['ids'] as List).single as int] = modus;
      return jsonEncode([]);
    };
    formulare['/course/modedit.php'] = SeitenFormular((_, _) => formularGespeichert++);
  }

  _Gruppen gruppen = _Gruppen.waehlbar;
  int formularGespeichert = 0;
  final argumente = <Map<String, Object?>>[];

  String _felder(int cmid) {
    final modus = gruppenmodus[cmid] ?? 0;
    final auswahl = '<select name="groupmode" id="id_groupmode">'
        '${[for (final (i, t) in _modi.indexed) '<option value="$i"${i == modus ? ' selected' : ''}>$t</option>'].join()}</select>';
    return [
      _zeile('name', 'Name', 'text', '<input type="text" name="name" id="id_name" value="${aktivitaeten[cmid]!.name}">'),
      switch (gruppen) {
        _Gruppen.waehlbar => _zeile('groupmode', 'Gruppenmodus', 'select', auswahl),
        _Gruppen.erzwungen => _zeile('groupmode', 'Gruppenmodus', 'select', '<div>${_modi[modus]}</div>'),
        _Gruppen.keine => '',
      },
      _zeile('forcesubscribe', 'Abonnement', 'select',
          '<select name="forcesubscribe"><option value="1" selected>ZZ Geheimwahl</option><option value="2">ZZ Andere</option></select>'),
      _zeile('participants', 'Teilnehmer/innen', 'select',
          '<select name="participants"><option value="7" selected>Erika Mustermann</option></select>'),
      _zeile('welcome', 'Begrüßung', 'text', '<input type="text" name="welcome" id="id_welcome" value="ZZ Gruss Erika">'),
      _zeile('introeditor', 'Beschreibung', 'editor', '<textarea name="introeditor[text]"><p>ZZ Intro</p></textarea>'),
      _zeile('messageeditor', 'Nachricht', 'editor', '<textarea name="messageeditor[text]">ZZ Verdeckt</textarea>'),
    ].join();
  }
}

void main() {
  late _Doppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = _Doppel();
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Future<String> lesen([int cmid = _forum]) => stand.ohneFreigabe('aktivitaet_lesen', {'cmid': cmid});

  String abgelegt() => Directory(stand.arbeitsordner)
      .listSync(recursive: true)
      .whereType<File>()
      .map((f) => utf8.decode(f.readAsBytesSync(), allowMalformed: true))
      .join('\n');

  Map<String, Object?> aufruf(Map<String, Object?> einstellungen, [int cmid = _forum]) =>
      {'ordner': 'cm-$cmid', 'einstellungen': einstellungen};

  const beides = {'name': 'ZZ Neu', 'groupmode': 'Getrennte Gruppen'};

  test('Lesen: ungeprüfte Felder nur mit Beschriftung, auch in abgelegten Dateien', () async {
    for (final cmid in [_forum, _bbb]) {
      final antwort = await lesen(cmid);
      expect(antwort, contains('Name und Gruppenmodus'));
      expect(antwort, contains('Abonnement'));
      expect(antwort, contains('Nachricht'));
    }
    expect(abgelegt(), contains('Teilnehmer/innen'));
    expect(abgelegt(), contains('ZZ Intro'));
    expect(abgelegt(), contains('Keine Gruppen'), reason: 'common settings stay readable');
    final alles = [abgelegt(), for (final art in Art.values) ...stand.zeilen(art)].join('\n');
    expect(alles, isNot(matches(RegExp('Erika|ZZ Geheimwahl|ZZ Andere|ZZ Gruss|ZZ Verdeckt'))));
  });

  test('Name und Gruppenmodus über Moodles Einzelaktionen, verified, ohne Formular', () async {
    await lesen();
    final a = await stand.mitFreigabe('aendern', aufruf(beides), ja: true);
    expect(a.anfrage.punkte.join('\n'), allOf(contains('ZZ Neu'), contains('Getrennte Gruppen'), contains('wer wessen Beiträge')));
    expect(a.antwort, contains('verified: true'), reason: a.antwort);
    expect(doppel.aktivitaeten[_forum]!.name, 'ZZ Neu');
    expect(doppel.gruppenmodus[_forum], 1);
    expect(doppel.formularGespeichert, 0);
    expect(doppel.argumente, [
      {'component': 'core_course', 'itemtype': 'activityname', 'itemid': _forum, 'value': 'ZZ Neu'},
      {'action': 'cm_separategroups', 'courseid': MoodleDoppel.kurs, 'ids': [_forum]},
    ]);
    expect(stand.sperren, isEmpty);
    // The folder shows the new state, so the next change builds on it.
    final weiter = await stand.mitFreigabe('aendern', aufruf({'groupmode': 'Sichtbare Gruppen'}), ja: true);
    expect(weiter.antwort, contains('verified: true'), reason: weiter.antwort);
    expect(doppel.gruppenmodus[_forum], 2);
  });

  test('Unterabschnitt: Moodle zeigt das Formular des Abschnitts ohne Aktivitätsart, das ist keine unbekannte Art', () async {
    doppel.seiten['/course/modedit.php'] = (_) => '<form class="mform" action="/course/editsection.php" method="post">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}"><input type="hidden" name="id" value="5">'
        '${_zeile('name', 'Abschnittsname', 'text', '<input type="text" name="name" value="ZZ Unterabschnitt">')}'
        '${_zeile('hidden', 'ZZ Schalter', 'selectyesno', '<select name="hidden"><option value="0" selected>ZZ Wert</option></select>')}</form>';
    expect(await lesen(32), isNot(contains('kennt die Art')));
    expect(abgelegt(), contains('ZZ Wert'));
  });

  test('keine Änderung: nichts geschrieben, nicht gefragt', () async {
    await lesen();
    final a = await stand.ohneFreigabe('aendern', aufruf({'name': _name, 'groupmode': 'Keine Gruppen'}));
    expect(a, contains('nichts geschrieben'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('andere Einstellung, Text oder Neuspeichern: abgelehnt mit dem Ort in Moodle', () async {
    final ordner = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(await lesen())![1]!;
    var a = await stand.ohneFreigabe('aendern', aufruf({'forcesubscribe': '2', 'name': 'ZZ Neu'}));
    expect(a, allOf(contains('Abonnement'), contains('/course/modedit.php?update=$_forum'), isNot(contains('Geheimwahl'))));
    a = await stand.ohneFreigabe('aendern', aufruf({'availabilityconditionsjson': ''}));
    expect(a, contains('voraussetzungen_setzen'));
    a = await stand.ohneFreigabe('aendern', {'ordner': 'cm-$_forum', 'neu_speichern': true});
    expect(a, contains('/course/modedit.php?update=$_forum'));
    File('$ordner/introeditor.html').writeAsStringSync('<p>ZZ anders</p>');
    a = await stand.ohneFreigabe('aendern', aufruf(beides));
    expect(a, contains('/course/modedit.php?update=$_forum'));
    expect(doppel.schreibversuche, isEmpty);
    expect(doppel.formularGespeichert, 0);
  });

  for (final (gruppen, grund) in [(_Gruppen.keine, 'keine Gruppen'), (_Gruppen.erzwungen, 'vom Kurs vorgegeben')]) {
    test('Gruppenmodus: $grund, abgelehnt vor der Freigabe; der Name geht trotzdem', () async {
      doppel.gruppen = gruppen;
      await lesen();
      final a = await stand.ohneFreigabe('aendern', aufruf(beides));
      expect(a, contains(grund));
      expect(doppel.schreibversuche, isEmpty);
      final b = await stand.mitFreigabe('aendern', aufruf({'name': 'ZZ Neu'}), ja: true);
      expect(b.antwort, contains('verified: true'), reason: b.antwort);
    });
  }

  test('Moodle vor 4.3 (Kursstatus ohne Gruppenmodus): Gruppenmodus abgelehnt', () async {
    doppel.gruppenmodus.clear();
    await lesen();
    final a = await stand.ohneFreigabe('aendern', aufruf({'groupmode': 'Getrennte Gruppen'}));
    expect(a, contains('4.3'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('leerer Name und unbekannter Gruppenmodus: abgelehnt vor der Freigabe', () async {
    await lesen();
    expect(await stand.ohneFreigabe('aendern', aufruf({'name': '  '})), contains('leer'));
    await stand.ohneFreigabe('aendern', aufruf({'groupmode': 'ZZ Quatsch'}));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('Freigabe abgelehnt: nichts gesendet', () async {
    await lesen();
    final a = await stand.mitFreigabe('aendern', aufruf(beides), ja: false);
    expect(a.antwort, abgelehnt);
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('seit dem Lesen umbenannt: abgelehnt, ohne zu fragen', () async {
    await lesen();
    doppel.umbenennen(_forum, 'ZZ anders');
    final a = await stand.ohneFreigabe('aendern', aufruf(beides));
    expect(a, contains('seit dem Lesen geändert'));
    expect(doppel.schreibversuche, isEmpty);
  });

  test('während der Freigabe geändert: nichts gesendet', () async {
    await lesen();
    final a = await stand.mitFreigabe('aendern', aufruf(beides),
        ja: true, waehrenddessen: () => doppel.gruppenmodus[_forum] = 2);
    expect(a.antwort, contains('seit dem Lesen geändert'));
    expect(doppel.schreibversuche, isEmpty);
    expect(stand.sperren, isEmpty);
  });

  test('403: abgelehnt, keine Sperre', () async {
    await lesen();
    doppel
      ..ablehnenAb = 1
      ..filterStatus = HttpStatus.forbidden;
    final a = await stand.mitFreigabe('aendern', aufruf({'name': 'ZZ Neu'}), ja: true);
    expect(a.antwort, isNot(contains('verified: true')));
    expect(stand.sperren, isEmpty);
  });

  test('Verbindung bricht ab: Sperre, keine Wiederholung, aendern_status bestätigt den Zielstand', () async {
    await lesen();
    doppel
      ..ohneAntwortAb = 1
      ..ohneAntwortWendetAn = true;
    final a = await stand.mitFreigabe('aendern', aufruf({'name': 'ZZ Neu'}), ja: true);
    final vorgang = stand.sperren.single.vorgang;
    expect(a.antwort, contains(vorgang));
    expect(await stand.ohneFreigabe('aendern', aufruf({'name': 'ZZ Noch'})), contains('Ausgang unklar'));
    expect(doppel.schreibversuche, hasLength(1));
    expect(await stand.ohneFreigabe('aendern_status', {'vorgang': vorgang}), contains('verified: true'));
  });

  test('Erfolg ohne Änderung: verified false mit Abweichung', () async {
    await lesen();
    doppel.schreibenOhneWirkung = true;
    final a = await stand.mitFreigabe('aendern', aufruf(beides), ja: true);
    expect(a.antwort, allOf(contains('verified: false'), contains('Abweichend')), reason: a.antwort);
    expect(stand.sperren, isEmpty);
  });
}
