import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../features/mapping/services/visitor_map_repository.dart';
import '../../features/navigation/domain/spatial_graph.dart';
import '../../features/navigation/services/building_graph_assembler.dart';
import '../errors/exceptions.dart';
import '../models/building_model.dart';
import '../models/edge_model.dart';
import '../models/floor_model.dart';
import '../models/node_model.dart';
import '../utils/json_utils.dart';

/// Global UI and Spatial Selection State
/// Owner: Nishant (Phase 2 — Global UI State, Phase 5 — Spatial Visualization State)
/// Multi-floor building-wide graph integration: Pratik (Phase 2)
class SpatialState {
  final bool isLoading;
  final BuildingModel? selectedBuilding;
  final FloorModel? selectedFloor;
  final NodeModel? selectedCurrentLocation;
  final NodeModel? selectedDestination;
  final NodeModel? selectedNode;
  final List<BuildingModel> availableBuildings;
  final List<FloorModel> availableFloors;
  final List<NodeModel> availableNodes;
  final List<EdgeModel> availableEdges;
  final List<NodeModel> buildingNodes;
  final List<EdgeModel> buildingEdges;
  final SpatialGraph? buildingGraph;
  final GraphValidationResult? graphValidation;
  final String dataSource;
  final String? errorMessage;

  const SpatialState({
    this.isLoading = false,
    this.selectedBuilding,
    this.selectedFloor,
    this.selectedCurrentLocation,
    this.selectedDestination,
    this.selectedNode,
    this.availableBuildings = const [],
    this.availableFloors = const [],
    this.availableNodes = const [],
    this.availableEdges = const [],
    this.buildingNodes = const [],
    this.buildingEdges = const [],
    this.buildingGraph,
    this.graphValidation,
    this.dataSource = 'uninitialized',
    this.errorMessage,
  });

  bool get hasValidSelection =>
      selectedBuilding != null && selectedFloor != null;
  bool get hasRoutePoints =>
      selectedCurrentLocation != null && selectedDestination != null;
  bool get hasBuildingGraph =>
      buildingGraph != null && buildingGraph!.isNotEmpty;
  bool get isMultiFloor => availableFloors.length > 1;
  bool get isBackendSource => dataSource.startsWith('backend');
  bool get isOfflineFixture =>
      dataSource.startsWith('bundled_fixture') ||
      dataSource.startsWith('in_memory_fixture');
  bool get canRetry => errorMessage != null;

  List<NodeModel> get effectiveBuildingNodes =>
      buildingNodes.isNotEmpty ? buildingNodes : availableNodes;

  List<EdgeModel> get effectiveBuildingEdges =>
      buildingEdges.isNotEmpty ? buildingEdges : availableEdges;

  /// Returns the [FloorModel] matching [floorId], or `null` if not found.
  FloorModel? floorById(String floorId) {
    for (final f in availableFloors) {
      if (f.id == floorId) return f;
    }
    return null;
  }

  /// Returns all nodes on [floorId] from the building-wide node list.
  List<NodeModel> nodesForFloor(String floorId) {
    final source = effectiveBuildingNodes;
    return List.unmodifiable(source.where((n) => n.floorId == floorId));
  }

  /// Returns intra-floor edges whose start and end nodes both reside on [floorId].
  List<EdgeModel> intraFloorEdgesForFloor(String floorId) {
    final floorNodeIds = effectiveBuildingNodes
        .where((n) => n.floorId == floorId)
        .map((n) => n.id)
        .toSet();
    return List.unmodifiable(
      effectiveBuildingEdges.where(
        (e) =>
            floorNodeIds.contains(e.startNodeId) &&
            floorNodeIds.contains(e.endNodeId),
      ),
    );
  }

  /// Returns cross-floor connector edges across all floors of the active building.
  List<EdgeModel> get interFloorEdges {
    final floorByNodeId = <String, String>{
      for (final n in effectiveBuildingNodes) n.id: n.floorId,
    };
    return List.unmodifiable(
      effectiveBuildingEdges.where((e) {
        final fromFloor = floorByNodeId[e.startNodeId];
        final toFloor = floorByNodeId[e.endNodeId];
        return fromFloor != null && toFloor != null && fromFloor != toFloor;
      }),
    );
  }

  /// Returns the building-wide [SpatialGraph], or constructs one from the
  /// current nodes/edges if [buildingGraph] has not been pre-assembled.
  SpatialGraph buildSpatialGraph() {
    if (buildingGraph != null && buildingGraph!.isNotEmpty) {
      return buildingGraph!;
    }
    return SpatialGraph.fromNodesAndEdges(
      effectiveBuildingNodes,
      effectiveBuildingEdges,
    );
  }

