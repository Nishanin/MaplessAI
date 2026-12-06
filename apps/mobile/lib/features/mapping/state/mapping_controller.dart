import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/models/building_model.dart';
import '../../../core/models/edge_model.dart';
import '../../../core/models/floor_model.dart';
import '../../../core/models/node_model.dart';
import '../../../core/models/semantic_metadata_model.dart';
import '../../../core/utils/json_utils.dart';
import '../../navigation/domain/spatial_graph.dart';
import '../../navigation/services/building_graph_assembler.dart';
import '../services/sensor_provider.dart';
import '../services/sensor_service.dart';

class MappingState {
  final bool isLoading;
  final BuildingModel? building;
  final FloorModel? currentFloor;
  final List<FloorModel> floors;
  final List<NodeModel> nodes;
  final List<EdgeModel> edges;
  final List<SemanticMetadataModel> metadata;
  final SpatialGraph? buildingGraph;
  final GraphValidationResult? graphValidation;
  final String dataSource;
  final String? selectedNodeId;
  final String? visitorCurrentNodeId; // V1 Manual Visitor Location
  final bool isRecordingWalkthrough;
  final int recordedSteps;
  final String? errorMessage;

  const MappingState({
    this.isLoading = false,
    this.building,
    this.currentFloor,
    this.floors = const [],
    this.nodes = const [],
    this.edges = const [],
    this.metadata = const [],
    this.buildingGraph,
    this.graphValidation,
    this.dataSource = 'uninitialized',
    this.selectedNodeId,
    this.visitorCurrentNodeId,
    this.isRecordingWalkthrough = false,
    this.recordedSteps = 0,
    this.errorMessage,
  });

  bool get isMultiFloor => floors.length > 1;
  bool get hasBuildingGraph =>
      buildingGraph != null && buildingGraph!.isNotEmpty;

  List<NodeModel> nodesForFloor(String floorId) =>
      List.unmodifiable(nodes.where((n) => n.floorId == floorId));

  List<EdgeModel> edgesForFloor(String floorId) {
    final floorNodeIds = nodes
        .where((n) => n.floorId == floorId)
        .map((n) => n.id)
        .toSet();
    return List.unmodifiable(
      edges.where(
        (e) =>
            floorNodeIds.contains(e.startNodeId) &&
            floorNodeIds.contains(e.endNodeId),
      ),
    );
  }

  /// Returns the building-wide [SpatialGraph], or builds one from [nodes] and [edges].
  SpatialGraph buildSpatialGraph() {
    if (buildingGraph != null && buildingGraph!.isNotEmpty) {
      return buildingGraph!;
    }
    return SpatialGraph.fromNodesAndEdges(nodes, edges);
  }

  MappingState copyWith({
    bool? isLoading,
    BuildingModel? building,
    FloorModel? currentFloor,
    List<FloorModel>? floors,
    List<NodeModel>? nodes,
    List<EdgeModel>? edges,
    List<SemanticMetadataModel>? metadata,
    SpatialGraph? buildingGraph,
    bool clearBuildingGraph = false,
    GraphValidationResult? graphValidation,
    bool clearGraphValidation = false,
    String? dataSource,
    String? selectedNodeId,
    String? visitorCurrentNodeId,
    bool? isRecordingWalkthrough,
    int? recordedSteps,
    String? errorMessage,
  }) {
    return MappingState(
      isLoading: isLoading ?? this.isLoading,
      building: building ?? this.building,
      currentFloor: currentFloor ?? this.currentFloor,
      floors: floors ?? this.floors,
      nodes: nodes ?? this.nodes,
      edges: edges ?? this.edges,
      metadata: metadata ?? this.metadata,
      buildingGraph: clearBuildingGraph
          ? null
          : (buildingGraph ?? this.buildingGraph),
      graphValidation: clearGraphValidation
          ? null
          : (graphValidation ?? this.graphValidation),
      dataSource: dataSource ?? this.dataSource,
      selectedNodeId: selectedNodeId ?? this.selectedNodeId,
      visitorCurrentNodeId: visitorCurrentNodeId ?? this.visitorCurrentNodeId,
      isRecordingWalkthrough:
          isRecordingWalkthrough ?? this.isRecordingWalkthrough,
      recordedSteps: recordedSteps ?? this.recordedSteps,
      errorMessage: errorMessage,
    );
  }
}

class MappingController extends StateNotifier<MappingState> {
  static const BuildingGraphAssembler _assembler = BuildingGraphAssembler();

  final ISensorService _sensorService;

  MappingController({ISensorService? sensorService})
    : _sensorService = sensorService ?? SensorService(),
      super(const MappingState());

  /// Loads the default bundled fixture dataset (multi-floor when available)
  /// and assembles a building-wide [SpatialGraph].
  Future<void> loadMockDataset([
    String assetPath = JsonUtils.defaultMultiFloorAsset,
  ]) async {
    await loadBuildingDataset(assetPath: assetPath);
  }

