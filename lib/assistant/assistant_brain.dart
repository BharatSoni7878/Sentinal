import 'dart:math';

import 'context_manager.dart';
import '../data/local/command_repository.dart';
import '../models/interaction_model.dart';
import '../services/ai_service.dart';
import '../services/ai_router.dart';
import '../services/learning_engine.dart';
import '../services/memory_service.dart';

enum AssistantActionType { none, openApp, callContact, listInstalledApps }

class AssistantDecision {
  const AssistantDecision({
    required this.action,
    required this.response,
    this.appPackage,
    this.contactName,
    this.enteredActiveMode = false,
    this.exitedActiveMode = false,
    this.intent = 'none',
  });

  final AssistantActionType action;
  final String response;
  final String? appPackage;
  final String? contactName;
  final bool enteredActiveMode;
  final bool exitedActiveMode;
  final String intent;
}

class AssistantBrain {
  AssistantBrain({
    required MemoryService memoryService,
    required LearningEngine learningEngine,
    required CommandRepository commandRepository,
    required AiRouter aiRouter,
  })  : _memoryService = memoryService,
        _learningEngine = learningEngine,
        _commandRepository = commandRepository,
        _aiRouter = aiRouter;

  final MemoryService _memoryService;
  final LearningEngine _learningEngine;
  final CommandRepository _commandRepository;
  final AiRouter _aiRouter;
  final ContextManager _context = ContextManager(maxMessages: 5);
  final Random _random = Random();
  final Map<String, String> _aiResponseCache = <String, String>{};
  bool _activeListeningMode = false;
  String _lastResponse = '';
  DateTime _lastSuggestionAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _suggestionCooldown = Duration(seconds: 45);

  bool get isActiveListeningMode => _activeListeningMode;

  AssistantDecision enterActiveMode() {
    _activeListeningMode = true;
    return _unique(const AssistantDecision(
      action: AssistantActionType.none,
      response: 'Voice mode is active. You can speak now.',
      enteredActiveMode: true,
      intent: 'manual_active_mode',
    ));
  }

  Future<void> init() async {
    await _memoryService.init();
    await _commandRepository.initDefaults();
    final persisted = await _memoryService.getRecentContextMessages(limit: 5);
    _context.seed(persisted);
  }

