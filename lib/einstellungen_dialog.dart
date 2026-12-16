// Der Dialog „Einstellungen": was sich dauerhaft einstellen lässt, ohne
// Anmeldedaten -- die stehen auf der Hauptseite.
//
// Vier Abschnitte: die Update-Prüfung (update/update.dart), der Weg zum
// Dialog „KI-Werkzeuge einrichten", die Plugins (nur, wenn es welche gibt)
// und, ganz unten und unauffällig, das Verbinden einer weiteren
// Moodle-Instanz (E32). Wer nur eine hat -- fast jeder --, braucht den letzten
// nie und sieht von Profilen sonst nichts.
//
// Dazu die Dialoge zu Plugins (E35): „Plugin zulassen" beim Start und beim
// Ändern einer Zustimmung, „Plugins" mit dem Stand je Plugin und
// „Entwicklungs-Plugin anhängen" beim Start mit `--plugin-entwicklung`. Sie stehen
// hier, weil sie zu den Einstellungen gehören und Material nutzen: Jede Datei,
// die es einbindet, zeigt eine Meldung der Analyse zur Umstellung auf
// material_ui, und die Zahl der Dateien soll nicht wachsen.
// Der Zugangsschlüssel steht hier bewusst nicht: Eingetragen wird er nur von der App selbst (E13), und jede Anzeige
// wäre ein weiterer Weg, ihn aus Versehen weiterzugeben. Wer ihn braucht,
// findet ihn in der README.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'einstellungen.dart';
import 'nur_maus.dart';
import 'plattform/linux_schluesselbund.dart' show SchluesselbundFehler;
import 'plattform/plattform.dart' show benutzerordner;
import 'plugin/archiv.dart';
import 'plugin/beschreibung.dart';
import 'plugin/entscheidung.dart';
import 'plugin/entwicklung.dart';
import 'plugin/ablage.dart';
import 'plugin/laufende_plugins.dart';
import 'plugin/plugins.dart';
import 'plugin/zustand.dart';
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

/// Die Antwort des Dialogs „Plugin zulassen“.
class PluginAntwort {
  const PluginAntwort({required this.zugestimmt, this.profile = const {}, this.ablageLoeschen = false});

  final bool zugestimmt;

  /// Die Kennungen der Instanzprofile, in denen das Plugin eingeschaltet sein
  /// soll; bei einer Ablehnung leer.
  final Set<String> profile;

  /// Ob beim Wechsel eines Plugins ohne Weg zur KI auf einen Weg zur KI die
  /// vorhandene Ablage (Datenordner, Einstellungen, Geheimnisse) gelöscht
  /// werden soll (E42, #439). Bei Ablehnung immer false.
  final bool ablageLoeschen;
}

/// Der Satz zur Verantwortung (E35). Er steht bei jeder Zustimmung da, auch
/// wenn das Plugin keine Zusatzadressen anmeldet: Er sagt, wofür moocp
/// einsteht und wofür nicht, und die Lehrkraft soll ihn nie überlesen können,
/// weil er „schon bekannt“ ist.
const pluginVerantwortung =
    'Die Zusagen von moocp gelten für moocp und für alles, was durch moocp zu Moodle geht. '
    'Für die Fehler des Plugins, für Schäden und für seine eigenen Datenwege steht sein Autor ein; '
    'moocp gibt dafür keine Gewähr.';

/// Der Dialog „Plugin zulassen“: Name, Version, Herkunft, die Zusatzadressen
/// mit Art und Grund und der Satz zur Verantwortung; mit mehreren
/// Instanzprofilen die Wahl, wo das Plugin eingeschaltet wird (alle
/// vorgewählt, E32). Rückgabe: [PluginAntwort]; sonst gibt es keinen Weg hinaus
/// (kein Escape, kein Klick daneben).
///
/// Er kommt beim Start nach vorn, oft während die Lehrkraft woanders schreibt,
/// und wird deshalb wie eine Freigabe nur mit der Maus und erst nach der
/// Wartezeit entschieden ([NurMaus], [Sperrzeit], E4). Eine Zustimmung ist
/// keine Freigabe: Freigabe heißt nur der Schreibvorgang (E4), Zustimmung das
/// Annehmen eines Plugins (E35).
class PluginZustimmungDialog extends StatefulWidget {
  const PluginZustimmungDialog({
    required this.eintrag,
    required this.profile,
    this.vorgewaehlt,
    this.herkunft = PluginInstallationsherkunft.eigenerInstaller,
    this.ablageHinweis,
    super.key,
  });

  /// Das Plugin; es lädt (Beschreibung vorhanden).
  final PluginEintrag eintrag;

  /// Alle Instanzprofile. Mit nur einem gibt es keine Auswahl: Das Plugin gilt
  /// dort, die Zustimmung selbst ist der bewusste Schritt.
  final List<Profil> profile;

  /// Die Kennungen der vorgewählten Profile; null: alle. Beim Ändern einer
  /// Zustimmung die, in denen das Plugin eingeschaltet war.
  final Set<String>? vorgewaehlt;

  /// Über welchen Weg das Plugin installiert wurde (Datei, eigener Installer
  /// oder Katalog; E42, #438). „Geprüft“ steht hier nie.
  final PluginInstallationsherkunft herkunft;

  /// Vorhandene Ablagedaten (Datenordner, Einstellungen, Geheimnisse), wenn das
  /// Plugin zuvor ohne Weg zur KI zugestimmt war und nun einen Weg zur KI hat
  /// (E42, #439). Ist gesetzt und [PluginAblageReste.hatWelche] wahr, weist der
  /// Dialog darauf hin und bietet ein Kontrollkästchen (Vorgabe aus) zum
  /// Löschen an.
  final PluginAblageReste? ablageHinweis;

  @override
  State<PluginZustimmungDialog> createState() => _PluginZustimmungDialogState();
}

class _PluginZustimmungDialogState extends State<PluginZustimmungDialog> {
  late final Set<String> _gewaehlt = widget.profile.length == 1
      ? {widget.profile.single.kennung}
      : {...(widget.vorgewaehlt ?? widget.profile.map((p) => p.kennung))};
  bool _ablageLoeschen = false;

