// Gelesene Ordner zurückschreiben (`aendern`, `aendern_mehrere`, `aendern_status`):
// bündelt Diff-Planung (`Aenderung`, `aenderungVorbereiten`), Stand-Prüfung,
// Einzeländerung, Mehrfachänderung und Änderungsstatus oberhalb des
// Formular-Transports und der Schutzdienst-Übergabe (E2, E17, E34, E37, E50).
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../freigabe.dart';
import '../log.dart';
import 'artbeschreibung/arten.dart' show Aendern, artbeschreibung, artenMit, gruppenFelder;
import 'artbeschreibung/forum.dart' show singleDiscussionNote;
import 'choice_options.dart';
import 'codeausnahme.dart';
import 'elemente.dart';
import 'formeln.dart';
import 'formular.dart';
import 'formular_kontrolle.dart';
import 'formular_lesen.dart';
import 'formular_transport.dart';
import 'fragen.dart';
import 'geheimfelder.dart';
import 'kurs.dart';
import 'lokale_datei.dart';
import 'moodle_zugang.dart';
import 'name_gruppenmodus.dart';
import 'overall_feedback.dart';
import 'profilfeld_werte.dart';
import 'schreibdatensatz.dart';
import 'schreiben.dart';
import 'schutzdienst_uebergabe.dart';
import 'scorm_schutz.dart';
import 'script_template.dart';
import 'seb.dart';
import 'stack_skripte.dart';
import 'submission_block.dart';
import 'voraussetzungen.dart' show voraussetzungenStand, voraussetzungenStandSchluessel;
import 'wirkung_pruefen.dart';
import 'zeilenvergleich.dart';

/// Was beim Setzen von Gruppenauswahl und Gruppenlimits nicht offensichtlich ist.
String? _limitHinweis(String? modul, Map<String, Object?> einstellungen, Felder nachher) {
  if (modul == 'choice' && (einstellungen.containsKey(choiceOptionsKey) || einstellungen.containsKey('limitanswers'))) {
    return choiceLimitHint(nachher);
  }
  final wert = einstellungen[gruppenlimitsSchluessel];
  final auswahl = einstellungen.containsKey(gruppenauswahlSchluessel);
  if (modul != 'choicegroup' || (wert == null && !auswahl)) return null;
  final werte = [
    if (wert is Map) ...wert.values else ?wert,
    // Bei neuer Auswahl mit Begrenzung zählt jede gewählte Gruppe.
    if (auswahl && wertIn(nachher, 'limitanswers') == '1')
      for (final e in wahlgruppenWerte(nachher).entries)
        if (e.key != 'serializedselectedgroups') e.value,
  ];
  final hinweise = [
    if (wert != null && wertIn(nachher, 'limitanswers') != '1')
      'Hinweis: Die Limits wirken erst, wenn „limitanswers“ auf „Aktivieren“ steht.',
    if (werte.any((w) => int.tryParse('$w'.trim()) == 0))
      'Hinweis: Limit 0 heißt, in diese Gruppe kann sich niemand eintragen.',
  ];
  return hinweise.isEmpty ? null : hinweise.join('\n');
}

// Auch unreferenzierte Dateien prüfen: Ein Galerie-Upload darf nicht als
// erfolgreiche Beschreibungseinstellung verschwinden.
bool _dateienGeaendert(String quelle, String stand) {
  Map<String, List<int>> lesen(String basis) => {
    for (final teil in ['dateien', 'bereiche'])
      if (Directory(p.join(basis, teil)).existsSync())
        for (final f in Directory(p.join(basis, teil)).listSync(recursive: true).whereType<File>())
          p.relative(f.path, from: basis): f.readAsBytesSync(),
  };
  final a = lesen(quelle), b = lesen(stand);
  return a.length != b.length || a.entries.any((e) =>
      !b.containsKey(e.key) || !gleicheBytes(e.value, b[e.key]!));
}

String? _elementText(List<int>? bytes) => bytes == null ? null : utf8.decode(bytes, allowMalformed: true);

/// Prüft ein frisch geholtes Formular gegen den Stand beim Lesen. Wirft,
/// wenn Moodle seither geändert wurde -- dann wird nichts überschrieben.
void _pruefeStand(
  Formular f,
  Formularziel ziel,
  String stand,
  Map<String, String> standFelder,
  Iterable<String> bereiche,
  Iterable<String> einstellungen, {
  bool nurGruppeneinstellungen = false,
}) {
  final vorher = gespeichertesFormular(stand);
  final werte = vorher == null ? <MapEntry<String, String>>[] : formularFelder(vorher);
  final vorherModul = wertIn(werte, 'modulename');
  final nurGruppen = artenMit(Aendern.nurGruppen);
  final nurGruppenAenderung = nurGruppen.contains(f.modul) && vorherModul == f.modul &&
      nurGruppeneinstellungen && einstellungen.isNotEmpty &&
      einstellungen.every(artbeschreibung(f.modul)!.aenderbar.contains);
  if ((nurGruppen.contains(f.modul) || nurGruppen.contains(vorherModul)) && !nurGruppenAenderung) {
    throw MoodleFehler(
      '${typName(nurGruppen.contains(f.modul) ? f.modul : vorherModul)}: Nur Gruppenmodus (groupmode), Gruppierung (groupingid) und Voraussetzungen (availabilityconditionsjson) bestehender Aktivitäten können geändert werden; keine Texte, Dateien oder anderen Einstellungen. Bei geänderter Aktivitätsart neu lesen.',
    );
  }
  if (nurGruppenAenderung && (wertIn(werte, 'name') != f.name ||
      wertIn(werte, 'course') != '${f.kurs}' ||
      wertIn(f.felder, 'update') != '${ziel.id}')) {
    throw MoodleFehler(
      '${typName(f.modul)}: Name, Kurs oder Aktivitätsart stimmen nicht mehr mit dem gelesenen Stand überein. Nichts geändert.',
    );
  }
  if (ziel.art == Zielart.aktivitaet &&
      !artenMit(Aendern.alleEinstellungen).contains(f.modul) &&
      !artenMit(Aendern.nurOptionen).contains(f.modul) &&
      !nurGruppenAenderung) {
    throw MoodleFehler(
      'Ändern geht bisher für ${artenMit(Aendern.alleEinstellungen).map(typName).join(", ")}; '
      '${ziel.bezeichnung} ist ${typName(f.modul)}.',
    );
  }
  if (fieldKind(ziel, wertIn(werte, 'qtype')) == Feldart.stackQuestion &&
      fieldKind(ziel, wertIn(f.felder, 'qtype')) != Feldart.stackQuestion) {
    throw MoodleFehler('${ziel.bezeichnung} ist in Moodle keine STACK-Frage. Neu lesen; nichts gespeichert.');
  }
  final nurOptionen = artenMit(Aendern.nurOptionen);
  if (nurOptionen.contains(f.modul) || nurOptionen.contains(vorherModul)) {
    if (f.modul != vorherModul || vorher == null ||
        wertIn(werte, 'course') != '${f.kurs}' ||
        wertIn(f.felder, 'update') != '${ziel.id}') {
      throw MoodleFehler('Aktivitätsart oder Kurs geändert. Neu lesen; nichts gespeichert.');
    }
    if (f.modul == 'choicegroup' && einstellungen.contains('generallimitation')) {
      throw MoodleFehler(
        'Gruppenwahl: Das Feld „generallimitation“ speichert Moodle nicht – '
        'es füllt im Browser nur die Gruppenlimits. Stattdessen die Einstellung „gruppenlimits“ setzen '
        '(eine Zahl für alle ausgewählten Gruppen oder {Gruppenname: Zahl}). Nichts gespeichert.',
      );
    }
    if (bereiche.isNotEmpty) {
      throw MoodleFehler('${typName(f.modul)}: Bilder und Dateien können nicht geändert werden. Nichts gespeichert.');
    }
    if (f.modul == 'choicegroup' && !gleicheWahlgruppen(werte, f.felder)) {
      throw MoodleFehler('Gruppenauswahl oder Gruppenlimits seit dem Lesen geändert. Nichts gespeichert; neu lesen.');
    }
  }
  const hinweis =
      'Nichts überschrieben. Erst neu lesen und die Änderung auf dem neuen Stand aufbauen.';
  if (f.modul == 'subcourse') {
    // Before anyone is asked; [absenden] holds the same rule for every path.
    // A missing target may be chosen now, a lost one is never replaced.
    final blocker = targetCourseBlocker(f.form, f.felder);
    final picksNew = einstellungen.contains(targetCourseKey) &&
        f.form.querySelector('[name="refcoursecurrent"]') == null;
    if (blocker != null && !picksNew) throw MoodleFehler(blocker);
    final file = File(p.join(stand, 'einstellungen.json'));
    final readCourse = [
      if (file.existsSync())
        for (final e in jsonDecode(file.readAsStringSync()) as List)
          if (e['schluessel'] == targetCourseKey) e['auswahlwert'],
    ].firstOrNull;
    if (readCourse != null && readCourse != wertIn(f.felder, targetCourseKey)) {
      throw MoodleFehler('Der Zielkurs wurde in Moodle seit dem Lesen geändert. $hinweis');
    }
  }
  for (final e in standFelder.entries) {
    if (normalisiert(f.text(e.key) ?? '') != normalisiert(e.value)) {
      throw MoodleFehler(
        '${e.key} wurde in Moodle seit dem Lesen geändert. $hinweis',
      );
    }
  }
  if (bereiche.isNotEmpty) {
    final datei = File(p.join(stand, 'dateibereiche.json'));
    final alt = datei.existsSync()
        ? jsonDecode(datei.readAsStringSync()) as List
        : const [];
    // Name, Größe und Änderungszeit: Die Größe allein ließe eine Änderung
    // durch, die gleich lang ist -- bei einer Textdatei keine Seltenheit.
    // „datemodified" stammt von der Datei, nicht vom Entwurfsbereich, und
    // bleibt über mehrere Formularaufrufe gleich (gemessen 05.10.2026).
    String liste(Object? l) => [
      for (final e in (l as List?) ?? const [])
        if (e is Map)
          '${e['filepath']}${e['filename']}:${e['size']}:${e['datemodified']}',
    ].join('|');
    for (final b in bereiche) {
      final vorher = alt
          .whereType<Map>()
          .where((x) => '${x['target']}' == 'id_$b')
          .firstOrNull;
      if (liste(vorher?['list']) != liste(f.bereiche[b]?['list'])) {
        throw MoodleFehler(
          'Dateibereich $b wurde in Moodle seit dem Lesen geändert. $hinweis',
        );
      }
    }
  }
  if (einstellungen.isNotEmpty) {
    final datei = File(p.join(stand, 'einstellungen.json'));
    final alt = {
      if (datei.existsSync())
        for (final e in jsonDecode(datei.readAsStringSync()) as List)
          // An unchecked setting has no stored value to compare or to name (E50).
          if (e['ungeprueft'] != true) '${e['schluessel']}': '${e['wert']}',
    };
    final jetzt = {
      for (final e in einstellungenLesen(f.form)) e.schluessel: e.wert,
    };
    for (final k in einstellungen) {
      if (alt.containsKey(k) && alt[k] != jetzt[k]) {
        // The message reaches the log: never with a password (A4).
        final werte = kennwortSchluessel.hasMatch(k) ? '' : ' („${alt[k]}" -> „${jetzt[k]}")';
        throw MoodleFehler(
          'Einstellung $k wurde in Moodle seit dem Lesen geändert$werte. $hinweis',
        );
      }
    }
  }
}

