// Endpunkt-Handler der Adresse der App für Plugins: Datenschutz-Meldungen
// (`/v1/namen`, `/v1/pfade`), Dialoge (`/v1/dialog/*`), Freigaben
// (`/v1/freigabe`), Zustand (`/v1/zustand`), Protokoll (`/v1/protokoll`),
// Arbeitsordner (`/v1/arbeitsordner`) und eingebaute Werkzeuge (`/v1/werkzeug`).

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../freigabe.dart' show Bestaetigungen, Freigaben;
import '../../mcp/werkzeugquelle.dart';
import '../../moodle/moodle_zugang.dart';
import '../../namenssperre.dart' show Namenssperre, texteIn;
import '../../protokoll.dart';
import '../ablage.dart';
import '../datenschutz.dart';
import '../dialoge.dart';
import '../klartext.dart';
import '../moodle_lesen.dart';
import '../moodle_schreiben.dart' show abStufeAus;
import '../testantworten.dart';
import '../zustand.dart';
import 'typen.dart';

/// Führt die zustandslosen und kontextgebundenen Endpunkte der Adresse der App
/// aus (ohne Sitzungsverwaltung, die in `app_adresse.dart` liegt).
class AppAdresseEndpunkte {
  AppAdresseEndpunkte({
    required this._protokoll,
    required this._dialoge,
    required this._pruefung,
    required this._ablage,
    required this._zustaende,
    required this._moodleLeser,
  });

  final Protokoll _protokoll;
  final PluginDialoge? _dialoge;
  final Datenschutzpruefung _pruefung;
  final PluginAblage? _ablage;
  final PluginZustaende _zustaende;
  final MoodleLeser _moodleLeser;

  static const _abFehler =
      'ab ist ungültig: erlaubt sind „mittel“ (Vorgabe), „alle“ oder „keine“ (auf jeder Stufe fragen).';

  void protokollzeile(PluginInfo plugin, Protokoll ziel, String zeile) {
    ziel.eintrag(Art.info, '${plugin.aufrufer}: $zeile');
  }

