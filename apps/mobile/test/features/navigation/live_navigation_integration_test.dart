import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapless_ai/core/models/building_model.dart';
import 'package:mapless_ai/core/models/edge_model.dart';
import 'package:mapless_ai/core/models/floor_model.dart';
import 'package:mapless_ai/core/models/navigation_response_model.dart';
import 'package:mapless_ai/core/models/node_model.dart';
import 'package:mapless_ai/core/state/spatial_state.dart';
import 'package:mapless_ai/core/utils/json_utils.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/navigation_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/widgets/indoor_canvas.dart';
import 'package:mapless_ai/features/mapping/state/mapping_controller.dart';
import 'package:mapless_ai/features/navigation/state/navigation_controller.dart';

void main() {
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

  IndoorDataset loadVitTwoFloorsDataset() =>
      JsonUtils.parseDatasetString(loadFixtureRaw('vit_two_floors.json'));

  Widget buildHarness({
    required SpatialController spatialController,
    MappingController? mappingController,
    void Function(ProviderContainer)? onContainerReady,
  }) {
    return ProviderScope(
      overrides: [
        spatialStateProvider.overrideWith((ref) => spatialController),
        if (mappingController != null)
          mappingProvider.overrideWith((ref) => mappingController),
      ],
      child: MaterialApp(
        home: Consumer(
          builder: (context, ref, _) {
            onContainerReady?.call(ProviderScope.containerOf(context));
            return const NavigationScreen();
          },
        ),
      ),
    );
  }

  group('Phase 2.2: Live Navigation Building-Graph Integration', () {
    testWidgets(
      '1. Same-floor route uses SpatialState.buildingGraph and renders single floor on canvas',
      (tester) async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          loadVitTwoFloorsDataset(),
          dataSource: 'test_fixture:vit_two_floors.json',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          buildHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        // Canvas must show ONLY Floor 1 nodes (4 nodes), never Floor 2 nodes overlapped
        final canvas = tester.widget<IndoorCanvas>(find.byType(IndoorCanvas));
        expect(canvas.nodes.length, equals(4));
        expect(canvas.nodes.every((n) => n.floorId == 'floor-1'), isTrue);

        // Select Main Entrance -> Main Corridor Floor 1
        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Main Entrance (First Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Main Corridor Floor 1 (First Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        final navState = container.read(navigationProvider);
        expect(navState.currentRoute, isNotNull);
        expect(navState.currentRoute!.success, isTrue);
        expect(navState.currentRoute!.totalDistance, equals(20.0));
        expect(navState.currentRoute!.floorTransitions, isEmpty);
        expect(navState.routeBuildingId, equals('vit-ce'));

        expect(find.textContaining('Distance: 20 m'), findsOneWidget);
        expect(find.text('Floor: First Floor (Same floor)'), findsOneWidget);
      },
    );

    testWidgets(
      '2. Cross-floor stairs route works end-to-end and displays stairs transition metadata',
      (tester) async {
        const building = BuildingModel(
          id: 'bld-stairs-only',
          name: 'Stairs Block',
          address: 'Campus',
          category: 'academic',
          latitude: 18.0,
          longitude: 73.0,
        );
        const f1 = FloorModel(
          id: 'f1',
          buildingId: 'bld-stairs-only',
          floorNumber: 1,
          name: 'Ground Floor',
          elevation: 0.0,
        );
        const f2 = FloorModel(
          id: 'f2',
          buildingId: 'bld-stairs-only',
          floorNumber: 2,
          name: 'Upper Floor',
          elevation: 4.0,
        );
        final dataset = IndoorDataset(
          building: building,
          floor: f1,
          floors: const [f1, f2],
          nodes: const [
            NodeModel(
              id: 'lobby',
              name: 'Lobby',
              category: 'entrance',
              floorId: 'f1',
              x: 0,
              y: 0,
              accessible: true,
            ),
            NodeModel(
              id: 's1',
              name: 'Stairs 1',
              category: 'stairs',
              floorId: 'f1',
              x: 10,
              y: 0,
              accessible: false,
            ),
            NodeModel(
              id: 's2',
              name: 'Stairs 2',
              category: 'stairs',
              floorId: 'f2',
              x: 10,
              y: 0,
              accessible: false,
            ),
            NodeModel(
              id: 'room2',
              name: 'Room 202',
              category: 'room',
              floorId: 'f2',
              x: 25,
              y: 0,
              accessible: true,
            ),
          ],
          edges: const [
            EdgeModel(
              id: 'e1',
              startNodeId: 'lobby',
              endNodeId: 's1',
              distance: 10,
              bearing: 90,
              accessible: true,
              blocked: false,
            ),
            EdgeModel(
              id: 'e-stairs',
              startNodeId: 's1',
              endNodeId: 's2',
              distance: 8,
              bearing: 0,
              accessible: false,
              blocked: false,
              metadata: {'connectorType': 'stairs'},
            ),
            EdgeModel(
              id: 'e2',
              startNodeId: 's2',
              endNodeId: 'room2',
              distance: 15,
              bearing: 90,
              accessible: true,
              blocked: false,
            ),
          ],
          semanticMetadata: const [],
        );

        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(dataset, dataSource: 'test_stairs');

        late ProviderContainer container;
        await tester.pumpWidget(
          buildHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        // Select Lobby -> Room 202
        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lobby (Ground Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Room 202 (Upper Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        final route = container.read(navigationProvider).currentRoute!;
        expect(route.success, isTrue);
        expect(route.totalDistance, equals(33.0));
        expect(route.floorTransitions.length, equals(1));
        expect(route.floorTransitions.single.viaType, equals('stairs'));
        expect(route.floorTransitions.single.fromFloorId, equals('f1'));
        expect(route.floorTransitions.single.toFloorId, equals('f2'));

        expect(
          find.text('From: Ground Floor → To: Upper Floor'),
          findsOneWidget,
        );
        expect(
          find.text('Ground Floor → Upper Floor via Stairs'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '3. Cross-floor elevator route & floor switching preserve route without overlapping floors',
      (tester) async {
        // Leave MappingController empty to prove SpatialState.buildingGraph is used!
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          loadVitTwoFloorsDataset(),
          dataSource: 'test_fixture:vit_two_floors.json',
        );
        final emptyMappingController = MappingController();

        late ProviderContainer container;
        await tester.pumpWidget(
          buildHarness(
            spatialController: spatialController,
            mappingController: emptyMappingController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        // Select Main Entrance (First Floor) -> Lab 201 (Second Floor)
        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Main Entrance (First Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lab 201 (Second Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        final route = container.read(navigationProvider).currentRoute!;
        expect(route.success, isTrue);
        expect(route.totalDistance, equals(69.0));
        expect(route.floorTransitions.length, equals(1));
        expect(route.floorTransitions.single.viaType, equals('elevator'));
        expect(route.floorTransitions.single.fromFloorId, equals('floor-1'));
        expect(route.floorTransitions.single.toFloorId, equals('floor-2'));
        expect(route.floorTransitions.single.nodeId, equals('lift-f2'));

        expect(
          find.text('From: First Floor → To: Second Floor'),
          findsOneWidget,
        );
        expect(
          find.text('First Floor → Second Floor via Elevator'),
          findsOneWidget,
        );

        // Initially viewing Floor 1: IndoorCanvas contains ONLY Floor 1 nodes
        var canvas = tester.widget<IndoorCanvas>(find.byType(IndoorCanvas));
        expect(canvas.nodes.length, equals(4));
        expect(canvas.nodes.every((n) => n.floorId == 'floor-1'), isTrue);
        expect(canvas.highlightedPathNodeIds, equals(route.pathNodeIds));

        // Tap transition chip to switch to Second Floor
        await tester.tap(find.text('First Floor → Second Floor via Elevator'));
        await tester.pumpAndSettle();

        // Route & cross-floor selections remain preserved while canvas shows Floor 2 only
        final preservedRoute = container.read(navigationProvider).currentRoute!;
        expect(preservedRoute.totalDistance, equals(69.0));
        expect(preservedRoute.floorTransitions.length, equals(1));
        expect(
          container.read(spatialStateProvider).selectedCurrentLocation?.id,
          equals('entrance'),
        );
        expect(
          container.read(spatialStateProvider).selectedDestination?.id,
          equals('lab-201'),
        );

        canvas = tester.widget<IndoorCanvas>(find.byType(IndoorCanvas));
        expect(canvas.nodes.length, equals(4));
        expect(canvas.nodes.every((n) => n.floorId == 'floor-2'), isTrue);
        expect(canvas.highlightedPathNodeIds, equals(route.pathNodeIds));
      },
    );

    testWidgets(
      '4. Disconnected floors display No Route Available and never 0.0m / 0.0s',
      (tester) async {
        const building = BuildingModel(
          id: 'bld-disc',
          name: 'Disconnected Block',
          address: 'Campus',
          category: 'academic',
          latitude: 18.0,
          longitude: 73.0,
        );
        const f1 = FloorModel(
          id: 'f1',
          buildingId: 'bld-disc',
          floorNumber: 1,
          name: 'Floor 1',
        );
        const f2 = FloorModel(
          id: 'f2',
          buildingId: 'bld-disc',
          floorNumber: 2,
          name: 'Floor 2',
        );
        final dataset = IndoorDataset(
          building: building,
          floor: f1,
          floors: const [f1, f2],
          nodes: const [
            NodeModel(
              id: 'n1',
              name: 'Room 101',
              category: 'room',
              floorId: 'f1',
              x: 0,
              y: 0,
              accessible: true,
            ),
            NodeModel(
              id: 'n2',
              name: 'Room 201',
              category: 'room',
              floorId: 'f2',
              x: 0,
              y: 0,
              accessible: true,
            ),
          ],
          edges: const [],
          semanticMetadata: const [],
        );

        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(dataset, dataSource: 'test_disc');

        late ProviderContainer container;
        await tester.pumpWidget(
          buildHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        final route = container.read(navigationProvider).currentRoute!;
        expect(route.success, isFalse);
        expect(route.routeStatus, equals(RouteStatus.noRoute));

        expect(find.text('No Route Available'), findsOneWidget);
        expect(find.textContaining('No route found'), findsOneWidget);
        expect(find.textContaining('Distance:'), findsNothing);
        expect(find.textContaining('0.0m'), findsNothing);
      },
    );

    testWidgets(
      '5. Building switch while navigation is active clears stale route and updates floors',
      (tester) async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          loadVitTwoFloorsDataset(),
          dataSource: 'test_fixture:vit_two_floors.json',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          buildHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        // Compute route on vit-ce
        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();
        expect(container.read(navigationProvider).currentRoute?.success, isTrue);
        expect(
          container.read(navigationProvider).routeBuildingId,
          equals('vit-ce'),
        );

        // Switch building while NavigationScreen is mounted
        const newBuilding = BuildingModel(
          id: 'bld-vit-tt-02',
          name: 'Technology Tower (TT)',
          address: 'East Campus',
          category: 'academic',
          latitude: 12.84,
          longitude: 80.15,
        );
        spatialController.selectBuilding(newBuilding);
        await tester.pumpAndSettle();

        // Stale route cleared automatically
        final navState = container.read(navigationProvider);
        expect(navState.currentRoute, isNull);
        expect(navState.routeBuildingId, isNull);
        expect(find.textContaining('Distance:'), findsNothing);

        // Floor switcher now reflects new building's 5 floors without crash
        expect(find.text('G • Ground Floor (Lobby)'), findsOneWidget);
        expect(find.text('F5 • Level 5'), findsOneWidget);
      },
    );

    test(
      '6. NavigationController handles invalid endpoints, empty graph, and corrupt fallback graph cleanly',
      () async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          loadVitTwoFloorsDataset(),
          dataSource: 'test_fixture:vit_two_floors.json',
        );
        final navController = NavigationController();

        // 6a. Authoritative buildingGraph routes across floors with full transition metadata
        await navController.calculateRouteFromBuilding(
          buildingGraph: spatialController.currentState.buildingGraph,
          buildingId: 'vit-ce',
          startNodeId: 'entrance',
          destinationNodeId: 'lab-201',
        );
        expect(navController.state.currentRoute?.success, isTrue);
        expect(navController.state.currentRoute?.totalDistance, equals(69.0));
        expect(
          navController.state.currentRoute?.floorTransitions.single.viaType,
          equals('elevator'),
        );
        expect(navController.state.currentRoute?.edgeIds.length, equals(5));

        // 6b. Invalid start node returns startNodeNotFound
        await navController.calculateRouteFromBuilding(
          buildingGraph: spatialController.currentState.buildingGraph,
          buildingId: 'vit-ce',
          startNodeId: 'missing-start',
          destinationNodeId: 'lab-201',
        );
        expect(navController.state.currentRoute?.success, isFalse);
        expect(
          navController.state.currentRoute?.routeStatus,
          equals(RouteStatus.startNodeNotFound),
        );

        // 6c. Invalid destination node returns destinationNodeNotFound
        await navController.calculateRouteFromBuilding(
          buildingGraph: spatialController.currentState.buildingGraph,
          buildingId: 'vit-ce',
          startNodeId: 'entrance',
          destinationNodeId: 'missing-dest',
        );
        expect(navController.state.currentRoute?.success, isFalse);
        expect(
          navController.state.currentRoute?.routeStatus,
          equals(RouteStatus.destinationNodeNotFound),
        );

        // 6d. Missing graph sets errorMessage and clears stale route
        await navController.calculateRouteFromBuilding(
          buildingGraph: null,
          buildingId: 'vit-ce',
          startNodeId: 'entrance',
          destinationNodeId: 'lab-201',
        );
        expect(navController.state.currentRoute, isNull);
        expect(
          navController.state.errorMessage,
          contains('No valid building graph'),
        );

        // 6e. Corrupt fallback edge sets clean errorMessage without throwing
        await navController.calculateRouteFromBuilding(
          buildingGraph: null,
          buildingId: 'vit-ce',
          fallbackNodes: const [
            NodeModel(
              id: 'a',
              name: 'A',
              category: 'room',
              floorId: 'f1',
              x: 0,
              y: 0,
              accessible: true,
            ),
          ],
          fallbackEdges: const [
            EdgeModel(
              id: 'bad-edge',
              startNodeId: 'a',
              endNodeId: 'nonexistent',
              distance: 5,
              bearing: 0,
              accessible: true,
              blocked: false,
            ),
          ],
          startNodeId: 'a',
          destinationNodeId: 'a',
        );
        expect(navController.state.currentRoute, isNull);
        expect(
          navController.state.errorMessage,
          contains('Invalid building graph'),
        );
      },
    );

    testWidgets(
      '7. Responsive check: NavigationScreen with active multi-floor route renders without overflow at 360x800',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          loadVitTwoFloorsDataset(),
          dataSource: 'test_fixture:vit_two_floors.json',
        );

        await tester.pumpWidget(
          buildHarness(spatialController: spatialController),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Main Entrance (First Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lab 201 (Second Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.text('First Floor → Second Floor via Elevator'),
          findsOneWidget,
        );
      },
    );
  });
}
