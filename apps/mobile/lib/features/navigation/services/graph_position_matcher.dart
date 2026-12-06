import 'dart:math' as math;

import '../../../core/models/edge_model.dart';
import '../../../core/models/navigation_request_model.dart';
import '../../../core/models/navigation_response_model.dart';
import '../../../core/models/node_model.dart';
import '../domain/spatial_graph.dart';
import '../services/turn_instruction_generator.dart';
import '../state/navigation_controller.dart';
import '../models/position_estimate.dart';

/// Result of matching a [PositionEstimate] onto a [SpatialGraph] and optional
/// active [NavigationResponseModel].
class PositionMatchResult {
  final String? floorId;
  final NodeModel? nearestNode;
  final NodeModel? nearestRerouteNode;
  final double distanceToNearestNode;
  final EdgeModel? nearestEdge;
  final double distanceToActiveRoute;
  final int? matchedRouteSegmentIndex;
  final int? suggestedStepIndex;
  final double? distanceToNextInstruction;
  final double? remainingRouteDistance;
  final bool isNearDestination;
  final bool isOnRoute;
  final bool isReliable;
  final String? rejectionReason;

  const PositionMatchResult({
    this.floorId,
    this.nearestNode,
    this.nearestRerouteNode,
    this.distanceToNearestNode = double.infinity,
    this.nearestEdge,
    this.distanceToActiveRoute = double.infinity,
    this.matchedRouteSegmentIndex,
    this.suggestedStepIndex,
    this.distanceToNextInstruction,
    this.remainingRouteDistance,
    this.isNearDestination = false,
    this.isOnRoute = false,
    this.isReliable = true,
    this.rejectionReason,
  });
}

class _InstructionEdgeSpan {
  final int stepIndex;
  final int startPathIndex;
  final int endPathIndex;

  const _InstructionEdgeSpan({
    required this.stepIndex,
    required this.startPathIndex,
    required this.endPathIndex,
  });
}

/// Maps noisy live [PositionEstimate] coordinates onto the building-wide
/// [SpatialGraph] and computes active route progress, nearest graph node/edge,
/// and deviation distance.
class GraphPositionMatcher {
  final double maxAcceptedUncertaintyMeters;
  final double onRouteToleranceMeters;
  final double arrivalRadiusMeters;
  final double waypointPassRadiusMeters;

  const GraphPositionMatcher({
    this.maxAcceptedUncertaintyMeters = 6.0,
    this.onRouteToleranceMeters = 4.0,
    this.arrivalRadiusMeters = 2.0,
    this.waypointPassRadiusMeters = 1.75,
  });

