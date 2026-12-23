// Befragung (mod_questionnaire): die Werkzeuge befragung_lesen und
// befragung_aendern. Nur die FRAGEN -- Antworten, Antwortende, Auswertungen
// und auch ihre Zahl liest die App nie (A1, Sperrliste): Von der Aktivität ist
// nur questions.php offen.
//
// Gemessen auf der Testinstanz (mod_questionnaire 5.3.3, Moodle 5.1,
// 23.12.2026) und am Quelltext:
// - Die Fragenübersicht ist `questions.php?id=<cmid>`; die Art einer Frage
//   steht nur in ihrem Bearbeitungsformular (typeid).
// - Ob es Antworten gibt, zeigt die Löschbestätigung einer Frage
//   (action=confirmdelquestion, ein GET ohne Wirkung): Sie hat dann im Kasten
//   `.warning.centerpara` einen zweiten Absatz. Die Zahl darin liest die App
//   nur als „es gibt welche" und gibt sie nie weiter. Nur bei anonymen
//   Befragungen sperrt zusätzlich das Einstellungsformular den Antworttyp
//   (cannotchangerespondenttype).
// - Ein Speichern ohne die Bedingungsfelder löscht die Bedingung; das
//   Formular einer bedingten Frage wählt sie nicht einmal vor. Bedingte Fragen
//   werden darum nicht geändert.
import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'board.dart' show dienstSchreiben;
import 'elemente.dart';
import 'formeln.dart';
import 'formular.dart';
import 'formular_lesen.dart' show Formularziel;
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';

const _pfad = '/mod/questionnaire/questions.php';
const _seitenumbruch = 99;

typedef _Art = ({int typ, Map<String, String> zahlen, bool optionen});

/// Die Fragetypen, die die App anlegt und ändert, mit den Feldern ihrer Zahlen.
/// Andere (Schieberegler, Datei) sind nicht gemessen.
const Map<String, _Art> _arten = {
  'ja_nein': (typ: 1, zahlen: {}, optionen: false),
  'text': (typ: 2, zahlen: {'breite': 'length', 'max_zeichen': 'precise'}, optionen: false),
  'absatz': (typ: 3, zahlen: {'zeilen': 'length'}, optionen: false),
  'auswahl_eine': (typ: 4, zahlen: {}, optionen: true),
  'auswahl_mehrere': (typ: 5, zahlen: {'mindestens': 'length', 'hoechstens': 'precise'}, optionen: true),
  'dropdown': (typ: 6, zahlen: {}, optionen: true),
  'skala': (typ: 8, zahlen: {'stufen': 'length'}, optionen: true),
  'datum': (typ: 9, zahlen: {}, optionen: false),
  'zahl': (typ: 10, zahlen: {'stellen': 'length', 'nachkommastellen': 'precise'}, optionen: false),
  'zwischentext': (typ: 100, zahlen: {}, optionen: false),
  'seitenumbruch': (typ: _seitenumbruch, zahlen: {}, optionen: false),
};

String? _artName(int typ) => _arten.entries.where((e) => e.value.typ == typ).firstOrNull?.key;

/// Eine Frage, wie sie jetzt in Moodle steht. [werte] mit denselben Schlüsseln
/// wie die Parameter eines Auftrags.
class _Frage {
  _Frage(this.id, this.typ, this.bedingung, this.werte);
  final int id;
  final int typ;

  /// Text der Abhängigkeit in der Übersicht, oder null.
  final String? bedingung;
  final Map<String, Object?> werte;

  bool get seitenumbruch => typ == _seitenumbruch;
  String get art => _artName(typ) ?? 'nicht unterstützt (Typ $typ)';
  String get text => '${werte['text'] ?? ''}';
  String get name => seitenumbruch ? 'Seitenumbruch' : '„${_kurz(text)}"';
}

typedef _Stand = ({Formular einstellungen, List<_Frage> fragen, Map<int, List<String>> abhaengige});

String _klar(String html) => nameNormal(html_parser.parseFragment(html).text ?? '');
String _kurz(String html) {
  final t = _klar(html);
  return t.length <= 80 ? t : '${t.substring(0, 80)} …';
}

