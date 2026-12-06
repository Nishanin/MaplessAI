import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/errors/exceptions.dart';
import '../../../core/models/edge_model.dart';
import '../../../core/models/navigation_request_model.dart';
import '../../../core/models/navigation_response_model.dart';
import '../../../core/models/node_model.dart';
import '../../../core/state/navigation_preferences_state.dart';
import '../../../core/state/spatial_state.dart';
import '../../mapping/services/sensor_models.dart';
import '../domain/spatial_graph.dart';
import '../models/alternative_routes_result.dart';
import '../models/position_estimate.dart';
import '../services/graph_position_matcher.dart';
import '../services/pathfinding_service.dart';
import '../services/turn_instruction_generator.dart';

/// User-facing lifecycle states for indoor navigation.
enum NavigationLifecycleStatus {
  ready,
  recalculating,
  active,
  floorTransition,
  destinationReached,
  noRoute,
  cancelled,
}

class NavigationState {
  final bool isLoading;
  final NavigationResponseModel? currentRoute;
  final String? errorMessage;
  final String? selectedStartNodeId;
  final String? selectedDestinationNodeId;
  final String? routeBuildingId;
  final NavigationPreferencesModel activePreferences;
  final NavigationLifecycleStatus lifecycleStatus;
  final List<RouteComparisonModel> routeComparisons;
  final int selectedAlternativeIndex;
  final int currentStepIndex;
  final PositionEstimate? latestPosition;
  final PositionMatchResult? latestPositionMatch;
  final double? liveDistanceToNextInstruction;
  final double? liveRemainingDistance;
  final bool isLiveTrackingEnabled;
  final int consecutiveOffRouteCount;
  final int rerouteCount;
  final String? trackingNotice;

  const NavigationState({
    this.isLoading = false,
    this.currentRoute,
    this.errorMessage,
    this.selectedStartNodeId,
    this.selectedDestinationNodeId,
    this.routeBuildingId,
    this.activePreferences = const NavigationPreferencesModel(),
    this.lifecycleStatus = NavigationLifecycleStatus.ready,
    this.routeComparisons = const [],
    this.selectedAlternativeIndex = 0,
    this.currentStepIndex = 0,
    this.latestPosition,
    this.latestPositionMatch,
    this.liveDistanceToNextInstruction,
    this.liveRemainingDistance,
    this.isLiveTrackingEnabled = false,
    this.consecutiveOffRouteCount = 0,
    this.rerouteCount = 0,
    this.trackingNotice,
  });

  TurnInstructionModel? get currentInstruction {
    final route = currentRoute;
    if (route == null || !route.success || route.turnInstructions.isEmpty) {
      return null;
    }
    final safeIdx = currentStepIndex.clamp(0, route.turnInstructions.length - 1);
    return route.turnInstructions[safeIdx];
  }

  TurnInstructionModel? get nextInstruction {
    final route = currentRoute;
    if (route == null || !route.success || route.turnInstructions.isEmpty) {
      return null;
    }
    final nextIdx = currentStepIndex + 1;
    if (nextIdx >= route.turnInstructions.length) return null;
    return route.turnInstructions[nextIdx];
  }

  bool get canAdvanceStep {
    final route = currentRoute;
    if (route == null || !route.success || route.turnInstructions.isEmpty) {
      return false;
    }
    return currentStepIndex < route.turnInstructions.length - 1;
  }

  bool get canStepBack {
    final route = currentRoute;
    if (route == null || !route.success || route.turnInstructions.isEmpty) {
      return false;
    }
    return currentStepIndex > 0;
  }

  /// Distance in meters to complete the current maneuver / reach the next instruction.
  double get distanceToNextInstruction {
    if (lifecycleStatus == NavigationLifecycleStatus.destinationReached) {
      return 0.0;
    }
    if (liveDistanceToNextInstruction != null) {
      return liveDistanceToNextInstruction!;
    }
    final current = currentInstruction;
    if (current == null) return 0.0;
    if (current.distance > 0) return current.distance;
    final next = nextInstruction;
    return next != null && next.distance > 0 ? next.distance : 0.0;
  }

  /// Cumulative remaining route distance in meters from current progress onward.
  double get remainingDistance {
    final route = currentRoute;
    if (route == null || !route.success) return 0.0;
    if (lifecycleStatus == NavigationLifecycleStatus.destinationReached) {
      return 0.0;
    }
    if (liveRemainingDistance != null) {
      return liveRemainingDistance!;
    }
    final instructions = route.turnInstructions;
    if (instructions.isEmpty) return route.totalDistance;
    var remaining = 0.0;
    for (var i = currentStepIndex; i < instructions.length; i++) {
      remaining += instructions[i].distance;
    }
    return remaining;
  }

  /// Estimated remaining travel time in seconds at standard walking speed.
  double get remainingTimeSeconds {
    final route = currentRoute;
    if (route == null || !route.success) return 0.0;
    final remDist = remainingDistance;
    if (remDist <= 0) return 0.0;
    if (route.totalDistance <= 0) return route.estimatedTimeSeconds;
    return route.estimatedTimeSeconds * (remDist / route.totalDistance);
  }

  /// Node ID representing the user's current progress checkpoint along the active route.
  String? get activeProgressNodeId {
    final route = currentRoute;
    if (route == null || !route.success) return selectedStartNodeId;
    final current = currentInstruction;
    if (current?.nodeId != null) return current!.nodeId;
    if (route.pathNodeIds.isEmpty) return selectedStartNodeId;
    if (lifecycleStatus == NavigationLifecycleStatus.destinationReached) {
      return route.pathNodeIds.last;
    }
    return route.pathNodeIds.first;
  }

