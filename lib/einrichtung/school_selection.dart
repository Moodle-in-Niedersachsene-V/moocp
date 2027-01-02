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

/// The answer „my federal state / school type is missing“. No skill can name
/// it, but a skill that leaves the state or the types open fits it too.
const otherAnswer = 'andere';

/// The teacher's answer. The school types are asked for a missing federal
/// state too: a skill may belong to a school type in every state.
class SchoolSelection {
  const SchoolSelection(this.federalState, this.schoolTypes);

  /// An id of [federalStateNames] or [otherAnswer].
  final String federalState;

  /// Ids of [schoolTypeNames] and possibly [otherAnswer].
  final Set<String> schoolTypes;

  /// A selection the teacher can go on with.
  bool get isComplete =>
      (federalState == otherAnswer || federalStateNames.containsKey(federalState)) && schoolTypes.isNotEmpty;

  /// Reads the two stored values; null when they are no valid answer (never
  /// asked, or damaged), so the app asks again.
  static SchoolSelection? parse(Object? federalState, Object? schoolTypes) {
    if (federalState is! String || schoolTypes is! List) return null;
    final types = {
      for (final t in schoolTypes)
        if (t is String && (schoolTypeNames.containsKey(t) || t == otherAnswer)) t,
    };
    final s = SchoolSelection(federalState, types);
    return s.isComplete ? s : null;
  }

  /// One line for the teacher, e.g. „Niedersachsen · Grundschule“.
  String get description {
    final state = federalStateNames[federalState] ?? 'Bundesland fehlt in moocp';
    final types = [
      for (final MapEntry(:key, :value) in schoolTypeNames.entries)
        if (schoolTypes.contains(key)) value,
      if (schoolTypes.contains(otherAnswer)) 'eine Schulform, die in moocp fehlt',
    ];
    return '$state · ${types.join(', ')}';
  }
}

/// To whom a skill belongs: a federal state, school types, or both. What is
/// left out does not matter. A skill without a region is general and always
/// wanted. The skills of the app ([appSkillRegions]) and of plugins
/// (`regionalSkills` in `plugin.json`) share this format and this rule.
class SkillRegion {
  const SkillRegion({this.federalState, this.schoolTypes})
      : assert(federalState != null || schoolTypes != null, 'a general skill has no region');

  /// Null: every federal state, also one missing in moocp.
  final String? federalState;

  /// One of them is enough. Null: every school type, also one missing in moocp.
  final Set<String>? schoolTypes;

  /// Whether everything named fits. Without an answer, or with an unknown state
  /// or type, nothing fits.
  bool matches(SchoolSelection? selection) {
    if (selection == null) return false;
    final state = federalState;
    final types = schoolTypes;
    return (state == null || state != otherAnswer && state == selection.federalState) &&
        (types == null || types.any((t) => t != otherAnswer && selection.schoolTypes.contains(t)));
  }

  /// For the teacher, e.g. „Niedersachsen: Grundschule, Gymnasium“, or only the
  /// part that is named. What moocp does not know stays as it was written.
  String get description => [
    if (federalState case final s?) federalStateNames[s] ?? s,
    if (schoolTypes case final types?) types.map((t) => schoolTypeNames[t] ?? t).join(', '),
  ].join(': ');
}

/// The skills of the app that belong to a federal state, to school types or to
/// both; all other skills of the app are general.
const appSkillRegions = {
  'grundschule-niedersachsen': SkillRegion(federalState: 'niedersachsen', schoolTypes: {'grundschule'}),
  'hauptschule-niedersachsen': SkillRegion(federalState: 'niedersachsen', schoolTypes: {'hauptschule'}),
  'realschule-niedersachsen': SkillRegion(federalState: 'niedersachsen', schoolTypes: {'realschule'}),
  'oberschule-niedersachsen': SkillRegion(federalState: 'niedersachsen', schoolTypes: {'oberschule'}),
  'gymnasium-niedersachsen': SkillRegion(federalState: 'niedersachsen', schoolTypes: {'gymnasium'}),
  'gesamtschule-niedersachsen': SkillRegion(federalState: 'niedersachsen', schoolTypes: {'gesamtschule'}),
  'bbs-niedersachsen': SkillRegion(federalState: 'niedersachsen', schoolTypes: {'bbs'}),
};