final _entwurf = RegExp(r'''https?://[^"'\s]*?/draftfile\.php/\d+/user/draft/\d+/''');

/// Entwurfsadressen wechseln bei jedem Abruf; so bleibt der Text vergleichbar.
String _ohneEntwurf(String html) => html.replaceAll(_entwurf, '@@PLUGINFILE@@/').trim();

/// Der Text, wie er sich vergleichen lässt (Moodle darf Umbrüche ändern).
String _textStand(Object? html) =>
    vergleichbaresHtml(_ohneEntwurf('${html ?? ''}')).replaceAll(RegExp(r'\s+'), ' ').trim();

List<String> _zeilen(String? s) => [
      for (final z in const LineSplitter().convert(s ?? ''))
        if (z.trim().isNotEmpty) z.trim()
    ];

Future<dom.Document> _seite(MoodleZugang moodle, String adresse) async {
  final r = await moodle.lesen(adresse);
  if (r.status != 200) {
    throw MoodleFehler('Moodle liefert für die Befragung HTTP ${r.status}. $kontoHinweis');
  }
  return html_parser.parse(r.text);
}

/// Das Bearbeitungsformular einer Frage (oder einer neuen eines Typs).
Future<dom.Element> _formular(MoodleZugang moodle, int cmid, String frage) async {
  final doc = await _seite(moodle, '$_pfad?id=$cmid&action=question&$frage');
  final form = doc.querySelectorAll('form.mform').where((f) => f.querySelector('input[name="qid"]') != null).firstOrNull;
  if (form == null) throw MoodleFehler('Moodle zeigt kein Bearbeitungsformular für die Frage.');
  return form;
}

Map<String, String> _felder(dom.Element form) =>
    {for (final e in formularFelder(form)) e.key: e.value};

Map<String, Object?> _werte(int typ, Map<String, String> f) {
  final art = _arten[_artName(typ)];
  return {
    'text': _ohneEntwurf(f['content[text]'] ?? ''),
    'kurzname': f['name'] ?? '',
    if (f.containsKey('required')) 'pflicht': f['required'] == 'y',
    if (art != null) ...{
      for (final z in art.zahlen.entries) z.key: int.tryParse(f[z.value] ?? '') ?? f[z.value],
      if (art.optionen) 'optionen': _zeilen(f['allchoices']),
      if (typ == 8) 'beschriftungen': [for (final z in _zeilen(f['allnameddegrees'])) z.replaceFirst(RegExp(r'^\d+='), '')],
    },
  };
}

/// Die Fragen in ihrer Reihenfolge, ohne den Löschbereich.
Future<List<_Frage>> _fragen(MoodleZugang moodle, int cmid) async {
  final doc = await _seite(moodle, '$_pfad?id=$cmid');
  final uebersicht = doc.querySelector('.mod_questionnaire_question_manager');
  // Ohne die Übersicht läse sich eine andere Seite als leere Befragung.
  if (uebersicht == null) {
    throw MoodleFehler('cmid $cmid zeigt keine Fragenübersicht. Ist es eine Befragung, und darf das Konto sie bearbeiten?');
  }
  final aus = <_Frage>[];
  for (final li in uebersicht.querySelectorAll('ul[data-region="question-list"] li[data-question-id]')) {
    final id = int.tryParse(li.attributes['data-question-id'] ?? '');
    if (id == null) throw MoodleFehler('Die Fragenübersicht ließ sich nicht vollständig lesen.');
    if (li.classes.contains('qn-pagebreak-row')) {
      aus.add(_Frage(id, _seitenumbruch, null, const {}));
      continue;
    }
    final bedingt = li.classes.contains('qn-indent') || li.querySelector('.qn-dependency') != null;
    final form = await _formular(moodle, cmid, 'qid=$id');
    final felder = _felder(form);
    final typ = int.tryParse(felder['typeid'] ?? '');
    if (typ == null || felder['qid'] != '$id') {
      throw MoodleFehler('Das Formular der Frage $id passt nicht zur Frage; nichts geändert.');
    }
    final bedingung = bedingt ? nameNormal(li.querySelector('.qn-dependency')?.text ?? 'vorhanden') : null;
    aus.add(_Frage(id, typ, bedingung, _werte(typ, felder)));
  }
  return aus;
}

