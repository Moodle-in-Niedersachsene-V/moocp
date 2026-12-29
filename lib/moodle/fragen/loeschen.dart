import 'dart:convert';
import 'dart:io';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import '../fragen.dart';
import '../../freigabe.dart';
import '../fragen_sicherung.dart';
import '../fragen_xml.dart';
import '../moodle_zugang.dart';
import '../schreibdatensatz.dart';
import '../schreiben.dart';
import '../formular_transport.dart';

/// Die Fehlercodes, mit denen Moodle den Export einer Frage ablehnt, die es
/// nicht mehr gibt. Nur sie zählen beim Zurücklesen als „gelöscht"; jede
/// andere Ablehnung (etwa ein fehlendes Recht) heißt: unklar.
const _frageFehlt = {'invalidrecord', 'invalidrecordunknown', 'questiondoesnotexist'};

/// Wie viele Fragen ein Aufruf löschen darf: Jede bekommt im Dialog einen
/// eigenen Haken, und die Lehrkraft muss alle lesen können.
const loeschenHoechstzahl = 25;

/// Löscht Fragen einer Sammlung mit allen Versionen, so wie die
/// Fragensammlung es anbietet: Rückfrage von delete.php holen, ihr Formular
/// nach der Freigabe absenden, wie es dasteht. Steckt eine Frage in einem
/// Test, löscht Moodle sie nicht, sondern verbirgt sie nur; das Zurücklesen
/// meldet das.
///
/// Fragt auf jeder Stufe (E20), jede Frage einzeln mit Haken. Vor dem
/// Löschen liegt die aktuelle Version jeder Frage als XML in
/// [sicherungsOrdner] (fragen_sicherung.dart); lässt sich eine Frage nicht
/// exportieren oder die Datei nicht schreiben, wird nichts gelöscht.
///
/// Vor allem anderen wird jede Frage einzeln exportiert und ihr Name gegen
/// den genannten geprüft -- eine vertauschte Nummer löscht so nichts.
Future<String> fragenLoeschen(MoodleZugang moodle, Freigaben freigaben, String arbeitsordner,
    {required int sammlung, required List<(int, String)> fragen, required String sicherungsOrdner}) async {
  if (fragen.length > loeschenHoechstzahl) {
    throw MoodleFehler('Höchstens $loeschenHoechstzahl Fragen je Aufruf, damit die Lehrkraft jede einzeln prüfen '
        'kann; die Fragen auf mehrere Aufrufe verteilen. Nichts gelöscht.');
  }
  for (final (id, _) in fragen) {
    final datensatz = Schreibdatensatz(moodle, Formularziel.frage(sammlung, id));
    if (datensatz.offen) return 'Frage $id: ${datensatz.blockedNotice}';
  }

  final geprueft = await loeschenPruefen(moodle, sammlung, fragen);
  final gefunden = [for (final g in geprueft) g.frage];
  final r = await _loeschRueckfrage(moodle, arbeitsordner, sammlung, gefunden);
  final benutzung = fragenInBenutzung(r.zeilen, gefunden);
  final freigegeben = {
    for (final g in geprueft) g.frage.id!: {'id': '${g.frage.id}', 'name': g.frage.name, 'xml': g.xml},
  };

  // Die Sicherung entsteht vor der Freigabe, damit der Dialog ihren Ort nennt;
  // sie wird vor dem Löschen noch einmal gegen den Stand geprüft.
  final sicherung = await fragenSichern(
      sicherungsOrdner, sammlung, [for (final g in geprueft) (id: g.frage.id!, xml: g.xml)]);
  void verwerfen() {
    final d = File(sicherung);
    if (d.existsSync()) d.deleteSync();
  }

  bool ja;
  try {
    ja = await freigaben.anfragen(FreigabeAnfrage(
      testziel: Testziel(cmids: [sammlung], loescht: [for (final f in gefunden) f.name]),
      titel: fragen.length == 1 ? 'Frage endgültig löschen?' : '${fragen.length} Fragen endgültig löschen?',
      punkte: [
        'Aus der Fragensammlung cmid $sammlung, jeweils mit allen Versionen:',
        for (final f in gefunden) '„${f.name}" (${f.typ}, questionid ${f.id}${f.idnummer == null ? '' : ', ${f.idnummer}'})',
        'Vorher gesichert als XML: $sicherung -- gesichert ist die aktuelle Version jeder Frage, nicht ihr '
            'Verlauf. Zurück kommt sie mit fragen_importieren.',
        'Steckt eine Frage in einem Test, löscht Moodle sie nicht, sondern verbirgt sie nur.',
        if (r.hinweis != null && r.hinweis!.isNotEmpty) 'Moodle fragt: ${r.hinweis}',
      ],
      vergleich: const [],
      knopf: 'Löschen',
      // Löschen fragt auf jeder Stufe, und hier jede Frage einzeln (E20).
      ab: Bestaetigungen.keine,
      abhaken: [
        for (final f in gefunden)
          'Ich habe geprüft: „${f.name}" (${f.typ}, questionid ${f.id}${f.idnummer == null ? '' : ', ${f.idnummer}'}) '
              '${benutzung.contains(f.id) ? 'steckt in einem Test; Moodle verbirgt sie nur und löscht sie nicht.' : 'wird mit allen Versionen endgültig gelöscht.'}',
      ],
    ));
    if (ja) {
      // Die Freigabe darf lange offen gewesen sein: Was freigegeben wurde,
      // muss das sein, was jetzt gelöscht würde (A3).
      try {
        final frisch = await loeschenPruefen(moodle, sammlung, fragen);
        for (var i = 0; i < frisch.length; i++) {
          if (frisch[i].xml != geprueft[i].xml) {
            throw MoodleFehler('Frage ${frisch[i].frage.id} „${frisch[i].frage.name}" ist nicht mehr, wie sie war');
          }
        }
      } on MoodleFehler catch (e) {
        throw MoodleFehler('Abgebrochen, nichts gelöscht: Seit der Freigabe hat sich etwas geändert (${e.meldung}). '
            'Neu lesen und neu freigeben lassen.');
      }
    }
  } catch (_) {
    verwerfen();
    rethrow;
  }
  if (!ja) {
    verwerfen();
    return nichtAusgefuehrt;
  }

  Schreibauftrag<({FrageKurz frage, String xml})> auftragFuer(
    ({FrageKurz frage, String xml}) g, {
    required bool mitSicherung,
  }) {
    Object? sendeFehler;
    String? detailZeile;
    final inBenutzung = benutzung.contains(g.frage.id);
    return Schreibauftrag<({FrageKurz frage, String xml})>(
      ziel: Formularziel.frage(sammlung, g.frage.id!),
      name: NameGeprueft(genannt: g.frage.name, inMoodle: (s) => s.frage.name, was: 'Frage ${g.frage.id}'),
      lesen: () async => (await loeschenPruefen(moodle, sammlung, [(g.frage.id!, g.frage.name)])).single,
      stand: (s) => {'id': '${s.frage.id}', 'name': s.frage.name, 'xml': s.xml},
      zielstand: (s) => {'id': '${s.frage.id}', 'zustand': inBenutzung ? 'verborgen' : 'geloescht'},
      anfrage: (_) => throw StateError('Gemeinsame Freigabe bereits erteilt.'),
      aktionen: (s) => [
        Schreibaktion('„${s.frage.name}" (${s.frage.id}) löschen', () async {
          final rueckfrage = await _loeschRueckfrage(moodle, arbeitsordner, sammlung, [s.frage]);
          return () async {
            try {
              await _loeschFormularAbsenden(moodle, rueckfrage);
            } catch (x) {
              sendeFehler = x;
              rethrow;
            }
          };
        }),
      ],
      pruefen: (s) async {
        // Bei Ablehnung oder E34-Fehler steht fest, dass nichts ankam.
        if (sendeFehler != null && fehlerfolge(sendeFehler!) != Fehlerfolge.offenHalten) return const Rueckprobe();
        final (zeile, ok, unklar) =
            await _loeschFrageZuruecklesen(moodle, sammlung, s.frage, inBenutzung: inBenutzung);
        if (unklar) throw MoodleFehler(zeile.trim());
        if (sendeFehler != null) {
          // Nach unklarem Ausgang nur eine Beobachtung für die Antwort, kein Urteil (E37).
          detailZeile = 'Moodle zeigt jetzt: ${zeile.trim()}';
          return const Rueckprobe();
        }
        if (ok) detailZeile = zeile;
        return Rueckprobe(abweichungen: ok ? const [] : [zeile.trim()]);
      },
      meldung: (s, wieGeplant) {
        final ort = 'Frage „${s.frage.name}" (${s.frage.id}) aus Sammlung $sammlung.';
        if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.offenHalten) {
          return 'Ausgang unklar: $ort';
        }
        if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.verwerfen) {
          return 'Nicht gelöscht: $ort';
        }
        if (wieGeplant && sendeFehler == null) {
          return 'Gelöscht: $ort';
        }
        return 'Nicht gelöscht: $ort';
      },
      nachsatz: (_) {
        final teile = <String>[
          if (mitSicherung) 'Sicherung (aktuelle Version jeder Frage, vor dem Löschen angelegt): $sicherung',
          if (detailZeile != null) detailZeile!,
        ];
        return teile.isEmpty ? null : teile.join('\n');
      },
    );
  }

  if (geprueft.length == 1) {
    final g = geprueft.single;
    final ergebnis = await schreibvorgangNachFreigabe(
      moodle,
      auftragFuer(g, mitSicherung: true),
      freigegeben: freigegeben[g.frage.id!]!,
    );
    return ergebnis.text;
  }

  // Jede Frage einzeln über den Schreibvorgang: So bekommt jede ihren eigenen
  // E37-Datensatz, und bei einem Teilausfall bleibt klar, was gelöscht wurde.
  final status = List.filled(geprueft.length, Aktionsstatus.nichtVersucht);
  final berichte = <String>[];
  var unklar = false;
  var alleVerified = true;
  for (final (i, g) in geprueft.indexed) {
    try {
      final ergebnis = await schreibvorgangNachFreigabe(
        moodle,
        auftragFuer(g, mitSicherung: false),
        freigegeben: freigegeben[g.frage.id!]!,
      );
      berichte.add(ergebnis.text);
      if (ergebnis.verified) {
        status[i] = Aktionsstatus.ausgefuehrt;
        continue;
      }
      alleVerified = false;
      final istUnklar = ergebnis.sperrhinweis != null || ergebnis.aktionen.contains(Aktionsstatus.unklar);
      if (istUnklar) unklar = true;
      status[i] = istUnklar
          ? Aktionsstatus.unklar
          : (ergebnis.aktionen.isNotEmpty ? ergebnis.aktionen.single : Aktionsstatus.gescheitert);
      break;
    } on MoodleFehler catch (x) {
      alleVerified = false;
      status[i] = Aktionsstatus.gescheitert;
      berichte.add('„${g.frage.name}" (${g.frage.id}): ${x.meldung}');
      break;
    }
  }
  final alleGut = alleVerified && status.every((s) => s == Aktionsstatus.ausgefuehrt);
  final offen = status.where((s) => s == Aktionsstatus.nichtVersucht).length;
  final zeilen = [
    alleGut
        ? 'Gelöscht: ${fragen.length} Frage(n) aus Sammlung $sammlung. verified: true'
        : unklar
            ? 'Ausgang unklar beim Löschen von ${fragen.length} Frage(n) aus Sammlung $sammlung. verified: false'
            : 'Nicht alles gelöscht: ${fragen.length} Frage(n) aus Sammlung $sammlung. verified: false',
    'Sicherung (aktuelle Version jeder Frage, vor dem Löschen angelegt): $sicherung',
    for (final (i, g) in geprueft.indexed)
      'Aktion ${i + 1}: ${status[i].wortlaut} – „${g.frage.name}" (${g.frage.id}) löschen',
    ...berichte,
    if (offen > 0)
      'Angehalten: $offen weitere Frage(n) wurden nicht angefasst, weil die letzte nicht eindeutig gut ausging.',
  ];
  return zeilen.join('\n');
}

