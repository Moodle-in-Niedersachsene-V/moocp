// Das Angebot der Voraussetzungen aus dem Aufruf `M.core_availability.form.init`.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/verfuegbarkeit_init.dart';

const _seite = '''
<html><script>//<![CDATA[
Y.use("moodle-core_availability-form","moodle-availability_group-form",function() {M.core_availability.form.init({
"completion":["availability_completion",true,[[{"id":-1,"name":"Die vorige Aktivität","completiongradeitemnumber":-1},{"id":7,"name":"Blatt \\"1\\" }","completiongradeitemnumber":null}]],"0"],
"date":["availability_date",true,["<span>x</span>",1700000000],"0"],
"grade":["availability_grade",true,[[{"id":31,"name":"Test"}]],"0"],
"group":["availability_group",true,[[{"id":4,"name":"Gruppe {A}","visibility":0}]],"0"],
"grouping":["availability_grouping",false,[[]],"0"],
"profile":["availability_profile",true,[[{"field":"email","display":"E-Mail"}],[{"field":"klasse","display":"Klasse"}]],"0"],
"zusatz":["availability_zusatz",true,[],"0"]
});});
//]]></script></html>''';

void main() {
  test('liest Arten, Nummern und Namen, auch mit Klammern und Anführungszeichen im Namen', () {
    final a = voraussetzungsangebotLesen(_seite)!;
    expect(a.arten.keys, containsAll(['completion', 'date', 'grade', 'group', 'grouping', 'profile', 'zusatz']));
    expect(a.gruppen, [(id: 4, name: 'Gruppe {A}')]);
    expect(a.bewertungen, [(id: 31, name: 'Test')]);
    expect(a.abschlussAktivitaeten, [(id: -1, name: 'Die vorige Aktivität'), (id: 7, name: 'Blatt "1" }')]);
    expect(a.profilfelder.standard, [(schluessel: 'email', name: 'E-Mail')]);
    expect(a.profilfelder.eigene, [(schluessel: 'klasse', name: 'Klasse')]);
    expect(a.arten['grouping']!.angeboten, isFalse);
    expect(a.unbekannteArten, ['zusatz']);
  });

  test('HTML-Entities in den Namen (format_string) werden dekodiert', () {
    final a = voraussetzungsangebotLesen(_seite.replaceFirst('Gruppe {A}', 'ZZ A &amp; B'))!;
    expect(a.gruppen, [(id: 4, name: 'ZZ A & B')]);
  });

  test('eine Seite ohne den Aufruf oder mit kaputtem Inhalt ergibt null', () {
    expect(voraussetzungsangebotLesen('<html>nichts</html>'), isNull);
    expect(voraussetzungsangebotLesen('M.core_availability.form.init({"group": [1,'), isNull);
    expect(voraussetzungsangebotLesen('M.core_availability.form.init({nicht json})'), isNull);
  });
}
