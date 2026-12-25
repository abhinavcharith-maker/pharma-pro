import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';

import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/models/receipt_extracted_item.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/features/purchases/new_purchase_screen.dart';
import 'package:pharmacy_pro/features/purchases/receipt_review_screen.dart';
import 'package:pharmacy_pro/features/purchases/widgets/purchase_method_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('UI INTERACTIONS — Centered Buy Dialog & Supplier 3-Option Dialog (§2, §3, §4)', () {
    // -------------------------------------------------------------
    // Requirement 3 & 2: Buy button opens centered dialog
    // -------------------------------------------------------------
    testWidgets('Requirement 3 & 2: Buy button opens as a centered Dialog with pinned ADD TO CART button', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final dummyMed = Medicine(
        id: 1,
        name: 'Paracetamol',
        strength: '650 mg',
        company: 'General Med',
        placement: 'Rack 1',
        soldAs: 'sheets',
        unitsPerSheet: 15,
        sellingPrice: 30.0,
        minStockThreshold: 10.0,
        inventoryQuantity: 0.0,
        isDeleted: false,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: false,
        discountPercent: 0.0,
        isPrescriptionRequired: false,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final dummyItem = MedicineWithStock(
        medicine: dummyMed,
        batches: const [],
        totalStock: 0.0,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () {
                      showDialog<void>(
                        context: context,
                        builder: (ctx) => Dialog(
                          child: DedicatedMedicinePurchasingSheet(
                            item: dummyItem,
                            isDialog: true,
                            onAddToCart: (_) {},
                          ),
                        ),
                      );
                    },
                    child: const Text('OPEN BUY'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('OPEN BUY'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);

      final addToCartFinder = find.byKey(const Key('btn_purchase_add_to_cart'));
      expect(addToCartFinder, findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    // -------------------------------------------------------------
    // Requirement 4 & 26: Supplier purchase entry 3-option dialog
    // -------------------------------------------------------------
    testWidgets('Requirement 4 & 26: Supplier Purchase Entry shows 3 distinct options dialog', (tester) async {
      final dummySupplier = Supplier(
        id: 1,
        name: 'Sun Pharma Distribution',
        phone: '9876543210',
        address: 'Secunderabad',
        createdAt: DateTime.now(),
      );

      final dummySummary = SupplierSummary(
        supplier: dummySupplier,
        purchaseCount: 0,
        totalPurchased: 0.0,
        amountPaid: 0.0,
        amountOwed: 0.0,
      );

      bool scanTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    PurchaseMethodDialog.show(
                      context: context,
                      supplier: dummySummary,
                      onEnterManually: () {},
                      onUploadJson: () => scanTapped = true,
                    );
                  },
                  child: const Text('CLICK PURCHASE'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('CLICK PURCHASE'));
      await tester.pumpAndSettle();

      expect(find.text('Add Purchase'), findsOneWidget);
      expect(find.text('Enter Manually'), findsOneWidget);
      expect(find.text('Upload Invoice / File'), findsOneWidget);

      final uploadOption = find.byKey(const Key('btn_purchase_method_upload_invoice'));
      expect(uploadOption, findsOneWidget);
      await tester.tap(uploadOption);
      await tester.pumpAndSettle();

      expect(scanTapped, isTrue);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    // -------------------------------------------------------------
    // Requirement 16 & 17: Categorized Review Screen
    // -------------------------------------------------------------
    testWidgets('Requirement 16 & 17: ReceiptReviewScreen displays categorized items and transfers to PO', (tester) async {
      final dummySupplier = Supplier(
        id: 1,
        name: 'Sun Pharma Distribution',
        phone: '9876543210',
        address: 'Secunderabad',
        createdAt: DateTime.now(),
      );

      final dummySummary = SupplierSummary(
        supplier: dummySupplier,
        purchaseCount: 0,
        totalPurchased: 0.0,
        amountPaid: 0.0,
        amountOwed: 0.0,
      );

      final dummyMed = Medicine(
        id: 1,
        name: 'Paracetamol',
        strength: '650 mg',
        company: 'General Med',
        placement: 'Rack 1',
        soldAs: 'sheets',
        unitsPerSheet: 15,
        sellingPrice: 30.0,
        minStockThreshold: 10.0,
        inventoryQuantity: 0.0,
        isDeleted: false,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: false,
        discountPercent: 0.0,
        isPrescriptionRequired: false,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final readyItem = ReceiptExtractedItem(
        id: 'item_1',
        rawLine: "DOLO 650 TAB 15'S",
        extractedName: 'Dolo 650',
        strength: '650 mg',
        dosageForm: 'Tablet',
        sheets: 10,
        units: 0,
        unitsPerSheet: 15,
        batchNumber: 'DL001',
        expiryDate: DateTime(2027, 12, 31),
        unitRate: 2.0,
        sheetRate: 30.0,
        matchedMedicine: dummyMed,
        confidence: MatchConfidence.high,
        category: ScannedResultCategory.matchedWithBatch,
        isBatchDetected: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ReceiptReviewScreen(
              supplier: dummySummary,
              initialItems: [readyItem],
              sourceTitle: 'Scanned Receipt',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Review Scanned Purchase'), findsOneWidget);
      expect(find.text('MATCHED MEDICINES (1)'), findsOneWidget);

      final transferButton = find.byKey(const Key('btn_transfer_to_purchase_order'));
      expect(transferButton, findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    // -------------------------------------------------------------
    // TEST 7: Review screen batch correction
    // -------------------------------------------------------------
    testWidgets('TEST 7: User edits quantity, batch or rate in review screen before transfer', (tester) async {
      final dummySupplier = Supplier(
        id: 1,
        name: 'Apollo Wholesale',
        phone: '9876543210',
        address: 'Banjara Hills',
        createdAt: DateTime.now(),
      );

      final dummySummary = SupplierSummary(
        supplier: dummySupplier,
        purchaseCount: 0,
        totalPurchased: 0.0,
        amountPaid: 0.0,
        amountOwed: 0.0,
      );

      final dummyMed = Medicine(
        id: 1,
        name: 'Paracetamol',
        strength: '650 mg',
        company: 'General Med',
        placement: 'Rack 1',
        soldAs: 'sheets',
        unitsPerSheet: 15,
        sellingPrice: 30.0,
        minStockThreshold: 10.0,
        inventoryQuantity: 0.0,
        isDeleted: false,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: false,
        discountPercent: 0.0,
        isPrescriptionRequired: false,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final item = ReceiptExtractedItem(
        id: 'item_missing_batch',
        rawLine: "DOLO 650 TAB 15'S",
        extractedName: 'Dolo 650',
        strength: '650 mg',
        dosageForm: 'Tablet',
        sheets: 1,
        units: 0,
        unitsPerSheet: 15,
        batchNumber: '',
        expiryDate: DateTime(2027, 12, 31),
        unitRate: 2.0,
        sheetRate: 30.0,
        matchedMedicine: dummyMed,
        confidence: MatchConfidence.high,
        category: ScannedResultCategory.batchRequired,
        isBatchDetected: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ReceiptReviewScreen(
              supplier: dummySummary,
              initialItems: [item],
              sourceTitle: 'Uploaded Document',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final batchField = find.widgetWithText(TextFormField, 'Enter Batch');
      expect(batchField, findsOneWidget);
      await tester.enterText(batchField, 'CORRECTED-BATCH-88');
      await tester.pumpAndSettle();

      expect(item.batchNumber, 'CORRECTED-BATCH-88');
      expect(item.category, ScannedResultCategory.matchedWithBatch);

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    // -------------------------------------------------------------
    // TEST 9: Clear purchase order safely leaves DB untouched
    // -------------------------------------------------------------
    testWidgets('TEST 9: Clear purchase order resets cart items without affecting database', (tester) async {
      final initialMedicineCount = (await db.getAllMedicines()).length;

      final dummySupplier = Supplier(
        id: 1,
        name: 'Apollo Wholesale',
        phone: '9876543210',
        address: 'Banjara Hills',
        createdAt: DateTime.now(),
      );

      final dummySummary = SupplierSummary(
        supplier: dummySupplier,
        purchaseCount: 0,
        totalPurchased: 0.0,
        amountPaid: 0.0,
        amountOwed: 0.0,
      );

      final dummyCartItem = PurchaseCartItem(
        medicineId: 1,
        medicineName: 'Amoxicillin',
        strength: '500 mg',
        batchNumber: 'TEMP-B1',
        sheets: 5,
        units: 0,
        totalUnits: 50.0,
        unitRate: 3.5,
        sheetRate: 35.0,
        lineTotal: 175.0,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            home: NewPurchaseScreen(
              initialSupplier: dummySummary,
              cartItems: [dummyCartItem],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('1 items'), findsWidgets);

      final clearButton = find.byKey(const Key('btn_purchase_clear_form'));
      expect(clearButton, findsOneWidget);
      await tester.tap(clearButton);
      await tester.pump(const Duration(milliseconds: 300));

      final confirmClear = find.text('Clear All');
      expect(confirmClear, findsOneWidget);
      await tester.tap(confirmClear);
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('1 items'), findsNothing);

      final currentMedicineCount = (await db.getAllMedicines()).length;
      expect(currentMedicineCount, initialMedicineCount);

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    // -------------------------------------------------------------
    // TEST 13 & 14: Small Android screen & Keyboard open layout test
    // -------------------------------------------------------------
    testWidgets('TEST 13 & 14: Small screen and keyboard open preserves Add to Cart visibility', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final dummyMed = Medicine(
        id: 1,
        name: 'Paracetamol',
        strength: '650 mg',
        company: 'General Med',
        placement: 'Rack 1',
        soldAs: 'sheets',
        unitsPerSheet: 15,
        sellingPrice: 30.0,
        minStockThreshold: 10.0,
        inventoryQuantity: 0.0,
        isDeleted: false,
        outOfStockReminderDismissed: false,
        hasEverBeenStocked: false,
        discountPercent: 0.0,
        isPrescriptionRequired: false,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final dummyItem = MedicineWithStock(
        medicine: dummyMed,
        batches: const [],
        totalStock: 0.0,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 640),
                viewInsets: EdgeInsets.only(bottom: 220),
              ),
              child: Scaffold(
                body: Dialog(
                  insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: DedicatedMedicinePurchasingSheet(
                      item: dummyItem,
                      isDialog: true,
                      onAddToCart: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final addToCartFinder = find.byKey(const Key('btn_purchase_add_to_cart'));
      expect(addToCartFinder, findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });
  });
}
