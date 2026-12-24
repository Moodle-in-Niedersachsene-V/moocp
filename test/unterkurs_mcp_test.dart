// Subcourse (mod_subcourse, #212): aktivitaet_anlegen and aendern against a
// double of its form. The target course is required with course number and
// course name and is never changed silently.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/formular_schreiben.dart';

import 'hilfen/basispfad.dart';
import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 40;
const _neu = 101;
const _name = 'ZZ Unterkurs';
const _ziel = {'kurs': 22, 'name': 'ZZ Ziel'};
const _ziel2 = {'kurs': 23, 'name': 'ZZ Ziel zwei'};
const _angebot = {
  '0': 'Keine',
  '22': 'ZZ Bereich / ZZ Ziel (zz-ziel)',
  '23': 'ZZ Bereich / ZZ Ziel zwei (zz-ziel2) *verborgen*',
  '24': 'ZZ Bereich / ZZ Mathe (11a) (kurz)',
  '25': 'ZZ Bereich / ZZ Physik (ph (a)) *verborgen*',
  '26': 'ZZ Solo (solo)',
};

class _UnterkursDoppel extends MoodleDoppel {
  _UnterkursDoppel({super.basispfad}) {
    aktivitaet(_cmid, 'subcourse', _name);
    modeditZusatz[_cmid] = () => _felder(ziele[_cmid] ?? '22', sichtbar[_cmid] ?? '0');
    seiten['/course/modedit.php'] = (q) =>
        '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="subcourse">'
        '<input type="hidden" name="_qf__mod_subcourse_mod_form" value="1">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="section" value="${q['section']}">'
        '<input type="hidden" name="add" value="subcourse">'
        '<input type="text" name="name" value="">'
        '${_felder('0')}'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>';
    formulare['/course/modedit.php'] = SeitenFormular((_, f) {
      posts.add(f);
      final id = int.tryParse(f['update']?.single ?? '') ?? _neu;
      aktivitaet(id, 'subcourse', f['name']!.single,
          sichtbar: !sichtbarkeitIgnorieren && f['visible']!.single == '1');
      if (anderswoAnlegen) inAbschnittZwei.add(id);
      if (!zielVerwerfen) ziele[id] = f['refcourse']!.single;
      sichtbar[id] = f['visible']!.single;
      modeditZusatz[id] ??= () => _felder(ziele[id] ?? '0', sichtbar[id] ?? '0');
    }, ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}');
  }

  final ziele = <int, String>{};
  final sichtbar = <int, String>{};
  final posts = <Map<String, List<String>>>[];

  /// The current target course can no longer be chosen: Moodle then offers the
  /// checkbox to keep it.
  bool nichtMehrWaehlbar = false;
  bool zielVerwerfen = false;
  bool sichtbarkeitIgnorieren = false;
  bool anderswoAnlegen = false;

  String _felder(String gewaehlt, [String anzeigen = '0']) {
    String zeile(String name, String typ, String steuer) =>
        '<div class="row fitem" id="fitem_id_$name"><label class="col-form-label">$name</label>'
        '<div class="felement" data-fieldtype="$typ">$steuer</div></div>';
    final optionen = [
      for (final e in _angebot.entries)
        '<option value="${e.key}"${e.key == gewaehlt ? ' selected' : ''}>${const HtmlEscape(HtmlEscapeMode.element).convert(e.value)}</option>',
    ].join();
    return '${nichtMehrWaehlbar ? zeile('refcoursecurrent', 'checkbox', '<input type="checkbox" name="refcoursecurrent" value="1" checked>') : ''}'
        '${zeile('refcourse', 'autocomplete', '<select name="refcourse">$optionen</select>')}'
        '${zeile('visible', 'select', '<select name="visible"><option value="1"${anzeigen == '1' ? ' selected' : ''}>Anzeigen</option>'
            '<option value="0"${anzeigen == '0' ? ' selected' : ''}>Verbergen</option></select>')}';
  }
}

void main() {
  for (final basispfad in basispfade) {
    group(unterBasispfad(basispfad), () => _faelle(basispfad));
  }
}

