import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../config/activation_config.dart';
import '../database/app_database.dart';
import '../models/activation_models.dart';
import 'activation_service.dart';
import 'device_clock_service.dart';
import 'entitlement_storage.dart';

/// Centralized state provider tracking the application's current license state.
final licenseStateProvider = StateProvider<LicenseState>(
  (ref) => LicenseState.notActivated,
);

/// Centralized provider tracking offline-computed plan expiry countdown.
final subscriptionCountdownProvider = FutureProvider<PlanExpiryCountdown?>((
  ref,
) async {
  ref.watch(licenseStateProvider);
  return LicenseManager.getSubscriptionCountdown();
});

/// Centralized licensing & entitlement manager.
/// The single source of truth for offline verification, clock-tamper detection,
/// entitlement synchronization, and access control.
class LicenseManager {
  static const Duration _clockSkewTolerance = Duration(seconds: 30);
  static DateTime? _lastSyncAttempt;
  static const Duration _periodicSyncInterval = Duration(minutes: 20);

  static Timer? _runtimeTimer;
  static void Function(LicenseState)? _runtimeListener;
  static Timer? _periodicSyncTimer;

  /// Starts the lightweight runtime expiration engine (1-second tick by default).
  /// Authoritatively checks expiration using Android monotonic elapsedRealtime
  /// and anti-clock-rollback protection.
  static void startRuntimeWatcher({
    required void Function(LicenseState) onStateChanged,
    AppDatabase? db,
    Duration interval = const Duration(seconds: 1),
  }) {
    _runtimeTimer?.cancel();
    _runtimeListener = onStateChanged;
    _runtimeTimer = Timer.periodic(interval, (_) async {
      try {
        final entitlement = await EntitlementStorage.getEntitlement();
        if (entitlement != null) {
          if (entitlement.isPermanentlyPaid) {
            _runtimeTimer?.cancel();
            _runtimeTimer = null;
            return;
          }

          // Check monotonic elapsed duration from secure checkpoint
          final checkpoint = await EntitlementStorage.getLicenseCheckpoint();
          if (checkpoint != null && !checkpoint.rebootRequiresOnline) {
            final clockInfo = await DeviceClockService.getClockInfo();
            final elapsed =
                clockInfo.elapsedRealtimeMs -
                checkpoint.elapsedRealtimeAtSyncMs;
            if (elapsed >= 0 &&
                (checkpoint.remainingDurationMs - elapsed) <= 0) {
              _runtimeTimer?.cancel();
              _runtimeTimer = null;
              debugPrint(
                'LicenseManager: Real-time monotonic expiration triggered',
              );
              _runtimeListener?.call(
                entitlement.isPaid
                    ? LicenseState.expiredSubscription
                    : LicenseState.expiredTrial,
              );
              return;
            }
          }

          if (entitlement.isFreeTrial) {
            final effectiveTime = await getEffectiveDeviceTime();
            if (entitlement.isTrialExpired(effectiveTime)) {
              _runtimeTimer?.cancel();
              _runtimeTimer = null;
              debugPrint(
                'LicenseManager: Real-time trial expiration triggered at $effectiveTime (Expires: ${entitlement.trialExpiresAt})',
              );
              _runtimeListener?.call(LicenseState.expiredTrial);
            }
          } else if (entitlement.isPaid && !entitlement.isPermanentlyPaid) {
            final effectiveTime = await getEffectiveDeviceTime();
            if (entitlement.isSubscriptionExpired(effectiveTime)) {
              _runtimeTimer?.cancel();
              _runtimeTimer = null;
              debugPrint(
                'LicenseManager: Real-time subscription expiration triggered at $effectiveTime (Expires: ${entitlement.subscriptionExpiresAt})',
              );
              _runtimeListener?.call(LicenseState.expiredSubscription);
            }
          }
        } else {
          _runtimeTimer?.cancel();
          _runtimeTimer = null;
        }
      } catch (e) {
        debugPrint('LicenseManager runtime watcher error: $e');
      }
    });
  }

  /// Stops the runtime expiration engine.
  static void stopRuntimeWatcher() {
    _runtimeTimer?.cancel();
    _runtimeTimer = null;
    _runtimeListener = null;
  }

  /// Starts periodic background licensing synchronization (~20 minutes interval).
  static void startPeriodicSync({
    Duration interval = const Duration(minutes: 20),
  }) {
    _periodicSyncTimer?.cancel();
    _periodicSyncTimer = Timer.periodic(interval, (_) async {
      try {
        final online = await ActivationService.checkInternetConnectivity();
        if (online) {
          await syncEntitlement();
        }
      } catch (_) {}
    });
  }

  /// Stops periodic background licensing synchronization.
  static void stopPeriodicSync() {
    _periodicSyncTimer?.cancel();
    _periodicSyncTimer = null;
  }

