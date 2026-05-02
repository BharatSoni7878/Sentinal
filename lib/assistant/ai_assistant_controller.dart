import '../services/ai_service.dart';
import '../services/tts_service.dart';
import '../services/voice_service.dart';

class AiAssistantController {
  AiAssistantController({
    required AiService aiService,
    required VoiceService voiceService,
    required TtsService ttsService,
  })  : _aiService = aiService,
        _voiceService = voiceService,
        _ttsService = ttsService {
    _voiceService.setBargeInHandler((_) async {
      await _ttsService.stop();
    });
  }

  final AiService _aiService;
  final VoiceService _voiceService;
  final TtsService _ttsService;

  Future<String> replyAndSpeak(String input) async {
    final response = await _aiService.getAIResponse(input);
    await speakFinalResponse(response);
    return response;
  }

  Future<void> speakFinalResponse(String response) async {
    _voiceService.markAssistantSpeech(response);
    await _voiceService.runDuringTts(() async {
      await _ttsService.speak(response);
    });
  }
}
