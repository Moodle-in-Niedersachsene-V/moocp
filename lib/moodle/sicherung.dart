// Die Sicherung einer einzelnen Aktivität in eine Datei auf dem Rechner.
//
// Ablauf (Schritte 1, 2 und 4 des Sicherungsassistenten, Nutzerdaten aus; die
// Regeln stehen in sicherung_regeln.dart):
//   Kurs und Name prüfen -> Schritt 1 -> Schritt 2 (genau diese Aktivität) ->
//   Bestätigungsseite gegen die Bestellung prüfen -> Freigabe in der App ->
//   Schritt 4 starten -> Fortschritt abfragen -> Datei holen, Größe prüfen.
//
// Der Vorgang steht von Anfang an in vorgaenge.json, auch während auf die
// Freigabe gewartet wird. Bricht der Client ab, bleibt der Eintrag; sicherung_status
// greift ihn wieder auf, ohne die App neu zu starten.
//
// Ablage: <Einstellungsordner>/sicherungen, außerhalb des Arbeitsordners
// (E29). Dateinamen tragen Modul, cmid und Zeitpunkt, sonst nichts.
//
// Gemessen ist der Ablauf bis Schritt 2 (docs/plans/moodle-sicherung-formulare.md).
// Die Stellen mit UNGEMESSEN stehen im Code. Für die Auswahl (`auswahlSichern`)
// gilt: Gemessen sind die Feldnamen und die Reihenfolge der Schema-Seite
// (`setting_section_section_<id>_included` steht vor den Aktivitäten darin) und
// dass Moodle auf Schritt 4 die ganze Auswahl verwirft, wenn der Abschnitt einer
// gewählten Aktivität aus ist (darum schaltet `schemaWahl` ihn als Rahmen ein,
// ohne seine übrigen Aktivitäten). Ungemessen: ob Moodle den Rahmen so hält, was
// Schritt 4 dann genau ausweist (`bestaetigungWahlFehler` bricht bei Abweichung
// ab), ob der Kursweg ohne `cm` wie der Aktivitätsweg antwortet, die Stelle des
// `_userinfo`-Felds je Abschnitt, ob versteckte oder gelöschte Aktivitäten auf
// der Auswahlseite anders geführt werden als in `kursLesen`, der Dateiname einer
// Kurssicherung, bei Unterabschnitten die Feldreihenfolge und die Rahmen (aus
// dem Quelltext von Moodle, siehe `auswahlAufSeite`), die Dauer (Zeitlimit der Anfrage eine Minute, danach zeigt
// `sicherung_status` den Stand) und eine Änderung im Kurs zwischen Schritt 2 und 4.
// Nutzerdaten-Optionen: nur `users` und `enrolments` sind gemessen.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../freigabe.dart';
import 'backup_badge_stripper.dart';
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'senden.dart';
import 'sicherung_regeln.dart';
import 'wiederherstellung_regeln.dart';
import 'wiederherstellung_fragen.dart';

/// Vorgänge, die gerade laufen (Freigabe oder Abfrage) in dieser Sitzung der App.
final Set<String> _laufend = {};

/// Ob in dieser App gerade eine Sicherung läuft (sicherung_loeschen wartet dann ab).
bool get sicherungLaeuft => _laufend.isNotEmpty;

/// Uhr und Wartezeit. Nur Testnähte: Tests setzen sie auf
/// einen Zeitverlauf, damit Zeitlimit und Stillstand ohne echtes Warten laufen.
DateTime Function() jetzt = DateTime.now;
Future<void> Function(Duration d) schlafe = (d) => Future<void>.delayed(d);

/// Ein Sicherungsvorgang mit Kennzahlen und Prüfbefunden. Wiederherstellungen
/// behalten zusätzlich ihre Quellaufnahme für eine spätere Rückleseprobe.
class Vorgang {
  Vorgang({
    required this.id,
    required this.kurs,
    required this.cmid,
    required this.datei,
    required this.stand,
    required this.begonnen,
    DateTime? aktualisiert,
    this.backupid,
    this.kontext,
    this.fortschritt,
    this.fortschrittSeit,
    this.dateiname,
    this.text = '',
    this.bytes,
    this.verified = false,
    this.auswahl,
    this.wiederherstellung,
    this.wiederherstellungDatei,
    this.vorherCmids,
    this.vorherAbschnitte,
    this.importierteAktivitaeten,
    this.wiederherstellungAktivitaeten,
    this.fingerabdruck,
    this.wiederholungVon,
    this.profilKennung,
    this.instanzAdresse,
    this.quizQuellen,
    this.herkunftEigen = false,
    this.sichtbarkeit = WiederherstellungsSichtbarkeit.verborgen,
    this.loeschend = false,
    this.courseBadges = false,
    this.pruefsumme,
  }) : aktualisiert = aktualisiert ?? begonnen;

  final String id;
  final int kurs;
  final int cmid;

  /// Pfad der Datei relativ zum Sicherungsordner, mit „/" getrennt.
  final String datei;
  SicherungStand stand;
  final DateTime begonnen;
  DateTime aktualisiert;

  /// Moodle-Nummer der Sicherung und Kontext-Nummer, für die Abfrage.
  String? backupid;
  int? kontext;

  /// Letzter Fortschrittswert (0 bis 1) und der Zeitpunkt, seit dem er unverändert
  /// ist. Daraus entsteht der Stillstandshinweis.
  double? fortschritt;
  DateTime? fortschrittSeit;

  /// Dateiname, den Moodle für die Sicherung führt (setting_root_filename).
  String? dateiname;

  /// SHA-256 der heruntergeladenen und geprüften Datei. Daran erkennt die Wiederherstellung
  /// eine eigene Sicherung (sicherungsHerkunft): Ein Austausch der Datei ändert die Prüfsumme.
  String? pruefsumme;

  /// Ein fester, kurzer Hinweis zum Stand. Ohne Inhalte aus Moodle.
  String text;
  int? bytes;
  bool verified;

  /// Bei einer Auswahl aus dem Kurs (sichern_auswahl) statt der einen cmid: Art und Zahlen.
  String? auswahl;

  /// Nur bei einer Wiederherstellung (wiederherstellung.dart): ihr Stand, die
  /// Laufzeitkennung von Moodle und die Nummern der Aktivitäten im Zielkurs vor
  /// dem Start. Die Sicherung nutzt diese Felder nicht.
  WiederherstellungStand? wiederherstellung;
  String? wiederherstellungDatei;
  List<int>? vorherCmids;
  List<int>? vorherAbschnitte;

  /// Beim Gegenlesen bestätigte Importziele; null bei Altvorgängen.
  List<WiederhergestellteAktivitaet>? importierteAktivitaeten;
  List<ArchivAktivitaet>? wiederherstellungAktivitaeten;

  /// Doppelstart-Schutz: Inhalts- und Zielschlüssel (fingerabdruck) und
  /// bei einer bewusst wiederholten Wiederherstellung die Nummer des überholten Vorgangs.
  String? fingerabdruck;
  String? wiederholungVon;

  /// Stabile Zielidentität; null bei Altvorgängen mit Anzeigenamen im Fingerabdruck.
  String? profilKennung;

  /// Normalisierte tatsächliche Moodle-Basisadresse einschließlich Installationspfad.
  String? instanzAdresse;

  /// Quellfragen bleiben auch ohne laufende Sitzung für den Vergleich verfügbar.
  Map<String, List<QuizFrage>>? quizQuellen;

  /// Die Fragenherkunft war vor dem Start als eigen belegt; bleibt für spätere Statusabfragen erhalten.
  bool herkunftEigen;

  /// Altvorgänge behalten das bisherige Verbergen, auch nach einem Neustart.
  WiederherstellungsSichtbarkeit sichtbarkeit;

  /// Ein löschender Weg (ersetzen): Alles, was in [vorherCmids] steht, sollte
  /// nach dem Lauf aus dem Kurs verschwunden sein. Gespeichert, damit auch eine
  /// spätere Statusabfrage (nach einem Neustart) die Rückleseprobe führt.
  bool loeschend;