  // -------------------------------------------------------------
  // ASIA/KOLKATA TIME & FORMATTING HELPERS
  // -------------------------------------------------------------

  static const Duration istOffset = Duration(hours: 5, minutes: 30);

  /// Converts UTC or local [DateTime] to Asia/Kolkata Standard Time (UTC+05:30).
  static DateTime toKolkata(DateTime date) {
    if (date.isUtc) {
      return date.add(istOffset);
    }
    return date;
  }

  /// Formats date to Asia/Kolkata string e.g. "01 October 2026"
  static String formatKolkataDate(dynamic input) {
    if (input == null) return 'N/A';
    DateTime? dt;
    if (input is DateTime) {
      dt = input;
    } else if (input is String && input.trim().isNotEmpty) {
      dt = DateTime.tryParse(input.trim());
    }
    if (dt == null) return 'N/A';

    final kolkataTime = toKolkata(dt);
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    final dayStr = kolkataTime.day.toString().padLeft(2, '0');
    final monthStr = months[(kolkataTime.month - 1).clamp(0, 11)];
    final yearStr = kolkataTime.year.toString();
    return '$dayStr $monthStr $yearStr';
  }

  /// Formats date and time to Asia/Kolkata string e.g. "01 October 2026, 04:30 PM"
  static String formatKolkataDateTime(dynamic input) {
    if (input == null) return 'N/A';
    DateTime? dt;
    if (input is DateTime) {
      dt = input;
    } else if (input is String && input.trim().isNotEmpty) {
      dt = DateTime.tryParse(input.trim());
    }
    if (dt == null) return 'N/A';

    final kolkataTime = toKolkata(dt);
    final datePart = formatKolkataDate(kolkataTime);
    final hour = kolkataTime.hour;
    final minute = kolkataTime.minute.toString().padLeft(2, '0');
    final amPm = hour >= 12 ? 'PM' : 'AM';
    final hour12 = hour % 12 == 0 ? 12 : hour % 12;
    return '$datePart, ${hour12.toString().padLeft(2, '0')}:$minute $amPm';
  }

  /// Returns user-friendly plan name for entitlement.
  static String getPlanDisplayName(Entitlement? entitlement) {
    if (entitlement == null) return 'Unactivated';
    return entitlement.displayPlanName;
  }

  /// Formats raw trial duration or computes it from timestamps into user-friendly text:
  /// Examples:
  /// - '5 minutes' / '5_MINUTES' -> '5-minute'
  /// - '30 minutes' / '30_MINUTES' -> '30-minute'
  /// - '1 hour' / '1_HOUR' -> '1-hour'
  /// - '7 days' / '7_DAYS' -> '7-day'
  /// - '14 days' / '14_DAYS' -> '14-day'
  static String formatTrialWelcomeDuration(
    dynamic input, {
    DateTime? trialStartedAt,
    DateTime? trialExpiresAt,
  }) {
    String? rawDuration;
    if (input is Entitlement) {
      rawDuration = input.trialDuration;
      trialStartedAt ??= input.trialStartDateTime;
      trialExpiresAt ??= input.trialExpiresDateTime;
    } else if (input is String) {
      rawDuration = input;
    }

    if (rawDuration != null && rawDuration.trim().isNotEmpty) {
      final cleaned = rawDuration.trim().toLowerCase().replaceAll('_', ' ');
      final match = RegExp(r'(\d+)\s*(minute|min|hour|hr|day|week|month)s?')
          .firstMatch(cleaned);
      if (match != null) {
        final number = match.group(1);
        var unit = match.group(2)!;
        if (unit == 'min') unit = 'minute';
        if (unit == 'hr') unit = 'hour';
        return '$number-$unit';
      }
      final sec = int.tryParse(rawDuration.trim());
      if (sec != null) {
        if (sec >= 86400 && sec % 86400 == 0) {
          return '${sec ~/ 86400}-day';
        } else if (sec >= 3600 && sec % 3600 == 0) {
          return '${sec ~/ 3600}-hour';
        } else if (sec >= 60) {
          return '${sec ~/ 60}-minute';
        }
      }
    }

    if (trialStartedAt != null && trialExpiresAt != null) {
      final diff = trialExpiresAt.difference(trialStartedAt);
      if (diff.inDays >= 1 && diff.inHours % 24 == 0) {
        return '${diff.inDays}-day';
      } else if (diff.inHours >= 1 && diff.inMinutes % 60 == 0) {
        return '${diff.inHours}-hour';
      } else if (diff.inMinutes >= 1) {
        return '${diff.inMinutes}-minute';
      }
    }

    return '14-day';
  }

