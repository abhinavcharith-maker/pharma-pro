import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/core/services/error_recovery_service.dart';
import 'package:pharmacy_pro/features/purchases/new_purchase_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('New Purchase Order Screen — Redesigned Layout & Payment Verification', () {
    late AppDatabase db;

    setUp(() {
      DebounceLock.release('open_confirm_purchase_dialog');
      db = AppDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    final dummySupplier = SupplierSummary(
      supplier: Supplier(
        id: 1,
        name: 'Apex Pharma Distributors',
        phone: '9876543210',
        address: 'Wholesale Market',
        createdAt: DateTime.now(),
      ),
      totalPurchased: 5000,
      amountPaid: 3000,
      amountOwed: 2000,
      purchaseCount: 5,
    );

    Widget createTestWidget({SupplierSummary? supplier}) {
      return ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          purchaseMedicinesStreamProvider.overrideWith(
            (ref) => Stream.value(const <MedicineWithStock>[]),
          ),
          supplierSummariesStreamProvider.overrideWith(
            (ref) => Stream.value([dummySupplier]),
          ),
        ],
        child: MaterialApp(
          home: NewPurchaseScreen(initialSupplier: supplier),
        ),
      );
    }

    testWidgets(
      'Requirements 1, 2, 3 & 5: Purchase Screen mirrors Sell Medicine UI with Search and Supplier Header',
      (tester) async {
        await tester.pumpWidget(createTestWidget(supplier: dummySupplier));
        await tester.pumpAndSettle();

        // 1. Verify AppBar title is supplier name [Apex Pharma Distributors]
        expect(find.text('Apex Pharma Distributors'), findsOneWidget);

        // 2. Verify redundant banner below header is NOT displayed (§1)
        expect(find.text('SUPPLIER'), findsNothing);

        // 3. Verify medicine search bar exists
        expect(
          find.widgetWithText(TextField, 'Search Medicine *'),
          findsOneWidget,
        );

        // 4. In empty search state with 0 medicines, 'Create New Medicine Profile' is provided
        expect(find.text('Create New Medicine Profile'), findsOneWidget);
      },
    );

    testWidgets(
      'Requirements 12 & 13: Payment confirmation sheet - Total, Paid (editable), dynamic Pending',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PurchasePaymentConfirmationSheet(
                supplier: dummySupplier,
                totalAmount: 10000.0,
                itemCount: 2,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify Total Amount display
        expect(find.textContaining('TOTAL AMOUNT'), findsOneWidget);
        expect(find.byKey(const Key('input_purchase_total_amount')), findsOneWidget);

        // Verify Paid Amount input field
        final paidAmountField = find.byKey(const Key('input_purchase_paid_amount'));
        expect(paidAmountField, findsOneWidget);

        // Default: Paid amount equals total amount, so Pending is ₹0.00
        expect(find.text('PENDING AMOUNT (Fully Paid)'), findsOneWidget);
        expect(find.text('₹0.00'), findsOneWidget);

        // Enter Partial Paid Amount = 7000
        await tester.enterText(paidAmountField, '7000');
        await tester.pumpAndSettle();

        // Pending updates dynamically to ₹3,000.00
        expect(find.text('PENDING AMOUNT'), findsOneWidget);
        expect(find.text('₹3,000.00'), findsOneWidget);

        // Enter Fully Paid Amount = 10000
        await tester.enterText(paidAmountField, '10000');
        await tester.pumpAndSettle();

        // Pending updates back to ₹0.00 (Fully Paid)
        expect(find.text('PENDING AMOUNT (Fully Paid)'), findsOneWidget);
        expect(find.text('₹0.00'), findsOneWidget);

        // Enter Overpaid Amount = 12000
        await tester.enterText(paidAmountField, '12000');
        await tester.pumpAndSettle();

        // Validation warning appears
        expect(
          find.textContaining('cannot exceed total bill amount'),
          findsOneWidget,
        );

        // Confirm button is present
        expect(find.text('CONFIRM ORDER'), findsOneWidget);
      },
    );

    testWidgets(
      'Manual Purchase Confirm Order requires mandatory Invoice Number and Purchase Date (date-only UI, midnight in DB)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final seeded = await tester.runAsync(() async {
          final supId = await db.addSupplier(
            name: 'Apex Pharma Distributors',
            phone: '9876543210',
            address: 'Wholesale Market',
          );
          final sup = await (db.select(db.suppliers)
                ..where((s) => s.id.equals(supId)))
              .getSingle();
          final medId = await db.addMedicineWithInitialStock(
            name: 'Crocin 650',
            placement: 'Rack A1',
            soldAs: 'sheets',
            unitsPerSheet: 15,
            sellingPrice: 3.0,
            minStockThreshold: 10.0,
            initialQuantity: 0.0,
          );
          final med = (await db.getMedicineById(medId))!;
          return (
            supplierSummary: SupplierSummary(
              supplier: sup,
              purchaseCount: 0,
              totalPurchased: 0,
              amountPaid: 0,
              amountOwed: 0,
            ),
            medicine: med,
          );
        });

        final cartItem = PurchaseCartItem(
          medicine: seeded!.medicine,
          batchNumber: 'CRC-101',
          expiryDate: DateTime(2028, 12, 31),
          sheets: 4,
          units: 0,
          totalUnits: 60.0,
          unitRate: 2.0,
          sheetRate: 30.0,
          lineTotal: 120.0,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: NewPurchaseScreen(
                initialSupplier: seeded.supplierSummary,
                cartItems: [cartItem],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap bottom Confirm Order -> opens ConfirmPurchaseOrderDialog
        await tester.tap(find.byKey(const Key('btn_purchase_confirm_order')));
        await tester.pumpAndSettle();

        // Mandatory fields start empty (no generated PO- ID or current date)
        final invWidget = tester.widget<TextFormField>(
          find.byKey(const Key('input_purchase_invoice_number')),
        );
        expect(invWidget.controller?.text, isEmpty);
        expect(find.text('Tap to select purchase date'), findsOneWidget);

        // Attempt confirm with both empty -> blocks submission and shows both errors
        await tester.tap(
          find.byKey(const Key('btn_confirm_purchase_order_commit')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Please enter the invoice number'), findsOneWidget);
        expect(
          find.text('Please select the purchase date'),
          findsOneWidget,
        );
        final purchasesBefore = await tester.runAsync(
          () => db.select(db.purchases).get(),
        );
        expect(purchasesBefore, isEmpty);

        // Enter Invoice Number only -> still blocked until purchase date is selected
        await tester.enterText(
          find.byKey(const Key('input_purchase_invoice_number')),
          'MAN-INV-9001',
        );
        await tester.tap(
          find.byKey(const Key('btn_confirm_purchase_order_commit')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Please enter the invoice number'), findsNothing);
        expect(
          find.text('Please select the purchase date'),
          findsOneWidget,
        );

        // Select Purchase Date via DatePicker only (no TimePicker)
        await tester.tap(
          find.byKey(const Key('btn_select_purchase_date_time')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK').last); // confirm DatePicker
        await tester.pumpAndSettle();
        expect(find.text('Tap to select purchase date'), findsNothing);
        expect(find.textContaining('12:00 AM'), findsNothing);

        // Confirm Order now commits cleanly with entered Invoice Number and date-only display!
        await tester.tap(
          find.byKey(const Key('btn_confirm_purchase_order_commit')),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 400)),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('12:00 AM'), findsNothing);

        final saved = await tester.runAsync(() async {
          final purchases = await db.select(db.purchases).get();
          final history = await db.getPurchaseHistoryForMedicine(
            seeded.medicine.id,
          );
          return (purchases: purchases, history: history);
        });
        expect(saved!.purchases, hasLength(1));
        expect(saved.purchases.single.invoiceNumber, equals('MAN-INV-9001'));
        expect(saved.purchases.single.invoiceNumber.startsWith('PO-'), isFalse);
        expect(saved.purchases.single.purchaseDate.hour, equals(0));
        expect(saved.purchases.single.purchaseDate.minute, equals(0));
        expect(saved.purchases.single.purchaseDate.second, equals(0));
        expect(saved.history, hasLength(1));
        expect(
          saved.history.single.purchase.invoiceNumber,
          equals('MAN-INV-9001'),
        );
        expect(
          saved.history.single.purchase.purchaseDate,
          equals(saved.purchases.single.purchaseDate),
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'NewPurchaseScreen pre-fills AI bill invoice number and date on Confirm Order, stores midnight without showing 12:00 AM',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final seeded = await tester.runAsync(() async {
          final supId = await db.addSupplier(
            name: 'Sun Wholesale',
            phone: '9988776655',
            address: 'Hyderabad',
          );
          final sup = await (db.select(db.suppliers)
                ..where((s) => s.id.equals(supId)))
              .getSingle();
          final medId = await db.addMedicineWithInitialStock(
            name: 'Dolo 650',
            placement: 'Rack B1',
            soldAs: 'sheets',
            unitsPerSheet: 15,
            sellingPrice: 2.5,
            minStockThreshold: 10.0,
            initialQuantity: 0.0,
          );
          final med = (await db.getMedicineById(medId))!;
          return (
            supplierSummary: SupplierSummary(
              supplier: sup,
              purchaseCount: 0,
              totalPurchased: 0,
              amountPaid: 0,
              amountOwed: 0,
            ),
            medicine: med,
          );
        });

        final billDate = DateTime(2026, 11, 15);
        final cartItem = PurchaseCartItem(
          medicine: seeded!.medicine,
          batchNumber: 'DL-2026',
          expiryDate: DateTime(2028, 10, 31),
          sheets: 2,
          units: 0,
          totalUnits: 30.0,
          unitRate: 1.5,
          sheetRate: 22.5,
          lineTotal: 45.0,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: NewPurchaseScreen(
                initialSupplier: seeded.supplierSummary,
                cartItems: [cartItem],
                initialInvoiceNumber: 'AI-BILL-771',
                initialPurchaseDate: DateTime(2026, 11, 15, 11, 20),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_purchase_confirm_order')));
        await tester.pumpAndSettle();
        expect(find.text('15 Nov 2026'), findsOneWidget);
        expect(find.textContaining('12:00 AM'), findsNothing);
        await tester.tap(
          find.byKey(const Key('btn_confirm_purchase_order_commit')),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 400)),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('12:00 AM'), findsNothing);

        final history = await tester.runAsync(
          () => db.getPurchaseHistoryForMedicine(seeded.medicine.id),
        );
        expect(history, hasLength(1));
        expect(history!.single.purchase.invoiceNumber, equals('AI-BILL-771'));
        expect(history.single.purchase.purchaseDate, equals(billDate));

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
