import 'dart:async';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'umgebung.dart';
import 'bruecke.dart';

/// Ein KI-Werkzeug, das die App einrichten kann. Je Werkzeug steht hier, wo
/// es liegt, wie sein MCP-Eintrag geprüft und geschrieben wird und wohin
/// seine Skills gehören. Alles Übrige -- Vergleich der Skills, Reihenfolge,
/// Dialog -- ist für alle gleich.
abstract class KiWerkzeug {
  KiWerkzeug(this.umgebung, {String? bruecke})
      : bruecke = bruecke ?? umgebung.bruecke ?? brueckenOrt(umgebung: umgebung.variablen);

  final EinrichtungsUmgebung umgebung;

  /// Umgebungsvariablen des injizierten Umgebungs-Adapters.
  Map<String, String> get variablen => umgebung.variablen;

  /// Die Brücke, die eingetragen wird: die neben der laufenden App.
  final String bruecke;

  /// Legt die Brücke bereit, ehe ein Eintrag auf sie zeigt: Null, wenn sie da
  /// ist, sonst ein Satz, warum nicht ([brueckeBereitstellen]).
  String? brueckeBereit() => brueckeBereitstellen(bruecke, umgebung: umgebung);

  /// Ob [befehl] die Brücke von moocp ist und zu dieser Umgebung passt.
  bool brueckePasst(Object? befehl) =>
      befehl is String &&
      p.basename(befehl).toLowerCase() == brueckeExe &&
      File(befehl).existsSync() &&
      brueckeAktuell(befehl, umgebung: umgebung);

  /// Der Befehl und die Argumente, mit denen jedes KI-Werkzeug die Brücke für
  /// das Profil [name] startet. Mehr steht nicht im Eintrag: kein Port und
  /// kein Schlüssel, denn die Brücke findet den Kanal des Profils selbst und
  /// prüft ihn (kanal.dart).
  List<String> brueckenArgumente(String name) => ['--profil', name];

  /// Kurzname, unter dem die Wahl in den Einstellungen steht.
  String get id;

  /// Name für die Anzeige.
  String get name;

  /// Wohin die Inhalte gehen, die dieses Werkzeug aus der App liest. Steht im
  /// Dialog neben dem Namen. Bewusst vom eingestellten Modell her gesagt,
  /// nicht vom Werkzeug: Claude Code und Codex lassen sich auf andere Anbieter
  /// umstellen, und LM Studio kann neben lokalen Modellen auch Cloud-Modelle
  /// benutzen. Der Hinweis zum Datenschutz (README, Installer) gilt deshalb
  /// für jedes Werkzeug, auch für LM Studio.
  String get datenziel;

  /// Wo die Verbindung zur App wirkt, in einem Satz. Steht im Dialog unter
  /// dem Namen und im Abschluss. Nur Clients auf diesem Rechner erreichen die
  /// App (E6); der normale Chat von Claude Desktop und der ChatGPT-App ist
  /// keiner, ChatGPT und Claude im Browser auch nicht.
  String get wirkt;

  /// Ob das Werkzeug auf diesem Rechner benutzt wird. Nicht gefundene
  /// Werkzeuge erscheinen nicht im Dialog und werden nicht eingerichtet.
  bool get gefunden;

  /// Der Ordner, aus dem das Werkzeug persönliche Skills lädt.
  Directory get skillOrdner;

  /// Ob die App Eintrag und Austrag selbst vornehmen kann. Fehlt etwa die
  /// claude.exe, lässt sich bei Claude Code nichts eintragen -- die Skills
  /// aber schon.
  bool get bedienbar;

  /// Was fehlt, wenn [bedienbar] false ist; sonst null.
  String? get hindernis;

  /// Ein Hinweis für den Dialog, der nichts verhindert; sonst null.
  String? get hinweis => null;

  /// Der Stand des MCP-Eintrags [name] (E31: je Instanzprofil einer) in diesem Werkzeug.
  Verbindung verbindung({String name = mcpName});

  /// Trägt die App ein. null bei Erfolg, sonst eine Beschreibung -- nie mit
  /// der Ausgabe eines Programms.
  Future<String?> eintragen({String name = mcpName});

  /// Entfernt den Eintrag [name] wieder. null bei Erfolg.
  Future<String?> austragen({String name = mcpName});


  /// Ob der bestehende Eintrag noch auf dem alten, ungeschützten Kanal
  /// (HTTP-Adresse/Kopf statt lokaler Brücke) liegt.
  bool kanalVeraltet({String name = mcpName}) => false;

  /// Der Stand der Verbindung in Worten für den Dialog.
  String verbindungText(Verbindung v, {bool kanalUmstellen = false}) => switch (v) {
        Verbindung.aktuell => 'aktuell',
        Verbindung.fehlt => 'nicht eingetragen',
        Verbindung.veraltet =>
          kanalUmstellen ? 'Eintrag muss auf den geschützten Kanal umgestellt werden' : 'Eintrag muss aktualisiert werden',
        Verbindung.unlesbar => 'Konfiguration nicht lesbar, wird neu eingetragen',
      };
}
