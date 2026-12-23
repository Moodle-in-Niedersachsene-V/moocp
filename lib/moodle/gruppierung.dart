// Gruppierungen eines Kurses: lesen, anlegen, Gruppen zuordnen (E33).
//
// Gelesen werden nur Namen und Moodles interne Nummern (nie das Freitextfeld
// „Gruppen-ID"). Die Gruppierung steht in ihrem Formular (grouping.php), die
// Gruppen darin auf der Zuordnungsseite (assign.php); dort stehen auch die
// Gruppen ohne Gruppierung zur Wahl. Gibt es im Kurs keine Gruppierung,
// kommen die Gruppen aus dem Angebot der Voraussetzungen (verfuegbarkeit_init).
// Die Seiten index, members und overview zeigen Mitglieder und bleiben
// gesperrt (A1); diese Datei braucht sie nicht.
//
// Anlegen geht in drei Schritten, jeder als Formular wie im Browser: die
// Gruppierung, fehlende Gruppen, dann die Zuordnung. Gruppen und Gruppierungen
// haben keine Sichtbarkeit; Lernende sehen sie nur über Aktivitäten, die sie
// verwenden. Löschen und Umbenennen gibt es hier nicht.
//
// Wie Moodle auf das Speichern antwortet: grouping.php und group.php leiten bei
// Erfolg um und zeigen bei einem Prüffehler dasselbe Formular mit der Meldung
// am Feld. assign.php leitet nach dem Zuordnen nicht um, sondern zeigt die
// Seite neu; ob zugeordnet wurde, sagt erst die Rückleseprobe.

import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'formular.dart';
import 'gruppen_ausgabe.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'verfuegbarkeit_init.dart';

/// Eine Gruppe mit Moodles interner Nummer; null, wenn die Seite keine zeigt.
typedef Gruppe = ({int? id, String name});

class Gruppierung {
  Gruppierung(this.id, this.name, this.mitNummern);
  final int id;
  final String name;
  final List<Gruppe> mitNummern;

  List<String> get gruppen => [for (final g in mitNummern) g.name];
}

/// Eine Gruppierung, die im Kurs fehlt. Kein stilles Abbrechen: Die Meldung
/// ist die Rückfrage an die Lehrkraft und nennt den Weg weiter.
class GruppierungFehlt extends MoodleFehler {
  GruppierungFehlt(String name, int? kurs, List<String> vorhanden)
    : super(
        'Rückfrage an die Lehrkraft, bevor es weitergeht: Die Gruppierung „$name" gibt es '
        '${kurs == null ? 'im Kurs' : 'in Kurs $kurs'} nicht '
        '(vorhanden: ${vorhanden.isEmpty ? 'keine' : vorhanden.join(', ')}). Nichts gespeichert. '
        'Frage, ob sie angelegt werden soll -- mit den Gruppen darin. Welche Gruppen zur Gruppierung '
        'der Quelle gehören, zeigt gruppierungen_lesen für den Quellkurs. Nach dem Ja: '
        'gruppierung_anlegen(kurs, name, gruppen), danach diesen Aufruf wiederholen. Ohne Ja bleibt '
        'die Gruppierung leer; sag der Lehrkraft ausdrücklich, dass sie fehlt.',
      );
}

/// Ob der Optionstext zum Gruppennamen gehört. Manche Auswahllisten hängen
/// die Zahl der Mitglieder an („Name (3)"); die Zahl ist hier ohne Bedeutung.
bool optionPasst(String text, String name) {
  final t = text.trim().toLowerCase();
  final n = name.trim().toLowerCase();
  return t == n || RegExp('^${RegExp.escape(n)} \\(\\d+\\)\$').hasMatch(t);
}

