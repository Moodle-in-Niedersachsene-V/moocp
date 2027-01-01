import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as p;
import '../moodle_zugang.dart';
import '../sicherung_regeln.dart';
import '../wiederherstellung_regeln.dart';
import '../wiederherstellung_fragen.dart';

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
    this.kurzname,
    this.vorherKurse,
    this.glossaryExport = false,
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

  /// Only for neuer_kurs: the chosen short name and the own courses from before the start. With both the
  /// app finds the new course, also in a status check after a restart.
  String? kurzname;
  List<int>? vorherKurse;

  /// The file is a glossary export (Moodle XML, E29 item 15), not a backup. Only
  /// for the texts: file name and checksum decide whether a file is the app's
  /// own, so an older version that drops this entry loses nothing else.
  final bool glossaryExport;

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
        'kurzname': kurzname,
        'vorher_kurse': vorherKurse,
        if (glossaryExport) 'glossary_export': true,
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
      kurzname: o['kurzname'] as String?,
      vorherKurse: (o['vorher_kurse'] as List?)?.whereType<int>().toList(),
      glossaryExport: o['glossary_export'] == true,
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

  Future<Vorgang> neu({
    required int kurs,
    required int cmid,
    required String datei,
    String? auswahl,
    bool glossaryExport = false,
  }) async {
    final v = Vorgang(
      id: '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}'
          '${Random.secure().nextInt(0xffff).toRadixString(36)}',
      kurs: kurs,
      cmid: cmid,
      datei: datei,
      stand: SicherungStand.anstehend,
      begonnen: DateTime.now(),
      auswahl: auswahl,
      glossaryExport: glossaryExport,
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
    String? kurzname,
    List<int>? vorherKurse,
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
    v.kurzname = kurzname;
    v.vorherKurse = vorherKurse;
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
