// Die Wiederherstellung einer Sicherungsdatei (.mbz) in einen Kurs, über alle fünf
// Zielwege des Assistenten. Die Regeln ohne Netz stehen in
// wiederherstellung_regeln.dart.
//
// Ablauf:
//   Datei und Archiv prüfen (vor jedem Hochladen) -> Zielweg und Angaben prüfen
//   (Rückfrage statt Raten, Löschen nur mit loeschend) -> Kurs und Name prüfen bzw.
//   Kategorie für neuer_kurs, bei löschenden Wegen die Aktivitäten des Zielkurses frisch
//   lesen -> Freigabe in der App (löschende Wege: auf jeder Stufe, mit der Liste jeder
//   Aktivität, die verschwindet, und einer Bestätigung zum Abhaken) -> bei löschenden Wegen
//   den Kurs noch einmal lesen und mit der freigegebenen Liste vergleichen -> Vorgang anlegen
//   -> Datei in den Entwurfsbereich -> Formular „Wiederherstellen" -> Schritte 2, Ziel, 4
//   (bei löschenden Wegen: Rollen, Einschreibungen und Gruppen behalten), 8 und 16 ->
//   Hintergrundauftrag abfragen (Kennung: restoreid) -> auf Wunsch neue Aktivitäten
//   verbergen -> Kurs zurücklesen (bei löschenden Wegen: ist das Alte weg?).
//
// Nach dem Schritt 16 gilt: Bricht die Verbindung ab oder läuft die Sitzung ab, steht
// der Vorgang auf „unklar". Er wird nie neu gestartet; wiederherstellung_status fragt
// nur den Stand ab. Vor Schritt 16 hat Moodle im Zielkurs nichts gelöscht oder
// geändert. Ausnahme: Bei neuer_kurs legt Moodle beim Ziel bereits einen
// Platzhalterkurs an (siehe ADR/Plan „Bereits die Zielauswahl kann schreiben").
//
// Der Vorgang steht in vorgaenge.json unter wiederherstellung_status. UNGEMESSEN steht
// im Code (Suche nach UNGEMESSEN).

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;


import '../codewarnung.dart';
import '../freigabe.dart';
import 'codeausnahme.dart';
import 'formular.dart';
import 'wiederherstellung_fragen.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'sicherung.dart';
import 'sicherung_regeln.dart';
import 'wiederherstellung_regeln.dart';
import 'formular_transport.dart';
import 'wiederherstellung/ausfuehren.dart';
import 'wiederherstellung/diagnose.dart';
export 'wiederherstellung/ausfuehren.dart';
export 'wiederherstellung/diagnose.dart';
export 'wiederherstellung/gegenlesen.dart';
import 'wiederherstellung/gegenlesen.dart';
export 'wiederherstellung/status.dart';

/// Vorgänge, die gerade laufen (Freigabe, Upload oder Abfrage) in dieser Sitzung.
final Set<String> whLaufendeWiederherstellungen = {};

/// Ob in dieser App gerade eine Wiederherstellung läuft (sicherung_loeschen wartet dann ab).
bool get wiederherstellungLaeuft => whLaufendeWiederherstellungen.isNotEmpty;

/// Fingerabdrücke, für die gerade eine Freigabe oder ein Vorgang läuft.
/// Hält den Doppelstart-Schutz auch dann, wenn der Vorgang noch nicht gespeichert ist.
final Set<String> _reserviert = {};

/// Setzt den Stand nur nach einem erlaubten Übergang.
Future<void> whUebergang(
  Vorgaenge vorgaenge,
  Vorgang vg,
  WiederherstellungStand nach, {
  String? text,
  String? laufzeit,
  String? backupid,
  int? kontext,
  bool? verified,
  List<int>? vorherCmids,
  List<int>? vorherAbschnitte,
  List<ArchivAktivitaet>? wiederherstellungAktivitaeten,
}) async {
  final von = vg.wiederherstellung ?? WiederherstellungStand.anstehend;
  if (!erlaubterUebergang(von, nach)) {
    throw StateError('Unerlaubter Übergang der Wiederherstellung (${von.text} nach ${nach.text}).');
  }
  // Sicherungsstand bleibt unverändert; die Wiederherstellung führt ihren eigenen.
  await vorgaenge.aktualisieren(vg,
      wiederherstellung: nach,
      text: text,
      wiederherstellungDatei: laufzeit,
      backupid: backupid,
      kontext: kontext,
      verified: verified,
      vorherCmids: vorherCmids,
      vorherAbschnitte: vorherAbschnitte,
      wiederherstellungAktivitaeten: wiederherstellungAktivitaeten);
}

