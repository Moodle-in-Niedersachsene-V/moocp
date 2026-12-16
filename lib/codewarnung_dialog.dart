// Das Fenster der Codewarnung (E43, codewarnung.dart): Ein Werkzeug oder ein
// Plugin hat ausdrücklich angefordert, dass eine Regel für Code und Elemente
// (E22) für genau einen Vorgang nicht gilt, und die Lehrkraft entscheidet:
// „Abbrechen“ oder „Trotzdem ausführen“.
//
// Es kommt wie die Datenschutzwarnung durch die Freigaben (freigabe.dart,
// `FreigabeAnfrage.codewarnung`) und erbt damit alles, was dort gilt: eine
// Anfrage nach der anderen, die Frist, das Schließen beim Abbruch des Clients,
// die Frage auf jeder Stufe. Entschieden wird nur mit der Maus ([NurMaus]) und
// erst nach der Wartezeit ([Sperrzeit]). Es sieht anders aus als jede Freigabe
// (roter Rahmen, rote Titelzeile, Warnzeichen), damit niemand es aus
// Gewohnheit bestätigt. Die Befunde hat moocp selbst ermittelt; die Begründung
// kommt vom Aufrufer und steht deshalb in einem eigenen, so benannten Kasten.

import 'package:material_ui/material_ui.dart';

import 'codewarnung.dart';
import 'freigabe.dart';
import 'nur_maus.dart';

const _rot = Color(0xFFB71C1C);

class CodewarnungDialog extends StatelessWidget {
  const CodewarnungDialog(this.anfrage, this.freigaben, {this.profilname, this.mcpName, super.key});

  /// Die Anfrage der Freigaben; [FreigabeAnfrage.codewarnung] ist gesetzt.
  final FreigabeAnfrage anfrage;
  final Freigaben freigaben;
  final String? profilname;
  final String? mcpName;

  Codewarnung get warnung => anfrage.codewarnung!;

  String _restfrist() {
    final rest = anfrage.ablauf?.difference(DateTime.now()) ?? freigaben.frist;
    final minuten = (rest.inSeconds / 60).round();
    return minuten <= 1 ? 'einer Minute' : '$minuten Minuten';
  }

  Widget _kasten(ThemeData theme, {Key? key, required Widget child, Color? rand}) => Container(
    key: key,
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      border: Border.all(color: rand ?? Colors.black26),
      borderRadius: BorderRadius.circular(4),
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
    ),
    child: child,
  );

  Widget _befund(ThemeData theme, CodeBefund b, int nr) => _kasten(
    theme,
    key: ValueKey('codewarnung-befund-$nr'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(b.regel.text, style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        SelectableText(b.zeile, style: const TextStyle(fontFamily: 'Consolas', fontSize: 12)),
        const SizedBox(height: 4),
        for (final r in b.risiken)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('• ', style: TextStyle(color: _rot, fontWeight: FontWeight.bold)),
                Expanded(child: Text(r, style: const TextStyle(color: _rot))),
              ],
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final w = warnung;
    // Entschieden wird nur mit der Maus (nur_maus.dart).
    return NurMaus(
      child: AlertDialog(
        // Roter Rahmen und rote Titelzeile: Das Fenster soll auf den ersten
        // Blick keine der gewöhnlichen Freigaben sein.
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: _rot, width: 4),
          borderRadius: BorderRadius.circular(8),
        ),
        clipBehavior: Clip.antiAlias,
        titlePadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
        title: Container(
          color: _rot,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: Colors.white, size: 32),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      anfrage.titel,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 20),
                    ),
                  ),
                ],
              ),
              if (profilname != null) Text('$profilname ($mcpName)', style: const TextStyle(color: Colors.white70)),
            ],
          ),
        ),
        content: SizedBox(
          width: 760,
          height: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Hier soll eine Regel für Code und Elemente für genau diesen Vorgang nicht gelten. '
                        'Die Befunde hat moocp selbst ermittelt; die Begründung kommt vom Aufrufer und ist nicht '
                        'geprüft. Führen Sie nur aus, wenn Sie den Code kennen und ihm vertrauen.',
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Aufrufer: ${anfrage.aufrufer ?? 'die KI'} – ${w.werkzeug} – ${w.anzahl} '
                        '${w.anzahl == 1 ? 'Befund' : 'Befunde'}',
                        style: theme.textTheme.titleSmall,
                      ),
                      if (w.sicherung) ...[
                        const SizedBox(height: 4),
                        const Text('Aus einer Sicherung: nur Pfad, Art und Anzahl, kein Text aus der Datei.'),
                      ],
                      // Alle Befunde, scrollbar: Die Lehrkraft stimmt nie etwas
                      // zu, das sie nicht gesehen hat.
                      for (final (i, b) in w.befunde.indexed) _befund(theme, b, i),
                      _kasten(
                        theme,
                        key: const ValueKey('codewarnung-begruendung'),
                        rand: _rot,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Begründung (vom Aufrufer, nicht geprüft)',
                                style: TextStyle(fontWeight: FontWeight.bold)),
                            const SizedBox(height: 4),
                            SelectableText(w.begruendung),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Wer so etwas im Alltag öfter braucht, legt dazu bitte ein Issue im moocp-Repository an – '
                        'dann gibt es vielleicht eine dauerhaft bessere Lösung.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Ohne Entscheidung innerhalb von ${_restfrist()} ${anfrage.ohneEntscheidung}.',
                style: theme.textTheme.bodySmall,
              ),
              // Nach der Entscheidung kommt der nächste Dialog -- die Lehrkraft
              // soll das vorher wissen.
              ListenableBuilder(
                listenable: freigaben,
                builder: (context, _) => switch (freigaben.wartend) {
                  0 => const SizedBox.shrink(),
                  final n => Text(
                    n == 1 ? '1 weitere Anfrage wartet.' : '$n weitere Anfragen warten.',
                    style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.bold),
                  ),
                },
              ),
            ],
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        actions: [
          // Die Knöpfe nehmen erst nach der Wartezeit etwas an (Sperrzeit).
          Sperrzeit(
            builder: (bereit) => SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 24,
                runSpacing: 8,
                children: [
                  // Ruhig und zuerst: die vorgesehene Antwort.
                  FilledButton(
                    key: const ValueKey('codewarnung-abbrechen'),
                    onPressed: bereit ? () => Navigator.of(context).pop(false) : null,
                    child: Text(anfrage.ablehnen),
                  ),
                  // Abgesetzt, rot, mit Warnzeichen: Ausführen ist eine bewusste Tat.
                  FilledButton.icon(
                    key: const ValueKey('codewarnung-ausfuehren'),
                    style: FilledButton.styleFrom(backgroundColor: _rot, foregroundColor: Colors.white),
                    icon: const Icon(Icons.warning_amber_rounded),
                    onPressed: bereit ? () => Navigator.of(context).pop(true) : null,
                    label: Text(anfrage.knopf),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
