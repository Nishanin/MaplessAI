import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mapless_ai/core/errors/exceptions.dart';
import 'package:mapless_ai/core/models/building_model.dart';
import 'package:mapless_ai/core/networking/api_client.dart';
import 'package:mapless_ai/features/mapping/services/visitor_map_repository.dart';

void main() {
  group('ApiVisitorMapRepository', () {
    const baseUrl = 'http://localhost:3000';

    test('fetchBuildings parses successful backend response', () async {
      final client = ApiClient(
        baseUrl: baseUrl,
        client: MockClient((request) async {
          expect(request.url.toString(), '$baseUrl/api/v1/mapping/buildings');
          return http.Response(
            jsonEncode({
              'buildings': [
                {
                  'id': 'bld-1',
                  'name': 'Engineering Hall',
                  'address': '100 Campus Way',
                  'category': 'academic',
                  'latitude': 12.84,
                  'longitude': 80.15,
                  'metadata': {'floors': 2},
                }
              ],
            }),
            200,
          );
        }),
      );

      final repo = ApiVisitorMapRepository(apiClient: client, baseUrl: baseUrl);
      final buildings = await repo.fetchBuildings();

      expect(buildings, hasLength(1));
      expect(buildings.first.id, 'bld-1');
      expect(buildings.first.name, 'Engineering Hall');
    });

    test('fetchBuildings handles empty building list cleanly', () async {
      final client = ApiClient(
        baseUrl: baseUrl,
        client: MockClient((_) async => http.Response(jsonEncode({'buildings': []}), 200)),
      );
      final repo = ApiVisitorMapRepository(apiClient: client, baseUrl: baseUrl);

      final buildings = await repo.fetchBuildings();
      expect(buildings, isEmpty);
    });

    test('fetchBuildingGraph parses building, floors, nodes, edges, and semantic metadata', () async {
      final client = ApiClient(
        baseUrl: baseUrl,
        client: MockClient((request) async {
          expect(request.url.toString(), '$baseUrl/api/v1/mapping/buildings/bld-1/graph');
          return http.Response(
            jsonEncode({
              'buildingId': 'bld-1',
              'building': {
                'id': 'bld-1',
                'name': 'Engineering Hall',
                'address': '100 Campus Way',
                'category': 'academic',
                'latitude': 12.84,
                'longitude': 80.15,
              },
              'floors': [
                {
                  'id': 'flr-1',
                  'buildingId': 'bld-1',
                  'floorNumber': 1,
                  'name': 'Ground Floor',
                  'elevation': 0.0,
                }
              ],
              'nodes': [
                {
                  'id': 'n-1',
                  'name': 'Main Entrance',
                  'category': 'entrance',
                  'floorId': 'flr-1',
                  'x': 0,
                  'y': 0,
                  'accessible': true,
                }
              ],
              'edges': [],
              'semanticMetadata': [
                {
                  'entityId': 'n-1',
                  'entityType': 'node',
                  'tags': ['entry'],
                }
              ],
            }),
            200,
          );
        }),
      );

      final repo = ApiVisitorMapRepository(apiClient: client, baseUrl: baseUrl);
      final graph = await repo.fetchBuildingGraph('bld-1');

      expect(graph.building.id, 'bld-1');
      expect(graph.floors, hasLength(1));
      expect(graph.nodes, hasLength(1));
      expect(graph.edges, isEmpty);
      expect(graph.semanticMetadata, hasLength(1));
    });

    test('fetchBuildingGraph supports empty graph lists', () async {
      const fallback = BuildingModel(
        id: 'bld-empty',
        name: 'Empty Hall',
        address: 'Addr',
        category: 'academic',
        latitude: 0,
        longitude: 0,
      );
      final client = ApiClient(
        baseUrl: baseUrl,
        client: MockClient((_) async => http.Response(
              jsonEncode({'floors': [], 'nodes': [], 'edges': []}),
              200,
            )),
      );
      final repo = ApiVisitorMapRepository(apiClient: client, baseUrl: baseUrl);
      final graph = await repo.fetchBuildingGraph('bld-empty', fallbackBuilding: fallback);

      expect(graph.building.id, 'bld-empty');
      expect(graph.floors, isEmpty);
      expect(graph.nodes, isEmpty);
      expect(graph.edges, isEmpty);
    });

    test('throws NetworkException on 401 unauthorized, 500 server error, network failure, and malformed JSON', () async {
      final unauthRepo = ApiVisitorMapRepository(
        apiClient: ApiClient(
          baseUrl: baseUrl,
          client: MockClient((_) async => http.Response(
                jsonEncode({'error': {'message': 'Unauthorized'}}),
                401,
              )),
        ),
        baseUrl: baseUrl,
      );
      await expectLater(
        unauthRepo.fetchBuildings(),
        throwsA(isA<NetworkException>().having((e) => e.statusCode, 'statusCode', 401)),
      );

      final serverErrRepo = ApiVisitorMapRepository(
        apiClient: ApiClient(
          baseUrl: baseUrl,
          client: MockClient((_) async => http.Response(
                jsonEncode({'error': {'message': 'Internal error'}}),
                500,
              )),
        ),
        baseUrl: baseUrl,
      );
      await expectLater(
        serverErrRepo.fetchBuildings(),
        throwsA(isA<NetworkException>().having((e) => e.statusCode, 'statusCode', 500)),
      );

      final socketErrRepo = ApiVisitorMapRepository(
        apiClient: ApiClient(
          baseUrl: baseUrl,
          client: MockClient((_) async => throw const SocketException('Connection refused')),
        ),
        baseUrl: baseUrl,
      );
      await expectLater(
        socketErrRepo.fetchBuildings(),
        throwsA(isA<NetworkException>().having((e) => e.code, 'code', 'SOCKET_ERROR')),
      );

      final malformedRepo = ApiVisitorMapRepository(
        apiClient: ApiClient(
          baseUrl: baseUrl,
          client: MockClient((_) async => http.Response('{not-valid-json', 200)),
        ),
        baseUrl: baseUrl,
      );
      await expectLater(malformedRepo.fetchBuildings(), throwsA(isA<NetworkException>()));
    });
  });
}
