import 'package:html/parser.dart' as html_parser;
import '../test.dart';
import '../kurs.dart';
import '../formular.dart';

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
          'Beste Bewertung (${testZ(beste)}) weicht von der Summe der Fragen (${testZ(summe)}) ab.',
        if (plaetze.isEmpty) 'Der Test enthält keine Fragen.',
        if (plaetze.any((x) => x.punkte == 0 && x.typ != 'description'))
          '${plaetze.where((x) => x.punkte == 0 && x.typ != 'description').length} Frage(n) mit 0 Punkten, die keine Beschreibung sind.',
        if (seiten > 1 && proSeite == null) 'Die Seiten sind ungleich belegt (Umbrüche von Hand gesetzt).',
        if (hatVersuche)
          'Zu diesem Test gibt es bereits Versuche: Änderungen an Fragen und Punkten wirken auf bestehende Bewertungen.',
      ];

  String text() {
    final b = StringBuffer('Test cmid $cmid: ${plaetze.length} Plätze auf $seiten Seite(n), Summe der Punkte '
        '${testZ(summe)}, Beste Bewertung ${testZ(beste)}${proSeite == null ? '' : ', $proSeite je Seite'}\n'
        'Zeilen: Seite · slotid · Typ · „Name" · Punkte · questionid\n');
    for (final x in plaetze) {
      b.writeln('  S.${x.seite ?? '?'} · ${x.slotid} · ${x.typ ?? '?'} · „${x.name}" · ${testZ(x.punkte)} P.'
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

String testGlatt(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

String testZ(double? x) => x == null ? '?' : (x == x.roundToDouble() ? x.toInt().toString() : x.toString());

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
    abschnitte.add(TestAbschnitt(id, testGlatt(name), k.attributes.containsKey('checked'), [
      for (final p in li?.querySelectorAll('li.slot') ?? const [])
        ?int.tryParse((p.id as String).replaceFirst('slot-', '')),
    ]));
  }
  return TestAufbau(cmid, quizid, Seitenangaben.aus(seite).kurs, plaetze, hoechste == 0 ? 1 : hoechste, summe, beste,
      versuche, abschnitte);
}
