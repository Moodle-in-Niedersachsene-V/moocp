// Tools notenstufen_lesen and notenstufen_setzen: the letter steps of a course
// ("Notenstufen", Moodle: grade letters), a setting of the course.
//
// The page is grade/edit/letter/index.php?id=<course context>&edit=1
// (MOODLE_501_STABLE). It loads only the steps of that context, nothing about
// persons; the blocklist lifts the /grade/ rule for exactly this address, and
// the allowlist admits only course contexts determined here.
//
// The form repeats gradeletter[i] and gradeboundary[i]. Moodle takes the number
// of repetitions from the submitted gradeentrycount (formslib,
// repeat_elements), so the button for more fields is not needed. Without the
// checkbox override Moodle deletes the steps of the course, and the site
// default applies again.

import 'package:html/parser.dart' as html_parser;

import '../freigabe.dart';
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_schreiben.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'schreiben.dart';
import 'zeilenvergleich.dart';

/// One step: [name] applies from [from] percent.
typedef LetterStep = ({String name, double from});

typedef _Letters = ({bool own, List<LetterStep> steps, Felder fields});

const _maxSteps = 50;

/// Checks the arguments of notenstufen_setzen before anything is read; null
/// means: back to the site default.
List<LetterStep>? _wanted(List<Map<String, Object?>>? steps, bool standard) {
  if (standard == (steps != null && steps.isNotEmpty)) {
    throw MoodleFehler('Genau eines angeben: stufen oder standard: true.');
  }
  if (standard) return null;
  if (steps!.length > _maxSteps) throw MoodleFehler('Höchstens $_maxSteps Stufen.');
  final boundaries = <String>{};
  final wanted = <LetterStep>[];
  for (final s in steps) {
    final name = '${s['stufe'] ?? ''}'.trim();
    final from = s['ab'];
    if (name.isEmpty || name.length > 255) throw MoodleFehler('Jede stufe braucht einen Namen (höchstens 255 Zeichen).');
    if (from is! num || from < 0 || from > 100) {
      throw MoodleFehler('„$name": ab ist eine Zahl von 0 bis 100 (Prozent).');
    }
    // Moodle stores five decimals.
    if (!boundaries.add(from.toStringAsFixed(5))) {
      throw MoodleFehler('Die Grenze ${_number(from.toDouble())} % ist doppelt vergeben.');
    }
    wanted.add((name: name, from: from.toDouble()));
  }
  return wanted..sort((a, b) => b.from.compareTo(a.from));
}

String _number(double d) =>
    d.toStringAsFixed(5).replaceFirst(RegExp(r'\.?0+$'), '').replaceFirst('.', ',');

String _lines(List<LetterStep> steps) => [for (final s in steps) '${s.name}: ab ${_number(s.from)} %'].join('\n');

/// The context number of the course, from a section page (M.cfg.contextid), as
/// no service used by the app names it. Only such numbers reach the allowlist.
Future<String> _courseContext(MoodleZugang moodle, int kurs) async {
  final course = await kursLesen(moodle, kurs);
  if (course.abschnitte.isEmpty) throw MoodleFehler('Kurs $kurs hat keinen Abschnitt.');
  final page = await moodle.lesen('/course/editsection.php?id=${course.abschnitte.first.id}');
  final details = Seitenangaben.aus(page.text);
  final context = details.kontext;
  // A page of another course (or of the front page) would name a context the
  // allowlist must not admit (E3).
  if (context == null || details.kurs != kurs) {
    throw MoodleFehler('Die Kontextnummer von Kurs $kurs ist nicht zu lesen.');
  }
  moodle.letterContexts.add(context);
  return context;
}

String _address(String context) => '/grade/edit/letter/index.php?id=$context&edit=1';

Future<_Letters> _read(MoodleZugang moodle, String context) async {
  final response = await moodle.lesen(_address(context));
  final form = html_parser
      .parse(response.text)
      .querySelector('input[name="_qf__edit_letter_form"]');
  var element = form;
  while (element != null && element.localName != 'form') {
    element = element.parent;
  }
  if (element == null) {
    throw MoodleFehler('Die Notenstufen sind nicht lesbar (HTTP ${response.status}). Darf diese Sitzung sie im Kurs '
        'ändern (Recht moodle/grade:manageletters)? Fehlt das Recht, erledigt es die Lehrkraft in Moodle oder lässt '
        'es; keinen Umweg suchen.');
  }
  final fields = formularFelder(element);
  final steps = <LetterStep>[];
  for (var i = 0; wertIn(fields, 'gradeletter[$i]') != null; i++) {
    final name = wertIn(fields, 'gradeletter[$i]')!.trim();
    final from = double.tryParse((wertIn(fields, 'gradeboundary[$i]') ?? '').trim().replaceAll(',', '.'));
    if (name.isEmpty) continue;
    if (from == null) throw MoodleFehler('Die Grenze der Stufe „$name" ist nicht lesbar.');
    steps.add((name: name, from: from));
  }
  steps.sort((a, b) => b.from.compareTo(a.from));
  // A hidden override=0 may precede the ticked checkbox.
  final own = fields.any((f) => f.key == 'override' && f.value == '1');
  return (own: own, steps: steps, fields: fields);
}

