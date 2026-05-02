import 'package:flutter/material.dart';

import '../services/tts_service.dart';
import 'ui/navigation_tts_coordinator.dart';
import 'ui/vision_navigation_view.dart';

/// Full-screen camera + TFLite navigation guidance (uses [ttsService] for spoken alerts).
class VisionNavigationScreen extends StatefulWidget {
  const VisionNavigationScreen({super.key, required this.ttsService});

  final TtsService ttsService;

  @override
  State<VisionNavigationScreen> createState() => _VisionNavigationScreenState();
}

class _VisionNavigationScreenState extends State<VisionNavigationScreen> {
  late final NavigationTtsCoordinator _navTts =
      NavigationTtsCoordinator(widget.ttsService);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Vision'),
      ),
      body: VisionNavigationView(
        voiceCoordinator: _navTts,
        enabled: true,
        assistantSpeaking: false,
        onStatus: (_) {},
      ),
    );
  }
}
