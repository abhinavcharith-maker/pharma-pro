import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/models/activation_models.dart';
import 'package:pharmacy_pro/core/services/entitlement_storage.dart';
import 'package:pharmacy_pro/core/services/onboarding_tutorial_service.dart';
import 'package:pharmacy_pro/core/widgets/spotlight_tutorial_overlay.dart';

class MockPathProviderPlatform extends PathProviderPlatform {
  @override
  Future<String?> getApplicationSupportPath() async => '/tmp';
  @override
  Future<String?> getApplicationDocumentsPath() async => '/tmp';
  @override
  Future<String?> getTemporaryPath() async => '/tmp';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  PathProviderPlatform.instance = MockPathProviderPlatform();

  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.getSettings();
    EntitlementStorage.clearMemoryCache();
    EntitlementStorage.clearCacheForTesting();
  });

  tearDown(() async {
    await db.close();
  });

  group('Interactive Onboarding Tutorial Tests', () {
    test('1.1 Default tutorial status is notStarted', () async {
      final status = await EntitlementStorage.getOnboardingTutorialStatus();
      expect(status, equals(OnboardingTutorialStatus.notStarted));
    });

    test('1.2 Fresh installation is eligible for tutorial', () async {
      final isEligible = await OnboardingTutorialService.isEligible(db);
      expect(isEligible, isTrue);
    });

    test('1.3 Already completed or skipped tutorial is not eligible', () async {
      await EntitlementStorage.setOnboardingTutorialStatus(
        OnboardingTutorialStatus.completed,
      );
      expect(await OnboardingTutorialService.isEligible(db), isFalse);

      await EntitlementStorage.setOnboardingTutorialStatus(
        OnboardingTutorialStatus.skipped,
      );
      expect(await OnboardingTutorialService.isEligible(db), isFalse);
    });

    test('1.4 Existing pharmacy with customized name is not eligible', () async {
      await (db.update(db.storeSettings)..where((s) => s.id.equals(1))).write(
        const StoreSettingsCompanion(
          storeName: drift.Value('Apollo Meds Super'),
        ),
      );
      expect(await OnboardingTutorialService.isEligible(db), isFalse);
    });

    testWidgets('1.5 Step transitions work seamlessly via Riverpod container', (
      tester,
    ) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        container.read(onboardingTutorialStepProvider),
        equals(OnboardingTutorialStep.none),
      );

      // Start tutorial -> settingsButton
      await OnboardingTutorialService.startTutorial(container);
      expect(
        container.read(onboardingTutorialStepProvider),
        equals(OnboardingTutorialStep.settingsButton),
      );
      expect(
        await EntitlementStorage.getOnboardingTutorialStatus(),
        equals(OnboardingTutorialStatus.inProgress),
      );

      // Step 2: pharmacyForm
      OnboardingTutorialService.advanceToStep(
        container,
        OnboardingTutorialStep.pharmacyForm,
      );
      expect(
        container.read(onboardingTutorialStepProvider),
        equals(OnboardingTutorialStep.pharmacyForm),
      );

      // Step 3: saveButton
      OnboardingTutorialService.advanceToStep(
        container,
        OnboardingTutorialStep.saveButton,
      );
      expect(
        container.read(onboardingTutorialStepProvider),
        equals(OnboardingTutorialStep.saveButton),
      );

      // Step 4: backButton
      OnboardingTutorialService.advanceToStep(
        container,
        OnboardingTutorialStep.backButton,
      );
      expect(
        container.read(onboardingTutorialStepProvider),
        equals(OnboardingTutorialStep.backButton),
      );

      // Complete tutorial
      await OnboardingTutorialService.completeTutorial(container);
      expect(
        container.read(onboardingTutorialStepProvider),
        equals(OnboardingTutorialStep.none),
      );
      expect(
        await EntitlementStorage.getOnboardingTutorialStatus(),
        equals(OnboardingTutorialStatus.completed),
      );
    });

    testWidgets('1.6 Skipping tutorial marks status as skipped and clears step', (
      tester,
    ) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await OnboardingTutorialService.startTutorial(container);
      expect(
        container.read(onboardingTutorialStepProvider),
        equals(OnboardingTutorialStep.settingsButton),
      );

      await OnboardingTutorialService.skipTutorial(container);
      expect(
        container.read(onboardingTutorialStepProvider),
        equals(OnboardingTutorialStep.none),
      );
      expect(
        await EntitlementStorage.getOnboardingTutorialStatus(),
        equals(OnboardingTutorialStatus.skipped),
      );
    });

    testWidgets('1.7 SpotlightTutorialOverlay renders instructional card with skip', (
      tester,
    ) async {
      final targetKey = GlobalKey();
      bool skipped = false;
      bool nextActionTriggered = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Center(
                  child: ElevatedButton(
                    key: targetKey,
                    onPressed: () {},
                    child: const Text('Target Widget'),
                  ),
                ),
                SpotlightTutorialOverlay(
                  targetKey: targetKey,
                  stepBadge: 'Step 1 of 4',
                  title: 'Open Settings',
                  instruction: 'Tap Settings to configure your pharmacy.',
                  nextActionLabel: 'Next Step',
                  onNextAction: () => nextActionTriggered = true,
                  onSkip: () => skipped = true,
                ),
              ],
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Step 1 of 4'), findsOneWidget);
      expect(find.text('Open Settings'), findsOneWidget);
      expect(
        find.text('Tap Settings to configure your pharmacy.'),
        findsOneWidget,
      );
      expect(find.text('Skip Tutorial'), findsOneWidget);
      expect(find.text('Next Step'), findsOneWidget);

      await tester.tap(find.text('Next Step'));
      await tester.pump();
      expect(nextActionTriggered, isTrue);

      await tester.tap(find.text('Skip Tutorial'));
      await tester.pump();
      expect(skipped, isTrue);
    });

    test('1.8 Pharmacy information remains clean for manual entry on activation', () async {
      final settings = await db.getSettings();
      // Verify store name is default, and all manual fields are empty (not auto-filled from Zeron Technologies)
      expect(
        settings.storeName,
        anyOf(
          equals('Pharma Pro Plus'),
          equals('Pharma Plus'),
          equals('PharmaPro'),
        ),
      );
      expect(settings.ownerName, isEmpty);
      expect(settings.phone, isEmpty);
      expect(settings.email, isEmpty);
      expect(settings.address, isEmpty);
      expect(settings.gstNumber, isEmpty);

      // Confirm eligible for onboarding tutorial
      expect(await OnboardingTutorialService.isEligible(db), isTrue);
    });
  });

  group('Dynamic Top-20 Best-Selling Medicine Recommendation Algorithm', () {
    Future<int> insertMed(String name, double stock) async {
      return await db.into(db.medicines).insert(
            MedicinesCompanion(
              name: drift.Value(name),
              strength: const drift.Value('500mg'),
              company: const drift.Value('Pharma Inc'),
              placement: const drift.Value('Shelf A'),
              soldAs: const drift.Value('units'),
              unitsPerSheet: const drift.Value(1),
              sellingPrice: const drift.Value(10.0),
              minStockThreshold: const drift.Value(5.0),
              inventoryQuantity: drift.Value(stock),
              isDeleted: const drift.Value(false),
            ),
          );
    }

    Future<int> insertBatch(
      int medId,
      String batchNo,
      DateTime expiry,
      double qty,
    ) async {
      return await db.into(db.batches).insert(
            BatchesCompanion(
              medicineId: drift.Value(medId),
              batchNumber: drift.Value(batchNo),
              expiryDate: drift.Value(expiry),
              quantity: drift.Value(qty),
              purchasePrice: const drift.Value(8.0),
              batchSource: const drift.Value('explicit'),
              createdAt: drift.Value(DateTime.now()),
            ),
          );
    }

    Future<int> insertSaleRecord(
      int medId,
      double qtySold,
      DateTime saleDate,
    ) async {
      final saleId = await db.into(db.sales).insert(
            SalesCompanion(
              invoiceNumber: drift.Value('INV-${DateTime.now().millisecondsSinceEpoch}-${drift.Value(medId)}'),
              saleDate: drift.Value(saleDate),
              subtotal: drift.Value(qtySold * 10.0),
              taxAmount: const drift.Value(0.0),
              discountAmount: const drift.Value(0.0),
              grandTotal: drift.Value(qtySold * 10.0),
              paymentMode: const drift.Value('cash'),
            ),
          );

      await db.into(db.saleItems).insert(
            SaleItemsCompanion(
              saleId: drift.Value(saleId),
              medicineId: drift.Value(medId),
              medicineName: const drift.Value('Med Name'),
              strength: const drift.Value('500mg'),
              unitType: const drift.Value('units'),
              quantitySold: drift.Value(qtySold),
              unitPrice: const drift.Value(10.0),
              subtotal: drift.Value(qtySold * 10.0),
              total: drift.Value(qtySold * 10.0),
            ),
          );
      return saleId;
    }

    test('2.1 Empty sales database returns empty recommendations', () async {
      final m1 = await insertMed('Paracetamol', 50);
      await insertBatch(m1, 'B01', DateTime(2028, 1, 1), 50);

      final recs = await db
          .watchTopSellingMedicinesRecommendations(limit: 20)
          .first;
      expect(recs, isEmpty);
    });

    test('2.2 Primary ranking by total quantity sold across rolling 7-day period', () async {
      final now = DateTime.now();

      final m1 = await insertMed('Paracetamol', 100);
      await insertBatch(m1, 'B01', DateTime(2028, 1, 1), 100);

      final m2 = await insertMed('Pantop D', 100);
      await insertBatch(m2, 'B02', DateTime(2028, 1, 1), 100);

      final m3 = await insertMed('Cetirizine', 100);
      await insertBatch(m3, 'B03', DateTime(2028, 1, 1), 100);

      // Sell m1: 15 units (3 days ago)
      await insertSaleRecord(m1, 15, now.subtract(const Duration(days: 3)));

      // Sell m2: 45 units (5 days ago)
      await insertSaleRecord(m2, 45, now.subtract(const Duration(days: 5)));

      // Sell m3: 30 units (2 days ago)
      await insertSaleRecord(m3, 30, now.subtract(const Duration(days: 2)));

      // Sell m1: 50 units (10 days ago - EXCLUDED from 7-day rolling window)
      await insertSaleRecord(m1, 50, now.subtract(const Duration(days: 10)));

      final recs = await db
          .watchTopSellingMedicinesRecommendations(limit: 20)
          .first;

      expect(recs.length, equals(3));
      // Expected order:
      // #1: Pantop D (45 units sold)
      // #2: Cetirizine (30 units sold)
      // #3: Paracetamol (15 units sold in last 7 days)
      expect(recs[0].medicine.name, equals('Pantop D'));
      expect(recs[1].medicine.name, equals('Cetirizine'));
      expect(recs[2].medicine.name, equals('Paracetamol'));
    });

    test('2.3 Tie-breaker by last sale date when quantities sold are equal', () async {
      final now = DateTime.now();

      final m1 = await insertMed('Amoxicillin', 100);
      await insertBatch(m1, 'B01', DateTime(2028, 1, 1), 100);

      final m2 = await insertMed('Azithromycin', 100);
      await insertBatch(m2, 'B02', DateTime(2028, 1, 1), 100);

      // Both sold 20 units, but Azithromycin was sold more recently
      await insertSaleRecord(m1, 20, now.subtract(const Duration(days: 4)));
      await insertSaleRecord(m2, 20, now.subtract(const Duration(days: 1)));

      final recs = await db
          .watchTopSellingMedicinesRecommendations(limit: 20)
          .first;

      expect(recs.length, equals(2));
      expect(recs[0].medicine.name, equals('Azithromycin'));
      expect(recs[1].medicine.name, equals('Amoxicillin'));
    });

    test('2.4 Immediate Promotion: Newly completed sale jumps immediately to top (#1)', () async {
      final now = DateTime.now();

      final m1 = await insertMed('Paracetamol', 100);
      await insertBatch(m1, 'B01', DateTime(2028, 1, 1), 100);

      final m2 = await insertMed('Pantop D', 100);
      await insertBatch(m2, 'B02', DateTime(2028, 1, 1), 100);

      final m3 = await insertMed('Cetirizine', 100);
      await insertBatch(m3, 'B03', DateTime(2028, 1, 1), 100);

      // Past sales:
      // Pantop D has 50 sold
      // Cetirizine has 40 sold
      // Paracetamol has 10 sold
      await insertSaleRecord(m1, 10, now.subtract(const Duration(days: 3)));
      await insertSaleRecord(m2, 50, now.subtract(const Duration(days: 2)));
      await insertSaleRecord(m3, 40, now.subtract(const Duration(days: 1)));

      // Current top should be Pantop D
      var recs = await db
          .watchTopSellingMedicinesRecommendations(limit: 20)
          .first;
      expect(recs[0].medicine.name, equals('Pantop D'));

      // NOW: User sells Cetirizine (only 2 units)
      await insertSaleRecord(m3, 2, now);

      // Immediate promotion: Cetirizine moves to the top #1!
      recs = await db
          .watchTopSellingMedicinesRecommendations(
            promotedMedicineId: m3,
            limit: 20,
          )
          .first;
      expect(recs[0].medicine.name, equals('Cetirizine'));
    });

    test('2.5 Excludes depleted stock, deleted medicines, and expired batches', () async {
      final now = DateTime.now();

      // Depleted medicine (stock = 0)
      final m1 = await insertMed('Zero Stock Med', 0);
      await insertBatch(m1, 'B01', DateTime(2028, 1, 1), 0);
      await insertSaleRecord(m1, 20, now);

      // Expired batches only
      final m2 = await insertMed('Expired Batch Med', 50);
      await insertBatch(m2, 'B02', DateTime(2020, 1, 1), 50);
      await insertSaleRecord(m2, 30, now);

      // In-stock, unexpired medicine
      final m3 = await insertMed('Valid Active Med', 50);
      await insertBatch(m3, 'B03', DateTime(2028, 1, 1), 50);
      await insertSaleRecord(m3, 10, now);

      final recs = await db
          .watchTopSellingMedicinesRecommendations(limit: 20)
          .first;

      // Only the valid active med should appear
      expect(recs.length, equals(1));
      expect(recs[0].medicine.name, equals('Valid Active Med'));
    });

    test('2.6 Batch Search Recommendations preserves FIFO batch ordering within ranked medicines', () async {
      final now = DateTime.now();

      final m1 = await insertMed('Top Med', 100);
      // Insert 2 batches with different expiries: B_Later (2029) and B_Earlier (2027)
      await insertBatch(m1, 'B_Later', DateTime(2029, 6, 1), 60);
      await insertBatch(m1, 'B_Earlier', DateTime(2027, 3, 1), 40);

      await insertSaleRecord(m1, 50, now);

      final batchRecs = await db
          .watchTopSellingBatchesRecommendations(limit: 20)
          .first;

      expect(batchRecs.length, equals(2));
      // Earlier expiry B_Earlier must come first in FIFO order
      expect(batchRecs[0].batch.batchNumber, equals('B_Earlier'));
      expect(batchRecs[1].batch.batchNumber, equals('B_Later'));
    });
  });
}
