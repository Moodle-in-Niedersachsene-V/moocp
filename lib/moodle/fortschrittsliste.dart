// Fortschrittsliste (mod_checklist): Werkzeuge fortschrittsliste_lesen und
// fortschrittsliste_aendern. Nur die EINTRÄGE -- wer abgehakt hat, steht auf
// der Berichtsseite (report.php, gesperrt), und eine Adresse mit studentid ist
// ebenfalls gesperrt.
//
// Gemessen in den Browser-Skills (17.09.2026) und geprüft an der Quelle von
// mod_checklist (locallib.php, renderer.php): Die Eintragsliste steht auf
// /mod/checklist/edit.php. Deren Formulare sind KEINE mforms; neue Einträge
// (action=additem) und geänderte (updateitem, ohne action) gehen per POST.
// Fälligkeitsdaten zeigt edit.php im <span class="checklist-itemdue"> bzw.
// <span class="checklist-itemoverdue"> im Datumsformat strftimedate der Instanz.
// Beim POST ändert mod_checklist duetime nur, wenn editdates=1 gesetzt ist
// (duetime[day/month/year] setzt ein Datum, duetimedisable=1 entfernt es);
// fehlt editdates bei updateitem, bleibt ein vorhandenes Datum unverändert.
// Die übrigen Aktionen sind Links mit sesskey (action=deleteitem,
// moveitemup …) -- Löschen fragt dort NICHT nach, es löscht sofort; die
// Freigabe steht deshalb in der App davor. Moodle nimmt jede Einrücktiefe,
// auch einen Sprung über mehrere Stufen; mehr als eine Stufe unter dem
// Vorgänger ergibt eine unlesbare Liste, deshalb wird darauf begrenzt.
// edit.php beantwortet jede Aktion mit derselben Seite, ob sie gewirkt hat oder
// nicht (mod_checklist, process_edit_actions): Ob Moodle etwas getan hat, sagt
// nur die Liste danach.
//
// Aus Kursaktivitäten übernommene Einträge (autopopulate, #143): Quelltext von
// mod_checklist (renderer.php, locallib.php), auf der Instanz nicht gemessen.
// Sie haben keinen edititem-Link; ihre Nummer steht in jeder Zeile im Link
// action=startadditem, das <label> trägt die Klasse itemauto. Ausblenden und
// Einblenden ist ein Umschalter (deleteitem, für mehrere showhideitems); eine
// ausgeblendete Überschrift schaltet alle Einträge bis zur nächsten
// Überschrift mit. Pflicht und optional wechselt bei ihnen ebenfalls je Aufruf.
// Einträge, deren Aktivität in Moodle verborgen ist, haben keinen Umschalter.

import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'formular_schreiben.dart';
import 'formular_lesen.dart' show Formularziel;
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';

class Eintrag {
  Eintrag(
    this.id,
    this.text,
    this.zustand,
    this.tiefe,
    this.link, [
    this.faellig,
    this.neuesFenster = false,
    this.hatKurslink = false,
    this.hatGruppierung = false,
    this.uebernommen = false,
    this.sicht,
    this.aktivitaet,
  ]);
  final int id;
  final String text;

  /// pflicht, optional, ueberschrift -- abgelesen an den angebotenen Aktionen.
  final String zustand;
  final int tiefe;
  final String? link;

  /// Fälligkeitsdatum als JJJJ-MM-TT (oder Rohanzeige bei unbekanntem Datumsformat).
  final String? faellig;

  /// Link öffnet in neuem Fenster (`target="_blank"` -> `openlinkinnewwindow=1`).
  final bool neuesFenster;

  /// Verknüpfung auf einen Kurs (`linkcourseid`); wird beim Ändern abgelehnt,
  /// weil `updateitem` ohne `linkcourseid` sie zurücksetzt und bei automatischer
  /// Aktualisierung Lernenden-Häkchen löschen kann.
  final bool hatKurslink;

  /// Gruppierung (`groupingid`, sichtbar als `.checklist-groupingname`); wird
  /// beim Ändern abgelehnt, damit sie nicht zurückgesetzt wird.
  final bool hatGruppierung;

  /// Aus einer Kursaktivität übernommen (Klasse `itemauto` am `<label>`).
  final bool uebernommen;

  /// Nur bei übernommenen Einträgen: [sichtSichtbar], [sichtAusgeblendet]
  /// (von Hand in der Liste), [sichtDurchMoodle] (die Aktivität ist in Moodle
  /// verborgen) oder [sichtUnbekannt] (das Symbol ließ sich nicht deuten).
  final String? sicht;

  /// Die Nummer der Aktivität (cmid), soweit der Link sie nennt.
  final int? aktivitaet;

  Eintrag mit({String? zustand, String? sicht}) => Eintrag(id, text, zustand ?? this.zustand, tiefe, link, faellig,
      neuesFenster, hatKurslink, hatGruppierung, uebernommen, sicht ?? this.sicht, aktivitaet);
}

const sichtSichtbar = 'sichtbar';
const sichtAusgeblendet = 'ausgeblendet';
const sichtDurchMoodle = 'durch_moodle_verborgen';
const sichtUnbekannt = 'unbekannt';

/// Aktionen, die Moodle als Link anbietet (gemessen), mit ihrem Namen im Werkzeug.
const Map<String, String> listenAktionen = {
  'loeschen': 'deleteitem',
  'hoch': 'moveitemup',
  'runter': 'moveitemdown',
  'einruecken': 'indentitem',
  'ausruecken': 'unindentitem',
  'pflicht': 'makerequired',
  'optional': 'makeoptional',
  'ueberschrift': 'makeheading',
};

const Map<String, int> _monate = {
  'januar': 1,
  'jan': 1,
  'jänner': 1,
  'jän': 1,
  'january': 1,
  'februar': 2,
  'feb': 2,
  'february': 2,
  'märz': 3,
  'mär': 3,
  'mrz': 3,
  'maerz': 3,
  'march': 3,
  'mar': 3,
  'april': 4,
  'apr': 4,
  'mai': 5,
  'may': 5,
  'juni': 6,
  'jun': 6,
  'june': 6,
  'juli': 7,
  'jul': 7,
  'july': 7,
  'august': 8,
  'aug': 8,
  'september': 9,
  'sep': 9,
  'sept': 9,
  'oktober': 10,
  'okt': 10,
  'october': 10,
  'oct': 10,
  'november': 11,
  'nov': 11,
  'dezember': 12,
  'dez': 12,
  'december': 12,
  'dec': 12,
};

String? _isoDatum(int jahr, int monat, int tag) {
  if (monat < 1 || monat > 12 || tag < 1 || tag > 31) return null;
  final d = DateTime.utc(jahr, monat, tag);
  if (d.year != jahr || d.month != monat || d.day != tag) return null;
  return '${jahr.toString().padLeft(4, '0')}-${monat.toString().padLeft(2, '0')}-${tag.toString().padLeft(2, '0')}';
}

/// Liest ein von Moodle angezeigtes Fälligkeitsdatum (strftimedate, z. B.
/// „15. Mai 2026", „15 May 2026", „15.05.2026", „2026-05-15") und normiert es
/// auf JJJJ-MM-TT. Unbekannte Sprachformate bleiben als getrimmter Rohtext.
String? datumAusAnzeige(String? roh) {
  final s = roh?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
  if (s.isEmpty) return null;
  final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(s);
  if (iso != null) {
    return _isoDatum(int.parse(iso.group(1)!), int.parse(iso.group(2)!), int.parse(iso.group(3)!)) ?? s;
  }
  final punkt = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{4})$').firstMatch(s);
  if (punkt != null) {
    return _isoDatum(int.parse(punkt.group(3)!), int.parse(punkt.group(2)!), int.parse(punkt.group(1)!)) ?? s;
  }
  final dmy = RegExp(r'^(\d{1,2})\.?\s+([A-Za-zÄÖÜäöüß]+)\.?\s+(\d{4})$').firstMatch(s);
  if (dmy != null) {
    final m = _monate[dmy.group(2)!.toLowerCase()];
    if (m != null) {
      return _isoDatum(int.parse(dmy.group(3)!), m, int.parse(dmy.group(1)!)) ?? s;
    }
  }
  final mdy = RegExp(r'^([A-Za-zÄÖÜäöüß]+)\.?\s+(\d{1,2}),?\s+(\d{4})$').firstMatch(s);
  if (mdy != null) {
    final m = _monate[mdy.group(1)!.toLowerCase()];
    if (m != null) {
      return _isoDatum(int.parse(mdy.group(3)!), m, int.parse(mdy.group(2)!)) ?? s;
    }
  }
  return s;
}

