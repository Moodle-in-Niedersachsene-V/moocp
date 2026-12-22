import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/fortschrittsliste.dart';
import 'package:moocp/moodle/moodle_zugang.dart';

String _eintrag(int id, String text, List<String> aktionen, {String? due, bool ueberfaellig = false}) =>
    '<li><label>$text</label>'
    '<a href="/mod/checklist/edit.php?id=7&itemid=$id&action=edititem">bearbeiten</a>'
    '${aktionen.map((a) => '<a href="/mod/checklist/edit.php?id=7&sesskey=x&itemid=$id&action=$a">$a</a>').join()}'
    '${due == null ? '' : '<span class="${ueberfaellig ? 'checklist-itemoverdue' : 'checklist-itemdue'}"> $due</span>'}'
    '</li>';

String _uebernommen(int id, String text, int? cmid,
        {bool ausgeblendet = false, bool durchMoodle = false, String art = 'tick_box_wechsel'}) {
  final basis = '/mod/checklist/edit.php?id=7&sesskey=x&itemid=$id&action=';
  final wechsel = art == 'tick_box_wechsel' ? 'makeoptional' : (art == 'makeheading' ? 'makeheading' : null);
  final symbol = art == 'no_box' || art == 'tick_box' ? art : 'tick_box';
  final bild = '<img src="/theme/image.php/boost/mod_checklist/1/$symbol" alt="" />';
  return '<li><span><input type="checkbox" name="items[$id]" value="$id" /></span>'
      '${wechsel == null ? bild : '<a href="$basis$wechsel">$bild</a>'}'
      '<label for="item$id" class="itemauto${art == 'no_box' ? ' itemheading' : ''}">$text</label>'
      '${durchMoodle ? '' : '<a href="${basis}deleteitem"><i class="icon fa ${ausgeblendet ? 'fa-eye-slash' : 'fa-eye'}"></i></a>'}'
      '<a href="${basis}startadditem">+</a>'
      '${cmid == null ? '' : '<a href="/mod/page/view.php?id=$cmid">Link</a>'}</li>';
}

