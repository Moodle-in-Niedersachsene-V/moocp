// Die Adresse einer Moodle-Instanz (E40). Bei der Anmeldung mit Passwort ist es die eingegebene, bereinigte Adresse; Moodles `M.cfg.wwwroot` liest vorerst nur die SSO-Anmeldung.
//
// Moodle liegt nicht immer auf der Wurzel seines Rechners; die Instanzadresse kann
// einen Basispfad tragen (https://moodle.schule.example/schule). Innerhalb der
// App bleibt jeder Pfad ein Moodle-Pfad („/login/index.php“), so wie Moodle
// seine Skripte nennt; Sperrliste, Positivliste, Browserliste und die
// Zusatzadressen der Plugins behalten so ihre Bedeutung. Nur diese Klasse
// übersetzt, in beiden Richtungen als Text:
//
//  - hinaus: [Instanzadresse.absolut] setzt den Basispfad vor einen
//    Moodle-Pfad;
//  - herein: [Instanzadresse.relativ] (ganze Adressen: Umleitung,
//    Formularziel, Stylesheet, Anfrage des Browsers für Bildschirmfotos) und
//    [Instanzadresse.relativImInhalt] (Links und Bilder in Inhalten) bilden
//    auf einen Moodle-Pfad ab oder liefern null. Null heißt fremd, und fremd
//    heißt gesperrt: Ein Aufrufer liest die Adresse dann nie anders.
//
// Herein geht es nur als Text, nie als Uri: Darts Uri.parse normalisiert
// selbst („%2E%2E“ wird zu „..“ und aufgelöst, „\“ zu „/“, „%41“ zu „A“, eine
// leere Benutzerkennung „https://@rechner/“ verschwindet). Eine Prüfung auf
// einer geparsten Uri sähe nicht mehr, was abgelehnt gehört. Deshalb gibt es
// keine Methode, die eine Uri annimmt; ein Test (test/instanzadresse_test.dart)
// sucht in lib/ nach Aufrufen, die geparsten Text hineinreichen. Pfad und Query
// des Ergebnisses sind die rohen Zeichen der Eingabe, nie neu aufgebaut, damit
// absolut und relativ zueinander invers sind.
//
// Ohne Basispfad ist [wurzel] genau die Uri, die die App ohne Basispfad
// benutzt, bis in die Zeichenkette, aus der dauerhafte Prüfsummen gebildet
// werden (E37).

import 'dart:convert';

import 'normalform.dart';

/// Ein Ordnername im Basispfad: nur `A–Z a–z 0–9 . _ ~ -`, nicht mit einem
/// Punkt am Anfang (damit auch kein „.“ oder „..“). Jeder andere Basispfad ist
/// keine gültige Moodle-Adresse (E40).
final RegExp _ordner = RegExp(r'^[A-Za-z0-9_~-][A-Za-z0-9._~-]*$');

/// Schema am Anfang einer Adresse (RFC 3986).
final RegExp _schema = RegExp(r'^([A-Za-z][A-Za-z0-9+.-]*):');

/// Zeichen eines Pfads nach RFC 3986 (pchar und „/“), Prozentkodierung nur
/// vollständig. Alles andere – Leer- und Steuerzeichen, Tab, Zeilenumbruch,
/// Backslash, Nicht-ASCII wie der breite Punkt U+FF0E – lehnt die Abbildung
/// ab: Browser und Server lesen solche Zeichen unterschiedlich (ein Browser
/// streicht Tab und Zeilenumbruch, liest „\“ wie „/“).
final RegExp _pfadZeichen = RegExp(r"^(?:[A-Za-z0-9\-._~!$&'()*+,;=:@/]|%[0-9A-Fa-f]{2})*$");

/// Zeichen von Query und Fragment: wie im Pfad, dazu „?“ und die eckigen
/// Klammern, die Moodle für Felder wie `name[]` benutzt.
final RegExp _queryZeichen = RegExp(r"^(?:[A-Za-z0-9\-._~!$&'()*+,;=:@/?\[\]]|%[0-9A-Fa-f]{2})*$");

/// Zeichen des Rechnerteils: Name, Port, IPv6 in Klammern. Kein „@“ (auch
/// keine leere Benutzerkennung), kein „%“.
final RegExp _rechnerZeichen = RegExp(r'^[A-Za-z0-9\-._~:\[\]]*$');