  PositionMatchResult match({
    required SpatialGraph graph,
    required PositionEstimate estimate,
    NavigationResponseModel? activeRoute,
    int currentStepIndex = 0,
    String? fallbackFloorId,
    NavigationPreferencesModel preferences = const NavigationPreferencesModel(),
  }) {
    // 1. Validate numerical integrity & uncertainty noise gate
    if (estimate.x.isNaN ||
        estimate.x.isInfinite ||
        estimate.y.isNaN ||
        estimate.y.isInfinite) {
      return const PositionMatchResult(
        isReliable: false,
        rejectionReason: 'Invalid non-finite coordinates.',
      );
    }

    if (estimate.sourceStatus == PositionSourceStatus.unavailable) {
      return const PositionMatchResult(
        isReliable: false,
        rejectionReason: 'Position source unavailable.',
      );
    }

    if (estimate.uncertaintyMeters > maxAcceptedUncertaintyMeters) {
      return PositionMatchResult(
        floorId: estimate.floorId ?? fallbackFloorId,
        isReliable: false,
        rejectionReason:
            'High position uncertainty (${estimate.uncertaintyMeters.toStringAsFixed(1)} m > ${maxAcceptedUncertaintyMeters.toStringAsFixed(1)} m threshold).',
      );
    }

    if (graph.isEmpty) {
      return PositionMatchResult(
        floorId: estimate.floorId ?? fallbackFloorId,
        isReliable: false,
        rejectionReason: 'Building spatial graph is empty.',
      );
    }

    // 2. Resolve active floor ID against known graph nodes
    final graphFloorIds = graph.allNodes.map((n) => n.floorId).toSet();
    final String? resolvedFloorId;
    if (estimate.floorId != null && graphFloorIds.contains(estimate.floorId)) {
      resolvedFloorId = estimate.floorId;
    } else if (fallbackFloorId != null &&
        graphFloorIds.contains(fallbackFloorId)) {
      resolvedFloorId = fallbackFloorId;
    } else {
      resolvedFloorId = graph.allNodes.first.floorId;
    }

    final floorNodes =
        graph.allNodes.where((n) => n.floorId == resolvedFloorId).toList();
    final candidateNodes =
        floorNodes.isNotEmpty ? floorNodes : graph.allNodes;

    // 3. Nearest graph node (overall and constraint-compatible for rerouting)
    NodeModel? nearestNode;
    var bestNodeDist = double.infinity;
    NodeModel? nearestRerouteNode;
    var bestRerouteDist = double.infinity;

    for (final node in candidateNodes) {
      final d = _dist(estimate.x, estimate.y, node.x, node.y);
      if (d < bestNodeDist) {
        bestNodeDist = d;
        nearestNode = node;
      }

      final accessibleOk = !preferences.accessible || node.accessible;
      final stairsOk =
          !preferences.avoidStairs ||
          !_isStairCategory(node.category);
      if (accessibleOk && stairsOk && d < bestRerouteDist) {
        bestRerouteDist = d;
        nearestRerouteNode = node;
      }
    }
    nearestRerouteNode ??= nearestNode;

    // Nearest edge in resolved floor (fallback when no active route or off-route)
    EdgeModel? nearestGraphEdge;
    var bestGraphEdgeDist = double.infinity;
    for (final edge in graph.allEdges) {
      final u = graph.getNode(edge.startNodeId);
      final v = graph.getNode(edge.endNodeId);
      if (u == null || v == null) continue;
      if (u.floorId != resolvedFloorId || v.floorId != resolvedFloorId) {
        continue;
      }
      final proj = _projectOntoSegment(
        estimate.x,
        estimate.y,
        u.x,
        u.y,
        v.x,
        v.y,
      );
      if (proj.distance < bestGraphEdgeDist) {
        bestGraphEdgeDist = proj.distance;
        nearestGraphEdge = edge;
      }
    }

    // 4. Match onto active route if present
    if (activeRoute == null ||
        !activeRoute.success ||
        activeRoute.pathNodeIds.isEmpty) {
      return PositionMatchResult(
        floorId: resolvedFloorId,
        nearestNode: nearestNode,
        nearestRerouteNode: nearestRerouteNode,
        distanceToNearestNode: bestNodeDist,
        nearestEdge: nearestGraphEdge,
        isOnRoute: false,
        isReliable: true,
      );
    }

    // If explicit floor is NOT even visited by the active route, user is off-route.
    final routeFloors = <String>{
      for (final id in activeRoute.pathNodeIds)
        if (graph.getNode(id) != null) graph.getNode(id)!.floorId,
    };
    if (estimate.floorId != null && !routeFloors.contains(resolvedFloorId)) {
      return PositionMatchResult(
        floorId: resolvedFloorId,
        nearestNode: nearestNode,
        nearestRerouteNode: nearestRerouteNode,
        distanceToNearestNode: bestNodeDist,
        nearestEdge: nearestGraphEdge,
        distanceToActiveRoute: double.infinity,
        isOnRoute: false,
        isReliable: true,
      );
    }

    // Check arrival proximity at destination on destination floor
    final destNode = graph.getNode(activeRoute.pathNodeIds.last);
    final nearDestination =
        destNode != null &&
        destNode.floorId == resolvedFloorId &&
        _dist(estimate.x, estimate.y, destNode.x, destNode.y) <=
            arrivalRadiusMeters;

    if (activeRoute.edgeIds.isEmpty) {
      return PositionMatchResult(
        floorId: resolvedFloorId,
        nearestNode: nearestNode,
        nearestRerouteNode: nearestRerouteNode,
        distanceToNearestNode: bestNodeDist,
        nearestEdge: nearestGraphEdge,
        distanceToActiveRoute: bestNodeDist,
        matchedRouteSegmentIndex: null,
        suggestedStepIndex: activeRoute.turnInstructions.isNotEmpty ? 0 : null,
        distanceToNextInstruction: 0.0,
        remainingRouteDistance: 0.0,
        isNearDestination: nearDestination,
        isOnRoute: bestNodeDist <= onRouteToleranceMeters,
        isReliable: true,
      );
    }

    final isNearDestCheckFloor = resolvedFloorId;
    // Build instruction spans upfront so route cursor index guides intersection ties.
    final spans = _buildInstructionSpans(activeRoute);
    final instructions = activeRoute.turnInstructions;
    final cursorEdgeIdx =
        spans.isNotEmpty
            ? spans[currentStepIndex.clamp(0, spans.length - 1)].startPathIndex
            : 0;

    // Find best active route segment on resolvedFloorId using Euclidean distance
    // plus bounded heading-consistency and route-cursor tie-breaking near intersections.
    int? bestRouteSegIdx;
    double bestRouteSegT = 0.0;
    double bestRouteDist = double.infinity;
    double minGeomRouteDist = double.infinity;
    double bestScore = double.infinity;
    EdgeModel? matchedRouteEdge;

    for (var i = 0; i < activeRoute.edgeIds.length; i++) {
      final edge = graph.getEdge(activeRoute.edgeIds[i]);
      if (edge == null) continue;
      final u = graph.getNode(edge.startNodeId);
      final v = graph.getNode(edge.endNodeId);
      if (u == null || v == null) continue;

      double geomDist;
      double segT;
      final isIntraFloor =
          u.floorId == isNearDestCheckFloor && v.floorId == isNearDestCheckFloor;
      if (isIntraFloor) {
        final proj = _projectOntoSegment(
          estimate.x,
          estimate.y,
          u.x,
          u.y,
          v.x,
          v.y,
        );
        geomDist = proj.distance;
        segT = proj.t;
      } else if (u.floorId == isNearDestCheckFloor ||
          v.floorId == isNearDestCheckFloor) {
        final floorEndpoint = u.floorId == isNearDestCheckFloor ? u : v;
        geomDist = _dist(
          estimate.x,
          estimate.y,
          floorEndpoint.x,
          floorEndpoint.y,
        );
        segT = u.floorId == isNearDestCheckFloor ? 0.0 : 1.0;
      } else {
        continue;
      }

      if (geomDist < minGeomRouteDist) {
        minGeomRouteDist = geomDist;
      }

      var score = geomDist;
      if (isIntraFloor &&
          estimate.headingDegrees != null &&
          !estimate.isStationary) {
        final headingDiff = _shortestAngleDiff(
          estimate.headingDegrees!,
          edge.bearing,
        );
        if (headingDiff > 135.0) {
          score += 0.90;
        } else if (headingDiff > 45.0) {
          score += 0.45 * ((headingDiff - 45.0) / 90.0);
        }
      } else if (!isIntraFloor) {
        score += 0.10;
      }

      if (i < cursorEdgeIdx) {
        score += 0.75;
      } else if (i > cursorEdgeIdx + 2 && estimate.floorId == null) {
        final skipped = i - (cursorEdgeIdx + 2);
        score += math.min(1.5, skipped * 0.35);
      }

      if (score < bestScore) {
        bestScore = score;
        bestRouteDist = geomDist;
        bestRouteSegIdx = i;
        bestRouteSegT = segT;
        matchedRouteEdge = edge;
      }
    }

    final isOnRoute = minGeomRouteDist <= onRouteToleranceMeters;

    // 5. Map matched route edge + projection parameter t to instruction step & distances
    int? suggestedStepIdx;
    double? distToNextInstr;
    double? remainingRouteDist;

    if (bestRouteSegIdx != null && instructions.isNotEmpty) {
      if (nearDestination) {
        suggestedStepIdx = instructions.length - 1;
        distToNextInstr = 0.0;
        remainingRouteDist = 0.0;
      } else {
        // Locate instruction span owning edge index `bestRouteSegIdx`
        var spanIdx = _findSpanForEdge(spans, bestRouteSegIdx);
        spanIdx = spanIdx.clamp(0, instructions.length - 1);

        // Compute remaining distance along active matched edge + following route edges
        final matchedEdgeDist = matchedRouteEdge?.distance ?? 0.0;
        final restOfMatchedEdge =
            (1.0 - bestRouteSegT).clamp(0.0, 1.0) * matchedEdgeDist;

        var totalRemaining = restOfMatchedEdge;
        for (var j = bestRouteSegIdx + 1; j < activeRoute.edgeIds.length; j++) {
          totalRemaining += graph.getEdge(activeRoute.edgeIds[j])?.distance ?? 0.0;
        }
        remainingRouteDist = totalRemaining;

        final currentSpan = spans[spanIdx];
        var distWithinSpan = restOfMatchedEdge;
        for (var j = bestRouteSegIdx + 1;
            j < currentSpan.endPathIndex && j < activeRoute.edgeIds.length;
            j++) {
          distWithinSpan +=
              graph.getEdge(activeRoute.edgeIds[j])?.distance ?? 0.0;
        }
        distToNextInstr = distWithinSpan;

        // Advance onto next instruction if user passed final waypoint of current span
        if (currentSpan.endPathIndex < activeRoute.pathNodeIds.length) {
          final spanEndNode =
              graph.getNode(activeRoute.pathNodeIds[currentSpan.endPathIndex]);
          if (spanEndNode != null &&
              spanEndNode.floorId == resolvedFloorId &&
              _dist(estimate.x, estimate.y, spanEndNode.x, spanEndNode.y) <=
                  waypointPassRadiusMeters &&
              spanIdx + 1 < instructions.length) {
            spanIdx = spanIdx + 1;
            final nextStep = instructions[spanIdx];
            distToNextInstr = nextStep.distance;
          }
        }

        // If on Step 0 (Start), advance to Step 1 once user meaningfully leaves start
        if (currentStepIndex == 0 && spanIdx == 0 && spans.length > 1) {
          final startNode = graph.getNode(activeRoute.pathNodeIds.first);
          if (startNode != null &&
              _dist(estimate.x, estimate.y, startNode.x, startNode.y) > 0.75) {
            spanIdx = 1;
          }
        }

        // If floor explicitly transitioned onto a later floor transition's destination floor
        if (estimate.floorId != null) {
          for (var i = 0; i < instructions.length; i++) {
            final inst = instructions[i];
            if (NavigationState.classifyTurnInstruction(inst.instruction) ==
                    TurnType.floorTransition &&
                inst.nodeId != null) {
              final targetNode = graph.getNode(inst.nodeId!);
              if (targetNode != null && targetNode.floorId == estimate.floorId) {
                // Ensure we at least reach the floor transition arrival leg
                if (i + 1 < instructions.length && spanIdx <= i) {
                  spanIdx = i + 1;
                }
              }
            }
          }
        }

        suggestedStepIdx = spanIdx;
      }
    }

    return PositionMatchResult(
      floorId: resolvedFloorId,
      nearestNode: nearestNode,
      nearestRerouteNode: nearestRerouteNode,
      distanceToNearestNode: bestNodeDist,
      nearestEdge: matchedRouteEdge ?? nearestGraphEdge,
      distanceToActiveRoute: bestRouteDist,
      matchedRouteSegmentIndex: bestRouteSegIdx,
      suggestedStepIndex: suggestedStepIdx,
      distanceToNextInstruction: distToNextInstr,
      remainingRouteDistance: remainingRouteDist,
      isNearDestination: nearDestination,
      isOnRoute: isOnRoute,
      isReliable: true,
    );
  }

