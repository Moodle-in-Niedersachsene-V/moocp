// Tests (mod_quiz): Werkzeuge test_lesen und test_aendern. Einen Test legt
// aktivitaet_anlegen (typ quiz) an, seine Einstellungen ändert aendern.
//
// Gelesen wird die Zusammenstellung (/mod/quiz/edit.php), nie Ergebnisse.
// Gemessen in den Browser-Skills:
//   - li.pagenumber trägt id="page-N", li.slot id="slot-N"; in
//     Dokumentreihenfolge ergibt das die Seitenzuordnung. Die Nummer kommt
//     aus der id, nicht aus dem Text („Seite 1"/„Page 1").
//   - edit_rest.php (MIT Unterstrich; ohne gibt es 404) ist der
//     Arbeitsendpunkt: Punkte (updatemaxmark), Reihenfolge (move), Platz
//     entfernen (action DELETE). Er braucht die Instanz-ID (quizid), nicht die
//     cmid. Er lehnt jede Zielseite ab, die größer ist als die Zahl der
//     VORHANDENEN Seiten -- beim Umsortieren schrumpft die Seitenzahl
//     laufend. Deshalb erst flach auf Seite 1 umsortieren und die Aufteilung
//     danach wiederherstellen.
//   - Die Testeinstellung „Fragen pro Seite" und die tatsächliche Aufteilung
//     sind ZWEI DINGE; wiederhergestellt wird aus der gemessenen Verteilung.
//     Ungleich verteilte Seiten sind von Hand gesetzt und lassen sich nach
//     dem Umsortieren nicht wiederherstellen -- dann nur mit seiten_egal.
//   - Der Löschlink eines Platzes (&remove=N) bewirkt beim bloßen Abruf
//     nichts, und die Zahl darin ist die Platznummer, nicht die slotid.
//   - Beste Bewertung: das Dezimalkomma der deutschen Oberfläche; ein Punkt
//     wäre dort das Tausendertrennzeichen.
//   - „Fragen mischen" steht nicht in den Testeinstellungen, sondern als
//     Kästchen je Testabschnitt auf edit.php (input#shuffle-<abschnitt>,
//     data-action="shuffle_questions"); gespeichert wird über edit_rest.php
//     mit class=section, field=updateshufflequestions, newshuffle. Vorgabe aus.
//   - Seitenumbruch: edit_rest.php, field=updatepagebreak, id = der Platz HINTER
//     dem Umbruch, value 1 verbindet, 2 trennt. Moodle verschiebt dabei alle
//     folgenden Plätze um eine Seite, auch wenn der Stand schon so war: Nur
//     senden, wenn sich etwas ändert.
//   - Testabschnitte: anlegen über edit.php?addsectionatpage=S (GET mit sesskey,
//     Moodle vergibt eine Vorgabe-Überschrift), Überschrift über edit_rest.php
//     (class=section, field=updatesectiontitle, newheading), löschen mit
//     action=DELETE. Ein Testabschnitt beginnt immer am Seitenanfang, der erste
//     lässt sich nicht löschen.
//   - Bedingung zur vorigen Frage: field=updatedependency, value 0/1. Moodle
//     zeigt den Knopf auch, wo die Bedingung nicht wirken kann (Klasse
//     question_dependency_cannot_depend), und bei Versuchen gar nicht.
// Hat der Test schon Versuche, verschiebt jede Änderung an Fragen und Punkten
// bestehende Bewertungen -- die Freigabe sagt das.

import 'dart:convert';
import 'dart:io';

import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'schreibdatensatz.dart';
import 'formular.dart';
import 'formular_transport.dart';

class Platz {
  Platz(this.slotid, this.frage, this.typ, this.name, this.punkte, this.seite,
      {this.bankCmid,
      this.bankName,
      this.zufallBankCmid,
      this.festeVersion = false,
      this.bankOhneLink = false,
      this.bedingung,
      this.bedingungMoeglich = false});
  final int slotid;
  final int? frage;
  final String? typ;
  final String name;
  final double? punkte;
  final int? seite;

  /// Geteilte Bank der Frage (cmid und Name aus dem Abzeichen `div.sharedbank`
  /// der Zusammenstellung); null: die Frage liegt in einer Bank, die zu einem
  /// Test gehört, also ohne Abzeichen. Nur aus dem Link gelesen, nie abgerufen.
  final int? bankCmid;
  final String? bankName;

  /// Das Abzeichen einer geteilten Bank ist da, aber ohne Link (Moodle verlinkt es
  /// nur, wenn das Konto die Bank ansehen darf): welche Bank, ist dann nicht lesbar.
  final bool bankOhneLink;

  /// Bank eines Zufallsplatzes (cmid aus `a.mod_quiz_random_qbank_link`); bei
  /// der eigenen Bank des Tests ist es dessen cmid.
  final int? zufallBankCmid;

  /// Der Platz hängt an einer festen Version (Auswahl ungleich „Immer die neueste").
  final bool festeVersion;
  /// „Erst nach der vorigen Frage" (`requireprevious`); null: nicht lesbar
  /// (Moodle zeigt den Knopf nur, solange der Test änderbar ist).
  final bool? bedingung;

  /// Ob die Bedingung hier überhaupt wirken kann.
  final bool bedingungMoeglich;
  bool get zufall => typ == 'random';
}

/// Ein Testabschnitt (nicht der Kursabschnitt): Überschrift, ob seine
/// Fragen gemischt werden, und seine Plätze (slotids).
class TestAbschnitt {
  TestAbschnitt(this.id, this.name, this.mischen, [this.plaetze = const []]);
  final int id;
  final String name;
  final bool mischen;
  final List<int> plaetze;
}

class TestAufbau {
  TestAufbau(this.cmid, this.quizid, this.kurs, this.plaetze, this.seiten, this.summe, this.beste, this.hatVersuche,
      [this.abschnitte = const []]);
  final int cmid;
  final int? quizid;
  final int? kurs;
  final List<Platz> plaetze;
  final int seiten;
  final double? summe;
  final double? beste;
  final bool hatVersuche;
  final List<TestAbschnitt> abschnitte;

  /// Die Fragensammlungen des Kurses (`banks.php`), um geteilte Banken dem
  /// Kurs zuzuordnen; null: nicht gelesen oder nicht lesbar.
  Map<int, Fragensammlung>? kursBanken;

  String _abSeite(TestAbschnitt a) {
    final seite = plaetze.where((p) => a.plaetze.contains(p.slotid)).firstOrNull?.seite;
    return seite == null ? '' : ', ab Seite $seite';
  }

  /// Fragen je Seite, wenn gleichmäßig (jede Seite außer der letzten gleich
  /// viele, die letzte höchstens so viele); sonst null.
  int? get proSeite {
    if (plaetze.any((x) => x.seite == null) || plaetze.isEmpty) return null;
    final je = <int, int>{};
    for (final x in plaetze) {
      je[x.seite!] = (je[x.seite!] ?? 0) + 1;
    }
    final nrs = je.keys.toList()..sort();
    final k = je[nrs.first]!;
    for (final (i, n) in nrs.indexed) {
      if (i < nrs.length - 1 ? je[n] != k : je[n]! > k) return null;
    }
    return k;
  }

  List<String> befunde() => [
        if (summe != null && beste != null && (summe! - beste!).abs() >= 0.005)
          'Beste Bewertung (${_z(beste)}) weicht von der Summe der Fragen (${_z(summe)}) ab.',
        if (plaetze.isEmpty) 'Der Test enthält keine Fragen.',
        if (plaetze.any((x) => x.punkte == 0 && x.typ != 'description'))
          '${plaetze.where((x) => x.punkte == 0 && x.typ != 'description').length} Frage(n) mit 0 Punkten, die keine Beschreibung sind.',
        if (seiten > 1 && proSeite == null) 'Die Seiten sind ungleich belegt (Umbrüche von Hand gesetzt).',
        if (hatVersuche)
          'Zu diesem Test gibt es bereits Versuche: Änderungen an Fragen und Punkten wirken auf bestehende Bewertungen.',
      ];

