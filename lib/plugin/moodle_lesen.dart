// Ein Plugin liest Moodle über die Adresse der App (E36): mit der Sitzung des
// Instanzprofils des Aufrufs, in den Grenzen der Positivliste der App, und nur
// lesend.
//
// Nur lesend, weil die Positivliste Schreibpfade enthält, die die eingebauten
// Werkzeuge nur mit Freigabe, Namensprüfung, Stand-Prüfung und Rücklesen
// benutzen (A3, E4). Roh über die Adresse wären sie ein Weg an all dem vorbei.
// Ein Plugin, das etwas ändern will, ruft dafür ein eingebautes Werkzeug auf
// (/v1/werkzeug). Darum gilt für ein Plugin nur der lesende Teil der
// Positivliste ([Erlaubt.lesend]): GET, kein `sesskey` (mit ihm ist eine
// Adresse in Moodle eine Aktion), kein Schritt eines Schreibvorgangs.
//
// Geprüft wird jede Adresse und jedes Umleitungsziel, in dieser Reihenfolge:
//
//  1. die Bereiche, die für jedes Plugin gesperrt sind (adressmuster.dart,
//     [sperrbereichDerAdresse]): Anmeldung, Anmeldeverfahren, Web-Services,
//     Zugangsschlüssel und Seiten zu Passwort und Zugangsdaten (auch unter
//     `/admin/`);
//  2. die Normalform des Pfads: kein „//“, „\“, „.“ oder „..“, auch nicht
//     prozentkodiert. Ein Server läse sie anders als die Listen, die den Pfad
//     als Text prüfen;
//  3. Dateien unter `pluginfile.php/<Kontext>/user/`: Die Sperrliste nimmt
//     davon nur die Sicherungsdatei aus, und die darf nur der Ablauf der
//     eingebauten Werkzeuge laden, der vorher sicherstellt, dass sie ohne
//     Nutzerdaten ist (E29);
//  4. die Sperrliste der App, auf der Adresse, wie sie gesendet wird, und noch
//     einmal mit aufgelöster Prozentkodierung -- Moodle löst sie auf, die
//     regulären Ausdrücke der Sperrliste nicht;
//  5. Dateien aus Wikis (`pluginfile.php/<Kontext>/mod_wiki/attachments/`): Die
//     Sperrliste lässt sie für die Wiki-Werkzeuge offen, die vorher die Art des
//     Wikis prüfen; ein Plugin liest sie nur über eine Zusatzadresse;
//  6. die Positivliste der App, nur ihr lesender Teil.
//
// Positivliste und Sperrliste werden für kein Plugin geweitet. Was nicht
// erlaubt ist, lehnt die App ohne Dialog ab; die Meldung nennt den Grund, nie
// Parameterwerte.
//
// Was das Plugin von einer Seite bekommt ([textFuerPlugin]): von einer
// HTML-Seite nur den Hauptbereich (`#region-main`), ohne Kopf, Nutzermenü,
// Navigation, Blöcke, Fuß und die Skripte außerhalb. Dort stehen der Name der
// angemeldeten Lehrkraft, Namen in Blöcken (etwa „Personen online“) und der
// sesskey in `M.cfg`; im Hauptbereich steht, wofür ein Plugin eine Seite
// liest. Findet sich kein Hauptbereich, liefert die App die Seite nicht,
// statt sie ersatzweise ganz zu liefern. Und aus jedem Text, gleich welcher
// Art, nimmt sie den sesskey der Sitzung heraus: Er steht auch im
// Hauptbereich, in versteckten Feldern von Formularen und in Links für
// Aktionen, und mit ihm hätte ein Plugin jede Aktion der Sitzung in der Hand.
// Aus HTML nimmt sie für jedes Plugin auch die Werte geheimer Felder, etwa
// Schlüssel und Kennwort eines externen Tools (E49, [geheimnisseEntfernen]).

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../mcp/werkzeugquelle.dart';
import '../moodle/moodle_zugang.dart';
import '../moodle/sperrliste.dart';
import '../plattform/privater_ordner.dart' show PrivaterOrdnerFehler;
import '../protokoll.dart';
import 'ablage.dart';
import 'adressmuster.dart';
import 'beschreibung.dart' show Zusatzadresse, ZugriffsArt;
import 'datenschutz.dart';
import 'hauptbereich.dart';
import 'zeitgrenze.dart';

/// Die HTTP-Pfade der Moodle-Lesefunktionen und eingebauten Werkzeuge.
const pfadWerkzeug = '/v1/werkzeug';
const pfadMoodleLesen = '/v1/moodle/lesen';
const pfadMoodleDatei = '/v1/moodle/datei';

/// Eine Antwort der Plugin-Laufzeitmodule: HTTP-Status und JSON-Körper.
typedef PluginAntwort = ({int status, Map<String, Object?> json});

/// Eine Fehlerantwort mit HTTP-Status und deutschem Satz im Feld `fehler`.
PluginAntwort pluginFehler(int status, String text) => (status: status, json: {'fehler': text});

/// Art eines gültigen Kontexts an der Adresse der App (Schnittstelle v2).
/// Aufruf und Aktion kommen mit `Moocp-Aufruf`, die Sitzung mit `Moocp-Sitzung`.
enum KontextArt {
  /// Die KI ruft ein Werkzeug (oder eine Aktion mit `fuerKi`) auf.
  aufruf,

  /// Die Lehrkraft klickt eine Aktion.
  aktion,

  /// Das Plugin beginnt die Sitzung selbst (`/v1/sitzung/beginnen`).
  sitzung;

