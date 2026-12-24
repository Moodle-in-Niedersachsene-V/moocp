// Der Zugang zu Moodle über HTTP, mit der Sitzung der Lehrkraft.
//
// Drei Dinge passieren hier und nirgends sonst:
//
//  1. Anmelden mit den Zugangsdaten, die die Lehrkraft in der App eingegeben
//     hat. Sie liegen nur im Arbeitsspeicher und nur, solange die App läuft;
//     sie werden nie gespeichert, nie protokolliert und nie an MCP gegeben.
//  2. Jede Anfrage prüfen, bevor sie rausgeht -- auch jedes Umleitungsziel:
//     zuerst gegen die Sperrliste (sperrliste.dart), dann gegen die
//     Positivliste. Geprüft werden Methode, Pfad, Parameter und bei
//     Schreibvorgängen die Formularwerte (etwa: ist es das Formular eines
//     Typs, den die App kennt?). Welche Kurse die Sitzung bearbeiten darf,
//     entscheidet Moodle selbst -- die App darf genau, was die Lehrkraft darf.
//     Was nicht auf der Liste steht, wird nicht angefragt. Das ist die Grenze,
//     die im Skill bisher nur beschrieben war; hier ist sie erzwungen.
//     Welche Listen gelten und wie die Zeile im Protokoll lautet, bestimmt der
//     Aufrufer der Anfrage ([Aufrufer]); den Download eingeschlossen, geht
//     jede Anfrage dafür durch dieselben zwei Stellen.
//  3. Eine abgelaufene Sitzung erkennen (Umleitung auf die Anmeldeseite),
//     genau einmal neu anmelden. Lesen wird wiederholt; Schreiben meldet
//     SitzungAbgelaufen, und das Werkzeug baut den ganzen Vorgang neu auf.
//     Schlägt die Neuanmeldung fehl, werden die Zugangsdaten verworfen --
//     keine Schleife, denn Moodle sperrt Konten nach mehreren Fehlversuchen.
//     Nur wenn Moodle schon vor dem Senden des Passworts nicht erreichbar
//     war, bleiben sie: Das ist kein Fehlversuch, und die nächste Anfrage
//     versucht es wieder (etwa nach dem Aufwachen aus dem Standby).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart' show Freigaben;
import '../print_preparation/format.dart' show themeStylesheetPattern;
import '../print_preparation/state.dart'
    show CssCheck, CssMissingPath, CssRead, CssUnreadable, PrintPreparationState, ScriptFinding, cssFindingIn, evaluate, logLine, scriptFindingIn;
import '../print_preparation/logo.dart'
    show MoodleLogo, MoodleLogoCheck, MoodleLogoUnavailable, checkMoodleLogoImage, moodleLogoIn, moodleLogoMaxBytes, moodleLogoPattern;
import '../print_preparation/version.dart' show printPreparationVersion;
import '../protokoll.dart';
import '../einstellungen_ort.dart';
import 'package:path/path.dart' as p;
import '../testschalter.dart';
import 'anmelde_browser.dart' show AnmeldeBrowserStarter;
import 'antwortgrenze.dart';
import 'anmeldeseite.dart';
import 'browserliste.dart';
import 'instanzadresse.dart';
import 'sicherung_regeln.dart';
import 'wiederherstellung_regeln.dart';
import 'course_badge_pages.dart';
import 'formular_lesen.dart' show Seitenangaben;
import 'gruppenueberschreibung_liste.dart';
import 'sperrliste.dart';
import 'sitzungs_waechter.dart';
import 'sso_anmeldung.dart';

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

/// Eine Sicherung ist größer als die Grenze ([archivGrenzeStandard]); sie wird nicht
/// heruntergeladen, und was schon geladen war, verschwindet wieder.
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

/// Eine Antwort ist größer als die Grenze, die der Aufrufer für Text gesetzt
/// hat ([MoodleZugang.lesenAls]); gelesen wird nur bis zur Grenze, dann bricht
/// die Anfrage ab.
class AntwortZuGross extends MoodleFehler {
  AntwortZuGross(int hoechstens)
    : super('Die Antwort von Moodle ist größer als ${hoechstens ~/ 1024} KB; als Text nicht geliefert.');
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

/// Die Prüfung einer übernommenen Sitzung ([MoodleZugang._ssoPruefen]) hat
/// eindeutig ergeben, dass sie nicht angemeldet ist: Formular, Gast oder eine
/// Umleitung (#638).
class _SitzungNichtAngenommen extends MoodleFehler {
  _SitzungNichtAngenommen(super.meldung);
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

/// Gründe, die die Oberfläche beim Ablauf einer SSO-Sitzung nennt.
const _ssoAblaufGrund =
    'Moodle hat die Sitzung beendet, zum Beispiel weil die Sitzungszeit um ist oder der Rechner geschlafen hat.';
const _ssoAblaufGrundKurz = 'Moodle hat die Sitzung beendet, zum Beispiel weil der Rechner geschlafen hat.';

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

typedef Felder = List<MapEntry<String, String>>;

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

/// Eine Datei für einen Upload.
class Anhang {
  Anhang(this.feld, this.dateiname, this.bytes, this.mime);
  final String feld;
  final String dateiname;
  final List<int> bytes;
  final String mime;
}

/// Eine Regel der Positivliste.
class Erlaubt {
  const Erlaubt(
    this.methode,
    this.pfad,
    this.zweck, {
    this.parameter,
    this.formular,
    this.inhalt,
    this.anhang,
    this.lesend = false,
    this.nurNamenssperre = false,
    this.nurVoraussetzungen = false,
    this.nurGruppenueberschreibung = false,
    this.nurKursbadge = false,
  });
  final String methode;
  final String pfad;
  final String zweck;

  /// Ob die Regel nur für den einen Aufrufer gilt, mit dem die App selbst die
  /// Namen der Teilnehmenden eines Kurses für die Datenschutzprüfung liest (E36,
  /// [MoodleZugang.teilnehmendenseiteLesen]). Für die eingebauten Werkzeuge
  /// ([MoodleZugang.erlaubt]) und für Plugins ([MoodleZugang.erlaubtZumLesen])
  /// gibt es eine solche Regel nicht.
  final bool nurNamenssperre;

  /// Ob die Regel nur für den einen Aufrufer gilt, mit dem `voraussetzungen_setzen`
  /// das Formular einer bestehenden Aktivität speichert
  /// ([MoodleZugang.voraussetzungenSpeichern]). [MoodleZugang.erlaubt] kennt sie
  /// nicht: Für `aendern` bleiben die Aktivitätsarten beschränkt.
  final bool nurVoraussetzungen;

  /// Ob die Regel nur für den einen Aufrufer gilt, mit dem eine bestehende
  /// Gruppenüberschreibung eines Tests geändert oder gelöscht wird
  /// ([Gruppenueberschreibung]). [MoodleZugang.erlaubt] kennt sie nicht.
  final bool nurGruppenueberschreibung;

  /// Whether the rule applies only to the one caller that reads course badges
  /// ([CourseBadge]). [MoodleZugang.erlaubt] and [MoodleZugang.erlaubtZumLesen]
  /// do not know it, so it never reaches a plugin.
  final bool nurKursbadge;

  /// Ob die Regel eine Seite oder Datei nur liest: ein GET, das Inhalt oder
  /// Einstellungen zeigt, ohne in Moodle etwas zu ändern, und nicht nur als
  /// Schritt eines Schreibvorgangs da ist (Formular für Neues, Rückfrage vor dem
  /// Löschen, Aktion mit sesskey). Nur solche Regeln gelten für Plugins
  /// ([MoodleZugang.erlaubtZumLesen]): Ein Plugin schreibt nur über die
  /// eingebauten Werkzeuge, mit Freigabe, Namensprüfung, Stand-Prüfung und
  /// Rücklesen (E36). Für die eingebauten Werkzeuge ändert die Angabe nichts.
  /// Im Zweifel bleibt sie false: Ein GET mit Nebenwirkung (eine Sperre, ein
  /// angelegter Datensatz) ist kein Lesen.
  final bool lesend;
  final bool Function(Map<String, String> q)? parameter;
  final bool Function(Felder f)? formular;

  /// Prüft die hochgeladene Datei. Eine Regel mit diesem Prüfer passt nur auf
  /// Anfragen mit Datei.
  final bool Function(Anhang a)? anhang;