  static List<_InstructionEdgeSpan> _buildInstructionSpans(
    NavigationResponseModel route,
  ) {
    final instructions = route.turnInstructions;
    final path = route.pathNodeIds;
    if (instructions.isEmpty || path.isEmpty) return const [];

    final spans = <_InstructionEdgeSpan>[];
    var cursor = 0;

    for (var i = 0; i < instructions.length; i++) {
      final step = instructions[i];
      if (i == 0) {
        spans.add(
          const _InstructionEdgeSpan(
            stepIndex: 0,
            startPathIndex: 0,
            endPathIndex: 0,
          ),
        );
        continue;
      }

      if (i == instructions.length - 1) {
        final lastIdx = path.length - 1;
        spans.add(
          _InstructionEdgeSpan(
            stepIndex: i,
            startPathIndex: lastIdx,
            endPathIndex: lastIdx,
          ),
        );
        continue;
      }

      var endIdx = cursor;
      if (step.nodeId != null) {
        final found = path.indexOf(step.nodeId!, cursor + 1);
        if (found != -1) {
          endIdx = found;
        }
      }
      if (endIdx <= cursor && cursor + 1 < path.length) {
        endIdx = cursor + 1;
      }
      spans.add(
        _InstructionEdgeSpan(
          stepIndex: i,
          startPathIndex: cursor,
          endPathIndex: endIdx,
        ),
      );
      cursor = endIdx;
    }

    return spans;
  }

