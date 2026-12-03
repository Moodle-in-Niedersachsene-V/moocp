// Fortschrittsliste (mod_checklist): Werkzeuge fortschrittsliste_lesen und
// fortschrittsliste_aendern. Nur die EINTRÄGE -- wer abgehakt hat, steht auf
// der Berichtsseite (report.php, gesperrt), und eine Adresse mit studentid ist
// ebenfalls gesperrt.
//
// Gemessen in den Browser-Skills (17.09.2026): Die Eintragsliste steht auf
// /mod/checklist/edit.php. Deren Formulare sind KEINE mforms; neue Einträge
// (action=additem) und geänderte (updateitem, ohne action) gehen per POST.
// Die übrigen Aktionen sind Links mit sesskey (action=deleteitem,
// moveitemup …) -- Löschen fragt dort NICHT nach, es löscht sofort; die
// Freigabe steht deshalb in der App davor. Moodle nimmt jede Einrücktiefe,
// auch einen Sprung über mehrere Stufen; mehr als eine Stufe unter dem
// Vorgänger ergibt eine unlesbare Liste, deshalb wird darauf begrenzt.
// edit.php beantwortet jede Aktion mit derselben Seite, ob sie gewirkt hat oder
// nicht (mod_checklist, process_edit_actions): Ob Moodle etwas getan hat, sagt
// nur die Liste danach.

import 'dart:convert';

import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'formular_schreiben.dart';
import 'formular_lesen.dart' show Formularziel;
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';

class Eintrag {
  Eintrag(this.id, this.text, this.zustand, this.tiefe, this.link);
  final int id;
  final String text;

  /// pflicht, optional, ueberschrift -- abgelesen an den angebotenen Aktionen.
  final String zustand;
  final int tiefe;
  final String? link;
}

/// Aktionen, die Moodle als Link anbietet (gemessen), mit ihrem Namen im Werkzeug.
const Map<String, String> listenAktionen = {
  'loeschen': 'deleteitem',
  'hoch': 'moveitemup',
  'runter': 'moveitemdown',
  'einruecken': 'indentitem',
  'ausruecken': 'unindentitem',
  'pflicht': 'makerequired',
  'optional': 'makeoptional',
  'ueberschrift': 'makeheading',
};

Future<List<Eintrag>> eintraegeLesen(MoodleZugang moodle, int cmid) async {
  final r = await moodle.lesen('/mod/checklist/edit.php?id=$cmid');
  // Eine Fehlerseite hat keine Einträge und läse sich sonst als leere Liste --
  // nach einem Löschen also als Erfolg.
  if (r.status != 200) throw MoodleFehler('Die Fortschrittsliste cmid $cmid ließ sich nicht lesen (HTTP ${r.status}).');
  return eintraegeAuswerten(r.text);
}

/// Die Einträge aus der Seite edit.php.
List<Eintrag> eintraegeAuswerten(String seite) {
  final d = html_parser.parse(seite);
  final aus = <Eintrag>[];
  for (final a in d.querySelectorAll('a[href*="action=edititem"]')) {
    final zeile = a.parent?.localName == 'li' ? a.parent! : (a.parent?.parent ?? a.parent!);
    var li = a.parent;
    while (li != null && li.localName != 'li') {
      li = li.parent;
    }
    final z = li ?? zeile;
    final eigen = Uri.parse(a.attributes['href'] ?? '').queryParameters;
    final aktionen = [
      for (final x in z.querySelectorAll('a[href*="action="]')) Uri.parse(x.attributes['href'] ?? '').queryParameters['action']
    ];
    // Der Text steht im <label>; li.text nähme die Aktionslinks mit.
    final text = (z.querySelector('label')?.text ?? z.text).replaceAll(RegExp(r'\s+'), ' ').trim();
    final link = z
        .querySelectorAll('a[href]')
        .where((x) => !RegExp(r'[?&]action=').hasMatch(x.attributes['href'] ?? ''))
        .firstOrNull
        ?.attributes['href'];
    // Jede Stufe ist ein weiteres <ol class="checklist"> um das <li>; das
    // äußerste trägt zusätzlich checklist-extendedit, und dort hört die
    // Zählung auf -- es zählt also schon nicht mit (gemessen 17.09.2026).
    var tiefe = 0;
    for (var e = z.parent; e != null && !e.classes.contains('checklist-extendedit'); e = e.parent) {
      if (e.localName == 'ol' && e.classes.contains('checklist')) tiefe++;
    }
    aus.add(Eintrag(
      int.parse(eigen['itemid'] ?? '0'),
      text,
      aktionen.contains('makeoptional')
          ? 'pflicht'
          : aktionen.contains('makeheading')
              ? 'optional'
              : aktionen.contains('makerequired')
                  ? 'ueberschrift'
                  : '?',
      tiefe,
      link,
    ));
  }
  return aus;
}

