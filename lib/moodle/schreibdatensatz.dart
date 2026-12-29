// E37: Die Sperre lebt außerhalb des Arbeitsordners. Gespeichert werden nur
// Prüfsummen, keine Inhalte oder Sitzungsschlüssel. Ein fehlender Nachweis
// beendet einen Vorgang niemals, auch nicht nach einem Neustart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../protokoll.dart';
import 'moodle_zugang.dart';
import 'profilfeld_werte.dart';

/// Welche Art Objekt ein [Formularziel] benennt. [inhalt], [gruppierungen],
/// [stackVarianten], [kurs], [notenstufen], [kursbadges] und [kursblock] haben kein Formular, das sich zurücklesen ließe:
/// Sie sind nur Kennungen für die Sperre eines Schreibvorgangs (E37). Eine ältere
/// Version kennt sie nicht und übergeht solche Datensätze als beschädigt, die
/// Sperre wirkt und erscheint dort also nicht (nach E39 hinnehmbar).
enum Zielart { aktivitaet, abschnitt, buchkapitel, frage, kategorie, inhalt, gruppierungen, stackVarianten, kurs, forumAntwort, filter, notenstufen, kursbadges, kursblock }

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

  /// Ob sich der Stand über `formularLesen` unter [adresse] zurücklesen lässt.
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
    if (identical(_ordnerSperren[pfad], ende)) unawaited(_ordnerSperren.remove(pfad));
  });
}

/// Was ein Fehler beim Senden für den E37-Vorgang bedeutet.
enum Fehlerfolge {
  /// Nicht gesendet oder von Moodle abgelehnt: keine Sperre.
  verwerfen,

  /// Abgelaufene Sitzung oder Schutzdienst (E34): Der typisierte Fehler geht
  /// an den Aufrufer, bei mehreren Aktionen mit Teilbericht. Keine Sperre,
  /// solange nichts ausgeführt ist; danach entscheidet die Rückleseprobe.
  weiterreichen,

  /// Niemand weiß, ob Moodle gespeichert hat: Das Objekt bleibt gesperrt.
  offenHalten,
}

/// Die eine Einordnung nach E37. Was hier nicht steht, ist unklar: Wer eine
/// Ablehnung von Moodle erkennt, meldet sie als [FormularAbgelehnt].
Fehlerfolge fehlerfolge(Object fehler) => switch (fehler) {
      AnfrageGesperrt() || NichtAngemeldet() || FormularAbgelehnt() || DienstVerboten() => Fehlerfolge.verwerfen,
      // Unter SSO (E41) kommt statt [SitzungAbgelaufen] die eigene Art: Moodle hat
      // auf die Anmeldeseite verwiesen, also nichts gespeichert.
      SitzungAbgelaufen() || SsoSitzungAbgelaufen() || SchutzPruefung() => Fehlerfolge.weiterreichen,
      _ => Fehlerfolge.offenHalten,
    };

/// [aufgehoben]: Die Lehrkraft hat die Sperre nach einem unklaren Ausgang in der
/// App selbst gelöst ([sperreAufheben]). Das heißt nicht „gespeichert" oder
/// „nicht gespeichert", sondern: Der nächste Vorgang beginnt mit frischem Lesen.
enum Schreibstatus { offen, bestaetigt, nichtGespeichert, rueckgelesen, aufgehoben, angenommen }

class Schreibstand {
  Schreibstand(this.vorher, this.nachher, this.status);
  final Map<String, String> vorher, nachher;
  final Schreibstatus status;
}

class Schreibdatensatz {
  Schreibdatensatz(this.moodle, this.ziel);
  final MoodleZugang moodle;
  final Formularziel ziel;
  String? _nummer;

  String get _objekt => schreibPruefsumme('${moodle.basis}|${ziel.adresse}');
  String get sperrpfad =>
      p.join(moodle.schreibvorgaengeOrdner, 'ziel-$_objekt.json');

  static bool _nummerGueltig(String s) => RegExp(r'^[a-f0-9]{64}$').hasMatch(s);