  /// The restored file carries course badges. Their state is not read back, so
  /// the result says so, also in a status check after a restart.
  bool courseBadges;

  Map<String, Object?> zuJson() => {
        'id': id,
        'kurs': kurs,
        'cmid': cmid,
        'datei': datei,
        'stand': stand.name,
        'begonnen': begonnen.toIso8601String(),
        'aktualisiert': aktualisiert.toIso8601String(),
        'backupid': backupid,
        'kontext': kontext,
        'fortschritt': fortschritt,
        'fortschritt_seit': fortschrittSeit?.toIso8601String(),
        'dateiname': dateiname,
        'text': text,
        'bytes': bytes,
        'verified': verified,
        'auswahl': auswahl,
        'wiederherstellung_status': wiederherstellung?.name,
        'wiederherstellung_laufzeit': wiederherstellungDatei,
        'vorher_cmids': vorherCmids,
        if (vorherAbschnitte != null) 'vorher_abschnitte': vorherAbschnitte,
        'importierte_aktivitaeten': importierteAktivitaeten
        ?.map((a) => {'cmid': a.cmid, 'modul': a.modul, 'titel': a.titel})
        .toList(),
        'wiederherstellung_aktivitaeten': wiederherstellungAktivitaeten?.map((a) => {'modul': a.modul, 'titel': a.titel}).toList(),
        'fingerabdruck': fingerabdruck,
        'wiederholung_von': wiederholungVon,
        'profil_kennung': profilKennung,
        'instanz_adresse': instanzAdresse,
        'herkunft_eigen': herkunftEigen,
        'sichtbarkeit': sichtbarkeit.wert,
        'loeschend': loeschend,
        'course_badges': courseBadges,
        'pruefsumme': pruefsumme,
        'quiz_quellen': quizQuellen?.map((titel, fragen) => MapEntry(titel, [
              for (final f in fragen) {'name': f.name, 'sachnummer': f.sachnummer, 'zufall': f.zufall, 'lokal': f.lokal},
            ])),
      };

  static Vorgang? ausJson(Object? o) {
    if (o is! Map) return null;
    final stand = SicherungStand.aus(o['stand'] as String?);
    final id = o['id'], kurs = o['kurs'], cmid = o['cmid'], datei = o['datei'];
    if (stand == null || id is! String || kurs is! int || cmid is! int || datei is! String) return null;
    return Vorgang(
      id: id,
      kurs: kurs,
      cmid: cmid,
      datei: datei,
      stand: stand,
      begonnen: DateTime.tryParse('${o['begonnen']}') ?? DateTime.now(),
      aktualisiert: DateTime.tryParse('${o['aktualisiert']}'),
      backupid: o['backupid'] as String?,
      kontext: o['kontext'] as int?,
      fortschritt: (o['fortschritt'] as num?)?.toDouble(),
      fortschrittSeit: DateTime.tryParse('${o['fortschritt_seit']}'),
      dateiname: o['dateiname'] as String?,
      text: o['text'] as String? ?? '',
      bytes: o['bytes'] as int?,
      verified: o['verified'] == true,
      auswahl: o['auswahl'] as String?,
      wiederherstellung: WiederherstellungStand.aus(o['wiederherstellung_status'] as String?),
      wiederherstellungDatei: o['wiederherstellung_laufzeit'] as String?,
      vorherCmids: (o['vorher_cmids'] as List?)?.whereType<int>().toList(),
      vorherAbschnitte: (o['vorher_abschnitte'] as List?)?.whereType<int>().toList(),
      importierteAktivitaeten: (o['importierte_aktivitaeten'] as List?)
          ?.whereType<Map>()
          .where(
            (a) =>
                a['cmid'] is int &&
                a['modul'] is String &&
                a['titel'] is String,
          )
          .map(
            (a) => (
              cmid: a['cmid'] as int,
              modul: a['modul'] as String,
              titel: a['titel'] as String,
            ),
          ).toList(),
      wiederherstellungAktivitaeten: (o['wiederherstellung_aktivitaeten'] as List?)
          ?.whereType<Map>()
          .where((a) => a['modul'] is String && a['titel'] is String)
          .map((a) => (modul: a['modul'] as String, titel: a['titel'] as String))
          .toList(),
      fingerabdruck: o['fingerabdruck'] as String?,
      wiederholungVon: o['wiederholung_von'] as String?,
      profilKennung: o['profil_kennung'] as String?,
      instanzAdresse: o['instanz_adresse'] as String?,
      herkunftEigen: o['herkunft_eigen'] == true,
      sichtbarkeit: WiederherstellungsSichtbarkeit.aus(o['sichtbarkeit'] as String? ?? 'verborgen'),
      loeschend: o['loeschend'] == true,
      courseBadges: o['course_badges'] == true,
      pruefsumme: o['pruefsumme'] as String?,
      quizQuellen: _quizQuellenAus(o['quiz_quellen']),
    );
  }
}

Map<String, List<QuizFrage>>? _quizQuellenAus(Object? o) {
  if (o is! Map) return null;
  return {
    for (final e in o.entries)
      if (e.key is String && e.value is List)
        e.key as String: [
          for (final f in (e.value as List).whereType<Map>())
            if (f['name'] is String && f['zufall'] is bool)
              (name: f['name'] as String, sachnummer: f['sachnummer'] as String?, zufall: f['zufall'] as bool, lokal: f['lokal'] as bool?),
        ],
  };
}

/// Alle Vorgänge im Sicherungsordner, in vorgaenge.json. Geschrieben wird über
/// eine Datei .tmp, die dann umbenannt wird; ein Absturz hinterlässt also
/// entweder den alten oder den neuen Stand.
class Vorgaenge {
  Vorgaenge(this.ordner, {this.profilKennung, this.instanzBasis});

  final String ordner;
  final String? profilKennung;

  /// Der angemeldete Zugang kann nach Abmelden eine andere Basis haben. Darum
  /// wird vor dem Fortsetzen stets die aktuelle Basis gelesen.
  final Uri? Function()? instanzBasis;

  String? get instanzAdresse {
    final basis = instanzBasis?.call();
    if (basis == null || basis.host.isEmpty || !{'https', 'http'}.contains(basis.scheme)) return null;
    final pfad = basis.normalizePath().path.replaceFirst(RegExp(r'/+$'), '');
    return Uri(scheme: basis.scheme, host: basis.host, port: basis.hasPort ? basis.port : null, path: pfad).toString();
  }

  bool _passt(Vorgang v) =>
      (profilKennung == null || v.profilKennung == profilKennung) &&
      (instanzBasis == null || (instanzAdresse != null && v.instanzAdresse == instanzAdresse));

  /// Prüft erneut, bevor ein Hintergrundvorgang Moodle anfragt oder verändert.
  void pruefeBindung(Vorgang v) {
    if (!_passt(v)) {
      throw MoodleFehler('Der Vorgang gehört nicht zur aktuell angemeldeten Moodle-Instanz. Nichts weiter ausgeführt.');
    }
  }

  // Alle MCP-Sitzungen und Profile teilen dieselbe Datei. Eine Änderung liest
  // unter dieser Sperre frisch und ersetzt nur ihren eigenen Vorgang, damit
  // ein alter Sitzungsstand keine neueren Vorgänge überschreibt.
  static final Map<String, Future<void>> _schreibend = {};
  String get _schluessel => p.normalize(p.absolute(ordner));
  File get _datei => File(p.join(ordner, 'vorgaenge.json'));

  Future<List<Vorgang>> _lesen() async {
    if (!await _datei.exists()) return [];
    final Object? roh;
    try {
      roh = jsonDecode(await _datei.readAsString());
    } catch (_) {
      throw MoodleFehler('vorgaenge.json im Sicherungsordner ist beschädigt. Nichts geändert.');
    }
    if (roh is! List) {
      throw MoodleFehler('vorgaenge.json im Sicherungsordner ist beschädigt. Nichts geändert.');
    }
    return [for (final x in roh) if (Vorgang.ausJson(x) case final Vorgang v) v];
  }

