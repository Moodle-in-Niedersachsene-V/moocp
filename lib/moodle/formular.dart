// Moodle-Bearbeitungsformulare lesen und ausfüllen.
//
// Moodle baut jedes Formular aus Zeilen: links die Beschriftung, rechts ein
// oder mehrere Steuerelemente. Ein Datum etwa sind fünf Auswahllisten (Tag,
// Monat, Jahr, Stunde, Minute) und ein Haken „Aktivieren". Hier wird daraus
// je Zeile ein Schlüssel, die Beschriftung und ein lesbarer Wert
// („2026-09-30 23:59", „aus", „Texteingabe online: nein · Dateiabgabe: ja")
// -- und umgekehrt setzt einstellungenSetzen solche Werte ins Formular.
//
// Editorfelder und Dateibereiche stehen nicht hier; die liest
// aktivitaet_lesen vollständig in eigene Dateien.
//
// Abgeschickt wird wie von einem Browser (formularFelder): Felder in
// Dokumentreihenfolge, Kontrollkästchen nur angehakt, das letzte
// gleichnamige Feld gewinnt (so wertet PHP aus).

import 'dart:convert';

import 'package:html/dom.dart' as dom;

import 'choice_options.dart';
import 'geheimfelder.dart';
import 'gruppen_ausgabe.dart';
import 'moodle_antwort.dart';
import 'overall_feedback.dart';
import 'seb.dart';
import 'profilfeld_werte.dart';
import 'sperrliste.dart';

// ---------------------------------------------------------------------------
// Reine HTML-Seitenangaben und Formularsuche
// ---------------------------------------------------------------------------

/// Was aus der Seite eines Formulars stammt und kein Feld ist.
class Seitenangaben {
  Seitenangaben(this.kurs, this.kontext, this.upload);
  final int? kurs;
  final String? kontext;

  /// Nummer der Dateiquelle „Datei hochladen" (repository_ajax, repo_id).
  final String? upload;

  static Seitenangaben aus(String seite) {
    final cfg = RegExp(
      r'M\.cfg\s*=\s*(\{.*?\});',
      dotAll: true,
    ).firstMatch(seite);
    Map? m;
    try {
      m = cfg == null ? null : jsonDecode(cfg.group(1)!) as Map;
    } catch (_) {
      m = null;
    }
    final kurs = (m?['courseId'] as num?)?.toInt();
    final repo = RegExp(r'"id":"?(\d+)"?,[^{}]{0,400}?"type":"upload"')
        .firstMatch(seite)
        ?.group(1);
    return Seitenangaben(
      kurs != null && kurs > 1 ? kurs : null,
      m?['contextid']?.toString(),
      repo,
    );
  }
}

/// Die Einstellungen der Dateibereiche einer Seite, wie Moodle sie dem
/// Dateimanager mitgibt (M.form_filemanager.init). Personenfelder -- etwa der
/// Autor, der volle Name der angemeldeten Person -- werden entfernt.
List<Map<String, Object?>> dateibereiche(String seite) {
  final aus = <Map<String, Object?>>[];
  const marke = 'M.form_filemanager.init(Y, ';
  var i = seite.indexOf(marke);
  while (i >= 0) {
    final start = i + marke.length;
    final ende = _jsonEnde(seite, start);
    if (ende > start) {
      try {
        final j = ohnePersonenfelder(jsonDecode(seite.substring(start, ende)));
        if (j is Map<String, Object?>) aus.add(j);
      } catch (_) {
        // kein gültiges JSON: übergehen
      }
    }
    i = seite.indexOf(marke, start);
  }
  return aus;
}

/// Ende eines JSON-Objekts ab [start] (öffnende Klammer), Zeichenketten beachtet.
int _jsonEnde(String s, int start) {
  if (start >= s.length || s[start] != '{') return -1;
  var tiefe = 0;
  var inText = false;
  for (var i = start; i < s.length; i++) {
    final c = s[i];
    if (inText) {
      if (c == r'\') {
        i++;
      } else if (c == '"') {
        inText = false;
      }
    } else if (c == '"') {
      inText = true;
    } else if (c == '{') {
      tiefe++;
    } else if (c == '}') {
      tiefe--;
      if (tiefe == 0) return i + 1;
    }
  }
  return -1;
}

/// Das Moodle-Formular einer Seite. Einzeln in dieser Reihenfolge suchen: Ein
/// Selektor mit Komma liefert das erste Formular im Dokument, das irgendeinen
/// trifft. Die globale Suche in der Kopfzeile kann selbst eine mform sein.
dom.Element? hauptformular(dom.Document d) {
  for (final selektor in const ['form.mform', 'form#mform1', 'form[action*="edit"]']) {
    for (final form in d.querySelectorAll(selektor)) {
      final pfad = Uri.tryParse(form.attributes['action'] ?? '')?.path ?? '';
      if (form.classes.contains('searchform-navbar') ||
          pfad == 'search/index.php' || pfad.endsWith('/search/index.php')) {
        continue;
      }
      return form;
    }
  }
  return null;
}

/// Entwurfs-IDs (`<feld>[itemid]` und der verborgene Wert des Hintergrunds)
/// vergibt Moodle bei jedem Laden neu; sie gehören nicht zum Stand. Gemessen
/// am 19.10.2026 an einer Lernlandkarte. Dateien prüft der Aufrufer selbst.
bool istEntwurfsId(String schluessel) =>
    schluessel.endsWith('[itemid]') || schluessel == 'backgroundfile';

/// Eine Gruppierung, die im Kurs fehlt. Kein stilles Abbrechen: Die Meldung
/// ist die Rückfrage an die Lehrkraft und nennt den Weg weiter.
class GruppierungFehlt extends MoodleFehler {
  GruppierungFehlt(String name, int? kurs, List<String> vorhanden)
    : super(
        'Rückfrage an die Lehrkraft, bevor es weitergeht: Die Gruppierung „$name" gibt es '
        '${kurs == null ? 'im Kurs' : 'in Kurs $kurs'} nicht '
        '(vorhanden: ${vorhanden.isEmpty ? 'keine' : vorhanden.join(', ')}). Nichts gespeichert. '
        'Frage, ob sie angelegt werden soll -- mit den Gruppen darin. Welche Gruppen zur Gruppierung '
        'der Quelle gehören, zeigt gruppierungen_lesen für den Quellkurs. Nach dem Ja: '
        'gruppierung_anlegen(kurs, name, gruppen), danach diesen Aufruf wiederholen. Ohne Ja bleibt '
        'die Gruppierung leer; sag der Lehrkraft ausdrücklich, dass sie fehlt.',
      );
}

/// Ob der Optionstext zum Gruppennamen gehört. Manche Auswahllisten hängen
/// die Zahl der Mitglieder an („Name (3)"); die Zahl ist hier ohne Bedeutung.
bool optionPasst(String text, String name) {
  final t = text.trim().toLowerCase();
  final n = name.trim().toLowerCase();
  return t == n || RegExp('^${RegExp.escape(n)} \\(\\d+\\)\$').hasMatch(t);
}

