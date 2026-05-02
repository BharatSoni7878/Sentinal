import 'dart:async';

import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';

import 'core/env_bootstrap.dart';
import 'home_screen.dart';

/// Nothing async before [runApp] — avoids Android stuck on splash / predraw.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SentinalApp());
  Future<void>.microtask(() async {
    await loadAppEnv();
    await _initFirebaseAfterUi();
  });
}

Future<void> _initFirebaseAfterUi() async {
  try {
    if (Firebase.apps.isNotEmpty) return;
    await Firebase.initializeApp().timeout(const Duration(seconds: 4));
  } catch (_) {}
}

class SentinalApp extends StatelessWidget {
  const SentinalApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sentinal',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: false,
        scaffoldBackgroundColor: Colors.black,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
      ),
      home: const HomeScreen(),
    );
  }
}
