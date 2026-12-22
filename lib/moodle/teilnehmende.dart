// Die Namen der Teilnehmenden eines Kurses aus seiner Teilnehmendenseite, für
// die zwei Stellen, die sie vor der KI zurückhalten: die Datenschutzprüfung der
// Plugins (E36, plugin/lauf.dart) und Namen von Gruppen und Gruppierungen
// (E33, gruppen_ausgabe.dart). Die Namen gehen in keine Ausgabe, und keine
// Meldung hier nennt einen Namen oder ihre Zahl.

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../namenssperre.dart';
import 'formular_lesen.dart' show Seitenangaben;
import 'moodle_zugang.dart';

/// Warum ein Lauf nicht beginnen kann, als deutscher Satz ohne Namen und
/// ohne Zahl der Teilnehmenden.
class LaufFehler implements Exception {
  const LaufFehler(this.grund);
  final String grund;

  /// Ohne den Grund: Ein Fehler, der versehentlich in einer Ausgabe landet,
  /// trägt nichts aus Moodle mit (E11).
  @override
  String toString() => 'LaufFehler';
}

/// Liest die Namen der Teilnehmenden des Kurses [kurs] neu (für einen Lauf in
/// einer Plugin-Sitzung, wenn die zuletzt geladenen Namen älter als 10 Minuten
/// sind). Wirft [LaufFehler] oder [MoodleFehler].
Future<List<String>> laufTeilnehmendeLaden(MoodleZugang moodle, int kurs) async {
  final seite = await moodle.teilnehmendenseiteLesen(kurs);
  return teilnehmendeAuswerten(seite, kurs).namen;
}

int? _zahl(String? s) => s != null && RegExp(r'^[1-9]\d{0,9}$').hasMatch(s) ? int.parse(s) : null;