  String? get _aktuelleNummer {
    final f = File(sperrpfad);
    if (!f.existsSync()) return null;
    final j = _lesen(f);
    final nummer = j['id'];
    if (nummer is! String || !_nummerGueltig(nummer)) _beschaedigt();
    return nummer;
  }

  String get id =>
      _nummer ??
      _aktuelleNummer ??
      (throw StateError('Kein Schreibvorgang begonnen.'));
  File get _datei => File(p.join(moodle.schreibvorgaengeOrdner, '$id.json'));

  /// Lädt genau den genannten Vorgang, unabhängig von späteren Änderungen am Objekt.
  static Schreibdatensatz laden(MoodleZugang moodle, String nummer) {
    if (!_nummerGueltig(nummer)) {
      throw MoodleFehler(
        'Ungültige Vorgangsnummer. Die Nummer aus der Fehlermeldung verwenden.',
      );
    }
    final j = _lesen(
      File(p.join(moodle.schreibvorgaengeOrdner, '$nummer.json')),
    );
    try {
      final v = Schreibdatensatz(moodle, Formularziel.ausJson(j['ziel'] as Map))
        .._nummer = nummer;
      v.lesen();
      return v;
    } on TypeError {
      return _beschaedigt();
    } on ArgumentError {
      return _beschaedigt();
    }
  }

  static Never _beschaedigt() => throw MoodleFehler(
    'Schreibvorgang beschädigt. Nicht erneut schreiben; Ablage durch die Verwaltung prüfen lassen.',
  );

  static Map<String, dynamic> _lesen(File f) {
    if (!f.existsSync()) {
      throw MoodleFehler(
        'Schreibvorgang nicht gefunden. Nicht erneut schreiben.',
      );
    }
    try {
      return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    } on FormatException {
      return _beschaedigt();
    } on TypeError {
      return _beschaedigt();
    }
  }

  Schreibstand? lesen() {
    if (_nummer == null && _aktuelleNummer == null) return null;
    final j = _lesen(_datei);
    if (j['objekt'] != _objekt) {
      throw MoodleFehler(
        'Der Vorgang gehört zu einer anderen Instanz oder einem anderen Ziel. Nichts angefragt.',
      );
    }
    try {
      Map<String, String> pruefsummen(Object? roh) {
        final m = Map<String, String>.from(roh as Map);
        if (m.values.any((v) => !_nummerGueltig(v))) _beschaedigt();
        return m;
      }

      if (j['id'] != id) _beschaedigt();
      return Schreibstand(
        pruefsummen(j['vorher']),
        pruefsummen(j['nachher']),
        Schreibstatus.values.byName(j['status'] as String),
      );
    } on TypeError {
      return _beschaedigt();
    } on ArgumentError {
      return _beschaedigt();
    }
  }

  bool get offen => lesen()?.status == Schreibstatus.offen;
  String get hinweis =>
      'Ausgang unklar (verified: false). Vorgang $id. '
      'Nicht erneut schreiben. Mit aendern_status(vorgang: "$id") lesend prüfen; '
      'auch ein unveränderter Ausgangsstand erlaubt keine Wiederholung.';

  /// Notice when a write is blocked before sending because another operation
  /// on [ziel] is still open (running or with an unclear outcome).
  String get blockedNotice =>
      'Nichts gesendet: Für ${ziel.bezeichnung} läuft oder ist noch ein anderer Schreibvorgang offen '
      '(Vorgang $id). Mit aendern_status(vorgang: "$id") prüfen; '
      'ist er abgeschlossen: frisch lesen und nur wiederholen, was dann noch fehlt. '
      'War der offene Vorgang derselbe Auftrag, nicht ungeprüft wiederholen.';

  /// Wie lange ein abgeschlossener Vorgang abrufbar bleibt (Status nach Nummer).
  static const aufbewahrung = Duration(days: 30);

