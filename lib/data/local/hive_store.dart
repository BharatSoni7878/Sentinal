import 'package:hive_flutter/hive_flutter.dart';

class HiveStore {
  static const String interactionsBoxName = 'interactions_box';
  static const String commandsBoxName = 'commands_box';
  static const String auditsBoxName = 'audits_box';
  static const String memoryBoxName = 'memory_box';
  static const String chatHistoryBoxName = 'chat_history_box';

  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    await Hive.initFlutter();
    await Future.wait(<Future<void>>[
      Hive.openBox<Map>(interactionsBoxName),
      Hive.openBox<Map>(commandsBoxName),
      Hive.openBox<Map>(auditsBoxName),
      Hive.openBox<String>(memoryBoxName),
      Hive.openBox<Map>(chatHistoryBoxName),
    ]);
    _initialized = true;
  }

  Box<Map> interactionsBox() => Hive.box<Map>(interactionsBoxName);
  Box<Map> commandsBox() => Hive.box<Map>(commandsBoxName);
  Box<Map> auditsBox() => Hive.box<Map>(auditsBoxName);
  Box<String> memoryBox() => Hive.box<String>(memoryBoxName);
  Box<Map> chatHistoryBox() => Hive.box<Map>(chatHistoryBoxName);
}
