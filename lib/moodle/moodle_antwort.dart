// Antwort-, Fehler-, Aufrufer- und Schutzdienst-Typen des Moodle-Zugangs.
//
// Reines Leaf-Modul ohne Abhängigkeit auf MoodleZugang oder Flutter, damit
// Module, die nur Fehler, Antworten oder eigene Aufrufer definieren, nicht den
// gesamten HTTP-Transport mitziehen.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'instanzadresse.dart';
import 'positivliste/erlaubt.dart';

export 'positivliste/erlaubt.dart';

class MoodleFehler implements Exception {
  MoodleFehler(this.meldung, {this.dienstFehlercode});
  final String meldung;

  /// Code aus einer Moodle-AJAX-Fehlerantwort unter HTTP 500.
  final String? dienstFehlercode;
  @override
  String toString() => meldung;
}

/// Der Satz, der jeder Meldung „Moodle zeigt das diesem Konto nicht" folgt.
/// Moodle antwortet auf eine Nummer, die es nicht gibt, und auf eine, die das
/// Konto nicht sehen darf, gleich (404, oder eine Fehlerseite ohne Formular);
/// die App kann beides nicht unterscheiden. Der häufigste Grund, wenn die
/// Lehrkraft die Seite im Browser öffnen kann: Sie arbeitet dort mit einem
/// anderen Konto als in moocp. Ohne diesen Hinweis hielt die KI die Sitzung
/// der App für gestört und riet zum Neustart. Den Namen des Kontos nennt die
/// Meldung nicht (A1); die Lehrkraft sieht ihn in der App.
const kontoHinweis = 'Lässt es sich im Browser öffnen, ist die Lehrkraft dort vermutlich mit einem anderen '
    'Konto angemeldet als in moocp – dann das Konto in der App prüfen. Ein Neustart der App hilft dabei nicht.';

/// Moodle zeigt [ziel] dem angemeldeten Konto nicht ([status]: der HTTP-Status
/// der Antwort). Siehe [kontoHinweis].
class KeinZugriff extends MoodleFehler {
  KeinZugriff(String ziel, int status)
      : super('Moodle zeigt $ziel dem in moocp angemeldeten Konto nicht (HTTP $status): Entweder gibt es '
            '$ziel auf dieser Instanz nicht, oder diesem Konto fehlt das Recht dazu. $kontoHinweis');
}

/// Eine Sicherung ist größer als die Grenze; sie wird nicht heruntergeladen,
/// und was schon geladen war, verschwindet wieder.
class DownloadZuGross extends MoodleFehler {
  DownloadZuGross(int maxBytes)
      : super('Die Sicherung ist größer als die erlaubten ${maxBytes ~/ (1024 * 1024)} MB; nicht heruntergeladen. '
            'Eine kleinere Auswahl sichern.');
}

/// A download reached the app but could not be stored on this computer: the
/// folder is missing, the disk is full, rights are missing or the file is
/// locked. Moodle and the connection are fine, so retrying only helps once
/// the cause on this computer is gone.
///
/// The message carries the operating system's text and the exception type,
/// never [FileSystemException.message] or [FileSystemException.path]: Dart
/// puts paths into both, and the path of the downloads folder must not reach
/// the AI, a plugin or the log.
class DownloadNotSaved extends MoodleFehler {
  DownloadNotSaved(FileSystemException e)
    : super(
        'Die Datei ließ sich nicht speichern (${_reason(e)}). An Moodle oder der Verbindung liegt es nicht; '
        'ein neuer Versuch hilft erst, wenn der Ordner da ist, genug Platz frei ist, die Rechte reichen und '
        'die Datei nicht gesperrt ist. Nichts übernommen.',
      );

  static String _reason(FileSystemException e) {
    // Windows ends its text with a full stop and a line break.
    final os = (e.osError?.message ?? '').replaceFirst(RegExp(r'[.\s]+$'), '').trim();
    return os.isEmpty ? '${e.runtimeType}' : '$os; ${e.runtimeType}';
  }
}

