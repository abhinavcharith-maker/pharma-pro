import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/features/reports/reports_screen.dart';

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

  late Directory testTempDir;
  late AppDatabase db;

  Future<Medicine> insertMedicine({
    required String name,
    String strength = '500mg',
    String company = 'Cipla',
    String soldAs = 'units',
    int unitsPerSheet = 1,
    double sellingPrice = 10.0,
    double minStockThreshold = 5.0,
    double discountPercent = 0.0,
  }) async {
    final medId = await db.into(db.medicines).insert(
      MedicinesCompanion.insert(
        name: name,
        strength: strength,
        company: company,
        placement: 'Rack A1',
        soldAs: soldAs,
        unitsPerSheet: drift.Value(unitsPerSheet),
        sellingPrice: sellingPrice,
        minStockThreshold: minStockThreshold,
        discountPercent: drift.Value(discountPercent),
      ),
    );
    return (db.select(db.medicines)..where((m) => m.id.equals(medId)))
        .getSingle();
  }

  Future<MedicineBatch> addStockBatch({
    required int medicineId,
    required String batchNumber,
    required DateTime expiryDate,
    required double quantity,
    required double purchasePrice,
  }) async {
    final batchId = await db.addBatch(
      medicineId: medicineId,
      batchNumber: batchNumber,
      expiryDate: expiryDate,
      quantity: quantity,
      purchasePrice: purchasePrice,
    );
    return (db.select(db.batches)..where((b) => b.id.equals(batchId)))
        .getSingle();
  }

  setUp(() async {
    testTempDir =
        Directory.systemTemp.createTempSync('pharmapro_edit_sale_test_');
    PathProviderPlatform.instance = _MockPathProviderPlatform(testTempDir);
    db = AppDatabase(NativeDatabase.memory());
    await db.updateSettings(
      const StoreSettingsCompanion(
        storeName: drift.Value('Pharma Pro Plus Store'),
        phone: drift.Value('9876543210'),
        address: drift.Value('Main Road, Hyderabad'),
      ),
    );
  });

  tearDown(() async {
    await db.close();
    if (testTempDir.existsSync()) {
      testTempDir.deleteSync(recursive: true);
    }
  });

  group('DB: editSaleTransaction & getEditableBatchesForSaleItem', () {
    test(
      '1. Quantity increase deducts extra stock, preserves invoice/dates, and logs sale_edit activity',
      () async {
        final med = await insertMedicine(
          name: 'Paracetamol',
          strength: '650mg',
          sellingPrice: 12.0,
        );
        final batchA = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'PCM-A1',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 20.0,
          purchasePrice: 6.0,
        );

        final originalSale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med,
              quantity: 5.0,
              explicitBatchId: batchA.id,
              unitPrice: 12.0,
              sellingMode: 'units',
            ),
          ],
          subtotal: 60.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 60.0,
          paymentMode: 'Cash',
          patientName: 'Ravi Kumar',
        );

        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batchA.id)))
                  .getSingle())
              .quantity,
          15.0,
        );

        final editedSale = await db.editSaleTransaction(
          saleId: originalSale.id,
          items: [
            SaleEditItemRequest(
              medicineId: med.id,
              batchId: batchA.id,
              quantity: 8.0,
              unitType: 'units',
              unitPrice: 12.0,
            ),
          ],
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 96.0,
          paymentMode: 'UPI',
          patientName: 'Ravi Kumar',
          patientMobile: '9988776655',
          doctorName: 'Mehta',
        );

        // Invoice number, saleDate, and createdAt must be preserved identically
        expect(editedSale.invoiceNumber, originalSale.invoiceNumber);
        expect(editedSale.saleDate, originalSale.saleDate);
        expect(editedSale.createdAt, originalSale.createdAt);
        expect(editedSale.subtotal, 96.0);
        expect(editedSale.grandTotal, 96.0);
        expect(editedSale.paymentMode, 'UPI');
        expect(editedSale.patientMobile, '9988776655');
        expect(editedSale.doctorName, 'Mehta');

        // Batch & medicine stock reconciled: 20 - 8 = 12
        final postBatch = await (db.select(db.batches)
              ..where((b) => b.id.equals(batchA.id)))
            .getSingle();
        final postMed = await (db.select(db.medicines)
              ..where((m) => m.id.equals(med.id)))
            .getSingle();
        expect(postBatch.quantity, 12.0);
        expect(postMed.inventoryQuantity, 12.0);

        final items = await db.getSaleItemsForSale(originalSale.id);
        expect(items.length, 1);
        expect(items.first.quantitySold, 8.0);
        expect(items.first.batchId, batchA.id);
        expect(items.first.batchPurchasePrice, 6.0);
        expect(items.first.discount, 0.0);

        // Recent activities includes sale_edit entry
        final activities = await db.watchRecentActivities(limit: 10).first;
        expect(
          activities.any(
            (a) => a.actionType == 'sale_edit' && a.entityId == originalSale.id,
          ),
          isTrue,
        );
      },
    );

    test(
      '2. Quantity decrease restores surplus stock back to batch and medicine inventory',
      () async {
        final med = await insertMedicine(
          name: 'Cetirizine',
          strength: '10mg',
          sellingPrice: 10.0,
        );
        final batchA = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'CET-01',
          expiryDate: DateTime(2029, 10, 31),
          quantity: 20.0,
          purchasePrice: 4.0,
        );

        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med,
              quantity: 10.0,
              explicitBatchId: batchA.id,
              unitPrice: 10.0,
              sellingMode: 'units',
            ),
          ],
          subtotal: 100.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 100.0,
        );

        await db.editSaleTransaction(
          saleId: sale.id,
          items: [
            SaleEditItemRequest(
              medicineId: med.id,
              batchId: batchA.id,
              quantity: 4.0,
              unitType: 'units',
              unitPrice: 10.0,
            ),
          ],
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 40.0,
        );

        final postBatch = await (db.select(db.batches)
              ..where((b) => b.id.equals(batchA.id)))
            .getSingle();
        final postMed = await (db.select(db.medicines)
              ..where((m) => m.id.equals(med.id)))
            .getSingle();
        expect(postBatch.quantity, 16.0);
        expect(postMed.inventoryQuantity, 16.0);

        final stats = await db.getBusinessOverviewStats();
        expect(stats.medicinesSold, 4.0);
        expect(stats.totalSalesAmount, 40.0);
        expect(stats.costOfGoodsSold, 16.0);
      },
    );

    test(
      '3. Batch swap (Batch A -> Batch B) restores A, deducts B, and updates batchId, batchPurchasePrice & COGS',
      () async {
        final med = await insertMedicine(
          name: 'Amoxicillin',
          strength: '500mg',
          sellingPrice: 20.0,
        );
        final batchA = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'AMX-A',
          expiryDate: DateTime(2029, 6, 30),
          quantity: 10.0,
          purchasePrice: 5.0,
        );
        final batchB = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'AMX-B',
          expiryDate: DateTime(2030, 6, 30),
          quantity: 15.0,
          purchasePrice: 9.0,
        );

        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med,
              quantity: 4.0,
              explicitBatchId: batchA.id,
              unitPrice: 20.0,
              sellingMode: 'units',
            ),
          ],
          subtotal: 80.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 80.0,
        );

        final beforeStats = await db.getBusinessOverviewStats();
        expect(beforeStats.costOfGoodsSold, 20.0); // 4 * 5.0

        await db.editSaleTransaction(
          saleId: sale.id,
          items: [
            SaleEditItemRequest(
              medicineId: med.id,
              batchId: batchB.id,
              quantity: 4.0,
              unitType: 'units',
              unitPrice: 20.0,
            ),
          ],
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 80.0,
        );

        final postBatchA = await (db.select(db.batches)
              ..where((b) => b.id.equals(batchA.id)))
            .getSingle();
        final postBatchB = await (db.select(db.batches)
              ..where((b) => b.id.equals(batchB.id)))
            .getSingle();
        final postMed = await (db.select(db.medicines)
              ..where((m) => m.id.equals(med.id)))
            .getSingle();

        expect(postBatchA.quantity, 10.0); // fully restored
        expect(postBatchB.quantity, 11.0); // 15 - 4
        expect(postMed.inventoryQuantity, 21.0); // 10 + 11

        final updatedItems = await db.getSaleItemsForSale(sale.id);
        expect(updatedItems.length, 1);
        expect(updatedItems.first.batchId, batchB.id);
        expect(updatedItems.first.batchPurchasePrice, 9.0);

        final afterStats = await db.getBusinessOverviewStats();
        expect(afterStats.costOfGoodsSold, 36.0); // 4 * 9.0
        expect(afterStats.netProfit, 44.0); // 80 - 36
      },
    );

    test(
      '4. Sheets unit conversion accurately restores and deducts base units across quantity edit & batch swap',
      () async {
        final med = await insertMedicine(
          name: 'Azithromycin',
          strength: '500mg',
          soldAs: 'sheets',
          unitsPerSheet: 10,
          sellingPrice: 15.0, // 150 per sheet
        );
        final batchA = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'AZI-S1',
          expiryDate: DateTime(2029, 8, 31),
          quantity: 50.0, // 5 sheets
          purchasePrice: 8.0,
        );
        final batchB = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'AZI-S2',
          expiryDate: DateTime(2030, 8, 31),
          quantity: 40.0, // 4 sheets
          purchasePrice: 10.0,
        );

        // Sell 2 sheets (20 base units) from Batch A -> Batch A has 30 left
        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med,
              quantity: 2.0,
              explicitBatchId: batchA.id,
              unitPrice: 150.0,
              sellingMode: 'sheets',
            ),
          ],
          subtotal: 300.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 300.0,
        );

        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batchA.id)))
                  .getSingle())
              .quantity,
          30.0,
        );

        // Edit to 3 sheets (30 base units) on Batch A -> Batch A becomes 20
        await db.editSaleTransaction(
          saleId: sale.id,
          items: [
            SaleEditItemRequest(
              medicineId: med.id,
              batchId: batchA.id,
              quantity: 3.0,
              unitType: 'sheets',
              unitPrice: 150.0,
            ),
          ],
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 450.0,
        );

        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batchA.id)))
                  .getSingle())
              .quantity,
          20.0,
        );
        expect(
          (await (db.select(db.medicines)..where((m) => m.id.equals(med.id)))
                  .getSingle())
              .inventoryQuantity,
          60.0, // 20 + 40
        );

        // Swap to 1 sheet (10 base units) on Batch B -> Batch A restored to 50, Batch B becomes 30
        await db.editSaleTransaction(
          saleId: sale.id,
          items: [
            SaleEditItemRequest(
              medicineId: med.id,
              batchId: batchB.id,
              quantity: 1.0,
              unitType: 'sheets',
              unitPrice: 150.0,
            ),
          ],
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 150.0,
        );

        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batchA.id)))
                  .getSingle())
              .quantity,
          50.0,
        );
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batchB.id)))
                  .getSingle())
              .quantity,
          30.0,
        );
        expect(
          (await (db.select(db.medicines)..where((m) => m.id.equals(med.id)))
                  .getSingle())
              .inventoryQuantity,
          80.0,
        );

        final stats = await db.getBusinessOverviewStats();
        expect(stats.medicinesSold, 10.0); // 1 sheet * 10 unitsPerSheet
        expect(stats.costOfGoodsSold, 100.0); // 10 units * 10.0 purchasePrice
      },
    );

    test(
      '5. Item removal restores removed medicine stock; empty items list throws cleanly with full rollback',
      () async {
        final med1 = await insertMedicine(
          name: 'Dolo',
          strength: '650mg',
          sellingPrice: 5.0,
        );
        final med2 = await insertMedicine(
          name: 'Pantop',
          strength: '40mg',
          sellingPrice: 15.0,
        );
        final batch1 = await addStockBatch(
          medicineId: med1.id,
          batchNumber: 'DOLO-1',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 30.0,
          purchasePrice: 2.0,
        );
        final batch2 = await addStockBatch(
          medicineId: med2.id,
          batchNumber: 'PAN-1',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 20.0,
          purchasePrice: 7.0,
        );

        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med1,
              quantity: 5.0,
              explicitBatchId: batch1.id,
              unitPrice: 5.0,
              sellingMode: 'units',
            ),
            CartItemSaleRequest(
              medicine: med2,
              quantity: 4.0,
              explicitBatchId: batch2.id,
              unitPrice: 15.0,
              sellingMode: 'units',
            ),
          ],
          subtotal: 85.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 85.0,
        );

        // Reject empty list cleanly
        await expectLater(
          () => db.editSaleTransaction(
            saleId: sale.id,
            items: const [],
            discountAmount: 0.0,
            taxAmount: 0.0,
            grandTotal: 0.0,
          ),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('A sale must contain at least one item.'),
            ),
          ),
        );

        // Remove med2 while keeping med1
        await db.editSaleTransaction(
          saleId: sale.id,
          items: [
            SaleEditItemRequest(
              medicineId: med1.id,
              batchId: batch1.id,
              quantity: 5.0,
              unitType: 'units',
              unitPrice: 5.0,
            ),
          ],
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 25.0,
        );

        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batch1.id)))
                  .getSingle())
              .quantity,
          25.0,
        );
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batch2.id)))
                  .getSingle())
              .quantity,
          20.0, // fully restored
        );
        expect(
          (await (db.select(db.medicines)..where((m) => m.id.equals(med2.id)))
                  .getSingle())
              .inventoryQuantity,
          20.0, // fully restored
        );
        final remainingItems = await db.getSaleItemsForSale(sale.id);
        expect(remainingItems.length, 1);
        expect(remainingItems.first.medicineId, med1.id);
      },
    );

    test(
      '6. Insufficient stock throws InsufficientStockException and completely rolls back Step 1 restoration',
      () async {
        final med1 = await insertMedicine(
          name: 'Metformin',
          strength: '500mg',
          sellingPrice: 8.0,
        );
        final med2 = await insertMedicine(
          name: 'Atorvastatin',
          strength: '10mg',
          sellingPrice: 14.0,
        );
        final batch1 = await addStockBatch(
          medicineId: med1.id,
          batchNumber: 'MET-1',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 10.0,
          purchasePrice: 4.0,
        );
        final batch2 = await addStockBatch(
          medicineId: med2.id,
          batchNumber: 'ATO-1',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 6.0,
          purchasePrice: 7.0,
        );

        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med1,
              quantity: 4.0,
              explicitBatchId: batch1.id,
              unitPrice: 8.0,
              sellingMode: 'units',
            ),
            CartItemSaleRequest(
              medicine: med2,
              quantity: 3.0,
              explicitBatchId: batch2.id,
              unitPrice: 14.0,
              sellingMode: 'units',
            ),
          ],
          subtotal: 74.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 74.0,
          patientName: 'Initial Patient',
        );

        // Pre-edit stocks: batch1 = 6, batch2 = 3
        // Request 7 on batch2 (post-restore max is 6) -> must throw & roll back BOTH items
        await expectLater(
          () => db.editSaleTransaction(
            saleId: sale.id,
            items: [
              SaleEditItemRequest(
                medicineId: med1.id,
                batchId: batch1.id,
                quantity: 2.0,
                unitType: 'units',
                unitPrice: 8.0,
              ),
              SaleEditItemRequest(
                medicineId: med2.id,
                batchId: batch2.id,
                quantity: 7.0,
                unitType: 'units',
                unitPrice: 14.0,
              ),
            ],
            discountAmount: 0.0,
            taxAmount: 0.0,
            grandTotal: 114.0,
            patientName: 'Should Not Persist',
          ),
          throwsA(isA<InsufficientStockException>()),
        );

        // Verify ZERO partial corruption across batches, medicines, sale, and sale_items
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batch1.id)))
                  .getSingle())
              .quantity,
          6.0,
        );
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batch2.id)))
                  .getSingle())
              .quantity,
          3.0,
        );
        expect(
          (await (db.select(db.medicines)..where((m) => m.id.equals(med1.id)))
                  .getSingle())
              .inventoryQuantity,
          6.0,
        );
        expect(
          (await (db.select(db.medicines)..where((m) => m.id.equals(med2.id)))
                  .getSingle())
              .inventoryQuantity,
          3.0,
        );
        final persistedSale = await (db.select(db.sales)
              ..where((s) => s.id.equals(sale.id)))
            .getSingle();
        expect(persistedSale.patientName, 'Initial Patient');
        expect(persistedSale.grandTotal, 74.0);

        final persistedItems = await db.getSaleItemsForSale(sale.id);
        expect(persistedItems.length, 2);
        expect(
          persistedItems.firstWhere((i) => i.medicineId == med1.id).quantitySold,
          4.0,
        );
        expect(
          persistedItems.firstWhere((i) => i.medicineId == med2.id).quantitySold,
          3.0,
        );
      },
    );

    test(
      '7. Expired-batch boundary: allows keeping/decreasing original expired batch, blocks increasing qty or switching to another expired batch',
      () async {
        final med = await insertMedicine(
          name: 'Ibuprofen',
          strength: '400mg',
          sellingPrice: 10.0,
        );
        final batchOrig = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'IBU-ORIG',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 10.0,
          purchasePrice: 5.0,
        );
        final batchOtherExpired = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'IBU-EXP-OTHER',
          expiryDate: DateTime(2020, 1, 31),
          quantity: 10.0,
          purchasePrice: 4.0,
        );
        final batchFresh = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'IBU-FRESH',
          expiryDate: DateTime(2030, 12, 31),
          quantity: 15.0,
          purchasePrice: 6.0,
        );

        // Complete sale while batchOrig is still unexpired (5 units sold, 5 remain in DB)
        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med,
              quantity: 5.0,
              explicitBatchId: batchOrig.id,
              unitPrice: 10.0,
              sellingMode: 'units',
            ),
          ],
          subtotal: 50.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 50.0,
          patientName: 'Old Name',
        );

        // Simulate time passing: batchOrig is now expired
        await (db.update(db.batches)..where((b) => b.id.equals(batchOrig.id)))
            .write(BatchesCompanion(expiryDate: drift.Value(DateTime(2021, 5, 31))));

        // 7a. Keeping exact same expired batch with same qty (5) while editing metadata & discount -> ALLOWED
        final editedMetadata = await db.editSaleTransaction(
          saleId: sale.id,
          items: [
            SaleEditItemRequest(
              medicineId: med.id,
              batchId: batchOrig.id,
              quantity: 5.0,
              unitType: 'units',
              unitPrice: 10.0,
            ),
          ],
          overallDiscountPercent: 10.0,
          discountAmount: 5.0,
          taxAmount: 0.0,
          grandTotal: 45.0,
          patientName: 'Updated Name',
        );
        expect(editedMetadata.patientName, 'Updated Name');
        expect(editedMetadata.grandTotal, 45.0);
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batchOrig.id)))
                  .getSingle())
              .quantity,
          5.0,
        );

        // 7b. Increasing qty on the expired batch (5 -> 6, even though batch has 5 extra units) -> BLOCKED & ROLLED BACK
        await expectLater(
          () => db.editSaleTransaction(
            saleId: sale.id,
            items: [
              SaleEditItemRequest(
                medicineId: med.id,
                batchId: batchOrig.id,
                quantity: 6.0,
                unitType: 'units',
                unitPrice: 10.0,
              ),
            ],
            discountAmount: 0.0,
            taxAmount: 0.0,
            grandTotal: 60.0,
          ),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString().toLowerCase(),
              'message',
              contains('expired'),
            ),
          ),
        );
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batchOrig.id)))
                  .getSingle())
              .quantity,
          5.0,
        );

        // 7c. Switching to a DIFFERENT expired batch -> BLOCKED & ROLLED BACK
        await expectLater(
          () => db.editSaleTransaction(
            saleId: sale.id,
            items: [
              SaleEditItemRequest(
                medicineId: med.id,
                batchId: batchOtherExpired.id,
                quantity: 5.0,
                unitType: 'units',
                unitPrice: 10.0,
              ),
            ],
            discountAmount: 0.0,
            taxAmount: 0.0,
            grandTotal: 50.0,
          ),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString().toLowerCase(),
              'message',
              contains('expired'),
            ),
          ),
        );
        expect(
          (await (db.select(db.batches)
                    ..where((b) => b.id.equals(batchOtherExpired.id)))
                  .getSingle())
              .quantity,
          10.0,
        );

        // 7d. Decreasing qty on the same expired batch (5 -> 3) -> ALLOWED (restores 2 units)
        await db.editSaleTransaction(
          saleId: sale.id,
          items: [
            SaleEditItemRequest(
              medicineId: med.id,
              batchId: batchOrig.id,
              quantity: 3.0,
              unitType: 'units',
              unitPrice: 10.0,
            ),
          ],
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 30.0,
        );
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batchOrig.id)))
                  .getSingle())
              .quantity,
          7.0, // 5 + 2 returned
        );

        // 7e. Switching away from expired batchOrig to fresh unexpired batchFresh -> ALLOWED
        await db.editSaleTransaction(
          saleId: sale.id,
          items: [
            SaleEditItemRequest(
              medicineId: med.id,
              batchId: batchFresh.id,
              quantity: 4.0,
              unitType: 'units',
              unitPrice: 10.0,
            ),
          ],
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 40.0,
        );
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batchOrig.id)))
                  .getSingle())
              .quantity,
          10.0, // 7 + 3 returned
        );
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batchFresh.id)))
                  .getSingle())
              .quantity,
          11.0, // 15 - 4
        );
      },
    );

    test(
      '8. getEditableBatchesForSaleItem returns active unexpired batches plus currentBatchId even at 0 stock',
      () async {
        final med = await insertMedicine(name: 'Vitamin D3', strength: '60K');
        final assignedZeroBatch = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'VD3-ZERO-ASSIGNED',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 0.0,
          purchasePrice: 10.0,
        );
        final activeBatch = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'VD3-ACTIVE',
          expiryDate: DateTime(2030, 12, 31),
          quantity: 12.0,
          purchasePrice: 11.0,
        );
        final unassignedZeroBatch = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'VD3-ZERO-OTHER',
          expiryDate: DateTime(2029, 11, 30),
          quantity: 0.0,
          purchasePrice: 10.0,
        );
        final expiredUnassignedBatch = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'VD3-EXP-OTHER',
          expiryDate: DateTime(2020, 6, 30),
          quantity: 8.0,
          purchasePrice: 9.0,
        );

        final editable = await db.getEditableBatchesForSaleItem(
          med.id,
          assignedZeroBatch.id,
        );
        final editableIds = editable.map((b) => b.id).toSet();

        expect(editableIds.contains(assignedZeroBatch.id), isTrue);
        expect(editableIds.contains(activeBatch.id), isTrue);
        expect(editableIds.contains(unassignedZeroBatch.id), isFalse);
        expect(editableIds.contains(expiredUnassignedBatch.id), isFalse);
      },
    );

    test(
      '9. Manual finalTotal override, patient/doctor autocomplete upsert, display-only discountPercent, and FIFO edit',
      () async {
        final med = await insertMedicine(
          name: 'Zincovit',
          strength: 'Tab',
          sellingPrice: 25.0,
          discountPercent: 5.0,
        );
        final olderBatch = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'ZIN-OLD',
          expiryDate: DateTime(2029, 5, 31),
          quantity: 6.0,
          purchasePrice: 12.0,
        );
        final newerBatch = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'ZIN-NEW',
          expiryDate: DateTime(2030, 5, 31),
          quantity: 10.0,
          purchasePrice: 14.0,
        );

        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med,
              quantity: 2.0,
              explicitBatchId: olderBatch.id,
              unitPrice: 25.0,
              discountPercent: 5.0,
              sellingMode: 'units',
            ),
          ],
          subtotal: 50.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 50.0,
        );

        // Edit using FIFO (batchId: null) for 8 units (consumes all 6 of olderBatch + 2 of newerBatch)
        final updated = await db.editSaleTransaction(
          saleId: sale.id,
          items: [
            SaleEditItemRequest(
              medicineId: med.id,
              batchId: null,
              quantity: 8.0,
              unitType: 'units',
              unitPrice: 25.0,
              discountPercent: 5.0,
            ),
          ],
          overallDiscountPercent: 5.0,
          discountAmount: 10.0,
          taxAmount: 0.0,
          grandTotal: 190.0,
          finalTotal: 185.0, // manual override
          paymentMode: 'Card',
          patientName: 'Sita Devi',
          patientMobile: '9123456789',
          doctorName: 'Ananya Rao',
        );

        expect(updated.grandTotal, 185.0);
        expect(updated.subtotal, 200.0);
        expect(updated.discountAmount, 10.0);
        expect(updated.overallDiscountPercent, 5.0);
        expect(updated.paymentMode, 'Card');

        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(olderBatch.id)))
                  .getSingle())
              .quantity,
          0.0,
        );
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(newerBatch.id)))
                  .getSingle())
              .quantity,
          8.0,
        );

        final fifoItems = await db.getSaleItemsForSale(sale.id);
        expect(fifoItems.length, 2);
        for (final fi in fifoItems) {
          // Display-only medicine discount rule
          expect(fi.discount, 0.0);
          expect(fi.discountPercent, 5.0);
        }

        // Autocomplete upserted
        final matchedPatients = await db.searchPatients('Sita');
        expect(matchedPatients.any((p) => p.name == 'Sita Devi'), isTrue);
        final matchedDoctors = await db.searchDoctors('Ananya');
        expect(matchedDoctors.any((d) => d.name == 'Ananya Rao'), isTrue);
      },
    );

    test(
      '13. Duplicate patient & doctor names with blank mobile succeed without StateError',
      () async {
        final med = await insertMedicine(
          name: 'Combiflam',
          strength: 'Tab',
          sellingPrice: 10.0,
        );
        final batch = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'CMB-01',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 15.0,
          purchasePrice: 5.0,
        );

        // Seed duplicate patient names with different mobiles and duplicate doctor names
        await db.into(db.patients).insert(
          PatientsCompanion.insert(
            name: 'Ravi',
            mobile: const drift.Value('9000000001'),
          ),
        );
        await db.into(db.patients).insert(
          PatientsCompanion.insert(
            name: 'Ravi',
            mobile: const drift.Value('9000000002'),
          ),
        );
        await db.into(db.doctors).insert(DoctorsCompanion.insert(name: 'Sharma'));
        await db.into(db.doctors).insert(DoctorsCompanion.insert(name: 'Sharma'));

        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med,
              quantity: 2.0,
              explicitBatchId: batch.id,
              unitPrice: 10.0,
              sellingMode: 'units',
            ),
          ],
          subtotal: 20.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 20.0,
          patientName: 'Original',
        );

        // Editing with duplicate patient name + blank mobile and duplicate doctor name must not throw
        final updated = await db.editSaleTransaction(
          saleId: sale.id,
          items: [
            SaleEditItemRequest(
              medicineId: med.id,
              batchId: batch.id,
              quantity: 3.0,
              unitType: 'units',
              unitPrice: 10.0,
            ),
          ],
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 30.0,
          patientName: 'Ravi',
          patientMobile: '',
          doctorName: 'Sharma',
        );

        expect(updated.patientName, 'Ravi');
        expect(updated.patientMobile, isNull);
        expect(updated.doctorName, 'Sharma');
        expect(updated.grandTotal, 30.0);
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batch.id)))
                  .getSingle())
              .quantity,
          12.0,
        );
      },
    );

    test(
      '14. Batch ownership mismatch is blocked even when a later line item uses the batch true medicine',
      () async {
        final med1 = await insertMedicine(
          name: 'Omez',
          strength: '20mg',
          sellingPrice: 10.0,
        );
        final med2 = await insertMedicine(
          name: 'Rantac',
          strength: '150mg',
          sellingPrice: 8.0,
        );
        final batch1 = await addStockBatch(
          medicineId: med1.id,
          batchNumber: 'OMZ-1',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 10.0,
          purchasePrice: 4.0,
        );
        final batch2 = await addStockBatch(
          medicineId: med2.id,
          batchNumber: 'RAN-1',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 10.0,
          purchasePrice: 3.0,
        );

        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med1,
              quantity: 2.0,
              explicitBatchId: batch1.id,
              unitPrice: 10.0,
              sellingMode: 'units',
            ),
            CartItemSaleRequest(
              medicine: med2,
              quantity: 2.0,
              explicitBatchId: batch2.id,
              unitPrice: 8.0,
              sellingMode: 'units',
            ),
          ],
          subtotal: 36.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 36.0,
        );

        // Pass med1 with batch2 (wrong medicine!) followed by med2 with batch2 (true owner)
        await expectLater(
          () => db.editSaleTransaction(
            saleId: sale.id,
            items: [
              SaleEditItemRequest(
                medicineId: med1.id,
                batchId: batch2.id,
                quantity: 2.0,
                unitType: 'units',
                unitPrice: 10.0,
              ),
              SaleEditItemRequest(
                medicineId: med2.id,
                batchId: batch2.id,
                quantity: 2.0,
                unitType: 'units',
                unitPrice: 8.0,
              ),
            ],
            discountAmount: 0.0,
            taxAmount: 0.0,
            grandTotal: 36.0,
          ),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('does not belong to'),
            ),
          ),
        );

        // Full atomic rollback: both batches remain at 8
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batch1.id)))
                  .getSingle())
              .quantity,
          8.0,
        );
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batch2.id)))
                  .getSingle())
              .quantity,
          8.0,
        );
      },
    );
  });

  group('UI: ReportsScreen Sales History Edit Transaction Flow', () {
    testWidgets(
      '10. Edit Transaction modal updates quantity, swaps batch, updates customer/payment/discount & persists to DB',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final med = await insertMedicine(
          name: 'Crocin Advance',
          strength: '500mg',
          sellingPrice: 10.0,
        );
        final batchA = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'CRO-A1',
          expiryDate: DateTime(2029, 6, 30),
          quantity: 10.0,
          purchasePrice: 5.0,
        );
        final batchB = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'CRO-B2',
          expiryDate: DateTime(2030, 8, 31),
          quantity: 20.0,
          purchasePrice: 6.0,
        );

        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med,
              quantity: 4.0,
              explicitBatchId: batchA.id,
              unitPrice: 10.0,
              sellingMode: 'units',
            ),
          ],
          subtotal: 40.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 40.0,
          paymentMode: 'Cash',
          patientName: 'Arjun',
          patientMobile: '9000011111',
          doctorName: 'Verma',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
            ],
            child: const MaterialApp(home: ReportsScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Open sale detail modal sheet
        final invoiceFinder = find.text(sale.invoiceNumber);
        expect(invoiceFinder, findsOneWidget);
        await tester.tap(invoiceFinder);
        await tester.pumpAndSettle();

        // Tap Edit Transaction
        final editBtn = find.byKey(const Key('btn_edit_sale_transaction'));
        expect(editBtn, findsOneWidget);
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        // Effective available stock on Batch A should show 10 (6 in DB + 4 held by this sale)
        expect(find.textContaining('Avail: 10 units'), findsWidgets);

        // Swap batch from CRO-A1 -> CRO-B2
        final batchDropdown = find.byKey(const ValueKey('dropdown_edit_item_batch_0'));
        expect(batchDropdown, findsOneWidget);
        await tester.tap(batchDropdown);
        await tester.pumpAndSettle();

        final batchBOption = find.textContaining('CRO-B2').last;
        await tester.tap(batchBOption);
        await tester.pumpAndSettle();

        // Update quantity from 4 -> 6
        final qtyField = find.byKey(const ValueKey('input_edit_item_qty_0'));
        await tester.enterText(qtyField, '6');
        await tester.pump();

        // Update Patient Name, Payment Mode -> UPI, Overall Discount -> 10%
        await tester.enterText(
          find.byKey(const Key('input_edit_sale_patient_name')),
          'Arjun Reddy',
        );
        await tester.enterText(
          find.byKey(const Key('input_edit_sale_discount_percent')),
          '10',
        );
        await tester.pump();

        // Final Total should auto-update to 6 * 10 = 60 - 10% = 54.00
        final finalTotalWidget = tester.widget<TextFormField>(
          find.byKey(const Key('input_edit_sale_final_total')),
        );
        expect(finalTotalWidget.controller?.text, '54.00');

        // Select UPI chip
        final upiChip = find.byKey(const ValueKey('chip_edit_payment_UPI'));
        await tester.ensureVisible(upiChip);
        await tester.tap(upiChip);
        await tester.pump();

        // Save changes
        final saveBtn = find.byKey(const Key('btn_save_edit_sale_transaction'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        // Verify DB updates
        final postBatchA = await (db.select(db.batches)
              ..where((b) => b.id.equals(batchA.id)))
            .getSingle();
        final postBatchB = await (db.select(db.batches)
              ..where((b) => b.id.equals(batchB.id)))
            .getSingle();
        expect(postBatchA.quantity, 10.0); // restored
        expect(postBatchB.quantity, 14.0); // 20 - 6

        final updatedSale = await (db.select(db.sales)
              ..where((s) => s.id.equals(sale.id)))
            .getSingle();
        expect(updatedSale.patientName, 'Arjun Reddy');
        expect(updatedSale.paymentMode, 'UPI');
        expect(updatedSale.overallDiscountPercent, 10.0);
        expect(updatedSale.grandTotal, 54.0);

        // Detail sheet immediately reflects updated batch & patient
        expect(find.textContaining('Batch: CRO-B2'), findsOneWidget);
        expect(find.text('Arjun Reddy'), findsOneWidget);
      },
    );

    testWidgets(
      '11. Edit Transaction dialog displays inline error on InsufficientStockException and preserves DB state',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final med = await insertMedicine(
          name: 'Calpol',
          strength: '500mg',
          sellingPrice: 8.0,
        );
        final batchA = await addStockBatch(
          medicineId: med.id,
          batchNumber: 'CAL-01',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 10.0,
          purchasePrice: 4.0,
        );

        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med,
              quantity: 4.0,
              explicitBatchId: batchA.id,
              unitPrice: 8.0,
              sellingMode: 'units',
            ),
          ],
          subtotal: 32.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 32.0,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
            ],
            child: const MaterialApp(home: ReportsScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        await tester.tap(find.text(sale.invoiceNumber));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_edit_sale_transaction')));
        await tester.pumpAndSettle();

        // Enter 15 (> effective max of 10)
        await tester.enterText(
          find.byKey(const ValueKey('input_edit_item_qty_0')),
          '15',
        );
        await tester.pump();

        await tester.tap(find.byKey(const Key('btn_save_edit_sale_transaction')));
        await tester.pumpAndSettle();

        // Inline error banner is displayed and dialog remains open
        expect(find.byKey(const Key('edit_sale_error_banner')), findsOneWidget);
        expect(find.textContaining('Insufficient Stock'), findsWidgets);

        // DB remains completely intact (6 units left in batchA)
        final postBatch = await (db.select(db.batches)
              ..where((b) => b.id.equals(batchA.id)))
            .getSingle();
        expect(postBatch.quantity, 6.0);
      },
    );

    testWidgets(
      '12. Edit Transaction dialog allows removing a line item when >1 items exist and restores its stock on save',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final med1 = await insertMedicine(
          name: 'Montair',
          strength: '10mg',
          sellingPrice: 15.0,
        );
        final med2 = await insertMedicine(
          name: 'Shelcal',
          strength: '500mg',
          sellingPrice: 10.0,
        );
        final batch1 = await addStockBatch(
          medicineId: med1.id,
          batchNumber: 'MON-1',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 12.0,
          purchasePrice: 8.0,
        );
        final batch2 = await addStockBatch(
          medicineId: med2.id,
          batchNumber: 'SHE-1',
          expiryDate: DateTime(2029, 12, 31),
          quantity: 15.0,
          purchasePrice: 5.0,
        );

        final sale = await db.completeSaleTransaction(
          items: [
            CartItemSaleRequest(
              medicine: med1,
              quantity: 2.0,
              explicitBatchId: batch1.id,
              unitPrice: 15.0,
              sellingMode: 'units',
            ),
            CartItemSaleRequest(
              medicine: med2,
              quantity: 3.0,
              explicitBatchId: batch2.id,
              unitPrice: 10.0,
              sellingMode: 'units',
            ),
          ],
          subtotal: 60.0,
          discountAmount: 0.0,
          taxAmount: 0.0,
          grandTotal: 60.0,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
            ],
            child: const MaterialApp(home: ReportsScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        await tester.tap(find.text(sale.invoiceNumber));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_edit_sale_transaction')));
        await tester.pumpAndSettle();

        // Both remove buttons exist when 2 items are present
        expect(find.byKey(const ValueKey('btn_remove_edit_item_0')), findsOneWidget);
        expect(find.byKey(const ValueKey('btn_remove_edit_item_1')), findsOneWidget);

        // Remove second item (Shelcal)
        await tester.tap(find.byKey(const ValueKey('btn_remove_edit_item_1')));
        await tester.pumpAndSettle();

        // Only 1 item remains, so its remove button is hidden
        expect(find.byKey(const ValueKey('btn_remove_edit_item_0')), findsNothing);

        // Final total auto-updated to 30.00
        final finalTotalField = tester.widget<TextFormField>(
          find.byKey(const Key('input_edit_sale_final_total')),
        );
        expect(finalTotalField.controller?.text, '30.00');

        await tester.tap(find.byKey(const Key('btn_save_edit_sale_transaction')));
        await tester.pumpAndSettle();

        // Batch 2 fully restored to 15, Batch 1 stays at 10
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batch1.id)))
                  .getSingle())
              .quantity,
          10.0,
        );
        expect(
          (await (db.select(db.batches)..where((b) => b.id.equals(batch2.id)))
                  .getSingle())
              .quantity,
          15.0,
        );
        final savedItems = await db.getSaleItemsForSale(sale.id);
        expect(savedItems.length, 1);
        expect(savedItems.first.medicineId, med1.id);
      },
    );
  });
}
