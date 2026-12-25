// Fragensammlungen und Fragen: Werkzeuge fragensammlungen, fragen_lesen,
// frage_lesen, fragen_importieren, kategorie_anlegen, fragetypen,
// stack_xml, coderunner_xml. Eine Frage ändert das allgemeine aendern
// (formular_schreiben.dart) über ihr Bearbeitungsformular.
//
// Anlegen per Moodle-XML-Import, ändern über das Formular: Der Import legt
// IMMER neu an -- es gibt keinen Weg, ein XML als neue Version einer
// vorhandenen Frage einzuspielen. Speichern im Formular erzeugt eine neue
// Version mit NEUER questionid; die alte Nummer zeigt danach auf die alte
// Version. Stabil ist die Sachnummer (idnumber): Sie hängt am
// Fragenbank-Eintrag, nicht an der Version. Tests ziehen standardmäßig die
// neueste Version -- eine Änderung wirkt sofort in jedem Test, der die Frage
// benutzt.
//
// Gelesen wird über den Moodle-XML-Export: vollständig und ohne
// Personendaten (nachgemessen: kein createdby, kein Name). Die Fragenübersicht
// der Sammlung (question/edit.php) zeigt dagegen „Erstellt von" und „Geändert
// von" mit Klarnamen -- die ruft die App nicht auf.

import 'dart:convert';
import 'dart:io';

import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../freigabe.dart';
import 'formular.dart';
import 'codeausnahme.dart';
import 'elemente.dart' show elementKopfFuer;
import 'fragen_xml.dart';
import 'moodle_zugang.dart';
import 'schreibdatensatz.dart';
import 'schreiben.dart';
import 'formular_transport.dart';
import 'fragen/lesen.dart';
export 'fragen/lesen.dart';
export 'fragen/importieren.dart';
export 'fragen/loeschen.dart';

const String kategorieFormular = r'qbank_managecategories\form\question_category_edit_form';

