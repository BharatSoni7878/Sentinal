class InteractionModel {
  const InteractionModel({
    required this.id,
    required this.input,
    required this.response,
    required this.intent,
    required this.actionResult,
    required this.confidence,
    required this.createdAtMs,
  });

  final String id;
  final String input;
  final String response;
  final String intent;
  final String actionResult;
  final double confidence;
  final int createdAtMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'input': input,
        'response': response,
        'intent': intent,
        'actionResult': actionResult,
        'confidence': confidence,
        'createdAtMs': createdAtMs,
      };

  factory InteractionModel.fromJson(Map<String, dynamic> json) => InteractionModel(
        id: (json['id'] ?? '') as String,
        input: (json['input'] ?? '') as String,
        response: (json['response'] ?? '') as String,
        intent: (json['intent'] ?? '') as String,
        actionResult: (json['actionResult'] ?? '') as String,
        confidence: ((json['confidence'] ?? 0.0) as num).toDouble(),
        createdAtMs: (json['createdAtMs'] ?? 0) as int,
      );
}