  String get zuEnde => switch (this) {
    KontextArt.aufruf => 'Der Aufruf, zu dem das Token gehört, ist zu Ende oder abgebrochen',
    KontextArt.aktion => 'Die Aktion, zu der das Token gehört, ist zu Ende oder abgebrochen',
    KontextArt.sitzung => 'Die Plugin-Sitzung, zu der das Token gehört, ist zu Ende oder abgebrochen',
  };

  String get dativ => switch (this) {
    KontextArt.aufruf => 'diesem Aufruf',
    KontextArt.aktion => 'dieser Aktion',
    KontextArt.sitzung => 'dieser Plugin-Sitzung',
  };

  String get genitiv => switch (this) {
    KontextArt.aufruf => 'dieses Aufrufs',
    KontextArt.aktion => 'dieser Aktion',
    KontextArt.sitzung => 'dieser Plugin-Sitzung',
  };

  String get je => switch (this) {
    KontextArt.aufruf => 'je Aufruf',
    KontextArt.aktion => 'je Aktion',
    KontextArt.sitzung => 'je Plugin-Sitzung',
  };

  String get imSelben => switch (this) {
    KontextArt.aufruf => 'im selben Aufruf',
    KontextArt.aktion => 'in derselben Aktion',
    KontextArt.sitzung => 'in derselben Plugin-Sitzung',
  };
}

/// Unveränderliche Identität eines angemeldeten Plugins für die
/// Laufzeitmodule, ohne seinen geheimen Bearer-Schlüssel.
class PluginInfo {
  const PluginInfo({
    required this.kurzname,
    required this.name,
    this.zusatzadressen = const [],
    this.hatWegZurKi = true,
  });

  final String kurzname;
  final String name;

  /// Die Zusatzadressen aus dem Stand, dem die Lehrkraft zugestimmt hat (beim
  /// Entwicklungs-Plugin: aus der Beschreibungsdatei, die der Dialog genannt
  /// hat). Sie gelten nur für dieses Plugin.
  final List<Zusatzadresse> zusatzadressen;

  /// Ob das Plugin einen Weg zur KI hat (`werkzeuge: true` oder `fuerKi`-Aktion
  /// außer `fenster`, E42). Ohne Weg zur KI liest und lädt es über
  /// Zusatzadressen ohne Lauf; `/v1/arbeitsordner` und eigener Text an
  /// `/v1/protokoll` werden abgelehnt.
  final bool hatWegZurKi;

  /// Wie das Plugin in Protokoll und Freigabe als Aufrufer heißt.
  String get aufrufer => 'Plugin „$name“';
}

/// Gekapselte Sperre für höchstens einen offenen Dialog oder eine offene
/// Freigabe je Kontext zugleich.
class DialogSperre {
  bool _offen = false;

  /// Höchstens ein Dialog oder eine Freigabe je Kontext zugleich: Wer einen
  /// zweiten will, solange der erste offen ist, bekommt 409.
  Future<PluginAntwort> einzeln(
    PluginInfo plugin,
    PluginKontext kontext,
    Future<PluginAntwort> Function() f,
  ) async {
    if (_offen) {
      kontext.protokollzeile(plugin, 'zweiter Dialog ${kontext.art.imSelben} abgewiesen');
      return pluginFehler(
        HttpStatus.conflict,
        'Es ist schon ein Dialog oder eine Freigabe ${kontext.art.genitiv} offen; ${kontext.art.je} geht nur einer zugleich. '
        'Erst die Antwort abwarten.',
      );
    }
    _offen = true;
    try {
      return await f();
    } finally {
      _offen = false;
    }
  }
}

/// Gekapselter Laufzeitkontext eines laufenden Aufrufs, einer Aktion oder
/// einer Plugin-Sitzung (ohne `HttpRequest` und ohne offene veränderliche
/// Felder).
class PluginKontext {
  PluginKontext({
    required this.art,
    required this.kurzname,
    required this.profil,
    required this.kontext,
    this.werkzeug,
    this.uhr,
    this._aufraeumen,
  });

  final KontextArt art;
  final String kurzname;

  /// Die Kennung des Instanzprofils, zu dem dieser Kontext gehört; sie wählt
  /// den Ordner für Downloads (downloads.dart).
  final String profil;

  /// Das Werkzeug des Plugins, das die KI aufgerufen hat; null in einer
  /// Plugin-Sitzung oder Aktion.
  final String? werkzeug;
  final AufrufKontext kontext;

  /// Die pausierbare Zeitgrenzen-Uhr dieses Aufrufs oder dieser Aktion (E42,
  /// #436); null in einer Plugin-Sitzung (keine Zeitgrenze) oder ohne Uhr.
  final AufrufUhr? uhr;

  /// Sperre gegen gleichzeitige Dialoge oder Freigaben in diesem Kontext.
  final dialogSperre = DialogSperre();

  final void Function()? _aufraeumen;
  final _ende = Completer<void>();

  /// Erfüllt sich, wenn der Kontext endet oder abgebrochen wird; ab dann gilt
  /// das Token nicht mehr, und was das Plugin gerade über die Adresse tut,
  /// endet mit ihm.
  Future<void> get ende => _ende.future;
  bool get vorbei => _ende.isCompleted;

  void beenden() {
    if (_ende.isCompleted) return;
    _aufraeumen?.call();
    _ende.complete();
  }

  /// Schreibt eine Protokollzeile mit dem Namen des Plugins davor ins
  /// Protokoll dieses Kontexts.
  void protokollzeile(PluginInfo plugin, String zeile) {
    kontext.protokoll.eintrag(Art.info, '${plugin.aufrufer}: $zeile');
  }

  /// Antwort, wenn der Kontext während einer laufenden Anfrage geendet hat.
  PluginAntwort abgebrochen() => pluginFehler(HttpStatus.conflict, 'Abgebrochen: ${art.zuEnde}.');
}

