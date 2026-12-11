import '../../../../core/constants/api_constants.dart';
import '../../../../core/errors/exceptions.dart';
import '../../../../core/models/building_model.dart';
import '../../../../core/models/edge_model.dart';
import '../../../../core/models/floor_model.dart';
import '../../../../core/models/node_model.dart';
import '../../../../core/models/semantic_metadata_model.dart';
import '../../../../core/networking/api_client.dart';
import '../../../../core/networking/api_endpoints.dart';
import '../domain/creator_mapping_repository.dart';
import '../domain/map_draft_model.dart';

/// Real HTTP-based repository for Creator Mapping publishing and persistence.
/// Integrates with the MapLess AI Node.js/Express backend on port 3000.
///
/// Publishes immutable map graph snapshots conforming to:
/// - contracts/version-snapshot.schema.json
/// - contracts/building.schema.json
/// - contracts/floor.schema.json
/// - contracts/node.schema.json
/// - contracts/edge.schema.json
/// - contracts/semantic-metadata.schema.json
class ApiCreatorMappingRepository implements ICreatorMappingRepository {
  final ApiClient _apiClient;
  final String _baseUrl;
  final Map<String, MapDraft> _localDrafts = {};

  ApiCreatorMappingRepository({ApiClient? apiClient, String? baseUrl})
    : _apiClient = apiClient ?? ApiClient(),
      _baseUrl = baseUrl ?? ApiConstants.defaultBaseUrl;

  @override
  Future<List<MapDraft>> getDrafts() async {
    return _localDrafts.values
        .where((d) => d.lifecycleState != MapLifecycleState.published)
        .toList();
  }

