import 'dart:async';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../plattform/linux_schluesselbund.dart' show SchluesselbundFehler;
import '../plugin/ablage.dart';
import '../plugin/plugins.dart';
import '../plugin/zustand.dart';
import '../protokoll.dart';

/// Der Problem-Bericht eines Plugins (E42): zeigt die Meldung im Klartext mit
/// „Kopieren“ und – falls das Plugin Update-Quellen nennt – einem Link zum
/// Issue-Tracker der ersten Quelle. moocp verschickt selbst nichts.
class PluginProblemBerichtDialog extends StatefulWidget {
  const PluginProblemBerichtDialog({
    required this.eintrag,
    required this.meldung,
    required this.jetzt,
    this.imBrowserOeffnen,
    this.kopieren,
    super.key,
  });

  final PluginEintrag eintrag;
  final PluginZustandsmeldung meldung;
  final DateTime jetzt;
  final Future<void> Function(Uri adresse)? imBrowserOeffnen;
  final Future<void> Function(String text)? kopieren;

  @override
  State<PluginProblemBerichtDialog> createState() => _PluginProblemBerichtDialogState();
}

class _PluginProblemBerichtDialogState extends State<PluginProblemBerichtDialog> {
  bool _kopiert = false;

  Future<void> _berichtKopieren(String bericht) async {
    final kopieren = widget.kopieren;
    if (kopieren != null) {
      await kopieren(bericht);
    } else {
      await Clipboard.setData(ClipboardData(text: bericht));
    }
    if (mounted) setState(() => _kopiert = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final klein = theme.textTheme.bodySmall;
    final tracker = pluginTrackerLink(widget.eintrag.beschreibung?.updateQuellen ?? const []);
    final bericht = pluginProblemBericht(widget.eintrag, widget.meldung, jetzt: widget.jetzt);
    final abgelaufen = widget.meldung.abgelaufen(widget.jetzt);
    return AlertDialog(
      title: Text('Problem: ${widget.eintrag.anzeigename}'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.eintrag.beschreibung != null)
              Text('Version ${widget.eintrag.beschreibung!.version}', style: klein),
            if (widget.meldung.bis != null)
              Text(
                abgelaufen
                    ? 'Abgelaufen seit ${zustandZeitpunktText(widget.meldung.bis!, widget.jetzt)}'
                    : 'Gültig bis ${zustandZeitpunktText(widget.meldung.bis!, widget.jetzt)}',
                style: klein,
              ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 240),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                border: Border.all(color: theme.colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(6),
              ),
              child: SingleChildScrollView(child: SelectableText(widget.meldung.text)),
            ),
            const SizedBox(height: 10),
            Text(
              'moocp verschickt nichts von selbst. Sie können den Bericht kopieren und dem Autor des Plugins melden.',
              style: klein,
            ),
            if (tracker != null) ...[
              const SizedBox(height: 8),
              Text('Issue-Tracker:', style: klein?.copyWith(fontWeight: FontWeight.bold)),
              SelectableText(tracker.toString(), style: klein),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton.icon(
          icon: Icon(_kopiert ? Icons.check : Icons.copy, size: 18),
          label: Text(_kopiert ? 'Kopiert' : 'Kopieren'),
          onPressed: () => _berichtKopieren(bericht),
        ),
        if (tracker != null)
          OutlinedButton.icon(
            icon: const Icon(Icons.open_in_new, size: 18),
            label: const Text('Issue-Tracker öffnen'),
            onPressed: widget.imBrowserOeffnen == null ? null : () => widget.imBrowserOeffnen!(tracker),
          ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Schließen')),
      ],
    );
  }
}

/// Says that the new version is not in place, why, and what to do. A failed
/// switch offers the restart of moocp; while a program opened by the plugin is
/// still running, a restart would not help, so there is only „Schließen“.
/// Closes with true for the restart; the update stays pending otherwise.
class PluginUpdateFailedDialog extends StatelessWidget {
  const PluginUpdateFailedDialog({
    required this.name,
    required this.reason,
    required this.canRestart,
    super.key,
  });

  final String name;
  final String reason;
  final bool canRestart;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('„$name“ ist noch nicht aktualisiert'),
        content: SizedBox(
          width: 460,
          child: Text([
            reason,
            if (canRestart)
              'Beim nächsten Start setzt moocp das Update ein. Möchten Sie moocp jetzt neu starten? '
                  'Was die KI gerade tut, wird dabei abgebrochen.',
          ].join('\n\n')),
        ),
        actions: [
          if (canRestart) ...[
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Später')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('moocp jetzt neu starten')),
          ] else
            FilledButton(onPressed: () => Navigator.pop(context, false), child: const Text('Schließen')),
        ],
      );
}