/// Welche der Fragen laut Moodles Rückfrage in Benutzung sind. Gemessen auf
/// Moodle 5.1 (deutsche Oberfläche): Die Rückfrage steht in `#modal-body`,
/// jede Version in einer Zeile, getrennt mit `<br />`, als „Name v1"; Moodle
/// setzt vor jede benutzte Version ein `* `. Am Ende steht, ebenfalls mit
/// `* `, der Erklärsatz „* Fragen, die in Verwendung sind …", der zu keiner Frage
/// passt. Die ältere Schreibweise „Name (Version n)" wird weiter erkannt.
/// Die Zuordnung läuft über den ganzen Namen vor dem Versionszusatz; Fragen mit
/// gleichem Namen lassen sich so nicht trennen, dann gelten vorsichtig beide als
/// benutzt. Fehlt die Liste, gilt keine Frage als benutzt, und das Zurücklesen
/// entscheidet.
Set<int?> fragenInBenutzung(List<String> zeilen, List<FrageKurz> fragen) {
  final aus = <int?>{};
  for (final z in zeilen) {
    if (!z.startsWith('* ')) continue;
    final text = z.substring(2).trim();
    // Nur der Name davor zählt, damit „Frage" nicht „Frage 2" mitmeint.
    final name = RegExp(r'^(.*?)\s*(?:v\d+|\(Version\s*\d+\))$').firstMatch(text)?.group(1) ?? text;
    for (final f in fragen) {
      if (name == f.name.trim()) aus.add(f.id);
    }
  }
  return aus;
}

