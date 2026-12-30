// Reine HTML-Seitenangaben, Formularsuche, Browser-Felder und Zeilen-Erkennung
// für Moodle-Bearbeitungsformulare.

import 'dart:convert';

import 'package:html/dom.dart' as dom;

import '../choice_options.dart';
import '../gruppen_ausgabe.dart';
import '../moodle_antwort.dart';
import '../overall_feedback.dart';
import '../sperrliste.dart';

/// The course a subcourse (mod_subcourse) takes its grades from.
const String targetCourseKey = 'refcourse';

// Reine HTML-Seitenangaben und Formularsuche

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

/// Completion-rule settings that Moodle freezes when learner completions exist
/// (`completion/classes/form/form_trait.php`), excluding `completionexpected`
/// which stays editable.
final _completionRuleKey = RegExp(r'^(?:completion(?!expected)|conditionsgroup$)');

/// Whether [key] is a completion-rule setting frozen by Moodle once learner
/// completions exist.
bool isCompletionRuleSetting(String key) => _completionRuleKey.hasMatch(key);

/// Whether Moodle froze the completion settings of [form] because learner
/// completions already exist (`unlockcompletion` button, `completionunlocked=0`,
/// or all `completion` controls disabled).
bool hasFrozenCompletion(dom.Element form) {
  if (form.querySelector('[name="unlockcompletion"]') != null ||
      wertIn(formularFelder(form), 'completionunlocked') == '0') {
    return true;
  }
  final completion = [
    for (final e in form.querySelectorAll('input[name="completion"], select[name="completion"]'))
      if ((e.attributes['type'] ?? 'text').toLowerCase() != 'hidden') e,
  ];
  return completion.isNotEmpty && completion.every((e) => e.attributes.containsKey('disabled'));
}

/// Whether `gradepass` is frozen/disabled or omitted alongside frozen completion
/// settings (e.g. pass-grade completion with existing learner completions).
bool hasFrozenGradePass(dom.Element form) {
  if (!hasFrozenCompletion(form)) return false;
  final controls = [
    for (final e in form.querySelectorAll('input[name="gradepass"], select[name="gradepass"]'))
      if ((e.attributes['type'] ?? 'text').toLowerCase() != 'hidden') e,
  ];
  return controls.isEmpty || controls.every((e) => e.attributes.containsKey('disabled'));
}

/// Whether [form] has active completion tracking (either an active `completion`
/// value other than `0`, or completion settings already frozen by Moodle).
bool hasActiveCompletion(dom.Element form) {
  if (hasFrozenCompletion(form)) return true;
  final value = wertIn(formularFelder(form), 'completion')?.trim();
  return value != null && value.isNotEmpty && value != '0';
}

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
      optionPasst(domText(o), text) || optionPasst(optionsName(o), text) || o.attributes['value'] == text)) {
    return;
  }
  throw GruppierungFehlt(text, kurs, [
    for (final o in optionen)
      if (o.attributes['value'] != '0') domText(o),
  ]);
}

// Felder wie ein Browser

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
  // Ratingallocate validates the stored strategy on every save, even when
  // its select is disabled after the first choice (mod_form.php).
  if (wertIn(aus, 'modulename') == 'ratingallocate' && wertIn(aus, 'strategy') == null) {
    final frozen = form.querySelector('select[name="strategy"][disabled]');
    final stored = frozen?.querySelector('option[selected]') ?? frozen?.querySelector('option');
    if (stored?.attributes['value'] case final value?) aus.add(MapEntry('strategy', value));
  }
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

// Gemeinsame Zeilen- und DOM-Helfer sowie Ergebnismodell

/// Eine gesetzte Einstellung: was vorher dastand, was jetzt, und woran die
/// Rückleseprobe erkennt, dass es angekommen ist.
class Gesetzt {
  Gesetzt(this.schluessel, this.label, this.vorher, this.nachher,
      {this.teile, this.auswahlwert, this.klar, this.entfernt});
  final String schluessel;
  final String label;
  final String vorher;
  final String nachher;

  /// Bei einer Zeile mit mehreren Angaben die gesetzten, je Name ein Wert.
  final Map<String, String>? teile;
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

  /// Ob [gelesen], der zurückgelesene Wert der Zeile, zeigt, was gesetzt wurde.
  /// Ohne [auswahlwert]: Den vergleicht der Aufrufer selbst.
  bool angekommen(String gelesen) {
    final t = teile;
    if (t == null) return _gleich(nachher, gelesen);
    final da = gelesen.split(' · ');
    return t.entries.every(
      (teil) => da.any((d) => d.startsWith('${teil.key}: ') && _gleich(teil.value, d.substring(teil.key.length + 2))),
    );
  }

