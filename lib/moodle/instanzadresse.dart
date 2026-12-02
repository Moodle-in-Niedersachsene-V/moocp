// Die Adresse einer Moodle-Instanz: ihre wwwroot (E40).
//
// Moodle liegt nicht immer auf der Wurzel seines Rechners; die wwwroot kann
// einen Basispfad tragen (https://moodle.schule.example/schule). Innerhalb der
// App bleibt jeder Pfad ein Moodle-Pfad („/login/index.php“), so wie Moodle
// seine Skripte nennt; Sperrliste, Positivliste, Browserliste und die
// Zusatzadressen der Plugins behalten so ihre Bedeutung. Nur diese Klasse
// übersetzt:
//
//  - hinaus: [Instanzadresse.absolut] setzt den Basispfad vor einen
//    Moodle-Pfad;
//  - herein: [Instanzadresse.relativText] (für Adressen als Text: Umleitung,
//    Link, Formularziel, Stylesheet, Anfrage des Browsers für
//    Bildschirmfotos), [Instanzadresse.relativImInhalt] (Links und Bilder in
//    Inhalten) und [Instanzadresse.relativ] (für Uri-Objekte, die die App
//    selbst gebaut hat) bilden auf einen Moodle-Pfad ab oder liefern null.
//    Null heißt fremd, und fremd heißt gesperrt: Ein Aufrufer liest die
//    Adresse dann nie anders.
//
// Eingehende Adressen kommen als Text herein, weil Darts Uri.parse selbst
// normalisiert: „%2E%2E“ wird zu „..“ und dann aufgelöst, „\“ wird zu „/“.
// Die Prüfung auf Normalform (normalform.dart) muss deshalb den rohen Text
// sehen; was sie ablehnt, wird nie bereinigt weiterverwendet.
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
final RegExp _schema = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:');

