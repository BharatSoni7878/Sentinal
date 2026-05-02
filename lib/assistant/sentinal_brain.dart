class SentinalDecision {
  const SentinalDecision({
    required this.action,
    required this.response,
  });

  final String action;
  final String response;

  Map<String, String> toJson() => <String, String>{
        'action': action,
        'response': response,
      };
}

class SentinalBrain {
  SentinalDecision process(String input) {
    final normalized = _normalize(input);
    if (normalized.isEmpty) {
      return const SentinalDecision(
        action: 'none',
        response: 'I did not catch that. Please repeat.',
      );
    }

    if (normalized.contains('hello') || normalized.contains('hi')) {
      return const SentinalDecision(
        action: 'greeting',
        response: 'Hello! I am Sentinal. How can I help you today?',
      );
    }

    if (normalized.contains('who are you')) {
      return const SentinalDecision(
        action: 'identity',
        response: 'I am Sentinal, your AI voice assistant.',
      );
    }

    if (normalized.contains('what can you do')) {
      return const SentinalDecision(
        action: 'capabilities',
        response:
            'I can chat with you, open apps like WhatsApp, and help place calls.',
      );
    }

    if (normalized.contains('stop listening') ||
        normalized.contains('go to sleep') ||
        normalized == 'sleep') {
      return const SentinalDecision(
        action: 'sleep_mode',
        response: 'Okay. I am back in wake mode. Say Sentinal when you need me.',
      );
    }

    if (normalized.contains('open whatsapp')) {
      return const SentinalDecision(
        action: 'open_whatsapp',
        response: 'Opening WhatsApp.',
      );
    }

    if (normalized.contains('open instagram')) {
      return const SentinalDecision(
        action: 'open_instagram',
        response: 'Opening Instagram.',
      );
    }

    if (normalized.startsWith('call ')) {
      final name = input.trim().substring(5).trim();
      if (name.isEmpty) {
        return const SentinalDecision(
          action: 'call',
          response: 'Tell me who you want to call.',
        );
      }
      return SentinalDecision(
        action: 'call:$name',
        response: 'Calling $name.',
      );
    }

    return const SentinalDecision(
      action: 'chat',
      response: 'I heard you. Try saying hello, open WhatsApp, or call someone.',
    );
  }

  String _normalize(String text) {
    return text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').trim();
  }
}
