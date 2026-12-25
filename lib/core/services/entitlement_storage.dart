import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../models/activation_models.dart';

/// Dedicated, encrypted licensing and entitlement storage layer.
/// Completely isolated from the SQLite business database and business data backup JSON.
class EntitlementStorage {
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
  );

  static final Map<String, String> _memoryMap = {};
  static bool get _inTest {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return true;
    try {
      return WidgetsBinding.instance.runtimeType.toString().contains('Test');
    } catch (_) {
      return false;
    }
  }

  static Future<String?> _safeRead(String key) async {
    if (_inTest) {
      return _memoryMap[key];
    }
    try {
      return await _secureStorage
          .read(key: key)
          .timeout(const Duration(milliseconds: 300));
    } catch (_) {
      return _memoryMap[key];
    }
  }

  static Future<void> _safeWrite(String key, String value) async {
    if (_inTest) {
      _memoryMap[key] = value;
      return;
    }
    try {
      await _secureStorage
          .write(key: key, value: value)
          .timeout(const Duration(milliseconds: 300));
    } catch (_) {
      _memoryMap[key] = value;
    }
  }

  static Future<void> _safeDelete(String key) async {
    if (_inTest) {
      _memoryMap.remove(key);
      return;
    }
    try {
      await _secureStorage
          .delete(key: key)
          .timeout(const Duration(milliseconds: 300));
    } catch (_) {
      _memoryMap.remove(key);
    }
  }

  // Secure Storage Keys
  static const String _keyInstallationId = 'pharmapro_sec_installation_id';
  static const String _keyEntitlementToken = 'pharmapro_sec_entitlement_token';
  static const String _keyEntitlementPayload =
      'pharmapro_sec_entitlement_payload';
  static const String _keyActivationRecord = 'pharmapro_sec_activation_record';
  static const String _keyLastKnownValidTime =
      'pharmapro_sec_last_known_valid_time';
  static const String _keyRollbackDetected = 'pharmapro_sec_rollback_detected';
  static const String _keyTrialWelcomeAcknowledged =
      'pharmapro_sec_trial_welcome_ack';
  static const String _keyPaidWelcomeAcknowledged =
      'pharmapro_sec_paid_welcome_ack';
  static const String _keyPharmacyOnboardingCompleted =
      'pharmapro_sec_pharmacy_onboarding_completed';
  static const String _keyOnboardingTutorialStatus =
      'pharmapro_sec_onboarding_tutorial_status';
  static const String _keyNotificationPermissionPrompted =
      'pharmapro_sec_notif_permission_prompted';
  static const String _keyLicenseCheckpoint =
      'pharmapro_sec_license_checkpoint';
  static const String _keySavedCustomerEmail = 'pharmapro_sec_saved_email';
  static const String _keySavedCustomerMobile = 'pharmapro_sec_saved_mobile';
  static const String _keyAiMonthlyUsagePrefix = 'pharmapro_sec_ai_usage_';
  static const String _keyAiApiAccessType = 'pharmapro_sec_ai_api_access_type';
  static const String _keyAiMonthlyLimit = 'pharmapro_sec_ai_monthly_limit';

  // Local fallback file names in sandboxed Application Support directory
  static const String _fallbackEntitlementFile = '.pharmapro_entitlement.json';
  static const String _fallbackInstallationFile = '.pharmapro_installation_id';
  static const String _fallbackCheckpointFile = '.pharmapro_checkpoint.json';
  static const String _fallbackOnboardingFile = '.pharmapro_onboarding_state.json';

  // In-memory cache for ultra-fast, zero-overhead synchronous reading
  static String? _cachedInstallationId;
  static Entitlement? _cachedEntitlement;
  static String? _cachedToken;
  static ActivationRecord? _cachedRecord;
  static DateTime? _cachedLastKnownValidTime;
  static bool _cachedRollbackDetected = false;
  static bool? _cachedTrialWelcomeAcknowledged;
  static bool? _cachedPaidWelcomeAcknowledged;
  static bool? _cachedPharmacyOnboardingCompleted;
  static OnboardingTutorialStatus? _cachedOnboardingTutorialStatus;
  static bool? _cachedNotificationPermissionPrompted;
  static LicenseCheckpoint? _cachedCheckpoint;
  static String? _cachedCustomerEmail;
  static String? _cachedCustomerMobile;
  static String? _cachedAiApiAccessType;
  static int? _cachedAiMonthlyLimit;

  /// Generates a cryptographically secure RFC 4122 Version 4 UUID.
  static String generateInstallationUuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // Version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // Variant 10xxxxxx
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20, 32)}';
  }

  /// Clears in-memory cache and state for unit tests.
  @visibleForTesting
  static void clearCacheForTesting() {
    _cachedInstallationId = null;
    _cachedEntitlement = null;
    _cachedToken = null;
    _cachedRecord = null;
    _cachedLastKnownValidTime = null;
    _cachedRollbackDetected = false;
    _cachedTrialWelcomeAcknowledged = null;
    _cachedPaidWelcomeAcknowledged = null;
    _cachedPharmacyOnboardingCompleted = null;
    _cachedOnboardingTutorialStatus = null;
    _cachedNotificationPermissionPrompted = null;
    _cachedCheckpoint = null;
    _cachedCustomerEmail = null;
    _cachedCustomerMobile = null;
    _cachedAiApiAccessType = null;
    _cachedAiMonthlyLimit = null;
    _memoryMap.clear();
  }

  /// Explicitly deletes test fallback files on disk (for test suites that need clean state).
  @visibleForTesting
  static Future<void> deleteFallbackFilesForTesting() async {
    clearCacheForTesting();
    try {
      final dir = await _getSupportDir();
      final fileNames = [
        _fallbackEntitlementFile,
        _fallbackInstallationFile,
        _fallbackCheckpointFile,
        _fallbackOnboardingFile,
        '.pharmapro_activation',
        '.pharmapro_activation_state.json',
      ];
      if (dir != null) {
        for (final name in fileNames) {
          final f = File('${dir.path}/$name');
          if (f.existsSync()) f.deleteSync();
        }
      }
      for (final name in fileNames) {
        final tmp = File('/tmp/$name');
        if (tmp.existsSync()) tmp.deleteSync();
      }
    } catch (_) {}
  }

  // -------------------------------------------------------------
  // WELCOME PAGE ACKNOWLEDGMENT
  // -------------------------------------------------------------

  static Future<bool> isTrialWelcomeAcknowledged() async {
    if (_cachedTrialWelcomeAcknowledged != null)
      return _cachedTrialWelcomeAcknowledged!;
    final val = await _safeRead(_keyTrialWelcomeAcknowledged);
    _cachedTrialWelcomeAcknowledged = val == 'true';
    return _cachedTrialWelcomeAcknowledged!;
  }

  static Future<String?> getRawTrialWelcomeAcknowledged() async {
    return await _safeRead(_keyTrialWelcomeAcknowledged);
  }

  static Future<void> setTrialWelcomeAcknowledged(bool ack) async {
    _cachedTrialWelcomeAcknowledged = ack;
    await _safeWrite(_keyTrialWelcomeAcknowledged, ack ? 'true' : 'false');
  }

  static Future<bool> isPaidWelcomeAcknowledged() async {
    if (_cachedPaidWelcomeAcknowledged != null)
      return _cachedPaidWelcomeAcknowledged!;
    final val = await _safeRead(_keyPaidWelcomeAcknowledged);
    _cachedPaidWelcomeAcknowledged = val == 'true';
    return _cachedPaidWelcomeAcknowledged!;
  }

  static Future<String?> getRawPaidWelcomeAcknowledged() async {
    return await _safeRead(_keyPaidWelcomeAcknowledged);
  }

  static Future<void> setPaidWelcomeAcknowledged(bool ack) async {
    _cachedPaidWelcomeAcknowledged = ack;
    await _safeWrite(_keyPaidWelcomeAcknowledged, ack ? 'true' : 'false');
  }

  static Future<bool> isPharmacyOnboardingCompleted() async {
    if (_cachedPharmacyOnboardingCompleted != null) {
      return _cachedPharmacyOnboardingCompleted!;
    }
    final val = await _safeRead(_keyPharmacyOnboardingCompleted);
    if (val != null) {
      _cachedPharmacyOnboardingCompleted = val == 'true';
      return _cachedPharmacyOnboardingCompleted!;
    }
    final fallback = await _readOnboardingFallback();
    _cachedPharmacyOnboardingCompleted = fallback?['pharmacyCompleted'] == true;
    return _cachedPharmacyOnboardingCompleted!;
  }

  static Future<void> setPharmacyOnboardingCompleted(bool completed) async {
    _cachedPharmacyOnboardingCompleted = completed;
    await _safeWrite(_keyPharmacyOnboardingCompleted, completed ? 'true' : 'false');
    await _writeOnboardingFallback(pharmacyCompleted: completed);
  }

  static OnboardingTutorialStatus _parseTutorialStatus(String? val) {
    if (val == 'completed') return OnboardingTutorialStatus.completed;
    if (val == 'skipped') return OnboardingTutorialStatus.skipped;
    if (val == 'inProgress') return OnboardingTutorialStatus.inProgress;
    return OnboardingTutorialStatus.notStarted;
  }

  static Future<OnboardingTutorialStatus> getOnboardingTutorialStatus() async {
    if (_cachedOnboardingTutorialStatus != null) {
      return _cachedOnboardingTutorialStatus!;
    }
    final val = await _safeRead(_keyOnboardingTutorialStatus);
    if (val != null && val.isNotEmpty) {
      _cachedOnboardingTutorialStatus = _parseTutorialStatus(val);
      return _cachedOnboardingTutorialStatus!;
    }
    final fallback = await _readOnboardingFallback();
    final fallbackStatus = fallback?['tutorialStatus']?.toString();
    _cachedOnboardingTutorialStatus = _parseTutorialStatus(fallbackStatus);
    return _cachedOnboardingTutorialStatus!;
  }

  static Future<void> setOnboardingTutorialStatus(
    OnboardingTutorialStatus status,
  ) async {
    _cachedOnboardingTutorialStatus = status;
    final String val;
    switch (status) {
      case OnboardingTutorialStatus.completed:
        val = 'completed';
        break;
      case OnboardingTutorialStatus.skipped:
        val = 'skipped';
        break;
      case OnboardingTutorialStatus.inProgress:
        val = 'inProgress';
        break;
      case OnboardingTutorialStatus.notStarted:
        val = 'notStarted';
        break;
    }
    await _safeWrite(_keyOnboardingTutorialStatus, val);
    await _writeOnboardingFallback(tutorialStatus: val);
  }

  static Future<void> _writeOnboardingFallback({
    bool? pharmacyCompleted,
    String? tutorialStatus,
  }) async {
    if (_inTest) return;
    try {
      final dir = await _getSupportDir();
      if (dir == null) return;
      final file = File('${dir.path}/$_fallbackOnboardingFile');
      final existing = await _readOnboardingFallback() ?? <String, dynamic>{};
      if (pharmacyCompleted != null) {
        existing['pharmacyCompleted'] = pharmacyCompleted;
      }
      if (tutorialStatus != null) {
        existing['tutorialStatus'] = tutorialStatus;
      }
      file.writeAsStringSync(jsonEncode(existing));
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> _readOnboardingFallback() async {
    if (_inTest) return null;
    try {
      final dir = await _getSupportDir();
      if (dir == null) return null;
      final file = File('${dir.path}/$_fallbackOnboardingFile');
      if (file.existsSync()) {
        final decoded = jsonDecode(file.readAsStringSync().trim());
        if (decoded is Map<String, dynamic>) return decoded;
      }
    } catch (_) {}
    return null;
  }

  static Future<bool> isNotificationPermissionPrompted() async {
    if (_cachedNotificationPermissionPrompted != null) {
      return _cachedNotificationPermissionPrompted!;
    }
    final val = await _safeRead(_keyNotificationPermissionPrompted);
    _cachedNotificationPermissionPrompted = val == 'true';
    return _cachedNotificationPermissionPrompted!;
  }

  static Future<void> setNotificationPermissionPrompted(bool prompted) async {
    _cachedNotificationPermissionPrompted = prompted;
    await _safeWrite(
      _keyNotificationPermissionPrompted,
      prompted ? 'true' : 'false',
    );
  }

  // -------------------------------------------------------------
  // INSTALLATION ID
  // -------------------------------------------------------------

  static Future<String> getInstallationId() async {
    if (_cachedInstallationId != null && _cachedInstallationId!.isNotEmpty) {
      return _cachedInstallationId!;
    }

    final secId = await _safeRead(_keyInstallationId);
    if (secId != null && secId.trim().isNotEmpty) {
      _cachedInstallationId = secId.trim();
      await _saveInstallationIdFallback(_cachedInstallationId!);
      return _cachedInstallationId!;
    }

    final fileId = await _readInstallationIdFallback();
    if (fileId != null && fileId.trim().isNotEmpty) {
      _cachedInstallationId = fileId.trim();
      await _safeWrite(_keyInstallationId, _cachedInstallationId!);
      return _cachedInstallationId!;
    }

    // Generate once
    final newId = generateInstallationUuid();
    _cachedInstallationId = newId;
    await _safeWrite(_keyInstallationId, newId);
    await _saveInstallationIdFallback(newId);
    return newId;
  }

  static Future<void> saveInstallationId(String id) async {
    _cachedInstallationId = id.trim();
    await _safeWrite(_keyInstallationId, _cachedInstallationId!);
    await _saveInstallationIdFallback(_cachedInstallationId!);
  }

  // -------------------------------------------------------------
  // ENTITLEMENT & TOKEN
  // -------------------------------------------------------------

  static Future<Entitlement?> getEntitlement() async {
    if (_cachedEntitlement != null) return _cachedEntitlement;

    final jsonStr = await _safeRead(_keyEntitlementPayload);
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final map = jsonDecode(jsonStr) as Map<String, dynamic>;
        _cachedEntitlement = Entitlement.fromJson(map);
        return _cachedEntitlement;
      } catch (_) {}
    }

    // Fallback file check
    final fallbackRecord = await _readFallbackState();
    if (fallbackRecord?.entitlement != null) {
      _cachedEntitlement = fallbackRecord!.entitlement;
      return _cachedEntitlement;
    }

    return null;
  }

  static Future<String?> getEntitlementToken() async {
    if (_cachedToken != null) return _cachedToken;

    final token = await _safeRead(_keyEntitlementToken);
    if (token != null && token.isNotEmpty) {
      _cachedToken = token;
      return _cachedToken;
    }

    final fallbackRecord = await _readFallbackState();
    if (fallbackRecord?.entitlementToken != null) {
      _cachedToken = fallbackRecord!.entitlementToken;
      return _cachedToken;
    }

    return null;
  }

  static Future<void> saveEntitlement({
    required Entitlement entitlement,
    required String token,
  }) async {
    _cachedEntitlement = entitlement;
    _cachedToken = token;

    final jsonStr = jsonEncode(entitlement.toJson());
    await _safeWrite(_keyEntitlementPayload, jsonStr);
    await _safeWrite(_keyEntitlementToken, token);

    if (entitlement.apiKeyAccessType != null ||
        entitlement.apiMonthlyLimit != null ||
        entitlement.isUnlimitedApiAccess != null) {
      await saveAiApiAccessConfig(
        accessType: entitlement.apiKeyAccessType,
        monthlyLimit: entitlement.apiMonthlyLimit,
        isUnlimitedApiAccess: entitlement.isUnlimitedApiAccess,
      );
    }

    // Update fallback file
    final currentRecord = await getActivationRecord();
    final updatedRecord = currentRecord.copyWith(
      licenseState: entitlement.isPaid
          ? LicenseState.activePaid
          : LicenseState.activeTrial,
      customerId: entitlement.customerId,
      customerName: entitlement.customerName ?? currentRecord.customerName,
      entitlementToken: token,
      entitlement: entitlement,
    );
    await saveActivationRecord(updatedRecord);
  }

  static Future<void> clearEntitlement() async {
    _cachedEntitlement = null;
    _cachedToken = null;
    _cachedAiApiAccessType = null;
    _cachedAiMonthlyLimit = null;
    await _safeDelete(_keyEntitlementPayload);
    await _safeDelete(_keyEntitlementToken);
    await _safeDelete(_keyAiApiAccessType);
    await _safeDelete(_keyAiMonthlyLimit);

    final currentRecord = await getActivationRecord();
    final updated = ActivationRecord(
      licenseState: LicenseState.notActivated,
      installationId: currentRecord.installationId,
      customerId: currentRecord.customerId,
      customerName: currentRecord.customerName,
      customerEmail: currentRecord.customerEmail,
      customerMobile: currentRecord.customerMobile,
    );
    await saveActivationRecord(updated);
  }

  // -------------------------------------------------------------
  // ACTIVATION RECORD
  // -------------------------------------------------------------

  static Future<ActivationRecord> getActivationRecord() async {
    if (_cachedRecord != null) return _cachedRecord!;

    final jsonStr = await _safeRead(_keyActivationRecord);
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final map = jsonDecode(jsonStr) as Map<String, dynamic>;
        _cachedRecord = ActivationRecord.fromJson(map);
        return _cachedRecord!;
      } catch (_) {}
    }

    final fallbackRecord = await _readFallbackState();
    if (fallbackRecord != null) {
      _cachedRecord = fallbackRecord;
      return _cachedRecord!;
    }

    final instId = await getInstallationId();
    _cachedRecord = ActivationRecord(
      licenseState: LicenseState.notActivated,
      installationId: instId,
    );
    return _cachedRecord!;
  }

  static Future<void> saveActivationRecord(ActivationRecord record) async {
    _cachedRecord = record;
    final jsonStr = jsonEncode(record.toJson());
    await _safeWrite(_keyActivationRecord, jsonStr);
    await _writeFallbackState(record);
  }

  // -------------------------------------------------------------
  // CLOCK TAMPER & LAST KNOWN VALID TIME
  // -------------------------------------------------------------

  static Future<DateTime?> getLastKnownValidTime() async {
    if (_cachedLastKnownValidTime != null) return _cachedLastKnownValidTime;

    final val = await _safeRead(_keyLastKnownValidTime);
    if (val != null && val.isNotEmpty) {
      _cachedLastKnownValidTime = DateTime.tryParse(val);
      return _cachedLastKnownValidTime;
    }

    final fallbackRecord = await _readFallbackState();
    if (fallbackRecord?.activatedAt != null) {
      _cachedLastKnownValidTime = DateTime.tryParse(
        fallbackRecord!.activatedAt!,
      );
      return _cachedLastKnownValidTime;
    }

    return null;
  }

  static Future<void> saveLastKnownValidTime(DateTime time) async {
    _cachedLastKnownValidTime = time.toUtc();
    final iso = _cachedLastKnownValidTime!.toIso8601String();
    await _safeWrite(_keyLastKnownValidTime, iso);
  }

  static Future<bool> isRollbackDetected() async {
    if (_cachedRollbackDetected) return true;
    final val = await _safeRead(_keyRollbackDetected);
    _cachedRollbackDetected = val == 'true';
    return _cachedRollbackDetected;
  }

  static Future<void> setRollbackDetected(bool detected) async {
    _cachedRollbackDetected = detected;
    await _safeWrite(_keyRollbackDetected, detected ? 'true' : 'false');
  }

  // -------------------------------------------------------------
  // CUSTOMER CREDENTIALS PERSISTENCE (§10, §11, §12)
  // -------------------------------------------------------------

  static Future<String?> getSavedCustomerEmail() async {
    if (_cachedCustomerEmail != null && _cachedCustomerEmail!.isNotEmpty) {
      return _cachedCustomerEmail;
    }
    final val = await _safeRead(_keySavedCustomerEmail);
    if (val != null && val.isNotEmpty) {
      _cachedCustomerEmail = val.trim();
      return _cachedCustomerEmail;
    }
    final record = await getActivationRecord();
    if (record.customerEmail != null && record.customerEmail!.isNotEmpty) {
      _cachedCustomerEmail = record.customerEmail!.trim();
      return _cachedCustomerEmail;
    }
    return null;
  }

  static Future<String?> getSavedCustomerMobile() async {
    if (_cachedCustomerMobile != null && _cachedCustomerMobile!.isNotEmpty) {
      return _cachedCustomerMobile;
    }
    final val = await _safeRead(_keySavedCustomerMobile);
    if (val != null && val.isNotEmpty) {
      _cachedCustomerMobile = val.trim();
      return _cachedCustomerMobile;
    }
    final record = await getActivationRecord();
    if (record.customerMobile != null && record.customerMobile!.isNotEmpty) {
      _cachedCustomerMobile = record.customerMobile!.trim();
      return _cachedCustomerMobile;
    }
    return null;
  }

  static Future<void> saveCustomerCredentials({
    required String email,
    required String mobile,
  }) async {
    _cachedCustomerEmail = email.trim();
    _cachedCustomerMobile = mobile.trim();
    await _safeWrite(_keySavedCustomerEmail, _cachedCustomerEmail!);
    await _safeWrite(_keySavedCustomerMobile, _cachedCustomerMobile!);
  }

  // -------------------------------------------------------------
  // LICENSE CHECKPOINT (MONOTONIC TIME & REBOOT BOUNDARY §4, §5, §6)
  // -------------------------------------------------------------

  static Future<LicenseCheckpoint?> getLicenseCheckpoint() async {
    if (_cachedCheckpoint != null) return _cachedCheckpoint;
    final jsonStr = await _safeRead(_keyLicenseCheckpoint);
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final map = jsonDecode(jsonStr) as Map<String, dynamic>;
        _cachedCheckpoint = LicenseCheckpoint.fromJson(map);
        return _cachedCheckpoint;
      } catch (_) {}
    }

    // Fallback file check
    try {
      final dir = await _getSupportDir();
      if (dir != null) {
        final file = File('${dir.path}/$_fallbackCheckpointFile');
        if (file.existsSync()) {
          final content = file.readAsStringSync().trim();
          final map = jsonDecode(content) as Map<String, dynamic>;
          _cachedCheckpoint = LicenseCheckpoint.fromJson(map);
          return _cachedCheckpoint;
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<void> saveLicenseCheckpoint(
    LicenseCheckpoint checkpoint,
  ) async {
    _cachedCheckpoint = checkpoint;
    final jsonStr = jsonEncode(checkpoint.toJson());
    await _safeWrite(_keyLicenseCheckpoint, jsonStr);

    try {
      final dir = await _getSupportDir();
      if (dir != null) {
        final file = File('${dir.path}/$_fallbackCheckpointFile');
        file.writeAsStringSync(jsonStr);
      }
    } catch (_) {}
  }

  static Future<void> clearLicenseCheckpoint() async {
    _cachedCheckpoint = null;
    await _safeDelete(_keyLicenseCheckpoint);
    try {
      final dir = await _getSupportDir();
      if (dir != null) {
        final file = File('${dir.path}/$_fallbackCheckpointFile');
        if (file.existsSync()) file.deleteSync();
      }
    } catch (_) {}
  }

  // -------------------------------------------------------------
  // SANDBOX FALLBACK FILE STORAGE HELPERS
  // -------------------------------------------------------------

  static Future<Directory?> _getSupportDir() async {
    if (_inTest) {
      return Directory('/tmp');
    }
    try {
      return await getApplicationSupportDirectory();
    } catch (_) {
      return null;
    }
  }

  static Future<void> _saveInstallationIdFallback(String id) async {
    try {
      final dir = await _getSupportDir();
      if (dir == null) return;
      final file = File('${dir.path}/$_fallbackInstallationFile');
      file.writeAsStringSync(id);
    } catch (_) {}
  }

  static Future<String?> _readInstallationIdFallback() async {
    try {
      final dir = await _getSupportDir();
      if (dir == null) return null;
      final file = File('${dir.path}/$_fallbackInstallationFile');
      if (file.existsSync()) {
        return file.readAsStringSync().trim();
      }
    } catch (_) {}
    return null;
  }

  static Future<void> _writeFallbackState(ActivationRecord record) async {
    try {
      final dir = await _getSupportDir();
      if (dir == null) return;
      final file = File('${dir.path}/$_fallbackEntitlementFile');
      file.writeAsStringSync(jsonEncode(record.toJson()));
    } catch (_) {}
  }

  static Future<ActivationRecord?> _readFallbackState() async {
    try {
      final dir = await _getSupportDir();
      if (dir == null) return null;
      final file = File('${dir.path}/$_fallbackEntitlementFile');
      if (file.existsSync()) {
        final content = file.readAsStringSync().trim();
        final json = jsonDecode(content) as Map<String, dynamic>;
        return ActivationRecord.fromJson(json);
      }
    } catch (_) {}
    return null;
  }

  /// Clears in-memory cache (primarily for automated testing).
  @visibleForTesting
  static void clearMemoryCache() {
    _memoryMap.clear();
    _cachedInstallationId = null;
    _cachedEntitlement = null;
    _cachedToken = null;
    _cachedRecord = null;
    _cachedLastKnownValidTime = null;
    _cachedRollbackDetected = false;
    _cachedTrialWelcomeAcknowledged = null;
    _cachedPaidWelcomeAcknowledged = null;
    _cachedPharmacyOnboardingCompleted = null;
    _cachedOnboardingTutorialStatus = null;
    _cachedNotificationPermissionPrompted = null;
    _cachedAiApiAccessType = null;
    _cachedAiMonthlyLimit = null;
  }

  // -------------------------------------------------------------
  // AI INVOICE API KEY ACCESS TIER & MONTHLY LIMIT CONFIG
  // -------------------------------------------------------------

  static Future<void> saveAiApiAccessConfig({
    String? accessType,
    int? monthlyLimit,
    bool? isUnlimitedApiAccess,
  }) async {
    final normalizedRaw = accessType?.trim().toUpperCase();
    final isUnlimited =
        isUnlimitedApiAccess == true || normalizedRaw == 'UNLIMITED';
    final effectiveType = isUnlimited ? 'UNLIMITED' : 'LIMITED';
    final effectiveLimit = (monthlyLimit != null && monthlyLimit >= 1)
        ? monthlyLimit
        : (isUnlimited ? 20 : 4);

    _cachedAiApiAccessType = effectiveType;
    _cachedAiMonthlyLimit = effectiveLimit;
    await _safeWrite(_keyAiApiAccessType, effectiveType);
    await _safeWrite(_keyAiMonthlyLimit, '$effectiveLimit');
  }

  static Future<String> getAiApiAccessType({Entitlement? entitlement}) async {
    final ent = entitlement ?? await getEntitlement();
    if (ent != null) {
      if (ent.apiKeyAccessType != null &&
          ent.apiKeyAccessType!.trim().isNotEmpty) {
        return ent.isUnlimitedAiApi ? 'UNLIMITED' : 'LIMITED';
      }
      if (ent.isUnlimitedApiAccess != null) {
        return ent.isUnlimitedApiAccess! ? 'UNLIMITED' : 'LIMITED';
      }
    }
    if (_cachedAiApiAccessType != null && _cachedAiApiAccessType!.isNotEmpty) {
      return _cachedAiApiAccessType!;
    }
    final stored = await _safeRead(_keyAiApiAccessType);
    if (stored != null && stored.trim().isNotEmpty) {
      _cachedAiApiAccessType = stored.trim().toUpperCase() == 'UNLIMITED'
          ? 'UNLIMITED'
          : 'LIMITED';
      return _cachedAiApiAccessType!;
    }
    return 'LIMITED';
  }

  static Future<int> getAiMonthlyLimit({Entitlement? entitlement}) async {
    final ent = entitlement ?? await getEntitlement();
    if (ent != null &&
        ent.apiMonthlyLimit != null &&
        ent.apiMonthlyLimit! >= 1) {
      return ent.apiMonthlyLimit!;
    }
    if (_cachedAiMonthlyLimit != null && _cachedAiMonthlyLimit! >= 1) {
      return _cachedAiMonthlyLimit!;
    }
    final storedRaw = await _safeRead(_keyAiMonthlyLimit);
    final parsed = int.tryParse((storedRaw ?? '').trim());
    if (parsed != null && parsed >= 1) {
      _cachedAiMonthlyLimit = parsed;
      return parsed;
    }
    if (ent != null &&
        (ent.apiKeyAccessType != null || ent.isUnlimitedApiAccess != null)) {
      return ent.effectiveAiMonthlyLimit;
    }
    final accessType = await getAiApiAccessType(entitlement: ent);
    return accessType == 'UNLIMITED' ? 20 : 4;
  }

  // -------------------------------------------------------------
  // AI INVOICE MONTHLY QUOTA CACHE (PER CUSTOMER + CALENDAR MONTH)
  // -------------------------------------------------------------

  static String _aiUsageKey(String customerId, String monthKey) {
    final normCust = customerId.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9_-]'), '_');
    final normMonth = monthKey.trim().replaceAll(RegExp(r'[^0-9-]'), '');
    return '$_keyAiMonthlyUsagePrefix${normCust}_$normMonth';
  }

  static Future<int> getLocalAiMonthlyUsage(
    String customerId,
    String monthKey,
  ) async {
    final raw = await _safeRead(_aiUsageKey(customerId, monthKey));
    final parsed = int.tryParse((raw ?? '').trim()) ?? 0;
    return parsed < 0 ? 0 : parsed;
  }

  static Future<int> syncLocalAiMonthlyUsage(
    String customerId,
    String monthKey,
    int remoteOrKnownUsed,
  ) async {
    final current = await getLocalAiMonthlyUsage(customerId, monthKey);
    final merged = remoteOrKnownUsed > current ? remoteOrKnownUsed : current;
    await _safeWrite(_aiUsageKey(customerId, monthKey), '$merged');
    return merged;
  }

  static Future<int> incrementLocalAiMonthlyUsage(
    String customerId,
    String monthKey, {
    int limit = 4,
  }) async {
    final current = await getLocalAiMonthlyUsage(customerId, monthKey);
    final next = (current + 1).clamp(0, limit);
    await _safeWrite(_aiUsageKey(customerId, monthKey), '$next');
    return next;
  }
}