/// Exportiert jede genannte Frage einzeln und prüft ihren Namen; schreibt
/// nichts. Gibt die gefundenen Fragen in der genannten Reihenfolge, mit
/// ihrem Export (für die Sicherung).
Future<List<({FrageKurz frage, String xml})>> loeschenPruefen(
    MoodleZugang moodle, int sammlung, List<(int, String)> fragen) async {
  if (fragen.isEmpty) throw MoodleFehler('Keine Fragen genannt.');
  final ids = [for (final (id, _) in fragen) id];
  if (ids.toSet().length != ids.length) throw MoodleFehler('Eine Frage ist doppelt genannt.');
  final gefunden = <({FrageKurz frage, String xml})>[];
  for (final (id, name) in fragen) {
    final e = await frageExport(moodle, sammlung, id);
    final f = e.xml == null ? null : fragenAusXml(e.xml!).where((x) => x.id == id).firstOrNull;
    if (f == null) {
      throw MoodleFehler('Abgebrochen, nichts gelöscht: Frage $id ist in Sammlung $sammlung nicht zu finden '
          'oder lässt sich nicht exportieren${e.meldung.isEmpty ? '' : ' (Moodle: ${e.meldung})'}. Ohne Export '
          'gibt es keine Sicherung, und ohne Sicherung löscht die App nicht (verborgene Fragen lassen sich nicht '
          'exportieren). Nummern mit fragen_lesen prüfen.');
    }
    nameBestaetigen(name, f.name, 'Frage $id');
    gefunden.add((frage: f, xml: e.xml!));
  }
  // Der Einzelexport nimmt jede Version und prüft die Sammlung nicht: Eine ältere Version
  // würde als „aktuelle" gesichert, eine Frage aus einer anderen Sammlung gelöscht, obwohl
  // `sammlung` etwas anderes sagt. Gelöscht wird nur, was der Export der Kategorien dieser
  // Sammlung als neueste Version zeigt.
  final aktuell = await neuesteFragen(moodle, sammlung).map((f) => f.id).toSet();
  for (final g in gefunden) {
    if (!aktuell.contains(g.frage.id)) {
      throw MoodleFehler('Abgebrochen, nichts gelöscht: Frage ${g.frage.id} „${g.frage.name}" ist nicht die neueste '
          'Version einer Frage in Sammlung $sammlung (ältere Version oder andere Sammlung). Gebraucht wird die '
          'aktuelle questionid aus fragen_lesen dieser Sammlung.');
    }
  }
  return gefunden;
}

