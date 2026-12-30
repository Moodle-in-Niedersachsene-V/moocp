// Die begrenzte Testfreigabe sitzt vor dem echten Werkzeugablauf (E18/E20).
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../datenschutzwarnung.dart';
import '../freigabe.dart';
import '../moodle/formular_lesen.dart';
import '../moodle/kurs.dart';
import '../moodle/lernlandkarte.dart';
import '../moodle/moodle_zugang.dart';
import '../moodle/sicherung.dart';
import '../moodle/sicherung_regeln.dart';
import '../moodle/wiederherstellung_regeln.dart';
import '../profil.dart';
import '../testzugang.dart';
import '../moodle/schreibdatensatz.dart';
import '../moodle/formular_transport.dart';

typedef _Probe = ({int kurs, String name, String modul, String hash});

/// Der Name der Datei mit vorbereiteten Antworten auf Dialoge eines Plugins
/// im Testbetrieb. Sie liegt neben der Zugangsdatei des Testprofils
/// (Testzugang.datei) und gilt nur für dieses Profil; ihr Format steht in
/// plugin/testantworten.dart.
const pluginDialogantwortenDatei = 'plugin-dialoge.json';

/// Die Art des Eintrags in [pluginDialogantwortenDatei], der die
/// Datenschutzwarnung (E36) einer Antwort beantwortet:
///
///   {"plugin": "beispiel", "art": "datenschutz", "titel": "beispiel_echo",
///    "antwort": {"ausgang": "senden"}}
///
/// `plugin` ist der Kurzname, `titel` der volle Name des Werkzeugs, dessen
/// Antwort angehalten ist; `ausgang` ist „senden“ (die Antwort geht
/// unverändert hinaus) oder „sperren“. Es gilt der erste passende Eintrag,
/// bei jeder Warnung neu aus der Datei gelesen.
const datenschutzAntwortArt = 'datenschutz';

/// So beginnt der Kurzname jedes Kurses, in dem der Testbetrieb ohne Klicks
/// antwortet, zusätzlich zur Bindung an Profil, Adresse und Kursnummer.
const testkursKurzname = 'moocp-test';

/// Die Werkzeuge, die eine vorhandene Lernlandkarte schreiben.
const _schreibendeKartenwerkzeuge = {'lernlandkarte_verknuepfungen_setzen', 'lernlandkarte_aendern'};

/// Wie der Testbetrieb die Datenschutzwarnung zur Antwort des Werkzeugs
/// [werkzeug] des Plugins [kurzname] beantwortet (E20): „senden“ nur mit
/// einem passenden Eintrag in [datei], der es sagt. Ohne Datei, ohne passenden
/// Eintrag, bei jedem anderen Ausgang und bei einer Datei, die sich nicht
/// lesen lässt, ist es „sperren“. Nie ein Dialog: Im Testbetrieb gibt es hier
/// keinen.
DatenschutzAusgang datenschutzAntwort(String datei, String kurzname, String? werkzeug) {
  try {
    final json = jsonDecode(File(datei).readAsStringSync());
    final liste = json is Map ? json['antworten'] : null;
    if (liste is List) {
      for (final e in liste) {
        if (e is! Map || e['plugin'] != kurzname || e['art'] != datenschutzAntwortArt || e['titel'] != werkzeug) continue;
        final antwort = e['antwort'];
        return antwort is Map && antwort['ausgang'] == 'senden'
            ? DatenschutzAusgang.sendenAutomatisch
            : DatenschutzAusgang.sperrenAutomatisch;
      }
    }
  } on FormatException {
    // Ungültig: gesperrt.
  } on FileSystemException {
    // Nicht lesbar oder nicht da: gesperrt.
  }
  return DatenschutzAusgang.sperrenAutomatisch;
}

class Testbetrieb {
  Testbetrieb(
    this.moodle,
    this.freigaben,
    this.arbeitsordner,
    this.sicherungsordner,
  );
  final MoodleZugang moodle;
  final Freigaben freigaben;
  final String arbeitsordner;
  final String sicherungsordner;
  final _proben = <int, _Probe>{};
  final _uebernommeneVorgaenge = <String>{};
  final _kopierteProben = <int>{};
  bool _aktiv = true;

