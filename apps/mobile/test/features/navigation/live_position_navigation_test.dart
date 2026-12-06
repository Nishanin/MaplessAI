import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapless_ai/core/models/building_model.dart';
import 'package:mapless_ai/core/models/edge_model.dart';
import 'package:mapless_ai/core/models/floor_model.dart';
import 'package:mapless_ai/core/models/navigation_request_model.dart';
import 'package:mapless_ai/core/models/node_model.dart';
import 'package:mapless_ai/core/state/spatial_state.dart';
import 'package:mapless_ai/core/utils/json_utils.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/navigation_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/widgets/indoor_canvas.dart';
import 'package:mapless_ai/features/mapping/services/sensor_models.dart';
import 'package:mapless_ai/features/navigation/models/position_estimate.dart';
import 'package:mapless_ai/features/navigation/services/graph_position_matcher.dart';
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

  /// Two-floor dataset built specifically to test:
  /// - Turn-by-turn distance & segment matching on F1: start(0,0) -> bend(20,0) -> lift-f1(20,10)
  /// - Floor transition via elevator: lift-f1 -> lift-f2 -> dest(30,10)
  /// - Off-route deviation & accessible rerouting via corridor node `side-hall(0, 12)`
  ///   connected to `lift-f1` (accessible=true), plus an inaccessible shortcut `side-stairs`.
  IndoorDataset buildDeviationAndGuidanceDataset() {
    const building = BuildingModel(
      id: 'bld-pdr-sim',
      name: 'Live Sim Hall',
      address: 'Campus',
      category: 'academic',
      latitude: 12.84,
      longitude: 80.15,
    );
    const f1 = FloorModel(
      id: 'f1',
      buildingId: 'bld-pdr-sim',
      floorNumber: 1,
      name: 'Ground Floor',
      elevation: 0,
    );
    const f2 = FloorModel(
      id: 'f2',
      buildingId: 'bld-pdr-sim',
      floorNumber: 2,
      name: 'Upper Floor',
      elevation: 4,
    );

    const nodes = [
      NodeModel(id: 'start', name: 'Start Gate', category: 'entrance', floorId: 'f1', x: 0, y: 0, accessible: true),
      NodeModel(id: 'bend', name: 'East Corner', category: 'corridor', floorId: 'f1', x: 20, y: 0, accessible: true),
      NodeModel(id: 'lift-f1', name: 'Elevator F1', category: 'elevator', floorId: 'f1', x: 20, y: 10, accessible: true),
      NodeModel(id: 'side-hall', name: 'Side Corridor', category: 'corridor', floorId: 'f1', x: 0, y: 12, accessible: true),
      NodeModel(id: 'side-stairs', name: 'Side Stairs F1', category: 'stairs', floorId: 'f1', x: 0, y: 13, accessible: false),
      NodeModel(id: 'lift-f2', name: 'Elevator F2', category: 'elevator', floorId: 'f2', x: 20, y: 10, accessible: true),
      NodeModel(id: 'side-stairs-f2', name: 'Side Stairs F2', category: 'stairs', floorId: 'f2', x: 0, y: 13, accessible: false),
      NodeModel(id: 'dest', name: 'Target Lab', category: 'room', floorId: 'f2', x: 30, y: 10, accessible: true),
    ];

    const edges = [
      // Primary accessible route: start -(20, East)-> bend -(10, North)-> lift-f1 -(6, elev)-> lift-f2 -(10, East)-> dest = 46m
      EdgeModel(id: 'e1', startNodeId: 'start', endNodeId: 'bend', distance: 20, bearing: 90, accessible: true, blocked: false),
      EdgeModel(id: 'e2', startNodeId: 'bend', endNodeId: 'lift-f1', distance: 10, bearing: 0, accessible: true, blocked: false),
      EdgeModel(id: 'e-elev', startNodeId: 'lift-f1', endNodeId: 'lift-f2', distance: 6, bearing: 0, accessible: true, blocked: false, metadata: {'viaType': 'elevator'}),
      EdgeModel(id: 'e3', startNodeId: 'lift-f2', endNodeId: 'dest', distance: 10, bearing: 90, accessible: true, blocked: false),
      // Accessible detour connection from Side Corridor -> Elevator F1 (cost 20m)
      EdgeModel(id: 'e-side-start', startNodeId: 'start', endNodeId: 'side-hall', distance: 12, bearing: 0, accessible: true, blocked: false),
      EdgeModel(id: 'e-side-lift', startNodeId: 'side-hall', endNodeId: 'lift-f1', distance: 20, bearing: 90, accessible: true, blocked: false),
      // Inaccessible express stair shortcut near side-hall (total 12m from side-stairs vs 36m via elevator)
      EdgeModel(id: 'e-hall-stairs', startNodeId: 'side-hall', endNodeId: 'side-stairs', distance: 1, bearing: 0, accessible: false, blocked: false),
      EdgeModel(id: 'e-stairs-conn', startNodeId: 'side-stairs', endNodeId: 'side-stairs-f2', distance: 5, bearing: 0, accessible: false, blocked: false, metadata: {'viaType': 'stairs'}),
      EdgeModel(id: 'e-stairs-dest', startNodeId: 'side-stairs-f2', endNodeId: 'dest', distance: 6, bearing: 90, accessible: true, blocked: false),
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

  group('Phase 5: Live Position-Aware Navigation', () {
    test(
      '1. SensorState -> PositionEstimate contract adapts Nishant telemetry accurately without inventing fields',
      () {
        const anchor = SensorPositionAnchor(
          originX: 10.0,
          originY: 20.0,
          floorId: 'f1',
          baselinePdrX: 1.0,
          baselinePdrY: 2.0,
        );

        final reliableSensor = SensorState(
          isAvailable: true,
          isRunning: true,
          isPaused: false,
          status: SensorEngineStatus.running,
          calibrationState: SensorCalibrationState.calibrated,
          magneticReliability: MagneticReliability.reliable,
          x: 6.0, // +5m delta from baseline
          y: 2.0, // +0m delta
          heading: 95.0,
          headingOffset: 5.0, // calibratedHeading == 90.0
          stepCount: 8,
          isStationary: false,
          lastReadingTimestamp: DateTime(2026, 1, 1, 10, 0, 1),
        );

        final est = PositionEstimate.fromSensorState(
          reliableSensor,
          anchor: anchor,
        );
        expect(est.x, equals(15.0));
        expect(est.y, equals(20.0));
        expect(est.floorId, isNull); // Pure PDR has no floor sensor
        expect(est.headingDegrees, equals(90.0));
        expect(est.stepCount, equals(8));
        expect(est.sourceStatus, equals(PositionSourceStatus.ready));
        expect(est.uncertaintyMeters, lessThan(3.0));

        // Degraded + magnetic interference raises uncertainty and lowers status
        final noisySensor = reliableSensor.copyWith(
          status: SensorEngineStatus.degraded,
          calibrationState: SensorCalibrationState.uncalibrated,
          magneticReliability: MagneticReliability.interfered,
        );
        final degradedEst = PositionEstimate.fromSensorState(
          noisySensor,
          anchor: anchor,
        );
        expect(degradedEst.sourceStatus, equals(PositionSourceStatus.degraded));
        expect(degradedEst.uncertaintyMeters, greaterThan(6.0));
      },
    );

    test(
      '2. GraphPositionMatcher resolves floor, nearest node/edge, continuous remaining distance, and rejects noisy spikes',
      () {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildDeviationAndGuidanceDataset(),
          dataSource: 'test:matcher',
        );
        final graph = spatialController.currentState.buildingGraph!;
        final navController = NavigationController();

        return Future(() async {
          await navController.calculateRouteFromBuilding(
            buildingGraph: graph,
            buildingId: 'bld-pdr-sim',
            startNodeId: 'start',
            destinationNodeId: 'dest',
            preferences: const NavigationPreferencesModel(accessible: true),
          );
          final route = navController.state.currentRoute!;
          const matcher = GraphPositionMatcher();

          // At (12, 0) along edge e1 (length 20 -> 8m remaining in leg, 34m total remaining)
          final onRouteMatch = matcher.match(
            graph: graph,
            estimate: PositionEstimate(
              x: 12.0,
              y: 0.5,
              floorId: 'f1',
              uncertaintyMeters: 1.5,
              timestamp: DateTime(2026, 1, 1, 10, 0, 2),
            ),
            activeRoute: route,
            currentStepIndex: 1,
          );

          expect(onRouteMatch.isReliable, isTrue);
          expect(onRouteMatch.isOnRoute, isTrue);
          expect(onRouteMatch.floorId, equals('f1'));
          expect(onRouteMatch.matchedRouteSegmentIndex, equals(0));
          expect(onRouteMatch.distanceToActiveRoute, closeTo(0.5, 1e-6));
          expect(onRouteMatch.distanceToNextInstruction, closeTo(8.0, 1e-6));
          expect(onRouteMatch.remainingRouteDistance, closeTo(34.0, 1e-6));

          // High uncertainty noisy spike rejected
          final noisyMatch = matcher.match(
            graph: graph,
            estimate: PositionEstimate(
              x: 99.0,
              y: 99.0,
              floorId: 'f1',
              uncertaintyMeters: 12.0,
              timestamp: DateTime(2026, 1, 1, 10, 0, 3),
            ),
            activeRoute: route,
          );
          expect(noisyMatch.isReliable, isFalse);
          expect(noisyMatch.rejectionReason, contains('High position uncertainty'));
        });
      },
    );

    test(
      '3. Automatic step progression, noisy spike immunity, floor transition, and arrival detection',
      () async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildDeviationAndGuidanceDataset(),
          dataSource: 'test:auto_guidance',
        );
        final graph = spatialController.currentState.buildingGraph!;
        final navController = NavigationController();

        await navController.calculateRouteFromBuilding(
          buildingGraph: graph,
          buildingId: 'bld-pdr-sim',
          startNodeId: 'start',
          destinationNodeId: 'dest',
          preferences: const NavigationPreferencesModel(accessible: true),
        );
        navController.setLiveTrackingEnabled(true);

        final t0 = DateTime(2026, 1, 1, 10, 0, 0);

        // Single unreliable reading near dest must NEVER jump steps or finish navigation
        await navController.ingestPositionEstimate(
          PositionEstimate(
            x: 30.0,
            y: 10.0,
            floorId: 'f2',
            uncertaintyMeters: 9.0,
            timestamp: t0.add(const Duration(seconds: 1)),
          ),
          graph: graph,
        );
        expect(navController.state.currentStepIndex, equals(0));
        expect(
          navController.state.lifecycleStatus,
          equals(NavigationLifecycleStatus.active),
        );

        // Single reliable teleport reading to bend (1 confirmation only) -> does NOT advance yet!
        await navController.ingestPositionEstimate(
          PositionEstimate(
            x: 19.5,
            y: 0.2,
            floorId: 'f1',
            timestamp: t0.add(const Duration(seconds: 2)),
          ),
          graph: graph,
        );
        expect(navController.state.currentStepIndex, equals(0));

        // Walk cleanly from Start along first leg -> 2 consistent readings advance Start -> Step 1
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 4.0, y: 0.0, floorId: 'f1', timestamp: t0.add(const Duration(seconds: 3))),
          graph: graph,
        );
        expect(navController.state.currentStepIndex, equals(0)); // 1st confirmation
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 8.0, y: 0.0, floorId: 'f1', timestamp: t0.add(const Duration(seconds: 4))),
          graph: graph,
        );
        expect(navController.state.currentStepIndex, equals(1)); // Walk straight confirmed!
        expect(navController.state.distanceToNextInstruction, closeTo(12.0, 1e-6));
        expect(navController.state.remainingDistance, closeTo(38.0, 1e-6));

        // Turn onto second leg (bend -> lift-f1): 2 readings advance to Step 2
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 20.0, y: 3.0, floorId: 'f1', timestamp: t0.add(const Duration(seconds: 5))),
          graph: graph,
        );
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 20.0, y: 6.0, floorId: 'f1', timestamp: t0.add(const Duration(seconds: 6))),
          graph: graph,
        );
        expect(navController.state.currentStepIndex, equals(2)); // Turn left to elevator

        // Reach elevator entrance lift-f1 (20, 10) twice -> enters floorTransition step 3!
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 20.0, y: 9.2, floorId: 'f1', timestamp: t0.add(const Duration(seconds: 7))),
          graph: graph,
        );
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 20.0, y: 9.8, floorId: 'f1', timestamp: t0.add(const Duration(seconds: 8))),
          graph: graph,
        );
        expect(
          navController.state.lifecycleStatus,
          equals(NavigationLifecycleStatus.floorTransition),
        );

        // Exit elevator onto F2 twice -> advances past transition onto Floor 2 leg
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 21.0, y: 10.0, floorId: 'f2', timestamp: t0.add(const Duration(seconds: 9))),
          graph: graph,
        );
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 23.0, y: 10.0, floorId: 'f2', timestamp: t0.add(const Duration(seconds: 10))),
          graph: graph,
        );
        expect(
          navController.state.lifecycleStatus,
          equals(NavigationLifecycleStatus.active),
        );
        expect(navController.state.distanceToNextInstruction, closeTo(7.0, 1e-6));

        // Arrive at dest (30, 10) with 2 confirmations -> destinationReached
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 29.2, y: 10.0, floorId: 'f2', timestamp: t0.add(const Duration(seconds: 11))),
          graph: graph,
        );
        expect(
          navController.state.lifecycleStatus,
          equals(NavigationLifecycleStatus.active), // 1st reading only
        );
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 29.8, y: 10.0, floorId: 'f2', timestamp: t0.add(const Duration(seconds: 12))),
          graph: graph,
        );
        expect(
          navController.state.lifecycleStatus,
          equals(NavigationLifecycleStatus.destinationReached),
        );
        expect(navController.state.remainingDistance, equals(0.0));
      },
    );

    test(
      '4. Deviation detection ignores momentary noise, reroutes via buildingGraph preserving accessibility, and honors cooldown',
      () async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildDeviationAndGuidanceDataset(),
          dataSource: 'test:deviation',
        );
        final graph = spatialController.currentState.buildingGraph!;
        final navController = NavigationController(
          rerouteCooldown: const Duration(seconds: 5),
        );

        await navController.calculateRouteFromBuilding(
          buildingGraph: graph,
          buildingId: 'bld-pdr-sim',
          startNodeId: 'start',
          destinationNodeId: 'dest',
          preferences: const NavigationPreferencesModel(
            accessible: true,
            avoidStairs: true,
          ),
        );
        expect(navController.state.currentRoute!.pathNodeIds.first, equals('start'));
        navController.setLiveTrackingEnabled(true);

        final t0 = DateTime(2026, 1, 1, 10, 0, 0);

        // Two momentary off-route spikes (< 3 confirmations) followed by back-on-route -> NO reroute!
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 0.0, y: 11.5, floorId: 'f1', timestamp: t0.add(const Duration(seconds: 1))),
          graph: graph,
        );
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 0.0, y: 11.8, floorId: 'f1', timestamp: t0.add(const Duration(seconds: 2))),
          graph: graph,
        );
        expect(navController.state.consecutiveOffRouteCount, equals(2));
        expect(navController.state.rerouteCount, equals(0));

        // Return to route resets deviation counter cleanly
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 2.0, y: 0.0, floorId: 'f1', timestamp: t0.add(const Duration(seconds: 3))),
          graph: graph,
        );
        expect(navController.state.consecutiveOffRouteCount, equals(0));
        expect(navController.state.rerouteCount, equals(0));

        // Now sustain 3 consecutive reliable off-route positions near Side Corridor (0, 12)
        // Side Corridor is nearest accessible node; Side Stairs (0, 13) is closer to (0, 12.8)
        // yet MUST NOT be chosen because accessible=true & avoidStairs=true!
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 0.0, y: 12.6, floorId: 'f1', timestamp: t0.add(const Duration(seconds: 4))),
          graph: graph,
        );
        await navController.ingestPositionEstimate(
          PositionEstimate(x: 0.0, y: 12.7, floorId: 'f1', timestamp: t0.add(const Duration(seconds: 5))),
          graph: graph,
        );
        expect(navController.state.rerouteCount, equals(0));

        await navController.ingestPositionEstimate(
          PositionEstimate(x: 0.0, y: 12.8, floorId: 'f1', timestamp: t0.add(const Duration(seconds: 6))),
          graph: graph,
        );

        // Reroute triggered preserving accessibility & destination!
        expect(navController.state.rerouteCount, equals(1));
        expect(navController.state.selectedStartNodeId, equals('side-hall'));
        expect(navController.state.selectedDestinationNodeId, equals('dest'));
        expect(navController.state.activePreferences.accessible, isTrue);
        expect(navController.state.activePreferences.avoidStairs, isTrue);
        expect(
          navController.state.currentRoute!.pathNodeIds,
          equals(['side-hall', 'lift-f1', 'lift-f2', 'dest']),
        );
        expect(
          navController.state.currentRoute!.pathNodeIds,
          isNot(contains('side-stairs')),
        );

        // Cooldown suppression: 3 more off-route positions 1-3s later (< 5s cooldown) do NOT thrash reroutes!
        for (var i = 1; i <= 3; i++) {
          await navController.ingestPositionEstimate(
            PositionEstimate(
              x: 0.0,
              y: 19.0,
              floorId: 'f1',
              timestamp: t0.add(Duration(seconds: 6 + i)),
            ),
            graph: graph,
          );
        }
        expect(navController.state.rerouteCount, equals(1));
        expect(
          navController.state.trackingNotice,
          equals('Off-route — waiting for reroute cooldown'),
        );
      },
    );

    testWidgets(
      '5. Live NavigationScreen updates UI smoothly via SensorState + PositionEstimate without overflow at 360x800',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          loadVitTwoFloorsDataset(),
          dataSource: 'test:vit_pdr_ui',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              spatialStateProvider.overrideWith((ref) => spatialController),
            ],
            child: MaterialApp(
              home: Consumer(
                builder: (context, ref, _) {
                  container = ProviderScope.containerOf(context);
                  return const NavigationScreen();
                },
              ),
            ),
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

        final navNotifier = container.read(navigationProvider.notifier);
        final route = container.read(navigationProvider).currentRoute!;
        final graph = spatialController.currentState.buildingGraph!;
        final liftF2 = graph.getNode('lift-f2')!;
        final corridorF2 = graph.getNode('corridor-f2')!;
        final startNode = graph.getNode(route.pathNodeIds.first)!;

        // Enable live tracking with Nishant-style relative PDR anchor at startNode
        navNotifier.setLiveTrackingEnabled(
          true,
          anchor: SensorPositionAnchor(
            originX: startNode.x,
            originY: startNode.y,
            floorId: startNode.floorId,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Live On'), findsOneWidget);

        // Drive simulated SensorState steps (two steps forward along corridor)
        final sensorStep1 = SensorState(
          isAvailable: true,
          isRunning: true,
          status: SensorEngineStatus.running,
          calibrationState: SensorCalibrationState.calibrated,
          magneticReliability: MagneticReliability.reliable,
          x: 2.0,
          y: 0.0,
          heading: 90.0,
          stepCount: 3,
          lastReadingTimestamp: DateTime(2026, 1, 1, 10, 0, 1),
        );
        await navNotifier.ingestSensorState(sensorStep1);
        await navNotifier.ingestSensorState(
          sensorStep1.copyWith(
            x: 4.0,
            stepCount: 6,
            lastReadingTimestamp: DateTime(2026, 1, 1, 10, 0, 2),
          ),
        );
        await tester.pumpAndSettle();

        // Canvas remains on floor-1 while advancing automatically onto step 1
        expect(container.read(navigationProvider).currentStepIndex, equals(1));
        var canvas = tester.widget<IndoorCanvas>(find.byType(IndoorCanvas));
        expect(canvas.nodes.every((n) => n.floorId == 'floor-1'), isTrue);

        // Floor transition arrives on floor-2 -> UI automatically switches canvas to floor-2!
        await navNotifier.ingestPositionEstimate(
          PositionEstimate(
            x: (liftF2.x + corridorF2.x) / 2,
            y: (liftF2.y + corridorF2.y) / 2,
            floorId: 'floor-2',
            headingDegrees: 90.0,
            timestamp: DateTime(2026, 1, 1, 10, 0, 10),
          ),
        );
        await navNotifier.ingestPositionEstimate(
          PositionEstimate(
            x: corridorF2.x,
            y: corridorF2.y,
            floorId: 'floor-2',
            headingDegrees: 90.0,
            timestamp: DateTime(2026, 1, 1, 10, 0, 11),
          ),
        );
        await tester.pumpAndSettle();

        canvas = tester.widget<IndoorCanvas>(find.byType(IndoorCanvas));
        expect(canvas.nodes.every((n) => n.floorId == 'floor-2'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