const _unsicher = 'Ob es zu dieser Befragung schon Antworten gibt, ließ sich nicht sicher feststellen. '
    'Nichts geändert.';
const _hatAntworten = 'Abgebrochen, nichts geändert: Zu dieser Befragung gibt es schon Antworten. Dann ändert, '
    'ordnet und löscht moocp keine Fragen, damit keine Antwort verloren geht (A1: gelesen werden sie nicht). '
    'Neue Fragen lassen sich anlegen; für eine geänderte Befragung die Aktivität duplizieren.';

/// Bricht ab, wenn es Antworten gibt oder sich das nicht feststellen lässt, und
/// gibt zurück, welche Fragen an anderen hängen (Frage → Nennung der Bedingten).
Future<Map<int, List<String>>> _ohneAntworten(
    MoodleZugang moodle, int cmid, Formular einstellungen, List<_Frage> fragen) async {
  final gesperrt = wertIn(einstellungen.felder, 'cannotchangerespondenttype');
  if (gesperrt == '1') throw MoodleFehler(_hatAntworten);
  if (gesperrt == null) throw MoodleFehler(_unsicher);
  final abhaengige = <int, List<String>>{};
  for (final f in fragen) {
    if (f.seitenumbruch) continue;
    final doc = await _seite(moodle, '$_pfad?id=$cmid&action=confirmdelquestion&qid=${f.id}');
    final kasten = doc.querySelectorAll('.warning.centerpara');
    final ja = doc.querySelector('input[name="delq"][value="${f.id}"]');
    final absaetze = kasten.length == 1 ? kasten.single.querySelectorAll('p').length : 0;
    if (ja == null || absaetze == 0) throw MoodleFehler(_unsicher);
    if (absaetze > 1) throw MoodleFehler(_hatAntworten);
    if (doc.querySelectorAll('.warning').length > 1) {
      final container = doc.querySelectorAll('.qn-container').skip(1);
      abhaengige[f.id] = [
        for (final c in container) nameNormal(c.children.firstOrNull?.text ?? c.text)
      ];
    }
  }
  return abhaengige;
}

Future<Formular> _einstellungen(MoodleZugang moodle, int cmid) async {
  final f = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
  if (f.modul != 'questionnaire') {
    throw MoodleFehler('cmid $cmid ist keine Befragung. Nichts geändert.');
  }
  return f;
}

String _zeile(int stelle, _Frage f) {
  if (f.seitenumbruch) return '$stelle. [id ${f.id}] seitenumbruch';
  final w = f.werte;
  return [
    '$stelle. [id ${f.id}] ${f.art}'
        '${w['pflicht'] == true ? ', Pflicht' : ''}'
        '${'${w['kurzname']}'.isEmpty ? '' : ', kurzname ${w['kurzname']}'}',
    '   text: ${f.text}',
    for (final e in w.entries)
      if (!const {'text', 'kurzname', 'pflicht'}.contains(e.key) && !(e.value is List && (e.value as List).isEmpty))
        '   ${e.key}: ${e.value is List ? (e.value as List).join(' | ') : e.value}',
    if (f.bedingung != null) '   bedingung (nicht änderbar): ${f.bedingung}',
  ].join('\n');
}

String _liste(List<_Frage> l) =>
    l.isEmpty ? '  (noch keine Fragen)' : [for (final (i, f) in l.indexed) _zeile(i + 1, f)].join('\n');

Future<String> befragungLesen(MoodleZugang moodle, int cmid) async {
  final einstellungen = await _einstellungen(moodle, cmid);
  final fragen = await _fragen(moodle, cmid);
  return 'Befragung „${einstellungen.name}" (cmid $cmid): ${fragen.length} Einträge\n${_liste(fragen)}\n'
      'Nur die Fragen; Antworten liest die App nie.';
}

// ---- Auftrag ---------------------------------------------------------------

const _allgemein = {'art', 'frage', 'typ', 'text', 'pflicht', 'kurzname'};

