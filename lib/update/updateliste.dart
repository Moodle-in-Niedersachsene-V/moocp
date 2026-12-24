// Was die Update-Prüfung anfragen darf (update.dart).
//
// Nach demselben Muster wie die Positivliste für Moodle (moodle/positivliste/)
// und die Liste für Bildschirmfotos (browserliste.dart): nicht „alles außer
// Verbotenem", sondern genau das neueste stabile Release, die Release-Liste
// und der Download daraus -- und jede Adresse einzeln geprüft, auch jedes
// Umleitungsziel. GitHub schickt den Download auf einen Speicherdienst weiter,
// mit einer unterschriebenen Adresse; ohne Prüfung des Ziels wäre die Liste
// wertlos.
//
// Der Marketplace (lib/marketplace) fragt über dieselbe Liste: die Liste aus
// [marketplaceHerkunft] und je Eintrag nur Release-Downloads aus dessen
// Repository ([neuesteReleaseDatei]).
//
// Mehr als diese Liste gibt es nicht: keine Einstellung für eine andere
// Herkunft, kein Herunterladen beliebiger Adressen. Was hier nicht steht,
// fragt die App nicht an. Und was hier steht, bekommt nichts von Moodle zu
// sehen -- die Prüfung hat ihre eigene Verbindung, ohne das Sitzungscookie
// (update.dart).
//
// Veränderlich ist an einer Adresse nur das Repository (die Herkunft): Die
// erlaubten Rechner und die Form der Adresse stehen fest. Wer prüft, nennt die
// Herkünfte als Liste (`quellen`); ohne Angabe gilt die von moocp selbst. Die
// Update-Prüfung eines Plugins (plugin/plugin_update.dart) nennt die
// Repositorys aus seiner Beschreibungsdatei -- sie sind das Einzige, was ein
// Plugin an dieser Liste ändert, und gelten nur für seine eigene Prüfung.

/// Die Repositorys auf GitHub, aus denen die Versionen von moocp kommen, in
/// der Reihenfolge der Abfrage. Eine spätere Herkunft wird nur gefragt, wenn es
/// unter den früheren kein Release gibt (E19). Die höchste Version über alle
/// zu nehmen, wäre gefährlich: Der Installer ist nicht signiert, und wer eine
/// einzige dieser Adressen übernähme, könnte mit einer hohen Versionsnummer
/// ein Update unterschieben.
const List<String> herkuenfte = ['Moodle-in-Niedersachsene-V/moocp', 'topse/moocp'];

/// Das Repository des Marketplace (E46) und seine eine Datei.
const String marketplaceHerkunft = 'Moodle-in-Niedersachsene-V/moocp-plugins';
const String marketplaceListenDatei = 'moocp-plugins.json';

/// Ein Dateiname im Release: ohne Pfad, ohne „?“ und „#“.
final RegExp _releaseDateiMuster = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]{0,120}$');

/// Die Datei [datei] aus dem neuesten Release von [herkunft], als
/// Release-Download ohne die GitHub-API: Sie zählt nicht in deren Grenze je
/// Rechneradresse, die sich eine ganze Schule teilt (E46). Wirft
/// [ArgumentError] bei einer ungültigen Herkunft oder einem Namen mit Pfad.
Uri neuesteReleaseDatei(String herkunft, String datei) {
  if (!herkunftGueltig(herkunft)) {
    throw ArgumentError.value(herkunft, 'herkunft', 'kein Repository der Form Besitzer/Name');
  }
  if (!_releaseDateiMuster.hasMatch(datei) || datei.contains('..')) {
    throw ArgumentError.value(datei, 'datei', 'kein einfacher Dateiname');
  }
  return Uri.parse('https://github.com/$herkunft/releases/latest/download/$datei');
}

/// Die README eines Repositorys, zum Öffnen im Browser der Lehrkraft; die App
/// selbst fragt sie nie an. Wirft [ArgumentError] bei einer ungültigen Herkunft.
Uri readmeAdresse(String herkunft) {
  if (!herkunftGueltig(herkunft)) {
    throw ArgumentError.value(herkunft, 'herkunft', 'kein Repository der Form Besitzer/Name');
  }
  return Uri.parse('https://github.com/$herkunft#readme');
}