/// Stellt eine Sicherungsdatei aus dem Sicherungsordner wieder her. [datei] liegt
/// relativ zum Sicherungsordner. [weg] ist einer der fünf Zielwege (Zielweg) und
/// Pflicht; fehlt er, kommt eine Rückfrage statt eines Standardwegs. [instanz] ist
/// der Anzeigename des Profils, nur für die Freigabe; [profilKennung] bindet den
/// Auftrag an die stabile Zielidentität. Löschende Wege brauchen [loeschend].
Future<String> wiederherstellen(
  MoodleZugang moodle,
  Freigaben freigaben,
  Vorgaenge vorgaenge, {
  required String datei,
  required String instanz,
  String? profilKennung,
  required String? weg,
  int? kurs,
  String? name,
  bool loeschend = false,
  String? neuerKursName,
  String? kurzname,
  int? kategorieId,
  int? sammlung,
  void Function(String vorgangId)? beiVorgang,
  String? wiederholungVon,
  required WiederherstellungsSichtbarkeit sichtbarkeit,
}) async {
  // 1. Datei: nur ein .mbz innerhalb des Sicherungsordners, nicht zu groß.
  final fehler = pfadFehler(datei);
  if (fehler != null || !datei.toLowerCase().endsWith('.mbz')) {
    throw MoodleFehler('datei muss ein .mbz-Name relativ zum Sicherungsordner sein (kein „..", kein absoluter Pfad).');
  }
  // Verknüpfungen werden aufgelöst, bevor geprüft wird, ob die Datei im Sicherungsordner
  // liegt: eine Verknüpfung dorthin, die nach außen zeigt, gehört nicht dazu.
  final quelle = await sicherungsDatei(vorgaenge.ordner, datei);
  if (quelle == null) {
    throw MoodleFehler('Die Datei $datei liegt nicht im Sicherungsordner (auch nicht über eine Verknüpfung). '
        'Nichts geändert.');
  }
  if (await quelle.length() > archivGrenzeStandard) {
    throw MoodleFehler('Die Datei ist größer als die erlaubten ${archivGrenzeStandard ~/ (1024 * 1024)} MB.');
  }

  // 2. Archiv prüfen, bevor es Moodle erreicht.
  final bytes = await quelle.readAsBytes();
  final pruefsumme = sha256.convert(bytes).toString();
  // Code am Rahmen vorbei lehnt die Prüfung hier nicht selbst ab: Er geht an die Codeausnahme (E43).
  // Ohne sie bricht codeSchranke mit dem Grund des Archivs ab; mit ihr fragt sie die Lehrkraft (Befunde nur
  // mit Pfad und Art, `sicherung: true`). Beides, bevor etwas gelesen oder geschrieben wird.
  final befund = await archivPruefen(bytes, codeAblehnen: false);
  if (!befund.ok) throw MoodleFehler('Archiv abgelehnt, nichts hochgeladen: ${befund.grund}');
  // Eine Datei, die die App nicht lesen konnte, bleibt hart abgelehnt, auch mit Codeausnahme: Was die App
  // nicht lesen konnte, kann die Lehrkraft in der Codewarnung nicht beurteilen.
  if (befund.codeBefunde.any((b) => b.regel == CodeRegel.ungeprueft)) {
    throw MoodleFehler('Archiv abgelehnt, nichts hochgeladen: ${archivCodeGrund(befund.code)}');
  }
  // Woher die Datei kommt: Eine Sicherung, die moocp selbst heruntergeladen und geprüft hat und
  // die sich seitdem nicht geändert hat, ist eigen. Alles andere kann Nutzerdaten und Inhalte
  // enthalten, die die Prüfung des Archivs nicht sieht (A1, ADR 0029 Punkt 5): Die Rückfrage
  // kommt auf jeder Stufe der Bestätigungen und braucht ein ausdrückliches Abhaken.
  final herkunftDatei = await vorgaenge.herkunft(datei, pruefsumme);
  final fremd = herkunftDatei != SicherungsHerkunft.eigen;

  // A learning package asks only for a file that is not moocp's own backup: between the teacher's own
  // courses (uebertragen) the package is already in Moodle (E22).
  final findings = [...befund.codeBefunde, if (fremd) ...befund.packageFindings];
  if (findings.isNotEmpty) {
    String reason() => 'Archiv abgelehnt, nichts hochgeladen: ${archivCodeGrund([for (final b in findings) b.zeile])}';
    await codeSchranke(
      findings,
      (_) => reason(),
      sicherung: true,
      // Die Zustimmung gilt für dieses Archiv: Beim Übertragen liest jedes Ziel es neu von der Platte.
      bindung: pruefsumme,
    );
  }

  // 3. Zielweg und Angaben, bevor Moodle gelesen wird. Keine Rückfrage wird geraten.
  final wahl = zielwegPruefen(
    weg: weg,
    loeschend: loeschend,
    kurs: kurs,
    neuerKursName: neuerKursName,
    kurzname: kurzname,
  );
  if (wahl.rueckfrage != null) throw MoodleFehler(wahl.rueckfrage!);
  final zielweg = wahl.weg!;

  // 4a. Der Zielweg steht fest: Der Fingerabdruck reserviert die Datei, bevor
  // die erste Moodle-Anfrage wartet. Zwei Aufrufe mit derselben Datei können so
  // nicht beide durch die Prüfung.
  final fp = fingerabdruck(bytes, instanz: profilKennung == null ? instanz : 'profil:$profilKennung', kurs: kurs ?? 0, weg: zielweg);
  return _reservieren(fp, () async {
    // 4. Zielkurs (bestehend) bzw. Kategorie (neuer Kurs) und Kontext des Hochladens.
    var kursName = '';
    var vorherCmids = <int>[];
    List<int>? vorherAbschnitte;
    var loeschListe = <LoeschAktivitaet>[];
    var vorherText = '';
    int kontext;
    int? kategorie;
    if (zielweg.brauchtKurs) {
      final k = kurs!;
      kursName = await kursnameFrisch(moodle, k) ?? '';
      if ((name ?? '').trim().isEmpty) throw MoodleFehler('Der Kursname (name) fehlt. Nichts geändert.');
      nameBestaetigen(name!, kursName, 'Kurs $k');
      final vorher = await kursLesen(moodle, k);
      vorherCmids = vorher.nachCmid.keys.toList();
      vorherAbschnitte = [
        for (final a in vorher.abschnitte)
          if (!a.istUnterabschnitt) a.id,
      ];
      if (zielweg.loescht) {
        // Frisch gelesen, nur Name, Art und Nummer (A1): Das ist die Liste, die die
        // Lehrkraft in der Freigabe sieht und gegen die nachher zurückgelesen wird.
        loeschListe = [
          for (final a in vorher.nachCmid.values) (cmid: a.cmid, modul: a.modul, name: a.name),
        ];
        final liste = [for (final a in vorher.nachCmid.values) '„${a.name}" (${a.modul})'];
        vorherText = 'Vor dem Lauf im Kurs $k: ${liste.isEmpty ? 'keine Aktivitäten' : liste.join(', ')}.';
      }
      // Kontext des Kurses (Seitenangaben der Kursseite; UNGEMESSEN).
      final seite = await moodle.lesen('/course/view.php?id=$k');
      final ctx = int.tryParse(Seitenangaben.aus(seite.text).kontext ?? '');
      if (ctx == null) throw MoodleFehler('Moodle nennt den Kontext des Kurses nicht. Nichts geändert.');
      kontext = ctx;
    } else {
      kategorie = await _kategorie(moodle, kategorieId);
      kontext = await _kategorieKontext(moodle, kategorie);
    }

    // 4b. Doppelstart-Schutz: Vor der Freigabe prüfen, damit ein
    // abgewiesener Aufruf nichts fragt. Der Inhalt zählt, nicht der Dateiname.
    final bisher = await vorgaenge.alleFuerDoppelstart();
    final eintraege = doppelstartEintraege(bisher).map((e) {
      final v = bisher.firstWhere((v) => v.id == e.id);
      final teile = e.fingerabdruck?.split('|');
      final neu = fp.split('|');
      // Altvorgänge tragen nur den veränderlichen Anzeigenamen. Ihre Quelle und
      // ihr Zielweg sperren konservativ auch nach einer Profilumbenennung.
      final altPasst = v.profilKennung == null && teile?.length == 4 &&
          teile![0] == neu[0] && teile[2] == neu[2] && teile[3] == neu[3];
      return (id: e.id, fingerabdruck: altPasst ? fp : e.fingerabdruck,
          wiederholungVon: e.wiederholungVon, stand: e.stand, kurs: e.kurs);
    }).toList();
    final sperre = doppelstartSperre(
      eintraege,
      fingerabdruck: fp,
      wiederholungVon: wiederholungVon,
      kurs: kurs ?? 0,
    );
    if (sperre != null) {
      throw MoodleFehler('Dieselbe Datei für diesen Zielweg ist schon im Vorgang Nummer $sperre offen. '
          'Mit wiederherstellung_status prüfen. Eine erneute Wiederherstellung nur mit wiederholung_von=$sperre. Nichts geändert.');
    }

    String? wiederholungsBefund;
    if (wiederholungVon != null) {
      // Nur der aktuelle Kopf desselben Auftrags darf bewusst wiederholt werden.
      final kopf = doppelstartSperre(eintraege, fingerabdruck: fp, wiederholungVon: null, kurs: kurs ?? 0);
      if (kopf != wiederholungVon) {
        throw MoodleFehler('wiederholung_von muss den offenen Vorgang dieses Auftrags nennen. Nichts geändert.');
      }
      final alt = await vorgaenge.finde(kopf!);
      if (alt == null) {
        throw MoodleFehler('Der Altvorgang $kopf hat keine sichere Profilbindung oder Instanzbindung. '
            'Den Kurs in Moodle prüfen; keine Wiederholung über die App gestartet.');
      }
      wiederholungsBefund = await _wiederholungsStand(moodle, vorgaenge, alt);
    }

    // Course badges go only into a course as part of a whole-course backup.
    final courseBadges = befund.courseBadges && befund.typ == 'course';

    // 5. Freigabe in der App, vor jedem Schreiben (beim neuen Kurs vor dem Platzhalter).
    final aktivitaeten = [
      for (final a in befund.aktivitaeten) '„${a.titel}" (${a.modul})',
    ];
    final zielZeile = zielweg.brauchtKurs
        ? 'Kurs ${kurs!} „$kursName" (bestehender Kurs)'
        : 'Neuer Kurs „$neuerKursName" (Kurzname „$kurzname“) in Kategorie $kategorie. '
            'Moodle legt vor den Einstellungen einen Platzhalterkurs an; nach einem Abbruch wird er über Moodle entfernt.';
    final modusZeile = switch (zielweg) {
      Zielweg.neuerKurs => 'Modus: neuer Kurs. Nichts Bestehendes wird verändert.',
      Zielweg.aktuellerKursVerschmelzen || Zielweg.anderKursVerschmelzen =>
        'Einfügen: Die Inhalte der Sicherung kommen zu dem hinzu, was schon im Kurs steht. Nichts im Kurs '
            'wird gelöscht oder überschrieben; gleichnamige Aktivitäten stehen danach doppelt da.',
      _ => 'Modus: ${zielweg.nennung}. Im Kurs gilt: vorhandene Inhalte werden gelöscht, dann wiederhergestellt. '
          'Die Übersicht vor dem Lauf wird im Vorgang festgehalten. Nicht rückgängig zu machen.',
    };
    final loeschGruppen =
        zielweg.loescht ? loeschGruppenBauen(moodle.instanz!, loeschListe, kurs!) : const <FreigabeLinkGruppe>[];
    final herkunft = await whHerkunftZeilen(moodle, befund, sammlung);
    final ja = await freigaben.anfragen(FreigabeAnfrage(
      testziel: Testziel(kurse: [zielweg.brauchtKurs ? kurs : null], loescht: [if (zielweg.loescht) for (final a in loeschListe) a.name]),
      // Der Titel sagt, was mit dem Kurs geschieht: einfügen, ersetzen oder neu anlegen.
      titel: switch (zielweg) {
        _ when zielweg.loescht => 'Kurs „$kursName" leeren und die Sicherung einspielen?',
        Zielweg.neuerKurs => '${fremd ? 'Aus einer fremden Datei: ' : ''}Neuen Kurs „$neuerKursName" aus der Sicherung anlegen?',
        _ => '${fremd ? 'Aus einer fremden Datei: ' : ''}In Kurs „$kursName" einfügen?',
      },
      punkte: [
        if (fremd)
          herkunftDatei == SicherungsHerkunft.geaendert
              ? 'ACHTUNG: Diese Datei hat sich seit dem Sichern durch moocp geändert. Sie kann Nutzerdaten und '
                  'Inhalte enthalten, die moocp beim Schreiben sonst abweist.'
              : 'ACHTUNG: Diese Datei hat moocp nicht selbst erzeugt. Sie kann Nutzerdaten und Inhalte enthalten, '
                  'die moocp beim Schreiben sonst abweist.',
        'Profil: $instanz',
        zielZeile,
        'Datei: ${p.basename(datei)} (${befund.typ == 'course' ? 'ganzer Kurs' : 'Aktivität'}, Moodle ${befund.moodleVersion ?? '?'})',
        modusZeile,
        if (zielweg.loescht && zielweg.brauchtKurs)
          'Im Kurs „$kursName" werden vorhandene Inhalte gelöscht, bevor die Datei wieder hineinkommt. '
              '${loeschListe.isEmpty ? 'Die App sieht im Kurs keine Aktivitäten.' : 'Die Liste unten nennt jede Aktivität, die die App sieht (${loeschListe.length}); gelöscht wird der gesamte Inhalt des Kurses.'}',
        if (aktivitaeten.isNotEmpty) 'Angelegt werden: ${aktivitaeten.join(', ')}',
        if (courseBadges) 'Kursbadges der Sicherung werden mit wiederhergestellt, ausgeschaltet, soweit Moodle sie anbietet.',
        // Die Herkunftsrisiken müssen vor dem Start sichtbar sein.
        ...herkunft.zeilen,
        sichtbarkeit.freigabe,
        // Nur, was die Prüfung wirklich sieht, und was nicht (A3: „geprüft" heißt geprüft).
        archivPruefbericht(befund.ungeprueft),
        // Nur beim Ersetzen, und nur als Zusage der App, was sie einstellt: Ob Moodle die
        // Einstellungen anbietet, zeigt erst das Formular nach dem Hochladen; bietet es sie
        // nicht an, bricht die App vor dem Löschen ab (siehe whAusfuehren).
        if (zielweg.loescht)
          'Einschreibungen, Rollen, Gruppen und Gruppierungen bleiben erhalten: Die App setzt in Moodle '
              '„Aktuelle Rollen und Einschreibungen behalten" und „Aktuelle Gruppen und Gruppierungen behalten" '
              'auf Ja und bricht vor dem Löschen ab, wenn Moodle sie nicht anbietet. Ob sie danach noch da sind, '
              'prüft die App nicht (Teilnehmende werden nicht gelesen).',
        if (wiederholungVon != null)
          'Wiederholung des Vorgangs $wiederholungVon: $wiederholungsBefund '
              'Eine Wiederholung kann Dubletten erzeugen. Ungeprüfte Ergebnisse bleiben unsicher.',
      ],
      vergleich: const [],
      knopf: zielweg.loescht
          ? 'Löschen und wiederherstellen'
          : zielweg == Zielweg.neuerKurs
              ? 'Neuen Kurs anlegen'
              : 'Einfügen',
      ohneEntscheidung: 'wird nichts wiederhergestellt',
      links: loeschGruppen,
      // Ersetzen fragt auf jeder Stufe (E20), und hier ist es der ganze Kurs: Der Knopf geht erst, wenn
      // die Lehrkraft ausdrücklich bestätigt hat, die Liste geprüft zu haben.
      abhaken: [
        if (fremd)
          herkunftDatei == SicherungsHerkunft.geaendert
              ? 'Ich weiß, dass sich diese Datei seit dem Sichern durch moocp geändert hat und moocp nur Teile '
                  'davon auf Nutzerdaten prüfen kann. Ich möchte sie trotzdem wiederherstellen.'
              : 'Ich weiß, dass moocp diese Datei nicht erzeugt hat und nur Teile davon auf Nutzerdaten prüfen '
                  'kann. Ich möchte sie trotzdem wiederherstellen.',
        if (zielweg.loescht)
          'Ich habe die Liste geprüft. Alle Inhalte des Kurses „$kursName" werden gelöscht, '
              'auch Abgaben, Beiträge und Bewertungen der Lernenden.',
      ],
      // Die Rückfrage vor einer Wiederholung gilt bei jeder Stufe (E29): Sonst entschiede
      // allein der Parameter wiederholung_von, den die KI selbst setzt. Ebenso das Löschen und
      // eine Datei, die moocp nicht selbst erzeugt hat: Ob sie vertrauenswürdig ist, weiß nur
      // die Lehrkraft, und der Parameter datei kommt von der KI.
      ab: zielweg.loescht || wiederholungVon != null || fremd ? Bestaetigungen.keine : Bestaetigungen.mittel,
    ));
    if (!ja) {
      return 'Nicht wiederhergestellt: in der App abgelehnt oder nicht innerhalb von '
          '${freigaben.frist.inMinutes} Minuten freigegeben. Nichts geändert.';
    }

    if (zielweg.loescht) {
      // Die Freigabe darf bis zu 30 Minuten offen gewesen sein. Was die Lehrkraft in der Liste
      // geprüft hat, muss das sein, was jetzt gelöscht würde: Ist inzwischen etwas dazugekommen,
      // umbenannt oder entfernt, hat sie etwas anderes freigegeben (A3: Stand-Prüfung).
      final frisch = await kursLesen(moodle, kurs!);
      final abweichung = listeWeichtAb(loeschListe, [
        for (final a in frisch.nachCmid.values) (cmid: a.cmid, modul: a.modul, name: a.name),
      ]);
      if (abweichung != null) {
        throw MoodleFehler('Der Kurs hat sich seit der Freigabe geändert ($abweichung). Nichts gelöscht, nichts '
            'wiederhergestellt; neu planen und neu freigeben lassen.');
      }
    }

    final quellen = quizQuellenNachTitel(
      quizFragen: befund.quizFragen,
      quizTitel: befund.quizTitel,
      archivQuizTitel: [for (final a in befund.aktivitaeten) if (a.modul == 'quiz') a.titel],
    );
    // neuer_kurs: the own courses before the start, to tell the new one apart afterwards.
    final vorherKurse = zielweg == Zielweg.neuerKurs ? [for (final k in await meineKurse(moodle)) k.id] : null;
    // 6. Vorgang anlegen und Datei hochladen (jedes Mal neu, nie eine alte Kennung).
    final vg = await vorgaenge.neuWiederherstellung(
        kurs: kurs ?? 0, datei: datei, fingerabdruck: fp, wiederholungVon: wiederholungVon,
        profilKennung: profilKennung,
        quizQuellen: quellen,
        sichtbarkeit: sichtbarkeit,
        loeschend: zielweg.loescht,
        herkunftEigen: herkunft.eigen,
        courseBadges: courseBadges,
        kurzname: kurzname,
        vorherKurse: vorherKurse);
    whLaufendeWiederherstellungen.add(vg.id);
    // Die Nummer geht nur an den Aufrufer, damit er das Ergebnis je Ziel
    // zuordnen kann (uebertragen). Ohne Rückruf unverändert.
    beiVorgang?.call(vg.id);
    try {
      return await whAusfuehren(moodle, vorgaenge, vg,
          bytes: bytes,
          kontext: kontext,
          zielweg: zielweg,
          kurs: kurs,
          kategorie: kategorie,
          neuerKursName: neuerKursName,
          kurzname: kurzname,
          vorherCmids: vorherCmids,
          vorherAbschnitte: vorherAbschnitte,
          wiederherstellungAktivitaeten: befund.aktivitaeten,
          quizQuellen: quellen,
          herkunftEigen: herkunft.eigen,
          wholeCourse: befund.typ == 'course',
          vorherText: vorherText,
          name: p.basename(datei));
    } finally {
      whLaufendeWiederherstellungen.remove(vg.id);
    }
  });
}