/// Prüft vor dem Schreiben, ob die gewünschte Gruppierung im Formular zur
/// Auswahl steht (Name oder Nummer). Sonst die Rückfrage [GruppierungFehlt].
void gruppierungPruefen(dom.Element form, Object? wunsch, int? kurs) {
  if (wunsch == null) return;
  final auswahl = form.querySelectorAll('select').where((s) => s.attributes['name'] == 'groupingid').firstOrNull;
  if (auswahl == null) return;
  final text = '$wunsch'.trim();
  final optionen = auswahl.querySelectorAll('option');
  if (optionen.any((o) =>
      optionPasst(_text(o), text) || optionPasst(optionsName(o), text) || o.attributes['value'] == text)) {
    return;
  }
  throw GruppierungFehlt(text, kurs, [
    for (final o in optionen)
      if (o.attributes['value'] != '0') _text(o),
  ]);
}

// ---------------------------------------------------------------------------
// Felder wie ein Browser
// ---------------------------------------------------------------------------

/// Alle Felder eines Formulars in Dokumentreihenfolge, so wie ein Browser sie
/// senden würde: ohne Knöpfe, ohne deaktivierte Felder, Kontrollkästchen und
/// Optionsfelder nur, wenn angehakt. Die Reihenfolge zählt: Moodle setzt vor
/// jedes Kontrollkästchen ein verstecktes Feld gleichen Namens mit 0, und PHP
/// nimmt den letzten Wert.
Felder formularFelder(dom.Element form) {
  final aus = <MapEntry<String, String>>[];
  void besuche(dom.Element e) {
    final name = e.attributes['name'];
    if (name != null && name.isNotEmpty && !e.attributes.containsKey('disabled')) {
      switch (e.localName) {
        case 'input':
          final typ = (e.attributes['type'] ?? 'text').toLowerCase();
          if (const {'submit', 'button', 'image', 'reset', 'file'}.contains(typ)) break;
          final ankreuzbar = typ == 'checkbox' || typ == 'radio';
          if (ankreuzbar && !e.attributes.containsKey('checked')) break;
          aus.add(MapEntry(name, e.attributes['value'] ?? (ankreuzbar ? 'on' : '')));
        case 'textarea':
          aus.add(MapEntry(name, e.text));
        case 'select':
          final optionen = e.querySelectorAll('option');
          final gewaehlt = optionen.where((o) => o.attributes.containsKey('selected')).toList();
          String wert(dom.Element o) => o.attributes['value'] ?? o.text;
          if (e.attributes.containsKey('multiple')) {
            for (final o in gewaehlt) {
              aus.add(MapEntry(name, wert(o)));
            }
          } else if (optionen.isNotEmpty) {
            aus.add(MapEntry(name, wert(gewaehlt.isNotEmpty ? gewaehlt.last : optionen.first)));
          }
      }
    }
    for (final k in e.children) {
      besuche(k);
    }
  }

  besuche(form);
  return aus;
}

/// Ohne das Feld, das Moodle im Browser per hideIf abschaltet und das die Prüfung
/// sonst als gewählt nimmt: welche Bewertung zum Abschluss zählt, obwohl keine
/// dazu zählt (completion/classes/form/form_trait.php, nur bei Arten mit
/// mehreren Bewertungen wie Forum und gegenseitige Beurteilung).
Felder wieBrowser(Felder f) => const {null, '', '0'}.contains(wertIn(f, 'completionusegrade'))
    ? [for (final e in f) if (e.key != 'completiongradeitemnumber') e]
    : f;

/// Setzt den Wert eines Feldes (das letzte gleichnamige gewinnt, wie in PHP).
void setze(Felder f, String name, String wert) {
  for (var i = f.length - 1; i >= 0; i--) {
    if (f[i].key == name) {
      f[i] = MapEntry(name, wert);
      return;
    }
  }
  f.add(MapEntry(name, wert));
}

// ---------------------------------------------------------------------------
// Zeilen des Formulars
// ---------------------------------------------------------------------------

class Einstellung {
  Einstellung(this.schluessel, this.label, this.wert,
      {this.verborgen = false, this.optionen, this.auswahlwert, this.nummer, this.typ = '', this.ohneFreitext = false})
      : ungeprueft = false,
        vergleichswert = wert;

  /// A setting nobody has checked (E50): only its label leaves the app.
  /// [vergleichswert] stays in memory, for comparisons that name no value;
  /// null if the app did not read it either.
  Einstellung.ungeprueft(this.schluessel, this.label, {this.vergleichswert, this.verborgen = false})
      : wert = '',
        typ = '',
        ohneFreitext = false,
        ungeprueft = true,
        optionen = null,
        auswahlwert = null,
        nummer = null;

  final bool ungeprueft;
  final String? vergleichswert;

  /// Moodle's field type of the row (select, text, radio …), not stored.
  final String typ;

  /// A switch, a number, a time or a secret: its value as read holds no text of
  /// the instance, so even unchecked it may be read (E50).
  final bool ohneFreitext;

  /// Name der Zeile im Formular, etwa duedate, submissionplugins, visible.
  final String schluessel;
  final String label;
  final String wert;

  /// Zeile ist im Formular ausgeblendet (d-none), etwa Voraussetzungen als JSON.
  final bool verborgen;
  final List<Map<String, Object>>? optionen;
  final String? auswahlwert;

  /// Moodles Nummer der gewählten Gruppierung (nur bei [gruppierungsSchluessel]).
  final int? nummer;

  Map<String, Object?> toJson() => ungeprueft
      ? {'schluessel': schluessel, 'label': label, 'ungeprueft': true}
      : {'schluessel': schluessel, 'label': label, 'wert': wert, if (verborgen) 'verborgen': true,
        if (optionen != null) 'optionen': optionen, if (auswahlwert != null) 'auswahlwert': auswahlwert,
        if (nummer != null) 'nummer': nummer};

  /// Die Zeile für die Übersicht; eine Gruppierung mit ihrer Nummer, außer ein
  /// zurückgehaltener Name (#569) nennt sie schon.
  String get zeile => ungeprueft
      ? '  $label (ungeprüft)'
      : '  $label: $wert${nummer == null || wert.contains('Nr. $nummer $nameZurueckgehalten') ? '' : ' (Nr. $nummer)'}';
}

/// Die Einstellungen, die eine Gruppierung wählen: die der Aktivität und, bei
/// Aufgaben, die der Gruppenabgabe („Berücksichtigte Gruppierung").
const List<String> gruppierungsSchluessel = ['groupingid', 'teamsubmissiongroupingid'];

/// Die Nummer der gewählten Option einer Gruppierungsauswahl; null bei „keine" (0).
int? _gruppierungsNummer(_Zeile z) {
  if (!gruppierungsSchluessel.contains(z.schluessel) || z.steuer.length != 1 || z.steuer.single.localName != 'select') {
    return null;
  }
  final gewaehlt = z.steuer.single.querySelectorAll('option').where((o) => o.attributes.containsKey('selected')).lastOrNull;
  final n = int.tryParse(gewaehlt?.attributes['value'] ?? '');
  return n == null || n == 0 ? null : n;
}

class _Zeile {
  _Zeile(this.schluessel, this.label, this.typ, this.steuer, this.verborgen);
  final String schluessel;
  final String label;
  final String typ;
  final List<dom.Element> steuer;
  final bool verborgen;

  bool get istDatum => typ == 'date_time_selector' || typ == 'date_selector';
}

