import '../../../core/errors/exceptions.dart';
import '../../../core/models/building_model.dart';
import '../../../core/models/edge_model.dart';
import '../../../core/models/floor_model.dart';
import '../../../core/models/node_model.dart';
import '../../../core/models/semantic_metadata_model.dart';
import '../../../core/utils/json_utils.dart';
import '../domain/spatial_graph.dart';

/// Represents a single floor's local topological graph data prior to
/// building-wide assembly.
/// Owner: Pratik (Spatial Intelligence Domain)
class FloorGraphInput {
  final FloorModel floor;
  final List<NodeModel> nodes;
  final List<EdgeModel> edges;

  const FloorGraphInput({
    required this.floor,
    this.nodes = const [],
    this.edges = const [],
  });
}

/// Declarative vertical connector linking two nodes across different floors.
/// Expands into strictly directed [EdgeModel] instances during building-wide
/// graph assembly while preserving connector type and metadata.
/// Owner: Pratik (Spatial Intelligence Domain)
class InterFloorConnector {
  final String id;
  final String fromNodeId;
  final String toNodeId;
  final double distance;
  final double bearing;
  final String viaType;
  final bool? accessible;
  final bool blocked;
  final bool bidirectional;
  final Map<String, dynamic> metadata;

  const InterFloorConnector({
    required this.id,
    required this.fromNodeId,
    required this.toNodeId,
    required this.distance,
    this.bearing = 0.0,
    required this.viaType,
    this.accessible,
    this.blocked = false,
    this.bidirectional = true,
    this.metadata = const {},
  });

  /// Normalizes connector type tokens into canonical contract enums
  /// (`'stairs'`, `'elevator'`, `'ramp'`).
  static String normalizeViaType(String rawType) {
    final tokens = rawType
        .trim()
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.isNotEmpty)
        .toSet();

    if (tokens.contains('lift') ||
        tokens.contains('lifts') ||
        tokens.contains('elevator') ||
        tokens.contains('elevators')) {
      return 'elevator';
    }
    if (tokens.contains('ramp') || tokens.contains('ramps')) {
      return 'ramp';
    }
    if (tokens.contains('stairs') ||
        tokens.contains('stair') ||
        tokens.contains('staircase') ||
        tokens.contains('stairwell') ||
        tokens.contains('stairway')) {
      return 'stairs';
    }

    throw GraphException(
      "Unknown inter-floor connector type '$rawType'. Must be 'stairs', 'elevator', or 'ramp'.",
      code: 'UNKNOWN_FLOOR_TRANSITION_TYPE',
    );
  }

  /// Expands this connector into one (directed) or two (bidirectional) [EdgeModel]s.
  List<EdgeModel> toDirectedEdges() {
    if (id.trim().isEmpty) {
      throw const GraphException(
        'Inter-floor connector ID cannot be empty.',
        code: 'INVALID_CONNECTOR_REFERENCE',
      );
    }
    if (distance.isNaN || distance.isInfinite || distance < 0) {
      throw GraphException(
        "Inter-floor connector '$id' has invalid distance '$distance'.",
        code: 'INVALID_DISTANCE',
      );
    }

    final normalizedType = normalizeViaType(viaType);
    final effectiveAccessible = accessible ?? (normalizedType != 'stairs');

    final forwardMeta = <String, dynamic>{
      ...BuildingGraphAssembler.cloneMap(metadata),
      if (!metadata.containsKey('connectorType') &&
          !metadata.containsKey('viaType'))
        'connectorType': normalizedType,
    };

    final normalizedBearing = _normalizeBearing(bearing);
    final forwardEdge = EdgeModel(
      id: id,
      startNodeId: fromNodeId,
      endNodeId: toNodeId,
      distance: distance,
      bearing: normalizedBearing,
      accessible: effectiveAccessible,
      blocked: blocked,
      metadata: Map<String, dynamic>.unmodifiable(forwardMeta),
    );

    if (!bidirectional) {
      return [forwardEdge];
    }

    final reverseMeta = <String, dynamic>{
      ...BuildingGraphAssembler.cloneMap(metadata),
      if (!metadata.containsKey('connectorType') &&
          !metadata.containsKey('viaType'))
        'connectorType': normalizedType,
    };

    final reverseEdge = EdgeModel(
      id: '${id}_rev',
      startNodeId: toNodeId,
      endNodeId: fromNodeId,
      distance: distance,
      bearing: _normalizeBearing(normalizedBearing + 180.0),
      accessible: effectiveAccessible,
      blocked: blocked,
      metadata: Map<String, dynamic>.unmodifiable(reverseMeta),
    );

    return [forwardEdge, reverseEdge];
  }

  static double _normalizeBearing(double value) {
    if (value.isNaN || value.isInfinite) return 0.0;
    final mod = value % 360.0;
    return mod < 0 ? mod + 360.0 : mod;
  }
}