/// Legt eine Kategorie IN einer Sammlung an -- nicht die Sammlung selbst; die
/// ist eine Aktivität (`aktivitaet_anlegen`, Typ `qbank`). Die Meldung nennt
/// deshalb die Sammlung mit: Wer „Fragensammlung" sagte und eine Kategorie
/// bekommt, erkennt die Verwechslung nur, wenn das Ziel dabeisteht.
Future<String> kategorieAnlegen(MoodleZugang moodle, Freigaben freigaben,
    {required int sammlung, required String name, String? eltern, String? beschreibung}) async {
  if (name.trim().isEmpty) throw MoodleFehler('Der Name der Kategorie ist leer.');
  Object? sendeFehler;
  Kategorie? angelegt;
  var mehrereNeu = false;
  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<({List<Kategorie> kats, int? kontext, Kategorie? elternK})>(
      ziel: Formularziel.inhalt(sammlung),
      name: const OhneNamenspruefung('Neue Kategorie wird erst angelegt.'),
      lesen: () async {
        final kats = await kategorienLesen(moodle, sammlung);
        if (kats.isEmpty) {
          throw MoodleFehler('In Sammlung cmid $sammlung wurden keine Kategorien gefunden.');
        }
        final elternK = eltern == null ? null : kategorieWaehlen(kats, eltern);
        if (kats.any((k) => k.name == name)) {
          throw MoodleFehler('Eine Kategorie „$name" gibt es in dieser Sammlung schon.');
        }
        return (kats: kats, kontext: kats.first.kontext, elternK: elternK);
      },
      stand: (s) => {
        'kategorien': [for (final k in s.kats) '${k.id}|${k.name}|${k.tiefe}'].join('\n'),
        if (s.elternK != null) 'eltern': '${s.elternK!.id}|${s.elternK!.name}',
      },
      zielstand: (s) => {
        'neu': '$name|${s.elternK?.id ?? ''}|${beschreibung ?? ''}',
      },
      // Eine Kategorie ist Gliederung in der Fragensammlung; Lernende sehen sie
      // nie. Freigabe deshalb erst bei Bestätigungen „alle".
      anfrage: (s) async => FreigabeAnfrage(
          testziel: Testziel(cmids: [sammlung]),
        titel: 'Kategorie anlegen?',
        punkte: [
          'Kategorie „$name" in der Fragensammlung cmid $sammlung'
              '${s.elternK == null ? '' : ', unter „${s.elternK!.name}"'}',
          'Gliederung der Fragensammlung; Lernende sehen Kategorien nicht.',
        ],
        vergleich: const [],
        knopf: 'Anlegen',
        ohneEntscheidung: 'wird nichts angelegt',
        ab: Bestaetigungen.alle,
      ),
      aktionen: (s) => [
        Schreibaktion('Kategorie „$name" anlegen', () async {
          final leer = await moodle.dienst('core_form_dynamic_form', {
            'form': kategorieFormular,
            'formdata': 'cmid=$sammlung&contextid=${s.kontext}&courseid=0&actiontype=add',
          });
          final html = (leer is Map ? leer['html'] : null) as String? ?? '';
          if (html.isEmpty) {
            throw MoodleFehler('Das Formular zum Anlegen der Kategorie „$name" ließ sich nicht laden.');
          }
          final doc = html_parser.parse(html);
          final form = doc.querySelector('form') ?? doc.body!;
          final felder = formularFelder(form);
          setze(felder, 'name', name);
          if (beschreibung != null) setze(felder, 'info[text]', beschreibung);
          if (s.elternK != null) setze(felder, 'parent', s.elternK!.wert);
          setze(felder, '_qf__qbank_managecategories_form_question_category_edit_form', '1');
          final daten =
              felder.map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}').join('&');
          return () async {
            try {
              final r = await dienstSchreiben(moodle, 'core_form_dynamic_form', {
                'form': kategorieFormular,
                'formdata': daten,
              });
              // Nur das erneut gezeigte Formular belegt, dass nichts gespeichert ist.
              if (r is Map && r['submitted'] == false) {
                throw FormularAbgelehnt('Moodle hat das Formular nicht angenommen.');
              }
              if (r is! Map || r['submitted'] != true) {
                throw MoodleFehler('Moodle hat das Anlegen nicht bestätigt.');
              }
            } catch (x) {
              sendeFehler = x;
              rethrow;
            }
          };
        }),
      ],
      pruefen: (s) async {
        if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.verwerfen) {
          return const Rueckprobe();
        }
        final nachher = await kategorienLesen(moodle, sammlung);
        final neu = nachher.where((k) => k.name == name).toList();
        if (neu.length != 1) {
          mehrereNeu = neu.length > 1;
          return Rueckprobe(abweichungen: [
            if (neu.isEmpty)
              'Kategorie „$name" steht nach dem Anlegen nicht in Sammlung cmid $sammlung.'
            else
              'Kategorie „$name" steht ${neu.length}-mal in Sammlung cmid $sammlung.',
          ]);
        }
        angelegt = neu.single;
        final abweichungen = <String>[];
        if (s.elternK != null) {
          final index = nachher.indexWhere((k) => k.id == angelegt!.id);
          Kategorie? gefundenEltern;
          for (var i = index - 1; i >= 0; i--) {
            if (nachher[i].tiefe == angelegt!.tiefe - 1) {
              gefundenEltern = nachher[i];
              break;
            }
          }
          if (gefundenEltern?.id != s.elternK!.id) {
            abweichungen.add(
              'Kategorie „$name" steht unter „${gefundenEltern?.name ?? 'der obersten Ebene'}", '
              'nicht unter „${s.elternK!.name}".',
            );
          }
        }
        return Rueckprobe(abweichungen: abweichungen);
      },
      meldung: (s, wieGeplant) {
        final ort = '${s.elternK == null ? '' : ' unter „${s.elternK!.name}"'} in Sammlung cmid $sammlung.';
        if (angelegt != null && wieGeplant && sendeFehler == null) {
          return 'Angelegt: Kategorie „$name" (id ${angelegt!.id})$ort';
        }
        if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.offenHalten) {
          return 'Ausgang unklar: Kategorie „$name"${angelegt == null ? '' : ' (id ${angelegt!.id})'}$ort';
        }
        if (angelegt != null || mehrereNeu) {
          return 'Angelegt, aber nicht wie freigegeben: Kategorie „$name"${angelegt == null ? '' : ' (id ${angelegt!.id})'}$ort';
        }
        return 'Nicht angelegt: Kategorie „$name"$ort';
      },
    ),
  );
  return ergebnis.text;
}

