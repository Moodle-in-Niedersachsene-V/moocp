import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/sicherung.dart';
import '../../moodle/sicherung_loeschen.dart';
import '../../moodle/sicherung_regeln.dart';
import '../../moodle/wiederherstellung.dart';
import '../../moodle/wiederherstellung_regeln.dart';
import '../../moodle/wiederherstellung_reparatur.dart';
import '../werkzeug_bereich.dart';

/// Meldet die Werkzeuge zum Sichern, Wiederherstellen und Reparieren an.
void sicherungWiederherstellungRegistrieren(
  WerkzeugBereich bereich,
  Vorgaenge vorgaenge, {
  required Future<String> Function(
    Future<String> lauf,
    Vorgaenge vorgaenge,
    String? Function() nummer,
  ) nachTestkopie,
  required Future<String> Function(
    Future<String> lauf,
    Vorgaenge vorgaenge,
    String? Function() nummer,
    Map<String, dynamic> args,
  ) nachTestsicherung,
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

  // ---- Sicherung einer Aktivität (E29, moodle/sicherung.dart)
  aufrufe.registrieren(
    server,
    'sichern_aktivitaet',
    titel: 'Aktivität sichern',
    beschreibung:
        'Sichert eine Aktivität als Datei (.mbz) in den Sicherungsordner der App, außerhalb des '
        'Arbeitsordners. Die App wählt in Moodle „ohne Nutzerdaten“ und prüft die heruntergeladene Datei danach auf '
        'Nutzerdaten (Fund: Datei gelöscht, Fehler); verified: true heißt, dass die Prüfung nichts fand, die Antwort '
        'nennt, was sie nicht prüft. Nummer und Name müssen zusammenpassen. Vor dem Start fragt die App '
        'nach einer Freigabe, die Kurs, Namen und Datei zeigt. Dauert die Sicherung länger als eine Minute, '
        'ist nur die normale Antwortfrist erreicht, kein Fehler und kein Abbruch. Sie läuft im Hintergrund weiter: '
        'sicherung_status mit derselben Nummer in Abständen bis zu 30 Minuten weiterfragen, den Auftrag nicht erneut senden.',
    parameter: {
      'kurs': kursSchema,
      'cmid': cmidSchema,
      'name': nameSchema,
      'ziel_ordner': JsonSchema.string(
        description:
            'Optional: Unterordner im Sicherungsordner, nur einfache Ordnernamen (kein „..", '
            'kein Laufwerk).',
      ),
    },
    pflicht: ['kurs', 'cmid', 'name'],
    ausfuehren: (a) {
      String? vid;
      return mitZeitlimit(
        aktivitaetSichern(
          moodle,
          freigaben,
          vorgaenge,
          kurs: zahl(a, 'kurs'),
          cmid: zahl(a, 'cmid'),
          name: text(a, 'name'),
          zielOrdner: a['ziel_ordner'] as String?,
          beiVorgang: (id) => vid = id,
        ),
        antwortfrist,
        () => laufText('Die Sicherung', vid, 'sicherung_status'),
        timer: antwortTimer,
      );
    },
  );

  aufrufe.registrieren(
    server,
    'sicherung_status',
    titel: 'Sicherung prüfen',
    beschreibung:
        'Zeigt den Stand einer Sicherung (anstehend, laufend, fertig, fehlgeschlagen, unklar) und '
        'fragt laufende bei Moodle nach. Ohne Nummer: die letzten Sicherungen. Nur lesen, außer wenn eine '
        'Sicherung noch bei Moodle läuft. Nur Vorgänge dieses Profils; ungebundene Altvorgänge '
        'werden nicht bei Moodle fortgesetzt. Die tatsächliche Moodle-Adresse einschließlich Installationspfad '
        'muss mit der gespeicherten Instanzbindung übereinstimmen. Nach der normalen Antwortfrist von einer Minute '
        'mit derselben Nummer in Abständen bis zu 30 Minuten weiterfragen; läuft weiter ist kein Fehler und kein Abbruch. '
        'Echte Fehler und Stillstandshinweise weitergeben, den Sicherungsauftrag nicht erneut senden.',
    parameter: {
      'id': JsonSchema.string(
        description: 'Nummer der Sicherung, wie sichern_aktivitaet sie nennt',
      ),
    },
    nurLesen: true,
    ausfuehren: (a) => mitZeitlimit(
      sicherungStatus(moodle, vorgaenge, id: a['id'] as String?),
      antwortfrist,
      () => laufText('Die Sicherung', a['id'] as String?, 'sicherung_status'),
      timer: antwortTimer,
    ),
  );

  aufrufe.registrieren(
    server,
    'sicherung_loeschen',
    titel: 'Sicherungsdatei in Moodle löschen',
    beschreibung:
        'Löscht die eine Datei, die eine Sicherung der App (sichern_aktivitaet, sichern_auswahl) im '
        'persönlichen Sicherungsbereich in Moodle zurückgelassen hat, nach Freigabe in der App. Die Kopie im '
        'Sicherungsordner der App bleibt. Nummer und Dateiname in Moodle (wie die Antwort der Sicherung ihn nennt) '
        'müssen zusammenpassen und die Datei muss genau einmal in Moodle stehen. Moodle schreibt beim Speichern '
        'den ganzen Bereich neu; die App vergleicht ihn vor dem Speichern noch einmal mit dem freigegebenen Stand '
        'und liest danach zurück: verified: true heißt, dass genau diese Datei fehlt und alle übrigen noch unter ihrem Namen '
        'da sind (Inhalte werden nicht verglichen). Eine Datei, die in den letzten Sekunden von anderer Stelle dazukommt, kann verloren gehen; '
        'das nennt die Freigabe. Während einer Sicherung oder Wiederherstellung in der App wird nichts gelöscht.',
    parameter: {
      'id': JsonSchema.string(description: 'Nummer der Sicherung, wie sichern_aktivitaet sie nennt'),
      'name': JsonSchema.string(
        description: 'Dateiname der Sicherung in Moodle, nicht der im Sicherungsordner (steht als „Name der Datei in Moodle“ in der Antwort der Sicherung und in sicherung_status)',
      ),
    },
    pflicht: ['id', 'name'],
    zerstoerend: true,
    ausfuehren: (a) => sicherungLoeschen(moodle, freigaben, vorgaenge, id: text(a, 'id'), name: text(a, 'name')),
  );

  // ---- Wiederherstellen einer Sicherungsdatei in einen bestehenden Kurs (E29, moodle/wiederherstellung.dart)
  // MCP kennzeichnet das ganze Werkzeug, nicht den gewählten Zielweg: Ersetzen kann löschen.
  aufrufe.registrieren(
    server,
    'wiederherstellen_datei',
    codeAusnahme: true,
    zerstoerend: true,
    titel: 'Datei in Kurs wiederherstellen',
    beschreibung:
        'Stellt eine Sicherungsdatei (.mbz) aus dem Sicherungsordner wieder her. Der Zielweg steht im '
        'Parameter weg: neuer_kurs (neuer Kurs, braucht neuer_kurs_name und kurzname, optional kategorie_id), '
        'aktueller_kurs_verschmelzen und anderer_kurs_verschmelzen (Inhalte kommen dazu, nichts wird gelöscht; '
        'brauchen kurs und name), aktueller_kurs_ersetzen und anderer_kurs_ersetzen (löschen vorhandene Inhalte '
        'des Kurses; brauchen kurs, name und loeschend: true). weg ist Pflicht; fehlt er oder ist er unklar, wird '
        'nicht geraten: die Antwort nennt die Optionen. Die Datei wird vor dem Hochladen '
        'geprüft (gepacktes Tar, keine Nutzerdaten, keine Pfade nach außen, kein Code am abgeschotteten Rahmen vorbei, höchstens 200 MB). '
        'Eine Datei, die die App nicht selbst gesichert hat oder die sich seitdem geändert hat, fragt auf jeder Stufe der '
        'Bestätigungen und braucht ein ausdrückliches Abhaken. Der Kursname muss '
        'zu der Nummer passen. Vor dem Start fragt die App nach einer Freigabe, die Kurs, Datei, Modus und die '
        'neuen Aktivitäten zeigt; bei löschenden Wegen steht dort, dass vorhandene Inhalte gelöscht werden. '
        'sichtbarkeit ist Pflicht und hat keine Vorgabe: Fehlt sie, fragt das Werkzeug zurück, bevor es Moodle anfasst; '
        'die Lehrkraft entscheidet (eine Kursseite CLAUDE.md kann einen Vorschlag machen, den der Plan nennt). Mit wie_quelle bleiben Sichtbarkeit und '
        'Voraussetzungen wie in der Quelle (Inhalte können sofort für Lernende sichtbar sein); sie werden nicht gegengeprüft, '
        'verified umfasst die übrigen Prüfungen. Mit verborgen verbirgt die App die neuen Aktivitäten danach '
        '(kurzzeitig können sie sichtbar sein). Verborgen ist kein Schutz. Die Freigabe nennt die Wahl. '
        'Die Wege aktueller_kurs_ersetzen und anderer_kurs_ersetzen fragen auf jeder Stufe der Bestätigungen: Die Freigabe '
        'listet jede Aktivität, die gelöscht wird, mit Link, hebt Aktivitäten mit möglichen Daten von Lernenden und nicht '
        'unterstützte Aktivitäten hervor und verlangt eine ausdrückliche Bestätigung. Einschreibungen, Rollen und Gruppen '
        'behält die App (Moodle-Einstellungen); bietet Moodle sie nicht an, bricht sie vor dem Löschen ab. Nach dem Lauf '
        'liest sie zurück, ob die gelisteten Aktivitäten weg sind; ob Einschreibungen und Gruppen blieben, prüft sie nicht. '
        'Ein nach dem Start ausgetauschtes Quellarchiv oder fehlender Inhalts-Hash bleibt bei der Anhangprüfung eine Prüflücke. '
        'Nach einer Minute ist nur die normale Antwortfrist erreicht, kein Fehler und kein Abbruch. Die Arbeit läuft '
        'im Hintergrund weiter: wiederherstellung_status mit derselben Nummer in Abständen bis zu 30 Minuten weiterfragen. '
        'Nach dem Start wird nie neu gesendet. Dieselbe Datei für denselben Zielweg wird nicht ein zweites Mal '
        'gestartet, solange dafür ein Vorgang offen oder fertig ist (ein zweiter Lauf legt Dubletten an; auch nach dem Zeitlimit oder einem Neustart); ein vor dem Start abgebrochener oder belegt fehlgeschlagener Vorgang sperrt nicht. Meldet Moodle einen Fehler, entscheidet die App nicht aus dem Fehlerfeld, sondern liest den Zielkurs zurück: Ist alles Prüfbare vollständig und gleich, gilt der Vorgang als verifiziert (Prüflücken bleiben genannt); weicht der Zielkurs ab, nennt die Antwort das Fehlende und die Optionen (bewusste Wiederholung mit wiederholung_von oder das Fehlende einzeln anlegen), der Vorgang bleibt gesperrt; ist das Prozessende nicht belegt, bleibt er gesperrt und die Antwort enthält einen Nachfragetext an die Verwaltung. Fehlgeschlagen gilt nur, wenn der Prozess beendet ist und im Zielkurs nachweislich nichts Neues steht. Die App wiederholt nie selbst. Bei einer Sperre nennt die Antwort '
        'die Nummer des Vorgangs, auch wenn das Profil umbenannt wurde. Eine bewusste Wiederholung nur mit wiederholung_von '
        'und dieser Nummer: Der aktuelle Hintergrundstand wird vor der Freigabe gelesen und mit Unsicherheiten '
        'und Dublettenrisiko angezeigt.',
    parameter: {
      'sichtbarkeit': JsonSchema.string(
        enumValues: [for (final s in WiederherstellungsSichtbarkeit.values) s.wert],
        description: 'Pflicht, keine Vorgabe; die Lehrkraft wählt. wie_quelle: Sichtbarkeit und Voraussetzungen der '
            'Sicherung erhalten (sofort für Lernende sichtbar möglich); verborgen: neue Aktivitäten danach verbergen. '
            'Sichtbarkeit und Voraussetzungen der Quelle werden nicht gegengeprüft.',
      ),
      'datei': JsonSchema.string(
        description: 'Dateiname der .mbz relativ zum Sicherungsordner, wie sichern_aktivitaet ihn nennt.',
      ),
      'wiederholung_von': JsonSchema.string(
        description:
            'Nur bei einer bewussten Wiederholung: Nummer des offenen Vorgangs, den die Antwort '
            'vorher genannt hat. Ohne Angabe wird eine Wiederholung abgewiesen.',
      ),
      'weg': JsonSchema.string(
        enumValues: [for (final z in Zielweg.values) z.nennung],
        description: 'Zielweg, Pflicht. Die Optionen stehen in enumValues.',
      ),
      'loeschend': JsonSchema.boolean(
        description:
            'Pflicht und nur true bei aktueller_kurs_ersetzen und anderer_kurs_ersetzen: '
            'vorhandene Inhalte des Zielkurses werden gelöscht.',
      ),
      'kurs': kursSchema,
      'name': nameSchema,
      'neuer_kurs_name': JsonSchema.string(
        description:
            'Nur bei neuer_kurs: vollständiger Name des neuen Kurses.',
      ),
      'kurzname': JsonSchema.string(
        description: 'Nur bei neuer_kurs: Kurzname des neuen Kurses.',
      ),
      'kategorie_id': JsonSchema.integer(
        description: 'Nur bei neuer_kurs, optional: Kategorie-Nummer. Ohne Angabe die Vorgabe des Kursformulars.',
      ),
      'sammlung': JsonSchema.integer(
        description:
            'Optional: cmid einer Zielsammlung auf dieser Zielinstanz für den Sachnummernvergleich (fragensammlungen hier aufrufen). '
            'Gleiche Nummern belegen keine eigene Quellherkunft; diese bleibt eine Prüflücke.',
      ),
    },
    // sichtbarkeit steht bewusst nicht in pflicht: Das Schema würde ein Fehlen schon im Protokoll
    // abweisen (-32602, ohne Rückfrage), und die KI läse darin nur „Wert vergessen" und setzte einen.
    // Hier kommt statt dessen die Rückfrage an die Lehrkraft (WiederherstellungsSichtbarkeit.aus).
    pflicht: ['datei', 'weg'],
    ausfuehren: (a) {
      String? vid;
      return mitZeitlimit(
        nachTestkopie(wiederherstellen(
          moodle,
          freigaben,
          vorgaenge,
          datei: text(a, 'datei'),
          weg: a['weg'] as String?,
          loeschend: a['loeschend'] == true,
          kurs: zahlOder(a, 'kurs'),
          name: a['name'] as String?,
          neuerKursName: a['neuer_kurs_name'] as String?,
          kurzname: a['kurzname'] as String?,
          kategorieId: zahlOder(a, 'kategorie_id'),
          sammlung: zahlOder(a, 'sammlung'),
          wiederholungVon: a['wiederholung_von'] as String?,
          sichtbarkeit: WiederherstellungsSichtbarkeit.aus(a['sichtbarkeit'] as String?),
          instanz: bereich.profil.name,
          profilKennung: bereich.profil.kennung,
          beiVorgang: (id) => vid = id,
        ), vorgaenge, () => vid),
        antwortfrist,
        () => laufText(
          'Die Wiederherstellung',
          vid,
          'wiederherstellung_status',
        ),
        timer: antwortTimer,
      );
    },
  );

  aufrufe.registrieren(
    server,
    'wiederherstellung_status',
    titel: 'Wiederherstellung prüfen',
    beschreibung:
        'Zeigt den Stand einer Wiederherstellung (anstehend, hochgeladen, laufend, fertig, '
        'fehlgeschlagen, unklar). Während einer aktiven Operation zeigt es die gespeicherte Phase, Zeitpunkt und '
        'Fortschritt einschließlich Stillstand; sonst fragt es offene Vorgänge bei Moodle nach. Startet nie neu. Ein Vorgang, der nie bei '
        'Moodle begonnen hat, wird als fehlgeschlagen vermerkt. Nur Vorgänge dieses Profils; ungebundene Altvorgänge '
        'werden nicht bei Moodle fortgesetzt. Die tatsächliche Moodle-Adresse einschließlich Installationspfad '
        'muss mit der gespeicherten Instanzbindung übereinstimmen. Nach der normalen Antwortfrist von einer Minute '
        'mit derselben Nummer in Abständen bis zu 30 Minuten weiterfragen; läuft weiter ist kein Fehler und kein Abbruch. '
        'Echte Fehler und Stillstandshinweise weitergeben, den Wiederherstellungsauftrag nicht erneut senden.',
    parameter: {
      'id': JsonSchema.string(
        description: 'Nummer der Wiederherstellung, wie wiederherstellen_datei sie nennt',
      ),
    },
    pflicht: ['id'],
    ausfuehren: (a) => mitZeitlimit(
      nachTestkopie(wiederherstellungStatus(moodle, vorgaenge, id: text(a, 'id')), vorgaenge, () => text(a, 'id')),
      antwortfrist,
      () => laufText(
        'Die Wiederherstellung',
        text(a, 'id'),
        'wiederherstellung_status',
      ),
      timer: antwortTimer,
    ),
  );

  aufrufe.registrieren(
    server,
    'anhaenge_reparieren',
    titel: 'Anhänge nach Wiederherstellung reparieren',
    beschreibung:
        'Ergänzt oder ersetzt fehlende und abweichende Bilder und Anhänge einer wiederhergestellten '
        'Aktivität. wiederherstellung_status prüft nur und nennt, was fehlt oder abweicht; dieses Werkzeug '
        'repariert, nur auf ausdrücklichen Auftrag und nach Freigabe. Ablauf: erst die Aktivität mit '
        'aktivitaet_lesen in einen Ordner lesen, dann dieses Werkzeug aufrufen. Fehlende oder abweichende '
        'Dateien des Reparaturplans holt die App selbst aus der Sicherungsdatei des Vorgangs in diesen Ordner '
        '(im Text eingebundene Dateien nach dateien/<name>, Dateien im Dateimanager nach '
        'bereiche/<feld>/<pfad>/<name>, geprüft mit SHA-1); nur wenn eine Datei dort fehlt oder nicht der Quelle '
        'entspricht, bricht das Werkzeug ab und nennt, was fehlt. Es vergleicht die Quellaufnahme der '
        'Wiederherstellung (Inhalt, SHA-1) mit dem Ziel, rührt nur eindeutig zuordenbare Ziele an (fremde, '
        'mehrdeutige, unbekannte Ziele und leere Verzeichnisse bleiben als Prüflücke stehen), zeigt der '
        'Lehrkraft je Datei Name, Ort und Aktion, prüft nach der Freigabe Moodle und Ordner erneut und schreibt '
        'nur, wenn nichts abweicht. Es ändert keinen Text, keine Einstellung und löscht nichts. Danach '
        'Rückleseprobe (verified: nur wenn jede reparierte Datei im Ziel den Inhalt der Quelle hat). Nummer '
        'und Name der Aktivität müssen zusammenpassen.',
    parameter: {
      'kurs': kursSchema,
      'cmid': cmidSchema,
      'name': nameSchema,
      'ordner': JsonSchema.string(
        description:
            'Der gelesene Ordner der Aktivität im Arbeitsordner (aktivitaet_lesen), absolut oder relativ dazu, '
            'etwa cm-815. Fehlende oder abweichende Dateien des Plans legt die App selbst aus der Sicherung hinein.',
      ),
      'vorgang': JsonSchema.string(
        description:
            'Optional: Nummer der Wiederherstellung, deren Quellaufnahme gilt (wiederherstellung_status). '
            'Ohne Angabe: der eine abgeschlossene Vorgang des Kurses, der diese Aktivität enthält.',
      ),
    },
    pflicht: ['kurs', 'cmid', 'name', 'ordner'],
    zerstoerend: true,
    ausfuehren: (a) => anhaengeReparieren(
      moodle,
      freigaben,
      vorgaenge,
      kurs: zahl(a, 'kurs'),
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      ordner: text(a, 'ordner'),
      arbeitsordner: arbeitsordner,
      vorgang: a['vorgang'] as String?,
    ),
  );

  aufrufe.registrieren(
    server,
    'sichern_auswahl',
    titel: 'Auswahl sichern',
    beschreibung:
        'Sichert mehrere Aktivitäten, Abschnitte oder den ganzen Kurs als eine Datei (.mbz) in den '
        'Sicherungsordner der App; die App wählt „ohne Nutzerdaten“ und prüft die heruntergeladene Datei danach '
        '(wie bei sichern_aktivitaet). Ohne aktivitaeten und abschnitte, mit ganzer_kurs=true: '
        'der ganze Kurs. Mit Angaben und ganzer_kurs=true: der Kurs, eingeschränkt auf die Angaben. Ein gewählter '
        'Unterabschnitt kommt samt Inhalt mit. Namen und Nummern müssen zusammenpassen. Vor dem Start fragt die App nach einer Freigabe, die alles Gewählte, '
        'die Nutzerdaten, die fehlen, und die Datei zeigt. Nach einer Minute ist nur die normale Antwortfrist erreicht, '
        'kein Fehler und kein Abbruch. Die Arbeit läuft im Hintergrund weiter: sicherung_status mit derselben Nummer '
        'in Abständen bis zu 30 Minuten weiterfragen, den Auftrag nicht erneut senden.',
    parameter: {
      'kurs': kursSchema,
      'name_des_kurses': JsonSchema.string(
        description:
            'Der Kursname, wie er jetzt in Moodle steht (aus kurs_uebersicht). Passt er nicht, '
            'bricht das Werkzeug ab, bevor etwas geschieht.',
      ),
      'aktivitaeten': JsonSchema.array(
        items: JsonSchema.object(
          properties: {'cmid': cmidSchema, 'name': nameSchema},
          required: ['cmid', 'name'],
        ),
        description: 'Die Aktivitäten, die gesichert werden, mit cmid und Name aus kurs_uebersicht.',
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
        description: 'Die Abschnitte, die gesichert werden; ihre Aktivitäten kommen mit, auch die in ihren '
            'Unterabschnitten.',
      ),
      'ganzer_kurs': JsonSchema.boolean(
        description:
            'true: der Kurs (ohne Angaben: alles; mit Angaben: eingeschränkt auf sie). '
            'false: nur die genannten Teile.',
      ),
      'ziel_ordner': JsonSchema.string(
        description:
            'Optional: Unterordner im Sicherungsordner, nur einfache Ordnernamen (kein „..", '
            'kein Laufwerk).',
      ),
    },
    pflicht: ['kurs', 'name_des_kurses'],
    ausfuehren: (a) {
      List<Map<String, dynamic>> liste(String n) => [
        for (final x in (a[n] as List?) ?? const [])
          (x as Map).cast<String, dynamic>(),
      ];
      String? vid;
      return mitZeitlimit(
        nachTestsicherung(auswahlSichern(
          moodle,
          freigaben,
          vorgaenge,
          kurs: zahl(a, 'kurs'),
          name: text(a, 'name_des_kurses'),
          aktivitaeten: [
            for (final x in liste('aktivitaeten'))
              (cmid: zahl(x, 'cmid'), name: text(x, 'name')),
          ],
          abschnitte: [
            for (final x in liste('abschnitte'))
              (id: zahl(x, 'id'), name: text(x, 'name')),
          ],
          ganzerKurs: a['ganzer_kurs'] == true,
          zielOrdner: a['ziel_ordner'] as String?,
          beiVorgang: (id) => vid = id,
        ), vorgaenge, () => vid, a),
        antwortfrist,
        () => laufText('Die Sicherung', vid, 'sicherung_status'),
        timer: antwortTimer,
      );
    },
  );
}
