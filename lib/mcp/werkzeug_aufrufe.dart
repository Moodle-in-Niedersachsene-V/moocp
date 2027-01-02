// MCP-Aufrufe: Validierung, Abbruch, Freigabehinweis und Fehlerantworten.
import 'dart:async';
import 'dart:convert';

import 'package:mcp_dart/mcp_dart.dart';

import '../freigabe.dart';
import '../log.dart';
import '../moodle/geheimfelder.dart' show kennwortSchluessel;
import '../moodle/codeausnahme.dart';
import '../moodle/moodle_antwort.dart';
import '../moodle/schreiben.dart';
import '../protokoll.dart';
import 'werkzeugquelle.dart';

typedef _Huelle =
    Future<CallToolResult> Function(
      Map<String, dynamic> args,
      Future<void> abbruch,
      String? aufrufer, {
      AufrufZaehler? aussen,
      bool ohneWegZurKi,
    });

class WerkzeugAufrufe {
  WerkzeugAufrufe(this.protokoll, this.freigaben, {required this.ausfuehren});
  final Future<String> Function(
    String,
    Map<String, dynamic>,
    Future<String> Function(),
  )
  ausfuehren;
  final Protokoll protokoll;
  final Freigaben freigaben;

  /// Ein Werkzeug: Aufruf ins Protokoll, Fehler als Werkzeugfehler zurück.
  void registrieren(
    McpServer server,
    String name, {
    required String titel,
    required String beschreibung,
    Map<String, JsonSchema> parameter = const {},
    List<String> pflicht = const [],
    bool nurLesen = false,
    bool zerstoerend = false,
    bool codeAusnahme = false,
    bool nurKiWerkzeug = false,
    String Function(Map<String, dynamic> a)? protokollArgumente,
    Future<String> Function(Map<String, dynamic> a)? ausfuehren,
    Future<String> Function(Map<String, dynamic> a, Future<void> abbruch)? ausfuehrenMitAbbruch,
  }) {
    assert(
      (ausfuehren == null) != (ausfuehrenMitAbbruch == null),
      'Das Werkzeug „$name" braucht genau eines von ausfuehren und ausfuehrenMitAbbruch.',
    );
    // [codeAusnahme]: Das Werkzeug nimmt `code_ausnahme` an (E43), die
    // Begründung, eine Regel für Code und Elemente für diesen Aufruf
    // aufzuheben; die Hülle legt sie in die Zone des Aufrufs.
    // [ausfuehrenMitAbbruch] bekommt dazu, was sich erfüllt, wenn der Client
    // abbricht: Ein lesendes Werkzeug schließt dann seine Anfrage an Moodle
    // und gibt seine Sperren frei.
    // [nurKiWerkzeug]: Only the AI tool may call it, no plugin.
    // [protokollArgumente] stands in the log instead of the arguments, for
    // tools whose arguments are content (E11).
    _anmelden(
      server,
      name,
      titel: titel,
      beschreibung: beschreibung,
      eingabeSchema: JsonSchema.object(
        properties: {
          ...parameter,
          if (codeAusnahme) 'code_ausnahme': JsonSchema.string(description: codeAusnahmeBeschreibung),
        },
        required: pflicht,
      ),
      pflicht: pflicht,
      nurLesen: nurLesen,
      zerstoerend: zerstoerend,
      codeAusnahme: codeAusnahme,
      nurKiWerkzeug: nurKiWerkzeug,
      protokollArgumente: protokollArgumente,
      ausfuehren: ausfuehrenMitAbbruch ?? (a, _) => ausfuehren!(a),
    );
  }

