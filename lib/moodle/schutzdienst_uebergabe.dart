// Schutzdienst-Übergabe (E34): Platzhalter-Felder beim Anlegen und Übergabe
// zum eigenen Speichern im Browser samt `wieImEditor`-Rückleseprobe.
//
// Gemeinsam genutzt von Aktivität anlegen (`aktivitaet_anlegen.dart`),
// Ordner ändern (`ordner_aendern.dart`) und Buchkapiteln (`buch.dart`).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../freigabe.dart';
import '../plattform/plattform.dart' show zwischenablageMitHtml;
import 'elemente.dart';
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_transport.dart';
import 'fragen.dart';
import 'instanzadresse.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreibdatensatz.dart';
import 'zeilenvergleich.dart';

/// Sprechende Artbezeichnung für ein [Formularziel] (mit Aktivitätstyp bei
/// Aktivitäten und Fragetyp bei Fragen).
String zielArtBezeichnung(Formularziel z, String? modul) => switch (z.art) {
  Zielart.aktivitaet => typName(modul),
  Zielart.abschnitt => 'Abschnitt',
  Zielart.buchkapitel => 'Buchkapitel',
  Zielart.frage => 'Frage (${modul ?? "?"})',
  Zielart.kategorie => 'Kategorie',
  Zielart.inhalt => 'Inhalt einer Aktivität',
  Zielart.gruppierungen => 'Gruppierungen',
  Zielart.stackVarianten => 'STACK-Varianten',
  Zielart.kurs => 'Kurs',
  Zielart.forumAntwort => 'Forumsantwort',
  Zielart.filter => 'Textfilter',
  Zielart.notenstufen => 'Notenstufen',
  Zielart.kursbadges => 'Kursbadges',
  Zielart.kursblock => 'Kursblöcke',
};

/// Hält ein Schutzdienst das Anlegen an, legt die App mit diesem Platzhalter
/// an und übergibt den Inhalt danach ([inhaltUebergeben]): Angehalten wird
/// wegen des Textes, nicht wegen des Anlegens. Je eingebundene Datei ein
/// Link auf sie -- so liegen Bilder und Elemente schon in Moodle, und der
/// übergebene Text findet sie (fuerBrowser). Leere Felder bleiben leer.
Map<String, String> platzhalterFelder(Map<String, String> felder) => {
  for (final e in felder.entries)
    e.key: e.value.trim().isEmpty
        ? e.value
        : '<p>Inhalt folgt.</p>${[for (final n in eingebunden(e.value)) '<p><a href="@@PLUGINFILE@@/$n">$n</a></p>'].join()}',
};

/// Die Adresse, unter der die Lehrkraft das Formular [ziel] bei einer Übergabe
/// im Browser öffnet. Null, wenn [ziel] keines hat: Seine Adresse ist dann nur
/// eine Kennung (`inhalt:cmid=5`) und liegt nicht in der Instanz.
@visibleForTesting
Uri? uebergabeAdresse(Instanzadresse instanz, Formularziel ziel) {
  final roh = instanz.absolut(ziel.adresse);
  if (instanz.relativ(roh) == null) return null;
  return Uri.parse(roh);
}

/// Alle Angaben, die [imBrowserUebergeben] für Dialog, Zwischenablage und
/// `wieImEditor`-Rückleseprobe braucht.
class Uebergabe {
  const Uebergabe({
    required this.ziel,
    required this.quelle,
    required this.was,
    required this.name,
    required this.wo,
    required this.felder,
    this.neu = const {},
    this.geaendert = const {},
    this.dateien = const {},
    this.bereiche = const [],
    this.gruppenWahl = const {},
    this.gesetzt = const [],
    this.vergleich = const [],
  });

  final Formularziel ziel;
  final String quelle;
  final String was;
  final String name;

  /// ", Kurs 12 „…"" oder leer.
  final String wo;