  Future<String?> _hash(Formular f, int cmid) =>
      _mitProbe(cmid, (gelesen) async {
        final dateien = await _dateienStand(gelesen);
        if (dateien == null) return null;
        return sha256
            .convert(
              utf8.encode(
                jsonEncode({
                  'felder': [
                    for (final e in f.felder)
                      if (!const {
                            'sesskey',
                            'submitbutton',
                            'cancel',
                          }.contains(e.key) &&
                          !istEntwurfsId(e.key) &&
                          !_ausgeschalteterTermin(f, e.key))
                        [e.key, normalisiert(e.value)],
                  ],
                  'dateien': dateien,
                }),
              ),
            )
            .toString();
      });

  // Besitzprüfungen dürfen den bearbeiteten Benutzerentwurf niemals neu lesen
  // oder löschen. Jede Probe bekommt einen eigenen, kurzlebigen Leseordner.
  Future<T> _mitProbe<T>(
    int cmid,
    Future<T> Function(FormularGelesen) pruefen,
  ) async {
    final temp = await Directory.systemTemp.createTemp('moocp-testprobe-');
    try {
      return await pruefen(
        await formularLesen(moodle, Formularziel.aktivitaet(cmid), temp.path),
      );
    } finally {
      await temp.delete(recursive: true);
    }
  }

  Future<_Probe?> _probe(int cmid) async {
    final f = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
    if (!const {'page', 'learningmap'}.contains(f.modul) ||
        f.kurs == null ||
        !f.name.startsWith('ZZ')) {
      return null;
    }
    final struktur = await kursLesen(moodle, f.kurs!);
    final aktivitaet = struktur.nachCmid[cmid];
    if (aktivitaet == null ||
        !struktur.verdeckt(aktivitaet) ||
        aktivitaet.modul != f.modul ||
        aktivitaet.name != f.name) {
      return null;
    }
    final hash = await _hash(f, cmid);
    if (hash == null) return null;
    return (kurs: f.kurs!, name: f.name, modul: f.modul!, hash: hash);
  }

  bool _bindungPasst(Profil profil, Testzugang? zugang) =>
      zugang != null &&
      zugang.passt(profil) &&
      moodle.anmeldungBesteht &&
      Testzugang.adresseSchluessel(moodle.basis.toString()) ==
          Testzugang.adresseSchluessel(zugang.adresse);

  /// Ob [kurs] ein gebundener Testkurs von [profil] ist, bei passender
  /// Bindung (Profil, Adresse, angemeldete Instanz). Für das Schreiben eines
  /// Plugins über eine Zusatzadresse: Der Testbetrieb gibt es nur in einem
  /// Lauf frei, dessen Kurs die App selbst ermittelt hat (E35, McpDienst).
  bool gebundenerTestkurs(Profil profil, Testzugang? zugang, int kurs) =>
      _bindungPasst(profil, zugang) && zugang!.kurse.contains(kurs);

  /// Ob der Testbetrieb ohne Klicks [a] beantworten darf (E20): Alles, was die
  /// Anfrage anfasst, liegt in gebundenen Testkursen, deren Kurzname mit
  /// [testkursKurzname] beginnt, und gelöscht wird nur, was mit „ZZ“ beginnt.
  /// Kurs und Kurzname liest die App dafür frisch.
  Future<bool> ohneKlicks(Profil profil, Testzugang? zugang, FreigabeAnfrage a) async {
    final z = a.testziel;
    if (!_aktiv || z == null || zugang == null || !_bindungPasst(profil, zugang)) return false;
    if (a.bildschirmfoto && !zugang.bilder) return false;
    if (!z.loescht.every((n) => n.startsWith('ZZ'))) return false;
    if (z.kurse.contains(null) || z.cmids.contains(null)) return false;
    try {
      final kurse = z.kurse.cast<int>().toSet();
      for (final cmid in z.cmids.cast<int>().toSet()) {
        final f = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
        final kurs = f.kurs;
        if (kurs == null) return false;
        kurse.add(kurs);
      }
      if (kurse.isEmpty || !zugang.kurse.containsAll(kurse)) return false;
      final namen = {for (final k in await meineKurse(moodle)) k.id: k.kurzname};
      return kurse.every((k) => namen[k]?.startsWith(testkursKurzname) ?? false) && _bindungPasst(profil, zugang);
    } on MoodleFehler {
      return false;
    }
  }

