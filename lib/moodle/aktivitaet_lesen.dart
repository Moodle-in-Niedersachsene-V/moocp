// Der Anzeigeinhalt ist eine eigene Quelle, niemals ein Ersatz für den
// gespeicherten Formularquelltext beim Bearbeiten (E42).
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'formular_lesen.dart';
import 'kurs.dart';
import 'lesestand.dart';
import 'moodle_zugang.dart';

/// Aktivitätsarten, deren Kurskachel (`core_course_get_module`) nach Prüfung
/// auf Moodle 5 keine Beitrags-, Abgabe- oder Personenabfragen auslöst und
/// ausschließlich die auf der Kursseite angezeigte Aktivitätsbeschreibung
/// (`intro`) liefern darf. Forum ist ausdrücklich ausgeschlossen, weil sein
/// Kachel-Badge ungelesene Beiträge abfragt; Plugins werden nicht pauschal
/// freigegeben (E42).
const Set<String> sichereKachelBeschreibungen = {
  'assign',
  'quiz',
  'glossary',
  'data',
  'lesson',
  'wiki',
  'book',
  'h5pactivity',
  'url',
  'feedback',
  'choice',
  'workshop',
  'imscp',
  'qbank',
  'lti',
  'scorm',
  'resource',
};

const _rollenHinweis =
    'Anzeigeinhalt, kein gespeicherter Bearbeitungsquelltext. '
    'Aus diesem Ergebnis lässt sich keine bestimmte Moodle-Rolle ableiten.';

Future<String> aktivitaetLesen(
  MoodleZugang moodle,
  int cmid,
  String arbeitsordner, {
  Future<void>? abbruch,
}) {
  final ziel = Formularziel.aktivitaet(cmid);
  return ordnerSperre(ordnerSchluessel(ziel, arbeitsordner), () async {
    try {
      return (await formularLesenOhneSperre(moodle, ziel, arbeitsordner, abbruch: abbruch)).zusammenfassung();
    } on BearbeitungsformularFehlt catch (fehler) {
      final kurs = fehler.kurs ?? moodle.geleseneAktivitaetsKurse[cmid];
      if (kurs == null) {
        throw MoodleFehler(
          '${fehler.meldung}\nFür den sicheren Lesemodus fehlt die Kurszuordnung. '
          'Zuerst kurs_uebersicht für den betreffenden Kurs aufrufen.',
        );
      }
      // Ein gemerkter Kurs dient nur zum Auffinden: Typ und Zugänglichkeit
      // stammen aus dem frisch gelesenen Kurs, nicht aus einem alten Formular.
      final struktur = await kursLesen(moodle, kurs, abbruch: abbruch);
      final aktivitaet = struktur.nachCmid[cmid];
      if (aktivitaet == null) {
        throw MoodleFehler(
          'Die Aktivität cmid $cmid steht nicht in der zugänglichen Kursstruktur. '
          'Kein Anzeigeinhalt gelesen.',
        );
      }
      final NurLeseStand stand;
      try {
        stand = switch (aktivitaet.modul) {
          'page' => await _seiteLesen(moodle, ziel, aktivitaet, kurs, abbruch: abbruch),
          'folder' => await _verzeichnisLesen(moodle, ziel, aktivitaet, kurs, abbruch: abbruch),
          'label' => await _textfeldLesen(moodle, ziel, aktivitaet, kurs, abbruch: abbruch),
          final m when sichereKachelBeschreibungen.contains(m) =>
            await _kachelBeschreibungLesen(moodle, ziel, aktivitaet, kurs, abbruch: abbruch),
          'forum' => throw MoodleFehler(
              'Für „forum“ ist keine beitragsfreie Quelle für den Nur-Lese-Stand verfügbar '
              '(auch die Kurskachel fragt Beitragszähler ab). Keine Aktivitätsansicht und keine Kurskachel abgerufen.',
            ),
          final m => throw MoodleFehler(
              'Für „$m“ ist keine geprüfte sichere Quelle für den Nur-Lese-Stand verfügbar. '
              'Keine Aktivitätsansicht abgerufen.',
            ),
        };
      } on MoodleFehler catch (fallbackFehler) {
        // Die Auskunft zum Anzeigeinhalt zuerst, die Begründung danach.
        throw MoodleFehler('${fallbackFehler.meldung}\n${fehler.meldung}');
      }
      return stand.speichernOhneSperre(arbeitsordner);
    }
  });
}