/// Prüft eine Aktion gegen den Typ und gibt die Werte zurück, die sie setzt.
Map<String, Object?> _setzt(String art, _Art t, Map<String, Object?> a, {required bool neu}) {
  final erlaubt = {
    'art',
    if (neu) 'typ' else 'frage',
    if (t.typ != _seitenumbruch) ...['text', 'kurzname'],
    if (t.typ != _seitenumbruch && t.typ != 100) 'pflicht',
    ...t.zahlen.keys,
    if (t.optionen) 'optionen',
    if (t.typ == 8) 'beschriftungen',
  };
  final fremd = a.keys.where((k) => !erlaubt.contains(k)).toList();
  if (fremd.isNotEmpty) {
    throw MoodleFehler('$art: ${fremd.join(', ')} gibt es hier nicht. Möglich: ${erlaubt.join(', ')}.');
  }
  final aus = <String, Object?>{};
  for (final k in a.keys) {
    if (_allgemein.contains(k) && !const {'text', 'pflicht', 'kurzname'}.contains(k)) continue;
    final w = a[k];
    switch (k) {
      case 'pflicht':
        if (w is! bool) throw MoodleFehler('$art: pflicht ist true oder false.');
        aus[k] = w;
      case 'text':
        final s = '$w'.trim();
        if (s.isEmpty) throw MoodleFehler('$art: text darf nicht leer sein.');
        aus[k] = s.startsWith('<') ? s : '<p>${const HtmlEscape(HtmlEscapeMode.element).convert(s)}</p>';
      case 'kurzname':
        final s = '$w'.trim();
        if (s.length > 30) throw MoodleFehler('$art: kurzname hat höchstens 30 Zeichen.');
        aus[k] = s;
      case 'optionen' || 'beschriftungen':
        final l = w is List ? [for (final x in w) '$x'.trim()] : null;
        if (l == null || l.isEmpty || l.any((x) => x.isEmpty || x.contains('\n'))) {
          throw MoodleFehler('$art: $k ist eine Liste nicht leerer Texte ohne Zeilenumbruch.');
        }
        if (k == 'optionen' && t.typ == 8 && l.any((x) => RegExp(r'^\d{1,3}=').hasMatch(x))) {
          throw MoodleFehler('$art: Bei einer Skala beginnt eine Zeile nicht mit „Zahl="; dafür gibt es beschriftungen.');
        }
        aus[k] = l;
      default:
        final n = w is int ? w : int.tryParse('$w');
        if (n == null || n < 0) throw MoodleFehler('$art: $k ist eine ganze Zahl ab 0.');
        aus[k] = n;
    }
  }
  if (aus['beschriftungen'] case final List b) {
    if (aus['stufen'] case final s? when s != b.length) {
      throw MoodleFehler('$art: stufen und die Zahl der beschriftungen widersprechen sich.');
    }
    aus['stufen'] = b.length;
  }
  if (t.typ == 8 && aus['stufen'] != null && (aus['stufen'] as int) < 2) {
    throw MoodleFehler('$art: Eine Skala braucht mindestens 2 Stufen.');
  }
  if (aus['zeilen'] case final int z when z < 5 || z > 40 || z % 5 != 0) {
    throw MoodleFehler('$art: zeilen ist 5, 10, 15 … 40.');
  }
  return aus;
}

/// Eine geprüfte Aktion mit dem Stand, den sie erwartet.
typedef _Schritt = ({String art, _Frage? frage, _Art? typ, Map<String, Object?> werte, List<int> reihenfolge});

