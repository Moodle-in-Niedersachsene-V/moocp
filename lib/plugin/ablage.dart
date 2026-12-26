// Ablage für Plugins (E42, #434): Datenordner, gespeicherte Einstellungen
// (global oder je Instanzprofil) und Geheimnisse im Schlüsselbund des Systems,
// je Plugin über seinen Kurznamen getrennt. Alles ist ein Angebot; eigene
// Ablagen bleiben erlaubt.
//
// Datenordner: `<Einstellungsordner>/plugin-daten/<kurzname>/`, übersteht
// Neustarts und Updates. Sein Pfad zählt in der Datenschutzprüfung wie der
// Ordner für Downloads (Herkunft.datenOrdner).
//
// Einstellungen: `<Einstellungsordner>/plugin-einstellungen/<kurzname>/`, je
// ein JSON-Objekt global (`global.json`) oder je Profil (`profil-<teil>.json`),
// mit Dateirechten 0600 (datei_rechte.dart) und atomar geschrieben. Getrennt
// vom Datenordner und vom Geheimnisspeicher.
//
// Geheimnisse: System-Schlüsselbund über `flutter_secure_storage` mit
// denselben Plattform-Optionen wie `lib/anmeldedaten.dart` (E7, E26), unter
// einem eigenen Präfix `plugin.geheimnis.<kurzname>.…`, damit ein Plugin nie
// Anmeldedaten der App oder Geheimnisse eines anderen Plugins erreicht. Unter
// Linux prüft und entsperrt die App den Secret Service vorab über
// `plattform/linux_schluesselbund.dart`, damit libsecret die App nicht anhält.
// Geheimniswerte stehen nie im Protokoll, in keiner Datei und in keinem
// Fehlertext; Werte ab [geheimnisSperrMindestlaenge] Zeichen, die ein Plugin
// speichert oder liest, merkt sich die App im Arbeitsspeicher und ersetzt sie
// in Protokollzeilen und Antworten an die KI ohne Rückfrage durch
// [geheimnisPlatzhalter].

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;

import '../einstellungen_ort.dart';
import '../plattform/datei_rechte.dart';
import '../plattform/linux_schluesselbund.dart';
import '../plattform/mac_schluesselbund.dart';
import 'datenschutz.dart';

/// Höchstlänge eines Geheimniswerts in Zeichen.
const geheimnisWertHoechstens = 65536;

/// Höchstlänge eines Profilnamens oder einer Profilkennung in Anfragen.
const ablageProfilHoechstens = 120;

/// Ab dieser Länge wird ein gespeicherter oder gelesener Geheimniswert für
/// dieses Plugin im Arbeitsspeicher vorgemerkt und aus Protokollzeilen und
/// Antworten an die KI entfernt.
const geheimnisSperrMindestlaenge = 8;

/// Fester Platzhalter, durch den die App ein vorgemerktes Geheimnis in einer
/// Protokollzeile oder einer Antwort an die KI ersetzt.
const geheimnisPlatzhalter = '[Geheimnis entfernt]';

final _kurznameMuster = RegExp(r'^[a-z][a-z0-9]{0,11}$');
final _geheimnisNameMuster = RegExp(r'^[A-Za-z0-9._-]{1,120}$');
final _steuerzeichen = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]');

/// Austauschbarer Speicher für Geheimnisse (Schlüsselbund des Systems oder
/// Testdoppel). Kein `readAll`: gelöscht wird ausschließlich über das
/// Schlüsselverzeichnis je Plugin, damit die App nie fremde Einträge oder
/// eigene Moodle-Passwörter mitliest (A2).
abstract interface class GeheimnisSpeicher {
  Future<String?> lesen(String schluessel);
  Future<void> schreiben(String schluessel, String wert);
  Future<void> loeschen(String schluessel);
}

/// Einfacher Arbeitsspeicher-Speicher für Tests, ohne System-Schlüsselbund.
class SpeicherGeheimnisse implements GeheimnisSpeicher {
  final _werte = <String, String>{};

