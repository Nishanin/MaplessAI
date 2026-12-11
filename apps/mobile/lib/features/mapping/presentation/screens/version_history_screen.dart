import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/state/auth_state.dart';
import '../../../../core/state/spatial_state.dart';
import '../../../../core/widgets/app_scaffold.dart';
import '../../../versioning/domain/version_snapshot.dart';
import '../../../versioning/presentation/widgets/version_diff_dialog.dart';
import '../../../versioning/state/versioning_controller.dart';
import '../../state/mapping_controller.dart';

/// Version History Screen
/// Owner: Nishant (Presentation layer consuming Piyush's versioningProvider)
class VersionHistoryScreen extends ConsumerStatefulWidget {
  const VersionHistoryScreen({super.key});

  @override
  ConsumerState<VersionHistoryScreen> createState() =>
      _VersionHistoryScreenState();
}

class _VersionHistoryScreenState extends ConsumerState<VersionHistoryScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      final buildingId =
          ref.read(spatialStateProvider).selectedBuilding?.id ??
          ref.read(mappingProvider).building?.id ??
          'vit-ce';
      ref.read(versioningProvider.notifier).fetchHistory(buildingId);
    });
  }

  Future<void> _confirmRollback(
    BuildContext context,
    VersionSnapshot item,
    String buildingId,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Rollback to Version ${item.versionNumber}?'),
        content: Text(
          'This will restore the indoor map to snapshot "${item.versionTag}".\n\n'
          'Change Summary: ${item.changeSummary}\n\n'
          'A new sequential version will be published and active indoor map state will be refreshed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Confirm Rollback'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      final messenger = ScaffoldMessenger.of(context);
      final author = ref.read(authProvider).user?.name ?? 'nishant-creator';
      final success = await ref
          .read(versioningProvider.notifier)
          .rollback(buildingId, item.versionNumber, author);

      if (!context.mounted) return;

      messenger.showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'Successfully rolled back to version ${item.versionNumber}. Active map state refreshed.'
                : 'Rollback failed: ${ref.read(versioningProvider).errorMessage ?? "Unknown error"}',
          ),
          backgroundColor: success ? AppColors.success : AppColors.error,
        ),
      );
    }
  }

  Future<void> _compareVersionDiff(
    BuildContext context,
    VersionSnapshot item,
    String buildingId,
    List<VersionSnapshot> history,
  ) async {
    final targetVersion = item.versionNumber;
    final currentIndex = history.indexWhere(
      (h) => h.versionNumber == targetVersion,
    );
    final baseVersion = (currentIndex >= 0 && currentIndex + 1 < history.length)
        ? history[currentIndex + 1].versionNumber
        : (targetVersion > 1 ? targetVersion - 1 : 1);

    final messenger = ScaffoldMessenger.of(context);
    final diff = await ref
        .read(versioningProvider.notifier)
        .compare(buildingId, baseVersion, targetVersion);

    if (!context.mounted) return;

    if (diff != null) {
      VersionDiffDialog.show(context, diff);
    } else {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            ref.read(versioningProvider).errorMessage ??
                'Failed to compute version diff.',
          ),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    VersionSnapshot item,
    String buildingId,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete Version v${item.versionNumber}?'),
        content: Text(
          'This removes ${item.versionTag} from visible version history while keeping audit logs intact.\n\n'
          'Summary: "${item.changeSummary}"',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Delete Version',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      final success = await ref
          .read(versioningProvider.notifier)
          .deleteVersion(buildingId, item.id);
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'Version v${item.versionNumber} removed from history.'
                : 'Delete failed: ${ref.read(versioningProvider).errorMessage ?? "Unknown error"}',
          ),
          backgroundColor: success ? AppColors.success : AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final versionState = ref.watch(versioningProvider);
    final spatialState = ref.watch(spatialStateProvider);
    final mappingState = ref.watch(mappingProvider);

    final buildingId =
        spatialState.selectedBuilding?.id ??
        mappingState.building?.id ??
        'vit-ce';

    return AppScaffold(
      title: 'Map Version History',
      body: Column(
        children: [
          // Banner
          Container(
            padding: const EdgeInsets.all(12),
            color: Colors.blueGrey.shade50,
            child: const Row(
              children: [
                Icon(
                  Icons.inventory_2_outlined,
                  size: 20,
                  color: Colors.blueGrey,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Immutable point-in-time graph snapshots. Supports audit & rollback.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),

          if (versionState.statusMessage != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: AppColors.success.withValues(alpha: 0.1),
              child: Row(
                children: [
                  const Icon(
                    Icons.check_circle_outline,
                    size: 16,
                    color: AppColors.success,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      versionState.statusMessage!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.success,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          if (versionState.errorMessage != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: AppColors.error.withValues(alpha: 0.1),
              child: Row(
                children: [
                  const Icon(
                    Icons.error_outline,
                    size: 16,
                    color: AppColors.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      versionState.errorMessage!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // Snapshots List
          Expanded(
            child: versionState.isLoading
                ? const Center(child: CircularProgressIndicator())
                : versionState.history.isEmpty
                ? const Center(
                    child: Text('No version snapshots recorded yet.'),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: versionState.history.length,
                    itemBuilder: (context, index) {
                      final item = versionState.history[index];
                      final isActiveVersion = index == 0;
                      final canEditVersions =
                          ref.watch(authProvider).user?.role.canCreateOrEditMaps == true;
                      return Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: AppColors.primary,
                            child: Text(
                              'v${item.versionNumber}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  item.versionTag,
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (isActiveVersion)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.success.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: const Text(
                                    'ACTIVE',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: AppColors.success,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          subtitle: Text(
                            '${item.changeSummary}\nBy: ${item.createdBy}',
                          ),
                          isThreeLine: true,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(
                                  Icons.difference_outlined,
                                  color: Colors.blue,
                                ),
                                tooltip: 'Visual Version Diff',
                                onPressed: () => _compareVersionDiff(
                                  context,
                                  item,
                                  buildingId,
                                  versionState.history,
                                ),
                              ),
                              if (canEditVersions) ...[
                                IconButton(
                                  icon: const Icon(
                                    Icons.restore,
                                    color: Colors.orange,
                                  ),
                                  tooltip: 'Rollback to this snapshot',
                                  onPressed: () =>
                                      _confirmRollback(context, item, buildingId),
                                ),
                                IconButton(
                                  icon: Icon(
                                    Icons.delete_outline,
                                    color: isActiveVersion
                                        ? AppColors.textSecondary
                                        : AppColors.error,
                                  ),
                                  tooltip: isActiveVersion
                                      ? 'Active (latest) version cannot be deleted'
                                      : 'Delete version',
                                  onPressed: isActiveVersion
                                      ? null
                                      : () => _confirmDelete(
                                            context,
                                            item,
                                            buildingId,
                                          ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton:
          ref.watch(authProvider).user?.role.canCreateOrEditMaps == true
              ? FloatingActionButton.extended(
                  backgroundColor: AppColors.primary,
                  icon: const Icon(Icons.camera_alt, color: Colors.white),
                  label: const Text(
                    'Create Snapshot',
                    style: TextStyle(color: Colors.white),
                  ),
                  onPressed: () {
                    final author = ref.read(authProvider).user?.name ?? 'Creator';
                    final nodes = spatialState.availableNodes.isNotEmpty
                        ? spatialState.availableNodes
                        : mappingState.nodes;
                    final edges = spatialState.availableEdges.isNotEmpty
                        ? spatialState.availableEdges
                        : mappingState.edges;

                    ref
                        .read(versioningProvider.notifier)
                        .createSnapshot(
                          buildingId,
                          {
                            'nodes': nodes.map((n) => n.toJson()).toList(),
                            'edges': edges.map((e) => e.toJson()).toList(),
                          },
                          'Manual snapshot from app',
                          author,
                        );
                  },
                )
              : null,
    );
  }
}