  /// Zu schreibende Editorfelder: Feldname -> HTML.
  final Map<String, String> felder;
  final Set<String> neu;
  final Set<String> geaendert;
  final Map<String, List<int>> dateien;
  final List<BereichAenderung> bereiche;
  final Map<String, String?> gruppenWahl;
  final List<Gesetzt> gesetzt;
  final List<Zeile> vergleich;

  String get kopf => '$was „$name" (${ziel.bezeichnung}$wo)';
}

/// Nach dem Anlegen mit Platzhalter: den eigentlichen Inhalt an die Lehrkraft
/// übergeben, wie bei aendern. Gelesen wird frisch, damit Stand und Dateien
/// aus Moodle kommen; der Inhalt kommt in den gelesenen Ordner. Lässt die
/// Lehrkraft es bleiben, steht das Objekt mit Platzhalter verborgen im Kurs --
/// die App löscht es nicht ungefragt, das entscheidet die Lehrkraft.
Future<String> inhaltUebergeben(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required Formularziel ziel,
  required Map<String, String> felder,
  required String arbeitsordner,
  required SchutzPruefung fehler,
  required String angelegt,
}) async => (await inhaltUebergebenMitErgebnis(
  moodle,
  freigaben,
  ziel: ziel,
  felder: felder,
  arbeitsordner: arbeitsordner,
  fehler: fehler,
  angelegt: angelegt,
)).$1;

Future<(String, bool)> inhaltUebergebenMitErgebnis(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required Formularziel ziel,
  required Map<String, String> felder,
  required String arbeitsordner,
  required SchutzPruefung fehler,
  required String angelegt,
}) => ordnerSperre(ordnerSchluessel(ziel, arbeitsordner), () async {
  final g = await formularLesenOhneSperre(moodle, ziel, arbeitsordner);
  for (final e in felder.entries) {
    await File(p.join(g.ordner, '${e.key}.html'))
        .writeAsString(e.value, encoding: utf8);
  }
  final lokal = felderIn(g.ordner);
  final alt = felderIn(p.join(g.ordner, '.stand'));
  final unbekannt = lokal.keys.where((k) => !alt.containsKey(k)).toList();
  if (unbekannt.isNotEmpty) {
    throw MoodleFehler(
      '${unbekannt.map((k) => '$k.html').join(", ")}: kein Editorfeld dieses Formulars '
      '(vorhanden: ${alt.keys.join(", ")}).\n$angelegt\nMIT PLATZHALTER: Der Inhalt ist nicht gespeichert; '
      'das Objekt steht weiter mit Platzhalter im Kurs. Die Lehrkraft fragen, ob es gelöscht werden soll; '
      'nicht ungefragt löschen.',
    );
  }
  final zuSchreiben = [
    for (final e in lokal.entries)
      if (normalisiert(alt[e.key]!) != normalisiert(e.value)) e.key,
  ];
  if (zuSchreiben.isEmpty) return ('$angelegt\nDer Inhalt steht schon so in Moodle.', true);

  final vergleich = <Zeile>[];
  for (final k in zuSchreiben) {
    final v = zeilenVergleich(normalisiert(alt[k]!), normalisiert(lokal[k]!));
    if (!v.gleich) {
      vergleich
        ..add(Zeile(ZeilenArt.ausgelassen, '──── $k ────'))
        ..addAll(v.zeilen);
    }
  }
  final wo = g.kurs == null ? '' : ', ${await kursBezeichnung(moodle, g.kurs!)}';
  final uebergabe = Uebergabe(
    ziel: ziel,
    quelle: g.ordner,
    was: zielArtBezeichnung(ziel, g.modul),
    name: g.name ?? '',
    wo: wo,
    felder: {for (final k in zuSchreiben) k: lokal[k]!},
    vergleich: vergleich,
  );
  final (text, ok) = await imBrowserUebergeben(
    moodle,
    freigaben,
    uebergabe,
    arbeitsordner,
    fehler,
  );
  return ([
    '$angelegt\nMIT PLATZHALTER: Der Schutzdienst vor Moodle hat das Anlegen mit diesem Inhalt '
        'angehalten; angelegt ist es mit „Inhalt folgt.", der Inhalt ging an die Lehrkraft.',
    text,
    if (!ok)
      '${uebergabe.kopf} steht weiter mit Platzhalter im Kurs. Die Lehrkraft fragen, ob es gelöscht '
          'werden soll; nicht ungefragt löschen.',
  ].join('\n'), ok);
});