  @override
  Future<String?> lesen(String schluessel) async => _werte[schluessel];

  @override
  Future<void> schreiben(String schluessel, String wert) async {
    _werte[schluessel] = wert;
  }

  @override
  Future<void> loeschen(String schluessel) async {
    _werte.remove(schluessel);
  }

  @override
  String toString() => 'SpeicherGeheimnisse(${_werte.length})';
}

/// System-Schlüsselbund über `flutter_secure_storage` (E7, E26): unter Windows
/// DPAPI, auf dem Mac der Benutzer-Schlüsselbund, unter Linux der Secret
/// Service mit Vorabprüfung über `linux_schluesselbund.dart`.
class SystemGeheimnisSpeicher implements GeheimnisSpeicher {
  SystemGeheimnisSpeicher()
    : _linux = Platform.isLinux,
      _pruefer = schluesselbundPruefen,
      _entsperrer = schluesselbundEntsperren,
      _innen = null;

  @visibleForTesting
  SystemGeheimnisSpeicher.fuerTest({
    required bool linux,
    required Future<Schluesselbund> Function() pruefer,
    required Future<Schluesselbund> Function() entsperrer,
    required GeheimnisSpeicher innen,
  }) : this._(linux, pruefer, entsperrer, innen);

  SystemGeheimnisSpeicher._(this._linux, this._pruefer, this._entsperrer, this._innen);

  static final _sicher = FlutterSecureStorage(
    wOptions: const WindowsOptions(useBackwardCompatibility: false),
    mOptions: macSchluesselbundOptionen(),
  );

  final bool _linux;
  final Future<Schluesselbund> Function() _pruefer;
  final Future<Schluesselbund> Function() _entsperrer;
  final GeheimnisSpeicher? _innen;

  Future<T> _zugriff<T>(Future<T> Function() vorgang) async {
    if (_linux) {
      var zustand = await _pruefer();
      if (zustand == Schluesselbund.gesperrt) zustand = await _entsperrer();
      if (zustand != Schluesselbund.bereit) throw SchluesselbundFehler(zustand);
    }
    return vorgang();
  }

  // Unter Linux fasst eine zweite Instanz (MOOCP_INSTANZ) den Schlüsselbund
  // nicht an: Der ganze Bestand liegt dort in einem Eintrag, den die normale App
  // mitbenutzt. Auf dem Mac hat sie einen eigenen Dienstnamen.
  bool get _gesperrt => _innen == null && _linux && zweiteInstanz;

  @override
  Future<String?> lesen(String schluessel) async => _gesperrt
      ? null
      : await _zugriff<String?>(() => _innen != null ? _innen.lesen(schluessel) : _sicher.read(key: schluessel));

  @override
  Future<void> schreiben(String schluessel, String wert) async => _gesperrt
      ? throw const SchluesselbundFehler(Schluesselbund.testinstanz)
      : await _zugriff(() => _innen != null ? _innen.schreiben(schluessel, wert) : _sicher.write(key: schluessel, value: wert));

  @override
  Future<void> loeschen(String schluessel) async => _gesperrt
      ? null
      : await _zugriff(() => _innen != null ? _innen.loeschen(schluessel) : _sicher.delete(key: schluessel));
}

/// Welche abgelegten Reste für ein Plugin noch vorliegen.
class PluginAblageReste {
  const PluginAblageReste({
    required this.datenordner,
    required this.einstellungen,
    required this.geheimnisse,
  });

  final bool datenordner;
  final bool einstellungen;
  final bool geheimnisse;

  bool get hatWelche => datenordner || einstellungen || geheimnisse;

  /// Deutsche Aufzählung für Rückfragen beim Deinstallieren.
  String get beschreibung {
    final teile = [
      if (datenordner) 'Datenordner',
      if (einstellungen) 'Einstellungen',
      if (geheimnisse) 'Geheimnisse',
    ];
    if (teile.isEmpty) return '';
    if (teile.length == 1) return teile.first;
    if (teile.length == 2) return '${teile[0]} und ${teile[1]}';
    return '${teile[0]}, ${teile[1]} und ${teile[2]}';
  }
}

