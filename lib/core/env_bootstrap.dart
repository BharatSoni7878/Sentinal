import 'dart:io' as io;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, kIsWeb;
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Fills empty keys from `dart-define` / `--dart-define-from-file` (compile-time) when `.env` is missing on device.
void _mergeCompileTimeDefinesIntoDotenv() {
  void putIfEmpty(String name, String value) {
    if (value.trim().isEmpty) return;
    final cur = dotenv.env[name];
    if (cur != null && cur.trim().isNotEmpty) return;
    dotenv.env[name] = value.trim();
  }

  const keys = <String>[
    'AI_PROVIDER',
    'AI_PROVIDER_ORDER',
    'AI_PROXY_URL',
    'AI_API_KEY',
    'OPENAI_API_KEY',
    'GEMINI_API_KEY',
    'OPENROUTER_API_KEY',
    'GROQ_API_KEY',
    'OPENAI_MODEL',
    'GEMINI_MODEL',
    'OPENROUTER_MODEL',
    'GROQ_MODEL',
    'ADMIN_PANEL_PIN',
  ];
  for (final k in keys) {
    putIfEmpty(k, String.fromEnvironment(k, defaultValue: ''));
  }
}

/// Single-flight load so [HomeScreen] can await env before AI runs (avoids racing [main]'s microtask).
Future<void>? _envLoadFuture;

Future<void> loadAppEnv() {
  return _envLoadFuture ??= _loadAppEnvOnce();
}

/// After a failed [dotenv.load], the package is **not** initialized; reading [dotenv.env] throws
/// [NotInitializedError]. Establish an empty map so the rest of the app can read [dotenv.env].
void _ensureDotenvInitialized() {
  try {
    dotenv.env;
  } catch (_) {
    try {
      dotenv.testLoad(fileInput: '');
    } catch (_) {}
  }
}

Future<void> _loadAppEnvOnce() async {
  try {
    // With `.env` listed in pubspec assets, this works on Android/iOS. Desktop also reads File('.env') below.
    await dotenv.load(fileName: '.env');
  } catch (_) {}
  _ensureDotenvInitialized();

  if (dotenv.env.isEmpty && !kIsWeb) {
    try {
      if (io.Platform.isWindows || io.Platform.isLinux || io.Platform.isMacOS) {
        final file = io.File('.env');
        if (await file.exists()) {
          dotenv.testLoad(fileInput: await file.readAsString());
        }
      }
    } catch (_) {}
  }
  // Picks up --dart-define / --dart-define-from-file for any key still empty after asset/file load.
  _mergeCompileTimeDefinesIntoDotenv();

  if (kDebugMode &&
      dotenv.env.isEmpty &&
      !kIsWeb &&
      (io.Platform.isAndroid || io.Platform.isIOS)) {
    debugPrint(
      '[Sentinal] No env vars loaded — add `.env` as in pubspec assets or run with '
      '--dart-define-from-file=.env',
    );
  }
}