  /// Löscht abgeschlossene Vorgänge samt ihrer Objektsperre: die älter sind als
  /// [aelterAls], oder (mit [dieserInstanz]) alle der Instanz von [moodle], etwa beim
  /// Löschen ihres Profils. Offene Vorgänge bleiben immer: Sie sperren, bis jemand
  /// den Ausgang klärt. In den Dateien stehen Dateinamen und Prüfsummen von
  /// Einstellungen; sie sollen nicht länger liegen, als der Status sie braucht.
  static void abgeschlosseneLoeschen(
    MoodleZugang moodle, {
    Duration? aelterAls,
    bool dieserInstanz = false,
  }) {
    final ordner = Directory(moodle.schreibvorgaengeOrdner);
    if (!ordner.existsSync()) return;
    final basis = moodle.basis;
    final jetzt = DateTime.now();
    final weg = <String>{};
    try {
      for (final f in ordner.listSync(followLinks: false).whereType<File>()) {
        final name = p.basename(f.path);
        if (!RegExp(r'^[a-f0-9]{64}\.json$').hasMatch(name)) continue;
        try {
          final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
          if (j['status'] == Schreibstatus.offen.name) continue;
          final alt = aelterAls != null && jetzt.difference(f.lastModifiedSync()) >= aelterAls;
          final meine = dieserInstanz &&
              basis != null &&
              j['objekt'] == schreibPruefsumme('$basis|${Formularziel.ausJson(j['ziel'] as Map).adresse}');
          if (!alt && !meine) continue;
          f.deleteSync();
          weg.add(name.substring(0, 64));
        } on FormatException {
          continue; // Beschädigtes bleibt für die Verwaltung liegen.
        } on TypeError {
          continue;
        } on ArgumentError {
          continue;
        }
      }
      for (final f in ordner.listSync(followLinks: false).whereType<File>()) {
        if (!p.basename(f.path).startsWith('ziel-')) continue;
        try {
          final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
          if (weg.contains(j['id'])) f.deleteSync();
        } on FormatException {
          continue;
        } on TypeError {
          continue;
        }
      }
    } on FileSystemException {
      // Aufräumen ist nie Voraussetzung fürs Schreiben.
    }
  }

