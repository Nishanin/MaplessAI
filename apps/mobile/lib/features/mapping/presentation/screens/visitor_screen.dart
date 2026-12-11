import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/models/node_model.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../core/state/spatial_state.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/app_scaffold.dart';
import '../../../navigation/state/navigation_controller.dart';

/// Dedicated Visitor Exploration & Route Selection Screen
/// Owner: Nishant (Phase 2 — Application Routing, Phase 5 — Cross-Floor Search)
class VisitorScreen extends ConsumerStatefulWidget {
  const VisitorScreen({super.key});

  @override
  ConsumerState<VisitorScreen> createState() => _VisitorScreenState();
}

class _VisitorScreenState extends ConsumerState<VisitorScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedCategory = 'all';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spatialState = ref.watch(spatialStateProvider);
    final spatialNotifier = ref.read(spatialStateProvider.notifier);

    final building = spatialState.selectedBuilding;
    final floor = spatialState.selectedFloor;
    final nodes = spatialState.availableNodes;
    final allBuildingNodes = spatialState.effectiveBuildingNodes;
    final currentLocation = spatialState.selectedCurrentLocation;
    final destination = spatialState.selectedDestination;

    final categories = <String>{
      'all',
      ...allBuildingNodes.map((n) => n.category.toLowerCase()),
    }.toList();

    final filteredDestinations = allBuildingNodes.where((n) {
      if (_selectedCategory != 'all' &&
          n.category.toLowerCase() != _selectedCategory) {
        return false;
      }
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.trim().toLowerCase();
      final floorName = spatialState.floorById(n.floorId)?.name.toLowerCase() ?? '';
      return n.name.toLowerCase().contains(q) ||
          n.category.toLowerCase().contains(q) ||
          floorName.contains(q);
    }).toList();

    final validFloorId = spatialState.availableFloors.any((f) => f.id == floor?.id)
        ? floor?.id
        : (spatialState.availableFloors.isNotEmpty ? spatialState.availableFloors.first.id : null);

    final validCurrentLocationId = nodes.any((n) => n.id == currentLocation?.id)
        ? currentLocation?.id
        : null;

    final validDestinationId = nodes.any((n) => n.id == destination?.id)
        ? destination?.id
        : null;

    return AppScaffold(
      title: 'Visitor Exploration',
      body: SingleChildScrollView(
        padding: AppSpacing.screenPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Current Building & Floor Summary Card
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Active Campus Location',
                        style: AppTypography.labelSmall.copyWith(color: AppColors.textMuted),
                      ),
                      TextButton.icon(
                        onPressed: () => Navigator.pushNamed(context, AppRouter.buildings),
                        icon: const Icon(Icons.swap_horiz, size: 16),
                        label: const Text('Switch Building'),
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    building?.name ?? 'No Building Selected',
                    style: AppTypography.titleLarge.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    building?.address ?? 'Select a campus building to begin indoor exploration.',
                    style: AppTypography.bodySmall.copyWith(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // Floor Selector Dropdown
                  if (spatialState.availableFloors.isNotEmpty)
                    Row(
                      children: [
                        const Icon(Icons.layers, size: 20, color: AppColors.primary),
                        const SizedBox(width: AppSpacing.sm),
                        const Text('Floor: ', style: TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: DropdownButton<String>(
                            isExpanded: true,
                            value: validFloorId,
                            items: spatialState.availableFloors.map((f) {
                              return DropdownMenuItem(
                                value: f.id,
                                child: Text(f.name),
                              );
                            }).toList(),
                            onChanged: (id) {
                              if (id != null) {
                                final selected = spatialState.availableFloors
                                    .firstWhere((f) => f.id == id);
                                spatialNotifier.selectFloor(selected);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            // Route Points Selector Card
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Wayfinding Points',
                        style: AppTypography.titleMedium.copyWith(fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        tooltip: 'Swap start and destination',
                        icon: const Icon(Icons.swap_vert, color: AppColors.primary),
                        onPressed: spatialNotifier.swapLocations,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),

                  // Current Location Selector
                  Row(
                    children: [
                      const Icon(Icons.my_location, color: Colors.green, size: 20),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: DropdownButton<String>(
                          isExpanded: true,
                          hint: const Text('Select Current Location'),
                          value: validCurrentLocationId,
                          items: nodes.map((n) {
                            return DropdownMenuItem(
                              value: n.id,
                              child: Text('${n.name} (${n.category})'),
                            );
                          }).toList(),
                          onChanged: spatialNotifier.setCurrentLocationById,
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: AppSpacing.md),

                  // Destination Selector
                  Row(
                    children: [
                      const Icon(Icons.location_on, color: Colors.red, size: 20),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: DropdownButton<String>(
                          isExpanded: true,
                          hint: const Text('Select Destination'),
                          value: validDestinationId,
                          items: nodes.map((n) {
                            return DropdownMenuItem(
                              value: n.id,
                              child: Text('${n.name} (${n.category})'),
                            );
                          }).toList(),
                          onChanged: spatialNotifier.setDestinationById,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            // Cross-Floor Destination Search & Category Filter
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Search Destinations (All Floors)',
                    style: AppTypography.titleMedium.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: 'Search rooms, exits, labs, floors...',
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
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                      ),
                    ),
                    onChanged: (v) => setState(() => _searchQuery = v),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  if (categories.length > 1)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: categories.map((cat) {
                          final selected = _selectedCategory == cat;
                          return Padding(
                            padding: const EdgeInsets.only(right: AppSpacing.xs),
                            child: ChoiceChip(
                              label: Text(cat == 'all' ? 'All' : cat),
                              selected: selected,
                              onSelected: (_) => setState(() => _selectedCategory = cat),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  const SizedBox(height: AppSpacing.sm),
                  if (allBuildingNodes.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                      child: Text(
                        'No indoor locations available for this building yet.',
                        style: AppTypography.bodySmall.copyWith(color: AppColors.textMuted),
                      ),
                    )
                  else if (filteredDestinations.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'No destinations match your search.',
                              style: AppTypography.bodySmall.copyWith(color: AppColors.textMuted),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              _searchController.clear();
                              setState(() {
                                _searchQuery = '';
                                _selectedCategory = 'all';
                              });
                            },
                            child: const Text('Clear'),
                          ),
                        ],
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 200),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: filteredDestinations.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, idx) {
                          final node = filteredDestinations[idx];
                          final floorName =
                              spatialState.floorById(node.floorId)?.name ?? node.floorId;
                          final isSelectedDest = destination?.id == node.id;
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              isSelectedDest ? Icons.check_circle : Icons.place_outlined,
                              color: isSelectedDest ? AppColors.primary : AppColors.textSecondary,
                            ),
                            title: Text(
                              node.name,
                              style: TextStyle(
                                fontWeight: isSelectedDest ? FontWeight.bold : FontWeight.w500,
                              ),
                            ),
                            subtitle: Text('${node.category} • $floorName'),
                            trailing: Icon(
                              node.accessible ? Icons.accessible : Icons.not_accessible,
                              size: 16,
                              color: node.accessible ? AppColors.primary : AppColors.textMuted,
                            ),
                            onTap: () => _selectDestinationNode(node),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            // Selected Destination Preview Card
            if (destination != null) ...[
              AppCard(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.flag, color: AppColors.primary, size: 18),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            'Selected Destination: ${destination.name}',
                            style: AppTypography.titleSmall.copyWith(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${destination.category} • ${spatialState.floorById(destination.floorId)?.name ?? destination.floorId} • ${destination.accessible ? "Accessible" : "Non-accessible"}',
                      style: AppTypography.bodySmall.copyWith(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    AppButton(
                      label: 'Navigate to ${destination.name}',
                      icon: Icons.directions,
                      isFullWidth: true,
                      onPressed: () {
                        _navigateToDestination(destination);
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],

            // Quick POI Suggestions
            if (nodes.isNotEmpty) ...[
              Text(
                'Quick Destinations on this floor',
                style: AppTypography.titleSmall.copyWith(
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: nodes.map((n) {
                  final isTarget = destination?.id == n.id;
                  return ActionChip(
                    avatar: Icon(
                      n.category == 'entrance'
                          ? Icons.door_front_door
                          : n.category == 'elevator'
                              ? Icons.elevator
                              : n.category == 'stairs'
                                  ? Icons.stairs
                                  : Icons.place,
                      size: 16,
                      color: isTarget ? Colors.white : AppColors.primary,
                    ),
                    label: Text(n.name),
                    backgroundColor: isTarget ? AppColors.primary : AppColors.surface,
                    labelStyle: TextStyle(
                      color: isTarget ? Colors.white : AppColors.textPrimary,
                      fontSize: 12,
                    ),
                    onPressed: () => spatialNotifier.setDestination(n),
                  );
                }).toList(),
              ),
              const SizedBox(height: AppSpacing.lg),
            ],

            // Action Buttons
            AppButton(
              label: 'Get Turn-by-Turn Directions',
              icon: Icons.alt_route,
              isFullWidth: true,
              onPressed: () => Navigator.pushNamed(context, AppRouter.navigation),
            ),
            const SizedBox(height: AppSpacing.sm),
            AppButton(
              label: 'Open Interactive 2D Map',
              icon: Icons.map,
              variant: AppButtonVariant.outlined,
              isFullWidth: true,
              onPressed: () => Navigator.pushNamed(context, AppRouter.map),
            ),
            const SizedBox(height: AppSpacing.sm),
            AppButton(
              label: 'Ask AI Campus Assistant',
              icon: Icons.smart_toy_outlined,
              variant: AppButtonVariant.text,
              isFullWidth: true,
              onPressed: () => Navigator.pushNamed(context, AppRouter.aiAssistant),
            ),
          ],
        ),
      ),
    );
  }

  void _selectDestinationNode(NodeModel node) {
    final spatialNotifier = ref.read(spatialStateProvider.notifier);
    spatialNotifier.setDestination(node);
    ref.read(navigationProvider.notifier).setDestinationNode(node.id);
  }

  void _navigateToDestination(NodeModel destination) {
    final spatialState = ref.read(spatialStateProvider);
    _selectDestinationNode(destination);
    final startId = spatialState.selectedCurrentLocation?.id;
    final buildingId = spatialState.selectedBuilding?.id;
    final graph = spatialState.buildSpatialGraph();
    if (startId != null && buildingId != null && graph.isNotEmpty) {
      final nav = ref.read(navigationProvider.notifier);
      nav.setStartNode(startId);
      nav.setDestinationNode(destination.id);
      nav.calculateRoute(graph, buildingId);
    }
    Navigator.pushNamed(context, AppRouter.navigation);
  }
}
