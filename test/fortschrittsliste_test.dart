import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/fortschrittsliste.dart';

String _eintrag(int id, String text, List<String> aktionen, {String? due, bool ueberfaellig = false}) =>
    '<li><label>$text</label>'
    '<a href="/mod/checklist/edit.php?id=7&itemid=$id&action=edititem">bearbeiten</a>'
    '${aktionen.map((a) => '<a href="/mod/checklist/edit.php?id=7&sesskey=x&itemid=$id&action=$a">$a</a>').join()}'
    '${due == null ? '' : '<span class="${ueberfaellig ? 'checklist-itemoverdue' : 'checklist-itemdue'}"> $due</span>'}'
    '</li>';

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
        '<li><label class="itemauto">ZZ Kursaktivität</label></li></ol>';
    expect(hatAutomatischeEintraege(mitAuto), isTrue);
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
}
