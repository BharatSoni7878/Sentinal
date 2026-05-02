import 'dart:async' show TimeoutException;
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;

import '../core/ai_env.dart';
import 'provider_selector.dart';

class AiService {
  AiService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  final ProviderSelector _selector = const ProviderSelector();

  static const String _defaultSystemPrompt =
      'You are Sentinal, a helpful voice assistant. Keep answers short, natural, conversational, and practical. Prefer 1-3 short sentences.';
  static const String unavailableMessage = 'AI service not available';
  static const String throttledMessage = '__THROTTLED__';
  static const Duration _httpTimeout = Duration(seconds: 30);

  Future<String> getAIResponse(String input) async {
    final prompt = input.trim();
    if (prompt.isEmpty) return unavailableMessage;
    try {
      // Optional: backend proxy — minimal setup uses the four API keys only ([kDefaultAutoProviderOrder]).
      final proxy = _firstNonEmpty(<String?>[
        const String.fromEnvironment('AI_PROXY_URL', defaultValue: ''),
        dotenv.env['AI_PROXY_URL'],
      ]);
      if (proxy.isNotEmpty) {
        return await _viaProxy(proxy, prompt);
      }
      return await _viaProvider(prompt);
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('[AiService] getAIResponse error: $e\n$st');
      }
      return unavailableMessage;
    }
  }

  void _logHttpFailure(String label, http.Response response) {
    if (!kDebugMode) return;
    final body = response.body;
    final snippet = body.length > 240 ? '${body.substring(0, 240)}…' : body;
    debugPrint('[AiService] $label HTTP ${response.statusCode} $snippet');
  }

  Future<http.Response> _post(
    Uri url, {
    required Map<String, String> headers,
    required String body,
    required String label,
  }) async {
    try {
      return await _client.post(url, headers: headers, body: body).timeout(_httpTimeout);
    } on TimeoutException {
      if (kDebugMode) {
        debugPrint('[AiService] $label timed out after $_httpTimeout');
      }
      return http.Response('{"error":"timeout"}', 408);
    }
  }

  Future<String> _viaProxy(String proxyUrl, String input) async {
    final response = await _post(
      Uri.parse(proxyUrl),
      headers: <String, String>{'Content-Type': 'application/json'},
      body: jsonEncode(<String, dynamic>{
        'input': input,
        'systemPrompt': _defaultSystemPrompt,
      }),
      label: 'proxy',
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return unavailableMessage;
    }
    final data = jsonDecode(response.body);
    final text = (data is Map ? data['response'] : null)?.toString() ?? '';
    return _cleanResponse(text);
  }

  Future<String> _viaProvider(String input) async {
    final rawProvider = (dotenv.env['AI_PROVIDER'] ?? 'auto').toLowerCase().trim();
    final providerOrder = _resolveProviderOrder(rawProvider);
    for (final provider in providerOrder) {
      final response = await _tryProvider(provider, input);
      if (_isUsableResponse(response)) {
        return response;
      }
    }
    return unavailableMessage;
  }

  List<AiProvider> _resolveProviderOrder(String rawProvider) {
    if (rawProvider != 'auto') {
      return <AiProvider>[_selector.parse(rawProvider)];
    }
    final envOrder = dotenv.env['AI_PROVIDER_ORDER']?.trim() ?? '';
    if (envOrder.isNotEmpty) {
      final parsed = envOrder
          .split(',')
          .map((e) => _selector.parse(e.trim()))
          .toList();
      if (parsed.isNotEmpty) return parsed;
    }
    return List<AiProvider>.from(kDefaultAutoProviderOrder);
  }

  Future<String> _tryProvider(AiProvider provider, String input) async {
    final model = _resolveModel(provider);
    switch (provider) {
      case AiProvider.openai:
        final key = _resolveApiKey(provider);
        if (key.isEmpty) return '';
        return _openAi(input, key, model);
      case AiProvider.gemini:
        final key = _resolveApiKey(provider);
        if (key.isEmpty) return '';
        return _gemini(input, key, model);
      case AiProvider.groq:
        final key = _resolveApiKey(provider);
        if (key.isEmpty) return '';
        return _groq(input, key, model);
      case AiProvider.openrouter:
        final key = _resolveApiKey(provider);
        if (key.isEmpty) return '';
        return _openRouter(input, key, model);
    }
  }

  bool hasProviderKey(AiProvider provider) => _resolveApiKey(provider).isNotEmpty;

  Future<String> requestFromProvider(AiProvider provider, String input) =>
      _tryProvider(provider, input);

  bool isThrottledResponse(String response) => response.trim() == throttledMessage;

  /// Provider order when `AI_PROVIDER=auto` (shared with [AiRouter]).
  List<AiProvider> getAutoProviderOrder() => _resolveProviderOrder('auto');

  String _firstNonEmpty(List<String?> candidates) {
    for (final raw in candidates) {
      final v = raw?.trim() ?? '';
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  String _resolveApiKey(AiProvider provider) {
    // Optional single key for all providers (advanced); usually use per-provider keys only.
    final generic = _firstNonEmpty(<String?>[
      const String.fromEnvironment('AI_API_KEY', defaultValue: ''),
      dotenv.env['AI_API_KEY'],
    ]);
    switch (provider) {
      case AiProvider.openai:
        return _firstNonEmpty(<String?>[
          const String.fromEnvironment('OPENAI_API_KEY', defaultValue: ''),
          const String.fromEnvironment('OPENAI_KEY', defaultValue: ''),
          dotenv.env['OPENAI_API_KEY'],
          dotenv.env['OPENAI_KEY'],
          generic,
        ]);
      case AiProvider.gemini:
        return _firstNonEmpty(<String?>[
          const String.fromEnvironment('GEMINI_API_KEY', defaultValue: ''),
          const String.fromEnvironment('GEMINI_KEY', defaultValue: ''),
          dotenv.env['GEMINI_API_KEY'],
          dotenv.env['GEMINI_KEY'],
          generic,
        ]);
      case AiProvider.groq:
        return _firstNonEmpty(<String?>[
          const String.fromEnvironment('GROQ_API_KEY', defaultValue: ''),
          const String.fromEnvironment('GROQ_KEY', defaultValue: ''),
          dotenv.env['GROQ_API_KEY'],
          dotenv.env['GROQ_KEY'],
          generic,
        ]);
      case AiProvider.openrouter:
        return _firstNonEmpty(<String?>[
          const String.fromEnvironment('OPENROUTER_API_KEY', defaultValue: ''),
          const String.fromEnvironment('OPEN_ROUTER_API_KEY', defaultValue: ''),
          const String.fromEnvironment('OPENROUTER_KEY', defaultValue: ''),
          dotenv.env['OPENROUTER_API_KEY'],
          dotenv.env['OPEN_ROUTER_API_KEY'],
          dotenv.env['OPENROUTER_KEY'],
          generic,
        ]);
    }
  }

  String? _resolveModel(AiProvider provider) {
    final generic = dotenv.env['AI_MODEL']?.trim();
    switch (provider) {
      case AiProvider.openai:
        return dotenv.env['OPENAI_MODEL']?.trim().isNotEmpty == true
            ? dotenv.env['OPENAI_MODEL']!.trim()
            : generic;
      case AiProvider.gemini:
        return dotenv.env['GEMINI_MODEL']?.trim().isNotEmpty == true
            ? dotenv.env['GEMINI_MODEL']!.trim()
            : generic;
      case AiProvider.groq:
        return dotenv.env['GROQ_MODEL']?.trim().isNotEmpty == true
            ? dotenv.env['GROQ_MODEL']!.trim()
            : generic;
      case AiProvider.openrouter:
        return dotenv.env['OPENROUTER_MODEL']?.trim().isNotEmpty == true
            ? dotenv.env['OPENROUTER_MODEL']!.trim()
            : generic;
    }
  }

  bool _isUsableResponse(String text) {
    final value = text.trim().toLowerCase();
    return value.isNotEmpty && value != unavailableMessage.toLowerCase();
  }

  Future<String> _openAi(String input, String key, String? model) async {
    final response = await _post(
      Uri.parse('https://api.openai.com/v1/chat/completions'),
      headers: <String, String>{
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $key',
      },
      body: jsonEncode(<String, dynamic>{
        'model': (model == null || model.isEmpty) ? 'gpt-4o-mini' : model,
        'temperature': 0.4,
        'max_tokens': 180,
        'messages': <Map<String, String>>[
          <String, String>{'role': 'system', 'content': _defaultSystemPrompt},
          <String, String>{'role': 'user', 'content': input},
        ],
      }),
      label: 'OpenAI',
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _logHttpFailure('OpenAI', response);
      if (response.statusCode == 429) return throttledMessage;
      return unavailableMessage;
    }
    final data = jsonDecode(response.body);
    final text = data['choices']?[0]?['message']?['content']?.toString() ?? '';
    return _cleanResponse(text);
  }

  Future<String> _gemini(String input, String key, String? model) async {
    return _geminiRequest(input, key, model, allowModelFallback: true);
  }

  Future<String> _geminiRequest(
    String input,
    String key,
    String? model, {
    required bool allowModelFallback,
  }) async {
    final resolvedModel = (model == null || model.isEmpty) ? 'gemini-1.5-flash' : model;
    final url =
        'https://generativelanguage.googleapis.com/v1beta/models/$resolvedModel:generateContent?key=$key';
    final response = await _post(
      Uri.parse(url),
      headers: <String, String>{'Content-Type': 'application/json'},
      body: jsonEncode(<String, dynamic>{
        'generationConfig': <String, dynamic>{
          'temperature': 0.4,
          'maxOutputTokens': 180,
        },
        'contents': <Map<String, dynamic>>[
          <String, dynamic>{
            'role': 'user',
            'parts': <Map<String, String>>[
              <String, String>{'text': '$_defaultSystemPrompt\n\nUser: $input'},
            ],
          },
        ],
      }),
      label: 'Gemini',
    );
    if (response.statusCode == 404 &&
        allowModelFallback &&
        resolvedModel != 'gemini-1.5-flash') {
      if (kDebugMode) {
        debugPrint(
          '[AiService] Gemini model "$resolvedModel" unavailable (404), retrying gemini-1.5-flash',
        );
      }
      return _geminiRequest(input, key, 'gemini-1.5-flash', allowModelFallback: false);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _logHttpFailure('Gemini', response);
      if (response.statusCode == 429) return throttledMessage;
      return unavailableMessage;
    }
    final data = jsonDecode(response.body);
    final text = data['candidates']?[0]?['content']?['parts']?[0]?['text']?.toString() ?? '';
    return _cleanResponse(text);
  }

  Future<String> _groq(String input, String key, String? model) async {
    final response = await _post(
      Uri.parse('https://api.groq.com/openai/v1/chat/completions'),
      headers: <String, String>{
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $key',
      },
      body: jsonEncode(<String, dynamic>{
        'model': (model == null || model.isEmpty) ? 'llama-3.1-8b-instant' : model,
        'temperature': 0.4,
        'max_tokens': 180,
        'messages': <Map<String, String>>[
          <String, String>{'role': 'system', 'content': _defaultSystemPrompt},
          <String, String>{'role': 'user', 'content': input},
        ],
      }),
      label: 'Groq',
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _logHttpFailure('Groq', response);
      if (response.statusCode == 429) return throttledMessage;
      return unavailableMessage;
    }
    final data = jsonDecode(response.body);
    final text = data['choices']?[0]?['message']?['content']?.toString() ?? '';
    return _cleanResponse(text);
  }

  Future<String> _openRouter(String input, String key, String? model) async {
    final response = await _post(
      Uri.parse('https://openrouter.ai/api/v1/chat/completions'),
      headers: <String, String>{
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $key',
      },
      body: jsonEncode(<String, dynamic>{
        'model': (model == null || model.isEmpty) ? 'openai/gpt-4o-mini' : model,
        'temperature': 0.4,
        'max_tokens': 180,
        'messages': <Map<String, String>>[
          <String, String>{'role': 'system', 'content': _defaultSystemPrompt},
          <String, String>{'role': 'user', 'content': input},
        ],
      }),
      label: 'OpenRouter',
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _logHttpFailure('OpenRouter', response);
      if (response.statusCode == 429) return throttledMessage;
      return unavailableMessage;
    }
    final data = jsonDecode(response.body);
    final text = data['choices']?[0]?['message']?['content']?.toString() ?? '';
    return _cleanResponse(text);
  }

  String _cleanResponse(String raw) {
    var cleaned = raw
        .replaceAll('```', '')
        .replaceAll(RegExp(r'[*_`#>]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) {
      cleaned = unavailableMessage;
    }
    if (cleaned.length > 300) {
      cleaned = '${cleaned.substring(0, 300).trim()}...';
    }
    return cleaned;
  }
}
