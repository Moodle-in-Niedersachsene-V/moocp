// Gruppenüberschreibungen eines Tests (#567): mehr Zeit, andere Zeiten, mehr
// Versuche oder ein eigenes Kennwort für eine Gruppe. Werkzeuge
// test_ueberschreibungen_lesen, test_ueberschreibung_setzen und
// test_ueberschreibung_loeschen.
//
// Überschreibungen für einzelne Personen gibt es hier nicht (A1): Die Seiten
// dazu nennen Namen und bleiben gesperrt. Am Moodle-Quelltext geprüft, was die
// Gruppenseiten zeigen: die Liste (overrides.php?mode=group) und das Formular
// einer neuen (overrideedit.php?action=addgroup) nur Gruppennamen. Das Formular
// mit `id=` zeigt bei der Überschreibung einer Person deren Namen; deshalb
// lässt der Zugang es nur für Nummern aus der Gruppenliste zu
// (moodle_zugang.dart, [Gruppenueberschreibung]). Die Rückfrageseite beim
// Löschen ruft die App nicht auf.
//
// Moodle speichert nur, was von der Testeinstellung abweicht; ein Wert gleich
// der Testeinstellung entfernt die Abweichung. Kennwörter liest und setzt die
// App (Entscheidung zu #567); ins Protokoll kommt kein Formularwert (A4).

import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'formular.dart';
import 'gruppen_ausgabe.dart';
import 'gruppenueberschreibung_client.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'test.dart';
import 'schreibdatensatz.dart';
import 'formular_transport.dart';

/// Die Antwort auf alles, was eine einzelne Person meint.
const einzelpersonenGesperrt = 'Überschreibungen für einzelne Personen liest und setzt die App nicht (Datenschutz): '
    'Dort stehen Namen. Die Lehrkraft macht das selbst in Moodle: Test öffnen → „Überschreibungen" → '
    '„Nutzerüberschreibungen".';

/// Die Einstellungen einer Überschreibung, als Text: Zeiten „JJJJ-MM-TT SS:MM"
/// oder „aus", Zeitbegrenzung „90 min" oder „aus", Versuche „0" = unbegrenzt,
/// Kennwort („" = keins).
typedef Werte = Map<String, String>;

const _schluessel = ['timeopen', 'timeclose', 'timelimit', 'attempts', 'password'];

const _namen = {
  'timeopen': 'Öffnet',
  'timeclose': 'Schließt',
  'timelimit': 'Zeitbegrenzung',
  'attempts': 'Versuche',
  'password': 'Kennwort',
};

bool _leer(String w) => w.isEmpty || w == 'aus';

String _zwei(int n) => '$n'.padLeft(2, '0');

String _dauer(int sekunden) => sekunden <= 0
    ? 'aus'
    : sekunden % 60 == 0
        ? '${sekunden ~/ 60} min'
        : '$sekunden s';

String _zeige(String k, String w) => switch (k) {
      'attempts' when w == '0' => 'unbegrenzt',
      'password' when w.isEmpty => 'keins',
      'password' => '„$w"',
      _ => w,
    };

/// Die Werte, wie sie ein Browser beim unveränderten Speichern senden würde.
Werte werteAus(Felder f) {
  // Das letzte gleichnamige Feld gewinnt, wie in PHP.
  String? wert(String n) => wertIn(f.reversed.toList(), n);
  String datum(String n) {
    if (wert('$n[enabled]') == null) return 'aus';
    int teil(String t) => int.tryParse(wert('$n[$t]') ?? '') ?? 0;
    return '${teil('year')}-${_zwei(teil('month'))}-${_zwei(teil('day'))} ${_zwei(teil('hour'))}:${_zwei(teil('minute'))}';
  }

  final sekunden = wert('timelimit[enabled]') == null
      ? 0
      : (int.tryParse(wert('timelimit[number]') ?? '') ?? 0) * (int.tryParse(wert('timelimit[timeunit]') ?? '') ?? 1);
  return {
    'timeopen': datum('timeopen'),
    'timeclose': datum('timeclose'),
    'timelimit': _dauer(sekunden),
    'attempts': wert('attempts') ?? '?',
    'password': wert('password') ?? '',
  };
}