/// Ob [name] eines Formularfelds oder Parameters der sesskey ist, so wie PHP
/// ihn liest: Prozentkodierung aufgelöst, Leerraum am Rand weg, ohne Rücksicht
/// auf Groß- und Kleinschreibung, auch als Feld einer Liste (`sesskey[]`).
bool istSesskey(String name) =>
    prozentAufgeloest(name.replaceAll('+', ' ')).trim().toLowerCase().split('[').first == 'sesskey';

/// Die Namen der Parameter in der Adresse, wie sie gesendet werden.
Iterable<String> parameterNamen(Uri uri) =>
    uri.hasQuery ? uri.query.split('&').map((t) => t.split('=').first) : const <String>[];

/// Der Pfad bis zum Skriptnamen: bis zum ersten Abschnitt, der auf „.php“
/// endet (auch prozentkodiert); was danach steht, fällt weg. Hinter dem
/// Skriptnamen stehen bei Moodle Dateinamen und Nummern (`pluginfile.php/…`).
/// Ohne „.php“ der ganze Pfad. Der Pfad bleibt, wie er gesendet wird,
/// prozentkodiert; so kommen keine Steuerzeichen ins Protokoll.
String skriptPfad(Uri uri) {
  final teile = <String>[];
  for (final t in uri.path.split('/')) {
    teile.add(t);
    if (prozentAufgeloest(t).toLowerCase().endsWith('.php')) break;
  }
  return teile.join('/');
}

/// Die Adresse für das Protokoll und den Dialog: [skriptPfad] und die Namen
/// der Parameter, nie ihre Werte (`/mod/x/speichern.php?id=…&seite=…`).
String skriptAdresse(Uri uri) {
  final pfad = skriptPfad(uri);
  if (!uri.hasQuery) return pfad;
  return '$pfad?${parameterNamen(uri).map((n) => '$n=…').join('&')}';
}

/// Die erste Zusatzadresse aus [liste] mit der Art [art], zu der der
/// normalisierte Pfad von [uri] passt; sonst null.
Zusatzadresse? zusatzadresseFuer(List<Zusatzadresse> liste, Uri uri, ZugriffsArt art) {
  final pfad = pfadNormalisieren(uri.path);
  for (final z in liste) {
    if (z.art == art && z.muster.passt(pfad)) return z;
  }
  return null;
}

/// Tiefes Plugin-Laufzeitmodul für das Lesen aus Moodle über die Positivliste
/// (`/v1/moodle/lesen`, `/v1/moodle/datei`), inklusive Adress- und
/// Datenschutzprüfung, Hauptbereich-Extraktion und Fehlerabbildung.
class MoodleLeser {
  MoodleLeser({required this.pruefung, this.ablage});

  final Datenschutzpruefung pruefung;
  final PluginAblage? ablage;

  static const _methoden = {'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD', 'OPTIONS'};

  /// Prozentkodierung aufgelöst; was sich nicht auflösen lässt, bleibt roh.
  static String dekodiert(String s) {
    try {
      return Uri.decodeComponent(s.replaceAll('+', ' '));
    } on ArgumentError {
      return s;
    } on FormatException {
      return s;
    }
  }

  /// Moodle braucht die Anmeldung, und das Profil ist nicht angemeldet: 503
  /// mit dem Satz aus [NichtAngemeldet].
  static PluginAntwort nichtAngemeldet() => pluginFehler(HttpStatus.serviceUnavailable, NichtAngemeldet().meldung);

  /// Die Antwort, wenn die Datenschutzsperre etwas abgelehnt hat, das gleich
  /// ins Protokoll käme: ohne das Wort.
  static PluginAntwort sperrAntwort(String was) => pluginFehler(
    HttpStatus.unprocessableEntity,
    'Gesperrt: $was enthält ein Wort, das ein Name sein könnte, den dieses Plugin genannt hat, '
    'oder den Pfad eines Ordners, den die KI nicht kennen soll (etwa den Ordner, in dem moocp die Downloads '
    'über Zusatzadressen ablegt). Nichts davon steht im Protokoll.',
  );

  /// Bildet einen [MoodleFehler] auf Status und Meldung ab, ohne
  /// Parameterwerte zu nennen.
  static PluginAntwort moodleFehlerAntwort(MoodleFehler x) => switch (x) {
    DownloadNotSaved() => pluginFehler(HttpStatus.internalServerError, x.meldung),
    AnfrageGesperrt() => pluginFehler(HttpStatus.forbidden, x.meldung),
    NichtAngemeldet() => nichtAngemeldet(),
    AntwortZuGross() => pluginFehler(
      HttpStatus.requestEntityTooLarge,
      '${x.meldung} Größere Inhalte über $pfadMoodleDatei in den Ordner des Plugins laden.',
    ),
    DownloadZuGross() => pluginFehler(HttpStatus.requestEntityTooLarge, x.meldung),
    _ => pluginFehler(HttpStatus.badGateway, x.meldung),
  };

  /// Nimmt den Namen der angemeldeten Lehrkraft des Profils in die
  /// Datenschutzprüfung dieses Plugins auf (E36), sobald die App ihn kennt.
  void lehrkraftSperren(String kurzname, AufrufKontext kontext, {required bool hatWegZurKi}) {
    if (!hatWegZurKi) return;
    final namen = kontext.moodle.lehrkraftNamen;
    if (namen.isNotEmpty) pruefung.namenHinzufuegen(kurzname, namen, herkunft: Herkunft.lehrkraft);
  }

