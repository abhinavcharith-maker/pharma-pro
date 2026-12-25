import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:intl/intl.dart';

import '../database/app_database.dart';
export '../services/activation_service.dart'
    show ActivationWelcomeType, WelcomePageState, welcomePageStateProvider;
export '../services/customer_notice_service.dart'
    show
        zeronnnConnectionStatusProvider,
        customerNoticeQueueProvider,
        activeCustomerNoticeProvider,
        CustomerNoticeService;
export '../models/customer_notice_models.dart' show CustomerNotice;

// -------------------------------------------------------------
// DATABASE PROVIDER
// -------------------------------------------------------------

final isStressTestModeProvider = StateProvider<bool>((ref) => false);

final databaseProvider = Provider<AppDatabase>((ref) {
  final isStressMode = ref.watch(isStressTestModeProvider);
  final db = isStressMode
      ? AppDatabase.named('pharmacy_pro_stress')
      : AppDatabase();
  ref.onDispose(() => db.close());
  return db;
});

// -------------------------------------------------------------
// DATA STREAMS
// -------------------------------------------------------------

final medicinesWithStockStreamProvider =
    StreamProvider<List<MedicineWithStock>>((ref) {
      final db = ref.watch(databaseProvider);
      return db.watchMedicinesWithStock();
    });

// Lightweight active medicines stream for profile selection dropdowns
final activeMedicinesStreamProvider = StreamProvider<List<Medicine>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchActiveMedicines();
});

// Recently promoted medicine ID from the most recently committed sale
final promotedMedicineIdProvider = StateProvider<int?>((ref) => null);

// 1. Sell Screen: Top 20 Recommendations (rolling 7 days) or Database Search Query Provider
final sellMedicinesStreamProvider = StreamProvider<List<MedicineWithStock>>((
  ref,
) {
  final db = ref.watch(databaseProvider);
  final query = ref.watch(sellSearchQueryProvider);
  final promotedId = ref.watch(promotedMedicineIdProvider);
  if (query.trim().isEmpty) {
    return db.watchTopSellingMedicinesRecommendations(
      promotedMedicineId: promotedId,
      limit: 20,
    );
  }
  return db.watchSearchMedicinesWithStock(query, limit: 100);
});

// 1.5 Purchase Screen: 10 Recent or Complete Database Search Query Provider (Req 4, 5)
final purchaseSearchQueryProvider = StateProvider<String>((ref) => '');

final purchaseMedicinesStreamProvider =
    StreamProvider<List<MedicineWithStock>>((ref) {
      final db = ref.watch(databaseProvider);
      final query = ref.watch(purchaseSearchQueryProvider);
      return db.watchSearchMedicinesForPurchase(query, limit: 100);
    });

// 2. Storage Screen: 10 by Default or Full Storage Mode (100 per page) or Database Search (§6)
final isFullStorageModeProvider = StateProvider<bool>((ref) => false);
final storagePageProvider = StateProvider<int>((ref) => 0);
final storageSearchPageProvider = StateProvider<int>((ref) => 0);

final storageSectionCountsStreamProvider =
    StreamProvider<({int yourStockCount, int addToStockCount})>((ref) {
      final db = ref.watch(databaseProvider);
      final search = ref.watch(inventorySearchQueryProvider);
      final cat = ref.watch(inventoryFilterCategoryProvider);

      return db.watchStorageSectionCounts(
        search: search,
        categoryFilter: cat.name,
      );
    });

final storageMedicinesStreamProvider = StreamProvider<List<MedicineWithStock>>((
  ref,
) {
  final db = ref.watch(databaseProvider);
  final search = ref.watch(inventorySearchQueryProvider);
  final cat = ref.watch(inventoryFilterCategoryProvider);
  final isFull = ref.watch(isFullStorageModeProvider);
  final page = ref.watch(storagePageProvider);
  final searchPage = ref.watch(storageSearchPageProvider);
  final targetMedId = ref.watch(highlightedMedicineIdProvider);

  if (search.trim().isNotEmpty) {
    // Search across the COMPLETE dataset with independent search pagination
    const searchLimit = 50;
    final searchOffset = searchPage * searchLimit;
    return db.watchStorageMedicinesWithStock(
      search: search,
      categoryFilter: cat.name,
      limit: searchLimit,
      offset: searchOffset,
      targetMedicineId: targetMedId,
    );
  }

  if (!isFull && cat == InventoryFilterCategory.all) {
    // Initial storage mode: load initial balanced profiles for both sections
    return db.watchStorageInitialSections(
      yourStockLimit: 30,
      addToStockLimit: 30,
      targetMedicineId: targetMedId,
    );
  }

  // Full storage mode or filtered mode: paginate with 100 per page
  final limit = 100;
  final offset = page * 100;

  return db.watchStorageMedicinesWithStock(
    categoryFilter: cat.name,
    limit: limit,
    offset: offset,
    targetMedicineId: targetMedId,
  );
});

