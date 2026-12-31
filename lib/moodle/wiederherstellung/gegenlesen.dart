import '../wiederherstellung.dart';
import '../../protokoll.dart';
import '../../zeit_takt.dart';
import '../artbeschreibung/arten.dart' show Aendern, artenMit;
import '../wiederherstellung_fragen.dart';
import '../fragen.dart';
import '../fragen_xml.dart';
import '../kurs.dart';
import '../moodle_zugang.dart';
import '../sicherung.dart';
import '../sicherung_regeln.dart';
import '../test.dart';
import '../wiederherstellung_anhaenge.dart';
import '../wiederherstellung_regeln.dart';
import '../wiederherstellung_texte.dart';

const _courseBadgesUnchecked = 'Kursbadges nicht geprüft: Die App liest nicht zurück, ob Moodle sie '
    'angelegt und ausgeschaltet hat; verified gilt nicht für sie.';

/// Fragt den Hintergrundauftrag ab. Dann liest sie den Kurs zurück. Bei neuer_kurs
/// bestimmt sie die Kursnummer über den Kurznamen; gelingt das nicht, wird weder verborgen
/// noch gegengelesen.
/// Stillstand wird bei jeder Beobachtung geprüft, auch innerhalb desselben Aufrufs.
Future<String> whWarten(
  MoodleZugang moodle,
  Vorgaenge vorgaenge,
  Vorgang vg, {
  required String restoreid,
  required int kontext,
  required int? kurs,
  required List<int> vorherCmids,
  List<int>? vorherAbschnitte,
  required List<ArchivAktivitaet> wiederherstellungAktivitaeten,
  Map<String, List<QuizFrage>>? quizQuellen,
  bool herkunftEigen = false,
  Duration gesamt = const Duration(minutes: 10),
  Duration takt = const Duration(seconds: 3),
}) async {
  final ende = jetzt().add(gesamt);
  var abfrageSchritt = 0;
  String? letzteDiagnose;
  try {
    await vorgaenge.aktualisieren(vg, text: 'Phase: Moodle-Fortschritt abfragen.');
    while (true) {
      vorgaenge.pruefeBindung(vg);
      // Operation „restore" und die Restore-ID als backupids: ungemessen.
      final antwort = await moodle.dienst('core_backup_get_async_backup_progress', {
        'backupids': [restoreid],
        'contextid': kontext,
      });
      final stand = bewerteFortschritt(antwort, restoreid);
      final diagnose = fortschrittDiagnose(antwort, restoreid);
      await vorgaenge.aktualisieren(vg, text: 'Phase: Moodle-Prozess. $diagnose');
      if (diagnose != letzteDiagnose) {
        moodle.protokoll.eintrag(Art.info, 'Wiederherstellung, Fortschritt: $diagnose');
        letzteDiagnose = diagnose;
      }
      if (stand == SicherungStand.fertig) break;
      if (stand == SicherungStand.fehlgeschlagen) {
        // Das Fehlerfeld entscheidet nicht: Der Zielkurs wird frisch gelesen und
        // geprüft, die App wiederholt und startet nichts neu.
        return await whNachFehler(moodle, vorgaenge, vg,
            beleg: (
              art: fehlerArt(antwort, restoreid),
              beendet: fehlerBeendet(antwort, restoreid),
              fortschritt: fortschrittswert(antwort, restoreid),
            ),
            kontext: kontext,
            kurs: kurs,
            vorherCmids: vorherCmids,
            vorherAbschnitte: vorherAbschnitte,
            erwartet: wiederherstellungAktivitaeten,
            quizQuellen: quizQuellen,
            herkunftEigen: herkunftEigen);
      }
      if (stand == SicherungStand.unklar) {
        await whUebergang(vorgaenge, vg, WiederherstellungStand.unklar,
            text: 'Die Antwort von Moodle passt auf kein bekanntes Muster.');
        return 'Unklar (Nummer ${vg.id}): Die Antwort passt auf kein bekanntes Muster. '
            'wiederherstellung_status prüft erneut.';
      }
      final fortschritt = fortschrittswert(antwort, restoreid);
      final jetzige = jetzt();
      if (fortschrittNeuBeobachtet(vg.fortschritt, fortschritt, vg.fortschrittSeit)) {
        await vorgaenge.aktualisieren(vg, fortschritt: fortschritt, fortschrittSeit: jetzige);
      }
      if (istStillstand(jetzige, vg.fortschrittSeit)) {
        return stillstandText(
          nummer: vg.id,
          werkzeug: 'wiederherstellung_status',
          fortschritt: fortschritt,
          seit: jetzige.difference(vg.fortschrittSeit!),
          ursachen: 'Die Ad-hoc-Aufgaben oder der Cron von Moodle laufen nicht weiter; '
              'die Administration prüft das. Die Wiederherstellung ist nicht als gescheitert gemeldet.',
        );
      }
      if (jetzt().isAfter(ende)) {
        return 'Die Wiederherstellung läuft noch (Nummer ${vg.id}), letzte Beobachtung '
            '${fortschritt == null ? 'unbekannt' : '${(fortschritt * 100).round()} %'}. '
            'Mit wiederherstellung_status später prüfen.';
      }
      await schlafe(naechsterTakt(abfrageSchritt++, takt, stufen: moodleAbfrageStufen));
    }
    final ziel = kurs ?? await whNeuerKurs(moodle, vg);
    if (ziel == null) {
      final befund = 'Die Kursnummer des neuen Kurses ist nicht eindeutig bestimmbar (kein oder mehrere neue eigene '
          'Kurse mit dem Kurznamen). '
          '${vg.sichtbarkeit == WiederherstellungsSichtbarkeit.verborgen ? 'Die Aktivitäten wurden NICHT verborgen. ' : ''}'
          'Aktivitäten nicht gegengelesen; Kursnummer, Kategorie und Sichtbarkeit des Kurses nicht geprüft. '
          'Kurs bitte in Moodle prüfen.${vg.courseBadges ? ' $_courseBadgesUnchecked' : ''}';
      await whUebergang(vorgaenge, vg, WiederherstellungStand.fertig, text: befund, verified: false);
      return 'Neuer Kurs angelegt (Nummer ${vg.id}), nicht verifiziert. $befund';
    }
    await vorgaenge.aktualisieren(vg, text: 'Phase: Zielkurs und Dateien gegenlesen.');
    return await whGegenlesen(moodle, vorgaenge, vg, kurs: ziel, vorherCmids: vorherCmids,
        vorherAbschnitte: vorherAbschnitte,
        erwartet: wiederherstellungAktivitaeten, quizQuellen: quizQuellen, herkunftEigen: herkunftEigen);
  } catch (e) {
    if (vg.wiederherstellung != WiederherstellungStand.fertig) {
      await whUebergang(vorgaenge, vg, WiederherstellungStand.unklar,
          text: '${vg.text} Abfrage nicht gelungen (${e.runtimeType}); wiederherstellung_status prüft erneut.');
    }
    rethrow;
  }
}

