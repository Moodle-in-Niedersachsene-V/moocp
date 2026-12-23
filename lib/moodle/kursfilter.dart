// Werkzeug kurs_filter: welche Textfilter in einem Kurs an sind -- vor allem,
// ob Moodle dort Formeln setzt (MathJax).
//
// Quelle ist die Seite „Filtereinstellungen" des Kurses (Kurs → Mehr →
// Filter, filter/manage.php?contextid=<Kurskontext>), die eine Lehrkraft mit
// Bearbeitungsrecht sehen darf. Sie nennt keine Personen, nur Filter und
// ihren Zustand. Gelesen wird nur; umschalten tut die Lehrkraft selbst.
//
// Was die Seite zeigt:
//   - nur Filter, die in der Website-Administration nicht deaktiviert sind.
//     Fehlt MathJax, ist er für die ganze Instanz aus; das kann die Lehrkraft
//     nicht ändern.
//   - je Filter eine Tabellenzeile: der Name in der ersten Zelle, dann eine
//     Auswahl, die wie die Kennung heißt (name="mathjaxloader"), mit „An",
//     „Aus" und „Standard (An|Aus)". Der Standard ist der Zustand darüber
//     (Kursbereich bzw. Website); Moodle schreibt ihn in die Beschriftung.
//     Die Beschriftungen sind übersetzt; erkannt wird deshalb am Wert (1 an,
//     -1 aus, 0 geerbt) und beim Erben am Vergleich mit den Texten von „An"
//     und „Aus", nie an einem Wort.
//   - Die Seite enthält ein Formular mit sesskey. Mit seinen Werten würde
//     dieselbe Adresse Filter umschalten; die Positivliste lässt sie deshalb
//     nur als GET mit contextid durch.
//   - Die Kontextnummer des Kurses liefert kein Dienst, den die App schon
//     nutzt; sie steht in M.cfg.contextid der Abschnittsseite.
//
// Dieselbe Seite gibt es für eine Aktivität (contextid = Kontext der
// Aktivität, M.cfg.contextid ihres Bearbeitungsformulars); kurs_filter liest
// sie mit `cmid`, filter_setzen schreibt Kurs und Aktivitäten. Moodle kennt je
// Kontext nur An, Aus und Standard: Filter mit eigenen Einstellungen je Kontext
// (filter/<name>/filterlocalsettings.php) liefert kein Kernfilter; das
// Formular geht mit seinen gelesenen Werten unverändert mit.
//
// Geschrieben wird mit dem Formular der Seite: sesskey, contextid, je Filter
// ein Wert (1 an, -1 aus, 0 Standard) und der Knopf `savechanges`; Moodle
// ändert nur Filter, deren Wert vom gespeicherten abweicht, und leitet auf die
// Seite zurück.

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreibdatensatz.dart';
import 'schreiben.dart';
import 'zeilenvergleich.dart';

/// Kennung des MathJax-Filters (filter/mathjaxloader).
const String mathjax = 'mathjaxloader';

class Textfilter {
  Textfilter(this.kennung, this.name, this.an, {required this.geerbt, this.wert});
  final String kennung;

  /// Der Wert der Auswahl: „1" an, „-1" aus, „0" Standard.
  final String? wert;
  final String name;

  /// null: Zustand nicht erkennbar.
  final bool? an;

  /// true: der Kurs übernimmt den Zustand von darüber („Standard").
  final bool geerbt;

  String get zustand => '${an == null ? 'unbekannt' : an! ? 'an' : 'aus'}${geerbt ? ' (Standard)' : ''}';
}

