// Pure domain checks for learning maps: reachability of linked places when
// planned places and hidden activities are excluded as passable predecessors,
// and missing completion conditions on linked activities (#831).

import 'lernlandkarte.dart' show ortsziel;
import 'lernlandkarte_entwurf.dart' as entwurf;

/// A place in a learning map, reduced to what reachability and completion checks
/// need.
class LearningMapPlaceNode {
  const LearningMapPlaceNode({required this.id, this.cmid});

  final String id;

  /// Linked activity cmid, or null for a planned place without a target.
  final int? cmid;
}

/// An undirected path between two places in a learning map.
class LearningMapEdge {
  const LearningMapEdge(this.from, this.to);

  final String from;
  final String to;
}

/// Pure graph view of a learning map, constructible from a [MapDraft] or a
/// Moodle `placestore` map.
class LearningMapGraph {
  const LearningMapGraph({
    required this.places,
    required this.edges,
    required this.startingPlaces,
  });

  factory LearningMapGraph.fromDraft(entwurf.MapDraft draft) => LearningMapGraph(
    places: [for (final p in draft.places) LearningMapPlaceNode(id: p.id, cmid: p.activity?.cmid)],
    edges: [for (final w in draft.paths) LearningMapEdge(w.from, w.to)],
    startingPlaces: entwurf.startingPlaces(draft).toSet(),
  );

  factory LearningMapGraph.fromPlacestore(Map<String, dynamic> placestore) {
    final rawPlaces = placestore['places'] is List ? placestore['places'] as List : const [];
    final rawPaths = placestore['paths'] is List ? placestore['paths'] as List : const [];
    final rawStarts = placestore['startingplaces'] is List ? placestore['startingplaces'] as List : const [];
    final places = <LearningMapPlaceNode>[];
    for (final entry in rawPlaces) {
      if (entry is! Map) continue;
      final id = entry['id'];
      if (id is! String || id.isEmpty) continue;
      final cmid = ortsziel(entry['linkedActivity']);
      places.add(LearningMapPlaceNode(id: id, cmid: cmid == null || cmid == 0 ? null : cmid));
    }
    final edges = <LearningMapEdge>[];
    for (final entry in rawPaths) {
      if (entry is! Map) continue;
      final from = entry['fid'] ?? entry['from'];
      final to = entry['sid'] ?? entry['to'];
      if (from is String && to is String) {
        edges.add(LearningMapEdge(from, to));
      }
    }
    return LearningMapGraph(
      places: places,
      edges: edges,
      startingPlaces: {
        for (final s in rawStarts)
          if (s is String) s,
      },
    );
  }

  final List<LearningMapPlaceNode> places;
  final List<LearningMapEdge> edges;
  final Set<String> startingPlaces;

  /// All distinct linked activity cmids referenced by places of this map, in
  /// map place order.
  Set<int> get linkedCmids => {for (final p in places) ?p.cmid};
}

/// Reachability analysis for a learning map's linked places.
class LearningMapReachability {
  const LearningMapReachability({
    required this.hasPlaces,
    required this.hasStartingPlaces,
    required this.hasPassableStart,
    required this.blockedPlaces,
    required this.blockingPredecessors,
    required this.disconnectedPlaces,
    required this.allReachable,
    required this.passableReachable,
  });

  final bool hasPlaces;
  final bool hasStartingPlaces;
  final bool hasPassableStart;

  /// Linked, non-hidden places that are connected to a start place in the full
  /// graph, but unreachable once planned and hidden places are excluded.
  final List<String> blockedPlaces;

  /// Planned or hidden places lying between start places and [blockedPlaces].
  final List<String> blockingPredecessors;

  /// Linked, non-hidden places that have no path from any start place at all
  /// (including when the map has no start places).
  final List<String> disconnectedPlaces;

  /// All place ids reachable from [LearningMapGraph.startingPlaces] when every
  /// place is treated as passable.
  final Set<String> allReachable;

  /// All place ids reachable from [LearningMapGraph.startingPlaces] when only
  /// linked, non-hidden places are passable.
  final Set<String> passableReachable;

  bool get hasUnreachable => blockedPlaces.isNotEmpty || disconnectedPlaces.isNotEmpty;
}

