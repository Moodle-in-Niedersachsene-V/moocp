import 'dart:convert';
import 'dart:io';
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import '../formular.dart';
import '../formular_lesen.dart';
import '../fragen_xml.dart';
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';
import '../formular_transport.dart';

class Kategorie {
  Kategorie(this.wert, this.name, this.anzahl, this.tiefe);

  /// `<kategorieid>,<kontextid>` -- so will es das Import- und Exportformular.
  final String wert;
  final String name;
  final int anzahl;
  final int tiefe;
  int get id => int.parse(wert.split(',').first);
  int? get kontext => int.tryParse(wert.split(',').last);
}

/// Kategorien einer Sammlung. Die Auswahlliste des Importformulars ist die
/// zuverlässigste Quelle: Sie führt die Fragenanzahl mit.
Future<List<Kategorie>> kategorienLesen(MoodleZugang moodle, int sammlung) async {
  final r = await moodle.lesen('/question/bank/importquestions/import.php?cmid=$sammlung');
  if (r.status != 200) throw KeinZugriff('die Fragensammlung cmid $sammlung', r.status);
  final sel = html_parser.parse(r.text).querySelector('select[name="category"]');
  if (sel == null) {
    throw MoodleFehler('Keine Kategorieliste für cmid $sammlung. sammlung muss eine Fragensammlung auf der aktuell '
        'angesprochenen Instanz sein. Mit fragensammlungen auf dieser Instanz ermitteln; außerdem die '
        'Importberechtigung des in moocp angemeldeten Kontos prüfen. $kontoHinweis');
  }
  return [
    for (final o in sel.querySelectorAll('option'))
      () {
        final roh = o.text.replaceAll(' ', ' ');
        final tiefe = (roh.length - roh.trimLeft().length) ~/ 3;
        final text = roh.replaceAll(RegExp(r'\s+'), ' ').trim();
        final m = RegExp(r'^(.*?)\s*\((\d+)\)$').firstMatch(text);
        return Kategorie(o.attributes['value'] ?? '', m?.group(1) ?? text, int.tryParse(m?.group(2) ?? '') ?? 0, tiefe);
      }()
  ];
}

