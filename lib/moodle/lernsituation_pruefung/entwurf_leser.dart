import 'dart:io';
import 'package:path/path.dart' as p;
import 'pruefung.dart';
import 'package:xml/xml.dart';
import '../ratingallocate_settings.dart';
import '../lernsituation_pruefung.dart';
import '../befragung.dart' show checkQuestionnaireDraft;
import '../collabora_template.dart' show collaboraTemplateField, isCollaboraTemplate;
import '../kurshinweise.dart';
import '../mootimeter.dart' show checkMootimeterDraftPage;
import '../ratingallocate.dart' show checkRatingallocateDraftTopic;
import '../lernlandkarte_entwurf.dart';
import '../lernsituation_html.dart';
import '../moodle_antwort.dart' show MoodleFehler;
import 'schucu_leser.dart';
import 'moodle_dateien.dart';
import 'html_regeln.dart';

// The plugin's own keys. A draft names these, not the labels: those follow the
// language of the instance.
const _strategies = [
  'strategy_yesno',
  'strategy_yesmaybeno',
  'strategy_lickert',
  'strategy_points',
  'strategy_order',
  'strategy_tickyes',
];

typedef _Entwurf = ({
  String titel,
  List<PruefSeite> seiten,
  List<String> ohneInhalt,
  List<(String, String)> vorab,
  List<String> hinweise,
  Set<String> verboten,
  Map<String, String> weitere,
});

final _bildEndung = pyRe(r'\.(svg|png|jpe?g|gif|webp)$', caseSensitive: false);
final _modulTyp = pyReGanz(r'[a-z][a-z0-9]*');
final _strichOderZiffer = pyRe(r'[-\d]');

/// Liest den Entwurf. Gibt Titel, Seiten, die ohne Inhalt, die Befunde am
/// Entwurf, die Namen, die in keinem Text stehen dürfen, und die weiteren
/// Aktivitäten -- oder einen Text, warum nichts zu prüfen ist.
class PruefEntwurfLeser {
  PruefEntwurfLeser(this.fs, this.ordner);
  final PruefDateien fs;
  final String ordner;
  final vorab = <(String, String)>[];
  final seiten = <PruefSeite>[];
  final ohneInhalt = <String>[];
  final verboten = <String>{};
  final genutzt = <String>{};
  final weitere = <String, String>{}; // Name -> wie ein Befund sie nennt
  List<Object?> liste = const [];

  final hinweise = <String>[];

  void befund(String wo, String text) => vorab.add((wo, text));

  String rel(String o) => p.relative(o, from: ordner).replaceAll(p.separator, '/');

  /// HTML-Regeln und dateien/ an einem Feld oder Kapitel: Jede Datei, auf
  /// die es zeigt, liegt in dateien/ desselben Ordners -- von dort lädt die
  /// App sie in den Entwurfsbereich dieses Felds --, und jede Datei dort
  /// wird gebraucht.
  void htmlPruefen(String o, String h, String wo) {
    final r = PruefHtmlRegeln()..lesen(h.replaceAll(pruefTabelleRe, ' '));
    for (final t in r.ergebnis()) {
      befund(wo, t);
    }
    // Ein Formelfehler ist ein Syntaxfehler: Die App bricht das Schreiben
    // dieses Felds ab, bis er behoben ist.
    for (final t in pruefFormelFehler(h.replaceAll(pruefTabelleRe, ' '))) {
      befund(wo, 'Formelfehler: $t');
    }
    final da = p.join(o, 'dateien');
    final daIst = fs.ordner(da)
        ? (fs.liste(da).where((f) => fs.datei(p.join(da, f))).toList()..sort())
        : <String>[];
    for (final n in r.dateien.toSet().toList()..sort()) {
      if (!daIst.contains(n)) {
        befund(wo, '$n liegt nicht in ${rel(o)}/dateien/ -- jedes Blatt bringt seine Bilder selbst mit');
      } else if (r.elemente.contains(n)) {
        for (final t in pruefElementFehler(fs.text(p.join(da, n), ersetzen: true))) {
          befund(wo, 'Element $n: $t');
        }
      } else {
        final stellen = pruefCodeInDatei(n, fs.bytes(p.join(da, n)));
        if (stellen.isNotEmpty) {
          befund(
            wo,
            'Datei $n enthält Code (${stellen[0]}) und ist kein Element -- die App lädt sie so nicht hoch '
            '(references/elemente.md)',
          );
        }
      }
    }
    for (final f in daIst) {
      if (!r.dateien.contains(f)) befund(wo, '${rel(o)}/dateien/$f wird nicht eingebunden');
      if (_bildEndung.hasMatch(f)) verboten.add(f);
    }
  }

  Object? jsonIn(String d, String datei, String wo) {
    final pfad = p.join(d, datei);
    if (!fs.datei(pfad)) {
      befund(wo, '$datei fehlt in ${rel(d)}');
      return null;
    }
    try {
      return fs.json(pfad);
    } on FormatException catch (x) {
      befund(wo, '$datei ist kein gültiges JSON: ${x.message}');
      return null;
    }
  }

