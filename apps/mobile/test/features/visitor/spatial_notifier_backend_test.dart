import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mapless_ai/core/networking/api_client.dart';
import 'package:mapless_ai/core/state/spatial_state.dart';
import 'package:mapless_ai/features/mapping/services/visitor_map_repository.dart';

void main() {
  group('SpatialController Backend Integration', () {
    const baseUrl = 'http://localhost:3000';

    test('loadBuildingsFromBackend fetches buildings and assembles selected building graph', () async {
      final client = ApiClient(
        baseUrl: baseUrl,
        client: MockClient((request) async {
          if (request.url.path == '/api/v1/mapping/buildings') {
            return http.Response(
              jsonEncode({
                'buildings': [
                  {
                    'id': 'pg-bld-1',
                    'name': 'Live PG Hall',
                    'address': '100 PG Rd',
                    'category': 'academic',
                    'latitude': 12.84,
                    'longitude': 80.15,
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/mapping/buildings/pg-bld-1/graph') {
            return http.Response(
              jsonEncode({
                'buildingId': 'pg-bld-1',
                'building': {
                  'id': 'pg-bld-1',
                  'name': 'Live PG Hall',
                  'address': '100 PG Rd',
                  'category': 'academic',
                  'latitude': 12.84,
                  'longitude': 80.15,
                },
                'floors': [
                  {
                    'id': 'pg-flr-1',
                    'buildingId': 'pg-bld-1',
                    'floorNumber': 1,
                    'name': 'Ground Floor',
                    'elevation': 0.0,
                  },
                  {
                    'id': 'pg-flr-2',
                    'buildingId': 'pg-bld-1',
                    'floorNumber': 2,
                    'name': 'Second Floor',
                    'elevation': 4.0,
                  },
                ],
                'nodes': [
                  {
                    'id': 'pg-n1',
                    'name': 'Entrance',
                    'category': 'entrance',
                    'floorId': 'pg-flr-1',
                    'x': 0,
                    'y': 0,
                    'accessible': true,
                  },
                  {
                    'id': 'pg-n2',
                    'name': 'Stairs',
                    'category': 'stairs',
                    'floorId': 'pg-flr-1',
                    'x': 10,
                    'y': 0,
                    'accessible': false,
                  },
                  {
                    'id': 'pg-n3',
                    'name': 'Seminar Hall',
                    'category': 'room',
                    'floorId': 'pg-flr-2',
                    'x': 10,
                    'y': 5,
                    'accessible': true,
                  },
                ],
                'edges': [
                  {
                    'id': 'pg-e1',
                    'startNodeId': 'pg-n1',
                    'endNodeId': 'pg-n2',
                    'distance': 10,
                    'bearing': 90,
                    'accessible': true,
                    'blocked': false,
                  },
                  {
                    'id': 'pg-e2',
                    'startNodeId': 'pg-n2',
                    'endNodeId': 'pg-n3',
                    'distance': 4,
                    'bearing': 0,
                    'accessible': false,
                    'blocked': false,
                  },
                ],
                'semanticMetadata': [],
              }),
              200,
            );
          }
          return http.Response('Not Found', 404);
        }),
      );

      final repo = ApiVisitorMapRepository(apiClient: client, baseUrl: baseUrl);
      final controller = SpatialController(
        autoInitialize: false,
        visitorMapRepository: repo,
      );

      await controller.loadBuildingsFromBackend();

      expect(controller.state.isLoading, isFalse);
      expect(controller.state.errorMessage, isNull);
      expect(controller.state.isBackendSource, isTrue);
      expect(controller.state.availableBuildings, hasLength(1));
      expect(controller.state.selectedBuilding?.id, 'pg-bld-1');
      expect(controller.state.availableFloors, hasLength(2));
      expect(controller.state.buildingNodes, hasLength(3));
      expect(controller.state.hasBuildingGraph, isTrue);
    });

    test('backend failure sets errorMessage without silently replacing with fixtures, and supports retry and explicit fixture fallback', () async {
      var shouldFail = true;
      final client = ApiClient(
        baseUrl: baseUrl,
        client: MockClient((_) async {
          if (shouldFail) {
            throw const SocketException('Backend offline');
          }
          return http.Response(jsonEncode({'buildings': []}), 200);
        }),
      );

      final repo = ApiVisitorMapRepository(apiClient: client, baseUrl: baseUrl);
      final controller = SpatialController(
        autoInitialize: false,
        visitorMapRepository: repo,
      );

      await controller.loadBuildingsFromBackend();
      expect(controller.state.isLoading, isFalse);
      expect(controller.state.errorMessage, isNotNull);
      expect(controller.state.dataSource, 'backend_error');
      expect(controller.state.canRetry, isTrue);

      // Retry succeeds with empty list
      shouldFail = false;
      await controller.loadBuildingsFromBackend();
      expect(controller.state.errorMessage, isNull);
      expect(controller.state.availableBuildings, isEmpty);
      expect(controller.state.dataSource, 'backend:empty');

      // Explicit offline fixture fallback
      await controller.loadFixtureFallback();
      expect(controller.state.isOfflineFixture, isTrue);
      expect(controller.state.availableBuildings, isNotEmpty);
    });
  });
}
