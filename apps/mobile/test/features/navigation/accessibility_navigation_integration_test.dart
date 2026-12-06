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
import 'package:mapless_ai/core/state/navigation_preferences_state.dart';
import 'package:mapless_ai/core/state/spatial_state.dart';
import 'package:mapless_ai/core/utils/json_utils.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/navigation_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/settings_screen.dart';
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

  /// Two-floor dataset where the stairs path (20m) is shorter than the
  /// elevator path (44m), plus an optional blocked shortcut (8m) on Floor 1.
  IndoorDataset buildMultiFloorAccessibilityDataset({
    bool elevatorBlocked = false,
    bool includeElevator = true,
  }) {
    const building = BuildingModel(
      id: 'bld-access',
      name: 'Access Hall',
      address: 'Campus',
      category: 'academic',
      latitude: 12.84,
      longitude: 80.15,
    );
    const f1 = FloorModel(
      id: 'f1',
      buildingId: 'bld-access',
      floorNumber: 1,
      name: 'Ground Floor',
      elevation: 0,
    );
    const f2 = FloorModel(
      id: 'f2',
      buildingId: 'bld-access',
      floorNumber: 2,
      name: 'Second Floor',
      elevation: 4,
    );

    final nodes = <NodeModel>[
      const NodeModel(
        id: 'lobby',
        name: 'Main Lobby',
        category: 'entrance',
        floorId: 'f1',
        x: 0,
        y: 0,
        accessible: true,
      ),
      const NodeModel(
        id: 'stairs-f1',
        name: 'Stairs F1',
        category: 'stairs',
        floorId: 'f1',
        x: 5,
        y: 0,
        accessible: false,
      ),
      if (includeElevator)
        const NodeModel(
          id: 'elev-f1',
          name: 'Elevator F1',
          category: 'elevator',
          floorId: 'f1',
          x: 0,
          y: 15,
          accessible: true,
        ),
      const NodeModel(
        id: 'stairs-f2',
        name: 'Stairs F2',
        category: 'stairs',
        floorId: 'f2',
        x: 5,
        y: 0,
        accessible: false,
      ),
      if (includeElevator)
        const NodeModel(
          id: 'elev-f2',
          name: 'Elevator F2',
          category: 'elevator',
          floorId: 'f2',
          x: 0,
          y: 15,
          accessible: true,
        ),
      const NodeModel(
        id: 'lab-202',
        name: 'Access Lab 202',
        category: 'room',
        floorId: 'f2',
        x: 20,
        y: 0,
        accessible: true,
      ),
      const NodeModel(
        id: 'exit-f1',
        name: 'Ground Exit',
        category: 'emergency_exit',
        floorId: 'f1',
        x: 12,
        y: 0,
        accessible: true,
      ),
    ];

    final edges = <EdgeModel>[
      // Faster but inaccessible stair route: lobby -> stairs-f1 (5) -> stairs-f2 (10) -> lab-202 (5) = 20m
      const EdgeModel(
        id: 'e-lobby-stairs',
        startNodeId: 'lobby',
        endNodeId: 'stairs-f1',
        distance: 5,
        bearing: 90,
        accessible: false,
        blocked: false,
      ),
      const EdgeModel(
        id: 'e-stairs-conn',
        startNodeId: 'stairs-f1',
        endNodeId: 'stairs-f2',
        distance: 10,
        bearing: 0,
        accessible: false,
        blocked: false,
        metadata: {'viaType': 'stairs'},
      ),
      const EdgeModel(
        id: 'e-stairs-lab',
        startNodeId: 'stairs-f2',
        endNodeId: 'lab-202',
        distance: 5,
        bearing: 90,
        accessible: true,
        blocked: false,
      ),
      // Accessible elevator route: lobby -> elev-f1 (15) -> elev-f2 (14) -> lab-202 (15) = 44m
      if (includeElevator) ...[
        const EdgeModel(
          id: 'e-lobby-elev',
          startNodeId: 'lobby',
          endNodeId: 'elev-f1',
          distance: 15,
          bearing: 0,
          accessible: true,
          blocked: false,
        ),
        EdgeModel(
          id: 'e-elev-conn',
          startNodeId: 'elev-f1',
          endNodeId: 'elev-f2',
          distance: 14,
          bearing: 0,
          accessible: true,
          blocked: elevatorBlocked,
          metadata: const {'viaType': 'elevator'},
        ),
        const EdgeModel(
          id: 'e-elev-lab',
          startNodeId: 'elev-f2',
          endNodeId: 'lab-202',
          distance: 15,
          bearing: 90,
          accessible: true,
          blocked: false,
        ),
      ],
      // Emergency exit corridor on F1
      const EdgeModel(
        id: 'e-lobby-exit',
        startNodeId: 'lobby',
        endNodeId: 'exit-f1',
        distance: 12,
        bearing: 90,
        accessible: true,
        blocked: false,
      ),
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

  Widget buildAppHarness({
    required SpatialController spatialController,
    NavigationPreferencesStorage? storage,
    void Function(ProviderContainer)? onContainerReady,
    Widget? home,
  }) {
    return ProviderScope(
      overrides: [
        spatialStateProvider.overrideWith((ref) => spatialController),
        if (storage != null)
          navigationPreferencesStorageProvider.overrideWithValue(storage),
      ],
      child: MaterialApp(
        home: home ??
            Consumer(
              builder: (context, ref, _) {
                onContainerReady?.call(ProviderScope.containerOf(context));
                return const NavigationScreen();
              },
            ),
      ),
    );
  }

  group('Phase 3: Accessibility-Aware Navigation Integration', () {
    testWidgets(
      '1 & 5. Accessible route selection and dynamic recalculation on active navigation',
      (tester) async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildMultiFloorAccessibilityDataset(),
          dataSource: 'test:access',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          buildAppHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        // Select Main Lobby -> Access Lab 202
        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Main Lobby (Ground Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Access Lab 202 (Second Floor)').last);
        await tester.pumpAndSettle();

        // Default routing chooses shorter 20m stair path
        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        var route = container.read(navigationProvider).currentRoute!;
        expect(route.success, isTrue);
        expect(route.totalDistance, equals(20.0));
        expect(route.floorTransitions.single.viaType, equals('stairs'));
        expect(find.text('Accessible Route'), findsNothing);

        // Toggle Accessible during active navigation -> auto-recalculates without pressing Find Route
        await tester.tap(find.widgetWithText(FilterChip, 'Accessible'));
        await tester.pumpAndSettle();

        route = container.read(navigationProvider).currentRoute!;
        final navState = container.read(navigationProvider);
        expect(navState.selectedStartNodeId, equals('lobby'));
        expect(navState.selectedDestinationNodeId, equals('lab-202'));
        expect(route.success, isTrue);
        expect(route.totalDistance, equals(44.0));
        expect(route.pathNodeIds, equals(['lobby', 'elev-f1', 'elev-f2', 'lab-202']));
        expect(route.floorTransitions.single.viaType, equals('elevator'));
        expect(find.text('Accessible Route'), findsOneWidget);
        expect(find.text('Ground Floor → Second Floor via Elevator'), findsOneWidget);
      },
    );

    testWidgets(
      '2 & 7. Stair avoidance chooses multi-floor elevator on vit_two_floors even when stair edges are marked accessible',
      (tester) async {
        // Construct dataset where stairs-only edge is marked accessible=true but faster than elevator
        const bld = BuildingModel(
          id: 'bld-stairs-vs-elev',
          name: 'Connector Hall',
          address: 'Campus',
          category: 'academic',
          latitude: 12.8,
          longitude: 80.1,
        );
        const f1 = FloorModel(id: 'f1', buildingId: 'bld-stairs-vs-elev', floorNumber: 1, name: 'F1');
        const f2 = FloorModel(id: 'f2', buildingId: 'bld-stairs-vs-elev', floorNumber: 2, name: 'F2');
        final dataset = IndoorDataset(
          building: bld,
          floor: f1,
          floors: const [f1, f2],
          nodes: const [
            NodeModel(id: 'n1', name: 'Entry', category: 'entrance', floorId: 'f1', x: 0, y: 0, accessible: true),
            NodeModel(id: 'st1', name: 'North Stairs', category: 'stairs', floorId: 'f1', x: 4, y: 0, accessible: true),
            NodeModel(id: 'el1', name: 'West Elevator', category: 'elevator', floorId: 'f1', x: 0, y: 12, accessible: true),
            NodeModel(id: 'st2', name: 'North Stairs Top', category: 'stairs', floorId: 'f2', x: 4, y: 0, accessible: true),
            NodeModel(id: 'el2', name: 'West Elevator Top', category: 'elevator', floorId: 'f2', x: 0, y: 12, accessible: true),
            NodeModel(id: 'n2', name: 'Room 201', category: 'room', floorId: 'f2', x: 10, y: 0, accessible: true),
          ],
          edges: const [
            EdgeModel(id: 'e1', startNodeId: 'n1', endNodeId: 'st1', distance: 4, bearing: 90, accessible: true, blocked: false),
            EdgeModel(id: 'e2', startNodeId: 'st1', endNodeId: 'st2', distance: 8, bearing: 0, accessible: true, blocked: false, metadata: {'viaType': 'stairs'}),
            EdgeModel(id: 'e3', startNodeId: 'st2', endNodeId: 'n2', distance: 6, bearing: 90, accessible: true, blocked: false),
            EdgeModel(id: 'e4', startNodeId: 'n1', endNodeId: 'el1', distance: 12, bearing: 0, accessible: true, blocked: false),
            EdgeModel(id: 'e5', startNodeId: 'el1', endNodeId: 'el2', distance: 12, bearing: 0, accessible: true, blocked: false, metadata: {'viaType': 'elevator'}),
            EdgeModel(id: 'e6', startNodeId: 'el2', endNodeId: 'n2', distance: 12, bearing: 90, accessible: true, blocked: false),
          ],
          semanticMetadata: const [],
        );

        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(dataset, dataSource: 'test:stairs_avoid');

        late ProviderContainer container;
        await tester.pumpWidget(
          buildAppHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Entry (F1)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Room 201 (F2)').last);
        await tester.pumpAndSettle();

        // Enable Avoid Stairs before computing route
        await tester.tap(find.widgetWithText(FilterChip, 'Avoid Stairs'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        final route = container.read(navigationProvider).currentRoute!;
        expect(route.success, isTrue);
        expect(route.totalDistance, equals(36.0));
        expect(route.floorTransitions.single.viaType, equals('elevator'));
        expect(find.text('No Stairs'), findsOneWidget);

        // Also verify vit_two_floors.json accessible + avoidStairs produces multi-floor elevator route
        spatialController.loadFromDataset(
          loadVitTwoFloorsDataset(),
          dataSource: 'test_fixture:vit_two_floors.json',
        );
        await container.read(navigationPreferencesProvider.notifier).setAccessible(true);
        await container.read(navigationProvider.notifier).calculateRouteFromBuilding(
          buildingGraph: spatialController.currentState.buildingGraph,
          buildingId: 'vit-ce',
          startNodeId: 'entrance',
          destinationNodeId: 'lab-201',
          preferences: container.read(navigationPreferencesProvider),
        );
        final vitRoute = container.read(navigationProvider).currentRoute!;
        expect(vitRoute.success, isTrue);
        expect(vitRoute.floorTransitions.single.viaType, equals('elevator'));
        expect(vitRoute.totalDistance, equals(69.0));
      },
    );

    testWidgets(
      '3. Blocked-edge avoidance detours cleanly and updates when toggled during active route',
      (tester) async {
        const bld = BuildingModel(
          id: 'bld-blocked',
          name: 'Blocked Test',
          address: 'Campus',
          category: 'academic',
          latitude: 12.8,
          longitude: 80.1,
        );
        const f1 = FloorModel(id: 'f1', buildingId: 'bld-blocked', floorNumber: 1, name: 'F1');
        final dataset = IndoorDataset(
          building: bld,
          floor: f1,
          floors: const [f1],
          nodes: const [
            NodeModel(id: 'a', name: 'Point A', category: 'entrance', floorId: 'f1', x: 0, y: 0, accessible: true),
            NodeModel(id: 'm', name: 'Midpoint', category: 'corridor', floorId: 'f1', x: 10, y: 10, accessible: true),
            NodeModel(id: 'b', name: 'Point B', category: 'room', floorId: 'f1', x: 10, y: 0, accessible: true),
          ],
          edges: const [
            EdgeModel(id: 'direct-blocked', startNodeId: 'a', endNodeId: 'b', distance: 10, bearing: 90, accessible: true, blocked: true),
            EdgeModel(id: 'detour-1', startNodeId: 'a', endNodeId: 'm', distance: 14, bearing: 45, accessible: true, blocked: false),
            EdgeModel(id: 'detour-2', startNodeId: 'm', endNodeId: 'b', distance: 10, bearing: 180, accessible: true, blocked: false),
          ],
          semanticMetadata: const [],
        );

        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(dataset, dataSource: 'test:blocked');

        late ProviderContainer container;
        await tester.pumpWidget(
          buildAppHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Point A').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Point B').last);
        await tester.pumpAndSettle();

        // Default avoidBlockedEdges = true -> takes 24m detour
        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        var route = container.read(navigationProvider).currentRoute!;
        expect(route.success, isTrue);
        expect(route.totalDistance, equals(24.0));
        expect(route.pathNodeIds, equals(['a', 'm', 'b']));
        expect(find.text('Detours Blocked'), findsOneWidget);

        // Toggle Avoid Blocked OFF -> uses direct blocked 10m edge
        await tester.tap(find.widgetWithText(FilterChip, 'Avoid Blocked'));
        await tester.pumpAndSettle();

        route = container.read(navigationProvider).currentRoute!;
        expect(route.success, isTrue);
        expect(route.totalDistance, equals(10.0));
        expect(route.pathNodeIds, equals(['a', 'b']));
        expect(find.text('Blocked Allowed'), findsOneWidget);
      },
    );

    testWidgets(
      '4a. SettingsScreen controls update NavigationPreferencesModel and survive navigation rebuilds',
      (tester) async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildMultiFloorAccessibilityDataset(),
          dataSource: 'test:settings',
        );
        final storage = InMemoryNavigationPreferencesStorage();

        late ProviderContainer container;
        await tester.pumpWidget(
          buildAppHarness(
            spatialController: spatialController,
            storage: storage,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ElevatedButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const SettingsScreen(),
                          ),
                        ),
                        child: const Text('Go Settings'),
                      ),
                      ElevatedButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const NavigationScreen(),
                          ),
                        ),
                        child: const Text('Go Nav'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open SettingsScreen and flip switches
        await tester.tap(find.text('Go Settings'));
        await tester.pumpAndSettle();

        container = ProviderScope.containerOf(
          tester.element(find.byType(SettingsScreen)),
        );

        await tester.tap(find.widgetWithText(SwitchListTile, 'Prefer Accessible Routes'));
        await tester.tap(find.widgetWithText(SwitchListTile, 'Avoid Stairs'));
        await tester.pumpAndSettle();

        // Pop SettingsScreen and verify state persisted in provider & storage
        Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
        await tester.pumpAndSettle();

        final persisted = container.read(navigationPreferencesProvider);
        expect(persisted.accessible, isTrue);
        expect(persisted.avoidStairs, isTrue);
        expect((await storage.load())?.accessible, isTrue);
        expect((await storage.load())?.avoidStairs, isTrue);

        // Open NavigationScreen -> switches and computed route reflect persisted settings
        await tester.tap(find.text('Go Nav'));
        await tester.pumpAndSettle();

        final accessChip = tester.widget<FilterChip>(
          find.widgetWithText(FilterChip, 'Accessible'),
        );
        final stairsChip = tester.widget<FilterChip>(
          find.widgetWithText(FilterChip, 'Avoid Stairs'),
        );
        expect(accessChip.selected, isTrue);
        expect(stairsChip.selected, isTrue);

        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Main Lobby (Ground Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Access Lab 202 (Second Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        expect(find.text('Accessible Route'), findsOneWidget);
        expect(find.text('No Stairs'), findsOneWidget);
        expect(
          container.read(navigationProvider).currentRoute!.floorTransitions.single.viaType,
          equals('elevator'),
        );
      },
    );

    test(
      '4b. JsonFileNavigationPreferencesStorage persists NavigationPreferencesModel across container restarts',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('mapless_prefs_test_');
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final prefsFile = File('${tempDir.path}${Platform.pathSeparator}prefs.json');

        final container1 = ProviderContainer(
          overrides: [
            navigationPreferencesStorageProvider.overrideWithValue(
              JsonFileNavigationPreferencesStorage(prefsFile),
            ),
          ],
        );
        await container1.read(navigationPreferencesProvider.notifier).updatePreferences(
              const NavigationPreferencesModel(
                accessible: true,
                avoidStairs: true,
                avoidBlockedEdges: false,
                emergencyMode: true,
              ),
            );
        container1.dispose();

        // Fresh ProviderContainer reads the saved JSON preferences synchronously on startup
        final container2 = ProviderContainer(
          overrides: [
            navigationPreferencesStorageProvider.overrideWithValue(
              JsonFileNavigationPreferencesStorage(prefsFile),
            ),
          ],
        );
        addTearDown(container2.dispose);

        final restored = container2.read(navigationPreferencesProvider);
        expect(restored.accessible, isTrue);
        expect(restored.avoidStairs, isTrue);
        expect(restored.avoidBlockedEdges, isFalse);
        expect(restored.emergencyMode, isTrue);
      },
    );

    testWidgets(
      '6. No route under strict accessibility constraints never falls back silently to stairs',
      (tester) async {
        final spatialController = SpatialController(autoInitialize: false);
        // Elevator edge is blocked, leaving only inaccessible stairs between floors
        spatialController.loadFromDataset(
          buildMultiFloorAccessibilityDataset(elevatorBlocked: true),
          dataSource: 'test:strict_no_route',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          buildAppHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Main Lobby (Ground Floor)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>).at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Access Lab 202 (Second Floor)').last);
        await tester.pumpAndSettle();

        // Non-accessible mode initially finds the 20m stair path
        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();
        expect(container.read(navigationProvider).currentRoute!.success, isTrue);

        // Enable Accessible + Avoid Stairs while active -> must return noRoute, never fall back to stairs!
        await tester.tap(find.widgetWithText(FilterChip, 'Accessible'));
        await tester.pumpAndSettle();

        final strictRoute = container.read(navigationProvider).currentRoute!;
        expect(strictRoute.success, isFalse);
        expect(strictRoute.routeStatus, equals(RouteStatus.noRoute));
        expect(find.text('No Route Available'), findsOneWidget);
        expect(find.textContaining('Active constraints: Accessible'), findsOneWidget);
        expect(find.textContaining('Distance:'), findsNothing);
        expect(find.textContaining('0.0m'), findsNothing);

        // Relaxing preference restores route using preserved start & destination
        await tester.tap(find.widgetWithText(FilterChip, 'Accessible'));
        await tester.pumpAndSettle();
        final restoredRoute = container.read(navigationProvider).currentRoute!;
        expect(restoredRoute.success, isTrue);
        expect(restoredRoute.totalDistance, equals(20.0));
      },
    );

    testWidgets(
      '8. Building switching clears stale route without losing user preferences',
      (tester) async {
        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          loadVitTwoFloorsDataset(),
          dataSource: 'test_fixture:vit_two_floors.json',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          buildAppHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        // Turn on Accessible + Avoid Stairs and compute route on vit-ce
        await tester.tap(find.widgetWithText(FilterChip, 'Accessible'));
        await tester.tap(find.widgetWithText(FilterChip, 'Avoid Stairs'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();
        expect(container.read(navigationProvider).currentRoute?.success, isTrue);

        // Switch building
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

        // Route cleared, preferences preserved across both providers!
        final navState = container.read(navigationProvider);
        final prefs = container.read(navigationPreferencesProvider);
        expect(navState.currentRoute, isNull);
        expect(navState.routeBuildingId, isNull);
        expect(prefs.accessible, isTrue);
        expect(prefs.avoidStairs, isTrue);
        expect(navState.activePreferences.accessible, isTrue);
        expect(navState.activePreferences.avoidStairs, isTrue);

        // Recomputing on new building automatically honors preserved preferences
        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();
        expect(container.read(navigationProvider).activePreferences.accessible, isTrue);
        expect(container.read(navigationProvider).activePreferences.avoidStairs, isTrue);
      },
    );

    testWidgets(
      '9. Responsive & Emergency mode check at 360x800 without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final spatialController = SpatialController(autoInitialize: false);
        spatialController.loadFromDataset(
          buildMultiFloorAccessibilityDataset(),
          dataSource: 'test:emergency_responsive',
        );

        late ProviderContainer container;
        await tester.pumpWidget(
          buildAppHarness(
            spatialController: spatialController,
            onContainerReady: (c) => container = c,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(FilterChip, 'Accessible'));
        final emergencyChip = find.widgetWithText(FilterChip, 'Emergency');
        await tester.ensureVisible(emergencyChip);
        await tester.pumpAndSettle();
        await tester.tap(emergencyChip);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Find Route'));
        await tester.pumpAndSettle();

        final route = container.read(navigationProvider).currentRoute!;
        expect(route.success, isTrue);
        expect(route.pathNodeIds.last, equals('exit-f1'));
        expect(find.text('Emergency Exit Route'), findsOneWidget);
        expect(find.text('Accessible Route'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