  /// Eine Lernlandkarte (learningmap): lernlandkarte.json, Hintergrundbild
  /// und die Ziele ihrer Orte (references/vorlagen.md, „Weitere Aktivitäten
  /// im Entwurf"). Die Regeln der Datei sind die der App
  /// (lernlandkarte_entwurf.dart): Sie weist alles andere beim Anlegen ab,
  /// und dann stünde der Entwurf schon halb im Kurs. Die Ziele stehen im
  /// Eintrag (`"ziele": {"p1": "<Name einer Aktivität>"}`). A draft has no
  /// cmids yet; on transfer they become "ziel" at the place in the file, and
  /// the map is created last, with its targets.
  void karte(String d, Map e, String wo) {
    final j = jsonIn(d, 'lernlandkarte.json', wo);
    // Das Hintergrundbild ist ein Pflichtfeld des Formulars (Moodle speichert die Karte sonst nicht).
    final b = p.join(d, 'bereiche', 'backgroundfile');
    final bilder = fs.ordner(b) ? fs.walk(b).toList() : <(String, String)>[];
    if (bilder.isEmpty) {
      befund(
        wo,
        'Lernlandkarte ohne Hintergrundbild -- es liegt in ${rel(d)}/bereiche/backgroundfile/, sonst '
        'speichert Moodle die Karte nicht',
      );
    } else if (bilder.length > 1) {
      befund(
        wo,
        'Lernlandkarte braucht genau ein Hintergrundbild in ${rel(d)}/bereiche/backgroundfile/ '
        '(gefunden: ${bilder.length})',
      );
    }
    var places = <MapPlace>[];
    if (j != null) {
      try {
        final height = bilder.length == 1
            ? mapHeight(bilder.single.$2, fs.bytes(p.join(bilder.single.$1, bilder.single.$2)))
            : null;
        places = readMapDraft(j, height: height).places;
      } on MoodleFehler catch (x) {
        befund(wo, 'lernlandkarte.json: ${x.meldung}');
      }
    }
    for (final (w, f) in bilder) {
      final stellen = pruefCodeInDatei(f, fs.bytes(p.join(w, f)));
      if (stellen.isNotEmpty) {
        befund(
          wo,
          '${rel(p.join(w, f))} enthält Code (${stellen[0]}) -- die App lädt sie so nicht hoch (references/elemente.md)',
        );
      }
    }
    final ids = [for (final o in places) o.id];
    final raw = e['ziele'];
    if (raw != null && raw is! Map) {
      befund(wo, 'ziele ist kein Objekt: {"p1": "<Name einer Aktivität dieser Lernsituation>"}');
      return;
    }
    final ziele = raw is Map ? raw : const {};
    final namen = {
      for (final x in liste)
        if (x is Map) textNorm(pruefStr(x['name'])),
    };
    final eigen = textNorm(pruefStr(e['name']));
    for (final MapEntry(key: k, value: v) in ziele.entries) {
      if (ids.isNotEmpty && !ids.contains(k)) {
        befund(wo, 'ziele nennt „${pyStr(k)}", einen Ort, den lernlandkarte.json nicht hat');
      }
      final vn = textNorm(pyStr(v));
      Object? zielTyp;
      for (final x in liste) {
        if (x is Map && textNorm(pruefStr(x['name'])) == vn) {
          zielTyp = x['typ'];
          break;
        }
      }
      if (!namen.contains(vn) || vn == eigen || zielTyp == 'learningmap') {
        befund(
          wo,
          'ziele: „$vn" für ${pyStr(k)} ist keine andere Aktivität dieser Lernsituation (der Name steht in '
          '$pruefManifest)',
        );
      }
    }
    // Learners do not see a place without a target. With a title it is
    // planned, without one it was forgotten.
    for (final o in places) {
      if (o.activity != null || ziele.containsKey(o.id)) continue;
      if (o.title.isEmpty) {
        befund(
          wo,
          '${o.id} hat kein Ziel: "ziele": {"${o.id}": "<Name einer Aktivität dieser Lernsituation>"} im '
          'Eintrag, oder ein "titel" für einen geplanten Ort',
        );
      } else {
        hinweise.add('$wo: ${o.id} ist ein geplanter Ort („${o.title}"), Lernende sehen ihn nicht');
      }
    }
  }

  /// An optional list file that the transfer fills in entry by entry.
  void _liste(String d, String datei, String was, void Function(Map<Object?, Object?>) pruefe, String wo) {
    if (!fs.datei(p.join(d, datei))) return;
    final j = jsonIn(d, datei, wo);
    if (j == null) return;
    if (j is! List || j.isEmpty || j.any((x) => x is! Map)) {
      befund(wo, '$datei braucht eine nicht leere Liste von Objekten');
      return;
    }
    for (final (i, x) in j.indexed) {
      try {
        pruefe(x as Map);
      } on MoodleFehler catch (error) {
        befund(wo, '$datei, $was ${i + 1}: ${error.meldung}');
      }
    }
  }

