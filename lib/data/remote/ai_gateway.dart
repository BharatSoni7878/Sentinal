import 'package:cloud_functions/cloud_functions.dart';

class AiGateway {
  bool _enabled = false;
  String _functionName = 'assistantReply';

  Future<void> configure({
    required bool enabled,
    required String functionName,
  }) async {
    _enabled = enabled;
    _functionName = functionName.trim().isEmpty ? 'assistantReply' : functionName.trim();
  }

  bool get isEnabled => _enabled;

  Future<Map<String, dynamic>?> health() async {
    if (!_enabled) {
      return <String, dynamic>{
        'ok': false,
        'provider': 'disabled',
        'providerReady': false,
      };
    }
    try {
      final callable = FirebaseFunctions.instance.httpsCallable('assistantHealth');
      final result = await callable.call(<String, dynamic>{});
      final data = result.data;
      if (data is Map) {
        return Map<String, dynamic>.from(data);
      }
      return null;
    } catch (_) {
      return <String, dynamic>{
        'ok': false,
        'provider': 'unknown',
        'providerReady': false,
      };
    }
  }

  Future<String?> askFallback(
    String input, {
    List<Map<String, dynamic>> recentHistory = const <Map<String, dynamic>>[],
    String? userName,
  }) async {
    if (!_enabled || input.trim().isEmpty) return null;
    try {
      final callable = FirebaseFunctions.instance.httpsCallable(_functionName);
      final result = await callable.call(<String, dynamic>{
        'input': input,
        'recentHistory': recentHistory,
        'userName': userName,
      });
      final data = result.data;
      if (data is Map && data['response'] != null) {
        final text = data['response'].toString().trim();
        return text.isEmpty ? null : text;
      }
      if (data is String && data.trim().isNotEmpty) return data.trim();
      return null;
    } catch (_) {
      return null;
    }
  }
}
