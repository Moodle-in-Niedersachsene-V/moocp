import 'dart:io';
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import '../artbeschreibung/arten.dart' show Aendern, artbeschreibung, artenMit, optionsOnlyTypes, gruppenFelder;
import '../artbeschreibung/etherpad.dart';
import '../artbeschreibung/forum.dart' show singleDiscussionNote;
import '../codeausnahme.dart';
import '../elemente.dart';
import '../formeln.dart';
import '../formular.dart';
import '../formular_lesen.dart';
import '../formular_transport.dart';
import '../kurs.dart';
import '../lokale_datei.dart';
import '../moodle_zugang.dart';
import '../overall_feedback.dart';
import '../schreibdatensatz.dart';
import '../schutzdienst_uebergabe.dart';
import '../scorm_schutz.dart';
import '../script_template.dart';
import '../seb.dart';
import '../stack_skripte.dart';
import '../submission_block.dart';
import '../wirkung_pruefen.dart';
import '../zeilenvergleich.dart';
import 'stand_pruefen.dart';
import 'schreiben.dart';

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
  bool get loescht => loeschende(vorab.modul, gesetzt).isNotEmpty || tauschtPaket ||
      mayDeleteEtherpadGroupPads;

  bool get mayDeleteEtherpadGroupPads =>
      etherpadDeletesGroupPads(vorab.modul, gruppenStand['groupmode'], gruppenWahl['groupmode']);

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
Future<Aenderung?> ordnerVorbereiten(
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
  if (vorgang.offen) throw MoodleFehler(vorgang.blockedNotice);
  final stand = p.join(quelle, '.stand');
  final gespeichert = gespeichertesFormular(stand);
  final gespeicherteFelder = gespeichert == null ? null : formularFelder(gespeichert);
  final gespeicherteArt = gespeicherteFelder == null ? null : wertIn(gespeicherteFelder, 'modulename');
  if (optionsOnlyTypes.contains(gespeicherteArt) &&
      ordnerDateienGeaendert(quelle, stand)) {
    throw MoodleFehler('${typName(gespeicherteArt)}: Bilder und Dateien ändern wird nicht unterstützt. Nichts gespeichert.');
  }
  if (ordnerKarteGeaendert(quelle, stand)) {
    throw MoodleFehler(
      'lernlandkarte.json weicht vom gelesenen Stand ab; aendern schreibt die Karte nicht. '
      'Dafür lernlandkarte_aendern verwenden. Nichts gespeichert.',
    );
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

  if (optionsOnlyTypes.contains(gespeicherteArt)) {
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
  // The type in the folder is only a claim; [ordnerPruefeStand] holds it against the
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
  ordnerPruefeStand(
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
  await ordnerPruefeNeuesteVersion(moodle, ziel, vorab);
  // Fehlt ein Gruppenfeld im Formular (Upstream-choicegroup ohne FEATURE_GROUPS /
  // FEATURE_GROUPINGS), bleibt der Wert null statt '' -- alle drei Prüfstellen
  // vergleichen so einheitlich gegen wertIn, und ein neu auftauchendes oder
  // verschwindendes Feld bricht weiter sicher ab.
  String? droppedRangesHint;
  final trackGroups = artenMit(Aendern.nurGruppen).contains(vorab.modul) ||
      const {'choicegroup', 'etherpadlite'}.contains(vorab.modul);
  final gruppenStand = <String, String?>{
    if (trackGroups)
      for (final k in gruppenFelder) k: wertIn(vorab.felder, k),
  };
  gruppierungPruefen(vorab.form, einstellungen['groupingid'], vorab.kurs);
  final probeFelder = [...vorab.felder];
  final allowChoiceRemoval = vorab.modul == 'choicegroup' &&
      ziel.art == Zielart.aktivitaet &&
      await untouchedSinceCreated(moodle, ziel.id, vorab.kurs);
  final probeSetzen = einstellungenSetzen(
    vorab.form,
    probeFelder,
    einstellungen,
    allowGroupChoiceRemoval: allowChoiceRemoval,
  );
  if (vorab.modul == 'assign' && (zuSchreiben.contains('introeditor') || einstellungen.isNotEmpty)) {
    checkSubmissionBlockSetup(vorab.form, probeFelder, lokal['introeditor'] ?? '', (file) => ordnerElementText(dateien[file]));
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
    if (trackGroups)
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
  if (etherpadDeletesGroupPads(vorab.modul, gruppenStand['groupmode'], gruppenWahl['groupmode'])) {
    einzelheiten.add(etherpadGroupPadWarning);
  }
  if (vorab.modul == 'forum' && wertIn(probeFelder, 'type') == 'single') einzelheiten.add(singleDiscussionNote);
  if (paketAenderung.isNotEmpty) {
    final paket = artbeschreibung(vorab.modul)!.paket!;
    einzelheiten.addAll([paket.hinweis, paket.austausch]);
  }
  if (vorab.modul == 'subcourse') {
    if (targetCourseText(vorab.form, probeFelder) case final target?) einzelheiten.add('Zielkurs: $target');
  }
  final limitHinweis = ordnerLimitHinweis(vorab.modul, einstellungen, probeFelder);
  if (limitHinweis != null) einzelheiten.add(limitHinweis);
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
