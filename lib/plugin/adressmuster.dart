// Adressmuster der Zusatzadressen eines Plugins (E36) und die Bereiche der
// Moodle-Instanz, die für jedes Plugin gesperrt bleiben.
//
// Ein Muster ist ein Pfad, der mit „/" beginnt, mit „*" als einzigem
// Platzhalter (beliebige Zeichen, auch „/" und nichts). Es ist kein regulärer
// Ausdruck und sagt nichts über Parameter. Gegen ein Muster gehalten wird der
// NORMALISIERTE Pfad einer Anfrage ([pfadNormalisieren]): ohne
// Prozentkodierung, „//", „.", „..". Wer ein Muster mit einer Adresse
// vergleicht, muss sie vorher so normalisieren; sonst käme „/mod/../admin/x"
// an einem Muster „/mod/*" vorbei in den Adminbereich.
//
// Die Sperre prüft hier nicht Adressen, sondern Muster: Ein Muster, das einen
// gesperrten Bereich treffen KANN, hält das Plugin vom Laden ab
// ([sperrbereichBeruehrt]). Das ist strenger als nötig und mit Absicht so:
// „/*" oder „/a*" sind Freibriefe, auch wenn sie „nur" Pfade nennen.

/// Ein Bereich der Moodle-Instanz, den kein Plugin erreicht: Anmeldung,
/// Anmeldeverfahren, Web-Services, Zugangsschlüssel und Seiten zu Passwort und
/// Zugangsdaten – auch innerhalb des Adminbereichs (E36, E42). Die Liste ist
/// fest; sie gilt vor jeder Zusatzadresse.
class Sperrbereich {
  const Sperrbereich(this.name, this.pfad);

  /// Der Name für die Meldung an die Lehrkraft.
  final String name;

  /// Der Pfad in Kleinbuchstaben. Mit „/" am Ende ein Verzeichnis, dessen
  /// ganzer Inhalt und dessen Name selbst („/login") gesperrt sind; ohne eine
  /// einzelne Seite samt allem, was dahinter steht (Pfadzusatz).
  final String pfad;

  bool get verzeichnis => pfad.endsWith('/');

  /// Der Name des Verzeichnisses ohne „/" am Ende: Auch die Adresse „/login"
  /// führt (über eine Umleitung) hinein.
  String get ohneSchluss => verzeichnis ? pfad.substring(0, pfad.length - 1) : pfad;
}

/// Der Adminbereich (`/admin/`): Seit Schnittstelle v2 (E42) über angemeldete
/// Zusatzadressen erreichbar (außer den gesperrten Bereichen darunter), aber
/// bei Zustimmung hervorgehoben und beim Schreiben immer mit Rückfrage.
const Sperrbereich _adminbereich = Sperrbereich('Adminbereich', '/admin/');

const List<Sperrbereich> sperrbereiche = [
  Sperrbereich('Anmeldung', '/login/'),
  Sperrbereich('Anmeldeverfahren', '/auth/'),
  Sperrbereich('Web-Services', '/webservice/'),
  Sperrbereich('Seite für Zugangsschlüssel', '/user/managetoken.php'),
  Sperrbereich('Konto- und Passwortbearbeitung', '/user/editadvanced.php'),
  Sperrbereich('Web-Services im Adminbereich', '/admin/webservice/'),
  Sperrbereich('Anmeldeverfahren im Adminbereich', '/admin/auth.php'),
  Sperrbereich('OAuth2-Anmeldung im Adminbereich', '/admin/oauth2callback.php'),
  Sperrbereich('OAuth2-Dienste im Adminbereich', '/admin/tool/oauth2/'),
  Sperrbereich('Multi-Faktor-Authentifizierung im Adminbereich', '/admin/tool/mfa/'),
  Sperrbereich('Moodle-App-Anmeldung im Adminbereich', '/admin/tool/mobile/'),
  Sperrbereich('Nutzerimport im Adminbereich', '/admin/tool/uploaduser/'),
  Sperrbereich('Passwortwechsel erzwingen im Adminbereich', '/admin/user/user_bulk_forcepasswordchange.php'),
  Sperrbereich('Einstellungssuche im Adminbereich', '/admin/search.php'),
  Sperrbereich('Einstellungskategorien im Adminbereich', '/admin/category.php'),
  Sperrbereich('Upgrade-Einstellungen im Adminbereich', '/admin/upgradesettings.php'),
];

class Adressmuster {
  const Adressmuster._(this.text);

  /// Das Muster, wie es in der Beschreibungsdatei steht.
  final String text;