List<_Schritt> _planen(List<_Frage> fragen, List<Map<String, Object?>> aktionen,
    [Map<int, List<String>> abhaengige = const {}]) {
  final aus = <_Schritt>[];
  final weg = <int>{};
  _Frage finde(Object? id) {
    final f = fragen.where((x) => '${x.id}' == '$id').firstOrNull;
    if (f == null || weg.contains(f.id)) throw MoodleFehler('Die Frage $id gibt es nicht (befragung_lesen).');
    return f;
  }

  for (final a in aktionen) {
    final art = '${a['art']}';
    switch (art) {
      case 'frage_neu':
        final t = _arten['${a['typ']}'];
        if (t == null) throw MoodleFehler('typ „${a['typ']}" unterstützt die App nicht. Möglich: ${_arten.keys.join(', ')}.');
        final werte = _setzt(art, t, a, neu: true);
        if (t.typ == _seitenumbruch) {
          final letzte = aus.where((s) => s.art == 'frage_neu').lastOrNull?.typ?.typ ?? fragen.lastOrNull?.typ;
          if (letzte == null || letzte == _seitenumbruch) {
            throw MoodleFehler('Ein Seitenumbruch steht nur hinter einer Frage.');
          }
        } else if (werte['text'] == null) {
          throw MoodleFehler('frage_neu braucht text.');
        }
        if (t.optionen && werte['optionen'] == null) throw MoodleFehler('frage_neu (${a['typ']}) braucht optionen.');
        if (t.typ == 8 && werte['stufen'] == null) throw MoodleFehler('frage_neu (skala) braucht stufen oder beschriftungen.');
        aus.add((art: art, frage: null, typ: t, werte: werte, reihenfolge: const []));
      case 'frage_aendern':
        final f = finde(a['frage']);
        final t = _arten[_artName(f.typ)];
        if (t == null || f.seitenumbruch) throw MoodleFehler('${f.art} lässt sich nicht ändern.');
        if (f.bedingung != null) {
          throw MoodleFehler('Frage ${f.id} hat eine Bedingung (${f.bedingung}). Beim Speichern ginge sie verloren; '
              'diese Frage ändert die Lehrkraft in Moodle.');
        }
        final werte = _setzt(art, t, a, neu: false);
        if (werte.isEmpty) throw MoodleFehler('frage_aendern nennt nichts, was sich ändern soll.');
        // Moodle schreibt Optionen nach ihrer Stelle um; die Bedingungen zeigten
        // dann still auf andere.
        if (werte.containsKey('optionen') && abhaengige[f.id] != null) {
          throw MoodleFehler('Von Frage ${f.id} hängen andere ab (${abhaengige[f.id]!.join(', ')}). Ihre Optionen '
              'ändert die Lehrkraft in Moodle.');
        }
        aus.add((art: art, frage: f, typ: t, werte: werte, reihenfolge: const []));
      case 'loeschen':
        final f = finde(a['frage']);
        weg.add(f.id);
        aus.add((art: art, frage: f, typ: null, werte: const {}, reihenfolge: const []));
      case 'ordnen':
        if (aktionen.length != 1) throw MoodleFehler('ordnen steht allein in einem Aufruf.');
        final r = a['reihenfolge'];
        final ids = r is List ? [for (final x in r) int.tryParse('$x') ?? -1] : <int>[];
        final da = [for (final f in fragen) f.id];
        if (ids.length != da.length || ids.toSet().length != da.length || !ids.toSet().containsAll(da)) {
          throw MoodleFehler('reihenfolge nennt jede id genau einmal: ${da.join(', ')}.');
        }
        if (fragen.any((f) => f.id == ids.first && f.seitenumbruch)) {
          throw MoodleFehler('Die Befragung kann nicht mit einem Seitenumbruch beginnen.');
        }
        aus.add((art: art, frage: null, typ: null, werte: const {}, reihenfolge: ids));
      default:
        throw MoodleFehler('art „$art" gibt es nicht. Möglich: frage_neu, frage_aendern, loeschen, ordnen.');
    }
  }
  return aus;
}

/// Prüft die Fragen eines Entwurfs (befragung.json) wie einen Auftrag aus
/// lauter frage_neu (lernsituation_pruefen).
void befragungEntwurfPruefen(List<Map<String, Object?>> fragen) =>
    _planen(const [], [for (final f in fragen) {...f, 'art': 'frage_neu'}]);

/// Code im Text weist die App ab (A8), auch wenn Moodle ihn annähme.
void _textPruefen(String neu, String alt) {
  final bisher = skriptstellen(alt).toSet();
  if (skriptstellen(neu).any((s) => !bisher.contains(s))) {
    throw MoodleFehler('Der Fragentext enthält Code; den nimmt die App hier nicht an. Nichts geändert.');
  }
  formelnPruefen({'text': neu});
}