/// Die STACK-Version der Instanz, aus dem Formular einer neuen STACK-Frage --
/// die einzige Quelle ohne Administrationsrechte. Sie gehört in jede neue
/// Frage: Eine ältere Nummer markiert die Frage in STACK dauerhaft als
/// nachbesserungsbedürftig.
Future<String?> stackVersion(MoodleZugang moodle, int sammlung) async {
  final k = (await kategorienLesen(moodle, sammlung)).first;
  final r = await moodle.lesen('/question/bank/editquestion/question.php?cmid=$sammlung&qtype=stack'
      '&category=${Uri.encodeQueryComponent(k.wert)}');
  return RegExp(r'name="stackversion"[^>]*value="(\d+)"').firstMatch(r.text)?.group(1) ??
      RegExp(r'value="(\d+)"[^>]*name="stackversion"').firstMatch(r.text)?.group(1);
}

Future<String> fragetypen(MoodleZugang moodle, int sammlung) async {
  final b = StringBuffer()
    ..writeln('Anlegbar ist jeder Typ, den diese Moodle-Instanz kennt, wenn er die Rundlaufprobe besteht (Export und '
        'Vergleich, Formular, Vorschau, unverändert als Entwurf speichern). Prototypen nie. Gemessenes XML und '
        'Hilfen gibt es für: ${[...kernAnlegbar.where((t) => t != 'matching' && t != 'cloze'), ...zusatzAnlegbar].join(", ")}; '
        'sonst eine Beispielfrage aus der Fragensammlung exportieren und daran bauen.');
  try {
    final v = await stackVersion(moodle, sammlung);
    b.writeln('STACK: ${v == null ? 'nicht gefunden (nicht installiert?)' : 'Version $v'}');
  } on MoodleFehler catch (x) {
    b.writeln('STACK: nicht abrufbar (${x.meldung})');
  }
  try {
    final k = (await kategorienLesen(moodle, sammlung)).first;
    final r = await moodle.lesen('/question/bank/editquestion/question.php?cmid=$sammlung&qtype=coderunner'
        '&category=${Uri.encodeQueryComponent(k.wert)}');
    final sel = html_parser.parse(r.text).querySelector('[name="coderunnertype"]');
    if (sel == null) {
      b.writeln('CodeRunner: nicht installiert.');
    } else {
      final alle = [
        for (final o in sel.querySelectorAll('option'))
          if ((o.attributes['value'] ?? '').isNotEmpty && o.attributes['value'] != 'Undefined') o.attributes['value']!
      ];
      b.writeln('CodeRunner-Prototypen: gemessen ${alle.where(coderunnerGemessen.contains).join(", ")}; '
          'ungemessen ${alle.where((x) => !coderunnerGemessen.contains(x)).join(", ")} '
          '(gehen wahrscheinlich genauso, sind aber nicht nachgesehen).');
    }
  } on MoodleFehler catch (x) {
    b.writeln('CodeRunner: nicht abrufbar (${x.meldung})');
  }
  return b.toString();
}

Map<String, List<int>> _dateienIn(String ordner) {
  final d = Directory(p.join(ordner, 'dateien'));
  if (!d.existsSync()) return const {};
  return {for (final f in d.listSync().whereType<File>()) p.basename(f.path): f.readAsBytesSync()};
}

Future<String> xmlBauen(MoodleZugang moodle, String arbeitsordner,
    {required String art, required List<Map<String, Object?>> fragen, required String datei, int? sammlung}) async {
  final pfad = imArbeitsordner(datei, arbeitsordner);
  if (!pfad.toLowerCase().endsWith('.xml')) throw MoodleFehler('datei muss auf .xml enden.');
  final dateien = _dateienIn(p.dirname(pfad));
  final teile = <String>[];
  if (art == 'stack') {
    if (sammlung == null) throw MoodleFehler('sammlung fehlt: Die STACK-Version kommt aus der Instanz.');
    final v = await stackVersion(moodle, sammlung);
    if (v == null) throw MoodleFehler('STACK-Version nicht gefunden -- ist STACK installiert?');
    for (final f in fragen) {
      teile.add(stackXml(f, version: v, dateien: dateien));
    }
  } else {
    for (final f in fragen) {
      teile.add(coderunnerXml(f, dateien: dateien));
    }
  }
  final xml = quizXml(teile);
  // Schreibt nicht nach Moodle, legt aber die Datei an, die fragen_importieren
  // liest: Dieselbe Schranke, damit kein Code unbemerkt in die Datei kommt.
  final geprueft = fragenXmlPruefen(xml,
      dateiordner: p.join(p.dirname(pfad), 'dateien'),
      kopf: moodle.instanz == null ? null : elementKopfFuer(moodle));
  await codeSchranke(geprueft.code, fragenCodeMeldung);
  await File(pfad).parent.create(recursive: true);
  await File(pfad).writeAsString(xml, encoding: utf8);
  return 'Gebaut und geprüft: ${fragen.length} ${art == 'stack' ? 'STACK' : 'CodeRunner'}-Frage(n) in $pfad. '
      'Anlegen mit fragen_importieren(sammlung, kategorie, datei).';
}

