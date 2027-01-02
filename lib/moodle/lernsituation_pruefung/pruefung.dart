import 'dart:convert';
import 'dart:io';
import '../lernsituation_pruefung.dart';
import '../lernsituation_html.dart';
import 'schucu_leser.dart';
import 'moodle_dateien.dart';
import 'entwurf_leser.dart';

/// Eine Datei der Prüfform: ein Text, den die Prüfung geschrieben hat, oder
/// eine Datei aus dateien/ einer Aktivität, die dorthin kopiert wäre.
class Pruefdatei {
  Pruefdatei.text(String this.text) : pfad = null;
  Pruefdatei.kopie(String this.pfad) : text = null;
  final String? text;
  final String? pfad;
}

class Pruefung {
  /// [bilddateien]: ob ein eingebundenes Bild, das in der Prüfform fehlt,
  /// ein Befund ist. Am Entwurf nicht -- dort meldet [PruefEntwurfLeser]
  /// genauer, in welchem dateien/ es fehlt. [weitere]: {Name: wie ein Befund
  /// sie nennt} der weiteren Aktivitäten (_weitere), die keine Blätter sind.
  Pruefung(
    this.ordner,
    this.vorlagen,
    this.aus, {
    this.bilddateien = true,
    Map<String, String> weitere = const {},
  }) : weitere = Map.of(weitere);

  final Map<String, Pruefdatei> ordner;
  final Map<String, PruefVorlage> vorlagen;
  final StringBuffer aus;
  final bool bilddateien;
  final Map<String, String> weitere;
  // Namen in Anführungszeichen in Ablaufplan und Materialübersicht.
  final zitiert = <String>{};
  final befunde = <(String, String)>[];
  final hinweise = <String>[];
  // Open statements: (file of the check form, place in it).
  final offen = <(String, String)>{};

  void befund(String datei, String text) {
    // Derselbe Verweis kann auf einem Blatt mehrmals stehen; ein Befund genügt.
    if (!befunde.contains((datei, text))) befunde.add((datei, text));
  }

  void hinweis(String text) => hinweise.add(text);

  String lies(String name) {
    final d = ordner[name]!;
    return pruefZeilenumbrueche(d.text ?? utf8.decode(File(d.pfad!).readAsBytesSync()));
  }

  // ---- Tabellen -------------------------------------------------------------

  /// Alle Markdown-Tabellen als Liste von Zeilenlisten (Zellen getrimmt).
  static List<List<List<String>>> tabellen(String text) {
    final raus = <List<List<String>>>[];
    var akt = <List<String>>[];
    for (final z in text.split('\n')) {
      final s = pyStrip(z);
      if (s.startsWith('|')) {
        akt.add([for (final c in _stripZeichen(s, '|').split('|')) pyStrip(c)]);
      } else {
        if (akt.isNotEmpty) raus.add(akt);
        akt = [];
      }
    }
    if (akt.isNotEmpty) raus.add(akt);
    return raus;
  }

  static String _stripZeichen(String s, String z) {
    var a = 0, e = s.length;
    while (a < e && s[a] == z) {
      a++;
    }
    while (e > a && s[e - 1] == z) {
      e--;
    }
    return s.substring(a, e);
  }

  static final _trenner = pyReGanz(r':?-{2,}:?');

  static bool istTrenner(List<String> zeile) =>
      zeile.where((c) => c.isNotEmpty).every((c) => _trenner.hasMatch(c));

  // ---- Handreichung ---------------------------------------------------------
  // Question and the word that still identifies it when a page words it
  // differently. The questions are the table in references/didaktik.md.
  static const checkliste = [
    ('Gibt es eine realistische Handlungssituation?', 'realistische Handlungssituation'),
    ('Gibt es eine konkrete Problemstellung?', 'konkrete Problemstellung'),
    ('Gibt es mehrere Lösungswege?', 'mehrere Lösungswege'),
    ('Müssen Entscheidungen getroffen werden?', 'Entscheidungen getroffen'),
    ('Werden alle Phasen der vollständigen Handlung durchlaufen?', 'vollständigen Handlung'),
    ('Entsteht ein Handlungsergebnis?', 'Handlungsergebnis'),
    ('Werden Fach- und Personalkompetenzen gefördert?', 'Personalkompetenz'),
    ('Arbeiten die Lernenden selbstständig?', 'selbstständig'),
    ('Gibt es kooperative Lernanteile?', 'kooperative'),
    ('Gibt es eine Reflexionsphase?', 'Reflexionsphase'),
    ('Dienen die Inhalte der Handlung?', 'Dienen die Inhalte'),
    ('Benennt die Handlungssituation den Rahmen?', 'Rahmen'),
    ('Sind schulische Entscheidungen berücksichtigt?', 'schulische Entscheidungen'),
  ];

  static final _keinWortzeichen = pyRe(r'[^a-zäöüß0-9]+');

  static String _vergleichstext(String s) => pyStrip(s.toLowerCase().replaceAll(_keinWortzeichen, ' '));

  /// The template questions that no row asks, each row counting once: first
  /// those worded like the template, then by their key word.
  static List<String> _fehlendeFragen(List<String> zeilen) {
    final uebrig = [for (final z in zeilen) _vergleichstext(z)];
    final offene = [
      for (final (frage, wort) in checkliste)
        if (!uebrig.remove(_vergleichstext(frage))) (frage, wort),
    ];
    final fehlt = <String>[];
    for (final (frage, wort) in offene) {
      final i = uebrig.indexWhere((z) => z.contains(_vergleichstext(wort)));
      if (i < 0) {
        fehlt.add(frage);
      } else {
        uebrig.removeAt(i);
      }
    }
    return fehlt;
  }

  static final _materialKennung = pyRe('(?:Lösung\\s+zur?\\s+)?$pruefBlatt|Handlungssituation');
  static final _schritt = pyRe(r'^###\s+Schritt\s+\d+', multiLine: true);
  static final _phasen = pyRe(r'^##\s+Phasen', multiLine: true);

