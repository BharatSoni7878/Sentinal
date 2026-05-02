import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'ai_service.dart';
import 'provider_selector.dart';

class AiRouter {
  AiRouter(this._aiService);

  final AiService _aiService;
  final ProviderSelector _selector = const ProviderSelector();
  final Map<AiProvider, DateTime> _cooldowns = <AiProvider, DateTime>{};
  static const Duration _throttleCooldown = Duration(minutes: 2);

  Future<String> getResponse(String input) async {
    final prompt = input.trim();
    if (prompt.isEmpty) return AiService.unavailableMessage;

    final forced = (dotenv.env['AI_PROVIDER'] ?? 'auto').toLowerCase().trim();
    if (forced.isNotEmpty && forced != 'auto') {
      final provider = _selector.parse(forced);
      if (_isCoolingDown(provider)) return AiService.unavailableMessage;
      if (!_aiService.hasProviderKey(provider)) return AiService.unavailableMessage;
      final response = await _aiService.requestFromProvider(provider, prompt);
      if (_aiService.isThrottledResponse(response)) {
        _cooldowns[provider] = DateTime.now().add(_throttleCooldown);
        return AiService.unavailableMessage;
      }
      return _isUsable(response) ? response : AiService.unavailableMessage;
    }

    final preferredOrder = _aiService.getAutoProviderOrder();
    if (kDebugMode &&
        preferredOrder.every((AiProvider p) => !_aiService.hasProviderKey(p))) {
      debugPrint(
        '[AiRouter] No API keys in dotenv / dart-define for order '
        '$preferredOrder — cannot call OpenAI, Groq, OpenRouter, or Gemini.',
      );
    }
    for (final provider in preferredOrder) {
      if (_isCoolingDown(provider)) continue;
      if (!_aiService.hasProviderKey(provider)) continue;
      final response = await _aiService.requestFromProvider(provider, prompt);
      if (_aiService.isThrottledResponse(response)) {
        _cooldowns[provider] = DateTime.now().add(_throttleCooldown);
        continue;
      }
      if (_isUsable(response)) return response;
    }
    return AiService.unavailableMessage;
  }

  bool _isUsable(String text) =>
      text.trim().isNotEmpty &&
      text.trim().toLowerCase() != AiService.unavailableMessage.toLowerCase();

  bool _isCoolingDown(AiProvider provider) {
    final until = _cooldowns[provider];
    if (until == null) return false;
    if (DateTime.now().isAfter(until)) {
      _cooldowns.remove(provider);
      return false;
    }
    return true;
  }
}