  /// Was eine weitere Aktivität braucht, damit die Übertragung sie anlegen
  /// und füllen kann (references/vorlagen.md, „Weitere Aktivitäten im
  /// Entwurf"). [d]: ihr Ordner, null bei einem Link ohne Ordner.
  void weitereAktivitaet(String typ, String? d, Map e, String wo) {
    final einst = e['einstellungen'] is Map ? e['einstellungen'] as Map : const {};
    if (typ == 'url' && !pruefStr(einst['externalurl']).startsWith('https://')) {
      befund(wo, 'Link ohne Adresse: "einstellungen": {"externalurl": "https://…"}');
    }
    final zielkurs = einst['refcourse'];
    if (typ == 'subcourse' && !(zielkurs is Map && zielkurs['kurs'] != null && pruefStr(zielkurs['name']).isNotEmpty)) {
      befund(wo, 'Unterkurs ohne Zielkurs: "einstellungen": {"refcourse": {"kurs": 12, "name": "Kursname"}}');
    }
    final optionen = einst['antwortoptionen'];
    if (typ == 'choice' && !(optionen is List && optionen.isNotEmpty)) {
      befund(wo, 'Abstimmung ohne Antwortoptionen: "einstellungen": {"antwortoptionen": ["Ja", "Nein"]}');
    }
    if (typ == 'ratingallocate') {
      try {
        ratingallocateCreationSettings(einst.cast<String, Object?>());
      } on MoodleFehler catch (error) {
        befund(wo, error.meldung);
      }
      final strategy = pruefStr(einst['strategy']);
      if (strategy.isNotEmpty && !_strategies.contains(strategy)) {
        befund(wo, 'Wahlverfahren „$strategy" gibt es nicht -- möglich: ${_strategies.join(', ')}');
      }
    }
    if (typ == 'kialo') {
      final these = einst['these'];
      if (these is! String || these.trim().isEmpty) {
        befund(wo, 'Kialo ohne These: "einstellungen": {"these": "…"}');
      }
      hinweise.add('$wo: Kialo legt moocp nicht an -- bei der Übertragung legt die Lehrkraft sie in Moodle an');
    }
    final groups = einst['gruppenauswahl'];
    if (typ == 'choicegroup' &&
        !(groups is List && groups.isNotEmpty && groups.every((group) => group is String && group.trim().isNotEmpty))) {
      befund(wo, 'Gruppenwahl ohne Gruppenauswahl: "einstellungen": {"gruppenauswahl": ["Gruppe A", "Gruppe B"]}');
    }
    if (d == null) return;
    final texte = <String>[];
    final intro = p.join(d, 'introeditor.html');
    if (fs.datei(intro)) texte.add(fs.text(intro));
    final nachAbgabe = p.join(d, 'page_after_submit_editor.html');
    if (typ == 'feedback' && fs.datei(nachAbgabe)) texte.add(fs.text(nachAbgabe));
    if (typ == 'workshop') {
      for (final field in ['instructauthorseditor', 'instructreviewerseditor', 'conclusioneditor']) {
        final file = p.join(d, '$field.html');
        if (fs.datei(file)) texte.add(fs.text(file));
      }
    }
    if (typ == 'mootimeter') {
      _liste(d, 'mootimeter.json', 'Seite', checkMootimeterDraftPage, wo);
    } else if (typ == 'ratingallocate') {
      _liste(d, 'themen.json', 'Thema', checkRatingallocateDraftTopic, wo);
    }
    if (typ == 'board' || typ == 'kanban') {
      final j = jsonIn(d, '$typ.json', wo);
      if (j != null) {
        final roh = j is Map ? j['spalten'] : null;
        var spalten = <String>[];
        if (roh is! List ||
            roh.isEmpty ||
            !roh.every((s) => s is String && textNorm(s).isNotEmpty)) {
          befund(wo, '$typ.json braucht "spalten", eine Liste von Namen');
        } else {
          spalten = roh.cast<String>();
          if ({for (final s in spalten) textNorm(s)}.length != spalten.length) {
            befund(wo, '$typ.json: zwei Spalten mit demselben Namen');
          }
        }
        final was = typ == 'board' ? 'notizen' : 'karten';
        final namen = {for (final s in spalten) textNorm(s)};
        for (final x in j is Map ? pruefPyIter(pyWahr(j[was]) ? j[was] : const []) : const <Object?>[]) {
          if (x is! Map || !namen.contains(textNorm(pruefStr(x['spalte'])))) {
            befund(wo, '$typ.json: ${typ == 'board' ? 'eine Notiz' : 'eine Karte'} nennt keine Spalte, die es gibt');
          } else if (typ == 'kanban' && textNorm(pruefStr(x['titel'])).isEmpty) {
            befund(wo, 'kanban.json: eine Karte ohne "titel"');
          }
        }
      }
    } else if (typ == 'questionnaire') {
      final j = jsonIn(d, 'befragung.json', wo);
      if (j != null && (j is! List || j.isEmpty || j.any((x) => x is! Map))) {
        befund(wo, 'befragung.json braucht eine Liste von Fragen');
      } else if (j is List) {
        try {
          checkQuestionnaireDraft([for (final x in j) (x as Map).cast<String, Object?>()]);
        } on MoodleFehler catch (x) {
          befund(wo, 'befragung.json: ${x.meldung}');
        }
        texte.addAll([for (final x in j) pruefStr((x as Map)['text'])]);
      }
    } else if (typ == 'checklist') {
      final j = jsonIn(d, 'eintraege.json', wo);
      if (j != null && (j is! List || j.isEmpty)) {
        befund(wo, 'eintraege.json braucht eine Liste von Einträgen');
      } else if (j is List) {
        var vorher = -1;
        var i = 0;
        for (final x in j) {
          i++;
          if (x is! Map || textNorm(pruefStr(x['text'])).isEmpty) {
            befund(wo, 'eintraege.json: Eintrag $i ohne "text"');
            continue;
          }
          // Wie isinstance(…, int) in Python: Wahrheitswerte zählen als 0 und 1.
          final roh = x.containsKey('tiefe') ? x['tiefe'] : 0;
          final tiefeZahl = roh is bool ? (roh ? 1 : 0) : roh;
          int tiefe;
          if (tiefeZahl is! int || tiefeZahl < 0 || tiefeZahl > vorher + 1) {
            befund(
              wo,
              'eintraege.json: „${textNorm(pyStr(x['text']))}" springt in der Einrückung -- höchstens eine Stufe '
              'tiefer als der Eintrag davor',
            );
            tiefe = vorher + 1;
          } else {
            tiefe = tiefeZahl;
          }
          vorher = tiefe;
          final zustand = x['zustand'];
          if (!const [null, 'pflicht', 'optional', 'ueberschrift'].contains(zustand)) {
            befund(
              wo,
              'eintraege.json: „${textNorm(pyStr(x['text']))}" hat "zustand" ${pyRepr(zustand)} -- möglich sind '
              'pflicht, optional, ueberschrift',
            );
          }
        }
      }
    } else if (typ == 'wiki') {
      final j = jsonIn(d, 'seiten.json', wo);
      if (j != null && (j is! List || j.isEmpty)) {
        befund(wo, 'seiten.json braucht eine Liste von Seiten');
      } else if (j is List) {
        final titel = <String>[];
        var i = 0;
        for (final x in j) {
          i++;
          final t = x is Map ? textNorm(pruefStr(x['titel'])) : '';
          final f = x is Map ? x['datei'] : null;
          if (t.isEmpty || f is! String || !fs.datei(p.join(d, f))) {
            befund(wo, 'seiten.json: Seite $i braucht "titel" und eine "datei", die im Ordner liegt');
            continue;
          }
          titel.add(t);
          texte.add(fs.text(p.join(d, f)));
        }
        if (titel.toSet().length != titel.length) {
          befund(wo, 'seiten.json: zwei Seiten mit demselben Titel');
        }
        final start = textNorm(pruefStr(einst['firstpagetitle']));
        if (titel.isNotEmpty && start != titel[0]) {
          befund(
            wo,
            'die erste Seite „${titel[0]}" ist die Startseite und muss heißen wie "firstpagetitle" in den '
            'Einstellungen${start.isNotEmpty ? ' („$start")' : ' -- dort fehlt er'}',
          );
        }
      }
    } else if (typ == 'quiz') {
      final fr = e['fragen'];
      if (fr is! Map || textNorm(pruefStr(fr['sammlung'])).isEmpty || textNorm(pruefStr(fr['kategorie'])).isEmpty) {
        befund(wo, 'Test ohne Ort für seine Fragen: "fragen": {"sammlung": "…", "kategorie": "…"} im Eintrag');
      }
      final pfad = p.join(d, 'fragen.xml');
      XmlElement? wurzel;
      if (!fs.datei(pfad)) {
        befund(wo, 'fragen.xml fehlt -- die Fragen schreibt der Skill moodle-fragen');
      } else {
        try {
          // Ein Byte-Order-Mark am Anfang überliest ElementTree.
          final t = fs.text(pfad);
          wurzel = XmlDocument.parse(t.startsWith('\ufeff') ? t.substring(1) : t).rootElement;
        } on XmlException catch (x) {
          befund(wo, 'fragen.xml ist kein gültiges XML: ${x.message}');
        } on FormatException catch (x) {
          befund(wo, 'fragen.xml ist kein gültiges XML: ${x.message}');
        }
      }
      if (wurzel != null) {
        final fragen = [
          for (final q in [wurzel, ...wurzel.descendantElements])
            if (q.name.qualified == 'question' && q.getAttribute('type') != 'category') q,
        ];
        if (fragen.isEmpty) befund(wo, 'fragen.xml enthält keine Frage');
        final gesehen = <String>{};
        for (final q in fragen) {
          final idn = textNorm(_findtext(q, ['idnumber']) ?? '');
          if (idn.isEmpty) {
            final name = textNorm(_findtext(q, ['name', 'text']) ?? '');
            befund(
              wo,
              'Frage „${name.isEmpty ? '?' : name}" ohne Sachnummer (<idnumber>) -- sie ist die einzige Kennung, die '
              'eine Änderung überlebt',
            );
          } else if (gesehen.contains(idn)) {
            befund(wo, 'Sachnummer $idn steht zweimal in fragen.xml');
          }
          gesehen.add(idn);
        }
      }
    } else if (typ == 'learningmap') {
      karte(d, e, wo);
    } else if (typ == 'collabora') {
      final area = p.join(d, 'bereiche', collaboraTemplateField);
      final files = fs.ordner(area) ? fs.walk(area).toList() : <(String, String)>[];
      if (files.length != 1 || files.single.$1 != area) {
        befund(wo, 'Collabora braucht genau eine Vorlagendatei direkt in ${rel(area)}/.');
      } else if (!isCollaboraTemplate(files.single.$2)) {
        befund(wo, 'Collabora unterstützt diesen Vorlagentyp nicht: ${files.single.$2}.');
      }
    } else if (typ == 'lightboxgallery') {
      if (fs.ordner(p.join(d, 'dateien')) || fs.ordner(p.join(d, 'bereiche'))) {
        befund(wo, 'Beim Anlegen einer Bildergalerie sind weder dateien/ noch bereiche/ erlaubt.');
      }
    } else if (typ == 'h5pactivity') {
      final b = p.join(d, 'bereiche', 'packagefile');
      final dateien = fs.ordner(b) ? fs.walk(b).toList() : <(String, String)>[];
      if (dateien.length != 1 || !dateien.single.$2.toLowerCase().endsWith('.h5p')) {
        befund(wo, 'H5P braucht genau eine .h5p-Datei in ${rel(d)}/bereiche/packagefile/ (gefunden: ${dateien.length})');
      }
    } else if (typ == 'scorm') {
      final b = p.join(d, 'bereiche', 'packagefile');
      final dateien = fs.ordner(b) ? fs.walk(b).toList() : <(String, String)>[];
      if (dateien.length != 1 || !dateien.single.$2.toLowerCase().endsWith('.zip')) {
        befund(wo, 'Lernpaket braucht genau eine .zip-Datei in ${rel(d)}/bereiche/packagefile/ (gefunden: ${dateien.length})');
      }
    } else if (typ == 'folder' || typ == 'resource') {
      final b = p.join(d, 'bereiche', 'files');
      final dateien = fs.ordner(b) ? fs.walk(b).toList() : <(String, String)>[];
      final n = dateien.length;
      if (typ == 'folder' && n == 0) {
        befund(wo, 'Verzeichnis ohne Dateien -- sie liegen in ${rel(d)}/bereiche/files/');
      }
      if (typ == 'resource' && n != 1) {
        befund(wo, 'eine Datei braucht genau eine Datei in ${rel(d)}/bereiche/files/ (gefunden: $n)');
      }
      for (final (w, f) in dateien) {
        final stellen = pruefCodeInDatei(f, fs.bytes(p.join(w, f)));
        if (stellen.isNotEmpty) {
          befund(
            wo,
            '${rel(p.join(w, f))} enthält Code (${stellen[0]}) -- die App lädt sie so nicht hoch (references/elemente.md)',
          );
        }
      }
    }
    if (texte.isNotEmpty) htmlPruefen(d, texte.join('\n'), wo);
  }

  /// Liest den Entwurf; ein Text sagt, warum es nichts zu prüfen gibt.
  Object lesen() {
    final pfad = p.join(ordner, pruefManifest);
    if (!fs.datei(pfad)) {
      return 'Kein Entwurf: $pruefManifest fehlt in $_anzeigeOrdner (references/vorlagen.md, „Der Entwurf")';
    }
    Object? m;
    try {
      m = fs.json(pfad);
    } on FormatException catch (e) {
      return '$pruefManifest ist kein gültiges JSON: ${e.message}';
    }
    final ab = m is Map ? m['abschnitt'] : null;
    final l = m is Map ? m['aktivitaeten'] : null;
    if (ab is! Map || textNorm(pruefStr(ab['name'])).isEmpty || l is! List || l.isEmpty) {
      return '$pruefManifest braucht "abschnitt" mit "name" und eine nicht leere Liste "aktivitaeten"';
    }
    liste = l;

    // Die Beschreibung des Abschnitts: die Kurzfassung der Handlungssituation.
    final titel = textNorm(pyStr(ab['name']));
    final ao = ab['ordner'];
    if (ao is! String || !fs.datei(p.join(ordner, ao, 'summary_editor.html'))) {
      befund(
        pruefManifest,
        'Beschreibung des Abschnitts fehlt: "abschnitt" braucht "ordner" mit '
        'summary_editor.html, der Kurzfassung der Handlungssituation',
      );
    } else {
      genutzt.add(ao);
      final h = fs.text(p.join(ordner, ao, 'summary_editor.html'));
      if (pruefHtmlText(h).isEmpty) befund('Abschnitt ($ao)', 'Beschreibung ist leer');
      htmlPruefen(p.join(ordner, ao), h, 'Abschnitt ($ao)');
    }

    final namen = <String>{};
    var i = 0;
    for (final e in l) {
      i++;
      if (e is! Map) {
        befund(pruefManifest, 'Eintrag $i in "aktivitaeten" ist kein Objekt');
        continue;
      }
      final typ = e['typ'];
      final name = textNorm(pruefStr(e['name']));
      final o = e['ordner'];
      final wo = name.isNotEmpty
          ? (o is String && o.isNotEmpty ? '„$name" ($o)' : '„$name"')
          : 'Eintrag $i';
      if (name.isEmpty) {
        befund(wo, 'ohne "name" -- er wird der Name der Aktivität');
        continue;
      }
      if (namen.contains(name)) befund(wo, 'derselbe Name steht zweimal in $pruefManifest');
      namen.add(name);
      if (e.containsKey('einstellungen') && e['einstellungen'] is! Map) {
        befund(wo, '"einstellungen" muss ein Objekt sein, wie bei aktivitaet_anlegen');
      }
      if (typ == 'subsection') continue; // ohne Inhalt; die Einträge danach kommen hinein
      if (typ is! String || pyMatch(_modulTyp, typ) == null) {
        befund(wo, '"typ" fehlt oder ist kein Moodle-Typ (page, assign, label, book, subsection …)');
        continue;
      }
      if (weitereTypen.contains(typ)) {
        weitere[name] = wo;
        if (pyMatch(pruefRolle, name) != null || const [pruefNameSchucu, pruefNameHand, pruefNameSituation].contains(name)) {
          befund(wo, 'ist kein Blatt und trägt keine Kennung -- der Name sagt, wozu die Aktivität da ist');
        }
      }
      if (const {'url', 'subcourse', 'choice', 'choicegroup', 'lightboxgallery', 'etherpadlite', 'hotquestion', 'ratingallocate', 'mootimeter', 'attendance', 'stickynotes', 'kialo', 'feedback', 'lesson', 'workshop', 'data'}
          .contains(typ) && !pyWahr(o)) {
        weitereAktivitaet(typ, null, e, wo); // Diese Arten brauchen keinen Ordner
        continue;
      }
      if (o is! String || o.isEmpty || !fs.ordner(p.join(ordner, o))) {
        befund(wo, o is String && o.isNotEmpty ? 'Ordner fehlt' : 'ohne "ordner"');
        continue;
      }
      genutzt.add(o);
      if (_strichOderZiffer.hasMatch(o)) verboten.add(o);
      final d = p.join(ordner, o);
      if (typ == 'book') {
        final b = pruefLiesBuch(fs, d);
        if (b == null) {
          befund(wo, 'Buch ohne kapitel.json -- die Kapitel stehen in kapitel-<id>/content_editor.html');
          continue;
        }
        final (h, md, kapitel) = b;
        if (kapitel.isEmpty) {
          befund(wo, 'Buch ohne Kapitel');
        } else if (pyWahr(kapitel[0].$3['unterkapitel'])) {
          befund(wo, 'das erste Kapitel kann kein Unterkapitel sein');
        }
        for (final (ko, kh, k) in kapitel) {
          final kwo = '$wo, Kapitel „${textNorm(pruefStr(k['titel']))}"';
          if (textNorm(pruefStr(k['titel'])).isEmpty) befund(kwo, 'Kapitel ohne "titel" in kapitel.json');
          if (!fs.datei(p.join(ko, 'content_editor.html'))) {
            befund(kwo, '${rel(ko)}/content_editor.html fehlt');
          } else if (pruefHtmlText(kh).isEmpty) {
            befund(kwo, 'Kapitel ohne Inhalt -- Moodle verlangt in jedem Kapitel Text');
          } else {
            htmlPruefen(ko, kh, kwo);
          }
        }
        seiten.add(PruefSeite(typ, name, false, h, md, [for (final k in kapitel) k.$1], wo));
      } else if (weitereTypen.contains(typ)) {
        weitereAktivitaet(typ, d, e, wo);
      } else if (inhaltsFelder.containsKey(typ)) {
        final erstes = '${inhaltsFelder[typ]![0]}.html';
        if (!fs.datei(p.join(d, erstes))) {
          befund(wo, '$erstes fehlt in $o -- dort sucht aktivitaet_anlegen den Inhalt');
          continue;
        }
        final h = pruefLiesFeld(fs, d, typ);
        htmlPruefen(d, h, wo);
        seiten.add(PruefSeite(typ, name, false, h, pruefZuMarkdown(h), [d], wo));
      } else {
        ohneInhalt.add('„$name" ($typ)');
      }
    }

    // Was nicht in lernsituation.json steht, kommt nicht in den Kurs.
    for (final f in fs.liste(ordner)..sort()) {
      if (f.startsWith('.') || f == pruefManifest || genutzt.contains(f)) continue;
      if (FileSystemEntity.isDirectorySync(p.join(ordner, f))) {
        befund(f, 'steht nicht in $pruefManifest -- kommt nicht in den Kurs');
      } else {
        befund(f, 'hat im Entwurf keinen Platz -- neben $pruefManifest gibt es nur die Ordner der Aktivitäten');
      }
    }
    return (
      titel: titel,
      seiten: seiten,
      ohneInhalt: ohneInhalt,
      vorab: vorab,
      hinweise: hinweise,
      verboten: verboten,
      weitere: weitere,
    );
  }

  String _anzeigeOrdner = '';
}

/// `findtext` von ElementTree: der Text des Kindes auf dem Pfad (nur der
/// Text vor dem ersten Unterelement), '' bei einem leeren, null ohne Kind.
String? _findtext(XmlElement e, List<String> pfad) {
  XmlElement? akt = e;
  for (final n in pfad) {
    akt = akt!.childElements.where((c) => c.name.qualified == n).firstOrNull;
    if (akt == null) return null;
  }
  final b = StringBuffer();
  for (final c in akt!.children) {
    if (c is XmlElement) break;
    if (c is XmlText || c is XmlCDATA) b.write(c.value);
  }
  return b.toString();
}

typedef _Moodle = ({
  String titel,
  int kurs,
  List<PruefSeite> seiten,
  List<String> ohneInhalt,
  List<String> fehlen,
  Map<int, String> ziele,
  Map<String, String> weitere,
});

/// Liest den Abschnitt aus dem Arbeitsordner: Titel, Kurs, Seiten, die
/// ohne Inhalt, was noch zu lesen ist, {cmid: Name} aller Aktivitäten des
/// Abschnitts und die weiteren -- oder null, wenn keine kurs-*.json ihn
/// enthält.
_Moodle? _liesMoodle(PruefDateien fs, String ao, int abschnittId) {
  final gefunden = fs.ordner(ao) ? pruefAbschnittAusKurs(fs, ao, abschnittId) : null;
  if (gefunden == null) return null;
  final (kurs, titel, cms) = gefunden;
  final seiten = <PruefSeite>[], ohneInhalt = <String>[], fehlen = <String>[];
  final weitere = <String, String>{};
  for (final (cmid, modul, name, erreichbar) in cms) {
    final wo = '„$name" (cm $cmid)';
    if (modul == 'subsection') continue;
    // The course conventions are not part of the learning situation.
    if (modul == 'folder' && heisstClaude(name)) continue;
    if (weitereTypen.contains(modul)) {
      // Ihr Inhalt steht nicht im Formular; geprüft wird, dass die
      // Handreichung sie nennt und jede Nennung ein Link ist.
      weitere[name] = wo;
      continue;
    }
    if (modul == 'book') {
      final b = pruefLiesBuch(fs, p.join(ao, 'buch-$cmid'));
      if (b == null) {
        fehlen.add('buch_lesen($cmid) für „$name"');
        continue;
      }
      final (h, md, kapitel) = b;
      seiten.add(PruefSeite(modul, name, erreichbar, h, md, [for (final k in kapitel) k.$1], wo));
    } else if (inhaltsFelder.containsKey(modul)) {
      final o = p.join(ao, 'cm-$cmid');
      if (!fs.datei(p.join(o, 'uebersicht.json'))) {
        fehlen.add('aktivitaet_lesen($cmid) für „$name"');
        continue;
      }
      final h = pruefLiesFeld(fs, o, modul);
      seiten.add(PruefSeite(modul, name, erreichbar, h, pruefZuMarkdown(h), [o], wo));
    } else {
      ohneInhalt.add(wo);
    }
  }
  return (
    titel: titel,
    kurs: kurs,
    seiten: seiten,
    ohneInhalt: ohneInhalt,
    fehlen: fehlen,
    ziele: {for (final (cmid, _, name, _) in cms) cmid: name},
    weitere: weitere,
  );
}

// ---- Die Prüfung -----------------------------------------------------------

Map<String, PruefVorlage> _vorlagenLesen(Map<String, String> vorlagen) {
  final raus = <String, PruefVorlage>{};
  for (final art in schucuVorlagenDateien.keys) {
    final roh = vorlagen[art];
    if (roh == null) throw StateError('Die Vorlage der SchuCu-Tabelle „$art" fehlt.');
    final (zeilen, absaetze) = pruefLiesTabelle(pruefZeilenumbrueche(roh));
    raus[art] = (pruefGeruestVon(zeilen), zeilen, absaetze);
  }
  return raus;
}

/// Prüft die Seiten an der Prüfform und schreibt das Ergebnis. [ziele]
/// ({cmid: Name}) gibt es nur in Moodle; dann werden auch die Links geprüft.
int _pruefe(
  PruefDateien fs,
  StringBuffer aus,
  Map<String, String> vorlagenRoh,
  String kopf,
  List<PruefSeite> seiten,
  List<String> ohneInhalt, {
  List<(String, String)> vorab = const [],
  List<String> hinweise = const [],
  Set<String> verboten = const {},
  Map<int, String>? ziele,
  Map<String, String> weitere = const {},
}) {
  final belegt = <String, PruefSeite>{};
  final ohneRolle = <PruefSeite>[];
  final ordner = <String, Pruefdatei>{};
  for (final s in seiten) {
    final datei = pruefRolleVon(s.name, s.h, s.md, belegt);
    if (datei == null) {
      ohneRolle.add(s);
      continue;
    }
    belegt[datei] = s;
    final inhalt = datei == pruefSchucu ? pyStrip(s.h) : s.md;
    ordner[datei] = Pruefdatei.text('# ${s.name}\n\n$inhalt\n');
    for (final o in s.ordner) {
      final d = p.join(o, 'dateien');
      if (!fs.ordner(d)) continue;
      for (final f in fs.liste(d)) {
        if (fs.datei(p.join(d, f))) ordner[f] = Pruefdatei.kopie(p.join(d, f));
      }
    }
  }

  aus.writeln(kopf);
  if (!belegt.containsKey(pruefHand)) {
    aus.writeln(
      'Keine Lehrerhandreichung: keine Seite „$pruefNameHand" und keine mit dem Abschnitt „Ablaufplan" -- '
      'ohne sie ist nichts zu prüfen.',
    );
    for (final (wo, text) in vorab) {
      aus.writeln('  ${pyLinks(wo, 40)} $text');
    }
    return 2;
  }
  final pr = Pruefung(ordner, _vorlagenLesen(vorlagenRoh), aus, bilddateien: ziele != null, weitere: weitere);
  if (pr.pruefen(verboten) == null) return 2;
  for (final (wo, text) in vorab) {
    pr.befund(wo, text);
  }
  hinweise.forEach(pr.hinweis);
  if (belegt[pruefHand]!.h.contains('<table class="lernsituation"')) {
    pr.befund(pruefHand, 'SchuCu-Tabelle steht in der Handreichung -- sie gehört allein auf die Seite „$pruefNameSchucu"');
  }
  if (ziele != null) _links(fs, pr, belegt, ziele, weitere);
  for (final s in ohneRolle) {
    if (ziele == null) {
      pr.befund(
        s.wo,
        'Name ohne Kennung -- ein Blatt heißt „Arbeitsblatt n: …", „Infoblatt n: …", '
        '„Hilfe zu …", „Vertiefung zu …", „Lösung zu …"; dazu gibt es nur „$pruefNameSchucu", '
        '„$pruefNameHand" und „$pruefNameSituation"',
      );
    } else {
      pr.hinweis('ohne Rolle in der Lernsituation, nicht geprüft: ${s.wo}');
    }
  }
  for (final w in ohneInhalt) {
    pr.hinweis('ohne Rolle in der Lernsituation, nicht geprüft: $w');
  }

  String anzeige(String d) {
    final s = belegt[d];
    if (s != null) return s.wo;
    final (k, loes) = pruefKennung(d);
    return k != null ? (loes ? 'Lösung zu $k' : k) : d;
  }

  return pr.ausgabe(
    '${seiten.length + ohneInhalt.length + weitere.length} Aktivitäten, '
    '${belegt.length + weitere.length} davon Teil der Lernsituation',
    anzeige,
  );
}

final _aMitInhalt = pyRe(r'<a\b[^>]*>.*?</a>', dotAll: true, caseSensitive: false);
final _zellgrenze = pyRe(r'<(?:/?(?:td|th|tr|p|li|div|h\d)\b[^>]*|br\s*/?)>');
final _loesungAnfang = pyRe(r'Lösung\b');
final _zielGanz = pyReGanz(pruefZiel);

/// Die Links in Moodle: Ziel im Abschnitt, Text wie der Name des Ziels
/// (Kennung oder ganzer Name), keine Lösung von einer Seite aus, die
/// Lernende sehen -- und jede Nennung eines Blatts ist ein Link.
void _links(
  PruefDateien fs,
  Pruefung pr,
  Map<String, PruefSeite> belegt,
  Map<int, String> ziele,
  Map<String, String> weitere,
) {
  final kennungen = {
    for (final n in ziele.values)
      if (pyMatch(blattZiel, n) case final m?) verweisSchluessel(m[0]!),
  };
  for (final MapEntry(key: datei, value: s) in belegt.entries) {
    final verweise = <Map>[];
    for (final o in s.ordner) {
      final u = p.join(o, 'uebersicht.json');
      if (!fs.datei(u)) continue;
      final j = fs.json(u);
      final auswertung = j is Map && pyWahr(j['auswertung']) ? j['auswertung'] : const {};
      final felder = auswertung is Map && pyWahr(auswertung['felder']) ? auswertung['felder'] : const [];
      for (final feld in pruefPyIter(felder)) {
        if (feld is! Map) continue;
        for (final v in pruefPyIter(pyWahr(feld['verweise']) ? feld['verweise'] : const [])) {
          if (v is Map && v['art'] == 'aktivitaet') verweise.add(v);
        }
      }
    }
    for (final v in verweise) {
      final text = textNorm(pruefStr(v['text']));
      final ziel = v['cmid'];
      if (ziel is! num || !ziele.containsKey(ziel)) {
        if (_zielGanz.hasMatch(text)) {
          pr.befund(
            datei,
            'Link "$text" zeigt auf cm ${pyStr(ziel)} „${pyWahr(v['zielTitel']) ? pyStr(v['zielTitel']) : '?'}" '
            'ausserhalb dieses Abschnitts -- nach einem Duplizieren auf das Gegenstück hier umstellen',
          );
        }
        continue;
      }
      final zname = ziele[ziel]!;
      final kennungZiel = zname.contains(':') ? pyStrip(zname.split(':').first) : null;
      if (text != textNorm(zname) && text != kennungZiel) {
        pr.befund(datei, 'Link "$text" auf „$zname": Der Text passt nicht zum Namen -- Kennung oder ganzer Name');
      }
      if (s.erreichbar && pyMatch(_loesungAnfang, zname) != null) {
        pr.befund(datei, 'für Lernende erreichbar und verlinkt die Lösung „$zname"');
      }
    }
    // Jede Nennung eines Blatts ist ein Link -- außer auf der SchuCu-Seite,
    // die für sich steht, und auf das eigene Blatt.
    if (datei == pruefSchucu) continue;
    final eigenM = pyMatch(blattZiel, s.name);
    final eigen = eigenM != null ? verweisSchluessel(eigenM[0]!) : null;
    // Zellen und Absätze bleiben getrennt: „Arbeitsblatt" in der Spalte Art
    // und „1–4" daneben sind keine Nennung.
    var ohneLinks = s.h.replaceAll(_aMitInhalt, ' ');
    ohneLinks = pruefHtmlText(ohneLinks.replaceAll(_zellgrenze, ' ¦ '));
    for (final m in blattZiel.allMatches(ohneLinks)) {
      final k = verweisSchluessel(m[0]!);
      if (k != eigen && kennungen.contains(k)) {
        pr.befund(datei, 'nennt "${textNorm(m[0]!)}" ohne Link');
      }
    }
    // Ebenso der Name einer weiteren Aktivität in Anführungszeichen.
    for (final m in pruefZitiert.allMatches(ohneLinks)) {
      if (weitere.containsKey(textNorm(m[1]!))) {
        pr.befund(datei, 'nennt „${textNorm(m[1]!)}" ohne Link');
      }
    }
  }
}

/// Prüft den Entwurf im Ordner [ordner] (absolut, im Arbeitsordner
/// [arbeitsordner]); [anzeige] ist, wie der Kopf ihn nennt. [vorlagen] sind
/// die CD-Vorlagen der SchuCu-Tabelle, Schulform -> HTML
/// ([schucuVorlagenDateien]).
LernsituationErgebnis entwurfPruefen(
  String ordner, {
  required String arbeitsordner,
  required Map<String, String> vorlagen,
  String? anzeige,
}) {
  final fs = PruefDateien(arbeitsordner);
  final aus = StringBuffer();
  final leser = PruefEntwurfLeser(fs, ordner).._anzeigeOrdner = anzeige ?? ordner;
  final gelesen = leser.lesen();
  if (gelesen is String) {
    aus.writeln(gelesen);
    return LernsituationErgebnis(2, aus.toString());
  }
  final e = gelesen as _Entwurf;
  final code = _pruefe(
    fs,
    aus,
    vorlagen,
    'Entwurf: Abschnitt „${e.titel}" (${anzeige ?? ordner})',
    e.seiten,
    e.ohneInhalt,
    vorab: e.vorab,
    hinweise: e.hinweise,
    verboten: e.verboten,
    weitere: e.weitere,
  );
  return LernsituationErgebnis(code, aus.toString());
}

/// Prüft den Abschnitt [abschnittId], wie der Skill moodle ihn in den
/// Arbeitsordner [arbeitsordner] gelesen hat (kurs_uebersicht,
/// aktivitaet_lesen, buch_lesen).
LernsituationErgebnis moodlePruefen(
  String arbeitsordner,
  int abschnittId, {
  required Map<String, String> vorlagen,
}) {
  final fs = PruefDateien(arbeitsordner);
  final aus = StringBuffer();
  final gelesen = _liesMoodle(fs, arbeitsordner, abschnittId);
  if (gelesen == null) {
    aus.writeln(
      'Abschnitt $abschnittId steht in keiner kurs-*.json im Arbeitsordner $arbeitsordner -- zuerst '
      'kurs_uebersicht(kurs).',
    );
    return LernsituationErgebnis(2, aus.toString());
  }
  if (gelesen.fehlen.isNotEmpty) {
    aus.writeln('Erst lesen, dann prüfen -- es fehlt: ${gelesen.fehlen.join('; ')}');
    return LernsituationErgebnis(2, aus.toString());
  }
  final code = _pruefe(
    fs,
    aus,
    vorlagen,
    'Stand in Moodle: Abschnitt „${gelesen.titel}" (id $abschnittId, Kurs ${gelesen.kurs})',
    gelesen.seiten,
    gelesen.ohneInhalt,
    ziele: gelesen.ziele,
    weitere: gelesen.weitere,
  );
  return LernsituationErgebnis(code, aus.toString());
}
