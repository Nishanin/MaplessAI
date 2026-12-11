import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapless_ai/core/errors/exceptions.dart';
import 'package:mapless_ai/core/models/ai_query_model.dart';
import 'package:mapless_ai/core/models/ai_response_model.dart';
import 'package:mapless_ai/core/models/building_model.dart';
import 'package:mapless_ai/core/models/edge_model.dart';
import 'package:mapless_ai/core/models/floor_model.dart';
import 'package:mapless_ai/core/models/node_model.dart';
import 'package:mapless_ai/core/routing/app_router.dart';
import 'package:mapless_ai/core/state/auth_state.dart';
import 'package:mapless_ai/core/state/spatial_state.dart';
import 'package:mapless_ai/features/ai/domain/semantic_knowledge_graph.dart';
import 'package:mapless_ai/features/ai/services/slm_query_service.dart';
import 'package:mapless_ai/features/ai/state/ai_controller.dart';
import 'package:mapless_ai/features/auth/repositories/auth_repository.dart';
import 'package:mapless_ai/features/auth/services/auth_token_storage.dart';
import 'package:mapless_ai/features/mapping/domain/creator_mapping_repository.dart';
import 'package:mapless_ai/features/mapping/domain/map_draft_model.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/ai_chat_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/buildings_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/screens/qr_scan_screen.dart';
import 'package:mapless_ai/features/mapping/presentation/widgets/qr_share_sheet.dart';
import 'package:mapless_ai/features/mapping/services/visitor_map_repository.dart';
import 'package:mapless_ai/features/mapping/state/creator_controller.dart';
import 'package:qr_flutter/qr_flutter.dart';

class _FakeVisitorMapRepository implements VisitorMapRepository {
  List<BuildingModel> buildings;
  PublicMapResolution? publicResolution;
  Exception? publicError;

  _FakeVisitorMapRepository({
    this.buildings = const [],
    this.publicResolution,
  });

  @override
  Future<List<BuildingModel>> fetchBuildings() async => buildings;

  @override
  Future<VisitorBuildingGraph> fetchBuildingGraph(
    String buildingId, {
    BuildingModel? fallbackBuilding,
  }) async {
    final b = fallbackBuilding ??
        buildings.firstWhere(
          (item) => item.id == buildingId,
          orElse: () => BuildingModel(
            id: buildingId,
            name: 'Building $buildingId',
            category: 'Campus',
            address: 'Campus',
            latitude: 0.0,
            longitude: 0.0,
            isPublished: true,
          ),
        );
    final floorId = '$buildingId-flr-1';
    return VisitorBuildingGraph(
      building: b,
      floors: [
        FloorModel(
          id: floorId,
          buildingId: buildingId,
          floorNumber: 1,
          name: 'Ground Floor',
          elevation: 0,
        ),
      ],
      nodes: [
        NodeModel(
          id: '$buildingId-n1',
          name: 'Lobby',
          category: 'entrance',
          floorId: floorId,
          x: 0,
          y: 0,
          accessible: true,
        ),
        NodeModel(
          id: '$buildingId-n2',
          name: 'Room 101',
          category: 'room',
          floorId: floorId,
          x: 10,
          y: 0,
          accessible: true,
        ),
      ],
      edges: [
        EdgeModel(
          id: '$buildingId-e1',
          startNodeId: '$buildingId-n1',
          endNodeId: '$buildingId-n2',
          distance: 10,
          bearing: 90,
          accessible: true,
          blocked: false,
        ),
      ],
    );
  }

  @override
  Future<PublicMapResolution> resolvePublicMap(String publicMapId) async {
    if (publicError != null) throw publicError!;
    if (publicResolution != null) return publicResolution!;
    throw const NetworkException('Public map not found', statusCode: 404);
  }
}

class _FakeSlmQueryService implements ISlmQueryService {
  String? lastBuildingId;
  String? lastFloorId;

  @override
  Future<AiResponseModel> processQuery(
    AiQueryModel query,
    SemanticKnowledgeGraph knowledgeGraph,
  ) async {
    lastBuildingId = query.buildingId;
    lastFloorId = query.userContext?.currentFloorId;
    return AiResponseModel(
      intent: 'FIND_LOCATION',
      entities: const [],
      constraints: const {},
      targetNodeId: null,
      confidence: 0.95,
      responseMessage: 'Found Lobby in ${query.buildingId}',
    );
  }
}

