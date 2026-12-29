// fragen_version_importieren (E38): Fragen aus einer Moodle-XML-Datei als NEUE
// VERSION der vorhandenen Fragen einspielen, mit Verlauf, Sachnummer und
// Plätzen in Tests. Gebaut auf der Seite des Moodle-Plugins
// `qbank_importasversion` (öffentlicher Quelltext: import.php): Sie nimmt genau
// eine Frage je Datei und legt sie als nächste Version des Eintrags an, dessen
// questionid in der Adresse steht.
//
// Reihenfolge, damit bis zur Freigabe nichts geschieht:
//   1. Datei prüfen, jede Frage über ihre Sachnummer EINER Frage der Kategorie
//      zuordnen (kein Treffer, mehrdeutig oder anderer Typ: Abbruch).
//   2. Stand prüfen: Die Version, von der die KI ausging, muss noch die neueste
//      sein (E17); sonst Abbruch, es sei denn, der Aufruf nennt genau die
//      neuere ausdrücklich (`uebergehen`).
//   3. Gibt es die Plugin-Seite? Sonst der feste Satz [pluginFehlt].
//   4. Eine Freigabe für die ganze Datei, mit Zeilenvergleich je Frage.
//   5. Je Frage: Stand erneut prüfen, Datei mit genau dieser Frage senden,
//      Rundlaufprobe; die nur durch Rücklesen ermittelte Version nie löschen.
//
// Das Plugin meldet Erfolg und Fehler nur als Hinweis auf der Seite, auf die es
// umleitet (die Fragenübersicht, die Klarnamen zeigt -- ihr folgt die App
// nicht, A1). Ob eine Version entstanden ist, zeigt deshalb allein der Export.
// Das ist kein Herkunftsnachweis: Ein paralleles Speichern kann die neueste
// Version austauschen. Daher berechtigt diese Nummer weder zum Löschen noch
// zum Setzen auf Entwurf. Nur die direkt gemeldete Probeversion wird gelöscht.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../freigabe.dart';
import 'formular.dart';
import 'fragen.dart';
import 'fragen_vergleich.dart';
import 'codeausnahme.dart';
import 'elemente.dart' show elementKopfFuer;
import 'fragen_xml.dart';
import 'moodle_zugang.dart';
import 'rundlaufprobe.dart';
import 'schreibdatensatz.dart';
import 'schreiben.dart';
import 'stack.dart';
import 'zeilenvergleich.dart';
import 'formular_transport.dart';

/// Der feste Satz, wenn die Instanz keine neue Version aus XML kann. Die KI
/// gibt ihn weiter und improvisiert nichts (A6).
const String pluginFehlt =
    'Auf dieser Moodle-Instanz fehlt das Plugin „Import question as new version" (qbank_importasversion), oder es '
    'ist abgeschaltet. Eine neue Version aus XML ist hier deshalb nicht möglich; geändert wurde nichts. Es bleiben '
    'zwei Wege: die Frage über das Bearbeitungsformular ändern (frage_lesen, dann aendern -- auch das legt eine '
    'neue Version an) oder sie als neue Frage ohne gemeinsamen Verlauf einspielen (frage_ersetzen). Die Lehrkraft '
    'kann ihre Moodle-Administration bitten, das Plugin zu installieren.';

const _typNamen = {'matching': 'match', 'cloze': 'multianswer'};
String _typ(String t) => _typNamen[t] ?? t;

/// Eine Frage der Datei samt ihrer Entsprechung in Moodle.
class _Zuordnung {
  _Zuordnung(this.datei, this.element, this.aktuell, this.ausgang);

  /// Die Frage in der Datei (Typ, Name, Sachnummer, evtl. Ausgangsnummer).
  final FrageKurz datei;
  final XmlElement element;

  /// Die neueste Version in Moodle.
  final FrageKurz aktuell;

  /// Die questionid, von der die KI ausging.
  final int ausgang;
}