/// STACK-Fragen: Fragetests laufen lassen. CodeRunner-Fragen: einmal über das
/// Formular speichern -- nur dort schickt Moodle die Musterlösung durch die
/// Sandbox (gemessen am 10.09.2026: Der Import nahm eine falsche Musterlösung
/// klaglos an, erst das Speichern meldete „Erwartet 5, Erhalten -1").
///
/// [ok] heißt: jeder Nachweis bestanden. [neueIds]: Das Speichern einer
/// CodeRunner-Frage legt eine neue Version an; hier steht, welche Nummer
/// danach gilt (alte -> neue).
Future<({String text, bool ok, Map<int, int> neueIds})> importNachweise(MoodleZugang moodle, int sammlung,
    List<FrageKurz> neu, Future<String> Function(int frage) stackTesten) async {
  final b = StringBuffer();
  var ok = true;
  final neueIds = <int, int>{};
  for (final f in neu.where((f) => f.typ == 'stack' && f.id != null)) {
    final bericht = await stackTesten(f.id!);
    // Die Zeile „verified: …" setzt stackTestBericht (stack.dart).
    if (!bericht.contains('verified: true')) ok = false;
    b.writeln('\nNachweis STACK „${f.name}":\n$bericht');
  }
  for (final f in neu.where((f) => f.typ == 'coderunner' && f.id != null)) {
    try {
      final form = await formularHolen(moodle, '/question/bank/editquestion/question.php?cmid=$sammlung&id=${f.id}');
      final antwort = await absenden(moodle, form, knoepfe: const ['submitbutton']);
      final id = int.tryParse(moodle.umleitungsziel(antwort)?.queryParameters['lastchanged'] ?? '');
      if (id != null) neueIds[f.id!] = id;
      b.writeln('\nNachweis CodeRunner „${f.name}": Musterlösung besteht alle Testfälle (über das Formular '
          'gespeichert, neue Version${id == null ? '' : ' $id'}). geprueft: true');
    } on MoodleFehler catch (x) {
      ok = false;
      b.writeln('\nNachweis CodeRunner „${f.name}": NICHT bestanden -- ${x.meldung}. geprueft: false. '
          'Musterlösung oder erwartete Ausgabe nachbessern (frage_lesen, aendern).');
    }
  }
  return (text: b.toString(), ok: ok, neueIds: neueIds);
}

/// Eine Frage einzeln als Moodle-XML, oder die Fehlerseite, mit der Moodle
/// den Export ablehnt.
Future<({String? xml, String? fehlercode, String meldung})> frageExport(
    MoodleZugang moodle, int sammlung, int frage) async {
  final s = await moodle.sesskey();
  final r = await moodle.lesen('/question/bank/exporttoxml/exportone.php?id=$frage&cmid=$sammlung&sesskey=$s');
  var text = r.text;
  if (!text.trimLeft().startsWith('<?xml')) {
    final link = html_parser.parse(text).querySelector('a[href*="pluginfile.php"]')?.attributes['href'];
    // Über die Instanz (E40); eine fremde Adresse bricht den Aufruf ab wie
    // jeder andere MoodleFehler an dieser Stelle.
    if (link != null) text = (await moodle.lesen(linkPfad(r, link))).text;
  }
  if (text.trimLeft().startsWith('<?xml')) return (xml: text, fehlercode: null, meldung: '');
  // Moodles Fehlerseite: die Meldung und, im Verweis auf die Doku
  // (…/error/<komponente>/<code>), der Fehlercode.
  final d = html_parser.parse(text);
  final meldung = (d.querySelector('.errormessage') ?? d.querySelector('#region-main .alert'))?.text.trim() ?? '';
  final doku = d.querySelectorAll('a[href*="/error/"]').map((a) => a.attributes['href'] ?? '').firstOrNull;
  final code = doku == null ? null : Uri.tryParse(doku)?.pathSegments.lastOrNull;
  return (xml: null, fehlercode: code, meldung: meldung.replaceAll(RegExp(r'\s+'), ' '));
}
