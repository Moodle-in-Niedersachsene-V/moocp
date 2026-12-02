// NUR FÜR MAINTAINER, nie in einer Arbeitssitzung einer Lehrkraft: Das Werkzeug
// fragt Moodle an der App vorbei (kein Protokoll der App, keine Listen; A2, A4).
//
// Misst, welche Anmeldearten die Anmeldeseite einer Moodle-Instanz anbietet,
// mit derselben Erkennung wie die App (lib/moodle/anmeldeseite.dart):
//
//   dart run tool/anmeldeseite_messen.dart <Quelle>...
//
// Eine Quelle ist die Adresse einer Anmeldeseite (https://…/login/index.php)
// oder eine gespeicherte HTML-Datei. Es wird genau eine GET-Anfrage je Adresse
// gestellt, ohne Anmeldung, ohne Cookies und ohne einer Umleitung zu folgen;
// Adressen auf der Seite werden nie geöffnet.
//
// Ausgegeben werden Name und Art der gefundenen Knöpfe, ob ein Moodle-
// Formular da ist und ob die Seite sofort weiterleitet -- nie die Adresse
// eines Knopfs oder das Ziel einer Weiterleitung. Instanzadressen gehören
// nicht ins Repository (A11): Sie stehen nur im Aufruf, nie in einer Datei.

import 'dart:convert';
import 'dart:io';

import 'package:moocp/moodle/anmeldeseite.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('Aufruf: dart run tool/anmeldeseite_messen.dart <Adresse oder HTML-Datei>...');
    exit(2);
  }
  var fehler = 0;
  for (final quelle in args) {
    final bezeichnung = quelle.startsWith('https://') ? Uri.parse(quelle).host : quelle;
    stdout.writeln('== $bezeichnung');
    try {
      final seite = quelle.startsWith('https://') ? await _lesen(Uri.parse(quelle)) : _ausDatei(quelle);
      _ausgeben(seite);
    } catch (e) {
      fehler++;
      stdout.writeln('  nicht gemessen: ${e.runtimeType}');
    }
  }
  exit(fehler == 0 ? 0 : 1);
}

Anmeldeseite _ausDatei(String pfad) {
  // Die Adresse einer Datei ist unbekannt: Links gelten als „dieselbe
  // Instanz“, wenn sie relativ sind oder zu dem Rechner im ersten absoluten
  // Link der Datei gehören.
  final text = File(pfad).readAsStringSync();
  final erster = RegExp(r'href="(https://[^"/]+)').firstMatch(text)?.group(1);
  return Anmeldeseite.ausText(Uri.parse('${erster ?? 'https://instanz.example'}/login/index.php'), text);
}

Future<Anmeldeseite> _lesen(Uri adresse) async {
  final client = HttpClient()
    ..userAgent = 'moocp (Messung)'
    ..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.getUrl(adresse);
    req.followRedirects = false;
    final res = await req.close().timeout(const Duration(seconds: 30));
    final ort = res.headers.value('location');
    if (res.statusCode >= 300 && res.statusCode < 400 && ort != null) {
      await res.drain<void>();
      return Anmeldeseite.ausUmleitung(adresse, adresse.resolve(ort));
    }
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw HttpException('Status ${res.statusCode}');
    }
    return Anmeldeseite.ausText(adresse, await utf8.decodeStream(res));
  } finally {
    client.close(force: true);
  }
}

void _ausgeben(Anmeldeseite s) {
  if (s.leitetAufSsoWeiter) {
    stdout.writeln('  Weiterleitung: sofort zu einem Anbieter (${s.weiterleitung!.art.name}'
        '${s.weiterleitung!.fremderRechner ? ', anderer Rechner' : ', derselben Instanz'})');
    return;
  }
  stdout.writeln('  Moodle-Formular: ${s.hatFormular ? 'ja' : 'nein'}');
  if (s.optionen.isEmpty) {
    stdout.writeln('  SSO-Knöpfe: keine');
    return;
  }
  stdout.writeln('  SSO-Knöpfe: ${s.optionen.length}');
  for (final o in s.optionen) {
    stdout.writeln('    - ${o.name} [${o.art.name}${o.imKernBehaelter ? ', Kern-Behälter' : ''}]');
  }
}