Future<String> fragenVersionImportieren(
  MoodleZugang moodle,
  Freigaben freigaben,
  String arbeitsordner, {
  required int sammlung,
  required String kategorie,
  required String datei,
  int? uebergehen,
  BeiBestanden? beiBestanden,
}) async {
  // --- 1. Prüfen; nichts wird geschrieben ------------------------------------
  final pfad = imArbeitsordner(datei, arbeitsordner);
  final f0 = File(pfad);
  if (!f0.existsSync()) throw MoodleFehler('Datei $pfad gibt es nicht.');
  final roh = await f0.readAsString(encoding: utf8);
  final geprueft = fragenXmlPruefen(roh,
      dateiordner: p.join(p.dirname(pfad), 'dateien'), kopf: elementKopfFuer(moodle));
  await codeSchranke(geprueft.code, fragenCodeMeldung);
  final xml = geprueft.xml;
  final k = kategorieWaehlen(await kategorienLesen(moodle, sammlung), kategorie);
  final zuordnungen = await _zuordnen(moodle, arbeitsordner, sammlung, k, roh, xml);

  // --- 2. Stand und offene Sperren (vor Freigabe, E37) ------------------------
  _standPruefen(zuordnungen, uebergehen);
  for (final z in zuordnungen) {
    final datensatz = Schreibdatensatz(moodle, Formularziel.frage(sammlung, z.aktuell.id!));
    if (datensatz.offen) return '„${z.aktuell.name}" (Sachnummer ${z.aktuell.idnummer}): ${datensatz.blockedNotice}';
  }

  // --- 3. Plugin --------------------------------------------------------------
  await _pluginFormular(moodle, sammlung, zuordnungen.first.aktuell.id!);

  // --- 4. Freigabe ------------------------------------------------------------
  final vergleich = <Zeile>[];
  final freigegeben = <int, Map<String, String>>{};
  for (final z in zuordnungen) {
    final alt = await frageExport(moodle, sammlung, z.aktuell.id!);
    freigegeben[z.aktuell.id!] = {
      'id': '${z.aktuell.id}',
      'name': z.aktuell.name,
      'typ': z.aktuell.typ,
      'xml': _ohneKommentare(alt.xml ?? ''),
    };
    vergleich.add(Zeile(ZeilenArt.gleich, '── „${z.aktuell.name}" (Sachnummer ${z.aktuell.idnummer}, alte Version ${z.aktuell.id}) ──'));
    vergleich.addAll(zeilenVergleich(_ohneKommentare(alt.xml ?? ''), _ohneKommentare(z.element.toXmlString(pretty: true))).zeilen);
  }
  final ja = await freigaben.anfragen(FreigabeAnfrage(
    testziel: Testziel(cmids: [sammlung]),
    titel: zuordnungen.length == 1 ? 'Neue Version einer Frage einspielen?' : '${zuordnungen.length} Fragen als neue Version einspielen?',
    punkte: [
      'In Kategorie „${k.name}" der Fragensammlung cmid $sammlung, aus ${p.basename(pfad)}:',
      for (final z in zuordnungen)
        '„${z.aktuell.name}" (${z.aktuell.typ}, Sachnummer ${z.aktuell.idnummer}): neue Version nach questionid ${z.aktuell.id}',
      'Verlauf, Sachnummer und Plätze in Tests bleiben; Tests mit „neueste Version" nehmen die neue Version sofort.',
      if (uebergehen != null) 'ACHTUNG: Eine inzwischen gespeicherte Version $uebergehen wird übergangen; sie bleibt im Verlauf.',
      'Danach prüft moocp jede Frage (Export, Formular, Vorschau, einmal unverändert als Entwurf speichern). '
          'Die Probeversion wird aufgeräumt. Das Plugin meldet die importierte Versionsnummer nicht direkt; '
          'deshalb bleibt eine durchgefallene importierte Version zur manuellen Prüfung stehen und kann in Tests aktiv sein.',
    ],
    vergleich: vergleich,
    knopf: 'Einspielen',
    ohneEntscheidung: 'wird nichts geändert',
  ));
  if (!ja) return nichtAusgefuehrt;

  // Vor dem ersten Schreiben alle Fragen der Datei noch einmal prüfen, damit
  // eine während der Freigabe geänderte spätere Frage auch die erste stoppt (A3).
  final aktuellNachher = fragenAusXml(await exportieren(moodle, sammlung, k));
  for (final z in zuordnungen) {
    final jetzt = aktuellNachher.where((f) => f.idnummer == z.aktuell.idnummer).toList();
    if (jetzt.length != 1 ||
        jetzt.single.id != z.aktuell.id ||
        jetzt.single.name != z.aktuell.name ||
        _typ(jetzt.single.typ) != _typ(z.aktuell.typ)) {
      throw MoodleFehler(
        'Seit der Freigabe hat sich in Moodle etwas geändert: „${z.aktuell.name}" (Sachnummer ${z.aktuell.idnummer}) '
        'zeigt einen anderen Stand (neueste questionid jetzt ${jetzt.map((f) => f.id).join(', ')}). '
        'Nichts geschrieben -- bitte neu lesen und die Freigabe auf dem neuen Stand einholen.',
      );
    }
  }

  // --- 5. Je Frage -------------------------------------------------------------
  final status = List.filled(zuordnungen.length, Aktionsstatus.nichtVersucht);
  final b = StringBuffer();
  var alleOk = true, verified = true, unklar = false;
  for (final (i, z) in zuordnungen.indexed) {
    final ({bool ok, bool geschrieben, bool verified, bool unklar, String text}) r;
    try {
      r = await _eine(moodle, arbeitsordner, sammlung, k, z, freigegeben[z.aktuell.id!]!, beiBestanden);
    } on MoodleFehler catch (x) {
      if (zuordnungen.length == 1) rethrow;
      status[i] = Aktionsstatus.gescheitert;
      b.writeln('„${z.aktuell.name}" (Sachnummer ${z.aktuell.idnummer}): ${x.meldung}');
      alleOk = false;
      verified = false;
      final rest = zuordnungen.length - i - 1;
      if (rest > 0) b.writeln('Abgebrochen: die übrigen $rest Frage(n) wurden nicht angefasst.');
      break;
    }
    b.writeln(r.text);
    if (!r.verified) verified = false;
    if (r.unklar) unklar = true;
    if (r.ok) {
      status[i] = Aktionsstatus.ausgefuehrt;
      continue;
    }
    status[i] = r.unklar ? Aktionsstatus.unklar : (r.geschrieben ? Aktionsstatus.ausgefuehrt : Aktionsstatus.gescheitert);
    alleOk = false;
    final rest = zuordnungen.length - i - 1;
    if (rest > 0) b.writeln('Abgebrochen: die übrigen $rest Frage(n) wurden nicht angefasst.');
    break;
  }
  final kopfZeile = alleOk
      ? 'Neue Version(en) eingespielt: Sammlung cmid $sammlung, Kategorie „${k.name}". verified: ${alleOk && verified}'
      : unklar
          ? 'Ausgang unklar beim Einspielen neuer Version(en): Sammlung cmid $sammlung, Kategorie „${k.name}". verified: false'
          : 'NICHT alles eingespielt: Sammlung cmid $sammlung, Kategorie „${k.name}". verified: false';
  final aktionsZeilen = [
    if (zuordnungen.length > 1)
      for (final (i, z) in zuordnungen.indexed)
        'Aktion ${i + 1}: ${status[i].wortlaut} – „${z.aktuell.name}" (Sachnummer ${z.aktuell.idnummer}) als neue Version einspielen',
  ];
  return [
    kopfZeile,
    ...aktionsZeilen,
    b.toString().trimRight(),
  ].join('\n');
}