/// Die Namen aller Teilnehmenden des Kurses [kurs] aus seiner
/// Teilnehmendenseite (`/user/index.php?id=<Kurs>&perpage=5000&tifirst=&tilast=`,
/// MoodleZugang.teilnehmendenseiteLesen), dazu der Kontext des Kurses aus
/// `M.cfg`. Wirft [LaufFehler], wenn die Seite nicht sicher auszuwerten ist.
///
/// Was hier über die Seite angenommen ist, nach Moodles Standardseite (Moodle
/// 4.x, Theme Boost), nicht an einer Instanz gemessen:
///
/// - Die Tabelle hat die id `participants` (oder die eindeutige Kennung der
///   Tabelle, `user-index-participants-<Kurs>`); jede Person steht in einer Zeile
///   von `tbody`, mit einem Link auf `/user/view.php?id=<Person>&course=<Kurs>`,
///   dessen Text der volle Name ist. Davor steht im Link das Bild (`img`) oder
///   ein Kürzel aus den Initialen (`span.userinitials`, mit dem vollen Namen
///   in `title`); beides gehört nicht zum Namen. Zeilen mit der Klasse
///   `emptyrow` füllt Moodle leer auf.
/// - Über der Tabelle steht die Gesamtzahl (`data-region="participant-count"`,
///   „N Teilnehmer/innen gefunden“). Sie muss genau eine Zahl enthalten und
///   gleich der Zahl der gelesenen Personen sein.
/// - `perpage=5000` ist Moodles „alle zeigen“; gibt es dennoch eine zweite
///   Seite (Links mit `page=` größer 0 oder `data-page-number` größer 1),
///   ist die Liste unvollständig.
/// - Moodle merkt sich einen Filter nach Anfangsbuchstaben je Tabelle;
///   `tifirst=&tilast=` setzt ihn zurück, und ist dennoch ein anderer
///   Buchstabe als „Alle“ gewählt (`.initialbar` mit aktivem Eintrag außer
///   `initialbarall`), ist die Liste unvollständig.
/// - Inaktive und gesperrte Einschreibungen zeigt die Seite einer Lehrkraft
///   mit dem Recht `moodle/course:enrolreview` mit an; ob ein Standardfilter
///   sie ausblendet, ist nicht gemessen. Ohne `moodle/site:accessallgroups`
///   zeigt Moodle in Kursen mit getrennten Gruppen nur die eigenen Gruppen;
///   die Gesamtzahl zählt dann dieselbe Auswahl, das fällt hier nicht auf.
///
/// Jede Abweichung von diesem Aufbau führt zum Abbruch, nie zu einer Liste mit
/// weniger Namen: keine Gesamtzahl, Zahl passt nicht, eine Zeile ohne Link auf
/// eine Person oder mit mehreren, ein Link auf einen anderen Kurs, ein Name
/// ohne Buchstaben, ein Kürzel, dessen Name nicht zum Link passt. Ein Kurs ohne
/// Teilnehmende (Gesamtzahl 0, keine Person auf der Seite) ist kein Fehler.
({List<String> namen, int? kurskontext}) teilnehmendeAuswerten(Antwort r, int kurs) {
  if (r.status != 200 || Uri.tryParse(r.pfad)?.path != '/user/index.php' || r.inhaltstyp != 'text/html') {
    throw LaufFehler('Die Teilnehmendenseite des Kurses ist nicht abrufbar (HTTP ${r.status}).');
  }
  final text = r.text;
  final seite = Seitenangaben.aus(text);
  if (seite.kurs != kurs) {
    throw const LaufFehler('Die Teilnehmendenseite gehört nicht zum Kurs der Aktivität.');
  }
  final doc = html_parser.parse(text);

  final zahlen = doc.querySelectorAll('[data-region="participant-count"]');
  if (zahlen.length != 1) {
    throw const LaufFehler(
      'Die Teilnehmendenseite nennt die Gesamtzahl nicht an der erwarteten Stelle; moocp kann nicht prüfen, '
      'ob die Liste vollständig ist.',
    );
  }
  final ziffern = RegExp(r'\d+').allMatches(zahlen.single.text).toList();
  if (ziffern.length != 1 || ziffern.single[0]!.length > 7) {
    throw const LaufFehler('Die Gesamtzahl auf der Teilnehmendenseite ist nicht eindeutig zu lesen.');
  }
  final gesamt = int.parse(ziffern.single[0]!);
  if (gesamt > MoodleZugang.teilnehmendeHoechstens) {
    throw const LaufFehler(
      'Der Kurs hat mehr Teilnehmende, als Moodle auf einer Seite zeigt; moocp liest die Liste nicht in Teilen.',
    );
  }

  for (final aktiv in doc.querySelectorAll('.initialbar .active, .initialbar [aria-current]')) {
    final eintrag = aktiv.localName == 'li' ? aktiv : (aktiv.parent ?? aktiv);
    if (!eintrag.classes.contains('initialbarall') && !aktiv.classes.contains('initialbarall')) {
      throw const LaufFehler(
        'Auf der Teilnehmendenseite ist ein Filter nach Anfangsbuchstaben gesetzt; die Liste wäre unvollständig.',
      );
    }
  }
  for (final e in doc.querySelectorAll('[data-page-number]')) {
    final n = int.tryParse(e.attributes['data-page-number'] ?? '');
    if (n == null || n > 1) throw _mehrereSeiten;
  }
  for (final a in doc.querySelectorAll('a[href]')) {
    final u = Uri.tryParse(a.attributes['href'] ?? '');
    if (u == null || !u.path.endsWith('/user/index.php')) continue;
    final page = u.queryParameters['page'];
    if (page != null && page != '0') throw _mehrereSeiten;
  }

  final tabellen = doc.querySelectorAll('table#participants, table[id^="user-index-participants-"]');
  if (tabellen.length > 1) {
    throw const LaufFehler('Die Teilnehmendenseite zeigt mehr als eine Teilnehmertabelle.');
  }
  final tabelle = tabellen.firstOrNull;
  final personen = <String, String>{};
  if (tabelle != null) {
    for (final zeile in tabelle.querySelectorAll('tbody tr')) {
      if (zeile.classes.contains('emptyrow')) continue;
      final links = [
        for (final a in zeile.querySelectorAll('a[href]'))
          if (_person(a) case final p?) (a: a, id: p.id, kurs: p.kurs),
      ];
      final ids = {for (final l in links) l.id};
      if (ids.length != 1) {
        throw const LaufFehler(
          'Eine Zeile der Teilnehmertabelle hat nicht genau einen Link auf eine Person; der Aufbau der Seite ist '
          'nicht der erwartete.',
        );
      }
      if (links.any((l) => l.kurs != '$kurs')) {
        throw const LaufFehler('Die Teilnehmertabelle verweist auf einen anderen Kurs als den der Aktivität.');
      }
      final name = _nameIn(links.first.a);
      if (!Namenssperre.hatTeile(name)) {
        throw const LaufFehler('In der Teilnehmertabelle steht ein Name ohne Buchstaben und Ziffern.');
      }
      personen.putIfAbsent(ids.single, () => name);
    }
  } else if (gesamt > 0) {
    throw const LaufFehler('Die Teilnehmendenseite zeigt keine Teilnehmertabelle an der erwarteten Stelle.');
  }
  // Nur im Hauptbereich: Ein Block wie „Personen online“ verweist auch auf
  // Personen des Kurses, ohne dass sie in der Liste fehlten.
  final haupt = doc.querySelector('#region-main') ?? doc.documentElement!;
  if (gesamt == 0 && haupt.querySelectorAll('a[href]').any((a) => _person(a)?.kurs == '$kurs')) {
    throw const LaufFehler('Die Teilnehmendenseite nennt keine Teilnehmenden, zeigt aber welche.');
  }
  if (personen.length != gesamt) {
    throw const LaufFehler(
      'Die Zahl der gelesenen Namen passt nicht zur Gesamtzahl, die die Teilnehmendenseite nennt.',
    );
  }
  return (namen: personen.values.toList(), kurskontext: _zahl(seite.kontext));
}