/// Eine vorbereitete Änderung an einem gelesenen Ordner: gegen den Stand in
/// Moodle geprüft, mit allem, was die Freigabe zeigt. Geschrieben ist noch
/// nichts -- so gehen eine Änderung (aendern) und mehrere mit einer Freigabe
/// (aendernMehrere) denselben Weg.
class Aenderung {
  Aenderung({
    required this.ordner,
    required this.quelle,
    required this.ziel,
    required this.lokal,
    required this.zuSchreiben,
    required this.neu,
    required this.geaendert,
    required this.dateien,
    required this.bereiche,
    required this.einstellungen,
    required this.vorab,
    required this.gruppenStand,
    required this.gruppenWahl,
    required this.wahlSoll,
    required this.limitHinweis,
    required this.wo,
    required this.einzelheiten,
    required this.vergleich,
    required this.gesetzt,
  });

  /// Wie der Aufrufer den Ordner genannt hat.
  final String ordner;
  final String quelle;
  final Formularziel ziel;
  final Map<String, String> lokal;
  final List<String> zuSchreiben;
  final Set<String> neu, geaendert;
  final Map<String, List<int>> dateien;
  final List<BereichAenderung> bereiche;
  final Map<String, Object?> einstellungen;
  final Formular vorab;

  /// Gruppeneinstellungen, wie Moodle sie beim Planen zeigte (vor der Änderung).
  /// `null` bedeutet, dass das Formular das Feld nicht anbietet (etwa `choicegroup`
  /// ohne Gruppenmodus/Gruppierung).
  final Map<String, String?> gruppenStand;

  /// Gruppeneinstellungen, wie sie nach der Änderung stehen sollen (Rücklesung).
  final Map<String, String?> gruppenWahl;

  /// Gruppenwahl: ausgewählte Gruppen und Limits, wie sie nach dem Speichern
  /// stehen sollen; Limits weichen nur ab, wenn `gruppenlimits` gesetzt ist.
  final Map<String, String> wahlSoll;
  final String? limitHinweis;

  /// ", Kurs 12 „…"" oder leer.
  final String wo;

  /// Je geschriebenes Feld, Datei, Bereich und Einstellung eine Zeile.
  final List<String> einzelheiten;
  final List<Zeile> vergleich;

  /// Die Einstellungen, probehalber am Formular vom Prüfen gesetzt: Label,
  /// vorher, nachher -- was die Lehrkraft bei einer Übergabe von Hand setzt.
  final List<Gesetzt> gesetzt;

  String get stand => p.join(quelle, '.stand');

  /// Die Felder, die diese Änderung im Formular [f] setzt.
  Set<String> aendert(Formular f) =>
      geaenderteFelder(f.form, einstellungen: einstellungen.keys, editoren: zuSchreiben);

  /// Die Namen der Dateien, die aus Dateibereichen verschwinden (Testziel).
  List<String> get entfernteDateien => [for (final b in bereiche) for (final k in b.weg) p.url.basename(k)];

  /// Whether this change can delete data of learners: then approval is asked at
  /// every level (E20).
  bool get loescht => loeschende(vorab.modul, gesetzt).isNotEmpty || tauschtPaket;

  /// Moodle resets what learners have begun once the package is another one.
  bool get tauschtPaket {
    final feld = artbeschreibung(vorab.modul)?.paket?.feld;
    return feld != null && bereiche.any((b) => b.feld == feld);
  }

  /// What disappears in Moodle, for the test mode (E20).
  List<String> get entfernt => [...entfernteDateien, for (final g in gesetzt) ...?g.entfernt];

  /// Die Aktivität, die sich ändert -- bei einem Buchkapitel das Buch; null
  /// bei Abschnitt und Frage. Danach richtet sich, ob die Änderung noch der
  /// Arbeitssitzung gehört ([fuellenAb]).
  int? get cmid => switch (ziel.art) {
    Zielart.aktivitaet || Zielart.inhalt => ziel.id,
    Zielart.buchkapitel => ziel.cmid,
    Zielart.abschnitt || Zielart.frage || Zielart.kategorie || Zielart.gruppierungen || Zielart.stackVarianten || Zielart.kurs || Zielart.forumAntwort || Zielart.filter || Zielart.notenstufen || Zielart.kursbadges || Zielart.kursblock => null,
  };

  String kopf({bool mitKurs = true}) =>
      '${zielArtBezeichnung(ziel, vorab.modul)} „${vorab.name}" (${ziel.bezeichnung}${mitKurs ? wo : ''})';

  Uebergabe zurUebergabe() => Uebergabe(
    ziel: ziel,
    quelle: quelle,
    was: zielArtBezeichnung(ziel, vorab.modul),
    name: vorab.name,
    wo: wo,
    felder: {for (final k in zuSchreiben) k: lokal[k]!},
    neu: neu,
    geaendert: geaendert,
    dateien: dateien,
    bereiche: bereiche,
    gruppenWahl: gruppenWahl,
    gesetzt: gesetzt,
    vergleich: vergleich,
  );
}

