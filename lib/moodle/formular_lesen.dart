// Ein Moodle-Bearbeitungsformular vollständig in einen Ordner lesen: eine
// Aktivität, einen Abschnitt, ein Buchkapitel, eine Frage. Werkzeuge
// aktivitaet_lesen, abschnitt_lesen, buch_lesen, frage_lesen.
//
// Gelesen wird das Bearbeitungsformular, nicht die Ansichtsseite. Nur dort
// steht der GESPEICHERTE Quelltext -- genau der, der beim Bearbeiten
// zurückgeschrieben wird. Die Ansichtsseite zeigt die aufbereitete Version
// (Filter angewendet, Adressen umgeschrieben); wer die zurückspeichert,
// verändert die Seite unbemerkt.
//
// Ergebnis im Arbeitsordner, Unterordner je nach Ziel (cm-<cmid>,
// abschnitt-<id>, buch-<cmid>/kapitel-<id>, frage-<id>):
//   <feld>.html           der gespeicherte Quelltext, unverändert
//   dateien/<name>        jede referenzierte Datei, Byte für Byte
//   bereiche/<feld>/      die Dateien jedes Dateibereichs, mit Unterordnern
//                         (Zusätzliche Dateien einer Aufgabe, Inhalt eines
//                         Verzeichnisses, Datei einer Dateiressource)
//   einstellungen.json    alle Einstellungen des Formulars, lesbar
//                         (formular.dart); die wichtigen stehen in der Übersicht
//   uebersicht.json       was wo liegt, dazu die Auswertung (auswertung.dart)
//   .stand/               dasselbe noch einmal, unangetastet: der Stand beim
//                         Lesen. Bearbeitet wird <feld>.html und dateien/;
//                         aendern vergleicht gegen .stand, um zu erkennen, was
//                         sich geändert hat -- und ob Moodle seit dem Lesen
//                         von jemand anderem geändert wurde.
//   .stand/ziel.json      welches Formular das ist; daran erkennt aendern,
//                         wohin zurückgeschrieben wird
//   .stand/formular.html  das Formular selbst (ohne Kopfzeile; sesskey
//                         unkenntlich)
//   .stand/dateibereiche.json  die Dateibereiche des Formulars, ohne
//                         Personenfelder
//
// Die Adressen im Quelltext zeigen auf einen Entwurfsbereich, den Moodle bei
// jedem Abruf des Formulars neu anlegt. Beim Zurückschreiben werden die
// Dateien deshalb über ihren NAMEN zugeordnet, nicht über die Adresse.
//
// Zurück ans Modell geht nicht nur, was wo liegt, sondern eine Übersicht
// dessen, was darauf steht: Gliederung, Bilder mit Alternativtext und
// Beschriftungen, Verweise mit dem Titel des Ziels, Befunde nach den Regeln
// der Skills. So muss für einen Auftrag nur geöffnet werden, was er betrifft.

import '../avatar/avatar_data.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import 'artbeschreibung/arten.dart'
    show Aendern, artbeschreibung, gemeinsam, gemeinsameMuster, offeneInhaltsfelder, wirkungVon;
import 'auswertung.dart';
import 'elemente.dart' show Feldart, textToCheck;
import 'formular.dart';
import 'formular_schreiben.dart' show linkPfad;
import 'geheimfelder.dart';
import 'gruppen_ausgabe.dart';
import 'kurs.dart';
import 'lernlandkarte.dart';
import 'lokale_datei.dart';
import 'moodle_zugang.dart';
import 'profilfeld_werte.dart';
import 'sperrliste.dart';

/// Welche Art Objekt ein [Formularziel] benennt. [inhalt], [gruppierungen],
/// [stackVarianten], [kurs], [notenstufen], [kursbadges] und [kursblock] haben kein Formular, das sich zurücklesen ließe:
/// Sie sind nur Kennungen für die Sperre eines Schreibvorgangs (E37). Eine ältere
/// Version kennt sie nicht und übergeht solche Datensätze als beschädigt, die
/// Sperre wirkt und erscheint dort also nicht (nach E39 hinnehmbar).
enum Zielart { aktivitaet, abschnitt, buchkapitel, frage, kategorie, inhalt, gruppierungen, stackVarianten, kurs, forumAntwort, filter, notenstufen, kursbadges, kursblock }

/// The kind of the fields in the form of [ziel]; [questionType]: its `qtype`.
Feldart fieldKind(Formularziel ziel, String? questionType) =>
    ziel.art == Zielart.frage ? Feldart.ofQuestion(questionType) : Feldart.kursinhalt;

/// Ein Moodle-Formular, das die App lesen und zurückschreiben kann, oder ein
/// anderes Objekt, an dem ein Schreibvorgang steht.
class Formularziel {
  const Formularziel(this.art, this.id, {this.cmid});

  final Zielart art;

  /// cmid, sectionid, chapterid, questionid oder (bei Gruppierungen) courseid.
  final int id;

  /// Das Buch bzw. die Fragensammlung, zu der ein Kapitel, eine Frage oder ihre
  /// Varianten gehören.
  final int? cmid;

  factory Formularziel.aktivitaet(int cmid) =>
      Formularziel(Zielart.aktivitaet, cmid);
  factory Formularziel.abschnitt(int sectionid) =>
      Formularziel(Zielart.abschnitt, sectionid);
  factory Formularziel.buchkapitel(int buch, int kapitel) =>
      Formularziel(Zielart.buchkapitel, kapitel, cmid: buch);
  factory Formularziel.frage(int sammlung, int frage) =>
      Formularziel(Zielart.frage, frage, cmid: sammlung);

  /// Eine Fragenkategorie der Sammlung [sammlung] (kategorie_aendern, E37).
  factory Formularziel.kategorie(int sammlung, int kategorie) =>
      Formularziel(Zielart.kategorie, kategorie, cmid: sammlung);

  /// Der Inhalt einer Aktivität (etwa Wikiseiten, Karten eines Boards, Fragen
  /// eines Tests), getrennt von ihrem Einstellungsformular.
  factory Formularziel.inhalt(int cmid) => Formularziel(Zielart.inhalt, cmid);

  /// Die Gruppierungen und Gruppen eines Kurses. Je Kurs, weil eine neue
  /// Gruppierung noch keine Nummer hat.
  factory Formularziel.gruppierungen(int kurs) =>
      Formularziel(Zielart.gruppierungen, kurs);

  /// Die eingesetzten Varianten einer STACK-Frage der Sammlung [sammlung].
  factory Formularziel.stackVarianten(int sammlung, int frage) =>
      Formularziel(Zielart.stackVarianten, frage, cmid: sammlung);

  /// Die Struktur eines Kurses (Anlegen, Verschieben, Löschen im Kurs). Je Kurs,
  /// weil neu Angelegtes noch keine Nummer hat und Strukturänderungen mehrere
  /// Stellen betreffen können.
  factory Formularziel.kurs(int kurs) => Formularziel(Zielart.kurs, kurs);

  /// Forum replies lock the parent post without reading its contents.
  factory Formularziel.forumAntwort(int post) => Formularziel(Zielart.forumAntwort, post);

