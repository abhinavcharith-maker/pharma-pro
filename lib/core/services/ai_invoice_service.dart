import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import '../config/activation_config.dart';
import '../config/ai_secrets.g.dart';
import '../database/app_database.dart';
import '../models/activation_models.dart';
import '../models/receipt_extracted_item.dart';
import '../utils/indian_date_formatter.dart';
import 'activation_service.dart';
import 'entitlement_storage.dart';
import 'license_manager.dart';
import 'smart_medicine_matcher.dart';

class AiInvoiceException implements Exception {
  final String code;
  final String message;
  final bool isOffline;
  final bool quotaConsumed;

  const AiInvoiceException({
    required this.code,
    required this.message,
    this.isOffline = false,
    this.quotaConsumed = false,
  });

  @override
  String toString() => message;
}

class AiInvoiceCredentials {
  final String customerId;
  final String installationId;
  final String entitlementToken;
  final String appId;

  const AiInvoiceCredentials({
    required this.customerId,
    required this.installationId,
    required this.entitlementToken,
    required this.appId,
  });
}

class AiInvoiceQuota {
  final String customerId;
  final String monthKey;
  final String accessType; // 'LIMITED' | 'UNLIMITED'
  final bool isUnlimited;
  final int limit;
  final int used;
  final int activeInFlight;
  final int remaining;
  final String resetAtDisplay;
  final bool isRemoteAuthoritative;

  const AiInvoiceQuota({
    required this.customerId,
    required this.monthKey,
    this.accessType = 'LIMITED',
    this.isUnlimited = false,
    this.limit = 4,
    required this.used,
    this.activeInFlight = 0,
    required this.remaining,
    required this.resetAtDisplay,
    this.isRemoteAuthoritative = false,
  });

  bool get isExhausted => remaining <= 0;

  factory AiInvoiceQuota.fromJson(
    Map<String, dynamic> json, {
    required String fallbackCustomerId,
    required String fallbackMonthKey,
    required String fallbackResetDisplay,
    bool isRemoteAuthoritative = true,
  }) {
    final rawType =
        (json['apiKeyAccessType'] ?? json['accessType'])
            ?.toString()
            .trim()
            .toUpperCase();
    final isUnlimited =
        json['isUnlimited'] == true ||
        json['isUnlimitedApiAccess'] == true ||
        rawType == 'UNLIMITED';
    final accessType = isUnlimited ? 'UNLIMITED' : 'LIMITED';
    final rawLimit =
        (json['limit'] as num?)?.toInt() ??
        (json['monthlyLimit'] as num?)?.toInt();
    final limit = (rawLimit != null && rawLimit >= 1)
        ? rawLimit
        : (isUnlimited ? 20 : 4);
    final used = max(0, (json['used'] as num?)?.toInt() ?? 0);
    final inFlight = max(0, (json['activeInFlight'] as num?)?.toInt() ?? 0);
    final remainingRaw = (json['remaining'] as num?)?.toInt();
    final remaining = remainingRaw != null
        ? max(0, remainingRaw)
        : max(0, limit - used - inFlight);
    return AiInvoiceQuota(
      customerId: (json['customerId'] as String?)?.trim().isNotEmpty == true
          ? (json['customerId'] as String).trim()
          : fallbackCustomerId,
      monthKey: (json['monthKey'] as String?)?.trim().isNotEmpty == true
          ? (json['monthKey'] as String).trim()
          : fallbackMonthKey,
      accessType: accessType,
      isUnlimited: isUnlimited,
      limit: limit,
      used: used,
      activeInFlight: inFlight,
      remaining: remaining,
      resetAtDisplay:
          (json['resetAtDisplay'] as String?)?.trim().isNotEmpty == true
              ? (json['resetAtDisplay'] as String).trim()
              : fallbackResetDisplay,
      isRemoteAuthoritative: isRemoteAuthoritative,
    );
  }
}

class ParsedAiInvoiceItem {
  final String medicineName;
  final String? batchNumber;
  final int? expiryMonth;
  final int? expiryYear;
  final String? expiryRaw;
  final double? quantity;
  final double? freeQuantity;
  final String quantityType; // sheets | units | unknown
  final double? purchaseRate;
  final double? mrp;
  final String rateType; // per_sheet | per_unit | unknown
  final int? unitsPerSheet;
  final String? packRaw;
  final String? hsnCode;
  final double? gstPercent;
  final String? rawLine;
  final String confidence;

  const ParsedAiInvoiceItem({
    required this.medicineName,
    this.batchNumber,
    this.expiryMonth,
    this.expiryYear,
    this.expiryRaw,
    this.quantity,
    this.freeQuantity,
    this.quantityType = 'unknown',
    this.purchaseRate,
    this.mrp,
    this.rateType = 'unknown',
    this.unitsPerSheet,
    this.packRaw,
    this.hsnCode,
    this.gstPercent,
    this.rawLine,
    this.confidence = 'medium',
  });

  factory ParsedAiInvoiceItem.fromJson(Map<String, dynamic> json) {
    int? parseInt(dynamic v) {
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v.trim());
      return null;
    }

    double? parseDouble(dynamic v) {
      if (v is double) return v.isFinite ? v : null;
      if (v is num) return v.toDouble();
      if (v is String) {
        final cleaned =
            v.replaceAll(',', '').replaceAll(RegExp(r'[₹$%]'), '').trim();
        final parsed = double.tryParse(cleaned);
        return (parsed != null && parsed.isFinite) ? parsed : null;
      }
      return null;
    }

    String? cleanStr(dynamic v) {
      if (v == null) return null;
      final s = v.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
      if (s.isEmpty) return null;
      final lower = s.toLowerCase();
      if (const {'null', 'n/a', 'na', 'none', 'nil', '-', '--', 'unknown'}
          .contains(lower)) {
        return null;
      }
      return s;
    }

    final rawName = cleanStr(json['medicineName'] ?? json['n']) ?? '';
    final rawBatch = cleanStr(json['batchNumber'] ?? json['b'])
        ?.replaceAll(RegExp(r'\s+'), '')
        .toUpperCase();

    var expMonth = parseInt(json['expiryMonth'] ?? json['em']);
    var expYear = parseInt(json['expiryYear'] ?? json['ey']);
    if (expYear != null && expYear >= 0 && expYear < 100) {
      expYear += 2000;
    }
    if (expMonth == null ||
        expYear == null ||
        expMonth < 1 ||
        expMonth > 12 ||
        expYear < 2000 ||
        expYear > 2099) {
      expMonth = null;
      expYear = null;
    }

    final qty = parseDouble(json['quantity'] ?? json['q']);
    final freeQty = parseDouble(
      json['freeQuantity'] ?? json['free'] ?? json['freeQty'],
    );
    final qTypeRaw =
        ((json['quantityType'] ?? json['qt'])?.toString() ?? '').trim().toLowerCase();
    final qType =
        (qTypeRaw == 'sheets' || qTypeRaw == 'units') ? qTypeRaw : 'unknown';

    final rate = parseDouble(json['purchaseRate'] ?? json['r']);
    final mrpRaw = parseDouble(
      json['mrp'] ?? json['mrpPerSheet'] ?? json['retailPrice'],
    );
    final rTypeRaw =
        ((json['rateType'] ?? json['rt'])?.toString() ?? '').trim().toLowerCase();
    final rType = (rTypeRaw == 'per_sheet' || rTypeRaw == 'per_unit')
        ? rTypeRaw
        : (qType == 'sheets'
            ? 'per_sheet'
            : (qType == 'units' ? 'per_unit' : 'unknown'));

    final packRaw = cleanStr(json['pack'] ?? json['pk'] ?? json['packSize']);
    final upsRaw = parseInt(json['unitsPerSheet'] ?? json['ups']);
    final ups = (upsRaw != null && upsRaw > 0 && upsRaw <= 1000) ? upsRaw : null;

    final hsn =
        cleanStr(json['hsnCode'] ?? json['hsn'])?.replaceAll(RegExp(r'\s+'), '');
    final gstRaw = parseDouble(
      json['gstPercent'] ??
          json['gst'] ??
          json['gstPercentage'] ??
          json['igstPercent'] ??
          json['igst'],
    );
    final cgstRaw = parseDouble(json['cgstPercent'] ?? json['cgst']);
    final sgstRaw = parseDouble(json['sgstPercent'] ?? json['sgst']);

    double? resolvedGst;
    if (cgstRaw != null && sgstRaw != null && cgstRaw >= 0 && sgstRaw >= 0) {
      final combined = double.parse((cgstRaw + sgstRaw).toStringAsFixed(2));
      if (gstRaw == null ||
          (gstRaw - cgstRaw).abs() < 0.01 ||
          (gstRaw - sgstRaw).abs() < 0.01 ||
          (gstRaw - combined).abs() < 0.05) {
        resolvedGst = combined;
      } else {
        resolvedGst = gstRaw;
      }
    } else if (gstRaw != null) {
      resolvedGst = gstRaw;
    } else if (cgstRaw != null && cgstRaw >= 0) {
      resolvedGst = double.parse((cgstRaw * 2).toStringAsFixed(2));
    } else if (sgstRaw != null && sgstRaw >= 0) {
      resolvedGst = double.parse((sgstRaw * 2).toStringAsFixed(2));
    }
    final gst =
        (resolvedGst != null && resolvedGst >= 0 && resolvedGst <= 100)
            ? resolvedGst
            : null;

    final confRaw = (json['confidence']?.toString() ?? '').trim().toLowerCase();
    final conf = (confRaw == 'high' || confRaw == 'medium' || confRaw == 'low')
        ? confRaw
        : 'medium';

    return ParsedAiInvoiceItem(
      medicineName: rawName,
      batchNumber: rawBatch,
      expiryMonth: expMonth,
      expiryYear: expYear,
      expiryRaw: cleanStr(json['expiryRaw']),
      quantity: (qty != null && qty >= 0) ? qty : null,
      freeQuantity: (freeQty != null && freeQty > 0) ? freeQty : null,
      quantityType: qType,
      purchaseRate: (rate != null && rate >= 0) ? rate : null,
      mrp: (mrpRaw != null && mrpRaw > 0) ? mrpRaw : 0.0,
      rateType: rType,
      unitsPerSheet: ups,
      packRaw: packRaw,
      hsnCode: hsn,
      gstPercent: gst,
      rawLine: cleanStr(json['rawLine']),
      confidence: conf,
    );
  }
}

class AiInvoiceAnalysisResponse {
  final String? supplierName;
  final String? invoiceNumber;
  final String? invoiceDate;
  final DateTime? invoiceDateTime;
  final List<ReceiptExtractedItem> items;
  final AiInvoiceQuota quota;

  const AiInvoiceAnalysisResponse({
    this.supplierName,
    this.invoiceNumber,
    this.invoiceDate,
    this.invoiceDateTime,
    required this.items,
    required this.quota,
  });
}

class AiSignatureProcessResponse {
  final Uint8List pngBytes;
  final AiInvoiceQuota quota;

  const AiSignatureProcessResponse({
    required this.pngBytes,
    required this.quota,
  });
}

class ValidatedInvoiceFile {
  final Uint8List bytes;
  final String mimeType;
  final String fileSha256;
  final String fileName;

  const ValidatedInvoiceFile({
    required this.bytes,
    required this.mimeType,
    required this.fileSha256,
    required this.fileName,
  });
}

class AiInvoiceService {
  static const int monthlyLimit = 4;
  static const int defaultUnlimitedMonthlyLimit = 20;
  static const int maxFileSizeBytes = 15 * 1024 * 1024; // 15 MB
  static const int minFileSizeBytes = 16;
  /// Files above 4 MB use Gemini Files API (raw binary upload, avoiding +33%
  /// base64 bloat and the 20 MB inlineData payload ceiling).
  static const int inlineUploadThresholdBytes = 4 * 1024 * 1024; // 4 MB
  static const int geminiMaxOutputTokens = 65536;
  static const Duration duplicateCooldown = Duration(seconds: 45);
  static const Duration throttleWindow = Duration(minutes: 1);
  static const int maxRequestsPerWindow = 5;
  static const MethodChannel _nativeChannel = MethodChannel('com.pharmacy.pro/storage');

