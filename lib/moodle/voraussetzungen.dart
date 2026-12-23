// Access restrictions ("Zugriff einschränken", Voraussetzungen) of activities
// and sections: read in plain words, change single conditions (#566).
//
// Moodle keeps them as one JSON tree in the form field
// `availabilityconditionsjson`; `aendern` replaces it as a whole. This module
// works on the tree: it adds, changes and removes single conditions and keeps
// everything it was not asked to touch -- also conditions of types it does not
// know (plugins), which it only passes through.
//
// The numbers and names the conditions need (groups, groupings, grade items,
// profile fields, activities) come from the form page itself
// (verfuegbarkeit_init.dart): no further page, no members, no values (A1).
//
// Written like any form change: name check, state check, approval (E20),
// read-back of the tree (A3, E37).

import 'dart:convert';

import '../freigabe.dart';
import 'formular.dart' show setze;
import 'formular_lesen.dart' show Formularziel;
import 'formular_schreiben.dart';
import 'gruppen_ausgabe.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreibdatensatz.dart' show schreibPruefsumme;
import 'schreiben.dart';
import 'verfuegbarkeit_init.dart';

/// The tree as Moodle stores it: `{"op":"&","c":[…],"showc":[…]}` for the root
/// (`show` instead of `showc` for `|` and `!&`), `{"op":…,"c":[…]}` for nested
/// sets, `{"type":…}` for a condition.
typedef Baum = Map<String, dynamic>;

const _feld = 'availabilityconditionsjson';

/// Under this key the write record (E37) keeps the tree, so that `aendern_status`
/// can check it.
const voraussetzungenStandSchluessel = 'voraussetzungen:baum';

/// How the operators read in the tool (and in plain text).
const Map<String, String> _verknuepfungen = {
  '&': 'und',
  '|': 'oder',
  '!&': 'nicht_und',
  '!|': 'nicht_oder',
};

const Map<String, String> _verknuepfungsText = {
  '&': 'alle der folgenden Bedingungen (UND)',
  '|': 'mindestens eine der folgenden Bedingungen (ODER)',
  '!&': 'nicht alle der folgenden Bedingungen (NICHT UND)',
  '!|': 'keine der folgenden Bedingungen (NICHT ODER)',
};

Baum leererBaum() => {'op': '&', 'c': <Object?>[], 'showc': <Object?>[]};

bool _istMenge(Object? k) => k is Map && !k.containsKey('type') && k['c'] is List;

/// Whether the root shows per condition (`showc`) or once (`show`).
bool _proBedingung(String op) => op == '&' || op == '!|';

/// Parses the field; an empty field is "no conditions". Anything that is not a
/// tree stops the tool before it writes.
Baum baumLesen(String json) {
  final t = json.trim();
  if (t.isEmpty) return leererBaum();
  final Object? x;
  try {
    x = jsonDecode(t);
  } on FormatException {
    throw MoodleFehler('Die Voraussetzungen dieser Seite sind kein lesbares JSON. Nichts geändert.');
  }
  if (!_istMenge(x) || !_verknuepfungen.containsKey((x as Map)['op'])) {
    throw MoodleFehler('Die Voraussetzungen dieser Seite haben nicht die Form, die moocp kennt. Nichts geändert.');
  }
  return Map<String, dynamic>.from(x);
}

/// The tree as text for comparisons: keys sorted, an empty tree as "".
String baumKanon(Baum b) {
  if ((b['c'] as List).isEmpty) return '';
  Object? sortiert(Object? x) => switch (x) {
    Map() => {for (final k in (x.keys.toList()..sort())) '$k': sortiert(x[k])},
    List() => [for (final e in x) sortiert(e)],
    _ => x,
  };
  return jsonEncode(sortiert(b));
}

// ---------------------------------------------------------------------------
// Plain text
// ---------------------------------------------------------------------------

String _name(List<Nummernname> liste, int? id) {
  for (final e in liste) {
    if (e.id == id) return e.name;
  }
  return '';
}

String _mitNummer(String name, int? id) => name.isEmpty ? 'Nr. $id' : '„$name" (Nr. $id)';

String _zeit(int t) =>
    '${DateTime.fromMillisecondsSinceEpoch(t * 1000, isUtc: true).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} UTC';

const _zustaende = {0: 'nicht abgeschlossen', 1: 'abgeschlossen', 2: 'bestanden', 3: 'nicht bestanden'};
const _operatoren = {
  'isequalto': 'ist gleich',
  'contains': 'enthält',
  'doesnotcontain': 'enthält nicht',
  'startswith': 'beginnt mit',
  'endswith': 'endet mit',
  'isempty': 'ist leer',
  'isnotempty': 'ist nicht leer',
};