  @override
  Widget build(BuildContext context) {
    final b = widget.eintrag.beschreibung!;
    final theme = Theme.of(context);
    final klein = theme.textTheme.bodySmall;
    return PopScope(
      canPop: false,
      child: NurMaus(
        child: AlertDialog(
          title: const Text('Plugin zulassen'),
          content: SizedBox(
            width: 620,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(b.name, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                  Text('Version ${b.version}'),
                  // „laut Plugin“: Die Angabe steht in der Beschreibungsdatei,
                  // geprüft ist sie nicht.
                  Text('Herkunft laut Plugin: ${b.herkunft}'),
                  Text('Installiert über: ${widget.herkunft.anzeige}'),
                  Text(b.werkzeuge ? 'Werkzeuge für die KI: ja.' : 'Werkzeuge für die KI: keine.'),
                  const SizedBox(height: 16),
                  _ZusatzadressenAbschnitt(b.zusatzadressen),
                  if (b.aktionen.isNotEmpty) _AktionenAbschnitt(b.aktionen),
                  if (widget.ablageHinweis != null && widget.ablageHinweis!.hatWelche) ...[
                    const SizedBox(height: 16),
                    Material(
                      color: theme.colorScheme.secondaryContainer,
                      shape: RoundedRectangleBorder(
                        side: BorderSide(color: theme.colorScheme.outline),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.warning_amber_rounded, color: theme.colorScheme.onSecondaryContainer, size: 20),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Vorhandene Ablage (${widget.ablageHinweis!.beschreibung}): '
                                    'Dieses Plugin hatte bisher keinen Weg zur KI und erhält nun Zugang zu '
                                    'KI-Werkzeugen. Daten, die ohne Weg zur KI gesammelt wurden, könnten sonst '
                                    'unbemerkt in einen KI-Weg gelangen.',
                                    style: TextStyle(color: theme.colorScheme.onSecondaryContainer),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            CheckboxListTile(
                              key: const Key('plugin-zustimmung-ablage-loeschen'),
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              value: _ablageLoeschen,
                              title: Text('Vorhandene Ablage löschen (${widget.ablageHinweis!.beschreibung})'),
                              onChanged: (an) => setState(() => _ablageLoeschen = an == true),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (widget.profile.length > 1) ...[
                    const Divider(height: 32),
                    Text('In diesen Moodle-Instanzen einschalten', style: theme.textTheme.titleSmall),
                    for (final profil in widget.profile)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _gewaehlt.contains(profil.kennung),
                        title: Text('${profil.name} (${profil.mcpName})'),
                        onChanged: (an) => setState(
                          () => an == true ? _gewaehlt.add(profil.kennung) : _gewaehlt.remove(profil.kennung),
                        ),
                      ),
                  ],
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(color: theme.colorScheme.outline),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(pluginVerantwortung),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Ihre Zustimmung gilt für genau diese Version und diesen Stand der Dateien. '
                    'Bei einem Update über moocp mit unveränderten Rechten fragt moocp nicht neu; '
                    'ändern sich Rechte oder Dateien von Hand, fragt moocp erneut.',
                    style: klein,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            // Die Knöpfe nehmen erst nach der Wartezeit etwas an (Sperrzeit).
            Sperrzeit(
              builder: (bereit) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(
                    onPressed: bereit ? () => Navigator.pop(context, const PluginAntwort(zugestimmt: false)) : null,
                    child: const Text('Ablehnen'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: bereit
                        ? () => Navigator.pop(
                            context,
                            PluginAntwort(
                              zugestimmt: true,
                              profile: {..._gewaehlt},
                              ablageLoeschen: _ablageLoeschen,
                            ),
                          )
                        : null,
                    child: const Text('Zustimmen'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ZusatzadressenAbschnitt extends StatelessWidget {
  const _ZusatzadressenAbschnitt(this.adressen);

  final List<Zusatzadresse> adressen;

  @override
  Widget build(BuildContext context) {
    if (adressen.isEmpty) return const Text('Zusatzadressen: keine.');
    final theme = Theme.of(context);
    final farben = theme.colorScheme;
    final hatAdmin = adressen.any((z) => z.istAdmin);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Zusatzadressen', style: theme.textTheme.titleSmall),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: Text(
            'Diese Seiten Ihrer Moodle-Instanz darf das Plugin über moocp ansprechen, auch wenn '
            'moocp sie sonst nicht freigibt. Hinter ihnen können Namen von Personen stehen.',
            style: theme.textTheme.bodySmall,
          ),
        ),
        if (hatAdmin)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: farben.errorContainer,
              border: Border.all(color: farben.error),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, color: farben.onErrorContainer, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Achtung – Adminbereich: Dieses Plugin meldet Zusatzadressen im Adminbereich (/admin/) an. '
                    'Änderungen dort betreffen die ganze Moodle-Instanz, nicht nur einzelne Kurse. '
                    'Schreiben über diese Adressen fragt deshalb auf jeder Freigabestufe.',
                    style: TextStyle(color: farben.onErrorContainer, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
        for (final z in adressen) _ZusatzadresseZeile(z),
      ],
    );
  }
}

class _ZusatzadresseZeile extends StatelessWidget {
  const _ZusatzadresseZeile(this.adresse);

  final Zusatzadresse adresse;

  @override
  Widget build(BuildContext context) {
    final farben = Theme.of(context).colorScheme;
    final schreibt = adresse.art == ZugriffsArt.schreiben;
    final admin = adresse.istAdmin;
    final zeile = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 84,
          padding: const EdgeInsets.symmetric(vertical: 2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: schreibt || admin ? farben.errorContainer : farben.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            adresse.art.name,
            style: TextStyle(fontWeight: FontWeight.bold, color: schreibt || admin ? farben.onErrorContainer : null),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(adresse.muster.text, style: const TextStyle(fontFamily: 'Consolas')),
                  ),
                  if (admin) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: farben.error,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'Adminbereich',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: farben.onError,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              Text(adresse.grund),
            ],
          ),
        ),
      ],
    );
    if (!admin) {
      return Padding(padding: const EdgeInsets.only(bottom: 8), child: zeile);
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: farben.errorContainer.withValues(alpha: 0.35),
        border: Border.all(color: farben.error),
        borderRadius: BorderRadius.circular(4),
      ),
      child: zeile,
    );
  }
}

class _AktionenAbschnitt extends StatelessWidget {
  const _AktionenAbschnitt(this.aktionen);

  final List<PluginAktion> aktionen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final farben = theme.colorScheme;
    final klein = theme.textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text('Aktionen', style: theme.textTheme.titleSmall),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: Text(
            'Diese Aktionen zeigt moocp als Knöpfe an. Nur markierte Aktionen darf auch die KI auslösen.',
            style: klein,
          ),
        ),
        for (final a in aktionen)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 112,
                  padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: a.fuerKi ? farben.secondaryContainer : farben.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    a.fuerKi ? 'auch für KI' : 'nur per Klick',
                    style: TextStyle(
                      fontWeight: a.fuerKi ? FontWeight.bold : FontWeight.normal,
                      color: a.fuerKi ? farben.onSecondaryContainer : null,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(a.text),
                      Text(
                        a.istFenster
                            ? (a.fuerKi
                                  ? 'fenster · Hauptknopf (eigenes Fenster, keine Antwort an die KI)'
                                  : 'fenster · Hauptknopf (eigenes Fenster)')
                            : a.kennung,
                        style: klein,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Der Schritt beim Start (anmeldung.dart, startBisAnmeldung): Für jedes
/// Plugin, über dessen jetzigen Stand noch nichts entschieden ist, kommt der
/// Dialog „Plugin zulassen“. Die Antwort -- auch eine Ablehnung -- wird
/// gespeichert, damit nicht bei jedem Start gefragt wird; ein Plugin, das nicht
/// lädt, kommt nicht dran. Nichts hier startet ein Plugin.
///
/// [ohneKurzname]: Ist ein Entwicklungs-Plugin mit diesem Kurznamen
/// angehängt, fragt der Schritt nicht nach dem installierten mit demselben
/// Kurznamen; es startet in diesem Lauf ohnehin nicht, und seine Zustimmung
/// bleibt, wie sie ist.
PluginAblageReste? _ablageHinweisFuer(Plugins plugins, PluginEintrag eintrag, PluginAblage? ablage) {
  if (ablage == null || !plugins.wechseltAufWegZurKi(eintrag)) return null;
  final kurzname = eintrag.beschreibung?.kurzname;
  if (kurzname == null) return null;
  final reste = ablage.restePruefen(kurzname);
  return reste.hatWelche ? reste : null;
}

Future<bool> _ablageVorZustimmungLoeschen(
  BuildContext context,
  PluginEintrag eintrag,
  PluginAblage? ablage,
  Protokoll? protokoll,
) async {
  final kurzname = eintrag.beschreibung?.kurzname;
  if (ablage == null || kurzname == null) return true;
  try {
    await ablage.allesLoeschen(kurzname);
    protokoll?.eintrag(Art.info, 'Ablage des Plugins „$kurzname“ vor neuer Zustimmung gelöscht');
    return true;
  } catch (x) {
    protokoll?.eintrag(
      Art.fehler,
      'Ablage des Plugins „$kurzname“ nicht vollständig gelöscht (${x.runtimeType})',
    );
    if (context.mounted) {
      final hinweis = x is SchluesselbundFehler
          ? x.meldung
          : 'Datenordner, Einstellungen oder Geheimnisse dieses Plugins ließen sich nicht vollständig löschen '
                '(${x.runtimeType}).';
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Ablage nicht vollständig gelöscht'),
          content: Text(hinweis),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
        ),
      );
    }
    return false;
  }
}

Future<void> pluginSchritt(
  BuildContext context, {
  required Plugins plugins,
  required List<Profil> profile,
  String? ohneKurzname,
  LaufendePlugins? laufende,
  PluginAblage? ablage,
  Protokoll? protokoll,
}) async {
  for (final stand in plugins.offene) {
    if (!context.mounted) return;
    if (ohneKurzname != null && stand.eintrag.beschreibung?.kurzname == ohneKurzname) continue;
    final ablageHinweis = _ablageHinweisFuer(plugins, stand.eintrag, ablage);
    final antwort = await showDialog<PluginAntwort>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PluginZustimmungDialog(
        eintrag: stand.eintrag,
        profile: profile,
        herkunft: plugins.herkunft(stand.eintrag),
        ablageHinweis: ablageHinweis,
      ),
    );
    // Ohne Antwort (nicht möglich: der Dialog kennt nur seine zwei Knöpfe)
    // bleibt es bei „noch nicht entschieden“.
    if (antwort == null) continue;
    if (antwort.zugestimmt && antwort.ablageLoeschen) {
      if (!context.mounted) return;
      final geloescht = await _ablageVorZustimmungLoeschen(context, stand.eintrag, ablage, protokoll);
      if (!geloescht) continue;
    }
    try {
      await plugins.entscheiden(stand.eintrag, zugestimmt: antwort.zugestimmt, profile: antwort.profile);
    } on PluginFehler catch (f) {
      // Protokolliert hat Plugins.entscheiden bereits; hier noch den Zustand
      // „Problem“ setzen, damit die Lehrkraft den Grund im Dialog sieht.
      laufende?.zustandSetzen(
        stand.eintrag,
        PluginZustandsmeldung(art: PluginZustandsart.problem, text: f.grund),
      );
    }
  }
}

/// Der Dialog „Entwicklungs-Plugin anhängen“ (plugin/entwicklung.dart): Er
/// kommt bei jedem Start mit `--plugin-entwicklung`, bevor die App sich mit
/// dem Plugin verbindet, und tritt an die Stelle von Zustimmung und
/// Prüfsumme. Er nennt Ordner, Port, Name und die Zusatzadressen, sagt, dass
/// ein Programm außerhalb der Installation angehängt wird, und dass ablehnen
/// soll, wer es nicht selbst so gestartet hat. Den Schlüssel nennt er nicht.
/// Rückgabe: true heißt anhängen; die Antwort gilt für diesen Lauf der App
/// und wird nie gespeichert.
///
/// Entschieden wird wie bei einer Freigabe nur mit der Maus und erst nach der
/// Wartezeit ([NurMaus], [Sperrzeit], E4); kein Escape, kein Klick daneben.
class EntwicklungsPluginDialog extends StatelessWidget {
  const EntwicklungsPluginDialog({required this.plugin, super.key});

  final EntwicklungsPlugin plugin;

  @override
  Widget build(BuildContext context) {
    final b = plugin.beschreibung;
    final theme = Theme.of(context);
    final klein = theme.textTheme.bodySmall;
    return PopScope(
      canPop: false,
      child: NurMaus(
        child: AlertDialog(
          title: const Text('Entwicklungs-Plugin anhängen'),
          content: SizedBox(
            width: 620,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'moocp wurde mit $pluginEntwicklungSchalter gestartet und soll ein Plugin anhängen, das schon '
                    'läuft. Das Programm liegt außerhalb der Installation von moocp; welcher Code dahinter läuft, '
                    'kann moocp nicht prüfen.',
                  ),
                  const SizedBox(height: 16),
                  Text(b.name, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                  Text('Version ${b.version}'),
                  Text('Ordner: ${plugin.ordner}'),
                  Text('Port: 127.0.0.1:${plugin.port}'),
                  Text(b.werkzeuge ? 'Werkzeuge für die KI: ja.' : 'Werkzeuge für die KI: keine.'),
                  const SizedBox(height: 16),
                  _ZusatzadressenAbschnitt(b.zusatzadressen),
                  if (b.aktionen.isNotEmpty) _AktionenAbschnitt(b.aktionen),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'Hängen Sie das Plugin nur an, wenn Sie es selbst so gestartet haben. Sonst lehnen Sie ab: '
                      'Ein fremdes Programm bekäme hier über moocp Zugriff auf Ihre Moodle-Kurse.',
                      style: TextStyle(color: theme.colorScheme.onErrorContainer, fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(color: theme.colorScheme.outline),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(pluginVerantwortung),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Die Antwort gilt, bis moocp endet, und wird nicht gespeichert; beim nächsten Start fragt moocp '
                    'wieder. Das Plugin ist in jedem Moodle-Profil eingeschaltet.',
                    style: klein,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            // Die Knöpfe nehmen erst nach der Wartezeit etwas an (Sperrzeit).
            Sperrzeit(
              builder: (bereit) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(
                    onPressed: bereit ? () => Navigator.pop(context, false) : null,
                    child: const Text('Ablehnen'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: bereit ? () => Navigator.pop(context, true) : null,
                    child: const Text('Anhängen'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Der Schritt beim Start mit `--plugin-entwicklung` (anmeldung.dart,
/// startBisAnmeldung, an der Stelle der Zustimmung zu Plugins). [vorbereiten]
/// liest Beschreibungsdatei und Schlüssel (plugin/entwicklung.dart,
/// entwicklungVorbereiten); scheitert das, sagt ein Hinweis den Grund, und
/// die App läuft ohne das Plugin. Sonst fragt [EntwicklungsPluginDialog].
/// Liefert das Plugin, wenn die Lehrkraft es anhängen will, sonst null.
/// Nichts davon wird gespeichert, und der Testbetrieb beantwortet nichts.
Future<EntwicklungsPlugin?> entwicklungSchritt(
  BuildContext context, {
  required EntwicklungsPlugin Function() vorbereiten,
  required Protokoll protokoll,
}) async {
  final EntwicklungsPlugin plugin;
  try {
    plugin = vorbereiten();
  } on PluginFehler catch (f) {
    protokoll.eintrag(Art.fehler, 'Entwicklungs-Plugin nicht angehängt: ${f.grund}');
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Entwicklungs-Plugin nicht angehängt'),
          content: SizedBox(
            width: 520,
            child: Text(
              'moocp wurde mit $pluginEntwicklungSchalter gestartet, kann das Plugin aber nicht anhängen: '
              '${f.grund} moocp läuft ohne dieses Plugin.',
            ),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
        ),
      );
    }
    return null;
  }
  protokoll.eintrag(
    Art.info,
    'Entwicklungs-Plugin angefragt: „${plugin.name}“ aus ${plugin.ordner}, Port ${plugin.port}',
  );
  if (!context.mounted) return null;
  final ja = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => EntwicklungsPluginDialog(plugin: plugin),
  );
  if (ja == true) {
    protokoll.eintrag(Art.info, 'Entwicklungs-Plugin „${plugin.name}“: angenommen, für diesen Lauf');
    return plugin;
  }
  protokoll.eintrag(Art.info, 'Entwicklungs-Plugin „${plugin.name}“: abgelehnt; moocp läuft ohne es');
  return null;
}

/// Was der Dialog „Plugins“ über den Lauf eines zugestimmten Plugins sagt,
/// das gerade nicht läuft, und ob es ein Fehler ist; null, wenn es läuft.
/// Während eines Neustarts nach einem Absturz läuft es nicht und hat keinen
/// Startfehler -- das ist weder „ab dem nächsten Start“ noch ein Ausfall.
({String text, bool fehler})? pluginLaufHinweis(LaufendePlugins laufende, PluginEintrag e) {
  if (laufende.laeuft(e)) return null;
  if (laufende.startetNeu(e)) {
    return (text: 'Das Plugin hat sich unerwartet beendet und wird gerade neu gestartet.', fehler: false);
  }
  return switch (laufende.startfehler(e)) {
    final String grund when laufende.ausgefallen(e) => (
      text: 'Ausgefallen: $grund',
      fehler: true,
    ),
    final String grund => (text: 'Nicht gestartet: $grund', fehler: true),
    null => (text: 'Das Plugin läuft ab dem nächsten Start von moocp.', fehler: false),
  };
}

/// Der Dialog „Plugins“ (Einstellungen): je gefundenem Plugin der Stand,
/// gemeldeter Zustand (E42), Profile (wenn es mehrere gibt, E32) und nach
/// einem Ausfall der Knopf „Neu starten“. Die Zustimmung ändern führt in
/// denselben Dialog wie beim Start; ein Profil ein- oder ausschalten braucht
/// keine neue Zustimmung und gilt für Aufrufe gleich, in der Werkzeugliste
/// eines KI-Werkzeugs ab seiner nächsten Sitzung.
class PluginsDialog extends StatefulWidget {
  const PluginsDialog({
    required this.plugins,
    required this.profile,
    this.aktuellesProfil,
    this.laufende,
    this.ablage,
    this.protokoll,
    this.imBrowserOeffnen,
    this.jetzt,
    this.kopieren,
    this.pluginsOrdner,
    this.dateiWaehlen,
    this.archivSystem,
    this.archivArch,
    super.key,
  });

  final Plugins plugins;
  final List<Profil> profile;

  /// Das in moocp gerade gewählte Instanzprofil, für das ein Klick auf eine
  /// Aktion gilt (E42); ohne Angabe das erste Profil in [profile].
  final Profil? aktuellesProfil;

  /// Die laufenden Plugins, für ihren Zustand; null, wenn die App keine
  /// startet.
  final LaufendePlugins? laufende;

  /// Ablage für Plugins (Datenordner, Einstellungen, Geheimnisse, E42); für
  /// die Rückfrage beim Deinstallieren.
  final PluginAblage? ablage;

  /// Protokoll für Fehlermeldungen beim Deinstallieren und Installieren (nur
  /// Fehlertyp, nie Inhalte).
  final Protokoll? protokoll;

  /// Öffnet einen Link im Standardbrowser (z. B. Issue-Tracker bei Problem).
  final Future<void> Function(Uri adresse)? imBrowserOeffnen;

  /// Aktueller Zeitpunkt für die Anzeige abgelaufener Zustände; Vorgabe ist
  /// [DateTime.now].
  final DateTime Function()? jetzt;

  /// Kopiert Text in die Zwischenablage; Vorgabe ist [Clipboard.setData].
  final Future<void> Function(String text)? kopieren;

  /// Zielordner für „Plugin aus Datei installieren“ (`plugins/`); null blendet
  /// die Schaltfläche aus.
  final Directory? pluginsOrdner;

  /// Wählt eine Plugin-Archivdatei aus; ohne Angabe öffnet der eingebaute
  /// Dateiwahl-Dialog. Tests setzen hier ein Double ein.
  final Future<File?> Function()? dateiWaehlen;

  /// Überschreibt System/Architektur bei der Archivprüfung (nur für Tests).
  final String? archivSystem;
  final String? archivArch;

  @override
  State<PluginsDialog> createState() => _PluginsDialogState();
}

class _PluginsDialogState extends State<PluginsDialog> {
  Timer? _ablaufTimer;
  final _laufendeAktionen = <String>{};
  final _aktionsMeldungen = <String, PluginAktionErgebnis>{};
  String? _updateHinweis;

  Profil? get _gewaehltesProfil =>
      widget.aktuellesProfil ?? (widget.profile.isNotEmpty ? widget.profile.first : null);

  @override
  void initState() {
    super.initState();
    widget.laufende?.aenderungen.addListener(_aktualisieren);
    _ablaufPlanen();
  }

  @override
  void didUpdateWidget(covariant PluginsDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.laufende, widget.laufende)) {
      oldWidget.laufende?.aenderungen.removeListener(_aktualisieren);
      widget.laufende?.aenderungen.addListener(_aktualisieren);
    }
    _ablaufPlanen();
  }

  @override
  void dispose() {
    _ablaufTimer?.cancel();
    widget.laufende?.aenderungen.removeListener(_aktualisieren);
    super.dispose();
  }

  /// Plant einen Timer auf das früheste noch offene `bis` aller angezeigten
  /// Plugin-Zustände, damit die offene Liste beim Ablauf von selbst umschaltet.
  void _ablaufPlanen() {
    _ablaufTimer?.cancel();
    _ablaufTimer = null;
    final laufende = widget.laufende;
    if (laufende == null) return;
    final aktuell = (widget.jetzt ?? DateTime.now)();
    DateTime? naechstes;
    for (final s in widget.plugins.staende) {
      final bis = laufende.zustand(s.eintrag)?.bis;
      if (bis == null || aktuell.isAfter(bis)) continue;
      if (naechstes == null || bis.isBefore(naechstes)) naechstes = bis;
    }
    if (naechstes == null) return;
    final wartezeit = naechstes.difference(aktuell) + const Duration(milliseconds: 1);
    _ablaufTimer = Timer(wartezeit, _aktualisieren);
  }

  void _aktualisieren() {
    _ablaufPlanen();
    if (mounted) setState(() {});
  }

  Future<void> _entscheiden(PluginStand stand) async {
    final ablageHinweis = _ablageHinweisFuer(widget.plugins, stand.eintrag, widget.ablage);
    final antwort = await showDialog<PluginAntwort>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PluginZustimmungDialog(
        eintrag: stand.eintrag,
        profile: widget.profile,
        vorgewaehlt: stand.zustand == PluginZustand.zugestimmt ? stand.profile : null,
        herkunft: widget.plugins.herkunft(stand.eintrag),
        ablageHinweis: ablageHinweis,
      ),
    );
    if (antwort == null) return;
    if (antwort.zugestimmt && antwort.ablageLoeschen) {
      if (!mounted) return;
      final geloescht = await _ablageVorZustimmungLoeschen(context, stand.eintrag, widget.ablage, widget.protokoll);
      if (!geloescht) return;
    }
    try {
      await widget.plugins.entscheiden(stand.eintrag, zugestimmt: antwort.zugestimmt, profile: antwort.profile);
    } on PluginFehler catch (f) {
      widget.laufende?.zustandSetzen(
        stand.eintrag,
        PluginZustandsmeldung(art: PluginZustandsart.problem, text: f.grund),
      );
    }
    if (mounted) setState(() {});
  }

  Future<void> _ausDateiInstallieren() async {
    final zielOrdner = widget.pluginsOrdner;
    if (zielOrdner == null) return;
    final datei = widget.dateiWaehlen != null
        ? await widget.dateiWaehlen!()
        : await showDialog<File>(
            context: context,
            builder: (_) => const _ArchivDateiWahlDialog(),
          );
    if (datei == null || !mounted) return;

    // Läuft das betroffene Plugin schon, erst direkt vor dem Einsetzen beenden,
    // nachdem Prüfsumme, System und Entpacken ins Staging erfolgreich waren.
    final PluginArchivInstallation ergebnis;
    try {
      ergebnis = await pluginAusArchivInstallieren(
        datei,
        pluginsOrdner: zielOrdner,
        system: widget.archivSystem,
        arch: widget.archivArch,
        vorEinsetzen: (ordnerName) async {
          final laufende = widget.laufende;
          if (laufende == null) return;
          final vorhanden = widget.plugins.eintraege
              .where((e) => e.ordner == ordnerName || e.beschreibung?.kurzname == ordnerName)
              .firstOrNull;
          if (vorhanden != null) {
            await laufende.pluginBeenden(vorhanden);
          }
        },
      );
    } on PluginFehler catch (f) {
      widget.protokoll?.eintrag(Art.fehler, 'Plugin aus Datei nicht installiert: ${f.grund}');
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Plugin nicht installiert'),
            content: SizedBox(width: 460, child: Text(f.grund)),
            actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Schließen'))],
          ),
        );
      }
      return;
    } catch (x) {
      widget.protokoll?.eintrag(Art.fehler, 'Plugin aus Datei nicht installiert (${x.runtimeType})');
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Plugin nicht installiert'),
            content: SizedBox(
              width: 460,
              child: Text('Das Plugin-Archiv ließ sich nicht installieren (${x.runtimeType}).'),
            ),
            actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Schließen'))],
          ),
        );
      }
      return;
    }

    await widget.plugins.herkunftSetzen(ergebnis.ordner, PluginInstallationsherkunft.datei);
    final eintrag = await widget.plugins.neuLaden(zielOrdner, ordner: ergebnis.ordner);
    widget.protokoll?.eintrag(
      Art.info,
      'Plugin „${ergebnis.beschreibung.name}“ aus Datei installiert (Ordner „${ergebnis.ordner}“)',
    );
    if (!mounted) return;
    setState(() {});
    if (eintrag != null && eintrag.ladbar) {
      final uebernahme = await widget.plugins.geprueftesUpdateUebernehmen(eintrag);
      if (!mounted) return;
      if (uebernahme != PluginUpdateUebernahme.neueZustimmungNoetig) {
        final hinweis = pluginUpdateHinweisText(eintrag, uebernahme);
        setState(() => _updateHinweis = hinweis);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(hinweis)));
      } else {
        setState(() => _updateHinweis = null);
        await _entscheiden(widget.plugins.stand(eintrag));
      }
    }
  }

  Future<void> _schalten(PluginStand stand, Profil profil, bool an) async {
    await widget.plugins.profilSchalten(stand.eintrag, profil.kennung, an);
    if (mounted) setState(() {});
  }

  Future<void> _updateSchalten(PluginEintrag e, bool an) async {
    await widget.plugins.updateSchalten(e, an);
    if (mounted) setState(() {});
  }

  Future<void> _deinstallieren(PluginEintrag e) async {
    final ablage = widget.ablage;
    final kurzname = e.beschreibung?.kurzname;
    final reste = ablage != null && kurzname != null ? ablage.restePruefen(kurzname) : null;
    final antwort = await showDialog<({bool deinstallieren, bool datenLoeschen})>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PluginDeinstallierenDialog(
        name: e.anzeigename,
        ordner: e.ordner,
        reste: reste,
      ),
    );
    if (antwort == null || !antwort.deinstallieren) return;
    try {
      await widget.laufende?.pluginBeenden(e);
      await widget.plugins.deinstallieren(e);
    } catch (x) {
      widget.protokoll?.eintrag(Art.fehler, 'Plugin im Ordner „${e.ordner}“ nicht deinstalliert (${x.runtimeType})');
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('Plugin nicht deinstalliert'),
            content: Text('Der Plugin-Ordner „${e.ordner}“ ließ sich nicht entfernen (${x.runtimeType}).'),
            actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
          ),
        );
      }
      return;
    }
    if (ablage != null && kurzname != null) {
      if (antwort.datenLoeschen) {
        try {
          await ablage.allesLoeschen(kurzname);
        } catch (x) {
          widget.protokoll?.eintrag(
            Art.fehler,
            'Ablage des Plugins „$kurzname“ nicht vollständig gelöscht (${x.runtimeType})',
          );
          if (mounted) {
            final hinweis = x is SchluesselbundFehler
                ? x.meldung
                : 'Datenordner, Einstellungen oder Geheimnisse dieses Plugins ließen sich nicht vollständig löschen '
                      '(${x.runtimeType}).';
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
      } else if (reste?.hatWelche ?? false) {
        ablage.behaltenMerken(kurzname);
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _neustarten(PluginEintrag e) async {
    final laufende = widget.laufende;
    if (laufende == null) return;
    await laufende.neustarten(e);
    if (mounted) setState(() {});
  }

  String? _aktionsSperrgrund(PluginStand s, LaufendePlugins? laufende, Profil? profil) {
    if (s.zustand != PluginZustand.zugestimmt) {
      return 'Aktionen sind erst verfügbar, wenn dem Plugin zugestimmt wurde.';
    }
    if (laufende == null || !laufende.laeuft(s.eintrag)) {
      return laufende == null
          ? 'Das Plugin läuft gerade nicht.'
          : (pluginLaufHinweis(laufende, s.eintrag)?.text ?? 'Das Plugin läuft gerade nicht.');
    }
    if (profil == null) return 'Kein Instanzprofil gewählt.';
    if (!s.aktivIn(profil.kennung)) {
      return 'Das Plugin ist im Profil „${profil.name}“ ausgeschaltet.';
    }
    return null;
  }

  Future<void> _aktionKlicken(PluginEintrag e, PluginAktion aktion, Profil profil) async {
    final laufende = widget.laufende;
    if (laufende == null) return;
    final schluessel = '${e.ordner}:${aktion.kennung}';
    if (!_laufendeAktionen.add(schluessel)) return;
    setState(() => _aktionsMeldungen.remove(e.ordner));
    try {
      final ergebnis = await laufende.aktionAusfuehren(e, aktion.kennung, profil: profil);
      if (!mounted) return;
      setState(() {
        if (!ergebnis.ok || ergebnis.text.isNotEmpty) {
          _aktionsMeldungen[e.ordner] = ergebnis;
        }
      });
    } finally {
      _laufendeAktionen.remove(schluessel);
      if (mounted) setState(() {});
    }
  }

  Widget _aktionenLeiste(PluginStand s, ThemeData theme) {
    final e = s.eintrag;
    final aktionen = e.beschreibung?.aktionen ?? const <PluginAktion>[];
    if (aktionen.isEmpty) return const SizedBox.shrink();
    final profil = _gewaehltesProfil;
    final sperrgrund = _aktionsSperrgrund(s, widget.laufende, profil);
    final fenster = aktionen.where((a) => a.istFenster).firstOrNull;
    final weitere = [for (final a in aktionen) if (!a.istFenster) a];
    final meldung = _aktionsMeldungen[e.ordner];
    final klein = theme.textTheme.bodySmall;

    Widget knopf(PluginAktion a, {required bool haupt}) {
      final schluessel = '${e.ordner}:${a.kennung}';
      final laeuftGerade = _laufendeAktionen.contains(schluessel);
      final k = Key('plugin-aktion-${e.ordner}-${a.kennung}');
      final klick = sperrgrund != null || laeuftGerade || profil == null
          ? null
          : () => _aktionKlicken(e, a, profil);
      final button = haupt
          ? FilledButton(key: k, onPressed: klick, child: Text(a.text))
          : OutlinedButton(key: k, onPressed: klick, child: Text(a.text));
      return Tooltip(message: sperrgrund ?? a.text, child: button);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (fenster != null) knopf(fenster, haupt: true),
              for (final a in weitere) knopf(a, haupt: false),
            ],
          ),
          if (sperrgrund != null && s.zustand == PluginZustand.zugestimmt && (widget.laufende?.laeuft(e) ?? false))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(sperrgrund, style: klein),
            ),
          if (meldung != null && meldung.text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                meldung.text,
                style: meldung.ok ? klein : TextStyle(color: theme.colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _problemBerichtZeigen(PluginEintrag e, PluginZustandsmeldung meldung) async {
    await showDialog<void>(
      context: context,
      builder: (_) => PluginProblemBerichtDialog(
        eintrag: e,
        meldung: meldung,
        jetzt: (widget.jetzt ?? DateTime.now)(),
        imBrowserOeffnen: widget.imBrowserOeffnen,
        kopieren: widget.kopieren,
      ),
    );
  }

  Widget _zustandsAnzeige(PluginEintrag e, PluginZustandsmeldung meldung, ThemeData theme) {
    final aktuell = (widget.jetzt ?? DateTime.now)();
    final abgelaufen = meldung.abgelaufen(aktuell);
    final (symbol, farbe) = switch (meldung.art) {
      PluginZustandsart.inOrdnung => (
        Icons.check_circle_outline,
        abgelaufen ? theme.colorScheme.outline : Colors.green.shade700,
      ),
      PluginZustandsart.hinweis => (
        Icons.info_outline,
        abgelaufen ? theme.colorScheme.outline : Colors.orange.shade800,
      ),
      PluginZustandsart.problem => (Icons.error_outline, theme.colorScheme.error),
    };
    final zusatz = abgelaufen
        ? ' (abgelaufen)'
        : meldung.bis != null
        ? ' (gültig bis ${zustandZeitpunktText(meldung.bis!, aktuell)})'
        : '';
    final istProblem = meldung.art == PluginZustandsart.problem;
    final inhalt = Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: farbe.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(symbol, size: 18, color: farbe),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${meldung.art.anzeige}$zusatz',
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.bold, color: farbe),
                ),
              ),
              if (istProblem)
                Text(
                  'Bericht …',
                  style: theme.textTheme.bodySmall?.copyWith(color: farbe, fontWeight: FontWeight.bold),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(meldung.text, style: theme.textTheme.bodySmall),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: istProblem
          ? InkWell(
              key: Key('plugin-zustand-${e.ordner}'),
              borderRadius: BorderRadius.circular(6),
              onTap: () => _problemBerichtZeigen(e, meldung),
              child: inhalt,
            )
          : KeyedSubtree(key: Key('plugin-zustand-${e.ordner}'), child: inhalt),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final klein = theme.textTheme.bodySmall;
    final mehrere = widget.profile.length > 1;
    Widget karte(PluginStand s) {
      final e = s.eintrag;
      final laufende = widget.laufende;
      final meldung = laufende?.zustand(e);
      final (zustand, farbe) = switch (s.zustand) {
        PluginZustand.zugestimmt => ('Zugestimmt', null),
        PluginZustand.abgelehnt => ('Abgelehnt', null),
        PluginZustand.offen => ('Noch nicht entschieden', theme.colorScheme.error),
        PluginZustand.nichtGeladen => ('Wird nicht geladen', theme.colorScheme.error),
      };
      return Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(e.anzeigename, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
                ),
                Text(zustand, style: TextStyle(fontWeight: FontWeight.bold, color: farbe)),
              ],
            ),
            if (e.beschreibung != null) ...[
              Text('Version ${e.beschreibung!.version}', style: klein),
              Text('Herkunft laut Plugin: ${e.beschreibung!.herkunft}', style: klein),
            ],
            Text('Installiert über: ${widget.plugins.herkunft(e).anzeige}', style: klein),
            Text('Ordner: ${e.ordner}', style: klein),
            const SizedBox(height: 4),
            if (meldung != null) _zustandsAnzeige(e, meldung, theme),
            if (e.beschreibung?.aktionen.isNotEmpty ?? false) _aktionenLeiste(s, theme),
            if (s.zustand == PluginZustand.zugestimmt && laufende != null)
              if (pluginLaufHinweis(laufende, e) case final h?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(h.text, style: h.fehler ? TextStyle(color: theme.colorScheme.error) : klein),
                      if (laufende.ausgefallen(e))
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: OutlinedButton.icon(
                            key: Key('plugin-neustarten-${e.ordner}'),
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text('Neu starten'),
                            onPressed: () => _neustarten(e),
                          ),
                        ),
                    ],
                  ),
                ),
            // Werkzeuge, deren Name mit einem langen Profilnamen davor zu lang
            // wäre, fehlen in diesem Profil (laufende_plugins.dart).
            for (final h in widget.laufende?.zuLangeWerkzeuge(e, widget.profile) ?? const <String>[])
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(h, style: TextStyle(color: theme.colorScheme.error)),
              ),
            switch (s.zustand) {
              PluginZustand.nichtGeladen => Text(e.fehler!, style: TextStyle(color: theme.colorScheme.error)),
              PluginZustand.abgelehnt => Text('moocp nutzt dieses Plugin nicht.', style: klein),
              PluginZustand.offen => Text('Über diesen Stand haben Sie noch nicht entschieden.', style: klein),
              PluginZustand.zugestimmt when !mehrere => Text('Eingeschaltet.', style: klein),
              PluginZustand.zugestimmt => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Eingeschaltet in:', style: klein),
                    for (final profil in widget.profile)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: s.profile.contains(profil.kennung),
                        title: Text('${profil.name} (${profil.mcpName})'),
                        onChanged: (an) => _schalten(s, profil, an == true),
                      ),
                  ],
                ),
            },
            if (e.beschreibung?.updateQuellen.isNotEmpty ?? false)
              CheckboxListTile(
                key: Key('plugin-update-${e.ordner}'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: widget.plugins.updateEingeschaltet(e),
                onChanged: (an) => _updateSchalten(e, an == true),
                title: const Text('Bei der täglichen Suche auch nach Updates dieses Plugins sehen'),
                subtitle: Text(
                  'Nur wenn moocp täglich nach Updates sucht (Einstellungen, „Updates“), und nur, solange Sie dem '
                  'Plugin zugestimmt haben. Gefragt wird bei GitHub: ${e.beschreibung!.updateQuellen.join(', ')}.',
                  style: klein,
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (e.ladbar)
                    OutlinedButton(
                      onPressed: () => _entscheiden(s),
                      child: Text(s.zustand == PluginZustand.offen ? 'Entscheiden …' : 'Zustimmung ändern …'),
                    ),
                  OutlinedButton(
                    onPressed: () => _deinstallieren(e),
                    child: const Text('Deinstallieren …'),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return AlertDialog(
      title: const Text('Plugins'),
      content: SizedBox(
        width: 620,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_updateHinweis != null)
                Container(
                  key: const Key('plugin-update-hinweis'),
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, size: 18, color: theme.colorScheme.onSecondaryContainer),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _updateHinweis!,
                          style: TextStyle(color: theme.colorScheme.onSecondaryContainer),
                        ),
                      ),
                    ],
                  ),
                ),
              if (widget.plugins.staende.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text('Es sind noch keine Plugins installiert.', style: klein),
                )
              else
                for (final s in widget.plugins.staende) karte(s),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.pluginsOrdner != null)
          OutlinedButton.icon(
            key: const Key('plugin-aus-datei-installieren'),
            icon: const Icon(Icons.folder_open, size: 18),
            label: const Text('Plugin aus Datei installieren …'),
            onPressed: _ausDateiInstallieren,
          ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Schließen')),
      ],
    );
  }
}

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