/// Ablage aller Plugins: Datenordner, Einstellungen und Geheimnisse.
class PluginAblage {
  PluginAblage({
    required String datenWurzel,
    required String einstellungenWurzel,
    required this.geheimnisse,
  }) : datenWurzel = p.normalize(p.absolute(datenWurzel)),
       einstellungenWurzel = p.normalize(p.absolute(einstellungenWurzel));

  /// Standard-Ablage im Einstellungsordner mit dem Schlüsselbund des Systems.
  factory PluginAblage.standard() => PluginAblage(
    datenWurzel: pluginDatenOrdner,
    einstellungenWurzel: pluginEinstellungenOrdner,
    geheimnisse: SystemGeheimnisSpeicher(),
  );

  final String datenWurzel;
  final String einstellungenWurzel;
  final GeheimnisSpeicher geheimnisse;

  static const _geheimnisIndexDatei = 'geheimnisse.json';
  static const _behaltenDatei = '.behalten';

  /// Vorgemerkte Geheimniswerte je Plugin (nur im Arbeitsspeicher, nie auf
  /// Platte): werden in Protokollzeilen und Antworten an die KI ersetzt.
  final _gemerkteGeheimnisse = <String, Set<String>>{};

  /// Serialisiert Schreib- und Löschvorgänge je Plugin, damit parallele
  /// Anfragen weder dieselbe Zwischendatei noch das Schlüsselverzeichnis
  /// gegeneinander überschreiben.
  final _vorgaenge = <String, Future<void>>{};
  var _tmpZaehler = 0;

  Future<T> _nacheinander<T>(String kurzname, Future<T> Function() vorgang) async {
    final ergebnis = (_vorgaenge[kurzname] ?? Future<void>.value()).then((_) => vorgang());
    final fertig = ergebnis.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _vorgaenge[kurzname] = fertig;
    try {
      return await ergebnis;
    } finally {
      // Only drops the bookkeeping entry. Do not await the removed future here:
      // inside `finally` that would wait for the queued job.
      if (identical(_vorgaenge[kurzname], fertig)) unawaited(_vorgaenge.remove(kurzname));
    }
  }

  void _geheimnisMerken(String kurzname, String wert) {
    if (wert.length < geheimnisSperrMindestlaenge) return;
    (_gemerkteGeheimnisse[kurzname] ??= <String>{}).add(wert);
  }

  /// Ersetzt jedes für [kurzname] vorgemerkte Geheimnis in [text] durch
  /// [geheimnisPlatzhalter] (längste Werte zuerst).
  String geheimnisseEntfernen(String kurzname, String text) {
    final werte = _gemerkteGeheimnisse[kurzname];
    if (werte == null || werte.isEmpty || text.isEmpty) return text;
    final sortiert = werte.toList()..sort((a, b) => b.length.compareTo(a.length));
    var aus = text;
    for (final w in sortiert) {
      if (aus.contains(w)) aus = aus.replaceAll(w, geheimnisPlatzhalter);
    }
    return aus;
  }

  /// Die Schreibweisen des Wurzelordners für Datenordner (roh und aufgelöst),
  /// damit die Datenschutzprüfung jeden Pfad darunter von Anfang an erkennt.
  Set<String> get pfadformen {
    final formen = <String>{datenWurzel};
    final d = Directory(datenWurzel);
    if (d.existsSync()) {
      formen.add(d.resolveSymbolicLinksSync());
    } else {
      final eltern = Directory(p.dirname(datenWurzel));
      if (eltern.existsSync()) {
        formen.add(p.join(eltern.resolveSymbolicLinksSync(), p.basename(datenWurzel)));
      }
    }
    return formen;
  }

  static void _kurznamePruefen(String kurzname) {
    if (!_kurznameMuster.hasMatch(kurzname)) {
      throw ArgumentError.value(kurzname, 'kurzname', 'Ungültiger Kurzname eines Plugins.');
    }
  }