/// Eine Anfrage, die vor dem Senden abgewiesen wurde: fremder Rechner,
/// Sperrliste, Positivliste oder eine Regel des [Aufrufer]. Moodle hat sie nie
/// gesehen; ein neuer Versuch hilft nicht.
class AnfrageGesperrt extends MoodleFehler {
  AnfrageGesperrt(super.meldung);
}

/// A service answered with HTTP 403, from Moodle or a filter before it: nothing
/// was done, so a change is refused and not unclear (E37).
class DienstVerboten extends MoodleFehler {
  DienstVerboten(String name) : super('$name: Moodle hat die Anfrage abgelehnt (HTTP 403).');
}

/// Moodle hat das Formular beantwortet und nicht angenommen (Prüffehler im
/// Formular, 403 von Moodle oder einem Filter davor): Es wurde nichts
/// gespeichert. Anders als ein Abbruch ohne Antwort ist der Ausgang bekannt,
/// darum sperrt er das Objekt nicht (E37).
class FormularAbgelehnt extends MoodleFehler {
  FormularAbgelehnt(super.meldung);
}

/// Der Moodle-Pfad, an den [action] aus der Antwort [r] zeigt (E40): ohne
/// Basispfad, leer an die Adresse der Antwort samt Query. Ein Ziel außerhalb
/// der Instanz oder eines, das sich nicht lesen lässt, wird gesperrt. Die
/// Meldung nennt weder Pfad noch Werte (E11).
String aktionsPfad(Antwort r, String action) =>
    r.moodlePfadVon(action) ??
    (throw AnfrageGesperrt('Gesperrt: Das Formular nennt ein Ziel außerhalb dieser Moodle-Instanz '
        'oder keine lesbare Adresse. Dorthin wird nicht gesendet.'));

/// Der Moodle-Pfad, an den ein Link oder eine Datei-Adresse [roh] aus der
/// Antwort [r] zeigt (E40): gegen den Pfad der Antwort aufgelöst, ohne
/// Basispfad, ohne Anker. Eine Adresse außerhalb der Instanz, eine, die sich
/// nicht lesen lässt, eine leere und ein reiner Anker werden gesperrt – anders als bei
/// [aktionsPfad] heißt leer hier nicht „diese Seite“: Ein Link ohne Ziel ist
/// kein Download. Die Meldung nennt weder Pfad noch Werte (E11).
///
/// Ohne diese Abbildung ginge eine wurzelrelative Adresse roh an `lesen`, das
/// den Basispfad davorsetzt (`/schule/schule/…`), und eine fremde
/// wurzelrelative würde still auf die eigene Instanz umgedeutet.
String linkPfad(Antwort r, String roh) =>
    (roh.split('#').first.trim().isEmpty ? null : r.moodlePfadVon(roh)) ??
    (throw AnfrageGesperrt('Gesperrt: Die Antwort nennt eine Adresse außerhalb dieser Moodle-Instanz '
        'oder keine lesbare. Sie wird nicht gelesen.'));

/// Was das Lesen der Anmeldeseite über die Adresse sagt ([AnmeldeseiteFehler]).
enum AnmeldeseiteProblem {
  /// Die Anmeldeseite antwortet mit 404 oder ist die Seite eines anderen
  /// Servers: unter der Adresse liegt kein Moodle.
  nichtGefunden('Unter dieser Adresse antwortet kein Moodle. Die Adresse der Moodle-Startseite eingeben, so wie der '
      'Browser sie zeigt (ohne Seite dahinter wie /my).'),

  /// Die Anmeldeseite leitet auf eine andere Seite innerhalb von Moodle um.
  weiterleitung('Moodle leitet unter dieser Adresse auf eine andere Seite um. Die Adresse so eingeben, wie Moodle sie '
      'im Browser zeigt.'),

  /// Jede andere Antwort (etwa 429, 500, 503): sagt nichts über die Adresse.
  andere(null);

  const AnmeldeseiteProblem(this.hinweis);

  /// Der Satz für die Lehrkraft unter dem Adressfeld; null: keiner.
  final String? hinweis;
}