class _FakeCreatorRepository implements ICreatorMappingRepository {
  bool shouldFail = false;
  bool unpublishCalled = false;
  bool deleteFloorCalled = false;
  bool deleteBuildingCalled = false;
  bool generateQrCalled = false;
  bool revokeQrCalled = false;

  final BuildingModel building = const BuildingModel(
    id: 'bld-100',
    name: 'Science Block',
    category: 'Academic',
    address: 'North Campus',
    latitude: 0.0,
    longitude: 0.0,
    isPublished: true,
    publicMapId: 'map-sci100',
    qrEnabled: true,
  );

  @override
  Future<List<MapDraft>> getDrafts() async => const [];

  @override
  Future<List<MapDraft>> getPublishedMaps() async => const [];

  @override
  Future<MapDraft?> getDraftById(String draftId) async => null;

  @override
  Future<MapDraft> saveDraft(MapDraft draft) async => draft;

  @override
  Future<void> deleteDraft(String draftId) async {}

  @override
  Future<PublishResult> publishMap(
    MapDraft draft, {
    bool simulateFailure = false,
  }) async =>
      PublishResult.success(draft: draft, isMock: true, message: 'ok');

  @override
  Future<BuildingModel> unpublishBuilding(String buildingId) async {
    unpublishCalled = true;
    if (shouldFail) throw const NetworkException('Unpublish failed');
    return building.copyWith(isPublished: false, qrEnabled: false);
  }

  @override
  Future<void> deleteFloor(String buildingId, String floorId) async {
    deleteFloorCalled = true;
    if (shouldFail) throw const NetworkException('Delete floor failed');
  }

  @override
  Future<void> deleteBuilding(String buildingId) async {
    deleteBuildingCalled = true;
    if (shouldFail) throw const NetworkException('Delete building failed');
  }

  @override
  Future<BuildingQrInfo> generateBuildingQr(
    String buildingId, {
    String? floorId,
    bool regenerate = false,
  }) async {
    generateQrCalled = true;
    if (shouldFail) throw const NetworkException('Generate QR failed');
    return BuildingQrInfo(
      buildingId: buildingId,
      publicMapId: 'map-sci100',
      qrEnabled: true,
      qrFloorId: floorId,
      shareUrl: 'http://10.215.58.176:3000/map/map-sci100',
      deepLink: 'mapless://map/map-sci100',
      building: building,
    );
  }

  @override
  Future<BuildingModel> revokeBuildingQr(String buildingId) async {
    revokeQrCalled = true;
    if (shouldFail) throw const NetworkException('Revoke QR failed');
    return building.copyWith(qrEnabled: false);
  }
}

AuthController _buildTestAuthController(AuthState initial) {
  final controller = AuthController(
    repository: InMemoryAuthRepository(),
    tokenStorage: InMemoryAuthTokenStorage(),
  );
  controller.state = initial;
  return controller;
}