  Future<AssistantDecision> processSpeech(String input) async {
    final raw = input.trim();
    var text = _normalizeInput(raw);
    if (text.isEmpty) {
      return const AssistantDecision(action: AssistantActionType.none, response: '');
    }
    await _memoryService.addRecentUserMessage(text);
    _context.addUserMessage(raw);
    await _memoryService.addConversationMessage(role: 'user', content: raw);

    final wakeWordUsed = _containsWakeWord(text);
    text = _stripWakeWords(text);
    if (wakeWordUsed) _activeListeningMode = true;

    if (text.isEmpty && wakeWordUsed) {
      return _unique(const AssistantDecision(
        action: AssistantActionType.none,
        response: 'Hey, I am here. Tell me what you need.',
        enteredActiveMode: true,
        intent: 'wake_word',
      ));
    }

    final name = _extractName(text);
    if (name != null) {
      await _memoryService.saveUserName(name);
      return _uniqueAndRemember(AssistantDecision(
        action: AssistantActionType.none,
        response: _pick(<String>[
          'Nice to meet you, $name. I will remember that.',
          'Got it, $name. I will remember your name.',
          'Great, $name. I will keep that in memory.',
        ]),
        intent: 'save_name',
      ));
    }

    if (text.contains('what is my name') || text.contains('do you know my name')) {
      final saved = await _memoryService.getUserName();
      return _uniqueAndRemember(AssistantDecision(
        action: AssistantActionType.none,
        response: saved == null
            ? _pick(<String>[
                'I do not know your name yet. Say "my name is Bharat".',
                'I have not saved your name yet. Tell me with "my name is ...".',
              ])
            : _pick(<String>[
                'Your name is $saved.',
                'You told me your name is $saved.',
              ]),
        intent: 'recall_name',
      ));
    }

    final blindDecision = _matchBlindModeIntent(text);
    if (blindDecision != null) return _uniqueAndRemember(blindDecision);

    final detectedIntent = _detectIntent(text);
    if (detectedIntent == 'help') {
      return _uniqueAndRemember(AssistantDecision(
        action: AssistantActionType.none,
        response: _pick(<String>[
          'I can open apps, call contacts, start blind mode with camera detection, and remember your preferences.',
          'Try: open WhatsApp, call someone, or say open blind mode for camera navigation.',
          'Say open blind mode or vision mode for object detection. Otherwise ask me anything.',
        ]),
        intent: 'help',
      ));
    }

    final commandDecision = await _fromDynamicCommands(text);
    if (commandDecision != null) return _uniqueAndRemember(commandDecision);

    final deterministic = _matchBuiltInActions(text);
    if (deterministic != null) return _uniqueAndRemember(deterministic);

    // AI layer: handle any non-command user input.
    final contextPrompt = _buildContextPrompt(text);
    final userName = await _memoryService.getUserName();
    final cached = _aiResponseCache[text];
    final remote = cached ?? await _aiRouter.getResponse(contextPrompt);
    final normalizedRemote = remote.trim().toLowerCase();
    final aiFailed = normalizedRemote.isEmpty ||
        normalizedRemote == AiService.unavailableMessage.toLowerCase() ||
        normalizedRemote == "i'm having trouble connecting right now.";
    if (!aiFailed) {
      _aiResponseCache[text] = _clipResponse(remote);
      if (_aiResponseCache.length > 40) {
        _aiResponseCache.remove(_aiResponseCache.keys.first);
      }
      return _uniqueAndRemember(AssistantDecision(
        action: AssistantActionType.none,
        response: _aiResponseCache[text]!,
        intent: 'ai_service',
      ));
    }

    final learned = await _learningEngine.findSimilarInput(text);
    if (learned != null) {
      return _uniqueAndRemember(AssistantDecision(
        action: AssistantActionType.none,
        response: learned.response,
        intent: 'learned_reply',
      ));
    }
    final suggestion = await _buildSuggestionFromUsage(userName);
    if (suggestion != null) {
      return _uniqueAndRemember(AssistantDecision(
        action: AssistantActionType.none,
        response: suggestion,
        intent: 'usage_suggestion',
      ));
    }
    return _uniqueAndRemember(AssistantDecision(
      action: AssistantActionType.none,
      response: _buildUnknownReply(userName, raw),
      intent: detectedIntent == 'question' ? 'unknown_question' : 'smart_fallback',
    ));
  }