/// Prüft einen Ordner gegen den Stand in Moodle und baut, was die Freigabe
/// zeigt. null: nichts geändert.
Future<Aenderung?> _vorbereiten(
  MoodleZugang moodle, {
  required String ordner,
  required String arbeitsordner,
  Map<String, Object?> einstellungen = const {},
  bool neuSpeichern = false,
  String? label,
}) async {
  final quelle = imArbeitsordner(ordner, arbeitsordner);
  final ziel = Formularziel.ausOrdner(quelle);
  final vorgang = Schreibdatensatz(moodle, ziel);
  if (vorgang.offen) throw MoodleFehler(vorgang.hinweis);
  final stand = p.join(quelle, '.stand');
  final gespeichert = gespeichertesFormular(stand);
  final gespeicherteFelder = gespeichert == null ? null : formularFelder(gespeichert);
  final gespeicherteArt = gespeicherteFelder == null ? null : wertIn(gespeicherteFelder, 'modulename');
  if (artenMit(Aendern.nurOptionen).contains(gespeicherteArt) &&
      _dateienGeaendert(quelle, stand)) {
    throw MoodleFehler('${typName(gespeicherteArt)}: Bilder und Dateien ändern wird nicht unterstützt. Nichts gespeichert.');
  }
  final lokal = felderIn(quelle);
  final alt = felderIn(stand);
  // Overall feedback: new ranges have no field yet, dropped ones lose their text.
  int? boundaryCount;
  if (einstellungen.containsKey(overallFeedbackKey) && alt.containsKey('feedbacktext[0]')) {
    boundaryCount = overallFeedbackBoundaries(einstellungen[overallFeedbackKey]).length;
    checkOverallFeedbackTexts({
      for (final e in lokal.entries)
        if (normalisiert(alt[e.key] ?? '') != normalisiert(e.value)) e.key: e.value,
    }, boundaryCount);
    // Files of dropped ranges may still lie in the folder; their images must
    // not count as part of this change.
    lokal.removeWhere((k, _) => (overallFeedbackRange(k) ?? 0) > boundaryCount!);
    for (var i = 0; i <= boundaryCount; i++) {
      alt.putIfAbsent('feedbacktext[$i]', () => '');
    }
  }
  final unbekannt = lokal.keys.where((k) => !alt.containsKey(k)).toList();
  if (unbekannt.isNotEmpty) {
    throw MoodleFehler(
      '${unbekannt.map((k) => '$k.html').join(", ")}: kein Editorfeld dieses Formulars '
      '(vorhanden: ${alt.keys.join(", ")}).',
    );
  }

  if (artenMit(Aendern.nurOptionen).contains(gespeicherteArt)) {
    String medien(String text) => html_parser.parseFragment(text)
        .querySelectorAll('img, iframe, video, audio, source, picture, object, embed, svg')
        .map((e) => e.outerHtml).join('\u0000');
    if (lokal.entries.any((e) =>
        (e.key != 'introeditor' && e.value != alt[e.key]) ||
        medien(e.value) != medien(alt[e.key] ?? ''))) {
      throw MoodleFehler('${typName(gespeicherteArt)}: Nur Beschreibungstext und normale Optionen; Bilder und Dateien ändern wird nicht unterstützt. Nichts gespeichert.');
    }
  }

  // Eingebundene Dateien einordnen.
  final namen = {for (final h in lokal.values) ...eingebunden(h)};
  final fehlend = [
    for (final n in namen)
      if (!File(lokaleDatei(p.join(quelle, 'dateien'), n)).existsSync()) n,
  ];
  if (fehlend.isNotEmpty) {
    throw MoodleFehler(
      'Im Quelltext eingebunden, aber nicht in dateien/: ${fehlend.join(", ")}',
    );
  }
  // Kein neuer Code im Text, und Elemente nur im abgeschotteten Rahmen, mit
  // dem Kopf der App -- eingesetzt, bevor verglichen wird (elemente.dart).
  // In einer Frage gibt es keine Elemente; dort zeichnet STACK.
  final istFrage = ziel.art == Zielart.frage;
  // The type in the folder is only a claim; [_pruefeStand] holds it against the
  // form in Moodle.
  final feldart = fieldKind(ziel, gespeicherteFelder == null ? null : wertIn(gespeicherteFelder, 'qtype'));
  final ordnerName = p.basename(quelle);
  // A block the app has just built itself from a script template (E51) is not
  // code of the AI.
  final text = codeImTextBefunde(
    {for (final e in lokal.entries) e.key: ScriptBlocks.without(e.value)},
    alt: alt,
    feldart: feldart,
    ort: (k) => label == null ? '$ordnerName/$k.html' : '$label, $ordnerName/$k.html',
    ordner: ordnerName,
    modul: ziel.art == Zielart.aktivitaet ? gespeicherteArt : null,
  );
  final codeBefunde = [...text];
  codeBefunde.addAll(elementeVorbereiten(quelle, lokal, elementKopfFuer(moodle), stand: stand, feldart: feldart));
  final neu = <String>{}, geaendert = <String>{};
  final dateien = <String, List<int>>{};
  for (final n in namen) {
    final b = await File(lokaleDatei(p.join(quelle, 'dateien'), n)).readAsBytes();
    dateien[n] = b;
    final s = File(lokaleDatei(p.join(stand, 'dateien'), n));
    if (!await s.exists()) {
      neu.add(n);
    } else if (!gleicheBytes(b, await s.readAsBytes())) {
      geaendert.add(n);
    }
  }
  // Geschrieben wird ein Feld, wenn sein Text sich geändert hat oder eine
  // darin eingebundene Datei neu oder geändert ist.
  final zuSchreiben = [
    for (final e in lokal.entries)
      if (normalisiert(alt[e.key]!) != normalisiert(e.value) ||
          eingebunden(e.value)
              .any((n) => neu.contains(n) || geaendert.contains(n)))
        e.key,
  ];
  // Ein Feld, das geschrieben wird, darf keinen Formelfehler haben -- auch
  // keinen, der schon in Moodle stand (formeln.dart).
  formelnPruefen({for (final k in zuSchreiben) k: ScriptBlocks.without(lokal[k]!)});
  // In einer Frage wirken STACK-Blöcke; nichts davon darf von außen laden
  // (stack_skripte.dart).
  if (istFrage) {
    stackSkriptePruefen({for (final k in zuSchreiben) k: lokal[k]!});
  }
  final nichtMehr = {
    for (final h in alt.values) ...eingebunden(h),
  }.difference(namen).toList()..sort();

  final lokaleBereiche = bereicheIn(quelle);
  final standBereiche = bereicheIn(stand);
  final bereiche = [
    for (final b in {...lokaleBereiche.keys, ...standBereiche.keys})
      BereichAenderung(
        b,
        lokaleBereiche[b] ?? const {},
        standBereiche[b] ?? const {},
      ),
  ].where((b) => !b.leer).toList();
  // The type's package is exchanged, never removed or joined by a second file.
  final paketAenderung = [
    for (final b in bereiche)
      if (b.feld == artbeschreibung(gespeicherteArt)?.paket?.feld) b,
  ];
  for (final b in paketAenderung) {
    paketPruefen(gespeicherteArt!, b.lokal);
  }
  final mitCode = paketAenderung.isNotEmpty && artbeschreibung(gespeicherteArt)!.paket!.mitCode;
  // Checked before anyone is asked about the code, and once more with the form.
  if (mitCode) scormAustauschPruefen(moodle, ziel.id);
  // Kein Code in einer neuen oder geänderten Datei, die kein Element ist;
  // was schon in Moodle stand, bleibt (elemente.dart).
  final elemente = {
    for (final h in lokal.values)
      for (final r in elementRahmen(h, feldart: feldart)) r.datei,
  };
  codeBefunde.addAll(dateienBefunde({
    for (final n in [...neu, ...geaendert])
      if (!elemente.contains(n)) '$ordnerName/dateien/$n': dateien[n]!,
    for (final b in bereiche)
      for (final k in [...b.neu, ...b.geaendert])
        '$ordnerName/bereiche/${b.feld}$k': b.lokal[k]!,
  }, ordner: ordnerName));
  if (mitCode) {
    final b = paketAenderung.single;
    codeBefunde.add(paketBefund('$ordnerName/bereiche/${b.feld}${b.lokal.keys.single}', ordnerName));
  }
  // Eine neue oder geänderte Elementdatei hinter einem Rahmen ohne Abschottung
  // (in einer Frage: hinter jedem Rahmen) ist ein Befund, auch wenn der Rahmen
  // schon in Moodle stand -- die frühere Zustimmung galt der früheren Datei.
  codeBefunde.addAll(elementDateiRahmenBefunde(
    lokal,
    {...neu, ...geaendert},
    alt: alt,
    feldart: feldart,
    ordner: ordnerName,
  ));

  if (zuSchreiben.isEmpty &&
      bereiche.isEmpty &&
      einstellungen.isEmpty &&
      !neuSpeichern) {
    return null;
  }
  // Die Schranke für Code und Elemente, bevor etwas an Moodle geht (auch das
  // Holen des Formulars unten ist nur Lesen; geschrieben wird erst nach der
  // Freigabe). Ohne Codeausnahme bricht sie ab.
  await codeSchranke(codeBefunde, codeMeldung);

  // Prüfen, bevor gefragt wird -- und die Einstellungen probehalber setzen:
  // Unbekanntes fällt hier auf, nicht erst nach der Freigabe.
  final vorab = await formularHolen(moodle, ziel.adresse);
  _pruefeStand(
    vorab,
    ziel,
    stand,
    alt,
    bereiche.map((b) => b.feld),
    einstellungen.keys,
    nurGruppeneinstellungen:
        zuSchreiben.isEmpty &&
        bereiche.isEmpty &&
        neu.isEmpty &&
        geaendert.isEmpty &&
        nichtMehr.isEmpty &&
        !neuSpeichern,
  );
  if (ziel.art == Zielart.aktivitaet) {
    einstellungenZulassen(vorab.modul, vorab.form, einstellungen.keys,
        url: '${moodle.basis}/course/modedit.php?update=${ziel.id}', bereiche: bereiche.map((b) => b.feld));
  }
  if (vorab.modul == 'scorm' && ziel.art == Zielart.aktivitaet) {
    scormSpeichernPruefen(vorab.felder);
    if (mitCode) scormAustauschPruefen(moodle, ziel.id, vorab.form, vorab.felder);
  }
  // Visible once means learners may have worked with it.
  if (ziel.art == Zielart.aktivitaet &&
      (wertIn(vorab.felder, 'visible') != '0' || einstellungen.containsKey('visible'))) {
    moodle.gezeigt.add(ziel.id);
  }
  await _pruefeNeuesteVersion(moodle, ziel, vorab);
  // Fehlt ein Gruppenfeld im Formular (Upstream-choicegroup ohne FEATURE_GROUPS /
  // FEATURE_GROUPINGS), bleibt der Wert null statt '' -- alle drei Prüfstellen
  // vergleichen so einheitlich gegen wertIn, und ein neu auftauchendes oder
  // verschwindendes Feld bricht weiter sicher ab.
  String? droppedRangesHint;
  final gruppenStand = <String, String?>{
    if (artenMit(Aendern.nurGruppen).contains(vorab.modul) || vorab.modul == 'choicegroup')
      for (final k in gruppenFelder) k: wertIn(vorab.felder, k),
  };
  gruppierungPruefen(vorab.form, einstellungen['groupingid'], vorab.kurs);
  final probeFelder = [...vorab.felder];
  final probeSetzen = einstellungenSetzen(vorab.form, probeFelder, einstellungen);
  if (vorab.modul == 'assign' && (zuSchreiben.contains('introeditor') || einstellungen.isNotEmpty)) {
    checkSubmissionBlockSetup(vorab.form, probeFelder, lokal['introeditor'] ?? '', (file) => _elementText(dateien[file]));
  }
  if (ziel.art == Zielart.aktivitaet) {
    loeschenZulassen(vorab.modul, vorab.form, probeSetzen, probeFelder,
        url: '${moodle.basis}/course/modedit.php?update=${ziel.id}');
  }
  // Nur Hochladen braucht den passenden Modus; lokales Aufräumen ist erlaubt.
  sebPruefen(probeFelder, [for (final b in bereiche) if (b.neu.isNotEmpty || b.geaendert.isNotEmpty) b.feld]);
  if (boundaryCount != null) {
    final dropped = [
      for (final e in alt.entries)
        if (overallFeedbackRange(e.key) case final i? when i > boundaryCount && e.value.trim().isNotEmpty) i + 1,
    ]..sort();
    if (dropped.isNotEmpty) {
      droppedRangesHint = 'Gesamtfeedback: Stufe ${dropped.join(', ')} entfällt samt Text.';
    }
  }
  final gruppenWahl = <String, String?>{
    if (artenMit(Aendern.nurGruppen).contains(vorab.modul) || vorab.modul == 'choicegroup')
      for (final k in gruppenFelder) k: wertIn(probeFelder, k),
  };
  final wahlSoll = wahlgruppenWerte(probeFelder);
  final kurs = vorab.kurs;
  final wo = kurs == null ? '' : ', ${await kursBezeichnung(moodle, kurs)}';

  final vergleich = <Zeile>[];
  final einzelheiten = <String>[?droppedRangesHint];
  for (final k in zuSchreiben) {
    final v = zeilenVergleich(normalisiert(ScriptBlocks.summarized(alt[k]!)), normalisiert(ScriptBlocks.summarized(lokal[k]!)));
    einzelheiten.add(
      '$k: ${v.gleich ? "Text unverändert" : "${v.neu} Zeile(n) neu, ${v.weg} Zeile(n) weg"}',
    );
    if (!v.gleich) {
      vergleich
        ..add(Zeile(ZeilenArt.ausgelassen, '──── $k ────'))
        ..addAll(v.zeilen);
    }
  }
  if (neu.isNotEmpty) einzelheiten.add('Neue Dateien: ${neu.join(", ")}');
  if (geaendert.isNotEmpty) {
    einzelheiten.add(
      'Geänderte Dateien (werden ersetzt): ${geaendert.join(", ")}',
    );
  }
  // Ein Element ist Code, der bei jedem Betrachter läuft: Die Freigabe zeigt
  // seine Zeilen wie die einer Seite, nicht nur den Namen.
  for (final n in [...geaendert, ...neu].where(istElementdatei)) {
    final s = File(lokaleDatei(p.join(stand, 'dateien'), n));
    final vorher = s.existsSync() ? alsText(await s.readAsBytes()) : '';
    final jetzt = alsText(dateien[n]!);
    if (vorher == null || jetzt == null) continue;
    final v = zeilenVergleich(vorher, jetzt);
    if (v.gleich) continue;
    vergleich
      ..add(Zeile(ZeilenArt.ausgelassen, '──── dateien/$n ────'))
      ..addAll(v.zeilen);
  }
  if (nichtMehr.isNotEmpty) {
    einzelheiten.add(
      'Nicht mehr eingebunden (bleiben in Moodle gespeichert): ${nichtMehr.join(", ")}',
    );
  }
  if (sebDateiEntfaellt(vorab.felder, probeFelder, vorab.bereiche)) {
    einzelheiten.add('Die hochgeladene .seb-Datei wird von Moodle entfernt (nur im Modus 3 bleibt sie).');
  }
  for (final b in bereiche) {
    einzelheiten.add('Dateibereich ${b.feld}: ${b.beschreibung()}');
    // Bei einer Textdatei zeigt die Freigabe auch, welche Zeilen sich ändern.
    // „ersetzt: CLAUDE.md" allein sagt der Lehrkraft nicht, was sie freigibt;
    // der Zeilenvergleich ist bei einer Seite die eigentliche Kontrolle, und
    // eine Datei ist nicht weniger wert. Bilder, Schriften und große Dateien
    // bleiben bei Name und Größe.
    for (final n in [...b.geaendert, ...b.neu]) {
      final jetzt = alsText(b.lokal[n]!);
      final vorher = b.stand.containsKey(n) ? alsText(b.stand[n]!) : '';
      if (jetzt == null || vorher == null) continue;
      final v = zeilenVergleich(vorher, jetzt);
      if (v.gleich) continue;
      vergleich
        ..add(Zeile(ZeilenArt.ausgelassen, '──── ${b.feld}$n ────'))
        ..addAll(v.zeilen);
    }
  }
  final ungeprueft = ohneGepruefteWirkung(vorab.modul, einstellungen.keys);
  for (final s in probeSetzen) {
    einzelheiten.add('Einstellung ${s.freigabe}${ungeprueft.contains(s.schluessel) ? ' (Wirkung nicht geprüft)' : ''}');
  }
  for (final s in probeSetzen) {
    if (s.entfernt case final weg? when weg.isNotEmpty) einzelheiten.add('Entfernt: ${weg.join(', ')}');
  }
  if (ziel.art == Zielart.aktivitaet) einzelheiten.addAll(folgen(vorab.modul, probeSetzen));
  if (vorab.modul == 'forum' && wertIn(probeFelder, 'type') == 'single') einzelheiten.add(singleDiscussionNote);
  if (paketAenderung.isNotEmpty) {
    final paket = artbeschreibung(vorab.modul)!.paket!;
    einzelheiten.addAll([paket.hinweis, paket.austausch]);
  }
  if (vorab.modul == 'subcourse') {
    if (targetCourseText(vorab.form, probeFelder) case final target?) einzelheiten.add('Zielkurs: $target');
  }
  final limitHinweis = _limitHinweis(vorab.modul, einstellungen, probeFelder);
  if (limitHinweis != null) einzelheiten.add(limitHinweis);
  if (einstellungen.containsKey(gruppenauswahlSchluessel)) {
    final weg = abgewaehlteGruppen(vorab.form, probeFelder);
    if (weg.isNotEmpty) {
      einzelheiten.add('Aus der Auswahl fallen: ${weg.join(', ')} -- dort nicht mehr wählbar; '
          'die Gruppen selbst bleiben im Kurs.');
    }
  }
  if (neuSpeichern &&
      zuSchreiben.isEmpty &&
      bereiche.isEmpty &&
      probeSetzen.isEmpty) {
    einzelheiten.add(
      'Unverändert neu speichern (Moodle prüft dabei, was es nur im Formular prüft).',
    );
  }
  if (ziel.art == Zielart.frage) {
    einzelheiten.add('Moodle legt dafür eine neue Version der Frage an.');
  }

  return Aenderung(
    ordner: ordner,
    quelle: quelle,
    ziel: ziel,
    lokal: lokal,
    zuSchreiben: zuSchreiben,
    neu: neu,
    geaendert: geaendert,
    dateien: dateien,
    bereiche: bereiche,
    einstellungen: einstellungen,
    vorab: vorab,
    gruppenStand: gruppenStand,
    gruppenWahl: gruppenWahl,
    wahlSoll: wahlSoll,
    limitHinweis: limitHinweis,
    wo: wo,
    einzelheiten: einzelheiten,
    vergleich: vergleich,
    gesetzt: probeSetzen,
  );
}