/// Eine Adresse in ihre rohen Teile zerlegt, ohne etwas zu dekodieren oder
/// aufzulösen.
typedef _Teile = ({String? schema, String? rechner, String pfad, String? query});

/// Zerlegt [text] roh nach RFC 3986. Null, wenn ein Teil Zeichen enthält, die
/// dort nicht stehen dürfen (siehe [_pfadZeichen], [_queryZeichen],
/// [_rechnerZeichen]).
_Teile? _zerlegen(String text) {
  var rest = text;
  final fragment = rest.indexOf('#');
  if (fragment >= 0) {
    if (!_queryZeichen.hasMatch(rest.substring(fragment + 1))) return null;
    rest = rest.substring(0, fragment);
  }
  String? query;
  final frage = rest.indexOf('?');
  if (frage >= 0) {
    query = rest.substring(frage + 1);
    if (!_queryZeichen.hasMatch(query)) return null;
    rest = rest.substring(0, frage);
  }
  String? schema;
  final s = _schema.firstMatch(rest);
  if (s != null) {
    schema = s.group(1)!.toLowerCase();
    rest = rest.substring(s.end);
  }
  String? rechner;
  if (rest.startsWith('//')) {
    final schraeg = rest.indexOf('/', 2);
    rechner = schraeg < 0 ? rest.substring(2) : rest.substring(2, schraeg);
    rest = schraeg < 0 ? '' : rest.substring(schraeg);
    if (!_rechnerZeichen.hasMatch(rechner)) return null;
  }
  if (!_pfadZeichen.hasMatch(rest)) return null;
  return (schema: schema, rechner: rechner, pfad: rest, query: query);
}

/// Rechner und Port aus dem rohen Rechnerteil, über Uri.parse (das hier nur
/// in Kleinbuchstaben wandelt und den üblichen Port einsetzt). Null bei einem
/// leeren oder unlesbaren Rechner und bei einem Punkt am Ende
/// („moodle.schule.example.“): Er bezeichnet im DNS denselben Rechner, ist
/// für Cookies und Vergleiche aber ein anderer.
({String host, int port})? _rechnerUndPort(String schema, String rechner) {
  final Uri u;
  final int port;
  try {
    u = Uri.parse('$schema://$rechner/');
    // Erst der Zugriff liest den Port als Zahl und wirft, wenn sie zu groß ist.
    port = u.port;
  } on FormatException {
    return null;
  }
  if (u.host.isEmpty || u.host.endsWith('.')) return null;
  if (port <= 0 || port > 65535) return null;
  return (host: u.host.toLowerCase(), port: port);
}

class Instanzadresse {
  Instanzadresse._(this.schema, this.host, this.port, this.basispfad);

  /// `https`; `http` nur für die örtliche Testinstanz.
  final String schema;

  /// In Kleinbuchstaben; IPv6 ohne Klammern, ein internationaler Name nur in
  /// Punycode (`xn--…`).
  final String host;

  /// Immer gesetzt; 443 (bei http 80), wenn die Adresse keinen nennt.
  final int port;

  /// Leer bei Moodle auf der Wurzel, sonst `/<Ordner>[/<Ordner>…]`, nie mit
  /// „/“ am Ende.
  final String basispfad;

  /// What is wrong with [input] as the address a teacher enters for a login,
  /// in words for the teacher; null if [ausEingabe] accepts it. The login with
  /// password, the login in the browser and the login form all use this text,
  /// so the teacher reads the same message whichever path finds the problem.
  static String? inputProblem(String input) {
    if (ausEingabe(input) != null) return null;
    if (input.trim().isEmpty) {
      return 'Bitte die Moodle-Adresse eintragen, wie sie im Browser steht, '
          'zum Beispiel https://moodle.schule.example.';
    }
    return RegExp(r'^\s*https://', caseSensitive: false).hasMatch(input)
        ? 'Die Moodle-Adresse ist ungültig. Sie so eingeben, wie Moodle sie im Browser zeigt, '
            'zum Beispiel https://moodle.schule.example.'
        : 'Die Moodle-Adresse muss mit https:// beginnen.';
  }

