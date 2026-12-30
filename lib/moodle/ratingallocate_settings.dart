import 'moodle_antwort.dart';

/// Pflichtangaben und die App-Vorgaben für ein neues Wahlangebot.
Map<String, Object?> ratingallocateCreationSettings(
  Map<String, Object?> settings,
) {
  final strategy = settings['strategy'];
  if (strategy is! String || strategy.trim().isEmpty) {
    throw MoodleFehler(
      'Gerechte Verteilung braucht einstellungen.strategy (Wahlverfahren). Nichts angelegt.',
    );
  }
  DateTime date(String key) {
    final value = settings[key];
    final match = value is String
        ? RegExp(r'^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})$')
              .firstMatch(value.trim())
        : null;
    if (match != null) {
      final [year, month, day, hour, minute] = [
        for (var index = 1; index <= 5; index++) int.parse(match[index]!),
      ];
      final date = DateTime.utc(year, month, day, hour, minute);
      if (date.year == year &&
          date.month == month &&
          date.day == day &&
          date.hour == hour &&
          date.minute == minute) {
        return date;
      }
    }
    throw MoodleFehler(
      'Gerechte Verteilung braucht einstellungen.$key als gültiges Datum JJJJ-MM-TT HH:MM. Nichts angelegt.',
    );
  }

  if (!date('accesstimestop').isAfter(date('accesstimestart'))) {
    throw MoodleFehler(
      'Das Wahlende muss nach dem Wahlbeginn liegen. Nichts angelegt.',
    );
  }
  return {'runalgorithmbycron': false, 'publishdate': 'aus', ...settings};
}