  /// Active floor transition if the current instruction is a vertical transition,
  /// or the next upcoming transition remaining on the route.
  FloorTransitionModel? get activeOrUpcomingFloorTransition {
    final route = currentRoute;
    if (route == null || !route.success || route.floorTransitions.isEmpty) {
      return null;
    }
    if (lifecycleStatus == NavigationLifecycleStatus.destinationReached) {
      return null;
    }

    final current = currentInstruction;
    if (current != null &&
        classifyTurnInstruction(current.instruction) ==
            TurnType.floorTransition) {
      final matched = route.floorTransitions
          .where((t) => t.nodeId == current.nodeId)
          .firstOrNull;
      if (matched != null) return matched;
    }

    final instructions = route.turnInstructions;
    for (var i = currentStepIndex; i < instructions.length; i++) {
      final step = instructions[i];
      if (classifyTurnInstruction(step.instruction) ==
          TurnType.floorTransition) {
        final matched = route.floorTransitions
            .where((t) => t.nodeId == step.nodeId)
            .firstOrNull;
        if (matched != null) return matched;
      }
    }

    return route.floorTransitions.firstOrNull;
  }

  /// Classifies a [TurnInstructionModel.instruction] string into a [TurnType].
  static TurnType classifyTurnInstruction(String instruction) {
    final lower = instruction.toLowerCase();
    if (lower.startsWith('start ')) return TurnType.start;
    if (lower.startsWith('arrive ')) return TurnType.arrival;
    if (lower.startsWith('take the ') || lower.startsWith('proceed to ')) {
      return TurnType.floorTransition;
    }
    if (lower.contains('u-turn')) return TurnType.uTurn;
    if (lower.contains('sharp left')) return TurnType.sharpLeft;
    if (lower.contains('sharp right')) return TurnType.sharpRight;
    if (lower.contains('slight left')) return TurnType.slightLeft;
    if (lower.contains('slight right')) return TurnType.slightRight;
    if (lower.contains('turn left')) return TurnType.left;
    if (lower.contains('turn right')) return TurnType.right;
    return TurnType.straight;
  }

  NavigationState copyWith({
    bool? isLoading,
    NavigationResponseModel? currentRoute,
    bool clearCurrentRoute = false,
    String? errorMessage,
    String? selectedStartNodeId,
    bool clearStartNodeId = false,
    String? selectedDestinationNodeId,
    bool clearDestinationNodeId = false,
    String? routeBuildingId,
    bool clearRouteBuildingId = false,
    NavigationPreferencesModel? activePreferences,
    NavigationLifecycleStatus? lifecycleStatus,
    List<RouteComparisonModel>? routeComparisons,
    int? selectedAlternativeIndex,
    int? currentStepIndex,
    PositionEstimate? latestPosition,
    bool clearLatestPosition = false,
    PositionMatchResult? latestPositionMatch,
    bool clearLatestPositionMatch = false,
    double? liveDistanceToNextInstruction,
    double? liveRemainingDistance,
    bool clearLiveDistances = false,
    bool? isLiveTrackingEnabled,
    int? consecutiveOffRouteCount,
    int? rerouteCount,
    String? trackingNotice,
    bool clearTrackingNotice = false,
  }) {
    return NavigationState(
      isLoading: isLoading ?? this.isLoading,
      currentRoute: clearCurrentRoute
          ? null
          : (currentRoute ?? this.currentRoute),
      errorMessage: errorMessage,
      selectedStartNodeId: clearStartNodeId
          ? null
          : (selectedStartNodeId ?? this.selectedStartNodeId),
      selectedDestinationNodeId: clearDestinationNodeId
          ? null
          : (selectedDestinationNodeId ?? this.selectedDestinationNodeId),
      routeBuildingId: clearRouteBuildingId
          ? null
          : (routeBuildingId ?? this.routeBuildingId),
      activePreferences: activePreferences ?? this.activePreferences,
      lifecycleStatus: lifecycleStatus ?? this.lifecycleStatus,
      routeComparisons: routeComparisons ?? this.routeComparisons,
      selectedAlternativeIndex:
          selectedAlternativeIndex ?? this.selectedAlternativeIndex,
      currentStepIndex: currentStepIndex ?? this.currentStepIndex,
      latestPosition: clearLatestPosition
          ? null
          : (latestPosition ?? this.latestPosition),
      latestPositionMatch: clearLatestPositionMatch
          ? null
          : (latestPositionMatch ?? this.latestPositionMatch),
      liveDistanceToNextInstruction: clearLiveDistances
          ? null
          : (liveDistanceToNextInstruction ??
                this.liveDistanceToNextInstruction),
      liveRemainingDistance: clearLiveDistances
          ? null
          : (liveRemainingDistance ?? this.liveRemainingDistance),
      isLiveTrackingEnabled:
          isLiveTrackingEnabled ?? this.isLiveTrackingEnabled,
      consecutiveOffRouteCount:
          consecutiveOffRouteCount ?? this.consecutiveOffRouteCount,
      rerouteCount: rerouteCount ?? this.rerouteCount,
      trackingNotice: clearTrackingNotice
          ? null
          : (trackingNotice ?? this.trackingNotice),
    );
  }
}

class NavigationController extends StateNotifier<NavigationState> {
  final IPathfindingService _service;
  final GraphPositionMatcher _positionMatcher;
  final NavigationPreferencesModel Function()? _preferencesReader;
  final SpatialGraph? Function()? _activeGraphReader;
  final int requiredStepConfirmations;
  final int requiredArrivalConfirmations;
  final int requiredDeviationConfirmations;
  final Duration rerouteCooldown;