  Future<List<Vorgang>> _alle() async {
    final vorher = _schreibend[_schluessel];
    if (vorher != null) {
      try {
        await vorher;
      } catch (_) {
        // Der Schreibaufruf hat den Fehler bereits gemeldet. Frisch lesen
        // entscheidet, ob die Datei inzwischen wieder nutzbar ist.
      }
    }
    return _lesen();
  }

  Future<List<Vorgang>> alle() async => [
    for (final v in await _alle())
      if (_passt(v)) v,
  ];

  /// Alte Vorgänge ohne Profilbindung dürfen sperren, aber keine Statusabfrage
  /// auf einer möglicherweise falschen Instanz auslösen.
  Future<List<Vorgang>> alleFuerDoppelstart() async => [
    for (final v in await _alle())
      if ((profilKennung == null || v.profilKennung == null || v.profilKennung == profilKennung) &&
          (instanzBasis == null || v.instanzAdresse == null || v.instanzAdresse == instanzAdresse)) v,
  ];

  /// Woher die Sicherungsdatei [datei] (relativ zum Sicherungsordner) kommt, an ihrer
  /// Prüfsumme [pruefsumme] gemessen. Alle Sicherungen im Ordner zählen, auch die eines
  /// anderen Profils: Sie stammen ebenso von moocp. Nur ein fertiger, geprüfter Vorgang
  /// macht eine Datei zur eigenen.
  Future<SicherungsHerkunft> herkunft(String datei, String pruefsumme) async => sicherungsHerkunft([
        for (final v in await _alle())
          if (v.wiederherstellung == null)
            (datei: v.datei, pruefsumme: v.stand == SicherungStand.fertig && v.verified ? v.pruefsumme : null),
      ], datei, pruefsumme);

  Future<Vorgang?> finde(String id) async {
    for (final v in await alle()) {
      if (v.id == id) return v;
    }
    return null;
  }

  Future<Vorgang> neu({required int kurs, required int cmid, required String datei, String? auswahl}) async {
    final v = Vorgang(
      id: '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}'
          '${Random.secure().nextInt(0xffff).toRadixString(36)}',
      kurs: kurs,
      cmid: cmid,
      datei: datei,
      stand: SicherungStand.anstehend,
      begonnen: DateTime.now(),
      auswahl: auswahl,
      profilKennung: profilKennung,
      instanzAdresse: instanzAdresse,
    );
    await _speichern(v);
    return v;
  }

  /// Ein Vorgang für die Wiederherstellung. Die Datei liegt relativ zum
  /// Sicherungsordner; der Kurs ist der Zielkurs.
  Future<Vorgang> neuWiederherstellung({
    required int kurs,
    required String datei,
    String? fingerabdruck,
    String? wiederholungVon,
    String? profilKennung,
    Map<String, List<QuizFrage>>? quizQuellen,
    bool herkunftEigen = false,
    // Nur die Ablage hat eine Vorgabe; wiederherstellen() nennt die Wahl der
    // Lehrkraft immer ausdrücklich (WiederherstellungsSichtbarkeit.aus).
    WiederherstellungsSichtbarkeit sichtbarkeit = WiederherstellungsSichtbarkeit.wieQuelle,
    bool loeschend = false,
    bool courseBadges = false,
  }) async {
    final v = await neu(kurs: kurs, cmid: 0, datei: datei);
    v.wiederherstellung = WiederherstellungStand.anstehend;
    v.fingerabdruck = fingerabdruck;
    v.wiederholungVon = wiederholungVon;
    v.profilKennung = profilKennung ?? this.profilKennung;
    v.quizQuellen = quizQuellen;
    v.herkunftEigen = herkunftEigen;
    v.sichtbarkeit = sichtbarkeit;
    v.loeschend = loeschend;
    v.courseBadges = courseBadges;
    await _speichern(v);
    return v;
  }

  Future<void> aktualisieren(
    Vorgang v, {
    SicherungStand? stand,
    String? text,
    String? backupid,
    int? kontext,
    double? fortschritt,
    DateTime? fortschrittSeit,
    String? dateiname,
    int? bytes,
    bool? verified,
    String? pruefsumme,
    WiederherstellungStand? wiederherstellung,
    String? wiederherstellungDatei,
    List<int>? vorherCmids,
    List<int>? vorherAbschnitte,
    List<ArchivAktivitaet>? wiederherstellungAktivitaeten,
  }) async {
    if (pruefsumme != null) v.pruefsumme = pruefsumme;
    if (wiederherstellung != null) v.wiederherstellung = wiederherstellung;
    if (wiederherstellungDatei != null) v.wiederherstellungDatei = wiederherstellungDatei;
    if (vorherCmids != null) v.vorherCmids = vorherCmids;
    if (vorherAbschnitte != null) v.vorherAbschnitte = vorherAbschnitte;
    if (wiederherstellungAktivitaeten != null) v.wiederherstellungAktivitaeten = wiederherstellungAktivitaeten;
    if (stand != null) v.stand = stand;
    if (text != null) v.text = text;
    if (backupid != null) v.backupid = backupid;
    if (kontext != null) v.kontext = kontext;
    if (fortschritt != null) v.fortschritt = fortschritt;
    if (fortschrittSeit != null) v.fortschrittSeit = fortschrittSeit;
    if (dateiname != null) v.dateiname = dateiname;
    if (bytes != null) v.bytes = bytes;
    if (verified != null) v.verified = verified;
    v.aktualisiert = DateTime.now();
    await _speichern(v);
  }

  /// Hängt einen Befund unter der Speichersperre an den frischen Vorgang an.
  /// Parallele Reparaturen verschiedener Aktivitäten dürfen einander nicht verdrängen.
  /// Mit [ersetzt] (der Anfang der Befundzeile) fällt ein früherer Befund mit demselben
  /// Anfang weg: Der Status wächst sonst mit jeder Reparatur derselben Aktivität.
  static String _ohneBefund(String text, String anfang) {
    // Ein Befund reicht bis zur nächsten Zeile, die mit „Anhangsreparatur: " beginnt.
    const kopf = 'Anhangsreparatur: ';
    final zeilen = text.split('\n');
    final aus = <String>[];
    var weg = false;
    for (final z in zeilen) {
      if (z.startsWith(kopf)) weg = z.startsWith(anfang);
      if (!weg) aus.add(z);
    }
    return aus.join('\n');
  }

  Future<void> befundAnhaengen(Vorgang v, String befund, {String? ersetzt}) =>
      _speichern(v, befund: befund, ersetzt: ersetzt);

  Future<void> _speichern(Vorgang v, {String? befund, String? ersetzt}) {
    final vorher = _schreibend[_schluessel] ?? Future<void>.value();
    final schreiben = vorher.catchError((Object _) {
      // Ein früher fehlgeschlagener Auftrag meldet seinen Fehler selbst; ein
      // späterer Auftrag darf nach Behebung der Datei wieder speichern.
    }).then((_) async {
      final liste = await _lesen();
      final i = liste.indexWhere((x) => x.id == v.id);
      if (befund != null) {
        if (i < 0) throw MoodleFehler('Der Vorgang fehlt; Reparaturbefund konnte nicht gespeichert werden.');
        final frisch = liste[i];
        pruefeBindung(frisch);
        frisch.text = '${ersetzt == null ? frisch.text : _ohneBefund(frisch.text, ersetzt)}\n$befund';
        frisch.aktualisiert = DateTime.now();
      } else if (i < 0) {
        liste.add(v);
      } else {
        liste[i] = v;
      }
      await Directory(ordner).create(recursive: true);
      final tmp = File('${_datei.path}.tmp');
      await tmp.writeAsString(jsonEncode([for (final x in liste) x.zuJson()]), flush: true);
      await tmp.rename(_datei.path);
    });
    _schreibend[_schluessel] = schreiben;
    return schreiben;
  }
}

/// Die Angaben der Doppelstart-Prüfung zu allen Vorgängen, in der gespeicherten Reihenfolge.
List<DoppelstartEintrag> doppelstartEintraege(Iterable<Vorgang> alle) => [
      for (final v in alle)
        (
          id: v.id,
          fingerabdruck: v.fingerabdruck,
          wiederholungVon: v.wiederholungVon,
          stand: v.wiederherstellung,
          kurs: v.kurs,
        ),
    ];

