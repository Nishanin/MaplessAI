import 'dart:math' as math;
import '../../mapping/services/sensor_math.dart';

/// Single Recorded Ground-Truth Evaluation Point
/// Stores physical ground-truth coordinates alongside PDR-estimated coordinates
class GroundTruthPoint {
  final String id;
  final DateTime timestamp;
  final double groundTruthX;
  final double groundTruthY;
  final double estimatedX;
  final double estimatedY;
  final int stepCount;
  final double estimatedDistance;
  final double headingDegrees;
  final double? referenceHeadingDegrees;

  const GroundTruthPoint({
    required this.id,
    required this.timestamp,
    required this.groundTruthX,
    required this.groundTruthY,
    required this.estimatedX,
    required this.estimatedY,
    required this.stepCount,
    required this.estimatedDistance,
    required this.headingDegrees,
    this.referenceHeadingDegrees,
  });

  /// Euclidean position error in meters: sqrt((X_est - X_gt)^2 + (Y_est - Y_gt)^2)
  double get euclideanError {
    final dx = estimatedX - groundTruthX;
    final dy = estimatedY - groundTruthY;
    return math.sqrt(dx * dx + dy * dy);
  }

  /// Absolute shortest heading error in degrees [0, 180] when reference heading is available
  double? get headingError {
    if (referenceHeadingDegrees == null) return null;
    return SensorMath.shortestAngleDifference(
      headingDegrees,
      referenceHeadingDegrees!,
    ).abs();
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'timestamp': timestamp.toIso8601String(),
    'groundTruthX': groundTruthX,
    'groundTruthY': groundTruthY,
    'estimatedX': estimatedX,
    'estimatedY': estimatedY,
    'euclideanError': euclideanError,
    'stepCount': stepCount,
    'estimatedDistance': estimatedDistance,
    'headingDegrees': headingDegrees,
    'referenceHeadingDegrees': referenceHeadingDegrees,
    'headingError': headingError,
  };

  factory GroundTruthPoint.fromJson(Map<String, dynamic> json) {
    return GroundTruthPoint(
      id: json['id'] as String,
      timestamp: DateTime.parse(json['timestamp'] as String),
      groundTruthX: (json['groundTruthX'] as num).toDouble(),
      groundTruthY: (json['groundTruthY'] as num).toDouble(),
      estimatedX: (json['estimatedX'] as num).toDouble(),
      estimatedY: (json['estimatedY'] as num).toDouble(),
      stepCount: json['stepCount'] as int,
      estimatedDistance: (json['estimatedDistance'] as num).toDouble(),
      headingDegrees: (json['headingDegrees'] as num).toDouble(),
      referenceHeadingDegrees: (json['referenceHeadingDegrees'] as num?)
          ?.toDouble(),
    );
  }
}
