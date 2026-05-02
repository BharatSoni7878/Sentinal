import '../data/local/hive_store.dart';
import '../models/interaction_model.dart';

class LearningEngine {
  LearningEngine(this._store);

  final HiveStore _store;

  Future<void> logInteraction(InteractionModel interaction) async {
    await _store.init();
    await _store.interactionsBox().put(interaction.id, interaction.toJson());
  }

  Future<List<InteractionModel>> recent({int limit = 50}) async {
    await _store.init();
    final all = _store.interactionsBox().values
        .map((raw) => InteractionModel.fromJson(Map<String, dynamic>.from(raw)))
        .toList()
      ..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    return all.take(limit).toList();
  }

  Future<InteractionModel?> findSimilarInput(String input) async {
    final normalized = _normalize(input);
    if (normalized.isEmpty) return null;
    final items = await recent(limit: 120);
    InteractionModel? best;
    var bestScore = 0.0;
    for (final item in items) {
      final old = _normalize(item.input);
      if (old == normalized) return item;
      if (old.contains(normalized) || normalized.contains(old)) return item;
      final score = _jaccardWordScore(old, normalized);
      if (score > bestScore) {
        bestScore = score;
        best = item;
      }
    }
    if (bestScore >= 0.6) return best;
    return null;
  }

  String _normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').trim();

  double _jaccardWordScore(String a, String b) {
    final sa = a.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toSet();
    final sb = b.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toSet();
    if (sa.isEmpty || sb.isEmpty) return 0;
    final inter = sa.intersection(sb).length;
    final union = sa.union(sb).length;
    return union == 0 ? 0 : inter / union;
  }
}