/// Rückleseprobe einer Listenaktion: Hat sich am Eintrag geändert, was die
/// Aktion ändern soll? Moodle antwortet auf jeden Aufruf mit derselben Seite,
/// auch wenn nichts geschehen ist.
String listenaktionPruefen(String art, int id, List<Eintrag> vorher, List<Eintrag> nachher) {
  final v = vorher.where((e) => e.id == id).firstOrNull;
  final n = nachher.where((e) => e.id == id).firstOrNull;
  if (art == 'loeschen') return n == null ? 'gelöscht' : 'NOCH DA';
  if (v == null || n == null) return 'NICHT GEFUNDEN';
  final ok = switch (art) {
    'einruecken' => n.tiefe == v.tiefe + 1,
    'ausruecken' => n.tiefe == v.tiefe - 1,
    'hoch' => nachher.indexOf(n) < vorher.indexOf(v),
    'runter' => nachher.indexOf(n) > vorher.indexOf(v),
    'pflicht' => n.zustand == 'pflicht',
    'optional' => n.zustand == 'optional',
    'ueberschrift' => n.zustand == 'ueberschrift',
    _ => false,
  };
  if (ok) return 'ausgeführt';
  return switch (art) {
    'einruecken' || 'ausruecken' => 'NICHT ausgeführt (Tiefe ${v.tiefe} -> ${n.tiefe})',
    'hoch' || 'runter' => 'NICHT ausgeführt (Position ${vorher.indexOf(v) + 1} -> ${nachher.indexOf(n) + 1})',
    _ => 'NICHT ausgeführt (Zustand ${v.zustand} -> ${n.zustand})',
  };
}

/// Die Art, die ein neuer Eintrag bekommen soll (`zustand`), oder null für
/// die Vorgabe. Unbekanntes bricht ab, bevor gefragt wird.
String? _neuerZustand(Map<String, Object?> a) {
  final z = a['zustand'];
  if (z == null) return null;
  if (z is! String || !const {'pflicht', 'optional', 'ueberschrift'}.contains(z)) {
    throw MoodleFehler('zustand „$z" gibt es nicht. Möglich: pflicht, optional, ueberschrift.');
  }
  return z;
}

String _liste(List<Eintrag> l) => l.isEmpty
    ? '  (keine Einträge)'
    : [for (final e in l) '  ${'  ' * e.tiefe}${e.id} „${e.text}" [${e.zustand}]${e.link == null ? '' : ' -> ${e.link}'}'].join('\n');

Future<String> fortschrittslisteLesen(MoodleZugang moodle, int cmid) async {
  final l = await eintraegeLesen(moodle, cmid);
  return 'Fortschrittsliste cmid $cmid: ${l.length} Einträge (id „Text" [Zustand] -> Link)\n${_liste(l)}\n'
      'Nur die Einträge; wer abgehakt hat, liest die App nicht.';
}

/// Alles an der Liste, was sich vergleichen lässt, samt Reihenfolge.
String _abbild(List<Eintrag> l) => jsonEncode([for (final e in l) [e.id, e.text, e.zustand, e.tiefe, e.link]]);

/// Sendet genau eine Anfrage und liest die Liste danach. Scheitert das Lesen,
/// ist der Ausgang unklar, gleich woran: Die Anfrage ist schon draußen.
Future<(Antwort, List<Eintrag>)> _sendenUndLesen(
    MoodleZugang moodle, int cmid, Future<Antwort> Function() senden) async {
  final antwort = await senden();
  // Auch ein schon sichtbarer Eintrag belegt bei HTTP 500 keinen abgeschlossenen
  // Auftrag. Vor weiteren Teilschritten stoppen; der Schreibvorgang liest zurück.
  if (antwort.status >= 500) throw MoodleFehler('Moodle antwortete beim Ändern der Liste mit HTTP ${antwort.status}.');
  try {
    return (antwort, await eintraegeLesen(moodle, cmid));
  } catch (x) {
    // Auch SitzungAbgelaufen und SchutzPruefung sind hier Rücklesefehler.
    // Der Schreibausgang bleibt offen (E37). Eine Übergabe nach E34 kann
    // diesen bereits gesendeten Schritt nicht fortsetzen.
    throw MoodleFehler('Nach dem Schreiben ließ sich die Liste nicht lesen: '
        '${x is MoodleFehler ? x.meldung : '${x.runtimeType}'}');
  }
}

