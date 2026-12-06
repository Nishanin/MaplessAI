import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapless_ai/core/models/building_model.dart';
import 'package:mapless_ai/core/models/edge_model.dart';
import 'package:mapless_ai/core/models/floor_model.dart';
import 'package:mapless_ai/core/models/navigation_request_model.dart';
import 'package:mapless_ai/core/models/navigation_response_model.dart';
import 'package:mapless_ai/core/models/node_model.dart';
import 'package:mapless_ai/core/state/spatial_state.dart';
import 'package:mapless_ai/core/utils/json_utils.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/navigation_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/widgets/indoor_canvas.dart';
import 'package:mapless_ai/features/navigation/domain/spatial_graph.dart';
import 'package:mapless_ai/features/navigation/models/alternative_routes_result.dart';
import 'package:mapless_ai/features/navigation/services/pathfinding_service.dart';
import 'package:mapless_ai/features/navigation/state/navigation_controller.dart';

class _DelayedAlternativeService implements IPathfindingService {
  final Completer<AlternativeRoutesResult> completer =
      Completer<AlternativeRoutesResult>();

  @override
  Future<AlternativeRoutesResult> computeAlternativeRoutes(
    SpatialGraph graph,
    NavigationRequestModel request, {
    int maxRoutes = 3,
    NavigationAlgorithm algorithm = NavigationAlgorithm.dijkstra,
  }) =>
      completer.future;

  @override
  Future<NavigationResponseModel> computeEmergencyRoute(
    SpatialGraph graph,
    String startNodeId, {
    NavigationPreferencesModel preferences = const NavigationPreferencesModel(),
    NavigationAlgorithm algorithm = NavigationAlgorithm.dijkstra,
  }) =>
      throw UnimplementedError();

  @override
  Future<NavigationResponseModel> computeRoute(
    SpatialGraph graph,
    NavigationRequestModel request, {
    NavigationAlgorithm algorithm = NavigationAlgorithm.dijkstra,
  }) =>
      throw UnimplementedError();

