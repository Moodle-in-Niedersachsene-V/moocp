import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/glossar_import.dart';
import '../../moodle/glossary_export.dart';
import '../../moodle/sicherung.dart' show Vorgaenge;
import '../werkzeug_bereich.dart';

void registerGlossaryTools(WerkzeugBereich area, Vorgaenge operations) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben, :arbeitsordner) = area;
  final names = JsonSchema.array(items: JsonSchema.string());
  aufrufe.registrieren(
    server,
    'glossar_einspielen',
    titel: 'Begriffe in ein Glossar einspielen',
    beschreibung:
        'Spielt eigene Begriffe in ein vorhandenes Glossar ein (neues vorher mit aktivitaet_anlegen). '
        'Die App baut die Importdatei selbst. Freigabe ab „mittel“ nennt Kurs, Glossar, Begriffe, ob Moodle '
        'Doppelte ablehnt, und dass die Einträge sofort freigegeben sind. Liest keine Einträge des Glossars: '
        'meldet „Angenommen“ mit den Zahlen aus Moodles Antwort und je Begriff eingespielt/abgelehnt, '
        'verified: false, Inhalt nicht geprüft. Nicht deshalb wiederholen; unklarer Ausgang sperrt E37. '
        'Kein Code, keine Elemente. Vorhandene Einträge lassen sich nicht ändern oder löschen.',
    parameter: {
      'cmid': cmidSchema,
      'name': nameSchema,
      'eintraege': JsonSchema.array(
        items: JsonSchema.object(
          properties: {
            'begriff': JsonSchema.string(description: 'eine Zeile Text'),
            'erklaerung': JsonSchema.string(
              description: 'HTML oder reiner Text; Bilder als @@PLUGINFILE@@/<name> aus <ordner>/dateien/',
            ),
            'synonyme': names,
            'kategorien': names,
            'anhaenge': JsonSchema.array(
              items: JsonSchema.string(),
              description: 'Dateinamen aus <ordner>/dateien/',
            ),
          },
          required: ['begriff', 'erklaerung'],
        ),
      ),
      'ordner': JsonSchema.string(
        description: 'Ordner im Arbeitsordner mit dateien/, nur nötig für Bilder und Anhänge',
      ),
    },
    pflicht: ['cmid', 'name', 'eintraege'],
    ausfuehren: (a) => importGlossaryEntries(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      entries: objekte(a['eintraege'], 'eintraege'),
      folder: a['ordner'] == null ? null : text(a, 'ordner'),
      workingFolder: arbeitsordner,
    ),
  );

  // No nurLesen: nothing changes in Moodle, but a file is created.
  aufrufe.registrieren(
    server,
    'glossar_exportieren',
    titel: 'Glossar exportieren',
    beschreibung:
        'Legt die freigegebenen Einträge eines Glossars als Moodle-XML in den Sicherungsordner der App, zum '
        'Weitergeben und Importieren; eine Sicherung (.mbz) enthält sie nicht. Für reine Unterrichtsvorlagen: Ist '
        'ein Eintrag laut Moodle nicht von einer Lehrkraft angelegt oder steht darin oder im Namen des Glossars der '
        'Name einer Person aus dem Kurs, entsteht keine Datei. Nur die App liest Einträge und Teilnehmende; die '
        'Antwort nennt Dateinamen, Zahlen und Fundstellen wie „Eintrag 5“, nie Begriffe oder Texte. Freigabe ab '
        '„mittel“. verified: true heißt, dass die geprüfte Datei abgelegt ist; die Antwort nennt, was nicht geprüft '
        'und was nicht enthalten ist. Einspielen kann die Datei nur die Lehrkraft in Moodle.',
    parameter: {
      'cmid': cmidSchema,
      'name': nameSchema,
      'ziel_ordner': JsonSchema.string(
        description: 'Optional: Unterordner im Sicherungsordner, nur einfache Ordnernamen (kein „..", kein Laufwerk).',
      ),
    },
    pflicht: ['cmid', 'name'],
    ausfuehren: (a) => exportGlossary(
      moodle,
      freigaben,
      operations,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      targetFolder: a['ziel_ordner'] as String?,
    ),
  );
}