  /// Die Textfilter eines Kurses oder ([cmid]) einer Aktivität darin (filter_setzen). Je Kontext, damit ein
  /// unklarer Ausgang nur diesen sperrt.
  factory Formularziel.filter(int kurs, [int? cmid]) => Formularziel(Zielart.filter, kurs, cmid: cmid);

  /// The letter steps of a course (notenstufen_setzen).
  factory Formularziel.notenstufen(int kurs) => Formularziel(Zielart.notenstufen, kurs);

  /// The badges of a course (kursbadge_anlegen): a new badge has no number yet.
  factory Formularziel.kursbadges(int kurs) => Formularziel(Zielart.kursbadges, kurs);

  /// The blocks of a course (kursblock_setzen, kursblock_entfernen).
  factory Formularziel.kursblock(int kurs) => Formularziel(Zielart.kursblock, kurs);

  /// Ob sich der Stand über [formularLesen] unter [adresse] zurücklesen lässt.
  bool get hatFormular => switch (art) {
    Zielart.aktivitaet || Zielart.abschnitt || Zielart.buchkapitel || Zielart.frage || Zielart.kategorie => true,
    Zielart.inhalt || Zielart.gruppierungen || Zielart.stackVarianten || Zielart.kurs || Zielart.forumAntwort || Zielart.filter || Zielart.notenstufen || Zielart.kursbadges || Zielart.kursblock => false,
  };

  /// Wo das Formular abgerufen wird; ohne [hatFormular] nur eine Kennung.
  String get adresse => switch (art) {
    Zielart.aktivitaet => '/course/modedit.php?update=$id',
    Zielart.abschnitt => '/course/editsection.php?id=$id',
    Zielart.buchkapitel => '/mod/book/edit.php?cmid=$cmid&id=$id',
    Zielart.frage =>
      '/question/bank/editquestion/question.php?cmid=$cmid&id=$id',
    // Nur eine Kennung für den Schreibvorgang (E37): Die Kategorie wird über
    // ein dynamisches Formular gelesen, nicht über eine Adresse abgerufen.
    Zielart.kategorie =>
      '/question/bank/managecategories/category.php?cmid=$cmid&categoryid=$id',
    // Keine Pfade: So kann keine dieser Kennungen mit dem Formular einer
    // Aktivität zusammenfallen oder versehentlich angefragt werden.
    Zielart.inhalt => 'inhalt:cmid=$id',
    Zielart.gruppierungen => 'gruppierungen:course=$id',
    Zielart.stackVarianten => 'stack-varianten:cmid=$cmid&questionid=$id',
    Zielart.kurs => 'kurs:course=$id',
    Zielart.forumAntwort => 'forum-antwort:post=$id',
    Zielart.filter => cmid == null ? 'filter:course=$id' : 'filter:course=$id&cmid=$cmid',
    Zielart.notenstufen => 'notenstufen:course=$id',
    Zielart.kursbadges => 'kursbadges:course=$id',
    Zielart.kursblock => 'kursblock:course=$id',
  };

  /// Unterordner im Arbeitsordner.
  String get ordnerName => switch (art) {
    Zielart.aktivitaet => 'cm-$id',
    Zielart.abschnitt => 'abschnitt-$id',
    Zielart.buchkapitel => p.join('buch-$cmid', 'kapitel-$id'),
    Zielart.frage => 'frage-$id',
    Zielart.kategorie => 'kategorie-$id',
    Zielart.inhalt => 'inhalt-$id',
    Zielart.gruppierungen => 'gruppierungen-$id',
    Zielart.stackVarianten => 'stack-varianten-$id',
    Zielart.kurs => 'kurs-$id',
    Zielart.forumAntwort => 'forum-antwort-$id',
    Zielart.filter => cmid == null ? 'filter-$id' : 'filter-$id-$cmid',
    Zielart.notenstufen => 'notenstufen-$id',
    Zielart.kursbadges => 'kursbadges-$id',
    Zielart.kursblock => 'kursblock-$id',
  };

  String get bezeichnung => switch (art) {
    Zielart.aktivitaet => 'cmid $id',
    Zielart.abschnitt => 'Abschnitt (id $id)',
    Zielart.buchkapitel => 'Kapitel $id im Buch cmid $cmid',
    Zielart.frage => 'Frage $id (Sammlung cmid $cmid)',
    Zielart.kategorie => 'Kategorie $id (Sammlung cmid $cmid)',
    Zielart.inhalt => 'Inhalt der Aktivität cmid $id',
    Zielart.gruppierungen => 'Gruppierungen im Kurs $id',
    Zielart.stackVarianten => 'STACK-Varianten der Frage $id (Sammlung cmid $cmid)',
    Zielart.kurs => 'Kurs $id',
    Zielart.forumAntwort => 'Antwort auf Forumsbeitrag $id',
    Zielart.filter => cmid == null ? 'Textfilter in Kurs $id' : 'Textfilter in Aktivität $cmid (Kurs $id)',
    Zielart.notenstufen => 'Notenstufen in Kurs $id',
    Zielart.kursbadges => 'Kursbadges in Kurs $id',
    Zielart.kursblock => 'Kursblöcke in Kurs $id',
  };

  Map<String, Object?> toJson() => {
    'art': art.name,
    'id': id,
    if (cmid != null) 'cmid': cmid,
  };

  static Formularziel ausJson(Map j) {
    final art = Zielart.values.byName('${j['art']}');
    final id = (j['id'] as num).toInt();
    final cmid = (j['cmid'] as num?)?.toInt();
    return Formularziel(art, id, cmid: cmid);
  }

  /// Liest .stand/ziel.json eines gelesenen Ordners.
  static Formularziel ausOrdner(String ordner) {
    final f = File(p.join(ordner, '.stand', 'ziel.json'));
    if (!f.existsSync()) {
      throw MoodleFehler(
        'In $ordner fehlt .stand/ziel.json -- ist das ein Ordner, den die App '
        'gelesen hat? Erst lesen, dann ändern.',
      );
    }
    return ausJson(jsonDecode(f.readAsStringSync()) as Map);
  }
}

class GelesenesFeld {
  GelesenesFeld(this.feld, this.html);
  final String feld;
  final String html;
}

class GeleseneDatei {
  GeleseneDatei(this.name, this.bytes, this.typ, this.felder);
  final String name;
  final int bytes;
  final String? typ;
  final Set<String> felder;
}

/// Ein Dateibereich des Formulars (Dateimanager), gelesen nach `bereiche/<feld>/`.
class Dateibereich {
  Dateibereich(this.feld, this.label);
  final String feld;
  final String label;

  /// Pfad im Bereich (etwa „/unterordner/a.pdf") -> Auswertung der Datei.
  final Map<String, Dateiinfo> dateien = {};
  final List<String> nichtGelesen = [];
}

/// Was aus der Seite eines Formulars stammt und kein Feld ist.
class Seitenangaben {
  Seitenangaben(this.kurs, this.kontext, this.upload);
  final int? kurs;
  final String? kontext;

  /// Nummer der Dateiquelle „Datei hochladen" (repository_ajax, repo_id).
  final String? upload;