  /// Ein Werkzeug, das nur mit Name, Beschreibung und fertigem JSON-Schema
  /// beschrieben ist (eine [WerkzeugQuelle]): dieselbe Hülle wie bei
  /// [registrieren]. Ein Schema, das kein Objekt beschreibt, bricht ab -- die
  /// Eingabe eines MCP-Werkzeugs ist immer ein Objekt. [ausfuehren] bekommt
  /// neben den Argumenten, was sich erfüllt, wenn der Client abbricht.
  RegisteredTool registrierenBeschrieben(
    McpServer server,
    WerkzeugBeschreibung werkzeug, {
    required Future<String> Function(Map<String, dynamic> a, Future<void> abbruch) ausfuehren,
  }) {
    final JsonSchema schema;
    try {
      schema = JsonSchema.fromJson(werkzeug.eingabeSchema);
    } on FormatException catch (x) {
      throw StateError(
        'Das Eingabeschema des Werkzeugs „${werkzeug.name}" ist ungültig: ${x.message}',
      );
    }
    if (schema is! JsonObject) {
      throw StateError(
        'Das Eingabeschema des Werkzeugs „${werkzeug.name}" beschreibt kein Objekt.',
      );
    }
    return _anmelden(
      server,
      werkzeug.name,
      titel: werkzeug.titel,
      beschreibung: werkzeug.beschreibung,
      eingabeSchema: schema,
      pflicht: schema.required ?? const [],
      nurLesen: werkzeug.nurLesen,
      zerstoerend: werkzeug.zerstoerend,
      ausfuehren: ausfuehren,
    );
  }

  /// Nimmt das Werkzeug [name] von [server] wieder heraus, samt seiner Hülle,
  /// und gibt den Namen frei. mcp_dart meldet das jedem verbundenen Client
  /// (`tools/list_changed`); wer das bündeln will, fängt es am Transport ab
  /// (McpDienst).
  void abmelden(McpServer server, String name) {
    _tools[server]?.remove(name)?.remove();
    _namen[server]?.remove(name);
    _huellen[server]?.remove(name);
  }

  /// Takes every tool off [server].
  void alleAbmelden(McpServer server) {
    for (final name in [...?_namen[server]]) {
      abmelden(server, name);
    }
  }

  /// The handle of every tool per server, for [abmelden].
  final _tools = Expando<Map<String, RegisteredTool>>('Werkzeuge je Server');

  /// Die Namen, die je Server schon vergeben sind. mcp_dart wiese einen
  /// doppelten Namen auch ab, aber mit einem englischen ArgumentError; so
  /// meldet die Hülle jeden Fall gleich, deutsch und mit dem Namen.
  final _namen = Expando<Set<String>>('Werkzeugnamen je Server');

  /// Je Server die Hülle jedes Werkzeugs mit seinem Eingabeschema, für
  /// [direktAufrufen].
  final _huellen = Expando<Map<String, ({JsonObject schema, _Huelle huelle})>>('Hüllen je Server');

  /// Ruft das Werkzeug [name] von [server] ohne MCP-Verbindung auf, durch
  /// dieselbe Hülle wie ein Aufruf über MCP und nach derselben Prüfung der
  /// Argumente gegen das Eingabeschema. So ruft ein Plugin ein eingebautes
  /// Werkzeug auf (McpDienst.eingebautAufrufen): [aufrufer] steht im
  /// Protokoll, in der Freigabe und im Hinweis „ohne Freigabe ausgeführt“,
  /// und [abbruch] wirkt wie der Abbruch durch einen Client. Automatische
  /// Freigaben des Testbetriebs zählen auch für [aussen], den Zähler des
  /// Werkzeugaufrufs des Plugins. Null, wenn [server] kein Werkzeug [name] hat.
  ///
  /// [ohneWegZurKi]: Das Plugin hat keinen Weg zur KI (E42). Dann stehen weder
  /// Argumente noch Ergebnis im Protokoll, und ein Werkzeug, das nicht nur
  /// liest, fragt vor dem Aufruf die Lehrkraft, auf jeder Stufe.
  Future<CallToolResult>? direktAufrufen(
    McpServer server,
    String name,
    Map<String, dynamic> args, {
    required Future<void> abbruch,
    required String aufrufer,
    AufrufZaehler? aussen,
    bool ohneWegZurKi = false,
  }) {
    final w = _huellen[server]?[name];
    if (w == null) return null;
    try {
      w.schema.validate(args);
    } on JsonSchemaValidationException catch (x) {
      return Future.value(_fehler('Ungültige Argumente für „$name“: ${x.message}'));
    }
    return w.huelle(
      args,
      abbruch,
      aufrufer,
      aussen: aussen,
      ohneWegZurKi: ohneWegZurKi,
    );
  }