  /// `POST /v1/namen` `{"namen": ["…", …]}`: Namen zum Sperren für dieses Plugin.
  Future<PluginAntwort> namenSperren(
    AngemeldetesPlugin plugin,
    AktiverAufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final liste = daten['namen'];
    if (liste is! List || liste.isEmpty) {
      return pluginFehler(HttpStatus.badRequest, 'namen fehlt: eine Liste mit mindestens einem Namen als Text.');
    }
    if (liste.length > namenJeAnfrageHoechstens) {
      return pluginFehler(
        HttpStatus.requestEntityTooLarge,
        'Zu viele Namen: höchstens $namenJeAnfrageHoechstens je Anfrage; nichts aufgenommen.',
      );
    }
    final namen = <String>[];
    for (final (i, n) in liste.indexed) {
      final nr = i + 1;
      if (n is! String) return pluginFehler(HttpStatus.badRequest, 'Name Nr. $nr ist kein Text; nichts aufgenommen.');
      if (n.length > nameHoechstens) {
        return pluginFehler(
          HttpStatus.badRequest,
          'Name Nr. $nr ist länger als $nameHoechstens Zeichen; nichts aufgenommen.',
        );
      }
      if (!Namenssperre.hatTeile(n)) {
        return pluginFehler(
          HttpStatus.badRequest,
          'Name Nr. $nr enthält keinen Buchstaben und keine Ziffer; nichts aufgenommen.',
        );
      }
      namen.add(n);
    }
    final neu = Namenssperre()..hinzufuegen(namen);
    if (_pruefung.anzahl(plugin.info.kurzname) + neu.anzahl > namenJePluginHoechstens) {
      return pluginFehler(
        HttpStatus.requestEntityTooLarge,
        'Zu viele Namen: Je Plugin hält moocp höchstens $namenJePluginHoechstens verschiedene; nichts aufgenommen.',
      );
    }
    _pruefung.namenHinzufuegen(plugin.info.kurzname, namen);
    aufruf!.kontext.kontext.protokoll.eintrag(
      Art.info,
      '${plugin.info.aufrufer}: ${namen.length} ${namen.length == 1 ? 'Name' : 'Namen'} zum Sperren genannt',
    );
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/pfade` `{"pfade": ["…", …]}`: Pfade zum Sperren für dieses Plugin.
  Future<PluginAntwort> pfadeSperren(
    AngemeldetesPlugin plugin,
    AktiverAufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final liste = daten['pfade'];
    if (liste is! List || liste.isEmpty) {
      return pluginFehler(HttpStatus.badRequest, 'pfade fehlt: eine Liste mit mindestens einem Pfad als Text.');
    }
    if (liste.length > pfadeJeAnfrageHoechstens) {
      return pluginFehler(
        HttpStatus.requestEntityTooLarge,
        'Zu viele Pfade: höchstens $pfadeJeAnfrageHoechstens je Anfrage; nichts aufgenommen.',
      );
    }
    final pfade = <String>[];
    for (final (i, x) in liste.indexed) {
      final nr = i + 1;
      if (x is! String) return pluginFehler(HttpStatus.badRequest, 'Pfad Nr. $nr ist kein Text; nichts aufgenommen.');
      if (x.length > gemeldeterPfadHoechstens) {
        return pluginFehler(
          HttpStatus.badRequest,
          'Pfad Nr. $nr ist länger als $gemeldeterPfadHoechstens Zeichen; nichts aufgenommen.',
        );
      }
      if (!Datenschutzpruefung.pfadTaugt(x)) {
        return pluginFehler(
          HttpStatus.badRequest,
          'Pfad Nr. $nr hat weniger als zwei Teile (ein Laufwerk, die Wurzel oder ein einzelner Name sperrte zu viel); '
          'nichts aufgenommen.',
        );
      }
      pfade.add(x);
    }
    if (_pruefung.pfadAnzahl(plugin.info.kurzname) + _pruefung.pfadeNeu(plugin.info.kurzname, pfade) >
        pfadeJePluginHoechstens) {
      return pluginFehler(
        HttpStatus.requestEntityTooLarge,
        'Zu viele Pfade: Je Plugin hält moocp höchstens $pfadeJePluginHoechstens verschiedene; nichts aufgenommen.',
      );
    }
    _pruefung.pfadeHinzufuegen(plugin.info.kurzname, pfade);
    aufruf!.kontext.kontext.protokoll.eintrag(
      Art.info,
      '${plugin.info.aufrufer}: ${pfade.length} ${pfade.length == 1 ? 'Pfad' : 'Pfade'} zum Sperren genannt',
    );
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/dialog/<art>`: zeigt einen Dialog der Art [art] und wartet auf
  /// die Antwort.
  Future<PluginAntwort> dialogZeigen(
    PluginDialogArt art,
    AngemeldetesPlugin plugin,
    AktiverAufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final dialoge = _dialoge;
    if (dialoge == null) return pluginFehler(HttpStatus.serviceUnavailable, 'moocp kann hier keine Dialoge zeigen.');
    final PluginDialog dialog;
    try {
      dialog = PluginDialog.ausJson(art, plugin.info.aufrufer, daten);
    } on FormatException catch (x) {
      return pluginFehler(HttpStatus.badRequest, x.message);
    }
    final k = aufruf!.kontext;
    return k.dialogSperre.einzeln(plugin.info, k, () async {
      final protokoll = k.kontext.protokoll;
      final datei = k.kontext.testDialogantworten;
      switch (datei == null ? null : testantwortSuchen(datei, plugin.info.kurzname, dialog)) {
        case TestantwortGegeben(:final antwort):
          aufruf.testDialogantwortGezaehlt();
          protokollzeile(
            plugin.info,
            protokoll,
            'Dialog „${art.name}“ im Testbetrieb aus einer vorbereiteten Antwort '
            '${antwort == null ? 'abgebrochen' : 'beantwortet'}, ohne Lehrkraft',
          );
          return (status: HttpStatus.ok, json: {'abgebrochen': antwort == null, ...?antwort, 'testbetrieb': true});
        case TestantwortUngueltig(:final grund):
          protokollzeile(plugin.info, protokoll, 'Testbetrieb: $grund; der Dialog „${art.name}“ erscheint');
        case null:
      }
      protokollzeile(plugin.info, protokoll, 'Dialog „${art.name}“ geöffnet');
      Future<Map<String, Object?>?> zeigen() => dialoge.zeigen(dialog, ende: k.ende);
      final antwort = await (k.uhr?.waehrendPause(zeigen) ?? zeigen());
      protokollzeile(plugin.info, protokoll, 'Dialog „${art.name}“ ${antwort == null ? 'abgebrochen' : 'beantwortet'}');
      return (status: HttpStatus.ok, json: {'abgebrochen': antwort == null, ...?antwort});
    });
  }

  /// `POST /v1/freigabe` `{"titel": …, "zusammenfassung": …, "ab": …}`: bittet
  /// um eine Freigabe im Profil des Aufrufs.
  Future<PluginAntwort> freigabeAnfragen(
    AngemeldetesPlugin plugin,
    AktiverAufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final t = daten['titel'];
    final z = daten['zusammenfassung'];
    final titel = t is String ? einzeilig(t, dialogTitelHoechstens) : '';
    final zusammenfassung = z is String ? mehrzeilig(z, dialogTextHoechstens) : '';
    if (titel.isEmpty) return pluginFehler(HttpStatus.badRequest, 'titel fehlt: eine Zeile Text als Überschrift.');
    if (zusammenfassung.isEmpty) {
      return pluginFehler(HttpStatus.badRequest, 'zusammenfassung fehlt: was freigegeben werden soll, als Text.');
    }
    final ab = abStufeAus(daten);
    if (ab == null) return pluginFehler(HttpStatus.badRequest, _abFehler);
    final k = aufruf!.kontext;
    return k.dialogSperre.einzeln(plugin.info, k, () async {
      Future<PluginFreigabeAusgang> fragen() => k.kontext.pluginFreigabe(
        titel: titel,
        zusammenfassung: zusammenfassung,
        ab: ab,
        abbruch: k.ende,
        aufrufer: plugin.info.aufrufer,
      );
      final ausgang = await (k.uhr?.waehrendPause(fragen) ?? fragen());
      final ohneFrage = ausgang == PluginFreigabeAusgang.ohneFrage && ab != Bestaetigungen.keine;
      final (wort, ausgangText) = switch (ausgang) {
        PluginFreigabeAusgang.freigegeben => ('erteilt', 'freigegeben'),
        PluginFreigabeAusgang.ohneFrage when ohneFrage => ('ohne Frage erteilt', 'freigegeben'),
        PluginFreigabeAusgang.abgelehnt => ('abgelehnt', 'abgelehnt'),
        PluginFreigabeAusgang.ohneFrage ||
        PluginFreigabeAusgang.automatisch ||
        PluginFreigabeAusgang.abgebrochen => ('abgebrochen', 'abgebrochen'),
      };
      protokollzeile(plugin.info, k.kontext.protokoll, 'Freigabe ab Stufe „${ab.text}“ -- $wort');
      return (
        status: HttpStatus.ok,
        json: {'ausgang': ausgangText, 'ohneFrage': ohneFrage},
      );
    });
  }

  /// `POST /v1/zustand`: Zustand des Plugins für die Lehrkraft (zustand.dart, E42).
  Future<PluginAntwort> zustandMelden(
    AngemeldetesPlugin plugin,
    AktiverAufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final (:meldung, :fehler) = PluginZustandsmeldung.parsen(daten);
    if (fehler != null) return pluginFehler(HttpStatus.badRequest, fehler);
    _zustaende.melden(plugin.info.kurzname, meldung!);
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/protokoll` `{"text": …}`: eine Zeile ins Protokoll der App.
  Future<PluginAntwort> protokollSchreiben(
    AngemeldetesPlugin plugin,
    AktiverAufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final ziel = aufruf?.kontext.kontext.protokoll ?? _protokoll;
    if (!plugin.info.hatWegZurKi) {
      ziel.eintrag(Art.gesperrt, '${plugin.info.aufrufer}: Anfrage an $pfadProtokoll abgewiesen (kein Weg zur KI)');
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: Ein Plugin ohne Weg zur KI schreibt keinen eigenen Text ins Protokoll von moocp. '
        'Anfragen an Moodle protokolliert moocp selbst.',
      );
    }
    final text = daten['text'];
    final roh = text is String ? text : '';
    final bereinigt = _ablage?.geheimnisseEntfernen(plugin.info.kurzname, roh) ?? roh;
    final zeile = einzeilig(bereinigt, protokollzeileHoechstens);
    if (zeile.isEmpty) return pluginFehler(HttpStatus.badRequest, 'text fehlt: eine Zeile Text für das Protokoll.');
    if (aufruf != null) {
      _moodleLeser.lehrkraftSperren(
        plugin.info.kurzname,
        aufruf.kontext.kontext,
        hatWegZurKi: plugin.info.hatWegZurKi,
      );
    }
    final t = _pruefung.trifft(plugin.info.kurzname, [bereinigt]);
    if (t.name || t.pfad) {
      protokollzeile(plugin.info, ziel, t.name ? protokollPlatzhalterName : protokollPlatzhalterPfad);
      return (status: HttpStatus.ok, json: <String, Object?>{});
    }
    protokollzeile(plugin.info, ziel, zeile);
    return (status: HttpStatus.ok, json: <String, Object?>{});
  }

  /// `POST /v1/arbeitsordner` `{}`: der Pfad des Unterordners dieses Plugins
  /// im Arbeitsordner des Profils des Aufrufs.
  Future<PluginAntwort> arbeitsordnerGeben(
    AngemeldetesPlugin plugin,
    AktiverAufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final k = aufruf!.kontext;
    if (!plugin.info.hatWegZurKi) {
      k.kontext.protokoll.eintrag(
        Art.gesperrt,
        '${plugin.info.aufrufer}: Anfrage an $pfadArbeitsordner abgewiesen (kein Weg zur KI)',
      );
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: Ein Plugin ohne Weg zur KI bekommt keinen Unterordner im Arbeitsordner.',
      );
    }
    if (!aufruf.arbeitsordnerErlaubt) {
      return pluginFehler(
        HttpStatus.forbidden,
        'Abgelehnt: In der Aktion „fenster“ steht kein Unterordner im Arbeitsordner zur Verfügung.',
      );
    }
    final pfad = p.normalize(p.absolute(k.kontext.arbeitsordner, 'plugin-${plugin.info.kurzname}'));
    try {
      await Directory(pfad).create(recursive: true);
    } on FileSystemException catch (x) {
      return pluginFehler(HttpStatus.internalServerError, 'Der Ordner $pfad ließ sich nicht anlegen (${x.runtimeType}).');
    }
    return (status: HttpStatus.ok, json: {'pfad': pfad});
  }

  /// `POST /v1/werkzeug` `{"name": …, "argumente": {…}}`: ein eingebautes
  /// Werkzeug im Profil des Aufrufs.
  Future<PluginAntwort> werkzeugAufrufen(
    AngemeldetesPlugin plugin,
    AktiverAufruf? aufruf,
    Map<String, Object?> daten,
  ) async {
    final name = daten['name'];
    final args = daten['argumente'] ?? <String, Object?>{};
    if (name is! String || name.isEmpty) {
      return pluginFehler(HttpStatus.badRequest, 'name fehlt: der Name eines eingebauten Werkzeugs.');
    }
    if (args is! Map<String, Object?>) {
      return pluginFehler(HttpStatus.badRequest, 'argumente muss ein JSON-Objekt sein.');
    }
    final k = aufruf!.kontext;
    if (_moodleLeser.datenschutzGesperrt(
      plugin.info,
      k,
      [name, ...texteIn(args)],
      'Aufruf eines Werkzeugs von moocp',
      k.kontext.protokoll,
    )) {
      return MoodleLeser.sperrAntwort('Der Aufruf');
    }
    final abgebrochen = k.abgebrochen();
    Future<EingebautErgebnis> ausfuehren() => k.kontext.eingebautAufrufen(
      name,
      args,
      abbruch: k.ende,
      aufrufer: plugin.info.aufrufer,
      ohneWegZurKi: !plugin.info.hatWegZurKi,
    );
    final uhr = k.uhr;
    try {
      final antwort = await Future.any<PluginAntwort>([
        (uhr == null
                ? ausfuehren()
                : Freigaben.mitWartezeit(ausfuehren, anhalten: uhr.anhalten, fortsetzen: uhr.fortsetzen))
            .then((e) => (status: HttpStatus.ok, json: {'text': e.text, 'fehlgeschlagen': e.fehlgeschlagen})),
        k.ende.then((_) => abgebrochen),
      ]);
      return k.vorbei ? abgebrochen : antwort;
    } on MoodleFehler catch (x) {
      return k.vorbei ? abgebrochen : pluginFehler(HttpStatus.badRequest, x.meldung);
    }
  }
}