/// Die Filter einer Seite „Filtereinstellungen", in ihrer Reihenfolge.
List<Textfilter> filterAuswerten(String html) {
  final doc = html_parser.parse(html);
  final bereich = doc.querySelector('#region-main') ?? doc.documentElement!;
  final aus = <Textfilter>[];
  for (final s in bereich.querySelectorAll('form select')) {
    final kennung = s.attributes['name'];
    if (kennung == null || kennung.isEmpty) continue;
    final optionen = {for (final o in s.querySelectorAll('option')) o.attributes['value'] ?? '': _text(o)};
    final gewaehlt = s.querySelectorAll('option').where((o) => o.attributes.containsKey('selected')).firstOrNull ??
        s.querySelector('option');
    final wert = gewaehlt?.attributes['value'];
    bool? an;
    if (wert == '1') {
      an = true;
    } else if (wert == '-1') {
      an = false;
    } else if (wert == '0') {
      // „Standard (An)": der Text in der letzten Klammer ist der von „An"
      // oder „Aus" -- in jeder Sprache.
      final m = RegExp(r'\(([^()]*)\)\s*$').firstMatch(optionen['0'] ?? '');
      final standard = m?.group(1)?.trim();
      if (standard != null && standard == optionen['1']) an = true;
      if (standard != null && standard == optionen['-1']) an = false;
    }
    aus.add(Textfilter(kennung, _name(s) ?? kennung, an, geerbt: wert == '0', wert: wert));
  }
  return aus;
}

String _text(Element e) => e.text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Der Anzeigename steht in der ersten Zelle der Tabellenzeile. Die
/// versteckte Beschriftung der Auswahl taugt nicht: Moodle schreibt dort „0"
/// hinein.
String? _name(Element s) {
  Element? z = s;
  while (z != null && z.localName != 'tr') {
    z = z.parent;
  }
  final zelle = z?.querySelector('td, th');
  return zelle == null || _text(zelle).isEmpty ? null : _text(zelle);
}

/// Was die Filter für Formeln bedeuten -- der Satz, nach dem sich die Skills
/// richten (references/html.md, „Formeln").
String formelBefund(List<Textfilter> filter, {bool aktivitaet = false}) {
  final wo = aktivitaet ? 'in dieser Aktivität' : 'in diesem Kurs';
  final weg = aktivitaet ? 'Aktivität → Mehr → Filter' : 'Kurs → Mehr → Filter';
  final anfang = aktivitaet ? 'Formeln in dieser Aktivität' : 'Formeln';
  final m = filter.where((f) => f.kennung == mathjax).firstOrNull;
  if (m == null) {
    return '$anfang: NEIN. MathJax ist auf dieser Instanz in der Website-Administration abgeschaltet; die '
        'Lehrkraft kann das nicht ändern. Keine LaTeX-Formeln schreiben, als Lücke melden.';
  }
  if (m.an == null) {
    return '$anfang: UNBEKANNT. Der Zustand von MathJax ist auf der Seite nicht zu erkennen. Keine '
        'LaTeX-Formeln schreiben, bevor die Lehrkraft nachgesehen hat ($weg).';
  }
  if (m.an == false) {
    return '$anfang: NEIN, MathJax ist $wo aus. Die Lehrkraft schaltet ihn selbst ein: $weg → „${m.name}" auf '
        '„An", speichern; oder, nach Rückfrage, filter_setzen. Danach kurs_filter erneut aufrufen.';
  }
  return '$anfang: JA, MathJax ist $wo an. LaTeX mit \\( … \\) im Text und \\[ … \\] abgesetzt '
      'wird gesetzt (references/html.md, „Formeln").';
}

const _nurAdmin = 'Ist ein Filter nicht aufgeführt, ist er in der Website-Administration abgeschaltet; '
    'das kann nur ein Administrator ändern.';

/// Eine gelesene Seite „Filtereinstellungen": Kontext, Filter und das Formular.
class Filterseite {
  Filterseite(this.kontext, this.filter, this.felder, this.status);
  final String kontext;
  final List<Textfilter> filter;

  /// Die Felder des Formulars, wie ein Browser sie senden würde (ohne Knopf).
  final Felder felder;
  final int status;
}

