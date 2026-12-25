import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:path_provider/path_provider.dart';

import '../config/activation_config.dart';
import '../database/app_database.dart';
import '../models/activation_models.dart';
import 'device_clock_service.dart';
import 'entitlement_storage.dart';
import 'license_manager.dart';
import 'onboarding_tutorial_service.dart';

/// State provider tracking whether the application is activated on this device.
final appActivatedProvider = StateProvider<bool>((ref) => false);

/// Post-activation welcome page presentation state (§28, §29)
enum ActivationWelcomeType { none, freeTrial, paid }

class WelcomePageState {
  final ActivationWelcomeType type;
  final String? customerName;
  final String? trialDuration;
  final Entitlement? entitlement;

  const WelcomePageState({
    this.type = ActivationWelcomeType.none,
    this.customerName,
    this.trialDuration,
    this.entitlement,
  });

  bool get isVisible => type != ActivationWelcomeType.none;
  bool get isFreeTrial => type == ActivationWelcomeType.freeTrial;
  bool get isPaid => type == ActivationWelcomeType.paid;
}

final welcomePageStateProvider = StateProvider<WelcomePageState>(
  (ref) => const WelcomePageState(),
);

class ActivationService {
  // SQLite KV Store Keys
  static const String _kvStatusKey = 'app_activation_status';
  static const String _kvInstallationIdKey = 'app_installation_id';
  static const String _kvRequestIdKey = 'app_request_id';
  static const String _kvCustomerIdKey = 'app_customer_id';
  static const String _kvCustomerEmailKey = 'app_customer_email';
  static const String _kvCustomerMobileKey = 'app_customer_mobile';
  static const String _kvExpiresAtKey = 'app_request_expires_at';
  static const String _kvActivatedAtKey = 'app_activated_at';
  static const String _kvSignatureKey = 'app_activation_signature';

  // Local File Names (Application Support Directory)
  static const String _activationFileName = '.pharmapro_activation';
  static const String _activationStateFileName =
      '.pharmapro_activation_state.json';

  // Constant state strings
  static const String _statusActivated = 'activated';
  static const String _statusRequested = 'activation_requested';
  static const String _statusUnactivated = 'unactivated';

  // Internal secret key used to compute cryptographic signature preventing local tampering
  static const String _kSecuritySalt =
      'PharmaPro_Zeronnn_Secure_Offline_Activation_v1_Secret';

  /// Optional connectivity checker hook (used for automated testing or specialized environments)
  static Future<bool> Function()? connectivityChecker;

  // -------------------------------------------------------------
  // NORMALIZATION HELPERS
  // -------------------------------------------------------------

  /// Normalizes customer email address (trim whitespace and case-insensitive).
  static String normalizeEmail(String input) {
    return input.trim().toLowerCase();
  }

  /// Normalizes Indian mobile number to a standard 10-digit number.
  /// Accepts formats such as:
  /// - 9876543210
  /// - +919876543210
  /// - 09876543210
  /// - +91 9876543210
  /// - +91-9876543210
  static String normalizeIndianMobile(String input) {
    var cleaned = input.replaceAll(RegExp(r'\D'), '');
    if (cleaned.length == 12 && cleaned.startsWith('91')) {
      cleaned = cleaned.substring(2);
    } else if (cleaned.length == 11 && cleaned.startsWith('0')) {
      cleaned = cleaned.substring(1);
    }
    return cleaned;
  }

  /// Validates whether a mobile number matches Indian 10-digit format (starts with 6, 7, 8, 9).
  static bool isValidIndianMobile(String input) {
    final normalized = normalizeIndianMobile(input);
    return normalized.length == 10 &&
        RegExp(r'^[6-9]\d{9}$').hasMatch(normalized);
  }

  /// Validates whether an email address has basic email syntax.
  static bool isValidEmail(String input) {
    final normalized = normalizeEmail(input);
    return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(normalized);
  }

  /// Normalizes activation codes (e.g. "abcd1234" -> "ABCD-1234", trims spaces, handles dashes).
  static String normalizeActivationCode(String input) {
    var cleaned = input.trim().toUpperCase();
    cleaned = cleaned.replaceAll(RegExp(r'[^A-Z0-9\-]'), '');
    if (!cleaned.contains('-') && cleaned.length == 8) {
      cleaned = '${cleaned.substring(0, 4)}-${cleaned.substring(4, 8)}';
    }
    return cleaned;
  }

  // -------------------------------------------------------------
  // CRYPTOGRAPHIC TAMPER DETECTION
  // -------------------------------------------------------------

  /// Computes HMAC-SHA256 signature to guarantee local activation state cannot be tampered with.
  static String computeActivationSignature({
    required String installationId,
    required String requestId,
    required String activatedAt,
  }) {
    final payload = '$installationId:$requestId:$activatedAt:$_statusActivated';
    final key = utf8.encode(_kSecuritySalt);
    final hmac = Hmac(sha256, key);
    return hmac.convert(utf8.encode(payload)).toString();
  }

  // -------------------------------------------------------------
  // INSTALLATION ID PERSISTENCE (UUID v4)
  // -------------------------------------------------------------

