// Board (mod_board) und Kanban-Board (mod_kanban): Werkzeuge board_lesen,
// board_aendern, kanban_lesen, kanban_aendern.
//
// Board: Spalten von der Lehrkraft sind Kursinhalt, Notizen sind Beiträge
// einzelner Personen -- jede trägt eine userid. Die App gibt deshalb nur die
// EIGENEN Notizen heraus und zählt die anderen; ändern und löschen kann sie
// nur eigene. Export und das Board einer einzelnen Person (ownerid≠0) sind
// gesperrt. Eine Spalte zu löschen nimmt ALLE Notizen darin mit, auch die
// anderer -- nur leere Spalten, oder ausdrücklich mit_notizen.
// Gemessen (22.09.2026): Lesen über mod_board_get_board {id, ownerid 0,
// groupid 0}; Spalten und Notizen entstehen über Formulare unter
// /mod/board/*_ajax.php (ein leerer POST liefert {status: render, html},
// der gefüllte speichert: {status: submitted}); löschen, verschieben,
// sperren über Webservices, alle ohne Rückfrage. Die Board-ID steht auf der
// Ansichtsseite im Aufruf initialize("<boardid>", <ownerid>, <groupid>).
//
// Kanban: das gemeinsame Kursboard, kooperativer Inhalt wie ein Wiki.
// Nicht herausgegeben wird, wer eine Karte angelegt hat, wem sie zugewiesen
// ist, die Nutzerliste, Diskussionen und der Verlauf. Persönliche Boards
// (userid≠0) und der Export sind gesperrt. Lesen über
// mod_kanban_get_kanban_content_init; Änderungen über mod_kanban_<aktion>
// {cmid, boardid, data}; Titel und Beschreibung über die dynamischen
// Formulare edit_card_form und edit_column_form. Die Board-ID steht als
// data-id am Container .mod_kanban_render_container.

import 'dart:convert';

import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'senden.dart';

// ---------------------------------------------------------------------------
// Board
// ---------------------------------------------------------------------------

class BoardSpalte {
  BoardSpalte(this.id, this.name, this.gesperrt, this.notizen, this.eigene);
  final int id;
  final String name;
  final bool gesperrt;
  final int notizen;

  /// Eigene Notizen: (noteid, Titel, Inhalt).
  final List<(int, String, String)> eigene;
}

Future<(int, int)> _boardId(MoodleZugang moodle, int cmid) async {
  final t = (await moodle.lesen('/mod/board/view.php?id=$cmid')).text;
  final m = RegExp(r'mod_board/main[\s\S]{0,200}?initialize\("(\d+)",\s*(\d+),\s*(\d+)\)').firstMatch(t);
  if (m == null) throw MoodleFehler('Auf /mod/board/view.php?id=$cmid steht kein Board.');
  if (m.group(2) != '0') {
    throw MoodleFehler('Dieses Board zeigt das Board EINER Person (Einzelnutzermodus) -- dort liest und schreibt die App nichts.');
  }
  return (int.parse(m.group(1)!), int.parse(m.group(3)!));
}

Future<List<BoardSpalte>> _board(MoodleZugang moodle, int boardid) async {
  if (moodle.eigeneId == null) await moodle.eigeneIdErmitteln();
  final roh = await moodle.dienst('mod_board_get_board', {'id': boardid, 'ownerid': 0, 'groupid': 0});
  // Eine leere Liste hieße in der Rückleseprobe „alles gelöscht".
  if (roh is! List) throw MoodleFehler('Board: unerwartete Antwort.');
  return [
    for (final s in roh)
      if (s is Map)
        BoardSpalte(
          (s['id'] as num).toInt(),
          '${s['name'] ?? ''}',
          s['locked'] == true || s['locked'] == 1,
          (s['notes'] as List? ?? const []).length,
          [
            for (final n in (s['notes'] as List? ?? const []))
              if (n is Map && '${n['userid']}' == '${moodle.eigeneId}')
                ((n['id'] as num).toInt(), '${n['heading'] ?? ''}', '${n['content'] ?? ''}')
          ],
        )
  ];
}

String _boardText(List<BoardSpalte> l) => [
      for (final s in l)
        '  Spalte ${s.id} „${s.name}"${s.gesperrt ? ' [gesperrt]' : ''}: ${s.notizen} Notiz(en)'
            '${s.eigene.isEmpty ? '' : ', eigene: ${s.eigene.map((n) => '${n.$1} „${n.$2}"').join(', ')}'}'
    ].join('\n');

Future<String> boardLesen(MoodleZugang moodle, int cmid) async {
  final (boardid, _) = await _boardId(moodle, cmid);
  final l = await _board(moodle, boardid);
  return 'Board cmid $cmid (boardid $boardid): ${l.length} Spalten\n${_boardText(l)}\n'
      'Notizen anderer werden nur gezählt, nie gelesen -- das sind Beiträge einzelner Personen.';
}

/// Der Fingerabdruck eines Textes aus Moodle: der sichtbare Text und die Ziele
/// seiner Links und Bilder. Das übrige HTML bleibt außen vor, weil Moodles
/// Filter darin Kennungen erzeugen können, die sich bei jedem Abruf ändern.
String _inhaltsStand(String html) {
  final f = html_parser.parseFragment(html);
  return [
    nameNormal(f.text ?? ''),
    for (final e in f.querySelectorAll('[href], [src]')) e.attributes['href'] ?? e.attributes['src'],
  ].join('\n');
}

/// Ein Formular unter /mod/board/*_ajax.php: leer holen und füllen; zurück
/// kommt das Speichern.
Future<Future<void> Function()> _ajaxFormular(MoodleZugang moodle, String adresse, Map<String, String> werte) async {
  final leer = jsonDecode((await moodle.senden(adresse, const [])).text) as Map;
  final daten = leer['data'];
  if (daten is! Map || daten['status'] != 'render') throw MoodleFehler('Kein Formular unter ${adresse.split('?').first}.');
  final form = html_parser.parse('${daten['html']}');
  final f = formularFelder(form.querySelector('form') ?? form.body!);
  for (final e in werte.entries) {
    setze(f, e.key, e.value);
  }
  return () async {
    final voll = jsonDecode((await formularSenden(moodle, adresse, f)).text) as Map;
    final d2 = voll['data'];
    final status = d2 is Map ? d2['status'] : null;
    if (status == 'submitted') return;
    final meldung = 'Nicht gespeichert (${adresse.split('?').first}).';
    // Nur das erneut gezeigte Formular belegt, dass nichts gespeichert ist. Eine
    // Fehlerantwort kann auch nach dem Speichern entstehen.
    throw status == 'render' ? FormularAbgelehnt(meldung) : MoodleFehler(meldung);
  };
}