/// Building-wide graph input payload representing all floors, nodes,
/// intra-floor edges, inter-floor connectors, and semantic metadata for a building.
/// Owner: Pratik (Spatial Intelligence Domain)
class BuildingGraphInput {
  final BuildingModel building;
  final List<FloorModel> floors;
  final List<NodeModel> nodes;
  final List<EdgeModel> edges;
  final List<InterFloorConnector> connectors;
  final List<SemanticMetadataModel> semanticMetadata;

  const BuildingGraphInput({
    required this.building,
    this.floors = const [],
    this.nodes = const [],
    this.edges = const [],
    this.connectors = const [],
    this.semanticMetadata = const [],
  });

  /// Constructs a [BuildingGraphInput] from an [IndoorDataset].
  factory BuildingGraphInput.fromIndoorDataset(IndoorDataset dataset) {
    return BuildingGraphInput(
      building: dataset.building,
      floors: dataset.effectiveFloors,
      nodes: dataset.nodes,
      edges: dataset.edges,
      semanticMetadata: dataset.semanticMetadata,
    );
  }

  /// Parses a building-wide JSON payload (compatible with `vit_two_floors.json`,
  /// `vit_floor_1.json`, and future `GET /api/v1/mapping/buildings/:id/graph`).
  factory BuildingGraphInput.fromJson(Map<String, dynamic> json) {
    return BuildingGraphInput.fromIndoorDataset(IndoorDataset.fromJson(json));
  }

  /// Combines separate per-floor graphs and explicit inter-floor connectors/edges.
  factory BuildingGraphInput.fromFloorInputs({
    required BuildingModel building,
    required List<FloorGraphInput> floorInputs,
    List<EdgeModel> interFloorEdges = const [],
    List<InterFloorConnector> connectors = const [],
    List<SemanticMetadataModel> semanticMetadata = const [],
  }) {
    final floors = <FloorModel>[];
    final nodes = <NodeModel>[];
    final edges = <EdgeModel>[];

    for (final floorInput in floorInputs) {
      floors.add(floorInput.floor);
      nodes.addAll(floorInput.nodes);
      edges.addAll(floorInput.edges);
    }
    edges.addAll(interFloorEdges);

    return BuildingGraphInput(
      building: building,
      floors: floors,
      nodes: nodes,
      edges: edges,
      connectors: connectors,
      semanticMetadata: semanticMetadata,
    );
  }
}

/// Immutable output produced by [BuildingGraphAssembler].
/// Owner: Pratik (Spatial Intelligence Domain)
class BuildingGraphAssemblyResult {
  final BuildingModel building;
  final List<FloorModel> floors;
  final SpatialGraph graph;
  final List<NodeModel> allNodes;
  final List<EdgeModel> allEdges;
  final Map<String, List<NodeModel>> nodesByFloor;
  final Map<String, List<EdgeModel>> intraFloorEdgesByFloor;
  final List<EdgeModel> interFloorEdges;
  final GraphValidationResult validation;

  const BuildingGraphAssemblyResult({
    required this.building,
    required this.floors,
    required this.graph,
    required this.allNodes,
    required this.allEdges,
    required this.nodesByFloor,
    required this.intraFloorEdgesByFloor,
    required this.interFloorEdges,
    required this.validation,
  });

  bool get isValid => validation.isValid;
  bool get isMultiFloor => floors.length > 1;
  int get floorCount => floors.length;

  List<NodeModel> nodesForFloor(String floorId) =>
      nodesByFloor[floorId] ?? const [];

  List<EdgeModel> intraFloorEdgesForFloor(String floorId) =>
      intraFloorEdgesByFloor[floorId] ?? const [];
}

/// Assembles a building-wide multi-floor [SpatialGraph] from floor definitions,
/// nodes, intra-floor edges, and inter-floor connectors without mutating sources.
/// Owner: Pratik (Spatial Intelligence Domain)
class BuildingGraphAssembler {
  const BuildingGraphAssembler();