String _wertText(Textfilter f) => switch (f.wert) { '1' => 'an', '-1' => 'aus', '0' => 'Standard', _ => 'unbekannt' };

/// Der Zustand für die Antwort: „an", „aus" oder „Standard (an)".
String _zeigen(Textfilter f) => f.wert == '0' ? 'Standard (${f.an == null ? 'unbekannt' : f.an! ? 'an' : 'aus'})' : _wertText(f);

/// Die Nummer des Kontexts: bei einer Aktivität aus ihrem Bearbeitungsformular
/// (M.cfg.contextid), beim Kurs aus der Abschnittsseite -- die Kontextnummer
/// liefert kein Dienst, den die App schon nutzt. Trägt sie in
/// [MoodleZugang.filterKontexte] ein: Nur dorthin darf filter_setzen schreiben.
Future<String> filterKontext(MoodleZugang moodle, int kurs, {int? cmid, KursStruktur? struktur}) async {
  final k = struktur ?? await kursLesen(moodle, kurs);
  if (cmid != null) {
    if (k.nachCmid[cmid] == null) throw MoodleFehler('cmid $cmid gibt es in Kurs $kurs nicht (kurs_uebersicht).');
    final seite = await moodle.lesen('/course/modedit.php?update=$cmid');
    final kontext = Seitenangaben.aus(seite.text).kontext;
    if (kontext == null) {
      throw MoodleFehler('Die Kontextnummer von Aktivität $cmid ist nicht zu lesen (HTTP ${seite.status}). '
          'Darf diese Sitzung die Aktivität bearbeiten?');
    }
    moodle.filterKontexte.add(kontext);
    return kontext;
  }
  if (k.abschnitte.isEmpty) throw MoodleFehler('Kurs $kurs hat keinen Abschnitt.');
  final abschnitt = await moodle.lesen('/course/editsection.php?id=${k.abschnitte.first.id}');
  final kontext = Seitenangaben.aus(abschnitt.text).kontext;
  if (kontext == null) throw MoodleFehler('Die Kontextnummer von Kurs $kurs ist nicht zu lesen.');
  moodle.filterKontexte.add(kontext);
  return kontext;
}

/// Liest die Filtereinstellungen eines Kontexts.
Future<Filterseite> filterSeiteLesen(MoodleZugang moodle, String kontext, String was) async {
  final seite = await moodle.lesen('/filter/manage.php?contextid=$kontext');
  final filter = filterAuswerten(seite.text);
  if (filter.isEmpty) {
    throw MoodleFehler('Die Filtereinstellungen von $was sind nicht lesbar (HTTP ${seite.status}). '
        'Darf diese Sitzung sie sehen (Mehr → Filter; Recht moodle/filter:manage)? Fehlt das Recht, ist das eine '
        'Lücke: die Lehrkraft erledigt es in Moodle oder lässt es, keinen Umweg suchen. $_nurAdmin');
  }
  final doc = html_parser.parse(seite.text);
  final form = (doc.querySelector('#region-main') ?? doc.documentElement!)
      .querySelectorAll('form')
      .where((f) => f.querySelector('select') != null)
      .firstOrNull;
  return Filterseite(kontext, filter, form == null ? const [] : formularFelder(form), seite.status);
}

