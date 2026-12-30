import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import '../../freigabe.dart';
import '../artbeschreibung/arten.dart' show Aendern, artenMit;
import '../formular.dart';
import '../formular_kontrolle.dart';
import '../formular_lesen.dart';
import '../formular_transport.dart';
import '../fragen.dart';
import '../kurs.dart' show untouchedSinceCreated;
import '../moodle_zugang.dart';
import '../overall_feedback.dart';
import '../profilfeld_werte.dart';
import '../schreibdatensatz.dart';
import '../schutzdienst_uebergabe.dart';
import '../voraussetzungen.dart' show voraussetzungenStand, voraussetzungenStandSchluessel;
import '../wirkung_pruefen.dart';
import 'stand_pruefen.dart';
import 'vorbereiten.dart';
import 'ablauf.dart';

/// Prüft einen gelesenen Ordner gegen Moodle und baut die Änderung samt dem, was eine
/// Freigabe zeigt; geschrieben wird nichts. null: nichts zu ändern. Für Werkzeuge, die
/// den Ordner wie [aendern] schreiben, aber vorher selbst begrenzen, was er enthalten darf
/// (anhaenge_reparieren). Innerhalb der [ordnerSperre] des Ordners aufrufen.
Future<Aenderung?> aenderungVorbereiten(
  MoodleZugang moodle, {
  required String ordner,
  required String arbeitsordner,
}) => ordnerVorbereiten(moodle, ordner: ordner, arbeitsordner: arbeitsordner);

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
    if (vorgang.offen) return (vorgang.blockedNotice, false);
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
/// Formular einer alten Version bleibt unverändert, [ordnerPruefeStand] allein
/// überschriebe die neuere (A3).
Future<void> ordnerPruefeNeuesteVersion(MoodleZugang moodle, Formularziel ziel, Formular formular) async {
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
void ordnerPruefeAenderungsStand(Formular f, Aenderung a) {
  ordnerPruefeStand(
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

Future<(Formular, List<Gesetzt>)> ordnerFormularFuerAenderungPruefen(
  MoodleZugang moodle,
  Aenderung a,
) async {
  // Vor dem Formular: Hält ein Schutzdienst dessen Abruf an, ist vor der Übergabe geprüft.
  await ordnerPruefeNeuesteVersion(moodle, a.ziel, a.vorab);
  var f = await formularHolen(moodle, a.ziel.adresse);
  ordnerPruefeAenderungsStand(f, a);
  f = await withRepeatedFields(moodle, f, a.einstellungen, onUnclear: () {
    final datensatz = Schreibdatensatz(moodle, a.ziel);
    if (!datensatz.offen) datensatz.beginnen(schreibStand(a.stand), ordnerNachherStand(a, const {}, a.gesetzt));
    return datensatz.hinweis;
  });
  final allowChoiceRemoval = a.vorab.modul == 'choicegroup' &&
      a.ziel.art == Zielart.aktivitaet &&
      await untouchedSinceCreated(moodle, a.ziel.id, f.kurs);
  final gesetzt = einstellungenSetzen(
    f.form,
    f.felder,
    a.einstellungen,
    allowGroupChoiceRemoval: allowChoiceRemoval,
  );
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

Map<String, String> ordnerNachherStand(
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

Future<Probe> ordnerRueckleseProbe(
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
    probe.pruefe(f?.visibilityLost == null, f?.visibilityLost ?? 'Sichtbarkeit');
    probe.pruefe(g.modul == a.vorab.modul && g.kurs == a.vorab.kurs, 'Aktivitätsart und Kurs unverändert');
    probe.pruefe(
        anders.isEmpty,
        'übrige Felder unverändert${anders.isEmpty ? '' : ' (abweichend: '
            '${f == null ? anders.join(', ') : abweichungsText(f.form, anders, nachher: g.einstellungen)})'}');
  }
  // The area's field only holds a draft number, so the comparison above skips
  // it; Moodle replaces the map's image with that draft on every save.
  if (a.vorab.modul == 'learningmap') {
    String images(Map? area) => [
      for (final e in (area?['list'] as List? ?? const []).whereType<Map>()) '${e['filename']}:${e['size']}',
    ].join('|');
    probe.pruefe(
        images(dateibereiche(g.seite).where((b) => b['target'] == 'id_backgroundfile').firstOrNull) ==
            images(a.vorab.bereiche['backgroundfile']),
        'Hintergrundbild noch da (Name und Größe gleich)');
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
    final (f, gesetzt) = await ordnerFormularFuerAenderungPruefen(moodle, a);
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
    final nachher = ordnerNachherStand(a, geschrieben, gesetzt);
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
  final probe = await ordnerRueckleseProbe(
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
        return 'Vorgang $vorgang (${ziel.bezeichnung}) abgeschlossen (verified: true).';
      }
      if (j.status == Schreibstatus.angenommen) {
        return 'Vorgang $vorgang (${ziel.bezeichnung}): Moodle hat das Schreiben beantwortet; Inhalt, Darstellung und Mailversand '
            'nicht zurückgelesen, nicht geprüft (verified: false). Nicht allein deshalb wiederholen.';
      }
      if (j.status == Schreibstatus.nichtGespeichert) {
        return 'Vorgang $vorgang (${ziel.bezeichnung}): ausdrücklich nicht gespeichert (verified: false).';
      }
      if (j.status == Schreibstatus.aufgehoben) {
        return 'Vorgang $vorgang (${ziel.bezeichnung}): Die Lehrkraft hat die Sperre in der App aufgehoben (verified: false). Neu lesen, '
            'bevor etwas geändert wird.';
      }
      if (j.status == Schreibstatus.rueckgelesen) {
        return 'Vorgang $vorgang (${ziel.bezeichnung}): Moodle wurde nach dem Senden gelesen und weicht vom Ziel ab (verified: false). '
            'Keine Sperre; frisch lesen und neu planen.';
      }

      Future<String> ungeklaert(String befund) async {
        final header = '${v.hinweis}\nZiel: ${ziel.bezeichnung}.\n$befund';
        if (!aufheben) {
          return '$header'
              '${freigaben == null ? '' : '\nHat die Lehrkraft in Moodle nachgesehen und ist die Sperre nicht mehr nötig, '
                  'aendern_status mit sperre_aufheben aufrufen: Die Lehrkraft entscheidet dann in der App.'}';
        }
        if (freigaben == null) return '$header\nDie Sperre lässt sich hier nicht aufheben.';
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
        if (!frei) return '$header\nDie Lehrkraft hat die Sperre bestehen lassen.';
        // Aufgehoben, nicht verworfen: Der Ausgang bleibt unklar.
        sperreAufheben(moodle, vorgang);
        return 'Vorgang $vorgang (${ziel.bezeichnung}): Sperre auf Entscheidung der Lehrkraft aufgehoben (verified: false, nichts als gespeichert belegt). '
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
          return 'Vorgang $vorgang (${ziel.bezeichnung}): Zielstand bestätigt (verified: true). '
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
/// Sperre mit frisch geholtem Formular (E17, [ordnerPruefeStand]).
Future<String> aendern(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required String ordner,
  required String arbeitsordner,
  Map<String, Object?> einstellungen = const {},
  bool neuSpeichern = false,
}) async => (await aendernMitErgebnis(moodle, freigaben, ordner: ordner,
    arbeitsordner: arbeitsordner, einstellungen: einstellungen, neuSpeichern: neuSpeichern)).$1;
