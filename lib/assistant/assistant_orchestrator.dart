import '../core/platform_action_capability.dart';
import '../services/contacts_service.dart';
import '../services/device_action_service.dart';
import 'assistant_brain.dart';

class AssistantExecutionResult {
  const AssistantExecutionResult({
    required this.response,
    required this.actionResult,
  });

  final String response;
  final String actionResult;
}

class AssistantOrchestrator {
  AssistantOrchestrator({
    required AssistantBrain brain,
    required DeviceActionService deviceActionService,
    required ContactsService contactsService,
    required PlatformActionCapability capability,
  })  : _brain = brain,
        _deviceActionService = deviceActionService,
        _contactsService = contactsService,
        _capability = capability;

  final AssistantBrain _brain;
  final DeviceActionService _deviceActionService;
  final ContactsService _contactsService;
  final PlatformActionCapability _capability;

  Future<AssistantDecision> decide(String input) => _brain.processSpeech(input);

  Future<AssistantExecutionResult> execute(AssistantDecision decision) async {
    var response = decision.response;
    var result = 'none';

    switch (decision.action) {
      case AssistantActionType.openApp:
        if (!_capability.supportsPhoneActions) {
          response = 'App opening is available on Android phone only.';
          result = 'unsupported_platform';
          break;
        }
        final target = (decision.appPackage ?? '').trim();
        bool opened = false;
        if (target.contains('.')) {
          opened = await _deviceActionService.openApp(target);
        } else if (target.isNotEmpty) {
          opened = await _deviceActionService.openAppByName(target);
        }
        if (!opened) {
          response = 'I could not find that app on your phone.';
          result = 'app_not_found';
        } else {
          result = 'opened_app';
        }
        break;
      case AssistantActionType.callContact:
        if (!_capability.supportsPhoneActions) {
          response = 'Calling is available on Android phone only.';
          result = 'unsupported_platform';
          break;
        }
        final raw = (decision.contactName ?? '').trim().toLowerCase();
        if (raw.isEmpty) {
          response = 'Which person should I call?';
          result = 'missing_target';
          break;
        }
        var number = _extractPhoneNumber(raw);
        if (number.isEmpty) {
          final hasPermission = await _contactsService.hasPermission();
          if (!hasPermission) {
            response = 'Please allow contacts permission to make name-based calls.';
            result = 'contacts_permission_denied';
            break;
          }
          number = _contactsService.findPhoneBySpokenName(raw) ?? '';
        }
        if (number.isEmpty) {
          response = 'Which person should I call?';
          result = 'contact_not_found';
          break;
        }
        final ok = await _deviceActionService.callPhone(number);
        if (!ok) {
          response = 'I could not place that call. Check phone permission.';
          result = 'call_failed';
        } else {
          result = 'call_started';
        }
        break;
      case AssistantActionType.listInstalledApps:
        final apps = await _deviceActionService.listInstalledApps();
        if (apps.isEmpty) {
          response = 'I could not read installed apps right now.';
          result = 'list_failed';
        } else {
          final preview = apps.take(12).join(', ');
          response =
              'You have ${apps.length} apps. Some are: $preview. Say open and the app name.';
          result = 'listed_apps';
        }
        break;
      case AssistantActionType.none:
        result = 'responded';
        break;
    }

    return AssistantExecutionResult(response: response, actionResult: result);
  }

  Future<void> logOutcome({
    required String input,
    required AssistantDecision decision,
    required String actionResult,
    required double confidence,
  }) =>
      _brain.logOutcome(
        input: input,
        decision: decision,
        actionResult: actionResult,
        confidence: confidence,
      );

  AssistantDecision onActiveModeTimeout() => _brain.onActiveModeTimeout();
  AssistantDecision enterActiveMode() => _brain.enterActiveMode();
  bool get isActiveListeningMode => _brain.isActiveListeningMode;

  String _extractPhoneNumber(String input) {
    final digits = input.replaceAll(RegExp(r'[^0-9+]'), '');
    return digits.length >= 7 ? digits : '';
  }
}