  /// Prüft die Handreichung; [richt] ist der Zeitrichtwert aus der
  /// SchuCu-Tabelle in Minuten (oder null).
  (Set<String>, List<String>) handreichung(String name, int? richt) {
    // Eine SchuCu-Tabelle hier meldet schon, wer die Seiten liest (unten,
    // „Entwurf und Stand in Moodle") -- die Prüfform hat keine Tags mehr.
    final t = lies(name);
    platzhalter(name, t);
    final tabs = tabellen(t);

    // Ablaufplan
    List<List<String>>? plan;
    for (final tab in tabs) {
      final kopf = [for (final c in tab[0]) c.toLowerCase()];
      if (kopf.any((c) => c.contains('zeit')) && kopf.any((c) => c.contains('material'))) {
        plan = tab;
        break;
      }
    }
    final genannt = <String>{};
    if (plan == null) {
      befund(name, 'Ablaufplan-Tabelle (Spalten Zeit und Material) fehlt');
    } else {
      final kopf = [for (final c in plan[0]) c.toLowerCase()];
      final iz = kopf.indexWhere((c) => c.contains('zeit'));
      final im = kopf.indexWhere((c) => c.contains('material'));
      final ip = kopf.indexWhere((c) => c.contains('phase'));
      final isf = kopf.indexWhere((c) => c.contains('sozialform'));
      var summe = 0, nr = 0;
      int? summenzeile;
      final groesster = iz > im ? iz : im;
      // Eine Zeile mit weniger Zellen als der Kopf hat in der Spalte nichts.
      String zelle(List<String> z, int i) => i < z.length ? z[i] : '';
      for (final z in plan.skip(1)) {
        if (istTrenner(z) || z.length <= groesster) continue;
        final zeit = pyStrip(z[iz].replaceAll('*', ''));
        if (z.join(' ').toLowerCase().contains('summe')) {
          summenzeile = pruefIstZahl(zeit) ? pruefZahl(zeit) : null;
          continue;
        }
        nr++;
        if (!pruefIstZahl(zeit)) {
          befund(name, 'Ablaufplan Zeile $nr: Zeit ist keine Zahl (${pyRepr(zeit)})');
        } else {
          summe += pruefZahl(zeit);
        }
        if (ip >= 0 && pyStrip(zelle(z, ip)).isEmpty) {
          befund(name, 'Ablaufplan Zeile $nr: Phase fehlt');
        }
        if (isf >= 0 && pyStrip(zelle(z, isf)).isEmpty) {
          befund(name, 'Ablaufplan Zeile $nr: Sozialform fehlt');
        }
        // Material: Kennungen und Namen weiterer Aktivitäten in
        // Anführungszeichen, durch Komma getrennt, oder „—".
        for (final k in findeAlle(_materialKennung, z[im])) {
          genannt.add(verweisSchluessel(k));
        }
        for (final q in findeGruppe(pruefZitiert, z[im])) {
          zitiert.add(textNorm(q));
        }
      }
      if (summenzeile == null) {
        befund(name, 'Ablaufplan: Summenzeile fehlt oder nicht lesbar');
      } else if (summenzeile != summe) {
        befund(name, 'Ablaufplan: Summenzeile sagt $summenzeile, die Zeilen ergeben $summe');
      }
      if (richt != null && summe != 0) {
        final abw = summe - richt;
        if (abw.abs() > richt * 0.1) {
          befund(
            name,
            'Ablaufplan: $summe min geplant bei Zeitrichtwert $richt min (${abw >= 0 ? '+' : ''}$abw)',
          );
        } else {
          hinweis('Ablaufplan: $summe min bei Richtwert $richt min');
        }
      }
      // Je Zeile ein Detailabschnitt? In der Textseite <h4>, im Buch
      // ein Unterkapitel -- beides ### in der Prüfform.
      final schritte = _schritt.allMatches(t).length;
      if (schritte < nr) {
        befund(
          name,
          'Ablaufplan hat $nr Zeilen, aber nur $schritte Schritte -- je Zeile eine '
          'Überschrift „Schritt n: …" unter „Die Schritte im Einzelnen"',
        );
      }
    }

    // Materialübersicht: je Zeile der Name eines Blatts, so wie er im Titel
    // steht und in Moodle heißt -- dort wird er ein Link mit genau diesem
    // Text. Zeichnungen stehen nicht darin; sie gehören zu ihrem Blatt.
    final namen = <String>[];
    for (final tab in tabs) {
      final kopf = [for (final c in tab[0]) c.toLowerCase()];
      if (kopf.isNotEmpty && kopf[0].contains('datei')) {
        befund(
          name,
          'Materialübersicht nennt Dateien -- in Moodle gibt es nur '
          'Aktivitäten; erste Spalte "Blatt" mit dem Namen des Blatts',
        );
      }
      if (kopf.isNotEmpty && kopf[0] == 'blatt') {
        for (final z in tab.skip(1)) {
          if (istTrenner(z) || pyStrip(z[0]).isEmpty) continue;
          if (pruefVerweisAbbGanz.hasMatch(pyStrip(z[0]))) {
            befund(
              name,
              'Materialübersicht: "${textNorm(z[0])}" -- Zeichnungen gehören zu ihrem '
              'Blatt und stehen hier nicht',
            );
            continue;
          }
          final q = pyMatch(pruefZitiertGanz, pyStrip(z[0]));
          if (q != null) {
            // eine weitere Aktivität
            zitiert.add(textNorm(q[1]!));
            continue;
          }
          namen.add(textNorm(z[0]));
        }
      }
    }

    // Checkliste
    final fragen = <String>[];
    for (final tab in tabs) {
      final kopf = tab[0].join(' ').toLowerCase();
      if (kopf.contains('frage') && kopf.contains('ja/nein')) {
        for (final z in tab.skip(1)) {
          if (istTrenner(z) || z.length < 2) continue;
          fragen.add(z[0]);
          final antwort = pyStrip(z[1]).toLowerCase();
          if (antwort != 'ja' && antwort != 'nein') {
            befund(name, 'Checkliste: "${pyKurz(z[0], 50)}" ohne Ja/Nein');
          }
          if (z.length < 3 || pyLen(pyStrip(z[2])) < 8) {
            befund(name, 'Checkliste: "${pyKurz(z[0], 50)}" ohne Begründung');
          }
        }
      }
    }
    final fehlt = [for (final f in _fehlendeFragen(fragen)) '„$f"'].join(', ');
    if (fragen.length < checkliste.length) {
      befund(name, 'Checkliste: ${fragen.length} von ${checkliste.length} Fragen gefunden; es fehlt: $fehlt');
    } else if (fehlt.isNotEmpty) {
      // Enough rows, only worded differently: an existing page stays valid.
      hinweis('Checkliste: anders formuliert als in der Vorlage oder nicht dabei: $fehlt');
    }

    // Phasen genannt?
    if (!_phasen.hasMatch(t)) {
      befund(name, 'Abschnitt „Phasen der vollständigen Handlung" fehlt');
    }

    // Die Handreichung kommt ohne die SchuCu-Tabelle aus: Was dort nur
    // kurz steht, steht hier ausführlich.
    for (final abschnitt in ['Lernumgebung', 'Leistungsfeststellung und -bewertung']) {
      if (!pyRe('^##\\s+${pyEscape(abschnitt)}\\s*\$', multiLine: true).hasMatch(t)) {
        befund(
          name,
          'Abschnitt „$abschnitt" fehlt -- die Handreichung muss ohne '
          'die SchuCu-Tabelle auskommen',
        );
      }
    }

    links(name, t);
    // Auch die Handreichung verweist auf Abbildungen der Blätter; ohne
    // Kennung meint „Abb. n" ihre eigene.
    fuerSich(name, t);
    return (genannt, namen);
  }