String _text(dom.Element? e) => (e?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

bool _hat(dom.Element e, String klasse) => e.classes.contains(klasse);

List<_Zeile> _zeilen(dom.Element form) {
  final aus = <_Zeile>[];
  final gesehen = <String>{};
  for (final zeile in form.querySelectorAll('div.fitem')) {
    if (!_hat(zeile, 'row')) continue;
    final element = zeile.children.where((c) => _hat(c, 'felement') || _hat(c, 'checkbox')).firstOrNull;
    if (element == null) continue;
    final typ = element.attributes['data-fieldtype'] ?? (_hat(element, 'checkbox') ? 'checkbox' : '');
    if (const {'editor', 'filemanager', 'submit', 'button', 'static', 'hidden'}.contains(typ)) continue;
    if (element.querySelector('textarea[name\$="[text]"]') != null) continue;

    final steuer = [
      for (final e in element.querySelectorAll('input, select, textarea'))
        if (e.attributes['name'] != null &&
            !const {'hidden', 'submit', 'button', 'image', 'reset', 'file'}
                .contains((e.attributes['type'] ?? '').toLowerCase()))
          e
    ];
    if (steuer.isEmpty) continue;
    // The boundaries of the overall feedback are one setting together.
    if (steuer.every((s) => isBoundaryField(s.attributes['name']!))) continue;
    // So are the answer options of a choice.
    if (hasChoiceOptions(form) && steuer.every((s) => isChoiceOptionField(s.attributes['name']!))) continue;
    // Moodle kann jede Option als eigene fitem-Zeile rendern; der Name bindet die Gruppe.
    if (steuer.every(_istRadio) && steuer.map((s) => s.attributes['name']).toSet().length == 1) {
      final name = steuer.first.attributes['name']!;
      if (!gesehen.add(name)) continue;
      final gruppe = _radios(form, name);
      dom.Element? eltern = zeile.parent;
      while (eltern != null && eltern.localName != 'fieldset') {
        eltern = eltern.parent;
      }
      final label = _text(eltern?.querySelector('legend'));
      aus.add(_Zeile(name, label.isEmpty ? name : label, 'radio', gruppe, _hat(zeile, 'd-none')));
      continue;
    }
    final schluessel = zeile.attributes['data-groupname'] ??
        (zeile.id.isNotEmpty
            ? zeile.id.replaceFirst(RegExp(r'^(fitem_fgroup_id_|fitem_id_|fgroup_id_)'), '')
            : steuer.first.attributes['name']!);
    if (!gesehen.add(schluessel)) continue;
    var label = _text(zeile.children.where((c) => _hat(c, 'col-form-label')).firstOrNull);
    if (label.isEmpty && steuer.length == 1) label = beschriftung(steuer.single, form);
    // An empty label would start the line in approval and answer with a colon.
    if (label.isEmpty) label = schluessel.startsWith('completion') ? 'Abschlussbedingungen' : schluessel;
    aus.add(_Zeile(schluessel, label, typ, steuer, _hat(zeile, 'd-none')));
  }
  return aus;
}

/// Beschriftung eines einzelnen Steuerelements: label for=id oder das
/// umschließende label.
String beschriftung(dom.Element e, dom.Element form) {
  final id = e.id;
  if (id.isNotEmpty) {
    final l = form.querySelectorAll('label').where((l) => l.attributes['for'] == id).firstOrNull;
    if (l != null && _text(l).isNotEmpty) return _text(l);
  }
  dom.Element? x = e.parent;
  while (x != null && x.localName != 'label' && !_hat(x, 'felement')) {
    x = x.parent;
  }
  return x?.localName == 'label' ? _text(x) : '';
}

/// Wie ein Steuerelement in einer Zeile mit mehreren heißt: seine Beschriftung,
/// ohne eine sein Feldname (die Zahl neben „Einträge anlegen" hat keine),
/// ebenso wenn ein früheres in [zeile] schon so heißt (Datenbank: Kästchen und
/// Zahl des Abschlusses).
String _nameInZeile(dom.Element e, dom.Element form, List<dom.Element> zeile) {
  final b = beschriftung(e, form);
  final vergeben = zeile.takeWhile((s) => s != e).any((s) => _gleich(beschriftung(s, form), b));
  return b.isEmpty || vergeben ? e.attributes['name'] ?? '' : b;
}

/// Lesbarer Wert eines einzelnen Steuerelements: Text der gewählten Option,
/// „ja"/„nein" bei Kontrollkästchen, sonst der Wert.
String steuerWert(dom.Element e) {
  switch (e.localName) {
    case 'select':
      final gewaehlt = e.querySelectorAll('option').where((o) => o.attributes.containsKey('selected')).toList();
      if (e.attributes.containsKey('multiple')) {
        return gewaehlt.isEmpty ? '–' : gewaehlt.map(_text).join(', ');
      }
      final o = gewaehlt.isNotEmpty ? gewaehlt.last : e.querySelector('option');
      return o == null ? '–' : _text(o);
    case 'textarea':
      final t = e.text.trim();
      return t.isEmpty ? '–' : t;
    default:
      final typ = (e.attributes['type'] ?? 'text').toLowerCase();
      if (typ == 'checkbox' || typ == 'radio') {
        return e.attributes.containsKey('checked') ? 'ja' : 'nein';
      }
      final v = e.attributes['value'] ?? '';
      return v.isEmpty ? '–' : v;
  }
}

dom.Element? _datumsteil(List<dom.Element> steuer, String n) =>
    steuer.where((e) => (e.attributes['name'] ?? '').endsWith('[$n]')).firstOrNull;

String _datum(List<dom.Element> steuer) {
  String? teil(String n) {
    final s = _datumsteil(steuer, n);
    if (s == null) return null;
    if (s.localName == 'input') return s.attributes.containsKey('checked') ? '1' : '0';
    final o = s.querySelectorAll('option').where((o) => o.attributes.containsKey('selected')).firstOrNull ??
        s.querySelector('option');
    return o?.attributes['value'];
  }

  if (teil('enabled') == '0') return 'aus';
  String zwei(String? s) => (s ?? '0').padLeft(2, '0');
  final d = '${teil('year')}-${zwei(teil('month'))}-${zwei(teil('day'))}';
  final h = teil('hour');
  return h == null ? d : '$d ${zwei(h)}:${zwei(teil('minute'))}';
}

/// Voraussetzungs-JSON, wie die App es der KI zeigt: ohne die Werte
/// persönlicher Profilfelder (A1). Ein leerer Baum ist „keine": Moodle
/// speichert ihn als leeres Feld.
String _voraussetzungen(String json) {
  final j = json.trim();
  return j.isEmpty || RegExp(r'"c"\s*:\s*\[\s*\]').hasMatch(j) ? 'keine' : profilwerteVerbergen(j);
}

String _zeilenwert(_Zeile z, dom.Element form) {
  if (z.istDatum) return _datum(z.steuer);
  if (z.typ == 'radio') {
    final s = z.steuer.where((s) => s.attributes.containsKey('checked')).firstOrNull;
    return s == null ? '–' : _radioLabel(s, form);
  }
  if (z.schluessel == 'availabilityconditionsjson') {
    return _voraussetzungen(z.steuer.single.text);
  }
  String wert(dom.Element s) => istGeheim(form, s) ? geheimWert(s) : steuerWert(s);
  if (z.steuer.length == 1) return wert(z.steuer.single);
  return [
    for (final s in z.steuer) '${_nameInZeile(s, form, z.steuer)}: ${wert(s)}'
  ].join(' · ');
}

/// Optionen von [select], deren Anzeigetext dem von [text] gleicht und deren
/// Wert sich unterscheidet. Gleichnamige Ziele (etwa zwei Aktivitäten mit
/// demselben Namen) sind so nicht zu unterscheiden; gemeldet, nicht aufgelöst.
List<dom.Element> _gleichnamigeOptionen(dom.Element select, String text) => [
      for (final o in select.querySelectorAll('option'))
        // A withheld group name (#569) matches as shown and as in Moodle.
        if (_gleich(_text(o), text) || _gleich(optionsName(o), text)) o
    ];

bool _mehrdeutig(List<dom.Element> treffer) =>
    treffer.map((o) => o.attributes['value'] ?? _text(o)).toSet().length > 1;

/// Wie [_gleichnamigeOptionen], zieht aber genau einen exakten Treffer
/// (mit gleicher Groß-/Kleinschreibung) vor -- etwa „a., b., c., ..." neben
/// „A., B., C., ..." bei „Antworten nummerieren?".
List<dom.Element> _eindeutigeTreffer(dom.Element select, String text) {
  final nachText = _gleichnamigeOptionen(select, text);
  if (!_mehrdeutig(nachText)) return nachText;
  final exakt = nachText.where((o) => _text(o) == text.trim() || optionsName(o) == text.trim()).toList();
  return exakt.length == 1 ? exakt : nachText;
}

/// Auswahlfelder, deren gerade gewählter Anzeigetext auf mehrere Optionen mit
/// verschiedenem Wert passt (auch bei exakter Groß-/Kleinschreibung):
/// einstellungen.json zeigt nur den Text; andere Felder lassen sich mit
/// aendern normal ändern, eine Änderung dieses Felds per Anzeigetext bricht ab.
/// Jeder Eintrag nennt Beschriftung und Schlüssel.
List<String> mehrdeutigeAuswahlfelder(dom.Element form) => [
      for (final z in _zeilen(form))
        for (final e in z.steuer)
          if (e.localName == 'select' &&
              !e.attributes.containsKey('multiple') &&
              _mehrdeutig(_eindeutigeTreffer(e, steuerWert(e))))
            '${z.label} (${e.attributes['name'] ?? z.schluessel})'
    ];

/// Reduces every setting [offen] does not admit to its label (E50): neither
/// value nor choices reach the AI or a file.
List<Einstellung> nurOffene(List<Einstellung> alle, bool Function(Einstellung e) offen) => [
      for (final e in alle)
        offen(e) ? e : Einstellung.ungeprueft(e.schluessel, e.label, vergleichswert: e.wert, verborgen: e.verborgen),
    ];

/// The editors and file areas of a form other than [ausser], by label only:
/// [einstellungenLesen] leaves them out.
List<Einstellung> inhaltsZeilen(dom.Element form, {Set<String> ausser = const {}}) => [
      for (final zeile in form.querySelectorAll('div.fitem'))
        if (zeile.children.where((c) => const {'editor', 'filemanager'}.contains(c.attributes['data-fieldtype'])).isNotEmpty)
          if (zeile.id.replaceFirst('fitem_id_', '') case final k when !ausser.contains(feldname(k)))
            Einstellung.ungeprueft(k, _text(zeile.children.where((c) => _hat(c, 'col-form-label')).firstOrNull)),
    ];

/// The name of an editor or file area without its number (`feedbacktext[0]`,
/// as row id also `feedbacktext_0`).
String feldname(String k) => k.replaceFirst(RegExp(r'(\[\d+\]|_\d+)$'), '');

// A secret reads only as set or not set, and is never set by the app.
bool _ohneFreitext(dom.Element form, _Zeile z) =>
    z.steuer.every((s) => istGeheim(form, s)) ||
    // Moodle renders a number (float) as a text input.
    const {'selectyesno', 'date_selector', 'date_time_selector', 'duration', 'float'}.contains(z.typ) ||
    // One checkbox or number; several checkboxes are a choice list.
    (z.steuer.length == 1 &&
        z.steuer.single.localName == 'input' &&
        const {'checkbox', 'number'}.contains((z.steuer.single.attributes['type'] ?? '').toLowerCase()));

/// Takes out of [form] what may not be stored (E50): the controls of the rows
/// in [zeilen] and the texts of editors not in [editoren].
void verschlossenesLeeren(dom.Element form, {required Set<String> zeilen, required Set<String> editoren}) {
  for (final z in _zeilen(form)) {
    if (!zeilen.contains(z.schluessel)) continue;
    for (final s in z.steuer) {
      var e = s.parent;
      while (e != null && !_hat(e, 'felement') && !_hat(e, 'checkbox')) {
        e = e.parent;
      }
      e?.nodes.clear();
    }
  }
  for (final t in form.querySelectorAll('textarea[name\$="[text]"]')) {
    final name = t.attributes['name']!;
    if (!editoren.contains(feldname(name.substring(0, name.length - '[text]'.length)))) t.text = '';
  }
}

/// Die Zeilen eines Formulars (div.row.fitem), ohne Editoren, Dateibereiche,
/// Knöpfe und reine Anzeigen.
List<Einstellung> einstellungenLesen(dom.Element form) => [
      for (final z in _zeilen(form))
        Einstellung(z.schluessel, z.label, _zeilenwert(z, form), verborgen: z.verborgen, typ: z.typ,
          ohneFreitext: _ohneFreitext(form, z), nummer: _gruppierungsNummer(z),
          // Two courses can carry the same text: the target course also by number.
          auswahlwert: z.schluessel == targetCourseKey
              ? formularFelder(form).where((f) => f.key == targetCourseKey).lastOrNull?.value
              : z.typ != 'radio' ? null : z.steuer.where((s) => s.attributes.containsKey('checked'))
              .map((s) => s.attributes['value'] ?? 'on').firstOrNull,
          optionen: z.typ != 'radio' ? null : [for (final s in z.steuer) {
            'wert': s.attributes['value'] ?? 'on', 'label': _radioLabel(s, form),
            if (s.attributes.containsKey('disabled')) 'deaktiviert': true,
          }]),
      if (hasOverallFeedback(form)) readOverallFeedback(formularFelder(form)),
      if (hasChoiceOptions(form)) readChoiceOptions(formularFelder(form)),
      if (_wahlgruppen(form) case final gruppen?) ...[
        Einstellung(gruppenauswahlSchluessel, 'Gruppenauswahl', _auswahlText(gruppen)),
        if (gruppen.any((g) => g.gewaehlt))
          Einstellung(gruppenlimitsSchluessel, 'Gruppenlimits', _limitText(gruppen)),
      ],
    ];

// ---------------------------------------------------------------------------
// Gruppenwahl: ausgewählte Gruppen und Obergrenze je Gruppe
// ---------------------------------------------------------------------------

/// Keine Felder des Formulars, sondern die Zusammenfassung der versteckten
/// Felder `serializedselectedgroups` und `group_<id>_limit` einer Gruppenwahl.
/// Als Einstellungen geführt, damit Lesen, Setzen, Rückleseprobe und die
/// Prüfung eines unklaren Ausgangs (E37) sie wie jede andere behandeln.
const String gruppenauswahlSchluessel = 'gruppenauswahl';
const String gruppenlimitsSchluessel = 'gruppenlimits';

typedef _Wahlgruppe = ({String id, String name, String echt, String limit, bool gewaehlt});

/// Alle Gruppen des Kurses in der Reihenfolge der Liste `availableGroups`; die
/// Überschriften der Gruppierungen darin sind keine Gruppen. Ausgewählt ist,
/// was in `serializedselectedgroups` steht (die Liste `selectedGroups` füllt
/// erst JavaScript). Werte aus [f], ohne [f] aus dem Formular selbst. null,
/// wenn das Formular keine Gruppenwahl ist.
List<_Wahlgruppe>? _wahlgruppen(dom.Element form, [Felder? f]) {
  String? wert(String name) => f == null
      ? form.querySelector('input[name="$name"]')?.attributes['value']
      : f.where((e) => e.key == name).lastOrNull?.value;
  final auswahl = wert('serializedselectedgroups');
  if (auswahl == null) return null;
  final gewaehlt = auswahl.split(';').toSet();
  final namen = {
    for (final o in form.querySelectorAll('select[name="availableGroups"] option'))
      if (!o.classes.contains('grouping')) o.attributes['value'] ?? '': o,
  };
  return [
    for (final e in namen.entries)
      (id: e.key, name: _text(e.value), echt: optionsName(e.value), limit: wert('group_${e.key}_limit') ?? '', gewaehlt: gewaehlt.contains(e.key)),
  ];
}

String _auswahlText(Iterable<_Wahlgruppe> gruppen) {
  final namen = [for (final g in gruppen) if (g.gewaehlt) g.name];
  return namen.isEmpty ? 'keine' : namen.join(' · ');
}

String _limitText(Iterable<_Wahlgruppe> gruppen) => [
      for (final g in gruppen)
        if (g.gewaehlt) '${g.name}: ${g.limit.isEmpty ? 'ohne Wert' : g.limit}',
    ].join(' · ');

/// [wert]: die Namen aller Gruppen, die danach ausgewählt sein sollen. Fehlt
/// eine davon im Kurs, wird nichts gespeichert und die Meldung nennt alle
/// fehlenden: Gruppen legt die App hier nie selbst an (E33).
Gesetzt _gruppenauswahlSetzen(dom.Element form, Felder f, Object? wert) {
  final gruppen = _wahlgruppen(form, f);
  if (gruppen == null) {
    throw MoodleFehler('Gruppenauswahl: Dieses Formular ist keine Gruppenwahl. Nichts gespeichert.');
  }
  if (wert is! List || wert.isEmpty) {
    throw MoodleFehler('Gruppenauswahl: Liste der Gruppennamen erwartet, mindestens einer, '
        'etwa ["Gruppe A", "Gruppe B"]. Nichts gespeichert.');
  }
  final ids = <String>{};
  final fehlend = <String>[];
  for (final name in wert) {
    // A withheld group name (#569) matches as shown and as in Moodle.
    final treffer = gruppen.where((g) => _gleich(g.name, '$name') || _gleich(g.echt, '$name')).toList();
    if (treffer.isEmpty) {
      fehlend.add('$name');
    } else if (treffer.length > 1) {
      throw MoodleFehler('Gruppenauswahl: „$name" ist mehrfach vorhanden. Nichts gespeichert.');
    } else if (!ids.add(treffer.single.id)) {
      throw MoodleFehler('Gruppenauswahl: „$name" ist doppelt angegeben. Nichts gespeichert.');
    }
  }
  if (fehlend.isNotEmpty) {
    final vorhanden = [for (final g in gruppen) g.name];
    throw MoodleFehler('Rückfrage an die Lehrkraft, bevor es weitergeht: Diese Gruppen gibt es im Kurs nicht: '
        '${fehlend.join(', ')} '
        '(vorhanden: ${vorhanden.isEmpty ? 'keine' : vorhanden.join(', ')}). Nichts gespeichert. '
        'Frage, ob sie angelegt werden sollen. Nach dem Ja: in Moodle von Hand, oder mit gruppierung_anlegen '
        '(legt Gruppen nur zusammen mit einer Gruppierung an), danach diesen Aufruf wiederholen.');
  }
  final danach = [
    for (final g in gruppen)
      (id: g.id, name: g.name, echt: g.echt, gewaehlt: ids.contains(g.id),
          // Wie Moodle speichert: eine neu gewählte Gruppe ohne Angabe hat 0.
          limit: ids.contains(g.id) && g.limit.isEmpty ? '0' : g.limit),
  ];
  setze(f, 'serializedselectedgroups', [for (final g in danach) if (g.gewaehlt) ';${g.id}'].join());
  for (final g in danach) {
    if (g.gewaehlt) setze(f, 'group_${g.id}_limit', g.limit);
  }
  final nachher = _auswahlText(danach);
  return Gesetzt(gruppenauswahlSchluessel, 'Gruppenauswahl', _auswahlText(gruppen), nachher, [nachher]);
}

/// Die Namen der Gruppen, die ausgewählt sind und nach [nachher] nicht mehr.
List<String> abgewaehlteGruppen(dom.Element form, Felder nachher) {
  final bleiben = {
    for (final g in _wahlgruppen(form, nachher) ?? const <_Wahlgruppe>[])
      if (g.gewaehlt) g.id,
  };
  return [
    for (final g in _wahlgruppen(form) ?? const <_Wahlgruppe>[])
      if (g.gewaehlt && !bleiben.contains(g.id)) g.name,
  ];
}

/// [wert]: eine Zahl für alle ausgewählten Gruppen oder {Gruppenname: Zahl}.
Gesetzt _gruppenlimitsSetzen(dom.Element form, Felder f, Object? wert) {
  final alleGruppen = _wahlgruppen(form, f) ?? const <_Wahlgruppe>[];
  final gruppen = [for (final g in alleGruppen) if (g.gewaehlt) g];
  if (gruppen.isEmpty) {
    throw MoodleFehler('Gruppenlimits: Dieses Formular hat keine ausgewählten Gruppen. Nichts gespeichert.');
  }
  String zahl(Object? w) {
    final s = '$w'.trim();
    if (!RegExp(r'^\d{1,6}$').hasMatch(s)) {
      throw MoodleFehler('Gruppenlimits: „$w" ist keine ganze Zahl ab 0. Nichts gespeichert.');
    }
    return '${int.parse(s)}';
  }

  final neu = <String, String>{};
  if (wert is Map) {
    for (final e in wert.entries) {
      final treffer = gruppen.where((g) => _gleich(g.name, '${e.key}') || _gleich(g.echt, '${e.key}')).toList();
      if (treffer.length != 1) {
        throw MoodleFehler('Gruppenlimits: „${e.key}" '
            '${treffer.isEmpty ? 'ist keine ausgewählte Gruppe' : 'ist mehrfach vorhanden'} '
            '(ausgewählt: ${gruppen.map((g) => g.name).join(', ')}). Nichts gespeichert.');
      }
      if (neu.containsKey(treffer.single.id)) {
        throw MoodleFehler('Gruppenlimits: „${e.key}" ist doppelt angegeben. Nichts gespeichert.');
      }
      neu[treffer.single.id] = zahl(e.value);
    }
  } else {
    final alle = zahl(wert);
    for (final g in gruppen) {
      neu[g.id] = alle;
    }
  }
  if (neu.isEmpty) throw MoodleFehler('Gruppenlimits: keine Gruppe angegeben. Nichts gespeichert.');
  for (final e in neu.entries) {
    setze(f, 'group_${e.key}_limit', e.value);
  }
  final nachher = _limitText([
    for (final g in gruppen) (id: g.id, name: g.name, echt: g.echt, gewaehlt: true, limit: neu[g.id] ?? g.limit),
  ]);
  return Gesetzt(gruppenlimitsSchluessel, 'Gruppenlimits', _limitText(gruppen), nachher, [nachher]);
}

// ---------------------------------------------------------------------------
// Einstellungen setzen
// ---------------------------------------------------------------------------

/// Eine gesetzte Einstellung: was vorher dastand, was jetzt, und woran die
/// Rückleseprobe erkennt, dass es angekommen ist.
class Gesetzt {
  Gesetzt(this.schluessel, this.label, this.vorher, this.nachher, this.erwartet, {this.auswahlwert, this.klar, this.entfernt});
  final String schluessel;
  final String label;
  final String vorher;
  final String nachher;

  /// Teiltexte, die der zurückgelesene Wert enthalten muss.
  final List<String> erwartet;
  final String? auswahlwert;

  /// Vorher und nachher mit verborgenen Werten, nur für die Lehrkraft in der
  /// App, nie für die KI (A1); null, wenn nichts verborgen ist.
  final ({String vorher, String nachher})? klar;

  /// Was die Änderung in Moodle entfernt, für eine Einstellung, die Daten
  /// löschen kann; null: nicht unterschieden. Leer heißt: löscht nichts, also
  /// jeden Weg erfassen, auf dem Moodle löscht (auch durch Säubern eines Textes).
  final List<String>? entfernt;

  /// Die Zeile der Freigabe.
  String get freigabe => '$label: ${_zeige(klar?.vorher ?? vorher)} → ${_zeige(klar?.nachher ?? nachher)}';

  /// So steht es in der Freigabe: ein leerer Wert als „(leer)", sonst sähe
  /// die Lehrkraft hinter dem Pfeil nichts und wüsste nicht, ob etwas fehlt.
  @override
  String toString() => '$label: ${_zeige(vorher)} → ${_zeige(nachher)}';

  static String _zeige(String w) => w.trim().isEmpty ? '(leer)' : w;
}

bool _gleich(String a, String b) =>
    a.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase() == b.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

bool _istRadio(dom.Element e) => e.localName == 'input' && (e.attributes['type'] ?? '').toLowerCase() == 'radio';

List<dom.Element> _radios(dom.Element form, String name) =>
    form.querySelectorAll('input').where((e) => _istRadio(e) && e.attributes['name'] == name).toList();

String _radioLabel(dom.Element e, dom.Element form) {
  final label = beschriftung(e, form);
  return label.isEmpty ? e.attributes['value'] ?? 'on' : label;
}

bool? _jaNein(Object? w) {
  if (w is bool) return w;
  final s = '$w'.trim().toLowerCase();
  if (const {'ja', 'true', '1', 'an', 'yes'}.contains(s)) return true;
  if (const {'nein', 'false', '0', 'aus', 'no'}.contains(s)) return false;
  return null;
}

/// Setzt ein einzelnes Steuerelement in [f]; gibt den neuen lesbaren Wert
/// zurück (wie [steuerWert]). Auswahl: Text oder value einer Option;
/// Kontrollkästchen: ja oder nein.
String steuerSetzen(dom.Element form, Felder f, dom.Element e, Object? wert, String wo) {
  final name = e.attributes['name']!;
  if (istGeheim(form, e)) {
    throw MoodleFehler('$wo: Dieses Kennwort oder diesen Schlüssel setzt die App nicht; die KI erfährt nur, '
        'ob er gesetzt ist. Die Lehrkraft trägt ihn in Moodle ein. Nichts geändert.');
  }
  switch (e.localName) {
    case 'select':
      if (e.attributes.containsKey('multiple')) {
        throw MoodleFehler('$wo: Mehrfachauswahl wird nicht unterstützt.');
      }
      final optionen = e.querySelectorAll('option');
      final s = '$wert';
      var nachText = _gleichnamigeOptionen(e, s);
      final jetzt = e.querySelectorAll('option').where((o) => o.attributes.containsKey('selected')).lastOrNull;
      if (jetzt != null && nachText.contains(jetzt) && _text(jetzt) == s.trim()) {
        // Unverändert: die gewählte Option bleibt, auch wenn andere gleich heißen.
        nachText = [jetzt];
      } else {
        nachText = _eindeutigeTreffer(e, s);
      }
      if (_mehrdeutig(nachText)) {
        // Nie still eine wählen: Es würde unter Umständen das falsche Ziel.
        final werte = nachText.map((o) => o.attributes['value'] ?? _text(o)).join(', ');
        throw MoodleFehler('$wo: „$s" passt auf mehrere Möglichkeiten (Werte $werte). '
            'Nichts wurde geschrieben. Gib stattdessen den Wert der gemeinten Option an '
            '(einer der genannten Werte), oder mach den Namen in Moodle eindeutig.');
      }
      final o = nachText.firstOrNull ??
          optionen.where((o) => o.attributes['value'] == s).firstOrNull;
      if (o == null) {
        final moeglich = optionen.map(_text).take(20).join(' | ');
        throw MoodleFehler('$wo: „$s" ist keine der Möglichkeiten: $moeglich');
      }
      setze(f, name, o.attributes['value'] ?? _text(o));
      return _text(o);
    case 'textarea':
      setze(f, name, '$wert');
      return '$wert';
    default:
      final typ = (e.attributes['type'] ?? 'text').toLowerCase();
      if (typ == 'radio') {
        final optionen = _radios(form, name);
        final treffer = optionen.where((o) => (o.attributes['value'] ?? 'on') == '$wert' ||
            _gleich(_radioLabel(o, form), '$wert')).toList();
        if (treffer.length != 1 || treffer.single.attributes.containsKey('disabled')) {
          throw MoodleFehler('$wo: „$wert“ ist keine eindeutige, aktivierte Auswahl. Möglichkeiten: '
              '${optionen.where((o) => !o.attributes.containsKey('disabled')).map((o) => _radioLabel(o, form)).join(' | ')}');
        }
        f.removeWhere((x) => x.key == name);
        f.add(MapEntry(name, treffer.single.attributes['value'] ?? 'on'));
        return _radioLabel(treffer.single, form);
      }
      if (typ == 'checkbox') {
        final an = _jaNein(wert);
        if (an == null) throw MoodleFehler('$wo: ja oder nein erwartet, nicht „$wert".');
        final verdeckt = form
            .querySelectorAll('input')
            .where((x) => x.attributes['name'] == name && (x.attributes['type'] ?? '') == 'hidden')
            .firstOrNull;
        if (an) {
          setze(f, name, e.attributes['value'] ?? '1');
        } else if (verdeckt != null) {
          setze(f, name, verdeckt.attributes['value'] ?? '0');
        } else {
          f.removeWhere((x) => x.key == name);
        }
        return an ? 'ja' : 'nein';
      }
      setze(f, name, '$wert');
      return '$wert';
  }
}

/// Setzt ein Datum: „aus" oder „JJJJ-MM-TT SS:MM" (ohne Uhrzeit: 00:00).
String _setzeDatum(Felder f, _Zeile z, Object? wert) {
  final s = '$wert'.trim();
  final aktiv = _datumsteil(z.steuer, 'enabled');
  if (s.toLowerCase() == 'aus') {
    if (aktiv == null) throw MoodleFehler('${z.label}: lässt sich nicht abschalten.');
    f.removeWhere((x) => x.key == aktiv.attributes['name']);
    return 'aus';
  }
  final m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})(?:[ T](\d{1,2}):(\d{2}))?$').firstMatch(s);
  if (m == null) throw MoodleFehler('${z.label}: „$s" ist kein Datum der Form JJJJ-MM-TT SS:MM oder „aus".');
  final teile = {
    'year': int.parse(m.group(1)!),
    'month': int.parse(m.group(2)!),
    'day': int.parse(m.group(3)!),
    'hour': int.parse(m.group(4) ?? '0'),
    'minute': int.parse(m.group(5) ?? '0'),
  };
  for (final t in teile.entries) {
    final sel = _datumsteil(z.steuer, t.key);
    if (sel == null) continue;
    final ok = sel.querySelectorAll('option').any((o) => o.attributes['value'] == '${t.value}');
    if (!ok) throw MoodleFehler('${z.label}: ${t.key} ${t.value} ist nicht wählbar.');
    setze(f, sel.attributes['name']!, '${t.value}');
  }
  if (aktiv != null) setze(f, aktiv.attributes['name']!, aktiv.attributes['value'] ?? '1');
  String zwei(int n) => '$n'.padLeft(2, '0');
  final d = '${teile['year']}-${zwei(teile['month']!)}-${zwei(teile['day']!)}';
  return _datumsteil(z.steuer, 'hour') == null ? d : '$d ${zwei(teile['hour']!)}:${zwei(teile['minute']!)}';
}

