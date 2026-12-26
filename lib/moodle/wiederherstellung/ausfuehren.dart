import 'package:html/parser.dart' as html_parser;
import '../wiederherstellung.dart';
import '../../protokoll.dart';
import '../formular.dart';
import '../wiederherstellung_fragen.dart';
import '../moodle_zugang.dart';
import '../sicherung.dart';
import '../sicherung_regeln.dart';
import '../wiederherstellung_regeln.dart';
import '../formular_transport.dart';

Future<String> whAusfuehren(
  MoodleZugang moodle,
  Vorgaenge vorgaenge,
  Vorgang vg, {
  required List<int> bytes,
  required int kontext,
  required Zielweg zielweg,
  required int? kurs,
  required int? kategorie,
  required String? neuerKursName,
  required String? kurzname,
  required List<int> vorherCmids,
  List<int>? vorherAbschnitte,
  required List<ArchivAktivitaet> wiederherstellungAktivitaeten,
  Map<String, List<QuizFrage>>? quizQuellen,
  bool herkunftEigen = false,
  required bool wholeCourse,
  required String vorherText,
  required String name,
}) async {
  var vorUpload = true;
  var platzhalter = false;
  try {
    if (vorherText.isNotEmpty) {
      await vorgaenge.aktualisieren(vg, text: vorherText);
    }

    // Formular „Wiederherstellen" holen; der Entwurfsbereich ist sein Feld backupfile.
    await vorgaenge.aktualisieren(vg, text: 'Phase: Uploadformular lesen.');
    final f = await formularHolen(
      moodle,
      '/backup/restorefile.php?contextid=$kontext',
      mitFeld: 'backupfile',
    );
    final itemid = wertIn(f.felder, 'backupfile');
    if (itemid == null) {
      // Nur Feldnamen, nie Werte (E11): Sie zeigen, welches Formular Moodle lieferte.
      final namen = {for (final e in f.felder) e.key}.take(30).join(', ');
      throw MoodleFehler(
        'Das Formular nennt keinen Entwurfsbereich (Felder: $namen). Nichts geändert.',
      );
    }
    await vorgaenge.aktualisieren(vg, text: 'Phase: Sicherungsdatei hochladen.');
    await hochladen(moodle, f, itemid, '/', name, bytes, sicherung: true);
    await whUebergang(vorgaenge, vg, WiederherstellungStand.hochgeladen,
        text: 'Phase: Restore-Assistent, Sicherungsdetails und Ziel.',
        vorherCmids: vorherCmids,
        vorherAbschnitte: vorherAbschnitte,
        wiederherstellungAktivitaeten: wiederherstellungAktivitaeten);

    // Formular absenden: Moodle legt die Datei ab und leitet zum Assistenten.
    final r = await moodle.senden(f.aktion, f.felder);
    final ziel = moodle.umleitungsziel(r) ?? r.adresse;
    final laufzeit = ziel.queryParameters['filename'];
    if (ziel.path != '/backup/restore.php' || laufzeit == null || laufzeit.isEmpty) {
      throw MoodleFehler('Moodle übernimmt die Datei nicht (keine Kennung). Nichts geändert.');
    }
    await vorgaenge.aktualisieren(vg, wiederherstellungDatei: laufzeit);

    // Schritt 2: Sicherungsdetails (gemessen: schlichtes Formular ohne mform, stage=2).
    final adresse = '/backup/restore.php?contextid=$kontext&filename=$laufzeit';
    final s1 = restoreSeite(await moodle.lesen(adresse));
    if (schrittVon(s1.felder) != '2') {
      throw MoodleFehler('Die Seite Sicherungsdetails kommt nicht wie gemessen. Nichts geändert.');
    }

    // Zielseite (stage=4): Moodle bietet je Zielweg ein eigenes Formular an
    // (gemessen im Kurskontext). Nur das Formular mit dem gewählten target senden;
    // fehlt es, wird das nicht erzwungen.
    final zielAntwort = await moodle.senden(s1.aktion, s1.felder);
    if (schrittVon(restoreSeite(zielAntwort).felder) != '4') {
      throw MoodleFehler('Die Zielseite kommt nicht wie gemessen. Nichts geändert.');
    }
    final angebote = restoreFormulare(zielAntwort);
    final angeboten = {for (final a in angebote) ...a.ziele};
    final gewaehlt = angebote.where((a) => a.ziele.contains('${zielweg.moodle}')).firstOrNull;
    if (gewaehlt == null) {
      throw MoodleFehler('Moodle bietet „${zielweg.nennung}" auf dieser Seite nicht an '
          '(angeboten: ${angeboten.isEmpty ? 'keine' : angeboten.join(', ')}). Nichts geändert. '
          '${whErsatzweg(zielweg, angeboten) ?? 'Aufbau der Seite: ${formularAufbau(zielAntwort)}'}');
    }
    final f2 = [...gewaehlt.felder];
    setze(f2, 'target', '${zielweg.moodle}');
    // targetid: der Kurs bei den Wegen mit Kurs-ID, die Kategorie bei neuer_kurs.
    setze(f2, 'targetid', zielweg.brauchtKurs ? '$kurs' : '$kategorie');
    platzhalter = zielweg == Zielweg.neuerKurs;
    final a4 = await moodle.senden(gewaehlt.aktion, f2);
    final s4 = restoreSeite(a4);
    if (!s4.felder.any((e) => e.key == '_qf__restore_settings_form')) {
      throw MoodleFehler('Der Zielweg „${zielweg.nennung}" wird nicht wie gemessen angenommen (UNGEMESSEN). Nichts weiter gestartet.');
    }

    // Schritt 4: Einstellungen, nur wenn keine Nutzerdaten vorgesehen sind.
    await vorgaenge.aktualisieren(vg, text: 'Phase: Restore-Assistent, Einstellungen und Schema.');
    if (!ohneNutzerdaten(s4.felder)) {
      throw MoodleFehler('Die Einstellungen sehen Nutzerdaten vor; abgebrochen. Nichts geändert.');
    }
    final einstellungen = [...s4.felder];
    // Only a whole course takes course badges along; a single activity does not.
    setCourseBadges(html_parser.parse(a4.text).documentElement!, einstellungen, on: wholeCourse);
    final a8 = await moodle.senden(s4.aktion, einstellungen);
    final s8 = restoreSeite(a8);
    if (!s8.felder.any((e) => e.key == '_qf__restore_schema_form')) {
      throw MoodleFehler('Das Schema kommt nicht wie gemessen. Nichts weiter gestartet.');
    }
    if (!ohneNutzerdaten(s8.felder)) {
      throw MoodleFehler('Das Schema sieht Nutzerdaten vor; abgebrochen. Nichts geändert.');
    }
    final schema = [...s8.felder];
    // Ersetzen: Einschreibungen, Rollen, Gruppen und Gruppierungen behalten. Moodle leert den Kurs
    // sonst samt ihnen (Vorgabe: nicht behalten). Beide Einstellungen stehen auf der Schema-Seite.
    // Fehlt eine, geht es nicht weiter: Der Abbruch geschieht vor dem Start, im Kurs ist noch
    // nichts gelöscht.
    final behalten = <String>[];
    if (zielweg.loescht) {
      final felder = behaltenFelder(a8);
      if (felder.rollen == null || felder.gruppen == null) {
        throw MoodleFehler('Moodle bietet beim Ersetzen nicht beide Einstellungen „Aktuelle Rollen und '
            'Einschreibungen behalten" und „Aktuelle Gruppen und Gruppierungen behalten" an '
            '(fehlt: ${[if (felder.rollen == null) 'Rollen und Einschreibungen', if (felder.gruppen == null) 'Gruppen und Gruppierungen'].join(', ')}). '
            'Ohne sie würden Einschreibungen und Gruppen mitgelöscht. Abgebrochen, bevor etwas gelöscht wurde; '
            'im Kurs ist nichts geändert.');
      }
      behalten.addAll([felder.rollen!, felder.gruppen!]);
      for (final name in behalten) {
        setze(schema, name, '1');
      }
    }
    // Neuer Kurs: Kursname, Kurzname und (falls das Formular es bietet) verborgen.
    var sichtbarGesetzt = false;
    if (zielweg == Zielweg.neuerKurs) {
      sichtbarGesetzt = whNeuerKursFelder(schema, neuerKursName!, kurzname!);
    }
    final s16 = restoreSeite(await moodle.senden(s8.aktion, schema));
    if (!s16.felder.any((e) => e.key == '_qf__restore_review_form')) {
      throw MoodleFehler('Die Prüfseite kommt nicht wie gemessen. Nichts weiter gestartet.');
    }
    // Die Prüfseite trägt jede Einstellung als verstecktes Feld weiter. Ohne beide auf 1 startet nichts.
    final geprueft = letzteWerte(s16.felder);
    if (behalten.any((name) => geprueft[name] != '1')) {
      throw MoodleFehler('Moodle hat die Einstellung zum Behalten von Einschreibungen und Gruppen nicht '
          'übernommen. Abgebrochen, bevor etwas gelöscht wurde; im Kurs ist nichts geändert.');
    }

    // Die Kennung für den Fortschritt ist die Restore-ID aus dem Prüfformular
    // (Feld restoreid), nicht der Dateinamen-Hash der Laufzeit (gemessen: Moodle
    // lehnt den Hash mit „Ungültiger Parameterwert" ab). Fehlt sie, startet nichts.
    final restoreid = wertIn(s16.felder, 'restore');
    if (restoreid == null || !RegExp(r'^[0-9a-f]{32}$').hasMatch(restoreid)) {
      throw MoodleFehler('Das Prüfformular nennt keine Kennung der Wiederherstellung (restoreid). Nichts weiter gestartet.');
    }

    // Ab hier: Schritt 16 startet die Wiederherstellung. Nie erneut senden.
    vorUpload = false;
    await whUebergang(vorgaenge, vg, WiederherstellungStand.laufend,
        text: 'Phase: Wiederherstellungsstart senden; Ausgang noch nicht bestätigt.',
        laufzeit: laufzeit, backupid: restoreid, kontext: kontext);
    try {
      var start = await moodle.senden(s16.aktion, s16.felder);
      verbotenAblehnen(start);
      if (start.status >= 400) {
        throw MoodleFehler('Der Wiederherstellungsstart wurde mit HTTP ${start.status} beantwortet. '
            'Der Ausgang ist unklar; mit wiederherstellung_status prüfen, nicht neu senden.');
      }
      moodle.protokoll.eintrag(Art.info, 'Wiederherstellungsstart: ${startDiagnose(start)}');
      // Rollenzuordnung (gemessen auf einer Produktivinstanz): Passt eine Rolle der
      // Sicherung nicht unmittelbar zu einer des Ziels, hält Moodle nach dem Prüfen
      // an und wartet auf „Weiter". Die Vorgabe von Moodle gilt; Nutzerdaten sind
      // ohnehin ausgeschlossen (ohneNutzerdaten). Genau eine solche Seite, nie mehr.
      final rollen = rollenzuordnung(start);
      if (rollen != null) {
        await vorgaenge.aktualisieren(vg, text: 'Phase: Restore-Assistent, Rollenzuordnung.');
        start = await moodle.senden(rollen.aktion, rollen.felder);
        verbotenAblehnen(start);
        if (start.status >= 400) {
          throw MoodleFehler('Die Rollenzuordnung wurde mit HTTP ${start.status} beantwortet. '
              'Der Ausgang ist unklar; mit wiederherstellung_status prüfen, nicht neu senden.');
        }
        moodle.protokoll.eintrag(Art.info, 'Wiederherstellung, Rollenzuordnung bestätigt: ${startDiagnose(start)}');
        if (rollenzuordnung(start) != null) {
          throw MoodleFehler('Moodle fragt die Rollenzuordnung erneut ab. Nichts weiter gesendet; '
              'mit wiederherstellung_status prüfen, nicht neu senden.');
        }
      }
      // HTTP 200 und ein Controller im Zustand 700 belegen keinen angenommenen Start.
      final doc = html_parser.parse(start.text);
      if (doc.querySelector('.alert-danger, .notifyproblem, .errorbox') != null ||
          restoreFormulare(start).any((f) => wertIn(f.felder, 'substage') != null)) {
        final diagnose = startDiagnose(start);
        await vorgaenge.aktualisieren(vg, text: 'Phase: Restore-Assistent blockiert. $diagnose');
        throw MoodleFehler('Unklar: Der Restore-Assistent meldet einen Fehler oder wartet auf weitere Angaben. '
            '$diagnose. Der Start ist unklar; nichts erneut senden.');
      }
    } catch (e) {
      // A 403, from Moodle or the protection service, ran nothing.
      final abgelehnt = switch (e) {
        FormularAbgelehnt() => 'Moodle hat den Start abgelehnt (HTTP 403).',
        SchutzPruefung(sperre: true) => 'Der Schutzdienst vor Moodle hat den Start abgewiesen.',
        _ => null,
      };
      if (abgelehnt == null) {
        await whUebergang(vorgaenge, vg, WiederherstellungStand.unklar,
            text: '${vg.text} Der Start ist nicht bestätigt; nicht neu senden.');
        rethrow;
      }
      final text = platzhalter
          ? '$abgelehnt Der Platzhalterkurs „$neuerKursName" ist schon angelegt; in Moodle prüfen und bei '
              'Bedarf löschen. Nichts wiederhergestellt.'
          : '$abgelehnt Nicht gestartet; im Kurs ist nichts geändert.';
      await whUebergang(vorgaenge, vg, WiederherstellungStand.fehlgeschlagen, text: text);
      throw FormularAbgelehnt(text);
    }
    final ergebnis = await whWarten(moodle, vorgaenge, vg,
        restoreid: restoreid,
        kontext: kontext,
        kurs: kurs,
        vorherCmids: vorherCmids,
        vorherAbschnitte: vorherAbschnitte,
        wiederherstellungAktivitaeten: wiederherstellungAktivitaeten,
        quizQuellen: quizQuellen,
        herkunftEigen: herkunftEigen,
        sichtbarGesetzt: sichtbarGesetzt);
    return ergebnis;
  } catch (e) {
    // Die Meldungen von MoodleFehler formuliert die App selbst (Feldnamen, angebotene Wege),
    // nie mit Inhalten aus Moodle; sie gehen im normalen Ablauf ohnehin an die KI. Scheitert der
    // Lauf erst nach der Antwortfrist, zeigt nur der Vorgang den Grund -- sonst bliebe allein
    // der Typ (E11 gilt für andere Fehler, deren Text Inhalte tragen kann).
    final grund = e is MoodleFehler ? 'Grund: ${e.meldung}' : 'Fehlerart: ${e.runtimeType}.';
    if (vorUpload) {
      await whUebergang(vorgaenge, vg, WiederherstellungStand.fehlgeschlagen,
          text: platzhalter
              ? 'Der Platzhalterkurs ist möglicherweise angelegt; in Moodle prüfen. Nichts weiter gestartet '
                  '(nativer Abbruch der Angaben: UNGEMESSEN).'
              : '${vg.text} $grund Vor dem Start abgebrochen; im Kurs ist nichts geändert.');
    } else if (vg.wiederherstellung != WiederherstellungStand.fertig &&
        vg.wiederherstellung != WiederherstellungStand.fehlgeschlagen) {
      await whUebergang(vorgaenge, vg, WiederherstellungStand.unklar,
          text: '${vg.text} $grund Der Lauf konnte nicht abschließend geprüft werden. '
              'Mit wiederherstellung_status und der Nummer erneut prüfen; nichts erneut senden.');
    }
    rethrow;
  }
}

/// Das Formular „Wiederherstellen Rollenzuordnungen" des Assistenten: eines mit
/// `substage` und mindestens einem Feld `mapping<Rollen-ID>`, dessen Werte alle
/// belegt sind (die Vorgabe von Moodle). Sonst null.
({String aktion, Felder felder})? rollenzuordnung(Antwort r) {
  for (final form in html_parser.parse(r.text).querySelectorAll('form')) {
    final felder = formularFelder(form);
    final zuordnungen = felder.where((e) => e.key.startsWith('mapping')).toList();
    if (wertIn(felder, 'substage') == null || zuordnungen.isEmpty || zuordnungen.any((e) => e.value.isEmpty)) continue;
    final action = form.attributes['action'];
    return (aktion: action == null ? r.pfad.split('?').first : aktionsPfad(r, action), felder: felder);
  }
  return null;
}