  /// Liest eine Adresse, wie die Lehrkraft sie eingibt oder Moodle sie in
  /// `M.cfg.wwwroot` nennt. Query und Fragment zählen nicht, ein „/“ am Ende
  /// auch nicht. Null – keine Instanz –, wenn das Schema nicht https ist
  /// ([http] lässt für die Testinstanz auch http zu), der Rechner fehlt oder
  /// mit einem Punkt endet, eine Benutzerkennung dasteht (auch eine leere)
  /// oder der Pfad kein schlichter Ordnerpfad ist ([_ordner]): leere Segmente,
  /// Punktsegmente, Prozentkodierung, „\“ und Zeichen außerhalb von ASCII
  /// werden abgelehnt, nie aufgelöst.
  static Instanzadresse? ausEingabe(String eingabe, {bool http = false}) {
    final t = _zerlegen(eingabe.trim());
    if (t == null || t.schema == null || t.rechner == null) return null;
    final schema = t.schema!;
    if (schema != 'https' && !(http && schema == 'http')) return null;
    final rp = _rechnerUndPort(schema, t.rechner!);
    if (rp == null) return null;
    var pfad = t.pfad;
    if (pfad.endsWith('/')) pfad = pfad.substring(0, pfad.length - 1);
    if (pfad.isNotEmpty && !pfad.substring(1).split('/').every(_ordner.hasMatch)) return null;
    return Instanzadresse._(schema, rp.host, rp.port, pfad);
  }

  /// Liest die Adresse, die die Lehrkraft für die Anmeldung mit Passwort
  /// eingibt: wie [ausEingabe], dazu schneidet es Moodles feste Anmeldeadressen
  /// am Ende ab, genau eine, einmal: `/login/index.php`, sonst `/login` (nur als
  /// letztes Segment). Eine Adresse, die so schon bereinigt ist, bleibt, wie sie
  /// ist. Alles andere gilt als Basispfad, auch eine Seite wie `/my`: Die App
  /// rät keinen Ordner (E40). Nur für diese Eingabe; Moodles wwwroot und eine
  /// gespeicherte Instanzadresse liest [ausEingabe] unverändert.
  static Instanzadresse? ausAnmeldung(String eingabe, {bool http = false}) {
    final i = ausEingabe(eingabe, http: http);
    if (i == null) return null;
    for (final ende in _anmeldeEndungen) {
      if (i.basispfad.endsWith(ende)) {
        return Instanzadresse._(i.schema, i.host, i.port, i.basispfad.substring(0, i.basispfad.length - ende.length));
      }
    }
    return i;
  }

  static const _anmeldeEndungen = ['/login/index.php', '/login'];

  /// Die Instanzadresse als Uri: Schema, Rechner, Port nur, wenn er nicht der übliche
  /// ist, und Basispfad. Ohne Basispfad genau die Uri der App ohne Basispfad.
  Uri get wurzel => Uri(
        scheme: schema,
        host: host,
        port: port == (schema == 'https' ? 443 : 80) ? null : port,
        path: basispfad,
      );

  /// Für Meldungen an die Lehrkraft: die Instanzadresse als Text.
  String get anzeige => wurzel.toString();

  /// Schema, Rechner und Port ohne Basispfad, für Adressen ab der Wurzel des
  /// Rechners in Inhalten.
  String get _herkunft => Uri(scheme: schema, host: host, port: wurzel.hasPort ? port : null).toString();

  /// Die Adresse als Text, die für einen Moodle-Pfad (`/login/index.php?x=1`)
  /// hinausgeht: der Basispfad davor, sonst nichts verändert. Ein Pfad ohne
  /// „/“ am Anfang zählt ebenfalls ab der Instanzadresse. Eine ganze Adresse (mit
  /// Schema) bleibt, wie sie ist; über sie entscheidet die Prüfung vor dem
  /// Senden ([relativ]) wie über jede andere. Auch „..“ im Moodle-Pfad bleibt
  /// stehen. Deshalb muss jedes Ergebnis roh durch [relativ], bevor es
  /// geparst oder gesendet wird.
  String absolut(String moodlePfad) {
    if (_schema.hasMatch(moodlePfad)) return moodlePfad;
    return moodlePfad.startsWith('/') ? '$anzeige$moodlePfad' : '$anzeige/$moodlePfad';
  }