typedef _BoardStand = ({Formular einstellungen, int boardid, int gruppe, List<BoardSpalte> spalten});

/// Je Aktion der Satz der Freigabe; wirft, wenn sich eine nicht ausführen lässt.
List<String> _boardPunkte(List<BoardSpalte> spalten, List<Map<String, Object?>> aktionen) {
  BoardSpalte spalte(Object? id) => spalten.firstWhere((s) => '${s.id}' == '$id',
      orElse: () => throw MoodleFehler('Spalte $id gibt es nicht. Vorhanden:\n${_boardText(spalten)}'));
  (int, String, String) eigene(Object? id) => spalten.expand((s) => s.eigene).firstWhere((n) => '${n.$1}' == '$id',
      orElse: () => throw MoodleFehler('Notiz $id ist keine eigene Notiz -- Notizen anderer ändert und löscht die App nicht.'));
  return [
    for (final a in aktionen)
      switch (a['art']) {
        'spalte_neu' => 'Neue Spalte „${a['name']}"',
        'spalte_umbenennen' => 'Spalte „${spalte(a['spalte']).name}" heißt dann „${a['name']}"',
        'spalte_loeschen' => () {
            final s = spalte(a['spalte']);
            if (s.notizen > 0 && a['mit_notizen'] != true) {
              throw MoodleFehler('Spalte „${s.name}" enthält ${s.notizen} Notizen -- Beiträge von Personen. Nur mit mit_notizen: true.');
            }
            return 'Spalte „${s.name}" LÖSCHEN${s.notizen > 0 ? ' samt ${s.notizen} Notizen (auch von anderen)' : ''}';
          }(),
        'spalte_verschieben' => 'Spalte „${spalte(a['spalte']).name}" an Position ${a['position']}',
        'spalte_sperren' => 'Spalte „${spalte(a['spalte']).name}" ${a['gesperrt'] == false ? 'freigeben' : 'sperren'}',
        'notiz_neu' => 'Eigene Notiz „${a['titel'] ?? ''}" in „${spalte(a['spalte']).name}"',
        'notiz_aendern' => 'Eigene Notiz „${eigene(a['notiz']).$2}" ändern',
        'notiz_loeschen' => 'Eigene Notiz „${eigene(a['notiz']).$2}" löschen',
        _ => throw MoodleFehler('Unbekannte Aktion „${a['art']}". Möglich: spalte_neu, spalte_umbenennen, spalte_loeschen, '
            'spalte_verschieben, spalte_sperren, notiz_neu, notiz_aendern, notiz_loeschen.'),
      }
  ];
}

/// Die Namen dessen, was [aktionen] löschen (Testziel), auch alles, was eine
/// Spalte mitnimmt. Was sich nicht findet oder nicht gelesen ist (Notizen
/// anderer), bleibt leer und ist damit nie eine eigene Probe.
List<String> _boardLoescht(List<BoardSpalte> spalten, List<Map<String, Object?>> aktionen) {
  final namen = <String>[];
  for (final a in aktionen) {
    if (a['art'] == 'spalte_loeschen') {
      final x = spalten.where((x) => '${x.id}' == '${a['spalte']}').firstOrNull;
      namen.add(x?.name ?? '');
      if (x == null) continue;
      namen.addAll(x.eigene.map((n) => n.$2));
      if (x.notizen > x.eigene.length) namen.add('');
    } else if (a['art'] == 'notiz_loeschen') {
      namen.add(spalten.expand((x) => x.eigene).where((n) => '${n.$1}' == '${a['notiz']}').firstOrNull?.$2 ?? '');
    }
  }
  return namen;
}

/// Worauf sich die Freigabe bezieht: die genannten Spalten und eigenen Notizen
/// und die Zahl der Notizen in zu löschenden Spalten. Was andere sonst auf das
/// Board schreiben, zählt nicht -- sonst ließe es sich nicht ändern, während
/// eine Klasse daran arbeitet.
Map<String, String> _boardStand(_BoardStand s, List<Map<String, Object?>> aktionen) {
  final m = {'board': '${s.boardid}/${s.gruppe}'};
  for (final a in aktionen) {
    final art = '${a['art']}';
    if (art == 'notiz_aendern' || art == 'notiz_loeschen') {
      final n = s.spalten.expand((x) => x.eigene).where((n) => '${n.$1}' == '${a['notiz']}').firstOrNull;
      m['notiz ${a['notiz']}'] = n == null ? 'fehlt' : jsonEncode([n.$2, _inhaltsStand(n.$3)]);
    } else if (art != 'spalte_neu') {
      final x = s.spalten.where((x) => '${x.id}' == '${a['spalte']}').firstOrNull;
      m['spalte ${a['spalte']}'] = x?.name ?? 'fehlt';
      if (art == 'spalte_loeschen') m['notizen in Spalte ${a['spalte']}'] = '${x?.notizen}';
      if (art == 'spalte_sperren') m['Sperre der Spalte ${a['spalte']}'] = '${x?.gesperrt}';
      if (art == 'spalte_verschieben') m['Reihenfolge der Spalten'] = s.spalten.map((x) => x.id).join(',');
    }
  }
  return m;
}