  /// Generates the standard welcome phrase: 'Enjoy your X-minute/day free trial'
  static String getWelcomeDurationText(Entitlement? entitlement) {
    if (entitlement == null) return 'Enjoy your 14-day free trial';
    final dur = formatTrialWelcomeDuration(
      entitlement.trialDuration,
      trialStartedAt: entitlement.trialStartDateTime,
      trialExpiresAt: entitlement.trialExpiresDateTime,
    );
    return 'Enjoy your $dur free trial';
  }

  /// Synchronous or cached fast check whether access is permitted.
  static bool isAccessPermitted(LicenseState state) {
    return state.isAccessPermitted;
  }

  // -------------------------------------------------------------
  // OFFLINE SUBSCRIPTION / PLAN EXPIRY COUNTDOWN REMINDERS
  // -------------------------------------------------------------

  /// Calculates days remaining and formatted reminder message for a given expiry date
  /// and reference device date using strict date-only comparisons.
  /// Works 100% offline.
  static PlanExpiryCountdown calculateCountdown({
    required DateTime expiryDate,
    DateTime? simulatedDeviceDate,
    bool isExpiredStatus = false,
    bool isClockRollback = false,
    bool isTrial = false,
  }) {
    final devNow = (simulatedDeviceDate ?? DateTime.now()).toLocal();
    final expLocal = expiryDate.toLocal();

    final expDateOnly = DateTime(expLocal.year, expLocal.month, expLocal.day);
    final devDateOnly = DateTime(devNow.year, devNow.month, devNow.day);

    final diffDays = expDateOnly.difference(devDateOnly).inDays;
    final bool isExpired = diffDays < 0 || isExpiredStatus;

    final String prefix = isTrial ? 'Trial' : 'Plan';
    final String message;
    if (isExpired) {
      message = '$prefix expired';
    } else if (diffDays == 0) {
      message = 'Your app is about to expire. Contact our services to enjoy uninterrupted services.';
    } else if (diffDays == 1) {
      message = '$prefix expires in 1 day';
    } else {
      message = '$prefix expires in $diffDays days';
    }

    return PlanExpiryCountdown(
      daysRemaining: isExpired ? 0 : diffDays,
      message: message,
      isExpired: isExpired,
      expiryDate: expLocal,
      isClockRollback: isClockRollback,
    );
  }

  /// Evaluates offline countdown reminder for the stored (or provided) entitlement.
  /// Strictly checks anti-clock-rollback protection and works 100% offline.
  static Future<PlanExpiryCountdown?> getSubscriptionCountdown({
    Entitlement? entitlement,
    DateTime? simulatedDeviceDate,
  }) async {
    entitlement ??= await EntitlementStorage.getEntitlement();
    if (entitlement == null || entitlement.isPermanentlyPaid) {
      return null;
    }

    DateTime? effectiveExpiryUtc;
    DateTime? displayExpiryDate;
    if (entitlement.isPaid) {
      effectiveExpiryUtc = entitlement.subscriptionEffectiveExpiryUtc;
      displayExpiryDate = entitlement.subscriptionExpiresDateTime;
    } else if (entitlement.isFreeTrial) {
      effectiveExpiryUtc = entitlement.trialEffectiveExpiryUtc;
      displayExpiryDate = entitlement.trialExpiresDateTime;
    }

    if (effectiveExpiryUtc == null) {
      return null;
    }

    final isRollback = await EntitlementStorage.isRollbackDetected();
    final effectiveUtc = await getEffectiveDeviceTime(
      simulatedNow: simulatedDeviceDate,
    );

    // If clock was rolled back before last known valid time or rollback detected,
    // ensure effective time cannot be bypassed
    final isExplicitlyExpired =
        entitlement.status == 'EXPIRED' ||
        effectiveUtc.isAfter(effectiveExpiryUtc) ||
        effectiveUtc.isAtSameMomentAs(effectiveExpiryUtc);

    return calculateCountdown(
      expiryDate: displayExpiryDate ?? effectiveExpiryUtc,
      simulatedDeviceDate: simulatedDeviceDate ?? effectiveUtc.toLocal(),
      isExpiredStatus: isExplicitlyExpired,
      isClockRollback: isRollback,
      isTrial: entitlement.isFreeTrial,
    );
  }

  // -------------------------------------------------------------
  // CENTRALIZED LICENSE STATE EVALUATION (§13, §14, §29)
  // -------------------------------------------------------------