  /// Prüft [texte] des Plugins gegen seine Namen und Pfade (E36), wo ein
  /// Treffer nicht an die Lehrkraft gehen kann, weil der Text gleich ins
  /// Protokoll käme. Liefert true, wenn abgelehnt ist.
  bool datenschutzGesperrt(
    PluginInfo plugin,
    PluginKontext? kontext,
    Iterable<String> texte,
    String was,
    Protokoll ziel,
  ) {
    if (kontext != null) lehrkraftSperren(plugin.kurzname, kontext.kontext, hatWegZurKi: plugin.hatWegZurKi);
    final t = pruefung.trifft(plugin.kurzname, texte);
    if (!t.name && !t.pfad) return false;
    final zusatz = switch (kontext) {
      null => '',
      _ when kontext.werkzeug != null => ', Werkzeug ${kontext.werkzeug}',
      _ when kontext.art == KontextArt.sitzung => ', Plugin-Sitzung',
      _ => ', Aktion',
    };
    ziel.eintrag(
      Art.gesperrt,
      '${plugin.aufrufer}$zusatz: '
      '$was abgelehnt (Datenschutzsperre: könnte personenbezogene Daten enthalten)',
    );
    return true;
  }

  /// Prüft `pfad` und `methode` einer lesenden Anfrage an Moodle und liefert
  /// den Moodle-Pfad ([pluginAdresse]); sonst die Antwort mit dem Fehler.
  ///
  /// With [safePathOnly] (the download through an additional address, E36)
  /// only the part of the path that the log shows ([sichererPfadImProtokoll])
  /// goes through the privacy check: what follows the script name, such as
  /// the file name of a submission, appears nowhere and so does not block.
  /// The caller then shows the path in that form only, everywhere.
  Object adressePruefen(
    PluginInfo plugin,
    PluginKontext kontext,
    Map<String, Object?> daten, {
    bool safePathOnly = false,
  }) {
    final moodle = kontext.kontext.moodle;
    final basis = moodle.basis;
    if (!moodle.anmeldungBesteht || basis == null) return nichtAngemeldet();
    final Uri uri;
    try {
      uri = pluginAdresse(daten['pfad']);
    } on FormatException catch (x) {
      kontext.kontext.protokoll.eintrag(Art.gesperrt, '${plugin.aufrufer}: Anfrage an Moodle abgewiesen (Pfad ungültig)');
      return pluginFehler(HttpStatus.badRequest, x.message);
    }
    // Pfad und Parameternamen stehen gleich im Protokoll: Sie kommen vom
    // Plugin und gehen durch die Datenschutzprüfung, roh und dekodiert.
    final namen = uri.hasQuery ? uri.query.split('&').map((t) => t.split('=').first) : const <String>[];
    final pfad = safePathOnly ? sichererPfadImProtokoll(uri) : uri.path;
    if (datenschutzGesperrt(
      plugin,
      kontext,
      [pfad, dekodiert(pfad), for (final n in namen) ...[n, dekodiert(n)]],
      'Anfrage an Moodle',
      kontext.kontext.protokoll,
    )) {
      return sperrAntwort('Der Pfad');
    }
    final methode = daten['methode'] ?? 'GET';
    if (methode != 'GET') {
      // Nur bekannte Methoden ins Protokoll: Der Text kommt vom Plugin.
      final m = _methoden.contains(methode) ? methode as String : '?';
      final ziel = !plugin.hatWegZurKi
          ? sichererPfadImProtokoll(uri)
          : safePathOnly
          ? safeAddressForLog(uri)
          : adresseOhneWerte(uri);
      kontext.kontext.protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Gesperrt: $m $ziel (nur Lesen)',
      );
      return pluginFehler(
        HttpStatus.methodNotAllowed,
        'Abgelehnt: Ein Plugin liest über die Adresse der App nur (GET). Ändern in Moodle geht über die '
        'eingebauten Werkzeuge ($pfadWerkzeug), mit Freigabe, Namensprüfung und Rücklesen.',
      );
    }
    return uri;
  }

  /// Die Antwort mit einer gelesenen Seite: Status, Inhaltstyp, Pfad nach den
  /// Umleitungen und der Text, wie ihn ein Plugin bekommt ([textFuerPlugin]).
  /// Vorher kommt der Name der Lehrkraft in die Datenschutzprüfung, falls die
  /// App ihn gerade auf dieser Seite erst gefunden hat. Große Seiten laufen
  /// auf einem eigenen Isolate ([textFuerPluginImIsolate]), damit das Fenster
  /// nicht angehalten wird (#722).
  Future<PluginAntwort> seiteFuerPlugin(
    PluginInfo plugin,
    PluginKontext kontext,
    Antwort r, {
    required bool zusatzadresse,
  }) async {
    lehrkraftSperren(plugin.kurzname, kontext.kontext, hatWegZurKi: plugin.hatWegZurKi);
    // Pfad und Protokoll nennen den Moodle-Pfad, ohne Basispfad (E40).
    final u = moodleUri(r);
    final text = await textFuerPluginImIsolate(
      text: r.text,
      inhaltstyp: r.inhaltstyp,
      zusatzadresse: zusatzadresse,
      sesskeys: [kontext.kontext.moodle.sesskeyBekannt],
    );
    if (kontext.vorbei) return kontext.abgebrochen();
    if (text == null) {
      final ziel = u == null ? '?' : (plugin.hatWegZurKi ? skriptPfad(u) : sichererPfadImProtokoll(u));
      kontext.kontext.protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Seite nicht geliefert (kein Hauptbereich): GET $ziel',
      );
      return pluginFehler(HttpStatus.badGateway, KeinHauptbereich.meldung);
    }
    if (u == null) return pluginFehler(HttpStatus.badGateway, 'Moodle-Pfad der Antwort nicht lesbar.');
    return (
      status: HttpStatus.ok,
      json: {
        'status': r.status,
        'inhaltstyp': r.inhaltstyp,
        'pfad': '${u.path}${MoodleZugang.querySicher(u)}',
        'text': text,
      },
    );
  }

  /// `POST /v1/moodle/lesen`: liest eine Seite oder Datei im lesenden Teil der
  /// Positivliste, extrahiert den Hauptbereich und entfernt den sesskey.
  Future<PluginAntwort> lesen(
    PluginInfo plugin,
    PluginKontext kontext,
    Map<String, Object?> daten,
  ) async {
    final adresse = adressePruefen(plugin, kontext, daten);
    if (adresse case final PluginAntwort fehler) return fehler;
    final moodle = kontext.kontext.moodle;
    try {
      final r = await Future.any<Antwort?>([
        moodle.lesenAls(
          PluginAufrufer(moodle, plugin.aufrufer, ohneWegZurKi: !plugin.hatWegZurKi),
          adresse as Uri,
          hoechstens: textHoechstens,
        ),
        kontext.ende.then((_) => null),
      ]);
      if (kontext.vorbei || r == null) return kontext.abgebrochen();
      return await seiteFuerPlugin(plugin, kontext, r, zusatzadresse: false);
    } on MoodleFehler catch (x) {
      return kontext.vorbei ? kontext.abgebrochen() : moodleFehlerAntwort(x);
    }
  }

  /// `POST /v1/moodle/datei`: lädt eine Datei der Instanz in den Unterordner
  /// des Plugins im Arbeitsordner bzw. (ohne Weg zur KI) in den Datenordner.
  Future<PluginAntwort> datei(
    PluginInfo plugin,
    PluginKontext kontext,
    Map<String, Object?> daten,
  ) async {
    final adresse = adressePruefen(plugin, kontext, daten);
    if (adresse case final PluginAntwort fehler) return fehler;
    final uri = adresse as Uri;
    final name = _dateiname(daten['dateiname'], uri);
    if (name == null) {
      return pluginFehler(
        HttpStatus.badRequest,
        'dateiname ist ein einfacher Dateiname ohne Ordner, ohne Steuerzeichen und ohne \\ / : * ? " < > |, '
        'höchstens 120 Zeichen, nicht mit „.“ am Anfang.',
      );
    }
    final String ordner;
    if (plugin.hatWegZurKi) {
      ordner = p.normalize(p.absolute(kontext.kontext.arbeitsordner, 'plugin-${plugin.kurzname}'));
    } else {
      final ab = ablage;
      if (ab == null) {
        return pluginFehler(HttpStatus.serviceUnavailable, 'moocp hat hier keinen Datenordner für Plugins.');
      }
      try {
        ordner = await ab.datenordner(plugin.kurzname);
      } on FileSystemException catch (x) {
        return pluginFehler(HttpStatus.internalServerError, 'Der Datenordner ließ sich nicht anlegen (${x.runtimeType}).');
      } on PrivaterOrdnerFehler {
        return pluginFehler(
          HttpStatus.internalServerError,
          'Der Datenordner ist nicht privat; moocp schreibt dort nichts.',
        );
      }
    }
    final ziel = File(p.join(ordner, name));
    if (!p.isWithin(ordner, ziel.path)) return pluginFehler(HttpStatus.badRequest, 'dateiname ist ungültig.');
    try {
      await Directory(ordner).create(recursive: true);
      if (await ziel.exists()) {
        return pluginFehler(
          HttpStatus.conflict,
          'Die Datei $name liegt schon im Ordner des Plugins; nichts überschrieben.',
        );
      }
    } on FileSystemException catch (x) {
      return pluginFehler(HttpStatus.internalServerError, 'Der Ordner $ordner ließ sich nicht anlegen (${x.runtimeType}).');
    }
    final moodle = kontext.kontext.moodle;
    final laden = moodle.herunterladenAls(
      PluginAufrufer(moodle, plugin.aufrufer, ohneWegZurKi: !plugin.hatWegZurKi),
      uri,
      ziel,
      abbruch: kontext.ende,
    );
    // Wurde die Datei im selben Augenblick fertig, in dem der Aufruf endete,
    // bleibt sie nicht liegen.
    unawaited(
      laden.then(
        (_) async {
          if (kontext.vorbei) await ziel.delete().then((_) {}, onError: (Object _) {});
        },
        onError: (Object _) {},
      ),
    );
    try {
      final bytes = await Future.any<int?>([laden, kontext.ende.then((_) => null)]);
      if (kontext.vorbei || bytes == null) return kontext.abgebrochen();
      return (status: HttpStatus.ok, json: {'datei': ziel.path, 'bytes': bytes});
    } on MoodleFehler catch (x) {
      return kontext.vorbei ? kontext.abgebrochen() : moodleFehlerAntwort(x);
    }
  }

  /// Der Dateiname für einen Download: der genannte, wenn er gültig ist,
  /// sonst null; ohne Angabe der letzte Teil des Pfads, mit „_“ statt
  /// Zeichen, die in keinen Dateinamen gehören.
  static String? _dateiname(Object? genannt, Uri uri) {
    final verboten = RegExp(r'[\x00-\x1f\x7f\\/:*?"<>|]');
    bool gueltig(String n) => n.isNotEmpty && n.length <= 120 && !n.startsWith('.') && !verboten.hasMatch(n);
    if (genannt != null) return genannt is String && gueltig(genannt) ? genannt : null;
    final letzter = uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
    var n = letzter.replaceAll(verboten, '_');
    while (n.startsWith('.')) {
      n = n.substring(1);
    }
    if (n.length > 120) n = n.substring(n.length - 120);
    return n.isEmpty ? 'datei' : n;
  }
}