void main() {
  const b1 = BuildingModel(
    id: 'bld-alpha',
    name: 'Alpha Hall',
    category: 'Academic',
    address: 'East Wing',
    latitude: 0.0,
    longitude: 0.0,
    isPublished: true,
    publicMapId: 'map-alpha1',
    qrEnabled: true,
  );
  const b2 = BuildingModel(
    id: 'bld-beta',
    name: 'Beta Lab',
    category: 'Research',
    address: 'West Wing',
    latitude: 0.0,
    longitude: 0.0,
    isPublished: true,
    publicMapId: 'map-beta2',
    qrEnabled: true,
  );

  group('Phase 10 Final Readiness Tests', () {
    test('extractPublicMapId parses valid URLs/IDs and rejects malformed ones', () {
      expect(
        ApiVisitorMapRepository.extractPublicMapId(
          'http://10.215.58.176:3000/map/map-abc123',
        ),
        'map-abc123',
      );
      expect(
        ApiVisitorMapRepository.extractPublicMapId(
          'https://mapless.local/api/v1/public/maps/map-xyz789',
        ),
        'map-xyz789',
      );
      expect(
        ApiVisitorMapRepository.extractPublicMapId('mapless://map/map-deep01'),
        'map-deep01',
      );
      expect(
        ApiVisitorMapRepository.extractPublicMapId('map-raw99'),
        'map-raw99',
      );

      expect(ApiVisitorMapRepository.extractPublicMapId(''), isNull);
      expect(
        ApiVisitorMapRepository.extractPublicMapId('https://google.com/search?q=map'),
        isNull,
      );
      expect(
        ApiVisitorMapRepository.extractPublicMapId('http://10.215.58.176:3000/'),
        isNull,
      );
      expect(
        ApiVisitorMapRepository.extractPublicMapId('invalid id with spaces'),
        isNull,
      );
    });

    test('SpatialController.loadPublicMap loads resolved building and handles errors', () async {
      final repo = _FakeVisitorMapRepository(
        publicResolution: const PublicMapResolution(
          publicMapId: 'map-alpha1',
          building: b1,
          floors: [
            FloorModel(
              id: 'flr-1',
              buildingId: 'bld-alpha',
              floorNumber: 1,
              name: 'Ground Floor',
              elevation: 0,
            ),
            FloorModel(
              id: 'flr-2',
              buildingId: 'bld-alpha',
              floorNumber: 2,
              name: 'Second Floor',
              elevation: 3.5,
            ),
          ],
          defaultFloorId: 'flr-2',
          nodes: [
            NodeModel(
              id: 'n1',
              name: 'Stairs',
              category: 'stairs',
              floorId: 'flr-1',
              x: 0,
              y: 0,
              accessible: true,
            ),
            NodeModel(
              id: 'n2',
              name: 'Lab 201',
              category: 'room',
              floorId: 'flr-2',
              x: 5,
              y: 5,
              accessible: true,
            ),
          ],
          edges: [
            EdgeModel(
              id: 'e1',
              startNodeId: 'n1',
              endNodeId: 'n2',
              distance: 5,
              bearing: 0,
              accessible: true,
              blocked: false,
            ),
          ],
          shareUrl: 'http://10.215.58.176:3000/map/map-alpha1',
        ),
      );

      final controller = SpatialController(
        visitorMapRepository: repo,
        autoInitialize: false,
      );
      final ok = await controller.loadPublicMap('http://10.215.58.176:3000/map/map-alpha1');
      expect(ok, isTrue);
      expect(controller.currentState.selectedBuilding?.id, 'bld-alpha');
      expect(controller.currentState.selectedFloor?.id, 'flr-2');
      expect(controller.currentState.buildingNodes.length, 2);

      final bad = await controller.loadPublicMap('https://evil.example/not-a-map');
      expect(bad, isFalse);
      expect(controller.currentState.errorMessage, contains('Invalid QR'));

      repo.publicError = const NetworkException('QR code revoked', statusCode: 410);
      final revoked = await controller.loadPublicMap('map-alpha1');
      expect(revoked, isFalse);
      expect(controller.currentState.errorMessage, contains('QR code revoked'));
    });

    testWidgets('AiChatScreen renders building/floor selectors and passes context at 360px/393px/412px', (tester) async {
      final repo = _FakeVisitorMapRepository(buildings: [b1, b2]);
      final slm = _FakeSlmQueryService();
      final spatialController = SpatialController(
        visitorMapRepository: repo,
        autoInitialize: false,
      );
      await spatialController.loadBuildingsFromBackend(selectFirstIfEmpty: true);

      for (final width in [360.0, 393.0, 412.0]) {
        tester.view.physicalSize = Size(width, 820);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              visitorMapRepositoryProvider.overrideWithValue(repo),
              spatialStateProvider.overrideWith((_) => spatialController),
              slmQueryServiceProvider.overrideWithValue(slm),
            ],
            child: const MaterialApp(home: AiChatScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Alpha Hall'), findsWidgets);
        expect(find.textContaining('Ground Floor'), findsWidgets);
        expect(tester.takeException(), isNull);
      }

      await tester.enterText(find.byType(TextField), 'Where is Lobby?');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();

      expect(slm.lastBuildingId, 'bld-alpha');
      expect(slm.lastFloorId, 'bld-alpha-flr-1');
    });

    testWidgets('QrShareSheet displays QR and local URL for published map and blocks unpublished draft', (tester) async {
      final creatorRepo = _FakeCreatorRepository();

      for (final width in [360.0, 393.0, 412.0]) {
        tester.view.physicalSize = Size(width, 820);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              creatorMappingRepositoryProvider.overrideWithValue(creatorRepo),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: QrShareSheet(building: b1),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(QrImageView), findsOneWidget);
        expect(find.text('http://10.215.58.176:3000/map/map-sci100'), findsOneWidget);
        expect(find.text('Copy URL'), findsOneWidget);
        expect(find.text('Save QR'), findsOneWidget);
        expect(find.text('Regenerate'), findsOneWidget);
        expect(find.text('Revoke QR'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      const unpublished = BuildingModel(
        id: 'bld-draft',
        name: 'Draft Building',
        category: 'Campus',
        address: 'South',
        latitude: 0.0,
        longitude: 0.0,
        isPublished: false,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            creatorMappingRepositoryProvider.overrideWithValue(creatorRepo),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: QrShareSheet(key: ValueKey('draft'), building: unpublished),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsNothing);
      expect(find.textContaining('Publish this map first'), findsOneWidget);
    });

    testWidgets('QrScanScreen resolves manual QR URL and navigates to navigation route', (tester) async {
      final repo = _FakeVisitorMapRepository(
        publicResolution: const PublicMapResolution(
          publicMapId: 'map-alpha1',
          building: b1,
          floors: [
            FloorModel(
              id: 'flr-1',
              buildingId: 'bld-alpha',
              floorNumber: 1,
              name: 'Ground Floor',
              elevation: 0,
            ),
          ],
          defaultFloorId: 'flr-1',
          nodes: [
            NodeModel(
              id: 'n1',
              name: 'Lobby',
              category: 'entrance',
              floorId: 'flr-1',
              x: 0,
              y: 0,
              accessible: true,
            ),
          ],
          edges: [],
        ),
      );
      final spatialController = SpatialController(
        visitorMapRepository: repo,
        autoInitialize: false,
      );

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            visitorMapRepositoryProvider.overrideWithValue(repo),
            spatialStateProvider.overrideWith((_) => spatialController),
          ],
          child: MaterialApp(
            routes: {
              AppRouter.navigation: (_) => const Scaffold(body: Text('NAV_TARGET')),
            },
            home: const QrScanScreen(enableCamera: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'http://10.215.58.176:3000/map/map-alpha1',
      );
      await tester.tap(find.text('Open Shared Map'));
      await tester.pumpAndSettle();

      expect(find.text('NAV_TARGET'), findsOneWidget);
      expect(spatialController.currentState.selectedBuilding?.id, 'bld-alpha');
    });

    test('CreatorController lifecycle actions update state on success and preserve on failure', () async {
      final creatorRepo = _FakeCreatorRepository();
      final controller = CreatorController(repository: creatorRepo);

      expect(await controller.unpublishBuilding('bld-100'), isTrue);
      expect(creatorRepo.unpublishCalled, isTrue);

      expect(await controller.deleteFloor('bld-100', 'flr-1'), isTrue);
      expect(creatorRepo.deleteFloorCalled, isTrue);

      expect(await controller.deleteBuilding('bld-100'), isTrue);
      expect(creatorRepo.deleteBuildingCalled, isTrue);

      creatorRepo.shouldFail = true;
      expect(await controller.unpublishBuilding('bld-100'), isFalse);
      expect(controller.state.operationStatus, CreatorOperationStatus.error);
      expect(controller.state.errorMessage, contains('Failed to unpublish'));
    });

    testWidgets('BuildingsScreen shows Creator lifecycle actions at 360px/393px/412px without overflow', (tester) async {
      final repo = _FakeVisitorMapRepository(buildings: [b1]);
      final spatialController = SpatialController(
        visitorMapRepository: repo,
        autoInitialize: false,
      );
      await spatialController.loadBuildingsFromBackend(selectFirstIfEmpty: false);

      final creatorAuth = _buildTestAuthController(
        const AuthState(
          status: AuthStatus.authenticated,
          user: AppUser(
            id: 'usr-1',
            name: 'Creator User',
            email: 'creator@mapless.local',
            role: UserRole.creator,
          ),
          preferredWorkspace: WorkspaceMode.creator,
        ),
      );

      for (final width in [360.0, 393.0, 412.0]) {
        tester.view.physicalSize = Size(width, 820);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith((_) => creatorAuth),
              visitorMapRepositoryProvider.overrideWithValue(repo),
              spatialStateProvider.overrideWith((_) => spatialController),
            ],
            child: const MaterialApp(home: BuildingsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Share QR'), findsOneWidget);
        expect(find.text('Unpublish'), findsOneWidget);
        expect(find.text('Archive'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });
}