  /// Die Datei mit vorbereiteten Antworten auf Dialoge eines Plugins
  /// ([pluginDialogantwortenDatei]) neben der Zugangsdatei des gebundenen
  /// Testprofils; null ohne passende Bindung oder mit einem Zugangspfad, der
  /// nicht absolut ist (dann wäre „daneben“ das Arbeitsverzeichnis).
  String? dialogantworten(Profil profil, Testzugang? zugang) =>
      _bindungPasst(profil, zugang) && p.isAbsolute(zugang!.datei)
      ? p.join(p.dirname(zugang.datei), pluginDialogantwortenDatei)
      : null;

  Future<String> ausfuehren(
    Profil profil,
    Testzugang? zugang,
    String werkzeug,
    Map<String, dynamic> args,
    Future<String> Function() aufruf,
  ) async {
    if (!_bindungPasst(profil, zugang) || zugang == null) {
      _proben.clear();
      _kopierteProben.clear();
      _uebernommeneVorgaenge.clear();
      _eigeneSicherungen.removeWhere((_, e) => identical(e.quelle, this));
      return aufruf();
    }
    if (werkzeug == 'uebertragen' &&
        await _eigenerTransfer(profil, zugang, args)) {
      return freigaben.imTest(
        aufruf,
        pruefen: () => _eigenerTransfer(profil, zugang, args),
      );
    }
    if (werkzeug == 'wiederherstellen_datei' &&
        await _eigeneWiederherstellung(profil, zugang, args)) {
      return freigaben.imTest(
        aufruf,
        pruefen: () => _eigeneWiederherstellung(profil, zugang, args),
      );
    }
    if (werkzeug == 'aktivitaet_anlegen' &&
        const {'page', 'learningmap'}.contains(args['typ']) &&
        args['name'] is String &&
        (args['name'] as String).startsWith('ZZ') &&
        args['sichtbar'] != true &&
        zugang.kurse.contains(args['kurs']) &&
        (args['einstellungen'] == null ||
            (args['einstellungen'] as Map).isEmpty)) {
      final vorher = (await kursLesen(
        moodle,
        args['kurs'] as int,
      )).nachCmid.keys.toSet();
      final text = await freigaben.imTest(
        aufruf,
        pruefen: () async =>
            _bindungPasst(profil, zugang) &&
            zugang.kurse.contains(args['kurs']),
      );
      if (text.contains('verified: true')) {
        final struktur = await kursLesen(moodle, args['kurs'] as int);
        final neu = struktur
            .nachCmid
            .values
            .where(
              (c) =>
                  !vorher.contains(c.cmid) &&
                  c.modul == args['typ'] &&
                  c.name == args['name'] &&
                  struktur.verdeckt(c),
            )
            .toList();
        if (neu.length == 1) {
          final id = neu.single.cmid;
          final probe = await _probe(id);
          if (probe != null && probe.kurs == args['kurs']) _proben[id] = probe;
        }
      }
      return text;
    }
    int? cmid;
    if (werkzeug == 'aendern' &&
        args['ordner'] is String &&
        (args['einstellungen'] == null ||
            (args['einstellungen'] as Map).isEmpty)) {
      final ziel = Formularziel.ausOrdner(
        imArbeitsordner(args['ordner'] as String, arbeitsordner),
      );
      if (ziel.art == Zielart.aktivitaet) cmid = ziel.id;
    } else if (werkzeug == 'loeschen' && args['abschnitt_id'] == null) {
      cmid = args['cmid'] as int?;
    } else if (werkzeug == 'bildschirmfoto' &&
        zugang.bilder &&
        args['frage'] == null &&
        args['sammlung'] == null &&
        args['kapitel'] == null &&
        args['wikiseite'] == null) {
      cmid = args['cmid'] as int?;
    } else if (_schreibendeKartenwerkzeuge.contains(werkzeug)) {
      cmid = args['cmid'] as int?;
    }
    final eigene = _proben[cmid];
    if (cmid == null ||
        eigene == null ||
        !(moodle.selbstAngelegt.contains(cmid) ||
            _kopierteProben.contains(cmid)) ||
        !zugang.kurse.contains(eigene.kurs) ||
        ((werkzeug == 'loeschen' &&
                (args['kurs'] != eigene.kurs || args['name'] != eigene.name)) ||
            (_schreibendeKartenwerkzeuge.contains(werkzeug) &&
                (eigene.modul != 'learningmap' ||
                    args['name'] != eigene.name)))) {
      return aufruf();
    }
    final frisch = await _probe(cmid);
    if (frisch != eigene) return aufruf();
    final text = await freigaben.imTest(
      aufruf,
      pruefen: () async =>
          _bindungPasst(profil, zugang) &&
          _proben[cmid] == eigene &&
          (moodle.selbstAngelegt.contains(cmid) ||
              _kopierteProben.contains(cmid)) &&
          zugang.kurse.contains(eigene.kurs) &&
          await _probe(cmid!) == eigene,
    );
    if (text.contains('verified: true')) {
      if (werkzeug == 'loeschen') {
        _proben.remove(cmid);
      } else if (werkzeug == 'aendern' || _schreibendeKartenwerkzeuge.contains(werkzeug)) {
        final probe = await _probe(cmid);
        if (probe != null && probe.kurs == eigene.kurs) _proben[cmid] = probe;
      }
    }
    return text;
  }