void main() {
  // Aufbau wie gemessen: das äußerste <ol> trägt checklist-extendedit, jede
  // Einrückstufe ist ein weiteres <ol class="checklist"> darin.
  final seite = '<html><body><ol class="checklist checklist-extendedit">'
      '${_eintrag(427, 'ZZ Messaufbau skizzieren', ['makeoptional', 'indentitem'], due: '15. Mai 2026')}'
      '<ol class="checklist">${_eintrag(428, 'ZZ Messwerte aufnehmen', ['makeheading', 'indentitem', 'unindentitem'], due: '5. März 2026', ueberfaellig: true)}'
      '<ol class="checklist">${_eintrag(430, 'ZZ Zweite Stufe', ['makerequired', 'unindentitem'])}</ol></ol>'
      '${_eintrag(429, 'ZZ Ergebnis vergleichen', ['makeoptional'], due: '12 October 2026')}'
      '</ol></body></html>';

  test('Einträge: Tiefe, Zustand und Fälligkeitsdatum aus dem HTML', () {
    final l = eintraegeAuswerten(seite);
    expect([for (final e in l) '${e.id}:${e.tiefe}:${e.zustand}:${e.faellig ?? '-'}:${e.text}'], [
      '427:0:pflicht:2026-05-15:ZZ Messaufbau skizzieren',
      '428:1:optional:2026-03-05:ZZ Messwerte aufnehmen',
      '430:2:ueberschrift:-:ZZ Zweite Stufe',
      '429:0:pflicht:2026-10-12:ZZ Ergebnis vergleichen',
    ]);
  });

  test('datumAusAnzeige normiert deutsche, englische, Punkt- und ISO-Daten', () {
    expect(datumAusAnzeige('15. Mai 2026'), '2026-05-15');
    expect(datumAusAnzeige('5. März 2026'), '2026-03-05');
    expect(datumAusAnzeige('01. Jänner 2027'), '2027-01-01');
    expect(datumAusAnzeige('15.05.2026'), '2026-05-15');
    expect(datumAusAnzeige('2026-05-15'), '2026-05-15');
    expect(datumAusAnzeige('15 May 2026'), '2026-05-15');
    expect(datumAusAnzeige('May 15, 2026'), '2026-05-15');
    expect(datumAusAnzeige('15 mai 2026'), '2026-05-15');
    expect(datumAusAnzeige('15 juin 2026'), '15 juin 2026');
    expect(datumAusAnzeige('   '), isNull);
    expect(datumAusAnzeige(null), isNull);
  });

  test('Listenaktionen werden zurückgelesen, nicht nur abgeschickt', () {
    final l = eintraegeAuswerten(seite);
    final eingerueckt = [
      for (final e in l) e.id == 427 ? Eintrag(e.id, e.text, e.zustand, 1, e.link) : e,
    ];
    expect(listenaktionPruefen('einruecken', 427, l, eingerueckt), 'ausgeführt');
    expect(listenaktionPruefen('einruecken', 427, l, l), contains('NICHT ausgeführt (Tiefe 0 -> 0)'));
    expect(listenaktionPruefen('optional', 428, l, l), 'ausgeführt');
    expect(listenaktionPruefen('runter', 427, l, [l[1], l[0], l[2], l[3]]), 'ausgeführt');
    expect(listenaktionPruefen('loeschen', 429, l, l.sublist(0, 3)), 'gelöscht');
  });

  test('hatAutomatischeEintraege erkennt autopopulate-Einträge ohne edititem, ignoriert das Eingabeformular', () {
    final mitFormular = '<ol class="checklist checklist-extendedit">'
        '${_eintrag(1, 'ZZ Manuell', ['makeoptional'])}'
        '<li class="checklist-edititem"><form></form></li></ol>';
    expect(hatAutomatischeEintraege(mitFormular), isFalse);

    final mitAuto = '<ol class="checklist checklist-extendedit">'
        '${_eintrag(1, 'ZZ Manuell', ['makeoptional'])}'
        '${_uebernommen(2, 'ZZ Kursaktivität', 4101)}</ol>';
    expect(hatAutomatischeEintraege(mitAuto), isTrue);
  });

  test('Übernommene Einträge: Nummer aus startadditem, Aktivität, Sichtbarkeit, Art', () {
    final html = '<ol class="checklist checklist-extendedit">'
        '${_eintrag(1, 'ZZ Eigen', ['makeoptional'])}'
        '${_uebernommen(2, 'ZZ Sichtbar', 4101)}'
        '${_uebernommen(3, 'ZZ Weg', 4102, ausgeblendet: true, art: 'makeheading')}'
        '${_uebernommen(4, 'ZZ Moodle', 4103, durchMoodle: true)}'
        '${_uebernommen(5, 'ZZ Thema', null, art: 'no_box')}'
        '${_uebernommen(6, 'ZZ Weg Pflicht', 4104, ausgeblendet: true, art: 'tick_box')}'
        '</ol>';
    final l = eintraegeAuswerten(html);
    expect([for (final e in l) '${e.id}:${e.uebernommen}:${e.sicht}:${e.aktivitaet}:${e.zustand}'], [
      '1:false:null:null:pflicht',
      '2:true:sichtbar:4101:pflicht',
      '3:true:ausgeblendet:4102:optional',
      '4:true:durch_moodle_verborgen:4103:pflicht',
      '5:true:sichtbar:null:ueberschrift',
      '6:true:ausgeblendet:4104:pflicht',
    ]);
  });

  test('Eine Zeile ohne Nummer bricht ab, statt eine unvollständige Liste zu zeigen', () {
    final html = '<ol class="checklist checklist-extendedit">'
        '${_eintrag(1, 'ZZ Eigen', ['makeoptional'])}'
        '<li><label class="itemauto">ZZ Ohne Nummer</label></li></ol>';
    expect(() => eintraegeAuswerten(html), throwsA(isA<MoodleFehler>()));
  });

  test('eintraegeAuswerten erkennt target=_blank, Kursverknüpfung und Gruppierung', () {
    const html = '<ol class="checklist checklist-extendedit">'
        '<li><label>ZZ Extern</label>'
        '<a href="/mod/checklist/edit.php?id=7&itemid=1&action=edititem">e</a>'
        '<a href="/mod/checklist/edit.php?id=7&sesskey=x&itemid=1&action=makeoptional">o</a>'
        '<a href="https://moodle.schule.example/zz" target="_blank">Link</a></li>'
        '<li><label>ZZ Kurslink</label> <span class="checklist-groupingname">(G1)</span> '
        '<a href="/mod/checklist/edit.php?id=7&itemid=2&action=edititem">e</a>'
        '<a href="/mod/checklist/edit.php?id=7&sesskey=x&itemid=2&action=makeoptional">o</a>'
        '<a href="https://moodle.schule.example/course/view.php?id=12"><i class="icon fa fa-graduation-cap"></i></a></li>'
        '</ol>';
    final l = eintraegeAuswerten(html);
    expect(l[0].neuesFenster, isTrue);
    expect(l[0].hatKurslink, isFalse);
    expect(l[0].hatGruppierung, isFalse);
    expect(l[1].hatKurslink, isTrue);
    expect(l[1].hatGruppierung, isTrue);
  });

  test('eintraegeAuswerten unterscheidet Kurslink-Icon anderer Themes von normalem URL-Link (follow_link)', () {
    const html = '<ol class="checklist checklist-extendedit">'
        '<li><label>ZZ Kurslink SVG</label>'
        '<a href="/mod/checklist/edit.php?id=7&itemid=1&action=edititem">e</a>'
        '<a href="/mod/checklist/edit.php?id=7&sesskey=x&itemid=1&action=makeoptional">o</a>'
        '<a href="https://moodle.schule.example/course/view.php?id=12"><svg></svg></a></li>'
        '<li><label>ZZ Normaler Link auf Kurs</label>'
        '<a href="/mod/checklist/edit.php?id=7&itemid=2&action=edititem">e</a>'
        '<a href="/mod/checklist/edit.php?id=7&sesskey=x&itemid=2&action=makeoptional">o</a>'
        '<a href="https://moodle.schule.example/course/view.php?id=12">'
        '<img src="/theme/image.php/boost/mod_checklist/1/follow_link" alt="Link" /></a></li>'
        '<li><label>ZZ Externer Kurs-Link im neuen Fenster</label>'
        '<a href="/mod/checklist/edit.php?id=7&itemid=3&action=edititem">e</a>'
        '<a href="/mod/checklist/edit.php?id=7&sesskey=x&itemid=3&action=makeoptional">o</a>'
        '<a href="https://moodle.schule.example/course/view.php?id=12" target="_blank">'
        '<i class="fa fa-external-link"></i></a></li>'
        '</ol>';
    final l = eintraegeAuswerten(html);
    expect(l[0].hatKurslink, isTrue);
    expect(l[1].hatKurslink, isFalse);
    expect(l[2].hatKurslink, isFalse);
    expect(l[2].neuesFenster, isTrue);
  });

  test('linkNormalisieren normiert Links wie mod_checklist::validate_links', () {
    expect(linkNormalisieren(null), isNull);
    expect(linkNormalisieren(''), isNull);
    expect(linkNormalisieren('   '), isNull);
    expect(linkNormalisieren('https://moodle.schule.example/zz'), 'https://moodle.schule.example/zz');
    expect(linkNormalisieren('  http://moodle.schule.example/zz  '), 'http://moodle.schule.example/zz');
    expect(linkNormalisieren('moodle.schule.example/zz'), 'http://moodle.schule.example/zz');
    expect(linkNormalisieren('moodle.schule.example:8080/zz'), 'http://moodle.schule.example:8080/zz');
    expect(linkNormalisieren('ftp://moodle.schule.example/datei'), 'ftp://moodle.schule.example/datei');
  });

  test('eintragsFormularAuswerten liest Rohtext und sprachunabhängiges Fälligkeitsdatum', () {
    const mitDatum = '<form><input type="text" name="displaytext" id="updateitembox" '
        'value="&lt;span lang=&quot;de&quot; class=&quot;multilang&quot;&gt;ZZ  Planen&lt;/span&gt;'
        '&lt;span lang=&quot;en&quot; class=&quot;multilang&quot;&gt;ZZ Planning&lt;/span&gt;" />'
        '<select name="duetime[day]"><option value="14">14</option><option value="15" selected="selected">15</option></select>'
        '<select name="duetime[month]"><option value="5">5</option><option value="6" selected="selected">6</option></select>'
        '<select name="duetime[year]"><option value="2026" selected="selected">2026</option></select>'
        '<input type="checkbox" name="duetimedisable" value="1" />'
        '<input type="submit" name="updateitem" value="Aktualisieren" /></form>';
    final f1 = eintragsFormularAuswerten(mitDatum);
    expect(
      f1.displaytext,
      '<span lang="de" class="multilang">ZZ  Planen</span><span lang="en" class="multilang">ZZ Planning</span>',
    );
    expect(f1.faellig, '2026-06-15');

    const ohneDatum = '<form><input type="text" name="displaytext" value="ZZ  Mehrfach  Leer" id="updateitembox" />'
        '<select name="duetime[day]"><option value="15" selected="selected">15</option></select>'
        '<select name="duetime[month]"><option value="6" selected="selected">6</option></select>'
        '<select name="duetime[year]"><option value="2026" selected="selected">2026</option></select>'
        '<input type="checkbox" name="duetimedisable" value="1" checked="checked" />'
        '<input type="submit" name="updateitem" value="Aktualisieren" /></form>';
    final f2 = eintragsFormularAuswerten(ohneDatum);
    expect(f2.displaytext, 'ZZ  Mehrfach  Leer');
    expect(f2.faellig, isNull);

    expect(() => eintragsFormularAuswerten('<div>kein Formular</div>'), throwsA(isA<MoodleFehler>()));
  });

  test('eintragsFormularAuswerten lehnt reines Anlegeformular (#additembox) ab', () {
    const nurAnlegen = '<form><input type="text" name="displaytext" id="additembox" value="ZZ Neu" />'
        '<input type="checkbox" name="duetimedisable" value="1" checked="checked" />'
        '<input type="submit" name="additem" value="Hinzufügen" /></form>';
    expect(() => eintragsFormularAuswerten(nurAnlegen), throwsA(isA<MoodleFehler>()));

    const falschMitUpdate = '<form><input type="text" name="displaytext" id="additembox" value="ZZ Neu" />'
        '<input type="checkbox" name="duetimedisable" value="1" checked="checked" />'
        '<input type="submit" name="updateitem" value="Aktualisieren" /></form>';
    expect(() => eintragsFormularAuswerten(falschMitUpdate), throwsA(isA<MoodleFehler>()));
  });

  test('eintragsFormularAuswerten wirft bei fehlendem oder ungültigem Datumsformular', () {
    const ohneDatumsformular = '<form><input type="text" name="displaytext" id="updateitembox" value="ZZ Planen" />'
        '<input type="submit" name="updateitem" value="Aktualisieren" /></form>';
    expect(() => eintragsFormularAuswerten(ohneDatumsformular), throwsA(isA<MoodleFehler>()));

    const ungueltigesDatum = '<form><input type="text" name="displaytext" id="updateitembox" value="ZZ Planen" />'
        '<select name="duetime[day]"><option value="30" selected="selected">30</option></select>'
        '<select name="duetime[month]"><option value="2" selected="selected">2</option></select>'
        '<select name="duetime[year]"><option value="2026" selected="selected">2026</option></select>'
        '<input type="checkbox" name="duetimedisable" value="1" />'
        '<input type="submit" name="updateitem" value="Aktualisieren" /></form>';
    expect(() => eintragsFormularAuswerten(ungueltigesDatum), throwsA(isA<MoodleFehler>()));

    const unvollstaendigesDatum = '<form><input type="text" name="displaytext" id="updateitembox" value="ZZ Planen" />'
        '<select name="duetime[day]"><option value="15" selected="selected">15</option></select>'
        '<input type="checkbox" name="duetimedisable" value="1" />'
        '<input type="submit" name="updateitem" value="Aktualisieren" /></form>';
    expect(() => eintragsFormularAuswerten(unvollstaendigesDatum), throwsA(isA<MoodleFehler>()));
  });

  test('eintragsFormularAuswerten verlangt genau ein Updateformular mit genau einem displaytext-Feld', () {
    const formularlos = '<div><input type="text" name="displaytext" id="updateitembox" value="ZZ Planen" />'
        '<input type="checkbox" name="duetimedisable" value="1" checked="checked" /></div>';
    expect(() => eintragsFormularAuswerten(formularlos), throwsA(isA<MoodleFehler>()));

    const zweiUpdateFormulare = '<form><input type="text" name="displaytext" id="updateitembox" value="A" />'
        '<input type="checkbox" name="duetimedisable" value="1" checked="checked" />'
        '<input type="submit" name="updateitem" value="1" /></form>'
        '<form><input type="text" name="displaytext" value="B" />'
        '<input type="checkbox" name="duetimedisable" value="1" checked="checked" />'
        '<input type="submit" name="updateitem" value="1" /></form>';
    expect(() => eintragsFormularAuswerten(zweiUpdateFormulare), throwsA(isA<MoodleFehler>()));

    const zweiTextfelder = '<form><input type="text" name="displaytext" id="updateitembox" value="A" />'
        '<input type="text" name="displaytext" value="B" />'
        '<input type="checkbox" name="duetimedisable" value="1" checked="checked" />'
        '<input type="submit" name="updateitem" value="1" /></form>';
    expect(() => eintragsFormularAuswerten(zweiTextfelder), throwsA(isA<MoodleFehler>()));
  });
}