/// The most bytes the app's address delivers as text. Larger content (files,
/// large exports) only goes as a download into the plugin's folder; the limit
/// keeps the answer to the plugin and the app's memory small. It applies to
/// the whole answer from Moodle, before the main region is cut out. An
/// ordinary page is far below it; a page with several questions or elements
/// that embed their own code (up to about 1.5 MB each) takes several MB and
/// must still be readable.
const textHoechstens = 16 * 1024 * 1024;

/// So lang darf der Pfad sein, den ein Plugin nennt.
const pfadHoechstens = 2048;

/// Dateien, die Personen gehören, und Sicherungen (Schritt 3 oben).
final RegExp _nutzerdateien = RegExp(r'^/pluginfile\.php/\d+/user/');

/// Files of a wiki (step 5 above). The address does not tell whether the wiki
/// belongs to everyone, to a group or to one person (A1). The built-in wiki
/// tools check that first; a plugin asks for the address directly.
final RegExp _wikiFiles = RegExp(r'^/pluginfile\.php/\d+/mod_wiki/attachments/');

/// Bekannte erste Pfadsegmente einer Moodle-Instanz (Verzeichnisse und
/// Skripte an der Wurzel). Für Plugins ohne Weg zur KI (A1, E42) und für
/// jeden Download über eine Zusatzadresse (E36) nennt das Protokoll
/// unbekannte erste Pfadteile gar nicht.
const _bekannteMoodleStartsegmente = {
  'admin', 'ai', 'analytics', 'auth', 'availability', 'backup', 'badges', 'blocks', 'blog',
  'cache', 'calendar', 'cohort', 'comment', 'communication', 'competency', 'completion',
  'contentbank', 'course', 'customfield', 'dataformat', 'enrol', 'error', 'favourites',
  'files', 'filter', 'grade', 'group', 'h5p', 'iplookup', 'lang', 'lib', 'local', 'login',
  'media', 'message', 'mnet', 'mod', 'my', 'notes', 'payment', 'pix', 'plagiarism',
  'portfolio', 'privacy', 'question', 'rating', 'report', 'reportbuilder', 'repository',
  'rss', 'search', 'sms', 'tag', 'theme', 'user', 'userpix', 'webservice',
  'index.php', 'pluginfile.php', 'draftfile.php', 'tokenpluginfile.php',
  'file.php', 'help.php', 'config.php',
};

