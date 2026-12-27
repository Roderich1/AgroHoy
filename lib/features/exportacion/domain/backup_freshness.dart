/// Freshness classification for local offline `.zip` backups.
enum BackupFreshnessLevel { none, fresh, stale, missing }

/// Lightweight metadata for a single local `.zip` backup archive.
final class LocalBackupSummary {
  const LocalBackupSummary({
    required this.path,
    required this.fileName,
    required this.modifiedAt,
    required this.sizeBytes,
  });

  final String path;
  final String fileName;
  final DateTime modifiedAt;
  final int sizeBytes;
}

/// Computed freshness state used by `Hoy` and `ExportBackupPage`.
final class BackupFreshnessStatus {
  const BackupFreshnessStatus({
    required this.level,
    this.daysSinceLastBackup,
    this.lastBackupAt,
    this.lastBackupFileName,
    this.lastBackupBytes,
    required this.campaignRecordCount,
    this.recentBackups = const <LocalBackupSummary>[],
  });

  final BackupFreshnessLevel level;
  final int? daysSinceLastBackup;
  final DateTime? lastBackupAt;
  final String? lastBackupFileName;
  final int? lastBackupBytes;
  final int campaignRecordCount;
  final List<LocalBackupSummary> recentBackups;
}

/// Evaluates local backup freshness without false alarms on brand-new campaigns.
BackupFreshnessStatus computeBackupFreshness({
  required List<LocalBackupSummary> backups,
  required int campaignRecordCount,
  required DateTime now,
}) {
  final sorted = backups.toList(growable: true)
    ..sort((a, b) {
      final dateCmp = b.modifiedAt.compareTo(a.modifiedAt);
      if (dateCmp != 0) return dateCmp;
      return b.fileName.compareTo(a.fileName);
    });
  final recent = List<LocalBackupSummary>.unmodifiable(sorted.take(3));

  if (sorted.isNotEmpty) {
    final latest = sorted.first;
    final rawDays = now.difference(latest.modifiedAt).inDays;
    final days = rawDays < 0 ? 0 : rawDays;
    final level = days >= 7
        ? BackupFreshnessLevel.stale
        : BackupFreshnessLevel.fresh;
    return BackupFreshnessStatus(
      level: level,
      daysSinceLastBackup: days,
      lastBackupAt: latest.modifiedAt,
      lastBackupFileName: latest.fileName,
      lastBackupBytes: latest.sizeBytes,
      campaignRecordCount: campaignRecordCount,
      recentBackups: recent,
    );
  }

  return BackupFreshnessStatus(
    level: campaignRecordCount >= 5
        ? BackupFreshnessLevel.missing
        : BackupFreshnessLevel.none,
    campaignRecordCount: campaignRecordCount,
    recentBackups: const <LocalBackupSummary>[],
  );
}
