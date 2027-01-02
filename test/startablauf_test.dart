import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/profil_sitzungen.dart';

void main() {
  test('gebundenes Debug-Testprofil meldet sich vor wartender Einrichtung an', () async {
    final aufrufe = <String>[];

    final bereit = await testprofilVorEinrichtungStarten(
      gebunden: true,
      anmelden: () async => aufrufe.add('anmelden'),
      einrichtungPruefen: () async {
        aufrufe.add('einrichtung');
        return false;
      },
    );

    expect(bereit, isFalse);
    expect(aufrufe, ['anmelden', 'einrichtung']);
  });

  test('normaler Start meldet sich erst nach erfolgreicher Einrichtung an', () async {
    final aufrufe = <String>[];

    final bereit = await testprofilVorEinrichtungStarten(
      gebunden: false,
      anmelden: () async => aufrufe.add('anmelden'),
      einrichtungPruefen: () async {
        aufrufe.add('einrichtung');
        return true;
      },
    );

    expect(bereit, isTrue);
    expect(aufrufe, ['einrichtung', 'anmelden']);
  });

  test('abgelehnte Einrichtung startet kein ungebundenes Testprofil', () async {
    final aufrufe = <String>[];

    final bereit = await testprofilVorEinrichtungStarten(
      gebunden: false,
      anmelden: () async => aufrufe.add('anmelden'),
      einrichtungPruefen: () async {
        aufrufe.add('einrichtung');
        return false;
      },
    );

    expect(bereit, isFalse);
    expect(aufrufe, ['einrichtung']);
  });

  group('Die Reihenfolge bis zur Anmeldung', () {
    /// Der ganze Weg mit allen Schritten, wie _starten ihn geht: Update der
    /// App, Prüfung je Plugin (Schnittstelle, Update), Zustimmung zu Plugins,
    /// Start der Plugins, dann Einrichtung und Anmeldung
    /// (testprofilVorEinrichtungStarten).
    Future<StartAusgang> ablaufen(
      List<String> aufrufe, {
      bool updateBeendet = false,
      bool pluginPruefungBeendet = false,
      bool einrichtungGelingt = true,
      bool selectionAnswered = true,
      bool logSelection = false,
      bool Function()? weiter,
    }) =>
        startBisAnmeldung(
          schulauswahl: () async {
            if (logSelection || !selectionAnswered) aufrufe.add('schulauswahl');
            return selectionAnswered;
          },
          update: () async {
            aufrufe.add('update');
            return updateBeendet;
          },
          pluginPruefung: () async {
            aufrufe.add('plugin-prüfung');
            return pluginPruefungBeendet;
          },
          pluginZustimmung: () async => aufrufe.add('zustimmung'),
          pluginsStarten: () async => aufrufe.add('plugins starten'),
          einrichtungUndAnmeldung: () => testprofilVorEinrichtungStarten(
            gebunden: false,
            anmelden: () async => aufrufe.add('anmelden'),
            einrichtungPruefen: () async {
              aufrufe.add('einrichtung');
              return einrichtungGelingt;
            },
          ),
          weiter: weiter ?? () => true,
        );

    test('erst das Update der App, dann die Prüfung je Plugin, die Zustimmung, ihr Start, die Einrichtung, die Anmeldung', () async {
      final aufrufe = <String>[];
      expect(await ablaufen(aufrufe), StartAusgang.bereit);
      expect(aufrufe, ['update', 'plugin-prüfung', 'zustimmung', 'plugins starten', 'einrichtung', 'anmelden']);
    });

    test('federal state and school type are asked before anything else; quitting there ends the start', () async {
      final aufrufe = <String>[];
      expect(
        await ablaufen(aufrufe, selectionAnswered: false),
        StartAusgang.beenden,
      );
      expect(aufrufe, ['schulauswahl']);
      aufrufe.clear();
      await ablaufen(aufrufe, logSelection: true);
      expect(aufrufe.take(2), ['schulauswahl', 'update']);
    });

    test('läuft ein Update-Installer, endet der Start: keine Prüfung und keine Frage zu Plugins, keine Einrichtung', () async {
      final aufrufe = <String>[];
      expect(await ablaufen(aufrufe, updateBeendet: true), StartAusgang.beenden);
      expect(aufrufe, ['update']);
    });

    test('startet die Prüfung der Plugins den Installer von moocp, endet der Start dort', () async {
      final aufrufe = <String>[];
      expect(await ablaufen(aufrufe, pluginPruefungBeendet: true), StartAusgang.beenden);
      expect(aufrufe, ['update', 'plugin-prüfung']);
    });

    test('ist die Oberfläche nach der Zustimmung weg, startet kein Plugin', () async {
      final aufrufe = <String>[];
      var weg = false;
      final ausgang = await startBisAnmeldung(
        schulauswahl: () async => true,
        update: () async {
          aufrufe.add('update');
          return false;
        },
        pluginPruefung: () async {
          aufrufe.add('plugin-prüfung');
          return false;
        },
        pluginZustimmung: () async {
          aufrufe.add('zustimmung');
          weg = true;
        },
        pluginsStarten: () async => aufrufe.add('plugins starten'),
        einrichtungUndAnmeldung: () async {
          aufrufe.add('einrichtung');
          return true;
        },
        weiter: () => !weg,
      );
      expect(ausgang, StartAusgang.abgebrochen);
      expect(aufrufe, ['update', 'plugin-prüfung', 'zustimmung']);
    });

    test('ist die Oberfläche nach der Prüfung der Plugins weg, fragt keine Zustimmung', () async {
      final aufrufe = <String>[];
      var weg = false;
      final ausgang = await startBisAnmeldung(
        schulauswahl: () async => true,
        update: () async {
          aufrufe.add('update');
          return false;
        },
        pluginPruefung: () async {
          aufrufe.add('plugin-prüfung');
          weg = true;
          return false;
        },
        pluginZustimmung: () async => aufrufe.add('zustimmung'),
        pluginsStarten: () async => aufrufe.add('plugins starten'),
        einrichtungUndAnmeldung: () async {
          aufrufe.add('einrichtung');
          return true;
        },
        weiter: () => !weg,
      );
      expect(ausgang, StartAusgang.abgebrochen);
      expect(aufrufe, ['update', 'plugin-prüfung']);
    });
  });
}
