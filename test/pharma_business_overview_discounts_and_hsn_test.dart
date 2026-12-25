import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/data/medicine_catalogue.dart';
import 'package:pharmacy_pro/core/services/hsn_search_service.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';

void main() {
  group('PharmaPro Business Overview, Discounts, and HSN Verification', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    test(
      '1. Search Priority: Medicine Name Starts With > Contains > Batch match',
      () async {
        // Create operational medicines
        // "Pantoprazole" -> starts with 'P'
        await db.addMedicineWithInitialStock(
          name: 'Pantoprazole',
          strength: '40 mg',
          company: 'Sun Pharma',
          placement: 'Rack P1',
          soldAs: 'sheets',
          unitsPerSheet: 10,
          sellingPrice: 120.0,
          minStockThreshold: 5.0,
          initialQuantity: 50.0,
          initialBatchNumber: 'PAN-101',
          initialExpiryDate: DateTime.now().add(const Duration(days: 365)),
        );

        // "Paracetamol" -> starts with 'P'
        await db.addMedicineWithInitialStock(
          name: 'Paracetamol',
          strength: '650 mg',
          company: 'Micro Labs',
          placement: 'Rack P2',
          soldAs: 'sheets',
          unitsPerSheet: 15,
          sellingPrice: 30.0,
          minStockThreshold: 10.0,
          initialQuantity: 100.0,
          initialBatchNumber: 'PARA-202',
          initialExpiryDate: DateTime.now().add(const Duration(days: 365)),
        );

        // "Amoxicillin Plus" -> contains 'P'
        await db.addMedicineWithInitialStock(
          name: 'Amoxicillin Plus',
          strength: '500 mg',
          company: 'Cipla',
          placement: 'Rack A1',
          soldAs: 'units',
          unitsPerSheet: 1,
          sellingPrice: 85.0,
          minStockThreshold: 5.0,
          initialQuantity: 30.0,
          initialBatchNumber: 'AMX-303',
          initialExpiryDate: DateTime.now().add(const Duration(days: 365)),
        );

        // "Cefixime" with batch starting with 'P' -> "P-BATCH-99"
        await db.addMedicineWithInitialStock(
          name: 'Cefixime',
          strength: '200 mg',
          company: 'Alkem',
          placement: 'Rack C1',
          soldAs: 'sheets',
          unitsPerSheet: 10,
          sellingPrice: 150.0,
          minStockThreshold: 5.0,
          initialQuantity: 20.0,
          initialBatchNumber: 'P-BATCH-99',
          initialExpiryDate: DateTime.now().add(const Duration(days: 365)),
        );

        // Search for 'P'
        final results = await db.watchSearchMedicinesWithStock('P').first;
        expect(results.isNotEmpty, isTrue);

        final names = results.map((r) => r.medicine.name).toList();

        // "Pantoprazole" and "Paracetamol" must be before contains and batch matches
        expect(names.contains('Pantoprazole'), isTrue);
        expect(names.contains('Paracetamol'), isTrue);
        expect(names.contains('Amoxicillin Plus'), isTrue);
        expect(names.contains('Cefixime'), isTrue);

        expect(
          names.indexOf('Pantoprazole') < names.indexOf('Amoxicillin Plus'),
          isTrue,
        );
        expect(
          names.indexOf('Paracetamol') < names.indexOf('Amoxicillin Plus'),
          isTrue,
        );

        // Medicine name matches must rank above "Cefixime" (whose only match is its batch)
        expect(
          names.indexOf('Pantoprazole') < names.indexOf('Cefixime'),
          isTrue,
        );
        expect(
          names.indexOf('Paracetamol') < names.indexOf('Cefixime'),
          isTrue,
        );
        expect(
          names.indexOf('Amoxicillin Plus') < names.indexOf('Cefixime'),
          isTrue,
        );

        // Batch search ranking
        final batchResults = await db
            .watchBatchesForSelling(searchQuery: 'P')
            .first;
        expect(batchResults.isNotEmpty, isTrue);
        final batchMedNames = batchResults.map((b) => b.med.name).toList();
        // Starts with medicine name comes first
        expect(
          batchMedNames.first == 'Pantoprazole' ||
              batchMedNames.first == 'Paracetamol',
          isTrue,
        );
      },
    );

    test('2. Removal of Predefined HSN/GST Defaults & Google-Assisted Search Query', () async {
      // 1. Verify default catalogue items have no hardcoded HSN/GST
      final defaultCatalogue = kCanonicalDefaultMedicineCatalogue;
      final paracetamolItem = defaultCatalogue.firstWhere(
        (m) => m.name.toLowerCase().contains('paracetamol'),
      );
      expect(paracetamolItem.hsnCode, isNull);
      expect(paracetamolItem.gstPercentage, isNull);

      final resolved = resolveCatalogueMedicineMetadata(
        name: 'Paracetamol',
        genericName: 'Paracetamol',
        category: 'Analgesic & Antipyretic',
        subcategory: 'Antipyretics & Paracetamol',
        dosageForm: 'Tablet',
      );
      expect(resolved.hsnCode, isNull);
      expect(resolved.gstPercentage, isNull);

      // 2. Google Search query construction
      final queryWithStrength = HsnSearchService.buildGoogleHsnSearchQuery(
        'Paracetamol',
        '500 mg',
      );
      expect(
        queryWithStrength,
        equals('Paracetamol 500 mg HSN code GST rate India'),
      );

      final queryWithoutStrength = HsnSearchService.buildGoogleHsnSearchQuery(
        'Pantop D',
        null,
      );
      expect(queryWithoutStrength, equals('Pantop D HSN code GST rate India'));

      // 3. URL encoding
      final encoded = Uri.encodeComponent(queryWithStrength);
      expect(encoded.contains('Paracetamol%20500%20mg'), isTrue);

      // 4. Verify existing manually entered HSN and GST in database are preserved
      await db.customStatement(
        "INSERT INTO medicines (name, strength, company, placement, sold_as, units_per_sheet, selling_price, min_stock_threshold, inventory_quantity, has_ever_been_stocked, is_deleted, hsn_code, gst_percentage, discount_percent) VALUES ('Manual Paracetamol', '500mg', 'Test Co', 'Rack', 'sheets', 10, 20.0, 5.0, 10.0, 1, 0, '3004 90 69', 12.0, 5.0)",
      );

      final row = await (db.select(
        db.medicines,
      )..where((tbl) => tbl.name.equals('Manual Paracetamol'))).getSingle();
      expect(row.hsnCode, equals('3004 90 69'));
      expect(row.gstPercentage, equals(12.0));
      expect(row.discountPercent, equals(5.0));
    });

    test('3. Medicine-Wise Discount and Overall Bill Discount 5-Step Calculation', () {
      final cartNotifier = CartNotifier(db);

      final med1 = Medicine(
        id: 1,
        name: 'Med A',
        strength: '500mg',
        company: 'Company A',
        placement: 'A1',
        soldAs: 'units',
        unitsPerSheet: 1,
        sellingPrice: 100.0,
        discountPercent: 10.0, // 10% medicine discount
        minStockThreshold: 5.0,
        inventoryQuantity: 50.0,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: true,
        isPrescriptionRequired: false,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        isDeleted: false,
      );

      final med2 = Medicine(
        id: 2,
        name: 'Med B',
        strength: '250mg',
        company: 'Company B',
        placement: 'B1',
        soldAs: 'units',
        unitsPerSheet: 1,
        sellingPrice: 200.0,
        discountPercent: 5.0, // 5% medicine discount
        minStockThreshold: 5.0,
        inventoryQuantity: 50.0,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: true,
        isPrescriptionRequired: false,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        isDeleted: false,
      );

      // Add to cart: 2 units of med1, 1 unit of med2
      // Medicine profile discounts (10%, 5%) are informational-only on slips/reports
      // and must NOT subtract from subtotal or totals.
      cartNotifier.addToCart(med1, 2, sellingMode: 'units');
      cartNotifier.addToCart(med2, 1, sellingMode: 'units');

      var state = cartNotifier.state;
      expect(state.subtotal, equals(400.0)); // Original Items Total
      expect(state.medicineDiscountsTotal, equals(0.0));
      expect(state.subtotalAfterMedicineDiscounts, equals(400.0));
      expect(state.items[0].discountPercent, equals(10.0));
      expect(state.items[1].discountPercent, equals(5.0));

      // Now apply an overall bill discount of 10%
      // 10% of 400 = 40.00
      // Net subtotal = 400 - 40 = 360.00
      cartNotifier.setOverallDiscount(10.0);
      state = cartNotifier.state;

      expect(state.overallDiscountPercent, equals(10.0));
      expect(state.overallDiscountAmount, equals(40.0));
      expect(state.grandTotal, equals(360.0));
      expect(state.discountAmount, equals(40.0));
    });

    test('4. Complete Sale Transaction records COGS, preserves informational Medicine Discount %, and applies Overall Bill Discount', () async {
      // 1. Add medicine with purchase cost and selling price
      final medId = await db.addMedicineWithInitialStock(
        name: 'Metformin',
        strength: '500 mg',
        company: 'USV Ltd',
        placement: 'Shelf M',
        soldAs: 'sheets',
        unitsPerSheet: 10,
        sellingPrice: 50.0,
        minStockThreshold: 5.0,
        purchasePrice: 25.0, // Batch purchase cost = ₹25.0
        initialQuantity: 100.0,
        initialBatchNumber: 'MET-101',
        initialExpiryDate: DateTime.now().add(const Duration(days: 365)),
        discountPercent: 10.0, // 10% medicine profile discount (informational only)
      );

      final med = await (db.select(
        db.medicines,
      )..where((tbl) => tbl.id.equals(medId))).getSingle();
      final batches = await (db.select(
        db.batches,
      )..where((tbl) => tbl.medicineId.equals(medId))).get();
      final batch = batches.first;

      // Sell 2 units with 10% informational medicine discount + 5% overall bill discount
      // Unit price = 50.0
      // 2 * 50 = 100 gross. Medicine discount (10%) does NOT subtract from item/bill total.
      // Overall discount 5% = 5.0 -> 95.0.
      final cartRequest = CartItemSaleRequest(
        medicine: med,
        quantity: 2.0,
        unitPrice: 50.0,
        discountPercent: 10.0,
        taxPercent: 0.0,
        sellingMode: 'units',
        explicitBatchId: batch.id,
      );

      final sale = await db.completeSaleTransaction(
        items: [cartRequest],
        subtotal: 100.0,
        discountAmount: 5.0,
        taxAmount: 0.0,
        grandTotal: 95.0,
        finalTotal: 95.0,
        paymentMode: 'Cash',
        overallDiscountPercent: 5.0,
      );

      expect(sale.id, isPositive);

      // Verify sale record
      final fetchedSale = await (db.select(
        db.sales,
      )..where((tbl) => tbl.id.equals(sale.id))).getSingle();
      expect(fetchedSale.overallDiscountPercent, equals(5.0));

      // Verify sale item record preserves discountPercent for slip display without deducting
      final saleItems = await (db.select(
        db.saleItems,
      )..where((tbl) => tbl.saleId.equals(sale.id))).get();
      expect(saleItems.length, equals(1));
      final item = saleItems.first;
      expect(item.discountPercent, equals(10.0));
      expect(item.discount, equals(0.0));
      expect(item.total, equals(100.0));
      expect(
        item.batchPurchasePrice,
        equals(25.0),
      ); // Preserves batch cost at time of sale

      // 5. Business Overview Stats: COGS & Net Profit
      final stats = await db.getBusinessOverviewStats();
      expect(stats.medicinesSold, equals(2.0));
      expect(stats.totalSalesAmount, equals(95.0));
      // COGS = 2 sold * 25.0 purchase price = 50.0
      expect(stats.costOfGoodsSold, equals(50.0));
      // Total Profit = Sales Revenue (95.0) - COGS (50.0) = 45.0
      expect(stats.netProfit, equals(45.0));

      // 6. Interactive Chart Data Aggregation
      final dailyChart = await db.getBusinessOverviewChartData(
        metricKey: 'total_profit',
        interval: 'daily',
      );
      expect(dailyChart.isNotEmpty, isTrue);
      expect(dailyChart.last.value, equals(45.0));

      final cogsChart = await db.getBusinessOverviewChartData(
        metricKey: 'cost_of_medicines_sold',
        interval: 'daily',
      );
      expect(cogsChart.isNotEmpty, isTrue);
      expect(cogsChart.last.value, equals(50.0));
    });

    test('5. Batch Selling Unit Selection: Sheet vs Unit converts correctly to base units', () async {
      // Medicine with 10 units per sheet
      final medId = await db.addMedicineWithInitialStock(
        name: 'Dolo 650',
        strength: '650 mg',
        company: 'Micro Labs',
        placement: 'Shelf D',
        soldAs: 'sheets',
        unitsPerSheet: 10,
        sellingPrice: 3.0, // ₹3 per individual unit
        minStockThreshold: 10.0,
        initialQuantity: 100.0, // 100 individual units in stock
        initialBatchNumber: 'DOLO-B1',
        initialExpiryDate: DateTime.now().add(const Duration(days: 365)),
      );

      final med = await (db.select(
        db.medicines,
      )..where((tbl) => tbl.id.equals(medId))).getSingle();

      // Case A: Selling 2 SHEETS -> must deduct 20 base units
      final sheetSaleItem = CartItemSaleRequest(
        medicine: med,
        quantity: 2.0,
        unitPrice: 30.0, // 10 * 3
        sellingMode: 'sheets',
      );

      await db.completeSaleTransaction(
        items: [sheetSaleItem],
        subtotal: 60.0,
        discountAmount: 0.0,
        taxAmount: 0.0,
        grandTotal: 60.0,
      );

      // Remaining stock should be 100 - 20 = 80 base units
      final medAfterSheetSale = await (db.select(
        db.medicines,
      )..where((tbl) => tbl.id.equals(medId))).getSingle();
      expect(medAfterSheetSale.inventoryQuantity, equals(80.0));

      // Case B: Selling 5 individual UNITS -> must deduct 5 base units
      final unitSaleItem = CartItemSaleRequest(
        medicine: med,
        quantity: 5.0,
        unitPrice: 3.0,
        sellingMode: 'units',
      );

      await db.completeSaleTransaction(
        items: [unitSaleItem],
        subtotal: 15.0,
        discountAmount: 0.0,
        taxAmount: 0.0,
        grandTotal: 15.0,
      );

      // Remaining stock should be 80 - 5 = 75 base units
      final medAfterUnitSale = await (db.select(
        db.medicines,
      )..where((tbl) => tbl.id.equals(medId))).getSingle();
      expect(medAfterUnitSale.inventoryQuantity, equals(75.0));
    });
  });
}