/// Die verlangten Änderungen in der Form von [Werte]; wirft, wenn ein Wert
/// nicht passt. [zeitbegrenzung] in Minuten (0 = keine), [versuche] 0 bis 10.
Werte verlangteWerte({String? oeffnet, String? schliesst, Object? zeitbegrenzung, int? versuche, String? kennwort}) {
  String datum(String k, String s) {
    final t = s.trim();
    if (t.toLowerCase() == 'aus') return 'aus';
    final m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})[ T](\d{1,2}):(\d{2})$').firstMatch(t);
    final teile = m == null ? null : [for (var i = 1; i <= 5; i++) int.parse(m.group(i)!)];
    final d = teile == null ? null : DateTime.utc(teile[0], teile[1], teile[2], teile[3], teile[4]);
    if (d == null || d.month != teile![1] || d.day != teile[2] || teile[3] > 23 || teile[4] > 59) {
      throw MoodleFehler('${_namen[k]}: „$s" ist kein Datum der Form JJJJ-MM-TT SS:MM oder „aus". Nichts geändert.');
    }
    return '${teile[0]}-${_zwei(teile[1])}-${_zwei(teile[2])} ${_zwei(teile[3])}:${_zwei(teile[4])}';
  }

  String minuten(Object w) {
    if ('$w'.trim().toLowerCase() == 'aus') return 'aus';
    final n = int.tryParse('$w'.trim());
    if (n == null || n < 0 || n > 100000) {
      throw MoodleFehler('Zeitbegrenzung: „$w" ist keine Zahl von Minuten oder „aus". Nichts geändert.');
    }
    return _dauer(n * 60);
  }

  if (versuche != null && (versuche < 0 || versuche > 10)) {
    throw MoodleFehler('Versuche: 0 (unbegrenzt) bis 10. Nichts geändert.');
  }
  return {
    if (oeffnet != null) 'timeopen': datum('timeopen', oeffnet),
    if (schliesst != null) 'timeclose': datum('timeclose', schliesst),
    if (zeitbegrenzung != null) 'timelimit': minuten(zeitbegrenzung),
    if (versuche != null) 'attempts': '$versuche',
    'password': ?kennwort,
  };
}

/// Ein gelesenes Formular: was ein Browser sendet, die Gruppen zur Wahl und die
/// Werte darin.
class _Formular {
  _Formular(this.element, this.felder) : werte = werteAus(felder);
  final dom.Element element;
  final Felder felder;
  final Werte werte;

  List<(int, String)> get gruppen => [
        for (final o in element.querySelectorAll('select[name="groupid"] option'))
          if ((int.tryParse(o.attributes['value'] ?? '') ?? 0) > 0)
            (int.parse(o.attributes['value']!), o.text.trim()),
      ];
}

_Formular? _formularAus(Antwort r) {
  if (r.status != HttpStatus.ok) return null;
  final form = html_parser
      .parse(r.text)
      .querySelectorAll('form')
      .where((f) => f.querySelector('input[name="_qf__mod_quiz_form_edit_override_form"]') != null)
      .firstOrNull;
  return form == null ? null : _Formular(form, formularFelder(form));
}

/// Das Formular für eine neue Gruppenüberschreibung: die Testeinstellungen und
/// die Gruppen zur Wahl; null, wenn Moodle es nicht zeigt (etwa keine Gruppen).
Future<_Formular?> _neuesFormular(MoodleZugang moodle, int cmid) async =>
    _formularAus(await moodle.lesen('/mod/quiz/overrideedit.php?cmid=$cmid&action=addgroup'));

Future<_Formular> _bestehendes(MoodleZugang moodle, Gruppenueberschreibung u, GruppenNamen namen) async =>
    _formularAus(await GruppenueberschreibungClient(moodle).formular(u)) ??
    (throw MoodleFehler('Moodle zeigt das Formular der Überschreibung von '
        '„${namen.gruppe(u.gruppenName, u.gruppe)}" nicht.'));

String _werteText(Werte w) => [for (final k in _schluessel) '$k: ${_zeige(k, w[k]!)}'].join(' · ');

const _gruppennamenHinweis = 'Trägt ein Gruppenname einen Namensteil von Teilnehmenden, steht nur die Nummer da '
    '$nameZurueckgehalten; sie genügt zum Arbeiten. Übrige Namen nicht an Dritte weitergeben und nicht in erzeugte '
    'Inhalte übernehmen.';