/// Prüft einen gelesenen Ordner gegen Moodle und baut die Änderung samt dem, was eine
/// Freigabe zeigt; geschrieben wird nichts. null: nichts zu ändern. Für Werkzeuge, die
/// den Ordner wie [aendern] schreiben, aber vorher selbst begrenzen, was er enthalten darf
/// (anhaenge_reparieren). Innerhalb der [ordnerSperre] des Ordners aufrufen.
Future<Aenderung?> aenderungVorbereiten(
  MoodleZugang moodle, {
  required String ordner,
  required String arbeitsordner,
}) => _vorbereiten(moodle, ordner: ordner, arbeitsordner: arbeitsordner);

/// Schreibt eine mit [aenderungVorbereiten] gebaute und freigegebene Änderung: frisches
/// Formular, erneute Prüfung des Stands, Schreiben, Rückleseprobe. Innerhalb der
/// [ordnerSperre] des Ordners aufrufen. Bei einem Schutzdienst wirft es [SchutzPruefung].
Future<(String, bool)> aenderungSchreiben(
  MoodleZugang moodle,
  Aenderung a,
  String arbeitsordner,
) => _schreibenOhneSperre(moodle, a, arbeitsordner);

/// Schreibt eine freigegebene Änderung -- mit frischem Formular, denn die
/// Freigabe kann gedauert haben; der Stand wird dabei noch einmal geprüft --
/// und liest zurück. Gibt den Bericht und das Ergebnis der Rückleseprobe.
/// Innerhalb der [ordnerSperre] des Ordners aufrufen.
Future<(String, bool)> _schreibenOhneSperre(
  MoodleZugang moodle,
  Aenderung a,
  String arbeitsordner,
) async {
  final vorgang = Schreibdatensatz(moodle, a.ziel);
  return ordnerSperre(vorgang.sperrpfad, () async {
    if (vorgang.offen) return (vorgang.hinweis, false);
    try {
      final ergebnis = await _schreibenMitProbe(
        moodle,
        a,
        arbeitsordner,
        vorgang,
      );
      if (ergebnis.$2) {
        vorgang.abschliessen();
        return ergebnis;
      }
      // Die Rückleseprobe hat gelesen und Abweichungen gefunden: Der Stand
      // in Moodle ist bekannt, der Ausgang nicht unklar. Der Vorgang bleibt
      // dokumentiert, sperrt aber nicht; vor jeder weiteren Änderung wird
      // frisch gelesen (E17).
      vorgang.rueckgelesen();
      return (
        '${ergebnis.$1}\nMoodle zeigt einen abweichenden Stand (verified: false). '
            'Frisch lesen und neu planen; der Ordner zeigt den gelesenen Stand.',
        false,
      );
    } catch (e) {
      // Vor dem letzten POST gibt es noch keinen Vorgang. Nach seinem Beginn
      // ist auch ein Fehler beim Rücklesen kein Nachweis eines Misserfolgs.
      if (vorgang.offen) {
        return (
          '${vorgang.hinweis}\nUrsache: ${e is MoodleFehler ? e.meldung : e.runtimeType}',
          false,
        );
      }
      rethrow;
    }
  });
}

/// Eine Frage: Die gelesene questionid muss noch die neueste Version sein. Das
/// Formular einer alten Version bleibt unverändert, [_pruefeStand] allein
/// überschriebe die neuere (A3).
Future<void> _pruefeNeuesteVersion(MoodleZugang moodle, Formularziel ziel, Formular formular) async {
  if (ziel.art != Zielart.frage) return;
  // „<kategorie>,<kontext>"; nicht jeder Fragetyp führt das Feld, dann alle der Reihe nach.
  final kategorie = int.tryParse(wertIn(formular.felder, 'category')?.split(',').first ?? '');
  if (await neuesteFragen(moodle, ziel.cmid!, zuerst: kategorie).any((f) => f.id == ziel.id)) return;
  throw MoodleFehler('Nichts gespeichert: ${ziel.bezeichnung} ist nicht die neueste Version einer Frage dieser '
      'Sammlung (inzwischen neu gespeichert, verborgen oder verschoben). Mit fragen_lesen neu lesen, die aktuelle '
      'questionid mit frage_lesen holen und die Änderung dort wiederholen. '
      'Fehlt sie dort, ist sie verborgen oder weg: das der Lehrkraft sagen.');
}

/// Prüft den geplanten Stand ohne Mutation, im Stapel auch vor dem ersten POST.
void _pruefeAenderungsStand(Formular f, Aenderung a) {
  _pruefeStand(
    f,
    a.ziel,
    a.stand,
    felderIn(a.stand),
    a.bereiche.map((b) => b.feld),
    a.einstellungen.keys,
    nurGruppeneinstellungen:
        artenMit(Aendern.nurGruppen).contains(a.vorab.modul) &&
        a.zuSchreiben.isEmpty &&
        a.bereiche.isEmpty &&
        a.neu.isEmpty &&
        a.geaendert.isEmpty,
  );
  // Vor der Mutation: Moodle zeigt noch den Stand von der Planung.
  if (a.gruppenStand.entries.any((e) => wertIn(f.felder, e.key) != e.value)) {
    throw MoodleFehler('${typName(a.vorab.modul)}: Die Gruppeneinstellungen haben sich seit dem Planen geändert. Nichts gespeichert; neu lesen und planen.');
  }
}

Future<(Formular, List<Gesetzt>)> _formularFuerAenderungPruefen(
  MoodleZugang moodle,
  Aenderung a,
) async {
  // Vor dem Formular: Hält ein Schutzdienst dessen Abruf an, ist vor der Übergabe geprüft.
  await _pruefeNeuesteVersion(moodle, a.ziel, a.vorab);
  var f = await formularHolen(moodle, a.ziel.adresse);
  _pruefeAenderungsStand(f, a);
  f = await withRepeatedFields(moodle, f, a.einstellungen, onUnclear: () {
    final datensatz = Schreibdatensatz(moodle, a.ziel);
    if (!datensatz.offen) datensatz.beginnen(schreibStand(a.stand), _nachherStand(a, const {}, a.gesetzt));
    return datensatz.hinweis;
  });
  final gesetzt = einstellungenSetzen(f.form, f.felder, a.einstellungen);
  if (a.ziel.art == Zielart.aktivitaet) {
    loeschenZulassen(a.vorab.modul, f.form, gesetzt, f.felder, url: '${moodle.basis}/course/modedit.php?update=${a.ziel.id}');
  }
  // Nach der Mutation: der Name ist jetzt auf eine ID aufgelöst; passt sie nicht zur geplanten, wird nichts gespeichert.
  if (a.gruppenWahl.entries.any((e) => wertIn(f.felder, e.key) != e.value)) {
    throw MoodleFehler('${typName(a.vorab.modul)}: Die freigegebene Gruppenwahl hat sich seit der Freigabe geändert. Nichts gespeichert; neu lesen und planen.');
  }
  if (a.vorab.modul == 'choicegroup' && !gleicheWerte(a.wahlSoll, wahlgruppenWerte(f.felder))) {
    throw MoodleFehler('Gruppenwahl: Die freigegebene Gruppenauswahl mit ihren Limits passt nicht mehr zu den Gruppen. Nichts gespeichert; neu lesen und planen.');
  }
  return (f, gesetzt);
}

Map<String, String> _nachherStand(
  Aenderung a,
  Map<String, String> geschrieben,
  List<Gesetzt> gesetzt,
) {
  final nachher = {...schreibStand(a.stand)};
  for (final e in geschrieben.entries) {
    nachher['text:${e.key}.html'] = schreibPruefsumme(normalisiert(e.value));
  }
  nachher.removeWhere((k, _) => k.startsWith('datei:dateien/'));
  for (final e in a.dateien.entries) {
    nachher['datei:dateien/${e.key}'] = sha256.convert(e.value).toString();
  }
  for (final b in a.bereiche) {
    nachher.removeWhere((k, _) => k.startsWith('datei:bereiche/${b.feld}/'));
    for (final e in b.lokal.entries) {
      final pfad = e.key.split('/').where((s) => s.isNotEmpty).join('/');
      nachher['datei:bereiche/${b.feld}/$pfad'] = sha256.convert(e.value).toString();
    }
  }
  for (final e in gesetzt) {
    nachher['einstellung:${e.schluessel}'] = schreibPruefsumme(ohneMarken(e.auswahlwert ?? e.nachher));
  }
  if (a.einstellungen.containsKey(overallFeedbackKey)) {
    final count = overallFeedbackBoundaries(a.einstellungen[overallFeedbackKey]).length;
    nachher.removeWhere((k, _) => (overallFeedbackRange(k.replaceAll(RegExp(r'^text:|\.html$'), '')) ?? 0) > count);
    for (var i = 0; i <= count; i++) {
      nachher.putIfAbsent('text:feedbacktext[$i].html', () => schreibPruefsumme(''));
    }
  }
  return nachher;
}