/// Hält ein Schutzdienst das Speichern an (SchutzPruefung), kann die App es
/// nicht -- die Lehrkraft im Browser schon: Sie besteht die Prüfung selbst,
/// so wie der Betreiber es vorsieht (E34). Der Dialog öffnet das Formular und
/// legt je geändertes Editorfeld den Inhalt als HTML und als Text in die
/// Zwischenablage; Strg+A, Strg+V in der gewöhnlichen Editoransicht behält
/// Kästen, Tabellen, Bilder und Code-Blöcke (gemessen). Wo die Zwischenablage
/// kein HTML trägt (zwischenablageMitHtml), liegt der Quelltext als Text
/// darin, und die Lehrkraft fügt ihn in der Quelltextansicht des Editors ein.
///
/// Neue Dateien zieht die Lehrkraft aus neue-dateien/ in den Editor,
/// geänderte Einstellungen setzt sie von Hand; beides hakt sie ab. Ersetzte
/// Dateien, Dateibereiche, Gruppeneinstellungen und neue Elemente gehen nicht
/// (siehe ungeeignet), dann sagt die Antwort nur, was in Moodle von Hand zu
/// tun bleibt (A6). Bilder, die schon in Moodle stehen, gehen mit
/// (fuerBrowser; Moodle ordnet `@@PLUGINFILE@@/<name>` beim Speichern aus dem
/// Browser der Datei zu, gemessen).
///
/// „Im Browser gespeichert" heißt, die Lehrkraft sagt, sie habe gespeichert;
/// die Probe liest danach zurück (verified wie sonst auch, A3), bei einer
/// Frage die neue Version. Gibt den Bericht und ob Moodle den übergebenen
/// Stand zeigt -- ein Stapel (aendernMehrere) schreibt nur dann weiter.
/// [stelle]: „Seite 2 von 5".
///
/// Nur innerhalb der [ordnerSperre] des Ordners aufrufen: Gelesen wird ohne
/// Sperre (formularLesenOhneSperre).
Future<(String, bool)> imBrowserUebergeben(
  MoodleZugang moodle,
  Freigaben freigaben,
  Uebergabe u,
  String arbeitsordner,
  SchutzPruefung e, {
  String? stelle,
}) async {
  // Eine Datei gleichen Namens zu ersetzen hieße, im Editor erst die alte zu
  // löschen, sonst legt Moodle „name (1).png" an; ein Dateibereich hat einen
  // eigenen Dateimanager. Beides wäre von Hand fehleranfällig -- dafür nur
  // die genaue Auskunft, was wohin gehört. Neue Dateien dagegen zieht die
  // Lehrkraft in den Editor, und Moodle legt sie unter ihrem Namen ab
  // (gemessen); ein Element nicht, das bände der Editor als Link ein, nicht
  // im abgeschotteten Rahmen (E22). Die Gruppeneinstellungen liest die Probe
  // unten nicht von Hand Gesetztem zurück, also gehen sie nicht mit.
  final elemente = [
    for (final n in u.neu)
      if (istElementdatei(n)) n,
  ];
  final ungeeignet = [
    if (elemente.isNotEmpty) 'neue interaktive Elemente ${elemente.join(", ")}',
    if (u.geaendert.isNotEmpty) 'ersetzte Dateien ${u.geaendert.join(", ")}',
    for (final b in u.bereiche) 'Dateibereich ${b.feld}: ${b.beschreibung()}',
    if (u.gruppenWahl.isNotEmpty) 'Gruppeneinstellungen',
  ];
  if (ungeeignet.isNotEmpty || (u.felder.isEmpty && u.gesetzt.isEmpty)) {
    return (
      '${e.meldung}\nDie App kann diese Änderung auch nicht an die Lehrkraft übergeben: Sie enthält '
          '${ungeeignet.isEmpty ? 'nichts, was sich übertragen ließe' : ungeeignet.join('; ')}. Wie bei jeder Lücke: '
          'Die Lehrkraft ändert ${u.kopf} selbst in Moodle (die Dateien liegen in ${p.join(u.quelle, 'dateien')}), '
          'oder es bleibt, wie es ist. Der Ordner ist unverändert.',
      false,
    );
  }
  final adresse = uebergabeAdresse(moodle.instanz!, u.ziel);
  // Die neuen Dateien in einen eigenen Ordner: Im Ordner dateien/ lägen sie
  // zwischen denen, die Moodle schon hat. Vor jedem Dialog neu: Das
  // Rücklesen nach einem Blick, der noch nicht passt, schreibt den Ordner aus
  // Moodle neu, und neue-dateien/ wäre weg.
  final neueDateien = u.neu.isEmpty ? null : p.join(u.quelle, 'neue-dateien');
  Future<void> neueAblegen() async {
    if (neueDateien == null) return;
    await Directory(neueDateien).create(recursive: true);
    for (final n in u.neu) {
      await File(p.join(neueDateien, n)).writeAsBytes(u.dateien[n]!);
    }
  }

  // Setzt die Lehrkraft einen neuen Namen, heißt es danach so.
  final name =
      u.gesetzt.where((s) => s.schluessel == 'name').firstOrNull?.nachher ??
      u.name;
  // Bei einer Frage: welche Nummern es vorher gibt -- die neue Version ist
  // danach die eine, die dazukam (fragenNamens).
  final vorher = u.ziel.art == Zielart.frage
      ? await fragenNamens(moodle, sammlung: u.ziel.cmid!, name: u.name)
      : const <int>{};
  final wo = stelle == null ? '' : ' ($stelle)';
  final strg = Platform.isMacOS ? 'Cmd' : 'Strg';
  FreigabeAnfrage bitte({required bool nochmal}) => FreigabeAnfrage(
    titel: nochmal
        ? 'Moodle zeigt den neuen Stand noch nicht$wo'
        : 'Bitte selbst in Moodle speichern$wo',
    // Die Schritte zeigt der Dialog selbst, mit Haken je erledigtem.
    punkte: [
      u.kopf,
      nochmal
          ? 'Ist das Speichern im Browser noch nicht fertig, etwa weil der Schutzdienst noch prüft? Dann '
                'abwarten und noch einmal prüfen. Sonst die Schritte wiederholen.'
          : e.sperre
          ? 'Der Schutzdienst vor Moodle hat das Speichern abgewiesen, wohl wegen Code im Text. Versuchen '
                'Sie es im Browser; weist er es auch dort ab („Sorry, you have been blocked"), wählen Sie '
                '„Lassen".'
          : 'Der Schutzdienst vor Moodle hat das Speichern angehalten. Seine Prüfung kann die App nicht '
                'bestehen, Sie im Browser schon.',
      if (!zwischenablageMitHtml)
        'Auf diesem Rechner liegt der Quelltext als Text in der Zwischenablage: im Editor die '
            'Quelltextansicht (<>) öffnen, mit $strg+A alles markieren und mit $strg+V einfügen.',
    ],
    vergleich: u.vergleich,
    kopieren: [for (final k in u.felder.keys) (k, fuerBrowser(u.felder[k]!))],
    abhaken: [
      for (final n in u.neu)
        'Datei „$n" aus dem Ordner irgendwo in den Editor ziehen; die Stelle ist egal, das Einfügen setzt sie an ihren Platz',
      for (final s in u.gesetzt)
        'Im Formular „${s.label}" auf „${s.klar?.nachher ?? s.nachher}" setzen',
    ],
    // Beim zweiten Mal sind die Schritte meist schon getan.
    schritteVerlangt: !nochmal,
    oeffnen: adresse,
    ordner: neueDateien,
    knopf: nochmal ? 'Noch einmal prüfen' : 'Im Browser gespeichert',
    ablehnen: 'Lassen',
    ohneEntscheidung: 'gilt es als nicht gespeichert',
    // Keine Freigabe, sondern eine Bitte an die Lehrkraft: Sie kommt auf
    // jeder Stufe, sonst bliebe das Speichern still liegen.
    ab: Bestaetigungen.keine,
  );

  // Liest zurück. Der dritte Wert: ob ein neuer Blick lohnt -- Moodle zeigt
  // noch nicht, was übergeben wurde, und das Speichern kann noch laufen.
  Future<(String, bool, bool)> pruefen() async {
    // Eine Frage hat danach eine neue Version mit neuer Nummer: die, die
    // gegenüber vorher dazukam.
    var zurueck = u.ziel;
    if (u.ziel.art == Zielart.frage) {
      final neu = (await fragenNamens(
        moodle,
        sammlung: u.ziel.cmid!,
        name: name,
      )).difference(vorher);
      if (neu.isEmpty) {
        return (
          '${e.meldung}\nDie Lehrkraft hat „Im Browser gespeichert" gewählt, aber Moodle zeigt keine neue Version '
              'von ${u.kopf} -- nichts gespeichert (verified: false). Der Ordner ist unverändert.',
          false,
          true,
        );
      }
      if (neu.length > 1) {
        return (
          'Laut Lehrkraft im Browser gespeichert: ${u.kopf}. Seitdem sind ${neu.length} Fragen dieses Namens '
              'neu (${neu.join(", ")}) -- nicht zurückgelesen (verified: false). Mit fragen_lesen die Sammlung '
              'neu lesen und die richtige mit frage_lesen prüfen.',
          false,
          false,
        );
      }
      zurueck = Formularziel.frage(u.ziel.cmid!, neu.single);
    }
    final g = await formularLesenOhneSperre(moodle, zurueck, arbeitsordner);
    final probe = await zuruecklesen(
      g,
      felder: u.felder,
      dateien: {for (final n in u.neu) n: u.dateien[n]!},
      bereiche: const {},
      einstellungen: u.gesetzt,
      name: name,
      wieEditor: true,
    );
    return (
      [
        'Laut Lehrkraft im Browser gespeichert: ${u.was} „${g.name}" (${zurueck.bezeichnung}${u.wo}).',
        'Felder: ${u.felder.keys.join(", ")}.',
        probe.text,
        if (!probe.ok) 'Moodle zeigt nicht den übergebenen Stand: Die Lehrkraft hat vermutlich nicht oder anders gespeichert.',
        'Der Ordner ${g.ordner} zeigt jetzt den Stand in Moodle.',
      ].join('\n'),
      probe.ok,
      !probe.ok,
    );
  }

  // Gespeichert wird im Browser, und das kann dauern: Klickt die Lehrkraft,
  // während der Schutzdienst noch prüft, zeigt Moodle den alten Stand
  // (gemessen am Buchkapitel, am Abschnitt erst beim dritten Blick). Dann
  // noch einmal fragen statt aufzugeben, so oft die Lehrkraft will: Sie
  // beendet es mit „Lassen", und das Zeitlimit des Clients beendet es
  // ohnehin (Freigaben.mitAbbruch).
  for (var mal = 0; ; mal++) {
    await neueAblegen();
    if (!await freigaben.anfragen(bitte(nochmal: mal > 0))) {
      return (
        '${e.meldung}\nDie Lehrkraft hat es gelassen oder nicht innerhalb der Frist erledigt. '
            'Der Ordner ist unverändert. Vor einem neuen Versuch frisch lesen: Sie kann trotzdem gespeichert haben.',
        false,
      );
    }
    final (text, ok, nochmal) = await pruefen();
    if (ok || !nochmal) return (text, ok);
  }
}