  /// Generates a cryptographically secure RFC 4122 Version 4 UUID.
  /// Does NOT use IMEI, MAC address, SIM info, or personal device identifiers.
  static String generateInstallationId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // Version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // Variant 10xxxxxx
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20, 32)}';
  }

  /// Alias for backward compatibility.
  static String generateInstallationUuid() => generateInstallationId();

  /// Retrieves or creates a persistent installation UUID.
  /// Survives app restarts, database restores, and offline use.
  static Future<String> getInstallationId([AppDatabase? db]) async {
    if (db != null) {
      final existingDbId = await db.getKeyValue(_kvInstallationIdKey);
      if (existingDbId != null && existingDbId.trim().isNotEmpty) {
        await EntitlementStorage.saveInstallationId(existingDbId.trim());
        return existingDbId.trim();
      }
    }
    final id = await EntitlementStorage.getInstallationId();
    if (db != null) {
      await db.setKeyValue(_kvInstallationIdKey, id);
    }
    return id;
  }

  /// Alias for backward compatibility.
  static Future<String> getOrCreateInstallationId(AppDatabase db) =>
      getInstallationId(db);

  /// Saves the persistent installation ID.
  static Future<void> saveInstallationId(String id, [AppDatabase? db]) async {
    await EntitlementStorage.saveInstallationId(id.trim());
    if (db != null) {
      await db.setKeyValue(_kvInstallationIdKey, id.trim());
    }
  }

  // -------------------------------------------------------------
  // ACTIVATION STATE CHECK & PERSISTENCE
  // -------------------------------------------------------------

  /// Reads the full persistent activation record.
  static Future<ActivationRecord> getActivationRecord([AppDatabase? db]) async {
    if (db != null) {
      final statusVal = await db.getKeyValue(_kvStatusKey);
      final reqId = await db.getKeyValue(_kvRequestIdKey);
      final cusId = await db.getKeyValue(_kvCustomerIdKey);
      final email = await db.getKeyValue(_kvCustomerEmailKey);
      final mobile = await db.getKeyValue(_kvCustomerMobileKey);
      final expiresAt = await db.getKeyValue(_kvExpiresAtKey);
      final activatedAt = await db.getKeyValue(_kvActivatedAtKey);
      final sig = await db.getKeyValue(_kvSignatureKey);

      if (statusVal == _statusRequested && reqId != null && reqId.isNotEmpty) {
        final currentRecord = await EntitlementStorage.getActivationRecord();
        return currentRecord.copyWith(
          state: ActivationState.activationRequested,
          licenseState: LicenseState.notActivated,
          requestId: reqId,
          customerId: cusId,
          customerEmail: email,
          customerMobile: mobile,
          expiresAt: expiresAt,
        );
      }

      if (statusVal == _statusActivated) {
        final currentRecord = await EntitlementStorage.getActivationRecord();
        return currentRecord.copyWith(
          licenseState: LicenseState.activePaid,
          requestId: reqId,
          customerId: cusId,
          customerEmail: email,
          customerMobile: mobile,
          expiresAt: expiresAt,
          activatedAt: activatedAt,
          signature: sig,
        );
      }
    }

    final record = await EntitlementStorage.getActivationRecord();
    if (record.isActivated) return record;

    return record;
  }

  /// Checks if the app has already been activated on this device.
  /// Fast, offline-first check with zero network calls.
  /// Delegates directly to centralized LicenseManager.
  /// Checks if the app has already been activated on this device.
  /// Fast, offline-first check with zero network calls.
  /// Delegates directly to centralized LicenseManager.
  static Future<bool> isActivated([AppDatabase? db]) async {
    final state = await LicenseManager.checkLicense(db);
    return state.isAccessPermitted;
  }

  /// Saves the complete activation state locally.
  static Future<void> saveActivationState(
    ActivationRecord record, [
    AppDatabase? db,
  ]) async {
    if (db != null) {
      await db.setKeyValue(_kvStatusKey, record.state.toStorageString());
      if (record.requestId != null) {
        await db.setKeyValue(_kvRequestIdKey, record.requestId!);
      }
      if (record.customerId != null) {
        await db.setKeyValue(_kvCustomerIdKey, record.customerId!);
      }
      if (record.customerEmail != null) {
        await db.setKeyValue(_kvCustomerEmailKey, record.customerEmail!);
      }
      if (record.customerMobile != null) {
        await db.setKeyValue(_kvCustomerMobileKey, record.customerMobile!);
      }
      if (record.expiresAt != null) {
        await db.setKeyValue(_kvExpiresAtKey, record.expiresAt!);
      }
      if (record.activatedAt != null) {
        await db.setKeyValue(_kvActivatedAtKey, record.activatedAt!);
      }
      if (record.signature != null) {
        await db.setKeyValue(_kvSignatureKey, record.signature!);
      }
    }
    await _saveActivationRecordToFile(record);
  }

  // -------------------------------------------------------------
  // NETWORK & CONNECTIVITY
  // -------------------------------------------------------------

  /// Checks whether internet connectivity is currently available to Zeronnn Technologies.
  /// Uses direct HTTPS reachability without fragile DNS pre-checks.
  static Future<bool> checkInternetConnectivity({
    Duration timeout = const Duration(seconds: 4),
    HttpClient? customClient,
  }) async {
    if (connectivityChecker != null) {
      try {
        return await connectivityChecker!();
      } catch (_) {
        return false;
      }
    }
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return true;
    }
    HttpClient? client;
    try {
      client = customClient ?? HttpClient()
        ..connectionTimeout = timeout;

      final pingUri = Uri.parse(ActivationConfig.customerNoticesCheckUrl)
          .replace(queryParameters: {'ping': '1'});

      final req = await client.getUrl(pingUri).timeout(timeout);
      req.headers.set(
        'User-Agent',
        '${ActivationConfig.appName}/${ActivationConfig.appVersion} Mobile',
      );
      final res = await req.close().timeout(timeout);
      await res.drain<void>().timeout(const Duration(seconds: 2));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      if (customClient == null) {
        client?.close();
      }
    }
  }

  // -------------------------------------------------------------
  // API INTEGRATION 1: CUSTOMER VALIDATION
  // -------------------------------------------------------------

  /// Validates customer credentials using POST /api/activation/customer/validate.
  /// Normalizes input:
  /// - Email: trim whitespace, case-insensitive
  /// - Mobile: normalize Indian formats to 10-digit number
  /// If validation fails, displays a generic error without disclosing which field was incorrect.
  ///
  /// CRITICAL ARCHITECTURAL GUARANTEE:
  /// The HTTPS request itself is the authoritative connectivity test.
  /// Does NOT use a fragile DNS preflight as a hard gate.
  static Future<CustomerValidationResult> validateCustomer(
    String email,
    String mobile, {
    HttpClient? customClient,
  }) async {
    final normEmail = normalizeEmail(email);
    final normMobile = normalizeIndianMobile(mobile);

    if (normEmail.isEmpty || normMobile.isEmpty) {
      return const CustomerValidationResult(
        success: false,
        error: 'Please enter both your registered email address and mobile number.',
      );
    }

    HttpClient? client;
    try {
      client = customClient ?? HttpClient()
        ..connectionTimeout = ActivationConfig.connectTimeout;

      final uri = Uri.parse(ActivationConfig.customerValidateUrl);
      final request = await client
          .postUrl(uri)
          .timeout(ActivationConfig.connectTimeout);
      request.headers.contentType = ContentType.json;
      request.headers.set('Accept', 'application/json');

      final payload = jsonEncode({'email': normEmail, 'mobile': normMobile});

      request.write(payload);
      final response = await request.close().timeout(
        ActivationConfig.responseTimeout,
      );
      final responseBody = await response.transform(utf8.decoder).join();

      Map<String, dynamic> json = {};
      try {
        json = jsonDecode(responseBody) as Map<String, dynamic>;
      } catch (_) {}

      if (response.statusCode == 200 && json['success'] == true) {
        return CustomerValidationResult(
          success: true,
          customerId: json['customerId']?.toString(),
          customerName: json['customerName']?.toString(),
          shopAddress: json['shopAddress']?.toString(),
          message:
              json['message']?.toString() ?? 'Customer verified successfully.',
        );
      }

      if (response.statusCode >= 500) {
        return CustomerValidationResult(
          success: false,
          error:
              'The activation server encountered an internal error (${response.statusCode}). Please try again in a few moments.',
        );
      }

      if (response.statusCode == 429) {
        return CustomerValidationResult(
          success: false,
          isRateLimited: true,
          error:
              json['error']?.toString() ??
              'Too many attempts. Please try again later.',
        );
      }

      if (response.statusCode == 403) {
        return CustomerValidationResult(
          success: false,
          error:
              json['error']?.toString() ??
              'Access restricted. Please contact ZERONNN TECHNOLOGIES support.',
        );
      }

      // 400, 404 or any other validation failure:
      // DO NOT tell the customer whether the email or mobile number was the incorrect field.
      return const CustomerValidationResult(
        success: false,
        error: 'Customer details could not be verified. Please check your registered email and mobile number.',
      );
    } on SocketException catch (e) {
      debugPrint('Activation network error (SocketException): $e');
      return const CustomerValidationResult(
        success: false,
        isNetworkError: true,
        error: 'Internet connection is required for activation. Please connect to the internet and try again.',
      );
    } on TimeoutException catch (e) {
      debugPrint('Activation network timeout (TimeoutException): $e');
      return const CustomerValidationResult(
        success: false,
        isNetworkError: true,
        error: 'Activation server request timed out. Please check your internet connection and try again.',
      );
    } on HandshakeException catch (e) {
      debugPrint('Activation TLS handshake error (HandshakeException): $e');
      return const CustomerValidationResult(
        success: false,
        error: 'Secure connection to the activation server failed (TLS handshake error). Please verify your device date and time are accurate.',
      );
    } on HttpException catch (e) {
      debugPrint('Activation HTTP error (HttpException): $e');
      return CustomerValidationResult(
        success: false,
        isNetworkError: true,
        error: 'HTTP communication error (${e.message}). Please try again.',
      );
    } on FormatException catch (e) {
      debugPrint('Activation format error (FormatException): $e');
      return const CustomerValidationResult(
        success: false,
        error: 'The activation server returned an unexpected response format. Please try again later.',
      );
    } catch (e) {
      debugPrint('Customer validate unexpected error: $e');
      return CustomerValidationResult(
        success: false,
        error: 'Unable to verify customer details: ${e.toString()}',
      );
    } finally {
      if (customClient == null) {
        client?.close();
      }
    }
  }

  // -------------------------------------------------------------
  // API INTEGRATION 2: ACTIVATION REQUEST
  // -------------------------------------------------------------

  /// Sends or restores an activation request via POST /api/activation/request.
  /// Transmits installationId, email, mobile, customerId, appName, appVersion, and platform.
  /// Does NOT receive an activation code (server only returns Request ID).
  static Future<ActivationRequestResult> requestActivation({
    String? email,
    String? mobile,
    String? customerId,
    AppDatabase? db,
    HttpClient? customClient,
    bool forceNew = false,
  }) async {
    final installationId = await getInstallationId(db);
    final effectiveEmail =
        email ??
        (db != null ? await db.getKeyValue(_kvCustomerEmailKey) : null) ??
        'customer@example.com';
    final effectiveMobile =
        mobile ??
        (db != null ? await db.getKeyValue(_kvCustomerMobileKey) : null) ??
        '9876543210';
    final normEmail = normalizeEmail(effectiveEmail);
    final normMobile = normalizeIndianMobile(effectiveMobile);

    if (normEmail.isNotEmpty && normMobile.isNotEmpty) {
      await EntitlementStorage.saveCustomerCredentials(
        email: normEmail,
        mobile: normMobile,
      );
    }

    // 1. Check if a non-expired request already exists
    if (!forceNew && db != null) {
      final record = await getActivationRecord(db);
      if (record.isRequested &&
          record.requestId != null &&
          record.requestId!.isNotEmpty) {
        if (record.expiresAt != null) {
          try {
            final exp = DateTime.parse(record.expiresAt!);
            if (exp.isAfter(DateTime.now())) {
              return ActivationRequestResult(
                success: true,
                requestId: record.requestId,
                customerId: record.customerId,
                expiresAt: record.expiresAt,
                isExisting: true,
                message: 'Pending activation request restored.',
              );
            }
          } catch (_) {}
        } else {
          return ActivationRequestResult(
            success: true,
            requestId: record.requestId,
            customerId: record.customerId,
            isExisting: true,
            message: 'Pending activation request restored.',
          );
        }
      }
    }

    // 2. Send HTTP POST to production request endpoint (authoritative connectivity test)
    HttpClient? client;
    try {
      client = customClient ?? HttpClient()
        ..connectionTimeout = ActivationConfig.connectTimeout;

      final uri = Uri.parse(ActivationConfig.requestUrl);
      final request = await client
          .postUrl(uri)
          .timeout(ActivationConfig.connectTimeout);
      request.headers.contentType = ContentType.json;
      request.headers.set('Accept', 'application/json');

      final payload = jsonEncode({
        'installationId': installationId,
        'email': normEmail,
        'mobile': normMobile,
        if (customerId != null && customerId.isNotEmpty)
          'customerId': customerId,
        'appName': ActivationConfig.appName,
        'appVersion': ActivationConfig.appVersion,
        'platform': ActivationConfig.currentPlatform,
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

      if (response.statusCode == 200 && json['success'] == true) {
        final reqId = json['requestId']?.toString() ?? '';
        final resolvedCustomerId = json['customerId']?.toString() ?? customerId;
        final resolvedCustomerName = json['customerName']?.toString();
        final accountType = json['accountType']?.toString();
        final planType = json['planType']?.toString();
        final isPermanent =
            json['isPermanent'] == true ||
            json['isPermanent'] == 1 ||
            json['isPermanent'] == '1' ||
            json['isPermanent'] == 'true' ||
            planType == 'PERMANENTLY_PAID';
        final trialDuration = json['trialDuration']?.toString();
        final trialStatus = json['trialStatus']?.toString();
        final subMonths = json['subscriptionDurationMonths'] is int
            ? json['subscriptionDurationMonths'] as int
            : int.tryParse(
                json['subscriptionDurationMonths']?.toString() ?? '',
              );
        final subStartedAt = json['subscriptionStartedAt']?.toString();
        final subExpiresAt = json['subscriptionExpiresAt']?.toString();
        final expiresAt = json['expiresAt']?.toString();
        final message =
            json['message']?.toString() ?? 'Activation request registered.';
        final isExisting = json['isExisting'] == true;

        if (reqId.isNotEmpty) {
          if (db != null) {
            await db.setKeyValue(_kvStatusKey, _statusRequested);
            await db.setKeyValue(_kvRequestIdKey, reqId);
            if (resolvedCustomerId != null) {
              await db.setKeyValue(_kvCustomerIdKey, resolvedCustomerId);
            }
            await db.setKeyValue(_kvCustomerEmailKey, normEmail);
            await db.setKeyValue(_kvCustomerMobileKey, normMobile);
            if (expiresAt != null) {
              await db.setKeyValue(_kvExpiresAtKey, expiresAt);
            }
          }

          final updatedRecord = ActivationRecord(
            licenseState: LicenseState.notActivated,
            installationId: installationId,
            requestId: reqId,
            customerId: resolvedCustomerId,
            customerName: resolvedCustomerName,
            customerEmail: normEmail,
            customerMobile: normMobile,
            planType: planType,
            isPermanent: isPermanent,
            subscriptionDurationMonths: subMonths,
            subscriptionStartedAt: subStartedAt,
            subscriptionExpiresAt: subExpiresAt,
            expiresAt: expiresAt,
            message: message,
          );
          await EntitlementStorage.saveActivationRecord(updatedRecord);

          return ActivationRequestResult(
            success: true,
            requestId: reqId,
            customerId: resolvedCustomerId,
            customerName: resolvedCustomerName,
            accountType: accountType,
            planType: planType,
            isPermanent: isPermanent,
            trialDuration: trialDuration,
            trialStatus: trialStatus,
            subscriptionDurationMonths: subMonths,
            subscriptionStartedAt: subStartedAt,
            subscriptionExpiresAt: subExpiresAt,
            expiresAt: expiresAt,
            isExisting: isExisting,
            message: message,
          );
        }
      }

      if (response.statusCode >= 500) {
        return ActivationRequestResult(
          success: false,
          error:
              'The activation server encountered an internal error (${response.statusCode}). Please try again in a few moments.',
        );
      }

      if (response.statusCode == 403) {
        final statusStr = json['status']?.toString();
        final err =
            json['error']?.toString() ??
            'This installation is locked to another account.';
        return ActivationRequestResult(
          success: false,
          isInstallationLocked:
              statusStr == 'installation_locked' ||
              err.toLowerCase().contains('locked'),
          error: err,
        );
      }

      if (response.statusCode == 429) {
        final err =
            json['error']?.toString() ??
            'Too many activation requests. Please wait a few moments and try again.';
        return ActivationRequestResult(
          success: false,
          isRateLimited: true,
          error: err,
        );
      }

      final errorMsg =
          json['error']?.toString() ??
          (response.statusCode == 404
              ? 'Activation request endpoint not found on server (404).'
              : 'Failed to register activation request (Server error ${response.statusCode}).');
      return ActivationRequestResult(success: false, error: errorMsg);
    } on SocketException catch (e) {
      debugPrint('Request activation network error (SocketException): $e');
      return const ActivationRequestResult(
        success: false,
        isNetworkError: true,
        error: 'Internet connection is required for activation. Please connect to the internet and try again.',
      );
    } on TimeoutException catch (e) {
      debugPrint('Request activation timeout (TimeoutException): $e');
      return const ActivationRequestResult(
        success: false,
        isNetworkError: true,
        error: 'Activation server request timed out. Please check your internet connection and try again.',
      );
    } on HandshakeException catch (e) {
      debugPrint('Request activation TLS error (HandshakeException): $e');
      return const ActivationRequestResult(
        success: false,
        error: 'Secure connection to the activation server failed (TLS handshake error). Please verify your device date and time are accurate.',
      );
    } on HttpException catch (e) {
      debugPrint('Request activation HTTP error (HttpException): $e');
      return ActivationRequestResult(
        success: false,
        isNetworkError: true,
        error: 'HTTP communication error (${e.message}). Please try again.',
      );
    } on FormatException catch (e) {
      debugPrint('Request activation format error (FormatException): $e');
      return const ActivationRequestResult(
        success: false,
        error: 'The activation server returned an unexpected response format. Please try again later.',
      );
    } catch (e) {
      debugPrint('Request activation unexpected error: $e');
      return ActivationRequestResult(
        success: false,
        error: 'Unable to connect to the activation server: ${e.toString()}',
      );
    } finally {
      if (customClient == null) {
        client?.close();
      }
    }
  }

  // -------------------------------------------------------------
  // API INTEGRATION 3: ACTIVATION CODE VERIFICATION
  // -------------------------------------------------------------

  /// Verifies the entered activation code via POST /api/activation/verify.
  /// Normalizes input (XXXX-XXXX format).
  /// Code is NEVER permanently stored or logged.
  static Future<ActivationVerifyResult> verifyActivationCode(
    String enteredCode, {
    AppDatabase? db,
    HttpClient? customClient,
  }) async {
    final normalized = normalizeActivationCode(enteredCode);
    if (normalized.isEmpty) {
      return const ActivationVerifyResult(
        success: false,
        status: 'invalid',
        error: 'Please enter your activation code.',
      );
    }

    final installationId = await getInstallationId(db);
    final record = await getActivationRecord(db);
    final requestId = record.requestId;

    if (requestId == null || requestId.isEmpty) {
      return const ActivationVerifyResult(
        success: false,
        status: 'no_request',
        error: 'No active Request ID found. Please request activation first.',
      );
    }

    // 2. Direct HTTP POST to production verification endpoint (authoritative connectivity test)
    HttpClient? client;
    try {
      client = customClient ?? HttpClient()
        ..connectionTimeout = ActivationConfig.connectTimeout;

      final uri = Uri.parse(ActivationConfig.verifyUrl);
      final request = await client
          .postUrl(uri)
          .timeout(ActivationConfig.connectTimeout);
      request.headers.contentType = ContentType.json;
      request.headers.set('Accept', 'application/json');

      final payload = jsonEncode({
        'requestId': requestId,
        'installationId': installationId,
        'activationCode': normalized,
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

      final isSuccess = json['success'] == true;
      final status = json['status']?.toString().toLowerCase() ?? '';

      // 1. Success: Activation Confirmed by Server (§8 & §9)
      if (response.statusCode == 200 &&
          isSuccess &&
          (status == _statusActivated || status == 'activated')) {
        final activatedAt =
            json['activatedAt']?.toString() ??
            DateTime.now().toUtc().toIso8601String();
        final message =
            json['message']?.toString() ??
            'PharmaPro has been activated successfully.';
        final customerName = json['customerName']?.toString();
        final accountType =
            json['accountType']?.toString().toUpperCase() ?? 'PAID';
        final token = json['entitlementToken']?.toString() ?? 'tok-$requestId';

        final apiAccess = Entitlement.extractApiAccessFromPayload(json);

        Entitlement? ent;
        if (json['entitlement'] is Map<String, dynamic>) {
          ent = Entitlement.fromJson(
            json['entitlement'] as Map<String, dynamic>,
          );
          if (apiAccess.apiKeyAccessType != null ||
              apiAccess.apiMonthlyLimit != null ||
              apiAccess.isUnlimitedApiAccess != null) {
            ent = ent.copyWithApiKeyAccess(
              apiKeyAccessType: apiAccess.apiKeyAccessType,
              apiMonthlyLimit: apiAccess.apiMonthlyLimit,
              isUnlimitedApiAccess: apiAccess.isUnlimitedApiAccess,
            );
          }
        } else {
          final planType = json['planType']?.toString();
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
                );

          ent = Entitlement(
            customerId:
                json['customerId']?.toString() ?? record.customerId ?? '',
            customerName: customerName,
            accountType: accountType,
            planType: planType,
            isPermanent: isPermanent,
            status: accountType == 'FREE_TRIAL' ? 'TRIAL_ACTIVE' : 'ACTIVE',
            trialDuration: json['trialDuration']?.toString(),
            trialStartedAt: json['trialStartedAt']?.toString() ?? activatedAt,
            trialExpiresAt: json['trialExpiresAt']?.toString(),
            subscriptionDurationMonths: subMonths,
            subscriptionStartedAt: json['subscriptionStartedAt']?.toString(),
            subscriptionExpiresAt: json['subscriptionExpiresAt']?.toString(),
            activatedAt: activatedAt,
            apiKeyAccessType: apiAccess.apiKeyAccessType,
            apiMonthlyLimit: apiAccess.apiMonthlyLimit,
            isUnlimitedApiAccess: apiAccess.isUnlimitedApiAccess,
            installationId: installationId,
            entitlementId:
                json['entitlementId']?.toString() ?? 'ENT-$requestId',
            issuedAt: activatedAt,
            appName: ActivationConfig.appName,
            signature: json['signature']?.toString() ?? '',
          );
        }

        // Store entitlement & API access config securely in EntitlementStorage
        await EntitlementStorage.saveEntitlement(
          entitlement: ent,
          token: token,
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
              ent.customerId,
              monthKey,
              usedRaw,
            );
          }
        }

        if (ent.subscriptionStartDateTime != null) {
          await EntitlementStorage.saveLastKnownValidTime(
            ent.subscriptionStartDateTime!,
          );
        } else if (ent.trialStartDateTime != null) {
          await EntitlementStorage.saveLastKnownValidTime(
            ent.trialStartDateTime!,
          );
        }

        // Record activation success
        await recordActivationSuccess(
          db,
          requestId: requestId,
          customerId: ent.customerId,
          customerName: customerName ?? ent.customerName,
          customerEmail: record.customerEmail,
          customerMobile: record.customerMobile,
          activatedAt: activatedAt,
          accountType: accountType,
          entitlement: ent,
          entitlementToken: token,
          message: message,
          clearDemoData: false,
        );

        return ActivationVerifyResult(
          success: true,
          status: _statusActivated,
          customerId: ent.customerId,
          customerName: customerName ?? ent.customerName,
          accountType: accountType,
          planType: ent.planType,
          isPermanent: ent.isPermanentlyPaid,
          subscriptionDurationMonths: ent.subscriptionDurationMonths,
          subscriptionStartedAt: ent.subscriptionStartedAt,
          subscriptionExpiresAt: ent.subscriptionExpiresAt,
          activatedAt: activatedAt,
          apiKeyAccessType: apiAccess.apiKeyAccessType ?? ent.apiKeyAccessType,
          apiMonthlyLimit: apiAccess.apiMonthlyLimit ?? ent.apiMonthlyLimit,
          isUnlimitedApiAccess:
              apiAccess.isUnlimitedApiAccess ?? ent.isUnlimitedAiApi,
          entitlement: ent,
          entitlementToken: token,
          message: message,
        );
      }

      if (response.statusCode >= 500) {
        return ActivationVerifyResult(
          success: false,
          status: 'error',
          error:
              'The activation server encountered an internal error (${response.statusCode}). Please try again in a few moments.',
        );
      }

      // 2. Lockout (HTTP 429)
      if (response.statusCode == 429 || status == 'locked') {
        final err =
            json['error']?.toString() ??
            'Too many failed attempts. Please try again later.';
        return ActivationVerifyResult(
          success: false,
          status: 'locked',
          retryAfterMinutes: 15,
          error: err,
        );
      }

      // 3. Expired request
      if (status == 'expired' ||
          (json['error']?.toString().toLowerCase().contains('expired') ??
              false)) {
        if (db != null) {
          await resetPendingRequest(db);
        }
        return const ActivationVerifyResult(
          success: false,
          status: 'expired',
          error: 'This activation request has expired. Please request a new activation.',
        );
      }

      // 4. Already used
      if (status == 'already_used') {
        return ActivationVerifyResult(
          success: false,
          status: 'already_used',
          error:
              json['error']?.toString() ??
              'This activation code has already been used.',
        );
      }

      // 5. Invalid code
      final errorMsg = json['error']?.toString() ?? 'Invalid activation code.';
      int? attempts;
      final match = RegExp(
        r'(\d+)\s+attempts?\s+remaining',
        caseSensitive: false,
      ).firstMatch(errorMsg);
      if (match != null) {
        attempts = int.tryParse(match.group(1) ?? '');
      }

      return ActivationVerifyResult(
        success: false,
        status: 'invalid',
        remainingAttempts: attempts,
        error: errorMsg,
      );
    } on SocketException catch (e) {
      debugPrint('Verify activation network error (SocketException): $e');
      return const ActivationVerifyResult(
        success: false,
        status: 'error',
        isNetworkError: true,
        error: 'Internet connection is required for activation. Please connect to the internet and try again.',
      );
    } on TimeoutException catch (e) {
      debugPrint('Verify activation timeout (TimeoutException): $e');
      return const ActivationVerifyResult(
        success: false,
        status: 'error',
        isNetworkError: true,
        error: 'Activation server request timed out. Please check your internet connection and try again.',
      );
    } on HandshakeException catch (e) {
      debugPrint('Verify activation TLS error (HandshakeException): $e');
      return const ActivationVerifyResult(
        success: false,
        status: 'error',
        error: 'Secure connection to the activation server failed (TLS handshake error). Please verify your device date and time are accurate.',
      );
    } on HttpException catch (e) {
      debugPrint('Verify activation HTTP error (HttpException): $e');
      return ActivationVerifyResult(
        success: false,
        status: 'error',
        isNetworkError: true,
        error: 'HTTP communication error (${e.message}). Please try again.',
      );
    } on FormatException catch (e) {
      debugPrint('Verify activation format error (FormatException): $e');
      return const ActivationVerifyResult(
        success: false,
        status: 'error',
        error: 'The activation server returned an unexpected response format. Please try again later.',
      );
    } catch (e) {
      debugPrint('Verify activation unexpected error: $e');
      return ActivationVerifyResult(
        success: false,
        status: 'error',
        error: 'Unable to connect to the activation server: ${e.toString()}',
      );
    } finally {
      if (customClient == null) {
        client?.close();
      }
    }
  }

  /// Alias for backward compatibility with older tests.
  static Future<ActivationVerifyResult> verifyActivation(
    AppDatabase db,
    String enteredCode, {
    HttpClient? customClient,
  }) => verifyActivationCode(enteredCode, db: db, customClient: customClient);

  /// Helper used by existing test suites or direct invocation.
  static Future<bool> verifyAndActivate(
    AppDatabase db,
    String input, {
    HttpClient? customClient,
  }) async {
    final result = await verifyActivationCode(
      input,
      db: db,
      customClient: customClient,
    );
    return result.success;
  }

  // -------------------------------------------------------------
  // STATE MANAGEMENT HELPERS
  // -------------------------------------------------------------

  /// Clears an expired or discarded pending request ID.
  static Future<void> resetPendingRequest(AppDatabase db) async {
    try {
      await db.removeKeyValue(_kvRequestIdKey);
      await db.removeKeyValue(_kvExpiresAtKey);
      await db.setKeyValue(_kvStatusKey, _statusUnactivated);

      final installationId = await getInstallationId(db);
      final resetRecord = ActivationRecord(
        licenseState: LicenseState.notActivated,
        installationId: installationId,
      );
      await EntitlementStorage.saveActivationRecord(resetRecord);
      await _saveActivationRecordToFile(resetRecord);
    } catch (e) {
      debugPrint('Error resetting pending request: $e');
    }
  }

  /// Records successful activation state in SQLite and local backup files with cryptographic signature.
  static Future<void> recordActivationSuccess(
    AppDatabase? db, {
    required String requestId,
    String? customerId,
    String? customerName,
    String? customerEmail,
    String? customerMobile,
    String? activatedAt,
    String? accountType,
    Entitlement? entitlement,
    String? entitlementToken,
    String? message,
    bool clearDemoData = false,
  }) async {
    final installationId = await getInstallationId(db);
    final timestamp = activatedAt ?? DateTime.now().toUtc().toIso8601String();
    final effectiveAccountType =
        accountType ?? entitlement?.accountType ?? 'PAID';

    final signature = computeActivationSignature(
      installationId: installationId,
      requestId: requestId,
      activatedAt: timestamp,
    );

    if (db != null) {
      await db.setKeyValue(_kvStatusKey, _statusActivated);
      await db.setKeyValue(_kvRequestIdKey, requestId);
      if (customerId != null) {
        await db.setKeyValue(_kvCustomerIdKey, customerId);
      }
      if (customerEmail != null) {
        await db.setKeyValue(_kvCustomerEmailKey, customerEmail);
      }
      if (customerMobile != null) {
        await db.setKeyValue(_kvCustomerMobileKey, customerMobile);
      }
      await db.setKeyValue(_kvActivatedAtKey, timestamp);
      await db.setKeyValue(_kvSignatureKey, signature);

      try {
        final currentSettings = await db.getSettings();
        if (currentSettings.storeName == 'Pharma Pro Plus' ||
            currentSettings.storeName == 'Pharma Plus' ||
            currentSettings.storeName == 'PharmaPro' ||
            currentSettings.storeName.isEmpty) {
          // Keep pharmacy fields clean for manual entry per user requirements
          await db.updateSettings(
            const StoreSettingsCompanion(
              storeName: Value('Pharma Pro Plus'),
              ownerName: Value(''),
              phone: Value(''),
              email: Value(''),
              address: Value(''),
              gstNumber: Value(''),
              drugLicenseNumber: Value(''),
            ),
          );
        }
      } catch (_) {}
    }

    // Only initialize tutorial state for genuinely new installs that have never
    // run onboarding or configured an existing pharmacy; never re-trigger on renewals.
    final canShowInitialTutorial = db != null
        ? await OnboardingTutorialService.isEligible(db)
        : (await EntitlementStorage.getOnboardingTutorialStatus() ==
                  OnboardingTutorialStatus.notStarted &&
              !(await EntitlementStorage.isPharmacyOnboardingCompleted()));
    if (canShowInitialTutorial) {
      await EntitlementStorage.setPharmacyOnboardingCompleted(false);
      await EntitlementStorage.setOnboardingTutorialStatus(
        OnboardingTutorialStatus.notStarted,
      );
    }

    final activeEntitlement =
        entitlement ??
        Entitlement(
          customerId: customerId ?? '',
          customerName: customerName,
          accountType: effectiveAccountType,
          status: 'ACTIVE',
          installationId: installationId,
          entitlementId: 'ENT-$requestId',
          issuedAt: timestamp,
          appName: ActivationConfig.appName,
          signature: signature,
        );

    final activeRecord = ActivationRecord(
      licenseState: activeEntitlement.isPaid
          ? LicenseState.activePaid
          : LicenseState.activeTrial,
      installationId: installationId,
      requestId: requestId,
      customerId: customerId ?? activeEntitlement.customerId,
      customerName: customerName ?? activeEntitlement.customerName,
      customerEmail: customerEmail,
      customerMobile: customerMobile,
      planType: activeEntitlement.planType,
      isPermanent: activeEntitlement.isPermanentlyPaid,
      subscriptionDurationMonths: activeEntitlement.subscriptionDurationMonths,
      subscriptionStartedAt: activeEntitlement.subscriptionStartedAt,
      subscriptionExpiresAt: activeEntitlement.subscriptionExpiresAt,
      activatedAt: timestamp,
      signature: signature,
      message: message,
      entitlementToken: entitlementToken ?? 'tok-$requestId',
      entitlement: activeEntitlement,
    );

    await EntitlementStorage.saveEntitlement(
      entitlement: activeEntitlement,
      token: entitlementToken ?? 'tok-$requestId',
    );
    await EntitlementStorage.saveActivationRecord(activeRecord);

    if (customerEmail != null && customerMobile != null) {
      await EntitlementStorage.saveCustomerCredentials(
        email: customerEmail,
        mobile: customerMobile,
      );
    }

    final clockInfo = await DeviceClockService.getClockInfo();
    final nowUtc =
        DateTime.tryParse(timestamp)?.toUtc() ?? DateTime.now().toUtc();
    int remMs = 0;
    if (activeEntitlement.isPaid && !activeEntitlement.isPermanentlyPaid) {
      final exp = activeEntitlement.subscriptionExpiresDateTime;
      remMs = exp != null ? exp.difference(nowUtc).inMilliseconds : 0;
    } else if (activeEntitlement.isFreeTrial) {
      final exp = activeEntitlement.trialExpiresDateTime;
      remMs = exp != null ? exp.difference(nowUtc).inMilliseconds : 0;
    }
    final initialCheckpoint = LicenseCheckpoint(
      remainingDurationMs: remMs > 0 ? remMs : 0,
      elapsedRealtimeAtSyncMs: clockInfo.elapsedRealtimeMs,
      bootTimeAtSyncMs: clockInfo.bootTimeMs,
      lastTrustedWallClockUtc: nowUtc,
      serverTimeAtSyncUtc: nowUtc,
      rebootRequiresOnline: false,
      entitlementStatus: activeEntitlement.status,
      planType: activeEntitlement.planType,
    );
    await EntitlementStorage.saveLicenseCheckpoint(initialCheckpoint);

    await _writeLegacyActivationFlag();

    if (clearDemoData && db != null) {
      try {
        await db.clearAllTransactionalData();
      } catch (_) {}
    }
  }

  // -------------------------------------------------------------
  // LOCAL FILE STORAGE HELPERS
  // -------------------------------------------------------------

  static Future<void> _saveActivationRecordToFile(
    ActivationRecord record,
  ) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/$_activationStateFileName');
      await file.writeAsString(jsonEncode(record.toJson()));

      if (record.isActivated) {
        await _writeLegacyActivationFlag();
      }
    } catch (_) {}
  }

  static Future<void> _writeLegacyActivationFlag() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/$_activationFileName');
      await file.writeAsString(_statusActivated);
    } catch (_) {}
  }
}
