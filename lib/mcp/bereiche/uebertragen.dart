// Das Werkzeug für die Übertragung in einem Auftrag (`uebertragen`). Die
// Fachlogik steht in moodle/uebertragen.dart; hier nur Beschreibung,
// Parameter und das Lesen der Argumente.
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/sicherung.dart';
import '../../moodle/sicherung_regeln.dart' show laufText;
import '../../moodle/wiederherstellung_regeln.dart';
import '../../moodle/uebertragen.dart';
import '../../uebertragung_lauf.dart';
import '../werkzeug_bereich.dart';

Map<String, dynamic> _karte(Object? x) => (x as Map).cast<String, dynamic>();

/// Meldet `uebertragen` an. [protokollPfad] ist der Ort des Übertragungsprotokolls,
/// [sicherungMerken] und [kopienErfassen] sind die Haken des Debug-Testbetriebs.
void uebertragenRegistrieren(
  WerkzeugBereich bereich,
  Vorgaenge vorgaenge, {
  required String Function() protokollPfad,
  required Future<void> Function(Vorgang sicherung, Map<String, dynamic> args)
  sicherungMerken,
  required Future<void> Function(String? vorgang) kopienErfassen,
}) {
  final WerkzeugBereich(
    :server,
    :aufrufe,
    :moodle,
    :freigaben,
    :antwortfrist,
    :antwortTimer,
    :arbeitsordner,
  ) = bereich;

  aufrufe.registrieren(
    server,
    'uebertragen',
    codeAusnahme: true,
    titel: 'Unterrichtseinheit übertragen',
    beschreibung:
        'Überträgt eine Auswahl in einem Auftrag auf mehrere Zielkurse DIESER Instanz. Ohne datei: '
        'zuerst aus dem Quellkurs (kurs, name_des_kurses, aktivitaeten, abschnitte, ganzer_kurs wie sichern_auswahl) '
        'sichern, dann die Datei je Ziel wiederherstellen. Mit datei: nur die vorhandene .mbz wiederherstellen. '
        'Jedes Ziel hat seinen Weg (weg, Pflicht; fehlt er, fragt das Werkzeug nach, es wird nichts geraten) und '
        'ein eigenes Ergebnis: fertig, fehlgeschlagen, unklar oder abgelehnt. Ziele auf einer anderen Instanz gibt '
        'es hier nicht: dafür auf der Quellinstanz sichern_auswahl und auf der Zielinstanz wiederherstellen_datei '
        '(zwei Aufrufe). Vor dem ersten Schreiben zeigt die App eine Zusammenfassung; jeder Schritt fragt danach '
        'noch einmal. Ist dieselbe Datei (oder ohne datei dieselbe Auswahl aus demselben Quellkurs) für ein Ziel '
        'schon übertragen worden, kommt eine Rückfrage statt eines erneuten Imports; eine andere Auswahl aus '
        'demselben Quellkurs ist zulässig. Eine bewusste Wiederholung der bisherigen Datei geht über '
        'wiederherstellen_datei mit wiederholung_von; für einen neuen Stand derselben Auswahl erst mit '
        'sichern_auswahl neu sichern und mit wiederherstellen_datei einspielen. Eine Einfüge-Wiederherstellung kann Dubletten '
        'erzeugen. Ohne datei werden Lernlandkarten vorab erfasst und nach dem Kopieren je Zielkurs auf die belegten Kopien '
        'neu verknüpft; offene Zuordnungen werden einzeln gemeldet, nichts zusätzlich kopiert. Mit datei keine automatische '
        'Neuverknüpfung. sichtbarkeit ist Pflicht und hat keine Vorgabe: Fehlt sie, fragt das Werkzeug zurück, bevor es '
        'Moodle anfasst; die Lehrkraft entscheidet (eine Kursseite CLAUDE.md kann einen Vorschlag machen, den der Plan nennt). Mit wie_quelle bleiben '
        'Sichtbarkeit und Voraussetzungen wie in der Quelle, mit verborgen werden die neuen Aktivitäten danach verborgen. '
        'Die Wahl gilt für alle Ziele und steht in der Freigabe. Sichtbarkeit und Voraussetzungen der Quelle werden nicht '
        'gegengeprüft. Löschende Ziele (ersetzen) fragen auf jeder Stufe der Bestätigungen, zuerst in einer Zusammenfassung, '
        'dann je Ziel mit der Liste jeder Aktivität, die verschwindet, und einer ausdrücklichen Bestätigung; Einschreibungen, '
        'Rollen und Gruppen bleiben erhalten (sonst bricht das Ziel vor dem Löschen ab). '
        'Kartenstände bleiben je Ziel getrennt im Übertragungsprotokoll (uebertragungen.json). '
        'Die normale Antwortfrist beträgt hier vier Minuten, bei den Einzelschritten eine Minute; das ist kein '
        'Fehler und kein Abbruch. Im Hintergrund läuft die Arbeit weiter. Mit dem genannten Statuswerkzeug und '
        'derselben Nummer in Abständen bis zu 30 Minuten weiterfragen; den Auftrag nicht erneut senden.',
    zerstoerend: true,
    parameter: {
      'sichtbarkeit': JsonSchema.string(
        enumValues: [
          for (final s in WiederherstellungsSichtbarkeit.values) s.wert,
        ],
        description:
            'Pflicht, keine Vorgabe; die Lehrkraft wählt, für alle Ziele. wie_quelle: Sichtbarkeit und '
            'Voraussetzungen erhalten (sofort für Lernende sichtbar möglich); verborgen: neue Aktivitäten danach '
            'verbergen. Quellsichtbarkeit und Voraussetzungen werden nicht gegengeprüft.',
      ),
      'ziele': JsonSchema.array(
        items: JsonSchema.object(
          properties: {
            'kurs': kursSchema,
            'name': nameSchema,
            'weg': JsonSchema.string(
              enumValues: [
                for (final z in Zielweg.values)
                  if (z.brauchtKurs) z.nennung,
              ],
              description: 'Zielweg dieses Ziels. Pflicht; ohne Angabe wird nichts geraten.',
            ),
            'loeschend': JsonSchema.boolean(
              description:
                  'Pflicht und nur true bei aktueller_kurs_ersetzen und anderer_kurs_ersetzen: '
                  'vorhandene Inhalte dieses Zielkurses werden gelöscht. Sonst weglassen.',
            ),
          },
          required: const ['kurs', 'name'],
        ),
        description: 'Die Zielkurse in dieser Instanz, je {kurs, name, weg}.',
      ),
      'datei': JsonSchema.string(
        description: 'Optional: eine vorhandene .mbz im Sicherungsordner, relativ. Ohne Angabe wird zuerst gesichert.',
      ),
      'kurs': JsonSchema.integer(
        description: 'Quellkurs (Kurs-ID), nur ohne datei.',
      ),
      'name_des_kurses': JsonSchema.string(
        description: 'Der Name des Quellkurses, wie er jetzt in Moodle steht. Nur ohne datei.',
      ),
      'aktivitaeten': JsonSchema.array(
        items: JsonSchema.object(
          properties: {'cmid': cmidSchema, 'name': nameSchema},
          required: ['cmid', 'name'],
        ),
        description:
            'Nur ohne datei: die Aktivitäten, wie bei sichern_auswahl.',
      ),
      'abschnitte': JsonSchema.array(
        items: JsonSchema.object(
          properties: {
            'id': JsonSchema.integer(
              description: 'Abschnitts-ID aus kurs_uebersicht',
            ),
            'name': JsonSchema.string(
              description: 'Der Titel des Abschnitts, wie er jetzt dasteht',
            ),
          },
          required: ['id', 'name'],
        ),
        description: 'Nur ohne datei: die Abschnitte, wie bei sichern_auswahl.',
      ),
      'ganzer_kurs': JsonSchema.boolean(
        description: 'Nur ohne datei: wie bei sichern_auswahl.',
      ),
      'ziel_ordner': JsonSchema.string(
        description: 'Nur ohne datei: Unterordner im Sicherungsordner, wie bei sichern_auswahl.',
      ),
    },
    // sichtbarkeit: wie bei wiederherstellen_datei nicht in pflicht, damit die Rückfrage ankommt.
    pflicht: ['ziele'],
    ausfuehren: (a) async {
      final sichtbarkeit = WiederherstellungsSichtbarkeit.aus(
        a['sichtbarkeit'] as String?,
      );
      final ziele = <ZielAngabe>[];
      for (final x in (a['ziele'] as List?) ?? const []) {
        final m = _karte(x);
        ziele.add(
          ZielAngabe(
            kurs: zahl(m, 'kurs'),
            name: text(m, 'name'),
            weg: m['weg'] as String?,
            loeschend: m['loeschend'] == true,
          ),
        );
      }
      final angegeben = a['datei'] as String?;
      final quellkurs = angegeben == null ? zahlOder(a, 'kurs') : null;
      if (angegeben == null &&
          (quellkurs == null || a['name_des_kurses'] == null)) {
        return 'Ohne datei braucht es kurs (Quellkurs) und name_des_kurses. Nichts geschehen.';
      }
      final nameDesKurses = a['name_des_kurses'];
      final aktivitaeten = [
        if (quellkurs != null)
          for (final x in (a['aktivitaeten'] as List?) ?? const [])
            (cmid: zahl(_karte(x), 'cmid'), name: text(_karte(x), 'name')),
      ];
      final abschnitte = [
        if (quellkurs != null)
          for (final x in (a['abschnitte'] as List?) ?? const [])
            (id: zahl(_karte(x), 'id'), name: text(_karte(x), 'name')),
      ];
      String? nummer;
      var werkzeug = 'sicherung_status';
      return mitZeitlimit(
        uebertragen(
          moodle,
          freigaben,
          vorgaenge,
          profil: () => bereich.profil,
          arbeitsordner: arbeitsordner,
          protokollPfad: protokollPfad(),
          sichtbarkeit: sichtbarkeit,
          ziele: ziele,
          angegeben: angegeben,
          quellkurs: quellkurs,
          nameDesKurses: nameDesKurses is String ? nameDesKurses : null,
          aktivitaeten: aktivitaeten,
          abschnitte: abschnitte,
          ganzerKurs: a['ganzer_kurs'] == true,
          zielOrdner: a['ziel_ordner'] as String?,
          sicherungMerken: (v) => sicherungMerken(v, a),
          kopienErfassen: kopienErfassen,
          beiVorgang: (w, id) {
            werkzeug = w;
            nummer = id;
          },
        ),
        antwortfrist * 4,
        () => nummer == null
            ? 'Die Übertragung wartet noch vor dem nächsten Start, etwa auf eine Freigabe. '
                  'Für diesen Schritt gibt es noch keine Vorgangsnummer. Den Auftrag nicht erneut senden.'
            : laufText('Die Übertragung', nummer, werkzeug),
        timer: antwortTimer,
      );
    },
  );
}