  static Seitenangaben aus(String seite) {
    final cfg = RegExp(
      r'M\.cfg\s*=\s*(\{.*?\});',
      dotAll: true,
    ).firstMatch(seite);
    Map? m;
    try {
      m = cfg == null ? null : jsonDecode(cfg.group(1)!) as Map;
    } catch (_) {
      m = null;
    }
    final kurs = (m?['courseId'] as num?)?.toInt();
    final repo = RegExp(r'"id":"?(\d+)"?,[^{}]{0,400}?"type":"upload"')
        .firstMatch(seite)
        ?.group(1);
    return Seitenangaben(
      kurs != null && kurs > 1 ? kurs : null,
      m?['contextid']?.toString(),
      repo,
    );
  }
}

class FormularGelesen {
  FormularGelesen(
    this.ziel,
    this.kurs,
    this.name,
    this.modul,
    this.ordner,
    this.felder,
    this.dateien,
    this.fehlend,
    this.auswertungen,
    this.dateiinfo,
    this.hinweise, {
    this.einstellungen = const [],
    this.bereiche = const [],
    this.lernlandkarte,
    this.lernlandkarteTitel = const {},
    this.lernlandkarteZielstatus = const {},
    this.editorFormate = const {},
    this.mehrdeutigeAuswahl = const [],
    this.werte = const [],
  });
  final Formularziel ziel;

  /// Die Formularwerte roh, nur im Speicher für die Rückleseprobe: In
  /// `.stand/formular.html` sind persönliche Werte verborgen (A1).
  final List<MapEntry<String, String>> werte;
  final List<Einstellung> einstellungen;
  final List<Dateibereich> bereiche;
  final int? kurs;
  final String? name;

  /// Aktivitätstyp (page, assign …), bei Fragen der Fragetyp; sonst null.
  final String? modul;
  final String ordner;
  final List<GelesenesFeld> felder;
  final List<GeleseneDatei> dateien;
  final List<String> fehlend;
  final List<Feldauswertung> auswertungen;
  final Map<String, Dateiinfo> dateiinfo;

  /// Was bei der Auswertung nicht geklappt hat (etwa: Titel verlinkter
  /// Aktivitäten nicht abrufbar). Kein Fehler des Lesens.
  final List<String> hinweise;
  final Map<String, Object?>? lernlandkarte;
  final Map<int, (String, String)> lernlandkarteTitel;
  final Map<int, OrtVerknuepfung> lernlandkarteZielstatus;
  final Map<String, String> editorFormate;

  /// Auswahlfelder, deren Anzeigetext auf mehrere Optionen passt (Befund).
  final List<String> mehrdeutigeAuswahl;

  String zusammenfassung() {
    final b = StringBuffer()
      ..writeln(
        'Gelesen: ${name ?? "(ohne Namen)"} (${[if (modul != null) modul, ziel.bezeichnung, if (kurs != null) 'Kurs $kurs'].join(', ')})',
      )
      ..writeln('Ordner: $ordner');
    // E3: Ein Typ außerhalb der Positivliste wird gelesen, aber nicht
    // geändert. Die Lücke steht im Ergebnis, damit eine Auswertung ohne Verweise
    // nicht wie ein stiller Erfolg aussieht.
    if (ziel.art == Zielart.aktivitaet &&
        modul != null &&
        artbeschreibung(modul) == null) {
      b.writeln(
        'Prüflücke: moocp kennt die Art „$modul" nicht. aendern ändert nur Name und Gruppenmodus '
        '(name, groupmode); das Bearbeitungsformular wird nie gespeichert, alles andere steht in Moodle unter '
        '„Einstellungen" der Aktivität.',
      );
      final ungeprueft = [for (final e in einstellungen) if (e.ungeprueft && e.label.isNotEmpty) e.label];
      if (ungeprueft.isNotEmpty) b.writeln('Nicht geprüft, nur Beschriftung: ${ungeprueft.join(', ')}');
    } else if (ziel.art == Zielart.aktivitaet &&
        modul != null &&
        !const {Aendern.alleEinstellungen, Aendern.eigenesWerkzeug}
            .contains(artbeschreibung(modul)?.aendern)) {
      b.writeln(
        artbeschreibung(modul)?.aendern == Aendern.nurOptionen
            ? 'Prüflücke: Beschreibung und normale Optionen bestehender Aktivitäten sind änderbar. '
                  '${modul == 'choicegroup' ? 'Die ausgewählten Gruppen setzt die Einstellung gruppenauswahl, ihre Obergrenzen gruppenlimits. ' : ''}'
                  'Bilder und Dateien ändern sowie Anlegen werden nicht unterstützt.'
            : 'Prüflücke: Typ „$modul" ändert aendern nur in Gruppenmodus (groupmode), Gruppierung '
                  '(groupingid) und Voraussetzungen (availabilityconditionsjson); alles andere ist gelesen, nicht änderbar. '
                  'Die Verweisprüfung erfasst nur Textfelder; Auswahlfelder werden nicht geprüft.',
      );
    }
    if (mehrdeutigeAuswahl.isNotEmpty) {
      b.writeln(
        'Befund: Auswahlfeld mit mehrdeutigem Anzeigetext (mehrere Optionen mit '
        'gleichem Namen, einstellungen.json zeigt nur den Text; andere Felder lassen '
        'sich mit aendern normal ändern, bei einer Änderung dieses Felds per '
        'Anzeigetext bricht aendern ab und nennt die möglichen Werte): '
        '${mehrdeutigeAuswahl.join(", ")}',
      );
    }
    if (fehlend.isNotEmpty) {
      b.writeln('NICHT gelesen (${fehlend.length}): ${fehlend.join(", ")}');
    }
    if (lernlandkarte != null) {
      b.writeln(
        '\nLernlandkarte (${(lernlandkarte!['orte'] as List).length} Orte, '
        '${(lernlandkarte!['wege'] as List).length} Wege):',
      );
      final store = lernlandkarte!['placestore'] as Map;
      final orte = lernlandkarte!['orte'] as List;
      for (final ort in orte.whereType<Map>()) {
        final id = '${ort['id'] ?? '(ohne Kennung)'}';
        final rolle = lernlandkarteRolle(store, id);
        final ziel = ortsziel(ort['linkedActivity']);
        final status = ortVerknuepfung(
          ort['linkedActivity'],
          lernlandkarteZielstatus,
        );
        final titel = ziel == null ? null : lernlandkarteTitel[ziel];
        final anzahl = orte
            .whereType<Map>()
            .where((x) => x['id'] == ort['id'])
            .length;
        final zielText = switch (status) {
          OrtVerknuepfung.fehlend => null,
          OrtVerknuepfung.verknuepft when titel != null =>
            'Aktivität $ziel „${titel.$1}" (${titel.$2})',
          OrtVerknuepfung.fremd when titel != null =>
            'Ziel außerhalb des Kurses: cm $ziel „${titel.$1}"',
          OrtVerknuepfung.nichtPruefbar when titel != null =>
            'Aktivität $ziel „${titel.$1}" (Kurszugehörigkeit nicht prüfbar)',
          OrtVerknuepfung.fremd =>
            'Ziel nicht im Kurs (anderer Kurs oder unbekannte cmid): cm $ziel',
          _ => ziel == null
              ? 'Ziel nicht lesbar: ${ort['linkedActivity']}'
              : 'Ziel nicht prüfbar: cm $ziel',
        };
        b.writeln(
          '  Ort $id${rolle == null ? '' : ' · $rolle'}'
          '${anzahl > 1 ? ' · mehrdeutige Ortskennung' : ''}'
          ' · Verknüpfung: ${status.bezeichnung}'
          '${zielText == null ? '' : ' · $zielText'}',
        );
      }
    }
    b.write(uebersichtText(auswertungen, dateiinfo));
    final zeigen = [...?artbeschreibung(modul)?.wichtig, gruppenauswahlSchluessel, gruppenlimitsSchluessel, ...gruppierungsSchluessel, ...immerZeigen];
    final wichtig = [
      for (final k in zeigen) ...einstellungen.where((e) => e.schluessel == k),
    ];
    if (einstellungen.isNotEmpty) {
      b.writeln(
        '\nEinstellungen (${einstellungen.length}, alle in einstellungen.json):',
      );
      for (final e in wichtig) {
        b.writeln(e.zeile);
      }
    }
    for (final d in bereiche) {
      b.writeln(
        '\nDateibereich ${d.feld} „${d.label}": ${d.dateien.length} Datei(en) in bereiche/${d.feld}/',
      );
      for (final e in d.dateien.entries) {
        final i = e.value;
        b.writeln(
          '  ${e.key.substring(1)} · ${i.bytes} Bytes · ${i.format ?? "?"}'
          '${i.breite == null ? '' : ' ${i.breite}×${i.hoehe}'}'
          '${i.titel == null ? '' : ' · SVG-Titel „${i.titel}"'}',
        );
      }
      for (final n in d.nichtGelesen) {
        b.writeln('  NICHT gelesen: $n');
      }
    }
    for (final h in hinweise) {
      b.writeln('Hinweis: $h');
    }
    b.writeln(
      '\nQuelltext unverändert in <feld>.html. '
      'Zum Ändern <feld>.html, dateien/ und bereiche/ bearbeiten -- neue Bilder in dateien/ '
      'ablegen und als src="@@PLUGINFILE@@/<name>" einbinden --, dann aendern(ordner). '
      '.stand/ nicht anfassen.',
    );
    return b.toString();
  }
}