void _faelle(String basispfad) {
  late _UnterkursDoppel doppel;
  late SchreibPruefstand stand;

  setUp(() async {
    doppel = _UnterkursDoppel(basispfad: basispfad);
    stand = await SchreibPruefstand.starten(doppel);
  });
  tearDown(() => stand.stoppen());

  Map<String, Object?> anlegen(Object? ziel, {bool sichtbar = false}) => {
        'kurs': MoodleDoppel.kurs,
        'abschnitt_id': 1,
        'typ': 'subcourse',
        'name': 'ZZ neu',
        'sichtbar': sichtbar,
        if (ziel != null) 'einstellungen': {'refcourse': ziel},
      };

  Future<String> ordner() async {
    final gelesen = await stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
    return RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(gelesen)![1]!;
  }

  test('create: the approval names the target course, the read-back compares it', () async {
    final a = await stand.mitFreigabe('aktivitaet_anlegen', anlegen(_ziel, sichtbar: true), ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('Zielkurs: ZZ Bereich / ZZ Ziel (zz-ziel) (Kursnummer 22)'));
    expect(a.antwort, contains('verified: true'));
    expect(doppel.posts.single['refcourse'], ['22']);
  });

  test('create hidden without approval on „mittel"; the overview names the target course', () async {
    final antwort = await stand.ohneFreigabe('aktivitaet_anlegen', anlegen(_ziel2));
    expect(antwort, contains('verified: true'));
    expect(antwort, contains('ZZ Ziel zwei'));
  });

  test('create: Moodle ignores the visibility: verified: false', () async {
    doppel.sichtbarkeitIgnorieren = true;
    final a = await stand.mitFreigabe('aktivitaet_anlegen', anlegen(_ziel, sichtbar: true), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('Sichtbarkeit in der Kursstruktur'));
  });

  test('create: the activity lands in another section: verified: false', () async {
    doppel.anderswoAnlegen = true;
    final antwort = await stand.ohneFreigabe('aktivitaet_anlegen', anlegen(_ziel));
    expect(antwort, contains('verified: false'));
    expect(antwort, contains('Abschnitt in der Kursstruktur'));
  });

  for (final (fall, ziel) in [
    ('parentheses in the course name', {'kurs': 24, 'name': 'ZZ Mathe (11a)'}),
    ('hidden course with parentheses in the short name', {'kurs': 25, 'name': 'ZZ Physik'}),
    ('without a course category', {'kurs': 26, 'name': 'ZZ Solo'}),
  ]) {
    test('the name matches: $fall', () async {
      final antwort = await stand.ohneFreigabe('aktivitaet_anlegen', anlegen(ziel));
      expect(antwort, contains('verified: true'));
    });
  }

  for (final (fall, ziel, grund) in [
    ('name is only the start before a parenthesis', {'kurs': 24, 'name': 'ZZ Mathe'}, 'passt nicht'),
    ('name is only the end', {'kurs': 22, 'name': 'Ziel'}, 'passt nicht'),
    ('no target course', null, 'refcourse'),
    ('only a name', 'ZZ Ziel', 'Kursnummer und Kursname'),
    ('only a number', 22, 'Kursnummer und Kursname'),
    ('name does not match the number', {'kurs': 22, 'name': 'ZZ Ziel zwei'}, 'passt nicht'),
    ('not offered', {'kurs': 99, 'name': 'ZZ Ziel'}, 'nicht zur Auswahl'),
    ('none', {'kurs': 0, 'name': 'Keine'}, 'nicht zur Auswahl'),
    ('the course itself', {'kurs': MoodleDoppel.kurs, 'name': 'ZZ Ziel'}, 'eigene Kurs'),
  ]) {
    test('create aborts before writing: $fall', () async {
      final antwort = await stand.ohneFreigabe('aktivitaet_anlegen', anlegen(ziel, sichtbar: true));
      expect(antwort, contains(grund));
      expect(doppel.posts, isEmpty);
      expect(stand.sperren, isEmpty);
    });
  }

  test('change: new target course after an approval that names it', () async {
    final a = await stand.mitFreigabe(
        'aendern', {'ordner': await ordner(), 'einstellungen': {'refcourse': _ziel2}}, ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('ZZ Ziel zwei'));
    expect(a.antwort, contains('verified: true'));
    expect(doppel.posts.single['refcourse'], ['23']);
  });

  test('change without a target course keeps it and names it in the approval', () async {
    final a = await stand.mitFreigabe(
        'aendern', {'ordner': await ordner(), 'einstellungen': {'visible': 'Anzeigen'}}, ja: true);
    expect(a.anfrage.punkte.join('\n'), contains('Zielkurs: ZZ Bereich / ZZ Ziel (zz-ziel)'));
    expect(a.antwort, contains('verified: true'));
    expect(doppel.posts.single['refcourse'], ['22']);
  });

  test('Moodle drops the target course: verified: false', () async {
    doppel.zielVerwerfen = true;
    final a = await stand.mitFreigabe(
        'aendern', {'ordner': await ordner(), 'einstellungen': {'refcourse': _ziel2}}, ja: true);
    expect(a.antwort, contains('verified: false'));
  });

  Future<void> abgewiesen(Map<String, Object?> einstellungen, String grund, {String? in_}) async {
    final antwort =
        await stand.ohneFreigabe('aendern', {'ordner': in_ ?? await ordner(), 'einstellungen': einstellungen});
    expect(antwort, contains(grund));
    expect(doppel.posts, isEmpty);
    expect(stand.sperren, isEmpty);
  }

  test('current target course no longer selectable: every change aborts', () async {
    doppel.nichtMehrWaehlbar = true;
    await abgewiesen({'visible': 'Anzeigen'}, 'nicht mehr wählbar');
    await abgewiesen({'refcourse': _ziel2}, 'nicht mehr wählbar');
  });

  test('nothing is saved without a target course in the form', () async {
    doppel.ziele[_cmid] = '0';
    await abgewiesen({'visible': 'Anzeigen'}, 'kein Zielkurs');
  });

  test('target course changed since reading: abort', () async {
    final o = await ordner();
    doppel.ziele[_cmid] = '23';
    await abgewiesen({'visible': 'Anzeigen'}, 'seit dem Lesen geändert', in_: o);
  });

  test('other save paths never send with a no longer selectable target course either', () async {
    doppel.nichtMehrWaehlbar = true;
    final f = await formularHolen(stand.zugang, '/course/modedit.php?update=$_cmid');
    await expectLater(absenden(stand.zugang, f), throwsA(isA<FormularAbgelehnt>()));
    expect(doppel.posts, isEmpty);
  });

  test('the view page of the activity stays blocked', () async {
    await expectLater(
        stand.zugang.probeRead(Uri.parse('/mod/subcourse/view.php?id=$_cmid')), throwsA(anything));
    expect(doppel.lesezugriffe.map((z) => z.was), isNot(contains('/mod/subcourse/view.php')));
  });
}