class PluginDeinstallierenDialog extends StatefulWidget {
  const PluginDeinstallierenDialog({
    super.key,
    required this.name,
    required this.ordner,
    required this.reste,
  });

  final String name;
  final String ordner;
  final PluginAblageReste? reste;

  @override
  State<PluginDeinstallierenDialog> createState() => _PluginDeinstallierenDialogState();
}

class _PluginDeinstallierenDialogState extends State<PluginDeinstallierenDialog> {
  bool _datenLoeschen = false;

  @override
  Widget build(BuildContext context) {
    final reste = widget.reste;
    return AlertDialog(
      title: Text('Plugin „${widget.name}“ deinstallieren?'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Der Plugin-Ordner „${widget.ordner}“ und die Zustimmung zu diesem Plugin werden entfernt.'),
            if (reste != null && reste.hatWelche) ...[
              const SizedBox(height: 12),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _datenLoeschen,
                onChanged: (v) => setState(() => _datenLoeschen = v == true),
                title: Text('${reste.beschreibung} dieses Plugins ebenfalls löschen'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (deinstallieren: true, datenLoeschen: _datenLoeschen)),
          child: const Text('Deinstallieren'),
        ),
      ],
    );
  }
}

/// Ermittelt die Kurznamen vorhandener Plugins für die Prüfung auf verwaiste
/// Ablagen. Liefert null, wenn die Plugins nicht gelesen werden konnten
/// (`plugins == null`) oder mindestens ein Ordner keine gültige Beschreibung
/// hat: Dann wird die Prüfung übersprungen, damit kein vorhandenes Plugin
/// versehentlich als entfernt gilt.
Set<String>? vorhandeneKurznamenFuerAblage(Plugins? plugins, {String? entwicklungKurzname}) {
  if (plugins == null) return null;
  final vorhanden = <String>{};
  for (final e in plugins.eintraege) {
    final b = e.beschreibung;
    if (b == null) return null;
    vorhanden.add(b.kurzname);
  }
  if (entwicklungKurzname != null) vorhanden.add(entwicklungKurzname);
  return vorhanden;
}

/// Prüft beim Start auf Ablagereste von Plugins, die außerhalb der App
/// (etwa über einen eigenen Installer) deinstalliert wurden, und fragt die
/// Lehrkraft je Plugin, ob Datenordner, Einstellungen und Geheimnisse gelöscht
/// oder behalten werden sollen (E42).
Future<void> verwaisteAblagenSchritt(
  BuildContext context, {
  required PluginAblage ablage,
  required Set<String> vorhandene,
  required Protokoll protokoll,
}) async {
  ablage.vorhandeneAktualisieren(vorhandene);
  final verwaiste = ablage.verwaisteKurznamen(vorhandene);
  for (final kurzname in verwaiste) {
    if (!context.mounted) return;
    final reste = ablage.restePruefen(kurzname);
    if (!reste.hatWelche) continue;
    final loeschen = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: Text('Daten des entfernten Plugins „$kurzname“ löschen?'),
        content: SizedBox(
          width: 480,
          child: Text(
            'Das Plugin „$kurzname“ ist nicht mehr installiert. '
            'Es liegen noch gespeicherte Daten dazu vor (${reste.beschreibung}). '
            'Sollen diese gelöscht werden?',
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Behalten'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    if (loeschen == true) {
      try {
        await ablage.allesLoeschen(kurzname);
        protokoll.eintrag(Art.info, 'Ablage des entfernten Plugins „$kurzname“ gelöscht');
      } catch (x) {
        protokoll.eintrag(Art.fehler, 'Ablage des entfernten Plugins „$kurzname“ nicht gelöscht (${x.runtimeType})');
        if (context.mounted) {
          final hinweis = x is SchluesselbundFehler
              ? x.meldung
              : 'Die Daten des entfernten Plugins „$kurzname“ ließen sich nicht vollständig löschen (${x.runtimeType}).';
          await showDialog<void>(
            context: context,
            builder: (_) => AlertDialog(
              title: const Text('Ablage nicht vollständig gelöscht'),
              content: Text(hinweis),
              actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
            ),
          );
        }
      }
    } else if (loeschen == false) {
      ablage.behaltenMerken(kurzname);
      protokoll.eintrag(Art.info, 'Ablage des entfernten Plugins „$kurzname“ behalten');
    }
  }
}
