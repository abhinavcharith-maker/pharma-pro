import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../routing/app_router.dart';

/// Models an incoming external backup file intent (from WhatsApp, Files, etc.).
class ExternalBackupIntent {
  final String path;
  final String? fileName;

  const ExternalBackupIntent({required this.path, this.fileName});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExternalBackupIntent &&
          runtimeType == other.runtimeType &&
          path == other.path &&
          fileName == other.fileName;

  @override
  int get hashCode => path.hashCode ^ (fileName?.hashCode ?? 0);
}

/// Provider that exposes active incoming backup intent so that the Restore workflow
/// can be accessed BEFORE the application password lock screen (§7, §8).
final incomingBackupIntentProvider = StateProvider<ExternalBackupIntent?>(
  (ref) => null,
);

/// Service that coordinates Android external backup file intents (e.g. from WhatsApp, Files).
/// Ensures:
/// 1. File path and metadata are safely received from Android.
/// 2. Duplicate processing across cold-start, resume, and lifecycle re-creations is prevented.
/// 3. Navigation leads directly to the Restore Backup workflow (/backup) BEFORE password lock.
class ExternalBackupService {
  static const MethodChannel _storageChannel = MethodChannel(
    'com.pharmacy.pro/storage',
  );

  static bool _initialized = false;
  static String? _lastHandledPath;
  static DateTime? _lastHandledTime;

  /// Observable notifier for immediate reactive updates in UI layers
  static final ValueNotifier<ExternalBackupIntent?> pendingBackupNotifier =
      ValueNotifier(null);

  /// Initializes listening for external backup intents (WhatsApp / File Managers).
  static void initialize() {
    if (_initialized) return;
    _initialized = true;

    if (!Platform.isAndroid) return;

    _storageChannel.setMethodCallHandler((call) async {
      if (call.method == 'onExternalBackupReceived') {
        final data = call.arguments;
        if (data is Map) {
          final path = data['path']?.toString();
          final fileName = data['fileName']?.toString();
          if (path != null && path.isNotEmpty) {
            handleExternalBackup(path: path, fileName: fileName);
          }
        }
      }
    });

    // Check for cold-start pending backup after first frame render
    WidgetsBinding.instance.addPostFrameCallback((_) {
      checkPendingBackup();
    });
  }

  /// Synchronously or asynchronously queries cold-start pending backup from Android native layer
  static Future<ExternalBackupIntent?> getInitialPendingBackup() async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _storageChannel.invokeMethod<Map>(
        'getPendingExternalBackup',
      );
      if (res != null) {
        final path = res['path']?.toString();
        final fileName = res['fileName']?.toString();
        if (path != null && path.isNotEmpty) {
          final intent = ExternalBackupIntent(path: path, fileName: fileName);
          pendingBackupNotifier.value = intent;
          return intent;
        }
      }
    } catch (e) {
      debugPrint('ExternalBackupService getInitialPendingBackup error: $e');
    }
    return null;
  }

  /// Checks if an external backup file was passed on cold-start or while in background.
  static Future<void> checkPendingBackup() async {
    if (!Platform.isAndroid) return;
    // Cold-start intents are consumed early in main() via getInitialPendingBackup(),
    // which stores them in pendingBackupNotifier before the router is mounted.
    final alreadyCaptured = pendingBackupNotifier.value;
    if (alreadyCaptured != null && alreadyCaptured.path.isNotEmpty) {
      handleExternalBackup(
        path: alreadyCaptured.path,
        fileName: alreadyCaptured.fileName,
      );
      return;
    }
    try {
      final res = await _storageChannel.invokeMethod<Map>(
        'getPendingExternalBackup',
      );
      if (res != null) {
        final path = res['path']?.toString();
        final fileName = res['fileName']?.toString();
        if (path != null && path.isNotEmpty) {
          handleExternalBackup(path: path, fileName: fileName);
        }
      }
    } catch (e) {
      debugPrint('ExternalBackupService checkPendingBackup error: $e');
    }
  }

  /// Routes directly to the Restore Backup screen (/backup) with the loaded backup file.
  /// Enforces duplicate suppression within 1.5 seconds.
  static void handleExternalBackup({required String path, String? fileName}) {
    final now = DateTime.now();
    if (_lastHandledPath == path &&
        _lastHandledTime != null &&
        now.difference(_lastHandledTime!) <
            const Duration(milliseconds: 1500)) {
      debugPrint('ExternalBackupService: Ignored duplicate intent for $path');
      return;
    }
    _lastHandledPath = path;
    _lastHandledTime = now;

    final intent = ExternalBackupIntent(path: path, fileName: fileName);
    pendingBackupNotifier.value = intent;

    debugPrint(
      'ExternalBackupService: Navigating to restore screen for $path ($fileName)',
    );

    try {
      appRouter.go(
        '/backup?ts=${now.millisecondsSinceEpoch}',
        extra: {'path': path, 'fileName': fileName},
      );
    } catch (e) {
      debugPrint('ExternalBackupService routing error: $e');
    }
  }

  /// Clears the active pending backup intent once restored or dismissed
  static void clearPendingBackup() {
    pendingBackupNotifier.value = null;
    try {
      if (Platform.isAndroid) {
        _storageChannel.invokeMethod('clearPendingExternalBackup');
      }
    } catch (_) {}
  }

  /// Reset internal state for testing
  @visibleForTesting
  static void resetForTesting() {
    _initialized = false;
    _lastHandledPath = null;
    _lastHandledTime = null;
    pendingBackupNotifier.value = null;
  }
}