  /// Der Moodle-Pfad (Pfad und Query, roh wie in [adresse], ohne Fragment) einer
  /// ganzen Adresse, oder null, wenn sie fremd ist: anderes Schema, anderer
  /// Rechner oder Port, eine Benutzerkennung (auch leer), ein Pfad neben dem
  /// Basispfad (`/schule2` liegt nicht unter `/schule`), einer, der nicht in
  /// Normalform ist ([pfadInNormalform]), oder Zeichen, die in einer Adresse
  /// nicht stehen dürfen. Query und Fragment entscheiden nichts.
  String? relativ(String adresse) {
    final t = _zerlegen(adresse);
    if (t == null || t.schema != schema || t.rechner == null) return null;
    final rp = _rechnerUndPort(schema, t.rechner!);
    if (rp == null || rp.host != host || rp.port != port) return null;
    final pfad = t.pfad;
    if (!pfadInNormalform(pfad)) return null;
    final String rest;
    if (basispfad.isEmpty) {
      rest = pfad.isEmpty ? '/' : pfad;
    } else if (pfad == basispfad) {
      rest = '/';
    } else if (pfad.startsWith('$basispfad/')) {
      rest = pfad.substring(basispfad.length);
    } else {
      return null;
    }
    return t.query == null ? rest : '$rest?${t.query}';
  }

  /// Für eine Adresse in einer Seite oder einem Text (Link, Bild): wie
  /// [relativ], aber eine Adresse ohne Schema (`//rechner/…`) bekommt das
  /// Schema der Instanz und eine ab der Wurzel (`/schule/…`) ihre Herkunft.
  /// Alles andere ohne Rechner (`view.php`) zählt nicht als Adresse der
  /// Instanz: null.
  String? relativImInhalt(String adresse) {
    final t = _zerlegen(adresse);
    if (t == null) return null;
    if (t.schema != null) return relativ(adresse);
    if (t.rechner != null) return relativ('$schema:$adresse');
    if (t.pfad.startsWith('/')) return relativ('$_herkunft$adresse');
    return null;
  }

  /// Die Kandidaten für die wwwroot zu dieser eingegebenen Adresse: sie selbst,
  /// dann jeder übergeordnete Ordner bis zur Wurzel des Rechners. Welcher es
  /// ist, sagt Moodle selbst (`M.cfg.wwwroot`).
  Iterable<Instanzadresse> kandidaten() sync* {
    var pfad = basispfad;
    while (true) {
      yield Instanzadresse._(schema, host, port, pfad);
      if (pfad.isEmpty) return;
      pfad = pfad.substring(0, pfad.lastIndexOf('/'));
    }
  }

  /// Ob [eingabe] in dieser Instanzadresse liegt: gleiches Schema, gleicher Rechner
  /// und Port, und ihr Pfad ist der Basispfad oder liegt darunter
  /// (`/schule/login` liegt in `/schule`, `/schule2` nicht).
  bool umfasst(Instanzadresse eingabe) =>
      eingabe.schema == schema &&
      eingabe.host == host &&
      eingabe.port == port &&
      (basispfad.isEmpty || eingabe.basispfad == basispfad || eingabe.basispfad.startsWith('$basispfad/'));

  @override
  bool operator ==(Object other) =>
      other is Instanzadresse &&
      other.schema == schema &&
      other.host == host &&
      other.port == port &&
      other.basispfad == basispfad;

  @override
  int get hashCode => Object.hash(schema, host, port, basispfad);

  @override
  String toString() => anzeige;
}

final RegExp _skript = RegExp(r'<script\b[^>]*>(.*?)</script\s*>', caseSensitive: false, dotAll: true);
final RegExp _mcfg = RegExp(r'M\.cfg\s*=\s*\{');
final RegExp _wwwrootSchluessel = RegExp(r'"wwwroot"\s*:');