/// Ein Dateiname, den es in [ordner] noch nicht gibt, auch nicht als Teil einer
/// laufenden Übertragung. Nie überschreiben: aus `x.mbz` wird `x-2.mbz`.
Future<String> freierName(String ordner, String basis) async {
  final stamm = basis.endsWith('.mbz') ? basis.substring(0, basis.length - 4) : basis;
  var name = basis;
  var n = 2;
  while (await File(p.join(ordner, name)).exists() || await File(p.join(ordner, '$name.teil')).exists()) {
    name = '$stamm-$n.mbz';
    n++;
  }
  return name;
}

/// Die Antwortseite einer Sicherung: Ziel, Felder, Seitenangaben.
({String aktion, Felder felder, Seitenangaben seite}) seiteVon(Antwort r) {
  final dom.Element? form = hauptformular(html_parser.parse(r.text));
  if (form == null) {
    throw MoodleFehler('Moodle liefert kein Sicherungsformular. Ist die Aktivität für diese Sitzung sicherbar?');
  }
  final action = form.attributes['action'];
  return (
    aktion: action == null ? r.pfad.split('?').first : aktionsPfad(r, action),
    felder: formularFelder(form),
    seite: Seitenangaben.aus(r.text),
  );
}

/// Was die Freigabe über die Nutzerdaten sagt: nur, was die App tut. Dass die Datei frei
/// von Nutzerdaten ist, steht erst im Ergebnis, nach der Prüfung der heruntergeladenen
/// Datei, und auch dort mit dem, was die Prüfung nicht sieht.
List<String> _nutzerdatenPunkte(Felder confirmation) => [
  'Die App wählt in Moodle „ohne Nutzerdaten" (keine Teilnehmenden, Abgaben, Bewertungen) und prüft die Datei '
      'nach dem Herunterladen darauf. Im Kurs ändert sich nichts.',
  sicherungAusgeschaltet,
  courseBadgesNote(confirmation),
  archivAutorenHinweis,
];

/// Bricht ab, bevor etwas gesendet wird, wenn `setting_root_users` einen anderen Wert
/// als 0 hat oder fehlt, während eine Nutzerdaten-Option an ist ([nutzerdatenPflichtFehler]).
/// Fehlt das Feld ohne eingeschaltete Option, ist das ein Konto ohne Nutzerdaten-Recht
/// und die Sicherung läuft weiter; die Prüfung des Archivs bleibt.
void _nutzerdatenPflicht(Felder f) {
  final fehler = nutzerdatenPflichtFehler(f);
  if (fehler != null) throw MoodleFehler('Abgebrochen, nichts gesichert: $fehler');
}

/// The fields of step 1: user data off, course badges on only for a whole course
/// ([setCourseBadges]).
Felder _firstStepFields(Formular page, {bool courseBadges = false}) {
  final fields = nutzerdatenAus(page.felder);
  setCourseBadges(page.form, fields, on: courseBadges);
  return fields;
}

/// Schritte 1 und 2 für genau eine Aktivität, ohne Nutzerdaten, bis zur
/// geprüften Bestätigungsseite. Gestartet ist danach noch nichts.
Future<
    ({
      ({String aktion, Felder felder, Seitenangaben seite}) s4,
      String backupid,
      int kontext,
      String dateiname,
    })> _aktivitaetBestellen(MoodleZugang moodle, {required int kurs, required int cmid}) async {
  // Schritt 1: Nutzerdaten aus, weiter.
  final f1 = await formularHolen(moodle, '/backup/backup.php?id=$kurs&cm=$cmid');
  if (schrittVon(f1.felder) != '1') {
    throw MoodleFehler('Die Sicherung beginnt nicht auf Schritt 1. Nichts gestartet.');
  }
  // Geprüft wird, was gesendet wird: Moodle kreuzt „Nutzerdaten" für eine Lehrkraft mit dem
  // Recht dazu vorab an (gemessen); erst nutzerdatenAus schaltet es aus.
  final senden1 = _firstStepFields(f1);
  _nutzerdatenPflicht(senden1);
  final r2 = await moodle.senden(f1.aktion, [...senden1, const MapEntry('submitbutton', 'Weiter')]);
  final s2 = seiteVon(r2);
  if (schrittVon(s2.felder) != '2') {
    throw MoodleFehler('Die Auswahlseite der Sicherung kommt nicht wie gemessen. Nichts gestartet.');
  }
  _nutzerdatenPflicht(s2.felder);

  // Schritt 2: genau diese Aktivität.
  final auswahl = schemaAuswahl(s2.felder, cmid: cmid);
  if (auswahl == null) {
    throw MoodleFehler('Die Aktivität cmid $cmid fehlt auf der Auswahlseite der Sicherung. Nichts gestartet.');
  }
  final r4 = await moodle.senden(s2.aktion, [...auswahl, const MapEntry('submitbutton', 'Weiter')]);
  final s4 = seiteVon(r4);

  // Bestätigungsseite gegen die Bestellung prüfen, bevor etwas ausgeführt wird.
  final fehler = bestaetigungFehler(s4.felder, cmid: cmid);
  if (fehler != null) throw MoodleFehler('Abgebrochen, nichts gesichert: $fehler');
  final backupid = wertIn(s4.felder, 'backup');
  final kontext = int.tryParse(s4.seite.kontext ?? '');
  final dateiname = wertIn(s4.felder, 'setting_root_filename');
  if (backupid == null || backupid.isEmpty || kontext == null || dateiname == null) {
    throw MoodleFehler('Moodle nennt auf der Bestätigungsseite Nummer, Kontext oder Dateinamen nicht. Nichts gestartet.');
  }
  return (s4: s4, backupid: backupid, kontext: kontext, dateiname: dateiname);
}

/// Eine Sicherung nur zum Nachsehen (kategorie_loeschen): die Aktivität ohne
/// Nutzerdaten, ohne eigene Freigabe -- sie ändert im Kurs nichts und gehört zur
/// Freigabe des Werkzeugs. Gibt das geprüfte Archiv zurück; die Datei auf dem
/// Rechner ist danach in jedem Fall wieder weg. Moodle behält seine Kopie im
/// Sicherungsbereich; der Vorgang [id] steht in [vorgaenge], damit
/// sicherung_loeschen sie löschen kann. Wirft, wenn kein vollständiges, geprüftes
/// Archiv zustande kommt.
Future<({Uint8List archiv, String id, String dateiname})> pruefSicherung(
  MoodleZugang moodle,
  Vorgaenge vorgaenge, {
  required int kurs,
  required int cmid,
}) async {
  final (:s4, :backupid, :kontext, :dateiname) = await _aktivitaetBestellen(moodle, kurs: kurs, cmid: cmid);
  await Directory(vorgaenge.ordner).create(recursive: true);
  final datei = await freierName(vorgaenge.ordner, sicherungsName('pruefung', cmid, DateTime.now()));
  final vg = await vorgaenge.neu(kurs: kurs, cmid: cmid, datei: datei);
  final ziel = File(p.join(vorgaenge.ordner, datei));
  _laufend.add(vg.id);
  try {
    await vorgaenge.aktualisieren(vg,
        stand: SicherungStand.laufend, backupid: backupid, kontext: kontext, dateiname: dateiname);
    verbotenAblehnen(await moodle.senden(s4.aktion, [...s4.felder, const MapEntry('submitbutton', 'Weiter')]));
    final text = await _warten(moodle, vorgaenge, vg, gesamt: const Duration(minutes: 3));
    if (vg.stand != SicherungStand.fertig || !vg.verified) throw MoodleFehler(text);
    return (archiv: await ziel.readAsBytes(), id: vg.id, dateiname: dateiname);
  } finally {
    _laufend.remove(vg.id);
    for (final f in [ziel, File('${ziel.path}.teil')]) {
      if (await f.exists()) await f.delete();
    }
    // Kein offener Vorgang: sicherung_status lüde die Datei sonst wieder auf den Rechner.
    await vorgaenge.aktualisieren(vg,
        stand: vg.stand == SicherungStand.fertig ? null : SicherungStand.fehlgeschlagen,
        text: 'Prüfsicherung für kategorie_loeschen; die Datei auf dem Rechner ist entfernt.');
  }
}

