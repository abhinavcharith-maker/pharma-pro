import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/indian_date_formatter.dart';
import '../data/medicine_catalogue.dart';
import '../services/notification_service.dart';

part 'app_database.g.dart';

typedef PurchaseItemWithMedicine = ({PurchaseItem item, Medicine medicine});

class PurchaseItemEntry {
  final int medicineId;
  final String batchNumber;
  final DateTime expiryDate;
  final double quantity; // in base units
  final double purchasePrice; // rate per base unit
  final double totalAmount;
  final int reminderDays;
  final String? hsnCode;
  final double? gstPercentage;

  const PurchaseItemEntry({
    required this.medicineId,
    required this.batchNumber,
    required this.expiryDate,
    required this.quantity,
    required this.purchasePrice,
    required this.totalAmount,
    this.reminderDays = 90,
    this.hsnCode,
    this.gstPercentage,
  });
}

sealed class RecentBatchUnifiedItem {
  DateTime get createdAt;
  int get id;
  String get batchNumber;
  DateTime get expiryDate;
  int get reminderDays;
  bool isExpired(DateTime now);
  bool isExpiringSoon(DateTime now);
}

class StandardBatchUnifiedItem extends RecentBatchUnifiedItem {
  final Medicine med;
  final MedicineBatch batch;

  StandardBatchUnifiedItem({required this.med, required this.batch});

  @override
  DateTime get createdAt => batch.createdAt;
  @override
  int get id => batch.id;
  @override
  String get batchNumber => batch.batchNumber;
  @override
  DateTime get expiryDate => batch.expiryDate;
  @override
  int get reminderDays => batch.reminderDays;
  @override
  bool isExpired(DateTime now) =>
      IndianDateFormatter.isBatchExpired(batch.expiryDate, now);
  @override
  bool isExpiringSoon(DateTime now) => IndianDateFormatter.isBatchExpiringSoon(
    batch.expiryDate,
    batch.reminderDays,
    now,
  );
}

class StandaloneBatchUnifiedItem extends RecentBatchUnifiedItem {
  final StandaloneExpiryRecord record;

  StandaloneBatchUnifiedItem({required this.record});

  @override
  DateTime get createdAt => record.createdAt;
  @override
  int get id => record.id;
  @override
  String get batchNumber => record.batchNumber;
  @override
  DateTime get expiryDate => record.expiryDate;
  @override
  int get reminderDays => record.reminderDays;
  @override
  bool isExpired(DateTime now) =>
      IndianDateFormatter.isBatchExpired(record.expiryDate, now);
  @override
  bool isExpiringSoon(DateTime now) => IndianDateFormatter.isBatchExpiringSoon(
    record.expiryDate,
    record.reminderDays,
    now,
  );
}

class Medicines extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get strength => text()();
  TextColumn get company => text()();
  TextColumn get placement => text()();
  TextColumn get soldAs => text()(); // 'sheets' or 'units'
  IntColumn get unitsPerSheet => integer().withDefault(const Constant(1))();
  RealColumn get sellingPrice => real()(); // Base individual-unit selling price
  RealColumn get minStockThreshold =>
      real()(); // Minimum threshold in base units
  RealColumn get inventoryQuantity => real().withDefault(
    const Constant(0.0),
  )(); // Authoritative inventory quantity in base units
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
  BoolColumn get outOfStockReminderDismissed =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get hasEverBeenStocked =>
      boolean().withDefault(const Constant(false))();
  TextColumn get hsnCode => text().nullable()();
  RealColumn get gstPercentage => real().nullable()();
  RealColumn get discountPercent => real().withDefault(const Constant(0.0))();
  BoolColumn get isPrescriptionRequired =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  List<Set<Column>> get uniqueKeys => [
    {name, strength, company},
  ];
}