/// Ein [MoodleFehler] beim Lesen der Anmeldeseite, mit der Art, an der das
/// Adressfeld erkennt, ob es der Lehrkraft etwas sagen soll (nie am Text).
class AnmeldeseiteFehler extends MoodleFehler {
  AnmeldeseiteFehler(this.problem, super.meldung);
  final AnmeldeseiteProblem problem;
}

/// Der Zugang ist nicht angemeldet: Die Lehrkraft muss sich in der App
/// anmelden. Nichts wurde gesendet.
class NichtAngemeldet extends MoodleFehler {
  NichtAngemeldet() : super('Nicht angemeldet. Bitte in der App anmelden.');
}

/// The session is gone and logging in again did not bring it back: rejected,
/// failed, or the login page again. Every further request would end the same
/// way or with [NichtAngemeldet]. Unlike that one it says nothing about what
/// was sent, so a write stays open ([fehlerfolge]).
class SessionLost extends MoodleFehler {
  SessionLost(super.meldung);
}

/// Eine Antwort ist größer als die Grenze, die der Aufrufer für Text gesetzt
/// hat; gelesen wird nur bis zur Grenze, dann bricht die Anfrage ab.
class AntwortZuGross extends MoodleFehler {
  AntwortZuGross(int hoechstens, [this.status])
    : super('Die Antwort von Moodle ist größer als ${hoechstens ~/ 1024} KB; als Text nicht geliefert.');

  /// HTTP status of the response that was too large.
  final int? status;
}

/// Moodle war nicht zu erreichen: keine Verbindung, Abbruch, TLS-Fehler oder
/// keine Antwort innerhalb der Zeitgrenze.
class MoodleNichtErreichbar extends MoodleFehler {
  MoodleNichtErreichbar(super.meldung);
}

/// Der Client wartet nicht mehr auf das Werkzeug (sein Zeitlimit, ein Abbruch
/// in der Sitzung): Die lesende Anfrage an Moodle ist geschlossen, nichts
/// weiter gelesen. Nie bei einer schreibenden Anfrage -- die liefe sonst mit
/// unklarem Ausgang weiter (E37).
class MoodleAbgebrochen extends MoodleFehler {
  MoodleAbgebrochen() : super('Abgebrochen: Der Client wartet nicht mehr auf das Werkzeug; nichts weiter gelesen.');
}

/// Ob [x] sagt, dass Moodle selbst nicht antwortet oder die Anfrage nicht
/// ausgeführt wurde -- nicht, dass eine einzelne Datei fehlt. Wer viele
/// Anfragen nacheinander stellt (die Bilder einer Aktivität), macht dann nicht
/// mit der nächsten weiter: Jede wartete wieder bis zur Zeitgrenze, und das
/// Ergebnis wäre ein Teilstand, der wie ein Befund aussieht.
bool moodleAntwortetNicht(MoodleFehler x) => x is MoodleNichtErreichbar || x is SchutzPruefung || x is MoodleAbgebrochen;

/// Moodle hat die Zugangsdaten ausdrücklich abgelehnt: Das zählte bei Moodle
/// als Fehlversuch. Nur dann sind gespeicherte Zugangsdaten nachweislich
/// falsch und werden verworfen (E7); jede andere MoodleFehler-Art sagt nichts
/// über das Passwort -- auch eine abgebrochene Verbindung nach dem Senden, bei
/// der niemand weiß, ob es angekommen ist.
class MoodleAnmeldungAbgelehnt extends MoodleFehler {
  MoodleAnmeldungAbgelehnt(super.meldung);
}

/// Die Sitzung einer SSO-Anmeldung (E41) ist abgelaufen und die Lehrkraft hat
/// sich nicht neu angemeldet. Ein Passwort gibt es nicht, mit dem die App sich
/// neu anmelden könnte; die Lehrkraft meldet sich im Browser neu an.
class SsoSitzungAbgelaufen extends MoodleFehler {
  SsoSitzungAbgelaufen()
    : super(
        'Die Sitzung ist abgelaufen. In moocp im Browser neu anmelden (Knopf „Im Browser anmelden“), '
        'danach den Auftrag wiederholen.',
      );

