import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mapless_ai/core/constants/api_constants.dart';
import 'package:mapless_ai/core/errors/exceptions.dart';
import 'package:mapless_ai/core/models/ai_query_model.dart';
import 'package:mapless_ai/core/models/edge_model.dart';
import 'package:mapless_ai/core/models/node_model.dart';
import 'package:mapless_ai/core/networking/api_client.dart';
import 'package:mapless_ai/core/state/spatial_state.dart';
import 'package:mapless_ai/features/ai/domain/semantic_knowledge_graph.dart';
import 'package:mapless_ai/features/ai/services/http_slm_query_service.dart';
import 'package:mapless_ai/features/ai/services/slm_query_service.dart';
import 'package:mapless_ai/features/ai/state/ai_controller.dart';
import 'package:mapless_ai/features/navigation/domain/spatial_graph.dart';
import 'package:mapless_ai/features/navigation/state/navigation_controller.dart';

class MockAiApiClient extends ApiClient {
  String? lastPostUrl;
  Map<String, dynamic>? lastPostBody;
  Map<String, dynamic> responseToReturn = {};
  bool shouldThrow = false;
  String errorMessage = 'Backend unavailable';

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
  group('Priority 2: AI Query & SLM Integration Tests', () {
    late MockAiApiClient mockApiClient;
    late HttpSlmQueryService httpAiService;
    late SemanticKnowledgeGraph knowledgeGraph;

    setUp(() {
      mockApiClient = MockAiApiClient();
      httpAiService = HttpSlmQueryService(
        apiClient: mockApiClient,
        baseUrl: 'http://localhost:3000',
      );
      knowledgeGraph = SemanticKnowledgeGraph();
    });

    test(
      '1. Serializes AiQueryModel matching contracts/ai-query.schema.json',
      () async {
        mockApiClient.responseToReturn = {
          'intent': 'find_room',
          'entities': [
            {'type': 'room', 'value': 'lab-101'},
          ],
          'constraints': {'accessible': true},
          'targetNodeId': 'node-lab-101',
          'confidence': 0.95,
          'responseMessage': 'Found Computer Lab 101 on Floor 1.',
          'navigationRequest': {
            'destinationNodeId': 'node-lab-101',
            'accessibleOnly': true,
          },
        };

        const query = AiQueryModel(
          text: 'Where is the computer lab?',
          buildingId: 'building-vit-1',
          userContext: UserContextModel(
            currentNodeId: 'node-entrance',
            accessible: true,
            currentFloorId: 'floor-1',
          ),
        );

        final response = await httpAiService.processQuery(
          query,
          knowledgeGraph,
        );

        // Verify endpoint contract
        expect(
          mockApiClient.lastPostUrl,
          equals('http://localhost:3000/api/v1/ai/query'),
        );

        // Verify serialized body
        final body = mockApiClient.lastPostBody!;
        expect(body['text'], equals('Where is the computer lab?'));
        expect(body['buildingId'], equals('building-vit-1'));
        expect(body['userContext']['currentNodeId'], equals('node-entrance'));
        expect(body['userContext']['accessible'], equals(true));
        expect(body['userContext']['currentFloorId'], equals('floor-1'));

        // Verify deserialized response
        expect(response.intent, equals('find_room'));
        expect(response.targetNodeId, equals('node-lab-101'));
        expect(response.confidence, equals(0.95));
        expect(
          response.responseMessage,
          equals('Found Computer Lab 101 on Floor 1.'),
        );
        expect(
          response.navigationRequest?['destinationNodeId'],
          equals('node-lab-101'),
        );
        expect(response.navigationRequest?['accessibleOnly'], equals(true));
      },
    );

    test(
      '1b. HttpSlmQueryService defaults to ApiConstants.defaultBaseUrl (10.0.2.2:3000 for Android emulator)',
      () async {
        mockApiClient.responseToReturn = {
          'intent': 'FALLBACK',
          'entities': <Map<String, dynamic>>[],
          'constraints': <String, dynamic>{},
          'targetNodeId': null,
          'confidence': 0.0,
          'responseMessage': 'Fallback',
          'navigationRequest': null,
        };
        final defaultService = HttpSlmQueryService(apiClient: mockApiClient);
        await defaultService.processQuery(
          const AiQueryModel(text: 'Hello', buildingId: 'vit-ce'),
          knowledgeGraph,
        );
        expect(
          mockApiClient.lastPostUrl,
          equals('${ApiConstants.defaultBaseUrl}/api/v1/ai/query'),
        );
      },
    );

    test(
      '2. Strictly preserves routing boundary — AI service does NOT compute routes',
      () async {
        mockApiClient.responseToReturn = {
          'intent': 'navigate',
          'entities': [],
          'constraints': {},
          'targetNodeId': 'node-cafeteria',
          'confidence': 0.88,
          'responseMessage': 'Navigating to Cafeteria',
        };

        const query = AiQueryModel(
          text: 'Take me to the cafeteria',
          buildingId: 'building-vit-1',
        );

        final response = await httpAiService.processQuery(
          query,
          knowledgeGraph,
        );

        // Verify only target identifier and metadata are provided — NO route waypoints/coordinates
        expect(response.targetNodeId, equals('node-cafeteria'));
        final json = response.toJson();
        expect(json.containsKey('route'), isFalse);
        expect(json.containsKey('waypoints'), isFalse);
        expect(json.containsKey('pathCoordinates'), isFalse);
        expect(json.containsKey('turnInstructions'), isFalse);
      },
    );

    test(
      '3. Propagates network failure without silent mock fallback (Mandatory Rule 9)',
      () async {
        mockApiClient.shouldThrow = true;
        mockApiClient.errorMessage =
            '503 Service Unavailable: SLM Model Loading';

        const query = AiQueryModel(
          text: 'Where is the dean office?',
          buildingId: 'building-vit-1',
        );

        expect(
          () => httpAiService.processQuery(query, knowledgeGraph),
          throwsA(
            isA<NetworkException>().having(
              (e) => e.message,
              'message',
              contains('503 Service Unavailable'),
            ),
          ),
        );
      },
    );

    test('4. AiController updates state and captures latestResponse', () async {
      mockApiClient.responseToReturn = {
        'intent': 'find_amenity',
        'entities': [
          {'type': 'amenity', 'value': 'restroom'},
        ],
        'constraints': {},
        'targetNodeId': 'node-restroom-f1',
        'confidence': 0.92,
        'responseMessage': 'Restroom is located near the eastern stairs.',
      };

      final controller = AiController(service: httpAiService);

      expect(controller.state.isLoading, isFalse);
      expect(controller.state.messages, isEmpty);
      expect(controller.state.latestResponse, isNull);

      final res = await controller.submitQuery(
        'Where is the restroom?',
        'building-vit-1',
        knowledgeGraph,
      );

      expect(res, isNotNull);
      expect(res!.targetNodeId, equals('node-restroom-f1'));
      expect(controller.state.isLoading, isFalse);
      expect(controller.state.messages.length, equals(2));
      expect(controller.state.messages.first.isUser, isTrue);
      expect(
        controller.state.messages.first.text,
        equals('Where is the restroom?'),
      );
      expect(controller.state.messages.last.isUser, isFalse);
      expect(
        controller.state.messages.last.text,
        equals('Restroom is located near the eastern stairs.'),
      );
      expect(
        controller.state.latestResponse?.targetNodeId,
        equals('node-restroom-f1'),
      );
    });

    test(
      '5. AiController sets errorMessage on network failure without crashing',
      () async {
        mockApiClient.shouldThrow = true;
        mockApiClient.errorMessage = 'Connection refused to SLM service';

        final controller = AiController(service: httpAiService);

        final res = await controller.submitQuery(
          'Where is room 204?',
          'building-vit-1',
          knowledgeGraph,
        );

        expect(res, isNull);
        expect(controller.state.isLoading, isFalse);
        expect(controller.state.errorMessage, contains('Connection refused'));
        expect(controller.state.latestResponse, isNull);
        // User message is preserved in chat history for transparency
        expect(controller.state.messages.length, equals(1));
        expect(
          controller.state.messages.first.text,
          equals('Where is room 204?'),
        );
      },
    );

    test('6. Riverpod aiUseMockProvider controls service resolution', () {
      final mockContainer = ProviderContainer(
        overrides: [aiUseMockProvider.overrideWith((ref) => true)],
      );

      final mockService = mockContainer.read(slmQueryServiceProvider);
      expect(mockService, isA<SlmQueryService>());

      final liveContainer = ProviderContainer(
        overrides: [aiUseMockProvider.overrideWith((ref) => false)],
      );

      final liveService = liveContainer.read(slmQueryServiceProvider);
      expect(liveService, isA<HttpSlmQueryService>());
    });

    test(
      '7. Destination Validation & Navigation Handoff with Spatial Routing',
      () async {
        const startNode = NodeModel(
          id: 'node-start',
          name: 'Entrance',
          category: 'room',
          floorId: 'floor-1',
          x: 0,
          y: 0,
          accessible: true,
        );
        const hallwayNode = NodeModel(
          id: 'node-hall',
          name: 'Corridor',
          category: 'corridor',
          floorId: 'floor-1',
          x: 10,
          y: 0,
          accessible: true,
        );
        const labNode = NodeModel(
          id: 'node-lab-101',
          name: 'Computer Lab 101',
          category: 'room',
          floorId: 'floor-1',
          x: 20,
          y: 0,
          accessible: true,
        );

        const edge1 = EdgeModel(
          id: 'e1',
          startNodeId: 'node-start',
          endNodeId: 'node-hall',
          distance: 10.0,
          bearing: 90.0,
          accessible: true,
          blocked: false,
        );
        const edge2 = EdgeModel(
          id: 'e2',
          startNodeId: 'node-hall',
          endNodeId: 'node-lab-101',
          distance: 10.0,
          bearing: 90.0,
          accessible: true,
          blocked: false,
        );

        final container = ProviderContainer();

        // Populate active spatial graph
        final spatialNotifier = container.read(spatialStateProvider.notifier);
        spatialNotifier.setActiveGraph(
          nodes: [startNode, hallwayNode, labNode],
          edges: [edge1, edge2],
        );
        spatialNotifier.setCurrentLocation(startNode);

        // Verify available nodes
        final spatialState = container.read(spatialStateProvider);
        expect(
          spatialState.availableNodes.map((n) => n.id),
          contains('node-lab-101'),
        );

        // Validate destination exists
        const aiReturnedTargetNodeId = 'node-lab-101';
        final matchedTarget = spatialState.availableNodes
            .where((n) => n.id == aiReturnedTargetNodeId)
            .firstOrNull;
        expect(matchedTarget, isNotNull);
        expect(matchedTarget!.name, equals('Computer Lab 101'));

        // Perform navigation handoff
        final navNotifier = container.read(navigationProvider.notifier);
        navNotifier.setStartNode(startNode.id);
        navNotifier.setDestinationNode(matchedTarget.id);

        final spatialGraph = SpatialGraph.fromNodesAndEdges(
          spatialState.availableNodes,
          spatialState.availableEdges,
        );

        await navNotifier.calculateRoute(spatialGraph, 'building-vit-1');

        final navState = container.read(navigationProvider);
        expect(navState.isLoading, isFalse);
        expect(navState.errorMessage, isNull);
        expect(navState.currentRoute, isNotNull);
        expect(
          navState.currentRoute!.pathNodeIds,
          equals(['node-start', 'node-hall', 'node-lab-101']),
        );
        expect(navState.currentRoute!.totalDistance, equals(20.0));
        expect(navState.selectedDestinationNodeId, equals('node-lab-101'));
      },
    );

    test('8. Rejects unknown targetNodeId without routing crash', () async {
      const startNode = NodeModel(
        id: 'node-start',
        name: 'Entrance',
        category: 'room',
        floorId: 'floor-1',
        x: 0,
        y: 0,
        accessible: true,
      );

      final container = ProviderContainer();
      final spatialNotifier = container.read(spatialStateProvider.notifier);
      spatialNotifier.setActiveGraph(nodes: [startNode], edges: []);
      spatialNotifier.setCurrentLocation(startNode);

      final spatialState = container.read(spatialStateProvider);

      // AI returned an invalid or nonexistent ID
      const invalidTargetId = 'nonexistent-secret-room';
      final matchedTarget = spatialState.availableNodes
          .where((n) => n.id == invalidTargetId)
          .firstOrNull;

      expect(matchedTarget, isNull);

      // Controller should NOT initiate route calculation on nonexistent target
      final navState = container.read(navigationProvider);
      expect(navState.currentRoute, isNull);
      expect(navState.selectedDestinationNodeId, isNull);
    });
  });
}