  // ---- SchuCu-Tabelle -------------------------------------------------------

  /// Prüft die SchuCu-Seite: Überschrift, nichts als die Tabelle, die
  /// Tabelle selbst. Gibt den Zeitrichtwert in Minuten zurück (oder null).
  int? schucuSeite(List<String> dateien) {
    const name = pruefSchucu;
    if (!dateien.contains(name)) {
      befund(
        name,
        'Seite „SchuCu" fehlt -- die Tabelle aus references/schucu-*.html '
        'steht allein auf einer Textseite dieses Namens, als erster Aktivität',
      );
      return null;
    }
    final t = lies(name);
    final umbruch = t.indexOf('\n');
    final kopf = umbruch < 0 ? t : t.substring(0, umbruch);
    final rumpf = umbruch < 0 ? '' : t.substring(umbruch + 1);
    if (pyStrip(kopf) != '# SchuCu') {
      befund(name, 'Die Seite mit der SchuCu-Tabelle muss „SchuCu" heißen');
    }
    final tabellen = findeAlle(pruefTabelleRe, rumpf);
    final rest = pyStrip(rumpf.replaceAll(pruefTabelleRe, ''));
    if (tabellen.isNotEmpty && rest.isNotEmpty) {
      befund(name, 'Auf der SchuCu-Seite steht mehr als die Tabelle: "${pyKurz(pruefHtmlText(rest), 60)}"');
    }
    return schucu(name, tabellen);
  }

  static final _markdownLink = pyRe(r'\[[^\]]+\]\(');
  static final _platzhalterTag = pyRe(r'<[^>]+>');
  static final _punkte = pyRe(r'\.\.\.|…');
  static const _dezimal = r'([1-9]\d{0,2}(?:\.\d{3})+(?:,\d+)?|\d+(?:[,.]\d+)?)';
  static final _tausender = RegExp(r'^[1-9]\d{0,2}(?:\.\d{3})+(?:,\d+)?$');
  static final _minuten = pyRe('$_dezimal\\s*min');
  static final _stunden = pyRe('$_dezimal\\s*UStd');
  static final _stundenUndMinuten = pyRe('$_dezimal\\s*UStd\\s*\\(\\s*(?:ca\\.\\s*)?$_dezimal\\s*min');

  /// A number with a decimal comma or point; points before groups of three
  /// digits separate thousands („1.080“). Null beyond anything a lesson plan
  /// can hold.
  static double? _wert(String s) {
    final ohneTausender = _tausender.hasMatch(s) ? s.replaceAll('.', '') : s;
    final w = double.tryParse(ohneTausender.replaceAll(',', '.'));
    return w != null && w < 1e9 ? w : null;
  }
  static final _legende = pyRe(r'\b([A-Z]):');
  static final _bereich = pyRe(r'[^\s,;]+');