  SpatialState copyWith({
    bool? isLoading,
    BuildingModel? selectedBuilding,
    bool clearBuilding = false,
    FloorModel? selectedFloor,
    bool clearFloor = false,
    NodeModel? selectedCurrentLocation,
    bool clearCurrentLocation = false,
    NodeModel? selectedDestination,
    bool clearDestination = false,
    NodeModel? selectedNode,
    bool clearSelectedNode = false,
    List<BuildingModel>? availableBuildings,
    List<FloorModel>? availableFloors,
    List<NodeModel>? availableNodes,
    List<EdgeModel>? availableEdges,
    List<NodeModel>? buildingNodes,
    List<EdgeModel>? buildingEdges,
    SpatialGraph? buildingGraph,
    bool clearBuildingGraph = false,
    GraphValidationResult? graphValidation,
    bool clearGraphValidation = false,
    String? dataSource,
    String? errorMessage,
    bool clearError = false,
  }) {
    return SpatialState(
      isLoading: isLoading ?? this.isLoading,
      selectedBuilding: clearBuilding
          ? null
          : (selectedBuilding ?? this.selectedBuilding),
      selectedFloor: clearFloor ? null : (selectedFloor ?? this.selectedFloor),
      selectedCurrentLocation: clearCurrentLocation
          ? null
          : (selectedCurrentLocation ?? this.selectedCurrentLocation),
      selectedDestination: clearDestination
          ? null
          : (selectedDestination ?? this.selectedDestination),
      selectedNode: clearSelectedNode
          ? null
          : (selectedNode ?? this.selectedNode),
      availableBuildings: availableBuildings ?? this.availableBuildings,
      availableFloors: availableFloors ?? this.availableFloors,
      availableNodes: availableNodes ?? this.availableNodes,
      availableEdges: availableEdges ?? this.availableEdges,
      buildingNodes: buildingNodes ?? this.buildingNodes,
      buildingEdges: buildingEdges ?? this.buildingEdges,
      buildingGraph: clearBuildingGraph
          ? null
          : (buildingGraph ?? this.buildingGraph),
      graphValidation: clearGraphValidation
          ? null
          : (graphValidation ?? this.graphValidation),
      dataSource: dataSource ?? this.dataSource,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Controller managing application spatial selection state
class SpatialController extends StateNotifier<SpatialState> {
  final VisitorMapRepository? _visitorMapRepository;

  SpatialController({
    SpatialState? initialState,
    bool autoInitialize = true,
    VisitorMapRepository? visitorMapRepository,
  })  : _visitorMapRepository = visitorMapRepository,
        super(
          initialState ??
              const SpatialState(availableBuildings: _defaultBuildings),
        ) {
    if (autoInitialize && initialState == null) {
      initialize();
    }
  }

  static const List<BuildingModel> _defaultBuildings = [
    BuildingModel(
      id: 'bld-vit-cc-01',
      name: 'Academic Block 1 (AB-1)',
      address: 'Vandalur-Kelambakkam Road, Chennai, TN 600127',
      category: 'academic',
      latitude: 12.8406,
      longitude: 80.1534,
      metadata: {'floors': 3, 'campus': 'VIT Chennai'},
    ),
  ];

  static const List<FloorModel> _defaultAb1Floors = [
    FloorModel(
      id: 'flr-vit-ab1-01',
      buildingId: 'bld-vit-cc-01',
      floorNumber: 1,
      name: 'Ground Floor (Floor 1)',
      elevation: 0.0,
    ),
    FloorModel(
      id: 'flr-vit-ab1-02',
      buildingId: 'bld-vit-cc-01',
      floorNumber: 2,
      name: 'First Floor (Floor 2)',
      elevation: 4.0,
    ),
    FloorModel(
      id: 'flr-vit-ab1-03',
      buildingId: 'bld-vit-cc-01',
      floorNumber: 3,
      name: 'Second Floor (Floor 3)',
      elevation: 8.0,
    ),
  ];

  static List<NodeModel> _getNodesForFloor(String floorId) {
    switch (floorId) {
      case 'flr-vit-ab1-01':
        return const [
          NodeModel(
            id: 'node-entrance-01',
            name: 'Main Entrance',
            category: 'entrance',
            floorId: 'flr-vit-ab1-01',
            x: 10.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-corridor-01',
            name: 'Corridor Junction A',
            category: 'corridor',
            floorId: 'flr-vit-ab1-01',
            x: 35.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-elevator-01',
            name: 'Central Elevator',
            category: 'elevator',
            floorId: 'flr-vit-ab1-01',
            x: 35.0,
            y: 5.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-corridor-02',
            name: 'Corridor Junction B',
            category: 'corridor',
            floorId: 'flr-vit-ab1-01',
            x: 60.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-stairs-01',
            name: 'East Stairwell',
            category: 'stairs',
            floorId: 'flr-vit-ab1-01',
            x: 60.0,
            y: 35.0,
            accessible: false,
          ),
          NodeModel(
            id: 'node-lab-101',
            name: 'Robotics Lab 101',
            category: 'room',
            floorId: 'flr-vit-ab1-01',
            x: 85.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-exit-01',
            name: 'Emergency Exit East',
            category: 'emergency_exit',
            floorId: 'flr-vit-ab1-01',
            x: 60.0,
            y: 50.0,
            accessible: true,
          ),
        ];

      case 'flr-vit-ab1-02':
        return const [
          NodeModel(
            id: 'node-f2-elevator-01',
            name: 'Central Elevator (F2)',
            category: 'elevator',
            floorId: 'flr-vit-ab1-02',
            x: 35.0,
            y: 5.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-f2-corridor-01',
            name: 'Corridor Junction (F2)',
            category: 'corridor',
            floorId: 'flr-vit-ab1-02',
            x: 35.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-f2-lounge',
            name: 'Faculty Lounge 202',
            category: 'room',
            floorId: 'flr-vit-ab1-02',
            x: 10.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-f2-corridor-02',
            name: 'East Corridor (F2)',
            category: 'corridor',
            floorId: 'flr-vit-ab1-02',
            x: 60.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-f2-stairs-01',
            name: 'East Stairwell (F2)',
            category: 'stairs',
            floorId: 'flr-vit-ab1-02',
            x: 60.0,
            y: 35.0,
            accessible: false,
          ),
          NodeModel(
            id: 'node-f2-lab-201',
            name: 'Software Eng Lab 201',
            category: 'room',
            floorId: 'flr-vit-ab1-02',
            x: 85.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-f2-exit-02',
            name: 'Emergency Exit 2',
            category: 'emergency_exit',
            floorId: 'flr-vit-ab1-02',
            x: 60.0,
            y: 50.0,
            accessible: true,
          ),
        ];

      case 'flr-vit-ab1-03':
        return const [
          NodeModel(
            id: 'node-f3-elevator-01',
            name: 'Central Elevator (F3)',
            category: 'elevator',
            floorId: 'flr-vit-ab1-03',
            x: 35.0,
            y: 5.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-f3-corridor-01',
            name: 'Executive Corridor (F3)',
            category: 'corridor',
            floorId: 'flr-vit-ab1-03',
            x: 35.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-f3-dean',
            name: "Dean's Office 301",
            category: 'room',
            floorId: 'flr-vit-ab1-03',
            x: 10.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-f3-corridor-02',
            name: 'Conference Corridor (F3)',
            category: 'corridor',
            floorId: 'flr-vit-ab1-03',
            x: 60.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-f3-stairs-01',
            name: 'East Stairwell (F3)',
            category: 'stairs',
            floorId: 'flr-vit-ab1-03',
            x: 60.0,
            y: 35.0,
            accessible: false,
          ),
          NodeModel(
            id: 'node-f3-seminar',
            name: 'Auditorium & Seminar 302',
            category: 'room',
            floorId: 'flr-vit-ab1-03',
            x: 85.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-f3-exit-03',
            name: 'Emergency Exit 3',
            category: 'emergency_exit',
            floorId: 'flr-vit-ab1-03',
            x: 60.0,
            y: 50.0,
            accessible: true,
          ),
        ];

      default:
        // Generic floor template for other buildings
        return [
          NodeModel(
            id: 'node-$floorId-entrance',
            name: 'Floor Lobby',
            category: 'entrance',
            floorId: floorId,
            x: 15.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-$floorId-corridor',
            name: 'Main Hallway',
            category: 'corridor',
            floorId: floorId,
            x: 40.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-$floorId-elevator',
            name: 'Elevator Shaft',
            category: 'elevator',
            floorId: floorId,
            x: 40.0,
            y: 5.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-$floorId-stairs',
            name: 'Main Staircase',
            category: 'stairs',
            floorId: floorId,
            x: 65.0,
            y: 35.0,
            accessible: false,
          ),
          NodeModel(
            id: 'node-$floorId-room1',
            name: 'Research Room',
            category: 'room',
            floorId: floorId,
            x: 85.0,
            y: 20.0,
            accessible: true,
          ),
          NodeModel(
            id: 'node-$floorId-exit',
            name: 'Emergency Exit',
            category: 'emergency_exit',
            floorId: floorId,
            x: 65.0,
            y: 50.0,
            accessible: true,
          ),
        ];
    }
  }

  static const BuildingGraphAssembler _assembler = BuildingGraphAssembler();

  static void _addBidirectionalEdge(
    List<EdgeModel> edges,
    Set<String> seenPairs,
    NodeModel a,
    NodeModel b,
  ) {
    final forwardKey = '${a.id}->${b.id}';
    final reverseKey = '${b.id}->${a.id}';
    final dist = (a.x - b.x).abs() + (a.y - b.y).abs();
    final effectiveDist = dist > 0 ? dist : 5.0;
    final isAccessible = a.accessible && b.accessible;

    if (seenPairs.add(forwardKey)) {
      edges.add(
        EdgeModel(
          id: 'edge-${a.id}-${b.id}',
          startNodeId: a.id,
          endNodeId: b.id,
          distance: effectiveDist,
          bearing: 90.0,
          accessible: isAccessible,
          blocked: false,
        ),
      );
    }
    if (seenPairs.add(reverseKey)) {
      edges.add(
        EdgeModel(
          id: 'edge-${b.id}-${a.id}',
          startNodeId: b.id,
          endNodeId: a.id,
          distance: effectiveDist,
          bearing: 270.0,
          accessible: isAccessible,
          blocked: false,
        ),
      );
    }
  }

  static List<EdgeModel> _getEdgesForFloor(String floorId) {
    final nodes = _getNodesForFloor(floorId);
    if (nodes.length < 2) return const [];

    final edges = <EdgeModel>[];
    final seenPairs = <String>{};

    // Create bidirectional hallway linkages preserving directed edge semantics
    for (int i = 0; i < nodes.length - 1; i++) {
      _addBidirectionalEdge(edges, seenPairs, nodes[i], nodes[i + 1]);
    }

    // Add accessible corridor linkages so rooms/exits do not require routing through stairs
    if (nodes.length == 7) {
      // AB-1 floors: corridor-01 (1) <-> corridor-02 (3) <-> room (5) & exit (6)
      _addBidirectionalEdge(edges, seenPairs, nodes[1], nodes[3]);
      _addBidirectionalEdge(edges, seenPairs, nodes[3], nodes[5]);
      _addBidirectionalEdge(edges, seenPairs, nodes[3], nodes[6]);
    } else if (nodes.length == 6) {
      // Generic floor template: corridor (1) <-> room (4) & exit (5)
      _addBidirectionalEdge(edges, seenPairs, nodes[1], nodes[4]);
      _addBidirectionalEdge(edges, seenPairs, nodes[1], nodes[5]);
    }

    return edges;
  }

  static List<InterFloorConnector> _buildInterFloorConnectors(
    List<FloorModel> floors,
    Map<String, List<NodeModel>> nodesByFloor,
  ) {
    if (floors.length < 2) return const [];

    final sorted = List<FloorModel>.from(floors)
      ..sort((a, b) => a.floorNumber.compareTo(b.floorNumber));
    final connectors = <InterFloorConnector>[];

    for (var i = 0; i < sorted.length - 1; i++) {
      final lower = sorted[i];
      final upper = sorted[i + 1];
      final lowerNodes = nodesByFloor[lower.id] ?? const <NodeModel>[];
      final upperNodes = nodesByFloor[upper.id] ?? const <NodeModel>[];

      final elevDist = (upper.elevation - lower.elevation).abs();
      final effectiveElevDist = elevDist > 0 ? elevDist : 4.0;

      final lowerElev = lowerNodes
          .where((n) => n.category == 'elevator')
          .firstOrNull;
      final upperElev = upperNodes
          .where((n) => n.category == 'elevator')
          .firstOrNull;
      if (lowerElev != null && upperElev != null) {
        connectors.add(
          InterFloorConnector(
            id: 'conn-elev-${lower.id}-${upper.id}',
            fromNodeId: lowerElev.id,
            toNodeId: upperElev.id,
            distance: effectiveElevDist,
            bearing: 0.0,
            viaType: 'elevator',
            accessible: true,
            bidirectional: true,
            metadata: const {'connectorType': 'elevator'},
          ),
        );
      }

      final lowerStairs = lowerNodes
          .where((n) => n.category == 'stairs')
          .firstOrNull;
      final upperStairs = upperNodes
          .where((n) => n.category == 'stairs')
          .firstOrNull;
      if (lowerStairs != null && upperStairs != null) {
        connectors.add(
          InterFloorConnector(
            id: 'conn-stairs-${lower.id}-${upper.id}',
            fromNodeId: lowerStairs.id,
            toNodeId: upperStairs.id,
            distance: effectiveElevDist * 2.5,
            bearing: 0.0,
            viaType: 'stairs',
            accessible: false,
            bidirectional: true,
            metadata: const {'connectorType': 'stairs'},
          ),
        );
      }
    }

    return connectors;
  }

  BuildingGraphAssemblyResult _assembleBuiltInBuilding(
    BuildingModel building,
    List<FloorModel> floors,
  ) {
    final floorInputs = <FloorGraphInput>[];
    final nodesByFloor = <String, List<NodeModel>>{};

    for (final floor in floors) {
      final fNodes = _getNodesForFloor(floor.id);
      final fEdges = _getEdgesForFloor(floor.id);
      nodesByFloor[floor.id] = fNodes;
      floorInputs.add(
        FloorGraphInput(floor: floor, nodes: fNodes, edges: fEdges),
      );
    }

    final connectors = _buildInterFloorConnectors(floors, nodesByFloor);
    return _assembler.assembleFromFloors(
      building: building,
      floorGraphs: floorInputs,
      connectors: connectors,
    );
  }

  /// Initialize state with building-wide dataset (fixture asset or built-in multi-floor fallback).
  Future<void> initialize() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      // Attempt to load multi-floor building fixture from bundled asset if available.
      try {
        final dataset = await JsonUtils.loadBuildingDatasetFromAsset();
        loadFromDataset(
          dataset,
          dataSource: 'bundled_fixture:${JsonUtils.defaultMultiFloorAsset}',
        );
        return;
      } catch (_) {
        // Fallback for unit tests or environments without Flutter asset bundle
      }

      final defaultBuilding = state.availableBuildings.first;
      final assembled = _assembleBuiltInBuilding(
        defaultBuilding,
        _defaultAb1Floors,
      );
      final defaultFloor = assembled.floors.first;
      final floorNodes = assembled.nodesForFloor(defaultFloor.id);
      final floorEdges = assembled.intraFloorEdgesForFloor(defaultFloor.id);

      if (!mounted) return;
      state = state.copyWith(
        isLoading: false,
        selectedBuilding: defaultBuilding,
        selectedFloor: defaultFloor,
        availableFloors: assembled.floors,
        availableNodes: floorNodes,
        availableEdges: floorEdges,
        buildingNodes: assembled.allNodes,
        buildingEdges: assembled.allEdges,
        buildingGraph: assembled.graph,
        graphValidation: assembled.validation,
        dataSource: 'in_memory_fixture:${defaultBuilding.id}',
        selectedCurrentLocation: floorNodes.isNotEmpty
            ? floorNodes.first
            : null,
        selectedDestination: floorNodes.length > 1 ? floorNodes.last : null,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  /// Loads a complete [IndoorDataset] (single-floor or multi-floor) into state
  /// and assembles a building-wide [SpatialGraph].
  void loadFromDataset(
    IndoorDataset dataset, {
    String dataSource = 'bundled_fixture',
  }) {
    final assembled = _assembler.assembleFromDataset(dataset);
    final floors = assembled.floors;
    final initialFloor = floors.any((f) => f.id == dataset.floor.id)
        ? floors.firstWhere((f) => f.id == dataset.floor.id)
        : (floors.isNotEmpty ? floors.first : dataset.floor);
    final floorNodes = assembled.nodesForFloor(initialFloor.id);
    final floorEdges = assembled.intraFloorEdgesForFloor(initialFloor.id);

    final existingBuildings = state.availableBuildings;
    final updatedBuildings =
        existingBuildings.any((b) => b.id == dataset.building.id)
            ? existingBuildings
            : [dataset.building, ...existingBuildings];

    state = state.copyWith(
      isLoading: false,
      selectedBuilding: dataset.building,
      selectedFloor: initialFloor,
      availableBuildings: updatedBuildings,
      availableFloors: floors,
      availableNodes: floorNodes,
      availableEdges: floorEdges,
      buildingNodes: assembled.allNodes,
      buildingEdges: assembled.allEdges,
      buildingGraph: assembled.graph,
      graphValidation: assembled.validation,
      dataSource: dataSource,
      selectedCurrentLocation: floorNodes.isNotEmpty ? floorNodes.first : null,
      selectedDestination: floorNodes.length > 1 ? floorNodes.last : null,
      clearSelectedNode: true,
      clearError: true,
    );
  }

  /// Select active building, assemble its building-wide graph, and update floor list.
  void selectBuilding(BuildingModel? building) {
    if (building == null) {
      state = state.copyWith(
        clearBuilding: true,
        clearFloor: true,
        clearCurrentLocation: true,
        clearDestination: true,
        clearSelectedNode: true,
        availableFloors: const [],
        availableNodes: const [],
        availableEdges: const [],
        buildingNodes: const [],
        buildingEdges: const [],
        clearBuildingGraph: true,
        clearGraphValidation: true,
        dataSource: 'uninitialized',
      );
      return;
    }

    // Generate floors for selected building
    final floors = building.id == 'bld-vit-cc-01'
        ? _defaultAb1Floors
        : building.id == 'bld-vit-tt-02'
        ? List.generate(
            5,
            (i) => FloorModel(
              id: 'flr-${building.id}-0${i + 1}',
              buildingId: building.id,
              floorNumber: i + 1,
              name: i == 0 ? 'Ground Floor (Lobby)' : 'Level ${i + 1}',
              elevation: i * 4.0,
            ),
          )
        : [
            FloorModel(
              id: 'flr-${building.id}-01',
              buildingId: building.id,
              floorNumber: 1,
              name: 'Ground Floor',
              elevation: 0.0,
            ),
            FloorModel(
              id: 'flr-${building.id}-02',
              buildingId: building.id,
              floorNumber: 2,
              name: 'Level 2',
              elevation: 4.0,
            ),
          ];

    final assembled = _assembleBuiltInBuilding(building, floors);
    final initialFloor = assembled.floors.isNotEmpty ? assembled.floors.first : null;
    final initialNodes = initialFloor != null
        ? assembled.nodesForFloor(initialFloor.id)
        : <NodeModel>[];
    final initialEdges = initialFloor != null
        ? assembled.intraFloorEdgesForFloor(initialFloor.id)
        : <EdgeModel>[];

    state = state.copyWith(
      selectedBuilding: building,
      selectedFloor: initialFloor,
      availableFloors: assembled.floors,
      availableNodes: initialNodes,
      availableEdges: initialEdges,
      buildingNodes: assembled.allNodes,
      buildingEdges: assembled.allEdges,
      buildingGraph: assembled.graph,
      graphValidation: assembled.validation,
      dataSource: 'in_memory_fixture:${building.id}',
      selectedCurrentLocation: initialNodes.isNotEmpty
          ? initialNodes.first
          : null,
      selectedDestination: initialNodes.length > 1 ? initialNodes.last : null,
      clearSelectedNode: true,
      clearError: true,
    );
  }

  /// Select active floor and update active floor view while preserving building-wide graph.
  void selectFloor(FloorModel? floor) {
    if (floor == null) {
      state = state.copyWith(
        clearFloor: true,
        clearCurrentLocation: true,
        clearDestination: true,
        clearSelectedNode: true,
        availableNodes: const [],
        availableEdges: const [],
      );
      return;
    }

    final hasFloorInBuilding = state.buildingNodes.any(
      (n) => n.floorId == floor.id,
    );
    final floorNodes = hasFloorInBuilding
        ? state.nodesForFloor(floor.id)
        : _getNodesForFloor(floor.id);
    final floorEdges = hasFloorInBuilding
        ? state.intraFloorEdgesForFloor(floor.id)
        : _getEdgesForFloor(floor.id);

    // Preserve cross-floor start/destination selections if they still belong
    // to the active building; otherwise default to nodes on this floor.
    final buildingNodeIds = state.effectiveBuildingNodes.map((n) => n.id).toSet();
    final currentLoc =
        state.selectedCurrentLocation != null &&
                (state.selectedCurrentLocation!.floorId == floor.id ||
                    buildingNodeIds.contains(state.selectedCurrentLocation!.id))
            ? state.selectedCurrentLocation
            : (floorNodes.isNotEmpty ? floorNodes.first : null);

    final dest =
        state.selectedDestination != null &&
                (state.selectedDestination!.floorId == floor.id ||
                    buildingNodeIds.contains(state.selectedDestination!.id))
            ? state.selectedDestination
            : (floorNodes.length > 1 ? floorNodes.last : null);

    state = state.copyWith(
      selectedFloor: floor,
      availableNodes: floorNodes,
      availableEdges: floorEdges,
      selectedCurrentLocation: currentLoc,
      selectedDestination: dest,
      clearSelectedNode: state.selectedNode?.floorId != floor.id,
      clearError: true,
    );
  }

  /// Sets loaded active graph elements directly (e.g. from version rollback or snapshot publication).
  /// Assembles a building-wide [SpatialGraph] while remaining compatible with single-floor inputs.
  void setActiveGraph({
    BuildingModel? building,
    FloorModel? floor,
    List<FloorModel>? floors,
    List<NodeModel>? nodes,
    List<EdgeModel>? edges,
    String dataSource = 'explicit_state',
  }) {
    final targetBuilding = building ?? state.selectedBuilding;
    final resolvedNodes = nodes ?? state.effectiveBuildingNodes;
    final resolvedEdges = edges ?? state.effectiveBuildingEdges;
    final resolvedFloors = floors ??
        (floor != null ? <FloorModel>[floor] : state.availableFloors);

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

    final activeFloor = floor ??
        (floors != null && floors.isNotEmpty
            ? floors.first
            : state.selectedFloor);

    final shouldFilterByFloor =
        floors != null && floors.length > 1 && activeFloor != null;
    final activeNodes = shouldFilterByFloor
        ? List<NodeModel>.unmodifiable(
            resolvedNodes.where((n) => n.floorId == activeFloor.id),
          )
        : resolvedNodes;
    final activeNodeIds = activeNodes.map((n) => n.id).toSet();
    final activeEdges = shouldFilterByFloor
        ? List<EdgeModel>.unmodifiable(
            resolvedEdges.where(
              (e) =>
                  activeNodeIds.contains(e.startNodeId) &&
                  activeNodeIds.contains(e.endNodeId),
            ),
          )
        : resolvedEdges;

    state = state.copyWith(
      selectedBuilding: targetBuilding,
      selectedFloor: activeFloor,
      availableFloors: resolvedFloors,
      availableNodes: activeNodes,
      availableEdges: activeEdges,
      buildingNodes: resolvedNodes,
      buildingEdges: resolvedEdges,
      buildingGraph: assembledGraph,
      clearBuildingGraph: assembledGraph == null,
      graphValidation: validation,
      clearGraphValidation: validation == null,
      dataSource: dataSource,
      selectedCurrentLocation: (activeNodes.isNotEmpty)
          ? activeNodes.first
          : state.selectedCurrentLocation,
      selectedDestination: (activeNodes.length > 1)
          ? activeNodes.last
          : state.selectedDestination,
      clearSelectedNode: true,
      clearError: true,
    );
  }

  /// Select a node for inspector / highlighted inspection
  void selectNode(NodeModel? node) {
    state = state.copyWith(selectedNode: node, clearSelectedNode: node == null);
  }

  /// Set user's current location node
  void setCurrentLocation(NodeModel? node) {
    state = state.copyWith(
      selectedCurrentLocation: node,
      clearCurrentLocation: node == null,
    );
  }

  /// Set user's current location by node ID (searches active floor, then building-wide).
  void setCurrentLocationById(String? nodeId) {
    if (nodeId == null) {
      setCurrentLocation(null);
      return;
    }
    final match = state.availableNodes.where((n) => n.id == nodeId).firstOrNull ??
        state.buildingNodes.where((n) => n.id == nodeId).firstOrNull;
    if (match != null) {
      setCurrentLocation(match);
    }
  }

  /// Set destination node
  void setDestination(NodeModel? node) {
    state = state.copyWith(
      selectedDestination: node,
      clearDestination: node == null,
    );
  }

  /// Set destination by node ID (searches active floor, then building-wide).
  void setDestinationById(String? nodeId) {
    if (nodeId == null) {
      setDestination(null);
      return;
    }
    final match = state.availableNodes.where((n) => n.id == nodeId).firstOrNull ??
        state.buildingNodes.where((n) => n.id == nodeId).firstOrNull;
    if (match != null) {
      setDestination(match);
    }
  }

  /// Swap start location and destination
  void swapLocations() {
    final current = state.selectedCurrentLocation;
    final dest = state.selectedDestination;
    state = state.copyWith(
      selectedCurrentLocation: dest,
      selectedDestination: current,
      clearCurrentLocation: dest == null,
      clearDestination: current == null,
    );
  }

  /// Reset all selections back to clean state
  void reset() {
    state = state.copyWith(
      clearBuilding: true,
      clearFloor: true,
      clearCurrentLocation: true,
      clearDestination: true,
      clearSelectedNode: true,
      availableFloors: const [],
      availableNodes: const [],
      availableEdges: const [],
      buildingNodes: const [],
      buildingEdges: const [],
      clearBuildingGraph: true,
      clearGraphValidation: true,
      dataSource: 'uninitialized',
      clearError: true,
      isLoading: false,
    );
  }

  /// Clear any error message
  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearError: true);
    }
  }

  /// Fetches available buildings from the PostgreSQL backend API.
  /// Does not silently substitute fixture data on failure.
  Future<void> loadBuildingsFromBackend({bool selectFirstIfEmpty = true}) async {
    final repo = _visitorMapRepository;
    if (repo == null) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Visitor map repository is not configured.',
      );
      return;
    }

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final buildings = await repo.fetchBuildings();
      if (buildings.isEmpty) {
        state = state.copyWith(
          isLoading: false,
          availableBuildings: const [],
          availableFloors: const [],
          availableNodes: const [],
          availableEdges: const [],
          buildingNodes: const [],
          buildingEdges: const [],
          clearBuilding: true,
          clearFloor: true,
          clearCurrentLocation: true,
          clearDestination: true,
          clearSelectedNode: true,
          clearBuildingGraph: true,
          clearGraphValidation: true,
          dataSource: 'backend:empty',
          clearError: true,
        );
        return;
      }