// Dedicated Batches & Expiry Stream (Join query, showing recent 10 batches §12)
final allBatchesWithMedicineStreamProvider =
    StreamProvider<List<({Medicine med, MedicineBatch batch})>>((ref) {
      final db = ref.watch(databaseProvider);
      return db.watchAllBatchesWithMedicine(limit: 10);
    });

// Dedicated Standalone Expiry Stream
final allStandaloneExpiryRecordsStreamProvider =
    StreamProvider<List<StandaloneExpiryRecord>>((ref) {
      final db = ref.watch(databaseProvider);
      return db.watchAllStandaloneExpiryRecords();
    });

// Unified Recent 10 Batches Stream (combines standard batches & unique trackers)
final recentTenBatchesStreamProvider =
    StreamProvider<List<RecentBatchUnifiedItem>>((ref) {
      final db = ref.watch(databaseProvider);
      return db.watchRecentTenBatchesAndTrackers(limit: 10);
    });

// Dashboard Top 4 Recent Medicines Provider (Dedicated SQL LIMIT 4)
final dashboardRecentMedicinesProvider =
    StreamProvider<List<MedicineWithStock>>((ref) {
      final db = ref.watch(databaseProvider);
      return db.watchRecentMedicinesWithStock(limit: 4);
    });

// Recent Changes Audit Log Stream (Dedicated SQL LIMIT 20 §16, §17)
final recentActivitiesStreamProvider = StreamProvider<List<RecentActivityItem>>(
  (ref) {
    final db = ref.watch(databaseProvider);
    return db.watchRecentActivities(limit: 20);
  },
);

enum BusinessOverviewTimeframeFilter {
  oneDay,
  threeDays,
  sevenDays,
  oneMonth,
  oneYear,
  custom,
}

class BusinessOverviewTimeframeState {
  final BusinessOverviewTimeframeFilter filter;
  final DateTime? customStartDate;
  final DateTime? customEndDate;

  const BusinessOverviewTimeframeState({
    this.filter = BusinessOverviewTimeframeFilter.sevenDays,
    this.customStartDate,
    this.customEndDate,
  });

  String get label {
    switch (filter) {
      case BusinessOverviewTimeframeFilter.oneDay:
        return '1 Day';
      case BusinessOverviewTimeframeFilter.threeDays:
        return '3 Days';
      case BusinessOverviewTimeframeFilter.sevenDays:
        return '7 Days';
      case BusinessOverviewTimeframeFilter.oneMonth:
        return '1 Month';
      case BusinessOverviewTimeframeFilter.oneYear:
        return '1 Year';
      case BusinessOverviewTimeframeFilter.custom:
        if (customStartDate != null && customEndDate != null) {
          final df = DateFormat('dd MMM yyyy');
          return '${df.format(customStartDate!)} - ${df.format(customEndDate!)}';
        }
        return 'Custom';
    }
  }

  (DateTime start, DateTime end) computeRange() {
    final now = DateTime.now();
    switch (filter) {
      case BusinessOverviewTimeframeFilter.oneDay:
        final start = DateTime(now.year, now.month, now.day);
        final end = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
        return (start, end);
      case BusinessOverviewTimeframeFilter.threeDays:
        final start = DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(const Duration(days: 2));
        final end = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
        return (start, end);
      case BusinessOverviewTimeframeFilter.sevenDays:
        final start = DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(const Duration(days: 6));
        final end = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
        return (start, end);
      case BusinessOverviewTimeframeFilter.oneMonth:
        final start = DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(const Duration(days: 29));
        final end = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
        return (start, end);
      case BusinessOverviewTimeframeFilter.oneYear:
        final start = DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(const Duration(days: 364));
        final end = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
        return (start, end);
      case BusinessOverviewTimeframeFilter.custom:
        final start = customStartDate != null
            ? DateTime(
                customStartDate!.year,
                customStartDate!.month,
                customStartDate!.day,
              )
            : DateTime(
                now.year,
                now.month,
                now.day,
              ).subtract(const Duration(days: 6));
        final end = customEndDate != null
            ? DateTime(
                customEndDate!.year,
                customEndDate!.month,
                customEndDate!.day,
                23,
                59,
                59,
                999,
              )
            : DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
        return (start, end);
    }
  }

