// Die Dialoge und die Liste der Plugins (E35, E42): „Plugin zulassen“ beim
// Start und beim Ändern einer Zustimmung, die Liste „Plugins“ in den
// Einstellungen mit dem Stand je Plugin, „Entwicklungs-Plugin anhängen“ beim
// Start mit `--plugin-entwicklung`, der Problem-Bericht, das Deinstallieren und
// die Wahl einer Archivdatei.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'einstellungen.dart';
import 'file_picker_dialog.dart';
import 'marketplace/liste.dart';
import 'marketplace/marketplace.dart';
import 'marketplace_bereich.dart';
import 'nur_maus.dart';
import 'plattform/linux_schluesselbund.dart' show SchluesselbundFehler;
import 'moodle/script_template.dart';
import 'plugin/ablage.dart';
import 'plugin/archiv.dart';
import 'plugin/beschreibung.dart';
import 'plugin/entscheidung.dart';
import 'plugin/entwicklung.dart';
import 'plugin/laufende_plugins.dart';
import 'plugin/plugin_update.dart';
import 'plugin/plugins.dart';
import 'plugin/pruefsumme.dart';
import 'plugin/zustand.dart';
import 'profil.dart';
import 'protokoll.dart';
import 'update/update.dart';
import 'update/updateliste.dart';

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
                  if (b.programm == null)
                    const Text('Programm: keines. moocp startet nichts; das Plugin bringt nur Skills mit.'),
                  Text(b.werkzeuge ? 'Werkzeuge für die KI: ja.' : 'Werkzeuge für die KI: keine.'),
                  const SizedBox(height: 16),
                  _ZusatzadressenAbschnitt(b.zusatzadressen),
                  _ScriptTemplatesSection(b.scriptTemplates),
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
                  const SizedBox(height: 8),
                  Text(
                    'Solange ein Plugin installiert ist, sieht moocp beim Start höchstens einmal täglich bei '
                    'GitHub nach, ob der Marketplace ein Plugin zurückgerufen oder eingestellt hat, auch ohne '
                    'Ihr Ja zur Update-Suche. GitHub erfährt dabei Ihre IP-Adresse und den Zeitpunkt.',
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

/// The script templates of a plugin (E51): red, with the servers and the whole
/// program code -- this consent takes the place of the code warning at every
/// insertion.
class _ScriptTemplatesSection extends StatelessWidget {
  const _ScriptTemplatesSection(this.templates);

  final List<ScriptTemplate> templates;

  @override
  Widget build(BuildContext context) {
    if (templates.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = TextStyle(color: colors.onErrorContainer);
    return Container(
      key: const Key('plugin-skript-vorlagen'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        border: Border.all(color: colors.error),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded, color: colors.onErrorContainer, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Programmcode in Ihren Kursen: Dieses Plugin bringt Skripte mit. Lassen Sie es zu, kann die KI '
                  'sie ohne weitere Codewarnung in Aktivitäten setzen, auf jeder Freigabestufe. Sie laufen in der '
                  'Moodle-Sitzung jedes Betrachters, auch in Ihrer.',
                  style: style.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          for (final t in templates) ...[
            const SizedBox(height: 8),
            Text(t.name, style: style.copyWith(fontWeight: FontWeight.bold)),
            Text('Was es laut Plugin tut: ${t.description}', style: style),
            Text('Server laut Plugin (ihre Betreiber können das Geladene später ändern): ${t.serversText}', style: style),
            const SizedBox(height: 4),
            Container(
              height: 160,
              width: double.infinity,
              color: colors.surface,
              padding: const EdgeInsets.all(6),
              child: SingleChildScrollView(
                child: SelectableText(
                  t.template,
                  style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: colors.onSurface),
                ),
              ),
            ),
          ],
        ],
      ),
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

/// Hält die [antwort] auf den Zustimmungsdialog fest. Ist „Ablage löschen“
/// gewählt, wird nach den Prüfungen und vor dem Speichern gelöscht: Scheitert
/// das, gilt die Zustimmung nicht, und das Plugin bleibt aus (E42, #439).
Future<void> _antwortFesthalten(
  BuildContext context,
  Plugins plugins,
  PluginEintrag eintrag,
  PluginAntwort antwort, {
  LaufendePlugins? laufende,
  PluginAblage? ablage,
  Protokoll? protokoll,
}) async {
  final kurzname = eintrag.beschreibung?.kurzname;
  Object? loeschFehler;
  Future<void> loeschen() async {
    try {
      await ablage!.allesLoeschen(kurzname!);
    } catch (x) {
      loeschFehler = x;
      rethrow;
    }
    protokoll?.eintrag(Art.info, 'Ablage des Plugins „$kurzname“ vor neuer Zustimmung gelöscht');
  }

  try {
    await plugins.entscheiden(
      eintrag,
      zugestimmt: antwort.zugestimmt,
      profile: antwort.profile,
      vorSpeichern: antwort.zugestimmt && antwort.ablageLoeschen && ablage != null && kurzname != null ? loeschen : null,
    );
  } on PluginFehler catch (f) {
    // Protokolliert hat Plugins.entscheiden bereits; hier noch den Zustand
    // „Problem“ setzen, damit die Lehrkraft den Grund im Dialog sieht.
    laufende?.zustandSetzen(eintrag, PluginZustandsmeldung(art: PluginZustandsart.problem, text: f.grund));
  } catch (_) {
    final x = loeschFehler;
    if (x == null) rethrow;
    protokoll?.eintrag(Art.fehler, 'Ablage des Plugins „$kurzname“ nicht vollständig gelöscht (${x.runtimeType})');
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Ablage nicht gelöscht'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Die Ablage ließ sich nicht löschen; das Plugin bleibt aus. Bitte erneut versuchen.'),
            if (x is SchluesselbundFehler) ...[const SizedBox(height: 12), Text(x.meldung)],
          ],
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ),
    );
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
    if (!context.mounted) return;
    await _antwortFesthalten(
      context,
      plugins,
      stand.eintrag,
      antwort,
      laufende: laufende,
      ablage: ablage,
      protokoll: protokoll,
    );
  }
}