typedef _DatumTeile = ({int jahr, int monat, int tag, String iso});

/// Prüft die Eingabe `faellig` einer Aktion: null oder leer bedeutet „kein Datum"
/// (bzw. „Datum entfernen" bei aendern); sonst JJJJ-MM-TT als gültiges Datum.
_DatumTeile? _faelligPruefen(Object? wert) {
  if (wert == null) return null;
  if (wert is! String) throw MoodleFehler('faellig „$wert" ist kein Datum der Form JJJJ-MM-TT.');
  final s = wert.trim();
  if (s.isEmpty) return null;
  final m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(s);
  if (m == null) throw MoodleFehler('faellig „$s" ist kein Datum der Form JJJJ-MM-TT.');
  final jahr = int.parse(m.group(1)!);
  final monat = int.parse(m.group(2)!);
  final tag = int.parse(m.group(3)!);
  final iso = _isoDatum(jahr, monat, tag);
  if (iso == null) throw MoodleFehler('faellig „$s" ist kein gültiges Kalenderdatum.');
  return (jahr: jahr, monat: monat, tag: tag, iso: iso);
}

List<MapEntry<String, String>> _datumFelder(Map<String, Object?> a, {required bool istNeu}) {
  if (!a.containsKey('faellig')) return const [];
  final d = _faelligPruefen(a['faellig']);
  if (d == null) {
    return istNeu ? const [] : const [MapEntry('editdates', '1'), MapEntry('duetimedisable', '1')];
  }
  return [
    const MapEntry('editdates', '1'),
    MapEntry('duetime[day]', '${d.tag}'),
    MapEntry('duetime[month]', '${d.monat}'),
    MapEntry('duetime[year]', '${d.jahr}'),
  ];
}

final _isoMuster = RegExp(r'^\d{4}-\d{2}-\d{2}$');
bool _istIsoDatum(String? s) => s != null && _isoMuster.hasMatch(s);

final _schemaMuster = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');

/// Normiert einen Link wie `mod_checklist::validate_links`: trimmt Leerraum,
/// liefert `null` bei leerem Wert und stellt `http://` voran, wenn kein
/// Schema (`scheme://`) angegeben ist.
String? linkNormalisieren(String? roh) {
  final s = roh?.trim() ?? '';
  if (s.isEmpty) return null;
  if (_schemaMuster.hasMatch(s)) return s;
  return 'http://$s';
}

typedef EintragsFormular = ({String displaytext, String? faellig});

/// Liest den exakten Rohtext (`displaytext`) und das sprachunabhängige
/// numerische Fälligkeitsdatum (`JJJJ-MM-TT` oder null) aus dem
/// Bearbeitungsformular eines Eintrags (`action=edititem&editdates=on`).
/// Wirft [MoodleFehler], wenn kein eindeutiges Updateformular oder kein
/// lesbares Datumsformular vorliegt.
EintragsFormular eintragsFormularAuswerten(String seite) {
  final d = html_parser.parse(seite);
  final forms = d
      .querySelectorAll('form')
      .where((f) => f.querySelector('input[name="updateitem"]') != null)
      .toList();
  if (forms.length != 1) {
    throw MoodleFehler('Das Bearbeitungsformular enthält kein eindeutiges Updateformular.');
  }
  final form = forms.single;
  final textFelder = form
      .querySelectorAll('input[name="displaytext"]')
      .where((e) => e.id != 'additembox')
      .toList();
  if (textFelder.length != 1) {
    throw MoodleFehler('Das Bearbeitungsformular enthält kein eindeutiges Updatefeld displaytext.');
  }
  final textFeld = textFelder.single;
  final displaytext = textFeld.attributes['value'] ?? '';
  final String? faellig;
  final deaktiviert = form.querySelector('input[name="duetimedisable"]');
  if (deaktiviert != null && deaktiviert.attributes.containsKey('checked')) {
    faellig = null;
  } else {
    int? gewaehlt(String name) {
      final select = form.querySelector('select[name="$name"]');
      if (select == null) return null;
      final opt = select.querySelector('option[selected]');
      if (opt == null) return null;
      return int.tryParse(opt.attributes['value'] ?? opt.text.trim());
    }

    final jahr = gewaehlt('duetime[year]');
    final monat = gewaehlt('duetime[month]');
    final tag = gewaehlt('duetime[day]');
    final iso = (jahr != null && monat != null && tag != null) ? _isoDatum(jahr, monat, tag) : null;
    if (iso == null) {
      throw MoodleFehler('Das Bearbeitungsformular enthält kein lesbares Fälligkeitsdatum.');
    }
    faellig = iso;
  }
  return (displaytext: displaytext, faellig: faellig);
}

Future<EintragsFormular> _eintragsFormularLesen(
    MoodleZugang moodle, int cmid, String sesskey, int id) async {
  final r = await moodle.lesen(
      '/mod/checklist/edit.php?id=$cmid&sesskey=$sesskey&itemid=$id&action=edititem&editdates=on');
  if (r.status != 200) {
    throw MoodleFehler('Das Bearbeitungsformular für Eintrag $id ließ sich nicht lesen (HTTP ${r.status}).');
  }
  return eintragsFormularAuswerten(r.text);
}

Future<EintragsFormular> _eintragsFormularNachSchreibenLesen(
    MoodleZugang moodle, int cmid, String sesskey, int id) async {
  try {
    return await _eintragsFormularLesen(moodle, cmid, sesskey, id);
  } catch (x) {
    throw MoodleFehler('Nach dem Schreiben ließ sich Eintrag $id nicht zurücklesen: '
        '${x is MoodleFehler ? x.meldung : '${x.runtimeType}'}');
  }
}

Future<({List<Eintrag> eintraege, bool hatAutomatische})> _listeLesen(MoodleZugang moodle, int cmid) async {
  final r = await moodle.lesen('/mod/checklist/edit.php?id=$cmid');
  // Eine Fehlerseite hat keine Einträge und läse sich sonst als leere Liste --
  // nach einem Löschen also als Erfolg.
  if (r.status != 200) throw MoodleFehler('Die Fortschrittsliste cmid $cmid ließ sich nicht lesen (HTTP ${r.status}).');
  final eintraege = eintraegeAuswerten(r.text);
  return (eintraege: eintraege, hatAutomatische: eintraege.any((e) => e.uebernommen));
}

Future<List<Eintrag>> eintraegeLesen(MoodleZugang moodle, int cmid) async => (await _listeLesen(moodle, cmid)).eintraege;

/// Ob die Liste Einträge hat, die aus Kursaktivitäten übernommen sind
/// (autopopulate).
bool hatAutomatischeEintraege(String seite) => eintraegeAuswerten(seite).any((e) => e.uebernommen);

bool _inListe(dom.Element z) {
  for (var e = z.parent; e != null; e = e.parent) {
    if (e.localName == 'ol' && e.classes.contains('checklist')) return true;
  }
  return false;
}

final _zeilenLink = 'a[href*="action=edititem"], a[href*="action=startadditem"]';
final _aktivitaetMuster = RegExp(r'/mod/[a-z0-9_]+/view\.php\?id=(\d+)');