/// Der rohe Pfad von [text], bevor Uri.parse ihn anfasst: ohne Schema und
/// Rechner, ohne Query und Fragment. Null, wenn vor Query oder Fragment ein
/// Backslash oder ein Steuer- oder Leerzeichen steht: Browser und Server lesen
/// „\“ wie „/“, die Adresse wäre nicht eindeutig.
String? _rohPfad(String text) {
  final ende = text.indexOf(RegExp('[?#]'));
  final vorn = ende < 0 ? text : text.substring(0, ende);
  if (vorn.contains(r'\') || vorn.contains(RegExp(r'[\x00-\x20\x7f]'))) return null;
  var rest = vorn;
  final s = _schema.firstMatch(rest);
  if (s != null) rest = rest.substring(s.end);
  if (rest.startsWith('//')) {
    final schraeg = rest.indexOf('/', 2);
    return schraeg < 0 ? '' : rest.substring(schraeg);
  }
  return rest;
}

class Instanzadresse {
  Instanzadresse._(this.schema, this.host, this.port, this.basispfad);

  /// `https`; `http` nur für die örtliche Testinstanz.
  final String schema;

  /// In Kleinbuchstaben.
  final String host;

  /// Immer gesetzt; 443 (bei http 80), wenn die Adresse keinen nennt.
  final int port;

  /// Leer bei Moodle auf der Wurzel, sonst `/<Ordner>[/<Ordner>…]`, nie mit
  /// „/“ am Ende.
  final String basispfad;

  /// Liest eine Adresse, wie die Lehrkraft sie eingibt oder Moodle sie in
  /// `M.cfg.wwwroot` nennt. Query und Fragment zählen nicht, ein „/“ am Ende
  /// auch nicht. Null – keine Instanz –, wenn das Schema nicht https ist
  /// ([http] lässt für die Testinstanz auch http zu), der Rechner fehlt, eine
  /// Benutzerkennung dasteht oder der Pfad kein schlichter Ordnerpfad ist
  /// ([_ordner]): leere Segmente, Punktsegmente, Prozentkodierung und „\“
  /// werden abgelehnt, nie aufgelöst.
  static Instanzadresse? ausEingabe(String eingabe, {bool http = false}) {
    final text = eingabe.trim();
    final roh = _rohPfad(text);
    if (roh == null) return null;
    final s = _schema.firstMatch(text);
    if (s == null) return null;
    final schema = text.substring(0, s.end - 1).toLowerCase();
    if (schema != 'https' && !(http && schema == 'http')) return null;
    final nachSchema = text.substring(s.end);
    if (!nachSchema.startsWith('//')) return null;
    final rechnerEnde = nachSchema.indexOf(RegExp('[/?#]'), 2);
    final rechner = rechnerEnde < 0 ? nachSchema.substring(2) : nachSchema.substring(2, rechnerEnde);
    if (rechner.contains('@')) return null;

    var pfad = roh;
    if (pfad.endsWith('/')) pfad = pfad.substring(0, pfad.length - 1);
    if (pfad.isNotEmpty) {
      if (!pfad.startsWith('/')) return null;
      if (!pfad.substring(1).split('/').every(_ordner.hasMatch)) return null;
    }

    final Uri u;
    try {
      u = Uri.parse(text);
    } on FormatException {
      return null;
    }
    if (u.host.isEmpty || u.userInfo.isNotEmpty) return null;
    if (u.port <= 0 || u.port > 65535) return null;
    return Instanzadresse._(schema, u.host.toLowerCase(), u.port, pfad);
  }

  /// Die wwwroot als Uri: Schema, Rechner, Port nur, wenn er nicht der übliche
  /// ist, und Basispfad. Ohne Basispfad genau die Uri der App ohne Basispfad.
  Uri get wurzel => Uri(
        scheme: schema,
        host: host,
        port: port == (schema == 'https' ? 443 : 80) ? null : port,
        path: basispfad,
      );

  /// Für Meldungen an die Lehrkraft: die wwwroot als Text.
  String get anzeige => wurzel.toString();

  /// Die Adresse, die für einen Moodle-Pfad (`/login/index.php?x=1`) hinausgeht.
  /// Ein Pfad ohne „/“ am Anfang zählt ebenfalls ab der wwwroot. Eine ganze
  /// Adresse (mit Schema) bleibt, wie sie ist; über sie entscheidet die Prüfung
  /// vor dem Senden ([relativ]) wie über jede andere.
  Uri absolut(String moodlePfad) {
    final u = Uri.parse(moodlePfad);
    if (u.hasScheme) return u;
    final pfad = moodlePfad.startsWith('/') ? moodlePfad : '/$moodlePfad';
    return Uri.parse('$anzeige$pfad');
  }

  /// Der Moodle-Pfad (Pfad und Query, ohne Schema, Rechner und Fragment) einer
  /// Uri, die die App selbst gebaut hat, oder null, wenn sie fremd ist: anderes
  /// Schema, anderer Rechner oder Port, Benutzerkennung, ein Pfad neben dem
  /// Basispfad (`/schule2` liegt nicht unter `/schule`) oder einer, der nicht
  /// in Normalform ist ([pfadInNormalform]). Eine Adresse, die als Text
  /// hereinkommt, geht über [relativText]: Uri.parse hat sonst schon
  /// normalisiert, was abgelehnt gehört.
  Uri? relativ(Uri eingehend) {
    if (eingehend.scheme.toLowerCase() != schema) return null;
    if (eingehend.host.toLowerCase() != host || eingehend.port != port) return null;
    if (eingehend.userInfo.isNotEmpty) return null;
    final pfad = eingehend.path;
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
    return Uri(path: rest, query: eingehend.hasQuery ? eingehend.query : null);
  }

  /// Wie [relativ] für eine ganze Adresse als Text (Umleitung, Formularziel,
  /// Anfrage des Browsers): Der rohe Pfad wird geprüft, bevor Uri.parse ihn
  /// anfasst. Null auch, wenn der Text keine ganze Adresse ist.
  Uri? relativText(String adresse) {
    final roh = _rohPfad(adresse);
    if (roh == null || !pfadInNormalform(roh)) return null;
    final Uri u;
    try {
      u = Uri.parse(adresse);
    } on FormatException {
      return null;
    }
    if (!u.hasScheme || !u.hasAuthority) return null;
    return relativ(u);
  }

  /// Für eine Adresse in einer Seite oder einem Text (Link, Bild): wie
  /// [relativText], aber eine Adresse ohne Schema (`//rechner/…`) bekommt das
  /// Schema der Instanz und eine ab der Wurzel (`/schule/…`) ihre Herkunft.
  /// Alles andere ohne Rechner (`view.php`) zählt nicht als Adresse der
  /// Instanz: null.
  Uri? relativImInhalt(String adresse) {
    final roh = _rohPfad(adresse);
    if (roh == null || !pfadInNormalform(roh)) return null;
    final Uri u;
    try {
      u = Uri.parse(adresse);
    } on FormatException {
      return null;
    }
    final Uri ganz;
    if (u.hasScheme) {
      ganz = u;
    } else if (u.hasAuthority) {
      ganz = u.replace(scheme: schema);
    } else if (roh.startsWith('/')) {
      ganz = Uri(scheme: schema, host: host, port: port, path: u.path, query: u.hasQuery ? u.query : null);
    } else {
      return null;
    }
    return relativ(ganz);
  }

  /// [relativ] als Text mit Query, wie die Lese- und Schreibmethoden ihn
  /// nehmen; null, wenn fremd.
  String? pfadMitQuery(Uri eingehend) {
    final r = relativ(eingehend);
    if (r == null) return null;
    return r.hasQuery ? '${r.path}?${r.query}' : r.path;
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

  /// Ob [eingabe] in dieser wwwroot liegt: gleiches Schema, gleicher Rechner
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

/// Die wwwroot, die eine Moodle-Seite in `M.cfg` nennt
/// (`"wwwroot":"https:\/\/…"`), oder null, wenn die Seite kein `M.cfg` hat
/// oder der Wert nicht lesbar ist. Nur das erste `M.cfg` zählt. Gelesen wird
/// der Wert danach mit [Instanzadresse.ausEingabe], nach denselben Regeln wie
/// eine Eingabe.
String? wwwrootIn(String html) {
  final cfg = html.indexOf(RegExp(r'M\.cfg\s*=\s*\{'));
  if (cfg < 0) return null;
  final m = RegExp(r'"wwwroot"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(html.substring(cfg));
  if (m == null) return null;
  try {
    final wert = jsonDecode('"${m.group(1)}"');
    return wert is String && wert.isNotEmpty ? wert : null;
  } on FormatException {
    return null;
  }
}