  /// Die eine Hülle für alle Werkzeuge: Aufruf ins Protokoll, Abbruch,
  /// Fehlerantwort. [registrieren] und [registrierenBeschrieben] führen
  /// beide hierher; was sich daran ändert, ändert sich für alle Werkzeuge.
  /// Auch [direktAufrufen] läuft durch sie.
  RegisteredTool _anmelden(
    McpServer server,
    String name, {
    required String? titel,
    required String beschreibung,
    required JsonObject eingabeSchema,
    required List<String> pflicht,
    required bool nurLesen,
    required bool zerstoerend,
    bool codeAusnahme = false,
    bool nurKiWerkzeug = false,
    String Function(Map<String, dynamic> a)? protokollArgumente,
    required Future<String> Function(Map<String, dynamic> a, Future<void> abbruch) ausfuehren,
  }) {
    if (!(_namen[server] ??= {}).add(name)) {
      throw StateError(
        'Das Werkzeug „$name" ist schon registriert: Werkzeugnamen müssen auf dem Server eindeutig sein.',
      );
    }
    // [aufrufer] ist null bei einem Aufruf eines KI-Werkzeugs über MCP und
    // der Name des Plugins, wenn ein Plugin über die Adresse der App aufruft
    // (direktAufrufen).
    Future<CallToolResult> huelle(
      Map<String, dynamic> args,
      Future<void> abbruch,
      String? aufrufer, {
      AufrufZaehler? aussen,
      bool ohneWegZurKi = false,
    }) async {
      if (nurKiWerkzeug && aufrufer != null) {
        protokoll.eintrag(Art.fehler, '$name: nicht für Plugins -- Aufrufer: $aufrufer');
        return _fehler('„$name“ steht Plugins nicht zur Verfügung.');
      }
      if (ohneWegZurKi) {
        protokoll.eintrag(
          Art.werkzeug,
          '$name(…)${aufrufer == null ? '' : ' -- Aufrufer: $aufrufer'}',
        );
      } else {
        // Die Begründung der Codeausnahme und Kennwörter stehen nicht im
        // Protokoll (A4, E11).
        final aufruf = protokollArgumente?.call(args) ??
            jsonEncode(ohneKennwoerter(
              codeAusnahme && args['code_ausnahme'] != null ? {...args, 'code_ausnahme': '[Begründung]'} : args,
            ));
        protokoll.eintrag(
          Art.werkzeug,
          '$name(${aufruf.length > 200 ? '${aufruf.substring(0, 199)}…' : aufruf})'
          '${aufrufer == null ? '' : ' -- Aufrufer: $aufrufer'}',
        );
      }
      for (final p in pflicht) {
        if (args[p] == null) return _fehler('$p fehlt.');
      }
      // Hat das Werkzeug wegen der eingestellten Stufe ohne Freigabe
      // geschrieben, erfährt Claude das hier -- an einer Stelle für alle
      // Werkzeuge. Sonst kündigte der Skill eine Rückfrage an, die nie kommt.
      // Der Zähler gehört diesem Aufruf allein (Freigaben.mitAbbruch): Ein
      // gleichzeitiger zweiter Aufruf bekommt die Auslassung des ersten nicht
      // gemeldet.
      final zaehler = AufrufZaehler();
      // Die Codeausnahme dieses Aufrufs (E43); null ohne den Parameter.
      Codeausnahme? ausnahme;
      String? begruendung;
      if (codeAusnahme && args['code_ausnahme'] != null) {
        try {
          begruendung = begruendungAus(args['code_ausnahme']);
        } on MoodleFehler catch (x) {
          protokoll.eintrag(Art.fehler, ohneWegZurKi ? '$name: Fehler' : '$name: ${x.meldung}');
          return _fehler(x.meldung);
        }
      }
      // Auch eine Fehlerantwort trägt beides: Was vor dem Fehler ohne
      // persönliche Freigabe lief, ist geschehen, gleich wie der Aufruf endet.
      String anhang() =>
          '${_ohneFreigabe(zaehler.ausgelassen, aufrufer ?? zaehler.aufrufer)}'
          '${zaehler.testfreigaben > 0 ? '\n$testfreigabeHinweis' : ''}'
          '${(ausnahme?.erteilt ?? 0) > 0 ? '\n\nCodeausnahme: Die Lehrkraft hat in der App für diesen Aufruf zugestimmt '
              '(${ausnahme!.befunde} ${ausnahme!.befunde == 1 ? 'Befund' : 'Befunde'}). Sie gilt nur für diesen Vorgang.' : ''}';
      freigaben.laufendeAufrufe++;
      try {
        final String text;
        try {
          text = await Freigaben.mitAbbruch(
            abbruch,
            () async {
              if (ohneWegZurKi && !nurLesen) await _freigabeOhneWegZurKi(name, args);
              Future<String> laufen() {
                Future<String> lauf() => this.ausfuehren(name, args, () => ausfuehren(args, abbruch));
                // Nur Werkzeuge mit dem Parameter bekommen den Hinweis darauf.
                return codeAusnahme ? Codeausnahme.angeboten(lauf) : lauf();
              }

              if (begruendung == null) return laufen();
              return Codeausnahme.mit(begruendung, name, freigaben, (a) {
                ausnahme = a;
                return laufen();
              });
            },
            zaehler: zaehler,
            aufrufer: aufrufer,
          );
        } finally {
          // Ruft ein Plugin ein eingebautes Werkzeug auf, steht der Hinweis
          // „ohne Freigabe ausgeführt“ nicht nur in der Antwort an das Plugin:
          // Der Werkzeugaufruf des Plugins ([aussen]) zählt die Auslassung mit,
          // und moocp selbst sagt es der KI, mit dem Plugin als Aufrufer (A3,
          // E20, E35) -- gleich, was das Plugin daraus macht.
          aussen?.testfreigaben += zaehler.testfreigaben;
          if (aussen != null && zaehler.ausgelassen > 0) {
            aussen.ausgelassen += zaehler.ausgelassen;
            aussen.aufrufer ??= aufrufer ?? zaehler.aufrufer;
          }
        }
        protokoll.eintrag(Art.info, ohneWegZurKi ? '$name: ok' : '$name: ${text.split('\n').first}');
        return CallToolResult.fromContent([TextContent(text: '$text${anhang()}')]);
      } on MoodleFehler catch (x) {
        protokoll.eintrag(Art.fehler, ohneWegZurKi ? '$name: Fehler' : '$name: ${x.meldung}');
        final text = switch (x) {
          SchreibfehlerMitBericht(:final bericht) => bericht.text,
          _ => x.meldung,
        };
        return _fehler('$text${anhang()}');
      } catch (x, st) {
        final b = fehlerBeschreibung(x, st);
        protokoll.eintrag(Art.fehler, ohneWegZurKi ? '$name: Fehler' : '$name: $b');
        return _fehler('Unerwarteter Fehler: $b${anhang()}');
      } finally {
        freigaben.laufendeAufrufe--;
      }
    }

