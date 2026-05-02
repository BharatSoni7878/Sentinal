import 'package:flutter/material.dart';

import '../data/local/command_repository.dart';
import '../models/command_model.dart';
import '../models/interaction_model.dart';
import '../services/ai_service.dart';
import '../services/provider_selector.dart';
import '../services/learning_engine.dart';
import '../services/memory_service.dart';
import '../services/self_improve_manager.dart';
import '../services/tts_service.dart';

class AdminPanelScreen extends StatefulWidget {
  const AdminPanelScreen({
    super.key,
    required this.repository,
    required this.selfImproveManager,
    required this.aiService,
    required this.learningEngine,
    required this.memoryService,
    required this.currentVoiceProfile,
    required this.onVoiceProfileChanged,
    required this.isAdmin,
  });

  final CommandRepository repository;
  final SelfImproveManager selfImproveManager;
  final AiService aiService;
  final LearningEngine learningEngine;
  final MemoryService memoryService;
  final String currentVoiceProfile;
  final ValueChanged<String> onVoiceProfileChanged;
  final bool isAdmin;

  @override
  State<AdminPanelScreen> createState() => _AdminPanelScreenState();
}

class _AdminPanelScreenState extends State<AdminPanelScreen> {
  final TextEditingController _triggerController = TextEditingController();
  final TextEditingController _responseController = TextEditingController();
  final TextEditingController _testPromptController = TextEditingController();
  List<CommandModel> _commands = <CommandModel>[];
  List<InteractionModel> _recentInteractions = <InteractionModel>[];
  Map<String, int> _topCommands = <String, int>{};
  bool _playgroundLoading = false;
  String _playgroundAiResponse = '';
  String _playgroundLearnedResponse = '';
  late String _selectedVoiceProfile =
      VoiceSpeedStep.parse(widget.currentVoiceProfile).label;
  bool _providerTestLoading = false;
  final Map<AiProvider, String> _providerTestResults = <AiProvider, String>{};

  @override
  void dispose() {
    _triggerController.dispose();
    _responseController.dispose();
    _testPromptController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final commands = await widget.repository.getAll();
    final interactions = await widget.learningEngine.recent(limit: 25);
    final topCommands = await widget.memoryService.getTopCommandUsage(limit: 8);
    if (!mounted) return;
    setState(() {
      _commands = commands;
      _recentInteractions = interactions;
      _topCommands = topCommands;
    });
  }

  Future<void> _addCommand() async {
    final trigger = _triggerController.text.trim();
    final response = _responseController.text.trim();
    if (trigger.isEmpty || response.isEmpty) return;
    final id = trigger.toLowerCase().replaceAll(' ', '_');
    await widget.repository.upsert(
      CommandModel(
        id: id,
        triggerPattern: trigger,
        actionType: 'none',
        responseVariants: <String>[response],
        priority: 10,
      ),
    );
    _triggerController.clear();
    _responseController.clear();
    await _load();
  }

  Future<void> _editCommand(CommandModel command) async {
    if (!widget.isAdmin) return;
    final triggerController = TextEditingController(text: command.triggerPattern);
    final responseController =
        TextEditingController(text: command.responseVariants.join(' | '));
    final actionTypeController = TextEditingController(text: command.actionType);
    final priorityController = TextEditingController(text: command.priority.toString());
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit Command'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: triggerController,
                decoration: const InputDecoration(labelText: 'Trigger'),
              ),
              TextField(
                controller: responseController,
                decoration: const InputDecoration(
                  labelText: 'Responses (separate with |)',
                ),
              ),
              TextField(
                controller: actionTypeController,
                decoration: const InputDecoration(labelText: 'Action Type'),
              ),
              TextField(
                controller: priorityController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Priority'),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved != true) return;
    final responses = responseController.text
        .split('|')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    await widget.repository.upsert(
      CommandModel(
        id: command.id,
        triggerPattern: triggerController.text.trim(),
        actionType: actionTypeController.text.trim().isEmpty
            ? 'none'
            : actionTypeController.text.trim(),
        responseVariants: responses.isEmpty ? <String>['Okay.'] : responses,
        priority: int.tryParse(priorityController.text.trim()) ?? command.priority,
        enabled: command.enabled,
      ),
    );
    await _load();
  }