  Future<void> logOutcome({
    required String input,
    required AssistantDecision decision,
    required String actionResult,
    double confidence = 1.0,
  }) async {
    await _memoryService.addConversationTurn(
      userInput: input,
      assistantResponse: decision.response,
    );
    await _memoryService.addConversationMessage(role: 'assistant', content: decision.response);
    _context.addAssistantMessage(decision.response);
    if (decision.intent.startsWith('dynamic:')) {
      final commandId = decision.intent.split(':').last;
      if (commandId.isNotEmpty) {
        await _memoryService.incrementCommandUsage(commandId);
      }
    }
    if (decision.intent == 'open_whatsapp') {
      await _memoryService.incrementCommandUsage('open_whatsapp');
    } else if (decision.intent == 'open_instagram') {
      await _memoryService.incrementCommandUsage('open_instagram');
    } else if (decision.intent == 'list_apps') {
      await _memoryService.incrementCommandUsage('list_apps');
    }
    await _learningEngine.logInteraction(
      InteractionModel(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        input: input,
        response: decision.response,
        intent: decision.intent,
        actionResult: actionResult,
        confidence: confidence,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  AssistantDecision onActiveModeTimeout() {
    _activeListeningMode = false;
    return _uniqueAndRemember(const AssistantDecision(
      action: AssistantActionType.none,
      response: 'I am going back to wake mode. Say hey sentinal anytime.',
      exitedActiveMode: true,
      intent: 'active_timeout',
    ));
  }

  Future<AssistantDecision?> _fromDynamicCommands(String text) async {
    final commands = await _commandRepository.getAll();
    AssistantDecision? bestDecision;
    var bestScore = -1;
    for (final cmd in commands) {
      if (!cmd.enabled) continue;
      if (!text.contains(cmd.triggerPattern.toLowerCase())) continue;
      final usage = await _memoryService.getCommandUsage(cmd.id);
      final score = cmd.priority + usage;
      final response = cmd.responseVariants.isNotEmpty
          ? cmd.responseVariants[_random.nextInt(cmd.responseVariants.length)]
          : 'Okay.';
      switch (cmd.actionType) {
        case 'open_app':
          final appTarget = cmd.id.replaceFirst('open_', '').replaceAll('_', ' ');
          final candidate = AssistantDecision(
            action: AssistantActionType.openApp,
            appPackage: appTarget,
            response: response,
            intent: 'dynamic:${cmd.id}',
          );
          if (score > bestScore) {
            bestScore = score;
            bestDecision = candidate;
          }
          break;
        case 'list_apps':
          final candidate = AssistantDecision(
            action: AssistantActionType.listInstalledApps,
            response: response,
            intent: 'dynamic:${cmd.id}',
          );
          if (score > bestScore) {
            bestScore = score;
            bestDecision = candidate;
          }
          break;
        default:
          final candidate = AssistantDecision(
            action: AssistantActionType.none,
            response: response,
            intent: 'dynamic:${cmd.id}',
          );
          if (score > bestScore) {
            bestScore = score;
            bestDecision = candidate;
          }
          break;
      }
    }
    return bestDecision;
  }

  AssistantDecision? _matchBlindModeIntent(String text) {
    if (!_isBlindModePhrase(text)) return null;
    return const AssistantDecision(
      action: AssistantActionType.none,
      response: 'Opening blind mode with camera object detection.',
      intent: 'open_blind_mode',
    );
  }

  bool _isBlindModePhrase(String text) {
    return text.contains('blind mode') ||
        text.contains('open blind') ||
        text.contains('start blind') ||
        text.contains('vision mode') ||
        text.contains('camera navigation') ||
        text.contains('object detection mode') ||
        text.contains('navigation mode');
  }

  AssistantDecision? _matchBuiltInActions(String text) {
    if (text == 'stop' || text == 'cancel') {
      _activeListeningMode = false;
      return AssistantDecision(
        action: AssistantActionType.none,
        response: _pick(<String>[
          'Okay, switching back to wake mode.',
          'Done. I will wait for your wake word.',
        ]),
        exitedActiveMode: true,
        intent: 'stop_active_mode',
      );
    }
    if (_isOpenAppIntent(text, 'whatsapp')) {
      return AssistantDecision(
        action: AssistantActionType.openApp,
        appPackage: 'com.whatsapp',
        response: _pick(<String>[
          'Got it, opening WhatsApp for you.',
          'Sure, launching WhatsApp now.',
          'Alright, opening WhatsApp.',
        ]),
        intent: 'open_whatsapp',
      );
    }
    if (text.contains('tell me about india') ||
        text.contains('about india') ||
        text.contains('india info')) {
      return const AssistantDecision(
        action: AssistantActionType.none,
        response:
            'India is a country in South Asia, known for its rich history, diverse cultures, and being the world\'s largest democracy.',
        intent: 'offline_india_info',
      );
    }
    if (_isOpenAppIntent(text, 'instagram')) {
      return AssistantDecision(
        action: AssistantActionType.openApp,
        appPackage: 'com.instagram.android',
        response: _pick(<String>[
          'Okay, opening Instagram.',
          'Sure, launching Instagram.',
          'Done, opening Instagram now.',
        ]),
        intent: 'open_instagram',
      );
    }
    if (_isOpenAppIntent(text, 'youtube') ||
        text == 'youtube' ||
        text.contains('play youtube') ||
        text.contains('youtube kholo')) {
      return AssistantDecision(
        action: AssistantActionType.openApp,
        appPackage: 'com.google.android.youtube',
        response: _pick(<String>[
          'Got it, opening YouTube for you.',
          'Sure, launching YouTube now.',
          'Alright, opening YouTube.',
        ]),
        intent: 'open_youtube',
      );
    }
    if (text.startsWith('open ') || text.startsWith('launch ') || text.startsWith('start ')) {
      final app = _extractAppName(text);
      if (app.isNotEmpty) {
        return AssistantDecision(
          action: AssistantActionType.openApp,
          appPackage: app,
          response: _pick(<String>[
            'Okay, opening $app.',
            'Sure, launching $app now.',
            'Got it, opening $app for you.',
          ]),
          intent: 'open_any_app',
        );
      }
    }
    if (text.contains('list installed apps') || text.contains('list apps')) {
      return const AssistantDecision(
        action: AssistantActionType.listInstalledApps,
        response: 'Sure, checking your installed apps now.',
        intent: 'list_apps',
      );
    }
    if (text.startsWith('call ')) {
      final who = _extractNameAfterCall(text);
      if (who.isNotEmpty) {
        return AssistantDecision(
          action: AssistantActionType.callContact,
          contactName: who,
          response: _pick(<String>[
            'Okay, calling now.',
            'Sure, placing the call.',
            'Got it, calling right away.',
          ]),
          intent: 'call_contact',
        );
      }
    }
    return null;
  }

  AssistantDecision _unique(AssistantDecision decision) {
    var response = decision.response;
    if (response == _lastResponse && response.isNotEmpty) {
      response = _variationFor(response);
    }
    _lastResponse = response;
    return AssistantDecision(
      action: decision.action,
      response: response,
      appPackage: decision.appPackage,
      contactName: decision.contactName,
      enteredActiveMode: decision.enteredActiveMode,
      exitedActiveMode: decision.exitedActiveMode,
      intent: decision.intent,
    );
  }

  AssistantDecision _uniqueAndRemember(AssistantDecision decision) {
    final out = _unique(decision);
    _context.addAssistantMessage(out.response);
    return out;
  }

  String _variationFor(String response) {
    if (response == 'I am listening.') return _pick(<String>['Go ahead, I am listening.', 'Yes, tell me.']);
    if (response == 'Calling now.') return _pick(<String>['Okay, calling now.', 'Placing your call now.']);
    return response;
  }

  String _pick(List<String> options) => options[_random.nextInt(options.length)];

  String _buildUnknownReply(String? userName, String rawInput) {
    final prefix = (userName != null && userName.trim().isNotEmpty) ? '$userName, ' : '';
    return _pick(<String>[
      '${prefix}I am still learning, but I think you said: "$rawInput". Can you say it another way?',
      '${prefix}I am here to help. Try asking that in a different way and I will do my best.',
      '${prefix}I want to get this right. Can you rephrase your request a bit?',
    ]);
  }

  String _buildContextPrompt(String text) {
    final history = _context.recentMessages(limit: 5);
    if (history.isEmpty) return text;
    final buffer = StringBuffer('Conversation context:\n');
    for (final m in history) {
      buffer.writeln('${m['role']}: ${m['content']}');
    }
    buffer.writeln('user: $text');
    buffer.writeln('assistant:');
    return buffer.toString();
  }

  String _clipResponse(String response) {
    final clean = response.trim().replaceAll('\n', ' ');
    final sentences = clean
        .split(RegExp(r'(?<=[\.\!\?])\s+'))
        .where((s) => s.trim().isNotEmpty)
        .take(2)
        .join(' ');
    return sentences.isEmpty ? clean : sentences;
  }

  bool _containsWakeWord(String text) =>
      text.contains('hey sentinal') ||
      text.contains('hey sentinel') ||
      text.contains('hello sentinal') ||
      text.contains('hello sentinel') ||
      text.contains('hi sentinal') ||
      text.contains('hi sentinel') ||
      text.contains('sentinel') ||
      text.contains('sentinal');

  String _stripWakeWords(String text) {
    return text
        .replaceAll('hey sentinal', '')
        .replaceAll('hey sentinel', '')
        .replaceAll('hello sentinal', '')
        .replaceAll('hello sentinel', '')
        .replaceAll('hi sentinal', '')
        .replaceAll('hi sentinel', '')
        .replaceAll('sentinel', '')
        .replaceAll('sentinal', '')
        .trim();
  }

  String _detectIntent(String text) {
    if (text.contains('help') || text.contains('what can you do')) return 'help';
    if (text.contains('open ') || text.contains('launch ') || text.contains('start ')) return 'open_app';
    if (text.startsWith('call ') || text.contains('call ')) return 'call_contact';
    if (text.contains('?') ||
        text.startsWith('what ') ||
        text.startsWith('why ') ||
        text.startsWith('how ') ||
        text.startsWith('who ')) {
      return 'question';
    }
    if (text.contains('hello') || text.contains('hi')) return 'greeting';
    return 'unknown';
  }

  bool _isOpenAppIntent(String text, String appName) {
    final patterns = <String>[
      'open $appName',
      'launch $appName',
      'start $appName',
      'can you open $appName',
      'i want to open $appName',
      '$appName open',
      '$appName kholo',
      'play $appName',
    ];
    if (text.trim() == appName) return true;
    if (text.contains(appName)) return true;
    return patterns.any(text.contains);
  }

  Future<String?> _buildSuggestionFromUsage(String? userName) async {
    final canSuggestNow =
        DateTime.now().difference(_lastSuggestionAt) > _suggestionCooldown;
    if (!canSuggestNow) return null;
    final topUsage = await _memoryService.getTopCommandUsage(limit: 1);
    if (topUsage.isEmpty) return null;

    final top = topUsage.entries.first;
    if (top.value < 2) return null;
    final prefix = (userName != null && userName.trim().isNotEmpty) ? '$userName, ' : '';

    String? suggestion;
    if (top.key.contains('whatsapp')) {
      suggestion = '${prefix}You often ask for WhatsApp. Should I open it now?';
    } else if (top.key.contains('instagram')) {
      suggestion = '${prefix}You often use Instagram. Want me to open it?';
    } else if (top.key.contains('call')) {
      suggestion = '${prefix}You usually make calls from here. Do you want to call someone now?';
    } else if (top.key.contains('list_apps')) {
      suggestion = '${prefix}You often check installed apps. Should I list them now?';
    }

    if (suggestion == null) return null;
    _lastSuggestionAt = DateTime.now();
    return suggestion;
  }

  String _extractNameAfterCall(String text) {
    final idx = text.indexOf('call');
    if (idx < 0) return '';
    final after = text.substring(idx + 4).trim();
    return after.replaceAll('to', '').replaceAll('please', '').trim();
  }

  String _extractAppName(String text) {
    final patterns = <String>['open ', 'launch ', 'start '];
    for (final p in patterns) {
      final idx = text.indexOf(p);
      if (idx < 0) continue;
      final raw = text.substring(idx + p.length).trim();
      if (raw.isEmpty) return '';
      final cleaned =
          raw.replaceAll('app', '').replaceAll('please', '').replaceAll('for me', '').trim();
      if (cleaned.isNotEmpty) return cleaned;
    }
    return '';
  }

  String _normalizeInput(String raw) {
    var text = raw.toLowerCase().trim();
    text = text.replaceAll(RegExp(r'\s+'), ' ');
    text = text
        .replaceAll(' yt ', ' youtube ')
        .replaceAll('yt ', 'youtube ')
        .replaceAll(' y t ', ' youtube ');
    return text;
  }

  String? _extractName(String text) {
    if (!text.contains('my name is')) return null;
    final part = text.split('my name is').last.trim();
    if (part.isEmpty) return null;
    final words = part.split(' ').where((w) => w.isNotEmpty).take(2).toList();
    if (words.isEmpty) return null;
    return words.map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase()).join(' ');
  }
}