  /// Prüft einen JSON-Rumpf (Moodle-AJAX-Dienste), mit den Parametern der Adresse.
  final bool Function(Map<String, String> q, String rumpf)? inhalt;
}

String? wertIn(Felder f, String name) {
  for (final e in f) {
    if (e.key == name) return e.value;
  }
  return null;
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

/// Der Moodle-Pfad des Theme-Stylesheets einer Seite
/// (`/theme/styles.php/<theme>/<revision>/all`), ohne Rechner und ohne
/// Basispfad. Die Adresse im `href` geht roh an [Instanzadresse.relativImInhalt]:
/// Nur ein Stylesheet dieser Instanz zählt. Die Revision ändert sich, wenn die
/// Administration die Caches leert; die App liest sie bei jeder Anmeldung neu.
/// Nur ein Pfad, der [themeStylesheetPattern] erfüllt (ohne die Query), zählt.
String? themeStylesheetIn(dom.Document doc, Instanzadresse instanz) {
  final muster = RegExp(themeStylesheetPattern);
  for (final l in doc.querySelectorAll('link[rel="stylesheet"]')) {
    final pfad = instanz.relativImInhalt(l.attributes['href'] ?? '');
    if (pfad != null && muster.hasMatch(pfad.split('?').first)) return pfad;
  }
  return null;
}

/// Die Namen der angemeldeten Person aus der Anmeldezeile einer Seite: der
/// Text jedes Links auf `/user/profile.php` im Element mit der Klasse
/// `logininfo` („Sie sind angemeldet als …“; bei „Anmelden als“ beide
/// Namen). Die Zeile setzt `core_renderer::login_info` in jede Seite mit
/// Standardlayout; im Theme Boost steht sie im Fuß. Der Text der Anmeldezeile
/// selbst hängt an der Sprache, der Link nicht; deshalb nur er. Ohne
/// Anmeldezeile leer. Gemessen ist der Aufbau nicht an einer Instanz: Findet
/// sich der Name nicht, bleibt die Liste leer, und für ein Plugin gilt dann nur,
/// dass es von einer Seite nur den Hauptbereich bekommt (E36).
List<String> lehrkraftNamenIn(String html) {
  if (!html.contains('logininfo')) return const [];
  final namen = <String>[];
  for (final m in RegExp(r'''<div\b[^>]*\bclass\s*=\s*["'][^"']*\blogininfo\b[^"']*["'][^>]*>''', caseSensitive: false)
      .allMatches(html)) {
    final ende = html.indexOf(RegExp('</div', caseSensitive: false), m.end);
    if (ende < 0) continue;
    for (final a in html_parser.parseFragment(html.substring(m.end, ende)).querySelectorAll('a[href]')) {
      final u = Uri.tryParse(a.attributes['href'] ?? '');
      if (u == null || !u.path.endsWith('/user/profile.php')) continue;
      final n = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (n.isNotEmpty && !namen.contains(n)) namen.add(n);
    }
  }
  return namen;
}

/// Wer eine Anfrage an Moodle stellt. Vom Aufrufer hängen ab, gegen welche
/// Listen die Adresse geprüft wird und in welcher Form das Protokoll die
/// Anfrage nennt; alles Übrige -- der Rechner der Instanz, die Sitzung, das
/// Senden -- ist für jeden Aufrufer dasselbe und bleibt in [MoodleZugang].
///
/// Jede Anfrage fragt ihren Aufrufer an denselben Stellen, auch ein Download:
/// die Prüfung vor dem Senden (`_pruefePositivliste`), die Zeile danach
/// (`_protokolliere`). Aufrufer sind die eingebauten Werkzeuge der App, für
/// die Sperrliste und Positivliste wie in E3 gelten, ein Plugin, das über die
/// Adresse der App liest oder schreibt (plugin/moodle_lesen.dart,
/// plugin/moodle_schreiben.dart), und die App selbst, wenn sie für die
/// Datenschutzsperre die Namen der Teilnehmenden eines Kurses liest
/// ([MoodleZugang.teilnehmendenseiteLesen]). Im Protokoll eines Plugins und
/// der Datenschutzprüfung steht nie ein Wert (A4). Die Anmeldung stellt immer die
/// App selbst, nie ein Plugin.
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

/// Die eingebauten Werkzeuge der App: Sperrliste (sperrliste.dart) und
/// Positivliste dieses Zugangs; im Protokoll stehen Methode, Pfad und Query
/// (ohne sesskey), bei gesperrten Anfragen nur die Namen der Parameter.
class _EingebauteWerkzeuge extends Aufrufer {
  _EingebauteWerkzeuge(this._zugang);

  final MoodleZugang _zugang;

  @override
  String? gesperrtDurch(Uri uri) => sperrregel(uri);

  @override
  bool erlaubt(
    String methode,
    Uri uri,
    Felder? formular,
    String? rumpf,
    Anhang? anhang,
  ) => _zugang.erlaubt(methode, uri, formular, rumpf, anhang);

  // Parameterwerte gehören nicht ins Protokoll: studentid=45 wäre genau das
  // Datum, um das es geht.
  @override
  String sperrzeile(String methode, Uri uri, String regel) =>
      'Datenschutz-Sperre: $methode ${adresseOhneWerte(uri)} (Regel $regel)';

  // Zur Fehlersuche die NAMEN der Parameter und Felder, nie ihre Werte.
  @override
  String ablehnzeile(String methode, Uri uri, Felder? formular) =>
      'Gesperrt: $methode ${adresseOhneWerte(uri)}'
      '${formular == null ? '' : ' (Felder: ${formular.map((e) => e.key).toSet().join(', ')})'}'
      '${formular == null || !const {'/backup/restore.php', '/group/assign.php'}.contains(uri.path) ? '' : ' (Wertformen: ${formular.map((e) => '${e.key}=${MoodleZugang._wertform(e.value)}').join(', ')})'}';

  @override
  String anfragezeile(String methode, Uri uri, Anhang? anhang) =>
      '$methode ${uri.path}${MoodleZugang.querySicher(uri)}'
      '${anhang != null ? " (${anhang.dateiname})" : ""}';
}

/// `voraussetzungen_setzen`: dieselben Listen und Protokollzeilen wie
/// [_EingebauteWerkzeuge], dazu die Regel für das Speichern der Voraussetzungen
/// an jeder Aktivität. Privat, damit niemand sonst ihn benutzt.
class _Voraussetzungen extends _EingebauteWerkzeuge {
  _Voraussetzungen(super.zugang);

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      super.erlaubt(methode, uri, formular, rumpf, anhang) ||
      rumpf == null && anhang == null && _zugang.erlaubtFuerVoraussetzungen(methode, uri, formular);
}

/// Eine Gruppenüberschreibung eines Tests, die die App selbst in der
/// Gruppenliste gefunden hat (#567). Nur dafür lässt der Zugang das Formular
/// mit `id=` und das Löschen durch: An der Adresse ist nicht zu erkennen, ob
/// eine Nummer zu einer Gruppe oder zu einer Person gehört, und die Seite zu
/// einer Person nennt ihren Namen. Der Konstruktor ist privat, damit keine
/// Nummer von außen (etwa von der KI) eine solche Überschreibung werden kann.
class Gruppenueberschreibung {
  Gruppenueberschreibung._(this.cmid, GruppenListenZeile z)
      : id = z.id,
        gruppe = z.gruppe,
        gruppenName = z.name,
        werte = z.werte;

  final int cmid;
  final int id;
  final int gruppe;
  final String gruppenName;

  /// Die überschriebenen Einstellungen, wie die Liste sie zeigt.
  final List<(String, String)> werte;
}

/// Die eingebauten Werkzeuge für genau eine [Gruppenueberschreibung]: die
/// Überschreibungsregel der Sperrliste lässt ihr Formular und das Löschen
/// durch, die Positivliste hat dafür eigene Regeln
/// ([Erlaubt.nurGruppenueberschreibung]).
class _EineGruppenueberschreibung extends _EingebauteWerkzeuge {
  _EineGruppenueberschreibung(super.zugang, this.id);

  final int id;

  @override
  String? gesperrtDurch(Uri uri) => sperrregelFuerGruppenueberschreibung(uri, id);

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      rumpf == null && anhang == null && _zugang.erlaubtFuerGruppenueberschreibung(methode, uri, formular, id);
}

/// A badge of a course that the app found itself in the badge overview of that
/// course (#584, ADR 0048). The pages of a badge name only its number, and a
/// number does not say whether the badge belongs to this course or to the site.
/// The constructor is private, so no number from outside (for instance from the
/// AI) can become a course badge.
final class CourseBadge {
  CourseBadge._(this.course, BadgeRow row)
      : id = row.id,
        name = row.name,
        status = row.status,
        inactive = row.inactive,
        criteria = row.criteria,
        awarded = row.awarded;

  final int course;
  final int id;
  final String name;

  /// Moodle's status text, in the language of the account.
  final String status;

  /// Whether Moodle greys out the row: not available to learners.
  final bool inactive;

  /// The short criteria summary of the overview; empty without criteria.
  final String criteria;

  /// Whether the badge has been issued at least once; null if the overview does
  /// not say. The number itself is not kept.
  final bool? awarded;

  /// Moodle cannot switch an archived badge any more (its switching service
  /// would not check that).
  bool get archived => status.toLowerCase().contains('archiv');

  /// Whether Moodle shows the badge as switched on.
  bool get active => !archived && !inactive;

  /// Whether Moodle marks the badge as locked (it has been issued).
  bool get locked => RegExp('gesperrt|locked', caseSensitive: false).hasMatch(status);

  /// Only such a badge may be deleted (#590): Moodle's deletion takes the
  /// awards of an issued badge away from the learners. An unreadable award state
  /// counts as issued.
  bool get deletable => inactive && !archived && !locked && awarded == false;
}

/// The pages of course badges: the overview, for [badge] the pages of that
/// badge and the two services that switch it, and, for [newBadgeCourse], the
/// form for a new badge of that course. Neither the general blocklist exception nor the general allowlist applies.
class _CourseBadgeCaller extends _EingebauteWerkzeuge {
  _CourseBadgeCaller(super.zugang,
      {this.badge,
      this.course,
      this.otherBadges = const {},
      this.newBadgeCourse,
      this.related = const {},
      this.removal});

  final int? badge;
  final int? newBadgeCourse;

  /// The course of [badge] and the badges of that course a criterion may name
  /// (#587); only for saving a criterion.
  final int? course;
  final Set<int> otherBadges;

  /// Other badges of the course of [badge] whose relation this caller may add
  /// or remove (#588).
  final Set<int> related;

  /// Archiving or deleting [badge] (#590); only set by the method for it.
  final BadgeRemoval? removal;

  @override
  String? gesperrtDurch(Uri uri) => sperrregelFuerKursbadge(uri,
      badge: badge, newBadgeCourse: newBadgeCourse, related: related, removal: removal);

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      anhang == null &&
      _zugang.erlaubtFuerKursbadge(methode, uri,
          badge: badge,
          course: course,
          otherBadges: otherBadges,
          newBadgeCourse: newBadgeCourse,
          related: related,
          removal: removal,
          formular: formular,
          rumpf: rumpf);
}

/// Die App selbst, wenn sie für die Datenschutzprüfung die Namen der Teilnehmenden
/// eines Kurses liest (E36, [MoodleZugang.teilnehmendenseiteLesen]). Nur
/// dieser Aufrufer kommt an der Sperrliste vorbei zur Teilnehmendenseite, und
/// nur in der einen Form, die [sperrregelFuerNamenssperre] durchlässt; die
/// Positivliste hat dafür eine eigene Regel ([Erlaubt.nurNamenssperre]), die
/// für keinen anderen Aufrufer gilt. Privat, damit niemand sonst ihn benutzt.
/// Im Protokoll nur Methode, Pfad und die Namen der Parameter.
class _Namenssperre extends Aufrufer {
  _Namenssperre(this._zugang);

  final MoodleZugang _zugang;

  static const _wer = 'Datenschutzprüfung, Namen der Teilnehmenden';

  @override
  String? gesperrtDurch(Uri uri) => sperrregelFuerNamenssperre(uri);

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      methode == 'GET' &&
      formular == null &&
      rumpf == null &&
      anhang == null &&
      _zugang.erlaubtFuerNamenssperre(uri);

  @override
  String sperrzeile(String methode, Uri uri, String regel) =>
      '$_wer: Datenschutz-Sperre: $methode ${adresseOhneWerte(uri)} (Regel $regel)';

  @override
  String ablehnzeile(String methode, Uri uri, Felder? formular) =>
      '$_wer: Gesperrt: $methode ${adresseOhneWerte(uri)}';

  @override
  String anfragezeile(String methode, Uri uri, Anhang? anhang) => '$_wer: $methode ${adresseOhneWerte(uri)}';
}

class MoodleZugang {
  MoodleZugang(this.protokoll, {String? schreibvorgaengeOrdner})
      : schreibvorgaengeOrdner = schreibvorgaengeOrdner ?? p.join(einstellungenOrdner, 'schreibvorgaenge');

  /// Dauerhafte Prüfsummen offener Schreibvorgänge, außerhalb des Arbeitsordners.
  final String schreibvorgaengeOrdner;

  /// Zeitgrenzen: Aufbau der Verbindung, und bis die Antwort vollständig da
  /// ist. Ohne sie kann eine hängende Anfrage ein Werkzeug beliebig lange
  /// blockieren.
  ///
  /// Moodle sperrt die Sitzung, solange eine Anfrage läuft; jede weitere
  /// Anfrage derselben Sitzung wartet dahinter (gemessen in den
  /// Browser-Skills: 50 ms wurden zu über 45 s, weil ein nicht abgewarteter
  /// Aufruf die Sperre hielt). Deshalb wird hier jede Anfrage abgewartet --
  /// nie eine abschicken und liegen lassen.
  static const Duration verbindungsgrenze = Duration(seconds: 20);
  static const Duration antwortgrenze = Duration(minutes: 2);

  /// Ab dieser Dauer nennt das Protokoll bei einer Anfrage Dauer und Größe
  /// der Antwort; schnellere Anfragen bleiben unverändert.
  static const Duration langsamAbStandard = Duration(seconds: 5);

  // Nur der Testbau ändert die Fristen ([fuerTest]); sonst gelten die
  // Standardwerte.
  Duration _antwortgrenze = antwortgrenze;
  Duration _langsamAb = langsamAbStandard;

  /// Stellt die [_antwortgrenze] jeder Anfrage (antwortgrenze.dart); die
  /// Vorgabe ist die Uhr des Rechners. Nur der Testbau setzt einen eigenen
  /// ([fuerTest]), der die Grenze ablaufen lässt, wenn der Test es sagt.
  Timer Function(Duration dauer, void Function() ausloesen) _antwortTimer = Timer.new;

  final Protokoll protokoll;

  static bool _zahl(String? s) => istZahl(s);

  /// Eine Nummer ab 1: `update=0` bei einem Bearbeitungsformular wäre kein Bearbeiten
  /// einer bestehenden Aktivität, und Anlegen ist für diese Typen nicht erlaubt.
  static bool _nummer(String? s) => _zahl(s) && (int.tryParse(s!) ?? 0) > 0;

  /// Nur die Form eines Werts für die Fehlersuche (nie der Wert): Zahl, Hex32, Text
  /// aus Buchstaben und Unterstrichen, sonst gemischt, jeweils mit Länge.
  static String _wertform(String v) {
    final art = v.isEmpty
        ? 'leer'
        : RegExp(r'^\d+$').hasMatch(v)
        ? 'Zahl'
        : RegExp(r'^[0-9a-f]{32}$').hasMatch(v)
        ? 'Hex32'
        : RegExp(r'^[A-Za-z_]+$').hasMatch(v)
        ? 'Text'
        : 'gemischt';
    return '$art(${v.length})';
  }
  static bool _gesetzt(String? s) => s != null && s.isNotEmpty;

  /// Das Formular trägt die Marke seiner Klasse (`_qf__<klasse>`). Die Klassen
  /// wandern zwischen Moodle-Versionen den Namensraum (question_export_form
  /// wurde qbank_exportquestions\form\export_form), deshalb ein Muster.
  static bool _marke(Felder f, RegExp muster) =>
      f.any((e) => muster.hasMatch(e.key));

  /// Dienste, die etwas ändern -- fürs Protokoll.
  static const Set<String> schreibendeDienste = {
    'mod_forum_add_discussion_post',
    'core_courseformat_update_course',
    'mod_quiz_add_random_questions',
    'core_question_move_questions',
    'qbank_managecategories_move_category',
    'core_form_dynamic_form', //
    'mod_board_delete_column',
    'mod_board_move_column',
    'mod_board_lock_column',
    'mod_board_delete_note',
    'mod_kanban_add_column',
    'mod_kanban_delete_column',
    'mod_kanban_move_column',
    'mod_kanban_add_card',
    'mod_kanban_delete_card', 'mod_kanban_move_card',
    'mod_questionnaire_question_reorder',
    ..._badgeServices,
  };

  /// Switching course badges on and off (#589). Not in [dienste]: only the
  /// caller for course badges may call them, for one badge it found itself.
  static const _badgeServices = {'core_badges_enable_badges', 'core_badges_disable_badges'};

  /// Das Formular einer Gruppenüberschreibung (#567). Die Angaben, um wen und
  /// was es geht (`cmid`, `id`, `action`), stehen nur in der Adresse, nie im
  /// Formular, und ein `userid` gibt es nie.
  static bool _gruppenueberschreibungsFormular(Felder f) =>
      wertIn(f, '_qf__mod_quiz_form_edit_override_form') == '1' &&
      _gesetzt(wertIn(f, 'sesskey')) &&
      !f.any((e) => const {'userid', 'cmid', 'id', 'action', 'reset', 'resetbutton'}.contains(e.key)) &&
      (wertIn(f, 'groupid') == null || _nummer(wertIn(f, 'groupid')));

  /// Das versteckte Feld `id` eines Moodle-Formulars: leer oder 0 heißt, das
  /// Objekt wird neu angelegt; jede andere Nummer ändert ein bestehendes.
  static bool _neuesObjekt(String? id) => id != null && (id.isEmpty || id == '0');

  /// Die Typen der Befragungsfragen, deren Formular gemessen ist (befragung.dart).
  static const _befragungsTypen = {'1', '2', '3', '4', '5', '6', '8', '9', '10', '100'};

  static bool _befragungLesend(Map<String, String> q) {
    if (!_zahl(q['id'])) return false;
    return switch (q['action']) {
      null => q.length == 1 ||
          // Ziel der Umleitung nach dem Speichern.
          _nurSchluessel(q, {'id', 'lasttypeid', 'lastrequired'}),
      'question' => q.length == 3 && (_zahl(q['qid']) || _befragungsTypen.contains(q['typeid'])),
      'confirmdelquestion' => q.length == 3 && _zahl(q['qid']),
      _ => false,
    };
  }

  static final _befragungsFeld = RegExp(r'^(sesskey|id|qid|sid|typeid|action|_qf__mod_questionnaire_edit_question_form|'
      r'mform_isexpanded_id_\w+|name|required|length|precise|content\[(text|format|itemid)\]|allchoices|'
      r'allnameddegrees|num_choices|extradata|numdependencies_(and|or)|depend(questions|logic)_(and|or)\[\d+\]|'
      r'submitbutton)$');

  /// Nie makecopy, delq, togglerequired oder ein anderer Schalter, den
  /// questions.php auch aus dem Formular liest.
  static bool _befragungFrage(Felder f) =>
      wertIn(f, '_qf__mod_questionnaire_edit_question_form') == '1' &&
      wertIn(f, 'action') == 'question' &&
      _zahl(wertIn(f, 'id')) &&
      _befragungsTypen.contains(wertIn(f, 'typeid')) &&
      f.every((e) => _befragungsFeld.hasMatch(e.key));

  static bool _nurSchluessel(Map<String, String> q, Set<String> erlaubt) =>
      q.keys.every(erlaubt.contains);

  /// Fragennummern, durch Komma getrennt, wie delete.php sie nimmt.
  static bool _fragenListe(String? s) =>
      s != null && RegExp(r'^\d+(,\d+)*$').hasMatch(s);

  /// Die Rückfrage von delete.php: die Auswahl als `q<id>=1`, `deleteselected=1`.
  /// Dazu returnurl, genau die Fragenübersicht der Sammlung: Ohne sie bricht
  /// die Rückfrage in Moodle 5.1 mit einem PHP-Fehler ab (gemessen
  /// 30.09.2026, „out_as_local_url() on int"). Aufgerufen wird sie nie -- sie
  /// ist nur das Ziel der Umleitung nach dem Löschen, und der folgt die App
  /// nicht.
  static bool _loeschRueckfrage(Map<String, String> q) {
    final auswahl = RegExp(r'^q\d+$');
    return q.keys.every(
          (k) =>
              const {
                'cmid',
                'deleteselected',
                'deleteall',
                'returnurl',
              }.contains(k) ||
              auswahl.hasMatch(k),
        ) &&
        _zahl(q['cmid']) &&
        q['returnurl'] == '/question/edit.php?cmid=${q['cmid']}' &&
        q['deleteselected'] == '1' &&
        const {'0', '1'}.contains(q['deleteall'] ?? '1') &&
        q.keys.any(auswahl.hasMatch) &&
        q.entries
            .where((e) => auswahl.hasMatch(e.key))
            .every((e) => e.value == '1');
  }

  /// Die Bestätigung von delete.php: nur diese Felder, confirm ist der
  /// md5-Wert der Auswahl, den Moodle selbst in die Rückfrage schreibt.
  static bool _loeschBestaetigung(Map<String, String> w) =>
      w.keys.every(
        const {
          'cmid',
          'courseid',
          'deleteselected',
          'deleteall',
          'confirm',
          'sesskey',
          'returnurl',
        }.contains,
      ) &&
      _fragenListe(w['deleteselected']) &&
      RegExp(r'^[0-9a-f]{32}$').hasMatch(w['confirm'] ?? '') &&
      _gesetzt(w['sesskey']) &&
      (w['cmid'] == null || _zahl(w['cmid'])) &&
      (w['courseid'] == null || _zahl(w['courseid'])) &&
      const {'0', '1'}.contains(w['deleteall'] ?? '1');

  /// Aktivitätstypen, deren Formular die App kennt: anlegen und ändern.
  /// Ein Typ kommt erst hinein, wenn sein Formular im Testkurs gemessen ist.
  /// Die Übersicht „Unterstützte Aktivitäten und Fragetypen" in README.md
  /// (Teil 2) im selben Zug nachziehen.
  static const Set<String> schreibbareModule = {
    'page',
    'label',
    'assign',
    'folder',
    'subsection',
    'book',
    'quiz',
    'qbank', //
    'checklist', 'wiki', 'board', 'kanban', 'url', 'resource', 'subcourse', 'questionnaire',
  };

  /// Nur bestehende Formulare: kein Anlegen und keine Dateiverwaltung.
  /// Werte und Auswahloptionen werden aus dem jeweiligen Formular ermittelt.
  /// Bei `choicegroup` ist `generallimitation` bewusst ausgeschlossen: Moodle
  /// speichert das Feld nicht; im Browser füllt es nur per Schaltfläche die
  /// versteckten `group_<id>_limit`-Felder. Die setzt `gruppenlimits`
  /// (formular.dart), nur für die ausgewählten Gruppen; die Auswahl selbst
  /// setzt `gruppenauswahl` aus Gruppen, die es im Kurs schon gibt.
  static const Map<String, Set<String>> optionsModule = {
    'choicegroup': {'name', 'showdescription', 'multipleenrollmentspossible',
      'maxenrollments', 'showresults', 'publish', 'allowupdate', 'showunanswered',
      'onlyactive', 'limitanswers', 'sortgroupsby',
      'defaultgroupdescriptionstate', 'timerestrict', 'timeopen', 'timeclose',
      'groupmode', 'groupingid', 'gruppenauswahl', 'gruppenlimits',
      'availabilityconditionsjson'},
    'lightboxgallery': {'name', 'showdescription', 'perpage', 'captionfull',
      'captionpos', 'sortby', 'autoresizegroup', 'resize', 'comments', 'ispublic', 'extinfo',
      'availabilityconditionsjson'},
  };

  /// Aktivitätstypen, bei denen `aendern` ausschließlich Gruppenmodus,
  /// Gruppierung und Voraussetzungen ändert -- keine Texte, Dateien oder
  /// anderen Einstellungen, kein Anlegen. Ein Typ kommt erst hinein, wenn sein Formular so im
  /// Testkurs gemessen ist (E33). Die Positivliste und die Prüfungen in
  /// formular_schreiben.dart richten sich nach dieser einen Stelle.
  static const Set<String> nurGruppenModule = {'collabora'};

  /// Die Gruppenfelder eines Aktivitätsformulars.
  static const List<String> gruppenFelder = ['groupmode', 'groupingid'];

  /// Die Einstellungen, die bei [nurGruppenModule] geändert werden dürfen.
  static const List<String> nurGruppenAenderbar = [
    ...gruppenFelder,
    'availabilityconditionsjson',
  ];

  /// Module, die das allgemeine Werkzeug anlegen kann. Lernlandkarten
  /// verwenden ihr eigenes, separat geprüftes Änderungswerkzeug.
  static const Set<String> anlegbareModule = {
    ...schreibbareModule,
    'learningmap',
  };

  /// Aktionen der Kursstruktur (core_courseformat_update_course), die die
  /// Werkzeuge benutzen. Andere sind nicht gemessen. `cm_stealth` ist die Aktion,
  /// mit der Moodle eine Aktivität „verfügbar, aber nicht auf der Kursseite" macht
  /// (visible 1, visibleoncoursepage 0); nur `sichtbarkeit_setzen` braucht sie, um den
  /// Zustand zu erhalten (kurs_aendern.dart). UNGEMESSEN: der Name der Aktion und ob die
  /// Instanz ihn erlaubt (die Verwaltung kann „verfügbar ohne Link" ausschalten).
  /// `cm_moveright` und `cm_moveleft` rücken eine Aktivität je Aufruf um eine Stufe ein
  /// oder aus (verschieben, aktivitaet_anlegen), gemessen; die Obergrenze bestimmt die Instanz.
  static const Set<String> kursAktionen = {
    'section_add',
    'section_hide',
    'section_show',
    'section_move_after',
    'section_delete', //
    'section_duplicate',
    'cm_hide',
    'cm_show',
    'cm_stealth',
    'cm_move',
    'cm_moveright',
    'cm_moveleft',
    'cm_delete',
    'cm_duplicate',
  };

  /// Die eigene Nutzer-ID, mitgelesen aus M.cfg. Dienste, die eine userid
  /// nehmen, dürfen nur mit dieser aufgerufen werden.
  int? _eigeneId;
  int? get eigeneId => _eigeneId;

  /// Die Aktivitäten, die die App seit der Anmeldung verborgen angelegt hat
  /// (aktivitaet_anlegen). Solange eine davon verborgen ist, gehört sie noch
  /// der Arbeitssitzung: Sie zu füllen fragt erst bei „alle", wie das Anlegen
  /// selbst ([fuellenAb] in kurs.dart). Nur im Speicher -- ein Neustart oder
  /// eine neue Anmeldung vergisst sie, dann fragt die App wieder ab „mittel".
  /// Kopien kommen nicht hinein: Bei ihnen ist der Zeilenvergleich zum
  /// Original der Sinn der Freigabe.
  final Set<int> selbstAngelegt = {};

  /// Die Aktivitäten, die `sichtbarkeit_setzen` verborgen hat, während sie „verfügbar
  /// ohne Link" waren. Verbergen hebt den Zustand in Moodle auf, und auch das
  /// Sichtbarmachen bringt ihn nicht zurück; beim nächsten Sichtbarmachen stellt die App ihn
  /// deshalb wieder her. Nur im Speicher und je Sitzung, wie [selbstAngelegt]: Ein
  /// Neustart oder eine neue Anmeldung vergisst ihn, dann macht die App sichtbar, ohne den
  /// Zustand zu kennen, und sagt das.
  final Set<int> ohneLinkVorherVerborgen = {};

  /// Je Buchkapitel, das `buchkapitel_sichtbarkeit_setzen` verborgen hat, die
  /// Unterkapitel, die davor schon einzeln verborgen waren. Moodle kennt das
  /// danach nicht mehr; beim nächsten Zeigen verbirgt die App sie wieder. Nur
  /// im Speicher und je Sitzung, wie [ohneLinkVorherVerborgen].
  final Map<int, Set<int>> unterkapitelVorherVerborgen = {};

  /// Die Kontextnummern, deren Filter `filter_setzen` schreiben darf: nur die
  /// eines Kurses oder einer Aktivität, die kursfilter.dart selbst aus Moodle
  /// ermittelt hat (M.cfg.contextid). Kursbereich, Website und der Kontext einer
  /// Fragensammlung kommen nie hinein. Nur im Speicher und je Sitzung.
  final Set<String> filterKontexte = {};

  /// Context numbers of courses whose letter steps `notenstufen_lesen` and
  /// `notenstufen_setzen` may read and save: only those letter_steps.dart took
  /// from Moodle itself (M.cfg.contextid of a section). Website and course
  /// category never get in. In memory only, per session.
  final Set<String> letterContexts = {};

  /// Completion progress blocks course_blocks.dart found on the course page.
  /// Only their settings form and their removal are open. In memory only, per
  /// session.
  final Set<({int course, int block})> courseBlocks = {};

  bool _foundBlock(Map<String, String> q, String key) =>
      courseBlocks.contains((course: int.tryParse(q['id'] ?? ''), block: int.tryParse(q[key] ?? '')));

  static final _blockFormField = RegExp(
    r'^(blockid|blockname|blockregion|pagehash|sesskey|_qf__block_completion_progress_edit_form|'
    r'mform_(isexpanded|showmore)_id_\w+|_qf__force_multiselect_submission|'
    r'config_(orderby|longbars|progressBarIcons|showpercentage|progressTitle|activitiesincluded|group)|'
    r'config_selectactivities(\[\])?|bui_(pagetypepattern|subpagepattern|contexts|defaultregion|defaultweight|visible|region|weight)|'
    r'submitbutton)$',
  );

  static const _restzeitDienst = 'core_session_time_remaining';

  static const _ownPostsService = 'mod_forum_get_discussion_posts_by_userid';

  /// The only fields of a post that leave [_dienst].
  static const _postFields = ['id', 'discussionid', 'parentid', 'subject', 'message', 'messageformat'];

  static Map<String, Object?> _postOnly(Map<Object?, Object?> post) =>
      {for (final key in _postFields) key: post[key]};

  /// Moodle-AJAX-Dienste, die aufgerufen werden dürfen, mit einer Prüfung
  /// ihrer Argumente. Keiner liefert Daten anderer Personen.
  Map<String, bool Function(Map a)> get dienste => {
    // The own posts of one forum, to read back a new topic (A3). The answer
    // also carries parent posts and names; [_dienst] drops them.
    _ownPostsService: (a) =>
        a.length == 2 &&
        _eigeneId != null &&
        a['userid'] == _eigeneId &&
        a['cmid'] is int &&
        (a['cmid'] as int) > 0,
    // Reply only to an explicitly supplied parent. No subscriptions, private
    // replies, attachments or immediate mail; no other forum reading service.
    'mod_forum_add_discussion_post': (a) =>
        a.length == 5 &&
        a['postid'] is int && (a['postid'] as int) > 0 &&
        a['subject'] is String && a['message'] is String &&
        a['messageformat'] == 1 && a['options'] is List && (a['options'] as List).isEmpty,
    // Moodles eigene Sitzungsdienste (E41): Restzeit und Verlängern der
    // eigenen Sitzung; Moodles Seiten senden sie mit leeren Argumenten.
    _restzeitDienst: (a) => a.isEmpty,
    'core_session_touch': (a) => a.isEmpty,
    // Which blocks the account may add to a course page: names of block kinds.
    'core_block_fetch_addable_blocks': (a) =>
        a.length == 5 &&
        a['pagecontextid'] is int &&
        RegExp(r'^course-view-[a-z0-9_]+$').hasMatch('${a['pagetype']}') &&
        a['pagelayout'] == 'course' &&
        a['subpage'] == '' &&
        a['pagehash'] == '',
    // Kursstruktur: Abschnitte und Aktivitäten mit Name, Typ, Sichtbarkeit.
    'core_courseformat_get_state': (a) => _nur(a, {'courseid'}),
    // Kursstruktur ändern, nur mit den gemessenen Aktionen.
    'core_courseformat_update_course': (a) =>
        _nur(a, {
          'action',
          'courseid',
          'ids',
          'targetsectionid',
          'targetcmid',
        }) &&
        kursAktionen.contains(a['action']) &&
        a['ids'] is List,
    // Die eigenen Kurse (wie im Block „Meine Kurse") -- Name und Nummer.
    'core_course_get_enrolled_courses_by_timeline_classification': (a) =>
        _nur(a, {'classification', 'limit', 'offset', 'sort'}),
    // The activity chooser of a course: which activities the account may add
    // there, for the instance offer (E47). No data about people.
    'core_course_get_course_content_items': (a) => _nur(a, {'courseid'}) && a['courseid'] is int,
    // Die eigenen zuletzt besuchten Kurse, nur mit der eigenen userid.
    'core_course_get_recent_courses': (a) =>
        _nur(a, {'userid', 'limit', 'offset', 'sort'}) &&
        _eigeneId != null &&
        a['userid'] == _eigeneId,
    // Zufallsfragen in einen Test.
    'mod_quiz_add_random_questions': (a) =>
        _nur(a, {'cmid', 'addonpage', 'randomcount', 'filtercondition'}),
    // Fragen verschieben (fragen_verschieben, einziger Aufrufer): genau eine
    // Frage je Aufruf (bei mehreren Versionen desselben Eintrags hängt Moodle
    // der Sachnummer einen Suffix an) und die lokale Platzhalteradresse, die
    // Moodle 5.1 verlangt und die nie abgerufen wird.
    'core_question_move_questions': (a) =>
        _nur(a, {'newcontextid', 'newcategoryid', 'questionids', 'returnurl'}) &&
        a['newcontextid'] is int &&
        a['newcategoryid'] is int &&
        a['questionids'] is String &&
        _zahl(a['questionids'] as String) &&
        a['returnurl'] is String &&
        RegExp(r'^/question/edit\.php\?cmid=\d+$').hasMatch(a['returnurl'] as String),
    // Fragenkategorie verschieben (kategorie_aendern, einziger Aufrufer), mit
    // ihren Unterkategorien und Fragen, auch in eine andere Fragensammlung:
    // genau diese vier Schlüssel, Nummern als Zahlen, der Vorgänger ohne Wert
    // oder Zahl (ganz oben). Moodle schützt weder vor Zyklen noch vor gleichen
    // Namen; das prüft die App vorher.
    'qbank_managecategories_move_category': (a) =>
        _nur(a, {'pagecontextid', 'categoryid', 'targetparentid', 'precedingsiblingid'}) &&
        a['pagecontextid'] is int &&
        a['categoryid'] is int &&
        a['targetparentid'] is int &&
        a.containsKey('precedingsiblingid') &&
        (a['precedingsiblingid'] == null || a['precedingsiblingid'] is int),
    // Board: lesen (Notizen anderer gibt die App nicht heraus), Spalten
    // löschen, verschieben, sperren, eigene Notizen löschen.
    'mod_board_get_board': (a) =>
        _nur(a, {'id', 'ownerid', 'groupid'}) && a['ownerid'] == 0,
    'mod_board_delete_column': (a) => _nur(a, {'id'}),
    'mod_board_move_column': (a) => _nur(a, {'id', 'sortorder'}),
    'mod_board_lock_column': (a) => _nur(a, {'id', 'status'}),
    'mod_board_delete_note': (a) => _nur(a, {'id'}),
    // Befragung: Fragen umsortieren (#26).
    'mod_questionnaire_question_reorder': (a) =>
        _nur(a, {'cmid', 'itemorder'}) &&
        a['cmid'] is int &&
        RegExp(r'^\d+(,\d+)*$').hasMatch('${a['itemorder']}'),
    // Kanban: das gemeinsame Kursboard.
    'mod_kanban_get_kanban_content_init': (a) =>
        _nur(a, {'cmid', 'boardid', 'timestamp'}),
    for (final k in const [
      'add_column',
      'delete_column',
      'move_column',
      'add_card',
      'delete_card',
      'move_card',
    ])
      'mod_kanban_$k': (a) => _nur(a, {'cmid', 'boardid', 'data'}),
    // Dynamische Formulare, nur die gemessenen Klassen.
    'core_form_dynamic_form': (a) =>
        _nur(a, {'form', 'formdata'}) &&
        dynamischeFormulare.contains(a['form']),
    // Sicherung: Fortschritt lesen.
    // Operation „restore" ist UNGEMESSEN; ohne Schlüssel gilt die Sicherung.
    'core_backup_get_async_backup_progress': (a) =>
        _nur(a, {'backupids', 'contextid', 'operation'}) &&
        a['backupids'] is List &&
        a['contextid'] is num &&
        (a['operation'] == null ||
            a['operation'] == 'backup' ||
            a['operation'] == 'restore'),
  };

  /// Formularklassen für core_form_dynamic_form.
  static const Set<String> dynamischeFormulare = {
    r'qbank_managecategories\form\question_category_edit_form',
    r'mod_kanban\form\edit_card_form',
    r'mod_kanban\form\edit_column_form',
  };

  bool _isLetterForm(Map<String, String> q) =>
      q.length == 2 && letterContexts.contains(q['id']) && q['edit'] == '1';

  static final _letterFormField = RegExp(
    r'^(id|sesskey|_qf__edit_letter_form|mform_isexpanded_id_gradeletters|gradeentrycount|override|submitbutton|'
    r'(gradeletter|gradeboundary)\[\d+\])$',
  );

  static bool _nur(Map a, Set<String> schluessel) =>
      a.keys.every(schluessel.contains);

  bool _dienstAufruf(Map<String, String> q, String rumpf) {
    final name = q['info'];
    final pruefen = dienste[name];
    if (pruefen == null) return false;
    try {
      final l = jsonDecode(rumpf);
      if (l is! List || l.length != 1) return false;
      final a = l.single;
      return a is Map &&
          a['methodname'] == name &&
          a['args'] is Map &&
          pruefen(a['args'] as Map);
    } catch (_) {
      return false;
    }
  }

  /// The one badge a call of a switching service names, or null if the body is
  /// anything else.
  static int? _badgeServiceTarget(Map<String, String> q, String rumpf) {
    try {
      final calls = jsonDecode(rumpf);
      if (calls is! List || calls.length != 1) return null;
      final call = calls.single;
      if (call is! Map || call['methodname'] != q['info']) return null;
      final args = call['args'];
      if (args is! Map || args.length != 1) return null;
      final ids = args['badgeids'];
      if (ids is! List || ids.length != 1) return null;
      final id = ids.single;
      return id is int && id > 0 ? id : null;
    } on FormatException {
      return null;
    }
  }

  /// Die Positivliste. Nur diese Anfragen gehen je raus -- auch als
  /// Umleitungsziel. Eine neue Funktion braucht hier einen Eintrag, und das
  /// soll auffallen.
  List<Erlaubt> get positivliste => [
    Erlaubt(
      'GET', r'^/mod/forum/post\.php$', 'Neues Forumsthema: leeres Formular',
      parameter: (q) => q.length == 1 && _zahl(q['forum']),
    ),
    Erlaubt(
      'POST', r'^/mod/forum/post\.php$', 'Neues Forumsthema absenden',
      parameter: (q) => q.isEmpty,
      formular: (f) => wertIn(f, '_qf__mod_forum_post_form') == '1' &&
          _zahl(wertIn(f, 'forum')) && wertIn(f, 'reply') == '0' &&
          wertIn(f, 'edit') == '0' && wertIn(f, 'parent') == '0' &&
          wertIn(f, 'discussion') == '0' && wertIn(f, 'mailnow') == '0' &&
          !f.any((e) => const {'delete', 'prune', 'posttomygroups'}.contains(e.key)),
    ),
    // ---- Datenschutzprüfung (E36): die Namen der Teilnehmenden eines Kurses, nur
    // für die App selbst, wenn ein Plugin einen Lauf beginnt oder Gruppennamen
    // an die KI gehen (moodle/gruppen_ausgabe.dart)
    // (teilnehmende.dart). Genau diese vier Parameter: die Kursnummer, die
    // Seitengröße, mit der Moodle alle zeigt, und der Filter nach
    // Anfangsbuchstaben leer. Kein anderer Aufrufer bekommt diese Regel.
    Erlaubt(
      'GET',
      r'^/user/index\.php$',
      'Namen der Teilnehmenden eines Kurses für die Datenschutzprüfung',
      parameter: (q) =>
          q.length == 4 &&
          _zahl(q['id']) &&
          q['perpage'] == '$teilnehmendeHoechstens' &&
          q['tifirst'] == '' &&
          q['tilast'] == '',
      nurNamenssperre: true,
    ),
    // ---- Voraussetzungen (#566): an jeder Aktivität, nur für
    // voraussetzungen_setzen. Nur eine bestehende Aktivität (update, kein add)
    // mit dem Feld der Voraussetzungen; dass alle übrigen Werte die des
    // frischen Formulars sind, prüft das Werkzeug vor und nach dem Speichern.
    Erlaubt(
      'POST',
      r'^/course/modedit\.php$',
      'Voraussetzungen einer bestehenden Aktivität speichern',
      parameter: (q) => q.isEmpty,
      formular: (f) {
        final modul = wertIn(f, 'modulename') ?? '';
        return RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(modul) &&
            wertIn(f, '_qf__mod_${modul}_mod_form') != null &&
            _zahl(wertIn(f, 'course')) &&
            _nummer(wertIn(f, 'update')) &&
            const {null, '', '0'}.contains(wertIn(f, 'add')) &&
            wertIn(f, 'availabilityconditionsjson') != null;
      },
      nurVoraussetzungen: true,
    ),
    // ---- Gruppenüberschreibungen beim Test (#567). Nur der Gruppenmodus:
    // Liste und neues Formular nennen Gruppen, keine Personen (am
    // Moodle-Quelltext geprüft). Was eine Nummer braucht, gilt nur für die
    // Überschreibungen, die die Gruppenliste genannt hat.
    Erlaubt(
      'GET', r'^/mod/quiz/overrides\.php$', 'Test: Liste der Gruppenüberschreibungen',
      parameter: (q) => q.length == 2 && _nummer(q['cmid']) && q['mode'] == 'group',
    ),
    Erlaubt(
      'GET', r'^/mod/quiz/overrideedit\.php$', 'Test: Formular für eine neue Gruppenüberschreibung',
      parameter: (q) => q.length == 2 && _nummer(q['cmid']) && q['action'] == 'addgroup',
    ),
    Erlaubt(
      'POST', r'^/mod/quiz/overrideedit\.php$', 'Test: neue Gruppenüberschreibung speichern',
      parameter: (q) => q.length == 2 && _nummer(q['cmid']) && q['action'] == 'addgroup',
      formular: (f) => _gruppenueberschreibungsFormular(f) && _nummer(wertIn(f, 'groupid')),
    ),
    Erlaubt(
      'GET', r'^/mod/quiz/overrideedit\.php$', 'Test: Formular einer Gruppenüberschreibung',
      parameter: (q) => q.length == 1 && _nummer(q['id']),
      nurGruppenueberschreibung: true,
    ),
    Erlaubt(
      'POST', r'^/mod/quiz/overrideedit\.php$', 'Test: Gruppenüberschreibung speichern',
      parameter: (q) => q.length == 1 && _nummer(q['id']),
      formular: _gruppenueberschreibungsFormular,
      nurGruppenueberschreibung: true,
    ),
    Erlaubt(
      'POST', r'^/mod/quiz/overridedelete\.php$', 'Test: Gruppenüberschreibung löschen',
      parameter: (q) => q.isEmpty,
      formular: (f) =>
          f.length == 3 && _nummer(wertIn(f, 'id')) && wertIn(f, 'confirm') == '1' && _gesetzt(wertIn(f, 'sesskey')),
      nurGruppenueberschreibung: true,
    ),
    // ---- Course badges (#584, #585, ADR 0048), only for the caller for course
    // badges (moodle_zugang.dart, `CourseBadge`).
    Erlaubt(
      'GET', r'^/badges/index\.php$', 'Kursbadges: Übersicht eines Kurses',
      parameter: (q) =>
          q.keys.every(const {'type', 'id', 'page'}.contains) &&
          q['type'] == '2' &&
          _nummer(q['id']) &&
          q['id'] != '1' &&
          (q['page'] == null || _nummer(q['page'])),
      nurKursbadge: true,
    ),
    Erlaubt(
      'GET', r'^/badges/edit\.php$', 'Kursbadge: Einstellungen und Benachrichtigung lesen',
      parameter: (q) => q.length == 2 && _nummer(q['id']) && const {'badge', 'message'}.contains(q['action']),
      nurKursbadge: true,
    ),
    Erlaubt(
      'GET', r'^/badges/criteria\.php$', 'Kursbadge: Kriterien lesen',
      parameter: (q) => q.length == 1 && _nummer(q['id']),
      nurKursbadge: true,
    ),
    Erlaubt(
      'GET', r'^/badges/edit\.php$', 'Kursbadge: Formular für einen neuen Badge',
      parameter: (q) => q.length == 2 && _istKursnummer(q['courseid']) && q['action'] == 'new',
      nurKursbadge: true,
    ),
    Erlaubt(
      'POST', r'^/badges/edit\.php$', 'Kursbadge anlegen',
      parameter: (q) => q.isEmpty,
      formular: _newBadgeForm,
      nurKursbadge: true,
    ),
    Erlaubt(
      'GET', r'^/badges/criteria_settings\.php$', 'Kursbadge: ein Kriterium lesen',
      parameter: (q) => _criterionQuery(q, courseBadgeCriterionTypes),
      nurKursbadge: true,
    ),
    // One rule per type: a form is only saved to the address of its own type.
    for (final type in courseBadgeCriterionTypes)
      Erlaubt(
        'POST', r'^/badges/criteria_settings\.php$', 'Kursbadge: ein Kriterium speichern',
        parameter: (q) => _criterionQuery(q, {type}),
        formular: (f) => _criterionForm(type, f),
        nurKursbadge: true,
      ),
    Erlaubt(
      'POST', r'^/badges/edit\.php$', 'Kursbadge ändern',
      parameter: (q) => q.isEmpty,
      formular: _editBadgeForm,
      nurKursbadge: true,
    ),
    Erlaubt(
      'GET', r'^/badges/criteria_action\.php$', 'Kursbadge: ein Kriterium entfernen',
      parameter: (q) =>
          q.length == 5 &&
          _nummer(q['badgeid']) &&
          q['delete'] == '1' &&
          courseBadgeCriterionTypes.any((t) => q['type'] == '$t') &&
          q['confirm'] == '1' &&
          _gesetzt(q['sesskey']),
      nurKursbadge: true,
    ),
    Erlaubt(
      'GET', r'^/badges/criteria\.php$', 'Kursbadge: Verknüpfung der Kriterien setzen',
      parameter: (q) =>
          q.length == 3 && _nummer(q['id']) && _gesetzt(q['sesskey']) && const {'1', '2'}.contains(q['update']),
      nurKursbadge: true,
    ),
    Erlaubt(
      'GET', r'^/badges/action\.php$', 'Kursbadge kopieren',
      parameter: (q) => q.length == 3 && _nummer(q['id']) && q['copy'] == '1' && _gesetzt(q['sesskey']),
      nurKursbadge: true,
    ),
    Erlaubt(
      'POST', r'^/lib/ajax/service\.php$', 'Kursbadge ein- oder ausschalten',
      parameter: (q) =>
          q.length == 2 && _gesetzt(q['sesskey']) && _badgeServices.contains(q['info']),
      inhalt: (q, rumpf) => _badgeServiceTarget(q, rumpf) != null,
      nurKursbadge: true,
    ),
    // Archiving and deleting (#590): Moodle's overview answers a GET with
    // confirm=1 by doing it and redirecting back.
    for (final action in BadgeRemovalAction.values)
      Erlaubt(
        'GET', r'^/badges/index\.php$',
        action == BadgeRemovalAction.delete ? 'Kursbadge löschen' : 'Kursbadge archivieren',
        parameter: (q) =>
            q.length == 5 &&
            q['type'] == '2' &&
            _istKursnummer(q['id']) &&
            _nummer(q[action.name]) &&
            q['confirm'] == '1' &&
            _gesetzt(q['sesskey']),
        nurKursbadge: true,
      ),
    // ---- Extras of a course badge (#588): endorsement, alignments, related
    // badges. The number of the badge is checked by the caller.
    Erlaubt(
      'GET', r'^/badges/endorsement\.php$', 'Kursbadge: Empfehlung lesen',
      parameter: (q) => q.length == 1 && _nummer(q['id']),
      nurKursbadge: true,
    ),
    Erlaubt(
      'POST', r'^/badges/endorsement\.php$', 'Kursbadge: Empfehlung speichern',
      parameter: (q) => q.length == 1 && _nummer(q['id']),
      formular: (f) => _extraForm(f, RegExp(r'^_qf__(core_badges_form_endorsement|endorsement_form)$')),
      nurKursbadge: true,
    ),
    Erlaubt(
      'GET', r'^/badges/alignment\.php$', 'Kursbadge: Ausrichtungen lesen',
      parameter: (q) =>
          _nummer(q['id']) &&
          (q.length == 1 ||
              q.length == 2 && q['action'] == 'add' ||
              q.length == 3 && q['action'] == 'edit' && _nummer(q['alignmentid'])),
      nurKursbadge: true,
    ),
    Erlaubt(
      'POST', r'^/badges/alignment\.php$', 'Kursbadge: Ausrichtung speichern',
      parameter: (q) =>
          q.length == 3 &&
          _nummer(q['id']) &&
          (q['action'] == 'add' && q['alignmentid'] == '0' || q['action'] == 'edit' && _nummer(q['alignmentid'])),
      formular: (f) => _extraForm(f, RegExp(r'^_qf__(core_badges_form_alignment|alignment_form)$')),
      nurKursbadge: true,
    ),
    Erlaubt(
      'GET', r'^/badges/alignment_action\.php$', 'Kursbadge: Ausrichtung entfernen',
      parameter: (q) =>
          q.length == 4 && _nummer(q['id']) && _nummer(q['alignmentid']) && q['action'] == 'remove' &&
          _gesetzt(q['sesskey']),
      nurKursbadge: true,
    ),
    Erlaubt(
      'GET', r'^/badges/related\.php$', 'Kursbadge: verwandte Badges lesen',
      parameter: (q) => _nummer(q['id']) && (q.length == 1 || q.length == 2 && q['action'] == 'add'),
      nurKursbadge: true,
    ),
    Erlaubt(
      'POST', r'^/badges/related\.php$', 'Kursbadge: verwandte Badges eintragen',
      parameter: (q) => q.length == 2 && _nummer(q['id']) && q['action'] == 'add',
      formular: (f) => _extraForm(f, RegExp(r'^_qf__(core_badges_form_related|edit_relatedbadge_form)$')),
      nurKursbadge: true,
    ),
    Erlaubt(
      'GET', r'^/badges/related_action\.php$', 'Kursbadge: verwandten Badge entfernen',
      parameter: (q) =>
          q.length == 4 && _nummer(q['badgeid']) && _nummer(q['relatedid']) && q['action'] == 'remove' &&
          _gesetzt(q['sesskey']),
      nurKursbadge: true,
    ),
    // ---- Anmelden
    Erlaubt(
      'GET',
      r'^/login/index\.php$',
      'Anmeldeseite',
      parameter: (q) => _nurSchluessel(q, {'testsession'}),
    ),
    Erlaubt(
      'POST',
      r'^/login/index\.php$',
      'Anmeldeformular',
      parameter: (q) => q.isEmpty,
    ),
    // Abmelden einer SSO-Sitzung (E41): Moodle beendet die Sitzung nur mit
    // dem sesskey. Das Ziel der Umleitung (bei SSO bisweilen der Anbieter)
    // folgt die App nie.
    Erlaubt(
      'GET',
      r'^/login/logout\.php$',
      'Abmelden',
      parameter: (q) => q.length == 1 && (q['sesskey'] ?? '').isNotEmpty,
    ),
    // ---- Lesen
    Erlaubt(
      'GET',
      r'^/course/modedit\.php$',
      'Bearbeitungsformular lesen',
      parameter: (q) => q.length == 1 && _zahl(q['update']),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/course/editsection\.php$',
      'Abschnittsformular lesen',
      parameter: (q) => _nurSchluessel(q, {'id', 'sr'}) && _zahl(q['id']),
      lesend: true,
    ),
    // Nur lesen: Mit Formularwerten würde dieselbe Adresse Filter umschalten.
    Erlaubt(
      'GET',
      r'^/filter/manage\.php$',
      'Filtereinstellungen eines Kurses oder einer Aktivität (kurs_filter)',
      parameter: (q) => q.length == 1 && _zahl(q['contextid']),
      lesend: true,
    ),
    // Schreiben nur, was das Formular der Seite sendet: Kontext, sesskey, je
    // Filter ein Wert (1 an, -1 aus, 0 Standard) und der Knopf savechanges
    // (filter_setzen). Kein `filter=` (die Seite mit den Einstellungen eines
    // einzelnen Filters), kein `return`.
    Erlaubt(
      'POST',
      r'^/filter/manage\.php$',
      'Textfilter eines Kurses oder einer Aktivität setzen (filter_setzen)',
      parameter: (q) => q.isEmpty,
      formular: (f) =>
          filterKontexte.contains(wertIn(f, 'contextid')) &&
          _gesetzt(wertIn(f, 'sesskey')) &&
          wertIn(f, 'savechanges') != null &&
          f.every(
            (e) =>
                const {'contextid', 'sesskey', 'savechanges'}.contains(e.key) ||
                (RegExp(r'^[a-z][a-z0-9_]{0,60}$').hasMatch(e.key) && const {'1', '0', '-1'}.contains(e.value)),
          ),
    ),
    // Letter steps of a course (#568): only the form, only for a course the app
    // determined itself ([letterContexts]).
    Erlaubt(
      'GET',
      r'^/grade/edit/letter/index\.php$',
      'Notenstufen eines Kurses: Formular lesen',
      parameter: (q) => _isLetterForm(q),
    ),
    Erlaubt(
      'POST',
      r'^/grade/edit/letter/index\.php$',
      'Notenstufen eines Kurses speichern (notenstufen_setzen)',
      parameter: _isLetterForm,
      formular: (f) =>
          letterContexts.contains(wertIn(f, 'id')) &&
          _gesetzt(wertIn(f, 'sesskey')) &&
          wertIn(f, '_qf__edit_letter_form') == '1' &&
          f.every((e) => _letterFormField.hasMatch(e.key)),
    ),
    // Fragen und Tests: nie die Fragenübersicht (question/edit.php) -- sie
    // zeigt „Erstellt von" mit Klarnamen.
    Erlaubt(
      'GET',
      r'^/question/banks\.php$',
      'Fragensammlungen eines Kurses',
      parameter: (q) => q.length == 1 && _zahl(q['courseid']),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/question/bank/importquestions/import\.php$',
      'Kategorien, Importformular',
      parameter: (q) => q.length == 1 && _zahl(q['cmid']),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/question/bank/exportquestions/export\.php$',
      'Exportformular',
      parameter: (q) => q.length == 1 && _zahl(q['cmid']),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/question/bank/exporttoxml/exportone\.php$',
      'eine Frage als XML',
      parameter: (q) =>
          q.length == 3 &&
          _zahl(q['id']) &&
          _zahl(q['cmid']) &&
          _gesetzt(q['sesskey']),
    ),
    Erlaubt(
      'GET',
      r'^/question/bank/editquestion/question\.php$',
      'Bearbeitungsformular einer Frage',
      parameter: (q) =>
          _nurSchluessel(q, {
            'cmid',
            'id',
            'qtype',
            'category',
            'courseid',
            'returnurl',
          }) &&
          _zahl(q['cmid']),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/mod/quiz/edit\.php$',
      'Zusammenstellung eines Tests',
      parameter: (q) => q.length == 1 && _zahl(q['cmid']),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/question/type/stack/questiontestrun\.php$',
      'STACK: Fragetests und Varianten',
      parameter: (q) =>
          _nurSchluessel(q, {'questionid', 'cmid', 'seed'}) &&
          _zahl(q['questionid']),
    ),
    // Nur über eine Frage: Ohne questionid öffnet STACK den Notizblock nur
    // Administratoren (stack.dart, stackCas).
    Erlaubt(
      'GET',
      r'^/question/type/stack/adminui/caschat\.php$',
      'STACK: CAS-Notizblock',
      parameter: (q) =>
          q.length == 2 && _zahl(q['questionid']) && _zahl(q['cmid']),
      lesend: true,
    ),
    // Befragung (#26): nur die Fragenübersicht, die Formulare der gemessenen
    // Typen und die Löschbestätigung (sie zeigt, ob es Antworten gibt).
    // Nicht `lesend`: Ein Plugin bekäme die Zahl der Antworten sonst ungefiltert.
    const Erlaubt(
      'GET',
      r'^/mod/questionnaire/questions\.php$',
      'Befragung: die Fragen',
      parameter: _befragungLesend,
    ),
    Erlaubt(
      'POST',
      r'^/mod/questionnaire/questions\.php$',
      'Befragung: Frage speichern',
      parameter: (q) => q.isEmpty,
      formular: _befragungFrage,
    ),
    Erlaubt(
      'POST',
      r'^/mod/questionnaire/questions\.php$',
      'Befragung: Frage in den Löschbereich verschieben',
      parameter: (q) => q.isEmpty,
      formular: (f) =>
          f.length == 3 && _zahl(wertIn(f, 'id')) && _gesetzt(wertIn(f, 'sesskey')) && _zahl(wertIn(f, 'delq')),
    ),
    Erlaubt(
      'POST',
      r'^/mod/questionnaire/questions\.php$',
      'Befragung: Seitenumbruch anlegen',
      parameter: (q) => q.length == 1 && _zahl(q['id']),
      formular: (f) =>
          f.length == 4 &&
          _gesetzt(wertIn(f, 'sesskey')) &&
          wertIn(f, 'lastrequired') == '' &&
          wertIn(f, 'typeid') == '99' &&
          wertIn(f, 'addqbutton') == '1',
    ),
    Erlaubt(
      'GET',
      r'^/mod/checklist/edit\.php$',
      'Fortschrittsliste: die Einträge',
      parameter: (q) => q.length == 1 && _zahl(q['id']),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/mod/wiki/view\.php$',
      'Wiki: Startseite oder eine Seite',
      parameter: (q) => q.length == 1 && (_zahl(q['id']) || _zahl(q['pageid'])),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/mod/learningmap/view\.php$',
      'Lernlandkarte ansehen',
      parameter: (q) => q.length == 1 && _zahl(q['id']),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/mod/wiki/map\.php$',
      'Wiki: Seitenliste (option 5; 1 und 6 zeigen Namen)',
      parameter: (q) =>
          q.length == 2 && _zahl(q['pageid']) && q['option'] == '5',
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/mod/board/view\.php$',
      'Board: die Board-ID',
      parameter: (q) => q.length == 1 && _zahl(q['id']),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/mod/kanban/view\.php$',
      'Kanban: die Board-ID',
      parameter: (q) => q.length == 1 && _zahl(q['id']),
    ),
    Erlaubt(
      'GET',
      r'^/grade/grading/manage\.php$',
      'Bewertungsmethode einer Aufgabe (Definition, keine Bewertung)',
      parameter: (q) =>
          _nurSchluessel(q, {'contextid', 'component', 'area'}) &&
          _zahl(q['contextid']) &&
          q['component'] == 'mod_assign',
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/grade/grading/form/(rubric|guide)/edit\.php$',
      'Bewertungsschema: Definitionsformular',
      parameter: (q) => q.length == 1 && _zahl(q['areaid']),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/mod/book/tool/print/index\.php$',
      'Buch: alle Kapitel mit chapterid',
      parameter: (q) => q.length == 1 && _zahl(q['id']),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/mod/book/view\.php$',
      'Buch: Inhaltsverzeichnis und Kapitel',
      parameter: (q) =>
          _nurSchluessel(q, {'id', 'chapterid'}) &&
          _zahl(q['id']) &&
          (q['chapterid'] == null || _zahl(q['chapterid'])),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/mod/book/edit\.php$',
      'Buchkapitel: Formular',
      parameter: (q) =>
          _nurSchluessel(q, {'cmid', 'id', 'pagenum', 'subchapter'}) &&
          _zahl(q['cmid']) &&
          (_zahl(q['id']) || _zahl(q['pagenum'])),
      lesend: true,
    ),
    // Sicherung einer Aktivität (sicherung.dart). Nur die gemessenen Schritte
    // der Assistenten; Nutzerdaten bleiben aus (sicherung_regeln.dart).
    Erlaubt(
      'GET',
      r'^/backup/backup\.php$',
      'Sicherung: Einstiegsseite einer Aktivität',
      parameter: (q) =>
          _nurSchluessel(q, {'id', 'cm'}) &&
          _zahl(q['id']) &&
          (q['cm'] == null || _zahl(q['cm'])),
    ),
    Erlaubt(
      'GET',
      r'^/backup/restorefile\.php$',
      'Sicherung: Seite Wiederherstellen (Downloadlink suchen)',
      parameter: (q) =>
          _nurSchluessel(q, {'contextid'}) && _zahl(q['contextid']),
    ),
    // Dateimanager des persönlichen Sicherungsbereichs (sicherung_loeschen,
    // sicherung_loeschen.dart). Nur dieser Bereich (component=user, filearea=backup),
    // und die Rücksprungadresse ist die Seite Wiederherstellen desselben Kontexts.
    // Das Speichern schreibt den GANZEN Bereich neu; die Regel kann den Stand nicht
    // vergleichen, das tut der Aufrufer vor und nach dem Speichern. Dass `contextid` der
    // eigene Benutzerkontext ist, prüft die Regel nicht (nur eine Zahl): Der Aufrufer liest sie
    // von der eigenen Seite Wiederherstellen, und Moodles Rechteprüfung bleibt maßgeblich.
    Erlaubt(
      'GET',
      r'^/backup/backupfilesedit\.php$',
      'Sicherungsbereich: Dateimanager öffnen',
      parameter: (q) =>
          _nurSchluessel(q, {'currentcontext', 'contextid', 'filearea', 'component', 'returnurl'}) &&
          _zahl(q['currentcontext']) &&
          _zahl(q['contextid']) &&
          q['filearea'] == 'backup' &&
          q['component'] == 'user' &&
          q['returnurl'] == '/backup/restorefile.php?contextid=${q['currentcontext']}',
    ),
    Erlaubt(
      'POST',
      r'^/backup/backupfilesedit\.php$',
      'Sicherungsbereich: Dateimanager speichern',
      // Gemessen (Spike, Moodle 4.5): Das Formular sendet ohne Query (moodleform schneidet
      // sie von der Adresse ab); Kontext, Bereich und Rücksprung stehen nur in den Feldern.
      // Mit Query gelten dieselben Werte wie beim Öffnen.
      parameter: (q) =>
          q.isEmpty ||
          (_nurSchluessel(q, {'currentcontext', 'contextid', 'filearea', 'component', 'returnurl'}) &&
              _zahl(q['currentcontext']) &&
              _zahl(q['contextid']) &&
              q['filearea'] == 'backup' &&
              q['component'] == 'user'),
      formular: (f) =>
          f.every(
            (e) => const {
              'sesskey',
              '_qf__backup_files_edit_form',
              'files_filemanager',
              'contextid',
              'currentcontext',
              'filearea',
              'component',
              'returnurl',
              'submitbutton',
            }.contains(e.key),
          ) &&
          _gesetzt(wertIn(f, 'sesskey')) &&
          _zahl(wertIn(f, 'files_filemanager')) &&
          wertIn(f, 'filearea') == 'backup' &&
          wertIn(f, 'component') == 'user' &&
          _zahl(wertIn(f, 'contextid')) &&
          _zahl(wertIn(f, 'currentcontext')) &&
          wertIn(f, 'returnurl') == '/backup/restorefile.php?contextid=${wertIn(f, 'currentcontext')}',
    ),
    Erlaubt(
      'GET',
      r'^/pluginfile\.php/\d+/user/backup/(?:\d+/)?[^/?#]+\.mbz$',
      'Sicherungsdatei',
      parameter: (q) => q.length == 1 && q['forcedownload'] == '1',
    ),
    const Erlaubt(
      'GET',
      r'^/draftfile\.php/\d+/user/draft/\d+/.+',
      'Datei im Entwurfsbereich',
      lesend: true,
    ),
    // The site's logo in original resolution, for the preview in the category
    // "Druckaufbereitung" (E44). It names the purpose in the allowlist; it
    // allows nothing the general rule for files below does not allow anyway,
    // so it is `lesend` like that one. Public, without personal data.
    Erlaubt(
      'GET',
      moodleLogoPattern,
      'Moodle-Logo für die Druckaufbereitung',
      parameter: (q) => q.isEmpty,
      lesend: true,
    ),
    const Erlaubt('GET', r'^/pluginfile\.php/\d+/.+', 'Datei im Kurs', lesend: true),
    // Nur für die Versionsprüfung der Druckaufbereitung (E44): Das Stylesheet
    // trägt keine Daten von Personen. Nicht `lesend`: Ein Plugin liest es nicht.
    Erlaubt(
      'GET',
      themeStylesheetPattern,
      'Theme-Stylesheet für die Versionsprüfung der Druckaufbereitung',
      parameter: (q) => q.isEmpty,
    ),
    Erlaubt(
      'POST',
      r'^/lib/ajax/service\.php$',
      'Moodle-Dienst (nur lesend, siehe dienste)',
      parameter: (q) =>
          _nurSchluessel(q, {'sesskey', 'info', 'nosessionupdate'}) &&
          (q['sesskey'] ?? '').isNotEmpty &&
          dienste.containsKey(q['info']) &&
          // Genau die Frage nach der Restzeit, und nie ohne den Parameter.
          q['nosessionupdate'] == (q['info'] == _restzeitDienst ? 'true' : null),
      inhalt: _dienstAufruf,
    ),
    // ---- Schreiben
    Erlaubt(
      'GET',
      r'^/course/modedit\.php$',
      'Formular „Aktivität anlegen"',
      parameter: (q) =>
          _nurSchluessel(q, {
            'add',
            'type',
            'course',
            'section',
            'return',
            'sr',
          }) &&
          anlegbareModule.contains(q['add']) &&
          _zahl(q['course']) &&
          _zahl(q['section']),
    ),
    Erlaubt(
      'POST',
      r'^/course/modedit\.php$',
      'Aktivität speichern',
      parameter: (q) => q.isEmpty,
      formular: (f) {
        final modul = wertIn(f, 'modulename');
        // Befragung: nie die Fragen einer Vorlage übernehmen (#26).
        if (modul == 'questionnaire' && (wertIn(f, 'create') ?? 'new-0') != 'new-0') return false;
        return _zahl(wertIn(f, 'course')) &&
            (schreibbareModule.contains(modul) &&
                    wertIn(f, '_qf__mod_${modul}_mod_form') != null ||
                optionsModule.containsKey(modul) &&
                    wertIn(f, '_qf__mod_${modul}_mod_form') != null &&
                    _nummer(wertIn(f, 'update')) ||
                nurGruppenModule.contains(modul) &&
                    wertIn(f, '_qf__mod_${modul}_mod_form') != null &&
                    _nummer(wertIn(f, 'update')) &&
                    const {'0', '1', '2'}.contains(wertIn(f, 'groupmode')) &&
                    _zahl(wertIn(f, 'groupingid')) ||
                modul == 'learningmap' &&
                    wertIn(f, '_qf__mod_learningmap_mod_form') != null &&
                    wertIn(f, 'placestore') != null &&
                    (wertIn(f, 'update') == null
                        ? _zahl(wertIn(f, 'section'))
                        : _zahl(wertIn(f, 'update'))));
      },
    ),
    // Sicherung: die Schritte 1, 2 und 4 des Assistenten, nur ohne
    // Nutzerdaten. Schritt 4 startet die Sicherung (sicherung.dart).
    Erlaubt(
      'POST',
      r'^/backup/backup\.php$',
      'Sicherung: Schritte 1, 2 und 4 (ohne Nutzerdaten)',
      parameter: (q) => q.isEmpty,
      formular: (f) {
        final schritt = wertIn(f, 'stage');
        return const {'1', '2', '4'}.contains(schritt) &&
            (_marke(
              f,
              RegExp(r'^_qf__backup_(initial|schema|confirmation)_form$'),
            )) &&
            _gesetzt(wertIn(f, 'sesskey')) &&
            // Anders als bei der Wiederherstellung reicht „fehlt = aus" hier nicht:
            // hat setting_root_users einen Wert, muss es 0 sein, und keine
            // Nutzerdaten-Option darf an sein (nutzerdatenPflichtFehler). Fehlt das
            // Feld, ist das das Konto ohne Nutzerdaten-Recht; das Archiv prüft dann.
            nutzerdatenPflichtFehler(f) == null &&
            ohneNutzerdaten(f);
      },
    ),
    Erlaubt(
      'POST',
      r'^/course/editsection\.php$',
      'Abschnitt speichern',
      parameter: (q) => q.isEmpty,
      formular: (f) =>
          _zahl(wertIn(f, 'id')) && f.any((e) => e.key.startsWith('_qf__')),
    ),
    // Gruppierungen (E33): lesen nur Namen; die Seiten index, members und
    // overview zeigen Mitglieder und bleiben gesperrt. Geschrieben wird nur
    // Neues (id 0) und das Zuordnen von Gruppen -- nie Entfernen, Umbenennen
    // oder Löschen.
    Erlaubt(
      'GET',
      r'^/group/groupings\.php$',
      'Gruppierungen eines Kurses (nur Namen)',
      parameter: (q) => q.length == 1 && _zahl(q['id']),
      lesend: true,
    ),
    Erlaubt(
      'GET',
      r'^/group/grouping\.php$',
      'Gruppierung: Formular lesen',
      parameter: (q) => q.length == 1 && (_zahl(q['id']) || _zahl(q['courseid'])),
    ),
    Erlaubt(
      'GET',
      r'^/group/group\.php$',
      'Neue Gruppe: Formular lesen',
      parameter: (q) => q.length == 1 && _zahl(q['courseid']),
    ),
    Erlaubt(
      'GET',
      r'^/group/assign\.php$',
      'Gruppen einer Gruppierung (nur Namen)',
      parameter: (q) => q.length == 1 && _zahl(q['id']),
      lesend: true,
    ),
    Erlaubt(
      'POST',
      r'^/group/grouping\.php$',
      'Neue Gruppierung speichern',
      parameter: (q) => _nurSchluessel(q, {'courseid', 'id'}),
      formular: (f) =>
          wertIn(f, '_qf__grouping_form') != null &&
          _neuesObjekt(wertIn(f, 'id')) &&
          _zahl(wertIn(f, 'courseid')),
    ),
    Erlaubt(
      'POST',
      r'^/group/group\.php$',
      'Neue Gruppe speichern',
      parameter: (q) => _nurSchluessel(q, {'courseid', 'id'}),
      formular: (f) =>
          wertIn(f, '_qf__group_form') != null &&
          _neuesObjekt(wertIn(f, 'id')) &&
          _zahl(wertIn(f, 'courseid')),
    ),
    Erlaubt(
      'POST',
      r'^/group/assign\.php$',
      'Gruppen einer Gruppierung zuordnen (nur Hinzufügen)',
      parameter: (q) => q.length == 1 && _zahl(q['id']),
      formular: (f) =>
          _gesetzt(wertIn(f, 'sesskey')) &&
          wertIn(f, 'add') != null &&
          wertIn(f, 'remove') == null &&
          // Die Werte der Auswahl stammen aus der Seite und sind keine reinen Zahlen
          // (gemessen: vier Zeichen, gemischt); hier nur eine kurze Kennung.
          f.where((e) => e.key == 'addselect[]').every((e) => RegExp(r'^[\w.-]{1,40}$').hasMatch(e.value)) &&
          f.every((e) => e.key != 'removeselect[]'),
    ),
    Erlaubt(
      'POST',
      r'^/question/bank/exportquestions/export\.php$',
      'Fragen exportieren',
      parameter: (q) => _nurSchluessel(q, {'cmid'}),
      formular: (f) =>
          _marke(f, RegExp(r'^_qf__.*export.*form$')) &&
          wertIn(f, 'format') == 'xml',
    ),
    Erlaubt(
      'POST',
      r'^/question/bank/importquestions/import\.php$',
      'Fragen importieren (Moodle-XML)',
      parameter: (q) => _nurSchluessel(q, {'cmid'}),
      formular: (f) =>
          _marke(f, RegExp(r'^_qf__.*import.*form$')) &&
          wertIn(f, 'format') == 'xml',
    ),
    // Speichern erzeugt eine neue Version -- nie mit makecopy, das legte
    // eine zweite Frage an.
    Erlaubt(
      'POST',
      r'^/question/bank/editquestion/question\.php$',
      'Frage speichern (neue Version)',
      parameter: (q) => _nurSchluessel(q, {'cmid', 'id', 'courseid'}),
      formular: (f) =>
          _zahl(wertIn(f, 'id')) &&
          f.any(
            (e) => RegExp(r'^_qf__qtype_[a-z]+_edit_form$').hasMatch(e.key),
          ) &&
          (wertIn(f, 'makecopy') ?? '0') == '0',
    ),
    // Vorschau einer Frage (Rundlaufprobe, rundlaufprobe.dart): lädt sie ohne
    // Moodle-Fehler? Der erste Aufruf legt einen Vorschauversuch an und leitet
    // mit previewid um (wie beim Bildschirmfoto, browserliste.dart); die Seite
    // zeigt die Frage, keine Personendaten.
    Erlaubt(
      'GET',
      r'^/question/bank/previewquestion/preview\.php$',
      'Vorschau einer Frage (Rundlaufprobe)',
      parameter: (q) =>
          _nurSchluessel(q, {'id', 'cmid', 'courseid', 'previewid', 'restartversion'}) &&
          _zahl(q['id']) &&
          _zahl(q['cmid']) &&
          q.values.every(_zahl),
    ),
    // Neue Version aus XML (fragen_version_importieren, fragen_version.dart):
    // die Seite des Plugins qbank_importasversion. Einziger Aufrufer; die
    // Seiten zum Verlauf einer Frage und die Fragenübersicht bleiben ungelesen,
    // sie zeigen Namen (A1). Aufbau der Seite: Quelltext des Plugins, import.php.
    // Ob es die Seite auf der Instanz gibt, zeigt der Aufruf selbst (404 oder
    // Fehlerseite statt Formular, fragen_version.dart).
    Erlaubt(
      'GET',
      r'^/question/bank/importasversion/import\.php$',
      'Plugin „Frage als neue Version importieren": Formular',
      parameter: (q) =>
          _nurSchluessel(q, {'id', 'cmid', 'courseid', 'returnurl'}) && _zahl(q['id']) && _zahl(q['cmid']),
    ),
    // Nie force (ließe Warnungen des Plugins durch) und nie die Schaltfläche
    // „Schlagwörter zusammenführen": Es soll genau das in Moodle stehen, was
    // die Datei sagt, und die Rundlaufprobe prüft es.
    Erlaubt(
      'POST',
      r'^/question/bank/importasversion/import\.php$',
      'Plugin „Frage als neue Version importieren": Datei absenden',
      // Moodle-Formulare senden an die Adresse ohne Query; id und cmid stehen
      // als versteckte Felder im Formular.
      parameter: (q) => _nurSchluessel(q, {'id', 'cmid', 'courseid', 'returnurl'}),
      formular: (f) =>
          _zahl(wertIn(f, 'cmid')) &&
          _marke(f, RegExp(r'^_qf__qbank_importasversion_form_import_form$')) &&
          _zahl(wertIn(f, 'newfile')) &&
          _zahl(wertIn(f, 'id')) &&
          const {'0', ''}.contains(wertIn(f, 'force') ?? '0') &&
          wertIn(f, 'mergetagsbutton') == null &&
          _gesetzt(wertIn(f, 'sesskey')),
    ),
    // Leere Fragenkategorie löschen (fragen_kategorie.dart, kategorieLoeschen):
    // Moodle löscht und leitet um; enthält die Kategorie Fragen, zeigt es das
    // Formular zum Umziehen, das die App nie absendet.
    Erlaubt(
      'GET',
      r'^/question/bank/managecategories/category\.php$',
      'Fragenkategorie löschen: leere Kategorie',
      parameter: (q) =>
          q.length == 3 &&
          _zahl(q['cmid']) &&
          _nummer(q['delete']) &&
          _gesetzt(q['sesskey']),
    ),
    // Fragen löschen (fragen.dart, fragenLoeschen). Ohne confirm zeigt
    // delete.php nur die Rückfrage und ändert nichts; bestätigt wird mit
    // deren Formular, so wie Moodle es ausgibt -- je nach Moodle als
    // Formular oder als Link, darum beide Wege, mit denselben Feldern.
    // Die Auswahl nimmt die Rückfrage wie das Formular der Sammlung als
    // q<id>=1 (gemessen 30.09.2026, Moodle 5.1: eine Liste in
    // deleteselected allein wählt nichts aus, Moodle leitet nur zurück).
    Erlaubt(
      'GET',
      r'^/question/bank/deletequestion/delete\.php$',
      'Fragen löschen: Rückfrage oder Bestätigung',
      parameter: (q) => _loeschRueckfrage(q) || _loeschBestaetigung(q),
    ),
    Erlaubt(
      'POST',
      r'^/question/bank/deletequestion/delete\.php$',
      'Fragen löschen: Bestätigung',
      parameter: (q) => q.isEmpty,
      formular: (f) => _loeschBestaetigung({for (final e in f) e.key: e.value}),
    ),
    Erlaubt(
      'GET',
      r'^/mod/quiz/edit\.php$',
      'Test: Testabschnitt anlegen',
      parameter: (q) =>
          q.length == 3 && _zahl(q['cmid']) && _zahl(q['addsectionatpage']) && _gesetzt(q['sesskey']),
    ),
    Erlaubt(
      'GET',
      r'^/mod/quiz/edit\.php$',
      'Frage in einen Test einfügen',
      parameter: (q) =>
          q.length == 4 &&
          _zahl(q['cmid']) &&
          _zahl(q['addquestion']) &&
          _zahl(q['addonpage']) &&
          _gesetzt(q['sesskey']),
    ),
    Erlaubt(
      'POST',
      r'^/mod/quiz/edit\.php$',
      'Test: Seiten neu aufteilen oder Beste Bewertung',
      parameter: (q) => q.isEmpty,
      formular: (f) {
        final k = f.map((e) => e.key).toSet();
        return _zahl(wertIn(f, 'cmid')) &&
            _gesetzt(wertIn(f, 'sesskey')) &&
            (k.length == 4 &&
                    k.containsAll({'questionsperpage', 'repaginate'}) ||
                k.length == 4 && k.containsAll({'maxgrade', 'savechanges'}));
      },
    ),
    Erlaubt(
      'POST',
      r'^/mod/quiz/edit_rest\.php$',
      'Test: Punkte, Reihenfolge, Platz entfernen, Fragen mischen, Seitenumbruch, Testabschnitte, Bedingung',
      parameter: (q) => q.isEmpty,
      formular: (f) {
        final k = f.map((e) => e.key).toSet();
        final klasse = wertIn(f, 'class'),
            feld = wertIn(f, 'field'),
            aktion = wertIn(f, 'action');
        return k.every(
              const {
                'class',
                'field',
                'action',
                'id',
                'maxmark',
                'previousid',
                'page',
                'newshuffle', //
                'value', 'newheading',
                'sesskey', 'courseid', 'quizid',
              }.contains,
            ) &&
            _zahl(wertIn(f, 'id')) &&
            _zahl(wertIn(f, 'quizid')) &&
            _gesetzt(wertIn(f, 'sesskey')) &&
            // value und newheading nur beim jeweils eigenen Feld.
            k.contains('value') == (feld == 'updatepagebreak' || feld == 'updatedependency') &&
            k.contains('newheading') == (feld == 'updatesectiontitle') &&
            k.contains('newshuffle') == (feld == 'updateshufflequestions') &&
            ((klasse == 'resource' &&
                    ((aktion == null &&
                            (feld == 'updatemaxmark' ||
                                feld == 'move' ||
                                feld == 'updatepagebreak' && const {'1', '2'}.contains(wertIn(f, 'value')) ||
                                feld == 'updatedependency' && const {'0', '1'}.contains(wertIn(f, 'value')))) ||
                        (aktion == 'DELETE' && feld == null))) ||
                (klasse == 'section' &&
                    ((aktion == null &&
                            (feld == 'updatesectiontitle' ||
                                feld == 'updateshufflequestions' &&
                                    const {'0', '1'}.contains(wertIn(f, 'newshuffle')))) ||
                        (aktion == 'DELETE' && feld == null))));
      },
    ),
    // Das Formular der Testseite: mehrere zufällige oder genau eine
    // Variante, je nach Knopf (stack.dart, stackVarianten).
    Erlaubt(
      'GET',
      r'^/question/type/stack/deploy\.php$',
      'STACK: Varianten einsetzen',
      parameter: (q) =>
          _zahl(q['questionid']) &&
          _zahl(q['cmid']) &&
          _gesetzt(q['sesskey']) &&
          ((q.length == 5 &&
                  _zahl(q['deploy']) &&
                  q['deploysinglebtn'] == '1') ||
              (q.length == 6 &&
                  _zahl(q['deploymany']) &&
                  q['deploymanybtn'] == '1' &&
                  q['deployhalt'] == 'on')),
    ),
    // Der Notizblock rechnet nur. Mit questionid hat sein Formular auch
    // „Speichern" (action = savechat), das Variablen und Feedback ohne neue
    // Version in die Frage schreibt -- darum genau ein action, und das ist go.
    Erlaubt(
      'POST',
      r'^/question/type/stack/adminui/caschat\.php$',
      'STACK: Ausdruck ausrechnen',
      parameter: (q) =>
          q.length == 2 && _zahl(q['questionid']) && _zahl(q['cmid']),
      formular: (f) =>
          f.every(
            (e) =>
                const {'cas', 'maximavars', 'simp', 'action'}.contains(e.key),
          ) &&
          f.where((e) => e.key == 'action').map((e) => e.value).join('|') ==
              'go',
    ),
    Erlaubt(
      'POST',
      r'^/mod/checklist/edit\.php$',
      'Fortschrittsliste: Eintrag anlegen oder ändern',
      parameter: (q) => q.isEmpty,
      formular: (f) {
        final k = f.map((e) => e.key).toSet();
        final mitDatum = k.contains('editdates');
        final datumOk = !mitDatum
            ? !k.any(
                const {
                  'duetime[day]',
                  'duetime[month]',
                  'duetime[year]',
                  'duetimedisable',
                }.contains,
              )
            : (wertIn(f, 'editdates') == '1' ||
                  wertIn(f, 'editdates') == 'on') &&
                ((k.contains('duetimedisable') &&
                        wertIn(f, 'duetimedisable') == '1' &&
                        !k.contains('duetime[day]') &&
                        !k.contains('duetime[month]') &&
                        !k.contains('duetime[year]')) ||
                    (!k.contains('duetimedisable') &&
                        _zahl(wertIn(f, 'duetime[day]')) &&
                        _zahl(wertIn(f, 'duetime[month]')) &&
                        _zahl(wertIn(f, 'duetime[year]'))));
        return _zahl(wertIn(f, 'id')) &&
            _gesetzt(wertIn(f, 'sesskey')) &&
            datumOk &&
            (!k.contains('openlinkinnewwindow') ||
                wertIn(f, 'openlinkinnewwindow') == '1') &&
            (k.containsAll({
                      'action',
                      'indent',
                      'displaytext',
                      'linkurl',
                      'additem',
                    }) &&
                    wertIn(f, 'action') == 'additem' ||
                k.containsAll({
                      'itemid',
                      'displaytext',
                      'linkurl',
                      'updateitem',
                    }) &&
                    !k.contains('action')) &&
            k.every(
              const {
                'id',
                'sesskey',
                'action',
                'indent',
                'displaytext',
                'linkurl',
                'openlinkinnewwindow',
                'additem',
                'itemid',
                'updateitem',
                'editdates',
                'duetime[day]',
                'duetime[month]',
                'duetime[year]',
                'duetimedisable',
              }.contains,
            );
      },
    ),
    Erlaubt(
      'POST',
      r'^/mod/checklist/edit\.php$',
      'Fortschrittsliste: übernommene Einträge aus- oder einblenden',
      parameter: (q) => q.isEmpty,
      formular: (f) {
        final eintraege = f.where((e) => e.key.startsWith('items['));
        return _zahl(wertIn(f, 'id')) &&
            _gesetzt(wertIn(f, 'sesskey')) &&
            wertIn(f, 'showhideitems') == '1' &&
            eintraege.isNotEmpty &&
            eintraege.every(
              (e) =>
                  RegExp(r'^items\[\d+\]$').hasMatch(e.key) &&
                  e.value == e.key.substring(6, e.key.length - 1),
            ) &&
            f.every(
              (e) =>
                  e.key.startsWith('items[') ||
                  const {'id', 'sesskey', 'showhideitems'}.contains(e.key),
            );
      },
    ),
    Erlaubt(
      'GET',
      r'^/mod/checklist/edit\.php$',
      'Fortschrittsliste: Eintrag bearbeiten, löschen, verschieben, einrücken, Art',
      parameter: (q) =>
          (q.length == 4 &&
              _zahl(q['id']) &&
              _zahl(q['itemid']) &&
              _gesetzt(q['sesskey']) &&
              const {
                'deleteitem',
                'moveitemup',
                'moveitemdown',
                'indentitem',
                'unindentitem',
                'makerequired',
                'makeoptional',
                'makeheading',
              }.contains(q['action'])) ||
          (q['action'] == 'edititem' &&
              _zahl(q['id']) &&
              _zahl(q['itemid']) &&
              _gesetzt(q['sesskey']) &&
              _nurSchluessel(
                q,
                const {'id', 'itemid', 'sesskey', 'action', 'editdates'},
              ) &&
              (!q.containsKey('editdates') ||
                  q['editdates'] == 'on' ||
                  q['editdates'] == '1')),
    ),
    Erlaubt(
      'GET',
      r'^/mod/wiki/create\.php$',
      'Wiki: Formular für eine neue Seite',
      parameter: (q) =>
          (q.length == 3 &&
              _zahl(q['swid']) &&
              _gesetzt(q['title']) &&
              q['action'] == 'new') ||
          // Ohne erste Seite leitet view.php hierher um -- nur das gemeinsame Wiki (uid 0).
          (q.length == 4 &&
              _zahl(q['wid']) &&
              (q['group'] == '' || _zahl(q['group'])) &&
              q['uid'] == '0' &&
              q.containsKey('title')),
    ),
    Erlaubt(
      'POST',
      r'^/mod/wiki/(create|view)\.php$',
      'Wiki: neue Seite anlegen',
      parameter: (q) =>
          _nurSchluessel(q, {
            'action',
            'wid',
            'swid',
            'group',
            'uid',
            'title',
            'id',
            'pageid',
          }) &&
          (q['uid'] ?? '0') == '0',
      formular: (f) =>
          _gesetzt(wertIn(f, 'pagetitle')) &&
          _marke(f, RegExp(r'^_qf__mod_wiki_create_form$')),
    ),
    Erlaubt(
      'GET',
      r'^/mod/wiki/edit\.php$',
      'Wiki: Bearbeitungsformular (nur zum Speichern)',
      parameter: (q) => q.length == 1 && _zahl(q['pageid']),
    ),
    Erlaubt(
      'POST',
      r'^/mod/wiki/edit\.php$',
      'Wiki: Seite speichern',
      parameter: (q) =>
          _nurSchluessel(q, {'pageid', 'section', 'contentformat'}),
      formular: (f) =>
          wertIn(f, 'newcontent_editor[text]') != null &&
          _gesetzt(wertIn(f, 'editoption')),
    ),
    Erlaubt(
      'GET',
      r'^/mod/wiki/admin\.php$',
      'Wiki: Seite löschen',
      parameter: (q) =>
          q.length == 5 &&
          _zahl(q['pageid']) &&
          _zahl(q['delete']) &&
          q['option'] == '1' &&
          q['listall'] == '1' &&
          _gesetzt(q['sesskey']),
    ),
    Erlaubt(
      'POST',
      r'^/mod/board/column_(create|update)_ajax\.php$',
      'Board: Spalte anlegen oder umbenennen',
      parameter: (q) =>
          q.length == 1 && (_zahl(q['boardid']) || _zahl(q['id'])),
    ),
    Erlaubt(
      'POST',
      r'^/mod/board/note_(create|update)_ajax\.php$',
      'Board: eigene Notiz anlegen oder ändern',
      parameter: (q) =>
          (q.length == 1 && _zahl(q['id'])) ||
          (q.length == 3 &&
              _zahl(q['columnid']) &&
              q['ownerid'] == '0' &&
              _zahl(q['groupid'])),
    ),
    Erlaubt(
      'POST',
      r'^/grade/grading/form/(rubric|guide)/edit\.php$',
      'Bewertungsschema speichern (Definition)',
      parameter: (q) => _nurSchluessel(q, {'areaid'}),
      formular: (f) =>
          _marke(f, RegExp(r'^_qf__gradingform_(rubric|guide)_')) &&
          _zahl(wertIn(f, 'areaid')),
    ),
    Erlaubt(
      'POST',
      r'^/mod/book/edit\.php$',
      'Buchkapitel speichern',
      parameter: (q) => q.isEmpty,
      formular: (f) =>
          _zahl(wertIn(f, 'cmid')) &&
          wertIn(f, '_qf__book_chapter_edit_form') != null,
    ),
    Erlaubt(
      'GET',
      r'^/mod/book/delete\.php$',
      'Buchkapitel löschen',
      parameter: (q) =>
          q.length == 4 &&
          _zahl(q['id']) &&
          _zahl(q['chapterid']) &&
          q['confirm'] == '1' &&
          _gesetzt(q['sesskey']),
    ),
    Erlaubt(
      'GET',
      r'^/mod/book/move\.php$',
      'Buchkapitel einen Schritt verschieben',
      parameter: (q) =>
          q.length == 4 &&
          _zahl(q['id']) &&
          _zahl(q['chapterid']) &&
          (q['up'] == '0' || q['up'] == '1') &&
          _gesetzt(q['sesskey']),
    ),
    Erlaubt(
      'GET',
      r'^/mod/book/show\.php$',
      'Buchkapitel verbergen oder zeigen',
      parameter: (q) => q.length == 3 && _zahl(q['id']) && _zahl(q['chapterid']) && _gesetzt(q['sesskey']),
    ),
    // Upload einer Datei in den Entwurfsbereich. Eine .mbz-Datei geht nur über
    // die Regel darunter. Die Regel kann nicht sehen, wohin hochgeladen wird; dass
    // eine .mbz nur aus der Wiederherstellung kommt (und nach archivPruefen in
    // wiederherstellen()), erzwingt `MoodleZugang.hochladen` mit seinem Parameter
    // `sicherung`: Der allgemeine Upload (Bilder und Dateien einer Aktivität) weist
    // jede .mbz ab, bevor etwas gesendet wird.
    Erlaubt(
      'POST',
      r'^/repository/repository_ajax\.php$',
      'Datei in den Entwurfsbereich',
      parameter: (q) => q.length == 1 && q['action'] == 'upload',
      anhang: (a) => !a.dateiname.toLowerCase().endsWith('.mbz'),
    ),
    Erlaubt(
      'POST',
      r'^/repository/repository_ajax\.php$',
      'Sicherungsdatei (.mbz) in den Entwurfsbereich',
      parameter: (q) => q.length == 1 && q['action'] == 'upload',
      formular: (f) =>
          _zahl(wertIn(f, 'itemid')) && _gesetzt(wertIn(f, 'sesskey')),
      // UNGEMESSEN: der MIME-Typ, den Moodle für .mbz erwartet.
      anhang: (a) =>
          a.feld == 'repo_upload_file' &&
          RegExp(r'^[A-Za-z0-9_.-]{1,120}\.mbz$').hasMatch(a.dateiname) &&
          (a.mime == 'application/octet-stream' ||
              a.mime == 'application/vnd.moodle.backup'),
    ),
    // Wiederherstellen (wiederherstellung.dart): die gemessenen Schritte.
    Erlaubt(
      'GET',
      r'^/course/view\.php$',
      'Kurs ansehen (Gegenlesen, Kontext; UNGEMESSEN)',
      parameter: (q) => _nurSchluessel(q, {'id'}) && _zahl(q['id']),
    ),
    // Course blocks (course_blocks.dart, #216): editing on and off for the
    // app's session, adding a completion progress block, and for a block found
    // on the course page its settings form and its removal.
    Erlaubt(
      'GET',
      r'^/course/view\.php$',
      'Kursblock: Bearbeiten ein- oder ausschalten',
      parameter: (q) =>
          q.length == 3 && _zahl(q['id']) && const {'0', '1'}.contains(q['edit']) && _gesetzt(q['sesskey']),
    ),
    Erlaubt(
      'GET',
      r'^/course/view\.php$',
      'Kursblock „Abschlussfortschritt“ hinzufügen',
      parameter: (q) =>
          q.length == 3 && _zahl(q['id']) && q['bui_addblock'] == 'completion_progress' && _gesetzt(q['sesskey']),
    ),
    Erlaubt(
      'GET',
      r'^/course/view\.php$',
      'Kursblock: Einstellungsformular lesen',
      parameter: (q) => q.length == 3 && _foundBlock(q, 'bui_editid') && _gesetzt(q['sesskey']),
    ),
    Erlaubt(
      'POST',
      r'^/course/view\.php$',
      'Kursblock: Einstellungen speichern',
      parameter: (q) => q.length == 2 && _foundBlock(q, 'bui_editid'),
      formular: (f) =>
          f.every((e) => _blockFormField.hasMatch(e.key)) &&
          wertIn(f, 'blockname') == 'completion_progress' &&
          wertIn(f, '_qf__block_completion_progress_edit_form') == '1' &&
          _gesetzt(wertIn(f, 'sesskey')),
    ),
    Erlaubt(
      'GET',
      r'^/course/view\.php$',
      'Kursblock entfernen',
      parameter: (q) =>
          q.length == 4 && _foundBlock(q, 'bui_deleteid') && q['bui_confirm'] == '1' && _gesetzt(q['sesskey']),
    ),
    // Nur diese Felder: Marke, Sitzung, Draft-Itemid und ggf. der Absendeknopf und die Kurs-ID.
    // Jedes andere Feld lehnt die Regel ab (UNGEMESSEN: Feldnamen).
    Erlaubt(
      'POST',
      r'^/backup/restorefile\.php$',
      'Wiederherstellen: Datei hochladen (Formular)',
      parameter: (q) =>
          _nurSchluessel(q, {'contextid'}) &&
          (q['contextid'] == null || _zahl(q['contextid'])),
      formular: (f) =>
          f.every(
            (e) => const {
              'contextid',
              'sesskey',
              '_qf__course_restore_form',
              'backupfile',
              'submitbutton',
            }.contains(e.key),
          ) &&
          _marke(f, RegExp(r'^_qf__course_restore_form$')) &&
          _gesetzt(wertIn(f, 'sesskey')) &&
          _zahl(wertIn(f, 'backupfile')) &&
          (wertIn(f, 'contextid') == null || _zahl(wertIn(f, 'contextid'))),
    ),
    Erlaubt(
      'GET',
      r'^/backup/restore\.php$',
      'Wiederherstellen: Seite des Assistenten',
      parameter: (q) =>
          _nurSchluessel(q, {'contextid', 'filename'}) &&
          _zahl(q['contextid']) &&
          RegExp(r'^[A-Za-z0-9_.-]{1,200}$').hasMatch(q['filename'] ?? ''),
    ),
    // Weiterleitung nach dem Hochladen (UNGEMESSEN): Moodle nennt die Datei über ihren Dateiablagen-Hash.
    Erlaubt(
      'GET',
      r'^/backup/restore\.php$',
      'Wiederherstellen: Weiterleitung nach dem Hochladen (UNGEMESSEN)',
      parameter: (q) =>
          _nurSchluessel(q, {
            'contextid',
            'pathnamehash',
            'component',
            'filearea',
          }) &&
          _zahl(q['contextid']) &&
          RegExp(r'^[a-f0-9]{40}$').hasMatch(q['pathnamehash'] ?? '') &&
          RegExp(r'^[a-z_]{1,50}$').hasMatch(q['component'] ?? 'backup') &&
          RegExp(r'^[a-z_]{1,50}$').hasMatch(q['filearea'] ?? 'draft'),
    ),
    // Sicherungsdetails (gemessen auf der Testinstanz): das Weiter-Formular trägt nur diese Felder und stage=2.
    Erlaubt(
      'POST',
      r'^/backup/restore\.php$',
      'Wiederherstellen: Sicherungsdetails bestätigen',
      parameter: (q) => _nurSchluessel(q, {'contextid', 'filename'}),
      formular: (f) =>
          f.every(
            (e) => const {
              'contextid',
              'filepath',
              'filename',
              'stage',
              'sesskey',
            }.contains(e.key),
          ) &&
          wertIn(f, 'stage') == '2' &&
          _gesetzt(wertIn(f, 'sesskey')),
    ),
    // Zielwahl je Zielweg (E9): jeder Weg hat eine eigene, enge Schlüsselmenge.
    // Der Wert target ist der gemessene Moodle-Wert des Weges; ein anderer wird abgelehnt.
    // Kein _qf__-Feld auf dieser Seite (gemessen). Die Felder search (Kurssuche) und
    // catsearch (Kategoriesuche) gehören je nur zu den Wegen, die sie brauchen.
    for (final ziel in Zielweg.values)
      Erlaubt(
        'POST',
        r'^/backup/restore\.php$',
        'Wiederherstellen: Ziel „${ziel.nennung}" (Formular mit stage=2 oder 4)',
        parameter: (q) => _nurSchluessel(q, {'contextid', 'filename'}),
        formular: (f) {
          final erlaubt = {
            'contextid',
            'filepath',
            'filename',
            'stage',
            'sesskey',
            'target',
            'targetid',
            if (ziel == Zielweg.neuerKurs) 'catsearch',
            if (ziel == Zielweg.anderKursVerschmelzen ||
                ziel == Zielweg.anderKursErsetzen)
              'search',
          };
          return const {'2', '4'}.contains(wertIn(f, 'stage')) &&
              wertIn(f, 'target') == '${ziel.moodle}' &&
              _zahl(wertIn(f, 'targetid')) &&
              _gesetzt(wertIn(f, 'sesskey')) &&
              f.every((e) => erlaubt.contains(e.key));
        },
      ),
    // Kursformular (nur für die Kategorie eines neuen Kurses): ohne Angabe oder mit category.
    Erlaubt(
      'GET',
      r'^/course/edit\.php$',
      'Kursformular lesen (Kategorie des neuen Kurses)',
      parameter: (q) =>
          _nurSchluessel(q, {'category'}) &&
          (q['category'] == null || _zahl(q['category'])),
    ),
    // The settings form of a course, only to see whether completion tracking
    // is on for the site (instance offer, E47). Read by the app alone.
    Erlaubt(
      'GET',
      r'^/course/edit\.php$',
      'Kursformular lesen (Abschlussverfolgung der Instanz)',
      parameter: (q) => q.length == 1 && _zahl(q['id']),
    ),
    // Kursverwaltung der Kategorie (Kontext der Kategorie; UNGEMESSEN).
    Erlaubt(
      'GET',
      r'^/course/management\.php$',
      'Kategorie ansehen (Kontext; UNGEMESSEN)',
      parameter: (q) =>
          _nurSchluessel(q, {'categoryid'}) && _zahl(q['categoryid']),
    ),
    // Einstellungen, Schema und Prüfung: ohne Nutzerdaten, mit dem Schalter „restore".
    for (final (schritt, form) in const [
      ('4', 'settings'),
      ('8', 'schema'),
      ('16', 'review'),
    ])
      Erlaubt(
        'POST',
        r'^/backup/restore\.php$',
        'Wiederherstellen: Schritt $schritt ($form)',
        parameter: (q) => _nurSchluessel(q, {'contextid', 'filename'}),
        formular: (f) =>
            wertIn(f, 'stage') == schritt &&
            _marke(f, RegExp('^_qf__restore_${form}_form\$')) &&
            wertIn(f, 'restore') != null &&
            _gesetzt(wertIn(f, 'sesskey')) &&
            ohneNutzerdaten(f),
      ),
    // Rollenzuordnung nach dem Prüfen (gemessen auf einer Produktivinstanz): Moodle hält
    // an und wartet auf „Weiter". Nur die Felder dieser Seite; Moodle kann
    // technische Zuordnungskennungen statt reiner Rollennummern verwenden.
    // Die Werte bleiben auf kurze Kennungen begrenzt, Nutzerdaten ausgeschlossen.
    Erlaubt(
      'POST',
      r'^/backup/restore\.php$',
      'Wiederherstellen: Rollenzuordnung bestätigen',
      parameter: (q) => _nurSchluessel(q, {'contextid', 'filename'}),
      formular: (f) =>
          _zahl(wertIn(f, 'stage')) &&
          RegExp(r'^[A-Za-z0-9_.-]{1,40}$').hasMatch(wertIn(f, 'substage') ?? '') &&
          RegExp(r'^[0-9a-f]{32}$').hasMatch(wertIn(f, 'restore') ?? '') &&
          _gesetzt(wertIn(f, 'sesskey')) &&
          f.any((e) => e.key.startsWith('mapping')) &&
          f.every(
            (e) => switch (e.key) {
              'stage' || 'contextid' => _zahl(e.value),
              'substage' || 'restore' || 'sesskey' => true,
              'context' || 'q' || 'pageurl' => true,
              final k when RegExp(r'^mapping\d+$').hasMatch(k) =>
                RegExp(r'^[A-Za-z0-9_.-]{1,60}$').hasMatch(e.value),
              _ => false,
            },
          ) &&
          ohneNutzerdaten(f),
    ),
    Erlaubt(
      'POST',
      r'^/repository/draftfiles_ajax\.php$',
      'Unterordner eines Dateibereichs lesen',
      parameter: (q) => q.length == 1 && q['action'] == 'list',
      formular: (f) =>
          f.length == 4 &&
          _zahl(wertIn(f, 'itemid')) &&
          (wertIn(f, 'filepath') ?? '').startsWith('/') &&
          wertIn(f, 'client_id') != null &&
          (wertIn(f, 'sesskey') ?? '').isNotEmpty,
    ),
    Erlaubt(
      'POST',
      r'^/repository/draftfiles_ajax\.php$',
      'Datei im Entwurfsbereich ersetzen',
      parameter: (q) => q.length == 1 && q['action'] == 'delete',
      formular: (f) =>
          _zahl(wertIn(f, 'itemid')) &&
          (wertIn(f, 'filename') ?? '').isNotEmpty &&
          (wertIn(f, 'sesskey') ?? '').isNotEmpty,
    ),
  ];

  /// Prüft eine Anfrage gegen die Positivliste, ohne sie zu senden.
  bool erlaubt(
    String methode,
    Uri uri, [
    Felder? formular,
    String? rumpf,
    Anhang? anhang,
  ]) {
    for (final e in positivliste) {
      if (e.nurNamenssperre || e.nurVoraussetzungen || e.nurGruppenueberschreibung || e.nurKursbadge) continue;
      if (e.methode != methode || !RegExp(e.pfad).hasMatch(uri.path)) continue;
      if (e.parameter != null && !e.parameter!(uri.queryParameters)) continue;
      if (e.formular != null && (formular == null || !e.formular!(formular))) {
        continue;
      }
      if ((e.anhang == null) != (anhang == null)) continue;
      if (e.anhang != null && !e.anhang!(anhang!)) continue;
      if ((e.inhalt == null) != (rumpf == null)) continue;
      if (e.inhalt != null && !e.inhalt!(uri.queryParameters, rumpf!)) continue;
      return true;
    }
    return false;
  }

  /// Ob eine Regel der Positivliste, die nur liest ([Erlaubt.lesend]), ein GET
  /// auf [uri] erlaubt. Das ist die Positivliste eines Plugins (E36): dieselben
  /// Regeln wie für die eingebauten Werkzeuge, ohne die Schritte von
  /// Schreibvorgängen.
  bool erlaubtZumLesen(Uri uri) {
    for (final e in positivliste) {
      if (e.nurNamenssperre || e.nurGruppenueberschreibung || e.nurKursbadge || !e.lesend || e.methode != 'GET' || !RegExp(e.pfad).hasMatch(uri.path)) continue;
      if (e.formular != null || e.anhang != null || e.inhalt != null) continue;
      if (e.parameter != null && !e.parameter!(uri.queryParameters)) continue;
      return true;
    }
    return false;
  }

  /// Ob die Regel für `voraussetzungen_setzen` ([Erlaubt.nurVoraussetzungen])
  /// dieses Speichern erlaubt. Nur dessen Aufrufer fragt das.
  bool erlaubtFuerVoraussetzungen(String methode, Uri uri, Felder? formular) {
    if (formular == null || uri.hasQuery) return false;
    return positivliste.any((e) =>
        e.nurVoraussetzungen &&
        e.methode == methode &&
        RegExp(e.pfad).hasMatch(uri.path) &&
        e.formular!(formular));
  }

  late final Aufrufer _voraussetzungen = _Voraussetzungen(this);

  /// Speichert wie [senden] das Formular einer Aktivität für
  /// `voraussetzungen_setzen`: auch für Arten, deren übrige Einstellungen die App
  /// nicht ändert.
  Future<Antwort> voraussetzungenSpeichern(String pfad, Felder formular) async {
    _pruefeAngemeldet();
    final r = await _roh('POST', _adresse(pfad), formular: formular, aufrufer: _voraussetzungen);
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// Ob eine Regel für die eine Gruppenüberschreibung [id]
  /// ([Erlaubt.nurGruppenueberschreibung]) diese Anfrage erlaubt: die Nummer in
  /// der Adresse oder, beim Löschen, im Formular muss [id] sein. Nur deren
  /// Aufrufer fragt das.
  bool erlaubtFuerGruppenueberschreibung(String methode, Uri uri, Felder? formular, int id) {
    final nummer = uri.hasQuery ? uri.queryParameters['id'] : (formular == null ? null : wertIn(formular, 'id'));
    if (nummer != '$id' || uri.query.split('&').length > 1) return false;
    return positivliste.any((e) =>
        e.nurGruppenueberschreibung &&
        e.methode == methode &&
        RegExp(e.pfad).hasMatch(uri.path) &&
        e.parameter!(uri.queryParameters) &&
        (e.formular == null ? formular == null : formular != null && e.formular!(formular)));
  }

  /// Whether a rule for course badges ([Erlaubt.nurKursbadge]) allows this
  /// request: the overview of a course, a page of exactly [badge], the services
  /// that switch exactly [badge] (with their JSON body [rumpf]) or the form for
  /// a new badge of exactly [newBadgeCourse]. Only badges in [related] can be
  /// added to or removed from the related badges of [badge]. Only the caller for
  /// course badges asks.
  bool erlaubtFuerKursbadge(String methode, Uri uri,
      {int? badge,
      int? course,
      Set<int> otherBadges = const {},
      int? newBadgeCourse,
      Set<int> related = const {},
      BadgeRemoval? removal,
      Felder? formular,
      String? rumpf}) {
    final q = uri.queryParameters;
    // The parameters exactly as sent: a repeated name would collapse in
    // queryParameters.
    if (uri.hasQuery && uri.query.split('&').length != q.length) return false;
    switch (uri.path) {
      case '/badges/index.php':
        // Archiving and deleting name exactly the badge and course the caller
        // was made for; anything else about them is refused.
        for (final action in BadgeRemovalAction.values) {
          if (q.containsKey(action.name) &&
              (badge == null ||
                  removal?.action != action ||
                  q[action.name] != '$badge' ||
                  q['id'] != '${removal?.course}')) {
            return false;
          }
        }
      case '/lib/ajax/service.php':
        if (badge == null || rumpf == null || _badgeServiceTarget(q, rumpf) != badge) return false;
      case '/badges/criteria_settings.php' || '/badges/criteria_action.php':
        if (badge == null || q['badgeid'] != '$badge') return false;
        // A criterion names only the course of the badge and badges the app
        // found in that course (#587).
        for (final f in formular ?? const <MapEntry<String, String>>[]) {
          if (RegExp(r'^course_\d+$').hasMatch(f.key) && (f.key != 'course_$course' || f.value != '$course')) {
            return false;
          }
          if (f.key == 'badge_badges[]' && !otherBadges.any((id) => f.value == '$id')) return false;
        }
      case '/badges/related_action.php':
        if (badge == null || q['badgeid'] != '$badge' || !related.any((r) => q['relatedid'] == '$r')) return false;
      case '/badges/related.php' when formular != null:
        // Moodle adds a hidden field of the same name without brackets.
        final ids = [for (final f in formular) if (f.key == 'relatedbadgeids[]') f.value];
        if (badge == null || q['id'] != '$badge' || ids.isEmpty || ids.any((i) => !related.any((r) => i == '$r'))) {
          return false;
        }
        if (!_repeatsAddress(formular, q)) return false;
        if (formular.any((f) => f.key == 'relatedbadgeids' && f.value != '_qf__force_multiselect_submission')) {
          return false;
        }
      case '/badges/endorsement.php' || '/badges/alignment.php' when formular != null:
        if (badge == null || q['id'] != '$badge' || !_repeatsAddress(formular, q)) return false;
      case '/badges/edit.php' when newBadgeCourse != null:
        // The course is in the address or, when saving, in the form.
        final courses = formular == null ? [q['courseid']] : [for (final f in formular) if (f.key == 'courseid') f.value];
        if (courses.isEmpty || courses.any((c) => c != '$newBadgeCourse')) return false;
        // Never the form that saves an existing badge: action=new, no id.
        if (formular != null && !_newBadgeForm(formular)) return false;
      case '/badges/edit.php' when formular != null:
        // Saving an existing badge: the number is in the form, never in the
        // address (#586).
        final ids = [for (final f in formular) if (f.key == 'id') f.value];
        if (badge == null || uri.hasQuery || ids.isEmpty || ids.any((i) => i != '$badge')) return false;
      default:
        if (badge == null || q['id'] != '$badge') return false;
    }
    return positivliste.any((e) {
      final param = e.parameter, form = e.formular, content = e.inhalt;
      return e.nurKursbadge &&
          e.methode == methode &&
          RegExp(e.pfad).hasMatch(uri.path) &&
          param != null &&
          param(q) &&
          (form == null ? formular == null : formular != null && form(formular)) &&
          (content == null ? rumpf == null : rumpf != null && content(q, rumpf));
    });
  }

  /// A form of an extra of a badge (#588). `id`, `action` and `alignmentid` are
  /// checked against the address ([_repeatsAddress]).
  static bool _extraForm(Felder f, RegExp marker) =>
      _marke(f, marker) &&
      _gesetzt(wertIn(f, 'sesskey')) &&
      !f.any((e) => const {'badgeid', 'relatedid', 'cancel'}.contains(e.key));

  /// Moodle repeats the query of a form address as hidden fields (formslib,
  /// `input_hidden_params`) and reads the body first. They pass only if they
  /// say the same as the address.
  static bool _repeatsAddress(Felder f, Map<String, String> q) =>
      f.every((e) => !const {'id', 'action', 'alignmentid'}.contains(e.key) || e.value == q[e.key]);

  /// A course other than the front page.
  static bool _istKursnummer(String? s) => _nummer(s) && int.parse(s!) > 1;

  /// The settings or message form of an existing badge (#586): one `action`,
  /// the marker of its form and no button that leaves the form.
  static bool _editBadgeForm(Felder f) {
    final actions = {for (final e in f) if (e.key == 'action') e.value};
    if (actions.length != 1 || !const {'badge', 'message'}.contains(actions.single)) return false;
    return _marke(f, RegExp('^_qf__core_badges_form_${actions.single}\$')) &&
        _gesetzt(wertIn(f, 'sesskey')) &&
        !f.any((e) => e.key == 'cancel');
  }

  /// The form of a new course badge: exactly one course, the action "new" and
  /// no badge number, which would edit an existing badge instead.
  static bool _newBadgeForm(Felder f) =>
      _marke(f, RegExp(r'^_qf__core_badges_form_badge$')) &&
      _gesetzt(wertIn(f, 'sesskey')) &&
      f.every((e) => switch (e.key) {
            'courseid' => _istKursnummer(e.value),
            'action' => e.value == 'new',
            'id' => false,
            _ => true,
          }) &&
      f.any((e) => e.key == 'courseid') &&
      f.any((e) => e.key == 'action');

  /// The address of one criterion of a badge; with `edit=1` the stored one.
  static bool _criterionQuery(Map<String, String> q, Set<int> types) =>
      _nummer(q['badgeid']) &&
      types.any((t) => q['type'] == '$t') &&
      (q.length == 2 || q.length == 3 && q['edit'] == '1');

  /// The form of a criterion of [type] with at least one choice. A field that
  /// would override the address (Moodle reads the form first) is refused.
  static bool _criterionForm(int type, Felder f) =>
      _marke(f, RegExp(r'^_qf__edit_criteria_form$')) &&
      _gesetzt(wertIn(f, 'sesskey')) &&
      !f.any((e) => const {'badgeid', 'type', 'edit', 'crit', 'addcourse', 'submitcourse', 'cancel'}.contains(e.key)) &&
      f.any((e) => switch (type) {
            1 => RegExp(r'^module_[1-9]\d*$').hasMatch(e.key) && e.value == e.key.substring(7),
            2 => RegExp(r'^role_[1-9]\d*$').hasMatch(e.key) && e.value == e.key.substring(5),
            4 => RegExp(r'^course_[1-9]\d*$').hasMatch(e.key) && e.value == e.key.substring(7),
            7 => e.key == 'badge_badges[]' && _nummer(e.value),
            _ => false,
          });

  /// The most pages of the badge overview the app reads (30 badges a page).
  static const _badgePagesAtMost = 100;

  /// The badges of the course [course], from its badge overview (all pages of
  /// the report). Only these can be read further.
  Future<List<CourseBadge>> readCourseBadges(int course) async => (await readCourseBadgeList(course)).badges;

  /// [readCourseBadges], and whether a saved filter may hide badges.
  Future<({List<CourseBadge> badges, bool filtered})> readCourseBadgeList(int course) async {
    var filtered = false;
    final badges = <int, CourseBadge>{};
    var last = 0;
    for (var page = 0; page <= last; page++) {
      final r = await _badgePage(
          _CourseBadgeCaller(this),
          '/badges/index.php?type=2&id=$course${page == 0 ? '' : '&page=$page'}',
          'die Badges von Kurs $course');
      // A page of another course would name badges the caller must not open.
      if (Seitenangaben.aus(r.text).kurs != course) {
        throw MoodleFehler('Die Badge-Seite gehört nicht zu Kurs $course.');
      }
      final BadgeOverview overview;
      try {
        overview = parseBadgeOverview(r.text, course: course);
      } on FormatException catch (e) {
        throw MoodleFehler('Die Badges von Kurs $course sind nicht zu lesen: ${e.message}');
      }
      filtered = filtered || overview.filtered;
      for (final row in overview.rows) {
        badges[row.id] = CourseBadge._(course, row);
      }
      if (overview.lastPage > last) last = overview.lastPage;
      if (last > _badgePagesAtMost) throw MoodleFehler('Zu viele Seiten mit Badges in Kurs $course.');
    }
    return (badges: [...badges.values], filtered: filtered);
  }

  /// Switches the course badge on or off (#589, Moodle's services of the
  /// overview, 4.5 and newer). Returns the codes of Moodle's warnings (empty if
  /// switched), never the number of awards.
  Future<List<String>> switchCourseBadge(CourseBadge b, {required bool enable}) async => await _dienst(
        enable ? 'core_badges_enable_badges' : 'core_badges_disable_badges',
        {'badgeids': [b.id]},
        aufrufer: _CourseBadgeCaller(this, badge: b.id),
      ) as List<String>;

  /// Archives the course badge (#590): it is no longer issued, awards stay.
  /// Follows no redirect.
  Future<Antwort> archiveCourseBadge(CourseBadge b) => _removeCourseBadge(b, BadgeRemovalAction.archive);

  /// Deletes the course badge (#590), and only one that is switched off, not
  /// archived and never issued ([CourseBadge.deletable]): Moodle would take the
  /// awards of an issued badge away. Refuses before anything is sent. Follows no
  /// redirect.
  Future<Antwort> deleteCourseBadge(CourseBadge b) async {
    if (!b.deletable) {
      throw MoodleFehler('Badge „${b.name}“ (ID ${b.id}) wird nicht gelöscht: Gelöscht wird nur ein ausgeschalteter, '
          'nicht archivierter und nie verliehener Badge.');
    }
    return _removeCourseBadge(b, BadgeRemovalAction.delete);
  }

  Future<Antwort> _removeCourseBadge(CourseBadge b, BadgeRemovalAction action) async {
    final key = await sesskey();
    final r = await _roh(
      'GET',
      _adresse('/badges/index.php?type=2&id=${b.course}&${action.name}=${b.id}&confirm=1&sesskey=$key'),
      aufrufer: _CourseBadgeCaller(this, badge: b.id, removal: (action: action, course: b.course)),
    );
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// The badge overview of [course] as Moodle answers it, error page included:
  /// the instance offer reads in it whether badges are switched off (E47).
  Future<Antwort> courseBadgeOverviewPage(int course) =>
      probeRead(Uri.parse('/badges/index.php?type=2&id=$course'), caller: _CourseBadgeCaller(this));

  /// The settings form of a course badge (also as text if Moodle freezes it).
  Future<Antwort> courseBadgeSettings(CourseBadge b) => _badgePage(_CourseBadgeCaller(this, badge: b.id),
      '/badges/edit.php?id=${b.id}&action=badge', 'den Badge ${b.id} (Einstellungen)');

  /// The message form of a course badge.
  Future<Antwort> courseBadgeMessage(CourseBadge b) => _badgePage(_CourseBadgeCaller(this, badge: b.id),
      '/badges/edit.php?id=${b.id}&action=message', 'den Badge ${b.id} (Benachrichtigung)');

  /// The criteria page of a course badge.
  Future<Antwort> courseBadgeCriteria(CourseBadge b) => _badgePage(
      _CourseBadgeCaller(this, badge: b.id), '/badges/criteria.php?id=${b.id}', 'den Badge ${b.id} (Kriterien)');

  /// The form for a new badge of the course [course] (#585).
  Future<Antwort> courseBadgeNewForm(int course) => _badgePage(_CourseBadgeCaller(this, newBadgeCourse: course),
      '/badges/edit.php?courseid=$course&action=new', 'das Formular für einen neuen Badge in Kurs $course');

  /// Submits the form for a new badge of [course] to its action [path]; follows
  /// no redirect.
  Future<Antwort> createCourseBadge(int course, String path, Felder fields) =>
      sendenAls(_CourseBadgeCaller(this, newBadgeCourse: course), Uri.parse(path), fields);

  /// The form of the criterion of [type] of a badge; with [stored] the one
  /// already saved.
  Future<Antwort> courseBadgeCriterionForm(CourseBadge b, int type, {bool stored = false}) => _badgePage(
      _CourseBadgeCaller(this, badge: b.id),
      '/badges/criteria_settings.php?badgeid=${b.id}&type=$type${stored ? '&edit=1' : ''}',
      'ein Kriterium von Badge ${b.id}');

  /// Saves the criterion of [type]; follows no redirect. [others] are the badges
  /// the criterion "other badges" may name: only those of the same course.
  Future<Antwort> saveCourseBadgeCriterion(CourseBadge b, int type, Felder fields,
          {bool stored = false, List<CourseBadge> others = const []}) =>
      sendenAls(
          _CourseBadgeCaller(this, badge: b.id, course: b.course, otherBadges: {
            for (final o in others)
              if (o.course == b.course && o.id != b.id) o.id,
          }),
          Uri.parse('/badges/criteria_settings.php?badgeid=${b.id}&type=$type${stored ? '&edit=1' : ''}'),
          fields);

  /// Sets whether all or any of the criteria of a badge have to be met (#587).
  Future<Antwort> setCourseBadgeAggregation(CourseBadge b, String sesskey, {required bool all}) => aufrufenAls(
      _CourseBadgeCaller(this, badge: b.id),
      Uri.parse('/badges/criteria.php?id=${b.id}&sesskey=$sesskey&update=${all ? 1 : 2}'));

  /// Submits the settings or message form of a badge (#586); follows no
  /// redirect.
  Future<Antwort> updateCourseBadge(CourseBadge b, String path, Felder fields) =>
      sendenAls(_CourseBadgeCaller(this, badge: b.id), Uri.parse(path), fields);

  /// Removes the criterion of [type] of a badge; follows no redirect.
  Future<Antwort> removeCourseBadgeCriterion(CourseBadge b, int type, String sesskey) => aufrufenAls(
      _CourseBadgeCaller(this, badge: b.id),
      Uri.parse('/badges/criteria_action.php?badgeid=${b.id}&delete=1&type=$type&confirm=1&sesskey=$sesskey'));

  /// Lets Moodle copy a badge: the copy is switched off and not issued. Follows
  /// no redirect; it names the copy.
  Future<Antwort> copyCourseBadge(CourseBadge b, String sesskey) => aufrufenAls(
      _CourseBadgeCaller(this, badge: b.id), Uri.parse('/badges/action.php?id=${b.id}&copy=1&sesskey=$sesskey'));

  // ---- Extras of a course badge (#588)

  _CourseBadgeCaller _badgeCaller(CourseBadge b, [Iterable<CourseBadge> others = const []]) {
    // Only badges of the same course: their numbers came from its overview.
    if (others.any((o) => o.course != b.course || o.id == b.id)) {
      throw MoodleFehler('Verwandte Badges müssen andere Badges desselben Kurses sein.');
    }
    return _CourseBadgeCaller(this, badge: b.id, related: {for (final o in others) o.id});
  }

  /// The endorsement form of a course badge (also as text if Moodle freezes it).
  Future<Antwort> courseBadgeEndorsement(CourseBadge b) => _badgePage(
      _badgeCaller(b), '/badges/endorsement.php?id=${b.id}', 'den Badge ${b.id} (Empfehlung)');

  Future<Antwort> saveCourseBadgeEndorsement(CourseBadge b, Felder fields) =>
      sendenAls(_badgeCaller(b), Uri.parse('/badges/endorsement.php?id=${b.id}'), fields);

  /// The list of alignments of a course badge.
  Future<Antwort> courseBadgeAlignments(CourseBadge b) => _badgePage(
      _badgeCaller(b), '/badges/alignment.php?id=${b.id}', 'den Badge ${b.id} (Ausrichtungen)');

  /// The form of the alignment [alignment] of a course badge, or for a new one.
  Future<Antwort> courseBadgeAlignmentForm(CourseBadge b, {int? alignment}) => _badgePage(
      _badgeCaller(b),
      '/badges/alignment.php?id=${b.id}&action=${alignment == null ? 'add' : 'edit&alignmentid=$alignment'}',
      'den Badge ${b.id} (Ausrichtung)');

  /// Saves an alignment; follows no redirect.
  Future<Antwort> saveCourseBadgeAlignment(CourseBadge b, Felder fields, {int? alignment}) => sendenAls(
      _badgeCaller(b),
      Uri.parse('/badges/alignment.php?id=${b.id}&action=${alignment == null ? 'add' : 'edit'}'
          '&alignmentid=${alignment ?? 0}'),
      fields);

  Future<Antwort> removeCourseBadgeAlignment(CourseBadge b, int alignment) async => _badgeAction(
      _badgeCaller(b),
      '/badges/alignment_action.php?id=${b.id}&alignmentid=$alignment&action=remove&sesskey=${await sesskey()}');

  /// The list of related badges of a course badge.
  Future<Antwort> courseBadgeRelated(CourseBadge b) => _badgePage(
      _badgeCaller(b), '/badges/related.php?id=${b.id}', 'den Badge ${b.id} (verwandte Badges)');

  /// The form that adds related badges.
  Future<Antwort> courseBadgeRelatedForm(CourseBadge b) => _badgePage(
      _badgeCaller(b), '/badges/related.php?id=${b.id}&action=add', 'den Badge ${b.id} (verwandte Badges)');

  /// Adds [others], badges of the same course, as related badges; follows no
  /// redirect.
  Future<Antwort> addRelatedCourseBadges(CourseBadge b, List<CourseBadge> others, Felder fields) =>
      sendenAls(_badgeCaller(b, others), Uri.parse('/badges/related.php?id=${b.id}&action=add'), fields);

  Future<Antwort> removeRelatedCourseBadge(CourseBadge b, CourseBadge other) async => _badgeAction(
      _badgeCaller(b, [other]),
      '/badges/related_action.php?badgeid=${b.id}&relatedid=${other.id}&action=remove&sesskey=${await sesskey()}');

  /// A GET that changes something, without following the redirect ([aufrufen]).
  Future<Antwort> _badgeAction(Aufrufer caller, String path) async {
    _pruefeAngemeldet();
    final r = await _roh('GET', _adresse(path), aufrufer: caller);
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  Future<Antwort> _badgePage(Aufrufer caller, String path, String what) async {
    final Antwort r;
    try {
      r = await lesenAls(caller, Uri.parse(path));
    } on AnfrageGesperrt {
      // Without rights Moodle redirects to the front page or to enrolment,
      // which this caller never follows.
      throw MoodleFehler('Moodle zeigt $what dem in moocp angemeldeten Konto nicht: Dafür fehlt das Recht im Kurs, '
          'oder das Konto ist dort nicht eingeschrieben. $kontoHinweis');
    }
    final problem = badgeAccessProblem(r.status, r.text);
    if (problem != null) throw MoodleFehler('$what: $problem');
    return r;
  }

  /// Die Gruppenüberschreibungen des Tests [cmid], aus der Liste im
  /// Gruppenmodus (#567). Nur diese lassen sich ändern und löschen.
  Future<List<Gruppenueberschreibung>> gruppenueberschreibungenLesen(int cmid) async {
    final r = await lesen('/mod/quiz/overrides.php?cmid=$cmid&mode=group');
    if (r.status != HttpStatus.ok) throw KeinZugriff('die Überschreibungen des Tests cmid $cmid', r.status);
    try {
      return [for (final z in gruppenListeAus(r.text)) Gruppenueberschreibung._(cmid, z)];
    } on FormatException catch (e) {
      throw MoodleFehler('Überschreibungen von cmid $cmid nicht gelesen: ${e.message}');
    }
  }

  /// Das Formular einer Gruppenüberschreibung.
  Future<Antwort> gruppenueberschreibungFormular(Gruppenueberschreibung u) => lesenAls(
      _EineGruppenueberschreibung(this, u.id), Uri.parse('/mod/quiz/overrideedit.php?id=${u.id}'));

  /// Speichert das Formular einer Gruppenüberschreibung; folgt wie [senden]
  /// keiner Umleitung.
  Future<Antwort> gruppenueberschreibungSpeichern(Gruppenueberschreibung u, Felder formular) => sendenAls(
      _EineGruppenueberschreibung(this, u.id), Uri.parse('/mod/quiz/overrideedit.php?id=${u.id}'), formular);

  /// Löscht eine Gruppenüberschreibung: die Bestätigung selbst, ohne Moodles
  /// Rückfrageseite. Folgt keiner Umleitung.
  Future<Antwort> gruppenueberschreibungLoeschen(Gruppenueberschreibung u, String sesskey) => sendenAls(
      _EineGruppenueberschreibung(this, u.id), Uri.parse('/mod/quiz/overridedelete.php'), [
        MapEntry('id', '${u.id}'),
        const MapEntry('confirm', '1'),
        MapEntry('sesskey', sesskey),
      ]);

  /// Ob die Regel für die Datenschutzprüfung ([Erlaubt.nurNamenssperre]) ein GET
  /// auf [uri] erlaubt. Nur der Aufrufer der Datenschutzprüfung fragt das.
  bool erlaubtFuerNamenssperre(Uri uri) {
    for (final e in positivliste) {
      if (!e.nurNamenssperre || e.methode != 'GET' || !RegExp(e.pfad).hasMatch(uri.path)) continue;
      // Die Parameter genau so, wie sie gesendet werden: Ein Name, der
      // doppelt vorkommt, fiele in queryParameters zusammen.
      if (uri.query.split('&').length != uri.queryParameters.length) continue;
      if (e.parameter != null && !e.parameter!(uri.queryParameters)) continue;
      return true;
    }
    return false;
  }

  /// So viele Teilnehmende zeigt die Teilnehmendenseite auf einmal: der Wert,
  /// den Moodle selbst für „alle zeigen“ benutzt. Ein Kurs mit mehr
  /// Teilnehmenden lässt sich für einen Lauf nicht vollständig lesen; dann
  /// beginnt der Lauf nicht (plugin/lauf.dart).
  static const teilnehmendeHoechstens = 5000;

  /// Höchstens so viele Bytes liest die App von der Teilnehmendenseite; bei
  /// [teilnehmendeHoechstens] Zeilen ist sie weit kleiner.
  static const teilnehmendenseiteHoechstens = 64 * 1024 * 1024;

  late final Aufrufer _namenssperre = _Namenssperre(this);

  /// Liest die Teilnehmendenseite des Kurses [kurs] für die Datenschutzprüfung
  /// (E36), mit der Sitzung dieses Zugangs: `/user/index.php` mit der
  /// Kursnummer, der Seitengröße [teilnehmendeHoechstens] und leerem Filter
  /// nach Anfangsbuchstaben. Nur diese eine Adresse; jedes Umleitungsziel
  /// prüft derselbe Aufrufer, und was nicht genau diese Adresse ist, sperrt
  /// er. Der Inhalt trägt die Namen von Personen: Er geht nur an die Auswertung
  /// in teilnehmende.dart, die daraus die Namen der Prüfungen macht, und in
  /// kein Protokoll, keine Datei, keine Antwort.
  Future<Antwort> teilnehmendenseiteLesen(int kurs) async {
    _pruefeAngemeldet();
    return _lesen(
      _adresse('/user/index.php?id=$kurs&perpage=$teilnehmendeHoechstens&tifirst=&tilast='),
      _namenssperre,
      hoechstens: teilnehmendenseiteHoechstens,
    );
  }

  /// Die Instanzadresse (E40): die eingegebene, bereinigte Adresse
  /// ([Instanzadresse.ausAnmeldung]), bei der Anmeldung mit Passwort wie im
  /// Browser. [_anmeldeseiteGeprueft] sagt, ob die Anmeldeseite unter ihr
  /// geprüft ist: mit Passwort vor dem Senden ([_anmeldeseiteFuerPasswort]), im
  /// Browser an der übernommenen Sitzung ([_ssoPruefen]).
  Instanzadresse? _instanz;
  bool _anmeldeseiteGeprueft = false;

  /// Die Instanzadresse, zu der ein gespeichertes Passwort gehört
  /// (anmeldedaten.dart, [anmelden]); null bei einem eingetippten. Ist die
  /// Instanzadresse des Profils eine andere, geht das Passwort nicht hinaus (E40).
  Instanzadresse? _erwarteteInstanzadresse;
  String? _benutzer;
  String? _passwort;
  final Map<String, String> _cookies = {};
  bool _angemeldet = false;
  Completer<void>? _anmeldungLaeuft;

  /// Die Sitzung stammt aus einer SSO-Anmeldung im Browser (E41): kein Passwort,
  /// keine stille Neuanmeldung, Abmelden auch in Moodle.
  bool _sso = false;
  bool get ssoSitzung => _sso;

  /// Der Haken „Anmeldung aufrechterhalten“ des Profils (E41). Der Wächter liest
  /// ihn bei jedem Schritt; ohne Haken fragt er die Lehrkraft vor dem Ablauf
  /// ([ssoWarnung]), mit Haken verlängert er selbst.
  bool ssoAufrechterhalten = false;

  /// Sagt der Oberfläche, was von der SSO-Sitzung zu speichern ist (E41): den
  /// neuen Stand, oder null zum Löschen. Gerufen wird es sofort im Moment der
  /// Änderung, damit ein späteres Löschen nie von einem früheren Speichern
  /// überholt wird. Der Stand enthält Cookies: nie protokollieren.
  void Function(SsoStand? stand)? ssoStandGeaendert;

  /// Die Sitzung wird gerade beendet: nichts mehr speichern.
  bool _sitzungEndet = false;

  /// Die gespeicherte Sitzung ist noch nicht bestätigt
  /// ([ssoWiederherstellen]).
  bool _sitzungWirdGeprueft = false;

  /// Zählt [abmelden]: Eine Antwort aus einer beendeten Sitzung ändert nichts
  /// mehr.
  int _abmeldungen = 0;

  int _anmeldungen = 0;

  /// Ändert sich mit jedem Anmeldeversuch und jedem Abmelden: Wer vorher
  /// gewartet hat, sieht daran, dass er überholt ist.
  int get anmeldeStand => _anmeldungen + _abmeldungen;

  /// Der Haken wurde gesetzt oder weggenommen.
  void ssoAufrechterhaltenAendern(bool an) {
    ssoAufrechterhalten = an;
    if (an) {
      _ssoStandMelden();
    } else {
      ssoStandGeaendert?.call(null);
    }
  }

  void _ssoStandMelden() {
    if (!ssoAufrechterhalten || !_sso || !angemeldet || _sitzungEndet || _cookies.isEmpty) return;
    ssoStandGeaendert?.call((instanzadresse: _instanz!.anzeige, cookies: Map.of(_cookies)));
  }

  /// Fragt die Lehrkraft kurz vor dem Ablauf, ob sie weiterarbeitet (wahr =
  /// „Weiterarbeiten“). Der zweite Wert erfüllt sich, wenn die Frage
  /// gegenstandslos ist; der Dialog schließt sich dann. Ohne Antwort-Weg
  /// (null) wird nur gewartet.
  Future<bool> Function(Duration verbleibend, Future<void> abbruch)? ssoWarnung;

  /// Moodle hat bei der stillen Neuanmeldung das Passwort abgelehnt (E7). Die
  /// Oberfläche, der das Profil gehört, verwirft dann das gespeicherte Passwort,
  /// wenn es noch genau dieses ist (Anmeldedaten.passwortVerwerfenWennGleich):
  /// Sonst versuchte der nächste Start es wieder. Bekommt den gesendeten
  /// Benutzernamen, das Passwort und die Instanzadresse
  /// ([Instanzadresse.anzeige]); nichts davon geht ins Protokoll.
  Future<void> Function(String benutzer, String passwort, String instanzadresse)? neuanmeldungAbgelehnt;

  /// Sagt der Oberfläche, dass die SSO-Sitzung abgelaufen ist (einmal je
  /// Ablauf, auch bei mehreren wartenden Aufrufen), mit dem Grund. [erledigt]
  /// erfüllt sich, wenn die Lehrkraft sich neu angemeldet hat, abgemeldet wurde
  /// oder die Lage sich sonst erledigt hat: Der Dialog schließt sich dann. Die
  /// Oberfläche öffnet den Browser nie selbst, nur nach dem Klick der Lehrkraft.
  ///
  /// Der Rückgabewert erfüllt sich, wenn der Dialog zu ist (beantwortet,
  /// verworfen oder geschlossen). Ist er zu, die Sitzung aber noch abgelaufen,
  /// holt der nächste Aufruf, der die Sitzung braucht, den Hinweis noch einmal
  /// (ein „Später“ der Lehrkraft gilt nicht für immer).
  Future<void> Function(String grund, Future<void> erledigt)? ssoAbgelaufenHinweis;

  /// Ob der Dialog zum Ablauf gerade offen ist ([ssoAbgelaufenHinweis]).
  bool _hinweisOffen = false;

  /// Wie lange ein Werkzeugaufruf auf die neue Anmeldung wartet: fünf Minuten,
  /// weniger als das Zeitlimit der KI-Werkzeuge (E21). Nur Tests ändern sie.
  @visibleForTesting
  Duration ssoWartefrist = const Duration(minutes: 5);

  /// Die Uhr dieses Zugangs; Tests stellen sie vor.
  @visibleForTesting
  TimerFabrik timerFabrik = Timer.new;

  SitzungsWaechter? _waechter;

  /// Gesetzt, solange die SSO-Sitzung abgelaufen ist und die Neuanmeldung der
  /// Lehrkraft aussteht. Wartende Aufrufe hängen daran ([_ssoNeuAnmelden]).
  Completer<void>? _ssoErneuerung;

  /// Nur gesetzt von [fuerTest]: Die Instanz ist eine lokale Testadresse mit
  /// http. Sonst gilt überall https.
  bool _testInstanz = false;

  /// Der Aufrufer jeder Anfrage dieses Zugangs ([Aufrufer]).
  late final Aufrufer _werkzeuge = _EingebauteWerkzeuge(this);

  /// Ein Zugang gegen eine lokale Testinstanz (Test-Doppel auf 127.0.0.1), mit
  /// derselben Anmeldung wie [anmelden], aber ohne die https-Pflicht. Der
  /// einzige Weg, http zu erlauben; die Prüfung vor dem Senden lässt http nur
  /// für genau diese Adresse und diesen Port zu ([Instanzadresse.relativ]).
  /// [basis] darf einen Basispfad tragen und wird wie bei [anmelden] bereinigt.
  /// Mit [anmeldeseiteVorPruefen] prüft die Anmeldung die Anmeldeseite wie
  /// [anmelden] ([_anmeldeseiteFuerPasswort]); ohne gilt sie als geprüft.
  /// [erwarteteInstanzadresse] wie bei [anmelden], hier auch mit http.
  ///
  /// Ohne den Bauschalter des Testbetriebs (testschalter.dart) wirft die Methode,
  /// bevor etwas geschieht -- im Release-Bau ohnehin, im Debug-Bau der
  /// Lehrkraft auch.
  @visibleForTesting
  static Future<MoodleZugang> fuerTest(
    Protokoll protokoll,
    Uri basis, {
    required String benutzer,
    required String passwort,
    String? schreibvorgaengeOrdner,
    Duration? antwortfrist,
    Duration? langsamAb,
    Timer Function(Duration dauer, void Function() ausloesen)? antwortTimer,
    bool anmeldeseiteVorPruefen = false,
    String? erwarteteInstanzadresse,
  }) async {
    if (!testbetriebAktiv) throw StateError('Testzugang nur im Testbau verfügbar.');
    final instanz = Instanzadresse.ausAnmeldung('$basis', http: true);
    if (basis.scheme != 'http' || basis.host != '127.0.0.1' || instanz == null) {
      throw ArgumentError('Testzugang nur über http://127.0.0.1.');
    }
    final z = MoodleZugang(protokoll, schreibvorgaengeOrdner: schreibvorgaengeOrdner ??
        p.join(Directory.systemTemp.path, 'moocp-test-schreibvorgaenge', '${basis.port}-${Random.secure().nextInt(1 << 32)}'));
    z._testInstanz = true;
    if (antwortfrist != null) z._antwortgrenze = antwortfrist;
    if (langsamAb != null) z._langsamAb = langsamAb;
    if (antwortTimer != null) z._antwortTimer = antwortTimer;
    z._instanz = instanz;
    z._anmeldeseiteGeprueft = !anmeldeseiteVorPruefen;
    z._erwarteteInstanzadresse = erwarteteInstanzadresse == null
        ? null
        : Instanzadresse.ausEingabe(erwarteteInstanzadresse, http: true) ??
            (throw ArgumentError('erwarteteInstanzadresse ist keine Instanzadresse.'));
    z._benutzer = benutzer;
    z._passwort = passwort;
    await z._anmelden();
    return z;
  }

  /// Wie [fuerTest], aber ohne Anmeldung: für die Erkennung der Anmeldeart
  /// ([anmeldeseiteLesen]) gegen ein Fake-Moodle.
  static MoodleZugang fuerTestOhneAnmeldung(Protokoll protokoll, Uri basis, {String? schreibvorgaengeOrdner}) {
    if (!testbetriebAktiv) throw StateError('Testzugang nur im Testbau verfügbar.');
    if (basis.scheme != 'http' || basis.host != '127.0.0.1') {
      throw ArgumentError('Testzugang nur über http://127.0.0.1.');
    }
    return MoodleZugang(protokoll, schreibvorgaengeOrdner: schreibvorgaengeOrdner ?? p.join(Directory.systemTemp.path, 'moocp-test-schreibvorgaenge', 'ohne-anmeldung'))
      .._testInstanz = true
      .._instanz = Instanzadresse.ausEingabe('$basis', http: true)!
      .._anmeldeseiteGeprueft = true;
  }

  /// Der sesskey der Sitzung, mitgelesen aus jeder HTML-Antwort (M.cfg).
  String? _sesskey;

  /// Der sesskey, soweit er schon bekannt ist, ohne eine Anfrage; null sonst.
  /// Nur, um ihn aus einer Antwort an ein Plugin zu entfernen
  /// (plugin/moodle_lesen.dart): Ein Plugin bekommt ihn auf keinem Weg.
  String? get sesskeyBekannt => _sesskey;

  /// Der Name der angemeldeten Lehrkraft, mitgelesen aus der ersten Seite mit
  /// der Anmeldezeile ([lehrkraftNamenIn]); bei „Anmelden als“ beide Namen.
  /// Nur im Arbeitsspeicher, bis zum Abmelden, und nur für die Datenschutzprüfung
  /// der Plugins (E36, plugin/app_adresse.dart): nie in Protokoll, Datei,
  /// `status` oder einer Antwort.
  final Set<String> _lehrkraft = {};

  /// Siehe [_lehrkraft]; leer, solange keine Seite mit der Anmeldezeile
  /// gelesen ist.
  List<String> get lehrkraftNamen => List.unmodifiable(_lehrkraft);

  /// Hörer, die nach einer erfolgreichen Anmeldung benachrichtigt werden
  /// (etwa um Plugins über `notifications/moocp/profil` zu informieren, E42).
  final _anmeldeHoerer = <void Function()>[];

  /// Meldet [h] für jede erfolgreiche Anmeldung an, bis er entfernt wird.
  void anmeldeHoererHinzufuegen(void Function() h) {
    if (!_anmeldeHoerer.contains(h)) _anmeldeHoerer.add(h);
  }

  /// Entfernt einen zuvor angemeldeten Anmelde-Hörer.
  void anmeldeHoererEntfernen(void Function() h) => _anmeldeHoerer.remove(h);

  void _anmeldungMelden() {
    for (final h in List.of(_anmeldeHoerer)) {
      h();
    }
  }

  /// Hörer, die beim endgültigen Abmelden benachrichtigt werden (etwa um
  /// Plugin-Sitzungen dieses Profils sofort zu beenden).
  final _abmeldeHoerer = <void Function()>[];

  /// Meldet [h] für jedes endgültige Abmelden an, bis er entfernt wird.
  void abmeldeHoererHinzufuegen(void Function() h) {
    if (!_abmeldeHoerer.contains(h)) _abmeldeHoerer.add(h);
  }

  /// Entfernt einen zuvor angemeldeten Abmelde-Hörer.
  void abmeldeHoererEntfernen(void Function() h) => _abmeldeHoerer.remove(h);

  /// Angemeldet und die Sitzung gilt. Während eine SSO-Sitzung abgelaufen ist
  /// und die Neuanmeldung der Lehrkraft aussteht, ist es falsch (die
  /// Oberfläche bietet dann die Anmeldung an).
  bool get angemeldet => _angemeldet && _ssoErneuerung == null && !_sitzungWirdGeprueft;

  /// Die Anmeldung besteht, auch während eine SSO-Sitzung abgelaufen ist und die
  /// Neuanmeldung aussteht: Prüfungen von Bindung, Plugin und Vorgängen scheitern
  /// dann nicht sofort, der Aufruf selbst wartet ([_ssoNeuAnmelden]).
  bool get anmeldungBesteht => _angemeldet;

  /// Die SSO-Sitzung ist abgelaufen, die Neuanmeldung steht aus.
  bool get ssoAbgelaufen => _ssoErneuerung != null;

  /// Die Instanzadresse (Schema, Rechner, Port, Basispfad), sobald die
  /// Anmeldeseite unter ihr geprüft ist; vorher null. Ohne Basispfad dieselbe Uri wie ohne E40.
  Uri? get basis => _anmeldeseiteGeprueft ? _instanz?.wurzel : null;

  /// Die Instanzadresse (nach der Prüfung der Anmeldeseite) als [Instanzadresse], zum Bilden und Abbilden von
  /// Adressen; vorher null.
  Instanzadresse? get instanz => _anmeldeseiteGeprueft ? _instanz : null;

  /// What the login page shows of the print preparation script (E44); null
  /// before the login.
  ScriptFinding? _printScript;

  /// The logo of the Moodle site in original resolution, from the same page
  /// as [_printScript]; null if none was seen.
  MoodleLogo? _moodleLogo;

  /// The state of the print preparation on this instance, checked after the
  /// explicit login ([checkPrintPreparation]) and by "Erneut prüfen"; null
  /// while nothing is checked and after logging out.
  ValueListenable<PrintPreparationState?> get printPreparationState => _printState;
  final ValueNotifier<PrintPreparationState?> _printState = ValueNotifier(null);

  /// Whether a check of the print preparation is running.
  ValueListenable<bool> get printPreparationChecking => _printChecking;
  final ValueNotifier<bool> _printChecking = ValueNotifier(false);

  /// Counts the checks and logouts: the result of an overtaken check no longer
  /// counts.
  int _printCheckCounter = 0;

  /// The app reads at most this many bytes of the theme stylesheet.
  static const printStylesheetMaxBytes = 16 * 1024 * 1024;

  /// Checks what is set up of the print preparation on the instance (E44): the
  /// script on the login page and the theme stylesheet. With [rereadLoginPage]
  /// it reads the login page again first (the "Erneut prüfen" button; the
  /// administration may have changed it meanwhile). Even the login page of an
  /// expired session counts: it carries the additional HTML like any page.
  /// Exactly one log line per check, plus the requests themselves. Nothing
  /// happens without a login. Never throws: what cannot be read shows in the
  /// state as "stylesheet not checkable", and a failure of the check itself
  /// goes to the log as its type, without any content.
  Future<void> checkPrintPreparation({bool rereadLoginPage = false}) async {
    if (!_angemeldet || _instanz == null) return;
    final counter = ++_printCheckCounter;
    _printChecking.value = true;
    try {
      if (rereadLoginPage) {
        final r = await _roh('GET', _adresse('/login/index.php'));
        if (counter != _printCheckCounter) return;
        if (r.status != 200) {
          protokoll.eintrag(
            Art.info,
            'Druckaufbereitung nicht geprüft: Moodle antwortet auf die Anmeldeseite mit Status ${r.status}.',
          );
          return;
        }
        _printScript = scriptFindingIn(r.text);
        // Like the stylesheet: the login page of a logged-in session may be a
        // confirmation page without the logo; then the one seen stays.
        _moodleLogo = moodleLogoIn(r.text, _instanz!) ?? _moodleLogo;
        _themeStylesheet = themeStylesheetIn(html_parser.parse(r.text), _instanz!) ?? _themeStylesheet;
      }
      final script = _printScript ?? const ScriptFinding.absent();
      final path = _themeStylesheet;
      final CssCheck css;
      if (path == null || path.contains('?')) {
        css = const CssMissingPath();
      } else {
        css = await _readStylesheet(path);
      }
      if (counter != _printCheckCounter) return;
      final state = evaluate(script, css, printPreparationVersion, moodleLogo: _moodleLogo);
      _printState.value = state;
      protokoll.eintrag(Art.info, logLine(state));
    } on Object catch (e) {
      if (counter == _printCheckCounter) {
        protokoll.eintrag(Art.info, 'Druckaufbereitung nicht geprüft (${e.runtimeType}).');
      }
    } finally {
      if (counter == _printCheckCounter) _printChecking.value = false;
    }
  }

  /// Reads the theme stylesheet [path] (the allowlist lets only this script
  /// through) and looks for the marks of the print preparation in it. Any
  /// failure becomes the reason "not checkable"; the reason holds only a type.
  Future<CssCheck> _readStylesheet(String path) async {
    try {
      final r = await _lesen(_adresse(path), _werkzeuge, hoechstens: printStylesheetMaxBytes);
      if (r.status != 200) return CssUnreadable('Status ${r.status}');
      final finding = cssFindingIn(r.text);
      // Without a cache Moodle is building the stylesheet right now (for
      // instance in the theme's design mode): it may be incomplete.
      if (!finding.present && r.notCacheable) return const CssUnreadable('vorläufiges Stylesheet');
      return CssRead(finding);
    } on AntwortZuGross {
      return const CssUnreadable('Antwort zu groß');
    } on Object catch (e) {
      return CssUnreadable(e.runtimeType.toString());
    }
  }

  /// Loads the Moodle logo [logo] in original resolution for the preview in
  /// the settings, through the allowlist and into the log like every request.
  /// Only a path of [moodleLogoPattern], at most [moodleLogoMaxBytes]. Never
  /// throws: what cannot be loaded comes back as [MoodleLogoUnavailable] with
  /// its reason.
  Future<MoodleLogoCheck> fetchMoodleLogo(MoodleLogo logo) async {
    if (!_angemeldet || _instanz == null) {
      return const MoodleLogoUnavailable('Ohne Anmeldung lädt moocp das Moodle-Logo nicht.');
    }
    if (!RegExp(moodleLogoPattern).hasMatch(logo.path)) {
      return const MoodleLogoUnavailable('Die Adresse ist kein Logo der Moodle-Seite.');
    }
    try {
      final r = await _lesen(_adresse(logo.path), _werkzeuge, hoechstens: moodleLogoMaxBytes);
      if (r.status != 200) {
        return MoodleLogoUnavailable('Moodle liefert das Logo nicht (Status ${r.status}).');
      }
      return checkMoodleLogoImage(r.bytes);
    } on AntwortZuGross {
      return const MoodleLogoUnavailable(
        'Das Logo ist für die Vorschau zu groß (über ${moodleLogoMaxBytes ~/ (1024 * 1024)} MB); moocp zeigt es deshalb nicht an.',
      );
    } on Object catch (e) {
      return MoodleLogoUnavailable('Das Logo ließ sich nicht laden (${e.runtimeType}).');
    }
  }

  /// Pfad des Theme-Stylesheets (/theme/styles.php/…), gesehen auf der
  /// Anmeldeseite ([themeStylesheetIn]); interaktive Elemente binden es ein
  /// (elemente.dart). null: keins gefunden.
  String? get themeStylesheet => _themeStylesheet;
  String? _themeStylesheet;

  // ---------------------------------------------------------------------
  // Anmelden und Abmelden
  // ---------------------------------------------------------------------

  /// Meldet an [adresse] an. Die Adresse wird roh gelesen und um ein `/login`
  /// oder `/login/index.php` am Ende bereinigt ([Instanzadresse.ausAnmeldung]);
  /// sie ist die Instanzadresse. Bevor das Passwort hinausgeht, liest die App
  /// die Anmeldeseite unter ihr ([_anmeldeseiteFuerPasswort]).
  /// [erwarteteInstanzadresse]: Kommt das Passwort aus dem Speicher, die
  /// Instanzadresse, zu der es gehört (anmeldedaten.dart, als Text); ist die
  /// des Profils eine andere, bricht die Anmeldung ab, bevor das Passwort
  /// gesendet ist. Das ist kein Fehlversuch (E7, E40).
  Future<void> anmelden(
    String adresse,
    String benutzer,
    String passwort, {
    String? erwarteteInstanzadresse,
  }) async {
    _anmeldungen++;
    final b = Instanzadresse.ausAnmeldung(adresse);
    if (b == null) throw MoodleFehler(Instanzadresse.inputProblem(adresse)!);
    // Ohne Angaben gar nicht erst fragen: Jeder Fehlversuch zählt bei Moodle
    // gegen die Kontosperre -- und eine bestehende Sitzung ginge verloren.
    if (benutzer.trim().isEmpty || passwort.isEmpty) {
      throw MoodleFehler('Benutzername und Passwort eingeben.');
    }
    // Eine gespeicherte Instanzadresse, die sich nicht lesen lässt, gilt für
    // keine Instanz: Dann geht das gespeicherte Passwort an niemanden.
    final erwartet = erwarteteInstanzadresse == null ? null : Instanzadresse.ausEingabe(erwarteteInstanzadresse);
    if (erwarteteInstanzadresse != null && erwartet == null) throw MoodleFehler(_andereInstanzadresse);
    // Wer jetzt mit Passwort anmeldet, beendet das Warten auf eine SSO-Anmeldung.
    if (_ssoErneuerung != null) abmelden(stillschweigend: true);
    _instanz = b;
    _anmeldeseiteGeprueft = false;
    _erwarteteInstanzadresse = erwartet;
    _benutzer = benutzer.trim();
    _passwort = passwort;
    try {
      await _anmelden();
    } catch (_) {
      abmelden(stillschweigend: true);
      rethrow;
    }
    _anmeldungMelden();
    // Nur nach der ausdrücklichen Anmeldung, nie in [_anmelden]: Das läuft auch
    // bei der stillen Neuanmeldung (E44). Bremst die Anmeldung nicht.
    unawaited(checkPrintPreparation());
  }

  /// Liest die Anmeldeseite der Instanz [adresse] und erkennt, wie man sich
  /// dort anmelden kann (SSO-Knöpfe, Formular, sofortige Weiterleitung),
  /// ohne sich anzumelden. Für den Vorschlag der Anmeldeart beim Eingeben der
  /// Adresse (E41). Läuft über einen eigenen, danach verworfenen Zugang: Eine
  /// laufende Anmeldung oder Sitzung eines Profils (Adresse, Cookies,
  /// sesskey, Stylesheet) bleibt unberührt, auch wenn beides gleichzeitig läuft.
  static Future<Anmeldeseite> anmeldeseitePruefen(Protokoll protokoll, String adresse) =>
      _anmeldeseitePruefen(protokoll, adresse, http: false);

  /// Das Erkennen der Anmeldeseite für das Adressfeld des Anmeldefensters:
  /// [anmeldeseitePruefen] mit eigenem Zugang, nie mit der Sitzung dieses
  /// Zugangs. Eine Methode, damit ein Test-Doppel sie ersetzen kann.
  Future<Anmeldeseite> anmeldeseiteErkennen(String adresse) => anmeldeseitePruefen(protokoll, adresse);

  /// Wie [anmeldeseitePruefen] gegen eine Testinstanz auf http://127.0.0.1.
  @visibleForTesting
  static Future<Anmeldeseite> anmeldeseitePruefenFuerTest(Protokoll protokoll, String adresse) {
    if (!testbetriebAktiv) throw StateError('Testzugang nur im Testbau verfügbar.');
    return _anmeldeseitePruefen(protokoll, adresse, http: true);
  }

  static Future<Anmeldeseite> _anmeldeseitePruefen(Protokoll protokoll, String adresse, {required bool http}) async {
    final z = MoodleZugang(protokoll).._instanz = _ssoInstanz(adresse, http: http);
    return await z.anmeldeseiteLesen();
  }

  /// Die Instanz zu [adresse] für jeden Weg der SSO-Anmeldung (E41): die
  /// Anmeldung im Browser ([ssoAnmelden]) und das Erkennen der Anbieter-Knöpfe
  /// ([anmeldeseitePruefen]). Wie bei der Passwort-Anmeldung ist es die
  /// eingegebene, bereinigte Adresse ([Instanzadresse.ausAnmeldung]); Moodle
  /// wird dafür nicht gefragt (E40).
  static Instanzadresse _ssoInstanz(String adresse, {required bool http}) =>
      Instanzadresse.ausAnmeldung(adresse, http: http) ??
      (throw MoodleFehler(
        Instanzadresse.inputProblem(adresse) ??
            'Die Moodle-Adresse muss mit https:// beginnen und so aussehen, wie Moodle sie im Browser zeigt.',
      ));

  /// Die Anmeldeseite, wenn [r] statt ihrer eine Umleitung ist; sonst null. Das
  /// Ziel dient nur der Einordnung und der Meldung, gefragt wird es nie.
  static Anmeldeseite? _alsWeiterleitung(Antwort r) {
    final ort = r.ort;
    if (r.status < 300 || r.status >= 400 || ort == null) return null;
    final Uri ziel;
    try {
      ziel = r.adresse.resolve(ort);
    } on FormatException {
      return null;
    }
    return Anmeldeseite.ausUmleitung(r.adresse, ziel);
  }

  /// Liest `/login/index.php` der gesetzten Instanz genau einmal, ohne eine
  /// Umleitung zu verfolgen und ohne die Adresse eines Knopfs auf der Seite zu
  /// öffnen. Die Anfrage ist die der Passwort-Anmeldung (erster Schritt), nur
  /// ohne Formular. Nur auf einem Zugang für diesen Zweck aufrufen
  /// ([anmeldeseitePruefen]): Die Antwort setzt Cookies (Gastsitzung) in
  /// dessen Sitzung. Dient nur Vorschlägen und Meldungen (E41).
  Future<Anmeldeseite> anmeldeseiteLesen() async {
    if (_instanz == null) throw NichtAngemeldet();
    final Antwort r;
    try {
      r = await _roh('GET', _adresse('/login/index.php'));
    } on SchutzPruefung {
      throw MoodleNichtErreichbar(_schutzBeiAnmeldung);
    }
    final umgeleitet = _alsWeiterleitung(r);
    final Anmeldeseite seite;
    if (umgeleitet != null) {
      seite = umgeleitet;
      if (!seite.leitetAufSsoWeiter) {
        throw AnmeldeseiteFehler(
          AnmeldeseiteProblem.weiterleitung,
          'Die Anmeldeseite leitet innerhalb von Moodle weiter (Status ${r.status}); die Anmeldeart ist so nicht zu erkennen.',
        );
      }
    } else if (r.status == 200) {
      seite = Anmeldeseite.ausText(r.adresse, r.text);
      // Jede Moodle-Seite trägt `M.cfg`; eine Antwort ohne Formular, ohne
      // Anbieter und ohne `M.cfg` ist die Seite eines anderen Servers.
      if (!seite.hatFormular && !seite.bietetSso && !r.text.contains('M.cfg')) {
        throw AnmeldeseiteFehler(AnmeldeseiteProblem.nichtGefunden, 'Die Antwort ist keine Moodle-Anmeldeseite.');
      }
    } else {
      throw AnmeldeseiteFehler(
        r.status == 404 ? AnmeldeseiteProblem.nichtGefunden : AnmeldeseiteProblem.andere,
        'Die Anmeldeseite antwortet mit Status ${r.status}.',
      );
    }
    // Nur Arten und Zahl: Namen und Adressen der Anbieter gehören nicht ins
    // Protokoll (A4).
    protokoll.eintrag(
      Art.info,
      seite.leitetAufSsoWeiter
          ? 'Anmeldeseite von ${_instanz!.host}: leitet sofort weiter (${seite.weiterleitung!.art.name})'
          : 'Anmeldeseite von ${_instanz!.host}: ${seite.optionen.length} SSO-Knöpfe'
              '${seite.optionen.isEmpty ? '' : ' (${seite.optionen.map((o) => o.art.name).join(', ')})'}'
              ', Anmeldeformular ${seite.hatFormular ? 'da' : 'fehlt'}',
    );
    return seite;
  }

  /// Meldet über den Browser der App an (E41): Der Browser öffnet die
  /// Anmeldeseite von [adresse], die Lehrkraft meldet sich dort an, die App
  /// nimmt die Cookies der Instanz und prüft sie mit einer eigenen Anfrage.
  /// Gelingt das nicht, bleibt nichts zurück; ein zweiter Versuch geschieht
  /// nie von selbst. Ein Passwort gibt es auf diesem Weg nicht.
  Future<void> ssoAnmelden(
    String adresse, {
    required AnmeldeBrowserStarter starter,
    Future<void>? abbruch,
  }) async {
    _ssoInstanzSetzen(_ssoInstanz(adresse, http: false));
    await _ssoDurchfuehren(starter, abbruch);
  }

  /// Setzt die Instanz der SSO-Anmeldung. Eine andere als die, auf deren
  /// Anmeldung Aufrufe warten: Diese Aufrufe warten nicht länger auf sie.
  void _ssoInstanzSetzen(Instanzadresse neu) {
    if (neu == _instanz) return;
    if (_ssoErneuerung != null) abmelden(stillschweigend: true);
    _anmeldeseiteGeprueft = false;
    _instanz = neu;
  }

  /// Wie [ssoAnmelden] gegen die Testinstanz von [fuerTestOhneAnmeldung]. Mit
  /// [adresse] wie [ssoAnmelden] ([_ssoInstanz]), hier mit http; ohne gilt die
  /// Instanz des Testzugangs.
  @visibleForTesting
  Future<void> ssoAnmeldenFuerTest({
    required AnmeldeBrowserStarter starter,
    Future<void>? abbruch,
    Duration frist = ssoFristStandard,
    String? adresse,
  }) async {
    if (!_testInstanz || _instanz == null) {
      throw StateError('Nur für den Testzugang.');
    }
    if (adresse != null) _ssoInstanzSetzen(_ssoInstanz(adresse, http: true));
    await _ssoDurchfuehren(starter, abbruch, frist: frist);
  }

  /// Stellt eine gespeicherte SSO-Sitzung wieder her (E41, #638): Cookies
  /// setzen und mit derselben Prüfung wie nach der Rückkehr aus dem Browser
  /// bestätigen; einer Umleitung folgt die App nicht. Wahr: angemeldet. Falsch:
  /// Die Sitzung gilt eindeutig nicht mehr. Wirft bei einem Ausgang, der nichts
  /// darüber sagt (Netz, Schutzdienst, Serverfehler), und [NichtAngemeldet],
  /// wenn währenddessen abgemeldet oder neu angemeldet wurde. Ein Browser
  /// öffnet sich nie.
  Future<bool> ssoWiederherstellen(String adresse, Map<String, String> cookies) async {
    _ssoInstanzSetzen(_ssoInstanz(adresse, http: _testInstanz));
    abmelden(stillschweigend: true);
    final abmeldungen = _abmeldungen;
    _sitzungWirdGeprueft = true;
    _cookies.addAll(cookies);
    _sso = true;
    try {
      await _ssoPruefen();
    } catch (e) {
      if (abmeldungen != _abmeldungen) throw NichtAngemeldet();
      abmelden(stillschweigend: true);
      if (e is _SitzungNichtAngenommen) return false;
      rethrow;
    } finally {
      _sitzungWirdGeprueft = false;
    }
    if (abmeldungen != _abmeldungen) throw NichtAngemeldet();
    _waechterStarten();
    protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung wiederhergestellt: angemeldet bei ${_instanz!.host}');
    _ssoStandMelden();
    _anmeldungMelden();
    unawaited(checkPrintPreparation());
    return true;
  }

  @visibleForTesting
  void sesskeyVergessenFuerTest() => _sesskey = null;

  Future<void> _ssoDurchfuehren(
    AnmeldeBrowserStarter starter,
    Future<void>? abbruch, {
    Duration frist = ssoFristStandard,
  }) async {
    // Nur Anfang, Ende und Grund; Adressen des Anbieters, Codes und Cookies
    // sieht die App hier nicht und schreibt sie nie ins Protokoll (A4, E11).
    protokoll.eintrag(
      Art.anmeldung,
      'SSO-Anmeldung gestartet (${_instanz!.host})',
    );
    // Läuft schon ein Aufruf in Wartestellung, weil die Sitzung abgelaufen ist,
    // bleibt er in Wartestellung: Er wartet auf genau diese Anmeldung, und ein
    // missglückter Versuch beendet sein Warten nicht.
    final erneuerung = _ssoErneuerung != null;
    abmelden(stillschweigend: true, wartendeBehalten: erneuerung);
    try {
      final cookies = await ssoBrowserAnmelden(
        basis: _instanz!.wurzel,
        starter: starter,
        abbruch: abbruch,
        frist: frist,
      );
      _cookies
        ..clear()
        ..addAll(cookies);
      _sso = true;
      await _ssoPruefen();
      final wartend = _ssoErneuerung;
      _ssoErneuerung = null;
      if (wartend != null && !wartend.isCompleted) wartend.complete();
      _waechterStarten();
      protokoll.eintrag(
        Art.anmeldung,
        'SSO-Anmeldung abgeschlossen: angemeldet bei ${_instanz!.host}',
      );
      // Ohne Haken ist ein Stand von früher damit auch weg.
      ssoAufrechterhaltenAendern(ssoAufrechterhalten);
      _anmeldungMelden();
      unawaited(checkPrintPreparation());
    } on SsoAbgebrochen catch (e) {
      abmelden(stillschweigend: true, wartendeBehalten: erneuerung);
      protokoll.eintrag(
        Art.anmeldung,
        'SSO-Anmeldung abgebrochen (${e.grund.text})',
      );
      rethrow;
    } catch (e) {
      abmelden(stillschweigend: true, wartendeBehalten: erneuerung);
      protokoll.eintrag(
        Art.anmeldung,
        'SSO-Anmeldung fehlgeschlagen (${e is MoodleFehler ? e.meldung : e.runtimeType})',
      );
      rethrow;
    }
  }

  /// Prüft die übernommene Sitzung mit einer eigenen Anfrage: Die Anmeldeseite
  /// zeigt einem Angemeldeten keine Anmeldung, sondern M.cfg mit sesskey und der
  /// Nutzer-ID (größer als 1; 0 ist niemand, 1 der Gast). Fehlt eines davon,
  /// hat Moodle die Sitzung nicht angenommen.
  Future<void> _ssoPruefen() async {
    _angemeldet = true;
    _sesskey = null;
    _eigeneId = null;
    final Antwort r;
    try {
      r = await _roh('GET', _adresse('/login/index.php'));
    } on SchutzPruefung {
      throw MoodleNichtErreichbar(_schutzBeiAnmeldung);
    }
    // Auf dieser Seite: Moodles login/index.php zeigt einem angemeldeten
    // Nutzer, der kein Gast ist, die Bestätigungsseite „Sie sind bereits
    // angemeldet“ mit Status 200 und keine Anmeldung (Kern, login/index.php:
    // `isloggedin() and !isguestuser()`); ein Gast oder niemand bekommt das
    // Formular. Den Namen der Lehrkraft liest die Zugangsschicht dabei wie von
    // jeder Seite in den Arbeitsspeicher, nur für die Namenssperre der Plugins
    // (E36, [_lehrkraft]); er wird nicht angezeigt, protokolliert oder gespeichert.
    if (r.status == 200 &&
        (r.text.contains('name="logintoken"') ||
            RegExp(r'"userId":1\b').hasMatch(r.text))) {
      throw _SitzungNichtAngenommen(
        'Moodle zeigt weiter die Anmeldeseite: Der Browser war nur als Gast bei Moodle angemeldet. '
        'Bitte noch einmal im Browser anmelden und dabei bis auf eine Seite von Moodle warten.',
      );
    }
    if (r.status != 200 || _sesskey == null || _eigeneId == null) {
      const meldung =
          'Moodle hat die Anmeldung nicht bestätigt. Bitte noch einmal im Browser anmelden und '
          'dabei bis auf eine Seite von Moodle warten.';
      // Eine Umleitung heißt abgemeldet (zum Anbieter); alles andere sagt
      // darüber nichts.
      if (r.status >= 300 && r.status < 400) throw _SitzungNichtAngenommen(meldung);
      throw MoodleFehler(meldung);
    }
    _anmeldeseiteGeprueft = true;
    _printScript = scriptFindingIn(r.text);
    _moodleLogo = moodleLogoIn(r.text, _instanz!);
    _themeStylesheet = themeStylesheetIn(html_parser.parse(r.text), _instanz!);
  }

  /// Meldet ab. Eine SSO-Sitzung beendet es auch in Moodle (mit dem sesskey);
  /// dem Ziel der Umleitung folgt es nie, es kann ein Anbieter sein. Kennt die
  /// App den sesskey nicht, bleibt es beim Verwerfen hier. Fehler dabei sind
  /// kein Grund, die Sitzung hier zu behalten.
  Future<void> abmeldenInMoodle() async {
    // Zuerst: Weder der Cookie aus der Abmeldeantwort noch eine gleichzeitige
    // Anfrage darf das Gespeicherte wiederbeleben.
    _sitzungEndet = true;
    ssoStandGeaendert?.call(null);
    // Bei abgelaufener Sitzung gibt es in Moodle nichts mehr abzumelden.
    if (_sso && _angemeldet && _ssoErneuerung == null && _instanz != null) {
      final key = _sesskey;
      if (key != null) {
        try {
          await _roh('GET', _adresse('/login/logout.php?sesskey=$key'));
          protokoll.eintrag(Art.anmeldung, 'In Moodle abgemeldet');
        } catch (e) {
          protokoll.eintrag(
            Art.anmeldung,
            'Abmelden in Moodle nicht möglich (${e.runtimeType})',
          );
        }
      }
    }
    abmelden();
  }

  /// Verwirft Sitzung und Zugangsdaten. Aufrufe, die auf eine neue SSO-Anmeldung
  /// warten, scheitern damit; nur [wartendeBehalten] (der Beginn einer neuen
  /// SSO-Anmeldung, [_ssoDurchfuehren]) lässt sie weiter warten und behält dafür
  /// auch die Anmeldeart.
  void abmelden({bool stillschweigend = false, bool wartendeBehalten = false}) {
    _abmeldungen++;
    _sitzungEndet = false;
    _waechter?.stoppen();
    _waechter = null;
    if (!wartendeBehalten) {
      final wartend = _ssoErneuerung;
      _ssoErneuerung = null;
      if (wartend != null && !wartend.isCompleted) wartend.completeError(NichtAngemeldet());
    }
    _cookies.clear();
    _sesskey = null;
    _eigeneId = null;
    _lehrkraft.clear();
    selbstAngelegt.clear();
    ohneLinkVorherVerborgen.clear();
    unterkapitelVorherVerborgen.clear();
    filterKontexte.clear();
    letterContexts.clear();
    courseBlocks.clear();
    _benutzer = null;
    _passwort = null;
    _erwarteteInstanzadresse = null;
    _sso = wartendeBehalten && _sso;
    _angemeldet = false;
    _printScript = null;
    _moodleLogo = null;
    _printCheckCounter++;
    _printState.value = null;
    _printChecking.value = false;
    _themeStylesheet = null;
    if (!stillschweigend) {
      protokoll.eintrag(Art.anmeldung, 'Abgemeldet, Zugangsdaten verworfen');
    }
    if (!wartendeBehalten) {
      for (final h in List.of(_abmeldeHoerer)) {
        h();
      }
    }
  }

  /// Nur zum Testen der Neuanmeldung: vergisst die Sitzung, behält aber die
  /// Zugangsdaten. Die nächste Anfrage landet auf der Anmeldeseite.
  void sitzungVerwerfen() {
    _cookies.clear();
    _sesskey = null;
    protokoll.eintrag(
      Art.anmeldung,
      'Sitzung verworfen (Test) -- nächste Anfrage meldet neu an',
    );
  }

  /// [gesendet] erfährt Benutzername und Passwort genau so, wie sie im
  /// Anmeldeformular an Moodle gehen ([_neuAnmelden]).
  Future<void> _anmelden({void Function(String benutzer, String passwort)? gesendet}) async {
    if (_benutzer == null || _passwort == null) {
      throw NichtAngemeldet();
    }
    _cookies.clear();
    _sesskey = null;
    _angemeldet = false;

    // Ein gespeichertes Passwort nur an die Instanzadresse, zu der es gehört
    // (E40): Ist die des Profils eine andere, geht es nicht hinaus. Kein
    // Fehlversuch, und es fragt auch nichts an.
    final erwartet = _erwarteteInstanzadresse;
    if (erwartet != null && erwartet != _instanz) throw MoodleFehler(_andereInstanzadresse);

    // 1. Anmeldeseite: setzt das Sitzungs-Cookie und liefert den logintoken.
    //    Beim ersten Mal prüft sie auch, dass unter der Instanzadresse eine
    //    Moodle-Anmeldeseite antwortet (_anmeldeseiteFuerPasswort).
    final erstmals = !_anmeldeseiteGeprueft;
    final Antwort seite;
    try {
      seite = erstmals
          ? await _anmeldeseiteFuerPasswort()
          : await _roh('GET', _adresse('/login/index.php'));
    } on SchutzPruefung {
      // Das Passwort ist noch nicht gesendet: kein Fehlversuch (_neuAnmelden).
      throw MoodleNichtErreichbar(_schutzBeiAnmeldung);
    }
    // Vor dem Senden des Passworts: Leitet die Seite sofort zu einem Anbieter
    // weiter oder gibt es kein Formular, ist die Passwort-Anmeldung hier der
    // falsche Weg -- das sagt die Meldung, statt „fehlt das Formular“ oder
    // eines Fehlers wegen eines fremden Rechners.
    final erkannt = _alsWeiterleitung(seite) ?? Anmeldeseite.ausText(seite.adresse, seite.text);
    if (erstmals) {
      if (!erkannt.hatFormular && !erkannt.bietetSso) _keineAnmeldeseiteMelden('weder Formular noch Anbieter');
      _anmeldeseiteGeprueft = true;
    }
    final doc = html_parser.parse(seite.text);
    final token = doc
        .querySelector('input[name="logintoken"]')
        ?.attributes['value'];
    // Nur ohne Moodle-Formular ist die Passwort-Anmeldung hier aussichtslos.
    // Gibt es eines, geht es mit dem Passwort weiter, auch wenn die Seite
    // zusätzlich Anbieter anbietet; das Protokoll hält den Hinweis fest.
    if (!erkannt.hatFormular && erkannt.bietetSso) {
      protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: die Anmeldeseite hat kein Formular, nur Anbieter');
      throw MoodleFehler(_ssoHinweis(erkannt));
    }
    if (erkannt.bietetSso) {
      protokoll.eintrag(Art.info, 'Die Anmeldeseite bietet auch Anbieter an; die Anmeldung mit Passwort läuft weiter');
    }
    if (token == null) {
      throw MoodleFehler('Auf der Anmeldeseite fehlt das Anmeldeformular.');
    }
    // Die Anmeldeseite ist die einzige ganze Seite, die hier ohnehin geladen
    // wird; nachzusehen kostet keine weitere Anfrage.
    final printScript = scriptFindingIn(seite.text);
    final moodleLogo = moodleLogoIn(seite.text, _instanz!);
    final stylesheet = themeStylesheetIn(doc, _instanz!);

    // 2. Formular senden. Moodle antwortet bei Erfolg mit einer Umleitung auf
    //    /login/index.php?testsession=…, bei Misserfolg wieder auf die
    //    Anmeldeseite ohne testsession.
    final formular = [
      MapEntry('username', _benutzer!),
      MapEntry('password', _passwort!),
      MapEntry('logintoken', token),
      const MapEntry('anchor', ''),
    ];
    gesendet?.call(_benutzer!, _passwort!);
    Antwort r;
    try {
      r = await _roh('POST', _adresse('/login/index.php'), formular: formular);
    } on SchutzPruefung {
      // Antwortet der Schutzdienst, kam die Anfrage nie bei Moodle an: Das
      // Passwort wurde dort nicht geprüft, also auch nicht abgelehnt -- kein
      // Fehlversuch, die Zugangsdaten bleiben (_neuAnmelden).
      throw MoodleNichtErreichbar(_schutzBeiAnmeldung);
    } on MoodleNichtErreichbar catch (e) {
      // Ob das Passwort angekommen und abgelehnt worden ist, weiß hier niemand:
      // zählt wie ein Fehlversuch, nicht wie „nicht erreichbar" (_neuAnmelden).
      throw MoodleFehler(e.meldung);
    }
    // Ab hier ist das Passwort gesendet. Eine Umleitung aus der Instanz
    // hinaus oder eine, die die Prüfung nicht besteht, ist darum kein Fehler
    // wie sonst: Sie zählt wie ein abgelehntes Passwort (E7, [_fehlversuch]),
    // damit ein gespeichertes verworfen und nicht beim nächsten Start noch
    // einmal versucht wird. Gefolgt wird ihr nie. Das gilt für beide
    // Umleitungen, die nach dem POST und die nach testsession.
    String? ziel;
    var testsession = false;
    try {
      ziel = _umleitung(r);
      testsession = ziel != null &&
          _istAnmeldeseite(ziel) &&
          _alsUri(ziel).queryParameters.containsKey('testsession');
    } on MoodleFehler {
      testsession = false;
    } on FormatException {
      // queryParameters dekodiert: prozentkodierte Bytes ohne gültiges UTF-8
      // (`?testsession=%FF`) werfen hier, nicht schon beim Lesen der Adresse.
      testsession = false;
    }
    if (!testsession) _fehlversuch('Anmeldung fehlgeschlagen', erkannt);

    // 3. testsession bestätigt, dass das Cookie ankommt; danach leitet Moodle
    //    auf die Startseite um. Der wird NICHT gefolgt -- das Dashboard
    //    enthält Daten, die hier niemand braucht.
    try {
      r = await _roh('GET', _adresse(ziel!));
    } on SchutzPruefung {
      // Das Passwort ist hier schon angenommen (Moodle hat auf testsession
      // umgeleitet); der Schutzdienst hält nur den letzten Schritt an. Das ist
      // kein Fehlversuch und kein falsches Passwort: nicht erreichbar, die
      // Zugangsdaten bleiben (_neuAnmelden). Die Meldung sagt es anders als
      // bei den ersten beiden Schritten, wo das Passwort noch nicht geprüft ist.
      throw MoodleNichtErreichbar(_schutzBeimLetztenSchritt);
    } on AnfrageGesperrt {
      // Die Prüfung vor dem Senden lehnt das Ziel von testsession ab.
      _fehlversuch('Anmeldung fehlgeschlagen (Umleitung nicht geprüft)', erkannt);
    }
    final String? weiter;
    try {
      weiter = _umleitung(r);
    } on MoodleFehler {
      _fehlversuch('Anmeldung fehlgeschlagen (Umleitung außerhalb der Instanz)', erkannt);
    }
    if (weiter == null || _istAnmeldeseite(weiter)) {
      protokoll.eintrag(
        Art.anmeldung,
        'Anmeldung fehlgeschlagen (Sitzung nicht bestätigt)',
      );
      throw MoodleFehler(
        'Anmeldung fehlgeschlagen: Moodle hat die Sitzung nicht bestätigt.',
      );
    }
    _angemeldet = true;
    protokoll.eintrag(Art.anmeldung, 'Angemeldet bei ${_instanz!.host}');
    _printScript = printScript;
    _moodleLogo = moodleLogo;
    _themeStylesheet = stylesheet;
  }

  /// Ein Fehlversuch nach gesendetem Passwort (E7): wie ein abgelehntes
  /// Passwort, damit ein gespeichertes verworfen wird ([_anmelden]).
  /// Bietet die Anmeldeseite auch SSO an ([erkannt]), sagt die Meldung,
  /// wohin, wer kein Moodle-Passwort hat ([_ssoZusatz], E41).
  Never _fehlversuch(String zeile, Anmeldeseite erkannt) {
    protokoll.eintrag(Art.anmeldung, zeile);
    throw MoodleAnmeldungAbgelehnt(
      'Anmeldung fehlgeschlagen. Benutzername oder Passwort prüfen.'
      '${erkannt.bietetSso ? ' ${_ssoZusatz(erkannt)}' : ''}',
    );
  }

  /// Der Hinweis, wenn die Anmeldeseite SSO anbietet und ein Passwort nicht
  /// ankam oder nicht reichte. Nennt nur, was die Lehrkraft auf der Seite
  /// ohnehin sieht (die Namen der Knöpfe), nie eine Adresse.
  static String _ssoZusatz(Anmeldeseite a) {
    final namen = a.optionen.map((o) => '„${o.name}“').join(', ');
    return a.optionen.isEmpty
        ? 'Diese Moodle-Seite meldet über einen Anbieter an: Dann den Browser-Knopf unter „Anmelden“ verwenden.'
        : 'Diese Moodle-Seite bietet auch die Anmeldung über $namen an. Wer kein Moodle-Passwort hat, '
            'verwendet den Browser-Knopf unter „Anmelden“.';
  }

  static String _ssoHinweis(Anmeldeseite a) => a.leitetAufSsoWeiter
      ? 'Die Anmeldeseite leitet zu einem anderen Rechner weiter – meist ein Anbieter für die SSO-Anmeldung. '
          'Mit Benutzername und Passwort in der App ist hier keine Anmeldung möglich; '
          'den Browser-Knopf darunter verwenden.'
      : 'Diese Moodle-Instanz hat auf der Anmeldeseite kein Formular für Benutzername und Passwort, '
          'nur ${a.optionen.map((o) => '„${o.name}“').join(', ')}. Den Browser-Knopf darunter verwenden.';

  /// Die Anmeldeseite beim ersten Anmelden mit Passwort (E40): genau eine
  /// Anfrage, `GET <Instanzadresse>/login/index.php`, ohne Zugangsdaten und ohne
  /// einer Umleitung zu folgen. Die Instanzadresse ist die eingegebene,
  /// bereinigte Adresse ([Instanzadresse.ausAnmeldung]); die App rät keinen
  /// Ordner darüber und geht nach keiner Antwort, auch nach einem 404 nicht,
  /// zu einer anderen Adresse. Gilt nur eine Antwort mit Status 200, `text/html`
  /// und Moodle-Anmeldeformular oder Anbieter-Auswahl ([Anmeldeseite]); den
  /// Inhalt prüft [_anmelden] mit der Seite, die es ohnehin liest.
  /// Leitet die Seite sofort zu einem Anbieter weiter, sagt es der Hinweis auf
  /// die Anmeldung im Browser; leitet sie sonst um (Alias, `www.`, http zu
  /// https), sagt die Meldung, die Adresse so einzugeben, wie Moodle sie im
  /// Browser zeigt. Jedes Scheitern bricht ab, bevor das Passwort gesendet ist,
  /// als [MoodleFehler], kein Fehlversuch (E7).
  Future<Antwort> _anmeldeseiteFuerPasswort() async {
    final seite = await _roh('GET', _adresse('/login/index.php'));
    final umgeleitet = _alsWeiterleitung(seite);
    if (umgeleitet != null && umgeleitet.leitetAufSsoWeiter) {
      protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: die Anmeldeseite leitet zu einem Anbieter weiter');
      throw MoodleFehler(_ssoHinweis(umgeleitet));
    }
    if (seite.status >= 300 && seite.status < 400) {
      protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: die Anmeldeseite leitet auf eine andere Adresse um');
      throw MoodleFehler(_anmeldeseiteLeitetUm);
    }
    if (seite.status == 429 || (seite.status >= 500 && seite.status < 600)) {
      protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: Anmeldeseite antwortet mit Status ${seite.status}');
      throw MoodleFehler(_moodleAntwortetNichtRichtig(seite.status));
    }
    if (seite.status != 200) {
      _keineAnmeldeseiteMelden('Status ${seite.status}');
    }
    if (seite.inhaltstyp != 'text/html') {
      _keineAnmeldeseiteMelden('kein HTML');
    }
    return seite;
  }

  Never _keineAnmeldeseiteMelden(String grund) {
    protokoll.eintrag(Art.anmeldung, 'Anmeldung mit Passwort nicht möglich: keine Anmeldeseite unter der Instanzadresse ($grund)');
    throw MoodleFehler(_keineAnmeldeseite);
  }

  static String _moodleAntwortetNichtRichtig(int status) =>
      'Moodle antwortet gerade nicht richtig (Status $status). Später noch einmal versuchen; die Adresse ist vermutlich in Ordnung.';

  static const _andereInstanzadresse =
      'Die Moodle-Adresse des Profils ist eine andere als die, zu der das gespeicherte Passwort gehört. '
      'Das Passwort wurde nicht gesendet; bitte in der App von Hand anmelden.';

  static const _keineAnmeldeseite =
      'Unter dieser Adresse antwortet kein Moodle (keine Anmeldeseite gefunden). Die Adresse so '
      'eingeben, wie Moodle sie im Browser zeigt, zum Beispiel https://moodle.schule.example.';

  static const _anmeldeseiteLeitetUm =
      'Moodle leitet auf eine andere Adresse um. Die Adresse so eingeben, wie Moodle sie im Browser zeigt '
      '(Rechner, Ordner und https), zum Beispiel https://moodle.schule.example. Es wurde kein Passwort gesendet.';

  static const _schutzBeiAnmeldung =
      'Der Schutzdienst vor Moodle lässt die App gerade nicht zur Anmeldung. '
      'Das Passwort ist nicht geprüft worden. Später noch einmal versuchen.';

  static const _schutzBeimLetztenSchritt =
      'Der Schutzdienst vor Moodle hat den letzten Schritt der Anmeldung angehalten. '
      'Das Passwort ist angenommen worden, die Anmeldung aber nicht abgeschlossen. '
      'Später noch einmal versuchen.';

  /// Genau eine Neuanmeldung, auch wenn mehrere Anfragen gleichzeitig
  /// merken, dass die Sitzung weg ist.
  Future<void> _neuAnmelden({Future<void>? abbruch}) async {
    // Die einzige Stelle, an der sich entscheidet, wie eine abgelaufene
    // Sitzung erneuert wird: mit dem Passwort, still und genau einmal (unten),
    // oder, ohne Passwort, nur durch die Lehrkraft im Browser (E41).
    if (_sso) return _ssoNeuAnmelden(abbruch);
    final laufend = _anmeldungLaeuft;
    if (laufend != null) return laufend.future;
    final c = Completer<void>();
    _anmeldungLaeuft = c;
    // Was diese Neuanmeldung wirklich sendet, im Moment des Sendens
    // festhalten: Meldet sich die Lehrkraft währenddessen neu an, gehört eine
    // Ablehnung trotzdem zu genau diesem Paar ([neuanmeldungAbgelehnt]).
    String? gesendetBenutzer;
    String? gesendetPasswort;
    final gesendetInstanz = _instanz?.anzeige;
    try {
      protokoll.eintrag(Art.anmeldung, 'Sitzung abgelaufen -- melde neu an');
      await _anmelden(
        gesendet: (benutzer, passwort) {
          gesendetBenutzer = benutzer;
          gesendetPasswort = passwort;
        },
      );
      c.complete();
    } on MoodleNichtErreichbar catch (e) {
      // Das Passwort ist nicht gesendet (_anmelden): Die Zugangsdaten bleiben,
      // die App gilt weiter als angemeldet, und die nächste Anfrage meldet
      // neu an.
      _angemeldet = true;
      protokoll.eintrag(
        Art.anmeldung,
        'Neuanmeldung: Moodle nicht erreichbar -- die nächste Anfrage versucht es wieder',
      );
      c.completeError(e);
    } on MoodleAnmeldungAbgelehnt {
      // Moodle hat das Passwort abgelehnt (inzwischen geändert): wie unten,
      // und die Oberfläche verwirft das gespeicherte, wenn es noch dieses ist
      // ([neuanmeldungAbgelehnt]), mit genau dem gesendeten Paar, auch wenn
      // eine andere Anmeldung inzwischen andere Werte gesetzt hat. Verwerfen
      // trifft nur, was noch genau so gespeichert ist.
      final benutzer = gesendetBenutzer;
      final passwort = gesendetPasswort;
      final instanzadresse = gesendetInstanz;
      abmelden(stillschweigend: true);
      protokoll.eintrag(
        Art.anmeldung,
        'Neuanmeldung fehlgeschlagen -- Zugangsdaten verworfen',
      );
      final melden = neuanmeldungAbgelehnt;
      if (melden != null && benutzer != null && passwort != null && instanzadresse != null) {
        try {
          await melden(benutzer, passwort, instanzadresse);
        } catch (e) {
          // Nur der Typ; die Oberfläche hat es selbst protokolliert. Die
          // Neuanmeldung endet trotzdem für alle, die auf sie warten.
          protokoll.eintrag(Art.fehler, 'Gespeichertes Passwort nicht geprüft (${e.runtimeType})');
        }
      }
      c.completeError(
        MoodleFehler(
          'Sitzung abgelaufen und Neuanmeldung fehlgeschlagen. Bitte in der App neu anmelden.',
        ),
      );
    } catch (e) {
      // Keine zweite Chance: Zugangsdaten verwerfen, damit kein Konto
      // durch wiederholte Fehlversuche gesperrt wird.
      abmelden(stillschweigend: true);
      protokoll.eintrag(
        Art.anmeldung,
        'Neuanmeldung fehlgeschlagen -- Zugangsdaten verworfen',
      );
      c.completeError(
        MoodleFehler(
          'Sitzung abgelaufen und Neuanmeldung fehlgeschlagen. Bitte in der App neu anmelden.',
        ),
      );
    } finally {
      _anmeldungLaeuft = null;
    }
    return c.future;
  }

  /// Die SSO-Sitzung ist weg. Es gibt kein Passwort für eine stille
  /// Neuanmeldung; die Oberfläche bittet die Lehrkraft, sich im Browser neu
  /// anzumelden ([ssoAbgelaufenHinweis]), und jeder Aufruf, der die Sitzung
  /// braucht, wartet höchstens [ssoWartefrist] darauf. Ein Browser öffnet sich
  /// nie von selbst.
  Future<void> _ssoNeuAnmelden(Future<void>? abbruch) async {
    _ssoAbgelaufenMelden(_ssoAblaufGrund);
    final wartend = _ssoErneuerung;
    if (wartend == null) throw SsoSitzungAbgelaufen();
    // Ohne eigenen Abbruch gilt der des Werkzeugaufrufs: Wartet der Client
    // nicht mehr, endet auch dieses Warten, wo immer es begann.
    abbruch ??= Freigaben.abbruchImAufruf;
    final frist = Completer<void>();
    final timer = timerFabrik(ssoWartefrist, () {
      if (!frist.isCompleted) frist.complete();
    });
    try {
      final ende = await Future.any<String>([
        wartend.future.then((_) => 'neu'),
        frist.future.then((_) => 'frist'),
        if (abbruch != null) abbruch.then((_) => 'abbruch'),
      ]);
      if (ende == 'frist') {
        protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung abgelaufen: keine neue Anmeldung binnen fünf Minuten');
        throw SsoSitzungAbgelaufen.nachWarten();
      }
      if (ende == 'abbruch') throw MoodleAbgebrochen();
    } finally {
      timer.cancel();
    }
  }

  /// Merkt den Ablauf der SSO-Sitzung, einmal je Ablauf, und sagt es der
  /// Oberfläche. Die Sitzung gilt von da an als nicht angemeldet
  /// ([angemeldet]), bis die Lehrkraft sich neu angemeldet oder abgemeldet hat.
  void _ssoAbgelaufenMelden(String grund) {
    if (!_sso) return;
    var c = _ssoErneuerung;
    if (c == null) {
      // Beim Abmelden scheitert das Warten auch dann, wenn niemand wartet.
      c = Completer<void>()..future.ignore();
      _ssoErneuerung = c;
      _waechter?.stoppen();
      ssoStandGeaendert?.call(null);
      protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung abgelaufen -- neue Anmeldung im Browser nötig');
    } else if (_hinweisOffen) {
      return;
    }
    final hinweis = ssoAbgelaufenHinweis;
    if (hinweis == null) return;
    // Der Fehler beim Abmelden kommt bei den Wartenden an, nicht beim Hinweis.
    final erledigt = c.future.then<void>((_) {}, onError: (_) {});
    _hinweisOffen = true;
    hinweis(grund, erledigt).whenComplete(() => _hinweisOffen = false);
  }

  /// Startet den Wächter dieser SSO-Sitzung: Moodles Restzeit, Verlängern,
  /// Warnen (sitzungs_waechter.dart).
  void _waechterStarten() {
    _waechter?.stoppen();
    _waechter = SitzungsWaechter(_SsoQuelle(this), timer: (d, f) => timerFabrik(d, f))..starten();
  }

  void _pruefeAngemeldet() {
    if (_instanz == null || (_passwort == null && !_sso)) throw NichtAngemeldet();
  }

  // ---------------------------------------------------------------------
  // Lesen
  // ---------------------------------------------------------------------

  /// Liest eine Adresse mit der Sitzung. Landet die Anfrage auf der
  /// Anmeldeseite, wird einmal neu angemeldet und wiederholt.
  ///
  /// [abbruch]: Erfüllt es sich, schließt die App die laufende Anfrage und
  /// bricht mit [MoodleAbgebrochen] ab, statt bis zur Zeitgrenze zu warten.
  Future<Antwort> lesen(String pfadMitQuery, {Future<void>? abbruch}) async {
    _pruefeAngemeldet();
    return _lesen(_adresse(pfadMitQuery), _werkzeuge, abbruch: abbruch);
  }

  /// Liest [uri] wie [lesen], für [aufrufer]: Die Adresse und jedes
  /// Umleitungsziel prüft dessen Listen, und die Protokollzeilen nennt er. Mehr
  /// als [hoechstens] Bytes liest es nicht ([AntwortZuGross]). Eine abgelaufene
  /// Sitzung meldet die App selbst neu an, genau einmal, wie bei [lesen].
  Future<Antwort> lesenAls(Aufrufer aufrufer, Uri uri, {int? hoechstens}) async {
    _pruefeAngemeldet();
    return _lesen(_ausUri(uri), aufrufer, hoechstens: hoechstens);
  }

  Future<Antwort> _lesen(String adresse, Aufrufer aufrufer, {int? hoechstens, Future<void>? abbruch}) async {
    var r = await _mitUmleitungen(adresse, aufrufer, hoechstens, abbruch);
    if (_istAnmeldeseite(r.pfad)) {
      await _neuAnmelden(abbruch: abbruch);
      r = await _mitUmleitungen(adresse, aufrufer, hoechstens, abbruch);
      if (_istAnmeldeseite(r.pfad)) {
        throw MoodleFehler(
          'Nach der Neuanmeldung landet die Anfrage wieder auf der Anmeldeseite.',
        );
      }
    }
    return r;
  }

  /// Der sesskey der Sitzung. Steht er noch nicht fest, liefert ihn die
  /// Anmeldeseite: Angemeldeten zeigt sie nur „Sie sind bereits angemeldet"
  /// -- ohne Blöcke, ohne Kursdaten.
  Future<String> sesskey() async {
    _pruefeAngemeldet();
    final bekannt = _sesskey;
    if (bekannt != null) return bekannt;
    if (_sso) {
      // Ohne bekannten sesskey ist die SSO-Sitzung nicht mehr zu gebrauchen:
      // Die Anmeldeseite würde zu einem Anbieter weiterleiten.
      await _neuAnmelden();
      final neu = _sesskey;
      if (neu != null) return neu;
      _ssoAbgelaufenMelden(_ssoAblaufGrund);
      throw MoodleFehler('Sitzung abgelaufen, in moocp neu anmelden');
    }
    for (var versuch = 0; versuch < 2; versuch++) {
      final r = await _roh('GET', _adresse('/login/index.php'));
      final ziel = _umleitung(r);
      if (ziel != null && !_istAnmeldeseite(ziel)) {
        throw MoodleFehler('Der sesskey der Sitzung ist nicht zu ermitteln (Weiterleitung auf ${Uri.parse(ziel).path}).');
      }
      if (ziel != null || r.text.contains('name="logintoken"')) {
        if (versuch == 0) {
          try {
            await _neuAnmelden();
            continue;
          } on MoodleNichtErreichbar {
            rethrow;
          } on MoodleFehler {
            throw MoodleFehler('Sitzung abgelaufen, in moocp neu anmelden');
          }
        }
        abmelden(stillschweigend: true);
        throw MoodleFehler('Sitzung abgelaufen, in moocp neu anmelden');
      }
      final s = _sesskey;
      if (s != null) return s;
      break;
    }
    throw MoodleFehler('Der sesskey der Sitzung ist nicht zu ermitteln.');
  }

  /// Liest die eigene Nutzer-ID aus M.cfg der Anmeldeseite nach.
  Future<void> eigeneIdErmitteln() async {
    _sesskey = null;
    await sesskey();
  }

  /// Ruft einen Moodle-AJAX-Dienst auf (lib/ajax/service.php) und gibt das
  /// Ergebnis zurück. Nur Dienste aus [dienste]. Bei abgelaufener Sitzung
  /// einmal neu anmelden und wiederholen, außer mit `wiederanmelden: false`
  /// (der Wächter der SSO-Sitzung will den Ablauf erfahren, nicht warten).
  Future<Object?> dienst(String name, Map<String, Object?> args, {Future<void>? abbruch}) =>
      _dienst(name, args, abbruch: abbruch);

  // The requests that find out what the instance offers (E47) run beside the
  // teacher's work. None of them logs in again, ends the session or repeats:
  // whatever goes wrong only means "unknown".

  /// The own courses, for [meineKurse] during that search.
  Future<Object?> probeCourses(Map<String, Object?> args) =>
      _probeService('core_course_get_enrolled_courses_by_timeline_classification', args);

  /// The courses visited last, for [zuletztBesucht] during that search.
  Future<Object?> probeRecentCourses(Map<String, Object?> args) async {
    _pruefeAngemeldet();
    if (_eigeneId == null && !_sso) await _roh('GET', _adresse('/login/index.php'));
    if (_eigeneId == null) throw MoodleFehler('core_course_get_recent_courses: ohne eigene Nummer.');
    return _probeService('core_course_get_recent_courses', {'userid': _eigeneId, ...args});
  }

  /// A service during that search. [sesskey] would log in again, or log out,
  /// if the login page shows no session, so the key is fetched here.
  Future<Object?> _probeService(String name, Map<String, Object?> args) async {
    _pruefeAngemeldet();
    if (_sesskey == null && !_sso) await _roh('GET', _adresse('/login/index.php'));
    if (_sesskey == null) throw MoodleFehler('$name: ohne sesskey.');
    return _dienst(name, args, wiederanmelden: false);
  }

  /// Reads [uri] for [caller] during that search; the login page is an error.
  Future<Antwort> probeRead(Uri uri, {Aufrufer? caller}) async {
    _pruefeAngemeldet();
    final r = await _mitUmleitungen(_ausUri(uri), caller ?? _werkzeuge, null, null);
    if (_istAnmeldeseite(r.pfad)) throw MoodleFehler('Sitzung abgelaufen.');
    return r;
  }

  /// The activity chooser of [course] (E47). Without a new login: a course
  /// that refuses the account must not end or renew the session.
  Future<Object?> contentItems(int course) =>
      _probeService('core_course_get_course_content_items', {'courseid': course});

  Future<Object?> _dienst(
    String name,
    Map<String, Object?> args, {
    Future<void>? abbruch,
    bool wiederanmelden = true,
    Aufrufer? aufrufer,
  }) async {
    for (var versuch = 0; versuch < 2; versuch++) {
      final key = await sesskey();
      final rumpf = jsonEncode([
        {'index': 0, 'methodname': name, 'args': args},
      ]);
      // Moodle verlängert die Sitzung bei jeder Anfrage, auch bei der Frage nach
      // der Restzeit selbst; `nosessionupdate` (so senden es Moodles Seiten)
      // verhindert das. Ohne den Parameter käme nie die Vorwarnung, und die
      // Sitzung liefe ohne den Haken „aufrechterhalten“ weiter.
      final ohneVerlaengern = name == _restzeitDienst ? '&nosessionupdate=true' : '';
      final r = await _roh(
        'POST',
        _adresse('/lib/ajax/service.php?sesskey=$key&info=$name$ohneVerlaengern'),
        rumpf: rumpf,
        abbruch: abbruch,
        aufrufer: aufrufer,
      );
      if (!wiederanmelden) {
        // Statt der JSON-Antwort schickt Moodle eine abgelaufene Sitzung auch
        // auf die Anmeldeseite.
        final ziel = _umleitung(r);
        if (ziel != null && _istAnmeldeseite(ziel)) throw SsoSitzungAbgelaufen();
      } else if (_sso) {
        // Ein Dienst kann schreiben (ein Aufruf mit Wirkung): Unter SSO wartet
        // und wiederholt er nie, die Lehrkraft bekommt die Bitte (E41, E37).
        final ziel = _umleitung(r);
        if (ziel != null && _istAnmeldeseite(ziel)) {
          _ssoAbgelaufenMelden(_ssoAblaufGrund);
          throw SsoSitzungAbgelaufen();
        }
      }
      if (r.status == 403) throw DienstVerboten(name);
      // Bei einem Serverfehler kann Moodle schon geschrieben haben (E37).
      // Der JSON-Inhalt darf weder Erfolg noch eine Wiederholung auslösen.
      if (r.status >= 500) throw MoodleFehler('$name: HTTP ${r.status}.');
      Object? j;
      try {
        j = jsonDecode(r.text);
      } catch (_) {
        throw MoodleFehler('$name: keine JSON-Antwort (HTTP ${r.status}).');
      }
      final eintrag = j is List && j.isNotEmpty && j.first is Map ? j.first as Map : null;
      final fehler = eintrag?['error'] == true && eintrag?['exception'] is Map
          ? eintrag!['exception'] as Map
          : j is Map && j['error'] != null
          ? j
          : null;
      if (fehler == null && eintrag != null && eintrag['error'] != true) {
        if (name == 'mod_forum_add_discussion_post') {
          // The write response exports only the newly created post, including
          // author metadata. Keep only the fields needed for its verdict.
          final data = eintrag['data'];
          final post = data is Map ? data['post'] : null;
          return <String, Object?>{
            'postid': data is Map ? data['postid'] : null,
            if (post is Map) 'post': _postOnly(post),
          };
        }
        if (name == _ownPostsService) {
          // Keep the own posts only, before anything else sees the answer.
          final data = eintrag['data'];
          final discussions = data is Map ? data['discussions'] : null;
          if (discussions is! List) throw MoodleFehler('$name: unerwartete Antwort.');
          final own = <Map<String, Object?>>[];
          for (final discussion in discussions) {
            final posts = discussion is Map ? discussion['posts'] : null;
            final mine = posts is Map ? posts['userposts'] : null;
            if (mine is! List) throw MoodleFehler('$name: unerwartete Antwort.');
            own.addAll([for (final post in mine) if (post is Map) _postOnly(post)]);
          }
          return own;
        }
        if (_badgeServices.contains(name)) {
          // The answer names the number of awards (and messages with numbers):
          // only the codes of the warnings leave this method.
          final data = eintrag['data'];
          final warnings = data is Map ? data['warnings'] : null;
          if (warnings is! List) throw MoodleFehler('$name: unerwartete Antwort.');
          return <String>[
            for (final w in warnings)
              if (w is Map) '${w['warningcode']}',
          ];
        }
        return eintrag['data'];
      }
      final code = fehler?['errorcode'] is String ? fehler!['errorcode'] as String : null;
      if (versuch == 0 &&
          const {
            'servicerequireslogin',
            'requireloginerror',
            'invalidsesskey',
          }.contains(code)) {
        if (!wiederanmelden) throw SsoSitzungAbgelaufen();
        if (_sso) {
          _ssoAbgelaufenMelden(_ssoAblaufGrund);
          throw SsoSitzungAbgelaufen();
        }
        _sesskey = null;
        await _neuAnmelden(abbruch: abbruch);
        continue;
      }
      // Auch nach der einen Neuanmeldung kein Zugang: kein Sitzungsproblem,
      // sondern ein Recht, das diesem Konto fehlt (siehe kontoHinweis).
      final zugang = const {'requireloginerror', 'nopermissions', 'requirecapability'}.contains(code)
          ? ' Moodle verweigert dem in moocp angemeldeten Konto den Zugriff. $kontoHinweis'
          : '';
      if (name == 'mod_forum_add_discussion_post') {
        // An exception can contain names or server-side content. Also an error
        // after insertion is possible: leave the outcome unknown (E37).
        throw MoodleFehler('Moodle hat die Forumsantwort nicht bestätigt (HTTP ${r.status}).', dienstFehlercode: code);
      }
      if (_badgeServices.contains(name)) {
        // The text of an exception can carry server-side content.
        throw MoodleFehler('Moodle hat das Schalten des Badges nicht bestätigt (HTTP ${r.status}'
            '${code == null ? '' : ', Fehlercode $code'}).$zugang', dienstFehlercode: code);
      }
      throw MoodleFehler('$name abgelehnt: ${fehler?['message'] ?? r.text}$zugang', dienstFehlercode: code);
    }
    throw MoodleFehler('$name: Sitzung nicht wiederherzustellen.');
  }

  // ---------------------------------------------------------------------
  // Schreiben
  // ---------------------------------------------------------------------

  /// Sendet ein Formular (application/x-www-form-urlencoded). Folgt keiner
  /// Umleitung -- die Antwort samt Location-Kopf geht an den Aufrufer.
  /// Landet es auf der Anmeldeseite: neu anmelden und SitzungAbgelaufen
  /// werfen; der Aufrufer baut den Vorgang neu auf.
  Future<Antwort> senden(String pfad, Felder formular) async {
    _pruefeAngemeldet();
    final r = await _roh('POST', _adresse(pfad), formular: formular);
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// Sendet ein Formular wie [senden], für [aufrufer] (ein Plugin, das über
  /// eine Zusatzadresse schreibt, plugin/moodle_schreiben.dart): Dessen Listen
  /// prüfen die Adresse, seine Zeile steht im Protokoll, und mehr als
  /// [hoechstens] Bytes Antwort liest es nicht. Folgt keiner Umleitung und
  /// wiederholt nichts: Ob ein Formular angekommen ist, weiß nach einem Fehler
  /// niemand. Landet es auf der Anmeldeseite, meldet die App neu an und wirft
  /// [SitzungAbgelaufen]; gesendet wird dann nichts mehr.
  Future<Antwort> sendenAls(Aufrufer aufrufer, Uri uri, Felder formular, {int? hoechstens}) async {
    _pruefeAngemeldet();
    final r = await _roh('POST', _ausUri(uri), formular: formular, aufrufer: aufrufer, hoechstens: hoechstens);
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// Ruft eine Adresse per GET auf, ohne Umleitungen zu folgen: für Aktionen,
  /// die Moodle als Link mit sesskey anbietet und nach denen es auf eine
  /// Ansichtsseite umleitet (etwa Buchkapitel löschen). Der Umleitung zu
  /// folgen hieße, eine Seite abzurufen, die niemand braucht.
  Future<Antwort> aufrufen(String pfadMitQuery) async {
    _pruefeAngemeldet();
    final r = await _roh('GET', _adresse(pfadMitQuery));
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// Wie [aufrufen], für [aufrufer]: Dessen Listen prüfen die Adresse.
  Future<Antwort> aufrufenAls(Aufrufer aufrufer, Uri uri) async {
    _pruefeAngemeldet();
    final r = await _roh('GET', _ausUri(uri), aufrufer: aufrufer);
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// Lädt eine Datei hoch (multipart/form-data). Eine Sicherungsdatei (.mbz) darf
  /// nur die Wiederherstellung hochladen ([sicherung]: true), und dann muss es auch
  /// eine sein: Sonst hinge der allgemeine Upload eine Sicherung an eine Aktivität,
  /// an der Prüfung des Archivs vorbei. Die Positivliste sieht das Ziel nicht.
  Future<Antwort> hochladen(
    String pfadMitQuery,
    Felder felder,
    Anhang datei, {
    bool sicherung = false,
  }) async {
    final istSicherung = datei.dateiname.toLowerCase().endsWith('.mbz');
    if (istSicherung != sicherung) {
      throw MoodleFehler(istSicherung
          ? 'Eine Sicherungsdatei (.mbz) lädt nur die Wiederherstellung hoch, nach der Prüfung des Archivs; '
              'an eine Aktivität gehört sie nicht. Nichts gesendet.'
          : 'Als Sicherung hochgeladen wird nur eine .mbz-Datei. Nichts gesendet.');
    }
    _pruefeAngemeldet();
    final r = await _roh(
      'POST',
      _adresse(pfadMitQuery),
      formular: felder,
      anhang: datei,
    );
    await _pruefeSitzungNachSchreiben(r);
    return r;
  }

  /// Downloads a backup file (path with `?forcedownload=1`) as a stream to
  /// [ziel]. It is written to `<ziel>.teil` first and renamed only when the
  /// response has ended properly: with an announced size, the bytes received
  /// must match it; without one, the file is taken only from a chunked
  /// response, whose end mark shows that the connection was not cut off. That
  /// does not prove that the server sent the whole file; the caller checks the
  /// archive (`archivPruefen`). On every error the part file is removed. An
  /// existing file is never overwritten. Returns the number of bytes. It loads
  /// no more than [maxBytes]: an announced size is checked before loading, and
  /// every piece counts while loading, so that a file delivering more than
  /// announced cannot fill the disk ([DownloadZuGross]).
  ///
  Future<int> herunterladen(String pfadMitQuery, File ziel, {int maxBytes = archivGrenzeStandard}) async {
    _pruefeAngemeldet();
    return _herunterladen(_adresse(pfadMitQuery), ziel, maxBytes, _werkzeuge, null);
  }

  /// Wie [herunterladen], für [aufrufer] (ein Plugin, plugin/moodle_lesen.dart):
  /// Dessen Listen prüfen die Adresse, und seine Zeile steht im Protokoll.
  /// Erfüllt sich [abbruch], hört das Laden beim nächsten Stück auf, und der
  /// Teil verschwindet. Mit [groesseNoetig] false nimmt es auch eine Datei
  /// ohne angekündigte Größe an (ein Skript, das eine Datei erzeugt, nennt
  /// sie oft nicht); [maxBytes] zählt dann beim Laden mit. Mit
  /// [umleitungenFolgen] folgt es Umleitungen, höchstens
  /// [umleitungenHoechstens], und prüft jedes Ziel vor dem Senden mit den
  /// Listen des [aufrufer], wie die Adresse selbst; ein Ziel, das sie nicht
  /// zulassen, oder die Anmeldeseite beendet den Download als Fehler, bevor
  /// etwas abgelegt ist. Ohne folgt es keiner, wie [herunterladen].
  Future<int> herunterladenAls(
    Aufrufer aufrufer,
    Uri uri,
    File ziel, {
    int maxBytes = archivGrenzeStandard,
    Future<void>? abbruch,
    bool groesseNoetig = true,
    bool umleitungenFolgen = false,
  }) async {
    _pruefeAngemeldet();
    return _herunterladen(
      _ausUri(uri),
      ziel,
      maxBytes,
      aufrufer,
      abbruch,
      groesseNoetig: groesseNoetig,
      umleitungen: umleitungenFolgen ? umleitungenHoechstens : 0,
    );
  }

  /// Wie vielen Umleitungen ein Download mit `umleitungenFolgen` höchstens
  /// folgt; so viele wie das Lesen ([_mitUmleitungen]) und das Schreiben
  /// eines Plugins über eine Zusatzadresse.
  static const umleitungenHoechstens = 8;

  Future<int> _herunterladen(
    String adresse,
    File ziel,
    int maxBytes,
    Aufrufer aufrufer,
    Future<void>? abbruch, {
    bool groesseNoetig = true,
    int umleitungen = 0,
  }) async {
    var abgebrochen = false;
    unawaited(abbruch?.then((_) => abgebrochen = true));
    final startPfad = _pruefePositivliste(aufrufer, 'GET', adresse, null, null);
    if (await ziel.exists()) {
      throw MoodleFehler('Zieldatei existiert schon; nichts überschrieben.');
    }
    final teil = File('${ziel.path}.teil');
    final client = HttpClient()
      ..userAgent = 'moocp (lokal)'
      ..connectionTimeout = verbindungsgrenze;
    RandomAccessFile? senke;
    var fertig = false;
    // Die Adresse der Anfrage, die gerade läuft, und ihr Moodle-Pfad; nach
    // einer Umleitung das Ziel.
    var aktuell = adresse;
    var aktuellPfad = startPfad;
    try {
      HttpClientResponse res;
      for (var gefolgt = 0;; gefolgt++) {
        final req = await client.getUrl(Uri.parse(aktuell));
        req.followRedirects = false;
        _cookies.forEach((k, v) => req.cookies.add(Cookie(k, v)));
        res = await mitAntwortgrenze(req.close(), _antwortgrenze, timer: _antwortTimer);
        _protokolliere(aufrufer, Art.moodle, 'GET', aktuellPfad, res.statusCode);
        final ort = res.statusCode >= 300 && res.statusCode < 400 ? res.headers.value(HttpHeaders.locationHeader) : null;
        if (umleitungen == 0 || ort == null) break;
        await mitAntwortgrenze(res.drain<void>(), _antwortgrenze, timer: _antwortTimer);
        if (gefolgt >= umleitungen) throw MoodleFehler('Zu viele Umleitungen ab ${aufrufer.pfadImProtokoll(startPfad)}; nichts übernommen.');
        // Der Location-Kopf roh, gegen den Moodle-Pfad aufgelöst: Was nicht
        // zur Instanz gehört, wird nicht gefragt.
        final naechste = moodlePfadAufgeloest(_instanz!, _instanz!.relativ(aktuell)!, ort);
        if (naechste == null) {
          throw AnfrageGesperrt('Der Download leitet auf eine Adresse außerhalb dieser Moodle-Instanz um; nichts übernommen.');
        }
        if (_istAnmeldeseite(naechste)) {
          throw MoodleFehler('Der Download leitet auf die Anmeldeseite um (Sitzung abgelaufen?); nichts übernommen.');
        }
        // Jedes Ziel wie die Adresse selbst, bevor es gefragt wird.
        aktuell = _adresse(naechste);
        aktuellPfad = _pruefePositivliste(aufrufer, 'GET', aktuell, null, null);
      }
      if (res.statusCode != 200) {
        throw MoodleFehler('Download abgelehnt (HTTP ${res.statusCode}).');
      }
      if (res.headers.contentType?.mimeType == 'text/html') {
        throw MoodleFehler(
          'Download liefert eine Seite statt einer Datei (Anmeldung abgelaufen?).',
        );
      }
      final erwartet = res.contentLength;
      // A chunked body carries its own end mark, and dart:io reports a
      // connection that closes before it: a connection that was cut off is
      // noticed without an announced size (#595). Without a size and without
      // an end mark nothing shows where the file ends; then nothing is taken.
      if (erwartet < 0 && groesseNoetig && !res.headers.chunkedTransferEncoding) {
        throw MoodleFehler(
          'Moodle nennt die Größe der Datei nicht; nicht übernommen.',
        );
      }
      if (erwartet > maxBytes) throw DownloadZuGross(maxBytes);
      // Opened and written with await, not through an IOSink: an IOSink
      // opens the file in the background, and a failure there (folder gone,
      // no rights) surfaced as an uncaught error beside the one close()
      // reports. Here every failure reaches the FileSystemException branch.
      senke = await teil.open(mode: FileMode.writeOnly);
      var gelesen = 0;
      await for (final d in stromMitAntwortgrenze(res, _antwortgrenze, timer: _antwortTimer)) {
        if (abgebrochen) throw MoodleFehler('Abgebrochen; nichts übernommen.');
        gelesen += d.length;
        if (gelesen > maxBytes) throw DownloadZuGross(maxBytes);
        await senke.writeFrom(d);
      }
      final s = senke;
      senke = null;
      await s.close();
      if (erwartet >= 0 && gelesen != erwartet) {
        throw MoodleFehler(
          'Die Datei ist unvollständig ($gelesen von $erwartet Bytes).',
        );
      }
      if (abgebrochen) throw MoodleFehler('Abgebrochen; nichts übernommen.');
      await teil.rename(ziel.path);
      fertig = true;
      return gelesen;
    } on SocketException catch (e) {
      protokoll.eintrag(Art.fehler, 'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: nicht erreichbar');
      throw MoodleNichtErreichbar('Moodle nicht erreichbar: ${e.message}');
    } on TimeoutException {
      protokoll.eintrag(
        Art.fehler,
        'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: keine Antwort innerhalb der Zeitgrenze',
      );
      throw MoodleNichtErreichbar(
        'Moodle antwortet nicht (${startPfad.path}). Später noch einmal versuchen.',
      );
    } on FileSystemException catch (e) {
      // Writing the part file or renaming it failed on this computer. Before
      // the IOException branch: that one would blame Moodle and suggest a
      // retry. Only the type goes into the log, no path (downloads folder).
      protokoll.eintrag(
        Art.fehler,
        'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: Datei nicht gespeichert (${e.runtimeType})',
      );
      throw DownloadNotSaved(e);
    } on IOException catch (e) {
      protokoll.eintrag(
        Art.fehler,
        'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: Verbindung abgebrochen (${e.runtimeType})',
      );
      throw MoodleNichtErreichbar(
        'Verbindung zu Moodle abgebrochen (${e.runtimeType}). Später noch einmal versuchen.',
      );
    } finally {
      client.close(force: true);
      try {
        await senke?.close();
      } catch (_) {}
      // A failure here (a locked part file on Windows) must not replace the
      // error that ended the download; it is logged, and that error stays.
      try {
        if (!fertig && await teil.exists()) await teil.delete();
      } on FileSystemException catch (e) {
        protokoll.eintrag(
          Art.fehler,
          'GET ${aufrufer.pfadImProtokoll(aktuellPfad)}: unvollständige Datei nicht gelöscht (${e.runtimeType})',
        );
      }
    }
  }

  Future<void> _pruefeSitzungNachSchreiben(Antwort r) async {
    // Hier ohne Ausnahme für ein fremdes Ziel: Gesendet ist schon. Ein
    // fremdes Ziel ist keine Anmeldeseite; [umleitungsziel] meldet es dem
    // Aufrufer.
    final ort = r.status >= 300 && r.status < 400 ? r.ort : null;
    final ziel = ort == null ? null : r.moodlePfadVon(ort);
    final json = (r.inhaltstyp ?? '').contains('json') ? r.text : '';
    if ((ziel != null && _istAnmeldeseite(ziel)) ||
        json.contains('requireloginerror') ||
        json.contains('invalidsesskey')) {
      // Eine SSO-Sitzung erneuert nur die Lehrkraft, und das Formular ging
      // schon hinaus: Hier wartet nichts (der Ausgang bleibt für E37 so, wie
      // ihn der Schreibvorgang kennt), die Lehrkraft bekommt die Bitte, und
      // der Vorgang beginnt nach der neuen Anmeldung von vorn.
      if (_sso) {
        _ssoAbgelaufenMelden(_ssoAblaufGrund);
        throw SsoSitzungAbgelaufen();
      }
      await _neuAnmelden();
      throw SitzungAbgelaufen();
    }
  }

  /// Ob der Moodle-Pfad [moodlePfad] die Anmeldeseite ist, mit oder ohne Query.
  bool _istAnmeldeseite(String moodlePfad) => moodlePfad.split('?').first == '/login/index.php';

  Future<Antwort> _mitUmleitungen(String start, Aufrufer aufrufer, int? hoechstens, [Future<void>? abbruch]) async {
    var adresse = start;
    String? startPfad;
    // Die erste Anfrage und danach höchstens [umleitungenHoechstens] Ziele.
    for (var i = 0; i <= umleitungenHoechstens; i++) {
      final r = await _roh('GET', adresse, aufrufer: aufrufer, hoechstens: hoechstens, abbruch: abbruch);
      startPfad ??= r.pfad;
      // Gelesen wird nur: Ein Ziel außerhalb der Instanz wird nie gefragt,
      // wie jede andere Adresse außerhalb ([_ausserhalb]).
      final ort = r.status >= 300 && r.status < 400 ? r.ort : null;
      if (ort != null && r.moodlePfadVon(ort) == null) throw _ausserhalb(ort);
      final ziel = _umleitung(r);
      if (ziel == null) return r;
      // Umleitung auf die Anmeldeseite: nicht folgen, Aufrufer entscheidet.
      if (_istAnmeldeseite(ziel)) {
        return Antwort(r.status, Uri.parse(_adresse(ziel)), Uint8List(0), null, pfad: ziel, instanz: _instanz);
      }
      adresse = _adresse(ziel);
    }
    throw MoodleFehler('Zu viele Umleitungen ab ${startPfad?.split('?').first}');
  }

  /// Das Ziel einer Umleitung als Moodle-Pfad (ohne Rechner und Basispfad),
  /// null ohne Umleitung. Zeigt sie aus der Instanz hinaus, wirft es: Gefolgt
  /// wird dorthin nie. Kein [AnfrageGesperrt], denn die Anfrage davor hat
  /// Moodle gesehen -- nach einem Schreibvorgang ist der Ausgang offen (E37).
  Uri? umleitungsziel(Antwort r) {
    final ziel = _umleitung(r);
    return ziel == null ? null : _alsUri(ziel);
  }

  /// Der Location-Kopf roh, gegen den Moodle-Pfad der Antwort aufgelöst
  /// ([Antwort.moodlePfadVon]); null ohne Umleitung.
  String? _umleitung(Antwort r) {
    if (r.status < 300 || r.status >= 400) return null;
    final ort = r.ort;
    if (ort == null) return null;
    return r.moodlePfadVon(ort) ??
        (throw MoodleFehler('Moodle leitet auf eine Adresse außerhalb dieser Moodle-Instanz um; nicht gefolgt.'));
  }

  /// Die Adresse, die für den Moodle-Pfad [pfadMitQuery] hinausgeht
  /// ([Instanzadresse.absolut]); eine ganze Adresse bleibt, wie sie ist, und
  /// die Prüfung vor dem Senden entscheidet über sie.
  String _adresse(String pfadMitQuery) => _instanz!.absolut(pfadMitQuery);

  /// Eine Uri, die ein Plugin über die App reicht (lesenAls, sendenAls,
  /// herunterladenAls), als Adresse: Ohne Schema ist sie ein Moodle-Pfad. Den
  /// rohen Pfad hat pluginAdresse (plugin/moodle_lesen.dart) vorher in
  /// Normalform geprüft; die Prüfung vor dem Senden gilt danach wie für jede
  /// Adresse.
  String _ausUri(Uri uri) => _adresse('$uri');

  /// Ein Moodle-Pfad als Uri, für die Listen und das Protokoll. Er hat die
  /// Prüfung der Instanz bestanden (Normalform, nur erlaubte Zeichen); was
  /// Uri.parse trotzdem nicht liest, ist gesperrt.
  static Uri _alsUri(String moodlePfad) {
    try {
      return Uri.parse(moodlePfad);
    } on FormatException {
      throw AnfrageGesperrt('Gesperrt: Adresse nicht lesbar.');
    }
  }

  // ---------------------------------------------------------------------
  // Eine einzelne Anfrage -- hier sitzt die Positivliste
  // ---------------------------------------------------------------------

  /// Die Sperre für eine Adresse, die nicht zur Instanz gehört, ohne ihren
  /// Pfad im Text: Er kann Daten tragen. Der Rechner nur zur Unterscheidung
  /// in der Meldung, nicht zur Entscheidung.
  AnfrageGesperrt _ausserhalb(String adresse) {
    final rechner = Uri.tryParse(adresse)?.host ?? '';
    final instanz = _instanz;
    return AnfrageGesperrt(
      instanz != null && (rechner.isEmpty || rechner.toLowerCase() == instanz.host)
          ? 'Gesperrt: Adresse außerhalb dieser Moodle-Instanz (anderer Port, anderes Schema, '
              'anderer Ordner, Benutzerkennung oder Pfad nicht in Normalform).'
          : 'Gesperrt: fremder Rechner oder kein https ($rechner).',
    );
  }

  /// Die Prüfung vor dem Senden, für jede Anfrage dieselbe -- auch für den
  /// Download. Zuerst die Instanz (E40): [adresse] geht roh an
  /// [Instanzadresse.relativ], das Schema, Rechner, Port und Basispfad
  /// vergleicht und nicht normalisierte Pfade ablehnt (https ist Pflicht,
  /// http nur für die Testinstanz aus [fuerTest]). Dann sehen die Listen des
  /// [aufrufer] den Moodle-Pfad ohne Basispfad; was auf ihnen steht und wie
  /// die Ablehnung im Protokoll lautet, sagt er. Liefert diesen Pfad.
  Uri _pruefePositivliste(
    Aufrufer aufrufer,
    String methode,
    String adresse,
    Felder? formular,
    String? rumpf, [
    Anhang? anhang,
  ]) {
    final eigen = _instanz?.relativ(adresse);
    if (eigen == null) throw _ausserhalb(adresse);
    final uri = _alsUri(eigen);
    final regel = aufrufer.gesperrtDurch(uri);
    if (regel != null) {
      protokoll.eintrag(Art.gesperrt, aufrufer.sperrzeile(methode, uri, regel));
      throw AnfrageGesperrt(aufrufer.sperrmeldung(uri, regel));
    }
    if (aufrufer.erlaubt(methode, uri, formular, rumpf, anhang)) return uri;
    protokoll.eintrag(
      Art.gesperrt,
      aufrufer.ablehnzeile(methode, uri, formular),
    );
    throw AnfrageGesperrt(aufrufer.ablehnmeldung(methode, uri));
  }

  /// Ab dieser Größe von gesendeter oder empfangener Nutzlast nennt das
  /// Protokoll Dauer und Größen (#89); kleine, schnelle Anfragen bleiben eine
  /// kurze Zeile. Nur Zahlen, nie Inhalte (A4).
  static const int nutzlastAb = 100 * 1024;

  /// Der Zusatz zur Protokollzeile mit Dauer sowie gesendeten und empfangenen
  /// Byte, wenn die Anfrage langsam war oder eine Nutzlast ab [nutzlastAb]
  /// hatte; sonst leer.
  String _nutzlastHinweis(Duration dauer, int gesendet, int empfangen) {
    final langsam = dauer >= _langsamAb;
    if (!langsam && gesendet < nutzlastAb && empfangen < nutzlastAb) return '';
    return ' (${langsam ? 'langsam: ' : ''}${dauer.inMilliseconds} ms, gesendet $gesendet Byte, empfangen $empfangen Byte)';
  }

  /// Trägt eine gestellte Anfrage ins Protokoll ein, für jede Anfrage
  /// dieselbe -- auch für den Download: die Zeile des [aufrufer], der Status
  /// und, was ein Schutzdienst dazu sagt ([hinweis]).
  void _protokolliere(
    Aufrufer aufrufer,
    Art art,
    String methode,
    Uri uri,
    int status, {
    Anhang? anhang,
    bool browser = false,
    String hinweis = '',
  }) {
    protokoll.eintrag(
      art,
      '${browser ? 'Browser: ' : ''}${aufrufer.anfragezeile(methode, uri, anhang)}'
      ' → $status$hinweis',
    );
  }

  /// Eine Anfrage des Browsers für ein Bildschirmfoto (bildschirmfoto.dart):
  /// geprüft gegen die Liste für Bildschirmfotos (browserliste.dart) statt
  /// gegen die Positivliste, gestellt mit der Sitzung der App -- das Cookie
  /// verlässt die App nicht. Umleitungen gehen an den Browser zurück; er
  /// folgt ihnen mit einer neuen Anfrage, die wieder hier geprüft wird.
  Future<Antwort> fuerBrowser(
    String methode,
    String adresse, {
    required Set<String> seiten,
    String? rumpf,
    bool dokument = false,
  }) {
    _pruefeAngemeldet();
    final (weg, grund) = browserPruefen(
      methode,
      adresse,
      instanz: _instanz!,
      seiten: seiten,
      dokument: dokument,
      rumpf: rumpf,
    );
    if (weg != BrowserWeg.ueberApp) {
      // Eine Adresse außerhalb der Instanz ohne Pfad: Er kann Daten tragen.
      final eigen = _instanz!.relativ(adresse);
      final wo = eigen == null ? '(außerhalb der Instanz)' : adresseOhneWerte(_alsUri(eigen));
      protokoll.eintrag(Art.gesperrt, 'Browser gesperrt: $methode $wo ($grund)');
      throw MoodleFehler('Gesperrt: $methode ${wo.split('?').first} ($grund).');
    }
    return _roh(methode, adresse, rumpf: rumpf, browser: true);
  }

  /// Ob sich [f] schon erfüllt hat, ohne zu warten.
  static Future<bool> _erfuellt(Future<void> f) async {
    var fertig = false;
    unawaited(f.then((_) => fertig = true, onError: (_) => fertig = true));
    await Future<void>.delayed(Duration.zero);
    return fertig;
  }

  Future<Antwort> _roh(
    String methode,
    String adresse, {
    Felder? formular,
    Anhang? anhang,
    String? rumpf,
    bool browser = false,
    Aufrufer? aufrufer,
    int? hoechstens,
    Future<void>? abbruch,
  }) async {
    // Ohne Angabe die App selbst -- auch die Anmeldung, wenn ein Plugin sie
    // ausgelöst hat.
    aufrufer ??= _werkzeuge;
    // Anfragen des Browsers sind in fuerBrowser geprüft, gegen ihre eigene
    // Liste; die Sperrliste gilt dort zuerst wie hier. Die Zuordnung zur
    // Instanz gilt für beide. [pfad] ist der Moodle-Pfad ohne Basispfad: für
    // die Listen, das Protokoll und die Antwort.
    final Uri pfad;
    if (browser) {
      final eigen = _instanz?.relativ(adresse);
      if (eigen == null) throw AnfrageGesperrt('Gesperrt: Adresse außerhalb dieser Moodle-Instanz.');
      pfad = _alsUri(eigen);
    } else {
      pfad = _pruefePositivliste(aufrufer, methode, adresse, formular, rumpf, anhang);
    }
    final uri = Uri.parse(adresse);
    final client = HttpClient()
      ..userAgent = 'moocp (lokal)'
      ..connectionTimeout = verbindungsgrenze;
    final dauer = Stopwatch()..start();
    final abmeldungen = _abmeldungen;
    var phase = 'Verbindung';
    var empfangen = 0;
    var gesendet = 0;
    final dienst = pfad.queryParameters['info'];
    final schreibt = rumpf != null
        ? schreibendeDienste.contains(dienst)
        : methode != 'GET' || pfad.queryParameters.containsKey('sesskey');
    // Nur eine lesende Anfrage lässt sich abbrechen: Eine schreibende, mitten
    // im Senden geschlossen, hätte einen unklaren Ausgang (E37).
    var abgebrochen = false;
    if (abbruch != null && !schreibt) {
      unawaited(
        abbruch.then((_) {
          abgebrochen = true;
          client.close(force: true);
        }),
      );
    }
    MoodleAbgebrochen abbruchFehler() {
      protokoll.eintrag(Art.info, '$methode ${aufrufer!.pfadImProtokoll(pfad)}: abgebrochen, niemand wartet mehr auf die Antwort (Phase $phase, ${dauer.elapsedMilliseconds} ms)');
      return MoodleAbgebrochen();
    }
    // [schicht] nennt, wer abgebrochen hat, soweit der Fehler es belegt. Drei
    // Schichten können einen langen Vorgang beenden: die Zeitgrenze dieser App
    // je Anfrage ([_antwortgrenze], 2 min), Moodle oder das Netz dazwischen
    // und das Zeitlimit des KI-Werkzeugs für den ganzen Aufruf
    // ([clientZeitlimit] in einrichtung.dart, 65 min). Das Letzte sieht die App
    // nicht; kommt ein Fehler von hier, war es nicht dieses Limit. Ohne Beleg
    // steht „Schicht nicht ermittelbar“ da (#89).
    MoodleNichtErreichbar transportFehler(String grund, {String schicht = 'Schicht nicht ermittelbar'}) {
      final diagnose = '$grund ($schicht; Phase $phase, ${dauer.elapsedMilliseconds} ms, gesendet $gesendet Byte, empfangen $empfangen Byte)';
      protokoll.eintrag(Art.fehler, '$methode ${aufrufer!.pfadImProtokoll(pfad)}: $diagnose');
      return MoodleNichtErreichbar('$diagnose. ${schreibt
          ? 'Ausgang unklar: Moodle kann bereits gespeichert haben. Nicht blind wiederholen; den Vorgang beziehungsweise Speicherstand lesend prüfen.'
          : 'Moodle nicht erreichbar. Später erneut lesen.'}');
    }
    try {
      if (abgebrochen || (abbruch != null && !schreibt && await _erfuellt(abbruch))) throw abbruchFehler();
      final req = await client.openUrl(methode, uri);
      req.followRedirects = false;
      _cookies.forEach((k, v) => req.cookies.add(Cookie(k, v)));
      if (anhang != null) {
        final grenze =
            'moocp${Random.secure().nextInt(1 << 32).toRadixString(16)}';
        req.headers.contentType = ContentType(
          'multipart',
          'form-data',
          parameters: {'boundary': grenze},
        );
        final b = BytesBuilder();
        void zeile(String s) => b.add(utf8.encode('$s\r\n'));
        for (final e in formular ?? const <MapEntry<String, String>>[]) {
          zeile('--$grenze');
          zeile('Content-Disposition: form-data; name="${e.key}"');
          zeile('');
          zeile(e.value);
        }
        zeile('--$grenze');
        zeile(
          'Content-Disposition: form-data; name="${anhang.feld}"; '
          'filename="${anhang.dateiname.replaceAll('"', '')}"',
        );
        zeile('Content-Type: ${anhang.mime}');
        zeile('');
        b.add(anhang.bytes);
        zeile('');
        zeile('--$grenze--');
        final body = b.takeBytes();
        req.contentLength = body.length;
        gesendet = body.length;
        req.add(body);
      } else if (rumpf != null) {
        final body = utf8.encode(rumpf);
        req.headers.contentType = ContentType(
          'application',
          'json',
          charset: 'utf-8',
        );
        req.contentLength = body.length;
        gesendet = body.length;
        req.add(body);
      } else if (formular != null) {
        final body = utf8.encode(
          formular
              .map(
                (e) =>
                    '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
              )
              .join('&'),
        );
        req.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
          charset: 'utf-8',
        );
        req.contentLength = body.length;
        gesendet = body.length;
        req.add(body);
      }
      phase = 'Senden/Antwortkopf';
      final res = await mitAntwortgrenze(req.close(), _antwortgrenze, timer: _antwortTimer);
      phase = 'Antwortinhalt';
      // Abgebrochen, etwa durch Abmelden: keine Cookies der beendeten Sitzung
      // übernehmen.
      if (abgebrochen) throw abbruchFehler();
      var neuerStand = false;
      if (abmeldungen == _abmeldungen) {
        for (final c in res.cookies) {
          if (c.value.isEmpty || c.value == 'deleted') {
            neuerStand |= _cookies.remove(c.name) != null;
          } else {
            neuerStand |= _cookies[c.name] != c.value;
            _cookies[c.name] = c.value;
          }
        }
      }
      if (neuerStand) _ssoStandMelden();
      final bytes = BytesBuilder(copy: false);
      var zuGross = false;
      await for (final d in stromMitAntwortgrenze(res, _antwortgrenze, timer: _antwortTimer)) {
        if (hoechstens != null && bytes.length + d.length > hoechstens) {
          // Nicht weiterlesen: Das Verlassen der Schleife beendet die Antwort,
          // und die Verbindung schließt finally.
          zuGross = true;
          break;
        }
        bytes.add(d);
        empfangen += d.length;
      }
      if (zuGross) {
        _protokolliere(aufrufer, Art.moodle, methode, pfad, res.statusCode, hinweis: ' (zu groß, abgebrochen)');
        throw AntwortZuGross(hoechstens!);
      }
      if (abgebrochen) throw abbruchFehler();
      final roh = bytes.takeBytes();
      final schutz = schutzErkennen(
        res.statusCode,
        server: res.headers.value(HttpHeaders.serverHeader),
        mitigated: res.headers.value('cf-mitigated'),
        text: utf8.decode(roh, allowMalformed: true),
      );
      // Ray-ID nur aus dem Kopf, keine Werte aus Anfrage oder Antwort.
      final ray = res.headers.value('cf-ray');
      final a = Antwort(
        res.statusCode,
        uri,
        roh,
        res.headers.contentType?.mimeType,
        ort: res.headers.value(HttpHeaders.locationHeader),
        schutz: schutz,
        pfad: _instanz!.relativ(adresse),
        instanz: _instanz,
        notCacheable: res.headers[HttpHeaders.cacheControlHeader]?.any(
              (v) => RegExp(r'\bno-(cache|store)\b', caseSensitive: false).hasMatch(v),
            ) ??
            false,
      );
      if (a.inhaltstyp == 'text/html' && _angemeldet) {
        final s = RegExp(r'"sesskey":"(\w+)"').firstMatch(a.text)?.group(1);
        if (s != null) _sesskey = s;
        final id = int.tryParse(
          RegExp(r'"userId":(\d+)').firstMatch(a.text)?.group(1) ?? '',
        );
        if (id != null && id > 1) _eigeneId = id;
        if (_lehrkraft.isEmpty) _lehrkraft.addAll(lehrkraftNamenIn(a.text));
      }
      // Ins Protokoll: Methode, Pfad, Status. Keine Formularwerte, keine
      // Cookies, keine Parameterwerte der Anmeldung.
      // Lesende Dienstaufrufe (JSON-Rumpf) sind zwar POST, schreiben aber
      // nichts; ein GET mit sesskey dagegen ist eine Aktion.
      _protokolliere(
        aufrufer,
        schreibt ? Art.schreiben : Art.moodle,
        methode,
        pfad,
        res.statusCode,
        anhang: anhang,
        browser: browser,
        hinweis:
            '${_nutzlastHinweis(dauer.elapsed, gesendet, empfangen)}${switch (schutz) {
              Schutz.pruefung => ' (Schutzdienst: Prüfung verlangt',
              Schutz.sperre => ' (Schutzdienst: abgewiesen',
              null => '',
            }}${schutz == null ? '' : '${ray == null ? '' : ', Ray-ID $ray'})'}',
      );
      // Die Seite des Schutzdienstes ist keine Antwort von Moodle; als solche
      // gelesen, sähe sie wie ein fehlendes Recht oder eine leere Seite aus.
      // Der Browser für Bildschirmfotos bekommt sie wie jede Antwort.
      if (schutz != null && !browser) {
        throw SchutzPruefung(sperre: schutz == Schutz.sperre);
      }
      return a;
    } on MoodleAbgebrochen {
      rethrow;
    } on SocketException {
      if (abgebrochen) throw abbruchFehler();
      // In der Phase „Verbindung“ wurde nichts getrennt: Sie kam nie zustande
      // (verweigert, Name nicht aufgelöst, Netz weg).
      throw transportFehler(
        'Verbindung abgebrochen (SocketException)',
        schicht: phase == 'Verbindung'
            ? 'Schicht: Verbindung nicht aufgebaut (Netz oder Moodle-Server)'
            : 'Schicht: Netz oder Moodle-Server, die Verbindung wurde getrennt',
      );
    } on TimeoutException {
      if (abgebrochen) throw abbruchFehler();
      throw transportFehler(
        'Keine Antwort innerhalb der Zeitgrenze (${_antwortgrenze.inSeconds} s)',
        schicht: 'Schicht: Zeitgrenze der App je Anfrage, Moodle oder das Netz antwortete nicht rechtzeitig',
      );
    } on IOException catch (e) {
      if (abgebrochen) throw abbruchFehler();
      // Nur der Typ: Betriebssystemmeldungen können Instanzadressen enthalten.
      // Eine Gegenseite, die mitten in der Antwort schließt (HttpException),
      // ist Netz oder Moodle-Server; bei anderen Fehlern bleibt es offen.
      throw transportFehler(
        'Verbindung abgebrochen (${e.runtimeType})',
        schicht: e is HttpException ? 'Schicht: Netz oder Moodle-Server, die Verbindung wurde getrennt' : 'Schicht nicht ermittelbar',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Die Query einer Adresse für das Protokoll, mit „?“ davor: der sesskey als
  /// „…“, die Query der Anmeldeseite ganz als „…“.
  static String querySicher(Uri uri) {
    if (uri.query.isEmpty) return '';
    if (uri.path == '/login/index.php') return '?…';
    // Der sesskey ist ein Schlüssel der Sitzung: nicht ins Protokoll.
    return '?${uri.query.replaceAll(RegExp(r'sesskey=[^&]*'), 'sesskey=…')}';
  }
}

/// Der Wächter einer SSO-Sitzung ([SitzungsWaechter]) fragt Moodles eigene
/// Sitzungsdienste (E41) über den Zugang.
class _SsoQuelle implements SitzungsQuelle {
  _SsoQuelle(this._z);

  final MoodleZugang _z;

  @override
  bool get aufrechterhalten => _z.ssoAufrechterhalten;

  @override
  Future<Duration?> verbleibend(Future<void> abbruch) async {
    final Object? a;
    try {
      // `core_session_time_remaining` liefert {userid, timeremaining} in
      // Sekunden; userid 0 oder keine Restzeit heißt: nicht mehr angemeldet.
      a = await _z._dienst(MoodleZugang._restzeitDienst, {}, abbruch: abbruch, wiederanmelden: false);
    } on SsoSitzungAbgelaufen {
      _z._ssoAbgelaufenMelden(_ssoAblaufGrundKurz);
      return null;
    }
    final id = a is Map ? a['userid'] : null;
    final sekunden = a is Map ? a['timeremaining'] : null;
    if (id is! int || sekunden is! int) {
      throw MoodleFehler('core_session_time_remaining: unerwartete Antwort.');
    }
    if (id <= 0 || sekunden <= 0) {
      _z._ssoAbgelaufenMelden('Die Sitzungszeit bei Moodle ist abgelaufen.');
      return null;
    }
    _z.protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung: noch ${sekunden ~/ 60} Minuten');
    return Duration(seconds: sekunden);
  }

  @override
  Future<void> beruehren(Future<void> abbruch) async {
    try {
      await _z._dienst('core_session_touch', {}, abbruch: abbruch, wiederanmelden: false);
    } on SsoSitzungAbgelaufen {
      _z._ssoAbgelaufenMelden(_ssoAblaufGrundKurz);
      rethrow;
    }
    _z.protokoll.eintrag(Art.anmeldung, 'SSO-Sitzung verlängert');
  }

  @override
  void fehlerMelden(Object fehler) => _z.protokoll.eintrag(
    Art.anmeldung,
    'SSO-Sitzung: Moodle-Dienst nicht erreicht (${fehler.runtimeType}) -- neuer Versuch',
  );

  @override
  Future<bool> warnen(Duration verbleibend, Future<void> abbruch) async {
    final f = _z.ssoWarnung;
    if (f == null) return false;
    return f(verbleibend, abbruch);
  }
}