const _mehrereSeiten = LaufFehler(
  'Die Teilnehmendenseite hat mehr als eine Seite; moocp liest die Liste nicht in Teilen.',
);

/// Die Person, auf die [a] verweist: `/user/view.php` mit `id` und `course`
/// als Zahl; sonst null.
({String id, String? kurs})? _person(dom.Element a) {
  final u = Uri.tryParse(a.attributes['href'] ?? '');
  if (u == null || !u.path.endsWith('/user/view.php')) return null;
  final id = u.queryParameters['id'];
  if (id == null || !RegExp(r'^\d+$').hasMatch(id)) return null;
  return (id: id, kurs: u.queryParameters['course']);
}

/// Der Name im Link einer Person: sein Text ohne Kürzel (`span.userinitials`)
/// und Bild. Trägt das Kürzel den Namen in `title` oder `aria-label`, muss er
/// den Text enthalten; sonst wirft es [LaufFehler].
String _nameIn(dom.Element link) {
  final kopie = link.clone(true);
  final kuerzel = kopie.querySelectorAll('.userinitials');
  for (final e in [...kuerzel, ...kopie.querySelectorAll('img')]) {
    e.remove();
  }
  final name = _einzeilig(kopie.text);
  for (final k in kuerzel) {
    for (final attr in ['title', 'aria-label']) {
      final v = k.attributes[attr];
      if (v != null && v.trim().isNotEmpty && !_einzeilig(v).contains(name)) {
        throw const LaufFehler(
          'In der Teilnehmertabelle passt der Name im Kürzel nicht zum Namen im Link; der Aufbau der Seite ist '
          'nicht der erwartete.',
        );
      }
    }
  }
  return name;
}

String _einzeilig(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Die Parameter, die als Kursnummer gelten, als Aktivitätsnummer und als
/// Kontext, nach [_parametername].
