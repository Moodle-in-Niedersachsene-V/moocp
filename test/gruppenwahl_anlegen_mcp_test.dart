import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/freigabe.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 104;
const _name = 'ZZ Gruppenwahl';

void main() {
  late MoodleDoppel doppel;
  late SchreibPruefstand stand;
  late String auswahl;
  late String limitRot;
  late String limitBlau;
  late String begrenzung;
  late bool mehrfacherName;
  late bool limitVerworfen;

  String feld(String name, String wert) => '<input type="hidden" name="$name" value="$wert">';
  String wahlfelder() =>
      '${feld('serializedselectedgroups', auswahl)}'
      '${feld('group_41_limit', limitRot)}${feld('group_42_limit', limitBlau)}'
      '<select name="availableGroups" multiple>'
      '<option value="41">ZZ Rot</option><option value="42">ZZ Blau</option>'
      '${mehrfacherName ? '<option value="43">ZZ Rot</option>' : ''}</select>'
      '<div class="fitem row" id="fitem_id_limitanswers"><label>Obergrenzen</label>'
      '<div class="felement" data-fieldtype="select"><select name="limitanswers">'
      '<option value="0">Aus</option><option value="1"${begrenzung == '1' ? ' selected' : ''}>An</option>'
      '</select></div></div>';

  setUp(() async {
    auswahl = limitRot = limitBlau = '';
    begrenzung = '0';
    mehrfacherName = limitVerworfen = false;
    doppel = MoodleDoppel();
    doppel.seiten['/course/modedit.php'] = (q) =>
        '<form class="mform" method="post" action="${doppel.basis}/course/modedit.php">'
        '${feld('sesskey', MoodleDoppel.sesskey)}${feld('modulename', 'choicegroup')}'
        '${feld('_qf__mod_choicegroup_mod_form', '1')}${feld('course', '${MoodleDoppel.kurs}')}'
        '${feld('add', 'choicegroup')}${feld('section', q['section']!)}'
        '<input type="text" name="name"><select name="visible">'
        '<option value="1">Anzeigen</option><option value="0">Verbergen</option></select>'
        '${wahlfelder()}</form>';
    doppel.modeditZusatz[_cmid] = wahlfelder;
    doppel.formulare['/course/modedit.php'] = SeitenFormular((_, f) {
      auswahl = f['serializedselectedgroups']!.single;
      limitRot = limitVerworfen ? '0' : f['group_41_limit']!.single;
      limitBlau = f['group_42_limit']!.single;
      begrenzung = f['limitanswers']!.single;
      if (f.containsKey('add')) {
        doppel.aktivitaet(_cmid, 'choicegroup', f['name']!.single,
            sichtbar: f['visible']!.single != '0');
      }
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> anlegen(Map<String, Object?> einstellungen) => {
    'kurs': MoodleDoppel.kurs,
    'abschnitt_id': 1,
    'typ': 'choicegroup',
    'name': _name,
    'einstellungen': einstellungen,
  };

  test('Gruppenwahl mit vorhandenen Gruppen und einer Obergrenze verborgen anlegen', () async {
    final antwort = await stand.ohneFreigabe('aktivitaet_anlegen', anlegen({
      'gruppenauswahl': ['ZZ Blau', 'ZZ Rot'],
      'gruppenlimits': {'ZZ Rot': 5},
    }));

    expect(antwort, allOf(contains('verified: true'), contains('verborgen')), reason: antwort);
    final gelesen = await stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
    expect(gelesen, allOf(contains('ZZ Rot · ZZ Blau'), contains('ZZ Rot: 5 · ZZ Blau: 0')));
    expect(doppel.schreibversuche, hasLength(1));
  });

  test('Freigabe nennt die Gruppen und Obergrenzen, verlorene Obergrenze fällt beim Rücklesen auf', () async {
    stand.freigaben.stufe = Bestaetigungen.alle;
    limitVerworfen = true;
    final ergebnis = await stand.mitFreigabe('aktivitaet_anlegen', anlegen({
      'gruppenauswahl': ['ZZ Rot'],
      'gruppenlimits': 5,
      'limitanswers': 'An',
    }), ja: true);

    expect(ergebnis.anfrage.punkte.join('\n'), contains('Gruppenlimits: ZZ Rot: 5'));
    expect(ergebnis.antwort, allOf(contains('verified: false'), contains('Gruppenlimits')));
    expect(doppel.schreibversuche, hasLength(1));
  });

  for (final (name, mehrfach, meldung) in [
    ('ZZ Fehlt', false, 'gibt es im Kurs nicht'),
    ('ZZ Rot', true, 'ist mehrfach vorhanden'),
  ]) {
    test('Gruppenwahl meldet vor der Freigabe: $name $meldung', () async {
      mehrfacherName = mehrfach;
      stand.freigaben.stufe = Bestaetigungen.alle;
      final antwort = await stand.ohneFreigabe(
          'aktivitaet_anlegen', anlegen({'gruppenauswahl': [name]}));
      expect(antwort, allOf(contains(name), contains(meldung)), reason: antwort);
      expect(doppel.schreibversuche, isEmpty);
    });
  }

  test('Gruppenauswahl ergänzen und Obergrenze am selben Kursmodul pflegen', () async {
    auswahl = ';41';
    limitRot = '5';
    doppel.aktivitaet(_cmid, 'choicegroup', _name, sichtbar: true);
    stand.freigaben.stufe = Bestaetigungen.keine;
    await stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
    final antwort = await stand.ohneFreigabe('aendern', {
      'ordner': 'cm-$_cmid',
      'einstellungen': {
        'gruppenauswahl': ['ZZ Rot', 'ZZ Blau'],
        'gruppenlimits': {'ZZ Rot': 7},
      },
    });
    expect(antwort, allOf(contains('verified: true'), contains('cmid $_cmid')), reason: antwort);
    final gelesen = await stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
    expect(gelesen, contains('ZZ Rot: 7 · ZZ Blau: 0'));
    expect(doppel.schreibversuche, hasLength(1));
  });

  test('Pflegen darf bei einer bestehenden Gruppenwahl keine gewählte Option entfernen', () async {
    auswahl = ';41;42';
    limitRot = limitBlau = '5';
    doppel.aktivitaet(_cmid, 'choicegroup', _name, sichtbar: true);
    stand.freigaben.stufe = Bestaetigungen.keine;
    await stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
    final antwort = await stand.ohneFreigabe('aendern', {
      'ordner': 'cm-$_cmid',
      'einstellungen': {'gruppenauswahl': ['ZZ Rot']},
    });
    expect(antwort, allOf(contains('ZZ Blau'), contains('Nichts gespeichert')), reason: antwort);
    expect(doppel.schreibversuche, isEmpty);
  });
}