Future<String> gruppenueberschreibungenText(MoodleZugang moodle, int cmid) async {
  // Weist cmid als Test aus, bevor seine Überschreibungen gelesen werden.
  final test = await testLesen(moodle, cmid);
  final liste = await GruppenueberschreibungClient(moodle).lesen(cmid);
  final neu = await _neuesFormular(moodle, cmid);
  // Participants are only read if there is a name to show (#569).
  final namen = liste.isEmpty && (neu?.gruppen.isEmpty ?? true)
      ? GruppenNamen.unbekannt
      : await GruppenNamen.laden(moodle, test.kurs);
  final b = StringBuffer(liste.isEmpty
      ? 'Test cmid $cmid: keine Gruppenüberschreibung.\n'
      : 'Test cmid $cmid: ${liste.length} Gruppenüberschreibung(en).\n');
  for (final u in liste) {
    b
      ..writeln(namen.zurueckhalten(u.gruppenName)
          ? '  ${namen.gruppe(u.gruppenName, u.gruppe)}'
          : '  „${u.gruppenName}" (Gruppe Nr. ${u.gruppe})')
      ..writeln('    abweichend laut Moodle: ${u.werte.map((w) => '${w.$1}: ${w.$2}').join(' · ')}')
      ..writeln('    gilt für die Gruppe: ${_werteText((await _bestehendes(moodle, u, namen)).werte)}');
  }
  if (neu != null) {
    b
      ..writeln('Testeinstellungen: ${_werteText(neu.werte)}')
      ..writeln('Gruppen zur Wahl: ${neu.gruppen.isEmpty ? 'keine' : neu.gruppen.map((g) => namen.gruppeMitNummer(g.$2, g.$1)).join(', ')}');
  } else {
    b.writeln('Gruppen zur Wahl: nicht zu lesen (der Kurs hat keine Gruppen, oder dem Konto fehlt das Recht).');
  }
  if (test.hatVersuche) b.writeln('Zu diesem Test gibt es bereits Versuche.');
  b
    ..writeln(einzelpersonenGesperrt)
    ..write(_gruppennamenHinweis);
  return b.toString();
}

typedef _Stand = ({
  TestAufbau test,
  KursAktivitaet aktivitaet,
  List<Gruppenueberschreibung> liste,
  int gruppe,
  String gruppenName,
  GruppenNamen namen,
  Gruppenueberschreibung? bestehende,
  _Formular? standard,
  _Formular? formular,
});

/// Die Gruppen mit Überschreibung und die zur Wahl: Nummer -> echter Name.
Map<int, String> _alleGruppen(List<Gruppenueberschreibung> liste, _Formular? neu) => {
      for (final g in neu?.gruppen ?? const <(int, String)>[]) g.$1: g.$2,
      for (final u in liste) u.gruppe: u.gruppenName,
    };

/// Die gemeinte Gruppe unter [alle]: ihre Nummer oder ihr genauer Name.
(int, String) _gruppe(Object wunsch, Map<int, String> alle, GruppenNamen namen) {
  final text = '$wunsch'.trim();
  final nummer = int.tryParse(text);
  var treffer = [
    for (final e in alle.entries)
      if (e.value.toLowerCase() == text.toLowerCase()) e.key,
  ];
  if (treffer.isEmpty && nummer != null && alle.containsKey(nummer)) treffer = [nummer];
  if (treffer.length == 1) return (treffer.single, alle[treffer.single]!);
  final vorhanden = alle.entries.map((e) => namen.gruppeMitNummer(e.value, e.key)).join(', ');
  throw MoodleFehler(treffer.length > 1
      ? 'Mehrere Gruppen heißen „$text": die Nummer angeben ($vorhanden). Nichts geändert.'
      : '„$text" ist keine Gruppe dieses Tests (vorhanden: ${vorhanden.isEmpty ? 'keine' : vorhanden}). '
          'Nichts geändert. $einzelpersonenGesperrt');
}

