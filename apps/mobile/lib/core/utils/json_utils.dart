import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import '../models/building_model.dart';
import '../models/edge_model.dart';
import '../models/floor_model.dart';
import '../models/node_model.dart';
import '../models/semantic_metadata_model.dart';

/// Parsed indoor dataset model supporting both single-floor and multi-floor building payloads.
class IndoorDataset {
  final BuildingModel building;
  final FloorModel floor;
  final List<FloorModel> floors;
  final List<NodeModel> nodes;
  final List<EdgeModel> edges;
  final List<SemanticMetadataModel> semanticMetadata;

  const IndoorDataset({
    required this.building,
    required this.floor,
    this.floors = const [],
    required this.nodes,
    required this.edges,
    required this.semanticMetadata,
  });

  /// Returns all floors in the dataset, falling back to `[floor]` for
  /// single-floor datasets that omit the `floors` array.
  List<FloorModel> get effectiveFloors =>
      floors.isNotEmpty ? floors : <FloorModel>[floor];

  /// Whether this dataset spans multiple floors.
  bool get isMultiFloor => effectiveFloors.length > 1;

  /// Returns all nodes belonging to [floorId] without mutating [nodes].
  List<NodeModel> nodesForFloor(String floorId) =>
      List.unmodifiable(nodes.where((n) => n.floorId == floorId));

  /// Returns intra-floor edges whose start and end nodes both reside on [floorId].
  List<EdgeModel> intraFloorEdgesForFloor(String floorId) {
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

  /// Returns cross-floor connector edges connecting nodes on different floors.
  List<EdgeModel> get interFloorEdges {
    final floorByNodeId = <String, String>{
      for (final n in nodes) n.id: n.floorId,
    };
    return List.unmodifiable(
      edges.where((e) {
        final fromFloor = floorByNodeId[e.startNodeId];
        final toFloor = floorByNodeId[e.endNodeId];
        return fromFloor != null && toFloor != null && fromFloor != toFloor;
      }),
    );
  }

  factory IndoorDataset.fromJson(Map<String, dynamic> json) {
    final building = BuildingModel.fromJson(
      Map<String, dynamic>.from(json['building'] as Map),
    );
    final parsedFloors = (json['floors'] as List<dynamic>?)
            ?.map((e) => FloorModel.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList() ??
        const <FloorModel>[];

    final FloorModel primaryFloor;
    if (json['floor'] is Map) {
      primaryFloor = FloorModel.fromJson(
        Map<String, dynamic>.from(json['floor'] as Map),
      );
    } else if (parsedFloors.isNotEmpty) {
      primaryFloor = parsedFloors.first;
    } else {
      throw const FormatException(
        'IndoorDataset JSON must include either "floor" or a non-empty "floors" list.',
      );
    }

    final effectiveFloors = parsedFloors.isNotEmpty
        ? parsedFloors
        : <FloorModel>[primaryFloor];

    final nodes = (json['nodes'] as List<dynamic>)
        .map((e) => NodeModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final edges = (json['edges'] as List<dynamic>)
        .map((e) => EdgeModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final semanticMetadata = (json['semanticMetadata'] as List<dynamic>?)
            ?.map(
              (e) => SemanticMetadataModel.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList() ??
        const <SemanticMetadataModel>[];

    return IndoorDataset(
      building: building,
      floor: primaryFloor,
      floors: List<FloorModel>.unmodifiable(effectiveFloors),
      nodes: List<NodeModel>.unmodifiable(nodes),
      edges: List<EdgeModel>.unmodifiable(edges),
      semanticMetadata: List<SemanticMetadataModel>.unmodifiable(semanticMetadata),
    );
  }
}

/// JSON helper utilities
abstract final class JsonUtils {
  static const String defaultSingleFloorAsset = 'assets/test_data/vit_floor_1.json';
  static const String defaultMultiFloorAsset = 'assets/test_data/vit_two_floors.json';

  /// Loads mock dataset from bundled asset (single-floor default for backward compatibility).
  static Future<IndoorDataset> loadMockDatasetFromAsset([
    String assetPath = defaultSingleFloorAsset,
  ]) async {
    final jsonString = await rootBundle.loadString(assetPath);
    final map = jsonDecode(jsonString) as Map<String, dynamic>;
    return IndoorDataset.fromJson(map);
  }

  /// Loads a building-wide (multi-floor) dataset from a bundled test fixture asset.
  /// Keeps the data-source boundary explicit as a fixture loader (not a backend API).
  static Future<IndoorDataset> loadBuildingDatasetFromAsset([
    String assetPath = defaultMultiFloorAsset,
  ]) async {
    final jsonString = await rootBundle.loadString(assetPath);
    final map = jsonDecode(jsonString) as Map<String, dynamic>;
    return IndoorDataset.fromJson(map);
  }

  /// Parses raw JSON string into IndoorDataset
  static IndoorDataset parseDatasetString(String jsonString) {
    final map = jsonDecode(jsonString) as Map<String, dynamic>;
    return IndoorDataset.fromJson(map);
  }
}