  Future<void> _runPlaygroundTest() async {
    final prompt = _testPromptController.text.trim();
    if (prompt.isEmpty) return;
    setState(() {
      _playgroundLoading = true;
      _playgroundAiResponse = '';
      _playgroundLearnedResponse = '';
    });

    final aiReply = await widget.aiService.getAIResponse(prompt);
    final learned = await widget.learningEngine.findSimilarInput(prompt);
    if (!mounted) return;
    setState(() {
      _playgroundLoading = false;
      _playgroundAiResponse = aiReply.trim().isEmpty
          ? 'No AI response returned.'
          : aiReply;
      _playgroundLearnedResponse = learned == null
          ? 'No similar learned answer found yet.'
          : learned.response;
    });
  }

  Future<void> _runProviderSelfTest() async {
    setState(() {
      _providerTestLoading = true;
      _providerTestResults.clear();
    });
    final providers = <AiProvider>[
      AiProvider.openai,
      AiProvider.gemini,
      AiProvider.groq,
      AiProvider.openrouter,
    ];
    for (final provider in providers) {
      if (!widget.aiService.hasProviderKey(provider)) {
        _providerTestResults[provider] = 'Not configured';
        continue;
      }
      final response = await widget.aiService.requestFromProvider(provider, 'Say hello briefly.');
      if (widget.aiService.isThrottledResponse(response)) {
        _providerTestResults[provider] = 'Rate limited (429)';
      } else if (response.trim().isEmpty ||
          response.trim().toLowerCase() == AiService.unavailableMessage.toLowerCase()) {
        _providerTestResults[provider] = 'Failed';
      } else {
        _providerTestResults[provider] = 'Pass';
      }
    }
    if (!mounted) return;
    setState(() => _providerTestLoading = false);
  }

