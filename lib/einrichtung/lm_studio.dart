import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as p;
import 'umgebung.dart';
import 'werkzeug.dart';

/// LM Studio mit seinem Agenten Bionic, einem eigenen Programm
/// (`%LOCALAPPDATA%\Programs\Bionic\Bionic.exe`) neben dem klassischen LM
/// Studio; beide teilen den Datenordner `~/.lmstudio`. Gemessen:
/// - Bionic liest `~/.lmstudio/mcp.json` nicht (die gehört zum klassischen
///   LM Studio), sondern führt seine Server in
///   `apps/bionic/.internal/ng-mcp.json`:
///   `{"servers": [{id, name, enabled, connection: {type: "stdio", command, args, env, timeoutMs}}]}`.
/// - Sein Dialog kennt nur lokale Befehle (stdio). Darum kommt die Brücke
///   hinein (mcp/bruecke.dart): `moocp-bruecke.exe --profil <Name>`, ohne Schlüssel.
/// - Weder `lmstudio://add_mcp` (geht an das klassische LM Studio) noch
///   `bionic://add_mcp` legen dort etwas an. Von Hand eintragen wäre der
///   dokumentierte Weg, ist aber für Lehrkräfte zu viel.
/// - Bionic liest die Liste im laufenden Betrieb neu: Ein Eintrag von außen
///   erscheint sofort und bleibt über einen Neustart.
/// - `timeoutMs` ist das Zeitlimit je Anfrage an den Server (in Bionic
///   „Request timeout" unter den erweiterten Optionen): fehlt es, 60
///   Sekunden; erlaubt ist jede positive ganze Zahl bis 2³¹−1. Danach bricht
///   Bionic den Werkzeugaufruf ab, auch während eine Freigabe offen ist --
///   darum trägt die App [clientZeitlimit] ein.
/// - Bilder aus Werkzeugergebnissen gibt Bionic nicht ans Modell weiter,
///   weder als Bildinhalt noch als eingebettete Ressource (darum legt
///   `bildschirmfoto` Dateien ab).
/// - Bionic verlangt in jeder Sitzung eine Erlaubnis für den Arbeitsordner;
///   sie lässt sich nicht vorab eintragen.
/// - Die Skills liegen in `~/.lmstudio/skills`, wie bei den anderen Werkzeugen
///   im eigenen Ordner: Claude Code liest keinen gemeinsamen, und nur so
///   bleibt das Deinstallieren eindeutig.
///
/// Also schreibt die App selbst hinein, ohne dass Bionic beendet werden muss.
/// Weil die Datei intern und nicht dokumentiert ist, so vorsichtig wie
/// möglich: Angefasst werden nur Einträge mit dem Namen des Profils, alles
/// andere bleibt; geschrieben wird über eine Zwischendatei, damit Bionic nie eine
/// halbe liest; eine Liste, die sich nicht lesen lässt, wird nicht
/// überschrieben. Ob Bionic den Eintrag auch annimmt, sieht die App erst an
/// der Verbindung („KI-Werkzeug verbunden" im Protokoll); der Dialog sagt
/// deshalb „eingetragen", nicht mehr.
class LmStudio extends KiWerkzeug {
  LmStudio(super.umgebung, {super.bruecke});

  @override
  String get id => 'lmstudio';
  @override
  String get name => 'LM Studio (Bionic)';
  @override
  String get datenziel => 'Inhalte gehen an das eingestellte Modell, lokal oder in der Cloud';
  @override
  String get wirkt => 'Wirkt im Agenten Bionic, nicht im klassischen LM Studio.';

  Directory get heim => Directory(p.join(heimPflicht(variablen), '.lmstudio'));

  /// Bionics Liste der MCP-Server.
  File get liste => File(p.join(heim.path, 'apps', 'bionic', '.internal', 'ng-mcp.json'));

  @override
  Directory get skillOrdner => Directory(p.join(heim.path, 'skills'));

  /// Gefunden ist LM Studio, sobald Bionic einmal gelaufen ist: Erst dann
  /// gibt es seine Liste, und erst Bionic arbeitet mit Werkzeugen und Skills.
  /// Bionic gibt es nur unter Windows; auf dem Mac wird es nicht angeboten,
  /// denn die Brücke ist eine .exe.
  @override
  bool get gefunden => Platform.isWindows && Directory(p.join(heim.path, 'apps', 'bionic')).existsSync();