/// Fragt nach und deinstalliert [e], samt der Frage nach seiner Ablage; aus den
/// Einstellungen und aus den Hinweisen beim Start. Liefert true, wenn das
/// Plugin fort ist.
Future<bool> pluginDeinstallieren(
  BuildContext context, {
  required Plugins plugins,
  required PluginEintrag e,
  PluginAblage? ablage,
  LaufendePlugins? laufende,
  Protokoll? protokoll,
}) async {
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
  if (antwort == null || !antwort.deinstallieren) return false;
  try {
    await laufende?.pluginBeenden(e);
    await plugins.deinstallieren(e);
  } catch (x) {
    protokoll?.eintrag(Art.fehler, 'Plugin im Ordner „${e.ordner}“ nicht deinstalliert (${x.runtimeType})');
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Plugin nicht deinstalliert'),
          content: Text('Der Plugin-Ordner „${e.ordner}“ ließ sich nicht entfernen (${x.runtimeType}).'),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
        ),
      );
    }
    return false;
  }
  if (ablage != null && kurzname != null) {
    if (antwort.datenLoeschen) {
      try {
        await ablage.allesLoeschen(kurzname);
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
      }
    } else if (reste?.hatWelche ?? false) {
      ablage.behaltenMerken(kurzname);
    }
  }
  return true;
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
                  _ScriptTemplatesSection(b.scriptTemplates),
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
  // Ein Plugin ohne Programm läuft nie und wartet auf keinen Start.
  if (e.ohneProgramm || laufende.laeuft(e)) return null;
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

/// Ob ein zugestimmtes Plugin erst mit dem nächsten Start von moocp läuft: Es
/// läuft nicht, startet nicht gerade neu und hat keinen Startfehler -- genau
/// dann steht auf der Karte „läuft ab dem nächsten Start“ (#539).
bool pluginWartetAufStart(LaufendePlugins laufende, PluginEintrag e) =>
    !e.ohneProgramm && !laufende.laeuft(e) && !laufende.startetNeu(e) && laufende.startfehler(e) == null;

/// Fragt, ob moocp jetzt neu starten soll, damit ein frisch zugestimmtes
/// Plugin läuft (#539). „Später“ und das Schließen ändern nichts.
Future<bool> pluginNeustartFragen(BuildContext context) async {
  final ja = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('moocp neu starten?'),
      content: const SizedBox(
        width: 460,
        child: Text('Das Plugin wird erst nach einem Neustart von moocp aktiv. Jetzt neu starten?'),
      ),
      actions: [
        TextButton(
          key: const Key('plugin-neustart-spaeter'),
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Später'),
        ),
        FilledButton(
          key: const Key('plugin-neustart-jetzt'),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Jetzt neu starten'),
        ),
      ],
    ),
  );
  return ja == true;
}

/// Die Kategorie „Plugins“ der Einstellungen: je gefundenem Plugin der Stand,
/// gemeldeter Zustand (E42), Profile (wenn es mehrere gibt, E32) und nach
/// einem Ausfall der Knopf „Neu starten“. Die Zustimmung ändern führt in
/// denselben Dialog wie beim Start; ein Profil ein- oder ausschalten braucht
/// keine neue Zustimmung und gilt für Aufrufe gleich, in der Werkzeugliste
/// eines KI-Werkzeugs ab seiner nächsten Sitzung.
class PluginsBereich extends StatefulWidget {
  const PluginsBereich({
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
    this.onChanged,
    this.onBusy,
    this.appNeustarten,
    this.skillsEinrichten,
    this.marketplace,
    this.einstellungen,
    this.updatefaehig = false,
    this.suche,
    super.key,
  });

  /// Der Marketplace (E46); ohne ihn zeigt die Ansicht nur Installiertes.
  final Marketplace? marketplace;

  /// Für die gemerkte Zielgruppe und die Suche nach Updates.
  final Einstellungen? einstellungen;

  /// Ob hier nach Updates von Plugins gesucht werden darf
  /// (plugin_update.dart, pluginUpdateMoeglich).
  final bool updatefaehig;

  /// Die Eingabe der Suche, damit sie beim Wechsel zwischen den Bereichen
  /// bleibt.
  final TextEditingController? suche;

  /// Öffnet „KI-Werkzeuge einrichten“: nach der Zustimmung zu einem Plugin
  /// ohne Programm (E46), dessen Skills sonst erst beim nächsten Start
  /// angeboten würden.
  final VoidCallback? skillsEinrichten;

  /// Startet moocp neu, damit ein Plugin läuft, das erst mit dem nächsten
  /// Start läuft (#539); fragt bei laufender Arbeit selbst nach. Ohne Angabe
  /// gibt es weder die Frage noch den Knopf.
  final Future<void> Function()? appNeustarten;

  final Plugins plugins;
  final List<Profil> profile;

  /// Called whenever the list changes (a decision, an installation, a plugin
  /// that failed), so the settings can update the count beside „Plugins“.
  final VoidCallback? onChanged;

  /// Ob gerade gesucht, geladen oder installiert wird; dann bleibt die Ansicht
  /// stehen, damit nichts unbemerkt verfällt oder doppelt beginnt.
  final ValueChanged<bool>? onBusy;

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
  State<PluginsBereich> createState() => _PluginsBereichState();
}

class _PluginsBereichState extends State<PluginsBereich> {
  Timer? _ablaufTimer;

  late final TextEditingController _suche = widget.suche ?? TextEditingController();

  /// Die Zeile rechts: `i:<Ordner>` (installiert) oder `m:<Kurzname>`
  /// (Marketplace).
  String? _gewaehlt;

  /// Schmales Fenster: ob die Einzelheiten statt der Liste gezeigt werden.
  bool _detailOffen = false;

  /// Ohne Einstellungen (nur dort wird sie gemerkt) gilt die Wahl für die
  /// Ansicht.
  String? _zielgruppeOhneEinstellungen;

  /// Gefundene Updates je Plugin-Ordner.
  final _updates = <String, PluginUpdatePruefung>{};
  bool _sucht = false;

  /// Zeilen, für die gerade geladen und installiert wird.
  final _laeuft = <String>{};

  /// Was zuletzt geschah: Ergebnis der Suche oder eines Updates.
  String? _meldung;

  /// Was [PluginsBereich.onBusy] zuletzt erfahren hat.
  bool _beschaeftigt = false;