  String _providerLabel(AiProvider provider) {
    switch (provider) {
      case AiProvider.openai:
        return 'OpenAI';
      case AiProvider.gemini:
        return 'Gemini';
      case AiProvider.groq:
        return 'Groq';
      case AiProvider.openrouter:
        return 'OpenRouter';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Admin Panel')),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: <Widget>[
            const Card(
              color: Color(0xFF1B1F24),
              margin: EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'AI Status',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    SizedBox(height: 6),
                    Text('Using local/provider-based AI router from .env'),
                  ],
                ),
              ),
            ),
            Card(
              color: const Color(0xFF1B1F24),
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: <Widget>[
                    const Expanded(
                      child: Text(
                        'Voice Profile',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    DropdownButton<String>(
                      value: _selectedVoiceProfile,
                      onChanged: (value) {
                        if (value == null) return;
                        setState(() => _selectedVoiceProfile = value);
                        widget.onVoiceProfileChanged(value);
                      },
                      items: const <DropdownMenuItem<String>>[
                        DropdownMenuItem<String>(
                          value: '0.25',
                          child: Text('0.25 (slowest)'),
                        ),
                        DropdownMenuItem<String>(
                          value: '0.50',
                          child: Text('0.50'),
                        ),
                        DropdownMenuItem<String>(
                          value: '0.75',
                          child: Text('0.75'),
                        ),
                        DropdownMenuItem<String>(
                          value: '1.0',
                          child: Text('1.0 (fastest)'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Card(
              color: const Color(0xFF1B1F24),
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const Expanded(
                          child: Text(
                            'Provider Self-Test',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        ElevatedButton(
                          onPressed: _providerTestLoading ? null : _runProviderSelfTest,
                          child: const Text('Run'),
                        ),
                      ],
                    ),
                    if (_providerTestLoading)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: LinearProgressIndicator(minHeight: 2),
                      ),
                    if (_providerTestResults.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Column(
                          children: <Widget>[
                            for (final provider in <AiProvider>[
                              AiProvider.openai,
                              AiProvider.gemini,
                              AiProvider.groq,
                              AiProvider.openrouter,
                            ])
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(_providerLabel(provider)),
                                trailing: Text(_providerTestResults[provider] ?? 'Not tested'),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Card(
              color: const Color(0xFF1B1F24),
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'Assistant Testing Playground',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _testPromptController,
                      minLines: 1,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Test prompt',
                        hintText: 'Example: I am scared and need help',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        ElevatedButton.icon(
                          onPressed: _playgroundLoading ? null : _runPlaygroundTest,
                          icon: const Icon(Icons.science),
                          label: const Text('Run Test'),
                        ),
                        if (_playgroundLoading)
                          const Padding(
                            padding: EdgeInsets.only(left: 12),
                            child: SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                      ],
                    ),
                    if (_playgroundAiResponse.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 8),
                      const Text('AI answer:', style: TextStyle(fontWeight: FontWeight.w600)),
                      Text(_playgroundAiResponse),
                    ],
                    if (_playgroundLearnedResponse.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 8),
                      const Text('Learned match:', style: TextStyle(fontWeight: FontWeight.w600)),
                      Text(_playgroundLearnedResponse),
                    ],
                  ],
                ),
              ),
            ),
            TextField(
              controller: _triggerController,
              decoration: const InputDecoration(labelText: 'Trigger'),
            ),
            TextField(
              controller: _responseController,
              decoration: const InputDecoration(labelText: 'Response'),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: widget.isAdmin ? _addCommand : null,
              child: const Text('Add Command'),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: widget.isAdmin
                  ? () {
                final now = DateTime.now().millisecondsSinceEpoch;
                widget.selfImproveManager.enqueueSuggestion(
                  SelfImproveSuggestion(
                    id: 'suggestion_$now',
                    title: 'Improve fallback response',
                    reason: 'Frequent smart_fallback intent detected',
                    proposedDiffSummary: 'Add 3 more empathetic fallback variants.',
                    createdAtMs: now,
                  ),
                );
                setState(() {});
              }
                  : null,
              child: const Text('Generate Improvement Suggestion'),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                children: <Widget>[
                  if (!widget.isAdmin)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Text(
                        'Read-only mode. Admin claim required for changes.',
                        style: TextStyle(color: Colors.orangeAccent),
                      ),
                    ),
                  const Text('Commands', style: TextStyle(fontWeight: FontWeight.bold)),
                  for (final cmd in _commands)
                    ListTile(
                      title: Text(cmd.triggerPattern),
                      subtitle: Text(cmd.responseVariants.join(' | ')),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          IconButton(
                            icon: const Icon(Icons.edit),
                            onPressed: widget.isAdmin ? () => _editCommand(cmd) : null,
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete),
                            onPressed: widget.isAdmin
                                ? () async {
                                    await widget.repository.delete(cmd.id);
                                    await _load();
                                  }
                                : null,
                          ),
                        ],
                      ),
                    ),
                  const Divider(),
                  const Text(
                    'Frequent Commands',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (_topCommands.isEmpty)
                    const ListTile(title: Text('No command usage tracked yet.')),
                  for (final item in _topCommands.entries)
                    ListTile(
                      dense: true,
                      title: Text(item.key),
                      trailing: Text(item.value.toString()),
                    ),
                  const Divider(),
                  const Text('Auto-Improve Queue',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  for (final item in widget.selfImproveManager.queue)
                    ListTile(
                      title: Text(item.title),
                      subtitle: Text(item.proposedDiffSummary),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          IconButton(
                            onPressed: widget.isAdmin
                                ? () async {
                              widget.selfImproveManager.markApplied(
                                item.id,
                                actor: 'admin',
                              );
                              await _load();
                              setState(() {});
                            }
                                : null,
                            icon: const Icon(Icons.check),
                          ),
                          IconButton(
                            onPressed: widget.isAdmin
                                ? () async {
                              widget.selfImproveManager.markRejected(
                                item.id,
                                actor: 'admin',
                              );
                              await _load();
                              setState(() {});
                            }
                                : null,
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                  const Divider(),
                  const Text(
                    'Recent Learning Logs',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (_recentInteractions.isEmpty)
                    const ListTile(title: Text('No interactions logged yet.')),
                  for (final item in _recentInteractions.take(10))
                    ListTile(
                      dense: true,
                      title: Text(item.input),
                      subtitle: Text(item.response),
                      trailing: Text(item.intent),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