  @override
  Future<List<MapDraft>> getPublishedMaps() async {
    final buildingsRes = await _apiClient.get(ApiEndpoints.buildings(_baseUrl));
    final rawBuildings = (buildingsRes['buildings'] as List<dynamic>?) ?? [];
    final published = <MapDraft>[];

    for (final rawB in rawBuildings) {
      final bMap = Map<String, dynamic>.from(rawB as Map);
      final building = BuildingModel.fromJson(bMap);
      final graphRes = await _apiClient.get(
        ApiEndpoints.buildingGraph(_baseUrl, building.id),
      );
      final rawFloors = (graphRes['floors'] as List<dynamic>?) ?? [];
      if (rawFloors.isEmpty) continue;

      final floor = FloorModel.fromJson(
        Map<String, dynamic>.from(rawFloors.first as Map),
      );
      final nodes = ((graphRes['nodes'] as List<dynamic>?) ?? [])
          .map((n) => NodeModel.fromJson(Map<String, dynamic>.from(n as Map)))
          .toList();
      final edges = ((graphRes['edges'] as List<dynamic>?) ?? [])
          .map((e) => EdgeModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final meta = ((graphRes['semanticMetadata'] as List<dynamic>?) ?? [])
          .map(
            (m) => SemanticMetadataModel.fromJson(
              Map<String, dynamic>.from(m as Map),
            ),
          )
          .toList();

      published.add(
        MapDraft(
          id: 'published-${building.id}-${floor.id}',
          building: building,
          floor: floor,
          nodes: nodes,
          edges: edges,
          metadata: meta,
          lifecycleState: MapLifecycleState.published,
          lastUpdated: DateTime.now(),
          isMockStored: false,
        ),
      );
    }

    return published;
  }

  @override
  Future<MapDraft?> getDraftById(String draftId) async {
    return _localDrafts[draftId];
  }

  @override
  Future<MapDraft> saveDraft(MapDraft draft) async {
    final updated = draft.copyWith(
      lastUpdated: DateTime.now(),
      isMockStored: false,
    );
    _localDrafts[updated.id] = updated;
    return updated;
  }

  @override
  Future<void> deleteDraft(String draftId) async {
    _localDrafts.remove(draftId);
  }

  @override
  Future<PublishResult> publishMap(
    MapDraft draft, {
    bool simulateFailure = false,
  }) async {
    if (simulateFailure) {
      final failedDraft = draft.copyWith(
        lifecycleState: MapLifecycleState.failed,
        failureReason: 'Simulated server publishing error for testing.',
        isMockStored: false,
      );
      _localDrafts[draft.id] = failedDraft;
      return PublishResult.failure(
        draft: failedDraft,
        isMock: false,
        error: 'Simulated server publishing error for testing.',
      );
    }

    try {
      // 1. Ensure Building exists in PostgreSQL and obtain canonical ID
      final canonicalBuilding = await _ensureBuildingPersisted(draft.building);

      // 2. Ensure Floor exists under canonical building
      final canonicalFloor = await _ensureFloorPersisted(
        canonicalBuilding.id,
        draft.floor,
      );

      // 3. Persist Nodes and Edges idempotently (backend uses upsert)
      for (final node in draft.nodes) {
        final nodePayload = {
          ...node.toJson(),
          'floorId': canonicalFloor.id,
        };
        await _apiClient.post(
          ApiEndpoints.nodes(_baseUrl, canonicalBuilding.id, canonicalFloor.id),
          nodePayload,
        );
      }

      for (final edge in draft.edges) {
        await _apiClient.post(
          ApiEndpoints.edges(_baseUrl, canonicalBuilding.id, canonicalFloor.id),
          edge.toJson(),
        );
      }

      // 4. Create immutable version snapshot against canonical building ID
      final endpoint = ApiEndpoints.versionSnapshots(
        _baseUrl,
        canonicalBuilding.id,
      );

      final snapshotPayload = {
        'snapshotData': {
          'buildingId': canonicalBuilding.id,
          'building': canonicalBuilding.toJson(),
          'floor': canonicalFloor.toJson(),
          'floors': [canonicalFloor.toJson()],
          'nodes': draft.nodes
              .map((n) => {...n.toJson(), 'floorId': canonicalFloor.id})
              .toList(),
          'edges': draft.edges.map((e) => e.toJson()).toList(),
          'semanticMetadata': draft.metadata.map((m) => m.toJson()).toList(),
        },
        'changeSummary':
            'Published indoor map for ${canonicalBuilding.name} - ${canonicalFloor.name}',
        'createdBy':
            canonicalBuilding.metadata['createdBy']?.toString() ?? 'nishant-creator',
        'versionTag': 'v1.0.0-${DateTime.now().millisecondsSinceEpoch}',
      };

      final response = await _apiClient.post(endpoint, snapshotPayload);

      final isSuccess =
          response['success'] == true || response['version'] != null;
      if (!isSuccess) {
        final errorMsg =
            response['message']?.toString() ??
            'Backend rejected map publication';
        final failedDraft = draft.copyWith(
          building: canonicalBuilding,
          floor: canonicalFloor,
          lifecycleState: MapLifecycleState.failed,
          failureReason: errorMsg,
          isMockStored: false,
        );
        _localDrafts[draft.id] = failedDraft;
        return PublishResult.failure(
          draft: failedDraft,
          isMock: false,
          error: errorMsg,
        );
      }

      final versionObj = response['version'] as Map<String, dynamic>?;
      final versionTag = versionObj?['versionTag'] ?? 'v1.0.0';

      final publishedDraft = draft.copyWith(
        building: canonicalBuilding,
        floor: canonicalFloor,
        lifecycleState: MapLifecycleState.published,
        lastUpdated: DateTime.now(),
        clearFailureReason: true,
        isMockStored: false,
      );

      _localDrafts[draft.id] = publishedDraft;

      return PublishResult.success(
        draft: publishedDraft,
        isMock: false,
        message: 'Map successfully published to backend ($versionTag).',
      );
    } catch (e) {
      final errorMsg = e.toString();
      final failedDraft = draft.copyWith(
        lifecycleState: MapLifecycleState.failed,
        failureReason: errorMsg,
        isMockStored: false,
      );
      _localDrafts[draft.id] = failedDraft;

      // DO NOT silently fallback to mock!
      return PublishResult.failure(
        draft: failedDraft,
        isMock: false,
        error: errorMsg,
      );
    }
  }

  Future<BuildingModel> _ensureBuildingPersisted(BuildingModel building) async {
    try {
      final res = await _apiClient.post(
        ApiEndpoints.buildings(_baseUrl),
        building.toJson(),
      );
      final raw = res['building'];
      return raw is Map<String, dynamic>
          ? BuildingModel.fromJson(raw)
          : building;
    } on NetworkException catch (e) {
      if (e.statusCode == 409) {
        final res = await _apiClient.put(
          ApiEndpoints.building(_baseUrl, building.id),
          building.toJson(),
        );
        final raw = res['building'];
        return raw is Map<String, dynamic>
            ? BuildingModel.fromJson(raw)
            : building;
      }
      rethrow;
    }
  }

  Future<FloorModel> _ensureFloorPersisted(
    String buildingId,
    FloorModel floor,
  ) async {
    final floorPayload = {
      ...floor.toJson(),
      'buildingId': buildingId,
    };
    try {
      final res = await _apiClient.post(
        ApiEndpoints.floors(_baseUrl, buildingId),
        floorPayload,
      );
      final raw = res['floor'];
      if (raw is Map<String, dynamic>) {
        return FloorModel.fromJson(raw);
      }
      return FloorModel(
        id: floor.id,
        buildingId: buildingId,
        floorNumber: floor.floorNumber,
        name: floor.name,
        elevation: floor.elevation,
        metadata: floor.metadata,
      );
    } on NetworkException catch (e) {
      if (e.statusCode == 409) {
        final res = await _apiClient.put(
          ApiEndpoints.floor(_baseUrl, buildingId, floor.id),
          floorPayload,
        );
        final raw = res['floor'];
        if (raw is Map<String, dynamic>) {
          return FloorModel.fromJson(raw);
        }
        return FloorModel(
          id: floor.id,
          buildingId: buildingId,
          floorNumber: floor.floorNumber,
          name: floor.name,
          elevation: floor.elevation,
          metadata: floor.metadata,
        );
      }
      rethrow;
    }
  }

  @override
  Future<BuildingModel> unpublishBuilding(String buildingId) async {
    final res = await _apiClient.post(
      ApiEndpoints.unpublishBuilding(_baseUrl, buildingId),
      const <String, dynamic>{},
    );
    final raw = res['building'];
    if (raw is Map) {
      final updated = BuildingModel.fromJson(Map<String, dynamic>.from(raw));
      _updateLocalBuilding(updated, unpublish: true);
      return updated;
    }
    throw const NetworkException('Malformed unpublish response: missing building object');
  }

  @override
  Future<void> deleteFloor(String buildingId, String floorId) async {
    await _apiClient.delete(ApiEndpoints.floor(_baseUrl, buildingId, floorId));
    _localDrafts.removeWhere(
      (_, d) => d.building.id == buildingId && d.floor.id == floorId,
    );
  }

  @override
  Future<void> deleteBuilding(String buildingId) async {
    await _apiClient.delete(ApiEndpoints.building(_baseUrl, buildingId));
    _localDrafts.removeWhere((_, d) => d.building.id == buildingId);
  }

  @override
  Future<BuildingQrInfo> generateBuildingQr(
    String buildingId, {
    String? floorId,
    bool regenerate = false,
  }) async {
    final payload = <String, dynamic>{
      if (floorId != null && floorId.isNotEmpty) 'floorId': floorId,
      if (regenerate) 'regenerate': true,
    };
    final res = await _apiClient.post(
      ApiEndpoints.generateBuildingQr(_baseUrl, buildingId),
      payload,
    );
    final rawBuilding = res['building'];
    final building = rawBuilding is Map
        ? BuildingModel.fromJson(Map<String, dynamic>.from(rawBuilding))
        : null;
    if (building != null) {
      _updateLocalBuilding(building);
    }
    final publicMapId = res['publicMapId']?.toString() ?? '';
    final shareUrl = res['shareUrl']?.toString() ?? '';
    if (publicMapId.isEmpty || shareUrl.isEmpty) {
      throw const NetworkException('Malformed QR response: missing publicMapId or shareUrl');
    }
    return BuildingQrInfo(
      buildingId: res['buildingId']?.toString() ?? buildingId,
      publicMapId: publicMapId,
      qrEnabled: res['qrEnabled'] == true,
      qrFloorId: res['qrFloorId']?.toString(),
      shareUrl: shareUrl,
      deepLink: res['deepLink']?.toString(),
      building: building,
    );
  }

  @override
  Future<BuildingModel> revokeBuildingQr(String buildingId) async {
    final res = await _apiClient.delete(
      ApiEndpoints.revokeBuildingQr(_baseUrl, buildingId),
    );
    final raw = res['building'];
    if (raw is Map) {
      final updated = BuildingModel.fromJson(Map<String, dynamic>.from(raw));
      _updateLocalBuilding(updated);
      return updated;
    }
    throw const NetworkException('Malformed revoke QR response: missing building object');
  }

  void _updateLocalBuilding(BuildingModel updated, {bool unpublish = false}) {
    for (final entry in _localDrafts.entries.toList()) {
      if (entry.value.building.id == updated.id) {
        _localDrafts[entry.key] = entry.value.copyWith(
          building: updated,
          lifecycleState: unpublish ? MapLifecycleState.draft : entry.value.lifecycleState,
        );
      }
    }
  }
}
