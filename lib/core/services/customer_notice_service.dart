import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../config/activation_config.dart';
import '../database/app_database.dart';
import '../models/customer_notice_models.dart';
import 'entitlement_storage.dart';

/// Tracks authoritative live reachability to ZERONNN TECHNOLOGIES servers.
/// Green indicator in dashboard when `true`, red indicator when `false`.
final zeronnnConnectionStatusProvider = StateProvider<bool>((ref) => false);

/// Queue of unacknowledged customer notices awaiting user review.
class CustomerNoticeQueueNotifier extends StateNotifier<List<CustomerNotice>> {
  CustomerNoticeQueueNotifier() : super(const []);

  /// Merges incoming unacknowledged notices into the queue without duplicates.
  void setNotices(List<CustomerNotice> incoming) {
    if (incoming.isEmpty) return;
    final seenIds = <String>{};
    final merged = <CustomerNotice>[];
    for (final existing in state) {
      if (existing.noticeId.isNotEmpty && seenIds.add(existing.noticeId)) {
        merged.add(existing);
      }
    }
    for (final notice in incoming) {
      if (notice.noticeId.isNotEmpty && seenIds.add(notice.noticeId)) {
        merged.add(notice);
      }
    }
    state = merged;
  }

  /// Removes a single acknowledged notice from the queue.
  void dismissNotice(String noticeId) {
    state = state.where((n) => n.noticeId != noticeId).toList();
  }

  void clear() {
    state = const [];
  }
}

final customerNoticeQueueProvider =
    StateNotifierProvider<CustomerNoticeQueueNotifier, List<CustomerNotice>>(
      (ref) => CustomerNoticeQueueNotifier(),
    );

/// Exposes the front-of-queue notice to be presented by `main.dart`.
final activeCustomerNoticeProvider = Provider<CustomerNotice?>((ref) {
  final queue = ref.watch(customerNoticeQueueProvider);
  return queue.isEmpty ? null : queue.first;
});

/// Service handling ZERONNN TECHNOLOGIES customer notice polling, server reachability,
/// local acknowledgement persistence, and offline-resilient acknowledgement sync.
class CustomerNoticeService {
  /// Checks the Zeronnn Customer Notice API and reports authoritative reachability.
  static Future<CustomerNoticeCheckResult> checkNoticesAndReachability({
    AppDatabase? db,
    String trigger = 'unspecified',
    HttpClient? customClient,
  }) async {
    if (customClient == null && Platform.environment.containsKey('FLUTTER_TEST')) {
      return const CustomerNoticeCheckResult(
        isReachable: false,
        notices: [],
      );
    }

    HttpClient? client;
    try {
      final installationId = await EntitlementStorage.getInstallationId();
      final entitlement = await EntitlementStorage.getEntitlement();
      final customerId = entitlement?.customerId;

      final queryParams = <String, String>{
        'installationId': installationId,
        'appName': ActivationConfig.appName,
        'appId': ActivationConfig.currentAppId,
        'appVersion': ActivationConfig.appVersion,
        'platform': ActivationConfig.currentPlatform,
        'trigger': trigger,
        if (customerId != null && customerId.trim().isNotEmpty)
          'customerId': customerId.trim(),
      };

      final uri = Uri.parse(
        ActivationConfig.customerNoticesCheckUrl,
      ).replace(queryParameters: queryParams);

      client = customClient ?? HttpClient()
        ..connectionTimeout = ActivationConfig.connectTimeout;

      final request = await client
          .getUrl(uri)
          .timeout(ActivationConfig.connectTimeout);
      request.headers.set('Accept', 'application/json');
      request.headers.set(
        'User-Agent',
        '${ActivationConfig.appName}/${ActivationConfig.appVersion} Mobile',
      );

      final response = await request.close().timeout(
        ActivationConfig.responseTimeout,
      );
      final body = await response.transform(utf8.decoder).join();

      if (response.statusCode != 200) {
        return CustomerNoticeCheckResult(
          isReachable: false,
          notices: const [],
          error: 'Server returned HTTP ${response.statusCode}',
        );
      }

      final parsedNotices = _parseNoticesPayload(body);
      final unacknowledged = <CustomerNotice>[];
      for (final notice in parsedNotices) {
        if (notice.noticeId.isEmpty) continue;
        if (notice.expiresAt != null &&
            DateTime.now().toUtc().isAfter(notice.expiresAt!.toUtc())) {
          continue;
        }
        if (db != null) {
          final alreadyAck = await db.isCustomerNoticeAcknowledgedLocal(
            notice.noticeId,
          );
          if (alreadyAck) continue;
        }
        unacknowledged.add(notice);
      }

      return CustomerNoticeCheckResult(
        isReachable: true,
        notices: unacknowledged,
      );
    } catch (e) {
      debugPrint('CustomerNoticeService check error ($trigger): $e');
      return CustomerNoticeCheckResult(
        isReachable: false,
        notices: const [],
        error: e.toString(),
      );
    } finally {
      if (customClient == null) {
        client?.close();
      }
    }
  }