/// Die Sichtbarkeit eines übernommenen Eintrags am Symbol des Umschalters
/// (Font Awesome: `fa-eye` zeigt „ausblenden", `fa-eye-slash` zeigt
/// „einblenden"; ältere Themes `t/hide` und `t/show`). Ohne Umschalter ist die
/// Aktivität in Moodle verborgen.
String _sichtAblesen(dom.Element z) {
  final umschalter = z.querySelector('a[href*="action=deleteitem"]');
  if (umschalter == null) return sichtDurchMoodle;
  final symbol = umschalter.innerHtml;
  if (symbol.contains('fa-eye-slash') || symbol.contains('t/show')) return sichtAusgeblendet;
  if (symbol.contains('fa-eye') || symbol.contains('t/hide')) return sichtSichtbar;
  return sichtUnbekannt;
}

/// Pflicht, optional oder Überschrift: meist am angebotenen Wechsel. Ohne
/// Wechsel (Überschrift, ausgeblendeter Pflichteintrag) am Kästchen davor.
String _zustandAblesen(dom.Element z, List<String?> aktionen) {
  if (aktionen.contains('makeoptional')) return 'pflicht';
  if (aktionen.contains('makeheading')) return 'optional';
  if (aktionen.contains('makerequired')) return 'ueberschrift';
  if (z.querySelector('label.itemheading') != null) return 'ueberschrift';
  final symbol = z.querySelector('img')?.attributes['src'] ?? '';
  if (symbol.contains('no_box')) return 'ueberschrift';
  if (symbol.contains('tick_box')) return 'pflicht';
  if (symbol.contains('empty_box')) return 'optional';
  return '?';
}

/// Die Einträge aus der Seite edit.php, eigene und aus Aktivitäten übernommene.
/// Eine Zeile, deren Nummer sich nicht lesen lässt, bricht ab: Eine Liste, der
/// Einträge fehlen, soll nicht als vollständig gelten.
List<Eintrag> eintraegeAuswerten(String seite) {
  final d = html_parser.parse(seite);
  final aus = <Eintrag>[];
  for (final z in d.querySelectorAll('li')) {
    if (z.classes.contains('checklist-edititem')) continue;
    final nummer = z.querySelector(_zeilenLink);
    if (nummer == null) {
      if (z.querySelector('label') != null && _inListe(z)) {
        throw MoodleFehler('Die Fortschrittsliste ließ sich nicht vollständig lesen: Bei einem Eintrag fehlt die Nummer.');
      }
      continue;
    }
    final eigen = Uri.parse(nummer.attributes['href'] ?? '').queryParameters;
    final id = int.tryParse(eigen['itemid'] ?? '');
    if (id == null) throw MoodleFehler('Die Fortschrittsliste ließ sich nicht vollständig lesen: Eine Nummer ist keine Zahl.');
    final aktionen = [
      for (final x in z.querySelectorAll('a[href*="action="]')) Uri.parse(x.attributes['href'] ?? '').queryParameters['action']
    ];
    // Der Text steht im <label>; li.text nähme die Aktionslinks mit.
    final beschriftung = z.querySelectorAll('label').where((l) => l.text.trim().isNotEmpty).firstOrNull;
    final text = (beschriftung?.text ?? z.text).replaceAll(RegExp(r'\s+'), ' ').trim();
    final uebernommen = beschriftung?.classes.contains('itemauto') ?? false;
    final linkEl = z
        .querySelectorAll('a[href]')
        .where((x) => !RegExp(r'[?&]action=').hasMatch(x.attributes['href'] ?? ''))
        .firstOrNull;
    final link = linkEl?.attributes['href'];
    final neuesFenster = linkEl?.attributes['target'] == '_blank';
    final hatKurslink = linkEl != null &&
        RegExp(r'/course/view\.php\?id=\d+(?:$|&)').hasMatch(link ?? '') &&
        !neuesFenster &&
        !linkEl.innerHtml.contains('follow_link') &&
        (linkEl.innerHtml.contains('i/course') ||
            linkEl.innerHtml.contains('fa-graduation-cap') ||
            linkEl.querySelector('img, i, svg') != null);
    final hatGruppierung = z.querySelector('.checklist-groupingname') != null;
    final faellig = datumAusAnzeige(z.querySelector('.checklist-itemdue, .checklist-itemoverdue')?.text);
    // Jede Stufe ist ein weiteres <ol class="checklist"> um das <li>; das
    // äußerste trägt zusätzlich checklist-extendedit, und dort hört die
    // Zählung auf -- es zählt also schon nicht mit (gemessen 17.09.2026).
    var tiefe = 0;
    for (var e = z.parent; e != null && !e.classes.contains('checklist-extendedit'); e = e.parent) {
      if (e.localName == 'ol' && e.classes.contains('checklist')) tiefe++;
    }
    aus.add(Eintrag(
      id,
      text,
      _zustandAblesen(z, aktionen),
      tiefe,
      link,
      faellig,
      neuesFenster,
      hatKurslink,
      hatGruppierung,
      uebernommen,
      uebernommen ? _sichtAblesen(z) : null,
      uebernommen && link != null ? int.tryParse(_aktivitaetMuster.firstMatch(link)?.group(1) ?? '') : null,
    ));
  }
  return aus;
}

/// Rückleseprobe einer Listenaktion: Hat sich am Eintrag geändert, was die
/// Aktion ändern soll? Moodle antwortet auf jeden Aufruf mit derselben Seite,
/// auch wenn nichts geschehen ist.
String listenaktionPruefen(String art, int id, List<Eintrag> vorher, List<Eintrag> nachher) {
  final v = vorher.where((e) => e.id == id).firstOrNull;
  final n = nachher.where((e) => e.id == id).firstOrNull;
  if (art == 'loeschen') return n == null ? 'gelöscht' : 'NOCH DA';
  if (v == null || n == null) return 'NICHT GEFUNDEN';
  final ok = switch (art) {
    'einruecken' => n.tiefe == v.tiefe + 1,
    'ausruecken' => n.tiefe == v.tiefe - 1,
    'hoch' => nachher.indexOf(n) < vorher.indexOf(v),
    'runter' => nachher.indexOf(n) > vorher.indexOf(v),
    'pflicht' => n.zustand == 'pflicht',
    'optional' => n.zustand == 'optional',
    'ueberschrift' => n.zustand == 'ueberschrift',
    _ => false,
  };
  if (ok) return 'ausgeführt';
  return switch (art) {
    'einruecken' || 'ausruecken' => 'NICHT ausgeführt (Tiefe ${v.tiefe} -> ${n.tiefe})',
    'hoch' || 'runter' => 'NICHT ausgeführt (Position ${vorher.indexOf(v) + 1} -> ${nachher.indexOf(n) + 1})',
    _ => 'NICHT ausgeführt (Zustand ${v.zustand} -> ${n.zustand})',
  };
}

/// Die Art, die ein neuer Eintrag bekommen soll (`zustand`), oder null für
/// die Vorgabe. Unbekanntes bricht ab, bevor gefragt wird.
String? _neuerZustand(Map<String, Object?> a) {
  final z = a['zustand'];
  if (z == null) return null;
  if (z is! String || !const {'pflicht', 'optional', 'ueberschrift'}.contains(z)) {
    throw MoodleFehler('zustand „$z" gibt es nicht. Möglich: pflicht, optional, ueberschrift.');
  }
  return z;
}

String _herkunft(Eintrag e) {
  if (!e.uebernommen) return '';
  final zustand = switch (e.sicht) {
    sichtAusgeblendet => ', ausgeblendet',
    sichtDurchMoodle => ', durch Moodle verborgen (Aktivität in Moodle verborgen)',
    sichtUnbekannt => ', Sichtbarkeit nicht erkennbar',
    _ => '',
  };
  return ' übernommen${e.aktivitaet == null ? '' : ' (Aktivität ${e.aktivitaet})'}$zustand';
}