    (_huellen[server] ??= {})[name] = (schema: eingabeSchema, huelle: huelle);
    return (_tools[server] ??= {})[name] = server.registerTool(
      name,
      description: beschreibung,
      inputSchema: eingabeSchema,
      annotations: ToolAnnotations(
        title: titel,
        readOnlyHint: nurLesen,
        destructiveHint: zerstoerend,
        openWorldHint: false,
      ),
      callback: (args, extra) async {
        // Bricht der Client ab (sein Zeitlimit, ein Abbruch in der Sitzung),
        // verfallen die offenen Freigaben dieses Aufrufs (Freigaben.mitAbbruch).
        final abbruch = Completer<void>();
        void abbrechen() {
          if (!abbruch.isCompleted) abbruch.complete();
        }

        if (extra.signal.aborted) abbrechen();
        final horcht = extra.signal.onAbort.listen((_) => abbrechen());
        try {
          return await huelle(args, abbruch.future, null);
        } finally {
          await horcht.cancel();
        }
      },
    );
  }

  /// Die Freigabe, bevor ein Plugin ohne Weg zur KI ein Werkzeug aufruft, das
  /// nicht nur liest (E20, E42): Es darf Seiten mit Personendaten lesen, und
  /// was es in einen Kurs schreibt, kann die KI später lesen. `ab: keine`:
  /// Keine Stufe lässt die Frage aus, und der Testbetrieb erteilt sie nicht.
  /// Die Argumente stehen im Dialog, aber nicht im Protokoll.
  Future<void> _freigabeOhneWegZurKi(String name, Map<String, dynamic> args) async {
    String wert(Object? v) {
      final text = v is String ? v : jsonEncode(v);
      return text.length > 2000 ? '${text.substring(0, 1999)}…' : text;
    }

    final ja = await freigaben.anfragen(
      FreigabeAnfrage(
        titel: 'Plugin möchte etwas ändern',
        punkte: [
          'Werkzeug: $name',
          for (final MapEntry(:key, :value) in args.entries)
            if (key == 'code_ausnahme')
              'Codeausnahme angefordert (Begründung des Plugins, ungeprüft: „${wert(value)}“). '
                  'Findet die App Code, den sie sonst sperrt, fragt sie danach in einer roten Codewarnung.'
            else
              '$key: ${wert(value)}',
          'Dieses Plugin darf Seiten lesen, die die KI nicht sehen soll. Was Sie freigeben, kann die KI später lesen.',
        ],
        vergleich: const [],
        knopf: 'Freigeben',
        ablehnen: 'Ablehnen',
        ohneEntscheidung: 'wird nichts ausgeführt',
        ab: Bestaetigungen.keine,
      ),
    );
    if (!ja) {
      throw MoodleFehler('Abgelehnt: Die Lehrkraft hat den Aufruf von „$name“ nicht freigegeben. Es wurde nichts ausgeführt.');
    }
  }

  /// Angehängt an die Antwort eines Werkzeugs, das [n] Freigaben wegen der
  /// eingestellten Stufe ausgelassen hat; mit dem Plugin, das aufgerufen hat.
  String _ohneFreigabe(int n, String? aufrufer) => n <= 0
      ? ''
      : '\n\nOhne Freigabe ausgeführt ($n ${n == 1 ? 'Vorgang' : 'Vorgänge'}'
            '${aufrufer == null ? '' : ', Aufrufer: $aufrufer'}): Die Lehrkraft hat '
            'die Bestätigungen in der App auf „${freigaben.stufe.text}" gestellt. Kündige keine '
            'Freigabe an, die nicht kommt, und schlage nicht vor, die Stufe zu ändern -- das ist '
            'ihre Entscheidung.';

  CallToolResult _fehler(String text) =>
      CallToolResult(content: [TextContent(text: text)], isError: true);
}

/// Die Argumente eines Aufrufs fürs Protokoll: Werte unter Schlüsseln, die ein
/// Kennwort oder einen Schlüssel benennen (`password`, `quizpassword`,
/// `resourcekey`, auch in `einstellungen`), ersetzt (A4).
Object? ohneKennwoerter(Object? o) => switch (o) {
      Map() => <String, Object?>{
          for (final e in o.entries)
            '${e.key}': kennwortSchluessel.hasMatch('${e.key}')
                ? '[Kennwort]'
                : ohneKennwoerter(e.value),
        },
      List() => [for (final x in o) ohneKennwoerter(x)],
      _ => o,
    };
