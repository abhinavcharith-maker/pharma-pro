import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/models/receipt_extracted_item.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/core/services/ai_invoice_service.dart';
import 'package:pharmacy_pro/core/services/pending_ai_invoice_session_store.dart';
import 'package:pharmacy_pro/core/services/smart_medicine_matcher.dart';
import 'package:pharmacy_pro/features/purchases/receipt_review_screen.dart';
import 'package:pharmacy_pro/features/stock_management/stock_management_screen.dart';
import 'package:pharmacy_pro/features/suppliers/supplier_management_screen.dart';

class _MockPathProviderPlatform extends PathProviderPlatform {
  final Directory tempDir;
  _MockPathProviderPlatform(this.tempDir);

  @override
  Future<String?> getApplicationSupportPath() async => tempDir.path;
  @override
  Future<String?> getApplicationDocumentsPath() async => tempDir.path;
  @override
  Future<String?> getTemporaryPath() async => tempDir.path;
  @override
  Future<String?> getDownloadsPath() async => tempDir.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory tempDir;
  late AppDatabase db;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('pharmapro_final_setup_');
    PathProviderPlatform.instance = _MockPathProviderPlatform(tempDir);
    db = AppDatabase(NativeDatabase.memory());
    await db.updateSettings(
      const StoreSettingsCompanion(
        storeName: drift.Value('Pharma Pro Plus Store'),
      ),
    );
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('1. CGST + SGST Combining & Standalone GST Extraction', () {
    test('Combines 2.5% CGST + 2.5% SGST into 5% GST even if gst is null or half', () {
      final splitOnly = ParsedAiInvoiceItem.fromJson({
        'n': 'Dolo 650',
        'cgst': 2.5,
        'sgst': 2.5,
        'qt': 'sheets',
        'rt': 'per_sheet',
        'hsn': '30049069',
      });
      expect(splitOnly.gstPercent, equals(5.0));
      expect(splitOnly.hsnCode, equals('30049069'));

      final halfEchoed = ParsedAiInvoiceItem.fromJson({
        'n': 'Dolo 650',
        'gst': '2.5%',
        'cgst': '2.5%',
        'sgst': '2.5%',
        'qt': 'sheets',
        'rt': 'per_sheet',
      });
      expect(halfEchoed.gstPercent, equals(5.0));

      final splitSix = ParsedAiInvoiceItem.fromJson({
        'n': 'Pan-D',
        'cgst': 6,
        'sgst': 6,
        'gst': 12,
        'qt': 'sheets',
        'rt': 'per_sheet',
      });
      expect(splitSix.gstPercent, equals(12.0));

      final gstOnly = ParsedAiInvoiceItem.fromJson({
        'n': 'Benadryl 100ml',
        'gst': '18%',
        'qt': 'units',
        'rt': 'per_unit',
      });
      expect(gstOnly.gstPercent, equals(18.0));
    });
  });

