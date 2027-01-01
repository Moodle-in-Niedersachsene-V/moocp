import 'dart:convert';

import 'package:html/parser.dart' as html;

import '../freigabe.dart';
import 'elemente.dart' show codeImTextBefunde;
import 'formular.dart';
import 'formular_transport.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'positivliste/ratingallocate.dart';
import 'schreibdatensatz.dart';
import 'schreiben.dart';
import 'sperrliste.dart';

part 'ratingallocate_client.dart';

typedef _State = ({
  Formular settings,
  Map<int, _Topic> topics,
  _Editor? editor,
  bool needsAdditionalConsent,
});

Set<int> _selectedGroups(Felder fields) => {
  for (final field in fields)
    if (field.key == 'groupselector[]') int.parse(field.value),
};

/// Reads only the teacher's topics. With [choice] it also reads the editable
/// fields and available group IDs of that topic.
Future<String> readRatingallocateTopics(
  MoodleZugang moodle,
  int cmid, {
  int? choice,
}) async {
  final client = _Topics(moodle, cmid);
  final settings = await client.settings();
  final topics = await client.list();
  final editor = choice == null
      ? null
      : await client.editor(settings, topics, choice);
  return jsonEncode({
    'cmid': cmid,
    'name': settings.name,
    'themen': [
      for (final entry in topics.entries)
        if (choice == null || entry.key == choice)
          {
            'thema': entry.key,
            'titel': entry.value.title,
            'beschreibung': editor == null
                ? html.parseFragment(entry.value.description).text
                : wertIn(editor.fields, 'explanation[text]'),
            'plaetze': entry.value.capacity,
            'aktiv': entry.value.active,
            if (editor != null) ...{
              'gruppenbeschraenkung': wertIn(editor.fields, 'usegroups') == '1',
              'gruppen': _selectedGroups(editor.fields).toList(),
              'verfuegbare_gruppen': editor.groups.toList(),
            },
          },
    ],
  });
}

// Dates in modedit use Moodle's account timezone. An unzoned value more than
// 14 hours ahead of UTC is certainly future; nearer dates require the extra
// consent unless the session can prove the activity was never shown.
bool _definitelyBeforeOpening(Formular settings) {
  final fields = settings.felder;
  const prefix = 'accesstimestart';
  final parts = [
    for (final field in ['year', 'month', 'day', 'hour', 'minute'])
      int.tryParse(wertIn(fields, '$prefix[$field]') ?? ''),
  ];
  if (parts case [
    final int year,
    final int month,
    final int day,
    final int hour,
    final int minute,
  ]) {
    final start = DateTime.utc(year, month, day, hour, minute);
    return start
            .subtract(const Duration(hours: 14))
            .isAfter(DateTime.now().toUtc()) &&
        settings.form.querySelector(
              'select[name="strategy"]:not([disabled])',
            ) !=
            null;
  }
  return false;
}

bool _validTitle(String title) =>
    title.trim().isNotEmpty &&
    title.runes.length <= 255 &&
    !RegExp(r'[<>]').hasMatch(title);

/// One topic of themen.json in a draft (lernsituation_pruefen): what
/// verteilung_thema_setzen needs for a new topic.
void checkRatingallocateDraftTopic(Map<Object?, Object?> topic) {
  final title = topic['titel'];
  final capacity = topic['plaetze'];
  if (title is! String || !_validTitle(title)) {
    throw MoodleFehler('"titel" muss reiner Text mit höchstens 255 Zeichen sein.');
  }
  if (capacity is! int || capacity < 0) {
    throw MoodleFehler('"plaetze" muss eine Zahl ab 0 sein.');
  }
}

