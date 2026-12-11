import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../core/state/spatial_state.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/app_scaffold.dart';

/// Visitor QR Scanner & Shared Map Entry Screen.
/// Supports live camera QR scanning via `mobile_scanner`, camera permission
/// handling, and manual URL / public map ID entry fallback.
class QrScanScreen extends ConsumerStatefulWidget {
  final bool enableCamera;

  const QrScanScreen({
    super.key,
    this.enableCamera = true,
  });

  @override
  ConsumerState<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends ConsumerState<QrScanScreen> {
  final _manualController = TextEditingController();
  MobileScannerController? _scannerController;
  bool _checkingPermission = true;
  bool _hasCameraPermission = false;
  bool _isResolving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    final isFlutterTest =
        !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
    if (!widget.enableCamera || isFlutterTest) {
      if (mounted) {
        setState(() {
          _checkingPermission = false;
          _hasCameraPermission = false;
        });
      }
      return;
    }

    try {
      final status = await Permission.camera.request();
      final granted = status.isGranted;
      if (!mounted) return;
      if (granted) {
        _scannerController = MobileScannerController(
          detectionSpeed: DetectionSpeed.noDuplicates,
        );
      }
      setState(() {
        _checkingPermission = false;
        _hasCameraPermission = granted;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _checkingPermission = false;
        _hasCameraPermission = false;
      });
    }
  }

  @override
  void dispose() {
    _manualController.dispose();
    _scannerController?.dispose();
    super.dispose();
  }

  Future<void> _handleRawQrInput(String rawInput) async {
    if (_isResolving) return;
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _errorMessage = 'Please scan a QR code or enter a MapLess link.';
      });
      return;
    }

    setState(() {
      _isResolving = true;
      _errorMessage = null;
    });

    final ok =
        await ref.read(spatialStateProvider.notifier).loadPublicMap(trimmed);
    if (!mounted) return;

    if (ok) {
      setState(() => _isResolving = false);
      Navigator.pushReplacementNamed(context, AppRouter.navigation);
    } else {
      final err = ref.read(spatialStateProvider).errorMessage ??
          'Unable to open shared map.';
      setState(() {
        _isResolving = false;
        _errorMessage = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Scan Map QR',
      body: SingleChildScrollView(
        padding: AppSpacing.screenPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Camera Scanner Card
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.qr_code_scanner, color: AppColors.primary),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: Text(
                          'Point Camera at Building QR Code',
                          style: AppTypography.titleSmall.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  if (_checkingPermission)
                    const SizedBox(
                      height: 200,
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_hasCameraPermission && _scannerController != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                      child: SizedBox(
                        height: 240,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            MobileScanner(
                              controller: _scannerController!,
                              onDetect: (capture) {
                                if (_isResolving) return;
                                for (final barcode in capture.barcodes) {
                                  final value = barcode.rawValue;
                                  if (value != null && value.trim().isNotEmpty) {
                                    _handleRawQrInput(value);
                                    break;
                                  }
                                }
                              },
                            ),
                            if (_isResolving)
                              Container(
                                color: Colors.black54,
                                child: const Center(
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: AppColors.grey100,
                        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        children: [
                          const Icon(
                            Icons.videocam_off_outlined,
                            size: 36,
                            color: AppColors.textMuted,
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            'Camera access is unavailable or denied. You can paste a MapLess QR link or map code below.',
                            style: AppTypography.bodySmall.copyWith(
                              color: AppColors.textSecondary,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          if (widget.enableCamera) ...[
                            const SizedBox(height: AppSpacing.sm),
                            OutlinedButton.icon(
                              onPressed: _initCamera,
                              icon: const Icon(Icons.refresh, size: 16),
                              label: const Text('Retry Camera Permission'),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),

            if (_errorMessage != null) ...[
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.errorSubtle,
                  borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                  border: Border.all(
                    color: AppColors.error.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.error_outline,
                      color: AppColors.error,
                      size: 20,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: AppTypography.bodySmall.copyWith(
                          color: AppColors.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: AppSpacing.md),

            // Manual QR URL / Map Code Fallback
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Or Enter Map URL / Code',
                    style: AppTypography.titleSmall.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Paste a link such as http://10.215.58.176:3000/map/map-xxxx or enter the public map ID.',
                    style: AppTypography.bodySmall.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  TextField(
                    controller: _manualController,
                    enabled: !_isResolving,
                    decoration: const InputDecoration(
                      hintText: 'http://10.215.58.176:3000/map/...',
                      prefixIcon: Icon(Icons.link, size: 20),
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: _handleRawQrInput,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  AppButton(
                    label: _isResolving ? 'Loading Shared Map...' : 'Open Shared Map',
                    icon: Icons.map_outlined,
                    isFullWidth: true,
                    onPressed: _isResolving
                        ? null
                        : () => _handleRawQrInput(_manualController.text),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
