// Ein Plugin schreibt über eine Zusatzadresse (E36): eine Seite der Instanz,
// die es in seiner Beschreibungsdatei mit der Art „schreiben“ angemeldet und
// der die Lehrkraft mit seinem Stand zugestimmt hat (E35). Für dieses Plugin
// hebt sie die Sperrliste der App auf, für kein anderes und nie für die
// eingebauten Werkzeuge. Die Funktionen der Adresse der App dazu stehen in
// app_adresse.dart; hier stehen die Regeln.
//
// Ablauf, beide Schritte nur mit dem Token eines laufenden Aufrufs:
//
//  1. Freigabe: Das Plugin nennt Methode (nur POST), Pfad samt Parametern,
//     die Formularfelder, Titel und Zusammenfassung. moocp prüft alles, was
//     sich ohne Dialog prüfen lässt, und lehnt ohne Dialog ab, was nicht
//     erlaubt ist, und was Code ohne Abschottung in den Formularwerten
//     enthält, wenn das Plugin keine Codeausnahme (E43, `code_ausnahme` mit
//     Begründung, bestätigt in der Codewarnung) angefordert hat. Dann fragt es die Lehrkraft nach ihrer Freigabestufe im
//     Profil (`ab`, Vorgabe `mittel`; `ab: keine` fragt immer) und gibt bei
//     Freigabe eine Kennung zurück (ohne Dialog mit `ohneFrage: true`). Einzige
//     Ausnahme ist der
//     Testbetrieb (E35): in einem Lauf, dessen Kurs ein gebundener Testkurs
//     ist und zu dem die Adresse passt (app_adresse.dart, McpDienst).
//  2. Schreiben: Das Plugin nennt die Kennung und noch einmal Methode, Pfad
//     und Formularfelder; moocp sendet genau das, mit seiner Sitzung und dem
//     sesskey, den es selbst einsetzt.
//
// Woran die Freigabe gebunden ist: an den Aufruf, in dem sie erteilt wurde
// (die Kennung liegt bei ihm und verfällt mit ihm), an die Methode, an den
// Pfad samt Parametern als Text, Zeichen für Zeichen, und an eine
// SHA-256-Summe über die Formularfelder in ihrer Reihenfolge ([felderSumme]).
// Die Felder stehen also schon bei der Freigabe fest: Gesendet wird nur, wozu
// die Zusammenfassung gehört, die die Lehrkraft gelesen hat. Die Kennung gilt
// einmal; jeder Versuch mit ihr verbraucht sie, auch einer, der nicht passt.
// Sie ist zufällig (32 Bytes) und steht in keinem Protokoll.
//
// Geprüft wird die Adresse und jedes Umleitungsziel, in dieser Reihenfolge:
// die für jedes Plugin gesperrten Bereiche (adressmuster.dart), die
// Normalform des Pfads, Dateien unter `pluginfile.php/<Kontext>/user/`
// (moodle_lesen.dart), dann: Passt der normalisierte Pfad zu einer
// Zusatzadresse dieses Plugins mit der Art „schreiben“, gilt die Sperrliste
// nicht, sonst gilt sie unverändert. Was auf keiner Liste steht, lehnt moocp
// ohne Dialog ab, bevor es fragt.
//
// Umleitungen nach dem POST (Moodle antwortet auf ein Formular meist mit
// einer): Gefolgt wird mit GET, ohne sesskey, wenn das Ziel eine
// Zusatzadresse dieses Plugins mit der Art „schreiben“ ist oder nach den
// Regeln für das Lesen über die Adresse der App lesbar ist (der lesende Teil
// der Positivliste, moodle_lesen.dart). Eine Zusatzadresse mit der Art
// „schreiben“ genügt, weil die Lehrkraft dem Plugin diese Seite als Teil
// seines Schreibvorgangs zugestimmt hat und Moodle nach dem Speichern meist
// genau dorthin zurückführt. Eine mit der Art „lesen“ genügt nur in einem
// Lauf (lauf.dart), in dem moocp den Kurs kennt und die Namen seiner
// Teilnehmenden für die Datenschutzprüfung geladen hat (E36), und nur, wenn das
// Ziel zu Kurs und Aktivität des Laufs passt; außerhalb eines Laufs wird
// solch einem Ziel nicht gefolgt. Wird einer Umleitung nicht gefolgt, sagt
// die Antwort, dass der Schreibvorgang schon gesendet ist.
//
// Den Inhalt der Antwort (die Seite nach dem POST oder das Ziel der
// Umleitung) bekommt das Plugin nur in einem Lauf und nur, wenn diese Seite
// zu Kurs und Aktivität des Laufs passt (laufBindungVerletzt, beim POST mit
// den Formularfeldern): Hinter einer Zusatzadresse ist mit Namen zu rechnen,
// und nur im Lauf stehen die Namen des Kurses in der Datenschutzprüfung. Sonst
// bekommt es nur Status und Pfad bis zum Skriptnamen ([inhaltNurImLauf]).
// Schreiben selbst geht auch ohne Lauf.
//
// Lesen über eine Zusatzadresse mit der Art „lesen“ ([ZusatzLeser]) gibt es
// nur in einem Lauf: mit GET, ohne sesskey, mit denselben Prüfungen wie oben
// und dazu der Bindung an Kurs und Aktivität des Laufs (laufBindungVerletzt)
// für die Adresse und jedes Umleitungsziel. Gefolgt wird einer Umleitung zu
// einer Zusatzadresse „lesen“ dieses Plugins oder zu einer Seite, die ein
// Plugin ohnehin lesen darf, beides nur, wenn sie zum Lauf passt.
//
// Der sesskey: moocp setzt ihn als Formularfeld ein. Ein Plugin schickt ihn
// nie selbst mit, weder als Feld noch als Parameter ([istSesskey]); es
// bekommt ihn auch nicht gesondert.
//
// Protokoll (A4): Methode, Pfad bis zum Skriptnamen ([skriptAdresse]), die
// Namen der Parameter und der Status; nie Werte, nie Formularfelder, nie der
// Rest des Pfads hinter dem Skriptnamen. Pfad, Parameter- und Feldnamen gehen
// vorher durch die Datenschutzprüfung (app_adresse.dart).
//
// Zurücklesen und das Urteil `verified` (A3) sind Sache des Plugins: moocp
// kann den Inhalt fremder Formulare nicht beurteilen. Die Antwort an die KI
// kennzeichnet moocp deshalb ([zusatzKennzeichnung], laufende_plugins.dart).