  /// Der Aufruf hat fünf Minuten auf die neue Anmeldung gewartet.
  SsoSitzungAbgelaufen.nachWarten()
    : super(
        'Die Sitzung ist abgelaufen, und in den letzten fünf Minuten hat sich niemand in moocp im Browser '
        'neu angemeldet. Bitte in moocp im Browser neu anmelden (Knopf „Im Browser anmelden“) und den '
        'Auftrag danach wiederholen.',
      );
}

/// Die Sitzung lief während eines Schreibvorgangs ab, und die App hat mit dem
/// Passwort neu angemeldet; der Vorgang muss von vorn beginnen (frisches
/// Formular). Nur bei Passwort-Anmeldung: Eine SSO-Sitzung erneuert nur die
/// Lehrkraft, dort kommt [SsoSitzungAbgelaufen], und kein Schreibweg wiederholt
/// (E37, E41).
class SitzungAbgelaufen extends MoodleFehler {
  SitzungAbgelaufen() : super('Sitzung während des Schreibens abgelaufen.');
}

/// Ein Schutzdienst vor der Instanz hat die Anfrage gleich abgewiesen, statt
/// Moodle antworten zu lassen. Die Sperre trifft den Inhalt (HTML-Code als Text
/// in einem Code-Beispiel), nicht die Anmeldung: Derselbe Inhalt wird auch im
/// Browser der Lehrkraft abgewiesen. Nichts gespeichert; die App sagt es klar
/// und übergibt es an die Lehrkraft.
///
/// [sperre]: Statt einer Prüfung hat der Schutzdienst die Anfrage abgewiesen.
/// Sich als Browser auszugeben, wäre eine Umgehung wie bei der Prüfung (E22).
class SchutzPruefung extends MoodleFehler {
  SchutzPruefung({this.sperre = false})
    : super(
        sperre
            ? 'Der Schutzdienst vor Moodle hat das Formular abgewiesen. Nichts gespeichert. Ein neuer Versuch '
                  'hilft nicht. Ausgelöst wird das vom Inhalt, meist von HTML- oder JavaScript-Code als Text in einem '
                  'Code-Beispiel, etwa einem Tag mit Attribut; oft weist er dasselbe auch aus dem Browser ab. Dann '
                  'hilft nur, das Beispiel anders zu schreiben, oder der Betreiber der Instanz lässt es zu.'
            : 'Der Schutzdienst vor Moodle hat das Formular angehalten: Er verlangt eine Prüfung, die nur '
                  'ein Mensch im Browser bestehen kann. Nichts gespeichert. Ein neuer Versuch hilft nicht. Meist '
                  'löst Code im Text das aus, etwa ein Ereignis-Attribut wie onclick= in einem Code-Beispiel.',
      );
  final bool sperre;
}

/// Was ein Schutzdienst vor der Instanz aus einer Antwort gemacht hat.
enum Schutz { pruefung, sperre }

/// Erkennt die Antwort eines Schutzdienstes. Cloudflare kennzeichnet seine
/// Prüfseite mit `cf-mitigated: challenge`; eine Sperre durch eine seiner
/// Regeln dagegen nicht, sie ist ein 403 mit `server: cloudflare` und einer
/// eigenen Seite. Dieselben Kopfzeilen trägt aber jede Antwort, die
/// Cloudflare von Moodle durchreicht, auch ein 403 von Moodle selbst (ein
/// Recht fehlt) -- deshalb gilt ein 403 nur dann als Sperre, wenn die Seite
/// keine von Moodle ist: Jede Moodle-Seite setzt `M.cfg`.
Schutz? schutzErkennen(
  int status, {
  String? server,
  String? mitigated,
  required String text,
}) {
  if (mitigated == 'challenge') return Schutz.pruefung;
  if (status == 403 &&
      server?.toLowerCase() == 'cloudflare' &&
      !text.contains('M.cfg')) {
    return Schutz.sperre;
  }
  return null;
}