/// Kürzt [uri] für das Protokoll eines Plugins ohne Weg zur KI (A1, E42)
/// und eines Downloads über eine Zusatzadresse (E36):
/// Skriptpfad ohne Parameternamen, bei `pluginfile.php` nur bis zum
/// Skriptnamen, und unbekannte erste Pfadteile gar nicht genannt.
String sichererPfadImProtokoll(Uri uri) {
  final segmente = uri.path.split('/').where((s) => s.isNotEmpty).toList();
  if (segmente.isEmpty) return '/';
  final erster = prozentAufgeloest(segmente.first).toLowerCase();
  if (!_bekannteMoodleStartsegmente.contains(erster)) return '(unbekannter Pfad)';
  if (erster.endsWith('.php')) return '/${segmente.first}';
  final teile = <String>[''];
  for (final s in segmente) {
    teile.add(s);
    if (prozentAufgeloest(s).toLowerCase().endsWith('.php')) return teile.join('/');
  }
  return '/${segmente.first}/';
}

/// [sichererPfadImProtokoll] plus the parameter names, never their values:
/// the address of a download through an additional address in log and
/// dialog (E36). The parameter names of the address a plugin names have
/// passed the privacy check before ([MoodleLeser.adressePruefen]); those of
/// a redirect target come from Moodle.
String safeAddressForLog(Uri uri) {
  final pfad = sichererPfadImProtokoll(uri);
  if (!uri.hasQuery) return pfad;
  return '$pfad?${parameterNamen(uri).map((n) => '$n=…').join('&')}';
}

/// Ein Plugin als Aufrufer des Moodle-Zugangs: seine Listen und seine
/// Protokollzeilen, mit seinem Namen davor.
class PluginAufrufer extends Aufrufer {
  PluginAufrufer(this._zugang, this.name, {this.ohneWegZurKi = false});

  final MoodleZugang _zugang;

  /// Wie das Plugin in Protokoll und Freigabe heißt (`Plugin „Name“`).
  final String name;

  /// Ob das Plugin keinen Weg zur KI hat (E42): Ohne Namensliste kürzt jede
  /// Protokollzeile die Adresse auf [sichererPfadImProtokoll] (Skriptpfad ohne
  /// Parameternamen, ohne unbekannte erste Pfadteile).
  final bool ohneWegZurKi;

  static const _bereich = 'Bereich ';
  static const _normalform = 'Normalform';
  static const _nutzer = 'Dateien unter user/';
  static const _wiki = 'Dateien aus Wikis';

  /// Der Anfang der Regel, wenn eine Anfrage nicht zum Kurs oder zur
  /// Aktivität eines Laufs passt ([zusatzpruefung]); dahinter steht der Grund.
  static const regelLauf = 'Lauf: ';

  /// Ob die Sperrliste der App und die Sperre für Dateien aus Wikis (Schritte
  /// 4 und 5 oben) für [uri] nicht gelten. Hier nie: Ein Plugin liest über die
  /// Adresse der App nur, was beide durchlassen. Nur eine Zusatzadresse dieses
  /// Plugins hebt sie auf (lauf.dart, moodle_schreiben.dart); die Schritte 1
  /// bis 3 gelten auch dann.
  bool sperrlisteAufgehoben(Uri uri) => false;