/// Ein Repository bei GitHub, wie es als Herkunft zulässig ist: schlicht
/// „Besitzer/Name“. Der Besitzer besteht aus Buchstaben, Ziffern und Bindestrichen
/// (nicht am Anfang oder Ende, höchstens 39 Zeichen), der Name aus Buchstaben,
/// Ziffern, Punkt, Unterstrich und Bindestrich.
///
/// Die Regel ist eng, weil ein Name unmittelbar in eine Adresse eingesetzt wird:
/// „x/y/../../../users/z“ ergäbe nach dem Einsetzen (Uri.parse faltet „..“
/// weg) die Adresse „/users/z/releases/latest“, und „?“ oder „#“ schnitten den
/// Rest der Adresse ab. Ein Name, der aus dem Muster ausbräche, bestimmte so
/// selbst, was die Liste erlaubt -- und die Liste wäre wertlos.
bool herkunftGueltig(String herkunft) {
  if (!_herkunftMuster.hasMatch(herkunft)) return false;
  // „.“ und „..“ sind erlaubte Zeichen, aber als ganzer Name Pfadsegmente.
  final name = herkunft.substring(herkunft.indexOf('/') + 1);
  return name != '.' && name != '..';
}

final RegExp _herkunftMuster =
    RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?/[A-Za-z0-9._-]{1,100}$');

/// Die Abfrage des neuesten stabilen Releases oder der Release-Liste
/// ([nightly]) einer Herkunft. Die Liste wird nach E39 gefiltert.
/// Wirft [ArgumentError], wenn [herkunft] keine gültige Herkunft ist
/// ([herkunftGueltig]): Aus einem solchen Namen entsteht nie eine Adresse.
Uri releaseAbfrage(String herkunft, {bool nightly = false, int seite = 1}) {
  if (seite < 1 || (!nightly && seite != 1)) throw ArgumentError.value(seite, 'seite');
  if (!herkunftGueltig(herkunft)) {
    throw ArgumentError.value(herkunft, 'herkunft', 'kein Repository der Form Besitzer/Name');
  }
  return Uri.parse('https://api.github.com/repos/$herkunft/releases${nightly ? '' : '/latest'}'
      '${seite == 1 ? '' : '?page=$seite'}');
}

/// Prüft eine Adresse der Update-Prüfung -- vor jeder Anfrage und für jedes
/// Umleitungsziel. Rückgabe: null, wenn sie erlaubt ist, sonst der Grund
/// für Protokoll und Meldung.
///
/// [download] trennt die beiden Fälle: die Abfrage der Version (neueste
/// stabile Version oder Seiten der moocp-Release-Liste) und das Holen der Datei
/// (das Paket aus einem Release einer Herkunft und die Speicherdienste,
/// auf die GitHub dabei umleitet). [quellen] sind die
/// Herkünfte, deren Adressen gelten; ein Name darin, der keine gültige Herkunft
/// ist ([herkunftGueltig]), zählt nicht.
String? updateGesperrt(Uri uri, {required bool download, List<String> quellen = herkuenfte}) {
  if (uri.scheme != 'https') return 'kein https';
  if (uri.userInfo.isNotEmpty) return 'Adresse mit Anmeldedaten';
  final gueltige = quellen.where(herkunftGueltig).toList();
  if (!download) {
    final seite = int.tryParse(uri.queryParameters['page'] ?? '') ?? 1;
    return gueltige.any((h) => uri == releaseAbfrage(h) ||
        (herkuenfte.contains(h) && seite >= 1 && uri == releaseAbfrage(h, nightly: true, seite: seite)))
        ? null
        : 'keine erlaubte Release-Abfrage';
  }
  if (uri.host == 'github.com') {
    return gueltige.any((h) =>
            uri.path.startsWith('/$h/releases/download/') || uri.path.startsWith('/$h/releases/latest/download/'))
        ? null
        : 'kein Download eines Releases aus den hinterlegten Repositorys';
  }
  // Die Speicherdienste, auf die GitHub weiterleitet (objects…,
  // release-assets…). Der Punkt vor dem Namen gehört dazu: Sonst passte
  // auch „githubusercontent.com.beispiel.test".
  if (uri.host.endsWith('.githubusercontent.com')) return null;
  return 'fremder Rechner (${uri.host})';
}