/// Frischer Stand vor einer bewussten Wiederholung. Keine Rückleseprobe und kein
/// Verbergen: Die Prüfung vor der Freigabe darf selbst nichts in Moodle schreiben.
Future<String> _wiederholungsStand(MoodleZugang moodle, Vorgaenge vorgaenge, Vorgang v) async {
  vorgaenge.pruefeBindung(v);
  if (v.backupid == null || v.kontext == null) {
    return 'Gespeicherter Stand: ${v.wiederherstellung?.text}. Kein abfragbarer Hintergrundauftrag; '
        'der tatsächliche Kurszustand ist unklar. ${v.text}';
  }
  try {
    final antwort = await moodle.dienst('core_backup_get_async_backup_progress', {
      'backupids': [v.backupid!], 'contextid': v.kontext!,
    });
    final aktuell = switch (bewerteFortschritt(antwort, v.backupid!)) {
      SicherungStand.fertig => 'Moodle meldet den Hintergrundauftrag als beendet. '
          'Das bestätigt weder die Vollständigkeit noch die Fragenherkunft.',
      SicherungStand.laufend => 'Moodle meldet den Hintergrundauftrag weiterhin laufend. '
          'Beide Vorgänge können Inhalte anlegen.',
      SicherungStand.fehlgeschlagen => 'Moodle meldet einen Fehler. Bereits angelegte Inhalte sind nicht ausgeschlossen.',
      _ => 'Die aktuelle Antwort von Moodle ist unklar. Bereits angelegte Inhalte sind nicht ausgeschlossen.',
    };
    return '$aktuell Gespeicherte Prüfung: ${v.text.isEmpty ? 'noch nicht erfolgt.' : v.text} verified: ${v.verified}.';
  } on MoodleFehler {
    return 'Der aktuelle Stand konnte nicht gelesen werden (Prüflücke). '
        'Moodle kann den Vorgang bereits ausgeführt haben.';
  }
}

