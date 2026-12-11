import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapless_ai/core/models/building_model.dart';
import 'package:mapless_ai/core/models/edge_model.dart';
import 'package:mapless_ai/core/models/floor_model.dart';
import 'package:mapless_ai/core/models/navigation_response_model.dart';
import 'package:mapless_ai/core/models/node_model.dart';
import 'package:mapless_ai/core/state/spatial_state.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/buildings_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/map_view_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/visitor_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/widgets/indoor_canvas.dart';
import 'package:mapless_ai/features/navigation/state/navigation_controller.dart';

void main() {
  const testBuilding = BuildingModel(
    id: 'bld-v5',
    name: 'Visitor Test Hall',
    address: '100 Campus Rd',
    category: 'academic',
    latitude: 12.84,
    longitude: 80.15,
  );

  const floor1 = FloorModel(
    id: 'flr-v5-1',
    buildingId: 'bld-v5',
    floorNumber: 1,
    name: 'Ground Floor',
    elevation: 0.0,
  );

  const floor2 = FloorModel(
    id: 'flr-v5-2',
    buildingId: 'bld-v5',
    floorNumber: 2,
    name: 'Second Floor',
    elevation: 4.0,
  );

  const n1 = NodeModel(
    id: 'n-v5-1',
    name: 'Main Entrance',
    category: 'entrance',
    floorId: 'flr-v5-1',
    x: 0,
    y: 0,
    accessible: true,
  );

  const n2 = NodeModel(
    id: 'n-v5-2',
    name: 'Robotics Lab',
    category: 'room',
    floorId: 'flr-v5-2',
    x: 20,
    y: 10,
    accessible: true,
  );

  const e1 = EdgeModel(
    id: 'e-v5-1',
    startNodeId: 'n-v5-1',
    endNodeId: 'n-v5-2',
    distance: 20,
    bearing: 90,
    accessible: true,
    blocked: false,
  );

  group('Phase 5 Visitor Experience Widget Tests', () {
    testWidgets('BuildingsScreen renders loading, empty, and backend-unavailable error states', (tester) async {
      // 1. Backend error state
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('buildings-error'),
          overrides: [
            spatialStateProvider.overrideWith(
              (ref) => SpatialController(
                autoInitialize: false,
                initialState: const SpatialState(
                  availableBuildings: [],
                  dataSource: 'backend_error',
                  errorMessage: 'Unable to reach server',
                ),
              ),
            ),
          ],
          child: const MaterialApp(home: BuildingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Backend Unavailable'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Use Offline Demo Map'), findsOneWidget);

      // 2. Empty published buildings state (fresh ProviderScope via ValueKey)
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('buildings-empty'),
          overrides: [
            spatialStateProvider.overrideWith(
              (ref) => SpatialController(
                autoInitialize: false,
                initialState: const SpatialState(
                  availableBuildings: [],
                  dataSource: 'backend:empty',
                ),
              ),
            ),
          ],
          child: const MaterialApp(home: BuildingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No Published Buildings Yet'), findsOneWidget);
      expect(find.text('Refresh Buildings'), findsOneWidget);

      // 3. Loading state (fresh ProviderScope via ValueKey)
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('buildings-loading'),
          overrides: [
            spatialStateProvider.overrideWith(
              (ref) => SpatialController(
                autoInitialize: false,
                initialState: const SpatialState(
                  isLoading: true,
                  availableBuildings: [],
                ),
              ),
            ),
          ],
          child: const MaterialApp(home: BuildingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Loading buildings from server...'), findsOneWidget);
    });

    testWidgets('VisitorScreen searches across all floors, filters by category, handles empty search, and sets destination', (tester) async {
      final container = ProviderContainer(
        overrides: [
          spatialStateProvider.overrideWith(
            (ref) => SpatialController(
              autoInitialize: false,
              initialState: const SpatialState(
                selectedBuilding: testBuilding,
                selectedFloor: floor1,
                availableBuildings: [testBuilding],
                availableFloors: [floor1, floor2],
                availableNodes: [n1],
                buildingNodes: [n1, n2],
                buildingEdges: [e1],
                dataSource: 'backend:bld-v5',
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: VisitorScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Both floor 1 and floor 2 destinations are searchable
      expect(find.text('Robotics Lab'), findsOneWidget);
      expect(find.text('room • Second Floor'), findsOneWidget);

      // Filter by keyword across floors
      await tester.enterText(find.byType(TextField), 'Robotics');
      await tester.pumpAndSettle();
      final roboticsFinder = find.text('Robotics Lab');
      expect(roboticsFinder, findsOneWidget);

      // Scroll into view inside the 800x600 viewport before tapping
      await tester.ensureVisible(roboticsFinder);
      await tester.pumpAndSettle();
      await tester.tap(roboticsFinder);
      await tester.pumpAndSettle();
      expect(container.read(spatialStateProvider).selectedDestination?.id, 'n-v5-2');
      expect(container.read(navigationProvider).selectedDestinationNodeId, 'n-v5-2');

      // Empty search state
      await tester.enterText(find.byType(TextField), 'NonexistentRoomXYZ');
      await tester.pumpAndSettle();
      expect(find.text('No destinations match your search.'), findsOneWidget);

      // Clear search & filter by category chip
      final clearBtn = find.text('Clear');
      await tester.ensureVisible(clearBtn);
      await tester.pumpAndSettle();
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();
      final roomChip = find.widgetWithText(ChoiceChip, 'room');
      await tester.ensureVisible(roomChip);
      await tester.pumpAndSettle();
      await tester.tap(roomChip);
      await tester.pumpAndSettle();
      expect(find.text('Robotics Lab'), findsOneWidget);
    });

    testWidgets('MapViewScreen highlights active floor route nodes and shows empty floor state when floor has no nodes', (tester) async {
      // 1. Active route highlighting on floor 1 only
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('map-route-active'),
          overrides: [
            spatialStateProvider.overrideWith(
              (ref) => SpatialController(
                autoInitialize: false,
                initialState: const SpatialState(
                  selectedBuilding: testBuilding,
                  selectedFloor: floor1,
                  availableBuildings: [testBuilding],
                  availableFloors: [floor1, floor2],
                  availableNodes: [n1],
                  buildingNodes: [n1, n2],
                  buildingEdges: [e1],
                  dataSource: 'backend:bld-v5',
                ),
              ),
            ),
            navigationProvider.overrideWith(
              (ref) => NavigationController()
                ..state = const NavigationState(
                  currentRoute: NavigationResponseModel(
                    success: true,
                    pathNodeIds: ['n-v5-1', 'n-v5-2'],
                    edgeIds: ['e-v5-1'],
                    totalDistance: 20.0,
                    estimatedTimeSeconds: 15.0,
                    turnInstructions: [],
                  ),
                ),
            ),
          ],
          child: const MaterialApp(home: MapViewScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Active Route • 20.0 m'), findsOneWidget);
      final canvas = tester.widget<IndoorCanvas>(find.byType(IndoorCanvas));
      expect(canvas.highlightedPathNodeIds, equals(['n-v5-1']));

      // 2. Empty floor state (fresh ProviderScope via ValueKey)
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('map-empty-floor'),
          overrides: [
            spatialStateProvider.overrideWith(
              (ref) => SpatialController(
                autoInitialize: false,
                initialState: const SpatialState(
                  selectedBuilding: testBuilding,
                  selectedFloor: floor1,
                  availableBuildings: [testBuilding],
                  availableFloors: [floor1],
                  availableNodes: [],
                  dataSource: 'backend:bld-v5',
                ),
              ),
            ),
          ],
          child: const MaterialApp(home: MapViewScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No Mapped Locations on This Floor'), findsOneWidget);
    });
  });
}