  static List<CustomerNotice> _parseNoticesPayload(String body) {
    if (body.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(body);
      final rawList = <dynamic>[];
      if (decoded is List) {
        rawList.addAll(decoded);
      } else if (decoded is Map<String, dynamic>) {
        if (decoded['notices'] is List) {
          rawList.addAll(decoded['notices'] as List);
        } else if (decoded['data'] is List) {
          rawList.addAll(decoded['data'] as List);
        } else if (decoded['notice'] is Map<String, dynamic>) {
          rawList.add(decoded['notice']);
        }
      }
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(CustomerNotice.fromJson)
          .where((n) => n.noticeId.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Persists local acknowledgement immediately (offline-safe) and posts to server.
  static Future<bool> acknowledgeNotice({
    required CustomerNotice notice,
    required AppDatabase db,
    HttpClient? customClient,
  }) async {
    final installationId = await EntitlementStorage.getInstallationId();
    final entitlement = await EntitlementStorage.getEntitlement();
    final customerId = entitlement?.customerId ?? '';

    await db.acknowledgeCustomerNoticeLocal(
      noticeId: notice.noticeId,
      customerId: customerId,
      installationId: installationId,
      syncedToServer: false,
    );

    final synced = await _postAcknowledgement(
      noticeId: notice.noticeId,
      customerId: customerId,
      installationId: installationId,
      customClient: customClient,
    );

    if (synced) {
      await db.markNoticeAcknowledgementSynced(notice.noticeId);
    }
    return synced;
  }

  /// Retries uploading any locally recorded acknowledgements that have not yet synced.
  static Future<void> syncPendingAcknowledgements({
    required AppDatabase db,
    HttpClient? customClient,
  }) async {
    if (customClient == null && Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final pending = await db.getUnsyncedNoticeAcknowledgements();
    if (pending.isEmpty) return;

    for (final item in pending) {
      final ok = await _postAcknowledgement(
        noticeId: item.noticeId,
        customerId: item.customerId,
        installationId: item.installationId,
        customClient: customClient,
      );
      if (ok) {
        await db.markNoticeAcknowledgementSynced(item.noticeId);
      }
    }
  }

  static Future<bool> _postAcknowledgement({
    required String noticeId,
    required String customerId,
    required String installationId,
    HttpClient? customClient,
  }) async {
    if (customClient == null && Platform.environment.containsKey('FLUTTER_TEST')) {
      return false;
    }

    HttpClient? client;
    try {
      client = customClient ?? HttpClient()
        ..connectionTimeout = ActivationConfig.connectTimeout;

      final uri = Uri.parse(ActivationConfig.customerNoticesAcknowledgeUrl);
      final request = await client
          .postUrl(uri)
          .timeout(ActivationConfig.connectTimeout);
      request.headers.contentType = ContentType.json;
      request.headers.set('Accept', 'application/json');

      request.write(
        jsonEncode({
          'noticeId': noticeId,
          if (customerId.isNotEmpty) 'customerId': customerId,
          if (installationId.isNotEmpty) 'installationId': installationId,
          'appName': ActivationConfig.appName,
          'appId': ActivationConfig.currentAppId,
          'appVersion': ActivationConfig.appVersion,
          'platform': ActivationConfig.currentPlatform,
          'acknowledgedAt': DateTime.now().toUtc().toIso8601String(),
        }),
      );

      final response = await request.close().timeout(
        ActivationConfig.responseTimeout,
      );
      await response.drain<void>();
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      debugPrint('CustomerNoticeService ack sync error ($noticeId): $e');
      return false;
    } finally {
      if (customClient == null) {
        client?.close();
      }
    }
  }
}
