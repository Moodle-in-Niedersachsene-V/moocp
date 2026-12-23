// Die Bausteine der Ansicht „Plugins“ in zwei Spalten (E46): Kopf mit Suche,
// Zielgruppe und Updates, die Liste links mit ihren Gruppen und das, was rechts
// bei jedem Plugin gleich aussieht. Sie zeigen nur an und reichen Klicks
// weiter; was geschieht, entscheidet plugin_verwaltung.dart (PluginsBereich).

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'marketplace/liste.dart';

/// Ab dieser Breite stehen Liste und Einzelheiten nebeneinander.
const pluginsZweiSpalten = 640.0;

/// Der Kopf über Liste und Einzelheiten.
class PluginsKopf extends StatelessWidget {
  const PluginsKopf({
    required this.suche,
    required this.onSuche,
    required this.zielgruppe,
    required this.onZielgruppe,
    required this.updates,
    required this.onAlleAktualisieren,
    required this.sucht,
    required this.onSuchen,
    required this.suchenSperrgrund,
    required this.onAusDatei,
    super.key,
  });

  final TextEditingController suche;
  final ValueChanged<String> onSuche;

  /// Null: alle.
  final String? zielgruppe;
  final ValueChanged<String?> onZielgruppe;

  /// Wie viele Updates bereitliegen.
  final int updates;
  final VoidCallback? onAlleAktualisieren;
  final bool sucht;
  final VoidCallback? onSuchen;
  final String? suchenSperrgrund;

  /// Null: Es gibt keinen Plugin-Ordner, das Menü fehlt.
  final VoidCallback? onAusDatei;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 240,
            child: TextField(
              key: const Key('plugin-suche'),
              controller: suche,
              onChanged: onSuche,
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search),
                labelText: 'Plugin suchen',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Semantics(
            label: 'Zielgruppe',
            child: DropdownButton<String>(
              key: const Key('plugin-zielgruppe'),
              value: zielgruppe ?? '',
              items: [
                const DropdownMenuItem(value: '', child: Text('Alle Zielgruppen')),
                for (final z in zielgruppen) DropdownMenuItem(value: z, child: Text(z)),
              ],
              onChanged: (z) => onZielgruppe(z == null || z.isEmpty ? null : z),
            ),
          ),
          Tooltip(
            message: updates == 0 ? 'Keine Updates bekannt' : 'Alle gefundenen Updates installieren',
            child: FilledButton.icon(
              key: const Key('plugins-alle-aktualisieren'),
              onPressed: updates == 0 ? null : onAlleAktualisieren,
              icon: const Icon(Icons.upgrade, size: 18),
              label: Text(updates == 0 ? 'Alle aktualisieren' : 'Alle aktualisieren ($updates)'),
            ),
          ),
          Tooltip(
            message: suchenSperrgrund ?? 'Fragt GitHub nach neuen Versionen Ihrer Plugins',
            child: TextButton.icon(
              key: const Key('plugins-updates-suchen'),
              onPressed: sucht || suchenSperrgrund != null ? null : onSuchen,
              icon: const Icon(Icons.sync, size: 18),
              label: Text(sucht ? 'Sucht …' : 'Nach Updates suchen'),
            ),
          ),
          if (onAusDatei != null)
            PopupMenuButton<void>(
              key: const Key('plugins-menue'),
              tooltip: 'Weitere Aktionen',
              icon: const Icon(Icons.more_vert),
              itemBuilder: (_) => [
                PopupMenuItem<void>(
                  key: const Key('plugin-aus-datei-installieren'),
                  onTap: onAusDatei,
                  child: const Text('Plugin aus Datei installieren …'),
                ),
              ],
            ),
        ],
      );
}

/// Eine Zeile der Liste links.
class PluginZeile {
  const PluginZeile({
    required this.id,
    required this.name,
    required this.unterzeile,
    this.auffaellig = false,
    this.update,
    this.onUpdate,
    this.laeuft = false,
  });

  final String id;
  final String name;
  final String unterzeile;

  /// Die Unterzeile in der Fehlerfarbe; die Gruppe sagt es auch in Worten.
  final bool auffaellig;

  /// Die Version, auf die der Pfeil aktualisiert.
  final String? update;
  final VoidCallback? onUpdate;
  final bool laeuft;
}

/// Die Liste links: Gruppen mit Überschrift; leere Gruppen fehlen. [hinweise]
/// stehen am Ende (Laden, keine Verbindung, nichts gefunden).
class PluginsListe extends StatelessWidget {
  const PluginsListe({
    required this.gruppen,
    required this.gewaehlt,
    required this.onWaehlen,
    this.hinweise = const [],
    super.key,
  });

  final List<(String, List<PluginZeile>)> gruppen;
  final String? gewaehlt;
  final ValueChanged<String> onWaehlen;
  final List<Widget> hinweise;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      key: const PageStorageKey('plugins-liste'),
      children: [
        for (final (titel, zeilen) in gruppen)
          if (zeilen.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Semantics(header: true, child: Text(titel, style: theme.textTheme.labelLarge)),
            ),
            for (final z in zeilen)
              ListTile(
                key: Key('plugin-zeile-${z.id}'),
                dense: true,
                selected: z.id == gewaehlt,
                selectedTileColor: theme.colorScheme.secondaryContainer,
                selectedColor: theme.colorScheme.onSecondaryContainer,
                title: Text(z.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  z.unterzeile,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: z.auffaellig ? TextStyle(color: theme.colorScheme.error) : null,
                ),
                trailing: z.laeuft
                    ? Semantics(
                        label: '${z.name} wird installiert',
                        child: const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    : z.update == null
                        ? null
                        : IconButton(
                            key: Key('plugin-update-pfeil-${z.id}'),
                            icon: const Icon(Icons.upgrade),
                            tooltip: '${z.name} auf ${z.update} aktualisieren',
                            onPressed: z.onUpdate,
                          ),
                onTap: () => onWaehlen(z.id),
              ),
          ],
        for (final h in hinweise) Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 0), child: h),
      ],
    );
  }
}

/// Das freiwillige Bild eines Plugins. Ohne Bild, solange es lädt oder wenn es
/// sich nicht zeigen lässt, ist hier nichts: Die Seite sieht auch ohne gut aus.
class PluginBild extends StatelessWidget {
  const PluginBild(this.bild, {required this.name, super.key});

  final Future<Uint8List?> bild;
  final String name;

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
        future: bild,
        builder: (context, stand) {
          final bytes = stand.data;
          if (bytes == null) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520, maxHeight: 300),
              child: Image.memory(
                bytes,
                key: const Key('plugin-bild'),
                fit: BoxFit.contain,
                semanticLabel: 'Bild des Plugins $name',
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          );
        },
      );
}

/// Was ein Plugin enthält, mit Haken oder Strich und in Worten.
class PluginMerkmale extends StatelessWidget {
  const PluginMerkmale({required this.programm, required this.skills, required this.fenster, super.key});

  final bool programm;
  final bool skills;
  final bool fenster;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 16,
        runSpacing: 4,
        children: [
          for (final (name, da) in [('Programm', programm), ('Skills', skills), ('eigenes Fenster', fenster)])
            Semantics(
              label: '$name: ${da ? 'ja' : 'nein'}',
              excludeSemantics: true,
              child: Row(
                key: Key('merkmal-$name-${da ? 'ja' : 'nein'}'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(da ? Icons.check : Icons.remove, size: 18),
                  const SizedBox(width: 4),
                  Text(da ? name : 'ohne $name'),
                ],
              ),
            ),
        ],
      );
}
