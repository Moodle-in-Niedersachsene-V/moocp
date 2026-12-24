// What a settings change may touch at a described activity (E50). Nothing is
// written here; this runs before anyone is asked.
import 'package:html/dom.dart' as dom;

import 'artbeschreibung/arten.dart' show Wirkung, artbeschreibung, offeneInhaltsfelder, wirkungVon;
import 'formular.dart';
import 'moodle_zugang.dart';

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
  for (final k in schluessel) {
    final wirkung = wirkungVon(art, k);
    final name = '„${zeilen[k]?.label ?? k}" ($k)';
    if (url != null && wirkung?.wirkung == Wirkung.gesperrt) {
      throw MoodleFehler('Die Einstellung $name setzt die App nicht an einer bestehenden Aktivität: '
          '${wirkung!.folge} $ort');
    }
    final e = zeilen[k];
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
