import 'package:flutter/material.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../domain/version_diff_model.dart';

/// Visual Version Comparison Dialog
/// Displays categorized node, edge, and semantic metadata differences between two snapshots.
class VersionDiffDialog extends StatelessWidget {
  final VersionDiffModel diff;

  const VersionDiffDialog({super.key, required this.diff});

  static Future<void> show(BuildContext context, VersionDiffModel diff) {
    return showDialog<void>(
      context: context,
      builder: (context) => VersionDiffDialog(diff: diff),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 600,
          maxHeight: MediaQuery.of(context).size.height * 0.8,
        ),
        child: DefaultTabController(
          length: 3,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: const BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.compare_arrows,
                      color: Colors.white,
                      size: 24,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Version Comparison',
                            style: AppTypography.titleMedium.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'Baseline v${diff.baseVersion} → Target v${diff.targetVersion}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),

              // Summary Banner
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm,
                ),
                color: Colors.grey.shade100,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _MetricChip(
                      label:
                          '+${diff.nodesAdded.length + diff.edgesAdded.length + diff.semanticMetadataAdded.length} Added',
                      color: AppColors.success,
                    ),
                    _MetricChip(
                      label:
                          '-${diff.nodesRemoved.length + diff.edgesRemoved.length + diff.semanticMetadataRemoved.length} Removed',
                      color: AppColors.error,
                    ),
                    _MetricChip(
                      label:
                          '~${diff.nodesModified.length + diff.edgesModified.length + diff.semanticMetadataModified.length} Modified',
                      color: Colors.orange,
                    ),
                  ],
                ),
              ),

              // Tab Bar
              const TabBar(
                labelColor: AppColors.primary,
                unselectedLabelColor: AppColors.textSecondary,
                indicatorColor: AppColors.primary,
                tabs: [
                  Tab(icon: Icon(Icons.place, size: 18), text: 'Nodes'),
                  Tab(icon: Icon(Icons.alt_route, size: 18), text: 'Edges'),
                  Tab(icon: Icon(Icons.label, size: 18), text: 'Metadata'),
                ],
              ),

              // Tab Views
              Expanded(
                child: TabBarView(
                  children: [
                    _buildNodesTab(),
                    _buildEdgesTab(),
                    _buildMetadataTab(),
                  ],
                ),
              ),

              // Footer
              Padding(
                padding: const EdgeInsets.all(AppSpacing.sm),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNodesTab() {
    final hasChanges =
        diff.nodesAdded.isNotEmpty ||
        diff.nodesRemoved.isNotEmpty ||
        diff.nodesModified.isNotEmpty;

    if (!hasChanges) {
      return const Center(
        child: Text('No topological node differences detected.'),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.sm),
      children: [
        if (diff.nodesAdded.isNotEmpty) ...[
          const _SectionHeader(title: 'Added Nodes', color: AppColors.success),
          ...diff.nodesAdded.map(
            (n) => ListTile(
              dense: true,
              leading: const Icon(
                Icons.add_circle,
                color: AppColors.success,
                size: 20,
              ),
              title: Text(n['name']?.toString() ?? n['id'].toString()),
              subtitle: Text(
                'ID: ${n['id']} • Category: ${n['category']} • (${n['x']}, ${n['y']})',
              ),
            ),
          ),
        ],
        if (diff.nodesRemoved.isNotEmpty) ...[
          const _SectionHeader(title: 'Removed Nodes', color: AppColors.error),
          ...diff.nodesRemoved.map(
            (n) => ListTile(
              dense: true,
              leading: const Icon(
                Icons.remove_circle,
                color: AppColors.error,
                size: 20,
              ),
              title: Text(n['name']?.toString() ?? n['id'].toString()),
              subtitle: Text('ID: ${n['id']}'),
            ),
          ),
        ],
        if (diff.nodesModified.isNotEmpty) ...[
          const _SectionHeader(title: 'Modified Nodes', color: Colors.orange),
          ...diff.nodesModified.map(
            (m) => ListTile(
              dense: true,
              leading: const Icon(Icons.edit, color: Colors.orange, size: 20),
              title: Text('Node: ${m.id}'),
              subtitle: Text(
                'Before: ${m.before['name'] ?? m.before}\nAfter: ${m.after['name'] ?? m.after}',
                style: const TextStyle(fontSize: 11),
              ),
              isThreeLine: true,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildEdgesTab() {
    final hasChanges =
        diff.edgesAdded.isNotEmpty ||
        diff.edgesRemoved.isNotEmpty ||
        diff.edgesModified.isNotEmpty;

    if (!hasChanges) {
      return const Center(
        child: Text('No topological edge differences detected.'),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.sm),
      children: [
        if (diff.edgesAdded.isNotEmpty) ...[
          const _SectionHeader(
            title: 'Added Connections',
            color: AppColors.success,
          ),
          ...diff.edgesAdded.map(
            (e) => ListTile(
              dense: true,
              leading: const Icon(
                Icons.add,
                color: AppColors.success,
                size: 20,
              ),
              title: Text('${e['startNodeId']} → ${e['endNodeId']}'),
              subtitle: Text(
                'Distance: ${e['distance']}m • Accessible: ${e['accessible']}',
              ),
            ),
          ),
        ],
        if (diff.edgesRemoved.isNotEmpty) ...[
          const _SectionHeader(
            title: 'Removed Connections',
            color: AppColors.error,
          ),
          ...diff.edgesRemoved.map(
            (e) => ListTile(
              dense: true,
              leading: const Icon(
                Icons.remove,
                color: AppColors.error,
                size: 20,
              ),
              title: Text('${e['startNodeId']} → ${e['endNodeId']}'),
            ),
          ),
        ],
        if (diff.edgesModified.isNotEmpty) ...[
          const _SectionHeader(
            title: 'Modified Connections',
            color: Colors.orange,
          ),
          ...diff.edgesModified.map(
            (m) => ListTile(
              dense: true,
              leading: const Icon(
                Icons.change_circle,
                color: Colors.orange,
                size: 20,
              ),
              title: Text('Edge: ${m.id}'),
              subtitle: Text('Changed: ${m.after}'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildMetadataTab() {
    final hasChanges =
        diff.semanticMetadataAdded.isNotEmpty ||
        diff.semanticMetadataRemoved.isNotEmpty ||
        diff.semanticMetadataModified.isNotEmpty;

    if (!hasChanges) {
      return const Center(
        child: Text('No semantic metadata differences detected.'),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.sm),
      children: [
        if (diff.semanticMetadataAdded.isNotEmpty) ...[
          const _SectionHeader(
            title: 'Added Metadata',
            color: AppColors.success,
          ),
          ...diff.semanticMetadataAdded.map(
            (m) => ListTile(
              dense: true,
              leading: const Icon(
                Icons.label,
                color: AppColors.success,
                size: 20,
              ),
              title: Text('Entity: ${m['entityId']} (${m['entityType']})'),
              subtitle: Text(
                'Tags: ${(m['tags'] as List?)?.join(', ') ?? 'none'}',
              ),
            ),
          ),
        ],
        if (diff.semanticMetadataRemoved.isNotEmpty) ...[
          const _SectionHeader(
            title: 'Removed Metadata',
            color: AppColors.error,
          ),
          ...diff.semanticMetadataRemoved.map(
            (m) => ListTile(
              dense: true,
              leading: const Icon(
                Icons.label_off,
                color: AppColors.error,
                size: 20,
              ),
              title: Text('Entity: ${m['entityId']}'),
            ),
          ),
        ],
        if (diff.semanticMetadataModified.isNotEmpty) ...[
          const _SectionHeader(
            title: 'Modified Metadata',
            color: Colors.orange,
          ),
          ...diff.semanticMetadataModified.map(
            (m) => ListTile(
              dense: true,
              leading: const Icon(
                Icons.edit_note,
                color: Colors.orange,
                size: 20,
              ),
              title: Text('Entity: ${m.id}'),
              subtitle: Text('After: ${m.after}'),
            ),
          ),
        ],
      ],
    );
  }
}

class _MetricChip extends StatelessWidget {
  final String label;
  final Color color;

  const _MetricChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final Color color;

  const _SectionHeader({required this.title, required this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4, left: 12),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}
