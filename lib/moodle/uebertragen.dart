// Übertragung in einem Auftrag (Werkzeug `uebertragen`): dieser Instanz
// sichern, dann je Ziel wiederherstellen. Die Entscheidungen stehen in
// uebertragung_lauf.dart; hier nur die Verdrahtung mit Moodle und Freigabe.
import 'dart:convert';

import '../freigabe.dart';
import '../profil.dart';
import '../uebertragung_lauf.dart';
import '../uebertragung_zusammenfassung.dart';
import 'codeausnahme.dart';
import 'formular_lesen.dart';
import 'kurs.dart';
import 'lernlandkarte.dart';
import 'lernlandkarte_verteilen.dart';
import 'moodle_zugang.dart';
import 'sicherung.dart';
import 'sicherung_regeln.dart';
import 'wiederherstellung.dart';
import 'wiederherstellung_regeln.dart';
import 'schreibdatensatz.dart';
import 'formular_transport.dart';

String? _cmidnummer(Formular form) {
  final wert = wertIn(form.felder, 'cmidnumber')?.trim();
  return wert == null || wert.isEmpty ? null : wert;
}

/// Übertragung in einem Auftrag. Die Entscheidungen stehen in
/// uebertragung_lauf.dart; hier nur die Verdrahtung mit Moodle und Freigabe.
/// Reihenfolge: prüfen, Wiederholungsschutz, eine Freigabe mit der
/// Zusammenfassung, sichern (nur ohne datei), dann je Ziel wiederherstellen.
///
/// [angegeben] ist die vorhandene Sicherungsdatei (`datei`); ohne sie gehören
/// [quellkurs] und [nameDesKurses] dazu. [profil] wird bei jedem Zugriff neu
/// gelesen: Die Oberfläche tauscht das Profil auch während eines Laufs aus,
/// `bindungPasst` merkt das. [sicherungMerken] und [kopienErfassen] sind die
/// Haken des Debug-Testbetriebs.
Future<String> uebertragen(
  MoodleZugang moodle,
  Freigaben freigaben,
  Vorgaenge vorgaenge, {
  required Profil Function() profil,
  required String arbeitsordner,
  required String protokollPfad,
  required WiederherstellungsSichtbarkeit sichtbarkeit,
  required List<ZielAngabe> ziele,
  String? angegeben,
  int? quellkurs,
  String? nameDesKurses,
  List<({int cmid, String name})> aktivitaeten = const [],
  List<({int id, String name})> abschnitte = const [],
  bool ganzerKurs = false,
  String? zielOrdner,
  required Future<void> Function(Vorgang sicherung) sicherungMerken,
  required Future<void> Function(String? vorgang) kopienErfassen,
  required void Function(String werkzeug, String? id) beiVorgang,
}) async {
  final auftragsProfil = profil().kennung;
  final auftragsInstanz = moodle.basis;
  bool bindungPasst() =>
      profil().kennung == auftragsProfil &&
      moodle.anmeldungBesteht &&
      moodle.basis == auftragsInstanz;
  String kursname() {
    final t = nameDesKurses;
    if (t == null || t.trim().isEmpty) {
      throw MoodleFehler('name_des_kurses fehlt.');
    }
    return t.trim();
  }

  final auswahl = quellkurs == null
      ? null
      : auswahlSchluessel(
          aktivitaeten: [for (final x in aktivitaeten) x.cmid],
          abschnitte: [for (final x in abschnitte) x.id],
          ganzerKurs: ganzerKurs,
        );

  final planung = pruefeZiele(ziele, quellkurs: quellkurs);
  if (planung case PlanungRueckfrage(:final text)) return text;
  final geprueft = (planung as PlanungOk).ziele;

  final protokoll = await Uebertragungsprotokoll.laden(protokollPfad);
  final rueckfragen = <String>[];
  final bisherige = await vorgaenge.alleFuerDoppelstart();
  for (final z in geprueft) {
    final r = wiederholungsRueckfrage(
      protokoll.eintraege,
      profil: profil().kennung,
      kurs: z.kurs,
      datei: angegeben,
      quellkurs: quellkurs,
      auswahl: auswahl,
      vorgangsnummern: [
        for (final v in bisherige)
          if (v.kurs == z.kurs &&
              v.wiederherstellung != null &&
              v.wiederherstellung != WiederherstellungStand.fehlgeschlagen)
            v.id,
      ],
    );
    if (r != null) rueckfragen.add('Kurs ${z.kurs} („${z.name}"): $r');
  }
  if (rueckfragen.isNotEmpty) return rueckfragen.join('\n\n');

  // Lernlandkarten und Verweisziele erfassen, bevor etwas kopiert wird.
  // Nur lesend; ohne Quellkurs (mit datei) gibt es nichts zu erfassen.
  Future<List<KartenQuelle>> quelleErfassen() async => quellkurs == null
      ? const <KartenQuelle>[]
      : await kartenErfassen(
          moodle,
          arbeitsordner: arbeitsordner,
          kurs: quellkurs,
          aktivitaeten: [for (final x in aktivitaeten) x.cmid],
          abschnitte: [for (final x in abschnitte) x.id],
          ganzerKurs: ganzerKurs,
        );
  final karten = await quelleErfassen();
  Future<String?> quellAbweichung() async {
    if (!bindungPasst()) return 'Profil oder Instanz wurde gewechselt.';
    final frisch = await quelleErfassen();
    if (jsonEncode([
          for (final k in karten) [k.cmid, k.name, k.stand],
        ]) !=
        jsonEncode([
          for (final k in frisch) [k.cmid, k.name, k.stand],
        ])) {
      return 'Aktivitätsauswahl oder Kartendaten weichen ab.';
    }
    if (jsonEncode([for (final k in karten) k.formularstand]) !=
        jsonEncode([for (final k in frisch) k.formularstand])) {
      return 'Formularinhalt, Einstellungen oder Bilddateien der Lernlandkarte weichen ab.';
    }
    return null;
  }

  // Ohne Karten gibt es nichts zu vergleichen; so bleibt die Prüfung an beiden Stellen gleich.
  Future<String?> quellAbweichungWennKarten() async =>
      karten.isEmpty ? null : await quellAbweichung();

  final kartenZeilen = [
    for (final k in karten) ...[
      'Lernlandkarte „${k.name}" (cmid ${k.cmid}): ${k.orte.length} verknüpfte '
          '${k.orte.length == 1 ? 'Ort' : 'Orte'}. Nach dem Kopieren verknüpft die App sie in jedem Zielkurs '
          'neu auf die dort kopierten Aktivitäten (je Karte eine weitere Freigabe); '
          'ihre Sichtbarkeit folgt der gewählten Wiederherstellung.',
      for (final o in k.orte)
        if (!o.mitkopiert)
          '  Ort ${o.ort} zeigt auf „${o.zielName ?? 'cmid ${o.quellZiel}'}", das nicht mitkopiert wird: bleibt ungelöst, '
              'es wird nichts zusätzlich kopiert.',
    ],
  ];

  // Die Zusammenfassung vor dem ersten Schreibschritt (uebertragungsZusammenfassung).
  final zielZeilen = [
    for (final z in geprueft) '„${z.name}" (Kurs ${z.kurs}): ${z.weg.nennung}',
  ];
  final List<String> punkte;
  if (quellkurs != null) {
    final anzahlAkt = aktivitaeten.length;
    final anzahlAbs = abschnitte.length;
    punkte = uebertragungsZusammenfassung(
      Plan(
        quelle: Endpunkt(profil(), quellkurs),
        ziele: [for (final z in geprueft) Endpunkt(profil(), z.kurs)],
      ),
      kursnamen: {
        Endpunkt(profil(), quellkurs): kursname(),
        for (final z in geprueft) Endpunkt(profil(), z.kurs): z.name,
      },
      inhalt: anzahlAkt == 0 && anzahlAbs == 0
          ? 'ganzer Kurs'
          : '$anzahlAkt Aktivitäten, $anzahlAbs Abschnitte',
      wiederherstellung: geprueft
          .map((z) => '„${z.name}": ${z.weg.nennung}')
          .join('; '),
    ).split('\n');
  } else {
    punkte = [
      'Profil: ${profil().name}',
      'Quelle: Sicherungsdatei $angegeben (vorhanden, wird nicht neu gesichert)',
      'Zielkurse (${geprueft.length}):',
      for (final z in zielZeilen) '  - $z',
    ];
  }
  // Löschende Ziele: Die Freigabe kommt auf jeder Stufe (E20: Ersetzen fragt auf jeder Stufe), schon vor dem
  // Sichern. Die Liste jeder Aktivität, die verschwindet, und die ausdrückliche Bestätigung zeigt
  // dann je Ziel die Freigabe in wiederherstellen (sie liest den Kurs erst dort frisch).
  final loeschende = [
    for (final z in geprueft)
      if (z.weg.loescht) z,
  ];
  final ja = await freigaben.anfragen(
    FreigabeAnfrage(
      testziel: Testziel(kurse: [for (final z in geprueft) z.kurs]),
      titel:
          'Übertragung in ${geprueft.length} ${geprueft.length == 1 ? 'Kurs' : 'Kurse'} starten?',
      punkte: [
        if (loeschende.isNotEmpty)
          'ACHTUNG, löscht: In ${loeschende.map((z) => '„${z.name}" (Kurs ${z.kurs})').join(', ')} '
              'werden vor dem Einspielen alle vorhandenen Inhalte gelöscht, auch Abgaben, Beiträge und '
              'Bewertungen der Lernenden. Vor jedem dieser Ziele kommt eine eigene Freigabe mit der Liste '
              'jeder Aktivität, die verschwindet. Einschreibungen, Rollen und Gruppen bleiben erhalten: '
              'Die App setzt dafür Moodle-Einstellungen und bricht sonst vor dem Löschen ab.',
        ...punkte,
        sichtbarkeit.freigabe,
        ...kartenZeilen,
        'Je Ziel ein eigener Vorgang, nacheinander. Ein Fehler stoppt die anderen Ziele nicht; eine Ablehnung schon.',
        'Eine Einfüge-Wiederherstellung kann Inhalte doppelt anlegen. Ein Aktualisieren ist nicht zugesagt.',
      ],
      vergleich: const [],
      knopf: 'Übertragen',
      ohneEntscheidung: 'wird nichts übertragen',
      ab: loeschende.isEmpty ? Bestaetigungen.mittel : Bestaetigungen.keine,
    ),
  );
  if (!ja) {
    return 'Nicht übertragen: in der App abgelehnt oder nicht innerhalb von '
        '${freigaben.frist.inMinutes} Minuten freigegeben. Nichts geändert.';
  }

  final vorSicherung = await quellAbweichungWennKarten();
  if (vorSicherung != null) {
    return 'Die Quellauswahl wurde seit dem Erfassen geändert. $vorSicherung Nichts übertragen; neu lesen und planen.';
  }

  // Ohne datei zuerst auf dieser Instanz sichern. Die Datei gilt nur, wenn der Vorgang fertig ist.
  final String datei;
  String? sicherungNummer;
  // What the own backup says about itself, such as awards it could not remove.
  var sicherungHinweis = '';
  if (angegeben != null) {
    datei = angegeben;
  } else {
    String? sicherungVid;
    beiVorgang('sicherung_status', null);
    final sicherungText = await auswahlSichern(
      moodle,
      freigaben,
      vorgaenge,
      kurs: quellkurs!,
      name: kursname(),
      aktivitaeten: aktivitaeten,
      abschnitte: abschnitte,
      ganzerKurs: ganzerKurs,
      zielOrdner: zielOrdner,
      beiVorgang: (id) {
        sicherungVid = id;
        beiVorgang('sicherung_status', id);
      },
    );
    final id = sicherungVid;
    if (id == null) return sicherungText;
    final sv = await vorgaenge.finde(id);
    if (sv == null || sv.stand != SicherungStand.fertig || sv.datei.isEmpty) {
      return 'Die Sicherung ist nicht fertig (Nummer $id). Nichts übertragen.\n$sicherungText';
    }
    datei = sv.datei;
    sicherungNummer = id;
    if (sv.text.isNotEmpty) sicherungHinweis = '${sv.text}\n';
    await sicherungMerken(sv);
  }

  final nachSicherung = await quellAbweichungWennKarten();
  if (nachSicherung != null) {
    return 'Die Quellauswahl wurde seit dem Erfassen geändert. $nachSicherung Die Sicherung wurde erstellt, '
        'aber nichts übertragen; neu lesen und planen.\n$sicherungHinweis';
  }
  var archivHatKarten = false;

  // Ein Ziel: eigener Vorgang, Stand aus dem Vorgang. Ohne Vorgangsnummer hat die
  // App abgelehnt (wiederherstellen legt den Vorgang erst nach der Freigabe an).
  Future<ZielErgebnis> lauf(PlanZiel z) async {
    if (!bindungPasst()) {
      throw MoodleFehler(
        'Profil oder Instanz der Übertragung wurde gewechselt. Nichts weiter gestartet.',
      );
    }
    beiVorgang('wiederherstellung_status', null);
    String? vid;
    String text = '';
    try {
      text = await wiederherstellen(
        moodle,
        freigaben,
        vorgaenge,
        datei: datei,
        instanz: profil().name,
        profilKennung: profil().kennung,
        weg: z.weg.nennung,
        kurs: z.kurs,
        name: z.name,
        loeschend: z.weg.loescht,
        sichtbarkeit: sichtbarkeit,
        beiVorgang: (id) {
          vid = id;
          beiVorgang('wiederherstellung_status', id);
        },
      );
    } on CodeGesperrt catch (e) {
      // Die Code-Schranke hat vor dem Vorgang abgebrochen: eine Ablehnung, nichts begonnen.
      if (vid == null) return ZielErgebnis(ZielStand.abgelehnt, text: e.meldung);
      text = e.meldung;
    } on MoodleFehler catch (e) {
      if (vid == null) {
        return ZielErgebnis(ZielStand.fehlgeschlagen, text: e.meldung);
      }
      text = e.meldung;
    } catch (_) {
      // Eine fremde Ausnahme nach dem Anlegen des Vorgangs darf die Nummer nicht
      // verschlucken: Ohne sie lässt sich der Stand nicht mit wiederherstellung_status
      // klären. Die Meldung kann Namen enthalten (E11) und bleibt draußen.
      final nummer = vid;
      if (nummer == null) rethrow;
      return ZielErgebnis(
        ZielStand.unklar,
        vorgang: nummer,
        text:
            'Unerwarteter Fehler. Den Kurs in Moodle prüfen und den Stand mit '
            'wiederherstellung_status klären, bevor es erneut versucht wird.',
      );
    }
    final id = vid;
    if (id == null) return ZielErgebnis(ZielStand.abgelehnt, text: text);
    final v = await vorgaenge.finde(id);
    archivHatKarten |=
        v?.wiederherstellungAktivitaeten?.any(
          (x) => x.modul == 'learningmap',
        ) ??
        false;
    return ZielErgebnis(
      zielStandAus(v?.wiederherstellung),
      vorgang: id,
      text: text,
    );
  }

  // Nach dem Kopieren eines Ziels: seine Karten auf die dort belegten Kopien verknüpfen.
  Future<KartenErgebnis?> kartenLauf(PlanZiel z, ZielErgebnis restore) async {
    final id = restore.vorgang;
    final v = id == null ? null : await vorgaenge.finde(id);
    if (v == null ||
        v.kurs != z.kurs ||
        v.wiederherstellungAktivitaeten == null ||
        v.vorherCmids == null) {
      return const KartenErgebnis(
        KartenStand.offen,
        'Der Kopiervorgang dieses Ziels ist nicht belegt (Nummer, Kurs oder Archivliste fehlen). Die Karten bleiben unverknüpft.',
      );
    }
    void pruefeKartenBindung() {
      if (!bindungPasst()) {
        throw MoodleFehler(
          'Profil oder Instanz der Übertragung wurde gewechselt. Nichts weiter verknüpft.',
        );
      }
      vorgaenge.pruefeBindung(v);
    }

    pruefeKartenBindung();
    final jetzt = await kursLesen(moodle, z.kurs);
    final vorher = v.vorherCmids!.toSet();
    final quellenTitel = {
      for (final k in karten) 'learningmap\u0000${k.name}',
      for (final k in karten)
        for (final o in k.orte)
          if (o.mitkopiert && o.zielModul != null && o.zielName != null)
            '${o.zielModul}\u0000${o.zielName}',
    };
    final kandidaten = [
      for (final x in jetzt.nachCmid.values)
        if (!vorher.contains(x.cmid) &&
            quellenTitel.contains('${x.modul}\u0000${x.name}'))
          x,
    ];
    final belege = <int, KartenBeleg>{};
    Future<void> belegLesen(KursAktivitaet kandidat) async {
      try {
        final form = await formularHolen(
          moodle,
          Formularziel.aktivitaet(kandidat.cmid).adresse,
        );
        final lesung = await formularLesen(
          moodle,
          Formularziel.aktivitaet(kandidat.cmid),
          arbeitsordner,
        );
        belege[kandidat.cmid] = KartenBeleg(
          idnummer: _cmidnummer(form),
          formularstand: formularInhaltsstand(lesung),
          formularstandWithoutCompletion: formularInhaltsstand(
            lesung,
            ignoreCompletionRules: true,
          ),
          formularstandWithoutCompletionAndGradePass: formularInhaltsstand(
            lesung,
            ignoreCompletionRules: true,
            ignoreGradePass: true,
          ),
          completionActive: lesung.completionActive,
          kartendaten: kandidat.modul == 'learningmap'
              ? lernlandkarteLesen(form.form)
              : null,
        );
      } on MoodleFehler {
        belege[kandidat.cmid] = const KartenBeleg(
          idnummer: null,
          formularstand: null,
        );
      }
    }

    for (final kandidat in kandidaten) {
      await belegLesen(kandidat);
    }
    // Ein Aktivität kann während der Formularlesungen parallel auftauchen.
    // Neue passende Kandidaten gehören zur Mehrdeutigkeitsprüfung dazu.
    pruefeKartenBindung();
    final frisch = await kursLesen(moodle, z.kurs);
    final frischeKandidaten = [
      for (final x in frisch.nachCmid.values)
        if (!vorher.contains(x.cmid) &&
            quellenTitel.contains('${x.modul}\u0000${x.name}'))
          x,
    ];
    for (final kandidat in frischeKandidaten) {
      if (!belege.containsKey(kandidat.cmid)) await belegLesen(kandidat);
    }
    final zuordnungen = kartenZuordnen(
      karten,
      vorher: vorher,
      aktuell: [
        for (final x in frisch.nachCmid.values)
          (cmid: x.cmid, modul: x.modul, titel: x.name),
      ],
      belege: belege,
    );
    final ergebnisse = <KartenErgebnis>[];
    for (var i = 0; i < zuordnungen.length; i++) {
      final zu = zuordnungen[i];
      final ergebnis = await kartenVerknuepfen(
        moodle,
        freigaben,
        arbeitsordner: arbeitsordner,
        kurs: z.kurs,
        zuordnung: zu,
        sichtbarkeit: sichtbarkeit,
        pruefeBindung: pruefeKartenBindung,
      );
      ergebnisse.add(ergebnis);
      if (ergebnis.freigabeAbgelehnt) {
        for (final nichtBegonnen in zuordnungen.skip(i + 1)) {
          ergebnisse.add(
            KartenErgebnis(
              KartenStand.offen,
              'Lernlandkarte „${nichtBegonnen.quelle.name}“ nicht begonnen: '
              'Die Freigabe der vorherigen Karte wurde abgelehnt.',
            ),
          );
        }
        break;
      }
    }
    final stand = ergebnisse.any((e) => e.stand == KartenStand.unklar)
        ? KartenStand.unklar
        : ergebnisse.any((e) => e.stand == KartenStand.offen)
        ? KartenStand.offen
        : KartenStand.verknuepft;
    return KartenErgebnis(
      stand,
      ergebnisse.map((e) => e.text).join(' '),
      freigabeAbgelehnt: ergebnisse.any((e) => e.freigabeAbgelehnt),
    );
  }

  final berichte = await uebertragungAusfuehren(
    geprueft,
    datei: datei,
    profil: profil().kennung,
    quellkurs: quellkurs,
    auswahl: auswahl,
    protokoll: protokoll,
    lauf: lauf,
    kartenLauf: karten.isEmpty ? null : kartenLauf,
  );
  for (final bericht in berichte) {
    await kopienErfassen(bericht.vorgang);
  }
  var kopf = sicherungNummer == null
      ? ''
      : 'Quelle gesichert: Nummer $sicherungNummer, Datei $datei.\n$sicherungHinweis';
  if (angegeben != null && archivHatKarten) {
    kopf +=
        'Hinweis: Das Archiv enthält Lernlandkarten. Mit datei werden sie nicht neu verknüpft '
        '(der Quellkurs ist nicht erfasst). Sichtbarkeit und Verweise in jedem Ziel prüfen. '
        'Für die Verteilung samt Karte ohne datei übertragen (kurs, aktivitaeten, abschnitte).\n';
  }
  return '$kopf${uebertragungsBericht(berichte)}';
}
