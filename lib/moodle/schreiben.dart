// Der Schreibvorgang aus dem GLOSSARY: der Ablauf eines einzelnen Schreibens in
// Moodle, vom Namen bis zur Antwort (A3, E20, E37). Ein Werkzeug sagt nur, was
// es schreibt und wie sich das Ergebnis zurücklesen lässt ([Schreibauftrag]);
// die Reihenfolge legt [schreibvorgang] fest, und kein Aufrufer ändert sie:
//
//   1. offene Sperre am Objekt?       -> nichts weiter
//   2. lesen, Namensprüfung
//   3. Freigabe (Freigaben.anfragen)
//   4. unter der Objektsperre: neu lesen, Name und Stand vergleichen
//   5. E37-Vorgang beginnen, Aktionen der Reihe nach senden, nie wiederholen
//   6. Fehler einordnen ([fehlerfolge])
//   7. zurücklesen, auch nach einem Teilausfall
//   8. Antwort
//
// Der dauerhafte Datensatz von E37 (Klasse Schreibdatensatz in
// schreibdatensatz.dart) gehört zu diesem Modul; Aufrufer fassen ihn nicht an.
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'moodle_zugang.dart';
import 'schreibdatensatz.dart';

/// Die eine Antwort jedes Schreibwerkzeugs, wenn die Lehrkraft ablehnt oder die
/// Frist verstreicht.
const nichtAusgefuehrt = 'Nicht ausgeführt: in der App abgelehnt oder nicht rechtzeitig freigegeben.';

/// HTML aus einer Ansicht in der Form, die sich im Stand eines Auftrags
/// vergleichen lässt. Moodle vergibt die VideoJS-ID bei jedem Rendern neu
/// (media/player/videojs/classes/plugin.php). Autorenanker und ARIA-Bezüge
/// gehören dagegen zum freigegebenen Inhalt.
String vergleichbaresHtml(String html) {
  final fragment = html_parser.parseFragment(html);
  final erzeugteId = RegExp(r'^id_videojs_[0-9a-f]{13}_\d+$');
  for (final player in fragment.querySelectorAll(
    '.mediaplugin_videojs video[data-setup-lazy][id], .mediaplugin_videojs audio[data-setup-lazy][id]',
  )) {
    if (erzeugteId.hasMatch(player.id)) player.attributes.remove('id');
  }
  return fragment.outerHtml;
}

/// Wogegen der Name geprüft wird, den die KI nennt (A3). [S] ist der gelesene
/// Stand des Objekts.
sealed class Namenspruefung<S> {
  const Namenspruefung();
}

class NameGeprueft<S> extends Namenspruefung<S> {
  const NameGeprueft({required this.genannt, required this.inMoodle, required this.was});

  /// Der Name, wie ihn die KI genannt hat.
  final String genannt;
  final String Function(S stand) inMoodle;

  /// Das Objekt in der Meldung, etwa „Seite 12".
  final String was;

  void _pruefen(S stand) => nameBestaetigen(genannt, inMoodle(stand), was);
}

/// Ein Auftrag ohne Namensprüfung; [grund] sagt dem Leser des Quelltexts, warum
/// es keinen Namen zu prüfen gibt (etwa weil das Objekt erst entsteht).
class OhneNamenspruefung<S> extends Namenspruefung<S> {
  const OhneNamenspruefung(this.grund);
  final String grund;
}

/// Ein Schreibschritt.
class Schreibaktion {
  Schreibaktion(this.beschreibung, this.vorbereiten);

  /// Objekt und Schritt in Worten, die die KI ihrem Auftrag zuordnen kann.
  final String beschreibung;

  /// Liest, was zum Senden nötig ist (sesskey, frisches Formular), und gibt das
  /// Senden zurück. Die Trennung entscheidet über die Sperre: Scheitert das
  /// Vorbereiten, hat Moodle von diesem Schritt nichts gesehen. Das Senden
  /// schickt die eine schreibende Anfrage samt Auswertung der Antwort; braucht
  /// ein Schritt mehrere, setzt es [teilweise]. Eine
  /// Ablehnung, die sich eindeutig erkennen lässt, wirft dort
  /// [FormularAbgelehnt]; jeder andere Fehler gilt als unklarer Ausgang.
  /// Ausnahme: Beim Anlegen eines Buchkapitels darf derselbe Schritt noch
  /// einmal senden, aber nur nach einer Umleitung zur Anmeldeseite (E7) oder als
  /// Platzhalter nach einer Antwort des Schutzdienstes (E34).
  final Future<Future<void> Function()> Function() vorbereiten;

