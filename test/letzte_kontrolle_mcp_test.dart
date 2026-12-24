// Die letzte Kontrolle vor dem Absenden eines Einstellungsformulars und die
// Rückleseprobe für das ganze Formular (E50, #651), über MCP gegen das
// Moodle-Doppel.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/formular_kontrolle.dart';
import 'package:moocp/moodle/moodle_zugang.dart';

import 'hilfen/moodle_doppel.dart';
import 'hilfen/schreib_pruefstand.dart';

const _cmid = 101;
const _geheimAlt = 'ZZ-geheim-alt';
const _geheimNeu = 'ZZ-geheim-neu';

class _Doppel extends MoodleDoppel {
  String html = '<p>ZZ alt</p>';
  bool beschreibungZeigen = false;
  String bemerkung = 'ZZ Bemerkung';
  String geheim = _geheimAlt;
  int modusWert = 0;
  int revision = 1;
  int ladungen = 0;

  /// Läuft bei jedem Laden des Formulars, mit der laufenden Nummer.
  void Function(int ladung) beimLaden = (_) {};

  /// Was Moodle beim Speichern außer dem Gesendeten noch ändert.
  void Function() beimSpeichern = () {};

  _Doppel() {
    seiten['/course/modedit.php'] = (_) => _formular();
    formulare['/course/modedit.php'] = SeitenFormular(
      (_, f) {
        html = f['page[text]']!.single;
        revision++;
        beimSpeichern();
      },
      ziel: (_) => '/course/view.php?id=${MoodleDoppel.kurs}',
    );
  }

  @override
  Future<void> starten() async {
    await super.starten();
    lesedienste['core_courseformat_get_state'] = (_) => jsonEncode({
          'course': {
            'sectionlist': ['1']
          },
          'section': [
            {'id': 1, 'number': 1, 'title': 'ZZ Abschnitt', 'visible': 1, 'cmlist': [_cmid]}
          ],
          'cm': [
            {'id': _cmid, 'module': 'page', 'name': 'ZZ Seite', 'visible': 1, 'sectionid': 1}
          ],
        });
  }

  String _zeile(String label, String typ, String inhalt) =>
      '<div class="fitem row"><label class="col-form-label">$label</label>'
      '<div class="felement" data-fieldtype="$typ">$inhalt</div></div>';

  String _formular() {
    ladungen++;
    beimLaden(ladungen);
    final escape = const HtmlEscape().convert;
    // Wie Moodle: Sitzung, Entwurfsnummer, aufgeklappte Bereiche und die
    // Uhrzeit eines ausgeschalteten Datums stehen bei jedem Laden neu da.
    return '<form class="mform" method="post" action="$basis/course/modedit.php">'
        '<input type="hidden" name="sesskey" value="${MoodleDoppel.sesskey}">'
        '<input type="hidden" name="modulename" value="page">'
        '<input type="hidden" name="_qf__mod_page_mod_form" value="1">'
        '<input type="hidden" name="mform_isexpanded_id_general" value="$ladungen">'
        '<input type="hidden" name="course" value="${MoodleDoppel.kurs}">'
        '<input type="hidden" name="update" value="$_cmid">'
        '<input type="hidden" name="revision" value="$revision">'
        '<input type="hidden" name="completionunlocked" value="${revision > 1 ? 0 : 1}">'
        '${_zeile('Name', 'text', '<input type="text" name="name" value="ZZ Seite">')}'
        '${_zeile('Beschreibung zeigen', 'checkbox', '<input type="checkbox" name="showdescription" value="1"${beschreibungZeigen ? ' checked' : ''}>')}'
        '${_zeile('Bemerkung', 'text', '<input type="text" name="bemerkung" value="$bemerkung">')}'
        '${_zeile('Kennwort', 'passwordunmask', '<input type="password" name="password" value="$geheim">')}'
        '${_zeile('Gruppenmodus', 'select', '<select name="groupmode">'
            '<option value="0"${modusWert == 0 ? ' selected' : ''}>Keine Gruppen</option>'
            '<option value="1"${modusWert == 1 ? ' selected' : ''}>Getrennte Gruppen</option></select>')}'
        '${_zeile('Erwarteter Abschluss', 'date_time_selector', '<select name="completionexpected[minute]">'
            '<option value="${ladungen % 60}" selected>${ladungen % 60}</option></select>'
            '<input type="checkbox" name="completionexpected[enabled]" value="1">')}'
        '${_zeile('Seiteninhalt', 'editor', '<textarea name="page[text]">${escape(html)}</textarea>'
            '<input type="hidden" name="page[itemid]" value="${700 + ladungen}">')}'
        '<input type="submit" name="submitbutton2" value="Speichern und zum Kurs"></form>';
  }
}