Future<String> kursFilter(MoodleZugang moodle, int kurs, {int? cmid}) async {
  final k = await kursLesen(moodle, kurs);
  Future<List<Textfilter>> lesen(int? c) async {
    final kontext = await filterKontext(moodle, kurs, cmid: c, struktur: k);
    final was = c == null ? 'Kurs $kurs' : 'Aktivität $c (Kurs $kurs)';
    return (await filterSeiteLesen(moodle, kontext, was)).filter;
  }

  final filter = await lesen(cmid);
  final zeilen = [for (final f in filter) '  ${f.name} [${f.kennung}]: ${f.zustand}'].join('\n');
  if (cmid == null) {
    return 'Textfilter in Kurs $kurs (Filtereinstellungen des Kurses; „Standard" = vom Kursbereich bzw. der '
        'Website übernommen):\n$zeilen\n${formelBefund(filter)}\n$_nurAdmin';
  }
  return 'Textfilter in Aktivität $cmid von Kurs $kurs („Standard" = vom Kurs bzw. der Website übernommen; '
      'gesetzt wird mit filter_setzen):\n$zeilen\n${formelBefund(await lesen(null))}\n'
      '${formelBefund(filter, aktivitaet: true)}\n$_nurAdmin';
}

// ---------------------------------------------------------------------------
// filter_setzen
// ---------------------------------------------------------------------------

/// Ein Wunsch: Filter [filter] im Kontext des Kurses ([cmid] null) oder der
/// Aktivität [cmid] auf [zustand] (an, aus, standard).
class FilterWunsch {
  FilterWunsch({this.cmid, this.name, required this.filter, required this.zustand});
  final int? cmid;
  final String? name;
  final String filter;
  final String zustand;

  String get wert => switch (zustand) { 'an' => '1', 'aus' => '-1', _ => '0' };
}

/// Ein Kontext (Kurs oder Aktivität) mit seiner gelesenen Seite und den Wünschen dafür.
class _FilterZiel {
  _FilterZiel(this.cmid, this.was, this.seite, this.wuensche);
  final int? cmid;
  final String was;
  final Filterseite seite;
  final List<FilterWunsch> wuensche;

  String get kurz => cmid == null ? 'Kurs' : 'cmid $cmid';

  /// Die Wünsche, die etwas ändern.
  late final List<(FilterWunsch, Textfilter)> aenderungen = [
    for (final w in wuensche)
      if (seite.filter.firstWhere((f) => f.kennung == w.filter).wert != w.wert)
        (w, seite.filter.firstWhere((f) => f.kennung == w.filter)),
  ];

  Map<String, String> stand({bool geplant = false}) => {
        'kontext ${seite.kontext}': [
          for (final f in seite.filter)
            '${f.kennung}=${(geplant ? wuensche.where((w) => w.filter == f.kennung).firstOrNull?.wert : null) ?? f.wert}',
        ].join('\n'),
      };
}

/// Liest einen Kontext und prüft vorab alles, was sich vor dem Schreiben prüfen lässt: die Aktivität gehört zum
/// Kurs, ihr Name stimmt, jeder Filter wird dort angeboten.
Future<_FilterZiel> _filterZiel(
    MoodleZugang moodle, int kurs, KursStruktur k, int? cmid, List<FilterWunsch> wuensche) async {
  final String was;
  if (cmid == null) {
    was = await kursBezeichnung(moodle, kurs);
  } else {
    final c = k.nachCmid[cmid];
    if (c == null) throw MoodleFehler('cmid $cmid gibt es in Kurs $kurs nicht (kurs_uebersicht).');
    for (final w in wuensche) {
      final genannt = w.name;
      if (genannt == null || genannt.trim().isEmpty) {
        throw MoodleFehler('Zu cmid $cmid fehlt der Name der Aktivität, wie er in Moodle steht (kurs_uebersicht).');
      }
      nameBestaetigen(genannt, c.name, 'cmid $cmid');
    }
    was = '${typName(c.modul)} „${c.name}"';
  }
  final kontext = await filterKontext(moodle, kurs, cmid: cmid, struktur: k);
  final seite = await filterSeiteLesen(moodle, kontext, cmid == null ? 'Kurs $kurs' : 'cmid $cmid');
  for (final w in wuensche) {
    if (!seite.filter.any((f) => f.kennung == w.filter)) {
      throw MoodleFehler('Der Filter „${w.filter}" wird in $was nicht angeboten. Angeboten: '
          '${seite.filter.map((f) => f.kennung).join(', ')}. $_nurAdmin Nichts geändert.');
    }
  }
  return _FilterZiel(cmid, was, seite, wuensche);
}