/// Changes one topic in place, or creates or deletes one. A single topic per
/// call keeps irreversible actions independently reviewable.
Future<String> writeRatingallocateTopic(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int cmid,
  required String name,
  int? choice,
  String? previousTitle,
  String? title,
  String? description,
  int? capacity,
  bool? active,
  List<int>? groups,
  required bool delete,
}) async {
  final client = _Topics(moodle, cmid);
  if (choice == null && (delete || title == null || capacity == null) ||
      choice != null &&
          (choice < 1 ||
              previousTitle == null ||
              previousTitle.trim().isEmpty)) {
    throw MoodleFehler(
      'Neue Themen brauchen Titel und Plätze. Bestehende Themen brauchen Nummer und bisherigen Titel.',
    );
  }
  if (title != null && !_validTitle(title) ||
      capacity != null && capacity < 0 ||
      groups != null &&
          (groups.any((id) => id < 1) ||
              groups.length != groups.toSet().length)) {
    throw MoodleFehler(
      'Titel muss reiner Text mit höchstens 255 Zeichen sein. Plätze und Gruppennummern prüfen.',
    );
  }
  final hasChanges =
      title != null ||
      description != null ||
      capacity != null ||
      active != null ||
      groups != null;
  if (delete == hasChanges) {
    throw MoodleFehler(
      'Bitte entweder Angaben zum Thema ändern oder das Thema löschen.',
    );
  }
  if (description != null &&
      (codeImTextBefunde({'explanation': description}).isNotEmpty ||
          html.parseFragment(description).querySelector('iframe') != null ||
          description.contains('@@PLUGINFILE@@') ||
          description.contains('@@ELEMENT@@'))) {
    throw MoodleFehler(
      'Die Themenbeschreibung muss HTML ohne ausführbaren Code, Rahmen oder Dateiplatzhalter sein.',
    );
  }

  Future<_State> readState() async {
    final settings = await client.settings();
    final topics = await client.list();
    if (choice != null) {
      final topic = topics[choice];
      if (topic == null) {
        throw MoodleFehler(
          'Thema $choice gehört nicht zur Themenliste von cmid $cmid.',
        );
      }
      nameBestaetigen(previousTitle!, topic.title, 'Thema $choice');
    }
    final editor = delete
        ? null
        : await client.editor(settings, topics, choice);
    if (groups != null && !editor!.groups.containsAll(groups)) {
      throw MoodleFehler(
        'Mindestens eine Gruppennummer fehlt in der Gruppenauswahl des Themenformulars.',
      );
    }
    return (
      settings: settings,
      topics: topics,
      editor: editor,
      needsAdditionalConsent:
          delete &&
          !_definitelyBeforeOpening(settings) &&
          !await untouchedSinceCreated(moodle, cmid, settings.kurs),
    );
  }

  Map<String, String> stable(Felder fields) => {
    for (final field in fields)
      if (const {
        'title',
        'maxsize',
        'explanation[text]',
        'active',
        'usegroups',
      }.contains(field.key))
        field.key: field.key == 'explanation[text]'
            ? normalisiert(field.value)
            : field.value.trim(),
    'gruppen': (_selectedGroups(fields).toList()..sort()).join(','),
  };

  Felder wanted(_Editor editor) {
    final fields = [...editor.fields];
    if (title != null) setze(fields, 'title', title.trim());
    if (description != null) setze(fields, 'explanation[text]', description);
    if (capacity != null) setze(fields, 'maxsize', '$capacity');
    if (active != null) setze(fields, 'active', active ? '1' : '0');
    if (groups != null) {
      setze(fields, 'usegroups', groups.isEmpty ? '0' : '1');
      fields.removeWhere((field) => field.key == 'groupselector[]');
      fields.addAll(groups.map((id) => MapEntry('groupselector[]', '$id')));
    }
    return fields;
  }

  int? savedChoice = choice;
  final result = await schreibvorgang(
    moodle,
    freigaben,
    Schreibauftrag<_State>(
      ziel: Formularziel.inhalt(cmid),
      name: NameGeprueft(
        genannt: name,
        inMoodle: (s) => s.settings.name,
        was: 'Gerechte Verteilung cmid $cmid',
      ),
      lesen: readState,
      stand: (s) => {
        'name': s.settings.name,
        'instanz': wertIn(s.settings.felder, 'instance')!,
        'freigabe': '${s.needsAdditionalConsent}',
        for (final field in s.settings.felder)
          if (field.key.startsWith('accesstime') || field.key == 'visible')
            field.key: field.value,
        for (final entry in s.topics.entries)
          'thema ${entry.key}': jsonEncode([
            entry.value.title,
            vergleichbaresHtml(entry.value.description),
            entry.value.capacity,
            entry.value.active,
          ]),
        if (s.editor case final editor?) ...stable(editor.fields),
      },
      zielstand: (s) => {
        if (delete) 'entfernt': '$choice' else ...stable(wanted(s.editor!)),
      },
      anfrage: (s) async => FreigabeAnfrage(
        titel: delete
            ? 'Thema unwiederbringlich löschen?'
            : choice == null
            ? 'Thema anlegen?'
            : 'Thema ändern?',
        testziel: Testziel(
          kurse: [s.settings.kurs],
          loescht: [if (delete) previousTitle!],
        ),
        punkte: [
          await kursBezeichnung(moodle, s.settings.kurs!),
          'Gerechte Verteilung „${s.settings.name}“ (cmid $cmid)',
          if (choice != null) 'Thema „$previousTitle“ (Nr. $choice)',
          if (delete) 'Vorhandene Wahlen für dieses Thema können unwiederbringlich ihre Zuordnung verlieren.',
          if (active == false) 'Das Thema und seine bisherigen Wahlen zählen bei der Verteilung nicht mehr.',
          if (capacity != null || groups != null) 'Plätze und Gruppenbeschränkung wirken sich auf die Verteilung aus.',
          if (title != null) 'Titel: $title',
          if (description != null)
            'Beschreibung: ${html.parseFragment(description).text ?? ''}',
          if (capacity != null) 'Plätze: $capacity',
          if (active != null) 'Aktiv: ${active ? 'ja' : 'nein'}',
          if (groups != null)
            'Gruppen: ${groups.isEmpty ? 'alle' : groups.join(', ')}',
        ],
        vergleich: const [],
        abhaken: [
          if (s.needsAdditionalConsent) 'Ich will das Thema auch dann löschen, wenn es bereits gewählt wurde.',
        ],
        ab: delete
            ? Bestaetigungen.keine
            : await fuellenAb(moodle, s.settings.kurs, [cmid]),
        knopf: delete ? 'Löschen' : 'Speichern',
        ohneEntscheidung: 'wird nichts geändert',
      ),
      aktionen: (s) => [
        Schreibaktion(delete ? 'Thema löschen' : 'Thema speichern', () async {
          final instance = int.parse(wertIn(s.settings.felder, 'instance')!);
          final caller = _TopicCaller(
            moodle,
            cmid,
            instance: instance,
            choice: choice,
            deleting: delete,
          );
          if (delete) {
            final sesskey = s.settings.sesskey;
            if (sesskey == null || sesskey.isEmpty) {
              throw MoodleFehler('Moodle liefert keinen Sitzungsschlüssel.');
            }
            final target = client.uri('delete_choice', {
              'choiceid': '$choice',
              'sesskey': sesskey,
            });
            return () async =>
                client.checkAnswer(await moodle.aufrufenAls(caller, target));
          }
          final editor = s.editor!;
          final fields = wanted(editor);
          return () async => client.checkAnswer(
            await moodle.sendenAls(caller, editor.action, fields),
          );
        }),
      ],
      pruefen: (s) async {
        final after = await client.list();
        if (delete) {
          return Rueckprobe(
            abweichungen: [
              if (after.containsKey(choice)) 'Thema noch vorhanden',
            ],
          );
        }
        final newIds = after.keys
            .where((id) => !s.topics.containsKey(id))
            .toList();
        if (choice == null && newIds.length != 1) {
          throw MoodleFehler(
            'Neues Thema nicht eindeutig gefunden (${newIds.length} neue Nummern).',
          );
        }
        final id = choice ?? newIds.single;
        savedChoice = id;
        if (!after.containsKey(id)) {
          return const Rueckprobe(abweichungen: ['Thema fehlt in der Liste']);
        }
        final actual = stable(
          (await client.editor(s.settings, after, id)).fields,
        );
        final expected = stable(wanted(s.editor!));
        // Moodle retains stored group associations while usegroups is off.
        if (expected['usegroups'] == '0') expected.remove('gruppen');
        return Rueckprobe(
          abweichungen: [
            for (final entry in expected.entries)
              if (actual[entry.key] != entry.value) 'Thema $id: ${entry.key}',
          ],
        );
      },
      meldung: (s, ok) => ok
          ? 'Thema Nr. $savedChoice in „${s.settings.name}“ ${delete ? 'gelöscht' : 'gespeichert'}.'
          : 'Themenänderung in „${s.settings.name}“ weicht vom Auftrag ab.',
    ),
  );
  return result.text;
}