/// Sichert eine Aktivität. Gibt den Ergebnistext zurück; wartet höchstens auf
/// Freigabe und Sicherung. Danach läuft nichts mehr ohne den Vorgang in
/// [vorgaenge] -- sicherung_status nimmt ihn wieder auf.
Future<String> aktivitaetSichern(
  MoodleZugang moodle,
  Freigaben freigaben,
  Vorgaenge vorgaenge, {
  required int kurs,
  required int cmid,
  required String name,
  String? zielOrdner,
  void Function(String vorgangId)? beiVorgang,
}) async {
  final ziel = zielOrdnerPruefen(zielOrdner);
  if (ziel == null) {
    throw MoodleFehler('ziel_ordner ist ungültig: nur Ordnernamen relativ zum Sicherungsordner, ohne „..", '
        'ohne Laufwerk und ohne Sonderzeichen.');
  }
  final k = await kursLesen(moodle, kurs);
  // Eine Fragensammlung steht nicht in der Kursstruktur; erst dann die Sammlungen lesen.
  final a = k.nachCmid.containsKey(cmid)
      ? sicherbareAktivitaeten(k, const [])[cmid]
      : sicherbareAktivitaeten(k, await fragensammlungenLesen(moodle, kurs))[cmid];
  if (a == null) {
    throw MoodleFehler('cmid $cmid gibt es in Kurs $kurs nicht. Nummer prüfen (kurs_uebersicht, fragensammlungen).');
  }
  nameBestaetigen(name, a.name, 'cmid $cmid');

  final (:s4, :backupid, :kontext, :dateiname) = await _aktivitaetBestellen(moodle, kurs: kurs, cmid: cmid);

  // Name der Datei: Modul, cmid und Zeit. Kein Kurs-, Personen- oder Aktivitätsname.
  final ordner = p.join(vorgaenge.ordner, ziel);
  await Directory(ordner).create(recursive: true);
  final dateiName = await freierName(ordner, sicherungsName(a.modul, cmid, DateTime.now()));
  final vg = await vorgaenge.neu(kurs: kurs, cmid: cmid, datei: ziel.isEmpty ? dateiName : '$ziel/$dateiName');
  beiVorgang?.call(vg.id);
  final kursText = await kursBezeichnung(moodle, kurs);
  return _nachFreigabe(moodle, freigaben, vorgaenge, vg,
      s4: s4,
      backupid: backupid,
      kontext: kontext,
      dateiname: dateiname,
      punkte: [
        'Sicherung der Aktivität „${a.name}" (cmid $cmid, $kursText)',
        ..._nutzerdatenPunkte(s4.felder),
        gruppierungsHinweis,
        'Datei: Sicherungsordner der App${ziel.isEmpty ? '' : '/$ziel'}, Name $dateiName',
      ]);
}

/// Was sich in Kurs [k] sichern lässt, nach cmid: jede Aktivität der Kursstruktur
/// und jede geteilte Fragensammlung aus [sammlungen] (Modul `qbank`).
/// `core_courseformat_get_state` führt Fragensammlungen nicht ([Fragensammlung]),
/// die Auswahlseite der Sicherung schon: Ohne sie ließe sich eine Sammlung nicht
/// sichern, und der Abgleich „ganzer Kurs" bräche in jedem Kurs mit Sammlung ab.
/// Gemessen: Die Auswahlseite führt die Sammlungen in einem eigenen Abschnitt, der
/// nicht auf der Kursseite steht; eine Sammlung lässt sich allein (`&cm=`) und mit
/// dem ganzen Kurs sichern, und das Archiv enthält sie als Aktivität `qbank`.
/// Die eigene Sammlung eines Tests ist keine Aktivität; sie geht mit dem Test.
Map<int, ({String modul, String name})> sicherbareAktivitaeten(KursStruktur k, List<Fragensammlung> sammlungen) => {
      for (final s in sammlungen)
        if (s.geteilt) s.cmid: (modul: 'qbank', name: s.name),
      for (final c in k.nachCmid.values) c.cmid: (modul: c.modul, name: c.name),
    };

/// Die Gliederung von Kurs [k] für die Regeln der Auswahl: Welcher Abschnitt
/// jede Aktivität führt und welche Aktivität jeden Unterabschnitt trägt.
Gliederung gliederungVon(KursStruktur k) => (
      abschnittJe: {for (final a in k.abschnitte) for (final c in a.aktivitaeten) c.cmid: a.id},
      traeger: {for (final c in k.nachCmid.values) if (c.unterabschnittId != null) c.unterabschnittId!: c.cmid},
    );

/// Die Meldung, wenn die Auswahlseite der Sicherung ([seite]) andere Aktivitäten
/// führt als die Kursübersicht samt Fragensammlungen ([kurs]); `null`, wenn beide
/// übereinstimmen. Sie nennt die abweichenden Nummern getrennt nach Herkunft, damit
/// sich die Ursache ohne Raten finden lässt, und nur Nummern: Die Namen der Seite
/// braucht dafür niemand.
String? ganzerKursAbweichung({required Set<int> seite, required Set<int> kurs}) {
  final nurSeite = seite.difference(kurs).toList()..sort();
  final nurKurs = kurs.difference(seite).toList()..sort();
  if (nurSeite.isEmpty && nurKurs.isEmpty) return null;
  return [
    'Die Auswahlseite nennt andere Aktivitäten als die Kursübersicht. Nichts gestartet.',
    if (nurSeite.isNotEmpty) 'Nur auf der Auswahlseite: cmid ${nurSeite.join(', ')}.',
    if (nurKurs.isNotEmpty) 'Nur in der Kursübersicht: cmid ${nurKurs.join(', ')}.',
    'Nummern mit kurs_uebersicht und fragensammlungen prüfen, oder statt ganzer_kurs '
        'die Abschnitte und Aktivitäten einzeln nennen.',
  ].join(' ');
}

/// Der gemeinsame Teil nach der Prüfung: Freigabe in der App, dann Schritt 4
/// starten und auf das Ergebnis warten. Ohne Freigabe nichts an Moodle.
Future<String> _nachFreigabe(
  MoodleZugang moodle,
  Freigaben freigaben,
  Vorgaenge vorgaenge,
  Vorgang vg, {
  required ({String aktion, Felder felder, Seitenangaben seite}) s4,
  required String backupid,
  required int kontext,
  required String dateiname,
  required List<String> punkte,
}) async {
  _laufend.add(vg.id);
  try {
    final ja = await freigaben.anfragen(FreigabeAnfrage(
      testziel: Testziel(kurse: [vg.kurs]),
      titel: 'Sicherung ausführen?',
      punkte: punkte,
      vergleich: const [],
      knopf: 'Sichern',
      ohneEntscheidung: 'wird nichts gesichert',
    ));
    if (!ja) {
      await vorgaenge.aktualisieren(vg,
          stand: SicherungStand.fehlgeschlagen, text: 'Nicht freigegeben; nichts gesichert.');
      return 'Nicht gesichert: in der App abgelehnt oder nicht innerhalb von '
          '${freigaben.frist.inMinutes} Minuten freigegeben. Nichts geändert.';
    }

    // Schritt 4 starten. Ob Moodle den Start angenommen hat, zeigt erst die Abfrage.
    await vorgaenge.aktualisieren(vg,
        stand: SicherungStand.laufend, backupid: backupid, kontext: kontext, dateiname: dateiname);
    try {
      final start = await moodle.senden(s4.aktion, [...s4.felder, const MapEntry('submitbutton', 'Weiter')]);
      if (start.status == 403) {
        const text = 'Moodle hat den Start der Sicherung abgelehnt (HTTP 403). Nichts gesichert.';
        await vorgaenge.aktualisieren(vg, stand: SicherungStand.fehlgeschlagen, text: text);
        return 'Abgelehnt (Nummer ${vg.id}): $text';
      }
    } on MoodleFehler {
      await vorgaenge.aktualisieren(vg,
          stand: SicherungStand.unklar, text: 'Der Start ist nicht bestätigt; sicherung_status prüft erneut.');
      rethrow;
    }
    return await _warten(moodle, vorgaenge, vg);
  } finally {
    _laufend.remove(vg.id);
  }
}

