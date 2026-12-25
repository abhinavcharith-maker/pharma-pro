import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_pro/core/config/activation_config.dart';
import 'package:pharmacy_pro/core/config/ai_secrets.g.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/models/activation_models.dart';
import 'package:pharmacy_pro/core/services/activation_service.dart';
import 'package:pharmacy_pro/core/services/ai_invoice_service.dart';
import 'package:pharmacy_pro/core/services/entitlement_storage.dart';
import 'package:pharmacy_pro/core/services/license_manager.dart';

Uint8List _fakePdfBytes(int tag) =>
    Uint8List.fromList(utf8.encode('%PDF-1.4\n%test-$tag\n1 0 obj\n<<>>\nendobj\n'));

class _MockHttpClientResponse implements HttpClientResponse {
  final int _statusCode;
  final List<int> _bytes;
  _MockHttpClientResponse(this._statusCode, String body) : _bytes = utf8.encode(body);

  @override
  int get statusCode => _statusCode;
  @override
  Stream<S> transform<S>(StreamTransformer<List<int>, S> transformer) =>
      Stream<List<int>>.fromIterable([_bytes]).transform(transformer);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockHeaders implements HttpHeaders {
  @override
  ContentType? contentType;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockHttpClientRequest implements HttpClientRequest {
  final Uri url;
  final int statusCode;
  final Map<String, dynamic> responseJson;
  final StringBuffer _body = StringBuffer();
  @override
  final HttpHeaders headers = _MockHeaders();

  _MockHttpClientRequest(this.url, this.statusCode, this.responseJson);

  @override
  void write(Object? object) {
    if (object != null) _body.write(object);
  }

  @override
  Future<HttpClientResponse> close() async =>
      _MockHttpClientResponse(statusCode, jsonEncode(responseJson));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DynamicSyncMockClient implements HttpClient {
  Map<String, dynamic> verifyJson = {};
  Map<String, dynamic> syncJson = {};
  Uri? lastUrl;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    lastUrl = url;
    if (url.path.endsWith('/verify')) {
      return _MockHttpClientRequest(url, 200, verifyJson);
    }
    return _MockHttpClientRequest(url, 200, syncJson);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() async {
    EntitlementStorage.clearMemoryCache();
    await EntitlementStorage.deleteFallbackFilesForTesting();
    await EntitlementStorage.clearEntitlement();
    AiInvoiceService.resetGuardsForTesting();
    AiSecrets.testApiKeyOverride = 'fake-test-key';
    AiInvoiceService.connectivityChecker = () async => true;
    AiInvoiceService.httpClientFactory = null;
    AiInvoiceService.nowProvider = () => DateTime.now();
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    AiInvoiceService.connectivityChecker = null;
    AiInvoiceService.httpClientFactory = null;
    AiSecrets.testApiKeyOverride = null;
    AiInvoiceService.nowProvider = () => DateTime.now();
    await db.close();
  });

  test('1. First activation saves Unlimited (20/month) policy and synced monthly usage', () async {
    const instId = 'inst-verify-20';
    await EntitlementStorage.saveInstallationId(instId);
    await ActivationService.saveActivationState(
      ActivationRecord(
        state: ActivationState.activationRequested,
        installationId: instId,
        requestId: 'REQ-2001',
        customerId: 'CUS-2001',
      ),
      db,
    );
    await EntitlementStorage.saveActivationRecord(
      ActivationRecord(
        state: ActivationState.activationRequested,
        installationId: instId,
        requestId: 'REQ-2001',
        customerId: 'CUS-2001',
      ),
    );

    final mockClient = _DynamicSyncMockClient();
    mockClient.verifyJson = {
      'success': true,
      'status': 'activated',
      'customerId': 'CUS-2001',
      'customerName': 'MedPlus Unlimited Store',
      'accountType': 'PAID',
      'planType': 'PERMANENTLY_PAID',
      'isPermanent': true,
      'apiKeyAccessType': 'UNLIMITED',
      'apiMonthlyLimit': 20,
      'isUnlimitedApiAccess': true,
      'apiQuota': {
        'accessType': 'UNLIMITED',
        'apiKeyAccessType': 'UNLIMITED',
        'isUnlimited': true,
        'limit': 20,
        'monthlyLimit': 20,
        'used': 2,
        'remaining': 18,
        'monthKey': '2026-11',
        'resetAtDisplay': '1 Dec 2026, 00:00 IST',
      },
      'entitlement': {
        'customerId': 'CUS-2001',
        'customerName': 'MedPlus Unlimited Store',
        'accountType': 'PAID',
        'planType': 'PERMANENTLY_PAID',
        'isPermanent': true,
        'status': 'ACTIVE',
        'apiKeyAccessType': 'UNLIMITED',
        'apiMonthlyLimit': 20,
        'isUnlimitedApiAccess': true,
        'installationId': instId,
        'entitlementId': 'ent-2001',
        'issuedAt': '2026-11-26T08:00:00.000Z',
        'appName': ActivationConfig.appName,
        'signature': 'sig-2001',
      },
      'entitlementToken': 'tok-verify-20',
    };

    final res = await ActivationService.verifyActivationCode(
      'AB34-CD56',
      db: db,
      customClient: mockClient,
    );

    expect(res.success, isTrue);
    expect(res.apiKeyAccessType, equals('UNLIMITED'));
    expect(res.apiMonthlyLimit, equals(20));
    expect(res.isUnlimitedApiAccess, isTrue);

    final storedEnt = await EntitlementStorage.getEntitlement();
    expect(storedEnt?.isUnlimitedAiApi, isTrue);
    expect(storedEnt?.effectiveAiMonthlyLimit, equals(20));
    expect(await EntitlementStorage.getAiMonthlyLimit(), equals(20));
    expect(await EntitlementStorage.getAiApiAccessType(), equals('UNLIMITED'));
  });

  test('2. LicenseManager.syncEntitlement updates Limited (4) -> Unlimited (20) -> Limited (4)', () async {
    const instId = 'inst-sync-cycle';
    await EntitlementStorage.saveInstallationId(instId);
    final initialEnt = Entitlement(
      customerId: 'CUS-3001',
      customerName: 'Apollo Test Pharmacy',
      accountType: 'PAID',
      planType: 'PERMANENTLY_PAID',
      isPermanent: true,
      status: 'ACTIVE',
      apiKeyAccessType: 'LIMITED',
      apiMonthlyLimit: 4,
      isUnlimitedApiAccess: false,
      installationId: instId,
      entitlementId: 'ent-3001',
      issuedAt: '2026-11-26T08:00:00.000Z',
      appName: ActivationConfig.appName,
      signature: 'sig-init',
    );
    await EntitlementStorage.saveEntitlement(entitlement: initialEnt, token: 'tok-init');
    expect(await EntitlementStorage.getAiMonthlyLimit(), equals(4));

    // Sync -> Upgraded to UNLIMITED (20)
    final mockClient = _DynamicSyncMockClient();
    mockClient.syncJson = {
      'success': true,
      'status': 'activated',
      'accountType': 'PAID',
      'planType': 'PERMANENTLY_PAID',
      'isPermanent': true,
      'serverTime': '2026-11-26T09:00:00.000Z',
      'apiKeyAccessType': 'UNLIMITED',
      'apiMonthlyLimit': 20,
      'isUnlimitedApiAccess': true,
      'apiQuota': {
        'accessType': 'UNLIMITED',
        'apiKeyAccessType': 'UNLIMITED',
        'isUnlimited': true,
        'limit': 20,
        'monthlyLimit': 20,
        'used': 3,
        'remaining': 17,
        'monthKey': AiInvoiceService.currentMonthWindow(DateTime(2026, 11, 26)).monthKey,
      },
      'entitlement': {
        'customerId': 'CUS-3001',
        'customerName': 'Apollo Test Pharmacy',
        'accountType': 'PAID',
        'planType': 'PERMANENTLY_PAID',
        'isPermanent': true,
        'status': 'ACTIVE',
        'apiKeyAccessType': 'UNLIMITED',
        'apiMonthlyLimit': 20,
        'isUnlimitedApiAccess': true,
        'installationId': instId,
        'entitlementId': 'ent-3001',
        'issuedAt': '2026-11-26T09:00:00.000Z',
        'appName': ActivationConfig.appName,
        'signature': 'sig-unlim',
      },
      'entitlementToken': 'tok-unlim',
    };

    final syncUp = await LicenseManager.syncEntitlement(force: true, customClient: mockClient);
    expect(syncUp.success, isTrue);
    expect(syncUp.apiKeyAccessType, equals('UNLIMITED'));
    expect(syncUp.apiMonthlyLimit, equals(20));
    expect(syncUp.isUnlimitedApiAccess, isTrue);

    expect(await EntitlementStorage.getAiMonthlyLimit(), equals(20));
    expect(await EntitlementStorage.getAiApiAccessType(), equals('UNLIMITED'));
    expect((await EntitlementStorage.getEntitlement())?.effectiveAiMonthlyLimit, equals(20));

    // Offline / 404 quota fallback respects synced 20 limit!
    AiInvoiceService.httpClientFactory = () => MockClient((req) async => http.Response('Not Found', 404));
    final q20 = await AiInvoiceService.fetchMonthlyQuota(db);
    expect(q20.limit, equals(20));
    expect(q20.isUnlimited, isTrue);

    // Sync -> Downgraded back to LIMITED (4)
    mockClient.syncJson = {
      'success': true,
      'status': 'activated',
      'accountType': 'PAID',
      'planType': 'PERMANENTLY_PAID',
      'isPermanent': true,
      'serverTime': '2026-11-26T09:30:00.000Z',
      'apiKeyAccessType': 'LIMITED',
      'apiMonthlyLimit': 4,
      'isUnlimitedApiAccess': false,
      'apiQuota': {
        'accessType': 'LIMITED',
        'apiKeyAccessType': 'LIMITED',
        'isUnlimited': false,
        'limit': 4,
        'monthlyLimit': 4,
        'used': 3,
        'remaining': 1,
        'monthKey': AiInvoiceService.currentMonthWindow(DateTime(2026, 11, 26)).monthKey,
      },
      'entitlement': {
        'customerId': 'CUS-3001',
        'customerName': 'Apollo Test Pharmacy',
        'accountType': 'PAID',
        'planType': 'PERMANENTLY_PAID',
        'isPermanent': true,
        'status': 'ACTIVE',
        'apiKeyAccessType': 'LIMITED',
        'apiMonthlyLimit': 4,
        'isUnlimitedApiAccess': false,
        'installationId': instId,
        'entitlementId': 'ent-3001',
        'issuedAt': '2026-11-26T09:30:00.000Z',
        'appName': ActivationConfig.appName,
        'signature': 'sig-lim',
      },
      'entitlementToken': 'tok-lim',
    };

    final syncDown = await LicenseManager.syncEntitlement(force: true, customClient: mockClient);
    expect(syncDown.success, isTrue);
    expect(syncDown.apiKeyAccessType, equals('LIMITED'));
    expect(syncDown.apiMonthlyLimit, equals(4));
    expect(syncDown.isUnlimitedApiAccess, isFalse);
    expect(await EntitlementStorage.getAiMonthlyLimit(), equals(4));
    expect(await EntitlementStorage.getAiApiAccessType(), equals('LIMITED'));
  });

  test('3. AiInvoiceService completes all 20 analyses on Unlimited (20/mo) and blocks 21st dynamically', () async {
    const instId = 'inst-ai-20';
    await EntitlementStorage.saveInstallationId(instId);
    final ent = Entitlement(
      customerId: 'CUS-4001',
      customerName: 'Twenty Scan Pharmacy',
      accountType: 'PAID',
      planType: 'PERMANENTLY_PAID',
      isPermanent: true,
      status: 'ACTIVE',
      apiKeyAccessType: 'UNLIMITED',
      apiMonthlyLimit: 20,
      isUnlimitedApiAccess: true,
      installationId: instId,
      entitlementId: 'ent-4001',
      issuedAt: '2026-11-26T08:00:00.000Z',
      appName: ActivationConfig.appName,
      signature: 'sig-20',
    );
    await EntitlementStorage.saveEntitlement(entitlement: ent, token: 'tok-20');
    await ActivationService.saveActivationState(
      ActivationRecord(
        state: ActivationState.activated,
        installationId: instId,
        customerId: 'CUS-4001',
        activatedAt: '2026-11-26T08:00:00.000Z',
      ),
      db,
    );
    await db.setKeyValue('app_installation_id', instId);

    int serverUsed = 0;
    AiInvoiceService.httpClientFactory = () => MockClient((req) async {
          if (req.url.path.endsWith('/invoice-quota')) {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final action = body['action'];
            if (action == 'reserve') {
              if (serverUsed >= 20) {
                return http.Response(
                  jsonEncode({
                    'success': false,
                    'code': 'AI_MONTHLY_LIMIT_REACHED',
                    'quota': {
                      'accessType': 'UNLIMITED',
                      'apiKeyAccessType': 'UNLIMITED',
                      'isUnlimited': true,
                      'limit': 20,
                      'monthlyLimit': 20,
                      'used': serverUsed,
                      'remaining': 0,
                      'monthKey': '2026-11',
                      'resetAtDisplay': '1 Dec 2026, 00:00 IST',
                    },
                  }),
                  429,
                );
              }
              return http.Response(
                jsonEncode({
                  'success': true,
                  'reservationId': 'res-$serverUsed',
                  'quota': {
                    'accessType': 'UNLIMITED',
                    'apiKeyAccessType': 'UNLIMITED',
                    'isUnlimited': true,
                    'limit': 20,
                    'monthlyLimit': 20,
                    'used': serverUsed,
                    'remaining': 20 - serverUsed,
                    'monthKey': '2026-11',
                    'resetAtDisplay': '1 Dec 2026, 00:00 IST',
                  },
                }),
                200,
              );
            }
            if (action == 'commit') {
              serverUsed += 1;
              return http.Response(
                jsonEncode({
                  'success': true,
                  'quota': {
                    'accessType': 'UNLIMITED',
                    'apiKeyAccessType': 'UNLIMITED',
                    'isUnlimited': true,
                    'limit': 20,
                    'monthlyLimit': 20,
                    'used': serverUsed,
                    'remaining': 20 - serverUsed,
                    'monthKey': '2026-11',
                    'resetAtDisplay': '1 Dec 2026, 00:00 IST',
                  },
                }),
                200,
              );
            }
          }
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {
                        'text': jsonEncode({
                          'supplierName': 'Metro Distributors',
                          'invoiceNumber': 'INV-$serverUsed',
                          'items': [
                            {
                              'medicineName': 'Dolo 650',
                              'quantity': 1,
                              'quantityType': 'sheets',
                              'purchaseRate': 20.0,
                              'rateType': 'per_sheet',
                              'confidence': 'high',
                            }
                          ],
                        }),
                      }
                    ],
                  },
                }
              ],
            }),
            200,
          );
        });

    var fakeNow = DateTime(2026, 11, 26, 10, 0);
    AiInvoiceService.nowProvider = () => fakeNow;

    for (var i = 1; i <= 20; i++) {
      // Advance 2 minutes every 4 calls to respect 5 req/min anti-burst guard naturally
      fakeNow = fakeNow.add(const Duration(seconds: 25));
      final res = await AiInvoiceService.analyzeInvoiceBytes(
        db: db,
        bytes: _fakePdfBytes(i),
        fileName: 'inv_$i.pdf',
        allowDuplicateResubmit: true,
      );
      expect(res.quota.limit, equals(20));
      expect(res.quota.used, equals(i));
      expect(res.quota.remaining, equals(20 - i));
    }

    // 21st request must be blocked with dynamic 20 message
    fakeNow = fakeNow.add(const Duration(minutes: 2));
    try {
      await AiInvoiceService.analyzeInvoiceBytes(
        db: db,
        bytes: _fakePdfBytes(21),
        fileName: 'inv_21.pdf',
        allowDuplicateResubmit: true,
      );
      fail('Expected AI_MONTHLY_LIMIT_REACHED on 21st request');
    } on AiInvoiceException catch (e) {
      expect(e.code, equals('AI_MONTHLY_LIMIT_REACHED'));
      expect(e.message, contains('20/20'));
      expect(e.message, contains('20 monthly AI invoice analyses'));
    }
  });
}