/// Die wwwroot, die eine Moodle-Seite in `M.cfg` nennt
/// (`<script>M.cfg = {"wwwroot":"https:\/\/…",…};</script>`), oder null.
/// Mehrdeutig heißt abgelehnt:
///
///  - Gezählt wird nur im Inhalt von `<script>`-Elementen; Text der Seite
///    außerhalb davon ist kein Treffer und zählt nicht mit.
///  - Es gibt genau einen Block `M.cfg = {…}` und in allen Skripten genau eine
///    Angabe `"wwwroot":`, und die steht in diesem Block. Ein früheres oder
///    späteres zweites Vorkommen kann so die Bestätigung nicht täuschen.
///  - Der Block wird als JSON gelesen (Moodle schreibt ihn mit json_encode),
///    nicht per Muster herausgeschnitten. Weil jsonDecode doppelte Schlüssel
///    stillschweigend mit dem letzten Wert überschreibt, liest
///    [_schluesselEindeutig] die Schlüssel selbst: Jeder doppelte Schlüssel
///    nach Dekodierung, in jedem Objekt des Blocks, macht ihn ungültig – auch
///    „\u0077wwroot“ neben „wwwroot“.
///  - Ein Schlüssel, der dekodiert „wwwroot“ ergibt, muss auch roh so
///    dastehen. Ein maskierter wie „\u0077wwroot“ gilt nie, auch allein nicht:
///    json_encode maskiert keine ASCII-Buchstaben, Moodle schreibt ihn so
///    also nie, und die Zählung der rohen Angabe sähe ihn nicht.
///
/// Den Wert liest danach [Instanzadresse.ausEingabe] nach denselben Regeln wie
/// eine Eingabe.
///
/// Bedrohungsmodell: Die Erkennung beruht auf Mustern, sie ist kein Leser für
/// HTML oder JavaScript. Steht neben dem echten Block ein weiteres Vorkommen
/// (HTML-Kommentar, `<textarea>`, JS-Kommentar oder JS-Zeichenkette), ist die
/// Seite mehrdeutig, und das Ergebnis ist null. Für eine Seite ganz ohne echten
/// Block gibt es keine Garantie: Wer sie ausliefert, beherrscht ohnehin die
/// eingegebene Adresse. Deshalb wird der Wert beim Anschließen zusätzlich mit
/// der Eingabe abgeglichen (E40).
String? wwwrootIn(String html) {
  final skripte = _skript.allMatches(html).map((m) => m[1]!).toList();
  final bloecke = [
    for (final s in skripte)
      for (final m in _mcfg.allMatches(s)) (skript: s, anfang: m.end - 1),
  ];
  if (bloecke.length != 1) return null;
  final angaben = skripte.fold<int>(0, (n, s) => n + _wwwrootSchluessel.allMatches(s).length);
  if (angaben != 1) return null;
  final block = bloecke.single;
  final ende = _objektEnde(block.skript, block.anfang);
  if (ende == null) return null;
  final text = block.skript.substring(block.anfang, ende);
  if (_wwwrootSchluessel.allMatches(text).length != 1) return null;
  final Object? cfg;
  try {
    cfg = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (cfg is! Map || !_schluesselEindeutig(text)) return null;
  final wert = cfg['wwwroot'];
  return wert is String && wert.isNotEmpty ? wert : null;
}

/// Das Ende (exklusiv) des JSON-Objekts, das bei [anfang] mit „{“ beginnt;
/// Klammern in Zeichenketten zählen nicht. Null, wenn es nicht endet.
int? _objektEnde(String text, int anfang) {
  var tiefe = 0;
  var inText = false;
  for (var i = anfang; i < text.length; i++) {
    final c = text[i];
    if (inText) {
      if (c == r'\') {
        i++;
      } else if (c == '"') {
        inText = false;
      }
    } else if (c == '"') {
      inText = true;
    } else if (c == '{') {
      tiefe++;
    } else if (c == '}') {
      tiefe--;
      if (tiefe == 0) return i + 1;
    }
  }
  return null;
}

/// Ob in jedem Objekt des (gültigen) JSON-Texts [json] jeder Schlüssel nach
/// Dekodierung nur einmal vorkommt und ein Schlüssel „wwwroot“ roh
/// unmaskiert dasteht. Ein Schlüssel ist eine Zeichenkette in einem Objekt,
/// auf die ein „:“ folgt; der Text ist schon von jsonDecode als gültig
/// bestätigt.
bool _schluesselEindeutig(String json) {
  final stapel = <Set<String>?>[]; // je Ebene: Schlüssel des Objekts, null bei Liste
  var i = 0;
  while (i < json.length) {
    final c = json[i];
    if (c == '{') {
      stapel.add(<String>{});
    } else if (c == '[') {
      stapel.add(null);
    } else if (c == '}' || c == ']') {
      stapel.removeLast();
    } else if (c == '"') {
      var j = i + 1;
      while (json[j] != '"') {
        j += json[j] == r'\' ? 2 : 1;
      }
      final roh = json.substring(i + 1, j);
      var k = j + 1;
      while (k < json.length && ' \t\r\n'.contains(json[k])) {
        k++;
      }
      final schluessel = stapel.isNotEmpty ? stapel.last : null;
      if (k < json.length && json[k] == ':' && schluessel != null) {
        final name = jsonDecode('"$roh"') as String;
        if (!schluessel.add(name)) return false;
        if (name == 'wwwroot' && roh != 'wwwroot') return false;
      }
      i = j;
    }
    i++;
  }
  return true;
}