  /// Setzt das Senden eines Schritts aus mehreren schreibenden Anfragen, sobald
  /// Moodle die erste angenommen hat (etwa: anlegen, dann benennen). Eine
  /// Ablehnung danach heißt nicht mehr „nicht gespeichert": Wie nach einer
  /// ausgeführten Aktion entscheidet die Rückleseprobe.
  bool teilweise = false;
}

/// Das Urteil der Rückleseprobe (A3).
class Rueckprobe {
  const Rueckprobe({this.abweichungen = const [], this.nichtGeprueft = const []}) : zurueckgelesen = true;

  /// A forum write can acknowledge only its response without loading other
  /// people's posts. This never establishes a verified read-back.
  const Rueckprobe.antwort({this.abweichungen = const [], required this.nichtGeprueft}) : zurueckgelesen = false;
  final bool zurueckgelesen;
  final List<String> abweichungen;
  final List<String> nichtGeprueft;
}

/// Was ein Werkzeug zu einem Schreiben sagt. [S] ist der gelesene Stand des
/// Objekts, in der Form, die das Werkzeug braucht.
class Schreibauftrag<S> {
  Schreibauftrag({
    required this.ziel,
    required this.name,
    required this.lesen,
    required this.stand,
    required this.zielstand,
    required this.anfrage,
    required this.aktionen,
    required this.pruefen,
    required this.meldung,
    this.nachsatz,
    this.ordnerSperrpfad,
    this.fertigePruefsummen = false,
  });

  /// Das Objekt; an ihm hängt die Sperre nach unklarem Ausgang (E37). Beim
  /// Anlegen das, worin das Neue entsteht.
  final Formularziel ziel;
  final Namenspruefung<S> name;

  /// Optional: Pfad im Arbeitsordner, dessen [ordnerSperre] vor dem Lesen
  /// (Schritt 2) und um Schritte 4 bis 8 (vor der Objektsperre) liegt, aber
  /// nie um die Freigabe. So bleibt die Sperr-Reihenfolge gleich wie in
  /// `aendernStatus`.
  final String? ordnerSperrpfad;

  /// true, wenn [stand] und [zielstand] schon SHA-256-Prüfsummen liefern
  /// (wie [schreibStand], das auch Binärdateien aus Bytes hasht).
  final bool fertigePruefsummen;

  /// Liest den Stand frisch aus Moodle; läuft vor der Freigabe und danach noch
  /// einmal. Gibt es das Objekt nicht, wirft es.
  final Future<S> Function() lesen;

  /// Alles, worauf sich die Freigabe bezieht, im Klartext: Weicht es nach der
  /// Freigabe ab, wird nichts geschrieben. Gespeichert werden nur Prüfsummen.
  /// Nichts hineinnehmen, was sich bei jedem Abruf ändert.
  final Map<String, String> Function(S stand) stand;

  /// Der geplante Stand, in derselben Form. Wird erst nach dem ersten
  /// `vorbereiten()` ausgewertet, wenn der E37-Datensatz beginnt.
  final Map<String, String> Function(S stand) zielstand;

  /// Der Inhalt der Freigabe, samt der Stufe, ab der sie kommt (E20).
  final Future<FreigabeAnfrage> Function(S stand) anfrage;

  /// Die Schritte in der Reihenfolge des Sendens, mindestens einer, gebaut aus
  /// dem Stand nach der Freigabe. Mehr als einer: Die Antwort hat je Schritt eine
  /// Zeile.
  final List<Schreibaktion> Function(S stand) aktionen;

  /// Liest aus Moodle zurück und vergleicht mit dem Geplanten. Lässt sich nicht
  /// lesen, wirft es -- ein leeres Urteil hieße „alles gleich".
  final Future<Rueckprobe> Function(S stand) pruefen;

  /// Der erste Satz der Antwort; [wieGeplant]: Die Rückleseprobe fand keine
  /// Abweichung. „verified: …" hängt das Modul an.
  final String Function(S stand, bool wieGeplant) meldung;

  /// Was nach dem Bericht noch zu sagen ist, etwa Folgearbeit.
  final String? Function(S stand)? nachsatz;
}

enum Aktionsstatus {
  ausgefuehrt('ausgeführt'),
  gescheitert('gescheitert'),

  /// Gesendet, aber ohne Antwort: Der Ausgang ist unklar.
  unklar('unklar'),
  nichtVersucht('nicht versucht');

  const Aktionsstatus(this.wortlaut);
  final String wortlaut;
}

