import '../../mapping/services/sensor_models.dart';

/// Health classification of the upstream position estimation source.
enum PositionSourceStatus {
  /// Upstream estimator is running and producing usable coordinates.
  ready,

  /// Upstream estimator is degraded (e.g., interfered magnetometer or uncalibrated).
  degraded,

  /// Upstream estimator is stopped, paused, errored, or hardware-unavailable.
  unavailable,
}

/// Anchors Nishant's relative planar PDR `(x, y)` telemetry onto a known
/// building graph coordinate `(originX, originY)` on [floorId].
class SensorPositionAnchor {
  final double originX;
  final double originY;
  final String floorId;
  final double baselinePdrX;
  final double baselinePdrY;

  const SensorPositionAnchor({
    required this.originX,
    required this.originY,
    required this.floorId,
    this.baselinePdrX = 0.0,
    this.baselinePdrY = 0.0,
  });

  factory SensorPositionAnchor.fromSensorState({
    required double originX,
    required double originY,
    required String floorId,
    required SensorState sensorState,
  }) {
    return SensorPositionAnchor(
      originX: originX,
      originY: originY,
      floorId: floorId,
      baselinePdrX: sensorState.x,
      baselinePdrY: sensorState.y,
    );
  }
}

/// Stable consumer-side position update contract mapping Nishant's `SensorState`
/// (or a floor-aware simulated/test source) into building navigation coordinates.
///
/// Coordinate conventions match `SpatialGraph` and `SensorMath`:
/// - `+X` = East (meters), `+Y` = North (meters)
/// - [headingDegrees] in `[0, 360)` clockwise from North.
class PositionEstimate {
  final double x;
  final double y;
  final String? floorId;
  final double? headingDegrees;
  final int? stepCount;
  final double uncertaintyMeters;
  final bool isStationary;
  final PositionSourceStatus sourceStatus;
  final DateTime timestamp;

  const PositionEstimate({
    required this.x,
    required this.y,
    this.floorId,
    this.headingDegrees,
    this.stepCount,
    this.uncertaintyMeters = 1.5,
    this.isStationary = false,
    this.sourceStatus = PositionSourceStatus.ready,
    required this.timestamp,
  });

  /// Adapts Nishant's immutable [SensorState] without modifying `SensorService`
  /// or inventing undocumented sensor output fields.
  factory PositionEstimate.fromSensorState(
    SensorState sensorState, {
    SensorPositionAnchor? anchor,
  }) {
    final anchorX = anchor?.originX ?? 0.0;
    final anchorY = anchor?.originY ?? 0.0;
    final baseX = anchor?.baselinePdrX ?? 0.0;
    final baseY = anchor?.baselinePdrY ?? 0.0;

    final PositionSourceStatus mappedStatus;
    if (!sensorState.isAvailable ||
        sensorState.isPaused ||
        !sensorState.isRunning ||
        sensorState.status == SensorEngineStatus.error ||
        sensorState.status == SensorEngineStatus.idle ||
        sensorState.status == SensorEngineStatus.paused) {
      mappedStatus = PositionSourceStatus.unavailable;
    } else if (sensorState.status == SensorEngineStatus.degraded ||
        sensorState.status == SensorEngineStatus.calibrating ||
        sensorState.calibrationState != SensorCalibrationState.calibrated ||
        sensorState.magneticReliability == MagneticReliability.interfered ||
        sensorState.magneticReliability == MagneticReliability.unreliable ||
        sensorState.magneticReliability == MagneticReliability.unavailable) {
      mappedStatus = PositionSourceStatus.degraded;
    } else {
      mappedStatus = PositionSourceStatus.ready;
    }

    // Derive conservative 1-sigma uncertainty strictly from observed SensorState quality flags.
    double uncertainty = 1.5;
    if (sensorState.calibrationState != SensorCalibrationState.calibrated) {
      uncertainty += 1.5;
    }
    switch (sensorState.magneticReliability) {
      case MagneticReliability.reliable:
        break;
      case MagneticReliability.interfered:
        uncertainty += 2.0;
        break;
      case MagneticReliability.unreliable:
      case MagneticReliability.unavailable:
        uncertainty += 3.5;
        break;
    }
    if (sensorState.status == SensorEngineStatus.degraded) {
      uncertainty += 2.5;
    }

    return PositionEstimate(
      x: anchorX + (sensorState.x - baseX),
      y: anchorY + (sensorState.y - baseY),
      // SensorState has no floor / altitude estimator; caller retains anchor/active floor.
      floorId: null,
      headingDegrees: sensorState.calibratedHeading,
      stepCount: sensorState.stepCount,
      uncertaintyMeters: uncertainty,
      isStationary: sensorState.isStationary,
      sourceStatus: mappedStatus,
      timestamp: sensorState.lastReadingTimestamp ?? DateTime.now(),
    );
  }
}