String _ohneKommentare(String xml) => xml.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '').trim();

Future<List<_Zuordnung>> _zuordnen(
    MoodleZugang moodle, String arbeitsordner, int sammlung, Kategorie k, String roh, String xml) async {
  final dateiFragen = fragenAusXml(roh);
  final elemente = XmlDocument.parse(xml).rootElement.findElements('question').where((q) => q.getAttribute('type') != 'category').toList();
  if (dateiFragen.isEmpty || dateiFragen.length != elemente.length) {
    throw MoodleFehler('Abgebrochen, nichts geschrieben: Die Datei enthält keine Fragen oder sie ließen sich nicht lesen.');
  }
  final aktuell = fragenAusXml(await exportieren(moodle, sammlung, k));
  // Der Stand beim Lesen: die Datei, die fragen_lesen im Arbeitsordner abgelegt hat.
  final gelesen = File(p.join(arbeitsordner, 'fragen-$sammlung', 'kategorie-${k.id}.xml'));
  final snapshot = gelesen.existsSync() ? fragenAusXml(gelesen.readAsStringSync()) : const <FrageKurz>[];
  final aus = <_Zuordnung>[];
  for (final (i, d) in dateiFragen.indexed) {
    final idn = d.idnummer;
    if (idn == null) {
      throw MoodleFehler('Abgebrochen, nichts geschrieben: Die Frage „${d.name}" hat keine Sachnummer (<idnumber>); '
          'ohne sie ist nicht zu sagen, welche Frage eine neue Version bekommt.');
    }
    final treffer = aktuell.where((f) => f.idnummer == idn).toList();
    if (treffer.isEmpty) {
      throw MoodleFehler('Abgebrochen, nichts geschrieben: Zur Sachnummer $idn („${d.name}") gibt es in Kategorie '
          '„${k.name}" keine Frage. Neue Fragen legt fragen_importieren an.');
    }
    if (treffer.length > 1) {
      throw MoodleFehler('Abgebrochen, nichts geschrieben: Die Sachnummer $idn ist in Kategorie „${k.name}" mehrdeutig '
          '(${treffer.map((f) => f.id).join(', ')}). Nicht raten: Die Lehrkraft entscheidet, welche gemeint ist.');
    }
    final t = treffer.single;
    if (_typ(t.typ) != _typ(d.typ)) {
      throw MoodleFehler('Abgebrochen, nichts geschrieben: „${d.name}" (Sachnummer $idn) ist in Moodle eine Frage vom '
          'Typ ${t.typ}, die Datei sagt ${d.typ}. Ein Typwechsel geht nur mit frage_ersetzen (der Verlauf geht dabei verloren).');
    }
    if (t.id == null) throw MoodleFehler('Die questionid zu Sachnummer $idn ist nicht zu ermitteln.');
    // Ausgang: die Nummer im Kommentar der Datei, sonst die beim Lesen.
    final ausgang = d.id ?? snapshot.where((f) => f.idnummer == idn).map((f) => f.id).firstOrNull;
    if (ausgang == null) {
      throw MoodleFehler('Abgebrochen, nichts geschrieben: Es ist unbekannt, von welcher Version der Frage „${d.name}" '
          '(Sachnummer $idn) die Datei ausgeht. Erst fragen_lesen für diese Kategorie aufrufen und die Datei daraus '
          'ableiten (der Kommentar „question: <id>" bleibt in der Datei stehen).');
    }
    aus.add(_Zuordnung(d, elemente[i], t, ausgang));
  }
  return aus;
}

