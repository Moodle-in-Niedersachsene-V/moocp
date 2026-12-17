// Freigaben: die Frist, die Entscheidung und die Stufe der Bestätigungen --
// wer fragt, wer durchläuft, und was im Protokoll steht. Geprüft wird die eine
// Stelle, an der das entschieden wird (Freigaben.anfragen), damit kein
// Werkzeug die Einstellung übersehen kann, und das Feld in der Titelzeile
// (mit der Anzeige ausgefallener Plugins daneben);
// dazu, dass eine Anfrage verfällt, wenn der Client nicht mehr wartet, und
// dass weitere Anfragen sich sichtbar einreihen (Protokoll, Zähler im Dialog),
// ihre Frist ab der Anfrage läuft und immer nur ein Dialog offen ist.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/einstellungen.dart';
import 'package:moocp/freigabe.dart';
import 'package:moocp/main.dart';
import 'package:moocp/moodle/zeilenvergleich.dart';
import 'package:moocp/protokoll.dart';
import 'package:moocp/testschalter.dart';

import 'hilfen/fake_zeit.dart';

FreigabeAnfrage anfrage({Bestaetigungen ab = Bestaetigungen.mittel, String titel = 'Änderung speichern?'}) =>
    FreigabeAnfrage(titel: titel, punkte: const [], vergleich: const [], ab: ab);

