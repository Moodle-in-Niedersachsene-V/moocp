// Einstellungen aus Moodle-Bearbeitungsformularen lesen und filtern (E50).

import 'package:html/dom.dart' as dom;

import '../choice_options.dart';
import '../geheimfelder.dart';
import '../gruppen_ausgabe.dart';
import '../overall_feedback.dart';
import '../profilfeld_werte.dart';
import 'gruppenwahl.dart';
import 'seite.dart';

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
      : {
          'schluessel': schluessel,
          'label': label,
          'wert': wert,
          if (verborgen) 'verborgen': true,
          if (optionen != null) 'optionen': optionen,
          if (auswahlwert != null) 'auswahlwert': auswahlwert,
          if (nummer != null) 'nummer': nummer,
        };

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
int? _gruppierungsNummer(FormularZeile z) {
  if (!gruppierungsSchluessel.contains(z.schluessel) || z.steuer.length != 1 || z.steuer.single.localName != 'select') {
    return null;
  }
  final gewaehlt =
      z.steuer.single.querySelectorAll('option').where((o) => o.attributes.containsKey('selected')).lastOrNull;
  final n = int.tryParse(gewaehlt?.attributes['value'] ?? '');
  return n == null || n == 0 ? null : n;
}

/// Lesbarer Wert eines einzelnen Steuerelements: Text der gewählten Option,
/// „ja"/„nein" bei Kontrollkästchen, sonst der Wert.
String steuerWert(dom.Element e) {
  switch (e.localName) {
    case 'select':
      final gewaehlt = e.querySelectorAll('option').where((o) => o.attributes.containsKey('selected')).toList();
      if (e.attributes.containsKey('multiple')) {
        return gewaehlt.isEmpty ? '–' : gewaehlt.map(domText).join(', ');
      }
      final o = gewaehlt.isNotEmpty ? gewaehlt.last : e.querySelector('option');
      return o == null ? '–' : domText(o);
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

String _datum(List<dom.Element> steuer) {
  String? teil(String n) {
    final s = datumsteil(steuer, n);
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
String voraussetzungenFormatieren(String json) {
  final j = json.trim();
  return j.isEmpty || RegExp(r'"c"\s*:\s*\[\s*\]').hasMatch(j) ? 'keine' : profilwerteVerbergen(j);
}

String zeilenwert(FormularZeile z, dom.Element form) {
  if (z.istDatum) return _datum(z.steuer);
  if (z.typ == 'radio') {
    final s = z.steuer.where((s) => s.attributes.containsKey('checked')).firstOrNull;
    return s == null ? '–' : radioLabel(s, form);
  }
  if (z.schluessel == 'availabilityconditionsjson') {
    return voraussetzungenFormatieren(z.steuer.single.text);
  }
  String wert(dom.Element s) => istGeheim(form, s) ? geheimWert(s) : steuerWert(s);
  if (z.steuer.length == 1) return wert(z.steuer.single);
  return [
    for (final s in z.steuer) '${nameInZeile(s, form, z.steuer)}: ${wert(s)}'
  ].join(' · ');
}

/// Optionen von [select], deren Anzeigetext dem von [text] gleicht und deren
/// Wert sich unterscheidet. Gleichnamige Ziele (etwa zwei Aktivitäten mit
/// demselben Namen) sind so nicht zu unterscheiden; gemeldet, nicht aufgelöst.
List<dom.Element> gleichnamigeOptionen(dom.Element select, String text) => [
      for (final o in select.querySelectorAll('option'))
        // A withheld group name (#569) matches as shown and as in Moodle.
        if (textGleich(domText(o), text) || textGleich(optionsName(o), text)) o
    ];

bool istMehrdeutig(List<dom.Element> treffer) =>
    treffer.map((o) => o.attributes['value'] ?? domText(o)).toSet().length > 1;

/// Wie [gleichnamigeOptionen], zieht aber genau einen exakten Treffer
/// (mit gleicher Groß-/Kleinschreibung) vor -- etwa „a., b., c., ..." neben
/// „A., B., C., ..." bei „Antworten nummerieren?".
List<dom.Element> eindeutigeTreffer(dom.Element select, String text) {
  final nachText = gleichnamigeOptionen(select, text);
  if (!istMehrdeutig(nachText)) return nachText;
  final exakt = nachText.where((o) => domText(o) == text.trim() || optionsName(o) == text.trim()).toList();
  return exakt.length == 1 ? exakt : nachText;
}

/// Auswahlfelder, deren gerade gewählter Anzeigetext auf mehrere Optionen mit
/// verschiedenem Wert passt (auch bei exakter Groß-/Kleinschreibung):
/// einstellungen.json zeigt nur den Text; andere Felder lassen sich mit
/// aendern normal ändern, eine Änderung dieses Felds per Anzeigetext bricht ab.
/// Jeder Eintrag nennt Beschriftung und Schlüssel.
List<String> mehrdeutigeAuswahlfelder(dom.Element form) => [
      for (final z in formularZeilen(form))
        for (final e in z.steuer)
          if (e.localName == 'select' &&
              !e.attributes.containsKey('multiple') &&
              istMehrdeutig(eindeutigeTreffer(e, steuerWert(e))))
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
            Einstellung.ungeprueft(k, domText(zeile.children.where((c) => hatKlasse(c, 'col-form-label')).firstOrNull)),
    ];

/// The name of an editor or file area without its number (`feedbacktext[0]`,
/// as row id also `feedbacktext_0`).
String feldname(String k) => k.replaceFirst(RegExp(r'(\[\d+\]|_\d+)$'), '');

// A secret reads only as set or not set, and is never set by the app.
bool _ohneFreitext(dom.Element form, FormularZeile z) =>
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
  for (final z in formularZeilen(form)) {
    if (!zeilen.contains(z.schluessel)) continue;
    for (final s in z.steuer) {
      var e = s.parent;
      while (e != null && !hatKlasse(e, 'felement') && !hatKlasse(e, 'checkbox')) {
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
      for (final z in formularZeilen(form))
        Einstellung(
          z.schluessel,
          z.label,
          zeilenwert(z, form),
          verborgen: z.verborgen,
          typ: z.typ,
          ohneFreitext: _ohneFreitext(form, z),
          nummer: _gruppierungsNummer(z),
          // Two courses can carry the same text: the target course also by number.
          auswahlwert: z.schluessel == targetCourseKey
              ? formularFelder(form).where((f) => f.key == targetCourseKey).lastOrNull?.value
              : z.typ != 'radio'
                  ? null
                  : z.steuer
                      .where((s) => s.attributes.containsKey('checked'))
                      .map((s) => s.attributes['value'] ?? 'on')
                      .firstOrNull,
          optionen: z.typ != 'radio'
              ? null
              : [
                  for (final s in z.steuer)
                    {
                      'wert': s.attributes['value'] ?? 'on',
                      'label': radioLabel(s, form),
                      if (s.attributes.containsKey('disabled')) 'deaktiviert': true,
                    }
                ],
        ),
      if (hasOverallFeedback(form)) readOverallFeedback(formularFelder(form)),
      if (hasChoiceOptions(form)) readChoiceOptions(formularFelder(form)),
      if (wahlgruppen(form) case final gruppen?) ...[
        Einstellung(gruppenauswahlSchluessel, 'Gruppenauswahl', auswahlText(gruppen)),
        if (gruppen.any((g) => g.gewaehlt))
          Einstellung(gruppenlimitsSchluessel, 'Gruppenlimits', limitText(gruppen)),
      ],
    ];

/// Je Feldname die Zeile, zu der er gehört.
Map<String, ({String schluessel, String label})> zeilenJeFeld(dom.Element form) => {
      for (final z in formularZeilen(form))
        for (final e in z.steuer) e.attributes['name']!: (schluessel: z.schluessel, label: z.label),
    };

/// Die Einstellungen, die die Übersicht immer zeigt, neben denen der
/// Artbeschreibung; der Rest steht in einstellungen.json.
const List<String> immerZeigen = ['visible', 'availabilityconditionsjson'];
