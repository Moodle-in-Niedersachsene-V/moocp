// Der Weg von einem im Quelltext eingebundenen Namen zu einer Datei im
// Ordner dateien/. Der Name steht in der Adresse (`@@PLUGINFILE@@/<name>`) und
// kommt damit aus Text, den die KI schreibt; `dateiname` entschlüsselt ihn
// erst nach dem Trennen an `/`, aus `..%2F..%2Fx` wird also `../../x`. Wer
// daraus einen Pfad baut, läse Dateien außerhalb des Arbeitsordners und
// lüde sie nach Moodle hoch (A2). Darum geht jeder Name, der zu einem lokalen
// Pfad wird, durch [lokaleDatei].

import 'dart:io';

import 'package:path/path.dart' as p;

import 'moodle_zugang.dart';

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

/// Ob [name] ein einfacher Dateiname ist: nicht leer, nicht `.` oder `..`,
/// ohne Trennzeichen, ohne `:` (Laufwerk, alternativer Datenstrom) und ohne
/// Steuerzeichen.
bool istEinfacherDateiname(String name) {
  if (name.isEmpty || name == '.' || name == '..') return false;
  for (final c in name.runes) {
    if (c < 0x20 || c == 0x7f || c == 0x2f || c == 0x5c || c == 0x3a) return false;
  }
  return true;
}

MoodleFehler _abgelehnt(String name) => MoodleFehler(
  'Abgebrochen, nichts geschrieben: „${name.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '?')}“ ist kein einfacher Dateiname in dateien/ -- '
  'Pfadangaben wie ../ oder Laufwerke sind gesperrt. '
  'Die Datei unter einem einfachen Namen in dateien/ ablegen und so einbinden.',
);

/// Ob [relativ] (Teile mit `/` getrennt, etwa `bereiche/files/unter/name.pdf`)
/// nur aus einfachen Namen besteht ([istEinfacherDateiname]). Leere Teile
/// (doppelte oder führende `/`) zählen nicht. Für Namen, die aus Moodle oder
/// einer Sicherungsdatei kommen: Auch sie sind Daten (A7) und dürfen nicht
/// aus dem Ordner führen, in den die App schreibt.
bool istEinfacherPfad(String relativ) {
  final teile = relativ.split('/').where((t) => t.isNotEmpty).toList();
  return teile.isNotEmpty && teile.every(istEinfacherDateiname);
}

/// Der Pfad [relativ] unter [wurzel], wenn er nur aus einfachen Namen besteht
/// und in [wurzel] bleibt; sonst [MoodleFehler], bevor gelesen oder geschrieben
/// wird.
String lokalerPfad(String wurzel, String relativ) {
  MoodleFehler abgelehnt() => MoodleFehler(
      'Abgebrochen, nichts geschrieben: „${relativ.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '?')}“ ist kein Pfad aus '
      'einfachen Namen -- die App liest und schreibt nur innerhalb ihres Ordners.');
  if (!istEinfacherPfad(relativ)) throw abgelehnt();
  final pfad = p.normalize(p.joinAll([wurzel, ...relativ.split('/').where((t) => t.isNotEmpty)]));
  if (!p.isWithin(p.normalize(wurzel), pfad)) throw abgelehnt();
  return pfad;
}

/// Der Pfad der Datei [name] im Ordner [ordner] (etwa `<quelle>/dateien`).
/// Wirft [MoodleFehler], bevor etwas an Moodle geht, wenn der Name kein
/// einfacher Dateiname ist oder die Datei -- auch über eine Verknüpfung --
/// außerhalb von [ordner] läge. Die Datei muss nicht existieren.
String lokaleDatei(String ordner, String name) {
  if (!istEinfacherDateiname(name)) throw _abgelehnt(name);
  final pfad = p.normalize(p.join(ordner, name));
  if (!p.isWithin(p.normalize(ordner), pfad)) throw _abgelehnt(name);
  if (FileSystemEntity.typeSync(pfad, followLinks: false) != FileSystemEntityType.notFound ||
      Link(pfad).existsSync()) {
    final echt = echterPfad(pfad);
    if (!p.isWithin(echterPfad(ordner), echt)) throw _abgelehnt(name);
  }
  return pfad;
}