String _liste(List<Eintrag> l) => l.isEmpty
    ? '  (keine Einträge)'
    : [
        for (final e in l)
          '  ${'  ' * e.tiefe}${e.id} „${e.text}" [${e.zustand}]${_herkunft(e)}'
              '${e.faellig == null ? '' : ' (fällig ${e.faellig})'}'
              '${e.link == null ? '' : ' -> ${e.link}'}',
      ].join('\n');

Future<String> fortschrittslisteLesen(MoodleZugang moodle, int cmid) async {
  final l = await eintraegeLesen(moodle, cmid);
  final uebernommen = l.where((e) => e.uebernommen).length;
  return 'Fortschrittsliste cmid $cmid: ${l.length} Einträge'
      '${uebernommen == 0 ? '' : ', davon $uebernommen aus Kursaktivitäten übernommen'} '
      '(id „Text" [Zustand] übernommen (Aktivität cmid), ausgeblendet (fällig Datum) -> Link)\n${_liste(l)}\n'
      'Nur die Einträge und ihr Zustand; wer abgehakt hat, liest die App nicht.';
}

/// Alles an der Liste, was sich vergleichen lässt, samt Reihenfolge.
String _abbild(List<Eintrag> l) => jsonEncode([
      for (final e in l)
        [e.id, e.text, e.zustand, e.tiefe, e.link, e.faellig, e.neuesFenster, e.hatKurslink, e.hatGruppierung, e.uebernommen, e.sicht, e.aktivitaet]
    ]);

/// Sendet genau eine Anfrage und liest die Liste danach. Scheitert das Lesen,
/// ist der Ausgang unklar, gleich woran: Die Anfrage ist schon draußen.
Future<(Antwort, List<Eintrag>)> _sendenUndLesen(
    MoodleZugang moodle, int cmid, Future<Antwort> Function() senden) async {
  final antwort = await senden();
  // Auch ein schon sichtbarer Eintrag belegt bei HTTP 500 keinen abgeschlossenen
  // Auftrag. Vor weiteren Teilschritten stoppen; der Schreibvorgang liest zurück.
  if (antwort.status >= 500) throw MoodleFehler('Moodle antwortete beim Ändern der Liste mit HTTP ${antwort.status}.');
  try {
    return (antwort, await eintraegeLesen(moodle, cmid));
  } catch (x) {
    // Auch SitzungAbgelaufen und SchutzPruefung sind hier Rücklesefehler.
    // Der Schreibausgang bleibt offen (E37). Eine Übergabe nach E34 kann
    // diesen bereits gesendeten Schritt nicht fortsetzen.
    throw MoodleFehler('Nach dem Schreiben ließ sich die Liste nicht lesen: '
        '${x is MoodleFehler ? x.meldung : '${x.runtimeType}'}');
  }
}

/// Der Fehler einer Anfrage, nach der die Liste aussieht wie davor: Moodle hat
/// geantwortet und nichts getan. Ab HTTP 500 kann das Speichern noch laufen.
MoodleFehler _ohneWirkung(Antwort a) {
  final meldung = 'Moodle hat die Liste nicht geändert (HTTP ${a.status}).';
  return a.status >= 500 ? MoodleFehler(meldung) : FormularAbgelehnt(meldung);
}

typedef _Listenstand = ({
  Formular einstellungen,
  List<Eintrag> eintraege,
  bool hatAutomatische,
  Map<int, EintragsFormular> rohEintraege,
});

/// Ein Block ist ein Eintrag samt allen unmittelbar folgenden tiefer
/// eingerückten Einträgen.
({int start, int ende}) _blockBereich(List<Eintrag> l, int index) {
  final tiefe = l[index].tiefe;
  var ende = index;
  while (ende + 1 < l.length && l[ende + 1].tiefe > tiefe) {
    ende++;
  }
  return (start: index, ende: ende);
}

typedef _BlockZug = ({
  List<int> blockIds,
  String richtung,
  int schritte,
  List<int> sollIds,
});

/// Plant eine Blockverschiebung (`vor` oder `nach`) auf der aktuellen Liste.
/// `nach` setzt den Block hinter den gesamten Zielblock, damit kein Block
/// zerrissen wird.
_BlockZug _blockPlanen(List<Eintrag> l, Map<String, Object?> a) {
  final hatVor = a.containsKey('vor') && a['vor'] != null;
  final hatNach = a.containsKey('nach') && a['nach'] != null;
  if (hatVor == hatNach) {
    throw MoodleFehler('block_verschieben braucht genau eines von vor oder nach.');
  }
  final start = l.indexWhere((e) => '${e.id}' == '${a['eintrag']}');
  if (start < 0) throw MoodleFehler('Eintrag ${a['eintrag']} gibt es nicht.');
  final block = _blockBereich(l, start);
  final zielWert = hatVor ? a['vor'] : a['nach'];
  final zielIndex = l.indexWhere((e) => '${e.id}' == '$zielWert');
  if (zielIndex < 0) throw MoodleFehler('Zieleintrag $zielWert gibt es nicht.');
  if (zielIndex >= block.start && zielIndex <= block.ende) {
    throw MoodleFehler('Zieleintrag $zielWert liegt innerhalb des verschobenen Blocks.');
  }
  final ids = [for (final e in l) e.id];
  final blockIds = ids.sublist(block.start, block.ende + 1);
  final String richtung;
  final int schritte;
  if (hatVor) {
    if (zielIndex < block.start) {
      richtung = 'hoch';
      schritte = block.start - zielIndex;
    } else {
      richtung = 'runter';
      schritte = zielIndex - 1 - block.ende;
    }
  } else {
    final zielBlock = _blockBereich(l, zielIndex);
    if (zielBlock.ende < block.start) {
      richtung = 'hoch';
      schritte = block.start - (zielBlock.ende + 1);
    } else {
      richtung = 'runter';
      schritte = zielBlock.ende - block.ende;
    }
  }
  final sollIds = [...ids];
  final neuStart = schritte == 0
      ? block.start
      : (richtung == 'hoch' ? block.start - schritte : block.start + schritte);
  if (schritte > 0) {
    sollIds.removeRange(block.start, block.ende + 1);
    sollIds.insertAll(neuStart, blockIds);
    final nachId = {for (final e in l) e.id: e};
    final kopf = nachId[blockIds.first]!;
    if (neuStart == 0 && kopf.tiefe > 0) {
      throw MoodleFehler('Block „${kopf.text}" (Tiefe ${kopf.tiefe}) kann nicht an den Anfang der Liste verschoben werden.');
    }
    if (neuStart > 0) {
      final vor = nachId[sollIds[neuStart - 1]]!;
      if (kopf.tiefe > vor.tiefe + 1) {
        throw MoodleFehler(
          'Block „${kopf.text}" (Tiefe ${kopf.tiefe}) wäre mehr als eine Stufe tiefer als der neue Vorgänger „${vor.text}" (Tiefe ${vor.tiefe}).',
        );
      }
    }
    final nachBlock = neuStart + blockIds.length;
    if (nachBlock < sollIds.length) {
      final dahinter = nachId[sollIds[nachBlock]]!;
      if (dahinter.tiefe > kopf.tiefe) {
        throw MoodleFehler(
          'Verschieben würde einen fremden Block zerreißen: „${dahinter.text}" (Tiefe ${dahinter.tiefe}) läge danach unter „${kopf.text}" (Tiefe ${kopf.tiefe}).',
        );
      }
    }
  }
  return (blockIds: blockIds, richtung: richtung, schritte: schritte, sollIds: sollIds);
}

