// Wiki (mod_wiki): Werkzeuge wiki_lesen, wikiseite_schreiben,
// wikiseite_loeschen, und die Ansicht für bildschirmfoto. Nur ein
// GEMEINSAMES Wiki ohne Gruppen: Die Seiten sind Kursinhalt, den alle
// schreiben. WER was schrieb, steht im Verlauf, in den Kommentaren und in
// zwei Ansichten der Wiki-Struktur (map.php option=1 und 6) -- alles
// gesperrt. Nicht angefasst werden:
//   - ein persönliches Wiki: Es besteht aus Nutzerdaten; seine Adressen
//     tragen uid=<userid> bzw. groupanduser=<groupid>-<userid>, die
//     Sperrliste greift;
//   - ein Wiki nach Gruppen: Jede Gruppe hat eigene Seiten, geschrieben von
//     ihren Mitgliedern, und welche davon view.php?id zeigt, hängt an der
//     zuletzt gewählten Gruppe -- Lesen träfe Gruppenarbeit, Schreiben eine
//     zufällige Gruppe.
// Erkannt an zwei Stellen (siehe [wikiTypPruefen], [wikiAnsichtSperre]).
//
// Gemessen in den Browser-Skills (22.09.2026): Die Webservices mod_wiki_*
// sind auf der Instanz nicht für AJAX freigeschaltet. Es bleiben die Seiten:
//   view.php?id=<cmid>       Startseite, oder das Erstellformular, wenn keine da
//   view.php?pageid=<n>      eine Seite; Inhalt in .generalbox .no-overflow
//   map.php?pageid&option=5  Seitenliste
//   create.php?swid&title&action=new -> Formular -> edit.php?pageid
//                            (festes Format: schon der GET legt die Seite an und
//                            leitet auf edit.php weiter, ohne Formular; #287)
//   edit.php?pageid=<n>      Bearbeitungsformular; der Speichern-Knopf heißt
//                            editoption und trägt den LOKALISIERTEN Text
//   admin.php?…&delete=<n>   löscht SOFORT, ohne Rückfrage
// edit.php setzt beim Abruf eine Bearbeitungssperre für die angemeldete
// Person, die erst beim Speichern fällt. Deshalb wird zum LESEN nie edit.php
// geholt, und zum Schreiben erst nach der Freigabe.
//
// Verweise: a.wiki_newentry ist ein nie angelegter Titel (harmlos, bietet das
// Anlegen an). a[href*=pageid=] auf eine GELÖSCHTE Seite führt zu HTTP 404,
// bis Moodle den Seitenaufbau neu berechnet (bei der Messung nach einigen
// Minuten) -- Moodles „Verwaiste Seiten“ zeigt das nicht an.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../freigabe.dart';
import 'auswertung.dart' show dateiname, kurz;
import 'codeausnahme.dart';
import 'elemente.dart';
import 'formeln.dart';
import 'formular.dart';
import 'instanzadresse.dart';
import 'kurs.dart';
import 'lokale_datei.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'zeilenvergleich.dart';
import 'schreibdatensatz.dart';
import 'formular_transport.dart';

class WikiSeite {
  WikiSeite(this.id, this.titel);
  final int id;
  final String titel;
  String html = '';
  String text = '';
  List<String> fehlend = [];
  List<(int, String)> verweise = [];

  /// Eingebundene Dateien der Ablage des Wikis: Name -> Moodle-Pfad in der
  /// Ansicht (`/pluginfile.php/ctx/mod_wiki/attachments/swid/name`).
  Map<String, String> dateipfade = {};
}

final RegExp _ablagePfad = RegExp(r'^/pluginfile\.php/(\d+)/mod_wiki/attachments/(\d+)/[^?#]+');

/// Die Dateien der Wiki-Ablage, die [box] (der Inhalt einer Ansicht) einbindet:
/// Name -> Moodle-Pfad, aufgelöst gegen die Antwort [r] (E40). Adressen
/// anderswo (fremde Seiten, andere Ablagen) zählen nicht; ist die [swid] des
/// Wikis bekannt, zählt nur seine Ablage.
Map<String, String> _ablageDateien(dom.Element box, Antwort r, {int? swid}) {
  final aus = <String, String>{};
  for (final e in box.querySelectorAll('[src], [href]')) {
    for (final attr in const ['src', 'href']) {
      final roh = e.attributes[attr];
      if (roh == null || !roh.contains('/pluginfile.php/')) continue;
      final pfad = r.moodlePfadVon(roh);
      final treffer = pfad == null ? null : _ablagePfad.firstMatch(pfad);
      if (pfad != null && treffer != null && (swid == null || treffer.group(2) == '$swid')) {
        aus.putIfAbsent(dateiname(pfad), () => pfad);
      }
    }
  }
  return aus;
}

class Wiki {
  Wiki(this.cmid, this.startId, this.swid, this.startTitel, this.seiten);
  final int cmid;
  final int? startId;
  final int? swid;

  /// Ohne Startseite: der Titel, den die erste Seite haben muss.
  final String? startTitel;
  final List<WikiSeite> seiten;
}

int? _pageid(String? href) => int.tryParse(RegExp(r'pageid=(\d+)').firstMatch(href ?? '')?.group(1) ?? '');

const String _persoenlich = 'Das ist ein persönliches Wiki: Jede Seite gehört einer Person. Die App liest und '
    'schreibt dort nichts -- nur die Einstellungen (aktivitaet_lesen).';
const String _gruppen = 'Das Wiki ist nach Gruppen getrennt: Jede Gruppe hat eigene Seiten, die ihre Mitglieder '
    'schreiben. Die App liest und schreibt dort nichts -- nur die Einstellungen (aktivitaet_lesen).';
const String _gruppenmodus = 'Das Wiki steht im Gruppenmodus: Hat der Kurs Gruppen, hat jede Gruppe eigene Seiten, '
    'die ihre Mitglieder schreiben. Die App liest und schreibt dort nichts -- nur die Einstellungen '
    '(aktivitaet_lesen). Arbeiten lässt sich daran erst, wenn der Gruppenmodus auf „Keine Gruppen“ steht.';

