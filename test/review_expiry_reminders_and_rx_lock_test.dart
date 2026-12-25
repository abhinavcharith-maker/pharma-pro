import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/models/receipt_extracted_item.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/core/services/error_recovery_service.dart';
import 'package:pharmacy_pro/core/services/pending_ai_invoice_session_store.dart';
import 'package:pharmacy_pro/core/services/smart_medicine_matcher.dart';
import 'package:pharmacy_pro/features/notifications/notifications_screen.dart';
import 'package:pharmacy_pro/features/purchases/receipt_review_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late AppDatabase db;

  setUp(() {
    DebounceLock.release('open_confirm_purchase_dialog');
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Future<SupplierSummary> seedSupplier(String name) async {
    final supId = await db.addSupplier(
      name: name,
      phone: '9876543210',
      address: 'Hyderabad',
    );
    final sup = await (db.select(db.suppliers)
          ..where((s) => s.id.equals(supId)))
        .getSingle();
    return SupplierSummary(
      supplier: sup,
      purchaseCount: 0,
      totalPurchased: 0,
      amountPaid: 0,
      amountOwed: 0,
    );
  }

  Future<void> scrollReviewListTo(WidgetTester tester, Finder finder) async {
    final listScrollable = find
        .descendant(
          of: find.byType(ListView).first,
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      finder,
      200.0,
      scrollable: listScrollable,
    );
    await tester.pumpAndSettle();
    if (tester.getTopLeft(finder).dy > 620) {
      await tester.drag(listScrollable, const Offset(0, -260));
      await tester.pumpAndSettle();
    }
  }

  group('Scanned Purchase Expiry Reminders & Prescription (H / H1) Rules', () {
    test(
      '1. AI-extracted and edited purchase batches appear in Expiring Soon & Expired alerts while staying excluded from Recent 10 Batches',
      () async {
        final now = DateTime.now();
        final supplier = await seedSupplier('Apollo Supply Co');

        final medId = await db.addMedicineWithInitialStock(
          name: 'Paracetamol 500',
          placement: 'Rack A1',
          soldAs: 'sheets',
          unitsPerSheet: 10,
          sellingPrice: 3.0,
          minStockThreshold: 10.0,
          initialQuantity: 0.0,
        );

        // 1. Expired batch (last month) + 2. Expiring Soon batch (current month)
        final expiredMonthEnd = DateTime(now.year, now.month, 0);
        final currentMonthEnd = DateTime(now.year, now.month + 1, 0, 23, 59, 59);

        await db.recordMultiItemPurchaseTransaction(
          supplierId: supplier.supplier.id,
          invoiceNumber: 'INV-EXP-001',
          items: [
            PurchaseItemEntry(
              medicineId: medId,
              batchNumber: 'PCM-EXP-OLD',
              expiryDate: expiredMonthEnd,
              reminderDays: 90,
              quantity: 20.0,
              purchasePrice: 1.5,
              totalAmount: 30.0,
            ),
            PurchaseItemEntry(
              medicineId: medId,
              batchNumber: 'PCM-SOON-NEW',
              expiryDate: currentMonthEnd,
              reminderDays: 90,
              quantity: 30.0,
              purchasePrice: 1.5,
              totalAmount: 45.0,
            ),
          ],
          totalAmount: 75.0,
          amountPaid: 75.0,
          amountOwed: 0.0,
          purchaseDate: DateTime(now.year, now.month, now.day),
        );

        final dbBatches = await (db.select(db.batches)
              ..where((b) => b.medicineId.equals(medId)))
            .get();
        expect(dbBatches, hasLength(2));
        expect(
          dbBatches.every((b) => b.batchSource == 'purchase'),
          isTrue,
        );

        final totalCounts = await db.watchNotificationCounts().first;
        expect(totalCounts.expired, equals(1));
        expect(totalCounts.expiringSoon, equals(1));

        final unseenCounts = await db.getUnseenNotificationCounts();
        expect(unseenCounts.expired, equals(1));
        expect(unseenCounts.expiringSoon, equals(1));

        // Recent 10 Batches still excludes purchase batches
        final recent = await db.watchRecentTenBatchesAndTrackers(limit: 10).first;
        expect(recent.any((r) => r.batchNumber == 'PCM-EXP-OLD'), isFalse);
        expect(recent.any((r) => r.batchNumber == 'PCM-SOON-NEW'), isFalse);
      },
    );

    testWidgets(
      '2. Review Scanned Purchase -> edit expiry -> NewPurchaseScreen -> Confirm shows batches in NotificationsScreen Expiring Soon & Expired',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final now = DateTime.now();
        final supplier = await tester.runAsync(
          () => seedSupplier('Medico Agencies'),
        );
        final med = await tester.runAsync(() async {
          final medId = await db.addMedicineWithInitialStock(
            name: 'Paracetamol 650',
            placement: 'Rack P1',
            soldAs: 'sheets',
            unitsPerSheet: 15,
            sellingPrice: 2.5,
            minStockThreshold: 5.0,
            initialQuantity: 0.0,
            isPrescriptionRequired: false,
          );
          return (await db.getMedicineById(medId))!;
        });

        final aiExpiredDate = DateTime(now.year, now.month, 0);
        final farFutureInitial = DateTime(now.year + 2, 6, 30);

        final items = [
          ReceiptExtractedItem(
            id: 'ai_exp_1',
            rawLine: 'PARACETAMOL 650 (AI EXPIRED)',
            extractedName: 'Paracetamol 650',
            matchedMedicine: med,
            sheets: 2,
            unitsPerSheet: 15,
            batchNumber: 'PCM-AI-EXP',
            expiryDate: aiExpiredDate,
            sheetRate: 20.0,
            unitRate: 20.0 / 15,
            confidence: MatchConfidence.high,
            category: ScannedResultCategory.matchedWithBatch,
            isBatchDetected: true,
          ),
          ReceiptExtractedItem(
            id: 'ai_soon_2',
            rawLine: 'PARACETAMOL 650 (EDITED EXPIRY)',
            extractedName: 'Paracetamol 650',
            matchedMedicine: med,
            sheets: 3,
            unitsPerSheet: 15,
            batchNumber: 'PCM-EDIT-SOON',
            expiryDate: farFutureInitial,
            sheetRate: 22.0,
            unitRate: 22.0 / 15,
            confidence: MatchConfidence.high,
            category: ScannedResultCategory.matchedWithBatch,
            isBatchDetected: true,
          ),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: ReceiptReviewScreen(
                supplier: supplier!,
                initialItems: items,
                sourceTitle: 'AI Invoice',
                invoiceNumber: 'INV-REV-808',
                invoiceDate: DateTime(now.year, now.month, now.day),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Edit the second item's Expiry Date to the current month (Expiring Soon)
        final secondExpiryField = find.byKey(
          ValueKey(
            'expiry_${items[1].hashCode}_${items[1].expiryDate?.millisecondsSinceEpoch}',
          ),
        );
        await scrollReviewListTo(tester, secondExpiryField);
        await tester.tap(secondExpiryField);
        await tester.pumpAndSettle();

        // Navigate back to current year if dialog opened on future year (now.year + 2)
        final prevYearBtn = find.byTooltip('Previous Year');
        await tester.tap(prevYearBtn);
        await tester.pumpAndSettle();
        await tester.tap(prevYearBtn);
        await tester.pumpAndSettle();

        const months = [
          'Jan',
          'Feb',
          'Mar',
          'Apr',
          'May',
          'Jun',
          'Jul',
          'Aug',
          'Sep',
          'Oct',
          'Nov',
          'Dec',
        ];
        await tester.tap(find.text(months[now.month - 1]));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('btn_confirm_month_year_expiry')));
        await tester.pumpAndSettle();

        expect(items[1].expiryDate!.year, equals(now.year));
        expect(items[1].expiryDate!.month, equals(now.month));

        // Transfer to Purchase Order -> opens NewPurchaseScreen
        await tester.tap(
          find.byKey(const Key('btn_transfer_to_purchase_order')),
        );
        await tester.pumpAndSettle();

        // Confirm Order -> ConfirmPurchaseOrderDialog (prefilled invoice + date) -> Commit
        await tester.tap(find.byKey(const Key('btn_purchase_confirm_order')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('btn_confirm_purchase_order_commit')),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 400)),
        );
        await tester.pumpAndSettle();

        final savedBatches = await tester.runAsync(
          () => db.select(db.batches).get(),
        );
        expect(savedBatches, hasLength(2));
        final notifCounts = await tester.runAsync(
          () => db.watchNotificationCounts().first,
        );
        expect(notifCounts!.expiringSoon, equals(1));
        expect(notifCounts.expired, equals(1));

        // Unmount previous flow cleanly before mounting NotificationsScreen
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));

        // Verify NotificationsScreen Expiring Soon tab shows edited batch
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('scope_expiring_soon'),
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(
              home: NotificationsScreen(
                key: ValueKey('expiringSoonTab'),
                initialCategory: 'expiringSoon',
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pumpAndSettle();
        expect(find.text('BATCH: PCM-EDIT-SOON'), findsOneWidget);
        expect(find.text('Paracetamol 650'), findsOneWidget);

        // Verify NotificationsScreen Expired tab shows AI-extracted expired batch
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('scope_expired'),
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(
              home: NotificationsScreen(
                key: ValueKey('expiredTab'),
                initialCategory: 'expired',
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pumpAndSettle();
        expect(find.text('BATCH: PCM-AI-EXP'), findsOneWidget);
        expect(find.text('Paracetamol 650'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      },
    );

    test(
      '3. SmartMedicineMatcher & PendingAiInvoiceSessionStore default unmatched items to Rx YES (H/H1) and sync matched Rx from storage',
      () async {
        await db.addMedicineWithInitialStock(
          name: 'Azithral 500',
          placement: 'Rack H',
          soldAs: 'sheets',
          unitsPerSheet: 5,
          sellingPrice: 24.0,
          minStockThreshold: 5.0,
          initialQuantity: 10.0,
          isPrescriptionRequired: true,
        );
        await db.addMedicineWithInitialStock(
          name: 'Crocin Advance',
          placement: 'Rack G',
          soldAs: 'sheets',
          unitsPerSheet: 15,
          sellingPrice: 2.0,
          minStockThreshold: 10.0,
          initialQuantity: 10.0,
          isPrescriptionRequired: false,
        );

        final matcher = SmartMedicineMatcher(db);
        final items = [
          ReceiptExtractedItem(
            id: 'm_rx',
            rawLine: 'AZITHRAL 500 TAB',
            extractedName: 'Azithral 500',
            sheets: 2,
            unitsPerSheet: 5,
            batchNumber: 'AZ1',
          ),
          ReceiptExtractedItem(
            id: 'm_otc',
            rawLine: 'CROCIN ADVANCE TAB',
            extractedName: 'Crocin Advance',
            sheets: 3,
            unitsPerSheet: 15,
            batchNumber: 'CR1',
          ),
          ReceiptExtractedItem(
            id: 'u_new',
            rawLine: 'NEW CEFIXIME 200',
            extractedName: 'New Cefixime 200',
            sheets: 4,
            unitsPerSheet: 10,
            batchNumber: 'CF1',
          ),
        ];

        final matched = await matcher.matchExtractedItems(items);
        expect(matched[0].matchedMedicine, isNotNull);
        expect(matched[0].isPrescriptionRequired, isTrue);

        expect(matched[1].matchedMedicine, isNotNull);
        expect(matched[1].isPrescriptionRequired, isFalse);

        // Unmatched defaults to YES (H / H1)
        expect(matched[2].matchedMedicine, isNull);
        expect(matched[2].isPrescriptionRequired, isTrue);

        // Toggle unmatched item to NO and verify roundtrip preservation
        matched[2].isPrescriptionRequired = false;
        final session = PendingAiInvoiceSession(
          sessionId: 'sess_rx_1',
          supplierId: 1,
          supplierName: 'Test Dist',
          createdAt: DateTime(2026, 11, 27),
          updatedAt: DateTime(2026, 11, 27),
          serializedItems:
              matched.map(PendingAiInvoiceSessionStore.serializeItem).toList(),
        );
        final hydrated = await PendingAiInvoiceSessionStore.hydrateItems(
          db,
          session,
        );
        expect(hydrated[0].isPrescriptionRequired, isTrue);
        expect(hydrated[1].isPrescriptionRequired, isFalse);
        expect(hydrated[2].isPrescriptionRequired, isFalse);
      },
    );

    testWidgets(
      '4. Review Scanned Purchase locks Rx YES/NO on matched profiles, defaults unmatched to YES (H/H1), and persists choices cleanly',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final seeded = await tester.runAsync(() async {
          final supplier = await seedSupplier('Sri Phanisai Medical');
          final rxMedId = await db.addMedicineWithInitialStock(
            name: 'Augmentin 625 Duo',
            placement: 'Rack R1',
            soldAs: 'sheets',
            unitsPerSheet: 10,
            sellingPrice: 20.0,
            minStockThreshold: 5.0,
            initialQuantity: 10.0,
            isPrescriptionRequired: true,
          );
          final otcMedId = await db.addMedicineWithInitialStock(
            name: 'Electral Powder',
            placement: 'Rack O1',
            soldAs: 'units',
            unitsPerSheet: 1,
            sellingPrice: 22.0,
            minStockThreshold: 5.0,
            initialQuantity: 10.0,
            isPrescriptionRequired: false,
          );
          final rxMed = (await db.getMedicineById(rxMedId))!;
          final otcMed = (await db.getMedicineById(otcMedId))!;
          return (supplier: supplier, rxMed: rxMed, otcMed: otcMed);
        });

        final items = [
          ReceiptExtractedItem(
            id: 'matched_rx',
            rawLine: 'AUGMENTIN 625 DUO',
            extractedName: 'Augmentin 625 Duo',
            matchedMedicine: seeded!.rxMed,
            isPrescriptionRequired: true,
            sheets: 2,
            unitsPerSheet: 10,
            batchNumber: 'AUG1',
            sheetRate: 150.0,
            unitRate: 15.0,
            confidence: MatchConfidence.high,
            category: ScannedResultCategory.matchedWithBatch,
          ),
          ReceiptExtractedItem(
            id: 'matched_otc',
            rawLine: 'ELECTRAL POWDER',
            extractedName: 'Electral Powder',
            matchedMedicine: seeded.otcMed,
            isPrescriptionRequired: false,
            units: 5,
            isIndividualUnit: true,
            unitsPerSheet: 1,
            batchNumber: 'EL1',
            unitRate: 16.0,
            confidence: MatchConfidence.high,
            category: ScannedResultCategory.matchedWithBatch,
          ),
          ReceiptExtractedItem(
            id: 'unmatched_h1',
            rawLine: 'UNMATCHED ANTIBIOTIC 250',
            extractedName: 'Unmatched Antibiotic 250',
            sheets: 4,
            unitsPerSheet: 10,
            batchNumber: 'UA1',
            sheetRate: 60.0,
            unitRate: 6.0,
            mrp: 85.0,
            category: ScannedResultCategory.unrecognized,
          ),
          ReceiptExtractedItem(
            id: 'unmatched_gen',
            rawLine: 'UNMATCHED VITAMIN CAP',
            extractedName: 'Unmatched Vitamin Cap',
            sheets: 3,
            unitsPerSheet: 10,
            batchNumber: 'UV1',
            sheetRate: 40.0,
            unitRate: 4.0,
            mrp: 60.0,
            category: ScannedResultCategory.unrecognized,
          ),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: ReceiptReviewScreen(
                supplier: seeded.supplier,
                initialItems: items,
                sourceTitle: 'AI Invoice',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1) Matched items show lock icons and cannot be changed
        expect(
          find.byKey(const Key('icon_locked_rx_matched_rx')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('icon_locked_rx_matched_otc')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('chip_review_rx_no_matched_rx')));
        await tester.pumpAndSettle();
        expect(items[0].isPrescriptionRequired, isTrue);

        await scrollReviewListTo(
          tester,
          find.byKey(const Key('chip_review_rx_yes_matched_otc')),
        );
        await tester.tap(find.byKey(const Key('chip_review_rx_yes_matched_otc')));
        await tester.pumpAndSettle();
        expect(items[1].isPrescriptionRequired, isFalse);

        // 2) Unmatched items default to YES (H / H1) and have NO lock icon
        expect(items[2].isPrescriptionRequired, isTrue);
        expect(items[3].isPrescriptionRequired, isTrue);
        await scrollReviewListTo(
          tester,
          find.byKey(const Key('box_review_rx_unmatched_h1')),
        );
        expect(
          find.byKey(const Key('icon_locked_rx_unmatched_h1')),
          findsNothing,
        );

        // Toggle second unmatched item to NO -> General Med
        await scrollReviewListTo(
          tester,
          find.byKey(const Key('chip_review_rx_no_unmatched_gen')),
        );
        await tester.tap(
          find.byKey(const Key('chip_review_rx_no_unmatched_gen')),
        );
        await tester.pumpAndSettle();
        expect(items[3].isPrescriptionRequired, isFalse);

        // Scroll back up to first unmatched item -> Create New Medicine Profile -> defaults to YES (H / H1)
        final listScrollable = find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.drag(listScrollable, const Offset(0, 600));
        await tester.pumpAndSettle();
        await scrollReviewListTo(
          tester,
          find.byKey(const Key('btn_create_new_profile_unmatched_h1')),
        );
        await tester.tap(
          find.byKey(const Key('btn_create_new_profile_unmatched_h1')),
        );
        await tester.pumpAndSettle();
        final createYesChip = tester.widget<ChoiceChip>(
          find.byKey(const Key('btn_create_med_rx_yes')),
        );
        expect(createYesChip.selected, isTrue);

        final saveBtn = find.byKey(const Key('btn_confirm_create_profile'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pumpAndSettle();

        // Newly created profile saved as H / H1 and is now locked on review card
        expect(items[2].matchedMedicine, isNotNull);
        expect(items[2].matchedMedicine!.isPrescriptionRequired, isTrue);
        expect(
          find.byKey(const Key('icon_locked_rx_unmatched_h1')),
          findsOneWidget,
        );

        // Transfer -> Auto-create remaining unmatched item ('Unmatched Vitamin Cap', toggled to NO)
        await tester.tap(
          find.byKey(const Key('btn_transfer_to_purchase_order')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('btn_confirm_auto_create_transfer')),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)),
        );
        await tester.pumpAndSettle();

        final vitMed = await tester.runAsync(
          () => db.findMedicineByIdentity('Unmatched Vitamin Cap'),
        );
        expect(vitMed, isNotNull);
        expect(vitMed!.isPrescriptionRequired, isFalse);

        final abxMed = await tester.runAsync(
          () => db.findMedicineByIdentity('Unmatched Antibiotic 250'),
        );
        expect(abxMed, isNotNull);
        expect(abxMed!.isPrescriptionRequired, isTrue);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      },
    );
  });
}