  String text() {
    final b = StringBuffer('Test cmid $cmid: ${plaetze.length} Plätze auf $seiten Seite(n), Summe der Punkte '
        '${_z(summe)}, Beste Bewertung ${_z(beste)}${proSeite == null ? '' : ', $proSeite je Seite'}\n'
        'Zeilen: Seite · slotid · Typ · „Name" · Punkte · questionid\n');
    for (final x in plaetze) {
      b.writeln('  S.${x.seite ?? '?'} · ${x.slotid} · ${x.typ ?? '?'} · „${x.name}" · ${_z(x.punkte)} P.'
          '${x.frage == null ? '' : ' · ${x.frage}'}${x.bedingung == true ? ' · erst nach der vorigen Frage' : ''}');
    }
    if (kursBanken != null) b.writeln('Herkunft: ${herkunftText()}');
    for (final a in abschnitte) {
      b.writeln('Fragen mischen: ${a.mischen ? 'an' : 'aus'} (Testabschnitt ${a.id}'
          '${a.name.isEmpty ? '' : ' „${a.name}"'})${_abSeite(a)}');
    }
    final f = befunde();
    if (f.isNotEmpty) b.writeln('Befunde:\n${f.map((x) => '  - $x').join('\n')}');
    return b.toString();
  }
}

extension TestHerkunft on TestAufbau {
  String _bank(int cmid, String? name) {
    if (cmid == this.cmid) return 'der Bank dieses Tests (cmid $cmid)';
    final bekannt = kursBanken?[cmid];
    if (bekannt != null) return 'Bank „${bekannt.name}" (cmid $cmid) in diesem Kurs';
    final n = name == null ? '' : ', „$name"';
    if (kursBanken == null) return 'Bank${name == null ? '' : ' „$name"'} (cmid $cmid), Kurs der Bank nicht ermittelt';
    return 'Bank nicht in der Bankliste dieses Kurses (cmid $cmid$n; vermutlich ein anderer Kurs, oder das Konto sieht sie hier nicht)';
  }