/// Erste Stelle: Typ und Gruppenmodus aus dem Einstellungsformular (modedit).
/// Den Typ zeigt Moodle nach dem Anlegen als gesperrte Auswahl (disabled,
/// mod/wiki/mod_form.php); gesendet wird sie nicht, deshalb steht der Wert
/// nur im DOM. Gilt unabhängig von Gruppen und Rechten -- anders als die
/// Auswahl in der Ansicht. Der Gruppenmodus sperrt hier schon, auch in einem
/// Kurs ohne Gruppen: Ist das Wiki noch leer, zeigt view.php das
/// Anlegeformular statt der Auswahl über dem Wiki, [wikiAnsichtSperre] sieht
/// dann nichts, und die erste Seite landete bei einer Gruppe (gemessen).
/// Erzwingt der Kurs den Gruppenmodus, steht er als verstecktes Feld da.
void wikiTypPruefen(Formular einstellungen, int cmid) {
  if (einstellungen.modul != 'wiki') throw MoodleFehler('cmid $cmid ist kein Wiki.');
  final typ = einstellungen.form.querySelector('select[name="wikimode"] option[selected]')?.attributes['value'];
  if (typ == 'individual') throw MoodleFehler(_persoenlich);
  if (typ != 'collaborative') {
    throw MoodleFehler('Der Typ des Wikis cmid $cmid ist nicht zu erkennen -- die App fasst nur ein gemeinsames '
        'Wiki an.');
  }
  final gruppen = einstellungen.form.querySelector('select[name="groupmode"] option[selected]')?.attributes['value'] ??
      einstellungen.form.querySelector('input[name="groupmode"]')?.attributes['value'];
  if (gruppen != null && gruppen != '0') throw MoodleFehler(_gruppenmodus);
}

/// Zweite Stelle, als zweite Sicherung: die Auswahl, die Moodle über einem
/// Wiki zeigt (mod/wiki/renderer.php, wiki_print_subwiki_selector): eine
/// Person (uid, mit Gruppen groupanduser) oder eine Gruppe (group). Moodle
/// zeigt sie nur, wenn es Gruppen gibt bzw. das Konto alle Wikis verwalten
/// darf, und nicht über dem Anlegeformular eines leeren Wikis. Gibt die
/// Meldung zurück oder null.
String? wikiAnsichtSperre(dom.Document ansicht) {
  if (ansicht.querySelector('#region-main select[name="uid"], #region-main select[name="groupanduser"]') != null) {
    return _persoenlich;
  }
  if (ansicht.querySelector('#region-main select[name="group"]') != null) return _gruppen;
  return null;
}

/// Eine Seite des Wikis. Eine Fehlerseite ist kein leeres Wiki: Ohne diese
/// Prüfung hieße es „gibt es nicht“, und eine Rückleseprobe fände eine Seite
/// gelöscht, die nur nicht zu lesen war.
Future<Antwort> _wikiAbruf(MoodleZugang moodle, String pfad) async {
  final r = await moodle.lesen(pfad);
  if (r.status != 200) throw MoodleFehler('Das Wiki ließ sich nicht lesen (HTTP ${r.status}).');
  return r;
}

/// Ob jede Zeile der Tabelle [t] eine Zeile der Seitenliste sein kann
/// (print_page_list_content): ein Buchstabe als bloßer Text oder eine Zelle,
/// die nur einen Link enthält. Mindestens eine Buchstabenzeile muss da sein.
/// Setzt ein automatisch verlinkender Filter (bei `filterall`) einen Link in
/// einen Seitentitel, stehen zwei Links in der Zeile: Dann gilt die Liste als
/// nicht lesbar. Weitere Links zuzulassen hieße, auch die Aktualisierten
/// Seiten anzunehmen.
bool _seitenlistenZeilen(dom.Element t) {
  final zellen = t.querySelectorAll('tbody > tr > td');
  var buchstabe = false;
  for (final z in zellen) {
    final text = z.nodes.whereType<dom.Text>().every((n) => n.text.trim().isEmpty);
    if (z.children.isEmpty && z.text.trim().isNotEmpty) {
      buchstabe = true;
    } else if (!(text && z.children.length == 1 && z.children.single.localName == 'a')) {
      return false;
    }
  }
  return buchstabe;
}

