// Die Liste des Marketplace (`moocp-plugins.json`, E46): Lesen, Regeln für
// kaputte Angaben, Zielgruppen und Suche. Erfundene Beispiele.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/marketplace/liste.dart';

String _liste(List<Object?> plugins, {Object? format = 1}) => jsonEncode({'format': format, 'plugins': plugins});

void main() {
  test('liest Pflichtangaben, Zielgruppen, „eingestellt“ und Rückrufe; Unbekanntes wird überlesen', () {
    final l = MarketplaceListe.ausText(_liste([
      {
        'shortName': 'beispiel',
        'repository': 'beispiel-org/moocp-beispiel',
        'audiences': ['Sek I', 'BBS', 'Unsinn', 7],
        'discontinued': {'reason': 'Wird nicht mehr gepflegt.'},
        'recalls': [
          {'versions': ['1.0.0'], 'reason': 'Sicherheitslücke.'},
          {'reason': 'Alles.'},
        ],
        'neuesFeld': true,
      },
    ]));
    final e = l.eintraege.single;
    expect(e.kurzname, 'beispiel');
    expect(e.repository, 'beispiel-org/moocp-beispiel');
    expect(e.zielgruppen, {'Sek I', 'BBS'});
    expect(e.eingestellt, 'Wird nicht mehr gepflegt.');
    expect(e.rueckrufe.first.versionen, ['1.0.0']);
    expect(e.rueckrufFuer('1.0.0')?.grund, 'Sicherheitslücke.');
    expect(e.rueckrufFuer('2.0.0')?.grund, 'Alles.', reason: 'ohne Versionen gilt er für das ganze Plugin');
    expect(e.ganzZurueckgerufen, isTrue);
  });

  test('ein unbrauchbarer Eintrag fällt allein weg, ein doppelter Kurzname auch', () {
    final l = MarketplaceListe.ausText(_liste([
      {'shortName': 'gut', 'repository': 'beispiel-org/gut'},
      {'shortName': 'Schlecht', 'repository': 'beispiel-org/x'},
      {'shortName': 'boese', 'repository': 'x/y/../../../users/z'},
      {'repository': 'beispiel-org/ohne'},
      'Text',
      {'shortName': 'gut', 'repository': 'beispiel-org/zweiter'},
    ]));
    expect(l.eintraege.map((e) => e.repository), ['beispiel-org/gut']);
    expect(l.eintraege.single.zielgruppen, isEmpty);
    expect(l.eintraege.single.ganzZurueckgerufen, isFalse);
  });

  test('unbekanntes Format, kaputtes JSON oder falsche Form sind kein Stand', () {
    for (final text in ['{', '[]', _liste([], format: 2), _liste([], format: null), '{"format":1}', '{"format":1,"plugins":{}}']) {
      expect(() => MarketplaceListe.ausText(text), throwsFormatException, reason: text);
    }
  });

  test('eine leere Liste ist gültig', () {
    expect(MarketplaceListe.ausText(_liste([])).eintraege, isEmpty);
  });

  test('ohne Zielgruppe gilt ein Plugin für alle; „Alle“ zeigt alles', () {
    expect(zielgruppePasst(const {}, 'BBS'), isTrue);
    expect(zielgruppePasst(const {'BBS'}, 'BBS'), isTrue);
    expect(zielgruppePasst(const {'Sek I'}, 'BBS'), isFalse);
    expect(zielgruppePasst(const {'Sek I'}, null), isTrue);
  });

  test('die Suche prüft Name, Kurzname und Kurzbeschreibung ohne Groß- und Kleinschreibung', () {
    bool passt(String s) => suchePasst(s, const ['Muster-Zeitplaner', 'zeit', 'Verteilt Stunden', null]);
    expect(passt(''), isTrue);
    expect(passt('ZEITPL'), isTrue);
    expect(passt('  stunden '), isTrue);
    expect(passt('raum'), isFalse);
  });
}