Future<Probe> _rueckleseProbe(
  Aenderung a,
  FormularGelesen g, {
  required Map<String, String> felder,
  required List<Gesetzt> gesetzt,
  required int? neueId,
  required Formular? gesendet,
  bool erwarteNeueVersion = true,
}) async {
  final probe = await zuruecklesen(
    g,
    felder: felder,
    dateien: a.dateien,
    bereiche: {for (final b in a.bereiche) b.feld: b.lokal},
    einstellungen: gesetzt,
    // Der Name ist immer zu prüfen: Wer unverändert neu speichert, hat sonst
    // nichts, was die Probe vergleicht, und „verified: true" hieße 0 von 0.
    // Nicht, wenn Einstellungen gesetzt sind -- eine davon kann der Name sein.
    name: a.einstellungen.isEmpty ? a.vorab.name : null,
  );
  // Ohne neue Version läse die Probe die alte und fände dort den alten Stand.
  if (a.ziel.art == Zielart.frage && erwarteNeueVersion) {
    probe.pruefe(neueId != null, 'neue Version der Frage (lastchanged fehlt)');
  }
  if (a.gruppenWahl.isNotEmpty) {
    final rueckWerte = g.werte;
    probe.pruefe(
        g.modul == a.vorab.modul &&
            g.kurs == a.vorab.kurs &&
            (a.einstellungen.containsKey('name') || g.name == a.vorab.name),
        '${typName(a.vorab.modul)}: Aktivitätsart, Kurs und Name');
    for (final e in a.gruppenWahl.entries) {
      probe.pruefe(
          wertIn(rueckWerte, e.key) == e.value,
          '${typName(a.vorab.modul)}: exakter Wert ${e.key}');
    }
  }
  // Alle übrigen Einstellungen einer Aktivität stehen wie vor dem Speichern.
  if (a.ziel.art == Zielart.aktivitaet) {
    final f = gesendet;
    final anders = g.werte.isEmpty || f == null
        ? ['Formular fehlt']
        : uebrigeFelderAbweichung(formularFelder(f.form), g.werte,
            aendert: a.aendert(f), bereiche: f.bereiche.keys.toSet());
    probe.pruefe(g.modul == a.vorab.modul && g.kurs == a.vorab.kurs, 'Aktivitätsart und Kurs unverändert');
    probe.pruefe(
        anders.isEmpty,
        'übrige Felder unverändert${anders.isEmpty ? '' : ' (abweichend: '
            '${f == null ? anders.join(', ') : abweichungsText(f.form, anders, nachher: g.einstellungen)})'}');
  }
  if (a.vorab.modul == 'subcourse' && !a.einstellungen.containsKey(targetCourseKey)) {
    probe.pruefe(
        wertIn(g.werte, targetCourseKey) == wertIn(a.vorab.felder, targetCourseKey), 'Zielkurs unverändert');
  }
  if (a.vorab.modul == 'choicegroup') {
    probe.pruefe(
        g.werte.isNotEmpty && gleicheWerte(a.wahlSoll, wahlgruppenWerte(g.werte)),
        a.einstellungen.containsKey(gruppenauswahlSchluessel)
            ? 'Gruppenauswahl und Gruppenlimits wie verlangt'
            : a.einstellungen.containsKey(gruppenlimitsSchluessel)
            ? 'Gruppenauswahl unverändert, Gruppenlimits wie verlangt'
            : 'Gruppenauswahl und Gruppenlimits unverändert');
  }
  return probe;
}

Future<(String, bool)> _schreibenMitProbe(
  MoodleZugang moodle,
  Aenderung a,
  String arbeitsordner,
  Schreibdatensatz vorgang,
) async {
  Formular? gesendet;
  Future<(Map<String, String>, List<Gesetzt>, Antwort)> schreiben() async {
    final (f, gesetzt) = await _formularFuerAenderungPruefen(moodle, a);
    final geschrieben = <String, String>{};
    for (final k in a.zuSchreiben) {
      geschrieben[k] = await feldSetzen(moodle, f, k, a.lokal[k]!, {
        ...a.neu,
        ...a.geaendert,
      }, dateien: a.dateien);
    }
    for (final b in a.bereiche) {
      await bereichSetzen(moodle, f, b);
    }
    final vorher = schreibStand(a.stand);
    final nachher = _nachherStand(a, geschrieben, gesetzt);
    vorgang.beginnen(vorher, nachher);
    gesendet = f;
    final Antwort antwort;
    try {
      antwort = await absenden(moodle, f, aendert: a.aendert(f));
    } on SitzungAbgelaufen {
      vorgang.verwerfen();
      rethrow;
    } on SsoSitzungAbgelaufen {
      // Moodle hat das Formular zur Anmeldeseite geschickt: nichts gespeichert.
      vorgang.verwerfen();
      rethrow;
    } on SchutzPruefung {
      vorgang.verwerfen();
      rethrow;
    } on FormularAbgelehnt {
      vorgang.verwerfen();
      rethrow;
    } on AnfrageGesperrt {
      // Moodle hat die Anfrage nie gesehen.
      vorgang.verwerfen();
      rethrow;
    } on NichtAngemeldet {
      vorgang.verwerfen();
      rethrow;
    }
    return (geschrieben, gesetzt, antwort);
  }

  (Map<String, String>, List<Gesetzt>, Antwort) ergebnis;
  try {
    ergebnis = await schreiben();
  } on SitzungAbgelaufen {
    ergebnis = await schreiben();
  }
  final (geschrieben, gesetzt, antwort) = ergebnis;

  // Zurücklesen. Eine Frage hat danach eine neue Version mit neuer id --
  // Moodle leitet auf die Fragenliste; die neue id steht nicht in der
  // Umleitung. Fragen liest frage_lesen über die Sachnummer neu.
  var zurueck = a.ziel;
  int? neueId;
  if (a.ziel.art == Zielart.frage) {
    neueId = int.tryParse(
      moodle.umleitungsziel(antwort)?.queryParameters['lastchanged'] ?? '',
    );
    if (neueId != null) zurueck = Formularziel.frage(a.ziel.cmid!, neueId);
  }
  final g = await formularLesenOhneSperre(moodle, zurueck, arbeitsordner);
  final probe = await _rueckleseProbe(
    a,
    g,
    felder: geschrieben,
    gesetzt: gesetzt,
    neueId: neueId,
    gesendet: gesendet,
  );
  final text = [
    'Gespeichert: ${zielArtBezeichnung(a.ziel, a.vorab.modul)} „${g.name}" (${zurueck.bezeichnung}${a.wo}).',
    if (a.zuSchreiben.isNotEmpty) 'Felder: ${a.zuSchreiben.join(", ")}.',
    if (a.neu.isNotEmpty || a.geaendert.isNotEmpty)
      'Dateien ersetzt/neu: ${[...a.geaendert, ...a.neu].join(", ")}.',
    for (final b in a.bereiche) 'Dateibereich ${b.feld}: ${b.beschreibung()}.',
    if (gesetzt.isNotEmpty) 'Einstellungen: ${gesetzt.join("; ")}.',
    probe.text,
    ?a.limitHinweis,
    'Der Ordner ${g.ordner} zeigt jetzt den neuen Stand.',
  ].join('\n');
  return (text, probe.ok);
}

/// Klärt einen offenen Vorgang lesend. Ein unveränderter Stand beweist nicht,
/// dass Moodle einen noch laufenden POST später nicht ausführt; er hebt die
/// Sperre darum nicht von selbst auf. Mit [aufheben] fragt die App die
/// Lehrkraft (auf jeder Stufe, E20): Sie entscheidet, ob sie in Moodle
/// nachgesehen hat und die Sperre fällt -- der Ausweg, wenn die Anfrage nie
/// ankam, die Lehrkraft das Objekt von Hand in Ordnung gebracht hat oder der
/// Stand nicht prüfbar ist (Fragen).
Future<String> aendernStatus(
  MoodleZugang moodle, {
  required String vorgang,
  required String arbeitsordner,
  Freigaben? freigaben,
  bool aufheben = false,
}) async {
  final v = Schreibdatensatz.laden(moodle, vorgang);
  final ziel = v.ziel;
  return ordnerSperre(
    ordnerSchluessel(ziel, arbeitsordner),
    () => ordnerSperre(v.sperrpfad, () async {
      final j = v.lesen()!;
      if (j.status == Schreibstatus.bestaetigt) {
        return 'Vorgang $vorgang abgeschlossen (verified: true).';
      }
      if (j.status == Schreibstatus.angenommen) {
        return 'Vorgang $vorgang: Moodle hat das Schreiben beantwortet; Inhalt, Darstellung und Mailversand '
            'nicht zurückgelesen, nicht geprüft (verified: false). Nicht allein deshalb wiederholen.';
      }
      if (j.status == Schreibstatus.nichtGespeichert) return 'Vorgang $vorgang: ausdrücklich nicht gespeichert (verified: false).';
      if (j.status == Schreibstatus.aufgehoben) {
        return 'Vorgang $vorgang: Die Lehrkraft hat die Sperre in der App aufgehoben (verified: false). Neu lesen, '
            'bevor etwas geändert wird.';
      }
      if (j.status == Schreibstatus.rueckgelesen) {
        return 'Vorgang $vorgang: Moodle wurde nach dem Senden gelesen und weicht vom Ziel ab (verified: false). '
            'Keine Sperre; frisch lesen und neu planen.';
      }

      Future<String> ungeklaert(String befund) async {
        if (!aufheben) {
          return '${v.hinweis}\n$befund'
              '${freigaben == null ? '' : '\nHat die Lehrkraft in Moodle nachgesehen und ist die Sperre nicht mehr nötig, '
                  'aendern_status mit sperre_aufheben aufrufen: Die Lehrkraft entscheidet dann in der App.'}';
        }
        if (freigaben == null) return '${v.hinweis}\n$befund\nDie Sperre lässt sich hier nicht aufheben.';
        final frei = await freigaben.anfragen(FreigabeAnfrage(
          testziel: Testziel(
          kurse: [if (ziel.art == Zielart.kurs) ziel.id],
          cmids: [if (ziel.art == Zielart.aktivitaet) ziel.id, ?ziel.cmid],
        ),
          titel: 'Sperre nach unklarem Speichern aufheben',
          punkte: [
            ziel.bezeichnung,
            befund,
            'Beim Speichern ist der Ausgang unklar geblieben. Hebt die Sperre auf, wer in Moodle nachgesehen hat '
                'und weiß, dass die Änderung nicht (mehr) kommt oder nicht mehr gilt.',
            'Wurde die Anfrage doch noch verarbeitet, kann die Änderung später oder doppelt erscheinen.',
          ],
          vergleich: const [],
          abhaken: const ['Ich habe in Moodle nachgesehen und will dieses Objekt wieder ändern lassen.'],
          knopf: 'Sperre aufheben',
          ablehnen: 'Gesperrt lassen',
          ohneEntscheidung: 'bleibt das Objekt gesperrt',
          // Eine Entscheidung der Lehrkraft, keine Freigabe zum Schreiben.
          ab: Bestaetigungen.keine,
        ));
        if (!frei) return '${v.hinweis}\n$befund\nDie Lehrkraft hat die Sperre bestehen lassen.';
        // Aufgehoben, nicht verworfen: Der Ausgang bleibt unklar.
        sperreAufheben(moodle, vorgang);
        return 'Vorgang $vorgang: Sperre auf Entscheidung der Lehrkraft aufgehoben (verified: false, nichts als gespeichert belegt). '
            'Vor einer weiteren Änderung frisch lesen und planen.';
      }

      // Diese Ziele sind nur Kennungen: nie als Formular anfragen.
      if (!ziel.hatFormular) {
        return ungeklaert('Der Stand lässt sich hier nicht prüfen; in Moodle nachsehen: ${ziel.bezeichnung}.');
      }
      // Ohne Umleitungsziel fehlt bei Fragen die neue Versionsnummer. Die alte
      // Frage zurückzulesen wäre ein falscher Nachweis.
      if (ziel.art == Zielart.frage) {
        return ungeklaert('Neue Fragenversion nicht sicher zuordenbar; durch die Lehrkraft prüfen lassen.');
      }
      // voraussetzungen_setzen hält nur den Baum fest, nicht den ganzen Stand:
      // Dafür braucht es keinen gelesenen Ordner.
      final nurBaum = j.nachher.containsKey(voraussetzungenStandSchluessel);
      final temp = nurBaum ? null : await Directory(arbeitsordner).createTemp('.aendern-status-');
      try {
        final aktuell = temp == null
            ? await voraussetzungenStand(moodle, ziel)
            : schreibStand(p.join((await formularLesen(moodle, ziel, temp.path)).ordner, '.stand'));
        final vorher = j.vorher;
        final nachher = j.nachher;
        final gleichVorher = schreibStandGleich(aktuell, vorher);
        if (!gleichVorher && schreibStandGleich(aktuell, nachher)) {
          v.abschliessen();
          return 'Vorgang $vorgang: Zielstand bestätigt (verified: true). '
              'Vor einer weiteren Änderung frisch lesen und planen. Kein POST wiederholt.';
        }
        return await ungeklaert('${gleichVorher ? 'Ausgangsstand unverändert' : 'Stand weicht vom Ausgangs- und Zielstand ab'}. '
            'Prozessende nicht belegt.');
      } on MoodleFehler catch (e) {
        return ungeklaert('Status nicht lesbar: ${e.meldung}');
      } finally {
        await temp?.delete(recursive: true);
      }
    }),
  );
}

/// Schreibt einen gelesenen und bearbeiteten Ordner zurück. [neuSpeichern]:
/// auch ohne Änderung einmal über das Formular speichern (CodeRunner prüft
/// seine Musterlösung nur dort).
///
/// Die Sperre des Ordners ([ordnerSperre]) schützt dessen Dateien: Ein Lesen
/// löscht und füllt den Ordner, ein Schreiben liest `.stand` und `dateien/`.
/// Sie liegt deshalb nur um das Vorbereiten (Dateien lesen, Abdruck des
/// Ordners bilden) und um das Schreiben, nicht um die Freigabe, die bis zur
/// Frist (30 Minuten) auf die Lehrkraft wartet. Wird der Ordner während der
/// Freigabe neu gelesen, ist die Änderung samt `.stand` weg; der Abdruck
/// zeigt das unter der Sperre, und es wird nichts geschrieben. Dass Moodle
/// selbst noch den gelesenen Stand zeigt, prüft das Schreiben unter der
/// Sperre mit frisch geholtem Formular (E17, [_pruefeStand]).
Future<String> aendern(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required String ordner,
  required String arbeitsordner,
  Map<String, Object?> einstellungen = const {},
  bool neuSpeichern = false,
}) async => (await aendernMitErgebnis(moodle, freigaben, ordner: ordner,
    arbeitsordner: arbeitsordner, einstellungen: einstellungen, neuSpeichern: neuSpeichern)).$1;