Future<Wiki> _wiki(MoodleZugang moodle, int cmid, {bool mitInhalt = false, Formular? einstellungen}) async {
  wikiTypPruefen(einstellungen ?? await formularHolen(moodle, '/course/modedit.php?update=$cmid'), cmid);
  final r = await _wikiAbruf(moodle, '/mod/wiki/view.php?id=$cmid');
  final d = html_parser.parse(r.text);
  final sperre = wikiAnsichtSperre(d);
  if (sperre != null) throw MoodleFehler(sperre);
  final erstell = d.querySelectorAll('form').where((f) => f.querySelector('[name="pagetitle"]') != null).firstOrNull;
  final start = _pageid(d.querySelector('#region-main a[href*="pageid="]')?.attributes['href']);
  var swid = int.tryParse(d.querySelector('input[name="subwikiid"]')?.attributes['value'] ?? '') ??
      int.tryParse(RegExp(r'swid=(\d+)').firstMatch(r.text)?.group(1) ?? '');
  final seiten = <WikiSeite>[];
  if (start != null && erstell == null) {
    final liste = await _wikiAbruf(moodle, '/mod/wiki/map.php?pageid=$start&option=5');
    final m = html_parser.parse(liste.text);
    // mod/wiki/pagelib.php, print_page_list_content: Kopf und eine Zeile
    // pro Buchstabe oder Seite. Die Navigation außerhalb der Tabelle zählt nicht.
    // Die anderen Ansichten von map.php haben dieselbe Tabellenform, zeigen
    // aber nur einen Teil der Seiten und taugen nicht als Löschbeleg, vor allem
    // „Aktualisierte Seiten“ (option=6). Welche Ansicht kommt, entscheidet nur
    // `option`; das Hilfesymbol im Kopf trägt keine Adresse und der Kopftext
    // hängt an der Sprache. Darum zählt die Tabelle nur, wenn die Antwort von
    // map.php mit option=5 stammt und jede Zeile so gebaut ist wie in der
    // Seitenliste: ein Buchstabe als bloßer Text oder genau ein Link. Die
    // Aktualisierten Seiten haben Datumsüberschriften und Benutzerbilder.
    final ort = Uri.tryParse(liste.pfad);
    final tabelle = ort?.path == '/mod/wiki/map.php' && ort?.queryParameters['option'] == '5'
        ? m
            .querySelectorAll('#region-main table.generalbox.table')
            .where((t) => t.querySelectorAll('thead > tr > th').length == 1 && _seitenlistenZeilen(t))
            .singleOrNull
        : null;
    final ansicht = liste.adresse.resolve('view.php');
    for (final a in tabelle?.querySelectorAll('tbody > tr > td > a[href]') ?? const <dom.Element>[]) {
      final href = Uri.tryParse(a.attributes['href']!);
      if (href == null) continue;
      final url = liste.adresse.resolveUri(href);
      if (url != ansicht.replace(query: url.query)) continue;
      final id = int.tryParse(url.queryParameters['pageid'] ?? '');
      if (id != null && !seiten.any((s) => s.id == id)) seiten.add(WikiSeite(id, a.text.trim()));
    }
    if (!seiten.any((s) => s.id == start)) {
      throw MoodleFehler('Die Seitenliste des Wikis cmid $cmid ließ sich nicht lesen.');
    }
  }
  if (mitInhalt) {
    for (final s in seiten) {
      final antwort = await _wikiAbruf(moodle, '/mod/wiki/view.php?pageid=${s.id}');
      final v = html_parser.parse(antwort.text);
      swid ??= int.tryParse(RegExp(r'swid=(\d+)').firstMatch(v.outerHtml)?.group(1) ?? '');
      final box = v.querySelector('#region-main .generalbox .no-overflow');
      if (box == null) continue;
      // Inhaltsverzeichnis, [Bearbeiten]-Links und Anker sind Dekoration der Ansicht.
      for (final e in box.querySelectorAll('.wiki-toc, a.wiki_edit_section, a[name^="toc-"]')) {
        e.remove();
      }
      s.fehlend = [for (final a in box.querySelectorAll('a.wiki_newentry')) a.text.trim()];
      s.verweise = [
        for (final a in box.querySelectorAll('a[href*="pageid="]'))
          if (_pageid(a.attributes['href']) != null) (_pageid(a.attributes['href'])!, a.text.trim())
      ];
      s.dateipfade = _ablageDateien(box, antwort);
      s.html = box.innerHtml.trim();
      s.text = box.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    // Die swid steht erst fest, wenn eine Ansicht sie genannt hat; erst dann
    // lässt sich die Ablage dieses Wikis von der eines anderen trennen.
    if (swid != null) {
      for (final s in seiten) {
        s.dateipfade.removeWhere((_, pfad) => _ablagePfad.firstMatch(pfad)?.group(2) != '$swid');
      }
    }
  }
  return Wiki(cmid, erstell == null ? start : null, swid,
      erstell?.querySelector('[name="pagetitle"]')?.attributes['value'], seiten);
}

/// Für bildschirmfoto: dieselben Prüfungen wie beim Lesen, dann die Adresse
/// der Ansicht -- die Startseite oder [seite], wenn sie zu DIESEM Wiki gehört
/// (sonst ließe sich über die cmid eines gemeinsamen Wikis die Seite eines
/// anderen zeigen).
Future<String> wikiAnsicht(MoodleZugang moodle, int cmid, Formular einstellungen, {int? seite}) async {
  final w = await _wiki(moodle, cmid, einstellungen: einstellungen);
  if (w.seiten.isEmpty) throw MoodleFehler('Das Wiki cmid $cmid hat noch keine Seiten.');
  if (seite != null && !w.seiten.any((s) => s.id == seite)) {
    throw MoodleFehler('Seite $seite gehört nicht zum Wiki cmid $cmid -- seine Seiten nennt wiki_lesen.');
  }
  return '/mod/wiki/view.php?pageid=${seite ?? w.startId ?? w.seiten.first.id}';
}

Future<String> wikiLesen(MoodleZugang moodle, int cmid, String arbeitsordner) async {
  final w = await _wiki(moodle, cmid, mitInhalt: true);
  if (w.seiten.isEmpty) {
    return 'Wiki cmid $cmid hat noch keine Seiten. Die erste Seite muss „${w.startTitel ?? 'Startseite'}“ heißen '
        '(Einstellung des Wikis) -- anlegen mit wikiseite_schreiben.';
  }
  final ordner = Directory(p.join(arbeitsordner, 'wiki-$cmid'));
  if (await ordner.exists()) await ordner.delete(recursive: true);
  await ordner.create(recursive: true);
  final bekannt = {for (final s in w.seiten) s.id: s.titel};
  final tot = <String>[], fehlend = <String>[];
  final eingehend = <int, int>{};
  for (final s in w.seiten) {
    await File(p.join(ordner.path, 'seite-${s.id}.html')).writeAsString(s.html, encoding: utf8);
    for (final (id, text) in s.verweise) {
      if (bekannt.containsKey(id)) {
        eingehend[id] = (eingehend[id] ?? 0) + 1;
      } else {
        tot.add('„${s.titel}“ -> „$text“ (Seite $id gelöscht)');
      }
    }
    fehlend.addAll([for (final t in s.fehlend) '„${s.titel}“ -> „$t“']);
  }
  final verwaist = [for (final s in w.seiten) if (s.id != w.startId && !eingehend.containsKey(s.id)) '„${s.titel}“'];
  final b = StringBuffer('Wiki cmid $cmid: ${w.seiten.length} Seiten, gelesen nach ${ordner.path} '
      '(seite-<pageid>.html: die Ansicht, Verweise als Links; zum Schreiben [[Titel]] für Verweise)\n');
  for (final s in w.seiten) {
    b.writeln('  ${s.id} „${s.titel}“${s.id == w.startId ? ' (Startseite)' : ''}: ${s.text.length} Zeichen -- '
        '${s.text.length > 100 ? '${s.text.substring(0, 100)}…' : s.text}');
  }
  if (tot.isNotEmpty) b.writeln('Tote Verweise (führen zu HTTP 404): ${tot.join('; ')}');
  if (fehlend.isNotEmpty) b.writeln('Verweise auf nie angelegte Seiten: ${fehlend.join('; ')}');
  if (verwaist.isNotEmpty) b.writeln('Verwaist (niemand verweist darauf): ${verwaist.join(', ')}');
  return b.toString();
}

String _norm(String html) =>
    (html_parser.parseFragment(html.replaceAll('[[', '').replaceAll(']]', '')).text ?? '').replaceAll(RegExp(r'\s+'), '');

/// Der Inhalt einer Seite, wie view.php ihn zeigt, ohne die Dekoration der
/// Ansicht, und die Dateien der Ablage, die er einbindet. Eine leere Seite hat
/// den Rahmen .generalbox ohne .no-overflow (wiki_print_page_content:
/// format_text lässt bei leerem Text nichts zurück). Fehlt auch der Rahmen, ist
/// das keine Ansicht der Seite.
Future<({String html, Map<String, String> dateipfade})> _ansichtsInhalt(MoodleZugang moodle, int pageid, {int? swid}) async {
  final antwort = await _wikiAbruf(moodle, '/mod/wiki/view.php?pageid=$pageid');
  final v = html_parser.parse(antwort.text);
  if (v.querySelector('#region-main .generalbox') == null) {
    throw MoodleFehler('Die Ansicht der Seite $pageid ließ sich nicht lesen.');
  }
  final box = v.querySelector('#region-main .generalbox .no-overflow');
  for (final e in box?.querySelectorAll('.wiki-toc, a.wiki_edit_section, a[name^="toc-"]') ?? const <dom.Element>[]) {
    e.remove();
  }
  return (html: box?.innerHtml ?? '', dateipfade: box == null ? const <String, String>{} : _ablageDateien(box, antwort, swid: swid));
}

/// Tags, die Moodle beim Anzeigen entfernen kann, wenn der Filter sie nicht
/// kennt.
const _medienTags = ['img', 'iframe', 'video', 'audio', 'source', 'picture', 'object', 'embed'];

/// Was [html] an Medien einbindet, das die Ansicht [ansicht] nicht mehr zeigt:
/// Moodle entfernt solche Tags beim Anzeigen (gemessen: jeden `<iframe>`), und
/// der Textvergleich allein sähe das nicht.
List<String> _medienAbweichungen(String html, String ansicht) {
  final soll = html_parser.parseFragment(html), ist = html_parser.parseFragment(ansicht);
  return [
    for (final t in _medienTags)
      if (ist.querySelectorAll(t).length < soll.querySelectorAll(t).length)
        'Moodle hat <$t> entfernt (geschrieben ${soll.querySelectorAll(t).length}, in der Ansicht '
            '${ist.querySelectorAll(t).length})',
  ];
}

/// Die Meldung, wenn [html] einen Rahmen (`<iframe>`) enthält, sonst null. Das
/// ist die eine Stelle dieser Regel: Moodle entfernt jeden Rahmen beim Anzeigen
/// einer Wikiseite (gemessen: format_text ohne SafeIframe), ein Element oder
/// Video dort fehlte also, und die Seite sähe nach dem Speichern leer aus. Hart,
/// auch mit Codeausnahme: Der Rahmen würde nie angezeigt. [datei]: Name für die
/// Meldung.
String? wikiRahmenMeldung(String datei, String html) {
  final rahmen = html_parser.parseFragment(html).querySelectorAll('iframe');
  if (rahmen.isEmpty) return null;
  return 'Abgebrochen, nichts geschrieben: Rahmen in einer Wikiseite.\n'
      '${rahmen.map((r) => '  - $datei: ${kurz(r.outerHtml, 80)}').join('\n')}\n'
      'Moodle entfernt jeden Rahmen (<iframe>) beim Anzeigen einer Wikiseite. Ein interaktives Element oder ein '
      'eingebettetes Video gehört auf eine Textseite; im Wiki steht dann ein Link mit dem exakten Titel dieser Seite.';
}

String _formularziel(Antwort r, dom.Element form, String standard) {
  final action = form.attributes['action'];
  // [standard] ist schon ein Moodle-Pfad und geht nicht durch die Abbildung.
  return action == null ? standard : aktionsPfad(r, action);
}

/// Holt das Bearbeitungsformular (das setzt Moodles Bearbeitungssperre) und
/// gibt das Speichern zurück. Es meldet, ob Moodle wie nach jedem Speichern auf
/// die Ansicht umleitet. Nur HTTP 403 belegt eine Ablehnung.
///
/// [hoch]: die Dateien, die in die Ablage des Wikis sollen (neu und ersetzt,
/// geprüfte Bytes); [ersetzen]: davon die, die es dort schon gibt; [bleiben]:
/// Dateien, die der Text einbindet und die unverändert in der Ablage liegen.
Future<Future<bool> Function()> _speichernVorbereiten(MoodleZugang moodle, int pageid, String html,
    {Map<String, List<int>> hoch = const {}, Set<String> ersetzen = const {}, Set<String> bleiben = const {},
    Set<String> fremde = const {}}) async {
  final r = await moodle.lesen('/mod/wiki/edit.php?pageid=$pageid');
  final d = html_parser.parse(r.text);
  final form = d.querySelectorAll('form').where((f) => f.querySelector('[name="version"]') != null).firstOrNull;
  if (form == null) throw MoodleFehler('Kein Bearbeitungsformular für Seite $pageid -- von jemand anderem gesperrt?');
  final f = formularFelder(form);
  final ziel = _formularziel(r, form, '/mod/wiki/edit.php');
  if (hoch.isEmpty) {
    setze(f, 'newcontent_editor[text]', html);
  } else {
    // Der Entwurfsbereich des Editors führt alle Dateien der Ablage; was
    // hochgeladen wird, kommt dazu, und beim Speichern wird er die Ablage.
    await feldSetzen(moodle, Formular(form, f, ziel, Seitenangaben.aus(r.text), const {}, r), 'newcontent_editor', html,
        ersetzen, dateien: hoch, bleiben: bleiben, unveraenderteNamen: fremde);
  }
  setze(f, 'newcontent_editor[format]', '1');
  final knopf = form.querySelector('#save') ??
      form.querySelectorAll('input, button').where((e) => e.attributes['name'] == 'editoption').firstOrNull;
  f.add(MapEntry('editoption', knopf?.attributes['value'] ?? 'Speichern'));
  return () async {
    final a = await moodle.senden(ziel, f);
    _antwortPruefen(a, 'Speichern');
    return moodle.umleitungsziel(a)?.path == '/mod/wiki/view.php';
  };
}

/// Nur HTTP 403 belegt die Ablehnung. Ein anderer HTTP-Fehler nicht: Ab 500
/// könnte Moodle vor dem Fehler schon gespeichert haben.
void _antwortPruefen(Antwort a, String beim) {
  if (a.status == HttpStatus.forbidden) throw FormularAbgelehnt(formularAbgelehnt(a.status, const []));
  if (a.status >= 400) throw MoodleFehler('Moodle antwortete beim $beim mit HTTP ${a.status}.');
}

/// Ob Lernende das Wiki auf der Kursseite sehen; was sich nicht lesen lässt, gilt als sichtbar.
Future<bool> _fuerLernende(MoodleZugang moodle, int? kurs, int cmid) async {
  if (kurs == null) return true;
  final k = await kursLesen(moodle, kurs);
  final c = k.nachCmid[cmid];
  return c == null || !k.verdeckt(c);
}

typedef _Schreibstand = ({
  Formular einstellungen,
  Wiki wiki,
  WikiSeite? seite,
  bool sichtbar,
  List<_WikiDatei> dateien,
  Map<String, String> fremde,
});

typedef _Dateibezuege = ({Set<String> eigene, Map<String, String> fremde});

/// Die Kontexte, unter denen die Ansichten die Ablage dieses Wikis zeigen.
Set<String> _ablageKontexte(Wiki w) => {
  for (final s in w.seiten)
    for (final pfad in s.dateipfade.values)
      ?_ablagePfad.firstMatch(pfad)?.group(1),
};

/// Teilt die Datei-Verweise des Textes: [eigene] gehören zu dieser Seite
/// (`@@PLUGINFILE@@`, Entwurfsadressen und Adressen der Ablage dieses Wikis mit
/// seiner [swid] -- ohne bekannte swid zählt keine absolute Adresse der Ablage,
/// sie wäre die eines anderen Wikis -- und, wenn die Ansichten ihn zeigen,
/// einem der [kontexte]),
/// [fremde] sind Namen -> Adresse von Dateien anderswo. Fremde bleiben, wie sie
/// sind: kein Hochladen, kein Vergleich.
_Dateibezuege _dateiBezuege(String html, Instanzadresse? instanz, {int? swid, Set<String> kontexte = const {}}) {
  final eigene = <String>{};
  final fremde = <String, String>{};
  for (final m in attrMuster.allMatches(html)) {
    final namen = eingebunden(m.group(0)!);
    if (namen.isEmpty) continue;
    final wert = m.group(3)!.replaceAll('&amp;', '&');
    final pfad = instanz?.relativImInhalt(wert);
    final stelle = pfad == null ? null : _ablagePfad.firstMatch(pfad);
    final eigen = wert.startsWith('@@PLUGINFILE@@/') ||
        (pfad != null && pfad.contains('/draftfile.php/')) ||
        (stelle != null &&
            swid != null && stelle.group(2) == '$swid' &&
            (kontexte.isEmpty || kontexte.contains(stelle.group(1))));
    if (eigen) {
      eigene.addAll(namen);
    } else {
      fremde.putIfAbsent(namen.single, () => wert);
    }
  }
  return (eigene: eigene, fremde: fremde);
}

enum _DateiArt {
  /// Hochladen: gibt es in der Ablage noch nicht.
  neu,

  /// Hochladen: in der Ablage liegen andere Bytes.
  ersetzt,

  /// Liegt schon so in der Ablage oder gibt es nur dort.
  bleibt,
}

/// Eine Datei, die der neue Text einbindet. [art]: siehe [_DateiArt]. [lokal]: die Bytes aus dateien/ neben
/// der Seite, [bereich]: die aus der Ablage des Wikis (nur im Speicher),
/// [seiten]: die anderen Seiten, die sie einbinden.
class _WikiDatei {
  _WikiDatei(this.name, this.art, this.lokal, this.bereich, this.seiten);
  final String name;
  final _DateiArt art;
  final List<int>? lokal;
  final List<int>? bereich;
  final List<String> seiten;
  bool get hochladen => art != _DateiArt.bleibt;
}

/// Die SHA-256-Prüfsumme der Bytes als Text; `fehlt`, wenn es keine gibt.
String _pruefsumme(List<int>? b) => b == null ? 'fehlt' : sha256.convert(b).toString();

/// Die Zeile der Freigabe zu den Dateien der Seite, oder null ohne Dateien, die
/// hochgeladen werden. Ersetzte Dateien nennen die anderen Seiten, die sie
/// einbinden: Sie ändern sich mit.
String? _dateienZeile(List<_WikiDatei> dateien) {
  final neu = [for (final d in dateien) if (d.art == _DateiArt.neu) d.name];
  final ersetzt = [for (final d in dateien) if (d.art == _DateiArt.ersetzt) d];
  if (neu.isEmpty && ersetzt.isEmpty) return null;
  final teile = [
    if (neu.isNotEmpty) 'neu ${neu.join(', ')}',
    if (ersetzt.isNotEmpty)
      'ersetzt ${ersetzt.map((d) => d.seiten.isEmpty ? d.name : '${d.name} (auch eingebunden in '
          '${d.seiten.map((t) => '„$t“').join(', ')})').join(', ')}',
  ];
  return 'Dateien: ${teile.join('; ')}. Alle Seiten des Wikis teilen eine Dateiablage.';
}

