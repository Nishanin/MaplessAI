import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mapless_ai/core/errors/exceptions.dart';
import 'package:mapless_ai/core/models/edge_model.dart';
import 'package:mapless_ai/core/models/node_model.dart';
import 'package:mapless_ai/core/networking/api_client.dart';
import 'package:mapless_ai/core/state/spatial_state.dart';
import 'package:mapless_ai/features/mapping/state/mapping_controller.dart';
import 'package:mapless_ai/features/navigation/state/navigation_controller.dart';
import 'package:mapless_ai/features/versioning/domain/version_diff_model.dart';
import 'package:mapless_ai/features/versioning/presentation/widgets/version_diff_dialog.dart';
import 'package:mapless_ai/features/versioning/services/versioning_service.dart';
import 'package:mapless_ai/features/versioning/state/versioning_controller.dart';

class MockVersioningApiClient extends ApiClient {
  String? lastGetUrl;
  String? lastPostUrl;
  Map<String, dynamic>? lastPostBody;
  Map<String, dynamic> responseToReturn = {};
  bool shouldThrow = false;
  String errorMessage = 'Backend error';

  @override
  Future<Map<String, dynamic>> get(String url) async {
    lastGetUrl = url;
    if (shouldThrow) {
      throw NetworkException(errorMessage);
    }
    return responseToReturn;
  }

  @override
  Future<Map<String, dynamic>> post(
    String url,
    Map<String, dynamic> body,
  ) async {
    lastPostUrl = url;
    lastPostBody = body;
    if (shouldThrow) {
      throw NetworkException(errorMessage);
    }
    return responseToReturn;
  }
}