  BusinessOverviewTimeframeState copyWith({
    BusinessOverviewTimeframeFilter? filter,
    DateTime? customStartDate,
    DateTime? customEndDate,
  }) {
    return BusinessOverviewTimeframeState(
      filter: filter ?? this.filter,
      customStartDate: customStartDate ?? this.customStartDate,
      customEndDate: customEndDate ?? this.customEndDate,
    );
  }
}

final businessOverviewTimeframeProvider =
    StateProvider<BusinessOverviewTimeframeState>((ref) {
      return const BusinessOverviewTimeframeState(
        filter: BusinessOverviewTimeframeFilter.sevenDays,
      );
    });

final businessOverviewStatsProvider = StreamProvider<BusinessOverviewStats>((
  ref,
) {
  final db = ref.watch(databaseProvider);
  final tf = ref.watch(businessOverviewTimeframeProvider);
  final range = tf.computeRange();
  return db.watchBusinessOverviewStats(start: range.$1, end: range.$2);
});

final notificationCountsStreamProvider = StreamProvider<NotificationCounts>((
  ref,
) {
  final db = ref.watch(databaseProvider);
  return db.watchNotificationCounts();
});

final unseenNotificationCountsStreamProvider =
    StreamProvider<UnseenNotificationCounts>((ref) {
      final db = ref.watch(databaseProvider);
      return db.watchUnseenNotificationCounts();
    });

final seenReminderKeysStreamProvider = StreamProvider<Set<String>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchSeenReminderKeys();
});

final supplierSearchQueryProvider = StateProvider<String>((ref) => '');
final isFullSupplierModeProvider = StateProvider<bool>((ref) => false);
final supplierPageProvider = StateProvider<int>((ref) => 0);

final supplierSummariesStreamProvider = StreamProvider<List<SupplierSummary>>((
  ref,
) {
  final db = ref.watch(databaseProvider);
  final search = ref.watch(supplierSearchQueryProvider);
  final isFull = ref.watch(isFullSupplierModeProvider);
  final page = ref.watch(supplierPageProvider);

  final limit = isFull ? 100 : (search.trim().isNotEmpty ? 30 : 10);
  final offset = isFull ? (page * 100) : 0;

  return db.watchSupplierSummaries(
    search: search,
    limit: limit,
    offset: offset,
  );
});

final storeSettingsStreamProvider = StreamProvider<StoreSetting>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchSettings();
});

final ownerSignatureStreamProvider = StreamProvider<Uint8List?>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchOwnerSignatureBytes();
});

// -------------------------------------------------------------
// CART STATE & UNDO ENGINE (§15, §16, §35)
// -------------------------------------------------------------

class CartItemModel {
  final Medicine medicine;
  final double quantity;
  final int? explicitBatchId;
  final String? batchNumber;
  final int sheetQuantity;
  final int unitQuantity;
  final double unitPrice;
  final double discountPercent;
  final double taxPercent;
  final String sellingMode; // 'units' or 'sheets'

  const CartItemModel({
    required this.medicine,
    required this.quantity,
    this.explicitBatchId,
    this.batchNumber,
    this.sheetQuantity = 0,
    this.unitQuantity = 0,
    required this.unitPrice,
    this.discountPercent = 0.0,
    this.taxPercent = 0.0,
    this.sellingMode = 'units',
  });