class _KeineAenderung implements Exception {
  const _KeineAenderung();
}

class _OrdnerGeaendert implements Exception {
  const _OrdnerGeaendert(this.ordner);
  final String ordner;
}

String? _wirkungsHinweis(String? modul, List<Gesetzt> gesetzt) {
  final ungeprueft = ohneGepruefteWirkung(modul, gesetzt.map((g) => g.schluessel));
  return ungeprueft.isEmpty
      ? null
      : 'Wirkung nicht geprüft: ${[for (final g in gesetzt) if (ungeprueft.contains(g.schluessel)) g.label].join(', ')}.';
}

/// Baut den [Schreibauftrag] für eine einzelne vorbereitete Änderung: Füllen,
/// einmaliges Senden (mit Neuanmeldung bei abgelaufener Sitzung), Rückleseprobe
/// (bei Erfolg in den Arbeitsordner, sonst in ein Temp-Verzeichnis, damit der
/// bearbeitete Ordner bleibt) und Bericht. Geteilt von [aendernMitErgebnis] und
/// [aendernMehrere].
Schreibauftrag<Aenderung> _aenderungAuftrag(
  MoodleZugang moodle, {
  required Formularziel ziel,
  required String schluessel,
  required String arbeitsordner,
  required Future<Aenderung> Function() lesen,
  required Future<FreigabeAnfrage> Function(Aenderung a) anfrage,
  required Formular? Function() aktuellesFormular,
  required void Function(Formular f, List<Gesetzt> g) setzeFormular,
  required List<Gesetzt> Function() aktuellesGesetzt,
}) {
  Map<String, String> geschrieben = const {};
  Antwort? antwort;
  FormularGelesen? gelesen;
  var zurueck = ziel;
  var gleich = '';
  Object? sendeFehler;

  Future<Formular> fuellen(Aenderung a, Formular? schonDa) async {
    if (schonDa == null) {
      final (f, g) = await _formularFuerAenderungPruefen(moodle, a);
      setzeFormular(f, g);
    }
    final f = aktuellesFormular()!;
    final neuGeschrieben = <String, String>{};
    for (final k in a.zuSchreiben) {
      neuGeschrieben[k] = await feldSetzen(moodle, f, k, a.lokal[k]!, {
        ...a.neu,
        ...a.geaendert,
      }, dateien: a.dateien);
    }
    for (final b in a.bereiche) {
      await bereichSetzen(moodle, f, b);
    }
    geschrieben = neuGeschrieben;
    return f;
  }

  Future<Formular> fuellenMitNeuanmeldung(Aenderung a, Formular? schonDa) async {
    try {
      return await fuellen(a, schonDa);
    } on SitzungAbgelaufen {
      // Einmal von vorn: frisches Formular, neuer Entwurfsbereich, neuer sesskey (E7).
      return fuellen(a, null);
    }
  }

  return Schreibauftrag<Aenderung>(
    ziel: ziel,
    name: const OhneNamenspruefung('Ordner aus dem Lesen gegen Moodle-Stand geprüft'),
    ordnerSperrpfad: schluessel,
    fertigePruefsummen: true,
    lesen: lesen,
    stand: (a) => schreibStand(a.stand),
    zielstand: (a) => _nachherStand(a, geschrieben, aktuellesGesetzt()),
    anfrage: anfrage,
    aktionen: (a) => [
      Schreibaktion('${a.kopf()} speichern', () async {
        var f = await fuellenMitNeuanmeldung(a, aktuellesFormular());
        return () async {
          try {
            try {
              antwort = await absenden(moodle, f, aendert: a.aendert(f));
            } on SitzungAbgelaufen catch (abgelaufen, stack) {
              // Scheitert schon das erneute Füllen, kam nachweislich nichts an:
              // die Sitzungsmeldung weiterreichen, keine Sperre (E37).
              try {
                f = await fuellen(a, null);
              } on UnclearFieldRequest {
                rethrow;
              } catch (_) {
                Error.throwWithStackTrace(abgelaufen, stack);
              }
              antwort = await absenden(moodle, f, aendert: a.aendert(f));
            }
          } catch (x) {
            sendeFehler = x;
            rethrow;
          }
        };
      }),
    ],
    pruefen: (a) async {
      final aAntwort = antwort;
      if (aAntwort != null) {
        int? neueId;
        if (a.ziel.art == Zielart.frage) {
          neueId = int.tryParse(
            moodle.umleitungsziel(aAntwort)?.queryParameters['lastchanged'] ?? '',
          );
          if (neueId != null) zurueck = Formularziel.frage(a.ziel.cmid!, neueId);
        }
        final g = await formularLesenOhneSperre(moodle, zurueck, arbeitsordner);
        gelesen = g;
        final probe = await _rueckleseProbe(
          a,
          g,
          felder: geschrieben,
          gesetzt: aktuellesGesetzt(),
          neueId: neueId,
          gesendet: aktuellesFormular(),
        );
        gleich = '${probe.gleich} von ${probe.gesamt} Prüfungen gleich.';
        return Rueckprobe(abweichungen: probe.abweichend);
      }
      // Nach Ablehnung oder Abbruch bleibt der bearbeitete Ordner im
      // Arbeitsordner unangetastet; gelesen wird in ein temporäres Verzeichnis.
      final temp = await Directory(arbeitsordner).createTemp('.aendern-probe-');
      try {
        final g = await formularLesenOhneSperre(moodle, a.ziel, temp.path);
        gelesen = g;
        final probe = await _rueckleseProbe(
          a,
          g,
          felder: geschrieben.isEmpty
              ? {for (final k in a.zuSchreiben) k: a.lokal[k]!}
              : geschrieben,
          gesetzt: aktuellesGesetzt(),
          neueId: null,
          gesendet: aktuellesFormular(),
          erwarteNeueVersion: false,
        );
        return Rueckprobe(abweichungen: probe.abweichend);
      } finally {
        await temp.delete(recursive: true);
      }
    },
    meldung: (a, _) {
      final zielText = '${zielArtBezeichnung(a.ziel, a.vorab.modul)} „${gelesen!.name}" (${zurueck.bezeichnung}${a.wo}).';
      if (antwort != null) return 'Gespeichert: $zielText $gleich';
      if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.offenHalten) {
        return 'Ausgang unklar: $zielText';
      }
      return 'Nicht gespeichert: $zielText';
    },
    nachsatz: (a) {
      if (antwort == null) return null;
      final gesetzt = aktuellesGesetzt();
      final zeilen = [
        if (a.zuSchreiben.isNotEmpty) 'Felder: ${a.zuSchreiben.join(", ")}.',
        if (a.neu.isNotEmpty || a.geaendert.isNotEmpty)
          'Dateien ersetzt/neu: ${[...a.geaendert, ...a.neu].join(", ")}.',
        for (final b in a.bereiche) 'Dateibereich ${b.feld}: ${b.beschreibung()}.',
        if (gesetzt.isNotEmpty) 'Einstellungen: ${gesetzt.join("; ")}.',
        if (artbeschreibung(a.vorab.modul)?.paket case final paket? when a.tauschtPaket)
          paket.nichtGeprueft,
        ?_wirkungsHinweis(a.vorab.modul, gesetzt),
        ?a.limitHinweis,
        if (gelesen != null) 'Der Ordner ${gelesen!.ordner} zeigt jetzt den neuen Stand.',
      ];
      return zeilen.isEmpty ? null : zeilen.join('\n');
    },
  );
}

/// Bericht und ob der Inhalt bestätigt oder unverändert ist.
Future<(String, bool)> aendernMitErgebnis(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required String ordner,
  required String arbeitsordner,
  Map<String, Object?> einstellungen = const {},
  bool neuSpeichern = false,
}) async {
  final outcome = await aendernMitAusgang(moodle, freigaben,
      ordner: ordner, arbeitsordner: arbeitsordner, einstellungen: einstellungen, neuSpeichern: neuSpeichern);
  return (outcome.text, outcome.verified);
}

/// [aendernMitErgebnis] that also tells whether Moodle has taken the change:
/// `executed` is false after a refused or expired approval, a changed folder, a
/// rejected or unclear request, or with nothing to change.
Future<({String text, bool verified, bool executed})> aendernMitAusgang(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required String ordner,
  required String arbeitsordner,
  Map<String, Object?> einstellungen = const {},
  bool neuSpeichern = false,
}) async {
  final quelle = imArbeitsordner(ordner, arbeitsordner);
  final ziel = Formularziel.ausOrdner(quelle);
  final schluessel = ordnerSchluessel(ziel, arbeitsordner);

  // An activity moocp has no description for (E50): its form is never saved.
  if (ziel.art == Zielart.aktivitaet) {
    final stand = p.join(quelle, '.stand');
    final form = gespeichertesFormular(stand);
    final modul = form == null ? null : wertIn(formularFelder(form), 'modulename');
    if (modul != null && artbeschreibung(modul) == null) {
      final vorher = felderIn(stand), jetzt = felderIn(quelle);
      final (text, verified) = await nameUndGruppenmodusAendern(
        moodle,
        freigaben,
        quelle: quelle,
        ziel: ziel,
        modul: modul,
        arbeitsordner: arbeitsordner,
        einstellungen: einstellungen,
        inhaltGeaendert: neuSpeichern ||
            jetzt.length != vorher.length ||
            jetzt.entries.any((e) => normalisiert(vorher[e.key] ?? '') != normalisiert(e.value)) ||
            _dateienGeaendert(quelle, stand),
      );
      return (text: text, verified: verified, executed: verified);
    }
  }

  Aenderung? geplant;
  String? ersterAbdruck;
  var nachFreigabe = false;
  var ersteLesungGeschehen = false;
  Formular? formular;
  List<Gesetzt> gesetzt = const [];

  try {
    // Vorbereiten und Abdruck unter der Sperre des Ordners (wie bei
    // aendernMehrere); die Codewarnung, die sammeln erst danach stellt, läuft
    // ohne Sperre und nach dem Abdruck: Ändert sich der Ordner, während sie
    // offen ist, zeigt das der Abdruck beim ersten Lesen unter der Sperre.
    // Ohne Codeausnahme bricht codeSchranke weiter sofort ab.
    // Ein offener Vorgang (E37) antwortet schreibvorgang selbst, ohne Lesen.
    if (!Schreibdatensatz(moodle, ziel).offen) {
      await Codeausnahme.sammeln(() => ordnerSperre(schluessel, () async {
        final a = await _vorbereiten(
          moodle,
          ordner: ordner,
          arbeitsordner: arbeitsordner,
          einstellungen: einstellungen,
          neuSpeichern: neuSpeichern,
        );
        if (a == null) throw const _KeineAenderung();
        geplant = a;
        ersterAbdruck = await _ordnerAbdruck(a.quelle);
      }));
    }
    final ergebnis = await schreibvorgang<Aenderung>(
      moodle,
      freigaben,
      _aenderungAuftrag(
        moodle,
        ziel: ziel,
        schluessel: schluessel,
        arbeitsordner: arbeitsordner,
        // Der erste Aufruf (unter der Sperre) prüft den Ordnerabdruck gegen den
        // vor der Codewarnung; der zweite nach der Freigabe zusätzlich das
        // frische Moodle-Formular über _formularFuerAenderungPruefen.
        lesen: () async {
          // Übersprungen, weil ein Vorgang offen war, der inzwischen geendet hat:
          // nichts vorbereitet, also nichts schreiben.
          final a = geplant;
          if (a == null) {
            throw MoodleFehler('Ein offener Schreibvorgang für ${ziel.adresse} hat sich während des Aufrufs '
                'geklärt. Nichts geschrieben; aendern noch einmal aufrufen.');
          }
          if (await _ordnerAbdruck(a.quelle) != ersterAbdruck) {
            throw _OrdnerGeaendert(a.ordner);
          }
          if (!ersteLesungGeschehen) {
            ersteLesungGeschehen = true;
            return a;
          }
          nachFreigabe = true;
          final (f, g) = await _formularFuerAenderungPruefen(moodle, a);
          formular = f;
          gesetzt = g;
          return a;
        },
        anfrage: (a) async => FreigabeAnfrage(
            testziel: Testziel(kurse: [a.vorab.kurs], loescht: a.entfernt),
          titel: 'Änderung speichern?',
          punkte: [a.kopf(), ...a.einzelheiten, 'Alles andere bleibt, wie es ist.'],
          vergleich: a.vergleich,
          ab: a.loescht ? Bestaetigungen.keine : await fuellenAb(moodle, a.vorab.kurs, [a.cmid]),
        ),
        aktuellesFormular: () => formular,
        setzeFormular: (f, g) {
          formular = f;
          gesetzt = g;
        },
        aktuellesGesetzt: () => gesetzt,
      ),
    );
    return (
      text: ergebnis.text,
      verified: ergebnis.verified,
      executed: ergebnis.aktionen.contains(Aktionsstatus.ausgefuehrt),
    );
  } on _KeineAenderung {
    return (
      text: 'Keine Änderung gegenüber dem Stand beim Lesen -- nichts geschrieben.',
      verified: true,
      executed: false,
    );
  } on _OrdnerGeaendert catch (e) {
    return (
      text: 'Nicht gespeichert: Der Ordner ${e.ordner} wurde während der Freigabe neu gelesen oder '
          'verändert; die freigegebene Änderung gibt es dort nicht mehr. Der Ordner und Moodle sind '
          'unverändert. Neu lesen und die Änderung noch einmal machen.',
      verified: false,
      executed: false,
    );
  } on SchutzPruefung catch (e) {
    if (!nachFreigabe || geplant == null) rethrow;
    // Übergabe läuft nach dem Ende von schreibvorgang unter einer neuen
    // Ordnersperre; die Freigabe ist bereits erteilt.
    final (text, verified) = await ordnerSperre(
      schluessel,
      () => imBrowserUebergeben(moodle, freigaben, geplant!.zurUebergabe(), arbeitsordner, e),
    );
    // Only a confirmed handover says that the teacher has saved it by hand.
    return (text: text, verified: verified, executed: verified);
  }
}