/// Setzt Textfilter im Kurs und in Aktivitäten (an, aus, Standard), mit einer Freigabe für den ganzen Aufruf. Danach
/// je Kontext ein eigener Schreibvorgang: Ein abgelehnter oder abweichender Kontext wird gemeldet, die übrigen
/// laufen weiter; nur nach unklarem Ausgang hält die App an.
Future<String> filterSetzen(MoodleZugang moodle, Freigaben freigaben,
    {required int kurs, required List<FilterWunsch> wuensche}) async {
  if (wuensche.isEmpty) throw MoodleFehler('Keine Einträge angegeben.');
  final doppelt = <String>{};
  for (final w in wuensche) {
    if (!const {'an', 'aus', 'standard'}.contains(w.zustand)) {
      throw MoodleFehler('zustand muss an, aus oder standard heißen (nicht „${w.zustand}").');
    }
    if (!doppelt.add('${w.cmid}|${w.filter}')) {
      throw MoodleFehler('Der Filter „${w.filter}" steht für ${w.cmid == null ? 'den Kurs' : 'cmid ${w.cmid}'} mehrfach.');
    }
  }
  final k = await kursLesen(moodle, kurs);
  List<FilterWunsch> fuer(int? cmid) => [for (final w in wuensche) if (w.cmid == cmid) w];
  final ziele = [
    for (final cmid in {for (final w in wuensche) w.cmid}) await _filterZiel(moodle, kurs, k, cmid, fuer(cmid)),
  ];
  final zuAendern = <_FilterZiel>[];
  final gesperrt = <String>[];
  for (final z in ziele) {
    if (z.aenderungen.isEmpty) continue;
    final datensatz = Schreibdatensatz(moodle, Formularziel.filter(kurs, z.cmid));
    if (datensatz.offen) {
      gesperrt.add('${z.was}: ${datensatz.hinweis}');
    } else {
      zuAendern.add(z);
    }
  }
  if (zuAendern.isEmpty) {
    if (gesperrt.isNotEmpty) return gesperrt.join('\n');
    return 'Nichts geändert: Alle genannten Filter stehen schon so (${[
      for (final w in wuensche) '${w.cmid == null ? 'Kurs' : 'cmid ${w.cmid}'} ${w.filter}: ${w.zustand}'
    ].join(', ')}).';
  }

  final kursName = await kursBezeichnung(moodle, kurs);
  final ja = await freigaben.anfragen(FreigabeAnfrage(
    testziel: Testziel(kurse: [kurs]),
    titel: 'Textfilter ändern?',
    punkte: [
      for (final z in zuAendern)
        '${z.was}${z.cmid == null ? '' : ' in $kursName'}: '
            '${[for (final (w, f) in z.aenderungen) '${f.name} ${_wertText(f)} → ${w.zustand}'].join('; ')}',
      'Wirkt für alle, die ${zuAendern.any((z) => z.cmid == null) ? 'den Kurs' : 'die Aktivität'} sehen '
          '(auch Lernende); jederzeit umkehrbar, es wird nichts gelöscht.',
    ],
    vergleich: [
      for (final z in zuAendern)
        for (final (w, f) in z.aenderungen) ...[
          Zeile(ZeilenArt.weg, '${z.kurz} · ${f.name}: ${_zeigen(f)}'),
          Zeile(ZeilenArt.neu, '${z.kurz} · ${f.name}: ${w.zustand}'),
        ],
    ],
    knopf: 'Filter setzen',
    ohneEntscheidung: 'wird nichts geändert',
    ab: await fuellenAb(moodle, kurs, [for (final z in zuAendern) z.cmid]),
  ));
  if (!ja) return nichtAusgefuehrt;

  final berichte = <String>[...gesperrt];
  var angehalten = false;
  var verifiziert = 0;
  for (final z in zuAendern) {
    if (angehalten) {
      berichte.add('${z.was}: nicht versucht.');
      continue;
    }
    try {
      final ergebnis = await schreibvorgangNachFreigabe<_FilterZiel>(
        moodle,
        _filterAuftrag(moodle, kurs, k, z),
        freigegeben: z.stand(),
      );
      berichte.add('${z.was}: ${ergebnis.text}');
      if (ergebnis.verified) verifiziert++;
      angehalten = ergebnis.sperrhinweis != null;
    } on MoodleFehler catch (x) {
      // Anmeldung weg oder Schutzdienst: Ist noch nichts geschrieben, gehört der typisierte Fehler dem Aufrufer.
      final weiter = fehlerfolge(x) == Fehlerfolge.weiterreichen;
      if (weiter && verifiziert == 0 && berichte.length == gesperrt.length) rethrow;
      berichte.add('${z.was}: ${x.meldung}');
      angehalten = weiter;
    }
  }
  return [
    ...berichte,
    if (zuAendern.length > 1) 'Gesamt: $verifiziert von ${zuAendern.length} Kontexten verified.',
    'Welcher Zustand danach wirkt, zeigt kurs_filter (mit cmid für eine Aktivität).',
  ].join('\n');
}

