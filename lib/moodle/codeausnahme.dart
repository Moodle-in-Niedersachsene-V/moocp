// Die Codeausnahme (E43): Eine Regel für Code und Elemente (E22) lässt sich
// für genau einen Schreibvorgang aufheben -- nur, wenn das Werkzeug oder das
// Plugin es ausdrücklich mit einer Begründung anfordert, und nur, wenn die
// Lehrkraft in der Codewarnung zustimmt.
//
// Die Prüfungen (elemente.dart, fragen_xml.dart, wiederherstellung_regeln.dart)
// liefern Befunde, statt zu werfen. Jeder Schreibweg sammelt sie, bevor etwas
// an Moodle geht, und gibt sie an [codeSchranke]:
//   - ohne Codeausnahme im Aufruf bricht sie mit der Meldung des Schreibwegs ab;
//   - mit Codeausnahme fragt sie die Lehrkraft über die Freigaben, auf jeder
//     Stufe (`ab: keine`), und bricht ab, wenn die Lehrkraft nicht zustimmt.
//
// Angefordert wird über den Parameter `code_ausnahme` der Werkzeuge, die ihn
// anbieten (WerkzeugAufrufe.registrieren mit `codeAusnahme: true`). Die Hülle
// legt die Codeausnahme in die Zone des Aufrufs ([Codeausnahme.mit]); so kommt
// kein Schreibweg an ihr vorbei und keiner muss sie durchreichen. Gemerkt wird
// nichts über den Aufruf hinaus. Innerhalb des Aufrufs entscheidet die Lehrkraft
// über dieselbe Befundliste nur einmal, zustimmend wie ablehnend: Beim
// Übertragen trägt jedes Ziel dieselbe Sicherung; die Entscheidung hängt an deren
// Prüfsumme (`bindung`), ein anderes Archiv fragt neu. Ein Stapel mit vielen Ordnern
// ([Codeausnahme.sammeln]) bekommt eine Codewarnung für alle Befunde zusammen.

import 'dart:async';

import '../codewarnung.dart';
import '../freigabe.dart';
import '../protokoll.dart';
import 'moodle_antwort.dart';

/// So viele Zeichen höchstens; mehr schneidet die App nicht ab, sondern lehnt ab.
const begruendungHoechstens = 500;

/// Was das Schema über den Parameter `code_ausnahme` sagt.
const codeAusnahmeBeschreibung =
    'Nur wenn die Lehrkraft es ausdrücklich will: Begründung (höchstens $begruendungHoechstens '
    'Zeichen), warum hier eine Regel für Code und Elemente (E22) für genau diesen Vorgang nicht gelten soll, etwa '
    '„Element braucht Vollbild für den Schaltungseditor“. Dann fragt die App die Lehrkraft in einer roten '
    'Codewarnung, auf jeder Freigabestufe; ohne ihr Ja wird nichts geschrieben. Ohne Verstoß fragt die App nicht; '
    'eine leere oder zu lange Begründung lehnt sie trotzdem ab. Nie als Ausweg nach einer Fehlermeldung.';

/// Was eine Meldung über gesperrten Code am Ende sagt.
const codeAusnahmeHinweis =
    'Eine Codeausnahme (code_ausnahme) nur, wenn die Lehrkraft genau das ausdrücklich will -- nie als Ausweg nach '
    'diesem Fehler.';

