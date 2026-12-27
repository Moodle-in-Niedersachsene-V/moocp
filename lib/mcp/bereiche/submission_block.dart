// The tool for the submission block in assignments (E52).
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/submission_block_write.dart';
import '../werkzeug_bereich.dart';

/// Registers `abgabebaustein_setzen` and `abgabebausteine_im_kurs_tauschen`.
void registerSubmissionBlockTool(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben, :arbeitsordner) = bereich;

  aufrufe.registrieren(
    server,
    submissionBlockTool,
    titel: 'Abgabebaustein setzen',
    beschreibung:
        'Fügt den Abgabebaustein von moocp in die Beschreibung einer Aufgabe ein oder tauscht ihn gegen die aktuelle '
        'Version. Mit ihm trägt ein interaktives Element der Beschreibung seinen Stand ins Abgabefeld der Aufgabe ein '
        'und bekommt den gespeicherten Stand beim nächsten Besuch zurück; gespeichert und abgegeben wird mit Moodles '
        'Knöpfen. Das Werkzeug liest die Beschreibung selbst frisch und schreibt nur den Baustein und die nötigen '
        'Einstellungen (Abgabetaste, Online-Text ohne Wortgrenze, Beschreibung immer anzeigen, keine Zeitbegrenzung); '
        'Gruppenabgabe ist erlaubt, die Antwort weist darauf hin, dass dabei der zuletzt gespeicherte Stand gilt. '
        'Der Baustein bietet über dem Element „Großansicht“ an, die seinen Rahmen das Browserfenster füllen lässt: Das '
        'Element soll ihn dann ausfüllen und braucht dafür kein zusätzliches Recht (allowfullscreen). '
        'Skript weder lesen noch mitgeben. einfuegen braucht genau ein Element, das den '
        'Nachrichtenkanal benutzt (Skill moodle: references/elemente.md), tauschen ebenso; tauschen ist das Mittel, wenn die Lehrkraft meldet, '
        'dass das Abgeben aus dem Element nicht mehr geht. Fehlt der Baustein beim Tauschen, gibt es mehrere oder lässt '
        'sich eine Einstellung nicht setzen, ändert es nichts und nennt den Grund. Wird der Baustein eingefügt oder '
        'ersetzt, stimmt die Lehrkraft jedes Mal in der roten Codewarnung zu; sind nur Einstellungen zu ändern, '
        'entfällt sie. Danach kommt die Freigabe. Nur mit ausdrücklichem Wunsch der Lehrkraft. '
        'Ungeschriebene Änderungen im Ordner cm-<cmid> vorher mit aendern speichern, danach neu lesen.',
    parameter: {
      'cmid': cmidSchema,
      'name': nameSchema,
      'aktion': JsonSchema.string(
        enumValues: ['einfuegen', 'tauschen'],
        description: 'einfuegen = zum ersten Mal; tauschen = vorhandenen durch die aktuelle Version ersetzen',
      ),
    },
    pflicht: ['cmid', 'name', 'aktion'],
    zerstoerend: true,
    ausfuehren: (a) => setSubmissionBlock(
      moodle,
      freigaben,
      cmid: zahl(a, 'cmid'),
      name: text(a, 'name'),
      action: text(a, 'aktion') == 'tauschen' ? SubmissionBlockAction.replace : SubmissionBlockAction.insert,
      arbeitsordner: arbeitsordner,
    ),
  );

  aufrufe.registrieren(
    server,
    courseSubmissionBlockTool,
    titel: 'Abgabebausteine im Kurs prüfen und tauschen',
    beschreibung:
        'Prüft alle Aufgaben eines Kurses, die den Abgabebaustein tragen, und tauscht die veralteten gegen die aktuelle '
        'Version und setzt bei diesen Aufgaben die Einstellungen, die der Baustein braucht (Abgabetaste, Online-Text ohne '
        'Wortgrenze, Beschreibung immer anzeigen, keine Zeitbegrenzung). Meldet je Aufgabe die Version, ob der Baustein '
        'unverändert und aktuell ist, was mitgesetzt wird und was nicht passt. Getauscht wird mit EINER roten Codewarnung und EINER Freigabe, die alle betroffenen '
        'Aufgaben nennen; ist nichts veraltet, fragt die App nicht. Jede Aufgabe wird für sich gelesen, geschrieben und '
        'zurückgelesen: Ein Fehler bei einer hält die anderen nicht auf und nimmt nichts zurück, die Antwort nennt ihn; '
        'antwortet Moodle nicht, ist die Sitzung weg, bleibt ein Ausgang „unklar“ oder lehnt die Lehrkraft die Übergabe im Browser ab, hört es auf. '
        'Veränderte oder mehrfache Bausteine fasst es nicht an ($submissionBlockTool, aktion tauschen). Nur mit '
        'ausdrücklichem Wunsch der Lehrkraft.',
    parameter: {'kurs': kursSchema},
    pflicht: ['kurs'],
    zerstoerend: true,
    ausfuehren: (a) => replaceSubmissionBlocksInCourse(
      moodle,
      freigaben,
      kurs: zahl(a, 'kurs'),
      arbeitsordner: arbeitsordner,
    ),
  );
}
