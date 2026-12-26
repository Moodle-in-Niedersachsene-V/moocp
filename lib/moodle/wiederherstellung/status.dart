import '../wiederherstellung.dart';
import '../wiederherstellung_fragen.dart';
import '../formular_transport.dart';
import '../kurs.dart';
import '../moodle_zugang.dart';
import '../sicherung.dart';
import '../sicherung_regeln.dart';
import '../wiederherstellung_regeln.dart';

/// Was nach einem gemeldeten Fehler über den Prozess bekannt ist.
typedef FehlerBeleg = ({String art, bool beendet, double? fortschritt});

/// The course neuer_kurs created: the only own course with the chosen short name that was not there
/// before the start; otherwise null.
Future<int?> whNeuerKurs(MoodleZugang moodle, Vorgang vg) async {
  final kurzname = vg.kurzname?.trim(), vorher = vg.vorherKurse?.toSet();
  if (kurzname == null || vorher == null) return null;
  final treffer = [
    for (final k in await meineKurse(moodle))
      if (k.kurzname == kurzname && !vorher.contains(k.id)) k.id
  ];
  return treffer.length == 1 ? treffer.single : null;
}

/// Number, category and visibility of the new course, as its settings form shows them.
Future<String> whNeuerKursAngaben(MoodleZugang moodle, int kurs) async {
  String? kategorie, sichtbar;
  try {
    final f = await formularHolen(moodle, '/course/edit.php?id=$kurs');
    kategorie = wertIn(f.felder, 'category');
    sichtbar = wertIn(f.felder, 'visible');
  } on MoodleFehler {
    // Reported as not checked below.
  }
  return 'Neuer Kurs: Kursnummer $kurs, Kategorie ${kategorie ?? 'nicht geprüft'}, '
      '${switch (sichtbar) { '1' => 'Kurs sichtbar', '0' => 'Kurs verborgen', _ => 'Sichtbarkeit des Kurses nicht geprüft' }}.';
}

/// Zahl und Namen der neuen Aktivitäten gegen das Archiv: was fehlt, was zusätzlich ist.
String whZahlAbweichung(List<ArchivAktivitaet> erwartet, List<KursAktivitaet> neue) {
  final frei = [for (final a in neue) '${a.modul} „${a.name}"'];
  final fehlend = <String>[];
  for (final a in erwartet) {
    if (!frei.remove('${a.modul} „${a.titel}"')) fehlend.add('${a.modul} „${a.titel}"');
  }
  return 'Erwartet ${erwartet.length} neue Aktivitäten, im Kurs ${neue.length}. '
      '${fehlend.isEmpty ? '' : 'Fehlt: ${fehlend.join(', ')}. '}'
      '${frei.isEmpty ? '' : 'Zusätzlich oder anders benannt: ${frei.join(', ')}. '}'.trimRight();
}

/// Ausgang c: Der Prozess ist nach dem gemeldeten Fehler nicht als beendet belegt. Der Vorgang
/// bleibt gesperrt (unklar); die Antwort enthält den Nachfragetext an die Verwaltung.
Future<String> whFehlerHaengt(Vorgaenge vorgaenge, Vorgang vg, FehlerBeleg fehler,
    {required int? kurs, required String befund}) async {
  final nachfrage = verwaltungsNachfrage(
    nummer: vg.id,
    start: vg.begonnen,
    letzteBeobachtung: jetzt(),
    zielkurs: kurs,
    fehlerart: fehler.art,
    fortschritt: fehler.fortschritt,
  );
  await whUebergang(vorgaenge, vg, WiederherstellungStand.unklar,
      text: 'Moodle meldete einen Fehler (${fehler.art}); der Prozess ist nicht als beendet belegt. '
          'Nachfrage an die Verwaltung nötig, nichts wiederholen.');
  return 'Moodle meldet einen Fehler (Art: ${fehler.art}), aber der Prozess ist nicht als beendet belegt '
      '(Nummer ${vg.id}). $befund Der Vorgang bleibt gesperrt; die App wiederholt nichts und startet nichts neu. '
      'Nachfragetext an die Verwaltung (die Lehrkraft gibt ihn weiter, die App betritt den Adminbereich nie): '
      '„$nachfrage“ Danach mit wiederherstellung_status erneut prüfen.';
}