/// Bereitet eine Aktion vor und gibt ihr Senden zurück (siehe [Schreibaktion]).
Future<Future<void> Function()> _boardSchritt(MoodleZugang moodle, _BoardStand s, Map<String, Object?> a) async {
  int? zahl(String feld) => a[feld] is num ? (a[feld] as num).toInt() : null;
  Future<Future<void> Function()> dienst(String name, Map<String, Object?> args) async {
    await moodle.sesskey();
    return () async => await dienstSchreiben(moodle, name, args);
  }

  switch (a['art']) {
    case 'spalte_neu':
      return _ajaxFormular(moodle, '/mod/board/column_create_ajax.php?boardid=${s.boardid}', {'name': '${a['name']}'});
    case 'spalte_umbenennen':
      return _ajaxFormular(moodle, '/mod/board/column_update_ajax.php?id=${zahl('spalte')}', {'name': '${a['name']}'});
    case 'spalte_loeschen':
      return dienst('mod_board_delete_column', {'id': zahl('spalte')});
    case 'spalte_verschieben':
      return dienst('mod_board_move_column', {'id': zahl('spalte'), 'sortorder': zahl('position') ?? 0});
    case 'spalte_sperren':
      return dienst('mod_board_lock_column', {'id': zahl('spalte'), 'status': a['gesperrt'] != false});
    case 'notiz_neu':
      return _ajaxFormular(moodle, '/mod/board/note_create_ajax.php?columnid=${zahl('spalte')}&ownerid=0&groupid=${s.gruppe}',
          {'heading': '${a['titel'] ?? ''}', 'content': '${a['inhalt'] ?? ''}', 'mediatype': '0'});
    case 'notiz_aendern':
      // Das Formular kommt mit dem Gespeicherten vorbefüllt, samt Anhang; es
      // wird erst nach den früheren Aktionen geholt. Nur Genanntes überschreiben.
      return _ajaxFormular(moodle, '/mod/board/note_update_ajax.php?id=${zahl('notiz')}', {
        if (a['titel'] != null) 'heading': '${a['titel']}',
        if (a['inhalt'] != null) 'content': '${a['inhalt']}',
      });
    default: // notiz_loeschen; Unbekanntes weist schon die Freigabe ab.
      return dienst('mod_board_delete_note', {'id': zahl('notiz')});
  }
}

Future<String> boardAendern(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required String name, required List<Map<String, Object?>> aktionen}) async {
  if (aktionen.isEmpty) throw MoodleFehler('Keine Aktion genannt -- nichts geändert.');
  List<BoardSpalte>? nachher;
  Probe? probe;
  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_BoardStand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.einstellungen.name, was: 'cmid $cmid'),
      lesen: () async {
        final (boardid, gruppe) = await _boardId(moodle, cmid);
        final spalten = await _board(moodle, boardid);
        final f0 = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
        return (einstellungen: f0, boardid: boardid, gruppe: gruppe, spalten: spalten);
      },
      stand: (s) => _boardStand(s, aktionen),
      zielstand: (_) => {'aktionen': jsonEncode(aktionen)},
      anfrage: (s) async {
        final punkte = _boardPunkte(s.spalten, aktionen);
        final f0 = s.einstellungen;
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [f0.kurs], loescht: _boardLoescht(s.spalten, aktionen)),
          titel: 'Board ändern?',
          punkte: [
            'Board „${f0.name}" (cmid $cmid${f0.kurs == null ? '' : ', ${await kursBezeichnung(moodle, f0.kurs!)}'})',
            ...punkte,
          ],
          vergleich: const [],
          knopf: 'Ändern',
          ab: await fuellenAb(moodle, f0.kurs, [cmid]),
        );
      },
      aktionen: (s) {
        final punkte = _boardPunkte(s.spalten, aktionen);
        return [for (final (i, a) in aktionen.indexed) Schreibaktion(punkte[i], () => _boardSchritt(moodle, s, a))];
      },
      pruefen: (s) async {
        final gelesen = nachher = await _board(moodle, s.boardid);
        final p = probe = boardPruefen(aktionen, s.spalten, gelesen);
        return Rueckprobe(abweichungen: p.abweichend);
      },
      meldung: (_, _) => 'Rückleseprobe: ${probe!.gleich} von ${probe!.gesamt} Prüfungen gleich.',
      nachsatz: (_) => nachher == null ? null : 'Jetzt:\n${_boardText(nachher!)}',
    ),
  );
  return ergebnis.text;
}

/// Text ohne Auszeichnung und mit einfachen Leerzeichen -- so vergleicht die
/// Probe, was Moodle beim Speichern an HTML und Umbrüchen ändern darf.
String _klartext(String s) => nameNormal(html_parser.parseFragment(s).text ?? '');

/// Ein Klartextfeld (Name, Titel, Inhalt einer Notiz) gegen das Geschriebene:
/// Moodle gibt es HTML-maskiert zurück (gemessen: „&amp;" für „&"), das
/// Geschriebene ist Text, auch wenn es wie HTML aussieht.
bool _gleich(String gelesen, Object? soll) => _klartext(gelesen) == nameNormal('$soll');

/// Ob eine spätere Aktion desselben Aufrufs das Ziel von aktionen[i] wieder
/// ändert oder löscht -- dann zählt in der Probe nur deren Ergebnis.
/// [eintrag]: der Schlüssel der Einträge (`notiz`). Nur für das Board.
bool _ueberholt(List<Map<String, Object?>> aktionen, int i, String eintrag) {
  final a = aktionen[i];
  String k(Map<String, Object?> x, String s) => '${x[s]}';
  for (final b in aktionen.skip(i + 1)) {
    if (!'${a['art']}'.endsWith('_neu') &&
        b['art'] == a['art'] &&
        k(b, 'spalte') == k(a, 'spalte') &&
        k(b, eintrag) == k(a, eintrag)) {
      return true;
    }
    if (b['art'] == 'spalte_loeschen' && a['spalte'] != null && k(b, 'spalte') == k(a, 'spalte')) return true;
    if (b['art'] == '${eintrag}_loeschen' && a[eintrag] != null && k(b, eintrag) == k(a, eintrag)) return true;
  }
  return false;
}

