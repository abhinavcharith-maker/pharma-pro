import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../database/app_database.dart';
import '../routing/app_router.dart';
import '../utils/indian_date_formatter.dart';

/// Native mobile notification service for medicine expiry management (§5, §15, §16)
///
/// Provides 100% offline-first local Android notifications for:
/// - "Medicine Expiring Soon"
/// - "Medicine Expired"
///
/// Features:
/// - Android 13+ runtime permission request & checks
/// - Strict calendar-day IST expiry evaluation
/// - Local file-backed deduplication (prevents duplicate spam on app restart/resume)
/// - Background task integration via Workmanager
/// - Notification tap navigation to relevant medicine and batch
class NotificationService {
  static final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  static const String channelId = 'pharma_expiry_alerts';
  static const String channelName = 'Medicine Expiry Alerts';
  static const String channelDesc =
      'Alerts for expiring and expired medicine batches';

  static bool _isInitialized = false;
  static Map<String, dynamic> _dedupCache = {};
  static bool _dedupLoaded = false;

  /// Visible for testing to mock platform notifications in headless test environments.
  @visibleForTesting
  static bool isTestMode = false;

  /// Android notification channel setup
  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    channelId,
    channelName,
    description: channelDesc,
    importance: Importance.high,
    playSound: true,
    enableVibration: true,
  );

  /// Initializes the local notification plugin and configures notification channels.
  static Future<void> initialize() async {
    if (_isInitialized) return;
    if (isTestMode) {
      await _loadDedupState();
      _isInitialized = true;
      return;
    }

    try {
      const AndroidInitializationSettings androidSettings =
          AndroidInitializationSettings('@mipmap/ic_launcher');

      const DarwinInitializationSettings darwinSettings =
          DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          );

      const InitializationSettings settings = InitializationSettings(
        android: androidSettings,
        iOS: darwinSettings,
        macOS: darwinSettings,
      );

      await _localNotifications.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: _onNotificationTapped,
      );

      if (Platform.isAndroid) {
        final androidImpl = _localNotifications
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        await androidImpl?.createNotificationChannel(_channel);
        try {
          await _localNotifications.cancelAll();
        } catch (_) {}
      }

      try {
        tz.initializeTimeZones();
        tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
      } catch (_) {}

      await _loadDedupState();
      _isInitialized = true;
    } catch (e) {
      debugPrint('NotificationService.initialize error: $e');
    }
  }

  /// Handles user tapping a notification.
  @pragma('vm:entry-point')
  static void _onNotificationTapped(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;

    try {
      final data = jsonDecode(payload) as Map<String, dynamic>;
      final route = data['route'] as String?;
      if (route != null && route.isNotEmpty) {
        appRouter.push(route);
      }
    } catch (e) {
      debugPrint('Error handling notification tap payload: $e');
      appRouter.go('/stock');
    }
  }

  /// Requests notification permission from the operating system.
  /// Native mobile system status-bar notifications are disabled per requirements; returns false without showing any OS dialogs.
  static Future<bool> requestPermission() async {
    return false;
  }

  /// Checks if notification permission is currently granted.
  static Future<bool> areNotificationsEnabled() async {
    return false;
  }

  /// File-backed persistent deduplication state storage.
  static Future<File?> _getDedupFile() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      return File('${dir.path}/expiry_notifications_dedup.json');
    } catch (_) {
      return null;
    }
  }

  static Future<void> _loadDedupState() async {
    if (_dedupLoaded) return;
    try {
      final file = await _getDedupFile();
      if (file != null && await file.exists()) {
        final content = await file.readAsString();
        _dedupCache = jsonDecode(content) as Map<String, dynamic>;
      }
      _dedupLoaded = true;
    } catch (e) {
      _dedupCache = {};
      _dedupLoaded = true;
    }
  }

  static Future<void> _saveDedupState() async {
    try {
      final file = await _getDedupFile();
      if (file != null) {
        await file.writeAsString(jsonEncode(_dedupCache), flush: true);
      }
    } catch (_) {}
  }

  /// Resets deduplication history after restore or when requested.
  static Future<void> resetDeduplicationHistory() async {
    _dedupCache.clear();
    await _saveDedupState();
  }

  /// Cancels scheduled alarms and clears dedup state when a batch is deleted or depleted.
  static Future<void> cancelBatchExpiryNotifications(int batchId) async {
    _dedupCache.remove('batch_$batchId');
    if (isTestMode || !_isInitialized) return;
    try {
      await _localNotifications.cancel(id: 1000000 + batchId);
      await _localNotifications.cancel(id: 2000000 + batchId);
      await _saveDedupState();
    } catch (e) {
      debugPrint('Error canceling batch notifications ($batchId): $e');
    }
  }

  /// Schedules offline exact alarm notifications for a batch (Expiring Soon & Expired).
  /// Mobile system alarm notifications are disabled per user requirements.
  /// In-app notifications remain active via the notification bell icon and tab screen.
  static Future<void> scheduleBatchNotifications({
    required int batchId,
    required String medicineName,
    required String batchNumber,
    required DateTime expiryDate,
    required int reminderDays,
  }) async {
    return;
  }

  /// Evaluates all medicine batches and standalone expiry records in the database,
  /// triggering native notifications for expiring soon and expired items with deduplication.
  static Future<int> checkAndTriggerExpiryNotifications(AppDatabase db) async {
    await initialize();
    await _loadDedupState();

    final now = IndianDateFormatter.toIst(DateTime.now());
    int triggeredCount = 0;

    try {
      final allMeds = await db.getMedicinesWithStock();
      final standaloneRecords = await db.getAllStandaloneExpiryRecords();

      // 1. Process regular medicine batches
      for (final item in allMeds) {
        final med = item.medicine;
        for (final b in item.batches) {
          // Ignore depleted batches or non-alertable staged/synthetic batches
          if (b.quantity <= 0 || !AppDatabase.isAlertableBatch(b)) {
            continue;
          }

          final batchKey = 'batch_${b.id}';
          final isExpired = IndianDateFormatter.isBatchExpired(
            b.expiryDate,
            now,
          );
          final isExpiringSoon =
              !isExpired &&
              IndianDateFormatter.isBatchExpiringSoon(
                b.expiryDate,
                b.reminderDays,
                now,
              );

          if (!isExpired && !isExpiringSoon) {
            // Normal status — clean any old dedup state and schedule future alarms
            _dedupCache.remove(batchKey);
            await scheduleBatchNotifications(
              batchId: b.id,
              medicineName: med.name,
              batchNumber: b.batchNumber,
              expiryDate: b.expiryDate,
              reminderDays: b.reminderDays,
            );
            continue;
          }

          final currentStatus = isExpired ? 'expired' : 'expiring_soon';
          final expiryFormatted = IndianDateFormatter.formatMonthYear(
            b.expiryDate,
          );

          // Check if already notified for this exact status and expiry date
          final previousRecord = _dedupCache[batchKey] as Map<String, dynamic>?;
          if (previousRecord != null) {
            final prevStatus = previousRecord['status'];
            final prevExpiry = previousRecord['expiry'];
            if (prevStatus == currentStatus && prevExpiry == expiryFormatted) {
              // Already alerted pharmacy owner for this status and expiry
              continue;
            }
          }

          // Trigger native notification
          final notifId = isExpired ? (b.id * 10 + 2) : (b.id * 10 + 1);
          final medTitle = med.name;
          final qtyUnits = b.quantity.toInt();

          final String title;
          final String body;
          final String route;

          if (isExpired) {
            title = 'Medicine Expired';
            body =
                '$medTitle — Batch ${b.batchNumber} has expired ($expiryFormatted). Remaining quantity: $qtyUnits units.';
            route = '/notifications?category=expired';
          } else {
            title = 'Medicine Expiring Soon';
            body =
                '$medTitle — Batch ${b.batchNumber} is approaching expiry ($expiryFormatted). Remaining quantity: $qtyUnits units.';
            route = '/notifications?category=expiringSoon';
          }

          final payload = jsonEncode({
            'type': 'batch_expiry',
            'status': currentStatus,
            'batchId': b.id,
            'medicineId': med.id,
            'batchNumber': b.batchNumber,
            'route': route,
          });

          await _showNotification(
            id: notifId,
            title: title,
            body: body,
            payload: payload,
          );

          _dedupCache[batchKey] = {
            'status': currentStatus,
            'expiry': expiryFormatted,
            'quantity': b.quantity,
            'notifiedAt': now.toIso8601String(),
          };
          if (!isExpired) {
            await scheduleBatchNotifications(
              batchId: b.id,
              medicineName: med.name,
              batchNumber: b.batchNumber,
              expiryDate: b.expiryDate,
              reminderDays: b.reminderDays,
            );
          }
          triggeredCount++;
        }
      }

      // 2. Process standalone expiry records
      for (final s in standaloneRecords) {
        final recordKey = 'standalone_${s.id}';
        final isExpired = IndianDateFormatter.isBatchExpired(s.expiryDate, now);
        final isExpiringSoon =
            !isExpired &&
            IndianDateFormatter.isBatchExpiringSoon(
              s.expiryDate,
              s.reminderDays,
              now,
            );

        if (!isExpired && !isExpiringSoon) {
          _dedupCache.remove(recordKey);
          continue;
        }

        final currentStatus = isExpired ? 'expired' : 'expiring_soon';
        final expiryFormatted = IndianDateFormatter.formatMonthYear(
          s.expiryDate,
        );

        final previousRecord = _dedupCache[recordKey] as Map<String, dynamic>?;
        if (previousRecord != null) {
          final prevStatus = previousRecord['status'];
          final prevExpiry = previousRecord['expiry'];
          if (prevStatus == currentStatus && prevExpiry == expiryFormatted) {
            continue;
          }
        }

        final notifId = isExpired
            ? (1000000 + s.id * 10 + 2)
            : (1000000 + s.id * 10 + 1);

        final String title;
        final String body;
        final String route;

        if (isExpired) {
          title = 'Medicine Expired';
          body =
              '${s.medicineName} — Batch ${s.batchNumber} has expired ($expiryFormatted).';
          route = '/notifications?category=expired';
        } else {
          title = 'Medicine Expiring Soon';
          body =
              '${s.medicineName} — Batch ${s.batchNumber} is approaching expiry ($expiryFormatted).';
          route = '/notifications?category=expiringSoon';
        }

        final payload = jsonEncode({
          'type': 'standalone_expiry',
          'status': currentStatus,
          'recordId': s.id,
          'batchNumber': s.batchNumber,
          'route': route,
        });

        await _showNotification(
          id: notifId,
          title: title,
          body: body,
          payload: payload,
        );

        _dedupCache[recordKey] = {
          'status': currentStatus,
          'expiry': expiryFormatted,
          'notifiedAt': now.toIso8601String(),
        };
        triggeredCount++;
      }

      if (triggeredCount > 0) {
        await _saveDedupState();
      }
    } catch (e) {
      debugPrint('Error during expiry notification check: $e');
    }

    return triggeredCount;
  }

  /// Native mobile system/status-bar notifications are stopped per user requirements.
  /// In-app notifications remain active via the notification bell icon and tab screen.
  static Future<void> _showNotification({
    required int id,
    required String title,
    required String body,
    required String payload,
  }) async {
    return;
  }
}