/// Nach einem von Moodle gemeldeten Fehler: Der Zielkurs wird frisch gelesen und mit dem Archiv
/// verglichen (Gegenlesen). Ohne Kursnummer (neuer Kurs) ist das nicht möglich.
Future<String> whNachFehler(
  MoodleZugang moodle,
  Vorgaenge vorgaenge,
  Vorgang vg, {
  required FehlerBeleg beleg,
  required int kontext,
  required int? kurs,
  required List<int> vorherCmids,
  List<int>? vorherAbschnitte,
  required List<ArchivAktivitaet> erwartet,
  Map<String, List<QuizFrage>>? quizQuellen,
  bool herkunftEigen = false,
}) async {
  // „Wird geprüft": gesperrt (unklar), bis das Ergebnis feststeht.
  await whUebergang(vorgaenge, vg, WiederherstellungStand.unklar,
      text: 'Moodle meldete einen Fehler (${beleg.art}); der Zielkurs wird geprüft.');
  if (kurs == null) {
    return whFehlerHaengt(vorgaenge, vg, beleg,
        kurs: null,
        befund: 'Die Kursnummer des neuen Kurses ist nicht bekannt; der Zielkurs konnte nicht gelesen werden.'
            '${vg.sichtbarkeit == WiederherstellungsSichtbarkeit.verborgen ? ' Die Aktivitäten wurden NICHT verborgen.' : ''}');
  }
  return whGegenlesen(moodle, vorgaenge, vg,
      kurs: kurs, vorherCmids: vorherCmids, vorherAbschnitte: vorherAbschnitte, erwartet: erwartet, quizQuellen: quizQuellen,
      herkunftEigen: herkunftEigen, fehler: beleg);
}

/// Der Stand eines Wiederherstellungsvorgangs. Fragt nur ab, startet nie neu.
Future<String> wiederherstellungStatus(MoodleZugang moodle, Vorgaenge vorgaenge, {required String id}) async {
  final v = await vorgaenge.finde(id);
  if (v == null || v.wiederherstellung == null) {
    throw MoodleFehler('Keine Wiederherstellung mit der Nummer $id.');
  }
  if (whLaufendeWiederherstellungen.contains(v.id)) {
    final fortschritt = v.fortschritt == null ? 'unbekannt' : '${(v.fortschritt! * 100).round()} %';
    final seit = v.fortschrittSeit ?? v.aktualisiert;
    final stillstand = istStillstand(jetzt(), seit)
        ? stillstandText(nummer: v.id, werkzeug: 'wiederherstellung_status', fortschritt: v.fortschritt,
            seit: jetzt().difference(seit),
            ursachen: 'Moodle wartet im Assistenten oder auf eine Ad-hoc-Aufgabe; die Administration kann den Auftrag prüfen.')
        : 'Die Wiederherstellung läuft weiter (Nummer ${v.id}).';
    return '$stillstand ${v.text} Letzter gespeicherter Stand: ${v.aktualisiert.toIso8601String()}, '
        'Fortschritt $fortschritt. Eine Operation ist noch aktiv; dieser Aufruf fragt Moodle nicht zusätzlich ab. '
        'Mit wiederherstellung_status erneut prüfen; den Auftrag nicht erneut senden.';
  }
  final stand = v.wiederherstellung!;
  if (stand == WiederherstellungStand.anstehend || stand == WiederherstellungStand.hochgeladen) {
    // Ohne laufende Sitzung nie begonnen: im Kurs ist nichts geändert.
    await whUebergang(vorgaenge, v, WiederherstellungStand.fehlgeschlagen,
        text: 'Unterbrochen, bevor die Wiederherstellung startete; im Kurs ist nichts geändert.');
    return 'fehlgeschlagen (Nummer ${v.id}): Unterbrochen, bevor sie startete. Im Kurs ist nichts geändert.';
  }
  if ((stand == WiederherstellungStand.laufend || stand == WiederherstellungStand.unklar) && v.backupid != null) {
    whLaufendeWiederherstellungen.add(v.id);
    try {
      final kontext = v.kontext;
      if (kontext == null) throw MoodleFehler('Der Vorgang ${v.id} hat keinen Kontext. Nichts geändert.');
      // Kurs 0 steht für einen neuen Kurs, dessen Nummer nicht bekannt ist.
      return await whWarten(moodle, vorgaenge, v,
          restoreid: v.backupid!,
          kontext: kontext,
          kurs: v.kurs == 0 ? null : v.kurs,
          vorherCmids: v.vorherCmids ?? const [],
          vorherAbschnitte: v.vorherAbschnitte,
          wiederherstellungAktivitaeten: v.wiederherstellungAktivitaeten ?? const [],
          quizQuellen: v.quizQuellen,
          herkunftEigen: v.herkunftEigen);
    } finally {
      whLaufendeWiederherstellungen.remove(v.id);
    }
  }
  return 'Stand (Nummer ${v.id}): ${stand.text}. ${v.text}';
}