  CartItemModel copyWith({
    Medicine? medicine,
    double? quantity,
    int? explicitBatchId,
    String? batchNumber,
    int? sheetQuantity,
    int? unitQuantity,
    double? unitPrice,
    double? discountPercent,
    double? taxPercent,
    String? sellingMode,
  }) {
    return CartItemModel(
      medicine: medicine ?? this.medicine,
      quantity: quantity ?? this.quantity,
      explicitBatchId: explicitBatchId ?? this.explicitBatchId,
      batchNumber: batchNumber ?? this.batchNumber,
      sheetQuantity: sheetQuantity ?? this.sheetQuantity,
      unitQuantity: unitQuantity ?? this.unitQuantity,
      unitPrice: unitPrice ?? this.unitPrice,
      discountPercent: discountPercent ?? this.discountPercent,
      taxPercent: taxPercent ?? this.taxPercent,
      sellingMode: sellingMode ?? this.sellingMode,
    );
  }

  double get subtotal => quantity * unitPrice;
  // Medicine-profile discountPercent is display-only on receipts/reports
  // and must NOT be subtracted from subtotal, tax, or grand total.
  double get discountAmount => 0.0;
  double get amountAfterMedicineDiscount => subtotal;
  double get taxAmount => subtotal * (taxPercent.clamp(0.0, 100.0) / 100);
  double get grossTotal => subtotal + taxAmount;
  double get grandTotal => grossTotal;
}

class CartState {
  final List<CartItemModel> items;
  final double overallDiscountPercent;
  final double overallTaxPercent;
  final bool isCompletingSale;

  const CartState({
    this.items = const [],
    this.overallDiscountPercent = 0.0,
    this.overallTaxPercent = 0.0,
    this.isCompletingSale = false,
  });

  CartState copyWith({
    List<CartItemModel>? items,
    double? overallDiscountPercent,
    double? overallTaxPercent,
    bool? isCompletingSale,
  }) {
    return CartState(
      items: items ?? this.items,
      overallDiscountPercent:
          overallDiscountPercent ?? this.overallDiscountPercent,
      overallTaxPercent: overallTaxPercent ?? this.overallTaxPercent,
      isCompletingSale: isCompletingSale ?? this.isCompletingSale,
    );
  }

  double get subtotal => items.fold(0.0, (sum, i) => sum + i.subtotal);
  double get medicineDiscountsTotal =>
      items.fold(0.0, (sum, i) => sum + i.discountAmount);
  double get subtotalAfterMedicineDiscounts =>
      math.max(0.0, subtotal - medicineDiscountsTotal);
  double get overallDiscountAmount =>
      subtotalAfterMedicineDiscounts *
      (overallDiscountPercent.clamp(0.0, 100.0) / 100);
  double get netSubtotal =>
      math.max(0.0, subtotalAfterMedicineDiscounts - overallDiscountAmount);
  double get taxAmount =>
      netSubtotal * (overallTaxPercent.clamp(0.0, 100.0) / 100);
  double get grossTotal => subtotal + taxAmount;
  double get grandTotal => math.max(0.0, netSubtotal + taxAmount);
  double get discountAmount => medicineDiscountsTotal + overallDiscountAmount;
  int get itemCount => items.length;
  double get totalUnitsCount => items.fold(0.0, (sum, i) => sum + i.quantity);

  bool get hasDiscountApplied => overallDiscountPercent > 0;
  bool get hasTaxApplied => overallTaxPercent > 0;
  String get appliedDiscountFormatted =>
      '${overallDiscountPercent.toStringAsFixed(overallDiscountPercent.truncateToDouble() == overallDiscountPercent ? 0 : 1)}%';
  String get appliedTaxFormatted =>
      '${overallTaxPercent.toStringAsFixed(overallTaxPercent.truncateToDouble() == overallTaxPercent ? 0 : 1)}%';
}

class CartNotifier extends StateNotifier<CartState> {
  final AppDatabase _db;
  final ListQueue<CartState> _undoStack = ListQueue<CartState>(10);
  StoreSetting? _settings;

  CartNotifier(this._db) : super(const CartState());

  StoreSetting? get storeSettings => _settings;

  void setSettings(StoreSetting settings) {
    _settings = settings;
    _recalculateDefaults();
  }

  void _recalculateDefaults() {
    if (state.items.isEmpty) {
      if (state.overallDiscountPercent > 0 || state.overallTaxPercent > 0) {
        state = state.copyWith(
          overallDiscountPercent: 0.0,
          overallTaxPercent: 0.0,
        );
      }
    }
  }