  static String _profilteil(String profil) => RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(profil)
      ? profil
      : 'p-${sha256.convert(utf8.encode(profil)).toString().substring(0, 16)}';

  static String _geheimnisSchluessel(String kurzname, String name, {String? profil}) => profil == null
      ? 'plugin.geheimnis.$kurzname.global.$name'
      : 'plugin.geheimnis.$kurzname.profil.${_profilteil(profil)}.$name';

  String _datenPfad(String kurzname) {
    _kurznamePruefen(kurzname);
    return p.join(datenWurzel, kurzname);
  }

  String _einstellungenOrdnerFuer(String kurzname) {
    _kurznamePruefen(kurzname);
    return p.join(einstellungenWurzel, kurzname);
  }

  File _einstellungenDatei(String kurzname, String? profil) => File(
    p.join(
      _einstellungenOrdnerFuer(kurzname),
      profil == null ? 'global.json' : 'profil-${_profilteil(profil)}.json',
    ),
  );

  File _indexDatei(String kurzname) => File(p.join(_einstellungenOrdnerFuer(kurzname), _geheimnisIndexDatei));

  File _behaltenMarker(String kurzname) => File(p.join(_einstellungenOrdnerFuer(kurzname), _behaltenDatei));

  void _behaltenEntfernen(String kurzname) {
    final f = _behaltenMarker(kurzname);
    if (f.existsSync()) {
      try {
        f.deleteSync();
      } on FileSystemException {
        // Unkritisch.
      }
    }
  }

  /// Legt den Datenordner des Plugins [kurzname] an und liefert seinen Pfad.
  Future<String> datenordner(String kurzname) async {
    final roh = _datenPfad(kurzname);
    final dir = await Directory(roh).create(recursive: true);
    _behaltenEntfernen(kurzname);
    return dir.resolveSymbolicLinksSync();
  }

  /// Alle bekannten Schreibweisen des Datenordners von [kurzname].
  Set<String> datenordnerPfadformen(String kurzname) {
    final roh = _datenPfad(kurzname);
    final dir = Directory(roh);
    return {roh, if (dir.existsSync()) dir.resolveSymbolicLinksSync()};
  }

  /// Liest die gespeicherten Einstellungen für [kurzname] (global oder für
  /// [profil]); leeres Objekt, wenn noch nichts gespeichert ist.
  Future<Map<String, Object?>> einstellungenLesen(String kurzname, {String? profil}) async {
    final datei = _einstellungenDatei(kurzname, profil);
    if (!datei.existsSync()) return <String, Object?>{};
    final text = await datei.readAsString();
    final json = jsonDecode(text);
    if (json is! Map<String, Object?>) {
      throw const FormatException('Gespeicherte Plugin-Einstellungen sind kein JSON-Objekt.');
    }
    return Map<String, Object?>.of(json);
  }

  /// Speichert [werte] als Einstellungen für [kurzname] (global oder für
  /// [profil]), atomar, je Plugin serialisiert und nur für dieses
  /// Benutzerkonto lesbar.
  Future<void> einstellungenSetzen(String kurzname, Map<String, Object?> werte, {String? profil}) =>
      _nacheinander(kurzname, () async {
        final datei = _einstellungenDatei(kurzname, profil);
        await _atomarSchreiben(datei, jsonEncode(werte));
        _behaltenEntfernen(kurzname);
      });

  /// Speichert das Geheimnis [name] für [kurzname] (global oder für [profil])
  /// im Schlüsselbund. Der Schlüssel wird vorab im Index vermerkt (nie der
  /// Wert), damit ein Abbruch während des Schreibens keinen unauffindbaren
  /// Schlüsselbund-Eintrag hinterlässt.
  Future<void> geheimnisSetzen(String kurzname, String name, String wert, {String? profil}) =>
      _nacheinander(kurzname, () async {
        _kurznamePruefen(kurzname);
        _geheimnisMerken(kurzname, wert);
        final schluessel = _geheimnisSchluessel(kurzname, name, profil: profil);
        final index = _indexLesen(kurzname);
        final warNeu = index.add(schluessel);
        if (warNeu) await _indexSchreiben(kurzname, index);
        try {
          await geheimnisse.schreiben(schluessel, wert);
        } catch (_) {
          if (warNeu) {
            final aktuell = _indexLesen(kurzname)..remove(schluessel);
            try {
              await _indexSchreiben(kurzname, aktuell);
            } catch (_) {}
          }
          rethrow;
        }
        _behaltenEntfernen(kurzname);
      });

