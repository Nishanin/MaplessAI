import 'dart:math' as math;
import 'ground_truth_point.dart';

/// Aggregated PDR Accuracy & Evaluation Metrics
class ValidationMetrics {
  final int pointCount;
  final double meanError;
  final double medianError;
  final double rmse;
  final double maxError;
  final double endpointDrift;
  final double? endpointDriftPercentage;
  final double? meanHeadingError;
  final double? maxHeadingError;

  const ValidationMetrics({
    required this.pointCount,
    required this.meanError,
    required this.medianError,
    required this.rmse,
    required this.maxError,
    required this.endpointDrift,
    this.endpointDriftPercentage,
    this.meanHeadingError,
    this.maxHeadingError,
  });

  /// Factory computing rigorous PDR statistics from a list of recorded checkpoints
  factory ValidationMetrics.fromPoints(List<GroundTruthPoint> points) {
    if (points.isEmpty) {
      return const ValidationMetrics(
        pointCount: 0,
        meanError: 0.0,
        medianError: 0.0,
        rmse: 0.0,
        maxError: 0.0,
        endpointDrift: 0.0,
      );
    }

    final errors = points.map((p) => p.euclideanError).toList();
    final sumError = errors.reduce((a, b) => a + b);
    final mean = sumError / errors.length;

    // Median error
    final sorted = List<double>.from(errors)..sort();
    final double median;
    final mid = sorted.length ~/ 2;
    if (sorted.length % 2 == 1) {
      median = sorted[mid];
    } else {
      median = (sorted[mid - 1] + sorted[mid]) / 2.0;
    }

    // Root Mean Square Error (RMSE)
    final sumSq = errors.map((e) => e * e).reduce((a, b) => a + b);
    final rmse = math.sqrt(sumSq / errors.length);

    // Maximum error
    final maxErr = sorted.last;

    // Endpoint drift: error at the final recorded checkpoint
    final lastPoint = points.last;
    final endpointDrift = lastPoint.euclideanError;

    // Endpoint drift as % of total estimated displacement/distance
    final double? driftPercentage;
    if (lastPoint.estimatedDistance > 0.0) {
      driftPercentage = (endpointDrift / lastPoint.estimatedDistance) * 100.0;
    } else {
      driftPercentage = null;
    }

    // Heading metrics
    final headingErrors = points
        .map((p) => p.headingError)
        .whereType<double>()
        .toList();

    double? meanH;
    double? maxH;
    if (headingErrors.isNotEmpty) {
      meanH = headingErrors.reduce((a, b) => a + b) / headingErrors.length;
      maxH = (List<double>.from(headingErrors)..sort()).last;
    }

    return ValidationMetrics(
      pointCount: points.length,
      meanError: mean,
      medianError: median,
      rmse: rmse,
      maxError: maxErr,
      endpointDrift: endpointDrift,
      endpointDriftPercentage: driftPercentage,
      meanHeadingError: meanH,
      maxHeadingError: maxH,
    );
  }

  /// Exports checkpoints and summary metrics in standard CSV format
  static String exportToCsv(
    List<GroundTruthPoint> points,
    ValidationMetrics metrics,
  ) {
    final buffer = StringBuffer();

    // CSV Header
    buffer.writeln(
      'checkpoint_id,timestamp_iso,ground_truth_x_m,ground_truth_y_m,estimated_x_m,estimated_y_m,euclidean_error_m,step_count,estimated_distance_m,heading_deg,reference_heading_deg,heading_error_deg',
    );

    // Data Rows
    for (final p in points) {
      final refH = p.referenceHeadingDegrees != null
          ? p.referenceHeadingDegrees!.toStringAsFixed(2)
          : '';
      final hErr = p.headingError != null
          ? p.headingError!.toStringAsFixed(2)
          : '';

      buffer.writeln(
        '${p.id},'
        '${p.timestamp.toIso8601String()},'
        '${p.groundTruthX.toStringAsFixed(3)},'
        '${p.groundTruthY.toStringAsFixed(3)},'
        '${p.estimatedX.toStringAsFixed(3)},'
        '${p.estimatedY.toStringAsFixed(3)},'
        '${p.euclideanError.toStringAsFixed(3)},'
        '${p.stepCount},'
        '${p.estimatedDistance.toStringAsFixed(3)},'
        '${p.headingDegrees.toStringAsFixed(2)},'
        '$refH,'
        '$hErr',
      );
    }

    // Summary Section
    buffer.writeln();
    buffer.writeln('# --- PDR VALIDATION SUMMARY METRICS ---');
    buffer.writeln('# Total Checkpoints,${metrics.pointCount}');
    buffer.writeln(
      '# Mean Position Error (m),${metrics.meanError.toStringAsFixed(3)}',
    );
    buffer.writeln(
      '# Median Position Error (m),${metrics.medianError.toStringAsFixed(3)}',
    );
    buffer.writeln(
      '# RMSE Position Error (m),${metrics.rmse.toStringAsFixed(3)}',
    );
    buffer.writeln(
      '# Max Position Error (m),${metrics.maxError.toStringAsFixed(3)}',
    );
    buffer.writeln(
      '# Endpoint Drift (m),${metrics.endpointDrift.toStringAsFixed(3)}',
    );
    if (metrics.endpointDriftPercentage != null) {
      buffer.writeln(
        '# Endpoint Drift Percentage (%),${metrics.endpointDriftPercentage!.toStringAsFixed(2)}%',
      );
    }
    if (metrics.meanHeadingError != null) {
      buffer.writeln(
        '# Mean Heading Error (deg),${metrics.meanHeadingError!.toStringAsFixed(2)}',
      );
      buffer.writeln(
        '# Max Heading Error (deg),${metrics.maxHeadingError!.toStringAsFixed(2)}',
      );
    }

    return buffer.toString();
  }
}