  /// Loads a building-wide dataset from a bundled fixture asset without
  /// fabricating backend persistence.
  Future<void> loadBuildingDataset({
    String assetPath = JsonUtils.defaultMultiFloorAsset,
  }) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final dataset = await JsonUtils.loadBuildingDatasetFromAsset(assetPath);
      loadDataset(
        dataset,
        dataSource: 'bundled_fixture:$assetPath',
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  /// Assembles a building-wide [SpatialGraph] from [dataset] and updates state.
  void loadDataset(
    IndoorDataset dataset, {
    String dataSource = 'bundled_fixture',
  }) {
    final assembled = _assembler.assembleFromDataset(dataset);
    state = state.copyWith(
      isLoading: false,
      building: assembled.building,
      currentFloor: dataset.floor,
      floors: assembled.floors,
      nodes: assembled.allNodes,
      edges: assembled.allEdges,
      metadata: dataset.semanticMetadata,
      buildingGraph: assembled.graph,
      graphValidation: assembled.validation,
      dataSource: dataSource,
      errorMessage: null,
    );
  }

  /// Updates active map state from a published snapshot or rollback operation
  /// and re-assembles the building-wide [SpatialGraph].
  void updateMapState({
    BuildingModel? building,
    FloorModel? floor,
    List<FloorModel>? floors,
    List<NodeModel>? nodes,
    List<EdgeModel>? edges,
    List<SemanticMetadataModel>? metadata,
    String dataSource = 'explicit_state',
  }) {
    final targetBuilding = building ?? state.building;
    final resolvedFloors = floors ??
        (floor != null ? <FloorModel>[floor] : state.floors);
    final resolvedNodes = nodes ?? state.nodes;
    final resolvedEdges = edges ?? state.edges;

    SpatialGraph? assembledGraph;
    GraphValidationResult? validation;

    if (targetBuilding != null) {
      try {
        final assembled = _assembler.assemble(
          BuildingGraphInput(
            building: targetBuilding,
            floors: resolvedFloors,
            nodes: resolvedNodes,
            edges: resolvedEdges,
          ),
          validate: false,
          strictFloorValidation: floors != null && floors.isNotEmpty,
          strictConnectorValidation: false,
        );
        assembledGraph = assembled.graph;
        validation = assembled.validation;
      } catch (_) {
        assembledGraph = null;
        validation = null;
      }
    } else if (resolvedNodes.isNotEmpty || resolvedEdges.isNotEmpty) {
      try {
        assembledGraph = SpatialGraph.fromNodesAndEdges(
          resolvedNodes,
          resolvedEdges,
        );
        validation = assembledGraph.validate();
      } catch (_) {
        assembledGraph = null;
        validation = null;
      }
    }

    state = state.copyWith(
      building: targetBuilding,
      currentFloor: floor ?? state.currentFloor,
      floors: resolvedFloors,
      nodes: resolvedNodes,
      edges: resolvedEdges,
      metadata: metadata ?? state.metadata,
      buildingGraph: assembledGraph,
      clearBuildingGraph: assembledGraph == null,
      graphValidation: validation,
      clearGraphValidation: validation == null,
      dataSource: dataSource,
      selectedNodeId: null,
    );
  }

  /// Assembles and returns a [BuildingGraphAssemblyResult] from the current
  /// mapping state without mutating source collections.
  BuildingGraphAssemblyResult? assembleCurrentBuildingGraph({
    bool validate = true,
    bool strictFloorValidation = false,
    bool strictConnectorValidation = true,
  }) {
    final building = state.building;
    if (building == null) return null;
    return _assembler.assemble(
      BuildingGraphInput(
        building: building,
        floors: state.floors,
        nodes: state.nodes,
        edges: state.edges,
        semanticMetadata: state.metadata,
      ),
      validate: validate,
      strictFloorValidation: strictFloorValidation,
      strictConnectorValidation: strictConnectorValidation,
    );
  }

  void selectNode(String? nodeId) {
    state = state.copyWith(selectedNodeId: nodeId);
  }

  /// V1 Rule: Visitor manually selects their current mapped position
  void setVisitorLocation(String nodeId) {
    state = state.copyWith(visitorCurrentNodeId: nodeId);
  }

  void startWalkthrough() {
    _sensorService.startRecording();
    state = state.copyWith(isRecordingWalkthrough: true, recordedSteps: 0);
  }

  void stopWalkthrough() {
    _sensorService.stopRecording();
    state = state.copyWith(isRecordingWalkthrough: false);
  }
}

final mappingProvider = StateNotifierProvider<MappingController, MappingState>((
  ref,
) {
  final sensorService = ref.watch(sensorServiceProvider);
  return MappingController(sensorService: sensorService);
});