/// Eine Antwort von Moodle.
class Antwort {
  Antwort(
    this.status,
    this.adresse,
    this.bytes,
    this.inhaltstyp, {
    this.ort,
    this.schutz,
    String? pfad,
    this.instanz,
    this.notCacheable = false,
  }) : pfad = pfad ?? (adresse.hasQuery ? '${adresse.path}?${adresse.query}' : adresse.path);
  final int status;

  /// Die ganze Adresse, die gefragt wurde, mit dem Basispfad der Instanz.
  final Uri adresse;

  /// Der Moodle-Pfad von [adresse] (Pfad und Query ohne Basispfad, roh wie
  /// gesendet), so wie die Listen und jeder Vergleich mit einem Skript ihn
  /// sehen. Ohne Angabe (Antworten aus Tests) aus [adresse] gebildet.
  final String pfad;

  /// Die Instanz, die geantwortet hat; null nur bei Antworten, die ohne sie
  /// gebaut sind (Tests). Mit ihr bildet [moodlePfadVon] Adressen der Seite ab.
  final Instanzadresse? instanz;

  /// Der Moodle-Pfad einer Adresse, wie sie in dieser Antwort steht
  /// (Location-Kopf, Formularziel, Link), roh als Text und gegen [pfad]
  /// aufgelöst ([moodlePfadAufgeloest]); null, wenn sie nicht zur Instanz
  /// gehört oder die Antwort keine Instanz kennt. Null heißt gesperrt.
  String? moodlePfadVon(String roh) {
    final i = instanz;
    return i == null ? null : moodlePfadAufgeloest(i, pfad, roh);
  }

  final Uint8List bytes;
  final String? inhaltstyp;

  /// Location-Kopf einer Umleitung, sonst null.
  final String? ort;

  /// Ein Schutzdienst vor der Instanz hat statt Moodle geantwortet
  /// ([schutzErkennen]), sonst null.
  final Schutz? schutz;

  /// The Cache-Control header forbids caching (`no-cache`, `no-store`): for a
  /// theme stylesheet a sign that Moodle is building it without a cache just
  /// now (E44).
  final bool notCacheable;

  String get text => utf8.decode(bytes, allowMalformed: true);
}

/// Löst [roh], eine Adresse aus einer Antwort mit dem Moodle-Pfad [basis]
/// (Location-Kopf, Formularziel, Link), zu einem Moodle-Pfad auf, ohne sie je
/// durch Uri.parse zu schicken (instanzadresse.dart): Eine ganze Adresse und
/// eine ab dem Rechner (`//…`) oder der Wurzel (`/…`) prüft
/// [Instanzadresse.relativImInhalt]; eine relative (`edit.php`, `?id=3`, leer)
/// wird an [basis] angehängt wie im Browser, aber ohne Punktsegmente
/// aufzulösen, und dann ebenso geprüft – „..“ und „.“ lehnt die Prüfung ab.
/// Null heißt fremd und damit gesperrt.
String? moodlePfadAufgeloest(Instanzadresse instanz, String basis, String roh) {
  final ohneAnker = roh.split('#').first;
  if (ohneAnker.startsWith('/') || RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:').hasMatch(ohneAnker)) {
    return instanz.relativImInhalt(roh);
  }
  final basisPfad = basis.split('?').first;
  final String pfad;
  if (ohneAnker.isEmpty) {
    pfad = basis;
  } else if (ohneAnker.startsWith('?')) {
    pfad = '$basisPfad$ohneAnker';
  } else {
    pfad = '${basisPfad.substring(0, basisPfad.lastIndexOf('/') + 1)}$ohneAnker';
  }
  return instanz.relativ(instanz.absolut(pfad));
}