  /// Prüft die SchuCu-Tabelle gegen die CD-Vorlagen; gibt den
  /// Zeitrichtwert in Minuten zurück (oder null).
  int? schucu(String name, List<String> tabellen) {
    if (tabellen.isEmpty) {
      befund(
        name,
        'SchuCu-Tabelle fehlt (<table class="lernsituation"> '
        'aus references/schucu-*.html)',
      );
      return null;
    }
    if (tabellen.length > 1) {
      befund(name, 'SchuCu-Tabelle steht ${tabellen.length}-mal da');
    }
    final roh = tabellen[0];
    if (roh.contains('**') || _markdownLink.hasMatch(roh)) {
      befund(
        name,
        'Markdown in der SchuCu-Tabelle wird nicht umgesetzt -- '
        '<strong> und <a href> verwenden',
      );
    }

    final (zeilen, absaetze) = pruefLiesTabelle(roh);
    final ger = pruefGeruestVon(zeilen);
    String? art;
    for (final e in vorlagen.entries) {
      if (_listenGleichMit(e.value.$1, ger)) {
        art = e.key;
        break;
      }
    }
    if (art == null) {
      // Die nächste Vorlage suchen, um die erste Abweichung zu nennen.
      int gleich(PruefGeruest g) {
        var n = 0;
        while (n < g.length && n < ger.length && pruefZeileGleich(g[n], ger[n])) {
          n++;
        }
        return n;
      }

      // Wie max() in Python: bei Gleichstand die erste.
      late String naechste;
      late PruefGeruest g;
      var bester = -1;
      for (final e in vorlagen.entries) {
        final n = gleich(e.value.$1);
        if (n > bester) {
          bester = n;
          naechste = e.key;
          g = e.value.$1;
        }
      }
      final i = gleich(g);
      String zeig(List<(String?, String?, String?)> zl) =>
          [for (final x in zl) (x.$3 != null && x.$3!.isNotEmpty) ? x.$3 : x.$1].join(' | ');
      final soll = i < g.length ? zeig(g[i]) : '(Ende)';
      final ist = i < ger.length ? zeig(ger[i]) : '(Ende)';
      befund(
        name,
        'SchuCu-Tabelle weicht von der Vorlage $naechste ab, Zeile ${i + 1}: '
        'erwartet "$soll", steht da "$ist"',
      );
      return null;
    }
    hinweis('SchuCu-Tabelle: Vorlage $art');
    final (_, vorlage, vorlageAbs) = vorlagen[art]!;

    // Kopflink unverändert
    if (!pruefLinksGleich(zeilen[0][0].links, vorlage[0][0].links)) {
      befund(name, 'SchuCu-Kopf: Link "offizielle Erläuterungen" geändert');
    }

    // Absätze unter der Tabelle wie in der Vorlage: dieselbe Zahl und
    // dieselbe Form. Einer ohne Platzhalter (der KI-Hinweis) steht
    // wörtlich da, einer mit Platzhalter wird ausgefüllt (die Legende).
    final ausgefuellt = <String>[];
    if (!pruefListenGleich([for (final (s, _) in absaetze) s], [for (final (s, _) in vorlageAbs) s])) {
      befund(
        name,
        'SchuCu: unter der Tabelle stehen nicht die Absätze der Vorlage '
        '$art -- erwartet ${[for (final (_, v) in vorlageAbs) '"$v"'].join(' + ')}',
      );
    } else {
      for (var i = 0; i < absaetze.length; i++) {
        final ist = absaetze[i].$2, soll = vorlageAbs[i].$2;
        if (soll.contains('<')) {
          ausgefuellt.add(ist);
        } else if (ist != soll) {
          befund(name, 'SchuCu: Absatz unter der Tabelle geändert -- erwartet "$soll"');
        }
      }
    }

    // Datenzellen: gefüllt, ohne Platzhalter der Vorlage
    final werte = <String?, String>{};
    String? titel;
    String ohneDoppelpunkt(String? t) => _rechtsOhne(t ?? 'None', ':');
    for (final z in zeilen) {
      for (final c in z) {
        if (c.klasse == 'lshead' || c.klasse == 'lssubhead') {
          titel = c.text;
        } else if (c.klasse == 'lsdata') {
          werte[titel] = c.text;
          if (pyStrip(c.text.replaceAll(_punkte, '')).isEmpty) {
            befund(name, 'SchuCu-Zeile leer: ${ohneDoppelpunkt(titel)}');
          } else if (_platzhalterTag.hasMatch(c.text)) {
            befund(name, 'SchuCu-Zeile mit Platzhalter der Vorlage: ${ohneDoppelpunkt(titel)}');
          }
        }
      }
    }

    // Zeitrichtwert
    int? richt;
    final w = werte['gepl. Zeitrichtwert:'] ?? '';
    final mm = _minuten.firstMatch(w);
    final us = _stunden.firstMatch(w);
    if (mm != null) {
      richt = _wert(mm[1]!)?.round();
    } else if (us != null) {
      final ustd = _wert(us[1]!);
      if (ustd != null) richt = (ustd * pruefUstd).round();
    }
    final beide = _stundenUndMinuten.firstMatch(w);
    if (beide != null) {
      final ustd = _wert(beide[1]!), minuten = _wert(beide[2]!);
      // Half minutes may be rounded either way.
      if (ustd != null && minuten != null && (ustd * pruefUstd - minuten).abs() >= 1) {
        final soll = '${ustd * pruefUstd}'.replaceFirst(RegExp(r'\.0$'), '').replaceFirst('.', ',');
        befund(name, 'Zeitrichtwert: ${beide[1]} UStd sind $soll min, nicht ${beide[2]} min');
      }
    }
    if (richt == null) {
      befund(name, 'Zeitrichtwert nicht lesbar (erwartet "n UStd" oder "n min")');
    }

    if (art == 'Berufliches Gymnasium') {
      // Lehrplan des Fachs unter „Curricularer Bezug"
      final bezug = zeilen
          .expand((z) => z)
          .firstWhere((c) => c.klasse == 'lssubhead' && c.text == 'Curricularer Bezug:');
      for (final link in bezug.links) {
        final href = link[0], text = link[1]!;
        if (href == null || !href.startsWith('http') || '$href$text'.contains('<') || text.isEmpty) {
          befund(name, 'SchuCu: Link zum Lehrplan des Fachs nicht ausgefüllt');
        }
      }
      if (bezug.links.isEmpty && (bezug.span.isEmpty || bezug.span.contains('<'))) {
        befund(name, 'SchuCu: Lehrplan des Fachs fehlt unter "Curricularer Bezug"');
      }
      // Kompetenzbereiche: nur abgedeckte Buchstaben, jeder in der Legende
      var legende = <String>{};
      final absatz = ausgefuellt.isNotEmpty ? ausgefuellt[0] : null;
      if (absatz == null || absatz.isEmpty || absatz.contains('<')) {
        befund(name, 'SchuCu: Legende der Kompetenzbereiche unter der Tabelle fehlt');
      } else {
        legende = findeGruppe(_legende, absatz).toSet();
      }
      final bereiche = werte['Abgedeckte Kompetenzbereiche'] ?? '';
      if (legende.isNotEmpty && bereiche.isNotEmpty && !bereiche.contains('<')) {
        final falsch = [
          for (final b in findeAlle(_bereich, bereiche))
            if (!legende.contains(b)) b,
        ];
        if (falsch.isNotEmpty) {
          befund(
            name,
            'SchuCu: Kompetenzbereich(e) ${falsch.join(', ')} stehen nicht in der '
            'Legende',
          );
        }
      }
    }
    return richt;
  }