  /// Assembles a building-wide [SpatialGraph] from [input].
  ///
  /// Throws [GraphException] on structural errors:
  /// - Duplicate floor IDs (`DUPLICATE_FLOOR_ID`) or floor building mismatch (`FLOOR_BUILDING_MISMATCH`)
  /// - Duplicate node IDs (`DUPLICATE_NODE_ID`)
  /// - Empty/missing node `floorId` (`MISSING_FLOOR_ID`)
  /// - Unknown node `floorId` when [strictFloorValidation] is true and floors are provided (`MISSING_FLOOR_ID`)
  /// - Invalid connector references (`INVALID_CONNECTOR_REFERENCE`, `MISSING_START_NODE`, `MISSING_END_NODE`)
  /// - Unrecognized connector types (`UNKNOWN_FLOOR_TRANSITION_TYPE`)
  /// - Validation errors when [validate] is true (`GRAPH_VALIDATION_FAILED`)
  BuildingGraphAssemblyResult assemble(
    BuildingGraphInput input, {
    bool validate = true,
    bool strictFloorValidation = true,
    bool strictConnectorValidation = true,
    GraphQualityOptions? options,
  }) {
    // 1. Copy and validate floor definitions without mutating source list
    final sortedFloors = <FloorModel>[];
    final registeredFloorIds = <String>{};

    for (final floor in input.floors) {
      if (floor.id.trim().isEmpty) {
        throw const GraphException(
          'Floor ID cannot be empty during building graph assembly.',
          code: 'MISSING_FLOOR_ID',
        );
      }
      if (!registeredFloorIds.add(floor.id)) {
        throw GraphException(
          "Duplicate floor ID '${floor.id}' in building '${input.building.id}'.",
          code: 'DUPLICATE_FLOOR_ID',
        );
      }
      if (strictFloorValidation && floor.buildingId != input.building.id) {
        throw GraphException(
          "Floor '${floor.id}' belongs to building '${floor.buildingId}', "
          "expected '${input.building.id}'.",
          code: 'FLOOR_BUILDING_MISMATCH',
        );
      }
      sortedFloors.add(
        FloorModel(
          id: floor.id,
          buildingId: floor.buildingId,
          floorNumber: floor.floorNumber,
          name: floor.name,
          elevation: floor.elevation,
          metadata: Map<String, dynamic>.unmodifiable(cloneMap(floor.metadata)),
        ),
      );
    }

    sortedFloors.sort((a, b) {
      final numCmp = a.floorNumber.compareTo(b.floorNumber);
      return numCmp != 0 ? numCmp : a.id.compareTo(b.id);
    });

    // 2. Copy and validate nodes without mutating source objects
    final graph = SpatialGraph();
    final clonedNodes = <NodeModel>[];
    final nodeMap = <String, NodeModel>{};
    final nodesByFloorMut = <String, List<NodeModel>>{
      for (final f in sortedFloors) f.id: <NodeModel>[],
    };

    for (final node in input.nodes) {
      if (node.floorId.trim().isEmpty) {
        throw GraphException(
          "Node '${node.id}' is missing a valid floorId.",
          code: 'MISSING_FLOOR_ID',
        );
      }
      if (strictFloorValidation &&
          registeredFloorIds.isNotEmpty &&
          !registeredFloorIds.contains(node.floorId)) {
        throw GraphException(
          "Node '${node.id}' references floorId '${node.floorId}' which is missing from building '${input.building.id}'.",
          code: 'MISSING_FLOOR_ID',
        );
      }

      final clonedNode = NodeModel(
        id: node.id,
        name: node.name,
        category: node.category,
        floorId: node.floorId,
        x: node.x,
        y: node.y,
        accessible: node.accessible,
        metadata: Map<String, dynamic>.unmodifiable(cloneMap(node.metadata)),
      );

      graph.addNode(clonedNode);
      clonedNodes.add(clonedNode);
      nodeMap[clonedNode.id] = clonedNode;
      nodesByFloorMut.putIfAbsent(clonedNode.floorId, () => []).add(clonedNode);
    }

    // 3. Validate explicit inter-floor connectors before edge expansion
    final expandedConnectorEdges = <EdgeModel>[];
    for (final connector in input.connectors) {
      final fromNode = nodeMap[connector.fromNodeId];
      if (fromNode == null) {
        throw GraphException(
          "Inter-floor connector '${connector.id}' references nonexistent fromNodeId '${connector.fromNodeId}'.",
          code: 'INVALID_CONNECTOR_REFERENCE',
        );
      }
      final toNode = nodeMap[connector.toNodeId];
      if (toNode == null) {
        throw GraphException(
          "Inter-floor connector '${connector.id}' references nonexistent toNodeId '${connector.toNodeId}'.",
          code: 'INVALID_CONNECTOR_REFERENCE',
        );
      }
      if (fromNode.floorId == toNode.floorId) {
        throw GraphException(
          "Inter-floor connector '${connector.id}' cannot connect '${fromNode.id}' and '${toNode.id}' on the same floor '${fromNode.floorId}'.",
          code: 'INVALID_CONNECTOR_REFERENCE',
        );
      }
      expandedConnectorEdges.addAll(connector.toDirectedEdges());
    }

    // 4. Add all intra-floor and inter-floor edges into the unified SpatialGraph
    final clonedEdges = <EdgeModel>[];
    final intraFloorEdgesByFloorMut = <String, List<EdgeModel>>{
      for (final f in sortedFloors) f.id: <EdgeModel>[],
    };
    final interFloorEdgesMut = <EdgeModel>[];

    final allInputEdges = <EdgeModel>[
      ...input.edges,
      ...expandedConnectorEdges,
    ];

    for (final edge in allInputEdges) {
      final clonedEdge = EdgeModel(
        id: edge.id,
        startNodeId: edge.startNodeId,
        endNodeId: edge.endNodeId,
        distance: edge.distance,
        bearing: edge.bearing,
        accessible: edge.accessible,
        blocked: edge.blocked,
        metadata: Map<String, dynamic>.unmodifiable(cloneMap(edge.metadata)),
      );

      graph.addEdge(clonedEdge);
      clonedEdges.add(clonedEdge);

      final startNode = nodeMap[clonedEdge.startNodeId]!;
      final endNode = nodeMap[clonedEdge.endNodeId]!;
      if (startNode.floorId == endNode.floorId) {
        intraFloorEdgesByFloorMut
            .putIfAbsent(startNode.floorId, () => [])
            .add(clonedEdge);
      } else {
        interFloorEdgesMut.add(clonedEdge);
      }
    }

    // 5. Run graph quality validation
    final effectiveOptions = options ??
        GraphQualityOptions(
          checkFloorTransitions: true,
          strictFloorTransitions: strictConnectorValidation,
        );
    final validation = graph.validate(options: effectiveOptions);

    if (validate && !validation.isValid) {
      throw GraphException(
        'Building graph validation failed: ${validation.errors.join('; ')}',
        code: 'GRAPH_VALIDATION_FAILED',
        details: validation.errors,
      );
    }

    return BuildingGraphAssemblyResult(
      building: input.building,
      floors: List<FloorModel>.unmodifiable(sortedFloors),
      graph: graph,
      allNodes: List<NodeModel>.unmodifiable(clonedNodes),
      allEdges: List<EdgeModel>.unmodifiable(clonedEdges),
      nodesByFloor: Map<String, List<NodeModel>>.unmodifiable({
        for (final e in nodesByFloorMut.entries)
          e.key: List<NodeModel>.unmodifiable(e.value),
      }),
      intraFloorEdgesByFloor: Map<String, List<EdgeModel>>.unmodifiable({
        for (final e in intraFloorEdgesByFloorMut.entries)
          e.key: List<EdgeModel>.unmodifiable(e.value),
      }),
      interFloorEdges: List<EdgeModel>.unmodifiable(interFloorEdgesMut),
      validation: validation,
    );
  }