  /// Test & DI hooks
  static Future<bool> Function()? connectivityChecker;
  static http.Client Function()? httpClientFactory;
  static DateTime Function() nowProvider = () => DateTime.now();
  static String? geminiEndpointOverride;
  static Duration geminiRequestTimeout = const Duration(seconds: 240);
  static Duration geminiUploadTimeout = const Duration(seconds: 120);

  /// Runtime guards against concurrent / duplicate / burst requests
  static bool _isAnalyzing = false;
  static final Set<String> _inFlightHashes = <String>{};
  static final Map<String, DateTime> _recentSuccessHashes = <String, DateTime>{};
  static final List<DateTime> _recentAttemptTimestamps = <DateTime>[];

  static void resetGuardsForTesting() {
    _isAnalyzing = false;
    _inFlightHashes.clear();
    _recentSuccessHashes.clear();
    _recentAttemptTimestamps.clear();
  }

  /// Checks active network + DNS internet reachability before AI invoice actions.
  static Future<bool> checkInternetConnectivity() async {
    if (connectivityChecker != null) {
      try {
        return await connectivityChecker!();
      } catch (_) {
        return false;
      }
    }

    try {
      final results = await Connectivity()
          .checkConnectivity()
          .timeout(const Duration(seconds: 3));
      if (results.isEmpty || results.every((r) => r == ConnectivityResult.none)) {
        return false;
      }
    } catch (_) {
      // Fall through to socket/DNS check
    }

    for (final host in const ['generativelanguage.googleapis.com', 'dns.google']) {
      try {
        final lookup = await InternetAddress.lookup(host)
            .timeout(const Duration(seconds: 3));
        if (lookup.isNotEmpty && lookup.first.rawAddress.isNotEmpty) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  /// Opens Android Internet / Wi-Fi settings panel when offline.
  static Future<bool> openInternetSettings() async {
    try {
      final result =
          await _nativeChannel.invokeMethod<bool>('openInternetSettings');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Current IST month info for consistent monthly quota tracking.
  static ({String monthKey, String resetAtDisplay}) currentMonthWindow([
    DateTime? now,
  ]) {
    final istNow = IndianDateFormatter.toIst(now ?? nowProvider());
    final monthKey =
        '${istNow.year}-${istNow.month.toString().padLeft(2, '0')}';
    final nextMonthYear = istNow.month == 12 ? istNow.year + 1 : istNow.year;
    final nextMonth = istNow.month == 12 ? 1 : istNow.month + 1;
    const months = <String>[
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final resetAtDisplay = '1 ${months[nextMonth - 1]} $nextMonthYear, 00:00 IST';
    return (monthKey: monthKey, resetAtDisplay: resetAtDisplay);
  }

  /// Verifies that the user has an active, authenticated Pharma Pro Plus entitlement.
  static Future<AiInvoiceCredentials> resolveCredentials(AppDatabase db) async {
    final isActivated = await ActivationService.isActivated(db);
    if (!isActivated) {
      throw const AiInvoiceException(
        code: 'AUTHENTICATION_REQUIRED',
        message:
            'Please activate your Pharma Pro Plus license before using AI invoice analysis.',
      );
    }

    final licenseState = await LicenseManager.checkLicense(db);
    if (!licenseState.isAccessPermitted) {
      final isExpired = licenseState == LicenseState.expiredTrial ||
          licenseState == LicenseState.expiredSubscription;
      throw AiInvoiceException(
        code: isExpired ? 'SUBSCRIPTION_EXPIRED' : 'AUTHENTICATION_REQUIRED',
        message: isExpired
            ? 'Your subscription or trial has expired. Please renew your Pharma Pro Plus plan to use AI invoice analysis.'
            : 'Valid customer activation credentials are required to access AI invoice analysis.',
      );
    }

    final entitlement = await EntitlementStorage.getEntitlement();
    final token = (await EntitlementStorage.getEntitlementToken())?.trim() ?? '';
    final installationId =
        (await EntitlementStorage.getInstallationId()).trim();
    final customerId = (entitlement?.customerId ?? '').trim().toUpperCase();

    if (entitlement == null ||
        token.isEmpty ||
        installationId.isEmpty ||
        customerId.isEmpty ||
        entitlement.status.toUpperCase() == 'EXPIRED') {
      throw const AiInvoiceException(
        code: 'AUTHENTICATION_REQUIRED',
        message:
            'Valid customer activation credentials are required to access AI invoice analysis.',
      );
    }

    return AiInvoiceCredentials(
      customerId: customerId,
      installationId: installationId,
      entitlementToken: token,
      appId: ActivationConfig.currentAppId,
    );
  }

  /// Validates extension, size, and binary file magic signature.
  static ValidatedInvoiceFile validateInvoiceBytes({
    required Uint8List bytes,
    required String fileName,
  }) {
    if (bytes.length < minFileSizeBytes) {
      throw const AiInvoiceException(
        code: 'INVALID_FILE_EMPTY',
        message: 'Selected file is empty or too small to be a valid invoice.',
      );
    }
    if (bytes.length > maxFileSizeBytes) {
      throw const AiInvoiceException(
        code: 'FILE_TOO_LARGE',
        message: 'Invoice file exceeds the maximum allowed size of 15 MB.',
      );
    }

    final trimmedName = fileName.trim();
    final extMatch = RegExp(r'\.([a-z0-9]+)$', caseSensitive: false)
        .firstMatch(trimmedName);
    final ext = extMatch?.group(1)?.toLowerCase() ?? '';
    if (ext.isNotEmpty &&
        !const {'pdf', 'jpg', 'jpeg', 'png'}.contains(ext)) {
      throw const AiInvoiceException(
        code: 'UNSUPPORTED_FILE_FORMAT',
        message:
            'Only PDF, JPG, JPEG, and PNG supplier invoices are supported.',
      );
    }

    String? detectedMime;
    final headerLen = min(bytes.length, 1024);
    final headerStr = latin1.decode(bytes.sublist(0, headerLen), allowInvalid: true);
    if (headerStr.contains('%PDF-')) {
      detectedMime = 'application/pdf';
    } else if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      detectedMime = 'image/jpeg';
    } else if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      detectedMime = 'image/png';
    }

    if (detectedMime == null) {
      throw const AiInvoiceException(
        code: 'UNSUPPORTED_FILE_CONTENT',
        message:
            'Selected file is not a valid PDF, JPG, JPEG, or PNG invoice.',
      );
    }

    if ((ext == 'pdf' && detectedMime != 'application/pdf') ||
        ((ext == 'jpg' || ext == 'jpeg') && detectedMime != 'image/jpeg') ||
        (ext == 'png' && detectedMime != 'image/png')) {
      throw const AiInvoiceException(
        code: 'FILE_SIGNATURE_MISMATCH',
        message: 'File extension does not match actual invoice file content.',
      );
    }

    final fileSha256 = sha256.convert(bytes).toString();
    return ValidatedInvoiceFile(
      bytes: bytes,
      mimeType: detectedMime,
      fileSha256: fileSha256,
      fileName: trimmedName.isEmpty ? 'invoice.$ext' : trimmedName,
    );
  }

  /// Validates that [bytes] is a supported signature image (JPG, JPEG, PNG, or WEBP).
  static ValidatedInvoiceFile validateSignatureImageBytes({
    required Uint8List bytes,
    required String fileName,
  }) {
    if (bytes.length < minFileSizeBytes) {
      throw const AiInvoiceException(
        code: 'INVALID_FILE_EMPTY',
        message: 'Selected signature photo is empty or too small.',
      );
    }
    if (bytes.length > maxFileSizeBytes) {
      throw const AiInvoiceException(
        code: 'FILE_TOO_LARGE',
        message: 'Signature photo exceeds the maximum allowed size of 15 MB.',
      );
    }

    final trimmedName = fileName.trim();
    final extMatch = RegExp(
      r'\.([a-z0-9]+)$',
      caseSensitive: false,
    ).firstMatch(trimmedName);
    final ext = extMatch?.group(1)?.toLowerCase() ?? '';
    if (ext.isNotEmpty &&
        !const {'jpg', 'jpeg', 'png', 'webp'}.contains(ext)) {
      throw const AiInvoiceException(
        code: 'UNSUPPORTED_FILE_FORMAT',
        message:
            'Please upload a signature image in JPG, JPEG, PNG, or WEBP format.',
      );
    }

    String? detectedMime;
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      detectedMime = 'image/jpeg';
    } else if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      detectedMime = 'image/png';
    } else if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      detectedMime = 'image/webp';
    }

    if (detectedMime == null) {
      throw const AiInvoiceException(
        code: 'UNSUPPORTED_FILE_CONTENT',
        message:
            'Selected file is not a valid JPG, JPEG, PNG, or WEBP signature photo.',
      );
    }

    final fileSha256 = sha256.convert(bytes).toString();
    return ValidatedInvoiceFile(
      bytes: bytes,
      mimeType: detectedMime,
      fileSha256: fileSha256,
      fileName: trimmedName.isEmpty
          ? (ext.isEmpty ? 'signature.jpg' : 'signature.$ext')
          : trimmedName,
    );
  }

  /// Fetches the current customer's monthly quota (syncing across devices if backend route is available).
  static Future<AiInvoiceQuota> fetchMonthlyQuota(AppDatabase db) async {
    final creds = await resolveCredentials(db);
    final isOnline = await checkInternetConnectivity();
    if (!isOnline) {
      throw const AiInvoiceException(
        code: 'OFFLINE',
        isOffline: true,
        message:
            'No internet connection. Please turn on Wi-Fi or mobile data to use AI invoice analysis.',
      );
    }

    final window = currentMonthWindow();
    final policy = await _resolveLocalApiAccessPolicy();
    final localUsed = await EntitlementStorage.getLocalAiMonthlyUsage(
      creds.customerId,
      window.monthKey,
    );

    final client = httpClientFactory != null ? httpClientFactory!() : http.Client();
    try {
      final resp = await client
          .post(
            Uri.parse(ActivationConfig.aiInvoiceQuotaUrl),
            headers: _backendAuthHeaders(creds),
            body: jsonEncode({
              'action': 'check',
              'customerId': creds.customerId,
              'installationId': creds.installationId,
              'entitlementToken': creds.entitlementToken,
              'appId': creds.appId,
            }),
          )
          .timeout(const Duration(seconds: 10));

      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
        final quotaJson = decoded['quota'] as Map<String, dynamic>? ?? decoded;
        final remoteQuota = AiInvoiceQuota.fromJson(
          quotaJson,
          fallbackCustomerId: creds.customerId,
          fallbackMonthKey: window.monthKey,
          fallbackResetDisplay: window.resetAtDisplay,
          isRemoteAuthoritative: true,
        );
        final activeLimit = max(1, remoteQuota.limit);
        await EntitlementStorage.saveAiApiAccessConfig(
          accessType: remoteQuota.accessType,
          monthlyLimit: activeLimit,
          isUnlimitedApiAccess: remoteQuota.isUnlimited,
        );
        final mergedUsed = max(remoteQuota.used, localUsed).clamp(0, activeLimit);
        await EntitlementStorage.syncLocalAiMonthlyUsage(
          creds.customerId,
          remoteQuota.monthKey,
          mergedUsed,
        );
        final remaining =
            max(0, activeLimit - mergedUsed - remoteQuota.activeInFlight);
        return AiInvoiceQuota(
          customerId: remoteQuota.customerId,
          monthKey: remoteQuota.monthKey,
          accessType: remoteQuota.accessType,
          isUnlimited: remoteQuota.isUnlimited,
          limit: activeLimit,
          used: mergedUsed,
          activeInFlight: remoteQuota.activeInFlight,
          remaining: remaining,
          resetAtDisplay: remoteQuota.resetAtDisplay,
          isRemoteAuthoritative: true,
        );
      }

      if (resp.statusCode == 401 || resp.statusCode == 403) {
        throw AiInvoiceException(
          code: 'AUTHENTICATION_REQUIRED',
          message: _extractErrorMessage(
            resp.body,
            'Access denied. Please verify your Pharma Pro Plus activation.',
          ),
        );
      }

      if (resp.statusCode == 429) {
        return await _handle429QuotaResponse(
          resp.body,
          customerId: creds.customerId,
          window: window,
          policy: policy,
        );
      }

      // If quota endpoint is not yet deployed on backend (404), enforce strictly via encrypted per-customer storage.
      if (resp.statusCode == 404) {
        return _buildLocalQuota(creds.customerId, localUsed, window, policy: policy);
      }

      return _buildLocalQuota(creds.customerId, localUsed, window, policy: policy);
    } on AiInvoiceException {
      rethrow;
    } catch (_) {
      return _buildLocalQuota(creds.customerId, localUsed, window, policy: policy);
    } finally {
      client.close();
    }
  }