/// Rückleseprobe von board_aendern: Steht nach allen Aktionen da, was sie
/// bewirken sollten? Webservices und Formulare des Boards melden Erfolg auch,
/// wenn nichts geschehen ist. Geprüft wird der Endstand gegen jede Aktion.
/// `position` bei spalte_verschieben ist die Stelle von 0 an (gemessen
/// 29.10.2026: 0 = ganz vorn, 2 = dritte Spalte).
Probe boardPruefen(
    List<Map<String, Object?>> aktionen, List<BoardSpalte> vorher, List<BoardSpalte> nachher) {
  final probe = Probe();
  BoardSpalte? spalte(Object? id) => nachher.where((s) => '${s.id}' == '$id').firstOrNull;
  final notizen = {for (final s in nachher) for (final n in s.eigene) '${n.$1}': n};
  final neueSpalten = nachher.where((s) => !vorher.any((v) => v.id == s.id)).toList();
  final alt = {for (final s in vorher) for (final n in s.eigene) n.$1};
  final neueNotizen = [for (final s in nachher) for (final n in s.eigene) if (!alt.contains(n.$1)) (s.id, n)];
  // Eine Spalte zu verschieben oder zu löschen verschiebt auch die Stellen der
  // anderen: die erwartete Reihenfolge entsteht aus allen Aktionen.
  final folge = [for (final s in vorher) '${s.id}'];
  final unerfuellbar = <String>{};
  for (final (i, a) in aktionen.indexed) {
    final id = '${a['spalte']}';
    switch (a['art']) {
      case 'spalte_neu':
        folge.add('neu$i');
      case 'spalte_loeschen':
        folge.remove(id);
      case 'spalte_verschieben':
        final stelle = (a['position'] as num?)?.toInt() ?? 0;
        unerfuellbar.remove(id);
        if (!folge.remove(id)) break;
        if (stelle < 0 || stelle > folge.length) unerfuellbar.add(id);
        folge.insert(stelle.clamp(0, folge.length), id);
    }
  }
  final geloescht = {
    for (final a in aktionen)
      if (a['art'] == 'spalte_loeschen') '${a['spalte']}'
  };
  for (var i = 0; i < aktionen.length; i++) {
    final a = aktionen[i];
    if (_ueberholt(aktionen, i, 'notiz')) continue;
    // Die Notiz geht mit ihrer Spalte; das prüft spalte_loeschen.
    if (a['art'] == 'notiz_aendern' &&
        vorher.any((s) => geloescht.contains('${s.id}') && s.eigene.any((n) => '${n.$1}' == '${a['notiz']}'))) {
      continue;
    }
    final s = spalte(a['spalte']);
    switch (a['art']) {
      case 'spalte_neu':
        final n = neueSpalten.where((x) => _gleich(x.name, a['name'])).firstOrNull;
        if (n != null) neueSpalten.remove(n);
        probe.pruefe(n != null, 'neue Spalte „${a['name']}" fehlt');
      case 'spalte_umbenennen':
        probe.pruefe(s != null && _gleich(s.name, a['name']),
            'Spalte ${a['spalte']} heißt „${s?.name}", nicht „${a['name']}"');
      case 'spalte_loeschen':
        probe.pruefe(s == null, 'Spalte ${a['spalte']} ist noch da');
      case 'spalte_verschieben':
        final i = nachher.indexWhere((x) => '${x.id}' == '${a['spalte']}');
        final genannt = (a['position'] as num?)?.toInt() ?? 0;
        final erwartet = folge.indexOf('${a['spalte']}');
        final soll = erwartet < 0 || unerfuellbar.contains('${a['spalte']}') ? genannt : erwartet;
        probe.pruefe(i == soll, 'Spalte ${a['spalte']} ${i < 0 ? 'fehlt' : 'steht an Stelle $i, nicht $soll'}');
      case 'spalte_sperren':
        probe.pruefe(s != null && s.gesperrt == (a['gesperrt'] != false),
            'Spalte ${a['spalte']} ist ${s?.gesperrt == true ? 'gesperrt' : 'nicht gesperrt'}');
      case 'notiz_neu':
        final n = neueNotizen
            .where((x) =>
                '${x.$1}' == '${a['spalte']}' &&
                _gleich(x.$2.$2, a['titel'] ?? '') &&
                _gleich(x.$2.$3, a['inhalt'] ?? ''))
            .firstOrNull;
        if (n != null) neueNotizen.remove(n);
        // Abweichend: nennen, was gelesen wurde -- nur eigene Notizen.
        final da = [for (final x in neueNotizen) if ('${x.$1}' == '${a['spalte']}') '„${x.$2.$2}": „${x.$2.$3}"'];
        probe.pruefe(n != null,
            'neue Notiz „${a['titel'] ?? ''}" fehlt in Spalte ${a['spalte']}${da.isEmpty ? '' : ' (neu gelesen: ${da.join(', ')})'}');
      case 'notiz_aendern':
        // Frühere notiz_aendern hat _ueberholt übersprungen, hier stehen deshalb
        // beide Felder in einer Prüfung: je Feld zählt die letzte
        // Aktion, die es nennt; ein nie genanntes muss wie vorher sein.
        Object? genannt(String feld) => aktionen
            .where((b) => b['art'] == 'notiz_aendern' && '${b['notiz']}' == '${a['notiz']}' && b[feld] != null)
            .lastOrNull?[feld];
        final n = notizen['${a['notiz']}'];
        final davor = vorher.expand((x) => x.eigene).where((x) => '${x.$1}' == '${a['notiz']}').firstOrNull;
        final titel = genannt('titel'), inhalt = genannt('inhalt');
        final falsch = [
          if (n == null)
            'Notiz ${a['notiz']} fehlt'
          else ...[
            if ((titel != null && !_gleich(n.$2, titel)) || (inhalt != null && !_gleich(n.$3, inhalt)))
              'Notiz ${a['notiz']} zeigt nicht den neuen Text',
            if (titel == null && n.$2 != davor?.$2)
              'Notiz ${a['notiz']}: Titel hat sich geändert, obwohl nicht genannt',
            if (inhalt == null && _inhaltsStand(n.$3) != _inhaltsStand(davor?.$3 ?? ''))
              'Notiz ${a['notiz']}: Inhalt hat sich geändert, obwohl nicht genannt',
          ],
        ];
        probe.pruefe(falsch.isEmpty, falsch.join('; '));
      case 'notiz_loeschen':
        probe.pruefe(!notizen.containsKey('${a['notiz']}'), 'Notiz ${a['notiz']} ist noch da');
    }
  }
  return probe;
}

// ---------------------------------------------------------------------------
// Kanban
// ---------------------------------------------------------------------------

class KanbanKarte {
  KanbanKarte(this.id, this.titel, this.spalte, this.beschreibung, this.erledigt, this.vergeben);
  final int id;
  final String titel;
  final int spalte;
  final String beschreibung;
  final bool erledigt;

  /// Nur OB jemand zugewiesen ist, nicht wer.
  final bool vergeben;
}

Future<int> _kanbanId(MoodleZugang moodle, int cmid) async {
  final d = html_parser.parse((await moodle.lesen('/mod/kanban/view.php?id=$cmid')).text);
  final id = int.tryParse(d.querySelector('.mod_kanban_render_container[data-id]')?.attributes['data-id'] ?? '');
  if (id == null) throw MoodleFehler('Auf /mod/kanban/view.php?id=$cmid steht kein Kanban-Board.');
  return id;
}

List<int> _folge(Object? s) => [for (final x in '${s ?? ''}'.split(',')) if (int.tryParse(x) != null) int.parse(x)];