Future<_Stand> _stand(MoodleZugang moodle, int cmid, String name, Object wunsch) async {
  final (test, aktivitaet) = await testMitNamen(moodle, cmid, name);
  final liste = await GruppenueberschreibungClient(moodle).lesen(cmid);
  final neu = await _neuesFormular(moodle, cmid);
  final alle = _alleGruppen(liste, neu);
  final namen = alle.isEmpty ? GruppenNamen.unbekannt : await GruppenNamen.laden(moodle, test.kurs);
  final (gruppe, gruppenName) = _gruppe(wunsch, alle, namen);
  final treffer = liste.where((u) => u.gruppe == gruppe).toList();
  if (treffer.length > 1) throw MoodleFehler('Die Gruppe hat mehrere Überschreibungen. Nichts geändert.');
  final bestehende = treffer.firstOrNull;
  return (
    test: test,
    aktivitaet: aktivitaet,
    liste: liste,
    gruppe: gruppe,
    gruppenName: gruppenName,
    namen: namen,
    bestehende: bestehende,
    standard: neu,
    formular: bestehende == null ? neu : await _bestehendes(moodle, bestehende, namen),
  );
}

Map<String, String> _freigabeStand(_Stand s) => {
      'name': s.aktivitaet.name,
      'liste': jsonEncode([
        for (final u in s.liste) [u.id, u.gruppe, u.gruppenName, for (final w in u.werte) [w.$1, w.$2]],
      ]),
      'testeinstellungen': jsonEncode(s.standard?.werte),
      'gruppe': jsonEncode([s.gruppe, s.gruppenName, s.formular?.werte, s.test.hatVersuche]),
    };

Future<String> _testBezeichnung(MoodleZugang moodle, _Stand s, int cmid) async =>
    'Test „${s.aktivitaet.name}" (cmid $cmid, ${await kursBezeichnung(moodle, s.test.kurs!)})';

/// Setzt die Felder des Formulars auf [neu]. Was nur die Adresse nennt, kommt
/// nicht ins Formular.
Felder _felderMit(_Formular form, Werte neu) {
  final f = [
    for (final e in form.felder)
      if (!const {'cmid', 'id', 'action', 'reset'}.contains(e.key)) e,
  ];
  void waehlen(String n, int wert) {
    final auswahl = form.element.querySelector('select[name="$n"]');
    if (auswahl != null && !auswahl.querySelectorAll('option').any((o) => o.attributes['value'] == '$wert')) {
      throw MoodleFehler('„$wert" ist in Moodles Formular nicht wählbar ($n). Nichts geändert.');
    }
    setze(f, n, '$wert');
  }

  for (final e in neu.entries) {
    switch (e.key) {
      case 'timeopen' || 'timeclose':
        f.removeWhere((x) => x.key == '${e.key}[enabled]');
        if (e.value == 'aus') continue;
        final teile = e.value.split(RegExp('[- :]')).map(int.parse).toList();
        for (final (i, t) in const ['year', 'month', 'day', 'hour', 'minute'].indexed) {
          waehlen('${e.key}[$t]', teile[i]);
        }
        setze(f, '${e.key}[enabled]', '1');
      case 'timelimit':
        f.removeWhere((x) => x.key == 'timelimit[enabled]');
        if (e.value == 'aus') {
          setze(f, 'timelimit[number]', '0');
          continue;
        }
        setze(f, 'timelimit[number]', e.value.split(' ').first);
        waehlen('timelimit[timeunit]', 60);
        setze(f, 'timelimit[enabled]', '1');
      case 'attempts':
        waehlen('attempts', int.parse(e.value));
      case 'password':
        setze(f, 'password', e.value);
    }
  }
  final knopf = form.element.querySelector('[name="submitbutton"]');
  setze(f, 'submitbutton', knopf?.attributes['value'] ?? '1');
  return f;
}

/// Die Meldungen an den Feldern eines erneut gezeigten Formulars.
String _feldfehler(String html) => {
      for (final e in html_parser.parse(html).querySelectorAll('form.mform .invalid-feedback, form.mform .error'))
        if (e.text.trim().isNotEmpty) e.text.trim().replaceAll(RegExp(r'\s+'), ' '),
    }.join(' | ');

/// Moodle leitet nach dem Speichern um; alles andere ist kein Erfolg.
void _antwortPruefen(MoodleZugang moodle, Antwort a, String was) {
  if (moodle.umleitungsziel(a) != null) return;
  if (a.status == HttpStatus.forbidden) throw FormularAbgelehnt(formularAbgelehnt(a.status, const []));
  final meldung = a.status == HttpStatus.ok ? _feldfehler(a.text) : '';
  if (meldung.isNotEmpty) throw FormularAbgelehnt('Moodle hat $was nicht angenommen: $meldung.');
  throw MoodleFehler('Moodle hat auf $was nicht wie erwartet geantwortet (HTTP ${a.status}).');
}

