// The tool `skript_einbauen`: puts the fixed script template of an allowed
// plugin with the AI's values into an activity (E51). Reading and writing work
// as with aktivitaet_lesen and aendern: state check, approval by level and
// read-back.
import 'dart:io';

import 'package:mcp_dart/mcp_dart.dart';
import 'package:path/path.dart' as p;

import '../../moodle/formular_lesen.dart';
import '../../moodle/ordner_aendern.dart';
import '../../moodle/moodle_antwort.dart';
import '../../moodle/script_image.dart';
import '../../moodle/script_template.dart';
import '../werkzeug_bereich.dart';
import '../../moodle/schreibdatensatz.dart';
import '../../moodle/formular_transport.dart';

/// Its own subfolder of the work folder: a folder `cm-<cmid>` the AI is editing
/// stays untouched.
const _subfolder = '.skript';

void registerScriptTools(WerkzeugBereich bereich, {required List<ScriptOffer> Function() offers}) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben, :protokoll) = bereich;

  aufrufe.registrieren(
    server,
    'skript_einbauen',
    titel: 'Skript eines Plugins einbauen',
    beschreibung:
        'Setzt die feste Skript-Vorlage eines Plugins an den Anfang eines Textfelds einer Aktivität (Textseite: '
        'page, sonst introeditor) oder ersetzt dort deren frühere Fassung. Den Programmcode liefert allein das '
        'Plugin; du nennst vorlage („plugin/kennung“, steht im Skill des Plugins; eine unbekannte Angabe nennt die '
        'vorhandenen) und werte. Freigabe wie bei aendern. Der Hinweis in der Antwort gehört an die Lehrkraft. '
        'Nie selbst geschriebene Skripte so einbauen.',
    parameter: {
      'cmid': cmidSchema,
      'vorlage': JsonSchema.string(description: '„plugin/kennung“ der Vorlage'),
      'werte': JsonSchema.object(
        additionalProperties: true,
        description:
            'Platzhalter der Vorlage als {Name: Text}; Adressen nur https auf einem Server der Vorlage, '
            'Bilder als Dateipfad im Arbeitsordner (PNG, JPEG oder WebP, bei optionalem Platzhalter leer oder weglassen).',
      ),
      'feld': JsonSchema.string(description: 'Optional: Editorfeld, etwa introeditor oder page.'),
    },
    pflicht: ['cmid', 'vorlage'],
    ausfuehren: (a) async {
      final cmid = zahl(a, 'cmid');
      final wanted = text(a, 'vorlage');
      final available = offers();
      final offer = available.where((o) => '${o.plugin}/${o.template.id}' == wanted).firstOrNull;
      if (offer == null) {
        throw MoodleFehler(available.isEmpty
            ? 'Kein in diesem Profil zugelassenes Plugin bringt eine Skript-Vorlage mit. Nichts geschrieben.'
            : 'Die Vorlage „$wanted“ gibt es nicht. Vorhanden:\n${[
                for (final o in available)
                  '  ${o.plugin}/${o.template.id}: ${o.template.description} (Werte: '
                      '${o.template.placeholders.map((h) => '${h.name} [${h.type.name}${h.optional ? ', optional' : ''}]').join(', ')})',
              ].join('\n')}');
      }
      final values = a['werte'] ?? const <String, Object?>{};
      if (values is! Map) throw MoodleFehler('werte muss ein Objekt {Name: Text} sein.');
      final (:plugin, :pluginName, :template) = offer;
      final valueMap = values.cast<String, Object?>();
      // Before Moodle is touched: inadmissible values and image files stop here.
      final images = <String, String>{};
      for (final placeholder in template.placeholders) {
        if (placeholder.type != PlaceholderType.image) continue;
        final raw = valueMap[placeholder.name];
        if (raw != null && raw is! String) {
          throw MoodleFehler('werte.${placeholder.name} muss ein Text sein. Nichts geschrieben.');
        }
        final given = (raw as String? ?? '').trim();
        if (given.isEmpty) continue;
        images[placeholder.name] = await loadScriptImage(given, bereich.arbeitsordner, placeholder.name);
      }
      final block = template.render(plugin, valueMap, images: images);

      final folder = p.join(bereich.arbeitsordner, _subfolder);
      await Directory(folder).create(recursive: true);
      final read = await formularLesen(moodle, Formularziel.aktivitaet(cmid), folder);
      final field = (a['feld'] as String?)?.trim() ?? (read.modul == 'page' ? 'page' : 'introeditor');
      final fields = felderIn(read.ordner);
      final old = fields[field];
      if (old == null) {
        throw MoodleFehler('Feld $field gibt es in dieser Aktivität nicht (Felder: ${fields.keys.join(", ")}). '
            'Nichts geschrieben.');
      }
      final previous = scriptBlockPattern('$plugin/${template.id}').firstMatch(old);
      final updated = previous == null ? '$block\n$old' : old.replaceRange(previous.start, previous.end, block);
      await File(p.join(read.ordner, '$field.html')).writeAsString(updated);

      final (report, verified) = await ScriptBlocks.allow(
        block,
        '[Skript „${template.name}“ des Plugins „$pluginName“: ${[
          for (final MapEntry(:key, :value) in values.entries) '$key = $value',
        ].join(', ')}]',
        () => aendernMitErgebnis(moodle, freigaben, ordner: p.basename(read.ordner), arbeitsordner: folder),
      );
      // A filter in front of some instances rejects forms with <script>: say so,
      // never work around it.
      if (report.contains('(HTTP 403)')) {
        return '$report\nDie Instanz weist das Speichern mit dem Skript der Vorlage ab (fehlendes Recht oder Filter). '
            'moocp umgeht diesen Filter nicht; die Administration der Instanz entscheidet darüber.';
      }
      // Nothing written (unchanged, declined, rejected): no notice.
      if (report.startsWith('Keine Änderung') || report.startsWith('Nicht ')) return report;

      // Without a confirmed read-back nobody knows whether the script is there.
      final what = verified ? 'Skript gesetzt' : 'Skript möglicherweise gesetzt (nicht geprüft)';
      final notice = '$what: Plugin „$pluginName“, Vorlage „${template.name}“, Aktivität „${read.name}“ '
          '(cmid $cmid). Es tut laut Plugin: ${template.description} Server laut Plugin: ${template.serversText}. '
          'Deren Betreiber kann das Geladene später ändern.';
      protokoll.hinweis(notice);
      return '$report\n\nHinweis für die Lehrkraft (weitergeben): $notice';
    },
  );
}
