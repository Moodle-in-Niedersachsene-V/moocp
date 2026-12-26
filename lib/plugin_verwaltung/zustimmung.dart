import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../nur_maus.dart';
import '../plattform/linux_schluesselbund.dart' show SchluesselbundFehler;
import '../moodle/script_template.dart';
import '../plugin/ablage.dart';
import '../plugin/beschreibung.dart';
import '../plugin/entscheidung.dart';
import '../plugin/laufende_plugins.dart';
import '../plugin/plugins.dart';
import '../plugin/zustand.dart';
import '../profil.dart';
import '../protokoll.dart';
import 'problem_dialoge.dart';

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
                  ZusatzadressenAbschnitt(b.zusatzadressen),
                  ScriptTemplatesSection(b.scriptTemplates),
                  if (b.aktionen.isNotEmpty) AktionenAbschnitt(b.aktionen),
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

class ZusatzadressenAbschnitt extends StatelessWidget {
  const ZusatzadressenAbschnitt(this.adressen, {super.key});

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
class ScriptTemplatesSection extends StatelessWidget {
  const ScriptTemplatesSection(this.templates, {super.key});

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

class AktionenAbschnitt extends StatelessWidget {
  const AktionenAbschnitt(this.aktionen, {super.key});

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
PluginAblageReste? ablageHinweisFuer(Plugins plugins, PluginEintrag eintrag, PluginAblage? ablage) {
  if (ablage == null || !plugins.wechseltAufWegZurKi(eintrag)) return null;
  final kurzname = eintrag.beschreibung?.kurzname;
  if (kurzname == null) return null;
  final reste = ablage.restePruefen(kurzname);
  return reste.hatWelche ? reste : null;
}

/// Hält die [antwort] auf den Zustimmungsdialog fest. Ist „Ablage löschen“
/// gewählt, wird nach den Prüfungen und vor dem Speichern gelöscht: Scheitert
/// das, gilt die Zustimmung nicht, und das Plugin bleibt aus (E42, #439).
Future<void> antwortFesthalten(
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
    final ablageHinweis = ablageHinweisFuer(plugins, stand.eintrag, ablage);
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
    await antwortFesthalten(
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
    builder: (_) => PluginDeinstallierenDialog(
      name: e.anzeigename,
      ordner: e.ordner,
      reste: reste,
    ),
  );
  if (antwort == null || !antwort.deinstallieren) return false;
  try {
    if (laufende != null) {
      await laufende.deinstallieren(plugins, e);
    } else {
      await plugins.deinstallieren(e);
    }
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
