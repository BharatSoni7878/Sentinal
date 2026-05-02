import 'package:sentinal/services/tts_service.dart';
import 'package:sentinal/vision/core/navigation/decision_engine.dart';

class NavigationTtsCoordinator {
  NavigationTtsCoordinator(this._ttsService);

  final TtsService _ttsService;
  DateTime _lastSpokenAt = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastMessage = '';

  Duration _normalCooldown = const Duration(milliseconds: 2500);

  void setNormalCooldown(Duration value) {
    _normalCooldown = value;
  }

  Duration _debounceFor(
    NavigationPriority priority,
    Duration? normalOverride,
  ) {
    final normal = normalOverride ?? _normalCooldown;
    switch (priority) {
      case NavigationPriority.emergency:
        return const Duration(milliseconds: 700);
      case NavigationPriority.caution:
        return const Duration(milliseconds: 1600);
      case NavigationPriority.normal:
        return normal;
    }
  }

  Future<void> speakNavigationCommand(
    NavigationCommand command, {
    bool assistantSpeaking = false,
    Duration? normalCooldownOverride,
  }) async {
    if (assistantSpeaking &&
        command.priority != NavigationPriority.emergency &&
        command.priority != NavigationPriority.caution) {
      return;
    }

    final now = DateTime.now();
    final debounce =
        _debounceFor(command.priority, normalCooldownOverride);

    if (_lastMessage == command.message &&
        now.difference(_lastSpokenAt) < debounce) {
      return;
    }

    if (command.priority == NavigationPriority.emergency ||
        command.priority == NavigationPriority.caution) {
      await _ttsService.stop();
    }

    _lastMessage = command.message;
    _lastSpokenAt = now;
    await _ttsService.speak(command.message);
  }
}