  SpatialGraph? _lastComputedGraph;
  SensorPositionAnchor? _sensorAnchor;
  double? _lastRawPdrX;
  double? _lastRawPdrY;
  bool _isPausedForLifecycle = false;
  int? _pendingStepIndex;
  int _pendingStepCount = 0;
  int _arrivalConfirmCount = 0;
  int _offRouteConfirmCount = 0;
  DateTime? _lastRerouteAt;

  @visibleForTesting
  SensorPositionAnchor? get debugSensorAnchor => _sensorAnchor;

  NavigationController({
    IPathfindingService? service,
    GraphPositionMatcher? positionMatcher,
    NavigationPreferencesModel Function()? preferencesReader,
    SpatialGraph? Function()? activeGraphReader,
    this.requiredStepConfirmations = 2,
    this.requiredArrivalConfirmations = 2,
    this.requiredDeviationConfirmations = 3,
    this.rerouteCooldown = const Duration(seconds: 5),
  }) : _service = service ?? PathfindingService(),
       _positionMatcher = positionMatcher ?? const GraphPositionMatcher(),
       _preferencesReader = preferencesReader,
       _activeGraphReader = activeGraphReader,
       super(
         NavigationState(
           activePreferences:
               preferencesReader?.call() ?? const NavigationPreferencesModel(),
         ),
       );

  static NavigationLifecycleStatus _deriveLifecycleForStep(
    NavigationResponseModel route,
    int stepIndex,
  ) {
    if (!route.success) return NavigationLifecycleStatus.noRoute;
    final instructions = route.turnInstructions;
    if (instructions.isEmpty) return NavigationLifecycleStatus.active;
    final safeIdx = stepIndex.clamp(0, instructions.length - 1);
    final step = instructions[safeIdx];
    final type = NavigationState.classifyTurnInstruction(step.instruction);
    if (type == TurnType.arrival || safeIdx == instructions.length - 1) {
      return NavigationLifecycleStatus.destinationReached;
    }
    if (type == TurnType.floorTransition) {
      return NavigationLifecycleStatus.floorTransition;
    }
    return NavigationLifecycleStatus.active;
  }

  void setStartNode(String? nodeId) {
    state = state.copyWith(
      selectedStartNodeId: nodeId,
      clearStartNodeId: nodeId == null,
      errorMessage: state.errorMessage,
      lifecycleStatus: state.currentRoute == null &&
              state.lifecycleStatus == NavigationLifecycleStatus.cancelled
          ? NavigationLifecycleStatus.ready
          : state.lifecycleStatus,
    );
  }

  void setDestinationNode(String? nodeId) {
    state = state.copyWith(
      selectedDestinationNodeId: nodeId,
      clearDestinationNodeId: nodeId == null,
      errorMessage: state.errorMessage,
      lifecycleStatus: state.currentRoute == null &&
              state.lifecycleStatus == NavigationLifecycleStatus.cancelled
          ? NavigationLifecycleStatus.ready
          : state.lifecycleStatus,
    );
  }

  /// Computes primary and alternative routes over an explicit [SpatialGraph].
  Future<void> calculateRoute(
    SpatialGraph graph,
    String buildingId, {
    NavigationPreferencesModel? preferences,
    int maxAlternatives = 3,
  }) async {
    final resolvedPreferences =
        preferences ?? _preferencesReader?.call() ?? state.activePreferences;

    if (state.selectedStartNodeId == null ||
        (!resolvedPreferences.emergencyMode &&
            state.selectedDestinationNodeId == null)) {
      state = state.copyWith(
        clearCurrentRoute: true,
        clearRouteBuildingId: true,
        activePreferences: resolvedPreferences,
        lifecycleStatus: NavigationLifecycleStatus.noRoute,
        routeComparisons: const [],
        selectedAlternativeIndex: 0,
        currentStepIndex: 0,
        errorMessage: 'Please select both start and destination locations',
      );
      return;
    }

    if (graph.isEmpty) {
      state = state.copyWith(
        isLoading: false,
        clearCurrentRoute: true,
        clearRouteBuildingId: true,
        activePreferences: resolvedPreferences,
        lifecycleStatus: NavigationLifecycleStatus.noRoute,
        routeComparisons: const [],
        selectedAlternativeIndex: 0,
        currentStepIndex: 0,
        errorMessage: 'Active building graph is empty. Unable to compute route.',
      );
      return;
    }

    _lastComputedGraph = graph;
    state = state.copyWith(
      isLoading: true,
      errorMessage: null,
      activePreferences: resolvedPreferences,
      lifecycleStatus: NavigationLifecycleStatus.recalculating,
    );

    try {
      final request = NavigationRequestModel(
        buildingId: buildingId,
        startNodeId: state.selectedStartNodeId!,
        destinationNodeId: state.selectedDestinationNodeId ?? '',
        preferences: resolvedPreferences,
      );

      late final NavigationResponseModel primaryResponse;
      List<RouteComparisonModel> comparisons = const [];

      if (resolvedPreferences.emergencyMode) {
        primaryResponse = await _service.computeRoute(graph, request);
        if (primaryResponse.success) {
          comparisons = [
            RouteComparisonModel(
              routeIndex: 0,
              route: primaryResponse,
              totalDistance: primaryResponse.totalDistance,
              estimatedTimeSeconds: primaryResponse.estimatedTimeSeconds,
              floorTransitionCount: primaryResponse.floorTransitions.length,
              pathNodeIds: primaryResponse.pathNodeIds,
              edgeIds: primaryResponse.edgeIds,
              distanceDeltaFromPrimary: 0.0,
              timeDeltaFromPrimary: 0.0,
            ),
          ];
        }
      } else {
        final altResult = await _service.computeAlternativeRoutes(
          graph,
          request,
          maxRoutes: maxAlternatives,
        );
        if (altResult.success && altResult.routes.isNotEmpty) {
          primaryResponse = altResult.routes.first;
          comparisons = altResult.comparisons;
        } else {
          primaryResponse = NavigationResponseModel(
            success: false,
            pathNodeIds: const [],
            totalDistance: 0.0,
            estimatedTimeSeconds: 0.0,
            turnInstructions: const [],
            floorTransitions: const [],
            message: altResult.message,
            routeStatus: altResult.routeStatus,
            algorithm: altResult.algorithm,
            nodesExplored: altResult.totalNodesExplored,
          );
        }
      }

      final lifecycle = _deriveLifecycleForStep(primaryResponse, 0);
      _resetTrackingCounters();
      state = state.copyWith(
        isLoading: false,
        currentRoute: primaryResponse,
        routeBuildingId: buildingId,
        activePreferences: resolvedPreferences,
        lifecycleStatus: lifecycle,
        routeComparisons: comparisons,
        selectedAlternativeIndex: 0,
        currentStepIndex: 0,
        clearLiveDistances: true,
        consecutiveOffRouteCount: 0,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        clearCurrentRoute: true,
        clearRouteBuildingId: true,
        activePreferences: resolvedPreferences,
        lifecycleStatus: NavigationLifecycleStatus.noRoute,
        routeComparisons: const [],
        selectedAlternativeIndex: 0,
        currentStepIndex: 0,
        errorMessage: e.toString(),
      );
    }
  }