/// Die Zeilen zur Fragenherkunft in der Freigabe, vor dem Start. Ohne eigene
/// Sammlung belegt nur ein eindeutig quizlokaler Kontext die Herkunft. Sachnummern liest die App wie
/// fragen_lesen über Kategorien und Export.
Future<({List<String> zeilen, bool eigen})> whHerkunftZeilen(
    MoodleZugang moodle, ArchivBefund befund, int? sammlung) async {
  if (!befund.aktivitaeten.any((a) => a.modul == 'quiz')) return (zeilen: const <String>[], eigen: false);
  if (sammlung == null) {
    // Ohne Sammlung belegen nur quizlokale Fragen die eigene Herkunft: Sie liegen im Archiv
    // im Kontext des Quiz und werden mit ihm gesichert, ein Vergleich von Sachnummern entfällt.
    final lokal = befund.quizUnlesbar.isEmpty &&
        befund.quizFragen.isNotEmpty &&
        befund.quizFragen.values.every((fragen) => fragen.isNotEmpty && fragen.every((f) => f.lokal == true));
    if (lokal) {
      return (
        zeilen: [
          for (final e in befund.quizFragen.entries)
            'Quiz ${e.key}: ${herkunftPruefen(verwendet: e.value, eigeneSachnummern: const {}, eigeneAnzahl: 0).text}',
        ],
        eigen: true,
      );
    }
    return (
      zeilen: [
        for (final e in befund.quizFragen.entries)
          'Quiz ${e.key}: ${herkunftPruefen(verwendet: e.value, eigeneSachnummern: const {}, eigeneAnzahl: 0).text}',
        if (befund.quizFragen.isEmpty || befund.quizUnlesbar.isNotEmpty)
          'Fragenherkunft nicht geprüft: Quellfragen nicht vollständig lesbar (Prüflücke).',
      ],
      eigen: false,
    );
  }
  if (befund.quizFragen.isEmpty && befund.quizUnlesbar.isEmpty) {
    final h = herkunftPruefen(verwendet: null, eigeneSachnummern: const {}, eigeneAnzahl: 0);
    return (zeilen: [h.text], eigen: false);
  }
  final nummern = <String>{};
  var anzahl = 0;
  if (befund.quizFragen.isNotEmpty) {
    for (final k in await kategorienLesen(moodle, sammlung)) {
      if (k.anzahl == 0) continue;
      for (final f in fragenAusXml(await exportieren(moodle, sammlung, k))) {
        anzahl++;
        final nr = f.idnummer;
        if (nr != null) nummern.add(nr);
      }
    }
  }
  final befunde = <HerkunftBefund>[];
  final zeilen = <String>[];
  for (final e in befund.quizFragen.entries) {
    final h = herkunftPruefen(verwendet: e.value, eigeneSachnummern: nummern, eigeneAnzahl: anzahl);
    befunde.add(h);
    zeilen.add('Quiz ${e.key}: ${h.text}');
  }
  // Unlesbare Quizze: Prüflücke statt Abbruch des Archivs.
  for (final q in befund.quizUnlesbar) {
    final h = HerkunftBefund(HerkunftArt.pruefluecke,
        'Herkunft nicht geprüft: quiz.xml oder questions.xml ist nicht lesbar (Prüflücke).');
    befunde.add(h);
    zeilen.add('Quiz $q: ${h.text}');
  }
  return (zeilen: zeilen, eigen: herkunftVerifiziert(befunde));
}

