import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/models/building_model.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../core/state/auth_state.dart';
import '../../../../core/state/spatial_state.dart';
import '../../state/creator_controller.dart';
import '../widgets/qr_share_sheet.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/app_scaffold.dart';
import '../../../../core/widgets/app_status_chip.dart';

/// Campus Buildings Directory Screen
/// Owner: Nishant (Phase 2 — Application Routing)
class BuildingsScreen extends ConsumerStatefulWidget {
  const BuildingsScreen({super.key});

  @override
  ConsumerState<BuildingsScreen> createState() => _BuildingsScreenState();
}

class _BuildingsScreenState extends ConsumerState<BuildingsScreen> {
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      final isFlutterTest = !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
      if (!isFlutterTest && mounted) {
        final spatial = ref.read(spatialStateProvider);
        if (!spatial.isBackendSource && !spatial.isLoading) {
          ref.read(spatialStateProvider.notifier).loadBuildingsFromBackend(selectFirstIfEmpty: false);
        }
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _selectAndOpen(BuildingModel building, String route) async {
    final spatialNotifier = ref.read(spatialStateProvider.notifier);
    final spatial = ref.read(spatialStateProvider);
    if (spatial.isBackendSource) {
      await spatialNotifier.selectBuildingAsync(building);
    } else {
      spatialNotifier.selectBuilding(building);
    }
    if (mounted) {
      Navigator.pushNamed(context, route);
    }
  }

  Future<void> _confirmUnpublish(BuildingModel building) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unpublish Map?'),
        content: Text(
          'Unpublishing "${building.name}" will immediately hide it from Visitors '
          'and revoke any active QR share link. Version snapshots remain preserved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.warning,
              foregroundColor: Colors.white,
            ),
            child: const Text('Unpublish'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await ref
        .read(creatorProvider.notifier)
        .unpublishBuilding(building.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Unpublished "${building.name}"'
              : (ref.read(creatorProvider).errorMessage ?? 'Unpublish failed'),
        ),
      ),
    );
  }

  Future<void> _confirmArchiveBuilding(BuildingModel building) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Archive Building?'),
        content: Text(
          'Archiving "${building.name}" hides it from active Creator & Visitor '
          'directories and revokes any public QR code, while preserving underlying '
          'map data and version history for audit.',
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
            child: const Text('Archive Building'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok =
        await ref.read(creatorProvider.notifier).deleteBuilding(building.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Archived "${building.name}"'
              : (ref.read(creatorProvider).errorMessage ?? 'Archive failed'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final spatialState = ref.watch(spatialStateProvider);
    final spatialNotifier = ref.read(spatialStateProvider.notifier);
    final authState = ref.watch(authProvider);
    final creatorState = ref.watch(creatorProvider);
    final isCreator = authState.isCreatorWorkspace;

    final filteredBuildings = spatialState.availableBuildings.where((b) {
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return b.name.toLowerCase().contains(q) ||
          b.category.toLowerCase().contains(q) ||
          b.address.toLowerCase().contains(q);
    }).toList();

    return AppScaffold(
      title: 'Campus Buildings',
      actions: [
        IconButton(
          tooltip: 'Scan Map QR',
          icon: const Icon(Icons.qr_code_scanner),
          onPressed: () => Navigator.pushNamed(context, AppRouter.scanQr),
        ),
      ],
      body: Column(
        children: [
          // Search & Filter Header
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.sm,
            ),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search buildings, facilities...',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
              ),
              onChanged: (val) => setState(() => _searchQuery = val),
            ),
          ),

          // Active Building Status Banner
          if (spatialState.isLoading)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 4),
              child: Text(
                'Loading buildings from server...',
                style: AppTypography.bodySmall.copyWith(color: AppColors.textMuted),
              ),
            ),

          if (spatialState.isOfflineFixture)
            Container(
              margin: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.xs),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                border: Border.all(color: Colors.amber.shade300),
              ),
              child: Row(
                children: [
                  Icon(Icons.offline_bolt_outlined, size: 16, color: Colors.amber.shade900),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      'Offline fixture mode (${spatialState.dataSource})',
                      style: AppTypography.bodySmall.copyWith(color: Colors.amber.shade900),
                    ),
                  ),
                  TextButton(
                    onPressed: () => spatialNotifier.loadBuildingsFromBackend(),
                    child: const Text('Sync Server'),
                  ),
                ],
              ),
            ),

          if (spatialState.selectedBuilding != null)
            Container(
              margin: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.xs,
              ),
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: AppColors.primarySubtle,
                borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                border: Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle, color: AppColors.primary, size: 18),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'Active: ${spatialState.selectedBuilding!.name}',
                      style: AppTypography.labelMedium.copyWith(
                        color: AppColors.primary,
                        fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => Navigator.pushNamed(context, AppRouter.buildingOverview),
                    icon: const Icon(Icons.layers_outlined, size: 16),
                    label: const Text('View Floors'),
                  ),
                ],
              ),
            ),

          // Buildings List
          Expanded(
            child: spatialState.errorMessage != null && spatialState.availableBuildings.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.cloud_off, size: 48, color: AppColors.error),
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            'Backend Unavailable',
                            style: AppTypography.titleMedium.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            spatialState.errorMessage!,
                            style: AppTypography.bodySmall.copyWith(color: AppColors.textSecondary),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: AppSpacing.md),
                          AppButton(
                            label: 'Retry',
                            icon: Icons.refresh,
                            onPressed: () => spatialNotifier.loadBuildingsFromBackend(),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          AppButton(
                            label: 'Use Offline Demo Map',
                            variant: AppButtonVariant.outlined,
                            onPressed: () => spatialNotifier.loadFixtureFallback(),
                          ),
                        ],
                      ),
                    ),
                  )
                : spatialState.availableBuildings.isEmpty && !spatialState.isLoading
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.lg),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.apartment_outlined, size: 48, color: AppColors.textMuted),
                              const SizedBox(height: AppSpacing.sm),
                              Text(
                                'No Published Buildings Yet',
                                style: AppTypography.titleMedium.copyWith(fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                'Ask a Creator to publish an indoor map or refresh from the server.',
                                style: AppTypography.bodySmall.copyWith(color: AppColors.textSecondary),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: AppSpacing.md),
                              AppButton(
                                label: 'Refresh Buildings',
                                icon: Icons.refresh,
                                onPressed: () => spatialNotifier.loadBuildingsFromBackend(),
                              ),
                            ],
                          ),
                        ),
                      )
                    : filteredBuildings.isEmpty
                        ? Center(
                            child: Text(
                              'No buildings match "$_searchQuery"',
                              style: AppTypography.bodyMedium.copyWith(color: AppColors.textMuted),
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: () => spatialNotifier.loadBuildingsFromBackend(),
                            child: ListView.separated(
                              padding: const EdgeInsets.all(AppSpacing.md),
                              itemCount: filteredBuildings.length,
                              separatorBuilder: (_, index) => const SizedBox(height: AppSpacing.sm),
                              itemBuilder: (context, index) {
                                final building = filteredBuildings[index];
                                final isSelected = spatialState.selectedBuilding?.id == building.id;

                                return _BuildingCard(
                                  building: building,
                                  isSelected: isSelected,
                                  isCreator: isCreator,
                                  isBusy: creatorState.isLoading,
                                  onSelect: () => _selectAndOpen(building, AppRouter.buildingOverview),
                                  onOpenOverview: () => _selectAndOpen(building, AppRouter.buildingOverview),
                                  onOpenMap: () => _selectAndOpen(building, AppRouter.map),
                                  onOpenVisitor: () => _selectAndOpen(building, AppRouter.visitor),
                                  onShareQr: building.isPublished
                                      ? () => QrShareSheet.show(context, building: building)
                                      : null,
                                  onUnpublish: building.isPublished
                                      ? () => _confirmUnpublish(building)
                                      : null,
                                  onDeleteBuilding: () => _confirmArchiveBuilding(building),
                                );
                              },
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}

class _BuildingCard extends StatelessWidget {
  final BuildingModel building;
  final bool isSelected;
  final bool isCreator;
  final bool isBusy;
  final VoidCallback onSelect;
  final VoidCallback onOpenOverview;
  final VoidCallback onOpenMap;
  final VoidCallback onOpenVisitor;
  final VoidCallback? onShareQr;
  final VoidCallback? onUnpublish;
  final VoidCallback? onDeleteBuilding;

  const _BuildingCard({
    required this.building,
    required this.isSelected,
    this.isCreator = false,
    this.isBusy = false,
    required this.onSelect,
    required this.onOpenOverview,
    required this.onOpenMap,
    required this.onOpenVisitor,
    this.onShareQr,
    this.onUnpublish,
    this.onDeleteBuilding,
  });

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: onSelect,
      variant: AppCardVariant.outlined,
      borderColor: isSelected ? AppColors.primary : AppColors.border,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isSelected ? AppColors.primary : AppColors.secondarySubtle,
                  borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                ),
                child: Icon(
                  Icons.apartment,
                  color: isSelected ? Colors.white : AppColors.secondary,
                  size: 24,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            building.name,
                            style: AppTypography.titleMedium.copyWith(
                              fontWeight: FontWeight.bold,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        if (isSelected)
                          const AppStatusChip(
                            label: 'SELECTED',
                            status: AppStatusType.active,
                            isCompact: true,
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      building.address,
                      style: AppTypography.bodySmall.copyWith(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Row(
                      children: [
                        AppStatusChip(
                          label: building.category.toUpperCase(),
                          status: AppStatusType.info,
                          isCompact: true,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        AppStatusChip(
                          label: building.isPublished ? 'PUBLISHED' : 'DRAFT',
                          status: building.isPublished
                              ? AppStatusType.active
                              : AppStatusType.warning,
                          isCompact: true,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            '${building.metadata['floors'] ?? 1} Floors Mapped',
                            style: AppTypography.labelSmall.copyWith(color: AppColors.textMuted),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: onOpenOverview,
                  icon: const Icon(Icons.layers_outlined, size: 16),
                  label: const Text('Floors'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    textStyle: AppTypography.labelSmall,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: onOpenMap,
                  icon: const Icon(Icons.map_outlined, size: 16),
                  label: const Text('Map'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    textStyle: AppTypography.labelSmall,
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: onOpenVisitor,
                  icon: const Icon(Icons.directions_walk, size: 16),
                  label: const Text('Visitor Mode'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    textStyle: AppTypography.labelSmall,
                  ),
                ),
                if (isCreator && onShareQr != null)
                  OutlinedButton.icon(
                    onPressed: isBusy ? null : onShareQr,
                    icon: const Icon(Icons.qr_code_2, size: 16),
                    label: const Text('Share QR'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      textStyle: AppTypography.labelSmall,
                    ),
                  ),
                if (isCreator && onUnpublish != null)
                  OutlinedButton.icon(
                    onPressed: isBusy ? null : onUnpublish,
                    icon: const Icon(Icons.visibility_off_outlined, size: 16),
                    label: const Text('Unpublish'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.warning,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      textStyle: AppTypography.labelSmall,
                    ),
                  ),
                if (isCreator && onDeleteBuilding != null)
                  OutlinedButton.icon(
                    onPressed: isBusy ? null : onDeleteBuilding,
                    icon: const Icon(Icons.archive_outlined, size: 16),
                    label: const Text('Archive'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.error,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      textStyle: AppTypography.labelSmall,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
