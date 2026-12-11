import '../../../../core/constants/api_constants.dart';
import '../../../../core/models/ai_query_model.dart';
import '../../../../core/models/ai_response_model.dart';
import '../../../../core/networking/api_client.dart';
import '../../../../core/networking/api_endpoints.dart';
import '../domain/semantic_knowledge_graph.dart';
import 'slm_query_service.dart';

/// Real HTTP-based AI / SLM Query Service.
/// Communicates with Surabhi's backend endpoint: POST /api/v1/ai/query.
///
/// Converts user natural-language queries into validated structured graph queries,
/// candidate node IDs, and NavigationRequest handoff objects.
///
/// CRITICAL BOUNDARY:
/// This service does NOT calculate routes, coordinates, distances, or waypoints.
/// Routing is exclusively deferred to Pratik's spatial pathfinding engine.
class HttpSlmQueryService implements ISlmQueryService {
  final ApiClient _apiClient;
  final String _baseUrl;

  HttpSlmQueryService({ApiClient? apiClient, String? baseUrl})
    : _apiClient = apiClient ?? ApiClient(),
      _baseUrl = baseUrl ?? ApiConstants.defaultBaseUrl;

  @override
  Future<AiResponseModel> processQuery(
    AiQueryModel query,
    SemanticKnowledgeGraph knowledgeGraph,
  ) async {
    final endpoint = ApiEndpoints.aiQuery(_baseUrl);
    final responseMap = await _apiClient.post(endpoint, query.toJson());
    return AiResponseModel.fromJson(responseMap);
  }

  /// Fetches safe diagnostic status for the active backend SLM provider.
  Future<Map<String, dynamic>> fetchProviderStatus({bool probe = false}) async {
    final endpoint = '${ApiEndpoints.aiStatus(_baseUrl)}${probe ? '?probe=true' : ''}';
    return _apiClient.get(endpoint);
  }
}