  /// Computes a route using the authoritative building-wide [buildingGraph]
  /// (falling back to [fallbackNodes]/[fallbackEdges] only when no pre-built
  /// building graph exists).
  Future<void> calculateRouteFromBuilding({
    required SpatialGraph? buildingGraph,
    required String buildingId,
    List<NodeModel> fallbackNodes = const [],
    List<EdgeModel> fallbackEdges = const [],
    String? startNodeId,
    String? destinationNodeId,
    NavigationPreferencesModel? preferences,
    int maxAlternatives = 3,
  }) async {
    final effectiveStart = startNodeId ?? state.selectedStartNodeId;
    final effectiveDest = destinationNodeId ?? state.selectedDestinationNodeId;
    final resolvedPreferences =
        preferences ?? _preferencesReader?.call() ?? state.activePreferences;

    if (startNodeId != null || destinationNodeId != null) {
      state = state.copyWith(
        selectedStartNodeId: effectiveStart,
        clearStartNodeId: effectiveStart == null,
        selectedDestinationNodeId: effectiveDest,
        clearDestinationNodeId: effectiveDest == null,
        activePreferences: resolvedPreferences,
      );
    }

    if (effectiveStart == null ||
        (!resolvedPreferences.emergencyMode && effectiveDest == null)) {
      state = state.copyWith(
        isLoading: false,
        clearCurrentRoute: true,
        clearRouteBuildingId: true,
        activePreferences: resolvedPreferences,
        lifecycleStatus: NavigationLifecycleStatus.noRoute,
        routeComparisons: const [],
        selectedAlternativeIndex: 0,
        currentStepIndex: 0,
        errorMessage: 'Please select both start and destination locations',
      );
      return;
    }

    SpatialGraph? resolvedGraph;
    if (buildingGraph != null && buildingGraph.isNotEmpty) {
      resolvedGraph = buildingGraph;
    } else if (fallbackNodes.isNotEmpty) {
      try {
        resolvedGraph = SpatialGraph.fromNodesAndEdges(
          fallbackNodes,
          fallbackEdges,
        );
      } on GraphException catch (e) {
        state = state.copyWith(
          isLoading: false,
          clearCurrentRoute: true,
          clearRouteBuildingId: true,
          activePreferences: resolvedPreferences,
          lifecycleStatus: NavigationLifecycleStatus.noRoute,
          routeComparisons: const [],
          selectedAlternativeIndex: 0,
          currentStepIndex: 0,
          errorMessage: 'Invalid building graph: ${e.message}',
        );
        return;
      } catch (e) {
        state = state.copyWith(
          isLoading: false,
          clearCurrentRoute: true,
          clearRouteBuildingId: true,
          activePreferences: resolvedPreferences,
          lifecycleStatus: NavigationLifecycleStatus.noRoute,
          routeComparisons: const [],
          selectedAlternativeIndex: 0,
          currentStepIndex: 0,
          errorMessage: 'Unable to construct building graph: $e',
        );
        return;
      }
    }

    if (resolvedGraph == null || resolvedGraph.isEmpty) {
      state = state.copyWith(
        isLoading: false,
        clearCurrentRoute: true,
        clearRouteBuildingId: true,
        activePreferences: resolvedPreferences,
        lifecycleStatus: NavigationLifecycleStatus.noRoute,
        routeComparisons: const [],
        selectedAlternativeIndex: 0,
        currentStepIndex: 0,
        errorMessage: 'No valid building graph is available for routing.',
      );
      return;
    }

    await calculateRoute(
      resolvedGraph,
      buildingId,
      preferences: resolvedPreferences,
      maxAlternatives: maxAlternatives,
    );
  }

  /// Switches the active route to an already-computed alternative route
  /// at [index], preserving accessibility preferences and resetting step index.
  void selectAlternativeRoute(int index) {
    if (index < 0 || index >= state.routeComparisons.length) return;
    final selectedComparison = state.routeComparisons[index];
    final nextRoute = selectedComparison.route;
    final lifecycle = _deriveLifecycleForStep(nextRoute, 0);
    _resetTrackingCounters();
    state = state.copyWith(
      currentRoute: nextRoute,
      selectedAlternativeIndex: index,
      currentStepIndex: 0,
      lifecycleStatus: lifecycle,
      clearLiveDistances: true,
      consecutiveOffRouteCount: 0,
      errorMessage: null,
    );
  }

