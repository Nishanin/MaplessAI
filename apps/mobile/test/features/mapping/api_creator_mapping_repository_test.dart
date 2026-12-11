import 'package:flutter_test/flutter_test.dart';
import 'package:mapless_ai/core/errors/exceptions.dart';
import 'package:mapless_ai/core/models/building_model.dart';
import 'package:mapless_ai/core/models/edge_model.dart';
import 'package:mapless_ai/core/models/floor_model.dart';
import 'package:mapless_ai/core/models/node_model.dart';
import 'package:mapless_ai/core/models/semantic_metadata_model.dart';
import 'package:mapless_ai/core/networking/api_client.dart';
import 'package:mapless_ai/features/mapping/domain/map_draft_model.dart';
import 'package:mapless_ai/features/mapping/services/api_creator_mapping_repository.dart';

class MockTestApiClient extends ApiClient {
  String? lastUrl;
  Map<String, dynamic>? lastBody;
  Map<String, dynamic> responseToReturn = {};
  bool shouldThrow = false;
  String throwMessage = 'Connection refused';

  @override
  Future<Map<String, dynamic>> post(
    String url,
    Map<String, dynamic> body,
  ) async {
    lastUrl = url;
    lastBody = body;
    if (shouldThrow) {
      throw NetworkException(throwMessage);
    }
    return responseToReturn;
  }
}