Future<List<(int, String, List<KanbanKarte>)>> _kanban(MoodleZugang moodle, int cmid, int boardid) async {
  final roh = await moodle.dienst('mod_kanban_get_kanban_content_init', {'cmid': cmid, 'boardid': boardid, 'timestamp': 0});
  if (roh is! Map) throw MoodleFehler('Kanban: unerwartete Antwort.');
  final karten = [
    for (final c in (roh['cards'] as List? ?? const []))
      if (c is Map)
        KanbanKarte((c['id'] as num).toInt(), '${c['title'] ?? ''}', (c['kanban_column'] as num?)?.toInt() ?? 0,
            '${c['description'] ?? ''}', c['completed'] == true || c['completed'] == 1, (c['assignees'] as List? ?? const []).isNotEmpty)
  ];
  final reihe = _folge((roh['board'] as Map?)?['sequence']);
  final spalten = [for (final s in (roh['columns'] as List? ?? const [])) if (s is Map) s]
    ..sort((a, b) => reihe.indexOf((a['id'] as num).toInt()).compareTo(reihe.indexOf((b['id'] as num).toInt())));
  return [
    for (final s in spalten)
      (
        (s['id'] as num).toInt(),
        '${s['title'] ?? ''}',
        karten.where((k) => k.spalte == (s['id'] as num).toInt()).toList()
          ..sort((a, b) => _folge(s['sequence']).indexOf(a.id).compareTo(_folge(s['sequence']).indexOf(b.id))),
      )
  ];
}

String _kanbanText(List<(int, String, List<KanbanKarte>)> l) => [
      for (final (id, titel, karten) in l) ...[
        '  Spalte $id „$titel":',
        for (final k in karten) '    Karte ${k.id} „${k.titel}"${k.erledigt ? ' [erledigt]' : ''}${k.vergeben ? ' [vergeben]' : ''}',
      ]
    ].join('\n');

Future<String> kanbanLesen(MoodleZugang moodle, int cmid) async {
  final b = await _kanbanId(moodle, cmid);
  return 'Kanban-Board cmid $cmid (boardid $b):\n${_kanbanText(await _kanban(moodle, cmid, b))}\n'
      'Ersteller und Zuweisungen liest die App nicht; [vergeben] sagt nur, dass jemand zugewiesen ist.';
}

/// Ein dynamisches Formular: laden und füllen; zurück kommt das Speichern.
Future<Future<void> Function()> _dynForm(
    MoodleZugang moodle, String klasse, Map<String, Object?> parameter, Map<String, String> werte) async {
  final laden = await dienstSchreiben(moodle, 'core_form_dynamic_form', {
    'form': klasse,
    'formdata': parameter.entries.map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent('${e.value}')}').join('&'),
  });
  final form = html_parser.parse('${(laden as Map)['html'] ?? ''}');
  final f = formularFelder(form.querySelector('form') ?? form.body!);
  for (final e in werte.entries) {
    setze(f, e.key, e.value);
  }
  return () async {
    final a = await dienstSchreiben(moodle, 'core_form_dynamic_form', {
      'form': klasse,
      'formdata': f.map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}').join('&'),
    });
    if (a is Map && a['submitted'] == true) return;
    final meldung = 'Formular $klasse hat nicht gespeichert -- meist ein Pflichtfeld.';
    throw a is Map && a['submitted'] == false ? FormularAbgelehnt(meldung) : MoodleFehler(meldung);
  };
}

typedef _KanbanListe = List<(int, String, List<KanbanKarte>)>;
typedef _KanbanStand = ({Formular einstellungen, int boardid, _KanbanListe spalten});

/// Je Aktion der Satz der Freigabe; wirft, wenn sich eine nicht ausführen lässt.
List<String> _kanbanPunkte(_KanbanListe spalten, List<Map<String, Object?>> aktionen) {
  String sp(Object? id) =>
      spalten.where((s) => '${s.$1}' == '$id').firstOrNull?.$2 ??
      (throw MoodleFehler('Spalte $id gibt es nicht.\n${_kanbanText(spalten)}'));
  KanbanKarte ka(Object? id) => spalten.expand((s) => s.$3).firstWhere((k) => '${k.id}' == '$id',
      orElse: () => throw MoodleFehler('Karte $id gibt es nicht.\n${_kanbanText(spalten)}'));
  // Wo jede Karte nach den bisherigen Aktionen dieses Aufrufs liegt -- eine
  // Spalte, deren Karten vorher gelöscht oder verschoben werden, ist leer.
  final lage = <String, String?>{
    for (final s in spalten)
      for (final k in s.$3) '${k.id}': '${s.$1}'
  };
  return [
    for (final a in aktionen)
      () {
        if (a['art'] == 'karte_loeschen') lage['${a['karte']}'] = null;
        if (a['art'] == 'karte_verschieben') lage['${a['karte']}'] = '${a['spalte']}';
        return switch (a['art']) {
          'spalte_neu' => 'Neue Spalte „${a['titel']}"',
          'spalte_umbenennen' => 'Spalte „${sp(a['spalte'])}" heißt dann „${a['titel']}"',
          'spalte_loeschen' => () {
              final karten = lage.values.where((s) => s == '${a['spalte']}').length;
              if (karten > 0 && a['mit_karten'] != true) {
                throw MoodleFehler('Spalte „${sp(a['spalte'])}" enthält $karten Karten -- nur mit mit_karten: true.');
              }
              return 'Spalte „${sp(a['spalte'])}" LÖSCHEN${karten > 0 ? ' samt $karten Karten' : ''}';
            }(),
          'spalte_verschieben' => 'Spalte „${sp(a['spalte'])}" hinter ${a['nach'] == 0 || a['nach'] == null ? 'den Anfang' : '„${sp(a['nach'])}"'}',
          'karte_neu' => 'Neue Karte „${a['titel']}" in „${sp(a['spalte'])}"',
          'karte_aendern' => 'Karte „${ka(a['karte']).titel}" ändern',
          'karte_loeschen' => 'Karte „${ka(a['karte']).titel}" löschen',
          'karte_verschieben' => 'Karte „${ka(a['karte']).titel}" nach „${sp(a['spalte'])}"'
              '${a['nach'] == null || a['nach'] == 0 ? '' : ' hinter Karte ${a['nach']}'}',
          _ => throw MoodleFehler('Unbekannte Aktion „${a['art']}". Möglich: spalte_neu, spalte_umbenennen, spalte_loeschen, '
              'spalte_verschieben, karte_neu, karte_aendern, karte_loeschen, karte_verschieben.'),
        };
      }()
  ];
}

