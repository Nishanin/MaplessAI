import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/models/building_model.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_status_chip.dart';
import '../../domain/creator_mapping_repository.dart';
import '../../state/creator_controller.dart';

/// Modal bottom sheet for generating, viewing, copying, exporting, regenerating,
/// and revoking a local-network QR code for a published MapLess building.
class QrShareSheet extends ConsumerStatefulWidget {
  final BuildingModel building;
  final String? floorId;

  const QrShareSheet({
    super.key,
    required this.building,
    this.floorId,
  });

  static Future<void> show(
    BuildContext context, {
    required BuildingModel building,
    String? floorId,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => QrShareSheet(building: building, floorId: floorId),
    );
  }

  @override
  ConsumerState<QrShareSheet> createState() => _QrShareSheetState();
}

class _QrShareSheetState extends ConsumerState<QrShareSheet> {
  final GlobalKey _qrKey = GlobalKey();
  BuildingQrInfo? _qrInfo;
  bool _isBusy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadOrGenerateQr);
  }

  @override
  void didUpdateWidget(covariant QrShareSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.building.id != widget.building.id ||
        oldWidget.building.isPublished != widget.building.isPublished ||
        oldWidget.floorId != widget.floorId) {
      _qrInfo = null;
      _error = null;
      Future.microtask(_loadOrGenerateQr);
    }
  }

  Future<void> _loadOrGenerateQr({bool regenerate = false}) async {
    if (!widget.building.isPublished) {
      setState(() {
        _error = 'Publish this map first before generating a public QR code.';
      });
      return;
    }

    setState(() {
      _isBusy = true;
      _error = null;
    });

    final info = await ref.read(creatorProvider.notifier).generateBuildingQr(
          widget.building.id,
          floorId: widget.floorId,
          regenerate: regenerate,
        );

    if (!mounted) return;
    setState(() {
      _isBusy = false;
      if (info != null) {
        _qrInfo = info;
      } else {
        _error = ref.read(creatorProvider).errorMessage ??
            'Could not generate QR code for this building.';
      }
    });
  }

  Future<void> _copyShareUrl() async {
    final url = _qrInfo?.shareUrl;
    if (url == null || url.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Map share URL copied to clipboard')),
    );
  }

  Future<void> _saveQrImage() async {
    final info = _qrInfo;
    if (info == null) return;
    try {
      final boundary =
          _qrKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        throw StateError('QR preview is not ready yet.');
      }
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('Could not encode QR image.');
      }
      final bytes = byteData.buffer.asUint8List();
      final outFile = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}mapless_qr_${info.publicMapId}.png',
      );
      await outFile.writeAsBytes(bytes, flush: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved QR PNG: ${outFile.path}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not export QR PNG: $e')),
      );
    }
  }

  Future<void> _confirmAndRevoke() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke QR Code?'),
        content: Text(
          'Visitors scanning the current QR code for "${widget.building.name}" '
          'will no longer be able to open the map until you generate a new QR code.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('Revoke QR'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _isBusy = true;
      _error = null;
    });
    final ok = await ref
        .read(creatorProvider.notifier)
        .revokeBuildingQr(widget.building.id);
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      if (ok) {
        _qrInfo = null;
        _error = 'QR sharing has been revoked for this building.';
      } else {
        _error = ref.read(creatorProvider).errorMessage ??
            'Failed to revoke QR code.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md + bottomInset,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.qr_code_2, color: AppColors.primary),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      'Share Map QR • ${widget.building.name}',
                      style: AppTypography.titleMedium.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  AppStatusChip(
                    label: widget.building.isPublished ? 'PUBLISHED' : 'DRAFT',
                    status: widget.building.isPublished
                        ? AppStatusType.active
                        : AppStatusType.warning,
                    isCompact: true,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              if (_isBusy)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null) ...[
                Container(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: AppColors.warningSubtle,
                    borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                    border: Border.all(
                      color: AppColors.warning.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _error!,
                        style: AppTypography.bodySmall.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                      if (widget.building.isPublished) ...[
                        const SizedBox(height: AppSpacing.sm),
                        AppButton(
                          label: 'Generate QR Code',
                          icon: Icons.qr_code_2,
                          onPressed: () => _loadOrGenerateQr(),
                        ),
                      ],
                    ],
                  ),
                ),
              ] else if (_qrInfo != null) ...[
                Center(
                  child: RepaintBoundary(
                    key: _qrKey,
                    child: Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: QrImageView(
                        data: _qrInfo!.shareUrl,
                        version: QrVersions.auto,
                        size: 200,
                        backgroundColor: Colors.white,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: AppColors.grey100,
                    borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: SelectableText(
                    _qrInfo!.shareUrl,
                    style: AppTypography.labelSmall.copyWith(
                      color: AppColors.textPrimary,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _isBusy ? null : _copyShareUrl,
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('Copy URL'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _isBusy ? null : _saveQrImage,
                      icon: const Icon(Icons.download_outlined, size: 16),
                      label: const Text('Save QR'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _isBusy
                          ? null
                          : () => _loadOrGenerateQr(regenerate: true),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Regenerate'),
                    ),
                    TextButton.icon(
                      onPressed: _isBusy ? null : _confirmAndRevoke,
                      icon: const Icon(
                        Icons.link_off,
                        size: 16,
                        color: AppColors.error,
                      ),
                      label: const Text(
                        'Revoke QR',
                        style: TextStyle(color: AppColors.error),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
