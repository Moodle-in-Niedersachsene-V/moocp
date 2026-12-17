// Der Dialog „Einstellungen": was sich dauerhaft einstellen lässt, ohne
// Anmeldedaten -- die stehen auf der Hauptseite.
//
// Vier Abschnitte: die Update-Prüfung (update/update.dart), der Weg zum
// Dialog „KI-Werkzeuge einrichten", die Plugins (nur, wenn es welche gibt)
// und, ganz unten und unauffällig, das Verbinden einer weiteren
// Moodle-Instanz (E32). Wer nur eine hat -- fast jeder --, braucht den letzten
// nie und sieht von Profilen sonst nichts.
//
// Die Dialoge zu Plugins stehen in plugin_verwaltung.dart.
// Der Zugangsschlüssel steht hier bewusst nicht: Eingetragen wird er nur von der App selbst (E13), und jede Anzeige
// wäre ein weiterer Weg, ihn aus Versehen weiterzugeben. Wer ihn braucht,
// findet ihn in der README.

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'einstellungen.dart';
import 'nur_maus.dart';
import 'plugin/plugins.dart';
import 'profil.dart';
import 'protokoll.dart';
import 'update/update.dart';
import 'update/update_kanal.dart';
import 'update/update_dialoge.dart';

enum EinstellungenErgebnis {
  /// Nichts weiter zu tun.
  fertig,

  /// Die Lehrkraft will zu „KI-Werkzeuge einrichten"; der Aufrufer öffnet ihn,
  /// damit nicht zwei Dialoge übereinanderliegen.
  einrichten,

  /// Ein Update wird installiert: Die App muss sich jetzt beenden.
  beenden,

  /// Das aktuell ausgewählte MCP-Profil entfernen.
  profilLoeschen,

  /// Eine weitere Moodle-Instanz verbinden: Der Aufrufer öffnet den
  /// Profil-Dialog.
  profilHinzufuegen,

  /// Die Plugins ansehen und ändern: Der Aufrufer öffnet [PluginsDialog].
  plugins,

  /// Offene Sperren nach unklaren Schreibvorgängen ansehen und aufheben: Der
  /// Aufrufer öffnet den Dialog (sperren_dialog.dart, E37).
  sperren,
}