  static bool _listenGleichMit(PruefGeruest a, PruefGeruest b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!pruefZeileGleich(a[i], b[i])) return false;
    }
    return true;
  }

  static String _rechtsOhne(String s, String z) {
    var e = s.length;
    while (e > 0 && s[e - 1] == z) {
      e--;
    }
    return s.substring(0, e);
  }

  // ---- Blätter --------------------------------------------------------------
  static final _aufgabe = pyRe(r'^##\s+Aufgabe\s+(\d+)\s*\(([^)]*)\)', multiLine: true);
  static final _klammerTeiler = pyRe(r'[·•]');
  static final _zeitMin = pyReGanz(r'(\d+)\s*min');
  static final _afb = pyReGanz(r'AFB\s*(I{1,3})');
  static final _zeitGesamt = pyRe(r'Zeit gesamt:\*?\*?\s*(\d+)\s*min');

  /// Prüft ein Arbeitsblatt, eine Hilfe oder Vertiefung; gibt die
  /// Nummern seiner Aufgaben zurück.
  List<int> arbeitsblatt(String name) {
    final t = lies(name);
    titel(name, t);
    fuerSich(name, t);
    final aufgaben = [for (final m in _aufgabe.allMatches(t)) (m[1]!, m[2]!)];
    if (aufgaben.isEmpty) {
      befund(name, 'keine Aufgabe in der Form <h3>Aufgabe n (n min · Sozialform · AFB x)</h3>');
      return [];
    }
    final nummern = [for (final (nr, _) in aufgaben) pruefZahl(nr)];
    if (!pruefListenGleich(nummern, [for (var i = 1; i <= nummern.length; i++) i])) {
      befund(name, 'Aufgaben ${nummern.join(', ')} -- jedes Blatt zählt seine Aufgaben ab 1, ohne Lücke');
    }
    var summe = 0;
    for (final (nr, klammer) in aufgaben) {
      final teile = [for (final x in klammer.split(_klammerTeiler)) pyStrip(x)];
      if (teile.length != 3) {
        befund(name, 'Aufgabe $nr: Klammer braucht drei Teile (Zeit · Sozialform · AFB)');
        continue;
      }
      final [zeit, sozial, afb] = teile;
      final m = pyMatch(_zeitMin, zeit);
      if (m == null) {
        befund(name, 'Aufgabe $nr: Zeit fehlt oder nicht "n min" (${pyRepr(zeit)})');
      } else {
        summe += pruefZahl(m[1]!);
      }
      if (sozial.isEmpty) befund(name, 'Aufgabe $nr: Sozialform fehlt');
      if (pyMatch(_afb, afb) == null) {
        befund(name, 'Aufgabe $nr: AFB fehlt oder nicht I/II/III (${pyRepr(afb)})');
      }
    }
    final m = _zeitGesamt.firstMatch(t);
    if (m == null) {
      befund(name, 'Kopf: "Zeit gesamt: n min" fehlt');
    } else if (pruefZahl(m[1]!) != summe) {
      befund(name, 'Kopf sagt ${m[1]} min, die Aufgaben ergeben $summe');
    }
    platzhalter(name, t);
    links(name, t);
    bilder(name, t);
    return nummern;
  }

  /// [blatt] sind die Aufgabennummern des Blatts.
  void loesung(String name, List<int> blatt) {
    final t = lies(name);
    titel(name, t);
    fuerSich(name, t);
    final n = [for (final x in findeGruppe(pruefAufgabeKopf, t)) pruefZahl(x)];
    if (n.length != blatt.length) {
      befund(name, 'Lösung hat ${n.length} Aufgabenabschnitte, das Blatt ${blatt.length}');
    } else if (!pruefListenGleich(n, blatt)) {
      befund(name, 'Lösung hat die Aufgaben ${n.join(', ')}, das Blatt ${blatt.join(', ')}');
    }
    platzhalter(name, t);
    links(name, t);
    bilder(name, t);
  }

  void infoblatt(String name) {
    final t = lies(name);
    titel(name, t);
    fuerSich(name, t);
    if (_aufgabe.hasMatch(t)) {
      befund(name, 'Informationsblatt enthält Aufgaben — die gehören auf ein Arbeitsblatt');
    }
    platzhalter(name, t);
    links(name, t);
    bilder(name, t);
  }

  // ---- Jedes Blatt steht für sich -------------------------------------------

  /// Der Name beginnt mit der Kennung: Unter diesem Namen steht das
  /// Blatt in der Kursübersicht, und mit ihr verweisen die anderen
  /// Blätter hierher.
  void titel(String name, String t) {
    final (k, loes) = pruefKennung(name);
    final soll = pruefTitelSoll(k!, loes);
    final erste = pyLstrip(t).split('\n').first;
    if (pyMatch(pyRe('#\\s+${pyEscape(soll)}(?::|\\s*\$)'), erste) == null) {
      befund(
        name,
        'Name muss mit „$soll:" beginnen -- mit dieser Kennung verweisen '
        'andere Blätter hierher',
      );
    }
  }

  static final _abbOhneKennung = pyRe(r'\bAbb\.\s*([A-Za-z]?\d+)');

  /// Zählung ab 1 und „Abb. n" ohne Kennung -- was sich an einem Blatt
  /// allein prüfen lässt.
  void fuerSich(String name, String t) {
    final (abschnitte, abb, _) = pruefGliederung(t);
    if (!pruefListenGleich(abschnitte, [for (var i = 1; i <= abschnitte.length; i++) i])) {
      befund(name, 'Abschnitte ${abschnitte.join(', ')} -- jedes Blatt zählt seine Abschnitte ab 1, ohne Lücke');
    }
    if (!pruefListenGleich(abb, [for (var i = 1; i <= abb.length; i++) '$i'])) {
      befund(
        name,
        'Abbildungen ${[for (final a in abb) 'Abb. $a'].join(', ')} -- jedes Blatt zählt ab Abb. 1, fortlaufend, ohne '
        'Präfix',
      );
    }
    final rest = t.replaceAll(pruefAbbUnterschrift, ' ').replaceAll(pruefVerweisAbb, ' ');
    for (final m in _abbOhneKennung.allMatches(rest)) {
      final n = m[1]!;
      if (!abb.contains(n)) {
        befund(
          name,
          '"Abb. $n" ohne Blattkennung, aber dieses Blatt hat keine Abb. $n '
          '-- auf einem anderen Blatt: "Abb. $n auf Infoblatt n"',
        );
      }
    }
  }

  static final _infoblattNennung = pyRe(r'Infoblatt\s+\d+');

  /// Verweise zwischen den Blättern. [texte]: Name in der Prüfform ->
  /// Inhalt, alle Seiten außer der SchuCu-Seite.
  void querverweise(Map<String, String> texte) {
    final verzeichnis = <String, String>{}; // Kennung und „Lösung zu …" -> Datei
    for (final d in texte.keys.toList()..sort()) {
      final (k, loes) = pruefKennung(d);
      if (k != null) {
        final schl = loes ? 'Lösung zu $k' : k;
        if (verzeichnis.containsKey(schl)) {
          befund(d, 'dieselbe Kennung "$schl" wie ${verzeichnis[schl]} -- ein Verweis darauf wäre mehrdeutig');
        }
        verzeichnis[schl] = d;
      }
    }
    final glied = {for (final e in texte.entries) e.key: pruefGliederung(e.value)};
    final gemeldet = <(String, String)>{}; // (Datei, Kennung) schon als fehlend gemeldet

    String? ziel(String roh, String d) {
      final z = verzeichnis[verweisSchluessel(roh)];
      if (z == null) gemeldet.add((d, verweisSchluessel(roh)));
      return z;
    }

    // Verweise auf Abschnitte, Abbildungen und Aufgaben anderer Blätter
    // treffen etwas, das es dort gibt -- nach einer Teilung oder
    // Umnummerierung zeigen sie sonst ins Leere.
    for (final MapEntry(key: d, value: t) in texte.entries) {
      for (final m in pruefVerweisAbschnitt.allMatches(t)) {
        final z = ziel(m[1]!, d);
        if (z == null) {
          befund(d, '"${textNorm(m[0]!)}": dieses Blatt gibt es nicht');
          continue;
        }
        final fehlt = [
          for (final n in pruefNummernListe(m[2]!))
            if (!glied[z]!.$1.contains(n)) n,
        ];
        if (fehlt.isNotEmpty) {
          befund(d, '"${textNorm(m[0]!)}": dort gibt es keinen Abschnitt ${fehlt.join(', ')}');
        }
      }
      for (final m in pruefVerweisAbb.allMatches(t)) {
        final z = ziel(m[2]!, d);
        if (z == null) {
          befund(d, '"${textNorm(m[0]!)}": dieses Blatt gibt es nicht');
          continue;
        }
        final fehlt = [
          for (final n in pruefNummernListe(m[1]!))
            if (!glied[z]!.$2.contains('$n')) n,
        ];
        if (fehlt.isNotEmpty) {
          befund(d, '"${textNorm(m[0]!)}": dort gibt es keine Abb. ${fehlt.join(', ')}');
        }
      }
      for (final m in pruefVerweisAufgabe.allMatches(t)) {
        final (nrn, blatt) = m[1] != null ? (m[1]!, m[2]!) : (m[4]!, m[3]!);
        final z = ziel(blatt, d);
        if (z == null) {
          befund(d, '"${textNorm(m[0]!)}": dieses Blatt gibt es nicht');
          continue;
        }
        final fehlt = [
          for (final n in pruefNummernListe(nrn))
            if (!glied[z]!.$3.contains(n)) n,
        ];
        if (fehlt.isNotEmpty) {
          befund(d, '"${textNorm(m[0]!)}": dort gibt es keine Aufgabe ${fehlt.join(', ')}');
        }
      }
      // Jede Kennung, die irgendwo steht, gibt es -- auch im Ablaufplan
      // und in „hilft die Vertiefung zu Arbeitsblatt 3". In Moodle wird
      // daraus ein Link, und der braucht ein Ziel.
      for (final m in blattZiel.allMatches(t)) {
        final s = verweisSchluessel(m[0]!);
        if (!verzeichnis.containsKey(s) && !gemeldet.contains((d, s))) {
          gemeldet.add((d, s));
          befund(d, '"${textNorm(m[0]!)}": dieses Blatt gibt es nicht');
        }
      }
    }

    // Jedes Infoblatt nennt ein Arbeitsblatt (auch Hilfe oder Vertiefung)
    // unter „Dazu" oder in einer „Lies"-Zeile -- eines, das keines nennt,
    // liest niemand. Verwiesen wird nur in diese Richtung; Rückverweise
    // auf dem Infoblatt stünden doppelt und veralteten still.
    final genannt = <String>{};
    for (final MapEntry(key: d, value: t) in texte.entries) {
      final (k, loes) = pruefKennung(d);
      if (k == null || loes || !k.contains('Arbeitsblatt')) continue;
      final m = pruefDazu.firstMatch(t);
      final zeilen = [?m?[1], ...findeGruppe(pruefLies, t)];
      for (final zeile in zeilen) {
        genannt.addAll(findeAlle(_infoblattNennung, zeile).map(textNorm));
      }
    }
    for (final k in verzeichnis.keys.toList()..sort()) {
      if (k.startsWith('Infoblatt') && !genannt.contains(k)) {
        befund(verzeichnis[k]!, 'kein Arbeitsblatt nennt $k unter "Dazu" oder in einer "Lies"-Zeile');
      }
    }
  }

  // ---- Open statements ------------------------------------------------------

  // Both wordings are valid: pages in courses still carry the older one.
  static final _offeneAngabe = pyRe(r'(?:vom\s+Nutzer|von\s+der\s+Lehrkraft)\s+zu\s+ergänzen');
  static final _ueberschrift = pyRe(r'^#{2,}\s+(.+)$', multiLine: true);

  /// Notes where something is still left for the teacher to fill in. A note,
  /// not a finding: leaving it open is right when nothing was supplied.
  void offeneAngaben(List<String> dateien) {
    for (final d in dateien) {
      if (!d.endsWith('.md')) continue;
      final t = lies(d);
      if (d == pruefSchucu) {
        _offeneZellen(t);
        continue;
      }
      final koepfe = _ueberschrift.allMatches(t).toList();
      for (final m in _offeneAngabe.allMatches(t)) {
        final davor = koepfe.where((k) => k.start <= m.start);
        offen.add((d, davor.isEmpty ? 'am Anfang' : 'unter „${textNorm(davor.last[1]!)}"'));
      }
    }
  }

  void _offeneZellen(String seite) {
    for (final tabelle in findeAlle(pruefTabelleRe, seite)) {
      final (zeilen, _) = pruefLiesTabelle(tabelle);
      var titel = '';
      for (final c in zeilen.expand((z) => z)) {
        if (c.klasse == 'lshead' || c.klasse == 'lssubhead') titel = _rechtsOhne(c.text, ':');
        if (_offeneAngabe.hasMatch('${c.text} ${c.span}')) offen.add((pruefSchucu, 'Zeile „$titel"'));
      }
    }
  }

  // ---- Querschnitt ----------------------------------------------------------
  static const _html = {'ul', '/ul', 'li', '/li', 'br', 'br/', 'br /'};
  static final _spitz = pyRe(r'<([^>\n]+)>');

  void platzhalter(String name, String t) {
    // Alles in spitzen Klammern, was kein erlaubtes HTML-Element ist,
    // ist ein Platzhalter aus der Vorlage -- auch <n> und <du / Sie>.
    for (final m in _spitz.allMatches(t)) {
      final innen = pyStrip(m[1]!);
      if (_html.contains(innen.toLowerCase()) || innen.startsWith('http')) continue;
      befund(name, 'Platzhalter steht noch da: <${pyKurz(innen, 60)}>');
      return;
    }
  }

  static final _mdLink = pyRe(r'\[([^\]]*)\]\((https?://[^)]+)\)');
  static final _protokollrelativ = pyRe(r'\(//[a-z0-9.-]+/');

  void links(String name, String t) {
    for (final m in _mdLink.allMatches(t)) {
      final text = pyStrip(m[1]!), url = m[2]!;
      if (!text.contains(url) && const ['hier', 'link', 'video', 'dokument', 'mehr', ''].contains(text.toLowerCase())) {
        befund(name, 'Link ohne ausgeschriebene Adresse im Text: [$text](${pyKurz(url, 40)})');
      }
    }
    if (_protokollrelativ.hasMatch(t)) {
      befund(name, 'protokollrelative Adresse (//…) — auf Papier unvollständig');
    }
  }

  static final _bildMitAlt = pyRe(r'!\[([^\]]*)\]\(([^)]+)\)');
  static final _xmlns = pyRe(r'xmlns="[^"]+"');

  void bilder(String name, String t) {
    for (final m in _bildMitAlt.allMatches(t)) {
      final alt = pyStrip(m[1]!), datei = pyStrip(m[2]!);
      if (alt.isEmpty) befund(name, 'Bild ohne Beschreibung: $datei');
      final da = ordner[datei];
      final vorhanden = da != null && (da.text != null || File(da.pfad!).existsSync());
      if (!vorhanden) {
        if (bilddateien) befund(name, 'eingebundene Datei fehlt: $datei');
      } else if (datei.toLowerCase().endsWith('.svg')) {
        final svg = lies(datei);
        if (!svg.contains('<title') || !svg.contains('<desc')) {
          befund(datei, 'SVG ohne <title> und <desc>');
        }
        if (svg.contains('<script') || svg.replaceAll(_xmlns, '').contains('http')) {
          befund(datei, 'SVG mit Skript oder externem Verweis');
        }
      }
    }
  }

  // ---- Hauptlauf ------------------------------------------------------------

  /// Schreibt Hinweise und Befunde; [anzeige] übersetzt die Namen der
  /// Prüfform in das, was der Leser kennt: die Aktivität mit ihrem Ordner
  /// im Entwurf oder ihrer cmid in Moodle.
  int ausgabe(String was, [String Function(String)? anzeige]) {
    for (final h in hinweise) {
      aus.writeln('  $h');
    }
    for (final (datei, stelle) in offen) {
      aus.writeln('  offene Angabe: ${anzeige?.call(datei) ?? datei}, $stelle');
    }
    if (befunde.isEmpty) {
      aus.writeln(
        'OK -- $was, Form vollständig. Ob die Lernsituation trägt, '
        'sagt die Checkliste, nicht diese Prüfung.',
      );
      return 0;
    }
    aus.writeln('${befunde.length} Befund(e):');
    for (var (datei, text) in befunde) {
      if (anzeige != null) {
        datei = anzeige(datei);
        text = text.replaceAllMapped(pruefEntwurfImText, (m) => anzeige(m[0]!));
      }
      aus.writeln('  ${pyLinks(datei, 40)} $text');
    }
    return 1;
  }

  static final _ab00 = pyRe(r'AB-00-.*\.md$');
  static final _abDatei = pyRe(r'AB-\d+-.*\.md$');
  static final _ibDatei = pyRe(r'IB-\d+-.*\.md$');
  static final _materialName = pyRe('$pruefZiel|Handlungssituation');

  /// Alle Prüfungen an der Prüfform; [imTextVerboten] sind Namen des
  /// Entwurfs, die in keinem Text stehen dürfen. Gibt die Dateien der
  /// Prüfform zurück, null: nichts zu prüfen.
  List<String>? pruefen([Set<String> imTextVerboten = const {}]) {
    final dateien = ordner.keys.where((d) => !d.startsWith('.')).toList()..sort();
    const hand = pruefHand;
    if (!dateien.contains(hand)) {
      aus.writeln('Keine Lehrerhandreichung -- ohne sie ist nichts zu prüfen.');
      return null;
    }

    final richt = schucuSeite(dateien);
    final (genannt, namen) = handreichung(hand, richt);

    // AB-00 ist die Handlungssituation für sich: keine Aufgaben, keine Lösung.
    final situation = [for (final d in dateien) if (pyMatch(_ab00, d) != null) d];
    final abs = [
      for (final d in dateien)
        if (pyMatch(_abDatei, d) != null && !situation.contains(d) && !d.endsWith('-loesung.md')) d,
    ];
    final ibs = [for (final d in dateien) if (pyMatch(_ibDatei, d) != null) d];
    if (abs.isEmpty) {
      befund('(Lernsituation)', 'kein Arbeitsblatt -- eine Aktivität „Arbeitsblatt 1: …"');
    }
    for (final d in situation) {
      final t = lies(d);
      titel(d, t);
      fuerSich(d, t);
      platzhalter(d, t);
      links(d, t);
      bilder(d, t);
    }
    for (final ab in abs) {
      final n = arbeitsblatt(ab);
      final loes = '${ab.substring(0, ab.length - 3)}-loesung.md';
      if (!dateien.contains(loes)) {
        final (k, _) = pruefKennung(ab);
        befund(ab, 'Lösung fehlt: „${pruefTitelSoll(k!, true)}: …"');
      } else if (n.isNotEmpty) {
        loesung(loes, n);
      }
    }
    for (final ib in ibs) {
      infoblatt(ib);
    }
    querverweise({
      for (final d in dateien)
        if (d.endsWith('.md') && d != pruefSchucu) d: lies(d),
    });

    // Die Materialübersicht nennt jedes Blatt mit seinem Namen, so wie er
    // in Moodle heißt; ein veralteter Name wäre dort ein Link mit falschem
    // Text.
    final titelVon = <String, String>{}; // Kennung -> Titel des Blatts
    for (final d in dateien) {
      final (k, loes) = pruefKennung(d);
      if (k != null && d.endsWith('.md')) {
        final erste = pyLstrip(lies(d)).split('\n').first;
        titelVon[loes ? 'Lösung zu $k' : k] = textNorm(_linksOhne(erste, '#'));
      }
    }
    for (final n in namen) {
      final m = pyMatch(_materialName, n);
      final s = m != null ? verweisSchluessel(m[0]!) : null;
      if (s != null && titelVon[s] == n) {
        genannt.add(s);
      } else {
        befund(
          hand,
          'Materialübersicht: "${pyKurz(n, 60)}" ist nicht der Name eines Blatts -- '
          'dort steht der Titel, wie er in Moodle heisst',
        );
      }
    }

    // Jedes Blatt kommt in der Handreichung vor.
    for (final d in dateien) {
      if (d == hand || d == pruefSchucu || d.endsWith('-loesung.md')) continue;
      final (k, _) = pruefKennung(d);
      if (k != null && !genannt.contains(k)) {
        befund(d, 'steht weder im Ablaufplan noch in der Materialübersicht');
      }
    }
    // Ebenso jede weitere Aktivität, mit ihrem Namen in Anführungszeichen --
    // und was dort in Anführungszeichen steht, gibt es.
    for (final MapEntry(key: n, value: wo) in weitere.entries) {
      if (!zitiert.contains(n)) {
        befund(
          wo,
          'steht weder im Ablaufplan noch in der Materialübersicht -- dort mit ihrem '
          'Namen in Anführungszeichen („$n")',
        );
      }
    }
    for (final n in zitiert.where((n) => !weitere.containsKey(n)).toList()..sort()) {
      befund(
        hand,
        '„$n" in Ablaufplan oder Materialübersicht ist keine Aktivität dieser Lernsituation '
        '-- in Anführungszeichen steht dort nur der Name einer weiteren Aktivität',
      );
    }

    offeneAngaben(dateien);

    // Kein Name aus dem Entwurf im Text: In Moodle gibt es nur Aktivitäten,
    // und ein Blatt heißt dort nach seiner Kennung.
    final muster = [
      for (final n in imTextVerboten.toList()..sort())
        (n, pyRe('(?<![\\w.-])${pyEscape(n)}(?![\\w-])')),
    ];
    for (final d in dateien) {
      if (d.endsWith('.md')) {
        final t = lies(d).replaceAll(pruefBild, ' ');
        for (final (n, m) in muster) {
          if (m.hasMatch(t)) {
            befund(
              d,
              'Name aus dem Entwurf im Text: $n -- in Moodle gibt es ihn nicht; '
              'ein Blatt mit seiner Kennung nennen („Arbeitsblatt 1")',
            );
          }
        }
      }
    }
    return dateien;
  }

  static String _linksOhne(String s, String z) {
    var a = 0;
    while (a < s.length && s[a] == z) {
      a++;
    }
    return s.substring(a);
  }
}