  /// Prüft [text] und liefert das Muster; wirft [FormatException] mit dem
  /// Grund auf Deutsch. Der Grund nennt nie den Inhalt des Musters.
  factory Adressmuster.parsen(String text) {
    if (text.isEmpty) throw const FormatException('Das Muster ist leer.');
    final stufen = _stufen(text);
    if (stufen.any(_hatSteuerzeichen)) {
      throw const FormatException('Das Muster enthält ein Steuerzeichen.');
    }
    if (text.contains('?') || text.contains('#')) {
      throw const FormatException(
        'Ein Muster nennt nur den Pfad; Parameter („?“) und Anker („#“) gehören nicht hinein.',
      );
    }
    if (!text.startsWith('/')) {
      throw const FormatException(
        'Ein Muster beginnt mit „/“: Es nennt nur den Pfad, ohne Schema und Rechnernamen.',
      );
    }
    if (text.startsWith('//')) {
      throw const FormatException('Ein Muster nennt keinen Rechnernamen („//“ am Anfang).');
    }
    if (stufen.any((s) => s.contains('..'))) {
      throw const FormatException('Ein Muster enthält „..“.');
    }
    return Adressmuster._(text);
  }

  /// Ob der (normalisierte, [pfadNormalisieren]) Pfad zum Muster passt. Groß-
  /// und Kleinschreibung zählt: Moodle-Server unterscheiden sie meist, und ein
  /// Muster, das zu viel träfe, wäre das größere Übel.
  bool passt(String pfad) => _gleitend(text, pfad);

  @override
  String toString() => text;
}

/// Der gesperrte Bereich, den [muster] treffen kann; null, wenn keiner. Ein
/// Muster trifft einen Bereich, wenn irgendein Pfad in ihm zum Muster passt.
/// Dazu wird das Muster so gelesen, wie es ein Server läse: Prozentkodierung
/// aufgelöst (auch doppelte), „\" als „/", „//" und „.“ gefaltet, Groß- und
/// Kleinschreibung gleichgesetzt.
Sperrbereich? sperrbereichBeruehrt(Adressmuster muster) {
  for (final stufe in _stufen(muster.text)) {
    final p = _falten(stufe).toLowerCase();
    for (final bereich in sperrbereiche) {
      if (_kannBeginnenMit(p, bereich.pfad)) return bereich;
      if (bereich.verzeichnis && _gleitend(p, bereich.ohneSchluss)) return bereich;
    }
  }
  return null;
}

/// Der gesperrte Bereich, in dem die Adresse liegt; null, wenn keiner. Der
/// Pfad wird vorher normalisiert und kleingeschrieben.
Sperrbereich? sperrbereichDerAdresse(String pfad) {
  final p = pfadNormalisieren(pfad).toLowerCase();
  for (final bereich in sperrbereiche) {
    if (p.startsWith(bereich.pfad)) return bereich;
    if (bereich.verzeichnis && p == bereich.ohneSchluss) return bereich;
  }
  return null;
}

/// Ob [muster] Adressen im Adminbereich (`/admin/` oder `/admin`) treffen kann
/// (E42). Prüft wie [sperrbereichBeruehrt] alle Dekodierstufen, gefaltet und
/// ohne Rücksicht auf Groß- und Kleinschreibung.
bool istAdminMuster(Adressmuster muster) {
  for (final stufe in _stufen(muster.text)) {
    final p = _falten(stufe).toLowerCase();
    if (_kannBeginnenMit(p, _adminbereich.pfad)) return true;
    if (_gleitend(p, _adminbereich.ohneSchluss)) return true;
  }
  return false;
}

/// Ob der normalisierte Pfad [pfad] im Adminbereich (`/admin/` oder `/admin`)
/// liegt (E42), ohne Rücksicht auf Groß- und Kleinschreibung.
bool istAdminPfad(String pfad) {
  final p = pfadNormalisieren(pfad).toLowerCase();
  return p.startsWith(_adminbereich.pfad) || p == _adminbereich.ohneSchluss;
}

/// Ob [uri] auf `/admin/settings.php` zeigt und dort wegen fehlender oder
/// gesperrter `section` (Query oder [felder]) für jedes Plugin gesperrt ist
/// (E42, A2). Liefert den Bereichsnamen für die Sperrmeldung (ohne
/// Parameterwerte) oder null, wenn erlaubt.
///
/// Gesperrt sind Bereiche, die Zugangsdaten, Passwörter, Tokens oder
/// Anmeldeverfahren tragen: `auth*` (z. B. `authsettingldap`, `authsettingdb`),
/// `manageauths`, `externalservices`, `webservice*`, `mobile*`,
/// `outgoingmailconfig` (SMTP-Zugangsdaten), `managemfa`, `mfa*`, `factor_*`.
/// Ohne `section` wird ebenfalls abgelehnt, weil ohne `section` nicht
/// unterscheidbar ist, welcher Bereich angezeigt oder gespeichert wird.
/// Nicht gesperrt ist `sitepolicies`: Sie enthält nur Passwortrichtlinien und
/// allgemeine Sicherheitsregeln, keine gespeicherten Passwörter oder Tokens.
String? adminSettingsGesperrt(Uri uri, {Iterable<MapEntry<String, String>>? felder}) {
  final p = pfadNormalisieren(uri.path).toLowerCase();
  if (p != '/admin/settings.php' && !p.startsWith('/admin/settings.php/')) return null;
  final sections = <String>[];
  if (uri.hasQuery) {
    for (final teil in uri.query.split('&')) {
      final gleich = teil.indexOf('=');
      final name = gleich < 0 ? teil : teil.substring(0, gleich);
      final wert = gleich < 0 ? '' : teil.substring(gleich + 1);
      if (_istSectionName(name)) {
        sections.add(_normalisierterWert(wert));
      }
    }
  }
  if (felder != null) {
    for (final f in felder) {
      if (_istSectionName(f.key)) {
        sections.add(_normalisierterWert(f.value));
      }
    }
  }
  if (sections.isEmpty || sections.any((s) => s.isEmpty)) {
    return 'Einstellungen im Adminbereich ohne section';
  }
  if (sections.any(_gesperrteAdminSection)) {
    return 'Einstellungen im Adminbereich (Zugangsdaten)';
  }
  return null;
}