Future<NurLeseStand> _seiteLesen(
  MoodleZugang moodle,
  Formularziel ziel,
  KursAktivitaet aktivitaet,
  int kurs, {
  Future<void>? abbruch,
}) async {
  final cmid = aktivitaet.cmid;
  final quelle = '/mod/page/view.php?id=$cmid';
  final antwort = await moodle.lesen(quelle, abbruch: abbruch);
  _pruefeZiel(antwort, quelle, cmid);
  if (antwort.status != 200) throw KeinZugriff('die Anzeige der Textseite cmid $cmid', antwort.status);
  final d = html_parser.parse(antwort.text);
  // mod/page/view.php gibt den Inhalt in genau dieser Box aus. Eine
  // unbekannte Theme-Struktur wird nicht auf den ganzen Hauptbereich erweitert.
  final inhalte = d.querySelectorAll('#region-main .generalbox.center.clearfix');
  if (inhalte.length != 1) {
    throw MoodleFehler(
      'Der Inhaltsbereich der Textseite cmid $cmid ist nicht eindeutig erkennbar. '
      'Kein Nur-Lese-Stand gespeichert.',
    );
  }
  return NurLeseStand(
    ziel: ziel,
    quelle: quelle,
    name: aktivitaet.name,
    modul: aktivitaet.modul,
    kurs: kurs,
    felder: {'page': inhalte.single.innerHtml},
    hinweise: const [
      _rollenHinweis,
      'NICHT gelesen: Einstellungen, separate Beschreibung und Dateien. '
          'Eingebundene Bilder und Anhänge wurden nicht heruntergeladen.',
    ],
  );
}

Future<NurLeseStand> _verzeichnisLesen(
  MoodleZugang moodle,
  Formularziel ziel,
  KursAktivitaet aktivitaet,
  int kurs, {
  Future<void>? abbruch,
}) async {
  final cmid = aktivitaet.cmid;
  final quelle = '/mod/folder/view.php?id=$cmid';
  final antwort = await moodle.lesenOhneWeiterleitung(quelle, abbruch: abbruch);
  final inline = antwort.status >= 300 && antwort.status < 400;
  final dom.Element? haupt;
  if (inline) {
    final ziel = antwort.ort == null ? null : antwort.moodlePfadVon(antwort.ort!);
    if (ziel == null || Uri.tryParse(ziel)?.path != '/course/view.php' ||
        Uri.tryParse(ziel)?.queryParameters['id'] != '$kurs') {
      throw MoodleFehler('Die Ordneranzeige leitet nicht zum erwarteten Kurs weiter. Kein Stand gespeichert.');
    }
    haupt = dom.Element.tag('div')
      ..nodes.addAll(html_parser.parseFragment(await _kachelHtml(moodle, cmid, abbruch: abbruch)).nodes.toList());
  } else {
    _pruefeZiel(antwort, quelle, cmid);
    if (antwort.status != 200) throw KeinZugriff('die Anzeige des Verzeichnisses cmid $cmid', antwort.status);
    haupt = html_parser.parse(antwort.text).querySelector('#region-main');
  }
  if (haupt == null) {
    throw MoodleFehler(
      'Der Inhaltsbereich des Verzeichnisses cmid $cmid ist nicht eindeutig erkennbar. '
      'Kein Nur-Lese-Stand gespeichert.',
    );
  }
  var beschreibung = _beschreibungIn(haupt);
  if (inline && beschreibung == null) {
    // mod_folder/folder.mustache setzt das Intro direkt in description-inner.
    final inhalt = haupt.querySelector('.description-inner')?.clone(true);
    if (inhalt != null) {
      for (final el in inhalt.querySelectorAll('.container-fluid, .foldertree, [id^="folder_tree"], script')) {
        el.remove();
      }
      if (inhalt.innerHtml.trim().isNotEmpty) beschreibung = inhalt.innerHtml;
    }
  }
  final baum = haupt.querySelector('.foldertree') ?? haupt.querySelector('[id^="folder_tree"]');
  if (baum == null && beschreibung == null) {
    throw MoodleFehler(
      'Der Inhaltsbereich des Verzeichnisses cmid $cmid ist nicht eindeutig erkennbar. '
      'Kein Nur-Lese-Stand gespeichert.',
    );
  }
  final dateien = <String>[];
  if (baum != null) {
    final namen = baum.querySelectorAll('.fp-filename');
    if (namen.isNotEmpty) {
      for (final el in namen) {
        // Moodles Dateibaum setzt auch jedes Unterverzeichnis und die Wurzel
        // (Name der Aktivität) in ein fp-filename: Verzeichnisknoten sind
        // Einträge mit Unterliste und Links ohne pluginfile-Ziel, keine Dateien.
        if (_istVerzeichnisknoten(el)) continue;
        final t = el.text.trim();
        if (t.isNotEmpty) dateien.add(_mitOrdnerpfad(baum, el, t));
      }
    } else {
      for (final a in baum.querySelectorAll('a[href*="/pluginfile.php/"]')) {
        final t = a.text.trim();
        if (t.isNotEmpty) dateien.add(_mitOrdnerpfad(baum, a, t));
      }
    }
  }
  return NurLeseStand(
    ziel: ziel,
    quelle: inline ? 'core_course_get_module (Inline-Verzeichnis cmid $cmid)' : quelle,
    name: aktivitaet.name,
    modul: aktivitaet.modul,
    kurs: kurs,
    felder: {
      'intro': ?beschreibung,
    },
    dateien: dateien,
    hinweise: const [
      _rollenHinweis,
      'NICHT gelesen: Einstellungen und Dateiinhalte. '
          'Die aufgelisteten Dateien wurden nicht heruntergeladen.',
    ],
  );
}

