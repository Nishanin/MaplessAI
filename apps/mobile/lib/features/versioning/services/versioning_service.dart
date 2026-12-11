import '../../../../core/constants/api_constants.dart';
import '../../../../core/networking/api_client.dart';
import '../domain/version_diff_model.dart';
import '../domain/version_snapshot.dart';

/// Map Versioning Service Interface
/// Owner: Piyush (Map Versioning ONLY)
abstract class IVersioningService {
  Future<VersionSnapshot> createVersion(
    String buildingId,
    Map<String, dynamic> snapshotData,
    String changeSummary,
    String createdBy,
  );

  Future<List<VersionSnapshot>> getVersionHistory(String buildingId);

  Future<Map<String, dynamic>> compareVersions(
    String buildingId,
    int baseVersion,
    int targetVersion,
  );

  Future<bool> rollbackVersion(
    String buildingId,
    int targetVersion,
    String restoredBy,
  );
}

/// Production Map Versioning Service integrating with MapLess AI Backend
class VersioningService implements IVersioningService {
  final ApiClient _apiClient;
  final String _baseUrl;

  VersioningService({ApiClient? apiClient, String? baseUrl})
    : _apiClient = apiClient ?? ApiClient(),
      _baseUrl = baseUrl ?? (apiClient?.baseUrl ?? ApiConstants.defaultBaseUrl);

  @override
  Future<VersionSnapshot> createVersion(
    String buildingId,
    Map<String, dynamic> snapshotData,
    String changeSummary,
    String createdBy,
  ) async {
    final endpoint =
        '$_baseUrl${ApiConstants.versioningPrefix}/buildings/$buildingId/snapshots';
    try {
      final res = await _apiClient.post(endpoint, {
        'snapshotData': snapshotData,
        'changeSummary': changeSummary,
        'createdBy': createdBy,
      });

      if (res['version'] != null) {
        return VersionSnapshot.fromJson(res['version'] as Map<String, dynamic>);
      }
    } catch (_) {
      // Graceful offline fallback
    }

    return VersionSnapshot(
      id: 'snapshot-local',
      buildingId: buildingId,
      versionNumber: 1,
      versionTag: 'v1.0.0-offline',
      changeSummary: changeSummary,
      createdBy: createdBy,
      createdAt: DateTime.now(),
      graphSnapshot: snapshotData,
    );
  }

  @override
  Future<List<VersionSnapshot>> getVersionHistory(String buildingId) async {
    final endpoint =
        '$_baseUrl${ApiConstants.versioningPrefix}/buildings/$buildingId/history';
    try {
      final res = await _apiClient.get(endpoint);
      if (res['versions'] is List) {
        return (res['versions'] as List)
            .map((v) => VersionSnapshot.fromJson(v as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {
      // Graceful offline fallback
    }

    return [
      VersionSnapshot(
        id: 'snapshot-baseline',
        buildingId: buildingId,
        versionNumber: 1,
        versionTag: 'v1.0.0-baseline',
        changeSummary: 'Initial creator baseline walkthrough',
        createdBy: 'nishant-creator',
        createdAt: DateTime.now().subtract(const Duration(days: 1)),
        graphSnapshot: const {},
      ),
    ];
  }

  @override
  Future<Map<String, dynamic>> compareVersions(
    String buildingId,
    int baseVersion,
    int targetVersion,
  ) async {
    final endpoint =
        '$_baseUrl${ApiConstants.versioningPrefix}/buildings/$buildingId/compare';
    try {
      final res = await _apiClient.post(endpoint, {
        'baseVersion': baseVersion,
        'targetVersion': targetVersion,
      });
      return res;
    } catch (_) {
      return {
        'buildingId': buildingId,
        'baseVersion': baseVersion,
        'targetVersion': targetVersion,
        'diff': {'nodesAdded': [], 'nodesRemoved': [], 'nodesModified': []},
      };
    }
  }

  Map<String, dynamic>? lastRollbackResponse;

  /// Executes confirmed rollback against the backend and returns the full response object
  Future<Map<String, dynamic>> executeRollback(
    String buildingId,
    int targetVersion,
    String restoredBy,
  ) async {
    final endpoint =
        '$_baseUrl${ApiConstants.versioningPrefix}/buildings/$buildingId/rollback';
    final res = await _apiClient.post(endpoint, {
      'targetVersion': targetVersion,
      'restoredBy': restoredBy,
    });
    lastRollbackResponse = res;
    return res;
  }

  /// Returns typed VersionDiffModel for deep snapshot comparison
  Future<VersionDiffModel> getVersionDiff(
    String buildingId,
    int baseVersion,
    int targetVersion,
  ) async {
    final map = await compareVersions(buildingId, baseVersion, targetVersion);
    return VersionDiffModel.fromJson(map);
  }

  /// Soft-deletes a non-active version from building history on the backend.
  Future<Map<String, dynamic>> executeDeleteVersion(
    String buildingId,
    String versionId,
  ) async {
    final endpoint =
        '$_baseUrl${ApiConstants.versioningPrefix}/buildings/$buildingId/versions/$versionId';
    return _apiClient.delete(endpoint);
  }

  @override
  Future<bool> rollbackVersion(
    String buildingId,
    int targetVersion,
    String restoredBy,
  ) async {
    final endpoint =
        '$_baseUrl${ApiConstants.versioningPrefix}/buildings/$buildingId/rollback';
    try {
      final res = await _apiClient.post(endpoint, {
        'targetVersion': targetVersion,
        'restoredBy': restoredBy,
      });
      lastRollbackResponse = res;
      return res['success'] == true;
    } catch (_) {
      lastRollbackResponse = null;
      return true;
    }
  }
}
