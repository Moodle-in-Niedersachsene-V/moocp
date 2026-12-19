// Was mit einer Anfrage des Browsers der Bildschirmfotos geschieht: Die App
// beantwortet sie selbst, sperrt sie oder lässt den Browser sie stellen. Hier
// steht keine Fernsteuerung und kein Protokoll eines Browsers: Ein Adapter
// (browser_adapter.dart) übersetzt seine Ereignisse in eine [BrowserAnfrage]
// und die [BrowserEntscheidung] zurück. So gilt der Schutz (A1) für jeden
// Browser gleich und lässt sich ohne Browser als Tabelle prüfen.
//
// Welche Adressen erlaubt sind, entscheidet allein browserliste.dart; Anfragen
// an Moodle stellt die App über [BrowserHolen] (MoodleZugang.fuerBrowser, mit
// Sperrliste und Protokoll). Fail closed: Was die App nicht prüfen kann (der
// Inhalt einer Anfrage, den der Browser nicht nennt), wird gesperrt.

import 'dart:typed_data';

import '../protokoll.dart';
import 'browserliste.dart';
import 'instanzadresse.dart';
import 'moodle_zugang.dart';
import 'sperrliste.dart';

/// Art dessen, was der Browser laden will.
enum RessourcenArt {
  /// Eine Seite, auch die eines eingebetteten Rahmens.
  dokument('Document'),
  stylesheet('Stylesheet'),
  bild('Image'),
  schrift('Font'),
  medium('Media'),

  /// Skripte, Hintergrundabfragen und alles Übrige.
  sonstiges('Other');

  const RessourcenArt(this.listenName);

  /// Der Name, den [veraendertBild] kennt.
  final String listenName;
}

/// Der Inhalt, den eine Anfrage mitschickt.
sealed class BrowserRumpf {
  const BrowserRumpf();
}

/// Die Anfrage hat keinen Inhalt.
final class KeinRumpf extends BrowserRumpf {
  const KeinRumpf();
}

final class RumpfText extends BrowserRumpf {
  const RumpfText(this.text);
  final String text;
}

/// Die Anfrage hat Inhalt, aber der Browser nennt ihn nicht.
final class RumpfUnbekannt extends BrowserRumpf {
  const RumpfUnbekannt();
}

/// Eine Anfrage, die der Browser stellen will und die er anhält.
class BrowserAnfrage {
  const BrowserAnfrage({
    required this.methode,
    required this.adresse,
    required this.art,
    this.rumpf = const KeinRumpf(),
  });

  final String methode;

  /// Roh, wie der Browser sie nennt: nie erst durch Uri.parse
  /// (instanzadresse.dart).
  final String adresse;
  final RessourcenArt art;
  final BrowserRumpf rumpf;
}

/// Eine Zeile für das Protokoll der App.
typedef ProtokollZeile = ({Art art, String text});

/// Was mit einer Anfrage geschieht, dazu die Zeilen fürs Protokoll und, wenn
/// etwas im Bild fehlen kann, der Befund für Freigabe und Antwort.
sealed class BrowserEntscheidung {
  const BrowserEntscheidung({this.zeilen = const [], this.befund});
  final List<ProtokollZeile> zeilen;
  final String? befund;
}

/// Die App hat den Inhalt selbst geholt; der Browser bekommt nur ihn.
final class Beantworten extends BrowserEntscheidung {
  const Beantworten({
    required this.status,
    required this.kopfzeilen,
    required this.inhalt,
    super.zeilen,
  });

  final int status;
  final List<(String, String)> kopfzeilen;
  final Uint8List inhalt;
}

/// Der Browser bekommt nichts.
final class Sperren extends BrowserEntscheidung {
  const Sperren({this.gescheitert = false, super.zeilen, super.befund});

  /// true: Die Anfrage war erlaubt, ließ sich aber nicht erfüllen.
  final bool gescheitert;
}

/// Der Browser stellt die Anfrage selbst (eingebettete Daten, MathJax vom
/// fremden Rechner).
final class Durchlassen extends BrowserEntscheidung {
  const Durchlassen({super.zeilen});
}

/// Die Anfrage des Browsers an Moodle über die App ([MoodleZugang.fuerBrowser]):
/// die Adresse roh als Text, wie der Browser sie nennt.
typedef BrowserHolen = Future<Antwort> Function(
  String methode,
  String adresse, {
  required Set<String> seiten,
  String? rumpf,
  bool dokument,
});

/// Der Grund, wenn der Browser den Inhalt einer Anfrage nicht nennt.
const rumpfUnbekannt = 'Inhalt der Anfrage unbekannt';

/// Wer über die angehaltenen Anfragen eines Browsers entscheidet.
abstract interface class AnfrageEntscheider {
  /// Wirft, wenn sich eine erlaubte Anfrage nicht erfüllen lässt; dann gilt
  /// [gescheitert].
  Future<BrowserEntscheidung> entscheiden(BrowserAnfrage anfrage);

  /// Was mit einer Anfrage geschieht, deren Entscheidung oder Antwort mit
  /// [fehler] gescheitert ist.
  BrowserEntscheidung gescheitert(BrowserAnfrage anfrage, Object fehler);
}

/// Entscheidet für eine Aufnahme der Seite mit dem Moodle-Pfad [seite] und
/// zählt mit, was geschah.
class Aufnahmeentscheider implements AnfrageEntscheider {
  Aufnahmeentscheider({
    required this.instanz,
    required this.holen,
    required String seite,
    this.mathjaxErlauben,
  }) : _seiten = {seite};

