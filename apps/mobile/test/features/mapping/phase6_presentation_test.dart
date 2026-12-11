import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapless_ai/core/models/building_model.dart';
import 'package:mapless_ai/core/models/edge_model.dart';
import 'package:mapless_ai/core/models/floor_model.dart';
import 'package:mapless_ai/core/models/node_model.dart';
import 'package:mapless_ai/core/state/auth_state.dart';
import 'package:mapless_ai/core/state/spatial_state.dart';
import 'package:mapless_ai/features/auth/repositories/auth_repository.dart';
import 'package:mapless_ai/features/auth/services/auth_token_storage.dart';
import 'package:mapless_ai/features/mapping/domain/map_draft_model.dart';
import 'package:mapless_ai/features/mapping/domain/map_validation_service.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/creator_preview_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/creator_publish_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/home_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/navigation_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/profile_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/version_history_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/widgets/indoor_canvas.dart';
import 'package:mapless_ai/features/mapping/services/mock_creator_mapping_repository.dart';
import 'package:mapless_ai/features/mapping/state/creator_controller.dart';
import 'package:mapless_ai/features/navigation/state/navigation_controller.dart';
import 'package:mapless_ai/features/versioning/domain/version_snapshot.dart';
import 'package:mapless_ai/features/versioning/services/versioning_service.dart';
import 'package:mapless_ai/features/versioning/state/versioning_controller.dart';

class _TestAuthController extends AuthController {
  _TestAuthController(AuthState initial)
      : super(
          repository: InMemoryAuthRepository(),
          tokenStorage: InMemoryAuthTokenStorage(),
        ) {
    state = initial;
  }
}

class _SpySpatialController extends SpatialController {
  int loadBuildingsCallCount = 0;

  _SpySpatialController(SpatialState initialState)
      : super(autoInitialize: false, initialState: initialState);

  @override
  Future<void> loadBuildingsFromBackend({bool selectFirstIfEmpty = true}) async {
    loadBuildingsCallCount++;
  }
}

class _FakeVersioningService implements IVersioningService {
  List<VersionSnapshot> snapshots;

  _FakeVersioningService(this.snapshots);

  @override
  Future<VersionSnapshot> createVersion(
    String buildingId,
    Map<String, dynamic> snapshotData,
    String changeSummary,
    String createdBy,
  ) async {
    throw UnimplementedError();
  }

  @override
  Future<List<VersionSnapshot>> getVersionHistory(String buildingId) async {
    return snapshots;
  }

  @override
  Future<Map<String, dynamic>> compareVersions(
    String buildingId,
    int baseVersion,
    int targetVersion,
  ) async {
    return {'diff': {}};
  }

  @override
  Future<bool> rollbackVersion(
    String buildingId,
    int targetVersion,
    String restoredBy,
  ) async {
    return true;
  }
}

class _TestVersioningController extends VersioningController {
  final List<String> deletedVersionIds = [];

  _TestVersioningController({
    required super.service,
    required super.ref,
    required VersioningState initial,
  }) {
    state = initial;
  }

  @override
  Future<void> fetchHistory(String buildingId) async {}

  @override
  Future<bool> deleteVersion(String buildingId, String versionId) async {
    deletedVersionIds.add(versionId);
    state = state.copyWith(
      history: state.history.where((v) => v.id != versionId).toList(),
      statusMessage: 'Version removed from history',
    );
    return true;
  }
}