/// Prüfsumme über Namen und Inhalt aller Dateien des Ordners. Zeigt, ob der
/// Ordner seit dem Vorbereiten derselbe geblieben ist ([aendern]).
Future<String> _ordnerAbdruck(String ordner) async {
  final wurzel = Directory(ordner);
  if (!await wurzel.exists()) return 'fehlt';
  final dateien = [
    await for (final e in wurzel.list(recursive: true, followLinks: false))
      if (e is File) e.path,
  ]..sort();
  final zeilen = StringBuffer();
  for (final d in dateien) {
    zeilen.writeln(
      '${p.relative(d, from: ordner)}:${sha256.convert(await File(d).readAsBytes())}',
    );
  }
  return sha256.convert(utf8.encode(zeilen.toString())).toString();
}

/// The folders of a batch over a whole course, see [aendernMehrere].
typedef CourseBatch = ({
  int id,

  /// folder -> name of the activity.
  Map<String, String> names,

  /// folder -> what else is written, added to the lines of the code warning.
  Map<String, String> codeNotes,

  /// The title of the approval, by the number of folders that are written.
  String Function(int count) title,

  /// The reason in the code warning, by the folders that are about to be
  /// written: what preparing dropped is not named.
  String Function(List<String> folders) reason,
});

/// Whether [x] ends a batch over many activities: Moodle does not answer, the
/// protection service stands before every page, or the session is gone. Each
/// further one would wait, ask or fail the same way.
bool endsTheBatch(MoodleFehler x) =>
    moodleAntwortetNicht(x) ||
    x is SitzungAbgelaufen ||
    x is SsoSitzungAbgelaufen ||
    x is MoodleAnmeldungAbgelehnt ||
    x is SessionLost ||
    x is NichtAngemeldet;

class _BatchStopped implements Exception {
  const _BatchStopped();
}