  group('2. Immediate HSN & GST Sync on Auto-Match and Manual Match', () {
    test('SmartMedicineMatcher immediately updates HSN and GST on auto-matched medicine', () async {
      final medId = await db.addMedicineWithInitialStock(
        name: 'Dolo 650',
        placement: 'Rack A1',
        soldAs: 'sheets',
        unitsPerSheet: 15,
        sellingPrice: 2.5,
        minStockThreshold: 10.0,
        initialQuantity: 30.0,
      );

      final matcher = SmartMedicineMatcher(db);
      final items = await matcher.matchExtractedItems([
        ReceiptExtractedItem(
          id: 'ai_1',
          rawLine: 'DOLO 650 TAB',
          extractedName: 'Dolo 650',
          sheets: 5,
          unitsPerSheet: 15,
          batchNumber: 'DL01',
          sheetRate: 26.5,
          unitRate: 26.5 / 15,
          hsnCode: '30049069',
          gstPercentage: 5.0,
        ),
      ]);

      expect(items.first.matchedMedicine?.id, equals(medId));
      expect(items.first.matchedMedicine?.hsnCode, equals('30049069'));
      expect(items.first.matchedMedicine?.gstPercentage, equals(5.0));

      final fromDb = await db.getMedicineById(medId);
      expect(fromDb!.hsnCode, equals('30049069'));
      expect(fromDb.gstPercentage, equals(5.0));
    });

    testWidgets('Manually matching in ReceiptReviewScreen immediately updates HSN & GST on matched medicine', (tester) async {
      final medId = await tester.runAsync(
        () => db.addMedicineWithInitialStock(
          name: 'Crocin Advance',
          placement: 'Rack B1',
          soldAs: 'sheets',
          unitsPerSheet: 15,
          sellingPrice: 2.0,
          minStockThreshold: 10.0,
          initialQuantity: 15.0,
        ),
      );

      final supplier = SupplierSummary(
        supplier: Supplier(
          id: 1,
          name: 'Sri Balaji Pharma',
          phone: '9988776655',
          address: 'Hyderabad',
          createdAt: DateTime.now(),
        ),
        purchaseCount: 0,
        totalPurchased: 0,
        amountPaid: 0,
        amountOwed: 0,
      );

      final item = ReceiptExtractedItem(
        id: 'manual_1',
        rawLine: 'CRCN ADV',
        extractedName: 'Crcn Adv',
        sheets: 3,
        unitsPerSheet: 15,
        batchNumber: 'CR01',
        sheetRate: 20.0,
        unitRate: 20.0 / 15,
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
              initialItems: [item],
              sourceTitle: 'AI Invoice Analysis',
              sessionId: 'ai_sess_manual_test',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_match_existing_manual_1')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Crocin Advance').first);
      await tester.pumpAndSettle();

      final updated = await tester.runAsync(() => db.getMedicineById(medId!));
      expect(updated!.hsnCode, equals('30049099'));
      expect(updated.gstPercentage, equals(12.0));
      expect(item.matchedMedicine?.hsnCode, equals('30049099'));
      expect(item.matchedMedicine?.gstPercentage, equals(12.0));
    });
  });

  group('3. Pending AI Invoice Sessions Bell Icon & Persistence in Supplier Management', () {
    testWidgets('SupplierManagementScreen shows bell icon with badge, lists supplier session, and supports discard cleanup', (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);

      final suppId = await tester.runAsync(
        () => db.addSupplier(
          name: 'Apollo Pharma Distributors',
          phone: '9876543210',
          address: 'Hyderabad',
        ),
      );

      final matchedMedId = await tester.runAsync(
        () => db.addMedicineWithInitialStock(
          name: 'Pan-D',
          placement: 'Rack C1',
          soldAs: 'sheets',
          unitsPerSheet: 15,
          sellingPrice: 12.0,
          minStockThreshold: 10.0,
          initialQuantity: 30.0,
        ),
      );
      final matchedMed = await tester.runAsync(
        () => db.getMedicineById(matchedMedId!),
      );

      final stagedMedId = await tester.runAsync(
        () => db.addMedicineWithInitialStock(
          name: 'Temp Staged Med',
          placement: '',
          soldAs: 'sheets',
          unitsPerSheet: 10,
          sellingPrice: 10.0,
          minStockThreshold: 10.0,
          initialQuantity: 0.0,
        ),
      );

      final item1 = ReceiptExtractedItem(
        id: 'it_1',
        rawLine: 'Pan-D',
        extractedName: 'Pan-D',
        sheets: 4,
        unitsPerSheet: 15,
        batchNumber: 'PD11',
        expiryDate: DateTime(2028, 8, 31),
        sheetRate: 135.0,
        unitRate: 9.0,
        hsnCode: '30049039',
        gstPercentage: 12.0,
        matchedMedicine: matchedMed,
        confidence: MatchConfidence.high,
        category: ScannedResultCategory.matchedWithBatch,
      );
      final item2 = ReceiptExtractedItem(
        id: 'it_2',
        rawLine: 'New Med X',
        extractedName: 'New Med X',
        sheets: 2,
        unitsPerSheet: 10,
        batchNumber: 'NM02',
        sheetRate: 80.0,
        hsnCode: '30049011',
        gstPercentage: 5.0,
        category: ScannedResultCategory.unrecognized,
      );

      final session = PendingAiInvoiceSession(
        sessionId: 'ai_sess_apollo_1',
        supplierId: suppId!,
        supplierName: 'Apollo Pharma Distributors',
        invoiceNumber: 'INV-8821',
        createdAt: DateTime(2026, 11, 23, 16, 15),
        updatedAt: DateTime(2026, 11, 23, 16, 16),
        serializedItems: [
          PendingAiInvoiceSessionStore.serializeItem(item1),
          PendingAiInvoiceSessionStore.serializeItem(item2),
        ],
        stagedMedicineIds: [stagedMedId!],
      );
      await tester.runAsync(
        () => PendingAiInvoiceSessionStore.upsertSession(db, session),
      );

      // Verify hydration re-links matched medicine and preserves HSN/GST
      final hydrated = await tester.runAsync(
        () => PendingAiInvoiceSessionStore.hydrateItems(db, session),
      );
      expect(hydrated!.length, equals(2));
      expect(hydrated[0].matchedMedicine?.id, equals(matchedMedId));
      expect(hydrated[0].hsnCode, equals('30049039'));
      expect(hydrated[0].gstPercentage, equals(12.0));
      expect(hydrated[1].matchedMedicine, isNull);
      expect(hydrated[1].gstPercentage, equals(5.0));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(home: SupplierManagementScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Bell button right beside Add Supplier with badge count 1
      expect(find.byKey(const Key('btn_pending_ai_sessions')), findsOneWidget);
      expect(
        find.byKey(const Key('badge_pending_ai_sessions_count')),
        findsOneWidget,
      );

      // Open Pending AI Invoice Sessions sheet
      await tester.tap(find.byKey(const Key('btn_pending_ai_sessions')));
      await tester.pumpAndSettle();

      expect(find.text('Pending AI Invoice Sessions'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('pending_ai_session_ai_sess_apollo_1')),
        findsOneWidget,
      );
      expect(find.text('2 items'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('btn_resume_ai_session_ai_sess_apollo_1')),
        findsOneWidget,
      );

      // Discard session -> cleans up staged 0-stock med and clears badge
      await tester.tap(
        find.byKey(const ValueKey('btn_discard_ai_session_ai_sess_apollo_1')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard').last);
      await tester.pumpAndSettle();

      final remaining = await tester.runAsync(
        () => PendingAiInvoiceSessionStore.loadSessions(db),
      );
      expect(remaining, isEmpty);

      final stagedAfterDiscard = await tester.runAsync(
        () => db.getMedicineById(stagedMedId),
      );
      expect(stagedAfterDiscard == null || stagedAfterDiscard.isDeleted, isTrue);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('4. Stock Management Add & Subtract Smooth Non-Autofocus Sheets', () {
    testWidgets('Add and Subtract sheets open without autofocus keyboard stutter or spinner jump', (tester) async {
      tester.view.physicalSize = const Size(1200, 2200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);

      final medId = await db.addMedicineWithInitialStock(
        name: 'Paracetamol 650',
        placement: 'Rack A1',
        soldAs: 'sheets',
        unitsPerSheet: 10,
        sellingPrice: 3.0,
        minStockThreshold: 10.0,
        initialQuantity: 50.0,
        initialBatchNumber: 'P650-01',
        initialExpiryDate: DateTime(2028, 9, 30),
      );
      expect(medId, greaterThan(0));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(home: Scaffold(body: StockManagementScreen())),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Open Add sheet -> input_add_qty_sheets must have autofocus == false
      await tester.tap(find.text('Add').first);
      await tester.pumpAndSettle();
      final addSheetsField = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('input_add_qty_sheets')),
          matching: find.byType(TextField),
        ),
      );
      expect(addSheetsField.autofocus, isFalse);

      Navigator.of(tester.element(find.text('Add Quantity'))).pop();
      await tester.pumpAndSettle();

      // Open Subtract sheet -> input_sub_qty_sheets must have autofocus == false and batch visible on first frame
      await tester.tap(find.text('Subtract').first);
      await tester.pump(); // First frame of open animation
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pumpAndSettle();

      final subSheetsField = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('input_sub_qty_sheets')),
          matching: find.byType(TextField),
        ),
      );
      expect(subSheetsField.autofocus, isFalse);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
