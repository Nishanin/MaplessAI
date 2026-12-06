import '../../../../core/constants/api_constants.dart';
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
      _baseUrl = baseUrl ?? ApiConstants.localhostBaseUrl;

  @override
  Future<List<MapDraft>> getDrafts() async {
    return _localDrafts.values
        .where((d) => d.lifecycleState != MapLifecycleState.published)
        .toList();
  }

  @override
  Future<List<MapDraft>> getPublishedMaps() async {
    return _localDrafts.values
        .where((d) => d.lifecycleState == MapLifecycleState.published)
        .toList();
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

    final endpoint = ApiEndpoints.versionSnapshots(_baseUrl, draft.building.id);

    // Assemble snapshot payload matching contracts/version-snapshot.schema.json
    final snapshotPayload = {
      'snapshotData': {
        'buildingId': draft.building.id,
        'building': draft.building.toJson(),
        'floor': draft.floor.toJson(),
        'floors': [draft.floor.toJson()],
        'nodes': draft.nodes.map((n) => n.toJson()).toList(),
        'edges': draft.edges.map((e) => e.toJson()).toList(),
        'semanticMetadata': draft.metadata.map((m) => m.toJson()).toList(),
      },
      'changeSummary':
          'Published indoor map for ${draft.building.name} - ${draft.floor.name}',
      'createdBy': 'nishant-creator',
      'versionTag': 'v1.0.0-${DateTime.now().millisecondsSinceEpoch}',
    };

    try {
      final response = await _apiClient.post(endpoint, snapshotPayload);

      final isSuccess =
          response['success'] == true || response['version'] != null;
      if (!isSuccess) {
        final errorMsg =
            response['message']?.toString() ??
            'Backend rejected map publication';
        final failedDraft = draft.copyWith(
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
}
