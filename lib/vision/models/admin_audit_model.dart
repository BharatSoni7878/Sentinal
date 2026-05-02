class AdminAuditModel {
  const AdminAuditModel({
    required this.id,
    required this.actor,
    required this.action,
    required this.details,
    required this.createdAtMs,
  });

  final String id;
  final String actor;
  final String action;
  final String details;
  final int createdAtMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'actor': actor,
        'action': action,
        'details': details,
        'createdAtMs': createdAtMs,
      };

  factory AdminAuditModel.fromJson(Map<String, dynamic> json) => AdminAuditModel(
        id: (json['id'] ?? '') as String,
        actor: (json['actor'] ?? 'admin') as String,
        action: (json['action'] ?? '') as String,
        details: (json['details'] ?? '') as String,
        createdAtMs: (json['createdAtMs'] ?? 0) as int,
      );
}