Future<String> wikiseiteSchreiben(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required String titel, required String datei, required String arbeitsordner}) async {
  final name = titel.trim();
  String? inhalt;
  var seitenordner = '';
  var dateiordner = '';
  Map<String, List<int>> lokal = {};
  Future<_Schreibstand> lesen() async {
    // Erst das Wiki prüfen, dann die Datei: Ein persönliches Wiki oder eines
    // im Gruppenmodus sperrt, ehe etwas anderes zählt.
    final f0 = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
    final w = await _wiki(moodle, cmid, mitInhalt: true, einstellungen: f0);
    final erstes = inhalt == null;
    // Die Datei und ihre Bilder nur einmal: Freigegeben wird genau das, was
    // gesendet wird.
    if (erstes) {
      final html = await dateiAusArbeitsordner(datei, arbeitsordner);
      formelnPruefen({p.basenameWithoutExtension(datei): html});
      final rahmen = wikiRahmenMeldung(p.basename(datei), html);
      if (rahmen != null) throw MoodleFehler(rahmen);
      dateiordner = p.dirname(imArbeitsordner(datei, arbeitsordner));
      seitenordner = p.basename(dateiordner);
      inhalt = html;
    }
    final html = inhalt!;
    final bezuege = _dateiBezuege(html, moodle.instanz, swid: w.swid, kontexte: _ablageKontexte(w));
    final doppelt = [for (final n in bezuege.fremde.keys) if (bezuege.eigene.contains(n)) n];
    if (doppelt.isNotEmpty) {
      throw MoodleFehler('Abgebrochen, nichts geschrieben: ${doppelt.map((n) => '„$n“').join(', ')} ist zugleich eine eigene '
          'Datei der Seite (aus dateien/ oder der Ablage dieses Wikis) und der Name einer Datei, auf die der Text '
          '(${bezuege.fremde[doppelt.first]}) in einer anderen Aktivität oder einem anderen Kurs verweist. Moodle ordnet Dateien '
          'beim Speichern nach dem Namen zu und würde den fremden Link umbiegen. Die eigene Datei unter einem anderen Namen '
          'in dateien/ ablegen und so einbinden.');
    }
    if (erstes) {
      for (final n in bezuege.eigene) {
        final f = File(lokaleDatei(p.join(dateiordner, 'dateien'), n));
        if (f.existsSync()) lokal[n] = await f.readAsBytes();
      }
    }
    // Die Ablage kennt die App nur aus den Ansichten der Seiten: Was eine Seite
    // einbindet, wird gelesen (nur im Speicher: Lernende laden im Wiki auch
    // Bilder hoch).
    final dateien = <_WikiDatei>[];
    for (final n in (bezuege.eigene.toList()..sort())) {
      final auch = [for (final s in w.seiten) if (s.dateipfade.containsKey(n)) s];
      List<int>? bereich;
      if (auch.isNotEmpty) {
        final r = await moodle.lesen(auch.first.dateipfade[n]!);
        if (r.status != 200) {
          throw MoodleFehler('Die Datei $n aus dem Wiki ließ sich nicht lesen (HTTP ${r.status}).');
        }
        bereich = r.bytes;
      }
      final hier = lokal[n];
      if (hier == null && bereich == null) {
        throw MoodleFehler('Abgebrochen, nichts geschrieben: Die Datei $n liegt weder in $seitenordner/dateien/ noch ist sie '
            'in einer Seite des Wikis eingebunden.');
      }
      final art = hier == null || (bereich != null && gleicheBytes(hier, bereich))
          ? _DateiArt.bleibt
          : bereich == null
              ? _DateiArt.neu
              : _DateiArt.ersetzt;
      dateien.add(_WikiDatei(n, art, hier, bereich, [for (final s in auch) if (s.titel != name) s.titel]));
    }
    if (erstes) {
      // Den alten Quelltext hat die App hier nicht, also zählt jede Stelle als neu.
      await codeSchranke([
        ...codeImTextBefunde({p.basenameWithoutExtension(datei): html}),
        ...dateienBefunde({
          for (final d in dateien)
            if (d.hochladen) '$seitenordner/dateien/${d.name}': d.lokal!,
        }, ordner: seitenordner),
      ], codeMeldung);
    }
    final kurs = f0.kurs;
    return (
      einstellungen: f0,
      wiki: w,
      seite: w.seiten.where((s) => s.titel == name).firstOrNull,
      sichtbar: await _fuerLernende(moodle, kurs, cmid),
      dateien: dateien,
      fremde: bezuege.fremde,
    );
  }

  /// Die Nummer einer neu angelegten Seite, aus Moodles Umleitung.
  int? neu;

  Future<FreigabeAnfrage> anfrage(_Schreibstand s) async {
    final html = inhalt!;
    final w = s.wiki;
    final kurs = s.einstellungen.kurs;
    final vorhanden = s.seite;
    if (vorhanden == null) {
      if (w.startId == null && w.startTitel != null && w.startTitel != name) {
        throw MoodleFehler('Die erste Seite muss „${w.startTitel}“ heißen -- der Startseitentitel aus den Einstellungen.');
      }
      if (w.startId != null && w.swid == null) throw MoodleFehler('Die Nummer des Wikis (swid) ist nicht zu ermitteln.');
    }
    final wo = 'Wiki „${s.einstellungen.name}“ (cmid $cmid${kurs == null ? '' : ', ${await kursBezeichnung(moodle, kurs)}'})';
    final dateienZeile = _dateienZeile(s.dateien);
    // Eine ersetzte Datei ändert auch andere Seiten, sichtbar oder nicht: Das
    // fragt ab „mittel“, ob das Wiki verborgen ist oder nicht.
    final ersetzt = s.dateien.any((d) => d.art == _DateiArt.ersetzt);
    if (vorhanden != null) {
      final v = zeilenVergleich(vorhanden.text, (html_parser.parseFragment(html).text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim());
      return FreigabeAnfrage(
        testziel: Testziel(kurse: [kurs]),
        titel: 'Wikiseite überschreiben?',
        ab: ersetzt ? Bestaetigungen.mittel : await fuellenAb(moodle, kurs, [cmid]),
        punkte: [
          'Seite „${vorhanden.titel}“ in $wo',
          'Bisher ${vorhanden.text.length} Zeichen, neu ${html.length} Zeichen HTML. Der ganze Inhalt wird ersetzt -- '
              'auch was andere geschrieben haben.',
          ?dateienZeile,
        ],
        vergleich: v.zeilen,
      );
    }
    // Sichtbares Wiki: Die Seite erscheint sofort, Freigabe ab „mittel“. In
    // einem verborgenen Wiki sieht sie niemand -- Freigabe erst bei „alle“.
    return FreigabeAnfrage(
      testziel: Testziel(kurse: [kurs]),
      titel: 'Wikiseite anlegen?',
      punkte: [
        'Neue Seite „$name“ in $wo',
        s.sichtbar
            ? 'Das Wiki ist für Lernende sichtbar -- die Seite erscheint SOFORT.'
            : 'Das Wiki steht für Lernende nicht auf der Kursseite (es oder sein Abschnitt ist verborgen).',
        '${html.length} Zeichen HTML.',
        ?dateienZeile,
      ],
      vergleich: const [],
      knopf: 'Anlegen',
      ohneEntscheidung: 'wird nichts angelegt',
      ab: s.sichtbar || ersetzt ? Bestaetigungen.mittel : Bestaetigungen.alle,
    );
  }

  Schreibaktion anlegen(_Schreibstand s) => Schreibaktion('Seite „$name“ anlegen', () async {
        final w = s.wiki;
        final r = await moodle.lesen(w.startId == null
            ? '/mod/wiki/view.php?id=$cmid'
            : '/mod/wiki/create.php?swid=${w.swid}&title=${Uri.encodeQueryComponent(name)}&action=new');
        final d = html_parser.parse(r.text);
        final form = d.querySelectorAll('form').where((f) => f.querySelector('[name="pagetitle"]') != null).firstOrNull;
        if (form == null) {
          // Festes Format: Moodle legt die Seite schon beim GET an und leitet
          // auf das Bearbeitungsformular weiter (#287). Das ist hier der
          // Anlegeschritt; die Nummer steht in der Weiterleitung, der Inhalt
          // folgt im Speichern. Ein GET davor gibt es nie: Diese Aktion läuft
          // erst nach der Freigabe.
          final id = r.pfad.split('?').first == '/mod/wiki/edit.php' ? _pageid(r.pfad) : null;
          if (id == null) throw MoodleFehler('Kein Erstellformular -- fehlt das Recht, Seiten anzulegen?');
          // Gab es die Nummer schon, hat Moodle eine vorhandene Seite
          // zurückgegeben (etwa Titel, die sich nur in der Schreibweise
          // unterscheiden): nichts überschreiben.
          if (s.wiki.seiten.any((x) => x.id == id)) {
            throw MoodleFehler('Moodle hat eine vorhandene Seite statt einer neuen geliefert -- es wurde nichts überschrieben.');
          }
          neu = id;
          return () async {};
        }
        final f = formularFelder(form);
        setze(f, 'pagetitle', name);
        // Bei festgelegtem Format fehlt die Auswahl; dann gilt das Standardformat.
        if (form.querySelector('[name="pageformat"]') != null) setze(f, 'pageformat', 'html');
        f.add(const MapEntry('submitbutton', '1'));
        final ziel = _formularziel(r, form, '/mod/wiki/create.php');
        return () async {
          final a = await moodle.senden(ziel, f);
          _antwortPruefen(a, 'Anlegen');
          // Ohne Umleitung fehlt die Nummer; ob die Seite entstand, klärt die
          // Rückleseprobe.
          final nach = moodle.umleitungsziel(a);
          if (nach?.path == '/mod/wiki/edit.php') neu = _pageid(nach.toString());
        };
      });

  Schreibaktion speichern(_Schreibstand s) => Schreibaktion('Inhalt der Seite „$name“ speichern', () async {
        final id = s.seite?.id ?? neu;
        if (id == null) {
          throw MoodleFehler('Nach dem Anlegen kam kein Bearbeitungsformular -- ist das Format festgelegt und nicht HTML?');
        }
        final senden = await _speichernVorbereiten(moodle, id, inhalt!,
            hoch: {for (final d in s.dateien) if (d.hochladen) d.name: d.lokal!},
            ersetzen: {for (final d in s.dateien) if (d.art == _DateiArt.ersetzt) d.name},
            bleiben: {for (final d in s.dateien) if (!d.hochladen) d.name, ...s.fremde.keys},
            fremde: s.fremde.keys.toSet());
        return () async {
          final angenommen = await senden();
          // Nach dem Anlegen gilt dieser Schritt ohne Umleitung als gescheitert;
          // über die Sperre entscheidet dann die Rückleseprobe. Als einziger
          // Schritt belegt eine solche Antwort keine Ablehnung.
          if (!angenommen && s.seite == null) {
            throw FormularAbgelehnt('Moodle hat das Speichern nicht mit der Seitenansicht beantwortet.');
          }
        };
      });

  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Schreibstand>(
      ziel: Formularziel.inhalt(cmid),
      name: const OhneNamenspruefung('Die Seite wird über ihren Titel gefunden; ohne Treffer entsteht sie neu.'),
      lesen: lesen,
      stand: (s) => {
        'wiki': s.einstellungen.name,
        'sichtbar': '${s.sichtbar}',
        'startseite': '${s.wiki.startId} ${s.wiki.startTitel}',
        'seite': '${s.seite?.id}',
        'quelltext': vergleichbaresHtml(s.seite?.html ?? ''),
        'dateien': [for (final d in s.dateien) '${d.name}: ${_pruefsumme(d.bereich)}'].join('\n'),
      },
      zielstand: (s) => {
        'titel': name,
        'quelltext': inhalt!,
        if (s.dateien.any((d) => d.hochladen))
          'dateien': [for (final d in s.dateien) if (d.hochladen) '${d.name}: ${_pruefsumme(d.lokal)}'].join('\n'),
      },
      anfrage: anfrage,
      aktionen: (s) => [if (s.seite == null) anlegen(s), speichern(s)],
      pruefen: (s) async {
        Future<Rueckprobe> inhaltPruefen(int id) async {
          final ansicht = await _ansichtsInhalt(moodle, id, swid: s.wiki.swid);
          final fremdeSoll = [for (final m in attrMuster.allMatches(inhalt!))
            if (eingebunden(m.group(0)!).any(s.fremde.containsKey)) m.group(3)!.replaceAll('&amp;', '&')];
          final attributeIst = [for (final m in attrMuster.allMatches(ansicht.html)) m.group(3)!.replaceAll('&amp;', '&')];
          final abweichungen = [
            if (_norm(ansicht.html) != _norm(inhalt!)) 'Der Inhalt der Seite $id ist nicht der geschriebene',
            ..._medienAbweichungen(inhalt!, ansicht.html),
            for (final wert in fremdeSoll.toSet())
              if (fremdeSoll.where((x) => x == wert).length > attributeIst.where((x) => x == wert).length)
                'Der fremde Dateiverweis $wert ist in der Ansicht verändert oder fehlt',
          ];
          // Jede eingebundene Datei muss die Ansicht auch zeigen, und jede
          // hochgeladene dieselben Bytes liefern: Moodle meldet Erfolge, die
          // keine sind.
          for (final d in s.dateien) {
            final pfad = ansicht.dateipfade[d.name];
            if (pfad == null) {
              abweichungen.add('Die Datei ${d.name} ist in der Ansicht der Seite $id nicht eingebunden');
            } else if (d.hochladen) {
              final r = await moodle.lesen(pfad);
              if (r.status != 200 || !gleicheBytes(r.bytes, d.lokal!)) {
                abweichungen.add('Die Datei ${d.name} ist nicht die hochgeladene');
              }
            }
          }
          return Rueckprobe(abweichungen: abweichungen);
        }

        if (s.seite case final seite?) return inhaltPruefen(seite.id);
        MoodleFehler? unlesbar;
        if (neu case final id?) {
          try {
            return await inhaltPruefen(id);
          } on MoodleFehler catch (x) {
            unlesbar = x;
          }
        }
        // Ohne lesbare Ansicht sagt die Seitenliste, ob die Seite überhaupt
        // entstanden ist. Ein Wiki ohne Seiten belegt nur das Anlegeformular.
        final nach = await _wiki(moodle, cmid, einstellungen: s.einstellungen);
        if (nach.seiten.isEmpty && nach.startTitel == null) {
          throw MoodleFehler('Die Seitenliste des Wikis cmid $cmid ließ sich nicht lesen.');
        }
        if (!nach.seiten.any((x) => x.titel == name)) {
          return Rueckprobe(abweichungen: ['Die Seite „$name“ steht nicht im Wiki']);
        }
        if (unlesbar != null) throw unlesbar;
        return Rueckprobe(abweichungen: ['Die Seite „$name“ ist angelegt, ihr Inhalt wurde nicht geschrieben']);
      },
      meldung: (s, wieGeplant) {
        if (s.seite case final seite?) {
          return 'Wikiseite „$name“ (pageid ${seite.id}) ${wieGeplant ? 'gespeichert' : 'NICHT wie geplant gespeichert'}.';
        }
        return 'Wikiseite „$name“ ${wieGeplant ? 'angelegt' : 'NICHT wie geplant angelegt'}'
            '${neu == null ? '' : ' (pageid $neu)'}.';
      },
    ),
  );
  return ergebnis.text;
}