  static Future<AiInvoiceQuota> _handle429QuotaResponse(
    String responseBody, {
    required String customerId,
    required ({String monthKey, String resetAtDisplay}) window,
    required ({String accessType, int limit, bool isUnlimited}) policy,
  }) async {
    int resolvedLimit = policy.limit;
    String resolvedType = policy.accessType;
    bool resolvedUnlim = policy.isUnlimited;
    String resetDisplay = window.resetAtDisplay;
    try {
      final decoded = jsonDecode(responseBody);
      if (decoded is Map<String, dynamic>) {
        final qMap = decoded['quota'] as Map<String, dynamic>? ?? decoded;
        final remote = AiInvoiceQuota.fromJson(
          qMap,
          fallbackCustomerId: customerId,
          fallbackMonthKey: window.monthKey,
          fallbackResetDisplay: window.resetAtDisplay,
          isRemoteAuthoritative: true,
        );
        resolvedLimit = max(1, remote.limit);
        resolvedType = remote.accessType;
        resolvedUnlim = remote.isUnlimited;
        resetDisplay = remote.resetAtDisplay;
        await EntitlementStorage.saveAiApiAccessConfig(
          accessType: resolvedType,
          monthlyLimit: resolvedLimit,
          isUnlimitedApiAccess: resolvedUnlim,
        );
      }
    } catch (_) {}
    await EntitlementStorage.syncLocalAiMonthlyUsage(
      customerId,
      window.monthKey,
      resolvedLimit,
    );
    return AiInvoiceQuota(
      customerId: customerId,
      monthKey: window.monthKey,
      accessType: resolvedType,
      isUnlimited: resolvedUnlim,
      limit: resolvedLimit,
      used: resolvedLimit,
      remaining: 0,
      resetAtDisplay: resetDisplay,
      isRemoteAuthoritative: true,
    );
  }

  static Future<({String accessType, int limit, bool isUnlimited})>
      _resolveLocalApiAccessPolicy() async {
    final ent = await EntitlementStorage.getEntitlement();
    final accessType = await EntitlementStorage.getAiApiAccessType(
      entitlement: ent,
    );
    final limit = await EntitlementStorage.getAiMonthlyLimit(
      entitlement: ent,
    );
    return (
      accessType: accessType,
      limit: max(1, limit),
      isUnlimited: accessType == 'UNLIMITED',
    );
  }

  static AiInvoiceQuota _buildLocalQuota(
    String customerId,
    int localUsed,
    ({String monthKey, String resetAtDisplay}) window, {
    ({String accessType, int limit, bool isUnlimited})? policy,
  }) {
    final activeLimit = policy?.limit ?? monthlyLimit;
    final accessType = policy?.accessType ?? 'LIMITED';
    final isUnlimited = policy?.isUnlimited ?? false;
    final clamped = localUsed.clamp(0, activeLimit);
    return AiInvoiceQuota(
      customerId: customerId,
      monthKey: window.monthKey,
      accessType: accessType,
      isUnlimited: isUnlimited,
      limit: activeLimit,
      used: clamped,
      remaining: max(0, activeLimit - clamped),
      resetAtDisplay: window.resetAtDisplay,
      isRemoteAuthoritative: false,
    );
  }

  /// Analyzes a validated invoice file using Gemini 3.8 and matches extracted items
  /// against operational medicine profiles in the local database.
  static Future<AiInvoiceAnalysisResponse> analyzeInvoice({
    required AppDatabase db,
    required File file,
    String? supplierNameHint,
    bool allowDuplicateResubmit = false,
  }) async {
    if (!await file.exists()) {
      throw const AiInvoiceException(
        code: 'FILE_NOT_FOUND',
        message: 'Selected invoice file could not be found.',
      );
    }
    final bytes = await file.readAsBytes();
    final fileName = file.uri.pathSegments.isNotEmpty
        ? file.uri.pathSegments.last
        : 'invoice';

    return analyzeInvoiceBytes(
      db: db,
      bytes: bytes,
      fileName: fileName,
      supplierNameHint: supplierNameHint,
      allowDuplicateResubmit: allowDuplicateResubmit,
    );
  }