/// Prüft vor dem Schreiben, ob die gewünschte Gruppierung im Formular zur
/// Auswahl steht (Name oder Nummer). Sonst die Rückfrage [GruppierungFehlt].
void gruppierungPruefen(dom.Element form, Object? wunsch, int? kurs) {
  if (wunsch == null) return;
  final auswahl = form.querySelectorAll('select').where((s) => s.attributes['name'] == 'groupingid').firstOrNull;
  if (auswahl == null) return;
  final text = '$wunsch'.trim();
  final optionen = auswahl.querySelectorAll('option');
  if (optionen.any((o) =>
      optionPasst(_optionsText(o), text) || optionPasst(optionsName(o), text) || o.attributes['value'] == text)) {
    return;
  }
  throw GruppierungFehlt(text, kurs, [
    for (final o in optionen)
      if (o.attributes['value'] != '0') _optionsText(o),
  ]);
}

dom.Element _formular(String html, String auswahl) {
  final f = html_parser.parse(html).querySelector(auswahl);
  if (f == null) throw MoodleFehler('Moodle zeigt das erwartete Formular nicht ($auswahl).');
  return f;
}

/// Wohin ein Browser das Formular schickt, als Moodle-Pfad: an seine `action`,
/// ohne oder mit leerer `action` an die Adresse der Seite -- mit Query. (Die
/// Zuordnungsseite hat eine leere `action`.)
String formularZiel(dom.Element form, Antwort r) => aktionsPfad(r, form.attributes['action'] ?? '');

/// Die Nummern aller Gruppierungen eines Kurses, aus den Verweisen der Übersicht.
Future<List<int>> gruppierungsIds(MoodleZugang moodle, int kurs) async {
  final r = await moodle.lesen('/group/groupings.php?id=$kurs');
  // Eine Fehlerseite hat keine Verweise und sähe aus wie ein Kurs ohne
  // Gruppierungen.
  if (r.status != HttpStatus.ok) {
    throw MoodleFehler('Die Übersicht der Gruppierungen in Kurs $kurs ließ sich nicht lesen (HTTP ${r.status}).');
  }
  final ids = <int>{};
  for (final a in html_parser.parse(r.text).querySelectorAll('a[href]')) {
    final m = RegExp(r'/group/(?:grouping|assign)\.php\?(?:[^"#]*&)?id=(\d+)').firstMatch(a.attributes['href']!);
    if (m != null) ids.add(int.parse(m.group(1)!));
  }
  return ids.toList()..sort();
}

String _optionsText(dom.Element o) => o.text.trim();

/// Optionen einer Auswahlliste der Zuordnungsseite: (Wert, Text).
List<(String, String)> _optionen(dom.Element form, String name) => [
  for (final s in form.querySelectorAll('select'))
    if (s.attributes['name'] == name)
      for (final o in s.querySelectorAll('option'))
        if ((o.attributes['value'] ?? '').isNotEmpty) (o.attributes['value']!, _optionsText(o)),
];

Future<(dom.Element, Antwort)> _zuordnung(MoodleZugang moodle, int gruppierung) async {
  final r = await moodle.lesen('/group/assign.php?id=$gruppierung');
  return (_formular(r.text, '#assignform'), r);
}

/// Moodle schreibt die Nummer in den Wert der Option mit einem Punkt dahinter („5.").
int? _gruppenNummer(String wert) => int.tryParse(wert.replaceFirst(RegExp(r'\.$'), ''));

List<Gruppe> _gruppen(dom.Element form, String auswahl) => [
  for (final o in _optionen(form, auswahl)) (id: _gruppenNummer(o.$1), name: o.$2),
];