  void beginnen() => _aktiv = true;

  void beenden() {
    _aktiv = false;
    _proben.clear();
    _uebernommeneVorgaenge.clear();
    _kopierteProben.clear();
    _eigeneSicherungen.removeWhere((_, e) => identical(e.quelle, this));
  }

  Future<List<ArchivAktivitaet>?> _eigeneQuellen(
    Profil profil,
    Testzugang zugang,
    Map<String, dynamic> args,
  ) async {
    if (!_aktiv ||
        !_bindungPasst(profil, zugang) ||
        !zugang.kurse.contains(args['kurs']) ||
        args['datei'] != null ||
        args['ganzer_kurs'] == true ||
        ((args['abschnitte'] as List?)?.isNotEmpty ?? false)) {
      return null;
    }
    final auswahl = args['aktivitaeten'];
    if (auswahl is! List || auswahl.isEmpty) return null;
    final gesehen = <int>{};
    final inhalt = <ArchivAktivitaet>[];
    for (final x in auswahl) {
      if (x is! Map || x['cmid'] is! int) return null;
      final id = x['cmid'] as int;
      final eigen = _proben[id];
      if (!gesehen.add(id) ||
          eigen == null ||
          !(moodle.selbstAngelegt.contains(id) ||
              _kopierteProben.contains(id)) ||
          eigen.kurs != args['kurs'] ||
          eigen.name != x['name'] ||
          await _probe(id) != eigen) {
        return null;
      }
      inhalt.add((modul: eigen.modul, titel: eigen.name));
    }
    return _bindungPasst(profil, zugang) ? inhalt : null;
  }

  Future<bool> _eigenerTransfer(
    Profil profil,
    Testzugang zugang,
    Map<String, dynamic> args,
  ) async {
    final ziele = args['ziele'];
    if (ziele is! List ||
        ziele.isEmpty ||
        ziele.any(
          (z) =>
              z is! Map ||
              !zugang.kurse.contains(z['kurs']) ||
              z['loeschend'] == true ||
              !const {
                'aktueller_kurs_verschmelzen',
                'anderer_kurs_verschmelzen',
              }.contains(z['weg']),
        )) {
      return false;
    }
    return await _eigeneQuellen(profil, zugang, args) != null;
  }

  Future<void> sicherungMerken(
    Profil profil,
    Testzugang? zugang,
    Vorgaenge vorgaenge,
    Vorgang v,
    Map<String, dynamic> args,
  ) async {
    if (zugang == null ||
        v.stand != SicherungStand.fertig ||
        !v.verified ||
        v.kurs != args['kurs']) {
      return;
    }
    final eigen = await _eigeneQuellen(profil, zugang, args);
    if (eigen == null || pfadFehler(v.datei) != null) return;
    vorgaenge.pruefeBindung(v);
    final datei = await sicherungsDatei(vorgaenge.ordner, v.datei);
    if (datei == null) return;
    if (!await datei.exists() || await datei.length() > archivGrenzeStandard) {
      return;
    }
    final bytes = await datei.readAsBytes();
    final archiv = await archivPruefen(bytes);
    if (!archiv.ok ||
        !_gleicherInhalt(eigen, archiv.aktivitaeten) ||
        !_aktiv ||
        !_bindungPasst(profil, zugang)) {
      return;
    }
    final ids = <int, ArchivAktivitaet>{
      for (final x in args['aktivitaeten'] as List)
        x['cmid'] as int: (
          modul: _proben[x['cmid']]!.modul,
          titel: x['name'] as String,
        ),
    };
    final staende = <ArchivAktivitaet, String>{};
    for (final e in ids.entries) {
      final stand = await _kopierInhalt(e.key, ids);
      if (stand == null) return;
      staende[e.value] = stand;
    }
    if (!_aktiv ||
        !_bindungPasst(profil, zugang) ||
        await _eigeneQuellen(profil, zugang, args) == null) {
      return;
    }
    _eigeneSicherungen[sha256.convert(bytes).toString()] = (
      quelle: this,
      gueltig: () => _aktiv && _bindungPasst(profil, zugang),
      inhalt: List.unmodifiable(eigen),
      staende: Map.unmodifiable(staende),
    );
  }

