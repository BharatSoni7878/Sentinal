import '../../models/command_model.dart';
import 'hive_store.dart';

class CommandRepository {
  CommandRepository(this._store);

  final HiveStore _store;

  Future<void> initDefaults() async {
    await _store.init();
    final box = _store.commandsBox();
    if (box.isNotEmpty) return;

    final defaults = <CommandModel>[
      const CommandModel(
        id: 'open_whatsapp',
        triggerPattern: 'open whatsapp',
        actionType: 'open_app',
        responseVariants: <String>['Opening WhatsApp'],
        priority: 100,
      ),
      const CommandModel(
        id: 'open_instagram',
        triggerPattern: 'open instagram',
        actionType: 'open_app',
        responseVariants: <String>['Opening Instagram'],
        priority: 90,
      ),
      const CommandModel(
        id: 'list_apps',
        triggerPattern: 'list installed apps',
        actionType: 'list_apps',
        responseVariants: <String>['Checking installed apps now.'],
        priority: 80,
      ),
    ];

    for (final command in defaults) {
      await box.put(command.id, command.toJson());
    }
  }

  Future<List<CommandModel>> getAll() async {
    await _store.init();
    return _store.commandsBox().values
        .map((raw) => CommandModel.fromJson(Map<String, dynamic>.from(raw)))
        .toList()
      ..sort((a, b) => b.priority.compareTo(a.priority));
  }

  Future<void> upsert(CommandModel command) async {
    await _store.init();
    await _store.commandsBox().put(command.id, command.toJson());
  }

  Future<void> delete(String id) async {
    await _store.init();
    await _store.commandsBox().delete(id);
  }
}