  void beginnen(Map<String, String> vorher, Map<String, String> nachher) {
    if (offen) throw MoodleFehler(blockedNotice);
    abgeschlosseneLoeschen(moodle, aelterAls: aufbewahrung);
    final zufall = Random.secure();
    _nummer = List.generate(
      32,
      (_) => zufall.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    // Erst der Datensatz, dann die Objektsperre, erst danach der POST. Ein
    // Abbruch zwischen den Dateien hat noch nichts nach Moodle gesendet.
    _speichern(_datei, {
      'id': id,
      'objekt': _objekt,
      'ziel': ziel.toJson(),
      'vorher': vorher,
      'nachher': nachher,
      'status': Schreibstatus.offen.name,
    });
    _speichern(File(sperrpfad), {'id': id});
  }

  void abschliessen() => _statusSetzen(Schreibstatus.bestaetigt);

  /// Acknowledged by Moodle's write response, without an independent read-back.
  void angenommen() => _statusSetzen(Schreibstatus.angenommen);

  /// Nur bei einer ausdrücklichen Antwort, dass Moodle nicht gespeichert hat.
  void verwerfen() => _statusSetzen(Schreibstatus.nichtGespeichert);

  /// Moodle wurde nach dem Senden gelesen und weicht vom Ziel ab: Der Stand ist
  /// bekannt, der Vorgang sperrt nicht mehr.
  void rueckgelesen() => _statusSetzen(Schreibstatus.rueckgelesen);

  void _statusSetzen(Schreibstatus status) {
    final j = _lesen(_datei);
    _speichern(_datei, {...j, 'status': status.name});
  }

  static void _speichern(File datei, Map<String, Object?> j) {
    datei.parent.createSync(recursive: true);
    final temp = File('${datei.path}.tmp');
    temp.writeAsStringSync(jsonEncode(j), flush: true);
    temp.renameSync(datei.path);
  }
}

/// Entwurfsadressen ändern sich bei jedem Formularabruf, nicht der Inhalt.
String normalisiert(String html) => html.replaceAll(
  RegExp(r'/draftfile\.php/\d+/user/draft/\d+/'),
  '/draftfile.php/U/user/draft/X/',
);

String schreibPruefsumme(String text) =>
    sha256.convert(utf8.encode(text)).toString();

/// Vollständiger lesbarer Stand: Editorfelder, Einstellungen und Dateien.
/// Die Adressen des Entwurfsbereichs ändern sich bei jedem Formularabruf.
Map<String, String> schreibStand(String stand) {
  final result = <String, String>{};
  final d = Directory(stand);
  for (final f
      in d.listSync(recursive: true, followLinks: false).whereType<File>()) {
    final name = p.relative(f.path, from: stand).split(p.separator).join('/');
    if (!name.contains('/') &&
        name.endsWith('.html') &&
        name != 'formular.html') {
      result['text:$name'] = schreibPruefsumme(
        normalisiert(f.readAsStringSync()),
      );
    } else if (name.startsWith('dateien/') || name.startsWith('bereiche/')) {
      result['datei:$name'] = sha256.convert(f.readAsBytesSync()).toString();
    }
  }
  final einstellungen = File(p.join(stand, 'einstellungen.json'));
  for (final e in jsonDecode(einstellungen.readAsStringSync()) as List) {
    result['einstellung:${e['schluessel']}'] = schreibPruefsumme(
      ohneMarken('${e['auswahlwert'] ?? e['wert']}'),
    );
  }
  final karte = File(p.join(stand, 'lernlandkarte.json'));
  if (karte.existsSync()) {
    result['karte'] = kartenPruefsumme(jsonDecode(karte.readAsStringSync()) as Map);
  }
  return result;
}

/// A learning map in the map format, without the names of its targets: those
/// belong to the activities, not to what was written.
String kartenPruefsumme(Map karte) => schreibPruefsumme(
  jsonEncode({
    ...karte,
    'orte': [
      for (final ort in karte['orte'] as List)
        {...ort as Map, if (ort['ziel'] case final Map ziel) 'ziel': ziel['cmid']},
    ],
  }),
);

bool schreibStandGleich(Map a, Map b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

/// Eine offene Sperre: ein Objekt, an dem ein Schreibvorgang mit unklarem
/// Ausgang steht.
class OffeneSperre {
  OffeneSperre(this.vorgang, this.ziel);
  final String vorgang;

  /// Nur Pfad und Nummern des Objekts, nie ein Name (A1).
  final String ziel;
}

/// Die offenen Sperren dieser Instanz, für die Anzeige in der App (E37). Kein
/// MCP-Werkzeug ruft das auf.
List<OffeneSperre> offeneSperren(MoodleZugang moodle) {
  final ordner = Directory(moodle.schreibvorgaengeOrdner);
  if (!ordner.existsSync()) return const [];
  final aus = <OffeneSperre>[];
  for (final f in ordner.listSync().whereType<File>()) {
    if (!p.basename(f.path).startsWith('ziel-') || !f.path.endsWith('.json')) continue;
    try {
      final nummer = (jsonDecode(f.readAsStringSync()) as Map)['id'];
      if (nummer is! String || !Schreibdatensatz._nummerGueltig(nummer)) continue;
      final v = Schreibdatensatz.laden(moodle, nummer);
      if (v.offen) aus.add(OffeneSperre(nummer, v.ziel.adresse));
    } on MoodleFehler {
      continue; // Gehört zu einer anderen Instanz oder ist beschädigt: nicht anzeigen, nicht anfassen.
    } on FormatException {
      continue;
    }
  }
  return aus;
}

/// Löst die Sperre eines Vorgangs, nur auf einen Mausklick der Lehrkraft in der
/// App: im Dialog der Einstellungen (sperren_dialog.dart) oder in der Rückfrage
/// von `aendern_status` mit `sperre_aufheben`. Nie ohne diesen Klick und nie auf
/// ein Ja im Chat. Der Vorgang bleibt als Nachweis liegen. Danach liest der
/// nächste Vorgang frisch.
void sperreAufheben(MoodleZugang moodle, String nummer) {
  final v = Schreibdatensatz.laden(moodle, nummer);
  if (!v.offen) return;
  v._statusSetzen(Schreibstatus.aufgehoben);
  moodle.protokoll.eintrag(Art.schreiben, 'Sperre aufgehoben (Vorgang ${nummer.substring(0, 8)}), von der Lehrkraft in der App');
}