/// Sichert mehrere Aktivitäten, Abschnitte oder den ganzen Kurs in eine Datei
/// (sichern_auswahl). Der Ablauf läuft über `/backup/backup.php?id=KURS` ohne
/// cm, Schritte 1, 2 und 4, Nutzerdaten aus.
///
/// Ohne [aktivitaeten] und [abschnitte], mit [ganzerKurs]: der ganze Kurs. Mit
/// Angaben und [ganzerKurs]: der Kurs, eingeschränkt auf die Auswahl (die Art
/// bleibt „Kurs"). Ein Abschnitt nimmt alle seine Aktivitäten mit.
Future<String> auswahlSichern(
  MoodleZugang moodle,
  Freigaben freigaben,
  Vorgaenge vorgaenge, {
  required int kurs,
  required String name,
  required List<({int cmid, String name})> aktivitaeten,
  required List<({int id, String name})> abschnitte,
  required bool ganzerKurs,
  String? zielOrdner,
  void Function(String vorgangId)? beiVorgang,
}) async {
  final ziel = zielOrdnerPruefen(zielOrdner);
  if (ziel == null) {
    throw MoodleFehler('ziel_ordner ist ungültig: nur Ordnernamen relativ zum Sicherungsordner, ohne „..", '
        'ohne Laufwerk und ohne Sonderzeichen.');
  }
  final nurGenannte = aktivitaeten.isNotEmpty || abschnitte.isNotEmpty;
  if (!ganzerKurs && !nurGenannte) {
    throw MoodleFehler('Nichts ausgewählt: aktivitaeten, abschnitte oder ganzer_kurs angeben.');
  }
  final art = auswahlArt(ganzerKurs: ganzerKurs, nurGenannte: nurGenannte);

  // Namen prüfen, bevor etwas bei Moodle geschieht.
  final k = await kursLesen(moodle, kurs);
  nameBestaetigen(name, await kursname(moodle, kurs) ?? '', 'Kurs $kurs');
  // Die Fragensammlungen nur lesen, wenn es auf sie ankommt: beim ganzen Kurs
  // (die Auswahlseite führt sie) und bei einer Nummer, die die Kursstruktur nicht kennt.
  final mitSammlungen = ganzerKurs || aktivitaeten.any((a) => !k.nachCmid.containsKey(a.cmid));
  final teile = sicherbareAktivitaeten(k, mitSammlungen ? await fragensammlungenLesen(moodle, kurs) : const []);
  for (final a in aktivitaeten) {
    final x = teile[a.cmid];
    if (x == null) {
      throw MoodleFehler(
          'cmid ${a.cmid} gibt es in Kurs $kurs nicht. Nummer prüfen (kurs_uebersicht, fragensammlungen).');
    }
    nameBestaetigen(a.name, x.name, 'cmid ${a.cmid}');
  }
  for (final s in abschnitte) {
    final x = k.nachId[s.id];
    if (x == null) throw MoodleFehler('Abschnitt ${s.id} gibt es in Kurs $kurs nicht. Nummer prüfen (kurs_uebersicht).');
    nameBestaetigen(s.name, x.titel, 'Abschnitt ${s.id}');
  }

  // Erwartete Auswahl: bei „nur Genannte" die Angaben plus alle Aktivitäten der
  // genannten Abschnitte. Bei „ganzer Kurs" die Seite selbst, die mit der
  // Kursübersicht verglichen wird.
  final angegebeneAbschnitte = {for (final s in abschnitte) s.id};
  final genannteCmids = {
    for (final a in aktivitaeten) a.cmid,
    for (final s in abschnitte) ...?k.nachId[s.id]?.aktivitaeten.map((x) => x.cmid),
  };

  // Schritt 1: Nutzerdaten aus, weiter.
  final f1 = await formularHolen(moodle, '/backup/backup.php?id=$kurs');
  if (schrittVon(f1.felder) != '1') {
    throw MoodleFehler('Die Sicherung beginnt nicht auf Schritt 1. Nichts gestartet.');
  }
  // Geprüft wird, was gesendet wird: Moodle kreuzt „Nutzerdaten" für eine Lehrkraft mit dem
  // Recht dazu vorab an (gemessen); erst nutzerdatenAus schaltet es aus.
  // Badges gehen nur mit, wenn keine Aktivität fehlt: Ihre Kriterien verlieren
  // sonst die abgewählten Aktivitäten.
  final senden1 = _firstStepFields(f1,
      courseBadges: ganzerKurs && (!nurGenannte || genannteCmids.containsAll(teile.keys)));
  _nutzerdatenPflicht(senden1);
  final r2 = await moodle.senden(f1.aktion, [...senden1, const MapEntry('submitbutton', 'Weiter')]);
  final s2 = seiteVon(r2);
  if (schrittVon(s2.felder) != '2') {
    throw MoodleFehler('Die Auswahlseite der Sicherung kommt nicht wie gemessen. Nichts gestartet.');
  }
  _nutzerdatenPflicht(s2.felder);

  final seiteCmids = eingeschlosseneAktivitaeten(s2.felder).keys.toSet();
  final seiteAbschnitte = eingeschlosseneAbschnitte(s2.felder).keys.toSet();
  final Set<int> wahlCmids;
  final Set<int> wahlAbschnitte;
  if (nurGenannte) {
    wahlCmids = genannteCmids;
    wahlAbschnitte = angegebeneAbschnitte;
  } else {
    final abweichung = ganzerKursAbweichung(seite: seiteCmids, kurs: teile.keys.toSet());
    if (abweichung != null) throw MoodleFehler(abweichung);
    wahlCmids = seiteCmids;
    wahlAbschnitte = seiteAbschnitte;
  }

  // Schritt 2: genau die Auswahl.
  final gliederung = gliederungVon(k);
  final schema = schemaWahl(s2.felder, cmids: wahlCmids, abschnitte: wahlAbschnitte, gliederung: gliederung);
  if (schema == null) {
    throw MoodleFehler('Ein gewählter Teil fehlt auf der Auswahlseite der Sicherung. Nichts gestartet.');
  }
  final r4 = await moodle.senden(s2.aktion, [...schema, const MapEntry('submitbutton', 'Weiter')]);
  final s4 = seiteVon(r4);

  // Bestätigungsseite gegen die Bestellung prüfen, bevor etwas ausgeführt wird.
  final fehler =
      bestaetigungWahlFehler(s4.felder, cmids: wahlCmids, abschnitte: wahlAbschnitte, gliederung: gliederung);
  if (fehler != null) throw MoodleFehler('Abgebrochen, nichts gesichert: $fehler');
  final backupid = wertIn(s4.felder, 'backup');
  final kontext = int.tryParse(s4.seite.kontext ?? '');
  final dateiname = wertIn(s4.felder, 'setting_root_filename');
  if (backupid == null || backupid.isEmpty || kontext == null || dateiname == null) {
    throw MoodleFehler('Moodle nennt auf der Bestätigungsseite Nummer, Kontext oder Dateinamen nicht. Nichts gestartet.');
  }

  // Was ausgewählt ist, für die Freigabe: Namen aus der Kursübersicht und den Fragensammlungen.
  final wahl = auswahlAufSeite(s2.felder, cmids: wahlCmids, abschnitte: wahlAbschnitte, gliederung: gliederung);
  final ausgewaehlt = [
    for (final c in wahl.aktivitaeten.toList()..sort())
      if (teile[c] != null) teile[c]!,
  ];
  final abschnittNamen = [
    for (final id in wahl.abschnitte.toList()..sort())
      if (k.nachId[id] != null) '„${k.nachId[id]!.titel}"',
  ];
  // Abschnitte und Unterabschnitte, die nur als Rahmen mitgehen (Moodle nimmt
  // sonst das Gewählte nicht mit). Ihre übrigen Aktivitäten bleiben aus, das
  // sagt die Freigabe.
  final rahmen = wahl.rahmenAbschnitte.toList()..sort();
  final luecken = inhaltsLuecken(ausgewaehlt.map((a) => a.modul));
  final kursName = await kursname(moodle, kurs) ?? '';
  final ordner = p.join(vorgaenge.ordner, ziel);
  await Directory(ordner).create(recursive: true);
  final dateiName = await freierName(ordner, kursSicherungsName(kurs, DateTime.now()));
  final anzahl = '${ausgewaehlt.length} Aktivitäten, ${wahl.abschnitte.length + rahmen.length} Abschnitte';
  final vg = await vorgaenge.neu(
      kurs: kurs, cmid: 0, datei: ziel.isEmpty ? dateiName : '$ziel/$dateiName', auswahl: '${art.text}: $anzahl');
  beiVorgang?.call(vg.id);

  return _nachFreigabe(moodle, freigaben, vorgaenge, vg,
      s4: s4,
      backupid: backupid,
      kontext: kontext,
      dateiname: dateiname,
      punkte: [
        'Sicherung (${art.text}) von Kurs $kurs „$kursName"',
        if (abschnittNamen.isNotEmpty) 'Abschnitte: ${abschnittNamen.join(', ')}',
        for (final id in rahmen)
          k.nachId[id] == null
              ? 'Abschnitt id $id (nicht auf der Kursseite) wird als Rahmen mitgesichert, ohne seine übrigen Aktivitäten'
              : '${k.nachId[id]!.istUnterabschnitt ? 'Unterabschnitt „${k.nachId[id]!.titel}"' : 'Abschnitt ${k.nachId[id]!.nummer}'} '
                  'wird als Rahmen mitgesichert, ohne seine übrigen Aktivitäten',
        'Aktivitäten ($anzahl): ${ausgewaehlt.map((a) => '„${a.name}"').join(', ')}',
        if (art != AuswahlArt.ganzerKurs) 'Nicht enthalten: alle übrigen Abschnitte und Aktivitäten des Kurses',
        ..._nutzerdatenPunkte(s4.felder),
        gruppierungsHinweis,
        for (final l in luecken) 'Nicht mitgesichert, weil ohne Nutzerdaten: $l',
        'Datei: Sicherungsordner der App${ziel.isEmpty ? '' : '/$ziel'}, Name $dateiName',
      ]);
}

