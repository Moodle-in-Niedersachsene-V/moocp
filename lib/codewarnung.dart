// Was die Codewarnung (E43) der Lehrkraft zeigt: die Befunde, an denen eine
// Regel für Code und Elemente (E22) verletzt ist, je mit dem Risiko in
// Klartext, und die Begründung, mit der ein Werkzeug oder ein Plugin die
// Codeausnahme angefordert hat. Reine Daten, ohne Flutter und ohne Regel;
// die Befunde ermittelt die App selbst (moodle/elemente.dart,
// moodle/wiederherstellung_regeln.dart), entschieden wird in
// moodle/codeausnahme.dart, gefragt über die Freigaben (freigabe.dart),
// gezeigt in codewarnung_dialog.dart.
//
// Keine Klasse hier hat ein `toString`, das eine Fundstelle nennt: Code aus
// dem Text gehört nicht in Protokoll oder Konsole (E11).

/// Welche Regel ein Befund verletzt.
enum CodeRegel {
  /// Code direkt im Text eines Felds: `<script>`, `on…`, `javascript:`, `srcdoc`.
  codeImText('Code im Text'),

  /// The submission block of moocp in exactly the delivered wording, in the
  /// description of an assignment (E52).
  submissionBlock('Abgabebaustein von moocp'),

  /// Ein Rahmen, der eine Datei des Felds einbindet, ohne genau
  /// `sandbox="allow-scripts"` oder mit `allow`/`allowfullscreen`.
  rahmen('Rahmen ohne volle Abschottung'),

  /// Eine Elementdatei, die eine Regel für Elemente nicht einhält
  /// (fremde Adresse, Netzaufruf, Speichern im Browser …).
  elementinhalt('Element hält eine Regel nicht ein'),

  /// Ein Element in einer Frage, wo moocp keine vorsieht.
  elementInFrage('Element in einer Frage'),

  /// A block in a STACK question of a backup that loads something from outside
  /// (stack_skripte.dart).
  stackLoads('STACK-Frage lädt von außen'),

  /// Eine Datei, die der Browser als Dokument öffnet (HTML, SVG, XML), mit
  /// Code, und die kein Element ist.
  dokumentdatei('Datei mit Code, kein Element'),

  /// Eine Skriptdatei (.js) in einer Sicherung.
  skriptdatei('Skriptdatei'),

  /// Ein Lernpaket (SCORM): Sein Code läuft im Player auf Moodles Herkunft.
  lernpaket('Lernpaket mit Code'),

  /// Eine Datei einer Sicherung, die die App nicht lesen und deshalb nicht
  /// auf Code prüfen konnte.
  ungeprueft('nicht auf Code geprüft');

  const CodeRegel(this.text);

  /// So heißt die Regel in Dialog und Protokoll.
  final String text;

  /// Das Risiko in Klartext, wenn der Befund kein eigenes nennt.
  String get risiko => switch (this) {
        codeImText => 'Läuft direkt in der Moodle-Sitzung jedes Betrachters, auch in Ihrer, und kann mit deren '
            'Rechten lesen, ändern und senden – an der Sperrliste von moocp vorbei.',
        submissionBlock => 'Läuft wie jedes Skript im Text in der Moodle-Sitzung jedes Betrachters, auch in Ihrer. Der '
            'Wortlaut ist der von moocp gelieferte: Er sendet nichts selbst und gibt nichts ab.',
        rahmen => 'Hebt die Abschottung des Elements ganz oder teilweise auf.',
        elementinhalt => 'Kopf und Rahmen sperren weiter Seite, Sitzung und Nachladen. Eine fremde Adresse kann das '
            'Element aber aufrufen und dabei die IP-Adresse der Betrachter verraten; anderes scheitert still.',
        elementInFrage => 'Das Element läuft abgeschottet, aber in jedem Versuch der Frage; moocp sieht Elemente in '
            'Fragen nicht vor.',
        stackLoads => 'Beim Öffnen der Frage lädt der Browser etwas von einem fremden Rechner. Der erfährt dabei die '
            'IP-Adresse der Lernenden, und das Geladene hat niemand geprüft.',
        dokumentdatei => 'Wer die Datei direkt öffnet (über einen Link oder in einem neuen Tab), führt ihren Code ohne '
            'Rahmen in seiner Moodle-Sitzung aus.',
        lernpaket => 'Der Code des Pakets läuft im Player in der Moodle-Sitzung jedes Betrachters, auch in Ihrer. '
            'moocp prüft das Paket nicht.',
        skriptdatei => 'Eine Skriptdatei läuft in der Sitzung des Betrachters, sobald eine Seite sie einbindet.',
        ungeprueft => 'moocp konnte diese Datei nicht lesen und weiß nicht, ob Code darin steht.',
      };
}

/// Ein Befund: welche Regel, wo und was (so, wie die Fehlermeldung ihn nennt,
/// etwa „ordner/page.html: <script>…“ oder bei einer Sicherung Pfad und Art
/// ohne Text), und das Risiko in Klartext.
class CodeBefund {
  const CodeBefund(this.regel, this.zeile, {this.eigeneRisiken = const [], this.ordner = ''});

  final CodeRegel regel;

  /// Ort und Fundstelle in einer Zeile, gekürzt.
  final String zeile;

  /// Was der Befund konkret erlaubt, etwa je Recht eines Rahmens; leer heißt:
  /// das Risiko der Regel.
  final List<String> eigeneRisiken;

  /// Der Ordner, dessen Name die [zeile] anführt; leer, wenn sie keinen nennt.
  /// Die Codeausnahme erkennt denselben Befund damit auch in einem neu
  /// gelesenen Ordner wieder (codeausnahme.dart) und fragt nicht zweimal.
  final String ordner;

  /// Die Risiken, die der Dialog nennt.
  List<String> get risiken => eigeneRisiken.isEmpty ? [regel.risiko] : eigeneRisiken;

  @override
  String toString() => 'CodeBefund(${regel.name})';
}

/// Die Befunde als Zahl je Regel, für Protokoll und Antwort an die KI: „Code
/// im Text 2, Rahmen ohne volle Abschottung 1“. Ohne Fundstellen (E11).
String befundeZaehlen(List<CodeBefund> befunde) {
  final je = <CodeRegel, int>{};
  for (final b in befunde) {
    je[b.regel] = (je[b.regel] ?? 0) + 1;
  }
  return [for (final r in CodeRegel.values) if (je[r] case final n?) '${r.text} $n'].join(', ');
}

/// Was die Lehrkraft vor einem Schreibvorgang sieht, für den eine
/// Codeausnahme angefordert ist: das Werkzeug, die Befunde und die
/// Begründung des Werkzeugs oder Plugins. Den Aufrufer setzt die Freigabe
/// (FreigabeAnfrage.aufrufer).
class Codewarnung {
  Codewarnung({required this.werkzeug, required this.befunde, required this.begruendung, this.sicherung = false});

  /// Das Werkzeug oder der Schreibweg, etwa `aendern` oder „Schreiben über
  /// eine Zusatzadresse“.
  final String werkzeug;

  final List<CodeBefund> befunde;

  /// Die Begründung, bereinigt (codeausnahme.dart); moocp hat sie nicht geprüft.
  final String begruendung;

  /// Ob die Befunde aus einer Sicherung stammen: Dann nennen sie nur Pfad,
  /// Art und Anzahl, keinen Text (E11).
  final bool sicherung;

  int get anzahl => befunde.length;

  @override
  String toString() => 'Codewarnung($anzahl)';
}
