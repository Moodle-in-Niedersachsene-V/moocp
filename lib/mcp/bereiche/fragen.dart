// Die Werkzeuge für Fragen: Fragensammlungen und Kategorien, Fragen lesen,
// importieren, verschieben, ersetzen und löschen, Fragetyp-Notizen, STACK und
// CodeRunner.
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/frage_ersetzen.dart';
import '../../moodle/fragen.dart';
import '../../moodle/fragen_kategorie.dart';
import '../../moodle/fragen_verschieben.dart';
import '../../moodle/fragen_version.dart';
import '../../moodle/fragetyp_notizen.dart';
import '../../moodle/kurs.dart';
import '../../moodle/moodle_antwort.dart';
import '../../moodle/rundlaufprobe.dart';
import '../../moodle/sicherung.dart';
import '../../moodle/stack.dart';
import '../werkzeug_bereich.dart';

/// Meldet die Werkzeuge für Fragen, STACK und CodeRunner an. [notizen] sind
/// die Fragetyp-Notizen des Profils (E38), erst im Werkzeugaufruf geholt;
/// [nachweis] hält den Nachweis für eine Notiz nach bestandener Probe fest.
void fragenRegistrieren(
  WerkzeugBereich bereich, {
  required FragetypNotizen Function() notizen,
  required void Function(String typ, String xml, String? moodleVersion) nachweis,
  required Vorgaenge vorgaenge,
}) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben) = bereich;
  final ao = bereich.arbeitsordner;

  final sammlung = JsonSchema.integer(
    description:
        'cmid der Fragensammlung (aus fragensammlungen; in einer Adresse die Zahl hinter cmid= '
        'oder mod/qbank/view.php?id=)',
  );
  final frageId = JsonSchema.integer(
    description: 'questionid (aus fragen_lesen)',
  );
  aufrufe.registrieren(
    server,
    'fragensammlungen',
    titel: 'Fragensammlungen',
    beschreibung:
        'Listet die Fragensammlungen eines Kurses: geteilte Sammlungen (wiederverwendbar) und die '
        'eigenen Sammlungen von Tests (deren Fragen anderswo nicht verwendbar sind). Nur lesen.',
    parameter: {'kurs': kursSchema},
    pflicht: ['kurs'],
    nurLesen: true,
    ausfuehren: (a) async {
      final l = await fragensammlungenLesen(moodle, zahl(a, 'kurs'));
      if (l.isEmpty) return 'Keine Fragensammlung in diesem Kurs.';
      return [
        for (final s in l)
          '${s.cmid} „${s.name}" (${s.geteilt ? 'geteilt' : 'eigene Fragensammlung eines Tests'})',
      ].join('\n');
    },
  );

  aufrufe.registrieren(
    server,
    'fragetypen',
    titel: 'Fragetypen',
    beschreibung:
        'Zeigt, welche Fragetypen die App anlegen kann, die STACK-Version der Instanz und die '
        'CodeRunner-Prototypen (gemessen und ungemessen). Nur lesen.',
    parameter: {'sammlung': sammlung},
    pflicht: ['sammlung'],
    nurLesen: true,
    ausfuehren: (a) => fragetypen(moodle, zahl(a, 'sammlung')),
  );

  aufrufe.registrieren(
    server,
    'fragen_lesen',
    titel: 'Fragen lesen',
    beschreibung:
        'Listet die Kategorien einer Fragensammlung (id, Name, Anzahl) und exportiert eine Kategorie '
        '(oder mit alle: true jede nicht leere) als Moodle-XML nach fragen-<sammlung>/kategorie-<id>.xml; '
        'zurück kommt je Frage: questionid, Typ, Name, Sachnummer, Punkte, Antworten, Anfang des Texts. '
        'Mit idnummer: sucht die Frage mit dieser Sachnummer und nennt ihre AKTUELLE questionid '
        '(nach jeder Änderung eine andere). Mehrdeutiges wird gemeldet, nicht geraten. Ohne Personendaten. '
        'Nur lesen.',
    parameter: {
      'sammlung': sammlung,
      'kategorie': JsonSchema.string(
        description: 'Optional: Kategorie-id oder Name; sonst die erste',
      ),
      'alle': JsonSchema.boolean(
        description: 'true = alle nicht leeren Kategorien',
      ),
      'idnummer': JsonSchema.string(
        description: 'Optional: Sachnummer suchen',
      ),
    },
    pflicht: ['sammlung'],
    nurLesen: true,
    ausfuehren: (a) => fragenLesen(
      moodle,
      ao,
      sammlung: zahl(a, 'sammlung'),
      kategorie: a['kategorie']?.toString(),
      alle: a['alle'] == true,
      idnummer: a['idnummer'] as String?,
    ),
  );

  aufrufe.registrieren(
    server,
    'frage_lesen',
    titel: 'Frage lesen',
    beschreibung:
        'Liest eine Frage aus ihrem Bearbeitungsformular in frage-<id>/ (questiontext.html, '
        'generalfeedback.html, Antwort- und Rückmeldungsfelder als <feld>.html, dateien/, alle Einstellungen in '
        'einstellungen.json) und als frage.xml. Ändern: Dateien oder Einstellungen bearbeiten, dann aendern '
        '-- das legt eine NEUE Version mit neuer questionid an. Nur lesen.',
    parameter: {'sammlung': sammlung, 'frage': frageId},
    pflicht: ['sammlung', 'frage'],
    nurLesen: true,
    ausfuehren: (a) => frageLesen(
      moodle,
      ao,
      sammlung: zahl(a, 'sammlung'),
      frage: zahl(a, 'frage'),
    ),
  );

  aufrufe.registrieren(
    server,
    'fragen_importieren',
    codeAusnahme: true,
    titel: 'Fragen importieren',
    beschreibung:
        'Legt Fragen aus einer Moodle-XML-Datei im Arbeitsordner in einer Kategorie an. Prüft '
        'vorher: nur anlegbare Typen (Kerntypen, stack, coderunner, ddmatch, mtf, gapfill), ordering mit '
        '<shownumcorrect/>, CodeRunner mit Musterlösung und Testfällen, STACK mit Pflichtelementen und '
        'Testfällen, Sachnummern eindeutig -- sonst wird gar nichts hochgeladen. Bilder: im Text '
        'src="@@PLUGINFILE@@/<name>", die Datei in dateien/ neben der XML-Datei; die App bettet sie ein. '
        'Zählt danach nach. Nachweise: STACK-Fragetests laufen automatisch, CodeRunner-Fragen werden einmal '
        'über das Formular gespeichert (nur dort prüft Moodle die Musterlösung).',
    parameter: {
      'sammlung': sammlung,
      'kategorie': JsonSchema.string(
        description: 'Kategorie-id oder Name (aus fragen_lesen)',
      ),
      'datei': JsonSchema.string(
        description: 'Pfad der XML-Datei im Arbeitsordner',
      ),
    },
    pflicht: ['sammlung', 'kategorie', 'datei'],
    ausfuehren: (a) async {
      final s = zahl(a, 'sammlung');
      final i = await fragenImportieren(
        moodle,
        freigaben,
        ao,
        sammlung: s,
        kategorie: '${a['kategorie']}',
        datei: text(a, 'datei'),
      );
      if (i.beendet) return i.text;
      final n = await importNachweise(
        moodle,
        s,
        i.neu,
        (f) => stackTesten(moodle, sammlung: s, frage: f),
      );
      // Die Probe urteilt; ohne Herkunftsnachweis bleibt das Objekt stehen.
      final r = await importProben(moodle, ao, s, i, n.neueIds, i.xml,
          beiBestanden: i.ok && n.ok ? nachweis : null);
      return '${i.text}${n.text}${r.text}'
          'verified: ${i.ok && n.ok && r.verified}'
          '${i.ok && n.ok && r.ok && !r.verified ? ' (ein Teil der Rundlaufprobe war nicht prüfbar, siehe oben)' : ''}\n';
    },
  );

  aufrufe.registrieren(
    server,
    'fragen_version_importieren',
    codeAusnahme: true,
    titel: 'Fragen als neue Version einspielen',
    beschreibung:
        'Spielt Fragen aus einer Moodle-XML-Datei im Arbeitsordner als NEUE VERSION der vorhandenen Fragen ein '
        '(Verlauf, Sachnummer und Plätze in Tests bleiben; Tests mit „neueste Version" nehmen sie sofort). '
        'Jede Frage der Datei wird über ihre Sachnummer (<idnumber>) EINER Frage der Kategorie zugeordnet; kein '
        'Treffer, mehrdeutig oder anderer Typ bricht ab, bevor etwas geschieht. Die Datei geht von der Version '
        'aus, die fragen_lesen geliefert hat (der Kommentar „question: <id>" bleibt vor jeder Frage stehen); ist '
        'inzwischen eine neuere gespeichert, bricht das Werkzeug ab und nennt sie -- nur mit uebergehen: <genau '
        'diese questionid> geht es trotzdem. Braucht das Moodle-Plugin „Import question as new version"; fehlt es, '
        'kommt ein fester Satz mit den Wegen, die bleiben, und nichts wird geändert. Eine Freigabe für die ganze '
        'Datei, mit Zeilenvergleich je Frage. Danach prüft das Werkzeug jede Frage (Rundlaufprobe: Export und '
        'Vergleich, Formular, Vorschau, einmal unverändert als Entwurf speichern). Die Probeversion wird '
        'aufgeräumt. Das Plugin meldet die importierte Versionsnummer nicht direkt; sie wird durch Rücklesen '
        'ermittelt. Bei Fehlern bleibt diese Version zur manuellen Prüfung stehen und kann in Tests aktiv sein. '
        'verified bestätigt den zurückgelesenen Inhalt und die bestandene Probe, nicht die Herkunft der Nummer; was sich nicht '
        'prüfen ließ, steht als „nicht geprüft" da.',
    parameter: {
      'sammlung': sammlung,
      'kategorie': JsonSchema.string(
        description: 'Kategorie-id oder Name, in der die Fragen stehen (aus fragen_lesen)',
      ),
      'datei': JsonSchema.string(
        description: 'Pfad der XML-Datei im Arbeitsordner',
      ),
      'uebergehen': JsonSchema.integer(
        description:
            'Optional: die questionid der neueren Version, die der Aufruf ausdrücklich übergehen darf (so, wie die '
            'Abbruchmeldung sie nennt). Nur nach Rückfrage bei der Lehrkraft setzen.',
      ),
    },
    pflicht: ['sammlung', 'kategorie', 'datei'],
    ausfuehren: (a) => fragenVersionImportieren(
      moodle,
      freigaben,
      ao,
      sammlung: zahl(a, 'sammlung'),
      kategorie: '${a['kategorie']}',
      datei: text(a, 'datei'),
      uebergehen: a['uebergehen'] is num ? (a['uebergehen'] as num).toInt() : null,
      beiBestanden: nachweis,
    ),
  );

  aufrufe.registrieren(
    server,
    'fragetyp_notiz_lesen',
    titel: 'Fragetyp-Notiz lesen',
    beschreibung:
        'Liest die Notiz zu einem Fragetyp, BEVOR du eine Frage dieses Typs baust: bewiesenes Minimalbeispiel, '
        'Pflichtstruktur, Stolpersteine, Ausbaustufen. Eine Notiz dieser Instanz geht der mitgelieferten vor; die '
        'Antwort nennt die Quelle und die Moodle-Version, für die sie bewiesen ist. Gibt es keine, sagt die Antwort, '
        'wie du ohne vorgehst. Nur lesen.',
    parameter: {
      'typ': JsonSchema.string(description: 'Fragetyp wie in Moodle, etwa multichoice, ddwtos, gapselect'),
    },
    pflicht: ['typ'],
    nurLesen: true,
    ausfuehren: (a) => notizen().lesen(text(a, 'typ')),
  );

  aufrufe.registrieren(
    server,
    'fragetyp_notiz_schreiben',
    titel: 'Fragetyp-Notiz festhalten',
    beschreibung:
        'Hält fest, was über einen Fragetyp auf dieser Instanz bewiesen ist -- nur nachdem eine Frage dieses Typs '
        'in diesem Profil die Rundlaufprobe bestanden hat (fragen_importieren oder fragen_version_importieren '
        'meldete verified: true), und nur nachdem die Lehrkraft im Chat zugestimmt hat: erst fragen, dann '
        'aufrufen. Das Minimalbeispiel setzt die App aus der bestandenen Probe ein; du lieferst Pflichtstruktur, '
        'Stolpersteine (Symptom, Ursache, Abhilfe) und Ausbaustufen als Text. Schreibt nur eine lokale Datei der '
        'App, nichts in Moodle.',
    parameter: {
      'typ': JsonSchema.string(description: 'Fragetyp wie in Moodle'),
      'pflichtstruktur': JsonSchema.string(description: 'Was die Frage dieses Typs mindestens enthalten muss'),
      'stolpersteine': JsonSchema.string(description: 'Was schiefging oder schiefgehen kann: Symptom, Ursache, Abhilfe'),
      'ausbaustufen': JsonSchema.string(description: 'Was über das Minimalbeispiel hinaus bewiesen ist (oder: noch nichts)'),
    },
    pflicht: ['typ', 'pflichtstruktur', 'stolpersteine', 'ausbaustufen'],
    ausfuehren: (a) async {
      final pfad = await notizen().schreiben(
        text(a, 'typ'),
        pflichtstruktur: text(a, 'pflichtstruktur'),
        stolpersteine: text(a, 'stolpersteine'),
        ausbaustufen: text(a, 'ausbaustufen'),
      );
      return 'Notiz festgehalten (lokal, für dieses Instanzprofil): $pfad. Sie gilt vor der mitgelieferten Notiz. '
          'Bewährte Notizen können über ein Issue oder einen Pull Request in den Skill kommen.';
    },
  );

  aufrufe.registrieren(
    server,
    'kategorie_anlegen',
    titel: 'Kategorie anlegen',
    beschreibung:
        'Legt in einer BESTEHENDEN Fragensammlung eine Kategorie an, optional unter einer anderen. '
        'Eine Kategorie ist die Gliederung innerhalb einer Fragensammlung -- eine neue Fragensammlung (Fragenpool, '
        'Fragenkatalog) ist dagegen eine Aktivität: aktivitaet_anlegen mit typ qbank.',
    parameter: {
      'sammlung': sammlung,
      'name': JsonSchema.string(description: 'Name der neuen Kategorie'),
      'eltern': JsonSchema.string(
        description: 'Optional: Kategorie-id oder Name, unter die sie kommt',
      ),
      'beschreibung': JsonSchema.string(
        description: 'Optional: Beschreibung (HTML)',
      ),
    },
    pflicht: ['sammlung', 'name'],
    ausfuehren: (a) => kategorieAnlegen(
      moodle,
      freigaben,
      sammlung: zahl(a, 'sammlung'),
      name: text(a, 'name'),
      eltern: a['eltern']?.toString(),
      beschreibung: a['beschreibung'] as String?,
    ),
  );

  aufrufe.registrieren(
    server,
    'kategorie_aendern',
    titel: 'Kategorie umbenennen oder verschieben',
    beschreibung:
        'Benennt eine Fragenkategorie um und/oder verschiebt sie mit ihren Unterkategorien und Fragen unter eine '
        'andere Kategorie desselben Kurses, auch in eine andere Fragensammlung. Nichts wird gelöscht. '
        'Die Kategorie wird mit Sammlung, id und ihrem jetzigen Namen genannt (fragen_lesen); passt der Name nicht, '
        'ist es die oberste Kategorie, soll sie unter sich selbst oder eine ihrer Unterkategorien, gibt es unter dem Ziel '
        'schon eine gleich benannte Kategorie, ist sie das einzige Kind der obersten Ebene (verschieben geht dann nicht) '
        'oder ist eine Sachnummer im Ziel vergeben, bricht das Werkzeug ab, bevor etwas geschieht. Ohne ziel_eltern '
        'kommt die Kategorie auf die oberste Ebene der Zielsammlung. Die App fragt in einem Dialog (Stufe „mittel“ und '
        '„alle“). verified nur, wenn Name, Elternteil und Unterkategorien nach dem Zurücklesen stimmen; Zufallsplätze '
        'und feste Fragen in Tests, Dateien der Fragen und die Reihenfolge sind „nicht geprüft“.',
    parameter: {
      'kurs': kursSchema,
      'sammlung': sammlung,
      'kategorie': JsonSchema.integer(description: 'id der Kategorie (aus fragen_lesen)'),
      'name': JsonSchema.string(description: 'Der jetzige Name der Kategorie, wie er in Moodle steht'),
      'neuer_name': JsonSchema.string(description: 'Optional: neuer Name'),
      'ziel_sammlung': JsonSchema.integer(
        description: 'Optional: cmid der Sammlung, in die verschoben wird (gleicher Kurs; ohne Angabe die eigene)',
      ),
      'ziel_eltern': JsonSchema.string(
        description: 'Optional: Kategorie-id oder Name in der Zielsammlung, unter die sie kommt; mit ziel_sammlung '
            'ohne ziel_eltern kommt sie auf die oberste Ebene',
      ),
    },
    pflicht: ['kurs', 'sammlung', 'kategorie', 'name'],
    ausfuehren: (a) => kategorieAendern(
      moodle,
      freigaben,
      kurs: zahl(a, 'kurs'),
      sammlung: zahl(a, 'sammlung'),
      kategorie: zahl(a, 'kategorie'),
      name: text(a, 'name'),
      neuerName: a['neuer_name'] as String?,
      zielSammlung: a['ziel_sammlung'] == null ? null : zahl(a, 'ziel_sammlung'),
      zielEltern: a['ziel_eltern']?.toString(),
    ),
  );

  aufrufe.registrieren(
    server,
    'kategorie_loeschen',
    titel: 'Leere Fragenkategorie löschen',
    beschreibung:
        'Löscht eine LEERE Fragenkategorie. Enthält sie Fragen oder Unterkategorien, bricht das Werkzeug ab, bevor '
        'etwas geschieht, und nennt, was zu tun ist (fragen_verschieben, fragen_loeschen, kategorie_aendern); es '
        'verschiebt nie selbst. Ebenso, wenn es die einzige oberste Kategorie der Sammlung ist (Moodle lässt sie '
        'nicht löschen). Die Kategorie wird mit Sammlung, id und ihrem jetzigen Namen genannt (fragen_lesen); passt '
        'der Name nicht, bricht es ab. Die App fragt in einem Dialog (Stufe „mittel“ und „alle“; auf „keine“ nicht, '
        'weil keine Inhalte verloren gehen). Vor dem Löschen sichert die App die Sammlung ohne Nutzerdaten und '
        'bricht auf jeder Stufe ab, wenn darin eine Frage steht, auch eine verborgene oder ein Entwurf, oder wenn '
        'sich das nicht sicher feststellen lässt; die Kopie in Moodle bleibt (sicherung_loeschen). verified nur, '
        'wenn die Kategorie danach fehlt und die übrigen unverändert sind.',
    parameter: {
      'kurs': kursSchema,
      'sammlung': sammlung,
      'kategorie': JsonSchema.integer(description: 'id der Kategorie (aus fragen_lesen)'),
      'name': JsonSchema.string(description: 'Der jetzige Name der Kategorie, wie er in Moodle steht'),
    },
    zerstoerend: true,
    pflicht: ['kurs', 'sammlung', 'kategorie', 'name'],
    ausfuehren: (a) => kategorieLoeschen(
      moodle,
      freigaben,
      vorgaenge,
      kurs: zahl(a, 'kurs'),
      sammlung: zahl(a, 'sammlung'),
      kategorie: zahl(a, 'kategorie'),
      name: text(a, 'name'),
    ),
  );

  aufrufe.registrieren(
    server,
    'fragen_loeschen',
    titel: 'Fragen löschen',
    beschreibung:
        'Löscht Fragen einer Fragensammlung endgültig, jede mit allen Versionen. Je Frage die AKTUELLE '
        'questionid (fragen_lesen) und der Name, wie er jetzt in Moodle steht; passt ein Name nicht, bricht '
        'das Werkzeug ab, bevor etwas geschieht. Die App fragt IMMER in einem Dialog, auf jeder Stufe, '
        'jede Frage einzeln zum Abhaken (höchstens 25 je Aufruf); rufe das Werkzeug erst auf, nachdem die '
        'Lehrkraft im Chat ausdrücklich Ja gesagt hat. Vorher legt die App die aktuelle Version jeder Frage '
        'als XML-Sicherung ab (der Pfad steht in der Antwort); lässt sich eine Frage nicht exportieren, '
        'wird nichts gelöscht. Steckt eine Frage in einem Test, löscht Moodle sie nicht, sondern verbirgt '
        'sie nur -- die Antwort nennt das je Frage. Nicht rückgängig zu machen.',
    parameter: {
      'sammlung': sammlung,
      'fragen': JsonSchema.array(
        items: JsonSchema.object(
          properties: {
            'id': JsonSchema.integer(description: 'questionid'),
            'name': JsonSchema.string(
              description: 'Name der Frage, wie er jetzt in Moodle steht',
            ),
          },
          required: ['id', 'name'],
        ),
        description: 'Die Fragen, je {id, name}',
      ),
    },
    zerstoerend: true,
    pflicht: ['sammlung', 'fragen'],
    ausfuehren: (a) {
      final liste = a['fragen'];
      if (liste is! List ||
          liste.any(
            (f) => f is! Map || f['id'] is! num || f['name'] is! String,
          )) {
        throw MoodleFehler('fragen: eine Liste aus {id, name}.');
      }
      return fragenLoeschen(
        moodle,
        freigaben,
        ao,
        sammlung: zahl(a, 'sammlung'),
        fragen: [
          for (final f in liste.cast<Map>())
            ((f['id'] as num).toInt(), f['name'] as String),
        ],
        sicherungsOrdner: bereich.fragenSicherungsOrdner,
      );
    },
  );

  aufrufe.registrieren(
    server,
    'fragen_verschieben',
    titel: 'Fragen verschieben',
    beschreibung:
        'Verschiebt Fragen mit allen Versionen in eine andere Kategorie desselben Kurses, auch in eine andere '
        'Fragensammlung. Tests behalten die Fragen. Je Frage die AKTUELLE questionid (fragen_lesen) und der Name, '
        'wie er jetzt in Moodle steht; passt ein Name nicht, steht eine Frage nicht in der Quellsammlung oder ist '
        'die Sachnummer im Ziel schon vergeben, bricht das Werkzeug ab, bevor etwas geschieht. Die App fragt in '
        'einem Dialog (Stufe „mittel“ und „alle“). Die Antwort sagt je Frage, wo sie jetzt steht, und meldet '
        'verified nur, wenn jede im Ziel steht und ihre Sachnummer gleich blieb; ältere Versionen und Verweise '
        'von Tests sind „nicht geprüft“. Zieht ein Zufallsplatz eines Tests aus der Quellkategorie, hat er danach '
        'weniger Fragen zur Auswahl: vorher mit test_lesen nachsehen und der Lehrkraft sagen.',
    parameter: {
      'kurs': kursSchema,
      'sammlung': sammlung,
      'fragen': JsonSchema.array(
        items: JsonSchema.object(
          properties: {
            'id': JsonSchema.integer(description: 'questionid'),
            'name': JsonSchema.string(description: 'Name der Frage, wie er jetzt in Moodle steht'),
          },
          required: ['id', 'name'],
        ),
        description: 'Die Fragen, je {id, name}',
      ),
      'ziel_sammlung': JsonSchema.integer(
        description: 'cmid der Fragensammlung, in die verschoben wird (aus fragensammlungen, gleicher Kurs)',
      ),
      'ziel_kategorie': JsonSchema.string(description: 'Kategorie-id oder Name in der Zielsammlung (aus fragen_lesen)'),
    },
    pflicht: ['kurs', 'sammlung', 'fragen', 'ziel_sammlung', 'ziel_kategorie'],
    ausfuehren: (a) {
      final liste = a['fragen'];
      if (liste is! List || liste.any((f) => f is! Map || f['id'] is! num || f['name'] is! String)) {
        throw MoodleFehler('fragen: eine Liste aus {id, name}.');
      }
      return fragenVerschieben(
        moodle,
        freigaben,
        kurs: zahl(a, 'kurs'),
        sammlung: zahl(a, 'sammlung'),
        fragen: [for (final f in liste.cast<Map>()) ((f['id'] as num).toInt(), f['name'] as String)],
        zielSammlung: zahl(a, 'ziel_sammlung'),
        zielKategorie: '${a['ziel_kategorie']}',
      );
    },
  );

  aufrufe.registrieren(
    server,
    'frage_ersetzen',
    codeAusnahme: true,
    titel: 'Frage ersetzen',
    beschreibung:
        'Ersetzt eine Frage durch eine neue aus einer Moodle-XML-Datei (genau eine Frage), nach EINER '
        'Freigabe: importiert sie in die Kategorie der alten, lässt die Nachweise laufen wie '
        'fragen_importieren, setzt sie in jedem genannten Test auf den Platz der alten (dieselbe Seite und '
        'Stelle, dieselben Punkte, die Seitenaufteilung bleibt) und löscht danach auf Wunsch die alte mit '
        'allen Versionen. Trägt die neue die Sachnummer der alten, geht sie nach dem Löschen an die neue. '
        'Nur für Typwechsel oder Instanzen ohne Versionsimport-Plugin; der gemeinsame Verlauf geht verloren. '
        'Für Umbauten desselben Typs fragen_version_importieren, für kleine Inhaltsänderungen '
        'frage_lesen und aendern. Prüft vorher Namen, Plätze und XML und bricht sonst ab, bevor etwas '
        'geschieht; besteht ein Nachweis nicht, kommt die neue Frage in keinen Test.',
    parameter: {
      'sammlung': sammlung,
      'kategorie': JsonSchema.string(
        description: 'Kategorie-id oder Name der ALTEN Frage (aus fragen_lesen)',
      ),
      'frage': JsonSchema.integer(
        description: 'AKTUELLE questionid der alten Frage (fragen_lesen, test_lesen)',
      ),
      'name': JsonSchema.string(
        description: 'Name der alten Frage, wie er jetzt in Moodle steht',
      ),
      'datei': JsonSchema.string(
        description: 'Pfad der XML-Datei mit der neuen Frage im Arbeitsordner',
      ),
      'tests': JsonSchema.array(
        items: JsonSchema.object(
          properties: {
            'cmid': JsonSchema.integer(description: 'cmid des Tests'),
            'name': JsonSchema.string(
              description: 'Name des Tests wie in kurs_uebersicht',
            ),
          },
          required: ['cmid', 'name'],
        ),
        description:
            'Die Tests, in denen getauscht wird, je {cmid, name}; die alte Frage muss in jedem stehen',
      ),
      'loeschen': JsonSchema.boolean(
        description:
            'true: die alte Frage danach endgültig löschen; false: sie bleibt in der Sammlung',
      ),
    },
    pflicht: ['sammlung', 'kategorie', 'frage', 'name', 'datei', 'tests', 'loeschen'],
    zerstoerend: true,
    ausfuehren: (a) {
      final liste = a['tests'];
      if (liste is! List ||
          liste.any(
            (t) => t is! Map || t['cmid'] is! num || t['name'] is! String,
          )) {
        throw MoodleFehler('tests: eine Liste aus {cmid, name}.');
      }
      if (a['loeschen'] is! bool) throw MoodleFehler('loeschen: true oder false.');
      final s = zahl(a, 'sammlung');
      return frageErsetzen(
        moodle,
        freigaben,
        ao,
        sammlung: s,
        kategorie: '${a['kategorie']}',
        frage: zahl(a, 'frage'),
        name: text(a, 'name'),
        datei: text(a, 'datei'),
        tests: [
          for (final t in liste.cast<Map>())
            ((t['cmid'] as num).toInt(), t['name'] as String),
        ],
        loeschen: a['loeschen'] as bool,
        stackTesten: (f) => stackTesten(moodle, sammlung: s, frage: f),
        sicherungsOrdner: bereich.fragenSicherungsOrdner,
      );
    },
  );

  aufrufe.registrieren(
    server,
    'stack_xml',
    titel: 'STACK-Fragen bauen',
    beschreibung:
        'Baut Moodle-XML für STACK-Fragen aus einer knappen Beschreibung (Aufbau in der '
        'Skill-Referenz stack.md: name, fragetext mit [[input:…]] und [[validation:…]] je Eingabe, variablen, '
        'eingaben[{name, typ, tans, gebunden?}], '
        'prts[{name, knoten[{nr (ab 1), test, sans, tans, wahr{punkte, weiter, hinweis, feedback}, '
        'falsch{…}}]}], tests[{beschreibung, eingaben{}, erwartet{prt: {punkte, abzug, hinweis}}}], '
        'zeichnungen[{name}] aus dateien/). Setzt die rund 30 Pflichtelemente und die STACK-Version der '
        'Instanz, schreibt die Datei; anlegen mit fragen_importieren. Ohne Testfälle keine STACK-Frage. '
        'gebunden: true = die Eingabe hält nur den Zustand einer JSXGraph-Zeichnung ([[jsxgraph '
        'input-ref-<name>="…"]], jsxgraph.md); ihre Platzhalter setzt stack_xml selbst, verborgen, ohne '
        'Prüfanzeige, ohne Musterantwort in der Rückmeldung. Was von außen lädt, wird abgewiesen.',
    parameter: {
      'sammlung': sammlung,
      'fragen': JsonSchema.array(
        items: JsonSchema.object(additionalProperties: true),
        description: 'Fragen',
      ),
      'datei': JsonSchema.string(description: 'Ziel: .xml im Arbeitsordner'),
    },
    pflicht: ['sammlung', 'fragen', 'datei'],
    ausfuehren: (a) => xmlBauen(
      moodle,
      ao,
      art: 'stack',
      fragen: objekte(a['fragen'], 'fragen'),
      datei: text(a, 'datei'),
      sammlung: zahl(a, 'sammlung'),
    ),
  );

  aufrufe.registrieren(
    server,
    'coderunner_xml',
    titel: 'CodeRunner-Fragen bauen',
    beschreibung:
        'Baut Moodle-XML für CodeRunner-Fragen (Aufbau in coderunner.md: name, fragetext, typ = '
        'Prototyp, musterloesung, tests[{code, eingabe, erwartet, …}], dateien[{name}] aus dateien/ -- sql '
        'braucht eine .db). Verweigert Fragen ohne Musterlösung, ohne Testfall, mit Testfall ohne erwartete '
        'Ausgabe; prototypetype fest 0, validateonsave fest 1. Anlegen mit fragen_importieren.',
    parameter: {
      'fragen': JsonSchema.array(
        items: JsonSchema.object(additionalProperties: true),
        description: 'Fragen',
      ),
      'datei': JsonSchema.string(description: 'Ziel: .xml im Arbeitsordner'),
    },
    pflicht: ['fragen', 'datei'],
    ausfuehren: (a) => xmlBauen(
      moodle,
      ao,
      art: 'coderunner',
      fragen: objekte(a['fragen'], 'fragen'),
      datei: text(a, 'datei'),
    ),
  );

  aufrufe.registrieren(
    server,
    'stack_testen',
    titel: 'STACK-Fragetests',
    beschreibung:
        'Lässt die Fragetests einer STACK-Frage laufen und wertet sie aus (je Testfall und '
        'Rückmeldebaum: Punkte, Abzug, Antworthinweis gegen die Erwartung). Nur lesen.',
    parameter: {
      'sammlung': sammlung,
      'frage': frageId,
      'seed': JsonSchema.integer(description: 'Optional: Variante'),
    },
    pflicht: ['sammlung', 'frage'],
    nurLesen: true,
    ausfuehren: (a) => stackTesten(
      moodle,
      sammlung: zahl(a, 'sammlung'),
      frage: zahl(a, 'frage'),
      seed: zahlOder(a, 'seed'),
    ),
  );

  aufrufe.registrieren(
    server,
    'stack_varianten',
    titel: 'STACK-Varianten',
    beschreibung:
        'Ohne anzahl und seed: zeigt die eingesetzten Varianten. Mit anzahl bzw. seed: setzt '
        'Varianten ein (nur nach Freigabe) -- bei Zufallsvariablen der Schritt, der jede Variante '
        'durchrechnet. Danach die Aufgabenhinweise ansehen: Zufallszahlen erzeugen gern unschöne Brüche.',
    parameter: {
      'sammlung': sammlung,
      'frage': frageId,
      'anzahl': JsonSchema.integer(
        description: 'Optional: so viele zufällige Varianten einsetzen',
      ),
      'seed': JsonSchema.integer(
        description: 'Optional: genau diese Variante einsetzen',
      ),
    },
    pflicht: ['sammlung', 'frage'],
    ausfuehren: (a) => stackVarianten(
      moodle,
      freigaben,
      sammlung: zahl(a, 'sammlung'),
      frage: zahl(a, 'frage'),
      anzahl: zahlOder(a, 'anzahl'),
      seed: zahlOder(a, 'seed'),
    ),
  );

  aufrufe.registrieren(
    server,
    'stack_cas',
    titel: 'Maxima ausprobieren',
    beschreibung:
        'Rechnet einen Maxima-Ausdruck im CAS-Notizblock von STACK -- vorher ausprobieren statt '
        'vermuten (etwa ob es eine Funktion gibt). Nur rechnen, nichts speichern. STACK öffnet den Notizblock '
        'Lehrkräften nur über eine STACK-Frage, die sie bearbeiten dürfen: frage ist irgendeine STACK-Frage der '
        'Sammlung (aus fragen_lesen); sie wird weder gelesen noch geändert, gerechnet wird nur mit variablen.',
    parameter: {
      'sammlung': sammlung,
      'frage': JsonSchema.integer(
        description:
            'questionid einer STACK-Frage der Sammlung (aus fragen_lesen)',
      ),
      'ausdruck': JsonSchema.string(
        description: 'CAS-Text: gerechnet wird, was in {@…@} steht, etwa "Ergebnis {@diff(x^2,x)@}"',
      ),
      'variablen': JsonSchema.string(
        description: 'Optional: Variablen, etwa a:3; b:4;',
      ),
      'vereinfachen': JsonSchema.boolean(
        description: 'Auto-Vereinfachung (Standard true)',
      ),
    },
    pflicht: ['sammlung', 'frage', 'ausdruck'],
    nurLesen: true,
    ausfuehren: (a) => stackCas(
      moodle,
      sammlung: zahl(a, 'sammlung'),
      frage: zahl(a, 'frage'),
      ausdruck: text(a, 'ausdruck'),
      variablen: (a['variablen'] as String?) ?? '',
      vereinfachen: a['vereinfachen'] != false,
    ),
  );
}
