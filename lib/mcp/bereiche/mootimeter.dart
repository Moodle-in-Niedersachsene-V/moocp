import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/moodle_antwort.dart';
import '../../moodle/mootimeter.dart';
import '../werkzeug_bereich.dart';

void mootimeterRegistrieren(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben) = bereich;
  final seite = JsonSchema.integer(
    description: 'Seitennummer (pageid) aus mootimeter_lesen',
  );

  aufrufe.registrieren(
    server,
    'mootimeter_lesen',
    titel: 'Mootimeter-Seiten lesen',
    beschreibung:
        'Liest die Seiten eines Mootimeters (Nummer, Modus, Sichtbarkeit, Frage, Anonymmodus, '
        'Darstellung, max. Antworten/Eingaben, Mehrfacheingaben und Antwortoptionen) im '
        'Bearbeitungsmodus – nie Antworten, Ergebnisse oder Namen von Lernenden. Mit seite wird '
        'nur diese eine Seite gelesen. Nur lesen.',
    parameter: {'cmid': cmidSchema, 'seite': seite},
    pflicht: ['cmid'],
    nurLesen: true,
    ausfuehren: (a) => readMootimeter(
      moodle,
      zahl(a, 'cmid'),
      pageId: zahlOder(a, 'seite'),
    ),
  );

  aufrufe.registrieren(
    server,
    'mootimeter_seite_setzen',
    titel: 'Mootimeter-Seite einrichten',
    beschreibung:
        'Legt eine neue Mootimeter-Seite (verborgen) an, wenn seite fehlt, oder ändert eine '
        'bestehende Seite. modus: poll (Echtzeitbefragung), wordcloud (Wortwolke) oder quiz '
        '(Live-Quiz mit richtiger Antwort). Neue Seiten bleiben verborgen und anonym (anonym: true '
        'als Vorgabe); Ergebnisfreigabe und Auflösung bleiben aus – die Lehrkraft schaltet sie im '
        'Unterricht in Moodle frei. Bei poll und quiz sind für eine neue Seite mindestens 2 '
        'optionen nötig (bei quiz mindestens eine mit richtig: true); bestehende Optionen werden '
        'nicht gelöscht. Bei wordcloud steuern max_eingaben und doppelte_erlaubt die Eingaben. '
        'Nach der ersten Antwort ist der Anonymmodus im Plugin festgeschrieben. verified stammt aus '
        'der Rückleseprobe.',
    parameter: {
      'cmid': cmidSchema,
      'name': nameSchema,
      'seite': seite,
      'modus': JsonSchema.string(
        description:
            'Modus der Seite: poll (Echtzeitbefragung), wordcloud (Wortwolke) oder quiz (Live-Quiz)',
      ),
      'frage': JsonSchema.string(
        description: 'Fragetext (reiner Text, ohne HTML)',
      ),
      'anonym': JsonSchema.boolean(
        description:
            'Anonyme Teilnahme (Vorgabe: true; nach erster Antwort im Plugin fix)',
      ),
      'optionen': JsonSchema.array(
        items: JsonSchema.object(
          properties: {
            'text': JsonSchema.string(
              description: 'Text der Antwortoption (reiner Text)',
            ),
            'richtig': JsonSchema.boolean(
              description:
                  'Nur für quiz (Live-Quiz): markiert die Antwortoption als richtig',
            ),
          },
          required: ['text'],
        ),
        description:
            'Antwortoptionen für poll und quiz (bei neuer Seite mindestens 2, bei quiz mindestens '
            'eine richtig: true; bestehende werden aktualisiert, zusätzliche angehängt, keine gelöscht)',
      ),
      'darstellung': JsonSchema.string(
        description: 'Diagrammart für poll und quiz: saeulen, balken oder torte',
      ),
      'max_antworten': JsonSchema.integer(
        description:
            'Maximale Antworten pro Person für poll und quiz (0 = unbegrenzt, Vorgabe: 1)',
      ),
      'max_eingaben': JsonSchema.integer(
        description:
            'Maximale Begriffe pro Person für wordcloud (0 = unbegrenzt)',
      ),
      'doppelte_erlaubt': JsonSchema.boolean(
        description:
            'Für wordcloud: darf eine Person denselben Begriff mehrfach abgeben (Vorgabe: false)',
      ),
    },
    pflicht: ['cmid', 'name'],
    zerstoerend: true,
    ausfuehren: (a) {
      List<MootimeterOptionInput>? parsedOptions;
      final rawOptions = a['optionen'];
      if (rawOptions != null) {
        if (rawOptions is! List) {
          throw MoodleFehler('optionen muss eine Liste von Objekten mit text sein.');
        }
        parsedOptions = [
          for (final item in rawOptions)
            if (item is Map && item['text'] is String)
              (
                text: item['text'] as String,
                isCorrect: item['richtig'] == null
                    ? null
                    : item['richtig'] is bool
                        ? item['richtig'] as bool
                        : throw MoodleFehler(
                            'richtig an einer Option muss true oder false sein.',
                          ),
              )
            else
              throw MoodleFehler('Jede Option in optionen braucht ein Textfeld "text".'),
        ];
      }
      return writeMootimeterPage(
        moodle,
        freigaben,
        cmid: zahl(a, 'cmid'),
        name: text(a, 'name'),
        pageId: zahlOder(a, 'seite'),
        mode: a['modus'] as String?,
        question: a['frage'] as String?,
        anonymous: a['anonym'] as bool?,
        options: parsedOptions,
        visualization: a['darstellung'] as String?,
        maxAnswers: zahlOder(a, 'max_antworten'),
        maxInputs: zahlOder(a, 'max_eingaben'),
        allowDuplicates: a['doppelte_erlaubt'] as bool?,
      );
    },
  );
}