/// Setzt Einstellungen nach Schlüssel (wie in einstellungen.json):
///   Zeile mit einem Steuerelement: Wert als Text („Nein", „20", „ja");
///   Datum: „JJJJ-MM-TT SS:MM" oder „aus";
///   Zeile mit mehreren Steuerelementen: {Beschriftung: Wert, …}.
/// Wirft MoodleFehler bei Unbekanntem -- dann wird gar nichts geschrieben.
List<Gesetzt> einstellungenSetzen(dom.Element form, Felder f, Map<String, Object?> aenderungen) {
  // Questionnaire: no public or foreign templates, and nothing that lets Moodle
  // delete responses later.
  if (wertIn(f, 'modulename') == 'questionnaire') {
    for (final k in const ['create', 'removeafter']) {
      if (aenderungen.containsKey(k)) {
        throw MoodleFehler('Die Einstellung „$k" einer Befragung setzt die App nicht. Nichts geändert.');
      }
    }
  }
  final zeilen = {for (final z in _zeilen(form)) z.schluessel: z};
  final aus = <Gesetzt>[];
  // Die Auswahl zuerst: Die Limits gelten für die Gruppen, die danach gewählt sind.
  final geordnet = [
    ...aenderungen.entries.where((e) => e.key == gruppenauswahlSchluessel),
    ...aenderungen.entries.where((e) => e.key != gruppenauswahlSchluessel),
  ];
  for (final a in geordnet) {
    if (a.key == gruppenauswahlSchluessel) {
      aus.add(_gruppenauswahlSetzen(form, f, a.value));
      continue;
    }
    if (a.key == gruppenlimitsSchluessel) {
      aus.add(_gruppenlimitsSetzen(form, f, a.value));
      continue;
    }
    if (a.key == targetCourseKey && zeilen[a.key] != null) {
      aus.add(_setTargetCourse(form, f, zeilen[a.key]!, a.value));
      continue;
    }
    if (a.key == choiceOptionsKey) {
      aus.add(setChoiceOptions(form, f, a.value));
      continue;
    }
    if (a.key == overallFeedbackKey) {
      aus.add(setOverallFeedback(form, f, a.value));
      continue;
    }
    final z = zeilen[a.key];
    if (z == null) {
      if (a.key.startsWith('seb_')) throw MoodleFehler(sebFehltText(a.key));
      throw MoodleFehler('Einstellung „${a.key}" gibt es in diesem Formular nicht. '
          'Schlüssel stehen in einstellungen.json.');
    }
    final vorher = _zeilenwert(z, form);
    if (z.istDatum) {
      final n = _setzeDatum(f, z, a.value);
      aus.add(Gesetzt(z.schluessel, z.label, vorher, n, [n]));
    } else if (z.steuer.length == 1 || z.typ == 'radio') {
      var n = steuerSetzen(form, f, z.steuer.first, a.value, z.label);
      ({String vorher, String nachher})? klar;
      // Verglichen wird, was beim Zurücklesen dasteht -- sonst schlüge das
      // Entfernen immer fehl, und ein ignoriertes bestünde.
      if (z.schluessel == 'availabilityconditionsjson') {
        final feld = z.steuer.single.attributes['name']!;
        final aktuell = z.steuer.single.text;
        final gesendet = profilwerteEinsetzen(n, aktuell);
        setze(f, feld, gesendet);
        n = _voraussetzungen(gesendet);
        if (n.contains(verborgenerWert) || vorher.contains(verborgenerWert)) {
          klar = (vorher: aktuell.trim(), nachher: gesendet);
        }
      }
      aus.add(Gesetzt(z.schluessel, z.label, vorher, n, [n], klar: klar,
          auswahlwert: z.typ == 'radio' ? f.lastWhere((e) => e.key == z.schluessel).value : null));
    } else {
      final werte = a.value;
      if (werte is! Map) {
        final moeglich = z.steuer.map((s) => _nameInZeile(s, form, z.steuer)).join(', ');
        throw MoodleFehler('${z.label}: mehrere Angaben -- als {Beschriftung: Wert} übergeben ($moeglich).');
      }
      final teile = <String>[];
      for (final w in werte.entries) {
        final s = z.steuer.where((s) => _gleich(_nameInZeile(s, form, z.steuer), '${w.key}')).firstOrNull;
        if (s == null) {
          final moeglich = z.steuer.map((s) => _nameInZeile(s, form, z.steuer)).join(', ');
          throw MoodleFehler('${z.label}: „${w.key}" gibt es nicht ($moeglich).');
        }
        teile.add('${_nameInZeile(s, form, z.steuer)}: ${steuerSetzen(form, f, s, w.value, '${z.label}/${w.key}')}');
      }
      aus.add(Gesetzt(z.schluessel, z.label, vorher, teile.join(' · '), teile));
    }
  }
  // Erst wenn alles gesetzt ist: Modus und abhängige Felder kommen oft zusammen.
  sebPruefen(f, aenderungen.keys);
  return aus;
}