  Future<bool> _eigeneWiederherstellung(
    Profil profil,
    Testzugang zugang,
    Map<String, dynamic> args,
  ) async {
    if (!_aktiv ||
        !_bindungPasst(profil, zugang) ||
        !zugang.kurse.contains(args['kurs']) ||
        args['loeschend'] == true ||
        args['wiederholung_von'] != null ||
        !const {
          'aktueller_kurs_verschmelzen',
          'anderer_kurs_verschmelzen',
        }.contains(args['weg'])) {
      return false;
    }
    final datei = args['datei'];
    if (datei is! String || pfadFehler(datei) != null) return false;
    final file = await sicherungsDatei(sicherungsordner, datei);
    if (file == null) return false;
    if (!await file.exists() || await file.length() > archivGrenzeStandard) {
      return false;
    }
    final eigen =
        _eigeneSicherungen[sha256.convert(await file.readAsBytes()).toString()];
    return eigen != null && eigen.gueltig() && _bindungPasst(profil, zugang);
  }

  Future<bool> kopienErfassen(
    Profil profil,
    Testzugang? zugang,
    Vorgaenge vorgaenge,
    String? id,
  ) async {
    if (!_aktiv ||
        zugang == null ||
        !_bindungPasst(profil, zugang) ||
        id == null ||
        _uebernommeneVorgaenge.contains(id)) {
      return false;
    }
    final v = await vorgaenge.finde(id);
    if (v == null ||
        v.wiederherstellung != WiederherstellungStand.fertig ||
        !zugang.kurse.contains(v.kurs) ||
        v.vorherCmids == null ||
        v.wiederherstellungAktivitaeten == null) {
      return false;
    }
    vorgaenge.pruefeBindung(v);
    final eigen = _eigeneSicherungen[v.fingerabdruck?.split('|').first];
    if (eigen == null ||
        !eigen.gueltig() ||
        !_gleicherInhalt(eigen.inhalt, v.wiederherstellungAktivitaeten!)) {
      return false;
    }
    final struktur = await kursLesen(moodle, v.kurs);
    final cmids = importierteCmidsEindeutig(
      erwartet: eigen.inhalt,
      vorher: v.vorherCmids!.toSet(),
      aktuell: [
        for (final x in struktur.nachCmid.values)
          (cmid: x.cmid, modul: x.modul, titel: x.name),
      ],
    );
    if (cmids == null) return false;
    final ids = <int, ArchivAktivitaet>{
      for (final cmid in cmids)
        cmid: (
          modul: struktur.nachCmid[cmid]!.modul,
          titel: struktur.nachCmid[cmid]!.name,
        ),
    };
    final proben = <int, _Probe>{};
    for (final e in ids.entries) {
      final probe = await _probe(e.key);
      if (probe == null || probe.kurs != v.kurs) return false;
      // Vollständiger eigener Inhaltsnachweis, unabhängig von generischen
      // Restore-Prüflücken. Änderungen während des Lesens werden abgewiesen.
      if (await _kopierInhalt(e.key, ids) != eigen.staende[e.value] ||
          await _probe(e.key) != probe) {
        return false;
      }
      proben[e.key] = probe;
    }
    vorgaenge.pruefeBindung(v);
    if (!_aktiv ||
        !_bindungPasst(profil, zugang) ||
        !eigen.gueltig() ||
        !identical(
          _eigeneSicherungen[v.fingerabdruck?.split('|').first],
          eigen,
        )) {
      return false;
    }
    _proben.addAll(proben);
    _kopierteProben.addAll(proben.keys);
    _uebernommeneVorgaenge.add(id);
    return true;
  }