  /// Advances turn-by-turn guidance by one step, transitioning to
  /// [NavigationLifecycleStatus.floorTransition] or [NavigationLifecycleStatus.destinationReached].
  void advanceStep() {
    final route = state.currentRoute;
    if (route == null || !route.success || route.turnInstructions.isEmpty) {
      return;
    }
    if (state.currentStepIndex >= route.turnInstructions.length - 1) {
      state = state.copyWith(
        lifecycleStatus: NavigationLifecycleStatus.destinationReached,
        clearLiveDistances: true,
        errorMessage: null,
      );
      return;
    }
    final nextIdx = state.currentStepIndex + 1;
    final graph = _resolveActiveGraph();
    if (graph != null) {
      _maybeRebaseAnchorForStep(graph, route, nextIdx);
    }
    state = state.copyWith(
      currentStepIndex: nextIdx,
      lifecycleStatus: _deriveLifecycleForStep(route, nextIdx),
      clearLiveDistances: true,
      errorMessage: null,
    );
  }

  /// Steps back one instruction during turn-by-turn review.
  void previousStep() {
    final route = state.currentRoute;
    if (route == null || !route.success || route.turnInstructions.isEmpty) {
      return;
    }
    if (state.currentStepIndex <= 0) return;
    final prevIdx = state.currentStepIndex - 1;
    final graph = _resolveActiveGraph();
    if (graph != null) {
      _maybeRebaseAnchorForStep(graph, route, prevIdx);
    }
    state = state.copyWith(
      currentStepIndex: prevIdx,
      lifecycleStatus: _deriveLifecycleForStep(route, prevIdx),
      clearLiveDistances: true,
      errorMessage: null,
    );
  }

  /// Jumps directly to instruction [stepIndex] along the active route.
  void jumpToStep(int stepIndex) {
    final route = state.currentRoute;
    if (route == null || !route.success || route.turnInstructions.isEmpty) {
      return;
    }
    final clamped = stepIndex.clamp(0, route.turnInstructions.length - 1);
    final graph = _resolveActiveGraph();
    if (graph != null) {
      _maybeRebaseAnchorForStep(graph, route, clamped);
    }
    state = state.copyWith(
      currentStepIndex: clamped,
      lifecycleStatus: _deriveLifecycleForStep(route, clamped),
      clearLiveDistances: true,
      errorMessage: null,
    );
  }

  /// Confirms physical arrival on [toFloorId] after a vertical transition,
  /// advances past the floor transition instruction, and rebases [_sensorAnchor]
  /// onto the arrival connector node on [toFloorId].
  void confirmFloorTransition(String toFloorId) {
    final route = state.currentRoute;
    final graph = _resolveActiveGraph();
    if (route == null || !route.success || graph == null) return;

    final instructions = route.turnInstructions;
    int? targetStepIdx;
    for (var i = 0; i < instructions.length; i++) {
      final inst = instructions[i];
      if (NavigationState.classifyTurnInstruction(inst.instruction) ==
              TurnType.floorTransition &&
          inst.nodeId != null &&
          graph.getNode(inst.nodeId!)?.floorId == toFloorId) {
        targetStepIdx =
            (i + 1 < instructions.length) ? i + 1 : i;
        break;
      }
    }

    targetStepIdx ??= state.canAdvanceStep
        ? state.currentStepIndex + 1
        : state.currentStepIndex;

    final entryNode = _resolveFloorEntryNode(graph, route, toFloorId);
    if (entryNode != null && _sensorAnchor != null) {
      _rebaseAnchorToNode(entryNode);
    }

    _resetTrackingCounters();
    state = state.copyWith(
      currentStepIndex: targetStepIdx,
      lifecycleStatus: _deriveLifecycleForStep(route, targetStepIdx),
      clearLiveDistances: true,
      trackingNotice: state.isLiveTrackingEnabled
          ? 'Floor transition confirmed — tracking resumed on new floor'
          : state.trackingNotice,
      errorMessage: null,
    );
  }

  /// Marks navigation as completed upon arriving at the destination.
  void markDestinationReached() {
    final route = state.currentRoute;
    if (route == null || !route.success) return;
    final lastIdx = route.turnInstructions.isNotEmpty
        ? route.turnInstructions.length - 1
        : 0;
    state = state.copyWith(
      currentStepIndex: lastIdx,
      lifecycleStatus: NavigationLifecycleStatus.destinationReached,
      clearLiveDistances: true,
      errorMessage: null,
    );
  }

  /// Cancels active navigation while preserving selected endpoints and preferences.
  void cancelNavigation() {
    _resetTrackingCounters();
    _sensorAnchor = null;
    _lastRawPdrX = null;
    _lastRawPdrY = null;
    _isPausedForLifecycle = false;
    state = state.copyWith(
      isLoading: false,
      clearCurrentRoute: true,
      clearRouteBuildingId: true,
      routeComparisons: const [],
      selectedAlternativeIndex: 0,
      currentStepIndex: 0,
      clearLatestPosition: true,
      clearLatestPositionMatch: true,
      clearLiveDistances: true,
      isLiveTrackingEnabled: false,
      consecutiveOffRouteCount: 0,
      clearTrackingNotice: true,
      errorMessage: null,
      lifecycleStatus: NavigationLifecycleStatus.cancelled,
    );
  }

  /// Pauses live position ingestion while app is backgrounded or inactive.
  void onAppPaused() {
    _isPausedForLifecycle = true;
    _resetTrackingCounters();
    if (!state.isLiveTrackingEnabled) return;
    state = state.copyWith(
      trackingNotice: 'Live tracking paused in background',
      errorMessage: state.errorMessage,
    );
  }

