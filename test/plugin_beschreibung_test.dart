// Die Beschreibungsdatei eines Plugins (plugin.json, E35): Sie wird gelesen,
// ohne Code des Plugins auszuführen. Eine Datei, die sich nicht lesen lässt
// oder eine Regel bricht, hält das Plugin vom Laden ab, mit einem Grund auf
// Deutsch -- der nie Inhalte aus der Datei nennt (E11).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/plugin/beschreibung.dart';

Map<String, Object?> _vollstaendig() => {
      'name': 'Beispiel-Plugin',
      'shortName': 'beispiel',
      'version': '1.2.3',
      'apiVersion': 3,
      'tools': true,
      'program': 'bin/beispiel.exe',
      'publisher': 'Beispiel-Projekt',
      'updateSources': ['beispiel-verein/beispiel-plugin', 'beispiel/beispiel-plugin'],
      'additionalAddresses': [
        {'pattern': '/mod/beispiel/*', 'access': 'lesen', 'reason': 'Liest die Seiten der Aktivität.'},
        {'pattern': '/mod/beispiel/save.php', 'access': 'schreiben', 'reason': 'Speichert die Einstellungen.'},
      ],
      'actions': [
        {'id': 'fenster', 'text': 'Übersicht öffnen', 'forAi': true},
        {'id': 'einstellungen', 'text': 'Einstellungen …'},
        {'id': 'abgleich', 'text': 'Jetzt abgleichen', 'forAi': true, 'timeout': 900},
      ],
      'optionalSkills': {'beispiel-skill': 'Ein wählbarer Skill.'},
      'developmentPort': 47900,
    };

Map<String, Object?> _minimal() => {
      'name': 'Beispiel',
      'shortName': 'beispiel',
      'version': '1',
      'apiVersion': 3,
      'program': 'beispiel.exe',
      'publisher': 'Beispiel-Projekt',
    };

/// Der Grund, aus dem [j] abgewiesen wird; null, wenn die Datei gültig ist.
String? _grund(Map<String, Object?> j) {
  try {
    PluginBeschreibung.ausJson(j);
    return null;
  } on PluginFehler catch (e) {
    return e.grund;
  }
}

Map<String, Object?> _mit(Map<String, Object?> j, String feld, Object? wert) => {...j, feld: wert};

Map<String, Object?> _ohne(Map<String, Object?> j, String feld) => {...j}..remove(feld);