late _Doppel _doppel;
late SchreibPruefstand _stand;

Future<Map<String, Object?>> _vorbereiten() async {
  final gelesen = await _stand.ohneFreigabe('aktivitaet_lesen', {'cmid': _cmid});
  final ordner = RegExp(r'Ordner: (.+?cm-\d+)').firstMatch(gelesen)![1]!;
  File('$ordner/page.html').writeAsStringSync('<p>ZZ neu</p>');
  return {'ordner': ordner};
}

void main() {
  test('Lernlandkarte anlegen: die gewürfelte Kartenkennung ist keine Abweichung, eine andere Einstellung schon', () {
    List<MapEntry<String, String>> formular(String kennung, {String breite = '100'}) => [
          const MapEntry('modulename', 'learningmap'),
          const MapEntry('add', 'learningmap'),
          MapEntry('svgcode', '<svg id="learningmap-svgmap-$kennung"></svg>'),
          MapEntry('placestore', '{"mapid":"$kennung"}'),
          MapEntry('zzbreite', breite),
        ];
    expect(uebrigeFelderAbweichung(formular('a1'), formular('b2'), gespeichert: false), isEmpty);
    expect(uebrigeFelderAbweichung(formular('a1'), formular('b2', breite: '50'), gespeichert: false), ['zzbreite']);
  });

  test('ein leerer Ast in den Voraussetzungen zählt nicht als leerer Baum', () {
    List<MapEntry<String, String>> formular(String baum) => [MapEntry('availabilityconditionsjson', baum)];
    expect(uebrigeFelderAbweichung(formular('{"op":"&","c":[]}'), formular('')), isEmpty);
    expect(uebrigeFelderAbweichung(formular('{"op":"&","c":[{"op":"|","c":[]},{"type":"date"}]}'), formular('')),
        ['availabilityconditionsjson']);
  });

  setUp(() async {
    _doppel = _Doppel();
    _stand = await SchreibPruefstand.starten(_doppel);
  });
  tearDown(() => _stand.stoppen());

  test('Werte, die Moodle neu vergibt, sind keine Abweichung', () async {
    final a = await _stand.mitFreigabe('aendern', await _vorbereiten(), ja: true);
    expect(a.antwort, contains('verified: true'));
    expect(_doppel.html, '<p>ZZ neu</p>');
  });

  test('Ein anderes Feld weicht vor dem Absenden ab: nichts gesendet, keine Sperre', () async {
    final args = await _vorbereiten();
    final bisher = _doppel.ladungen;
    // Zwischen dem Laden zum Ausfüllen und dem Absenden hat jemand geändert.
    _doppel.beimLaden = (n) {
      if (n >= bisher + 3) {
        _doppel.bemerkung = 'ZZ von Hand';
        _doppel.geheim = _geheimNeu;
      }
    };
    final a = await _stand.mitFreigabe('aendern', args, ja: true);
    expect(a.antwort, contains('Nichts gesendet'));
    expect(a.antwort, contains('„Bemerkung" (bemerkung)'));
    expect(a.antwort, contains('„Kennwort" (password)'));
    expect(a.antwort, isNot(contains('ZZ-geheim')));
    expect(a.antwort, isNot(contains('ZZ von Hand')));
    expect(_doppel.schreibversuche, isEmpty);
    expect(_stand.sperren, isEmpty);
  });

  test('Speichern ohne Angabe der Felder sendet nichts', () async {
    await expectLater(
      _stand.zugang.senden('/course/modedit.php', [const MapEntry('update', '$_cmid')]),
      throwsA(isA<MoodleFehler>().having((e) => e.meldung, 'meldung', contains('Nichts gesendet'))),
    );
    expect(_doppel.schreibversuche, isEmpty);
  });

  test('Moodle ändert beim Speichern anderes mit: genannt, verified false, ohne geheime Werte', () async {
    _doppel.beimSpeichern = () {
      _doppel.beschreibungZeigen = true;
      _doppel.bemerkung = 'ZZ umgeschrieben';
      _doppel.geheim = _geheimNeu;
      _doppel.modusWert = 1;
    };
    final a = await _stand.mitFreigabe('aendern', await _vorbereiten(), ja: true);
    expect(a.antwort, contains('verified: false'));
    expect(a.antwort, contains('„Beschreibung zeigen" (showdescription): nein → ja'));
    expect(a.antwort, contains('„Gruppenmodus" (groupmode): Keine Gruppen → Getrennte Gruppen'));
    // Nicht beschrieben: nur die Beschriftung.
    expect(a.antwort, contains('„Bemerkung" (bemerkung)'));
    expect(a.antwort, isNot(contains('ZZ umgeschrieben')));
    expect(a.antwort, isNot(contains('ZZ-geheim')));
  });
}
