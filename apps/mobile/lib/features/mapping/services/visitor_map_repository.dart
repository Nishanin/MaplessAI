import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/api_constants.dart';
import '../../../core/errors/exceptions.dart';
import '../../../core/models/building_model.dart';
import '../../../core/models/edge_model.dart';
import '../../../core/models/floor_model.dart';
import '../../../core/models/node_model.dart';
import '../../../core/models/semantic_metadata_model.dart';
import '../../../core/networking/api_client.dart';
import '../../../core/networking/api_endpoints.dart';
import '../../../core/state/auth_state.dart';

class VisitorBuildingGraph {
  final BuildingModel building;
  final List<FloorModel> floors;
  final List<NodeModel> nodes;
  final List<EdgeModel> edges;
  final List<SemanticMetadataModel> semanticMetadata;

  const VisitorBuildingGraph({
    required this.building,
    required this.floors,
    required this.nodes,
    required this.edges,
    this.semanticMetadata = const [],
  });
}

class PublicMapResolution {
  final String publicMapId;
  final BuildingModel building;
  final List<FloorModel> floors;
  final String? defaultFloorId;
  final List<NodeModel> nodes;
  final List<EdgeModel> edges;
  final List<SemanticMetadataModel> semanticMetadata;
  final String? shareUrl;

  const PublicMapResolution({
    required this.publicMapId,
    required this.building,
    required this.floors,
    this.defaultFloorId,
    required this.nodes,
    required this.edges,
    this.semanticMetadata = const [],
    this.shareUrl,
  });
}

abstract class VisitorMapRepository {
  Future<List<BuildingModel>> fetchBuildings();
  Future<VisitorBuildingGraph> fetchBuildingGraph(
    String buildingId, {
    BuildingModel? fallbackBuilding,
  });
  Future<PublicMapResolution> resolvePublicMap(String publicMapId);
}

class ApiVisitorMapRepository implements VisitorMapRepository {
  final ApiClient _apiClient;
  final String _baseUrl;

  ApiVisitorMapRepository({ApiClient? apiClient, String? baseUrl})
      : _apiClient = apiClient ?? ApiClient(),
        _baseUrl = baseUrl ?? apiClient?.baseUrl ?? ApiConstants.defaultBaseUrl;

  @override
  Future<List<BuildingModel>> fetchBuildings() async {
    final json = await _apiClient.get(ApiEndpoints.buildings(_baseUrl));
    final rawBuildings = json['buildings'];
    if (rawBuildings == null) {
      throw const NetworkException('Malformed buildings response: missing "buildings" list');
    }
    if (rawBuildings is! List) {
      throw const NetworkException('Malformed buildings response: "buildings" must be a list');
    }

    try {
      return rawBuildings
          .map((item) => BuildingModel.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList();
    } catch (e) {
      if (e is AppException) rethrow;
      throw NetworkException('Malformed building entry in response: $e');
    }
  }

  @override
  Future<VisitorBuildingGraph> fetchBuildingGraph(
    String buildingId, {
    BuildingModel? fallbackBuilding,
  }) async {
    final json = await _apiClient.get(ApiEndpoints.buildingGraph(_baseUrl, buildingId));

    final rawFloors = json['floors'];
    final rawNodes = json['nodes'];
    final rawEdges = json['edges'];
    if (rawFloors is! List || rawNodes is! List || rawEdges is! List) {
      throw const NetworkException(
        'Malformed building graph response: floors, nodes, and edges lists are required',
      );
    }

    try {
      final rawBuilding = json['building'];
      final BuildingModel building;
      if (rawBuilding is Map) {
        building = BuildingModel.fromJson(Map<String, dynamic>.from(rawBuilding));
      } else if (fallbackBuilding != null) {
        building = fallbackBuilding;
      } else {
        throw const NetworkException('Malformed building graph response: missing building object');
      }

      final floors = rawFloors
          .map((f) => FloorModel.fromJson(Map<String, dynamic>.from(f as Map)))
          .toList();
      final nodes = rawNodes
          .map((n) => NodeModel.fromJson(Map<String, dynamic>.from(n as Map)))
          .toList();
      final rawEdgesList = rawEdges
          .map((e) => EdgeModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final edges = ensureBidirectionalEdges(rawEdgesList);
      final rawMeta = json['semanticMetadata'];
      final metadata = rawMeta is List
          ? rawMeta
              .map((m) => SemanticMetadataModel.fromJson(Map<String, dynamic>.from(m as Map)))
              .toList()
          : const <SemanticMetadataModel>[];

      return VisitorBuildingGraph(
        building: building,
        floors: floors,
        nodes: nodes,
        edges: edges,
        semanticMetadata: metadata,
      );
    } catch (e) {
      if (e is AppException) rethrow;
      throw NetworkException('Failed to parse building graph response: $e');
    }
  }

  static final RegExp _publicMapIdPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{3,63}$');

  /// Extracts a canonical `publicMapId` from a scanned QR URL, deep link, or raw ID.
  /// Returns `null` if the input is empty, malformed, or not a valid MapLess QR payload.
  static String? extractPublicMapId(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.contains('://') || trimmed.startsWith('http:') || trimmed.startsWith('https:')) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null || uri.scheme.isEmpty) return null;

      final scheme = uri.scheme.toLowerCase();
      if (scheme == 'http' || scheme == 'https') {
        if (uri.host.isEmpty) return null;
        final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
        // Match /map/<id> or /api/v1/public/maps/<id>
        String? candidate;
        if (segments.length >= 2 && segments[segments.length - 2] == 'map') {
          candidate = segments.last;
        } else if (segments.length >= 2 && segments[segments.length - 2] == 'maps') {
          candidate = segments.last;
        }
        if (candidate != null && _publicMapIdPattern.hasMatch(candidate)) {
          return candidate;
        }
        return null;
      }

      if (scheme == 'mapless') {
        final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
        if (uri.host.toLowerCase() == 'map' &&
            segments.length == 1 &&
            _publicMapIdPattern.hasMatch(segments.first)) {
          return segments.first;
        }
        return null;
      }

      return null;
    }