String _punkt(_Schritt s, List<_Frage> fragen, Map<int, List<String>> abhaengige) {
  switch (s.art) {
    case 'frage_neu':
      if (s.typ!.typ == _seitenumbruch) return 'Neuer Seitenumbruch am Ende';
      return 'Neue Frage (${_artName(s.typ!.typ)}${s.werte['pflicht'] == true ? ', Pflicht' : ''}): '
          '„${_kurz('${s.werte['text']}')}"';
    case 'frage_aendern':
      final teile = [
        for (final e in s.werte.entries)
          e.key == 'text' ? 'wird „${_kurz('${e.value}')}"' : '${e.key}: ${e.value}',
      ];
      return 'Frage ${s.frage!.name} ändern: ${teile.join(', ')}';
    case 'loeschen':
      final b = abhaengige[s.frage!.id];
      return '${s.frage!.seitenumbruch ? 'Seitenumbruch' : 'Frage ${s.frage!.name}'} löschen'
          '${s.frage!.seitenumbruch ? '' : ' (in den Löschbereich der Befragung)'}'
          '${b == null ? '' : '; dabei verlieren diese Fragen ihre Bedingung: ${b.join(', ')}'}';
    default:
      final namen = [for (final id in s.reihenfolge) fragen.firstWhere((f) => f.id == id).name];
      return 'Neue Reihenfolge: ${namen.join(', ')}';
  }
}

void _setzeFelder(Felder f, _Art t, Map<String, Object?> werte, {required String alterText}) {
  for (final e in werte.entries) {
    switch (e.key) {
      case 'text':
        // Vorhandene Bilder im Text behalten ihre Entwurfsadresse.
        final vorsatz = _entwurf.firstMatch(alterText)?.group(0);
        var neu = '${e.value}';
        if (neu.contains('@@PLUGINFILE@@/')) {
          if (vorsatz == null) throw MoodleFehler('Neue Dateien im Fragentext lädt die App nicht hoch.');
          neu = neu.replaceAll('@@PLUGINFILE@@/', vorsatz);
        }
        setze(f, 'content[text]', neu);
      case 'kurzname':
        setze(f, 'name', '${e.value}');
      case 'pflicht':
        setze(f, 'required', e.value == true ? 'y' : 'n');
      case 'optionen':
        setze(f, 'allchoices', (e.value as List).join('\n'));
      case 'beschriftungen':
        setze(f, 'allnameddegrees', [for (final (i, b) in (e.value as List).indexed) '${i + 1}=$b'].join('\n'));
      default:
        setze(f, t.zahlen[e.key]!, '${e.value}');
    }
  }
}

/// Holt das Formular frisch, setzt die Werte und gibt das Senden zurück.
Future<Future<void> Function()> _speichern(MoodleZugang moodle, int cmid, _Schritt s) async {
  final neu = s.art == 'frage_neu';
  final form = await _formular(moodle, cmid, neu ? 'typeid=${s.typ!.typ}' : 'qid=${s.frage!.id}');
  final felder = formularFelder(form);
  final alt = wertIn(felder, 'content[text]') ?? '';
  _setzeFelder(felder, s.typ!, s.werte, alterText: alt);
  _textPruefen(wertIn(felder, 'content[text]') ?? '', alt);
  final knopf = form.querySelector('input[name="submitbutton"]')?.attributes['value'] ?? '';
  return () async {
    final r = await moodle.senden(_pfad, [...felder, MapEntry('submitbutton', knopf)]);
    // Zeigt Moodle das Formular erneut, wurde nichts gespeichert.
    if (r.status == 200 &&
        html_parser.parse(r.text).querySelector('input[name="_qf__mod_questionnaire_edit_question_form"]') != null) {
      throw FormularAbgelehnt('Moodle hat die Frage nicht angenommen.');
    }
    // Nach dem Speichern leitet Moodle um.
    if (r.status != 200 && r.status != 303) {
      throw MoodleFehler('Moodle antwortete beim Speichern mit HTTP ${r.status}.');
    }
  };
}

