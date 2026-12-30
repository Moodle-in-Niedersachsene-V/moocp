// Rückleseprobe, Quellordner lesen und Formular füllen für Moodle-Schreibwerkzeuge.

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../codewarnung.dart';
import '../artbeschreibung/arten.dart' show artbeschreibung;
import '../codeausnahme.dart';
import '../elemente.dart';
import '../formeln.dart';
import '../formular.dart';
import '../lokale_datei.dart';
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';
import '../seb.dart';
import 'helfer.dart';
import 'transport.dart';

class Probe {
  final List<String> abweichend = [];
  final List<String> nichtGeprueft = [];
  int gleich = 0;
  int gesamt = 0;

  void pruefe(bool ok, String was) {
    gesamt++;
    if (ok) {
      gleich++;
    } else {
      abweichend.add(was);
    }
  }

  bool get ok => abweichend.isEmpty;
  String get text =>
      'Rückleseprobe (verified: $ok): $gleich von $gesamt Prüfungen gleich'
      '${abweichend.isEmpty ? '' : ' -- ABWEICHEND: ${abweichend.join("; ")}'}';
}

/// Schmale Sicht auf ein aus Moodle gelesenes Formular für [zuruecklesen],
/// damit der Formular-Transport nicht von `formular_lesen.dart` abhängt.
abstract interface class GelesenerStand {
  String? get name;
  String get ordner;
  Iterable<({String feld, String html})> get textFelder;
  Iterable<({String feld, Iterable<String> dateipfade})> get bereichsPfade;
  List<Einstellung> get einstellungen;
}

Future<Probe> zuruecklesen(
  GelesenerStand g, {
  required Map<String, String> felder,
  required Map<String, List<int>> dateien,
  required Map<String, Map<String, List<int>>> bereiche,
  required List<Gesetzt> einstellungen,
  String? name,
  bool wieEditor = false,
}) async {
  final probe = Probe();
  // [wieEditor]: Die Lehrkraft hat im Browser gespeichert, und dessen Editor
  // schreibt Gleichwertiges anders auf (wieImEditor).
  // Abschließender Leerraum (insbesondere ein Zeilenumbruch am Dateiende) wird
  // beim Vergleich ignoriert: Moodle kürzt ihn bei Fragen (questiontext u. a.)
  // beim Speichern, während Aktivitäten ihn teils behalten; für HTML hat er
  // keine Bedeutung.
  final vergleich = wieEditor
      ? wieImEditor
      : (String s) => normalisiert(s).trimRight();
  if (name != null) {
    probe.pruefe(
      nameNormal(g.name ?? '') == nameNormal(name),
      'Name (gelesen „${g.name}")',
    );
  }
  for (final e in felder.entries) {
    final gelesen =
        g.textFelder.where((x) => x.feld == e.key).firstOrNull?.html ?? '';
    probe.pruefe(
      vergleich(gelesen) == vergleich(e.value),
      'Quelltext ${e.key}',
    );
  }
  for (final e in dateien.entries) {
    final f = File(p.join(g.ordner, 'dateien', e.key));
    probe.pruefe(
      await f.exists() && gleicheBytes(await f.readAsBytes(), e.value),
      'Datei ${e.key}',
    );
  }
  for (final b in bereiche.entries) {
    for (final d in b.value.entries) {
      final f = File(
        p.joinAll([
          g.ordner,
          'bereiche',
          b.key,
          ...d.key.split('/').where((s) => s.isNotEmpty),
        ]),
      );
      probe.pruefe(
        await f.exists() && gleicheBytes(await f.readAsBytes(), d.value),
        'bereiche/${b.key}${d.key}',
      );
    }
    final gelesen = g.bereichsPfade.where((x) => x.feld == b.key).firstOrNull;
    final zuviel =
        gelesen?.dateipfade.where((k) => !b.value.containsKey(k)).toList() ??
        const [];
    probe.pruefe(
      zuviel.isEmpty,
      'bereiche/${b.key}: zusätzlich ${zuviel.join(", ")}',
    );
  }
  for (final s in einstellungen) {
    final gelesen = g.einstellungen.where((e) => e.schluessel == s.schluessel).firstOrNull;
    final w = gelesen?.wert ?? '';
    probe.pruefe(
      gelesen != null &&
          (s.auswahlwert != null ? gelesen.auswahlwert == s.auswahlwert : s.angekommen(w)),
      'Einstellung ${s.label} (erwartet ${s.nachher.isEmpty ? '(leer)' : s.nachher}, gelesen $w)',
    );
  }
  return probe;
}

/// Die Art mit einer Paketdatei: [dateien] („/name“) ist genau eine davon.
void paketPruefen(String typ, Map<String, List<int>> dateien) {
  final paket = artbeschreibung(typ)!.paket!;
  final namen = dateien.keys.toList();
  if (namen.length != 1 || namen.single.lastIndexOf('/') != 0 || !namen.single.toLowerCase().endsWith(paket.endung)) {
    throw MoodleFehler('${typName(typ)}: In bereiche/${paket.feld}/ muss genau eine ${paket.endung}-Datei liegen '
        '(dort: ${namen.isEmpty ? 'keine' : namen.join(', ')}). Nichts geschrieben.');
  }
}

