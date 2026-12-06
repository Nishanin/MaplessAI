import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../mapping/services/sensor_models.dart';
import '../domain/ground_truth_point.dart';
import '../domain/validation_metrics.dart';

/// State of an active PDR Ground-Truth Evaluation Session
class PdrValidationState {
  final List<GroundTruthPoint> checkpoints;
  final ValidationMetrics metrics;

  const PdrValidationState({
    this.checkpoints = const [],
    this.metrics = const ValidationMetrics(
      pointCount: 0,
      meanError: 0.0,
      medianError: 0.0,
      rmse: 0.0,
      maxError: 0.0,
      endpointDrift: 0.0,
    ),
  });

  PdrValidationState copyWith({
    List<GroundTruthPoint>? checkpoints,
    ValidationMetrics? metrics,
  }) {
    return PdrValidationState(
      checkpoints: checkpoints ?? this.checkpoints,
      metrics: metrics ?? this.metrics,
    );
  }
}

/// StateNotifier managing recording, metric recalculation, and export
class PdrValidationNotifier extends StateNotifier<PdrValidationState> {
  PdrValidationNotifier() : super(const PdrValidationState());

  /// Records a ground-truth reference point paired with current live PDR state
  GroundTruthPoint recordCheckpoint({
    String? id,
    required double groundTruthX,
    required double groundTruthY,
    double? referenceHeading,
    required SensorState sensorState,
    DateTime? timestamp,
  }) {
    final pointId = id ?? 'CP-${state.checkpoints.length}';
    final point = GroundTruthPoint(
      id: pointId,
      timestamp: timestamp ?? DateTime.now(),
      groundTruthX: groundTruthX,
      groundTruthY: groundTruthY,
      estimatedX: sensorState.x,
      estimatedY: sensorState.y,
      stepCount: sensorState.stepCount,
      estimatedDistance: sensorState.distance,
      headingDegrees: sensorState.calibratedHeading,
      referenceHeadingDegrees: referenceHeading,
    );

    final updated = List<GroundTruthPoint>.from(state.checkpoints)..add(point);
    state = state.copyWith(
      checkpoints: updated,
      metrics: ValidationMetrics.fromPoints(updated),
    );
    return point;
  }

  /// Removes a checkpoint by index
  void removeCheckpointAt(int index) {
    if (index >= 0 && index < state.checkpoints.length) {
      final updated = List<GroundTruthPoint>.from(state.checkpoints)
        ..removeAt(index);
      state = state.copyWith(
        checkpoints: updated,
        metrics: ValidationMetrics.fromPoints(updated),
      );
    }
  }

  /// Clears all recorded checkpoints
  void clear() {
    state = const PdrValidationState();
  }

  /// Generates full CSV export string
  String exportCsv() {
    return ValidationMetrics.exportToCsv(state.checkpoints, state.metrics);
  }
}

/// Global provider for PDR Ground-Truth Evaluation
final pdrValidationProvider =
    StateNotifierProvider<PdrValidationNotifier, PdrValidationState>((ref) {
      return PdrValidationNotifier();
    });