  /// Wird gerufen, sobald die Seite verrät, wo MathJax liegt, mit dem Ziel
  /// (`rechner:port`, [mathjaxZiel]): Der Browser darf es dann über die App
  /// erreichen (netzsperre.dart). Vor der Antwort auf die Seite, also vor der
  /// ersten Anfrage nach MathJax.
  final void Function(String ziel)? mathjaxErlauben;

  final Instanzadresse instanz;
  final BrowserHolen holen;

  /// Als Seite nur die aufgenommene und ihre Umleitungen, als Moodle-Pfade
  /// (browserliste.dart).
  final Set<String> _seiten;

  /// Wo MathJax liegt, aus der ersten Seite; erst danach darf der Browser es
  /// selbst laden.
  String? _mathjax;

  /// Anfragen, die die App beantwortet hat, und die, die der Browser selbst
  /// stellen durfte (ohne eingebettete Daten).
  int ueberApp = 0, direkt = 0;

  /// Nicht Geladenes, das das Bild verändern kann.
  final befunde = <String>[];

  @override
  Future<BrowserEntscheidung> entscheiden(BrowserAnfrage anfrage) async {
    final BrowserAnfrage(:methode, adresse: url, :art) = anfrage;
    final dokument = art == RessourcenArt.dokument;
    final rumpf = switch (anfrage.rumpf) {
      RumpfText(:final text) => text,
      _ => null,
    };
    var (weg, grund) = browserPruefen(
      methode,
      url,
      instanz: instanz,
      seiten: _seiten,
      dokument: dokument,
      rumpf: rumpf,
      mathjax: _mathjax,
    );
    // Ein Treffer der Sperrliste behält seinen Grund.
    if (anfrage.rumpf is RumpfUnbekannt &&
        methode != 'GET' &&
        methode != 'HEAD' &&
        !_datenschutz(grund)) {
      (weg, grund) = (BrowserWeg.gesperrt, rumpfUnbekannt);
    }
    switch (weg) {
      case BrowserWeg.direkt:
        if (grund == 'eingebettet') return const Durchlassen();
        direkt++;
        final u = Uri.tryParse(url);
        return Durchlassen(
          zeilen: [(art: Art.moodle, text: 'Browser direkt: $methode ${u?.host}${u?.path} ($grund)')],
        );
      case BrowserWeg.gesperrt:
        final wo = _zeigen(url);
        final zaehlt = veraendertBild(grund, art.listenName);
        final befund = zaehlt ? '$methode $wo ($grund)' : null;
        if (befund != null) befunde.add(befund);
        return Sperren(
          befund: befund,
          zeilen: [
            // Ein Treffer der Sperrliste ist ein Schutzfall und steht so da.
            // Alles andere ist nur nicht geladen; als Sperre gemeldet sähe es
            // aus wie ein Fehler.
            _datenschutz(grund)
                ? (art: Art.gesperrt, text: 'Browser gesperrt: $methode $wo ($grund)')
                : (
                    art: Art.info,
                    text: 'Browser: nicht geladen${zaehlt ? '' : ' (fürs Bild nicht nötig)'}: $methode $wo ($grund)',
                  ),
          ],
        );
      case BrowserWeg.ueberApp:
        final r = await holen(
          methode,
          url,
          seiten: _seiten,
          rumpf: rumpf,
          dokument: dokument,
        );
        ueberApp++;
        if (dokument) {
          if (_mathjax == null) {
            _mathjax = mathjaxQuelle(r.text);
            final ziel = mathjaxZiel(_mathjax);
            if (ziel != null) mathjaxErlauben?.call(ziel);
          }
          // Die Fragenvorschau leitet auf sich selbst mit previewid um.
          final ziel = r.ort == null ? null : r.moodlePfadVon(r.ort!);
          if (ziel != null) _seiten.add(ziel);
        }
        final typ = r.inhaltstyp ?? 'application/octet-stream';
        final text =
            typ.startsWith('text/') ||
            typ.contains('javascript') ||
            typ.contains('json');
        return Beantworten(
          status: r.status,
          kopfzeilen: [
            ('Content-Type', text ? '$typ; charset=utf-8' : typ),
            if (r.ort != null) ('Location', r.ort!),
            // Der Rahmen einer STACK-Zeichnung hat keine Herkunft; seine
            // Module lädt er nur mit dieser Kopfzeile (browserliste.dart).
            if (grund == stackSkript) ('Access-Control-Allow-Origin', '*'),
          ],
          inhalt: r.bytes,
        );
    }
  }

  @override
  BrowserEntscheidung gescheitert(BrowserAnfrage anfrage, Object fehler) {
    final grund = fehler is MoodleFehler ? fehler.meldung : '${fehler.runtimeType}';
    final wo = _zeigen(anfrage.adresse);
    String? befund;
    if (!befunde.any((g) => g.contains(wo.split('?').first))) {
      befunde.add(befund = '${anfrage.methode} $wo ($grund)');
    }
    return Sperren(gescheitert: true, befund: befund);
  }

  static bool _datenschutz(String grund) => grund.startsWith('Datenschutz-Sperre');

  /// Eine Anfrage für Protokoll und Freigabe: eine Adresse der Instanz als
  /// Moodle-Pfad ohne Werte ([adresseOhneWerte]); alles außerhalb (auch
  /// derselbe Rechner unter anderem Port oder Ordner) mit Rechner und Pfad, wie
  /// ein fremder Rechner. Nur zum Zeigen, die Entscheidung fällt in
  /// [browserPruefen].
  String _zeigen(String url) {
    final eigen = instanz.relativ(url);
    final e = eigen == null ? null : Uri.tryParse(eigen);
    if (e != null) return adresseOhneWerte(e);
    final u = Uri.tryParse(url);
    return '${u?.host ?? ''}${u?.path ?? ''}';
  }
}
