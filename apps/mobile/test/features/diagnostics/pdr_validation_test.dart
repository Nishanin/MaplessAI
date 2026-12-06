import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mapless_ai/features/diagnostics/domain/ground_truth_point.dart';
import 'package:mapless_ai/features/diagnostics/domain/validation_metrics.dart';
import 'package:mapless_ai/features/diagnostics/presentation/screens/sensor_diagnostics_screen.dart';
import 'package:mapless_ai/features/diagnostics/services/pdr_validation_service.dart';
import 'package:mapless_ai/features/mapping/services/sensor_data_source.dart';
import 'package:mapless_ai/features/mapping/services/sensor_math.dart';
import 'package:mapless_ai/features/mapping/services/sensor_models.dart';
import 'package:mapless_ai/features/mapping/services/sensor_provider.dart';
import 'package:mapless_ai/features/mapping/services/sensor_service.dart';

void main() {
  group('1. PDR Trigonometry & Coordinate Convention Verification', () {
    test(
      'Coordinate system: +X is East, +Y is North, theta is clockwise from North',
      () {
        // 1. Heading 0° (North) -> dx = 0, dy = +10
        final north = SensorMath.calculateDisplacement(
          distance: 10.0,
          headingDegrees: 0.0,
        );
        expect(north.dx, closeTo(0.0, 1e-9));
        expect(north.dy, closeTo(10.0, 1e-9));

        // 2. Heading 90° (East) -> dx = +10, dy = 0
        final east = SensorMath.calculateDisplacement(
          distance: 10.0,
          headingDegrees: 90.0,
        );
        expect(east.dx, closeTo(10.0, 1e-9));
        expect(east.dy, closeTo(0.0, 1e-9));

        // 3. Heading 180° (South) -> dx = 0, dy = -10
        final south = SensorMath.calculateDisplacement(
          distance: 10.0,
          headingDegrees: 180.0,
        );
        expect(south.dx, closeTo(0.0, 1e-9));
        expect(south.dy, closeTo(-10.0, 1e-9));

        // 4. Heading 270° (West) -> dx = -10, dy = 0
        final west = SensorMath.calculateDisplacement(
          distance: 10.0,
          headingDegrees: 270.0,
        );
        expect(west.dx, closeTo(-10.0, 1e-9));
        expect(west.dy, closeTo(0.0, 1e-9));

        // 5. Heading 45° (North-East) -> dx = 10 * sin(45°), dy = 10 * cos(45°)
        final ne = SensorMath.calculateDisplacement(
          distance: 10.0,
          headingDegrees: 45.0,
        );
        const expected45 = 10.0 * 0.7071067811865475;
        expect(ne.dx, closeTo(expected45, 1e-5));
        expect(ne.dy, closeTo(expected45, 1e-5));
      },
    );

    test(
      'Heading angle normalization handles negative and wrapping degrees',
      () {
        expect(SensorMath.normalizeHeading(0.0), equals(0.0));
        expect(SensorMath.normalizeHeading(360.0), equals(0.0));
        expect(SensorMath.normalizeHeading(720.0), equals(0.0));
        expect(SensorMath.normalizeHeading(450.0), closeTo(90.0, 1e-9));
        expect(SensorMath.normalizeHeading(-90.0), closeTo(270.0, 1e-9));
        expect(SensorMath.normalizeHeading(-360.0), equals(0.0));
        expect(SensorMath.normalizeHeading(-450.0), closeTo(270.0, 1e-9));
        expect(SensorMath.normalizeHeading(double.nan), equals(0.0));
        expect(SensorMath.normalizeHeading(double.infinity), equals(0.0));
      },
    );

    test(
      'Shortest angle difference wraps correctly around 0°/360° circular boundary',
      () {
        // 10° vs 350° -> difference is +20° or -20°
        expect(
          SensorMath.shortestAngleDifference(10.0, 350.0),
          closeTo(20.0, 1e-9),
        );
        expect(
          SensorMath.shortestAngleDifference(350.0, 10.0),
          closeTo(-20.0, 1e-9),
        );

        // 0° vs 180° -> 180° or -180°
        expect(
          SensorMath.shortestAngleDifference(180.0, 0.0).abs(),
          closeTo(180.0, 1e-9),
        );

        // 45° vs 90° -> -45°
        expect(
          SensorMath.shortestAngleDifference(45.0, 90.0),
          closeTo(-45.0, 1e-9),
        );
      },
    );

    test(
      'Displacement calculation rejects invalid distances (<= 0, NaN, Inf)',
      () {
        expect(
          SensorMath.calculateDisplacement(distance: 0.0, headingDegrees: 90.0),
          equals((dx: 0.0, dy: 0.0)),
        );
        expect(
          SensorMath.calculateDisplacement(
            distance: -5.0,
            headingDegrees: 90.0,
          ),
          equals((dx: 0.0, dy: 0.0)),
        );
        expect(
          SensorMath.calculateDisplacement(
            distance: double.nan,
            headingDegrees: 90.0,
          ),
          equals((dx: 0.0, dy: 0.0)),
        );
        expect(
          SensorMath.calculateDisplacement(
            distance: double.infinity,
            headingDegrees: 90.0,
          ),
          equals((dx: 0.0, dy: 0.0)),
        );
      },
    );
  });

  group('2. Ground-Truth Validation Domain Models & Statistical Metrics', () {
    test(
      'GroundTruthPoint calculates Euclidean error and heading error accurately',
      () {
        final point = GroundTruthPoint(
          id: 'CP-1',
          timestamp: DateTime(2026, 11, 1, 12, 0, 0),
          groundTruthX: 0.0,
          groundTruthY: 10.0,
          estimatedX: 0.6,
          estimatedY: 9.2,
          stepCount: 13,
          estimatedDistance: 9.75,
          headingDegrees: 5.0,
          referenceHeadingDegrees: 0.0,
        );

        // dx = 0.6, dy = -0.8 -> error = sqrt(0.36 + 0.64) = 1.0 m
        expect(point.euclideanError, closeTo(1.0, 1e-9));
        expect(point.headingError, closeTo(5.0, 1e-9));

        final json = point.toJson();
        expect(json['id'], equals('CP-1'));
        expect(json['euclideanError'], closeTo(1.0, 1e-9));
        expect(json['headingError'], closeTo(5.0, 1e-9));

        final restored = GroundTruthPoint.fromJson(json);
        expect(restored.id, equals('CP-1'));
        expect(restored.euclideanError, closeTo(1.0, 1e-9));
      },
    );

    test(
      'ValidationMetrics calculates Mean, Median, RMSE, Max, and Endpoint Drift',
      () {
        // 4 synthetic test checkpoints
        // Point 1: error = 3.0 m (GT: 0,0 | Est: 3,0)
        final p1 = GroundTruthPoint(
          id: 'CP-0',
          timestamp: DateTime(2026, 11, 1, 10, 0),
          groundTruthX: 0.0,
          groundTruthY: 0.0,
          estimatedX: 3.0,
          estimatedY: 0.0,
          stepCount: 4,
          estimatedDistance: 3.0,
          headingDegrees: 90.0,
        );

        // Point 2: error = 4.0 m (GT: 10,0 | Est: 14,0)
        final p2 = GroundTruthPoint(
          id: 'CP-1',
          timestamp: DateTime(2026, 11, 1, 10, 1),
          groundTruthX: 10.0,
          groundTruthY: 0.0,
          estimatedX: 14.0,
          estimatedY: 0.0,
          stepCount: 18,
          estimatedDistance: 13.5,
          headingDegrees: 90.0,
        );

        // Point 3: error = 5.0 m (GT: 10,10 | Est: 13,14) -> dx=3, dy=4 -> 5.0
        final p3 = GroundTruthPoint(
          id: 'CP-2',
          timestamp: DateTime(2026, 11, 1, 10, 2),
          groundTruthX: 10.0,
          groundTruthY: 10.0,
          estimatedX: 13.0,
          estimatedY: 14.0,
          stepCount: 30,
          estimatedDistance: 22.5,
          headingDegrees: 0.0,
        );

        // Point 4: error = 0.0 m (GT: 0,10 | Est: 0,10)
        final p4 = GroundTruthPoint(
          id: 'CP-3',
          timestamp: DateTime(2026, 11, 1, 10, 3),
          groundTruthX: 0.0,
          groundTruthY: 10.0,
          estimatedX: 0.0,
          estimatedY: 10.0,
          stepCount: 43,
          estimatedDistance: 32.25,
          headingDegrees: 270.0,
        );

        // Errors: [3.0, 4.0, 5.0, 0.0]
        // Sorted errors: [0.0, 3.0, 4.0, 5.0]
        // Mean: (0 + 3 + 4 + 5) / 4 = 12.0 / 4 = 3.0 m
        // Median: (3.0 + 4.0) / 2 = 3.5 m
        // RMSE: sqrt((0 + 9 + 16 + 25) / 4) = sqrt(50 / 4) = sqrt(12.5) ≈ 3.5355 m
        // Max: 5.0 m
        // Endpoint Drift: error at p4 = 0.0 m
        // Endpoint Drift % = 0.0 / 32.25 = 0.0%

        final metrics = ValidationMetrics.fromPoints([p1, p2, p3, p4]);

        expect(metrics.pointCount, equals(4));
        expect(metrics.meanError, closeTo(3.0, 1e-9));
        expect(metrics.medianError, closeTo(3.5, 1e-9));
        expect(metrics.rmse, closeTo(math.sqrt(12.5), 1e-4));
        expect(metrics.maxError, closeTo(5.0, 1e-9));
        expect(metrics.endpointDrift, closeTo(0.0, 1e-9));
        expect(metrics.endpointDriftPercentage, closeTo(0.0, 1e-9));
      },
    );

    test(
      'ValidationMetrics exportToCsv produces structured export with headers and summary',
      () {
        final p = GroundTruthPoint(
          id: 'CP-0',
          timestamp: DateTime(2026, 11, 1, 12, 0, 0),
          groundTruthX: 10.0,
          groundTruthY: 20.0,
          estimatedX: 10.5,
          estimatedY: 20.2,
          stepCount: 15,
          estimatedDistance: 11.25,
          headingDegrees: 45.0,
          referenceHeadingDegrees: 40.0,
        );

        final metrics = ValidationMetrics.fromPoints([p]);
        final csv = ValidationMetrics.exportToCsv([p], metrics);

        expect(csv, contains('checkpoint_id,timestamp_iso,ground_truth_x_m'));
        expect(csv, contains('CP-0'));
        expect(csv, contains('10.000,20.000,10.500,20.200'));
        expect(csv, contains('# --- PDR VALIDATION SUMMARY METRICS ---'));
        expect(csv, contains('# Total Checkpoints,1'));
        expect(csv, contains('# RMSE Position Error (m)'));
      },
    );
  });

  group('3. PdrValidationNotifier State Integration', () {
    test(
      'Records checkpoints, updates metrics, and clears evaluation session',
      () {
        final notifier = PdrValidationNotifier();
        expect(notifier.state.checkpoints, isEmpty);
        expect(notifier.state.metrics.pointCount, equals(0));

        const sensorState1 = SensorState(
          stepCount: 10,
          distance: 7.5,
          x: 0.1,
          y: 7.4,
          heading: 0.5,
        );

        notifier.recordCheckpoint(
          id: 'START-0',
          groundTruthX: 0.0,
          groundTruthY: 7.5,
          referenceHeading: 0.0,
          sensorState: sensorState1,
        );

        expect(notifier.state.checkpoints.length, equals(1));
        expect(notifier.state.metrics.pointCount, equals(1));
        expect(notifier.state.checkpoints.first.id, equals('START-0'));
        expect(
          notifier.state.checkpoints.first.euclideanError,
          closeTo(math.sqrt(0.01 + 0.01), 1e-4),
        );

        // Remove checkpoint
        notifier.removeCheckpointAt(0);
        expect(notifier.state.checkpoints, isEmpty);
        expect(notifier.state.metrics.pointCount, equals(0));

        // Add again and clear
        notifier.recordCheckpoint(
          groundTruthX: 5.0,
          groundTruthY: 5.0,
          sensorState: sensorState1,
        );
        expect(notifier.state.checkpoints.length, equals(1));
        notifier.clear();
        expect(notifier.state.checkpoints, isEmpty);
        expect(notifier.state.metrics.pointCount, equals(0));
      },
    );
  });

  group('4. SensorDiagnosticsScreen Presentation Widget Verification', () {
    testWidgets(
      'Renders all diagnostic sections, sensor availability, and allows recording checkpoint',
      (tester) async {
        tester.view.physicalSize = const Size(800, 2000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final fakeDataSource = FakeSensorDataSource(
          mockAvailability: const SensorAvailability(
            hasAccelerometer: true,
            hasGyroscope: true,
            hasMagnetometer: true,
            hasPedometer: true,
          ),
          mockPermissionStatus: SensorPermissionStatus.granted,
        );

        final service = SensorService(dataSource: fakeDataSource);
        await service.initialize();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [sensorServiceProvider.overrideWithValue(service)],
            child: const MaterialApp(home: SensorDiagnosticsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Verify Screen Title
        expect(find.text('Sensor Diagnostics & PDR'), findsOneWidget);

        // Verify Hardware Availability Matrix
        expect(find.text('Hardware Sensor Availability'), findsOneWidget);
        expect(find.text('Accelerometer'), findsOneWidget);
        expect(find.text('Gyroscope'), findsOneWidget);
        expect(find.text('Magnetometer'), findsOneWidget);
        expect(find.text('Pedometer'), findsOneWidget);

        // Verify Live Telemetry Card
        expect(find.textContaining('Live Telemetry'), findsOneWidget);
        expect(find.text('Raw Accel (m/s²)'), findsOneWidget);
        expect(find.text('Yaw Rate (deg/s)'), findsOneWidget);
        expect(find.text('Raw Mag (μT)'), findsOneWidget);

        // Verify PDR Section
        expect(find.text('Pedestrian Dead Reckoning (PDR)'), findsOneWidget);
        expect(find.text('Relative Steps'), findsOneWidget);
        expect(find.text('Step Length (L)'), findsOneWidget);

        // Verify Ground-Truth Validation Section
        expect(find.text('Ground-Truth Coordinate Validation'), findsOneWidget);
        expect(find.text('Record Validation Checkpoint'), findsOneWidget);

        // Tap Record Validation Checkpoint
        await tester.tap(find.text('Record Validation Checkpoint'));
        await tester.pumpAndSettle();

        // Checkpoint recorded! Summary metrics banner should appear
        expect(find.text('1 Checkpoints'), findsOneWidget);
        expect(find.text('Mean Error'), findsOneWidget);
        expect(find.text('RMSE'), findsOneWidget);
        expect(find.text('Endpoint Drift'), findsOneWidget);
        expect(find.text('Export CSV'), findsOneWidget);

        // Tap Export CSV
        await tester.ensureVisible(find.text('Export CSV'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Export CSV'));
        await tester.pumpAndSettle();

        expect(find.text('PDR Validation CSV Export'), findsOneWidget);
        expect(find.text('Copy to Clipboard'), findsOneWidget);

        // Close dialog
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
      },
    );
  });
}