void main() {
  group('Priority 3 & 4: Version Rollback & Visual Comparison Tests', () {
    late MockVersioningApiClient mockApiClient;
    late VersioningService service;
    const testBuildingId = 'bld-vit-ab1';

    setUp(() {
      mockApiClient = MockVersioningApiClient();
      service = VersioningService(
        apiClient: mockApiClient,
        baseUrl: 'http://localhost:3000',
      );
    });

    // ── Priority 4: Visual Diff Contract Tests ─────────────────────────────────
    test(
      '1. VersionDiffModel parses and serializes matching contracts/version-diff.schema.json',
      () {
        final sampleDiffJson = {
          'buildingId': testBuildingId,
          'baseVersion': 1,
          'targetVersion': 2,
          'diff': {
            'nodesAdded': [
              {
                'id': 'node-lab-202',
                'name': 'Robotics Lab',
                'category': 'room',
                'floorId': 'flr-02',
              },
            ],
            'nodesRemoved': [
              {
                'id': 'node-old-storage',
                'name': 'Old Storage',
                'category': 'utility',
                'floorId': 'flr-02',
              },
            ],
            'nodesModified': [
              {
                'id': 'node-lab-201',
                'before': {'name': 'AI Lab', 'accessible': false},
                'after': {'name': 'AI & Robotics Lab', 'accessible': true},
              },
            ],
            'edgesAdded': [
              {
                'id': 'edge-lab-hall',
                'startNodeId': 'node-lab-202',
                'endNodeId': 'node-hall',
                'distance': 5.5,
              },
            ],
            'edgesRemoved': <Map<String, dynamic>>[],
            'edgesModified': <Map<String, dynamic>>[],
            'floorsAdded': <Map<String, dynamic>>[],
            'floorsRemoved': <Map<String, dynamic>>[],
            'floorsModified': <Map<String, dynamic>>[],
            'semanticMetadataAdded': [
              {
                'entityId': 'node-lab-202',
                'tags': ['robotics', 'hardware'],
              },
            ],
            'semanticMetadataRemoved': <Map<String, dynamic>>[],
            'semanticMetadataModified': <Map<String, dynamic>>[],
            'summary': {
              'nodesChanged': 3,
              'edgesChanged': 1,
              'floorsChanged': 0,
              'semanticMetadataChanged': 1,
            },
          },
          'message': 'Compared v1 against v2',
        };

        final model = VersionDiffModel.fromJson(sampleDiffJson);

        expect(model.buildingId, equals(testBuildingId));
        expect(model.baseVersion, equals(1));
        expect(model.targetVersion, equals(2));
        expect(model.nodesAdded.length, equals(1));
        expect(model.nodesAdded.first['id'], equals('node-lab-202'));
        expect(model.nodesRemoved.length, equals(1));
        expect(model.nodesRemoved.first['id'], equals('node-old-storage'));
        expect(model.nodesModified.length, equals(1));
        expect(model.nodesModified.first.id, equals('node-lab-201'));
        expect(model.nodesModified.first.before['name'], equals('AI Lab'));
        expect(
          model.nodesModified.first.after['name'],
          equals('AI & Robotics Lab'),
        );
        expect(model.edgesAdded.length, equals(1));
        expect(model.semanticMetadataAdded.length, equals(1));
        expect(model.summary.nodesChanged, equals(3));
        expect(model.summary.totalChanges, equals(5));

        final serialized = model.toJson();
        expect(serialized['buildingId'], equals(testBuildingId));
        expect(serialized['baseVersion'], equals(1));
        expect(serialized['targetVersion'], equals(2));
        expect(serialized.containsKey('diff'), isTrue);
        final diffMap = serialized['diff'] as Map<String, dynamic>;
        expect(diffMap['nodesAdded'], isNotEmpty);
        expect(diffMap['nodesRemoved'], isNotEmpty);
        expect(diffMap['nodesModified'], isNotEmpty);
        expect(diffMap['edgesAdded'], isNotEmpty);
      },
    );

    // ── Priority 3: VersioningService Endpoint Tests ─────────────────────────
    test(
      '2. VersioningService calls agreed POST rollback and GET diff endpoints',
      () async {
        mockApiClient.responseToReturn = {
          'success': true,
          'message': 'Rolled back building bld-vit-ab1 to version 1',
          'restoredVersion': 1,
          'newVersion': {
            'id': 'snap-003',
            'buildingId': testBuildingId,
            'versionNumber': 3,
            'versionTag': 'v3.0.0-rollback-to-v1',
            'changeSummary': 'Rollback to version 1',
            'createdBy': 'nishant-creator',
            'createdAt': '2026-11-01T12:00:00.000Z',
            'graphSnapshot': {'nodes': [], 'edges': []},
          },
        };

        final rollbackRes = await service.executeRollback(
          testBuildingId,
          1,
          'nishant-creator',
        );

        expect(
          mockApiClient.lastPostUrl,
          equals(
            'http://localhost:3000/api/v1/versioning/buildings/$testBuildingId/rollback',
          ),
        );
        expect(mockApiClient.lastPostBody?['targetVersion'], equals(1));
        expect(
          mockApiClient.lastPostBody?['restoredBy'],
          equals('nishant-creator'),
        );
        expect(rollbackRes['success'], isTrue);
        expect(service.lastRollbackResponse, isNotNull);
      },
    );

    test(
      '3. VersioningService getVersionDiff calls compare endpoint and returns typed model',
      () async {
        mockApiClient.responseToReturn = {
          'buildingId': testBuildingId,
          'baseVersion': 1,
          'targetVersion': 2,
          'diff': {
            'nodesAdded': [
              {'id': 'n-new'},
            ],
            'nodesRemoved': [],
            'nodesModified': [],
            'edgesAdded': [],
            'edgesRemoved': [],
            'edgesModified': [],
            'summary': {
              'nodesChanged': 1,
              'edgesChanged': 0,
              'floorsChanged': 0,
              'semanticMetadataChanged': 0,
            },
          },
        };

        final diffModel = await service.getVersionDiff(testBuildingId, 1, 2);

        expect(
          mockApiClient.lastPostUrl,
          equals(
            'http://localhost:3000/api/v1/versioning/buildings/$testBuildingId/compare',
          ),
        );
        expect(mockApiClient.lastPostBody?['baseVersion'], equals(1));
        expect(mockApiClient.lastPostBody?['targetVersion'], equals(2));
        expect(diffModel.nodesAdded.length, equals(1));
        expect(diffModel.nodesAdded.first['id'], equals('n-new'));
      },
    );

    // ── Priority 3: State Management & Active Map Refresh ─────────────────────
    test(
      '4. Confirmed backend rollback atomically refreshes SpatialState and MappingState',
      () async {
        const restoredNode = NodeModel(
          id: 'node-restored-v1',
          name: 'V1 Restored Room',
          category: 'room',
          floorId: 'flr-01',
          x: 15.0,
          y: 25.0,
          accessible: true,
        );

        const restoredEdge = EdgeModel(
          id: 'edge-restored-v1',
          startNodeId: 'node-restored-v1',
          endNodeId: 'node-hall',
          distance: 12.0,
          bearing: 0.0,
          accessible: true,
          blocked: false,
        );

        mockApiClient.responseToReturn = {
          'success': true,
          'message': 'Rolled back building bld-vit-ab1 to version 1',
          'restoredVersion': 1,
          'newVersion': {
            'id': 'snap-003',
            'buildingId': testBuildingId,
            'versionNumber': 3,
            'versionTag': 'v3.0.0-rollback-to-v1',
            'changeSummary': 'Rollback to version 1',
            'createdBy': 'nishant-creator',
            'createdAt': '2026-11-01T12:00:00.000Z',
            'graphSnapshot': {
              'nodes': [restoredNode.toJson()],
              'edges': [restoredEdge.toJson()],
              'semanticMetadata': [
                {
                  'entityId': 'node-restored-v1',
                  'entityType': 'node',
                  'tags': ['restored', 'v1'],
                  'aliases': ['V1 Archive'],
                },
              ],
            },
          },
          'versions': [
            {
              'id': 'snap-003',
              'buildingId': testBuildingId,
              'versionNumber': 3,
              'versionTag': 'v3.0.0-rollback-to-v1',
              'changeSummary': 'Rollback to version 1',
              'createdBy': 'nishant-creator',
              'createdAt': '2026-11-01T12:00:00.000Z',
              'graphSnapshot': {},
            },
          ],
        };

        final container = ProviderContainer(
          overrides: [versioningServiceProvider.overrideWithValue(service)],
        );

        // Set initial state with temporary node
        const temporaryNode = NodeModel(
          id: 'node-temporary-v2',
          name: 'Unwanted V2 Room',
          category: 'room',
          floorId: 'flr-01',
          x: 99.0,
          y: 99.0,
          accessible: true,
        );

        container
            .read(spatialStateProvider.notifier)
            .setActiveGraph(nodes: [temporaryNode], edges: []);

        container
            .read(mappingProvider.notifier)
            .updateMapState(nodes: [temporaryNode], edges: []);

        // Seed stale navigation state before rollback
        container
            .read(navigationProvider.notifier)
            .setStartNode('node-temporary-v2');
        container
            .read(navigationProvider.notifier)
            .setDestinationNode('node-temporary-v2');

        final versioningController = container.read(
          versioningProvider.notifier,
        );

        // Execute rollback
        final success = await versioningController.rollback(
          testBuildingId,
          1,
          'nishant-creator',
        );

        expect(success, isTrue);
        expect(
          container.read(versioningProvider).statusMessage,
          equals('Rolled back to v1'),
        );

        // Verify stale navigation state is cleared on rollback
        final activeNavState = container.read(navigationProvider);
        expect(activeNavState.selectedStartNodeId, isNull);
        expect(activeNavState.selectedDestinationNodeId, isNull);
        expect(activeNavState.currentRoute, isNull);

        // Verify active SpatialState refreshed with restored v1 nodes
        final activeSpatialState = container.read(spatialStateProvider);
        expect(
          activeSpatialState.availableNodes.map((n) => n.id),
          contains('node-restored-v1'),
        );
        expect(
          activeSpatialState.availableNodes.map((n) => n.id),
          isNot(contains('node-temporary-v2')),
        );
        expect(
          activeSpatialState.availableEdges.map((e) => e.id),
          contains('edge-restored-v1'),
        );

        // Verify active MappingState refreshed with restored v1 nodes and metadata
        final activeMappingState = container.read(mappingProvider);
        expect(
          activeMappingState.nodes.map((n) => n.id),
          contains('node-restored-v1'),
        );
        expect(
          activeMappingState.edges.map((e) => e.id),
          contains('edge-restored-v1'),
        );
        expect(
          activeMappingState.metadata.map((m) => m.entityId),
          contains('node-restored-v1'),
        );
      },
    );

    test(
      '5. Rollback failure does NOT modify local active map (Mandatory Safety Rule)',
      () async {
        mockApiClient.shouldThrow = true;
        mockApiClient.errorMessage =
            'Network timeout connecting to rollback endpoint';

        final container = ProviderContainer(
          overrides: [
            versioningServiceProvider.overrideWithValue(service),
            spatialStateProvider.overrideWith(
              (ref) => SpatialController(autoInitialize: false),
            ),
          ],
        );

        const stableNode = NodeModel(
          id: 'node-stable',
          name: 'Stable Room',
          category: 'room',
          floorId: 'flr-01',
          x: 10.0,
          y: 10.0,
          accessible: true,
        );
        container
            .read(spatialStateProvider.notifier)
            .setActiveGraph(nodes: [stableNode], edges: []);

        final initialNodes = List<NodeModel>.of(
          container.read(spatialStateProvider).availableNodes,
        );

        final versioningController = container.read(
          versioningProvider.notifier,
        );

        // Execute rollback which will fail
        final success = await versioningController.rollback(
          testBuildingId,
          1,
          'nishant-creator',
        );

        // Assert rollback failed cleanly
        expect(success, isFalse);
        expect(
          versioningController.state.errorMessage,
          contains('Network timeout'),
        );

        // Assert local active map remains untouched
        final activeSpatialState = container.read(spatialStateProvider);
        expect(
          activeSpatialState.availableNodes.map((n) => n.id).toList(),
          equals(initialNodes.map((n) => n.id).toList()),
        );
      },
    );

    // ── Priority 4: Widget Test for VersionDiffDialog ─────────────────────────
    testWidgets(
      '6. VersionDiffDialog renders summary chips and tabbed element differences',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const diffModel = VersionDiffModel(
          buildingId: 'bld-vit-ab1',
          baseVersion: 1,
          targetVersion: 2,
          nodesAdded: [
            {
              'id': 'node-new-lab',
              'name': 'Robotics Lab 102',
              'category': 'room',
            },
          ],
          nodesRemoved: [
            {
              'id': 'node-old-closet',
              'name': 'Storage Closet',
              'category': 'utility',
            },
          ],
          nodesModified: [
            ModifiedEntity(
              id: 'node-hall',
              before: {'name': 'Narrow Hallway'},
              after: {'name': 'Wide Corridor'},
            ),
          ],
          edgesAdded: [
            {
              'id': 'edge-new',
              'startNodeId': 'node-new-lab',
              'endNodeId': 'node-hall',
              'distance': 5.0,
              'accessible': true,
            },
          ],
          edgesRemoved: [],
          edgesModified: [],
          semanticMetadataAdded: [
            {
              'entityId': 'node-new-lab',
              'entityType': 'node',
              'tags': ['robotics'],
            },
          ],
          semanticMetadataRemoved: [],
          semanticMetadataModified: [],
          summary: DiffSummary(
            nodesChanged: 3,
            edgesChanged: 1,
            floorsChanged: 0,
            semanticMetadataChanged: 1,
          ),
        );

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: VersionDiffDialog(diff: diffModel)),
          ),
        );
        await tester.pumpAndSettle();

        // Check title and baseline/target subtitle
        expect(find.text('Version Comparison'), findsOneWidget);
        expect(find.text('Baseline v1 → Target v2'), findsOneWidget);

        // Check summary badges: +Added, -Removed, ~Modified
        expect(find.text('+3 Added'), findsOneWidget);
        expect(find.text('-1 Removed'), findsOneWidget);
        expect(find.text('~1 Modified'), findsOneWidget);

        expect(find.byType(TabBar), findsOneWidget);
        expect(find.text('Nodes'), findsOneWidget);
        expect(find.text('Edges'), findsOneWidget);
        expect(find.text('Metadata'), findsOneWidget);

        // Default tab is Nodes: check node items rendered
        expect(find.text('Robotics Lab 102'), findsOneWidget);
        expect(find.text('Storage Closet'), findsOneWidget);
        expect(find.text('Node: node-hall'), findsOneWidget);

        // Switch to Edges tab
        await tester.tap(find.text('Edges'));
        await tester.pumpAndSettle();

        expect(find.text('node-new-lab → node-hall'), findsOneWidget);

        // Switch to Metadata tab
        await tester.tap(find.text('Metadata'));
        await tester.pumpAndSettle();

        expect(find.text('Entity: node-new-lab (node)'), findsOneWidget);
      },
    );
  });
}