  Future<String?> _kopierInhalt(
    int cmid,
    Map<int, ArchivAktivitaet> ids,
  ) async {
    final f = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
    return _mitProbe(cmid, (gelesen) async {
      final dateien = await _dateienStand(gelesen);
      if (dateien == null) return null;
      final felder = <String, List<String>>{};
      const technisch = {
        'sesskey',
        'submitbutton',
        'submitbutton2',
        'cancel',
        'course',
        'coursemodule',
        'section',
        'module',
        'instance',
        'add',
        'update',
        'return',
        'sr',
        'beforemod',
        'showonly',
        'placestore',
        'svgcode',
      };
      for (final e in f.felder) {
        if (technisch.contains(e.key) ||
            istEntwurfsId(e.key) ||
            _ausgeschalteterTermin(f, e.key) ||
            e.key.startsWith('mform_isexpanded_') ||
            e.key.endsWith('[text]')) {
          continue;
        }
        (felder[e.key] ??= []).add(e.value);
      }
      final geordnet = {
        for (final k in felder.keys.toList()..sort()) k: felder[k],
      };
      Object? karte;
      if (f.modul == 'learningmap') {
        final daten = lernlandkarteLesen(f.form);
        if (daten == null) return null;
        final store = Map<String, dynamic>.from(daten['placestore'] as Map)
          ..remove('mapid');
        store.putIfAbsent('version', () => 2024072201);
        store.putIfAbsent('strokeopacity', () => 1);
        for (final ort in (store['places'] as List).cast<Map>()) {
          final ziel = ortsziel(ort['linkedActivity']) ?? 0;
          if (ziel != 0 && !ids.containsKey(ziel)) return null;
          ort['linkedActivity'] = ziel == 0
              ? null
              : [ids[ziel]!.modul, ids[ziel]!.titel];
        }
        karte = [
          ohneOrtsbeschriftung(
            daten['svgcode'],
            nurOrte: verknuepfteOrte((store['places'] as List).cast<Map>()),
          ),
          store,
        ];
      }
      // JSON-Schlüssel unabhängig von der Reihenfolge im Moodle-Formular vergleichen.
      Object? sortiert(Object? x) => x is Map
          ? {
              for (final k in x.keys.map((k) => '$k').toList()..sort())
                k: sortiert(x[k]),
            }
          : x is List
          ? x.map(sortiert).toList()
          : x;
      return jsonEncode(
        sortiert([
          geordnet,
          {for (final feld in gelesen.felder) feld.feld: feld.html},
          karte,
          dateien,
        ]),
      );
    });
  }
}

// Nur im Speicher dieser App-Sitzung. Ein Dateiname und ein ZZ-Präfix allein
// beweisen keinen Testbesitz; der Hash gehört zu einer eigenen Quellauswahl.
final _eigeneSicherungen =
    <
      String,
      ({
        Testbetrieb quelle,
        bool Function() gueltig,
        List<ArchivAktivitaet> inhalt,
        Map<ArchivAktivitaet, String> staende,
      })
    >{};

bool _gleicherInhalt(List<ArchivAktivitaet> a, List<ArchivAktivitaet> b) =>
    a.length == b.length &&
    a.toSet().length == a.length &&
    a.toSet().containsAll(b) &&
    b.toSet().length == b.length;

// Moodle füllt die deaktivierte Terminerinnerung bei jedem GET mit „jetzt“.
// Ihr Schalter bleibt Teil des Standes; nur unwirksame Datumswerte entfallen.
bool _ausgeschalteterTermin(Formular f, String key) =>
    key.startsWith('completionexpected[') &&
    key != 'completionexpected[enabled]' &&
    !f.felder.any(
      (e) =>
          e.key == 'completionexpected[enabled]' &&
          const {'1', 'on'}.contains(e.value),
    );

Future<Map<String, String>?> _dateienStand(FormularGelesen gelesen) async {
  if (gelesen.fehlend.isNotEmpty ||
      gelesen.bereiche.any((b) => b.nichtGelesen.isNotEmpty)) {
    return null;
  }
  final dateien = <String, String>{};
  for (final name in ['dateien', 'bereiche']) {
    final wurzel = Directory(p.join(gelesen.ordner, name));
    if (!wurzel.existsSync()) continue;
    for (final file in wurzel.listSync(recursive: true).whereType<File>()) {
      dateien[p
          .relative(file.path, from: gelesen.ordner)
          .replaceAll(r'\', '/')] = sha256
          .convert(await file.readAsBytes())
          .toString();
    }
  }
  return {
    for (final name in dateien.keys.toList()..sort()) name: dateien[name]!,
  };
}
