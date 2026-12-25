import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_pro/core/config/activation_config.dart';
import 'package:pharmacy_pro/core/config/ai_secrets.g.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/models/activation_models.dart';
import 'package:pharmacy_pro/core/models/receipt_extracted_item.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/core/services/activation_service.dart';
import 'package:pharmacy_pro/core/services/ai_invoice_service.dart';
import 'package:pharmacy_pro/core/services/entitlement_storage.dart';
import 'package:pharmacy_pro/core/services/pending_ai_invoice_session_store.dart';
import 'package:pharmacy_pro/core/services/smart_medicine_matcher.dart';
import 'package:pharmacy_pro/features/purchases/receipt_review_screen.dart';
import 'package:pharmacy_pro/features/purchases/widgets/ai_invoice_upload_sheet.dart';
import 'package:pharmacy_pro/features/purchases/widgets/purchase_method_dialog.dart';

Uint8List _fakePdfBytes() {
  return Uint8List.fromList(utf8.encode('%PDF-1.4\n1 0 obj\n<<>>\nendobj\n'));
}

Uint8List _fakePngBytes() {
  return Uint8List.fromList(<int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01,
  ]);
}

Future<void> _seedActiveEntitlement(AppDatabase db, {String customerId = 'CUST-AI-01'}) async {
  const instId = 'inst-ai-test-001';
  await EntitlementStorage.saveInstallationId(instId);
  final entitlement = Entitlement(
    customerId: customerId,
    customerName: 'Test Pharmacy',
    accountType: 'PAID',
    planType: 'PERMANENTLY_PAID',
    isPermanent: true,
    status: 'ACTIVE',
    installationId: instId,
    entitlementId: 'ent-ai-001',
    issuedAt: DateTime.now().toUtc().toIso8601String(),
    appName: ActivationConfig.appName,
    signature: 'test-sig',
  );
  await EntitlementStorage.saveEntitlement(
    entitlement: entitlement,
    token: 'tok-ai-test-001',
  );
  await ActivationService.saveActivationState(
    ActivationRecord(
      state: ActivationState.activated,
      installationId: instId,
      customerId: customerId,
      activatedAt: DateTime.now().toUtc().toIso8601String(),
    ),
    db,
  );
  await db.setKeyValue('app_installation_id', instId);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() async {
    EntitlementStorage.clearMemoryCache();
    await EntitlementStorage.deleteFallbackFilesForTesting();
    await EntitlementStorage.clearEntitlement();
    AiInvoiceService.resetGuardsForTesting();
    AiSecrets.testApiKeyOverride = null;
    AiSecrets.testModelOverride = null;
    AiInvoiceService.connectivityChecker = () async => true;
    AiInvoiceService.httpClientFactory = null;
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    AiInvoiceService.connectivityChecker = null;
    AiInvoiceService.httpClientFactory = null;
    AiSecrets.testApiKeyOverride = null;
    AiSecrets.testModelOverride = null;
    await db.close();
  });

  group('1. Gemini 3.8 Configuration & Key Obfuscation', () {
    test('Uses gemini-3.8-flash and obfuscates key in generated secrets file', () {
      expect(AiSecrets.resolveModelId(), equals('gemini-3.8-flash'));
      expect(AiSecrets.resolveModelId(), isNot(equals('gemini-2.5-flash')));

      final resolvedKey = AiSecrets.resolveApiKey();
      expect(resolvedKey, isNotEmpty);

      final genSource = File('lib/core/config/ai_secrets.g.dart').readAsStringSync();
      expect(genSource.contains(resolvedKey), isFalse,
          reason: 'Plaintext Gemini API key must not appear in generated Dart file');
    });
  });

  group('2. Offline-First & Auth / File / Abuse Guards', () {
    test('Blocks unauthenticated users from AI invoice analysis', () async {
      await expectLater(
        () => AiInvoiceService.analyzeInvoiceBytes(
          db: db,
          bytes: _fakePdfBytes(),
          fileName: 'inv.pdf',
        ),
        throwsA(
          isA<AiInvoiceException>().having(
            (e) => e.code,
            'code',
            'AUTHENTICATION_REQUIRED',
          ),
        ),
      );
    });

    test('Offline check prevents sending invoice request and marks isOffline', () async {
      await _seedActiveEntitlement(db);
      AiInvoiceService.connectivityChecker = () async => false;

      var httpCalled = false;
      AiInvoiceService.httpClientFactory = () => MockClient((req) async {
            httpCalled = true;
            return http.Response('{}', 200);
          });

      await expectLater(
        () => AiInvoiceService.analyzeInvoiceBytes(
          db: db,
          bytes: _fakePdfBytes(),
          fileName: 'inv.pdf',
        ),
        throwsA(
          isA<AiInvoiceException>()
              .having((e) => e.isOffline, 'isOffline', isTrue)
              .having((e) => e.code, 'code', 'OFFLINE'),
        ),
      );
      expect(httpCalled, isFalse);
    });

    test('Validates file format, size, and magic bytes before network call', () async {
      // Mismatched extension vs content
      expect(
        () => AiInvoiceService.validateInvoiceBytes(
          bytes: _fakePngBytes(),
          fileName: 'fake.pdf',
        ),
        throwsA(
          isA<AiInvoiceException>().having(
            (e) => e.code,
            'code',
            'FILE_SIGNATURE_MISMATCH',
          ),
        ),
      );

      // Unsupported extension
      expect(
        () => AiInvoiceService.validateInvoiceBytes(
          bytes: _fakePdfBytes(),
          fileName: 'script.exe',
        ),
        throwsA(
          isA<AiInvoiceException>().having(
            (e) => e.code,
            'code',
            'UNSUPPORTED_FILE_FORMAT',
          ),
        ),
      );

      // Valid PNG passes
      final ok = AiInvoiceService.validateInvoiceBytes(
        bytes: _fakePngBytes(),
        fileName: 'bill.png',
      );
      expect(ok.mimeType, equals('image/png'));
    });

    test('Error messages never expose the embedded Gemini API key', () async {
      await _seedActiveEntitlement(db);
      const fakeSecret = 'AIzaSyFakeTestSecretKeyNeverExpose999';
      AiSecrets.testApiKeyOverride = fakeSecret;

      AiInvoiceService.httpClientFactory = () => MockClient((req) async {
            if (req.url.path.endsWith('/invoice-quota')) {
              return http.Response('Not Found', 404);
            }
            return http.Response(
              '{"error":{"message":"Invalid key $fakeSecret"}}',
              401,
            );
          });

      try {
        await AiInvoiceService.analyzeInvoiceBytes(
          db: db,
          bytes: _fakePdfBytes(),
          fileName: 'inv.pdf',
        );
        fail('Expected AiInvoiceException');
      } on AiInvoiceException catch (e) {
        expect(e.message.contains(fakeSecret), isFalse);
      }
    });
  });

  group('3. Monthly 4-Use Limit, Failed-Analysis Safety & Cross-Device Sync', () {
    test('Enforces 4/month limit, does not charge failures, and hits gemini-3.8-flash', () async {
      await _seedActiveEntitlement(db, customerId: 'CUST-QUOTA-01');
      AiSecrets.testApiKeyOverride = 'test-key-only';

      final calledUrls = <String>[];
      var failNextGemini = true;

      AiInvoiceService.httpClientFactory = () => MockClient((req) async {
            calledUrls.add(req.url.toString());
            if (req.url.path.endsWith('/invoice-quota')) {
              return http.Response('Not Found', 404);
            }
            if (failNextGemini) {
              return http.Response('Internal Server Error', 500);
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
                            'invoiceNumber': 'INV-101',
                            'items': [
                              {
                                'medicineName': 'Dolo 650',
                                'batchNumber': 'DL001',
                                'expiryMonth': 8,
                                'expiryYear': 2027,
                                'quantity': 5,
                                'quantityType': 'sheets',
                                'purchaseRate': 24.5,
                                'rateType': 'per_sheet',
                                'unitsPerSheet': 15,
                                'hsnCode': '30049069',
                                'gstPercent': 12,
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

      // 1. Failed analysis must NOT consume allowance
      await expectLater(
        () => AiInvoiceService.analyzeInvoiceBytes(
          db: db,
          bytes: _fakePdfBytes(),
          fileName: 'fail.pdf',
        ),
        throwsA(isA<AiInvoiceException>()),
      );
      final qAfterFail = await AiInvoiceService.fetchMonthlyQuota(db);
      expect(qAfterFail.used, equals(0));
      expect(qAfterFail.remaining, equals(4));

      // 2. Four successful analyses consume 4/4 and call gemini-3.8-flash
      var fakeNow = DateTime(2026, 11, 23, 10, 0);
      AiInvoiceService.nowProvider = () => fakeNow;
      failNextGemini = false;
      for (var i = 1; i <= 4; i++) {
        fakeNow = fakeNow.add(const Duration(seconds: 20));
        final uniqueBytes = Uint8List.fromList([..._fakePdfBytes(), i]);
        final res = await AiInvoiceService.analyzeInvoiceBytes(
          db: db,
          bytes: uniqueBytes,
          fileName: 'inv_$i.pdf',
          allowDuplicateResubmit: true,
        );
        expect(res.items.length, equals(1));
        expect(res.quota.used, equals(i));
        expect(res.quota.remaining, equals(4 - i));
      }

      expect(
        calledUrls.any((u) => u.contains('models/gemini-3.8-flash:generateContent')),
        isTrue,
      );

      // 3. Advance past 1-minute throttle window and verify 5th attempt is blocked by monthly limit
      fakeNow = fakeNow.add(const Duration(minutes: 2));
      final fifthBytes = Uint8List.fromList([..._fakePdfBytes(), 99]);
      await expectLater(
        () => AiInvoiceService.analyzeInvoiceBytes(
          db: db,
          bytes: fifthBytes,
          fileName: 'inv_5.pdf',
          allowDuplicateResubmit: true,
        ),
        throwsA(
          isA<AiInvoiceException>().having(
            (e) => e.code,
            'code',
            'AI_MONTHLY_LIMIT_REACHED',
          ),
        ),
      );
      AiInvoiceService.nowProvider = () => DateTime.now();
    });

    test('Extracts invoiceNumber & date-only bill date across Indian formats (no clock time) and persists in session store', () async {
      await _seedActiveEntitlement(db);
      AiSecrets.testApiKeyOverride = 'test-key-only';

      // Verify date parser normalizes all formats to midnight DateTime(y, m, d) without extracting clock time
      expect(
        AiInvoiceService.parseInvoiceTimestamp('2026-11-20 15:42'),
        equals(DateTime(2026, 11, 20)),
      );
      expect(
        AiInvoiceService.parseInvoiceTimestamp('24/11/2026 02:35 PM'),
        equals(DateTime(2026, 11, 24)),
      );
      expect(
        AiInvoiceService.parseInvoiceTimestamp('24-11-2026', rawTime: '09:15 AM'),
        equals(DateTime(2026, 11, 24)),
      );
      expect(
        AiInvoiceService.parseInvoiceTimestamp('24 Nov 2026, 18:05'),
        equals(DateTime(2026, 11, 24)),
      );
      expect(
        AiInvoiceService.parseInvoiceTimestamp('15.10.2026'),
        equals(DateTime(2026, 10, 15)),
      );
      expect(AiInvoiceService.parseInvoiceTimestamp('31/02/2026'), isNull);
      expect(AiInvoiceService.parseInvoiceTimestamp('N/A'), isNull);

      String? capturedPrompt;
      AiInvoiceService.httpClientFactory = () => MockClient((req) async {
            if (req.url.path.endsWith('/invoice-quota')) {
              return http.Response('Not Found', 404);
            }
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            capturedPrompt = body['contents'][0]['parts'][0]['text'] as String?;
            return http.Response(
              jsonEncode({
                'candidates': [
                  {
                    'content': {
                      'parts': [
                        {
                          'text': jsonEncode({
                            'supplierName': 'MedPlus Wholesale',
                            'invoiceNumber': 'INV-SUP-2026-884',
                            'invoiceDate': '2026-11-20',
                            'items': [
                              {
                                'medicineName': 'Dolo 650',
                                'batchNumber': 'DL99',
                                'expiryMonth': 10,
                                'expiryYear': 2028,
                                'quantity': 4,
                                'quantityType': 'sheets',
                                'purchaseRate': 25.0,
                                'rateType': 'per_sheet',
                                'unitsPerSheet': 15,
                              },
                            ],
                          }),
                        },
                      ],
                    },
                  },
                ],
              }),
              200,
            );
          });

      final res = await AiInvoiceService.analyzeInvoiceBytes(
        db: db,
        bytes: Uint8List.fromList([..._fakePdfBytes(), 77]),
        fileName: 'bill_timestamp.pdf',
      );
      expect(capturedPrompt, contains('invoiceNumber'));
      expect(capturedPrompt, contains('invoiceDate'));
      expect(capturedPrompt, isNot(contains('invoiceTime')));
      expect(res.invoiceNumber, equals('INV-SUP-2026-884'));
      expect(res.invoiceDateTime, equals(DateTime(2026, 11, 20)));
      expect(res.invoiceDateTime!.hour, equals(0));
      expect(res.invoiceDateTime!.minute, equals(0));

      // Verify PendingAiInvoiceSessionStore persists and restores invoiceNumber + date-only invoiceDate
      final session = PendingAiInvoiceSession(
        sessionId: 'sess_ts_01',
        supplierId: 1,
        supplierName: 'MedPlus Wholesale',
        invoiceNumber: res.invoiceNumber,
        invoiceDate: res.invoiceDateTime,
        createdAt: DateTime(2026, 11, 27, 12, 0),
        updatedAt: DateTime(2026, 11, 27, 12, 0),
        serializedItems: res.items
            .map(PendingAiInvoiceSessionStore.serializeItem)
            .toList(),
      );
      await PendingAiInvoiceSessionStore.upsertSession(db, session);
      final loaded = await PendingAiInvoiceSessionStore.loadSessions(db);
      expect(loaded.single.invoiceNumber, equals('INV-SUP-2026-884'));
      expect(loaded.single.invoiceDate, equals(DateTime(2026, 11, 20)));
    });
  });

  group('4. Medicine Matching (Name Only), New Profile Creation & Batch Rule', () {
    test('Matches only operational medicines by NAME ONLY without conflating dosages', () async {
      // Seed an untouched preloaded General Med profile (should NOT match)
      await db.into(db.medicines).insert(
            MedicinesCompanion.insert(
              name: 'Augmentin 625',
              strength: '625mg',
              company: 'General Med',
              placement: '',
              soldAs: 'sheets',
              unitsPerSheet: const drift.Value(10),
              sellingPrice: 0.0,
              minStockThreshold: 10.0,
              inventoryQuantity: const drift.Value(0.0),
              hasEverBeenStocked: const drift.Value(false),
            ),
          );

      // Seed operational medicine "Dolo 650"
      final dolo650Id = await db.addMedicineWithInitialStock(
        name: 'Dolo 650',
        placement: 'Rack A1',
        soldAs: 'sheets',
        unitsPerSheet: 15,
        sellingPrice: 30.0,
        minStockThreshold: 10.0,
        initialQuantity: 30.0,
        initialBatchNumber: 'DL001',
        initialExpiryDate: DateTime(2027, 6, 30),
      );

      final matcher = SmartMedicineMatcher(db);
      final items = await matcher.matchExtractedItems([
        ReceiptExtractedItem(
          id: '1',
          rawLine: 'DOLO 650 TAB',
          extractedName: 'Dolo 650 Tablets',
          sheets: 4,
          unitsPerSheet: 15,
          batchNumber: 'DL001',
        ),
        ReceiptExtractedItem(
          id: '2',
          rawLine: 'DOLO 500 TAB',
          extractedName: 'Dolo 500',
          sheets: 4,
          unitsPerSheet: 15,
          batchNumber: 'DL500',
        ),
        ReceiptExtractedItem(
          id: '3',
          rawLine: 'AUGMENTIN 625',
          extractedName: 'Augmentin 625',
          sheets: 2,
          unitsPerSheet: 10,
          batchNumber: 'AUG1',
        ),
      ]);

      // Dolo 650 Tab matches operational Dolo 650 + existing batch DL001
      expect(items[0].matchedMedicine?.id, equals(dolo650Id));
      expect(items[0].isExistingBatch, isTrue);
      expect(items[0].category, equals(ScannedResultCategory.matchedWithBatch));

      // Dolo 500 must NOT falsely match Dolo 650
      expect(items[1].matchedMedicine, isNull);
      expect(items[1].category, equals(ScannedResultCategory.unrecognized));

      // Untouched General Med Augmentin 625 is not operational -> unrecognized
      expect(items[2].matchedMedicine, isNull);
      expect(items[2].category, equals(ScannedResultCategory.unrecognized));
    });

    test('Complete name match required: partial suffix mismatch does not auto-match and matched DB UPS overrides slip UPS', () async {
      final telmaId = await db.addMedicineWithInitialStock(
        name: 'Telma',
        placement: 'Rack C1',
        soldAs: 'sheets',
        unitsPerSheet: 10,
        sellingPrice: 12.0,
        minStockThreshold: 5.0,
        initialQuantity: 20.0,
        initialBatchNumber: 'T1',
      );
      final matchedMed = await db.getMedicineById(telmaId);

      final matcher = SmartMedicineMatcher(db);
      final matchedItems = await matcher.matchExtractedItems([
        // Complete name match even when slip reports wrong unitsPerSheet (15 != DB 10)
        ReceiptExtractedItem(
          id: 'exact_1',
          rawLine: 'TELMA TAB',
          extractedName: 'Telma Tablets',
          sheets: 2,
          unitsPerSheet: 15,
          sheetRate: 100.0,
          unitRate: 100.0 / 15,
          batchNumber: 'T2',
        ),
        // Combination suffix variant must NOT falsely match "Telma"
        ReceiptExtractedItem(
          id: 'partial_1',
          rawLine: 'TELMA AM TAB',
          extractedName: 'Telma AM',
          sheets: 2,
          unitsPerSheet: 15,
          sheetRate: 140.0,
          batchNumber: 'TAM1',
        ),
      ]);

      expect(matchedItems[0].matchedMedicine?.id, equals(telmaId));
      expect(matchedItems[0].unitsPerSheet, equals(10));
      expect(matchedItems[0].unitRate, closeTo(10.0, 0.01));
      expect(matchedItems[0].totalUnits, equals(20.0));

      expect(matchedItems[1].matchedMedicine, isNull);
      expect(matchedItems[1].category, equals(ScannedResultCategory.unrecognized));
      expect(matchedItems[1].unitsPerSheet, equals(15));

      // Verify PendingAiInvoiceSessionStore.hydrateItems also enforces DB UPS
      final session = PendingAiInvoiceSession(
        sessionId: 'sess_ups_override',
        supplierId: 1,
        supplierName: 'Test Supplier',
        invoiceNumber: 'INV-UPS',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        serializedItems: [
          {
            'id': 'ser_1',
            'rawLine': 'TELMA',
            'extractedName': 'Telma',
            'sheets': 3,
            'units': 0,
            'unitsPerSheet': 99,
            'sheetRate': 100.0,
            'unitRate': 100.0 / 99,
            'matchedMedicineId': matchedMed!.id,
            'confidence': 'high',
            'confidenceScore': 100.0,
            'category': 'matchedWithBatch',
          },
        ],
      );
      final hydrated = await PendingAiInvoiceSessionStore.hydrateItems(db, session);
      expect(hydrated.single.unitsPerSheet, equals(10));
      expect(hydrated.single.unitRate, closeTo(10.0, 0.01));
      expect(hydrated.single.totalUnits, equals(30.0));
    });

    test('Batch matching adds to same (medicineId, batchNumber) even if expiry differs', () async {
      final medAId = await db.addMedicineWithInitialStock(
        name: 'Pan-D Capsule',
        placement: 'Rack B2',
        soldAs: 'sheets',
        unitsPerSheet: 15,
        sellingPrice: 190.0,
        minStockThreshold: 5.0,
        initialQuantity: 15.0,
        initialBatchNumber: 'SHARED-B1',
        initialExpiryDate: DateTime(2027, 3, 31),
      );
      final medBId = await db.addMedicineWithInitialStock(
        name: 'Azithral 500',
        placement: 'Rack B3',
        soldAs: 'sheets',
        unitsPerSheet: 5,
        sellingPrice: 120.0,
        minStockThreshold: 5.0,
        initialQuantity: 0.0,
      );
      final suppId = await db.into(db.suppliers).insert(
            SuppliersCompanion.insert(
              name: 'Apollo Pharma',
              phone: '9876543210',
              address: 'Hyderabad',
            ),
          );

      await db.recordMultiItemPurchaseTransaction(
        supplierId: suppId,
        invoiceNumber: 'INV-BATCH-TEST',
        items: [
          // Same medicine + same batch, DIFFERENT expiry -> must add to existing batch
          PurchaseItemEntry(
            medicineId: medAId,
            batchNumber: 'SHARED-B1',
            expiryDate: DateTime(2028, 5, 31),
            quantity: 30.0,
            purchasePrice: 10.0,
            totalAmount: 300.0,
          ),
          // Different medicine + same batch number -> must NOT merge with medA
          PurchaseItemEntry(
            medicineId: medBId,
            batchNumber: 'SHARED-B1',
            expiryDate: DateTime(2028, 1, 31),
            quantity: 10.0,
            purchasePrice: 15.0,
            totalAmount: 150.0,
          ),
        ],
        totalAmount: 450.0,
        amountPaid: 450.0,
        amountOwed: 0.0,
      );

      final batchesA = await (db.select(db.batches)
            ..where((b) => b.medicineId.equals(medAId)))
          .get();
      final batchesB = await (db.select(db.batches)
            ..where((b) => b.medicineId.equals(medBId)))
          .get();

      expect(batchesA.length, equals(1));
      expect(batchesA.first.quantity, equals(45.0));
      expect(batchesB.length, equals(1));
      expect(batchesB.first.quantity, equals(10.0));
    });

    testWidgets('Create New Medicine Profile from ReceiptReviewScreen includes Min Stock & preserves invoice data', (tester) async {
      // Pre-warm Drift DB seeder outside fakeAsync before pumping widgets
      await tester.runAsync(() => db.getAllMedicines());

      final supplier = SupplierSummary(
        supplier: Supplier(
          id: 1,
          name: 'MedPlus Wholesale',
          phone: '9988776655',
          address: 'Hyderabad',
          createdAt: DateTime.now(),
        ),
        purchaseCount: 0,
        totalPurchased: 0,
        amountPaid: 0,
        amountOwed: 0,
      );

      final unrecognized = ReceiptExtractedItem(
        id: 'new_1',
        rawLine: 'TELMA 40 TAB',
        extractedName: 'Telma 40',
        sheets: 5,
        unitsPerSheet: 15,
        batchNumber: 'TEL-99',
        expiryDate: DateTime(2027, 11, 30),
        sheetRate: 150.0,
        unitRate: 10.0,
        hsnCode: '30049099',
        gstPercentage: 12.0,
        category: ScannedResultCategory.unrecognized,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            home: ReceiptReviewScreen(
              supplier: supplier,
              initialItems: [unrecognized],
              sourceTitle: 'AI Invoice Analysis',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create New Medicine Profile'));
      await tester.pumpAndSettle();

      // Verify Units Per Sheet prefills extracted pack size (15) cleanly
      final upsFinder = find.byKey(const Key('input_create_med_units_per_sheet'));
      expect(
        tester.widget<TextFormField>(upsFinder).controller?.text,
        equals('15'),
      );
      await tester.ensureVisible(upsFinder);
      await tester.enterText(upsFinder, '15');

      // Verify min stock input exists alongside selling price & HSN/GST
      final minStockFinder = find.byKey(const Key('input_create_med_min_stock'));
      expect(minStockFinder, findsOneWidget);
      await tester.ensureVisible(minStockFinder);
      await tester.enterText(minStockFinder, '15');

      final sheetSellFinder = find.byKey(const Key('input_create_med_sheet_selling'));
      await tester.ensureVisible(sheetSellFinder);
      await tester.enterText(sheetSellFinder, '210');
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const Key('btn_confirm_create_profile'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();

      expect(unrecognized.matchedMedicine, isNotNull);
      expect(unrecognized.matchedMedicine!.name, equals('Telma 40'));
      expect(unrecognized.matchedMedicine!.minStockThreshold, equals(15.0));
      expect(unrecognized.batchNumber, equals('TEL-99'));
      expect(unrecognized.hsnCode, equals('30049099'));
      expect(unrecognized.gstPercentage, equals(12.0));
      expect(unrecognized.sheets, equals(5));
      expect(unrecognized.sheetRate, equals(150.0));
    });

    testWidgets('PurchaseMethodDialog displays Upload Invoice / File option', (tester) async {
      final supplier = SupplierSummary(
        supplier: Supplier(
          id: 1,
          name: 'Sun Distributors',
          phone: '9988776655',
          address: 'Secunderabad',
          createdAt: DateTime.now(),
        ),
        purchaseCount: 0,
        totalPurchased: 0,
        amountPaid: 0,
        amountOwed: 0,
      );

      var uploadTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PurchaseMethodDialog(
              supplier: supplier,
              onEnterManually: () {},
              onUploadInvoice: () => uploadTapped = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Enter Manually'), findsOneWidget);
      expect(find.text('Upload Invoice / File'), findsOneWidget);
      await tester.tap(find.byKey(const Key('btn_purchase_method_upload_invoice')));
      await tester.pumpAndSettle();
      expect(uploadTapped, isTrue);
    });

    testWidgets('AiInvoiceUploadSheet displays remaining quota and select/send controls', (tester) async {
      final supplier = SupplierSummary(
        supplier: Supplier(
          id: 1,
          name: 'Sun Distributors',
          phone: '9988776655',
          address: 'Secunderabad',
          createdAt: DateTime.now(),
        ),
        purchaseCount: 0,
        totalPurchased: 0,
        amountPaid: 0,
        amountOwed: 0,
      );

      const quota = AiInvoiceQuota(
        customerId: 'CUST-1',
        monthKey: '2026-11',
        limit: 4,
        used: 1,
        remaining: 3,
        resetAtDisplay: '1 Dec 2026, 00:00 IST',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 800),
              viewPadding: EdgeInsets.only(bottom: 48),
              padding: EdgeInsets.only(bottom: 48),
            ),
            child: Scaffold(
              body: AiInvoiceUploadSheet(
                supplier: supplier,
                db: db,
                initialQuota: quota,
                onSwitchToManual: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('3 of 4 AI invoice analyses remaining this month'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('btn_ai_select_invoice_file')),
        findsOneWidget,
      );
      final sendBtnFinder = find.byKey(const Key('btn_ai_send_analyze'));
      expect(sendBtnFinder, findsOneWidget);

      // Verify Send / Analyze button sits cleanly above the 48px Android nav bar
      final sendRect = tester.getRect(sendBtnFinder);
      expect(sendRect.bottom, lessThanOrEqualTo(800 - 48 - 16));
    });

    testWidgets('ReceiptReviewScreen shows sheet rate only when unmatched, and both sheet & unit rates when matched with unitsPerSheet', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final supplier = SupplierSummary(
        supplier: Supplier(
          id: 1,
          name: 'Apollo Wholesale',
          phone: '9988776655',
          address: 'Hyderabad',
          createdAt: DateTime.now(),
        ),
        purchaseCount: 0,
        totalPurchased: 0,
        amountPaid: 0,
        amountOwed: 0,
      );

      final matchedSheetMed = Medicine(
        id: 10,
        name: 'Dolo 650',
        strength: '650 mg',
        company: 'Micro Labs',
        placement: 'Rack A',
        soldAs: 'sheets',
        unitsPerSheet: 15,
        sellingPrice: 3.0,
        minStockThreshold: 10.0,
        inventoryQuantity: 15.0,
        isDeleted: false,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: true,
        discountPercent: 0.0,
        isPrescriptionRequired: false,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final unmatchedItem = ReceiptExtractedItem(
        id: 'unmatched_1',
        rawLine: 'NEW MED',
        extractedName: 'Unknown Brand',
        sheets: 4,
        unitsPerSheet: 0,
        batchNumber: 'UB01',
        sheetRate: 120.0,
        category: ScannedResultCategory.unrecognized,
      );

      final matchedItem = ReceiptExtractedItem(
        id: 'matched_1',
        rawLine: 'DOLO 650',
        extractedName: 'Dolo 650',
        sheets: 2,
        unitsPerSheet: 15,
        batchNumber: 'DL001',
        sheetRate: 30.0,
        unitRate: 2.0,
        matchedMedicine: matchedSheetMed,
        confidence: MatchConfidence.high,
        category: ScannedResultCategory.matchedWithBatch,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            home: ReceiptReviewScreen(
              supplier: supplier,
              initialItems: [unmatchedItem, matchedItem],
              sourceTitle: 'AI Invoice Analysis',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Unmatched item: ONLY sheet rate field shown
      expect(
        find.byKey(const Key('input_review_sheet_rate_unmatched_1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('input_review_unit_rate_unmatched_1')),
        findsNothing,
      );

      // Matched sheet item with unitsPerSheet: BOTH sheet & unit rate fields shown & synced
      final matchedSheetField = find.byKey(const Key('input_review_sheet_rate_matched_1'));
      final matchedUnitField = find.byKey(const Key('input_review_unit_rate_matched_1'));
      expect(matchedSheetField, findsOneWidget);
      expect(matchedUnitField, findsOneWidget);

      await tester.ensureVisible(matchedUnitField);
      await tester.enterText(matchedUnitField, '3.00');
      await tester.pumpAndSettle();
      expect(matchedItem.unitRate, closeTo(3.0, 0.01));
      expect(matchedItem.sheetRate, closeTo(45.0, 0.01));
    });

    testWidgets('Creating new medicine profile as Single Units uses individual unit purchase & selling price', (tester) async {
      await tester.runAsync(() => db.getAllMedicines());

      final supplier = SupplierSummary(
        supplier: Supplier(
          id: 1,
          name: 'MedPlus Wholesale',
          phone: '9988776655',
          address: 'Hyderabad',
          createdAt: DateTime.now(),
        ),
        purchaseCount: 0,
        totalPurchased: 0,
        amountPaid: 0,
        amountOwed: 0,
      );

      final individualItem = ReceiptExtractedItem(
        id: 'indiv_1',
        rawLine: 'BENADRYL SYRUP 100ML',
        extractedName: 'Benadryl Syrup 100ml',
        sheets: 0,
        units: 6,
        unitsPerSheet: 0,
        batchNumber: 'BN100',
        expiryDate: DateTime(2027, 10, 31),
        unitRate: 85.0,
        sheetRate: 0.0,
        category: ScannedResultCategory.unrecognized,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            home: ReceiptReviewScreen(
              supplier: supplier,
              initialItems: [individualItem],
              sourceTitle: 'AI Invoice Analysis',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create New Medicine Profile'));
      await tester.pumpAndSettle();

      // Switch/ensure Single Units
      await tester.tap(find.byKey(const Key('chip_create_med_sold_as_units')));
      await tester.pumpAndSettle();

      expect(find.text('Purchase Rate Per Unit (₹) *'), findsOneWidget);
      expect(find.text('Unit Selling Price (₹) *'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('input_create_med_rate_per_sheet')),
        '92.50',
      );
      await tester.enterText(
        find.byKey(const Key('input_create_med_unit_selling_only')),
        '135.00',
      );
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const Key('btn_confirm_create_profile'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();

      expect(individualItem.matchedMedicine, isNotNull);
      expect(individualItem.matchedMedicine!.soldAs, equals('units'));
      expect(individualItem.matchedMedicine!.sellingPrice, closeTo(135.0, 0.01));
      expect(individualItem.unitRate, closeTo(92.5, 0.01));
      expect(individualItem.sheetRate, equals(0.0));
      expect(individualItem.units, equals(6));
      expect(individualItem.sheets, equals(0));
      expect(
        find.byKey(const Key('input_review_unit_rate_indiv_1')),
        findsOneWidget,
      );
    });
  });

  group('5. Large 40+ Medicine Invoices, Files API (>4MB) & HSN/GST Profile Sync', () {
    test('Extracts 55+ medicine invoice with compact schema, 65536 maxOutputTokens, and HSN/GST parsing', () async {
      await _seedActiveEntitlement(db, customerId: 'CUST-BIG-INV');
      AiSecrets.testApiKeyOverride = 'test-key-only';

      Map<String, dynamic>? capturedRequestBody;
      final compactItems = List.generate(55, (idx) {
        final i = idx + 1;
        return {
          'n': 'Medicine Brand $i 500mg',
          'b': 'B${i.toString().padLeft(4, '0')}',
          'em': 8,
          'ey': 2028,
          'q': 5,
          'qt': 'sheets',
          'r': 45.0 + i,
          'rt': 'per_sheet',
          'ups': 10,
          'hsn': '300490${(i % 90 + 10)}',
          'gst': i.isEven ? '12%' : 5,
        };
      });

      AiInvoiceService.httpClientFactory = () => MockClient((req) async {
            if (req.url.path.endsWith('/invoice-quota')) {
              return http.Response('Not Found', 404);
            }
            capturedRequestBody = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'candidates': [
                  {
                    'finishReason': 'STOP',
                    'content': {
                      'parts': [
                        {
                          'text': jsonEncode({
                            'supplierName': 'Mega Pharma Distributors',
                            'invoiceNumber': 'MEGA-55',
                            'items': compactItems,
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

      final res = await AiInvoiceService.analyzeInvoiceBytes(
        db: db,
        bytes: _fakePdfBytes(),
        fileName: 'big_55_items.pdf',
      );

      expect(res.items.length, equals(55));
      expect(res.items.first.extractedName, equals('Medicine Brand 1 500mg'));
      expect(res.items.first.hsnCode, equals('30049011'));
      expect(res.items.first.gstPercentage, equals(5.0));
      expect(res.items[1].hsnCode, equals('30049012'));
      expect(res.items[1].gstPercentage, equals(12.0));
      expect(res.items.last.extractedName, equals('Medicine Brand 55 500mg'));

      final genCfg =
          capturedRequestBody?['generationConfig'] as Map<String, dynamic>?;
      expect(genCfg?['maxOutputTokens'], equals(65536));
      expect(
        AiInvoiceService.geminiRequestTimeout.inSeconds,
        greaterThanOrEqualTo(180),
      );
    });

    test('Uses Gemini Files API upload -> fileData -> DELETE for large files > 4 MB (<= 15 MB)', () async {
      await _seedActiveEntitlement(db, customerId: 'CUST-FILES-API');
      AiSecrets.testApiKeyOverride = 'test-key-only';

      // Create a valid 5 MB PDF (exceeds 4 MB inline threshold, below 15 MB limit)
      final bigPdf = Uint8List(5 * 1024 * 1024);
      final header = utf8.encode('%PDF-1.4\n');
      bigPdf.setRange(0, header.length, header);

      var uploadCalled = false;
      var generateUsedFileData = false;
      var deleteCalled = false;

      AiInvoiceService.httpClientFactory = () => MockClient((req) async {
            if (req.url.path.endsWith('/invoice-quota')) {
              return http.Response('Not Found', 404);
            }
            if (req.method == 'POST' && req.url.path.contains('/upload/v1beta/files')) {
              uploadCalled = true;
              expect(req.bodyBytes.length, equals(bigPdf.length));
              return http.Response(
                jsonEncode({
                  'file': {
                    'name': 'files/testlargepdf123',
                    'uri': 'https://generativelanguage.googleapis.com/v1beta/files/testlargepdf123',
                    'mimeType': 'application/pdf',
                    'state': 'ACTIVE',
                  },
                }),
                200,
              );
            }
            if (req.method == 'POST' && req.url.path.contains(':generateContent')) {
              final body = jsonDecode(req.body) as Map<String, dynamic>;
              final parts =
                  ((body['contents'] as List).first as Map)['parts'] as List;
              final media = parts[1] as Map<String, dynamic>;
              generateUsedFileData = media.containsKey('fileData') &&
                  !media.containsKey('inlineData') &&
                  media['fileData']['fileUri'] ==
                      'https://generativelanguage.googleapis.com/v1beta/files/testlargepdf123';
              return http.Response(
                jsonEncode({
                  'candidates': [
                    {
                      'finishReason': 'STOP',
                      'content': {
                        'parts': [
                          {
                            'text': jsonEncode({
                              'items': [
                                {
                                  'n': 'Augmentin 625 Duo',
                                  'b': 'AUG99',
                                  'em': 11,
                                  'ey': 2028,
                                  'q': 10,
                                  'qt': 'sheets',
                                  'r': 142.0,
                                  'rt': 'per_sheet',
                                  'ups': 10,
                                  'hsn': '30041030',
                                  'gst': 12,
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
            }
            if (req.method == 'DELETE' &&
                req.url.path.endsWith('/v1beta/files/testlargepdf123')) {
              deleteCalled = true;
              return http.Response('{}', 200);
            }
            return http.Response('Unexpected ${req.method} ${req.url}', 500);
          });

      final res = await AiInvoiceService.analyzeInvoiceBytes(
        db: db,
        bytes: bigPdf,
        fileName: 'large_supplier_bill.pdf',
      );

      expect(uploadCalled, isTrue);
      expect(generateUsedFileData, isTrue);
      expect(deleteCalled, isTrue);
      expect(res.items.length, equals(1));
      expect(res.items.first.hsnCode, equals('30041030'));
      expect(res.items.first.gstPercentage, equals(12.0));
    });

    test('Salvages all complete medicine items if JSON output is ever truncated mid-array', () {
      final completePart = List.generate(
        45,
        (i) =>
            '{"n":"Med ${i + 1}","b":"B${i + 1}","em":9,"ey":2028,"q":2,"qt":"sheets","r":50,"rt":"per_sheet","ups":10,"hsn":"30049069","gst":12}',
      ).join(',');
      final truncatedJson =
          '{"supplierName":"Sri Balaji Pharma","items":[$completePart,{"n":"Med 46","b":"B4';

      final salvaged = AiInvoiceService.parseOrSalvageStructuredJson(truncatedJson);
      expect(salvaged, isNotNull);
      expect(salvaged!['supplierName'], equals('Sri Balaji Pharma'));
      final items = salvaged['items'] as List;
      expect(items.length, equals(45));
      expect((items.last as Map)['n'], equals('Med 45'));
    });

    test('Confirming purchase updates HSN and GST on matched existing medicines while preserving when absent', () async {
      final medEmptyTaxId = await db.addMedicineWithInitialStock(
        name: 'Dolo 650',
        placement: 'Rack A1',
        soldAs: 'sheets',
        unitsPerSheet: 15,
        sellingPrice: 2.5,
        minStockThreshold: 10.0,
        initialQuantity: 15.0,
      );
      final medOldTaxId = await db.addMedicineWithInitialStock(
        name: 'Azithral 500',
        placement: 'Rack A2',
        soldAs: 'sheets',
        unitsPerSheet: 5,
        sellingPrice: 24.0,
        minStockThreshold: 10.0,
        initialQuantity: 10.0,
        hsnCode: '30041000',
        gstPercentage: 5.0,
      );
      final medKeepTaxId = await db.addMedicineWithInitialStock(
        name: 'Crocin Advance',
        placement: 'Rack A3',
        soldAs: 'sheets',
        unitsPerSheet: 15,
        sellingPrice: 2.0,
        minStockThreshold: 10.0,
        initialQuantity: 15.0,
        hsnCode: '30042000',
        gstPercentage: 5.0,
      );

      final suppId = await db.into(db.suppliers).insert(
            SuppliersCompanion.insert(
              name: 'Apollo Distributors',
              phone: '9876543210',
              address: 'Hyderabad',
            ),
          );

      await db.recordMultiItemPurchaseTransaction(
        supplierId: suppId,
        invoiceNumber: 'INV-HSN-GST-01',
        items: [
          PurchaseItemEntry(
            medicineId: medEmptyTaxId,
            batchNumber: 'DL100',
            expiryDate: DateTime(2028, 6, 30),
            quantity: 30.0,
            purchasePrice: 1.8,
            totalAmount: 54.0,
            hsnCode: '30049069',
            gstPercentage: 12.0,
          ),
          PurchaseItemEntry(
            medicineId: medOldTaxId,
            batchNumber: 'AZ200',
            expiryDate: DateTime(2028, 8, 31),
            quantity: 25.0,
            purchasePrice: 18.0,
            totalAmount: 450.0,
            hsnCode: '30049099',
            gstPercentage: 18.0,
          ),
          PurchaseItemEntry(
            medicineId: medKeepTaxId,
            batchNumber: 'CR300',
            expiryDate: DateTime(2028, 9, 30),
            quantity: 15.0,
            purchasePrice: 1.2,
            totalAmount: 18.0,
          ),
        ],
        totalAmount: 522.0,
        amountPaid: 522.0,
        amountOwed: 0.0,
      );

      final updatedEmpty = await db.getMedicineById(medEmptyTaxId);
      expect(updatedEmpty!.hsnCode, equals('30049069'));
      expect(updatedEmpty.gstPercentage, equals(12.0));

      final updatedOld = await db.getMedicineById(medOldTaxId);
      expect(updatedOld!.hsnCode, equals('30049099'));
      expect(updatedOld.gstPercentage, equals(18.0));

      final kept = await db.getMedicineById(medKeepTaxId);
      expect(kept!.hsnCode, equals('30042000'));
      expect(kept.gstPercentage, equals(5.0));
    });

    testWidgets('ReceiptReviewScreen displays extracted HSN/GST and creates profile with HSN/GST even over preloaded catalogue row', (tester) async {
      await tester.runAsync(() => db.getAllMedicines());

      // Seed an untouched preloaded General Med row with null HSN/GST
      await db.into(db.medicines).insert(
            MedicinesCompanion.insert(
              name: 'Pan-D Capsule',
              strength: '',
              company: 'General Med',
              placement: '',
              soldAs: 'sheets',
              unitsPerSheet: const drift.Value(15),
              sellingPrice: 0.0,
              minStockThreshold: 10.0,
              inventoryQuantity: const drift.Value(0.0),
              hasEverBeenStocked: const drift.Value(false),
            ),
          );

      final supplier = SupplierSummary(
        supplier: Supplier(
          id: 1,
          name: 'MedPlus Wholesale',
          phone: '9988776655',
          address: 'Hyderabad',
          createdAt: DateTime.now(),
        ),
        purchaseCount: 0,
        totalPurchased: 0,
        amountPaid: 0,
        amountOwed: 0,
      );

      final extractedItem = ReceiptExtractedItem(
        id: 'pand_1',
        rawLine: 'Pan-D Capsule',
        extractedName: 'Pan-D Capsule',
        sheets: 4,
        unitsPerSheet: 15,
        batchNumber: 'PD88',
        expiryDate: DateTime(2028, 10, 31),
        sheetRate: 140.0,
        unitRate: 140.0 / 15,
        hsnCode: '30049039',
        gstPercentage: 12.0,
        category: ScannedResultCategory.unrecognized,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            home: ReceiptReviewScreen(
              supplier: supplier,
              initialItems: [extractedItem],
              sourceTitle: 'AI Invoice Analysis',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // HSN & GST badges visible on review card
      expect(find.byKey(const Key('chip_review_hsn_pand_1')), findsOneWidget);
      expect(find.byKey(const Key('chip_review_gst_pand_1')), findsOneWidget);
      expect(find.text('HSN: 30049039'), findsOneWidget);
      expect(find.text('GST: 12%'), findsOneWidget);

      await tester.tap(find.text('Create New Medicine Profile'));
      await tester.pumpAndSettle();

      // Verify HSN & GST prefilled from report
      final hsnEditable = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const Key('input_create_med_hsn')),
          matching: find.byType(EditableText),
        ),
      );
      expect(hsnEditable.controller.text, equals('30049039'));

      final gstEditable = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const Key('input_create_med_gst')),
          matching: find.byType(EditableText),
        ),
      );
      expect(gstEditable.controller.text, equals('12'));

      final upsFinder = find.byKey(const Key('input_create_med_units_per_sheet'));
      expect(
        tester.widget<TextFormField>(upsFinder).controller?.text,
        equals('15'),
      );
      await tester.ensureVisible(upsFinder);
      await tester.enterText(upsFinder, '15');

      final sheetSellFinder = find.byKey(const Key('input_create_med_sheet_selling'));
      await tester.ensureVisible(sheetSellFinder);
      await tester.enterText(sheetSellFinder, '195');
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const Key('btn_confirm_create_profile'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();

      expect(extractedItem.matchedMedicine, isNotNull);
      final persisted = await tester.runAsync(
        () => db.getMedicineById(extractedItem.matchedMedicine!.id),
      );
      expect(persisted, isNotNull);
      expect(persisted!.hsnCode, equals('30049039'));
      expect(persisted.gstPercentage, equals(12.0));
      expect(persisted.sellingPrice, closeTo(195.0 / 15.0, 0.01));
    });
  });
}