  /// Eine weitere Prüfung nach den Schritten 1 bis 3 und vor der Sperrliste:
  /// in einem Lauf die Bindung an seinen Kurs und seine Aktivität
  /// (lauf.dart). Liefert die Regel ([regelLauf] und der Grund) oder null.
  /// Hier keine.
  String? zusatzpruefung(Uri uri) => null;

  /// Ob [gesperrtDurch] bereits `/admin/settings.php` auf `section` prüft.
  /// Beim POST über eine Zusatzadresse steht `section` oft erst in den
  /// Formularfeldern; dort prüft [ZusatzAufrufer] zusammen mit den Feldern.
  bool get prueftAdminSettingsInGesperrtDurch => true;

  @override
  String? gesperrtDurch(Uri uri) {
    final bereich = sperrbereichDerAdresse(uri.path);
    if (bereich != null) return '$_bereich${bereich.name}';
    if (prueftAdminSettingsInGesperrtDurch) {
      final settingsBereich = adminSettingsGesperrt(uri);
      if (settingsBereich != null) return '$_bereich$settingsBereich';
    }
    final klar = prozentAufgeloest(uri.path);
    if (pfadNormalisieren(uri.path) != klar) return _normalform;
    if (_nutzerdateien.hasMatch(klar)) return _nutzer;
    if (zusatzpruefung(uri) case final regel?) return regel;
    if (sperrlisteAufgehoben(uri)) return null;
    return sperrregel(uri) ??
        sperrregel(Uri(path: klar, query: uri.hasQuery ? prozentAufgeloest(uri.query) : null)) ??
        (_wikiFiles.hasMatch(klar) ? _wiki : null);
  }

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) =>
      methode == 'GET' &&
      formular == null &&
      rumpf == null &&
      anhang == null &&
      !_mitSesskey(uri) &&
      _zugang.erlaubtZumLesen(uri);

  static bool _mitSesskey(Uri uri) =>
      uri.queryParametersAll.keys.any((k) => prozentAufgeloest(k).toLowerCase() == 'sesskey');

  bool _eigeneRegel(String regel) =>
      regel.startsWith(_bereich) ||
      regel == _normalform ||
      regel == _nutzer ||
      regel == _wiki ||
      regel.startsWith(regelLauf);

  /// The address in a log line of this caller, without values.
  String logTarget(Uri uri) => ohneWegZurKi ? sichererPfadImProtokoll(uri) : adresseOhneWerte(uri);

  @override
  String pfadImProtokoll(Uri uri) => ohneWegZurKi ? sichererPfadImProtokoll(uri) : super.pfadImProtokoll(uri);

  @override
  String sperrzeile(String methode, Uri uri, String regel) => _eigeneRegel(regel)
      ? '$name: Gesperrt für Plugins: $methode ${logTarget(uri)} ($regel)'
      : '$name: Datenschutz-Sperre: $methode ${logTarget(uri)} (Regel $regel)';

  @override
  String ablehnzeile(String methode, Uri uri, Felder? formular) =>
      '$name: Gesperrt: $methode ${logTarget(uri)}';

  // Ohne Parameterwerte, anders als bei den eingebauten Werkzeugen: Die Werte
  // wählt das Plugin, und die Positivliste prüft nicht bei jeder Adresse jeden
  // Parameter (Dateien unter pluginfile.php).
  @override
  String anfragezeile(String methode, Uri uri, Anhang? anhang) => '$name: $methode ${logTarget(uri)}';

  @override
  String sperrmeldung(Uri uri, String regel) {
    if (regel.startsWith(_bereich)) {
      return 'Gesperrt für jedes Plugin: ${uri.path} liegt im Bereich „${regel.substring(_bereich.length)}“. '
          'Anmeldung, Anmeldeverfahren, Web-Services, Zugangsschlüssel und Seiten zu Passwort und Zugangsdaten '
          'erreicht kein Plugin.';
    }
    if (regel == _normalform) {
      return 'Abgelehnt: Der Pfad enthält „//“, „\\“, „.“ oder „..“, auch prozentkodiert. '
          'Ein Plugin nennt Pfade in Normalform.';
    }
    if (regel == _nutzer) {
      return 'Gesperrt für Plugins: Dateien unter pluginfile.php/<Kontext>/user/ (Profilbilder, private Dateien, '
          'Sicherungen) liest kein Plugin. Eine Sicherung kann Nutzerdaten enthalten; nur der Ablauf der '
          'eingebauten Werkzeuge lädt sie, nachdem er das ausgeschlossen hat.';
    }
    if (regel == _wiki) {
      return 'Gesperrt für Plugins: Dateien unter pluginfile.php/<Kontext>/mod_wiki/attachments/ können aus dem '
          'Wiki einer Person oder Gruppe stammen; an der Adresse ist das nicht zu erkennen. Ein Plugin, das sie '
          'braucht, meldet sie als Zusatzadresse an.';
    }
    if (regel.startsWith(regelLauf)) {
      return 'Abgelehnt: ${regel.substring(regelLauf.length)} In einem Lauf liest ein Plugin nur, was zu Kurs und '
          'Aktivität des Laufs gehört.';
    }
    return super.sperrmeldung(uri, regel);
  }

  @override
  String ablehnmeldung(String methode, Uri uri) {
    const schreiben =
        'Ein Plugin liest über die Adresse der App nur. Ändern in Moodle geht über die eingebauten Werkzeuge '
        '(/v1/werkzeug), mit Freigabe, Namensprüfung und Rücklesen.';
    if (methode != 'GET') return 'Abgelehnt: $methode. $schreiben';
    if (_mitSesskey(uri)) {
      return 'Abgelehnt: Die Anfrage trägt den Parameter sesskey; mit ihm löst eine Adresse in Moodle eine '
          'Aktion aus. $schreiben';
    }
    if (_zugang.erlaubt(methode, uri)) {
      return 'Abgelehnt: GET ${uri.path} gehört nicht zum lesenden Teil der Positivliste von moocp. Die '
          'eingebauten Werkzeuge rufen diese Adresse nur als Schritt eines Schreibvorgangs ab, oder weil die '
          'Seite etwas ändert oder mehr zeigt, als ein Plugin roh lesen soll. $schreiben';
    }
    return 'Abgelehnt: GET ${uri.path} steht nicht auf der Positivliste von moocp, oder die Parameter passen '
        'nicht zu dem, was dort erlaubt ist. Für Plugins gilt der lesende Teil der Positivliste der '
        'eingebauten Werkzeuge, ohne Erweiterung.';
  }
}

