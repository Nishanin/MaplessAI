import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/models/building_model.dart';
import '../../../../core/models/edge_model.dart';
import '../../../../core/models/floor_model.dart';
import '../../../../core/models/node_model.dart';
import '../../../../core/models/semantic_metadata_model.dart';
import '../../../../core/state/spatial_state.dart';
import '../../mapping/state/mapping_controller.dart';
import '../../navigation/state/navigation_controller.dart';
import '../domain/version_diff_model.dart';
import '../domain/version_snapshot.dart';
import '../services/versioning_service.dart';

class VersioningState {
  final bool isLoading;
  final List<VersionSnapshot> history;
  final String? errorMessage;
  final String? statusMessage;
  final Map<String, dynamic>? activeDiff;
  final VersionDiffModel? activeDiffModel;

  const VersioningState({
    this.isLoading = false,
    this.history = const [],
    this.errorMessage,
    this.statusMessage,
    this.activeDiff,
    this.activeDiffModel,
  });

  VersioningState copyWith({
    bool? isLoading,
    List<VersionSnapshot>? history,
    String? errorMessage,
    String? statusMessage,
    Map<String, dynamic>? activeDiff,
    VersionDiffModel? activeDiffModel,
    bool clearActiveDiff = false,
  }) {
    return VersioningState(
      isLoading: isLoading ?? this.isLoading,
      history: history ?? this.history,
      errorMessage: errorMessage,
      statusMessage: statusMessage,
      activeDiff: clearActiveDiff ? null : (activeDiff ?? this.activeDiff),
      activeDiffModel: clearActiveDiff
          ? null
          : (activeDiffModel ?? this.activeDiffModel),
    );
  }
}

class VersioningController extends StateNotifier<VersioningState> {
  final IVersioningService _service;
  final Ref? _ref;

  VersioningController({IVersioningService? service, Ref? ref})
    : _service = service ?? VersioningService(),
      _ref = ref,
      super(const VersioningState());

  Future<void> fetchHistory(String buildingId) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final list = await _service.getVersionHistory(buildingId);
      state = state.copyWith(isLoading: false, history: list);
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  Future<void> createSnapshot(
    String buildingId,
    Map<String, dynamic> data,
    String summary,
    String author,
  ) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final snapshot = await _service.createVersion(
        buildingId,
        data,
        summary,
        author,
      );
      state = state.copyWith(
        isLoading: false,
        history: [snapshot, ...state.history],
        statusMessage: 'Snapshot v${snapshot.versionNumber} created',
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  Future<bool> rollback(
    String buildingId,
    int targetVersion,
    String author,
  ) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final serviceInstance = _service;
      if (serviceInstance is VersioningService) {
        final res = await serviceInstance.executeRollback(
          buildingId,
          targetVersion,
          author,
        );
        if (res['success'] != true) {
          state = state.copyWith(
            isLoading: false,
            errorMessage: res['message']?.toString() ?? 'Rollback failed',
          );
          return false;
        }

        await fetchHistory(buildingId);

        final newVersionObj = res['newVersion'] as Map<String, dynamic>?;
        final snapshot =
            newVersionObj?['graphSnapshot'] as Map<String, dynamic>?;
        if (snapshot != null) {
          _refreshActiveMapState(buildingId, snapshot);
        }

        state = state.copyWith(
          isLoading: false,
          statusMessage: 'Rolled back to v$targetVersion',
        );
        return true;
      }

      final success = await _service.rollbackVersion(
        buildingId,
        targetVersion,
        author,
      );
      if (success) {
        await fetchHistory(buildingId);
        state = state.copyWith(
          isLoading: false,
          statusMessage: 'Rolled back to v$targetVersion',
        );
        return true;
      }
      state = state.copyWith(isLoading: false, errorMessage: 'Rollback failed');
      return false;
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
      return false;
    }
  }

  void _refreshActiveMapState(
    String buildingId,
    Map<String, dynamic> snapshot,
  ) {
    final ref = _ref;
    if (ref == null) return;

    final rawNodes = (snapshot['nodes'] as List<dynamic>?) ?? [];
    final nodes = rawNodes
        .map((n) => NodeModel.fromJson(Map<String, dynamic>.from(n as Map)))
        .toList();

    final rawEdges = (snapshot['edges'] as List<dynamic>?) ?? [];
    final edges = rawEdges
        .map((e) => EdgeModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();

    final rawMeta = (snapshot['semanticMetadata'] as List<dynamic>?) ?? [];
    final meta = rawMeta
        .map(
          (m) => SemanticMetadataModel.fromJson(
            Map<String, dynamic>.from(m as Map),
          ),
        )
        .toList();

    BuildingModel? building;
    if (snapshot['building'] is Map) {
      building = BuildingModel.fromJson(
        Map<String, dynamic>.from(snapshot['building'] as Map),
      );
    }

    FloorModel? floor;
    if (snapshot['floor'] is Map) {
      floor = FloorModel.fromJson(
        Map<String, dynamic>.from(snapshot['floor'] as Map),
      );
    } else if (snapshot['floors'] is List &&
        (snapshot['floors'] as List).isNotEmpty) {
      floor = FloorModel.fromJson(
        Map<String, dynamic>.from((snapshot['floors'] as List).first as Map),
      );
    }

    // Refresh spatialStateProvider
    ref
        .read(spatialStateProvider.notifier)
        .setActiveGraph(
          building: building,
          floor: floor,
          nodes: nodes,
          edges: edges,
        );

    // Refresh mappingProvider
    ref
        .read(mappingProvider.notifier)
        .updateMapState(
          building: building,
          floor: floor,
          nodes: nodes,
          edges: edges,
          metadata: meta,
        );

    // Clear stale routes, endpoints, and live tracking progress on rollback
    ref.read(navigationProvider.notifier).clearRoute();
  }

  Future<VersionDiffModel?> compare(
    String buildingId,
    int baseVersion,
    int targetVersion,
  ) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final diffMap = await _service.compareVersions(
        buildingId,
        baseVersion,
        targetVersion,
      );
      final diffModel = VersionDiffModel.fromJson(diffMap);
      state = state.copyWith(
        isLoading: false,
        activeDiff: diffMap,
        activeDiffModel: diffModel,
      );
      return diffModel;
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
      return null;
    }
  }

  void clearDiff() {
    state = state.copyWith(clearActiveDiff: true);
  }

  Future<bool> deleteVersion(
    String buildingId,
    String versionId,
  ) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final serviceInstance = _service;
      if (serviceInstance is VersioningService) {
        final res = await serviceInstance.executeDeleteVersion(
          buildingId,
          versionId,
        );
        if (res['success'] != true) {
          state = state.copyWith(
            isLoading: false,
            errorMessage: res['message']?.toString() ?? 'Delete version failed',
          );
          return false;
        }
      }
      await fetchHistory(buildingId);
      state = state.copyWith(
        isLoading: false,
        statusMessage: 'Version removed from history',
      );
      return true;
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.toString(),
      );
      return false;
    }
  }
}

final versioningServiceProvider = Provider<IVersioningService>((ref) {
  return VersioningService();
});

final versioningProvider =
    StateNotifierProvider<VersioningController, VersioningState>((ref) {
      final service = ref.watch(versioningServiceProvider);
      return VersioningController(service: service, ref: ref);
    });