/// Schreibt mehrere gelesene Ordner eines Abschnitts mit EINER Freigabe
/// zurück. Gebraucht, wo eine Arbeit sich über Seiten zieht, die
/// zusammengehören: die Links einer Lernsituation, die sich erst setzen
/// lassen, wenn jede Aktivität ihre Nummer hat; das Nachziehen der Verweise
/// nach einem Umbenennen oder Duplizieren. Einzeln wären das so viele
/// Freigaben wie Seiten, jede mit wenigen eingefügten Links.
///
/// Die Grenze ist ein Abschnitt samt Unterabschnitten -- eine Lernsituation.
/// Die Freigabe zeigt jede Seite mit Namen und Zeilenvergleich. Nur Inhalte:
/// Einstellungen gehen einzeln über aendern, ebenso Fragen, bei denen jede
/// Änderung eine neue Version ist.
///
/// Jeder Stand wird vor der Freigabe gegen Moodle geprüft; stimmt einer
/// nicht, wird nichts gespeichert. Wie bei [aendern] liegt die Sperre jedes
/// Ordners nur um sein Vorbereiten samt Abdruck und um sein Schreiben, nicht
/// um die Freigabe; wurde ein Ordner währenddessen neu gelesen, wird nichts
/// des Stapels geschrieben (alle Abdrücke vor dem ersten Schreiben). Danach
/// wird der Reihe nach geschrieben und zurückgelesen. Beim ersten Fehler oder
/// verified: false hört es auf, und die Antwort sagt genau, was gespeichert ist
/// und was nicht -- ein halb gespeicherter Stapel, den niemand bemerkt, wäre
/// schlimmer als ein Abbruch.
///
/// [course] takes folders from the whole course instead of one section; for
/// writes whose content moocp itself decides. Then each folder is on its own: a
/// failure in preparing, checking or writing one is reported with its name,
/// neither stops the others nor undoes what is saved; only [endsTheBatch], a
/// write with an unclear outcome and a declined browser handover stop the
/// rest. The code warning names each
/// activity. [einstellungen]: settings to write along, by folder. [onSaved] is
/// called with the path of each folder that was written and read back.
///
/// [titel], [vorspann] und [anmerkungen] (Ordner -> Zeile) lassen einen
/// Aufrufer wie links_setzen in der Freigabe sagen, was er tut. [knapp]: Ist
/// alles gespeichert und zurückgelesen, genügt eine Zeile -- der Aufrufer hat
/// je Seite schon gesagt, was sich ändert. Bei einem Abbruch bleibt der
/// ausführliche Bericht.
Future<String> aendernMehrere(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required List<String> ordner,
  required String arbeitsordner,
  String? titel,
  List<String> vorspann = const [],
  Map<String, String> anmerkungen = const {},
  bool knapp = false,
  CourseBatch? course,
  Map<String, Map<String, Object?>> einstellungen = const {},
  void Function(String path)? onSaved,
}) async {
  if (ordner.isEmpty) throw MoodleFehler('Keine Ordner angegeben.');
  const nichts = 'Nichts gespeichert.';
  final alle = <Aenderung>[];
  final abdruecke = <String>[];
  // The entries of [ordner] behind [alle].
  final prepared = <String>[];
  final freigegebeneStaende = <Map<String, String>>[];
  final unveraendert = <String>[];
  // Only with [course]: what failed on its own, one line each.
  final failed = <String>[];
  final ziele = <String>{};
  // Vorbereiten aller Ordner, bevor irgendetwas freigegeben wird. Code und
  // Elemente, die gegen die Regeln (E22) verstoßen, merkt sich sammeln vor und
  // legt der Lehrkraft nach dem letzten Ordner in einer einzigen Codewarnung
  // vor; ohne ihr Ja kommt der Aufruf nicht über diese Stelle. Ohne
  // Codeausnahme bricht der erste Ordner mit Befund hart ab.
  String nameOf(String o) => course?.names[o] ?? o;
  Future<void> prepare() => Codeausnahme.sammeln(() async {
    for (final (index, o) in ordner.indexed) {
      final ziel = Formularziel.ausOrdner(imArbeitsordner(o, arbeitsordner));
      if (ziel.art == Zielart.frage) {
        throw MoodleFehler(
          '$o ist eine Frage; jede Änderung einer Frage ist eine neue Version. '
          'Fragen einzeln mit aendern. $nichts',
        );
      }
      if (!ziele.add(ziel.adresse)) {
        throw MoodleFehler('$o steht doppelt in der Liste. $nichts');
      }
      final Aenderung? a;
      final String abdruck;
      final Map<String, String> vorherStand;
      try {
        // Wie bei aendern: Vorbereiten und Abdruck unter der Sperre des
        // Ordners, die Freigabe danach ohne sie.
        (a, abdruck, vorherStand) = await Codeausnahme.nurBeiErfolg(() => ordnerSperre(
          ordnerSchluessel(ziel, arbeitsordner),
          () async {
            final a = await _vorbereiten(
              moodle,
              ordner: o,
              arbeitsordner: arbeitsordner,
              einstellungen: einstellungen[o] ?? const {},
              label: course == null ? null : '${nameOf(o)}${course.codeNotes[o] ?? ''}',
            );
            if (a == null) return (null, '', const <String, String>{});
            if (course != null && a.vorab.kurs != course.id) {
              throw MoodleFehler('Das Formular nennt nicht den Kurs ${course.id}.');
            }
            return (a, await _ordnerAbdruck(a.quelle), schreibStand(a.stand));
          },
        ));
      } on MoodleFehler catch (x) {
        if (course == null) throw MoodleFehler('$o: ${x.meldung} $nichts');
        failed.add('${nameOf(o)}: ${x.meldung} Nicht gespeichert.');
        if (endsTheBatch(x)) {
          // Nothing is written yet, so nothing is asked any more either.
          for (final done in alle) {
            failed.add('${done.kopf(mitKurs: false)}: nicht versucht.');
          }
          failed.addAll([for (final rest in ordner.skip(index + 1)) '${nameOf(rest)}: nicht versucht.']);
          throw const _BatchStopped();
        }
        continue;
      } on FileSystemException catch (x) {
        if (course == null) rethrow;
        failed.add('${nameOf(o)}: ${x.message}. Nicht gespeichert.');
        continue;
      }
      if (a == null) {
        unveraendert.add(o);
      } else {
        alle.add(a);
        prepared.add(o);
        abdruecke.add(abdruck);
        freigegebeneStaende.add(vorherStand);
      }
    }
  }, reason: course == null ? null : () => course.reason(prepared));
  try {
    await prepare();
  } on _BatchStopped {
    return ['Abgebrochen, nichts geschrieben.', ...failed].join('\n');
  }
  if (alle.isEmpty) {
    return failed.isEmpty
        ? 'Keine Änderung gegenüber dem Stand beim Lesen -- nichts geschrieben.'
        : ['Nichts geschrieben.', ...failed].join('\n');
  }

  // Ein Kurs, ein Abschnitt. Ein Unterabschnitt gehört zu seinem Abschnitt.
  final kurse = course == null ? {for (final a in alle) a.vorab.kurs} : <int?>{course.id};
  if (kurse.length != 1 || kurse.single == null) {
    throw MoodleFehler('Die Ordner gehören nicht alle zu einem Kurs. $nichts');
  }
  // Where the batch is, for the texts below. Without [course] it must be one
  // section.
  var place = 'im Kurs';
  if (course == null) {
    final k = await kursLesen(moodle, kurse.single!);
    int? oben(int? id) {
      var s = k.nachId[id];
      while (s?.elternId != null) {
        s = k.nachId[s!.elternId];
      }
      return s?.id;
    }

    int? abschnittVon(Aenderung a) => switch (a.ziel.art) {
      Zielart.aktivitaet => oben(k.nachCmid[a.ziel.id]?.abschnittId),
      Zielart.abschnitt => oben(a.ziel.id),
      Zielart.buchkapitel => oben(k.nachCmid[a.ziel.cmid]?.abschnittId),
      Zielart.frage || Zielart.kategorie || Zielart.inhalt || Zielart.gruppierungen || Zielart.stackVarianten || Zielart.kurs || Zielart.forumAntwort || Zielart.filter || Zielart.notenstufen || Zielart.kursbadges || Zielart.kursblock => null,
    };
    final abschnitte = {for (final a in alle) abschnittVon(a)};
    if (abschnitte.length != 1 || abschnitte.single == null) {
      final welche = [
        for (final a in alle)
          '${a.ordner}: ${k.nachId[abschnittVon(a)]?.titel ?? "?"}',
      ];
      throw MoodleFehler(
        'Die Ordner liegen nicht in einem Abschnitt (${welche.join("; ")}). Eine '
        'Sammelfreigabe gilt für einen Abschnitt samt Unterabschnitten; anderes einzeln mit aendern. '
        '$nichts',
      );
    }
    place = 'in Abschnitt „${k.nachId[abschnitte.single]!.titel}"';
  }

  // Reads the course if the app created all these activities.
  final Bestaetigungen ab;
  try {
    ab = alle.any((a) => a.loescht)
        ? Bestaetigungen.keine
        : await fuellenAb(moodle, kurse.single, [for (final a in alle) a.cmid]);
  } on MoodleFehler catch (x) {
    if (course == null) rethrow;
    return [
      'Abgebrochen, nichts geschrieben.',
      x.meldung,
      ...failed,
      for (final a in alle) '${a.kopf(mitKurs: false)}: nicht versucht.',
    ].join('\n');
  }

  final ja = await freigaben.anfragen(
    FreigabeAnfrage(
      testziel: Testziel(kurse: kurse, loescht: [for (final a in alle) ...a.entfernt]),
      ab: ab,
      titel: course?.title(alle.length) ?? titel ?? '${alle.length} Änderungen speichern?',
      knopf: 'Alle speichern',
      punkte: [
        '${alle.length} Seiten $place${alle.first.wo}:',
        ...vorspann,
        for (final a in alle)
          '${a.kopf(mitKurs: false)}: ${[if (anmerkungen[a.ordner] != null) anmerkungen[a.ordner]!, ...a.einzelheiten].join("; ")}',
        if (unveraendert.isNotEmpty)
          'Unverändert, wird nicht gespeichert: ${unveraendert.join(", ")}',
        ...failed,
        'Alles andere bleibt, wie es ist.',
      ],
      vergleich: [
        for (final a in alle) ...[
          Zeile(ZeilenArt.ausgelassen, '════ ${a.kopf(mitKurs: false)} ════'),
          ...a.vergleich,
        ],
      ],
    ),
  );
  if (!ja) return nichtAusgefuehrt;

  // Vor dem ersten Schreiben alle Ordner prüfen: Wurde einer während der
  // Freigabe neu gelesen, gibt es seine freigegebene Änderung nicht mehr, und
  // der Stapel schreibt gar nichts, statt auf halbem Weg zu halten.
  final neuGelesen = <String>[];
  // Only with [course]: what is not written any more.
  final blocked = <Aenderung>{};
  for (var i = 0; i < alle.length; i++) {
    final a = alle[i];
    final gleich = await ordnerSperre(
      ordnerSchluessel(a.ziel, arbeitsordner),
      () async => await _ordnerAbdruck(a.quelle) == abdruecke[i],
    );
    if (gleich) continue;
    if (course == null) {
      neuGelesen.add(a.ordner);
    } else {
      blocked.add(a);
      failed.add('${a.kopf(mitKurs: false)}: Der Ordner wurde während der Freigabe neu gelesen oder verändert.');
    }
  }
  if (neuGelesen.isNotEmpty) {
    return 'Nicht gespeichert: ${neuGelesen.length == 1 ? "Der Ordner ${neuGelesen.single} wurde" : "Die Ordner ${neuGelesen.join(", ")} wurden"} '
        'während der Freigabe neu gelesen oder verändert; die freigegebene Änderung gibt es dort nicht '
        'mehr. Die Ordner und Moodle sind unverändert. Neu lesen und die Änderung noch einmal machen.';
  }

  // Eine während der Freigabe gesperrte oder geänderte spätere Seite darf auch
  // die erste Seite nicht mehr schreiben lassen. Unmittelbar vor jedem POST
  // prüft schreibvorgangNachFreigabe den Stand erneut unter der Objektsperre.
  var stopped = false;
  for (final a in alle) {
    if (blocked.contains(a)) continue;
    final datensatz = Schreibdatensatz(moodle, a.ziel);
    if (datensatz.offen) {
      final line = '${a.kopf(mitKurs: false)}: ${datensatz.hinweis}';
      if (course == null) return line;
      failed.add(line);
      blocked.add(a);
      continue;
    }
    try {
      await ordnerSperre(ordnerSchluessel(a.ziel, arbeitsordner), () async {
        final f = await formularHolen(moodle, a.ziel.adresse);
        _pruefeAenderungsStand(f, a);
      });
    } on SchutzPruefung {
      // Diese Seite lässt sich vorab nicht prüfen; beim Schreiben unten übergibt
      // die App sie der Lehrkraft (E34), und die Prüfung vor dem POST bleibt.
      continue;
    } on MoodleFehler catch (x) {
      final nichtsHinweis = x.meldung.contains('Nichts gespeichert') ? '' : ' Nichts gespeichert.';
      final line = '${a.kopf(mitKurs: false)}: ${x.meldung}$nichtsHinweis';
      if (course == null) return '$line Die Ordner sind unverändert.';
      failed.add(line);
      blocked.add(a);
      if (endsTheBatch(x)) {
        stopped = true;
        break;
      }
    }
  }

  final berichte = <String>[];
  final status = List.filled(alle.length, Aktionsstatus.nichtVersucht);
  var erfolgreich = 0;
  for (var i = 0; !stopped && i < alle.length; i++) {
    final a = alle[i];
    if (blocked.contains(a)) continue;
    final schluessel = ordnerSchluessel(a.ziel, arbeitsordner);
    Formular? formular;
    List<Gesetzt> gesetzt = const [];
    String? abbruch;
    try {
      final ergebnis = await schreibvorgangNachFreigabe<Aenderung>(
        moodle,
        _aenderungAuftrag(
          moodle,
          ziel: a.ziel,
          schluessel: schluessel,
          arbeitsordner: arbeitsordner,
          lesen: () async {
            if (await _ordnerAbdruck(a.quelle) != abdruecke[i]) {
              throw _OrdnerGeaendert(a.ordner);
            }
            final (f, g) = await _formularFuerAenderungPruefen(moodle, a);
            formular = f;
            gesetzt = g;
            return a;
          },
          anfrage: (_) => throw StateError('Gemeinsame Freigabe bereits erteilt.'),
          aktuellesFormular: () => formular,
          setzeFormular: (f, g) {
            formular = f;
            gesetzt = g;
          },
          aktuellesGesetzt: () => gesetzt,
        ),
        freigegeben: freigegebeneStaende[i],
      );
      berichte.add(ergebnis.text);
      if (ergebnis.verified) {
        status[i] = Aktionsstatus.ausgefuehrt;
        erfolgreich++;
      } else {
        status[i] = (ergebnis.sperrhinweis != null || ergebnis.aktionen.contains(Aktionsstatus.unklar))
            ? Aktionsstatus.unklar
            : Aktionsstatus.gescheitert;
        abbruch = '${a.kopf(mitKurs: false)}: nicht verifiziert; siehe Befund oben.';
        // A write without an answer: with saving timing out, each further one
        // would wait for its limit and end up locked (ADR 0052).
        stopped = course != null && status[i] == Aktionsstatus.unklar;
      }
    } on _OrdnerGeaendert {
      status[i] = Aktionsstatus.gescheitert;
      abbruch =
          '${a.kopf(mitKurs: false)}: Der Ordner wurde während des Schreibens neu gelesen oder '
          'verändert, nicht geschrieben.';
    } on SchutzPruefung catch (e) {
      // Der Schutzdienst prüft jede Anfrage für sich: Die übrigen Seiten
      // gehen meist durch, nur diese braucht die Lehrkraft. Zeigt Moodle
      // danach ihren Stand, geht es weiter, sonst Abbruch.
      try {
        final (text, ok) = await ordnerSperre(
          schluessel,
          () => imBrowserUebergeben(
            moodle,
            freigaben,
            a.zurUebergabe(),
            arbeitsordner,
            e,
            stelle: 'Seite ${i + 1} von ${alle.length}',
          ),
        );
        berichte.add(text);
        if (ok) {
          status[i] = Aktionsstatus.ausgefuehrt;
          erfolgreich++;
        } else {
          status[i] = Aktionsstatus.gescheitert;
          abbruch = '${a.kopf(mitKurs: false)}: nicht im Browser gespeichert (oben).';
          // The next page would bring the next handover dialog.
          stopped = course != null;
        }
      } catch (x, st) {
        if (course == null) rethrow;
        // The teacher may have saved it by hand before this failed.
        status[i] = Aktionsstatus.unklar;
        abbruch = '${a.kopf(mitKurs: false)}: ${x is MoodleFehler ? x.meldung : fehlerBeschreibung(x, st)}';
        stopped = true;
      }
    } on MoodleFehler catch (x) {
      status[i] = Aktionsstatus.gescheitert;
      abbruch = '${a.kopf(mitKurs: false)}: ${x.meldung}';
      stopped = course != null && endsTheBatch(x);
    } catch (x, st) {
      status[i] = Aktionsstatus.gescheitert;
      abbruch =
          '${a.kopf(mitKurs: false)}: unerwarteter Fehler ${fehlerBeschreibung(x, st)}';
    }
    if (status[i] == Aktionsstatus.ausgefuehrt) onSaved?.call(a.quelle);
    if (abbruch != null && course != null) {
      failed.add(abbruch);
    } else if (abbruch != null) {
      final aktionszeilen = [
        if (alle.length > 1)
          for (final (idx, r) in alle.indexed)
            'Aktion ${idx + 1}: ${status[idx].wortlaut} – ${r.kopf(mitKurs: false).replaceAll(RegExp(r'\s+'), ' ')} speichern',
      ];
      final rest = [for (final r in alle.skip(i + 1)) r.kopf(mitKurs: false)];
      return [
        'ABGEBROCHEN nach $erfolgreich von ${alle.length} Seiten $place.',
        if (aktionszeilen.isNotEmpty) aktionszeilen.join('\n'),
        ...berichte,
        abbruch,
        if (rest.isNotEmpty)
          'Nicht geschrieben: ${rest.join("; ")}. Ihre Ordner sind unverändert.',
      ].join('\n\n');
    }
  }
  if (failed.isNotEmpty) {
    return [
      'Gespeichert: $erfolgreich von ${alle.length} Seiten $place${alle.first.wo}.',
      for (final (i, a) in alle.indexed)
        '${a.kopf(mitKurs: false)}: ${blocked.contains(a) ? "nicht geschrieben" : status[i].wortlaut}'
            '${status[i] == Aktionsstatus.ausgefuehrt ? ", verified: true" : ""}',
      ...berichte,
      ...failed,
    ].join('\n\n');
  }
  return [
    'Gespeichert: ${alle.length} Seiten $place${alle.first.wo}'
        '${knapp ? ', jede mit Rückleseprobe (verified: true).' : '.'}',
    if (!knapp) ...berichte,
    if (unveraendert.isNotEmpty)
      'Unverändert, nicht gespeichert: ${unveraendert.join(", ")}.',
  ].join('\n\n');
}