/// Was sich an einem aus einer Aktivität übernommenen Eintrag ändern lässt:
/// ausblenden, einblenden, pflicht, optional. Alles andere weist Moodle ab oder
/// würde die Verknüpfung zur Aktivität lösen.
void _uebernommenPruefen(Eintrag e, String art) {
  if (!e.uebernommen) return;
  final name = 'Eintrag ${e.id} („${e.text}")';
  switch (art) {
    case 'pflicht' || 'optional':
      if (e.sicht == sichtDurchMoodle) {
        throw MoodleFehler('$name ist ausgeblendet, weil die Aktivität in Moodle verborgen ist; '
            'daran ändert moocp hier nichts.');
      }
      if (e.zustand == '?') {
        throw MoodleFehler('Bei $name ließ sich nicht erkennen, ob er Pflicht oder optional ist.');
      }
      if (e.zustand == art) return;
      if (e.zustand == 'ueberschrift') {
        throw MoodleFehler('$name ist eine Überschrift aus dem Kurs und bleibt eine Überschrift.');
      }
      if (e.zustand == 'pflicht' && e.sicht != sichtSichtbar) {
        throw MoodleFehler('$name ist ausgeblendet; Moodle bietet dort keinen Wechsel an. '
            'Erst einblenden (art einblenden), dann optional setzen.');
      }
    case 'loeschen':
      throw MoodleFehler('$name stammt aus einer Kursaktivität und lässt sich nicht löschen. '
          'Aus der Liste nehmen geht mit art ausblenden; die Aktivität im Kurs bleibt dabei unverändert.');
    default:
      throw MoodleFehler('$name stammt aus einer Kursaktivität. Für solche Einträge gibt es nur ausblenden, '
          'einblenden, pflicht und optional.');
  }
}

typedef _SichtPlan = ({
  List<int> senden,
  Map<int, String> soll,
  List<Eintrag> gewaehlt,
  List<Eintrag> mitbetroffen,
});

/// Plant ausblenden oder einblenden gebündelt: Moodle schaltet je Nummer um, und
/// eine Überschrift nimmt die Einträge bis zur nächsten Überschrift mit. Steht sie
/// schon im Ziel, werden ihre abweichenden Einträge einzeln gesendet. Es wird
/// nur gesendet, was vom Ziel abweicht -- in der Reihenfolge der Liste, wie
/// Moodle sie abarbeitet --, und der erwartete Stand jedes Eintrags nachgerechnet.
_SichtPlan _sichtPlanen(List<Eintrag> l, Map<String, Object?> a) {
  final ausblenden = a['art'] == 'ausblenden';
  final roh = a['eintraege'] ?? a['eintrag'];
  final nummern = roh is List ? roh : [roh];
  if (roh == null || nummern.isEmpty) throw MoodleFehler('${a['art']} braucht eintraege: die Nummern der Einträge.');
  final gewaehlt = <Eintrag>[];
  for (final n in nummern) {
    final e = l.where((x) => '${x.id}' == '$n').firstOrNull ?? (throw MoodleFehler('Eintrag $n gibt es nicht.'));
    if (gewaehlt.contains(e)) continue;
    if (!e.uebernommen) {
      throw MoodleFehler('Eintrag ${e.id} („${e.text}") ist ein eigener Eintrag der Liste; '
          'ausblenden gibt es nur für Einträge aus Kursaktivitäten. Eigene Einträge löscht art loeschen.');
    }
    if (e.sicht == sichtDurchMoodle) {
      throw MoodleFehler('Eintrag ${e.id} („${e.text}") ist ausgeblendet, weil die Aktivität in Moodle verborgen ist; '
          'daran ändert moocp hier nichts.');
    }
    if (e.sicht == sichtUnbekannt) {
      throw MoodleFehler('Bei Eintrag ${e.id} („${e.text}") ließ sich nicht erkennen, ob er ausgeblendet ist.');
    }
    gewaehlt.add(e);
  }
  final ziel = ausblenden ? sichtAusgeblendet : sichtSichtbar;
  final soll = {for (final e in l) e.id: e.sicht ?? ''};
  final senden = <int>[];
  for (final e in l.where(gewaehlt.contains)) {
    final umschalten = soll[e.id] != ziel;
    if (umschalten) {
      soll[e.id] = ziel;
      senden.add(e.id);
    }
    if (e.zustand != 'ueberschrift') continue;
    for (final x in l.skipWhile((y) => y != e).skip(1)) {
      if (x.zustand == 'ueberschrift') break;
      if (!x.uebernommen || soll[x.id] != (ausblenden ? sichtSichtbar : sichtAusgeblendet)) continue;
      soll[x.id] = ziel;
      // Ohne Umschalten der Überschrift nimmt Moodle nichts mit.
      if (!umschalten) senden.add(x.id);
    }
  }
  final mitbetroffen = [
    for (final e in l)
      if (e.uebernommen && soll[e.id] != e.sicht && !gewaehlt.contains(e)) e,
  ];
  return (senden: senden, soll: soll, gewaehlt: gewaehlt, mitbetroffen: mitbetroffen);
}

/// Der Stand der Liste, den ein Plan erwartet.
List<Eintrag> _sichtErwartet(List<Eintrag> l, _SichtPlan plan) => [
      for (final e in l) e.uebernommen ? e.mit(sicht: plan.soll[e.id] ?? e.sicht ?? sichtUnbekannt) : e,
    ];

/// Der Stand, den die folgende Aktion desselben Aufrufs vorfindet -- soweit er
/// Freigabetext und Vorprüfungen berührt: Sichtbarkeit, Art und Löschen.
List<Eintrag> _vorschau(List<Eintrag> l, Map<String, Object?> a) {
  bool ziel(Eintrag e) => '${e.id}' == '${a['eintrag']}';
  return switch (a['art']) {
    'ausblenden' || 'einblenden' => _sichtErwartet(l, _sichtPlanen(l, a)),
    final String art when art == 'pflicht' || art == 'optional' || art == 'ueberschrift' => [
        for (final e in l) ziel(e) ? e.mit(zustand: art) : e,
      ],
    'loeschen' => [
        for (final e in l)
          if (!ziel(e)) e,
      ],
    _ => l,
  };
}

String _sichtPunkt(List<Eintrag> l, Map<String, Object?> a) {
  final plan = _sichtPlanen(l, a);
  final ausblenden = a['art'] == 'ausblenden';
  String namen(Iterable<Eintrag> es) => es.map((e) => '„${e.text}"').join(', ');
  return [
    '${ausblenden ? 'Aus der Liste ausblenden' : 'In der Liste einblenden'}: ${namen(plan.gewaehlt)} '
        '(die Aktivitäten im Kurs und ihre Abschlussverknüpfung bleiben unverändert)',
    if (plan.mitbetroffen.isNotEmpty)
      'Mitbetroffen, weil eine Überschrift ihre Einträge mitnimmt: ${namen(plan.mitbetroffen)}',
    if (plan.senden.isEmpty) 'Schon so: nichts zu ändern',
    'Moodle berechnet danach die Wertung der Liste neu',
  ].join('\n  ');
}

void _aenderbarPruefen(Eintrag alt) {
  _uebernommenPruefen(alt, 'aendern');
  if (alt.hatKurslink || alt.hatGruppierung) {
    throw MoodleFehler(
      'Eintrag ${alt.id} („${alt.text}") hat eine Kursverknüpfung oder Gruppierung; '
      'Ändern über moocp wird abgelehnt, damit diese Einstellung und der Lernfortschritt erhalten bleiben.',
    );
  }
}

String _aendernText(Eintrag alt, Map<String, Object?> a) {
  if (!a.containsKey('text') || a['text'] == null) return alt.text;
  final t = a['text'];
  if (t is! String || t.trim().isEmpty) {
    throw MoodleFehler('text darf beim Ändern nicht leer sein.');
  }
  return t;
}