/// A group or grouping as the answer names it. [klar]: real names, only for the
/// teacher's approval dialog; otherwise through gruppen_ausgabe (#569).
String _gruppeText(Voraussetzungsangebot? a, Nummernname e, {bool klar = false}) =>
    klar ? '${e.name} (Nr. ${e.id})' : (a?.gruppenNamen ?? GruppenNamen.unbekannt).gruppeMitNummer(e.name, e.id);

String _gruppierungText(Voraussetzungsangebot? a, Nummernname e, {bool klar = false}) {
  final namen = a?.gruppenNamen ?? GruppenNamen.unbekannt;
  return !klar && namen.zurueckhalten(e.name) ? namen.gruppierung(e.name, e.id) : _mitNummer(e.name, e.id);
}

/// Standard profile fields whose compared value is personal data (A1).
const _persoenlicheProfilfelder = {
  'email', 'firstname', 'lastname', 'middlename', 'alternatename', 'firstnamephonetic', 'lastnamephonetic',
  'username', 'idnumber', 'phone1', 'phone2', 'address', 'city', 'skype', 'yahoo', 'aim', 'msn', 'icq',
};

/// One condition in words, with the numbers a later change needs. A type that
/// is not known stays as it is. Values of personal profile fields are hidden
/// unless [klar] (the approval the teacher sees).
String bedingungText(Map b, Voraussetzungsangebot? a, {bool klar = false}) {
  final typ = '${b['type']}';
  switch (typ) {
    case 'completion':
      final cm = b['cm'] is num ? (b['cm'] as num).toInt() : null;
      final n = cm == -1 ? 'die vorige Aktivität' : _mitNummer(_name(a?.abschlussAktivitaeten ?? const [], cm), cm);
      return 'Abschluss: $n ist ${_zustaende[b['e']] ?? 'Zustand ${b['e']}'}';
    case 'date':
      final t = b['t'] is num ? (b['t'] as num).toInt() : null;
      return 'Datum: ${b['d'] == '<' ? 'bis (vor)' : 'ab'} ${t == null ? '?' : _zeit(t)}';
    case 'grade':
      final id = b['id'] is num ? (b['id'] as num).toInt() : null;
      return 'Bewertung: ${_mitNummer(_name(a?.bewertungen ?? const [], id), id)}'
          '${b['min'] == null ? '' : ', mindestens ${b['min']} %'}${b['max'] == null ? '' : ', unter ${b['max']} %'}';
    case 'group':
      if (b['id'] == null) return 'Gruppe: irgendeine Gruppe';
      final id = (b['id'] as num).toInt();
      final name = _name(a?.gruppen ?? const [], id);
      return 'Gruppe: ${name.isEmpty ? 'Nr. $id' : _gruppeText(a, (id: id, name: name), klar: klar)}';
    case 'grouping':
      if (b['activity'] == true) return 'Gruppierung: die der Aktivität';
      final id = b['id'] is num ? (b['id'] as num).toInt() : null;
      final name = _name(a?.gruppierungen ?? const [], id);
      return 'Gruppierung: ${name.isEmpty || id == null ? 'Nr. $id' : _gruppierungText(a, (id: id, name: name), klar: klar)}';
    case 'profile':
      final p = a?.profilfelder;
      final schluessel = '${b['sf'] ?? b['cf']}';
      final felder = b['sf'] != null ? p?.standard : p?.eigene;
      final anzeige = felder?.where((f) => f.schluessel == schluessel).map((f) => f.name).firstOrNull;
      return 'Profilfeld ${anzeige == null ? '„$schluessel"' : '„$anzeige" ($schluessel)'} '
          '${_operatoren[b['op']] ?? b['op']}${b['v'] == null
              ? ''
              : !klar && _persoenlicheProfilfelder.contains('${b['sf']}')
              ? ' (Wert gesetzt, nicht gezeigt)'
              : ' „${b['v']}"'}';
    default:
      return 'Art „$typ" (dieser moocp unbekannt, bleibt unverändert): ${jsonEncode(b)}';
  }
}

