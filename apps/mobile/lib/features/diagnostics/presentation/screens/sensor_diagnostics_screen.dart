import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/app_scaffold.dart';
import '../../../../core/widgets/app_status_chip.dart';
import 'package:mapless_ai/features/mapping/services/sensor_models.dart';
import 'package:mapless_ai/features/mapping/services/sensor_provider.dart';
import 'package:mapless_ai/features/mapping/state/walkthrough_controller.dart';
import 'package:mapless_ai/features/diagnostics/services/pdr_validation_service.dart';

/// Developer & Field Engineering Diagnostic Screen
/// Inspects physical hardware sensor streams, PDR dead reckoning, and records
/// ground-truth validation checkpoints.
class SensorDiagnosticsScreen extends ConsumerStatefulWidget {
  const SensorDiagnosticsScreen({super.key});

  @override
  ConsumerState<SensorDiagnosticsScreen> createState() =>
      _SensorDiagnosticsScreenState();
}

class _SensorDiagnosticsScreenState
    extends ConsumerState<SensorDiagnosticsScreen> {
  final _gtXController = TextEditingController(text: '0.0');
  final _gtYController = TextEditingController(text: '0.0');
  final _refHeadingController = TextEditingController();

  @override
  void dispose() {
    _gtXController.dispose();
    _gtYController.dispose();
    _refHeadingController.dispose();
    super.dispose();
  }

  void _recordCheckpoint() {
    final x = double.tryParse(_gtXController.text.trim());
    final y = double.tryParse(_gtYController.text.trim());
    final refHeading = double.tryParse(_refHeadingController.text.trim());

    if (x == null || y == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please enter valid numeric ground-truth coordinates (X and Y).',
          ),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    final sensorState = ref.read(sensorStateProvider);
    final pt = ref
        .read(pdrValidationProvider.notifier)
        .recordCheckpoint(
          groundTruthX: x,
          groundTruthY: y,
          referenceHeading: refHeading,
          sensorState: sensorState,
        );

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Recorded ${pt.id}: Error = ${pt.euclideanError.toStringAsFixed(2)}m',
        ),
        backgroundColor: AppColors.primary,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _showCsvDialog(String csv) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.table_chart, color: AppColors.primary),
            SizedBox(width: 8),
            Text('PDR Validation CSV Export'),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              csv,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy),
            label: const Text('Copy to Clipboard'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: csv));
              Navigator.of(ctx).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Validation CSV copied to clipboard.'),
                  backgroundColor: AppColors.success,
                ),
              );
            },
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sensorState = ref.watch(sensorStateProvider);
    final sensorNotifier = ref.read(sensorStateProvider.notifier);
    final validationState = ref.watch(pdrValidationProvider);
    final validationNotifier = ref.read(pdrValidationProvider.notifier);
    final walkthroughNotifier = ref.read(walkthroughProvider.notifier);

    final rawAccel = sensorNotifier.latestRawAccelerometer;
    final filtAccel = sensorNotifier.latestFilteredAccelerometer;
    final rawGyro = sensorNotifier.latestRawGyroscope;
    final rawMag = sensorNotifier.latestRawMagnetometer;
    final baseStepsOffset = sensorNotifier.initialHardwareStepOffset;

    return AppScaffold(
      title: 'Sensor Diagnostics & PDR',
      body: SingleChildScrollView(
        padding: AppSpacing.screenPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Notice Banner
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: Colors.blueGrey.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.blueGrey.shade200),
              ),
              child: const Row(
                children: [
                  Icon(Icons.biotech, size: 20, color: AppColors.primary),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Live physical sensor telemetry & Pedestrian Dead Reckoning (PDR) validation suite.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            // Section 1: Engine Controls & Lifecycle
            _buildEngineControlsCard(
              sensorState,
              sensorNotifier,
              walkthroughNotifier,
            ),
            const SizedBox(height: AppSpacing.md),

            // Section 2: Sensor Availability Matrix
            _buildAvailabilityCard(sensorState),
            const SizedBox(height: AppSpacing.md),

            // Section 3: Live Sensor Readings
            _buildLiveTelemetryCard(
              sensorState: sensorState,
              rawAccel: rawAccel,
              filtAccel: filtAccel,
              rawGyro: rawGyro,
              rawMag: rawMag,
            ),
            const SizedBox(height: AppSpacing.md),

            // Section 4: PDR Coordinates & Distance
            _buildPdrCoordinatesCard(
              sensorState,
              sensorNotifier,
              baseStepsOffset,
            ),
            const SizedBox(height: AppSpacing.md),

            // Section 5: Ground-Truth Validation
            _buildGroundTruthCard(validationState, validationNotifier),
          ],
        ),
      ),
    );
  }

  Widget _buildEngineControlsCard(
    SensorState state,
    SensorNotifier notifier,
    WalkthroughController walkthroughNotifier,
  ) {
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Engine Lifecycle',
                style: AppTypography.titleSmall.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              Row(
                children: [
                  AppStatusChip(
                    label: state.status.name.toUpperCase(),
                    status: state.isRunning
                        ? AppStatusType.active
                        : AppStatusType.info,
                    isCompact: true,
                  ),
                  const SizedBox(width: 6),
                  AppStatusChip(
                    label: state.permissionStatus.name.toUpperCase(),
                    status:
                        state.permissionStatus == SensorPermissionStatus.granted
                        ? AppStatusType.active
                        : AppStatusType.error,
                    isCompact: true,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!state.isRunning)
                ElevatedButton.icon(
                  icon: const Icon(Icons.play_arrow, size: 16),
                  label: const Text('Start Sensors'),
                  onPressed: () {
                    notifier.start();
                    walkthroughNotifier.startWalkthrough();
                  },
                )
              else ...[
                OutlinedButton.icon(
                  icon: Icon(
                    state.isPaused ? Icons.play_arrow : Icons.pause,
                    size: 16,
                  ),
                  label: Text(state.isPaused ? 'Resume' : 'Pause'),
                  onPressed: () {
                    if (state.isPaused) {
                      notifier.resume();
                      walkthroughNotifier.resumeWalkthrough();
                    } else {
                      notifier.pause();
                      walkthroughNotifier.pauseWalkthrough();
                    }
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.stop, color: Colors.red, size: 16),
                  label: const Text(
                    'Stop',
                    style: TextStyle(color: Colors.red),
                  ),
                  onPressed: () {
                    notifier.stop();
                    walkthroughNotifier.stopWalkthrough();
                  },
                ),
              ],
              OutlinedButton.icon(
                icon: const Icon(Icons.tune, size: 16),
                label: const Text('Zero Heading (0°)'),
                onPressed: () => notifier.calibrate(),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.restart_alt, size: 16),
                label: const Text('Reset Origin (0,0)'),
                onPressed: () {
                  notifier.reset();
                  walkthroughNotifier.resetOrigin();
                },
              ),
            ],
          ),
          if (state.calibrationMessage != null) ...[
            const SizedBox(height: 6),
            Text(
              state.calibrationMessage!,
              style: TextStyle(
                fontSize: 12,
                color: state.calibrationMessage!.contains('rejected')
                    ? AppColors.error
                    : AppColors.success,
              ),
            ),
          ],
          if (state.errorMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              state.errorMessage!,
              style: const TextStyle(fontSize: 12, color: AppColors.error),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAvailabilityCard(SensorState state) {
    final a = state.availability;
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Hardware Sensor Availability',
                style: AppTypography.titleSmall.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.blueGrey.shade100,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  'OS: ${defaultTargetPlatform.name.toUpperCase()}',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Colors.blueGrey,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              _SensorChip(name: 'Accelerometer', available: a.hasAccelerometer),
              const SizedBox(width: 6),
              _SensorChip(name: 'Gyroscope', available: a.hasGyroscope),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _SensorChip(name: 'Magnetometer', available: a.hasMagnetometer),
              const SizedBox(width: 6),
              _SensorChip(name: 'Pedometer', available: a.hasPedometer),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLiveTelemetryCard({
    required SensorState sensorState,
    required SensorReading3D rawAccel,
    required SensorReading3D filtAccel,
    required SensorReading3D rawGyro,
    required SensorReading3D rawMag,
  }) {
    final timestamp = sensorState.lastReadingTimestamp != null
        ? sensorState.lastReadingTimestamp!.toIso8601String().substring(11, 23)
        : 'None';

    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Live Telemetry (Sampling: Real/Stream)',
                style: AppTypography.titleSmall.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                'T: $timestamp',
                style: const TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const Divider(),

          // Accelerometer
          _TelemetryRow(
            label: 'Raw Accel (m/s²)',
            value:
                'X: ${rawAccel.x.toStringAsFixed(2)}, Y: ${rawAccel.y.toStringAsFixed(2)}, Z: ${rawAccel.z.toStringAsFixed(2)} | |a|: ${rawAccel.magnitude.toStringAsFixed(2)}',
          ),
          _TelemetryRow(
            label: 'Filtered Accel',
            value:
                'X: ${filtAccel.x.toStringAsFixed(2)}, Y: ${filtAccel.y.toStringAsFixed(2)}, Z: ${filtAccel.z.toStringAsFixed(2)} | |a|: ${filtAccel.magnitude.toStringAsFixed(2)}',
          ),
          const SizedBox(height: 6),

          // Gyroscope
          _TelemetryRow(
            label: 'Raw Gyro (rad/s)',
            value:
                'X: ${rawGyro.x.toStringAsFixed(3)}, Y: ${rawGyro.y.toStringAsFixed(3)}, Z: ${rawGyro.z.toStringAsFixed(3)}',
          ),
          _TelemetryRow(
            label: 'Yaw Rate (deg/s)',
            value:
                '${(rawGyro.z * (180.0 / 3.141592653589793)).toStringAsFixed(2)}°/s',
          ),
          _TelemetryRow(
            label: 'Gyro Zero Bias',
            value:
                'Z: ${sensorState.gyroBias.z.toStringAsFixed(4)} rad/s (${sensorState.calibrationState.name})',
          ),
          _TelemetryRow(
            label: 'Stationary State',
            value: sensorState.isStationary
                ? 'STATIONARY (Zero-drift lock)'
                : 'IN MOTION',
          ),
          const SizedBox(height: 6),

          // Magnetometer
          _TelemetryRow(
            label: 'Raw Mag (μT)',
            value:
                'X: ${rawMag.x.toStringAsFixed(1)}, Y: ${rawMag.y.toStringAsFixed(1)}, Z: ${rawMag.z.toStringAsFixed(1)} | |B|: ${rawMag.magnitude.toStringAsFixed(1)}',
          ),
          _TelemetryRow(
            label: 'Mag Reliability',
            value:
                '${sensorState.magneticReliability.name.toUpperCase()} (nominal: 20-70 μT)',
          ),
          const SizedBox(height: 6),

          // Heading
          _TelemetryRow(
            label: 'Heading',
            value:
                'Raw: ${sensorState.heading.toStringAsFixed(1)}° | Offset: ${sensorState.headingOffset.toStringAsFixed(1)}° | Rel: ${sensorState.calibratedHeading.toStringAsFixed(1)}°',
          ),
        ],
      ),
    );
  }

  Widget _buildPdrCoordinatesCard(
    SensorState state,
    SensorNotifier notifier,
    int? baselineSteps,
  ) {
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Pedestrian Dead Reckoning (PDR)',
            style: AppTypography.titleSmall.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: _PdrStatTile(
                  label: 'Relative Steps',
                  value: '${state.stepCount}',
                  subtitle: 'Base Offset: ${baselineSteps ?? 0}',
                ),
              ),
              Expanded(
                child: _PdrStatTile(
                  label: 'Step Length (L)',
                  value: '${state.stepLength.toStringAsFixed(2)} m',
                  subtitle: 'Configured Stride',
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _PdrStatTile(
                  label: 'Relative Coords',
                  value:
                      '(${state.x.toStringAsFixed(2)}, ${state.y.toStringAsFixed(2)})',
                  subtitle: 'X: East, Y: North (m)',
                ),
              ),
              Expanded(
                child: _PdrStatTile(
                  label: 'Est. Distance (D)',
                  value: '${state.distance.toStringAsFixed(2)} m',
                  subtitle: 'D = N × L',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text(
                'Adjust Step Length: ',
                style: TextStyle(fontSize: 12),
              ),
              Expanded(
                child: Slider(
                  value: state.stepLength,
                  min: 0.30,
                  max: 1.50,
                  divisions: 24,
                  label: '${state.stepLength.toStringAsFixed(2)}m',
                  onChanged: (v) => notifier.setStepLength(v),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildGroundTruthCard(
    PdrValidationState valState,
    PdrValidationNotifier valNotifier,
  ) {
    final m = valState.metrics;

    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Ground-Truth Coordinate Validation',
                style: AppTypography.titleSmall.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                '${m.pointCount} Checkpoints',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Record physically measured coordinates (e.g. tape or laser reference) to calculate Euclidean position error, RMSE, and endpoint drift.',
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.sm),

          // Ground-Truth Input Row
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _gtXController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'GT X (East, m)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  controller: _gtYController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'GT Y (North, m)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  controller: _refHeadingController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Ref Head (° opt)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),

          AppButton(
            label: 'Record Validation Checkpoint',
            icon: Icons.add_location_alt,
            isFullWidth: true,
            onPressed: _recordCheckpoint,
          ),
          const SizedBox(height: AppSpacing.md),

          // Summary Metrics Banner
          if (m.pointCount > 0) ...[
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _MetricStat(
                        label: 'Mean Error',
                        value: '${m.meanError.toStringAsFixed(2)}m',
                      ),
                      _MetricStat(
                        label: 'Median',
                        value: '${m.medianError.toStringAsFixed(2)}m',
                      ),
                      _MetricStat(
                        label: 'RMSE',
                        value: '${m.rmse.toStringAsFixed(2)}m',
                      ),
                      _MetricStat(
                        label: 'Max Error',
                        value: '${m.maxError.toStringAsFixed(2)}m',
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _MetricStat(
                        label: 'Endpoint Drift',
                        value: '${m.endpointDrift.toStringAsFixed(2)}m',
                      ),
                      if (m.endpointDriftPercentage != null)
                        _MetricStat(
                          label: 'Drift %',
                          value:
                              '${m.endpointDriftPercentage!.toStringAsFixed(1)}%',
                        ),
                      if (m.meanHeadingError != null)
                        _MetricStat(
                          label: 'Mean Head Err',
                          value: '${m.meanHeadingError!.toStringAsFixed(1)}°',
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),

            // Checkpoints List
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: valState.checkpoints.length,
              itemBuilder: (ctx, i) {
                final pt = valState.checkpoints[i];
                return Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: ListTile(
                    dense: true,
                    leading: CircleAvatar(
                      radius: 14,
                      backgroundColor: pt.euclideanError < 1.0
                          ? AppColors.success
                          : Colors.orange,
                      child: Text(
                        '${i + 1}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    title: Text(
                      '${pt.id}: Error = ${pt.euclideanError.toStringAsFixed(2)}m',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      'GT: (${pt.groundTruthX.toStringAsFixed(2)}, ${pt.groundTruthY.toStringAsFixed(2)}) • Est: (${pt.estimatedX.toStringAsFixed(2)}, ${pt.estimatedY.toStringAsFixed(2)}) • Steps: ${pt.stepCount}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    trailing: IconButton(
                      icon: const Icon(
                        Icons.delete_outline,
                        size: 18,
                        color: AppColors.error,
                      ),
                      onPressed: () => valNotifier.removeCheckpointAt(i),
                    ),
                  ),
                );
              },
            ),

            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.download, size: 16),
                    label: const Text('Export CSV'),
                    onPressed: () => _showCsvDialog(valNotifier.exportCsv()),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(
                      Icons.clear_all,
                      size: 16,
                      color: AppColors.error,
                    ),
                    label: const Text(
                      'Clear All',
                      style: TextStyle(color: AppColors.error),
                    ),
                    onPressed: () => valNotifier.clear(),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SensorChip extends StatelessWidget {
  final String name;
  final bool available;

  const _SensorChip({required this.name, required this.available});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: available ? Colors.green.shade50 : Colors.red.shade50,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: available ? Colors.green.shade300 : Colors.red.shade300,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              name,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
            Icon(
              available ? Icons.check_circle : Icons.cancel,
              size: 14,
              color: available ? Colors.green.shade700 : Colors.red.shade700,
            ),
          ],
        ),
      ),
    );
  }
}

class _TelemetryRow extends StatelessWidget {
  final String label;
  final String value;

  const _TelemetryRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
            ),
          ),
        ],
      ),
    );
  }
}

class _PdrStatTile extends StatelessWidget {
  final String label;
  final String value;
  final String subtitle;

  const _PdrStatTile({
    required this.label,
    required this.value,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
          ),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 10, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}

class _MetricStat extends StatelessWidget {
  final String label;
  final String value;

  const _MetricStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 10, color: AppColors.textSecondary),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        ),
      ],
    );
  }
}