void main() {
  test('Vorgabe ist mittel, und Unbekanntes wird nie zu „keine"', () {
    expect(Bestaetigungen.vorgabe, Bestaetigungen.mittel);
    expect(anfrage().ab, Bestaetigungen.mittel);
    expect(Freigaben(Protokoll()).stufe, Bestaetigungen.mittel);
    for (final t in [null, '', 'KEINE', 'viel', 'alles']) {
      expect(Bestaetigungen.ausText(t), Bestaetigungen.mittel, reason: 'aus „$t"');
    }
    for (final x in Bestaetigungen.values) {
      expect(Bestaetigungen.ausText(x.text), x);
    }
  });

  test('Die Reihenfolge der Stufen ist die Mechanik', () {
    expect(Bestaetigungen.keine.index, lessThan(Bestaetigungen.mittel.index));
    expect(Bestaetigungen.mittel.index, lessThan(Bestaetigungen.alle.index));
  });

  test('Wer bei welcher Stufe gefragt wird', () {
    final erwartet = {
      // Stufe -> (fragt bei einer Anfrage ab mittel, fragt bei einer ab alle)
      Bestaetigungen.keine: (false, false),
      Bestaetigungen.mittel: (true, false),
      Bestaetigungen.alle: (true, true),
    };
    for (final e in erwartet.entries) {
      final f = Freigaben(Protokoll(), stufe: e.key);
      expect(f.fragt(anfrage()), e.value.$1, reason: 'Stufe ${e.key.text}, Anfrage ab mittel');
      expect(f.fragt(anfrage(ab: Bestaetigungen.alle)), e.value.$2,
          reason: 'Stufe ${e.key.text}, Anfrage ab alle');
    }
  });

  test('Unterhalb der Stufe läuft es durch, mit Eintrag im Protokoll', () async {
    final prot = Protokoll();
    final f = Freigaben(prot, stufe: Bestaetigungen.keine);
    final a = anfrage(titel: 'Endgültig löschen?');
    expect(await f.anfragen(a), isTrue);
    expect(f.aktuell, isNull, reason: 'es gab keinen Dialog');
    expect(a.offen, isFalse);
    expect(f.ausgelassen, 1);
    expect(prot.eintraege.single.art, Art.schreiben);
    expect(prot.eintraege.single.text, 'Ohne Freigabe (Bestätigungen: keine): Endgültig löschen?');
  });

  test('Bei „mittel" zählt nur, was ab „alle" fragt', () async {
    final f = Freigaben(Protokoll(), stufe: Bestaetigungen.mittel);
    expect(await f.anfragen(anfrage(ab: Bestaetigungen.alle)), isTrue);
    expect(f.ausgelassen, 1);
  });

  test('Ab der Stufe wird gefragt und entschieden', () async {
    final prot = Protokoll();
    final f = Freigaben(prot, stufe: Bestaetigungen.alle);
    final a = anfrage(ab: Bestaetigungen.alle, titel: 'Verborgen anlegen?');
    final antwort = f.anfragen(a);
    await Future<void>.delayed(Duration.zero);
    expect(f.aktuell, same(a), reason: 'die Anfrage wartet auf den Dialog');
    expect(f.ausgelassen, 0);
    f.entscheiden(true);
    expect(await antwort, isTrue);
    expect(prot.eintraege.map((e) => e.text),
        containsAllInOrder(['Freigabe angefragt: Verborgen anlegen? (Frist 30 min)', 'Freigabe erteilt']));
  });

  test('Abgelehnt bleibt abgelehnt, auch bei Stufe „alle"', () async {
    final f = Freigaben(Protokoll(), stufe: Bestaetigungen.alle);
    final antwort = f.anfragen(anfrage());
    await Future<void>.delayed(Duration.zero);
    f.entscheiden(false);
    expect(await antwort, isFalse);
  });

  test('Die Frist gilt weiter: ohne Entscheidung nichts geschrieben', () async {
    final prot = Protokoll();
    // Kurze Frist statt 30 Minuten -- geprüft wird, DASS sie abläuft.
    final f = Freigaben(prot, frist: const Duration(milliseconds: 20), stufe: Bestaetigungen.alle);
    expect(await f.anfragen(anfrage()), isFalse);
    expect(f.ausgelassen, 0, reason: 'abgelaufen ist nicht ausgelassen');
    expect(prot.eintraege.last.text, 'Frist abgelaufen -- nicht gespeichert');
  });

  test('Wartet der Client nicht mehr, schließt sich der Dialog: nichts geschrieben', () async {
    final prot = Protokoll();
    final f = Freigaben(prot);
    final abbruch = Completer<void>();
    final antwort = Freigaben.mitAbbruch(abbruch.future, () => f.anfragen(anfrage()));
    await Future<void>.delayed(Duration.zero);
    expect(f.aktuell, isNotNull, reason: 'der Dialog ist offen');
    abbruch.complete();
    expect(await antwort, isFalse);
    expect(f.aktuell, isNull, reason: 'der Dialog hat sich geschlossen');
    expect(prot.eintraege.last.text, 'Die KI wartet nicht mehr -- nicht gespeichert');
    f.entscheiden(true);
    expect(prot.eintraege.last.text, 'Die KI wartet nicht mehr -- nicht gespeichert',
        reason: 'eine späte Freigabe erteilt nichts mehr');
  });

  group('Testbetrieb: automatisch freigegeben wird nur, was nicht „immer fragen" ist', () {
    test('eine gewöhnliche Anfrage geht automatisch, nach der Prüfung des Testumfangs', () async {
      final f = Freigaben(Protokoll(), stufe: Bestaetigungen.alle);
      var geprueft = 0;
      final ja = await f.imTest(() => f.anfragen(anfrage()), pruefen: () async {
        geprueft++;
        return true;
      });
      expect(ja, isTrue);
      expect(geprueft, 1);
      expect(f.testfreigaben, 1);
      expect(f.aktuell, isNull, reason: 'es gab keinen Dialog');
    });

    for (final stufe in Bestaetigungen.values) {
      test('„immer fragen" (ab: keine) geht an die Lehrkraft, bei Stufe ${stufe.text}', () async {
        final f = Freigaben(Protokoll(), stufe: stufe);
        var geprueft = 0;
        final a = anfrage(ab: Bestaetigungen.keine, titel: 'Bitte selbst in Moodle speichern');
        final antwort = f.imTest(() => f.anfragen(a), pruefen: () async {
          geprueft++;
          return true;
        });
        await Future<void>.delayed(Duration.zero);
        expect(f.aktuell, same(a), reason: 'die Anfrage wartet auf den Dialog');
        expect(geprueft, 0, reason: 'die Testautomatik wird gar nicht gefragt');
        f.entscheiden(false);
        expect(await antwort, isFalse);
        expect(f.testfreigaben, 0);
      });
    }

    test('das Bildschirmfoto ist die ausdrücklich benannte Ausnahme', () async {
      final f = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
      final ja = await f.imTest(
        () => f.anfragen(FreigabeAnfrage(
          titel: 'Bildschirmfoto an die KI geben?',
          punkte: const [],
          vergleich: const [],
          ab: Bestaetigungen.keine,
          bildschirmfoto: true,
        )),
        pruefen: () async => true,
      );
      expect(ja, isTrue);
      expect(f.testfreigaben, 1);
    });

    test('sagt die Prüfung des Testumfangs nein, entscheidet auch hier die Lehrkraft', () async {
      final f = Freigaben(Protokoll(), stufe: Bestaetigungen.alle);
      final a = anfrage();
      final antwort = f.imTest(() => f.anfragen(a), pruefen: () async => false);
      await Future<void>.delayed(Duration.zero);
      expect(f.aktuell, same(a));
      f.entscheiden(true);
      expect(await antwort, isTrue);
      expect(f.testfreigaben, 0, reason: 'persönlich freigegeben, nicht automatisch');
    });

    test('ohne Testbetrieb gibt imTest nichts automatisch frei', () async {
      testbetriebFuerTestsSetzen(false);
      addTearDown(() => testbetriebFuerTestsSetzen(true));
      final f = Freigaben(Protokoll(), stufe: Bestaetigungen.alle);
      var geprueft = 0;
      final a = anfrage();
      final antwort = f.imTest(() => f.anfragen(a), pruefen: () async {
        geprueft++;
        return true;
      });
      await Future<void>.delayed(Duration.zero);
      expect(f.aktuell, same(a));
      expect(geprueft, 0);
      f.entscheiden(false);
      expect(await antwort, isFalse);
      expect(f.testfreigaben, 0);
    });
  });

  test('Der Zähler eines Werkzeugaufrufs zählt nur dessen eigene Auslassungen', () async {
    final f = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
    final eins = AufrufZaehler();
    final zwei = AufrufZaehler();
    final nie = Completer<void>();
    await Future.wait([
      Freigaben.mitAbbruch(nie.future, () => f.anfragen(anfrage()), zaehler: eins),
      Freigaben.mitAbbruch(nie.future, () async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return true;
      }, zaehler: zwei),
    ]);
    expect(eins.ausgelassen, 1);
    expect(zwei.ausgelassen, 0, reason: 'die Auslassung des anderen Aufrufs gehört ihm nicht');
    expect(f.ausgelassen, 1);
  });

  test('Weitere Anfragen reihen sich ein: Zähler, Protokoll, Reihenfolge', () async {
    final prot = Protokoll();
    final f = Freigaben(prot);
    final gemeldet = <int>[];
    f.addListener(() => gemeldet.add(f.wartend));
    final antworten = [for (final t in ['Erste?', 'Zweite?', 'Dritte?']) f.anfragen(anfrage(titel: t))];
    await Future<void>.delayed(Duration.zero);
    expect(f.wartend, 2);
    expect(prot.eintraege.map((e) => e.text), [
      'Freigabe angefragt: Erste? (Frist 30 min)',
      'Freigabe wartet hinter einer anderen: Zweite?',
      'Freigabe wartet hinter 2 anderen: Dritte?',
    ]);
    // Dran ist, wer zuerst kam; der Zähler sinkt mit jeder Entscheidung.
    for (final (titel, wartend) in [('Erste?', 2), ('Zweite?', 1), ('Dritte?', 0)]) {
      expect(f.aktuell?.titel, titel);
      expect(f.wartend, wartend, reason: 'während „$titel" offen ist');
      f.entscheiden(titel != 'Zweite?');
      await Future<void>.delayed(Duration.zero);
    }
    expect(await Future.wait(antworten), [true, false, true]);
    expect(f.aktuell, isNull);
    expect(f.wartend, 0);
    expect(gemeldet, containsAllInOrder([1, 2, 1, 0]), reason: 'der Dialog erfährt jede Änderung');
  });

  test('Abgebrochen, während eine andere Anfrage offen ist: gar nicht erst gefragt', () async {
    final prot = Protokoll();
    final f = Freigaben(prot);
    final erste = f.anfragen(anfrage(titel: 'Erste?'));
    await Future<void>.delayed(Duration.zero);
    final abbruch = Completer<void>();
    final zweite = Freigaben.mitAbbruch(abbruch.future, () => f.anfragen(anfrage(titel: 'Zweite?')));
    await Future<void>.delayed(Duration.zero);
    expect(f.wartend, 1);
    abbruch.complete();
    expect(await zweite, isFalse, reason: 'ohne auf die erste zu warten');
    expect(f.wartend, 0, reason: 'sie wartet nicht mehr');
    expect(f.aktuell?.titel, 'Erste?');
    expect(prot.eintraege.last.text, 'Die KI wartet nicht mehr -- nicht gefragt, nicht gespeichert: Zweite?');
    f.entscheiden(true);
    expect(await erste, isTrue, reason: 'die erste bleibt unberührt');
    expect(prot.eintraege.map((e) => e.text), isNot(contains('Freigabe angefragt: Zweite? (Frist 30 min)')));
  });

  test('Die Frist läuft ab der Anfrage, auch während sie wartet', () async {
    // Sonst endete sie bei einer wartenden Anfrage nach dem Zeitlimit des
    // Clients, das ab dem Werkzeugaufruf läuft.
    // The deadline runs on the test's own timer, not on the wall clock: the
    // test moves the time forward itself (#498).
    final prot = Protokoll();
    final zeit = FakeZeit();
    final f = Freigaben(prot, frist: const Duration(milliseconds: 400), timer: zeit.fabrik);
    final vorher = DateTime.now();
    final a2 = anfrage(titel: 'Zweite?');
    final erste = f.anfragen(anfrage(titel: 'Erste?'));
    final zweite = f.anfragen(a2);
    expect(a2.ablauf!.difference(vorher).inMilliseconds, inInclusiveRange(400, 450), reason: 'ab der Anfrage');
    expect(zeit.gestellt, [const Duration(milliseconds: 400), const Duration(milliseconds: 400)],
        reason: 'both deadlines are set when asked, the waiting one too');
    await zeit.vor(const Duration(milliseconds: 250));
    f.entscheiden(true);
    expect(f.aktuell, same(a2), reason: 'gleich dran, ohne Lücke');
    await zeit.vor(const Duration(milliseconds: 149));
    expect(a2.offen, isTrue, reason: 'the deadline has not run out yet');
    await zeit.vor(const Duration(milliseconds: 1));
    expect(await zweite, isFalse, reason: 'nicht die volle Frist ab dem Öffnen');
    expect(await erste, isTrue);
    expect(prot.eintraege.last.text, 'Frist abgelaufen -- nicht gespeichert');
  });

  test('Ohne Abbruch bleibt alles, wie es war; ein Abbruch nach der Entscheidung ändert nichts', () async {
    final f = Freigaben(Protokoll());
    final abbruch = Completer<void>();
    final antwort = Freigaben.mitAbbruch(abbruch.future, () => f.anfragen(anfrage()));
    await Future<void>.delayed(Duration.zero);
    f.entscheiden(true);
    expect(await antwort, isTrue);
    abbruch.complete();
    await Future<void>.delayed(Duration.zero);
    expect(f.aktuell, isNull);
  });

  testWidgets('Der Dialog zeigt, wie viele Anfragen dahinter warten', (tester) async {
    // pumpAndSettle statt pump: Abbruch und Entscheidung kommen über
    // Microtasks an, der Zähler erst im Frame danach.
    final f = Freigaben(Protokoll());
    final erste = f.anfragen(anfrage(titel: 'Erste?'));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: FreigabeDialog(f.aktuell!, f))));
    final zaehler = find.textContaining('weitere Anfrage');
    expect(zaehler, findsNothing, reason: 'allein kein Zähler');

    final zweite = f.anfragen(anfrage(titel: 'Zweite?'));
    await tester.pumpAndSettle();
    expect(find.text('1 weitere Anfrage wartet.'), findsOneWidget);

    final abbruch = Completer<void>();
    final dritte = Freigaben.mitAbbruch(abbruch.future, () => f.anfragen(anfrage(titel: 'Dritte?')));
    await tester.pumpAndSettle();
    expect(find.text('2 weitere Anfragen warten.'), findsOneWidget);

    abbruch.complete();
    await tester.pumpAndSettle();
    expect(find.text('1 weitere Anfrage wartet.'), findsOneWidget, reason: 'die abgebrochene zählt nicht mehr');

    f.entscheiden(true);
    await tester.pumpAndSettle();
    expect(f.aktuell?.titel, 'Zweite?');
    expect(zaehler, findsNothing, reason: 'hinter der zweiten wartet keine');
    f.entscheiden(true);
    await tester.pumpAndSettle();
    expect([await erste, await zweite, await dritte], [true, true, false]);
  });

  testWidgets('Der kleine Dialog hat Platz für den Zähler, auch bei 125 % Schriftgröße', (tester) async {
    // Löschen, Sichtbarkeit, Verschieben: kein Zeilenvergleich, aber eine
    // volle Liste der Mitbetroffenen. Ein Überlauf schnitte den Zähler ab.
    final f = Freigaben(Protokoll());
    final punkte = [for (var i = 1; i <= 30; i++) 'Mitbetroffen: Textseite $i'];
    final erste = f.anfragen(FreigabeAnfrage(titel: 'Endgültig löschen?', punkte: punkte, vergleich: const []));
    final zweite = f.anfragen(anfrage());
    for (final skala in [1.0, 1.25]) {
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(skala)),
            child: Scaffold(body: FreigabeDialog(f.aktuell!, f)),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'kein Überlauf bei ${(skala * 100).round()} %');
      expect(find.text('1 weitere Anfrage wartet.'), findsOneWidget);
    }
    f.entscheiden(false);
    f.entscheiden(false);
    expect([await erste, await zweite], [false, false]);
  });

  testWidgets('Abhaken unter den Punkten läuft nicht über, auch bei langem Text und 125 % Schrift', (tester) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
    final antwort = f.anfragen(FreigabeAnfrage(
      titel: 'Anhänge reparieren?',
      punkte: const [
        'cmid 12 „Muster"',
        'Quelle: Wiederherstellung 1 (Sicherungsdatei muster.mbz). Verglichen wurde der Inhalt, nicht die Adresse.',
        '„bild.png" (Text im Feld page): wird ersetzt (jetzt in Moodle: Inhalt weicht ab)',
        'Nichts anderes ändert sich: kein Text, keine Einstellung, nichts wird gelöscht.',
        'Achtung: 1 Datei(en) in Moodle haben anderen Inhalt als die Quelle und würden überschrieben.',
      ],
      vergleich: const [],
      abhaken: const ['„bild.png" in Moodle ansehen: Ich habe sie nach der Wiederherstellung nicht absichtlich geändert; sie darf durch die Datei der Quelle ersetzt werden.'],
      ab: Bestaetigungen.keine,
    ));
    for (final skala in [1.0, 1.25]) {
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(skala)),
            child: Scaffold(body: FreigabeDialog(f.aktuell!, f)),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'kein Überlauf bei ${(skala * 100).round()} %');
    }
    f.entscheiden(false);
    await antwort;
  });

  testWidgets('Die Übergabe kommt auf jeder Stufe, kopiert erst auf Klick und schließt erst nach allen Schritten', (tester) async {
    // Hält ein Schutzdienst das Speichern an, speichert die Lehrkraft im
    // Browser (formular_schreiben.dart, _uebergeben). Auch bei „keine": Sonst
    // bliebe das Speichern still liegen. Der Abschlussknopf ist erst frei,
    // wenn jedes Feld kopiert und jeder Schritt abgehakt ist -- sonst hielte
    // ein schneller Blick ihn für „Speichern" des Dialogs davor.
    // Ein Laptop mit 1366 × 768 Punkten, die kleinste übliche Arbeitsfläche.
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = Freigaben(Protokoll(), stufe: Bestaetigungen.keine);
    String? abgelegt;
    final geoeffnet = <Object>[];
    final adresse = Uri.parse('https://moodle.schule.example/question/bank/editquestion/question.php?cmid=12&id=34');
    const ordner = r'C:\Arbeitsordner\frage-34\neue-dateien';
    final antwort = f.anfragen(FreigabeAnfrage(
      titel: 'Bitte selbst in Moodle speichern',
      punkte: const ['Frage „Muster" (Frage 34, Kurs 12)', 'Der Schutzdienst hat das Speichern angehalten.'],
      vergleich: [
        const Zeile(ZeilenArt.ausgelassen, '──── questiontext ────'),
        for (var i = 1; i <= 30; i++) Zeile(i.isEven ? ZeilenArt.neu : ZeilenArt.weg, '<p>Zeile $i</p>'),
      ],
      kopieren: const [('questiontext', '<p>Neu</p>'), ('generalfeedback', '<p>Rückmeldung</p>')],
      abhaken: const [
        'Datei „bild.png" aus dem Ordner irgendwo in den Editor ziehen; die Stelle ist egal, das Einfügen setzt sie an ihren Platz',
        'Im Formular „Erreichbare Punkte" auf „2" setzen',
      ],
      oeffnen: adresse,
      ordner: ordner,
      knopf: 'Im Browser gespeichert',
      ablehnen: 'Lassen',
      ab: Bestaetigungen.keine,
    ));
    expect(f.aktuell, isNotNull, reason: 'gefragt, obwohl die Stufe „keine" ist');
    for (final skala in [1.0, 1.25]) {
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(skala)),
            child: Scaffold(
              body: FreigabeDialog(f.aktuell!, f,
                  browser: (u) async => geoeffnet.add(u),
                  dateimanager: (o) async => geoeffnet.add(o),
                  zwischenablage: (t) async => abgelegt = t),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'kein Überlauf bei ${(skala * 100).round()} %');
    }
    await tester.pump(Sperrzeit.dauerVorgabe);
    bool frei() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Im Browser gespeichert')).onPressed != null;
    expect(frei(), isFalse, reason: 'nach der Sperrzeit noch nichts getan');
    expect(find.textContaining('Jetzt sind Sie dran'), findsOneWidget);

    // Die Schritte scrollen für sich; was unten liegt, erst ins Bild holen.
    Future<void> tippen(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    // Der Reihe nach: Was noch nicht dran ist, tut nichts.
    const ziehen = 'Datei „bild.png" aus dem Ordner irgendwo in den Editor ziehen; '
        'die Stelle ist egal, das Einfügen setzt sie an ihren Platz';
    await tippen(find.text('Ordner mit den neuen Dateien öffnen'));
    expect(geoeffnet, isEmpty, reason: 'Ordner erst nach dem Formular');
    await tippen(find.text('Formular in Moodle öffnen'));
    await tippen(find.textContaining('„questiontext" kopieren'));
    await tippen(find.text(ziehen));
    expect(abgelegt, isNull, reason: 'Kopieren erst, wenn alles abgehakt ist');
    expect(find.byIcon(Icons.check_circle), findsOneWidget, reason: 'nicht abgehakt, solange der Ordner zu ist');
    await tippen(find.text('Ordner mit den neuen Dateien öffnen'));
    expect(geoeffnet, [adresse, ordner]);

    await tippen(find.text(ziehen));
    await tippen(find.textContaining('„questiontext" kopieren'));
    expect(abgelegt, isNull, reason: 'die Einstellung fehlt noch');
    await tippen(find.text('Im Formular „Erreichbare Punkte" auf „2" setzen'));
    expect(frei(), isFalse, reason: 'noch nichts kopiert');

    await tippen(find.textContaining('„generalfeedback" kopieren'));
    expect(abgelegt, '<p>Rückmeldung</p>');
    expect(frei(), isFalse, reason: 'questiontext fehlt noch');
    await tippen(find.textContaining('„questiontext" kopieren'));
    expect(abgelegt, '<p>Neu</p>');
    expect(frei(), isTrue);
    expect(find.byIcon(Icons.check_circle), findsNWidgets(6), reason: 'je erledigtem Schritt ein Haken');
    f.entscheiden(true);
    expect(await antwort, isTrue);
  });

  testWidgets('Beim zweiten Blick („Noch einmal prüfen") sind die Schritte keine Bedingung', (tester) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = Freigaben(Protokoll());
    final antwort = f.anfragen(FreigabeAnfrage(
      titel: 'Moodle zeigt den neuen Stand noch nicht',
      punkte: const [],
      vergleich: [const Zeile(ZeilenArt.neu, '<p>Neu</p>')],
      kopieren: const [('questiontext', '<p>Neu</p>')],
      schritteVerlangt: false,
      knopf: 'Noch einmal prüfen',
      ab: Bestaetigungen.keine,
    ));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: FreigabeDialog(f.aktuell!, f))));
    await tester.pump(Sperrzeit.dauerVorgabe);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Noch einmal prüfen')).onPressed, isNotNull);
    f.entscheiden(true);
    expect(await antwort, isTrue);
  });

  testWidgets('Eine Übergabe holt die App nach vorn, hält sie aber nicht oben', (tester) async {
    // Die Lehrkraft speichert dabei im Browser; ein Fenster, das oben bleibt,
    // verdeckte ihn.
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = Freigaben(Protokoll());
    final vorn = <bool>[];
    await tester.pumpWidget(MaterialApp(
      home: FreigabeDialoge(freigaben: f, nachVorn: (an) async => vorn.add(an), child: const Scaffold()),
    ));
    final antwort = f.anfragen(FreigabeAnfrage(
      titel: 'Bitte selbst in Moodle speichern',
      punkte: const [],
      vergleich: [const Zeile(ZeilenArt.neu, '<p>Neu</p>')],
      kopieren: const [('questiontext', '<p>Neu</p>')],
      knopf: 'Im Browser gespeichert',
      ab: Bestaetigungen.keine,
    ));
    await tester.pumpAndSettle();
    expect(find.byType(FreigabeDialog), findsOneWidget);
    expect(vorn, [true, false], reason: 'nach vorn und gleich wieder losgelassen, der Dialog bleibt offen');
    f.entscheiden(false);
    await tester.pumpAndSettle();
    expect(await antwort, isFalse);
  });

  testWidgets('Schließt die App die offene Anfrage, ist danach nur der Dialog der nächsten offen', (tester) async {
    final f = Freigaben(Protokoll());
    final vorn = <bool>[];
    Bestaetigungen? gewaehlt;
    await tester.pumpWidget(MaterialApp(
      home: FreigabeDialoge(
        freigaben: f,
        nachVorn: (an) async => vorn.add(an),
        child: Scaffold(
          appBar: AppBar(actions: [BestaetigungenFeld(stufe: f.stufe, aendern: (x) async => gewaehlt = x)]),
        ),
      ),
    ));
    final abbruch = Completer<void>();
    final erste = Freigaben.mitAbbruch(abbruch.future, () => f.anfragen(anfrage(titel: 'Erste?')));
    final zweite = f.anfragen(anfrage(titel: 'Zweite?'));
    await tester.pumpAndSettle();
    expect(find.byType(FreigabeDialog), findsOneWidget);
    expect(find.text('Erste?'), findsOneWidget);

    // Der Dialog sperrt die Titelzeile: Solange eine Anfrage offen ist oder
    // wartet, lässt sich die Stufe nicht umstellen.
    await tester.tap(find.byType(BestaetigungenFeld), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('alle'), findsNothing, reason: 'das Menü der Stufen geht nicht auf');
    expect(gewaehlt, isNull);

    // Wie nach der Frist: Die App beantwortet die erste selbst, und die zweite
    // kommt im selben Zug dran.
    abbruch.complete();
    await tester.pumpAndSettle();
    expect(await erste, isFalse);
    expect(find.byType(FreigabeDialog), findsOneWidget, reason: 'der Dialog der ersten ist zu');
    expect(find.text('Zweite?'), findsOneWidget);

    await tester.pump(Sperrzeit.dauerVorgabe);
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(await zweite, isTrue);
    expect(find.byType(FreigabeDialog), findsNothing);
    expect(vorn, [true, true, false], reason: 'nach vorn, solange ein Dialog offen ist');
  });

  testWidgets('Return, Leertaste und ein Klick gleich nach dem Aufgehen entscheiden nichts', (tester) async {
    // Der Dialog kommt nach vorn, während die Lehrkraft woanders schreibt.
    final f = Freigaben(Protokoll());
    var entschieden = false;
    final antwort = f.anfragen(anfrage());
    unawaited(antwort.then((_) => entschieden = true));
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => showDialog<bool>(context: context, builder: (_) => FreigabeDialog(f.aktuell!, f))
                  .then((ja) => f.entscheiden(ja ?? false)),
              child: const Text('öffnen'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('öffnen'));
    await tester.pumpAndSettle();
    final knopf = find.widgetWithText(FilledButton, 'Speichern');
    // Gleich nach dem Aufgehen nimmt er auch keinen Klick an: Der galt wohl
    // noch dem Fenster darunter.
    await tester.tap(knopf, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(entschieden, isFalse, reason: 'Klick in der Sperrzeit');
    await tester.pump(Sperrzeit.dauerVorgabe);
    Focus.of(tester.element(find.descendant(of: knopf, matching: find.text('Speichern')))).requestFocus();
    await tester.pump();
    for (final taste in [LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter, LogicalKeyboardKey.space]) {
      await tester.sendKeyEvent(taste);
      await tester.pumpAndSettle();
    }
    expect(entschieden, isFalse);
    expect(knopf, findsOneWidget, reason: 'der Dialog ist noch offen');
    await tester.tap(knopf);
    await tester.pumpAndSettle();
    expect(await antwort, isTrue, reason: 'mit der Maus geht es');
  });

  testWidgets('Das Feld zeigt die Stufe, bei „keine" in Warnfarbe', (tester) async {
    Bestaetigungen? gewaehlt;
    Future<void> zeigen(Bestaetigungen s) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: [BestaetigungenFeld(stufe: s, aendern: (x) async => gewaehlt = x)],
            ),
          ),
        ));
    Color? grund() => tester
        .widget<Material>(
            find.descendant(of: find.byType(BestaetigungenFeld), matching: find.byType(Material)).first)
        .color;
    final fehlerfarbe = ThemeData().colorScheme.error;

    await zeigen(Bestaetigungen.mittel);
    expect(find.text('Bestätigungen: mittel'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
    expect(grund(), isNot(fehlerfarbe));

    await zeigen(Bestaetigungen.keine);
    expect(find.text('Bestätigungen: keine'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget, reason: 'Warnung sichtbar');
    expect(grund(), fehlerfarbe, reason: 'das ganze Feld in Warn-Rot');

    // Umstellen über das Menü: Jede Stufe steht darin mit ihrem Kurztext.
    await tester.tap(find.byType(BestaetigungenFeld));
    await tester.pumpAndSettle();
    await tester.tap(find.text('alle').last);
    await tester.pumpAndSettle();
    expect(gewaehlt, Bestaetigungen.alle);
  });

  // Die Anzeige ausgefallener Plugins steht in derselben Titelzeile und folgt
  // dem Muster der Stufe „keine“: rot, alle Namen, bei Platzmangel gekürzt.
  test('Der Text der Ausfallanzeige nennt jedes ausgefallene Plugin', () {
    expect(pluginAusfallText(['Beispiel']), 'Plugin „Beispiel“ ausgefallen');
    expect(pluginAusfallText(['Beispiel', 'Noten']), 'Plugins „Beispiel“, „Noten“ ausgefallen');
  });

  testWidgets('Die Ausfallanzeige ist rot, nennt alle Namen und wird bei Platzmangel gekürzt', (tester) async {
    Future<void> zeigen(List<String> namen) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: [
                Flexible(child: PluginAusfallAnzeige(namen: namen)),
                BestaetigungenFeld(stufe: Bestaetigungen.mittel, aendern: (_) async {}),
              ],
            ),
          ),
        ));
    final anzeige = find.byType(PluginAusfallAnzeige);

    await zeigen(const []);
    expect(find.textContaining('ausgefallen'), findsNothing);

    await zeigen(const ['Beispiel', 'Noten']);
    expect(find.text('Plugins „Beispiel“, „Noten“ ausgefallen'), findsOneWidget);
    expect(
      tester.widget<Material>(find.descendant(of: anzeige, matching: find.byType(Material)).first).color,
      ThemeData().colorScheme.error,
    );
    expect(
      tester.widget<Tooltip>(find.descendant(of: anzeige, matching: find.byType(Tooltip))).message,
      allOf(contains('„Beispiel“, „Noten“'), contains('moocp neu')),
    );

    tester.view.physicalSize = const Size(520, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await zeigen(const ['Ein Plugin mit langem Namen', 'Noch eins mit langem Namen', 'Und ein drittes']);
    expect(tester.takeException(), isNull, reason: 'kein Überlauf der Titelzeile');
    expect(tester.widget<Text>(find.textContaining('ausgefallen')).overflow, TextOverflow.ellipsis);
    expect(find.byType(BestaetigungenFeld), findsOneWidget);
  });

  test('Die Stufe steht in den Einstellungen und kommt unverändert zurück', () {
    for (final x in Bestaetigungen.values) {
      final e = Einstellungen(bestaetigungen: x);
      expect(e.bestaetigungen, x);
      expect(Bestaetigungen.ausText(e.bestaetigungen.text), x);
    }
    expect(Einstellungen().bestaetigungen, Bestaetigungen.mittel);
  });
}
