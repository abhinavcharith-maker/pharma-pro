import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:pharmacy_pro/core/data/medicine_catalogue.dart';
import 'package:pharmacy_pro/core/database/app_database.dart';
import 'package:pharmacy_pro/core/services/ai_invoice_service.dart';
import 'package:pharmacy_pro/core/services/notification_service.dart';
import 'package:pharmacy_pro/core/utils/indian_date_formatter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;

  setUp(() {
    NotificationService.isTestMode = true;
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('PRODUCTION UPDATE — 1. Default HSN & GST Removal', () {
    test('Default canonical catalogue items have null HSN and null GST', () {
      final catalogue = kCanonicalDefaultMedicineCatalogue;
      expect(catalogue.length, greaterThanOrEqualTo(800));

      for (final item in catalogue) {
        expect(
          item.hsnCode,
          isNull,
          reason: '${item.name} should have null HSN code',
        );
        expect(
          item.gstPercentage,
          isNull,
          reason: '${item.name} should have null GST rate',
        );
      }
    });

    test('Catalogue database query returns null HSN and GST, never defaulting to 5.0%', () async {
      // Trigger table creation & seeder
      final result = await db.getCatalogMedicinesPaged(query: 'Paracetamol');
      expect(result.items, isNotEmpty);
      for (final item in result.items) {
        expect(item.gstPercentage, isNull);
        expect(item.hsnCode, isNull);
      }
    });

    test('Untouched General Med profiles have null HSN/GST while custom entered values are retained', () async {
      // 1. Untouched default profile
      final id1 = await db
          .into(db.medicines)
          .insert(
            MedicinesCompanion.insert(
              name: 'Cetirizine 10mg',
              strength: '10mg',
              company: 'General Med',
              placement: 'Rack A',
              soldAs: 'sheets',
              unitsPerSheet: const Value(10),
              sellingPrice: 0.0,
              minStockThreshold: 10.0,
              inventoryQuantity: const Value(0.0),
              hasEverBeenStocked: const Value(false),
              hsnCode: const Value('30049069'), // legacy default
              gstPercentage: const Value(5.0), // legacy default
            ),
          );

      // 2. Custom pharmacy profile entered with owner's custom HSN and GST
      final id2 = await db.addMedicineWithInitialStock(
        name: 'Custom Augmentin 625',
        strength: '625 mg',
        company: 'GSK',
        placement: 'Rack B',
        soldAs: 'sheets',
        unitsPerSheet: 10,
        sellingPrice: 180.0,
        minStockThreshold: 5.0,
        initialQuantity: 20.0,
        hsnCode: '3004 10 90',
        gstPercentage: 12.0,
      );

      // Run cleanup statement as performed during app startup
      await db.customStatement('''
        UPDATE medicines
        SET hsn_code = NULL, gst_percentage = NULL
        WHERE company = 'General Med'
          AND (has_ever_been_stocked = 0 OR has_ever_been_stocked IS NULL)
          AND inventory_quantity <= 0
          AND (selling_price = 0.0 OR selling_price IS NULL);
      ''');

      final med1 = await db.getMedicineWithStockById(id1);
      final med2 = await db.getMedicineWithStockById(id2);

      // Default untouched profile has its defaults wiped clean
      expect(med1!.medicine.hsnCode, isNull);
      expect(med1.medicine.gstPercentage, isNull);

      // Custom pharmacy owner entered values are strictly preserved!
      expect(med2!.medicine.hsnCode, '3004 10 90');
      expect(med2.medicine.gstPercentage, 12.0);
    });
  });

  group('PRODUCTION UPDATE — 2. Native Mobile Expiry Notifications & Deduplication', () {
    test(
      'Identifies expiring soon and expired batches with accurate IST dates',
      () async {
        final now = IndianDateFormatter.toIst(DateTime.now());

        // Future date: 15 days from now (within 30 days reminder) -> Expiring soon
        final expiringDate = now.add(const Duration(days: 15));
        expect(IndianDateFormatter.isBatchExpired(expiringDate, now), isFalse);
        expect(
          IndianDateFormatter.isBatchExpiringSoon(expiringDate, 30, now),
          isTrue,
        );

        // Past date: 5 days ago -> Expired
        final expiredDate = now.subtract(const Duration(days: 5));
        expect(IndianDateFormatter.isBatchExpired(expiredDate, now), isTrue);
        expect(
          IndianDateFormatter.isBatchExpiringSoon(expiredDate, 30, now),
          isFalse,
        );

        // Far future date: 120 days from now -> Normal (neither expiring soon nor expired)
        final normalDate = now.add(const Duration(days: 120));
        expect(IndianDateFormatter.isBatchExpired(normalDate, now), isFalse);
        expect(
          IndianDateFormatter.isBatchExpiringSoon(normalDate, 30, now),
          isFalse,
        );
      },
    );

    test('checkAndTriggerExpiryNotifications ignores depleted batches (quantity <= 0)', () async {
      final medId = await db.addMedicineWithInitialStock(
        name: 'Azithromycin 500',
        strength: '500 mg',
        company: 'Cipla',
        placement: 'Rack C',
        soldAs: 'sheets',
        unitsPerSheet: 3,
        sellingPrice: 120.0,
        minStockThreshold: 5.0,
        initialQuantity: 0.0,
      );

      // Add a depleted expired batch (quantity = 0)
      final now = IndianDateFormatter.toIst(DateTime.now());
      await db.addBatch(
        medicineId: medId,
        batchNumber: 'AZ-DEPLETED',
        expiryDate: now.subtract(const Duration(days: 10)),
        quantity: 0.0,
        purchasePrice: 60.0,
        reminderDays: 30,
      );

      // Check notification trigger count
      final count =
          await NotificationService.checkAndTriggerExpiryNotifications(db);
      expect(
        count,
        0,
        reason:
            'Depleted batch with zero quantity must never trigger notification',
      );
    });

    test('checkAndTriggerExpiryNotifications triggers notifications and deduplicates subsequent checks', () async {
      final medId = await db.addMedicineWithInitialStock(
        name: 'Pantop 40',
        strength: '40 mg',
        company: 'Alkem',
        placement: 'Rack D',
        soldAs: 'sheets',
        unitsPerSheet: 10,
        sellingPrice: 85.0,
        minStockThreshold: 5.0,
        initialQuantity: 10.0,
      );

      final now = IndianDateFormatter.toIst(DateTime.now());
      // Add an active batch expiring in 10 days
      await db.addBatch(
        medicineId: medId,
        batchNumber: 'PAN-101',
        expiryDate: now.add(const Duration(days: 10)),
        quantity: 10.0,
        purchasePrice: 40.0,
        reminderDays: 30,
      );

      // Reset deduplication cache for test isolation
      await NotificationService.resetDeduplicationHistory();

      // First run: triggers 1 notification
      final count1 =
          await NotificationService.checkAndTriggerExpiryNotifications(db);
      expect(count1, 1);

      // Second run immediately after: 0 duplicate notifications triggered!
      final count2 =
          await NotificationService.checkAndTriggerExpiryNotifications(db);
      expect(
        count2,
        0,
        reason: 'Duplicate notification for same batch and status must be prevented',
      );
    });
  });

  group(
    'PRODUCTION UPDATE — 3. AI Invoice Parsed Item Normalization',
    () {
      test('ParsedAiInvoiceItem parses and normalizes fields accurately', () async {
        final parsed = ParsedAiInvoiceItem.fromJson(const {
          'medicineName': 'Dolo 650',
          'batchNumber': 'batch-p650',
          'expiryMonth': 12,
          'expiryYear': 2027,
          'quantity': 50,
          'quantityType': 'sheets',
          'purchaseRate': 15.50,
          'rateType': 'per_sheet',
          'unitsPerSheet': 10,
          'hsnCode': '3004 90 69',
          'gstPercent': 12,
          'confidence': 'high',
        });

        expect(parsed.medicineName, 'Dolo 650');
        expect(parsed.batchNumber, 'BATCH-P650');
        expect(parsed.expiryMonth, 12);
        expect(parsed.expiryYear, 2027);
        expect(parsed.quantity, 50);
        expect(parsed.quantityType, 'sheets');
        expect(parsed.purchaseRate, 15.50);
        expect(parsed.rateType, 'per_sheet');
        expect(parsed.unitsPerSheet, 10);
        expect(parsed.hsnCode, '30049069');
        expect(parsed.gstPercent, 12);
      });
    },
  );
}