/// Legt die Überschreibung für [gruppe] an oder ändert die vorhandene; nur die
/// Werte in [neu] ändern sich.
Future<String> gruppenueberschreibungSetzen(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int cmid,
  required String name,
  required Object gruppe,
  required Werte neu,
}) async {
  if (neu.isEmpty) {
    throw MoodleFehler('Keine Werte angegeben (timeopen, timeclose, timelimit, attempts oder password). '
        'Nichts geändert.');
  }

  /// Was nach dem Speichern für die Gruppe gelten soll.
  Werte ziel(_Stand s) => {...s.formular!.werte, ...neu};

  final auftrag = Schreibauftrag<_Stand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.aktivitaet.name, was: 'cmid $cmid'),
      lesen: () async {
        final s = await _stand(moodle, cmid, name, gruppe);
        final standard = s.standard;
        if (s.formular == null || standard == null) {
          throw MoodleFehler('Moodle zeigt das Formular der Gruppenüberschreibung nicht (dem Konto fehlt das Recht, '
              'oder der Kurs hat keine wählbare Gruppe). Nichts geändert.');
        }
        // Bis Moodle 5.0 verwirft override_manager::clear_unused_values leere
        // und 0-Werte außer bei den Versuchen: Die Gruppe erbt dann die
        // Testeinstellung. Ab 5.1 gilt das noch beim Kennwort; die Version
        // der Instanz kennt die App hier nicht.
        final geerbt = [
          for (final k in neu.keys)
            if (k != 'attempts' &&
                _leer(neu[k]!) &&
                !_leer(standard.werte[k]!) &&
                neu[k] != s.formular!.werte[k])
              _namen[k]!,
        ];
        if (geerbt.isNotEmpty) {
          throw MoodleFehler('${geerbt.join(', ')}: „aus" bzw. kein Kennwort lässt sich für die Gruppe nicht setzen, '
              'weil der Test dort einen Wert hat; Moodle verwirft den leeren Wert, und die Gruppe erbt die '
              'Testeinstellung. Einen Wert angeben oder die Lehrkraft in Moodle entscheiden lassen. Nichts geändert.');
        }
        final danach = ziel(s);
        if (_schluessel.every((k) => danach[k] == standard.werte[k])) {
          throw MoodleFehler('Alle Werte entsprächen den Testeinstellungen; Moodle speichert dann keine Überschreibung. '
              'Nichts geändert.${s.bestehende == null ? '' : ' Zum Entfernen: test_ueberschreibung_loeschen.'}');
        }
        if (s.bestehende != null && neu.keys.every((k) => neu[k] == s.formular!.werte[k])) {
          throw _Unveraendert(s.namen.gruppe(s.gruppenName, s.gruppe));
        }
        return s;
      },
      stand: _freigabeStand,
      zielstand: (s) => {'gruppe': '${s.gruppe}', 'werte': jsonEncode(ziel(s))},
      anfrage: (s) async => FreigabeAnfrage(
          testziel: Testziel(kurse: [s.test.kurs]),
        titel: s.bestehende == null ? 'Gruppenüberschreibung anlegen?' : 'Gruppenüberschreibung ändern?',
        punkte: [
          '${await _testBezeichnung(moodle, s, cmid)}, Gruppe „${s.gruppenName}"',
          for (final k in neu.keys)
            '${_namen[k]}: ${_zeige(k, s.formular!.werte[k]!)} → ${_zeige(k, neu[k]!)}',
          if (s.test.hatVersuche) 'ACHTUNG: Es gibt bereits Versuche -- die Änderung wirkt auch auf laufende.',
        ],
        vergleich: const [],
        knopf: 'Speichern',
        ab: await fuellenAb(moodle, s.test.kurs, [cmid]),
      ),
      aktionen: (s) => [
        Schreibaktion('Überschreibung der Gruppe „${s.namen.gruppe(s.gruppenName, s.gruppe)}" speichern', () async {
          final felder = _felderMit(s.formular!, neu);
          final was = 'die Überschreibung';
          if (s.bestehende case final u?) {
            return () async =>
                _antwortPruefen(moodle, await GruppenueberschreibungClient(moodle).speichern(u, felder), was);
          }
          setze(felder, 'groupid', '${s.gruppe}');
          return () async => _antwortPruefen(
              moodle, await moodle.senden('/mod/quiz/overrideedit.php?cmid=$cmid&action=addgroup', felder), was);
        }),
      ],
      pruefen: (s) async {
        final treffer = (await GruppenueberschreibungClient(moodle).lesen(cmid))
            .where((u) => u.gruppe == s.gruppe)
            .toList();
        if (treffer.length != 1) {
          return Rueckprobe(abweichungen: [
            treffer.isEmpty ? 'Die Gruppe hat keine Überschreibung' : 'Die Gruppe hat ${treffer.length} Überschreibungen',
          ]);
        }
        final ist = (await _bestehendes(moodle, treffer.single, s.namen)).werte;
        final soll = ziel(s);
        return Rueckprobe(abweichungen: [
          for (final k in _schluessel)
            if (ist[k] != soll[k])
              k == 'password' ? 'Kennwort weicht ab' : '${_namen[k]} ist ${_zeige(k, ist[k]!)} statt ${_zeige(k, soll[k]!)}',
        ]);
      },
      meldung: (s, wieGeplant) =>
          '${!wieGeplant ? 'NICHT wie geplant gespeichert' : s.bestehende == null ? 'Angelegt' : 'Geändert'}: '
          'Überschreibung der Gruppe „${s.namen.gruppe(s.gruppenName, s.gruppe)}" im Test „${s.aktivitaet.name}" (cmid $cmid).',
  );
  try {
    return (await schreibvorgang(moodle, freigaben, auftrag)).text;
  } on _Unveraendert catch (e) {
    return 'Unverändert: Für die Gruppe „${e.anzeige}" gilt das schon; nichts geschrieben.';
  }
}