    if (trimmed.contains('/') || trimmed.contains('?') || trimmed.contains(' ')) {
      return null;
    }

    return _publicMapIdPattern.hasMatch(trimmed) ? trimmed : null;
  }

  @override
  Future<PublicMapResolution> resolvePublicMap(String publicMapId) async {
    final json = await _apiClient.get(ApiEndpoints.publicMap(_baseUrl, publicMapId));
    final rawBuilding = json['building'];
    final rawFloors = json['floors'];
    final rawNodes = json['nodes'];
    final rawEdges = json['edges'];

    if (rawBuilding is! Map || rawFloors is! List || rawNodes is! List || rawEdges is! List) {
      throw const NetworkException(
        'Malformed public map response: building, floors, nodes, and edges are required',
      );
    }

    try {
      final building = BuildingModel.fromJson(Map<String, dynamic>.from(rawBuilding));
      final floors = rawFloors
          .map((f) => FloorModel.fromJson(Map<String, dynamic>.from(f as Map)))
          .toList();
      final nodes = rawNodes
          .map((n) => NodeModel.fromJson(Map<String, dynamic>.from(n as Map)))
          .toList();
      final rawEdgesList = rawEdges
          .map((e) => EdgeModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final edges = ensureBidirectionalEdges(rawEdgesList);
      final rawMeta = json['semanticMetadata'];
      final metadata = rawMeta is List
          ? rawMeta
              .map((m) => SemanticMetadataModel.fromJson(Map<String, dynamic>.from(m as Map)))
              .toList()
          : const <SemanticMetadataModel>[];

      return PublicMapResolution(
        publicMapId: json['publicMapId']?.toString() ?? publicMapId,
        building: building,
        floors: floors,
        defaultFloorId: json['defaultFloorId']?.toString(),
        nodes: nodes,
        edges: edges,
        semanticMetadata: metadata,
        shareUrl: json['shareUrl']?.toString(),
      );
    } catch (e) {
      if (e is AppException) rethrow;
      throw NetworkException('Failed to parse public map response: $e');
    }
  }

  /// Ensures bidirectional traversability for undirected indoor walkways by
  /// adding a matching reverse [EdgeModel] whenever an edge is not explicitly
  /// marked one-way and no reverse edge already exists.
  static List<EdgeModel> ensureBidirectionalEdges(List<EdgeModel> edges) {
    final existingPairs = <String>{
      for (final e in edges) '${e.startNodeId}->${e.endNodeId}',
    };
    final result = <EdgeModel>[...edges];
    for (final e in edges) {
      if (e.startNodeId == e.endNodeId) continue;
      final isOneWay = e.metadata['oneWay'] == true ||
          e.metadata['bidirectional'] == false ||
          e.metadata['direction'] == 'one_way';
      if (isOneWay) continue;

      final reverseKey = '${e.endNodeId}->${e.startNodeId}';
      if (existingPairs.contains(reverseKey)) continue;

      existingPairs.add(reverseKey);
      result.add(
        EdgeModel(
          id: '${e.id}-rev',
          startNodeId: e.endNodeId,
          endNodeId: e.startNodeId,
          distance: e.distance,
          bearing: (e.bearing + 180.0) % 360.0,
          accessible: e.accessible,
          blocked: e.blocked,
          metadata: {
            ...e.metadata,
            'reverseOf': e.id,
            'synthesizedBidirectional': true,
          },
        ),
      );
    }
    return result;
  }
}

final visitorMapRepositoryProvider = Provider<VisitorMapRepository>((ref) {
  final apiClient = ref.watch(apiClientProvider);
  return ApiVisitorMapRepository(apiClient: apiClient);
});