  /// Liest das Geheimnis [name] für [kurzname] (global oder für [profil]);
  /// null, wenn kein Eintrag vorliegt. Merkt den Wert im Arbeitsspeicher vor.
  Future<String?> geheimnisLesen(String kurzname, String name, {String? profil}) async {
    _kurznamePruefen(kurzname);
    final schluessel = _geheimnisSchluessel(kurzname, name, profil: profil);
    final wert = await geheimnisse.lesen(schluessel);
    if (wert != null) _geheimnisMerken(kurzname, wert);
    return wert;
  }

  /// Löscht das Geheimnis [name] für [kurzname] (global oder für [profil]).
  /// Liefert true, wenn ein Eintrag vorlag und gelöscht wurde; false, wenn
  /// kein Eintrag da war.
  Future<bool> geheimnisLoeschen(String kurzname, String name, {String? profil}) =>
      _nacheinander(kurzname, () async {
        _kurznamePruefen(kurzname);
        final schluessel = _geheimnisSchluessel(kurzname, name, profil: profil);
        final vorhanden = await geheimnisse.lesen(schluessel);
        if (vorhanden == null) {
          final index = _indexLesen(kurzname);
          if (index.remove(schluessel)) await _indexSchreiben(kurzname, index);
          return false;
        }
        await geheimnisse.loeschen(schluessel);
        final index = _indexLesen(kurzname);
        if (index.remove(schluessel)) await _indexSchreiben(kurzname, index);
        return true;
      });

  /// Prüft lokal ohne Schlüsselbund-Zugriff, welche Reste für [kurzname] da
  /// sind (Datenordner, Einstellungen, gemerkte Geheimnisschlüssel).
  PluginAblageReste restePruefen(String kurzname) {
    _kurznamePruefen(kurzname);
    final hatDaten = Directory(_datenPfad(kurzname)).existsSync();
    final einDir = Directory(_einstellungenOrdnerFuer(kurzname));
    var hatEinstellungen = false;
    if (einDir.existsSync()) {
      for (final e in einDir.listSync(followLinks: false)) {
        if (e is! File) continue;
        final name = p.basename(e.path);
        if (name == 'global.json' || (name.startsWith('profil-') && name.endsWith('.json'))) {
          hatEinstellungen = true;
          break;
        }
      }
    }
    final hatGeheimnisse = _indexLesen(kurzname).isNotEmpty;
    return PluginAblageReste(
      datenordner: hatDaten,
      einstellungen: hatEinstellungen,
      geheimnisse: hatGeheimnisse,
    );
  }

  /// Löscht Datenordner, gespeicherte Einstellungen und alle im Index
  /// vermerkten Geheimnisse des Plugins [kurzname]. Scheitert das Löschen
  /// eines Geheimnisses (etwa weil der Schlüsselbund unter Linux fehlt oder
  /// gesperrt ist), bleiben der Index und der zugehörige Einstellungsordner
  /// erhalten, damit die Einträge nicht unbemerkt verloren gehen.
  Future<void> allesLoeschen(String kurzname) => _nacheinander(kurzname, () async {
    _kurznamePruefen(kurzname);
    final index = _indexLesen(kurzname);
    for (final schluessel in index.toList()) {
      await geheimnisse.loeschen(schluessel);
      index.remove(schluessel);
      await _indexSchreiben(kurzname, index);
    }
    final daten = Directory(_datenPfad(kurzname));
    if (daten.existsSync()) daten.deleteSync(recursive: true);
    final ein = Directory(_einstellungenOrdnerFuer(kurzname));
    if (ein.existsSync()) ein.deleteSync(recursive: true);
  });