  /// Gleich bis auf Leerraum am Rand; Zahlen als Zahl („5" und „5,00").
  /// Leer („–" beim Lesen) passt nur zu leer.
  bool _gleich(String gesendet, String gelesen) {
    String roh(String s) {
      final t = s.replaceAll('\r\n', '\n').trim();
      return t == '–' ? '' : t;
    }

    final a = roh(gesendet), b = roh(gelesen);
    if (a == b) return true;
    // Moodle schreibt Dateitypen um: „pdf" wird „.pdf".
    if (schluessel.endsWith('filetypes')) return _dateitypen(a) == _dateitypen(b);
    if (_immerText.contains(schluessel)) return false;
    // Nur mit Komma oder Punkt: „007" bleibt von „7" verschieden.
    final zahl = RegExp(r'^-?\d+([.,]\d+)?$');
    return '$a$b'.contains(RegExp('[.,]')) &&
        zahl.hasMatch(a) &&
        zahl.hasMatch(b) &&
        double.parse(a.replaceAll(',', '.')) == double.parse(b.replaceAll(',', '.'));
  }

  /// Text, auch wenn er wie eine Zahl aussieht: Name, ID-Nummer, Kennwörter
  /// (E49). Am Feldtyp lässt sich das nicht ablesen, Höchstpunkte sind auch
  /// „text".
  static const _immerText = {'name', 'cmidnumber', 'password', 'quizpassword', 'seb_quitpassword'};

  static String _dateitypen(String s) => [
        for (final t in s.toLowerCase().split(RegExp(r'[,;\s]+')))
          if (t.isNotEmpty) t.startsWith('.') ? t.substring(1) : t,
      ].join(',');
}

class FormularZeile {
  FormularZeile(this.schluessel, this.label, this.typ, this.steuer, this.verborgen);
  final String schluessel;
  final String label;
  final String typ;
  final List<dom.Element> steuer;
  final bool verborgen;

  bool get istDatum => typ == 'date_time_selector' || typ == 'date_selector';
}