CodeBefund paketBefund(String pfad, String ordner) =>
    CodeBefund(CodeRegel.lernpaket, '$pfad: Lernpaket (ZIP) mit Code', ordner: ordner);

/// Liest den Inhalt eines Quellordners für ein neues Objekt und prüft, dass
/// jede eingebundene Datei da ist. Elementdateien bekommen dabei [kopf]
/// (elemente.dart). Code und Elemente, die gegen die Regeln für Code und
/// Elemente (E22) verstoßen, gehen einmal an [codeSchranke]: Ohne Codeausnahme
/// bricht sie ab, bevor etwas an Moodle geht.
Future<({
  Map<String, String> felder,
  Map<String, Map<String, List<int>>> bereiche,
  Map<String, List<int>> dateien,
})>
quelleLesen(String? quelle, {required String kopf, String? modul, String? workingFolder}) async {
  if (quelle == null) {
    return (felder: <String, String>{}, bereiche: <String, Map<String, List<int>>>{}, dateien: <String, List<int>>{});
  }
  final felder = felderIn(quelle);
  formelnPruefen(felder);
  final ordnerName = p.basename(quelle);
  final befunde = [
    ...codeImTextBefunde(felder, ort: (k) => '$ordnerName/$k.html', ordner: ordnerName, modul: modul),
  ];
  // Code a package brings along is a finding too (E43); a wrong file is refused
  // before anyone is asked.
  if (artbeschreibung(modul)?.paket case final paket? when paket.mitCode) {
    final dateien = bereicheIn(quelle, workingFolder: workingFolder)[paket.feld] ?? const <String, List<int>>{};
    paketPruefen(modul!, dateien);
    befunde.add(paketBefund('$ordnerName/bereiche/${paket.feld}${dateien.keys.single}', ordnerName));
  }
  final fehlend = {
    for (final h in felder.values)
      for (final n in eingebunden(h))
        if (!File(lokaleDatei(p.join(quelle, 'dateien'), n)).existsSync()) n,
  };
  if (fehlend.isNotEmpty) {
    throw MoodleFehler(
      'Im Quelltext eingebunden, aber nicht in dateien/: ${fehlend.join(", ")}',
    );
  }
  befunde.addAll(elementeVorbereiten(quelle, felder, kopf));
  final dateien = {
    for (final h in felder.values)
      for (final n in eingebunden(h))
        n: File(lokaleDatei(p.join(quelle, 'dateien'), n)).readAsBytesSync(),
  };
  final bereiche = bereicheIn(quelle, workingFolder: workingFolder);
  final elemente = {
    for (final h in felder.values)
      for (final r in elementRahmen(h)) r.datei,
  };
  befunde.addAll(dateienBefunde({
    for (final e in dateien.entries)
      if (!elemente.contains(e.key)) '$ordnerName/dateien/${e.key}': e.value,
    for (final b in bereiche.entries)
      for (final d in b.value.entries) '$ordnerName/bereiche/${b.key}${d.key}': d.value,
  }, ordner: ordnerName));
  await codeSchranke(befunde, codeMeldung);
  return (felder: felder, bereiche: bereiche, dateien: dateien);
}

/// Füllt ein frisch geholtes Formular mit Einstellungen, Name, Editorfeldern
/// und Dateibereichen aus einem Quellordner. Einstellungen zuerst: Unbekanntes
/// bricht ab, bevor etwas hochgeladen ist. Liefert die geschriebenen Felder,
/// die gesetzten Einstellungen und je Dateibereich die Adressen im
/// Entwurfsbereich ([bereichSetzen]).
Future<(Map<String, String>, List<Gesetzt>, Map<String, Map<String, String>>)> formularFuellen(
  MoodleZugang moodle,
  Formular f, {
  Map<String, String> felder = const {},
  required Map<String, List<int>> dateien,
  Map<String, Map<String, List<int>>> bereiche = const {},
  Map<String, Object?> einstellungen = const {},
  String? name,
  String was = 'Formular',
}) async {
  gruppierungPruefen(f.form, einstellungen['groupingid'], f.kurs);
  final gesetzt = einstellungenSetzen(f.form, f.felder, einstellungen);
  if (name != null) nameSetzen(f.form, f.felder, name);
  sebPruefen(f.felder, bereiche.keys);
  final geschrieben = <String, String>{};
  for (final e in felder.entries) {
    if (!f.editoren.contains(e.key)) {
      if (e.value.trim().isEmpty) continue;
      throw MoodleFehler(
        'Feld ${e.key} gibt es in $was nicht (Felder: ${f.editoren.join(", ")}).',
      );
    }
    geschrieben[e.key] = await feldSetzen(
      moodle,
      f,
      e.key,
      e.value,
      const {},
      dateien: dateien,
      leer: true,
    );
  }
  final adressen = <String, Map<String, String>>{};
  for (final b in bereiche.entries) {
    adressen[b.key] = await bereichSetzen(moodle, f, BereichAenderung(b.key, b.value, const {}));
  }
  return (geschrieben, gesetzt, adressen);
}
