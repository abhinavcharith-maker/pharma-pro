import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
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
import 'package:pharmacy_pro/features/purchases/receipt_review_screen.dart';

Future<void> _seedEntitlement(AppDatabase db) async {
  const instId = 'inst-slip-pack-001';
  await EntitlementStorage.saveInstallationId(instId);
  final ent = Entitlement(
    customerId: 'CUST-SLIP-01',
    customerName: 'Aliya Generic Medical Store',
    accountType: 'PAID',
    planType: 'PERMANENTLY_PAID',
    isPermanent: true,
    status: 'ACTIVE',
    installationId: instId,
    entitlementId: 'ent-slip-001',
    issuedAt: DateTime.now().toUtc().toIso8601String(),
    appName: ActivationConfig.appName,
    signature: 'sig-slip-01',
  );
  await EntitlementStorage.saveEntitlement(
    entitlement: ent,
    token: 'tok-slip-001',
  );
  await ActivationService.saveActivationState(
    ActivationRecord(
      state: ActivationState.activated,
      installationId: instId,
      customerId: 'CUST-SLIP-01',
      activatedAt: DateTime.now().toUtc().toIso8601String(),
    ),
    db,
  );
  await db.setKeyValue('app_installation_id', instId);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;

  setUp(() async {
    EntitlementStorage.clearMemoryCache();
    await EntitlementStorage.deleteFallbackFilesForTesting();
    await EntitlementStorage.clearEntitlement();
    AiInvoiceService.resetGuardsForTesting();
    AiSecrets.testApiKeyOverride = 'test-key-slip-only';
    AiInvoiceService.connectivityChecker = () async => true;
    AiInvoiceService.httpClientFactory = null;
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    AiInvoiceService.connectivityChecker = null;
    AiInvoiceService.httpClientFactory = null;
    AiSecrets.testApiKeyOverride = null;
    await db.close();
  });

  group('Slip PACK, MRP, FREE Extraction & Transfer Auto-Create Workflow', () {
    test(
      'AI extraction classifies 1X10/1X15/1X30/10S as sheets, GM/ML/CM/XXL/200M/1X1 as individual, extracts MRP or 0, and adds FREE quantity to stock while billing paid qty only',
      () async {
        await _seedEntitlement(db);
        AiInvoiceService.httpClientFactory = () => MockClient((req) async {
          if (req.url.toString().contains('invoice-quota')) {
            return http.Response(
              jsonEncode({
                'allowed': true,
                'remaining': 5,
                'usedCount': 0,
                'monthlyLimit': 5,
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {
                        'text': jsonEncode({
                          'supplierName':
                              'SRI PHANISAI MEDICAL & SURGICAL AGENCIES',
                          'invoiceNumber': 'PM08850/2026-2027',
                          'items': [
                            {
                              'n': 'VOLNAPAR GEL',
                              'pk': '30GM',
                              'b': '072601',
                              'em': 6,
                              'ey': 2028,
                              'q': 20,
                              'free': null,
                              'qt': 'sheets', // intentionally wrong from AI -> classifyPack corrects to units!
                              'r': 18.00,
                              'mrp': 136.00,
                              'rt': 'per_unit',
                              'ups': 30,
                              'hsn': '30049099',
                              'gst': 5,
                            },
                            {
                              'n': 'MOOV OINT',
                              'pk': '5GMS',
                              'b': 'A2330',
                              'em': 8,
                              'ey': 2028,
                              'q': 16,
                              'qt': 'units',
                              'r': 12.47,
                              'mrp': 15.00,
                              'rt': 'per_unit',
                              'ups': null,
                              'hsn': '30049011',
                              'gst': 5,
                            },
                            {
                              'n': 'SARIDON TAB',
                              'pk': '1X10',
                              'b': 'MH0726',
                              'em': 5,
                              'ey': 2029,
                              'q': 21,
                              'free': 1,
                              'qt': 'sheets',
                              'r': 41.90,
                              'mrp': 55.00,
                              'rt': 'per_sheet',
                              'ups': 10,
                              'hsn': '30049061',
                              'gst': 5,
                            },
                            {
                              'n': 'ASTBION FORTE TAB',
                              'pk': '1X30',
                              'b': 'NPT-2043',
                              'em': 6,
                              'ey': 2028,
                              'q': 25,
                              'qt': 'sheets',
                              'r': 15.00,
                              'mrp': 62.00,
                              'rt': 'per_sheet',
                              'ups': 30,
                              'hsn': '21069099',
                              'gst': 5,
                            },
                            {
                              'n': 'DOLO 650MG TAB',
                              'pk': '1X15',
                              'b': 'DOBS4554',
                              'em': 7,
                              'ey': 2030,
                              'q': 54,
                              'free': 10,
                              'qt': 'sheets',
                              'r': 24.59,
                              'mrp': 32.28,
                              'rt': 'per_sheet',
                              'ups': 15,
                              'hsn': '30049061',
                              'gst': 5,
                            },
                            {
                              'n': 'POTADOC MB6 ORAL SOL',
                              'pk': '200M',
                              'b': 'LML-26592',
                              'em': 1,
                              'ey': 2028,
                              'q': 2,
                              'qt': 'units',
                              'r': 75.00,
                              'mrp': 225.00,
                              'rt': 'per_unit',
                              'ups': null,
                              'hsn': '30049099',
                              'gst': 5,
                            },
                            {
                              'n': 'ZALIM LOTION',
                              'pk': '10ML',
                              'b': 'A1176',
                              'em': 8,
                              'ey': 2029,
                              'q': 5,
                              'qt': 'units',
                              'r': 33.50,
                              'mrp': 40.00,
                              'rt': 'per_unit',
                              'ups': null,
                              'hsn': '300390',
                              'gst': 5,
                            },
                            {
                              'n': 'C-ACEC TAB',
                              'pk': '10S',
                              'b': 'ACE2601B',
                              'em': 4,
                              'ey': 2028,
                              'q': 20,
                              'qt': 'sheets',
                              'r': 6.50,
                              'mrp': 35.00,
                              'rt': 'per_sheet',
                              'ups': 10,
                              'hsn': '30049069',
                              'gst': 5,
                            },
                            {
                              'n': 'COTTON ROLLS-25GM',
                              'pk': '1X25',
                              'b': '1800',
                              'em': 9,
                              'ey': 2028,
                              'q': 32,
                              'qt': 'sheets',
                              'r': 12.99,
                              'mrp': 33.00,
                              'rt': 'per_unit',
                              'ups': 25,
                              'hsn': '56012110',
                              'gst': 5,
                            },
                            {
                              'n': 'A VITA Z TAB',
                              'pk': '1X15',
                              'b': 'SHC-10624',
                              'em': 7,
                              'ey': 2028,
                              'q': 20,
                              'qt': 'sheets',
                              'r': 18.00,
                              'mrp': 0.00,
                              'rt': 'per_sheet',
                              'ups': 15,
                              'hsn': '21069099',
                              'gst': 5,
                            },
                            {
                              'n': 'ADULT DIPERS (PANTS)X',
                              'pk': 'XXL',
                              'b': '-',
                              'q': 2,
                              'qt': 'units',
                              'r': 345.00,
                              'mrp': 645.00,
                              'rt': 'per_unit',
                              'ups': null,
                              'hsn': '96190040',
                              'gst': 5,
                            },
                            {
                              'n': 'UNSPECIFIED TAB',
                              'pk': null,
                              'b': 'U100',
                              'q': 10,
                              'qt': 'sheets',
                              'r': 20.00,
                              'mrp': null,
                              'rt': 'per_sheet',
                              'ups': null,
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

        final paddedPdf = Uint8List.fromList(
          utf8.encode(
            '%PDF-1.4\n1 0 obj\n<< /Length 20 >>\nstream\ninvoice\nendstream\nendobj\n${' ' * 200}',
          ),
        );
        final res = await AiInvoiceService.analyzeInvoiceBytes(
          db: db,
          bytes: paddedPdf,
          fileName: 'slip.pdf',
        );

        final byName = {for (final i in res.items) i.extractedName: i};

        // Grams / ML / M / Cotton / XXL -> individual units (ups == 0)
        expect(byName['VOLNAPAR GEL']!.isIndividualUnit, isTrue);
        expect(byName['VOLNAPAR GEL']!.unitsPerSheet, equals(0));
        expect(byName['VOLNAPAR GEL']!.units, equals(20));
        expect(byName['VOLNAPAR GEL']!.sheets, equals(0));
        expect(byName['VOLNAPAR GEL']!.mrp, equals(136.0));
        expect(byName['VOLNAPAR GEL']!.billableLineTotal, closeTo(360.0, 0.01));

        expect(byName['MOOV OINT']!.isIndividualUnit, isTrue);
        expect(byName['MOOV OINT']!.units, equals(16));
        expect(byName['POTADOC MB6 ORAL SOL']!.isIndividualUnit, isTrue);
        expect(byName['POTADOC MB6 ORAL SOL']!.units, equals(2));
        expect(byName['ZALIM LOTION']!.isIndividualUnit, isTrue);
        expect(byName['ZALIM LOTION']!.units, equals(5));
        expect(byName['COTTON ROLLS-25GM']!.isIndividualUnit, isTrue);
        expect(byName['COTTON ROLLS-25GM']!.units, equals(32));
        expect(byName['ADULT DIPERS (PANTS)X']!.isIndividualUnit, isTrue);
        expect(byName['ADULT DIPERS (PANTS)X']!.units, equals(2));
        expect(byName['ADULT DIPERS (PANTS)X']!.batchNumber, isNull);

        // Strip / sheet medicines with PACK & FREE & MRP
        final saridon = byName['SARIDON TAB']!;
        expect(saridon.isIndividualUnit, isFalse);
        expect(saridon.unitsPerSheet, equals(10));
        expect(saridon.sheets, equals(22)); // 21 + 1 free
        expect(saridon.freeQuantity, equals(1));
        expect(saridon.totalUnits, equals(220.0));
        expect(saridon.mrp, equals(55.0));
        expect(saridon.billableLineTotal, closeTo(879.90, 0.01)); // 21 * 41.90

        final dolo = byName['DOLO 650MG TAB']!;
        expect(dolo.unitsPerSheet, equals(15));
        expect(dolo.sheets, equals(64)); // 54 + 10 free
        expect(dolo.freeQuantity, equals(10));
        expect(dolo.totalUnits, equals(960.0));
        expect(dolo.mrp, equals(32.28));
        expect(dolo.billableLineTotal, closeTo(1327.86, 0.01)); // 54 * 24.59

        expect(byName['ASTBION FORTE TAB']!.unitsPerSheet, equals(30));
        expect(byName['ASTBION FORTE TAB']!.mrp, equals(62.0));
        expect(byName['C-ACEC TAB']!.unitsPerSheet, equals(10));
        expect(byName['C-ACEC TAB']!.mrp, equals(35.0));
        expect(byName['A VITA Z TAB']!.unitsPerSheet, equals(15));
        expect(byName['A VITA Z TAB']!.mrp, equals(0.0));

        // Missing pack & MRP -> both 0
        expect(byName['UNSPECIFIED TAB']!.unitsPerSheet, equals(0));
        expect(byName['UNSPECIFIED TAB']!.mrp, equals(0.0));

        // Session roundtrip preserves new metadata
        final raw = PendingAiInvoiceSessionStore.serializeItem(dolo);
        final session = PendingAiInvoiceSession(
          sessionId: 'sess-1',
          supplierId: 1,
          supplierName: 'Sri Phanisai',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          serializedItems: [raw],
        );
        final hydrated =
            await PendingAiInvoiceSessionStore.hydrateItems(db, session);
        expect(hydrated.single.mrp, equals(32.28));
        expect(hydrated.single.freeQuantity, equals(10));
        expect(hydrated.single.packRaw, equals('1X15'));
        expect(hydrated.single.sheets, equals(64));
      },
    );

    testWidgets(
      'Create New Medicine Profile prefills extracted Units Per Sheet, MRP, and Quantity (+Free) without manual entry',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final supId = await tester.runAsync(
          () => db.into(db.suppliers).insert(
            SuppliersCompanion.insert(
              name: 'Sri Phanisai Agencies',
              phone: '9876543210',
              address: 'Anantapur',
            ),
          ),
        );
        final sup = await tester.runAsync(
          () => (db.select(db.suppliers)..where((s) => s.id.equals(supId!)))
              .getSingle(),
        );

        final saridon = ReceiptExtractedItem(
          id: 'sar_1',
          rawLine: 'SARIDON TAB 1X10 21+1',
          extractedName: 'Saridon Tab',
          sheets: 22,
          unitsPerSheet: 10,
          batchNumber: 'MH0726',
          expiryDate: DateTime(2029, 5, 31),
          sheetRate: 41.90,
          unitRate: 4.19,
          mrp: 55.00,
          freeQuantity: 1,
          packRaw: '1X10',
          hsnCode: '30049061',
          gstPercentage: 5.0,
          category: ScannedResultCategory.unrecognized,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: ReceiptReviewScreen(
                supplier: SupplierSummary(
                  supplier: sup!,
                  purchaseCount: 0,
                  totalPurchased: 0,
                  amountPaid: 0,
                  amountOwed: 0,
                ),
                initialItems: [saridon],
                sourceTitle: 'AI Invoice',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('10 / sheet'), findsOneWidget);
        expect(find.text('MRP: ₹55.00'), findsOneWidget);
        expect(find.text('Incl. +1 Free'), findsOneWidget);
        expect(find.text('₹879.90'), findsNWidgets(2)); // card + bottom summary exclude 1 free sheet!

        await tester.tap(find.text('Create New Medicine Profile'));
        await tester.pumpAndSettle();

        final upsCtrl = tester
            .widget<TextFormField>(
              find.byKey(const Key('input_create_med_units_per_sheet')),
            )
            .controller!;
        final qtyCtrl = tester
            .widget<TextFormField>(
              find.byKey(const Key('input_create_med_quantity')),
            )
            .controller!;
        final sheetMrpCtrl = tester
            .widget<TextFormField>(
              find.byKey(const Key('input_create_med_sheet_selling')),
            )
            .controller!;
        final unitMrpCtrl = tester
            .widget<TextFormField>(
              find.byKey(const Key('input_create_med_unit_selling')),
            )
            .controller!;

        expect(upsCtrl.text, equals('10'));
        expect(qtyCtrl.text, equals('22'));
        expect(sheetMrpCtrl.text, equals('55'));
        expect(unitMrpCtrl.text, equals('5.5'));

        // Save directly without entering units per sheet or MRP manually
        final saveBtn = find.byKey(const Key('btn_confirm_create_profile'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pumpAndSettle();

        expect(saridon.matchedMedicine, isNotNull);
        expect(saridon.matchedMedicine!.unitsPerSheet, equals(10));
        expect(saridon.matchedMedicine!.sellingPrice, closeTo(5.5, 0.01));

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'Transfer to Purchase Order shows warning popup for unmatched items, auto-creates profiles on Confirm, and commits matched + new batches to Medicine Storage',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        // Seed Supplier + Existing Matched Medicine Dolo 650 (with existing batch DOBS4554 = 50 units)
        final seeded = await tester.runAsync(() async {
          final supId = await db.into(db.suppliers).insert(
            SuppliersCompanion.insert(
              name: 'Sri Phanisai Medical',
              phone: '9701465282',
              address: 'Anantapur',
            ),
          );
          final sup = await (db.select(db.suppliers)
                ..where((s) => s.id.equals(supId)))
              .getSingle();

          final doloId = await db.addMedicineWithInitialStock(
            name: 'Dolo 650mg Tab',
            placement: 'Rack A1',
            soldAs: 'sheets',
            unitsPerSheet: 15,
            sellingPrice: 32.28 / 15,
            minStockThreshold: 10,
            initialQuantity: 50,
            initialBatchNumber: 'DOBS4554',
            initialExpiryDate: DateTime(2030, 7, 31),
          );
          final doloMed = (await db.getMedicineById(doloId))!;
          return (supplier: sup, dolo: doloMed);
        });

        final items = [
          ReceiptExtractedItem(
            id: 'matched_dolo',
            rawLine: 'DOLO 650MG TAB',
            extractedName: 'Dolo 650mg Tab',
            matchedMedicine: seeded!.dolo,
            sheets: 64, // 54 + 10 free
            unitsPerSheet: 15,
            batchNumber: 'DOBS4554',
            expiryDate: DateTime(2030, 7, 31),
            sheetRate: 24.59,
            unitRate: 24.59 / 15,
            mrp: 32.28,
            freeQuantity: 10,
            packRaw: '1X15',
            hsnCode: '30049061',
            gstPercentage: 5.0,
            confidence: MatchConfidence.high,
            confidenceScore: 100,
            category: ScannedResultCategory.matchedWithBatch,
          ),
          ReceiptExtractedItem(
            id: 'unmatched_saridon',
            rawLine: 'SARIDON TAB',
            extractedName: 'Saridon Tab',
            sheets: 22, // 21 + 1 free
            unitsPerSheet: 10,
            batchNumber: 'MH0726',
            expiryDate: DateTime(2029, 5, 31),
            sheetRate: 41.90,
            unitRate: 4.19,
            mrp: 55.00,
            freeQuantity: 1,
            packRaw: '1X10',
            hsnCode: '30049061',
            gstPercentage: 5.0,
            category: ScannedResultCategory.unrecognized,
          ),
          ReceiptExtractedItem(
            id: 'unmatched_gel',
            rawLine: 'VOLNAPAR GEL 30GM',
            extractedName: 'Volnapar Gel',
            sheets: 0,
            units: 20,
            unitsPerSheet: 0,
            isIndividualUnit: true,
            packRaw: '30GM',
            batchNumber: '072601',
            expiryDate: DateTime(2028, 6, 30),
            unitRate: 18.00,
            sheetRate: 0.0,
            mrp: 136.00,
            hsnCode: '30049099',
            gstPercentage: 5.0,
            category: ScannedResultCategory.unrecognized,
          ),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: ReceiptReviewScreen(
                supplier: SupplierSummary(
                  supplier: seeded.supplier,
                  purchaseCount: 0,
                  totalPurchased: 0,
                  amountPaid: 0,
                  amountOwed: 0,
                ),
                initialItems: items,
                sourceTitle: 'AI Invoice Analysis',
                invoiceNumber: 'SUP-INV-4421',
                invoiceDate: DateTime(2026, 11, 18),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Extracted Invoice Number & Bill Timestamp strip is visible on Review Scanned Purchase
        expect(find.byKey(const Key('txt_review_invoice_meta')), findsOneWidget);
        expect(find.textContaining('SUP-INV-4421'), findsOneWidget);
        expect(find.textContaining('18 Nov 2026'), findsOneWidget);
        expect(find.textContaining('12:00 AM'), findsNothing);

        // Tap Transfer to Purchase Order -> Warning Dialog appears
        await tester.tap(find.byKey(const Key('btn_transfer_to_purchase_order')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('dialog_auto_create_transfer_warning')),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            'All the medicines you see will be automatically created with the details that was mentioned. Check again.',
          ),
          findsOneWidget,
        );

        // Tap Check Again -> dismisses without creating profiles yet
        await tester.tap(
          find.byKey(const Key('btn_cancel_auto_create_transfer')),
        );
        await tester.pumpAndSettle();
        expect(items[1].matchedMedicine, isNull);
        expect(items[2].matchedMedicine, isNull);

        // Tap Transfer to Purchase Order -> Confirm
        await tester.tap(find.byKey(const Key('btn_transfer_to_purchase_order')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('btn_confirm_auto_create_transfer')),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 400)),
        );
        await tester.pumpAndSettle();

        // Now inside NewPurchaseScreen with 3 cart items & unpaid free excluded in total
        expect(find.byKey(const Key('btn_purchase_confirm_order')), findsOneWidget);
        expect(find.text('3 items'), findsOneWidget);

        await tester.tap(find.byKey(const Key('btn_purchase_confirm_order')));
        await tester.pumpAndSettle();
        // Verify ConfirmPurchaseOrderDialog pre-filled the AI invoice number and bill timestamp
        final invField = tester.widget<TextFormField>(
          find.byKey(const Key('input_purchase_invoice_number')),
        );
        expect(invField.controller?.text, equals('SUP-INV-4421'));
        expect(
          find.descendant(
            of: find.byKey(const Key('btn_select_purchase_date_time')),
            matching: find.text('18 Nov 2026'),
          ),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('btn_confirm_purchase_order_commit')),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 500)),
        );
        await tester.pumpAndSettle();

        // Verify database state in Medicine Storage & Batches!
        final verifyResult = await tester.runAsync(() async {
          final allMeds = await db.getAllMedicines();
          final allBatches = await db.select(db.batches).get();
          final allPurchases = await db.select(db.purchases).get();
          return (meds: allMeds, batches: allBatches, purchases: allPurchases);
        });

        final medByName = {
          for (final m in verifyResult!.meds) m.name: m,
        };
        // 1. Existing Dolo 650 had 50 + (54+10)*15 = 50 + 960 = 1010 in batch DOBS4554
        final doloRow = medByName['Dolo 650mg Tab']!;
        expect(doloRow.inventoryQuantity, equals(1010.0));
        final doloBatch = verifyResult.batches.singleWhere(
          (b) => b.medicineId == doloRow.id && b.batchNumber == 'DOBS4554',
        );
        expect(doloBatch.quantity, equals(1010.0));

        // 2. Auto-created Saridon Tab: sheets, ups=10, mrp=55/10=5.5, qty=(21+1)*10=220 in batch MH0726
        final saridonRow = medByName['Saridon Tab']!;
        expect(saridonRow.soldAs, equals('sheets'));
        expect(saridonRow.unitsPerSheet, equals(10));
        expect(saridonRow.sellingPrice, closeTo(5.5, 0.01));
        expect(saridonRow.hsnCode, equals('30049061'));
        expect(saridonRow.gstPercentage, equals(5.0));
        expect(saridonRow.inventoryQuantity, equals(220.0));
        final saridonBatch = verifyResult.batches.singleWhere(
          (b) => b.medicineId == saridonRow.id && b.batchNumber == 'MH0726',
        );
        expect(saridonBatch.quantity, equals(220.0));

        // 3. Auto-created Volnapar Gel: units (30GM), mrp=136.0, qty=20 in batch 072601
        final gelRow = medByName['Volnapar Gel']!;
        expect(gelRow.soldAs, equals('units'));
        expect(gelRow.sellingPrice, closeTo(136.0, 0.01));
        expect(gelRow.inventoryQuantity, equals(20.0));
        final gelBatch = verifyResult.batches.singleWhere(
          (b) => b.medicineId == gelRow.id && b.batchNumber == '072601',
        );
        expect(gelBatch.quantity, equals(20.0));

        // 4. Billed purchase total excludes free items, and saves extracted invoice # + bill timestamp:
        //    (54 * 24.59) + (21 * 41.90) + (20 * 18.00) = 1327.86 + 879.90 + 360.00 = 2567.76
        expect(verifyResult.purchases, hasLength(1));
        expect(verifyResult.purchases.single.totalAmount, closeTo(2567.76, 0.05));
        expect(verifyResult.purchases.single.invoiceNumber, equals('SUP-INV-4421'));
        expect(
          verifyResult.purchases.single.purchaseDate,
          equals(DateTime(2026, 11, 18)),
        );
        // Newly created batches also preserve the bill timestamp rather than verification time
        expect(
          saridonBatch.createdAt,
          equals(DateTime(2026, 11, 18)),
        );
        expect(
          gelBatch.createdAt,
          equals(DateTime(2026, 11, 18)),
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'Review Scanned Purchase displays inline editable Units Per Sheet, Selling/Sheet & Selling/Unit and persists edits directly on transfer',
      (tester) async {
        // Test on mobile 390px viewport width to guarantee zero RenderFlex overflows
        await tester.binding.setSurfaceSize(const Size(390, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final seeded = await tester.runAsync(() async {
          final supId = await db.into(db.suppliers).insert(
            SuppliersCompanion.insert(
              name: 'Apex Distributors',
              phone: '9876543210',
              address: 'Hyderabad',
            ),
          );
          final sup = await (db.select(db.suppliers)
                ..where((s) => s.id.equals(supId)))
              .getSingle();

          final matchedId = await db.addMedicineWithInitialStock(
            name: 'Pan-D Capsule',
            placement: 'Rack B2',
            soldAs: 'sheets',
            unitsPerSheet: 10,
            sellingPrice: 12.0,
            minStockThreshold: 10,
            initialQuantity: 20,
            initialBatchNumber: 'PAND01',
            initialExpiryDate: DateTime(2029, 8, 31),
          );
          final matchedMed = (await db.getMedicineById(matchedId))!;
          return (supplier: sup, matched: matchedMed);
        });

        final matchedCardItem = ReceiptExtractedItem(
          id: 'm_pand',
          rawLine: 'PAN-D CAPSULE',
          extractedName: 'Pan-D Capsule',
          matchedMedicine: seeded!.matched,
          sheets: 5,
          unitsPerSheet: 15, // Slip disagrees with DB (10): DB value must override & lock!
          batchNumber: 'PAND02',
          expiryDate: DateTime(2029, 8, 31),
          sheetRate: 90.0,
          unitRate: 6.0,
          mrp: 150.0, // Updated slip MRP
          confidence: MatchConfidence.high,
          category: ScannedResultCategory.matchedWithBatch,
        );

        final unmatchedCardItem = ReceiptExtractedItem(
          id: 'u_tab',
          rawLine: 'AZITHRAL 500 TAB',
          extractedName: 'Azithral 500',
          sheets: 4,
          unitsPerSheet: 0, // User fills inline directly on card!
          batchNumber: 'AZ500',
          expiryDate: DateTime(2029, 9, 30),
          sheetRate: 60.0,
          unitRate: 0.0,
          mrp: 0.0, // User fills inline directly on card!
          category: ScannedResultCategory.unrecognized,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: ReceiptReviewScreen(
                supplier: SupplierSummary(
                  supplier: seeded.supplier,
                  purchaseCount: 0,
                  totalPurchased: 0,
                  amountPaid: 0,
                  amountOwed: 0,
                ),
                initialItems: [matchedCardItem, unmatchedCardItem],
                sourceTitle: 'AI Invoice Analysis',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Both sheet-based cards expose inline Units/Sheet, Selling/Sheet, and Selling/Unit directly
        expect(
          find.byKey(const Key('input_review_units_per_sheet_m_pand')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('input_review_selling_sheet_m_pand')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('input_review_selling_unit_m_pand')),
          findsOneWidget,
        );

        final matchedSellUnitCtrl = tester
            .widget<TextFormField>(
              find.byKey(const Key('input_review_selling_unit_m_pand')),
            )
            .controller!;
        expect(matchedSellUnitCtrl.text, equals('15.00')); // 150.0 / 10

        // Matched Pan-D Capsule's DB unitsPerSheet (10) overrides slip (15) & locks field
        expect(matchedCardItem.unitsPerSheet, equals(10));
        expect(matchedCardItem.unitRate, closeTo(9.0, 0.01)); // 90 / 10
        final matchedUpsWidget = tester.widget<TextFormField>(
          find.byKey(const Key('input_review_units_per_sheet_m_pand')),
        );
        expect(matchedUpsWidget.controller!.text, equals('10'));
        expect(matchedUpsWidget.enabled, isFalse);

        // Attempting to edit locked Units/Sheet does NOT change DB/matched value
        await tester.ensureVisible(
          find.byKey(const Key('input_review_units_per_sheet_m_pand')),
        );
        await tester.enterText(
          find.byKey(const Key('input_review_units_per_sheet_m_pand')),
          '15',
        );
        await tester.pump();
        expect(matchedCardItem.unitsPerSheet, equals(10));

        // Selling/Unit still edits cleanly and computes Sheet = 12 * 10 = 120.00
        final matchedSellUnitField =
            find.byKey(const Key('input_review_selling_unit_m_pand'));
        await tester.ensureVisible(matchedSellUnitField);
        await tester.enterText(matchedSellUnitField, '12.00');
        await tester.pump();
        expect(matchedCardItem.mrp, closeTo(120.0, 0.01)); // 12 * 10
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const Key('input_review_selling_sheet_m_pand')),
              )
              .controller!
              .text,
          equals('120.00'),
        );

        // Scroll unmatched card well into center above bottom sticky footer
        await tester.drag(find.byType(ListView), const Offset(0, -450));
        await tester.pumpAndSettle();

        // 2. Test mode switch on unmatched item (Units / Sheet -> Single Unit -> back to Units / Sheet)
        final modeUnitsChip = find.byKey(const Key('chip_review_mode_units_u_tab'));
        await tester.tap(modeUnitsChip);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('input_review_units_per_sheet_u_tab')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('input_review_selling_sheet_u_tab')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('input_review_selling_unit_u_tab')),
          findsOneWidget,
        );

        final modeSheetsChip =
            find.byKey(const Key('chip_review_mode_sheets_u_tab'));
        await tester.tap(modeSheetsChip);
        await tester.pumpAndSettle();

        // Scroll slightly more so all fields of the expanded card sit clear of the bottom bar
        await tester.drag(find.byType(ListView), const Offset(0, -250));
        await tester.pumpAndSettle();

        // Now fill unmatched item inline WITHOUT tapping Create New Medicine Profile
        final unmatchedUpsField =
            find.byKey(const Key('input_review_units_per_sheet_u_tab'));
        await tester.enterText(unmatchedUpsField, '5');
        await tester.pump();
        expect(unmatchedCardItem.unitsPerSheet, equals(5));
        expect(
          find.byKey(const Key('input_review_unit_rate_u_tab')),
          findsOneWidget,
        );

        final unmatchedSellSheetField =
            find.byKey(const Key('input_review_selling_sheet_u_tab'));
        await tester.enterText(unmatchedSellSheetField, '100.00');
        await tester.pump();
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const Key('input_review_selling_unit_u_tab')),
              )
              .controller!
              .text,
          equals('20.00'), // 100 / 5
        );

        // 3. Tap Transfer to Purchase Order -> Confirm Auto-Create -> verify BOTH matched & auto-created DB rows
        final transferBtn = find.byKey(const Key('btn_transfer_to_purchase_order'));
        await tester.ensureVisible(transferBtn);
        await tester.tap(transferBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('btn_confirm_auto_create_transfer')));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 400)),
        );
        await tester.pumpAndSettle();

        final dbMeds = await tester.runAsync(() => db.getAllMedicines());
        final byName = {for (final m in dbMeds!) m.name: m};

        // Matched Pan-D Capsule kept DB unitsPerSheet=10 while updating sellingPrice=12.0
        expect(byName['Pan-D Capsule']!.unitsPerSheet, equals(10));
        expect(byName['Pan-D Capsule']!.sellingPrice, closeTo(12.0, 0.01));

        // Unmatched Azithral 500 auto-created with inline edits (unitsPerSheet=5, sellingPrice=20.0)
        expect(byName['Azithral 500']!.soldAs, equals('sheets'));
        expect(byName['Azithral 500']!.unitsPerSheet, equals(5));
        expect(byName['Azithral 500']!.sellingPrice, closeTo(20.0, 0.01));

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