/// Die Stand-Prüfung: Ist seit dem Lesen eine neuere Version gespeichert, bricht
/// das Werkzeug ab und nennt sie; nur [uebergehen] mit genau dieser Nummer
/// erlaubt es trotzdem (E17, E38).
void _standPruefen(List<_Zuordnung> zs, int? uebergehen) {
  for (final z in zs) {
    final neu = z.aktuell.id!;
    if (neu == z.ausgang) continue;
    if (uebergehen == neu) continue;
    throw MoodleFehler('Abgebrochen, nichts geschrieben: Von „${z.aktuell.name}" (Sachnummer ${z.aktuell.idnummer}) ist '
        'inzwischen eine neuere Version gespeichert (questionid $neu; die Datei geht von ${z.ausgang} aus), vermutlich '
        'von Hand. Die Lehrkraft entscheidet: neu lesen und die Änderung auf dem neuen Stand wiederholen, oder die '
        'Version $neu bewusst übergehen -- dann den Aufruf mit uebergehen: $neu wiederholen; sie bleibt im Verlauf.');
  }
}

/// Das Formular des Plugins für genau diese Frage. Alles außer einem Formular
/// mit Dateifeld heißt: Das Plugin fehlt oder ist abgeschaltet ([pluginFehlt]).
/// Eine Fehlerseite und ein fehlendes Skript bieten keinen verwendbaren
/// Upload; beide Fälle liefern deshalb denselben festen Hinweis.
Future<Formular> _pluginFormular(MoodleZugang moodle, int sammlung, int frage) async {
  final Formular f;
  try {
    f = await formularHolen(moodle, '/question/bank/importasversion/import.php?id=$frage&cmid=$sammlung');
  } on MoodleFehler {
    throw MoodleFehler(pluginFehlt);
  }
  if (wertIn(f.felder, 'newfile') == null || wertIn(f.felder, '_qf__qbank_importasversion_form_import_form') == null) {
    throw MoodleFehler(pluginFehlt);
  }
  return f;
}