  static int _findSpanForEdge(List<_InstructionEdgeSpan> spans, int edgeIdx) {
    for (final span in spans) {
      if (edgeIdx >= span.startPathIndex && edgeIdx < span.endPathIndex) {
        return span.stepIndex;
      }
    }
    return spans.length > 1 ? 1 : 0;
  }

  static bool _isStairCategory(String category) {
    final lower = category.trim().toLowerCase();
    return lower == 'stairs' ||
        lower == 'staircase' ||
        lower == 'stairwell' ||
        lower == 'stairway';
  }

  static double _dist(double ax, double ay, double bx, double by) {
    final dx = ax - bx;
    final dy = ay - by;
    return math.sqrt(dx * dx + dy * dy);
  }

  static double _shortestAngleDiff(double aDegrees, double bDegrees) {
    final diff = ((aDegrees - bDegrees) % 360.0).abs();
    return diff > 180.0 ? 360.0 - diff : diff;
  }

  static ({double distance, double t}) _projectOntoSegment(
    double px,
    double py,
    double ax,
    double ay,
    double bx,
    double by,
  ) {
    final dx = bx - ax;
    final dy = by - ay;
    final lenSq = dx * dx + dy * dy;
    if (lenSq <= 1e-12) {
      return (distance: _dist(px, py, ax, ay), t: 0.0);
    }
    final rawT = ((px - ax) * dx + (py - ay) * dy) / lenSq;
    final t = rawT.clamp(0.0, 1.0);
    final projX = ax + t * dx;
    final projY = ay + t * dy;
    return (distance: _dist(px, py, projX, projY), t: t);
  }
}