void main() {
  group('ApiCreatorMappingRepository Tests', () {
    late MockTestApiClient mockClient;
    late ApiCreatorMappingRepository repository;
    late MapDraft testDraft;

    setUp(() {
      mockClient = MockTestApiClient();
      repository = ApiCreatorMappingRepository(
        apiClient: mockClient,
        baseUrl: 'http://localhost:3000',
      );

      const building = BuildingModel(
        id: 'vit-ce',
        name: 'VIT Computer Engineering',
        address: 'Upper Indira Nagar, Pune',
        category: 'college',
        latitude: 18.4636,
        longitude: 73.8682,
      );

      const floor = FloorModel(
        id: 'floor-1',
        buildingId: 'vit-ce',
        floorNumber: 1,
        name: 'First Floor',
      );

      final nodes = [
        const NodeModel(
          id: 'entrance',
          name: 'Main Entrance',
          category: 'entrance',
          floorId: 'floor-1',
          x: 0.0,
          y: 15.0,
          accessible: true,
        ),
        const NodeModel(
          id: 'lab-101',
          name: 'Lab 101',
          category: 'laboratory',
          floorId: 'floor-1',
          x: 25.0,
          y: 30.0,
          accessible: true,
        ),
      ];

      final edges = [
        const EdgeModel(
          id: 'edge-1',
          startNodeId: 'entrance',
          endNodeId: 'lab-101',
          distance: 30.0,
          bearing: 90.0,
          accessible: true,
          blocked: false,
        ),
      ];

      const metadata = [
        SemanticMetadataModel(
          entityId: 'lab-101',
          entityType: 'node',
          tags: ['computers', 'programming'],
          aliases: ['Computer Lab 1'],
        ),
      ];

      testDraft = MapDraft(
        id: 'draft-vit-1',
        building: building,
        floor: floor,
        nodes: nodes,
        edges: edges,
        metadata: metadata,
        lifecycleState: MapLifecycleState.validated,
        lastUpdated: DateTime.now(),
      );
    });

    test(
      '1. Serializes snapshotData matching contracts/version-snapshot.schema.json',
      () async {
        mockClient.responseToReturn = {
          'success': true,
          'version': {'id': 'ver-001', 'versionTag': 'v1.0.0'},
        };

        final result = await repository.publishMap(testDraft);

        expect(result.isSuccess, isTrue);
        expect(result.isMock, isFalse);
        expect(
          result.draft.lifecycleState,
          equals(MapLifecycleState.published),
        );
        expect(
          mockClient.lastUrl,
          equals(
            'http://localhost:3000/api/v1/versioning/buildings/vit-ce/snapshots',
          ),
        );

        final body = mockClient.lastBody!;
        expect(body['createdBy'], equals('nishant-creator'));
        expect(body['changeSummary'], contains('Published indoor map'));

        final snapshot = body['snapshotData'] as Map<String, dynamic>;
        expect(snapshot['buildingId'], equals('vit-ce'));
        expect(snapshot['nodes'], isA<List>());
        expect((snapshot['nodes'] as List).length, equals(2));
        expect(snapshot['edges'], isA<List>());
        expect((snapshot['edges'] as List).length, equals(1));
        expect(snapshot['semanticMetadata'], isA<List>());
      },
    );

    test(
      '2. Handles backend network failure without silent mock fallback',
      () async {
        mockClient.shouldThrow = true;
        mockClient.throwMessage = 'Unable to reach server: Connection refused';

        final result = await repository.publishMap(testDraft);

        expect(result.isSuccess, isFalse);
        expect(result.isMock, isFalse);
        expect(result.draft.lifecycleState, equals(MapLifecycleState.failed));
        expect(result.error, contains('Unable to reach server'));
      },
    );

    test('3. Handles simulated server failure toggle', () async {
      final result = await repository.publishMap(
        testDraft,
        simulateFailure: true,
      );

      expect(result.isSuccess, isFalse);
      expect(result.isMock, isFalse);
      expect(result.draft.lifecycleState, equals(MapLifecycleState.failed));
      expect(result.error, contains('Simulated server publishing error'));
    });

    test('4. Persists building, floor, nodes, edges and uses canonical backend ID (with 409 retry safety)', () async {
      final calls = <String>[];
      final routingClient = _RoutingMockApiClient(
        onPost: (url, body) async {
          calls.add('POST $url');
          if (url.endsWith('/mapping/buildings')) {
            throw const NetworkException('Building exists', code: 'BUILDING_EXISTS', statusCode: 409);
          }
          if (url.endsWith('/floors')) {
            return {
              'success': true,
              'floor': {
                'id': 'floor-1',
                'buildingId': 'canonical-bld-1',
                'floorNumber': 1,
                'name': 'First Floor',
                'elevation': 0.0,
              },
            };
          }
          if (url.endsWith('/snapshots')) {
            return {
              'success': true,
              'version': {'id': 'ver-1', 'versionTag': 'v1.0.0'},
            };
          }
          return {'success': true};
        },
        onPut: (url, body) async {
          calls.add('PUT $url');
          return {
            'success': true,
            'building': {
              'id': 'canonical-bld-1',
              'name': 'VIT Computer Engineering',
              'address': 'Upper Indira Nagar, Pune',
              'category': 'college',
              'latitude': 18.4636,
              'longitude': 73.8682,
            },
          };
        },
      );

      final repo = ApiCreatorMappingRepository(
        apiClient: routingClient,
        baseUrl: 'http://10.215.58.176:3000',
      );
      final result = await repo.publishMap(testDraft);

      expect(result.isSuccess, isTrue);
      expect(result.draft.building.id, equals('canonical-bld-1'));
      expect(calls, contains('PUT http://10.215.58.176:3000/api/v1/mapping/buildings/vit-ce'));
      expect(calls, contains('POST http://10.215.58.176:3000/api/v1/mapping/buildings/canonical-bld-1/floors'));
      expect(calls, contains('POST http://10.215.58.176:3000/api/v1/versioning/buildings/canonical-bld-1/snapshots'));
    });
  });
}

class _RoutingMockApiClient extends ApiClient {
  final Future<Map<String, dynamic>> Function(String url, Map<String, dynamic> body) onPost;
  final Future<Map<String, dynamic>> Function(String url, Map<String, dynamic> body) onPut;

  _RoutingMockApiClient({required this.onPost, required this.onPut});

  @override
  Future<Map<String, dynamic>> post(String url, Map<String, dynamic> body) => onPost(url, body);

  @override
  Future<Map<String, dynamic>> put(String url, Map<String, dynamic> body) => onPut(url, body);
}
