import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';

class MemoryService {
  static const String _userNameKey = 'assistant_user_name';
  static const String _recentMessagesKey = 'assistant_recent_user_messages';
  static const String _conversationHistoryKey = 'assistant_conversation_history';
  static const String _conversationContextKey = 'assistant_conversation_context';
  static const String _preferencesKey = 'assistant_user_preferences';
  static const String _commandCountPrefix = 'assistant_cmd_count_';
  static const int _maxRecentMessages = 10;
  static const int _maxConversationItems = 200;
  static const int _maxContextItems = 5;

  SharedPreferences? _prefs;

  Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  Future<void> saveUserName(String name) async {
    await init();
    await _prefs!.setString(_userNameKey, name);
  }

  Future<String?> getUserName() async {
    await init();
    final name = _prefs!.getString(_userNameKey);
    if (name == null || name.trim().isEmpty) return null;
    return name;
  }

  Future<void> addRecentUserMessage(String message) async {
    await init();
    final text = message.trim();
    if (text.isEmpty) return;

    final items = _prefs!.getStringList(_recentMessagesKey) ?? <String>[];
    items.add(text);
    if (items.length > _maxRecentMessages) {
      items.removeRange(0, items.length - _maxRecentMessages);
    }
    await _prefs!.setStringList(_recentMessagesKey, items);
  }

  Future<List<String>> getRecentUserMessages() async {
    await init();
    return _prefs!.getStringList(_recentMessagesKey) ?? <String>[];
  }

  Future<void> addConversationTurn({
    required String userInput,
    required String assistantResponse,
  }) async {
    await init();
    final input = userInput.trim();
    final response = assistantResponse.trim();
    if (input.isEmpty && response.isEmpty) return;

    final items = _prefs!.getStringList(_conversationHistoryKey) ?? <String>[];
    items.add(
      jsonEncode(<String, dynamic>{
        'userInput': input,
        'assistantResponse': response,
        'createdAtMs': DateTime.now().millisecondsSinceEpoch,
      }),
    );
    if (items.length > _maxConversationItems) {
      items.removeRange(0, items.length - _maxConversationItems);
    }
    await _prefs!.setStringList(_conversationHistoryKey, items);
  }

  Future<void> addConversationMessage({
    required String role,
    required String content,
  }) async {
    await init();
    final normalizedRole = role.trim().toLowerCase();
    if (normalizedRole != 'user' && normalizedRole != 'assistant') return;
    final text = content.trim();
    if (text.isEmpty) return;

    final items = _prefs!.getStringList(_conversationContextKey) ?? <String>[];
    items.add(
      jsonEncode(<String, dynamic>{
        'role': normalizedRole,
        'content': text,
        'createdAtMs': DateTime.now().millisecondsSinceEpoch,
      }),
    );
    if (items.length > _maxContextItems) {
      items.removeRange(0, items.length - _maxContextItems);
    }
    await _prefs!.setStringList(_conversationContextKey, items);
  }

  Future<List<Map<String, String>>> getRecentContextMessages({int limit = 5}) async {
    await init();
    final items = _prefs!.getStringList(_conversationContextKey) ?? <String>[];
    final parsed = <Map<String, String>>[];
    for (final raw in items) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map<String, dynamic>) continue;
        final role = (decoded['role'] ?? '').toString().trim().toLowerCase();
        final content = (decoded['content'] ?? '').toString().trim();
        if ((role == 'user' || role == 'assistant') && content.isNotEmpty) {
          parsed.add(<String, String>{'role': role, 'content': content});
        }
      } catch (_) {
        // Ignore malformed entry.
      }
    }
    if (parsed.length <= limit) return parsed;
    return parsed.sublist(parsed.length - limit);
  }

  Future<List<Map<String, dynamic>>> getConversationHistory({
    int limit = 100,
  }) async {
    await init();
    final items = _prefs!.getStringList(_conversationHistoryKey) ?? <String>[];
    final parsed = <Map<String, dynamic>>[];
    for (final raw in items.reversed.take(limit)) {
      try {
        final json = jsonDecode(raw);
        if (json is Map<String, dynamic>) {
          parsed.add(json);
        }
      } catch (_) {
        // Ignore malformed legacy entry.
      }
    }
    return parsed;
  }

  Future<void> setPreference(String key, String value) async {
    await init();
    await _prefs!.setString('$_preferencesKey.$key', value);
  }

  Future<String?> getPreference(String key) async {
    await init();
    return _prefs!.getString('$_preferencesKey.$key');
  }

  Future<void> incrementCommandUsage(String commandId) async {
    await init();
    final fullKey = '$_commandCountPrefix$commandId';
    final current = _prefs!.getInt(fullKey) ?? 0;
    await _prefs!.setInt(fullKey, current + 1);
  }

  Future<int> getCommandUsage(String commandId) async {
    await init();
    return _prefs!.getInt('$_commandCountPrefix$commandId') ?? 0;
  }

  Future<Map<String, int>> getTopCommandUsage({int limit = 10}) async {
    await init();
    final keys = _prefs!.getKeys();
    final entries = <MapEntry<String, int>>[];
    for (final key in keys) {
      if (!key.startsWith(_commandCountPrefix)) continue;
      final commandId = key.substring(_commandCountPrefix.length);
      final count = _prefs!.getInt(key) ?? 0;
      entries.add(MapEntry<String, int>(commandId, count));
    }
    entries.sort((a, b) => b.value.compareTo(a.value));
    return Map<String, int>.fromEntries(entries.take(limit));
  }
}