/// The whole tree in words. Every line starts with its place (`1`, `2.1`), which the
/// operations of voraussetzungen_setzen name.
String baumText(Baum wurzel, Voraussetzungsangebot? a, {bool klar = false}) {
  final kinder = wurzel['c'] as List;
  if (kinder.isEmpty) return 'keine Voraussetzungen';
  final op = '${wurzel['op']}';
  final b = StringBuffer('Erfüllt sein müssen ${_verknuepfungsText[op]}');
  final show = wurzel['show'];
  final showc = wurzel['showc'];
  if (!_proBedingung(op)) b.write(' -- wenn nicht erfüllt: ${show == false ? 'verborgen' : 'grau angezeigt'} (anzeige)');
  void zeilen(List l, String vor, int einzug, {required bool wurzelEbene}) {
    for (var i = 0; i < l.length; i++) {
      final k = l[i];
      final nr = '$vor${i + 1}';
      final pad = '  ' * einzug;
      final anzeige = wurzelEbene && _proBedingung(op) && showc is List && i < showc.length
          ? ' -- wenn nicht erfüllt: ${showc[i] == false ? 'verborgen' : 'grau angezeigt'}'
          : '';
      if (_istMenge(k)) {
        b.write('\n$pad$nr Menge: ${_verknuepfungsText['${(k as Map)['op']}'] ?? k['op']}$anzeige');
        zeilen(k['c'] as List, '$nr.', einzug + 1, wurzelEbene: false);
      } else if (k is Map) {
        b.write('\n$pad$nr ${bedingungText(k, a, klar: klar)}$anzeige');
      }
    }
  }

  zeilen(kinder, '', 1, wurzelEbene: true);
  return b.toString();
}

/// What the form offers, in words: the types and the numbers and names the
/// conditions need.
String angebotText(Voraussetzungsangebot? a) {
  if (a == null) {
    return 'Angebot: Die Seite nennt keine Bedingungsarten (Voraussetzungen auf dieser Instanz abgeschaltet?).';
  }
  String liste(List<Nummernname> l, [String Function(Nummernname)? text]) =>
      l.isEmpty ? 'keine' : l.map(text ?? (e) => _mitNummer(e.name, e.id)).join(', ');
  final arten = [
    for (final e in a.arten.values) '${e.art}${e.angeboten ? '' : ' (hier nicht anbietbar)'}',
  ].join(', ');
  final p = a.profilfelder;
  String felder(List<({String schluessel, String name})> f) =>
      f.isEmpty ? 'keine' : f.map((x) => '${x.name} (${x.schluessel})').join(', ');
  return [
    'Angebotene Arten: $arten',
    if (a.arten.containsKey('group')) 'Gruppen: ${liste(a.gruppen, (e) => _gruppeText(a, e))}',
    if (a.arten.containsKey('grouping')) 'Gruppierungen: ${liste(a.gruppierungen, (e) => _gruppierungText(a, e))}',
    if (a.arten.containsKey('grade')) 'Bewertungen: ${liste(a.bewertungen)}',
    if (a.arten.containsKey('completion')) 'Aktivitäten mit Abschluss: ${liste(a.abschlussAktivitaeten)}',
    if (a.arten.containsKey('profile'))
      'Profilfelder: Standard: ${felder(p.standard)}; eigene: ${felder(p.eigene)}',
    if (a.unbekannteArten.isNotEmpty)
      'Arten aus Plugins: ${a.unbekannteArten.join(', ')} (nur mit "roh" anzulegen).',
  ].join('\n');
}

// ---------------------------------------------------------------------------
// Operations
// ---------------------------------------------------------------------------