/// Stellt dem Dateinamen die Unterordner voran, damit gleichnamige Dateien
/// unterscheidbar bleiben. Der äußerste Eintrag des Baums ist die Wurzel (Name
/// der Aktivität) und gehört nicht zum Pfad. Gezählt wird nur innerhalb von
/// [baum]: Beim Inline-Verzeichnis ist die Kurskachel selbst ein `li`.
String _mitOrdnerpfad(dom.Element baum, dom.Element eintrag, String datei) {
  final eintraege = <dom.Element>[];
  for (var e = eintrag.parent; e != null && e != baum; e = e.parent) {
    if (e.localName == 'li') eintraege.add(e);
  }
  // eintraege: der eigene Eintrag der Datei, dann die Ordner bis zur Wurzel.
  if (eintraege.length < 3) return datei;
  final ordner = [
    for (final li in eintraege.sublist(1, eintraege.length - 1).reversed)
      li.querySelector('.fp-filename')?.text.trim() ?? '',
  ].where((n) => n.isNotEmpty);
  return [...ordner, datei].join('/');
}

bool _istVerzeichnisknoten(dom.Element name) {
  dom.Element? a;
  for (var e = name.parent; e != null; e = e.parent) {
    if (e.localName == 'a') {
      a = e;
      break;
    }
    if (e.localName == 'li') break;
  }
  if (a != null && !(a.attributes['href'] ?? '').contains('/pluginfile.php/')) return true;
  dom.Element? li = name.parent;
  while (li != null && li.localName != 'li') {
    li = li.parent;
  }
  return li != null && li.children.any((c) => c.localName == 'ul');
}

Future<NurLeseStand> _textfeldLesen(
  MoodleZugang moodle,
  Formularziel ziel,
  KursAktivitaet aktivitaet,
  int kurs, {
  Future<void>? abbruch,
}) async {
  final cmid = aktivitaet.cmid;
  final kachel = await _kachelHtml(moodle, cmid, abbruch: abbruch);
  final inhalt = _textfeldInhaltAus(kachel);
  if (inhalt == null) {
    throw MoodleFehler(
      'Der Inhaltsbereich des Textfelds cmid $cmid ist in der Kurskachel nicht eindeutig erkennbar. '
      'Kein Nur-Lese-Stand gespeichert.',
    );
  }
  return NurLeseStand(
    ziel: ziel,
    quelle: 'core_course_get_module (cmid $cmid)',
    name: aktivitaet.name,
    modul: aktivitaet.modul,
    kurs: kurs,
    felder: {'intro': inhalt},
    hinweise: const [
      _rollenHinweis,
      'NICHT gelesen: Einstellungen und eingebundene Dateien. '
          'Eingebundene Bilder wurden nicht heruntergeladen.',
    ],
  );
}

