import 'package:flutter/foundation.dart';

/// Phone/tablet targets only (Android + iOS). Native app-opening / calling is implemented on Android.
class PlatformActionCapability {
  bool get supportsPhoneActions => defaultTargetPlatform == TargetPlatform.android;
  bool get supportsVoiceInput => true;
  bool get supportsPassiveWakeListening => true;
}