  void _pushUndo() {
    if (_undoStack.length >= 10) {
      _undoStack.removeFirst();
    }
    _undoStack.addLast(state);
  }

  bool get canUndo => _undoStack.isNotEmpty;

  void undo() {
    if (_undoStack.isNotEmpty) {
      state = _undoStack.removeLast();
      _recalculateDefaults();
    }
  }

  void clearUndoHistory() {
    _undoStack.clear();
  }

  void addToCart(
    Medicine medicine,
    double quantity, {
    int? explicitBatchId,
    String? batchNumber,
    int sheetQuantity = 0,
    int unitQuantity = 0,
    String sellingMode = 'units',
  }) {
    _pushUndo();

    final existingIndex = state.items.indexWhere(
      (i) =>
          i.medicine.id == medicine.id &&
          i.explicitBatchId == explicitBatchId &&
          i.sellingMode == sellingMode,
    );

    final price = (sellingMode == 'sheets' && medicine.unitsPerSheet > 1)
        ? (medicine.sellingPrice * medicine.unitsPerSheet)
        : medicine.sellingPrice;

    if (existingIndex >= 0) {
      final existingItem = state.items[existingIndex];
      final updatedList = List<CartItemModel>.from(state.items);
      updatedList[existingIndex] = existingItem.copyWith(
        quantity: existingItem.quantity + quantity,
        sheetQuantity: existingItem.sheetQuantity + sheetQuantity,
        unitQuantity: existingItem.unitQuantity + unitQuantity,
        batchNumber: batchNumber ?? existingItem.batchNumber,
      );
      state = state.copyWith(items: updatedList);
    } else {
      final newItem = CartItemModel(
        medicine: medicine,
        quantity: quantity,
        explicitBatchId: explicitBatchId,
        batchNumber: batchNumber,
        sheetQuantity: sheetQuantity,
        unitQuantity: unitQuantity,
        unitPrice: price,
        discountPercent: medicine.discountPercent,
        sellingMode: sellingMode,
      );
      state = state.copyWith(items: [...state.items, newItem]);
    }
    _recalculateDefaults();
  }

  void updateSellingMode(
    int medicineId,
    int? explicitBatchId,
    String currentMode,
    String newMode,
  ) {
    if (currentMode == newMode) return;
    _pushUndo();
    final updatedList = state.items.map((item) {
      if (item.medicine.id == medicineId &&
          item.explicitBatchId == explicitBatchId &&
          item.sellingMode == currentMode) {
        final price = (newMode == 'sheets' && item.medicine.unitsPerSheet > 1)
            ? (item.medicine.sellingPrice * item.medicine.unitsPerSheet)
            : item.medicine.sellingPrice;
        return item.copyWith(sellingMode: newMode, unitPrice: price);
      }
      return item;
    }).toList();
    state = state.copyWith(items: updatedList);
    _recalculateDefaults();
  }

  void updateQuantity(
    int medicineId,
    int? explicitBatchId,
    double newQuantity, {
    String? sellingMode,
  }) {
    if (newQuantity <= 0) {
      removeItem(medicineId, explicitBatchId, sellingMode: sellingMode);
      return;
    }
    _pushUndo();
    final updatedList = state.items.map((item) {
      if (item.medicine.id == medicineId &&
          item.explicitBatchId == explicitBatchId &&
          (sellingMode == null || item.sellingMode == sellingMode)) {
        return item.copyWith(quantity: newQuantity);
      }
      return item;
    }).toList();
    state = state.copyWith(items: updatedList);
    _recalculateDefaults();
  }

  void removeItem(int medicineId, int? explicitBatchId, {String? sellingMode}) {
    _pushUndo();
    final updatedList = state.items
        .where(
          (item) =>
              !(item.medicine.id == medicineId &&
                  item.explicitBatchId == explicitBatchId &&
                  (sellingMode == null || item.sellingMode == sellingMode)),
        )
        .toList();
    state = state.copyWith(items: updatedList);
    _recalculateDefaults();
  }