  /// Kurznamen von Plugins, für die noch Ablagereste da sind, die aber nicht
  /// mehr in [vorhandene] stehen und für die die Lehrkraft nicht „Behalten“
  /// gewählt hat (Deinstallation über einen eigenen Installer).
  List<String> verwaisteKurznamen(Set<String> vorhandene) {
    final kandidaten = <String>{};
    for (final wurzel in [datenWurzel, einstellungenWurzel]) {
      final dir = Directory(wurzel);
      if (!dir.existsSync()) continue;
      for (final e in dir.listSync(followLinks: false)) {
        if (e is! Directory) continue;
        final name = p.basename(e.path);
        if (_kurznameMuster.hasMatch(name)) kandidaten.add(name);
      }
    }
    final ergebnis = [
      for (final k in kandidaten)
        if (!vorhandene.contains(k) && !_behaltenMarker(k).existsSync() && restePruefen(k).hatWelche) k,
    ]..sort();
    return ergebnis;
  }

  /// Merkt, dass die Lehrkraft die Reste eines entfernten Plugins behalten
  /// möchte, damit nicht bei jedem weiteren Start erneut gefragt wird.
  void behaltenMerken(String kurzname) {
    _kurznamePruefen(kurzname);
    final f = _behaltenMarker(kurzname);
    f.parent.createSync(recursive: true);
    f.writeAsStringSync('behalten\n');
    dateiPrivat(f.path);
  }

  /// Entfernt die „Behalten“-Markierung für alle derzeit installierten Plugins,
  /// damit nach einer Neuinstallation und erneuten Deinstallation wieder
  /// gefragt wird.
  void vorhandeneAktualisieren(Set<String> vorhandene) {
    for (final k in vorhandene) {
      if (_kurznameMuster.hasMatch(k)) _behaltenEntfernen(k);
    }
  }