@DataClassName('MedicineBatch')
class Batches extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get medicineId =>
      integer().references(Medicines, #id, onDelete: KeyAction.cascade)();
  TextColumn get batchNumber => text()();
  DateTimeColumn get expiryDate => dateTime()();
  IntColumn get reminderDays => integer().withDefault(const Constant(30))();
  RealColumn get quantity => real()();
  RealColumn get purchasePrice => real().withDefault(const Constant(0.0))();
  TextColumn get batchSource => text().withDefault(
    const Constant('explicit'),
  )(); // 'explicit', 'purchase', or 'automatic'
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class Suppliers extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get phone => text()();
  TextColumn get address => text()();
  TextColumn get details => text().nullable()();
  TextColumn get drugLicenseNumber =>
      text().nullable().withDefault(const Constant(''))();
  TextColumn get gstin => text().nullable().withDefault(const Constant(''))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class Purchases extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get supplierId => integer().references(Suppliers, #id)();
  TextColumn get invoiceNumber => text()();
  RealColumn get totalAmount => real()();
  RealColumn get amountPaid => real()();
  RealColumn get amountOwed => real()();
  DateTimeColumn get purchaseDate =>
      dateTime().withDefault(currentDateAndTime)();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class PurchaseItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get purchaseId =>
      integer().references(Purchases, #id, onDelete: KeyAction.cascade)();
  IntColumn get medicineId => integer().references(Medicines, #id)();
  IntColumn get batchId => integer().nullable()();
  TextColumn get batchNumber => text()();
  DateTimeColumn get expiryDate => dateTime()();
  RealColumn get quantity => real()();
  RealColumn get purchasePrice => real()();
  RealColumn get totalAmount => real()();
}

@DataClassName('SupplierPayment')
class SupplierPayments extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get supplierId =>
      integer().references(Suppliers, #id, onDelete: KeyAction.cascade)();
  TextColumn get supplierName => text()();
  RealColumn get amount => real()();
  DateTimeColumn get paymentDate =>
      dateTime().withDefault(currentDateAndTime)();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class Sales extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get invoiceNumber => text()();
  DateTimeColumn get saleDate => dateTime().withDefault(currentDateAndTime)();
  RealColumn get subtotal => real()();
  RealColumn get discountAmount => real().withDefault(const Constant(0.0))();
  RealColumn get overallDiscountPercent =>
      real().withDefault(const Constant(0.0))();
  RealColumn get taxAmount => real().withDefault(const Constant(0.0))();
  RealColumn get grandTotal => real()();
  TextColumn get paymentMode => text().withDefault(const Constant('Cash'))();
  TextColumn get patientName => text().nullable()();
  TextColumn get patientMobile => text().nullable()();
  TextColumn get doctorName => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class Patients extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get mobile => text().nullable()();
  TextColumn get doctorName => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

class Doctors extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get mobile => text().nullable()();
  TextColumn get specialty => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

class SaleItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get saleId =>
      integer().references(Sales, #id, onDelete: KeyAction.cascade)();
  IntColumn get medicineId => integer().references(Medicines, #id)();
  IntColumn get batchId => integer().nullable()();
  TextColumn get medicineName => text()();
  TextColumn get strength => text()();
  RealColumn get quantitySold => real()();
  TextColumn get unitType => text()();
  RealColumn get unitPrice => real()();
  RealColumn get subtotal => real()();
  RealColumn get discount => real().withDefault(const Constant(0.0))();
  RealColumn get discountPercent => real().withDefault(const Constant(0.0))();
  RealColumn get tax => real().withDefault(const Constant(0.0))();
  RealColumn get total => real()();
  RealColumn get batchPurchasePrice => real().nullable()();
}

class StoreSettings extends Table {
  IntColumn get id => integer().withDefault(const Constant(1))();
  TextColumn get storeName =>
      text().withDefault(const Constant('Pharma Pro Plus'))();
  TextColumn get ownerName => text().withDefault(const Constant(''))();
  TextColumn get phone => text().withDefault(const Constant(''))();
  TextColumn get email => text().withDefault(const Constant(''))();
  TextColumn get address => text().withDefault(const Constant(''))();
  TextColumn get gstNumber => text().withDefault(const Constant(''))();
  TextColumn get drugLicenseNumber =>
      text().nullable().withDefault(const Constant(''))();
  RealColumn get defaultTaxRate => real().withDefault(const Constant(0.0))();
  RealColumn get defaultDiscountRate =>
      real().withDefault(const Constant(0.0))();
  RealColumn get minAmountForDefaultTax =>
      real().withDefault(const Constant(0.0))();
  RealColumn get minAmountForDefaultDiscount =>
      real().withDefault(const Constant(0.0))();
  BoolColumn get autoBackupEnabled =>
      boolean().withDefault(const Constant(true))();
  IntColumn get autoBackupIntervalHours =>
      integer().withDefault(const Constant(-5))();
  DateTimeColumn get lastBackupTime => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class MedicineWithStock {
  final Medicine medicine;
  final double totalStock; // In base individual units
  final List<MedicineBatch> batches;

  MedicineWithStock({
    required this.medicine,
    required this.totalStock,
    required this.batches,
  });

  bool get isOutOfStock =>
      !medicine.isDeleted &&
      (medicine.hasEverBeenStocked ||
          medicine.company.trim().toLowerCase() != 'general med') &&
      totalStock <= 0 &&
      !medicine.outOfStockReminderDismissed;
  bool get isLowStock =>
      !medicine.isDeleted &&
      totalStock > 0 &&
      totalStock <= medicine.minStockThreshold;

  /// Whether this medicine belongs to the store's active inventory ("YOUR STOCK"),
  /// as opposed to being an untouched default catalogue profile ("ADD TO YOUR STOCK").
  bool get isStoreInventory =>
      !medicine.isDeleted &&
      (medicine.hasEverBeenStocked ||
          totalStock > 0 ||
          medicine.company.trim().toLowerCase() != 'general med');

  // Conversion helpers for sheets representation
  bool get isSoldInSheets =>
      medicine.soldAs == 'sheets' && medicine.unitsPerSheet > 1;
  double get totalSheets =>
      isSoldInSheets ? (totalStock / medicine.unitsPerSheet) : totalStock;
  int get fullSheetsCount => isSoldInSheets
      ? (totalStock ~/ medicine.unitsPerSheet)
      : totalStock.toInt();
  int get remainingLooseUnits =>
      isSoldInSheets ? (totalStock % medicine.unitsPerSheet).toInt() : 0;

  // Selling price per display/sale unit
  double get displaySellingPrice => isSoldInSheets
      ? (medicine.sellingPrice * medicine.unitsPerSheet)
      : medicine.sellingPrice;
  double get unitSellingPrice => medicine.sellingPrice;

  String get formattedStockDisplay {
    if (totalStock <= 0) return '0 ${medicine.soldAs}';
    if (isSoldInSheets) {
      if (remainingLooseUnits == 0) {
        return '$fullSheetsCount sheets (${totalStock.toInt()} units)';
      } else {
        return '$fullSheetsCount sheets, $remainingLooseUnits units (${totalStock.toInt()} units)';
      }
    }
    return '${totalStock.toInt()} units';
  }
}

class NotificationCounts {
  final int outOfStock;
  final int lowStock;
  final int expiringSoon;
  final int expired;

  NotificationCounts({
    required this.outOfStock,
    required this.lowStock,
    required this.expiringSoon,
    required this.expired,
  });

  int get total => outOfStock + lowStock + expiringSoon + expired;
}

class UnseenNotificationCounts {
  final int lowStock;
  final int outOfStock;
  final int expiringSoon;
  final int expired;

  const UnseenNotificationCounts({
    required this.lowStock,
    required this.outOfStock,
    required this.expiringSoon,
    required this.expired,
  });

  int get total => lowStock + outOfStock + expiringSoon + expired;
}

class SupplierSummary {
  final Supplier supplier;
  final double totalPurchased;
  final double amountPaid;
  final double amountOwed;
  final int purchaseCount;

  SupplierSummary({
    required this.supplier,
    required this.totalPurchased,
    required this.amountPaid,
    required this.amountOwed,
    required this.purchaseCount,
  });
}

class SalesSummary {
  final int totalCount;
  final double grandTotal;
  final double totalDiscount;
  final double totalTax;

  const SalesSummary({
    required this.totalCount,
    required this.grandTotal,
    required this.totalDiscount,
    required this.totalTax,
  });
}

class PurchasesSummary {
  final int totalCount;
  final double grandPurchased;
  final double totalOwed;

  const PurchasesSummary({
    required this.totalCount,
    required this.grandPurchased,
    required this.totalOwed,
  });
}

class CartItemSaleRequest {
  final Medicine medicine;
  final double quantity;
  final int? explicitBatchId;
  final double unitPrice;
  final double discountPercent;
  final double taxPercent;
  final String? sellingMode; // 'units' or 'sheets'

  CartItemSaleRequest({
    required this.medicine,
    required this.quantity,
    this.explicitBatchId,
    required this.unitPrice,
    this.discountPercent = 0.0,
    this.taxPercent = 0.0,
    this.sellingMode,
  });
}

class SaleEditItemRequest {
  final int medicineId;
  final int? batchId; // null => FIFO oldest unexpired batches / unbatched
  final double quantity; // in sold unitType ('units' or 'sheets')
  final String unitType; // 'units' or 'sheets'
  final double unitPrice; // selling rate per sold unitType
  final double discountPercent; // display-only per medicine profile rule
  final double taxPercent;

  const SaleEditItemRequest({
    required this.medicineId,
    this.batchId,
    required this.quantity,
    required this.unitType,
    required this.unitPrice,
    this.discountPercent = 0.0,
    this.taxPercent = 0.0,
  });
}

class RecentActivityItem {
  final int id;
  final String actionType;
  final String entityType;
  final int? entityId;
  final String description;
  final String? metadata;
  final DateTime createdAt;

  RecentActivityItem({
    required this.id,
    required this.actionType,
    required this.entityType,
    this.entityId,
    required this.description,
    this.metadata,
    required this.createdAt,
  });
}

class BusinessOverviewStats {
  final double medicinesSold;
  final double medicinesPurchased;
  final double totalPurchaseAmount;
  final double totalSalesAmount;
  final double costOfGoodsSold;
  final double netProfit;

  const BusinessOverviewStats({
    required this.medicinesSold,
    required this.medicinesPurchased,
    required this.totalPurchaseAmount,
    required this.totalSalesAmount,
    required this.costOfGoodsSold,
    required this.netProfit,
  });
}

class BusinessOverviewChartPoint {
  final String label;
  final String fullDateLabel;
  final double value;
  final DateTime date;

  const BusinessOverviewChartPoint({
    required this.label,
    required this.fullDateLabel,
    required this.value,
    required this.date,
  });
}

/// Centralized normalization rules for authoritative medicine profile identity (§1, §2)
String normalizeMedicineName(String name) {
  return name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
}

String normalizeMedicineStrength(String strength) {
  // Collapse whitespace between numbers and units: e.g. "650 mg" -> "650mg", "650  MG" -> "650mg"
  return strength.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
}

String normalizeMedicineCompany(String company) {
  return company.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
}

class DuplicateBatchException implements Exception {
  final String batchNumber;
  final int medicineId;
  final String message;

  DuplicateBatchException(
    this.batchNumber,
    this.medicineId, [
    this.message = 'This batch number already exists for this medicine.',
  ]);

  @override
  String toString() => message;
}

class MedicineDuplicateException implements Exception {
  final String message;
  final Medicine existing;

  MedicineDuplicateException(this.message, {required this.existing});

  @override
  String toString() => message;
}

class InsufficientStockException implements Exception {
  final String medicineName;
  final double available;
  final double requested;

  const InsufficientStockException({
    required this.medicineName,
    required this.available,
    required this.requested,
  });

  @override
  String toString() =>
      "Insufficient Stock: You entered more than the available quantity ($requested > $available) for $medicineName. We don't have enough stock for this sale.";
}

@DataClassName('StandaloneExpiryRecord')
class StandaloneExpiryRecords extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get medicineName => text()();
  TextColumn get batchNumber => text()();
  DateTimeColumn get expiryDate => dateTime()();
  IntColumn get reminderDays => integer().withDefault(const Constant(30))();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

@DriftDatabase(
  tables: [
    Medicines,
    Batches,
    Suppliers,
    Purchases,
    PurchaseItems,
    SupplierPayments,
    Sales,
    SaleItems,
    StoreSettings,
    Patients,
    Doctors,
    StandaloneExpiryRecords,
  ],
)
class AppDatabase extends _$AppDatabase {
  static AppDatabase? _sharedInstance;
  static Future<void>? _schemaInitFuture;

  /// Ensures Pharma Pro Plus has its own completely independent SQLite database file.
  /// If an existing Pharma Pro Plus installation had data under the legacy name,
  /// it seamlessly copies the file over on first launch with zero data loss.
  static Future<void> ensureDatabaseSeparation() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final targetDbFile = File('${dir.path}/pharmapro_plus.sqlite');
      final legacyDbFile = File('${dir.path}/pharmacy_pro.sqlite');
      if (!await targetDbFile.exists() && await legacyDbFile.exists()) {
        await legacyDbFile.copy(targetDbFile.path);
        final legacyWal = File('${dir.path}/pharmacy_pro.sqlite-wal');
        if (await legacyWal.exists()) {
          await legacyWal.copy('${dir.path}/pharmapro_plus.sqlite-wal');
        }
        final legacyShm = File('${dir.path}/pharmacy_pro.sqlite-shm');
        if (await legacyShm.exists()) {
          await legacyShm.copy('${dir.path}/pharmapro_plus.sqlite-shm');
        }
      }
    } catch (e) {
      debugPrint('ensureDatabaseSeparation note: $e');
    }
  }

  factory AppDatabase([QueryExecutor? e]) {
    if (e != null) {
      return AppDatabase._internal(e);
    }
    return _sharedInstance ??= AppDatabase._internal(
      driftDatabase(name: 'pharmapro_plus'),
    );
  }

  AppDatabase._internal(super.e);
  AppDatabase.named(String name) : super(driftDatabase(name: name));

  static bool get hasSharedInstance => _sharedInstance != null;
  static AppDatabase? get sharedInstance => _sharedInstance;

  final StreamController<Uint8List?> _ownerSignatureController =
      StreamController<Uint8List?>.broadcast();

  @override
  Future<void> close() async {
    if (!_ownerSignatureController.isClosed) {
      await _ownerSignatureController.close();
    }
    if (!_notificationChangesController.isClosed) {
      await _notificationChangesController.close();
    }
    if (identical(this, _sharedInstance)) {
      _sharedInstance = null;
    }
    await super.close();
  }

  /// Safe bounded exponential-backoff retry helper for transient SQLite locks (SQLITE_BUSY / code 5)
  static Future<T> executeWithLockRetry<T>(
    Future<T> Function() action, {
    int maxRetries = 5,
    Duration initialDelay = const Duration(milliseconds: 100),
  }) async {
    int attempts = 0;
    while (true) {
      try {
        return await action();
      } catch (e) {
        attempts++;
        final errStr = e.toString().toLowerCase();
        final isLocked =
            errStr.contains('database is locked') ||
            errStr.contains('code 5') ||
            errStr.contains('sqlite_busy') ||
            errStr.contains('busy') ||
            errStr.contains('sqlite_locked') ||
            errStr.contains('code 6') ||
            errStr.contains('locked');
        if (isLocked && attempts <= maxRetries) {
          await Future.delayed(initialDelay * attempts);
          continue;
        }
        rethrow;
      }
    }
  }

  @override
  int get schemaVersion => 15;

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (m) async {
        await m.createAll();
        await customStatement('''
          CREATE TABLE IF NOT EXISTS recent_activities (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            action_type TEXT NOT NULL,
            entity_type TEXT NOT NULL,
            entity_id INTEGER,
            description TEXT NOT NULL,
            metadata TEXT,
            created_at TEXT NOT NULL
          );
        ''');
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_activities_created ON recent_activities (created_at DESC);',
        );
        await customStatement(
          'CREATE TABLE IF NOT EXISTS app_kv_store (key TEXT PRIMARY KEY, value TEXT NOT NULL);',
        );
      },
      onUpgrade: (m, from, to) async {
        if (from < 2) {
          await m.addColumn(medicines, medicines.isDeleted);
          await m.addColumn(medicines, medicines.outOfStockReminderDismissed);
        }
        if (from < 3) {
          await customStatement('''
            CREATE TABLE IF NOT EXISTS recent_activities (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              action_type TEXT NOT NULL,
              entity_type TEXT NOT NULL,
              entity_id INTEGER,
              description TEXT NOT NULL,
              metadata TEXT,
              created_at TEXT NOT NULL
            );
          ''');
          await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_activities_created ON recent_activities (created_at DESC);',
          );
        }
        if (from < 4) {
          await m.addColumn(sales, sales.patientName);
          await m.addColumn(sales, sales.patientMobile);
          await m.addColumn(sales, sales.doctorName);
          await m.createTable(patients);
        }
        if (from < 5) {
          await m.addColumn(
            storeSettings,
            storeSettings.minAmountForDefaultTax,
          );
          await m.addColumn(
            storeSettings,
            storeSettings.minAmountForDefaultDiscount,
          );
          try {
            await customStatement(
              'ALTER TABLE recent_activities ADD COLUMN metadata TEXT;',
            );
          } catch (_) {}
        }
        if (from < 6) {
          await m.createTable(doctors);
          try {
            await customStatement('''
              INSERT OR IGNORE INTO doctors (name, created_at, updated_at)
              SELECT DISTINCT TRIM(doctor_name), CAST(strftime('%s', 'now') AS INTEGER), CAST(strftime('%s', 'now') AS INTEGER)
              FROM sales
              WHERE doctor_name IS NOT NULL AND TRIM(doctor_name) != '';
            ''');
            await customStatement('''
              INSERT OR IGNORE INTO doctors (name, created_at, updated_at)
              SELECT DISTINCT TRIM(doctor_name), CAST(strftime('%s', 'now') AS INTEGER), CAST(strftime('%s', 'now') AS INTEGER)
              FROM patients
              WHERE doctor_name IS NOT NULL AND TRIM(doctor_name) != ''
              AND TRIM(doctor_name) NOT IN (SELECT name FROM doctors);
            ''');
            await customStatement(
              'CREATE INDEX IF NOT EXISTS idx_doctors_name ON doctors (name COLLATE NOCASE);',
            );
          } catch (_) {}
        }
        if (from < 7) {
          await m.addColumn(medicines, medicines.inventoryQuantity);
          await m.addColumn(batches, batches.batchSource);
          try {
            await customStatement('''
              UPDATE medicines
              SET inventory_quantity = (
                SELECT COALESCE(SUM(b.quantity), 0.0)
                FROM batches b
                WHERE b.medicine_id = medicines.id
              )
              WHERE inventory_quantity = 0.0;
            ''');
            await customStatement('''
              UPDATE batches
              SET batch_source = 'automatic'
              WHERE batch_number LIKE 'INIT%'
                 OR batch_number LIKE 'INITIAL%'
                 OR batch_number LIKE 'BATCH-%';
            ''');
            await customStatement('''
              UPDATE batches
              SET batch_source = 'explicit'
              WHERE batch_source != 'automatic';
            ''');
            await customStatement(
              "DELETE FROM batches WHERE batch_source = 'automatic';",
            );
          } catch (_) {}
        }
        if (from < 8) {
          await m.createTable(supplierPayments);
          await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_supplier_payments_supplier_id ON supplier_payments (supplier_id);',
          );
          await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_supplier_payments_date ON supplier_payments (payment_date DESC);',
          );
        }
        if (from < 9) {
          await m.createTable(standaloneExpiryRecords);
          await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_standalone_expiry_date ON standalone_expiry_records (expiry_date ASC);',
          );
        }
        if (from < 10) {
          await m.addColumn(medicines, medicines.hasEverBeenStocked);
          try {
            await customStatement('''
              UPDATE medicines
              SET has_ever_been_stocked = 1
              WHERE inventory_quantity > 0
                 OR id IN (SELECT DISTINCT medicine_id FROM batches WHERE quantity > 0)
                 OR id IN (SELECT DISTINCT medicine_id FROM purchase_items)
                 OR id IN (SELECT DISTINCT medicine_id FROM sale_items);
            ''');
          } catch (_) {}
        }
        if (from < 11) {
          await m.addColumn(medicines, medicines.hsnCode);
          await m.addColumn(medicines, medicines.gstPercentage);
        }
        if (from < 12) {
          await m.addColumn(medicines, medicines.isPrescriptionRequired);
        }
        if (from < 13) {
          await m.addColumn(storeSettings, storeSettings.drugLicenseNumber);
          await m.addColumn(suppliers, suppliers.drugLicenseNumber);
          await m.addColumn(suppliers, suppliers.gstin);
        }
        if (from < 14) {
          await m.addColumn(medicines, medicines.discountPercent);
          await m.addColumn(sales, sales.overallDiscountPercent);
          await m.addColumn(saleItems, saleItems.discountPercent);
          await m.addColumn(saleItems, saleItems.batchPurchasePrice);
          try {
            await customStatement('''
              UPDATE medicines
              SET hsn_code = '3004 90 69'
              WHERE hsn_code = '3004 90 60' OR hsn_code = '349060';
            ''');
          } catch (_) {}
        }
        if (from < 15) {
          // Migration to single Medicine Name identity (§1, §2, §3):
          // 1. Read existing medicine name and strength.
          // 2. Combine into unified medicine name using combineMedicineNameAndStrength.
          // 3. Clear separate strength and company fields.
          // 4. Preserve all medicine IDs, batches, stock, and historical records.
          try {
            final rows = await customSelect(
              'SELECT id, name, strength, company FROM medicines;',
            ).get();
            final takenNames = <String>{};
            // Pre-seed with already-clean rows so updating an earlier row never
            // collides with an untouched later row that already has empty strength/company.
            for (final r in rows) {
              final rawName = r.read<String>('name');
              final rawStrength = r.read<String>('strength');
              final rawCompany = r.read<String>('company');
              if (rawStrength.isEmpty && rawCompany.isEmpty) {
                takenNames.add(rawName.trim().toLowerCase());
              }
            }
            for (final r in rows) {
              final id = r.read<int>('id');
              final rawName = r.read<String>('name');
              final rawStrength = r.read<String>('strength');
              final rawCompany = r.read<String>('company');
              if (rawStrength.isEmpty && rawCompany.isEmpty) {
                continue;
              }
              var combined = combineMedicineNameAndStrength(
                rawName,
                rawStrength,
              );
              final lower = combined.toLowerCase();
              if (takenNames.contains(lower)) {
                combined = '$combined ($id)';
              }
              takenNames.add(combined.toLowerCase());

              try {
                await customStatement(
                  "UPDATE medicines SET name = ?, strength = '', company = '' WHERE id = ?;",
                  [combined, id],
                );
              } catch (_) {
                final fallbackName = '$combined ($id)';
                takenNames.add(fallbackName.toLowerCase());
                await customStatement(
                  "UPDATE medicines SET name = ?, strength = '', company = '' WHERE id = ?;",
                  [fallbackName, id],
                );
              }
            }
          } catch (e) {
            debugPrint('Error migrating medicines in onUpgrade: $e');
          }

          try {
            final catRows = await customSelect(
              'SELECT id, name, strength FROM medicine_catalog;',
            ).get();
            for (final r in catRows) {
              final id = r.read<int>('id');
              final rawName = r.read<String>('name');
              final rawStrength = r.read<String>('strength');
              final combined = combineMedicineNameAndStrength(
                rawName,
                rawStrength,
              );
              await customStatement(
                "UPDATE medicine_catalog SET name = ?, strength = '', brand = '' WHERE id = ?;",
                [combined, id],
              );
            }
          } catch (_) {}
        }
      },
      beforeOpen: (details) async {
        // Step 1: Configure SQLite connection PRAGMAs FIRST
        // 30-second busy timeout prevents SqliteException(5) / database is locked
        await customStatement('PRAGMA busy_timeout = 30000;');
        try {
          // WAL mode allows concurrent readers and writers without blocking each other
          await customStatement('PRAGMA journal_mode = WAL;');
          await customStatement('PRAGMA synchronous = NORMAL;');
        } catch (_) {}
        await customStatement('PRAGMA foreign_keys = ON;');

        // Step 2: Serialize schema initialization across concurrent calls within this isolate
        final completer = Completer<void>();
        final previousInit = _schemaInitFuture;
        _schemaInitFuture = completer.future;

        if (previousInit != null) {
          try {
            await previousInit;
          } catch (_) {}
        }

        try {
          await _runSchemaInit();
        } finally {
          completer.complete();
        }
      },
    );
  }

  Future<void> _runSchemaInit() async {
    final existingIndexes = <String>{};
    final existingTables = <String>{};
    try {
      final iRows = await customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'index';",
      ).get();
      for (final r in iRows) {
        existingIndexes.add(r.read<String>('name'));
      }
      final tRows = await customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table';",
      ).get();
      for (final r in tRows) {
        existingTables.add(r.read<String>('name'));
      }
    } catch (e) {
      debugPrint('Error inspecting sqlite_master: $e');
    }

    Future<void> safeCreateTable(String tableName, String sql) async {
      if (existingTables.contains(tableName)) return;
      try {
        await executeWithLockRetry(() async {
          await customStatement(sql);
        });
        existingTables.add(tableName);
      } catch (e) {
        debugPrint('safeCreateTable $tableName error: $e');
      }
    }

    Future<void> safeCreateIndex(String indexName, String sql) async {
      if (existingIndexes.contains(indexName)) return;
      try {
        await executeWithLockRetry(() async {
          await customStatement(sql);
        });
        existingIndexes.add(indexName);
      } catch (e) {
        debugPrint('safeCreateIndex $indexName error: $e');
      }
    }

    try {
      await customStatement(
        'ALTER TABLE medicines ADD COLUMN has_ever_been_stocked INTEGER NOT NULL DEFAULT 0;',
      );
    } catch (_) {}
    try {
      await customStatement(
        'ALTER TABLE store_settings ADD COLUMN drug_license_number TEXT NOT NULL DEFAULT "";',
      );
    } catch (_) {}
    try {
      await customStatement(
        'ALTER TABLE suppliers ADD COLUMN drug_license_number TEXT DEFAULT "";',
      );
    } catch (_) {}
    try {
      await customStatement(
        'ALTER TABLE suppliers ADD COLUMN gstin TEXT DEFAULT "";',
      );
    } catch (_) {}
    try {
      await customStatement(
        'ALTER TABLE medicines ADD COLUMN discount_percent REAL NOT NULL DEFAULT 0.0;',
      );
    } catch (_) {}
    try {
      await customStatement(
        'ALTER TABLE sales ADD COLUMN overall_discount_percent REAL NOT NULL DEFAULT 0.0;',
      );
    } catch (_) {}
    try {
      await customStatement(
        'ALTER TABLE sale_items ADD COLUMN discount_percent REAL NOT NULL DEFAULT 0.0;',
      );
    } catch (_) {}
    try {
      await customStatement(
        'ALTER TABLE sale_items ADD COLUMN batch_purchase_price REAL;',
      );
    } catch (_) {}
    try {
      await customStatement('''
        UPDATE medicines
        SET hsn_code = '3004 90 69'
        WHERE hsn_code = '3004 90 60' OR hsn_code = '349060';
      ''');
    } catch (_) {}

    await safeCreateTable(
      'app_kv_store',
      'CREATE TABLE IF NOT EXISTS app_kv_store (key TEXT PRIMARY KEY, value TEXT NOT NULL);',
    );

    await safeCreateTable('standalone_expiry_records', '''
      CREATE TABLE IF NOT EXISTS standalone_expiry_records (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        medicine_name TEXT NOT NULL,
        batch_number TEXT NOT NULL,
        expiry_date INTEGER NOT NULL,
        reminder_days INTEGER NOT NULL DEFAULT 30,
        notes TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      );
      ''');
    await safeCreateIndex(
      'idx_standalone_expiry_date',
      'CREATE INDEX IF NOT EXISTS idx_standalone_expiry_date ON standalone_expiry_records (expiry_date ASC);',
    );

    await safeCreateTable('supplier_payments', '''
      CREATE TABLE IF NOT EXISTS supplier_payments (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        supplier_id INTEGER NOT NULL,
        supplier_name TEXT NOT NULL,
        amount REAL NOT NULL,
        payment_date INTEGER NOT NULL,
        notes TEXT,
        created_at INTEGER NOT NULL,
        FOREIGN KEY (supplier_id) REFERENCES suppliers (id) ON DELETE CASCADE
      );
      ''');
    await safeCreateIndex(
      'idx_supplier_payments_supplier_id',
      'CREATE INDEX IF NOT EXISTS idx_supplier_payments_supplier_id ON supplier_payments (supplier_id);',
    );
    await safeCreateIndex(
      'idx_supplier_payments_date',
      'CREATE INDEX IF NOT EXISTS idx_supplier_payments_date ON supplier_payments (payment_date DESC);',
    );

    await safeCreateTable('recent_activities', '''
      CREATE TABLE IF NOT EXISTS recent_activities (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        action_type TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id INTEGER,
        description TEXT NOT NULL,
        metadata TEXT,
        created_at TEXT NOT NULL
      );
      ''');
    try {
      await customStatement(
        'ALTER TABLE recent_activities ADD COLUMN metadata TEXT;',
      );
    } catch (_) {}
    await safeCreateIndex(
      'idx_activities_created',
      'CREATE INDEX IF NOT EXISTS idx_activities_created ON recent_activities (created_at DESC);',
    );

    await safeCreateTable('patients', '''
      CREATE TABLE IF NOT EXISTS patients (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        mobile TEXT,
        doctor_name TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
      ''');
    await safeCreateTable('doctors', '''
      CREATE TABLE IF NOT EXISTS doctors (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        mobile TEXT,
        specialty TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
      ''');
    await safeCreateIndex(
      'idx_patients_name',
      'CREATE INDEX IF NOT EXISTS idx_patients_name ON patients (name);',
    );
    await safeCreateIndex(
      'idx_patients_mobile',
      'CREATE INDEX IF NOT EXISTS idx_patients_mobile ON patients (mobile);',
    );
    await safeCreateIndex(
      'idx_doctors_name',
      'CREATE INDEX IF NOT EXISTS idx_doctors_name ON doctors (name COLLATE NOCASE);',
    );
    await safeCreateIndex(
      'idx_sales_patient',
      'CREATE INDEX IF NOT EXISTS idx_sales_patient ON sales (patient_name);',
    );
    await safeCreateIndex(
      'idx_sales_invoice',
      'CREATE INDEX IF NOT EXISTS idx_sales_invoice ON sales (invoice_number);',
    );
    await safeCreateIndex(
      'idx_sales_doctor',
      'CREATE INDEX IF NOT EXISTS idx_sales_doctor ON sales (doctor_name);',
    );
    await safeCreateIndex(
      'idx_sales_mobile',
      'CREATE INDEX IF NOT EXISTS idx_sales_mobile ON sales (patient_mobile);',
    );
    await safeCreateIndex(
      'idx_batches_med_id',
      'CREATE INDEX IF NOT EXISTS idx_batches_med_id ON batches (medicine_id);',
    );
    await safeCreateIndex(
      'idx_batches_expiry',
      'CREATE INDEX IF NOT EXISTS idx_batches_expiry ON batches (expiry_date);',
    );
    await safeCreateIndex(
      'idx_batches_created',
      'CREATE INDEX IF NOT EXISTS idx_batches_created ON batches (created_at);',
    );
    await safeCreateIndex(
      'idx_batches_med_batch',
      'CREATE INDEX IF NOT EXISTS idx_batches_med_batch ON batches (medicine_id, batch_number COLLATE NOCASE);',
    );
    await safeCreateIndex(
      'idx_medicines_name',
      'CREATE INDEX IF NOT EXISTS idx_medicines_name ON medicines (name COLLATE NOCASE);',
    );
    await safeCreateIndex(
      'idx_medicines_deleted',
      'CREATE INDEX IF NOT EXISTS idx_medicines_deleted ON medicines (is_deleted);',
    );
    await safeCreateIndex(
      'idx_medicines_del_name',
      'CREATE INDEX IF NOT EXISTS idx_medicines_del_name ON medicines (is_deleted, name);',
    );
    await safeCreateIndex(
      'idx_medicines_identity',
      'CREATE INDEX IF NOT EXISTS idx_medicines_identity ON medicines (name, strength, company);',
    );
    await safeCreateIndex(
      'idx_medicines_storage_sort',
      'CREATE INDEX IF NOT EXISTS idx_medicines_storage_sort ON medicines (is_deleted, has_ever_been_stocked, inventory_quantity, id);',
    );
    await safeCreateIndex(
      'idx_suppliers_name',
      'CREATE INDEX IF NOT EXISTS idx_suppliers_name ON suppliers (name);',
    );
    await safeCreateIndex(
      'idx_purchases_supp',
      'CREATE INDEX IF NOT EXISTS idx_purchases_supp ON purchases (supplier_id);',
    );
    await safeCreateIndex(
      'idx_purchases_date',
      'CREATE INDEX IF NOT EXISTS idx_purchases_date ON purchases (purchase_date DESC);',
    );
    await safeCreateIndex(
      'idx_purchase_items_purch',
      'CREATE INDEX IF NOT EXISTS idx_purchase_items_purch ON purchase_items (purchase_id);',
    );
    await safeCreateIndex(
      'idx_purchase_items_med',
      'CREATE INDEX IF NOT EXISTS idx_purchase_items_med ON purchase_items (medicine_id);',
    );
    await safeCreateIndex(
      'idx_sales_date',
      'CREATE INDEX IF NOT EXISTS idx_sales_date ON sales (sale_date DESC);',
    );
    await safeCreateIndex(
      'idx_sale_items_sale',
      'CREATE INDEX IF NOT EXISTS idx_sale_items_sale ON sale_items (sale_id);',
    );
    await safeCreateIndex(
      'idx_sale_items_med_sale',
      'CREATE INDEX IF NOT EXISTS idx_sale_items_med_sale ON sale_items (medicine_id, sale_id);',
    );

    await safeCreateTable('seen_reminders', '''
      CREATE TABLE IF NOT EXISTS seen_reminders (
        reminder_key TEXT PRIMARY KEY,
        category TEXT NOT NULL,
        seen_at TEXT NOT NULL
      );
      ''');
    await safeCreateIndex(
      'idx_seen_reminders_cat',
      'CREATE INDEX IF NOT EXISTS idx_seen_reminders_cat ON seen_reminders (category);',
    );

    try {
      await customStatement(
        'ALTER TABLE medicines ADD COLUMN inventory_quantity REAL NOT NULL DEFAULT 0.0;',
      );
    } catch (_) {}
    try {
      await customStatement('ALTER TABLE medicines ADD COLUMN hsn_code TEXT;');
    } catch (_) {}
    try {
      await customStatement(
        'ALTER TABLE medicines ADD COLUMN gst_percentage REAL;',
      );
    } catch (_) {}
    try {
      await customStatement(
        'ALTER TABLE medicines ADD COLUMN is_prescription_required INTEGER NOT NULL DEFAULT 0;',
      );
    } catch (_) {}
    try {
      await customStatement(
        "ALTER TABLE batches ADD COLUMN batch_source TEXT NOT NULL DEFAULT 'explicit';",
      );
    } catch (_) {}
    try {
      await customStatement('''
        UPDATE medicines
        SET inventory_quantity = (
          SELECT COALESCE(SUM(b.quantity), 0.0)
          FROM batches b
          WHERE b.medicine_id = medicines.id
        )
        WHERE inventory_quantity = 0.0
          AND id IN (SELECT DISTINCT medicine_id FROM batches WHERE quantity > 0);
      ''');
      // Part 9: Clean up unintended synthetic batch artifacts
      await customStatement('''
        DELETE FROM batches
        WHERE batch_source = 'automatic'
           OR (batch_source = 'purchase' AND batch_number LIKE 'BAT-%' AND length(batch_number) > 16);
      ''');
    } catch (_) {}
    try {
      await customStatement('''
        UPDATE store_settings
        SET store_name = 'Pharma Pro'
        WHERE store_name = 'Apex Care Pharmacy';
      ''');
      await customStatement('''
        UPDATE store_settings
        SET gst_number = ''
        WHERE gst_number = '36AAAAA0000A1Z5';
      ''');
    } catch (_) {}

    // Fast, indexed medicine catalog table for database-driven pagination and search (§20, §21)
    await safeCreateTable('medicine_catalog', '''
      CREATE TABLE IF NOT EXISTS medicine_catalog (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        generic_name TEXT NOT NULL,
        strength TEXT NOT NULL,
        dosage_form TEXT NOT NULL,
        units_per_sheet INTEGER NOT NULL,
        base_unit TEXT NOT NULL,
        category TEXT NOT NULL,
        subcategory TEXT NOT NULL,
        brand TEXT NOT NULL,
        hsn_code TEXT,
        gst_percentage REAL,
        is_prescription_required INTEGER NOT NULL DEFAULT 0
      );
      ''');
    try {
      await customStatement(
        'ALTER TABLE medicine_catalog ADD COLUMN hsn_code TEXT;',
      );
    } catch (_) {}
    try {
      await customStatement(
        'ALTER TABLE medicine_catalog ADD COLUMN gst_percentage REAL;',
      );
    } catch (_) {}
    try {
      await customStatement(
        'ALTER TABLE medicine_catalog ADD COLUMN is_prescription_required INTEGER NOT NULL DEFAULT 0;',
      );
    } catch (_) {}
    await safeCreateIndex(
      'idx_med_cat_name',
      'CREATE INDEX IF NOT EXISTS idx_med_cat_name ON medicine_catalog (name COLLATE NOCASE);',
    );
    await safeCreateIndex(
      'idx_med_cat_generic',
      'CREATE INDEX IF NOT EXISTS idx_med_cat_generic ON medicine_catalog (generic_name COLLATE NOCASE);',
    );
    await safeCreateIndex(
      'idx_med_cat_brand',
      'CREATE INDEX IF NOT EXISTS idx_med_cat_brand ON medicine_catalog (brand COLLATE NOCASE);',
    );
    await safeCreateIndex(
      'idx_med_cat_cat',
      'CREATE INDEX IF NOT EXISTS idx_med_cat_cat ON medicine_catalog (category);',
    );
    await safeCreateIndex(
      'idx_med_cat_subcat',
      'CREATE INDEX IF NOT EXISTS idx_med_cat_subcat ON medicine_catalog (subcategory);',
    );

    await safeCreateTable('customer_notice_acknowledgements', '''
      CREATE TABLE IF NOT EXISTS customer_notice_acknowledgements (
        notice_id TEXT PRIMARY KEY,
        customer_id TEXT,
        installation_id TEXT,
        acknowledged_at TEXT,
        synced_to_server INTEGER DEFAULT 0
      );
      ''');
    await safeCreateIndex(
      'idx_notice_ack_lookup',
      'CREATE INDEX IF NOT EXISTS idx_notice_ack_lookup ON customer_notice_acknowledgements(notice_id, customer_id);',
    );

    try {
      final catCountRow = await customSelect(
        'SELECT COUNT(*) as c FROM medicine_catalog;',
      ).getSingle();
      final catCount = catCountRow.read<int>('c');

      final legacyCheckRow = await customSelect(
        "SELECT COUNT(*) as c FROM medicine_catalog WHERE name LIKE 'Sun-%' OR name LIKE '%Ultra Pharma%' OR name LIKE '%Max Healthcare%' LIMIT 1;",
      ).getSingle();
      final hasLegacy = legacyCheckRow.read<int>('c') > 0;

      final hasOldGstDefaultsRow = await customSelect(
        'SELECT COUNT(*) as c FROM medicine_catalog WHERE gst_percentage IS NOT NULL LIMIT 1;',
      ).getSingle();
      final hasOldGstDefaults = hasOldGstDefaultsRow.read<int>('c') > 0;

      final hasBrandsRow = await customSelect(
        "SELECT COUNT(*) as c FROM medicine_catalog WHERE brand IS NOT NULL AND brand != '' LIMIT 1;",
      ).getSingle();
      final hasBrands = hasBrandsRow.read<int>('c') > 0;

      final hasCatStrengthRow = await customSelect(
        "SELECT COUNT(*) as c FROM medicine_catalog WHERE strength IS NOT NULL AND strength != '' LIMIT 1;",
      ).getSingle();
      final hasCatStrength = hasCatStrengthRow.read<int>('c') > 0;

      final hasCatUnitsPerSheetRow = await customSelect(
        'SELECT COUNT(*) as c FROM medicine_catalog WHERE units_per_sheet != 0 LIMIT 1;',
      ).getSingle();
      final hasCatUnitsPerSheet = hasCatUnitsPerSheetRow.read<int>('c') > 0;

      if (catCount != kCanonicalDefaultMedicineCatalogue.length ||
          hasLegacy ||
          hasOldGstDefaults ||
          hasBrands ||
          hasCatStrength ||
          hasCatUnitsPerSheet) {
        await executeWithLockRetry(() async {
          await customStatement('DELETE FROM medicine_catalog;');
          await transaction(() async {
            for (final med in kCanonicalDefaultMedicineCatalogue) {
              final unifiedName = combineMedicineNameAndStrength(
                med.name,
                med.strength,
              );
              await customStatement(
                '''
                INSERT INTO medicine_catalog (name, generic_name, strength, dosage_form, units_per_sheet, base_unit, category, subcategory, brand, hsn_code, gst_percentage, is_prescription_required)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                ''',
                [
                  unifiedName,
                  med.genericName,
                  '',
                  med.dosageForm,
                  0,
                  med.baseUnit,
                  med.category,
                  med.subcategory,
                  '',
                  null,
                  null,
                  med.isPrescriptionRequired ? 1 : 0,
                ],
              );
            }
          });
        });
      }

      // Safely ensure all default medicine_catalog rows have null HSN/GST, empty strength, no forced brand, and 0 units_per_sheet
      await customStatement(
        'UPDATE medicine_catalog SET hsn_code = NULL, gst_percentage = NULL WHERE gst_percentage IS NOT NULL OR (hsn_code IS NOT NULL AND hsn_code != "");',
      );
      await customStatement(
        "UPDATE medicine_catalog SET brand = '', strength = '' WHERE (brand IS NOT NULL AND brand != '') OR (strength IS NOT NULL AND strength != '');",
      );
      await customStatement(
        'UPDATE medicine_catalog SET units_per_sheet = 0 WHERE units_per_sheet != 0;',
      );
      await customStatement(
        "UPDATE medicines SET units_per_sheet = 0 WHERE company = 'General Med' AND has_ever_been_stocked = 0 AND inventory_quantity <= 0 AND sold_as = 'sheets' AND units_per_sheet != 0;",
      );

      // Idempotent migration for existing medicines profiles (§1, §2, §3)
      final unmigratedRows = await customSelect(
        "SELECT id, name, strength, company FROM medicines WHERE (strength != '' AND strength IS NOT NULL) OR (company != '' AND company IS NOT NULL);",
      ).get();
      if (unmigratedRows.isNotEmpty) {
        final existingCleanNames = <String>{};
        final cleanRows = await customSelect(
          "SELECT id, LOWER(TRIM(name)) as n FROM medicines WHERE (strength = '' OR strength IS NULL) AND (company = '' OR company IS NULL);",
        ).get();
        for (final r in cleanRows) {
          existingCleanNames.add(r.read<String>('n'));
        }

        for (final r in unmigratedRows) {
          final id = r.read<int>('id');
          final rawName = r.read<String>('name');
          final rawStrength = r.read<String>('strength');
          var combined = combineMedicineNameAndStrength(rawName, rawStrength);
          final lower = combined.toLowerCase();
          if (existingCleanNames.contains(lower)) {
            combined = '$combined ($id)';
          }
          existingCleanNames.add(combined.toLowerCase());

          await customStatement(
            "UPDATE medicines SET name = ?, strength = '', company = '' WHERE id = ?;",
            [combined, id],
          );
        }
      }
    } catch (_) {}
  }

  // -------------------------------------------------------------
  // MEDICINES & STOCK METHODS
  // -------------------------------------------------------------

  Stream<List<Medicine>> watchActiveMedicines() {
    return customSelect(
      '''
      SELECT *
      FROM medicines m
      WHERE m.is_deleted = 0 AND (
        LOWER(TRIM(m.company)) != 'general med' OR m.inventory_quantity > 0 OR m.has_ever_been_stocked = 1
      )
      ORDER BY m.name ASC
      ''',
      readsFrom: {medicines},
    ).watch().map((rows) => rows.map((r) => medicines.map(r.data)).toList());
  }

  Stream<List<MedicineWithStock>> watchMedicinesWithStock() {
    final query = customSelect(
      '''
      SELECT m.id
      FROM medicines m
      WHERE m.is_deleted = 0 AND (
        LOWER(TRIM(m.company)) != 'general med' OR m.inventory_quantity > 0 OR m.has_ever_been_stocked = 1
      )
      ORDER BY m.updated_at DESC, m.created_at DESC, m.id DESC
      ''',
      readsFrom: {medicines, batches},
    );
    return query.watch().asyncMap((rows) async {
      final medIds = rows.map((r) => r.read<int>('id')).toList();
      if (medIds.isEmpty) return <MedicineWithStock>[];
      final meds = await (select(
        medicines,
      )..where((m) => m.id.isIn(medIds))).get();
      final medMap = {for (final m in meds) m.id: m};
      final allBatches =
          await (select(batches)
                ..where((b) => b.medicineId.isIn(medIds))
                ..orderBy([
                  (b) => OrderingTerm.desc(b.createdAt),
                  (b) => OrderingTerm.desc(b.id),
                ]))
              .get();
      final batchMap = <int, List<MedicineBatch>>{};
      for (final b in allBatches) {
        batchMap.putIfAbsent(b.medicineId, () => []).add(b);
      }
      final now = DateTime.now();
      return medIds.where((id) => medMap.containsKey(id)).map((id) {
        final med = medMap[id]!;
        final batchList = batchMap[med.id] ?? const <MedicineBatch>[];
        final double unexpiredBatchStock = batchList
            .where(
              (b) => !IndianDateFormatter.isBatchExpired(b.expiryDate, now),
            )
            .fold<double>(0.0, (sum, b) => sum + b.quantity);
        final double stock = math.max(
          med.inventoryQuantity,
          unexpiredBatchStock,
        );
        return MedicineWithStock(
          medicine: med,
          totalStock: stock,
          batches: batchList,
        );
      }).toList();
    });
  }

  /// Returns only active medicines that currently have available stock > 0 in operational inventory.
  /// Strictly excludes untouched default catalogue medicines, zero-stock, and depleted profiles (Requirement 2A).
  Future<List<MedicineWithStock>> getCurrentlyStockedMedicines() async {
    final activeRows = await customSelect(
      '''
      SELECT m.id
      FROM medicines m
      WHERE m.is_deleted = 0 AND (
        m.inventory_quantity > 0 OR
        EXISTS (
          SELECT 1 FROM batches b
          WHERE b.medicine_id = m.id
            AND b.quantity > 0
            AND b.expiry_date >= CAST(strftime('%s', 'now', 'localtime', 'start of month', 'utc') AS INTEGER)
        )
      )
      ORDER BY m.name ASC
      ''',
      readsFrom: {medicines, batches},
    ).get();

    final medIds = activeRows.map((r) => r.read<int>('id')).toList();
    if (medIds.isEmpty) return <MedicineWithStock>[];

    final meds = await (select(
      medicines,
    )..where((m) => m.id.isIn(medIds))).get();
    final medMap = {for (final m in meds) m.id: m};

    final allBatches =
        await (select(batches)
              ..where((b) => b.medicineId.isIn(medIds))
              ..orderBy([
                (b) => OrderingTerm.desc(b.createdAt),
                (b) => OrderingTerm.desc(b.id),
              ]))
            .get();

    final batchMap = <int, List<MedicineBatch>>{};
    for (final b in allBatches) {
      batchMap.putIfAbsent(b.medicineId, () => []).add(b);
    }

    final now = DateTime.now();
    final List<MedicineWithStock> results = [];

    for (final id in medIds) {
      final med = medMap[id];
      if (med == null) continue;
      final batchList = batchMap[med.id] ?? const <MedicineBatch>[];
      final double unexpiredBatchStock = batchList
          .where((b) => !IndianDateFormatter.isBatchExpired(b.expiryDate, now))
          .fold<double>(0.0, (sum, b) => sum + b.quantity);
      final double stock = math.max(med.inventoryQuantity, unexpiredBatchStock);

      // Exclude zero-stock or depleted medicine profiles
      if (stock > 0) {
        results.add(
          MedicineWithStock(
            medicine: med,
            totalStock: stock,
            batches: batchList,
          ),
        );
      }
    }

    return results;
  }

  // -------------------------------------------------------------
  // RECENT CHANGES: LOCAL ACTIVITY AUDIT LOG (§16, §17, §18, §19)
  // -------------------------------------------------------------

  Future<void> logActivity({
    required String actionType,
    required String entityType,
    int? entityId,
    required String description,
    String? metadata,
  }) async {
    try {
      await customInsert(
        'INSERT INTO recent_activities (action_type, entity_type, entity_id, description, metadata, created_at) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        variables: [
          Variable.withString(actionType),
          Variable.withString(entityType),
          Variable<int>(entityId),
          Variable.withString(description),
          Variable<String>(metadata),
          Variable.withString(DateTime.now().toIso8601String()),
        ],
        updates: {medicines},
      );

      // Auto-prune older activities to maintain low storage overhead (keep newest 50, §19)
      await customStatement(
        'DELETE FROM recent_activities WHERE id NOT IN ('
        '  SELECT id FROM recent_activities ORDER BY id DESC LIMIT 50'
        ');',
      );
    } catch (_) {
      // Safe non-blocking log
    }
  }

  Stream<List<RecentActivityItem>> watchRecentActivities({int limit = 20}) {
    return customSelect(
      'SELECT id, action_type, entity_type, entity_id, description, metadata, created_at '
      'FROM recent_activities '
      'ORDER BY id DESC '
      'LIMIT ?',
      variables: [Variable.withInt(limit)],
      readsFrom: {medicines},
    ).watch().map((rows) {
      return rows.map((r) {
        return RecentActivityItem(
          id: r.read<int>('id'),
          actionType: r.read<String>('action_type'),
          entityType: r.read<String>('entity_type'),
          entityId: r.readNullable<int>('entity_id'),
          description: r.read<String>('description'),
          metadata: r.readNullable<String>('metadata'),
          createdAt:
              DateTime.tryParse(r.read<String>('created_at')) ?? DateTime.now(),
        );
      }).toList();
    });
  }

  // -------------------------------------------------------------
  // RECENT 10 MEDICINES FOR SELL SCREEN (DATABASE QUERY WITH LIMIT 10 §3)
  // -------------------------------------------------------------

  Stream<List<MedicineWithStock>> watchRecentMedicinesWithStock({
    int limit = 10,
  }) {
    final query = customSelect(
      '''
      SELECT m.id
      FROM medicines m
      LEFT JOIN (
        SELECT si.medicine_id, MAX(s.sale_date) as max_sale
        FROM sale_items si
        JOIN sales s ON si.sale_id = s.id
        GROUP BY si.medicine_id
      ) recent_sales ON m.id = recent_sales.medicine_id
      WHERE m.is_deleted = 0 AND (
        LOWER(TRIM(m.company)) != 'general med' OR m.inventory_quantity > 0 OR m.has_ever_been_stocked = 1
      )
      ORDER BY COALESCE(recent_sales.max_sale, m.created_at) DESC
      LIMIT ?
      ''',
      variables: [Variable.withInt(limit)],
      readsFrom: {medicines, sales, saleItems, batches},
    );

    return query.watch().asyncMap((rows) async {
      final ids = rows.map((r) => r.read<int>('id')).toList();
      if (ids.isEmpty) return <MedicineWithStock>[];
      final meds = await (select(
        medicines,
      )..where((m) => m.id.isIn(ids))).get();
      final medMap = {for (final m in meds) m.id: m};

      final allBatches =
          await (select(batches)
                ..where((b) => b.medicineId.isIn(ids))
                ..orderBy([
                  (b) => OrderingTerm.asc(b.createdAt),
                  (b) => OrderingTerm.asc(b.id),
                ]))
              .get();
      final batchMap = <int, List<MedicineBatch>>{};
      for (final b in allBatches) {
        batchMap.putIfAbsent(b.medicineId, () => []).add(b);
      }

      final List<MedicineWithStock> list = [];
      for (final id in ids) {
        final med = medMap[id];
        if (med != null && !med.isDeleted) {
          final batchList = batchMap[id] ?? const <MedicineBatch>[];
          list.add(
            MedicineWithStock(
              medicine: med,
              totalStock: med.inventoryQuantity,
              batches: batchList,
            ),
          );
        }
      }
      return list;
    });
  }

  /// Watches the top 20 recommendations using the hybrid algorithm (§8):
  /// 1. Promoted medicine from immediate sale (is_promoted DESC).
  /// 2. Primary ranking: Medicines sold in rolling past 7 days (ranked by total_sold DESC, then last_sale_date DESC).
  /// 3. Secondary ranking (fallback): Unsold currently stocked medicines (most recently added/stocked first: updated_at DESC, id DESC).
  /// Never leaves recommendation area empty if eligible stocked medicines exist.
  Stream<List<MedicineWithStock>> watchTopSellingMedicinesRecommendations({
    int? promotedMedicineId,
    int limit = 20,
  }) {
    final now = DateTime.now();
    final sevenDaysAgo = now.subtract(const Duration(days: 7));
    final today = DateTime(now.year, now.month, now.day);

    final query = customSelect(
      '''
      WITH recent_seven_days AS (
        SELECT 
          si.medicine_id,
          SUM(si.quantity_sold) as total_sold,
          MAX(s.sale_date) as last_sale_date
        FROM sale_items si
        JOIN sales s ON si.sale_id = s.id
        WHERE s.sale_date >= ?
        GROUP BY si.medicine_id
      ),
      eligible_medicines AS (
        SELECT 
          m.id,
          m.name,
          m.updated_at,
          m.created_at,
          CASE WHEN m.id = ? THEN 1 ELSE 0 END as is_promoted,
          COALESCE(r.total_sold, 0.0) as total_sold,
          r.last_sale_date,
          CASE WHEN r.total_sold IS NOT NULL AND r.total_sold > 0 THEN 1 ELSE 0 END as has_sales
        FROM medicines m
        LEFT JOIN recent_seven_days r ON m.id = r.medicine_id
        WHERE m.is_deleted = 0
          AND m.inventory_quantity > 0
          AND EXISTS (
            SELECT 1 FROM batches b 
            WHERE b.medicine_id = m.id 
              AND b.quantity > 0 
              AND b.expiry_date >= ?
          )
      )
      SELECT id, is_promoted, total_sold, last_sale_date, has_sales
      FROM eligible_medicines
      ORDER BY 
        is_promoted DESC,
        has_sales DESC,
        total_sold DESC,
        last_sale_date DESC,
        updated_at DESC,
        id DESC
      LIMIT ?
      ''',
      variables: [
        Variable.withDateTime(sevenDaysAgo),
        Variable.withInt(promotedMedicineId ?? -1),
        Variable.withDateTime(today),
        Variable.withInt(limit),
      ],
      readsFrom: {medicines, batches, sales, saleItems},
    );

    return query.watch().asyncMap((rows) async {
      final ids = rows.map((r) => r.read<int>('id')).toList();
      if (ids.isEmpty) return <MedicineWithStock>[];

      final meds = await (select(
        medicines,
      )..where((m) => m.id.isIn(ids))).get();
      final medMap = {for (final m in meds) m.id: m};

      final allBatches =
          await (select(batches)
                ..where(
                  (b) =>
                      b.medicineId.isIn(ids) &
                      b.quantity.isBiggerThanValue(0.0) &
                      b.expiryDate.isBiggerOrEqualValue(today),
                )
                ..orderBy([
                  (b) => OrderingTerm.asc(b.expiryDate),
                  (b) => OrderingTerm.asc(b.createdAt),
                  (b) => OrderingTerm.asc(b.id),
                ]))
              .get();

      final batchMap = <int, List<MedicineBatch>>{};
      for (final b in allBatches) {
        batchMap.putIfAbsent(b.medicineId, () => []).add(b);
      }

      final List<MedicineWithStock> list = [];
      for (final id in ids) {
        final med = medMap[id];
        if (med != null && !med.isDeleted) {
          final batchList = batchMap[id] ?? const <MedicineBatch>[];
          list.add(
            MedicineWithStock(
              medicine: med,
              totalStock: med.inventoryQuantity,
              batches: batchList,
            ),
          );
        }
      }
      return list;
    });
  }

  /// Watches eligible available batches belonging to the recommended medicines (§8),
  /// maintaining FIFO ordering within each medicine.
  Stream<List<({Medicine med, MedicineBatch batch})>>
  watchTopSellingBatchesRecommendations({
    int? promotedMedicineId,
    int limit = 20,
  }) {
    final now = DateTime.now();
    final sevenDaysAgo = now.subtract(const Duration(days: 7));
    final today = DateTime(now.year, now.month, now.day);

    final query = customSelect(
      '''
      WITH recent_seven_days AS (
        SELECT 
          si.medicine_id,
          SUM(si.quantity_sold) as total_sold,
          MAX(s.sale_date) as last_sale_date
        FROM sale_items si
        JOIN sales s ON si.sale_id = s.id
        WHERE s.sale_date >= ?
        GROUP BY si.medicine_id
      ),
      eligible_medicines AS (
        SELECT 
          m.id,
          m.name,
          m.updated_at,
          m.created_at,
          CASE WHEN m.id = ? THEN 1 ELSE 0 END as is_promoted,
          COALESCE(r.total_sold, 0.0) as total_sold,
          r.last_sale_date,
          CASE WHEN r.total_sold IS NOT NULL AND r.total_sold > 0 THEN 1 ELSE 0 END as has_sales
        FROM medicines m
        LEFT JOIN recent_seven_days r ON m.id = r.medicine_id
        WHERE m.is_deleted = 0
          AND m.inventory_quantity > 0
          AND EXISTS (
            SELECT 1 FROM batches b 
            WHERE b.medicine_id = m.id 
              AND b.quantity > 0 
              AND b.expiry_date >= ?
          )
      )
      SELECT id, is_promoted, total_sold, last_sale_date, has_sales
      FROM eligible_medicines
      ORDER BY 
        is_promoted DESC,
        has_sales DESC,
        total_sold DESC,
        last_sale_date DESC,
        updated_at DESC,
        id DESC
      LIMIT ?
      ''',
      variables: [
        Variable.withDateTime(sevenDaysAgo),
        Variable.withInt(promotedMedicineId ?? -1),
        Variable.withDateTime(today),
        Variable.withInt(limit),
      ],
      readsFrom: {medicines, batches, sales, saleItems},
    );

    return query.watch().asyncMap((rows) async {
      final ids = rows.map((r) => r.read<int>('id')).toList();
      if (ids.isEmpty) return const [];

      final meds = await (select(
        medicines,
      )..where((m) => m.id.isIn(ids))).get();
      final medMap = {for (final m in meds) m.id: m};

      final allBatches =
          await (select(batches)
                ..where(
                  (b) =>
                      b.medicineId.isIn(ids) &
                      b.quantity.isBiggerThanValue(0.0) &
                      b.expiryDate.isBiggerOrEqualValue(today),
                )
                ..orderBy([
                  (b) => OrderingTerm.asc(b.expiryDate),
                  (b) => OrderingTerm.asc(b.createdAt),
                  (b) => OrderingTerm.asc(b.id),
                ]))
              .get();

      final batchMap = <int, List<MedicineBatch>>{};
      for (final b in allBatches) {
        batchMap.putIfAbsent(b.medicineId, () => []).add(b);
      }

      final List<({Medicine med, MedicineBatch batch})> result = [];
      for (final id in ids) {
        final med = medMap[id];
        if (med != null && !med.isDeleted) {
          final batchesForMed = batchMap[id] ?? const <MedicineBatch>[];
          for (final b in batchesForMed) {
            result.add((med: med, batch: b));
          }
        }
      }
      return result;
    });
  }

  // -------------------------------------------------------------
  // -------------------------------------------------------------
  // MEDICINE SEARCH PRIORITY HELPER (§4)
  // -------------------------------------------------------------

  static int medicineSearchPriority(Medicine m, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return 0;
    final name = m.name.toLowerCase();
    // Priority 1: Medicine name STARTS WITH the entered query
    if (name.startsWith(q)) return 1;
    // Priority 2: Medicine name contains the query elsewhere
    if (name.contains(q)) return 2;
    return 3;
  }

  static int compareMedicinesBySearchPriority(
    Medicine a,
    Medicine b,
    String query,
  ) {
    final q = query.trim().toLowerCase();
    final pa = medicineSearchPriority(a, q);
    final pb = medicineSearchPriority(b, q);
    if (pa != pb) return pa.compareTo(pb);
    if (pa == 1 || pa == 2) {
      final lenDiff = a.name.length.compareTo(b.name.length);
      if (lenDiff != 0) return lenDiff;
    }
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }

  static int storageMedicineTextMatchTier(Medicine m, String q) {
    if (q.isEmpty) return 0;
    final name = m.name.toLowerCase();

    if (name == q) return 1;
    if (name.startsWith(q)) return 2;
    if (name.contains(q)) return 3;
    return 4;
  }

  static bool isSheetBased(Medicine m) {
    return m.soldAs.toLowerCase() == 'sheets' || m.unitsPerSheet > 1;
  }

  static int compareMedicinesByStorageSearchPriority(
    Medicine a,
    Medicine b,
    String query,
  ) {
    // 1. Operational inventory membership takes precedence over untouched default catalogue
    final opA = isOperationalMedicine(a) ? 0 : 1;
    final opB = isOperationalMedicine(b) ? 0 : 1;
    if (opA != opB) return opA.compareTo(opB);

    final q = query.trim().toLowerCase();
    if (q.isNotEmpty) {
      // 2. Text match tier: exact name -> name prefix -> name substring -> company prefix -> company substring -> strength prefix -> strength substring -> other
      final tierA = storageMedicineTextMatchTier(a, q);
      final tierB = storageMedicineTextMatchTier(b, q);
      if (tierA != tierB) return tierA.compareTo(tierB);

      // 3. Among otherwise comparable matches, tablet/sheet-based profiles rank before syrup/individual-item
      final sheetA = isSheetBased(a) ? 0 : 1;
      final sheetB = isSheetBased(b) ? 0 : 1;
      if (sheetA != sheetB) return sheetA.compareTo(sheetB);

      // 4. Shorter/more specific name length for name matches, or company length for company matches
      if (tierA <= 3) {
        final lenComp = a.name.length.compareTo(b.name.length);
        if (lenComp != 0) return lenComp;
      } else if (tierA == 4 || tierA == 5) {
        final lenComp = a.company.length.compareTo(b.company.length);
        if (lenComp != 0) return lenComp;
      }
    } else {
      final sheetA = isSheetBased(a) ? 0 : 1;
      final sheetB = isSheetBased(b) ? 0 : 1;
      if (sheetA != sheetB) return sheetA.compareTo(sheetB);
    }

    // 5. Deterministic alphabetical and ID tie-breaker
    final nameComp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (nameComp != 0) return nameComp;

    final strComp = a.strength.toLowerCase().compareTo(
      b.strength.toLowerCase(),
    );
    if (strComp != 0) return strComp;

    return b.id.compareTo(a.id);
  }

  static bool isOperationalMedicine(Medicine m) {
    return !m.isDeleted &&
        (m.company.trim().toLowerCase() != 'general med' ||
            m.inventoryQuantity > 0 ||
            m.hasEverBeenStocked);
  }

  /// Returns true for legitimate batches whose expiry dates should trigger
  /// Medicine Expiry Reminders (`Expiring Soon` / `Expired`) — covering both
  /// manually assigned (`explicit`) and supplier purchase (`purchase`) batches
  /// while ignoring synthetic placeholders and staged drafts.
  static bool isAlertableBatch(MedicineBatch b) {
    if (b.batchSource != 'explicit' && b.batchSource != 'purchase') {
      return false;
    }
    if (b.batchNumber.startsWith('BAT-') &&
        b.batchNumber.length > 16 &&
        int.tryParse(b.batchNumber.substring(4, 16)) != null) {
      return false;
    }
    return true;
  }

  // DATABASE-DRIVEN SEARCH FOR SELL MEDICINE (§3, §4)
  // -------------------------------------------------------------

  Stream<List<MedicineWithStock>> watchSearchMedicinesWithStock(
    String query, {
    int limit = 100,
  }) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return watchRecentMedicinesWithStock(limit: 10);
    }
    final safeQ = q.replaceAll("'", "''");
    final sql =
        '''
      SELECT m.id
      FROM medicines m
      WHERE m.is_deleted = 0 AND (
        m.inventory_quantity > 0 OR m.has_ever_been_stocked = 1
      ) AND (
        LOWER(m.name) LIKE ? OR
        m.id IN (SELECT b.medicine_id FROM batches b WHERE LOWER(b.batch_number) LIKE ? AND b.quantity > 0)
      )
      ORDER BY
        CASE
          WHEN LOWER(m.name) = '$safeQ' THEN 0
          WHEN LOWER(m.name) LIKE '$safeQ%' THEN 1
          WHEN LOWER(m.name) LIKE '%$safeQ%' THEN 2
          WHEN m.id IN (SELECT b.medicine_id FROM batches b WHERE LOWER(b.batch_number) = '$safeQ' AND b.quantity > 0) THEN 3
          WHEN m.id IN (SELECT b.medicine_id FROM batches b WHERE LOWER(b.batch_number) LIKE '$safeQ%' AND b.quantity > 0) THEN 4
          WHEN m.id IN (SELECT b.medicine_id FROM batches b WHERE LOWER(b.batch_number) LIKE '%$safeQ%' AND b.quantity > 0) THEN 5
          ELSE 6
        END ASC, m.name ASC
      LIMIT ?
    ''';

    final queryObj = customSelect(
      sql,
      variables: [
        Variable.withString('%$q%'),
        Variable.withString('%$q%'),
        Variable.withInt(limit),
      ],
      readsFrom: {medicines, batches},
    );

    return queryObj.watch().asyncMap((rows) async {
      final ids = rows.map((r) => r.read<int>('id')).toList();
      if (ids.isEmpty) return <MedicineWithStock>[];
      final meds = await (select(
        medicines,
      )..where((m) => m.id.isIn(ids))).get();
      final medMap = {for (final m in meds) m.id: m};

      final allBatches =
          await (select(batches)
                ..where((b) => b.medicineId.isIn(ids))
                ..orderBy([
                  (b) => OrderingTerm.asc(b.createdAt),
                  (b) => OrderingTerm.asc(b.id),
                ]))
              .get();
      final batchMap = <int, List<MedicineBatch>>{};
      for (final b in allBatches) {
        batchMap.putIfAbsent(b.medicineId, () => []).add(b);
      }
      final List<MedicineWithStock> result = [];
      for (final id in ids) {
        final med = medMap[id];
        if (med != null && !med.isDeleted) {
          final batchList = batchMap[id] ?? const <MedicineBatch>[];
          result.add(
            MedicineWithStock(
              medicine: med,
              totalStock: med.inventoryQuantity,
              batches: batchList,
            ),
          );
        }
      }

      result.sort(
        (a, b) => compareMedicinesBySearchPriority(a.medicine, b.medicine, q),
      );
      return result;
    });
  }

  // -------------------------------------------------------------
  // COMPLETE DATABASE SEARCH FOR PURCHASE SCREEN (REQ 4, 5)
  // -------------------------------------------------------------

  Stream<List<MedicineWithStock>> watchSearchMedicinesForPurchase(
    String query, {
    int limit = 100,
  }) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return watchRecentMedicinesWithStock(limit: 10);
    }
    final safeQ = q.replaceAll("'", "''");
    final sql =
        '''
      SELECT m.id
      FROM medicines m
      WHERE m.is_deleted = 0 AND (
        LOWER(m.name) LIKE ? OR
        m.id IN (SELECT b.medicine_id FROM batches b WHERE LOWER(b.batch_number) LIKE ?)
      )
      ORDER BY
        CASE
          WHEN LOWER(m.name) = '$safeQ' THEN 0
          WHEN LOWER(m.name) LIKE '$safeQ%' THEN 1
          WHEN LOWER(m.name) LIKE '%$safeQ%' THEN 2
          ELSE 3
        END ASC, m.name ASC
      LIMIT ?
    ''';

    final queryObj = customSelect(
      sql,
      variables: [
        Variable.withString('%$q%'),
        Variable.withString('%$q%'),
        Variable.withInt(limit),
      ],
      readsFrom: {medicines, batches},
    );

    return queryObj.watch().asyncMap((rows) async {
      final ids = rows.map((r) => r.read<int>('id')).toList();
      if (ids.isEmpty) return <MedicineWithStock>[];
      final meds = await (select(
        medicines,
      )..where((m) => m.id.isIn(ids))).get();
      final medMap = {for (final m in meds) m.id: m};

      final allBatches =
          await (select(batches)
                ..where((b) => b.medicineId.isIn(ids))
                ..orderBy([
                  (b) => OrderingTerm.asc(b.createdAt),
                  (b) => OrderingTerm.asc(b.id),
                ]))
              .get();
      final batchMap = <int, List<MedicineBatch>>{};
      for (final b in allBatches) {
        batchMap.putIfAbsent(b.medicineId, () => []).add(b);
      }
      final List<MedicineWithStock> result = [];
      for (final id in ids) {
        final med = medMap[id];
        if (med != null && !med.isDeleted) {
          final batchList = batchMap[id] ?? const <MedicineBatch>[];
          result.add(
            MedicineWithStock(
              medicine: med,
              totalStock: med.inventoryQuantity,
              batches: batchList,
            ),
          );
        }
      }
      result.sort(
        (a, b) => compareMedicinesBySearchPriority(a.medicine, b.medicine, q),
      );
      return result;
    });
  }

  Stream<({int yourStockCount, int addToStockCount})>
  watchStorageSectionCounts({
    String? search,
    String? categoryFilter, // 'all', 'inStock', 'lowStock', 'outOfStock'
  }) {
    final q = search?.trim().toLowerCase() ?? '';
    final whereClauses = <String>['m.is_deleted = 0'];
    final variables = <Variable>[];

    if (q.isNotEmpty) {
      whereClauses.add('(LOWER(m.name) LIKE ?)');
      final pattern = '%$q%';
      variables.add(Variable.withString(pattern));
    }

    if (categoryFilter != null && categoryFilter != 'all') {
      if (categoryFilter == 'inStock') {
        whereClauses.add('m.inventory_quantity > m.min_stock_threshold');
      } else if (categoryFilter == 'lowStock') {
        whereClauses.add(
          'm.has_ever_been_stocked = 1 AND m.inventory_quantity > 0 AND m.inventory_quantity <= m.min_stock_threshold',
        );
      } else if (categoryFilter == 'outOfStock') {
        whereClauses.add(
          'm.has_ever_been_stocked = 1 AND m.inventory_quantity <= 0',
        );
      }
    }

    final whereSql = whereClauses.join(' AND ');
    final sql =
        '''
      SELECT
        COUNT(CASE WHEN (m.has_ever_been_stocked = 1 OR m.inventory_quantity > 0 OR LOWER(TRIM(m.company)) != 'general med') THEN 1 END) AS your_stock_count,
        COUNT(CASE WHEN NOT (m.has_ever_been_stocked = 1 OR m.inventory_quantity > 0 OR LOWER(TRIM(m.company)) != 'general med') THEN 1 END) AS add_to_stock_count
      FROM medicines m
      WHERE $whereSql
    ''';

    return customSelect(
      sql,
      variables: variables,
      readsFrom: {medicines, batches},
    ).watch().map((rows) {
      if (rows.isEmpty) {
        return (yourStockCount: 0, addToStockCount: 0);
      }
      final r = rows.first;
      return (
        yourStockCount: r.read<int>('your_stock_count'),
        addToStockCount: r.read<int>('add_to_stock_count'),
      );
    });
  }

  Future<({int yourStockCount, int addToStockCount})> getStorageSectionCounts({
    String? search,
    String? categoryFilter,
  }) async {
    return watchStorageSectionCounts(
      search: search,
      categoryFilter: categoryFilter,
    ).first;
  }

  // -------------------------------------------------------------
  // MEDICINE STORAGE: INITIAL BALANCED SECTIONS FOR NORMAL VIEW
  // -------------------------------------------------------------

  Stream<List<MedicineWithStock>> watchStorageInitialSections({
    int yourStockLimit = 30,
    int addToStockLimit = 30,
    int? targetMedicineId,
  }) {
    final targetOrder = targetMedicineId != null
        ? 'CASE WHEN m.id = $targetMedicineId THEN 0 ELSE 1 END, '
        : '';

    final yourStockSql =
        '''
      SELECT m.id
      FROM medicines m
      WHERE m.is_deleted = 0 AND (m.has_ever_been_stocked = 1 OR m.inventory_quantity > 0 OR LOWER(TRIM(m.company)) != 'general med')
      ORDER BY $targetOrder CASE WHEN (m.sold_as = 'sheets' OR m.units_per_sheet > 1) THEN 0 ELSE 1 END ASC, m.name ASC, m.id DESC
      LIMIT ?
    ''';

    final addToStockSql =
        '''
      SELECT m.id
      FROM medicines m
      WHERE m.is_deleted = 0 AND NOT (m.has_ever_been_stocked = 1 OR m.inventory_quantity > 0 OR LOWER(TRIM(m.company)) != 'general med')
      ORDER BY $targetOrder CASE WHEN (m.sold_as = 'sheets' OR m.units_per_sheet > 1) THEN 0 ELSE 1 END ASC, m.name ASC, m.id DESC
      LIMIT ?
    ''';

    final query = customSelect(
      '''
      SELECT id, 0 AS section_order FROM ($yourStockSql)
      UNION ALL
      SELECT id, 1 AS section_order FROM ($addToStockSql)
      ORDER BY section_order ASC
      ''',
      variables: [
        Variable.withInt(yourStockLimit),
        Variable.withInt(addToStockLimit),
      ],
      readsFrom: {medicines, batches},
    );

    return query.watch().asyncMap((rows) async {
      final ids = rows.map((r) => r.read<int>('id')).toList();
      if (ids.isEmpty) return <MedicineWithStock>[];

      final meds = await (select(
        medicines,
      )..where((m) => m.id.isIn(ids))).get();
      final medMap = {for (final m in meds) m.id: m};

      final allBatches =
          await (select(batches)
                ..where((b) => b.medicineId.isIn(ids))
                ..orderBy([
                  (b) => OrderingTerm.asc(b.createdAt),
                  (b) => OrderingTerm.asc(b.id),
                ]))
              .get();
      final batchMap = <int, List<MedicineBatch>>{};
      for (final b in allBatches) {
        batchMap.putIfAbsent(b.medicineId, () => []).add(b);
      }

      final List<MedicineWithStock> list = [];
      for (final id in ids) {
        final med = medMap[id];
        if (med != null && !med.isDeleted) {
          final batchList = batchMap[id] ?? const <MedicineBatch>[];
          list.add(
            MedicineWithStock(
              medicine: med,
              totalStock: med.inventoryQuantity,
              batches: batchList,
            ),
          );
        }
      }
      return list;
    });
  }

  // -------------------------------------------------------------
  // MEDICINE STORAGE: RECENT 10 / FULL STORAGE MODE PAGINATION (§6)
  // -------------------------------------------------------------

  Stream<List<MedicineWithStock>> watchStorageMedicinesWithStock({
    String? search,
    String? categoryFilter, // 'all', 'inStock', 'lowStock', 'outOfStock'
    int? targetMedicineId,
    int limit = 10,
    int offset = 0,
  }) {
    final q = search?.trim().toLowerCase() ?? '';
    final whereClauses = <String>['m.is_deleted = 0'];
    final variables = <Variable>[];

    if (q.isNotEmpty) {
      whereClauses.add('(LOWER(m.name) LIKE ?)');
      final pattern = '%$q%';
      variables.add(Variable.withString(pattern));
    }

    if (categoryFilter != null && categoryFilter != 'all') {
      if (categoryFilter == 'inStock') {
        whereClauses.add('m.inventory_quantity > m.min_stock_threshold');
      } else if (categoryFilter == 'lowStock') {
        whereClauses.add(
          'm.has_ever_been_stocked = 1 AND m.inventory_quantity > 0 AND m.inventory_quantity <= m.min_stock_threshold',
        );
      } else if (categoryFilter == 'outOfStock') {
        whereClauses.add(
          'm.has_ever_been_stocked = 1 AND m.inventory_quantity <= 0',
        );
      }
    }

    variables.add(Variable.withInt(limit));
    variables.add(Variable.withInt(offset));

    final targetOrder = targetMedicineId != null
        ? 'CASE WHEN m.id = $targetMedicineId THEN 0 ELSE 1 END, '
        : '';
    final safeQ = q.replaceAll("'", "''");

    // Inventory-aware priority: Operational medicines (hasEverBeenStocked == 1 or current stock > 0 or company != 'General Med')
    // appear first (0). Untouched, preloaded catalogue profiles appear second (1).
    final operationalOrder = '''
      CASE
        WHEN (m.has_ever_been_stocked = 1 OR m.inventory_quantity > 0 OR LOWER(TRIM(m.company)) != 'general med') THEN 0
        ELSE 1
      END ASC
    ''';

    final baseOrder = q.isNotEmpty
        ? '''
          $operationalOrder,
          CASE
            WHEN LOWER(m.name) = '$safeQ' THEN 1
            WHEN LOWER(m.name) LIKE '$safeQ%' THEN 2
            WHEN LOWER(m.name) LIKE '%$safeQ%' THEN 3
            ELSE 4
          END ASC,
          CASE
            WHEN (m.sold_as = 'sheets' OR m.units_per_sheet > 1) THEN 0
            ELSE 1
          END ASC,
          LENGTH(m.name) ASC,
          m.name ASC,
          m.id DESC
        '''
        : '''
          $operationalOrder,
          CASE
            WHEN (m.sold_as = 'sheets' OR m.units_per_sheet > 1) THEN 0
            ELSE 1
          END ASC,
          m.name ASC,
          m.id DESC
        ''';
    final orderByClause = '$targetOrder$baseOrder';

    final sql =
        '''
      SELECT m.id
      FROM medicines m
      WHERE ${whereClauses.join(' AND ')}
      ORDER BY $orderByClause
      LIMIT ? OFFSET ?
    ''';

    final query = customSelect(
      sql,
      variables: variables,
      readsFrom: {medicines, batches},
    );

    return query.watch().asyncMap((rows) async {
      final ids = rows.map((r) => r.read<int>('id')).toList();
      if (ids.isEmpty) return <MedicineWithStock>[];

      final meds = await (select(
        medicines,
      )..where((m) => m.id.isIn(ids))).get();
      final medMap = {for (final m in meds) m.id: m};

      final allBatches =
          await (select(batches)
                ..where((b) => b.medicineId.isIn(ids))
                ..orderBy([
                  (b) => OrderingTerm.asc(b.createdAt),
                  (b) => OrderingTerm.asc(b.id),
                ]))
              .get();
      final batchMap = <int, List<MedicineBatch>>{};
      for (final b in allBatches) {
        batchMap.putIfAbsent(b.medicineId, () => []).add(b);
      }

      final List<MedicineWithStock> list = [];
      for (final id in ids) {
        final med = medMap[id];
        if (med != null && !med.isDeleted) {
          final batchList = batchMap[id] ?? const <MedicineBatch>[];
          list.add(
            MedicineWithStock(
              medicine: med,
              totalStock: med.inventoryQuantity,
              batches: batchList,
            ),
          );
        }
      }
      if (q.isNotEmpty) {
        list.sort(
          (a, b) => compareMedicinesByStorageSearchPriority(
            a.medicine,
            b.medicine,
            q,
          ),
        );
      }
      return list;
    });
  }

  // -------------------------------------------------------------
  // DEDICATED BATCHES STREAM VIA SQL JOIN (FAST SINGLE QUERY)
  // -------------------------------------------------------------

  Stream<List<({Medicine med, MedicineBatch batch})>>
  watchAllBatchesWithMedicine({int limit = 10}) {
    final query =
        select(batches).join([
            innerJoin(medicines, medicines.id.equalsExp(batches.medicineId)),
          ])
          ..where(
            medicines.isDeleted.equals(false) &
                batches.batchSource.equals('explicit'),
          )
          ..orderBy([
            OrderingTerm.desc(batches.createdAt),
            OrderingTerm.desc(batches.id),
          ])
          ..limit(limit);

    return query.watch().map((rows) {
      return rows.map((row) {
        return (med: row.readTable(medicines), batch: row.readTable(batches));
      }).toList();
    });
  }

  Stream<List<({Medicine med, MedicineBatch batch})>> watchBatchesForSelling({
    String searchQuery = '',
    int limit = 20,
  }) {
    final clean = searchQuery.trim().toLowerCase();

    var query = select(batches).join([
      innerJoin(medicines, medicines.id.equalsExp(batches.medicineId)),
    ])..where(medicines.isDeleted.equals(false));

    if (clean.isNotEmpty) {
      query = query
        ..where(
          batches.batchNumber.collate(Collate.noCase).like('%$clean%') |
              medicines.name.collate(Collate.noCase).like('%$clean%'),
        );
    }

    final recentSaleOrder = CustomExpression<int>(
      'COALESCE((SELECT MAX(si.id) FROM sale_items si WHERE si.batch_id = batches.id), 0)',
    );

    final safeClean = clean.replaceAll("'", "''");
    final namePriorityOrder = CustomExpression<int>(
      "CASE "
      "WHEN LOWER(medicines.name) LIKE '$safeClean%' THEN 0 "
      "WHEN LOWER(medicines.name) LIKE '%$safeClean%' THEN 1 "
      "WHEN LOWER(batches.batch_number) LIKE '$safeClean%' THEN 2 "
      "WHEN LOWER(batches.batch_number) LIKE '%$safeClean%' THEN 3 "
      "ELSE 4 END",
    );

    query = query
      ..orderBy([
        OrderingTerm(
          expression: batches.quantity.isBiggerThanValue(0.0),
          mode: OrderingMode.desc,
        ),
        if (clean.isNotEmpty) OrderingTerm.asc(namePriorityOrder),
        OrderingTerm.asc(batches.expiryDate),
        OrderingTerm.desc(recentSaleOrder),
        OrderingTerm.desc(batches.createdAt),
        OrderingTerm.desc(batches.id),
      ])
      ..limit(clean.isEmpty ? limit : (limit < 50 ? 50 : limit));

    return query.watch().map((rows) {
      return rows.map((row) {
        return (med: row.readTable(medicines), batch: row.readTable(batches));
      }).toList();
    });
  }

  Stream<List<RecentBatchUnifiedItem>> watchRecentTenBatchesAndTrackers({
    int limit = 10,
  }) {
    late StreamController<List<RecentBatchUnifiedItem>> controller;
    StreamSubscription? sub;

    Future<void> emitLatest() async {
      try {
        final batchRows =
            await (select(batches).join([
                    innerJoin(
                      medicines,
                      medicines.id.equalsExp(batches.medicineId),
                    ),
                  ])
                  ..where(
                    medicines.isDeleted.equals(false) &
                        batches.batchSource.equals('explicit'),
                  )
                  ..orderBy([
                    OrderingTerm.desc(batches.createdAt),
                    OrderingTerm.desc(batches.id),
                  ])
                  ..limit(limit))
                .get();

        final standaloneRows =
            await (select(standaloneExpiryRecords)
                  ..orderBy([
                    (t) => OrderingTerm.desc(t.createdAt),
                    (t) => OrderingTerm.desc(t.id),
                  ])
                  ..limit(limit))
                .get();

        final List<RecentBatchUnifiedItem> combined = [];
        for (final row in batchRows) {
          final b = row.readTable(batches);
          // Filter out synthetic batches or legacy BAT-* artifacts
          if (b.batchNumber.startsWith('BAT-') &&
              b.batchNumber.length > 16 &&
              int.tryParse(b.batchNumber.substring(4, 16)) != null) {
            continue;
          }
          combined.add(
            StandardBatchUnifiedItem(med: row.readTable(medicines), batch: b),
          );
        }
        for (final s in standaloneRows) {
          combined.add(StandaloneBatchUnifiedItem(record: s));
        }

        combined.sort((a, b) {
          final cmp = b.createdAt.compareTo(a.createdAt);
          if (cmp != 0) return cmp;
          return b.id.compareTo(a.id);
        });

        if (!controller.isClosed) {
          controller.add(combined.take(limit).toList());
        }
      } catch (e, st) {
        if (!controller.isClosed) {
          controller.addError(e, st);
        }
      }
    }

    controller = StreamController<List<RecentBatchUnifiedItem>>(
      onListen: () {
        emitLatest();
        sub =
            tableUpdates(
              TableUpdateQuery.onAllTables([
                medicines,
                batches,
                standaloneExpiryRecords,
              ]),
            ).listen((_) {
              emitLatest();
            });
      },
      onCancel: () {
        sub?.cancel();
        controller.close();
      },
    );

    return controller.stream;
  }

  Future<List<MedicineWithStock>> getMedicinesWithStock() async {
    final meds = await (select(
      medicines,
    )..where((m) => m.isDeleted.equals(false))).get();
    if (meds.isEmpty) return <MedicineWithStock>[];
    final medIds = meds.map((m) => m.id).toList();
    final allBatches =
        await (select(batches)
              ..where((b) => b.medicineId.isIn(medIds))
              ..orderBy([
                (b) => OrderingTerm.asc(b.createdAt),
                (b) => OrderingTerm.asc(b.id),
              ]))
            .get();
    final batchMap = <int, List<MedicineBatch>>{};
    for (final b in allBatches) {
      batchMap.putIfAbsent(b.medicineId, () => []).add(b);
    }
    final now = DateTime.now();
    return meds.map((med) {
      final batchList = batchMap[med.id] ?? const <MedicineBatch>[];
      final double unexpiredBatchStock = batchList
          .where((b) => !IndianDateFormatter.isBatchExpired(b.expiryDate, now))
          .fold<double>(0.0, (sum, b) => sum + b.quantity);
      final double stock = math.max(med.inventoryQuantity, unexpiredBatchStock);
      return MedicineWithStock(
        medicine: med,
        totalStock: stock,
        batches: batchList,
      );
    }).toList();
  }

  Future<Medicine?> getMedicineById(int id) async {
    return (select(medicines)..where((m) => m.id.equals(id))).getSingleOrNull();
  }

  Future<MedicineWithStock?> getMedicineWithStockById(int id) async {
    final med = await (select(
      medicines,
    )..where((m) => m.id.equals(id))).getSingleOrNull();
    if (med == null) return null;
    final batchList =
        await (select(batches)
              ..where((b) => b.medicineId.equals(med.id))
              ..orderBy([
                (b) => OrderingTerm.asc(b.createdAt),
                (b) => OrderingTerm.asc(b.id),
              ]))
            .get();
    final now = DateTime.now();
    final double unexpiredBatchStock = batchList
        .where((b) => !IndianDateFormatter.isBatchExpired(b.expiryDate, now))
        .fold<double>(0.0, (sum, b) => sum + b.quantity);
    final double stock = math.max(med.inventoryQuantity, unexpiredBatchStock);
    return MedicineWithStock(
      medicine: med,
      totalStock: stock,
      batches: batchList,
    );
  }

  Future<List<Medicine>> getAllMedicines() {
    return (select(medicines)..where((m) => m.isDeleted.equals(false))).get();
  }

  /// Authoritative duplicate lookup by normalized identity: Medicine Name ONLY (§1, §2)
  Future<Medicine?> findMedicineByIdentity(
    String name, [
    String? strength,
    String? company,
    int? excludeId,
  ]) async {
    final cleanName = name.trim();
    final normName = normalizeMedicineName(cleanName);

    if (normName.isEmpty) {
      return null;
    }

    // Fast indexed path matching cleaned name
    final candidates =
        await (select(medicines)..where(
              (m) =>
                  m.isDeleted.equals(false) &
                  (excludeId != null
                      ? m.id.equals(excludeId).not()
                      : const Constant(true)) &
                  m.name.lower().equals(cleanName.trim().toLowerCase()),
            ))
            .get();

    for (final m in candidates) {
      if (excludeId != null && m.id == excludeId) continue;
      if (normalizeMedicineName(m.name) == normName) {
        return m;
      }
    }

    // Fallback if name in database had multiple spaces or formatting variations
    final allActive =
        await (select(medicines)..where(
              (m) =>
                  m.isDeleted.equals(false) &
                  (excludeId != null
                      ? m.id.equals(excludeId).not()
                      : const Constant(true)),
            ))
            .get();
    for (final m in allActive) {
      if (excludeId != null && m.id == excludeId) continue;
      if (normalizeMedicineName(m.name) == normName) {
        return m;
      }
    }

    return null;
  }

  Future<List<Medicine>> findExistingProfilesByName(
    String namePrefix, {
    int limit = 20,
  }) async {
    final q = namePrefix.trim().toLowerCase();
    if (q.isEmpty) return [];
    final safeQ = q.replaceAll("'", "''");
    final rows = await customSelect(
      '''
      SELECT *
      FROM medicines m
      WHERE m.is_deleted = 0 AND (
        m.inventory_quantity > 0 OR m.has_ever_been_stocked = 1
      ) AND (
        LOWER(m.name) LIKE '%$safeQ%'
      )
      ORDER BY
        CASE
          WHEN LOWER(m.name) LIKE '$safeQ%' THEN 1
          WHEN LOWER(m.name) LIKE '%$safeQ%' THEN 2
          ELSE 3
        END ASC, LENGTH(m.name) ASC, m.name ASC
      LIMIT ?
      ''',
      variables: [Variable.withInt(limit)],
      readsFrom: {medicines},
    ).get();
    final list = rows.map((r) => medicines.map(r.data)).toList();
    list.sort((a, b) => compareMedicinesBySearchPriority(a, b, q));
    return list;
  }

  Future<int> addMedicineWithInitialStock({
    required String name,
    String strength = '',
    String company = '',
    required String placement,
    required String soldAs,
    required int unitsPerSheet,
    required double sellingPrice, // Base individual-unit selling price (§5)
    required double minStockThreshold,
    required double initialQuantity,
    bool isQuantityInSheets = false, // Mutually exclusive option (§4)
    String? initialBatchNumber,
    DateTime? initialExpiryDate,
    int reminderDays = 30,
    String? hsnCode,
    double? gstPercentage,
    double discountPercent = 0.0,
    bool isPrescriptionRequired = false,
    double purchasePrice = 0.0,
  }) async {
    return transaction(() async {
      final cleanName = name.trim();
      // Convert to base individual units (§4 & §5)
      final double baseUnits =
          (isQuantityInSheets && soldAs == 'sheets' && unitsPerSheet > 1)
          ? (initialQuantity * unitsPerSheet)
          : initialQuantity;

      final existing = await findMedicineByIdentity(cleanName);
      if (existing != null) {
        final isUnstockedCatalogue =
            !existing.isDeleted &&
            !existing.hasEverBeenStocked &&
            existing.inventoryQuantity <= 0;

        if (isUnstockedCatalogue) {
          await (update(
            medicines,
          )..where((m) => m.id.equals(existing.id))).write(
            MedicinesCompanion(
              placement: Value(
                placement.trim().isNotEmpty
                    ? placement.trim()
                    : existing.placement,
              ),
              company: Value(
                company.trim().isNotEmpty
                    ? company.trim()
                    : (existing.company.trim().toLowerCase() == 'general med'
                        ? ''
                        : existing.company),
              ),
              strength: Value(
                strength.trim().isNotEmpty
                    ? strength.trim()
                    : existing.strength,
              ),
              soldAs: Value(soldAs),
              unitsPerSheet: Value(unitsPerSheet),
              sellingPrice: Value(
                sellingPrice > 0 ? sellingPrice : existing.sellingPrice,
              ),
              minStockThreshold: Value(minStockThreshold),
              inventoryQuantity: Value(baseUnits),
              hasEverBeenStocked: const Value(true),
              discountPercent: Value(discountPercent),
              hsnCode: hsnCode != null && hsnCode.trim().isNotEmpty
                  ? Value(hsnCode.trim())
                  : const Value.absent(),
              gstPercentage: gstPercentage != null
                  ? Value(gstPercentage)
                  : const Value.absent(),
              isPrescriptionRequired: Value(isPrescriptionRequired),
              updatedAt: Value(DateTime.now()),
            ),
          );

          if (baseUnits > 0 &&
              initialBatchNumber != null &&
              initialBatchNumber.trim().isNotEmpty) {
            final now = DateTime.now();
            await into(batches).insert(
              BatchesCompanion.insert(
                medicineId: existing.id,
                batchNumber: initialBatchNumber.trim(),
                expiryDate:
                    initialExpiryDate ?? now.add(const Duration(days: 365)),
                reminderDays: Value(reminderDays),
                quantity: baseUnits,
                purchasePrice: Value(purchasePrice),
                batchSource: const Value('explicit'),
                createdAt: Value(now),
              ),
            );
          }

          notifyUpdates({
            TableUpdate.onTable(medicines, kind: UpdateKind.update),
          });
          return existing.id;
        }

        throw MedicineDuplicateException(
          'A medicine profile with this exact name already exists in Medicine Storage.',
          existing: existing,
        );
      }

      // Check if a soft-deleted record with this identity exists in the database (§5, §18)
      final deletedCandidates =
          await (select(medicines)..where(
                (m) =>
                    m.isDeleted.equals(true) &
                    m.name.lower().equals(cleanName.toLowerCase()),
              ))
              .get();
      Medicine? deletedRecord;
      final normName = normalizeMedicineName(cleanName);
      for (final m in deletedCandidates) {
        if (normalizeMedicineName(m.name) == normName) {
          deletedRecord = m;
          break;
        }
      }

      final int medId;
      if (deletedRecord != null) {
        medId = deletedRecord.id;
        await (update(medicines)..where((m) => m.id.equals(medId))).write(
          MedicinesCompanion(
            name: Value(cleanName),
            strength: const Value(''),
            company: const Value(''),
            placement: Value(placement.trim()),
            soldAs: Value(soldAs),
            unitsPerSheet: Value(unitsPerSheet),
            sellingPrice: Value(sellingPrice),
            minStockThreshold: Value(minStockThreshold),
            inventoryQuantity: Value(baseUnits),
            hasEverBeenStocked: const Value(true),
            discountPercent: Value(discountPercent),
            hsnCode: Value(
              hsnCode?.trim().isEmpty == true ? null : hsnCode?.trim(),
            ),
            gstPercentage: Value(gstPercentage),
            isPrescriptionRequired: Value(isPrescriptionRequired),
            isDeleted: const Value(false),
            outOfStockReminderDismissed: const Value(false),
            updatedAt: Value(DateTime.now()),
          ),
        );
      } else {
        medId = await into(medicines).insert(
          MedicinesCompanion.insert(
            name: cleanName,
            strength: strength.trim(),
            company: company.trim(),
            placement: placement.trim(),
            soldAs: soldAs,
            unitsPerSheet: Value(unitsPerSheet),
            sellingPrice: sellingPrice,
            minStockThreshold: minStockThreshold,
            inventoryQuantity: Value(baseUnits),
            hasEverBeenStocked: Value(baseUnits > 0),
            discountPercent: Value(discountPercent),
            hsnCode: Value(
              hsnCode?.trim().isEmpty == true ? null : hsnCode?.trim(),
            ),
            gstPercentage: Value(gstPercentage),
            isPrescriptionRequired: Value(isPrescriptionRequired),
            isDeleted: const Value(false),
            outOfStockReminderDismissed: const Value(false),
          ),
        );
      }

      // Medicine creation creates ONLY the medicine profile by default.
      // If an explicit batch number and expiry date were provided, attach it as an explicit batch.
      if (initialBatchNumber != null &&
          initialBatchNumber.trim().isNotEmpty &&
          initialExpiryDate != null) {
        await into(batches).insert(
          BatchesCompanion.insert(
            medicineId: medId,
            batchNumber: initialBatchNumber.trim(),
            expiryDate: initialExpiryDate,
            quantity: baseUnits,
            reminderDays: Value(reminderDays),
            purchasePrice: Value(purchasePrice),
            batchSource: const Value('explicit'),
          ),
        );
      }

      await logActivity(
        actionType: 'medicine_create',
        entityType: 'medicine',
        entityId: medId,
        description:
            'Created medicine profile — ${name.trim()} ${strength.trim()}',
      );

      if (baseUnits > 0) {
        await logActivity(
          actionType: 'stock_add',
          entityType: 'medicine',
          entityId: medId,
          description:
              'Added ${baseUnits.toInt()} units — ${name.trim()} ${strength.trim()}',
        );
      }

      await _syncStockTransitions(medId);

      return medId;
    });
  }

  // -------------------------------------------------------------
  // ADD QUANTITY TO EXISTING MEDICINE (MUTUALLY EXCLUSIVE UNITS VS SHEETS §4, §8.1, §10)
  // -------------------------------------------------------------

  Future<void> addQuantityToExistingMedicine({
    required int medicineId,
    required double quantity,
    required bool isSheets,
    String? batchNumber,
    DateTime? expiryDate,
    int reminderDays = 30,
    double purchasePrice = 0.0,
  }) async {
    return transaction(() async {
      final med = await (select(
        medicines,
      )..where((m) => m.id.equals(medicineId))).getSingleOrNull();
      if (med == null || med.isDeleted) {
        throw Exception('Medicine profile not found.');
      }

      final double baseUnits = (isSheets && med.unitsPerSheet > 1)
          ? (quantity * med.unitsPerSheet)
          : quantity;

      if (baseUnits <= 0) {
        throw Exception('Added quantity must be greater than zero.');
      }

      // Update inventory quantity directly on the medicine profile
      await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
        MedicinesCompanion(
          inventoryQuantity: Value(med.inventoryQuantity + baseUnits),
          hasEverBeenStocked: const Value(true),
          outOfStockReminderDismissed: const Value(false),
          updatedAt: Value(DateTime.now()),
        ),
      );

      // Adding quantity affects ONLY medicine profile inventory by default.
      // If an explicit batch number and expiry date were provided, attach/update it as an explicit batch.
      if (batchNumber != null &&
          batchNumber.trim().isNotEmpty &&
          expiryDate != null) {
        final bNum = batchNumber.trim();
        final existingBatch =
            await (select(batches)
                  ..where(
                    (b) =>
                        b.medicineId.equals(medicineId) &
                        b.batchNumber.collate(Collate.noCase).equals(bNum),
                  )
                  ..limit(1))
                .getSingleOrNull();

        if (existingBatch != null) {
          await (update(
            batches,
          )..where((b) => b.id.equals(existingBatch.id))).write(
            BatchesCompanion(
              quantity: Value(existingBatch.quantity + baseUnits),
              expiryDate: Value(expiryDate),
              reminderDays: Value(reminderDays),
              purchasePrice: Value(
                purchasePrice > 0 ? purchasePrice : existingBatch.purchasePrice,
              ),
              batchSource: const Value('explicit'),
            ),
          );
          if (existingBatch.expiryDate != expiryDate ||
              existingBatch.reminderDays != reminderDays) {
            try {
              await customStatement(
                'DELETE FROM seen_reminders WHERE reminder_key IN (?, ?);',
                [
                  'expiringSoon_${existingBatch.id}',
                  'expired_${existingBatch.id}',
                ],
              );
              if (!_notificationChangesController.isClosed) {
                _notificationChangesController.add(null);
              }
            } catch (_) {}
          }
        } else {
          await into(batches).insert(
            BatchesCompanion.insert(
              medicineId: medicineId,
              batchNumber: bNum,
              expiryDate: expiryDate,
              quantity: baseUnits,
              reminderDays: Value(reminderDays),
              purchasePrice: Value(purchasePrice),
              batchSource: const Value('explicit'),
            ),
          );
        }
      }

      await logActivity(
        actionType: 'stock_add',
        entityType: 'medicine',
        entityId: medicineId,
        description: 'Added ${baseUnits.toInt()} units — ${med.name}',
      );
    });
  }

  // -------------------------------------------------------------
  // SUBTRACT QUANTITY FROM EXISTING MEDICINE (UNITS VS SHEETS)
  // -------------------------------------------------------------

  Future<void> subtractQuantityFromMedicine({
    required int medicineId,
    required double quantity,
    required bool isSheets,
    int? batchId,
  }) async {
    return transaction(() async {
      final med = await (select(
        medicines,
      )..where((m) => m.id.equals(medicineId))).getSingleOrNull();
      if (med == null || med.isDeleted) {
        throw Exception('Medicine profile not found.');
      }

      final double baseUnits = (isSheets && med.unitsPerSheet > 1)
          ? (quantity * med.unitsPerSheet)
          : quantity;

      if (baseUnits <= 0) {
        throw Exception('Subtracted quantity must be greater than zero.');
      }

      if (batchId != null) {
        final targetBatch = await (select(
          batches,
        )..where((b) => b.id.equals(batchId))).getSingleOrNull();
        if (targetBatch == null) {
          throw Exception('Selected batch not found.');
        }

        if (baseUnits > targetBatch.quantity) {
          throw Exception(
            'Cannot subtract ${baseUnits.toInt()} units. Batch ${targetBatch.batchNumber} only has ${targetBatch.quantity.toInt()} units available in stock.',
          );
        }

        // Deduct from the selected batch
        final double newBatchQty = math.max(0.0, targetBatch.quantity - baseUnits);
        await (update(batches)..where((b) => b.id.equals(batchId))).write(
          BatchesCompanion(quantity: Value(newBatchQty)),
        );

        // Deduct from medicine inventoryQuantity, ensuring it never goes below zero
        final double newInvQty = math.max(0.0, med.inventoryQuantity - baseUnits);
        await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
          MedicinesCompanion(
            inventoryQuantity: Value(newInvQty),
            updatedAt: Value(DateTime.now()),
          ),
        );

        await logActivity(
          actionType: 'stock_subtract',
          entityType: 'medicine',
          entityId: medicineId,
          description:
              'Subtracted ${baseUnits.toInt()} units from batch ${targetBatch.batchNumber} — ${med.name}',
        );
      } else {
        // Calculate current effective total stock
        final allBatches =
            await (select(batches)
                  ..where((b) => b.medicineId.equals(medicineId))
                  ..orderBy([
                    (b) => OrderingTerm.asc(b.createdAt),
                    (b) => OrderingTerm.asc(b.id),
                  ]))
                .get();
        final now = DateTime.now();
        final double unexpiredBatchStock = allBatches
            .where((b) => !IndianDateFormatter.isBatchExpired(b.expiryDate, now))
            .fold<double>(0.0, (sum, b) => sum + b.quantity);
        final double totalCurrentStock = math.max(
          med.inventoryQuantity,
          unexpiredBatchStock,
        );

        if (baseUnits > totalCurrentStock) {
          throw Exception(
            'Cannot subtract ${baseUnits.toInt()} units. Only ${totalCurrentStock.toInt()} units available in stock.',
          );
        }

        // Deduct from medicine inventoryQuantity, ensuring it never goes below zero
        final double newInvQty = math.max(0.0, med.inventoryQuantity - baseUnits);
        await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
          MedicinesCompanion(
            inventoryQuantity: Value(newInvQty),
            updatedAt: Value(DateTime.now()),
          ),
        );

        // If explicit batches exist, deduct from oldest available batch FIFO
        double remainingToDeduct = baseUnits;
        for (final b in allBatches) {
          if (remainingToDeduct <= 0) break;
          if (b.quantity <= 0) continue;
          final deductFromBatch = math.min(b.quantity, remainingToDeduct);
          await (update(batches)..where((x) => x.id.equals(b.id))).write(
            BatchesCompanion(quantity: Value(b.quantity - deductFromBatch)),
          );
          remainingToDeduct -= deductFromBatch;
        }

        await logActivity(
          actionType: 'stock_subtract',
          entityType: 'medicine',
          entityId: medicineId,
          description: 'Subtracted ${baseUnits.toInt()} units — ${med.name}',
        );
      }
    });
  }

  // -------------------------------------------------------------
  // DELETE MEDICINE PROFILE (§8.2)
  // Preserves historical sales/purchases integrity while purging active inventory
  // -------------------------------------------------------------

  Future<void> deleteMedicine(int medicineId) async {
    return transaction(() async {
      final med = await (select(
        medicines,
      )..where((m) => m.id.equals(medicineId))).getSingleOrNull();
      await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
        MedicinesCompanion(
          isDeleted: const Value(true),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await (delete(
        batches,
      )..where((b) => b.medicineId.equals(medicineId))).go();

      await logActivity(
        actionType: 'medicine_delete',
        entityType: 'medicine',
        entityId: medicineId,
        description: 'Deleted medicine profile — ${med?.name ?? "Medicine"}',
      );
    });
  }

  // -------------------------------------------------------------
  // BATCH DELETION (§13)
  // Deleting a batch does NOT delete the medicine profile
  // -------------------------------------------------------------

  Future<void> deleteBatch(int batchId) async {
    await transaction(() async {
      final batch = await (select(
        batches,
      )..where((b) => b.id.equals(batchId))).getSingleOrNull();
      Medicine? med;
      if (batch != null) {
        med = await (select(
          medicines,
        )..where((m) => m.id.equals(batch.medicineId))).getSingleOrNull();
      }

      await (delete(batches)..where((b) => b.id.equals(batchId))).go();

      if (batch != null && med != null) {
        final int medId = med.id;
        final remainingBatches = await (select(
          batches,
        )..where((b) => b.medicineId.equals(medId))).get();
        final double remainingStock = remainingBatches.fold<double>(
          0.0,
          (sum, b) => sum + b.quantity,
        );
        final double newMedQty = remainingBatches.isEmpty
            ? math.max(0.0, med.inventoryQuantity - batch.quantity)
            : math.max(remainingStock, med.inventoryQuantity - batch.quantity);

        await (update(medicines)..where((m) => m.id.equals(medId))).write(
          MedicinesCompanion(
            inventoryQuantity: Value(newMedQty),
            updatedAt: Value(DateTime.now()),
          ),
        );
      }

      try {
        await customStatement(
          "DELETE FROM seen_reminders WHERE reminder_key IN (?, ?);",
          ['expiringSoon_$batchId', 'expired_$batchId'],
        );
      } catch (_) {}

      try {
        await NotificationService.cancelBatchExpiryNotifications(batchId);
      } catch (_) {}

      if (batch != null) {
        await logActivity(
          actionType: 'batch_delete',
          entityType: 'batch',
          entityId: batchId,
          description:
              'Deleted batch ${batch.batchNumber} — ${med?.name ?? "Medicine"}',
        );
        _notificationChangesController.add(null);
        notifyUpdates({
          TableUpdate.onTable(batches, kind: UpdateKind.delete),
          TableUpdate.onTable(medicines, kind: UpdateKind.update),
        });
      }
    });
  }

  // -------------------------------------------------------------
  // OUT OF STOCK REMINDER DISMISSAL (§14)
  // Removes from reminder UI without deleting medicine profile
  // -------------------------------------------------------------

  Future<void> dismissOutOfStockReminder(int medicineId) async {
    await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
      const MedicinesCompanion(outOfStockReminderDismissed: Value(true)),
    );
    try {
      await customStatement(
        "DELETE FROM seen_reminders WHERE reminder_key = ?;",
        ['outOfStock_$medicineId'],
      );
    } catch (_) {}
  }

  Future<void> updateMedicine(MedicinesCompanion med) async {
    final current = await (select(
      medicines,
    )..where((m) => m.id.equals(med.id.value))).getSingleOrNull();

    // CRITICAL: Check for identity collision if name changed (§1, §2)
    if (med.name.present) {
      if (current != null) {
        final targetName = med.name.value.trim();
        final isIdentityUnchanged =
            normalizeMedicineName(targetName) ==
            normalizeMedicineName(current.name);

        if (!isIdentityUnchanged) {
          final existing = await findMedicineByIdentity(
            targetName,
            null,
            null,
            current.id,
          );
          if (existing != null && existing.id != current.id) {
            throw MedicineDuplicateException(
              'Another medicine profile with this exact name already exists in Medicine Storage.',
              existing: existing,
            );
          }
        }
      }
    }

    // CRITICAL: Use write() instead of replace() so absent columns (like inventoryQuantity, createdAt, isDeleted) are NOT overwritten with defaults!
    await (update(
      medicines,
    )..where((m) => m.id.equals(med.id.value))).write(med);
    final descName = med.name.present
        ? med.name.value
        : (current?.name ?? '${med.id.value}');
    await logActivity(
      actionType: 'medicine_edit',
      entityType: 'medicine',
      entityId: med.id.value,
      description: 'Edited medicine profile — $descName',
    );
  }

  /// Safely updates medicine name without touching stock, batches, or relationships.
  Future<void> updateMedicineIdentity({
    required int medicineId,
    required String name,
    String strength = '',
    String company = '',
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError('Medicine name cannot be empty.');
    }

    final existing = await findMedicineByIdentity(
      cleanName,
      null,
      null,
      medicineId,
    );
    if (existing != null && existing.id != medicineId) {
      throw MedicineDuplicateException(
        'Another medicine profile with this exact name already exists in Medicine Storage.',
        existing: existing,
      );
    }

    await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
      MedicinesCompanion(
        name: Value(cleanName),
        strength: Value(strength.trim()),
        company: Value(company.trim()),
        updatedAt: Value(DateTime.now()),
      ),
    );

    await logActivity(
      actionType: 'medicine_identity_edit',
      entityType: 'medicine',
      entityId: medicineId,
      description: 'Updated medicine name to $cleanName',
    );
  }

  /// Atomically corrects/sets the total stock quantity for a medicine (§2, §3, §4)
  Future<void> setMedicineTotalQuantity(
    int medicineId,
    double targetBaseUnits,
  ) async {
    if (targetBaseUnits < 0) {
      throw Exception('Stock quantity cannot be negative.');
    }
    return transaction(() async {
      final med = await (select(
        medicines,
      )..where((m) => m.id.equals(medicineId))).getSingleOrNull();
      if (med == null || med.isDeleted) {
        throw Exception('Medicine profile not found.');
      }

      final oldTotal = med.inventoryQuantity;
      if (oldTotal == targetBaseUnits) return;

      await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
        MedicinesCompanion(
          inventoryQuantity: Value(targetBaseUnits),
          hasEverBeenStocked: targetBaseUnits > 0
              ? const Value(true)
              : const Value.absent(),
          outOfStockReminderDismissed: targetBaseUnits > 0
              ? const Value(false)
              : const Value.absent(),
          updatedAt: Value(DateTime.now()),
        ),
      );

      await logActivity(
        actionType: 'stock_edit',
        entityType: 'medicine',
        entityId: medicineId,
        description:
            'Set stock quantity for ${med.name} — ${oldTotal.toInt()} → ${targetBaseUnits.toInt()} units',
      );

      await _syncStockTransitions(
        medicineId,
        isReduction: targetBaseUnits < oldTotal,
      );
    });
  }

  Future<void> updateMedicinePlacement(int id, String placement) async {
    await (update(medicines)..where((m) => m.id.equals(id))).write(
      MedicinesCompanion(
        placement: Value(placement),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> updateMedicineUnitsPerSheet(int id, int unitsPerSheet) async {
    await (update(medicines)..where((m) => m.id.equals(id))).write(
      MedicinesCompanion(
        unitsPerSheet: Value(unitsPerSheet),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> updateMedicineSellingPrice(int id, double sellingPrice) async {
    await (update(medicines)..where((m) => m.id.equals(id))).write(
      MedicinesCompanion(
        sellingPrice: Value(sellingPrice),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> updateMedicineHsnAndGst({
    required int medicineId,
    String? hsnCode,
    double? gstPercentage,
  }) async {
    final trimmedHsn = hsnCode?.trim();
    final hasHsn = trimmedHsn != null && trimmedHsn.isNotEmpty;
    final hasGst = gstPercentage != null;
    if (!hasHsn && !hasGst) return;
    await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
      MedicinesCompanion(
        hsnCode: hasHsn ? Value(trimmedHsn) : const Value.absent(),
        gstPercentage: hasGst ? Value(gstPercentage) : const Value.absent(),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Updates pack size (`unitsPerSheet`) and/or base individual-unit `sellingPrice`
  /// on an existing medicine profile when edited inline in Review Scanned Purchase.
  Future<void> updateMedicinePackAndSellingPrice({
    required int medicineId,
    int? unitsPerSheet,
    double? sellingPrice,
  }) async {
    final hasUps = unitsPerSheet != null && unitsPerSheet > 0;
    final hasSelling = sellingPrice != null && sellingPrice >= 0;
    if (!hasUps && !hasSelling) return;
    await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
      MedicinesCompanion(
        unitsPerSheet: hasUps ? Value(unitsPerSheet) : const Value.absent(),
        sellingPrice: hasSelling ? Value(sellingPrice) : const Value.absent(),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> _syncStockTransitions(
    int medicineId, {
    bool isReduction = false,
  }) async {
    final now = DateTime.now();
    final med = await (select(
      medicines,
    )..where((m) => m.id.equals(medicineId))).getSingleOrNull();

    if (med != null) {
      final totalStock = med.inventoryQuantity;
      final minStock = med.minStockThreshold;

      // Touch updatedAt and reset dismissed flag if stock was replenished
      if (totalStock > 0) {
        await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
          MedicinesCompanion(
            hasEverBeenStocked: const Value(true),
            outOfStockReminderDismissed: const Value(false),
            updatedAt: Value(now),
          ),
        );
      } else {
        await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
          MedicinesCompanion(updatedAt: Value(now)),
        );
      }

      try {
        if (totalStock <= 0) {
          if (isReduction) {
            // Reached out of stock through a reduction/sale: clear seen status so reminder count increments
            await customStatement(
              "DELETE FROM seen_reminders WHERE reminder_key = ?;",
              ['outOfStock_$medicineId'],
            );
            await customStatement(
              "DELETE FROM seen_reminders WHERE reminder_key = ?;",
              ['lowStock_$medicineId'],
            );
          }
        } else if (totalStock <= minStock) {
          // Low stock reached: clear seen status so reminder count increments
          await customStatement(
            "DELETE FROM seen_reminders WHERE reminder_key = ?;",
            ['lowStock_$medicineId'],
          );
          await customStatement(
            "DELETE FROM seen_reminders WHERE reminder_key = ?;",
            ['outOfStock_$medicineId'],
          );
        } else {
          // Healthy stock: clear seen status so future drops alert cleanly
          await customStatement(
            "DELETE FROM seen_reminders WHERE reminder_key = ?;",
            ['lowStock_$medicineId'],
          );
          await customStatement(
            "DELETE FROM seen_reminders WHERE reminder_key = ?;",
            ['outOfStock_$medicineId'],
          );
        }
      } catch (_) {}
    }

    _notificationChangesController.add(null);
  }

  Future<int> addBatch({
    required int medicineId,
    required String batchNumber,
    required DateTime expiryDate,
    required double quantity, // in base units
    required double purchasePrice,
    int reminderDays = 30,
  }) async {
    final batchId = await into(batches).insert(
      BatchesCompanion.insert(
        medicineId: medicineId,
        batchNumber: batchNumber.trim(),
        expiryDate: expiryDate,
        quantity: quantity,
        purchasePrice: Value(purchasePrice),
        reminderDays: Value(reminderDays),
        batchSource: const Value('explicit'),
      ),
    );
    final med = await (select(
      medicines,
    )..where((m) => m.id.equals(medicineId))).getSingleOrNull();
    if (med != null && quantity > 0) {
      await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
        MedicinesCompanion(
          hasEverBeenStocked: const Value(true),
          inventoryQuantity: Value(med.inventoryQuantity + quantity),
          updatedAt: Value(DateTime.now()),
        ),
      );
    }
    await logActivity(
      actionType: 'batch_create',
      entityType: 'batch',
      entityId: batchId,
      description:
          'Created batch ${batchNumber.trim()} — ${med?.name ?? "Medicine"}',
    );
    final now = DateTime.now();
    if (expiryDate.isAfter(now) || expiryDate.isAtSameMomentAs(now)) {
      await _syncStockTransitions(medicineId, isReduction: false);
    } else {
      _notificationChangesController.add(null);
    }
    return batchId;
  }

  Future<void> updateBatchQuantity(int batchId, double newQuantity) async {
    return transaction(() async {
      final batch = await (select(
        batches,
      )..where((b) => b.id.equals(batchId))).getSingleOrNull();
      if (batch == null) {
        throw Exception('Batch with ID $batchId not found.');
      }
      final double oldQty = batch.quantity;
      final double diff = newQuantity - oldQty;

      // Update the specific batch quantity
      await (update(batches)..where((b) => b.id.equals(batchId))).write(
        BatchesCompanion(quantity: Value(newQuantity)),
      );

      // Keep aggregate medicine stock strictly consistent
      final med = await (select(
        medicines,
      )..where((m) => m.id.equals(batch.medicineId))).getSingleOrNull();

      if (med != null) {
        final double newMedQty = math.max(0.0, med.inventoryQuantity + diff);
        await (update(medicines)..where((m) => m.id.equals(med.id))).write(
          MedicinesCompanion(
            inventoryQuantity: Value(newMedQty),
            updatedAt: Value(DateTime.now()),
          ),
        );

        await logActivity(
          actionType: 'batch_update',
          entityType: 'batch',
          entityId: batchId,
          description:
              'Updated batch ${batch.batchNumber} quantity from ${oldQty.toInt()} to ${newQuantity.toInt()} — ${med.name}',
        );

        final isReduction = newQuantity < oldQty;
        await _syncStockTransitions(batch.medicineId, isReduction: isReduction);

        notifyUpdates({
          TableUpdate.onTable(batches, kind: UpdateKind.update),
          TableUpdate.onTable(medicines, kind: UpdateKind.update),
        });
      }
    });
  }

  Future<void> updateBatchDetails({
    required int batchId,
    required double quantity,
    required String batchNumber,
    required DateTime expiryDate,
    required double purchasePrice,
    required int reminderDays,
  }) async {
    return transaction(() async {
      final batch = await (select(
        batches,
      )..where((b) => b.id.equals(batchId))).getSingleOrNull();
      if (batch == null) {
        throw Exception('Batch with ID $batchId not found.');
      }
      final trimmedBatchNumber = batchNumber.trim();
      final isDuplicate = await hasBatchNumberForMedicine(
        medicineId: batch.medicineId,
        batchNumber: trimmedBatchNumber,
        excludeBatchId: batchId,
      );
      if (isDuplicate) {
        throw DuplicateBatchException(trimmedBatchNumber, batch.medicineId);
      }

      final double oldQty = batch.quantity;
      final double diff = quantity - oldQty;
      final expiryOrReminderChanged =
          batch.expiryDate != expiryDate || batch.reminderDays != reminderDays;

      await (update(batches)..where((b) => b.id.equals(batchId))).write(
        BatchesCompanion(
          batchNumber: Value(trimmedBatchNumber),
          expiryDate: Value(expiryDate),
          purchasePrice: Value(purchasePrice),
          reminderDays: Value(reminderDays),
          quantity: Value(quantity),
        ),
      );

      if (expiryOrReminderChanged) {
        try {
          await customStatement(
            'DELETE FROM seen_reminders WHERE reminder_key IN (?, ?);',
            ['expiringSoon_$batchId', 'expired_$batchId'],
          );
        } catch (_) {}
      }

      final med = await (select(
        medicines,
      )..where((m) => m.id.equals(batch.medicineId))).getSingleOrNull();

      if (med != null) {
        final double newMedQty = math.max(0.0, med.inventoryQuantity + diff);
        await (update(medicines)..where((m) => m.id.equals(med.id))).write(
          MedicinesCompanion(
            inventoryQuantity: Value(newMedQty),
            updatedAt: Value(DateTime.now()),
          ),
        );

        await logActivity(
          actionType: 'batch_update',
          entityType: 'batch',
          entityId: batchId,
          description:
              'Edited batch $trimmedBatchNumber (Qty: ${quantity.toInt()}, Exp: ${IndianDateFormatter.format(expiryDate)}) — ${med.name}',
        );

        final isReduction = quantity < oldQty;
        await _syncStockTransitions(batch.medicineId, isReduction: isReduction);

        notifyUpdates({
          TableUpdate.onTable(batches, kind: UpdateKind.update),
          TableUpdate.onTable(medicines, kind: UpdateKind.update),
        });
      }
      if (!_notificationChangesController.isClosed) {
        _notificationChangesController.add(null);
      }
    });
  }

  // -------------------------------------------------------------
  // SALE WORKFLOW & TRANSACTION
  // (§16 Complete Sale & §17 Batch Inventory: Oldest Recorded Batch First)
  // -------------------------------------------------------------

  Future<Sale> completeSaleTransaction({
    required List<CartItemSaleRequest> items,
    required double subtotal,
    required double discountAmount,
    double overallDiscountPercent = 0.0,
    required double taxAmount,
    required double grandTotal,
    double? finalTotal,
    String paymentMode = 'Cash',
    String? patientName,
    String? patientMobile,
    String? doctorName,
  }) async {
    if (items.isEmpty) {
      throw Exception('Cannot complete a sale with an empty cart.');
    }

    final now = DateTime.now();

    return executeWithLockRetry(() async {
      return transaction(() async {
        // Step 1: Aggregated pre-validation of stock across all cart items
        // (prevents multi-item / mixed-mode overselling of a batch or FIFO stock
        // and uses month-end IST expiry semantics consistent with Reminders)
        final explicitBatchRequests = <int, double>{};
        final explicitBatchMedNames = <int, String>{};
        final fifoMedicineRequests = <int, double>{};
        final fifoMedicineNames = <int, String>{};
        final reservedExplicitByMed = <int, double>{};

        for (final item in items) {
          final mode =
              item.sellingMode ??
              (item.medicine.soldAs == 'sheets' ? 'sheets' : 'units');
          final double requiredBaseUnits =
              (mode == 'sheets' && item.medicine.unitsPerSheet > 1)
              ? (item.quantity * item.medicine.unitsPerSheet)
              : item.quantity;

          if (item.explicitBatchId != null) {
            final bid = item.explicitBatchId!;
            explicitBatchRequests[bid] =
                (explicitBatchRequests[bid] ?? 0.0) + requiredBaseUnits;
            explicitBatchMedNames[bid] = item.medicine.name;
          } else {
            final mid = item.medicine.id;
            fifoMedicineRequests[mid] =
                (fifoMedicineRequests[mid] ?? 0.0) + requiredBaseUnits;
            fifoMedicineNames[mid] = item.medicine.name;
          }
        }

        for (final entry in explicitBatchRequests.entries) {
          final bid = entry.key;
          final requiredBaseUnits = entry.value;
          final medName = explicitBatchMedNames[bid] ?? 'Medicine';
          final b = await (select(
            batches,
          )..where((b) => b.id.equals(bid))).getSingleOrNull();
          if (b == null || b.quantity + 0.0001 < requiredBaseUnits) {
            throw InsufficientStockException(
              medicineName: medName,
              available: b?.quantity ?? 0.0,
              requested: requiredBaseUnits,
            );
          }
          if (IndianDateFormatter.isBatchExpired(b.expiryDate, now)) {
            throw Exception(
              'Selected batch for $medName is expired and cannot be sold.',
            );
          }
          reservedExplicitByMed[b.medicineId] =
              (reservedExplicitByMed[b.medicineId] ?? 0.0) + requiredBaseUnits;
        }

        for (final entry in fifoMedicineRequests.entries) {
          final mid = entry.key;
          final requiredBaseUnits = entry.value;
          final medName = fifoMedicineNames[mid] ?? 'Medicine';
          final med = await (select(
            medicines,
          )..where((m) => m.id.equals(mid))).getSingle();

          final rawBatches =
              await (select(batches)
                    ..where(
                      (b) =>
                          b.medicineId.equals(mid) &
                          b.quantity.isBiggerThanValue(0.0),
                    )
                    ..orderBy([
                      (b) => OrderingTerm.asc(b.createdAt),
                      (b) => OrderingTerm.asc(b.id),
                    ]))
                  .get();
          final availableBatchStock = rawBatches
              .where((b) => !IndianDateFormatter.isBatchExpired(b.expiryDate, now))
              .fold<double>(0.0, (sum, b) {
                final reserved = explicitBatchRequests[b.id] ?? 0.0;
                return sum + math.max(0.0, b.quantity - reserved);
              });
          final availableInventory = math.max(
            0.0,
            med.inventoryQuantity - (reservedExplicitByMed[mid] ?? 0.0),
          );
          final available = math.max(availableInventory, availableBatchStock);
          if (available + 0.0001 < requiredBaseUnits) {
            throw InsufficientStockException(
              medicineName: medName,
              available: available,
              requested: requiredBaseUnits,
            );
          }
        }
        final remainingExplicitReserve = Map<int, double>.from(
          explicitBatchRequests,
        );

        // Step 2: Create Sale Master with Patient snapshot (§20, §22, §27)
        final invoiceNum =
            'INV-${DateTime.now().millisecondsSinceEpoch.toString().substring(5)}';
        final cleanPatientName =
            (patientName != null && patientName.trim().isNotEmpty)
            ? patientName.trim()
            : null;
        final cleanPatientMobile =
            (patientMobile != null && patientMobile.trim().isNotEmpty)
            ? patientMobile.trim()
            : null;
        final cleanDoctorName =
            (doctorName != null && doctorName.trim().isNotEmpty)
            ? doctorName.trim()
            : null;

        final safeSubtotal = math.max(0.0, subtotal);
        final safeTax = math.max(0.0, taxAmount);
        final safeGross = safeSubtotal + safeTax;
        final safeDiscount = math.max(0.0, discountAmount);
        final calculatedTotal = math.max(0.0, safeGross - safeDiscount);
        final safeGrandTotal = finalTotal != null
            ? math.max(0.0, finalTotal)
            : (grandTotal != calculatedTotal
                  ? math.max(0.0, grandTotal)
                  : calculatedTotal);

        final saleId = await into(sales).insert(
          SalesCompanion.insert(
            invoiceNumber: invoiceNum,
            saleDate: Value(DateTime.now()),
            subtotal: safeSubtotal,
            discountAmount: Value(safeDiscount),
            overallDiscountPercent: Value(overallDiscountPercent),
            taxAmount: Value(safeTax),
            grandTotal: safeGrandTotal,
            paymentMode: Value(paymentMode),
            patientName: Value(cleanPatientName),
            patientMobile: Value(cleanPatientMobile),
            doctorName: Value(cleanDoctorName),
          ),
        );

        // Upsert patient profile independently for autocomplete reuse without duplicates (§24, §26)
        if (cleanPatientName != null) {
          final existing =
              await (select(patients)..where(
                    (p) =>
                        p.name.equals(cleanPatientName) &
                        (cleanPatientMobile != null
                            ? p.mobile.equals(cleanPatientMobile)
                            : const Constant(true)),
                  ))
                  .getSingleOrNull();

          if (existing != null) {
            await (update(
              patients,
            )..where((p) => p.id.equals(existing.id))).write(
              PatientsCompanion(
                mobile: cleanPatientMobile != null
                    ? Value(cleanPatientMobile)
                    : const Value.absent(),
                updatedAt: Value(DateTime.now()),
              ),
            );
          } else {
            await into(patients).insert(
              PatientsCompanion.insert(
                name: cleanPatientName,
                mobile: Value(cleanPatientMobile),
              ),
            );
          }
        }

        // Upsert doctor profile independently for autocomplete reuse without duplicates
        if (cleanDoctorName != null) {
          final existingDoc = await (select(
            doctors,
          )..where((d) => d.name.equals(cleanDoctorName))).getSingleOrNull();
          if (existingDoc != null) {
            await (update(doctors)..where((d) => d.id.equals(existingDoc.id)))
                .write(DoctorsCompanion(updatedAt: Value(DateTime.now())));
          } else {
            await into(doctors)
                .insert(DoctorsCompanion.insert(name: cleanDoctorName));
          }
        }

        // Step 3: Deduct inventory and insert SaleItems
        for (final item in items) {
          final mode =
              item.sellingMode ??
              (item.medicine.soldAs == 'sheets' ? 'sheets' : 'units');
          final double totalBaseUnitsToDeduct =
              (mode == 'sheets' && item.medicine.unitsPerSheet > 1)
              ? (item.quantity * item.medicine.unitsPerSheet)
              : item.quantity;
          double remainingToDeduct = totalBaseUnitsToDeduct;

          // Update medicine profile inventory level
          final med = await (select(
            medicines,
          )..where((m) => m.id.equals(item.medicine.id))).getSingle();
          final newInvQty = math.max(
            0.0,
            med.inventoryQuantity - totalBaseUnitsToDeduct,
          );
          await (update(
            medicines,
          )..where((m) => m.id.equals(item.medicine.id))).write(
            MedicinesCompanion(
              inventoryQuantity: Value(newInvQty),
              updatedAt: Value(DateTime.now()),
            ),
          );

          if (item.explicitBatchId != null) {
            // Explicit Batch
            final b = await (select(
              batches,
            )..where((b) => b.id.equals(item.explicitBatchId!))).getSingle();
            final newQty = math.max(0.0, b.quantity - remainingToDeduct);
            if (b.quantity + 0.0001 < remainingToDeduct) {
              throw Exception(
                'Stock cannot be negative for batch ${b.batchNumber}',
              );
            }
            await (update(batches)..where((x) => x.id.equals(b.id))).write(
              BatchesCompanion(quantity: Value(newQty)),
            );
            remainingExplicitReserve[b.id] = math.max(
              0.0,
              (remainingExplicitReserve[b.id] ?? 0.0) - remainingToDeduct,
            );

            final itemSubtotal = item.quantity * item.unitPrice;
            final itemTax =
                itemSubtotal * (item.taxPercent.clamp(0.0, 100.0) / 100);
            final itemGross = itemSubtotal + itemTax;
            // Medicine profile discountPercent is display-only on slips/reports
            // and must NOT subtract from subtotal or item total.
            const itemDisc = 0.0;
            final itemTotal = itemGross;

            await into(saleItems).insert(
              SaleItemsCompanion.insert(
                saleId: saleId,
                medicineId: item.medicine.id,
                batchId: Value(b.id),
                medicineName: item.medicine.name,
                strength: item.medicine.strength,
                quantitySold: item.quantity,
                unitType: mode,
                unitPrice: item.unitPrice,
                subtotal: itemSubtotal,
                discount: Value(itemDisc),
                discountPercent: Value(item.discountPercent),
                tax: Value(itemTax),
                total: itemTotal,
                batchPurchasePrice: Value(b.purchasePrice),
              ),
            );
          } else {
            // OLDEST RECORDED AVAILABLE BATCH FIRST (§17)
            // Deduct from unexpired batches (month-end IST semantics) that have unreserved quantity > 0
            final rawBatches =
                await (select(batches)
                      ..where(
                        (b) =>
                            b.medicineId.equals(item.medicine.id) &
                            b.quantity.isBiggerThanValue(0.0),
                      )
                      ..orderBy([
                        (b) => OrderingTerm.asc(b.createdAt),
                        (b) => OrderingTerm.asc(b.id),
                      ]))
                    .get();
            final availableBatches = rawBatches
                .where(
                  (b) => !IndianDateFormatter.isBatchExpired(b.expiryDate, now),
                )
                .toList();

            for (final b in availableBatches) {
              if (remainingToDeduct <= 0) break;

              final reservedForExplicit = remainingExplicitReserve[b.id] ?? 0.0;
              final unreservedQty = math.max(
                0.0,
                b.quantity - reservedForExplicit,
              );
              if (unreservedQty <= 0) continue;

              final double deductAmount = (unreservedQty >= remainingToDeduct)
                  ? remainingToDeduct
                  : unreservedQty;
              final double newBatchQty = b.quantity - deductAmount;

              if (newBatchQty < -0.0001) {
                throw Exception('Stock cannot be negative in batch deduction.');
              }

              await (update(batches)..where((x) => x.id.equals(b.id))).write(
                BatchesCompanion(quantity: Value(math.max(0.0, newBatchQty))),
              );

              // Calculate item's proportional unit price/subtotal for this batch slice
              final double portion = deductAmount / totalBaseUnitsToDeduct;
              final itemSubtotal = (item.quantity * portion) * item.unitPrice;
              final itemTax =
                  itemSubtotal * (item.taxPercent.clamp(0.0, 100.0) / 100);
              final itemGross = itemSubtotal + itemTax;
              // Medicine profile discountPercent is display-only on slips/reports
              // and must NOT subtract from subtotal or item total.
              const itemDisc = 0.0;
              final itemTotal = itemGross;

              await into(saleItems).insert(
                SaleItemsCompanion.insert(
                  saleId: saleId,
                  medicineId: item.medicine.id,
                  batchId: Value(b.id),
                  medicineName: item.medicine.name,
                  strength: item.medicine.strength,
                  quantitySold: item.quantity * portion,
                  unitType: mode,
                  unitPrice: item.unitPrice,
                  subtotal: itemSubtotal,
                  discount: Value(itemDisc),
                  discountPercent: Value(item.discountPercent),
                  tax: Value(itemTax),
                  total: itemTotal,
                  batchPurchasePrice: Value(b.purchasePrice),
                ),
              );

              remainingToDeduct -= deductAmount;
            }

            // If medicine was sold without batches or inventory exceeds batch quantity
            if (remainingToDeduct > 0.0001) {
              final double portion = remainingToDeduct / totalBaseUnitsToDeduct;
              final itemSubtotal = (item.quantity * portion) * item.unitPrice;
              final itemTax =
                  itemSubtotal * (item.taxPercent.clamp(0.0, 100.0) / 100);
              final itemGross = itemSubtotal + itemTax;
              // Medicine profile discountPercent is display-only on slips/reports
              // and must NOT subtract from subtotal or item total.
              const itemDisc = 0.0;
              final itemTotal = itemGross;

              await into(saleItems).insert(
                SaleItemsCompanion.insert(
                  saleId: saleId,
                  medicineId: item.medicine.id,
                  batchId: const Value.absent(),
                  medicineName: item.medicine.name,
                  strength: item.medicine.strength,
                  quantitySold: item.quantity * portion,
                  unitType: mode,
                  unitPrice: item.unitPrice,
                  subtotal: itemSubtotal,
                  discount: Value(itemDisc),
                  discountPercent: Value(item.discountPercent),
                  tax: Value(itemTax),
                  total: itemTotal,
                  batchPurchasePrice: const Value.absent(),
                ),
              );
            }
          }
        }

        for (final item in items) {
          await _syncStockTransitions(item.medicine.id, isReduction: true);
        }

        final createdSale = await (select(
          sales,
        )..where((s) => s.id.equals(saleId))).getSingle();
        final medCount = items.length;
        await logActivity(
          actionType: 'sale',
          entityType: 'sale',
          entityId: saleId,
          description:
              'Sale completed — $medCount ${medCount == 1 ? "medicine" : "medicines"} (₹${grandTotal.toStringAsFixed(2)})',
        );

        return createdSale;
      });
    });
  }

  /// Returns all batches for [medicineId] that are selectable when editing an
  /// existing sale line item: every batch that currently has available stock
  /// (`quantity > 0`) and is not expired, PLUS the currently assigned
  /// [currentBatchId] (even if its current DB stock is 0 or it expired after
  /// the original sale date) so the dropdown can always represent the existing
  /// selection cleanly.
  Future<List<MedicineBatch>> getEditableBatchesForSaleItem(
    int medicineId,
    int? currentBatchId,
  ) async {
    final now = DateTime.now();
    final allBatches =
        await (select(batches)
              ..where((b) => b.medicineId.equals(medicineId))
              ..orderBy([
                (b) => OrderingTerm.asc(b.expiryDate),
                (b) => OrderingTerm.asc(b.createdAt),
                (b) => OrderingTerm.asc(b.id),
              ]))
            .get();

    return allBatches.where((b) {
      if (currentBatchId != null && b.id == currentBatchId) {
        return true;
      }
      return b.quantity > 0.0 &&
          !IndianDateFormatter.isBatchExpired(b.expiryDate, now);
    }).toList();
  }

  /// Atomically edits an existing sales history transaction and reconciles all
  /// affected batch and medicine inventory quantities.
  ///
  /// Any validation failure (empty items, expired batch violation, or
  /// [InsufficientStockException]) aborts the SQLite transaction so Step 1's
  /// stock restoration is completely rolled back with zero partial corruption.
  Future<Sale> editSaleTransaction({
    required int saleId,
    required List<SaleEditItemRequest> items,
    double? subtotal,
    double overallDiscountPercent = 0.0,
    double discountAmount = 0.0,
    double taxAmount = 0.0,
    double? grandTotal,
    double? finalTotal,
    String? paymentMode,
    String? patientName,
    String? patientMobile,
    String? doctorName,
  }) async {
    if (items.isEmpty) {
      throw Exception('A sale must contain at least one item.');
    }
    for (final item in items) {
      if (item.quantity.isNaN || item.quantity.isInfinite || item.quantity <= 0) {
        throw Exception('Item quantity must be greater than zero.');
      }
      if (item.unitPrice.isNaN ||
          item.unitPrice.isInfinite ||
          item.unitPrice < 0) {
        throw Exception('Item unit price cannot be negative.');
      }
    }

    final now = DateTime.now();

    return executeWithLockRetry(() async {
      return transaction(() async {
        // Step 1 — Load existing sale & old sale_items, atomically restore old stock
        final existingSale = await (select(
          sales,
        )..where((s) => s.id.equals(saleId))).getSingleOrNull();
        if (existingSale == null) {
          throw Exception('Sale transaction #$saleId not found.');
        }

        final oldSaleItems = await (select(
          saleItems,
        )..where((si) => si.saleId.equals(saleId))).get();

        final affectedMedicineIds = <int>{};
        final originalBaseUnitsByBatch = <int, double>{};
        final preEditInventoryByMedicine = <int, double>{};
        final medicineCache = <int, Medicine>{};

        Future<Medicine?> loadMedicine(int medicineId) async {
          if (medicineCache.containsKey(medicineId)) {
            return medicineCache[medicineId];
          }
          final med = await (select(
            medicines,
          )..where((m) => m.id.equals(medicineId))).getSingleOrNull();
          if (med != null) {
            medicineCache[medicineId] = med;
          }
          return med;
        }

        for (final oldItem in oldSaleItems) {
          final med = await loadMedicine(oldItem.medicineId);
          if (med != null) {
            preEditInventoryByMedicine.putIfAbsent(
              med.id,
              () => med.inventoryQuantity,
            );
          }

          final double oldBaseUnits =
              (oldItem.unitType == 'sheets' &&
                  med != null &&
                  med.unitsPerSheet > 1)
              ? (oldItem.quantitySold * med.unitsPerSheet)
              : oldItem.quantitySold;

          affectedMedicineIds.add(oldItem.medicineId);

          if (med != null) {
            final restoredMedQty = med.inventoryQuantity + oldBaseUnits;
            await (update(
              medicines,
            )..where((m) => m.id.equals(med.id))).write(
              MedicinesCompanion(
                inventoryQuantity: Value(restoredMedQty),
                updatedAt: Value(now),
              ),
            );
            medicineCache[med.id] = med.copyWith(
              inventoryQuantity: restoredMedQty,
              updatedAt: now,
            );
          }

          if (oldItem.batchId != null) {
            final bid = oldItem.batchId!;
            final existingBatch = await (select(
              batches,
            )..where((b) => b.id.equals(bid))).getSingleOrNull();
            if (existingBatch != null) {
              final restoredBatchQty = existingBatch.quantity + oldBaseUnits;
              await (update(batches)..where((b) => b.id.equals(bid))).write(
                BatchesCompanion(quantity: Value(restoredBatchQty)),
              );
              originalBaseUnitsByBatch[bid] =
                  (originalBaseUnitsByBatch[bid] ?? 0.0) + oldBaseUnits;
            }
          }
        }

        // Step 2 — Validate new edited items against post-restore stock
        final explicitBatchRequests = <int, double>{};
        final explicitBatchMedNames = <int, String>{};
        final explicitBatchMedicineIds = <int, Set<int>>{};
        final fifoMedicineRequests = <int, double>{};
        final fifoMedicineNames = <int, String>{};
        final reservedExplicitByMed = <int, double>{};

        for (final item in items) {
          final med = await loadMedicine(item.medicineId);
          if (med == null) {
            throw Exception('Medicine #${item.medicineId} not found.');
          }
          preEditInventoryByMedicine.putIfAbsent(
            med.id,
            () => med.inventoryQuantity,
          );
          affectedMedicineIds.add(med.id);

          final mode = item.unitType == 'sheets' ? 'sheets' : 'units';
          final double requiredBaseUnits =
              (mode == 'sheets' && med.unitsPerSheet > 1)
              ? (item.quantity * med.unitsPerSheet)
              : item.quantity;

          if (item.batchId != null) {
            final bid = item.batchId!;
            explicitBatchRequests[bid] =
                (explicitBatchRequests[bid] ?? 0.0) + requiredBaseUnits;
            explicitBatchMedNames[bid] = med.name;
            (explicitBatchMedicineIds[bid] ??= <int>{}).add(med.id);
          } else {
            fifoMedicineRequests[med.id] =
                (fifoMedicineRequests[med.id] ?? 0.0) + requiredBaseUnits;
            fifoMedicineNames[med.id] = med.name;
          }
        }

        for (final entry in explicitBatchRequests.entries) {
          final bid = entry.key;
          final requiredBaseUnits = entry.value;
          final medName = explicitBatchMedNames[bid] ?? 'Medicine';
          final requestedMedIds =
              explicitBatchMedicineIds[bid] ?? const <int>{};

          final b = await (select(
            batches,
          )..where((x) => x.id.equals(bid))).getSingleOrNull();
          if (b == null) {
            throw InsufficientStockException(
              medicineName: medName,
              available: 0.0,
              requested: requiredBaseUnits,
            );
          }
          for (final reqMedId in requestedMedIds) {
            if (b.medicineId != reqMedId) {
              final wrongMedName = medicineCache[reqMedId]?.name ?? medName;
              throw Exception(
                'Selected batch ${b.batchNumber} does not belong to $wrongMedName.',
              );
            }
          }

          // Expiry boundary: allow keeping the same original batch if requested
          // base units <= original units held by this sale on that batch, even if
          // it expired after the sale date; block switching to another expired
          // batch or increasing quantity on an expired batch.
          if (IndianDateFormatter.isBatchExpired(b.expiryDate, now)) {
            final originalHeld = originalBaseUnitsByBatch[bid] ?? 0.0;
            final keptWithinOriginalQty =
                originalHeld > 0.0 &&
                requiredBaseUnits <= originalHeld + 0.0001;
            if (!keptWithinOriginalQty) {
              throw Exception(
                originalHeld > 0.0
                    ? 'Selected batch ${b.batchNumber} for $medName is expired and its quantity cannot be increased.'
                    : 'Selected batch ${b.batchNumber} for $medName is expired and cannot be sold.',
              );
            }
          }

          if (b.quantity + 0.0001 < requiredBaseUnits) {
            throw InsufficientStockException(
              medicineName: medName,
              available: b.quantity,
              requested: requiredBaseUnits,
            );
          }

          reservedExplicitByMed[b.medicineId] =
              (reservedExplicitByMed[b.medicineId] ?? 0.0) + requiredBaseUnits;
        }

        for (final entry in fifoMedicineRequests.entries) {
          final mid = entry.key;
          final requiredBaseUnits = entry.value;
          final medName = fifoMedicineNames[mid] ?? 'Medicine';
          final med = await (select(
            medicines,
          )..where((m) => m.id.equals(mid))).getSingle();

          final rawBatches =
              await (select(batches)
                    ..where(
                      (b) =>
                          b.medicineId.equals(mid) &
                          b.quantity.isBiggerThanValue(0.0),
                    )
                    ..orderBy([
                      (b) => OrderingTerm.asc(b.createdAt),
                      (b) => OrderingTerm.asc(b.id),
                    ]))
                  .get();
          final availableBatchStock = rawBatches
              .where(
                (b) => !IndianDateFormatter.isBatchExpired(b.expiryDate, now),
              )
              .fold<double>(0.0, (sum, b) {
                final reserved = explicitBatchRequests[b.id] ?? 0.0;
                return sum + math.max(0.0, b.quantity - reserved);
              });
          final availableInventory = math.max(
            0.0,
            med.inventoryQuantity - (reservedExplicitByMed[mid] ?? 0.0),
          );
          final available = math.max(availableInventory, availableBatchStock);
          if (available + 0.0001 < requiredBaseUnits) {
            throw InsufficientStockException(
              medicineName: medName,
              available: available,
              requested: requiredBaseUnits,
            );
          }
        }

        // Step 3 — Delete old sale_items, deduct new stock, persist updated sale
        final remainingExplicitReserve = Map<int, double>.from(
          explicitBatchRequests,
        );

        await (delete(saleItems)..where((si) => si.saleId.equals(saleId))).go();

        for (final item in items) {
          final med = await (select(
            medicines,
          )..where((m) => m.id.equals(item.medicineId))).getSingle();
          final mode = item.unitType == 'sheets' ? 'sheets' : 'units';
          final double totalBaseUnitsToDeduct =
              (mode == 'sheets' && med.unitsPerSheet > 1)
              ? (item.quantity * med.unitsPerSheet)
              : item.quantity;
          double remainingToDeduct = totalBaseUnitsToDeduct;

          final rawNewInvQty = med.inventoryQuantity - totalBaseUnitsToDeduct;
          final newInvQty = rawNewInvQty.abs() < 0.0001
              ? 0.0
              : math.max(0.0, rawNewInvQty);
          await (update(
            medicines,
          )..where((m) => m.id.equals(med.id))).write(
            MedicinesCompanion(
              inventoryQuantity: Value(newInvQty),
              updatedAt: Value(now),
            ),
          );

          if (item.batchId != null) {
            final b = await (select(
              batches,
            )..where((x) => x.id.equals(item.batchId!))).getSingle();
            if (b.quantity + 0.0001 < remainingToDeduct) {
              throw InsufficientStockException(
                medicineName: med.name,
                available: b.quantity,
                requested: remainingToDeduct,
              );
            }
            final rawNewBatchQty = b.quantity - remainingToDeduct;
            final newBatchQty = rawNewBatchQty.abs() < 0.0001
                ? 0.0
                : math.max(0.0, rawNewBatchQty);
            await (update(batches)..where((x) => x.id.equals(b.id))).write(
              BatchesCompanion(quantity: Value(newBatchQty)),
            );
            remainingExplicitReserve[b.id] = math.max(
              0.0,
              (remainingExplicitReserve[b.id] ?? 0.0) - remainingToDeduct,
            );

            final itemSubtotal = item.quantity * item.unitPrice;
            final itemTax =
                itemSubtotal * (item.taxPercent.clamp(0.0, 100.0) / 100);
            // Medicine profile discountPercent is display-only on slips/reports
            // and must NOT subtract from subtotal or item total.
            const itemDisc = 0.0;
            final itemTotal = itemSubtotal + itemTax;

            await into(saleItems).insert(
              SaleItemsCompanion.insert(
                saleId: saleId,
                medicineId: med.id,
                batchId: Value(b.id),
                medicineName: med.name,
                strength: med.strength,
                quantitySold: item.quantity,
                unitType: mode,
                unitPrice: item.unitPrice,
                subtotal: itemSubtotal,
                discount: const Value(itemDisc),
                discountPercent: Value(item.discountPercent),
                tax: Value(itemTax),
                total: itemTotal,
                batchPurchasePrice: Value(b.purchasePrice),
              ),
            );
          } else {
            // FIFO oldest unexpired available batches first
            final rawBatches =
                await (select(batches)
                      ..where(
                        (b) =>
                            b.medicineId.equals(med.id) &
                            b.quantity.isBiggerThanValue(0.0),
                      )
                      ..orderBy([
                        (b) => OrderingTerm.asc(b.createdAt),
                        (b) => OrderingTerm.asc(b.id),
                      ]))
                    .get();
            final availableBatches = rawBatches
                .where(
                  (b) => !IndianDateFormatter.isBatchExpired(b.expiryDate, now),
                )
                .toList();

            for (final b in availableBatches) {
              if (remainingToDeduct <= 0.0001) break;

              final reservedForExplicit = remainingExplicitReserve[b.id] ?? 0.0;
              final unreservedQty = math.max(
                0.0,
                b.quantity - reservedForExplicit,
              );
              if (unreservedQty <= 0.0001) continue;

              final double deductAmount = (unreservedQty >= remainingToDeduct)
                  ? remainingToDeduct
                  : unreservedQty;
              final rawNewBatchQty = b.quantity - deductAmount;
              if (rawNewBatchQty < -0.0001) {
                throw Exception('Stock cannot be negative in batch deduction.');
              }
              final newBatchQty = rawNewBatchQty.abs() < 0.0001
                  ? 0.0
                  : math.max(0.0, rawNewBatchQty);

              await (update(batches)..where((x) => x.id.equals(b.id))).write(
                BatchesCompanion(quantity: Value(newBatchQty)),
              );

              final double portion = deductAmount / totalBaseUnitsToDeduct;
              final itemSubtotal = (item.quantity * portion) * item.unitPrice;
              final itemTax =
                  itemSubtotal * (item.taxPercent.clamp(0.0, 100.0) / 100);
              const itemDisc = 0.0;
              final itemTotal = itemSubtotal + itemTax;

              await into(saleItems).insert(
                SaleItemsCompanion.insert(
                  saleId: saleId,
                  medicineId: med.id,
                  batchId: Value(b.id),
                  medicineName: med.name,
                  strength: med.strength,
                  quantitySold: item.quantity * portion,
                  unitType: mode,
                  unitPrice: item.unitPrice,
                  subtotal: itemSubtotal,
                  discount: const Value(itemDisc),
                  discountPercent: Value(item.discountPercent),
                  tax: Value(itemTax),
                  total: itemTotal,
                  batchPurchasePrice: Value(b.purchasePrice),
                ),
              );

              remainingToDeduct -= deductAmount;
            }

            if (remainingToDeduct > 0.0001) {
              final double portion = remainingToDeduct / totalBaseUnitsToDeduct;
              final itemSubtotal = (item.quantity * portion) * item.unitPrice;
              final itemTax =
                  itemSubtotal * (item.taxPercent.clamp(0.0, 100.0) / 100);
              const itemDisc = 0.0;
              final itemTotal = itemSubtotal + itemTax;

              await into(saleItems).insert(
                SaleItemsCompanion.insert(
                  saleId: saleId,
                  medicineId: med.id,
                  batchId: const Value.absent(),
                  medicineName: med.name,
                  strength: med.strength,
                  quantitySold: item.quantity * portion,
                  unitType: mode,
                  unitPrice: item.unitPrice,
                  subtotal: itemSubtotal,
                  discount: const Value(itemDisc),
                  discountPercent: Value(item.discountPercent),
                  tax: Value(itemTax),
                  total: itemTotal,
                  batchPurchasePrice: const Value.absent(),
                ),
              );
            }
          }
        }

        // Compute and persist updated sale master row
        // (strictly preserving invoiceNumber, saleDate, and createdAt)
        final itemsSubtotal = items.fold<double>(
          0.0,
          (sum, i) => sum + (i.quantity * i.unitPrice),
        );
        final safeSubtotal = math.max(0.0, subtotal ?? itemsSubtotal);
        final safeTax = math.max(0.0, taxAmount);
        final safeDiscount = math.max(0.0, discountAmount);
        final safeOverallDiscountPercent =
            overallDiscountPercent.clamp(0.0, 100.0);
        final calculatedTotal = math.max(
          0.0,
          (safeSubtotal + safeTax) - safeDiscount,
        );
        final safeGrandTotal = finalTotal != null
            ? math.max(0.0, finalTotal)
            : (grandTotal != null && grandTotal != calculatedTotal
                  ? math.max(0.0, grandTotal)
                  : calculatedTotal);

        final effectivePaymentMode =
            (paymentMode != null && paymentMode.trim().isNotEmpty)
            ? paymentMode.trim()
            : existingSale.paymentMode;
        final cleanPatientName =
            (patientName != null && patientName.trim().isNotEmpty)
            ? patientName.trim()
            : null;
        final cleanPatientMobile =
            (patientMobile != null && patientMobile.trim().isNotEmpty)
            ? patientMobile.trim()
            : null;
        final cleanDoctorName =
            (doctorName != null && doctorName.trim().isNotEmpty)
            ? doctorName.trim()
            : null;

        await (update(sales)..where((s) => s.id.equals(saleId))).write(
          SalesCompanion(
            subtotal: Value(safeSubtotal),
            discountAmount: Value(safeDiscount),
            overallDiscountPercent: Value(safeOverallDiscountPercent),
            taxAmount: Value(safeTax),
            grandTotal: Value(safeGrandTotal),
            paymentMode: Value(effectivePaymentMode),
            patientName: Value(cleanPatientName),
            patientMobile: Value(cleanPatientMobile),
            doctorName: Value(cleanDoctorName),
          ),
        );

        // Upsert patient autocomplete if non-empty
        if (cleanPatientName != null) {
          final existingPatient =
              await (select(patients)
                    ..where(
                      (p) =>
                          p.name.equals(cleanPatientName) &
                          (cleanPatientMobile != null
                              ? p.mobile.equals(cleanPatientMobile)
                              : const Constant(true)),
                    )
                    ..orderBy([(p) => OrderingTerm.desc(p.updatedAt)])
                    ..limit(1))
                  .getSingleOrNull();

          if (existingPatient != null) {
            await (update(
              patients,
            )..where((p) => p.id.equals(existingPatient.id))).write(
              PatientsCompanion(
                mobile: cleanPatientMobile != null
                    ? Value(cleanPatientMobile)
                    : const Value.absent(),
                updatedAt: Value(now),
              ),
            );
          } else {
            await into(patients).insert(
              PatientsCompanion.insert(
                name: cleanPatientName,
                mobile: Value(cleanPatientMobile),
              ),
            );
          }
        }

        // Upsert doctor autocomplete if non-empty
        if (cleanDoctorName != null) {
          final existingDoc =
              await (select(doctors)
                    ..where((d) => d.name.equals(cleanDoctorName))
                    ..orderBy([(d) => OrderingTerm.desc(d.updatedAt)])
                    ..limit(1))
                  .getSingleOrNull();
          if (existingDoc != null) {
            await (update(doctors)..where((d) => d.id.equals(existingDoc.id)))
                .write(DoctorsCompanion(updatedAt: Value(now)));
          } else {
            await into(doctors)
                .insert(DoctorsCompanion.insert(name: cleanDoctorName));
          }
        }

        // Sync stock transitions for every affected medicine
        for (final medId in affectedMedicineIds) {
          final postMed = await (select(
            medicines,
          )..where((m) => m.id.equals(medId))).getSingleOrNull();
          if (postMed != null) {
            final preQty =
                preEditInventoryByMedicine[medId] ?? postMed.inventoryQuantity;
            final isReduction = postMed.inventoryQuantity < preQty - 0.0001;
            await _syncStockTransitions(medId, isReduction: isReduction);
          }
        }

        final updatedSale = await (select(
          sales,
        )..where((s) => s.id.equals(saleId))).getSingle();

        await logActivity(
          actionType: 'sale_edit',
          entityType: 'sale',
          entityId: saleId,
          description:
              'Edited sale ${existingSale.invoiceNumber} — ${items.length} ${items.length == 1 ? "medicine" : "medicines"} (₹${safeGrandTotal.toStringAsFixed(2)})',
        );

        notifyUpdates({
          TableUpdate.onTable(sales, kind: UpdateKind.update),
          TableUpdate.onTable(saleItems, kind: UpdateKind.update),
          TableUpdate.onTable(batches, kind: UpdateKind.update),
          TableUpdate.onTable(medicines, kind: UpdateKind.update),
        });

        return updatedSale;
      });
    });
  }

  // -------------------------------------------------------------
  // SUPPLIER & PURCHASE WORKFLOW (ONLY SHOW 10 BY DEFAULT & DATABASE SEARCH §15)
  // -------------------------------------------------------------

  Future<List<SupplierSummary>> getSupplierSummaries({
    String? search,
    int limit = 10,
    int offset = 0,
  }) async {
    final q = search?.trim().toLowerCase() ?? '';
    var queryObj = select(suppliers);
    if (q.isNotEmpty) {
      queryObj = queryObj
        ..where(
          (s) =>
              s.name.lower().like('%$q%') |
              s.phone.like('%$q%') |
              s.address.lower().like('%$q%'),
        );
    }
    queryObj = queryObj
      ..orderBy([(s) => OrderingTerm.asc(s.name)])
      ..limit(limit, offset: offset);

    final suppList = await queryObj.get();
    if (suppList.isEmpty) return <SupplierSummary>[];
    final suppIds = suppList.map((s) => s.id).toList();
    final allPurchases = await (select(
      purchases,
    )..where((p) => p.supplierId.isIn(suppIds))).get();
    final allPayments = await (select(
      supplierPayments,
    )..where((sp) => sp.supplierId.isIn(suppIds))).get();
    final purchaseMap = <int, List<Purchase>>{};
    for (final p in allPurchases) {
      (purchaseMap[p.supplierId] ??= []).add(p);
    }
    final paymentMap = <int, List<SupplierPayment>>{};
    for (final sp in allPayments) {
      (paymentMap[sp.supplierId] ??= []).add(sp);
    }
    return suppList.map((s) {
      final pList = purchaseMap[s.id] ?? const <Purchase>[];
      final payList = paymentMap[s.id] ?? const <SupplierPayment>[];
      double totalPurchased = 0.0;
      double directPurchasePaid = 0.0;
      double purchaseObligations = 0.0;
      for (final p in pList) {
        final initialOwed = p.amountOwed > 0.001
            ? p.amountOwed
            : math.max(0.0, p.totalAmount - p.amountPaid);
        purchaseObligations += initialOwed;

        final effectiveTotal = math.max(
          p.totalAmount,
          p.amountPaid + initialOwed,
        );
        totalPurchased += effectiveTotal;

        final effectivePaid = math.max(0.0, effectiveTotal - initialOwed);
        directPurchasePaid += effectivePaid;
      }
      double supplierPaymentsPaid = 0.0;
      for (final sp in payList) {
        supplierPaymentsPaid += sp.amount;
      }
      final double totalPaid = directPurchasePaid + supplierPaymentsPaid;
      final double amountOwed = (purchaseObligations - supplierPaymentsPaid)
          .clamp(0.0, double.infinity);
      return SupplierSummary(
        supplier: s,
        totalPurchased: totalPurchased,
        amountPaid: totalPaid,
        amountOwed: amountOwed,
        purchaseCount: pList.length,
      );
    }).toList();
  }

  Stream<List<SupplierSummary>> watchSupplierSummaries({
    String? search,
    int limit = 10,
    int offset = 0,
  }) async* {
    yield await getSupplierSummaries(
      search: search,
      limit: limit,
      offset: offset,
    );
    await for (final _ in tableUpdates(
      TableUpdateQuery.onAllTables([suppliers, purchases, supplierPayments]),
    )) {
      yield await getSupplierSummaries(
        search: search,
        limit: limit,
        offset: offset,
      );
    }
  }

  Future<int> addSupplier({
    required String name,
    required String phone,
    required String address,
    String? details,
    String? drugLicenseNumber,
    String? gstin,
  }) async {
    final id = await into(suppliers).insert(
      SuppliersCompanion.insert(
        name: name.trim(),
        phone: phone.trim(),
        address: address.trim(),
        details: Value(details?.trim()),
        drugLicenseNumber: Value(drugLicenseNumber?.trim() ?? ''),
        gstin: Value(gstin?.trim() ?? ''),
      ),
    );
    await logActivity(
      actionType: 'supplier_add',
      entityType: 'supplier',
      entityId: id,
      description: 'Added supplier — ${name.trim()}',
    );
    return id;
  }

  Future<void> updateSupplier(SuppliersCompanion supp) async {
    await update(suppliers).replace(supp);
    await logActivity(
      actionType: 'supplier_edit',
      entityType: 'supplier',
      entityId: supp.id.value,
      description: 'Edited supplier — ${supp.name.value}',
    );
  }

  Future<void> updateSupplierDetails({
    required int id,
    required String name,
    required String phone,
    required String address,
    String? details,
    String? drugLicenseNumber,
    String? gstin,
  }) async {
    await (update(suppliers)..where((s) => s.id.equals(id))).write(
      SuppliersCompanion(
        name: Value(name),
        phone: Value(phone),
        address: Value(address),
        details: Value(details ?? ''),
        drugLicenseNumber: Value(drugLicenseNumber?.trim() ?? ''),
        gstin: Value(gstin?.trim() ?? ''),
      ),
    );
    await logActivity(
      actionType: 'supplier_edit',
      entityType: 'supplier',
      entityId: id,
      description: 'Edited supplier — $name',
    );
  }

  Future<int> addSupplierPayment({
    required int supplierId,
    required String supplierName,
    required double amount,
    String? notes,
    DateTime? paymentDate,
  }) async {
    final cleanAmount = math.max(0.0, amount);
    if (cleanAmount <= 0) {
      throw ArgumentError('Payment amount must be greater than zero.');
    }
    final date = paymentDate ?? DateTime.now();
    final paymentId = await into(supplierPayments).insert(
      SupplierPaymentsCompanion.insert(
        supplierId: supplierId,
        supplierName: supplierName.trim(),
        amount: cleanAmount,
        paymentDate: Value(date),
        notes: Value(notes?.trim()),
        createdAt: Value(DateTime.now()),
      ),
    );

    await logActivity(
      actionType: 'supplier_payment',
      entityType: 'supplier',
      entityId: supplierId,
      description:
          'Paid ₹${cleanAmount.toStringAsFixed(2)} to ${supplierName.trim()}',
    );

    return paymentId;
  }

  Future<List<SupplierPayment>> getPaymentsForSupplier(int supplierId) {
    return (select(supplierPayments)
          ..where((sp) => sp.supplierId.equals(supplierId))
          ..orderBy([
            (sp) => OrderingTerm.desc(sp.paymentDate),
            (sp) => OrderingTerm.desc(sp.id),
          ]))
        .get();
  }

  Stream<List<SupplierPayment>> watchPaymentsForSupplier(int supplierId) {
    return (select(supplierPayments)
          ..where((sp) => sp.supplierId.equals(supplierId))
          ..orderBy([
            (sp) => OrderingTerm.desc(sp.paymentDate),
            (sp) => OrderingTerm.desc(sp.id),
          ]))
        .watch();
  }

  Future<List<SupplierPayment>> getAllSupplierPayments() {
    return (select(supplierPayments)..orderBy([
          (sp) => OrderingTerm.desc(sp.paymentDate),
          (sp) => OrderingTerm.desc(sp.id),
        ]))
        .get();
  }

  Future<List<SupplierPayment>> getSupplierPaymentsForRange(
    DateTime start,
    DateTime end,
  ) {
    final startOfDay = DateTime(start.year, start.month, start.day);
    final endOfDay = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
    return (select(supplierPayments)
          ..where(
            (sp) =>
                sp.paymentDate.isBiggerOrEqualValue(startOfDay) &
                sp.paymentDate.isSmallerOrEqualValue(endOfDay),
          )
          ..orderBy([
            (sp) => OrderingTerm.desc(sp.paymentDate),
            (sp) => OrderingTerm.desc(sp.id),
          ]))
        .get();
  }

  Future<SupplierSummary> getSupplierSummary(int supplierId) async {
    final supp = await (select(
      suppliers,
    )..where((s) => s.id.equals(supplierId))).getSingle();
    final pList = await (select(
      purchases,
    )..where((p) => p.supplierId.equals(supplierId))).get();
    final payList = await (select(
      supplierPayments,
    )..where((sp) => sp.supplierId.equals(supplierId))).get();

    double totalPurchased = 0.0;
    double directPurchasePaid = 0.0;
    double purchaseObligations = 0.0;
    for (final p in pList) {
      final initialOwed = p.amountOwed > 0.001
          ? p.amountOwed
          : math.max(0.0, p.totalAmount - p.amountPaid);
      purchaseObligations += initialOwed;

      final effectiveTotal = math.max(
        p.totalAmount,
        p.amountPaid + initialOwed,
      );
      totalPurchased += effectiveTotal;

      final effectivePaid = math.max(0.0, effectiveTotal - initialOwed);
      directPurchasePaid += effectivePaid;
    }
    double supplierPaymentsPaid = 0.0;
    for (final sp in payList) {
      supplierPaymentsPaid += sp.amount;
    }
    final double totalPaid = directPurchasePaid + supplierPaymentsPaid;
    final double amountOwed = (purchaseObligations - supplierPaymentsPaid)
        .clamp(0.0, double.infinity);

    return SupplierSummary(
      supplier: supp,
      totalPurchased: totalPurchased,
      amountPaid: totalPaid,
      amountOwed: amountOwed,
      purchaseCount: pList.length,
    );
  }

  Future<void> deleteSupplierAndPurchases(int id) async {
    await transaction(() async {
      final supp = await (select(
        suppliers,
      )..where((s) => s.id.equals(id))).getSingleOrNull();
      final purchaseRecords = await (select(
        purchases,
      )..where((p) => p.supplierId.equals(id))).get();
      final purchaseIds = purchaseRecords.map((p) => p.id).toList();
      if (purchaseIds.isNotEmpty) {
        await (delete(
          purchaseItems,
        )..where((pi) => pi.purchaseId.isIn(purchaseIds))).go();
        await (delete(purchases)..where((p) => p.supplierId.equals(id))).go();
      }
      await (delete(
        supplierPayments,
      )..where((sp) => sp.supplierId.equals(id))).go();
      await (delete(suppliers)..where((s) => s.id.equals(id))).go();
      // Remove any orphaned pending AI invoice sessions belonging to this deleted supplier
      try {
        final rawSessions = await getKeyValue('pending_ai_invoice_sessions_v1');
        if (rawSessions != null && rawSessions.trim().isNotEmpty) {
          final decoded = jsonDecode(rawSessions);
          if (decoded is List) {
            final filtered = decoded.where((entry) {
              if (entry is! Map) return false;
              return (entry['supplierId'] as num?)?.toInt() != id;
            }).toList();
            if (filtered.length != decoded.length) {
              await setKeyValue(
                'pending_ai_invoice_sessions_v1',
                jsonEncode(filtered),
              );
            }
          }
        }
      } catch (_) {}
      if (supp != null) {
        await logActivity(
          actionType: 'supplier_delete',
          entityType: 'supplier',
          entityId: id,
          description: 'Deleted supplier — ${supp.name}',
        );
      }
    });
  }

  Future<void> deleteSupplier(int id) async {
    await deleteSupplierAndPurchases(id);
  }

  Future<int> recordPurchaseTransaction({
    required int supplierId,
    required String invoiceNumber,
    required int medicineId,
    required String batchNumber,
    required DateTime expiryDate,
    required double quantity,
    required double purchasePrice,
    required double totalAmount,
    required double amountPaid,
    required double amountOwed,
    DateTime? purchaseDate,
    String? notes,
  }) async {
    return executeWithLockRetry(() async {
      return transaction(() async {
        final pDate = purchaseDate ?? DateTime.now();

        // 1. Create Purchase Master
        final purchaseId = await into(purchases).insert(
          PurchasesCompanion.insert(
            supplierId: supplierId,
            invoiceNumber: invoiceNumber.trim(),
            totalAmount: totalAmount,
            amountPaid: amountPaid,
            amountOwed: amountOwed,
            purchaseDate: Value(pDate),
            notes: Value(notes?.trim()),
          ),
        );

        // Update medicine inventoryQuantity
        final med = await (select(
          medicines,
        )..where((m) => m.id.equals(medicineId))).getSingle();
        await (update(medicines)..where((m) => m.id.equals(medicineId))).write(
          MedicinesCompanion(
            inventoryQuantity: Value(med.inventoryQuantity + quantity),
            hasEverBeenStocked: const Value(true),
            outOfStockReminderDismissed: const Value(false),
            updatedAt: Value(DateTime.now()),
          ),
        );

        // 2. Add / Update Batch for the medicine if batchNumber provided
        int? batchId;
        if (batchNumber.trim().isNotEmpty) {
          batchId = await into(batches).insert(
            BatchesCompanion.insert(
              medicineId: medicineId,
              batchNumber: batchNumber.trim(),
              expiryDate: expiryDate,
              quantity: quantity,
              purchasePrice: Value(purchasePrice),
              batchSource: const Value('purchase'),
              createdAt: Value(pDate),
            ),
          );
        }

        // 3. Create Purchase Item
        await into(purchaseItems).insert(
          PurchaseItemsCompanion.insert(
            purchaseId: purchaseId,
            medicineId: medicineId,
            batchId: Value(batchId),
            batchNumber: batchNumber.trim(),
            expiryDate: expiryDate,
            quantity: quantity,
            purchasePrice: purchasePrice,
            totalAmount: totalAmount,
          ),
        );

        final supp = await (select(
          suppliers,
        )..where((s) => s.id.equals(supplierId))).getSingleOrNull();
        await logActivity(
          actionType: 'purchase',
          entityType: 'purchase',
          entityId: purchaseId,
          description: 'Purchase recorded — ${supp?.name ?? "Supplier"}',
        );

        await _syncStockTransitions(medicineId);

        return purchaseId;
      });
    });
  }

  Future<int> recordMultiItemPurchaseTransaction({
    required int supplierId,
    required String invoiceNumber,
    required List<PurchaseItemEntry> items,
    required double totalAmount,
    required double amountPaid,
    required double amountOwed,
    DateTime? purchaseDate,
    String? notes,
  }) async {
    return executeWithLockRetry(() async {
      return transaction(() async {
        final pDate = purchaseDate ?? DateTime.now();

        // 1. Create Purchase Master
        final purchaseId = await into(purchases).insert(
          PurchasesCompanion.insert(
            supplierId: supplierId,
            invoiceNumber: invoiceNumber.trim(),
            totalAmount: totalAmount,
            amountPaid: amountPaid,
            amountOwed: amountOwed,
            purchaseDate: Value(pDate),
            notes: Value(notes?.trim()),
          ),
        );

        // 2. Add / Update Batches and Purchase Items for each item
        for (final item in items) {
          final med = await (select(
            medicines,
          )..where((m) => m.id.equals(item.medicineId))).getSingle();
          final trimmedHsn = item.hsnCode?.trim();
          final hasHsn = trimmedHsn != null && trimmedHsn.isNotEmpty;
          final hasGst = item.gstPercentage != null;
          await (update(
            medicines,
          )..where((m) => m.id.equals(item.medicineId))).write(
            MedicinesCompanion(
              inventoryQuantity: Value(med.inventoryQuantity + item.quantity),
              hasEverBeenStocked: const Value(true),
              outOfStockReminderDismissed: const Value(false),
              hsnCode: hasHsn ? Value(trimmedHsn) : const Value.absent(),
              gstPercentage: hasGst
                  ? Value(item.gstPercentage)
                  : const Value.absent(),
              updatedAt: Value(DateTime.now()),
            ),
          );

          int? batchId;
          if (item.batchNumber.trim().isNotEmpty) {
            final bNum = item.batchNumber.trim();
            final existingBatch =
                await (select(batches)
                      ..where(
                        (b) =>
                            b.medicineId.equals(item.medicineId) &
                            b.batchNumber.collate(Collate.noCase).equals(bNum),
                      )
                      ..limit(1))
                    .getSingleOrNull();

            if (existingBatch != null) {
              await (update(
                batches,
              )..where((b) => b.id.equals(existingBatch.id))).write(
                BatchesCompanion(
                  quantity: Value(existingBatch.quantity + item.quantity),
                  expiryDate: Value(item.expiryDate),
                  reminderDays: Value(item.reminderDays),
                  purchasePrice: Value(
                    item.purchasePrice > 0
                        ? item.purchasePrice
                        : existingBatch.purchasePrice,
                  ),
                  batchSource: Value(existingBatch.batchSource),
                ),
              );
              if (existingBatch.expiryDate != item.expiryDate ||
                  existingBatch.reminderDays != item.reminderDays) {
                try {
                  await customStatement(
                    'DELETE FROM seen_reminders WHERE reminder_key IN (?, ?);',
                    [
                      'expiringSoon_${existingBatch.id}',
                      'expired_${existingBatch.id}',
                    ],
                  );
                  if (!_notificationChangesController.isClosed) {
                    _notificationChangesController.add(null);
                  }
                } catch (_) {}
              }
              batchId = existingBatch.id;
            } else {
              batchId = await into(batches).insert(
                BatchesCompanion.insert(
                  medicineId: item.medicineId,
                  batchNumber: bNum,
                  expiryDate: item.expiryDate,
                  reminderDays: Value(item.reminderDays),
                  quantity: item.quantity,
                  purchasePrice: Value(item.purchasePrice),
                  batchSource: const Value('purchase'),
                  createdAt: Value(pDate),
                ),
              );
            }
          }

          await into(purchaseItems).insert(
            PurchaseItemsCompanion.insert(
              purchaseId: purchaseId,
              medicineId: item.medicineId,
              batchId: Value(batchId),
              batchNumber: item.batchNumber.trim(),
              expiryDate: item.expiryDate,
              quantity: item.quantity,
              purchasePrice: item.purchasePrice,
              totalAmount: item.totalAmount,
            ),
          );
        }

        final supp = await (select(
          suppliers,
        )..where((s) => s.id.equals(supplierId))).getSingleOrNull();
        await logActivity(
          actionType: 'purchase',
          entityType: 'purchase',
          entityId: purchaseId,
          description:
              'Purchase recorded — ${supp?.name ?? "Supplier"} (${items.length} items)',
        );

        for (final item in items) {
          await _syncStockTransitions(item.medicineId);
        }

        return purchaseId;
      });
    });
  }

  // -------------------------------------------------------------
  // NOTIFICATIONS (DYNAMIC & DERIVED DIRECTLY FROM DB WITH DISMISSAL §14)
  // -------------------------------------------------------------

  Stream<NotificationCounts> watchNotificationCounts() {
    final stockQuery = customSelect(
      '''
      SELECT
        COUNT(CASE WHEN (has_ever_been_stocked = 1 OR LOWER(TRIM(company)) != 'general med') AND effective_stock <= 0 AND out_of_stock_reminder_dismissed = 0 THEN 1 END) as out_of_stock,
        COUNT(CASE WHEN effective_stock > 0 AND effective_stock <= min_stock_threshold THEN 1 END) as low_stock
      FROM (
        SELECT 
          m.id,
          m.company,
          m.has_ever_been_stocked,
          m.min_stock_threshold,
          m.out_of_stock_reminder_dismissed,
          MAX(m.inventory_quantity, COALESCE(b.total_batch_stock, 0.0)) as effective_stock
        FROM medicines m
        LEFT JOIN (
          SELECT medicine_id, SUM(quantity) as total_batch_stock
          FROM batches
          WHERE expiry_date >= CAST(strftime('%s', 'now', 'localtime', 'start of day', 'utc') AS INTEGER)
          GROUP BY medicine_id
        ) b ON m.id = b.medicine_id
        WHERE m.is_deleted = 0
      );
      ''',
      readsFrom: {medicines, batches, standaloneExpiryRecords},
    );

    return stockQuery.watchSingle().asyncMap((stockRow) async {
      final outOfStock = stockRow.read<int>('out_of_stock');
      final lowStock = stockRow.read<int>('low_stock');

      final now = DateTime.now();
      final activeBatchesWithMed =
          await (select(batches).join([
                innerJoin(
                  medicines,
                  medicines.id.equalsExp(batches.medicineId),
                ),
              ])..where(
                medicines.isDeleted.equals(false) &
                    batches.batchSource.isIn(const ['explicit', 'purchase']),
              ))
              .get();

      int expiringSoon = 0;
      int expired = 0;
      for (final row in activeBatchesWithMed) {
        final b = row.readTable(batches);
        if (!isAlertableBatch(b)) continue;
        if (IndianDateFormatter.isBatchExpired(b.expiryDate, now)) {
          expired++;
        } else if (IndianDateFormatter.isBatchExpiringSoon(
          b.expiryDate,
          b.reminderDays,
          now,
        )) {
          expiringSoon++;
        }
      }

      final standaloneList = await (select(standaloneExpiryRecords)).get();
      for (final s in standaloneList) {
        if (IndianDateFormatter.isBatchExpired(s.expiryDate, now)) {
          expired++;
        } else if (IndianDateFormatter.isBatchExpiringSoon(
          s.expiryDate,
          s.reminderDays,
          now,
        )) {
          expiringSoon++;
        }
      }

      return NotificationCounts(
        outOfStock: outOfStock,
        lowStock: lowStock,
        expiringSoon: expiringSoon,
        expired: expired,
      );
    });
  }

  // -------------------------------------------------------------
  // ADVANCED UNSEEN NOTIFICATIONS / PERSISTENT REMINDER TRACKING
  // -------------------------------------------------------------

  final StreamController<void> _notificationChangesController =
      StreamController<void>.broadcast();

  Future<UnseenNotificationCounts> getUnseenNotificationCounts() async {
    final now = DateTime.now();
    final medsWithStock = await getMedicinesWithStock();

    final activeOutOfStockKeys = <String>[];
    final activeLowStockKeys = <String>[];

    for (final item in medsWithStock) {
      final id = item.medicine.id;
      final minStock = item.medicine.minStockThreshold;
      final dismissed = item.medicine.outOfStockReminderDismissed;
      final totalStock = item.totalStock;
      final isGeneralMed =
          item.medicine.company.trim().toLowerCase() == 'general med';
      final everStocked = item.medicine.hasEverBeenStocked || !isGeneralMed;
      if (everStocked && totalStock <= 0 && !dismissed) {
        activeOutOfStockKeys.add('outOfStock_$id');
      } else if (totalStock > 0 && totalStock <= minStock) {
        activeLowStockKeys.add('lowStock_$id');
      }
    }

    final activeBatches =
        await (select(batches).join([
              innerJoin(medicines, medicines.id.equalsExp(batches.medicineId)),
            ])..where(
              medicines.isDeleted.equals(false) &
                  batches.batchSource.isIn(const ['explicit', 'purchase']),
            ))
            .get();

    final activeExpiringSoonKeys = <String>[];
    final activeExpiredKeys = <String>[];

    for (final row in activeBatches) {
      final b = row.readTable(batches);
      if (!isAlertableBatch(b)) continue;
      if (IndianDateFormatter.isBatchExpired(b.expiryDate, now)) {
        activeExpiredKeys.add('expired_${b.id}');
      } else if (IndianDateFormatter.isBatchExpiringSoon(
        b.expiryDate,
        b.reminderDays,
        now,
      )) {
        activeExpiringSoonKeys.add('expiringSoon_${b.id}');
      }
    }

    final standaloneList = await (select(standaloneExpiryRecords)).get();
    for (final s in standaloneList) {
      if (IndianDateFormatter.isBatchExpired(s.expiryDate, now)) {
        activeExpiredKeys.add('expired_standalone_${s.id}');
      } else if (IndianDateFormatter.isBatchExpiringSoon(
        s.expiryDate,
        s.reminderDays,
        now,
      )) {
        activeExpiringSoonKeys.add('expiringSoon_standalone_${s.id}');
      }
    }

    Set<String> seenKeys = {};
    try {
      final seenRows = await customSelect(
        'SELECT reminder_key FROM seen_reminders;',
      ).get();
      seenKeys = seenRows.map((r) => r.read<String>('reminder_key')).toSet();
    } catch (_) {}

    final unseenLowStock = activeLowStockKeys
        .where((k) => !seenKeys.contains(k))
        .length;
    final unseenOutOfStock = activeOutOfStockKeys
        .where((k) => !seenKeys.contains(k))
        .length;
    final unseenExpiringSoon = activeExpiringSoonKeys
        .where((k) => !seenKeys.contains(k))
        .length;
    final unseenExpired = activeExpiredKeys
        .where((k) => !seenKeys.contains(k))
        .length;

    return UnseenNotificationCounts(
      lowStock: unseenLowStock,
      outOfStock: unseenOutOfStock,
      expiringSoon: unseenExpiringSoon,
      expired: unseenExpired,
    );
  }

  Stream<UnseenNotificationCounts> watchUnseenNotificationCounts() {
    late StreamController<UnseenNotificationCounts> controller;
    StreamSubscription? tableSub;
    StreamSubscription? customSub;

    Future<void> emitLatest() async {
      try {
        final counts = await getUnseenNotificationCounts();
        if (!controller.isClosed) {
          controller.add(counts);
        }
      } catch (_) {}
    }

    controller = StreamController<UnseenNotificationCounts>.broadcast(
      onListen: () {
        emitLatest();
        tableSub = tableUpdates(
          TableUpdateQuery.onAllTables([
            medicines,
            batches,
            standaloneExpiryRecords,
          ]),
        ).listen((_) => emitLatest());
        customSub = _notificationChangesController.stream.listen(
          (_) => emitLatest(),
        );
      },
      onCancel: () {
        tableSub?.cancel();
        customSub?.cancel();
      },
    );

    return controller.stream;
  }

  Future<void> markReminderCategoryAsSeen(String category) async {
    final now = DateTime.now();
    final nowIso = now.toIso8601String();
    await transaction(() async {
      List<String> keysToMark = [];

      if (category == 'outOfStock' || category == 'lowStock') {
        final medsWithStock = await getMedicinesWithStock();

        for (final item in medsWithStock) {
          final id = item.medicine.id;
          final minStock = item.medicine.minStockThreshold;
          final dismissed = item.medicine.outOfStockReminderDismissed;
          final totalStock = item.totalStock;

          if (category == 'outOfStock' && totalStock <= 0 && !dismissed) {
            keysToMark.add('outOfStock_$id');
          } else if (category == 'lowStock' &&
              totalStock > 0 &&
              totalStock <= minStock) {
            keysToMark.add('lowStock_$id');
          }
        }
      } else if (category == 'expiringSoon' || category == 'expired') {
        final activeBatches =
            await (select(batches).join([
                  innerJoin(
                    medicines,
                    medicines.id.equalsExp(batches.medicineId),
                  ),
                ])..where(
                  medicines.isDeleted.equals(false) &
                      batches.batchSource.isIn(const ['explicit', 'purchase']),
                ))
                .get();

        for (final row in activeBatches) {
          final b = row.readTable(batches);
          if (!isAlertableBatch(b)) continue;
          final isExpired = IndianDateFormatter.isBatchExpired(
            b.expiryDate,
            now,
          );
          if (category == 'expired' && isExpired) {
            keysToMark.add('expired_${b.id}');
          } else if (category == 'expiringSoon' &&
              !isExpired &&
              IndianDateFormatter.isBatchExpiringSoon(
                b.expiryDate,
                b.reminderDays,
                now,
              )) {
            keysToMark.add('expiringSoon_${b.id}');
          }
        }

        final standaloneList = await (select(standaloneExpiryRecords)).get();
        for (final s in standaloneList) {
          final isExpired = IndianDateFormatter.isBatchExpired(
            s.expiryDate,
            now,
          );
          if (category == 'expired' && isExpired) {
            keysToMark.add('expired_standalone_${s.id}');
          } else if (category == 'expiringSoon' &&
              !isExpired &&
              IndianDateFormatter.isBatchExpiringSoon(
                s.expiryDate,
                s.reminderDays,
                now,
              )) {
            keysToMark.add('expiringSoon_standalone_${s.id}');
          }
        }
      }

      for (final k in keysToMark) {
        await customStatement(
          'INSERT OR IGNORE INTO seen_reminders (reminder_key, category, seen_at) VALUES (?, ?, ?);',
          [k, category, nowIso],
        );
      }
    });

    _notificationChangesController.add(null);
    notifyUpdates({
      TableUpdate.onTable(medicines, kind: UpdateKind.update),
      TableUpdate.onTable(batches, kind: UpdateKind.update),
      TableUpdate.onTable(standaloneExpiryRecords, kind: UpdateKind.update),
    });
  }

  Future<void> markReminderAsSeen(String reminderKey, String category) async {
    final nowIso = DateTime.now().toIso8601String();
    await customStatement(
      'INSERT OR IGNORE INTO seen_reminders (reminder_key, category, seen_at) VALUES (?, ?, ?);',
      [reminderKey, category, nowIso],
    );
    _notificationChangesController.add(null);
    notifyUpdates({
      TableUpdate.onTable(medicines, kind: UpdateKind.update),
      TableUpdate.onTable(batches, kind: UpdateKind.update),
      TableUpdate.onTable(standaloneExpiryRecords, kind: UpdateKind.update),
    });
  }

  Future<Set<String>> getSeenReminderKeys() async {
    try {
      final seenRows = await customSelect(
        'SELECT reminder_key FROM seen_reminders;',
      ).get();
      return seenRows.map((r) => r.read<String>('reminder_key')).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Stream<Set<String>> watchSeenReminderKeys() {
    late StreamController<Set<String>> controller;
    StreamSubscription? tableSub;
    StreamSubscription? customSub;

    Future<void> emitLatest() async {
      try {
        final keys = await getSeenReminderKeys();
        if (!controller.isClosed) {
          controller.add(keys);
        }
      } catch (_) {}
    }

    controller = StreamController<Set<String>>.broadcast(
      onListen: () {
        emitLatest();
        tableSub = tableUpdates(
          TableUpdateQuery.onAllTables([
            medicines,
            batches,
            standaloneExpiryRecords,
          ]),
        ).listen((_) => emitLatest());
        customSub = _notificationChangesController.stream.listen(
          (_) => emitLatest(),
        );
      },
      onCancel: () {
        tableSub?.cancel();
        customSub?.cancel();
      },
    );

    return controller.stream;
  }

  /// Efficient patient autocomplete query limited to max 4 recommendations (§24, §25)
  Future<List<Patient>> searchPatients(String query, {int limit = 4}) async {
    if (query.trim().isEmpty) return [];
    final q = '%${query.trim().toLowerCase()}%';
    return (select(patients)
          ..where(
            (p) =>
                p.name.lower().like(q) |
                (p.mobile.isNotNull() & p.mobile.like(q)),
          )
          ..orderBy([(p) => OrderingTerm.desc(p.updatedAt)])
          ..limit(limit))
        .get();
  }

  /// Efficient doctor autocomplete query limited to max 4 recommendations
  Future<List<Doctor>> searchDoctors(String query, {int limit = 4}) async {
    if (query.trim().isEmpty) return [];
    final q = '%${query.trim().toLowerCase()}%';
    return (select(doctors)
          ..where((d) => d.name.lower().like(q))
          ..orderBy([(d) => OrderingTerm.desc(d.updatedAt)])
          ..limit(limit))
        .get();
  }

  /// Add or update a doctor profile independently
  Future<int> upsertDoctor(
    String name, {
    String? mobile,
    String? specialty,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) return 0;
    final existing = await (select(
      doctors,
    )..where((d) => d.name.equals(cleanName))).getSingleOrNull();
    if (existing != null) {
      await (update(doctors)..where((d) => d.id.equals(existing.id))).write(
        DoctorsCompanion(
          mobile: mobile != null ? Value(mobile) : const Value.absent(),
          specialty: specialty != null
              ? Value(specialty)
              : const Value.absent(),
          updatedAt: Value(DateTime.now()),
        ),
      );
      return existing.id;
    } else {
      return into(doctors).insert(
        DoctorsCompanion.insert(
          name: cleanName,
          mobile: Value(mobile),
          specialty: Value(specialty),
        ),
      );
    }
  }

  /// Get all doctors
  Future<List<Doctor>> getAllDoctors() async {
    return (select(doctors)..orderBy([(d) => OrderingTerm.asc(d.name)])).get();
  }

  // -------------------------------------------------------------
  // REPORTS & SAFE SELECTIVE DELETION
  // -------------------------------------------------------------

  Future<SalesSummary> getSalesSummaryForRange(
    DateTime start,
    DateTime end, {
    String? query,
  }) async {
    final startOfDay = DateTime(start.year, start.month, start.day);
    final endOfDay = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);

    final countExpr = sales.id.count();
    final grandTotalExpr = sales.grandTotal.sum();
    final discountExpr = sales.discountAmount.sum();
    final taxExpr = sales.taxAmount.sum();

    var queryStatement = selectOnly(sales)
      ..addColumns([countExpr, grandTotalExpr, discountExpr, taxExpr])
      ..where(
        sales.saleDate.isBiggerOrEqualValue(startOfDay) &
            sales.saleDate.isSmallerOrEqualValue(endOfDay),
      );

    if (query != null && query.trim().isNotEmpty) {
      final rawQ = query.trim().toLowerCase();
      final q = '%$rawQ%';
      queryStatement = queryStatement
        ..where(
          sales.invoiceNumber.lower().like(q) |
              (sales.patientName.isNotNull() &
                  sales.patientName.lower().like(q)) |
              (sales.doctorName.isNotNull() &
                  sales.doctorName.lower().like(q)) |
              (sales.patientMobile.isNotNull() &
                  sales.patientMobile.lower().like(q)),
        );
    }

    final row = await queryStatement.getSingle();
    final count = row.read(countExpr) ?? 0;
    final grandTotal = row.read(grandTotalExpr) ?? 0.0;
    final discount = row.read(discountExpr) ?? 0.0;
    final tax = row.read(taxExpr) ?? 0.0;

    return SalesSummary(
      totalCount: count,
      grandTotal: grandTotal,
      totalDiscount: discount,
      totalTax: tax,
    );
  }

  Future<List<Sale>> getSalesForRange(
    DateTime start,
    DateTime end, {
    String? query,
  }) {
    final startOfDay = DateTime(start.year, start.month, start.day);
    final endOfDay = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
    var queryStatement = select(sales)
      ..where(
        (s) =>
            s.saleDate.isBiggerOrEqualValue(startOfDay) &
            s.saleDate.isSmallerOrEqualValue(endOfDay),
      );

    if (query != null && query.trim().isNotEmpty) {
      final rawQ = query.trim().toLowerCase();
      final q = '%$rawQ%';
      final safeQ = rawQ.replaceAll("'", "''");
      queryStatement = queryStatement
        ..where(
          (s) =>
              s.invoiceNumber.lower().like(q) |
              (s.patientName.isNotNull() & s.patientName.lower().like(q)) |
              (s.doctorName.isNotNull() & s.doctorName.lower().like(q)) |
              (s.patientMobile.isNotNull() & s.patientMobile.lower().like(q)),
        )
        ..orderBy([
          (s) => OrderingTerm(
            expression: CustomExpression<int>(
              "CASE "
              "WHEN LOWER(invoice_number) LIKE '$safeQ%' THEN 1 "
              "WHEN LOWER(invoice_number) LIKE '%$safeQ%' THEN 2 "
              "WHEN patient_name IS NOT NULL AND LOWER(patient_name) LIKE '$safeQ%' THEN 3 "
              "WHEN patient_name IS NOT NULL AND LOWER(patient_name) LIKE '%$safeQ%' THEN 4 "
              "WHEN patient_mobile IS NOT NULL AND patient_mobile LIKE '$safeQ%' THEN 5 "
              "WHEN patient_mobile IS NOT NULL AND patient_mobile LIKE '%$safeQ%' THEN 6 "
              "WHEN doctor_name IS NOT NULL AND LOWER(doctor_name) LIKE '$safeQ%' THEN 7 "
              "WHEN doctor_name IS NOT NULL AND LOWER(doctor_name) LIKE '%$safeQ%' THEN 8 "
              "ELSE 9 END",
            ),
            mode: OrderingMode.asc,
          ),
          (s) => OrderingTerm.desc(s.saleDate),
        ]);
      return queryStatement.get();
    }

    return (queryStatement..orderBy([(s) => OrderingTerm.desc(s.saleDate)]))
        .get();
  }

  Future<List<Sale>> getSalesForRangePaged(
    DateTime start,
    DateTime end, {
    String? query,
    int limit = 100,
    int offset = 0,
  }) {
    final startOfDay = DateTime(start.year, start.month, start.day);
    final endOfDay = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
    var queryStatement = select(sales)
      ..where(
        (s) =>
            s.saleDate.isBiggerOrEqualValue(startOfDay) &
            s.saleDate.isSmallerOrEqualValue(endOfDay),
      );

    if (query != null && query.trim().isNotEmpty) {
      final rawQ = query.trim().toLowerCase();
      final q = '%$rawQ%';
      final safeQ = rawQ.replaceAll("'", "''");
      queryStatement = queryStatement
        ..where(
          (s) =>
              s.invoiceNumber.lower().like(q) |
              (s.patientName.isNotNull() & s.patientName.lower().like(q)) |
              (s.doctorName.isNotNull() & s.doctorName.lower().like(q)) |
              (s.patientMobile.isNotNull() & s.patientMobile.lower().like(q)),
        )
        ..orderBy([
          (s) => OrderingTerm(
            expression: CustomExpression<int>(
              "CASE "
              "WHEN LOWER(invoice_number) LIKE '$safeQ%' THEN 1 "
              "WHEN LOWER(invoice_number) LIKE '%$safeQ%' THEN 2 "
              "WHEN patient_name IS NOT NULL AND LOWER(patient_name) LIKE '$safeQ%' THEN 3 "
              "WHEN patient_name IS NOT NULL AND LOWER(patient_name) LIKE '%$safeQ%' THEN 4 "
              "WHEN patient_mobile IS NOT NULL AND patient_mobile LIKE '$safeQ%' THEN 5 "
              "WHEN patient_mobile IS NOT NULL AND patient_mobile LIKE '%$safeQ%' THEN 6 "
              "WHEN doctor_name IS NOT NULL AND LOWER(doctor_name) LIKE '$safeQ%' THEN 7 "
              "WHEN doctor_name IS NOT NULL AND LOWER(doctor_name) LIKE '%$safeQ%' THEN 8 "
              "ELSE 9 END",
            ),
            mode: OrderingMode.asc,
          ),
          (s) => OrderingTerm.desc(s.saleDate),
        ]);
      return (queryStatement..limit(limit, offset: offset)).get();
    }

    return (queryStatement
          ..orderBy([(s) => OrderingTerm.desc(s.saleDate)])
          ..limit(limit, offset: offset))
        .get();
  }

  Future<List<SaleItem>> getSaleItemsForSale(int saleId) {
    return (select(saleItems)..where((si) => si.saleId.equals(saleId))).get();
  }

  Future<Map<int, List<SaleItem>>> getSaleItemsForSales(
    List<int> saleIds,
  ) async {
    if (saleIds.isEmpty) return {};
    final map = <int, List<SaleItem>>{};
    for (var i = 0; i < saleIds.length; i += 500) {
      final chunk = saleIds.sublist(i, math.min(i + 500, saleIds.length));
      final items = await (select(
        saleItems,
      )..where((si) => si.saleId.isIn(chunk))).get();
      for (final item in items) {
        (map[item.saleId] ??= []).add(item);
      }
    }
    return map;
  }

  Future<List<Purchase>> getPurchasesForRange(
    DateTime start,
    DateTime end, {
    String? query,
  }) async {
    final startOfDay = DateTime(start.year, start.month, start.day);
    final endOfDay = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
    var queryStatement = select(purchases)
      ..where(
        (p) =>
            p.purchaseDate.isBiggerOrEqualValue(startOfDay) &
            p.purchaseDate.isSmallerOrEqualValue(endOfDay),
      );

    if (query != null && query.trim().isNotEmpty) {
      final rawQ = query.trim().toLowerCase();
      final q = '%$rawQ%';

      final matchingSuppliers = await (select(
        suppliers,
      )..where((s) => s.name.lower().like(q))).get();
      final matchingSuppIds = matchingSuppliers.map((s) => s.id).toList();

      final matchingMeds = await (select(
        medicines,
      )..where((m) => m.name.lower().like(q))).get();
      final matchingMedIds = matchingMeds.map((m) => m.id).toList();

      final matchingItems = matchingMedIds.isNotEmpty
          ? await (select(
              purchaseItems,
            )..where((pi) => pi.medicineId.isIn(matchingMedIds))).get()
          : <PurchaseItem>[];
      final matchingPurchaseIdsFromItems = matchingItems
          .map((pi) => pi.purchaseId)
          .toSet();

      queryStatement = queryStatement
        ..where(
          (p) =>
              p.invoiceNumber.lower().like(q) |
              (matchingSuppIds.isNotEmpty
                  ? p.supplierId.isIn(matchingSuppIds)
                  : const Constant(false)) |
              (matchingPurchaseIdsFromItems.isNotEmpty
                  ? p.id.isIn(matchingPurchaseIdsFromItems)
                  : const Constant(false)),
        );

      final results = await queryStatement.get();
      final suppMap = {
        for (final s in matchingSuppliers) s.id: s.name.toLowerCase(),
      };

      final allPurchaseItems = await getPurchaseItemsForPurchases(
        results.map((p) => p.id).toList(),
      );
      final allMedMap = {
        for (final m in matchingMeds) m.id: m.name.toLowerCase(),
      };

      results.sort((a, b) {
        int rank(Purchase p) {
          final inv = p.invoiceNumber.toLowerCase();
          // Priority 1: Purchase ID / Invoice Number
          if (inv.startsWith(rawQ)) return 1;
          if (inv.contains(rawQ)) return 2;
          // Priority 2: Medicine Name
          final items = allPurchaseItems[p.id] ?? const [];
          bool medStarts = false;
          bool medContains = false;
          for (final item in items) {
            final mName = allMedMap[item.medicineId];
            if (mName != null) {
              if (mName.startsWith(rawQ)) medStarts = true;
              if (mName.contains(rawQ)) medContains = true;
            }
          }
          if (medStarts) return 3;
          if (medContains) return 4;
          // Priority 3: Supplier / Agency Name
          final suppName = suppMap[p.supplierId];
          if (suppName != null) {
            if (suppName.startsWith(rawQ)) return 5;
            if (suppName.contains(rawQ)) return 6;
          }
          return 7;
        }

        final ra = rank(a);
        final rb = rank(b);
        if (ra != rb) return ra.compareTo(rb);
        return b.purchaseDate.compareTo(a.purchaseDate);
      });
      return results;
    }

    return (queryStatement..orderBy([(p) => OrderingTerm.desc(p.purchaseDate)]))
        .get();
  }

  Future<PurchasesSummary> getPurchasesSummaryForRange(
    DateTime start,
    DateTime end, {
    String? query,
  }) async {
    final startOfDay = DateTime(start.year, start.month, start.day);
    final endOfDay = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);

    if (query == null || query.trim().isEmpty) {
      final countExpr = purchases.id.count();
      final grandPurchasedExpr = purchases.totalAmount.sum();
      final owedExpr = purchases.amountOwed.sum();

      final row =
          await (selectOnly(purchases)
                ..addColumns([countExpr, grandPurchasedExpr, owedExpr])
                ..where(
                  purchases.purchaseDate.isBiggerOrEqualValue(startOfDay) &
                      purchases.purchaseDate.isSmallerOrEqualValue(endOfDay),
                ))
              .getSingle();

      return PurchasesSummary(
        totalCount: row.read(countExpr) ?? 0,
        grandPurchased: row.read(grandPurchasedExpr) ?? 0.0,
        totalOwed: row.read(owedExpr) ?? 0.0,
      );
    }

    final list = await getPurchasesForRange(start, end, query: query);
    final grandPurchased = list.fold(0.0, (s, item) => s + item.totalAmount);
    final totalOwed = list.fold(0.0, (s, item) => s + item.amountOwed);
    return PurchasesSummary(
      totalCount: list.length,
      grandPurchased: grandPurchased,
      totalOwed: totalOwed,
    );
  }

  Future<List<Purchase>> getPurchasesForRangePaged(
    DateTime start,
    DateTime end, {
    String? query,
    int limit = 100,
    int offset = 0,
  }) async {
    if (query != null && query.trim().isNotEmpty) {
      final list = await getPurchasesForRange(start, end, query: query);
      if (offset >= list.length) return [];
      final endIdx = math.min(offset + limit, list.length);
      return list.sublist(offset, endIdx);
    }

    final startOfDay = DateTime(start.year, start.month, start.day);
    final endOfDay = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
    final queryStatement = select(purchases)
      ..where(
        (p) =>
            p.purchaseDate.isBiggerOrEqualValue(startOfDay) &
            p.purchaseDate.isSmallerOrEqualValue(endOfDay),
      )
      ..orderBy([(p) => OrderingTerm.desc(p.purchaseDate)])
      ..limit(limit, offset: offset);

    return queryStatement.get();
  }

  Future<List<PurchaseItem>> getPurchaseItemsForPurchase(int purchaseId) {
    return (select(
      purchaseItems,
    )..where((pi) => pi.purchaseId.equals(purchaseId))).get();
  }

  Future<List<PurchaseItemWithMedicine>> getPurchaseItemsWithMedicine(
    int purchaseId,
  ) async {
    final query = select(purchaseItems).join([
      innerJoin(medicines, medicines.id.equalsExp(purchaseItems.medicineId)),
    ])..where(purchaseItems.purchaseId.equals(purchaseId));

    final rows = await query.get();
    return rows
        .map(
          (r) => (
            item: r.readTable(purchaseItems),
            medicine: r.readTable(medicines),
          ),
        )
        .toList();
  }

  Future<Map<int, List<PurchaseItem>>> getPurchaseItemsForPurchases(
    List<int> purchaseIds,
  ) async {
    if (purchaseIds.isEmpty) return {};
    final map = <int, List<PurchaseItem>>{};
    for (var i = 0; i < purchaseIds.length; i += 500) {
      final chunk =
          purchaseIds.sublist(i, math.min(i + 500, purchaseIds.length));
      final items = await (select(
        purchaseItems,
      )..where((pi) => pi.purchaseId.isIn(chunk))).get();
      for (final item in items) {
        (map[item.purchaseId] ??= []).add(item);
      }
    }
    return map;
  }

  Future<List<Supplier>> getAllSuppliers() {
    return select(suppliers).get();
  }

  Future<Map<int, Supplier>> getSuppliersByIds(List<int> supplierIds) async {
    if (supplierIds.isEmpty) return {};
    final supps = await (select(
      suppliers,
    )..where((s) => s.id.isIn(supplierIds))).get();
    return {for (final s in supps) s.id: s};
  }

  /// Retrieves complete purchase history for a medicine with purchase details and supplier information.
  /// Optionally filters by [startDate], [endDate], and a case-insensitive [query]
  /// (matching supplier name/phone/GSTIN, invoice number, batch number, or notes).
  Future<List<({Purchase purchase, PurchaseItem item, Supplier? supplier})>>
  getPurchaseHistoryForMedicine(
    int medicineId, {
    int limit = 20,
    DateTime? startDate,
    DateTime? endDate,
    String? query,
  }) async {
    final normalizedQuery = query?.trim().toLowerCase() ?? '';
    final DateTime? effectiveStart = startDate != null
        ? DateTime(startDate.year, startDate.month, startDate.day)
        : null;
    final DateTime? effectiveEnd = endDate != null
        ? DateTime(endDate.year, endDate.month, endDate.day, 23, 59, 59, 999)
        : (startDate != null
              ? DateTime(
                  startDate.year,
                  startDate.month,
                  startDate.day,
                  23,
                  59,
                  59,
                  999,
                )
              : null);

    final queryBuilder = select(purchaseItems).join([
      innerJoin(
        purchases,
        purchases.id.equalsExp(purchaseItems.purchaseId),
      ),
      leftOuterJoin(
        suppliers,
        suppliers.id.equalsExp(purchases.supplierId),
      ),
    ]);

    Expression<bool> predicate = purchaseItems.medicineId.equals(medicineId);
    if (effectiveStart != null) {
      predicate =
          predicate & purchases.purchaseDate.isBiggerOrEqualValue(effectiveStart);
    }
    if (effectiveEnd != null) {
      predicate =
          predicate & purchases.purchaseDate.isSmallerOrEqualValue(effectiveEnd);
    }
    queryBuilder.where(predicate);
    queryBuilder.orderBy([
      OrderingTerm.desc(purchases.purchaseDate),
      OrderingTerm.desc(purchases.id),
    ]);
    if (normalizedQuery.isEmpty) {
      queryBuilder.limit(limit);
    }

    final rows = await queryBuilder.get();
    final mapped = rows.map(
      (r) => (
        purchase: r.readTable(purchases),
        item: r.readTable(purchaseItems),
        supplier: r.readTableOrNull(suppliers),
      ),
    );

    if (normalizedQuery.isEmpty) {
      return mapped.toList();
    }

    return mapped
        .where((entry) {
          final supplierName = entry.supplier?.name.toLowerCase() ?? '';
          final supplierPhone = entry.supplier?.phone.toLowerCase() ?? '';
          final supplierGstin = entry.supplier?.gstin?.toLowerCase() ?? '';
          final invoice = entry.purchase.invoiceNumber.toLowerCase();
          final batch = entry.item.batchNumber.toLowerCase();
          final notes = entry.purchase.notes?.toLowerCase() ?? '';
          return supplierName.contains(normalizedQuery) ||
              supplierPhone.contains(normalizedQuery) ||
              supplierGstin.contains(normalizedQuery) ||
              invoice.contains(normalizedQuery) ||
              batch.contains(normalizedQuery) ||
              notes.contains(normalizedQuery);
        })
        .take(limit)
        .toList();
  }

  /// Retrieves complete sales history for a medicine with sale details and batch information.
  /// Optionally filters by [startDate], [endDate], and a case-insensitive [query]
  /// (matching customer/patient name/mobile, doctor, invoice, batch number, payment mode,
  /// or suppliers linked to the sold batches for this medicine).
  Future<List<({Sale sale, SaleItem item, MedicineBatch? batch})>>
  getSalesHistoryForMedicine(
    int medicineId, {
    int limit = 20,
    DateTime? startDate,
    DateTime? endDate,
    String? query,
  }) async {
    final normalizedQuery = query?.trim().toLowerCase() ?? '';
    final DateTime? effectiveStart = startDate != null
        ? DateTime(startDate.year, startDate.month, startDate.day)
        : null;
    final DateTime? effectiveEnd = endDate != null
        ? DateTime(endDate.year, endDate.month, endDate.day, 23, 59, 59, 999)
        : (startDate != null
              ? DateTime(
                  startDate.year,
                  startDate.month,
                  startDate.day,
                  23,
                  59,
                  59,
                  999,
                )
              : null);

    // Preload batches supplied by matching suppliers so searching a supplier name
    // also surfaces sales that dispensed stock from that supplier's batches.
    final Set<int> supplierBatchIds = {};
    final Set<String> supplierBatchNumbers = {};
    if (normalizedQuery.isNotEmpty) {
      final supplierBatchRows = await (select(purchaseItems).join([
        innerJoin(
          purchases,
          purchases.id.equalsExp(purchaseItems.purchaseId),
        ),
        leftOuterJoin(
          suppliers,
          suppliers.id.equalsExp(purchases.supplierId),
        ),
      ])..where(purchaseItems.medicineId.equals(medicineId))).get();

      for (final row in supplierBatchRows) {
        final supplier = row.readTableOrNull(suppliers);
        final supplierName = supplier?.name.toLowerCase() ?? '';
        final supplierPhone = supplier?.phone.toLowerCase() ?? '';
        final supplierGstin = supplier?.gstin?.toLowerCase() ?? '';
        if (supplierName.contains(normalizedQuery) ||
            supplierPhone.contains(normalizedQuery) ||
            supplierGstin.contains(normalizedQuery)) {
          final pi = row.readTable(purchaseItems);
          if (pi.batchId != null) {
            supplierBatchIds.add(pi.batchId!);
          }
          final bn = pi.batchNumber.trim().toLowerCase();
          if (bn.isNotEmpty) {
            supplierBatchNumbers.add(bn);
          }
        }
      }
    }

    final queryBuilder = select(saleItems).join([
      innerJoin(sales, sales.id.equalsExp(saleItems.saleId)),
      leftOuterJoin(batches, batches.id.equalsExp(saleItems.batchId)),
    ]);

    Expression<bool> predicate = saleItems.medicineId.equals(medicineId);
    if (effectiveStart != null) {
      predicate = predicate & sales.saleDate.isBiggerOrEqualValue(effectiveStart);
    }
    if (effectiveEnd != null) {
      predicate = predicate & sales.saleDate.isSmallerOrEqualValue(effectiveEnd);
    }
    queryBuilder.where(predicate);
    queryBuilder.orderBy([
      OrderingTerm.desc(sales.saleDate),
      OrderingTerm.desc(sales.id),
    ]);
    if (normalizedQuery.isEmpty) {
      queryBuilder.limit(limit);
    }

    final rows = await queryBuilder.get();
    final mapped = rows.map(
      (r) => (
        sale: r.readTable(sales),
        item: r.readTable(saleItems),
        batch: r.readTableOrNull(batches),
      ),
    );

    if (normalizedQuery.isEmpty) {
      return mapped.toList();
    }

    return mapped
        .where((entry) {
          final invoice = entry.sale.invoiceNumber.toLowerCase();
          final patientName = entry.sale.patientName?.toLowerCase() ?? '';
          final patientMobile = entry.sale.patientMobile?.toLowerCase() ?? '';
          final doctorName = entry.sale.doctorName?.toLowerCase() ?? '';
          final paymentMode = entry.sale.paymentMode.toLowerCase();
          final batchNo = entry.batch?.batchNumber.toLowerCase() ?? '';
          final batchMatchesSupplier =
              (entry.item.batchId != null &&
                  supplierBatchIds.contains(entry.item.batchId)) ||
              (batchNo.isNotEmpty && supplierBatchNumbers.contains(batchNo));
          return invoice.contains(normalizedQuery) ||
              patientName.contains(normalizedQuery) ||
              patientMobile.contains(normalizedQuery) ||
              doctorName.contains(normalizedQuery) ||
              paymentMode.contains(normalizedQuery) ||
              batchNo.contains(normalizedQuery) ||
              batchMatchesSupplier;
        })
        .take(limit)
        .toList();
  }

  // Safe Deletion (§29)
  Future<int> deleteSalesDataTransaction(DateTime start, DateTime end) async {
    final normStart = DateTime(start.year, start.month, start.day, 0, 0, 0);
    final normEnd = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
    return transaction(() async {
      final toDelete = await (select(sales)
            ..where(
              (s) =>
                  s.saleDate.isBiggerOrEqualValue(normStart) &
                  s.saleDate.isSmallerOrEqualValue(normEnd),
            ))
          .get();
      if (toDelete.isEmpty) return 0;
      final saleIds = toDelete.map((s) => s.id).toList();
      await (delete(saleItems)..where((si) => si.saleId.isIn(saleIds))).go();
      return (delete(sales)..where((s) => s.id.isIn(saleIds))).go();
    });
  }

  Future<int> deletePurchasesDataTransaction(
    DateTime start,
    DateTime end,
  ) async {
    final normStart = DateTime(start.year, start.month, start.day, 0, 0, 0);
    final normEnd = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
    return transaction(() async {
      final toDelete = await (select(purchases)
            ..where(
              (p) =>
                  p.purchaseDate.isBiggerOrEqualValue(normStart) &
                  p.purchaseDate.isSmallerOrEqualValue(normEnd),
            ))
          .get();
      if (toDelete.isEmpty) return 0;

      // Track deleted purchase obligations per supplier so settled historical
      // supplier_payments cannot turn into phantom credit that erases active debts.
      final deletedObligationsBySupplier = <int, double>{};
      for (final p in toDelete) {
        final initialOwed = p.amountOwed > 0.001
            ? p.amountOwed
            : math.max(0.0, p.totalAmount - p.amountPaid);
        if (initialOwed > 0) {
          deletedObligationsBySupplier[p.supplierId] =
              (deletedObligationsBySupplier[p.supplierId] ?? 0.0) + initialOwed;
        }
      }

      final purchaseIds = toDelete.map((p) => p.id).toList();
      await (delete(
        purchaseItems,
      )..where((pi) => pi.purchaseId.isIn(purchaseIds))).go();
      final deletedCount = await (delete(
        purchases,
      )..where((p) => p.id.isIn(purchaseIds))).go();

      // FIFO trim oldest supplier_payments for each affected supplier up to
      // the deleted purchase obligations.
      for (final entry in deletedObligationsBySupplier.entries) {
        var remainingToTrim = entry.value;
        if (remainingToTrim <= 0.001) continue;
        final payments =
            await (select(supplierPayments)
                  ..where((sp) => sp.supplierId.equals(entry.key))
                  ..orderBy([
                    (sp) => OrderingTerm.asc(sp.paymentDate),
                    (sp) => OrderingTerm.asc(sp.id),
                  ]))
                .get();
        for (final sp in payments) {
          if (remainingToTrim <= 0.001) break;
          if (sp.amount <= remainingToTrim + 0.001) {
            await (delete(
              supplierPayments,
            )..where((row) => row.id.equals(sp.id))).go();
            remainingToTrim -= sp.amount;
          } else {
            final newAmount = math.max(0.0, sp.amount - remainingToTrim);
            await (update(
              supplierPayments,
            )..where((row) => row.id.equals(sp.id))).write(
              SupplierPaymentsCompanion(amount: Value(newAmount)),
            );
            remainingToTrim = 0.0;
          }
        }
      }

      return deletedCount;
    });
  }

  // -------------------------------------------------------------
  // SUPPLIER TRANSACTIONS (§7)
  // -------------------------------------------------------------

  Future<List<Purchase>> getPurchasesForSupplier(int supplierId) async {
    return (select(purchases)
          ..where((p) => p.supplierId.equals(supplierId))
          ..orderBy([
            (p) => OrderingTerm.desc(p.purchaseDate),
            (p) => OrderingTerm.desc(p.id),
          ]))
        .get();
  }

  // -------------------------------------------------------------
  // BATCH MANAGEMENT WORKFLOW (§5, §6)
  // -------------------------------------------------------------

  Future<bool> hasBatchNumberForMedicine({
    required int medicineId,
    required String batchNumber,
    int? excludeBatchId,
  }) async {
    final trimmed = batchNumber.trim();
    if (trimmed.isEmpty) return false;
    final normalized = trimmed.toUpperCase();

    final query = excludeBatchId != null
        ? 'SELECT id FROM batches WHERE medicine_id = ? AND id != ? AND UPPER(TRIM(batch_number)) = ? LIMIT 1;'
        : 'SELECT id FROM batches WHERE medicine_id = ? AND UPPER(TRIM(batch_number)) = ? LIMIT 1;';
    final variables = excludeBatchId != null
        ? [
            Variable.withInt(medicineId),
            Variable.withInt(excludeBatchId),
            Variable.withString(normalized),
          ]
        : [Variable.withInt(medicineId), Variable.withString(normalized)];

    final result = await customSelect(
      query,
      variables: variables,
      readsFrom: {batches},
    ).getSingleOrNull();

    return result != null;
  }

  Future<int> assignBatchToMedicine({
    required int medicineId,
    required String batchNumber,
    required DateTime expiryDate,
    required int reminderDays,
  }) async {
    final trimmedBatch = batchNumber.trim();
    if (trimmedBatch.isEmpty) {
      throw ArgumentError('Batch number cannot be empty.');
    }

    return transaction(() async {
      final normalized = trimmedBatch.toUpperCase();
      final existingBatch = await customSelect(
        'SELECT id, batch_number FROM batches WHERE medicine_id = ? AND UPPER(TRIM(batch_number)) = ? LIMIT 1;',
        variables: [
          Variable.withInt(medicineId),
          Variable.withString(normalized),
        ],
        readsFrom: {batches},
      ).getSingleOrNull();

      if (existingBatch != null) {
        throw DuplicateBatchException(
          trimmedBatch,
          medicineId,
          'This batch number already exists for this medicine.',
        );
      }

      final med = await (select(
        medicines,
      )..where((m) => m.id.equals(medicineId))).getSingleOrNull();

      final batchId = await into(batches).insert(
        BatchesCompanion.insert(
          medicineId: medicineId,
          batchNumber: trimmedBatch,
          expiryDate: expiryDate,
          reminderDays: Value(reminderDays),
          quantity: 0.0, // Batch assignment is strictly non-inventory
          batchSource: const Value('explicit'),
        ),
      );
      await logActivity(
        actionType: 'batch_assigned',
        entityType: 'batch',
        entityId: batchId,
        description:
            'Assigned batch $trimmedBatch to ${med?.name ?? "Medicine"}',
        metadata:
            '{"batchNumber":"$trimmedBatch","medicineName":"${med?.name ?? ''}","expiry":"${expiryDate.toIso8601String()}","reminderDays":$reminderDays}',
      );
      return batchId;
    });
  }

  Future<List<MedicineBatch>> getBatchesForMedicine(int medicineId) async {
    return (select(batches)
          ..where((b) => b.medicineId.equals(medicineId))
          ..orderBy([
            (b) => OrderingTerm.asc(b.expiryDate),
            (b) => OrderingTerm.desc(b.createdAt),
          ]))
        .get();
  }

  Future<void> updateAssignedBatch({
    required int batchId,
    required String batchNumber,
    required DateTime expiryDate,
    required int reminderDays,
  }) async {
    final trimmedBatch = batchNumber.trim();
    if (trimmedBatch.isEmpty) {
      throw ArgumentError('Batch number cannot be empty.');
    }

    await transaction(() async {
      final batch = await (select(
        batches,
      )..where((b) => b.id.equals(batchId))).getSingleOrNull();
      if (batch == null) return;

      final normalized = trimmedBatch.toUpperCase();
      final duplicate = await customSelect(
        'SELECT id, batch_number FROM batches WHERE medicine_id = ? AND id != ? AND UPPER(TRIM(batch_number)) = ? LIMIT 1;',
        variables: [
          Variable.withInt(batch.medicineId),
          Variable.withInt(batchId),
          Variable.withString(normalized),
        ],
        readsFrom: {batches},
      ).getSingleOrNull();

      if (duplicate != null) {
        throw DuplicateBatchException(
          trimmedBatch,
          batch.medicineId,
          'This batch number already exists for this medicine.',
        );
      }

      final med = await (select(
        medicines,
      )..where((m) => m.id.equals(batch.medicineId))).getSingleOrNull();

      await (update(batches)..where((b) => b.id.equals(batchId))).write(
        BatchesCompanion(
          batchNumber: Value(trimmedBatch),
          expiryDate: Value(expiryDate),
          reminderDays: Value(reminderDays),
        ),
      );

      // Clear cached seen reminders so status immediately recalculates
      try {
        await customStatement(
          "DELETE FROM seen_reminders WHERE reminder_key IN (?, ?);",
          ['expiringSoon_$batchId', 'expired_$batchId'],
        );
      } catch (_) {}

      await logActivity(
        actionType: 'batch_updated',
        entityType: 'batch',
        entityId: batchId,
        description:
            'Updated batch ${batchNumber.trim()} — ${med?.name ?? "Medicine"}',
        metadata:
            '{"batchNumber":"${batchNumber.trim()}","medicineName":"${med?.name ?? ''}","expiry":"${expiryDate.toIso8601String()}","reminderDays":$reminderDays}',
      );
      _notificationChangesController.add(null);
      notifyUpdates({TableUpdate.onTable(batches, kind: UpdateKind.update)});
    });
  }

  /// Safely removes unintended and synthetic batch records created by purchase bugs or automatic generators.
  Future<int> cleanupUnintendedBatches() async {
    return transaction(() async {
      final deleted = await customUpdate('''
        DELETE FROM batches 
        WHERE batch_source = 'purchase' 
           OR batch_source = 'automatic' 
           OR id IN (SELECT batch_id FROM purchase_items WHERE batch_id IS NOT NULL);
      ''');
      await customUpdate(
        'UPDATE purchase_items SET batch_id = NULL WHERE batch_id IS NOT NULL;',
      );
      _notificationChangesController.add(null);
      notifyUpdates({TableUpdate.onTable(batches, kind: UpdateKind.delete)});
      return deleted;
    });
  }

  // -------------------------------------------------------------
  // DATABASE-DRIVEN MEDICINE CATALOG PAGINATION & SEARCH (§20, §21)
  // -------------------------------------------------------------

  Future<({List<CatalogueMedicine> items, int totalCount})>
  getCatalogMedicinesPaged({
    String? query,
    String? category,
    String? subcategory,
    int limit = 100,
    int offset = 0,
  }) async {
    final cleanQuery = query?.trim().toLowerCase() ?? '';
    final hasQuery = cleanQuery.isNotEmpty;
    final hasCategory =
        category != null && category.trim().isNotEmpty && category != 'All';
    final hasSubcategory =
        subcategory != null &&
        subcategory.trim().isNotEmpty &&
        subcategory != 'All';

    final whereClauses = <String>[];
    final variables = <Variable>[];

    if (hasCategory) {
      whereClauses.add('category = ?');
      variables.add(Variable.withString(category));
    }
    if (hasSubcategory) {
      whereClauses.add('subcategory = ?');
      variables.add(Variable.withString(subcategory));
    }
    if (hasQuery) {
      whereClauses.add('(LOWER(name) LIKE ? OR LOWER(generic_name) LIKE ?)');
      final searchPattern = '%$cleanQuery%';
      variables.add(Variable.withString(searchPattern));
      variables.add(Variable.withString(searchPattern));
    }

    final whereSql = whereClauses.isNotEmpty
        ? 'WHERE ${whereClauses.join(' AND ')}'
        : '';

    // Count query
    final countRow = await executeWithLockRetry(
      () => customSelect(
        'SELECT COUNT(*) as c FROM medicine_catalog $whereSql;',
        variables: variables,
      ).getSingle(),
    );
    final totalCount = countRow.read<int>('c');

    // Priority ordering: name prefix -> name substring -> generic molecule -> alphabetically
    String orderSql;
    final queryVars = List<Variable>.from(variables);
    if (hasQuery) {
      orderSql = '''
        ORDER BY
          CASE
            WHEN LOWER(name) LIKE ? THEN 1
            WHEN LOWER(name) LIKE ? THEN 2
            WHEN LOWER(generic_name) LIKE ? THEN 3
            WHEN LOWER(generic_name) LIKE ? THEN 4
            ELSE 5
          END,
          name ASC
      ''';
      queryVars.add(Variable.withString('$cleanQuery%'));
      queryVars.add(Variable.withString('%$cleanQuery%'));
      queryVars.add(Variable.withString('$cleanQuery%'));
      queryVars.add(Variable.withString('%$cleanQuery%'));
    } else {
      orderSql = 'ORDER BY id ASC';
    }

    queryVars.add(Variable.withInt(limit));
    queryVars.add(Variable.withInt(offset));

    final rows = await executeWithLockRetry(
      () => customSelect('''
      SELECT name, generic_name, strength, dosage_form, units_per_sheet, base_unit, category, subcategory, brand, hsn_code, gst_percentage, is_prescription_required
      FROM medicine_catalog
      $whereSql
      $orderSql
      LIMIT ? OFFSET ?;
      ''', variables: queryVars).get(),
    );

    final items = rows.map((r) {
      final hsn = r.data['hsn_code'] as String?;
      final gst = (r.data['gst_percentage'] as num?)?.toDouble();
      final rx = (r.data['is_prescription_required'] as int? ?? 0) == 1;
      final rawName = r.read<String>('name');
      final rawStrength = r.read<String>('strength');
      final unifiedName = combineMedicineNameAndStrength(rawName, rawStrength);
      return CatalogueMedicine(
        name: unifiedName,
        genericName: r.read<String>('generic_name'),
        strength: '',
        dosageForm: r.read<String>('dosage_form'),
        unitsPerSheet: r.read<int>('units_per_sheet'),
        baseUnit: r.read<String>('base_unit'),
        category: r.read<String>('category'),
        subcategory: r.read<String>('subcategory'),
        brand: '',
        hsnCode: (hsn != null && hsn.isNotEmpty) ? hsn : null,
        gstPercentage: gst,
        isPrescriptionRequired: rx,
      );
    }).toList();

    return (items: items, totalCount: totalCount);
  }

  // -------------------------------------------------------------
  // BUSINESS OVERVIEW STATISTICS (§17, §18)
  // -------------------------------------------------------------

  Future<BusinessOverviewStats> getBusinessOverviewStats({
    DateTime? start,
    DateTime? end,
  }) async {
    final hasRange = start != null && end != null;
    final rangeStart = hasRange
        ? DateTime(start.year, start.month, start.day, 0, 0, 0)
        : null;
    final rangeEnd = hasRange
        ? DateTime(end.year, end.month, end.day, 23, 59, 59, 999)
        : null;

    // 1. Total Sales directly from sales table
    final salesDirectWhere = hasRange
        ? 'WHERE sale_date >= ? AND sale_date <= ?'
        : '';
    final salesVars = hasRange
        ? [Variable.withDateTime(rangeStart!), Variable.withDateTime(rangeEnd!)]
        : <Variable>[];

    final salesTotalRow = await customSelect(
      'SELECT COALESCE(SUM(grand_total), 0.0) as total_sales FROM sales $salesDirectWhere;',
      variables: salesVars,
      readsFrom: {sales},
    ).getSingle();
    final totalSales = salesTotalRow.read<double>('total_sales');

    // 2. Units Sold & COGS from sale_items + batches + medicines
    // Convert sheet-mode quantities into base units so COGS (per base unit)
    // and Units Sold are never under-counted by units_per_sheet.
    final salesJoinWhere = hasRange
        ? 'WHERE s.sale_date >= ? AND s.sale_date <= ?'
        : '';
    final itemsRow = await customSelect(
      '''
      SELECT 
        COALESCE(SUM(
          CASE
            WHEN si.unit_type = 'sheets' AND COALESCE(m.units_per_sheet, 0) > 1
            THEN si.quantity_sold * m.units_per_sheet
            ELSE si.quantity_sold
          END
        ), 0.0) as units_sold,
        COALESCE(SUM(
          (
            CASE
              WHEN si.unit_type = 'sheets' AND COALESCE(m.units_per_sheet, 0) > 1
              THEN si.quantity_sold * m.units_per_sheet
              ELSE si.quantity_sold
            END
          ) * COALESCE(si.batch_purchase_price, b.purchase_price, 0.0)
        ), 0.0) as cogs
      FROM sale_items si
      INNER JOIN sales s ON s.id = si.sale_id
      LEFT JOIN batches b ON si.batch_id = b.id
      LEFT JOIN medicines m ON si.medicine_id = m.id
      $salesJoinWhere
      ''',
      variables: salesVars,
      readsFrom: {sales, saleItems, batches, medicines},
    ).getSingle();

    final unitsSold = itemsRow.read<double>('units_sold');
    final cogs = itemsRow.read<double>('cogs');

    // 3. Total Purchases directly from purchases table
    final purchasesDirectWhere = hasRange
        ? 'WHERE purchase_date >= ? AND purchase_date <= ?'
        : '';
    final purchasesVars = hasRange
        ? [Variable.withDateTime(rangeStart!), Variable.withDateTime(rangeEnd!)]
        : <Variable>[];

    final purchaseTotalRow = await customSelect(
      'SELECT COALESCE(SUM(total_amount), 0.0) as total_purchase FROM purchases $purchasesDirectWhere;',
      variables: purchasesVars,
      readsFrom: {purchases},
    ).getSingle();
    final totalPurchase = purchaseTotalRow.read<double>('total_purchase');

    // 4. Units Purchased from purchase_items
    final purchasesJoinWhere = hasRange
        ? 'WHERE p.purchase_date >= ? AND p.purchase_date <= ?'
        : '';
    final purchaseItemsRow = await customSelect(
      '''
      SELECT COALESCE(SUM(pi.quantity), 0.0) as units_purchased
      FROM purchase_items pi
      INNER JOIN purchases p ON p.id = pi.purchase_id
      $purchasesJoinWhere
      ''',
      variables: purchasesVars,
      readsFrom: {purchases, purchaseItems},
    ).getSingle();

    final unitsPurchased = purchaseItemsRow.read<double>('units_purchased');

    final netProfit = totalSales - cogs;

    return BusinessOverviewStats(
      medicinesSold: unitsSold,
      medicinesPurchased: unitsPurchased,
      totalPurchaseAmount: totalPurchase,
      totalSalesAmount: totalSales,
      costOfGoodsSold: cogs,
      netProfit: netProfit,
    );
  }

  Stream<BusinessOverviewStats> watchBusinessOverviewStats({
    DateTime? start,
    DateTime? end,
  }) async* {
    yield await getBusinessOverviewStats(start: start, end: end);
    await for (final _ in tableUpdates(
      TableUpdateQuery.onAllTables([
        sales,
        saleItems,
        batches,
        purchases,
        purchaseItems,
      ]),
    )) {
      yield await getBusinessOverviewStats(start: start, end: end);
    }
  }

  Future<List<BusinessOverviewChartPoint>> getBusinessOverviewChartData({
    required String metricKey, // 'medicines_purchased', 'medicines_sold', 'purchase_cost', 'sales_revenue', 'cost_of_medicines_sold', 'total_profit'
    required String interval, // 'daily', 'weekly', 'monthly'
    DateTime? start,
    DateTime? end,
  }) async {
    final now = DateTime.now();
    DateTime effectiveStart;
    DateTime effectiveEnd;

    if (start != null && end != null) {
      effectiveStart = DateTime(start.year, start.month, start.day, 0, 0, 0);
      effectiveEnd = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
    } else {
      effectiveEnd = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
      if (interval == 'daily') {
        effectiveStart = DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(const Duration(days: 13));
      } else if (interval == 'weekly') {
        effectiveStart = DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(const Duration(days: 55));
      } else {
        effectiveStart = DateTime(now.year, now.month - 5, 1);
      }
    }

    // Build timeline buckets
    final List<
      ({
        DateTime bucketStart,
        DateTime bucketEnd,
        String label,
        String fullLabel,
      })
    >
    buckets = [];

    if (interval == 'daily') {
      var cur = DateTime(
        effectiveStart.year,
        effectiveStart.month,
        effectiveStart.day,
      );
      final stop = DateTime(
        effectiveEnd.year,
        effectiveEnd.month,
        effectiveEnd.day,
      );
      while (!cur.isAfter(stop)) {
        final bEnd = DateTime(cur.year, cur.month, cur.day, 23, 59, 59, 999);
        buckets.add((
          bucketStart: cur,
          bucketEnd: bEnd,
          label: DateFormat('d MMM').format(cur),
          fullLabel: DateFormat('EEEE, d MMM yyyy').format(cur),
        ));
        cur = cur.add(const Duration(days: 1));
      }
    } else if (interval == 'weekly') {
      var cur = DateTime(
        effectiveStart.year,
        effectiveStart.month,
        effectiveStart.day,
      );
      final stop = DateTime(
        effectiveEnd.year,
        effectiveEnd.month,
        effectiveEnd.day,
      );
      int wIndex = 1;
      while (!cur.isAfter(stop)) {
        var wEnd = cur.add(
          const Duration(days: 6, hours: 23, minutes: 59, seconds: 59),
        );
        if (wEnd.isAfter(effectiveEnd)) {
          wEnd = effectiveEnd;
        }
        buckets.add((
          bucketStart: cur,
          bucketEnd: wEnd,
          label: 'W$wIndex (${DateFormat('d MMM').format(cur)})',
          fullLabel:
              '${DateFormat('d MMM').format(cur)} - ${DateFormat('d MMM yyyy').format(wEnd)}',
        ));
        wIndex++;
        cur = cur.add(const Duration(days: 7));
      }
    } else {
      var cur = DateTime(effectiveStart.year, effectiveStart.month, 1);
      final stop = DateTime(effectiveEnd.year, effectiveEnd.month, 1);
      while (!cur.isAfter(stop)) {
        final nextMonth = DateTime(cur.year, cur.month + 1, 1);
        final bEnd = nextMonth.subtract(const Duration(milliseconds: 1));
        buckets.add((
          bucketStart: cur,
          bucketEnd: bEnd,
          label: DateFormat('MMM yy').format(cur),
          fullLabel: DateFormat('MMMM yyyy').format(cur),
        ));
        cur = nextMonth;
      }
    }

    final isSalesMetric =
        metricKey == 'medicines_sold' ||
        metricKey == 'sales_revenue' ||
        metricKey == 'cost_of_medicines_sold' ||
        metricKey == 'total_profit';

    final points = <BusinessOverviewChartPoint>[];

    if (isSalesMetric) {
      final rows = await customSelect(
        '''
        SELECT 
          s.id as sale_id,
          s.sale_date,
          s.grand_total,
          COALESCE(s.overall_discount_percent, 0.0) as overall_discount_percent,
          CASE
            WHEN si.unit_type = 'sheets' AND COALESCE(m.units_per_sheet, 0) > 1
            THEN si.quantity_sold * m.units_per_sheet
            ELSE si.quantity_sold
          END as base_units_sold,
          si.total,
          COALESCE(si.batch_purchase_price, b.purchase_price, 0.0) as batch_cost
        FROM sale_items si
        INNER JOIN sales s ON s.id = si.sale_id
        LEFT JOIN batches b ON si.batch_id = b.id
        LEFT JOIN medicines m ON si.medicine_id = m.id
        WHERE s.sale_date >= ? AND s.sale_date <= ?
        ORDER BY s.sale_date ASC;
        ''',
        variables: [
          Variable.withDateTime(effectiveStart),
          Variable.withDateTime(effectiveEnd),
        ],
        readsFrom: {sales, saleItems, batches, medicines},
      ).get();

      for (final b in buckets) {
        double val = 0.0;
        for (final r in rows) {
          final sDate = r.read<DateTime>('sale_date');
          if (sDate.isBefore(b.bucketStart) || sDate.isAfter(b.bucketEnd)) {
            continue;
          }
          final qtySold = r.read<double>('base_units_sold');
          final itemTotal = r.read<double>('total');
          final batchCost = r.read<double>('batch_cost');
          final overallDisc = r.read<double>('overall_discount_percent');
          final effectiveItemRevenue =
              itemTotal * (1.0 - (overallDisc.clamp(0.0, 100.0) / 100.0));

          if (metricKey == 'medicines_sold') {
            val += qtySold;
          } else if (metricKey == 'cost_of_medicines_sold') {
            val += (qtySold * batchCost);
          } else if (metricKey == 'total_profit') {
            val += (effectiveItemRevenue - (qtySold * batchCost));
          } else if (metricKey == 'sales_revenue') {
            val += effectiveItemRevenue;
          }
        }
        points.add(
          BusinessOverviewChartPoint(
            label: b.label,
            fullDateLabel: b.fullLabel,
            value: metricKey == 'total_profit' ? val : math.max(0.0, val),
            date: b.bucketStart,
          ),
        );
      }
    } else {
      final rows = await customSelect(
        '''
        SELECT 
          p.id as purchase_id,
          p.purchase_date,
          p.total_amount,
          COALESCE(pi.quantity, 0.0) as item_qty
        FROM purchases p
        LEFT JOIN purchase_items pi ON p.id = pi.purchase_id
        WHERE p.purchase_date >= ? AND p.purchase_date <= ?
        ORDER BY p.purchase_date ASC;
        ''',
        variables: [
          Variable.withDateTime(effectiveStart),
          Variable.withDateTime(effectiveEnd),
        ],
        readsFrom: {purchases, purchaseItems},
      ).get();

      for (final b in buckets) {
        double val = 0.0;
        final seenPurchases = <int>{};
        for (final r in rows) {
          final pDate = r.read<DateTime>('purchase_date');
          if (pDate.isBefore(b.bucketStart) || pDate.isAfter(b.bucketEnd)) {
            continue;
          }
          final pId = r.read<int>('purchase_id');
          final itemQty = r.read<double>('item_qty');
          final totalAmt = r.read<double>('total_amount');

          if (metricKey == 'medicines_purchased') {
            val += itemQty;
          } else if (metricKey == 'purchase_cost') {
            if (!seenPurchases.contains(pId)) {
              seenPurchases.add(pId);
              val += totalAmt;
            }
          }
        }
        points.add(
          BusinessOverviewChartPoint(
            label: b.label,
            fullDateLabel: b.fullLabel,
            value: math.max(0.0, val),
            date: b.bucketStart,
          ),
        );
      }
    }

    return points;
  }

  // -------------------------------------------------------------
  // STORE SETTINGS
  // -------------------------------------------------------------

  Future<StoreSetting> getSettings() async {
    final s = await (select(
      storeSettings,
    )..where((s) => s.id.equals(1))).getSingleOrNull();
    if (s != null) {
      final isPlaceholderStore = s.storeName == 'Apex Care Pharmacy';
      final isPlaceholderOwner =
          s.ownerName == 'Dr. Rajesh Sharma' ||
          s.ownerName == 'Dr. Rajesh Sharma, MD';
      final isPlaceholderGst = s.gstNumber == '36AAAAA0000A1Z5';
      final isPlaceholderEmail = s.email == 'contact@pharmapro.com';
      final isPlaceholderPhone = s.phone == '+91 98765 43210';
      final isPlaceholderAddress =
          s.address == 'Shop #4, Metro Healthcare Complex, Central Road';

      if (isPlaceholderStore ||
          isPlaceholderOwner ||
          isPlaceholderGst ||
          isPlaceholderEmail ||
          isPlaceholderPhone ||
          isPlaceholderAddress) {
        final newStoreName =
            isPlaceholderStore ? 'Pharma Pro Plus' : s.storeName;
        final newOwnerName = isPlaceholderOwner ? '' : s.ownerName;
        final newGstNumber = isPlaceholderGst ? '' : s.gstNumber;
        final newEmail = isPlaceholderEmail ? '' : s.email;
        final newPhone = isPlaceholderPhone ? '' : s.phone;
        final newAddress = isPlaceholderAddress ? '' : s.address;

        await (update(storeSettings)..where((s) => s.id.equals(1))).write(
          StoreSettingsCompanion(
            storeName: Value(newStoreName),
            ownerName: Value(newOwnerName),
            gstNumber: Value(newGstNumber),
            email: Value(newEmail),
            phone: Value(newPhone),
            address: Value(newAddress),
          ),
        );
        return (select(
          storeSettings,
        )..where((s) => s.id.equals(1))).getSingle();
      }
      return s;
    }
    await into(storeSettings).insert(
      const StoreSettingsCompanion(
        id: Value(1),
        storeName: Value('Pharma Pro Plus'),
        ownerName: Value(''),
        phone: Value(''),
        email: Value(''),
        address: Value(''),
        gstNumber: Value(''),
        autoBackupEnabled: Value(true),
        autoBackupIntervalHours: Value(-5),
      ),
    );
    return (select(storeSettings)..where((s) => s.id.equals(1))).getSingle();
  }

  Stream<StoreSetting> watchSettings() {
    return (select(storeSettings)..where((s) => s.id.equals(1)))
        .watchSingleOrNull()
        .asyncMap((setting) async {
          if (setting != null) return setting;
          return await getSettings();
        });
  }

  Future<void> updateSettings(StoreSettingsCompanion companion) async {
    var sanitized = companion;
    if (companion.defaultTaxRate.present) {
      sanitized = sanitized.copyWith(
        defaultTaxRate: Value(companion.defaultTaxRate.value.clamp(0.0, 100.0)),
      );
    }
    if (companion.defaultDiscountRate.present) {
      sanitized = sanitized.copyWith(
        defaultDiscountRate: Value(
          companion.defaultDiscountRate.value.clamp(0.0, 100.0),
        ),
      );
    }
    final exists = await (select(
      storeSettings,
    )..where((s) => s.id.equals(1))).getSingleOrNull();
    if (exists != null) {
      await (update(
        storeSettings,
      )..where((s) => s.id.equals(1))).write(sanitized);
    } else {
      await into(storeSettings).insert(
        sanitized.copyWith(id: const Value(1)),
        mode: InsertMode.insertOrIgnore,
      );
      await (update(
        storeSettings,
      )..where((s) => s.id.equals(1))).write(sanitized);
    }
  }

  // -------------------------------------------------------------
  // STANDALONE EXPIRY RECORDS (§15 - §26)
  // -------------------------------------------------------------

  Future<int> addStandaloneExpiryRecord({
    required String medicineName,
    required String batchNumber,
    required DateTime expiryDate,
    int reminderDays = 30,
    String? notes,
  }) async {
    final now = DateTime.now();
    final id = await into(standaloneExpiryRecords).insert(
      StandaloneExpiryRecordsCompanion(
        medicineName: Value(medicineName.trim()),
        batchNumber: Value(batchNumber.trim()),
        expiryDate: Value(expiryDate),
        reminderDays: Value(reminderDays),
        notes: Value(notes?.trim()),
        createdAt: Value(now),
        updatedAt: Value(now),
      ),
    );
    _notificationChangesController.add(null);
    return id;
  }

  Future<bool> updateStandaloneExpiryRecord(
    int id, {
    required String medicineName,
    required String batchNumber,
    required DateTime expiryDate,
    int reminderDays = 30,
    String? notes,
  }) async {
    final existing = await (select(
      standaloneExpiryRecords,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    final rows =
        await (update(
          standaloneExpiryRecords,
        )..where((t) => t.id.equals(id))).write(
          StandaloneExpiryRecordsCompanion(
            medicineName: Value(medicineName.trim()),
            batchNumber: Value(batchNumber.trim()),
            expiryDate: Value(expiryDate),
            reminderDays: Value(reminderDays),
            notes: Value(notes?.trim()),
            updatedAt: Value(DateTime.now()),
          ),
        );
    if (rows > 0 &&
        (existing == null ||
            existing.expiryDate != expiryDate ||
            existing.reminderDays != reminderDays)) {
      try {
        await customStatement(
          'DELETE FROM seen_reminders WHERE reminder_key IN (?, ?);',
          ['expiringSoon_standalone_$id', 'expired_standalone_$id'],
        );
      } catch (_) {}
    }
    if (!_notificationChangesController.isClosed) {
      _notificationChangesController.add(null);
    }
    return rows > 0;
  }

  Future<int> deleteStandaloneExpiryRecord(int id) async {
    final count = await (delete(
      standaloneExpiryRecords,
    )..where((t) => t.id.equals(id))).go();
    _notificationChangesController.add(null);
    return count;
  }

  Future<List<StandaloneExpiryRecord>> getAllStandaloneExpiryRecords() async {
    return (select(
      standaloneExpiryRecords,
    )..orderBy([(t) => OrderingTerm.asc(t.expiryDate)])).get();
  }

  Stream<List<StandaloneExpiryRecord>> watchAllStandaloneExpiryRecords() {
    return (select(
      standaloneExpiryRecords,
    )..orderBy([(t) => OrderingTerm.asc(t.expiryDate)])).watch();
  }

  Future<List<StandaloneExpiryRecord>> searchStandaloneExpiryRecords(
    String query,
  ) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return getAllStandaloneExpiryRecords();
    return (select(standaloneExpiryRecords)
          ..where(
            (t) =>
                t.medicineName.lower().contains(q) |
                t.batchNumber.lower().contains(q),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.expiryDate)]))
        .get();
  }

  // -------------------------------------------------------------
  // BATCH BULK MANAGEMENT & DATA INTEGRITY (§18, §19, §20, §21, §22)
  // -------------------------------------------------------------

  Future<int> getEligibleBatchesAndTrackersCount() async {
    // 1. Standalone expiry records count
    final standaloneCountRow = await customSelect(
      'SELECT COUNT(*) as c FROM standalone_expiry_records;',
    ).getSingle();
    final standaloneCount = standaloneCountRow.read<int>('c');

    // 2. Explicit batches that are non-inventory (quantity <= 0) and unreferenced by sales or purchases
    final batchRows =
        await (select(batches).join([
              innerJoin(medicines, medicines.id.equalsExp(batches.medicineId)),
            ])..where(
              medicines.isDeleted.equals(false) &
                  batches.batchSource.equals('explicit'),
            ))
            .get();

    final purchaseBatchIds = (await customSelect(
      'SELECT DISTINCT batch_id FROM purchase_items WHERE batch_id IS NOT NULL;',
    ).get()).map((r) => r.read<int>('batch_id')).toSet();
    final saleBatchIds = (await customSelect(
      'SELECT DISTINCT batch_id FROM sale_items WHERE batch_id IS NOT NULL;',
    ).get()).map((r) => r.read<int>('batch_id')).toSet();

    int eligibleBatchesCount = 0;
    for (final row in batchRows) {
      final b = row.readTable(batches);
      if (b.batchNumber.startsWith('BAT-') &&
          b.batchNumber.length > 16 &&
          int.tryParse(b.batchNumber.substring(4, 16)) != null) {
        continue;
      }
      if (b.quantity > 0) continue; // Stock-bearing batches preserved
      if (purchaseBatchIds.contains(b.id) || saleBatchIds.contains(b.id)) {
        continue; // Referenced batches preserved
      }
      eligibleBatchesCount++;
    }

    return standaloneCount + eligibleBatchesCount;
  }

  Future<int> deleteEligibleBatchesAndTrackers() async {
    return await transaction(() async {
      // 1. Delete standalone expiry records
      final standaloneCount = await delete(standaloneExpiryRecords).go();

      // 2. Find and delete eligible explicit non-inventory batches
      final batchRows =
          await (select(batches).join([
                innerJoin(
                  medicines,
                  medicines.id.equalsExp(batches.medicineId),
                ),
              ])..where(
                medicines.isDeleted.equals(false) &
                    batches.batchSource.equals('explicit'),
              ))
              .get();

      final purchaseBatchIds = (await customSelect(
        'SELECT DISTINCT batch_id FROM purchase_items WHERE batch_id IS NOT NULL;',
      ).get()).map((r) => r.read<int>('batch_id')).toSet();
      final saleBatchIds = (await customSelect(
        'SELECT DISTINCT batch_id FROM sale_items WHERE batch_id IS NOT NULL;',
      ).get()).map((r) => r.read<int>('batch_id')).toSet();

      final eligibleBatchIds = <int>[];
      for (final row in batchRows) {
        final b = row.readTable(batches);
        if (b.batchNumber.startsWith('BAT-') &&
            b.batchNumber.length > 16 &&
            int.tryParse(b.batchNumber.substring(4, 16)) != null) {
          continue;
        }
        if (b.quantity > 0) continue;
        if (purchaseBatchIds.contains(b.id) || saleBatchIds.contains(b.id)) {
          continue;
        }
        eligibleBatchIds.add(b.id);
      }

      int deletedBatchesCount = 0;
      if (eligibleBatchIds.isNotEmpty) {
        for (final bId in eligibleBatchIds) {
          await (delete(batches)..where((b) => b.id.equals(bId))).go();
          try {
            await customStatement(
              "DELETE FROM seen_reminders WHERE reminder_key IN (?, ?);",
              ['expiringSoon_$bId', 'expired_$bId'],
            );
          } catch (_) {}
          deletedBatchesCount++;
        }
      }

      await logActivity(
        actionType: 'bulk_batch_delete',
        entityType: 'batch',
        entityId: 0,
        description:
            'Bulk deleted $deletedBatchesCount batch records and $standaloneCount expiry tracking records',
      );

      _notificationChangesController.add(null);
      notifyUpdates({
        TableUpdate.onTable(batches, kind: UpdateKind.delete),
        TableUpdate.onTable(standaloneExpiryRecords, kind: UpdateKind.delete),
      });

      return standaloneCount + deletedBatchesCount;
    });
  }

  // -------------------------------------------------------------
  // GENERAL MED PROFILE SEEDING (§7, §8, §9, §10)
  // -------------------------------------------------------------

  Future<int> seedGeneralMedProfiles() async {
    // 1. Group authoritative default catalogue items to distinct combined names
    final distinctMap = <String, CatalogueMedicine>{};
    for (final med in kDefaultMedicineStorageCatalogue) {
      final combinedName = combineMedicineNameAndStrength(
        med.name,
        med.strength,
      );
      final key = combinedName.toLowerCase();
      if (!distinctMap.containsKey(key)) {
        distinctMap[key] = med;
      }
    }

    // 2. Query existing profiles in medicines table
    final existingRows = await customSelect(
      "SELECT LOWER(TRIM(name)) as n FROM medicines WHERE is_deleted = 0;",
    ).get();
    final existingKeys = <String>{};
    for (final r in existingRows) {
      existingKeys.add(r.read<String>('n'));
    }

    final companions = <MedicinesCompanion>[];
    for (final entry in distinctMap.entries) {
      final key = entry.key;
      if (existingKeys.contains(key)) continue;

      final med = entry.value;
      final combinedName = combineMedicineNameAndStrength(
        med.name,
        med.strength,
      );
      final dosageLower = med.dosageForm.toLowerCase();
      final isSheet =
          dosageLower.contains('tab') ||
          dosageLower.contains('cap') ||
          dosageLower.contains('sheet');
      final soldAs = isSheet ? 'sheets' : 'units';
      final unitsPerSheet = isSheet ? 0 : 1;

      companions.add(
        MedicinesCompanion.insert(
          name: combinedName,
          strength: '',
          company: 'General Med',
          placement: '-',
          soldAs: soldAs,
          unitsPerSheet: Value(unitsPerSheet),
          sellingPrice: 0.0,
          minStockThreshold: med.defaultMinStockThreshold,
          inventoryQuantity: const Value(0.0),
          hasEverBeenStocked: const Value(false),
        ),
      );
    }

    if (companions.isNotEmpty) {
      await batch((b) {
        b.insertAll(medicines, companions, mode: InsertMode.insertOrIgnore);
      });
      notifyUpdates({TableUpdate.onTable(medicines, kind: UpdateKind.insert)});
    }

    await setKeyValue('general_med_catalogue_version', 'v4_name_only');
    await setKeyValue('intelligent_thresholds_applied', 'v2');
    return companions.length;
  }

  /// Safely and idempotently updates untouched preloaded default catalogue profiles
  /// from legacy 10.0 or v1 thresholds to sensible medicine-specific intelligent defaults.
  /// Strictly preserves customized thresholds, operational medicines, batches, and stock.
  Future<int> applyIntelligentThresholdsToUntouchedProfiles() async {
    final distinctMap = <String, CatalogueMedicine>{};
    for (final med in kDefaultMedicineStorageCatalogue) {
      final key =
          '${med.name.trim().toLowerCase()}|${med.strength.trim().toLowerCase()}';
      if (!distinctMap.containsKey(key)) {
        distinctMap[key] = med;
      }
      final strippedName = med.name
          .replaceAll(RegExp(r'\s+Syrup$', caseSensitive: false), '')
          .trim()
          .toLowerCase();
      final strippedKey = '$strippedName|${med.strength.trim().toLowerCase()}';
      if (!distinctMap.containsKey(strippedKey)) {
        distinctMap[strippedKey] = med;
      }
    }

    // Query untouched default profiles
    final rows = await customSelect('''
      SELECT id, LOWER(TRIM(name)) as n, LOWER(TRIM(strength)) as s, min_stock_threshold
      FROM medicines
      WHERE LOWER(TRIM(company)) = 'general med'
        AND is_deleted = 0
        AND inventory_quantity <= 0
        AND has_ever_been_stocked = 0
        AND placement = '-'
        AND selling_price = 0.0
        AND id NOT IN (SELECT DISTINCT medicine_id FROM batches)
        AND id NOT IN (SELECT DISTINCT medicine_id FROM purchase_items)
        AND id NOT IN (SELECT DISTINCT medicine_id FROM sale_items);
    ''').get();

    int updatedCount = 0;
    await transaction(() async {
      for (final r in rows) {
        final id = r.read<int>('id');
        final currentThreshold = r.read<double>('min_stock_threshold');
        final key = '${r.read<String>('n')}|${r.read<String>('s')}';
        final catMed = distinctMap[key];
        if (catMed != null) {
          final newThreshold = catMed.defaultMinStockThreshold;
          // An untouched profile has either the legacy default 10.0
          // or one of the v1 system-assigned default values (50.0, 40.0, 30.0, 15.0, 10.0, 5.0).
          // If the pharmacy owner explicitly customized the threshold to any other value,
          // (or if it already matches newThreshold), do NOT overwrite it!
          final isUntouchedProfile =
              (currentThreshold == 10.0) ||
              (currentThreshold == 50.0 ||
                  currentThreshold == 40.0 ||
                  currentThreshold == 30.0 ||
                  currentThreshold == 15.0 ||
                  currentThreshold == 10.0 ||
                  currentThreshold == 8.0 ||
                  currentThreshold == 6.0 ||
                  currentThreshold == 5.0 ||
                  currentThreshold == 4.0);

          if (isUntouchedProfile && newThreshold != currentThreshold) {
            await customUpdate(
              'UPDATE medicines SET min_stock_threshold = ? WHERE id = ?;',
              variables: [Variable<double>(newThreshold), Variable<int>(id)],
              updates: {medicines},
            );
            updatedCount++;
          }
        }
      }
      await setKeyValue('intelligent_thresholds_applied', 'v2');
    });

    if (updatedCount > 0) {
      notifyUpdates({TableUpdate.onTable(medicines, kind: UpdateKind.update)});
    }
    return updatedCount;
  }

  Future<int> applySyrupNameCorrections() async {
    // Confirmed syrup formulations from catalogue where dosageForm == 'Syrup'
    final confirmedSyrupSignatures = <String, String>{
      'paracetamol|125 mg / 5ml': 'Paracetamol Syrup',
      'paracetamol|250 mg / 5ml': 'Paracetamol Syrup',
      'paracetamol|120 mg / 5ml': 'Paracetamol Syrup',
      'amoxicillin|125 mg / 5ml': 'Amoxicillin Syrup',
      'amoxicillin + clavulanic acid|200 mg + 28.5 mg / 5ml':
          'Amoxicillin + Clavulanic Acid Syrup',
      'amoxicillin + clavulanic acid|400 mg + 57 mg / 5ml':
          'Amoxicillin + Clavulanic Acid Syrup',
      'cefixime|50 mg / 5ml': 'Cefixime Syrup',
      'cefpodoxime proxetil|50 mg / 5ml': 'Cefpodoxime Proxetil Syrup',
      'ondansetron|2 mg / 5ml': 'Ondansetron Syrup',
      'lactulose|10 g / 15ml': 'Lactulose Syrup',
      'sodium picosulfate|5 mg / 5ml': 'Sodium Picosulfate Syrup',
      'fungal diastase + pepsin|enzyme liquid':
          'Fungal Diastase + Pepsin Syrup',
      'cetirizine hydrochloride|5 mg / 5ml': 'Cetirizine Hydrochloride Syrup',
      'levocetirizine dihydrochloride|2.5 mg / 5ml':
          'Levocetirizine Dihydrochloride Syrup',
      'levocetirizine + montelukast|2.5 mg + 4 mg / 5ml':
          'Levocetirizine + Montelukast Syrup',
      'dextromethorphan + chlorpheniramine + phenylephrine|10 mg + 2 mg + 5 mg / 5ml':
          'Dextromethorphan + Chlorpheniramine + Phenylephrine Syrup',
      'terbutaline + bromhexine + guaiphenesin + menthol|1.25 mg + 4 mg + 50 mg + 2.5 mg / 5ml':
          'Terbutaline + Bromhexine + Guaiphenesin + Menthol Syrup',
      'levosalbutamol + ambroxol + guaiphenesin|1 mg + 30 mg + 50 mg / 5ml':
          'Levosalbutamol + Ambroxol + Guaiphenesin Syrup',
      'ambroxol + guaiphenesin + terbutaline|15 mg + 50 mg + 1.25 mg / 5ml':
          'Ambroxol + Guaiphenesin + Terbutaline Syrup',
      'chlorpheniramine + dextromethorphan|4 mg + 10 mg / 5ml':
          'Chlorpheniramine + Dextromethorphan Syrup',
      'ferrous ascorbate + folic acid|30 mg + 0.5 mg / 5ml':
          'Ferrous Ascorbate + Folic Acid Syrup',
      'sodium feredetate + folic acid + vitamin b12|iron tonic':
          'Sodium Feredetate + Folic Acid + Vitamin B12 Syrup',
      'potassium magnesium citrate + d-mannose|standard syrup':
          'Potassium Magnesium Citrate + D-Mannose Syrup',
      'paracetamol + promethazine|125 mg + 5 mg / 5ml':
          'Paracetamol + Promethazine Syrup',
      'zinc gluconate|20 mg / 5ml': 'Zinc Gluconate Syrup',
      'digestive enzyme|standard formulation': 'Digestive Enzyme Syrup',
      'levocetirizine|2.5 mg / 5ml': 'Levocetirizine Syrup',
      'cetirizine|5 mg / 5ml': 'Cetirizine Syrup',
      'dextromethorphan + cpm + phenylephrine|standard ratio':
          'Dextromethorphan + CPM + Phenylephrine Syrup',
      'dextromethorphan + chlorpheniramine|10 mg + 2 mg / 5ml':
          'Dextromethorphan + Chlorpheniramine Syrup',
      'ambroxol + guaiphenesin + terbutaline|standard ratio':
          'Ambroxol + Guaiphenesin + Terbutaline Syrup',
      'levosalbutamol + ambroxol + guaiphenesin|standard ratio':
          'Levosalbutamol + Ambroxol + Guaiphenesin Syrup',
      'bromhexine hydrochloride|4 mg / 5ml': 'Bromhexine Hydrochloride Syrup',
      'multivitamin tonic|standard strength': 'Multivitamin Tonic Syrup',
      'ferrous ascorbate + folic acid|30 mg + 550 mcg / 5ml':
          'Ferrous Ascorbate + Folic Acid Syrup',
    };

    // Also populate dynamically from kDefaultMedicineStorageCatalogue
    for (final catMed in kDefaultMedicineStorageCatalogue) {
      if (catMed.dosageForm.trim().toLowerCase() == 'syrup') {
        final baseName = catMed.name
            .replaceAll(RegExp(r'\s+Syrup$', caseSensitive: false), '')
            .trim()
            .toLowerCase();
        final sig = '$baseName|${catMed.strength.trim().toLowerCase()}';
        final properName =
            catMed.name.contains(RegExp(r'\bsyrup\b', caseSensitive: false))
            ? catMed.name
            : '${catMed.name.trim()} Syrup';
        confirmedSyrupSignatures.putIfAbsent(sig, () => properName);
      }
    }

    int updatedCount = 0;
    await transaction(() async {
      final allMeds = await select(medicines).get();
      for (final med in allMeds) {
        if (med.isDeleted) continue;
        // If already clearly includes "syrup", leave unchanged
        if (RegExp(r'\bsyrup\b', caseSensitive: false).hasMatch(med.name)) {
          continue;
        }

        final nameLower = med.name.trim().toLowerCase();
        final sig = '$nameLower|${med.strength.trim().toLowerCase()}';
        final targetName = confirmedSyrupSignatures[sig];
        if (targetName != null && targetName != med.name) {
          // Check for collision under application unique identity {name, strength, company}
          final collision =
              await (select(medicines)..where(
                    (m) =>
                        m.id.isNotValue(med.id) &
                        m.name.equals(targetName) &
                        m.strength.equals(med.strength) &
                        m.company.equals(med.company) &
                        m.isDeleted.equals(false),
                  ))
                  .getSingleOrNull();

          if (collision != null) {
            // Collision detected! Preserve original records and do not overwrite.
            continue;
          }

          // Safely update name preserving id, foreign keys, stock, batches, transactions
          await (update(medicines)..where((m) => m.id.equals(med.id))).write(
            MedicinesCompanion(
              name: Value(targetName),
              updatedAt: Value(DateTime.now()),
            ),
          );
          updatedCount++;
        }
      }
      await setKeyValue('syrup_names_corrected_v1', 'true');
    });

    if (updatedCount > 0) {
      notifyUpdates({TableUpdate.onTable(medicines, kind: UpdateKind.update)});
    }
    return updatedCount;
  }

  Future<bool> ensureGeneralMedProfilesSeeded() async {
    final version = await getKeyValue('general_med_catalogue_version');
    bool seededNew = false;
    if (version == 'v4_name_only') {
      final countRow = await customSelect(
        "SELECT COUNT(*) as c FROM medicines WHERE is_deleted = 0;",
      ).getSingle();
      if (countRow.read<int>('c') < 800) {
        await seedGeneralMedProfiles();
        seededNew = true;
      }
    } else {
      await seedGeneralMedProfiles();
      seededNew = true;
    }

    final thresholdsApplied = await getKeyValue(
      'intelligent_thresholds_applied',
    );
    if (thresholdsApplied != 'v2') {
      await applyIntelligentThresholdsToUntouchedProfiles();
    }

    final syrupNamesCorrected = await getKeyValue('syrup_names_corrected_v1');
    if (syrupNamesCorrected != 'true') {
      await applySyrupNameCorrections();
    }

    return seededNew;
  }

  static bool isLicensingKey(String key) {
    final lower = key.toLowerCase();
    if (lower.startsWith('app_activation_') ||
        lower.startsWith('app_customer_') ||
        lower.startsWith('app_installation_') ||
        lower.startsWith('app_request_') ||
        lower.startsWith('pharmapro_sec_')) {
      return true;
    }
    if (lower.contains('subscription') ||
        lower.contains('entitlement') ||
        lower.contains('license') ||
        lower.contains('checkpoint') ||
        lower.contains('trial') ||
        lower.contains('renewal') ||
        lower.contains('activation') ||
        lower.contains('activated') ||
        lower.contains('activate') ||
        lower.contains('activationcode')) {
      return true;
    }
    return false;
  }

  // -------------------------------------------------------------
  // BACKUP & RESTORE (§30 & §31)
  // -------------------------------------------------------------

  Future<Map<String, dynamic>> exportBackupPayload() async {
    final meds = await select(medicines).get();
    final batchList = await select(batches).get();
    final standaloneList = await getAllStandaloneExpiryRecords();
    final suppList = await select(suppliers).get();
    final purchList = await select(purchases).get();
    final purchItemList = await select(purchaseItems).get();
    final saleList = await select(sales).get();
    final saleItemList = await select(saleItems).get();
    final patientList = await select(patients).get();
    final docList = await select(doctors).get();
    final supplierPaymentList = await select(supplierPayments).get();
    final activityRows = await customSelect(
      'SELECT * FROM recent_activities ORDER BY id ASC;',
    ).get();
    final settings = await getSettings();
    final kvRows = await customSelect(
      'SELECT key, value FROM app_kv_store ORDER BY key ASC;',
    ).get();
    final appKvStore = <String, String>{};
    final medicinePriceDisplayModes = <String, String>{};
    for (final r in kvRows) {
      final k = r.read<String>('key');
      final v = r.read<String>('value');
      if (!isLicensingKey(k)) {
        appKvStore[k] = v;
        if (k.startsWith('med_price_display_')) {
          medicinePriceDisplayModes[k] = v;
        }
      }
    }

    var seenRemindersTable = <Map<String, dynamic>>[];
    try {
      final seenRows = await customSelect(
        'SELECT reminder_key, category, seen_at FROM seen_reminders ORDER BY reminder_key ASC;',
      ).get();
      seenRemindersTable = seenRows
          .map(
            (r) => {
              'reminderKey': r.read<String>('reminder_key'),
              'category': r.read<String>('category'),
              'seenAt': r.read<String>('seen_at'),
            },
          )
          .toList();
    } catch (_) {}

    return {
      'schemaVersion': 1,
      'app': 'PharmaPro',
      'exportedAt': DateTime.now().toIso8601String(),
      'storeSettings': {
        'storeName': settings.storeName,
        'ownerName': settings.ownerName,
        'phone': settings.phone,
        'email': settings.email,
        'address': settings.address,
        'gstNumber': settings.gstNumber,
        'drugLicenseNumber': settings.drugLicenseNumber,
        'defaultTaxRate': settings.defaultTaxRate,
        'defaultDiscountRate': settings.defaultDiscountRate,
        'minAmountForDefaultTax': settings.minAmountForDefaultTax,
        'minAmountForDefaultDiscount': settings.minAmountForDefaultDiscount,
        'autoBackupEnabled': settings.autoBackupEnabled,
        'autoBackupIntervalHours': settings.autoBackupIntervalHours,
        'lastBackupTime': settings.lastBackupTime?.toIso8601String(),
      },
      'appKvStore': appKvStore,
      'ownerSignatureConfig': {
        'pngBase64': appKvStore[ownerSignatureKvKey],
      },
      'medicinePriceDisplayModes': medicinePriceDisplayModes,
      'uiPreferences': {
        'openSellMedicineDirectly':
            appKvStore['open_sell_medicine_directly'] == 'true',
      },
      'securityConfig': {
        'passwordEnabled': appKvStore['auth_password_enabled'] == 'true',
        'passwordSalt': appKvStore['auth_password_salt'],
        'passwordHash': appKvStore['auth_password_hash'],
        'recoveryEmail': appKvStore['auth_recovery_email'],
        'recoveryPhone': appKvStore['auth_recovery_phone'],
      },
      'doctorLockConfig': {
        'isLocked': appKvStore['doctor_lock_is_locked'] == 'true',
        'doctorName': appKvStore['doctor_lock_name'],
      },
      'reminderConfig': {
        'seenReminders': appKvStore['seen_reminders'],
        'seenRemindersTable': seenRemindersTable,
      },
      'medicines': meds
          .map(
            (m) => {
              'id': m.id,
              'name': m.name,
              'strength': m.strength,
              'company': m.company,
              'placement': m.placement,
              'soldAs': m.soldAs,
              'unitsPerSheet': m.unitsPerSheet,
              'sellingPrice': m.sellingPrice,
              'minStockThreshold': m.minStockThreshold,
              'inventoryQuantity': m.inventoryQuantity,
              'createdAt': m.createdAt.toIso8601String(),
              'updatedAt': m.updatedAt.toIso8601String(),
              'isDeleted': m.isDeleted,
              'outOfStockReminderDismissed': m.outOfStockReminderDismissed,
              'hasEverBeenStocked': m.hasEverBeenStocked,
              'discountPercent': m.discountPercent,
              'hsnCode': m.hsnCode,
              'gstPercentage': m.gstPercentage,
              'isPrescriptionRequired': m.isPrescriptionRequired,
            },
          )
          .toList(),
      'batches': batchList
          .map(
            (b) => {
              'id': b.id,
              'medicineId': b.medicineId,
              'batchNumber': b.batchNumber,
              'batch_number': b.batchNumber,
              'expiryDate': b.expiryDate.toIso8601String(),
              'reminderDays': b.reminderDays,
              'quantity': b.quantity,
              'purchasePrice': b.purchasePrice,
              'batchSource': b.batchSource,
              'createdAt': b.createdAt.toIso8601String(),
            },
          )
          .toList(),
      'standaloneExpiryRecords': standaloneList
          .map(
            (s) => {
              'id': s.id,
              'medicineName': s.medicineName,
              'batchNumber': s.batchNumber,
              'batch_number': s.batchNumber,
              'expiryDate': s.expiryDate.toIso8601String(),
              'reminderDays': s.reminderDays,
              'notes': s.notes,
              'createdAt': s.createdAt.toIso8601String(),
              'updatedAt': s.updatedAt.toIso8601String(),
            },
          )
          .toList(),
      'suppliers': suppList
          .map(
            (s) => {
              'id': s.id,
              'name': s.name,
              'phone': s.phone,
              'address': s.address,
              'details': s.details,
              'drugLicenseNumber': s.drugLicenseNumber,
              'gstin': s.gstin,
              'createdAt': s.createdAt.toIso8601String(),
            },
          )
          .toList(),
      'purchases': purchList
          .map(
            (p) => {
              'id': p.id,
              'supplierId': p.supplierId,
              'invoiceNumber': p.invoiceNumber,
              'totalAmount': p.totalAmount,
              'amountPaid': p.amountPaid,
              'amountOwed': p.amountOwed,
              'purchaseDate': p.purchaseDate.toIso8601String(),
              'createdAt': p.createdAt.toIso8601String(),
              'notes': p.notes,
            },
          )
          .toList(),
      'purchaseItems': purchItemList
          .map(
            (pi) => {
              'id': pi.id,
              'purchaseId': pi.purchaseId,
              'medicineId': pi.medicineId,
              'batchId': pi.batchId,
              'batchNumber': pi.batchNumber,
              'expiryDate': pi.expiryDate.toIso8601String(),
              'quantity': pi.quantity,
              'purchasePrice': pi.purchasePrice,
              'totalAmount': pi.totalAmount,
            },
          )
          .toList(),
      'sales': saleList
          .map(
            (s) => {
              'id': s.id,
              'invoiceNumber': s.invoiceNumber,
              'saleDate': s.saleDate.toIso8601String(),
              'createdAt': s.createdAt.toIso8601String(),
              'subtotal': s.subtotal,
              'discountAmount': s.discountAmount,
              'overallDiscountPercent': s.overallDiscountPercent,
              'taxAmount': s.taxAmount,
              'grandTotal': s.grandTotal,
              'paymentMode': s.paymentMode,
              'patientName': s.patientName,
              'patientMobile': s.patientMobile,
              'doctorName': s.doctorName,
            },
          )
          .toList(),
      'saleItems': saleItemList
          .map(
            (si) => {
              'id': si.id,
              'saleId': si.saleId,
              'medicineId': si.medicineId,
              'batchId': si.batchId,
              'medicineName': si.medicineName,
              'strength': si.strength,
              'quantitySold': si.quantitySold,
              'unitType': si.unitType,
              'unitPrice': si.unitPrice,
              'subtotal': si.subtotal,
              'discount': si.discount,
              'discountPercent': si.discountPercent,
              'tax': si.tax,
              'total': si.total,
              'batchPurchasePrice': si.batchPurchasePrice,
            },
          )
          .toList(),
      'patients': patientList
          .map(
            (p) => {
              'id': p.id,
              'name': p.name,
              'mobile': p.mobile,
              'doctorName': p.doctorName,
              'createdAt': p.createdAt.toIso8601String(),
              'updatedAt': p.updatedAt.toIso8601String(),
            },
          )
          .toList(),
      'doctors': docList
          .map(
            (d) => {
              'id': d.id,
              'name': d.name,
              'mobile': d.mobile,
              'specialty': d.specialty,
              'createdAt': d.createdAt.toIso8601String(),
              'updatedAt': d.updatedAt.toIso8601String(),
            },
          )
          .toList(),
      'recentActivities': activityRows
          .map(
            (r) => {
              'id': r.read<int>('id'),
              'action_type': r.read<String>('action_type'),
              'entity_type': r.read<String>('entity_type'),
              'entity_id': r.readNullable<int>('entity_id'),
              'description': r.read<String>('description'),
              'metadata': r.readNullable<String>('metadata'),
              'created_at': r.read<String>('created_at'),
            },
          )
          .toList(),
      'supplierPayments': supplierPaymentList
          .map(
            (sp) => {
              'id': sp.id,
              'supplierId': sp.supplierId,
              'supplierName': sp.supplierName,
              'amount': sp.amount,
              'paymentDate': sp.paymentDate.toIso8601String(),
              'notes': sp.notes,
              'createdAt': sp.createdAt.toIso8601String(),
            },
          )
          .toList(),
    };
  }

  Future<void> restoreBackupPayload(Map<String, dynamic> data) async {
    final version = data['schemaVersion'];
    if (version != null && version.toString() != '1') {
      throw const FormatException('Unsupported backup schema version.');
    }
    if (data['medicines'] == null) {
      throw const FormatException('Invalid backup: missing medicines entity.');
    }

    // Turn foreign keys off during table reconstruction to prevent circular or batch insert order failures
    try {
      await customStatement('PRAGMA foreign_keys = OFF;');
    } catch (_) {}

    try {
      await transaction(() async {
        // Clear existing records safely in dependency-aware order
        await delete(supplierPayments).go();
        await delete(saleItems).go();
        await delete(sales).go();
        await delete(purchaseItems).go();
        await delete(purchases).go();
        await delete(batches).go();
        await delete(standaloneExpiryRecords).go();
        await delete(medicines).go();
        await delete(suppliers).go();
        await delete(patients).go();
        await delete(doctors).go();
        await customStatement('DELETE FROM recent_activities;');

        // Reset auto-increment sequence counters safely (wrap in try-catch in case sqlite_sequence table does not exist)
        try {
          await customStatement(
            "DELETE FROM sqlite_sequence WHERE name IN ('medicines', 'batches', 'suppliers', 'purchases', 'purchase_items', 'sales', 'sale_items', 'patients', 'doctors', 'recent_activities', 'supplier_payments', 'standalone_expiry_records');",
          );
        } catch (_) {}

        // Restore Settings
        if (data['storeSettings'] != null) {
          final s = data['storeSettings'] as Map<String, dynamic>;
          await updateSettings(
            StoreSettingsCompanion(
              storeName: Value(s['storeName']?.toString() ?? 'Pharma Pro Plus'),
              ownerName: Value(s['ownerName']?.toString() ?? ''),
              phone: Value(s['phone']?.toString() ?? ''),
              email: Value(s['email']?.toString() ?? ''),
              address: Value(s['address']?.toString() ?? ''),
              gstNumber: Value(s['gstNumber']?.toString() ?? ''),
              drugLicenseNumber: Value(
                s['drugLicenseNumber']?.toString() ?? '',
              ),
              defaultTaxRate: Value(
                ((s['defaultTaxRate'] as num?)?.toDouble() ?? 0.0).clamp(
                  0.0,
                  100.0,
                ),
              ),
              defaultDiscountRate: Value(
                ((s['defaultDiscountRate'] as num?)?.toDouble() ?? 0.0).clamp(
                  0.0,
                  100.0,
                ),
              ),
              minAmountForDefaultTax: Value(
                (s['minAmountForDefaultTax'] as num?)?.toDouble() ?? 0.0,
              ),
              minAmountForDefaultDiscount: Value(
                (s['minAmountForDefaultDiscount'] as num?)?.toDouble() ?? 0.0,
              ),
              autoBackupEnabled: Value(s['autoBackupEnabled'] == true),
              autoBackupIntervalHours: Value(
                (s['autoBackupIntervalHours'] as num?)?.toInt() ?? 24,
              ),
              lastBackupTime: s['lastBackupTime'] != null
                  ? Value(DateTime.tryParse(s['lastBackupTime'].toString()))
                  : const Value.absent(),
            ),
          );
        }

        // Restore Medicines
        final medList = (data['medicines'] as List?) ?? [];
        if (medList.isNotEmpty) {
          await batch((b) {
            b.insertAll(
              medicines,
              medList.map(
                (m) => MedicinesCompanion(
                  id: Value(m['id'] as int? ?? 0),
                  name: Value(m['name']?.toString() ?? 'Unnamed'),
                  strength: Value(m['strength']?.toString() ?? ''),
                  company: Value(m['company']?.toString() ?? ''),
                  placement: Value(m['placement']?.toString() ?? ''),
                  soldAs: Value(m['soldAs']?.toString() ?? 'units'),
                  unitsPerSheet: Value(
                    (m['unitsPerSheet'] as num?)?.toInt() ?? 1,
                  ),
                  sellingPrice: Value(
                    (m['sellingPrice'] as num?)?.toDouble() ?? 0.0,
                  ),
                  minStockThreshold: Value(
                    (m['minStockThreshold'] as num?)?.toDouble() ?? 0.0,
                  ),
                  inventoryQuantity: Value(
                    (m['inventoryQuantity'] as num?)?.toDouble() ?? 0.0,
                  ),
                  createdAt: Value(
                    DateTime.tryParse(m['createdAt']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                  updatedAt: Value(
                    DateTime.tryParse(m['updatedAt']?.toString() ?? '') ??
                        DateTime.tryParse(m['createdAt']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                  isDeleted: Value(m['isDeleted'] == true),
                  outOfStockReminderDismissed: Value(
                    m['outOfStockReminderDismissed'] == true,
                  ),
                  hasEverBeenStocked: Value(
                    m['hasEverBeenStocked'] == true ||
                        ((m['inventoryQuantity'] as num?)?.toDouble() ?? 0.0) >
                            0,
                  ),
                  discountPercent: Value(
                    (m['discountPercent'] as num?)?.toDouble() ?? 0.0,
                  ),
                  hsnCode: Value(m['hsnCode']?.toString()),
                  gstPercentage: Value(
                    (m['gstPercentage'] as num?)?.toDouble(),
                  ),
                  isPrescriptionRequired: Value(
                    m['isPrescriptionRequired'] == true ||
                        m['isPrescriptionRequired'] == 1,
                  ),
                ),
              ),
              mode: InsertMode.insertOrReplace,
            );
          });
        }

        // Restore Batches (Preserve all legitimate batches; filter out only synthetic automatic artifacts)
        final rawBatchList = (data['batches'] as List?) ?? [];
        final batchList = rawBatchList.where((row) {
          final src = row['batchSource']?.toString();
          final bNum = row['batchNumber']?.toString() ?? '';
          if (src == 'automatic') return false;
          // Filter only fake timestamp batches from the old purchase UI bug: e.g. BAT-1728394839201-0 (length > 16)
          if (bNum.startsWith('BAT-') &&
              bNum.length > 16 &&
              int.tryParse(bNum.substring(4, 16)) != null) {
            return false;
          }
          return true;
        }).toList();
        if (batchList.isNotEmpty) {
          await batch((b) {
            b.insertAll(
              batches,
              batchList.map(
                (row) => BatchesCompanion(
                  id: Value(row['id'] as int? ?? 0),
                  medicineId: Value(row['medicineId'] as int? ?? 0),
                  batchNumber: Value(row['batchNumber']?.toString() ?? 'BATCH'),
                  expiryDate: Value(
                    DateTime.tryParse(row['expiryDate']?.toString() ?? '') ??
                        DateTime.now().add(const Duration(days: 365)),
                  ),
                  reminderDays: Value(
                    (row['reminderDays'] as num?)?.toInt() ?? 30,
                  ),
                  quantity: Value((row['quantity'] as num?)?.toDouble() ?? 0.0),
                  purchasePrice: Value(
                    (row['purchasePrice'] as num?)?.toDouble() ?? 0.0,
                  ),
                  batchSource: Value(
                    (row['batchSource']?.toString().trim() == 'purchase' ||
                            row['batchSource']?.toString().trim() == 'explicit')
                        ? row['batchSource'].toString().trim()
                        : 'explicit',
                  ),
                  createdAt: Value(
                    DateTime.tryParse(row['createdAt']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                ),
              ),
              mode: InsertMode.insertOrReplace,
            );
          });
        }

        // Restore Suppliers
        final suppList = (data['suppliers'] as List?) ?? [];
        if (suppList.isNotEmpty) {
          await batch((b) {
            b.insertAll(
              suppliers,
              suppList.map(
                (s) => SuppliersCompanion(
                  id: Value(s['id'] as int? ?? 0),
                  name: Value(s['name']?.toString() ?? 'Supplier'),
                  phone: Value(s['phone']?.toString() ?? ''),
                  address: Value(s['address']?.toString() ?? ''),
                  drugLicenseNumber: Value(
                    s['drugLicenseNumber']?.toString() ?? '',
                  ),
                  gstin: Value(s['gstin']?.toString() ?? ''),
                  details: Value(s['details']?.toString()),
                  createdAt: Value(
                    DateTime.tryParse(s['createdAt']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                ),
              ),
              mode: InsertMode.insertOrReplace,
            );
          });
        }

        // Restore Purchases
        final purchList = (data['purchases'] as List?) ?? [];
        if (purchList.isNotEmpty) {
          await batch((b) {
            b.insertAll(
              purchases,
              purchList.map(
                (p) => PurchasesCompanion(
                  id: Value(p['id'] as int? ?? 0),
                  supplierId: Value(p['supplierId'] as int? ?? 0),
                  invoiceNumber: Value(p['invoiceNumber']?.toString() ?? ''),
                  totalAmount: Value(
                    (p['totalAmount'] as num?)?.toDouble() ?? 0.0,
                  ),
                  amountPaid: Value(
                    (p['amountPaid'] as num?)?.toDouble() ?? 0.0,
                  ),
                  amountOwed: Value(
                    (p['amountOwed'] as num?)?.toDouble() ?? 0.0,
                  ),
                  purchaseDate: Value(
                    DateTime.tryParse(p['purchaseDate']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                  createdAt: Value(
                    DateTime.tryParse(p['createdAt']?.toString() ?? '') ??
                        DateTime.tryParse(
                          p['purchaseDate']?.toString() ?? '',
                        ) ??
                        DateTime.now(),
                  ),
                  notes: Value(p['notes']?.toString()),
                ),
              ),
              mode: InsertMode.insertOrReplace,
            );
          });
        }

        // Restore Purchase Items
        final purchItems = (data['purchaseItems'] as List?) ?? [];
        if (purchItems.isNotEmpty) {
          await batch((b) {
            b.insertAll(
              purchaseItems,
              purchItems.map(
                (pi) => PurchaseItemsCompanion(
                  id: Value(pi['id'] as int? ?? 0),
                  purchaseId: Value(pi['purchaseId'] as int? ?? 0),
                  medicineId: Value(pi['medicineId'] as int? ?? 0),
                  batchId: Value(pi['batchId'] as int?),
                  batchNumber: Value(pi['batchNumber']?.toString() ?? ''),
                  expiryDate: Value(
                    DateTime.tryParse(pi['expiryDate']?.toString() ?? '') ??
                        DateTime.now().add(const Duration(days: 365)),
                  ),
                  quantity: Value((pi['quantity'] as num?)?.toDouble() ?? 0.0),
                  purchasePrice: Value(
                    (pi['purchasePrice'] as num?)?.toDouble() ?? 0.0,
                  ),
                  totalAmount: Value(
                    (pi['totalAmount'] as num?)?.toDouble() ?? 0.0,
                  ),
                ),
              ),
              mode: InsertMode.insertOrReplace,
            );
          });
        }

        // Restore Supplier Payments
        final suppPayList = (data['supplierPayments'] as List?) ?? [];
        if (suppPayList.isNotEmpty) {
          await batch((b) {
            b.insertAll(
              supplierPayments,
              suppPayList.map(
                (sp) => SupplierPaymentsCompanion(
                  id: Value(sp['id'] as int? ?? 0),
                  supplierId: Value(sp['supplierId'] as int? ?? 0),
                  supplierName: Value(
                    sp['supplierName']?.toString() ?? 'Supplier',
                  ),
                  amount: Value((sp['amount'] as num?)?.toDouble() ?? 0.0),
                  paymentDate: Value(
                    DateTime.tryParse(sp['paymentDate']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                  notes: Value(sp['notes']?.toString()),
                  createdAt: Value(
                    DateTime.tryParse(sp['createdAt']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                ),
              ),
              mode: InsertMode.insertOrReplace,
            );
          });
        }

        // Restore Sales
        final saleList = (data['sales'] as List?) ?? [];
        if (saleList.isNotEmpty) {
          await batch((b) {
            b.insertAll(
              sales,
              saleList.map(
                (s) => SalesCompanion(
                  id: Value(s['id'] as int? ?? 0),
                  invoiceNumber: Value(s['invoiceNumber']?.toString() ?? ''),
                  saleDate: Value(
                    DateTime.tryParse(s['saleDate']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                  createdAt: Value(
                    DateTime.tryParse(s['createdAt']?.toString() ?? '') ??
                        DateTime.tryParse(s['saleDate']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                  subtotal: Value((s['subtotal'] as num?)?.toDouble() ?? 0.0),
                  discountAmount: Value(
                    (s['discountAmount'] as num?)?.toDouble() ?? 0.0,
                  ),
                  overallDiscountPercent: Value(
                    (s['overallDiscountPercent'] as num?)?.toDouble() ?? 0.0,
                  ),
                  taxAmount: Value((s['taxAmount'] as num?)?.toDouble() ?? 0.0),
                  grandTotal: Value(
                    (s['grandTotal'] as num?)?.toDouble() ?? 0.0,
                  ),
                  paymentMode: Value(s['paymentMode']?.toString() ?? 'Cash'),
                  patientName: Value(s['patientName']?.toString()),
                  patientMobile: Value(s['patientMobile']?.toString()),
                  doctorName: Value(s['doctorName']?.toString()),
                ),
              ),
              mode: InsertMode.insertOrReplace,
            );
          });
        }

        // Restore Sale Items
        final saleItemsList = (data['saleItems'] as List?) ?? [];
        if (saleItemsList.isNotEmpty) {
          await batch((b) {
            b.insertAll(
              saleItems,
              saleItemsList.map(
                (si) => SaleItemsCompanion(
                  id: Value(si['id'] as int? ?? 0),
                  saleId: Value(si['saleId'] as int? ?? 0),
                  medicineId: Value(si['medicineId'] as int? ?? 0),
                  batchId: Value(si['batchId'] as int?),
                  medicineName: Value(si['medicineName']?.toString() ?? ''),
                  strength: Value(si['strength']?.toString() ?? ''),
                  quantitySold: Value(
                    (si['quantitySold'] as num?)?.toDouble() ?? 0.0,
                  ),
                  unitType: Value(si['unitType']?.toString() ?? 'units'),
                  unitPrice: Value(
                    (si['unitPrice'] as num?)?.toDouble() ?? 0.0,
                  ),
                  subtotal: Value((si['subtotal'] as num?)?.toDouble() ?? 0.0),
                  discount: Value((si['discount'] as num?)?.toDouble() ?? 0.0),
                  discountPercent: Value(
                    (si['discountPercent'] as num?)?.toDouble() ?? 0.0,
                  ),
                  tax: Value((si['tax'] as num?)?.toDouble() ?? 0.0),
                  total: Value((si['total'] as num?)?.toDouble() ?? 0.0),
                  batchPurchasePrice: Value(
                    (si['batchPurchasePrice'] as num?)?.toDouble(),
                  ),
                ),
              ),
              mode: InsertMode.insertOrReplace,
            );
          });
        }

        // Restore Patients
        final patList = (data['patients'] as List?) ?? [];
        if (patList.isNotEmpty) {
          await batch((b) {
            b.insertAll(
              patients,
              patList.map(
                (p) => PatientsCompanion(
                  id: Value(p['id'] as int? ?? 0),
                  name: Value(p['name']?.toString() ?? ''),
                  mobile: Value(p['mobile']?.toString()),
                  doctorName: Value(p['doctorName']?.toString()),
                  createdAt: Value(
                    DateTime.tryParse(p['createdAt']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                  updatedAt: Value(
                    DateTime.tryParse(p['updatedAt']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                ),
              ),
              mode: InsertMode.insertOrReplace,
            );
          });
        }

        // Restore Doctors
        final docList = (data['doctors'] as List?) ?? [];
        if (docList.isNotEmpty) {
          await batch((b) {
            b.insertAll(
              doctors,
              docList.map(
                (d) => DoctorsCompanion(
                  id: Value(d['id'] as int? ?? 0),
                  name: Value(d['name']?.toString() ?? 'Doctor'),
                  mobile: Value(
                    d['mobile']?.toString() ?? d['phone']?.toString(),
                  ),
                  specialty: Value(
                    d['specialty']?.toString() ??
                        d['specialization']?.toString(),
                  ),
                  createdAt: Value(
                    DateTime.tryParse(d['createdAt']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                  updatedAt: Value(
                    DateTime.tryParse(d['updatedAt']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                ),
              ),
              mode: InsertMode.insertOrReplace,
            );
          });
        }

        // Restore Recent Activities
        final actList =
            (data['recentActivities'] as List?) ??
            (data['recent_activities'] as List?) ??
            [];
        if (actList.isNotEmpty) {
          for (final act in actList) {
            if (act['id'] != null) {
              await customStatement(
                'INSERT OR REPLACE INTO recent_activities (id, action_type, entity_type, entity_id, description, metadata, created_at) VALUES (?, ?, ?, ?, ?, ?, ?);',
                [
                  act['id'],
                  act['action_type'] ?? 'activity',
                  act['entity_type'] ?? 'system',
                  act['entity_id'],
                  act['description'] ?? '',
                  act['metadata'],
                  act['created_at'] ?? DateTime.now().toIso8601String(),
                ],
              );
            } else {
              await customStatement(
                'INSERT INTO recent_activities (action_type, entity_type, entity_id, description, metadata, created_at) VALUES (?, ?, ?, ?, ?, ?);',
                [
                  act['action_type'] ?? 'activity',
                  act['entity_type'] ?? 'system',
                  act['entity_id'],
                  act['description'] ?? '',
                  act['metadata'],
                  act['created_at'] ?? DateTime.now().toIso8601String(),
                ],
              );
            }
          }
        }

        // Restore Standalone Expiry Records (§15 - §26)
        final standaloneList = (data['standaloneExpiryRecords'] as List?) ?? [];
        if (standaloneList.isNotEmpty) {
          await batch((b) {
            b.insertAll(
              standaloneExpiryRecords,
              standaloneList.map(
                (s) => StandaloneExpiryRecordsCompanion(
                  id: Value(s['id'] as int? ?? 0),
                  medicineName: Value(
                    s['medicineName']?.toString() ?? 'Unnamed',
                  ),
                  batchNumber: Value(
                    s['batchNumber']?.toString() ??
                        s['batch_number']?.toString() ??
                        'BATCH',
                  ),
                  expiryDate: Value(
                    DateTime.tryParse(s['expiryDate']?.toString() ?? '') ??
                        DateTime.now().add(const Duration(days: 365)),
                  ),
                  reminderDays: Value(
                    (s['reminderDays'] as num?)?.toInt() ?? 30,
                  ),
                  notes: Value(s['notes']?.toString()),
                  createdAt: Value(
                    DateTime.tryParse(s['createdAt']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                  updatedAt: Value(
                    DateTime.tryParse(s['updatedAt']?.toString() ?? '') ??
                        DateTime.now(),
                  ),
                ),
              ),
              mode: InsertMode.insertOrReplace,
            );
          });
        }

        // Capture all pre-existing licensing keys from app_kv_store to guarantee complete isolation (§2, §14)
        final existingLicensingRows = await customSelect(
          'SELECT key, value FROM app_kv_store;',
        ).get();
        final preExistingLicensingKv = <String, String>{};
        for (final r in existingLicensingRows) {
          final k = r.read<String>('key');
          final v = r.read<String>('value');
          if (isLicensingKey(k)) {
            preExistingLicensingKv[k] = v;
          }
        }

        // Restore App KV Store & Security / Configuration (Strictly excluding licensing state)
        final currentActivation = await getKeyValue('app_activation_status');

        // Clear stale non-licensing business state so old DB data does not leak into the restored state.
        try {
          await customStatement('DELETE FROM seen_reminders;');
        } catch (_) {}
        await removeKeyValue(ownerSignatureKvKey);
        await removeKeyValue('pending_ai_invoice_sessions_v1');
        try {
          await customStatement(
            "DELETE FROM app_kv_store WHERE key LIKE 'med_price_display_%';",
          );
        } catch (_) {}

        if (data['appKvStore'] is Map) {
          final kv = data['appKvStore'] as Map;
          for (final entry in kv.entries) {
            final k = entry.key?.toString();
            final v = entry.value?.toString();
            if (k != null && v != null && !isLicensingKey(k)) {
              await setKeyValue(k, v);
            }
          }
        }

        // Restore pharmacy owner signature if provided explicitly
        if (data['ownerSignatureConfig'] is Map) {
          final sigCfg = data['ownerSignatureConfig'] as Map;
          final b64 = sigCfg['pngBase64']?.toString();
          if (b64 != null && b64.trim().isNotEmpty) {
            await setKeyValue(ownerSignatureKvKey, b64.trim());
          }
        }

        // Restore per-medicine price display modes if provided explicitly
        if (data['medicinePriceDisplayModes'] is Map) {
          final modes = data['medicinePriceDisplayModes'] as Map;
          for (final entry in modes.entries) {
            final k = entry.key?.toString();
            final v = entry.value?.toString();
            if (k != null &&
                k.startsWith('med_price_display_') &&
                v != null &&
                !isLicensingKey(k)) {
              await setKeyValue(k, v);
            }
          }
        }

        // Restore UI preferences if provided explicitly
        if (data['uiPreferences'] is Map) {
          final prefs = data['uiPreferences'] as Map;
          if (prefs['openSellMedicineDirectly'] != null) {
            await setKeyValue(
              'open_sell_medicine_directly',
              prefs['openSellMedicineDirectly'] == true ? 'true' : 'false',
            );
          }
        }

        // Restore security config if provided explicitly
        if (data['securityConfig'] is Map) {
          final sec = data['securityConfig'] as Map;
          if (sec['passwordEnabled'] != null) {
            await setKeyValue(
              'auth_password_enabled',
              sec['passwordEnabled'] == true ? 'true' : 'false',
            );
          }
          if (sec['passwordSalt'] != null) {
            await setKeyValue(
              'auth_password_salt',
              sec['passwordSalt'].toString(),
            );
          }
          if (sec['passwordHash'] != null) {
            await setKeyValue(
              'auth_password_hash',
              sec['passwordHash'].toString(),
            );
          }
          if (sec['recoveryEmail'] != null) {
            await setKeyValue(
              'auth_recovery_email',
              sec['recoveryEmail'].toString(),
            );
          }
          if (sec['recoveryPhone'] != null) {
            await setKeyValue(
              'auth_recovery_phone',
              sec['recoveryPhone'].toString(),
            );
          }
        }

        // Restore doctor lock config if provided explicitly
        if (data['doctorLockConfig'] is Map) {
          final dLock = data['doctorLockConfig'] as Map;
          if (dLock['isLocked'] != null) {
            await setKeyValue(
              'doctor_lock_is_locked',
              dLock['isLocked'] == true ? 'true' : 'false',
            );
          }
          if (dLock['doctorName'] != null) {
            await setKeyValue(
              'doctor_lock_name',
              dLock['doctorName'].toString(),
            );
          }
        }

        // Restore reminder config if provided explicitly
        if (data['reminderConfig'] is Map) {
          final rem = data['reminderConfig'] as Map;
          if (rem['seenReminders'] != null) {
            await setKeyValue(
              'seen_reminders',
              rem['seenReminders'].toString(),
            );
          }
          if (rem['seenRemindersTable'] is List) {
            for (final entry in (rem['seenRemindersTable'] as List)) {
              if (entry is! Map) continue;
              final rk = entry['reminderKey']?.toString();
              final cat = entry['category']?.toString() ?? 'general';
              final seenAt =
                  entry['seenAt']?.toString() ??
                  DateTime.now().toIso8601String();
              if (rk != null && rk.isNotEmpty) {
                try {
                  await customStatement(
                    'INSERT OR REPLACE INTO seen_reminders (reminder_key, category, seen_at) VALUES (?, ?, ?);',
                    [rk, cat, seenAt],
                  );
                } catch (_) {}
              }
            }
          }
        }

        // Re-assert and preserve all current device licensing keys - NEVER derive or restore licensing state from backup (§2, §14)
        for (final entry in preExistingLicensingKv.entries) {
          await setKeyValue(entry.key, entry.value);
        }
        if (currentActivation != null && currentActivation.isNotEmpty) {
          await setKeyValue('app_activation_status', currentActivation);
        }

        if (!_ownerSignatureController.isClosed) {
          _ownerSignatureController.add(await getOwnerSignatureBytes());
        }
        if (!_notificationChangesController.isClosed) {
          _notificationChangesController.add(null);
        }

        // Post-restore stock history sync: Ensure previously stocked items retain has_ever_been_stocked = 1
        try {
          await customStatement('''
            UPDATE medicines
            SET has_ever_been_stocked = 1
            WHERE inventory_quantity > 0
               OR id IN (SELECT DISTINCT medicine_id FROM batches WHERE quantity > 0)
               OR id IN (SELECT DISTINCT medicine_id FROM purchase_items)
               OR id IN (SELECT DISTINCT medicine_id FROM sale_items);
          ''');
        } catch (_) {}

        // Post-restore verification inside transaction: Verify critical table state.
        // If verification fails, transaction automatically aborts and rolls back completely.
        final restoredMedCount = await (select(
          medicines,
        )..where((m) => m.isDeleted.equals(false))).get().then((l) => l.length);
        final expectedMedCount = ((data['medicines'] as List?) ?? [])
            .where((m) => m['isDeleted'] != true)
            .length;
        if (expectedMedCount > 0 && restoredMedCount == 0) {
          throw const FormatException(
            'Database verification failed: medicines were not restored.',
          );
        }
      });
    } finally {
      try {
        await customStatement('PRAGMA foreign_keys = ON;');
      } catch (_) {}
    }
  }

  /// Safely clears all development/demo transactional records while completely
  /// preserving tables, schema, indexes, migrations, and database architecture.
  Future<void> clearAllTransactionalData() async {
    await transaction(() async {
      await delete(saleItems).go();
      await delete(sales).go();
      await delete(purchaseItems).go();
      await delete(purchases).go();
      await delete(batches).go();
      await delete(medicines).go();
      await delete(suppliers).go();
      await delete(patients).go();
      await delete(doctors).go();
      await delete(standaloneExpiryRecords).go();
      try {
        await customStatement('DELETE FROM recent_activities;');
      } catch (_) {}
      try {
        await customStatement(
          "DELETE FROM sqlite_sequence WHERE name IN ('medicines', 'batches', 'suppliers', 'purchases', 'purchase_items', 'sales', 'sale_items', 'patients', 'doctors', 'recent_activities', 'standalone_expiry_records');",
        );
      } catch (_) {
        // sqlite_sequence table is created by SQLite on first autoincrement row insert
      }
      await removeKeyValue('seen_reminders');
    });
  }

  // -------------------------------------------------------------
  // PERSISTENT APP KEY-VALUE STORE
  // -------------------------------------------------------------
  Future<void> setKeyValue(String key, String value) async {
    await customStatement(
      'INSERT INTO app_kv_store (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;',
      [key, value],
    );
  }

  Future<String?> getKeyValue(String key) async {
    try {
      final rows = await customSelect(
        'SELECT value FROM app_kv_store WHERE key = ? LIMIT 1;',
        variables: [Variable.withString(key)],
      ).get();
      if (rows.isEmpty) return null;
      return rows.first.read<String>('value');
    } catch (_) {
      return null;
    }
  }

  Future<void> removeKeyValue(String key) async {
    try {
      await customStatement('DELETE FROM app_kv_store WHERE key = ?;', [key]);
    } catch (_) {}
  }

  // -------------------------------------------------------------
  // PHARMACY OWNER SIGNATURE STORAGE (COMPACT PNG IN APP KV STORE)
  // -------------------------------------------------------------
  static const String ownerSignatureKvKey = 'owner_signature_png_b64';
  static const int maxOwnerSignatureBytes = 65536;

  /// Returns the stored compact PNG bytes of the pharmacy owner signature,
  /// or `null` if no signature has been uploaded.
  Future<Uint8List?> getOwnerSignatureBytes() async {
    final encoded = await getKeyValue(ownerSignatureKvKey);
    if (encoded == null || encoded.trim().isEmpty) {
      return null;
    }
    try {
      final decoded = Uint8List.fromList(base64Decode(encoded.trim()));
      return decoded.isEmpty ? null : decoded;
    } catch (_) {
      return null;
    }
  }

  /// Persists compact processed PNG signature bytes (`null` or empty clears).
  Future<void> saveOwnerSignatureBytes(Uint8List? bytes) async {
    if (bytes == null || bytes.isEmpty) {
      await removeKeyValue(ownerSignatureKvKey);
      if (!_ownerSignatureController.isClosed) {
        _ownerSignatureController.add(null);
      }
      return;
    }
    if (bytes.length > maxOwnerSignatureBytes) {
      throw ArgumentError(
        'Processed signature image is too large (${bytes.length} bytes; max $maxOwnerSignatureBytes bytes).',
      );
    }
    await setKeyValue(ownerSignatureKvKey, base64Encode(bytes));
    if (!_ownerSignatureController.isClosed) {
      _ownerSignatureController.add(Uint8List.fromList(bytes));
    }
  }

  /// Emits the stored owner signature bytes and updates whenever saved/cleared.
  Stream<Uint8List?> watchOwnerSignatureBytes() async* {
    yield await getOwnerSignatureBytes();
    yield* _ownerSignatureController.stream;
  }

  // -------------------------------------------------------------
  // MEDICINE PRICE DISPLAY PREFERENCES (PERSISTENT PRESENTATION MODE)
  // -------------------------------------------------------------
  Future<String> getMedicinePriceDisplayMode(int medicineId) async {
    final mode = await getKeyValue('med_price_display_$medicineId');
    return (mode == 'sheets') ? 'sheets' : 'units';
  }

  Future<void> setMedicinePriceDisplayMode(int medicineId, String mode) async {
    await setKeyValue(
      'med_price_display_$medicineId',
      mode == 'sheets' ? 'sheets' : 'units',
    );
  }

  Future<Map<int, String>> getAllMedicinePriceDisplayModes() async {
    try {
      final rows = await customSelect(
        "SELECT key, value FROM app_kv_store WHERE key LIKE 'med_price_display_%';",
      ).get();
      final map = <int, String>{};
      for (final r in rows) {
        final k = r.read<String>('key');
        final v = r.read<String>('value');
        final idStr = k.replaceFirst('med_price_display_', '');
        final id = int.tryParse(idStr);
        if (id != null) {
          map[id] = v;
        }
      }
      return map;
    } catch (_) {
      return {};
    }
  }

  // -------------------------------------------------------------
  // APP SECURITY & PASSWORD MANAGEMENT (STORE PROFILE)
  // -------------------------------------------------------------
  Future<bool> isPasswordProtectionEnabled() async {
    final val = await getKeyValue('auth_password_enabled');
    return val == 'true';
  }

  Future<({String? email, String? phone})> getRecoveryInfo() async {
    final email = await getKeyValue('auth_recovery_email');
    final phone = await getKeyValue('auth_recovery_phone');
    return (email: email, phone: phone);
  }

  Future<bool> hasRecoveryInfo() async {
    final rec = await getRecoveryInfo();
    return rec.email != null &&
        rec.email!.isNotEmpty &&
        rec.phone != null &&
        rec.phone!.isNotEmpty;
  }

  Future<void> saveRecoveryInfo(String email, String phone) async {
    await setKeyValue('auth_recovery_email', email.trim().toLowerCase());
    await setKeyValue('auth_recovery_phone', phone.trim());
  }

  Future<bool> isOpenSellMedicineDirectlyEnabled() async {
    final val = await getKeyValue('open_sell_medicine_directly');
    return val == 'true';
  }

  Future<void> setOpenSellMedicineDirectly(bool enabled) async {
    await setKeyValue(
      'open_sell_medicine_directly',
      enabled ? 'true' : 'false',
    );
  }

  Future<void> setAppPassword(String password) async {
    final salt = DateTime.now().microsecondsSinceEpoch.toString();
    final bytes = utf8.encode('$salt:$password');
    final hash = sha256.convert(bytes).toString();
    await setKeyValue('auth_password_salt', salt);
    await setKeyValue('auth_password_hash', hash);
    await setKeyValue('auth_password_enabled', 'true');
  }

  Future<bool> verifyAppPassword(String password) async {
    final enabled = await isPasswordProtectionEnabled();
    if (!enabled) return true;
    final salt = await getKeyValue('auth_password_salt');
    final hash = await getKeyValue('auth_password_hash');
    if (salt == null || hash == null) return false;
    final bytes = utf8.encode('$salt:$password');
    final computedHash = sha256.convert(bytes).toString();
    return computedHash == hash;
  }

  Future<bool> verifyRecoveryInfo(String email, String phone) async {
    final rec = await getRecoveryInfo();
    if (rec.email == null || rec.phone == null) return false;
    final normInputEmail = email.trim().toLowerCase();
    final normInputPhone = phone.trim().replaceAll(RegExp(r'[^0-9]'), '');
    final normSavedEmail = rec.email!.trim().toLowerCase();
    final normSavedPhone = rec.phone!.trim().replaceAll(RegExp(r'[^0-9]'), '');
    return normInputEmail == normSavedEmail && normInputPhone == normSavedPhone;
  }

  Future<void> removeAppPassword() async {
    await removeKeyValue('auth_password_hash');
    await removeKeyValue('auth_password_salt');
    await setKeyValue('auth_password_enabled', 'false');
  }

  // -------------------------------------------------------------
  // CUSTOMER NOTICES LOCAL ACKNOWLEDGEMENTS
  // -------------------------------------------------------------

  Future<void> acknowledgeCustomerNoticeLocal({
    required String noticeId,
    String? customerId,
    String? installationId,
    bool syncedToServer = false,
  }) async {
    await customStatement(
      '''
      INSERT INTO customer_notice_acknowledgements (notice_id, customer_id, installation_id, acknowledged_at, synced_to_server)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(notice_id) DO UPDATE SET
        synced_to_server = CASE WHEN excluded.synced_to_server = 1 THEN 1 ELSE customer_notice_acknowledgements.synced_to_server END,
        acknowledged_at = excluded.acknowledged_at;
      ''',
      [
        noticeId,
        customerId ?? '',
        installationId ?? '',
        DateTime.now().toIso8601String(),
        syncedToServer ? 1 : 0,
      ],
    );
  }

  Future<bool> isCustomerNoticeAcknowledgedLocal(String noticeId) async {
    try {
      final rows = await customSelect(
        'SELECT notice_id FROM customer_notice_acknowledgements WHERE notice_id = ? LIMIT 1;',
        variables: [Variable.withString(noticeId)],
      ).get();
      return rows.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<List<({String noticeId, String customerId, String installationId})>>
  getUnsyncedNoticeAcknowledgements() async {
    try {
      final rows = await customSelect(
        'SELECT notice_id, customer_id, installation_id FROM customer_notice_acknowledgements WHERE synced_to_server = 0;',
      ).get();
      return rows
          .map(
            (r) => (
              noticeId: r.read<String>('notice_id'),
              customerId: r.read<String>('customer_id'),
              installationId: r.read<String>('installation_id'),
            ),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> markNoticeAcknowledgementSynced(String noticeId) async {
    try {
      await customStatement(
        'UPDATE customer_notice_acknowledgements SET synced_to_server = 1 WHERE notice_id = ?;',
        [noticeId],
      );
    } catch (_) {}
  }

  /// PharmaPro Plus Strict Batch Operations:
  Future<List<MedicineBatch>> getAllBatchesForMedicine(int medicineId) async {
    return (select(batches)
          ..where((b) => b.medicineId.equals(medicineId))
          ..orderBy([
            (b) =>
                OrderingTerm(expression: b.expiryDate, mode: OrderingMode.asc),
          ]))
        .get();
  }

  Future<List<MedicineBatch>> getAvailableBatchesForMedicine(
    int medicineId,
  ) async {
    return (select(batches)
          ..where(
            (b) =>
                b.medicineId.equals(medicineId) &
                b.quantity.isBiggerThanValue(0),
          )
          ..orderBy([
            (b) =>
                OrderingTerm(expression: b.expiryDate, mode: OrderingMode.asc),
          ]))
        .get();
  }

  Stream<List<MedicineBatch>> watchBatchesForMedicine(int medicineId) {
    return (select(batches)
          ..where((b) => b.medicineId.equals(medicineId))
          ..orderBy([
            (b) =>
                OrderingTerm(expression: b.expiryDate, mode: OrderingMode.asc),
          ]))
        .watch();
  }

  Future<({Medicine medicine, MedicineBatch batch})?> findMedicineByBatchNumber(
    String batchNumber,
  ) async {
    final clean = batchNumber.trim();
    if (clean.isEmpty) return null;
    final row =
        await (select(batches)
              ..where(
                (b) =>
                    b.batchNumber.collate(Collate.noCase).equals(clean) |
                    b.batchNumber.like('%$clean%'),
              )
              ..limit(1))
            .getSingleOrNull();
    if (row != null) {
      final med = await (select(
        medicines,
      )..where((m) => m.id.equals(row.medicineId))).getSingleOrNull();
      if (med != null) {
        return (medicine: med, batch: row);
      }
    }
    return null;
  }
}