  /// Resumes live position ingestion cleanly, rebasing PDR baseline so
  /// buffered background step batches do not cause coordinate jumps.
  void onAppResumed({SensorState? latestSensorState}) {
    _isPausedForLifecycle = false;
    _resetTrackingCounters();
    if (latestSensorState != null) {
      _lastRawPdrX = latestSensorState.x;
      _lastRawPdrY = latestSensorState.y;
      if (_sensorAnchor != null) {
        final anchorFloor = _sensorAnchor!.floorId;
        final currentPos = state.latestPosition;
        final preserveWorldX =
            (currentPos != null && state.latestPositionMatch?.floorId == anchorFloor)
                ? currentPos.x
                : _sensorAnchor!.originX;
        final preserveWorldY =
            (currentPos != null && state.latestPositionMatch?.floorId == anchorFloor)
                ? currentPos.y
                : _sensorAnchor!.originY;
        _sensorAnchor = SensorPositionAnchor(
          originX: preserveWorldX,
          originY: preserveWorldY,
          floorId: anchorFloor,
          baselinePdrX: latestSensorState.x,
          baselinePdrY: latestSensorState.y,
        );
      }
    }
    if (!state.isLiveTrackingEnabled) return;
    state = state.copyWith(
      trackingNotice: 'Live tracking resumed',
      errorMessage: state.errorMessage,
    );
  }

  /// Enables or disables live PDR position ingestion, optionally establishing an
  /// initial [SensorPositionAnchor] at the route start node.
  void setLiveTrackingEnabled(
    bool enabled, {
    SensorPositionAnchor? anchor,
    SensorState? initialSensorState,
    SpatialGraph? graph,
  }) {
    _resetTrackingCounters();
    _isPausedForLifecycle = false;
    if (!enabled) {
      _sensorAnchor = null;
      _lastRawPdrX = null;
      _lastRawPdrY = null;
      state = state.copyWith(
        isLiveTrackingEnabled: false,
        consecutiveOffRouteCount: 0,
        clearLiveDistances: true,
        clearTrackingNotice: true,
        errorMessage: state.errorMessage,
      );
      return;
    }

    if (initialSensorState != null) {
      _lastRawPdrX = initialSensorState.x;
      _lastRawPdrY = initialSensorState.y;
    }

    if (anchor != null) {
      _sensorAnchor = anchor;
    } else if (initialSensorState != null) {
      _sensorAnchor = _buildDefaultAnchor(
        initialSensorState,
        graph: graph,
      );
    }

    state = state.copyWith(
      isLiveTrackingEnabled: true,
      consecutiveOffRouteCount: 0,
      trackingNotice: 'Live position tracking enabled',
      errorMessage: state.errorMessage,
    );
  }

  /// Adapts Nishant's [SensorState] telemetry to the agreed [PositionEstimate]
  /// contract using an anchor on the active building graph, then runs live tracking.
  Future<void> ingestSensorState(
    SensorState sensorState, {
    SpatialGraph? graph,
  }) async {
    if (!state.isLiveTrackingEnabled || _isPausedForLifecycle) return;
    final resolvedGraph = graph ?? _resolveActiveGraph();
    if (resolvedGraph == null || resolvedGraph.isEmpty) return;

    _lastRawPdrX = sensorState.x;
    _lastRawPdrY = sensorState.y;
    _sensorAnchor ??= _buildDefaultAnchor(sensorState, graph: resolvedGraph);
    final estimate = PositionEstimate.fromSensorState(
      sensorState,
      anchor: _sensorAnchor,
    );
    await ingestPositionEstimate(estimate, graph: resolvedGraph);
  }