String _norm(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

/// A number or a name to the number in [liste]. A name that fits several
/// entries, or none, stops the tool before it writes.
int _nummer(Object? wert, List<Nummernname> liste, String was, [String Function(Nummernname)? text]) {
  final moegliche = liste.map(text ?? (e) => '${e.name} (Nr. ${e.id})').join(', ');
  final n = wert is num ? wert.toInt() : int.tryParse('$wert'.trim());
  if (n != null) {
    if (liste.any((e) => e.id == n)) return n;
    throw MoodleFehler('$was: Nr. $n gibt es hier nicht. Möglich: ${moegliche.isEmpty ? 'nichts' : moegliche}.');
  }
  final treffer = liste.where((e) => _norm(e.name) == _norm('$wert')).toList();
  if (treffer.length == 1) return treffer.single.id;
  throw MoodleFehler(
    '$was: „$wert" ${treffer.isEmpty ? 'gibt es hier nicht' : 'passt auf mehrere (nimm die Nummer)'}. '
    'Möglich: ${moegliche.isEmpty ? 'nichts' : moegliche}.',
  );
}

Map<String, dynamic> _bedingung(Map<String, Object?> b, Voraussetzungsangebot? a) {
  final roh = b['roh'];
  final art = switch ('${b['art'] ?? ''}'.toLowerCase()) {
    'abschluss' => 'completion',
    'datum' => 'date',
    'bewertung' => 'grade',
    'gruppe' => 'group',
    'gruppierung' => 'grouping',
    'profil' => 'profile',
    final s => s,
  };
  if (roh is Map) {
    final typ = '${roh['type']}';
    if (a == null || a.arten[typ]?.angeboten != true || Voraussetzungsangebot.kern.contains(typ)) {
      throw MoodleFehler(
        'roh: Die Art „$typ" ist keine angebotene Art aus einem Plugin. Für die Arten des Kerns die Felder der Art nehmen.',
      );
    }
    return Map<String, dynamic>.from(roh);
  }
  if (a == null) {
    throw MoodleFehler('Die Seite nennt keine Bedingungsarten; es lässt sich keine Bedingung anlegen. Nichts geändert.');
  }
  if (a.arten[art]?.angeboten != true) {
    throw MoodleFehler(
      'Die Art „${b['art']}" wird in diesem Formular nicht angeboten '
      '(angeboten: ${a.arten.values.where((e) => e.angeboten).map((e) => e.art).join(', ')}). Nichts geändert.',
    );
  }
  switch (art) {
    case 'completion':
      final liste = a.abschlussAktivitaeten;
      // "vorige" is -1; the form offers it only where there is a previous activity.
      final akt = _nummer('${b['aktivitaet']}'.trim().toLowerCase() == 'vorige' ? -1 : b['aktivitaet'], liste, 'aktivitaet');
      final zustand = switch (_norm('${b['zustand'] ?? 'abgeschlossen'}').replaceAll('_', ' ')) {
        'nicht abgeschlossen' || '0' => 0,
        'abgeschlossen' || '1' => 1,
        'bestanden' || '2' => 2,
        'nicht bestanden' || '3' => 3,
        final s => throw MoodleFehler(
          'zustand: „$s" ist keiner von abgeschlossen, nicht_abgeschlossen, bestanden, nicht_bestanden.',
        ),
      };
      return {'type': 'completion', 'cm': akt, 'e': zustand};
    case 'date':
      final richtung = switch (_norm('${b['richtung']}')) {
        'ab' || '>=' => '>=',
        'bis' || 'vor' || '<' => '<',
        _ => throw MoodleFehler('richtung: ab oder bis erwartet.'),
      };
      return {'type': 'date', 'd': richtung, 't': _unixZeit(b['zeit'])};
    case 'grade':
      num? zahl(String k) {
        final w = b[k];
        if (w == null) return null;
        final n = w is num ? w : num.tryParse('$w'.replaceAll(',', '.'));
        if (n == null) throw MoodleFehler('$k: „$w" ist keine Zahl.');
        return n;
      }

      final min = zahl('min');
      final max = zahl('max');
      for (final n in [min, max]) {
        if (n != null && (n < 0 || n > 100)) throw MoodleFehler('min und max sind Prozentwerte von 0 bis 100.');
      }
      if (min != null && max != null && min >= max) throw MoodleFehler('min muss kleiner als max sein.');
      return {
        'type': 'grade',
        'id': _nummer(b['bewertung'], a.bewertungen, 'bewertung'),
        'min': ?min,
        'max': ?max,
      };
    case 'group':
      return {
        'type': 'group',
        if (b['gruppe'] != null) 'id': _nummer(b['gruppe'], a.gruppen, 'gruppe', (e) => _gruppeText(a, e)),
      };
    case 'grouping':
      return {
        'type': 'grouping',
        'id': _nummer(b['gruppierung'], a.gruppierungen, 'gruppierung', (e) => _gruppierungText(a, e)),
      };
    case 'profile':
      final op = '${b['operator'] ?? ''}'.toLowerCase();
      if (!_operatoren.containsKey(op)) {
        throw MoodleFehler('operator: „$op" ist keiner von ${_operatoren.keys.join(', ')}.');
      }
      final leer = op == 'isempty' || op == 'isnotempty';
      final wert = b['wert'];
      if (!leer && (wert == null || '$wert'.isEmpty)) throw MoodleFehler('wert fehlt (bei operator $op nötig).');
      final p = a.profilfelder;
      final suche = _norm('${b['feld']}');
      final standard = p.standard.where((f) => _norm(f.schluessel) == suche || _norm(f.name) == suche).toList();
      final eigene = p.eigene.where((f) => _norm(f.schluessel) == suche || _norm(f.name) == suche).toList();
      if (standard.length + eigene.length != 1) {
        throw MoodleFehler(
          'feld: „${b['feld']}" ${standard.length + eigene.length == 0 ? 'gibt es nicht' : 'ist nicht eindeutig'}. '
          'Möglich: ${[...p.standard, ...p.eigene].map((f) => '${f.name} (${f.schluessel})').join(', ')}.',
        );
      }
      return {
        'type': 'profile',
        'op': op,
        if (standard.isNotEmpty) 'sf': standard.single.schluessel else 'cf': eigene.single.schluessel,
        if (!leer) 'v': '$wert',
      };
    default:
      throw MoodleFehler('Die Art „${b['art']}" kennt moocp nicht; Arten aus Plugins nur mit "roh".');
  }
}

/// A Unix time, or ISO 8601 with an offset (`2026-12-24T08:00:00+01:00`, `…Z`):
/// without an offset the zone of the Moodle account would be a guess.
int _unixZeit(Object? w) {
  if (w is num) return w.toInt();
  final s = '$w'.trim();
  if (RegExp(r'^\d{9,11}$').hasMatch(s)) return int.parse(s);
  final hatZone = RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(s);
  final t = hatZone ? DateTime.tryParse(s) : null;
  if (t == null) {
    throw MoodleFehler(
      'zeit: „$s" ist weder eine Unix-Zeit noch ein Datum mit Zeitzone (etwa 2026-12-24T08:00:00+01:00). '
      'Ohne Zeitzone würde die Zeit geraten.',
    );
  }
  return t.millisecondsSinceEpoch ~/ 1000;
}

/// The place `2.1` as the parent set and the index; `""` is the root itself.
({Baum menge, int? index}) _stelle(Baum wurzel, Object? nr, {required bool mengeGemeint}) {
  final text = '${nr ?? ''}'.trim();
  final teile = text.isEmpty ? <int>[] : [for (final t in text.split('.')) int.tryParse(t) ?? -1];
  var menge = wurzel;
  for (var i = 0; i < teile.length; i++) {
    final l = menge['c'] as List;
    final ix = teile[i] - 1;
    if (ix < 0 || ix >= l.length) {
      throw MoodleFehler('Nr. $text gibt es nicht (Nummern stehen in voraussetzungen_lesen). Nichts geändert.');
    }
    final letzte = i == teile.length - 1;
    if (letzte && !mengeGemeint) return (menge: menge, index: ix);
    if (!_istMenge(l[ix])) {
      throw MoodleFehler('Nr. ${teile.take(i + 1).join('.')} ist eine Bedingung, keine Menge. Nichts geändert.');
    }
    menge = l[ix] as Baum;
  }
  if (!mengeGemeint) throw MoodleFehler('nr fehlt.');
  return (menge: menge, index: null);
}

bool _grau(Object? w) => switch (_norm('${w ?? 'grau'}')) {
  'grau' || 'ausgegraut' || 'angezeigt' => true,
  'verborgen' || 'ganz verborgen' => false,
  _ => throw MoodleFehler('anzeige: grau oder verborgen erwartet.'),
};

String _operator(Object? w) {
  final s = _norm('${w ?? ''}').replaceAll(' ', '_');
  for (final e in _verknuepfungen.entries) {
    if (e.value == s || e.key == s) return e.key;
  }
  throw MoodleFehler('op: „$w" ist keiner von ${_verknuepfungen.values.join(', ')}.');
}

/// Changes the operator of [menge]; at the root a change between "per
/// condition" and "once" converts the display.
void _verknuepfungSetzen(Baum menge, String op, {required bool wurzel, Object? anzeige}) {
  final vorher = '${menge['op']}';
  menge['op'] = op;
  if (!wurzel) {
    if (anzeige != null) throw MoodleFehler(_nurObersteEbene);
    return;
  }
  if (_proBedingung(vorher) == _proBedingung(op)) {
    if (anzeige == null) return;
    if (_proBedingung(op)) {
      menge['showc'] = List<bool>.filled((menge['c'] as List).length, _grau(anzeige), growable: true);
    } else {
      menge['show'] = _grau(anzeige);
    }
    return;
  }
  final kinder = (menge['c'] as List).length;
  if (_proBedingung(op)) {
    final show = menge['show'] != false;
    menge
      ..remove('show')
      ..['showc'] = List<bool>.filled(kinder, anzeige == null ? show : _grau(anzeige), growable: true);
  } else {
    final showc = (menge['showc'] as List?) ?? const [];
    final einheitlich = showc.every((x) => x == showc.firstOrNull);
    if (!einheitlich && anzeige == null) {
      throw MoodleFehler(
        'Die Verknüpfung wechselt auf „$op": Dort gilt die Anzeige „grau/verborgen" für alle Bedingungen zugleich, '
        'die bisherigen sind verschieden. Gib anzeige an (grau oder verborgen). Nichts geändert.',
      );
    }
    menge
      ..remove('showc')
      ..['show'] = anzeige == null ? (showc.firstOrNull != false) : _grau(anzeige);
  }
}

void _einfuegen(Baum menge, Object kind, {required bool wurzel, Object? anzeige}) {
  (menge['c'] as List).add(kind);
  if (wurzel && _proBedingung('${menge['op']}')) {
    ((menge['showc'] ??= <Object?>[]) as List).add(_grau(anzeige));
  } else if (anzeige != null) {
    throw MoodleFehler(_nurObersteEbene);
  }
}

const _nurObersteEbene = 'anzeige gilt nur für Bedingungen auf der obersten Ebene mit UND oder NICHT ODER; '
    'bei ODER und NICHT UND für alle zugleich (aktion anzeige ohne nr).';

/// Applies [operationen] to a copy of [vorher]; nothing else of the tree changes.
Baum operationenAnwenden(Baum vorher, List<Map<String, Object?>> operationen, Voraussetzungsangebot? a) {
  if (operationen.isEmpty) throw MoodleFehler('operationen ist leer: nichts zu tun.');
  final w = jsonDecode(jsonEncode(vorher)) as Baum;
  for (final op in operationen) {
    final aktion = '${op['aktion'] ?? ''}'.toLowerCase();
    switch (aktion) {
      case 'hinzufuegen':
        final ziel = _stelle(w, op['in'], mengeGemeint: true);
        final Object kind;
        if (op['menge'] != null) {
          kind = <String, dynamic>{'op': _operator((op['menge'] as Map)['op']), 'c': <Object?>[]};
        } else if (op['bedingung'] is Map) {
          kind = _bedingung((op['bedingung'] as Map).cast<String, Object?>(), a);
        } else {
          throw MoodleFehler('hinzufuegen: bedingung (oder menge) fehlt.');
        }
        _einfuegen(ziel.menge, kind, wurzel: identical(ziel.menge, w), anzeige: op['anzeige']);
      case 'aendern':
        final s = _stelle(w, op['nr'], mengeGemeint: false);
        if (op['bedingung'] is! Map) throw MoodleFehler('aendern: bedingung fehlt (die ganze neue Bedingung).');
        final alt = (s.menge['c'] as List)[s.index!];
        if (_istMenge(alt)) throw MoodleFehler('aendern: Nr. ${op['nr']} ist eine Menge; ihre Verknüpfung ändert aktion verknuepfung.');
        (s.menge['c'] as List)[s.index!] = _bedingung((op['bedingung'] as Map).cast<String, Object?>(), a);
        if (op['anzeige'] != null) _anzeigeSetzen(w, s, op['anzeige']);
      case 'entfernen':
        final s = _stelle(w, op['nr'], mengeGemeint: false);
        (s.menge['c'] as List).removeAt(s.index!);
        if (identical(s.menge, w) && w['showc'] is List) (w['showc'] as List).removeAt(s.index!);
      case 'verknuepfung':
        final s = _stelle(w, op['nr'], mengeGemeint: true);
        _verknuepfungSetzen(s.menge, _operator(op['op']), wurzel: identical(s.menge, w), anzeige: op['anzeige']);
      case 'anzeige':
        if ('${op['nr'] ?? ''}'.trim().isEmpty) {
          if (_proBedingung('${w['op']}')) {
            w['showc'] = List<bool>.filled((w['c'] as List).length, _grau(op['anzeige']), growable: true);
          } else {
            w['show'] = _grau(op['anzeige']);
          }
        } else {
          _anzeigeSetzen(w, _stelle(w, op['nr'], mengeGemeint: false), op['anzeige']);
        }
      default:
        throw MoodleFehler(
          'aktion „${op['aktion']}" gibt es nicht (hinzufuegen, aendern, entfernen, verknuepfung, anzeige). Nichts geändert.',
        );
    }
  }
  _pruefen(w);
  return w;
}

void _anzeigeSetzen(Baum w, ({Baum menge, int? index}) s, Object? anzeige) {
  if (!identical(s.menge, w) || !_proBedingung('${w['op']}')) {
    throw MoodleFehler(
      'anzeige gilt je Bedingung nur auf der obersten Ebene mit UND oder NICHT ODER; sonst für alle zugleich (ohne nr).',
    );
  }
  (w['showc'] as List)[s.index!] = _grau(anzeige);
}

/// The tree Moodle will accept: no empty set, the display as long as the conditions.
void _pruefen(Baum menge, {bool wurzel = true}) {
  final c = menge['c'] as List;
  for (final k in c) {
    if (_istMenge(k)) {
      if ((k as Map)['c'].isEmpty) {
        throw MoodleFehler('Eine Menge ohne Bedingung bleibt nicht stehen: erst mit hinzufuegen (in) füllen, oder entfernen. '
            'Nichts geändert.');
      }
      _pruefen(Map<String, dynamic>.from(k), wurzel: false);
    }
  }
  if (wurzel && menge['showc'] is List && (menge['showc'] as List).length != c.length) {
    throw MoodleFehler('Anzeige und Bedingungen stimmen nicht überein. Nichts geändert.');
  }
}

// ---------------------------------------------------------------------------
// Tools
// ---------------------------------------------------------------------------

typedef _Stand = ({
  KursStruktur kurs,
  KursAktivitaet? cm,
  KursAbschnitt? abschnitt,
  Baum baum,
  String json,
  Voraussetzungsangebot? angebot,
});

String _wasText(_Stand s) => s.cm != null ? '${typName(s.cm!.modul)} „${s.cm!.name}"' : 'Abschnitt „${s.abschnitt!.titel}"';

Future<_Stand> _lesen(MoodleZugang moodle, int kurs, int? cmid, int? abschnittId) async {
  if ((cmid == null) == (abschnittId == null)) {
    throw MoodleFehler('Genau eines angeben: cmid (Aktivität) oder abschnitt_id (Abschnitt).');
  }
  final k = await kursLesen(moodle, kurs);
  KursAktivitaet? cm;
  KursAbschnitt? abschnitt;
  if (cmid != null) {
    cm = k.nachCmid[cmid];
    if (cm == null) throw MoodleFehler('cmid $cmid gibt es in Kurs $kurs nicht (kurs_uebersicht).');
  } else {
    abschnitt = k.nachId[abschnittId];
    if (abschnitt == null) throw MoodleFehler('Abschnitt id $abschnittId gibt es in Kurs $kurs nicht (kurs_uebersicht).');
  }
  final ziel = cmid != null ? Formularziel.aktivitaet(cmid) : Formularziel.abschnitt(abschnittId!);
  final f = await formularHolen(moodle, ziel.adresse, mitFeld: _feld);
  final json = wertIn(f.felder, _feld) ?? '';
  final angebot = voraussetzungsangebotLesen(f.antwort.text);
  if (angebot != null && (angebot.gruppen.isNotEmpty || angebot.gruppierungen.isNotEmpty)) {
    angebot.gruppenNamen = await GruppenNamen.laden(moodle, kurs);
  }
  return (
    kurs: k,
    cm: cm,
    abschnitt: abschnitt,
    baum: baumLesen(json),
    json: json,
    angebot: angebot,
  );
}

/// `voraussetzungen_lesen`: the conditions in words, and what the form offers.
Future<String> voraussetzungenLesen(MoodleZugang moodle, {required int kurs, int? cmid, int? abschnittId}) async {
  final s = await _lesen(moodle, kurs, cmid, abschnittId);
  return 'Voraussetzungen von ${_wasText(s)} in Kurs $kurs:\n${baumText(s.baum, s.angebot)}\n\n${angebotText(s.angebot)}';
}

class _NichtsZuAendern implements Exception {
  const _NichtsZuAendern(this.antwort);
  final String antwort;
}

/// The stand `aendern_status` compares after an unclear outcome, in the form
/// [voraussetzungenSetzen] keeps it.
Future<Map<String, String>> voraussetzungenStand(MoodleZugang moodle, Formularziel ziel) async {
  final f = await formularHolen(moodle, ziel.adresse, mitFeld: _feld);
  return {voraussetzungenStandSchluessel: schreibPruefsumme(baumKanon(baumLesen(wertIn(f.felder, _feld) ?? '')))};
}

/// `voraussetzungen_setzen`: changes single conditions, everything else stays.
Future<String> voraussetzungenSetzen(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int kurs,
  int? cmid,
  int? abschnittId,
  required String name,
  required List<Map<String, Object?>> operationen,
}) async {
  if ((cmid == null) == (abschnittId == null)) {
    throw MoodleFehler('Genau eines angeben: cmid (Aktivität) oder abschnitt_id (Abschnitt).');
  }
  final ziel = cmid != null ? Formularziel.aktivitaet(cmid) : Formularziel.abschnitt(abschnittId!);
  Baum neu(_Stand s) => operationenAnwenden(s.baum, operationen, s.angebot);
  Baum? danach;
  String? gelesenJson;
  Voraussetzungsangebot? angebotDanach;
  // The form as it was sent, without the change: the read-back compares against it.
  Felder unveraendert = [];

  try {
    final ergebnis = await schreibvorgang<_Stand>(
      moodle,
      freigaben,
      Schreibauftrag<_Stand>(
        ziel: ziel,
        name: NameGeprueft(
          genannt: name,
          inMoodle: (s) => s.cm != null ? s.cm!.name : s.abschnitt!.titel,
          was: cmid != null ? 'cmid $cmid' : 'Abschnitt id $abschnittId',
        ),
        lesen: () => _lesen(moodle, kurs, cmid, abschnittId),
        stand: (s) => {voraussetzungenStandSchluessel: baumKanon(s.baum)},
        zielstand: (s) => {voraussetzungenStandSchluessel: baumKanon(danach = neu(s))},
        anfrage: (s) async {
          final geplant = danach = neu(s);
          if (baumKanon(geplant) == baumKanon(s.baum)) {
            throw _NichtsZuAendern('Die Voraussetzungen von ${_wasText(s)} sind schon so -- nichts geändert.');
          }
          return FreigabeAnfrage(
            titel: 'Voraussetzungen ändern?',
            ab: await fuellenAb(moodle, kurs, [cmid]),
            punkte: [
              '${_wasText(s)} in ${await kursBezeichnung(moodle, kurs)}',
              'Bisher: ${baumText(s.baum, s.angebot, klar: true)}',
              'Danach: ${baumText(geplant, s.angebot, klar: true)}',
              if (_hatBewertung(geplant))
                'Mindest- und Höchstwert einer Bewertung sind Prozentwerte (0 bis 100 %), keine Punkte.',
              'Bedingungen, die nicht genannt sind, bleiben unverändert.',
            ],
            vergleich: const [],
            knopf: 'Speichern',
          );
        },
        aktionen: (s) => [
          Schreibaktion('Voraussetzungen von ${_wasText(s)} speichern', () async {
            // Fresh form: sesskey and the rest as Moodle shows it now.
            final f = await formularHolen(moodle, ziel.adresse, mitFeld: _feld);
            unveraendert = [...f.felder];
            setze(f.felder, _feld, jsonEncode(danach ?? neu(s)));
            return () async {
              // Activities: every type (#566); sections go the usual way.
              await absenden(moodle, f, senden: cmid != null ? moodle.voraussetzungenSpeichern : null);
            };
          }),
        ],
        pruefen: (s) async {
          final f = await formularHolen(moodle, ziel.adresse, mitFeld: _feld);
          gelesenJson = wertIn(f.felder, _feld) ?? '';
          angebotDanach = voraussetzungsangebotLesen(f.antwort.text);
          if (angebotDanach case final neuesAngebot?
              when neuesAngebot.gruppen.isNotEmpty || neuesAngebot.gruppierungen.isNotEmpty) {
            neuesAngebot.gruppenNamen = await GruppenNamen.laden(moodle, kurs);
          }
          final erwartet = baumKanon(danach!);
          final gelesen = baumKanon(baumLesen(gelesenJson!));
          // The whole form was sent: everything else must still be there (E33).
          final verloren = [
            ...uebrigeFelderAbweichung(unveraendert, f.felder, bereiche: f.bereiche.keys.toSet()).where((k) => k != _feld),
            for (final k in MoodleZugang.gruppenFelder)
              if (wertIn(unveraendert, k) != wertIn(f.felder, k)) k,
          ];
          return Rueckprobe(
            abweichungen: [
              if (gelesen != erwartet)
                'Die Voraussetzungen in Moodle weichen vom Gewollten ab: ${baumText(baumLesen(gelesenJson!), angebotDanach ?? s.angebot)}',
              if (verloren.isNotEmpty) 'Andere Einstellungen haben sich beim Speichern geändert: ${verloren.join(', ')}.',
              if (s.cm?.modul == 'choicegroup' && !gleicheWahlgruppen(unveraendert, f.felder))
                'Gruppenauswahl oder Gruppenlimits der Gruppenwahl haben sich beim Speichern geändert.',
            ],
          );
        },
        meldung: (s, wieGeplant) =>
            '${wieGeplant ? 'Gespeichert' : 'NICHT wie geplant gespeichert'}: Voraussetzungen von ${_wasText(s)}.\n'
            '${baumText(gelesenJson == null ? (danach ?? s.baum) : baumLesen(gelesenJson!), angebotDanach ?? s.angebot)}',
      ),
    );
    return ergebnis.text;
  } on _NichtsZuAendern catch (x) {
    return x.antwort;
  }
}

bool _hatBewertung(Baum b) => jsonEncode(b).contains('"type":"grade"');
