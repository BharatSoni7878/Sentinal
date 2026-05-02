import 'package:flutter/services.dart';

class DeviceActionService {
  static const MethodChannel _channel = MethodChannel('sentinal/device_actions');

  Future<bool> openApp(String packageName) async {
    try {
      final success = await _channel.invokeMethod<bool>(
        'openApp',
        <String, dynamic>{'packageName': packageName},
      );
      return success ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openAppByName(String appName) async {
    try {
      final success = await _channel.invokeMethod<bool>(
        'openAppByName',
        <String, dynamic>{'appName': appName},
      );
      return success ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> callPhone(String phoneNumber) async {
    try {
      final success = await _channel.invokeMethod<bool>(
        'callPhone',
        <String, dynamic>{'phoneNumber': phoneNumber},
      );
      return success ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<List<String>> listInstalledApps() async {
    try {
      final apps = await _channel.invokeMethod<List<dynamic>>('listInstalledApps');
      if (apps == null) return <String>[];
      return apps.map((e) => e.toString()).toList();
    } catch (_) {
      return <String>[];
    }
  }
}