  void updateMedicinePrice(int medicineId, double newUnitPrice) {
    _pushUndo();
    final updatedList = state.items.map((item) {
      if (item.medicine.id == medicineId) {
        final updatedMed = item.medicine.copyWith(sellingPrice: newUnitPrice);
        final effectivePrice =
            (item.sellingMode == 'sheets' && updatedMed.unitsPerSheet > 1)
                ? (newUnitPrice * updatedMed.unitsPerSheet)
                : newUnitPrice;
        return item.copyWith(
          medicine: updatedMed,
          unitPrice: effectivePrice,
        );
      }
      return item;
    }).toList();
    state = state.copyWith(items: updatedList);
    _recalculateDefaults();
  }

  void setOverallDiscount(double percent) {
    final valid = percent.clamp(0.0, 100.0);
    _pushUndo();
    state = state.copyWith(overallDiscountPercent: valid);
  }

  void setOverallTax(double percent) {
    final valid = percent.clamp(0.0, 100.0);
    _pushUndo();
    state = state.copyWith(overallTaxPercent: valid);
  }

  void checkAndApplyDefaults(StoreSetting settings) {
    _settings = settings;
    _recalculateDefaults();
  }

  void clearCart() {
    _pushUndo();
    state = state.copyWith(
      items: [],
      overallDiscountPercent: 0.0,
      overallTaxPercent: 0.0,
    );
  }

  void resetSession() {
    _undoStack.clear();
    if (mounted) {
      state = const CartState();
    }
  }

  Future<Sale> completeSale({
    double? finalTotal,
    double? overallDiscountPercent,
    double? totalDiscountAmount,
    double? taxAmount,
    String paymentMode = 'Cash',
    String? patientName,
    String? patientMobile,
    String? doctorName,
  }) async {
    if (state.items.isEmpty) {
      throw Exception('Cart is empty. Add medicines to sell.');
    }
    if (state.isCompletingSale) {
      throw Exception('Sale is currently processing.');
    }

    state = state.copyWith(isCompletingSale: true);

    try {
      final saleRequests = state.items.map((i) {
        return CartItemSaleRequest(
          medicine: i.medicine,
          quantity: i.quantity,
          explicitBatchId: i.explicitBatchId,
          unitPrice: i.unitPrice,
          discountPercent: i.discountPercent,
          taxPercent: i.taxPercent,
          sellingMode: i.sellingMode,
        );
      }).toList();

      final effectiveOverallDiscount =
          (overallDiscountPercent ?? state.overallDiscountPercent)
              .clamp(0.0, 100.0);
      final effectiveDiscountAmount =
          totalDiscountAmount ?? state.discountAmount;
      final effectiveTaxAmount = taxAmount ?? state.taxAmount;

      final sale = await _db.completeSaleTransaction(
        items: saleRequests,
        subtotal: state.subtotal,
        discountAmount: effectiveDiscountAmount,
        overallDiscountPercent: effectiveOverallDiscount,
        taxAmount: effectiveTaxAmount,
        grandTotal: state.grandTotal,
        finalTotal: finalTotal,
        paymentMode: paymentMode,
        patientName: patientName,
        patientMobile: patientMobile,
        doctorName: doctorName,
      );

      // Clean session after sale
      _undoStack.clear();
      if (mounted) {
        state = const CartState();
      }
      return sale;
    } finally {
      if (mounted) {
        state = state.copyWith(isCompletingSale: false);
      }
    }
  }
}

final cartProvider = StateNotifierProvider<CartNotifier, CartState>((ref) {
  final db = ref.watch(databaseProvider);
  final notifier = CartNotifier(db);
  final initialSettings = ref.read(storeSettingsStreamProvider).asData?.value;
  if (initialSettings != null) {
    notifier.setSettings(initialSettings);
  }
  ref.listen<AsyncValue<StoreSetting>>(storeSettingsStreamProvider, (
    _,
    next,
  ) {
    next.whenData((s) => notifier.setSettings(s));
  });
  return notifier;
});

// -------------------------------------------------------------
// FILTER & SEARCH PROVIDERS
// -------------------------------------------------------------

final sellSearchQueryProvider = StateProvider<String>((ref) => '');
final sellBatchSearchQueryProvider = StateProvider<String>((ref) => '');

final batchesForSellingStreamProvider =
    StreamProvider<List<({Medicine med, MedicineBatch batch})>>((ref) {
  final db = ref.watch(databaseProvider);
  final query = ref.watch(sellBatchSearchQueryProvider);
  final promotedId = ref.watch(promotedMedicineIdProvider);
  if (query.trim().isEmpty) {
    return db.watchTopSellingBatchesRecommendations(
      promotedMedicineId: promotedId,
      limit: 20,
    );
  }
  return db.watchBatchesForSelling(searchQuery: query);
});

