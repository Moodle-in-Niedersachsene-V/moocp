// Einrichtung der KI-Werkzeuge: die Verbindung zur App und die Skills.
//
// Damit ein KI-Werkzeug mit der App arbeitet, braucht es zweierlei: einen
// MCP-Eintrag je Instanzprofil (Name `moodle` beim Standardprofil) mit der
// Brücke von moocp als Befehl -- kein Port, kein Schlüssel --, und die Skills in
// genau der Version, die zu dieser App gehört -- ändert sich ein Werkzeug,
// ändert sich der Skill mit. Beides prüft die App beim Start für jedes
// gefundene KI-Werkzeug; geschrieben wird erst nach einem Klick im Dialog
// „KI-Werkzeuge einrichten", wie bei den Freigaben. Beim Deinstallieren
// entfernt die App beides wieder ([einrichtungEntfernen]).
//
// Alle vier Werkzeuge starten dieselbe Brücke (mcp/bruecke.dart) mit dem
// Profil als Argument; sie spricht über einen Kanal mit der App, den nur das
// eigene Konto erreicht (mcp/kanal.dart, E6). Einträge aus früheren Versionen
// mit Adresse und Schlüssel gelten als veraltet und werden ersetzt.
//
// Eingerichtet werden Claude Code, Codex (ChatGPT-App oder CLI), LM Studio und
// Antigravity. Alle vier sind MCP-Clients, die auf demselben Rechner laufen,
// Skills im Format `SKILL.md` laden und eigene Werkzeuge für Dateien haben --
// mehr braucht diese App von einem Client nicht. Der Chat der ChatGPT-App gehört nicht
// dazu (das in ihr mitgelieferte Codex schon, es teilt `~/.codex` mit der
// CLI): Er erreicht nur öffentliche HTTPS-Server, und der Weg über OpenAIs Tunnel
// führte unsere Werkzeuge aus dem Netz erreichbar heraus (E6) und brächte
// trotzdem keinen Zugriff auf den Arbeitsordner (E5). Ollama ist ein
// Modellserver und gar kein MCP-Client.
//
// Hier steht nur die Logik, ohne Oberfläche, damit sie sich an einem
// nachgebauten Ordnerbaum prüfen lässt (test/einrichtung_test.dart).

export 'einrichtung/umgebung.dart';
export 'einrichtung/werkzeug.dart';
export 'einrichtung/claude_code.dart';
export 'einrichtung/codex.dart';
export 'einrichtung/toml.dart';
export 'einrichtung/lm_studio.dart';
export 'einrichtung/antigravity.dart';
export 'einrichtung/werkzeugwahl.dart';
export 'einrichtung/bruecke.dart';
export 'einrichtung/skills.dart';
export 'einrichtung/stand.dart';
export 'einrichtung/school_selection.dart';