/// Wie viele Dateien nacheinander ohne Antwort das Lesen verträgt. Eine einzelne
/// Datei, die zu langsam kommt oder hinter einer Prüfung des Schutzdienstes liegt,
/// ist ein Befund an dieser Datei: Sonst ließe sich eine Aktivität mit einem solchen
/// Bild nie mehr ändern, denn Ändern beginnt mit frischem Lesen (E17). Die zweite
/// Datei in Folge zeigt, dass Moodle selbst nicht antwortet; dann hört das Lesen auf,
/// statt jede weitere bis zur Zeitgrenze zu versuchen. Ein Abbruch des Clients
/// beendet es sofort.
class _Wartegrenze {
  int _folge = 0;

  void gelesen() => _folge = 0;

  /// Ob nach [x] die nächste Datei versucht wird.
  bool weiter(MoodleFehler x) {
    if (x is MoodleAbgebrochen) return false;
    if (!moodleAntwortetNicht(x)) {
      _folge = 0;
      return true;
    }
    return ++_folge < 2;
  }
}

/// Größere Dateien eines Dateibereichs werden nicht geladen, nur genannt.
const int bereichGrenze = 25 * 1024 * 1024;

/// Liest die Dateibereiche des Formulars nach `bereiche/<feld>/` (und .stand/).
/// Die Wurzel jedes Bereichs steht schon in der Seite [formularAntwort];
/// Unterordner fragt die App einzeln ab.
Future<List<Dateibereich>> _bereicheLesen(
  MoodleZugang moodle,
  Antwort formularAntwort,
  dom.Element form,
  List<Map<String, Object?>> roh,
  String ziel,
  String? sesskey,
  Future<void>? abbruch,
  _Wartegrenze wartegrenze,
) async {
  final aus = <Dateibereich>[];
  for (final b in roh) {
    final feld = '${b['target'] ?? ''}'.replaceFirst('id_', '');
    final itemid = '${b['itemid'] ?? ''}';
    if (feld.isEmpty || itemid.isEmpty) continue;
    final label =
        (form.querySelector('#fitem_id_$feld .col-form-label')?.text ?? feld)
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
    final bereich = Dateibereich(feld, label);
    aus.add(bereich);
    await Directory(p.join(ziel, 'bereiche', feld)).create(recursive: true);
    await Directory(p.join(ziel, '.stand', 'bereiche', feld))
        .create(recursive: true);
    // Je Liste die Antwort, in der sie stand: Die url einer Datei wird gegen
    // sie aufgelöst (linkPfad, E40) – die Wurzel steht in der Formularseite,
    // ein Unterordner in der Antwort seiner eigenen Anfrage.
    final offen = <(Antwort, List<Object?>)>[(formularAntwort, (b['list'] as List?) ?? const [])];
    var runden = 0;
    while (offen.isNotEmpty && runden++ < 200) {
      final (antwortDerListe, liste) = offen.removeAt(0);
      for (final e in liste) {
        if (e is! Map) continue;
        final pfad = '${e['filepath'] ?? '/'}';
        final name = '${e['filename'] ?? ''}';
        if (e['type'] == 'folder') {
          if (sesskey == null) {
            bereich.nichtGelesen.add('$pfad$name/ (Unterordner, kein sesskey)');
            continue;
          }
          final unter = await moodle.senden(
            '/repository/draftfiles_ajax.php?action=list',
            [
              MapEntry('itemid', itemid),
              MapEntry('filepath', '$pfad$name/'.replaceAll('//', '/')),
              MapEntry('client_id', '${b['client_id'] ?? ''}'),
              MapEntry('sesskey', sesskey),
            ],
          );
          try {
            offen.add((
              unter,
              ((jsonDecode(unter.text) as Map)['list'] as List?) ?? const [],
            ));
          } catch (_) {
            bereich.nichtGelesen.add('$pfad$name/ (Unterordner nicht lesbar)');
          }
          continue;
        }
        final groesse = int.tryParse('${e['size'] ?? ''}') ?? 0;
        final url = '${e['url'] ?? ''}';
        if (groesse > bereichGrenze) {
          bereich.nichtGelesen.add(
            '$pfad$name (${(groesse / 1048576).toStringAsFixed(0)} MB, zu groß)',
          );
          continue;
        }
        // Pfad und Name nennt Moodle; sie dürfen nicht aus bereiche/ führen.
        // Auch das Feld gehört zum Pfad, und eine Verknüpfung im Ordner führt
        // hinaus; dann fehlt nur diese Datei.
        final List<String> ablagen;
        try {
          ablagen = [
            for (final wurzel in [ziel, p.join(ziel, '.stand')])
              lokalerPfad(wurzel, 'bereiche/$feld/${pfad.split('/').where((t) => t.isNotEmpty).join('/')}/$name'),
          ];
        } on MoodleFehler {
          bereich.nichtGelesen.add('$pfad$name (kein einfacher Dateiname, nicht gespeichert)');
          continue;
        }
        try {
          // Über die Instanz (E40) und im selben try: Eine fremde url fehlt
          // nur als diese Datei in nichtGelesen (Gesperrt: …); die Wartegrenze
          // zählt eine Sperre nicht als „Moodle antwortet nicht“.
          final d = await moodle.lesen(linkPfad(antwortDerListe, url), abbruch: abbruch);
          if (d.status != 200) {
            bereich.nichtGelesen.add('$pfad$name (HTTP ${d.status})');
            continue;
          }
          for (final ablage in ablagen) {
            final f = File(ablage);
            await f.parent.create(recursive: true);
            await f.writeAsBytes(d.bytes);
          }
          bereich.dateien['$pfad$name'] = dateiAuswerten(name, d.bytes);
          wartegrenze.gelesen();
        } on MoodleFehler catch (x) {
          // Nur diese Datei fehlt -- nicht: Moodle antwortet nicht (dann
          // wartete jede weitere Datei wieder bis zur Zeitgrenze).
          if (!wartegrenze.weiter(x)) rethrow;
          bereich.nichtGelesen.add('$pfad$name (${x.meldung})');
        }
      }
    }
  }
  return aus;
}