  String? get _zielgruppe => widget.einstellungen?.marketplaceZielgruppe ?? _zielgruppeOhneEinstellungen;

  Profil? get _gewaehltesProfil =>
      widget.aktuellesProfil ?? (widget.profile.isNotEmpty ? widget.profile.first : null);

  /// Die gefundenen Updates, ohne die, die seither zurückgerufen sind.
  Map<String, PluginUpdatePruefung> get _funde => {
    for (final MapEntry(:key, :value) in _updates.entries)
      if (value.neu case final neu? when !_zurueckgerufen(value.eintrag, neu.version)) key: value,
  };

  bool _zurueckgerufen(PluginEintrag e, String version) {
    final kurzname = e.beschreibung?.kurzname;
    return kurzname != null && widget.plugins.vermerke?.rueckruf(kurzname, version) != null;
  }

  /// Every change of the list rebuilds through here, so this is where the
  /// settings learn of it.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    final beschaeftigt = _sucht || _laeuft.isNotEmpty;
    if (beschaeftigt != _beschaeftigt) {
      _beschaeftigt = beschaeftigt;
      widget.onBusy?.call(beschaeftigt);
    }
    widget.onChanged?.call();
  }

  @override
  void initState() {
    super.initState();
    widget.laufende?.aenderungen.addListener(_aktualisieren);
    widget.marketplace?.addListener(_marketplaceGeaendert);
    _ablaufPlanen();
    // Die Liste ist beim Öffnen aktuell (E46).
    if (widget.marketplace case final m?) unawaited(m.laden());
  }

  void _marketplaceGeaendert() {
    if (mounted) super.setState(() {});
  }

  @override
  void didUpdateWidget(covariant PluginsBereich oldWidget) {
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
    widget.marketplace?.removeListener(_marketplaceGeaendert);
    if (widget.suche == null) _suche.dispose();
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

  /// Fragt die Zustimmung. Mit [folgen] schließen sich die Skills oder der
  /// Neustart gleich an; ein Sammellauf erledigt das am Ende selbst
  /// ([_nachZustimmungen]) und bekommt dafür zurück, ob Skills einzurichten
  /// sind.
  Future<bool> _entscheiden(PluginStand stand, {bool folgen = true}) async {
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
    if (antwort == null || !mounted) return false;
    await _antwortFesthalten(
      context,
      widget.plugins,
      stand.eintrag,
      antwort,
      laufende: widget.laufende,
      ablage: widget.ablage,
      protokoll: widget.protokoll,
    );
    if (mounted) setState(() {});
    if (!mounted) return false;
    final profile = widget.plugins.stand(stand.eintrag).profile;
    // Dieselbe Zustimmung noch einmal bestätigt: an den Skills ändert sich nichts.
    final unveraendert = stand.zustand == PluginZustand.zugestimmt &&
        profile.length == stand.profile.length &&
        profile.containsAll(stand.profile);
    if (stand.eintrag.ohneProgramm && profile.isNotEmpty && !unveraendert) {
      if (folgen) widget.skillsEinrichten?.call();
      return true;
    }
    if (folgen) await _neustartAnbieten(stand.eintrag);
    return false;
  }

  /// Nach einer Zustimmung: Läuft das Plugin erst nach einem Neustart, fragt
  /// moocp, ob jetzt neu gestartet werden soll (#539).
  Future<void> _neustartAnbieten(PluginEintrag e) async {
    final neustart = widget.appNeustarten;
    final laufende = widget.laufende;
    if (neustart == null || laufende == null || !mounted) return;
    if (widget.plugins.stand(e).zustand != PluginZustand.zugestimmt) return;
    if (!pluginWartetAufStart(laufende, e)) return;
    if (await pluginNeustartFragen(context)) await neustart();
  }

  Future<void> _ausDateiInstallieren() async {
    final zielOrdner = widget.pluginsOrdner;
    if (zielOrdner == null) return;
    final datei = widget.dateiWaehlen != null
        ? await widget.dateiWaehlen!()
        : await showDialog<File>(
            context: context,
            builder: (_) => const FilePickerDialog(
              title: 'Plugin aus Datei installieren',
              hint:
                  'Wählen Sie das Plugin-Archiv (.moocp). Die zugehörige Datei mit der Endung .moocp.sha256 '
                  'muss daneben liegen.',
              fieldLabel: 'Archivdatei (.moocp)',
              extensions: ['.moocp'],
              confirmLabel: 'Installieren',
              // Any existing file was accepted here before, and the archive
              // check that follows says what is wrong with it.
              enforceExtensions: false,
            ),
          );
    if (datei == null || !mounted || !_laeuft.add('datei')) return;
    setState(() {});
    try {
      await _archivInstallieren(datei, PluginInstallationsherkunft.datei, woher: 'aus Datei');
    } finally {
      _laeuft.remove('datei');
      if (mounted) setState(() {});
    }
  }

  Future<void> _installationsFehler(String grund, {String titel = 'Plugin nicht installiert'}) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(titel),
        content: SizedBox(width: 460, child: Text(grund)),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Schließen'))],
      ),
    );
  }

  /// Installiert das Archiv und führt in die Zustimmung (E35). [woher] steht im
  /// Protokoll.
  Future<void> _archivInstallieren(File datei, PluginInstallationsherkunft herkunft, {required String woher}) async {
    final zielOrdner = widget.pluginsOrdner;
    if (zielOrdner == null) return;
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
      widget.protokoll?.eintrag(Art.fehler, 'Plugin $woher nicht installiert: ${f.grund}');
      await _installationsFehler(f.grund);
      return;
    } catch (x) {
      widget.protokoll?.eintrag(Art.fehler, 'Plugin $woher nicht installiert (${x.runtimeType})');
      await _installationsFehler('Das Plugin-Archiv ließ sich nicht installieren (${x.runtimeType}).');
      return;
    }

    // Ein früher gefundenes Update gilt dem ersetzten Stand.
    _updates.remove(ergebnis.ordner);
    await widget.plugins.herkunftSetzen(ergebnis.ordner, herkunft);
    final eintrag = await widget.plugins.neuLaden(zielOrdner, ordner: ergebnis.ordner);
    widget.protokoll?.eintrag(
      Art.info,
      'Plugin „${ergebnis.beschreibung.name}“ $woher installiert (Ordner „${ergebnis.ordner}“)',
    );
    if (!mounted) return;
    setState(() {
      _gewaehlt = 'i:${ergebnis.ordner}';
    });
    // Weder eine gewählte Datei noch ein Release ist ein geprüftes Update (die
    // .sha256 daneben kann jeder erzeugen), also immer die Zustimmung.
    if (eintrag == null) return;
    // Zurückgerufenes wird nicht zur Zustimmung vorgelegt: Es startet nicht.
    if (widget.plugins.rueckrufGrund(eintrag) case final grund?) {
      await _installationsFehler(
        'Diese Version wurde zurückgerufen und startet nicht: $grund',
        titel: 'Plugin zurückgerufen',
      );
    } else if (eintrag.ladbar) {
      await _entscheiden(widget.plugins.stand(eintrag));
    }
  }

  Future<void> _ausMarketplaceInstallieren(MarketplaceAngebot a) async {
    final markt = widget.marketplace;
    final zeile = 'm:${a.eintrag.kurzname}';
    if (markt == null || !_laeuft.add(zeile)) return;
    setState(() => _meldung = null);
    File? datei;
    try {
      datei = await markt.herunterladen(a);
      if (mounted) {
        await _archivInstallieren(datei, PluginInstallationsherkunft.katalog, woher: 'aus dem Marketplace');
      } else {
        widget.protokoll?.eintrag(Art.info, 'Plugin aus dem Marketplace nicht installiert: Ansicht geschlossen');
      }
    } on UpdateFehler catch (e) {
      widget.protokoll?.eintrag(Art.fehler, 'Plugin aus dem Marketplace nicht installiert: ${e.meldung}');
      await _installationsFehler(e.meldung);
    } finally {
      try {
        datei?.parent.deleteSync(recursive: true);
      } catch (_) {
        // Der nächste Start räumt auf (resteWegraeumen).
      }
      _laeuft.remove(zeile);
      if (mounted) setState(() {});
    }
  }

  /// Warum „Nach Updates suchen“ hier nicht geht; null, wenn es geht.
  String? get _suchenSperrgrund => widget.einstellungen == null || !widget.updatefaehig
      ? 'Diese Version sucht keine Updates von Plugins.'
      : null;

  /// Sucht für alle Plugins, mit [nur] für dieses eine. Was auf „automatisch“
  /// steht, wird gleich installiert, nach einem Rückruf aber nie.
  Future<void> _updatesSuchen({PluginEintrag? nur}) async {
    final einstellungen = widget.einstellungen;
    if (einstellungen == null || _sucht) return;
    setState(() {
      _sucht = true;
      _meldung = null;
    });
    final protokoll = widget.protokoll ?? Protokoll();
    // Zuerst die Liste: Zurückgerufenes wird weder angeboten noch installiert.
    await widget.marketplace?.laden();
    if (!mounted) return;
    final fehler = <String>[];
    var geprueft = 0;
    // Zurückgerufene, für die es keine andere Version gibt.
    final ohneErsatz = <String>[];
    for (final e in nur == null ? [...widget.plugins.eintraege] : [nur]) {
      final p = await pluginUpdatePruefen(
        widget.plugins,
        e,
        einstellungen,
        protokoll,
        updatefaehig: widget.updatefaehig,
        jetzt: (widget.jetzt ?? DateTime.now)(),
        erzeugen: (b, protokoll) => pluginUpdate(b, protokoll, system: widget.archivSystem, arch: widget.archivArch),
        manuell: true,
      );
      if (p == null) continue;
      geprueft++;
      _updates.remove(e.ordner);
      if (p.neu != null) _updates[e.ordner] = p;
      if (p.fehler != null) {
        fehler.add('„${e.anzeigename}“: ${p.fehler}');
      } else if (widget.plugins.rueckrufGrund(e) != null && !_funde.containsKey(e.ordner)) {
        ohneErsatz.add('„${e.anzeigename}“: Keine nicht zurückgerufene Version gefunden.');
      }
      if (!mounted) return;
    }
    final automatisch = [
      for (final MapEntry(key: ordner, value: p) in _funde.entries)
        if (widget.plugins.updateStufe(p.eintrag) == PluginUpdateStufe.automatisch &&
            widget.plugins.rueckrufGrund(p.eintrag) == null &&
            (nur == null || nur.ordner == ordner))
          ordner,
    ];
    final meldung = [
      if (_funde.isNotEmpty) _funde.length == 1 ? 'Ein Update gefunden.' : '${_funde.length} Updates gefunden.'
      else if (geprueft == 0) 'Kein Plugin, für das sich suchen lässt (Zustimmung und Update-Quelle nötig).'
      else if (fehler.isEmpty && ohneErsatz.isEmpty) 'Alle Plugins sind aktuell.',
      ...ohneErsatz,
      ...fehler,
    ].join(' ');
    setState(() {
      _sucht = false;
      _meldung = meldung;
    });
    if (automatisch.isNotEmpty) await _updatesEinspielen(automatisch, automatisch: true, vorab: meldung);
  }

  /// Lädt und installiert die gefundenen Updates von [ordner] nacheinander.
  /// Erst danach wird gefragt: die Zustimmung, wo sich Rechte ändern (E42),
  /// und höchstens ein Neustart. Was geschah, steht gesammelt in [_meldung].
  Future<void> _updatesEinspielen(List<String> ordner, {bool automatisch = false, String? vorab}) async {
    final zielOrdner = widget.pluginsOrdner;
    if (zielOrdner == null || _laeuft.isNotEmpty || _sucht) return;
    final zeilen = {for (final o in ordner) 'i:$o'};
    _laeuft.addAll(zeilen);
    setState(() => _meldung = vorab);
    final meldungen = <String>[?vorab];
    final eingespielt = <PluginEintrag>[];
    final fragen = <String>[];
    try {
      for (final o in ordner) {
        final pruefung = _funde[o];
        final neu = pruefung?.neu;
        if (pruefung == null || neu == null) continue;
        final e = pruefung.eintrag;
        final protokoll = widget.protokoll ?? Protokoll();
        try {
          final PluginGepruefteInstallation? installiert;
          if (automatisch) {
            installiert = await pluginAutomatischEinspielen(
              widget.plugins,
              pruefung,
              protokoll,
              system: widget.archivSystem,
              arch: widget.archivArch,
              vorEinsetzen: () async => widget.laufende?.pluginBeenden(e),
            );
            if (installiert == null) {
              meldungen.add(
                '„${e.anzeigename}“: Version ${neu.version} ändert die Rechte; bitte selbst aktualisieren.',
              );
              continue;
            }
            // Die Meldung nennt, dass es ohne Klick geschah.
          } else {
            final datei = await pruefung.update.herunterladen(neu, (_, _) {});
            String? vorher;
            try {
              vorher = (await pluginPruefsummeUndVerknuepfungen(Directory(e.pfad))).summe;
            } catch (_) {
              // Ohne Prüfsumme des Stands davor fragt die Zustimmung neu.
            }
            final ergebnis = await pluginArchivUpdateAusfuehren(
              datei,
              e,
              neu.version,
              protokoll,
              pluginsOrdner: zielOrdner,
              system: widget.archivSystem,
              arch: widget.archivArch,
              vorEinsetzen: () async => widget.laufende?.pluginBeenden(e),
            );
            installiert = PluginGepruefteInstallation(vorher: vorher, nachher: ergebnis.pruefsumme);
          }
          _updates.remove(o);
          await widget.plugins.neuLaden(zielOrdner);
          final hinweise = await pluginUpdatesUebernehmen(widget.plugins, {
            o: installiert,
          });
          meldungen.addAll(hinweise.map((h) => h.text));
          final eintrag = widget.plugins.eintraege.where((x) => x.ordner == o).firstOrNull;
          if (eintrag == null) continue;
          if (hinweise.isNotEmpty) {
            eingespielt.add(eintrag);
          } else if (eintrag.ladbar) {
            fragen.add(o);
          }
        } on UpdateFehler catch (f) {
          protokoll.eintrag(
            Art.fehler,
            '${pluginUpdateName(e.beschreibung!)}: Installation fehlgeschlagen (${f.meldung})',
          );
          meldungen.add('Update von „${e.anzeigename}“ nicht möglich: ${f.meldung}');
        } catch (x) {
          protokoll.eintrag(Art.fehler, '${pluginUpdateName(e.beschreibung!)}: Installation fehlgeschlagen (${x.runtimeType})');
          meldungen.add('Update von „${e.anzeigename}“ nicht möglich (${x.runtimeType}).');
        }
        if (mounted) setState(() {});
      }
      if (!mounted) return;
      setState(() => _meldung = meldungen.isEmpty ? null : meldungen.join('\n'));
      var skills = false;
      for (final o in fragen) {
        final eintrag = widget.plugins.eintraege.where((x) => x.ordner == o).firstOrNull;
        if (eintrag == null || !mounted) continue;
        skills = await _entscheiden(widget.plugins.stand(eintrag), folgen: false) || skills;
        eingespielt.add(eintrag);
      }
      await _nachZustimmungen(eingespielt, skills: skills);
    } finally {
      _laeuft.removeAll(zeilen);
      if (mounted) setState(() {});
    }
  }

  /// Ein Neustart für alle, die auf ihn warten, dann die Skills.
  Future<void> _nachZustimmungen(List<PluginEintrag> eintraege, {required bool skills}) async {
    final laufende = widget.laufende;
    if (laufende != null && mounted) {
      final wartend = eintraege
          .where((e) => widget.plugins.stand(e).zustand == PluginZustand.zugestimmt && pluginWartetAufStart(laufende, e))
          .firstOrNull;
      if (wartend != null) await _neustartAnbieten(wartend);
    }
    if (skills && mounted) widget.skillsEinrichten?.call();
  }

  Future<void> _zielgruppeWaehlen(String? z) async {
    final e = widget.einstellungen;
    if (e == null) {
      setState(() => _zielgruppeOhneEinstellungen = z);
      return;
    }
    setState(() => e.marketplaceZielgruppe = z);
    try {
      await e.speichern();
    } catch (x) {
      widget.protokoll?.eintrag(Art.fehler, 'Einstellungen nicht gespeichert (${x.runtimeType})');
    }
  }

  Future<void> _schalten(PluginStand stand, Profil profil, bool an) async {
    await widget.plugins.profilSchalten(stand.eintrag, profil.kennung, an);
    if (mounted) setState(() {});
  }

  Future<void> _stufeSetzen(PluginEintrag e, PluginUpdateStufe stufe) async {
    await widget.plugins.updateStufeSetzen(e, stufe);
    if (mounted) setState(() {});
  }

  Future<void> _deinstallieren(PluginEintrag e) async {
    final weg = await pluginDeinstallieren(
      context,
      plugins: widget.plugins,
      e: e,
      ablage: widget.ablage,
      laufende: widget.laufende,
      protokoll: widget.protokoll,
    );
    if (weg) _updates.remove(e.ordner);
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

  Future<void> _aktionKlicken(PluginEintrag e, PluginAktion aktion, Profil profil) async =>
      widget.laufende?.aktionStarten(e, aktion.kennung, profil: profil);

  Widget _aktionenLeiste(PluginStand s, ThemeData theme) {
    final e = s.eintrag;
    final aktionen = e.beschreibung?.aktionen ?? const <PluginAktion>[];
    if (aktionen.isEmpty) return const SizedBox.shrink();
    final profil = _gewaehltesProfil;
    final sperrgrund = _aktionsSperrgrund(s, widget.laufende, profil);
    final fenster = aktionen.where((a) => a.istFenster).firstOrNull;
    final weitere = [for (final a in aktionen) if (!a.istFenster) a];
    final meldung = widget.laufende?.aktionsMeldung(e);
    final klein = theme.textTheme.bodySmall;

    Widget knopf(PluginAktion a, {required bool haupt}) {
      final laeuftGerade = widget.laufende?.aktionLaeuft(e, a.kennung) ?? false;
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

  /// Rückruf und „eingestellt“ mit Grund und dem, was sich tun lässt.
  List<Widget> _vermerkHinweise(PluginStand s, ThemeData theme) {
    final e = s.eintrag;
    final rueckruf = widget.plugins.rueckrufGrund(e);
    final eingestellt = widget.plugins.eingestelltGrund(e);
    final neu = _funde[e.ordner]?.neu?.version;
    final kannSuchen = widget.einstellungen != null &&
        widget.updatefaehig &&
        widget.plugins.zugestimmtFuerStand(e) &&
        widget.plugins.updateQuellen(e).isNotEmpty;
    return [
      if (rueckruf != null) ...[
        Text(
          'Zurückgerufen: $rueckruf\nDiese Version startet nicht.',
          key: const Key('plugin-rueckruf'),
          style: TextStyle(color: theme.colorScheme.error),
        ),
        if (neu != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: FilledButton(
              key: const Key('plugin-rueckruf-aktualisieren'),
              onPressed: _laeuft.isEmpty && !_sucht && widget.pluginsOrdner != null
                  ? () => unawaited(_updatesEinspielen([e.ordner]))
                  : null,
              child: Text('Auf Version $neu aktualisieren'),
            ),
          )
        else if (kannSuchen)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OutlinedButton(
              key: const Key('plugin-rueckruf-suchen'),
              onPressed: _sucht || _laeuft.isNotEmpty ? null : () => unawaited(_updatesSuchen(nur: e)),
              child: const Text('Nach neuer Version suchen'),
            ),
          ),
        const SizedBox(height: 8),
      ],
      if (eingestellt != null) ...[
        Text(
          'Dieses Plugin ist eingestellt: $eingestellt\n'
          '${rueckruf == null ? 'Es läuft weiter. ' : ''}Möchten Sie es deinstallieren?',
          key: const Key('plugin-eingestellt'),
        ),
        const SizedBox(height: 8),
      ],
    ];
  }

  Widget _installiertDetails(PluginStand s, MarketplaceAngebot? angebot) {
    final theme = Theme.of(context);
    final klein = theme.textTheme.bodySmall;
    final mehrere = widget.profile.length > 1;
    final e = s.eintrag;
    final laufende = widget.laufende;
    final meldung = laufende?.zustand(e);
    final (zustand, farbe) = switch (s.zustand) {
      PluginZustand.zugestimmt => ('Zugestimmt', null),
      PluginZustand.abgelehnt => ('Abgelehnt', null),
      PluginZustand.offen => ('Noch nicht entschieden', theme.colorScheme.error),
      PluginZustand.nichtGeladen => ('Wird nicht geladen', theme.colorScheme.error),
      PluginZustand.zurueckgerufen => ('Zurückgerufen', theme.colorScheme.error),
    };
    final quellen = widget.plugins.updateQuellen(e);
    final repository = angebot?.eintrag.repository ?? quellen.firstOrNull;
    final update = s.zustand == PluginZustand.zurueckgerufen ? null : _funde[e.ordner]?.neu;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(header: true, child: Text(e.anzeigename, style: theme.textTheme.titleLarge)),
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
          if (e.ohneProgramm) Text('Ohne Programm: nur Skills.', style: klein),
          if (update != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton.icon(
                key: Key('plugin-update-jetzt-${e.ordner}'),
                icon: const Icon(Icons.upgrade, size: 18),
                label: Text('Auf Version ${update.version} aktualisieren'),
                onPressed: _laeuft.contains('i:${e.ordner}') || widget.pluginsOrdner == null
                    ? null
                    : () => unawaited(_updatesEinspielen([e.ordner])),
              ),
            ),
          ?_readmeKnopf(repository),
          if (e.beschreibung case final b?) ..._angaben(b, angebot),
          const SizedBox(height: 12),
          ..._vermerkHinweise(s, theme),
          if (meldung != null) _zustandsAnzeige(e, meldung, theme),
          if (s.zustand != PluginZustand.zurueckgerufen && (e.beschreibung?.aktionen.isNotEmpty ?? false))
            _aktionenLeiste(s, theme),
          if (s.zustand == PluginZustand.zugestimmt && laufende != null)
            if (pluginLaufHinweis(laufende, e) case final h?)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(h.text, style: h.fehler ? TextStyle(color: theme.colorScheme.error) : klein),
                    if (widget.appNeustarten != null && pluginWartetAufStart(laufende, e))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: OutlinedButton.icon(
                          key: Key('plugin-app-neustarten-${e.ordner}'),
                          icon: const Icon(Icons.restart_alt, size: 18),
                          label: const Text('moocp neu starten'),
                          onPressed: () => widget.appNeustarten!(),
                        ),
                      ),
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
            PluginZustand.zurueckgerufen => const SizedBox.shrink(),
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
          if (quellen.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('Updates: '),
                DropdownButton<PluginUpdateStufe>(
                  key: Key('plugin-update-stufe-${e.ordner}'),
                  value: widget.plugins.updateStufe(e),
                  items: [
                    for (final stufe in PluginUpdateStufe.values)
                      DropdownMenuItem(value: stufe, child: Text(stufe.text)),
                  ],
                  onChanged: (stufe) {
                    if (stufe != null) unawaited(_stufeSetzen(e, stufe));
                  },
                ),
              ],
            ),
            Text(
              'Gesucht wird nur, solange Sie dem Plugin zugestimmt haben, und von selbst nur, wenn moocp täglich '
              'nach Updates sucht (Einstellungen, „Updates“). „automatisch“ installiert ohne Rückfrage; ändern '
              'sich die Rechte, fragt moocp. Gefragt wird bei GitHub: ${quellen.join(', ')}.',
              style: klein,
            ),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (e.ladbar && s.zustand != PluginZustand.zurueckgerufen)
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

  /// „README öffnen“ für das Repository; nur eine Herkunft aus der Liste oder
  /// der Beschreibungsdatei, als feste Adresse bei GitHub.
  Widget? _readmeKnopf(String? repository) {
    final oeffnen = widget.imBrowserOeffnen;
    if (repository == null || oeffnen == null || !herkunftGueltig(repository)) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: OutlinedButton.icon(
        key: const Key('plugin-readme'),
        icon: const Icon(Icons.open_in_new, size: 18),
        label: const Text('README öffnen'),
        onPressed: () => unawaited(oeffnen(readmeAdresse(repository))),
      ),
    );
  }

  /// Was bei jedem Plugin gleich steht: Kurzbeschreibung, Bild, Enthaltenes,
  /// Rechte.
  List<Widget> _angaben(PluginBeschreibung b, MarketplaceAngebot? angebot) {
    final theme = Theme.of(context);
    final markt = widget.marketplace;
    final text = b.kurzbeschreibung ?? angebot?.beschreibung.kurzbeschreibung;
    final skills = [...b.skills, ...b.wahlSkills.keys];
    return [
      if (text != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(text)),
      if (angebot != null && markt != null && angebot.beschreibung.bild != null)
        PluginBild(markt.bild(angebot), name: angebot.beschreibung.name),
      const SizedBox(height: 16),
      Text('Das gehört dazu', style: theme.textTheme.titleSmall),
      const SizedBox(height: 4),
      PluginMerkmale(programm: b.programm != null, skills: skills.isNotEmpty, fenster: b.aktionen.any((a) => a.istFenster)),
      const SizedBox(height: 16),
      Text('Rechte', style: theme.textTheme.titleSmall),
      const SizedBox(height: 4),
      Text(b.werkzeuge ? 'Werkzeuge für die KI: ja.' : 'Werkzeuge für die KI: keine.'),
      if (skills.isNotEmpty) Text('Anleitungen (Skills) für Ihre KI-Werkzeuge: ${skills.join(', ')}.'),
      const SizedBox(height: 8),
      _ZusatzadressenAbschnitt(b.zusatzadressen),
      _ScriptTemplatesSection(b.scriptTemplates),
      if (b.aktionen.isNotEmpty) _AktionenAbschnitt(b.aktionen),
      const SizedBox(height: 8),
      Text('Für jedes Plugin steht sein Autor ein.', style: theme.textTheme.bodySmall),
    ];
  }

  Widget _marktDetails(MarketplaceAngebot a) {
    final theme = Theme.of(context);
    final klein = theme.textTheme.bodySmall;
    final b = a.beschreibung;
    final grund = a.nichtInstallierbar;
    final zeile = 'm:${a.eintrag.kurzname}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text(b.name, style: theme.textTheme.titleLarge)),
        Text('Version ${b.version}', style: klein),
        Text('Herkunft: Marketplace', style: klein),
        Text('Herkunft laut Plugin: ${b.herkunft}', style: klein),
        if (a.eintrag.zielgruppen.isNotEmpty)
          Text('Zielgruppe: ${zielgruppen.where(a.eintrag.zielgruppen.contains).join(', ')}', style: klein),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const Key('plugin-installieren'),
              icon: const Icon(Icons.download, size: 18),
              label: Text(_laeuft.contains(zeile) ? 'Wird geladen …' : 'Installieren'),
              onPressed: grund != null || widget.pluginsOrdner == null || _laeuft.contains(zeile)
                  ? null
                  : () => unawaited(_ausMarketplaceInstallieren(a)),
            ),
          ],
        ),
        if (grund != null) Text(grund, style: TextStyle(color: theme.colorScheme.error)),
        ?_readmeKnopf(a.eintrag.repository),
        ..._angaben(b, a),
      ],
    );
  }

  String _installiertUnterzeile(PluginStand s, {required bool problem, String? update}) {
    if (s.zustand == PluginZustand.offen) return 'Noch nicht entschieden';
    if (s.zustand == PluginZustand.zurueckgerufen) return 'Zurückgerufen';
    if (s.zustand == PluginZustand.nichtGeladen) return 'Wird nicht geladen';
    if (problem) return 'Problem';
    if (widget.plugins.eingestelltGrund(s.eintrag) != null) return 'Eingestellt';
    if (update != null) return 'Update $update verfügbar';
    final version = s.eintrag.beschreibung?.version;
    return [
      if (version != null) 'Version $version',
      if (s.zustand == PluginZustand.abgelehnt) 'abgelehnt',
    ].join(' · ');
  }

  /// Ob ein zugestimmtes Plugin nicht läuft, obwohl es sollte, oder selbst ein
  /// Problem meldet.
  bool _hatProblem(PluginStand s) {
    final laufende = widget.laufende;
    if (laufende == null || s.zustand != PluginZustand.zugestimmt) return false;
    if (pluginLaufHinweis(laufende, s.eintrag)?.fehler ?? false) return true;
    return laufende.zustand(s.eintrag)?.art == PluginZustandsart.problem;
  }

  List<Widget> _hinweise(TextStyle? klein, {required bool nichtsGefiltert, required bool angebotLeer}) {
    final markt = widget.marketplace;
    final filter = _suche.text.trim().isNotEmpty || _zielgruppe != null;
    Widget zurueck() => TextButton(
          key: const Key('plugins-filter-zuruecksetzen'),
          onPressed: () {
            _suche.clear();
            unawaited(_zielgruppeWaehlen(null));
          },
          child: const Text('Filter zurücksetzen'),
        );
    Widget meldung(String text, {bool erneut = false}) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(liveRegion: true, child: Text(text, style: klein)),
            if (erneut)
              TextButton(
                key: const Key('plugins-erneut'),
                onPressed: () => unawaited(markt!.laden()),
                child: const Text('Erneut versuchen'),
              ),
          ],
        );
    return [
      if (widget.plugins.staende.isEmpty) meldung('Es sind noch keine Plugins installiert.'),
      if (markt != null)
        ...switch (markt.stand) {
          MarketplaceStand.laedt => [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [meldung('Marketplace wird geladen …'), const LinearProgressIndicator()],
              ),
            ],
          MarketplaceStand.keineVerbindung => [
              meldung(
                'Keine Verbindung zum Marketplace. Deshalb fehlt das Angebot; Ihre installierten Plugins '
                'funktionieren weiter.',
                erneut: true,
              ),
            ],
          MarketplaceStand.unlesbar => [
              meldung(
                'Die Liste des Marketplace lässt sich nicht lesen. Deshalb fehlt das Angebot; Ihre '
                'installierten Plugins funktionieren weiter. Vielleicht hilft ein Update von moocp.',
                erneut: true,
              ),
            ],
          MarketplaceStand.geladen => [
              if (markt.angebote.isEmpty && markt.nichtLesbar == 0) meldung('Im Marketplace gibt es noch keine Plugins.'),
              if (markt.nichtLesbar > 0)
                meldung(
                  'Für ${markt.nichtLesbar == 1 ? 'ein Plugin' : '${markt.nichtLesbar} Plugins'} ließen sich die '
                  'Angaben nicht lesen.',
                  erneut: true,
                ),
            ],
        },
      if (filter && nichtsGefiltert && !angebotLeer)
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [meldung('Nichts gefunden.'), zurueck()]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final klein = theme.textTheme.bodySmall;
    final markt = widget.marketplace;
    final staende = widget.plugins.staende;
    final liste = markt?.liste;
    final angebote = {for (final a in markt?.angebote ?? const <MarketplaceAngebot>[]) a.eintrag.kurzname: a};
    final installiert = {
      for (final s in staende) ...[s.eintrag.ordner, ?s.eintrag.beschreibung?.kurzname],
    };

    final aufmerksamkeit = <PluginZeile>[];
    final vorhanden = <PluginZeile>[];
    for (final s in staende) {
      final e = s.eintrag;
      final kurzname = e.beschreibung?.kurzname;
      final eintrag = kurzname == null ? null : liste?.eintrag(kurzname);
      final text = angebote[kurzname]?.beschreibung.kurzbeschreibung ?? e.beschreibung?.kurzbeschreibung;
      if (!suchePasst(_suche.text, [e.anzeigename, kurzname, text])) continue;
      final update = _funde[e.ordner]?.neu?.version;
      final problem = _hatProblem(s);
      final auffaellig = problem ||
          s.zustand == PluginZustand.offen ||
          s.zustand == PluginZustand.nichtGeladen ||
          s.zustand == PluginZustand.zurueckgerufen ||
          widget.plugins.eingestelltGrund(e) != null;
      // Was Aufmerksamkeit braucht, verbirgt die Zielgruppe nicht.
      if (!auffaellig && update == null && !zielgruppePasst(eintrag?.zielgruppen ?? const {}, _zielgruppe)) continue;
      (auffaellig || update != null ? aufmerksamkeit : vorhanden).add(
        PluginZeile(
          id: 'i:${e.ordner}',
          name: e.anzeigename,
          unterzeile: _installiertUnterzeile(s, problem: problem, update: update),
          auffaellig: auffaellig,
          update: update,
          onUpdate: widget.pluginsOrdner == null ? null : () => unawaited(_updatesEinspielen([e.ordner])),
          laeuft: _laeuft.contains('i:${e.ordner}'),
        ),
      );
    }
    final angeboten = <PluginZeile>[];
    var nichtInstalliert = 0;
    for (final a in angebote.values) {
      // Zurückgerufenes sieht nur, wer es installiert hat (E46).
      if (installiert.contains(a.eintrag.kurzname) || a.eintrag.rueckrufFuer(a.version) != null) continue;
      nichtInstalliert++;
      final b = a.beschreibung;
      if (!suchePasst(_suche.text, [b.name, b.kurzname, b.kurzbeschreibung])) continue;
      if (!zielgruppePasst(a.eintrag.zielgruppen, _zielgruppe)) continue;
      angeboten.add(
        PluginZeile(
          id: 'm:${a.eintrag.kurzname}',
          name: b.name,
          unterzeile: b.kurzbeschreibung ?? 'Version ${b.version}',
          laeuft: _laeuft.contains('m:${a.eintrag.kurzname}'),
        ),
      );
    }

    final gezeigt = [...aufmerksamkeit, ...vorhanden, ...angeboten];
    final gewaehlt = gezeigt.any((z) => z.id == _gewaehlt) ? _gewaehlt : gezeigt.firstOrNull?.id;

    Widget? details;
    if (gewaehlt != null) {
      final name = gewaehlt.substring(2);
      if (gewaehlt.startsWith('i:')) {
        final s = staende.firstWhere((s) => s.eintrag.ordner == name);
        details = _installiertDetails(s, angebote[s.eintrag.beschreibung?.kurzname]);
      } else {
        details = _marktDetails(angebote[name]!);
      }
    }
    final rechts = SingleChildScrollView(
      // Jedes Plugin beginnt oben.
      key: ValueKey('plugin-details-$gewaehlt'),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 24),
      child: KeyedSubtree(
        key: const Key('plugin-details'),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: details ?? const SizedBox.shrink(),
          ),
        ),
      ),
    );
    final links = PluginsListe(
      gruppen: [
        ('Braucht Aufmerksamkeit', aufmerksamkeit),
        ('Installiert', vorhanden),
        ('Im Marketplace', angeboten),
      ],
      gewaehlt: gewaehlt,
      onWaehlen: (id) => setState(() {
        _gewaehlt = id;
        _detailOffen = true;
      }),
      hinweise: _hinweise(klein, nichtsGefiltert: gezeigt.isEmpty, angebotLeer: staende.isEmpty && nichtInstalliert == 0),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PluginsKopf(
          suche: _suche,
          onSuche: (_) => setState(() {}),
          zielgruppe: _zielgruppe,
          onZielgruppe: (z) => unawaited(_zielgruppeWaehlen(z)),
          updates: _funde.length,
          onAlleAktualisieren: _laeuft.isEmpty && widget.pluginsOrdner != null
              ? () => unawaited(_updatesEinspielen([..._funde.keys]))
              : null,
          sucht: _sucht,
          onSuchen: () => unawaited(_updatesSuchen()),
          suchenSperrgrund: _suchenSperrgrund,
          onAusDatei: widget.pluginsOrdner == null ? null : () => unawaited(_ausDateiInstallieren()),
        ),
        if (_meldung case final m?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(liveRegion: true, child: Text(m, key: const Key('plugins-meldung'), style: klein)),
          ),
        const SizedBox(height: 8),
        const Divider(height: 1),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= pluginsZweiSpalten) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: 280, child: links),
                    const VerticalDivider(width: 1),
                    Expanded(child: rechts),
                  ],
                );
              }
              if (!_detailOffen || details == null) return links;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextButton.icon(
                    key: const Key('plugins-zur-liste'),
                    onPressed: () => setState(() => _detailOffen = false),
                    icon: const Icon(Icons.arrow_back, size: 18),
                    label: const Text('Zur Liste'),
                  ),
                  Expanded(child: rechts),
                ],
              );
            },
          ),
        ),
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