/// Fragt den Fortschritt ab, bis Moodle Ende oder Fehler meldet, und holt die
/// Datei. Nach [gesamt] ohne Ende bleibt der Vorgang „laufend" und die letzte
/// Beobachtung steht im Text. Stillstand wird am Anfang des Aufrufs
/// geprüft: seit der Frist ohne neuen Fortschritt, dann kein weiteres Warten.
Future<String> _warten(
  MoodleZugang moodle,
  Vorgaenge vorgaenge,
  Vorgang vg, {
  Duration gesamt = const Duration(minutes: 10),
  Duration takt = const Duration(seconds: 3),
}) async {
  final id = vg.backupid!;
  final ende = jetzt().add(gesamt);
  var erster = true;
  try {
    while (true) {
      vorgaenge.pruefeBindung(vg);
      final antwort = await moodle.dienst('core_backup_get_async_backup_progress', {
        'backupids': [id],
        'contextid': vg.kontext,
      });
      final stand = bewerteFortschritt(antwort, id);
      if (stand == SicherungStand.fertig) break;
      if (stand == SicherungStand.fehlgeschlagen) {
        await vorgaenge.aktualisieren(vg,
            stand: SicherungStand.fehlgeschlagen, text: 'Moodle meldet einen Fehler bei der Sicherung.');
        return 'Sicherung fehlgeschlagen (Nummer ${vg.id}): Moodle meldet einen Fehler.';
      }
      if (stand == SicherungStand.unklar) {
        await vorgaenge.aktualisieren(vg,
            stand: SicherungStand.unklar, text: 'Die Antwort von Moodle passt auf kein bekanntes Muster.');
        return 'Unklar (Nummer ${vg.id}): Die Antwort von Moodle passt auf kein bekanntes Muster. '
            'sicherung_status prüft erneut.';
      }
      final fortschritt = fortschrittswert(antwort, id);
      final jetzige = jetzt();
      if (fortschrittNeuBeobachtet(vg.fortschritt, fortschritt, vg.fortschrittSeit)) {
        await vorgaenge.aktualisieren(vg, fortschritt: fortschritt, fortschrittSeit: jetzige);
      }
      if (erster && istStillstand(jetzige, vg.fortschrittSeit)) {
        return stillstandText(
          nummer: vg.id,
          werkzeug: 'sicherung_status',
          fortschritt: fortschritt,
          seit: jetzige.difference(vg.fortschrittSeit!),
          ursachen: 'Der Cron von Moodle läuft nicht oder zu selten; nach einem Upgrade ist die '
              'Sicherung eventuell nicht mehr freigegeben. Die Administration prüft das.',
        );
      }
      erster = false;
      if (jetzt().isAfter(ende)) {
        return 'Die Sicherung läuft noch (Nummer ${vg.id}), letzte Beobachtung '
            '${fortschritt == null ? 'unbekannt' : '${(fortschritt * 100).round()} %'}. '
            'Mit sicherung_status später prüfen.';
      }
      await schlafe(takt);
    }

    final dateiname = vg.dateiname;
    if (dateiname == null) {
      await vorgaenge.aktualisieren(vg, stand: SicherungStand.unklar, text: 'Der Dateiname fehlt im Vorgang.');
      return 'Unklar (Nummer ${vg.id}): Der Dateiname fehlt im Vorgang.';
    }
    // Den Link holt die Seite „Wiederherstellen" (siehe sicherungsLinks).
    vorgaenge.pruefeBindung(vg);
    final seite = await moodle.lesen('/backup/restorefile.php?contextid=${vg.kontext}');
    final pfade = sicherungsLinks(seite.text, dateiname, pfadVon: (href) => sicherungsLinkPfad(seite, href));
    if (pfade.length != 1) {
      final grund = pfade.isEmpty
          ? 'Der Downloadlink fehlt auf der Seite Wiederherstellen.'
          : 'Auf der Seite Wiederherstellen steht der Name mehrfach.';
      await vorgaenge.aktualisieren(vg, stand: SicherungStand.unklar, text: grund);
      return 'Unklar (Nummer ${vg.id}): $grund sicherung_status prüft erneut.';
    }
    final pfad = pfade.single;
    final ziel = File(p.join(vorgaenge.ordner, vg.datei));
    vorgaenge.pruefeBindung(vg);
    final bytes = await moodle.herunterladen(pfad, ziel);

    // Lesen zurück: Die Datei auf der Platte muss die gemeldete Größe haben.
    final groesse = await ziel.length();
    if (!(bytes > 0 && groesse == bytes)) {
      await vorgaenge.aktualisieren(vg,
          stand: SicherungStand.unklar, bytes: bytes, verified: false, text: 'Die Größe der Datei stimmt nach dem Speichern nicht.');
      return 'Unklar (Nummer ${vg.id}): Die Größe der Datei stimmt nicht. verified: false';
    }
    return await _geladenePruefen(vorgaenge, vg, ziel);
  } on _Verworfen catch (v) {
    throw MoodleFehler(v.meldung);
  } on DownloadZuGross catch (e) {
    await vorgaenge.aktualisieren(vg, stand: SicherungStand.fehlgeschlagen, text: 'Die Sicherung ist zu groß zum Herunterladen.');
    return 'Sicherung fehlgeschlagen (Nummer ${vg.id}): ${e.meldung} verified: false';
  } on MoodleFehler {
    await vorgaenge.aktualisieren(vg,
        stand: SicherungStand.unklar, text: 'Abfrage oder Download nicht gelungen; sicherung_status prüft erneut.');
    rethrow;
  }
}

/// Nur Links der liefernden Moodle-Seite zählen zum persönlichen Sicherungsbereich.
String? sicherungsLinkPfad(Antwort seite, String href) {
  try {
    return linkPfad(seite, href);
  } on AnfrageGesperrt {
    return null;
  }
}