/// Titel und Typ der verlinkten Aktivitäten: zuerst aus der Struktur des
/// eigenen Kurses (eine Anfrage), was dort fehlt, aus dem jeweiligen
/// Bearbeitungsformular -- höchstens [grenze] Stück.
Future<Map<int, (String, String)>> _zielTitel(
  MoodleZugang moodle,
  int? kurs,
  Set<int> cmids,
  List<String> hinweise, {
  int grenze = 10,
  Future<void>? abbruch,
}) async {
  final titel = <int, (String, String)>{};
  if (cmids.isEmpty) return titel;
  // Antwortet Moodle nicht, bleibt es bei dieser einen Wartezeit: Die Titel
  // sind ein Befund am Rand des Lesens, kein Grund, jede weitere Seite
  // einzeln bis zur Zeitgrenze zu versuchen.
  bool moodleHaengt(MoodleFehler x) {
    if (x is MoodleAbgebrochen) throw x;
    if (!moodleAntwortetNicht(x)) return false;
    hinweise.add('Titel der Verweise nicht geprüft: Moodle antwortet nicht (${x.meldung}).');
    return true;
  }

  if (kurs != null) {
    try {
      final k = await kursLesen(moodle, kurs, abbruch: abbruch);
      for (final c in k.nachCmid.values) {
        if (cmids.contains(c.cmid)) titel[c.cmid] = (c.name, c.modul);
      }
    } on MoodleFehler catch (x) {
      if (moodleHaengt(x)) return titel;
      hinweise.add('Kursstruktur nicht abrufbar (${x.meldung}).');
    }
  }
  final rest = cmids.where((c) => !titel.containsKey(c)).take(grenze).toList();
  for (final c in rest) {
    try {
      final r = await moodle.lesen('/course/modedit.php?update=$c', abbruch: abbruch);
      final form = hauptformular(html_parser.parse(r.text));
      String? wert(String n) => form
          ?.querySelectorAll('input')
          .where((e) => e.attributes['name'] == n)
          .firstOrNull
          ?.attributes['value'];
      final name = wert('name');
      if (name != null) titel[c] = (name, wert('modulename') ?? '?');
    } on MoodleFehler catch (x) {
      if (moodleHaengt(x)) return titel;
      // sonst nicht prüfbar, etwa ohne Bearbeitungsrecht im anderen Kurs
    }
  }
  final offen = cmids.where((c) => !titel.containsKey(c)).toList();
  if (offen.isNotEmpty) {
    hinweise.add(
      'Titel nicht geprüft für Verweise auf cm ${offen.join(", ")} '
      '(nicht abrufbar oder mehr als $grenze außerhalb des Kurses).',
    );
  }
  return titel;
}

/// Die Einstellungen der Dateibereiche einer Seite, wie Moodle sie dem
/// Dateimanager mitgibt (M.form_filemanager.init). Personenfelder -- etwa der
/// Autor, der volle Name der angemeldeten Person -- werden entfernt.
List<Map<String, Object?>> dateibereiche(String seite) {
  final aus = <Map<String, Object?>>[];
  const marke = 'M.form_filemanager.init(Y, ';
  var i = seite.indexOf(marke);
  while (i >= 0) {
    final start = i + marke.length;
    final ende = _jsonEnde(seite, start);
    if (ende > start) {
      try {
        final j = ohnePersonenfelder(jsonDecode(seite.substring(start, ende)));
        if (j is Map<String, Object?>) aus.add(j);
      } catch (_) {
        // kein gültiges JSON: übergehen
      }
    }
    i = seite.indexOf(marke, start);
  }
  return aus;
}

/// Ende eines JSON-Objekts ab [start] (öffnende Klammer), Zeichenketten beachtet.
int _jsonEnde(String s, int start) {
  if (start >= s.length || s[start] != '{') return -1;
  var tiefe = 0;
  var inText = false;
  for (var i = start; i < s.length; i++) {
    final c = s[i];
    if (inText) {
      if (c == r'\') {
        i++;
      } else if (c == '"') {
        inText = false;
      }
    } else if (c == '"') {
      inText = true;
    } else if (c == '{') {
      tiefe++;
    } else if (c == '}') {
      tiefe--;
      if (tiefe == 0) return i + 1;
    }
  }
  return -1;
}

/// Das Moodle-Formular einer Seite. Einzeln in dieser Reihenfolge suchen: Ein
/// Selektor mit Komma liefert das erste Formular im Dokument, das irgendeinen
/// trifft. Die globale Suche in der Kopfzeile kann selbst eine mform sein.
dom.Element? hauptformular(dom.Document d) {
  for (final selektor in const ['form.mform', 'form#mform1', 'form[action*="edit"]']) {
    for (final form in d.querySelectorAll(selektor)) {
      final pfad = Uri.tryParse(form.attributes['action'] ?? '')?.path ?? '';
      if (form.classes.contains('searchform-navbar') ||
          pfad == 'search/index.php' || pfad.endsWith('/search/index.php')) {
        continue;
      }
      return form;
    }
  }
  return null;
}

/// Name, der im Formular steht: das Feld name, sonst ein Titel- oder
/// Fragenname-Feld.
String? _nameIn(dom.Element form) {
  for (final n in ['name', 'title', 'questiontext_name']) {
    final e = form
        .querySelectorAll('input')
        .where((e) => e.attributes['name'] == n)
        .firstOrNull;
    final v = e?.attributes['value'];
    if (v != null && v.isNotEmpty) return v;
  }
  return null;
}

/// Je Zielordner läuft im Prozess höchstens ein Lesen gleichzeitig.
/// Ohne das löscht ein Lesen den Ordner, während ein anderes ihn gerade füllt;
/// dann schlägt das Löschen oder Schreiben fehl. Die Sperre gilt je Pfad, nicht
/// global: verschiedene Fragen lesen weiter parallel.
final _ordnerSperren = <String, Future<void>>{};

/// Der Schlüssel der Sperre: der absolute Ordner des Ziels im Arbeitsordner.
String ordnerSchluessel(Formularziel ziel, String arbeitsordner) =>
    p.normalize(p.absolute(p.join(arbeitsordner, ziel.ordnerName)));

Future<T> ordnerSperre<T>(String pfad, Future<T> Function() tu) {
  final vorher = _ordnerSperren[pfad] ?? Future<void>.value();
  final fertig = Completer<void>();
  final ende = fertig.future;
  _ordnerSperren[pfad] = ende;
  return vorher.then((_) => tu()).whenComplete(() {
    fertig.complete();
    if (identical(_ordnerSperren[pfad], ende)) _ordnerSperren.remove(pfad);
  });
}