/// The control [name] as [einstellungenSetzen] expects it: the key of its row
/// and [value], or `{label: value}` if the row holds several controls. Null if
/// the form offers no such control, for example because Moodle has frozen it.
({String key, Object value})? settingOfControl(dom.Element form, String name, String value) {
  for (final z in _zeilen(form)) {
    for (final s in z.steuer) {
      if (s.attributes['name'] != name) continue;
      return (key: z.schluessel, value: z.steuer.length == 1 ? value : {_nameInZeile(s, form, z.steuer): value});
    }
  }
  return null;
}

/// The course a subcourse (mod_subcourse) takes its grades from.
const String targetCourseKey = 'refcourse';

/// Sets the target course of a subcourse. [value] names its number and its name;
/// both must meet in one choice the form offers. Never a silent choice, never
/// the own course, never none (#212).
Gesetzt _setTargetCourse(dom.Element form, Felder f, _Zeile z, Object? value) {
  final number = value is Map ? int.tryParse('${value['kurs']}') : null;
  final name = value is Map ? value['name'] : null;
  if (number == null || name is! String || name.trim().isEmpty) {
    throw MoodleFehler('${z.label} (refcourse): Kursnummer und Kursname verlangt, als '
        '{"kurs": 12, "name": "Kursname"}. Nichts gespeichert.');
  }
  if ('$number' == f.where((e) => e.key == 'course').lastOrNull?.value) {
    throw MoodleFehler('${z.label}: Kurs $number ist der eigene Kurs. Nichts gespeichert.');
  }
  final select = z.steuer.single;
  final option = number <= 0
      ? null
      : select.querySelectorAll('option').where((o) => o.attributes['value'] == '$number').firstOrNull;
  if (option == null) {
    throw MoodleFehler('${z.label}: Kurs $number steht in diesem Formular nicht zur Auswahl '
        '(nicht vorhanden oder nicht erlaubt). Nichts gespeichert.');
  }
  final offered = _courseNameOfOption(_text(option));
  if (offered == null || !(_gleich(offered, name) || offered.toLowerCase().endsWith(' / ${name.trim().toLowerCase()}'))) {
    throw MoodleFehler('${z.label}: Der Name „$name" passt nicht zu Kurs $number, der hier „${_text(option)}" '
        'heißt. Nichts gespeichert.');
  }
  final before = steuerWert(select);
  setze(f, select.attributes['name']!, '$number');
  return Gesetzt(z.schluessel, z.label, before, _text(option), [_text(option)], auswahlwert: '$number');
}