  @override
  Future<AlternativeRoutesResult> findAlternativeRoutes(
    SpatialGraph graph,
    String startNodeId,
    String destinationNodeId, {
    int maxRoutes = 3,
    NavigationPreferencesModel preferences = const NavigationPreferencesModel(),
    NavigationAlgorithm algorithm = NavigationAlgorithm.dijkstra,
  }) =>
      throw UnimplementedError();
}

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

  /// Two-floor dataset supporting:
  /// - Inaccessible stairs path (12m): entrance -> stairs-f1 -> stairs-f2 -> target
  /// - Primary accessible elevator path (30m): entrance -> mid1 -> lift-f1 -> lift-f2 -> target
  /// - Longer accessible elevator alternative (48m): entrance -> mid2 -> lift-f1 -> lift-f2 -> target
  IndoorDataset buildMultiRouteAccessibleDataset() {
    const building = BuildingModel(
      id: 'bld-alt',
      name: 'Alternative Hub',
      address: 'Campus',
      category: 'academic',
      latitude: 12.84,
      longitude: 80.15,
    );
    const f1 = FloorModel(
      id: 'f1',
      buildingId: 'bld-alt',
      floorNumber: 1,
      name: 'Ground Floor',
      elevation: 0,
    );
    const f2 = FloorModel(
      id: 'f2',
      buildingId: 'bld-alt',
      floorNumber: 2,
      name: 'Upper Floor',
      elevation: 4,
    );

    const nodes = [
      NodeModel(id: 'start', name: 'Atrium', category: 'entrance', floorId: 'f1', x: 0, y: 0, accessible: true),
      NodeModel(id: 'mid1', name: 'East Wing', category: 'corridor', floorId: 'f1', x: 10, y: 0, accessible: true),
      NodeModel(id: 'mid2', name: 'West Wing', category: 'corridor', floorId: 'f1', x: 0, y: 20, accessible: true),
      NodeModel(id: 'lift-f1', name: 'Central Lift F1', category: 'elevator', floorId: 'f1', x: 15, y: 0, accessible: true),
      NodeModel(id: 'stairs-f1', name: 'Express Stairs F1', category: 'stairs', floorId: 'f1', x: 4, y: -5, accessible: false),
      NodeModel(id: 'lift-f2', name: 'Central Lift F2', category: 'elevator', floorId: 'f2', x: 15, y: 0, accessible: true),
      NodeModel(id: 'stairs-f2', name: 'Express Stairs F2', category: 'stairs', floorId: 'f2', x: 4, y: -5, accessible: false),
      NodeModel(id: 'dest', name: 'Auditorium', category: 'room', floorId: 'f2', x: 25, y: 0, accessible: true),
    ];

    const edges = [
      // Accessible primary route legs on F1: start -(10, East)-> mid1 -(6, South)-> lift-f1 = 16m
      EdgeModel(id: 'e-s-m1', startNodeId: 'start', endNodeId: 'mid1', distance: 10, bearing: 90, accessible: true, blocked: false),
      EdgeModel(id: 'e-m1-l1', startNodeId: 'mid1', endNodeId: 'lift-f1', distance: 6, bearing: 180, accessible: true, blocked: false),
      // Accessible longer alternative route on F1: start -(18, North)-> mid2 -(16, East)-> lift-f1 = 34m
      EdgeModel(id: 'e-s-m2', startNodeId: 'start', endNodeId: 'mid2', distance: 18, bearing: 0, accessible: true, blocked: false),
      EdgeModel(id: 'e-m2-l1', startNodeId: 'mid2', endNodeId: 'lift-f1', distance: 16, bearing: 90, accessible: true, blocked: false),
      // Elevator connector + F2 corridor: lift-f1 -(8)-> lift-f2 -(6, East)-> dest = 14m
      // Primary accessible = 30m; Alt accessible = 48m (+18m)
      EdgeModel(id: 'e-lift-conn', startNodeId: 'lift-f1', endNodeId: 'lift-f2', distance: 8, bearing: 0, accessible: true, blocked: false, metadata: {'viaType': 'elevator'}),
      EdgeModel(id: 'e-l2-d', startNodeId: 'lift-f2', endNodeId: 'dest', distance: 6, bearing: 90, accessible: true, blocked: false),
      // Express inaccessible stairs: start -(4)-> stairs-f1 -(4)-> stairs-f2 -(4)-> dest = 12m
      EdgeModel(id: 'e-s-st1', startNodeId: 'start', endNodeId: 'stairs-f1', distance: 4, bearing: 135, accessible: false, blocked: false),
      EdgeModel(id: 'e-st-conn', startNodeId: 'stairs-f1', endNodeId: 'stairs-f2', distance: 4, bearing: 0, accessible: false, blocked: false, metadata: {'viaType': 'stairs'}),
      EdgeModel(id: 'e-st2-d', startNodeId: 'stairs-f2', endNodeId: 'dest', distance: 4, bearing: 90, accessible: true, blocked: false),
    ];

    return IndoorDataset(
      building: building,
      floor: f1,
      floors: const [f1, f2],
      nodes: nodes,
      edges: edges,
      semanticMetadata: const [],
    );
  }

  Widget buildHarness({
    required SpatialController spatialController,
    void Function(ProviderContainer)? onContainerReady,
  }) {
    return ProviderScope(
      overrides: [
        spatialStateProvider.overrideWith((ref) => spatialController),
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

  Future<void> scrollDownTo(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }

  group('Phase 4: Complete Navigation Experience', () {
    testWidgets(
      '1. Lifecycle states: ready -> active -> floorTransition -> destinationReached -> cancelled',
      (tester) async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          loadVitTwoFloorsDataset(),
          dataSource: 'test:lifecycle',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          buildHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        // Initial: Ready to navigate
        expect(
          container.read(navigationProvider).lifecycleStatus,
          equals(NavigationLifecycleStatus.ready),
        );
        expect(find.text('Ready to navigate'), findsOneWidget);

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

        // Active after calculation
        var navState = container.read(navigationProvider);
        expect(navState.lifecycleStatus, equals(NavigationLifecycleStatus.active));
        expect(find.text('Navigation active'), findsOneWidget);

        // Step forward until we hit the Floor Transition instruction
        var safetyCounter = 0;
        while (container.read(navigationProvider).lifecycleStatus !=
                NavigationLifecycleStatus.floorTransition &&
            safetyCounter < 10) {
          await scrollDownTo(tester, find.text('Next Step'));
          await tester.tap(find.text('Next Step'));
          await tester.pumpAndSettle();
          safetyCounter++;
        }
        expect(
          container.read(navigationProvider).lifecycleStatus,
          equals(NavigationLifecycleStatus.floorTransition),
        );
        expect(find.text('Floor transition'), findsOneWidget);

        // Continue stepping until destinationReached
        while (container.read(navigationProvider).canAdvanceStep &&
            safetyCounter < 15) {
          await scrollDownTo(tester, find.text('Next Step'));
          await tester.tap(find.text('Next Step'));
          await tester.pumpAndSettle();
          safetyCounter++;
        }
        expect(
          container.read(navigationProvider).lifecycleStatus,
          equals(NavigationLifecycleStatus.destinationReached),
        );
        expect(find.text('Destination reached'), findsOneWidget);
        expect(find.text('Remaining: 0 m • 0s'), findsOneWidget);

        // Cancel clears route cleanly & shows Navigation cancelled
        await scrollDownTo(tester, find.text('Cancel'));
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        navState = container.read(navigationProvider);
        expect(navState.lifecycleStatus, equals(NavigationLifecycleStatus.cancelled));
        expect(navState.currentRoute, isNull);
        expect(find.text('Navigation cancelled'), findsOneWidget);

        // Recomputing restarts navigation cleanly
        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();
        expect(
          container.read(navigationProvider).lifecycleStatus,
          equals(NavigationLifecycleStatus.active),
        );
      },
    );

    testWidgets(
      '2. Turn-by-turn experience displays current/next instruction, turn type, distance to next, and shrinking remaining metrics',
      (tester) async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildMultiRouteAccessibleDataset(),
          dataSource: 'test:turn_by_turn',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          buildHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(FilterChip, 'Accessible'));
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Atrium (Ground Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Auditorium (Upper Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        // Step 1 (Start): total = 30m, remaining = 30m, next turn distance = 10m
        var navState = container.read(navigationProvider);
        expect(navState.currentRoute!.totalDistance, equals(30.0));
        expect(navState.remainingDistance, equals(30.0));
        expect(navState.distanceToNextInstruction, equals(10.0));
        expect(find.textContaining('Start • Step 1 of'), findsOneWidget);
        expect(find.text('Start at Atrium'), findsWidgets);
        expect(find.text('Next: Walk straight for 10 m'), findsOneWidget);
        expect(find.text('Next turn: 10 m'), findsOneWidget);
        expect(find.text('Remaining: 30 m • 25s'), findsOneWidget);

        // Advance to Step 2: Walk straight for 10 m
        await scrollDownTo(tester, find.text('Next Step'));
        await tester.tap(find.text('Next Step'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Straight • Step 2 of'), findsOneWidget);
        expect(find.text('Remaining: 30 m • 25s'), findsOneWidget);

        // Advance to Step 3: Turn right and continue for 6 m (10m leg now completed -> 20m left!)
        await scrollDownTo(tester, find.text('Next Step'));
        await tester.tap(find.text('Next Step'));
        await tester.pumpAndSettle();

        navState = container.read(navigationProvider);
        expect(navState.remainingDistance, equals(20.0));
        expect(find.textContaining('Turn Right • Step 3 of'), findsOneWidget);
        expect(find.text('Next turn: 6 m'), findsOneWidget);
        expect(find.textContaining('Remaining: 20 m •'), findsOneWidget);

        // Step back returns cleanly
        await scrollDownTo(tester, find.text('Prev Step'));
        await tester.tap(find.text('Prev Step'));
        await tester.pumpAndSettle();
        expect(container.read(navigationProvider).remainingDistance, equals(30.0));
      },
    );

    testWidgets(
      '3. Floor-aware visualization shows upcoming transition button and switches floors while preserving route',
      (tester) async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          loadVitTwoFloorsDataset(),
          dataSource: 'test:floor_aware',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          buildHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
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

        // Canvas displays only Floor 1 segment initially
        var canvas = tester.widget<IndoorCanvas>(find.byType(IndoorCanvas));
        expect(canvas.nodes.every((n) => n.floorId == 'floor-1'), isTrue);
        expect(
          find.text('Upcoming transition: First Floor → Second Floor (Elevator)'),
          findsOneWidget,
        );

        final switchBtn = find.text('Switch to Second Floor');
        expect(switchBtn, findsOneWidget);
        await scrollDownTo(tester, switchBtn);
        await tester.tap(switchBtn);
        await tester.pumpAndSettle();

        // Canvas now displays only Floor 2 segment while preserving route & instructions
        canvas = tester.widget<IndoorCanvas>(find.byType(IndoorCanvas));
        expect(canvas.nodes.every((n) => n.floorId == 'floor-2'), isTrue);
        expect(
          container.read(navigationProvider).currentRoute!.totalDistance,
          equals(69.0),
        );
        expect(
          canvas.highlightedPathNodeIds,
          equals(container.read(navigationProvider).currentRoute!.pathNodeIds),
        );
      },
    );

    testWidgets(
      '4. Alternative routes display distance/ETA deltas, allow switching, and honor accessibility constraints',
      (tester) async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildMultiRouteAccessibleDataset(),
          dataSource: 'test:alternatives',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          buildHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Atrium (Ground Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Auditorium (Upper Floor)').last);
        await tester.pumpAndSettle();

        // Enable Accessible BEFORE computing -> inaccessible 12m stairs excluded from ALL alternatives!
        await tester.tap(find.widgetWithText(FilterChip, 'Accessible'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        var navState = container.read(navigationProvider);
        expect(navState.routeComparisons.length, equals(2));
        expect(navState.routeComparisons[0].totalDistance, equals(30.0));
        expect(navState.routeComparisons[1].totalDistance, equals(48.0));
        expect(navState.routeComparisons[1].distanceDeltaFromPrimary, equals(18.0));

        // Verify none of the generated alternatives use express stairs
        for (final comp in navState.routeComparisons) {
          expect(comp.pathNodeIds, isNot(contains('stairs-f1')));
          expect(comp.pathNodeIds, isNot(contains('stairs-f2')));
        }

        // UI renders Alternative Routes comparison chips
        expect(find.text('Alternative Routes'), findsOneWidget);
        expect(find.textContaining('Primary • 30 m'), findsOneWidget);
        final altChip = find.textContaining('Alt 1 • 48 m (+18 m');
        expect(altChip, findsOneWidget);

        // Switch to Alt 1
        await scrollDownTo(tester, altChip);
        await tester.tap(altChip);
        await tester.pumpAndSettle();

        navState = container.read(navigationProvider);
        expect(navState.selectedAlternativeIndex, equals(1));
        expect(navState.currentRoute!.totalDistance, equals(48.0));
        expect(navState.currentRoute!.pathNodeIds, contains('mid2'));
        expect(navState.activePreferences.accessible, isTrue);
        expect(find.text('Accessible Route'), findsOneWidget);
        expect(find.text('Distance: 48 m • Est: 40s'), findsOneWidget);
      },
    );

    test(
      '5. NavigationController recalculating & noRoute lifecycle states work deterministically',
      () async {
        final delayedService = _DelayedAlternativeService();
        final controller = NavigationController(service: delayedService);
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildMultiRouteAccessibleDataset(),
          dataSource: 'test:recalc',
        );

        controller.setStartNode('start');
        controller.setDestinationNode('dest');
        final future = controller.calculateRoute(
          spatialController.currentState.buildingGraph!,
          'bld-alt',
        );

        // Immediately enters recalculating while awaiting service
        expect(
          controller.state.lifecycleStatus,
          equals(NavigationLifecycleStatus.recalculating),
        );
        expect(controller.state.isLoading, isTrue);

        delayedService.completer.complete(
          const AlternativeRoutesResult(
            success: false,
            routes: [],
            comparisons: [],
            routeStatus: RouteStatus.noRoute,
            message: 'Simulated no route',
          ),
        );
        await future;

        expect(controller.state.isLoading, isFalse);
        expect(
          controller.state.lifecycleStatus,
          equals(NavigationLifecycleStatus.noRoute),
        );
      },
    );

    testWidgets(
      '6. Responsive 360x800 check renders full Phase 4 experience without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildMultiRouteAccessibleDataset(),
          dataSource: 'test:phase4_responsive',
        );

        await tester.pumpWidget(
          buildHarness(spatialController: spatialController),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(FilterChip, 'Accessible'));
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Atrium (Ground Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Auditorium (Upper Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        expect(find.text('Navigation active'), findsOneWidget);
        expect(find.text('Alternative Routes'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