/// Die Gruppierungen und, von der ersten Zuordnungsseite, alle Gruppen des
/// Kurses (null ohne Gruppierung).
Future<({List<Gruppierung> gruppierungen, List<Gruppe>? alle})> _lesen(MoodleZugang moodle, int kurs) async {
  final aus = <Gruppierung>[];
  List<Gruppe>? alle;
  for (final id in await gruppierungsIds(moodle, kurs)) {
    final f = _formular((await moodle.lesen('/group/grouping.php?id=$id')).text, 'form.mform');
    final name = formularFelder(f).where((e) => e.key == 'name').map((e) => e.value).firstOrNull ?? '';
    final (zuordnung, _) = await _zuordnung(moodle, id);
    final drin = _gruppen(zuordnung, 'removeselect[]');
    alle ??= [...drin, ..._gruppen(zuordnung, 'addselect[]')];
    aus.add(Gruppierung(id, name.trim(), drin));
  }
  return (gruppierungen: aus, alle: alle);
}

/// Alle Gruppierungen des Kurses mit ihren Gruppen.
Future<List<Gruppierung>> gruppierungenLesen(MoodleZugang moodle, int kurs) async =>
    (await _lesen(moodle, kurs)).gruppierungen;

/// Die Gruppen, die es im Kurs gibt -- soweit sich das ohne die gesperrte
/// Gruppenübersicht feststellen lässt: Auf der Zuordnungsseite jeder
/// Gruppierung stehen alle Gruppen des Kurses, die einen in der Auswahl
/// „in der Gruppierung", die anderen daneben. Ohne Gruppierung unbekannt (null).
Future<List<String>?> kursGruppen(MoodleZugang moodle, List<Gruppierung> vorhandene) async {
  if (vorhandene.isEmpty) return null;
  final (f, _) = await _zuordnung(moodle, vorhandene.first.id);
  return [
    ..._optionen(f, 'removeselect[]').map((o) => o.$2),
    ..._optionen(f, 'addselect[]').map((o) => o.$2),
  ];
}

/// Die Gruppen, die in keiner Gruppierung stehen. Hat der Kurs keine
/// Gruppierung, kommen alle Gruppen aus dem Angebot der Voraussetzungen; ist
/// auch das nicht zu lesen, ist es unbekannt (null).
Future<List<Gruppe>?> _ohneGruppierung(
  MoodleZugang moodle,
  int kurs,
  List<Gruppierung> gruppierungen,
  List<Gruppe>? alle,
) async {
  final angebot = alle == null ? await voraussetzungsangebotDesKurses(moodle, kurs) : null;
  // Without availability_group the offer lists no groups at all: unknown, not "none".
  if (alle == null && !(angebot?.arten.containsKey('group') ?? false)) return null;
  final alleGruppen = alle ?? [for (final g in angebot!.gruppen) (id: g.id, name: g.name)];
  bool drin(Gruppe g) =>
      gruppierungen.any((gr) => gr.mitNummern.any((x) => g.id != null ? x.id == g.id : x.name == g.name));
  return [
    for (final g in alleGruppen)
      if (!drin(g)) g,
  ];
}

String gruppierungenText(
  int kurs,
  String kursname,
  List<Gruppierung> gs, {
  required GruppenNamen namen,
  List<Gruppe>? ohneGruppierung,
}) {
  String gruppenListe(Iterable<Gruppe> gs) => gs.map((g) => namen.gruppeMitNummer(g.name, g.id)).join(', ');
  final b = StringBuffer()..writeln('Gruppierungen in $kursname: ${gs.length}');
  for (final g in gs) {
    final titel = namen.zurueckhalten(g.name) ? namen.gruppierung(g.name, g.id) : '„${g.name}" (id ${g.id})';
    b.writeln('  $titel: ${g.mitNummern.isEmpty ? 'keine Gruppen' : gruppenListe(g.mitNummern)}');
  }
  b.writeln(switch (ohneGruppierung) {
    null => 'Gruppen ohne Gruppierung: nicht zu lesen.',
    [] => 'Gruppen ohne Gruppierung: keine.',
    final o => 'Gruppen ohne Gruppierung: ${gruppenListe(o)}',
  });
  b.write('Nur Namen und Moodles interne Nummern (Nr.), für Voraussetzungen und Einstellungen; das Freitextfeld '
      '„Gruppen-ID" liest die App nicht. Mitglieder und ihre Zahl liest die App nicht. '
      '${gs.isEmpty && (ohneGruppierung?.isEmpty ?? true) ? '' : namen.geprueft ? 'Namen, die einen Namensteil von Teilnehmenden tragen, hält die App zurück; die Nummer bleibt nutzbar. '
              'Was sie nicht erkennt, nicht an Dritte weitergeben und nicht in erzeugte Inhalte übernehmen.' : 'Die Teilnehmenden ließen sich nicht sicher lesen: Alle Namen sind zurückgehalten, die Nummern bleiben nutzbar.'}');
  return b.toString();
}