/// Wie [_boardLoescht], für Spalten und Karten eines Kanban-Boards.
List<String> _kanbanLoescht(_KanbanListe spalten, List<Map<String, Object?>> aktionen) {
  final namen = <String>[];
  for (final a in aktionen) {
    if (a['art'] == 'spalte_loeschen') {
      final x = spalten.where((x) => '${x.$1}' == '${a['spalte']}').firstOrNull;
      namen.add(x?.$2 ?? '');
      namen.addAll([for (final k in x?.$3 ?? const <KanbanKarte>[]) k.titel]);
    } else if (a['art'] == 'karte_loeschen') {
      namen.add(spalten.expand((x) => x.$3).where((k) => '${k.id}' == '${a['karte']}').firstOrNull?.titel ?? '');
    }
  }
  return namen;
}

/// Worauf sich die Freigabe bezieht, wie beim Board: die genannten Spalten und
/// Karten und die Zahl der Karten in zu löschenden Spalten. Von Karten, deren
/// Inhalt überschrieben oder gelöscht wird, zählt auch die Beschreibung.
Map<String, String> _kanbanStand(_KanbanStand s, List<Map<String, Object?>> aktionen) {
  final m = {'board': '${s.boardid}'};
  final karten = {for (final spalte in s.spalten) for (final k in spalte.$3) '${k.id}': k};
  void spalte(Object? id) => m['spalte $id'] = s.spalten.where((x) => '${x.$1}' == '$id').firstOrNull?.$2 ?? 'fehlt';
  for (final a in aktionen) {
    final art = '${a['art']}';
    if (art.startsWith('karte_') && art != 'karte_neu') {
      final k = karten['${a['karte']}'];
      m['karte ${a['karte']}'] = k?.titel ?? 'fehlt';
      if (art != 'karte_verschieben') m['Beschreibung der Karte ${a['karte']}'] = _inhaltsStand(k?.beschreibung ?? '');
    }
    if (art != 'spalte_neu' && a['spalte'] != null) spalte(a['spalte']);
    if (art == 'spalte_verschieben' && a['nach'] != null && a['nach'] != 0) spalte(a['nach']);
    if (art == 'karte_verschieben' && a['nach'] != null && a['nach'] != 0) {
      final ziel = karten['${a['nach']}'];
      m['Zielkarte ${a['nach']}'] = jsonEncode([ziel?.spalte, ziel?.titel]);
    }
    if (art == 'spalte_loeschen') {
      m['Karten in Spalte ${a['spalte']}'] = '${s.spalten.where((x) => '${x.$1}' == '${a['spalte']}').firstOrNull?.$3.length}';
    }
  }
  return m;
}

/// change_kanban_content::add_card/add_column liefern die eigenen Änderungen
/// als JSON-String in update. updateformatter::put schreibt name, action und
/// fields.id. Beim Anlegen einer Karte kommt auch ein Update ihrer Spalte.
int? _kanbanNeueId(Object? antwort, String sammlung) {
  if (antwort case {'update': String update}) {
    Object? meldungen;
    try {
      meldungen = jsonDecode(update);
    } on FormatException {
      return null;
    }
    if (meldungen is List) {
      final passende = [
        for (final m in meldungen)
          if (m case {'name': String name, 'action': 'put'} when name == sammlung) m,
      ];
      if (passende case [{'fields': {'id': int id}}] when id > 0) return id;
    }
  }
  return null;
}

/// Eine Aktion von kanban_aendern.
Schreibaktion _kanbanAktion(MoodleZugang moodle, int cmid, int b, String beschreibung, Map<String, Object?> a,
    void Function(int) angelegt) {
  int zahl(Object? x) => (x as num?)?.toInt() ?? 0;
  Map<String, String> karte() => {
        if (a['titel'] != null) 'title': '${a['titel']}',
        if (a['beschreibung'] != null) 'description_editor[text]': '${a['beschreibung']}',
        if (a['beschreibung'] != null) 'description_editor[format]': '1',
      };
  Future<Future<void> Function()> spalteBenennen(int id) =>
      _dynForm(moodle, r'mod_kanban\form\edit_column_form', {'id': id, 'boardid': b, 'cmid': cmid}, {'title': '${a['titel']}'});
  Future<Future<void> Function()> karteFuellen(int id) => _dynForm(
      moodle, r'mod_kanban\form\edit_card_form', {'id': id, 'boardid': b, 'cmid': cmid, 'groupid': 0, 'userid': 0}, karte());
  Future<Object?> aktion(String was, Map<String, Object?> data) =>
      dienstSchreiben(moodle, 'mod_kanban_$was', {'cmid': cmid, 'boardid': b, 'data': data});
  Future<Future<void> Function()> dienst(String was, Map<String, Object?> data) async {
    await moodle.sesskey();
    return () async => await aktion(was, data);
  }

  late final Schreibaktion schritt;

  /// Anlegen und Benennen sind zwei Schreibschritte. Ohne eindeutige ID hält
  /// die App vor dem zweiten an: Neue Objekte könnten von anderen stammen.
  Future<Future<void> Function()> anlegen(String was, Map<String, Object?> data, String neues, String sammlung,
      Future<Future<void> Function()> Function(int) fuellen) async {
    await moodle.sesskey();
    return () async {
      final antwort = await aktion(was, data);
      schritt.teilweise = true;
      final id = _kanbanNeueId(antwort, sammlung);
      if (id == null) {
        throw AnfrageGesperrt('$neues ließ sich nicht eindeutig zuordnen. Das Formular wurde nicht gespeichert.');
      }
      angelegt(id);
      Future<void> Function() speichern;
      try {
        speichern = await fuellen(id);
      } on MoodleFehler catch (x) {
        // Bis hier wurde nur gelesen. E34 wird mit Teilbericht weitergereicht.
        if (fehlerfolge(x) != Fehlerfolge.offenHalten) rethrow;
        throw AnfrageGesperrt(x.meldung);
      }
      await speichern();
    };
  }

  return schritt = Schreibaktion(beschreibung, () async {
    switch (a['art']) {
      case 'spalte_neu':
        final nach = a['nach'] == null ? (await _kanban(moodle, cmid, b)).lastOrNull?.$1 ?? 0 : zahl(a['nach']);
        return anlegen('add_column', {'aftercol': nach}, 'Die neue Spalte', 'columns', spalteBenennen);
      case 'spalte_umbenennen':
        return spalteBenennen(zahl(a['spalte']));
      case 'spalte_loeschen':
        return dienst('delete_column', {'columnid': zahl(a['spalte'])});
      case 'spalte_verschieben':
        return dienst('move_column', {'columnid': zahl(a['spalte']), 'aftercol': zahl(a['nach'])});
      case 'karte_neu':
        return anlegen('add_card', {'columnid': zahl(a['spalte']), 'aftercard': 0}, 'Die neue Karte', 'cards', karteFuellen);
      case 'karte_aendern':
        return karteFuellen(zahl(a['karte']));
      case 'karte_loeschen':
        return dienst('delete_card', {'cardid': zahl(a['karte'])});
      default: // karte_verschieben; Unbekanntes weist schon die Freigabe ab.
        return dienst('move_card', {'cardid': zahl(a['karte']), 'columnid': zahl(a['spalte']), 'aftercard': zahl(a['nach'])});
    }
  });
}