bool _istSectionName(String name) =>
    prozentAufgeloest(name.replaceAll('+', ' ')).trim().toLowerCase().split('[').first == 'section';

String _normalisierterWert(String wert) => prozentAufgeloest(wert.replaceAll('+', ' ')).trim().toLowerCase();

bool _gesperrteAdminSection(String s) =>
    s.startsWith('auth') ||
    s == 'manageauths' ||
    s == 'externalservices' ||
    s.startsWith('webservice') ||
    s.startsWith('mobile') ||
    s == 'outgoingmailconfig' ||
    s == 'managemfa' ||
    s.startsWith('mfa') ||
    s.startsWith('factor_');

/// Der Pfad einer Adresse, wie ein Server ihn verstünde: Prozentkodierung
/// aufgelöst (so oft, bis nichts mehr zu lösen ist), „\" als „/", doppelte
/// Schrägstriche und „." entfernt, „.." aufgelöst (nie über die Wurzel
/// hinaus). Ein „/" am Ende bleibt.
String pfadNormalisieren(String pfad) => _falten(_stufen(pfad).last);

/// Der Text mit aufgelöster Prozentkodierung, so oft, bis nichts mehr zu
/// lösen ist (wie in [pfadNormalisieren]), sonst unverändert.
String prozentAufgeloest(String text) => _stufen(text).last;

/// Der Text nach jeder Runde Prozentdekodierung, der erste unverändert. Eine
/// Kodierung wird mehrfach aufgelöst, weil „%252e" nach der ersten Runde
/// „%2e" und nach der zweiten „." ist; ein Muster, das dahinter etwas
/// versteckt, soll nicht vorbeikommen.
List<String> _stufen(String text) {
  final ergebnis = [text];
  for (var i = 0; i < 5; i++) {
    final neu = ergebnis.last.replaceAllMapped(
      RegExp('%([0-9a-fA-F]{2})'),
      (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)),
    );
    if (neu == ergebnis.last) break;
    ergebnis.add(neu);
  }
  return ergebnis;
}

bool _hatSteuerzeichen(String s) => s.codeUnits.any((c) => c < 0x20 || c == 0x7f);

/// „\" als „/", doppelte Schrägstriche und „." entfernen, „.." auflösen.
/// „*" ist hier ein gewöhnliches Zeichen, damit sich auch Muster falten lassen.
String _falten(String pfad) {
  final segmente = <String>[];
  for (final s in pfad.replaceAll(r'\', '/').split('/')) {
    if (s.isEmpty || s == '.') continue;
    if (s == '..') {
      if (segmente.isNotEmpty) segmente.removeLast();
      continue;
    }
    segmente.add(s);
  }
  final ende = pfad.endsWith('/') || pfad.endsWith(r'\') || pfad.endsWith('/.') || pfad.endsWith('/..');
  final ergebnis = '/${segmente.join('/')}';
  return ende && segmente.isNotEmpty ? '$ergebnis/' : ergebnis;
}

/// Ob ein Pfad, der mit [anfang] beginnt, zum Muster [p] passen kann. [p]
/// bestimmt den Anfang des Pfads Zeichen für Zeichen, bis ein „*" kommt: Von
/// da an kann es alles liefern, auch den Rest von [anfang].
bool _kannBeginnenMit(String p, String anfang) {
  for (var i = 0; i < anfang.length; i++) {
    if (i >= p.length) return false;
    if (p[i] == '*') return true;
    if (p[i] != anfang[i]) return false;
  }
  return true;
}

/// Der Abgleich von Muster und Text mit „*" als einzigem Platzhalter. Er merkt
/// sich nur den letzten Stern und dehnt ihn bei einem Fehlschlag aus, statt
/// alle Möglichkeiten durchzuprobieren; so braucht er höchstens Länge des
/// Musters mal Länge des Textes Schritte, auch bei Mustern mit vielen Sternen.
bool _gleitend(String muster, String text) {
  var m = 0;
  var t = 0;
  var stern = -1;
  var weiter = 0;
  while (t < text.length) {
    if (m < muster.length && muster[m] == '*') {
      stern = m++;
      weiter = t;
    } else if (m < muster.length && muster[m] == text[t]) {
      m++;
      t++;
    } else if (stern >= 0) {
      m = stern + 1;
      t = ++weiter;
    } else {
      return false;
    }
  }
  while (m < muster.length && muster[m] == '*') {
    m++;
  }
  return m == muster.length;
}