/// Moodles Rückfrage zum Löschen: ihr Formular oder ihr Bestätigungslink und
/// was sie zur Auswahl sagt. Die Rückfrage ändert nichts.
typedef _Rueckfrage = ({Antwort antwort, dom.Element? form, Uri? link, String? hinweis, String seite, List<String> zeilen});

Future<_Rueckfrage> _loeschRueckfrage(
    MoodleZugang moodle, String arbeitsordner, int sammlung, List<FrageKurz> fragen,
    {bool alleVersionen = true}) async {
  final ids = [for (final f in fragen) f.id!];
  // Die Rückfrage liegt danach im Arbeitsordner, damit sich nachsehen lässt,
  // was Moodle gefragt hat.
  final ordner = frageSammlungsOrdner(arbeitsordner, sammlung);
  await Directory(ordner).create(recursive: true);
  // Die Auswahl wie das Formular der Sammlung: q<id>=1 je Frage. returnurl
  // ist Pflicht, sonst bricht Moodle 5.1 die Rückfrage mit einem Fehler ab;
  // aufgerufen wird sie nicht (positivliste/fragen.dart, _loeschRueckfrage).
  final zurueck = Uri.encodeQueryComponent('/question/edit.php?cmid=$sammlung');
  final r = await moodle.lesen('/question/bank/deletequestion/delete.php?cmid=$sammlung&deleteselected=1'
      '&deleteall=${alleVersionen ? 1 : 0}&returnurl=$zurueck&${ids.map((i) => 'q$i=1').join('&')}');
  final seite = File(p.join(ordner, 'loeschen-rueckfrage.html'));
  await seite.writeAsString(r.text, encoding: utf8);
  final doc = html_parser.parse(r.text);
  final form = doc
      .querySelectorAll('form')
      .where((f) => f.querySelector('input[name="confirm"]') != null)
      .firstOrNull;
  // Erst nach `confirm` filtern, dann abbilden: Ein fremder Link, der nichts
  // bestätigt, soll nicht sperren. [link] ist ein Moodle-Pfad (E40).
  final link = doc
      .querySelectorAll('a[href*="deletequestion/delete.php"]')
      .map((a) => a.attributes['href'] ?? '')
      .where((h) => Uri.parse(h).queryParameters.containsKey('confirm'))
      .map((h) => Uri.parse(aktionsPfad(r, h)))
      .firstOrNull;
  if (form == null && link == null) {
    throw MoodleFehler('Moodle hat nicht nach einer Bestätigung gefragt, nichts gelöscht. Fehlt das Recht? '
        'Die Antwort liegt unter ${seite.path}.');
  }
  // Was die Bestätigung löschen würde, muss genau das Genannte sein.
  final bestaetigt = form != null
      ? form.querySelector('input[name="deleteselected"]')?.attributes['value']
      : link!.queryParameters['deleteselected'];
  final bestaetigtIds = (bestaetigt ?? '').split(',').map((x) => int.tryParse(x.trim())).toSet();
  if (bestaetigtIds.length != ids.length || !bestaetigtIds.containsAll(ids)) {
    throw MoodleFehler('Abgebrochen, nichts gelöscht: Moodles Bestätigung nennt andere Fragen ($bestaetigt) als '
        'die genannten (${ids.join(',')}). Die Rückfrage liegt unter ${seite.path}.');
  }
  // Was Moodle zur Auswahl sagt, etwa zu Fragen in Tests, mit in die Freigabe.
  final hinweis = (doc.querySelector('#modal-body') ?? doc.querySelector('.confirmation-message') ??
          doc.querySelector('#region-main .box'))
      ?.text
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  // Moodle trennt die Versionen mit <br />; das Zählen und Erkennen der benutzten
  // Versionen braucht die Zeilen einzeln (der flache Text oben verliert sie).
  final zeilen = [
    for (final t in (doc.querySelector('#modal-body')?.innerHtml ?? '').split(RegExp(r'<br\s*/?>')))
      html_parser.parseFragment(t).text?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '',
  ].where((z) => z.isNotEmpty).toList();
  return (antwort: r, form: form, link: link, hinweis: hinweis, seite: seite.path, zeilen: zeilen);
}