/// Der Fehler einer Anfrage, nach der die Liste aussieht wie davor: Moodle hat
/// geantwortet und nichts getan. Ab HTTP 500 kann das Speichern noch laufen.
MoodleFehler _ohneWirkung(Antwort a) {
  final meldung = 'Moodle hat die Liste nicht geändert (HTTP ${a.status}).';
  return a.status >= 500 ? MoodleFehler(meldung) : FormularAbgelehnt(meldung);
}

typedef _Listenstand = ({Formular einstellungen, List<Eintrag> eintraege});

Future<String> fortschrittslisteAendern(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required String name, required List<Map<String, Object?>> aktionen}) async {
  if (aktionen.isEmpty) throw MoodleFehler('Keine Aktionen angegeben.');
  final zeilen = <String>[];
  // Je Aktion, was an ihr abweicht; null heißt zurückgelesen und wie geplant.
  // Was gar nicht an die Reihe kam, bleibt „nicht bestätigt".
  final offen = List<String?>.generate(aktionen.length, (i) => 'Aktion ${i + 1}: nicht bestätigt');
  List<Eintrag>? zuletzt;

  String text(List<Eintrag> l, Object? id) =>
      l.where((e) => '${e.id}' == '$id').firstOrNull?.text ?? '(Eintrag $id gibt es nicht!)';

  String beschreibung(List<Eintrag> l, Map<String, Object?> a) => switch (a['art']) {
        'neu' => 'neu „${a['text']}"',
        _ => '${a['art']} ${a['eintrag']} („${text(l, a['eintrag'])}")',
      };

  Eintrag vorhanden(List<Eintrag> l, Object? id) =>
      l.where((e) => '${e.id}' == '$id').firstOrNull ?? (throw MoodleFehler('Eintrag $id gibt es nicht.'));

  Future<Future<void> Function()> vorbereiten(int i, Schreibaktion aktion) async {
    final a = aktionen[i];
    final s = await moodle.sesskey();
    final jetzt = await eintraegeLesen(moodle, cmid);
    Future<Antwort> aktionslink(int id, String art) =>
        moodle.aufrufen('/mod/checklist/edit.php?id=$cmid&sesskey=$s&itemid=$id&action=${listenAktionen[art]}');

    /// Hält die Abweichung fest und stoppt die Liste der Aktionen.
    void urteil(bool ok, String zeile, Antwort antwort, List<Eintrag> davor, List<Eintrag> danach) {
      zeilen.add(zeile);
      offen[i] = ok ? null : zeile;
      if (ok) return;
      if (_abbild(davor) == _abbild(danach)) throw _ohneWirkung(antwort);
      aktion.teilweise = true;
      // Bei einem Serverfehler ab HTTP 500 kann die Anfrage trotz des
      // abweichenden Zwischenstands noch wirken (E37).
      throw antwort.status >= 500 ? MoodleFehler(zeile) : FormularAbgelehnt(zeile);
    }

    switch (a['art']) {
      case 'neu':
        final hoechstens = jetzt.isEmpty ? 0 : jetzt.last.tiefe + 1;
        final tiefe = ((a['tiefe'] as num?)?.toInt() ?? 0).clamp(0, hoechstens);
        return () async {
          final (antwort, nach) = await _sendenUndLesen(
              moodle,
              cmid,
              () => moodle.senden('/mod/checklist/edit.php', [
                    MapEntry('id', '$cmid'),
                    MapEntry('sesskey', s),
                    const MapEntry('action', 'additem'),
                    MapEntry('indent', '$tiefe'),
                    MapEntry('displaytext', '${a['text']}'),
                    MapEntry('linkurl', '${a['link'] ?? ''}'),
                    const MapEntry('additem', '1'),
                  ]));
          final neu = nach.where((e) => !jetzt.any((v) => v.id == e.id)).toList();
          urteil(
              neu.length == 1,
              'Neu „${a['text']}": ${neu.length == 1 ? 'id ${neu.single.id}, Tiefe ${neu.single.tiefe}' : 'NICHT eindeutig angekommen'}',
              antwort,
              jetzt,
              nach);
          aktion.teilweise = true;
          // Die Art setzt Moodle nicht beim Anlegen, sondern über dieselbe
          // Aktion wie bei einem vorhandenen Eintrag -- jetzt, wo die id
          // bekannt ist. So braucht eine Liste mit Überschriften keinen
          // zweiten Aufruf und keine zweite Freigabe.
          final zustand = _neuerZustand(a);
          if (zustand == null || neu.single.zustand == zustand) return;
          final id = neu.single.id;
          offen[i] = '$zustand $id: nicht bestätigt';
          final (antwort2, danach) = await _sendenUndLesen(moodle, cmid, () => aktionslink(id, zustand));
          final r = listenaktionPruefen(zustand, id, nach, danach);
          urteil(r == 'ausgeführt', '$zustand $id: $r', antwort2, nach, danach);
        };
      case 'aendern':
        final alt = vorhanden(jetzt, a['eintrag']);
        return () async {
          final (antwort, nach) = await _sendenUndLesen(
              moodle,
              cmid,
              () => moodle.senden('/mod/checklist/edit.php', [
                    MapEntry('id', '$cmid'),
                    MapEntry('itemid', '${alt.id}'),
                    MapEntry('sesskey', s),
                    MapEntry('displaytext', '${a['text']}'),
                    MapEntry('linkurl', a.containsKey('link') ? '${a['link'] ?? ''}' : alt.link ?? ''),
                    const MapEntry('updateitem', '1'),
                  ]));
          final ok = nach.where((e) => e.id == alt.id).firstOrNull?.text == nameNormal('${a['text']}');
          urteil(ok, 'Eintrag ${alt.id}: ${ok ? 'geändert' : 'NICHT wie gewünscht'}', antwort, jetzt, nach);
        };
      default:
        final art = '${a['art']}';
        final id = vorhanden(jetzt, (a['eintrag'] as num).toInt()).id;
        return () async {
          final (antwort, nach) = await _sendenUndLesen(moodle, cmid, () => aktionslink(id, art));
          final r = listenaktionPruefen(art, id, jetzt, nach);
          urteil(r == 'ausgeführt' || r == 'gelöscht', '$art $id: $r', antwort, jetzt, nach);
        };
    }
  }

  Schreibaktion listenaktion(List<Eintrag> eintraege, int i, Map<String, Object?> a) {
    late final Schreibaktion aktion;
    aktion = Schreibaktion(beschreibung(eintraege, a), () => vorbereiten(i, aktion));
    return aktion;
  }

  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Listenstand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.einstellungen.name, was: 'cmid $cmid'),
      lesen: () async {
        final eintraege = await eintraegeLesen(moodle, cmid);
        return (einstellungen: await formularHolen(moodle, '/course/modedit.php?update=$cmid'), eintraege: eintraege);
      },
      // Die ganze Liste: Position und Einrücktiefe eines Schritts hängen an den
      // Nachbarn.
      stand: (s) => {'eintraege': _abbild(s.eintraege)},
      zielstand: (_) => {'aktionen': jsonEncode(aktionen)},
      anfrage: (s) async {
        final kurs = s.einstellungen.kurs;
        final punkte = <String>[
          'Fortschrittsliste „${s.einstellungen.name}" (cmid $cmid'
              '${kurs == null ? '' : ', ${await kursBezeichnung(moodle, kurs)}'})',
          for (final a in aktionen)
            switch (a['art']) {
              'neu' => 'Neuer Eintrag „${a['text']}"${a['link'] == null ? '' : ' mit Link ${a['link']}'}'
                  '${_neuerZustand(a) == null ? '' : ' (${_neuerZustand(a)})'}',
              'aendern' => '„${text(s.eintraege, a['eintrag'])}" wird „${a['text']}"',
              final String art when listenAktionen.containsKey(art) => '$art: „${text(s.eintraege, a['eintrag'])}"',
              _ => throw MoodleFehler(
                  'Unbekannte Aktion „${a['art']}". Möglich: neu, aendern, ${listenAktionen.keys.join(", ")}.'),
            },
        ];
        return FreigabeAnfrage(
            titel: 'Fortschrittsliste ändern?', punkte: punkte, vergleich: const [], knopf: 'Ändern',
            ab: await fuellenAb(moodle, kurs, [cmid]));
      },
      aktionen: (s) => [
        for (final (i, a) in aktionen.indexed)
          listenaktion(s.eintraege, i, a),
      ],
      pruefen: (_) async {
        zuletzt = await eintraegeLesen(moodle, cmid);
        return Rueckprobe(abweichungen: [...offen.nonNulls]);
      },
      meldung: (_, wieGeplant) => 'Fortschrittsliste cmid $cmid ${wieGeplant ? 'geändert' : 'nicht wie geplant'}.',
      nachsatz: (_) => [
        ...zeilen,
        if (zuletzt case final l?) '\nJetzt:\n${_liste(l)}',
      ].join('\n'),
    ),
  );
  return ergebnis.text;
}