void main() {
  const creatorUser = AppUser(
    id: 'u-creator',
    name: 'Test Creator',
    email: 'creator@mapless.ai',
    role: UserRole.creator,
  );
  const visitorUser = AppUser(
    id: 'u-visitor',
    name: 'Test Visitor',
    email: 'visitor@mapless.ai',
    role: UserRole.visitor,
  );

  const testBuilding = BuildingModel(
    id: 'bld-p6',
    name: 'Real Campus Hall',
    address: '1 University Way',
    category: 'academic',
    latitude: 18.5,
    longitude: 73.8,
  );
  const floor1 = FloorModel(
    id: 'flr-p6-1',
    buildingId: 'bld-p6',
    floorNumber: 1,
    name: 'Floor 1',
    elevation: 0,
  );
  const n1 = NodeModel(
    id: 'n-p6-1',
    name: 'Entrance',
    category: 'entrance',
    floorId: 'flr-p6-1',
    x: 0,
    y: 0,
    accessible: true,
  );
  const n2 = NodeModel(
    id: 'n-p6-2',
    name: 'Library',
    category: 'room',
    floorId: 'flr-p6-1',
    x: 10,
    y: 0,
    accessible: true,
  );
  const e1 = EdgeModel(
    id: 'e-p6-1',
    startNodeId: 'n-p6-1',
    endNodeId: 'n-p6-2',
    distance: 10,
    bearing: 90,
    accessible: true,
    blocked: false,
  );

  group('Phase 6 Presentation & Workflow Tests', () {
    test('AuthController workspace switcher allows Creator but blocks Visitor', () {
      final creatorAuth = _TestAuthController(
        const AuthState(
          status: AuthStatus.authenticated,
          user: creatorUser,
          accessToken: 'tok',
        ),
      );
      expect(creatorAuth.state.isCreatorWorkspace, isTrue);
      creatorAuth.setWorkspaceMode(WorkspaceMode.visitor);
      expect(creatorAuth.state.isCreatorWorkspace, isFalse);
      expect(creatorAuth.state.user?.role, UserRole.creator);

      final visitorAuth = _TestAuthController(
        const AuthState(
          status: AuthStatus.authenticated,
          user: visitorUser,
          accessToken: 'tok',
        ),
      );
      expect(visitorAuth.state.isCreatorWorkspace, isFalse);
      visitorAuth.setWorkspaceMode(WorkspaceMode.creator);
      expect(visitorAuth.state.isCreatorWorkspace, isFalse);
    });

    testWidgets('ProfileScreen shows Workspace Mode switcher only for Creator/Admin', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('profile-creator'),
          overrides: [
            authProvider.overrideWith(
              (ref) => _TestAuthController(
                const AuthState(
                  status: AuthStatus.authenticated,
                  user: creatorUser,
                  accessToken: 'tok',
                ),
              ),
            ),
          ],
          child: const MaterialApp(home: ProfileScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Workspace Mode'), findsOneWidget);
      expect(find.text('Visitor Mode'), findsOneWidget);

      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('profile-visitor'),
          overrides: [
            authProvider.overrideWith(
              (ref) => _TestAuthController(
                const AuthState(
                  status: AuthStatus.authenticated,
                  user: visitorUser,
                  accessToken: 'tok',
                ),
              ),
            ),
          ],
          child: const MaterialApp(home: ProfileScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Workspace Mode'), findsNothing);
    });

    testWidgets('HomeScreen removes mock data and renders empty, loading, error+retry, and real backend states', (tester) async {
      // 1. Empty state (no hardcoded Academic Block 1 or 7 Nodes / 6 Edges)
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('home-empty'),
          overrides: [
            authProvider.overrideWith(
              (ref) => _TestAuthController(
                const AuthState(
                  status: AuthStatus.authenticated,
                  user: creatorUser,
                  accessToken: 'tok',
                ),
              ),
            ),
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
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Academic Block 1 (AB-1)'), findsNothing);
      expect(find.textContaining('7 Nodes'), findsNothing);
      expect(find.text('No buildings loaded yet'), findsOneWidget);

      // 2. Loading state
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('home-loading'),
          overrides: [
            authProvider.overrideWith(
              (ref) => _TestAuthController(
                const AuthState(
                  status: AuthStatus.authenticated,
                  user: creatorUser,
                  accessToken: 'tok',
                ),
              ),
            ),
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
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pump();
      expect(find.text('Loading buildings...'), findsOneWidget);

      // 3. Backend failure state + Retry triggers loadBuildingsFromBackend
      final spySpatial = _SpySpatialController(
        const SpatialState(
          availableBuildings: [],
          dataSource: 'backend_error',
          errorMessage: 'Connection refused',
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('home-error'),
          overrides: [
            authProvider.overrideWith(
              (ref) => _TestAuthController(
                const AuthState(
                  status: AuthStatus.authenticated,
                  user: creatorUser,
                  accessToken: 'tok',
                ),
              ),
            ),
            spatialStateProvider.overrideWith((ref) => spySpatial),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Backend unavailable'), findsOneWidget);
      expect(find.text('Connection refused'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(spySpatial.loadBuildingsCallCount, 1);

      // 4. Real loaded building state
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('home-loaded'),
          overrides: [
            authProvider.overrideWith(
              (ref) => _TestAuthController(
                const AuthState(
                  status: AuthStatus.authenticated,
                  user: creatorUser,
                  accessToken: 'tok',
                ),
              ),
            ),
            spatialStateProvider.overrideWith(
              (ref) => SpatialController(
                autoInitialize: false,
                initialState: const SpatialState(
                  availableBuildings: [testBuilding],
                  selectedBuilding: testBuilding,
                  availableFloors: [floor1],
                  selectedFloor: floor1,
                  buildingNodes: [n1, n2],
                  buildingEdges: [e1],
                  dataSource: 'backend:bld-p6',
                ),
              ),
            ),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Real Campus Hall'), findsOneWidget);
      expect(find.textContaining('2 Nodes • 1 Edges'), findsOneWidget);
    });

    testWidgets('VersionHistoryScreen protects active version and soft-deletes older versions for Creator', (tester) async {
      final v2 = VersionSnapshot(
        id: 'ver-2',
        buildingId: 'bld-p6',
        versionNumber: 2,
        versionTag: 'v2.0.0',
        changeSummary: 'Added Library',
        createdBy: 'Creator',
        createdAt: DateTime(2026, 2, 1),
        graphSnapshot: const {},
      );
      final v1 = VersionSnapshot(
        id: 'ver-1',
        buildingId: 'bld-p6',
        versionNumber: 1,
        versionTag: 'v1.0.0',
        changeSummary: 'Initial entrance',
        createdBy: 'Creator',
        createdAt: DateTime(2026, 1, 1),
        graphSnapshot: const {},
      );

      late _TestVersioningController verCtrl;
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('version-history-creator'),
          overrides: [
            authProvider.overrideWith(
              (ref) => _TestAuthController(
                const AuthState(
                  status: AuthStatus.authenticated,
                  user: creatorUser,
                  accessToken: 'tok',
                ),
              ),
            ),
            spatialStateProvider.overrideWith(
              (ref) => SpatialController(
                autoInitialize: false,
                initialState: const SpatialState(selectedBuilding: testBuilding),
              ),
            ),
            versioningProvider.overrideWith((ref) {
              verCtrl = _TestVersioningController(
                service: _FakeVersioningService([v2, v1]),
                ref: ref,
                initial: VersioningState(history: [v2, v1]),
              );
              return verCtrl;
            }),
          ],
          child: const MaterialApp(home: VersionHistoryScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ACTIVE'), findsOneWidget);
      final deleteButtons = tester.widgetList<IconButton>(
        find.widgetWithIcon(IconButton, Icons.delete_outline),
      ).toList();
      expect(deleteButtons.length, 2);
      // Latest v2 is disabled; older v1 is enabled
      expect(deleteButtons[0].onPressed, isNull);
      expect(deleteButtons[1].onPressed, isNotNull);

      await tester.tap(find.widgetWithIcon(IconButton, Icons.delete_outline).last);
      await tester.pumpAndSettle();
      expect(find.text('Delete Version v1?'), findsOneWidget);

      await tester.tap(find.text('Delete Version'));
      await tester.pumpAndSettle();
      expect(verCtrl.deletedVersionIds, ['ver-1']);
      expect(find.text('v1.0.0'), findsNothing);
    });

    testWidgets('NavigationScreen supports map tap node selection and hides stale cancelled banner', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('navigation-p6'),
          overrides: [
            spatialStateProvider.overrideWith(
              (ref) => SpatialController(
                autoInitialize: false,
                initialState: const SpatialState(
                  availableBuildings: [testBuilding],
                  selectedBuilding: testBuilding,
                  availableFloors: [floor1],
                  selectedFloor: floor1,
                  buildingNodes: [n1, n2],
                  buildingEdges: [e1],
                ),
              ),
            ),
            navigationProvider.overrideWith((ref) {
              final ctrl = NavigationController();
              ctrl.clearRoute(); // leaves NavigationLifecycleStatus.cancelled
              return ctrl;
            }),
          ],
          child: const MaterialApp(home: NavigationScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Should NOT show Navigation cancelled on initial open
      expect(find.text('Navigation cancelled'), findsNothing);
      expect(find.text('Tap map:'), findsOneWidget);
      expect(find.text('Set Start'), findsOneWidget);
      expect(find.text('Set Destination'), findsOneWidget);

      // Verify IndoorCanvas has onNodeTapped wired and updates destination
      final canvas = tester.widget<IndoorCanvas>(find.byType(IndoorCanvas));
      expect(canvas.onNodeTapped, isNotNull);
      canvas.onNodeTapped!(n2);
      await tester.pumpAndSettle();
      expect(find.text('Navigation cancelled'), findsNothing);
    });

    testWidgets('CreatorPreviewScreen and CreatorPublishScreen render without overflow at 360, 393, and 412 widths and separate states clearly', (tester) async {
      final failedDraft = MapDraft(
        id: 'draft-1797015676483',
        building: testBuilding,
        floor: floor1,
        nodes: const [n1, n2],
        edges: const [e1],
        lifecycleState: MapLifecycleState.failed,
        failureReason: 'AppException(code: BUILDING_NOT_FOUND, message: Building not found)',
        lastUpdated: DateTime(2026, 12, 12),
      );

      for (final width in [360.0, 393.0, 412.0]) {
        await tester.binding.setSurfaceSize(Size(width, 800));

        final previewErrors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) => previewErrors.add(details);

        try {
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey('preview-$width'),
              overrides: [
                creatorUseMockProvider.overrideWith((ref) => false),
                authProvider.overrideWith(
                  (ref) => _TestAuthController(
                    const AuthState(
                      status: AuthStatus.authenticated,
                      user: creatorUser,
                      accessToken: 'tok',
                    ),
                  ),
                ),
                creatorProvider.overrideWith((ref) {
                  final ctrl = CreatorController(
                    repository: MockCreatorMappingRepository(),
                    ref: ref,
                  );
                  ctrl.state = CreatorState(
                    activeDraft: failedDraft,
                    validationResult: const ValidationResult(
                      isValid: true,
                      issues: [],
                    ),
                  );
                  return ctrl;
                }),
              ],
              child: const MaterialApp(home: CreatorPreviewScreen()),
            ),
          );
          await tester.pumpAndSettle();
          expect(previewErrors, isEmpty, reason: 'CreatorPreviewScreen overflowed at width $width');
          expect(find.text('Persistence: Live Backend API (PostgreSQL on Publish)'), findsOneWidget);

          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey('publish-$width'),
              overrides: [
                creatorUseMockProvider.overrideWith((ref) => false),
                authProvider.overrideWith(
                  (ref) => _TestAuthController(
                    const AuthState(
                      status: AuthStatus.authenticated,
                      user: creatorUser,
                      accessToken: 'tok',
                    ),
                  ),
                ),
                creatorProvider.overrideWith((ref) {
                  final ctrl = CreatorController(
                    repository: MockCreatorMappingRepository(),
                    ref: ref,
                  );
                  ctrl.state = CreatorState(
                    activeDraft: failedDraft,
                    errorMessage: failedDraft.failureReason,
                    validationResult: const ValidationResult(
                      isValid: true,
                      issues: [],
                    ),
                  );
                  return ctrl;
                }),
              ],
              child: const MaterialApp(home: CreatorPublishScreen()),
            ),
          );
          await tester.pumpAndSettle();
          expect(previewErrors, isEmpty, reason: 'CreatorPublishScreen overflowed at width $width');
          expect(find.text('Graph: Passed'), findsOneWidget);
          expect(find.text('Persistence: Failed'), findsOneWidget);
          expect(find.text('Publication: Failed'), findsOneWidget);
          expect(find.text('Live Backend Persistence (PostgreSQL)'), findsOneWidget);
        } finally {
          FlutterError.onError = prevOnError;
          await tester.binding.setSurfaceSize(null);
        }
      }
    });
  });
}