String _origin(bool own) => own ? 'eigene Stufen des Kurses' : 'Standard der Website (der Kurs übernimmt ihn)';

Future<String> readLetterSteps(MoodleZugang moodle, int kurs) async {
  final letters = await _read(moodle, await _courseContext(moodle, kurs));
  return 'Notenstufen in ${await kursBezeichnung(moodle, kurs)}: ${_origin(letters.own)}\n'
      '${_lines(letters.steps).replaceAll(RegExp('^', multiLine: true), '  ')}';
}

Map<String, String> _state(bool own, List<LetterStep> steps) =>
    {'notenstufen': '${own ? 'eigene' : 'standard'}\n${_lines(steps)}'};

/// Whether [letters] already is what [wanted] asks for.
bool _matches(_Letters letters, List<LetterStep>? wanted) => wanted == null
    ? !letters.own
    : letters.own && _lines(letters.steps) == _lines(wanted);

Future<void> _send(MoodleZugang moodle, String context, Felder fields) async {
  final response = await moodle.senden(_address(context), fields);
  if (moodle.umleitungsziel(response) != null) return;
  final page = html_parser.parse(response.text);
  final shownAgain = page.querySelector('input[name="_qf__edit_letter_form"]') != null;
  final message = 'Moodle hat die Notenstufen nicht angenommen'
      '${response.status == 200 ? '' : ' (HTTP ${response.status})'}.';
  // Only the form shown again and a refusal by a filter prove that nothing was
  // saved (E37).
  throw response.status == 403 || (response.status == 200 && shownAgain)
      ? FormularAbgelehnt(message)
      : MoodleFehler(message);
}

/// The fields of the read form with [wanted] instead of its steps.
Felder _newFields(Felder read, List<LetterStep>? wanted) {
  if (wanted == null) {
    // Moodle needs the steps of the form for its check; without override it
    // deletes the steps of the course and ignores them.
    return [...read.where((f) => f.key != 'override'), const MapEntry('submitbutton', '1')];
  }
  final replaced = RegExp(r'^(gradeletter\[|gradeboundary\[|override$|gradeentrycount$)');
  return [
    for (final f in read)
      if (!replaced.hasMatch(f.key)) f,
    MapEntry('gradeentrycount', '${wanted.length}'),
    const MapEntry('override', '1'),
    for (final (i, s) in wanted.indexed) ...[
      MapEntry('gradeletter[$i]', s.name),
      MapEntry('gradeboundary[$i]', _number(s.from).replaceAll(',', '.')),
    ],
    const MapEntry('submitbutton', '1'),
  ];
}

Future<String> setLetterSteps(MoodleZugang moodle, Freigaben freigaben,
    {required int kurs, List<Map<String, Object?>>? stufen, bool standard = false}) async {
  final wanted = _wanted(stufen, standard);
  final context = await _courseContext(moodle, kurs);
  final before = await _read(moodle, context);
  if (_matches(before, wanted)) {
    return 'Nichts geändert: Die Notenstufen stehen schon so (${_origin(before.own)}).';
  }
  final courseName = await kursBezeichnung(moodle, kurs);
  _Letters? after;

  final result = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_Letters>(
      ziel: Formularziel.notenstufen(kurs),
      name: const OhneNamenspruefung('Die Notenstufen gehören zum Kurs, den die Nummer nennt.'),
      lesen: () => _read(moodle, context),
      stand: (l) => _state(l.own, l.steps),
      zielstand: (l) => _state(wanted != null, wanted ?? const []),
      anfrage: (l) async => FreigabeAnfrage(
          testziel: Testziel(kurse: [kurs]),
        titel: 'Notenstufen ändern?',
        punkte: [
          courseName,
          if (wanted == null)
            'Die eigenen Stufen des Kurses werden entfernt; es gilt wieder der Standard der Website.',
          'Wirkt auf die Darstellung im Kurs: Gespeicherte Werte bleiben, angezeigte Stufen können sich ändern.',
        ],
        vergleich: zeilenVergleich(_lines(l.steps), wanted == null ? 'Standard der Website' : _lines(wanted)).zeilen,
        knopf: 'Notenstufen ändern',
        ohneEntscheidung: 'wird nichts geändert',
        ab: Bestaetigungen.mittel,
      ),
      aktionen: (_) => [
        Schreibaktion('Notenstufen in Kurs $kurs speichern', () async {
          // Read again for the current sesskey.
          final fields = _newFields((await _read(moodle, context)).fields, wanted);
          return () => _send(moodle, context, fields);
        }),
      ],
      pruefen: (_) async {
        final now = after = await _read(moodle, context);
        return Rueckprobe(abweichungen: [
          if (!_matches(now, wanted))
            '${_origin(now.own)}: ${_lines(now.steps).replaceAll('\n', '; ')}',
        ]);
      },
      meldung: (_, wieGeplant) => wieGeplant ? 'Gespeichert.' : 'Nicht wie geplant gespeichert.',
      nachsatz: (_) => after == null ? null : '${_origin(after!.own)}:\n${_lines(after!.steps)}',
    ),
  );
  return result.text;
}