/// „Category / full name" of an option „Category / full name (short name)",
/// with white space joined; null without a short name. Hidden courses carry a
/// translated suffix after the short name („*hidden*"), so everything after the
/// last parenthesis goes. A suffix with parentheses of its own would leave the
/// short name standing: then no name matches, never a wrong one.
String? _courseNameOfOption(String option) {
  final s = option.replaceAll(RegExp(r'\s+'), ' ').trim();
  var depth = 0;
  for (var i = s.lastIndexOf(')'); i >= 0; i--) {
    if (s[i] == ')') depth++;
    if (s[i] == '(' && --depth == 0) return s.substring(0, i).trim();
  }
  return null;
}

/// The chosen target course in [f] as an approval shows it; null if the form
/// offers no such choice.
String? targetCourseText(dom.Element form, Felder f) {
  final number = f.where((e) => e.key == targetCourseKey).lastOrNull?.value;
  final option = form
      .querySelectorAll('select[name="$targetCourseKey"] option')
      .where((o) => o.attributes['value'] == number)
      .firstOrNull;
  return option == null ? null : '${_text(option)} (Kursnummer $number)';
}

/// Why a subcourse form must not be saved with the values [f], or null.
String? targetCourseBlocker(dom.Element form, Felder f) {
  String? value(String k) => f.where((e) => e.key == k).lastOrNull?.value;
  if (form.querySelector('[name="refcoursecurrent"]') != null) {
    return 'Unterkurs: Der bisherige Zielkurs ist nicht mehr wählbar. moocp ändert diesen Unterkurs nicht, '
        'damit der Zielkurs nicht still wechselt; die Lehrkraft ändert ihn in Moodle. Nichts gespeichert.';
  }
  final number = int.tryParse(value(targetCourseKey) ?? '') ?? 0;
  if (number <= 0 || '$number' == value('course')) {
    return 'Unterkurs: Es ist kein Zielkurs gewählt; den verlangt die Einstellung refcourse als '
        '{"kurs": Kursnummer, "name": "Kursname"}. Nichts gespeichert.';
  }
  return null;
}