/// Liest neue Aktivitäten zurück und verbirgt sie nur bei entsprechender Wahl (E20).
/// Bei „wie Quelle“ bestätigt verified keinen Sichtbarkeits- oder Voraussetzungsvergleich.
Future<String> whGegenlesen(
  MoodleZugang moodle,
  Vorgaenge vorgaenge,
  Vorgang vg, {
  required int kurs,
  required List<int> vorherCmids,
  List<int>? vorherAbschnitte,
  required List<ArchivAktivitaet> erwartet,
  Map<String, List<QuizFrage>>? quizQuellen,
  bool herkunftEigen = false,
  FehlerBeleg? fehler,
}) async {
  // Erneut aufrufbar (nach „unklar"): Verborgenes wird nicht noch einmal angefasst.
  vorgaenge.pruefeBindung(vg);
  final verbergen = vg.sichtbarkeit == WiederherstellungsSichtbarkeit.verborgen;
  // In a course this restore created, everything comes from the backup, matched by title or not.
  final neuerKurs = vg.kurs == 0;
  final vorVerbergen = await kursLesen(moodle, kurs);
  final zugeordnet = importierteCmidsEindeutig(
    erwartet: erwartet,
    vorher: vorherCmids.toSet(),
    aktuell: [for (final a in vorVerbergen.nachCmid.values) (cmid: a.cmid, modul: a.modul, titel: a.name)],
  );
  final sichtbareNeue = [
    for (final cmid in neuerKurs ? vorVerbergen.nachCmid.keys : zugeordnet ?? const <int>[])
      if (vorVerbergen.nachCmid[cmid]!.sichtbar) cmid
  ];
  final verborgenGesendet = verbergen && sichtbareNeue.isNotEmpty;
  if (verborgenGesendet) {
    vorgaenge.pruefeBindung(vg);
    await kursAktion(moodle, kurs, 'cm_hide', sichtbareNeue);
  }

  vorgaenge.pruefeBindung(vg);
  final jetzt = verborgenGesendet ? await kursLesen(moodle, kurs) : vorVerbergen;
  final neue = [
    for (final a in jetzt.nachCmid.values)
      if (!vorherCmids.contains(a.cmid)) a,
  ];
  if (fehler != null && neue.isEmpty) {
    // Nach einem gemeldeten Fehler: Nichts Neues im Kurs. Nur mit belegtem Prozessende ist das
    // ein Fehlschlag; sonst kann der Hintergrundauftrag noch hängen.
    if (!fehler.beendet) {
      return whFehlerHaengt(vorgaenge, vg, fehler, kurs: kurs, befund: 'Im Zielkurs ist noch nichts Neues angekommen.');
    }
    await whUebergang(vorgaenge, vg, WiederherstellungStand.fehlgeschlagen,
        text: 'Moodle meldete einen Fehler (${fehler.art}), der Prozess ist beendet und der Zielkurs enthält '
            'nichts Neues. Eine Wiederholung ist gefahrlos.');
    return 'Der Vorgang ist fehlgeschlagen (Nummer ${vg.id}): Moodle meldete einen Fehler (${fehler.art}), der Prozess '
        'ist beendet, und im Zielkurs ist nachweislich nichts Neues (keine neuen Aktivitäten). Eine Wiederholung ist '
        'gefahrlos, die Sperre ist frei.';
  }
  final abschliessendZugeordnet = importierteCmidsEindeutig(
    erwartet: erwartet,
    vorher: vorherCmids.toSet(),
    aktuell: [for (final a in jetzt.nachCmid.values) (cmid: a.cmid, modul: a.modul, titel: a.name)],
  );
  final zuordnungUnveraendert = zugeordnet != null && abschliessendZugeordnet != null &&
      zugeordnet.toSet().containsAll(abschliessendZugeordnet) && abschliessendZugeordnet.toSet().containsAll(zugeordnet);
  final alleVerborgen = neuerKurs
      ? neue.isNotEmpty && neue.every((a) => !a.sichtbar)
      : zuordnungUnveraendert && zugeordnet.isNotEmpty &&
          zugeordnet.every((cmid) => jetzt.nachCmid[cmid]?.sichtbar == false);
  final sichtbarkeitOk = !verbergen || alleVerborgen;
  final liste = neue.map((a) => '„${a.name}" (${a.modul}${a.sichtbar ? ', sichtbar' : ', verborgen'})').join(', ');
  // Ersetzen: Das Alte muss weg sein. Verglichen wird mit der Liste von vor dem Lauf (der, die die
  // Lehrkraft freigegeben hat), nicht mit der Zahl der neuen Aktivitäten. Ohne gespeicherte Liste
  // (kann eine Statusabfrage nach einem Neustart treffen) ist das nicht prüfbar und wird so gesagt.
  final ersetzt = vg.loeschend;
  final loeschPruefbar = ersetzt && vg.vorherCmids != null;
  final altUebrig = loeschPruefbar
      ? [for (final c in vorherCmids) ?jetzt.nachCmid[c]]
      : const <KursAktivitaet>[];
  final loeschOk = !ersetzt || (loeschPruefbar && altUebrig.isEmpty);
  final loeschText = !ersetzt
      ? null
      : !loeschPruefbar
          ? 'Löschen nicht geprüft: Die Liste der Aktivitäten von vor dem Lauf ist nicht gespeichert (nicht verifiziert).'
          : altUebrig.isNotEmpty
              ? 'Abweichung: ${altUebrig.length} der vor dem Lauf gelisteten Aktivitäten sind noch im Kurs: '
                  '${altUebrig.take(5).map((a) => '„${a.name}" (${a.modul}, cmid ${a.cmid})').join(', ')}'
                  '${altUebrig.length > 5 ? ' und ${altUebrig.length - 5} weitere' : ''}. '
                  'Möglich, dass Moodle das Löschen noch im Hintergrund abschließt; die Lehrkraft sieht im Kurs nach.'
              : vorherCmids.isEmpty
                  ? 'Löschen: Vor dem Lauf gab es keine Aktivitäten im Kurs; nichts war zu löschen.'
                  : 'Löschen: Alle ${vorherCmids.length} vor dem Lauf gelisteten Aktivitäten sind aus dem Kurs verschwunden.';
  // Anhänge und Bilder der eindeutig zugeordneten Aktivitäten zurücklesen.
  // Nur bei eindeutiger Zuordnung; sonst bleibt die Prüfung aus (keine Raterei).
  final bestaetigt = zuordnungUnveraendert ? abschliessendZugeordnet : null;
  vorgaenge.pruefeBindung(vg);
  // Nicht schreibbare Typen stehen nicht in der Positivliste: ihr Formular wird nicht gelesen.
  // Die übrigen werden unabhängig davon geprüft; das Ungeprüfte nennt nichtSchreibbarePruefluecke.
  final lesbar = bestaetigt == null
      ? const <int>[]
      : [for (final cmid in bestaetigt) if (artenMit(Aendern.alleEinstellungen).contains(jetzt.nachCmid[cmid]!.modul)) cmid];
  vorgaenge.pruefeBindung(vg);
  final quelle = lesbar.isEmpty ? null : await sicherungsArchivOeffnen(vorgaenge, vg);
  final zuPruefen = [
    for (final cmid in lesbar)
      (cmid: cmid, modul: jetzt.nachCmid[cmid]!.modul, titel: jetzt.nachCmid[cmid]!.name),
  ];
  final anhang = lesbar.isEmpty
      ? null
      : await anhaengePruefen(moodle, vorgaenge, vg, zuPruefen, quelle: quelle);
  final texte = lesbar.isEmpty
      ? null
      : await textePruefen(moodle, vorgaenge, vg, zuPruefen, quelle: quelle);
  final basis = !neuerKurs && zugeordnet == null
      ? 'Importierte Aktivitäten konnten nicht eindeutig von anderen neuen Aktivitäten unterschieden werden. Keine Aktivität wurde verborgen; bitte prüfen.'
      : !neuerKurs && !zuordnungUnveraendert
          ? 'Beim Gegenlesen kamen weitere oder mehrdeutige neue Aktivitäten hinzu. '
              '${verbergen ? 'Nur zuvor eindeutig zugeordnete Importaktivitäten wurden verborgen; ' : ''}bitte prüfen.'
      : neue.isEmpty
      ? 'Keine neuen Aktivitäten im Kurs gefunden.'
      : sichtbarkeitOk
          ? 'Neu im Kurs: $liste.'
          : 'Neu im Kurs: $liste. Nicht alle sind verborgen; bitte prüfen.';
  // Verglichen wird: Aktivitäten nach Typ und Titel, Anhänge nach Inhalt (SHA-1), die Texte der
  // Editorfelder nach Normalisierung von Instanzadresse und Dateipfaden
  // (`wiederherstellung_texte.dart`), Fragen nach Name. Einstellungen werden nicht verglichen.
  // Fragenvergleich nach dem Wiederherstellen: je Quiz aus dem Archiv, zugeordnet
  // über den Titel (bei genau einem Quiz auf beiden Seiten auch ohne). Was sich nicht
  // eindeutig zuordnen lässt, ist je Quiz eine Prüflücke, nie Gleichheit.
  final archivQuizTitel = [for (final a in erwartet) if (a.modul == 'quiz') a.titel];
  final vergleiche = <FragenVergleich>[];
  // Woher die Fragen der neuen Tests kommen (nur lesen, aus derselben Zusammenstellung; ohne
  // Einfluss auf verified). Ob Moodle beim Wiederherstellen in einen anderen Kurs die Bank des
  // Quelltests weiter verwendet, ist nicht gemessen -- die Zeile nennt nur, was die Seite zeigt.
  final herkunft = <String>[];
  if (archivQuizTitel.isNotEmpty) {
    final zuordnung = quizZuordnen(
      archivQuizTitel: archivQuizTitel,
      quellen: quizQuellen,
      neueQuizze: [for (final a in neue) if (a.modul == 'quiz') (cmid: a.cmid, name: a.name)],
    );
    for (final z in zuordnung) {
      final FragenVergleich v;
      if (z.luecke != null) {
        v = FragenVergleich(VergleichArt.pruefluecke,
            'Fragenvergleich nicht möglich (Prüflücke): ${z.luecke}');
      } else {
        final zielTest = await testLesen(moodle, z.zielCmid!, banken: true);
        herkunft.add('Herkunft der Fragen im Quiz „${z.titel}" (cmid ${z.zielCmid}): ${zielTest.herkunftText()}');
        v = fragenVergleichen(
          quelle: z.quelle,
          ziel: [for (final p in zielTest.plaetze) (name: p.name, zufall: p.zufall)],
        );
      }
      vergleiche.add(FragenVergleich(v.art, 'Quiz „${z.titel}": ${v.text}', fehlend: v.fehlend, zusaetzlich: v.zusaetzlich));
    }
  }
  // Der Sichtbarkeitsvergleich mit der Quelle ist bei „wie Quelle“ ausdrücklich ausgenommen.
  final anhangOk = anhang == null || anhang.vollstaendig;
  final texteOk = texte == null || texte.vollstaendig;
  final vergleichOk = vergleiche.every(quizVerifiziert);
  // Nur eigene Fragen und lesbare Aktivitätstypen erlauben eine vollständige Verifikation.
  final herkunftOk = erwartet.every((a) => a.modul != 'quiz') || herkunftEigen;
  final schreibPruefluecke = nichtSchreibbarePruefluecke(erwartet.map((a) => a.modul));
  final verifiziert = zuordnungUnveraendert && zugeordnet.isNotEmpty && sichtbarkeitOk &&
      anhangOk && texteOk && vergleichOk && herkunftOk && schreibPruefluecke == null && loeschOk;
  final leereNeueAbschnitte = vorherAbschnitte == null
      ? const <KursAbschnitt>[]
      : [
          for (final a in jetzt.abschnitte)
            if (!a.istUnterabschnitt && !vorherAbschnitte.contains(a.id) && a.aktivitaeten.isEmpty) a,
        ];
  final fuellAbschnitteText = leereNeueAbschnitte.isEmpty
      ? null
      : 'Beim Wiederherstellen '
          '${leereNeueAbschnitte.length == 1 ? 'entstand 1 neuer leerer Abschnitt' : 'entstanden ${leereNeueAbschnitte.length} neue leere Abschnitte'} '
          'im Zielkurs: ${leereNeueAbschnitte.map((a) => 'Abschnitt ${a.nummer} [id ${a.id}]${a.titel.isEmpty ? '' : ' „${a.titel}"'}').join(', ')} '
          '(mögliche Füllabschnitte von Moodle; bei Bedarf prüfen oder entfernen).';
  final zusatz = [
    if (neuerKurs) await whNeuerKursAngaben(moodle, kurs),
    if (neuerKurs && !zuordnungUnveraendert)
      'Die Aktivitäten ließen sich nicht eindeutig der Sicherung zuordnen; bitte prüfen.',
    gruppierungsHinweis,
    ?missingContentNote(erwartet.map((a) => a.modul)),
    ?fuellAbschnitteText,
    ?loeschText,
    if (ersetzt)
      'Einschreibungen und Gruppen: Die App hat „behalten" eingestellt; ob sie noch da sind, ist nicht '
          'gegengeprüft (Teilnehmende werden nicht gelesen).',
    if (!verbergen) 'Sichtbarkeit und Voraussetzungen nicht gegengeprüft; verified gilt für die übrigen Prüfungen.',
    if (anhang != null) anhang.text,
    if (texte != null) texte.text,
    'Einstellungen der Aktivitäten sind nicht gegengeprüft (Prüflücke); verified gilt nicht für sie.',
    if (vg.courseBadges) _courseBadgesUnchecked,
    for (final v in vergleiche) v.text,
    ...herkunft,
    if (!herkunftOk) 'Fragenherkunft nicht bestätigt: Die Fragen sind nicht eindeutig als quizlokal nachgewiesen. '
        'Sie können aus einer geteilten Sammlung stammen; Abhängigkeiten von der Quellsammlung bleiben ungeprüft.',
    ?schreibPruefluecke,
  ].join(' ');
  // Nur die während dieses Laufs zweimal bestätigte Zuordnung ist Provenienz.
  vg.importierteAktivitaeten = bestaetigt == null
      ? null
      : [
          for (final cmid in bestaetigt)
            (
              cmid: cmid,
              modul: jetzt.nachCmid[cmid]!.modul,
              titel: jetzt.nachCmid[cmid]!.name,
            ),
        ];
  final text = zusatz.isEmpty ? basis : '$basis $zusatz';
  final pruefbefund = verifiziert
      ? (verbergen ? 'verborgen: verified; verified: true' : 'verified: true (ohne Sichtbarkeit und Voraussetzungen)')
      : 'verified: false; nicht verifiziert: Zuordnung, Sichtbarkeitswahl oder Anhänge, Texte oder Vergleich nicht bestätigt, siehe Prüfbefund';
  if (fehler != null) {
    // Moodle meldete einen Fehler: Ob er den Inhalt betrifft, zeigt nur der Vergleich mit der Quelle.
    final abweichungen = [
      if (zugeordnet == null || !zuordnungUnveraendert) whZahlAbweichung(erwartet, neue),
      if (verbergen && zuordnungUnveraendert && !alleVerborgen) 'Nicht alle neuen Aktivitäten sind verborgen.',
      if (altUebrig.isNotEmpty || (ersetzt && !loeschPruefbar)) ?loeschText,
      if (anhang != null && anhang.abweichend) anhang.text,
      if (texte != null && texte.abweichend) texte.text,
      for (final v in vergleiche) if (v.art == VergleichArt.abweichung) v.text,
    ];
    if (abweichungen.isNotEmpty) {
      final befund = 'Der Zielkurs weicht ab: ${abweichungen.join(' ')}';
      if (!fehler.beendet) return whFehlerHaengt(vorgaenge, vg, fehler, kurs: kurs, befund: befund);
      await whUebergang(vorgaenge, vg, WiederherstellungStand.unklar,
          text: 'Moodle meldete einen Fehler (${fehler.art}); der Zielkurs ist unvollständig oder weicht ab. '
              'Die Lehrkraft entscheidet.');
      return 'Moodle meldete einen Fehler (${fehler.art}) und beendete den Prozess; der Zielkurs ist unvollständig '
          'oder weicht ab (Nummer ${vg.id}). $befund Nichts wurde wiederholt. Der Vorgang bleibt gesperrt, bis die '
          'Lehrkraft entscheidet. Optionen: (1) eine bewusste Wiederholung mit wiederholung_von=${vg.id} (neue Freigabe, '
          'warnt vor Dubletten; schon vorhandene Teile würden doppelt), oder (2) das Fehlende einzeln anlegen '
          '(bei Bildern aufwendiger).';
    }
    const kopf = 'Moodle meldete einen Fehler, der Inhalt ist aber vollständig und stimmt mit der Quelle überein '
        '(soweit geprüft).';
    final fertigText = '$kopf $text';
    await whUebergang(vorgaenge, vg, WiederherstellungStand.fertig, text: fertigText, verified: verifiziert);
    return '$kopf Wiederhergestellt (Nummer ${vg.id}): ${neue.isEmpty ? 'keine neuen Aktivitäten' : liste}. $pruefbefund.'
        '${zusatz.isEmpty ? '' : ' $zusatz'}';
  }
  await whUebergang(vorgaenge, vg, WiederherstellungStand.fertig, text: text, verified: verifiziert);
  return 'Wiederhergestellt (Nummer ${vg.id}): ${neue.isEmpty ? 'keine neuen Aktivitäten' : liste}. $pruefbefund.'
      '${zusatz.isEmpty ? '' : ' $zusatz'}';
}