typedef _Loeschstand = ({Formular einstellungen, Wiki wiki, WikiSeite seite, List<String> verweisen});

Future<String> wikiseiteLoeschen(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required int pageid, required String titel}) async {
  Future<_Loeschstand> lesen() async {
    final f0 = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
    final w = await _wiki(moodle, cmid, mitInhalt: true, einstellungen: f0);
    final s = w.seiten.where((x) => x.id == pageid).firstOrNull;
    if (s == null) throw MoodleFehler('Seite $pageid gibt es in diesem Wiki nicht.');
    final verweisen = [for (final x in w.seiten) if (x.verweise.any((v) => v.$1 == pageid)) '„${x.titel}“'];
    return (einstellungen: f0, wiki: w, seite: s, verweisen: verweisen);
  }

  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Loeschstand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: titel, inMoodle: (s) => s.seite.titel, was: 'Seite $pageid'),
      lesen: lesen,
      stand: (s) => {
        'titel': s.seite.titel,
        'text': s.seite.text,
        'quelltext': vergleichbaresHtml(s.seite.html),
        'verweise': s.verweisen.join('\n'),
        'startseite': '${s.wiki.startId}',
      },
      zielstand: (_) => {'seite': 'gelöscht'},
      anfrage: (s) async {
        if (pageid == s.wiki.startId) {
          throw MoodleFehler('Die Startseite wird nicht gelöscht -- ohne sie ist das Wiki leer.');
        }
        return FreigabeAnfrage(
          testziel: Testziel(cmids: [cmid], loescht: [s.seite.titel]),
          titel: 'Wikiseite endgültig löschen?',
          punkte: [
            'Seite „${s.seite.titel}“ im Wiki cmid $cmid (${s.seite.text.length} Zeichen)',
            if (s.verweisen.isNotEmpty)
              'Darauf verweisen ${s.verweisen.join(', ')} -- diese Verweise führen danach vorübergehend auf eine '
                  'Fehlerseite.',
          ],
          vergleich: const [],
          knopf: 'Löschen',
        );
      },
      aktionen: (s) => [
        Schreibaktion('Seite „${s.seite.titel}“ löschen', () async {
          final sk = await moodle.sesskey();
          return () async {
            final r = await moodle
                .aufrufen('/mod/wiki/admin.php?pageid=${s.wiki.startId}&delete=$pageid&option=1&listall=1&sesskey=$sk');
            final status = r.status;
            // Nur HTTP 403 belegt die Ablehnung dieser Aktion. Eine Fehlermeldung
            // im HTML nicht: admin.php löscht und zeigt danach die normale Seite,
            // auf der auch eine unabhängige Benachrichtigung stehen kann. Den
            // Ausgang klärt dann die Rückleseprobe.
            if (status == HttpStatus.forbidden) throw FormularAbgelehnt(formularAbgelehnt(status, const []));
            // Ein anderer HTTP-Fehler belegt keine Ablehnung. Ab 500 könnte
            // Moodle beispielsweise vor dem Fehler schon gelöscht haben.
            if (status >= 400) throw MoodleFehler('Moodle antwortete beim Löschen mit HTTP $status.');
          };
        }),
      ],
      pruefen: (s) async {
        final nach = await _wiki(moodle, cmid, einstellungen: s.einstellungen);
        // Die Startseite wird nie gelöscht: Fehlt sie, ist das keine Seitenliste.
        if (!nach.seiten.any((x) => x.id == s.wiki.startId)) {
          throw MoodleFehler('Die Seitenliste des Wikis cmid $cmid ließ sich nicht lesen.');
        }
        return Rueckprobe(abweichungen: [
          if (nach.seiten.any((x) => x.id == pageid)) 'Die Seite $pageid steht noch im Wiki',
        ]);
      },
      meldung: (s, wieGeplant) => '${wieGeplant ? 'Gelöscht' : 'NOCH DA'}: „${s.seite.titel}“.',
      nachsatz: (s) => s.verweisen.isEmpty
          ? null
          : 'Verweise darauf gleich richtigstellen (entfernen oder als [[Titel]] schreiben): ${s.verweisen.join(', ')}',
    ),
  );
  return ergebnis.text;
}