Schreibauftrag<_FilterZiel> _filterAuftrag(MoodleZugang moodle, int kurs, KursStruktur k, _FilterZiel geplant) =>
    Schreibauftrag<_FilterZiel>(
      ziel: Formularziel.filter(kurs, geplant.cmid),
      name: const OhneNamenspruefung('_filterZiel prüft den Namen bei jedem Lesen.'),
      lesen: () async => _filterZiel(moodle, kurs, await kursLesen(moodle, kurs), geplant.cmid, geplant.wuensche),
      stand: (z) => z.stand(),
      zielstand: (z) => z.stand(geplant: true),
      anfrage: (_) => throw StateError('Gemeinsame Freigabe bereits erteilt.'),
      aktionen: (z) => [
        Schreibaktion('Textfilter in ${z.was} setzen', () async {
          // Frisch lesen: sesskey und aktuelle Werte der übrigen Filter.
          final f = await filterSeiteLesen(moodle, z.seite.kontext, z.was);
          final felder = [...f.felder];
          for (final (w, _) in z.aenderungen) {
            setze(felder, w.filter, w.wert);
          }
          felder.add(const MapEntry('savechanges', '1'));
          return () async {
            final a = await moodle.senden('/filter/manage.php', felder);
            if (moodle.umleitungsziel(a) != null) return;
            // Ab HTTP 500 kann das Speichern noch laufen: Ausgang unklar (E37).
            final meldung = formularAbgelehnt(a.status, const []);
            throw a.status >= 500 ? MoodleFehler(meldung) : FormularAbgelehnt(meldung);
          };
        }),
      ],
      pruefen: (z) async {
        final jetzt = await filterSeiteLesen(moodle, z.seite.kontext, z.was);
        final abweichungen = <String>[];
        for (final w in z.wuensche) {
          final f = jetzt.filter.where((f) => f.kennung == w.filter).firstOrNull;
          if (f == null) {
            abweichungen.add('„${w.filter}" wird nach dem Speichern nicht mehr angeboten');
          } else if (f.wert != w.wert) {
            abweichungen.add('„${f.name}" steht auf ${_wertText(f)}, gewünscht ${w.zustand}');
          }
        }
        return Rueckprobe(abweichungen: abweichungen);
      },
      meldung: (z, wieGeplant) => '${wieGeplant ? 'Gesetzt' : 'NICHT wie gewünscht gesetzt'}: '
          '${[for (final (w, f) in z.aenderungen) '${f.name} → ${w.zustand}'].join(', ')}.',
    );