Future<NurLeseStand> _kachelBeschreibungLesen(
  MoodleZugang moodle,
  Formularziel ziel,
  KursAktivitaet aktivitaet,
  int kurs, {
  Future<void>? abbruch,
}) async {
  final cmid = aktivitaet.cmid;
  final kachel = await _kachelHtml(moodle, cmid, abbruch: abbruch);
  final beschreibung = _kachelBeschreibungAus(kachel);
  if (beschreibung == null) {
    final buchZusatz = aktivitaet.modul == 'book'
        ? ' Die Kapitel des Buchs lassen sich über buch_lesen($cmid) als Nur-Lese-Stand lesen.'
        : '';
    throw MoodleFehler(
      'Für „${aktivitaet.modul}“ (cmid $cmid) ist ohne Bearbeitungsrecht nur eine auf der Kursseite '
      'angezeigte Aktivitätsbeschreibung verfügbar; diese Aktivität zeigt dort keine Beschreibung an. '
      'Die Aktivitätsansicht selbst wird nicht abgerufen.$buchZusatz',
    );
  }
  return NurLeseStand(
    ziel: ziel,
    quelle: 'core_course_get_module (cmid $cmid, nur Kursseiten-Beschreibung)',
    name: aktivitaet.name,
    modul: aktivitaet.modul,
    kurs: kurs,
    felder: {'intro': beschreibung},
    hinweise: [
      _rollenHinweis,
      'Nur die auf der Kursseite angezeigte Aktivitätsbeschreibung wurde gelesen.',
      'NICHT gelesen: Einstellungen, Dateien sowie Beiträge, Einträge, Abgaben oder Versuche.',
      if (aktivitaet.modul == 'url')
        'Zieladresse nicht gelesen: Moodle kann Linkziele um persönliche Angaben ergänzen. '
            'Die Linkansicht und das externe Ziel wurden nicht abgerufen.',
      if (aktivitaet.modul == 'book')
        'Die Kapitel des Buchs lassen sich über buch_lesen($cmid) als Nur-Lese-Stand lesen.',
    ],
  );
}

void _pruefeZiel(Antwort antwort, String quelle, int cmid) {
  if (antwort.pfad != quelle) {
    throw MoodleFehler(
      'Die Antwort gehört nicht zur angefragten Aktivität cmid $cmid '
      '(weitergeleitet auf ${antwort.pfad}). Kein Nur-Lese-Stand gespeichert.',
    );
  }
}

Future<String> _kachelHtml(
  MoodleZugang moodle,
  int cmid, {
  Future<void>? abbruch,
}) async {
  final roh = await moodle.dienst('core_course_get_module', {'id': cmid}, abbruch: abbruch);
  if (roh is String && roh.trim().isNotEmpty) return roh;
  throw MoodleFehler('Die Kurskachel der Aktivität cmid $cmid war leer. Kein Nur-Lese-Stand gespeichert.');
}

String? _beschreibungIn(dom.Element haupt) {
  for (final selektor in const [
    '.activity-description .no-overflow',
    '.activity-description',
    '#intro .no-overflow',
    '#intro',
  ]) {
    final treffer = haupt.querySelectorAll(selektor);
    if (treffer.length == 1 && treffer.single.innerHtml.trim().isNotEmpty) {
      return treffer.single.innerHtml;
    }
  }
  return null;
}

String? _textfeldInhaltAus(String html) {
  final doc = html_parser.parseFragment(html);
  for (final selektor in const [
    '.activity-altcontent .no-overflow',
    '.activity-altcontent',
    '.contentwithoutlink .no-overflow',
    '.contentwithoutlink',
  ]) {
    final treffer = doc.querySelectorAll(selektor);
    if (treffer.length == 1 && treffer.single.innerHtml.trim().isNotEmpty) {
      return treffer.single.innerHtml;
    }
  }
  return null;
}

String? _kachelBeschreibungAus(String html) {
  final doc = html_parser.parseFragment(html);
  for (final selektor in const [
    '.activity-altcontent .no-overflow',
    '.activity-altcontent',
    '.contentafterlink .no-overflow',
    '.contentafterlink',
  ]) {
    final treffer = doc.querySelectorAll(selektor);
    if (treffer.length == 1 && treffer.single.innerHtml.trim().isNotEmpty) {
      return treffer.single.innerHtml;
    }
  }
  return null;
}