class _PluginDeinstallierenDialog extends StatefulWidget {
  const _PluginDeinstallierenDialog({
    required this.name,
    required this.ordner,
    required this.reste,
  });

  final String name;
  final String ordner;
  final PluginAblageReste? reste;

  @override
  State<_PluginDeinstallierenDialog> createState() => _PluginDeinstallierenDialogState();
}

class _PluginDeinstallierenDialogState extends State<_PluginDeinstallierenDialog> {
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

/// Eingebauter Dateiwahl-Dialog für „Plugin aus Datei installieren“ (E42, #438):
/// navigiert durch Ordner und wählt eine `.zip`-Archivdatei aus (ohne fremdes
/// File-Picker-Paket, wie PfadDialog in plugin_dialoge.dart).
class _ArchivDateiWahlDialog extends StatefulWidget {
  const _ArchivDateiWahlDialog();

  @override
  State<_ArchivDateiWahlDialog> createState() => _ArchivDateiWahlDialogState();
}

class _ArchivDateiWahlDialogState extends State<_ArchivDateiWahlDialog> {
  static const _eintraegeHoechstens = 1000;
  final _eingabe = TextEditingController();
  String? _ordner;

  @override
  void initState() {
    super.initState();
    final heim = benutzerordner(Platform.environment);
    if (heim != null && Directory(heim).existsSync()) {
      _ordner = p.normalize(p.absolute(heim));
    }
  }