/// Eine Seite ohne Hauptbereich: Die App liefert sie dem Plugin nicht, auch
/// nicht ersatzweise ganz.
class KeinHauptbereich implements Exception {
  const KeinHauptbereich();

  static const meldung =
      'Die Seite hat keinen Hauptbereich (#region-main). moocp liefert einem Plugin von einer Seite nur ihn, '
      'ohne Kopf, Nutzermenü, Navigation und Blöcke, und deshalb diese Seite gar nicht.';
}

/// Was ein Plugin als `text` einer Antwort von Moodle bekommt (Regeln oben).
///
/// Eine HTML-Seite (`text/html`) gibt es nur als ihren Hauptbereich
/// (`#region-main`, äußeres HTML), sonst [KeinHauptbereich]. Bei einer
/// Zusatzadresse ([zusatzadresse]) gilt das für jede ganze Seite (mit
/// `<body`); ein Stück HTML ohne `<body`, wie es Skripte von Plugins für
/// Aufrufe aus dem Browser liefern, hat weder Nutzermenü noch Blöcke noch
/// `M.cfg` und bleibt, wie es ist. Über die Adresse der App gilt die Regel für
/// jede HTML-Antwort: Die Seiten der Positivliste sind ganze Seiten.
///
/// Aus HTML, ganze Seite oder Stück, nimmt die App die Werte geheimer Felder
/// ([geheimnisseEntfernen]), auch bei einem Plugin ohne Weg zur KI. Ein Stück
/// ohne solchen Wert bleibt unverändert.
///
/// Aus jedem Text, auch JSON und reinem Text, nimmt die App den sesskey der
/// Sitzung heraus: jedes Vorkommen der [sesskeys] (der bekannte der Sitzung
/// und der aus `M.cfg` dieser Seite) und jeden Wert hinter `sesskey=` oder
/// `"sesskey":`. An seiner Stelle steht „…“.
String textFuerPlugin(Antwort r, {required bool zusatzadresse, Iterable<String?> sesskeys = const []}) =>
    textFuerPluginRoh(
      text: r.text,
      inhaltstyp: r.inhaltstyp,
      zusatzadresse: zusatzadresse,
      sesskeys: sesskeys.toList(),
      ohneHauptbereich: () => throw const KeinHauptbereich(),
    );

/// Der Moodle-Pfad zu dem Pfad, den ein Plugin nennt: ein Pfad mit
/// Parametern, relativ zur Instanz, ohne Schema, Rechnernamen, Anker und
/// Basispfad (E40). Das Ergebnis ist keine ganze Adresse; die Instanz setzt
/// erst der Moodle-Zugang davor. Wirft [FormatException] mit dem Grund; der
/// Grund nennt nie den Pfad.
Uri pluginAdresse(Object? pfad) {
  if (pfad is! String || pfad.isEmpty) {
    throw const FormatException('pfad fehlt: der Pfad an der Instanz mit Parametern, etwa „/mod/page/view.php?id=5“.');
  }
  if (pfad.length > pfadHoechstens) throw const FormatException('pfad ist länger als $pfadHoechstens Zeichen.');
  if (pfad.codeUnits.any((c) => c <= 0x20 || c == 0x7f)) {
    throw const FormatException('pfad enthält Leer- oder Steuerzeichen; sie gehören prozentkodiert hinein.');
  }
  if (!pfad.startsWith('/') || pfad.startsWith('//')) {
    throw const FormatException(
      'pfad beginnt mit genau einem „/“: ein Pfad an der Instanz des Profils, ohne Schema und Rechnernamen.',
    );
  }
  if (pfad.contains('#')) throw const FormatException('pfad trägt keinen Anker („#“).');
  final nurPfad = pfad.split('?').first;
  final klar = prozentAufgeloest(nurPfad);
  if (pfadNormalisieren(nurPfad) != klar || klar.contains(r'\')) {
    throw const FormatException(
      'pfad enthält „//“, „\\“, „.“ oder „..“, auch prozentkodiert; ein Plugin nennt Pfade in Normalform.',
    );
  }
  final Uri u;
  try {
    u = Uri.parse(pfad);
  } on FormatException {
    throw const FormatException('pfad ist keine gültige Adresse.');
  }
  if (u.hasScheme || u.hasAuthority) {
    throw const FormatException('pfad nennt kein Schema und keinen Rechner; die Instanz ist die des Profils.');
  }
  return u;
}

/// Der Moodle-Pfad einer Antwort ([Antwort.pfad], ohne Basispfad) als Uri,
/// für Vergleiche, das Antwortfeld `pfad` und das Protokoll. Wirft nie:
/// `null` heißt, der Pfad ist nicht lesbar, und wer ihn braucht, lehnt ab.
/// Nach einem gesendeten POST darf hier keine Ausnahme entstehen, sonst ginge
/// `geschrieben: true` in einem Fehler verloren.
Uri? moodleUri(Antwort r) => Uri.tryParse(r.pfad);