/// Je Feldname die Zeile, zu der er gehört.
Map<String, ({String schluessel, String label})> zeilenJeFeld(dom.Element form) => {
      for (final z in _zeilen(form))
        for (final e in z.steuer) e.attributes['name']!: (schluessel: z.schluessel, label: z.label),
    };

/// Die Felder, die ein Speichern ändern soll: die von [einstellungenSetzen]
/// (Schlüssel wie dort), die Editorfelder [editoren] und mit [name] die von
/// [nameSetzen]. Alles andere hält die letzte Kontrolle an.
Set<String> geaenderteFelder(
  dom.Element form, {
  Iterable<String> einstellungen = const [],
  Iterable<String> editoren = const [],
  bool name = false,
}) {
  final zeilen = {for (final z in _zeilen(form)) z.schluessel: z};
  return {
    for (final k in einstellungen) ...[
      k,
      for (final e in zeilen[k]?.steuer ?? const <dom.Element>[]) e.attributes['name']!,
      if (k == overallFeedbackKey) ...['feedbacktext', 'feedbackboundaries', overallFeedbackCounter],
      if (k == choiceOptionsKey) ...['option', 'limit', 'optionid', choiceOptionsCounter],
      if (k == gruppenauswahlSchluessel || k == gruppenlimitsSchluessel) ...[
        'serializedselectedgroups',
        for (final g in _wahlgruppen(form) ?? const <_Wahlgruppe>[]) 'group_${g.id}_limit',
      ],
    ],
    for (final k in editoren) '$k[text]',
    if (name) ...['name', 'title', 'name[value]', 'name[customize]', 'usedefaultname'],
  };
}

/// Die Einstellungen, die die Übersicht immer zeigt, neben denen der
/// Artbeschreibung; der Rest steht in einstellungen.json.
const List<String> immerZeigen = ['visible', 'availabilityconditionsjson'];

/// Die Gruppenlisten einer Gruppenwahl aus den Hidden-Feldern, ohne Reihenfolge.
Map<String, String> wahlgruppenWerte(Felder felder) {
  final auswahl = wertIn(felder, 'serializedselectedgroups');
  if (auswahl == null) return const {};
  final ids = auswahl.split(';').where((id) => id.isNotEmpty).toList()..sort();
  return {
    'serializedselectedgroups': ids.join(';'),
    for (final id in ids) 'group_${id}_limit': wertIn(felder, 'group_${id}_limit') ?? '',
  };
}

/// Ob zwei Formulare einer Gruppenwahl dieselbe Gruppenauswahl samt Limits tragen.
bool gleicheWahlgruppen(Felder a, Felder b) =>
    gleicheWerte(wahlgruppenWerte(a), wahlgruppenWerte(b));

bool gleicheWerte(Map<String, String> a, Map<String, String> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
