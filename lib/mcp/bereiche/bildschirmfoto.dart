// Das Werkzeug für Bildschirmfotos (E18).
import 'package:mcp_dart/mcp_dart.dart';

import '../../moodle/bildschirmfoto.dart';
import '../werkzeug_bereich.dart';

/// Meldet `bildschirmfoto` an.
void bildschirmfotoRegistrieren(WerkzeugBereich bereich) {
  final WerkzeugBereich(:server, :aufrufe, :moodle, :freigaben, :protokoll) = bereich;
  final ao = bereich.arbeitsordner;

  aufrufe.registrieren(
    server,
    'bildschirmfoto',
    titel: 'Bildschirmfoto',
    beschreibung:
        'Zeigt, wie eine Seite im Browser aussieht, um Geschriebenes zu prüfen: gesetzte Formeln, '
        'Umbruch im Druck, eine Frage in der Vorschau (auch eine JSXGraph-Zeichnung, im Ausgangszustand), interaktive Elemente im Ausgangszustand samt ihren Skriptfehlern. Nie zum Lesen von Inhalten (dafür die Lesewerkzeuge) '
        'und Lernlandkarten im Kartenbereich; diese nur am Bildschirm, nicht für den Druck. Nicht routinemäßig -- jedes Bild ist ein Klick der Lehrkraft. Bild nur vom Inhalt selbst, lange '
        'Seiten in Teilen. Die Lehrkraft sieht jedes Bild mit dem grund in der App und gibt es frei; ohne '
        'Freigabe wird es verworfen. Entweder cmid (Textseite, Buch mit optional kapitel, gemeinsames Wiki '
        'mit optional wikiseite), Lernlandkarte oder frage mit sammlung (Fragenvorschau). Bei Lernlandkarten ist cmid die Aktivitätsnummer. Nebenwirkungen wie beim Ansehen: '
        'Moodle protokolliert den Aufruf unter dem eigenen Konto, und die Fragenvorschau legt einen '
        'Vorschauversuch an.',
    parameter: {
      'grund': JsonSchema.string(
        description:
            'Pflicht: ein Satz für die Lehrkraft, was das Bild prüfen soll (10 bis 200 Zeichen), '
            'etwa „Prüfen, ob die Formeln auf Infoblatt 2 gesetzt werden"',
      ),
      'cmid': JsonSchema.integer(
        description: 'Textseite, Buch oder Wiki: cmid, die Zahl hinter mod/<typ>/view.php?id=',
      ),
      'kapitel': JsonSchema.integer(
        description: 'Optional, Buch: id des Kapitels (buch_lesen)',
      ),
      'wikiseite': JsonSchema.integer(
        description: 'Optional, Wiki: id der Seite (wiki_lesen)',
      ),
      'frage': JsonSchema.integer(
        description: 'Fragenvorschau: questionid (fragen_lesen)',
      ),
      'sammlung': JsonSchema.integer(
        description: 'Fragenvorschau: cmid der Fragensammlung (in einer Adresse die Zahl hinter cmid=)',
      ),
      'druck': JsonSchema.boolean(
        description:
            'Nur Textseite, Buch, Wiki: true = wie gedruckt, mit der Druckaufbereitung der '
            'Instanz je Seite ein Bild, sonst der Inhalt mit den Druck-Stylesheets',
      ),
    },
    pflicht: ['grund'],
    nurLesen: true,
    ausfuehren: (a) => bildschirmfoto(
      moodle,
      freigaben,
      protokoll,
      grund: text(a, 'grund'),
      cmid: zahlOder(a, 'cmid'),
      kapitel: zahlOder(a, 'kapitel'),
      wikiseite: zahlOder(a, 'wikiseite'),
      frage: zahlOder(a, 'frage'),
      sammlung: zahlOder(a, 'sammlung'),
      druck: a['druck'] == true,
      arbeitsordner: ao,
    ),
  );
}
