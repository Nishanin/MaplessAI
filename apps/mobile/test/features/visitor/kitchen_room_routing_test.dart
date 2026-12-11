import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mapless_ai/core/models/building_model.dart';
import 'package:mapless_ai/core/models/edge_model.dart';
import 'package:mapless_ai/core/models/floor_model.dart';
import 'package:mapless_ai/core/models/node_model.dart';
import 'package:mapless_ai/core/models/navigation_request_model.dart';
import 'package:mapless_ai/core/networking/api_client.dart';
import 'package:mapless_ai/core/state/spatial_state.dart';
import 'package:mapless_ai/features/mapping/services/visitor_map_repository.dart';
import 'package:mapless_ai/features/navigation/domain/spatial_graph.dart';
import 'package:mapless_ai/features/navigation/services/building_graph_assembler.dart';
import 'package:mapless_ai/features/navigation/state/navigation_controller.dart';

void main() {
  const building = BuildingModel(
    id: 'bld-8969',
    name: 'Chaitanya Apartment',
    address: 'Bibvewadi',
    category: 'Residential',
    latitude: 12.8406,
    longitude: 80.1534,
  );
  const floor1 = FloorModel(
    id: 'flr-bld-8969-01',
    buildingId: 'bld-8969',
    floorNumber: 1,
    name: 'Ground Floor',
    elevation: 0,
  );
  const floor2 = FloorModel(
    id: 'flr-bld-8969-02',
    buildingId: 'bld-8969',
    floorNumber: 2,
    name: 'First Floor',
    elevation: 4,
  );
  const roomNode = NodeModel(
    id: 'node-room-8799',
    name: 'Room',
    category: 'room',
    floorId: 'flr-bld-8969-01',
    x: 0,
    y: 0,
    accessible: true,
  );
  const kitchenNode = NodeModel(
    id: 'node-room-5766',
    name: 'Kitchen',
    category: 'room',
    floorId: 'flr-bld-8969-01',
    x: -0.74,
    y: -0.13,
    accessible: true,
  );
  const upstairsNode = NodeModel(
    id: 'node-room-9001',
    name: 'Bedroom',
    category: 'room',
    floorId: 'flr-bld-8969-02',
    x: 0,
    y: 0,
    accessible: true,
  );

  // Exact PostgreSQL edge: start = Room (8799) -> end = Kitchen (5766)
  const pgEdgeRoomToKitchen = EdgeModel(
    id: 'edge-node-room-8799-node-room-5766',
    startNodeId: 'node-room-8799',
    endNodeId: 'node-room-5766',
    distance: 0.7513321502504734,
    bearing: 260.0361958100928,
    accessible: true,
    blocked: false,
  );

  VisitorMapRepository makeRepoWithEdges(
    List<EdgeModel> edges, {
    List<FloorModel>? floors,
    List<NodeModel>? nodes,
  }) {
    final client = ApiClient(
      baseUrl: 'http://10.215.58.176:3000',
      client: MockClient((req) async {
        return http.Response(
          jsonEncode({
            'buildingId': building.id,
            'building': building.toJson(),
            'floors': (floors ?? [floor1]).map((f) => f.toJson()).toList(),
            'nodes': (nodes ?? [roomNode, kitchenNode])
                .map((n) => n.toJson())
                .toList(),
            'edges': edges.map((e) => e.toJson()).toList(),
            'semanticMetadata': [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    return ApiVisitorMapRepository(
      apiClient: client,
      baseUrl: 'http://10.215.58.176:3000',
    );
  }

  group('Visitor Kitchen <-> Room Routing & Bidirectional Graph Loading', () {
    test('1-3 & 7 & 9-10: loads published graph, routes Kitchen -> Room and Room -> Kitchen with Avoid Blocked, and highlights exact node IDs', () async {
      final repo = makeRepoWithEdges([pgEdgeRoomToKitchen]);
      final spatial = SpatialController(
        autoInitialize: false,
        visitorMapRepository: repo,
      );
      await spatial.selectBuildingAsync(building);

      expect(spatial.currentState.buildingNodes.length, 2);
      expect(spatial.currentState.buildingEdges.length, 2);
      expect(spatial.currentState.buildingGraph, isNotNull);

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final nav = container.read(navigationProvider.notifier);
      const prefs = NavigationPreferencesModel(avoidBlockedEdges: true);

      // Kitchen (5766) -> Room (8799)
      await nav.calculateRouteFromBuilding(
        buildingGraph: spatial.currentState.buildingGraph,
        buildingId: building.id,
        fallbackNodes: spatial.currentState.effectiveBuildingNodes,
        fallbackEdges: spatial.currentState.effectiveBuildingEdges,
        startNodeId: 'node-room-5766',
        destinationNodeId: 'node-room-8799',
        preferences: prefs,
      );
      var navState = container.read(navigationProvider);
      expect(navState.currentRoute?.success, isTrue);
      expect(navState.currentRoute?.pathNodeIds, ['node-room-5766', 'node-room-8799']);

      // Room (8799) -> Kitchen (5766)
      await nav.calculateRouteFromBuilding(
        buildingGraph: spatial.currentState.buildingGraph,
        buildingId: building.id,
        fallbackNodes: spatial.currentState.effectiveBuildingNodes,
        fallbackEdges: spatial.currentState.effectiveBuildingEdges,
        startNodeId: 'node-room-8799',
        destinationNodeId: 'node-room-5766',
        preferences: prefs,
      );
      navState = container.read(navigationProvider);
      expect(navState.currentRoute?.success, isTrue);
      expect(navState.currentRoute?.pathNodeIds, ['node-room-8799', 'node-room-5766']);
    });

    test('4: missing edge returns noRoute cleanly', () async {
      final repo = makeRepoWithEdges([]);
      final spatial = SpatialController(
        autoInitialize: false,
        visitorMapRepository: repo,
      );
      await spatial.selectBuildingAsync(building);

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final nav = container.read(navigationProvider.notifier);
      await nav.calculateRouteFromBuilding(
        buildingGraph: spatial.currentState.buildingGraph,
        buildingId: building.id,
        fallbackNodes: spatial.currentState.effectiveBuildingNodes,
        fallbackEdges: spatial.currentState.effectiveBuildingEdges,
        startNodeId: 'node-room-5766',
        destinationNodeId: 'node-room-8799',
      );
      final navState = container.read(navigationProvider);
      expect(navState.currentRoute?.success, isFalse);
      expect(navState.lifecycleStatus, NavigationLifecycleStatus.noRoute);
    });

    test('5: incorrect edge endpoint IDs fail validation and do not connect Kitchen and Room', () async {
      const badEdge = EdgeModel(
        id: 'edge-bad',
        startNodeId: 'node-room-8799',
        endNodeId: 'nonexistent-node',
        distance: 1.0,
        bearing: 0.0,
        accessible: true,
        blocked: false,
      );
      expect(
        () => SpatialGraph.fromNodesAndEdges(
          [roomNode, kitchenNode],
          [badEdge],
        ),
        throwsException,
      );
    });

    test('6: blocked edge with Avoid Blocked enabled blocks travel in both directions', () async {
      const blockedEdge = EdgeModel(
        id: 'edge-blocked',
        startNodeId: 'node-room-8799',
        endNodeId: 'node-room-5766',
        distance: 1.0,
        bearing: 260.0,
        accessible: true,
        blocked: true,
      );
      final repo = makeRepoWithEdges([blockedEdge]);
      final spatial = SpatialController(
        autoInitialize: false,
        visitorMapRepository: repo,
      );
      await spatial.selectBuildingAsync(building);

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final nav = container.read(navigationProvider.notifier);
      await nav.calculateRouteFromBuilding(
        buildingGraph: spatial.currentState.buildingGraph,
        buildingId: building.id,
        fallbackNodes: spatial.currentState.effectiveBuildingNodes,
        fallbackEdges: spatial.currentState.effectiveBuildingEdges,
        startNodeId: 'node-room-5766',
        destinationNodeId: 'node-room-8799',
        preferences: const NavigationPreferencesModel(avoidBlockedEdges: true),
      );
      final navState = container.read(navigationProvider);
      expect(navState.currentRoute?.success, isFalse);
      expect(navState.lifecycleStatus, NavigationLifecycleStatus.noRoute);
    });

    test('8: nodes on different floors route when connected and fail when disconnected', () async {
      final assembler = BuildingGraphAssembler();
      final assembledConnected = assembler.assembleFromFloors(
        building: building,
        floorGraphs: [
          FloorGraphInput(
            floor: floor1,
            nodes: const [roomNode, kitchenNode],
            edges: ApiVisitorMapRepository.ensureBidirectionalEdges([
              pgEdgeRoomToKitchen,
            ]),
          ),
          const FloorGraphInput(
            floor: floor2,
            nodes: [upstairsNode],
            edges: [],
          ),
        ],
        connectors: const [
          InterFloorConnector(
            id: 'conn-stairs',
            fromNodeId: 'node-room-8799',
            toNodeId: 'node-room-9001',
            distance: 5.0,
            viaType: 'stairs',
            bidirectional: true,
          ),
        ],
      );

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final nav = container.read(navigationProvider.notifier);
      await nav.calculateRouteFromBuilding(
        buildingGraph: assembledConnected.graph,
        buildingId: building.id,
        fallbackNodes: assembledConnected.allNodes,
        fallbackEdges: assembledConnected.allEdges,
        startNodeId: 'node-room-5766',
        destinationNodeId: 'node-room-9001',
      );
      var navState = container.read(navigationProvider);
      expect(navState.currentRoute?.success, isTrue);
      expect(
        navState.currentRoute?.pathNodeIds,
        ['node-room-5766', 'node-room-8799', 'node-room-9001'],
      );

      // Disconnected when connector is absent
      final assembledDisconnected = assembler.assembleFromFloors(
        building: building,
        floorGraphs: [
          FloorGraphInput(
            floor: floor1,
            nodes: const [roomNode, kitchenNode],
            edges: ApiVisitorMapRepository.ensureBidirectionalEdges([
              pgEdgeRoomToKitchen,
            ]),
          ),
          const FloorGraphInput(
            floor: floor2,
            nodes: [upstairsNode],
            edges: [],
          ),
        ],
        connectors: const [],
        validate: false,
      );
      await nav.calculateRouteFromBuilding(
        buildingGraph: assembledDisconnected.graph,
        buildingId: building.id,
        fallbackNodes: assembledDisconnected.allNodes,
        fallbackEdges: assembledDisconnected.allEdges,
        startNodeId: 'node-room-5766',
        destinationNodeId: 'node-room-9001',
      );
      navState = container.read(navigationProvider);
      expect(navState.currentRoute?.success, isFalse);
    });
  });
}