enum InventoryFilterCategory {
  all,
  inStock,
  lowStock,
  outOfStock,
  expiringSoon,
  expired,
}

final inventoryFilterCategoryProvider = StateProvider<InventoryFilterCategory>(
  (ref) => InventoryFilterCategory.all,
);

final inventorySearchQueryProvider = StateProvider<String>((ref) => '');

/// Highlighted medicine in storage when navigated directly from reminders
final highlightedMedicineIdProvider = StateProvider<int?>((ref) => null);

// -------------------------------------------------------------
// PRIMARY SECTION SWIPE NAVIGATION PROVIDERS (§20)
// -------------------------------------------------------------

final primaryNavIndexProvider = StateProvider<int>((ref) => 0);
final primaryPageControllerProvider = StateProvider<PageController?>(
  (ref) => null,
);
final sellSearchFocusTriggerProvider = StateProvider<int>((ref) => 0);
final saleSuccessResetNotifierProvider = StateProvider<int>((ref) => 0);

/// Dedicated signal for direct click navigation between primary sections (§1)
/// Bypasses horizontal finger-following slide and triggers a clean direct transition.
final directNavRequestProvider = StateProvider<int?>((ref) => null);

/// Signal to reinitialize/reset Stock Management to clean default state (Medicine Storage -> All Items)
final stockManagementResetTriggerProvider = StateProvider<int>((ref) => 0);

/// Explicitly resets Stock Management state to clean default values:
/// active section = Medicine Storage (tab 0)
/// medicine storage filter = All Items
/// search query = empty
/// selected medicine = null
/// alert navigation context = null
/// highlighted medicine = null
void resetStockManagementState(dynamic ref) {
  ref.read(inventoryFilterCategoryProvider.notifier).state =
      InventoryFilterCategory.all;
  ref.read(inventorySearchQueryProvider.notifier).state = '';
  ref.read(highlightedMedicineIdProvider.notifier).state = null;
  ref.read(storagePageProvider.notifier).state = 0;
  ref.read(stockManagementResetTriggerProvider.notifier).state++;
}

void navigateToPrimarySection(
  WidgetRef ref,
  BuildContext context,
  int targetIndex, {
  bool focusSellSearch = false,
  bool resetStockManagement = false,
}) {
  if (focusSellSearch && targetIndex == 1) {
    ref.read(sellSearchFocusTriggerProvider.notifier).state++;
  }
  if (resetStockManagement && targetIndex == 2) {
    resetStockManagementState(ref);
  }

  // Trigger direct clean page transition in MainSwipeNavigationScreen (§1)
  ref.read(directNavRequestProvider.notifier).state = targetIndex;
}

// -------------------------------------------------------------
// PERSISTENT DOCTOR LOCK PROVIDER (§3, §4, §18)
// -------------------------------------------------------------

class LockedDoctorState {
  final bool isLocked;
  final String doctorName;

  const LockedDoctorState({this.isLocked = false, this.doctorName = ''});

  LockedDoctorState copyWith({bool? isLocked, String? doctorName}) {
    return LockedDoctorState(
      isLocked: isLocked ?? this.isLocked,
      doctorName: doctorName ?? this.doctorName,
    );
  }
}

class LockedDoctorNotifier extends StateNotifier<LockedDoctorState> {
  final AppDatabase _db;
  late final Future<void> loadFuture;
  Future<void>? persistFuture;

  LockedDoctorNotifier(this._db) : super(const LockedDoctorState()) {
    loadFuture = _loadFromStorage();
  }

  Future<void> _loadFromStorage() async {
    try {
      final isLockedStr = await _db
          .getKeyValue('doctor_lock_is_locked')
          .catchError((_) => null);
      final doctorName = await _db
          .getKeyValue('doctor_lock_name')
          .catchError((_) => null);
      if (isLockedStr == 'true' &&
          doctorName != null &&
          doctorName.trim().isNotEmpty) {
        state = LockedDoctorState(
          isLocked: true,
          doctorName: doctorName.trim(),
        );
      }
    } catch (_) {}
  }