///
/// [abbruch] erfüllt sich, wenn der Client nicht mehr auf das Werkzeug wartet:
/// Die Anfrage an Moodle wird dann geschlossen und die Sperre des Ordners
/// frei, sonst stünde ein erneuter Aufruf hinter dem abgebrochenen, bis der
/// dessen Zeitgrenze erreicht.
Future<FormularGelesen> formularLesen(
  MoodleZugang moodle,
  Formularziel ziel,
  String arbeitsordner, {
  Future<void>? abbruch,
}) {
  return ordnerSperre(
    ordnerSchluessel(ziel, arbeitsordner),
    () => formularLesenOhneSperre(moodle, ziel, arbeitsordner, abbruch: abbruch),
  );
}

/// Ergänzt den Stand vor dem Austausch um weitere Dateien: [stand] ist der
/// Ordner, der erst nach Erfolg zum Ergebnisordner wird, nicht dieser selbst.
typedef VorVeroeffentlichung = Future<void> Function(String stand, FormularGelesen gelesen);

/// Nur innerhalb einer [ordnerSperre] aufrufen, sonst wartet der Aufruf auf sich selbst.
///
/// Gelesen wird in einen Nachbarordner `.lesen-<ordnerName>` im Arbeitsordner
/// (gleiches Laufwerk, daher ein Umbenennen statt Kopieren) und erst nach
/// Erfolg gegen den Ergebnisordner getauscht. Scheitert oder bricht das Lesen
/// ab, bleibt der vorherige vollständige Stand unberührt; ein halber Stand wird
/// nie veröffentlicht. Der Nachbarordner liegt unter derselben Sperre wie der
/// Ergebnisordner und beginnt mit einem Punkt, damit ihn niemand für ein
/// Ergebnis hält.
Future<FormularGelesen> formularLesenOhneSperre(
  MoodleZugang moodle,
  Formularziel ziel,
  String arbeitsordner, {
  Future<void>? abbruch,
  VorVeroeffentlichung? vorVeroeffentlichung,
}) async {
  final endgueltig = Directory(p.join(arbeitsordner, ziel.ordnerName));
  // Flach neben dem Ergebnis, auch für ein Buchkapitel (`buch-<cmid>/kapitel-<id>`):
  // sonst bliebe nach dem Austausch ein leerer Elternordner `.lesen-buch-<cmid>`.
  final flach = ziel.ordnerName.replaceAll(RegExp(r'[\\/]'), '_');
  final stand = Directory(p.join(arbeitsordner, '.lesen-$flach'));
  // Ein Rest eines früheren, hart beendeten Lesens; Löschfehler gehen weiter.
  if (await stand.exists()) await stand.delete(recursive: true);
  final FormularGelesen ergebnis;
  try {
    ergebnis = await _formularInStandLesen(
      moodle, ziel, endgueltig.path, stand.path, abbruch);
    if (vorVeroeffentlichung != null) {
      await vorVeroeffentlichung(stand.path, ergebnis);
    }
  } catch (_) {
    // Die ursprüngliche Ursache bleibt die Meldung; ein Rest wird beim
    // nächsten Lesen derselben Frage entfernt.
    try {
      await stand.delete(recursive: true);
    } on FileSystemException {
      // siehe oben
    }
    rethrow;
  }
  try {
    await _standAustauschen(stand, endgueltig);
  } on FileSystemException {
    try {
      if (await stand.exists()) await stand.delete(recursive: true);
    } on FileSystemException {
      // Der Fehler beim Austausch ist die Meldung.
    }
    rethrow;
  }
  return ergebnis;
}

/// Tauscht [stand] gegen [endgueltig]: den alten Ordner erst beiseite
/// umbenennen, dann den neuen hineinbenennen, dann den alten löschen. So gibt
/// es nie einen Zeitpunkt ohne vollständigen Ordner, und unter Windows, wo
/// ein geöffneter Ordner sich nicht löschen, wohl aber oft umbenennen lässt,
/// bleibt der Austausch möglich (E24). Schlägt das Hineinbenennen fehl, wird
/// der alte Ordner zurückbenannt. Lässt sich der alte Ordner danach nicht
/// löschen (unter Windows hält ihn oft ein anderes Programm offen), ist das
/// kein Fehler: Der neue Stand liegt dann schon vollständig bereit, und der
/// Rest geht mit dem Arbeitsordner beim Beenden (E5).
Future<void> _standAustauschen(Directory stand, Directory endgueltig) async {
  var alt = Directory('${stand.path}-alt');
  if (await alt.exists()) {
    try {
      await alt.delete(recursive: true);
    } on FileSystemException {
      // Ein Rest, der sich nicht löschen lässt, darf kein späteres Lesen sperren.
      alt = Directory('${stand.path}-alt-${DateTime.now().microsecondsSinceEpoch}');
    }
  }
  // Ein Buchkapitel liegt unter `buch-<cmid>`, den es vor dem ersten Lesen
  // des Buchs noch nicht gibt.
  await endgueltig.parent.create(recursive: true);
  final hatAlten = await endgueltig.exists();
  if (hatAlten) await endgueltig.rename(alt.path);
  try {
    await stand.rename(endgueltig.path);
  } catch (_) {
    if (hatAlten) await alt.rename(endgueltig.path);
    rethrow;
  }
  if (hatAlten) {
    try {
      await alt.delete(recursive: true);
    } on FileSystemException {
      // siehe oben
    }
  }
}