import 'dart:io';

import '../codewarnung.dart' show CodeBefund, Codewarnung;
import '../freigabe.dart' show ApprovalOperation, Bestaetigungen, testfreigabeHinweis;
import '../mcp/werkzeugquelle.dart';
import '../moodle/codeausnahme.dart';
import '../moodle/elemente.dart' show codeImTextBefunde, codeMeldung;
import '../moodle/moodle_zugang.dart';
import '../protokoll.dart';
import 'adressmuster.dart';
import 'beschreibung.dart';
import 'dialoge.dart' show dialogTextHoechstens, dialogTitelHoechstens;
import 'feldform.dart';
import 'klartext.dart';
import 'lauf.dart';
import 'moodle_lesen.dart';
import 'moodle_schreiben/texte.dart';
export 'moodle_schreiben/texte.dart';

export 'lauf.dart' show ZusatzLeser;
export 'moodle_lesen.dart' show istSesskey, parameterNamen, skriptAdresse, skriptPfad, zusatzadresseFuer;

/// Ein Plugin, das über eine seiner Zusatzadressen schreibt, als Aufrufer des
/// Moodle-Zugangs: der freigegebene POST ([umleitung] false) oder das GET auf
/// ein Umleitungsziel danach ([umleitung] true). Regeln oben.
class ZusatzAufrufer extends PluginAufrufer {
  ZusatzAufrufer(
    super.zugang,
    super.name,
    this.zusatzadressen, {
    required this.umleitung,
    this.lauf,
    this.ohneLauf = false,
  }) : super(ohneWegZurKi: ohneLauf);

  /// Alle Zusatzadressen des Plugins aus seinem zugestimmten Stand; wirksam
  /// sind hier die mit der Art „schreiben“ und, bei einer Umleitung in einem
  /// Lauf oder ohne Weg zur KI ([ohneLauf]), die mit der Art „lesen“.
  final List<Zusatzadresse> zusatzadressen;
  final bool umleitung;

  /// Der Lauf des Aufrufs, in dem geschrieben wird; null ohne Lauf.
  final Lauf? lauf;

  /// Ob das Plugin ohne Weg zur KI arbeitet und deshalb ohne Lauf über
  /// lesende Zusatzadressen lesen darf (E42).
  final bool ohneLauf;

  /// Die Zusatzadresse mit der Art „schreiben“, zu der [uri] passt.
  Zusatzadresse? zusatzadresse(Uri uri) => zusatzadresseFuer(zusatzadressen, uri, ZugriffsArt.schreiben);

  /// Die Zusatzadresse mit der Art „lesen“, zu der ein Umleitungsziel [uri]
  /// passt, in einem laufenden Lauf oder bei [ohneLauf]; sonst null.
  /// Für ein Plugin mit Weg zur KI (`!ohneLauf`) sind Admin-Adressen auch als
  /// Lese-Umleitungsziel gesperrt (E42).
  Zusatzadresse? leseadresse(Uri uri) {
    if (!umleitung || zusatzadresse(uri) != null) return null;
    if (!ohneLauf) {
      if (istAdminPfad(uri.path)) return null;
      final l = lauf;
      if (l == null || l.vorbei) return null;
    }
    return zusatzadresseFuer(zusatzadressen, uri, ZugriffsArt.lesen);
  }

  @override
  bool get prueftAdminSettingsInGesperrtDurch => umleitung;

  @override
  bool sperrlisteAufgehoben(Uri uri) => zusatzadresse(uri) != null || leseadresse(uri) != null;

  /// Ein Umleitungsziel, das nur als Zusatzadresse „lesen“ erreichbar ist,
  /// muss zu Kurs und Aktivität des Laufs passen (außer bei [ohneLauf]).
  @override
  String? zusatzpruefung(Uri uri) {
    if (ohneLauf || leseadresse(uri) == null) return null;
    final grund = laufBindungVerletzt(lauf!, uri);
    return grund == null ? null : '${PluginAufrufer.regelLauf}$grund';
  }

  static bool _sesskeyInAdresse(Uri uri) => parameterNamen(uri).any(istSesskey);

  @override
  bool erlaubt(String methode, Uri uri, Felder? formular, String? rumpf, Anhang? anhang) {
    if (rumpf != null || anhang != null || _sesskeyInAdresse(uri)) return false;
    if (adminSettingsGesperrt(uri, felder: formular) != null) return false;
    if (!umleitung) return methode == 'POST' && formular != null && zusatzadresse(uri) != null;
    return methode == 'GET' &&
        formular == null &&
        (zusatzadresse(uri) != null || leseadresse(uri) != null || super.erlaubt(methode, uri, null, null, null));
  }

  /// Die Adresse, auf den Skriptnamen gekürzt: Damit nennen auch die Zeilen
  /// der Ablehnung den Rest des Pfads nicht.
  static Uri _gekuerzt(Uri uri) => uri.replace(path: skriptPfad(uri));

