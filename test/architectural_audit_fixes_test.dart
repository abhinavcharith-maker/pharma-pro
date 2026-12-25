import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/core/services/backup_export_service.dart';
import 'package:pharmacy_pro/core/services/pending_ai_invoice_session_store.dart';
import 'package:pharmacy_pro/core/utils/indian_date_formatter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Architectural Audit Regression Fixes', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    test(
      '1. Active POS cart survives store_settings updates (e.g. auto-backup lastBackupTime) and persists dialog taxAmount',
      () async {
        final medId = await db.addMedicineWithInitialStock(
          name: 'Paracetamol 650mg',
          placement: 'A1',
          soldAs: 'units',
          sellingPrice: 10.0,
          unitsPerSheet: 1,
          minStockThreshold: 5.0,
          initialQuantity: 50.0,
          initialBatchNumber: 'PARA-01',
          initialExpiryDate: DateTime.now().add(const Duration(days: 180)),
        );
        final med = (await db.getMedicineById(medId))!;

        final container = ProviderContainer(
          overrides: [databaseProvider.overrideWithValue(db)],
        );
        addTearDown(container.dispose);

        // Keep cartProvider alive and add an item
        final sub = container.listen(cartProvider, (_, _) {});
        addTearDown(sub.close);

        container.read(cartProvider.notifier).addToCart(med, 5);
        expect(container.read(cartProvider).items.length, 1);
        expect(container.read(cartProvider).items.first.quantity, 5);

        // Simulate AutoBackupManager writing lastBackupTime to store_settings
        await db.updateSettings(
          StoreSettingsCompanion(lastBackupTime: Value(DateTime.now())),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Cart MUST still contain the item (previously wiped by ref.watch rebuild)
        expect(container.read(cartProvider).items.length, 1);
        expect(container.read(cartProvider).items.first.quantity, 5);

        // Complete sale passing live dialog taxAmount override
        final sale = await container
            .read(cartProvider.notifier)
            .completeSale(
              finalTotal: 54.0,
              overallDiscountPercent: 10.0,
              totalDiscountAmount: 5.0,
              taxAmount: 9.0,
            );
        expect(sale.taxAmount, closeTo(9.0, 0.001));
        expect(sale.grandTotal, closeTo(54.0, 0.001));
        expect(container.read(cartProvider).items, isEmpty);
      },
    );

    test(
      '2. SQLite INTEGER expiry_date comparison works in getCurrentlyStockedMedicines and watchNotificationCounts',
      () async {
        final futureExpiry = DateTime.now().add(const Duration(days: 200));
        final medId = await db.addMedicineWithInitialStock(
          name: 'Batch Only Stock Med',
          placement: 'R2',
          soldAs: 'units',
          sellingPrice: 25.0,
          unitsPerSheet: 1,
          minStockThreshold: 5.0,
          initialQuantity: 20.0,
          initialBatchNumber: 'BOS-1',
          initialExpiryDate: futureExpiry,
        );

        // Simulate drift between medicines.inventory_quantity (0) and unexpired batch quantity (20)
        await (db.update(db.medicines)..where((m) => m.id.equals(medId))).write(
          const MedicinesCompanion(inventoryQuantity: Value(0.0)),
        );

        final stocked = await db.getCurrentlyStockedMedicines();
        expect(
          stocked.any((m) => m.medicine.id == medId),
          isTrue,
          reason:
              'Unexpired batch stock must be recognized by SQLite integer epoch comparison',
        );

        final counts = await db.watchNotificationCounts().first;
        expect(
          counts.outOfStock,
          equals(0),
          reason:
              'Medicine with 20 unexpired batch units must not be flagged outOfStock',
        );
      },
    );

    test(
      '3. updateBatchDetails rejects duplicate batch rename, clears seen_reminders, and purchase/restock merges case-insensitively',
      () async {
        final now = DateTime.now();
        final exp1 = DateTime(now.year, now.month, 28, 23, 59, 59);
        final exp2 = DateTime(now.year + 1, 6, 30, 23, 59, 59);

        final medId = await db.addMedicineWithInitialStock(
          name: 'Amoxicillin 500mg',
          placement: 'B2',
          soldAs: 'units',
          sellingPrice: 12.0,
          unitsPerSheet: 1,
          minStockThreshold: 5.0,
          initialQuantity: 10.0,
          initialBatchNumber: 'AMX-100',
          initialExpiryDate: exp1,
        );
        await db.addQuantityToExistingMedicine(
          medicineId: medId,
          quantity: 15.0,
          isSheets: false,
          batchNumber: 'AMX-200',
          expiryDate: exp2,
          purchasePrice: 8.0,
        );

        final allBatches = await (db.select(
          db.batches,
        )..where((b) => b.medicineId.equals(medId))).get();
        final b1 = allBatches.firstWhere((b) => b.batchNumber == 'AMX-100');
        final b2 = allBatches.firstWhere((b) => b.batchNumber == 'AMX-200');

        // Renaming b2 to 'amx-100' (case-insensitive collision) must throw DuplicateBatchException
        await expectLater(
          db.updateBatchDetails(
            batchId: b2.id,
            quantity: 15.0,
            batchNumber: 'amx-100',
            expiryDate: exp2,
            purchasePrice: 8.0,
            reminderDays: 30,
          ),
          throwsA(isA<DuplicateBatchException>()),
        );

        // Seen reminder keys must be cleared when expiryDate changes via updateBatchDetails
        await db.markReminderAsSeen('expiringSoon_${b1.id}', 'expiringSoon');
        await db.markReminderAsSeen('expired_${b1.id}', 'expired');
        final seenBefore = await db.watchSeenReminderKeys().first;
        expect(seenBefore.contains('expiringSoon_${b1.id}'), isTrue);

        await db.updateBatchDetails(
          batchId: b1.id,
          quantity: 10.0,
          batchNumber: 'AMX-100',
          expiryDate: exp1.add(const Duration(days: 60)),
          purchasePrice: 8.0,
          reminderDays: 60,
        );
        final seenAfter = await db.watchSeenReminderKeys().first;
        expect(seenAfter.contains('expiringSoon_${b1.id}'), isFalse);
        expect(seenAfter.contains('expired_${b1.id}'), isFalse);

        // Standalone expiry update also clears seen_reminders
        final standaloneId = await db.addStandaloneExpiryRecord(
          medicineName: 'Standalone Test',
          batchNumber: 'ST-1',
          expiryDate: exp1,
        );
        await db.markReminderAsSeen(
          'expiringSoon_standalone_$standaloneId',
          'expiringSoon',
        );
        await db.updateStandaloneExpiryRecord(
          standaloneId,
          medicineName: 'Standalone Test',
          batchNumber: 'ST-1',
          expiryDate: exp1.add(const Duration(days: 30)),
          reminderDays: 60,
        );
        final seenAfterStandalone = await db.watchSeenReminderKeys().first;
        expect(
          seenAfterStandalone.contains('expiringSoon_standalone_$standaloneId'),
          isFalse,
        );

        // Case-insensitive restock merges into existing batch without duplicates
        await db.addQuantityToExistingMedicine(
          medicineId: medId,
          quantity: 5.0,
          isSheets: false,
          batchNumber: 'amx-100',
          expiryDate: exp1.add(const Duration(days: 60)),
          purchasePrice: 8.0,
        );
        final batchesAfterMerge = await (db.select(
          db.batches,
        )..where((b) => b.medicineId.equals(medId))).get();
        expect(batchesAfterMerge.length, equals(2));
        final mergedB1 = batchesAfterMerge.firstWhere((b) => b.id == b1.id);
        expect(mergedB1.quantity, closeTo(15.0, 0.001));
      },
    );

    test(
      '4. completeSaleTransaction aggregates multi-item stock & respects IST day-end expiry boundary',
      () async {
        final now = DateTime.now();
        // AI-scanned expiry stored at 00:00:00 of TODAY (valid until 23:59:59 today)
        final todayMidnight = DateTime(now.year, now.month, now.day, 0, 0, 0);
        final yesterdayMidnight = todayMidnight.subtract(
          const Duration(days: 1),
        );

        final medId = await db.addMedicineWithInitialStock(
          name: 'Cefixime 200mg',
          placement: 'C1',
          soldAs: 'units',
          sellingPrice: 20.0,
          unitsPerSheet: 1,
          minStockThreshold: 2.0,
          initialQuantity: 10.0,
          initialBatchNumber: 'CEF-TODAY',
          initialExpiryDate: todayMidnight,
        );
        final med = (await db.getMedicineById(medId))!;
        final batch = (await (db.select(
          db.batches,
        )..where((b) => b.medicineId.equals(medId))).get()).single;

        // A. Two explicit-batch lines summing to 12 > 10 must throw InsufficientStockException
        await expectLater(
          db.completeSaleTransaction(
            items: [
              CartItemSaleRequest(
                medicine: med,
                quantity: 6,
                unitPrice: 20.0,
                explicitBatchId: batch.id,
                sellingMode: 'units',
              ),
              CartItemSaleRequest(
                medicine: med,
                quantity: 6,
                unitPrice: 20.0,
                explicitBatchId: batch.id,
                sellingMode: 'units',
              ),
            ],
            subtotal: 240.0,
            discountAmount: 0.0,
            taxAmount: 0.0,
            grandTotal: 240.0,
          ),
          throwsA(isA<InsufficientStockException>()),
        );

        // B. Two FIFO lines summing to 12 > 10 must throw InsufficientStockException
        await expectLater(
          db.completeSaleTransaction(
            items: [
              CartItemSaleRequest(
                medicine: med,
                quantity: 6,
                unitPrice: 20.0,
                sellingMode: 'units',
              ),
              CartItemSaleRequest(
                medicine: med,
                quantity: 6,
                unitPrice: 20.0,
                sellingMode: 'units',
              ),
            ],
            subtotal: 240.0,
            discountAmount: 0.0,
            taxAmount: 0.0,
            grandTotal: 240.0,
          ),
          throwsA(isA<InsufficientStockException>()),
        );

        // C. Mixed explicit (6) + FIFO (6) > 10 must throw InsufficientStockException
        await expectLater(
          db.completeSaleTransaction(
            items: [
              CartItemSaleRequest(
                medicine: med,
                quantity: 6,
                unitPrice: 20.0,
                explicitBatchId: batch.id,
                sellingMode: 'units',
              ),
              CartItemSaleRequest(
                medicine: med,
                quantity: 6,
                unitPrice: 20.0,
                sellingMode: 'units',
              ),
            ],
            subtotal: 240.0,
            discountAmount: 0.0,
            taxAmount: 0.0,
            grandTotal: 240.0,
          ),
          throwsA(isA<InsufficientStockException>()),
        );

        // D. Valid sale of batch expiring TODAY at 00:00:00 MUST succeed!
        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med,
              quantity: 4,
              unitPrice: 20.0,
              explicitBatchId: batch.id,
              sellingMode: 'units',
            ),
          ],
          subtotal: 80.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 80.0,
        );
        expect(sale.grandTotal, closeTo(80.0, 0.001));

        // E. Batch expiring YESTERDAY MUST be rejected!
        final expMedId = await db.addMedicineWithInitialStock(
          name: 'Expired Yesterday Med',
          placement: 'C2',
          soldAs: 'units',
          sellingPrice: 10.0,
          unitsPerSheet: 1,
          minStockThreshold: 1.0,
          initialQuantity: 10.0,
          initialBatchNumber: 'EXP-YEST',
          initialExpiryDate: yesterdayMidnight,
        );
        final expMed = (await db.getMedicineById(expMedId))!;
        final expBatch = (await (db.select(
          db.batches,
        )..where((b) => b.medicineId.equals(expMedId))).get()).single;

        await expectLater(
          db.completeSaleTransaction(
            items: [
              CartItemSaleRequest(
                medicine: expMed,
                quantity: 1,
                unitPrice: 10.0,
                explicitBatchId: expBatch.id,
                sellingMode: 'units',
              ),
            ],
            subtotal: 10.0,
            discountAmount: 0.0,
            taxAmount: 0.0,
            grandTotal: 10.0,
          ),
          throwsA(isA<Exception>()),
        );
      },
    );

    test(
      '5. IndianDateFormatter.toIst does not double-shift UTC instants during expiry comparison',
      () {
        // 2026-06-30 18:29:00 UTC == 2026-06-30 23:59:00 IST (still valid on June 30!)
        final lateJune30Utc = DateTime.utc(2026, 6, 30, 18, 29, 0);
        final istWall = IndianDateFormatter.toIst(lateJune30Utc);
        expect(istWall.isUtc, isFalse);
        expect(istWall.year, 2026);
        expect(istWall.month, 6);
        expect(istWall.day, 30);
        expect(istWall.hour, 23);
        expect(istWall.minute, 59);

        final juneExpiry = DateTime(2026, 6, 30, 23, 59, 59);
        expect(
          IndianDateFormatter.isBatchExpired(juneExpiry, lateJune30Utc),
          isFalse,
        );

        // 2026-06-30 18:31:00 UTC == 2026-07-01 00:01:00 IST (expired!)
        final earlyJuly1Utc = DateTime.utc(2026, 6, 30, 18, 31, 0);
        expect(
          IndianDateFormatter.isBatchExpired(juneExpiry, earlyJuly1Utc),
          isTrue,
        );
      },
    );

    test(
      '6. Business Overview stats and charts compute base units and COGS accurately for sheets-mode sales',
      () async {
        final medId = await db.addMedicineWithInitialStock(
          name: 'Dolo 650 Sheet Med',
          placement: 'D1',
          soldAs: 'sheets',
          sellingPrice: 15.0, // ₹15 per unit -> ₹150 per sheet of 10
          unitsPerSheet: 10,
          minStockThreshold: 10.0,
          initialQuantity: 100.0,
          initialBatchNumber: 'DOLO-S1',
          initialExpiryDate: DateTime.now().add(const Duration(days: 365)),
          purchasePrice: 10.0, // ₹10 per base unit -> ₹100 per sheet
        );
        final med = (await db.getMedicineById(medId))!;
        final batch = (await (db.select(
          db.batches,
        )..where((b) => b.medicineId.equals(medId))).get()).single;

        // Sell 2 sheets (20 base units) at ₹150/sheet = ₹300 revenue, ₹200 COGS, ₹100 profit
        await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med,
              quantity: 2.0,
              unitPrice: 150.0,
              explicitBatchId: batch.id,
              sellingMode: 'sheets',
            ),
          ],
          subtotal: 300.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 300.0,
        );

        final stats = await db.getBusinessOverviewStats();
        expect(stats.medicinesSold, closeTo(20.0, 0.001));
        expect(stats.totalSalesAmount, closeTo(300.0, 0.001));
        expect(stats.costOfGoodsSold, closeTo(200.0, 0.001));
        expect(stats.netProfit, closeTo(100.0, 0.001));

        final cogsPoints = await db.getBusinessOverviewChartData(
          metricKey: 'cost_of_medicines_sold',
          interval: 'daily',
        );
        final totalChartCogs = cogsPoints.fold<double>(
          0.0,
          (sum, p) => sum + p.value,
        );
        expect(totalChartCogs, closeTo(200.0, 0.001));

        final soldPoints = await db.getBusinessOverviewChartData(
          metricKey: 'medicines_sold',
          interval: 'daily',
        );
        final totalChartSold = soldPoints.fold<double>(
          0.0,
          (sum, p) => sum + p.value,
        );
        expect(totalChartSold, closeTo(20.0, 0.001));

        final profitPoints = await db.getBusinessOverviewChartData(
          metricKey: 'total_profit',
          interval: 'daily',
        );
        final totalChartProfit = profitPoints.fold<double>(
          0.0,
          (sum, p) => sum + p.value,
        );
        expect(totalChartProfit, closeTo(100.0, 0.001));
      },
    );

    test(
      '7. deletePurchasesDataTransaction normalizes midnight date bounds and trims settled supplier_payments FIFO',
      () async {
        final suppId = await db.addSupplier(
          name: 'Apex Pharma Distributors',
          phone: '9876543210',
          address: 'Hyderabad',
        );
        final medId = await db.addMedicineWithInitialStock(
          name: 'Supplier Ledger Med',
          placement: 'S1',
          soldAs: 'units',
          sellingPrice: 20.0,
          unitsPerSheet: 1,
          minStockThreshold: 5.0,
          initialQuantity: 0.0,
        );

        // Old purchase on 2026-01-10 at 00:00:00 (date-only midnight): ₹10,000 owed
        await db.recordPurchaseTransaction(
          supplierId: suppId,
          invoiceNumber: 'INV-OLD',
          medicineId: medId,
          batchNumber: 'B-OLD',
          expiryDate: DateTime(2028, 1, 31),
          quantity: 100,
          purchasePrice: 100,
          totalAmount: 10000,
          amountPaid: 0,
          amountOwed: 10000,
          purchaseDate: DateTime(2026, 1, 10, 0, 0, 0),
        );

        // Fully settle old purchase via standalone supplier_payment of ₹10,000
        await db.addSupplierPayment(
          supplierId: suppId,
          supplierName: 'Apex Pharma Distributors',
          amount: 10000,
          paymentDate: DateTime(2026, 1, 15, 12, 0, 0),
          notes: 'Settled INV-OLD',
        );

        // New purchase on 2026-02-10 at 00:00:00: ₹5,000 owed
        await db.recordPurchaseTransaction(
          supplierId: suppId,
          invoiceNumber: 'INV-NEW',
          medicineId: medId,
          batchNumber: 'B-NEW',
          expiryDate: DateTime(2028, 2, 29),
          quantity: 50,
          purchasePrice: 100,
          totalAmount: 5000,
          amountPaid: 0,
          amountOwed: 5000,
          purchaseDate: DateTime(2026, 2, 10, 0, 0, 0),
        );

        final before = await db.getSupplierSummary(suppId);
        expect(before.amountOwed, closeTo(5000.0, 0.001));

        // Delete Jan purchases passing midday start timestamp (2026-01-10 14:30)
        final deletedCount = await db.deletePurchasesDataTransaction(
          DateTime(2026, 1, 10, 14, 30, 0),
          DateTime(2026, 1, 31, 9, 0, 0),
        );
        expect(
          deletedCount,
          equals(1),
          reason:
              'Date-range deletion must normalize start to 00:00:00 so date-only purchases are deleted',
        );

        // Active ₹5,000 debt on INV-NEW must be preserved (NOT wiped to ₹0 by orphaned ₹10,000 payment!)
        final after = await db.getSupplierSummary(suppId);
        expect(after.amountOwed, closeTo(5000.0, 0.001));
      },
    );

    test(
      '8. Sanitized backup/restore preserves ownerSignature, batchSource, priceDisplayModes, uiPreferences, seen_reminders & timestamps while stripping appKvStore',
      () async {
        final suppId = await db.addSupplier(
          name: 'Medline Supply',
          phone: '9000011111',
          address: 'Bengaluru',
        );
        final medId = await db.addMedicineWithInitialStock(
          name: 'Backup Fidelity Med',
          placement: 'F1',
          soldAs: 'sheets',
          sellingPrice: 12.0,
          unitsPerSheet: 10,
          minStockThreshold: 5.0,
          initialQuantity: 0.0,
        );
        // Record purchase creating a batch with batchSource == 'purchase'
        await db.recordMultiItemPurchaseTransaction(
          supplierId: suppId,
          invoiceNumber: 'PO-999',
          items: [
            PurchaseItemEntry(
              medicineId: medId,
              batchNumber: 'PURCH-B1',
              expiryDate: DateTime(2028, 5, 31, 23, 59, 59),
              quantity: 50.0,
              purchasePrice: 8.0,
              totalAmount: 400.0,
            ),
          ],
          totalAmount: 400.0,
          amountPaid: 400.0,
          amountOwed: 0.0,
          purchaseDate: DateTime(2025, 11, 21, 0, 0, 0),
        );

        // Pin customUpdatedAt after purchase so we verify exact timestamp preservation across backup/restore
        final customUpdatedAt = DateTime(2025, 11, 20, 14, 15, 0);
        await (db.update(db.medicines)..where((m) => m.id.equals(medId))).write(
          MedicinesCompanion(updatedAt: Value(customUpdatedAt)),
        );

        final fakePngSig = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3, 4]);
        await db.saveOwnerSignatureBytes(fakePngSig);
        await db.setMedicinePriceDisplayMode(medId, 'sheets');
        await db.setOpenSellMedicineDirectly(true);
        await db.markReminderAsSeen('expiringSoon_1', 'expiringSoon');

        // Export through canonical sanitized pipeline
        final rawPayload = await db.exportBackupPayload();
        final (encodedJson, _) =
            BackupExportService.encodeBackupPayloadWithChecksum(rawPayload);
        final decoded = jsonDecode(encodedJson) as Map<String, dynamic>;
        final sanitizedPayload = decoded['payload'] as Map<String, dynamic>;

        // Licensing isolation invariant: appKvStore must remain excluded!
        expect(sanitizedPayload['appKvStore'], isNull);
        expect(sanitizedPayload['ownerSignatureConfig'], isNotNull);

        // Restore into a completely fresh database
        final freshDb = AppDatabase(NativeDatabase.memory());
        addTearDown(() async => freshDb.close());
        // Seed stale business data in freshDb to confirm restore wipes stale state cleanly
        await freshDb.setMedicinePriceDisplayMode(9999, 'sheets');
        await freshDb.markReminderAsSeen('stale_key', 'expired');

        final restored = await BackupExportService(
          freshDb,
        ).restoreFromJsonContent(encodedJson, allowDuringActivation: true);
        expect(restored, isTrue);

        // Verify all business settings & metadata survived
        final restoredSig = await freshDb.getOwnerSignatureBytes();
        expect(restoredSig, equals(fakePngSig));
        expect(await freshDb.getMedicinePriceDisplayMode(medId), equals('sheets'));
        final allModes = await freshDb.getAllMedicinePriceDisplayModes();
        expect(allModes[medId], equals('sheets'));
        expect(allModes.containsKey(9999), isFalse);
        expect(await freshDb.isOpenSellMedicineDirectlyEnabled(), isTrue);

        final restoredBatch = (await (freshDb.select(
          freshDb.batches,
        )..where((b) => b.batchNumber.equals('PURCH-B1'))).get()).single;
        expect(restoredBatch.batchSource, equals('purchase'));

        final restoredMed = (await freshDb.getMedicineById(medId))!;
        expect(
          restoredMed.updatedAt.millisecondsSinceEpoch ~/ 1000,
          equals(customUpdatedAt.millisecondsSinceEpoch ~/ 1000),
        );

        final restoredSeen = await freshDb.watchSeenReminderKeys().first;
        expect(restoredSeen.contains('expiringSoon_1'), isTrue);
        expect(restoredSeen.contains('stale_key'), isFalse);
      },
    );

    test(
      '9. deleteSupplierAndPurchases removes orphaned PendingAiInvoiceSession drafts for that supplier',
      () async {
        final suppId = await db.addSupplier(
          name: 'Temp Supplier',
          phone: '9999988888',
          address: 'Chennai',
        );
        final now = DateTime.now();
        await PendingAiInvoiceSessionStore.upsertSession(
          db,
          PendingAiInvoiceSession(
            sessionId: 'sess_orphan_1',
            supplierId: suppId,
            supplierName: 'Temp Supplier',
            createdAt: now,
            updatedAt: now,
            serializedItems: const [
              {'id': '1', 'extractedName': 'Dolo 650'},
            ],
          ),
        );
        expect(
          (await PendingAiInvoiceSessionStore.loadSessions(db)).length,
          equals(1),
        );

        await db.deleteSupplierAndPurchases(suppId);

        final remaining = await PendingAiInvoiceSessionStore.loadSessions(db);
        expect(remaining, isEmpty);
      },
    );
  });
}