Future<String> gruppierungenLesenText(MoodleZugang moodle, int kurs) async {
  final gelesen = await _lesen(moodle, kurs);
  final ohne = await _ohneGruppierung(moodle, kurs, gelesen.gruppierungen, gelesen.alle);
  // Without any name to show, the participants are not read (E33).
  final ohneNamen = gelesen.gruppierungen.isEmpty && (ohne?.isEmpty ?? true);
  return gruppierungenText(
    kurs,
    await kursBezeichnung(moodle, kurs),
    gelesen.gruppierungen,
    namen: ohneNamen ? GruppenNamen.unbekannt : await GruppenNamen.laden(moodle, kurs),
    ohneGruppierung: ohne,
  );
}

/// Die Meldungen an den Feldern eines erneut gezeigten Formulars; leer, wenn
/// die Seite das abgesendete Formular (erkannt an [marke]) nicht zeigt. Nur so
/// ist eine Ablehnung belegt: Eine Meldung irgendwo auf der Seite kann auch
/// eine unabhängige Benachrichtigung sein.
String _feldfehler(String html, String marke) {
  final f = html_parser
      .parse(html)
      .querySelectorAll('form.mform')
      .where((f) => f.querySelector('input[name="$marke"]') != null)
      .firstOrNull;
  return {
    for (final e in f?.querySelectorAll('.invalid-feedback, .form-control-feedback, .error') ?? const <dom.Element>[])
      if (e.text.trim().isNotEmpty) e.text.trim().replaceAll(RegExp(r'\s+'), ' '),
  }.join(' | ');
}

/// Liest das leere Formular unter [adresse], setzt den [name]n und gibt das
/// Speichern zurück.
Future<Future<void> Function()> _anlegen(MoodleZugang moodle, String adresse, String name, String was) async {
  final r = await moodle.lesen(adresse);
  final form = _formular(r.text, 'form.mform');
  final felder = formularFelder(form);
  setze(felder, 'name', name);
  final knopf = form.querySelectorAll('input[type=submit], button[type=submit]').firstOrNull;
  final knopfName = knopf?.attributes['name'];
  if (knopfName != null && knopfName.isNotEmpty) felder.add(MapEntry(knopfName, knopf!.attributes['value'] ?? '1'));
  final marke = felder.map((e) => e.key).where((k) => k.startsWith('_qf__')).firstOrNull ?? '';
  final ziel = formularZiel(form, r);
  return () async {
    final a = await moodle.senden(ziel, felder);
    if (moodle.umleitungsziel(a) != null) return;
    if (a.status == HttpStatus.forbidden) throw FormularAbgelehnt(formularAbgelehnt(a.status, const []));
    final meldung = a.status == HttpStatus.ok ? _feldfehler(a.text, marke) : '';
    if (meldung.isNotEmpty) throw FormularAbgelehnt('Moodle hat $was nicht angenommen: $meldung.');
    throw MoodleFehler('Moodle hat auf das Speichern von $was nicht wie erwartet geantwortet (HTTP ${a.status}).');
  };
}