  @override
  String pfadImProtokoll(Uri uri) => ohneWegZurKi ? sichererPfadImProtokoll(uri) : skriptPfad(uri);

  @override
  String anfragezeile(String methode, Uri uri, Anhang? anhang) =>
      zusatzadresse(uri) != null || leseadresse(uri) != null
      ? '$name, Zusatzadresse: $methode ${ohneWegZurKi ? sichererPfadImProtokoll(uri) : skriptAdresse(uri)}'
      : super.anfragezeile(methode, uri, anhang);

  @override
  String sperrzeile(String methode, Uri uri, String regel) => super.sperrzeile(methode, _gekuerzt(uri), regel);

  @override
  String ablehnzeile(String methode, Uri uri, Felder? formular) =>
      super.ablehnzeile(methode, _gekuerzt(uri), formular);

  @override
  String ablehnmeldung(String methode, Uri uri) {
    if (umleitung) return super.ablehnmeldung(methode, uri);
    if (_sesskeyInAdresse(uri)) {
      return 'Abgelehnt: Die Adresse trägt den Parameter sesskey. Den setzt moocp selbst ein; ein Plugin schickt '
          'ihn nie mit.';
    }
    if (zusatzadresseFuer(zusatzadressen, uri, ZugriffsArt.lesen) != null) {
      return 'Abgelehnt: ${uri.path} ist eine Zusatzadresse dieses Plugins mit der Art „lesen“. Geschrieben wird '
          'nur über eine Zusatzadresse mit der Art „schreiben“.';
    }
    return 'Abgelehnt: ${uri.path} ist keine Zusatzadresse dieses Plugins mit der Art „schreiben“. Über die '
        'Adresse der App schreibt ein Plugin nur dorthin, mit Freigabe der Lehrkraft; was die Positivliste von '
        'moocp erlaubt, ändert es über die eingebauten Werkzeuge (/v1/werkzeug).';
  }
}

/// Eine geprüfte Anfrage zum Schreiben über eine Zusatzadresse.
typedef _Geprueft = ({Uri uri, Felder felder, Zusatzadresse zusatzadresse});

/// Der geprüfte Kopf einer Freigabeanfrage: Titel, Zusammenfassung, Stufe.
typedef _ApprovalHead = ({String titel, String zusammenfassung, Bestaetigungen ab});

/// Tiefes, zustandskapselndes Plugin-Laufzeitmodul für das Schreiben über
/// Zusatzadressen (`/v1/moodle/zusatz/freigabe`,
/// `/v1/moodle/zusatz/sammelfreigabe`, `/v1/moodle/zusatz/schreiben`):
/// kapselt Einzel- und Sammelfreigaben (E45), Codewarnungs-Ausnahmen (E43),
/// Kennungs-Ausgabe/-Einlösung und Schreibzähler je Kontext.
class ZusatzSchreiber {
  ZusatzSchreiber({
    required this._leser,
    Lauf? Function()? laufend,
  }) : _laufend = laufend ?? _keinLauf;

  static Lauf? _keinLauf() => null;

  static const _abZusatzFehler =
      'ab ist ungültig: erlaubt sind „mittel“ (Vorgabe) oder „keine“ (auf jeder Stufe fragen). '
      'Schreiben über eine Zusatzadresse fragt immer mindestens ab „mittel“.';

  final MoodleLeser _leser;
  final Lauf? Function() _laufend;

  /// Die Freigaben zum Schreiben über eine Zusatzadresse, die in diesem
  /// Kontext erteilt wurden und noch nicht benutzt sind, nach ihrer Kennung.
  /// Sie verfallen mit dem Kontext. Die Kennungen sind geheim wie das Token.
  final _kennungen = <String, ({String pfad, String summe, Lauf? testlauf, bool ohneFrage})>{};

  int _schreibvorgaenge = 0;
  int _testSchreibvorgaenge = 0;
  int _ohneFrageSchreibvorgaenge = 0;

  /// Wie viele Schreibvorgänge über eine Zusatzadresse in diesem Kontext an
  /// Moodle gesendet sind (auch solche, bei denen unklar ist, ob sie ankamen).
  int get schreibvorgaenge => _schreibvorgaenge;

  /// Wie viele davon der Testbetrieb automatisch freigegeben hat.
  int get testSchreibvorgaenge => _testSchreibvorgaenge;

  /// Wie viele davon wegen der Freigabestufe der Lehrkraft ohne Dialog
  /// gesendet wurden.
  int get ohneFrageSchreibvorgaenge => _ohneFrageSchreibvorgaenge;

  /// Lässt alle noch offenen Freigabe-Kennungen dieses Kontexts verfallen.
  /// Die Zähler bleiben für die abschließende Kennzeichnung lesbar.
  void verfallen() => _kennungen.clear();

  void _zaehlerAendern(int delta, {required bool test, required bool ohneFrage}) {
    _schreibvorgaenge += delta;
    if (test) _testSchreibvorgaenge += delta;
    if (ohneFrage) _ohneFrageSchreibvorgaenge += delta;
  }

