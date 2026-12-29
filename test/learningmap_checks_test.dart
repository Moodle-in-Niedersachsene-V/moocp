// Pure domain tests for learning-map reachability and completion-condition
// warnings (#831). No Moodle or Flutter required.
import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/learningmap_checks.dart';

void main() {
  group('learningMapWarnings (pure domain)', () {
    test('emits no warnings when all linked places are reachable and tracked', () {
      const graph = LearningMapGraph(
        places: [
          LearningMapPlaceNode(id: 'p1', cmid: 101),
          LearningMapPlaceNode(id: 'p2', cmid: 102),
          LearningMapPlaceNode(id: 'p3', cmid: 103),
          LearningMapPlaceNode(id: 'p4'), // planned leaf at the end is harmless
        ],
        edges: [
          LearningMapEdge('p1', 'p2'),
          LearningMapEdge('p2', 'p3'),
          LearningMapEdge('p3', 'p4'),
        ],
        startingPlaces: {'p1'},
      );

      final warnings = learningMapWarnings(
        graph,
        activityNames: const {101: 'ZZ Eins', 102: 'ZZ Zwei', 103: 'ZZ Drei'},
      );

      expect(warnings, isEmpty);
    });

    test('warns with bypass suggestion when a planned predecessor blocks a linked place', () {
      const graph = LearningMapGraph(
        places: [
          LearningMapPlaceNode(id: 'p1', cmid: 101),
          LearningMapPlaceNode(id: 'p2'), // planned blocker
          LearningMapPlaceNode(id: 'p3', cmid: 103),
          LearningMapPlaceNode(id: 'p4'), // unrelated planned leaf off p1
          LearningMapPlaceNode(id: 'p5'), // planned leaf behind p3
        ],
        edges: [
          LearningMapEdge('p1', 'p2'),
          LearningMapEdge('p2', 'p3'),
          LearningMapEdge('p1', 'p4'),
          LearningMapEdge('p3', 'p5'),
        ],
        startingPlaces: {'p1'},
      );

      final reachability = analyzeLearningMapReachability(graph);
      expect(reachability.blockedPlaces, ['p3']);
      expect(reachability.blockingPredecessors, ['p2']);
      expect(reachability.disconnectedPlaces, isEmpty);

      final warnings = learningMapWarnings(
        graph,
        activityNames: const {101: 'ZZ Eins', 103: 'ZZ Drei'},
      );
      expect(warnings, hasLength(1));
      expect(
        warnings.single,
        allOf(contains('p3 erst hinter p2'), contains('Umgehung'), isNot(contains('p4')), isNot(contains('p5'))),
      );
    });

    test('warns with bypass suggestion when a hidden activity blocks a linked place', () {
      const graph = LearningMapGraph(
        places: [
          LearningMapPlaceNode(id: 'p1', cmid: 101),
          LearningMapPlaceNode(id: 'p2', cmid: 102),
          LearningMapPlaceNode(id: 'p3', cmid: 103),
        ],
        edges: [
          LearningMapEdge('p1', 'p2'),
          LearningMapEdge('p2', 'p3'),
        ],
        startingPlaces: {'p1'},
      );

      final warnings = learningMapWarnings(
        graph,
        hiddenCmids: const {102},
        activityNames: const {101: 'ZZ Eins', 102: 'ZZ Zwei', 103: 'ZZ Drei'},
      );

      expect(warnings, hasLength(1));
      expect(warnings.single, allOf(contains('p3 erst hinter p2'), contains('Umgehung')));
    });

    test('emits no reachability warning when a bypass around a planned place exists', () {
      const graph = LearningMapGraph(
        places: [
          LearningMapPlaceNode(id: 'p1', cmid: 101),
          LearningMapPlaceNode(id: 'p2'),
          LearningMapPlaceNode(id: 'p3', cmid: 103),
        ],
        edges: [
          LearningMapEdge('p1', 'p2'),
          LearningMapEdge('p2', 'p3'),
          LearningMapEdge('p1', 'p3'), // bypass
        ],
        startingPlaces: {'p1'},
      );

      expect(
        learningMapWarnings(graph, activityNames: const {101: 'ZZ Eins', 103: 'ZZ Drei'}),
        isEmpty,
      );
    });

    test('suggests adding a reachable start place when a planned start blocks its successor', () {
      const graph = LearningMapGraph(
        places: [
          LearningMapPlaceNode(id: 'p1'), // planned start
          LearningMapPlaceNode(id: 'p2', cmid: 102),
          LearningMapPlaceNode(id: 'p3', cmid: 103), // disconnected
        ],
        edges: [LearningMapEdge('p1', 'p2')],
        startingPlaces: {'p1'},
      );

      final warnings = learningMapWarnings(
        graph,
        activityNames: const {102: 'ZZ Zwei', 103: 'ZZ Drei'},
      );

      expect(warnings, hasLength(2));
      expect(
        warnings[0],
        allOf(
          contains('p2 erst hinter p1'),
          contains('einen erreichbaren Ort zusätzlich als Startort setzen'),
          isNot(contains('direkten Weg an p1 vorbei')),
        ),
      );
      expect(warnings[1], allOf(contains('p3'), contains('Umgehung')));
    });

    test('reports only missing start place when startingPlaces is empty', () {
      const graph = LearningMapGraph(
        places: [
          LearningMapPlaceNode(id: 'p1', cmid: 101),
          LearningMapPlaceNode(id: 'p2', cmid: 102),
        ],
        edges: [LearningMapEdge('p1', 'p2')],
        startingPlaces: {},
      );

      final warnings = learningMapWarnings(
        graph,
        activityNames: const {101: 'ZZ Eins', 102: 'ZZ Zwei'},
      );

      expect(warnings, ['Kein Startort: Lernende sehen anfangs nichts.']);
    });

    test('warns about linked activities without completion conditions', () {
      const graph = LearningMapGraph(
        places: [
          LearningMapPlaceNode(id: 'p1', cmid: 101),
          LearningMapPlaceNode(id: 'p2', cmid: 102),
        ],
        edges: [LearningMapEdge('p1', 'p2')],
        startingPlaces: {'p1'},
      );

      final warnings = learningMapWarnings(
        graph,
        activityNames: const {101: 'ZZ Eins', 102: 'ZZ Zwei'},
        untrackedCmids: const {102},
      );

      expect(warnings, hasLength(1));
      expect(warnings.single, allOf(contains('Abschlussbedingung'), contains('„ZZ Zwei“')));
    });

    test('parses placestore maps with numeric, string, and empty linkedActivity values', () {
      final graph = LearningMapGraph.fromPlacestore({
        'places': [
          {'id': 'p1', 'linkedActivity': '101'},
          {'id': 'p2', 'linkedActivity': 0},
          {'id': 'p3', 'linkedActivity': 103},
        ],
        'paths': [
          {'id': 'p1_2', 'fid': 'p1', 'sid': 'p2'},
          {'id': 'p2_3', 'fid': 'p2', 'sid': 'p3'},
        ],
        'startingplaces': ['p1'],
      });

      final reachability = analyzeLearningMapReachability(graph);
      expect(graph.linkedCmids, {101, 103});
      expect(reachability.blockedPlaces, ['p3']);
      expect(reachability.blockingPredecessors, ['p2']);
    });
  });
}
