// Der Weg von einem im Quelltext eingebundenen Namen zu einer Datei im
// Ordner dateien/. Der Name steht in der Adresse (`@@PLUGINFILE@@/<name>`) und
// kommt damit aus Text, den die KI schreibt; `dateiname` entschlüsselt ihn
// erst nach dem Trennen an `/`, aus `..%2F..%2Fx` wird also `../../x`. Wer
// daraus einen Pfad baut, läse Dateien außerhalb des Arbeitsordners und
// lüde sie nach Moodle hoch (A2). Darum geht jeder Name, der zu einem lokalen
// Pfad wird, durch [lokaleDatei].

import 'dart:io';

import 'package:path/path.dart' as p;

import 'moodle_antwort.dart';

/// Ein Pfad so, wie Windows ihn selbst schreibt: Kurznamen ausgeschrieben
/// (%TEMP% steht auf manchen Rechnern als C:\Users\LEHRKR~1\…), Verknüpfungen
/// und Junctions aufgelöst. Sonst lehnte der Textvergleich in
/// imArbeitsordner denselben Ordner in anderer Schreibweise ab -- und ließe
/// umgekehrt über eine Junction im Arbeitsordner Dateien von außerhalb
/// hochladen. Aufgelöst wird der längste vorhandene Anfang; was es noch
/// nicht gibt, bleibt als Text dahinter stehen.
String echterPfad(String pfad) {
  final rest = <String>[];
  var d = p.normalize(p.absolute(pfad));
  while (true) {
    try {
      return p.joinAll([File(d).resolveSymbolicLinksSync(), ...rest.reversed]);
    } on FileSystemException {
      final oben = p.dirname(d);
      if (oben == d) return p.normalize(p.absolute(pfad));
      rest.add(p.basename(d));
      d = oben;
    }
  }
}

/// Namen, die Windows als Gerät liest, auch mit Endung (`NUL.txt`).
final RegExp _windowsGeraet = RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$', caseSensitive: false);

/// Ob [name] ein einfacher Dateiname ist: nicht leer, nicht `.` oder `..`,
/// ohne Trennzeichen, ohne `:` (Laufwerk, alternativer Datenstrom; Moodle
/// entfernt es aus Dateinamen ohnehin) und ohne Steuerzeichen. Unter Windows
/// ([windows], Vorgabe: dieses System) zusätzlich ohne `< > " | ? *`, ohne
/// Gerätenamen (`CON`, `NUL.txt`, `COM1` …) und ohne `.` oder Leerzeichen am Ende.
bool istEinfacherDateiname(String name, {bool? windows}) {
  if (name.isEmpty || name == '.' || name == '..') return false;
  for (final c in name.runes) {
    if (c < 0x20 || c == 0x7f || c == 0x2f || c == 0x5c || c == 0x3a) return false;
  }
  if (windows ?? Platform.isWindows) {
    if (name.runes.any((c) => '<>"|?*'.runes.contains(c))) return false;
    if (name.endsWith('.') || name.endsWith(' ')) return false;
    if (_windowsGeraet.hasMatch(name.split('.').first.trimRight())) return false;
  }
  return true;
}

/// Ein Name so, dass er in einer Meldung steht: Steuerzeichen werden `?`.
String _fuerMeldung(String name) => name.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '?');

MoodleFehler _abgelehnt(String name) => MoodleFehler(
  'Abgebrochen, nichts geschrieben: „${_fuerMeldung(name)}“ ist kein einfacher Dateiname in dateien/ -- '
  'Pfadangaben wie ../ oder Laufwerke sind gesperrt. '
  'Die Datei unter einem einfachen Namen in dateien/ ablegen und so einbinden.',
);

/// Ob [relativ] (Teile mit `/` getrennt, etwa `bereiche/files/unter/name.pdf`)
/// nur aus einfachen Namen besteht ([istEinfacherDateiname]). Leere Teile
/// (doppelte oder führende `/`) zählen nicht. Für Namen, die aus Moodle oder
/// einer Sicherungsdatei kommen: Auch sie sind Daten (A7) und dürfen nicht
/// aus dem Ordner führen, in den die App schreibt.
bool istEinfacherPfad(String relativ, {bool? windows}) {
  final teile = relativ.split('/').where((t) => t.isNotEmpty).toList();
  return teile.isNotEmpty && teile.every((t) => istEinfacherDateiname(t, windows: windows));
}

/// Ob [teile] unter [grundlage] nirgends über eine Verknüpfung oder Junction
/// laufen. [grundlage] selbst gilt als vertrauenswürdig (die Aufrufer lösen
/// sie über imArbeitsordner auf): Der echte Pfad des Ganzen muss genau der
/// echte Pfad von [grundlage] plus [teile] sein (Groß- und Kleinschreibung
/// und Kurznamen gleicht [p.equals] unter Windows aus). Eine Verknüpfung ins
/// Leere löst echterPfad nicht auf; sie fällt in der Einzelprüfung auf.
bool _ohneVerknuepfung(String grundlage, List<String> teile) {
  var pfad = p.normalize(p.absolute(grundlage));
  for (final t in teile) {
    pfad = p.join(pfad, t);
    if (FileSystemEntity.isLinkSync(pfad)) return false;
  }
  return p.equals(echterPfad(pfad), p.joinAll([echterPfad(grundlage), ...teile]));
}

/// Der Pfad [relativ] unter [wurzel], wenn er nur aus einfachen Namen besteht,
/// in [wurzel] bleibt und kein vorhandener Teil darunter eine Verknüpfung ist;
/// sonst [MoodleFehler], bevor gelesen oder geschrieben wird.
String lokalerPfad(String wurzel, String relativ, {bool? windows}) {
  MoodleFehler abgelehnt() => MoodleFehler(
      'Abgebrochen, nichts geschrieben: „${_fuerMeldung(relativ)}“ ist kein Pfad aus '
      'einfachen Namen -- die App liest und schreibt nur innerhalb ihres Ordners, ohne Verknüpfungen.');
  if (!istEinfacherPfad(relativ, windows: windows)) throw abgelehnt();
  final teile = relativ.split('/').where((t) => t.isNotEmpty).toList();
  final pfad = p.normalize(p.joinAll([wurzel, ...teile]));
  if (!p.isWithin(p.normalize(wurzel), pfad) || !_ohneVerknuepfung(wurzel, teile)) throw abgelehnt();
  return pfad;
}

/// Der Pfad der Datei [name] im Ordner [ordner] (etwa `<quelle>/dateien`).
/// Wirft [MoodleFehler], bevor etwas an Moodle geht, wenn der Name kein
/// einfacher Dateiname ist oder die Datei -- auch über eine Verknüpfung, die
/// [ordner] selbst oder die Datei ist -- außerhalb von [ordner] läge. Die
/// Datei muss nicht existieren. Der Elternordner von [ordner] gilt als
/// aufgelöst (imArbeitsordner).
String lokaleDatei(String ordner, String name, {bool? windows}) {
  if (!istEinfacherDateiname(name, windows: windows)) throw _abgelehnt(name);
  final ordnerNorm = p.normalize(ordner);
  final pfad = p.normalize(p.join(ordnerNorm, name));
  if (!p.isWithin(ordnerNorm, pfad) ||
      !_ohneVerknuepfung(p.dirname(ordnerNorm), [p.basename(ordnerNorm), name])) {
    throw _abgelehnt(name);
  }
  return pfad;
}