Future<FormularGelesen> _formularInStandLesen(
  MoodleZugang moodle,
  Formularziel ziel,
  String endgueltigerPfad,
  String standPfad,
  Future<void>? abbruch,
) async {
  final r = await moodle.lesen(ziel.adresse, abbruch: abbruch);
  if (r.status != 200) {
    throw KeinZugriff('das Bearbeitungsformular von ${ziel.bezeichnung}', r.status);
  }
  final doc = html_parser.parse(r.text);
  final form = hauptformular(doc);
  if (form == null) {
    throw MoodleFehler(
      'In der Antwort steht kein Bearbeitungsformular. Entweder gibt es '
      '${ziel.bezeichnung} nicht, oder das in moocp angemeldete Konto darf es nicht bearbeiten. '
      '$kontoHinweis',
    );
  }
  String? wert(String n) => form
      .querySelectorAll('input')
      .where((e) => e.attributes['name'] == n)
      .firstOrNull
      ?.attributes['value'];
  final seite = Seitenangaben.aus(r.text);
  // Group names leave only through gruppen_ausgabe (#569): before the form is
  // saved or read.
  await gruppennamenImFormular(moodle, form, seite.kurs);

  // An activity moocp has no description for (E50): only what Moodle gives
  // every activity is read; of the rest the label, and nothing of it is stored.
  // A subsection has no such form: Moodle leads to that of its section, which
  // names no type.
  final modulename = wert('modulename');
  final beschreibung = ziel.art == Zielart.aktivitaet ? artbeschreibung(modulename) : null;
  final unbekannteArt = ziel.art == Zielart.aktivitaet && modulename != null && beschreibung == null;
  // Of a described activity, what nobody has checked and can hold names stays
  // closed (E50): choice lists, free texts, other editors and file areas.
  final editoren = beschreibung == null ? null : offeneInhaltsfelder(beschreibung);
  final verschlossen = {
    if (beschreibung != null)
      for (final e in einstellungenLesen(form))
        if (!e.ohneFreitext && wirkungVon(beschreibung, e.schluessel) == null && !editoren!.contains(e.schluessel))
          e.schluessel,
  };

  final felder = <GelesenesFeld>[];
  for (final ta in form.querySelectorAll('textarea')) {
    final n = ta.attributes['name'] ?? '';
    if (!n.endsWith('[text]') || (unbekannteArt && n != 'introeditor[text]')) continue;
    if (editoren != null && !editoren.contains(feldname(n.substring(0, n.length - '[text]'.length)))) continue;
    // Textarea ist RCDATA: .text liefert den Quelltext so, wie der Editor
    // ihn bekäme -- Entities aufgelöst, sonst unverändert.
    felder.add(
      GelesenesFeld(n.substring(0, n.length - '[text]'.length), ta.text),
    );
  }

  final ziel0 = Directory(standPfad);
  await Directory(p.join(ziel0.path, 'dateien')).create(recursive: true);
  await Directory(p.join(ziel0.path, '.stand', 'dateien'))
      .create(recursive: true);
  await File(p.join(ziel0.path, '.stand', 'ziel.json'))
      .writeAsString(jsonEncode(ziel.toJson()));

  // Das Formular selbst, für Einstellungen und Fehlersuche -- ohne sesskey.
  final kopie = form.clone(true);
  echteNamenEntfernen(kopie);
  geheimnisseEntfernen(kopie);
  for (final e in kopie.querySelectorAll('input[name="sesskey"]')) {
    e.attributes['value'] = '…';
  }
  for (final e in kopie.querySelectorAll('textarea[name="availabilityconditionsjson"]')) {
    e.text = profilwerteVerbergen(e.text);
  }
  if (beschreibung != null) verschlossenesLeeren(kopie, zeilen: verschlossen, editoren: editoren!);
  // Of an unknown activity only what identifies it: its form can hold names.
  final ablage = unbekannteArt
      ? '<form class="mform">${[
          for (final n in const ['modulename', 'course', 'update', 'name'])
            '<input type="hidden" name="$n" value="${const HtmlEscape(HtmlEscapeMode.attribute).convert(wert(n) ?? '')}">'
        ].join()}</form>'
      : kopie.outerHtml;
  // The work folder is readable for the AI, .stand included: no picture of an
  // avatar there. In the serialized form the block is escaped, so the fields
  // teach the pictures first.
  for (final f in felder) {
    AvatarData.collapse(f.html);
  }
  await File(p.join(ziel0.path, '.stand', 'formular.html'))
      .writeAsString(AvatarData.collapse(ablage), encoding: utf8);
  final bereicheRoh = unbekannteArt
      ? <Map<String, Object?>>[]
      : [
          for (final b in dateibereiche(r.text))
            if (editoren == null || editoren.contains(feldname('${b['target']}'.replaceFirst('id_', '')))) b,
        ];
  await File(p.join(ziel0.path, '.stand', 'dateibereiche.json')).writeAsString(
    const JsonEncoder.withIndent('  ').convert(bereicheRoh),
    encoding: utf8,
  );
  // A throwaway password (E49) stays readable, even of an activity without a description.
  final wegwerf = wegwerfkennwoerter[wert('modulename')] ?? const <String>{};
  final einstellungen = unbekannteArt
      ? [
          ...nurOffene(
              einstellungenLesen(form),
              (e) =>
                  gemeinsam.containsKey(e.schluessel) ||
                  gemeinsameMuster.keys.any((m) => RegExp(m).hasMatch(e.schluessel)) ||
                  wegwerf.contains(e.schluessel)),
          ...inhaltsZeilen(form, ausser: const {'introeditor'}),
        ]
      : beschreibung != null
          ? [
              ...nurOffene(einstellungenLesen(form), (e) => !verschlossen.contains(e.schluessel)),
              ...inhaltsZeilen(form, ausser: editoren!),
            ]
          : einstellungenLesen(form);
  final editorFormate = <String, String>{};
  for (final text in form.querySelectorAll('textarea[name\$="[text]"]')) {
    final textName = text.attributes['name'];
    if (textName == null) continue;
    final formatName = textName.replaceFirst(RegExp(r'\[text\]$'), '[format]');
    final format = form.querySelector('[name="$formatName"]');
    final wert =
        format?.querySelector('option[selected]')?.attributes['value'] ??
        format?.attributes['value'] ??
        format?.querySelector('option')?.attributes['value'] ??
        format?.text;
    if (wert != null) editorFormate[textName] = wert;
  }
  final einstellungenJson = const JsonEncoder.withIndent('  ')
      .convert([for (final e in einstellungen) e.toJson()]);
  // Oben zum Lesen; in .stand für den Vergleich beim Ändern (hat jemand anderes
  // eine Einstellung geändert, die jetzt geändert werden soll?).
  await File(p.join(ziel0.path, 'einstellungen.json'))
      .writeAsString(einstellungenJson, encoding: utf8);
  await File(p.join(ziel0.path, '.stand', 'einstellungen.json'))
      .writeAsString(einstellungenJson, encoding: utf8);
  final sesskey = wert('sesskey');
  // Ein Abbruch verwirft den Zwischenordner (formularLesenOhneSperre); der
  // vorherige vollständige Stand bleibt.
  final wartegrenze = _Wartegrenze();
  final bereiche = await _bereicheLesen(
    moodle, r, form, bereicheRoh, ziel0.path, sesskey, abbruch, wartegrenze);

  // Referenzierte Dateien einsammeln: src und href, die auf Datei-Adressen
  // dieser Moodle-Instanz zeigen. Die Attribute liest der HTML-Parser wie in
  // feldAuswerten: groß geschrieben und ohne Anführungszeichen zählen, data-src
  // nicht, und Entities sind aufgelöst (#349). Ob eine Adresse dazugehört,
  // entscheidet die Instanz (E40), nicht der Rechnername allein: anderer Port,
  // anderes Schema, Benutzerkennung und ein Nachbarordner (`/schule2`) sind
  // fremd und werden wie ein externer Link still ausgelassen. Es gibt keine Antwort zu diesem
  // Text; relative Adressen sind hier Platzhalter (`@@PLUGINFILE@@`), keine
  // Dateien – darum relativImInhalt und nicht linkPfad.
  final instanz = moodle.instanz!;
  // Attributwert -> Moodle-Pfad und Felder. Der Schlüssel ist der Wert, wie
  // feldAuswerten ihn im Dokument sieht, weil namenFuer die Datei darüber
  // zuordnet; gelesen wird der Moodle-Pfad, sonst setzte lesen den Basispfad
  // vor eine wurzelrelative Adresse, die ihn schon trägt.
  final adressen = <String, ({String pfad, Set<String> felder})>{};
  final feldart = fieldKind(ziel, wert('qtype'));
  for (final f in felder) {
    for (final e in html_parser.parseFragment(textToCheck(f.html, feldart)).querySelectorAll('*')) {
      for (final roh in [e.attributes['src'], e.attributes['href']]) {
        if (roh == null) continue;
        final pfad = instanz.relativImInhalt(roh);
        if (pfad == null) continue;
        if (!pfad.startsWith('/draftfile.php/') &&
            !pfad.startsWith('/pluginfile.php/')) {
          continue;
        }
        adressen.putIfAbsent(roh, () => (pfad: pfad, felder: <String>{})).felder.add(f.feld);
      }
    }
  }

  final dateien = <GeleseneDatei>[];
  final dateiinfo = <String, Dateiinfo>{};
  final fehlend = <String>[];
  final namenFuer = <String, String>{}; // Adresse -> lokaler Name
  final vergeben = <String>{};
  for (final e in adressen.entries) {
    var name = dateiname(e.value.pfad);
    if (vergeben.contains(name)) {
      final ext = p.extension(name);
      var i = 2;
      while (vergeben.contains('${p.basenameWithoutExtension(name)}-$i$ext')) {
        i++;
      }
      name = '${p.basenameWithoutExtension(name)}-$i$ext';
    }
    // Der Name kommt aus einer Adresse im Text (A7: Daten). Mit Pfadangaben
    // (`..%2F` wird beim Entschlüsseln zu `../`) läge die Datei außerhalb von
    // dateien/ -- dann wird sie gar nicht erst abgerufen.
    final String hier, imStand;
    try {
      if (!istEinfacherDateiname(name)) throw MoodleFehler(name);
      hier = lokalerPfad(ziel0.path, 'dateien/$name');
      imStand = lokalerPfad(ziel0.path, '.stand/dateien/$name');
    } on MoodleFehler {
      fehlend.add('$name (kein einfacher Dateiname, nicht gespeichert)');
      continue;
    }
    try {
      final d = await moodle.lesen(e.value.pfad, abbruch: abbruch);
      if (d.status != 200) {
        fehlend.add('$name (HTTP ${d.status})');
        continue;
      }
      await File(hier).writeAsBytes(d.bytes);
      await File(imStand).writeAsBytes(d.bytes);
      vergeben.add(name);
      namenFuer[e.key] = name;
      dateien.add(GeleseneDatei(name, d.bytes.length, d.inhaltstyp, e.value.felder));
      dateiinfo[name] = dateiAuswerten(name, d.bytes);
      wartegrenze.gelesen();
    } on MoodleFehler catch (x) {
      // Nur dieses Bild fehlt (HTTP-Status, gesperrt, zu groß, einmal keine
      // Antwort) -- nicht: Moodle antwortet nicht. Dann nicht jedes weitere
      // Bild versuchen; den halb gelesenen Zwischenordner verwirft
      // formularLesenOhneSperre.
      if (!wartegrenze.weiter(x)) rethrow;
      fehlend.add('$name (${x.meldung})');
    }
  }

  for (final f in felder) {
    // The picture of an avatar never reaches the AI (avatar_data.dart).
    final text = AvatarData.collapse(f.html);
    await File(p.join(ziel0.path, '${f.feld}.html'))
        .writeAsString(text, encoding: utf8);
    await File(p.join(ziel0.path, '.stand', '${f.feld}.html'))
        .writeAsString(text, encoding: utf8);
  }

  // Auswerten: Quelltext jedes Felds, Titel der verlinkten Aktivitäten.
  final kurs = int.tryParse(wert('course') ?? '') ?? seite.kurs;
  final modul = wert('modulename') ?? wert('qtype');
  final auswertungen = [
    for (final f in felder)
      feldAuswerten(f.feld, AvatarData.collapse(f.html),
          instanz: instanz, lokalerName: namenFuer, modul: modul, feldart: feldart),
  ];
  final hinweise = <String>[];
  final eigene = ziel.art == Zielart.aktivitaet ? ziel.id : ziel.cmid;
  final karte = modul == 'learningmap' ? lernlandkarteLesen(form) : null;
  final verlinkt = {
    for (final a in auswertungen)
      for (final v in a.verweise)
        if (v.art == VerweisArt.aktivitaet && v.cmid != eigene) v.cmid!,
  };
  if (karte != null) {
    final orte = (karte['orte'] as List).whereType<Map>();
    verlinkt.addAll(
      orte
          .map((ort) => ortsziel(ort['linkedActivity']))
          .whereType<int>(),
    );
  }
  final titel = await _zielTitel(moodle, kurs, verlinkt, hinweise, abbruch: abbruch);
  // Verknüpft oder fremd nur bei lesbarer Kursstruktur; sonst nicht prüfbar.
  Set<int>? lokaleCmids;
  if (karte != null && kurs != null) {
    try {
      lokaleCmids = (await kursLesen(moodle, kurs, abbruch: abbruch)).nachCmid.keys.toSet();
    } on MoodleAbgebrochen {
      rethrow;
    } on MoodleFehler {
      lokaleCmids = null;
    }
  }
  final lernlandkarteZielstatus = karte == null
      ? <int, OrtVerknuepfung>{}
      : zielStatusVon(verlinkt, lokaleCmids);
  for (final a in auswertungen) {
    verweiseAbgleichen(a, titel);
  }

  if (karte != null) {
    final json = const JsonEncoder.withIndent('  ').convert(karte);
    await File(p.join(ziel0.path, 'lernlandkarte.json'))
        .writeAsString(json, encoding: utf8);
    await File(p.join(ziel0.path, '.stand', 'lernlandkarte.json'))
        .writeAsString(json, encoding: utf8);
  }
  final ergebnis = FormularGelesen(
    ziel,
    kurs,
    _nameIn(form),
    modul,
    endgueltigerPfad,
    felder,
    dateien,
    fehlend,
    auswertungen,
    dateiinfo,
    hinweise,
    einstellungen: einstellungen,
    bereiche: bereiche,
    lernlandkarte: karte,
    lernlandkarteTitel: titel,
    lernlandkarteZielstatus: lernlandkarteZielstatus,
    editorFormate: editorFormate,
    mehrdeutigeAuswahl: unbekannteArt ? const [] : mehrdeutigeAuswahlfelder(form),
    werte: formularFelder(form),
  );
  await File(p.join(ziel0.path, 'uebersicht.json')).writeAsString(
    const JsonEncoder.withIndent('  ').convert({
      'ziel': ziel.toJson(),
      'kurs': kurs,
      'name': ergebnis.name,
      'modul': ergebnis.modul,
      'gelesen': DateTime.now().toIso8601String(),
      'felder': [
        for (final f in felder)
          {'feld': f.feld, 'zeichen': f.html.length, 'datei': '${f.feld}.html'},
      ],
      'dateien': [
        for (final d in dateien)
          {
            'name': d.name,
            'bytes': d.bytes,
            'typ': d.typ,
            'felder': d.felder.toList(),
          },
      ],
      'nichtGelesen': fehlend,
      'bereiche': [
        for (final b in bereiche)
          {
            'feld': b.feld,
            'label': b.label,
            'dateien': [
              for (final e in b.dateien.entries)
                {'pfad': e.key, ...e.value.toJson()},
            ],
            'nichtGelesen': b.nichtGelesen,
          },
      ],
      'auswertung': {
        'felder': [for (final a in auswertungen) a.toJson()],
        'dateien': [for (final d in dateiinfo.values) d.toJson()],
        'hinweise': hinweise,
      },
    }),
    encoding: utf8,
  );
  return ergebnis;
}
