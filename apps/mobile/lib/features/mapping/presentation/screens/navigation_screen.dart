import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/models/edge_model.dart';
import '../../../../core/models/floor_model.dart';
import '../../../../core/models/navigation_request_model.dart';
import '../../../../core/models/navigation_response_model.dart';
import '../../../../core/models/node_model.dart';
import '../../../../core/state/navigation_preferences_state.dart';
import '../../../../core/state/spatial_state.dart';
import '../../../../core/widgets/app_scaffold.dart';
import '../../../navigation/domain/spatial_graph.dart';
import '../../../navigation/services/turn_instruction_generator.dart';
import '../../../navigation/state/navigation_controller.dart';
import '../../services/sensor_models.dart';
import '../../services/sensor_provider.dart';
import '../../state/mapping_controller.dart';
import '../../state/walkthrough_controller.dart';
import '../../state/walkthrough_state.dart';
import '../widgets/indoor_canvas.dart';

/// Navigation & Route Screen
/// Owner: Nishant (Presentation layer), Pratik (Phase 2.2 building-wide graph wiring)
enum _MapSelectionTarget { start, destination }

class NavigationScreen extends ConsumerStatefulWidget {
  const NavigationScreen({super.key});

  @override
  ConsumerState<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends ConsumerState<NavigationScreen>
    with WidgetsBindingObserver {
  String? _startNodeId;
  String? _destNodeId;
  String? _viewedFloorId;
  String? _activeBuildingId;
  _MapSelectionTarget _selectionTarget = _MapSelectionTarget.destination;
  bool _explicitlyCancelled = false;

  ProviderSubscription<SensorState>? _sensorSub;
  ProviderSubscription<WalkthroughState>? _walkthroughSub;
  NavigationController? _navControllerRef;
  SensorNotifier? _sensorNotifierRef;
  bool _navigationStartedSensor = false;
  bool _isTrackingActiveHere = false;
  bool _pausedSensorForBackground = false;
  bool _walkthroughActive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final spatialState = ref.read(spatialStateProvider);
    final mappingState = ref.read(mappingProvider);
    final navState = ref.read(navigationProvider);
    _syncSelectionFromProviders(spatialState, mappingState, navState);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _teardownSensorResources(
      disableControllerTracking: _isTrackingActiveHere,
      deferProviderUpdates: true,
    );
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted || !_isTrackingActiveHere) return;
    final navNotifier = ref.read(navigationProvider.notifier);

    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        navNotifier.onAppPaused();
        final sensor = ref.read(sensorStateProvider);
        final walkthrough = ref.read(walkthroughProvider);
        final walkthroughOwnsSensor =
            walkthrough.isRecording || walkthrough.isPaused;
        if (_navigationStartedSensor &&
            !walkthroughOwnsSensor &&
            sensor.isRunning &&
            !sensor.isPaused) {
          ref.read(sensorStateProvider.notifier).pause();
          _pausedSensorForBackground = true;
        }
      case AppLifecycleState.resumed:
        if (_pausedSensorForBackground) {
          _pausedSensorForBackground = false;
          ref.read(sensorStateProvider.notifier).resume();
        }
        navNotifier.onAppResumed(
          latestSensorState: ref.read(sensorStateProvider),
        );
    }
  }

  void _toggleLiveTracking(bool enabled) {
    final navNotifier = ref.read(navigationProvider.notifier);
    _navControllerRef = navNotifier;
    _sensorNotifierRef = ref.read(sensorStateProvider.notifier);

    if (!enabled) {
      _teardownSensorResources(disableControllerTracking: true);
      return;
    }

    // Prevent duplicate subscriptions if already active on this screen
    if (_sensorSub != null && _isTrackingActiveHere) {
      return;
    }

    _sensorSub?.close();
    _sensorSub = null;
    _walkthroughSub?.close();
    _walkthroughSub = null;

    final walkthrough = ref.read(walkthroughProvider);
    _walkthroughActive = walkthrough.isRecording || walkthrough.isPaused;
    _walkthroughSub = ref.listenManual<WalkthroughState>(
      walkthroughProvider,
      (_, wt) => _walkthroughActive = wt.isRecording || wt.isPaused,
    );

    final preStartSensor = ref.read(sensorStateProvider);
    if (!preStartSensor.isRunning) {
      _navigationStartedSensor = true;
      _sensorNotifierRef!.start();
    } else {
      // Another screen/diagnostics/walkthrough session already owns active sensors.
      _navigationStartedSensor = false;
    }

    final initialSensor = ref.read(sensorStateProvider);
    _isTrackingActiveHere = true;
    navNotifier.setLiveTrackingEnabled(
      true,
      initialSensorState: initialSensor,
    );

    _sensorSub = ref.listenManual<SensorState>(
      sensorStateProvider,
      (_, next) {
        if (!mounted) return;
        ref.read(navigationProvider.notifier).ingestSensorState(next);
      },
    );
  }

  void _teardownSensorResources({
    required bool disableControllerTracking,
    bool deferProviderUpdates = false,
  }) {
    _sensorSub?.close();
    _sensorSub = null;
    _walkthroughSub?.close();
    _walkthroughSub = null;
    _pausedSensorForBackground = false;
    _isTrackingActiveHere = false;

    final navRef = _navControllerRef;
    final sensorRef = _sensorNotifierRef;
    final startedByNav = _navigationStartedSensor;
    final walkthroughBusy = _walkthroughActive;
    _navigationStartedSensor = false;

    void applyProviderTeardown() {
      if (disableControllerTracking && navRef != null && navRef.mounted) {
        navRef.setLiveTrackingEnabled(false);
      }
      if (startedByNav &&
          !walkthroughBusy &&
          sensorRef != null &&
          sensorRef.mounted) {
        sensorRef.stop();
      }
    }

    if (deferProviderUpdates) {
      Future<void>.microtask(applyProviderTeardown);
    } else {
      applyProviderTeardown();
    }
  }

  void _syncSelectionFromProviders(
    SpatialState spatialState,
    MappingState mappingState,
    NavigationState navState, {
    bool forceResetForBuilding = false,
  }) {
    final nodes = _resolveAllNodes(spatialState, mappingState);
    final nodeIds = nodes.map((n) => n.id).toSet();
    final floors = _resolveFloors(spatialState, mappingState);
    final buildingId =
        spatialState.selectedBuilding?.id ?? mappingState.building?.id;

    if (forceResetForBuilding || _activeBuildingId != buildingId) {
      _activeBuildingId = buildingId;
      _startNodeId = null;
      _destNodeId = null;
      _viewedFloorId = null;
      _explicitlyCancelled = false;
    }

    if (_startNodeId == null || !nodeIds.contains(_startNodeId)) {
      final candidateStart = [
        navState.selectedStartNodeId,
        spatialState.selectedCurrentLocation?.id,
        mappingState.visitorCurrentNodeId,
        nodes.firstOrNull?.id,
      ].whereType<String>().firstWhere(
            nodeIds.contains,
            orElse: () => '',
          );
      _startNodeId = candidateStart.isNotEmpty ? candidateStart : null;
    }

    if (_destNodeId == null || !nodeIds.contains(_destNodeId)) {
      final fallbackDest = nodes.length > 3
          ? nodes[3].id
          : (nodes.length > 1 ? nodes.last.id : nodes.firstOrNull?.id);
      final candidateDest = [
        navState.selectedDestinationNodeId,
        spatialState.selectedDestination?.id,
        fallbackDest,
      ].whereType<String>().firstWhere(
            nodeIds.contains,
            orElse: () => '',
          );
      _destNodeId = candidateDest.isNotEmpty ? candidateDest : null;
    }

    final floorIds = floors.map((f) => f.id).toSet();
    if (_viewedFloorId == null ||
        (floorIds.isNotEmpty && !floorIds.contains(_viewedFloorId))) {
      final startNode = nodes.where((n) => n.id == _startNodeId).firstOrNull;
      final candidateFloor = [
        spatialState.selectedFloor?.id,
        startNode?.floorId,
        mappingState.currentFloor?.id,
        floors.firstOrNull?.id,
      ].whereType<String>().firstWhere(
            (id) => floorIds.isEmpty || floorIds.contains(id),
            orElse: () => '',
          );
      _viewedFloorId = candidateFloor.isNotEmpty ? candidateFloor : null;
    }
  }

  List<NodeModel> _resolveAllNodes(
    SpatialState spatialState,
    MappingState mappingState,
  ) {
    if (spatialState.effectiveBuildingNodes.isNotEmpty) {
      return spatialState.effectiveBuildingNodes;
    }
    return mappingState.nodes;
  }

  void _selectStartNode(
    NodeModel node,
    NavigationController navNotifier, {
    bool switchFloor = false,
  }) {
    if (node.id == _destNodeId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Start and destination cannot be the same location.'),
        ),
      );
      return;
    }
    setState(() {
      _startNodeId = node.id;
      _explicitlyCancelled = false;
      if (switchFloor) {
        _viewedFloorId = node.floorId;
      }
      if (_destNodeId == null) {
        _selectionTarget = _MapSelectionTarget.destination;
      }
    });
    navNotifier.setStartNode(node.id);
    ref.read(spatialStateProvider.notifier).setCurrentLocationById(node.id);
  }

  void _selectDestNode(
    NodeModel node,
    NavigationController navNotifier, {
    bool switchFloor = false,
  }) {
    if (node.id == _startNodeId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Start and destination cannot be the same location.'),
        ),
      );
      return;
    }
    setState(() {
      _destNodeId = node.id;
      _explicitlyCancelled = false;
      if (switchFloor) {
        _viewedFloorId = node.floorId;
      }
    });
    navNotifier.setDestinationNode(node.id);
    ref.read(spatialStateProvider.notifier).setDestinationById(node.id);
  }

  void _handleCanvasNodeTap(
    NodeModel node,
    NavigationController navNotifier,
  ) {
    if (_selectionTarget == _MapSelectionTarget.start) {
      _selectStartNode(node, navNotifier);
    } else {
      _selectDestNode(node, navNotifier);
    }
  }

  List<EdgeModel> _resolveAllEdges(
    SpatialState spatialState,
    MappingState mappingState,
  ) {
    if (spatialState.effectiveBuildingNodes.isNotEmpty ||
        spatialState.effectiveBuildingEdges.isNotEmpty) {
      return spatialState.effectiveBuildingEdges;
    }
    return mappingState.edges;
  }

  List<FloorModel> _resolveFloors(
    SpatialState spatialState,
    MappingState mappingState,
  ) {
    final raw = spatialState.availableFloors.isNotEmpty
        ? spatialState.availableFloors
        : mappingState.floors;
    if (raw.length <= 1) return raw;
    final sorted = List<FloorModel>.from(raw)
      ..sort((a, b) => a.floorNumber.compareTo(b.floorNumber));
    return sorted;
  }

  SpatialGraph? _resolveAuthoritativeGraph(
    SpatialState spatialState,
    MappingState mappingState,
  ) {
    if (spatialState.hasBuildingGraph) {
      return spatialState.buildingGraph;
    }
    if (spatialState.effectiveBuildingNodes.isNotEmpty) {
      // SpatialState owns the active building nodes, so do not mix in stale mappingState graphs.
      return null;
    }
    if (mappingState.hasBuildingGraph) {
      return mappingState.buildingGraph;
    }
    return null;
  }

  String _floorDisplayName(List<FloorModel> floors, String floorId) {
    final match = floors.where((f) => f.id == floorId).firstOrNull;
    return match?.name ?? floorId;
  }

  String _floorShortLabel(FloorModel floor) {
    if (floor.floorNumber <= 0 ||
        (floor.floorNumber == 1 &&
            floor.name.toLowerCase().contains('ground'))) {
      return 'G';
    }
    return 'F${floor.floorNumber}';
  }

  String _formatDuration(double seconds) {
    if (seconds <= 0) return '0s';
    final rounded = seconds.round();
    if (rounded < 60) return '${rounded}s';
    final mins = rounded ~/ 60;
    final remSecs = rounded % 60;
    return remSecs == 0 ? '${mins}m' : '${mins}m ${remSecs}s';
  }

  String _formatViaType(String viaType) {
    switch (viaType.toLowerCase()) {
      case 'elevator':
      case 'lift':
        return 'Elevator';
      case 'ramp':
        return 'Ramp';
      case 'stairs':
      default:
        return 'Stairs';
    }
  }

  IconData _viaTypeIcon(String viaType) {
    switch (viaType.toLowerCase()) {
      case 'elevator':
      case 'lift':
        return Icons.elevator;
      case 'ramp':
        return Icons.accessible_forward;
      case 'stairs':
      default:
        return Icons.stairs;
    }
  }

  String _routeErrorTitle(RouteStatus status) {
    switch (status) {
      case RouteStatus.noRoute:
        return 'No Route Available';
      case RouteStatus.startNodeNotFound:
        return 'Start Location Not Found';
      case RouteStatus.destinationNodeNotFound:
        return 'Destination Not Found';
      case RouteStatus.invalidRequest:
        return 'Invalid Navigation Request';
      case RouteStatus.success:
        return 'Route Unavailable';
    }
  }

  void _selectViewedFloor(FloorModel floor) {
    setState(() => _viewedFloorId = floor.id);
    ref.read(spatialStateProvider.notifier).selectFloor(floor);
  }

  List<String> _activePreferenceTags(NavigationPreferencesModel prefs) {
    return [
      if (prefs.accessible) 'Accessible',
      if (prefs.avoidStairs) 'Avoid Stairs',
      if (prefs.avoidBlockedEdges) 'Avoid Blocked',
      if (prefs.emergencyMode) 'Emergency Exit',
    ];
  }

  List<Widget> _activeRoutePreferenceBadges(NavigationPreferencesModel prefs) {
    final badges = <Widget>[];
    if (prefs.accessible) {
      badges.add(
        const _PreferenceBadge(
          icon: Icons.accessible,
          label: 'Accessible Route',
          color: AppColors.primary,
        ),
      );
    }
    if (prefs.avoidStairs) {
      badges.add(
        const _PreferenceBadge(
          icon: Icons.elevator,
          label: 'No Stairs',
          color: AppColors.primary,
        ),
      );
    }
    if (prefs.emergencyMode) {
      badges.add(
        const _PreferenceBadge(
          icon: Icons.warning_amber_rounded,
          label: 'Emergency Exit Route',
          color: AppColors.error,
        ),
      );
    }
    if (prefs.avoidBlockedEdges) {
      badges.add(
        const _PreferenceBadge(
          icon: Icons.shield_outlined,
          label: 'Detours Blocked',
          color: AppColors.textSecondary,
        ),
      );
    } else {
      badges.add(
        const _PreferenceBadge(
          icon: Icons.report_off_outlined,
          label: 'Blocked Allowed',
          color: AppColors.error,
        ),
      );
    }
    return badges;
  }

  String _lifecycleLabel(NavigationLifecycleStatus status) {
    switch (status) {
      case NavigationLifecycleStatus.ready:
        return 'Ready to navigate';
      case NavigationLifecycleStatus.recalculating:
        return 'Route recalculation';
      case NavigationLifecycleStatus.active:
        return 'Navigation active';
      case NavigationLifecycleStatus.floorTransition:
        return 'Floor transition';
      case NavigationLifecycleStatus.destinationReached:
        return 'Destination reached';
      case NavigationLifecycleStatus.noRoute:
        return 'No route available';
      case NavigationLifecycleStatus.cancelled:
        return 'Navigation cancelled';
    }
  }

  Color _lifecycleColor(NavigationLifecycleStatus status) {
    switch (status) {
      case NavigationLifecycleStatus.ready:
        return AppColors.textSecondary;
      case NavigationLifecycleStatus.recalculating:
        return AppColors.warning;
      case NavigationLifecycleStatus.active:
        return AppColors.primary;
      case NavigationLifecycleStatus.floorTransition:
        return Colors.deepPurple;
      case NavigationLifecycleStatus.destinationReached:
        return AppColors.success;
      case NavigationLifecycleStatus.noRoute:
      case NavigationLifecycleStatus.cancelled:
        return AppColors.error;
    }
  }

  IconData _turnTypeIcon(TurnType type) {
    switch (type) {
      case TurnType.start:
        return Icons.play_arrow_rounded;
      case TurnType.straight:
        return Icons.straight_rounded;
      case TurnType.slightLeft:
        return Icons.turn_slight_left_rounded;
      case TurnType.slightRight:
        return Icons.turn_slight_right_rounded;
      case TurnType.left:
        return Icons.turn_left_rounded;
      case TurnType.right:
        return Icons.turn_right_rounded;
      case TurnType.sharpLeft:
        return Icons.turn_sharp_left_rounded;
      case TurnType.sharpRight:
        return Icons.turn_sharp_right_rounded;
      case TurnType.uTurn:
        return Icons.u_turn_left_rounded;
      case TurnType.floorTransition:
        return Icons.stairs_rounded;
      case TurnType.arrival:
        return Icons.flag_rounded;
    }
  }

  String _turnTypeLabel(TurnType type) {
    switch (type) {
      case TurnType.start:
        return 'Start';
      case TurnType.straight:
        return 'Straight';
      case TurnType.slightLeft:
        return 'Slight Left';
      case TurnType.slightRight:
        return 'Slight Right';
      case TurnType.left:
        return 'Turn Left';
      case TurnType.right:
        return 'Turn Right';
      case TurnType.sharpLeft:
        return 'Sharp Left';
      case TurnType.sharpRight:
        return 'Sharp Right';
      case TurnType.uTurn:
        return 'U-Turn';
      case TurnType.floorTransition:
        return 'Floor Transition';
      case TurnType.arrival:
        return 'Arrive';
    }
  }

  void _switchToFloorById(List<FloorModel> floors, String floorId) {
    final targetFloor = floors.where((f) => f.id == floorId).firstOrNull;
    if (targetFloor != null) {
      _selectViewedFloor(targetFloor);
    } else {
      setState(() => _viewedFloorId = floorId);
    }
  }

  Widget _buildFloorTransitionCard({
    required FloorTransitionModel transition,
    required bool isAtTransition,
    required List<FloorModel> floors,
    required String? effectiveViewedFloorId,
    required NavigationState navState,
    required NavigationController navNotifier,
  }) {
    final toFloorName = _floorDisplayName(floors, transition.toFloorId);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.deepPurple.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.deepPurple.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(
            _viaTypeIcon(transition.viaType),
            size: 18,
            color: Colors.deepPurple,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '${isAtTransition ? 'Floor transition now' : 'Upcoming transition'}: '
              '${_floorDisplayName(floors, transition.fromFloorId)} → $toFloorName (${_formatViaType(transition.viaType)})',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Colors.deepPurple,
              ),
            ),
          ),
          if (isAtTransition && navState.isLiveTrackingEnabled)
            TextButton(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 28),
              ),
              onPressed: () {
                navNotifier.confirmFloorTransition(transition.toFloorId);
                _switchToFloorById(floors, transition.toFloorId);
              },
              child: const Text(
                'Confirm Floor',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
            )
          else if (effectiveViewedFloorId != transition.toFloorId)
            TextButton(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 28),
              ),
              onPressed: () => _switchToFloorById(floors, transition.toFloorId),
              child: Text(
                'Switch to $toFloorName',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<SpatialState>(spatialStateProvider, (previous, next) {
      final prevBuilding = previous?.selectedBuilding?.id;
      final nextBuilding = next.selectedBuilding?.id;
      final buildingChanged = prevBuilding != nextBuilding;
      final floorChanged =
          previous?.selectedFloor?.id != next.selectedFloor?.id &&
          next.selectedFloor != null;

      if (buildingChanged || floorChanged) {
        setState(() {
          if (buildingChanged) {
            _syncSelectionFromProviders(
              next,
              ref.read(mappingProvider),
              ref.read(navigationProvider),
              forceResetForBuilding: true,
            );
          } else if (floorChanged) {
            _viewedFloorId = next.selectedFloor!.id;
          }
        });
      }
    });

    ref.listen<NavigationState>(navigationProvider, (previous, next) {
      _isTrackingActiveHere = next.isLiveTrackingEnabled;
      if (!next.isLiveTrackingEnabled &&
          (_sensorSub != null || _navigationStartedSensor)) {
        _teardownSensorResources(disableControllerTracking: false);
      }
      final prevMatchFloor = previous?.latestPositionMatch?.floorId;
      final nextMatch = next.latestPositionMatch;
      if (nextMatch != null &&
          nextMatch.isReliable &&
          nextMatch.floorId != null &&
          nextMatch.floorId != prevMatchFloor &&
          nextMatch.floorId != _viewedFloorId) {
        setState(() => _viewedFloorId = nextMatch.floorId);
      }
    });

    final spatialState = ref.watch(spatialStateProvider);
    final mappingState = ref.watch(mappingProvider);
    final navState = ref.watch(navigationProvider);
    final navNotifier = ref.read(navigationProvider.notifier);
    final navPrefs = ref.watch(navigationPreferencesProvider);
    final navPrefsNotifier = ref.read(navigationPreferencesProvider.notifier);

    final allNodes = _resolveAllNodes(spatialState, mappingState);
    final allEdges = _resolveAllEdges(spatialState, mappingState);
    final floors = _resolveFloors(spatialState, mappingState);
    final buildingId =
        spatialState.selectedBuilding?.id ??
        mappingState.building?.id ??
        'vit-ce';
    final authoritativeGraph = _resolveAuthoritativeGraph(
      spatialState,
      mappingState,
    );

    final nodeById = <String, NodeModel>{for (final n in allNodes) n.id: n};
    final effectiveStartId =
        (_startNodeId != null && nodeById.containsKey(_startNodeId))
            ? _startNodeId
            : (navState.selectedStartNodeId != null &&
                    nodeById.containsKey(navState.selectedStartNodeId)
                ? navState.selectedStartNodeId
                : (spatialState.selectedCurrentLocation != null &&
                        nodeById.containsKey(spatialState.selectedCurrentLocation!.id)
                    ? spatialState.selectedCurrentLocation!.id
                    : allNodes.firstOrNull?.id));

    final effectiveDestId =
        (_destNodeId != null && nodeById.containsKey(_destNodeId))
            ? _destNodeId
            : (navState.selectedDestinationNodeId != null &&
                    nodeById.containsKey(navState.selectedDestinationNodeId)
                ? navState.selectedDestinationNodeId
                : (spatialState.selectedDestination != null &&
                        nodeById.containsKey(spatialState.selectedDestination!.id)
                    ? spatialState.selectedDestination!.id
                    : (allNodes.length > 1
                        ? allNodes.last.id
                        : allNodes.firstOrNull?.id)));

    final floorIds = floors.map((f) => f.id).toSet();
    final effectiveViewedFloorId =
        (_viewedFloorId != null &&
                (floorIds.isEmpty || floorIds.contains(_viewedFloorId)))
            ? _viewedFloorId
            : (spatialState.selectedFloor != null &&
                    floorIds.contains(spatialState.selectedFloor!.id)
                ? spatialState.selectedFloor!.id
                : floors.firstOrNull?.id);

    // Filter canvas to a single floor so different floors never overlap in 2D.
    final canvasNodes = effectiveViewedFloorId != null
        ? allNodes.where((n) => n.floorId == effectiveViewedFloorId).toList()
        : allNodes;
    final canvasNodeIds = canvasNodes.map((n) => n.id).toSet();
    final canvasEdges = allEdges
        .where(
          (e) =>
              canvasNodeIds.contains(e.startNodeId) &&
              canvasNodeIds.contains(e.endNodeId),
        )
        .toList();

    final route = navState.currentRoute;
    final activeRoute = (route != null && route.success) ? route : null;
    final routeFloorIds = <String>{
      if (activeRoute != null)
        for (final id in activeRoute.pathNodeIds)
          if (nodeById[id] != null) nodeById[id]!.floorId,
    };

    final startNode =
        effectiveStartId != null ? nodeById[effectiveStartId] : null;
    final destNode =
        effectiveDestId != null ? nodeById[effectiveDestId] : null;
    final activeRoutePrefs = navState.activePreferences;
    final routeEndNodeId =
        (activeRoute != null &&
                activeRoutePrefs.emergencyMode &&
                activeRoute.pathNodeIds.isNotEmpty)
            ? activeRoute.pathNodeIds.last
            : effectiveDestId;
    final routeEndNode =
        routeEndNodeId != null ? nodeById[routeEndNodeId] : destNode;
    final isMultiFloor = floors.length > 1;

    return AppScaffold(
      title: 'Indoor Route Guidance',
      body: Column(
        children: [
          // Route Input Card
          Card(
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: Padding(
              padding: const EdgeInsets.all(10.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.my_location,
                        color: Colors.green,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButton<String>(
                          isExpanded: true,
                          value: effectiveStartId,
                          hint: const Text('Start Location'),
                          items: allNodes.map((n) {
                            final floorLabel = isMultiFloor
                                ? ' (${_floorDisplayName(floors, n.floorId)})'
                                : '';
                            return DropdownMenuItem(
                              value: n.id,
                              child: Text(
                                '${n.name}$floorLabel',
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val == null) return;
                            final picked = allNodes
                                .where((n) => n.id == val)
                                .firstOrNull;
                            if (picked != null) {
                              _selectStartNode(
                                picked,
                                navNotifier,
                                switchFloor: true,
                              );
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 8),
                  Row(
                    children: [
                      const Icon(
                        Icons.location_on,
                        color: Colors.red,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButton<String>(
                          isExpanded: true,
                          value: effectiveDestId,
                          hint: const Text('Destination Location'),
                          items: allNodes.map((n) {
                            final floorLabel = isMultiFloor
                                ? ' (${_floorDisplayName(floors, n.floorId)})'
                                : '';
                            return DropdownMenuItem(
                              value: n.id,
                              child: Text(
                                '${n.name}$floorLabel',
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val == null) return;
                            final picked = allNodes
                                .where((n) => n.id == val)
                                .firstOrNull;
                            if (picked != null) {
                              _selectDestNode(
                                picked,
                                navNotifier,
                                switchFloor: false,
                              );
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          avatar: Icon(
                            Icons.accessible,
                            size: 15,
                            color: navPrefs.accessible
                                ? AppColors.primary
                                : AppColors.textSecondary,
                          ),
                          label: const Text(
                            'Accessible',
                            style: TextStyle(fontSize: 11),
                          ),
                          selected: navPrefs.accessible,
                          onSelected: (val) =>
                              navPrefsNotifier.setAccessible(val),
                        ),
                        const SizedBox(width: 6),
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          avatar: Icon(
                            Icons.elevator,
                            size: 15,
                            color: navPrefs.avoidStairs
                                ? AppColors.primary
                                : AppColors.textSecondary,
                          ),
                          label: const Text(
                            'Avoid Stairs',
                            style: TextStyle(fontSize: 11),
                          ),
                          selected: navPrefs.avoidStairs,
                          onSelected: (val) =>
                              navPrefsNotifier.setAvoidStairs(val),
                        ),
                        const SizedBox(width: 6),
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          avatar: Icon(
                            Icons.block,
                            size: 15,
                            color: navPrefs.avoidBlockedEdges
                                ? AppColors.primary
                                : AppColors.textSecondary,
                          ),
                          label: const Text(
                            'Avoid Blocked',
                            style: TextStyle(fontSize: 11),
                          ),
                          selected: navPrefs.avoidBlockedEdges,
                          onSelected: (val) =>
                              navPrefsNotifier.setAvoidBlockedEdges(val),
                        ),
                        const SizedBox(width: 6),
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          avatar: Icon(
                            Icons.emergency,
                            size: 15,
                            color: navPrefs.emergencyMode
                                ? AppColors.error
                                : AppColors.textSecondary,
                          ),
                          label: const Text(
                            'Emergency',
                            style: TextStyle(fontSize: 11),
                          ),
                          selected: navPrefs.emergencyMode,
                          selectedColor:
                              AppColors.error.withValues(alpha: 0.15),
                          onSelected: (val) =>
                              navPrefsNotifier.setEmergencyMode(val),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: navState.isLoading
                          ? null
                          : () {
                              setState(() => _explicitlyCancelled = false);
                              navNotifier.calculateRouteFromBuilding(
                                buildingGraph: authoritativeGraph,
                                buildingId: buildingId,
                                fallbackNodes: allNodes,
                                fallbackEdges: allEdges,
                                startNodeId: effectiveStartId,
                                destinationNodeId: effectiveDestId,
                                preferences: navPrefs,
                              );
                            },
                      icon: const Icon(Icons.directions),
                      label: Text(
                        navState.isLoading ? 'Computing...' : 'Find Route',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Single-Floor Switcher Bar (prevents overlapping floors on 2D canvas)
          if (floors.isNotEmpty)
            SizedBox(
              height: 40,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    for (var i = 0; i < floors.length; i++)
                      Padding(
                        padding: EdgeInsets.only(
                          right: i < floors.length - 1 ? 6 : 0,
                        ),
                        child: Builder(
                          builder: (context) {
                            final floor = floors[i];
                            final isViewed = floor.id == effectiveViewedFloorId;
                            final hasRoute = routeFloorIds.contains(floor.id);
                            return ChoiceChip(
                              selected: isViewed,
                              label: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${_floorShortLabel(floor)} • ${floor.name}',
                                  ),
                                  if (hasRoute) ...[
                                    const SizedBox(width: 4),
                                    Icon(
                                      Icons.route,
                                      size: 14,
                                      color: isViewed
                                          ? Colors.white
                                          : AppColors.primary,
                                    ),
                                  ],
                                ],
                              ),
                              selectedColor: AppColors.primary,
                              labelStyle: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: isViewed
                                    ? Colors.white
                                    : AppColors.textPrimary,
                              ),
                              onSelected: (_) => _selectViewedFloor(floor),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),

          // Floor-filtered 2D Map Preview with active route segment highlight & tap-to-select
          Expanded(
            flex: 3,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Tap map:',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 6),
                          ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            label: const Text('Set Start', style: TextStyle(fontSize: 11)),
                            selected: _selectionTarget == _MapSelectionTarget.start,
                            onSelected: (_) => setState(
                              () => _selectionTarget = _MapSelectionTarget.start,
                            ),
                          ),
                          const SizedBox(width: 6),
                          ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            label: const Text('Set Destination', style: TextStyle(fontSize: 11)),
                            selected: _selectionTarget == _MapSelectionTarget.destination,
                            onSelected: (_) => setState(
                              () => _selectionTarget = _MapSelectionTarget.destination,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final progressNodeId = activeRoute != null
                          ? navState.activeProgressNodeId
                          : effectiveStartId;
                      final progressNode =
                          progressNodeId != null ? nodeById[progressNodeId] : startNode;
                      return IndoorCanvas(
                        nodes: canvasNodes,
                        edges: canvasEdges,
                        selectedNodeId:
                            routeEndNode?.floorId == effectiveViewedFloorId
                                ? routeEndNodeId
                                : null,
                        visitorNodeId:
                            progressNode?.floorId == effectiveViewedFloorId
                                ? progressNodeId
                                : null,
                        visitorHeading: navState.isLiveTrackingEnabled
                            ? navState.latestPosition?.headingDegrees
                            : null,
                        highlightedPathNodeIds: activeRoute?.pathNodeIds ?? const [],
                        onNodeTapped: (node) =>
                            _handleCanvasNodeTap(node, navNotifier),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),

          // Lifecycle / Error / No-Route / Complete Turn-by-Turn & Alternatives Sheet
          if (navState.lifecycleStatus == NavigationLifecycleStatus.recalculating)
            const _LifecycleStatusCard(
              title: 'Route recalculation',
              subtitle: 'Updating indoor path with current preferences...',
              icon: Icons.sync,
              color: AppColors.warning,
            )
          else if (navState.errorMessage != null)
            _RouteErrorCard(
              title: 'Navigation Error',
              message: navState.errorMessage!,
            )
          else if (route != null && !route.success)
            _RouteErrorCard(
              title: _routeErrorTitle(route.routeStatus),
              message: route.message ??
                  'Unable to find a route between the selected locations.',
              constraintLabels: _activePreferenceTags(activeRoutePrefs),
            )
          else if (activeRoute != null)
            Expanded(
              flex: 3,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Lifecycle Status + Quick Navigation Controls
                          SizedBox(
                            width: double.infinity,
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 6,
                              runSpacing: 2,
                              children: [
                                _PreferenceBadge(
                                  icon: navState.lifecycleStatus ==
                                          NavigationLifecycleStatus
                                              .destinationReached
                                      ? Icons.check_circle_outline
                                      : (navState.lifecycleStatus ==
                                              NavigationLifecycleStatus
                                                  .floorTransition
                                          ? Icons.swap_vert
                                          : Icons.navigation_outlined),
                                  label:
                                      _lifecycleLabel(navState.lifecycleStatus),
                                  color:
                                      _lifecycleColor(navState.lifecycleStatus),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    ActionChip(
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      backgroundColor:
                                          navState.isLiveTrackingEnabled
                                              ? AppColors.primary
                                                  .withValues(alpha: 0.14)
                                              : null,
                                      avatar: Icon(
                                        Icons.my_location,
                                        size: 13,
                                        color: navState.isLiveTrackingEnabled
                                            ? AppColors.primary
                                            : AppColors.textSecondary,
                                      ),
                                      label: Text(
                                        navState.isLiveTrackingEnabled
                                            ? 'Live On'
                                            : 'Auto Track',
                                        style: const TextStyle(fontSize: 10),
                                      ),
                                      onPressed: () => _toggleLiveTracking(
                                        !navState.isLiveTrackingEnabled,
                                      ),
                                    ),
                                    if (navState.rerouteCount > 0) ...[
                                      const SizedBox(width: 4),
                                      _PreferenceBadge(
                                        icon: Icons.alt_route,
                                        label:
                                            'Reroutes: ${navState.rerouteCount}',
                                        color: AppColors.warning,
                                      ),
                                    ],
                                    if (navState.lifecycleStatus !=
                                        NavigationLifecycleStatus
                                            .destinationReached)
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                          ),
                                          minimumSize: const Size(0, 26),
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        onPressed:
                                            navNotifier.markDestinationReached,
                                        child: const Text(
                                          'Arrive',
                                          style: TextStyle(fontSize: 11),
                                        ),
                                      ),
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        foregroundColor: AppColors.error,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        minimumSize: const Size(0, 26),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () {
                                        setState(() => _explicitlyCancelled = true);
                                        navNotifier.cancelNavigation();
                                      },
                                      child: const Text(
                                        'Cancel',
                                        style: TextStyle(fontSize: 11),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),

                          // Primary Total & Remaining Metrics
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Distance: ${TurnInstructionGenerator.formatDistance(activeRoute.totalDistance)} • '
                                  'Est: ${_formatDuration(activeRoute.estimatedTimeSeconds)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            'Remaining: ${TurnInstructionGenerator.formatDistance(navState.remainingDistance)} • '
                            '${_formatDuration(navState.remainingTimeSeconds)}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),

                          // Immediate prompt when user actively reaches a vertical floor transition
                          if (navState.activeOrUpcomingFloorTransition != null &&
                              navState.lifecycleStatus ==
                                  NavigationLifecycleStatus.floorTransition) ...[
                            const SizedBox(height: 6),
                            _buildFloorTransitionCard(
                              transition:
                                  navState.activeOrUpcomingFloorTransition!,
                              isAtTransition: true,
                              floors: floors,
                              effectiveViewedFloorId: effectiveViewedFloorId,
                              navState: navState,
                              navNotifier: navNotifier,
                            ),
                          ],

                          // Floor Route & Connector Transition Summary
                          if (startNode != null && routeEndNode != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              startNode.floorId == routeEndNode.floorId
                                  ? 'Floor: ${_floorDisplayName(floors, startNode.floorId)} (Same floor)'
                                  : 'From: ${_floorDisplayName(floors, startNode.floorId)} → '
                                      'To: ${_floorDisplayName(floors, routeEndNode.floorId)}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w500,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],

                          if (activeRoute.floorTransitions.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final t in activeRoute.floorTransitions)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: ActionChip(
                                        visualDensity: VisualDensity.compact,
                                        materialTapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        avatar: Icon(
                                          _viaTypeIcon(t.viaType),
                                          size: 16,
                                          color: AppColors.primary,
                                        ),
                                        label: Text(
                                          '${_floorDisplayName(floors, t.fromFloorId)} → '
                                          '${_floorDisplayName(floors, t.toFloorId)} '
                                          'via ${_formatViaType(t.viaType)}',
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                        onPressed: () => _switchToFloorById(
                                          floors,
                                          t.toFloorId,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],

                          // Active Turn-by-Turn Guidance Card
                          if (navState.currentInstruction != null) ...[
                            const SizedBox(height: 6),
                            Builder(
                              builder: (context) {
                                final curr = navState.currentInstruction!;
                                final next = navState.nextInstruction;
                                final turnType =
                                    NavigationState.classifyTurnInstruction(
                                  curr.instruction,
                                );
                                final distToNext =
                                    navState.distanceToNextInstruction;
                                return Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: AppColors.primary
                                        .withValues(alpha: 0.06),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: AppColors.primary
                                          .withValues(alpha: 0.25),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      SizedBox(
                                        width: double.infinity,
                                        child: Wrap(
                                          alignment: WrapAlignment.spaceBetween,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          spacing: 6,
                                          runSpacing: 2,
                                          children: [
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  _turnTypeIcon(turnType),
                                                  size: 18,
                                                  color: AppColors.primary,
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  '${_turnTypeLabel(turnType)} • Step ${curr.step} of ${activeRoute.turnInstructions.length}',
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppColors.primary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            if (distToNext > 0)
                                              Text(
                                                'Next turn: ${TurnInstructionGenerator.formatDistance(distToNext)}',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color:
                                                      AppColors.textSecondary,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        curr.instruction,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      if (next != null) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          'Next: ${next.instruction}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: AppColors.textSecondary,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                      if (navState.trackingNotice != null) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          navState.trackingNotice!,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: navState.consecutiveOffRouteCount >
                                                    0
                                                ? AppColors.error
                                                : AppColors.primary,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                      const SizedBox(height: 4),
                                      Row(
                                        children: [
                                          OutlinedButton(
                                            style: OutlinedButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 10,
                                              ),
                                              minimumSize: const Size(0, 28),
                                            ),
                                            onPressed: navState.canStepBack
                                                ? () {
                                                    navNotifier.previousStep();
                                                    final updatedNodeId = ref
                                                        .read(navigationProvider)
                                                        .activeProgressNodeId;
                                                    final updatedNode =
                                                        updatedNodeId != null
                                                            ? nodeById[
                                                                updatedNodeId]
                                                            : null;
                                                    if (updatedNode != null &&
                                                        updatedNode.floorId !=
                                                            effectiveViewedFloorId) {
                                                      _switchToFloorById(
                                                        floors,
                                                        updatedNode.floorId,
                                                      );
                                                    }
                                                  }
                                                : null,
                                            child: const Text(
                                              'Prev Step',
                                              style: TextStyle(fontSize: 11),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          ElevatedButton(
                                            style: ElevatedButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 10,
                                              ),
                                              minimumSize: const Size(0, 28),
                                            ),
                                            onPressed: navState.canAdvanceStep
                                                ? navNotifier.advanceStep
                                                : null,
                                            child: Text(
                                              navState.lifecycleStatus ==
                                                      NavigationLifecycleStatus
                                                          .destinationReached
                                                  ? 'Arrived'
                                                  : 'Next Step',
                                              style: const TextStyle(
                                                fontSize: 11,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ],

                          // Upcoming Floor Transition Action Card (when walking toward transition)
                          if (navState.activeOrUpcomingFloorTransition !=
                                  null &&
                              navState.lifecycleStatus !=
                                  NavigationLifecycleStatus.floorTransition) ...[
                            const SizedBox(height: 6),
                            _buildFloorTransitionCard(
                              transition:
                                  navState.activeOrUpcomingFloorTransition!,
                              isAtTransition: false,
                              floors: floors,
                              effectiveViewedFloorId: effectiveViewedFloorId,
                              navState: navState,
                              navNotifier: navNotifier,
                            ),
                          ],

                          // Alternative Routes Selector & Comparison
                          if (navState.routeComparisons.length > 1) ...[
                            const SizedBox(height: 6),
                            const Text(
                              'Alternative Routes',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final comp in navState.routeComparisons)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: ChoiceChip(
                                        visualDensity: VisualDensity.compact,
                                        materialTapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        selected:
                                            comp.routeIndex ==
                                            navState.selectedAlternativeIndex,
                                        label: Text(
                                          comp.routeIndex == 0
                                              ? 'Primary • ${TurnInstructionGenerator.formatDistance(comp.totalDistance)} (${_formatDuration(comp.estimatedTimeSeconds)})'
                                              : 'Alt ${comp.routeIndex} • ${TurnInstructionGenerator.formatDistance(comp.totalDistance)} (+${TurnInstructionGenerator.formatDistance(comp.distanceDeltaFromPrimary)}, +${_formatDuration(comp.timeDeltaFromPrimary)})',
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                        onSelected: (_) => navNotifier
                                            .selectAlternativeRoute(
                                          comp.routeIndex,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],

                          // Active Route Preferences Indicator
                          if (_activeRoutePreferenceBadges(activeRoutePrefs)
                              .isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: _activeRoutePreferenceBadges(
                                activeRoutePrefs,
                              ),
                            ),
                          ],

                          const SizedBox(height: 4),
                        ],
                      ),
                    ),
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final step = activeRoute.turnInstructions[index];
                          final isCurrentStep =
                              index == navState.currentStepIndex;
                          return ListTile(
                            dense: true,
                            selected: isCurrentStep,
                            selectedTileColor:
                                AppColors.primary.withValues(alpha: 0.08),
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              radius: 12,
                              backgroundColor: isCurrentStep
                                  ? AppColors.primary
                                  : AppColors.textSecondary,
                              child: Text(
                                '${step.step}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                            title: Text(
                              step.instruction,
                              style: TextStyle(
                                fontWeight: isCurrentStep
                                    ? FontWeight.w700
                                    : FontWeight.normal,
                              ),
                            ),
                            subtitle: Text(
                              '${TurnInstructionGenerator.formatDistance(step.distance)} • '
                              'Bearing: ${step.bearing.toStringAsFixed(0)}°',
                            ),
                            onTap: () {
                              navNotifier.jumpToStep(index);
                              final stepNode = step.nodeId != null
                                  ? nodeById[step.nodeId!]
                                  : null;
                              if (stepNode != null &&
                                  stepNode.floorId != effectiveViewedFloorId) {
                                _switchToFloorById(floors, stepNode.floorId);
                              }
                            },
                          );
                        },
                        childCount: activeRoute.turnInstructions.length,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (_explicitlyCancelled &&
              navState.lifecycleStatus == NavigationLifecycleStatus.cancelled)
            const _LifecycleStatusCard(
              title: 'Navigation cancelled',
              subtitle: 'Select start and destination or tap Find Route to restart.',
              icon: Icons.cancel_outlined,
              color: AppColors.error,
            )
          else
            _LifecycleStatusCard(
              title: effectiveStartId == null && effectiveDestId == null
                  ? 'Select start and destination'
                  : effectiveStartId == null
                      ? 'Select a start location'
                      : effectiveDestId == null
                          ? 'Select a destination'
                          : 'Ready to navigate',
              subtitle: effectiveStartId == null && effectiveDestId == null
                  ? 'Select a start and destination to find a route.'
                  : effectiveStartId == null
                      ? 'Choose a start node from the dropdown or tap Set Start on the map.'
                      : effectiveDestId == null
                          ? 'Choose a destination from the dropdown or tap Set Destination on the map.'
                          : 'Ready to navigate — tap Find Route.',
              icon: Icons.directions_outlined,
              color: AppColors.primary,
            ),
        ],
      ),
    );
  }
}

class _PreferenceBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _PreferenceBadge({
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _LifecycleStatusCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;

  const _LifecycleStatusCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        border: Border(top: BorderSide(color: color.withValues(alpha: 0.35))),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RouteErrorCard extends StatelessWidget {
  final String title;
  final String message;
  final List<String> constraintLabels;

  const _RouteErrorCard({
    required this.title,
    required this.message,
    this.constraintLabels = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.08),
        border: const Border(top: BorderSide(color: AppColors.error)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline, color: AppColors.error, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: AppColors.error,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  message,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textPrimary,
                  ),
                ),
                if (constraintLabels.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Active constraints: ${constraintLabels.join(' • ')}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