class Schreibergebnis {
  Schreibergebnis(
    this.text, {
    this.verified = false,
    this.abweichungen = const [],
    this.nichtGeprueft = const [],
    this.sperrhinweis,
    this.aktionen = const [],
  });

  /// Die Antwort an die KI.
  final String text;
  final bool verified;
  final List<String> abweichungen;
  final List<String> nichtGeprueft;

  /// Gesetzt, wenn das Objekt wegen unklaren Ausgangs gesperrt ist.
  final String? sperrhinweis;

  /// Je Aktion ihr Status; leer, wenn der Auftrag vor den Aktionen endete.
  final List<Aktionsstatus> aktionen;
}

/// Ein typisierter Moodle-Fehler, der auch den Teilbericht des Auftrags trägt.
abstract interface class SchreibfehlerMitBericht {
  Schreibergebnis get bericht;
}

class _SitzungAbgelaufenMitBericht extends SitzungAbgelaufen implements SchreibfehlerMitBericht {
  _SitzungAbgelaufenMitBericht(this.bericht);

  @override
  final Schreibergebnis bericht;
}

class _SsoSitzungAbgelaufenMitBericht extends SsoSitzungAbgelaufen implements SchreibfehlerMitBericht {
  _SsoSitzungAbgelaufenMitBericht(this.bericht);

  @override
  final Schreibergebnis bericht;
}

class _SchutzPruefungMitBericht extends SchutzPruefung implements SchreibfehlerMitBericht {
  _SchutzPruefungMitBericht(SchutzPruefung fehler, this.bericht) : super(sperre: fehler.sperre);

  @override
  final Schreibergebnis bericht;
}

/// Was ein Fehler beim Senden für den E37-Vorgang bedeutet.
enum Fehlerfolge {
  /// Nicht gesendet oder von Moodle abgelehnt: keine Sperre.
  verwerfen,

  /// Abgelaufene Sitzung oder Schutzdienst (E34): Der typisierte Fehler geht
  /// an den Aufrufer, bei mehreren Aktionen mit Teilbericht. Keine Sperre,
  /// solange nichts ausgeführt ist; danach entscheidet die Rückleseprobe.
  weiterreichen,

  /// Niemand weiß, ob Moodle gespeichert hat: Das Objekt bleibt gesperrt.
  offenHalten,
}

/// Die eine Einordnung nach E37. Was hier nicht steht, ist unklar: Wer eine
/// Ablehnung von Moodle erkennt, meldet sie als [FormularAbgelehnt].
Fehlerfolge fehlerfolge(Object fehler) => switch (fehler) {
      AnfrageGesperrt() || NichtAngemeldet() || FormularAbgelehnt() || DienstVerboten() => Fehlerfolge.verwerfen,
      // Unter SSO (E41) kommt statt [SitzungAbgelaufen] die eigene Art: Moodle hat
      // auf die Anmeldeseite verwiesen, also nichts gespeichert.
      SitzungAbgelaufen() || SsoSitzungAbgelaufen() || SchutzPruefung() => Fehlerfolge.weiterreichen,
      _ => Fehlerfolge.offenHalten,
    };

/// Nur der Typ, wo der Text Inhalte tragen könnte (E11).
String _ursache(Object fehler) => fehler is MoodleFehler ? fehler.meldung : '${fehler.runtimeType}';

/// Führt [auftrag] aus. Wirft, solange nichts geschrieben wurde und es nichts zu
/// berichten gibt (Namensprüfung, Lesen, geänderter Stand, Vorbereitung einer
/// einzelnen Aktion). [Fehlerfolge.weiterreichen] wirft bei mehreren Aktionen
/// einen typisierten Fehler mit Teilbericht.
Future<Schreibergebnis> schreibvorgang<S>(
  MoodleZugang moodle,
  Freigaben freigaben,
  Schreibauftrag<S> auftrag,
) async {
  final datensatz = Schreibdatensatz(moodle, auftrag.ziel);
  if (datensatz.offen) return Schreibergebnis(datensatz.hinweis, sperrhinweis: datensatz.hinweis);

  void namePruefen(S stand) {
    if (auftrag.name case final NameGeprueft<S> n) n._pruefen(stand);
  }

  Map<String, String> pruefsummen(Map<String, String> m) =>
      auftrag.fertigePruefsummen ? m : {for (final e in m.entries) e.key: schreibPruefsumme(e.value)};

  Future<T> unterOrdner<T>(Future<T> Function() tu) =>
      auftrag.ordnerSperrpfad == null ? tu() : ordnerSperre(auftrag.ordnerSperrpfad!, tu);

  final gelesen = await unterOrdner(auftrag.lesen);
  namePruefen(gelesen);
  final freigegeben = pruefsummen(auftrag.stand(gelesen));
  if (!await freigaben.anfragen(await auftrag.anfrage(gelesen))) return Schreibergebnis(nichtAusgefuehrt);

  return _nachFreigabe(datensatz, auftrag, freigegeben, namePruefen, pruefsummen, unterOrdner);
}