Future<String> kanbanAendern(MoodleZugang moodle, Freigaben freigaben,
    {required int cmid, required String name, required List<Map<String, Object?>> aktionen}) async {
  if (aktionen.isEmpty) throw MoodleFehler('Keine Aktion genannt -- nichts geändert.');
  _KanbanListe? nachher;
  final angelegt = <int, int>{};
  Probe? probe;
  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_KanbanStand>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(genannt: name, inMoodle: (s) => s.einstellungen.name, was: 'cmid $cmid'),
      lesen: () async {
        final b = await _kanbanId(moodle, cmid);
        final spalten = await _kanban(moodle, cmid, b);
        final f0 = await formularHolen(moodle, '/course/modedit.php?update=$cmid');
        return (einstellungen: f0, boardid: b, spalten: spalten);
      },
      stand: (s) => _kanbanStand(s, aktionen),
      zielstand: (_) => {'aktionen': jsonEncode(aktionen)},
      anfrage: (s) async {
        final punkte = _kanbanPunkte(s.spalten, aktionen);
        final f0 = s.einstellungen;
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [f0.kurs], loescht: _kanbanLoescht(s.spalten, aktionen)),
          titel: 'Kanban-Board ändern?',
          punkte: [
            'Kanban-Board „${f0.name}" (cmid $cmid${f0.kurs == null ? '' : ', ${await kursBezeichnung(moodle, f0.kurs!)}'})',
            ...punkte,
          ],
          vergleich: const [],
          knopf: 'Ändern',
          ab: await fuellenAb(moodle, f0.kurs, [cmid]),
        );
      },
      aktionen: (s) {
        final punkte = _kanbanPunkte(s.spalten, aktionen);
        return [
          for (final (i, a) in aktionen.indexed) _kanbanAktion(moodle, cmid, s.boardid, punkte[i], a, (id) => angelegt[i] = id),
        ];
      },
      pruefen: (s) async {
        final gelesen = nachher = await _kanban(moodle, cmid, s.boardid);
        final p = probe = kanbanPruefen(aktionen, s.spalten, gelesen, angelegt: angelegt);
        return Rueckprobe(abweichungen: p.abweichend);
      },
      meldung: (_, _) => 'Rückleseprobe: ${probe!.gleich} von ${probe!.gesamt} Prüfungen gleich.',
      nachsatz: (_) => nachher == null ? null : 'Jetzt:\n${_kanbanText(nachher!)}',
    ),
  );
  return ergebnis.text;
}

/// Was die Aktionen eines Aufrufs von einer Spalte oder Karte verlangen. Was
/// null bleibt, hat keine Aktion genannt und muss wie vorher sein.
class _Soll {
  Object? titel, beschreibung;

  /// Ob eine Aktion die Stelle nennt; nur dann wird sie geprüft.
  bool verschoben = false;

  /// Das `nach`-Ziel, das beim Verschieben nicht (mehr) dort stand.
  String? nichtHinter;

  /// Die Zielspalte, die es beim Verschieben oder Anlegen nicht (mehr) gab.
  String? nichtIn;

  /// Die Aktion, die das Objekt anlegt.
  Map<String, Object?>? neu;

  /// Setzt [id] in [folge] hinter [nach]; 0 = an den Anfang.
  void stellen(List<String> folge, String id, Object? nach) {
    final ziel = '${nach ?? 0}';
    folge.remove(id);
    final i = folge.indexOf(ziel);
    verschoben = true;
    nichtHinter = ziel != '0' && i < 0 ? ziel : null;
    folge.insert(nichtHinter == null ? i + 1 : folge.length, id);
  }

  /// Ob [id] in [ist] nicht hinter demselben Vorgänger steht wie in [soll].
  /// Was andere inzwischen angelegt haben, zählt nicht; neue Objekte ohne
  /// bekannte Nummer („neu…") lassen sich nicht wiederfinden.
  bool stelleFalsch(List<String> soll, List<String> ist, String id) {
    if (!verschoben) return false;
    final bekannt = [for (final x in soll) if (!x.startsWith('neu')) x];
    final gelesen = [for (final x in ist) if (bekannt.contains(x)) x];
    final i = gelesen.indexOf(id), j = bekannt.indexOf(id);
    return nichtHinter != null || i < 0 || (i == 0 ? null : gelesen[i - 1]) != (j == 0 ? null : bekannt[j - 1]);
  }

  /// Die verlangte Stelle in Worten, [was] ist „Spalte" oder „Karte".
  String stelle(List<String> soll, String id, String was) {
    if (nichtHinter != null) return ' hinter $was $nichtHinter';
    final bekannt = [for (final x in soll) if (!x.startsWith('neu')) x];
    final j = bekannt.indexOf(id);
    return j == 0 ? ' ${was == 'Karte' ? 'oben' : 'am Anfang'}' : ' hinter $was ${bekannt[j - 1]}';
  }
}