  @override
  set state(LockedDoctorState value) {
    super.state = value;
    persistFuture = _persist(value);
  }

  Future<void> _persist(LockedDoctorState value) async {
    try {
      if (value.isLocked && value.doctorName.trim().isNotEmpty) {
        await _db.setKeyValue('doctor_lock_is_locked', 'true');
        await _db.setKeyValue('doctor_lock_name', value.doctorName.trim());
      } else {
        await _db.removeKeyValue('doctor_lock_is_locked');
        await _db.removeKeyValue('doctor_lock_name');
      }
    } catch (_) {}
  }

  Future<void> setLock(bool isLocked, String doctorName) async {
    final newState = LockedDoctorState(
      isLocked: isLocked,
      doctorName: isLocked ? doctorName.trim() : '',
    );
    state = newState;
    await (persistFuture ?? Future.value());
  }
}

/// Stores locked doctor information persistently across app lifecycle termination,
/// navigation, and multiple transactions. Only explicit UNLOCK resets this state.
final lockedDoctorProvider =
    StateNotifierProvider<LockedDoctorNotifier, LockedDoctorState>((ref) {
      final db = ref.watch(databaseProvider);
      return LockedDoctorNotifier(db);
    });

/// Tracks the active Reports & Backup tab (0: Sales Report, 1: Purchasing Report, 2: Backup Data).
/// Guaranteed to reset to 0 (Sales Report) on fresh application launch.
final reportsActiveTabIndexProvider = StateProvider<int>((ref) => 0);

/// Manages persistent setting for opening Sell Medicine screen directly on normal app start.
class OpenSellMedicineDirectlyNotifier extends StateNotifier<bool> {
  final AppDatabase _db;
  late final Future<void> loadFuture;

  OpenSellMedicineDirectlyNotifier(this._db, [bool? initialValue])
    : super(initialValue ?? false) {
    if (initialValue == null) {
      loadFuture = _loadFromStorage();
    } else {
      loadFuture = Future.value();
    }
  }

  Future<void> _loadFromStorage() async {
    try {
      final isEnabled = await _db.isOpenSellMedicineDirectlyEnabled();
      state = isEnabled;
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      await _db.setOpenSellMedicineDirectly(enabled);
    } catch (_) {}
  }
}

final openSellMedicineDirectlyProvider =
    StateNotifierProvider<OpenSellMedicineDirectlyNotifier, bool>((ref) {
      final db = ref.watch(databaseProvider);
      return OpenSellMedicineDirectlyNotifier(db);
    });

/// Controls whether the post-activation "Restore Your Data Backup" screen is currently presented.
/// Triggered only upon a valid activation or successful expired-license recheck; never on normal launches.
final postActivationRestoreOfferProvider = StateProvider<bool>((ref) => false);

// -------------------------------------------------------------
// MEDICINE PRICE DISPLAY PREFERENCE PROVIDER (PRESENTATION MODE)
// -------------------------------------------------------------
class MedicinePriceDisplayNotifier extends StateNotifier<Map<int, String>> {
  final AppDatabase _db;

  MedicinePriceDisplayNotifier(this._db) : super(const {}) {
    _loadFromStorage();
  }

  Future<void> _loadFromStorage() async {
    try {
      final map = await _db.getAllMedicinePriceDisplayModes();
      if (mounted) {
        state = map;
      }
    } catch (_) {}
  }

  Future<String> getDisplayMode(int medicineId) async {
    if (state.containsKey(medicineId)) {
      return state[medicineId]!;
    }
    try {
      final mode = await _db.getMedicinePriceDisplayMode(medicineId);
      if (mounted) {
        state = {...state, medicineId: mode};
      }
      return mode;
    } catch (_) {
      return 'units';
    }
  }

  Future<void> setDisplayMode(int medicineId, String mode) async {
    final sanitized = mode == 'sheets' ? 'sheets' : 'units';
    state = {...state, medicineId: sanitized};
    try {
      await _db.setMedicinePriceDisplayMode(medicineId, sanitized);
    } catch (_) {}
  }
}

final medicinePriceDisplayProvider =
    StateNotifierProvider<MedicinePriceDisplayNotifier, Map<int, String>>((
      ref,
    ) {
      final db = ref.watch(databaseProvider);
      return MedicinePriceDisplayNotifier(db);
    });
