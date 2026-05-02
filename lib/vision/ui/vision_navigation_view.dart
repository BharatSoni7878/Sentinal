import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';

import 'package:sentinal/vision/core/detection/detection_engine.dart';
import 'package:sentinal/vision/core/navigation/decision_engine.dart';
import 'package:sentinal/vision/models/detection.dart';
import 'package:sentinal/vision/painter.dart';

import 'navigation_tts_coordinator.dart';

class VisionNavigationView extends StatefulWidget {
  const VisionNavigationView({
    super.key,
    required this.voiceCoordinator,
    required this.enabled,
    required this.assistantSpeaking,
    required this.onStatus,
  });

  final NavigationTtsCoordinator voiceCoordinator;
  final bool enabled;
  final bool assistantSpeaking;
  final void Function(String status) onStatus;

  @override
  State<VisionNavigationView> createState() => _VisionNavigationViewState();
}

class _VisionNavigationViewState extends State<VisionNavigationView>
    with WidgetsBindingObserver {
  final DetectionEngine _engine = DetectionEngine();
  final NavigationDecisionEngine _decisionEngine = NavigationDecisionEngine();

  CameraController? _cameraController;
  List<CameraDescription> _cameras = <CameraDescription>[];
  int _cameraIndex = 0;

  bool _modelReady = false;
  bool _streaming = false;
  String _thresholdLabel = '0.50';
  VisionPreset _activePreset = VisionPreset.indoor;

  List<Recognition> _recognitions = <Recognition>[];
  double _fps = 0.0;
  bool _lastLiteModel = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialize();
  }

  @override
  void didUpdateWidget(covariant VisionNavigationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled) {
      if (widget.enabled) {
        _startStream();
      } else {
        _stopStream();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _stopStream();
    } else if (state == AppLifecycleState.resumed && widget.enabled) {
      _startStream();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopStream();
    _cameraController?.dispose();
    _engine.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        widget.onStatus('No camera available');
        return;
      }
      await _engine.initialize();
      await _setupCamera(_cameraIndex);
      _modelReady = true;
      widget.onStatus('Vision ready');
      if (widget.enabled) {
        await _startStream();
      }
      if (mounted) setState(() {});
    } catch (e) {
      widget.onStatus('Vision init failed: $e');
    }
  }

  Future<void> _setupCamera(int index) async {
    await _stopStream();
    await _cameraController?.dispose();

    final controller = CameraController(
      _cameras[index],
      // Lower preview resolution reduces GC pressure and frame drops on-device.
      ResolutionPreset.low,
      enableAudio: false,
      // Android: NV21 is packed by native code with correct strides (fixes corrupt YUV420 UV).
      imageFormatGroup: defaultTargetPlatform == TargetPlatform.android
          ? ImageFormatGroup.nv21
          : ImageFormatGroup.yuv420,
    );
    await controller.initialize();

    if (!mounted) {
      await controller.dispose();
      return;
    }
    setState(() {
      _cameraController = controller;
      _cameraIndex = index;
    });
  }

  Future<void> _startStream() async {
    final controller = _cameraController;
    if (!_modelReady || controller == null || _streaming || !controller.value.isInitialized) {
      return;
    }
    await controller.startImageStream(_onFrame);
    _streaming = true;
    widget.onStatus('Navigation active');
  }

  Future<void> _stopStream() async {
    final controller = _cameraController;
    if (controller == null || !_streaming) return;
    try {
      await controller.stopImageStream();
    } catch (_) {}
    _streaming = false;
  }

  void _onFrame(CameraImage image) {
    if (!widget.enabled || _engine.busy) return;
    final now = DateTime.now();
    if (!_engine.shouldProcessNow(now)) return;
    _processFrame(image);
  }

  Future<void> _processFrame(CameraImage image) async {
    final watch = Stopwatch()..start();
    try {
      final result = await _engine.processFrame(image);
      if (result == null) return;

      final detections =
          result.trackedDetections.map((t) => t.recognition).toList();

      final NavigationCommand command;
      switch (result.health) {
        case DetectionPipelineHealth.cameraLikelyObstructed:
          command = const NavigationCommand(
            message: 'Camera appears blocked, check the lens',
            priority: NavigationPriority.caution,
          );
          break;
        case DetectionPipelineHealth.inferenceFailed:
          command = const NavigationCommand(
            message: 'Scanning',
            priority: NavigationPriority.caution,
          );
          break;
        case DetectionPipelineHealth.ok:
          command = _decisionEngine.decide(detections);
          break;
      }

      await widget.voiceCoordinator.speakNavigationCommand(
        command,
        assistantSpeaking: widget.assistantSpeaking,
        normalCooldownOverride:
            Duration(milliseconds: _engine.configuredVoiceCooldownMs),
      );

      watch.stop();
      final fps = 1000 / math.max(1, watch.elapsedMilliseconds);
      if (mounted) {
        setState(() {
          _recognitions = detections;
          _fps = _fps == 0 ? fps : (_fps * 0.85 + fps * 0.15);
          _thresholdLabel =
              result.detectionThreshold.toStringAsFixed(2);
          _lastLiteModel = result.isLiteModel;
        });
      }
    } catch (e) {
      widget.onStatus('Detection error: $e');
    }
  }

  Future<void> switchCamera() async {
    if (_cameras.length < 2) return;
    final next = (_cameraIndex + 1) % _cameras.length;
    await _setupCamera(next);
    if (widget.enabled) {
      await _startStream();
    }
  }

  @override
  Widget build(BuildContext context) {
    final camera = _cameraController;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (camera != null && camera.value.isInitialized)
          _buildCameraPreview(camera)
        else
          const Center(child: CircularProgressIndicator()),
        CustomPaint(
          painter: BoundingBoxPainter(
            recognitions: _recognitions,
            textScaleFactor: MediaQuery.textScalerOf(context).scale(1.0),
          ),
        ),
        Positioned(
          top: 20,
          left: 12,
          right: 12,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                _chip(widget.enabled ? 'Vision ON' : 'Vision OFF'),
                const SizedBox(width: 8),
                _chip('FPS ${_fps.toStringAsFixed(1)}'),
                const SizedBox(width: 8),
                _chip('THR $_thresholdLabel'),
                const SizedBox(width: 8),
                _chip(_lastLiteModel ? 'YOLOv8n' : 'YOLOv8s'),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: _cameras.length > 1 ? switchCamera : null,
                  icon: const Icon(Icons.cameraswitch),
                ),
                const SizedBox(width: 4),
                IconButton.filledTonal(
                  onPressed: _openTuningSheet,
                  icon: const Icon(Icons.tune),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openTuningSheet() async {
    final t = _engine.tuning;
    double baseConfidence = t.baseConfidence;
    double minConfidence = t.minConfidence;
    double maxConfidence = t.maxConfidence;
    double nmsIou = t.nmsIou;
    double minBoxArea = t.minBoxArea;
    double smoothingAlpha = t.smoothingAlpha;
    int confirmationFrames = t.confirmationFrames;
    int maxMissedFrames = t.maxMissedFrames;
    int targetFps = t.targetFps;
    bool autoTuneFps = t.autoTuneFps;
    bool lowLightBoost = t.lowLightBoost;
    bool contrastBoost = t.contrastBoost;
    bool sharpen = t.sharpen;
    bool gaussianBlur = t.gaussianBlur;
    bool edgeEnhance = t.edgeEnhance;
    int frameSkip = t.frameSkip;
    int voiceCooldownMs = t.voiceCooldownMs;

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            void apply() {
              _engine.updateTuning(
                baseConfidence: baseConfidence,
                minConfidence: minConfidence,
                maxConfidence: maxConfidence,
                nmsIou: nmsIou,
                minBoxArea: minBoxArea,
                smoothingAlpha: smoothingAlpha,
                confirmationFrames: confirmationFrames,
                maxMissedFrames: maxMissedFrames,
                targetFps: targetFps,
                autoTuneFps: autoTuneFps,
                lowLightBoost: lowLightBoost,
                contrastBoost: contrastBoost,
                sharpen: sharpen,
                gaussianBlur: gaussianBlur,
                edgeEnhance: edgeEnhance,
                frameSkip: frameSkip,
                voiceCooldownMs: voiceCooldownMs,
              );
              setState(() {});
            }

            void markCustom() {
              if (_activePreset != VisionPreset.custom) {
                setState(() => _activePreset = VisionPreset.custom);
              }
            }

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Vision Tuning',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: VisionPreset.values.map((preset) {
                          final selected = preset == _activePreset;
                          return ChoiceChip(
                            label: Text(_presetLabel(preset)),
                            selected: selected,
                            onSelected: (_) {
                              _engine.applyPreset(preset);
                              setState(() => _activePreset = preset);
                              final nt = _engine.tuning;
                              setSheetState(() {
                                baseConfidence = nt.baseConfidence;
                                minConfidence = nt.minConfidence;
                                maxConfidence = nt.maxConfidence;
                                nmsIou = nt.nmsIou;
                                minBoxArea = nt.minBoxArea;
                                smoothingAlpha = nt.smoothingAlpha;
                                confirmationFrames = nt.confirmationFrames;
                                maxMissedFrames = nt.maxMissedFrames;
                                targetFps = nt.targetFps;
                                autoTuneFps = nt.autoTuneFps;
                                lowLightBoost = nt.lowLightBoost;
                                contrastBoost = nt.contrastBoost;
                                sharpen = nt.sharpen;
                                gaussianBlur = nt.gaussianBlur;
                                edgeEnhance = nt.edgeEnhance;
                                frameSkip = nt.frameSkip;
                                voiceCooldownMs = nt.voiceCooldownMs;
                              });
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 8),
                      _sliderTile(
                        label: 'Base confidence',
                        value: baseConfidence,
                        min: 0.40,
                        max: 0.70,
                        onChanged: (v) {
                          setSheetState(() => baseConfidence = v);
                          markCustom();
                          apply();
                        },
                      ),
                      _sliderTile(
                        label: 'NMS IOU',
                        value: nmsIou,
                        min: 0.30,
                        max: 0.70,
                        onChanged: (v) {
                          setSheetState(() => nmsIou = v);
                          markCustom();
                          apply();
                        },
                      ),
                      _sliderTile(
                        label: 'Min box area',
                        value: minBoxArea,
                        min: 0.001,
                        max: 0.02,
                        onChanged: (v) {
                          setSheetState(() => minBoxArea = v);
                          markCustom();
                          apply();
                        },
                      ),
                      _sliderTile(
                        label: 'Smoothing alpha',
                        value: smoothingAlpha,
                        min: 0.30,
                        max: 0.90,
                        onChanged: (v) {
                          setSheetState(() => smoothingAlpha = v);
                          markCustom();
                          apply();
                        },
                      ),
                      _intSliderTile(
                        label: 'Target FPS',
                        value: targetFps,
                        min: 15,
                        max: 25,
                        onChanged: (v) {
                          setSheetState(() => targetFps = v);
                          markCustom();
                          apply();
                        },
                      ),
                      _intSliderTile(
                        label: 'Frame skip (process 1/N)',
                        value: frameSkip,
                        min: 1,
                        max: 4,
                        onChanged: (v) {
                          setSheetState(() => frameSkip = v);
                          markCustom();
                          apply();
                        },
                      ),
                      _intSliderTile(
                        label: 'Confirm frames',
                        value: confirmationFrames,
                        min: 1,
                        max: 5,
                        onChanged: (v) {
                          setSheetState(() => confirmationFrames = v);
                          markCustom();
                          apply();
                        },
                      ),
                      _intSliderTile(
                        label: 'Max missed frames',
                        value: maxMissedFrames,
                        min: 2,
                        max: 10,
                        onChanged: (v) {
                          setSheetState(() => maxMissedFrames = v);
                          markCustom();
                          apply();
                        },
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text('Voice repeat gap: $voiceCooldownMs ms'),
                          Slider(
                            value: (voiceCooldownMs / 100)
                                .clamp(12.0, 60.0),
                            min: 12,
                            max: 60,
                            divisions: 48,
                            onChanged: (v) {
                              setSheetState(
                                  () => voiceCooldownMs = (v * 100).round());
                              markCustom();
                              apply();
                            },
                          ),
                        ],
                      ),
                      _switchTile(
                        label: 'Auto tune FPS',
                        value: autoTuneFps,
                        onChanged: (v) {
                          setSheetState(() => autoTuneFps = v);
                          markCustom();
                          apply();
                        },
                      ),
                      _switchTile(
                        label: 'Low light boost',
                        value: lowLightBoost,
                        onChanged: (v) {
                          setSheetState(() => lowLightBoost = v);
                          markCustom();
                          apply();
                        },
                      ),
                      _switchTile(
                        label: 'Contrast boost',
                        value: contrastBoost,
                        onChanged: (v) {
                          setSheetState(() => contrastBoost = v);
                          markCustom();
                          apply();
                        },
                      ),
                      _switchTile(
                        label: 'Sharpen',
                        value: sharpen,
                        onChanged: (v) {
                          setSheetState(() => sharpen = v);
                          markCustom();
                          apply();
                        },
                      ),
                      _switchTile(
                        label: 'Gaussian blur (noise)',
                        value: gaussianBlur,
                        onChanged: (v) {
                          setSheetState(() => gaussianBlur = v);
                          markCustom();
                          apply();
                        },
                      ),
                      _switchTile(
                        label: 'Edge enhance (unsharp)',
                        value: edgeEnhance,
                        onChanged: (v) {
                          setSheetState(() => edgeEnhance = v);
                          markCustom();
                          apply();
                        },
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () {
                                _engine.resetTracking();
                                Navigator.of(context).pop();
                              },
                              icon: const Icon(Icons.refresh),
                              label: const Text('Reset Tracking'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              onPressed: () {
                                apply();
                                Navigator.of(context).pop();
                              },
                              child: const Text('Done'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _sliderTile({
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('$label: ${value.toStringAsFixed(3)}'),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _intSliderTile({
    required String label,
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('$label: $value'),
        Slider(
          value: value.toDouble().clamp(min.toDouble(), max.toDouble()),
          min: min.toDouble(),
          max: max.toDouble(),
          divisions: max - min,
          onChanged: (v) => onChanged(v.round().clamp(min, max)),
        ),
      ],
    );
  }

  Widget _switchTile({
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      value: value,
      onChanged: onChanged,
    );
  }

  Widget _buildCameraPreview(CameraController controller) {
    final size = controller.value.previewSize;
    if (size == null) return CameraPreview(controller);

    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: size.height,
          height: size.width,
          child: CameraPreview(controller),
        ),
      ),
    );
  }

  Widget _chip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text),
    );
  }

  String _presetLabel(VisionPreset preset) {
    switch (preset) {
      case VisionPreset.indoor:
        return 'Indoor';
      case VisionPreset.outdoor:
        return 'Outdoor';
      case VisionPreset.night:
        return 'Night';
      case VisionPreset.fast:
        return 'Fast';
      case VisionPreset.custom:
        return 'Custom';
    }
  }
}
