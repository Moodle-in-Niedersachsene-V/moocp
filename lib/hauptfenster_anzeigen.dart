import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'freigabe.dart';
import 'plugin/entwicklung.dart';

/// Der Text der Anzeige eines Entwicklungs-Plugins:
/// „Entwicklungs-Plugin: A“, ohne Verbindung mit „(nicht verbunden)“.
String entwicklungsPluginText(String name, {required bool verbunden}) =>
    'Entwicklungs-Plugin: $name${verbunden ? '' : ' (nicht verbunden)'}';

/// Die Anzeige in der Titelzeile, solange ein Entwicklungs-Plugin angehängt
/// ist (plugin/entwicklung.dart), für jedes Instanzprofil, auch wenn die
/// Verbindung gerade fehlt: Die Lehrkraft soll nie übersehen, dass ein
/// Programm von außerhalb der Installation mitarbeitet. Ohne Verbindung rot.
/// Sie schrumpft mit der Titelzeile; der Tooltip sagt, was das heißt.
class EntwicklungsPluginAnzeige extends StatelessWidget {
  const EntwicklungsPluginAnzeige({
    required this.name,
    required this.verbunden,
    this.compact = false,
    super.key,
  });

  final String name;
  final bool verbunden;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final farbe = Theme.of(context).colorScheme;
    final text = entwicklungsPluginText(name, verbunden: verbunden);
    final (hinten, vorn) = verbunden
        ? (farbe.tertiary, farbe.onTertiary)
        : (farbe.error, farbe.onError);
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Tooltip(
        message:
            '$text. moocp wurde mit $pluginEntwicklungSchalter gestartet und hat ein Plugin von außerhalb der '
            'Installation angehängt, in jedem Moodle-Profil. Ohne Verbindung antworten seine Werkzeuge mit einem '
            'Fehler, bis es wieder erreichbar ist.',
        child: Semantics(
          label: compact ? text : null,
          child: Material(
            color: hinten,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.developer_mode, size: 18, color: vorn),
                  if (!compact) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        text,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: vorn, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Der Text der Anzeige ausgefallener Plugins: „Plugin „A“ ausgefallen“,
/// bei mehreren „Plugins „A“, „B“ ausgefallen“.
String pluginAusfallText(List<String> namen) =>
    '${namen.length == 1 ? 'Plugin' : 'Plugins'} '
    '${namen.map((n) => '„$n“').join(', ')} ausgefallen';

/// Die Anzeige in der Titelzeile, sobald ein Plugin ausgefallen ist
/// (plugin/laufende_plugins.dart): rot wie die Stufe „keine“ und für jedes
/// Instanzprofil, denn ein Plugin läuft einmal je App. Sie schrumpft mit der
/// Titelzeile; der Tooltip zeigt den ganzen Text und was zu tun ist. Ohne
/// ausgefallenes Plugin zeigt sie nichts.
class PluginAusfallAnzeige extends StatelessWidget {
  const PluginAusfallAnzeige({
    required this.namen,
    this.compact = false,
    super.key,
  });

  final List<String> namen;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (namen.isEmpty) return const SizedBox.shrink();
    final farbe = Theme.of(context).colorScheme;
    final text = pluginAusfallText(namen);
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Tooltip(
        message:
            '$text. Seine Werkzeuge antworten mit einem Fehler, bis das Plugin '
            'unter „Plugins“ oder moocp neu gestartet wird; der Grund steht im Protokoll.',
        child: Semantics(
          label: compact ? text : null,
          child: Material(
            color: farbe.error,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.extension_off_outlined,
                    size: 18,
                    color: farbe.onError,
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        text,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: farbe.onError,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Ein Satz je Stufe, fürs Protokoll.
const _stufeKurz = {
  Bestaetigungen.keine: 'Änderungen in Moodle laufen ohne Rückfrage',
  Bestaetigungen.mittel:
      'Freigabe vor Ändern, Verschieben, Sichtbarkeit, Löschen',
  Bestaetigungen.alle:
      'Freigabe vor jedem Schreibvorgang, auch verborgen Angelegtem',
};

/// Das Feld in der Titelzeile: welche Bestätigungen die Lehrkraft vor
/// Änderungen in Moodle will. Bei „keine" ist das ganze Feld in Warnfarbe --
/// abgeschaltete Rückfragen sollen man im Vorbeigehen sehen.
class BestaetigungenFeld extends StatelessWidget {
  const BestaetigungenFeld({
    required this.stufe,
    required this.aendern,
    this.compact = false,
    super.key,
  });

  final Bestaetigungen stufe;
  final Future<void> Function(Bestaetigungen) aendern;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final warnung = stufe == Bestaetigungen.keine;
    final farbe = Theme.of(context).colorScheme;
    final vorn = warnung ? farbe.onError : farbe.onSurface;
    final label = 'Bestätigungen: ${stufe.text}';
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Tooltip(
        message: label,
        child: Material(
          color: warnung ? farbe.error : farbe.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: warnung ? farbe.error : farbe.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<Bestaetigungen>(
                value: stufe,
                isDense: true,
                // Ohne feste Zeilenhöhe: Die Einträge im Menü sind zweizeilig
                // (Name und Kurztext) und passen nicht in die Vorgabe von 48.
                itemHeight: null,
                borderRadius: BorderRadius.circular(8),
                focusColor: Colors.transparent,
                iconEnabledColor: vorn,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: vorn),
                // Im geöffneten Menü steht jede Stufe mit ihrem Kurztext; im Feld
                // selbst ist nur Platz für ihren Namen.
                selectedItemBuilder: (_) => [
                  for (final x in Bestaetigungen.values)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (x == Bestaetigungen.keine) ...[
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 18,
                            color: vorn,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          compact ? x.text : 'Bestätigungen: ${x.text}',
                          style: TextStyle(
                            color: vorn,
                            fontWeight: x == Bestaetigungen.keine
                                ? FontWeight.bold
                                : null,
                          ),
                        ),
                      ],
                    ),
                ],
              items: [
                for (final x in Bestaetigungen.values)
                  DropdownMenuItem(
                    value: x,
                    child: SizedBox(
                      width: 320,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            x.text,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: x == Bestaetigungen.keine
                                  ? farbe.error
                                  : null,
                            ),
                          ),
                          Text(
                            _stufeKurz[x]!,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
              onChanged: (x) {
                if (x != null) unawaited(aendern(x));
              },
            ),
          ),
        ),
      ),
    ),
  );
  }
}

/// Der Hilfe-Dialog hinter dem Fragezeichen neben dem Feld.
Future<void> bestaetigungenHilfe(
  BuildContext context, {
  String? profilname,
  String? mcpName,
}) => showDialog<void>(
  context: context,
  builder: (context) {
    final klein = Theme.of(context).textTheme.bodySmall;
    final farbe = Theme.of(context).colorScheme;
    Widget stufe(String name, Color? ton, String was, String wofuer) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(color: ton),
          ),
          const SizedBox(height: 2),
          Text(was),
          const SizedBox(height: 2),
          Text(wofuer, style: klein),
        ],
      ),
    );
    return AlertDialog(
      title: Text(
        profilname == null
            ? 'Bestätigungen vor Änderungen'
            : '$profilname ($mcpName) — Bestätigungen vor Änderungen',
      ),
      content: SizedBox(
        width: 620,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Bevor die App etwas in Moodle schreibt, zeigt sie Ihnen in einem Fenster, was '
                'geschieht -- mit Kurs, Namen und, wo es Text gibt, einem Vergleich vorher/nachher. '
                'Hier stellen Sie ein, wie oft das sein soll. Ohne Entscheidung innerhalb von '
                '30 Minuten geschieht nichts.',
                style: klein,
              ),
              const Divider(height: 28),
              stufe(
                'alle',
                null,
                'Jeder Vorgang, der in Moodle etwas schreibt, wird gezeigt -- auch verborgen '
                    'Angelegtes und was die KI gleich danach hineinschreibt, Kopien, neue Fragenkategorien '
                    'und importierte Fragen.',
                'Für den Anfang, solange Sie sehen wollen, was die KI tut. Rechnen Sie mit vielen '
                    'Fenstern: Eine Lernsituation mit zwölf Blättern bedeutet zwölf Bestätigungen.',
              ),
              stufe(
                'mittel',
                null,
                'Gezeigt wird, was Bestehendes anfasst oder sofort für Lernende sichtbar wird: '
                    'Ändern, Verschieben, Sichtbarkeit, Löschen, sichtbar Anlegen.',
                'Die Voreinstellung. Neues entsteht verborgen und ohne Rückfrage, ebenso was die KI '
                    'gleich danach hineinschreibt, etwa die Spalten eines neuen Boards -- sehen kann es '
                    'nur, wer den Kurs bearbeiten darf, und sichtbar wird es erst mit Ihrer Freigabe.',
              ),
              stufe(
                'keine',
                farbe.error,
                'Schreibfreigaben entfallen, auch beim Löschen einzelner Objekte. Das Ersetzen eines Kurses '
                    'durch eine Wiederherstellung (es löscht alle Inhalte) braucht weiterhin Ihre Entscheidung.',
                'Nur für den Fall, dass Sie sich sicher sind und zügig arbeiten wollen. Das Feld ist '
                    'dann rot. Was bleibt: Die KI kommt an keine Daten von Lernenden, nennt vor jedem '
                    'Verschieben, Verbergen und Löschen den Namen, wie er jetzt in Moodle steht, und '
                    'bricht ab, wenn er nicht passt. Jeder Vorgang steht im Protokoll. Die Freigabe je '
                    'Bildschirmfoto bleibt in jedem Fall: Sie entscheidet nicht über eine Änderung, '
                    'sondern darüber, welches Bild aus Ihrem Kurs an die KI geht.',
              ),
              const Divider(height: 28),
              Text(
                'Die Einstellung bleibt über einen Neustart hinweg. Die KI kann sie nicht ändern und '
                'erfährt nur, welche gilt -- damit sie keine Rückfrage ankündigt, die nicht kommt.',
                style: klein,
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Schließen'),
        ),
      ],
    );
  },
);
