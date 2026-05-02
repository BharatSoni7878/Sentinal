import '../models/admin_audit_model.dart';

class SelfImproveSuggestion {
  const SelfImproveSuggestion({
    required this.id,
    required this.title,
    required this.reason,
    required this.proposedDiffSummary,
    required this.createdAtMs,
  });

  final String id;
  final String title;
  final String reason;
  final String proposedDiffSummary;
  final int createdAtMs;
}

class SelfImproveManager {
  final List<SelfImproveSuggestion> _queue = <SelfImproveSuggestion>[];
  final List<AdminAuditModel> _auditLog = <AdminAuditModel>[];

  List<SelfImproveSuggestion> get queue => List<SelfImproveSuggestion>.unmodifiable(_queue);
  List<AdminAuditModel> get auditLog => List<AdminAuditModel>.unmodifiable(_auditLog);

  void enqueueSuggestion(SelfImproveSuggestion suggestion) {
    _queue.insert(0, suggestion);
    _auditLog.insert(
      0,
      AdminAuditModel(
        id: 'audit_${suggestion.id}',
        actor: 'system',
        action: 'enqueue_suggestion',
        details: suggestion.title,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  void markApplied(String suggestionId, {required String actor}) {
    _queue.removeWhere((s) => s.id == suggestionId);
    _auditLog.insert(
      0,
      AdminAuditModel(
        id: 'audit_apply_$suggestionId',
        actor: actor,
        action: 'apply_suggestion',
        details: suggestionId,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  void markRejected(String suggestionId, {required String actor}) {
    _queue.removeWhere((s) => s.id == suggestionId);
    _auditLog.insert(
      0,
      AdminAuditModel(
        id: 'audit_reject_$suggestionId',
        actor: actor,
        action: 'reject_suggestion',
        details: suggestionId,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }
}