/// Wer eine Anfrage an Moodle stellt. Vom Aufrufer hängen ab, gegen welche
/// Listen die Adresse geprüft wird und in welcher Form das Protokoll die
/// Anfrage nennt; alles Übrige -- der Rechner der Instanz, die Sitzung, das
/// Senden -- ist für jeden Aufrufer dasselbe und bleibt im Zugangsmodul.
///
/// Jede Anfrage fragt ihren Aufrufer an denselben Stellen, auch ein Download:
/// die Prüfung vor dem Senden (`pruefePositivliste`), die Zeile danach
/// (`_protokolliere`). Aufrufer sind die eingebauten Werkzeuge der App, für
/// die Sperrliste und Positivliste wie in E3 gelten, ein Plugin, das über die
/// Adresse der App liest oder schreibt (plugin/moodle_lesen.dart,
/// plugin/moodle_schreiben.dart), und die App selbst, wenn sie für die
/// Datenschutzsperre die Namen der Teilnehmenden eines Kurses liest. Im
/// Protokoll eines Plugins und der Datenschutzprüfung steht nie ein Wert (A4).
/// Die Anmeldung stellt immer die App selbst, nie ein Plugin.
abstract class Aufrufer {
  /// Die Regel der Sperrliste, die [uri] sperrt, sonst null. Sie wird vor
  /// [erlaubt] gefragt: Was sie sperrt, geht nie hinaus.
  String? gesperrtDurch(Uri uri);

  /// Ob die Positivliste diese Anfrage erlaubt.
  bool erlaubt(
    String methode,
    Uri uri,
    Felder? formular,
    String? rumpf,
    Anhang? anhang,
  );

  /// Die Protokollzeile einer Anfrage, die [gesperrtDurch] mit [regel] sperrt.
  String sperrzeile(String methode, Uri uri, String regel);

  /// Die Protokollzeile einer Anfrage, die [erlaubt] nicht durchlässt.
  String ablehnzeile(String methode, Uri uri, Felder? formular);

  /// Die Protokollzeile einer gestellten Anfrage ohne ihren Status.
  String anfragezeile(String methode, Uri uri, Anhang? anhang);

  /// Der Pfad in einer Fehlerzeile des Protokolls (nicht erreichbar,
  /// Zeitgrenze, Abbruch). Ein Aufrufer, in dessen Adressen hinter dem
  /// Skriptnamen Daten stehen können, kürzt ihn (plugin/moodle_schreiben.dart).
  String pfadImProtokoll(Uri uri) => uri.path;

  /// Die Meldung, wenn [gesperrtDurch] die Anfrage mit [regel] sperrt; ohne
  /// Parameterwerte.
  String sperrmeldung(Uri uri, String regel) =>
      'Gesperrt (Datenschutz): ${uri.path} zeigt personenbezogene Daten -- Bewertungen, '
      'Abgaben, Versuche, Profile oder Protokolle. Die App liest sie grundsätzlich nicht. '
      'Dem Nutzer sagen, dass dieser Teil der Aufgabe offen bleibt, oder -- falls die '
      'Adresse harmlos ist -- dass die Sperre zu weit ist (Regel $regel).';

  /// Die Meldung, wenn [erlaubt] die Anfrage nicht durchlässt; ohne
  /// Parameterwerte.
  String ablehnmeldung(String methode, Uri uri) =>
      'Gesperrt: $methode ${uri.path} steht nicht auf der Positivliste dieses Servers '
      '(oder die Werte passen nicht zu dem, was dort erlaubt ist).';
}

/// Ob [modul] ein schlichter Modulname ist und damit in eine Adresse darf.
bool istModulname(String modul) => RegExp(r'^[a-z0-9_]{1,40}$').hasMatch(modul);

/// Refuses keys of [a] that [action] does not know.
void onlyKeys(String action, Map a, Iterable<String> keys) {
  final unknown = a.keys.where((k) => !keys.contains(k)).toList();
  if (unknown.isNotEmpty) {
    throw MoodleFehler('$action: ${unknown.join(', ')} gibt es hier nicht. Möglich: ${keys.join(', ')}.');
  }
}

/// [raw] as an object; [what] names it in the refusal.
Map<String, Object?> requireObject(Object? raw, String what) {
  if (raw is! Map) throw MoodleFehler('$what muss ein Objekt sein.');
  return raw.cast<String, Object?>();
}