  /// Prüft eine Anfrage zum Schreiben über eine Zusatzadresse, für die
  /// Freigabe wie für das Schreiben: angemeldet, Methode, Pfad,
  /// Formularfelder, Datenschutzprüfung, sesskey, Sperrliste und
  /// Zusatzadresse.
  Object _zusatzPruefen(PluginInfo plugin, PluginKontext kontext, Map<String, Object?> daten) {
    final moodle = kontext.kontext.moodle;
    final basis = moodle.basis;
    final protokoll = kontext.kontext.protokoll;
    if (!moodle.anmeldungBesteht || basis == null) return MoodleLeser.nichtAngemeldet();
    if (daten['methode'] != 'POST') {
      protokoll.eintrag(Art.gesperrt, '${plugin.aufrufer}: Schreiben über eine Zusatzadresse abgewiesen (Methode)');
      return pluginFehler(
        HttpStatus.methodNotAllowed,
        'methode ist „POST“: Über eine Zusatzadresse schreibt ein Plugin nur mit POST und Formularfeldern. '
        'Dateien hochladen geht nicht.',
      );
    }
    final Uri uri;
    final Felder felder;
    try {
      uri = pluginAdresse(daten['pfad']);
      felder = felderAusJson(daten['felder']);
    } on FormatException catch (x) {
      protokoll.eintrag(Art.gesperrt, '${plugin.aufrufer}: Schreiben über eine Zusatzadresse abgewiesen (Anfrage ungültig)');
      return pluginFehler(HttpStatus.badRequest, x.message);
    }
    if (_leser.datenschutzGesperrt(
      plugin,
      kontext,
      [
        uri.path,
        MoodleLeser.dekodiert(uri.path),
        for (final n in parameterNamen(uri)) ...[n, MoodleLeser.dekodiert(n)],
        for (final f in felder) f.key,
      ],
      'Anfrage an Moodle',
      protokoll,
    )) {
      return MoodleLeser.sperrAntwort('Der Pfad, ein Parametername oder ein Feldname');
    }
    final pruefer = ZusatzAufrufer(
      moodle,
      plugin.aufrufer,
      plugin.zusatzadressen,
      umleitung: false,
      ohneLauf: !plugin.hatWegZurKi,
    );
    final settingsBereich = adminSettingsGesperrt(uri, felder: felder);
    final regel = pruefer.gesperrtDurch(uri) ?? (settingsBereich == null ? null : 'Bereich $settingsBereich');
    if (regel != null) {
      protokoll.eintrag(Art.gesperrt, pruefer.sperrzeile('POST', uri, regel));
      return pluginFehler(HttpStatus.forbidden, pruefer.sperrmeldung(uri, regel));
    }
    final zusatzadresse = pruefer.zusatzadresse(uri);
    if (zusatzadresse == null || !pruefer.erlaubt('POST', uri, felder, null, null)) {
      protokoll.eintrag(Art.gesperrt, pruefer.ablehnzeile('POST', uri, felder));
      return pluginFehler(HttpStatus.forbidden, pruefer.ablehnmeldung('POST', uri));
    }
    return (uri: uri, felder: felder, zusatzadresse: zusatzadresse);
  }

