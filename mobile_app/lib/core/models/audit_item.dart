enum ActivityType { all, alerts, device }

class AuditItem {
  final String id;
  final String titleKey;
  final String subtitleKey;
  final ActivityType type;
  final bool isToday;

  const AuditItem({
    required this.id,
    required this.titleKey,
    required this.subtitleKey,
    required this.type,
    this.isToday = true,
  });
}