  /// Convenience method to assemble a building-wide graph from separate floor inputs.
  BuildingGraphAssemblyResult assembleFromFloors({
    required BuildingModel building,
    required List<FloorGraphInput> floorGraphs,
    List<EdgeModel> interFloorEdges = const [],
    List<InterFloorConnector> connectors = const [],
    List<SemanticMetadataModel> semanticMetadata = const [],
    bool validate = true,
    bool strictFloorValidation = true,
    bool strictConnectorValidation = true,
    GraphQualityOptions? options,
  }) {
    final input = BuildingGraphInput.fromFloorInputs(
      building: building,
      floorInputs: floorGraphs,
      interFloorEdges: interFloorEdges,
      connectors: connectors,
      semanticMetadata: semanticMetadata,
    );
    return assemble(
      input,
      validate: validate,
      strictFloorValidation: strictFloorValidation,
      strictConnectorValidation: strictConnectorValidation,
      options: options,
    );
  }

  /// Convenience method to assemble a building-wide graph from an [IndoorDataset].
  BuildingGraphAssemblyResult assembleFromDataset(
    IndoorDataset dataset, {
    bool validate = true,
    bool strictFloorValidation = true,
    bool strictConnectorValidation = true,
    GraphQualityOptions? options,
  }) {
    return assemble(
      BuildingGraphInput.fromIndoorDataset(dataset),
      validate: validate,
      strictFloorValidation: strictFloorValidation,
      strictConnectorValidation: strictConnectorValidation,
      options: options,
    );
  }

  /// Deep-clones JSON-style metadata maps so assembled graph elements are isolated
  /// from external mutations to source maps/lists.
  static Map<String, dynamic> cloneMap(Map<String, dynamic> source) {
    final result = <String, dynamic>{};
    for (final entry in source.entries) {
      result[entry.key] = _cloneValue(entry.value);
    }
    return result;
  }

  static dynamic _cloneValue(dynamic value) {
    if (value is Map) {
      return Map<String, dynamic>.unmodifiable({
        for (final e in value.entries) e.key.toString(): _cloneValue(e.value),
      });
    }
    if (value is List) {
      return List<dynamic>.unmodifiable(value.map(_cloneValue));
    }
    return value;
  }
}