String domText(dom.Element? e) => (e?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

bool hatKlasse(dom.Element e, String klasse) => e.classes.contains(klasse);

bool textGleich(String a, String b) =>
    a.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase() == b.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

bool istRadio(dom.Element e) => e.localName == 'input' && (e.attributes['type'] ?? '').toLowerCase() == 'radio';

/// The sibling hidden input Moodle puts next to a frozen checked radio
/// (`core_form/element-radio`, `MoodleQuickForm_radio::getFrozenHtml`).
dom.Element? _frozenHiddenRadio(dom.Element e) {
  if (!istRadio(e) || !e.attributes.containsKey('disabled')) return null;
  for (final sibling in e.parent?.children ?? const <dom.Element>[]) {
    if (sibling.localName == 'input' &&
        (sibling.attributes['type'] ?? '').toLowerCase() == 'hidden' &&
        (sibling.attributes['name']?.isNotEmpty ?? false)) {
      return sibling;
    }
  }
  return null;
}

/// Field name of a control: its `name` attribute, or the sibling hidden input
/// Moodle pairs with a frozen checked radio.
String? controlName(dom.Element e) {
  final name = e.attributes['name'];
  if (name != null && name.isNotEmpty) return name;
  return _frozenHiddenRadio(e)?.attributes['name'];
}

/// Submitted value of a radio input, falling back to a frozen sibling hidden input.
String radioValue(dom.Element e) => e.attributes['value'] ?? _frozenHiddenRadio(e)?.attributes['value'] ?? 'on';

List<dom.Element> radios(dom.Element form, String name) => form.querySelectorAll('input').where((e) {
      if (!istRadio(e)) return false;
      final own = controlName(e);
      if (own != null) return own == name;
      // Unchecked frozen radios carry neither `name` nor a hidden sibling;
      // Moodle gives them `id="id_<name>_<value>"`.
      if (!e.attributes.containsKey('disabled')) return false;
      final value = e.attributes['value'];
      return value != null && value.isNotEmpty && e.id == 'id_${name}_$value';
    }).toList();

String radioLabel(dom.Element e, dom.Element form) {
  final label = beschriftung(e, form);
  return label.isEmpty ? radioValue(e) : label;
}

List<FormularZeile> formularZeilen(dom.Element form) {
  final aus = <FormularZeile>[];
  final gesehen = <String>{};
  for (final zeile in form.querySelectorAll('div.fitem')) {
    if (!hatKlasse(zeile, 'row')) continue;
    final element = zeile.children.where((c) => hatKlasse(c, 'felement') || hatKlasse(c, 'checkbox')).firstOrNull;
    if (element == null) continue;
    final typ = element.attributes['data-fieldtype'] ?? (hatKlasse(element, 'checkbox') ? 'checkbox' : '');
    if (const {'editor', 'filemanager', 'submit', 'button', 'static', 'hidden'}.contains(typ)) continue;
    if (element.querySelector('textarea[name\$="[text]"]') != null) continue;

    final steuer = [
      for (final e in element.querySelectorAll('input, select, textarea'))
        if (controlName(e) != null &&
            !const {'hidden', 'submit', 'button', 'image', 'reset', 'file'}
                .contains((e.attributes['type'] ?? '').toLowerCase()))
          e
    ];
    if (steuer.isEmpty) continue;
    // The boundaries of the overall feedback are one setting together.
    if (steuer.every((s) => isBoundaryField(controlName(s)!))) continue;
    // So are the answer options of a choice.
    if (hasChoiceOptions(form) && steuer.every((s) => isChoiceOptionField(controlName(s)!))) continue;
    // Moodle kann jede Option als eigene fitem-Zeile rendern; der Name bindet die Gruppe.
    if (steuer.every(istRadio) && steuer.map(controlName).toSet().length == 1) {
      final name = controlName(steuer.first)!;
      if (!gesehen.add(name)) continue;
      final gruppe = radios(form, name);
      dom.Element? eltern = zeile.parent;
      while (eltern != null && eltern.localName != 'fieldset') {
        eltern = eltern.parent;
      }
      final label = domText(eltern?.querySelector('legend'));
      aus.add(FormularZeile(name, label.isEmpty ? name : label, 'radio', gruppe, hatKlasse(zeile, 'd-none')));
      continue;
    }
    final control = steuer.length == 1 ? controlName(steuer.single) : null;
    // Keep PHP's field names for strategy settings, regardless of the ID
    // Moodle gives the row. The same names drive the pre-send comparison.
    final strategyOption = control != null && control.startsWith('strategyopt[') ? control : null;
    final schluessel = strategyOption ?? zeile.attributes['data-groupname'] ??
        (zeile.id.isNotEmpty
            ? zeile.id.replaceFirst(RegExp(r'^(fitem_fgroup_id_|fitem_id_|fgroup_id_)'), '')
            : controlName(steuer.first)!);
    if (!gesehen.add(schluessel)) continue;
    var label = domText(zeile.children.where((c) => hatKlasse(c, 'col-form-label')).firstOrNull);
    if (label.isEmpty && steuer.length == 1) label = beschriftung(steuer.single, form);
    // An empty label would start the line in approval and answer with a colon.
    if (label.isEmpty) label = schluessel.startsWith('completion') ? 'Abschlussbedingungen' : schluessel;
    aus.add(FormularZeile(schluessel, label, typ, steuer, hatKlasse(zeile, 'd-none')));
  }
  return aus;
}

/// Beschriftung eines einzelnen Steuerelements: label for=id oder das
/// umschließende label.
String beschriftung(dom.Element e, dom.Element form) {
  final id = e.id;
  if (id.isNotEmpty) {
    final l = form.querySelectorAll('label').where((l) => l.attributes['for'] == id).firstOrNull;
    if (l != null && domText(l).isNotEmpty) return domText(l);
  }
  dom.Element? x = e.parent;
  while (x != null && x.localName != 'label' && !hatKlasse(x, 'felement')) {
    x = x.parent;
  }
  return x?.localName == 'label' ? domText(x) : '';
}

/// Wie ein Steuerelement in einer Zeile mit mehreren heißt: seine Beschriftung,
/// ohne eine sein Feldname (die Zahl neben „Einträge anlegen" hat keine),
/// ebenso wenn ein früheres in [zeile] schon so heißt (Datenbank: Kästchen und
/// Zahl des Abschlusses).
String nameInZeile(dom.Element e, dom.Element form, List<dom.Element> zeile) {
  final b = beschriftung(e, form);
  final vergeben = zeile.takeWhile((s) => s != e).any((s) => textGleich(beschriftung(s, form), b));
  return b.isEmpty || vergeben ? e.attributes['name'] ?? '' : b;
}

dom.Element? datumsteil(List<dom.Element> steuer, String n) =>
    steuer.where((e) => (e.attributes['name'] ?? '').endsWith('[$n]')).firstOrNull;