/// Sendet genau die Lösch-Rückfrage einmal ab und prüft die Antwort nach E37:
/// HTTP 403 und Fehlerseiten ohne Umleitung sind Ablehnungen ([FormularAbgelehnt]),
/// HTTP >= 500 bleibt unklar ([MoodleFehler]).
Future<void> _loeschFormularAbsenden(MoodleZugang moodle, _Rueckfrage r) async {
  // Absenden, wie Moodle es anbietet. Der Umleitung danach (auf die
  // Fragenübersicht, die Klarnamen zeigt) folgt die App nicht.
  final Antwort antwort;
  final form = r.form;
  if (form != null) {
    final felder = <MapEntry<String, String>>[
      for (final i in form.querySelectorAll('input[type="hidden"]'))
        if ((i.attributes['name'] ?? '').isNotEmpty) MapEntry(i.attributes['name']!, i.attributes['value'] ?? ''),
    ];
    // Ohne oder mit leerer action: an die Adresse der Rückfrage samt Query.
    final ziel = aktionsPfad(r.antwort, form.attributes['action'] ?? '');
    if ((form.attributes['method'] ?? 'get').toLowerCase() == 'post') {
      antwort = await moodle.senden(ziel, felder);
    } else {
      // Wie im Browser ersetzen die Felder eines GET-Formulars die Query.
      antwort = await moodle.aufrufen(
          Uri.parse(ziel).replace(queryParameters: {for (final e in felder) e.key: e.value}).toString());
    }
  } else {
    antwort = await moodle.aufrufen('${r.link!.path}?${r.link!.query}');
  }
  if (antwort.status == HttpStatus.forbidden) {
    throw FormularAbgelehnt(formularAbgelehnt(antwort.status, const []));
  }
  if (antwort.status >= 500) {
    throw MoodleFehler('Moodle antwortete beim Löschen mit HTTP ${antwort.status}.');
  }
  if (moodle.umleitungsziel(antwort) == null) {
    final d = html_parser.parse(antwort.text);
    final meldung = d
        .querySelectorAll('.alert-danger, .errormessage, .errorbox, .notifyproblem')
        .map((e) => e.text.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((t) => t.isNotEmpty)
        .join(' | ');
    if (meldung.isNotEmpty) {
      throw FormularAbgelehnt('Moodle hat das Löschen nicht angenommen: $meldung');
    }
  }
}

/// Liest eine einzelne Frage nach dem Löschen zurück.
/// Gemessen auf Moodle 5.1: Eine benutzte Frage verbirgt Moodle nur. Sie fehlt
/// dann im Export ihrer Kategorie, lässt sich aber weiter einzeln nach id
/// exportieren.
Future<(String, bool, bool)> _loeschFrageZuruecklesen(
  MoodleZugang moodle,
  int sammlung,
  FrageKurz f, {
  required bool inBenutzung,
  Future<Set<int?>> Function()? kategorienLesenFallsNoetig,
}) async {
  final e = await frageExport(moodle, sammlung, f.id!);
  if (e.xml == null && _frageFehlt.contains(e.fehlercode)) {
    return ('  gelöscht: „${f.name}" (${f.id})', true, false);
  }
  if (e.xml == null && inBenutzung) {
    // Nicht gemessen: ob Moodle den Einzelexport einer verborgenen Frage je ablehnt (auf
    // Moodle 5.1 liefert er sie). Hier zählt, dass sie laut Rückfrage benutzt war und der
    // Export nicht mehr „gibt es nicht" sagt; das gilt als unklar, nicht als erwartetes Ergebnis.
    return (
      '  nur verborgen: „${f.name}" (${f.id}) -- steckt in einem Test, Moodle hat sie nicht gelöscht, '
          'sondern verborgen (Export abgelehnt mit ${e.fehlercode ?? 'unbekanntem Fehler'}).',
      false,
      true,
    );
  }
  if (e.xml != null && inBenutzung) {
    final inKategorien = await (kategorienLesenFallsNoetig?.call() ??
        neuesteFragen(moodle, sammlung).map((x) => x.id).toSet());
    if (!inKategorien.contains(f.id)) {
      return (
        '  nur verborgen: „${f.name}" (${f.id}) -- steckt in einem Test, Moodle hat sie wie angekündigt '
            'nicht gelöscht, sondern in der Fragensammlung ausgeblendet.',
        true,
        false,
      );
    }
  }
  if (e.xml != null) {
    return (
      '  NOCH DA: „${f.name}" (${f.id}) -- ${inBenutzung ? 'steckt in einem Test und steht noch in ihrer Kategorie, ist also nicht einmal verborgen' : 'nicht als benutzt gemeldet und trotzdem nicht gelöscht'}.',
      false,
      false,
    );
  }
  return (
    '  UNKLAR: „${f.name}" (${f.id}) -- Export abgelehnt mit ${e.fehlercode ?? 'unbekanntem Fehler'}'
        '${e.meldung.isEmpty ? '' : ' (${e.meldung})'}',
    false,
    true,
  );
}

/// Sendet die Rückfrage ab und liest jede Frage nach. Gibt je Frage eine
/// Zeile und ob alle wirklich weg sind.
Future<(String, bool)> _loeschAbsenden(
    MoodleZugang moodle, int sammlung, List<FrageKurz> fragen, _Rueckfrage r,
    {Set<int?> inBenutzung = const {}}) async {
  await _loeschFormularAbsenden(moodle, r);

  final b = StringBuffer();
  var alleWeg = true;
  Set<int?>? inKategorien;
  for (final f in fragen) {
    final (zeile, ok, _) = await _loeschFrageZuruecklesen(
      moodle,
      sammlung,
      f,
      inBenutzung: inBenutzung.contains(f.id),
      kategorienLesenFallsNoetig: () async =>
          inKategorien ??= await neuesteFragen(moodle, sammlung).map((x) => x.id).toSet(),
    );
    if (!ok) alleWeg = false;
    b.writeln(zeile);
  }
  return (b.toString(), alleWeg);
}

/// Löscht bereits geprüfte Fragen ohne eigene Freigabe -- für frage_ersetzen,
/// dessen Freigabe das Löschen schon zeigt. Moodles Rückfrage wird erst jetzt
/// geholt, weil sie davon abhängt, ob die Frage noch in einem Test steckt.
///
/// Mit [alleVersionen] false wählt die Rückfrage nur die genannte Version
/// (`deleteall=0`), nicht den ganzen Fragenbank-Eintrag mit seinem Verlauf --
/// so löscht die Rundlaufprobe (rundlaufprobe.dart) ihre Probeversion.
Future<(String, bool)> loeschenOhneFreigabe(
        MoodleZugang moodle, String arbeitsordner, int sammlung, List<FrageKurz> fragen,
        {bool alleVersionen = true}) async =>
    _loeschAbsenden(
        moodle, sammlung, fragen, await _loeschRueckfrage(moodle, arbeitsordner, sammlung, fragen, alleVersionen: alleVersionen));
