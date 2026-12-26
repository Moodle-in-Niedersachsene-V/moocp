// Lesen, Auswerten und Prüfen von Fortschrittslisten (mod_checklist).

import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../moodle_zugang.dart';
import 'modell.dart';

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
    final iso = (jahr != null && monat != null && tag != null) ? isoDatum(jahr, monat, tag) : null;
    if (iso == null) {
      throw MoodleFehler('Das Bearbeitungsformular enthält kein lesbares Fälligkeitsdatum.');
    }
    faellig = iso;
  }
  return (displaytext: displaytext, faellig: faellig);
}

Future<EintragsFormular> eintragsFormularLesen(
    MoodleZugang moodle, int cmid, String sesskey, int id) async {
  final r = await moodle.lesen(
      '/mod/checklist/edit.php?id=$cmid&sesskey=$sesskey&itemid=$id&action=edititem&editdates=on');
  if (r.status != 200) {
    throw MoodleFehler('Das Bearbeitungsformular für Eintrag $id ließ sich nicht lesen (HTTP ${r.status}).');
  }
  return eintragsFormularAuswerten(r.text);
}

Future<EintragsFormular> eintragsFormularNachSchreibenLesen(
    MoodleZugang moodle, int cmid, String sesskey, int id) async {
  try {
    return await eintragsFormularLesen(moodle, cmid, sesskey, id);
  } catch (x) {
    throw MoodleFehler('Nach dem Schreiben ließ sich Eintrag $id nicht zurücklesen: '
        '${x is MoodleFehler ? x.meldung : '${x.runtimeType}'}');
  }
}

Future<({List<Eintrag> eintraege, bool hatAutomatische})> listeLesen(MoodleZugang moodle, int cmid) async {
  final r = await moodle.lesen('/mod/checklist/edit.php?id=$cmid');
  // Eine Fehlerseite hat keine Einträge und läse sich sonst als leere Liste --
  // nach einem Löschen also als Erfolg.
  if (r.status != 200) throw MoodleFehler('Die Fortschrittsliste cmid $cmid ließ sich nicht lesen (HTTP ${r.status}).');
  final eintraege = eintraegeAuswerten(r.text);
  return (eintraege: eintraege, hatAutomatische: eintraege.any((e) => e.uebernommen));
}

Future<List<Eintrag>> eintraegeLesen(MoodleZugang moodle, int cmid) async => (await listeLesen(moodle, cmid)).eintraege;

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

String listeFormatieren(List<Eintrag> l) => l.isEmpty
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
      '(id „Text" [Zustand] übernommen (Aktivität cmid), ausgeblendet (fällig Datum) -> Link)\n${listeFormatieren(l)}\n'
      'Nur die Einträge und ihr Zustand; wer abgehakt hat, liest die App nicht.';
}

/// Alles an der Liste, was sich vergleichen lässt, samt Reihenfolge.
String eintraegeAbbild(List<Eintrag> l) => jsonEncode([
      for (final e in l)
        [e.id, e.text, e.zustand, e.tiefe, e.link, e.faellig, e.neuesFenster, e.hatKurslink, e.hatGruppierung, e.uebernommen, e.sicht, e.aktivitaet]
    ]);
