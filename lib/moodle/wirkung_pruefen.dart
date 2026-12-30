// What a settings change may touch at a described activity (E50). Nothing is
// written here; this runs before anyone is asked.
import 'package:html/dom.dart' as dom;

import 'artbeschreibung/arten.dart' show Wirkung, artbeschreibung, offeneInhaltsfelder, wirkungVon;
import 'artbeschreibung/arten.dart' as arten show Einstellung;
import 'formular.dart';
import 'moodle_antwort.dart';

/// Of [schluessel] those whose effect on an activity of [modul] nobody has
/// checked. Empty for unknown types, which have their own rule.
List<String> ohneGepruefteWirkung(String? modul, Iterable<String> schluessel) {
  final art = artbeschreibung(modul);
  return art == null ? const [] : [for (final k in schluessel) if (wirkungVon(art, k) == null) k];
}

/// Throws, before anything is asked or set, if a change to [schluessel] is not
/// allowed: locked settings of an existing activity ([url] its form in Moodle;
/// null when creating, where they may still be chosen), and unchecked choice
/// lists and free texts, whose options or values may name persons (A1).
void einstellungenZulassen(String? modul, dom.Element form, Iterable<String> schluessel,
    {String? url, Iterable<String> bereiche = const []}) {
  final art = artbeschreibung(modul);
  if (art == null) return;
  final zeilen = {for (final e in einstellungenLesen(form)) e.schluessel: e};
  final ort = url == null
      ? 'Nach dem Anlegen in Moodle selbst: Bearbeitungsformular der Aktivität. Nichts angelegt.'
      : 'In Moodle selbst: Bearbeitungsformular der Aktivität, $url. Nichts gespeichert.';
  final setupKeys = switch (modul) {
    'etherpadlite' => {'groupmode', if (url != null) 'name'},
    'hotquestion' => {'anonymouspost', 'authorhide', if (url != null) 'name'},
    _ => null,
  };
  for (final k in schluessel) {
    final wirkung = wirkungVon(art, k);
    final name = '„${zeilen[k]?.label ?? k}" ($k)';
    if (setupKeys != null && !setupKeys.contains(k)) {
      throw MoodleFehler('${art.bezeichnung}: Diese Einstellung bleibt wie in Moodle: $name. $ort');
    }
    if (url != null && wirkung?.wirkung == Wirkung.gesperrt) {
      throw MoodleFehler('Die Einstellung $name setzt die App nicht an einer bestehenden Aktivität: '
          '${wirkung!.folge} $ort');
    }
    final e = zeilen[k];
    // Moodle keeps the row of a frozen setting but takes its control away.
    if (url != null && e == null && wirkung?.zeichen != null) {
      // A frozen row may also show its value under `<name>_static`.
      final zeile = form.querySelector('#fitem_id_$k, #fitem_id_${k}_static');
      if (zeile != null) {
        throw MoodleFehler('Die Einstellung „${zeile.querySelector('.col-form-label')?.text.trim() ?? k}" ($k) ist '
            'in Moodle eingefroren, weil es schon Daten von Lernenden gibt. $ort');
      }
    }
    if (wirkung == null && e != null && !e.ohneFreitext && !offeneInhaltsfelder(art).contains(k)) {
      throw MoodleFehler('$name: Diese Auswahl oder diesen Freitext hat noch niemand geprüft; sie können Namen '
          'enthalten, darum setzt die App sie nicht. $ort');
    }
  }
  final offen = offeneInhaltsfelder(art);
  final fremd = [for (final b in bereiche) if (!offen.contains(feldname(b))) b];
  if (fremd.isNotEmpty) {
    throw MoodleFehler('Dateibereich ${fremd.join(', ')}: nicht geprüft, darum ändert die App ihn nicht. $ort');
  }
}

arten.Einstellung? _wirkung(String? modul, Gesetzt g) {
  final art = artbeschreibung(modul);
  return art == null ? null : wirkungVon(art, g.schluessel);
}

bool _geaendert(Gesetzt g) => g.klar == null ? g.vorher != g.nachher : g.klar!.vorher != g.klar!.nachher;

/// Of [gesetzt] those that can delete data (E50): Moodle asks at every level of
/// approval for them.
List<Gesetzt> loeschende(String? modul, List<Gesetzt> gesetzt) => [
      for (final g in gesetzt)
        if (_wirkung(modul, g)?.wirkung == Wirkung.kannDatenLoeschen && (g.entfernt?.isNotEmpty ?? _geaendert(g))) g,
    ];

/// What the changes do to persons, one sentence each, the same one only once.
List<String> folgen(String? modul, List<Gesetzt> gesetzt) {
  final loescht = loeschende(modul, gesetzt);
  return {
    for (final g in gesetzt)
      if (_geaendert(g))
        ?switch (_wirkung(modul, g)) {
          final e? when e.wirkung == Wirkung.wirktAufPersonen => e.folge,
          final e? when e.wirkung == Wirkung.kannDatenLoeschen => loescht.contains(g) ? e.folge : e.sonst,
          _ => null,
        },
  }.map((f) => 'Wirkung: $f').toList();
}

/// Throws if [form] of an existing activity shows that there is data which
/// [gesetzt] could delete, or if [fields], the form after the change, hold a
/// value that is never set on an existing activity. Only the form is looked at,
/// never the data (A1).
void loeschenZulassen(String? modul, dom.Element form, List<Gesetzt> gesetzt, Felder fields, {required String url}) {
  for (final g in gesetzt) {
    final e = _wirkung(modul, g);
    if (e?.nieAuf != null && _geaendert(g) && wertIn(fields, g.schluessel) == e!.nieAuf) {
      throw MoodleFehler('${g.label}: ${e.grundNieAuf} In Moodle selbst: $url. Nichts gespeichert.');
    }
  }
  for (final g in loeschende(modul, gesetzt)) {
    final sign = _wirkung(modul, g)!.ohneDaten!;
    if (form.querySelector(sign) != null) continue;
    throw MoodleFehler('${g.label}: Es wurde schon abgestimmt oder die App kann das nicht ausschließen; '
        '${g.entfernt == null ? 'diese Änderung' : 'das Entfernen von „${g.entfernt!.join('“, „')}“'} löschte Daten '
        'von Lernenden. In Moodle selbst: $url. Nichts gespeichert.');
  }
}

String? wirkungsHinweis(String? modul, List<Gesetzt> gesetzt) {
  final ungeprueft = ohneGepruefteWirkung(modul, gesetzt.map((g) => g.schluessel));
  return ungeprueft.isEmpty
      ? null
      : 'Wirkung nicht geprüft: ${[for (final g in gesetzt) if (ungeprueft.contains(g.schluessel)) g.label].join(', ')}.';
}