/// Führt Schritte 4 bis 8 von [auftrag] aus, nachdem eine gemeinsame Freigabe
/// für mehrere Objekte bereits erteilt wurde (etwa in `aendern_mehrere`).
/// [freigegeben] ist der vor der Freigabe gelesene Stand im Format von
/// [Schreibauftrag.stand].
Future<Schreibergebnis> schreibvorgangNachFreigabe<S>(
  MoodleZugang moodle,
  Schreibauftrag<S> auftrag, {
  required Map<String, String> freigegeben,
}) {
  final datensatz = Schreibdatensatz(moodle, auftrag.ziel);

  void namePruefen(S stand) {
    if (auftrag.name case final NameGeprueft<S> n) n._pruefen(stand);
  }

  Map<String, String> pruefsummen(Map<String, String> m) =>
      auftrag.fertigePruefsummen ? m : {for (final e in m.entries) e.key: schreibPruefsumme(e.value)};

  Future<T> unterOrdner<T>(Future<T> Function() tu) =>
      auftrag.ordnerSperrpfad == null ? tu() : ordnerSperre(auftrag.ordnerSperrpfad!, tu);

  return _nachFreigabe(
    datensatz,
    auftrag,
    pruefsummen(freigegeben),
    namePruefen,
    pruefsummen,
    unterOrdner,
  );
}

/// Schritte 4 bis 8, nach erteilter Freigabe. Die Sperre liegt nie um die
/// Freigabe, die bis zu ihrer Frist wartet.
Future<Schreibergebnis> _nachFreigabe<S>(
  Schreibdatensatz datensatz,
  Schreibauftrag<S> auftrag,
  Map<String, String> freigegeben,
  void Function(S stand) namePruefen,
  Map<String, String> Function(Map<String, String>) pruefsummen,
  Future<T> Function<T>(Future<T> Function() tu) unterOrdner,
) =>
    unterOrdner(() => ordnerSperre(datensatz.sperrpfad, () async {
      if (datensatz.offen) return Schreibergebnis(datensatz.hinweis, sperrhinweis: datensatz.hinweis);
      final aktuell = await auftrag.lesen();
      Never geaendert(String was) => throw MoodleFehler(
            'Seit der Freigabe hat sich in Moodle etwas geändert: $was Nichts geändert -- bitte neu lesen und die '
            'Freigabe auf dem neuen Stand einholen.',
          );
      try {
        namePruefen(aktuell);
      } on MoodleFehler catch (x) {
        geaendert(x.meldung);
      }
      final vorher = pruefsummen(auftrag.stand(aktuell));
      if (!schreibStandGleich(freigegeben, vorher)) geaendert('${auftrag.ziel.bezeichnung} zeigt einen anderen Stand.');
      return _senden(datensatz, auftrag, aktuell, vorher, pruefsummen);
    }));