  /// `POST /v1/moodle/zusatz/freigabe`: Schritt 1 eines Schreibvorgangs über
  /// eine Zusatzadresse, inklusive Code-Prüfung / Codeausnahme (E43),
  /// Adminbereich-Pflichtfrage (E42) und Testbetrieb-Laufbindung.
  Future<PluginAntwort> freigabeAnfragen(
    PluginInfo plugin,
    PluginKontext kontext,
    Map<String, Object?> daten,
  ) async {
    final geprueft = _zusatzPruefen(plugin, kontext, daten);
    if (geprueft case final PluginAntwort fehler) return fehler;
    final operation = geprueft as _Geprueft;
    final (:uri, :felder, :zusatzadresse) = operation;
    final head = _approvalHead(daten);
    if (head case final PluginAntwort headError) return headError;
    final (:titel, :zusammenfassung, ab: abAnfrage) = head as _ApprovalHead;
    final istAdmin = istAdminPfad(uri.path) || zusatzadresse.istAdmin;
    // Adminbereich: immer fragen, auf jeder Stufe und auch im Testbetrieb nie
    // automatisch freigeben (E42).
    final ab = istAdmin ? Bestaetigungen.keine : abAnfrage;
    // Code in den Formularwerten (E43): Das Plugin sendet sie ungeprüft an
    // Moodle, also prüft moocp sie hier auf dieselben Regeln wie jeden Text.
    final code = _codeFindings(felder);
    // Ist code_ausnahme gesetzt, wird die Begründung vorab geprüft, wie bei den
    // Werkzeugen, auch wenn sie ohne Befund nichts bewirkt.
    String? begruendung;
    if (daten['code_ausnahme'] != null) {
      try {
        begruendung = begruendungAus(daten['code_ausnahme']);
      } on MoodleFehler catch (x) {
        return pluginFehler(HttpStatus.badRequest, x.meldung);
      }
    }
    if (code.isEmpty) {
      begruendung = null;
    } else if (begruendung == null) {
      kontext.protokollzeile(plugin, 'Schreiben über eine Zusatzadresse abgewiesen (Code in den Formularfeldern)');
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt, nichts gesendet: Code ohne Abschottung in den Formularfeldern.\n'
        '${codeMeldung(code)}\n$codeAusnahmeHinweis\n'
        'Eine Codeausnahme fordert ein Plugin mit dem Feld code_ausnahme (Begründung) in dieser Anfrage an.',
      );
    }
    return kontext.dialogSperre.einzeln(plugin, kontext, () async {
      var codeausnahme = false;
      if (begruendung != null) {
        Future<CodewarnungAusgang> codeFragen() => kontext.kontext.codewarnung(
          warnung: Codewarnung(
            werkzeug: 'Schreiben über eine Zusatzadresse (POST '
                '${plugin.hatWegZurKi ? skriptAdresse(uri) : sichererPfadImProtokoll(uri)})',
            befunde: code,
            begruendung: begruendung!,
          ),
          abbruch: kontext.ende,
          aufrufer: plugin.aufrufer,
        );
        final codeAusgang = await (kontext.uhr?.waehrendPause(codeFragen) ?? codeFragen());
        codeausnahme = codeAusgang == CodewarnungAusgang.erteilt && !kontext.vorbei;
        final verworfen = codeAusgang == CodewarnungAusgang.abgelehnt && !kontext.vorbei ? 'abgelehnt' : 'abgebrochen';
        kontext.protokollzeile(
          plugin,
          'Codeausnahme zum Schreiben über eine Zusatzadresse -- ${codeausnahme ? 'erteilt' : verworfen}',
        );
        if (!codeausnahme) {
          return (status: HttpStatus.ok, json: <String, Object?>{'ausgang': verworfen});
        }
      }
      final lauf = _testRunFor(istAdmin, [operation]);
      Future<PluginFreigabeAusgang> fragen() => kontext.kontext.pluginFreigabe(
        titel: titel,
        zusammenfassung: zusammenfassung,
        ab: ab,
        abbruch: kontext.ende,
        aufrufer: plugin.aufrufer,
        punkte: zusatzFreigabePunkte(uri, felder, zusatzadresse),
        protokolltitel: istAdmin
            ? 'Schreiben im Adminbereich über eine Zusatzadresse eines Plugins'
            : 'Schreiben über eine Zusatzadresse eines Plugins',
        laufKurs: lauf?.kurs,
      );
      final ausgang = await (kontext.uhr?.waehrendPause(fragen) ?? fragen());
      final (:erteilt, :automatisch, :ohneFrage, :wort, :ausgangText) = _approvalOutcome(
        ausgang,
        ab: ab,
        istAdmin: istAdmin,
        lauf: lauf,
        kontext: kontext,
      );
      kontext.protokollzeile(
        plugin,
        'Freigabe zum Schreiben über eine Zusatzadresse (POST '
        '${plugin.hatWegZurKi ? skriptAdresse(uri) : sichererPfadImProtokoll(uri)}) -- $wort',
      );
      if (!erteilt) return (status: HttpStatus.ok, json: <String, Object?>{'ausgang': ausgangText});
      final kennung = aufrufToken();
      _kennungen[kennung] = (
        pfad: daten['pfad'] as String,
        summe: felderSumme(felder),
        testlauf: automatisch ? lauf : null,
        ohneFrage: ohneFrage,
      );
      return (
        status: HttpStatus.ok,
        json: <String, Object?>{
          'ausgang': ausgangText,
          'kennung': kennung,
          if (ohneFrage) 'ohneFrage': true,
          if (codeausnahme) 'code_ausnahme': true,
          if (automatisch) ...{'testbetrieb': true, 'hinweis': testfreigabeHinweis},
        },
      );
    });
  }

  /// `POST /v1/moodle/zusatz/sammelfreigabe`: Schritt 1 für mehrere
  /// Schreibvorgänge über Zusatzadressen in einem Dialog (E45).
  Future<PluginAntwort> sammelfreigabeAnfragen(
    PluginInfo plugin,
    PluginKontext kontext,
    Map<String, Object?> daten,
  ) async {
    final moodle = kontext.kontext.moodle;
    if (!moodle.anmeldungBesteht || moodle.basis == null) return MoodleLeser.nichtAngemeldet();
    final head = _approvalHead(daten);
    if (head case final PluginAntwort headError) return headError;
    final (:titel, :zusammenfassung, ab: requestedAb) = head as _ApprovalHead;
    final raw = daten['vorgaenge'];
    if (raw is! List || raw.isEmpty) {
      return pluginFehler(HttpStatus.badRequest, 'vorgaenge fehlt: eine Liste mit mindestens einem Schreibvorgang.');
    }
    if (raw.length > collectiveOperationsMax) {
      return pluginFehler(
        HttpStatus.badRequest,
        'Zu viele Vorgänge: höchstens $collectiveOperationsMax in einer Sammelfreigabe, es sind ${raw.length}. '
        'moocp kürzt nichts; das Plugin teilt sie auf mehrere Sammelfreigaben auf.',
      );
    }
    PluginAntwort rejected(int status, int nr, String text) {
      kontext.protokollzeile(plugin, 'Sammelfreigabe abgewiesen (Vorgang $nr)');
      return pluginFehler(status, 'Vorgang $nr: $text');
    }

    final checked = <_Geprueft>[];
    final operations = <ApprovalOperation>[];
    for (final (i, o) in raw.indexed) {
      final nr = i + 1;
      if (o is! Map) {
        return rejected(HttpStatus.badRequest, nr, 'Ein Vorgang ist ein Objekt mit methode, pfad, felder und zeile.');
      }
      final line = o['zeile'];
      if (line is! String || lacksVisibleCharacter(line)) {
        return rejected(HttpStatus.badRequest, nr, 'zeile fehlt: eine Zeile Text, die sagt, was dieser Vorgang tut.');
      }
      final length = line.runes.length;
      if (length > collectiveLineMax) {
        return rejected(
          HttpStatus.badRequest,
          nr,
          'zeile ist zu lang: höchstens $collectiveLineMax Zeichen, es sind $length. moocp kürzt nichts.',
        );
      }
      if (hasForbiddenCharacters(line)) {
        return rejected(
          HttpStatus.badRequest,
          nr,
          'zeile ist eine einzelne Zeile ohne Zeilenwechsel, Steuer-, Format- und Trennzeichen, ohne leer '
          'aussehende Zeichen und mit höchstens zwei Akzentzeichen hintereinander.',
        );
      }
      if (mimicsMoocpLabel(line)) {
        return rejected(
          HttpStatus.badRequest,
          nr,
          'zeile darf nicht „moocp:“ enthalten: Mit diesem Wort kennzeichnet moocp, was es selbst ermittelt hat.',
        );
      }
      final r = _zusatzPruefen(plugin, kontext, o.cast<String, Object?>());
      if (r case final PluginAntwort error) return rejected(error.status, nr, error.json['fehler'] as String);
      final g = r as _Geprueft;
      final fieldCount = {...g.felder.map((f) => f.key)}.length;
      if (fieldCount > collectiveFieldsPerOperationMax) {
        return rejected(
          HttpStatus.badRequest,
          nr,
          'Zu viele verschiedene Feldnamen: höchstens $collectiveFieldsPerOperationMax in einem Vorgang einer '
          'Sammelfreigabe, es sind $fieldCount. moocp kürzt nichts.',
        );
      }
      final code = _codeFindings(g.felder);
      if (code.isNotEmpty) {
        return rejected(
          HttpStatus.forbidden,
          nr,
          'Abgelehnt, nichts gesendet: Code ohne Abschottung in den Formularfeldern.\n'
          '${codeMeldung(code)}\n'
          'Eine Sammelfreigabe kennt keine Codeausnahme (code_ausnahme wird nicht gelesen); ein Vorgang mit Code '
          'geht nur einzeln über $pfadZusatzFreigabe.',
        );
      }
      checked.add(g);
      operations.add((
        address: 'POST ${skriptAdresse(g.uri)}',
        fields: [...{...g.felder.map((f) => f.key)}],
        line: einzeilig(line, collectiveLineMax),
      ));
    }
    final fieldShapes = {for (final g in checked) ...g.felder.map((f) => fieldNameShape(f.key))};
    if (fieldShapes.length > collectiveFieldShapesMax) {
      kontext.protokollzeile(plugin, 'Sammelfreigabe abgewiesen (zu viele Formen von Feldnamen)');
      return pluginFehler(
        HttpStatus.badRequest,
        'Zu viele verschiedene Formen von Feldnamen: höchstens $collectiveFieldShapesMax über alle Vorgänge, es '
        'sind ${fieldShapes.length}. Zwei Namen, die sich nur in Zahlen unterscheiden (feld12_wert und '
        'feld13_wert), haben dieselbe Form. moocp kürzt nichts; das Plugin teilt die Vorgänge auf mehrere '
        'Sammelfreigaben auf.',
      );
    }
    final istAdmin = checked.any((g) => istAdminPfad(g.uri.path) || g.zusatzadresse.istAdmin);
    final ab = istAdmin ? Bestaetigungen.keine : requestedAb;
    final count = checked.length;
    final countText = count == 1 ? '1 Vorgang' : '$count Vorgänge';
    return kontext.dialogSperre.einzeln(plugin, kontext, () async {
      final lauf = _testRunFor(istAdmin, checked);
      Future<PluginFreigabeAusgang> fragen() => kontext.kontext.pluginFreigabe(
        titel: titel,
        zusammenfassung: zusammenfassung,
        ab: ab,
        abbruch: kontext.ende,
        aufrufer: plugin.aufrufer,
        punkte: collectiveApprovalFacts(checked),
        operations: operations,
        protokolltitel: istAdmin
            ? 'Schreiben im Adminbereich über Zusatzadressen eines Plugins ($countText)'
            : 'Schreiben über Zusatzadressen eines Plugins ($countText)',
        laufKurs: lauf?.kurs,
      );
      final ausgang = await (kontext.uhr?.waehrendPause(fragen) ?? fragen());
      final (:erteilt, :automatisch, :ohneFrage, :wort, :ausgangText) = _approvalOutcome(
        ausgang,
        ab: ab,
        istAdmin: istAdmin,
        lauf: lauf,
        kontext: kontext,
      );
      kontext.protokollzeile(plugin, 'Sammelfreigabe zum Schreiben über Zusatzadressen ($countText) -- $wort');
      if (!erteilt) return (status: HttpStatus.ok, json: <String, Object?>{'ausgang': ausgangText});
      final ids = <String>[];
      for (final (i, g) in checked.indexed) {
        final id = aufrufToken();
        _kennungen[id] = (
          pfad: (raw[i] as Map)['pfad'] as String,
          summe: felderSumme(g.felder),
          testlauf: automatisch ? lauf : null,
          ohneFrage: ohneFrage,
        );
        ids.add(id);
      }
      return (
        status: HttpStatus.ok,
        json: <String, Object?>{
          'ausgang': ausgangText,
          'kennungen': ids,
          if (ohneFrage) 'ohneFrage': true,
          if (automatisch) ...{'testbetrieb': true, 'hinweis': testfreigabeHinweis},
        },
      );
    });
  }

  /// `POST /v1/moodle/zusatz/schreiben`: Schritt 2 eines Schreibvorgangs über
  /// eine Zusatzadresse. Verbraucht die Kennung sofort, prüft Bindung an Pfad,
  /// Felder und ggf. Testlauf, zählt Schreibvorgänge (auch auf [mitbetroffen]
  /// laufenden KI-Aufrufen desselben Plugins im selben Profil) und sendet den
  /// POST mit eigenem sesskey.
  Future<PluginAntwort> schreiben(
    PluginInfo plugin,
    PluginKontext kontext,
    Map<String, Object?> daten, {
    Iterable<ZusatzSchreiber> Function()? mitbetroffen,
  }) async {
    final protokoll = kontext.kontext.protokoll;
    final k = daten['kennung'];
    // Verbraucht, bevor irgendetwas anderes geprüft wird: Auch ein Versuch,
    // der nicht passt, kostet die Freigabe.
    final freigabe = k is String ? _kennungen.remove(k) : null;
    if (freigabe == null) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Schreiben über eine Zusatzadresse ohne gültige Freigabe abgewiesen',
      );
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: Ohne gültige Kennung schreibt moocp nicht über eine Zusatzadresse. '
        'Erst $pfadZusatzFreigabe oder $pathCollectiveApproval; die Kennung daraus gilt einmal und nur in '
        '${kontext.art.dativ}. Nichts gesendet.',
      );
    }
    final geprueft = _zusatzPruefen(plugin, kontext, daten);
    if (geprueft case final PluginAntwort fehler) return fehler;
    final (:uri, :felder, zusatzadresse: _) = geprueft as _Geprueft;
    if (daten['pfad'] != freigabe.pfad || felderSumme(felder) != freigabe.summe) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Schreiben über eine Zusatzadresse abgewiesen: POST '
        '${plugin.hatWegZurKi ? skriptAdresse(uri) : sichererPfadImProtokoll(uri)} passt nicht zur Freigabe',
      );
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: Pfad, Parameter oder Formularfelder passen nicht zu dem, was die Lehrkraft freigegeben hat. '
        'Die Kennung ist verbraucht. Nichts gesendet.',
      );
    }
    final testlauf = freigabe.testlauf;
    if (testlauf != null && !identical(_laufend(), testlauf)) {
      protokoll.eintrag(
        Art.gesperrt,
        '${plugin.aufrufer}: Schreiben über eine Zusatzadresse abgewiesen: Der Lauf der automatischen Freigabe '
        'des Testbetriebs ist zu Ende',
      );
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: Die automatische Freigabe des Testbetriebs galt nur in dem Lauf, in dem sie erteilt wurde, und '
        'der ist zu Ende. Die Kennung ist verbraucht. Nichts gesendet.',
      );
    }
    if (kontext.vorbei) return kontext.abgebrochen();
    final moodle = kontext.kontext.moodle;
    final String sesskey;
    try {
      sesskey = await moodle.sesskey();
    } on MoodleFehler catch (x) {
      return kontext.vorbei ? kontext.abgebrochen() : MoodleLeser.moodleFehlerAntwort(x);
    }
    if (kontext.vorbei) return kontext.abgebrochen();
    final schreiber = ZusatzAufrufer(
      moodle,
      plugin.aufrufer,
      plugin.zusatzadressen,
      umleitung: false,
      ohneLauf: !plugin.hatWegZurKi,
    );
    final betroffene = mitbetroffen?.call().toList(growable: false) ?? const <ZusatzSchreiber>[];
    final ohneFrage = freigabe.ohneFrage;
    final istTest = testlauf != null;
    _zaehlerAendern(1, test: istTest, ohneFrage: ohneFrage);
    for (final x in betroffene) {
      x._zaehlerAendern(1, test: istTest, ohneFrage: ohneFrage);
    }
    const verbraucht = 'Die Freigabe ist verbraucht; ein neuer Versuch braucht eine neue.';
    PluginAntwort nichtGeschrieben(int status, String text) {
      _zaehlerAendern(-1, test: istTest, ohneFrage: ohneFrage);
      for (final x in betroffene) {
        x._zaehlerAendern(-1, test: istTest, ohneFrage: ohneFrage);
      }
      return pluginFehler(status, text);
    }

    final Antwort r;
    try {
      r = await moodle.sendenAls(schreiber, uri, [...felder, MapEntry('sesskey', sesskey)], hoechstens: textHoechstens);
    } on AntwortZuGross catch (x) {
      return _geschrieben(kontext, x.status, {
        'hinweis': 'Geschrieben ist schon: Der Schreibvorgang ist gesendet, Moodle hat geantwortet. ${x.meldung}',
      });
    } on SitzungAbgelaufen {
      return nichtGeschrieben(
        HttpStatus.serviceUnavailable,
        'Nicht geschrieben: Die Sitzung war abgelaufen, Moodle hat auf die Anmeldung umgeleitet. moocp hat neu '
        'angemeldet und wiederholt nichts. $verbraucht',
      );
    } on SchutzPruefung catch (x) {
      return nichtGeschrieben(HttpStatus.badGateway, '${x.meldung} $verbraucht');
    } on AnfrageGesperrt catch (x) {
      return nichtGeschrieben(HttpStatus.forbidden, x.meldung);
    } on NichtAngemeldet catch (x) {
      return nichtGeschrieben(HttpStatus.serviceUnavailable, x.meldung);
    } on MoodleNichtErreichbar catch (x) {
      final fehler = pluginFehler(
        HttpStatus.badGateway,
        '${x.meldung} Ob der Schreibvorgang Moodle erreicht hat, ist unklar. moocp wiederholt ihn nicht; das Plugin '
        'prüft selbst nach. $verbraucht',
      );
      return (status: fehler.status, json: {...fehler.json, 'ausgang': _ausgangUnklar});
    } on MoodleFehler catch (x) {
      return nichtGeschrieben(HttpStatus.badGateway, 'Nicht geschrieben. ${x.meldung} $verbraucht');
    }
    var ende = r;
    String? nichtGelesen;
    Uri? ziel;
    try {
      ziel = moodle.umleitungsziel(r);
    } on MoodleFehler catch (x) {
      nichtGelesen =
          'Geschrieben ist schon: Der Schreibvorgang ist gesendet, Moodle hat mit einer Umleitung geantwortet. '
          'Ihr Ziel liegt außerhalb dieser Moodle-Instanz; moocp folgt ihr nicht. ${x.meldung}';
    }
    if (ziel != null && !kontext.vorbei) {
      try {
        ende = await moodle.lesenAls(
          ZusatzAufrufer(
            moodle,
            plugin.aufrufer,
            plugin.zusatzadressen,
            umleitung: true,
            lauf: _laufend(),
            ohneLauf: !plugin.hatWegZurKi,
          ),
          ziel,
          hoechstens: textHoechstens,
        );
      } on AnfrageGesperrt catch (x) {
        nichtGelesen =
            'Geschrieben ist schon: Der Schreibvorgang ist gesendet, Moodle hat mit einer Umleitung geantwortet. '
            'Deren Ziel durfte moocp nicht lesen. ${x.meldung}';
      } on MoodleFehler catch (x) {
        nichtGelesen =
            'Geschrieben ist schon: Der Schreibvorgang ist gesendet, Moodle hat mit einer Umleitung geantwortet. '
            'Deren Ziel ließ sich nicht lesen. ${x.meldung}';
      }
    }
    final lauf = _laufend();
    final u = moodleUri(ende);
    final adminInhaltGesperrt =
        plugin.hatWegZurKi && (istAdminPfad(uri.path) || (u != null && istAdminPfad(u.path)));
    final passt =
        !adminInhaltGesperrt &&
        (!plugin.hatWegZurKi ||
            (lauf != null &&
                (identical(ende, r)
                    ? laufBindungVerletzt(lauf, uri, felder: felder) == null
                    : u != null && laufBindungVerletzt(lauf, u) == null)));
    if (!passt) {
      return _geschrieben(kontext, r.status, {
        'status': ende.status,
        'pfad': u == null ? '' : skriptPfad(u),
        'hinweis': inhaltNurImLauf,
        'umleitungNichtGelesen': ?nichtGelesen,
      });
    }
    final seite = await _leser.seiteFuerPlugin(plugin, kontext, ende, zusatzadresse: true);
    if (seite.status != HttpStatus.ok) {
      return _geschrieben(kontext, r.status, {
        'hinweis': 'Geschrieben ist schon: Der Schreibvorgang ist gesendet, Moodle hat geantwortet. '
            '${KeinHauptbereich.meldung}',
      });
    }
    return _geschrieben(kontext, r.status, {...seite.json, 'umleitungNichtGelesen': ?nichtGelesen});
  }

  static const _ausgangUnklar = 'unklar';

  /// `ausgang` (E42) from the status of the `POST` itself, not of a redirect
  /// target; null if the status was not learnt. `geschrieben` only says the
  /// `POST` was sent. HTTP 404, 408 and 429 stay `unklar`, because Moodle can
  /// return 404 after already writing (consistent with built-in tools).
  static String _ausgang(int? status) => switch (status) {
    != null && >= 200 && < 400 => 'angenommen',
    != null && >= 400 && < 500 && != 404 && != 408 && != 429 => 'abgelehnt',
    _ => _ausgangUnklar,
  };

  static PluginAntwort _geschrieben(PluginKontext kontext, int? status, Map<String, Object?> json) => kontext.vorbei
      ? pluginFehler(
          HttpStatus.conflict,
          '${kontext.art.zuEnde}. Der Schreibvorgang war da schon gesendet.',
        )
      : (status: HttpStatus.ok, json: {'geschrieben': true, 'ausgang': _ausgang(status), ...json});

  static Object _approvalHead(Map<String, Object?> daten) {
    final t = daten['titel'];
    final z = daten['zusammenfassung'];
    final titel = t is String ? einzeilig(t, dialogTitelHoechstens) : '';
    final zusammenfassung = z is String ? mehrzeilig(z, dialogTextHoechstens) : '';
    if (titel.isEmpty) return pluginFehler(HttpStatus.badRequest, 'titel fehlt: eine Zeile Text als Überschrift.');
    if (zusammenfassung.isEmpty) {
      return pluginFehler(HttpStatus.badRequest, 'zusammenfassung fehlt: was geschrieben werden soll, als Text.');
    }
    final ab = abStufeAus(daten);
    if (ab == null || ab == Bestaetigungen.alle) return pluginFehler(HttpStatus.badRequest, _abZusatzFehler);
    return (titel: titel, zusammenfassung: zusammenfassung, ab: ab);
  }

  static List<CodeBefund> _codeFindings(Felder felder) => codeImTextBefunde(
    {for (final (i, f) in felder.indexed) '$i': f.value},
    ort: (k) => 'Feld ${felder[int.parse(k)].key}',
  );

  Lauf? _testRunFor(bool istAdmin, Iterable<_Geprueft> vorgaenge) {
    final lauf = _laufend();
    if (istAdmin || lauf == null) return null;
    return vorgaenge.every((v) => laufBindungVerletzt(lauf, v.uri, felder: v.felder) == null) ? lauf : null;
  }

  static ({bool erteilt, bool automatisch, bool ohneFrage, String wort, String ausgangText}) _approvalOutcome(
    PluginFreigabeAusgang ausgang, {
    required Bestaetigungen ab,
    required bool istAdmin,
    required Lauf? lauf,
    required PluginKontext kontext,
  }) {
    final automatisch = !istAdmin && ausgang == PluginFreigabeAusgang.automatisch && lauf != null && !lauf.vorbei;
    final ohneFrage = ausgang == PluginFreigabeAusgang.ohneFrage && ab != Bestaetigungen.keine;
    final erteilt = (ausgang == PluginFreigabeAusgang.freigegeben || ohneFrage || automatisch) && !kontext.vorbei;
    final (wort, ausgangText) = switch (ausgang) {
      _ when erteilt && automatisch => ('im Testbetrieb automatisch erteilt', 'freigegeben'),
      _ when erteilt && ohneFrage => ('ohne Frage erteilt', 'freigegeben'),
      _ when erteilt => ('erteilt', 'freigegeben'),
      PluginFreigabeAusgang.abgelehnt => ('abgelehnt', 'abgelehnt'),
      _ => ('abgebrochen', 'abgebrochen'),
    };
    return (erteilt: erteilt, automatisch: automatisch, ohneFrage: ohneFrage, wort: wort, ausgangText: ausgangText);
  }
}