Future<Future<void> Function()> _schritt(MoodleZugang moodle, int cmid, _Schritt s) async {
  Future<Future<void> Function()> senden(String adresse, Felder felder) async => () async {
        final r = await moodle.senden(adresse, felder);
        if (r.status != 200 && r.status != 303) {
          throw MoodleFehler('Moodle antwortete beim Ändern mit HTTP ${r.status}.');
        }
      };
  switch (s.art) {
    case 'frage_neu' when s.typ!.typ == _seitenumbruch:
      final sesskey = await moodle.sesskey();
      return senden('$_pfad?id=$cmid', [
        MapEntry('sesskey', sesskey),
        const MapEntry('lastrequired', ''),
        const MapEntry('typeid', '$_seitenumbruch'),
        const MapEntry('addqbutton', '1'),
      ]);
    case 'frage_neu' || 'frage_aendern':
      return _speichern(moodle, cmid, s);
    case 'loeschen':
      final sesskey = await moodle.sesskey();
      return senden(_pfad, [MapEntry('id', '$cmid'), MapEntry('sesskey', sesskey), MapEntry('delq', '${s.frage!.id}')]);
    default:
      return () async {
        try {
          await dienstSchreiben(
              moodle, 'mod_questionnaire_question_reorder', {'cmid': cmid, 'itemorder': s.reihenfolge.join(',')});
        } on MoodleFehler catch (x) {
          if (!const {'reorderdependency', 'reordermismatch', 'reorderpagebreakfirst'}.contains(x.dienstFehlercode)) {
            rethrow;
          }
          throw FormularAbgelehnt(x.meldung);
        }
      };
  }
}

bool _gleich(Object? gelesen, Object? soll, String schluessel) => switch (schluessel) {
      'text' => _textStand(gelesen) == _textStand(soll),
      _ => jsonEncode(gelesen) == jsonEncode(soll),
    };

/// Vergleicht den zurückgelesenen Stand mit dem Geplanten: jede Aktion und
/// jede Frage, die keine betraf. Von Seitenumbrüchen zählt nur, was der Auftrag
/// nennt; Moodle setzt und entfernt sie auch selbst.
List<String> _abweichungen(List<_Frage> vorher, List<_Schritt> plan, List<_Frage> nachher) {
  final aus = <String>[];
  final soll = {for (final f in vorher) f.id: Map<String, Object?>.of(f.werte)};
  var reihenfolge = [for (final f in vorher) f.id];
  final neue = <_Schritt>[];
  for (final s in plan) {
    switch (s.art) {
      case 'frage_neu':
        neue.add(s);
      case 'frage_aendern':
        soll[s.frage!.id]!.addAll(s.werte);
      case 'loeschen':
        soll.remove(s.frage!.id);
        reihenfolge.remove(s.frage!.id);
        if (nachher.any((f) => f.id == s.frage!.id)) aus.add('Frage ${s.frage!.id} ist noch da');
      default:
        reihenfolge = s.reihenfolge;
    }
  }
  final jetzt = {for (final f in nachher) f.id: f};
  for (final e in soll.entries) {
    final alt = vorher.firstWhere((f) => f.id == e.key);
    final f = jetzt[e.key];
    if (f == null) {
      if (!alt.seitenumbruch) aus.add('Frage ${e.key} fehlt');
      continue;
    }
    if (f.typ != alt.typ) aus.add('Frage ${e.key}: Typ ist jetzt ${f.art}');
    if ((f.bedingung == null) != (alt.bedingung == null) && !plan.any((s) => s.art == 'loeschen')) {
      aus.add('Frage ${e.key}: die Bedingung hat sich geändert');
    }
    for (final w in e.value.entries) {
      if (!_gleich(f.werte[w.key], w.value, w.key)) aus.add('Frage ${e.key}: ${w.key} ist „${f.werte[w.key]}"');
    }
  }
  List<int> fragenFolge(Iterable<int> ids) =>
      [for (final id in ids) if (jetzt[id]?.seitenumbruch == false && soll.containsKey(id)) id];
  final ist = [for (final f in nachher) f.id];
  // Beim Ordnen zählen auch die Umbrüche: Moodle entfernt doppelte und den
  // letzten.
  final ordnen = plan.any((s) => s.art == 'ordnen');
  if (ordnen) {
    for (final f in vorher) {
      if (f.seitenumbruch && !ist.contains(f.id)) aus.add('Seitenumbruch ${f.id} hat Moodle entfernt');
    }
    for (final f in nachher) {
      if (f.seitenumbruch && !vorher.any((v) => v.id == f.id)) aus.add('Seitenumbruch ${f.id} hat Moodle ergänzt');
    }
  }
  if (ordnen
      ? jsonEncode(reihenfolge) != jsonEncode(ist)
      : jsonEncode(fragenFolge(reihenfolge)) != jsonEncode(fragenFolge(ist))) {
    aus.add('Die Reihenfolge ist jetzt ${ist.join(', ')}');
  }
  final dazu = [for (final f in nachher) if (!vorher.any((v) => v.id == f.id)) f];
  final frei = [...dazu];
  for (final s in neue) {
    final f = frei.where((x) => x.typ == s.typ!.typ).firstOrNull;
    if (f == null) {
      aus.add('Die neue Frage (${_artName(s.typ!.typ)}) ist nicht da');
      continue;
    }
    frei.remove(f);
    for (final w in s.werte.entries) {
      if (!_gleich(f.werte[w.key], w.value, w.key)) aus.add('Neue Frage ${f.id}: ${w.key} ist „${f.werte[w.key]}"');
    }
  }
  return aus;
}