  /// Computes effective device time taking anti-clock rollback into account.
  static Future<DateTime> getEffectiveDeviceTime({
    DateTime? simulatedNow,
  }) async {
    final nowUtc = (simulatedNow ?? DateTime.now()).toUtc();
    final lastKnown = await EntitlementStorage.getLastKnownValidTime();

    if (lastKnown != null &&
        nowUtc.isBefore(lastKnown.subtract(_clockSkewTolerance))) {
      debugPrint(
        'LicenseManager: Clock rollback detected! (Now: $nowUtc < LastKnown: $lastKnown)',
      );
      await EntitlementStorage.setRollbackDetected(true);
      return lastKnown;
    } else {
      // Throttle encrypted keystore writes to once per 60s during normal 1s ticks
      // to avoid excessive Android Keystore disk I/O while keeping rollback protection intact.
      final shouldPersist =
          lastKnown == null ||
          (simulatedNow != null && nowUtc.isAfter(lastKnown)) ||
          nowUtc.difference(lastKnown) >= const Duration(seconds: 60);
      if (shouldPersist) {
        await EntitlementStorage.saveLastKnownValidTime(nowUtc);
      }
      return nowUtc;
    }
  }

  /// Evaluates current license state using secure local entitlement.
  /// 100% offline; requires zero network connectivity.
  static Future<LicenseState> checkLicense([AppDatabase? db]) async {
    try {
      final currentInstId = await EntitlementStorage.getInstallationId();
      final entitlement = await EntitlementStorage.getEntitlement();

      if (entitlement == null) {
        return LicenseState.notActivated;
      }

      // 1. Validate installation ID binding (anti-device cloning §22)
      if (entitlement.installationId != currentInstId) {
        debugPrint(
          'LicenseManager: Installation ID mismatch (${entitlement.installationId} vs $currentInstId)',
        );
        return LicenseState.invalid;
      }

      // 2. Validate App Name
      if (entitlement.appName != ActivationConfig.appName) {
        debugPrint(
          'LicenseManager: App name mismatch (${entitlement.appName})',
        );
        return LicenseState.invalid;
      }

      // 3. Handle PERMANENT PAID Account (§9, §12)
      // Permanent accounts have no expiration and operate 100% offline indefinitely.
      if (entitlement.isPermanentlyPaid) {
        return LicenseState.activePaid;
      }

      // 4. Handle Monotonic Time & Reboot Boundary for Subscriptions and Trials (§4, §5, §6)
      final clockInfo = await DeviceClockService.getClockInfo();
      var checkpoint = await EntitlementStorage.getLicenseCheckpoint();

      if (checkpoint == null) {
        final nowUtc = DateTime.now().toUtc();
        DateTime? exp;
        if (entitlement.isPaid) {
          exp = entitlement.subscriptionEffectiveExpiryUtc;
        } else if (entitlement.isFreeTrial) {
          exp = entitlement.trialEffectiveExpiryUtc;
        }
        final remMs = exp != null ? exp.difference(nowUtc).inMilliseconds : 0;
        checkpoint = LicenseCheckpoint(
          remainingDurationMs: remMs > 0 ? remMs : 0,
          elapsedRealtimeAtSyncMs: clockInfo.elapsedRealtimeMs,
          bootTimeAtSyncMs: clockInfo.bootTimeMs,
          lastTrustedWallClockUtc: nowUtc,
          serverTimeAtSyncUtc: nowUtc,
          rebootRequiresOnline: false,
          entitlementStatus: entitlement.status,
          planType: entitlement.planType,
        );
        await EntitlementStorage.saveLicenseCheckpoint(checkpoint);
      }

      // Check for device reboot:
      // Monotonic SystemClock.elapsedRealtime() resets to 0 on Android reboot.
      final bool elapsedWrapped =
          clockInfo.elapsedRealtimeMs < checkpoint.elapsedRealtimeAtSyncMs;
      final bool bootTimeChanged =
          (clockInfo.bootTimeMs - checkpoint.bootTimeAtSyncMs).abs() > 30000;
      final bool isRebootDetected =
          checkpoint.rebootRequiresOnline || elapsedWrapped || bootTimeChanged;

      if (isRebootDetected) {
        debugPrint(
          'LicenseManager: Device reboot detected since last trusted checkpoint.',
        );
        if (!checkpoint.rebootRequiresOnline) {
          checkpoint = checkpoint.copyWith(rebootRequiresOnline: true);
          await EntitlementStorage.saveLicenseCheckpoint(checkpoint);
        }

        // Check if online connectivity is available to verify right now
        final isOnline = await ActivationService.checkInternetConnectivity();
        if (isOnline) {
          final syncRes = await syncEntitlement(force: true);
          if (syncRes.success) {
            final refreshedEnt = await EntitlementStorage.getEntitlement();
            if (refreshedEnt != null && refreshedEnt.isPermanentlyPaid)
              return LicenseState.activePaid;
            final refreshedCk = await EntitlementStorage.getLicenseCheckpoint();
            if (refreshedCk != null && !refreshedCk.rebootRequiresOnline) {
              return refreshedEnt?.isPaid == true
                  ? LicenseState.activePaid
                  : LicenseState.activeTrial;
            }
          }
        }

        // Offline after reboot -> require one online license verification boundary
        return LicenseState.rebootVerificationRequired;
      }

      // Normal app reopen / process killed from Recent Apps on SAME device boot:
      // Determine elapsed time strictly from monotonic elapsedRealtime
      final elapsedSinceSync =
          clockInfo.elapsedRealtimeMs - checkpoint.elapsedRealtimeAtSyncMs;
      if (elapsedSinceSync < 0) {
        return LicenseState.rebootVerificationRequired;
      }

      final remainingMs = checkpoint.remainingDurationMs - elapsedSinceSync;
      if (remainingMs <= 0) {
        debugPrint(
          'LicenseManager: Subscription duration reached 0 via monotonic elapsedRealtime.',
        );
        return entitlement.isPaid
            ? LicenseState.expiredSubscription
            : LicenseState.expiredTrial;
      }

      // Secondary wall-clock rollback observation
      final wallClockNow = DateTime.fromMillisecondsSinceEpoch(
        clockInfo.currentTimeMs,
        isUtc: true,
      );
      if (wallClockNow.isBefore(
        checkpoint.lastTrustedWallClockUtc.subtract(_clockSkewTolerance),
      )) {
        debugPrint('LicenseManager: Wall-clock moved significantly backward!');
        await EntitlementStorage.setRollbackDetected(true);
      } else if (wallClockNow.isAfter(checkpoint.lastTrustedWallClockUtc)) {
        checkpoint = checkpoint.copyWith(lastTrustedWallClockUtc: wallClockNow);
        await EntitlementStorage.saveLicenseCheckpoint(checkpoint);
      }

      // Wall-clock forward check (forward adjustment can trigger expiration but NOT extend access)
      final effectiveTime = await getEffectiveDeviceTime(
        simulatedNow: wallClockNow,
      );
      if (entitlement.isPaid &&
          entitlement.isSubscriptionExpired(effectiveTime)) {
        debugPrint(
          'LicenseManager: Subscription expired via effective time ($effectiveTime)',
        );
        return LicenseState.expiredSubscription;
      }
      if (entitlement.isFreeTrial &&
          entitlement.isTrialExpired(effectiveTime)) {
        debugPrint(
          'LicenseManager: Trial expired via effective time ($effectiveTime)',
        );
        return LicenseState.expiredTrial;
      }

      return entitlement.isPaid
          ? LicenseState.activePaid
          : LicenseState.activeTrial;
    } catch (e) {
      debugPrint('LicenseManager checkLicense error: $e');
      return LicenseState.notActivated;
    }
  }

