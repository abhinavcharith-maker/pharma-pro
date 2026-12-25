import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

import '../database/app_database.dart';
import 'backup_export_service.dart';

const String autoBackupTaskName = 'pharmapro_auto_backup_task';
const String autoBackupUniqueName = 'pharmapro_auto_backup_periodic';
const String expiryCheckTaskName = 'pharmapro_expiry_check_task';
const String expiryCheckUniqueName = 'pharmapro_expiry_check_periodic';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task == autoBackupTaskName ||
        task == autoBackupUniqueName ||
        task == Workmanager.iOSBackgroundTask) {
      AppDatabase? db;
      try {
        await AppDatabase.ensureDatabaseSeparation();
        db = AppDatabase();
        final backupService = BackupExportService(db);
        await backupService.performAutomaticBackup();
      } catch (e) {
        return Future.value(false);
      } finally {
        try {
          await db?.close();
        } catch (_) {}
      }
    } else if (task == expiryCheckTaskName) {
      // Native mobile notifications stopped; in-app notifications remain active
      return Future.value(true);
    }
    return Future.value(true);
  });
}

class AutoBackupManager {
  static Timer? _activeUsageTimer;
  static bool _isRunningInAppBackup = false;

  static Future<void> initialize() async {
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        await Workmanager().initialize(callbackDispatcher);
        // Ensure any previously scheduled native mobile notification tasks are cancelled
        await Workmanager().cancelByUniqueName(expiryCheckUniqueName);
      }
    } catch (_) {}
  }

  static Duration getIntervalDuration(int intervalHours) {
    if (intervalHours == -5) {
      return const Duration(minutes: 5);
    } else if (intervalHours <= 0) {
      return const Duration(minutes: 1);
    } else {
      return Duration(hours: intervalHours);
    }
  }

  static String formatInterval(int intervalHours) {
    if (intervalHours == -5) {
      return 'Every 5 Minutes';
    } else if (intervalHours <= 0) {
      return 'Every 1 Minute';
    } else if (intervalHours == 1) {
      return 'Every 1 Hour';
    } else if (intervalHours < 24) {
      return 'Every $intervalHours Hours';
    } else if (intervalHours == 24) {
      return 'Every 1 Day';
    } else if (intervalHours % 24 == 0) {
      return 'Every ${intervalHours ~/ 24} Days';
    } else {
      return 'Every $intervalHours Hours';
    }
  }

  static Future<void> configureSchedule({
    required bool enabled,
    required int intervalHours,
  }) async {
    _activeUsageTimer?.cancel();
    _activeUsageTimer = null;

    if (!Platform.isAndroid && !Platform.isIOS) return;

    try {
      if (enabled) {
        if (intervalHours == -5) {
          // 5-minute interval for active real-time usage (Default)
          _runInAppBackup();
          _activeUsageTimer = Timer.periodic(const Duration(minutes: 5), (_) {
            _runInAppBackup();
          });

          // WorkManager minimum periodic frequency is 15 minutes by Android OS limitations
          await Workmanager().registerPeriodicTask(
            autoBackupUniqueName,
            autoBackupTaskName,
            frequency: const Duration(minutes: 15),
            existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
            constraints: Constraints(networkType: NetworkType.notRequired),
          );
        } else if (intervalHours <= 0) {
          // 1-minute interval for active real-time usage (§14)
          _runInAppBackup();
          _activeUsageTimer = Timer.periodic(const Duration(minutes: 1), (_) {
            _runInAppBackup();
          });

          // WorkManager minimum periodic frequency is 15 minutes by Android OS limitations
          await Workmanager().registerPeriodicTask(
            autoBackupUniqueName,
            autoBackupTaskName,
            frequency: const Duration(minutes: 15),
            existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
            constraints: Constraints(networkType: NetworkType.notRequired),
          );
        } else {
          await Workmanager().registerPeriodicTask(
            autoBackupUniqueName,
            autoBackupTaskName,
            frequency: Duration(hours: intervalHours),
            existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
            constraints: Constraints(networkType: NetworkType.notRequired),
          );
        }
      } else {
        await Workmanager().cancelByUniqueName(autoBackupUniqueName);
      }
    } catch (_) {}
  }

  static void _runInAppBackup() async {
    if (_isRunningInAppBackup) return;
    _isRunningInAppBackup = true;
    try {
      final db = AppDatabase();
      final backupService = BackupExportService(db);
      await backupService.performAutomaticBackup();
      // Do not close db as it is the shared database instance in the main isolate
    } catch (e) {
      debugPrint('Active usage auto-backup error: $e');
    } finally {
      _isRunningInAppBackup = false;
    }
  }
}
