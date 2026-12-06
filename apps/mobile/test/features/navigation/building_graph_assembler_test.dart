import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mapless_ai/core/errors/exceptions.dart';
import 'package:mapless_ai/core/models/building_model.dart';
import 'package:mapless_ai/core/models/edge_model.dart';
import 'package:mapless_ai/core/models/floor_model.dart';
import 'package:mapless_ai/core/models/navigation_request_model.dart';
import 'package:mapless_ai/core/models/navigation_response_model.dart';
import 'package:mapless_ai/core/models/node_model.dart';
import 'package:mapless_ai/core/state/spatial_state.dart';
import 'package:mapless_ai/core/utils/json_utils.dart';
import 'package:mapless_ai/features/mapping/state/mapping_controller.dart';
import 'package:mapless_ai/features/navigation/domain/spatial_graph.dart';
import 'package:mapless_ai/features/navigation/services/building_graph_assembler.dart';
import 'package:mapless_ai/features/navigation/services/pathfinding_service.dart';

void main() {
  const assembler = BuildingGraphAssembler();
  final pathfindingService = PathfindingService();

  String loadFixtureRaw(String filename) {
    final candidates = [
      '../../test_data/$filename',
      'assets/test_data/$filename',
      'test_data/$filename',
    ];
    for (final p in candidates) {
      final f = File(p);
      if (f.existsSync()) {
        return f.readAsStringSync();
      }
    }
    throw StateError('Test fixture $filename not found in $candidates');
  }

  const testBuilding = BuildingModel(
    id: 'bld-test-01',
    name: 'Test Engineering Block',
    address: '100 Campus Way',
    category: 'academic',
    latitude: 18.46,
    longitude: 73.86,
  );

  const floor1 = FloorModel(
    id: 'f1',
    buildingId: 'bld-test-01',
    floorNumber: 1,
    name: 'Floor 1',
    elevation: 0.0,
  );

  const floor2 = FloorModel(
    id: 'f2',
    buildingId: 'bld-test-01',
    floorNumber: 2,
    name: 'Floor 2',
    elevation: 4.0,
  );

  group('Phase 2: Building-Wide Multi-Floor Graph Assembly & Integration', () {
    test('1. Single-floor graph compatibility (vit_floor_1.json)', () {
      final raw = loadFixtureRaw('vit_floor_1.json');
      final dataset = JsonUtils.parseDatasetString(raw);

      expect(dataset.isMultiFloor, isFalse);
      expect(dataset.effectiveFloors.length, equals(1));
      expect(dataset.interFloorEdges, isEmpty);

      final result = assembler.assembleFromDataset(dataset);
      expect(result.isValid, isTrue);
      expect(result.isMultiFloor, isFalse);
      expect(result.floorCount, equals(1));
      expect(result.allNodes.length, equals(8));
      expect(result.allEdges.length, equals(14));
      expect(result.interFloorEdges, isEmpty);
      expect(result.nodesForFloor('floor-1').length, equals(8));
      expect(result.intraFloorEdgesForFloor('floor-1').length, equals(14));
    });

    test('2. Two-floor graph assembly from vit_two_floors.json', () async {
      final raw = loadFixtureRaw('vit_two_floors.json');
      final dataset = JsonUtils.parseDatasetString(raw);

      expect(dataset.isMultiFloor, isTrue);
      expect(dataset.effectiveFloors.length, equals(2));
      expect(dataset.nodesForFloor('floor-1').length, equals(4));
      expect(dataset.nodesForFloor('floor-2').length, equals(4));
      expect(dataset.interFloorEdges.length, equals(4));

      final result = assembler.assembleFromDataset(dataset);
      expect(result.isValid, isTrue);
      expect(result.isMultiFloor, isTrue);
      expect(result.floorCount, equals(2));
      expect(result.allNodes.length, equals(8));
      expect(result.allEdges.length, equals(16));
      expect(result.interFloorEdges.length, equals(4));
      expect(result.intraFloorEdgesForFloor('floor-1').length, equals(6));
      expect(result.intraFloorEdgesForFloor('floor-2').length, equals(6));
      expect(result.validation.componentCount, equals(1));

      // Verify SpatialGraph preserves all nodes and floor IDs
      expect(result.graph.getNode('entrance')?.floorId, equals('floor-1'));
      expect(result.graph.getNode('lab-201')?.floorId, equals('floor-2'));

      // Verify connector metadata preserved on inter-floor edges
      final liftEdge = result.graph.getEdge('edge-lift1-lift2');
      expect(liftEdge, isNotNull);
      expect(liftEdge!.metadata['connectorType'], equals('elevator'));
      final stairsEdge = result.graph.getEdge('edge-stairs1-stairs2');
      expect(stairsEdge, isNotNull);
      expect(stairsEdge!.metadata['connectorType'], equals('stairs'));
    });

    test('3. Cross-floor route through stairs when elevator is blocked or omitted', () async {
      final f1Nodes = [
        const NodeModel(
          id: 'f1-lobby',
          name: 'Lobby',
          category: 'entrance',
          floorId: 'f1',
          x: 0,
          y: 0,
          accessible: true,
        ),
        const NodeModel(
          id: 'f1-stairs',
          name: 'Stairs F1',
          category: 'stairs',
          floorId: 'f1',
          x: 10,
          y: 0,
          accessible: false,
        ),
      ];
      final f1Edges = [
        const EdgeModel(
          id: 'e-f1-ls',
          startNodeId: 'f1-lobby',
          endNodeId: 'f1-stairs',
          distance: 10,
          bearing: 90,
          accessible: true,
          blocked: false,
        ),
        const EdgeModel(
          id: 'e-f1-sl',
          startNodeId: 'f1-stairs',
          endNodeId: 'f1-lobby',
          distance: 10,
          bearing: 270,
          accessible: true,
          blocked: false,
        ),
      ];

      final f2Nodes = [
        const NodeModel(
          id: 'f2-stairs',
          name: 'Stairs F2',
          category: 'stairs',
          floorId: 'f2',
          x: 10,
          y: 0,
          accessible: false,
        ),
        const NodeModel(
          id: 'f2-room',
          name: 'Room 201',
          category: 'room',
          floorId: 'f2',
          x: 25,
          y: 0,
          accessible: true,
        ),
      ];
      final f2Edges = [
        const EdgeModel(
          id: 'e-f2-sr',
          startNodeId: 'f2-stairs',
          endNodeId: 'f2-room',
          distance: 15,
          bearing: 90,
          accessible: true,
          blocked: false,
        ),
        const EdgeModel(
          id: 'e-f2-rs',
          startNodeId: 'f2-room',
          endNodeId: 'f2-stairs',
          distance: 15,
          bearing: 270,
          accessible: true,
          blocked: false,
        ),
      ];

      final assembled = assembler.assembleFromFloors(
        building: testBuilding,
        floorGraphs: [
          FloorGraphInput(floor: floor1, nodes: f1Nodes, edges: f1Edges),
          FloorGraphInput(floor: floor2, nodes: f2Nodes, edges: f2Edges),
        ],
        connectors: const [
          InterFloorConnector(
            id: 'conn-stairs-1-2',
            fromNodeId: 'f1-stairs',
            toNodeId: 'f2-stairs',
            distance: 8.0,
            viaType: 'stairs',
            bidirectional: true,
            metadata: {'flights': 2},
          ),
        ],
      );

      expect(assembled.interFloorEdges.length, equals(2));
      expect(assembled.interFloorEdges.first.metadata['flights'], equals(2));
      expect(
        assembled.interFloorEdges.first.metadata['connectorType'],
        equals('stairs'),
      );

      for (final alg in [
        NavigationAlgorithm.dijkstra,
        NavigationAlgorithm.aStar,
      ]) {
        final response = await pathfindingService.computeRoute(
          assembled.graph,
          const NavigationRequestModel(
            buildingId: 'bld-test-01',
            startNodeId: 'f1-lobby',
            destinationNodeId: 'f2-room',
          ),
          algorithm: alg,
        );

        expect(response.success, isTrue);
        expect(
          response.pathNodeIds,
          equals(['f1-lobby', 'f1-stairs', 'f2-stairs', 'f2-room']),
        );
        expect(response.totalDistance, equals(33.0));
        expect(response.floorTransitions.length, equals(1));
        expect(response.floorTransitions.first.fromFloorId, equals('f1'));
        expect(response.floorTransitions.first.toFloorId, equals('f2'));
        expect(response.floorTransitions.first.viaType, equals('stairs'));
        expect(response.floorTransitions.first.nodeId, equals('f2-stairs'));
      }
    });

    test('4. Cross-floor route through elevator & directed connector semantics', () async {
      final f1Nodes = [
        const NodeModel(
          id: 'f1-hall',
          name: 'Hall F1',
          category: 'corridor',
          floorId: 'f1',
          x: 0,
          y: 0,
          accessible: true,
        ),
        const NodeModel(
          id: 'f1-elev',
          name: 'Elevator F1',
          category: 'elevator',
          floorId: 'f1',
          x: 5,
          y: 0,
          accessible: true,
        ),
      ];
      final f2Nodes = [
        const NodeModel(
          id: 'f2-elev',
          name: 'Elevator F2',
          category: 'elevator',
          floorId: 'f2',
          x: 5,
          y: 0,
          accessible: true,
        ),
        const NodeModel(
          id: 'f2-lab',
          name: 'Lab F2',
          category: 'laboratory',
          floorId: 'f2',
          x: 20,
          y: 0,
          accessible: true,
        ),
      ];

      final assembled = assembler.assembleFromFloors(
        building: testBuilding,
        floorGraphs: [
          FloorGraphInput(
            floor: floor1,
            nodes: f1Nodes,
            edges: const [
              EdgeModel(
                id: 'e-f1-he',
                startNodeId: 'f1-hall',
                endNodeId: 'f1-elev',
                distance: 5,
                bearing: 90,
                accessible: true,
                blocked: false,
              ),
            ],
          ),
          FloorGraphInput(
            floor: floor2,
            nodes: f2Nodes,
            edges: const [
              EdgeModel(
                id: 'e-f2-el',
                startNodeId: 'f2-elev',
                endNodeId: 'f2-lab',
                distance: 15,
                bearing: 90,
                accessible: true,
                blocked: false,
              ),
              EdgeModel(
                id: 'e-f2-le',
                startNodeId: 'f2-lab',
                endNodeId: 'f2-elev',
                distance: 15,
                bearing: 270,
                accessible: true,
                blocked: false,
              ),
            ],
          ),
        ],
        // Directed up-only lift connector
        connectors: const [
          InterFloorConnector(
            id: 'conn-elev-up-only',
            fromNodeId: 'f1-elev',
            toNodeId: 'f2-elev',
            distance: 4.0,
            viaType: 'lift',
            bidirectional: false,
            metadata: {'shaftId': 'shaft-A'},
          ),
        ],
      );

      expect(assembled.interFloorEdges.length, equals(1));
      expect(
        assembled.interFloorEdges.first.metadata['connectorType'],
        equals('elevator'),
      );
      expect(
        assembled.interFloorEdges.first.metadata['shaftId'],
        equals('shaft-A'),
      );

      // Forward F1 -> F2 succeeds via elevator
      final forward = await pathfindingService.computeRoute(
        assembled.graph,
        const NavigationRequestModel(
          buildingId: 'bld-test-01',
          startNodeId: 'f1-hall',
          destinationNodeId: 'f2-lab',
        ),
        algorithm: NavigationAlgorithm.aStar,
      );
      expect(forward.success, isTrue);
      expect(forward.floorTransitions.length, equals(1));
      expect(forward.floorTransitions.first.viaType, equals('elevator'));
      expect(forward.totalDistance, equals(24.0));

      // Reverse F2 -> F1 is blocked by directed semantics (up-only)
      final reverse = await pathfindingService.computeRoute(
        assembled.graph,
        const NavigationRequestModel(
          buildingId: 'bld-test-01',
          startNodeId: 'f2-lab',
          destinationNodeId: 'f1-hall',
        ),
      );
      expect(reverse.success, isFalse);
      expect(reverse.routeStatus, equals(RouteStatus.noRoute));
    });

    test('5. Invalid connector references and unknown connector types are rejected', () {
      const f1Node = NodeModel(
        id: 'n1',
        name: 'F1 Node',
        category: 'corridor',
        floorId: 'f1',
        x: 0,
        y: 0,
        accessible: true,
      );
      const f1NodeB = NodeModel(
        id: 'n1b',
        name: 'F1 Node B',
        category: 'corridor',
        floorId: 'f1',
        x: 10,
        y: 0,
        accessible: true,
      );
      const f2Node = NodeModel(
        id: 'n2',
        name: 'F2 Node',
        category: 'corridor',
        floorId: 'f2',
        x: 0,
        y: 0,
        accessible: true,
      );

      // 5a. Nonexistent target node in InterFloorConnector
      expect(
        () => assembler.assembleFromFloors(
          building: testBuilding,
          floorGraphs: const [
            FloorGraphInput(floor: floor1, nodes: [f1Node]),
            FloorGraphInput(floor: floor2, nodes: [f2Node]),
          ],
          connectors: const [
            InterFloorConnector(
              id: 'conn-bad-target',
              fromNodeId: 'n1',
              toNodeId: 'nonexistent-node',
              distance: 4.0,
              viaType: 'elevator',
            ),
          ],
        ),
        throwsA(
          isA<GraphException>().having(
            (e) => e.code,
            'code',
            'INVALID_CONNECTOR_REFERENCE',
          ),
        ),
      );

      // 5b. Connector connecting two nodes on the same floor
      expect(
        () => assembler.assembleFromFloors(
          building: testBuilding,
          floorGraphs: const [
            FloorGraphInput(floor: floor1, nodes: [f1Node, f1NodeB]),
            FloorGraphInput(floor: floor2, nodes: [f2Node]),
          ],
          connectors: const [
            InterFloorConnector(
              id: 'conn-same-floor',
              fromNodeId: 'n1',
              toNodeId: 'n1b',
              distance: 10.0,
              viaType: 'elevator',
            ),
          ],
        ),
        throwsA(
          isA<GraphException>().having(
            (e) => e.code,
            'code',
            'INVALID_CONNECTOR_REFERENCE',
          ),
        ),
      );

      // 5c. Unknown connector type
      expect(
        () => assembler.assembleFromFloors(
          building: testBuilding,
          floorGraphs: const [
            FloorGraphInput(floor: floor1, nodes: [f1Node]),
            FloorGraphInput(floor: floor2, nodes: [f2Node]),
          ],
          connectors: const [
            InterFloorConnector(
              id: 'conn-portal',
              fromNodeId: 'n1',
              toNodeId: 'n2',
              distance: 4.0,
              viaType: 'teleporter',
            ),
          ],
        ),
        throwsA(
          isA<GraphException>().having(
            (e) => e.code,
            'code',
            'UNKNOWN_FLOOR_TRANSITION_TYPE',
          ),
        ),
      );

      // 5d. Raw cross-floor EdgeModel missing connector metadata fails strict validation
      expect(
        () => assembler.assembleFromFloors(
          building: testBuilding,
          floorGraphs: const [
            FloorGraphInput(floor: floor1, nodes: [f1Node]),
            FloorGraphInput(floor: floor2, nodes: [f2Node]),
          ],
          interFloorEdges: const [
            EdgeModel(
              id: 'e-raw-missing-meta',
              startNodeId: 'n1',
              endNodeId: 'n2',
              distance: 4.0,
              bearing: 0.0,
              accessible: true,
              blocked: false,
            ),
          ],
          strictConnectorValidation: true,
        ),
        throwsA(
          isA<GraphException>().having(
            (e) => e.code,
            'code',
            'GRAPH_VALIDATION_FAILED',
          ),
        ),
      );

      // 5e. Raw EdgeModel referencing nonexistent node throws MISSING_END_NODE
      expect(
        () => assembler.assembleFromFloors(
          building: testBuilding,
          floorGraphs: const [
            FloorGraphInput(floor: floor1, nodes: [f1Node]),
          ],
          interFloorEdges: const [
            EdgeModel(
              id: 'e-dangling',
              startNodeId: 'n1',
              endNodeId: 'missing-n2',
              distance: 4.0,
              bearing: 0.0,
              accessible: true,
              blocked: false,
              metadata: {'connectorType': 'elevator'},
            ),
          ],
        ),
        throwsA(
          isA<GraphException>().having(
            (e) => e.code,
            'code',
            'MISSING_END_NODE',
          ),
        ),
      );
    });

    test('6. Duplicate node IDs across floors are rejected', () {
      const f1Dup = NodeModel(
        id: 'shared-id',
        name: 'F1 Node',
        category: 'room',
        floorId: 'f1',
        x: 0,
        y: 0,
        accessible: true,
      );
      const f2Dup = NodeModel(
        id: 'shared-id',
        name: 'F2 Node',
        category: 'room',
        floorId: 'f2',
        x: 0,
        y: 0,
        accessible: true,
      );

      expect(
        () => assembler.assembleFromFloors(
          building: testBuilding,
          floorGraphs: const [
            FloorGraphInput(floor: floor1, nodes: [f1Dup]),
            FloorGraphInput(floor: floor2, nodes: [f2Dup]),
          ],
        ),
        throwsA(
          isA<GraphException>().having(
            (e) => e.code,
            'code',
            'DUPLICATE_NODE_ID',
          ),
        ),
      );
    });

    test('7. Missing or unknown floor IDs are rejected', () {
      const emptyFloorNode = NodeModel(
        id: 'n-empty-floor',
        name: 'Orphan',
        category: 'room',
        floorId: '',
        x: 0,
        y: 0,
        accessible: true,
      );
      const unknownFloorNode = NodeModel(
        id: 'n-unknown-floor',
        name: 'Ghost Floor Room',
        category: 'room',
        floorId: 'f99',
        x: 0,
        y: 0,
        accessible: true,
      );

      expect(
        () => assembler.assemble(
          const BuildingGraphInput(
            building: testBuilding,
            floors: [floor1],
            nodes: [emptyFloorNode],
          ),
        ),
        throwsA(
          isA<GraphException>().having(
            (e) => e.code,
            'code',
            'MISSING_FLOOR_ID',
          ),
        ),
      );

      expect(
        () => assembler.assemble(
          const BuildingGraphInput(
            building: testBuilding,
            floors: [floor1],
            nodes: [unknownFloorNode],
          ),
        ),
        throwsA(
          isA<GraphException>().having(
            (e) => e.code,
            'code',
            'MISSING_FLOOR_ID',
          ),
        ),
      );
    });

    test('8. Disconnected floors produce diagnostic warning and structured noRoute', () async {
      const f1A = NodeModel(
        id: 'f1-a',
        name: 'F1 A',
        category: 'room',
        floorId: 'f1',
        x: 0,
        y: 0,
        accessible: true,
      );
      const f1B = NodeModel(
        id: 'f1-b',
        name: 'F1 B',
        category: 'room',
        floorId: 'f1',
        x: 10,
        y: 0,
        accessible: true,
      );
      const f2A = NodeModel(
        id: 'f2-a',
        name: 'F2 A',
        category: 'room',
        floorId: 'f2',
        x: 0,
        y: 0,
        accessible: true,
      );

      final result = assembler.assembleFromFloors(
        building: testBuilding,
        floorGraphs: const [
          FloorGraphInput(
            floor: floor1,
            nodes: [f1A, f1B],
            edges: [
              EdgeModel(
                id: 'e-f1-ab',
                startNodeId: 'f1-a',
                endNodeId: 'f1-b',
                distance: 10,
                bearing: 90,
                accessible: true,
                blocked: false,
              ),
            ],
          ),
          FloorGraphInput(floor: floor2, nodes: [f2A]),
        ],
      );

      expect(result.isValid, isTrue);
      expect(result.validation.componentCount, equals(2));
      expect(
        result.validation.hasCode(DiagnosticCode.disconnectedComponents),
        isTrue,
      );
      expect(result.interFloorEdges, isEmpty);

      // Same-floor route still succeeds
      final sameFloor = await pathfindingService.computeRoute(
        result.graph,
        const NavigationRequestModel(
          buildingId: 'bld-test-01',
          startNodeId: 'f1-a',
          destinationNodeId: 'f1-b',
        ),
      );
      expect(sameFloor.success, isTrue);

      // Cross-floor route returns structured noRoute
      final crossFloor = await pathfindingService.computeRoute(
        result.graph,
        const NavigationRequestModel(
          buildingId: 'bld-test-01',
          startNodeId: 'f1-a',
          destinationNodeId: 'f2-a',
        ),
      );
      expect(crossFloor.success, isFalse);
      expect(crossFloor.routeStatus, equals(RouteStatus.noRoute));
    });

    test('9. Graph immutability: mutating source lists and metadata does not mutate assembled graph', () {
      final sourceMeta = <String, dynamic>{
        'connectorType': 'elevator',
        'tags': ['lift', 'express'],
      };
      final sourceNodeMeta = <String, dynamic>{'department': 'CS'};

      final f1Nodes = <NodeModel>[
        NodeModel(
          id: 'n1',
          name: 'N1',
          category: 'elevator',
          floorId: 'f1',
          x: 0,
          y: 0,
          accessible: true,
          metadata: sourceNodeMeta,
        ),
      ];
      final f2Nodes = <NodeModel>[
        const NodeModel(
          id: 'n2',
          name: 'N2',
          category: 'elevator',
          floorId: 'f2',
          x: 0,
          y: 0,
          accessible: true,
        ),
      ];
      final floors = <FloorModel>[floor1, floor2];
      final connectors = <InterFloorConnector>[
        InterFloorConnector(
          id: 'c1',
          fromNodeId: 'n1',
          toNodeId: 'n2',
          distance: 4.0,
          viaType: 'elevator',
          metadata: sourceMeta,
        ),
      ];

      final result = assembler.assembleFromFloors(
        building: testBuilding,
        floorGraphs: [
          FloorGraphInput(floor: floors[0], nodes: f1Nodes),
          FloorGraphInput(floor: floors[1], nodes: f2Nodes),
        ],
        connectors: connectors,
      );

      // Mutate original caller inputs after assembly
      f1Nodes.clear();
      floors.clear();
      connectors.clear();
      sourceMeta['connectorType'] = 'stairs';
      (sourceMeta['tags'] as List).add('mutated');
      sourceNodeMeta['department'] = 'MUTATED';

      // Assembled graph remains completely intact
      expect(result.floorCount, equals(2));
      expect(result.allNodes.length, equals(2));
      expect(result.graph.nodeCount, equals(2));
      expect(result.graph.edgeCount, equals(2));
      expect(result.graph.getNode('n1')?.metadata['department'], equals('CS'));
      expect(
        result.graph.getEdge('c1')?.metadata['connectorType'],
        equals('elevator'),
      );
      expect(result.graph.getEdge('c1')?.metadata['tags'], equals(['lift', 'express']));

      // Result collections are unmodifiable
      expect(
        () => result.allNodes.add(f2Nodes.first),
        throwsUnsupportedError,
      );
      expect(
        () => result.graph.getNode('n1')!.metadata['department'] = 'HACK',
        throwsUnsupportedError,
      );
    });

    test('10. Existing accessibility constraints enforced on assembled multi-floor graph', () async {
      final raw = loadFixtureRaw('vit_two_floors.json');
      final dataset = JsonUtils.parseDatasetString(raw);
      final assembled = assembler.assembleFromDataset(dataset);

      // Accessible + avoidStairs chooses elevator across floors
      final accessibleRoute = await pathfindingService.computeRoute(
        assembled.graph,
        const NavigationRequestModel(
          buildingId: 'vit-ce',
          startNodeId: 'entrance',
          destinationNodeId: 'lab-201',
          preferences: NavigationPreferencesModel(
            accessible: true,
            avoidStairs: true,
            avoidBlockedEdges: true,
          ),
        ),
      );
      expect(accessibleRoute.success, isTrue);
      expect(accessibleRoute.pathNodeIds, contains('lift-f1'));
      expect(accessibleRoute.pathNodeIds, contains('lift-f2'));
      expect(accessibleRoute.pathNodeIds, isNot(contains('stairs-f1')));
      expect(accessibleRoute.floorTransitions.single.viaType, equals('elevator'));

      // If elevator edge is blocked and accessible == true, stairs are also excluded -> noRoute
      final rawMap = jsonDecode(raw) as Map<String, dynamic>;
      final edgesList = (rawMap['edges'] as List).map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        if (m['id'] == 'edge-lift1-lift2') {
          m['blocked'] = true;
        }
        return EdgeModel.fromJson(m);
      }).toList();

      final blockedDataset = IndoorDataset(
        building: dataset.building,
        floor: dataset.floor,
        floors: dataset.floors,
        nodes: dataset.nodes,
        edges: edgesList,
        semanticMetadata: dataset.semanticMetadata,
      );
      final blockedAssembled = assembler.assembleFromDataset(blockedDataset);

      final blockedRoute = await pathfindingService.computeRoute(
        blockedAssembled.graph,
        const NavigationRequestModel(
          buildingId: 'vit-ce',
          startNodeId: 'entrance',
          destinationNodeId: 'lab-201',
          preferences: NavigationPreferencesModel(
            accessible: true,
            avoidBlockedEdges: true,
          ),
        ),
      );
      expect(blockedRoute.success, isFalse);
      expect(blockedRoute.routeStatus, equals(RouteStatus.noRoute));
    });

    test('11. SpatialController & MappingController assemble building-wide multi-floor graphs', () async {
      // 11a. SpatialController fallback initializes 3-floor bld-vit-cc-01 building graph
      final spatial = SpatialController(autoInitialize: false);
      await spatial.initialize();

      final sState = spatial.currentState;
      expect(sState.hasBuildingGraph, isTrue);
      expect(sState.isMultiFloor, isTrue);
      expect(sState.availableFloors.length, equals(3));
      expect(sState.buildingNodes.length, equals(21));
      expect(sState.interFloorEdges.length, equals(8));
      expect(sState.availableNodes.length, equals(7)); // Floor 1 only in view

      // Route from Floor 1 to Floor 3 using SpatialState.buildSpatialGraph()
      final f1ToF3 = await pathfindingService.computeRoute(
        sState.buildSpatialGraph(),
        const NavigationRequestModel(
          buildingId: 'bld-vit-cc-01',
          startNodeId: 'node-entrance-01',
          destinationNodeId: 'node-f3-seminar',
          preferences: NavigationPreferencesModel(
            accessible: true,
            avoidStairs: true,
          ),
        ),
      );
      expect(f1ToF3.success, isTrue);
      expect(f1ToF3.floorTransitions.length, equals(2));
      expect(
        f1ToF3.floorTransitions.every((t) => t.viaType == 'elevator'),
        isTrue,
      );

      // Switching active floor updates availableNodes while preserving buildingGraph
      spatial.selectFloor(sState.availableFloors[1]);
      expect(spatial.currentState.selectedFloor?.id, equals('flr-vit-ab1-02'));
      expect(spatial.currentState.availableNodes.length, equals(7));
      expect(spatial.currentState.buildingNodes.length, equals(21));
      expect(spatial.currentState.buildingGraph?.nodeCount, equals(21));

      // 11b. Loading vit_two_floors.json into SpatialController & MappingController
      final dataset = JsonUtils.parseDatasetString(
        loadFixtureRaw('vit_two_floors.json'),
      );
      spatial.loadFromDataset(
        dataset,
        dataSource: 'test_fixture:vit_two_floors.json',
      );
      expect(spatial.currentState.dataSource, equals('test_fixture:vit_two_floors.json'));
      expect(spatial.currentState.availableFloors.length, equals(2));
      expect(spatial.currentState.buildingNodes.length, equals(8));
      expect(spatial.currentState.buildingEdges.length, equals(16));
      expect(spatial.currentState.interFloorEdges.length, equals(4));

      final mapping = MappingController();
      mapping.loadDataset(
        dataset,
        dataSource: 'test_fixture:vit_two_floors.json',
      );
      expect(mapping.state.isMultiFloor, isTrue);
      expect(mapping.state.hasBuildingGraph, isTrue);
      expect(mapping.state.floors.length, equals(2));
      expect(mapping.state.nodes.length, equals(8));
      expect(mapping.state.edges.length, equals(16));

      final crossFloorRoute = await pathfindingService.computeRoute(
        mapping.state.buildSpatialGraph(),
        const NavigationRequestModel(
          buildingId: 'vit-ce',
          startNodeId: 'entrance',
          destinationNodeId: 'lab-201',
        ),
      );
      expect(crossFloorRoute.success, isTrue);
      expect(crossFloorRoute.floorTransitions.single.fromFloorId, equals('floor-1'));
      expect(crossFloorRoute.floorTransitions.single.toFloorId, equals('floor-2'));
    });
  });
}