/// Schritte 5 bis 8, unter der Objektsperre.
Future<Schreibergebnis> _senden<S>(
  Schreibdatensatz datensatz,
  Schreibauftrag<S> auftrag,
  S stand,
  Map<String, String> vorher,
  Map<String, String> Function(Map<String, String>) pruefsummen,
) async {
  final aktionen = auftrag.aktionen(stand);
  if (aktionen.isEmpty) throw ArgumentError('Ein Schreibauftrag braucht mindestens eine Aktion.');
  final status = List.filled(aktionen.length, Aktionsstatus.nichtVersucht);
  var begonnen = false;
  var verworfen = false;
  Object? fehler;
  StackTrace? fehlerStack;
  var fehlerBei = 0;
  for (final (i, aktion) in aktionen.indexed) {
    var gesendet = false;
    try {
      final senden = await aktion.vorbereiten();
      // Erst jetzt: Was nur gelesen hat, sperrt nichts.
      if (!begonnen) {
        datensatz.beginnen(vorher, pruefsummen(auftrag.zielstand(stand)));
        begonnen = true;
      }
      gesendet = true;
      await senden();
      status[i] = Aktionsstatus.ausgefuehrt;
    } catch (x, stack) {
      final folge = fehlerfolge(x);
      final ausgangUnklar = gesendet && folge == Fehlerfolge.offenHalten;
      final weiterreichen = folge == Fehlerfolge.weiterreichen;
      // Sofort verwerfen, solange noch nichts ausgeführt ist: Scheitert danach
      // auch das Zurücklesen, darf das ein abgelehntes erstes Schreiben oder
      // einen E34-Fehler nicht in eine Sperre verwandeln. Nach einer
      // ausgeführten Aktion bestimmt dagegen die Rückleseprobe den Vorgang,
      // auch bei einem E34-Fehler: Ein „nicht gespeichert" widerspräche dem
      // Teilbericht, und ohne Rücklesen bleibt der Stand unklar (E37).
      if (begonnen && i == 0 && !ausgangUnklar && !aktion.teilweise) {
        datensatz.verwerfen();
        verworfen = true;
      }
      if (aktionen.length == 1 && (!begonnen || (weiterreichen && !aktion.teilweise))) rethrow;
      status[i] = ausgangUnklar ? Aktionsstatus.unklar : Aktionsstatus.gescheitert;
      fehler = x;
      fehlerStack = stack;
      fehlerBei = i;
      break;
    }
  }

  Rueckprobe? probe;
  Object? leseFehler;
  try {
    probe = await auftrag.pruefen(stand);
  } catch (x) {
    leseFehler = x;
  }

  final geschrieben = status.contains(Aktionsstatus.ausgefuehrt) || aktionen.any((a) => a.teilweise);
  final unklar = status.contains(Aktionsstatus.unklar) || (leseFehler != null && geschrieben);
  final wieGeplant = probe != null && probe.abweichungen.isEmpty;
  final angenommen = wieGeplant && status.every((s) => s == Aktionsstatus.ausgefuehrt);
  final verified = angenommen && probe.zurueckgelesen;
  String? sperrhinweis;
  if (begonnen && !verworfen) {
    if (unklar) {
      sperrhinweis = datensatz.hinweis;
    } else if (verified) {
      datensatz.abschliessen();
    } else if (angenommen && !probe.zurueckgelesen) {
      datensatz.angenommen();
    } else {
      // Zurückgelesen: Der Stand ist bekannt, auch wenn er nicht der geplante ist.
      datensatz.rueckgelesen();
    }
  }

  final zeilen = [
    probe == null
        ? 'Der Stand von ${auftrag.ziel.bezeichnung} ließ sich nicht zurücklesen. verified: false'
        : '${auftrag.meldung(stand, wieGeplant)} verified: $verified',
    if (probe != null && probe.abweichungen.isNotEmpty) 'Abweichend: ${probe.abweichungen.join('; ')}',
    if (probe != null && probe.nichtGeprueft.isNotEmpty) 'Nicht geprüft: ${probe.nichtGeprueft.join('; ')}',
    if (probe != null && !probe.zurueckgelesen && begonnen) 'Vorgang: ${datensatz.id}',
    // Das Format ist fest: eine Zeile je Aktion, „Aktion <n>: <status> – …".
    if (aktionen.length > 1)
      for (final (i, a) in aktionen.indexed)
        'Aktion ${i + 1}: ${status[i].wortlaut} – ${a.beschreibung.replaceAll(RegExp(r'\s+'), ' ')}',
    if (fehler != null) 'Ursache${aktionen.length > 1 ? ' bei Aktion ${fehlerBei + 1}' : ''}: ${_ursache(fehler)}',
    if (leseFehler != null) 'Ursache beim Zurücklesen: ${_ursache(leseFehler)}',
    ?sperrhinweis,
    ?auftrag.nachsatz?.call(stand),
  ];
  final bericht = Schreibergebnis(
    zeilen.join('\n'),
    verified: verified,
    abweichungen: probe?.abweichungen ?? const [],
    nichtGeprueft: probe?.nichtGeprueft ?? const [],
    sperrhinweis: sperrhinweis,
    aktionen: status,
  );
  switch (fehler) {
    case SitzungAbgelaufen():
      Error.throwWithStackTrace(_SitzungAbgelaufenMitBericht(bericht), fehlerStack!);
    case SsoSitzungAbgelaufen():
      Error.throwWithStackTrace(_SsoSitzungAbgelaufenMitBericht(bericht), fehlerStack!);
    case SchutzPruefung():
      Error.throwWithStackTrace(_SchutzPruefungMitBericht(fehler, bericht), fehlerStack!);
    default:
      return bericht;
  }
}
