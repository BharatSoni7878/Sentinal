class CommandModel {
  const CommandModel({
    required this.id,
    required this.triggerPattern,
    required this.actionType,
    required this.responseVariants,
    this.platformConstraints = const <String>[],
    this.priority = 0,
    this.enabled = true,
  });

  final String id;
  final String triggerPattern;
  final String actionType;
  final List<String> responseVariants;
  final List<String> platformConstraints;
  final int priority;
  final bool enabled;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'triggerPattern': triggerPattern,
        'actionType': actionType,
        'responseVariants': responseVariants,
        'platformConstraints': platformConstraints,
        'priority': priority,
        'enabled': enabled,
      };

  factory CommandModel.fromJson(Map<String, dynamic> json) => CommandModel(
        id: (json['id'] ?? '') as String,
        triggerPattern: (json['triggerPattern'] ?? '') as String,
        actionType: (json['actionType'] ?? 'none') as String,
        responseVariants:
            (json['responseVariants'] as List<dynamic>? ?? <dynamic>[])
                .map((e) => e.toString())
                .toList(),
        platformConstraints:
            (json['platformConstraints'] as List<dynamic>? ?? <dynamic>[])
                .map((e) => e.toString())
                .toList(),
        priority: (json['priority'] ?? 0) as int,
        enabled: (json['enabled'] ?? true) as bool,
      );
}