  @override
  bool get bedienbar => true;
  @override
  String? get hindernis => null;

  @override
  String verbindungText(Verbindung v, {bool kanalUmstellen = false}) => switch (v) {
        Verbindung.aktuell => 'eingetragen',
        Verbindung.fehlt => 'nicht eingetragen',
        Verbindung.veraltet => 'der Eintrag weicht ab, wird ersetzt',
        Verbindung.unlesbar => 'Liste der MCP-Server von Bionic nicht lesbar',
      };

  /// Liest Bionics Liste. Fehlt sie, ist sie leer; lässt sie sich nicht
  /// lesen, wirft es -- dann wird nichts geschrieben.
  Map<String, dynamic> _lesen() {
    if (!liste.existsSync()) return {'servers': []};
    final text = liste.readAsStringSync().trim();
    if (text.isEmpty) return {'servers': []};
    final d = jsonDecode(text);
    if (d is! Map || d['servers'] is! List) throw const FormatException('ng-mcp.json ohne servers');
    return d.cast<String, dynamic>();
  }

  static bool _unser(Object? e, String name) => e is Map && e['name'] == name;

  /// Ob ein Eintrag so dasteht, wie [eintragen] ihn schreibt: die Brücke als
  /// lokaler Befehl mit dem Profil als Argument, [clientZeitlimit]. Welche
  /// Brücke, ist gleich -- installierte App und eigener Bau teilen
  /// Einstellungen und Kanal, die Brücke der einen erreicht auch die andere.
  /// Ob der Eintrag in Bionic eingeschaltet ist, entscheidet die Lehrkraft
  /// dort; eingetragen ist er so oder so.
  bool _passt(Map e, String name) {
    final c = e['connection'];
    if (c is! Map) return false;
    return (c['type'] ?? 'stdio') == 'stdio' &&
        brueckePasst(c['command']) &&
        gleichListe(c['args'], brueckenArgumente(name)) &&
        c['timeoutMs'] == clientZeitlimit.inMilliseconds;
  }

  @override
  Verbindung verbindung({String name = mcpName}) {
    try {
      final e = [for (final x in _lesen()['servers'] as List) if (_unser(x, name)) x as Map];
      if (e.isEmpty) return Verbindung.fehlt;
      return e.any((x) => _passt(x, name)) ? Verbindung.aktuell : Verbindung.veraltet;
    } catch (_) {
      return Verbindung.unlesbar;
    }
  }

  /// Ersetzt alle Einträge dieses Namens durch die Brücke, wie `claude mcp
  /// remove` und `add` es bei Claude Code tun. Die id eines vorhandenen
  /// bleibt, damit Bionic, was es daran hängt, nicht verliert.
  @override
  Future<String?> eintragen({String name = mcpName}) async {
    final bereit = brueckeBereit();
    if (bereit != null) return bereit;
    try {
      final d = _lesen();
      final server = d['servers'] as List;
      final id = server.where((e) => _unser(e, name)).map((e) => (e as Map)['id']).whereType<String>().firstOrNull;
      d['servers'] = [
        ...server.where((e) => !_unser(e, name)),
        {
          'id': id ?? _neueId(),
          'name': name,
          'enabled': true,
          'connection': {
            'type': 'stdio',
            'command': bruecke,
            'args': brueckenArgumente(name),
            'env': <String, String>{},
            'timeoutMs': clientZeitlimit.inMilliseconds,
          },
        },
      ];
      jsonAtomarSchreiben(liste, d);
      return null;
    } on FormatException {
      return 'Die Liste der MCP-Server von Bionic ist nicht lesbar und wurde nicht angefasst.';
    } catch (x) {
      return 'Bionics Liste nicht geschrieben (${x.runtimeType})';
    }
  }

  @override
  Future<String?> austragen({String name = mcpName}) async {
    try {
      final d = _lesen();
      final server = d['servers'] as List;
      if (!server.any((e) => _unser(e, name))) return null;
      d['servers'] = [...server.where((e) => !_unser(e, name))];
      jsonAtomarSchreiben(liste, d);
      return null;
    } on FormatException {
      return 'Die Liste der MCP-Server von Bionic ist nicht lesbar und wurde nicht angefasst.';
    } catch (x) {
      return 'Bionics Liste nicht geschrieben (${x.runtimeType})';
    }
  }
}

/// Eine zufällige UUID (Version 4), wie Bionic sie als id seiner Einträge
/// führt.
String _neueId() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}