/// Was Moodle nach einem unklaren Ausgang von der Frage zeigt. Wirft, wenn sich
/// das nicht lesen lässt.
Future<String> _beobachten(MoodleZugang moodle, int sammlung, Kategorie k, _Zuordnung z, String eingabe) async {
  final jetzt = fragenAusXml(await exportieren(moodle, sammlung, k)).where((f) => f.idnummer == z.aktuell.idnummer).toList();
  final id = jetzt.length == 1 ? jetzt.single.id : null;
  if (id == null) throw MoodleFehler('Der Stand zur Sachnummer ${z.aktuell.idnummer} ist nicht eindeutig.');
  if (id == z.aktuell.id) return 'Moodle zeigt weiterhin Version $id; eine neue Version ist nicht zu sehen.';
  final export = await frageExport(moodle, sammlung, id);
  if (export.xml == null) throw MoodleFehler('Version $id lässt sich nicht exportieren.');
  final abweichungen = fragenVergleichen(eingabe, export.xml!);
  return 'Moodle zeigt jetzt Version $id (vorher ${z.aktuell.id}); ihr Inhalt '
      '${abweichungen.isEmpty ? 'entspricht der Datei.' : 'weicht von der Datei ab: ${abweichungen.join(' ')}'}';
}

Future<({bool ok, bool geschrieben, bool verified, bool unklar, String text})> _eine(
  MoodleZugang moodle,
  String arbeitsordner,
  int sammlung,
  Kategorie k,
  _Zuordnung z,
  Map<String, String> freigegeben,
  BeiBestanden? beiBestanden,
) async {
  final name = z.aktuell.name, idn = z.aktuell.idnummer;
  final kopf = '„$name" (Sachnummer $idn)';
  final eingabe = quizXml([z.element.toXmlString()]);
  Object? sendeFehler;
  FrageKurz? neu;
  String? leseGrund;
  String? beobachtet;

  final ergebnis = await schreibvorgangNachFreigabe<({FrageKurz aktuell, String altXml})>(
    moodle,
    Schreibauftrag(
      ziel: Formularziel.frage(sammlung, z.aktuell.id!),
      name: NameGeprueft(genannt: z.aktuell.name, inMoodle: (s) => s.aktuell.name, was: 'Frage ${z.aktuell.id}'),
      lesen: () async {
        final jetzt = fragenAusXml(await exportieren(moodle, sammlung, k)).where((f) => f.idnummer == idn).toList();
        if (jetzt.length != 1) {
          throw MoodleFehler(
            'Frage „$name" (Sachnummer $idn) ist nicht mehr eindeutig in Kategorie „${k.name}" '
            '(questionid ${jetzt.map((f) => f.id).join(', ')}).',
          );
        }
        final alt = await frageExport(moodle, sammlung, jetzt.single.id!);
        return (aktuell: jetzt.single, altXml: alt.xml ?? '');
      },
      stand: (s) => {
        'id': '${s.aktuell.id}',
        'name': s.aktuell.name,
        'typ': s.aktuell.typ,
        'xml': _ohneKommentare(s.altXml),
      },
      zielstand: (_) => {
        'id': 'neu',
        'name': z.datei.name,
        'typ': z.datei.typ,
        'xml': _ohneKommentare(eingabe),
      },
      anfrage: (_) => throw StateError('Gemeinsame Freigabe bereits erteilt.'),
      aktionen: (_) => [
        Schreibaktion('Neue Version für $kopf einspielen', () async {
          final form = await _pluginFormular(moodle, sammlung, z.aktuell.id!);
          final itemid = wertIn(form.felder, 'newfile')!;
          await hochladen(moodle, form, itemid, '/', 'frage.xml', utf8.encode(eingabe));
          // Genau die Datei, nie force oder Schlagwörter zusammenführen (Positivliste).
          setze(form.felder, 'force', '0');
          return () async {
            try {
              await absenden(moodle, form, knoepfe: const ['submitbutton']);
            } catch (x) {
              sendeFehler = x;
              rethrow;
            }
          };
        }),
      ],
      pruefen: (_) async {
        if (sendeFehler != null) {
          // Nach unklarem Ausgang nur eine Beobachtung für die Antwort, kein Urteil (E37);
          // sonst steht fest, dass nichts ankam.
          if (fehlerfolge(sendeFehler!) == Fehlerfolge.offenHalten) {
            beobachtet = await _beobachten(moodle, sammlung, k, z, eingabe);
          }
          return const Rueckprobe();
        }
        // Zurücklesen: Das Plugin meldet nur auf der Seite, auf die es umleitet.
        final nachher = fragenAusXml(await exportieren(moodle, sammlung, k)).where((f) => f.idnummer == idn).toList();
        if (nachher.length != 1 || nachher.single.id == z.aktuell.id) {
          leseGrund = 'Moodle hat keine neue Version angelegt (das Plugin hat die Datei abgewiesen oder '
              'der Stand ist nicht eindeutig).';
          throw MoodleFehler(leseGrund!);
        }
        neu = nachher.single;
        if (neu!.id == null) {
          leseGrund = 'Die neue Versionsnummer ist nicht erkennbar.';
          throw MoodleFehler(leseGrund!);
        }
        final export = await frageExport(moodle, sammlung, neu!.id!);
        if (export.xml == null) {
          leseGrund = 'Die zurückgelesene Version lässt sich nicht exportieren.';
          throw MoodleFehler(leseGrund!);
        }
        return Rueckprobe(abweichungen: fragenVergleichen(eingabe, export.xml!));
      },
      meldung: (_, wieGeplant) {
        if (wieGeplant && sendeFehler == null) return '$kopf: neue Version ${neu?.id} eingespielt.';
        if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.offenHalten) {
          return '$kopf: Ausgang unklar. ${beobachtet ?? ''}'.trimRight();
        }
        if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.verwerfen) {
          return '$kopf: Import abgelehnt, nichts gespeichert.';
        }
        return '$kopf: zurückgelesene Version ${neu?.id} weicht ab.';
      },
    ),
    freigegeben: freigegeben,
  );

  if (ergebnis.blockedBeforeSend) {
    return (
      ok: false,
      geschrieben: false,
      verified: false,
      unklar: false,
      text: ergebnis.text.startsWith(kopf) ? ergebnis.text : '$kopf: ${ergebnis.text}',
    );
  }
  if (ergebnis.sperrhinweis != null) {
    if (leseGrund != null) {
      return (ok: false, geschrieben: false, verified: false, unklar: true, text: '$kopf: $leseGrund ${ergebnis.sperrhinweis}');
    }
    return (
      ok: false,
      geschrieben: false,
      verified: false,
      unklar: true,
      text: ergebnis.text.startsWith(kopf) ? ergebnis.text : '$kopf: ${ergebnis.text}',
    );
  }
  if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.verwerfen) {
    return (ok: false, geschrieben: false, verified: false, unklar: false, text: ergebnis.text);
  }
  if (!ergebnis.verified) {
    return (
      ok: false,
      geschrieben: true,
      verified: false,
      unklar: false,
      text: '$kopf: Rundlaufprobe NICHT bestanden. '
          'Zurückgelesene Version ${neu!.id}: ${ergebnis.abweichungen.join(' ')} '
          'Ihre Herkunft ist nicht direkt bestätigt; sie wurde weder gelöscht noch auf Entwurf gesetzt '
          'und kann in Tests aktiv sein. Die Lehrkraft prüft sie in der Fragenbank. '
          'Frisch lesen und neu planen.',
    );
  }

  // Bestätigt den beobachteten Zielinhalt, nicht die Herkunft der Version.
  final angelegt = Angelegt();

  // Eine vom Plugin nicht direkt gemeldete Nummer ist keine Löschberechtigung.
  final probe = await rundlaufProbe(moodle, arbeitsordner, sammlung: sammlung, frage: neu!.id!, eingabe: eingabe, angelegt: angelegt);
  final b = StringBuffer();
  if (probe.ausgangUnklar) {
    return (
      ok: false,
      geschrieben: true,
      verified: false,
      unklar: true,
      text: '$kopf: Ausgang der Probe unklar; nichts weiter geschrieben oder gelöscht. '
          'Version ${neu!.id} bleibt zur manuellen Prüfung stehen und kann in Tests aktiv sein.\n${probe.text()}',
    );
  }
  if (probe.bestanden && neu!.typ == 'stack') {
    try {
      final nachweis = await stackTesten(moodle, sammlung: sammlung, frage: neu!.id!);
      b.writeln('Nachweis STACK:\n$nachweis');
      if (!nachweis.contains('verified: true')) {
        probe.befunde.add('Die STACK-Fragetests sind nicht bestanden.');
      }
    } on MoodleFehler catch (x) {
      probe.befunde.add('Die STACK-Fragetests ließen sich nicht prüfen: ${x.meldung}');
    }
  }
  if (!probe.bestanden) {
    b.writeln('$kopf: Rundlaufprobe NICHT bestanden. Zurückgelesene Version ${neu!.id} '
        'wurde weder gelöscht noch auf Entwurf gesetzt: Das Plugin bestätigt ihre Herkunft nicht direkt. '
        'Sie kann in Tests aktiv sein; die Lehrkraft prüft sie in der Fragenbank.');
    b.write(probe.text());
    return (ok: false, geschrieben: true, verified: false, unklar: false, text: b.toString().trimRight());
  }
  if (probe.verified) beiBestanden?.call(z.aktuell.typ, eingabe, probe.moodleVersion);
  b.writeln('$kopf: zurückgelesene Version ${neu!.id} nach ${z.aktuell.id}. Rundlaufprobe ${probe.verified ? 'bestanden' : 'ohne Befund, aber nicht vollständig'}. '
      'Die Versionsnummer wurde durch Rücklesen ermittelt; das Plugin liefert keinen direkten Herkunftsnachweis.');
  b.write(probe.text());
  return (ok: true, geschrieben: true, verified: probe.verified, unklar: false, text: b.toString().trimRight());
}