/// Die heruntergeladene Datei ist ein Fehler: Sie enthielt Nutzerdaten und wurde gelöscht.
/// Eigener Typ, damit `_warten` ihn nicht für einen Fehler beim Abfragen hält.
class _Verworfen implements Exception {
  _Verworfen(this.meldung);
  final String meldung;
}

const _awardsRemoved = 'Verleihungen von Hand wurden aus der Datei entfernt.';
const _awardsKept = 'Die Verleihungen von Hand bei Kursbadges ließen sich nicht entfernen; die Datei ist '
    'unverändert und kann Nummern der beteiligten Personen enthalten.';

/// Removes manual badge awards from the downloaded [file] (E29). Returns what the result says
/// about it, or null if there were none. On failure the file stays as downloaded.
Future<String?> _removeManualAwards(File file) async {
  final temp = File('${file.path}.tmp');
  try {
    final stripped = await stripManualAwards(await file.readAsBytes());
    if (stripped == null) return null;
    await temp.writeAsBytes(stripped, flush: true);
    await temp.rename(file.path);
    return _awardsRemoved;
  } on BadgeStripFailed {
    return _awardsKept;
  } on FileSystemException {
    try {
      if (await temp.exists()) await temp.delete();
    } on FileSystemException {
      // The leftover is no .mbz and is never taken for a backup.
    }
    return _awardsKept;
  }
}

/// Prüft die heruntergeladene Datei mit `archivPruefen`, bevor `verified` gemeldet wird.
/// Die Freigabe hat „ohne Nutzerdaten" nur zugesagt, was die App wählt; ob Moodle es hielt,
/// zeigt erst die Datei. Fand die Prüfung Nutzerdaten, wird die Datei gelöscht: Sie
/// darf nicht im Sicherungsordner liegen bleiben, wo sie jede Wiederherstellung holen
/// könnte. Besteht die Prüfung aus einem anderen Grund nicht (etwa ein beschädigtes
/// Archiv), bleibt die Datei liegen, gilt aber nicht als geprüft; `uebertragen` nimmt
/// sie dann nicht (der Stand ist nicht „fertig").
Future<String> _geladenePruefen(Vorgaenge vorgaenge, Vorgang vg, File ziel) async {
  // Before the check and the checksum, so that the cleaned file counts as the app's own.
  final awards = await _removeManualAwards(ziel);
  final inhalt = await ziel.readAsBytes();
  final bytes = inhalt.length;
  // Code im Archiv lehnt hier nichts ab: Die Sicherung legt nichts an. Der Hinweis unten sagt,
  // dass das Wiederherstellen das Archiv abweisen würde.
  final befund = await archivPruefen(inhalt, codeAblehnen: false);
  if (befund.nutzerdaten) {
    await ziel.delete();
    await vorgaenge.aktualisieren(vg,
        stand: SicherungStand.fehlgeschlagen,
        verified: false,
        text: 'Die heruntergeladene Datei enthielt Nutzerdaten und wurde gelöscht.');
    throw _Verworfen('Sicherung fehlgeschlagen (Nummer ${vg.id}): Die Datei enthält trotz „ohne Nutzerdaten" '
        'Nutzerdaten (${befund.grund}). Sie wurde gelöscht und liegt nicht im Sicherungsordner. verified: false');
  }
  if (!befund.ok) {
    await vorgaenge.aktualisieren(vg,
        stand: SicherungStand.fehlgeschlagen,
        bytes: bytes,
        verified: false,
        text: 'Die Datei liegt im Sicherungsordner, ließ sich aber nicht prüfen.');
    return 'Nicht geprüft (Nummer ${vg.id}): Die Datei ${vg.datei} ist heruntergeladen ($bytes Bytes), aber '
        'die Prüfung auf Nutzerdaten lehnt sie ab: ${befund.grund} Sie gilt nicht als geprüft und wird nicht '
        'weiterverwendet. verified: false';
  }
  await vorgaenge.aktualisieren(vg,
      stand: SicherungStand.fertig,
      bytes: bytes,
      verified: true,
      pruefsumme: sha256.convert(inhalt).toString(),
      text: awards == _awardsKept ? _awardsKept : '');
  return [
    'Gesichert: ${vg.datei} ($bytes Bytes, Nummer ${vg.id}). verified: true',
    if (vg.dateiname != null) 'Name der Datei in Moodle (für sicherung_loeschen): ${vg.dateiname}',
    ?awards,
    archivPruefbericht(befund.ungeprueft),
    if (befund.code.isNotEmpty)
      'Achtung: Die Datei enthält Code im Text oder in Dateien (${befund.code.length} '
          '${befund.code.length == 1 ? 'Stelle' : 'Stellen'}), der im Kurs schon stand. Beim Wiederherstellen weist '
          'moocp sie deshalb ab: Code am Rahmen vorbei legt die App nicht an.',
    gruppierungsHinweis,
  ].join('\n');
}

/// Der Stand eines Vorgangs, auf Wunsch mit einer neuen Abfrage bei Moodle.
/// Ohne [id]: die letzten Vorgänge.
Future<String> sicherungStatus(MoodleZugang moodle, Vorgaenge vorgaenge, {String? id}) async {
  if (id == null) {
    final alle = await vorgaenge.alle();
    if (alle.isEmpty) return 'Noch keine Sicherung.';
    return alle.reversed.take(10).map(_zeile).join('\n');
  }
  final v = await vorgaenge.finde(id);
  if (v == null) throw MoodleFehler('Keine Sicherung mit der Nummer $id.');
  if (_laufend.contains(v.id)) {
    return 'Läuft noch (Nummer ${v.id}). Bitte später erneut prüfen.\n${_zeile(v)}';
  }
  if (v.wiederherstellung != null) {
    return 'Das ist eine Wiederherstellung (wiederherstellung_status, Nummer ${v.id}).';
  }
  if (v.stand == SicherungStand.anstehend) {
    await vorgaenge.aktualisieren(v,
        stand: SicherungStand.fehlgeschlagen,
        text: 'Unterbrochen, bevor die Sicherung startete; nichts gesichert.');
    return _zeile(v);
  }
  if ((v.stand == SicherungStand.laufend || v.stand == SicherungStand.unklar) && v.backupid != null) {
    _laufend.add(v.id);
    try {
      final text = await _warten(moodle, vorgaenge, v);
      return '$text\n${_zeile(v)}';
    } finally {
      _laufend.remove(v.id);
    }
  }
  return _zeile(v);
}

/// Eine Zeile je Vorgang für die Übersicht. Offene Vorgänge nennen genau einen
/// Folgeaufruf mit ihrer Nummer.
String _zeile(Vorgang v) {
  if (v.wiederherstellung != null) {
    final verified = v.wiederherstellung == WiederherstellungStand.fertig ? ' · verified: ${v.verified}' : '';
    final hinweis = v.text.isEmpty ? '' : '\n${v.text}';
    final folge = _offen(v) ? '\nFolgeaufruf: wiederherstellung_status ${v.id}' : '';
    return '${v.id} · Wiederherstellung in Kurs ${v.kurs} · ${v.wiederherstellung!.text} · ${v.datei}$verified$hinweis$folge';
  }
  final verified = v.stand == SicherungStand.fertig ? ' · verified: ${v.verified}' : '';
  final hinweis = v.text.isEmpty ? '' : '\n${v.text}';
  final wer = v.auswahl ?? 'cmid ${v.cmid}';
  final folge = _offen(v) ? '\nFolgeaufruf: sicherung_status ${v.id}' : '';
  final inMoodle = v.dateiname != null && !_offen(v) ? '\nName der Datei in Moodle: ${v.dateiname}' : '';
  return '${v.id} · Kurs ${v.kurs} · $wer · ${v.stand.text} · ${v.datei}$verified$hinweis$inMoodle$folge';
}

bool _offen(Vorgang v) => v.wiederherstellung != null
    ? v.wiederherstellung != WiederherstellungStand.fertig && v.wiederherstellung != WiederherstellungStand.fehlgeschlagen
    : v.stand != SicherungStand.fertig && v.stand != SicherungStand.fehlgeschlagen;
