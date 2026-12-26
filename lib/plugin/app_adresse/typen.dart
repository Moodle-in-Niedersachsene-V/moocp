// Konstanten, öffentliche Typen und interne Zustandsmodelle der Adresse der
// App für Plugins (app_adresse.dart, E35, E36, E42).

import 'dart:async';

import '../../mcp/werkzeugquelle.dart';
import '../../profil.dart';
import '../lauf.dart';
import '../moodle_lesen.dart';
import '../moodle_schreiben.dart';

/// Der Kopf, in dem das Token eines Aufrufs (oder einer Aktion) mitgeht.
const aufrufKopf = 'Moocp-Aufruf';

/// Der Kopf, in dem das Token einer Plugin-Sitzung mitgeht.
const sitzungKopf = 'Moocp-Sitzung';

/// Die Funktionen der Adresse, je ein Pfad.
const pfadProfile = '/v1/profile';
const pfadSitzungBeginnen = '/v1/sitzung/beginnen';
const pfadSitzungBeenden = '/v1/sitzung/beenden';
const pfadProtokoll = '/v1/protokoll';
const pfadArbeitsordner = '/v1/arbeitsordner';
const pfadAuswahl = '/v1/dialog/auswahl';
const pfadEingabe = '/v1/dialog/eingabe';
const pfadPfadwahl = '/v1/dialog/pfad';
const pfadHinweis = '/v1/dialog/hinweis';
const pfadFreigabe = '/v1/freigabe';
const pfadNamen = '/v1/namen';
const pfadPfade = '/v1/pfade';
const pfadDatenordner = '/v1/datenordner';
const pfadEinstellungenSetzen = '/v1/einstellungen/setzen';
const pfadEinstellungenLesen = '/v1/einstellungen/lesen';
const pfadGeheimnisSetzen = '/v1/geheimnis/setzen';
const pfadGeheimnisLesen = '/v1/geheimnis/lesen';
const pfadGeheimnisLoeschen = '/v1/geheimnis/loeschen';
const pfadZustand = '/v1/zustand';

/// Höchstens so viele Namen nimmt /v1/namen in einer Anfrage: genug für alle
/// Teilnehmenden einer großen Schule auf einmal.
const namenJeAnfrageHoechstens = 5000;

/// Höchstlänge eines Namens in Zeichen: Ein Name ist kein Text.
const nameHoechstens = 200;

/// Höchstens so viele verschiedene Namen hält die App je Plugin, bis sie
/// endet. Sie liegen im Arbeitsspeicher; die Grenze hält ein Plugin davon ab,
/// ihn zu füllen, und reicht für viele Kurse.
const namenJePluginHoechstens = 100000;

/// Höchstens so viele Pfade nimmt /v1/pfade in einer Anfrage.
const pfadeJeAnfrageHoechstens = 1000;

/// Höchstlänge eines gemeldeten Pfads in Zeichen.
const gemeldeterPfadHoechstens = 1000;

/// Höchstens so viele verschiedene Pfade hält die App je Plugin, bis sie
/// endet (Arbeitsspeicher, wie bei den Namen).
const pfadeJePluginHoechstens = 10000;

/// So lang darf eine Protokollzeile eines Plugins höchstens werden; was
/// darüber hinausgeht, schneidet die App ab.
const protokollzeileHoechstens = 500;

/// Ein an der Adresse der App angemeldetes Plugin samt seinem geheimen
/// Schlüssel (nur intern innerhalb von `app_adresse/`).
class AngemeldetesPlugin {
  AngemeldetesPlugin(this.info, this.schluessel);

  final PluginInfo info;

  /// Geheim: in keinem Protokoll und keiner Antwort; bleibt im HTTP-Adapter.
  final List<int> schluessel;
}

/// Ein Instanzprofil, wie es die Adresse der App für `/v1/profile` und
/// Plugin-Sitzungen (`/v1/sitzung/beginnen`) sieht.
class PluginProfil {
  const PluginProfil({
    required this.profil,
    required this.kontext,
    required this.aktiv,
  });