      state = state.copyWith(
        isLoading: false,
        availableBuildings: buildings,
        dataSource: 'backend:buildings',
        clearError: true,
      );

      final currentStillExists = state.selectedBuilding != null &&
          buildings.any((b) => b.id == state.selectedBuilding!.id);
      if (selectFirstIfEmpty && (!currentStillExists || !state.isBackendSource)) {
        await selectBuildingAsync(buildings.first);
      }
    } on AppException catch (e) {
      state = state.copyWith(
        isLoading: false,
        dataSource: 'backend_error',
        errorMessage: e.message,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        dataSource: 'backend_error',
        errorMessage: 'Failed to load buildings: $e',
      );
    }
  }

  /// Fetches the full building graph from PostgreSQL and assembles it via [BuildingGraphAssembler].
  Future<void> selectBuildingAsync(BuildingModel building) async {
    final repo = _visitorMapRepository;
    if (repo == null) {
      selectBuilding(building);
      return;
    }

    state = state.copyWith(
      isLoading: true,
      selectedBuilding: building,
      clearError: true,
    );

    try {
      final graphData = await repo.fetchBuildingGraph(
        building.id,
        fallbackBuilding: building,
      );
      final normalizedEdges = ApiVisitorMapRepository.ensureBidirectionalEdges(
        graphData.edges,
      );
      final assembled = _assembler.assemble(
        BuildingGraphInput(
          building: graphData.building,
          floors: graphData.floors,
          nodes: graphData.nodes,
          edges: normalizedEdges,
          semanticMetadata: graphData.semanticMetadata,
        ),
        validate: false,
        strictFloorValidation: false,
        strictConnectorValidation: false,
      );

      final initialFloor = assembled.floors.isNotEmpty ? assembled.floors.first : null;
      final initialNodes = initialFloor != null
          ? assembled.nodesForFloor(initialFloor.id)
          : <NodeModel>[];
      final initialEdges = initialFloor != null
          ? assembled.intraFloorEdgesForFloor(initialFloor.id)
          : <EdgeModel>[];

      state = state.copyWith(
        isLoading: false,
        selectedBuilding: graphData.building,
        selectedFloor: initialFloor,
        availableFloors: assembled.floors,
        availableNodes: initialNodes,
        availableEdges: initialEdges,
        buildingNodes: assembled.allNodes,
        buildingEdges: assembled.allEdges,
        buildingGraph: assembled.graph,
        graphValidation: assembled.validation,
        dataSource: 'backend:${graphData.building.id}',
        selectedCurrentLocation: initialNodes.isNotEmpty ? initialNodes.first : null,
        selectedDestination: initialNodes.length > 1 ? initialNodes.last : null,
        clearFloor: initialFloor == null,
        clearCurrentLocation: initialNodes.isEmpty,
        clearDestination: initialNodes.length <= 1,
        clearSelectedNode: true,
        clearError: true,
      );
    } on AppException catch (e) {
      state = state.copyWith(
        isLoading: false,
        dataSource: 'backend_error',
        errorMessage: e.message,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        dataSource: 'backend_error',
        errorMessage: 'Failed to load building map: $e',
      );
    }
  }

  /// Resolves a scanned QR URL, deep link, or publicMapId against the backend
  /// public map endpoint and loads the building + default floor into SpatialState.
  Future<bool> loadPublicMap(String qrOrPublicId) async {
    final publicMapId = ApiVisitorMapRepository.extractPublicMapId(qrOrPublicId);
    if (publicMapId == null) {
      state = state.copyWith(
        isLoading: false,
        dataSource: 'backend_error',
        errorMessage: 'Invalid QR code or map link. Please scan a valid MapLess QR code.',
      );
      return false;
    }

    final repo = _visitorMapRepository;
    if (repo == null) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Visitor map repository is not configured.',
      );
      return false;
    }

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final resolved = await repo.resolvePublicMap(publicMapId);
      final normalizedEdges = ApiVisitorMapRepository.ensureBidirectionalEdges(
        resolved.edges,
      );
      final assembled = _assembler.assemble(
        BuildingGraphInput(
          building: resolved.building,
          floors: resolved.floors,
          nodes: resolved.nodes,
          edges: normalizedEdges,
          semanticMetadata: resolved.semanticMetadata,
        ),
        validate: false,
        strictFloorValidation: false,
        strictConnectorValidation: false,
      );

      FloorModel? initialFloor;
      if (resolved.defaultFloorId != null) {
        for (final f in assembled.floors) {
          if (f.id == resolved.defaultFloorId) {
            initialFloor = f;
            break;
          }
        }
      }
      initialFloor ??= assembled.floors.isNotEmpty ? assembled.floors.first : null;

      final initialNodes = initialFloor != null
          ? assembled.nodesForFloor(initialFloor.id)
          : <NodeModel>[];
      final initialEdges = initialFloor != null
          ? assembled.intraFloorEdgesForFloor(initialFloor.id)
          : <EdgeModel>[];

      final updatedBuildings = [...state.availableBuildings];
      final existingIdx = updatedBuildings.indexWhere((b) => b.id == resolved.building.id);
      if (existingIdx >= 0) {
        updatedBuildings[existingIdx] = resolved.building;
      } else {
        updatedBuildings.insert(0, resolved.building);
      }

      state = state.copyWith(
        isLoading: false,
        availableBuildings: updatedBuildings,
        selectedBuilding: resolved.building,
        selectedFloor: initialFloor,
        availableFloors: assembled.floors,
        availableNodes: initialNodes,
        availableEdges: initialEdges,
        buildingNodes: assembled.allNodes,
        buildingEdges: assembled.allEdges,
        buildingGraph: assembled.graph,
        graphValidation: assembled.validation,
        dataSource: 'backend:${resolved.building.id}',
        selectedCurrentLocation: initialNodes.isNotEmpty ? initialNodes.first : null,
        selectedDestination: initialNodes.length > 1 ? initialNodes.last : null,
        clearFloor: initialFloor == null,
        clearCurrentLocation: initialNodes.isEmpty,
        clearDestination: initialNodes.length <= 1,
        clearSelectedNode: true,
        clearError: true,
      );
      return true;
    } on AppException catch (e) {
      state = state.copyWith(
        isLoading: false,
        dataSource: 'backend_error',
        errorMessage: e.message,
      );
      return false;
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        dataSource: 'backend_error',
        errorMessage: 'Failed to load shared map: $e',
      );
      return false;
    }
  }

  /// Explicit offline/demo fixture fallback triggered by user action.
  Future<void> loadFixtureFallback() async {
    state = state.copyWith(availableBuildings: _defaultBuildings, clearError: true);
    await initialize();
  }

  /// Current state snapshot accessor
  SpatialState get currentState => state;
}

/// Global Riverpod Provider for Spatial State
final spatialStateProvider =
    StateNotifierProvider<SpatialController, SpatialState>((ref) {
      return SpatialController(
        visitorMapRepository: ref.watch(visitorMapRepositoryProvider),
      );
    });
