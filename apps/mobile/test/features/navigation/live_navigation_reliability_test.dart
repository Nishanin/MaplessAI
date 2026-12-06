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
import 'package:mapless_ai/features/mapping/services/sensor_data_source.dart';
import 'package:mapless_ai/features/mapping/services/sensor_models.dart';
import 'package:mapless_ai/features/mapping/services/sensor_provider.dart';
import 'package:mapless_ai/features/mapping/services/sensor_service.dart';
import 'package:mapless_ai/features/mapping/state/walkthrough_controller.dart';
import 'package:mapless_ai/features/navigation/models/position_estimate.dart';
import 'package:mapless_ai/features/navigation/services/graph_position_matcher.dart';
import 'package:mapless_ai/features/navigation/state/navigation_controller.dart';

void main() {
  /// Skewed two-floor dataset where Floor 2's stair landing is at (50, 50)
  /// instead of (20, 0), plus dual emergency exits and detour branches for
  /// testing floor anchor rebasing, emergency rerouting, and repeat reroutes.
  IndoorDataset buildReliabilityDataset() {
    const building = BuildingModel(
      id: 'bld-rel',
      name: 'Reliability Block',
      address: 'Campus',
      category: 'academic',
      latitude: 12.84,
      longitude: 80.15,
    );
    const f1 = FloorModel(
      id: 'f1',
      buildingId: 'bld-rel',
      floorNumber: 1,
      name: 'Ground Floor',
      elevation: 0,
    );
    const f2 = FloorModel(
      id: 'f2',
      buildingId: 'bld-rel',
      floorNumber: 2,
      name: 'Upper Floor',
      elevation: 4,
    );

    const nodes = [
      NodeModel(id: 'start', name: 'Main Entrance', category: 'entrance', floorId: 'f1', x: 0, y: 0, accessible: true),
      NodeModel(id: 'corner', name: 'East Corner', category: 'corridor', floorId: 'f1', x: 20, y: 0, accessible: true),
      NodeModel(id: 'stairs-f1', name: 'South Stairs F1', category: 'stairs', floorId: 'f1', x: 20, y: 10, accessible: true),
      NodeModel(id: 'exit-north', name: 'North Emergency Exit', category: 'emergency_exit', floorId: 'f1', x: 12, y: 0, accessible: true),
      NodeModel(id: 'west-wing', name: 'West Corridor', category: 'corridor', floorId: 'f1', x: 0, y: 15, accessible: true),
      NodeModel(id: 'far-wing', name: 'Far Annex', category: 'corridor', floorId: 'f1', x: 0, y: 30, accessible: true),
      NodeModel(id: 'exit-south', name: 'West Emergency Exit', category: 'emergency_exit', floorId: 'f1', x: -4, y: 16, accessible: true),
      // Floor 2 landing has shifted planar coordinates (50, 50)
      NodeModel(id: 'stairs-f2', name: 'South Stairs F2', category: 'stairs', floorId: 'f2', x: 50, y: 50, accessible: true),
      NodeModel(id: 'room-201', name: 'Lab 201', category: 'room', floorId: 'f2', x: 65, y: 50, accessible: true),
    ];

    const edges = [
      // Main path F1 -> F2: start -> corner -> stairs-f1 -> stairs-f2 -> room-201
      EdgeModel(id: 'e1', startNodeId: 'start', endNodeId: 'exit-north', distance: 12, bearing: 90, accessible: true, blocked: false),
      EdgeModel(id: 'e2', startNodeId: 'exit-north', endNodeId: 'corner', distance: 8, bearing: 90, accessible: true, blocked: false),
      EdgeModel(id: 'e3', startNodeId: 'corner', endNodeId: 'stairs-f1', distance: 10, bearing: 0, accessible: true, blocked: false),
      EdgeModel(id: 'e-v', startNodeId: 'stairs-f1', endNodeId: 'stairs-f2', distance: 6, bearing: 0, accessible: true, blocked: false, metadata: {'viaType': 'elevator'}),
      EdgeModel(id: 'e4', startNodeId: 'stairs-f2', endNodeId: 'room-201', distance: 15, bearing: 90, accessible: true, blocked: false),
      // Side branches for deviation & repeated reroute tests
      EdgeModel(id: 'e-west-1', startNodeId: 'start', endNodeId: 'west-wing', distance: 15, bearing: 0, accessible: true, blocked: false),
      EdgeModel(id: 'e-west-exit', startNodeId: 'west-wing', endNodeId: 'exit-south', distance: 4, bearing: 270, accessible: true, blocked: false),
      EdgeModel(id: 'e-west-corner', startNodeId: 'west-wing', endNodeId: 'stairs-f1', distance: 25, bearing: 100, accessible: true, blocked: false),
      EdgeModel(id: 'e-far-west', startNodeId: 'west-wing', endNodeId: 'far-wing', distance: 15, bearing: 0, accessible: true, blocked: false),
      EdgeModel(id: 'e-far-stairs', startNodeId: 'far-wing', endNodeId: 'stairs-f1', distance: 28, bearing: 135, accessible: true, blocked: false),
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

  /// Parallel U-turn corridor within 1.5m to verify cursor continuity vs intersection jump.
  IndoorDataset buildParallelCorridorIntersectionDataset() {
    const building = BuildingModel(
      id: 'bld-uturn',
      name: 'Loop Hall',
      address: 'Campus',
      category: 'academic',
      latitude: 12.8,
      longitude: 80.1,
    );
    const f1 = FloorModel(id: 'f1', buildingId: 'bld-uturn', floorNumber: 1, name: 'F1');

    const nodes = [
      NodeModel(id: 'n0', name: 'Entry', category: 'entrance', floorId: 'f1', x: 0, y: 0, accessible: true),
      NodeModel(id: 'n1', name: 'East End', category: 'corridor', floorId: 'f1', x: 20, y: 0, accessible: true),
      NodeModel(id: 'n2', name: 'North Turn', category: 'corridor', floorId: 'f1', x: 20, y: 1.5, accessible: true),
      NodeModel(id: 'n3', name: 'North Bend', category: 'corridor', floorId: 'f1', x: 10, y: 1.5, accessible: true),
      NodeModel(id: 'n4', name: 'Final Room', category: 'room', floorId: 'f1', x: 0, y: 1.5, accessible: true),
    ];

    const edges = [
      EdgeModel(id: 'e0', startNodeId: 'n0', endNodeId: 'n1', distance: 20, bearing: 90, accessible: true, blocked: false),
      EdgeModel(id: 'e1', startNodeId: 'n1', endNodeId: 'n2', distance: 1.5, bearing: 0, accessible: true, blocked: false),
      EdgeModel(id: 'e2', startNodeId: 'n2', endNodeId: 'n3', distance: 10, bearing: 270, accessible: true, blocked: false),
      EdgeModel(id: 'e3', startNodeId: 'n3', endNodeId: 'n4', distance: 10, bearing: 270, accessible: true, blocked: false),
    ];

    return IndoorDataset(
      building: building,
      floor: f1,
      floors: const [f1],
      nodes: nodes,
      edges: edges,
      semanticMetadata: const [],
    );
  }

  group('Phase 5.2: Live Navigation Reliability Fixes', () {
    testWidgets(
      '1 & 2. Auto Track starts/stops owned SensorService, protects active Walkthrough owner, and cleans up on screen teardown',
      (tester) async {
        final fakeSource = FakeSensorDataSource();
        final sensorService = SensorService(dataSource: fakeSource);
        await sensorService.initialize();

        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildReliabilityDataset(),
          dataSource: 'test:lifecycle_ownership',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              spatialStateProvider.overrideWith((ref) => spatialController),
              sensorServiceProvider.overrideWithValue(sensorService),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => Consumer(
                              builder: (ctx, ref, _) {
                                container = ProviderScope.containerOf(ctx);
                                return const NavigationScreen();
                              },
                            ),
                          ),
                        );
                      },
                      child: const Text('Open Nav'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Nav'));
        await tester.pumpAndSettle();

        // Compute route first
        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        expect(container.read(sensorStateProvider).isRunning, isFalse);

        // Toggle Auto Track ON -> starts sensor collection automatically!
        await tester.ensureVisible(find.text('Auto Track'));
        await tester.tap(find.text('Auto Track'));
        await tester.pumpAndSettle();

        expect(container.read(sensorStateProvider).isRunning, isTrue);
        expect(container.read(navigationProvider).isLiveTrackingEnabled, isTrue);

        // Tapping Auto Track again (redundant start prevented, no duplicate listener crash)
        // Toggle Live On OFF -> stops owned SensorService cleanly!
        await tester.tap(find.text('Live On'));
        await tester.pumpAndSettle();

        expect(container.read(sensorStateProvider).isRunning, isFalse);
        expect(container.read(navigationProvider).isLiveTrackingEnabled, isFalse);

        // Now start Walkthrough recording FIRST (shared active sensor consumer)
        container.read(walkthroughProvider.notifier).startWalkthrough();
        expect(container.read(sensorStateProvider).isRunning, isTrue);

        // Enable Auto Track while Walkthrough owns active sensor -> keeps running
        await tester.tap(find.text('Auto Track'));
        await tester.pumpAndSettle();
        expect(container.read(navigationProvider).isLiveTrackingEnabled, isTrue);
        expect(container.read(sensorStateProvider).isRunning, isTrue);

        // Pop NavigationScreen during teardown -> must turn off nav tracking WITHOUT stopping Walkthrough's sensor!
        Navigator.of(tester.element(find.byType(NavigationScreen))).pop();
        await tester.pumpAndSettle();

        expect(container.read(navigationProvider).isLiveTrackingEnabled, isFalse);
        expect(container.read(sensorStateProvider).isRunning, isTrue);

        // Reopen Nav without walkthrough, enable Auto Track, then pop NavigationScreen -> MUST stop owned sensor cleanly
        container.read(walkthroughProvider.notifier).stopWalkthrough();
        expect(container.read(sensorStateProvider).isRunning, isFalse);

        await tester.tap(find.text('Open Nav'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Auto Track'));
        await tester.tap(find.text('Auto Track'));
        await tester.pumpAndSettle();
        expect(container.read(sensorStateProvider).isRunning, isTrue);

        Navigator.of(tester.element(find.byType(NavigationScreen))).pop();
        await tester.pumpAndSettle();

        expect(container.read(navigationProvider).isLiveTrackingEnabled, isFalse);
        expect(container.read(sensorStateProvider).isRunning, isFalse);
      },
    );

    testWidgets(
      '3. Visual floor chip browsing never confirms physical transition, whereas manual Confirm Floor / advanceStep rebases anchor cleanly',
      (tester) async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildReliabilityDataset(),
          dataSource: 'test:floor_rebase',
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

        // Main Entrance (f1) -> Lab 201 (f2)
        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Main Entrance (Ground Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lab 201 (Upper Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        final navNotifier = container.read(navigationProvider.notifier);
        navNotifier.setLiveTrackingEnabled(
          true,
          initialSensorState: const SensorState(
            isRunning: true,
            calibrationState: SensorCalibrationState.calibrated,
            x: 0.0,
            y: 0.0,
          ),
        );
        expect(navNotifier.debugSensorAnchor?.floorId, equals('f1'));

        // Switch displayed floor visually via Floor Chip -> must NOT advance step or rebase anchor!
        await tester.tap(find.text('F2 • Upper Floor'));
        await tester.pumpAndSettle();
        expect(container.read(navigationProvider).currentStepIndex, equals(0));
        expect(navNotifier.debugSensorAnchor?.floorId, equals('f1'));

        // Drive pure PDR (no floorId) up to floorTransition step on F1
        final baseSensor = SensorState(
          isAvailable: true,
          isRunning: true,
          status: SensorEngineStatus.running,
          calibrationState: SensorCalibrationState.calibrated,
          magneticReliability: MagneticReliability.reliable,
          lastReadingTimestamp: DateTime(2026, 1, 1, 12, 0, 0),
        );
        // Move to corner (20, 0) then approach stairs-f1 (20, 9.5)
        await navNotifier.ingestSensorState(baseSensor.copyWith(x: 10.0, y: 0.0));
        await navNotifier.ingestSensorState(baseSensor.copyWith(x: 19.2, y: 0.0));
        await navNotifier.ingestSensorState(baseSensor.copyWith(x: 20.0, y: 9.2));
        await navNotifier.ingestSensorState(baseSensor.copyWith(x: 20.0, y: 9.6));
        await tester.pumpAndSettle();

        expect(
          container.read(navigationProvider).lifecycleStatus,
          equals(NavigationLifecycleStatus.floorTransition),
        );
        expect(navNotifier.debugSensorAnchor?.floorId, equals('f1'));

        // User confirms physical transition manually via Confirm Floor button
        final confirmBtn = find.text('Confirm Floor');
        expect(confirmBtn, findsOneWidget);
        await tester.ensureVisible(confirmBtn);
        await tester.pumpAndSettle();
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();

        // Anchor MUST now be rebased to South Stairs F2 (50, 50) with baselinePdr=(20.0, 9.6)!
        final rebased = navNotifier.debugSensorAnchor!;
        expect(rebased.floorId, equals('f2'));
        expect(rebased.originX, equals(50.0));
        expect(rebased.originY, equals(50.0));
        expect(rebased.baselinePdrX, closeTo(20.0, 1e-6));
        expect(rebased.baselinePdrY, closeTo(9.6, 1e-6));

        // Walking +3m East on F2 (PDR x=23.0, y=9.6) maps directly to (53.0, 50.0) on F2!
        await navNotifier.ingestSensorState(baseSensor.copyWith(x: 23.0, y: 9.6));
        expect(container.read(navigationProvider).latestPosition!.x, closeTo(53.0, 1e-6));
        expect(container.read(navigationProvider).latestPosition!.y, closeTo(50.0, 1e-6));
        expect(container.read(navigationProvider).latestPositionMatch!.isOnRoute, isTrue);
      },
    );

    test(
      '4 & 5. Emergency deviation reroutes to nearest reachable emergency_exit, and repeated rerouting succeeds after cooldown',
      () async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildReliabilityDataset(),
          dataSource: 'test:emergency_repeat_reroute',
        );
        final graph = spatialController.currentState.buildingGraph!;
        final navController = NavigationController(
          rerouteCooldown: const Duration(seconds: 5),
        );

        final t0 = DateTime(2026, 1, 1, 12, 0, 0);

        // 4a. Emergency routing initially picks closest exit: exit-north (12m from start)
        await navController.calculateRouteFromBuilding(
          buildingGraph: graph,
          buildingId: 'bld-rel',
          startNodeId: 'start',
          destinationNodeId: 'room-201',
          preferences: const NavigationPreferencesModel(
            emergencyMode: true,
            accessible: true,
          ),
        );
        expect(navController.state.currentRoute!.pathNodeIds.last, equals('exit-north'));
        navController.setLiveTrackingEnabled(true);

        // Deviate north toward West Corridor (0, 15) -> 3 confirmations reroute to closer exit-south!
        for (var i = 1; i <= 3; i++) {
          await navController.ingestPositionEstimate(
            PositionEstimate(
              x: 0.0,
              y: 14.0 + i * 0.3,
              floorId: 'f1',
              timestamp: t0.add(Duration(seconds: i)),
            ),
            graph: graph,
          );
        }
        expect(navController.state.rerouteCount, equals(1));
        expect(navController.state.activePreferences.emergencyMode, isTrue);
        expect(navController.state.activePreferences.accessible, isTrue);
        expect(navController.state.currentRoute!.pathNodeIds.last, equals('exit-south'));

        // 5. Switch to normal multi-floor navigation and test repeated rerouting after 5s cooldown
        await navController.calculateRouteFromBuilding(
          buildingGraph: graph,
          buildingId: 'bld-rel',
          startNodeId: 'start',
          destinationNodeId: 'room-201',
          preferences: const NavigationPreferencesModel(accessible: true),
        );
        navController.setLiveTrackingEnabled(true);

        // Deviation #1 -> near west-wing (0, 15) at t = 10..12s (note lastRerouteAt was t=3s, > 5s elapsed)
        for (var i = 0; i < 3; i++) {
          await navController.ingestPositionEstimate(
            PositionEstimate(
              x: 0.0,
              y: 15.0,
              floorId: 'f1',
              timestamp: t0.add(Duration(seconds: 10 + i)),
            ),
            graph: graph,
          );
        }
        expect(navController.state.rerouteCount, equals(2));
        expect(navController.state.selectedStartNodeId, equals('west-wing'));

        // Cooldown window (< 5s from t=12s) -> blocked cleanly
        for (var i = 1; i <= 3; i++) {
          await navController.ingestPositionEstimate(
            PositionEstimate(
              x: 0.0,
              y: 30.0,
              floorId: 'f1',
              timestamp: t0.add(Duration(seconds: 12 + i)),
            ),
            graph: graph,
          );
        }
        expect(navController.state.rerouteCount, equals(2));

        // After cooldown (>= 5s past t=12s -> t=18..20s) -> triggers next reroute cleanly!
        for (var i = 0; i < 3; i++) {
          await navController.ingestPositionEstimate(
            PositionEstimate(
              x: 0.0,
              y: 30.0,
              floorId: 'f1',
              timestamp: t0.add(Duration(seconds: 18 + i)),
            ),
            graph: graph,
          );
        }
        expect(navController.state.rerouteCount, equals(3));
        expect(navController.state.selectedStartNodeId, equals('far-wing'));
      },
    );

    test(
      '6 & 7. Intersection edge ties use heading & cursor continuity, and stationary gating keeps segment stable',
      () {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildParallelCorridorIntersectionDataset(),
          dataSource: 'test:intersections',
        );
        final graph = spatialController.currentState.buildingGraph!;
        final navController = NavigationController();

        return Future(() async {
          await navController.calculateRouteFromBuilding(
            buildingGraph: graph,
            buildingId: 'bld-uturn',
            startNodeId: 'n0',
            destinationNodeId: 'n4',
          );
          final route = navController.state.currentRoute!;
          const matcher = GraphPositionMatcher();

          // Near folding corridor intersection midpoint (10.0, 0.7):
          // Closer to e0 (y=0, dist=0.7) vs e2 (y=1.5, dist=0.8), PLUS when walking East (90 deg)
          // at cursor step 1 (e0), heading & cursor lock onto e0 (segment 0), NEVER jumping to e2!
          final eastMatch = matcher.match(
            graph: graph,
            estimate: PositionEstimate(
              x: 10.0,
              y: 0.74,
              floorId: 'f1',
              headingDegrees: 90.0,
              timestamp: DateTime(2026, 1, 1, 12, 0, 1),
            ),
            activeRoute: route,
            currentStepIndex: 1,
          );
          expect(eastMatch.matchedRouteSegmentIndex, equals(0));

          // At corner (20.1, 0.7) -> equidistant ~0.8m from e0 (90 deg East) and e1 (0 deg North):
          // With heading 0 deg North, heading consistency picks outgoing leg e1 cleanly!
          final turnNorthMatch = matcher.match(
            graph: graph,
            estimate: PositionEstimate(
              x: 20.1,
              y: 0.7,
              floorId: 'f1',
              headingDegrees: 0.0,
              timestamp: DateTime(2026, 1, 1, 12, 0, 2),
            ),
            activeRoute: route,
            currentStepIndex: 1,
          );
          expect(turnNorthMatch.matchedRouteSegmentIndex, equals(1));

          // Stationary update ignores jittery perpendicular heading spin on current leg
          final stationaryMatch = matcher.match(
            graph: graph,
            estimate: PositionEstimate(
              x: 10.0,
              y: 0.0,
              floorId: 'f1',
              headingDegrees: 270.0,
              isStationary: true,
              timestamp: DateTime(2026, 1, 1, 12, 0, 3),
            ),
            activeRoute: route,
            currentStepIndex: 1,
          );
          expect(stationaryMatch.matchedRouteSegmentIndex, equals(0));
        });
      },
    );

    testWidgets(
      '8. App backgrounding pauses owned sensors & ignores stale batches, resume rebases PDR baseline safely',
      (tester) async {
        final fakeSource = FakeSensorDataSource();
        final sensorService = SensorService(dataSource: fakeSource);
        await sensorService.initialize();

        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildReliabilityDataset(),
          dataSource: 'test:background_resume',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              spatialStateProvider.overrideWith((ref) => spatialController),
              sensorServiceProvider.overrideWithValue(sensorService),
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

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Auto Track'));
        await tester.tap(find.text('Auto Track'));
        await tester.pumpAndSettle();

        expect(container.read(sensorStateProvider).isRunning, isTrue);
        expect(container.read(sensorStateProvider).isPaused, isFalse);

        // Background the app -> sensor pauses and tracking enters paused notice
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pumpAndSettle();

        expect(container.read(sensorStateProvider).isPaused, isTrue);
        expect(
          container.read(navigationProvider).trackingNotice,
          equals('Live tracking paused in background'),
        );

        // Even if a stray SensorState update arrives while paused, it must not cause deviation/reroute
        await container.read(navigationProvider.notifier).ingestSensorState(
              SensorState(
                isRunning: true,
                status: SensorEngineStatus.running,
                calibrationState: SensorCalibrationState.calibrated,
                x: 99.0,
                y: 99.0,
                lastReadingTimestamp: DateTime(2026, 1, 1, 12, 0, 5),
              ),
            );
        expect(container.read(navigationProvider).rerouteCount, equals(0));

        // Resume app -> sensor resumes and baseline rebases cleanly without spurious deviation!
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(container.read(sensorStateProvider).isPaused, isFalse);
        expect(
          container.read(navigationProvider).trackingNotice,
          equals('Live tracking resumed'),
        );
        expect(container.read(navigationProvider).rerouteCount, equals(0));
      },
    );
  });
}