  /// Das Instanzprofil (liefert `mcpName`, `kennung`, `name`).
  final Profil profil;

  /// Der Kontext dieses Profils (Protokoll, Arbeitsordner, Moodle-Zugang,
  /// eingebaute Werkzeuge, Freigaben).
  final AufrufKontext kontext;

  /// Ob das Plugin [kurzname] in diesem Profil eingeschaltet ist.
  final bool Function(String kurzname) aktiv;
}

/// Ein laufender Aufruf, eine Aktion oder eine Plugin-Sitzung an der Adresse
/// der App (nur intern innerhalb von `app_adresse/`).
class AktiverAufruf {
  AktiverAufruf({
    required this.token,
    required this.kontext,
    required this.lauf,
    required this.schreiben,
    this.arbeitsordnerErlaubt = true,
    this.warAngemeldet = false,
  });

  /// Das Token dieses Kontexts (geheim: in keinem Protokoll, keiner Antwort).
  final String token;
  final PluginKontext kontext;
  final LaufSteuerung lauf;
  final ZusatzSchreiber schreiben;

  /// Ob `/v1/arbeitsordner` in diesem Kontext erlaubt ist (false für die
  /// KI-Aktion `fenster`, da sie kein Weg zur KI ist).
  final bool arbeitsordnerErlaubt;

  /// Ob das Profil beim Start einer Aktion angemeldet war (für den Abgleich
  /// in `AppAdresse.sitzungenAbgleichen`).
  final bool warAngemeldet;

  int _testDialogantworten = 0;

  /// Wie viele Dialoge der Testbetrieb in diesem Aufruf aus vorbereiteten
  /// Antworten beantwortet hat (testantworten.dart).
  int get testDialogantworten => _testDialogantworten;

  void testDialogantwortGezaehlt() => _testDialogantworten++;

  void beenden() {
    kontext.beenden();
    lauf.kontextBeenden();
    schreiben.verfallen();
  }
}

/// Erzeugt einen [AngemeldeterAufruf] (nur intern für `app_adresse.dart`).
AngemeldeterAufruf angemeldeterAufrufErstellen(void Function() ende, AktiverAufruf? aufruf) =>
    AngemeldeterAufruf._(ende, aufruf);

/// Ein angemeldeter Aufruf (`AppAdresse.aufrufAnmelden`): [ende] beendet
/// ihn, und er sagt, ob das Plugin darin über eine Zusatzadresse geschrieben
/// hat.
class AngemeldeterAufruf {
  AngemeldeterAufruf._(this.ende, this._aufruf);

  /// Der Aufruf ist fertig; sein Token und seine Kennungen gelten nicht mehr.
  final void Function() ende;
  final AktiverAufruf? _aufruf;

  /// Erfüllt sich, sobald der Kontext endet oder abgebrochen wird (auch von
  /// außen, etwa beim Ausschalten im Profil oder Abmelden).
  Future<void> get endeFuture => _aufruf?.kontext.ende ?? Completer<void>().future;

  /// Wie viele Schreibvorgänge das Plugin in diesem Aufruf über eine
  /// Zusatzadresse an Moodle gesendet hat.
  int get zusatzSchreibvorgaenge => _aufruf?.schreiben.schreibvorgaenge ?? 0;

  /// Wie viele davon der Testbetrieb automatisch freigegeben hat.
  int get zusatzTestSchreibvorgaenge => _aufruf?.schreiben.testSchreibvorgaenge ?? 0;

  /// Wie viele davon wegen der Freigabestufe der Lehrkraft ohne Dialog
  /// gesendet wurden.
  int get zusatzOhneFrageSchreibvorgaenge => _aufruf?.schreiben.ohneFrageSchreibvorgaenge ?? 0;

  /// Wie viele Dialoge des Plugins der Testbetrieb in diesem Aufruf aus
  /// vorbereiteten Antworten beantwortet hat.
  int get testDialogantworten => _aufruf?.testDialogantworten ?? 0;
}