Kategorie kategorieWaehlen(List<Kategorie> alle, String? wunsch) {
  if (wunsch == null || wunsch.isEmpty) return alle.first;
  final k = alle.where((k) => k.wert == wunsch || '${k.id}' == wunsch || k.name == wunsch).toList();
  if (k.length != 1) {
    throw MoodleFehler('Kategorie „$wunsch" ${k.isEmpty ? 'gibt es nicht' : 'ist mehrdeutig'}. Vorhanden:\n'
        '${alle.map((k) => '  ${k.id} „${k.name}" (${k.anzahl})').join('\n')}');
  }
  return k.single;
}

/// Eine Kategorie als Moodle-XML exportieren.
Future<String> exportieren(MoodleZugang moodle, int sammlung, Kategorie k) async {
  final f = await formularHolen(moodle, '/question/bank/exportquestions/export.php?cmid=$sammlung');
  setze(f.felder, 'format', 'xml');
  setze(f.felder, 'category', k.wert);
  // Kategorie und Kontext NICHT in die Datei: Beim Import soll die Zielkategorie gelten.
  f.felder.removeWhere((e) => e.key == 'cattofile' || e.key == 'contexttofile');
  final felder = [...f.felder, const MapEntry('submitbutton', '1')];
  final antwort = await moodle.senden(f.aktion, felder);
  final ziel = moodle.umleitungsziel(antwort);
  String? link;
  if (ziel != null && ziel.path.contains('/pluginfile.php/')) {
    // Der Location-Kopf roh: linkPfad bildet ihn genauso ab wie umleitungsziel.
    // Den schon abgebildeten Moodle-Pfad noch einmal abzubilden, sperrte ihn
    // unter einem Basispfad als Adresse ohne Basispfad (E40).
    link = antwort.ort;
  } else {
    link = html_parser.parse(antwort.text).querySelector('a[href*="pluginfile.php"]')?.attributes['href'];
  }
  if (link == null) throw MoodleFehler('Kein Download in der Exportantwort -- Kategorie leer oder Recht fehlt?');
  // Der Link aus der Antwort geht über die Instanz (E40): sonst setzte lesen
  // den Basispfad vor einen, der ihn schon trägt, und eine fremde Adresse
  // würde auf die eigene Instanz umgedeutet. Fremdes wird gesperrt.
  final x = await moodle.lesen(linkPfad(antwort, link));
  if (!x.text.trimLeft().startsWith('<?xml')) throw MoodleFehler('Der Export lieferte kein XML.');
  return x.text;
}

/// Eine Kategorie einer Sammlung mit ihrem Pfad ([pfad]: Namen von oben nach unten), der Fragenzahl,
/// die Moodles Kategorieliste nennt ([Kategorie.anzahl]), und ihrem Export; [xml] ist bei einer leeren
/// Kategorie null. [exportiert] sind die Fragen, die der Export wirklich enthält.
typedef SammlungsKategorie = ({Kategorie kat, List<String> pfad, String? xml, int exportiert});

/// Liest alle Kategorien einer Sammlung samt Export, für die Sicherung vor dem Löschen der ganzen
/// Sammlung. Eine Frage, die in einem Test benutzt und „gelöscht" wurde, ist in Moodle nur verborgen
/// (auf Moodle 5.1 gemessen): Moodles Kategorieliste zählt sie nicht mit, und der Export der Kategorie
/// liefert sie nicht. Eine Kategorie mit Zahl 0 wird deshalb nicht angefragt und gilt als leer; verborgene
/// Fragen sind nie in der Sicherung. Moodle zerstört sie beim Löschen der Sammlung nicht, sondern verschiebt
/// sie nach kurzer Zeit in eine geteilte Fragensammlung des Kurses, die die Tests weiter benutzen (siehe
/// `_testsLesen` in kurs_aendern.dart). Scheitert der Export einer Kategorie mit Zahl über 0 (etwa weil
/// Moodle keinen Download nennt), bricht das Lesen ab; sie gilt nie stillschweigend als leer.
Future<List<SammlungsKategorie>> sammlungExportieren(MoodleZugang moodle, int sammlung) async {
  final kats = await kategorienLesen(moodle, sammlung);
  final namen = <String>[];
  final aus = <SammlungsKategorie>[];
  for (final k in kats) {
    // Die Einrückung der Liste ist die Tiefe: Der Pfad ist die Kette der Namen bis hierher.
    if (k.tiefe < namen.length) namen.removeRange(k.tiefe, namen.length);
    while (namen.length < k.tiefe) {
      namen.add('');
    }
    namen.add(k.name);
    final xml = k.anzahl == 0 ? null : await exportieren(moodle, sammlung, k);
    aus.add((
      kat: k,
      pfad: List.of(namen),
      xml: xml,
      exportiert: xml == null ? 0 : fragenAusXml(xml).length,
    ));
  }
  return aus;
}

String frageSammlungsOrdner(String arbeitsordner, int sammlung) => p.join(arbeitsordner, 'fragen-$sammlung');

// ---------------------------------------------------------------------------
// fragen_lesen
// ---------------------------------------------------------------------------

Future<String> fragenLesen(MoodleZugang moodle, String arbeitsordner,
    {required int sammlung, String? kategorie, bool alle = false, String? idnummer}) async {
  final kats = await kategorienLesen(moodle, sammlung);
  final ordner = frageSammlungsOrdner(arbeitsordner, sammlung);
  await Directory(ordner).create(recursive: true);
  final b = StringBuffer('Sammlung cmid $sammlung, Kategorien (id „Name" (Anzahl)):\n');
  for (final k in kats) {
    b.writeln('  ${'  ' * k.tiefe}${k.id} „${k.name}" (${k.anzahl})');
  }
  final ziel = alle ? kats.where((k) => k.anzahl > 0).toList() : [kategorieWaehlen(kats, kategorie)];
  final treffer = <(Kategorie, FrageKurz)>[];
  for (final k in ziel) {
    if (k.anzahl == 0) {
      b.writeln('\nKategorie „${k.name}" ist leer.');
      continue;
    }
    final xml = await exportieren(moodle, sammlung, k);
    final datei = File(p.join(ordner, 'kategorie-${k.id}.xml'));
    await datei.writeAsString(xml, encoding: utf8);
    final fragen = fragenAusXml(xml);
    if (idnummer != null) {
      treffer.addAll([for (final f in fragen) if (f.idnummer == idnummer) (k, f)]);
      continue;
    }
    b.writeln('\nKategorie „${k.name}" (${fragen.length} Fragen) -> ${datei.path}');
    for (final f in fragen) {
      b.writeln('  ${f.zeile()}');
    }
  }
  if (idnummer != null) {
    if (treffer.isEmpty) {
      b.writeln('\nSachnummer $idnummer: nicht gefunden${alle ? '' : ' in dieser Kategorie (alle: true sucht überall)'}.');
    } else if (treffer.length > 1) {
      // Mehrdeutigkeit wird gemeldet, nicht aufgelöst: Die falsche Frage zu
      // ändern ist teurer als eine Rückfrage.
      b.writeln('\nSachnummer $idnummer: MEHRDEUTIG, ${treffer.length} Fragen -- nicht raten, nachfragen:');
      for (final (k, f) in treffer) {
        b.writeln('  in „${k.name}": ${f.zeile()}');
      }
    } else {
      final (k, f) = treffer.single;
      b.writeln('\nSachnummer $idnummer: in „${k.name}", aktuelle questionid ${f.id}\n  ${f.zeile()}\n'
          'Nach einer Änderung ist die questionid eine andere, die Sachnummer nicht.');
    }
  }
  b.writeln('\nEine Frage bearbeiten: frage_lesen(sammlung, frage_id), dann aendern.');
  return b.toString();
}

/// Die Fragen der Sammlung, je Eintrag die neueste Version: Nur sie führt der
/// Export einer Kategorie. Verborgene Fragen fehlen. Die Kategorie [zuerst]
/// kommt zuerst, damit eine Suche meist nach ihrem Export endet.
Stream<FrageKurz> neuesteFragen(MoodleZugang moodle, int sammlung, {int? zuerst}) async* {
  final alle = await kategorienLesen(moodle, sammlung);
  for (final k in [...alle.where((k) => k.id == zuerst), ...alle.where((k) => k.id != zuerst)]) {
    if (k.anzahl == 0) continue;
    for (final f in fragenAusXml(await exportieren(moodle, sammlung, k))) {
      yield f;
    }
  }
}

/// Die Nummern der Fragen namens [name] in der Sammlung, je Frage die der
/// neuesten Version: So viel führt der Export einer Kategorie. Gebraucht,
/// wenn nicht die App gespeichert hat, sondern die Lehrkraft im Browser
/// (_uebergeben, formular_schreiben.dart) -- dann fehlt die Umleitung, die
/// die neue Nummer nennt. Gefragt wird davor und danach: Speichern legt
/// immer eine neue Nummer an, und genau die kommt hinzu, mit oder ohne
/// Sachnummer, auch wenn es den Namen mehrfach gibt. Gesucht wird in allen
/// Kategorien: Das Bearbeitungsformular nennt die Kategorie nicht immer
/// (gemessen: gapselect ohne Feld category).
Future<Set<int>> fragenNamens(MoodleZugang moodle, {required int sammlung, required String name}) async => {
  await for (final f in neuesteFragen(moodle, sammlung))
    if (f.name == name && f.id != null) f.id!,
};

// ---------------------------------------------------------------------------
// frage_lesen
// ---------------------------------------------------------------------------

/// Die Sperre des Ordners umfasst das Lesen, das frage.xml-Schreiben und
/// damit auch die Zeit bis zum Ende des Lesens; sonst lösche ein Parallelaufruf den Ordner.
Future<String> frageLesen(MoodleZugang moodle, String arbeitsordner, {required int sammlung, required int frage}) {
  final ziel = Formularziel.frage(sammlung, frage);
  return ordnerSperre(ordnerSchluessel(ziel, arbeitsordner), () => _frageLesenOhneSperre(moodle, arbeitsordner, ziel, sammlung, frage));
}

Future<String> _frageLesenOhneSperre(
    MoodleZugang moodle, String arbeitsordner, Formularziel ziel, int sammlung, int frage) async {
  // Dazu die Frage als XML: vollständig, auch für Typen mit vielen Feldern.
  // Sie geht in den Stand vor dem Austausch, damit der Ergebnisordner nie ohne
  // sie veröffentlicht wird.
  var xmlHinweis = '';
  final g = await formularLesenOhneSperre(moodle, ziel, arbeitsordner,
      vorVeroeffentlichung: (stand, g) => _frageXmlLegen(moodle, stand, g, sammlung, frage, (h) => xmlHinweis = h));
  final z = g.zusammenfassung();
  return '$z\n${xmlHinweis}Speichern erzeugt eine NEUE Version mit neuer questionid; Tests mit '
      '„neueste Version" nutzen sie sofort. Strukturänderungen desselben Typs (andere Antwortzahl, neue Lücken) '
      'gehen über fragen_version_importieren mit bearbeitetem XML. Nur bei Typwechsel oder fehlendem '
      'Versionsimport-Plugin frage_ersetzen verwenden; dabei geht der gemeinsame Verlauf verloren.';
}

Future<void> _frageXmlLegen(
    MoodleZugang moodle, String stand, FormularGelesen g, int sammlung, int frage, void Function(String) hinweis) async {
  var xmlHinweis = '';
  try {
    final s = await moodle.sesskey();
    final r = await moodle.lesen('/question/bank/exporttoxml/exportone.php?id=$frage&cmid=$sammlung&sesskey=$s');
    var xml = r.text;
    if (!xml.trimLeft().startsWith('<?xml')) {
      final link = html_parser.parse(xml).querySelector('a[href*="pluginfile.php"]')?.attributes['href'];
      // Über die Instanz (E40); eine fremde Adresse sperrt, die Frage wird
      // trotzdem gelesen, nur ohne frage.xml.
      xml = link == null ? '' : (await moodle.lesen(linkPfad(r, link))).text;
    }
    if (xml.trimLeft().startsWith('<?xml')) {
      await File(p.join(stand, 'frage.xml')).writeAsString(xml, encoding: utf8);
      // Der Einzelexport lässt die Datensätze einer berechneten Frage weg
      // (gemessen: calculated mit geteilten Datensätzen); vollständig stehen
      // sie im Export ihrer Kategorie.
      xmlHinweis = 'Die Frage als Moodle-XML (nur zum Lesen): frage.xml'
          '${g.modul == 'calculated' ? ' -- ohne ihre Datensätze; vollständig im Export ihrer Kategorie (fragen_lesen)' : ''}\n';
    }
  } on AnfrageGesperrt catch (x) {
    // Eigener Hinweis: Hier wurde nichts abgerufen, der Export ist nicht
    // gescheitert. Die Meldung nennt weder Pfad noch Werte (E11).
    xmlHinweis = 'Einzelexport nicht abgerufen: ${x.meldung}\n';
  } on MoodleFehler catch (x) {
    xmlHinweis = 'Einzelexport nicht möglich (${x.meldung}).\n';
  }
  hinweis(xmlHinweis);
}