/// Hält [fp] für die Dauer von [lauf] belegt. Die Belegung geschieht synchron beim
/// Aufruf, ohne Warten dazwischen; ein zweiter Aufruf mit demselben Fingerabdruck
/// wird sofort abgewiesen und fragt nichts.
Future<T> _reservieren<T>(String fp, Future<T> Function() lauf) async {
  if (_reserviert.contains(fp)) {
    throw MoodleFehler('Diese Datei wird für diesen Zielweg gerade schon wiederhergestellt. Nichts geändert.');
  }
  _reserviert.add(fp);
  try {
    return await lauf();
  } finally {
    _reserviert.remove(fp);
  }
}

/// Kategorie des neuen Kurses: die Angabe, sonst die Vorgabe des Kursformulars.
/// Ohne beides eine Rückfrage.
Future<int> _kategorie(MoodleZugang moodle, int? kategorieId) async {
  if (kategorieId != null) return kategorieId;
  final f = await formularHolen(moodle, '/course/edit.php');
  final k = int.tryParse(wertIn(f.felder, 'category') ?? '');
  if (k == null) {
    throw MoodleFehler('Das Kursformular nennt keine Kategorie. Bitte kategorie_id angeben. Nichts geändert.');
  }
  return k;
}

/// Kontext der Kategorie, unter dem das Hochladen für einen neuen Kurs geschieht
/// (UNGEMESSEN: Seitenangaben der Kursverwaltung).
Future<int> _kategorieKontext(MoodleZugang moodle, int kategorie) async {
  final seite = await moodle.lesen('/course/management.php?categoryid=$kategorie');
  final ctx = int.tryParse(Seitenangaben.aus(seite.text).kontext ?? '');
  if (ctx == null) throw MoodleFehler('Moodle nennt den Kontext der Kategorie nicht (UNGEMESSEN). Nichts geändert.');
  return ctx;
}