  @override
  void dispose() {
    _eingabe.dispose();
    super.dispose();
  }

  bool get _gueltig {
    final t = _eingabe.text.trim();
    return t.isNotEmpty && p.isAbsolute(t) && File(t).existsSync();
  }

  @override
  Widget build(BuildContext context) {
    final ordner = _ordner;
    List<FileSystemEntity>? inhalt;
    if (ordner != null) {
      try {
        inhalt =
            Directory(ordner)
                .listSync(followLinks: false)
                .where(
                  (e) => e is Directory || (e is File && e.path.toLowerCase().endsWith('.zip')),
                )
                .toList()
              ..sort((a, b) {
                if ((a is Directory) != (b is Directory)) return a is Directory ? -1 : 1;
                return p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase());
              });
      } on FileSystemException {
        inhalt = null;
      }
    }
    final eltern = ordner == null ? null : p.dirname(ordner);
    return AlertDialog(
      title: const Text('Plugin aus Datei installieren'),
      content: SizedBox(
        width: 560,
        height: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Wählen Sie das Plugin-Archiv (<kurzname>_<system>_<arch>_<version>.zip). '
              'Die zugehörige .sha256-Datei muss daneben liegen.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _eingabe,
              decoration: InputDecoration(
                labelText: 'Archivdatei (.zip)',
                isDense: true,
                helperText: _eingabe.text.trim().isEmpty || _gueltig ? null : 'Diese Datei gibt es nicht.',
              ),
              onChanged: (t) => setState(() {
                final o = t.trim();
                if (p.isAbsolute(o) && Directory(o).existsSync()) _ordner = p.normalize(o);
              }),
            ),
            Row(
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  label: const Text('Übergeordneter Ordner'),
                  onPressed: eltern == null || eltern == ordner
                      ? null
                      : () => setState(() => _ordner = p.normalize(eltern)),
                ),
                Expanded(
                  child: Text(
                    ordner ?? '',
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(border: Border.all(color: Colors.black12)),
                child: inhalt == null
                    ? const Center(child: Text('Dieser Ordner lässt sich nicht lesen.'))
                    : ListView(
                        children: [
                          for (final e in inhalt.take(_eintraegeHoechstens))
                            ListTile(
                              dense: true,
                              leading: Icon(e is Directory ? Icons.folder : Icons.archive_outlined, size: 20),
                              title: Text(p.basename(e.path)),
                              selected: p.equals(e.path, _eingabe.text.trim()),
                              onTap: () => e is Directory
                                  ? setState(() => _ordner = p.normalize(e.path))
                                  : setState(() => _eingabe.text = e.path),
                            ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(
          onPressed: _gueltig ? () => Navigator.pop(context, File(p.normalize(_eingabe.text.trim()))) : null,
          child: const Text('Installieren'),
        ),
      ],
    );
  }
}