  static String? _cleanHeaderField(dynamic raw) {
    if (raw == null) return null;
    final s = raw.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.isEmpty) return null;
    final lower = s.toLowerCase();
    if (const {'null', 'n/a', 'na', 'none', 'nil', '-', '--', 'unknown'}
        .contains(lower)) {
      return null;
    }
    return s;
  }

  /// Smartly parses an extracted supplier bill date string across ISO-8601
  /// and common Indian invoice formats, normalizing to date-only midnight
  /// (`DateTime(y, m, d)`). Clock time is intentionally not extracted.
  static DateTime? parseInvoiceTimestamp(
    String? rawDate, {
    String? rawTime, // Retained for call-site compatibility; clock time ignored.
  }) {
    final cleanedDate = _cleanHeaderField(rawDate);
    if (cleanedDate == null) return null;

    bool validYmd(int y, int m, int d) {
      if (y < 2000 || y > 2099 || m < 1 || m > 12 || d < 1 || d > 31) {
        return false;
      }
      final probe = DateTime(y, m, d);
      return probe.year == y && probe.month == m && probe.day == d;
    }

    int resolveYear(int rawYear) => rawYear < 100 ? (2000 + rawYear) : rawYear;

    // Preserve explicit UTC/offset calendar day if ISO timestamp ends with Z or ±HH:MM
    final hasExplicitZone = RegExp(
      r'(?:Z|[+-]\d{2}:?\d{2})$',
      caseSensitive: false,
    ).hasMatch(cleanedDate);
    if (hasExplicitZone) {
      final parsedIso = DateTime.tryParse(cleanedDate);
      if (parsedIso != null) {
        final local = parsedIso.toLocal();
        return DateTime(local.year, local.month, local.day);
      }
    }

    // 1. ISO YYYY-MM-DD / YYYY/MM/DD (strip any trailing time)
    final isoMatch = RegExp(
      r'\b(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:[T\s]+(.+))?$',
    ).firstMatch(cleanedDate);
    if (isoMatch != null) {
      final y = int.parse(isoMatch.group(1)!);
      final m = int.parse(isoMatch.group(2)!);
      final d = int.parse(isoMatch.group(3)!);
      if (validYmd(y, m, d)) {
        return DateTime(y, m, d);
      }
    }

    // 2. Indian DD/MM/YYYY, DD-MM-YYYY, DD.MM.YYYY, DD/MM/YY
    final dmyMatch = RegExp(
      r'\b(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{2,4})(?:[,\sT]+(.+))?$',
    ).firstMatch(cleanedDate);
    if (dmyMatch != null) {
      final d = int.parse(dmyMatch.group(1)!);
      final m = int.parse(dmyMatch.group(2)!);
      final y = resolveYear(int.parse(dmyMatch.group(3)!));
      if (validYmd(y, m, d)) {
        return DateTime(y, m, d);
      }
    }

    // 3. Named months: "24 Nov 2026", "24-Nov-2026, 02:35 PM", "Nov 24, 2026"
    const months = <String, int>{
      'jan': 1, 'january': 1,
      'feb': 2, 'february': 2,
      'mar': 3, 'march': 3,
      'apr': 4, 'april': 4,
      'may': 5,
      'jun': 6, 'june': 6,
      'jul': 7, 'july': 7,
      'aug': 8, 'august': 8,
      'sep': 9, 'sept': 9, 'september': 9,
      'oct': 10, 'october': 10,
      'nov': 11, 'november': 11,
      'dec': 12, 'december': 12,
    };

    final namedDmyMatch = RegExp(
      r'\b(\d{1,2})[\s\-]+([A-Za-z]+)[\s\-,]+(\d{2,4})(?:[,\s]+(.+))?$',
    ).firstMatch(cleanedDate);
    if (namedDmyMatch != null) {
      final d = int.parse(namedDmyMatch.group(1)!);
      final m = months[namedDmyMatch.group(2)!.toLowerCase()];
      final y = resolveYear(int.parse(namedDmyMatch.group(3)!));
      if (m != null && validYmd(y, m, d)) {
        return DateTime(y, m, d);
      }
    }

    final namedMdyMatch = RegExp(
      r'\b([A-Za-z]+)\s+(\d{1,2})[,\s]+(\d{2,4})(?:[,\s]+(.+))?$',
    ).firstMatch(cleanedDate);
    if (namedMdyMatch != null) {
      final m = months[namedMdyMatch.group(1)!.toLowerCase()];
      final d = int.parse(namedMdyMatch.group(2)!);
      final y = resolveYear(int.parse(namedMdyMatch.group(3)!));
      if (m != null && validYmd(y, m, d)) {
        return DateTime(y, m, d);
      }
    }

    final fallback = DateTime.tryParse(cleanedDate);
    if (fallback != null && fallback.year >= 2000 && fallback.year <= 2099) {
      return DateTime(fallback.year, fallback.month, fallback.day);
    }
    return null;
  }

  /// Byte-level entrypoint (also used by tests).
  static Future<AiInvoiceAnalysisResponse> analyzeInvoiceBytes({
    required AppDatabase db,
    required Uint8List bytes,
    required String fileName,
    String? supplierNameHint,
    bool allowDuplicateResubmit = false,
  }) async {
    if (_isAnalyzing) {
      throw const AiInvoiceException(
        code: 'REQUEST_IN_PROGRESS',
        message:
            'An invoice analysis is already in progress. Please wait for it to complete.',
      );
    }

    // 1. Validate authentication & activation BEFORE anything else
    final creds = await resolveCredentials(db);

    // 2. Check active internet connectivity BEFORE any request
    final isOnline = await checkInternetConnectivity();
    if (!isOnline) {
      throw const AiInvoiceException(
        code: 'OFFLINE',
        isOffline: true,
        message:
            'No internet connection. Please turn on Wi-Fi or mobile data to analyze this invoice.',
      );
    }

    // 3. Validate file format, size, and magic-byte signature
    final validated = validateInvoiceBytes(bytes: bytes, fileName: fileName);

    // 4. Request throttling & duplicate-request protection
    final now = nowProvider();
    _recentAttemptTimestamps.removeWhere(
      (t) => now.difference(t) > throttleWindow,
    );
    if (_recentAttemptTimestamps.length >= maxRequestsPerWindow) {
      throw const AiInvoiceException(
        code: 'RATE_LIMITED',
        message:
            'Too many AI analysis attempts. Please wait a moment before trying again.',
      );
    }

    if (_inFlightHashes.contains(validated.fileSha256)) {
      throw const AiInvoiceException(
        code: 'DUPLICATE_IN_PROGRESS',
        message: 'This invoice is already being analyzed.',
      );
    }

    if (!allowDuplicateResubmit) {
      final lastSuccessAt = _recentSuccessHashes[validated.fileSha256];
      if (lastSuccessAt != null &&
          now.difference(lastSuccessAt) < duplicateCooldown) {
        throw const AiInvoiceException(
          code: 'DUPLICATE_REQUEST',
          message:
              'This invoice was just analyzed. Please review the extracted items or wait a moment before re-analyzing.',
        );
      }
    }

    // 5. Ensure Gemini 3.8 key is configured at build time
    final apiKey = AiSecrets.resolveApiKey().trim();
    final modelId = AiSecrets.resolveModelId().trim();
    if (apiKey.isEmpty) {
      throw const AiInvoiceException(
        code: 'AI_NOT_CONFIGURED',
        message:
            'AI invoice extraction is not configured in this build. Please contact support.',
      );
    }

    _isAnalyzing = true;
    _inFlightHashes.add(validated.fileSha256);
    _recentAttemptTimestamps.add(now);

    String? remoteReservationId;
    final client = httpClientFactory != null ? httpClientFactory!() : http.Client();

    try {
      final window = currentMonthWindow(now);
      final policy = await _resolveLocalApiAccessPolicy();
      final localUsed = await EntitlementStorage.getLocalAiMonthlyUsage(
        creds.customerId,
        window.monthKey,
      );

      // 6. Check / reserve monthly quota (4 or 20/month per customer license policy)
      final requestId =
          'aireq-${now.millisecondsSinceEpoch}-${Random.secure().nextInt(999999)}';
      final reserveResult = await _reserveRemoteQuotaIfSupported(
        client: client,
        creds: creds,
        requestId: requestId,
        fileSha256: validated.fileSha256,
        localUsed: localUsed,
        window: window,
        policy: policy,
      );
      remoteReservationId = reserveResult.reservationId;

      if (reserveResult.quota.isExhausted) {
        throw AiInvoiceException(
          code: 'AI_MONTHLY_LIMIT_REACHED',
          message:
              'Monthly AI limit reached (${reserveResult.quota.limit}/${reserveResult.quota.limit}). Your ${reserveResult.quota.limit} monthly AI invoice analyses will reset on ${reserveResult.quota.resetAtDisplay}. Manual purchase entry remains unlimited.',
        );
      }

      // 7. Call Gemini 3.8 directly with obfuscated embedded key
      final extracted = await _callGeminiExtract(
        client: client,
        apiKey: apiKey,
        modelId: modelId,
        fileBytes: validated.bytes,
        mimeType: validated.mimeType,
        supplierNameHint: supplierNameHint,
      );

      // 8. Match against actual operational medicine profiles (Medicine Name Only)
      final matcher = SmartMedicineMatcher(db);
      final matchedItems = await matcher.matchExtractedItems(extracted.items);

      // 9. Commit quota ONLY after valid non-empty extraction + matching succeeds
      final updatedQuota = await _commitQuotaAfterSuccess(
        client: client,
        creds: creds,
        reservationId: remoteReservationId,
        localUsed: localUsed,
        window: window,
        activePolicy: (
          accessType: reserveResult.quota.accessType,
          limit: max(1, reserveResult.quota.limit),
          isUnlimited: reserveResult.quota.isUnlimited,
        ),
      );
      remoteReservationId = null; // committed

      _recentSuccessHashes[validated.fileSha256] = nowProvider();

      return AiInvoiceAnalysisResponse(
        supplierName: extracted.supplierName,
        invoiceNumber: extracted.invoiceNumber,
        invoiceDate: extracted.invoiceDate,
        invoiceDateTime: extracted.invoiceDateTime,
        items: matchedItems,
        quota: updatedQuota,
      );
    } on AiInvoiceException catch (e) {
      await _releaseRemoteQuotaIfNeeded(
        client: client,
        creds: creds,
        reservationId: remoteReservationId,
        errorMessage: e.message,
      );
      rethrow;
    } catch (e) {
      await _releaseRemoteQuotaIfNeeded(
        client: client,
        creds: creds,
        reservationId: remoteReservationId,
        errorMessage: 'Analysis failed',
      );
      throw const AiInvoiceException(
        code: 'AI_ANALYSIS_FAILED',
        message:
            'Unable to analyze this invoice right now. Your monthly AI limit was not charged.',
      );
    } finally {
      client.close();
      _inFlightHashes.remove(validated.fileSha256);
      _isAnalyzing = false;
    }
  }

  /// Uses the existing Gemini API key and shared monthly AI quota to verify
  /// a pharmacy owner signature photo, locate the signature strokes, and
  /// produce a tiny transparent-background pure-black PNG ready for receipts.
  static Future<AiSignatureProcessResponse> processOwnerSignatureBytes({
    required AppDatabase db,
    required Uint8List bytes,
    required String fileName,
  }) async {
    if (_isAnalyzing) {
      throw const AiInvoiceException(
        code: 'ANALYSIS_IN_PROGRESS',
        message: 'Another AI request is already running. Please wait a moment.',
      );
    }

    // 1. Validate customer license & active entitlement (shared with AI invoices)
    final creds = await resolveCredentials(db);

    // 2. Enforce active internet connection before consuming or calling AI
    final isOnline = await checkInternetConnectivity();
    if (!isOnline) {
      throw const AiInvoiceException(
        code: 'OFFLINE',
        isOffline: true,
        message:
            'No internet connection. Please turn on Wi-Fi or mobile data to remove the signature background with AI.',
      );
    }

    // 3. Validate image format & decode pixel dimensions
    final validated = validateSignatureImageBytes(
      bytes: bytes,
      fileName: fileName,
    );
    final geminiMedia = _prepareSignatureImageForGemini(validated.bytes);

    // 4. Request throttling
    final now = nowProvider();
    _recentAttemptTimestamps.removeWhere(
      (t) => now.difference(t) > throttleWindow,
    );
    if (_recentAttemptTimestamps.length >= maxRequestsPerWindow) {
      throw const AiInvoiceException(
        code: 'RATE_LIMITED',
        message:
            'Too many AI requests. Please wait a moment before trying again.',
      );
    }
    if (_inFlightHashes.contains(validated.fileSha256)) {
      throw const AiInvoiceException(
        code: 'DUPLICATE_IN_PROGRESS',
        message: 'This signature photo is already being processed.',
      );
    }

    final apiKey = AiSecrets.resolveApiKey().trim();
    final modelId = AiSecrets.resolveModelId().trim();
    if (apiKey.isEmpty) {
      throw const AiInvoiceException(
        code: 'AI_NOT_CONFIGURED',
        message:
            'AI service is not configured in this build. Please contact support.',
      );
    }

    _isAnalyzing = true;
    _inFlightHashes.add(validated.fileSha256);
    _recentAttemptTimestamps.add(now);

    String? remoteReservationId;
    final client = httpClientFactory != null ? httpClientFactory!() : http.Client();

    try {
      final window = currentMonthWindow(now);
      final policy = await _resolveLocalApiAccessPolicy();
      final localUsed = await EntitlementStorage.getLocalAiMonthlyUsage(
        creds.customerId,
        window.monthKey,
      );

      // Reserve 1 credit from the exact shared monthly AI quota
      final requestId =
          'aisig-${now.millisecondsSinceEpoch}-${Random.secure().nextInt(999999)}';
      final reserveResult = await _reserveRemoteQuotaIfSupported(
        client: client,
        creds: creds,
        requestId: requestId,
        fileSha256: validated.fileSha256,
        localUsed: localUsed,
        window: window,
        policy: policy,
      );
      remoteReservationId = reserveResult.reservationId;

      if (reserveResult.quota.isExhausted) {
        throw AiInvoiceException(
          code: 'AI_MONTHLY_LIMIT_REACHED',
          message:
              'Monthly AI limit reached (${reserveResult.quota.limit}/${reserveResult.quota.limit}). Shared across supplier AI invoice analysis and owner signature background removal. Resets on ${reserveResult.quota.resetAtDisplay}.',
        );
      }

      // 5. Ask Gemini to verify signature presence and return tight bounds
      final guidance = await _callGeminiAnalyzeSignature(
        client: client,
        apiKey: apiKey,
        modelId: modelId,
        imageBytes: geminiMedia.bytes,
        mimeType: geminiMedia.mimeType,
      );

      // 6. Cleanly strip background -> transparent pure-black compact PNG
      final pngBytes = removeSignatureBackgroundToPng(
        validated.bytes,
        ymin: guidance.ymin,
        xmin: guidance.xmin,
        ymax: guidance.ymax,
        xmax: guidance.xmax,
        inkPolarity: guidance.inkPolarity,
        suggestedContrastOffset: guidance.suggestedContrastOffset,
      );

      // 7. Commit 1 shared monthly AI quota credit ONLY after PNG generation succeeds
      final updatedQuota = await _commitQuotaAfterSuccess(
        client: client,
        creds: creds,
        reservationId: remoteReservationId,
        localUsed: localUsed,
        window: window,
        activePolicy: (
          accessType: reserveResult.quota.accessType,
          limit: max(1, reserveResult.quota.limit),
          isUnlimited: reserveResult.quota.isUnlimited,
        ),
      );
      remoteReservationId = null;

      return AiSignatureProcessResponse(
        pngBytes: pngBytes,
        quota: updatedQuota,
      );
    } on AiInvoiceException catch (e) {
      await _releaseRemoteQuotaIfNeeded(
        client: client,
        creds: creds,
        reservationId: remoteReservationId,
        errorMessage: e.message,
      );
      rethrow;
    } catch (_) {
      await _releaseRemoteQuotaIfNeeded(
        client: client,
        creds: creds,
        reservationId: remoteReservationId,
        errorMessage: 'Signature background removal failed',
      );
      throw const AiInvoiceException(
        code: 'AI_SIGNATURE_FAILED',
        message:
            'Unable to process this signature photo right now. Your monthly AI limit was not charged.',
      );
    } finally {
      client.close();
      _inFlightHashes.remove(validated.fileSha256);
      _isAnalyzing = false;
    }
  }

  static Future<({AiInvoiceQuota quota, String? reservationId})>
      _reserveRemoteQuotaIfSupported({
    required http.Client client,
    required AiInvoiceCredentials creds,
    required String requestId,
    required String fileSha256,
    required int localUsed,
    required ({String monthKey, String resetAtDisplay}) window,
    required ({String accessType, int limit, bool isUnlimited}) policy,
  }) async {
    try {
      final resp = await client
          .post(
            Uri.parse(ActivationConfig.aiInvoiceQuotaUrl),
            headers: _backendAuthHeaders(creds),
            body: jsonEncode({
              'action': 'reserve',
              'customerId': creds.customerId,
              'installationId': creds.installationId,
              'entitlementToken': creds.entitlementToken,
              'appId': creds.appId,
              'requestId': requestId,
              'fileSha256': fileSha256,
            }),
          )
          .timeout(const Duration(seconds: 10));

      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
        final quotaJson = decoded['quota'] as Map<String, dynamic>? ?? decoded;
        final remoteQuota = AiInvoiceQuota.fromJson(
          quotaJson,
          fallbackCustomerId: creds.customerId,
          fallbackMonthKey: window.monthKey,
          fallbackResetDisplay: window.resetAtDisplay,
          isRemoteAuthoritative: true,
        );
        final activeLimit = max(1, remoteQuota.limit);
        await EntitlementStorage.saveAiApiAccessConfig(
          accessType: remoteQuota.accessType,
          monthlyLimit: activeLimit,
          isUnlimitedApiAccess: remoteQuota.isUnlimited,
        );
        final mergedUsed = max(remoteQuota.used, localUsed).clamp(0, activeLimit);
        await EntitlementStorage.syncLocalAiMonthlyUsage(
          creds.customerId,
          remoteQuota.monthKey,
          mergedUsed,
        );
        final reservationId = decoded['reservationId']?.toString();
        final adjustedQuota = AiInvoiceQuota(
          customerId: remoteQuota.customerId,
          monthKey: remoteQuota.monthKey,
          accessType: remoteQuota.accessType,
          isUnlimited: remoteQuota.isUnlimited,
          limit: activeLimit,
          used: mergedUsed,
          activeInFlight: remoteQuota.activeInFlight,
          remaining: max(0, activeLimit - mergedUsed),
          resetAtDisplay: remoteQuota.resetAtDisplay,
          isRemoteAuthoritative: true,
        );
        return (quota: adjustedQuota, reservationId: reservationId);
      }

      if (resp.statusCode == 401 || resp.statusCode == 403) {
        throw AiInvoiceException(
          code: 'AUTHENTICATION_REQUIRED',
          message: _extractErrorMessage(
            resp.body,
            'Access restricted. Please contact ZERONNN TECHNOLOGIES support.',
          ),
        );
      }

      if (resp.statusCode == 429) {
        return (
          quota: await _handle429QuotaResponse(
            resp.body,
            customerId: creds.customerId,
            window: window,
            policy: policy,
          ),
          reservationId: null,
        );
      }

      if (resp.statusCode == 409) {
        throw AiInvoiceException(
          code: 'DUPLICATE_REQUEST',
          message: _extractErrorMessage(
            resp.body,
            'This invoice upload request is already in progress or processed.',
          ),
        );
      }

      // 404 (backend endpoint not yet deployed) or transient server issue -> enforce local per-customer limit
      return (
        quota: _buildLocalQuota(creds.customerId, localUsed, window, policy: policy),
        reservationId: null,
      );
    } on AiInvoiceException {
      rethrow;
    } catch (_) {
      return (
        quota: _buildLocalQuota(creds.customerId, localUsed, window, policy: policy),
        reservationId: null,
      );
    }
  }

  static Future<AiInvoiceQuota> _commitQuotaAfterSuccess({
    required http.Client client,
    required AiInvoiceCredentials creds,
    required String? reservationId,
    required int localUsed,
    required ({String monthKey, String resetAtDisplay}) window,
    required ({String accessType, int limit, bool isUnlimited}) activePolicy,
  }) async {
    final newLocalUsed = await EntitlementStorage.incrementLocalAiMonthlyUsage(
      creds.customerId,
      window.monthKey,
      limit: activePolicy.limit,
    );

    if (reservationId != null && reservationId.isNotEmpty) {
      try {
        final resp = await client
            .post(
              Uri.parse(ActivationConfig.aiInvoiceQuotaUrl),
              headers: _backendAuthHeaders(creds),
              body: jsonEncode({
                'action': 'commit',
                'customerId': creds.customerId,
                'installationId': creds.installationId,
                'entitlementToken': creds.entitlementToken,
                'appId': creds.appId,
                'reservationId': reservationId,
              }),
            )
            .timeout(const Duration(seconds: 8));
        if (resp.statusCode == 200) {
          final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
          final quotaJson = decoded['quota'] as Map<String, dynamic>? ?? decoded;
          final remoteQuota = AiInvoiceQuota.fromJson(
            quotaJson,
            fallbackCustomerId: creds.customerId,
            fallbackMonthKey: window.monthKey,
            fallbackResetDisplay: window.resetAtDisplay,
            isRemoteAuthoritative: true,
          );
          final activeLimit = max(1, remoteQuota.limit);
          await EntitlementStorage.saveAiApiAccessConfig(
            accessType: remoteQuota.accessType,
            monthlyLimit: activeLimit,
            isUnlimitedApiAccess: remoteQuota.isUnlimited,
          );
          final syncedUsed =
              max(remoteQuota.used, newLocalUsed).clamp(0, activeLimit);
          await EntitlementStorage.syncLocalAiMonthlyUsage(
            creds.customerId,
            remoteQuota.monthKey,
            syncedUsed,
          );
          return AiInvoiceQuota(
            customerId: remoteQuota.customerId,
            monthKey: remoteQuota.monthKey,
            accessType: remoteQuota.accessType,
            isUnlimited: remoteQuota.isUnlimited,
            limit: activeLimit,
            used: syncedUsed,
            remaining: max(0, activeLimit - syncedUsed),
            resetAtDisplay: remoteQuota.resetAtDisplay,
            isRemoteAuthoritative: true,
          );
        }
      } catch (_) {}
    }

    return _buildLocalQuota(
      creds.customerId,
      newLocalUsed,
      window,
      policy: activePolicy,
    );
  }

  static Future<void> _releaseRemoteQuotaIfNeeded({
    required http.Client client,
    required AiInvoiceCredentials creds,
    required String? reservationId,
    required String errorMessage,
  }) async {
    if (reservationId == null || reservationId.isEmpty) return;
    try {
      await client
          .post(
            Uri.parse(ActivationConfig.aiInvoiceQuotaUrl),
            headers: _backendAuthHeaders(creds),
            body: jsonEncode({
              'action': 'release',
              'customerId': creds.customerId,
              'installationId': creds.installationId,
              'entitlementToken': creds.entitlementToken,
              'appId': creds.appId,
              'reservationId': reservationId,
              'errorMessage': errorMessage.substring(0, min(errorMessage.length, 300)),
            }),
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  static Future<({String name, String uri})?> _uploadFileToGemini({
    required http.Client client,
    required String apiKey,
    required Uint8List fileBytes,
    required String mimeType,
  }) async {
    try {
      final uploadResp = await client
          .post(
            Uri.parse(
              'https://generativelanguage.googleapis.com/upload/v1beta/files?uploadType=media',
            ),
            headers: {
              'x-goog-api-key': apiKey,
              'Content-Type': mimeType,
              'X-Goog-Upload-Protocol': 'raw',
            },
            body: fileBytes,
          )
          .timeout(geminiUploadTimeout);

      if (uploadResp.statusCode < 200 || uploadResp.statusCode >= 300) {
        return null;
      }

      final decoded = jsonDecode(uploadResp.body) as Map<String, dynamic>;
      final fileObj = decoded['file'] as Map<String, dynamic>? ?? decoded;
      final name = fileObj['name']?.toString().trim() ?? '';
      final uri = fileObj['uri']?.toString().trim() ?? '';
      var state = fileObj['state']?.toString().trim().toUpperCase() ?? 'ACTIVE';
      if (name.isEmpty || uri.isEmpty) return null;

      // Large PDFs can briefly enter PROCESSING before becoming ACTIVE.
      var polls = 0;
      while (state == 'PROCESSING' && polls < 20) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        polls++;
        try {
          final statusResp = await client
              .get(
                Uri.parse('https://generativelanguage.googleapis.com/v1beta/$name'),
                headers: {'x-goog-api-key': apiKey},
              )
              .timeout(const Duration(seconds: 15));
          if (statusResp.statusCode == 200) {
            final statusJson = jsonDecode(statusResp.body) as Map<String, dynamic>;
            final updatedObj =
                statusJson['file'] as Map<String, dynamic>? ?? statusJson;
            state = updatedObj['state']?.toString().trim().toUpperCase() ?? 'ACTIVE';
          } else {
            break;
          }
        } catch (_) {
          break;
        }
      }

      if (state == 'FAILED') {
        await _deleteGeminiFile(client: client, apiKey: apiKey, fileName: name);
        return null;
      }

      return (name: name, uri: uri);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _deleteGeminiFile({
    required http.Client client,
    required String apiKey,
    required String fileName,
  }) async {
    if (fileName.isEmpty) return;
    try {
      await client
          .delete(
            Uri.parse('https://generativelanguage.googleapis.com/v1beta/$fileName'),
            headers: {'x-goog-api-key': apiKey},
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// Parses structured JSON normally, and if an ultra-long invoice was truncated
  /// at output token limits, salvages every complete item object inside `"items"`.
  static Map<String, dynamic>? parseOrSalvageStructuredJson(String rawJsonText) {
    try {
      final parsed = jsonDecode(rawJsonText);
      if (parsed is Map<String, dynamic>) return parsed;
    } catch (_) {
      // Fall through to truncation salvage.
    }

    final itemsKeyMatch = RegExp(r'"items"\s*:\s*\[').firstMatch(rawJsonText);
    if (itemsKeyMatch == null) return null;

    final startIdx = itemsKeyMatch.end;
    final salvagedItems = <Map<String, dynamic>>[];

    var inString = false;
    var escaped = false;
    var depth = 0;
    int? objStart;

    for (var i = startIdx; i < rawJsonText.length; i++) {
      final ch = rawJsonText[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }

      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        if (depth == 0) objStart = i;
        depth++;
      } else if (ch == '}') {
        if (depth > 0) {
          depth--;
          if (depth == 0 && objStart != null) {
            final slice = rawJsonText.substring(objStart, i + 1);
            try {
              final obj = jsonDecode(slice);
              if (obj is Map<String, dynamic>) {
                salvagedItems.add(obj);
              }
            } catch (_) {}
            objStart = null;
          }
        }
      } else if (ch == ']' && depth == 0) {
        break;
      }
    }

    if (salvagedItems.isEmpty) return null;

    String? extractTopString(String key) {
      final m = RegExp('"$key"\\s*:\\s*"((?:[^"\\\\]|\\\\.)*)"')
          .firstMatch(rawJsonText);
      if (m == null) return null;
      try {
        return jsonDecode('"${m.group(1)}"')?.toString();
      } catch (_) {
        return m.group(1);
      }
    }

    return <String, dynamic>{
      'supplierName': extractTopString('supplierName'),
      'invoiceNumber': extractTopString('invoiceNumber'),
      'invoiceDate': extractTopString('invoiceDate'),
      'invoiceTime': extractTopString('invoiceTime'),
      'items': salvagedItems,
    };
  }

  /// Classifies printed PACK text + item context into strip/sheet vs individual unit.
  /// - Strip/sheet packs (`1X10`, `1*15`, `1X30`, `10S`) extract unitsPerSheet (`> 1`).
  /// - Weight/volume/dimension/size/single packs (`30GM`, `5GMS`, `100G`, `10ML`,
  ///   `200M`, `10CM`, `XXL`, `1X1`, `15X1`, `U.S.`, non-strip cotton/bandage/gels)
  ///   always normalize to individual units (`quantityType = 'units'`, `unitsPerSheet = 0`).
  static ({String quantityType, int unitsPerSheet, bool isIndividual})
      classifyPack({
    String? packRaw,
    String? productName,
    String? extractedQuantityType,
    int? extractedUps,
  }) {
    final pk = (packRaw ?? '').trim().toUpperCase();
    final nameUpper = (productName ?? '').trim().toUpperCase();
    final qType = (extractedQuantityType ?? 'unknown').trim().toLowerCase();

    final nonStripProduct = RegExp(
      r'\b(?:COTTON|BANDAGE|GAUZE|GEL|OINT|OINTMENT|CREAM|LOTION|JUICE|SYRUP|ORAL\s+SOL|SOLUTION|SOL\b|DROP|DROPS|SPRAY|INJ|AMP|VIAL|POWDER)\b',
    ).hasMatch(nameUpper);

    if (pk.isNotEmpty) {
      // Explicit weight / volume / length / size / single-unit tokens -> individual quantity
      final isMeasureOrSize = RegExp(
            r'^\d+(?:\.\d+)?\s*(?:GM|GMS|G|MG|MCG|KG|ML|LTR|LT|L|CM|MM|MTR|M)\b',
          ).hasMatch(pk) ||
          const {
            'XXL',
            'XL',
            'XS',
            'S',
            'M',
            'L',
            'U.S.',
            'US',
            'PC',
            'PCS',
            'UNIT',
            'UNITS',
            'BTL',
            'BOTTLE',
            'TUBE',
            'JAR',
            'ROLL',
            'PAIR',
            'PACK',
          }.contains(pk);

      if (isMeasureOrSize) {
        return (quantityType: 'units', unitsPerSheet: 0, isIndividual: true);
      }

      // Pattern A: e.g. 1X10, 1*15, 1X30, 1X1, 15X1
      final multMatch = RegExp(r'^(\d+)\s*[X*×]\s*(\d+)$').firstMatch(pk);
      if (multMatch != null) {
        final second = int.tryParse(multMatch.group(2) ?? '') ?? 0;
        if (second <= 1 || nonStripProduct) {
          return (quantityType: 'units', unitsPerSheet: 0, isIndividual: true);
        }
        return (
          quantityType: 'sheets',
          unitsPerSheet: second <= 1000 ? second : 0,
          isIndividual: false,
        );
      }

      // Pattern B: e.g. 10S, 15'S, 10T, 10TAB, 10CAPS
      final suffixMatch = RegExp(
        r"^(\d+)\s*(?:'?S|T|TAB|TABS|CAP|CAPS)\b$",
      ).firstMatch(pk);
      if (suffixMatch != null) {
        final count = int.tryParse(suffixMatch.group(1) ?? '') ?? 0;
        if (count <= 1 || nonStripProduct) {
          return (quantityType: 'units', unitsPerSheet: 0, isIndividual: true);
        }
        return (
          quantityType: 'sheets',
          unitsPerSheet: count <= 1000 ? count : 0,
          isIndividual: false,
        );
      }
    }

    // No explicit PACK override -> inspect AI quantityType & extractedUps
    if (qType == 'units') {
      return (quantityType: 'units', unitsPerSheet: 0, isIndividual: true);
    }

    if (nonStripProduct && (extractedUps == null || extractedUps <= 1)) {
      return (quantityType: 'units', unitsPerSheet: 0, isIndividual: true);
    }

    final safeUps =
        (extractedUps != null && extractedUps > 0 && extractedUps <= 1000)
            ? extractedUps
            : 0;
    if (qType == 'sheets') {
      return (quantityType: 'sheets', unitsPerSheet: safeUps, isIndividual: false);
    }

    if (safeUps > 1) {
      return (quantityType: 'sheets', unitsPerSheet: safeUps, isIndividual: false);
    }

    return (quantityType: qType, unitsPerSheet: 0, isIndividual: false);
  }

  static Future<
      ({
        String? supplierName,
        String? invoiceNumber,
        String? invoiceDate,
        DateTime? invoiceDateTime,
        List<ReceiptExtractedItem> items,
      })> _callGeminiExtract({
    required http.Client client,
    required String apiKey,
    required String modelId,
    required Uint8List fileBytes,
    required String mimeType,
    String? supplierNameHint,
  }) async {
    final prompt = StringBuffer()
      ..writeln(
        'Extract the supplier invoice header metadata AND EVERY medicine/product line item across ALL pages and columns of this Indian pharmaceutical wholesale/distributor purchase invoice into compact JSON matching the schema.',
      )
      ..writeln(
        'CRITICAL: Do NOT truncate, summarize, skip rows, or stop early — extract ALL rows even if there are 40, 60, 100, or more medicines.',
      )
      ..writeln('Top-level invoice header fields:')
      ..writeln(
        '- invoiceNumber: Exact supplier Invoice Number / Bill No / Tax Invoice No / PO No / Order ID printed in the invoice header (e.g. "INV-2026-441", "GST/26-27/105", "PO-8821"). Null if missing/unreadable — NEVER invent or generate an ID.',
      )
      ..writeln(
        '- invoiceDate: Exact bill date printed on the uploaded invoice/slip header (Bill Date, Inv Date, Invoice Date, Dated). Format strictly as "YYYY-MM-DD" (e.g. "2026-11-24"). Do NOT extract clock time. Null if missing.',
      )
      ..writeln('Item field mapping:')
      ..writeln(
        '- n (medicineName): FULL printed product/medicine name including strength/dosage/variant (e.g. "Dolo 650", "Augmentin 625 Duo", "Pan-D Capsule"). Preserve brand names accurately.',
      )
      ..writeln(
        '- pk (pack): Raw text from the PACK/PKG column if printed (e.g. "1X15", "1X10", "1X30", "10S", "30GM", "5GMS", "10ML", "200M", "XXL"). Null if absent.',
      )
      ..writeln(
        '- b (batchNumber): Exact batch/lot number trimmed. Null if missing/unreadable — NEVER guess.',
      )
      ..writeln(
        '- em (expiryMonth 1..12) & ey (4-digit expiryYear e.g. 2027; convert 04/27 or Apr-27 to em=4, ey=2027). Null if unreadable.',
      )
      ..writeln(
        '- q (quantity) & free (freeQuantity): Extract the billed QTY column value in q, and any bonus/extra quantity in the FREE/BONUS/SCH column on that same line in free (e.g. QTY=54, FREE=10 -> q=54, free=10). Keep q as the billed QTY only (do NOT add free into q); return free=0 or null if blank.',
      )
      ..writeln(
        '- qt (quantityType): "sheets" ONLY for multi-unit tablet/capsule strips/sheets (e.g. PACK 1X10, 1*15, 1X30, 10S, 15\'s). Set "units" for ALL items with weight/volume/size/single packs or non-strip forms (e.g. 30GM, 5GMS, 100G, 10ML, 3ML, 200M, 500M, 10CM, XXL, U.S., 1X1, 15X1, gels, ointments, syrups, solutions, lotions, drops, cotton, bandages, diapers).',
      )
      ..writeln(
        '- r (purchaseRate) & rt (rateType): PTR/net purchase rate per billed unit; "per_sheet" for strips/sheets, "per_unit" for individual items/units, or "unknown". Null if missing.',
      )
      ..writeln(
        '- mrp: Printed MRP column value per sheet (for strip/sheet items) or per individual unit (e.g. 55.00, 32.28, 136.00). Return 0 or null if MRP is 0.00 or blank — NEVER guess MRP.',
      )
      ..writeln(
        '- ups (unitsPerSheet): Integer pack count ONLY when printed for strip/sheet items (e.g. 1X10 / 1*10 -> 10, 1X15 / 1*15 -> 15, 1X30 -> 30, 10S -> 10). Set null or 0 for GM/ML/CM/XXL/individual items or if not explicitly printed — NEVER guess or default to 10.',
      )
      ..writeln(
        '- hsn (hsnCode): HSN/SAC code printed for the item (digits only, e.g. "30049069"). Null if not shown.',
      )
      ..writeln(
        '- gst (total GST %), cgst (CGST %), sgst (SGST %): If the invoice has separate CGST% and SGST% columns (e.g. CGST 2.5% + SGST 2.5%, or CGST 6% + SGST 6%), extract cgst and sgst AND set gst to their combined sum (e.g. 2.5 + 2.5 -> gst=5, 6 + 6 -> gst=12, 9 + 9 -> gst=18). If the invoice shows only GST% or IGST% (e.g. 5%, 12%, 18%, 0%), put that value in gst and leave cgst/sgst null. Null if not shown.',
      )
      ..writeln(
        'Do NOT include header rows, tax summary tables, subtotals, grand totals, bank details, or signatures inside items — items must contain ONLY medicine/product rows.',
      );

    final hint = (supplierNameHint ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (hint.isNotEmpty) {
      prompt.writeln('Selected supplier hint: "$hint".');
    }

    String? uploadedFileName;
    Map<String, dynamic> mediaPart;

    final shouldUseFilesApi =
        fileBytes.length > inlineUploadThresholdBytes &&
        geminiEndpointOverride == null;

    if (shouldUseFilesApi) {
      final uploaded = await _uploadFileToGemini(
        client: client,
        apiKey: apiKey,
        fileBytes: fileBytes,
        mimeType: mimeType,
      );
      if (uploaded != null) {
        uploadedFileName = uploaded.name;
        mediaPart = {
          'fileData': {
            'mimeType': mimeType,
            'fileUri': uploaded.uri,
          },
        };
      } else {
        mediaPart = {
          'inlineData': {
            'mimeType': mimeType,
            'data': base64Encode(fileBytes),
          },
        };
      }
    } else {
      mediaPart = {
        'inlineData': {
          'mimeType': mimeType,
          'data': base64Encode(fileBytes),
        },
      };
    }

    final payload = <String, dynamic>{
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': prompt.toString()},
            mediaPart,
          ],
        },
      ],
      'generationConfig': {
        'temperature': 0.1,
        'maxOutputTokens': geminiMaxOutputTokens,
        'responseMimeType': 'application/json',
        'thinkingConfig': {'thinkingLevel': 'LOW'},
        'responseSchema': {
          'type': 'OBJECT',
          'properties': {
            'supplierName': {'type': 'STRING', 'nullable': true},
            'invoiceNumber': {'type': 'STRING', 'nullable': true},
            'invoiceDate': {'type': 'STRING', 'nullable': true},
            'items': {
              'type': 'ARRAY',
              'items': {
                'type': 'OBJECT',
                'properties': {
                  'n': {'type': 'STRING'},
                  'pk': {'type': 'STRING', 'nullable': true},
                  'b': {'type': 'STRING', 'nullable': true},
                  'em': {'type': 'INTEGER', 'nullable': true},
                  'ey': {'type': 'INTEGER', 'nullable': true},
                  'q': {'type': 'NUMBER', 'nullable': true},
                  'free': {'type': 'NUMBER', 'nullable': true},
                  'qt': {
                    'type': 'STRING',
                    'enum': ['sheets', 'units', 'unknown'],
                  },
                  'r': {'type': 'NUMBER', 'nullable': true},
                  'mrp': {'type': 'NUMBER', 'nullable': true},
                  'rt': {
                    'type': 'STRING',
                    'enum': ['per_sheet', 'per_unit', 'unknown'],
                  },
                  'ups': {'type': 'INTEGER', 'nullable': true},
                  'hsn': {'type': 'STRING', 'nullable': true},
                  'gst': {'type': 'NUMBER', 'nullable': true},
                  'cgst': {'type': 'NUMBER', 'nullable': true},
                  'sgst': {'type': 'NUMBER', 'nullable': true},
                },
                'required': ['n', 'qt', 'rt'],
              },
            },
          },
          'required': ['items'],
        },
      },
    };

    late Map<String, dynamic> structured;
    try {
      structured = await _postGeminiStructuredJson(
        client: client,
        apiKey: apiKey,
        modelId: modelId,
        payload: payload,
        timeoutMessage:
            'AI invoice analysis timed out. Please try again on a stable connection. No monthly quota use was consumed.',
        offlineMessage:
            'Connection interrupted during invoice upload. Your monthly AI limit was not charged.',
        emptyOutputCode: 'AI_EMPTY_OUTPUT',
        emptyOutputMessage:
            'No invoice items could be extracted. Please upload a clearer image or PDF. No monthly AI credit was charged.',
      );
    } finally {
      if (uploadedFileName != null) {
        await _deleteGeminiFile(
          client: client,
          apiKey: apiKey,
          fileName: uploadedFileName,
        );
      }
    }

    final rawItems = structured['items'] as List<dynamic>? ?? const [];
    final items = <ReceiptExtractedItem>[];
    var idx = 0;

    for (final entry in rawItems) {
      if (entry is! Map<String, dynamic>) continue;
      final parsed = ParsedAiInvoiceItem.fromJson(entry);
      if (parsed.medicineName.isEmpty) continue;

      idx++;
      final packInfo = classifyPack(
        packRaw: parsed.packRaw,
        productName: parsed.medicineName,
        extractedQuantityType: parsed.quantityType,
        extractedUps: parsed.unitsPerSheet,
      );
      final isSheets = packInfo.quantityType == 'sheets';
      final isIndividual = packInfo.isIndividual || packInfo.quantityType == 'units';
      final int ups = packInfo.unitsPerSheet;
      final int qtyVal = (parsed.quantity ?? 0).round();
      final int freeVal = (parsed.freeQuantity ?? 0).round();
      final int safeQty = qtyVal > 0 ? qtyVal : 0;
      final int safeFree = freeVal > 0 ? freeVal : 0;
      final int totalQty = safeQty + safeFree;
      final double mrpVal =
          (parsed.mrp != null && parsed.mrp! > 0) ? parsed.mrp! : 0.0;

      int sheets = 0;
      int units = 0;
      if (isIndividual) {
        units = totalQty;
      } else if (isSheets) {
        sheets = totalQty;
      } else if (totalQty > 0) {
        units = totalQty;
      }

      double sheetRate = 0.0;
      double unitRate = 0.0;
      final rateVal = parsed.purchaseRate ?? 0.0;
      if (rateVal > 0) {
        if (isIndividual) {
          unitRate = rateVal;
          sheetRate = 0.0;
        } else if (parsed.rateType == 'per_sheet' ||
            (isSheets && parsed.rateType == 'unknown')) {
          sheetRate = rateVal;
          unitRate = ups > 0 ? (rateVal / ups) : 0.0;
        } else {
          unitRate = rateVal;
          sheetRate = isSheets && ups > 0 ? (rateVal * ups) : 0.0;
        }
      }

      DateTime? expiryDate;
      if (parsed.expiryMonth != null && parsed.expiryYear != null) {
        // Last day of expiry month (standard pharmacy batch expiry convention)
        expiryDate = DateTime(parsed.expiryYear!, parsed.expiryMonth! + 1, 0);
      }

      items.add(
        ReceiptExtractedItem(
          id: 'ai_${idx}_${parsed.medicineName.hashCode.abs()}',
          rawLine: parsed.rawLine ?? parsed.medicineName,
          extractedName: parsed.medicineName,
          sheets: sheets,
          units: units,
          unitsPerSheet: isSheets ? ups : 0,
          batchNumber: parsed.batchNumber,
          expiryDate: expiryDate,
          unitRate: unitRate,
          sheetRate: sheetRate,
          mrp: mrpVal,
          freeQuantity: safeFree,
          packRaw: parsed.packRaw,
          isIndividualUnit: isIndividual,
          hsnCode: parsed.hsnCode,
          gstPercentage: parsed.gstPercent,
          isBatchDetected:
              parsed.batchNumber != null && parsed.batchNumber!.isNotEmpty,
        ),
      );
    }

    if (items.isEmpty) {
      throw const AiInvoiceException(
        code: 'NO_ITEMS_EXTRACTED',
        message:
            'No medicine line items could be extracted from this invoice. No monthly AI credit was charged.',
      );
    }

    final extractedSupplier = _cleanHeaderField(structured['supplierName']);
    final extractedInvoiceNo = _cleanHeaderField(
      structured['invoiceNumber'] ??
          structured['billNumber'] ??
          structured['orderNumber'],
    );
    final extractedInvoiceDateStr = _cleanHeaderField(
      structured['invoiceDate'] ??
          structured['billDate'] ??
          structured['date'],
    );
    final extractedDateTime = parseInvoiceTimestamp(extractedInvoiceDateStr);

    return (
      supplierName: extractedSupplier,
      invoiceNumber: extractedInvoiceNo,
      invoiceDate: extractedInvoiceDateStr,
      invoiceDateTime: extractedDateTime,
      items: items,
    );
  }

  static Future<Map<String, dynamic>> _postGeminiStructuredJson({
    required http.Client client,
    required String apiKey,
    required String modelId,
    required Map<String, dynamic> payload,
    required String timeoutMessage,
    required String offlineMessage,
    required String emptyOutputCode,
    required String emptyOutputMessage,
  }) async {
    final endpoint = geminiEndpointOverride ??
        'https://generativelanguage.googleapis.com/v1beta/models/${Uri.encodeComponent(modelId)}:generateContent';

    late http.Response resp;
    final encodedPayload = jsonEncode(payload);
    var attempt = 0;
    while (true) {
      attempt++;
      try {
        resp = await client
            .post(
              Uri.parse(endpoint),
              headers: {
                'Content-Type': 'application/json',
                'x-goog-api-key': apiKey,
              },
              body: encodedPayload,
            )
            .timeout(geminiRequestTimeout);
      } on TimeoutException {
        throw AiInvoiceException(code: 'AI_TIMEOUT', message: timeoutMessage);
      } on SocketException {
        throw AiInvoiceException(
          code: 'OFFLINE',
          isOffline: true,
          message: offlineMessage,
        );
      }

      if (attempt == 1 && (resp.statusCode == 503 || resp.statusCode == 504)) {
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      break;
    }

    if (resp.statusCode == 429) {
      throw const AiInvoiceException(
        code: 'AI_UPSTREAM_RATE_LIMITED',
        message:
            'AI service is busy right now. Please try again in a minute. No monthly AI credit was charged.',
      );
    }
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw const AiInvoiceException(
        code: 'AI_UPSTREAM_AUTH_ERROR',
        message:
            'Unable to authenticate AI service right now. Please contact support. No monthly AI credit was charged.',
      );
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw const AiInvoiceException(
        code: 'AI_UPSTREAM_ERROR',
        message:
            'Unable to reach AI analysis right now. Your monthly AI limit was not charged.',
      );
    }

    Map<String, dynamic> decoded;
    try {
      decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {
      throw const AiInvoiceException(
        code: 'AI_MALFORMED_RESPONSE',
        message:
            'Received an unreadable response from AI analysis. No monthly AI credit was charged.',
      );
    }

    final candidates = decoded['candidates'] as List<dynamic>? ?? const [];
    if (candidates.isEmpty) {
      throw AiInvoiceException(
        code: emptyOutputCode,
        message: emptyOutputMessage,
      );
    }

    final firstCandidate =
        candidates.first as Map<String, dynamic>? ?? const {};
    final content =
        firstCandidate['content'] as Map<String, dynamic>? ?? const {};
    final parts = content['parts'] as List<dynamic>? ?? const [];
    final textBuffer = StringBuffer();
    for (final p in parts) {
      if (p is Map<String, dynamic> && p['text'] is String) {
        textBuffer.write(p['text'] as String);
      }
    }

    var rawJsonText = textBuffer.toString().trim();
    if (rawJsonText.startsWith('```')) {
      rawJsonText = rawJsonText
          .replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '')
          .replaceFirst(RegExp(r'\s*```$'), '')
          .trim();
    }

    if (rawJsonText.isEmpty) {
      throw AiInvoiceException(
        code: emptyOutputCode,
        message: emptyOutputMessage,
      );
    }

    final structured = parseOrSalvageStructuredJson(rawJsonText);
    if (structured == null) {
      throw const AiInvoiceException(
        code: 'AI_UNPARSEABLE_JSON',
        message:
            'AI returned an incomplete response. Please try again with a clearer image. No monthly AI credit was charged.',
      );
    }
    return structured;
  }

  static ({Uint8List bytes, String mimeType}) _prepareSignatureImageForGemini(
    Uint8List rawBytes,
  ) {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null || decoded.width < 16 || decoded.height < 16) {
      throw const AiInvoiceException(
        code: 'UNSUPPORTED_FILE_CONTENT',
        message:
            'Selected photo is too small or corrupted. Please choose a clear signature photo.',
      );
    }
    final oriented = img.bakeOrientation(decoded);
    const maxGeminiDim = 1024;
    final resized = (oriented.width > maxGeminiDim ||
            oriented.height > maxGeminiDim)
        ? img.copyResize(
            oriented,
            width: oriented.width >= oriented.height ? maxGeminiDim : null,
            height: oriented.height > oriented.width ? maxGeminiDim : null,
            interpolation: img.Interpolation.average,
          )
        : oriented;
    return (
      bytes: Uint8List.fromList(img.encodePng(resized, level: 6)),
      mimeType: 'image/png',
    );
  }

  static Future<
      ({
        int? ymin,
        int? xmin,
        int? ymax,
        int? xmax,
        String inkPolarity,
        double? suggestedContrastOffset,
      })> _callGeminiAnalyzeSignature({
    required http.Client client,
    required String apiKey,
    required String modelId,
    required Uint8List imageBytes,
    required String mimeType,
  }) async {
    const prompt =
        'Inspect this uploaded pharmacy owner signature photo. Return JSON checking whether a handwritten signature is clearly visible, plus the tightest bounding box [ymin, xmin, ymax, xmax] in 0..1000 normalized coordinates around the signature strokes only (exclude desk, ruled borders, shadows, or fingers). Set inkPolarity to "dark_on_light" for dark pen on light paper or "light_on_dark" for bright strokes on dark background. If no handwritten signature is visible, set hasSignature=false and explain briefly in rejectionReason.';

    final payload = <String, dynamic>{
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': prompt},
            {
              'inlineData': {
                'mimeType': mimeType,
                'data': base64Encode(imageBytes),
              },
            },
          ],
        },
      ],
      'generationConfig': {
        'temperature': 0.1,
        'maxOutputTokens': 1024,
        'responseMimeType': 'application/json',
        'thinkingConfig': {'thinkingLevel': 'LOW'},
        'responseSchema': {
          'type': 'OBJECT',
          'properties': {
            'hasSignature': {'type': 'BOOLEAN'},
            'rejectionReason': {'type': 'STRING', 'nullable': true},
            'inkPolarity': {
              'type': 'STRING',
              'enum': ['dark_on_light', 'light_on_dark'],
            },
            'suggestedContrastOffset': {'type': 'NUMBER', 'nullable': true},
            'cropBox': {
              'type': 'OBJECT',
              'nullable': true,
              'properties': {
                'ymin': {'type': 'INTEGER'},
                'xmin': {'type': 'INTEGER'},
                'ymax': {'type': 'INTEGER'},
                'xmax': {'type': 'INTEGER'},
              },
              'required': ['ymin', 'xmin', 'ymax', 'xmax'],
            },
          },
          'required': ['hasSignature', 'inkPolarity'],
        },
      },
    };

    final structured = await _postGeminiStructuredJson(
      client: client,
      apiKey: apiKey,
      modelId: modelId,
      payload: payload,
      timeoutMessage:
          'Signature processing timed out. Please check your connection and try again. No monthly AI credit was charged.',
      offlineMessage:
          'Connection interrupted during signature upload. Your monthly AI limit was not charged.',
      emptyOutputCode: 'NO_SIGNATURE_DETECTED',
      emptyOutputMessage:
          'Could not detect a clear signature in this photo. No monthly AI credit was charged.',
    );

    final hasSig = structured['hasSignature'] == true;
    if (!hasSig) {
      final reason = _cleanHeaderField(structured['rejectionReason']);
      throw AiInvoiceException(
        code: 'NO_SIGNATURE_DETECTED',
        message: reason != null
            ? '$reason No monthly AI credit was charged.'
            : 'No clear signature found in this photo. Sign in dark ink on plain white paper under good lighting. No monthly AI credit was charged.',
      );
    }

    int? parseCoord(dynamic raw) {
      if (raw is int) return raw.clamp(0, 1000);
      if (raw is num) return raw.round().clamp(0, 1000);
      return int.tryParse(raw?.toString() ?? '')?.clamp(0, 1000);
    }

    final box = structured['cropBox'];
    int? ymin;
    int? xmin;
    int? ymax;
    int? xmax;
    if (box is Map) {
      ymin = parseCoord(box['ymin']);
      xmin = parseCoord(box['xmin']);
      ymax = parseCoord(box['ymax']);
      xmax = parseCoord(box['xmax']);
    }

    final polarityRaw =
        (structured['inkPolarity']?.toString() ?? '').trim().toLowerCase();
    final polarity = polarityRaw == 'light_on_dark'
        ? 'light_on_dark'
        : 'dark_on_light';
    final contrastRaw = structured['suggestedContrastOffset'];
    final contrastOffset = contrastRaw is num
        ? contrastRaw.toDouble()
        : double.tryParse(contrastRaw?.toString() ?? '');

    return (
      ymin: ymin,
      xmin: xmin,
      ymax: ymax,
      xmax: xmax,
      inkPolarity: polarity,
      suggestedContrastOffset: contrastOffset,
    );
  }

  /// Removes uneven paper/shadow background and converts ink strokes into a
  /// compact transparent-background pure-black PNG suited for B&W receipts.
  static Uint8List removeSignatureBackgroundToPng(
    Uint8List rawBytes, {
    int? ymin,
    int? xmin,
    int? ymax,
    int? xmax,
    String inkPolarity = 'dark_on_light',
    double? suggestedContrastOffset,
  }) {
    final decodedRaw = img.decodeImage(rawBytes);
    if (decodedRaw == null || decodedRaw.width < 16 || decodedRaw.height < 16) {
      throw const AiInvoiceException(
        code: 'UNSUPPORTED_FILE_CONTENT',
        message: 'Could not read image pixels. Please choose a valid JPG or PNG photo.',
      );
    }
    var work = img.bakeOrientation(decodedRaw);

    if (ymin != null &&
        xmin != null &&
        ymax != null &&
        xmax != null &&
        (ymax - ymin) >= 20 &&
        (xmax - xmin) >= 20) {
      const pad = 25;
      final cy0 = (ymin - pad).clamp(0, 999);
      final cx0 = (xmin - pad).clamp(0, 999);
      final cy1 = (ymax + pad).clamp(cy0 + 1, 1000);
      final cx1 = (xmax + pad).clamp(cx0 + 1, 1000);

      final px0 = ((cx0 / 1000.0) * work.width).floor().clamp(0, work.width - 2);
      final py0 = ((cy0 / 1000.0) * work.height).floor().clamp(0, work.height - 2);
      final px1 = ((cx1 / 1000.0) * work.width).ceil().clamp(px0 + 1, work.width);
      final py1 = ((cy1 / 1000.0) * work.height).ceil().clamp(py0 + 1, work.height);
      final cw = px1 - px0;
      final ch = py1 - py0;
      if (cw >= 16 && ch >= 16) {
        work = img.copyCrop(work, x: px0, y: py0, width: cw, height: ch);
      }
    }

    const workMaxDim = 800;
    if (work.width > workMaxDim || work.height > workMaxDim) {
      work = img.copyResize(
        work,
        width: work.width >= work.height ? workMaxDim : null,
        height: work.height > work.width ? workMaxDim : null,
        interpolation: img.Interpolation.average,
      );
    }

    final w = work.width;
    final h = work.height;
    final total = w * h;
    final isLightOnDark = inkPolarity == 'light_on_dark';
    final luma = Float64List(total);

    for (var y = 0; y < h; y++) {
      final rowOff = y * w;
      for (var x = 0; x < w; x++) {
        final px = work.getPixel(x, y);
        final aNorm = px.a / 255.0;
        final bgFill = isLightOnDark ? 0.0 : 255.0;
        final rEff = px.r * aNorm + bgFill * (1.0 - aNorm);
        final gEff = px.g * aNorm + bgFill * (1.0 - aNorm);
        final bEff = px.b * aNorm + bgFill * (1.0 - aNorm);
        var l = 0.299 * rEff + 0.587 * gEff + 0.114 * bEff;
        if (isLightOnDark) l = 255.0 - l;
        luma[rowOff + x] = l;
      }
    }

    // Coarse-cell 82nd percentile background surface + 3x3 neighbor dilation so
    // shadows & paper gradients vanish while wide ink strokes remain intact.
    final cellSize = max(16, min(48, min(w, h) ~/ 6));
    final cols = max(1, (w + cellSize - 1) ~/ cellSize);
    final rows = max(1, (h + cellSize - 1) ~/ cellSize);
    final rawGrid = Float64List(rows * cols);

    for (var gy = 0; gy < rows; gy++) {
      final y0 = gy * cellSize;
      final y1 = min(h, y0 + cellSize);
      for (var gx = 0; gx < cols; gx++) {
        final x0 = gx * cellSize;
        final x1 = min(w, x0 + cellSize);
        final samples = <double>[];
        for (var y = y0; y < y1; y++) {
          final off = y * w;
          for (var x = x0; x < x1; x++) {
            samples.add(luma[off + x]);
          }
        }
        samples.sort();
        final idx82 = ((samples.length - 1) * 0.82).round();
        rawGrid[gy * cols + gx] = samples[idx82];
      }
    }

    final bgGrid = Float64List(rows * cols);
    for (var gy = 0; gy < rows; gy++) {
      for (var gx = 0; gx < cols; gx++) {
        var brightest = rawGrid[gy * cols + gx];
        for (var dy = -1; dy <= 1; dy++) {
          final ny = gy + dy;
          if (ny < 0 || ny >= rows) continue;
          for (var dx = -1; dx <= 1; dx++) {
            final nx = gx + dx;
            if (nx < 0 || nx >= cols) continue;
            final neighbor = rawGrid[ny * cols + nx];
            if (neighbor > brightest) brightest = neighbor;
          }
        }
        bgGrid[gy * cols + gx] =
            (rawGrid[gy * cols + gx] * 0.45) + (brightest * 0.55);
      }
    }

    final deltas = Float64List(total);
    final hist = Int32List(256);
    for (var y = 0; y < h; y++) {
      final fy = ((y + 0.5) / cellSize) - 0.5;
      final gy0 = fy.floor().clamp(0, rows - 1);
      final gy1 = (gy0 + 1).clamp(0, rows - 1);
      final ty = (fy - gy0).clamp(0.0, 1.0);
      final rowOff = y * w;

      for (var x = 0; x < w; x++) {
        final fx = ((x + 0.5) / cellSize) - 0.5;
        final gx0 = fx.floor().clamp(0, cols - 1);
        final gx1 = (gx0 + 1).clamp(0, cols - 1);
        final tx = (fx - gx0).clamp(0.0, 1.0);

        final top = bgGrid[gy0 * cols + gx0] * (1.0 - tx) +
            bgGrid[gy0 * cols + gx1] * tx;
        final bot = bgGrid[gy1 * cols + gx0] * (1.0 - tx) +
            bgGrid[gy1 * cols + gx1] * tx;
        final localBg = top * (1.0 - ty) + bot * ty;

        final d = (localBg - luma[rowOff + x]).clamp(0.0, 255.0);
        deltas[rowOff + x] = d;
        hist[d.round().clamp(0, 255)]++;
      }
    }

    // 99.5th percentile avoids single dead pixels throwing off threshold scaling.
    final targetCount = max(1, (total * 0.995).round());
    var seen = 0;
    var peakDelta = 0.0;
    for (var b = 0; b < 256; b++) {
      seen += hist[b];
      if (seen >= targetCount) {
        peakDelta = b.toDouble();
        break;
      }
    }
    if (peakDelta < 18.0) {
      throw const AiInvoiceException(
        code: 'NO_SIGNATURE_DETECTED',
        message:
            'No clear ink signature could be separated from the background. Please sign clearly with dark ink on white paper. No monthly AI credit was charged.',
      );
    }

    final contrastAdj = (suggestedContrastOffset ?? 0.0).clamp(-30.0, 40.0);
    final noiseFloor =
        (max(16.0, peakDelta * 0.22) + contrastAdj * 0.25).clamp(12.0, 65.0);
    final fullInkCutoff =
        max(noiseFloor + 18.0, min(115.0, peakDelta * 0.58));

    final alphas = Uint8List(total);
    for (var i = 0; i < total; i++) {
      final d = deltas[i];
      if (d <= noiseFloor) continue;
      final t = ((d - noiseFloor) / (fullInkCutoff - noiseFloor)).clamp(0.0, 1.0);
      final smooth = t * t * (3.0 - 2.0 * t);
      alphas[i] = (smooth * 255.0).round().clamp(0, 255);
    }

    // Prune isolated 1-pixel paper specks and compute tight non-empty bounds.
    var minX = w;
    var minY = h;
    var maxX = -1;
    var maxY = -1;
    var inkCount = 0;

    final rgba = img.Image(width: w, height: h, numChannels: 4);
    for (var y = 0; y < h; y++) {
      final rowOff = y * w;
      for (var x = 0; x < w; x++) {
        var a = alphas[rowOff + x];
        if (a > 0) {
          var hasNeighbor = false;
          for (var dy = -1; dy <= 1 && !hasNeighbor; dy++) {
            final ny = y + dy;
            if (ny < 0 || ny >= h) continue;
            for (var dx = -1; dx <= 1; dx++) {
              if (dx == 0 && dy == 0) continue;
              final nx = x + dx;
              if (nx < 0 || nx >= w) continue;
              if (alphas[ny * w + nx] > 16) {
                hasNeighbor = true;
                break;
              }
            }
          }
          if (!hasNeighbor) a = 0;
        }
        if (a >= 24) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
          inkCount++;
        }
        if (a > 0) {
          rgba.setPixelRgba(x, y, 0, 0, 0, a);
        } else {
          rgba.setPixelRgba(x, y, 0, 0, 0, 0);
        }
      }
    }

    if (maxX < minX || maxY < minY || inkCount < 12) {
      throw const AiInvoiceException(
        code: 'NO_SIGNATURE_DETECTED',
        message:
            'No clear signature strokes remained after removing background noise. Please retake with sharper contrast. No monthly AI credit was charged.',
      );
    }

    final trimX0 = max(0, minX - 4);
    final trimY0 = max(0, minY - 4);
    final trimX1 = min(w, maxX + 5);
    final trimY1 = min(h, maxY + 5);
    var cropped = img.copyCrop(
      rgba,
      x: trimX0,
      y: trimY0,
      width: max(1, trimX1 - trimX0),
      height: max(1, trimY1 - trimY0),
    );

    Uint8List encodeCompact(img.Image src, int maxW, int maxH, {int alphaStep = 1}) {
      var target = src;
      final scale = min(maxW / src.width, maxH / src.height);
      if (scale < 1.0) {
        final nw = max(1, (src.width * scale).round());
        final nh = max(1, (src.height * scale).round());
        target = img.copyResize(
          src,
          width: nw,
          height: nh,
          interpolation: img.Interpolation.average,
        );
      }
      if (alphaStep > 1) {
        for (var y = 0; y < target.height; y++) {
          for (var x = 0; x < target.width; x++) {
            final p = target.getPixel(x, y);
            final a = p.a.toInt();
            if (a > 0) {
              final q = ((a / alphaStep).round() * alphaStep).clamp(0, 255);
              target.setPixelRgba(x, y, 0, 0, 0, q);
            }
          }
        }
      }
      return Uint8List.fromList(img.encodePng(target, level: 9));
    }

    var png = encodeCompact(cropped, 360, 120);
    if (png.length > 48 * 1024) {
      png = encodeCompact(cropped, 260, 88, alphaStep: 16);
    }
    return png;
  }

  static Map<String, String> _backendAuthHeaders(AiInvoiceCredentials creds) {
    return <String, String>{
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ${creds.entitlementToken}',
      'x-customer-id': creds.customerId,
      'x-installation-id': creds.installationId,
      'x-entitlement-token': creds.entitlementToken,
      'x-app-id': creds.appId,
    };
  }

  static String _extractErrorMessage(String body, String fallback) {
    try {
      final map = jsonDecode(body);
      if (map is Map<String, dynamic>) {
        final msg = (map['error'] ?? map['message'])?.toString().trim();
        if (msg != null && msg.isNotEmpty) return msg;
      }
    } catch (_) {}
    return fallback;
  }
}