  // -------------------------------------------------------------
  // ENTITLEMENT SYNCHRONIZATION (§16, §17, §18, §19, §20, §21, §37)
  // -------------------------------------------------------------

  /// Synchronizes local entitlement with POST /api/activation/sync.
  /// Seamlessly detects:
  /// - Paid upgrade during trial or after trial expiry (ACTIVE_PAID)
  /// - Subscription renewals or extensions with server-authoritative dates
  /// - Server time calibration (helps correct device clock skew)
  /// - Server trial expiration (EXPIRED_TRIAL) or subscription expiration (EXPIRED)
  ///
  /// Safe against offline operation: network failure NEVER expires an active license!
  static Future<SyncResult> syncEntitlement({
    bool force = false,
    HttpClient? customClient,
  }) async {
    final now = DateTime.now();
    final bool isTest = Platform.environment.containsKey('FLUTTER_TEST');
    if (!isTest) {
      if (!force &&
          _lastSyncAttempt != null &&
          now.difference(_lastSyncAttempt!) < _periodicSyncInterval) {
        return const SyncResult(success: true, status: 'throttled');
      }
      if (force &&
          _lastSyncAttempt != null &&
          now.difference(_lastSyncAttempt!) < const Duration(seconds: 5)) {
        return const SyncResult(success: true, status: 'throttled');
      }
    }
    _lastSyncAttempt = now;

    final installationId = await EntitlementStorage.getInstallationId();
    final currentEntitlement = await EntitlementStorage.getEntitlement();
    final token = await EntitlementStorage.getEntitlementToken();

    if (currentEntitlement == null || token == null) {
      _lastSyncAttempt = null;
      return const SyncResult(
        success: false,
        status: 'no_entitlement',
        error: 'No active entitlement to sync.',
      );
    }

    HttpClient? client;
    try {
      client = customClient ?? HttpClient()
        ..connectionTimeout = ActivationConfig.connectTimeout;

      final uri = Uri.parse(ActivationConfig.syncUrl);
      final request = await client
          .postUrl(uri)
          .timeout(ActivationConfig.connectTimeout);
      request.headers.contentType = ContentType.json;
      request.headers.set('Accept', 'application/json');

      final payload = jsonEncode({
        'installationId': installationId,
        'customerId': currentEntitlement.customerId,
        'entitlementToken': token,
        'appName': ActivationConfig.appName,
      });

      request.write(payload);
      final response = await request.close().timeout(
        ActivationConfig.responseTimeout,
      );
      final responseBody = await response.transform(utf8.decoder).join();

      Map<String, dynamic> json = {};
      try {
        json = jsonDecode(responseBody) as Map<String, dynamic>;
      } catch (_) {}

      // Handle Server Time calibration (§30)
      if (json['serverTime'] != null) {
        final serverTime = DateTime.tryParse(json['serverTime'].toString());
        if (serverTime != null) {
          await EntitlementStorage.saveLastKnownValidTime(serverTime.toUtc());
          await EntitlementStorage.setRollbackDetected(false);
        }
      }

      // 1. Success: Server returned updated entitlement
      if (response.statusCode == 200 && json['success'] == true) {
        final statusStr = json['status']?.toString().toLowerCase() ?? 'active';
        final accountTypeStr =
            json['accountType']?.toString().toUpperCase() ??
            currentEntitlement.accountType;

        final apiAccess = Entitlement.extractApiAccessFromPayload(json);

        Entitlement updatedEntitlement = currentEntitlement;
        if (json['entitlement'] is Map<String, dynamic>) {
          updatedEntitlement = Entitlement.fromJson(
            json['entitlement'] as Map<String, dynamic>,
          );
          if (apiAccess.apiKeyAccessType != null ||
              apiAccess.apiMonthlyLimit != null ||
              apiAccess.isUnlimitedApiAccess != null) {
            updatedEntitlement = updatedEntitlement.copyWithApiKeyAccess(
              apiKeyAccessType: apiAccess.apiKeyAccessType,
              apiMonthlyLimit: apiAccess.apiMonthlyLimit,
              isUnlimitedApiAccess: apiAccess.isUnlimitedApiAccess,
            );
          }
        } else {
          final planType =
              json['planType']?.toString() ?? currentEntitlement.planType;
          final isPermanent =
              json['isPermanent'] == true ||
              json['isPermanent'] == 1 ||
              json['isPermanent'] == '1' ||
              json['isPermanent'] == 'true' ||
              planType == 'PERMANENTLY_PAID';
          final subMonths = json['subscriptionDurationMonths'] is int
              ? json['subscriptionDurationMonths'] as int
              : int.tryParse(
                      json['subscriptionDurationMonths']?.toString() ?? '',
                    ) ??
                    currentEntitlement.subscriptionDurationMonths;

          updatedEntitlement = Entitlement(
            customerId:
                json['customerId']?.toString() ?? currentEntitlement.customerId,
            customerName:
                json['customerName']?.toString() ??
                currentEntitlement.customerName,
            accountType: accountTypeStr,
            planType: planType,
            isPermanent: isPermanent,
            status: statusStr.toUpperCase(),
            trialDuration:
                json['trialDuration']?.toString() ??
                currentEntitlement.trialDuration,
            trialStartedAt:
                json['trialStartedAt']?.toString() ??
                currentEntitlement.trialStartedAt,
            trialExpiresAt:
                json['trialExpiresAt']?.toString() ??
                currentEntitlement.trialExpiresAt,
            subscriptionDurationMonths: subMonths,
            subscriptionStartedAt:
                json['subscriptionStartedAt']?.toString() ??
                currentEntitlement.subscriptionStartedAt,
            subscriptionExpiresAt:
                json['subscriptionExpiresAt']?.toString() ??
                currentEntitlement.subscriptionExpiresAt,
            activatedAt:
                json['activatedAt']?.toString() ??
                currentEntitlement.activatedAt,
            apiKeyAccessType:
                apiAccess.apiKeyAccessType ?? currentEntitlement.apiKeyAccessType,
            apiMonthlyLimit:
                apiAccess.apiMonthlyLimit ?? currentEntitlement.apiMonthlyLimit,
            isUnlimitedApiAccess:
                apiAccess.isUnlimitedApiAccess ??
                currentEntitlement.isUnlimitedApiAccess,
            installationId: installationId,
            entitlementId:
                json['entitlementId']?.toString() ??
                currentEntitlement.entitlementId,
            issuedAt:
                json['issuedAt']?.toString() ?? currentEntitlement.issuedAt,
            appName: ActivationConfig.appName,
            signature:
                json['signature']?.toString() ?? currentEntitlement.signature,
          );
        }

        final newToken = json['entitlementToken']?.toString() ?? token;
        await EntitlementStorage.saveEntitlement(
          entitlement: updatedEntitlement,
          token: newToken,
        );
        if (apiAccess.apiKeyAccessType != null ||
            apiAccess.apiMonthlyLimit != null ||
            apiAccess.isUnlimitedApiAccess != null) {
          await EntitlementStorage.saveAiApiAccessConfig(
            accessType: apiAccess.apiKeyAccessType,
            monthlyLimit: apiAccess.apiMonthlyLimit,
            isUnlimitedApiAccess: apiAccess.isUnlimitedApiAccess,
          );
        }
        if (json['apiQuota'] is Map<String, dynamic>) {
          final qMap = json['apiQuota'] as Map<String, dynamic>;
          final monthKey = qMap['monthKey']?.toString().trim();
          final usedRaw = (qMap['used'] as num?)?.toInt();
          if (monthKey != null && monthKey.isNotEmpty && usedRaw != null) {
            await EntitlementStorage.syncLocalAiMonthlyUsage(
              updatedEntitlement.customerId,
              monthKey,
              usedRaw,
            );
          }
        }

        DateTime serverTimeUtc = DateTime.now().toUtc();
        if (json['serverTime'] != null) {
          final parsed = DateTime.tryParse(json['serverTime'].toString());
          if (parsed != null) serverTimeUtc = parsed.toUtc();
        }

        int remainingDurationMs = 0;
        if (updatedEntitlement.isPaid &&
            !updatedEntitlement.isPermanentlyPaid) {
          final exp = updatedEntitlement.subscriptionEffectiveExpiryUtc;
          remainingDurationMs = exp != null
              ? exp.difference(serverTimeUtc).inMilliseconds
              : 0;
        } else if (updatedEntitlement.isFreeTrial) {
          final exp = updatedEntitlement.trialEffectiveExpiryUtc;
          remainingDurationMs = exp != null
              ? exp.difference(serverTimeUtc).inMilliseconds
              : 0;
        }

        final clockInfo = await DeviceClockService.getClockInfo();
        final checkpoint = LicenseCheckpoint(
          remainingDurationMs: remainingDurationMs > 0
              ? remainingDurationMs
              : 0,
          elapsedRealtimeAtSyncMs: clockInfo.elapsedRealtimeMs,
          bootTimeAtSyncMs: clockInfo.bootTimeMs,
          lastTrustedWallClockUtc: serverTimeUtc,
          serverTimeAtSyncUtc: serverTimeUtc,
          rebootRequiresOnline: false,
          entitlementStatus: updatedEntitlement.status,
          planType: updatedEntitlement.planType,
        );
        await EntitlementStorage.saveLicenseCheckpoint(checkpoint);
        await EntitlementStorage.saveLastKnownValidTime(serverTimeUtc);
        await EntitlementStorage.setRollbackDetected(false);

        return SyncResult(
          success: true,
          status: statusStr,
          accountType: accountTypeStr,
          planType: updatedEntitlement.planType,
          isPermanent: updatedEntitlement.isPermanentlyPaid,
          subscriptionDurationMonths:
              updatedEntitlement.subscriptionDurationMonths,
          subscriptionStartedAt: updatedEntitlement.subscriptionStartedAt,
          subscriptionExpiresAt: updatedEntitlement.subscriptionExpiresAt,
          entitlementStatus: updatedEntitlement.status,
          serverTime: json['serverTime']?.toString(),
          apiKeyAccessType:
              apiAccess.apiKeyAccessType ?? updatedEntitlement.apiKeyAccessType,
          apiMonthlyLimit:
              apiAccess.apiMonthlyLimit ?? updatedEntitlement.apiMonthlyLimit,
          isUnlimitedApiAccess:
              apiAccess.isUnlimitedApiAccess ?? updatedEntitlement.isUnlimitedAiApi,
          entitlement: updatedEntitlement,
          entitlementToken: newToken,
        );
      }

      // 2. HTTP 403: Trial Expired, Subscription Expired, or Installation Locked (§21, §22)
      if (response.statusCode == 403) {
        final statusStr = json['status']?.toString().toLowerCase() ?? '';
        final entStatus =
            json['entitlementStatus']?.toString().toUpperCase() ?? '';
        final errorMsg = json['error']?.toString() ?? 'Access denied.';
        final planType =
            json['planType']?.toString() ?? currentEntitlement.planType;
        final expiresAtStr =
            json['entitlementExpiresAt']?.toString() ??
            json['subscriptionExpiresAt']?.toString() ??
            currentEntitlement.subscriptionExpiresAt;

        if (statusStr == 'trial_expired' ||
            statusStr == 'subscription_expired' ||
            entStatus == 'EXPIRED' ||
            errorMsg.toLowerCase().contains('expired')) {
          final isSub =
              currentEntitlement.isPaid &&
              !currentEntitlement.isPermanentlyPaid;

          // Transition local entitlement to expired status while strictly preserving server timeline
          final expiredEnt = Entitlement(
            customerId: currentEntitlement.customerId,
            customerName: currentEntitlement.customerName,
            accountType: currentEntitlement.accountType,
            planType: planType,
            isPermanent: currentEntitlement.isPermanent,
            status: 'EXPIRED',
            trialDuration: currentEntitlement.trialDuration,
            trialStartedAt: currentEntitlement.trialStartedAt,
            trialExpiresAt: isSub
                ? currentEntitlement.trialExpiresAt
                : (expiresAtStr ??
                      DateTime.now()
                          .subtract(const Duration(minutes: 1))
                          .toUtc()
                          .toIso8601String()),
            subscriptionDurationMonths:
                currentEntitlement.subscriptionDurationMonths,
            subscriptionStartedAt: currentEntitlement.subscriptionStartedAt,
            subscriptionExpiresAt: isSub
                ? (expiresAtStr ?? currentEntitlement.subscriptionExpiresAt)
                : currentEntitlement.subscriptionExpiresAt,
            activatedAt: currentEntitlement.activatedAt,
            installationId: installationId,
            entitlementId: currentEntitlement.entitlementId,
            issuedAt: currentEntitlement.issuedAt,
            appName: ActivationConfig.appName,
            signature: currentEntitlement.signature,
          );
          await EntitlementStorage.saveEntitlement(
            entitlement: expiredEnt,
            token: token,
          );

          final expiredCk = (await EntitlementStorage.getLicenseCheckpoint())
              ?.copyWith(remainingDurationMs: 0, entitlementStatus: 'EXPIRED');
          if (expiredCk != null) {
            await EntitlementStorage.saveLicenseCheckpoint(expiredCk);
          }

          if (isSub) {
            return SyncResult(
              success: false,
              status: 'subscription_expired',
              accountType: currentEntitlement.accountType,
              planType: planType,
              isPermanent: false,
              subscriptionDurationMonths:
                  currentEntitlement.subscriptionDurationMonths,
              subscriptionStartedAt: currentEntitlement.subscriptionStartedAt,
              subscriptionExpiresAt: expiredEnt.subscriptionExpiresAt,
              entitlementStatus: 'EXPIRED',
              isExpired: true,
              error: 'Your subscription has expired. Please contact ZERONNN TECHNOLOGIES support for renewal.',
            );
          } else {
            return SyncResult(
              success: false,
              status: 'trial_expired',
              accountType: currentEntitlement.accountType,
              planType: planType,
              isPermanent: false,
              entitlementStatus: 'EXPIRED',
              isExpired: true,
              error:
                  'Your free trial has expired. Please activate your license.',
            );
          }
        }

        if (statusStr == 'installation_locked') {
          return SyncResult(
            success: false,
            status: 'installation_locked',
            isLocked: true,
            error: errorMsg,
          );
        }
      }

      if (response.statusCode >= 500) {
        return SyncResult(
          success: false,
          status: 'server_error',
          error:
              'The activation server encountered an internal error (${response.statusCode}). Please try again in a few moments.',
        );
      }

      return SyncResult(
        success: false,
        status: 'server_error',
        error:
            json['error']?.toString() ?? 'Sync failed (${response.statusCode})',
      );
    } on SocketException catch (e) {
      _lastSyncAttempt = null;
      debugPrint('LicenseManager sync network error (SocketException): $e');
      return const SyncResult(
        success: false,
        status: 'offline',
        isNetworkError: true,
        error: 'Offline: Using cached local entitlement.',
      );
    } on TimeoutException catch (e) {
      _lastSyncAttempt = null;
      debugPrint('LicenseManager sync timeout (TimeoutException): $e');
      return const SyncResult(
        success: false,
        status: 'offline',
        isNetworkError: true,
        error: 'Sync timed out. Using cached local entitlement.',
      );
    } on HandshakeException catch (e) {
      _lastSyncAttempt = null;
      debugPrint('LicenseManager sync TLS error (HandshakeException): $e');
      return const SyncResult(
        success: false,
        status: 'error',
        error: 'Secure connection to activation server failed (TLS handshake error).',
      );
    } on HttpException catch (e) {
      _lastSyncAttempt = null;
      debugPrint('LicenseManager sync HTTP error (HttpException): $e');
      return SyncResult(
        success: false,
        status: 'error',
        isNetworkError: true,
        error: 'HTTP communication error (${e.message}).',
      );
    } on FormatException catch (e) {
      debugPrint('LicenseManager sync format error (FormatException): $e');
      return const SyncResult(
        success: false,
        status: 'error',
        error: 'Unexpected server response format during sync.',
      );
    } catch (e) {
      debugPrint('LicenseManager sync unexpected error: $e');
      return SyncResult(success: false, status: 'error', error: e.toString());
    } finally {
      if (customClient == null) {
        client?.close();
      }
    }
  }
}