void main() {
  group('Lesen', () {
    test('an interface 2 manifest says that a new plugin version is needed', () {
      expect(_grund({'name': 'Beispiel', 'kurzname': 'beispiel', 'schnittstelle': 2}), contains('neue Version des Plugins'));
    });

    test('alle Felder der Schnittstelle 3 werden verstanden', () {
      final b = PluginBeschreibung.ausJson(_vollstaendig());
      expect(b.name, 'Beispiel-Plugin');
      expect(b.kurzname, 'beispiel');
      expect(b.version, '1.2.3');
      expect(b.schnittstelle, 3);
      expect(b.werkzeuge, isTrue);
      expect(b.programm, 'bin/beispiel.exe');
      expect(b.herkunft, 'Beispiel-Projekt');
      expect(b.updateQuellen, ['beispiel-verein/beispiel-plugin', 'beispiel/beispiel-plugin']);
      expect(b.zusatzadressen, hasLength(2));
      expect(b.zusatzadressen[0].muster.text, '/mod/beispiel/*');
      expect(b.zusatzadressen[0].art, ZugriffsArt.lesen);
      expect(b.zusatzadressen[0].grund, 'Liest die Seiten der Aktivität.');
      expect(b.zusatzadressen[1].art, ZugriffsArt.schreiben);
      expect(b.aktionen, hasLength(3));
      expect(b.aktionen[0].kennung, 'fenster');
      expect(b.aktionen[0].text, 'Übersicht öffnen');
      expect(b.aktionen[0].fuerKi, isTrue);
      expect(b.aktionen[0].zeitgrenze, isNull);
      expect(b.aktionen[0].wirksameZeitgrenze, aktionZeitgrenzeVorgabe);
      expect(b.aktionen[0].istFenster, isTrue);
      expect(b.aktionen[1].kennung, 'einstellungen');
      expect(b.aktionen[1].fuerKi, isFalse);
      expect(b.aktionen[1].istFenster, isFalse);
      expect(b.aktionen[2].kennung, 'abgleich');
      expect(b.aktionen[2].zeitgrenze, 900);
      expect(b.aktionen[2].wirksameZeitgrenze, 900);
      expect(b.wahlSkills, {'beispiel-skill': 'Ein wählbarer Skill.'});
      expect(b.entwicklungsPort, 47900);
    });

    test('ohne die freiwilligen Felder gelten leere Listen, werkzeuge false und kein Entwicklungsport', () {
      final b = PluginBeschreibung.ausJson(_minimal());
      expect(b.werkzeuge, isFalse);
      expect(b.aktionen, isEmpty);
      expect(b.updateQuellen, isEmpty);
      expect(b.zusatzadressen, isEmpty);
      expect(b.wahlSkills, isEmpty);
      expect(b.skills, isEmpty);
      expect(b.entwicklungsPort, isNull);
    });

    test('Text mit Byte-Order-Mark, wie ihn Editoren unter Windows schreiben, wird gelesen', () {
      final b = PluginBeschreibung.ausText('\uFEFF${jsonEncode(_minimal())}');
      expect(b.kurzname, 'beispiel');
    });

    test('unbekannte Felder werden überlesen, auch eine höhere Schnittstellenversion', () {
      final b = PluginBeschreibung.ausJson({..._minimal(), 'apiVersion': 7, 'irgendwas': true});
      expect(b.schnittstelle, 7, reason: 'ob die App sie bietet, prüft ein späterer Schritt');
    });

    test('Text, der kein JSON ist, und JSON, das kein Objekt ist, werden abgewiesen, ohne den Inhalt zu nennen', () {
      for (final text in ['das ist geheim', '[1, 2]', '"geheim"', '']) {
        try {
          PluginBeschreibung.ausText(text);
          fail('hätte abweisen müssen: $text');
        } on PluginFehler catch (e) {
          expect(e.grund, isNotEmpty);
          expect(e.grund, isNot(contains('geheim')));
        }
      }
    });
  });

  group('Pflichtfelder', () {
    for (final feld in ['name', 'shortName', 'version', 'apiVersion', 'program', 'publisher']) {
      test('„$feld" fehlt: abgewiesen, der Grund nennt das Feld', () {
        expect(_grund(_ohne(_minimal(), feld)), contains('„$feld“'));
      });
    }

    test('ein Text, der leer ist oder nur aus Leerzeichen besteht, zählt als fehlend', () {
      for (final feld in ['name', 'version', 'publisher']) {
        expect(_grund(_mit(_minimal(), feld, '   ')), contains('„$feld“'), reason: feld);
        expect(_grund(_mit(_minimal(), feld, '')), contains('„$feld“'), reason: feld);
      }
    });

    test('ein Feld vom falschen Typ wird abgewiesen', () {
      expect(_grund(_mit(_minimal(), 'name', 5)), contains('„name“'));
      expect(_grund(_mit(_minimal(), 'apiVersion', '1')), contains('„apiVersion“'));
      expect(_grund(_mit(_minimal(), 'apiVersion', 1.5)), contains('„apiVersion“'));
    });

    test('Steuerzeichen in Texten werden abgewiesen: Sie könnten Zeilen im Protokoll fälschen', () {
      for (final feld in ['name', 'version', 'publisher']) {
        expect(_grund(_mit(_minimal(), feld, 'Zeile 1\nZeile 2')), contains('Steuerzeichen'), reason: feld);
      }
    });

    // Umbruch-, Richtungs- und Nullbreitenzeichen: unsichtbar im Dialog der
    // Zustimmung, aber geeignet, dort Text umzustellen oder vorzutäuschen.
    final unsichtbar = <String, int>{
      'Wagenrücklauf': 0x0D,
      'NEL': 0x85,
      'Zeilentrenner': 0x2028,
      'Absatztrenner': 0x2029,
      'Links-rechts-Marke': 0x200E,
      'Rechts-links-Marke': 0x200F,
      'Rechts-links-Einbettung': 0x202B,
      'Richtungsüberschreibung': 0x202E,
      'Richtungsisolierung': 0x2066,
      'Ende der Isolierung': 0x2069,
      'Nullbreitenleerzeichen': 0x200B,
      'Nullbreitenverbinder': 0x200D,
      'Wortverbinder': 0x2060,
      'BOM im Text': 0xFEFF,
    };

    test('Umbruch-, Richtungs- und Nullbreitenzeichen in den angezeigten Texten werden abgewiesen', () {
      unsichtbar.forEach((art, c) {
        final z = 'Bei${String.fromCharCode(c)}spiel';
        for (final feld in ['name', 'version', 'publisher']) {
          final g = _grund(_mit(_minimal(), feld, z));
          expect(g, contains('„$feld“'), reason: '$art in $feld');
          expect(g, isNot(contains('Bei')), reason: 'der Grund nennt keine Inhalte');
        }
        final adresse = {'pattern': '/mod/beispiel/*', 'access': 'lesen', 'reason': z};
        expect(_grund(_mit(_minimal(), 'additionalAddresses', [adresse])), contains('„reason“'), reason: art);
        expect(_grund(_mit(_minimal(), 'optionalSkills', {'beispiel-x': z})), contains('„optionalSkills“'), reason: art);
      });
    });

    test('Höchstlängen: Name 60, Version 30, Herkunft 100, Grund und Skill-Beschreibung je 300 Zeichen', () {
      const grenzen = {'name': 60, 'version': 30, 'publisher': 100};
      grenzen.forEach((feld, n) {
        expect(_grund(_mit(_minimal(), feld, 'x' * n)), isNull, reason: feld);
        final g = _grund(_mit(_minimal(), feld, 'x' * (n + 1)));
        expect(g, contains('„$feld“'), reason: feld);
        expect(g, contains('$n'), reason: feld);
      });
      Map<String, Object?> mitGrund(String grund) =>
          _mit(_minimal(), 'additionalAddresses', [{'pattern': '/mod/beispiel/*', 'access': 'lesen', 'reason': grund}]);
      expect(_grund(mitGrund('x' * 300)), isNull);
      expect(_grund(mitGrund('x' * 301)), allOf(contains('Zusatzadresse 1'), contains('„reason“'), contains('300')));
      expect(_grund(_mit(_minimal(), 'optionalSkills', {'beispiel-x': 'x' * 300})), isNull);
      expect(_grund(_mit(_minimal(), 'optionalSkills', {'beispiel-x': 'x' * 301})), allOf(contains('„optionalSkills“'), contains('300')));
    });

    test('die Schnittstellenversion ist eine ganze Zahl ab 1', () {
      expect(_grund(_mit(_minimal(), 'apiVersion', 1)), isNull);
      expect(_grund(_mit(_minimal(), 'apiVersion', 0)), contains('„apiVersion“'));
      expect(_grund(_mit(_minimal(), 'apiVersion', -1)), contains('„apiVersion“'));
    });
  });

  group('Kurzname', () {
    test('Kleinbuchstaben und Ziffern, mit einem Buchstaben am Anfang, höchstens zwölf Zeichen', () {
      for (final k in ['a', 'beispiel', 'abc123', 'abcdefghijkl']) {
        expect(_grund(_mit(_minimal(), 'shortName', k)), isNull, reason: k);
      }
      expect(kurznameHoechstens, 12);
    });

    test('zu lang: Der Werkzeugname passte nicht mehr in die 64 Zeichen von Claude Code', () {
      final grund = _grund(_mit(_minimal(), 'shortName', 'abcdefghijklm'));
      expect(grund, contains('12'));
      expect(grund, contains('64'));
    });

    test('Großbuchstaben, Ziffer am Anfang, Bindestrich, Unterstrich, Leerzeichen und Umlaute sind ungültig', () {
      for (final k in ['Beispiel', '1abc', 'ab-c', 'ab_c', 'ab c', 'bäume', '']) {
        expect(_grund(_mit(_minimal(), 'shortName', k)), isNotNull, reason: k);
      }
    });

    test('der Grund nennt den Kurznamen nicht', () {
      expect(_grund(_mit(_minimal(), 'shortName', 'Geheim!')), isNot(contains('Geheim')));
    });
  });

  group('Programm', () {
    test('ein relativer Pfad innerhalb des Plugin-Ordners', () {
      for (final p in ['beispiel.exe', 'bin/beispiel.exe', r'bin\beispiel.exe', './beispiel.exe', 'a/./b.exe']) {
        expect(_grund(_mit(_minimal(), 'program', p)), isNull, reason: p);
      }
    });

    test('absolut, mit Laufwerk, mit „..", ein Ordner oder leer: abgewiesen', () {
      for (final p in [
        '/usr/bin/beispiel',
        r'\beispiel.exe',
        r'C:\beispiel.exe',
        'C:beispiel.exe',
        '../beispiel.exe',
        'bin/../../beispiel.exe',
        r'bin\..\..\beispiel.exe',
        'bin/',
        '.',
        '',
        'beispiel.exe:strom',
        'bei\u0000spiel.exe',
      ]) {
        expect(_grund(_mit(_minimal(), 'program', p)), contains('„program“'), reason: p);
      }
    });
  });

  group('Update-Quellen', () {
    test('nur GitHub-Repositorys der Form Besitzer/Name', () {
      expect(_grund(_mit(_minimal(), 'updateSources', ['verein/projekt'])), isNull);
      for (final q in ['https://github.com/verein/projekt', 'projekt', 'a/b/c', 'verein/../x', 'a/b?x', '']) {
        expect(_grund(_mit(_minimal(), 'updateSources', [q])), contains('„updateSources“'), reason: q);
      }
    });

    test('keine Liste oder ein Eintrag, der kein Text ist', () {
      expect(_grund(_mit(_minimal(), 'updateSources', 'verein/projekt')), contains('„updateSources“'));
      expect(_grund(_mit(_minimal(), 'updateSources', [1])), contains('„updateSources“'));
    });
  });

  group('Zusatzadressen', () {
    Map<String, Object?> mit(Map<String, Object?> adresse) => _mit(_minimal(), 'additionalAddresses', [adresse]);
    final gut = {'pattern': '/mod/beispiel/*', 'access': 'lesen', 'reason': 'Liest die Seiten.'};

    test('Art „lesen" und „schreiben"', () {
      expect(_grund(mit(gut)), isNull);
      expect(_grund(mit({...gut, 'access': 'schreiben'})), isNull);
    });

    test('jede Angabe ist Pflicht, und die Art ist eine von beiden', () {
      for (final feld in ['pattern', 'access', 'reason']) {
        final g = _grund(mit({...gut}..remove(feld)));
        expect(g, contains('Zusatzadresse 1'), reason: feld);
        expect(g, contains('„$feld“'), reason: feld);
      }
      expect(_grund(mit({...gut, 'access': 'löschen'})), contains('„access“'));
      expect(_grund(mit({...gut, 'access': 'Lesen'})), contains('„access“'));
      expect(_grund(mit({...gut, 'reason': ' '})), contains('„reason“'));
    });

    test('ein ungültiges Muster nennt den Grund und die Nummer der Zusatzadresse', () {
      final g = _grund(_mit(_minimal(), 'additionalAddresses', [
        gut,
        {...gut, 'pattern': '/mod/x?geheim=1'},
      ]));
      expect(g, contains('Zusatzadresse 2'));
      expect(g, contains('Parameter'));
      expect(g, isNot(contains('geheim')));
    });

    test('ein Muster in einem gesperrten Bereich hält das Plugin vom Laden ab und nennt den Bereich', () {
      final erwartet = {
        '/admin/*': 'Web-Services im Adminbereich',
        '/admin/webservice/*': 'Web-Services im Adminbereich',
        '/admin/tool/oauth2/*': 'OAuth2-Dienste im Adminbereich',
        '/login/index.php': 'Anmeldung',
        '/auth/*': 'Anmeldeverfahren',
        '/webservice/*': 'Web-Services',
        '/user/managetoken.php': 'Seite für Zugangsschlüssel',
        '/user/editadvanced.php': 'Konto- und Passwortbearbeitung',
        '/*': 'Anmeldung',
        '/a*': 'Anmeldeverfahren',
        '/*/x.php': 'Anmeldung',
        '/login*': 'Anmeldung',
      };
      erwartet.forEach((muster, bereich) {
        final g = _grund(mit({...gut, 'pattern': muster}));
        expect(g, contains(bereich), reason: muster);
        expect(g, contains('Zusatzadresse 1'), reason: muster);
        expect(g, isNot(contains(muster)), reason: 'der Grund nennt das Muster nicht, nur die Nummer');
      });
    });

    test('harmlose Muster und konkrete Admin-Adressen gehen durch', () {
      for (final muster in ['/mod/beispiel/view.php', '/pluginfile.php/*', '/admin/settings.php', '/admin/tool/task/*']) {
        expect(_grund(mit({...gut, 'pattern': muster})), isNull, reason: muster);
      }
    });

    test('keine Liste oder ein Eintrag, der kein Objekt ist', () {
      expect(_grund(_mit(_minimal(), 'additionalAddresses', {'pattern': '/x'})), contains('„additionalAddresses“'));
      expect(_grund(_mit(_minimal(), 'additionalAddresses', ['/mod/x'])), contains('Zusatzadresse 1'));
    });
  });

  group('Skills, Entwicklungsport', () {
    test('wählbare Skills: Name und Beschreibung, beide Text', () {
      expect(_grund(_mit(_minimal(), 'optionalSkills', {'a': 'b'})), isNull);
      expect(_grund(_mit(_minimal(), 'optionalSkills', ['a'])), contains('„optionalSkills“'));
      expect(_grund(_mit(_minimal(), 'optionalSkills', {'a': 1})), contains('„optionalSkills“'));
      expect(_grund(_mit(_minimal(), 'optionalSkills', {'a': ''})), contains('„optionalSkills“'));
    });

    test('Skills, die immer dabei sind: eine Liste von Namen, ohne Doppel und nicht zugleich wählbar', () {
      expect(_grund(_mit(_minimal(), 'skills', ['beispiel', 'beispiel-mehr'])), isNull);
      expect(PluginBeschreibung.ausJson(_mit(_minimal(), 'skills', ['beispiel'])).skills, ['beispiel']);
      expect(PluginBeschreibung.ausJson(_minimal()).skills, isEmpty);
      expect(_grund(_mit(_minimal(), 'skills', 'beispiel')), contains('„skills“'));
      expect(_grund(_mit(_minimal(), 'skills', [1])), contains('„skills“'));
      expect(_grund(_mit(_minimal(), 'skills', [''])), contains('„skills“'));
      expect(_grund(_mit(_minimal(), 'skills', ['a${String.fromCharCode(10)}b'])), contains('„skills“'));
      expect(_grund(_mit(_minimal(), 'skills', ['beispiel', 'beispiel'])), contains('zweimal'));
      final beides = _mit(_mit(_minimal(), 'skills', ['beispiel-x']), 'optionalSkills', {'beispiel-x': 'Text'});
      final grund = _grund(beides);
      expect(grund, contains('„optionalSkills“'));
      expect(grund, isNot(contains('beispiel-x')), reason: 'der Grund nennt keine Inhalte');
    });

    test('Entwicklungsport: eine Portnummer', () {
      for (final port in [1, 47900, 65535]) {
        expect(_grund(_mit(_minimal(), 'developmentPort', port)), isNull, reason: '$port');
      }
      for (final port in [0, -5, 65536, '47900', 1.5]) {
        expect(_grund(_mit(_minimal(), 'developmentPort', port)), contains('„developmentPort“'), reason: '$port');
      }
    });
  });

  group('Werkzeuge und Aktionen (Schnittstelle 2)', () {
    Map<String, Object?> mitAktion(Object? aktion) => _mit(_minimal(), 'actions', [aktion]);
    final gut = {'id': 'abgleich', 'text': 'Jetzt abgleichen'};

    test('werkzeuge ist ein Wahrheitswert mit Vorgabe false', () {
      expect(PluginBeschreibung.ausJson(_minimal()).werkzeuge, isFalse);
      expect(PluginBeschreibung.ausJson(_mit(_minimal(), 'tools', false)).werkzeuge, isFalse);
      expect(PluginBeschreibung.ausJson(_mit(_minimal(), 'tools', true)).werkzeuge, isTrue);
      for (final falsch in ['true', 1, 0, <String>[]]) {
        expect(_grund(_mit(_minimal(), 'tools', falsch)), contains('„tools“'), reason: '$falsch');
      }
    });

    test('aktionen: keine Liste oder ein Eintrag, der kein Objekt ist', () {
      expect(_grund(_mit(_minimal(), 'actions', {'id': 'a', 'text': 'A'})), contains('„actions“'));
      expect(_grund(_mit(_minimal(), 'actions', ['abgleich'])), contains('Aktion 1'));
    });

    test('kennung: Pflicht, Kleinbuchstaben, Ziffern und Unterstrich, eindeutig, ohne Inhalt im Fehler', () {
      for (final k in ['fenster', 'abgleich_2', '0_start', 'a']) {
        expect(_grund(mitAktion({...gut, 'id': k})), isNull, reason: k);
      }
      expect(_grund(mitAktion({'text': 'Ohne Kennung'})), allOf(contains('Aktion 1'), contains('„id“')));
      for (final k in ['', '   ', 'Abgleich', 'ab-gleich', 'ab gleich', 'übung', 'geheim!']) {
        final g = _grund(mitAktion({...gut, 'id': k}));
        expect(g, allOf(contains('Aktion 1'), contains('„id“')), reason: k);
        expect(g, isNot(contains('geheim')), reason: 'der Grund nennt keine Inhalte');
      }
      expect(_grund(mitAktion({...gut, 'id': 1})), allOf(contains('Aktion 1'), contains('„id“')));
      final doppelt = _mit(_minimal(), 'actions', [gut, {...gut, 'text': 'Nochmal'}]);
      expect(_grund(doppelt), allOf(contains('Aktion 2'), contains('Kennung')));
    });

    test('kennung: <kurzname>_<kennung> darf höchstens 40 Zeichen haben', () {
      // kurzname 'beispiel' (8) + '_' (1) = 9 -> 31 Zeichen Kennung = 40 gesamt.
      expect(_grund(mitAktion({...gut, 'id': 'a' * 31})), isNull);
      final g = _grund(mitAktion({...gut, 'id': 'a' * 32}));
      expect(g, allOf(contains('Aktion 1'), contains('„id“'), contains('40')));
    });

    test('text: Pflicht, höchstens 60 Zeichen, keine Steuer- oder unsichtbaren Zeichen', () {
      expect(_grund(mitAktion({'id': 'a'})), allOf(contains('Aktion 1'), contains('„text“')));
      expect(_grund(mitAktion({...gut, 'text': ''})), allOf(contains('Aktion 1'), contains('„text“')));
      expect(_grund(mitAktion({...gut, 'text': '   '})), allOf(contains('Aktion 1'), contains('„text“')));
      expect(_grund(mitAktion({...gut, 'text': 'x' * 60})), isNull);
      expect(
        _grund(mitAktion({...gut, 'text': 'x' * 61})),
        allOf(contains('Aktion 1'), contains('„text“'), contains('60')),
      );
      final g = _grund(mitAktion({...gut, 'text': 'Geheim\nZeile'}));
      expect(g, allOf(contains('Aktion 1'), contains('„text“'), contains('Steuerzeichen')));
      expect(g, isNot(contains('Geheim')));
    });

    test('fuerKi: Wahrheitswert mit Vorgabe false', () {
      expect(PluginBeschreibung.ausJson(mitAktion(gut)).aktionen.single.fuerKi, isFalse);
      expect(PluginBeschreibung.ausJson(mitAktion({...gut, 'forAi': true})).aktionen.single.fuerKi, isTrue);
      expect(PluginBeschreibung.ausJson(mitAktion({...gut, 'forAi': false})).aktionen.single.fuerKi, isFalse);
      for (final falsch in ['true', 1]) {
        expect(_grund(mitAktion({...gut, 'forAi': falsch})), allOf(contains('Aktion 1'), contains('„forAi“')));
      }
    });

    test('zeitgrenze: ganze Zahl ab 1 in Sekunden, Vorgabe 300, Werte über 3600 gelten als 3600', () {
      final ohne = PluginBeschreibung.ausJson(mitAktion(gut)).aktionen.single;
      expect(ohne.zeitgrenze, isNull);
      expect(ohne.wirksameZeitgrenze, 300);

      final normal = PluginBeschreibung.ausJson(mitAktion({...gut, 'timeout': 120})).aktionen.single;
      expect(normal.zeitgrenze, 120);
      expect(normal.wirksameZeitgrenze, 120);

      final gekappt = PluginBeschreibung.ausJson(mitAktion({...gut, 'timeout': 9999})).aktionen.single;
      expect(gekappt.zeitgrenze, 3600);
      expect(gekappt.wirksameZeitgrenze, 3600);

      for (final falsch in [0, -10, 1.5, '60', true]) {
        expect(
          _grund(mitAktion({...gut, 'timeout': falsch})),
          allOf(contains('Aktion 1'), contains('„timeout“')),
          reason: '$falsch',
        );
      }
    });
  });

  group('Ohne Programm (E46)', () {
    Map<String, Object?> nurSkill() => _ohne(_mit(_minimal(), 'skills', ['beispiel']), 'program');

    test('programm ist freiwillig; fehlt es oder ist es null, gibt es kein Programm und keinen Weg zur KI', () {
      for (final j in [nurSkill(), _mit(nurSkill(), 'program', null)]) {
        final b = PluginBeschreibung.ausJson(j);
        expect(b.programm, isNull);
        expect(b.hatWegZurKi, isFalse);
      }
      final wahl = _ohne(_mit(_minimal(), 'optionalSkills', {'beispiel': 'Ein Skill.'}), 'program');
      expect(PluginBeschreibung.ausJson(wahl).programm, isNull);
    });

    test('ein leeres programm ist ein Fehler, nicht „kein Programm“', () {
      expect(_grund(_mit(nurSkill(), 'program', ' ')), contains('„program“'));
    });

    test('ohne Programm braucht es mindestens einen Skill', () {
      expect(_grund(_ohne(_minimal(), 'program')), allOf(contains('„program“'), contains('Skill')));
    });

    test('was einen laufenden Prozess braucht, gibt es ohne Programm nicht', () {
      for (final (feld, wert) in <(String, Object)>[
        ('tools', true),
        ('actions', [
          {'id': 'fenster', 'text': 'Öffnen'},
        ]),
        ('additionalAddresses', [
          {'pattern': '/mod/beispiel/view.php', 'access': 'lesen', 'reason': 'Liest.'},
        ]),
        ('arguments', ['server.js']),
        ('developmentPort', 47900),
      ]) {
        expect(_grund(_mit(nurSkill(), feld, wert)), allOf(contains('„$feld“'), contains('„program“')), reason: feld);
      }
      expect(_grund(_mit(_mit(nurSkill(), 'tools', false), 'actions', <Object>[])), isNull);
    });
  });

  group('arguments', () {
    test('Vorgabe leer; Reihenfolge und Schreibweise bleiben', () {
      expect(PluginBeschreibung.ausJson(_minimal()).argumente, isEmpty);
      final b = PluginBeschreibung.ausJson(_mit(_minimal(), 'arguments', ['app/server.js', '--leise', ' x ']));
      expect(b.argumente, ['app/server.js', '--leise', ' x ']);
    });

    test('nur eine Liste nicht leerer Texte ohne Steuerzeichen, begrenzt in Zahl und Länge', () {
      for (final falsch in <Object>[
        'server.js',
        [1],
        [''],
        ['   '],
        ['a\nb'],
        ['a\u0000'],
        ['x' * (argumentHoechstens + 1)],
        List.filled(argumenteHoechstens + 1, 'x'),
      ]) {
        expect(_grund(_mit(_minimal(), 'arguments', falsch)), contains('„arguments“'), reason: '$falsch');
      }
      expect(_grund(_mit(_minimal(), 'arguments', List.filled(argumenteHoechstens, 'x' * argumentHoechstens))), isNull);
    });
  });

  group('beschreibung und bild (Marketplace)', () {
    test('beide freiwillig', () {
      final b = PluginBeschreibung.ausJson(_minimal());
      expect(b.kurzbeschreibung, isNull);
      expect(b.bild, isNull);
      final mit = PluginBeschreibung.ausJson(
        _mit(_mit(_minimal(), 'description', ' Erklärt das Beispiel. '), 'image', 'vorschau-1.PNG'),
      );
      expect(mit.kurzbeschreibung, 'Erklärt das Beispiel.');
      expect(mit.bild, 'vorschau-1.PNG');
    });

    test('beschreibung: Text bis 300 Zeichen ohne Steuerzeichen', () {
      for (final falsch in <Object>[1, '', 'a\u202Eb', 'x' * 301]) {
        expect(_grund(_mit(_minimal(), 'description', falsch)), contains('„description“'), reason: '$falsch');
      }
      expect(_grund(_mit(_minimal(), 'description', 'x' * 300)), isNull);
    });

    test('bild: einfacher Dateiname eines Bildes, höchstens 100 Zeichen', () {
      for (final falsch in <Object>[
        1,
        '',
        '.png',
        '../bild.png',
        'a..png',
        'ordner/bild.png',
        r'ordner\bild.png',
        'c:bild.png',
        'bild.svg',
        'bild.png.exe',
        'mein bild.png',
        '${'x' * 97}.png',
      ]) {
        expect(_grund(_mit(_minimal(), 'image', falsch)), contains('„image“'), reason: '$falsch');
      }
      for (final gut in ['a.png', 'a.jpg', 'a.jpeg', 'a.webp', '${'x' * 96}.png']) {
        expect(_grund(_mit(_minimal(), 'image', gut)), isNull, reason: gut);
      }
    });
  });

}