/// Einmaliger Hinweis vor dem Wechsel zu weniger geprüften Versionen (E39).
class NightlyHinweisDialog extends StatelessWidget {
  const NightlyHinweisDialog({super.key});

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        child: NurMaus(
          child: AlertDialog(
            title: const Text('Testversionen (Nightly) verwenden?'),
            content: const SizedBox(
              width: 520,
              child: Text(
                'Nightlies können deutlich mehr Fehler enthalten, weil sie deutlich weniger geprüft sind. '
                'Datenschutz und Freigaben funktionieren wie in der stabilen Version. '
                'Zurück wechseln Sie in den Einstellungen unter „Update-Kanal“ zu „Stabil“. '
                'Dort bietet moocp direkt die letzte stabile Version zum Einspielen an, auch bei kleinerer '
                'Versionsnummer. Einstellungen und gespeicherte Anmeldedaten bleiben erhalten.',
              ),
            ),
            actions: [
              Sperrzeit(
                builder: (bereit) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: bereit ? () => Navigator.pop(context, false) : null,
                      child: const Text('Abbrechen'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: bereit ? () => Navigator.pop(context, true) : null,
                      child: const Text('Nightly verwenden'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

class EinstellungenDialog extends StatefulWidget {
  const EinstellungenDialog({
    required this.einstellungen,
    required this.protokoll,
    required this.eigene,
    required this.updateMoeglich,
    this.updatePaket,
    this.imBrowserOeffnen,
    required this.sitzungLaeuft,
    this.profilname,
    this.mcpName,
    this.profilLoeschenMoeglich = false,
    this.weitereInstanzMoeglich = false,
    this.plugins,
    this.profile = const [],
    super.key,
  });

  final Einstellungen einstellungen;
  final Protokoll protokoll;

  /// Die laufende Version, etwa „0.9.4".
  final String eigene;

  /// Ob diese App nach Updates sucht: unter Windows, wenn sie sich selbst
  /// ersetzen kann, auf dem Mac und unter Linux, wenn sie aus einem Paket
  /// installiert ist (update.dart).
  final bool updateMoeglich;

  /// Mac und Linux: das Paket, aus dem die App stammt; dann sagt die Suche
  /// nur Bescheid und öffnet die Datei mit [imBrowserOeffnen].
  final UpdatePaket? updatePaket;
  final Future<void> Function(Uri adresse)? imBrowserOeffnen;

  /// Ob der MCP-Server läuft; dann hängt womöglich eine Sitzung eines KI-Werkzeugs
  /// daran, die ein Update verlöre.
  final bool sitzungLaeuft;

  /// Profilname und MCP-Name, nur mit mehreren Profilen; sonst null, und der
  /// Titel heißt einfach „Einstellungen".
  final String? profilname;
  final String? mcpName;

  /// Ob es mehr als ein Profil gibt, also eines zu löschen ist (eines bleibt
  /// immer).
  final bool profilLoeschenMoeglich;

  /// Ob die App eine weitere Instanz anlegen kann (der Aufrufer weiß es).
  final bool weitereInstanzMoeglich;

  /// Die beim Start gefundenen Plugins; null oder leer, solange es keine gibt.
  /// Dann fehlt der Abschnitt „Plugins" ganz.
  final Plugins? plugins;

  /// Die Instanzprofile: Erst ab zwei ist von Profilen die Rede (E32).
  final List<Profil> profile;

  @override
  State<EinstellungenDialog> createState() => _EinstellungenDialogState();
}

class _EinstellungenDialogState extends State<EinstellungenDialog> {
  bool _sucht = false;

  Future<void> _umschalten(bool an) async {
    setState(() => widget.einstellungen.updatePruefen = an);
    try {
      await widget.einstellungen.speichern();
    } catch (e) {
      widget.protokoll.eintrag(
        Art.fehler,
        'Einstellungen nicht gespeichert (${e.runtimeType})',
      );
    }
    widget.protokoll.eintrag(
      Art.info,
      an
          ? 'Update-Prüfung eingeschaltet: einmal täglich bei GitHub'
          : 'Update-Prüfung ausgeschaltet: keine Anfrage an GitHub',
    );
  }

  Future<void> _kanalWechseln(UpdateKanal? kanal) async {
    final e = widget.einstellungen;
    if (kanal == null) return;
    setState(() => _sucht = true);
    if (kanal == UpdateKanal.nightly && !e.nightlyHinweisGesehen) {
      final ja = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const NightlyHinweisDialog(),
      );
      if (!mounted) return;
      if (ja != true) {
        setState(() => _sucht = false);
        return;
      }
    }
    var gespeichert = false;
    try {
      await e.updateKanalSpeichern(kanal);
      gespeichert = true;
      widget.protokoll.eintrag(Art.info, 'Update-Kanal: ${kanal.text}');
    } catch (x) {
      widget.protokoll.eintrag(Art.fehler, 'Update-Kanal nicht gespeichert (${x.runtimeType})');
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Update-Kanal nicht gespeichert'),
            content: const Text('Die bisherige Wahl bleibt bestehen. Bitte versuchen Sie es erneut.'),
            actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Schließen'))],
          ),
        );
      }
    }
    if (mounted && gespeichert && kanal == UpdateKanal.stabil && istNightly(widget.eigene)) {
      await _suchen(rueckkehrStabil: true);
    }
    if (mounted) setState(() => _sucht = false);
  }

  Future<void> _suchen({bool rueckkehrStabil = false}) async {
    setState(() => _sucht = true);
    final beenden = await updateSchritt(
      context,
      einstellungen: widget.einstellungen,
      protokoll: widget.protokoll,
      eigene: widget.eigene,
      manuell: !rueckkehrStabil,
      rueckkehrStabil: rueckkehrStabil,
      sitzungLaeuft: widget.sitzungLaeuft,
      paket: widget.updatePaket,
      imBrowserOeffnen: widget.imBrowserOeffnen,
    );
    if (!mounted) return;
    setState(() => _sucht = false);
    if (beenden) Navigator.pop(context, EinstellungenErgebnis.beenden);
  }

  @override
  Widget build(BuildContext context) {
    final klein = Theme.of(context).textTheme.bodySmall;
    final e = widget.einstellungen;
    final an = e.updatePruefen == true;
    return AlertDialog(
      title: Text(widget.profilname == null
          ? 'Einstellungen'
          : 'Einstellungen — ${widget.profilname} (${widget.mcpName})'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Updates', style: Theme.of(context).textTheme.titleSmall),
              if (!widget.updateMoeglich)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    Platform.isWindows
                        ? 'Diese Version kann sich nicht selbst aktualisieren: Sie läuft nicht aus '
                              'dem Installationsverzeichnis, oder die Prüfung ist über die Kommandozeile '
                              'abgeschaltet ($keinUpdateSchalter).'
                        : 'Diese Version sucht nicht nach Updates: Sie ist nicht aus einem der Pakete '
                              'installiert (auf dem Mac: nicht aus „Programme“ gestartet), oder die '
                              'Prüfung ist über die Kommandozeile abgeschaltet ($keinUpdateSchalter).',
                    style: klein,
                  ),
                )
              else ...[
                const Text('Update-Kanal'),
                DropdownButton<UpdateKanal>(
                  value: e.updateKanal,
                  isExpanded: true,
                  items: [
                    for (final kanal in UpdateKanal.values)
                      DropdownMenuItem(value: kanal, child: Text(kanal.text)),
                  ],
                  onChanged: _sucht ? null : _kanalWechseln,
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: an,
                  onChanged: _sucht ? null : (v) => _umschalten(v ?? false),
                  title: const Text(
                    'Einmal täglich bei GitHub nach einer neuen Version sehen',
                  ),
                  subtitle: Text(
                    'GitHub erfährt dabei Ihre IP-Adresse und den Zeitpunkt. Nichts aus '
                    'Moodle wird übertragen.',
                    style: klein,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    e.updateZuletzt == null
                        ? 'Noch nicht gesucht. Sie verwenden moocp ${widget.eigene}.'
                        : 'Zuletzt gesucht am ${e.updateZuletzt}. Sie verwenden moocp ${widget.eigene}.',
                    style: klein,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton(
                    onPressed: _sucht ? null : _suchen,
                    child: Text(
                      _sucht ? 'Sucht …' : 'Jetzt nach Updates suchen',
                    ),
                  ),
                ),
                if (e.updateKanal == UpdateKanal.stabil && istNightly(widget.eigene))
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton(
                      onPressed: _sucht ? null : () => _suchen(rueckkehrStabil: true),
                      child: const Text('Stabile Version erneut suchen'),
                    ),
                  ),
              ],
              const Divider(height: 32),
              Text(
                'KI-Werkzeuge',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Claude Code, Codex (ChatGPT-App oder CLI), LM Studio und Antigravity brauchen die Verbindung zu dieser App und '
                  'die Skills in der Version, die zu ihr gehört. Dort wählen Sie auch, welche '
                  'davon eingerichtet werden.',
                  style: klein,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton(
                  onPressed: _sucht
                      ? null
                      : () => Navigator.pop(
                          context,
                          EinstellungenErgebnis.einrichten,
                        ),
                  child: const Text('Verbindung und Skills prüfen'),
                ),
              ),
              const Divider(height: 32),
              Text('Offene Sperren', style: Theme.of(context).textTheme.titleSmall),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Blieb nach einer Änderung unklar, ob Moodle sie gespeichert hat, ändert moocp dasselbe '
                  'Objekt nicht noch einmal. Hier heben Sie eine solche Sperre auf, wenn Sie in Moodle '
                  'nachgesehen haben.',
                  style: klein,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton(
                  key: const Key('sperren'),
                  onPressed: _sucht ? null : () => Navigator.pop(context, EinstellungenErgebnis.sperren),
                  child: const Text('Offene Sperren ansehen …'),
                ),
              ),
              if (widget.plugins != null) ...[
                const Divider(height: 32),
                Text('Plugins', style: Theme.of(context).textTheme.titleSmall),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    widget.plugins!.eintraege.isEmpty
                        ? 'Zusätzliche Erweiterungen aus eigenen Projekten. Hier können Sie ein Plugin aus einer '
                              'Archivdatei installieren.'
                        : 'moocp hat Plugins gefunden: zusätzliche Erweiterungen aus eigenen Projekten. Hier sehen '
                              'Sie, welchen Sie zugestimmt haben'
                              '${widget.profile.length > 1 ? ', und schalten sie je Moodle-Instanz ein oder aus' : ''}.',
                    style: klein,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton(
                    key: const Key('plugins'),
                    onPressed: _sucht
                        ? null
                        : () => Navigator.pop(context, EinstellungenErgebnis.plugins),
                    child: const Text('Plugins ansehen und ändern …'),
                  ),
                ),
              ],
              if (widget.weitereInstanzMoeglich || widget.profilLoeschenMoeglich) ...[
                const Divider(height: 32),
                Text(
                  'Mehrere Moodle-Instanzen',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                if (widget.weitereInstanzMoeglich) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Nur nötig, wenn Sie mit mehr als einer Moodle-Instanz arbeiten, etwa einer '
                      'Test- neben der Produktivinstanz. Jede bekommt eine eigene Anmeldung, '
                      'Freigabestufe und einen eigenen MCP-Server.',
                      style: klein,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton(
                      key: const Key('add-profile'),
                      onPressed: _sucht
                          ? null
                          : () => Navigator.pop(
                              context,
                              EinstellungenErgebnis.profilHinzufuegen,
                            ),
                      child: const Text('Weitere Moodle-Instanz verbinden …'),
                    ),
                  ),
                ],
                if (widget.profilLoeschenMoeglich)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton.icon(
                      key: const Key('delete-profile'),
                      onPressed: _sucht
                          ? null
                          : () => Navigator.pop(
                              context,
                              EinstellungenErgebnis.profilLoeschen,
                            ),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('MCP-Profil löschen'),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: _sucht
              ? null
              : () => Navigator.pop(context, EinstellungenErgebnis.fertig),
          child: const Text('Schließen'),
        ),
      ],
    );
  }
}
