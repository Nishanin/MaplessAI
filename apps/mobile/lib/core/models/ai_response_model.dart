/// Entity extracted by SLM
class AiEntityModel {
  final String type;
  final String value;

  const AiEntityModel({required this.type, required this.value});

  factory AiEntityModel.fromJson(Map<String, dynamic> json) {
    return AiEntityModel(
      type: json['type'] as String,
      value: json['value'] as String,
    );
  }

  Map<String, dynamic> toJson() {
    return {'type': type, 'value': value};
  }
}

/// AiResponse domain model matching contracts/ai-response.schema.json
class AiResponseModel {
  final String intent;
  final List<AiEntityModel> entities;
  final Map<String, dynamic> constraints;
  final String? targetNodeId;
  final double confidence;
  final String? responseMessage;
  final Map<String, dynamic>? navigationRequest;

  const AiResponseModel({
    required this.intent,
    required this.entities,
    required this.constraints,
    this.targetNodeId,
    required this.confidence,
    this.responseMessage,
    this.navigationRequest,
  });

  factory AiResponseModel.fromJson(Map<String, dynamic> json) {
    return AiResponseModel(
      intent: json['intent'] as String,
      entities:
          (json['entities'] as List<dynamic>?)
              ?.map(
                (e) =>
                    AiEntityModel.fromJson(Map<String, dynamic>.from(e as Map)),
              )
              .toList() ??
          const [],
      constraints: json['constraints'] != null
          ? Map<String, dynamic>.from(json['constraints'] as Map)
          : const {},
      targetNodeId: json['targetNodeId'] as String?,
      confidence: (json['confidence'] as num).toDouble(),
      responseMessage: json['responseMessage'] as String?,
      navigationRequest: json['navigationRequest'] != null
          ? Map<String, dynamic>.from(json['navigationRequest'] as Map)
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'intent': intent,
      'entities': entities.map((e) => e.toJson()).toList(),
      'constraints': constraints,
      if (targetNodeId != null) 'targetNodeId': targetNodeId,
      'confidence': confidence,
      if (responseMessage != null) 'responseMessage': responseMessage,
      if (navigationRequest != null) 'navigationRequest': navigationRequest,
    };
  }
}