  /// Consumes a [PositionEstimate], performs noise gating and hysteresis-protected
  /// step progression, floor transition / arrival detection, and off-route rerouting.
  Future<void> ingestPositionEstimate(
    PositionEstimate estimate, {
    SpatialGraph? graph,
  }) async {
    final resolvedGraph = graph ?? _resolveActiveGraph();
    final route = state.currentRoute;
    if (resolvedGraph == null ||
        resolvedGraph.isEmpty ||
        route == null ||
        !route.success ||
        state.isLoading ||
        state.lifecycleStatus == NavigationLifecycleStatus.destinationReached ||
        state.lifecycleStatus == NavigationLifecycleStatus.cancelled) {
      return;
    }

    final fallbackFloorId = _resolveCurrentStepFloorId(resolvedGraph, route);
    final match = _positionMatcher.match(
      graph: resolvedGraph,
      estimate: estimate,
      activeRoute: route,
      currentStepIndex: state.currentStepIndex,
      fallbackFloorId: fallbackFloorId,
      preferences: state.activePreferences,
    );

    // Reject noisy / unreliable estimates without advancing steps or triggering reroutes
    if (!match.isReliable) {
      _pendingStepIndex = null;
      _pendingStepCount = 0;
      _arrivalConfirmCount = 0;
      _offRouteConfirmCount = 0;
      state = state.copyWith(
        latestPosition: estimate,
        latestPositionMatch: match,
        consecutiveOffRouteCount: 0,
        trackingNotice:
            match.rejectionReason ?? 'Unreliable position estimate ignored',
        errorMessage: state.errorMessage,
      );
      return;
    }

    if (match.isOnRoute) {
      _offRouteConfirmCount = 0;

      // 1. Confirmed Destination Arrival Gate
      if (match.isNearDestination) {
        _arrivalConfirmCount++;
        _pendingStepIndex = null;
        _pendingStepCount = 0;

        if (_arrivalConfirmCount >= requiredArrivalConfirmations) {
          final lastIdx = route.turnInstructions.isNotEmpty
              ? route.turnInstructions.length - 1
              : 0;
          state = state.copyWith(
            latestPosition: estimate,
            latestPositionMatch: match,
            currentStepIndex: lastIdx,
            lifecycleStatus: NavigationLifecycleStatus.destinationReached,
            liveDistanceToNextInstruction: 0.0,
            liveRemainingDistance: 0.0,
            consecutiveOffRouteCount: 0,
            trackingNotice: 'Arrived at destination',
            errorMessage: null,
          );
          return;
        }
      } else {
        _arrivalConfirmCount = 0;
      }

      // 2. Hysteresis-Gated Automatic Step Progression
      var committedStep = state.currentStepIndex;
      var committedLifecycle = _deriveLifecycleForStep(route, committedStep);
      final suggested = match.suggestedStepIndex;

      if (suggested != null && suggested > state.currentStepIndex) {
        if (_pendingStepIndex == suggested) {
          _pendingStepCount++;
        } else {
          _pendingStepIndex = suggested;
          _pendingStepCount = 1;
        }

        if (_pendingStepCount >= requiredStepConfirmations) {
          committedStep = suggested;
          committedLifecycle = _deriveLifecycleForStep(route, committedStep);
          _pendingStepIndex = null;
          _pendingStepCount = 0;
        }
      } else {
        _pendingStepIndex = null;
        _pendingStepCount = 0;
      }

      // 3. Rebase relative PDR anchor after an explicit floor transition so next-floor
      // movements are measured from the entry connector node on the new floor.
      if (estimate.floorId != null &&
          _sensorAnchor != null &&
          _sensorAnchor!.floorId != match.floorId &&
          match.floorId != null) {
        final entryNode =
            _resolveFloorEntryNode(resolvedGraph, route, match.floorId!) ??
            (state.activeProgressNodeId != null
                ? resolvedGraph.getNode(state.activeProgressNodeId!)
                : null);
        if (entryNode != null) {
          _rebaseAnchorToNode(entryNode);
        }
      }

      state = state.copyWith(
        latestPosition: estimate,
        latestPositionMatch: match,
        currentStepIndex: committedStep,
        lifecycleStatus: committedLifecycle,
        liveDistanceToNextInstruction: match.distanceToNextInstruction,
        liveRemainingDistance: match.remainingRouteDistance,
        consecutiveOffRouteCount: 0,
        trackingNotice:
            committedLifecycle == NavigationLifecycleStatus.floorTransition
                ? 'Floor transition detected — proceed to next floor'
                : 'On route (${match.distanceToActiveRoute.toStringAsFixed(1)} m offset)',
        errorMessage: null,
      );
      return;
    }

    // Off-route handling with confirmation threshold + cooldown guard
    _pendingStepIndex = null;
    _pendingStepCount = 0;
    _arrivalConfirmCount = 0;
    _offRouteConfirmCount++;

    state = state.copyWith(
      latestPosition: estimate,
      latestPositionMatch: match,
      consecutiveOffRouteCount: _offRouteConfirmCount,
      trackingNotice:
          'Off-route detected ($_offRouteConfirmCount/$requiredDeviationConfirmations)',
      errorMessage: state.errorMessage,
    );

    if (_offRouteConfirmCount < requiredDeviationConfirmations) {
      return;
    }

    if (_lastRerouteAt != null &&
        estimate.timestamp.difference(_lastRerouteAt!) < rerouteCooldown) {
      state = state.copyWith(
        trackingNotice: 'Off-route — waiting for reroute cooldown',
        errorMessage: state.errorMessage,
      );
      return;
    }

    final rerouteNode = match.nearestRerouteNode ?? match.nearestNode;
    if (rerouteNode == null) {
      return;
    }

    _lastRerouteAt = estimate.timestamp;
    _offRouteConfirmCount = 0;
    final previousRerouteCount = state.rerouteCount;
    final buildingId = state.routeBuildingId ?? 'default';
    final preferences = _preferencesReader?.call() ?? state.activePreferences;

    state = state.copyWith(
      selectedStartNodeId: rerouteNode.id,
      trackingNotice: 'Deviation confirmed — recalculating from ${rerouteNode.name}',
      errorMessage: null,
    );

    await calculateRoute(
      resolvedGraph,
      buildingId,
      preferences: preferences,
    );

    state = state.copyWith(
      latestPosition: estimate,
      latestPositionMatch: match,
      rerouteCount: previousRerouteCount + 1,
      consecutiveOffRouteCount: 0,
      trackingNotice: 'Rerouted from ${rerouteNode.name}',
      errorMessage: state.errorMessage,
    );
  }

  SpatialGraph? _resolveActiveGraph() {
    final spatialGraph = _activeGraphReader?.call();
    if (spatialGraph != null && spatialGraph.isNotEmpty) {
      return spatialGraph;
    }
    return _lastComputedGraph;
  }

  String? _resolveCurrentStepFloorId(
    SpatialGraph graph,
    NavigationResponseModel route,
  ) {
    final progressId = state.activeProgressNodeId;
    if (progressId != null) {
      final node = graph.getNode(progressId);
      if (node != null) return node.floorId;
    }
    if (route.pathNodeIds.isNotEmpty) {
      return graph.getNode(route.pathNodeIds.first)?.floorId;
    }
    return null;
  }

  SensorPositionAnchor? _buildDefaultAnchor(
    SensorState sensorState, {
    SpatialGraph? graph,
  }) {
    final resolvedGraph = graph ?? _resolveActiveGraph();
    if (resolvedGraph == null) return null;
    final startId =
        state.activeProgressNodeId ??
        state.selectedStartNodeId ??
        state.currentRoute?.pathNodeIds.firstOrNull;
    if (startId == null) return null;
    final node = resolvedGraph.getNode(startId);
    if (node == null) return null;
    return SensorPositionAnchor.fromSensorState(
      originX: node.x,
      originY: node.y,
      floorId: node.floorId,
      sensorState: sensorState,
    );
  }

