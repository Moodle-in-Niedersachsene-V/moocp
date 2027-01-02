// Federal state and school types (E53): what the teacher answered, and which
// skills belong to which answer. No Flutter, no files: the setup, the settings,
// the plugins and the query page all decide with this.

/// The federal states moocp has skills for, id and display name.
const federalStateNames = {'niedersachsen': 'Niedersachsen'};

/// The school types that can be chosen, id and display name.
const schoolTypeNames = {
  'grundschule': 'Grundschule',
  'hauptschule': 'Hauptschule',
  'realschule': 'Realschule',
  'oberschule': 'Oberschule',
  'gymnasium': 'Gymnasium',
  'gesamtschule': 'Gesamtschule',
  'bbs': 'Berufsbildende Schulen',
};

/// School types shown as not available yet.
const schoolTypesNotYet = ['Abendgymnasium', 'Kolleg', 'Förderschule'];

/// The answer „my federal state / school type is missing“. No skill belongs
/// to it.
const otherAnswer = 'andere';

/// The teacher's answer. With a missing federal state there are no school
/// types: nothing could belong to them.
class SchoolSelection {
  const SchoolSelection(this.federalState, [this.schoolTypes = const {}]);

  /// An id of [federalStateNames] or [otherAnswer].
  final String federalState;

  /// Ids of [schoolTypeNames] and possibly [otherAnswer].
  final Set<String> schoolTypes;

  /// A selection the teacher can go on with.
  bool get isComplete => federalState == otherAnswer || (federalStateNames.containsKey(federalState) && schoolTypes.isNotEmpty);

  /// Reads the two stored values; null when they are no valid answer (never
  /// asked, or damaged), so the app asks again.
  static SchoolSelection? parse(Object? federalState, Object? schoolTypes) {
    if (federalState is! String) return null;
    if (federalState == otherAnswer) return const SchoolSelection(otherAnswer);
    if (schoolTypes is! List) return null;
    final types = {
      for (final t in schoolTypes)
        if (t is String && (schoolTypeNames.containsKey(t) || t == otherAnswer)) t,
    };
    final s = SchoolSelection(federalState, types);
    return s.isComplete ? s : null;
  }

  /// One line for the teacher, e.g. „Niedersachsen · Grundschule“.
  String get description {
    if (federalState == otherAnswer) return 'Bundesland fehlt in moocp';
    final types = [
      for (final MapEntry(:key, :value) in schoolTypeNames.entries)
        if (schoolTypes.contains(key)) value,
      if (schoolTypes.contains(otherAnswer)) 'eine Schulform, die in moocp fehlt',
    ];
    return '${federalStateNames[federalState]} · ${types.join(', ')}';
  }
}

/// To whom a skill belongs. A skill without one is general and always wanted.
class SkillRegion {
  const SkillRegion(this.federalState, this.schoolTypes);

  final String federalState;
  final Set<String> schoolTypes;

  /// Whether the federal state and at least one school type fit. Without an
  /// answer, or with an unknown state or type, nothing fits.
  bool matches(SchoolSelection? selection) =>
      selection != null &&
      federalState != otherAnswer &&
      selection.federalState == federalState &&
      schoolTypes.any((t) => t != otherAnswer && selection.schoolTypes.contains(t));
}

/// The skills of the app that belong to a federal state and school types; all
/// other skills of the app are general.
const appSkillRegions = {
  'grundschule-niedersachsen': SkillRegion('niedersachsen', {'grundschule'}),
  'hauptschule-niedersachsen': SkillRegion('niedersachsen', {'hauptschule'}),
  'realschule-niedersachsen': SkillRegion('niedersachsen', {'realschule'}),
  'oberschule-niedersachsen': SkillRegion('niedersachsen', {'oberschule'}),
  'gymnasium-niedersachsen': SkillRegion('niedersachsen', {'gymnasium'}),
  'gesamtschule-niedersachsen': SkillRegion('niedersachsen', {'gesamtschule'}),
  'bbs-niedersachsen': SkillRegion('niedersachsen', {'bbs'}),
};
