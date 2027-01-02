// Die Beschreibungsdatei eines Plugins (plugin.json, E35): Sie wird gelesen,
// ohne Code des Plugins auszuführen. Eine Datei, die sich nicht lesen lässt
// oder eine Regel bricht, hält das Plugin vom Laden ab, mit einem Grund auf
// Deutsch -- der nie Inhalte aus der Datei nennt (E11).

import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einrichtung/school_selection.dart';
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
      expect(b.skills, ['beispiel-skill'], reason: 'the deprecated optionalSkills count as general');
      expect(b.entwicklungsPort, 47900);
    });

    test('ohne die freiwilligen Felder gelten leere Listen, werkzeuge false und kein Entwicklungsport', () {
      final b = PluginBeschreibung.ausJson(_minimal());
      expect(b.werkzeuge, isFalse);
      expect(b.aktionen, isEmpty);
      expect(b.updateQuellen, isEmpty);
      expect(b.zusatzadressen, isEmpty);
      expect(b.regionalSkills, isEmpty);
      expect(b.skills, isEmpty);
      expect(b.entwicklungsPort, isNull);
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
  });

  group('Kurzname', () {
    test('Kleinbuchstaben und Ziffern, mit einem Buchstaben am Anfang, höchstens zwölf Zeichen', () {
      for (final k in ['a', 'beispiel', 'abc123', 'abcdefghijkl']) {
        expect(_grund(_mit(_minimal(), 'shortName', k)), isNull, reason: k);
      }
      expect(kurznameHoechstens, 12);
    });

    test('Großbuchstaben, Ziffer am Anfang, Bindestrich, Unterstrich, Leerzeichen und Umlaute sind ungültig', () {
      for (final k in ['Beispiel', '1abc', 'ab-c', 'ab_c', 'ab c', 'bäume', '']) {
        expect(_grund(_mit(_minimal(), 'shortName', k)), isNotNull, reason: k);
      }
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
  });

  group('Werkzeuge und Aktionen (Schnittstelle 2)', () {
    Map<String, Object?> mitAktion(Object? aktion) => _mit(_minimal(), 'actions', [aktion]);
    final gut = {'id': 'abgleich', 'text': 'Jetzt abgleichen'};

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
  });

  group('regionalSkills (E53)', () {
    Map<String, Object?> regional(String name, [String land = 'niedersachsen', List<String> formen = const ['bbs']]) =>
        {'name': name, 'federalState': land, 'schoolTypes': formen};

    test('read with their region; an unknown state or type is no error and fits nowhere', () {
      final b = PluginBeschreibung.ausJson(_mit(_minimal(), 'regionalSkills', [
        regional('beispiel-a'),
        regional('beispiel-b', 'atlantis', ['seefahrtschule']),
      ]));
      const teacher = SchoolSelection('niedersachsen', {'bbs'});
      expect([for (final r in b.regionalSkills) if (r.region.matches(teacher)) r.name], ['beispiel-a']);
      expect(b.allSkillNames, ['beispiel-a', 'beispiel-b']);
    });

    test('federal state or school types may be left out, but not both', () {
      final b = PluginBeschreibung.ausJson(_mit(_minimal(), 'regionalSkills', [
        {'name': 'beispiel-land', 'federalState': 'niedersachsen'},
        {'name': 'beispiel-form', 'federalState': null, 'schoolTypes': ['gymnasium']},
      ]));
      List<String> wanted(SchoolSelection s) => [for (final r in b.regionalSkills) if (r.region.matches(s)) r.name];
      expect(wanted(const SchoolSelection('niedersachsen', {'bbs'})), ['beispiel-land']);
      expect(wanted(const SchoolSelection('andere', {'gymnasium'})), ['beispiel-form']);
      expect(_grund(_mit(_minimal(), 'regionalSkills', [{'name': 'beispiel-a'}])), contains('„skills“'));
    });

    test('a malformed entry or a name used twice is refused', () {
      for (final wrong in <Object>[
        {'beispiel-a': 'text'},
        ['beispiel-a'],
        [{'name': 'beispiel-a', 'federalState': 'niedersachsen', 'schoolTypes': <String>[]}],
        [{'name': 'beispiel-a', 'federalState': 5, 'schoolTypes': ['bbs']}],
        [{'name': 'beispiel-a', 'federalState': 'niedersachsen', 'schoolTypes': 'bbs'}],
        [regional('beispiel-a'), regional('beispiel-a')],
      ]) {
        expect(_grund(_mit(_minimal(), 'regionalSkills', wrong)), contains('regionalSkills'), reason: '$wrong');
      }
      final twice = _mit(_mit(_minimal(), 'skills', ['beispiel-a']), 'regionalSkills', [regional('beispiel-a')]);
      expect(_grund(twice), contains('regionalSkills'));
    });

    test('a plugin without program may bring regional skills only', () {
      final b = PluginBeschreibung.ausJson(_ohne(_mit(_minimal(), 'regionalSkills', [regional('beispiel')]), 'program'));
      expect(b.programm, isNull);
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