String _aendernPunkt(Eintrag alt, Map<String, Object?> a) {
  _aenderbarPruefen(alt);
  final altName = alt.text;
  final teile = <String>[];
  if (a.containsKey('text') && a['text'] != null) {
    final t = a['text'];
    if (t is! String || t.trim().isEmpty) {
      throw MoodleFehler('text darf beim Ändern nicht leer sein.');
    }
    teile.add('wird „$t"');
  }
  if (a.containsKey('faellig')) {
    final d = _faelligPruefen(a['faellig']);
    teile.add(d == null ? 'Fälligkeitsdatum entfernen' : 'fällig ${d.iso}');
  }
  if (a.containsKey('link')) {
    final link = '${a['link'] ?? ''}'.trim();
    teile.add(link.isEmpty ? 'Link entfernen' : 'Link $link');
  }
  return teile.isEmpty ? '„$altName" unverändert' : '„$altName": ${teile.join(', ')}';
}

Future<String> fortschrittslisteAendern(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required String name, required List<Map<String, Object?>> aktionen}) async {
  if (aktionen.isEmpty) throw MoodleFehler('Keine Aktionen angegeben.');
  final zeilen = <String>[];
  // Je Aktion, was an ihr abweicht; null heißt zurückgelesen und wie geplant.
  // Was gar nicht an die Reihe kam, bleibt „nicht bestätigt".
  final offen = List<String?>.generate(aktionen.length, (i) => 'Aktion ${i + 1}: nicht bestätigt');
  List<Eintrag>? zuletzt;

  String text(List<Eintrag> l, Object? id) =>
      l.where((e) => '${e.id}' == '$id').firstOrNull?.text ?? '(Eintrag $id gibt es nicht!)';

  String beschreibung(List<Eintrag> l, Map<String, Object?> a) => switch (a['art']) {
        'neu' => 'neu „${a['text']}"',
        _ => '${a['art']} ${a['eintrag']} („${text(l, a['eintrag'])}")',
      };

  Eintrag vorhanden(List<Eintrag> l, Object? id) =>
      l.where((e) => '${e.id}' == '$id').firstOrNull ?? (throw MoodleFehler('Eintrag $id gibt es nicht.'));

  Future<Future<void> Function()> vorbereiten(int i, Schreibaktion aktion) async {
    final a = aktionen[i];
    final s = await moodle.sesskey();
    final gelesen = await _listeLesen(moodle, cmid);
    final jetzt = gelesen.eintraege;
    Future<Antwort> aktionslink(int id, String art) =>
        moodle.aufrufen('/mod/checklist/edit.php?id=$cmid&sesskey=$s&itemid=$id&action=${listenAktionen[art]}');

    /// Hält die Abweichung fest und stoppt die Liste der Aktionen.
    void urteil(bool ok, String zeile, Antwort antwort, List<Eintrag> davor, List<Eintrag> danach) {
      zeilen.add(zeile);
      offen[i] = ok ? null : zeile;
      if (ok) return;
      if (_abbild(davor) == _abbild(danach)) throw _ohneWirkung(antwort);
      aktion.teilweise = true;
      // Bei einem Serverfehler ab HTTP 500 kann die Anfrage trotz des
      // abweichenden Zwischenstands noch wirken (E37).
      throw antwort.status >= 500 ? MoodleFehler(zeile) : FormularAbgelehnt(zeile);
    }

    switch (a['art']) {
      case 'neu':
        final hoechstens = jetzt.isEmpty ? 0 : jetzt.last.tiefe + 1;
        final tiefe = ((a['tiefe'] as num?)?.toInt() ?? 0).clamp(0, hoechstens);
        final datum = a.containsKey('faellig') ? _faelligPruefen(a['faellig']) : null;
        final datumFelder = _datumFelder(a, istNeu: true);
        final rohLink = '${a['link'] ?? ''}'.trim();
        final sollLink = linkNormalisieren(rohLink);
        return () async {
          final (antwort, nach) = await _sendenUndLesen(
              moodle,
              cmid,
              () => moodle.senden('/mod/checklist/edit.php', [
                    MapEntry('id', '$cmid'),
                    MapEntry('sesskey', s),
                    const MapEntry('action', 'additem'),
                    MapEntry('indent', '$tiefe'),
                    MapEntry('displaytext', '${a['text']}'),
                    MapEntry('linkurl', rohLink),
                    ...datumFelder,
                    const MapEntry('additem', '1'),
                  ]));
          final neu = nach.where((e) => !jetzt.any((v) => v.id == e.id)).toList();
          var tatsaechlichFaellig = neu.length == 1 ? neu.single.faellig : null;
          if (datum != null &&
              neu.length == 1 &&
              tatsaechlichFaellig != null &&
              tatsaechlichFaellig != datum.iso &&
              !_istIsoDatum(tatsaechlichFaellig)) {
            final nachFormular = await _eintragsFormularNachSchreibenLesen(moodle, cmid, s, neu.single.id);
            tatsaechlichFaellig = nachFormular.faellig;
          }
          final faelligOk = datum == null || (neu.length == 1 && tatsaechlichFaellig == datum.iso);
          final linkOk = neu.length == 1 && neu.single.link == sollLink;
          final ok = neu.length == 1 && faelligOk && linkOk;
          final abweichungen = <String>[
            if (!faelligOk) 'Fälligkeitsdatum abweichend (${tatsaechlichFaellig ?? 'keines'} statt ${datum.iso})',
            if (neu.length == 1 && !linkOk) 'Link abweichend (${neu.single.link ?? 'keiner'} statt ${sollLink ?? 'keiner'})',
          ];
          final hinweis = neu.length != 1
              ? 'NICHT eindeutig angekommen'
              : ok
                  ? 'id ${neu.single.id}, Tiefe ${neu.single.tiefe}${datum == null ? '' : ', fällig ${datum.iso}'}'
                  : 'id ${neu.single.id}, ${abweichungen.join('; ')}';
          urteil(ok, 'Neu „${a['text']}": $hinweis', antwort, jetzt, nach);
          aktion.teilweise = true;
          // Die Art setzt Moodle nicht beim Anlegen, sondern über dieselbe
          // Aktion wie bei einem vorhandenen Eintrag -- jetzt, wo die id
          // bekannt ist. So braucht eine Liste mit Überschriften keinen
          // zweiten Aufruf und keine zweite Freigabe.
          final zustand = _neuerZustand(a);
          if (zustand == null || neu.single.zustand == zustand) return;
          final id = neu.single.id;
          offen[i] = '$zustand $id: nicht bestätigt';
          final (antwort2, danach) = await _sendenUndLesen(moodle, cmid, () => aktionslink(id, zustand));
          final r = listenaktionPruefen(zustand, id, nach, danach);
          urteil(r == 'ausgeführt', '$zustand $id: $r', antwort2, nach, danach);
        };
      case 'aendern':
        final alt = vorhanden(jetzt, a['eintrag']);
        _aenderbarPruefen(alt);
        final ohneText = !a.containsKey('text') || a['text'] == null;
        final ohneFaellig = !a.containsKey('faellig');
        final brauchtVorherFormular =
            ohneText || (ohneFaellig && alt.faellig != null && !_istIsoDatum(alt.faellig));
        final vorherFormular =
            brauchtVorherFormular ? await _eintragsFormularLesen(moodle, cmid, s, alt.id) : null;
        final neuText = ohneText ? vorherFormular!.displaytext : _aendernText(alt, a);
        final hatLink = a.containsKey('link');
        final neuLink = (hatLink ? '${a['link'] ?? ''}' : alt.link ?? '').trim();
        final sollLink = hatLink ? linkNormalisieren(neuLink) : alt.link;
        final sollNeuesFenster = alt.neuesFenster && sollLink != null;
        final datumFelder = _datumFelder(a, istNeu: false);
        final sollFaellig = a.containsKey('faellig')
            ? _faelligPruefen(a['faellig'])?.iso
            : (vorherFormular != null ? vorherFormular.faellig : alt.faellig);
        return () async {
          final (antwort, nach) = await _sendenUndLesen(
              moodle,
              cmid,
              () => moodle.senden('/mod/checklist/edit.php', [
                    MapEntry('id', '$cmid'),
                    MapEntry('itemid', '${alt.id}'),
                    MapEntry('sesskey', s),
                    MapEntry('displaytext', neuText),
                    MapEntry('linkurl', neuLink),
                    if (sollNeuesFenster) const MapEntry('openlinkinnewwindow', '1'),
                    ...datumFelder,
                    const MapEntry('updateitem', '1'),
                  ]));
          final danach = nach.where((e) => e.id == alt.id).firstOrNull;
          final brauchtNachFormular = danach != null &&
              (ohneText ||
                  (danach.faellig != sollFaellig &&
                      danach.faellig != null &&
                      !_istIsoDatum(danach.faellig)));
          final nachFormular = brauchtNachFormular
              ? await _eintragsFormularNachSchreibenLesen(moodle, cmid, s, alt.id)
              : null;
          final textOk = danach != null &&
              (ohneText ? nachFormular!.displaytext == neuText : danach.text == nameNormal(neuText));
          final faelligOk = danach != null &&
              (danach.faellig == sollFaellig ||
                  (nachFormular != null && nachFormular.faellig == sollFaellig));
          final linkOk = danach != null && danach.link == sollLink;
          final fensterOk = danach != null && danach.neuesFenster == sollNeuesFenster;
          final abweichungen = <String>[
            if (danach == null)
              'Eintrag nicht mehr vorhanden'
            else ...[
              if (!textOk)
                'Text abweichend (${ohneText ? nachFormular!.displaytext : danach.text} statt ${ohneText ? neuText : nameNormal(neuText)})',
              if (!faelligOk)
                'Fälligkeitsdatum abweichend (${nachFormular?.faellig ?? danach.faellig ?? 'keines'} statt ${sollFaellig ?? 'keines'})',
              if (!linkOk) 'Link abweichend (${danach.link ?? 'keiner'} statt ${sollLink ?? 'keiner'})',
              if (!fensterOk)
                'Neues Fenster abweichend (${danach.neuesFenster ? 'ja' : 'nein'} statt ${sollNeuesFenster ? 'ja' : 'nein'})',
            ],
          ];
          final ok = abweichungen.isEmpty;
          urteil(
            ok,
            'Eintrag ${alt.id}: ${ok ? 'geändert' : 'NICHT wie gewünscht (${abweichungen.join('; ')})'}',
            antwort,
            jetzt,
            nach,
          );
        };
      case 'ausblenden' || 'einblenden':
        final plan = _sichtPlanen(jetzt, a);
        final ausblenden = a['art'] == 'ausblenden';
        return () async {
          if (plan.senden.isEmpty) {
            zeilen.add('${a['art']}: schon so, nichts gesendet');
            offen[i] = null;
            return;
          }
          // Ein Aufruf für alle: Moodle schaltet je Nummer um (showhideitems).
          final (antwort, nach) = await _sendenUndLesen(
              moodle,
              cmid,
              () => moodle.senden('/mod/checklist/edit.php', [
                    MapEntry('id', '$cmid'),
                    MapEntry('sesskey', s),
                    for (final id in plan.senden) MapEntry('items[$id]', '$id'),
                    const MapEntry('showhideitems', '1'),
                  ]));
          final erwartet = _sichtErwartet(jetzt, plan);
          final abweichungen = <String>[
            for (final e in nach)
              if (e.uebernommen && plan.soll[e.id] != null && e.sicht != plan.soll[e.id])
                'Eintrag ${e.id} („${e.text}"): ${e.sicht} statt ${plan.soll[e.id]}',
          ];
          final ok = abweichungen.isEmpty && _abbild(nach) == _abbild(erwartet);
          final umfang = '${plan.senden.length} ${plan.senden.length == 1 ? 'Eintrag' : 'Einträge'}'
              '${plan.mitbetroffen.isEmpty ? '' : ', mitbetroffen ${plan.mitbetroffen.length}'}';
          urteil(
            ok,
            ok
                ? '${ausblenden ? 'ausgeblendet' : 'eingeblendet'}: $umfang'
                : '${a['art']} NICHT wie gewünscht (${abweichungen.isEmpty ? 'die Liste weicht sonst ab' : abweichungen.join('; ')})',
            antwort,
            jetzt,
            nach,
          );
        };
      case 'block_verschieben':
        if (gelesen.hatAutomatische) {
          throw MoodleFehler(
            'Blockverschieben ist in Fortschrittslisten mit automatisch übernommenen Kursaktivitäten '
            '(autopopulate) nicht möglich.',
          );
        }
        final zug = _blockPlanen(jetzt, a);
        return () async {
          if (zug.schritte == 0) {
            zeilen.add('Block ${zug.blockIds.first} (${zug.blockIds.length}): bereits an Zielposition');
            offen[i] = null;
            return;
          }
          // mod_checklist bietet per HTTP nur Einzelschritte (moveitemup /
          // moveitemdown) und erhält dabei alle IDs und den Lernfortschritt.
          // Nach oben: vom ersten zum letzten Eintrag; nach unten: umgekehrt.
          final reihenfolge = zug.richtung == 'hoch' ? zug.blockIds : zug.blockIds.reversed.toList();
          var aktuell = jetzt;
          late Antwort letzteAntwort;
          for (final id in reihenfolge) {
            for (var schritt = 0; schritt < zug.schritte; schritt++) {
              final posVor = aktuell.indexWhere((e) => e.id == id);
              final antwort = await aktionslink(id, zug.richtung);
              letzteAntwort = antwort;
              if (antwort.status >= 500) {
                throw MoodleFehler('Moodle antwortete beim Verschieben des Blocks mit HTTP ${antwort.status}.');
              }
              Future<List<Eintrag>> frischLesen() async {
                try {
                  return await eintraegeLesen(moodle, cmid);
                } catch (x) {
                  throw MoodleFehler('Nach dem Verschieben ließ sich die Liste nicht lesen: '
                      '${x is MoodleFehler ? x.meldung : '${x.runtimeType}'}');
                }
              }

              final List<Eintrag> danach =
                  antwort.status == 200 ? eintraegeAuswerten(antwort.text) : await frischLesen();
              final zielPos = zug.richtung == 'hoch' ? posVor - 1 : posVor + 1;
              final erwartet = [...aktuell];
              if (posVor >= 0 && zielPos >= 0 && zielPos < erwartet.length) {
                erwartet.insert(zielPos, erwartet.removeAt(posVor));
              }
              final schrittOk = posVor >= 0 &&
                  zielPos >= 0 &&
                  zielPos < aktuell.length &&
                  _abbild(danach) == _abbild(erwartet);
              if (!schrittOk) {
                final frisch = antwort.status == 200 ? await frischLesen() : danach;
                final posNach = frisch.indexWhere((e) => e.id == id);
                urteil(
                  false,
                  'Block ${zug.blockIds.first}: Schritt für Eintrag $id abweichend '
                      '(Position ${posVor + 1} -> ${posNach + 1})',
                  antwort,
                  jetzt,
                  frisch,
                );
              }
              aktion.teilweise = true;
              aktuell = danach;
            }
          }
          final ({List<Eintrag> eintraege, bool hatAutomatische}) nachStand;
          try {
            nachStand = await _listeLesen(moodle, cmid);
          } catch (x) {
            throw MoodleFehler('Nach dem Verschieben ließ sich die Liste nicht lesen: '
                '${x is MoodleFehler ? x.meldung : '${x.runtimeType}'}');
          }
          final nach = nachStand.eintraege;
          final sollListe = [for (final id in zug.sollIds) jetzt.firstWhere((e) => e.id == id)];
          final ok = !nachStand.hatAutomatische && _abbild(nach) == _abbild(sollListe);
          urteil(
            ok,
            'Block ${zug.blockIds.first} (${zug.blockIds.length} '
                '${zug.blockIds.length == 1 ? 'Eintrag' : 'Einträge'}): '
                '${ok ? 'verschoben' : 'Stand nach dem Verschieben NICHT wie geplant'}',
            letzteAntwort,
            jetzt,
            nach,
          );
        };
      default:
        final art = '${a['art']}';
        final ziel = vorhanden(jetzt, a['eintrag']);
        final id = ziel.id;
        _uebernommenPruefen(ziel, art);
        // Bei übernommenen Einträgen wechselt Moodle bei jedem Aufruf: nur senden,
        // wenn der Eintrag noch nicht im Zielzustand ist.
        if (ziel.uebernommen && ziel.zustand == art) {
          return () async {
            zeilen.add('$art $id: schon so, nichts gesendet');
            offen[i] = null;
          };
        }
        return () async {
          final (antwort, nach) = await _sendenUndLesen(moodle, cmid, () => aktionslink(id, art));
          final r = listenaktionPruefen(art, id, jetzt, nach);
          urteil(r == 'ausgeführt' || r == 'gelöscht', '$art $id: $r', antwort, jetzt, nach);
        };
    }
  }

  Schreibaktion listenaktion(List<Eintrag> eintraege, int i, Map<String, Object?> a) {
    late final Schreibaktion aktion;
    aktion = Schreibaktion(beschreibung(eintraege, a), () => vorbereiten(i, aktion));
    return aktion;
  }

  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Listenstand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.einstellungen.name, was: 'cmid $cmid'),
      lesen: () async {
        final liste = await _listeLesen(moodle, cmid);
        final rohIds = <int>{};
        for (final a in aktionen) {
          if (a['art'] != 'aendern') continue;
          final alt = liste.eintraege.where((e) => '${e.id}' == '${a['eintrag']}').firstOrNull;
          if (alt == null) continue;
          final ohneText = !a.containsKey('text') || a['text'] == null;
          final ohneFaellig = !a.containsKey('faellig');
          if (ohneText || (ohneFaellig && alt.faellig != null && !_istIsoDatum(alt.faellig))) {
            rohIds.add(alt.id);
          }
        }
        final rohEintraege = <int, EintragsFormular>{};
        if (rohIds.isNotEmpty) {
          final s = await moodle.sesskey();
          for (final id in rohIds) {
            rohEintraege[id] = await _eintragsFormularLesen(moodle, cmid, s, id);
          }
        }
        return (
          einstellungen: await formularHolen(moodle, '/course/modedit.php?update=$cmid'),
          eintraege: liste.eintraege,
          hatAutomatische: liste.hatAutomatische,
          rohEintraege: rohEintraege,
        );
      },
      // Die ganze Liste: Position und Einrücktiefe eines Schritts hängen an den
      // Nachbarn; bei aendern ohne text/ISO-Datum auch die Rohwerte im Formular.
      stand: (s) => {
        'eintraege': _abbild(s.eintraege),
        'hatAutomatische': '${s.hatAutomatische}',
        if (s.rohEintraege.isNotEmpty)
          'rohEintraege': jsonEncode({
            for (final e in s.rohEintraege.entries) '${e.key}': [e.value.displaytext, e.value.faellig],
          }),
      },
      zielstand: (_) => {'aktionen': jsonEncode(aktionen)},
      anfrage: (s) async {
        final kurs = s.einstellungen.kurs;
        final blockAnzahl = aktionen.where((a) => a['art'] == 'block_verschieben').length;
        if (blockAnzahl > 0) {
          const strukturAktionen = {'neu', 'loeschen', 'hoch', 'runter', 'einruecken', 'ausruecken'};
          if (blockAnzahl > 1 || aktionen.any((a) => strukturAktionen.contains(a['art']))) {
            throw MoodleFehler(
              'block_verschieben lässt sich nicht mit weiteren Strukturänderungen (neu, loeschen, hoch, runter, '
              'einruecken, ausruecken oder einem zweiten block_verschieben) im selben Aufruf kombinieren.',
            );
          }
        }
        final geloescht = <int>{};
        var vorschau = s.eintraege;
        Eintrag zielPruefen(Object? id) {
          final e = vorhanden(s.eintraege, id);
          if (geloescht.contains(e.id)) {
            throw MoodleFehler('Eintrag ${e.id} wird bereits durch eine frühere Aktion im selben Aufruf gelöscht.');
          }
          return vorhanden(vorschau, id);
        }

        final punkte = <String>[
          'Fortschrittsliste „${s.einstellungen.name}" (cmid $cmid'
              '${kurs == null ? '' : ', ${await kursBezeichnung(moodle, kurs)}'})',
        ];
        for (final a in aktionen) {
          punkte.add(switch (a['art']) {
              'neu' => () {
                  final d = a.containsKey('faellig') ? _faelligPruefen(a['faellig']) : null;
                  final z = _neuerZustand(a);
                  final linkText = '${a['link'] ?? ''}'.trim();
                  return 'Neuer Eintrag „${a['text']}"'
                      '${linkText.isEmpty ? '' : ' mit Link $linkText'}'
                      '${d == null ? '' : ' (fällig ${d.iso})'}'
                      '${z == null ? '' : ' ($z)'}';
                }(),
              'aendern' => _aendernPunkt(zielPruefen(a['eintrag']), a),
              'ausblenden' || 'einblenden' => _sichtPunkt(vorschau, a),
              'block_verschieben' => () {
                  if (s.hatAutomatische) {
                    throw MoodleFehler(
                      'Blockverschieben ist in Fortschrittslisten mit automatisch übernommenen Kursaktivitäten '
                      '(autopopulate) nicht möglich.',
                    );
                  }
                  final zug = _blockPlanen(s.eintraege, a);
                  final hatVor = a.containsKey('vor') && a['vor'] != null;
                  final ziel = text(s.eintraege, hatVor ? a['vor'] : a['nach']);
                  final n = zug.blockIds.length;
                  return 'Block „${text(s.eintraege, a['eintrag'])}" ($n ${n == 1 ? 'Eintrag' : 'Einträge'}) '
                      '${hatVor ? 'vor' : 'nach'} „$ziel" verschieben';
                }(),
              final String art when listenAktionen.containsKey(art) => () {
                  final e = zielPruefen(a['eintrag']);
                  _uebernommenPruefen(e, art);
                  if (art == 'loeschen') geloescht.add(e.id);
                  return e.uebernommen
                      ? '$art: „${e.text}" (aus einer Kursaktivität übernommen; Moodle berechnet danach die Wertung der Liste neu)'
                      : '$art: „${e.text}"';
                }(),
              _ => throw MoodleFehler(
                  'Unbekannte Aktion „${a['art']}". Möglich: neu, aendern, block_verschieben, ausblenden, einblenden, ${listenAktionen.keys.join(", ")}.'),
          });
          vorschau = _vorschau(vorschau, a);
        }
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [kurs], loescht: [for (final id in geloescht) vorhanden(s.eintraege, id).text]),
            titel: 'Fortschrittsliste ändern?',
            punkte: punkte,
            vergleich: const [],
            knopf: 'Ändern',
            ab: blockAnzahl > 0 || aktionen.any((a) => a['art'] == 'ausblenden' || a['art'] == 'einblenden')
                ? Bestaetigungen.mittel
                : await fuellenAb(moodle, kurs, [cmid]));
      },
      aktionen: (s) => [
        for (final (i, a) in aktionen.indexed)
          listenaktion(s.eintraege, i, a),
      ],
      pruefen: (_) async {
        zuletzt = await eintraegeLesen(moodle, cmid);
        return Rueckprobe(abweichungen: [...offen.nonNulls]);
      },
      meldung: (_, wieGeplant) => 'Fortschrittsliste cmid $cmid ${wieGeplant ? 'geändert' : 'nicht wie geplant'}.',
      nachsatz: (_) => [
        ...zeilen,
        if (zuletzt case final l?) '\nJetzt:\n${_liste(l)}',
      ].join('\n'),
    ),
  );
  return ergebnis.text;
}
