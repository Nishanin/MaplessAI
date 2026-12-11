import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/models/ai_query_model.dart';
import '../../../core/models/ai_response_model.dart';
import '../domain/semantic_knowledge_graph.dart';
import '../services/http_slm_query_service.dart';
import '../services/slm_query_service.dart';

class ChatMessage {
  final String text;
  final bool isUser;
  final DateTime timestamp;
  final AiResponseModel? response;

  const ChatMessage({
    required this.text,
    required this.isUser,
    required this.timestamp,
    this.response,
  });
}

class AiProviderStatus {
  final String provider;
  final String mode;
  final String? model;
  final bool available;
  final String? code;
  final String? message;

  const AiProviderStatus({
    required this.provider,
    required this.mode,
    this.model,
    required this.available,
    this.code,
    this.message,
  });

  factory AiProviderStatus.fromJson(Map<String, dynamic> json) {
    return AiProviderStatus(
      provider: json['provider']?.toString() ?? 'unknown',
      mode: json['mode']?.toString() ?? 'unavailable',
      model: json['model']?.toString(),
      available: json['available'] == true,
      code: json['code']?.toString(),
      message: json['message']?.toString(),
    );
  }

  bool get isLiveGemini => provider == 'gemini' && available;
  bool get isLiveOllama => (provider == 'ollama' || provider == 'local') && available;
  bool get isDeterministic => provider == 'deterministic' || provider == 'mock';
}

class AiState {
  final bool isLoading;
  final List<ChatMessage> messages;
  final String? errorMessage;
  final AiResponseModel? latestResponse;
  final AiProviderStatus? providerStatus;

  const AiState({
    this.isLoading = false,
    this.messages = const [],
    this.errorMessage,
    this.latestResponse,
    this.providerStatus,
  });

  AiState copyWith({
    bool? isLoading,
    List<ChatMessage>? messages,
    String? errorMessage,
    AiResponseModel? latestResponse,
    AiProviderStatus? providerStatus,
    bool clearLatestResponse = false,
  }) {
    return AiState(
      isLoading: isLoading ?? this.isLoading,
      messages: messages ?? this.messages,
      errorMessage: errorMessage,
      latestResponse: clearLatestResponse
          ? null
          : (latestResponse ?? this.latestResponse),
      providerStatus: providerStatus ?? this.providerStatus,
    );
  }
}

class AiController extends StateNotifier<AiState> {
  final ISlmQueryService _service;

  AiController({ISlmQueryService? service})
    : _service = service ?? HttpSlmQueryService(),
      super(const AiState());

  Future<AiResponseModel?> submitQuery(
    String text,
    String buildingId,
    SemanticKnowledgeGraph knowledgeGraph, {
    String? currentNodeId,
    bool? accessible,
    String? currentFloorId,
  }) async {
    if (text.trim().isEmpty) return null;

    final userMsg = ChatMessage(
      text: text,
      isUser: true,
      timestamp: DateTime.now(),
    );

    state = state.copyWith(
      isLoading: true,
      messages: [...state.messages, userMsg],
      errorMessage: null,
      clearLatestResponse: true,
    );

    try {
      final query = AiQueryModel(
        text: text,
        buildingId: buildingId,
        userContext: UserContextModel(
          currentNodeId: currentNodeId,
          accessible: accessible,
          currentFloorId: currentFloorId,
        ),
      );

      final response = await _service.processQuery(query, knowledgeGraph);

      final botMsg = ChatMessage(
        text: response.responseMessage ?? 'Intent resolved: ${response.intent}',
        isUser: false,
        timestamp: DateTime.now(),
        response: response,
      );

      state = state.copyWith(
        isLoading: false,
        messages: [...state.messages, botMsg],
        latestResponse: response,
      );
      return response;
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
      return null;
    }
  }

  Future<void> loadProviderStatus({bool probe = false}) async {
    final service = _service;
    if (service is! HttpSlmQueryService) {
      state = state.copyWith(
        providerStatus: const AiProviderStatus(
          provider: 'deterministic',
          mode: 'deterministic',
          model: 'LocalRuleEngine',
          available: true,
          message: 'Offline deterministic testing mode active.',
        ),
      );
      return;
    }
    try {
      final raw = await service.fetchProviderStatus(probe: probe);
      state = state.copyWith(providerStatus: AiProviderStatus.fromJson(raw));
    } catch (_) {
      state = state.copyWith(
        providerStatus: const AiProviderStatus(
          provider: 'unknown',
          mode: 'unavailable',
          available: false,
          message: 'Unable to reach AI provider status endpoint.',
        ),
      );
    }
  }

  void clearConversation() {
    state = AiState(providerStatus: state.providerStatus);
  }
}

/// Provider to toggle between live backend SLM service and local rule-based mock
final aiUseMockProvider = StateProvider<bool>((ref) => false);

/// Service provider resolving HttpSlmQueryService (production) or SlmQueryService (offline)
final slmQueryServiceProvider = Provider<ISlmQueryService>((ref) {
  final useMock = ref.watch(aiUseMockProvider);
  if (useMock) {
    return SlmQueryService();
  }
  return HttpSlmQueryService();
});

final aiProvider = StateNotifierProvider<AiController, AiState>((ref) {
  final service = ref.watch(slmQueryServiceProvider);
  return AiController(service: service);
});