  void _resetTrackingCounters() {
    _pendingStepIndex = null;
    _pendingStepCount = 0;
    _arrivalConfirmCount = 0;
    _offRouteConfirmCount = 0;
  }

  /// Recalculates an active route when persisted navigation preferences change,
  /// preserving start/destination and never falling back to inaccessible paths.
  Future<void> handlePreferencesChange(
    NavigationPreferencesModel? previous,
    NavigationPreferencesModel next,
  ) async {
    if (previous == next && state.activePreferences == next) return;

    final hasActiveRouteContext =
        state.currentRoute != null &&
        state.routeBuildingId != null &&
        state.selectedStartNodeId != null &&
        (state.selectedDestinationNodeId != null || next.emergencyMode);

    if (!hasActiveRouteContext) {
      state = state.copyWith(
        currentRoute: state.currentRoute,
        routeBuildingId: state.routeBuildingId,
        errorMessage: state.errorMessage,
        activePreferences: next,
      );
      return;
    }

    final spatialGraph = _activeGraphReader?.call();
    final graphToUse =
        (spatialGraph != null && spatialGraph.isNotEmpty)
            ? spatialGraph
            : _lastComputedGraph;

    if (graphToUse == null || graphToUse.isEmpty) {
      state = state.copyWith(
        currentRoute: state.currentRoute,
        routeBuildingId: state.routeBuildingId,
        errorMessage: state.errorMessage,
        activePreferences: next,
      );
      return;
    }

    await calculateRoute(
      graphToUse,
      state.routeBuildingId!,
      preferences: next,
    );
  }

  /// Invalidates stale routes when the active building or its graph snapshot changes.
  void handleSpatialStateChange(SpatialState? previous, SpatialState next) {
    final prevBuildingId = previous?.selectedBuilding?.id;
    final nextBuildingId = next.selectedBuilding?.id;

    if (prevBuildingId != null && prevBuildingId != nextBuildingId) {
      clearRoute();
    } else if (prevBuildingId != null &&
        prevBuildingId == nextBuildingId &&
        previous?.buildingGraph != next.buildingGraph &&
        state.routeBuildingId == prevBuildingId) {
      clearRoute();
    }
  }

  void clearRoute() {
    _lastComputedGraph = null;
    _sensorAnchor = null;
    _lastRawPdrX = null;
    _lastRawPdrY = null;
    _isPausedForLifecycle = false;
    _lastRerouteAt = null;
    _resetTrackingCounters();
    state = NavigationState(
      activePreferences:
          _preferencesReader?.call() ?? state.activePreferences,
      lifecycleStatus: NavigationLifecycleStatus.ready,
    );
  }

  void _maybeRebaseAnchorForStep(
    SpatialGraph graph,
    NavigationResponseModel route,
    int stepIndex,
  ) {
    if (_sensorAnchor == null) return;
    final instructions = route.turnInstructions;
    if (instructions.isEmpty) return;
    final safeIdx = stepIndex.clamp(0, instructions.length - 1);
    final step = instructions[safeIdx];

    // During a vertical transition instruction itself, user is still initiating
    // the climb/lift ride on the origin floor until stepping past it.
    if (NavigationState.classifyTurnInstruction(step.instruction) ==
        TurnType.floorTransition) {
      return;
    }

    final stepFloorId = _resolveStepFloorId(graph, route, safeIdx);
    if (stepFloorId != null && _sensorAnchor!.floorId != stepFloorId) {
      final entryNode = _resolveFloorEntryNode(graph, route, stepFloorId);
      if (entryNode != null) {
        _rebaseAnchorToNode(entryNode);
      }
    }
  }

  void _rebaseAnchorToNode(NodeModel targetNode) {
    _sensorAnchor = SensorPositionAnchor(
      originX: targetNode.x,
      originY: targetNode.y,
      floorId: targetNode.floorId,
      baselinePdrX: _lastRawPdrX ?? 0.0,
      baselinePdrY: _lastRawPdrY ?? 0.0,
    );
  }

  String? _resolveStepFloorId(
    SpatialGraph graph,
    NavigationResponseModel route,
    int stepIndex,
  ) {
    final instructions = route.turnInstructions;
    if (instructions.isEmpty) return null;
    final safeIdx = stepIndex.clamp(0, instructions.length - 1);
    final nodeId = instructions[safeIdx].nodeId;
    if (nodeId != null) {
      final node = graph.getNode(nodeId);
      if (node != null) return node.floorId;
    }
    return null;
  }

  NodeModel? _resolveFloorEntryNode(
    SpatialGraph graph,
    NavigationResponseModel route,
    String targetFloorId,
  ) {
    final transition = route.floorTransitions
        .where((t) => t.toFloorId == targetFloorId)
        .firstOrNull;
    if (transition != null) {
      final node = graph.getNode(transition.nodeId);
      if (node != null) return node;
    }
    for (final id in route.pathNodeIds) {
      final node = graph.getNode(id);
      if (node != null && node.floorId == targetFloorId) {
        return node;
      }
    }
    return null;
  }
}

final navigationProvider =
    StateNotifierProvider<NavigationController, NavigationState>((ref) {
  final controller = NavigationController(
    preferencesReader: () => ref.read(navigationPreferencesProvider),
    activeGraphReader: () => ref.read(spatialStateProvider).buildingGraph,
  );
  ref.listen<SpatialState>(
    spatialStateProvider,
    controller.handleSpatialStateChange,
  );
  ref.listen<NavigationPreferencesModel>(
    navigationPreferencesProvider,
    controller.handlePreferencesChange,
  );
  return controller;
});