/// Rückleseprobe von kanban_aendern: Alle Aktionen werden in ihrer Reihenfolge
/// auf den Stand davor angewandt; verglichen wird je berührter Spalte und Karte
/// der ganze Endstand. Die Stelle zählt, wo eine Aktion sie nennt (`nach`, die
/// Spalte oder Karte davor; 0 = an den Anfang, gemessen 29.10.2026 auch für
/// Karten).
Probe kanbanPruefen(List<Map<String, Object?>> aktionen, List<(int, String, List<KanbanKarte>)> vorher,
    List<(int, String, List<KanbanKarte>)> nachher, {Map<int, int> angelegt = const {}}) {
  final folge = [for (final s in vorher) '${s.$1}'];
  final inSpalte = {for (final s in vorher) '${s.$1}': [for (final k in s.$3) '${k.id}']};
  // Berührtes in der Reihenfolge der ersten Nennung.
  final spalten = <String, _Soll>{}, karten = <String, _Soll>{};
  String? spalteVon(String karte) => inSpalte.keys.where((s) => inSpalte[s]!.contains(karte)).firstOrNull;
  for (final (i, a) in aktionen.indexed) {
    final art = '${a['art']}';
    final neu = art.endsWith('_neu');
    final id = neu ? '${angelegt[i] ?? 'neu$i'}' : '${a[art.startsWith('karte_') ? 'karte' : 'spalte']}';
    final soll = (art.startsWith('karte_') ? karten : spalten).putIfAbsent(id, _Soll.new);
    if (neu) soll.neu = a;
    soll.titel = a['titel'] ?? soll.titel;
    soll.beschreibung = a['beschreibung'] ?? soll.beschreibung;
    switch (art) {
      case 'spalte_neu':
        inSpalte[id] = [];
        a['nach'] == null ? folge.add(id) : soll.stellen(folge, id, a['nach']);
      case 'spalte_verschieben':
        if (folge.contains(id)) soll.stellen(folge, id, a['nach']);
      case 'spalte_loeschen':
        folge.remove(id);
        inSpalte.remove(id);
      case 'karte_neu':
        final ziel = inSpalte['${a['spalte']}'];
        ziel == null ? soll.nichtIn = '${a['spalte']}' : ziel.insert(0, id);
      case 'karte_verschieben':
        final alt = spalteVon(id), ziel = inSpalte['${a['spalte']}'];
        soll.nichtIn = ziel == null ? '${a['spalte']}' : null;
        if (alt == null || ziel == null) break;
        inSpalte[alt]!.remove(id);
        soll.stellen(ziel, id, a['nach']);
      case 'karte_loeschen':
        inSpalte[spalteVon(id)]?.remove(id);
    }
  }

  final probe = Probe();
  final istFolge = [for (final s in nachher) '${s.$1}'];
  final istSpalten = {for (final s in nachher) '${s.$1}': s};
  final istKarten = {for (final s in nachher) for (final k in s.$3) '${k.id}': k};
  final davor = {for (final s in vorher) for (final k in s.$3) '${k.id}': k};
  final neueSpalten = nachher.where((s) => !vorher.any((v) => v.$1 == s.$1)).toList();
  final neueKarten = [for (final k in istKarten.values) if (!davor.containsKey('${k.id}')) k];

  for (final MapEntry(key: id, value: soll) in spalten.entries) {
    final s = istSpalten[id];
    if (!folge.contains(id)) {
      // Neu und wieder gelöscht, ohne bekannte Nummer: nicht wiederzufinden.
      if (!id.startsWith('neu')) probe.pruefe(s == null, 'Spalte $id ist noch da');
    } else if (soll.neu != null) {
      final n = neueSpalten
          .where((x) => (id.startsWith('neu') || '${x.$1}' == id) && _gleich(x.$2, soll.titel))
          .firstOrNull;
      if (n != null) neueSpalten.remove(n);
      final falsch = n != null && !id.startsWith('neu') && soll.stelleFalsch(folge, istFolge, id);
      probe.pruefe(
          n != null && !falsch,
          n == null
              ? 'neue Spalte „${soll.titel}" fehlt'
              : 'neue Spalte „${soll.titel}" steht nicht${soll.stelle(folge, id, 'Spalte')}');
    } else {
      final alt = vorher.where((v) => '${v.$1}' == id).firstOrNull?.$2;
      final falsch = [
        if (s == null)
          'Spalte $id fehlt'
        else ...[
          if (soll.titel != null && !_gleich(s.$2, soll.titel)) 'Spalte $id heißt „${s.$2}", nicht „${soll.titel}"',
          if (soll.titel == null && s.$2 != alt) 'Spalte $id: Titel hat sich geändert, obwohl nicht genannt',
          if (soll.stelleFalsch(folge, istFolge, id)) 'Spalte $id steht nicht${soll.stelle(folge, id, 'Spalte')}',
        ],
      ];
      probe.pruefe(falsch.isEmpty, falsch.join('; '));
    }
  }

  for (final MapEntry(key: id, value: soll) in karten.entries) {
    final k = istKarten[id];
    final spalte = spalteVon(id);
    if (soll.neu case final a?) {
      if (spalte == null && soll.nichtIn == null) {
        if (!id.startsWith('neu')) probe.pruefe(k == null, 'Karte $id ist noch da');
        continue;
      }
      final n = neueKarten
          .where((x) =>
              (id.startsWith('neu') || '${x.id}' == id) &&
              '${x.spalte}' == (spalte ?? soll.nichtIn) &&
              _gleich(x.titel, a['titel']) &&
              (a['beschreibung'] == null || _klartext(x.beschreibung) == _klartext('${a['beschreibung']}')))
          .firstOrNull;
      if (n != null) neueKarten.remove(n);
      probe.pruefe(n != null, 'neue Karte „${a['titel']}" fehlt in Spalte ${a['spalte']} oder weicht ab');
    } else if (spalte == null) {
      probe.pruefe(k == null, 'Karte $id ist noch da');
    } else {
      final alt = davor[id];
      final falsch = [
        if (k == null)
          'Karte $id fehlt'
        else ...[
          if (soll.titel != null && !_gleich(k.titel, soll.titel)) 'Karte $id: Titel ist nicht „${soll.titel}"',
          if (soll.titel == null && k.titel != alt?.titel) 'Karte $id: Titel hat sich geändert, obwohl nicht genannt',
          if (soll.beschreibung != null && _klartext(k.beschreibung) != _klartext('${soll.beschreibung}'))
            'Karte $id: Beschreibung zeigt nicht den neuen Text',
          if (soll.beschreibung == null && _inhaltsStand(k.beschreibung) != _inhaltsStand(alt?.beschreibung ?? ''))
            'Karte $id: Beschreibung hat sich geändert, obwohl nicht genannt',
          if (soll.nichtIn != null)
            'Karte $id steht nicht in Spalte ${soll.nichtIn}'
          else if ('${k.spalte}' != spalte ||
              soll.stelleFalsch(inSpalte[spalte]!, [for (final x in istSpalten[spalte]?.$3 ?? const <KanbanKarte>[]) '${x.id}'], id))
            'Karte $id steht nicht in Spalte $spalte${soll.verschoben ? soll.stelle(inSpalte[spalte]!, id, 'Karte') : ''}',
        ],
      ];
      probe.pruefe(falsch.isEmpty, falsch.join('; '));
    }
  }
  return probe;
}