  Set<String> _indexLesen(String kurzname) {
    final f = _indexDatei(kurzname);
    if (!f.existsSync()) return <String>{};
    try {
      final json = jsonDecode(f.readAsStringSync());
      if (json is! List) return <String>{};
      return {for (final e in json) if (e is String && e.startsWith('plugin.geheimnis.$kurzname.')) e};
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> _indexSchreiben(String kurzname, Set<String> schluessel) async {
    final f = _indexDatei(kurzname);
    if (schluessel.isEmpty) {
      if (f.existsSync()) await f.delete();
      return;
    }
    final sortiert = schluessel.toList()..sort();
    await _atomarSchreiben(f, jsonEncode(sortiert));
  }

  Future<void> _atomarSchreiben(File ziel, String inhalt) async {
    await ziel.parent.create(recursive: true);
    final tmp = File('${ziel.path}.tmp.$pid.${++_tmpZaehler}');
    await tmp.writeAsString(inhalt, flush: true);
    dateiPrivat(tmp.path);
    await tmp.rename(ziel.path);
  }

  @override
  String toString() => 'PluginAblage()';
}

/// Eine HTTP-Antwort der Ablage-Endpunkte (Status und JSON).
typedef AblageAntwort = ({int status, Map<String, Object?> json});

AblageAntwort _fehler(int status, String text) => (status: status, json: {'fehler': text});

/// Prüft das optionale Feld `profil`: null oder nicht-leerer Text ohne
/// Steuerzeichen, höchstens [ablageProfilHoechstens] Zeichen.
({String? profil, String? fehler}) _profilLesen(Map<String, Object?> daten) {
  if (!daten.containsKey('profil') || daten['profil'] == null) return (profil: null, fehler: null);
  final pWert = daten['profil'];
  if (pWert is! String) return (profil: null, fehler: 'profil muss Text sein.');
  final t = pWert.trim();
  if (t.isEmpty || t.length > ablageProfilHoechstens || _steuerzeichen.hasMatch(t)) {
    return (profil: null, fehler: 'profil muss ein nicht leerer Text ohne Steuerzeichen sein.');
  }
  return (profil: t, fehler: null);
}

String? _geheimnisNameLesen(Map<String, Object?> daten) {
  final n = daten['name'];
  if (n is! String || !_geheimnisNameMuster.hasMatch(n)) return null;
  return n;
}

/// `POST /v1/datenordner` `{}` -> `{"pfad": "…"}`.
Future<AblageAntwort> ablageDatenordner(
  PluginAblage? ablage,
  Datenschutzpruefung pruefung,
  String kurzname,
) async {
  if (ablage == null) return _fehler(HttpStatus.serviceUnavailable, 'Ablage ist hier nicht verfügbar.');
  try {
    final pfad = await ablage.datenordner(kurzname);
    for (final f in ablage.datenordnerPfadformen(kurzname)) {
      pruefung.pfadSperren(f, herkunft: Herkunft.datenOrdner);
    }
    return (status: HttpStatus.ok, json: {'pfad': pfad});
  } on FileSystemException catch (x) {
    return _fehler(HttpStatus.internalServerError, 'Datenordner ließ sich nicht anlegen (${x.runtimeType}).');
  }
}

/// `POST /v1/einstellungen/setzen` `{"werte": {…}, "profil"?}` -> `{}`.
Future<AblageAntwort> ablageEinstellungenSetzen(
  PluginAblage? ablage,
  String kurzname,
  Map<String, Object?> daten,
) async {
  if (ablage == null) return _fehler(HttpStatus.serviceUnavailable, 'Ablage ist hier nicht verfügbar.');
  final werte = daten['werte'];
  if (werte is! Map<String, Object?>) {
    return _fehler(HttpStatus.badRequest, 'werte fehlt: ein JSON-Objekt mit den Einstellungen.');
  }
  final pErgebnis = _profilLesen(daten);
  if (pErgebnis.fehler != null) return _fehler(HttpStatus.badRequest, pErgebnis.fehler!);
  try {
    await ablage.einstellungenSetzen(kurzname, werte, profil: pErgebnis.profil);
    return (status: HttpStatus.ok, json: <String, Object?>{});
  } on FileSystemException catch (x) {
    return _fehler(HttpStatus.internalServerError, 'Einstellungen ließen sich nicht speichern (${x.runtimeType}).');
  }
}

/// `POST /v1/einstellungen/lesen` `{"profil"?}` -> `{"werte": {…}}`.
Future<AblageAntwort> ablageEinstellungenLesen(
  PluginAblage? ablage,
  String kurzname,
  Map<String, Object?> daten,
) async {
  if (ablage == null) return _fehler(HttpStatus.serviceUnavailable, 'Ablage ist hier nicht verfügbar.');
  final pErgebnis = _profilLesen(daten);
  if (pErgebnis.fehler != null) return _fehler(HttpStatus.badRequest, pErgebnis.fehler!);
  try {
    final werte = await ablage.einstellungenLesen(kurzname, profil: pErgebnis.profil);
    return (status: HttpStatus.ok, json: {'werte': werte});
  } on FormatException {
    return _fehler(HttpStatus.internalServerError, 'Gespeicherte Einstellungen ließen sich nicht lesen.');
  } on FileSystemException catch (x) {
    return _fehler(HttpStatus.internalServerError, 'Einstellungen ließen sich nicht lesen (${x.runtimeType}).');
  }
}

/// `POST /v1/geheimnis/setzen` `{"name": …, "wert": …, "profil"?}` -> `{}`.
Future<AblageAntwort> ablageGeheimnisSetzen(
  PluginAblage? ablage,
  String kurzname,
  Map<String, Object?> daten,
) async {
  if (ablage == null) return _fehler(HttpStatus.serviceUnavailable, 'Geheimnisspeicher ist hier nicht verfügbar.');
  final name = _geheimnisNameLesen(daten);
  if (name == null) {
    return _fehler(
      HttpStatus.badRequest,
      'name fehlt oder ungültig: Buchstaben, Ziffern, Punkt, Bindestrich oder Unterstrich, höchstens 120 Zeichen.',
    );
  }
  final wert = daten['wert'];
  if (wert is! String || wert.isEmpty || wert.length > geheimnisWertHoechstens) {
    return _fehler(
      HttpStatus.badRequest,
      'wert fehlt oder ungültig: nicht leerer Text, höchstens $geheimnisWertHoechstens Zeichen.',
    );
  }
  final pErgebnis = _profilLesen(daten);
  if (pErgebnis.fehler != null) return _fehler(HttpStatus.badRequest, pErgebnis.fehler!);
  try {
    await ablage.geheimnisSetzen(kurzname, name, wert, profil: pErgebnis.profil);
    return (status: HttpStatus.ok, json: <String, Object?>{});
  } on SchluesselbundFehler catch (e) {
    return _fehler(HttpStatus.serviceUnavailable, e.meldung);
  } catch (x) {
    // Nie den Wert oder einen Fehlertext aus dem Schlüsselbund weitergeben (E11).
    return _fehler(HttpStatus.internalServerError, 'Geheimnis ließ sich nicht speichern (${x.runtimeType}).');
  }
}

/// `POST /v1/geheimnis/lesen` `{"name": …, "profil"?}` -> `{"wert": …}` oder 404.
Future<AblageAntwort> ablageGeheimnisLesen(
  PluginAblage? ablage,
  String kurzname,
  Map<String, Object?> daten,
) async {
  if (ablage == null) return _fehler(HttpStatus.serviceUnavailable, 'Geheimnisspeicher ist hier nicht verfügbar.');
  final name = _geheimnisNameLesen(daten);
  if (name == null) {
    return _fehler(
      HttpStatus.badRequest,
      'name fehlt oder ungültig: Buchstaben, Ziffern, Punkt, Bindestrich oder Unterstrich, höchstens 120 Zeichen.',
    );
  }
  final pErgebnis = _profilLesen(daten);
  if (pErgebnis.fehler != null) return _fehler(HttpStatus.badRequest, pErgebnis.fehler!);
  try {
    final wert = await ablage.geheimnisLesen(kurzname, name, profil: pErgebnis.profil);
    if (wert == null) return _fehler(HttpStatus.notFound, 'Für diesen Namen gibt es kein gespeichertes Geheimnis.');
    return (status: HttpStatus.ok, json: {'wert': wert});
  } on SchluesselbundFehler catch (e) {
    return _fehler(HttpStatus.serviceUnavailable, e.meldung);
  } catch (x) {
    return _fehler(HttpStatus.internalServerError, 'Geheimnis ließ sich nicht lesen (${x.runtimeType}).');
  }
}

/// `POST /v1/geheimnis/loeschen` `{"name": …, "profil"?}` -> `{}` oder 404.
Future<AblageAntwort> ablageGeheimnisLoeschen(
  PluginAblage? ablage,
  String kurzname,
  Map<String, Object?> daten,
) async {
  if (ablage == null) return _fehler(HttpStatus.serviceUnavailable, 'Geheimnisspeicher ist hier nicht verfügbar.');
  final name = _geheimnisNameLesen(daten);
  if (name == null) {
    return _fehler(
      HttpStatus.badRequest,
      'name fehlt oder ungültig: Buchstaben, Ziffern, Punkt, Bindestrich oder Unterstrich, höchstens 120 Zeichen.',
    );
  }
  final pErgebnis = _profilLesen(daten);
  if (pErgebnis.fehler != null) return _fehler(HttpStatus.badRequest, pErgebnis.fehler!);
  try {
    final geloescht = await ablage.geheimnisLoeschen(kurzname, name, profil: pErgebnis.profil);
    if (!geloescht) return _fehler(HttpStatus.notFound, 'Für diesen Namen gibt es kein gespeichertes Geheimnis.');
    return (status: HttpStatus.ok, json: <String, Object?>{});
  } on SchluesselbundFehler catch (e) {
    return _fehler(HttpStatus.serviceUnavailable, e.meldung);
  } catch (x) {
    return _fehler(HttpStatus.internalServerError, 'Geheimnis ließ sich nicht löschen (${x.runtimeType}).');
  }
}
