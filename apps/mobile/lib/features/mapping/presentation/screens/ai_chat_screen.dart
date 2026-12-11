import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/routing/app_router.dart';
import '../../../../core/state/spatial_state.dart';
import '../../../../core/widgets/app_scaffold.dart';
import '../../../ai/domain/semantic_knowledge_graph.dart';
import '../../../ai/state/ai_controller.dart';
import '../../../navigation/domain/spatial_graph.dart';
import '../../../navigation/state/navigation_controller.dart';
import '../../state/mapping_controller.dart';

/// Conversational SLM Navigation Screen
/// Owner: Nishant (Presentation layer consuming Surabhi's aiProvider)
class AiChatScreen extends ConsumerStatefulWidget {
  const AiChatScreen({super.key});

  @override
  ConsumerState<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends ConsumerState<AiChatScreen> {
  final TextEditingController _textController = TextEditingController();
  String? _selectedBuildingId;
  String? _selectedFloorId;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      final isFlutterTest = !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
      if (!isFlutterTest) {
        ref.read(aiProvider.notifier).loadProviderStatus();
        final spatial = ref.read(spatialStateProvider);
        if (spatial.availableBuildings.isEmpty && !spatial.isLoading) {
          ref.read(spatialStateProvider.notifier).loadBuildingsFromBackend();
        }
      }
    });
  }

  SemanticKnowledgeGraph _buildKnowledgeGraph() {
    final mappingState = ref.read(mappingProvider);
    final kg = SemanticKnowledgeGraph();
    for (final meta in mappingState.metadata) {
      kg.addMetadata(meta);
    }
    return kg;
  }

  void _sendMessage() {
    final text = _textController.text.trim();
    if (text.isEmpty) return;

    final mappingState = ref.read(mappingProvider);
    final spatialState = ref.read(spatialStateProvider);
    final availableBuildings = spatialState.availableBuildings;
    final buildingId = (_selectedBuildingId != null &&
            availableBuildings.any((b) => b.id == _selectedBuildingId))
        ? _selectedBuildingId
        : (spatialState.selectedBuilding?.id ?? mappingState.building?.id);

    if (buildingId == null || buildingId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a published building before asking the AI assistant.'),
        ),
      );
      return;
    }

    _textController.clear();
    final kg = _buildKnowledgeGraph();

    final availableFloorIds = spatialState.availableFloors.map((f) => f.id).toSet();
    final rawFloorId = _selectedFloorId ?? spatialState.selectedFloor?.id;
    final effectiveFloorId = (rawFloorId != null &&
            rawFloorId.isNotEmpty &&
            availableFloorIds.contains(rawFloorId))
        ? rawFloorId
        : null;

    final currentNodeId =
        spatialState.selectedCurrentLocation?.id ??
        mappingState.visitorCurrentNodeId;

    ref.read(aiProvider.notifier).submitQuery(
          text,
          buildingId,
          kg,
          currentNodeId: currentNodeId,
          currentFloorId: effectiveFloorId,
        );
  }

  void _handleNavigateToDestination(String targetNodeId) {
    final spatialState = ref.read(spatialStateProvider);
    final mappingState = ref.read(mappingProvider);
    final buildingId =
        _selectedBuildingId ??
        spatialState.selectedBuilding?.id ??
        mappingState.building?.id ??
        '';

    final allNodes = spatialState.effectiveBuildingNodes.isNotEmpty
        ? spatialState.effectiveBuildingNodes
        : mappingState.nodes;

    final allEdges = spatialState.effectiveBuildingEdges.isNotEmpty
        ? spatialState.effectiveBuildingEdges
        : mappingState.edges;

    final targetNode = allNodes.where((n) => n.id == targetNodeId).firstOrNull;
    if (targetNode == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            "Destination node '$targetNodeId' is not present in the active map.",
          ),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    final navNotifier = ref.read(navigationProvider.notifier);
    final spatialNotifier = ref.read(spatialStateProvider.notifier);

    // Pass validated destination identifier to navigation controller
    navNotifier.setDestinationNode(targetNodeId);
    spatialNotifier.setDestination(targetNode);

    final startNodeId =
        spatialState.selectedCurrentLocation?.id ??
        mappingState.visitorCurrentNodeId;

    if (startNodeId != null) {
      navNotifier.setStartNode(startNodeId);
      final graph = SpatialGraph.fromNodesAndEdges(allNodes, allEdges);
      navNotifier.calculateRoute(graph, buildingId);
    }

    Navigator.of(context).pushNamed(AppRouter.navigation);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final aiState = ref.watch(aiProvider);
    final spatialState = ref.watch(spatialStateProvider);
    final mappingState = ref.watch(mappingProvider);

    final allNodes = spatialState.effectiveBuildingNodes.isNotEmpty
        ? spatialState.effectiveBuildingNodes
        : mappingState.nodes;

    return AppScaffold(
      title: 'MapLess AI Assistant',
      body: Column(
        children: [
          // Honest Provider Status & Security Banner
          Builder(
            builder: (context) {
              final pStatus = aiState.providerStatus;
              final Color bgColor;
              final Color iconColor;
              final IconData iconData;
              final String labelText;

              if (pStatus == null) {
                bgColor = Colors.amber.shade50;
                iconColor = Colors.amber;
                iconData = Icons.security;
                labelText =
                    'Queries are parsed via SLM into validated structured operations (No direct SQL).';
              } else if (!pStatus.available) {
                bgColor = AppColors.error.withValues(alpha: 0.1);
                iconColor = AppColors.error;
                iconData = Icons.cloud_off_outlined;
                labelText =
                    'Provider unavailable (${pStatus.provider}): ${pStatus.message ?? "Check backend configuration."}';
              } else if (pStatus.isLiveGemini) {
                bgColor = Colors.green.shade50;
                iconColor = AppColors.success;
                iconData = Icons.auto_awesome;
                labelText =
                    'Live Gemini (${pStatus.model ?? "gemini"}) • Validated structured operations (No direct SQL).';
              } else if (pStatus.isLiveOllama) {
                bgColor = Colors.blue.shade50;
                iconColor = AppColors.primary;
                iconData = Icons.memory;
                labelText =
                    'Live Ollama (${pStatus.model ?? "local"}) • Validated structured operations (No direct SQL).';
              } else {
                bgColor = Colors.amber.shade50;
                iconColor = Colors.amber.shade800;
                iconData = Icons.science_outlined;
                labelText =
                    'Deterministic testing mode (no live LLM) • Validated structured operations (No direct SQL).';
              }

              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                color: bgColor,
                child: Row(
                  children: [
                    Icon(iconData, size: 16, color: iconColor),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        labelText,
                        style: const TextStyle(fontSize: 11, color: Colors.black87),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),

          // Building & Floor Context Selector
          Builder(
            builder: (context) {
              final buildings = spatialState.availableBuildings;
              final floors = spatialState.availableFloors;
              final buildingIds = buildings.map((b) => b.id).toSet();
              final activeBuildingId = (_selectedBuildingId != null &&
                      buildingIds.contains(_selectedBuildingId))
                  ? _selectedBuildingId
                  : (spatialState.selectedBuilding != null &&
                          buildingIds.contains(spatialState.selectedBuilding!.id)
                      ? spatialState.selectedBuilding!.id
                      : (buildings.isNotEmpty ? buildings.first.id : null));

              final floorIds = floors.map((f) => f.id).toSet();
              final activeFloorId = (_selectedFloorId == '')
                  ? ''
                  : (_selectedFloorId != null && floorIds.contains(_selectedFloorId))
                      ? _selectedFloorId
                      : (spatialState.selectedFloor != null &&
                              floorIds.contains(spatialState.selectedFloor!.id)
                          ? spatialState.selectedFloor!.id
                          : '');

              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(bottom: BorderSide(color: AppColors.border)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (spatialState.isLoading && buildings.isEmpty)
                      const Row(
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Loading published buildings...',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      )
                    else if (spatialState.errorMessage != null && buildings.isEmpty)
                      Row(
                        children: [
                          const Icon(Icons.cloud_off_outlined, size: 16, color: AppColors.error),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Unable to load buildings: ${spatialState.errorMessage}',
                              style: const TextStyle(fontSize: 12, color: AppColors.error),
                            ),
                          ),
                          TextButton(
                            onPressed: () => ref
                                .read(spatialStateProvider.notifier)
                                .loadBuildingsFromBackend(),
                            child: const Text('Retry'),
                          ),
                        ],
                      )
                    else if (buildings.isEmpty)
                      Row(
                        children: [
                          const Icon(Icons.apartment_outlined, size: 16, color: AppColors.textMuted),
                          const SizedBox(width: 6),
                          const Expanded(
                            child: Text(
                              'No published buildings available yet.',
                              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                            ),
                          ),
                          TextButton(
                            onPressed: () => ref
                                .read(spatialStateProvider.notifier)
                                .loadBuildingsFromBackend(),
                            child: const Text('Refresh'),
                          ),
                        ],
                      )
                    else ...[
                      DropdownButtonFormField<String>(
                        initialValue: activeBuildingId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Building',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          border: OutlineInputBorder(),
                        ),
                        items: buildings
                            .map(
                              (b) => DropdownMenuItem(
                                value: b.id,
                                child: Text(b.name, overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                        onChanged: (val) {
                          if (val == null) return;
                          final picked = buildings.where((b) => b.id == val).firstOrNull;
                          setState(() {
                            _selectedBuildingId = val;
                            _selectedFloorId = null; // Clear stale floor on building change
                          });
                          if (picked != null) {
                            ref.read(spatialStateProvider.notifier).selectBuildingAsync(picked);
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue: activeFloorId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Floor',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('All Floors (Building-Wide)', overflow: TextOverflow.ellipsis),
                          ),
                          ...floors.map(
                            (f) => DropdownMenuItem(
                              value: f.id,
                              child: Text(
                                '${f.name} (Level ${f.floorNumber})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                        onChanged: (val) {
                          setState(() => _selectedFloorId = val);
                          if (val != null && val.isNotEmpty) {
                            final pickedFloor = floors.where((f) => f.id == val).firstOrNull;
                            if (pickedFloor != null) {
                              ref.read(spatialStateProvider.notifier).selectFloor(pickedFloor);
                            }
                          }
                        },
                      ),
                    ],
                  ],
                ),
              );
            },
          ),

          if (aiState.errorMessage != null)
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
                      'AI service error: ${aiState.errorMessage}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // Chat Messages List
          Expanded(
            child: aiState.messages.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24.0),
                      child: Text(
                        'Ask for directions or room details:\n'
                        '• "Where is the nearest computer lab?"\n'
                        '• "Show me the emergency exit"\n'
                        '• "Take me to the library"',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppColors.textMuted,
                          height: 1.5,
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: aiState.messages.length,
                    itemBuilder: (context, index) {
                      final msg = aiState.messages[index];
                      final targetId = msg.response?.targetNodeId;
                      final matchingNode = targetId != null
                          ? allNodes.where((n) => n.id == targetId).firstOrNull
                          : null;

                      return _ChatBubble(
                        message: msg,
                        isNodeValid: matchingNode != null,
                        nodeLabel: matchingNode?.name,
                        onNavigate: _handleNavigateToDestination,
                      );
                    },
                  ),
          ),

          if (aiState.isLoading)
            const Padding(
              padding: EdgeInsets.all(8.0),
              child: CircularProgressIndicator(),
            ),

          // Input Bar
          Container(
            padding: const EdgeInsets.all(8),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _textController,
                    decoration: const InputDecoration(
                      hintText: 'Type your navigation request...',
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onSubmitted: (_) => _sendMessage(),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.send, color: AppColors.primary),
                  onPressed: _sendMessage,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatBubble extends StatelessWidget {
  final ChatMessage message;
  final ValueChanged<String>? onNavigate;
  final bool isNodeValid;
  final String? nodeLabel;

  const _ChatBubble({
    required this.message,
    this.onNavigate,
    this.isNodeValid = false,
    this.nodeLabel,
  });

  @override
  Widget build(BuildContext context) {
    final response = message.response;
    final targetNodeId = response?.targetNodeId;

    return Align(
      alignment: message.isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: message.isUser ? AppColors.primary : Colors.grey.shade200,
          borderRadius: BorderRadius.circular(16),
        ),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.8,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              message.text,
              style: TextStyle(
                color: message.isUser ? Colors.white : AppColors.textPrimary,
                fontSize: 14,
              ),
            ),
            if (response != null) ...[
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black12,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'Intent: ${response.intent} (${(response.confidence * 100).round()}%)',
                      style: const TextStyle(
                        fontSize: 10,
                        color: Colors.black54,
                      ),
                    ),
                  ),
                ],
              ),
              if (targetNodeId != null) ...[
                const SizedBox(height: 8),
                if (isNodeValid)
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    icon: const Icon(Icons.directions, size: 16),
                    label: Text('Navigate to ${nodeLabel ?? targetNodeId}'),
                    onPressed: () => onNavigate?.call(targetNodeId),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.error.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'Target node "$targetNodeId" not on active floor.',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.error,
                      ),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