/// Der Stand, auf den sich die Freigabe bezieht. [zuordnen]: was der
/// Gruppierung noch fehlt (bei einer neuen alle gewünschten Gruppen);
/// [imKurs]: siehe [kursGruppen].
typedef _Stand = ({Gruppierung? bestehende, List<String> zuordnen, List<String>? imKurs});

/// Die Gruppen aus [zuordnen], die es im Kurs noch nicht gibt; ist das
/// unbekannt, alle.
List<String> _fehlende(_Stand s) => [
  for (final g in s.zuordnen)
    if (s.imKurs == null || !s.imKurs!.any((o) => optionPasst(o, g))) g,
];

Future<_Stand> _stand(MoodleZugang moodle, int kurs, String wunsch, List<String> namen) async {
  final vorhanden = await gruppierungenLesen(moodle, kurs);
  final bestehende = vorhanden.where((g) => g.name.toLowerCase() == wunsch.toLowerCase()).firstOrNull;
  final zuordnen = [
    for (final g in namen)
      if (bestehende == null || !bestehende.gruppen.any((o) => optionPasst(o, g))) g,
  ];
  final nichtsZuTun = bestehende != null && zuordnen.isEmpty;
  return (bestehende: bestehende, zuordnen: zuordnen, imKurs: nichtsZuTun ? null : await kursGruppen(moodle, vorhanden));
}

/// Ohne die Mitgliederzahl am Namen: Sie kann sich ändern, während die
/// Freigabe offen ist, und betrifft sie nicht.
String _ohneZahl(String gruppe) => gruppe.replaceFirst(RegExp(r' \(\d+\)$'), '');