/// [text] on one line, without control characters, characters that turn the
/// reading direction and characters that cannot be seen: for text from outside
/// that the code warning shows.
String plainLine(String text) => text
    .replaceAll(RegExp('[\\u061c\\u200b-\\u200f\\u2060]'), '')
    .replaceAll(RegExp('[\\x00-\\x1f\\x7f\\u2028\\u2029\\u202a-\\u202e\\u2066-\\u2069]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Die Begründung aus einem Argument: Text, Leerraum zusammengefasst,
/// Steuerzeichen entfernt, nicht leer und höchstens [begruendungHoechstens]
/// Zeichen. Wirft [MoodleFehler] mit dem Grund.
String begruendungAus(Object? wert) {
  if (wert is! String) throw MoodleFehler('code_ausnahme ist die Begründung als Text.');
  final t = plainLine(wert);
  if (t.isEmpty) {
    throw MoodleFehler('code_ausnahme: Die Begründung fehlt. Nichts geschrieben.');
  }
  if (t.length > begruendungHoechstens) {
    throw MoodleFehler('code_ausnahme: Die Begründung hat höchstens $begruendungHoechstens Zeichen. '
        'Nichts geschrieben.');
  }
  return t;
}

/// Wie die Lehrkraft über eine Codewarnung entschieden hat.
enum CodewarnungAusgang { erteilt, abgelehnt, verfallen }

/// Fragt die Lehrkraft über [freigaben] (auf jeder Stufe, nur Maus,
/// Wartezeit, Frist, Abbruch) und hält den Ausgang im Protokoll fest, ohne
/// Fundstelle und ohne Begründung. Den Aufrufer setzt die Zone
/// (Freigaben.mitAbbruch). Der Testbetrieb erteilt sie nie.
Future<CodewarnungAusgang> codewarnungFragen(Freigaben freigaben, Codewarnung w) async {
  final was = '${w.werkzeug}: ${befundeZaehlen(w.befunde)}';
  final a = FreigabeAnfrage(
    titel: 'Achtung: Code, den moocp sonst sperrt',
    punkte: const [],
    vergleich: const [],
    knopf: 'Trotzdem ausführen',
    ablehnen: 'Abbrechen',
    ohneEntscheidung: 'wird nichts geschrieben',
    ab: Bestaetigungen.keine,
    protokolltitel: 'Codeausnahme ($was)',
    codewarnung: w,
  );
  final ja = await freigaben.anfragen(a);
  final ausgang = ja
      ? CodewarnungAusgang.erteilt
      : a.verfallen
          ? CodewarnungAusgang.verfallen
          : CodewarnungAusgang.abgelehnt;
  freigaben.protokoll.eintrag(
    ja ? Art.schreiben : Art.info,
    switch (ausgang) {
      CodewarnungAusgang.erteilt => 'Codeausnahme erteilt: $was',
      CodewarnungAusgang.abgelehnt => 'Codeausnahme abgelehnt: $was',
      CodewarnungAusgang.verfallen => 'Codeausnahme ohne Entscheidung, nicht erteilt: $was',
    },
  );
  return ausgang;
}

/// Eine angeforderte Codeausnahme in einem Werkzeugaufruf.
class Codeausnahme {
  Codeausnahme._(this.begruendung, this.werkzeug, this._freigaben);

  /// Die bereinigte Begründung ([begruendungAus]).
  final String begruendung;

  /// Das Werkzeug, das aufgerufen wurde.
  final String werkzeug;

  final Freigaben _freigaben;

  /// Wie die Lehrkraft in diesem Aufruf über welche Befundliste entschieden hat.
  final _ausgaenge = <String, CodewarnungAusgang>{};

  /// Wie viele Befundlisten die Lehrkraft in diesem Aufruf freigegeben hat;
  /// die Antwort an die KI nennt es (werkzeug_aufrufe.dart).
  int get erteilt => _ausgaenge.values.where((a) => a == CodewarnungAusgang.erteilt).length;

  int _befunde = 0;

  /// Wie viele Befunde in den freigegebenen Listen standen.
  int get befunde => _befunde;

  static const _schluessel = #codeausnahme;
  static const _sammelSchluessel = #codeausnahmeSammler;

  /// Führt [f] mit einer Codeausnahme aus, die [codeSchranke] im selben Aufruf findet.
  static Future<T> mit<T>(
    String begruendung,
    String werkzeug,
    Freigaben freigaben,
    Future<T> Function(Codeausnahme ausnahme) f,
  ) {
    final a = Codeausnahme._(begruendung, werkzeug, freigaben);
    return runZoned(() => f(a), zoneValues: {_schluessel: a});
  }

  /// Die Codeausnahme des laufenden Aufrufs; null, wenn keine angefordert ist.
  static Codeausnahme? get imAufruf => Zone.current[_schluessel] as Codeausnahme?;

  static const _angebotSchluessel = #codeausnahmeAngeboten;

  /// Führt [f] aus und vermerkt in der Zone, dass das aufgerufene Werkzeug den
  /// Parameter `code_ausnahme` anbietet, auch wenn er nicht gesetzt ist; nur
  /// dann nennt [codeSchranke] ihn in der Abbruchmeldung.
  static Future<T> angeboten<T>(Future<T> Function() f) =>
      runZoned(f, zoneValues: {_angebotSchluessel: true});

  /// Ob das Werkzeug des laufenden Aufrufs `code_ausnahme` anbietet.
  static bool get wirdAngeboten => Zone.current[_angebotSchluessel] == true;

  /// Führt [f] aus und lässt [codeSchranke] darin Befunde nur vormerken, statt
  /// zu fragen; danach stellt es eine einzige Codewarnung mit allen
  /// vorgemerkten Befunden und bricht bei Ablehnung oder ohne Entscheidung ab.
  /// So kann kein vorgemerkter Befund ohne Prüfung durchgehen, und mehrere
  /// Ordner eines Aufrufs (aendern_mehrere) fragen die Lehrkraft nur einmal.
  /// [f] darf nichts an Moodle schreiben: Die Prüfung liegt hinter ihm.
  /// Ohne Codeausnahme im Aufruf bricht [codeSchranke] weiter sofort ab.
  /// [reason], asked after [f], replaces the reason of this exception in that
  /// warning: for one that names what [f] has not dropped.
  static Future<T> sammeln<T>(Future<T> Function() f, {String Function()? reason}) async {
    final sammler = _Sammler();
    final r = await runZoned(f, zoneValues: {_sammelSchluessel: sammler});
    if (sammler.befunde.isNotEmpty) {
      await imAufruf!._pruefen(sammler.befunde,
          sicherung: sammler.sicherung, bindung: sammler.bindung, reason: reason?.call());
    }
    return r;
  }

  /// One item of a [sammeln] that may fail on its own: the findings of [f] join
  /// the collected ones only if it succeeds, so that the code warning names
  /// nothing that is not going to be written.
  static Future<T> nurBeiErfolg<T>(Future<T> Function() f) async {
    final outer = Zone.current[_sammelSchluessel] as _Sammler?;
    if (outer == null) return f();
    final own = _Sammler();
    final r = await runZoned(f, zoneValues: {_sammelSchluessel: own});
    outer.befunde.addAll(own.befunde);
    outer.sicherung = outer.sicherung || own.sicherung;
    outer._bindungen.addAll(own._bindungen);
    return r;
  }

  /// Der Schlüssel einer Befundliste: Regel und Zeile ohne den Ordner davor, damit
  /// derselbe Befund in einem neu gelesenen Ordner (anderer Name) gleich zählt.
  /// Eine [bindung] (etwa die Prüfsumme der geprüften Sicherung) geht davor in den
  /// Schlüssel: Dieselben Zeilen in einem anderen Archiv sind eine neue Frage.
  static String _schluesselVon(List<CodeBefund> b, String bindung) =>
      '$bindung\u0002${([for (final x in b) '${x.regel.name}\u0000${x.ordner.isNotEmpty && x.zeile.startsWith('${x.ordner}/') ? x.zeile.substring(x.ordner.length + 1) : x.zeile}']..sort()).join('\u0001')}';

  Future<void> _pruefen(List<CodeBefund> befunde, {required bool sicherung, String bindung = '', String? reason}) async {
    final s = _schluesselVon(befunde, bindung);
    var ausgang = _ausgaenge[s];
    if (ausgang == null) {
      ausgang = await codewarnungFragen(
        _freigaben,
        Codewarnung(werkzeug: werkzeug, befunde: befunde, begruendung: reason ?? begruendung, sicherung: sicherung),
      );
      _ausgaenge[s] = ausgang;
      if (ausgang == CodewarnungAusgang.erteilt) _befunde += befunde.length;
    }
    final was = befundeZaehlen(befunde);
    switch (ausgang) {
      case CodewarnungAusgang.erteilt:
        return;
      case CodewarnungAusgang.abgelehnt:
        throw CodeGesperrt('Abgelehnt: Die Lehrkraft hat die Codeausnahme nicht erteilt ($was). Nichts geschrieben.');
      case CodewarnungAusgang.verfallen:
        throw CodeGesperrt('Ohne Entscheidung: Die Codeausnahme ist nicht erteilt ($was). Nichts geschrieben.');
    }
  }
}

/// Der Abbruch an der Code-Schranke: ohne Codeausnahme im Aufruf, abgelehnt oder
/// ohne Entscheidung. Es ist eine Ablehnung der App, kein Fehler im Vorgang:
/// Nichts wurde begonnen (Übertragen führt das Ziel als abgelehnt).
class CodeGesperrt extends MoodleFehler {
  CodeGesperrt(super.meldung);
}

/// Die Befunde, die [codeSchranke] innerhalb von [Codeausnahme.sammeln] vormerkt,
/// und die Bindungen, unter denen sie standen.
class _Sammler {
  final befunde = <CodeBefund>[];
  var sicherung = false;
  final _bindungen = <String>{};

  /// Alle vorgemerkten Bindungen zusammen, geordnet; leer, wenn keine vorkam.
  String get bindung => (_bindungen.where((b) => b.isNotEmpty).toList()..sort()).join('\u0003');
}

/// Die Schranke vor jedem Schreibvorgang: Ohne [befunde] geschieht nichts.
/// Sonst bricht sie mit [meldung] ab, außer der Aufruf hat eine Codeausnahme
/// angefordert und die Lehrkraft stimmt in der Codewarnung zu. [sicherung]:
/// Die Befunde stammen aus einer Sicherung und nennen keinen Text. Innerhalb von
/// [Codeausnahme.sammeln] merkt sie die Befunde mit Codeausnahme nur vor.
/// [bindung]: woran die Entscheidung hängt (Prüfsumme der geprüften Sicherung);
/// ein anderes Archiv mit denselben Zeilen fragt neu. Sie erscheint nie in
/// Dialog, Protokoll oder Meldung.
///
/// Rufen nur Schreibwege, und nur bevor etwas an Moodle geht.
Future<void> codeSchranke(
  List<CodeBefund> befunde,
  String Function(List<CodeBefund>) meldung, {
  bool sicherung = false,
  String bindung = '',
}) async {
  if (befunde.isEmpty) return;
  final a = Codeausnahme.imAufruf;
  if (a == null) {
    // Den Hinweis nur dort, wo der Parameter da ist (Hülle in werkzeug_aufrufe.dart).
    throw CodeGesperrt(Codeausnahme.wirdAngeboten ? '${meldung(befunde)}\n$codeAusnahmeHinweis' : meldung(befunde));
  }
  final sammler = Zone.current[Codeausnahme._sammelSchluessel] as _Sammler?;
  if (sammler != null) {
    sammler.befunde.addAll(befunde);
    sammler.sicherung = sammler.sicherung || sicherung;
    sammler._bindungen.add(bindung);
    return;
  }
  await a._pruefen(befunde, sicherung: sicherung, bindung: bindung);
}