class _Unveraendert implements Exception {
  _Unveraendert(this.anzeige);

  /// The group name as the answer may show it (#569).
  final String anzeige;
}

/// Entfernt die Überschreibung von [gruppe]; für sie gelten danach wieder die
/// Testeinstellungen.
Future<String> gruppenueberschreibungLoeschen(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int cmid,
  required String name,
  required Object gruppe,
}) async {
  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Stand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.aktivitaet.name, was: 'cmid $cmid'),
      lesen: () async {
        final s = await _stand(moodle, cmid, name, gruppe);
        if (s.bestehende == null) {
          throw MoodleFehler('Die Gruppe „${s.namen.gruppe(s.gruppenName, s.gruppe)}" hat in diesem Test keine '
              'Überschreibung. Nichts geändert.');
        }
        return s;
      },
      stand: _freigabeStand,
      zielstand: (s) => {'geloescht': '${s.bestehende!.id}'},
      anfrage: (s) async => FreigabeAnfrage(
          testziel: Testziel(kurse: [s.test.kurs], loescht: [s.gruppenName]),
        titel: 'Gruppenüberschreibung löschen?',
        punkte: [
          '${await _testBezeichnung(moodle, s, cmid)}, Gruppe „${s.gruppenName}"',
          'Entfällt: ${s.bestehende!.werte.map((w) => '${w.$1}: ${w.$2}').join(' · ')}',
          'Für die Gruppe gelten danach wieder die Testeinstellungen.',
          if (s.test.hatVersuche) 'ACHTUNG: Es gibt bereits Versuche -- die Änderung wirkt auch auf laufende.',
        ],
        vergleich: const [],
        knopf: 'Löschen',
        ab: Bestaetigungen.mittel,
      ),
      aktionen: (s) => [
        Schreibaktion('Überschreibung der Gruppe „${s.namen.gruppe(s.gruppenName, s.gruppe)}" löschen', () async {
          final sesskey = await moodle.sesskey();
          return () async => _antwortPruefen(
              moodle, await GruppenueberschreibungClient(moodle).loeschen(s.bestehende!, sesskey), 'das Löschen');
        }),
      ],
      pruefen: (s) async => Rueckprobe(abweichungen: [
        if ((await GruppenueberschreibungClient(moodle).lesen(cmid)).any((u) => u.gruppe == s.gruppe))
          'Die Gruppe hat noch eine Überschreibung',
      ]),
      meldung: (s, wieGeplant) => '${wieGeplant ? 'Gelöscht' : 'NICHT gelöscht'}: Überschreibung der Gruppe '
          '„${s.namen.gruppe(s.gruppenName, s.gruppe)}" im Test „${s.aktivitaet.name}" (cmid $cmid).',
    ),
  );
  return ergebnis.text;
}
