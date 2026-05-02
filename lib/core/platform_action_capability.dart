import 'package:flutter/foundation.dart';

/// Phone/tablet targets only (Android + iOS). Native app-opening / calling is implemented on Android.
/// Windows/desktop: voice via mic works; passive wake listening is Android-only.
class PlatformActionCapability {
  bool get supportsPhoneActions => defaultTargetPlatform == TargetPlatform.android;
  bool get supportsVoiceInput => true;
  bool get supportsPassiveWakeListening => defaultTargetPlatform == TargetPlatform.android;
}