/// Analyzes reachability of linked places in [graph], excluding planned places
/// (no target) and activities in [hiddenCmids] as passable predecessors.
LearningMapReachability analyzeLearningMapReachability(
  LearningMapGraph graph, {
  Set<int> hiddenCmids = const {},
}) {
  Set<String> bfs(Set<String> starts, Set<String> allowed) {
    final found = {...starts.where(allowed.contains)};
    final open = [...found];
    while (open.isNotEmpty) {
      final at = open.removeLast();
      for (final edge in graph.edges) {
        final other = edge.from == at ? edge.to : (edge.to == at ? edge.from : null);
        if (other != null && allowed.contains(other) && found.add(other)) {
          open.add(other);
        }
      }
    }
    return found;
  }

  final allIds = {for (final p in graph.places) p.id};
  final passableIds = {
    for (final p in graph.places)
      if (p.cmid != null && !hiddenCmids.contains(p.cmid)) p.id,
  };
  final allReachable = bfs(graph.startingPlaces, allIds);
  final passableReachable = bfs(graph.startingPlaces, passableIds);

  final blockedPlaces = [
    for (final p in graph.places)
      if (passableIds.contains(p.id) && allReachable.contains(p.id) && !passableReachable.contains(p.id)) p.id,
  ];
  final disconnectedPlaces = [
    for (final p in graph.places)
      if (passableIds.contains(p.id) && !allReachable.contains(p.id)) p.id,
  ];

  final blockingPredecessors = <String>[];
  if (blockedPlaces.isNotEmpty) {
    final blockedSet = blockedPlaces.toSet();
    // Forward search from start places without crossing blocked places keeps
    // planned/hidden leaves behind a blocked place out of the blocker list.
    final beforeBlocked = bfs(graph.startingPlaces, allIds.difference(blockedSet));
    final unreached = allReachable.difference(passableReachable);
    final reachingBlocked = bfs(blockedSet, unreached);
    for (final p in graph.places) {
      if (!passableIds.contains(p.id) && beforeBlocked.contains(p.id) && reachingBlocked.contains(p.id)) {
        blockingPredecessors.add(p.id);
      }
    }
  }

  return LearningMapReachability(
    hasPlaces: graph.places.isNotEmpty,
    hasStartingPlaces: graph.startingPlaces.isNotEmpty,
    hasPassableStart: graph.startingPlaces.any(passableIds.contains),
    blockedPlaces: blockedPlaces,
    blockingPredecessors: blockingPredecessors,
    disconnectedPlaces: disconnectedPlaces,
    allReachable: allReachable,
    passableReachable: passableReachable,
  );
}

/// German warnings for unreachable linked places, with a bypass („Umgehung“)
/// or start-place suggestion.
List<String> learningMapReachabilityWarnings(LearningMapReachability reachability) {
  if (!reachability.hasStartingPlaces) {
    return reachability.hasPlaces ? const ['Kein Startort: Lernende sehen anfangs nichts.'] : const [];
  }
  final warnings = <String>[];
  if (reachability.blockedPlaces.isNotEmpty) {
    final behind = reachability.blockedPlaces.join(', ');
    if (reachability.blockingPredecessors.isNotEmpty) {
      final blockers = reachability.blockingPredecessors.join(', ');
      final suggestion = reachability.hasPassableStart
          ? 'eine Umgehung (direkten Weg an $blockers vorbei) ergänzen'
          : 'einen erreichbaren Ort zusätzlich als Startort setzen';
      warnings.add(
        'Lücke: $behind erst hinter $blockers erreichbar (geplante oder verborgene Vorgänger zählen nicht); '
        'dorthin kommen Lernende nicht. Vorschlag: $suggestion.',
      );
    } else {
      warnings.add(
        'Lücke: $behind ist vom Startort aus nicht erreichbar; dorthin kommen Lernende nicht. '
        'Vorschlag: eine Umgehung (direkten Weg von einem erreichbaren Ort) ergänzen.',
      );
    }
  }
  if (reachability.disconnectedPlaces.isNotEmpty) {
    final isolated = reachability.disconnectedPlaces.join(', ');
    warnings.add(
      'Unerreichbare verknüpfte Orte: $isolated von keinem Startort aus erreichbar; '
      'dorthin kommen Lernende nicht. Vorschlag: einen Weg vom Startort oder eine Umgehung ergänzen.',
    );
  }
  return warnings;
}

/// Formats German warnings for linked activities without completion tracking
/// or whose completion tracking could not be checked.
List<String> formatLearningMapCompletionWarnings({
  required Iterable<int> targetCmids,
  Map<int, String> activityNames = const {},
  Set<int> untrackedCmids = const {},
  Set<int> uncheckedCmids = const {},
}) {
  String label(int cmid) {
    final name = activityNames[cmid];
    return name == null || name.isEmpty ? 'cmid $cmid' : '„$name“';
  }

  final seen = <int>{};
  final untracked = <String>[];
  final unchecked = <String>[];
  for (final cmid in targetCmids) {
    if (!seen.add(cmid)) continue;
    if (uncheckedCmids.contains(cmid)) unchecked.add(label(cmid));
    if (untrackedCmids.contains(cmid)) untracked.add(label(cmid));
  }

  return [
    if (unchecked.isNotEmpty) 'Abschlussverfolgung nicht geprüft: ${unchecked.join(', ')}',
    if (untracked.isNotEmpty)
      'Ohne Abschlussbedingung (Abschlussverfolgung aus), dort kommen Lernende nicht weiter: '
          '${untracked.join(', ')}.',
  ];
}

/// Combined German warnings for unreachable linked places and missing
/// completion conditions on a single learning map. Returns an empty list when
/// all linked places are reachable and all linked activities have completion
/// tracking enabled.
List<String> learningMapWarnings(
  LearningMapGraph graph, {
  Set<int> hiddenCmids = const {},
  Map<int, String> activityNames = const {},
  Set<int> untrackedCmids = const {},
  Set<int> uncheckedCmids = const {},
}) {
  final reachability = analyzeLearningMapReachability(graph, hiddenCmids: hiddenCmids);
  return [
    ...learningMapReachabilityWarnings(reachability),
    ...formatLearningMapCompletionWarnings(
      targetCmids: graph.linkedCmids,
      activityNames: activityNames,
      untrackedCmids: untrackedCmids,
      uncheckedCmids: uncheckedCmids,
    ),
  ];
}
