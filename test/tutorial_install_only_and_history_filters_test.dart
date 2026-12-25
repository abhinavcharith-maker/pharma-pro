import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pharmacy_pro/core/config/activation_config.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/models/activation_models.dart';
import 'package:pharmacy_pro/core/providers/app_providers.dart';
import 'package:pharmacy_pro/core/services/activation_service.dart';
import 'package:pharmacy_pro/core/services/entitlement_storage.dart';
import 'package:pharmacy_pro/core/services/onboarding_tutorial_service.dart';
import 'package:pharmacy_pro/core/utils/indian_date_formatter.dart';
import 'package:pharmacy_pro/features/stock_management/widgets/medicine_history_tab_view.dart';

Future<({int medicineId, DateTime today, DateTime olderDay})> _seedHistoryData(
  AppDatabase db,
) async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day, 10, 30);
  final olderDay = DateTime(
    now.year,
    now.month,
    now.day,
    14,
    0,
  ).subtract(const Duration(days: 15));

  final medId = await db
      .into(db.medicines)
      .insert(
        MedicinesCompanion.insert(
          name: 'Dolo 650',
          strength: '650mg',
          company: 'Micro Labs',
          placement: 'Rack A1',
          soldAs: 'sheets',
          unitsPerSheet: const drift.Value(15),
          sellingPrice: 2.0,
          minStockThreshold: 10.0,
          inventoryQuantity: const drift.Value(120.0),
          hasEverBeenStocked: const drift.Value(true),
        ),
      );

  final apolloSupplierId = await db
      .into(db.suppliers)
      .insert(
        SuppliersCompanion.insert(
          name: 'Apollo Wholesale',
          phone: '9876500001',
          address: 'Hyderabad',
          gstin: const drift.Value('36AAAAA0001A1Z5'),
        ),
      );
  final medPlusSupplierId = await db
      .into(db.suppliers)
      .insert(
        SuppliersCompanion.insert(
          name: 'MedPlus Agency',
          phone: '9876500002',
          address: 'Bengaluru',
          gstin: const drift.Value('29BBBBB0002B1Z6'),
        ),
      );

  final apolloBatchId = await db
      .into(db.batches)
      .insert(
        BatchesCompanion.insert(
          medicineId: medId,
          batchNumber: 'APL-TODAY-01',
          expiryDate: today.add(const Duration(days: 365)),
          quantity: 60.0,
          purchasePrice: const drift.Value(1.5),
          batchSource: const drift.Value('purchase'),
        ),
      );
  final medPlusBatchId = await db
      .into(db.batches)
      .insert(
        BatchesCompanion.insert(
          medicineId: medId,
          batchNumber: 'MED-OLD-02',
          expiryDate: olderDay.add(const Duration(days: 365)),
          quantity: 60.0,
          purchasePrice: const drift.Value(1.4),
          batchSource: const drift.Value('purchase'),
        ),
      );

  // Purchase 1: Apollo Wholesale on today
  final apolloPurchaseId = await db
      .into(db.purchases)
      .insert(
        PurchasesCompanion.insert(
          supplierId: apolloSupplierId,
          invoiceNumber: 'PO-APL-01',
          totalAmount: 150.0,
          amountPaid: 150.0,
          amountOwed: 0.0,
          purchaseDate: drift.Value(today),
        ),
      );
  await db
      .into(db.purchaseItems)
      .insert(
        PurchaseItemsCompanion.insert(
          purchaseId: apolloPurchaseId,
          medicineId: medId,
          batchId: drift.Value(apolloBatchId),
          batchNumber: 'APL-TODAY-01',
          expiryDate: today.add(const Duration(days: 365)),
          quantity: 100.0,
          purchasePrice: 1.5,
          totalAmount: 150.0,
        ),
      );

  // Purchase 2: MedPlus Agency on olderDay (15 days ago)
  final medPlusPurchaseId = await db
      .into(db.purchases)
      .insert(
        PurchasesCompanion.insert(
          supplierId: medPlusSupplierId,
          invoiceNumber: 'PO-MED-02',
          totalAmount: 140.0,
          amountPaid: 140.0,
          amountOwed: 0.0,
          purchaseDate: drift.Value(olderDay),
        ),
      );
  await db
      .into(db.purchaseItems)
      .insert(
        PurchaseItemsCompanion.insert(
          purchaseId: medPlusPurchaseId,
          medicineId: medId,
          batchId: drift.Value(medPlusBatchId),
          batchNumber: 'MED-OLD-02',
          expiryDate: olderDay.add(const Duration(days: 365)),
          quantity: 100.0,
          purchasePrice: 1.4,
          totalAmount: 140.0,
        ),
      );

  // Sale 1: linked to Apollo batch on today
  final saleApolloId = await db
      .into(db.sales)
      .insert(
        SalesCompanion.insert(
          invoiceNumber: 'INV-APL-01',
          saleDate: drift.Value(today),
          subtotal: 30.0,
          grandTotal: 30.0,
          patientName: const drift.Value('Ravi Kumar'),
          patientMobile: const drift.Value('9900112233'),
        ),
      );
  await db
      .into(db.saleItems)
      .insert(
        SaleItemsCompanion.insert(
          saleId: saleApolloId,
          medicineId: medId,
          batchId: drift.Value(apolloBatchId),
          medicineName: 'Dolo 650',
          strength: '650mg',
          quantitySold: 15.0,
          unitType: 'sheets',
          unitPrice: 2.0,
          subtotal: 30.0,
          total: 30.0,
        ),
      );

  // Sale 2: linked to MedPlus batch on olderDay (15 days ago)
  final saleMedPlusId = await db
      .into(db.sales)
      .insert(
        SalesCompanion.insert(
          invoiceNumber: 'INV-MED-02',
          saleDate: drift.Value(olderDay),
          subtotal: 30.0,
          grandTotal: 30.0,
          patientName: const drift.Value('Sita Devi'),
          patientMobile: const drift.Value('9900445566'),
        ),
      );
  await db
      .into(db.saleItems)
      .insert(
        SaleItemsCompanion.insert(
          saleId: saleMedPlusId,
          medicineId: medId,
          batchId: drift.Value(medPlusBatchId),
          medicineName: 'Dolo 650',
          strength: '650mg',
          quantitySold: 15.0,
          unitType: 'sheets',
          unitPrice: 2.0,
          subtotal: 30.0,
          total: 30.0,
        ),
      );

  return (medicineId: medId, today: today, olderDay: olderDay);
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
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('Onboarding tutorial shows ONLY on initial install / reinstall', () {
    test(
      'Fresh install starts tutorial once; subsequent expiry/connectivity resets never re-trigger',
      () async {
        final container = ProviderContainer(
          overrides: [databaseProvider.overrideWithValue(db)],
        );
        addTearDown(container.dispose);

        expect(await OnboardingTutorialService.isEligible(db), isTrue);

        final started = await OnboardingTutorialService.startTutorialIfEligible(
          container,
          db,
        );
        expect(started, isTrue);
        expect(
          container.read(onboardingTutorialStepProvider),
          OnboardingTutorialStep.settingsButton,
        );
        expect(
          await db.getKeyValue(OnboardingTutorialService.kvTutorialShownOnce),
          'true',
        );

        // Calling startTutorialIfEligible again while active or after completion is a no-op
        await OnboardingTutorialService.completeTutorial(container, db: db);
        expect(
          container.read(onboardingTutorialStepProvider),
          OnboardingTutorialStep.none,
        );

        // Simulate Keystore read failure / cache reset during internet reconnect or subscription renewal
        EntitlementStorage.clearMemoryCache();
        await EntitlementStorage.setOnboardingTutorialStatus(
          OnboardingTutorialStatus.notStarted,
        );
        await EntitlementStorage.setPharmacyOnboardingCompleted(false);

        expect(await OnboardingTutorialService.isEligible(db), isFalse);
        final retriggered =
            await OnboardingTutorialService.startTutorialIfEligible(
              container,
              db,
            );
        expect(retriggered, isFalse);
        expect(
          container.read(onboardingTutorialStepProvider),
          OnboardingTutorialStep.none,
        );
      },
    );

    test(
      'Renewing / re-activating via recordActivationSuccess preserves completed & skipped tutorial state',
      () async {
        final container = ProviderContainer(
          overrides: [databaseProvider.overrideWithValue(db)],
        );
        addTearDown(container.dispose);

        await OnboardingTutorialService.skipTutorial(container, db: db);
        expect(
          await EntitlementStorage.getOnboardingTutorialStatus(),
          OnboardingTutorialStatus.skipped,
        );
        expect(await EntitlementStorage.isPharmacyOnboardingCompleted(), isTrue);

        await EntitlementStorage.saveInstallationId('inst-renew-001');
        final renewedEntitlement = Entitlement(
          customerId: 'CUST-RENEW-01',
          customerName: 'Apollo Test Care',
          accountType: 'PAID',
          planType: 'SUBSCRIPTION',
          isPermanent: false,
          status: 'ACTIVE',
          installationId: 'inst-renew-001',
          entitlementId: 'ent-renew-01',
          issuedAt: DateTime.now().toUtc().toIso8601String(),
          subscriptionExpiresAt: DateTime.now()
              .toUtc()
              .add(const Duration(days: 30))
              .toIso8601String(),
          appName: ActivationConfig.appName,
          signature: 'sig-renew',
        );

        await ActivationService.recordActivationSuccess(
          db,
          requestId: 'req-renew-1',
          customerId: 'CUST-RENEW-01',
          customerName: 'Apollo Test Care',
          activatedAt: DateTime.now().toUtc().toIso8601String(),
          accountType: 'PAID',
          entitlement: renewedEntitlement,
          entitlementToken: 'tok-renew',
        );

        expect(
          await EntitlementStorage.getOnboardingTutorialStatus(),
          OnboardingTutorialStatus.skipped,
        );
        expect(await EntitlementStorage.isPharmacyOnboardingCompleted(), isTrue);
        expect(await OnboardingTutorialService.isEligible(db), isFalse);
      },
    );

    test(
      'Existing pharmacy with custom profile or operational data is never eligible',
      () async {
        // Case A: Custom store profile in settings even with empty EntitlementStorage
        await db.getSettings();
        await db.updateSettings(
          const StoreSettingsCompanion(
            storeName: drift.Value('Sri Sai Medicals'),
            ownerName: drift.Value('Ramesh'),
            phone: drift.Value('9988776655'),
            address: drift.Value('MG Road'),
          ),
        );
        expect(await OnboardingTutorialService.isEligible(db), isFalse);

        // Case B: Fresh DB with default profile name, but purchase/sale rows exist
        final db2 = AppDatabase(NativeDatabase.memory());
        addTearDown(db2.close);
        await EntitlementStorage.setOnboardingTutorialStatus(
          OnboardingTutorialStatus.notStarted,
        );
        await EntitlementStorage.setPharmacyOnboardingCompleted(false);
        await _seedHistoryData(db2);
        expect(await OnboardingTutorialService.isEligible(db2), isFalse);
      },
    );
  });

  group('Medicine History supplier search & date filters', () {
    test(
      'AppDatabase filters purchases and linked sales by supplier name and date range',
      () async {
        final seeded = await _seedHistoryData(db);

        // All records unfiltered
        final allP = await db.getPurchaseHistoryForMedicine(seeded.medicineId);
        final allS = await db.getSalesHistoryForMedicine(seeded.medicineId);
        expect(allP.length, 2);
        expect(allS.length, 2);

        // Search supplier name "Apollo": matches PO-APL-01 and linked INV-APL-01
        final apolloP = await db.getPurchaseHistoryForMedicine(
          seeded.medicineId,
          query: 'apollo',
        );
        final apolloS = await db.getSalesHistoryForMedicine(
          seeded.medicineId,
          query: 'apollo',
        );
        expect(apolloP.map((e) => e.purchase.invoiceNumber), ['PO-APL-01']);
        expect(apolloS.map((e) => e.sale.invoiceNumber), ['INV-APL-01']);

        // Filter single older date: matches MedPlus purchase & sale
        final oldDayOnlyP = await db.getPurchaseHistoryForMedicine(
          seeded.medicineId,
          startDate: seeded.olderDay,
          endDate: seeded.olderDay,
        );
        final oldDayOnlyS = await db.getSalesHistoryForMedicine(
          seeded.medicineId,
          startDate: seeded.olderDay,
          endDate: seeded.olderDay,
        );
        expect(oldDayOnlyP.map((e) => e.purchase.invoiceNumber), ['PO-MED-02']);
        expect(oldDayOnlyS.map((e) => e.sale.invoiceNumber), ['INV-MED-02']);

        // Intersection: today + MedPlus query -> empty
        final conflictP = await db.getPurchaseHistoryForMedicine(
          seeded.medicineId,
          startDate: seeded.today,
          endDate: seeded.today,
          query: 'MedPlus',
        );
        expect(conflictP, isEmpty);
      },
    );

    testWidgets(
      'MedicineHistoryTabView renders second search bar & date filters and filters Purchases, Sales, and All',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final seeded = (await tester.runAsync(() => _seedHistoryData(db)))!;

        Future<void> flushDbAndPump() async {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)),
          );
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)),
          );
          await tester.pump();
        }

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(
              home: Scaffold(body: MedicineHistoryTabView()),
            ),
          ),
        );
        await flushDbAndPump();

        // Tap Dolo 650 in recent medicines list
        await tester.tap(find.text('Dolo 650').first);
        await tester.pump();
        await flushDbAndPump();

        // Verify secondary search bar, date controls, and All/Purchases/Sales switcher exist
        expect(
          find.byKey(const Key('input_history_detail_search')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('chip_history_today')), findsOneWidget);
        expect(find.byKey(const Key('btn_history_date_filter')), findsOneWidget);
        expect(find.byKey(const Key('segmented_history_type')), findsOneWidget);

        expect(find.text('All (4)'), findsOneWidget);
        expect(find.text('Purchases (2)'), findsOneWidget);
        expect(find.text('Sales (2)'), findsOneWidget);
        expect(find.text('PO: PO-APL-01'), findsOneWidget);
        expect(find.text('PO: PO-MED-02'), findsOneWidget);
        expect(find.text('Inv #INV-APL-01'), findsOneWidget);
        expect(find.text('Inv #INV-MED-02'), findsOneWidget);

        // Search supplier name in secondary search bar
        final detailSearchField = find.descendant(
          of: find.byKey(const Key('input_history_detail_search')),
          matching: find.byType(TextField),
        );
        await tester.enterText(detailSearchField, 'Apollo');
        await tester.pump(const Duration(milliseconds: 300));
        await flushDbAndPump();

        expect(find.text('All (2)'), findsOneWidget);
        expect(find.text('Purchases (1)'), findsOneWidget);
        expect(find.text('Sales (1)'), findsOneWidget);
        expect(find.text('PO: PO-APL-01'), findsOneWidget);
        expect(find.text('Inv #INV-APL-01'), findsOneWidget);
        expect(find.text('PO: PO-MED-02'), findsNothing);
        expect(find.text('Inv #INV-MED-02'), findsNothing);

        // Switch to Purchases only
        await tester.tap(find.text('Purchases (1)'));
        await tester.pumpAndSettle();
        expect(find.text('PO: PO-APL-01'), findsOneWidget);
        expect(find.text('Inv #INV-APL-01'), findsNothing);

        // Switch to Sales only
        await tester.tap(find.text('Sales (1)'));
        await tester.pumpAndSettle();
        expect(find.text('Inv #INV-APL-01'), findsOneWidget);
        expect(find.text('PO: PO-APL-01'), findsNothing);

        // Switch back to All combined
        await tester.tap(find.text('All (2)'));
        await tester.pumpAndSettle();
        expect(find.text('PO: PO-APL-01'), findsOneWidget);
        expect(find.text('Inv #INV-APL-01'), findsOneWidget);

        // Clear search filter
        await tester.tap(find.byKey(const Key('btn_clear_history_filters')));
        await tester.pump();
        await flushDbAndPump();
        expect(find.text('All (4)'), findsOneWidget);

        // Filter by Today preset
        await tester.tap(find.byKey(const Key('chip_history_today')));
        await tester.pump();
        await flushDbAndPump();
        expect(find.text('All (2)'), findsOneWidget);
        expect(find.text('PO: PO-APL-01'), findsOneWidget);
        expect(find.text('PO: PO-MED-02'), findsNothing);

        // Filter via custom Date Range dialog for olderDay only
        await tester.tap(find.byKey(const Key('btn_history_date_filter')));
        await tester.pumpAndSettle();
        expect(find.text('Custom Date Range'), findsOneWidget);
        final formattedOld = IndianDateFormatter.format(seeded.olderDay);
        final dialogInputs = find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextFormField),
        );
        await tester.enterText(dialogInputs.at(0), formattedOld);
        await tester.enterText(dialogInputs.at(1), formattedOld);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply Range'));
        await tester.pump();
        await flushDbAndPump();

        expect(find.text('All (2)'), findsOneWidget);
        expect(find.text('PO: PO-MED-02'), findsOneWidget);
        expect(find.text('Inv #INV-MED-02'), findsOneWidget);
        expect(find.text('PO: PO-APL-01'), findsNothing);
      },
    );
  });
}
