import 'package:firebase_remote_config/firebase_remote_config.dart';

class RemoteConfigService {
  FirebaseRemoteConfig? _remoteConfig;
  bool _enabled = false;
  bool _ready = false;

  Future<void> configure({required bool enabled}) async {
    _enabled = enabled;
    if (!_enabled) return;
    try {
      _remoteConfig = FirebaseRemoteConfig.instance;
      await _remoteConfig!.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: const Duration(seconds: 8),
          minimumFetchInterval: const Duration(minutes: 30),
        ),
      );
      await _remoteConfig!.setDefaults(<String, dynamic>{
        'assistant_autoupgrade_enabled': false,
        'assistant_cloud_fallback_enabled': false,
        'assistant_cloud_function_name': 'assistantReply',
      });
      await _remoteConfig!.fetchAndActivate();
      _ready = true;
    } catch (_) {
      _ready = false;
    }
  }

  bool get autoUpgradeEnabled =>
      _enabled &&
      _ready &&
      (_remoteConfig?.getBool('assistant_autoupgrade_enabled') ?? false);
  bool get cloudFallbackEnabled =>
      _enabled &&
      _ready &&
      (_remoteConfig?.getBool('assistant_cloud_fallback_enabled') ?? false);

  String get cloudFunctionName {
    if (!_enabled || !_ready) return 'assistantReply';
    final value = _remoteConfig?.getString('assistant_cloud_function_name') ?? '';
    return value.trim().isEmpty ? 'assistantReply' : value.trim();
  }
}
