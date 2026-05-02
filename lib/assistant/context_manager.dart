class ContextManager {
  ContextManager({this.maxMessages = 5});

  final int maxMessages;
  final List<Map<String, String>> _conversation = <Map<String, String>>[];

  List<Map<String, String>> get messages => List<Map<String, String>>.unmodifiable(_conversation);

  void seed(List<Map<String, String>> items) {
    _conversation
      ..clear()
      ..addAll(items.where(_isValidMessage));
    _trim();
  }

  void addUserMessage(String text) {
    _add('user', text);
  }

  void addAssistantMessage(String text) {
    _add('assistant', text);
  }

  List<Map<String, String>> recentMessages({int? limit}) {
    final take = limit ?? maxMessages;
    if (_conversation.length <= take) return List<Map<String, String>>.from(_conversation);
    return _conversation.sublist(_conversation.length - take);
  }

  void _add(String role, String content) {
    final normalized = content.trim();
    if (normalized.isEmpty) return;
    _conversation.add(<String, String>{
      'role': role,
      'content': normalized,
    });
    _trim();
  }

  void _trim() {
    if (_conversation.length > maxMessages) {
      _conversation.removeRange(0, _conversation.length - maxMessages);
    }
  }

  bool _isValidMessage(Map<String, String> item) {
    final role = (item['role'] ?? '').trim().toLowerCase();
    final content = (item['content'] ?? '').trim();
    return (role == 'user' || role == 'assistant') && content.isNotEmpty;
  }
}