/// Legt eine Gruppierung samt Gruppen an und ordnet die Gruppen zu. Gruppen,
/// die es im Kurs schon gibt, werden nur zugeordnet, fehlende werden angelegt.
/// Gibt es die Gruppierung schon (etwa nach einem Abbruch mitten im Anlegen),
/// werden ihr nur fehlende Gruppen hinzugefügt: nie entfernt, nie umbenannt.
/// Rückgelesen wird zum Schluss die Gruppierung mit ihren Gruppen.
Future<String> gruppierungAnlegen(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int kurs,
  required String name,
  List<String> gruppen = const [],
}) async {
  final wunsch = name.trim();
  if (wunsch.isEmpty) throw MoodleFehler('Der Name der Gruppierung ist leer.');
  final namen = <String>[];
  for (final g in gruppen.map((g) => g.trim())) {
    if (g.isEmpty) throw MoodleFehler('Ein Gruppenname ist leer.');
    if (!namen.any((n) => n.toLowerCase() == g.toLowerCase())) namen.add(g);
  }
  if ([wunsch, ...namen].any((n) => n.toLowerCase().contains(nameZurueckgehalten.toLowerCase()))) {
    throw MoodleFehler('„$nameZurueckgehalten" steht für einen Namen, den die App nicht zeigt, und ist selbst '
        'kein Name. Nichts angelegt. Eine vorhandene Gruppierung wird über ihre Nummer verwendet (groupingid); '
        'den echten Namen kennt die Lehrkraft.');
  }
  final vorab = await _stand(moodle, kurs, wunsch, namen);
  if (vorab.bestehende case final b? when vorab.zuordnen.isEmpty) {
    final gn = await GruppenNamen.laden(moodle, kurs);
    final titel = gn.zurueckhalten(b.name) ? gn.gruppierung(b.name, b.id) : '„${b.name}" (id ${b.id})';
    return 'Unverändert: Die Gruppierung $titel gibt es in Kurs $kurs schon, '
        'mit ${namen.isEmpty ? 'allen gewünschten' : 'diesen'} Gruppen: '
        '${b.mitNummern.map((g) => gn.gruppe(g.name, g.id)).join(', ')}. verified: true';
  }

  _Stand? schonGelesen = vorab;
  int? id;
  final angelegt = <String>[];
  Gruppierung? danach;
  GruppenNamen? namenNachher;

  bool heisstWunsch(Gruppierung g) => g.name.toLowerCase() == wunsch.toLowerCase();

  /// Die Nummer der Gruppierung; bei einer neuen erst nach ihrem Speichern.
  Future<int> nummer() async {
    if (id case final bekannt?) return bekannt;
    final neu = (await gruppierungenLesen(moodle, kurs)).where(heisstWunsch);
    if (neu.length != 1) {
      throw MoodleFehler('Die Gruppierung „$wunsch" war nach dem Speichern nicht eindeutig zu finden '
          '(${neu.length} Treffer). Nichts weiter angelegt.');
    }
    return id = neu.single.id;
  }

  List<Schreibaktion> aktionen(_Stand s) {
    id = s.bestehende?.id;
    return [
      if (s.bestehende == null)
        Schreibaktion(
          'Gruppierung „$wunsch" anlegen',
          () => _anlegen(moodle, '/group/grouping.php?courseid=$kurs', wunsch, 'die Gruppierung „$wunsch"'),
        ),
      for (final g in _fehlende(s))
        Schreibaktion('Gruppe „$g" anlegen${s.imKurs == null ? ', falls es sie im Kurs nicht gibt' : ''}', () async {
          final gruppierung = await nummer();
          // Ohne bisherige Gruppierung zeigt erst die Zuordnungsseite der
          // neuen, welche Gruppen es schon gibt.
          if (s.imKurs == null) {
            final (zf, _) = await _zuordnung(moodle, gruppierung);
            if (_optionen(zf, 'addselect[]').any((o) => optionPasst(o.$2, g))) return () async {};
          }
          final senden = await _anlegen(moodle, '/group/group.php?courseid=$kurs', g, 'die Gruppe „$g"');
          return () async {
            await senden();
            angelegt.add(g);
          };
        }),
      if (s.zuordnen.isNotEmpty)
        Schreibaktion('Gruppen zuordnen: ${s.zuordnen.join(', ')}', () async {
          final (zf, seite) = await _zuordnung(moodle, await nummer());
          // Was nicht zur Auswahl steht, nennt die Rückleseprobe als fehlend.
          final waehlen = [
            for (final g in s.zuordnen) ?_optionen(zf, 'addselect[]').where((o) => optionPasst(o.$2, g)).firstOrNull?.$1,
          ];
          if (waehlen.isEmpty) {
            throw MoodleFehler('Keine der Gruppen steht zur Zuordnung bereit: ${s.zuordnen.join(', ')}.');
          }
          final felder = formularFelder(zf)..removeWhere((e) => e.key == 'addselect[]' || e.key == 'removeselect[]');
          felder.addAll([for (final w in waehlen) MapEntry('addselect[]', w)]);
          felder.add(MapEntry('add', zf.querySelector('input[name=add]')?.attributes['value'] ?? '1'));
          // Die Nummer der Gruppierung steht in der Adresse des Formulars, nicht in einem Feld.
          final ziel = formularZiel(zf, seite);
          return () async {
            final a = await moodle.senden(ziel, felder);
            if (moodle.umleitungsziel(a) != null) return;
            if (a.status == HttpStatus.forbidden) throw FormularAbgelehnt(formularAbgelehnt(a.status, const []));
            if (a.status >= 400) {
              throw MoodleFehler('Moodle hat auf die Zuordnung der Gruppen mit HTTP ${a.status} geantwortet.');
            }
          };
        }),
    ];
  }

  final ergebnis = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Stand>(
      ziel: Formularziel.gruppierungen(kurs),
      name: const OhneNamenspruefung('Das Werkzeug nimmt keine Nummer eines bestehenden Objekts.'),
      lesen: () async {
        final s = schonGelesen ?? await _stand(moodle, kurs, wunsch, namen);
        schonGelesen = null;
        return s;
      },
      stand: (s) => {
        'gruppierung': switch (s.bestehende) {
          null => 'fehlt',
          final b => '${b.id} ${b.name}\n${(b.gruppen.map(_ohneZahl).toList()..sort()).join('\n')}',
        },
        'neue gruppen': s.imKurs == null ? 'unbekannt' : _fehlende(s).join('\n'),
      },
      zielstand: (s) => {
        'gruppierung': wunsch,
        'gruppen': [...?s.bestehende?.gruppen.map(_ohneZahl), ...s.zuordnen].join('\n'),
      },
      anfrage: (s) async => FreigabeAnfrage(
          testziel: Testziel(kurse: [kurs]),
        titel: s.bestehende == null ? 'Gruppierung anlegen?' : 'Gruppen einer Gruppierung ergänzen?',
        punkte: [
          '${s.bestehende == null ? 'Gruppierung' : 'Bestehende Gruppierung'} „$wunsch" in ${await kursBezeichnung(moodle, kurs)}',
          if (s.zuordnen.isNotEmpty)
            '${s.bestehende == null ? 'Gruppen darin' : 'Gruppen, die hinzukommen'}: ${s.zuordnen.join(', ')}',
          if (s.imKurs == null && s.zuordnen.isNotEmpty)
            'Welche dieser Gruppen es im Kurs schon gibt, ist vorab nicht festzustellen; vorhandene werden nur zugeordnet, '
                'fehlende angelegt.'
          else if (_fehlende(s).isNotEmpty)
            'Neu angelegt werden die Gruppen: ${_fehlende(s).join(', ')}',
          'Gruppen und Gruppierungen haben keine Mitglieder aus dieser Aktion; Lernende werden nicht hinzugefügt.',
        ],
        vergleich: const [],
        knopf: 'Anlegen',
        ohneEntscheidung: 'wird nichts angelegt',
        ab: Bestaetigungen.alle,
      ),
      aktionen: aktionen,
      // Die Gruppierung mit genau den gewünschten Gruppen.
      pruefen: (s) async {
        final treffer = [
          for (final g in await gruppierungenLesen(moodle, kurs))
            if (id == null ? heisstWunsch(g) : g.id == id) g,
        ];
        danach = treffer.length == 1 ? treffer.single : null;
        namenNachher = await GruppenNamen.laden(moodle, kurs);
        id ??= danach?.id;
        final fehlt = [
          for (final g in namen)
            if (!(danach?.gruppen.any((o) => optionPasst(o, g)) ?? false)) g,
        ];
        return Rueckprobe(abweichungen: [
          if (treffer.isEmpty) 'Die Gruppierung „$wunsch" ist nicht zu finden',
          if (treffer.length > 1) 'Die Gruppierung „$wunsch" steht ${treffer.length}-mal im Kurs',
          if (fehlt.isNotEmpty) 'In der Gruppierung fehlen: ${fehlt.join(', ')}',
        ]);
      },
      meldung: (s, wieGeplant) {
        final gn = namenNachher!;
        final titel = gn.zurueckhalten(wunsch)
            ? gn.gruppierung(wunsch, id)
            : 'Gruppierung „$wunsch"${id == null ? '' : ' (id $id)'}';
        String gruppe(String name) => gn.gruppe(
            name, danach?.mitNummern.where((g) => optionPasst(g.name, name)).firstOrNull?.id);
        return '${!wieGeplant ? 'NICHT vollständig angelegt' : s.bestehende == null ? 'Angelegt' : 'Ergänzt'}: '
            '$titel in Kurs $kurs '
            'mit Gruppen: ${danach == null || danach!.gruppen.isEmpty ? 'keine' : danach!.mitNummern.map((g) => gn.gruppe(g.name, g.id)).join(', ')}.'
            '${angelegt.isEmpty ? '' : ' Neu angelegte Gruppen: ${angelegt.map(gruppe).join(', ')}.'}';
      },
    ),
  );
  return ergebnis.text;
}