Future<String> befragungAendern(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required String name, required List<Map<String, Object?>> aktionen}) async {
  if (aktionen.isEmpty) throw MoodleFehler('Keine Aktion genannt -- nichts geändert.');
  final bestehendes = aktionen.any((a) => a['art'] != 'frage_neu');
  List<_Frage>? nachher;
  List<_Schritt> plan(_Stand s) => _planen(s.fragen, aktionen, s.abhaengige);
  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Stand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.einstellungen.name, was: 'cmid $cmid'),
      lesen: () async {
        final einstellungen = await _einstellungen(moodle, cmid);
        final fragen = await _fragen(moodle, cmid);
        // Läuft vor der Freigabe und noch einmal direkt vor dem Schreiben.
        final abhaengige = bestehendes
            ? await _ohneAntworten(moodle, cmid, einstellungen, fragen)
            : const <int, List<String>>{};
        return (einstellungen: einstellungen, fragen: fragen, abhaengige: abhaengige);
      },
      stand: (s) => {
        'fragen': jsonEncode([
          for (final f in s.fragen) [f.id, f.typ, f.bedingung, f.werte]
        ]),
        'abhaengige': jsonEncode({for (final e in s.abhaengige.entries) '${e.key}': e.value}),
      },
      zielstand: (_) => {'aktionen': jsonEncode(aktionen)},
      anfrage: (s) async {
        final schritte = plan(s);
        for (final x in schritte) {
          if (x.werte['text'] case final String t) _textPruefen(t, x.frage?.text ?? '');
        }
        final f0 = s.einstellungen;
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [f0.kurs], loescht: [
            for (final x in schritte)
              if (x.art == 'loeschen') x.frage!.seitenumbruch ? 'Seitenumbruch' : _klar(x.frage!.text),
          ]),
          titel: 'Befragung ändern?',
          punkte: [
            'Befragung „${f0.name}" (cmid $cmid${f0.kurs == null ? '' : ', ${await kursBezeichnung(moodle, f0.kurs!)}'})',
            for (final x in schritte) _punkt(x, s.fragen, s.abhaengige),
          ],
          vergleich: const [],
          knopf: 'Ändern',
          ab: await fuellenAb(moodle, f0.kurs, [cmid]),
        );
      },
      aktionen: (s) => [
        for (final x in plan(s))
          Schreibaktion(_punkt(x, s.fragen, s.abhaengige), () async {
            // Ein Stapel dauert; vor jedem Löschen noch einmal nach Antworten sehen.
            if (x.art == 'loeschen') {
              await _ohneAntworten(moodle, cmid, await _einstellungen(moodle, cmid), await _fragen(moodle, cmid));
            }
            return _schritt(moodle, cmid, x);
          }),
      ],
      pruefen: (s) async {
        final gelesen = nachher = await _fragen(moodle, cmid);
        return Rueckprobe(abweichungen: _abweichungen(s.fragen, plan(s), gelesen));
      },
      meldung: (_, ok) => ok ? 'Befragung geändert.' : 'Befragung nicht wie geplant geändert.',
      nachsatz: (_) => nachher == null ? null : 'Jetzt:\n${_liste(nachher!)}',
    ),
  );
  return ergebnis.text;
}