  /// Wo die Fragen liegen, aus der Zusammenstellung abgelesen (nur lesen).
  /// Ohne Abzeichen heißt nur: keine geteilte Bank, die Frage liegt in der Bank
  /// eines Tests; ob in der eigenen oder der eines anderen, steht nicht auf der Seite -- das
  /// beantwortet nur der Vergleich der questionid mit [quelle] (nicht
  /// gemessen: ob Moodle beim Kopieren in einen anderen Kurs die Bank des
  /// Quelltests weiter verwendet).
  String herkunftText({TestAufbau? quelle}) {
    final fest = plaetze.where((p) => !p.zufall).toList();
    final ohneLink = fest.where((p) => p.bankOhneLink).toList();
    final ohneBank = fest.where((p) => p.bankCmid == null && !p.bankOhneLink).toList();
    final je = <int, List<Platz>>{};
    for (final p in fest.where((p) => p.bankCmid != null)) {
      (je[p.bankCmid!] ??= []).add(p);
    }
    final zufall = <int, int>{};
    for (final p in plaetze.where((p) => p.zufall && p.zufallBankCmid != null)) {
      zufall[p.zufallBankCmid!] = (zufall[p.zufallBankCmid!] ?? 0) + 1;
    }
    final ohneAngabe = plaetze.where((p) => p.zufall && p.zufallBankCmid == null).length;
    String plaetzeText(int n) => n == 1 ? '1 Platz verweist' : '$n Plätze verweisen';
    final zeilen = <String>[];
    final nurEigen = je.isEmpty && ohneLink.isEmpty && ohneAngabe == 0 && zufall.keys.every((c) => c == cmid);
    if (nurEigen && plaetze.isNotEmpty) {
      zeilen.add('Kein Platz zeigt das Abzeichen einer geteilten Bank: Die Fragen liegen in der Bank eines Tests, '
          'vermutlich der eigenen (die Seite sagt nicht, in welcher).');
    } else {
      if (ohneBank.isNotEmpty) {
        zeilen.add('${ohneBank.length} ${ohneBank.length == 1 ? 'Platz zeigt' : 'Plätze zeigen'} kein Abzeichen einer '
            'geteilten Bank (also in der Bank eines Tests, vermutlich der eigenen).');
      }
      if (ohneLink.isNotEmpty) {
        zeilen.add('${plaetzeText(ohneLink.length)} auf eine geteilte Bank${ohneLink.first.bankName == null || ohneLink.first.bankName!.isEmpty ? '' : ' („${ohneLink.first.bankName}")'}, '
            'deren cmid nicht lesbar ist (Moodle zeigt den Link nur mit dem Recht, die Bank anzusehen).');
      }
      for (final e in je.entries) {
        zeilen.add('${plaetzeText(e.value.length)} auf ${_bank(e.key, e.value.first.bankName)}.');
      }
      for (final e in zufall.entries) {
        zeilen.add('${e.value} ${e.value == 1 ? 'Zufallsplatz zieht' : 'Zufallsplätze ziehen'} aus ${_bank(e.key, null)}.');
      }
      if (ohneAngabe > 0) zeilen.add('$ohneAngabe Zufallsplatz/-plätze ohne lesbare Bank: nicht geprüft.');
    }
    if (je.isNotEmpty || ohneLink.isNotEmpty || zufall.keys.any((c) => c != cmid)) {
      zeilen.add('Änderungen oder Löschen in einer geteilten Bank wirken auch auf die anderen Tests, die sie nutzen.');
    }
    if (quelle != null) {
      final ids = {for (final p in quelle.plaetze) ?p.frage};
      final gleich = fest.where((p) => p.frage != null && ids.contains(p.frage)).length;
      final fester = fest.where((p) => p.frage != null && !ids.contains(p.frage) && p.festeVersion).length;
      final eigene = fest.where((p) => p.frage != null && !ids.contains(p.frage) && !p.festeVersion).length;
      if (gleich == 0 && fester == 0 && eigene > 0) {
        zeilen.add('Alle Fragen sind eigene Kopien (andere questionid als im Original).');
      } else {
        if (gleich > 0) {
          zeilen.add('$gleich ${gleich == 1 ? 'Platz zeigt' : 'Plätze zeigen'} auf dieselbe Frage wie im Original '
              '(cmid ${quelle.cmid}): Eine Änderung an der Frage wirkt in beiden Tests.');
        }
        if (eigene > 0) zeilen.add('$eigene ${eigene == 1 ? 'Platz hat eine eigene Frage' : 'Plätze haben eigene Fragen'}.');
        if (fester > 0) {
          zeilen.add('$fester ${fester == 1 ? 'Platz mit fester Version' : 'Plätze mit fester Version'}: nicht entscheidbar, '
              'ob dieselbe Frage wie im Original (andere questionid kann dieselbe Frage in anderer Version sein).');
        }
      }
    }
    return zeilen.join(' ');
  }
}

String _glatt(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

String _z(double? x) => x == null ? '?' : (x == x.roundToDouble() ? x.toInt().toString() : x.toString());

double? _zahl(String? s) {
  if (s == null) return null;
  final t = s.replaceAll(RegExp(r'[^\d,.\-]'), '');
  if (t.isEmpty) return null;
  // Deutsches Format: Punkt Tausender, Komma Dezimal; sonst englisch.
  return double.tryParse(t.contains(',') ? t.replaceAll('.', '').replaceAll(',', '.') : t);
}

TestAufbau testAuswerten(int cmid, String seite) {
  final d = html_parser.parse(seite);
  final zuSeite = <int, int>{};
  var s = 0, hoechste = 0;
  for (final li in d.querySelectorAll('li.pagenumber, li.slot')) {
    if (li.classes.contains('pagenumber')) {
      s = int.tryParse(li.id.replaceFirst('page-', '')) ?? s + 1;
      if (s > hoechste) hoechste = s;
    } else {
      final id = int.tryParse(li.id.replaceFirst('slot-', ''));
      if (id != null) zuSeite[id] = s;
    }
  }
  final plaetze = <Platz>[];
  for (final li in d.querySelectorAll('li.slot')) {
    final id = int.tryParse(li.id.replaceFirst('slot-', ''));
    if (id == null) continue;
    final typ = RegExp(r'qtype_([a-z]+)').firstMatch(li.className)?.group(1);
    final link = li.querySelector('a[href*="question.php"]')?.attributes['href'];
    final frage = int.tryParse(Uri.tryParse(link ?? '')?.queryParameters['id'] ?? '');
    final name = (li.querySelector('.activityname, .questionname')?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    // Abzeichen der geteilten Bank und Link der Zufallsplätze: nur geparst. Die Seite
    // dahinter (/question/edit.php) zeigt „Erstellt von" und wird nie abgerufen (A1).
    final badge = li.querySelector('.sharedbank a[href]');
    final abzeichen = li.querySelector('.sharedbank');
    final bankUrl = Uri.tryParse(badge?.attributes['href'] ?? '');
    final zufallUrl = Uri.tryParse(li.querySelector('a.mod_quiz_random_qbank_link')?.attributes['href'] ?? '');
    final version = li.querySelector('select.version-selection option[selected]')?.attributes['value'];
    plaetze.add(Platz(id, frage, typ, name, _zahl(li.querySelector('.instancemaxmark')?.text), zuSeite[id],
        bankCmid: int.tryParse(bankUrl?.queryParameters['cmid'] ?? ''),
        bankName: (badge ?? abzeichen)?.text.replaceAll(RegExp(r'\s+'), ' ').trim(),
        bankOhneLink: abzeichen != null && badge == null,
        zufallBankCmid: int.tryParse(zufallUrl?.queryParameters['cmid'] ?? ''),
        festeVersion: version != null && version != '0',
        bedingung: switch (li.querySelector('.question_dependency_wrapper [data-action]')?.attributes['data-action']) {
          'removedependency' => true,
          'adddependency' => false,
          _ => null,
        },
        bedingungMoeglich:
            li.querySelector('.question_dependency_wrapper:not(.question_dependency_cannot_depend)') != null));
  }
  final text = (d.body?.text ?? '').replaceAll(RegExp(r'\s+'), ' ');
  final summe = _zahl(RegExp(r'(Summe der Punkte|Total of marks):\s*([\d.,]+)').firstMatch(text)?.group(2));
  final beste = _zahl(d.querySelectorAll('input').where((e) => e.attributes['name'] == 'maxgrade').firstOrNull?.attributes['value']);
  final quizid = int.tryParse(RegExp(r'"quizid"\s*:\s*"?(\d+)').firstMatch(seite)?.group(1) ??
      RegExp(r'quizid=(\d+)').firstMatch(seite)?.group(1) ??
      '');
  final versuche = RegExp(r'Versuche:\s*[1-9]').hasMatch(text) || RegExp(r'Attempts:\s*[1-9]').hasMatch(text);
  // Vom Kästchen aus, nicht von li.section: Die Kursnavigation der Seite
  // hat eigene Abschnittselemente.
  final abschnitte = <TestAbschnitt>[];
  for (final k in d.querySelectorAll('input[data-action="shuffle_questions"]')) {
    final id = int.tryParse(k.id.replaceFirst('shuffle-', ''));
    if (id == null) continue;
    var li = k.parent;
    while (li != null && li.localName != 'li') {
      li = li.parent;
    }
    final kopf = li?.querySelector('.instancesection');
    // Ohne Überschrift setzt Moodle einen unsichtbaren Ersatztext ein (4.5: sr-only).
    // Nicht data-sectionname: Dort ist & doppelt maskiert.
    final name = kopf == null || kopf.classes.contains('visually-hidden') || kopf.classes.contains('sr-only')
        ? ''
        : kopf.text;
    abschnitte.add(TestAbschnitt(id, _glatt(name), k.attributes.containsKey('checked'), [
      for (final p in li?.querySelectorAll('li.slot') ?? const [])
        ?int.tryParse(p.id.replaceFirst('slot-', '')),
    ]));
  }
  return TestAufbau(cmid, quizid, Seitenangaben.aus(seite).kurs, plaetze, hoechste == 0 ? 1 : hoechste, summe, beste,
      versuche, abschnitte);
}

/// Mit [banken] zusätzlich die Fragensammlungen des Kurses (eine Anfrage an
/// die Übersicht `banks.php`), damit die Herkunft der Fragen dem Kurs
/// zugeordnet werden kann; scheitert sie, bleibt `kursBanken` leer.
Future<TestAufbau> testLesen(MoodleZugang moodle, int cmid, {bool banken = false}) async {
  final r = await moodle.lesen('/mod/quiz/edit.php?cmid=$cmid');
  // Eine Fehlerseite trägt keine quizid; ohne diese Prüfung hieße sie „kein Test".
  if (r.status != 200) throw KeinZugriff('den Test cmid $cmid', r.status);
  final t = testAuswerten(cmid, r.text);
  if (t.quizid == null) throw MoodleFehler('cmid $cmid ist kein Test (keine quizid in der Zusammenstellung).');
  if (banken && t.kurs != null) {
    try {
      t.kursBanken = {for (final b in await fragensammlungenLesen(moodle, t.kurs!)) b.cmid: b};
    } on SchutzPruefung {
      rethrow; // E34: ein Schutzdienst ist ein Fehler, nie ein „nicht ermittelt"
    } on SitzungAbgelaufen {
      rethrow;
    } on Exception {
      // Die Herkunft ist eine Zugabe: Sonstige Fehler hier stören weder test_lesen noch Duplizieren oder Wiederherstellen.
      t.kursBanken = null;
    }
  }
  return t;
}

// ---------------------------------------------------------------------------
// test_aendern
// ---------------------------------------------------------------------------

Future<Map> _rest(MoodleZugang moodle, TestAufbau t, Map<String, String> werte) async {
  final s = await moodle.sesskey();
  final a = await moodle.senden('/mod/quiz/edit_rest.php', [
    for (final e in werte.entries) MapEntry(e.key, e.value),
    MapEntry('sesskey', s),
    MapEntry('courseid', '${t.kurs}'),
    MapEntry('quizid', '${t.quizid}'),
  ]);
  // Ein 403 kommt von einem Filter vor Moodle. Moodles AJAX-Fehler können
  // dagegen auch nach dem Commit aus einem Ereignisbeobachter stammen.
  verbotenAblehnen(a);
  Object? j;
  try {
    j = a.text.trim().isEmpty ? {} : jsonDecode(a.text);
  } catch (_) {
    if (a.status >= 400) throw MoodleFehler('edit_rest.php antwortete mit HTTP ${a.status}.');
    throw MoodleFehler('edit_rest.php antwortete nicht mit JSON: ${a.text.length > 120 ? a.text.substring(0, 120) : a.text}');
  }
  if (j is Map && j['error'] != null) {
    // Moodle's messages carry HTML, here the link to the attempts (#607).
    final meldung = 'edit_rest.php: ${nameNormal(html_parser.parseFragment('${j['error']}').text ?? '')}';
    // structure::check_can_be_edited() runs before remove_slot, move_slot and
    // the page breaks change anything: nothing was saved. Any other error may
    // come after the change (E37).
    if (a.status < 500 && j['errorcode'] == 'cannoteditafterattempts') throw FormularAbgelehnt(meldung);
    throw MoodleFehler(meldung);
  }
  if (a.status >= 400) throw MoodleFehler('edit_rest.php antwortete mit HTTP ${a.status}.');
  return j is Map ? j : {};
}

/// Ordnet die Antwort von edit.php auf eine Änderung ein (E37). Nur 403 belegt
/// eine Ablehnung durch einen Filter vor Moodle. Moodle kann nach dem Anlegen
/// eines Platzes mit 404 scheitern; andere HTTP-Fehler bleiben daher unklar.
void _antwortPruefen(Antwort a) {
  if (a.status == HttpStatus.forbidden) throw FormularAbgelehnt(formularAbgelehnt(a.status, const []));
  if (a.status >= 400) throw MoodleFehler('Moodle antwortete beim Ändern des Tests mit HTTP ${a.status}.');
}

String _komma(num x) => (x == x.roundToDouble() ? x.toInt().toString() : x.toString()).replaceAll('.', ',');

String _aktionText(Map a, TestAufbau t) {
  String platz(Object? id) {
    final x = t.plaetze.where((p) => '${p.slotid}' == '$id').firstOrNull;
    return x == null ? 'Platz $id (gibt es nicht!)' : '„${x.name}" (Platz $id)';
  }

  return switch (a['art']) {
    'frage_hinzufuegen' => 'Frage ${a['frage']} einfügen${a['seite'] == null ? ' (letzte Seite)' : ' auf Seite ${a['seite']}'}',
    'zufall_hinzufuegen' => '${a['anzahl']} Zufallsfrage(n) aus Kategorie ${a['kategorie']}'
        '${a['unterkategorien'] == true ? ' samt Unterkategorien' : ''}',
    'entfernen' => '${platz(a['platz'])} aus dem Test nehmen (die Frage bleibt in der Sammlung)',
    'punkte' => '${platz(a['platz'])}: ${a['wert']} Punkte',
    'verschieben' => '${platz(a['platz'])} hinter ${a['hinter'] == 0 || a['hinter'] == null ? 'den Anfang' : platz(a['hinter'])}',
    'reihenfolge' => 'Reihenfolge: ${(a['plaetze'] as List).map(platz).join(', ')}',
    'seiten' => 'Seiten neu aufteilen: ${a['pro_seite'] == 0 ? 'alles auf eine Seite' : '${a['pro_seite']} je Seite'}',
    'beste_bewertung' => 'Beste Bewertung: ${a['wert'] == 'summe' ? 'Summe der Fragenpunkte (${_z(t.summe)})' : a['wert']}',
    'seitenumbruch' => 'Seitenumbruch hinter ${platz(a['platz'])} ${a['an'] == true ? 'setzen' : 'entfernen'}',
    'abschnitt_anlegen' => 'Testabschnitt „${a['name']}" ab Seite ${a['seite']} anlegen',
    'abschnitt_umbenennen' =>
      'Testabschnitt ${a['abschnitt']} „${a['name']}" umbenennen in „${a['neuer_name']}"',
    'abschnitt_loeschen' =>
      'Testabschnitt ${a['abschnitt']} „${a['name']}" löschen (die Fragen bleiben, sein „Fragen mischen" entfällt)',
    'bedingung' => '${platz(a['platz'])}: ${a['an'] == true ? 'erst nach der vorigen Frage beantwortbar' : 'Bedingung zur vorigen Frage aufheben'}',
    'mischen' => 'Fragen mischen: ${a['an'] == true ? 'an' : 'aus'} (Testabschnitt ${_testabschnitt(a, t).id})',
    _ => throw MoodleFehler('Unbekannte Aktion „${a['art']}". Möglich: frage_hinzufuegen, zufall_hinzufuegen, '
        'entfernen, punkte, verschieben, reihenfolge, seiten, seitenumbruch, abschnitt_anlegen, abschnitt_umbenennen, '
        'abschnitt_loeschen, bedingung, beste_bewertung, mischen.'),
  };
}

/// Der gemeinte Testabschnitt: angegeben, oder der einzige.
TestAbschnitt _testabschnitt(Map a, TestAufbau t) {
  if (a['an'] is! bool) throw MoodleFehler('mischen braucht an: true oder false.');
  if (t.abschnitte.isEmpty) throw MoodleFehler('Kein Kästchen „Fragen mischen" auf der Testseite gefunden.');
  final id = (a['abschnitt'] as num?)?.toInt();
  if (id == null) {
    if (t.abschnitte.length == 1) return t.abschnitte.single;
    throw MoodleFehler('Der Test hat ${t.abschnitte.length} Testabschnitte -- abschnitt angeben: '
        '${t.abschnitte.map((x) => '${x.id}${x.name.isEmpty ? '' : ' „${x.name}"'}').join(', ')}.');
  }
  return t.abschnitte.where((x) => x.id == id).firstOrNull ??
      (throw MoodleFehler('Testabschnitt $id gibt es nicht; vorhanden: ${t.abschnitte.map((x) => x.id).join(', ')}.'));
}

const _aufteilungsArten = {'seitenumbruch', 'abschnitt_anlegen', 'abschnitt_umbenennen', 'abschnitt_loeschen', 'bedingung'};

TestAbschnitt _genannterAbschnitt(Map a, TestAufbau t) {
  final id = (a['abschnitt'] as num?)?.toInt();
  final x = t.abschnitte.where((x) => x.id == id).firstOrNull ??
      (throw MoodleFehler('Testabschnitt $id gibt es nicht; vorhanden: ${t.abschnitte.map((x) => x.id).join(', ')}.'));
  final name = a['name'];
  if (name is! String || _glatt(name) != x.name) {
    throw MoodleFehler('Abgebrochen, nichts geändert: Testabschnitt $id heißt „${x.name}", nicht „${name ?? ''}" '
        '(name aus test_lesen, ohne Überschrift leer).');
  }
  return x;
}

void _ueberschriftPruefen(Object? name) {
  if (name is! String || _glatt(name).isEmpty) throw MoodleFehler('Die Überschrift fehlt: name bzw. neuer_name angeben.');
  // PARAM_TEXT: Moodle nähme HTML still heraus.
  if (name.contains('<')) throw MoodleFehler('Eine Überschrift darf kein „<" enthalten.');
}

/// Was an Seitenumbrüchen, Testabschnitten und Bedingungen am Stand [t]
/// scheitern kann; vor der Freigabe und noch einmal vor dem Schreiben.
void _aufteilungPruefen(Map a, TestAufbau t) {
  int stelle() {
    final i = t.plaetze.indexWhere((x) => '${x.slotid}' == '${a['platz']}');
    if (i < 0) throw MoodleFehler('Abgebrochen, nichts geändert: Platz ${a['platz']} gibt es im Test nicht (mehr).');
    return i;
  }

  void ohneVersuche() {
    if (t.hatVersuche) throw MoodleFehler('Zu diesem Test gibt es Versuche: Moodle lässt das nicht mehr ändern.');
  }

  switch (a['art']) {
    case 'seitenumbruch':
      ohneVersuche();
      final i = stelle();
      if (i == t.plaetze.length - 1) throw MoodleFehler('Hinter der letzten Frage gibt es keinen Seitenumbruch.');
      final naechster = t.plaetze[i + 1].slotid;
      if (a['an'] == false && t.abschnitte.any((x) => x.plaetze.firstOrNull == naechster)) {
        throw MoodleFehler('Dahinter beginnt ein Testabschnitt; er beginnt immer auf einer neuen Seite.');
      }
    case 'abschnitt_anlegen':
      ohneVersuche();
      final seite = (a['seite'] as num?)?.toInt() ?? 0;
      if (seite < 2 || seite > t.seiten) {
        throw MoodleFehler('Ein Testabschnitt lässt sich nicht auf Seite $seite anlegen: möglich ab Seite 2 bis '
            '${t.seiten} (Seite 1 gehört zum ersten; sonst zuerst seitenumbruch setzen).');
      }
      final ab = t.plaetze.where((x) => x.seite == seite).firstOrNull?.slotid;
      if (t.abschnitte.any((x) => x.plaetze.firstOrNull == ab)) {
        throw MoodleFehler('Auf Seite $seite beginnt schon ein Testabschnitt.');
      }
    case 'abschnitt_umbenennen':
      _genannterAbschnitt(a, t);
    case 'abschnitt_loeschen':
      if (_genannterAbschnitt(a, t).id == t.abschnitte.first.id) {
        throw MoodleFehler('Den ersten Testabschnitt kann Moodle nicht löschen (umbenennen geht).');
      }
    case 'bedingung':
      final i = stelle();
      if (i == 0) throw MoodleFehler('Die erste Frage hat keine vorige Frage.');
      final x = t.plaetze[i];
      if (x.bedingung == null) {
        throw MoodleFehler('Moodle zeigt für Platz ${x.slotid} keine Bedingung (etwa weil es schon Versuche gibt).');
      }
      if (a['an'] == true && !x.bedingungMoeglich) {
        throw MoodleFehler('Die Bedingung wirkt hier nicht: Die vorige Frage lässt sich nicht während des Versuchs '
            'abschließen (nötig: Frageverhalten mit sofortiger Rückmeldung, freie Navigation, im Testabschnitt '
            'der vorigen Frage nicht gemischt).');
      }
  }
}

Future<(TestAufbau, KursAktivitaet)> _testMitAktivitaet(MoodleZugang moodle, int cmid) async {
  final t = await testLesen(moodle, cmid);
  final struktur = t.kurs == null ? null : await kursLesen(moodle, t.kurs!);
  final c = struktur?.nachCmid[cmid];
  if (c == null) throw MoodleFehler('Test cmid $cmid nicht in der Kursstruktur gefunden.');
  return (t, c);
}

/// Den Test lesen und seinen Namen gegen den genannten prüfen, wie er in der
/// Kursstruktur steht; passt er nicht, bricht es ab, bevor etwas geschieht.
Future<(TestAufbau, KursAktivitaet)> testMitNamen(MoodleZugang moodle, int cmid, String name) async {
  final (t, c) = await _testMitAktivitaet(moodle, cmid);
  if (c.name.replaceAll(RegExp(r'\s+'), ' ').trim() != name.replaceAll(RegExp(r'\s+'), ' ').trim()) {
    throw MoodleFehler('Abgebrochen, nichts geändert: cmid $cmid heißt „${c.name}", nicht „$name".');
  }
  return (t, c);
}

/// Setzt die Frage [neu] an die Stelle des Platzes [alt]: dieselbe Seite,
/// dieselbe Stelle, dieselben Punkte; der alte Platz geht. Ohne Umsortieren
/// des ganzen Tests, so bleibt auch eine von Hand gesetzte Seitenaufteilung:
/// einfügen auf der Seite des alten Platzes, direkt hinter ihn schieben, dann
/// den alten entfernen. Die Punkte kommen vom alten Platz, nicht von der
/// neuen Frage -- sie sind das, was der Test bisher gezählt hat.
/// Gibt den neuen Stand, eine Zeile Bericht und ob alles stimmt.
Future<(TestAufbau, String, bool)> platzErsetzen(MoodleZugang moodle, TestAufbau t, Platz alt, int neu,
    {String? sesskey, void Function()? teilweise}) async {
  final cmid = t.cmid;
  final stelle = t.plaetze.indexWhere((x) => x.slotid == alt.slotid);
  final s = sesskey ?? await moodle.sesskey();
  _antwortPruefen(await moodle.aufrufen('/mod/quiz/edit.php?cmid=$cmid&addquestion=$neu&addonpage=${alt.seite ?? 0}&sesskey=$s'));
  teilweise?.call();
  var n = await testLesen(moodle, cmid);
  final vorher = {for (final x in t.plaetze) x.slotid};
  final dazu = n.plaetze.where((x) => !vorher.contains(x.slotid)).toList();
  if (dazu.length != 1) {
    return (n, '„${alt.name}" (Platz ${alt.slotid}): Frage $neu NICHT eingefügt (${dazu.length} neue Plätze)', false);
  }
  final platz = dazu.single.slotid;
  await _rest(moodle, n,
      {'class': 'resource', 'field': 'move', 'id': '$platz', 'previousid': '${alt.slotid}', 'page': '${alt.seite ?? 1}'});
  if (alt.punkte != null && (dazu.single.punkte == null || (dazu.single.punkte! - alt.punkte!).abs() >= 0.005)) {
    await _rest(moodle, n, {'class': 'resource', 'field': 'updatemaxmark', 'id': '$platz', 'maxmark': '${alt.punkte}'});
  }
  await _rest(moodle, n, {'class': 'resource', 'action': 'DELETE', 'id': '${alt.slotid}'});
  n = await testLesen(moodle, cmid);
  final jetzt = n.plaetze.where((x) => x.slotid == platz).firstOrNull;
  final abweichend = [
    if (jetzt == null) 'neuer Platz fehlt',
    if (n.plaetze.any((x) => x.slotid == alt.slotid)) 'alter Platz noch da',
    if (n.plaetze.length != t.plaetze.length) 'Zahl der Plätze ${n.plaetze.length} statt ${t.plaetze.length}',
    if (jetzt != null && n.plaetze.indexOf(jetzt) != stelle) 'Stelle ${n.plaetze.indexOf(jetzt) + 1} statt ${stelle + 1}',
    if (jetzt != null && jetzt.seite != alt.seite) 'Seite ${jetzt.seite} statt ${alt.seite}',
    if (jetzt != null && alt.punkte != null && (jetzt.punkte == null || (jetzt.punkte! - alt.punkte!).abs() >= 0.005))
      '${_z(jetzt.punkte)} statt ${_z(alt.punkte)} Punkte',
    if (jetzt != null && jetzt.frage != neu) 'Platz zeigt Frage ${jetzt.frage} statt $neu',
  ];
  return (
    n,
    '„${alt.name}" (Platz ${alt.slotid}, S.${alt.seite ?? '?'}, Stelle ${stelle + 1}, ${_z(alt.punkte)} P.) -> '
        'Frage $neu auf Platz $platz: ${abweichend.isEmpty ? 'ok' : 'ABWEICHEND (${abweichend.join('; ')})'}',
    abweichend.isEmpty,
  );
}

typedef _Teststand = ({TestAufbau test, KursAktivitaet aktivitaet});

/// Was ein Lauf von test_aendern zwischen den Aktionen behält. Nach jedem
/// Schreiben wird der Test genau einmal neu gelesen, vor der nächsten Aktion
/// oder als abschließende Rückleseprobe, und daran geprüft, was die Aktion
/// bewirkt hat -- eine spätere kann dasselbe wieder ändern.
class _Lauf {
  _Lauf(this.moodle, this.cmid);
  final MoodleZugang moodle;
  final int cmid;

  /// null: seit dem letzten Lesen wurde gesendet.
  TestAufbau? aktuell;

  /// Die noch ausstehende Prüfung der zuletzt gesendeten Aktion.
  void Function(TestAufbau nachher)? offen;

  final bericht = <String>[];
  final abweichungen = <String>[];
  final nichtGeprueft = <String>{};

  Future<TestAufbau> lesen() async {
    if (aktuell case final t?) return t;
    final t = await testLesen(moodle, cmid);
    offen?.call(t);
    offen = null;
    return aktuell = t;
  }

  void vermerken(bool ok, String was, String zeile) {
    if (!ok) abweichungen.add(was);
    bericht.add(zeile);
  }
}

/// Die Seite, auf die Moodle einen neuen Platz mit der verlangten [seite] legt:
/// höchstens eine hinter die bisher letzte (quiz_add_quiz_question).
int _zielseite(int seite, TestAufbau vorher) {
  final hinterLetzter = (vorher.plaetze.isEmpty ? 0 : vorher.seiten) + 1;
  return seite < hinterLetzter ? seite : hinterLetzter;
}

/// Ob ein neuer Platz auf Seite [ist] zum Auftrag passt. Ohne verlangte Seite
/// ([seite] 0) hängt Moodle ihn an die letzte oder, wenn die voll ist, auf eine
/// neue dahinter; wie viele Fragen eine Seite fasst, steht nicht im Stand.
bool _aufSeite(int? ist, int seite, TestAufbau vorher) {
  if (ist == null) return false;
  if (seite != 0) return ist == _zielseite(seite, vorher);
  return ist >= (vorher.plaetze.isEmpty ? 1 : vorher.seiten);
}

/// Eine Aktion von test_aendern als Schritt des Schreibvorgangs. Alles, was an
/// den Angaben oder am Stand scheitern kann, geschieht beim Vorbereiten: Dann
/// hat Moodle von der Aktion nichts gesehen.
Schreibaktion _schritt(_Lauf lauf, Map<String, Object?> a, String beschreibung) {
  final moodle = lauf.moodle;
  final cmid = lauf.cmid;
  late final Schreibaktion schritt;
  schritt = Schreibaktion(beschreibung, () async {
    final vorher = await lauf.lesen();
    final sk = await moodle.sesskey();
    Future<void> Function() senden;
    switch (a['art']) {
      case 'frage_hinzufuegen':
        final frage = (a['frage'] as num).toInt();
        final seite = (a['seite'] as num?)?.toInt() ?? 0;
        senden = () async {
          _antwortPruefen(
              await moodle.aufrufen('/mod/quiz/edit.php?cmid=$cmid&addquestion=$frage&addonpage=$seite&sesskey=$sk'));
          lauf.offen = (t) {
            final neu = t.plaetze.where((p) => !vorher.plaetze.any((alt) => alt.slotid == p.slotid)).toList();
            final ok = neu.length == 1 && neu.single.frage == frage && _aufSeite(neu.single.seite, seite, vorher);
            final wo = seite == 0 ? 'am Ende' : 'auf Seite ${_zielseite(seite, vorher)}';
            lauf.vermerken(ok, 'Frage $frage $wo eingefügt', 'Frage $frage $wo eingefügt: ${ok ? 'ja' : 'NEIN'}');
          };
        };
      case 'zufall_hinzufuegen':
        final anzahl = (a['anzahl'] as num).toInt();
        final seite = (a['seite'] as num?)?.toInt() ?? 0;
        final werte = {
          'cmid': cmid,
          'addonpage': seite,
          'randomcount': anzahl,
          'filtercondition': jsonEncode({
            'filter': {
              'category': {
                'jointype': 1,
                'values': [(a['kategorie'] as num).toInt()],
                'filteroptions': {'includesubcategories': a['unterkategorien'] == true},
              }
            }
          }),
        };
        senden = () async {
          // The service checks parameters, login, context and mod/quiz:manage
          // before the first random slot; other errors may come after some.
          await dienstSchreiben(moodle, 'mod_quiz_add_random_questions', werte);
          lauf.offen = (t) {
            final neu = t.plaetze.where((p) => !vorher.plaetze.any((alt) => alt.slotid == p.slotid)).toList();
            final dazu = t.plaetze.length - vorher.plaetze.length;
            final ok = dazu == anzahl && neu.every((p) => _aufSeite(p.seite, seite, vorher));
            lauf.vermerken(ok, 'Zufallsfragen ($dazu statt $anzahl)',
                'Zufallsfragen: $dazu Platz/Plätze dazu (erwartet $anzahl)${ok ? '' : ' -- ABWEICHEND'}');
            lauf.nichtGeprueft.add('Kategorie der Zufallsfragen');
          };
        };
      case 'entfernen':
        final platz = '${a['platz']}';
        _nichtEinzige(vorher.abschnitte.map((x) => x.plaetze), platz);
        senden = () async {
          await _rest(moodle, vorher, {'class': 'resource', 'action': 'DELETE', 'id': platz});
          lauf.offen = (t) {
            final weg = !t.plaetze.any((x) => '${x.slotid}' == platz);
            lauf.vermerken(weg, 'Platz $platz entfernt', 'Platz $platz entfernt: ${weg ? 'ja' : 'NEIN'}');
          };
        };
      case 'punkte':
        final w = (a['wert'] as num).toDouble();
        senden = () async {
          await _rest(
              moodle, vorher, {'class': 'resource', 'field': 'updatemaxmark', 'id': '${a['platz']}', 'maxmark': '$w'});
          lauf.offen = (t) {
            // Die Schreibantwort formatiert den angeforderten Wert, nicht den
            // gespeicherten: Maßgeblich ist der frisch gelesene Platz.
            final ist = t.plaetze.where((p) => '${p.slotid}' == '${a['platz']}').firstOrNull?.punkte;
            final ok = ist != null && (ist - w).abs() < 0.005;
            lauf.vermerken(ok, 'Punkte von Platz ${a['platz']}',
                'Platz ${a['platz']}: ${_z(ist)} Punkte (${ok ? 'ok' : 'ABWEICHEND'}), neue Summe ${_z(t.summe)}');
          };
        };
      case 'verschieben':
        final platz = (a['platz'] as num).toInt();
        _nichtEinzige(vorher.abschnitte.map((x) => x.plaetze), platz);
        final hinter = (a['hinter'] as num?)?.toInt() ?? 0;
        var seite = (a['seite'] as num?)?.toInt() ??
            (hinter == 0 ? 1 : vorher.plaetze.where((x) => x.slotid == hinter).firstOrNull?.seite ?? 1);
        if (seite > vorher.seiten) seite = vorher.seiten;
        // Stand der verschobene Platz allein auf seiner Seite und kommt auf eine
        // spätere, entfällt die alte, und die folgenden Seiten rücken nach
        // (structure::move_slot).
        final alt = vorher.plaetze.where((x) => x.slotid == platz).firstOrNull?.seite;
        final entfaellt = alt != null && alt < seite && vorher.plaetze.where((x) => x.seite == alt).length == 1;
        final erwartet = entfaellt ? seite - 1 : seite;
        senden = () async {
          await _rest(moodle, vorher,
              {'class': 'resource', 'field': 'move', 'id': '$platz', 'previousid': '$hinter', 'page': '$seite'});
          lauf.offen = (t) {
            final ids = t.plaetze.map((x) => x.slotid).toList();
            final i = ids.indexOf(platz);
            final positionOk = hinter == 0 ? i == 0 : i > 0 && ids[i - 1] == hinter;
            final ok = positionOk && t.plaetze[i].seite == erwartet;
            lauf.vermerken(ok, 'Platz $platz auf Seite $erwartet verschoben',
                'Platz $platz auf Seite $erwartet verschoben: ${ok ? 'ja' : 'NEIN'}');
          };
        };
      case 'reihenfolge':
        if (vorher.abschnitte.length > 1) throw MoodleFehler(_mehrereAbschnitte);
        final plaetze = [for (final x in a['plaetze'] as List) (x as num).toInt()];
        senden = () async {
          var wieder = '';
          // Auch wenn ein späterer Zug scheitert, braucht der Teilbericht ein
          // Urteil über Reihenfolge und die freigegebene Seitenaufteilung.
          lauf.offen = (t) {
            final ok = t.plaetze.map((x) => x.slotid).join(',') == plaetze.join(',');
            lauf.vermerken(ok, 'Reihenfolge',
                'Reihenfolge: ${ok ? 'stimmt' : 'STIMMT NICHT'}$wieder; Seiten vorher ${vorher.seiten}, jetzt ${t.seiten}');
            final je = vorher.proSeite;
            if (vorher.seiten > 1 && je != null) {
              final seitenOk = t.plaetze.indexed.every((x) => x.$2.seite == x.$1 ~/ je + 1);
              lauf.vermerken(seitenOk, 'Seitenaufteilung',
                  'Seitenaufteilung ($je je Seite): ${seitenOk ? 'stimmt' : 'STIMMT NICHT'}');
            }
          };
          var vorige = 0;
          for (final id in plaetze) {
            await _rest(
                moodle, vorher, {'class': 'resource', 'field': 'move', 'id': '$id', 'previousid': '$vorige', 'page': '1'});
            schritt.teilweise = true;
            vorige = id;
          }
          if (vorher.seiten > 1 && vorher.proSeite != null && (await testLesen(moodle, cmid)).seiten < vorher.seiten) {
            await _seiten(moodle, cmid, vorher.proSeite!);
            wieder = ', Seitenaufteilung (${vorher.proSeite} je Seite) wiederhergestellt';
          }
        };
      case 'seiten':
        final n = (a['pro_seite'] as num).toInt();
        senden = () async {
          await _seiten(moodle, cmid, n);
          lauf.offen = (t) {
            // Jeder Testabschnitt beginnt eine neue Seite (quiz_repaginate_questions).
            final anfaenge = {for (final x in t.abschnitte.skip(1)) x.plaetze.firstOrNull};
            var erwartet = 1, auf = 0;
            for (final x in t.plaetze) {
              if (auf > 0 && (anfaenge.contains(x.slotid) || (n > 0 && auf == n))) (erwartet, auf) = (erwartet + 1, 0);
              auf++;
            }
            final ok = t.seiten == erwartet;
            lauf.vermerken(ok, 'Seitenzahl', 'Seiten: ${t.seiten} (erwartet $erwartet)${ok ? '' : ' -- ABWEICHEND'}');
          };
        };
      case 'beste_bewertung':
        final w = a['wert'] == 'summe' ? vorher.summe : (a['wert'] as num).toDouble();
        if (w == null) throw MoodleFehler('Summe der Fragenpunkte nicht lesbar.');
        senden = () async {
          _antwortPruefen(await moodle.senden('/mod/quiz/edit.php', [
            MapEntry('cmid', '$cmid'),
            MapEntry('sesskey', sk),
            MapEntry('maxgrade', _komma(w)),
            const MapEntry('savechanges', '1'),
          ]));
          lauf.offen = (t) {
            final ok = t.beste != null && (t.beste! - w).abs() < 0.005;
            lauf.vermerken(ok, 'Beste Bewertung', 'Beste Bewertung: ${_z(t.beste)} (${ok ? 'ok' : 'ABWEICHEND'})');
          };
        };
      case 'seitenumbruch':
        _aufteilungPruefen(a, vorher);
        final i = vorher.plaetze.indexWhere((x) => '${x.slotid}' == '${a['platz']}');
        final davor = vorher.plaetze[i], dahinter = vorher.plaetze[i + 1];
        final an = a['an'] == true;
        final schonSo = (davor.seite != dahinter.seite) == an;
        senden = () async {
          if (!schonSo) {
            await _rest(moodle, vorher,
                {'class': 'resource', 'field': 'updatepagebreak', 'id': '${dahinter.slotid}', 'value': an ? '2' : '1'});
          }
          lauf.offen = (t) {
            final seite = {for (final x in t.plaetze) x.slotid: x.seite};
            final um = schonSo ? 0 : (an ? 1 : -1);
            final ok = t.plaetze.length == vorher.plaetze.length &&
                vorher.plaetze.indexed.every((x) => seite[x.$2.slotid] == x.$2.seite! + (x.$1 > i ? um : 0));
            lauf.vermerken(ok, 'Seitenumbruch hinter Platz ${davor.slotid}',
                'Seitenumbruch hinter Platz ${davor.slotid}: ${an ? 'gesetzt' : 'entfernt'}'
                    '${schonSo ? ' (war schon so)' : ''}${ok ? '' : ' -- ABWEICHEND'}');
          };
        };
      case 'abschnitt_anlegen':
        _aufteilungPruefen(a, vorher);
        final seite = (a['seite'] as num).toInt();
        final ueberschrift = _glatt(a['name'] as String);
        senden = () async {
          _antwortPruefen(await moodle.aufrufen('/mod/quiz/edit.php?cmid=$cmid&addsectionatpage=$seite&sesskey=$sk'));
          schritt.teilweise = true;
          final ab = vorher.plaetze.firstWhere((x) => x.seite == seite).slotid;
          List<TestAbschnitt> neue(TestAufbau t) =>
              [for (final x in t.abschnitte) if (!vorher.abschnitte.any((v) => v.id == x.id)) x];
          lauf.offen = (t) {
            final neu = neue(t);
            final ok = neu.length == 1 && neu.single.name == ueberschrift && neu.single.plaetze.firstOrNull == ab;
            lauf.vermerken(ok, 'Testabschnitt „$ueberschrift"',
                'Testabschnitt „$ueberschrift" ab Seite $seite: ${ok ? 'angelegt (${neu.single.id})' : 'NICHT wie verlangt'}');
          };
          final neu = neue(await testLesen(moodle, cmid));
          if (neu.length == 1) {
            await _rest(moodle, vorher,
                {'class': 'section', 'field': 'updatesectiontitle', 'id': '${neu.single.id}', 'newheading': ueberschrift});
          }
        };
      case 'abschnitt_umbenennen':
        _aufteilungPruefen(a, vorher);
        final id = _genannterAbschnitt(a, vorher).id;
        final ueberschrift = _glatt(a['neuer_name'] as String);
        senden = () async {
          await _rest(moodle, vorher,
              {'class': 'section', 'field': 'updatesectiontitle', 'id': '$id', 'newheading': ueberschrift});
          lauf.offen = (t) {
            final ok = t.abschnitte.where((x) => x.id == id).firstOrNull?.name == ueberschrift;
            lauf.vermerken(ok, 'Überschrift von Testabschnitt $id',
                'Testabschnitt $id heißt „$ueberschrift": ${ok ? 'ja' : 'NEIN'}');
          };
        };
      case 'abschnitt_loeschen':
        _aufteilungPruefen(a, vorher);
        final id = _genannterAbschnitt(a, vorher).id;
        senden = () async {
          await _rest(moodle, vorher, {'class': 'section', 'action': 'DELETE', 'id': '$id'});
          lauf.offen = (t) {
            final ok = !t.abschnitte.any((x) => x.id == id) && t.plaetze.length == vorher.plaetze.length;
            lauf.vermerken(ok, 'Testabschnitt $id gelöscht', 'Testabschnitt $id gelöscht: ${ok ? 'ja' : 'NEIN'}');
          };
        };
      case 'bedingung':
        _aufteilungPruefen(a, vorher);
        final platz = '${a['platz']}';
        final an = a['an'] == true;
        senden = () async {
          await _rest(moodle, vorher,
              {'class': 'resource', 'field': 'updatedependency', 'id': platz, 'value': an ? '1' : '0'});
          lauf.offen = (t) {
            final ok = t.plaetze.where((x) => '${x.slotid}' == platz).firstOrNull?.bedingung == an;
            lauf.vermerken(ok, 'Bedingung von Platz $platz',
                'Platz $platz ${an ? 'erst nach der vorigen Frage' : 'ohne Bedingung'}: ${ok ? 'ja' : 'NEIN'}');
          };
        };
      case 'mischen':
        final ab = _testabschnitt(a, vorher);
        final an = a['an'] == true;
        senden = () async {
          await _rest(moodle, vorher,
              {'class': 'section', 'field': 'updateshufflequestions', 'id': '${ab.id}', 'newshuffle': an ? '1' : '0'});
          lauf.offen = (t) {
            final ist = t.abschnitte.where((x) => x.id == ab.id).firstOrNull?.mischen;
            lauf.vermerken(
                ist == an,
                'Mischen in Testabschnitt ${ab.id}',
                'Fragen mischen (Testabschnitt ${ab.id}): ${ist == null ? '?' : ist ? 'an' : 'aus'} '
                    '(${ist == an ? 'ok' : 'ABWEICHEND'})');
          };
        };
      default:
        // _aktionText hat jede unbekannte Art schon vor der Freigabe abgewiesen.
        throw MoodleFehler('Unbekannte Aktion „${a['art']}".');
    }
    return () {
      lauf.aktuell = null;
      return senden();
    };
  });
  return schritt;
}

const _mehrereAbschnitte = 'reihenfolge geht nicht bei mehreren Testabschnitten; Plätze einzeln verschieben.';

/// Moodle wirft beim Entfernen oder Verschieben der einzigen Frage eines
/// Testabschnitts („You cannot remove the last slot in a section") -- als
/// AJAX-Fehler wäre das ein unklarer Ausgang (E37).
void _nichtEinzige(Iterable<Iterable<Object>> abschnitte, Object? platz) {
  if (abschnitte.length > 1 && abschnitte.any((x) => x.length == 1 && '${x.single}' == '$platz')) {
    throw MoodleFehler('Abgebrochen: Platz $platz ist die einzige Frage seines Testabschnitts; Moodle lässt sie weder '
        'entfernen noch verschieben. Zuerst abschnitt_loeschen (beim ersten Abschnitt den folgenden).');
  }
}

/// Prüft vor Freigabe und erstem Schreiben, dass jede genannte Platznummer im
/// Test steht und nicht von einer früheren Aktion desselben Aufrufs entfernt
/// wird: edit_rest.php antwortet auf eine unbekannte mit einem AJAX-Fehler, und
/// der gilt als unklarer Ausgang, der den Test sperrt (E37).
void _plaetzePruefen(List<Map<String, Object?>> aktionen, TestAufbau t) {
  final da = {for (final x in t.plaetze) '${x.slotid}'};
  void pruefen(Object? id) {
    if (!da.contains('$id')) {
      throw MoodleFehler('Abgebrochen, nichts geändert: Platz $id gibt es im Test nicht (mehr). '
          'Vorhanden: ${da.isEmpty ? 'keiner' : da.join(', ')} (slotids aus test_lesen).');
    }
  }

  // Die Testabschnitte, wie die früheren Aktionen sie hinterlassen.
  final abschnitte = [for (final x in t.abschnitte) {for (final id in x.plaetze) '$id'}];

  for (final a in aktionen) {
    switch (a['art']) {
      case 'punkte' || 'seitenumbruch' || 'bedingung':
        pruefen(a['platz']);
        if (a['art'] != 'punkte' && a['an'] is! bool) throw MoodleFehler('${a['art']} braucht an: true oder false.');
      case 'abschnitt_anlegen':
        _ueberschriftPruefen(a['name']);
      case 'abschnitt_umbenennen':
        _ueberschriftPruefen(a['neuer_name']);
      case 'abschnitt_loeschen':
        final i = t.abschnitte.indexWhere((x) => x.id == (a['abschnitt'] as num?)?.toInt());
        if (i > 0 && i < abschnitte.length) {
          abschnitte[i - 1].addAll(abschnitte[i]);
          abschnitte[i].clear();
        }
      case 'entfernen':
        pruefen(a['platz']);
        _nichtEinzige(abschnitte.where((x) => x.isNotEmpty), a['platz']);
        da.remove('${a['platz']}');
        for (final x in abschnitte) {
          x.remove('${a['platz']}');
        }
      case 'verschieben':
        pruefen(a['platz']);
        if (a['hinter'] != null && a['hinter'] != 0) pruefen(a['hinter']);
        _nichtEinzige(abschnitte.where((x) => x.isNotEmpty), a['platz']);
        final ziel = abschnitte.where((x) => x.contains('${a['hinter']}')).firstOrNull ?? abschnitte.firstOrNull;
        for (final x in abschnitte) {
          x.remove('${a['platz']}');
        }
        ziel?.add('${a['platz']}');
      case 'reihenfolge':
        // Zug um Zug nach vorn verschöbe die Überschriften mit.
        if (t.abschnitte.length > 1) {
          throw MoodleFehler(_mehrereAbschnitte);
        }
        final ids = [for (final x in a['plaetze'] as List) '$x'];
        if (ids.length != da.length || !ids.toSet().containsAll(da)) {
          throw MoodleFehler('reihenfolge muss jeden Platz des Tests genau einmal enthalten (slotids aus test_lesen).');
        }
        if (t.seiten > 1 && t.proSeite == null && a['seiten_egal'] != true) {
          throw MoodleFehler('Der Test hat ${t.seiten} ungleich belegte Seiten -- von Hand gesetzte Umbrüche. '
              'Umsortieren wirft sie weg und kann sie nicht wiederherstellen. Nur mit seiten_egal: true, danach '
              'seiten neu setzen.');
        }
    }
  }
}

/// Der Stand eines Tests, auf den sich die Freigabe bezieht.
Map<String, String> _freigabeStand(_Teststand s) {
  final t = s.test;
  return {
    'name': s.aktivitaet.name,
    'test': jsonEncode([t.kurs, t.quizid, t.seiten, t.summe, t.beste, t.hatVersuche]),
    'plaetze': jsonEncode([
      for (final x in t.plaetze)
        [x.slotid, x.frage, x.typ, x.name, x.punkte, x.seite, x.festeVersion, x.bankCmid, x.zufallBankCmid, x.bedingung],
    ]),
    'abschnitte': jsonEncode([
      for (final x in t.abschnitte) [x.id, x.name, x.mischen, x.plaetze],
    ]),
  };
}

Map<String, String> testFreigabeStand(TestAufbau test, KursAktivitaet aktivitaet) =>
    _freigabeStand((test: test, aktivitaet: aktivitaet));

Future<String> testAendern(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required String name, required List<Map<String, Object?>> aktionen}) async {
  final lauf = _Lauf(moodle, cmid);

  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Teststand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.aktivitaet.name, was: 'cmid $cmid'),
      lesen: () async {
        final (t, c) = await _testMitAktivitaet(moodle, cmid);
        return (test: t, aktivitaet: c);
      },
      stand: _freigabeStand,
      zielstand: (_) => {'aktionen': jsonEncode(aktionen)},
      anfrage: (s) async {
        final t = s.test;
        if (aktionen.isEmpty) throw MoodleFehler('Keine aktionen angegeben.');
        final beschreibung = [for (final a in aktionen) _aktionText(a, t)];
        _plaetzePruefen(aktionen, t);
        // Nur solange keine frühere Aktion die Aufteilung ändert; danach prüft
        // der Schritt am frischen Stand.
        for (final a in aktionen) {
          if (_aufteilungsArten.contains(a['art'])) _aufteilungPruefen(a, t);
          if (!const {'punkte', 'beste_bewertung', 'mischen'}.contains(a['art'])) break;
        }
        return FreigabeAnfrage(
          testziel: Testziel(
            kurse: [t.kurs],
            loescht: [for (final a in aktionen) if (a['art'] == 'abschnitt_loeschen') '${a['name']}'],
          ),
          titel: 'Test ändern?',
          ab: await fuellenAb(moodle, t.kurs, [cmid]),
          punkte: [
            'Test „${s.aktivitaet.name}" (cmid $cmid, ${await kursBezeichnung(moodle, t.kurs!)}): '
                '${t.plaetze.length} Plätze, Summe ${_z(t.summe)}, Beste Bewertung ${_z(t.beste)}',
            ...beschreibung,
            if (t.hatVersuche) 'ACHTUNG: Es gibt bereits Versuche -- Änderungen verschieben bestehende Bewertungen.',
          ],
          vergleich: const [],
          knopf: 'Ändern',
        );
      },
      aktionen: (s) {
        // Die erste Aktion baut auf dem Stand nach der Freigabe auf.
        lauf.aktuell = s.test;
        return [for (final a in aktionen) _schritt(lauf, a, _aktionText(a, s.test))];
      },
      pruefen: (_) async {
        lauf.aktuell = null;
        await lauf.lesen();
        return Rueckprobe(abweichungen: lauf.abweichungen, nichtGeprueft: lauf.nichtGeprueft.toList());
      },
      meldung: (s, _) => 'Test „${s.aktivitaet.name}" (cmid $cmid) zurückgelesen.',
      nachsatz: (_) {
        final teile = [
          if (lauf.bericht.isNotEmpty) lauf.bericht.join('\n'),
          if (lauf.aktuell case final t?) t.text(),
        ];
        return teile.isEmpty ? null : teile.join('\n\n');
      },
    ),
  );
  return ergebnis.text;
}

/// Seitenaufteilung neu setzen -- der Dialog „Neu aufteilen" von edit.php.
/// Er ordnet nur die vorhandenen Plätze neu; die Testeinstellung „Fragen pro
/// Seite" bleibt, wie sie war.
Future<void> _seiten(MoodleZugang moodle, int cmid, int proSeite) async {
  final s = await moodle.sesskey();
  _antwortPruefen(await moodle.senden('/mod/quiz/edit.php', [
    MapEntry('cmid', '$cmid'),
    MapEntry('sesskey', s),
    MapEntry('questionsperpage', '$proSeite'),
    const MapEntry('repaginate', '1'),
  ]));
}
