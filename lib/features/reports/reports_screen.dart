import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value, TableUpdateQuery;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/database/app_database.dart';
import '../../core/models/activation_models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/auto_backup_service.dart';
import '../../core/services/backup_export_service.dart';
import '../../core/services/license_manager.dart';
import '../../core/services/pending_ai_invoice_session_store.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/indian_date_formatter.dart';
import '../../core/widgets/reusable_widgets.dart';
import '../suppliers/supplier_management_screen.dart';

enum ReportDateFilter {
  oneDay,
  twoDays,
  threeDays,
  sevenDays,
  tenDays,
  oneMonth,
  oneYear,
  custom,
}

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportSalesData {
  final List<Sale> sales;
  final Map<int, List<SaleItem>> saleItemsMap;
  final Map<int, Medicine> medicinesMap;
  final Map<int, MedicineBatch> batchesMap;
  final double grandTotal;
  final double totalDiscount;
  final double totalTax;
  final int totalCount;
  final int currentPage;
  final int totalPages;

  const _ReportSalesData({
    required this.sales,
    required this.saleItemsMap,
    this.medicinesMap = const {},
    this.batchesMap = const {},
    required this.grandTotal,
    required this.totalDiscount,
    required this.totalTax,
    required this.totalCount,
    required this.currentPage,
    required this.totalPages,
  });
}

class _ReportPurchaseData {
  final List<Purchase> purchases;
  final Map<int, List<PurchaseItem>> purchaseItemsMap;
  final Map<int, Supplier> suppliersMap;
  final Map<int, Medicine> medicinesMap;
  final List<SupplierPayment> supplierPayments;
  final double grandPurchased;
  final double totalOwed;
  final int totalCount;
  final int currentPage;
  final int totalPages;

  const _ReportPurchaseData({
    required this.purchases,
    required this.purchaseItemsMap,
    required this.suppliersMap,
    this.medicinesMap = const {},
    this.supplierPayments = const [],
    required this.grandPurchased,
    required this.totalOwed,
    required this.totalCount,
    required this.currentPage,
    required this.totalPages,
  });
}

abstract class _PurchasingReportEntry {
  DateTime get date;
}

class _PurchaseReportEntry extends _PurchasingReportEntry {
  final Purchase purchase;
  _PurchaseReportEntry(this.purchase);

  @override
  DateTime get date => purchase.purchaseDate;
}

class _SupplierPaymentReportEntry extends _PurchasingReportEntry {
  final SupplierPayment payment;
  _SupplierPaymentReportEntry(this.payment);

  @override
  DateTime get date => payment.paymentDate;
}

class _ReportsScreenState extends ConsumerState<ReportsScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late TabController _tabController;
  ReportDateFilter _dateFilter = ReportDateFilter.oneDay;

  DateTime _startDate = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    DateTime.now().day,
  );
  DateTime _endDate = DateTime.now();

  bool _isPrintingReport = false;
  bool _isDownloadingReport = false;
  _ReportSalesData? _cachedSalesData;
  _ReportPurchaseData? _cachedPurchaseData;
  bool _isLoadingSales = false;
  bool _isLoadingPurchases = false;
  int _salesQueryToken = 0;
  int _purchaseQueryToken = 0;

  int _salesCurrentPage = 1;
  final ScrollController _salesScrollController = ScrollController();

  int _purchaseCurrentPage = 1;
  final ScrollController _purchaseScrollController = ScrollController();

  final TextEditingController _salesSearchController = TextEditingController();
  final TextEditingController _purchaseSearchController =
      TextEditingController();
  Timer? _salesSearchDebounceTimer;
  Timer? _purchaseSearchDebounceTimer;
  Timer? _dbUpdatesDebounceTimer;
  String _salesSearchQuery = '';
  String _purchaseSearchQuery = '';
  StreamSubscription? _dbUpdatesSub;
  Map<int, Supplier>? _cachedSuppliersMap;
  Map<int, Medicine>? _cachedMedicinesMap;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final initialTab = ref.read(reportsActiveTabIndexProvider).clamp(0, 2);
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: initialTab,
    );
    _tabController.addListener(() {
      if (mounted) {
        ref.read(reportsActiveTabIndexProvider.notifier).state =
            _tabController.index;
        setState(() {});
        if (_tabController.index == 0 && _cachedSalesData == null) {
          _fetchSales();
        } else if (_tabController.index == 1 && _cachedPurchaseData == null) {
          _fetchPurchases();
        } else if (_tabController.index == 2 &&
            (_cachedSalesData == null || _cachedPurchaseData == null)) {
          if (_cachedSalesData == null) _fetchSales();
          if (_cachedPurchaseData == null) _fetchPurchases();
        }
      }
    });
    _applyPresetFilter(ReportDateFilter.oneDay, triggerLoad: true);

    final db = ref.read(databaseProvider);
    _dbUpdatesSub = db
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            db.sales,
            db.saleItems,
            db.purchases,
            db.purchaseItems,
            db.batches,
            db.suppliers,
            db.medicines,
            db.supplierPayments,
          ]),
        )
        .listen((updates) {
          bool salesUpdated = false;
          bool purchasesUpdated = false;
          for (final update in updates) {
            final table = update.table.toLowerCase();
            if (table == 'sales' || table == 'sale_items') {
              salesUpdated = true;
            } else if (table == 'purchases' ||
                table == 'purchase_items' ||
                table == 'batches' ||
                table == 'supplier_payments') {
              purchasesUpdated = true;
            } else if (table == 'medicines' || table == 'suppliers') {
              salesUpdated = true;
              purchasesUpdated = true;
              _cachedSuppliersMap = null;
              _cachedMedicinesMap = null;
            }
          }

          if (salesUpdated) {
            _cachedSalesData = null;
          }
          if (purchasesUpdated) {
            _cachedPurchaseData = null;
          }

          _dbUpdatesDebounceTimer?.cancel();
          _dbUpdatesDebounceTimer = Timer(
            const Duration(milliseconds: 150),
            () {
              if (mounted) {
                if (_tabController.index == 0) {
                  _fetchSales();
                } else if (_tabController.index == 1) {
                  _fetchPurchases();
                } else {
                  _fetchSales();
                  _fetchPurchases();
                }
              }
            },
          );
        });
  }

  void _loadData() {
    if (_tabController.index == 0) {
      _fetchSales();
    } else if (_tabController.index == 1) {
      _fetchPurchases();
    } else {
      _fetchSales();
      _fetchPurchases();
    }
  }

  Future<void> _fetchSales() async {
    final token = ++_salesQueryToken;
    if (mounted) setState(() => _isLoadingSales = true);
    try {
      final db = ref.read(databaseProvider);
      final data = await _fetchSalesData(db);
      if (mounted && token == _salesQueryToken) {
        setState(() {
          _cachedSalesData = data;
        });
      }
    } catch (e) {
      debugPrint('Error loading sales data: $e');
    } finally {
      if (mounted && token == _salesQueryToken) {
        setState(() => _isLoadingSales = false);
      }
    }
  }

  Future<void> _fetchPurchases() async {
    final token = ++_purchaseQueryToken;
    if (mounted) setState(() => _isLoadingPurchases = true);
    try {
      final db = ref.read(databaseProvider);
      final data = await _fetchPurchaseData(db);
      if (mounted && token == _purchaseQueryToken) {
        setState(() {
          _cachedPurchaseData = data;
        });
      }
    } catch (e) {
      debugPrint('Error loading purchases data: $e');
    } finally {
      if (mounted && token == _purchaseQueryToken) {
        setState(() => _isLoadingPurchases = false);
      }
    }
  }

  void _onSalesSearchChanged(String query) {
    _salesSearchDebounceTimer?.cancel();
    _salesSearchDebounceTimer = Timer(const Duration(milliseconds: 200), () {
      if (mounted) {
        setState(() {
          _salesSearchQuery = query.trim();
          _salesCurrentPage = 1;
        });
        _fetchSales();
      }
    });
  }

  void _onPurchaseSearchChanged(String query) {
    _purchaseSearchDebounceTimer?.cancel();
    _purchaseSearchDebounceTimer = Timer(const Duration(milliseconds: 200), () {
      if (mounted) {
        setState(() {
          _purchaseSearchQuery = query.trim();
          _purchaseCurrentPage = 1;
        });
        _fetchPurchases();
      }
    });
  }

  void _openSaleDetailSheet(
    Sale sale,
    List<SaleItem> items, {
    Map<int, Medicine>? medicineMap,
    Map<int, MedicineBatch>? batchMap,
  }) async {
    final db = ref.read(databaseProvider);
    final store = await db.getSettings();
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _SaleDetailModalSheet(
        sale: sale,
        items: items,
        store: store,
        db: db,
        initialMedicinesMap: medicineMap,
        initialBatchesMap: batchMap,
        onSaleUpdated: () {
          if (mounted) {
            _cachedSalesData = null;
            _fetchSales();
          }
        },
      ),
    );
  }

  Future<_ReportSalesData> _fetchSalesData(AppDatabase db) async {
    final summary = await db.getSalesSummaryForRange(
      _startDate,
      _endDate,
      query: _salesSearchQuery,
    );
    final totalPages = (summary.totalCount / 100).ceil().clamp(1, 999999);
    if (_salesCurrentPage > totalPages) {
      _salesCurrentPage = totalPages;
    }
    final offset = (_salesCurrentPage - 1) * 100;
    final sales = await db.getSalesForRangePaged(
      _startDate,
      _endDate,
      query: _salesSearchQuery,
      limit: 100,
      offset: offset,
    );
    final saleItemsMap = await db.getSaleItemsForSales(
      sales.map((s) => s.id).toList(),
    );

    final allItems = saleItemsMap.values.expand((list) => list).toList();
    final medIds = allItems.map((i) => i.medicineId).toSet().toList();
    final batchIds = allItems.map((i) => i.batchId).whereType<int>().toSet().toList();

    final medList = medIds.isNotEmpty
        ? await (db.select(db.medicines)..where((t) => t.id.isIn(medIds))).get()
        : <Medicine>[];
    final batchList = batchIds.isNotEmpty
        ? await (db.select(db.batches)..where((t) => t.id.isIn(batchIds))).get()
        : <MedicineBatch>[];

    final medicinesMap = {for (final m in medList) m.id: m};
    final batchesMap = {for (final b in batchList) b.id: b};

    return _ReportSalesData(
      sales: sales,
      saleItemsMap: saleItemsMap,
      medicinesMap: medicinesMap,
      batchesMap: batchesMap,
      grandTotal: summary.grandTotal,
      totalDiscount: summary.totalDiscount,
      totalTax: summary.totalTax,
      totalCount: summary.totalCount,
      currentPage: _salesCurrentPage,
      totalPages: totalPages,
    );
  }

  Future<_ReportPurchaseData> _fetchPurchaseData(AppDatabase db) async {
    final summary = await db.getPurchasesSummaryForRange(
      _startDate,
      _endDate,
      query: _purchaseSearchQuery,
    );
    final totalPages = (summary.totalCount / 100).ceil().clamp(1, 999999);
    if (_purchaseCurrentPage > totalPages) {
      _purchaseCurrentPage = totalPages;
    }
    final offset = (_purchaseCurrentPage - 1) * 100;
    final purchases = await db.getPurchasesForRangePaged(
      _startDate,
      _endDate,
      query: _purchaseSearchQuery,
      limit: 100,
      offset: offset,
    );
    final purchaseItemsMap = await db.getPurchaseItemsForPurchases(
      purchases.map((p) => p.id).toList(),
    );
    var supplierPayments = await db.getSupplierPaymentsForRange(
      _startDate,
      _endDate,
    );
    if (_purchaseSearchQuery.isNotEmpty) {
      final q = _purchaseSearchQuery.toLowerCase();
      supplierPayments = supplierPayments.where((sp) {
        return sp.supplierName.toLowerCase().contains(q) ||
            (sp.notes != null && sp.notes!.toLowerCase().contains(q)) ||
            'sp-${sp.id}'.contains(q) ||
            sp.id.toString().contains(q);
      }).toList();
    }

    if (_cachedSuppliersMap == null) {
      final allSuppliers = await db.getAllSuppliers();
      _cachedSuppliersMap = {for (final s in allSuppliers) s.id: s};
    }
    if (_cachedMedicinesMap == null) {
      final allMedicines = await db.getAllMedicines();
      _cachedMedicinesMap = {for (final m in allMedicines) m.id: m};
    }

    return _ReportPurchaseData(
      purchases: purchases,
      purchaseItemsMap: purchaseItemsMap,
      suppliersMap: _cachedSuppliersMap!,
      medicinesMap: _cachedMedicinesMap!,
      supplierPayments: supplierPayments,
      grandPurchased: summary.grandPurchased,
      totalOwed: summary.totalOwed,
      totalCount: summary.totalCount,
      currentPage: _purchaseCurrentPage,
      totalPages: totalPages,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dbUpdatesDebounceTimer?.cancel();
    _dbUpdatesSub?.cancel();
    _salesSearchDebounceTimer?.cancel();
    _salesSearchController.dispose();
    _purchaseSearchDebounceTimer?.cancel();
    _purchaseSearchController.dispose();
    _salesScrollController.dispose();
    _purchaseScrollController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if ((_isPrintingReport || _isDownloadingReport) && mounted) {
        setState(() {
          _isPrintingReport = false;
          _isDownloadingReport = false;
          _isLoadingSales = false;
          _isLoadingPurchases = false;
        });
      }
    }
  }

  void _applyPresetFilter(ReportDateFilter filter, {bool triggerLoad = true}) {
    final now = DateTime.now();
    DateTime start;
    switch (filter) {
      case ReportDateFilter.oneDay:
        start = DateTime(now.year, now.month, now.day);
        break;
      case ReportDateFilter.twoDays:
        start = now.subtract(const Duration(days: 2));
        break;
      case ReportDateFilter.threeDays:
        start = now.subtract(const Duration(days: 3));
        break;
      case ReportDateFilter.sevenDays:
        start = now.subtract(const Duration(days: 7));
        break;
      case ReportDateFilter.tenDays:
        start = now.subtract(const Duration(days: 10));
        break;
      case ReportDateFilter.oneMonth:
        start = DateTime(now.year, now.month - 1, now.day);
        break;
      case ReportDateFilter.oneYear:
        start = DateTime(now.year - 1, now.month, now.day);
        break;
      case ReportDateFilter.custom:
        return;
    }

    setState(() {
      _dateFilter = filter;
      _startDate = start;
      _endDate = now;
      _salesCurrentPage = 1;
      _purchaseCurrentPage = 1;
      if (triggerLoad) _loadData();
    });
  }

  String _getFilterLabel(ReportDateFilter f) {
    switch (f) {
      case ReportDateFilter.oneDay:
        return '1 Day';
      case ReportDateFilter.twoDays:
        return '2 Days';
      case ReportDateFilter.threeDays:
        return '3 Days';
      case ReportDateFilter.sevenDays:
        return '7 Days';
      case ReportDateFilter.tenDays:
        return '10 Days';
      case ReportDateFilter.oneMonth:
        return '1 Month';
      case ReportDateFilter.oneYear:
        return '1 Year';
      case ReportDateFilter.custom:
        return 'Custom';
    }
  }

  Future<void> _handlePrintReportPdf(bool isSales) async {
    if (_isPrintingReport) return;
    setState(() => _isPrintingReport = true);
    final db = ref.read(databaseProvider);

    try {
      await _exportPeriodReportPdf(
        context: context,
        db: db,
        isSales: isSales,
        downloadOnly: false,
        startDate: _startDate,
        endDate: _endDate,
        query: isSales ? _salesSearchQuery : _purchaseSearchQuery,
        isMounted: () => mounted,
      );
    } catch (e) {
      debugPrint('Print preview canceled or error: $e');
    } finally {
      if (mounted) setState(() => _isPrintingReport = false);
    }
  }

  Future<void> _handleDownloadReportPdfDirect(bool isSales) async {
    if (_isDownloadingReport) return;
    setState(() => _isDownloadingReport = true);
    final db = ref.read(databaseProvider);

    try {
      await _exportPeriodReportPdf(
        context: context,
        db: db,
        isSales: isSales,
        downloadOnly: true,
        startDate: _startDate,
        endDate: _endDate,
        query: isSales ? _salesSearchQuery : _purchaseSearchQuery,
        isMounted: () => mounted,
      );
    } catch (e) {
      if (mounted) {
        await showOperationSuccessDialog(
          context: context,
          title: 'Download Failed',
          subtitle: 'Report could not be downloaded: $e',
          isDestructive: true,
          buttonText: 'Done',
          useRootNavigator: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloadingReport = false);
    }
  }

  void _showRangeDeleteDialog(BuildContext context, bool isSales) {
    showDialog(
      context: context,
      builder: (ctx) => _RangeDeleteDialog(
        isSales: isSales,
        initialStartDate: _startDate,
        initialEndDate: _endDate,
        db: ref.read(databaseProvider),
        onDeleted: () {
          setState(() {
            _loadData();
          });
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(primaryNavIndexProvider, (prev, next) {
      if (next == 4 && prev != 4) {
        // Always reset to Sales Report -> 1 Day -> Page 1 when entering Reports & Backup primary workflow
        if (_tabController.index != 0) {
          _tabController.animateTo(0);
        }
        ref.read(reportsActiveTabIndexProvider.notifier).state = 0;

        _salesSearchDebounceTimer?.cancel();
        _salesSearchController.clear();
        _salesSearchQuery = '';
        _purchaseSearchDebounceTimer?.cancel();
        _purchaseSearchController.clear();
        _purchaseSearchQuery = '';
        _salesCurrentPage = 1;
        _purchaseCurrentPage = 1;

        // Reset to default 1 Day timeframe
        _applyPresetFilter(ReportDateFilter.oneDay, triggerLoad: true);
      }
    });

    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(gradient: AppColors.heroGradient),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(LucideIcons.arrowLeft, color: Colors.white),
          onPressed: () => navigateToPrimarySection(ref, context, 0),
        ),
        title: Text(
          'Reports and Backup',
          style: GoogleFonts.outfit(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white.withValues(alpha: 0.65),
          indicatorColor: AppColors.cyanVibrant,
          indicatorWeight: 3,
          indicatorSize: TabBarIndicatorSize.tab,
          labelStyle: GoogleFonts.outfit(
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
          tabs: const [
            Tab(text: 'Sales Report'),
            Tab(text: 'Purchasing Report'),
            Tab(text: 'Backup Data'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        physics: const ClampingScrollPhysics(),
        children: [
          // -------------------------------------------------------
          // TAB 1: SALES REPORT (§28-§34)
          // -------------------------------------------------------
          Column(
            children: [
              _buildDateRangeFilterRow(true),
              const Divider(height: 1),
              // Search Bar at Top of Sales Report (§29, §31)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: TextField(
                  controller: _salesSearchController,
                  decoration: InputDecoration(
                    hintText: 'Search by Patient, Doctor, Mobile, Invoice...',
                    prefixIcon: const Icon(LucideIcons.search, size: 18),
                    suffixIcon: _salesSearchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(LucideIcons.x, size: 16),
                            onPressed: () {
                              _salesSearchController.clear();
                              _onSalesSearchChanged('');
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    fillColor: AppColors.surface,
                    filled: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      borderSide: const BorderSide(
                        color: AppColors.primary,
                        width: 1.5,
                      ),
                    ),
                  ),
                  onChanged: _onSalesSearchChanged,
                ),
              ),

              Expanded(child: _buildSalesTabContent(currencyFormat)),
            ],
          ),

          // -------------------------------------------------------
          // TAB 2: PURCHASE REPORT (§27)
          // -------------------------------------------------------
          Column(
            children: [
              _buildDateRangeFilterRow(false),
              const Divider(height: 1),
              // Search Bar at Top of Purchasing Report (§12)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: TextField(
                  controller: _purchaseSearchController,
                  decoration: InputDecoration(
                    hintText: 'Search by Invoice/PO, Medicine, Supplier...',
                    prefixIcon: const Icon(LucideIcons.search, size: 18),
                    suffixIcon: _purchaseSearchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(LucideIcons.x, size: 16),
                            onPressed: () {
                              _purchaseSearchController.clear();
                              _onPurchaseSearchChanged('');
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    fillColor: AppColors.surface,
                    filled: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      borderSide: const BorderSide(
                        color: AppColors.primary,
                        width: 1.5,
                      ),
                    ),
                  ),
                  onChanged: _onPurchaseSearchChanged,
                ),
              ),

              Expanded(child: _buildPurchaseTabContent(currencyFormat)),
            ],
          ),

          // -------------------------------------------------------
          // TAB 3: BACKUP DATA
          // -------------------------------------------------------
          _BackupDataTabContent(onDataRestored: _loadData),
        ],
      ),
    );
  }

  Widget _buildDateRangeFilterRow(bool isSales) {
    return Container(
      color: AppColors.surface,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: ReportDateFilter.values.map((filter) {
                final isSelected = filter == _dateFilter;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(_getFilterLabel(filter)),
                    selected: isSelected,
                    onSelected: (_) {
                      if (filter == ReportDateFilter.custom) {
                        _showCustomDatePicker();
                      } else {
                        _applyPresetFilter(filter);
                      }
                    },
                    selectedColor: AppColors.primary,
                    backgroundColor: AppColors.surfaceElevated,
                    labelStyle: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isSelected
                          ? Colors.white
                          : AppColors.textSecondary,
                    ),
                    side: BorderSide(
                      color: isSelected ? AppColors.primary : AppColors.border,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.full),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: InkWell(
                    onTap: _showCustomDatePicker,
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          const Icon(
                            LucideIcons.calendar,
                            size: 13,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              'Period: ${IndianDateFormatter.formatRange(_startDate, _endDate)}',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    IconButton(
                      onPressed: () => _showRangeDeleteDialog(context, isSales),
                      icon: const Icon(
                        LucideIcons.trash2,
                        size: 17,
                        color: AppColors.error,
                      ),
                      tooltip: 'Delete',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      key: Key(
                        'btn_report_print_${isSales ? 'sales' : 'purchase'}',
                      ),
                      onPressed: _isPrintingReport
                          ? null
                          : () => _handlePrintReportPdf(isSales),
                      icon: _isPrintingReport
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.primary,
                              ),
                            )
                          : const Icon(
                              LucideIcons.printer,
                              size: 18,
                              color: AppColors.primaryDark,
                            ),
                      tooltip: 'Print',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      width: 36,
                      height: 36,
                      decoration: const BoxDecoration(
                        color: AppColors.primary,
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        key: Key(
                          'btn_report_download_${isSales ? 'sales' : 'purchase'}',
                        ),
                        onPressed: _isDownloadingReport
                            ? null
                            : () => _handleDownloadReportPdfDirect(isSales),
                        icon: _isDownloadingReport
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(
                                LucideIcons.download,
                                size: 16,
                                color: Colors.white,
                              ),
                        tooltip: 'Download',
                        padding: EdgeInsets.zero,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSalesSummaryMetrics(
    NumberFormat currencyFormat,
    _ReportSalesData data,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 320;
          return Wrap(
            alignment: isNarrow
                ? WrapAlignment.start
                : WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 4,
            children: [
              Text.rich(
                TextSpan(
                  text: 'Total Invoices: ',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSecondary,
                  ),
                  children: [
                    TextSpan(
                      text: '${data.totalCount}',
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Text.rich(
                TextSpan(
                  text: 'Grand Total: ',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSecondary,
                  ),
                  children: [
                    TextSpan(
                      text: currencyFormat.format(data.grandTotal),
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF059669),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildPurchasesSummaryMetrics(
    NumberFormat currencyFormat,
    _ReportPurchaseData data,
  ) {
    final totalSupplierPaid = data.supplierPayments.fold(
      0.0,
      (sum, sp) => sum + sp.amount,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 320;
          return Wrap(
            alignment: isNarrow
                ? WrapAlignment.start
                : WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 4,
            children: [
              Text.rich(
                TextSpan(
                  text: 'Orders Count: ',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSecondary,
                  ),
                  children: [
                    TextSpan(
                      text: '${data.totalCount}',
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Text.rich(
                TextSpan(
                  text: 'Total Purchased: ',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSecondary,
                  ),
                  children: [
                    TextSpan(
                      text: currencyFormat.format(data.grandPurchased),
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryDark,
                      ),
                    ),
                  ],
                ),
              ),
              if (totalSupplierPaid > 0)
                Text.rich(
                  TextSpan(
                    text: 'Supplier Paid: ',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                    children: [
                      TextSpan(
                        text: currencyFormat.format(totalSupplierPaid),
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.success,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildPaginationControl({
    required int currentPage,
    required int totalPages,
    required int totalCount,
    required VoidCallback onPrevious,
    required VoidCallback onNext,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      margin: const EdgeInsets.only(top: 8, bottom: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.border, width: 1.1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          OutlinedButton.icon(
            onPressed: currentPage > 1 ? onPrevious : null,
            icon: const Icon(LucideIcons.chevronLeft, size: 15),
            label: Text(
              'Prev',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.primaryDark,
              disabledForegroundColor: AppColors.textMuted.withValues(
                alpha: 0.35,
              ),
              side: BorderSide(
                color: currentPage > 1
                    ? AppColors.primaryLight
                    : AppColors.border,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
          ),
          Flexible(
            child: Text(
              'Page $currentPage of $totalPages ($totalCount total)',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          OutlinedButton.icon(
            onPressed: currentPage < totalPages ? onNext : null,
            icon: Text(
              'Next',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            label: const Icon(LucideIcons.chevronRight, size: 15),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.primaryDark,
              disabledForegroundColor: AppColors.textMuted.withValues(
                alpha: 0.35,
              ),
              side: BorderSide(
                color: currentPage < totalPages
                    ? AppColors.primaryLight
                    : AppColors.border,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
          ),
        ],
      ),
    );
  }

  void _showCustomDatePicker() async {
    final picked = await IndianDateFormatter.showIndianDateRangeDialog(
      context: context,
      initialStart: _startDate,
      initialEnd: _endDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );

    if (picked != null) {
      setState(() {
        _dateFilter = ReportDateFilter.custom;
        _startDate = picked.start;
        _endDate = picked.end;
        _salesCurrentPage = 1;
        _purchaseCurrentPage = 1;
      });
      _loadData();
    }
  }

  Widget _buildSalesTabContent(NumberFormat currencyFormat) {
    if (_isLoadingSales && _cachedSalesData == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final data = _cachedSalesData;
    final sales = data?.sales ?? [];
    if (sales.isEmpty) {
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 150),
        child: EmptyStateView(
          key: ValueKey('empty_sales_${_dateFilter.name}_$_salesSearchQuery'),
          icon: LucideIcons.receipt,
          title: _salesSearchQuery.isNotEmpty
              ? 'No Matching Sales'
              : 'No Sales in Selected Period',
          description: _salesSearchQuery.isNotEmpty
              ? 'No sales found matching "$_salesSearchQuery" in this date range.'
              : 'No sales completed between ${DateFormat('dd MMM').format(_startDate)} and ${DateFormat('dd MMM').format(_endDate)}.',
        ),
      );
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 150),
      child: Column(
        key: ValueKey(
          'sales_col_${_dateFilter.name}_${_startDate.millisecondsSinceEpoch}_p$_salesCurrentPage',
        ),
        children: [
          SizedBox(
            height: 2,
            child: _isLoadingSales
                ? const LinearProgressIndicator(
                    minHeight: 2,
                    color: AppColors.primary,
                  )
                : const SizedBox.shrink(),
          ),
          _buildSalesSummaryMetrics(currencyFormat, data!),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 140),
              transitionBuilder: (child, animation) {
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position:
                        Tween<Offset>(
                          begin: const Offset(0.0, 0.015),
                          end: Offset.zero,
                        ).animate(
                          CurvedAnimation(
                            parent: animation,
                            curve: Curves.easeOutCubic,
                          ),
                        ),
                    child: child,
                  ),
                );
              },
              child: ListView.builder(
                controller: _salesScrollController,
                key: ValueKey(
                  'sales_list_${_salesSearchQuery}_p$_salesCurrentPage',
                ),
                padding: const EdgeInsets.all(16),
                physics: const BouncingScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: sales.length + 1,
                itemBuilder: (context, idx) {
                  if (idx == sales.length) {
                    return _buildPaginationControl(
                      currentPage: data.currentPage,
                      totalPages: data.totalPages,
                      totalCount: data.totalCount,
                      onPrevious: () {
                        if (_salesCurrentPage > 1) {
                          HapticFeedback.lightImpact();
                          setState(() => _salesCurrentPage--);
                          _fetchSales();
                          if (_salesScrollController.hasClients) {
                            _salesScrollController.jumpTo(0);
                          }
                        }
                      },
                      onNext: () {
                        if (_salesCurrentPage < data.totalPages) {
                          HapticFeedback.lightImpact();
                          setState(() => _salesCurrentPage++);
                          _fetchSales();
                          if (_salesScrollController.hasClients) {
                            _salesScrollController.jumpTo(0);
                          }
                        }
                      },
                    );
                  }
                  final sale = sales[idx];
                  final items = data.saleItemsMap[sale.id] ?? const [];
                  final hasPatientInfo =
                      (sale.patientName != null &&
                          sale.patientName!.trim().isNotEmpty) ||
                      (sale.patientMobile != null &&
                          sale.patientMobile!.trim().isNotEmpty) ||
                      (sale.doctorName != null &&
                          sale.doctorName!.trim().isNotEmpty);

                  return RepaintBoundary(
                    key: ValueKey(sale.id),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: TactileCard(
                        onTap: () => _openSaleDetailSheet(
                          sale,
                          items,
                          medicineMap: data.medicinesMap,
                          batchMap: data.batchesMap,
                        ),
                        padding: const EdgeInsets.all(14),
                        color: idx.isOdd
                            ? const Color(0xFFF0FDF4).withValues(alpha: 0.5)
                            : Colors.white,
                        border: Border.all(
                          color: idx.isOdd
                              ? AppColors.primaryLight.withValues(alpha: 0.25)
                              : AppColors.border,
                          width: 1.1,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      LucideIcons.receipt,
                                      size: 16,
                                      color: AppColors.primary,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      sale.invoiceNumber,
                                      style: GoogleFonts.outfit(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                                Text(
                                  currencyFormat.format(sale.grandTotal),
                                  style: GoogleFonts.outfit(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              DateFormat('dd MMM yyyy, hh:mm a')
                                  .format(sale.createdAt),
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            if (hasPatientInfo) ...[
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.background,
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.sm,
                                  ),
                                  border: Border.all(color: AppColors.border),
                                ),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (sale.patientName != null &&
                                        sale.patientName!.trim().isNotEmpty)
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            LucideIcons.user,
                                            size: 12,
                                            color: AppColors.textSecondary,
                                          ),
                                          const SizedBox(width: 4),
                                          Flexible(
                                            child: Text(
                                              sale.patientMobile != null &&
                                                      sale.patientMobile!
                                                          .trim()
                                                          .isNotEmpty
                                                  ? '${sale.patientName!} (${sale.patientMobile})'
                                                  : sale.patientName!,
                                              style: GoogleFonts.inter(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    if (sale.doctorName != null &&
                                        sale.doctorName!.trim().isNotEmpty)
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            LucideIcons.stethoscope,
                                            size: 12,
                                            color: AppColors.primary,
                                          ),
                                          const SizedBox(width: 4),
                                          Flexible(
                                            child: Text(
                                              'Dr. ${sale.doctorName}',
                                              style: GoogleFonts.inter(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.primaryDark,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${items.length} ${items.length == 1 ? "medicine" : "medicines"} purchased',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    color: AppColors.textMuted,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Row(
                                  children: [
                                    Text(
                                      'View Details',
                                      style: GoogleFonts.inter(
                                        fontSize: 11.5,
                                        color: AppColors.primaryDark,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(width: 3),
                                    const Icon(
                                      LucideIcons.chevronRight,
                                      size: 13,
                                      color: AppColors.primaryDark,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPurchaseTabContent(NumberFormat currencyFormat) {
    if (_isLoadingPurchases && _cachedPurchaseData == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final data = _cachedPurchaseData;
    final purchases = data?.purchases ?? [];
    final payments = data?.supplierPayments ?? [];
    if (purchases.isEmpty && payments.isEmpty) {
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 150),
        child: EmptyStateView(
          key: ValueKey(
            'empty_purchases_${_dateFilter.name}_$_purchaseSearchQuery',
          ),
          icon: LucideIcons.truck,
          title: 'No Purchasing Records in Selected Period',
          description: 'No purchase orders or supplier payments completed in this date range.',
        ),
      );
    }

    final List<_PurchasingReportEntry> entries = [
      ...purchases.map((p) => _PurchaseReportEntry(p)),
      ...payments.map((sp) => _SupplierPaymentReportEntry(sp)),
    ]..sort((a, b) => b.date.compareTo(a.date));

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 150),
      child: Column(
        key: ValueKey(
          'purchases_col_${_dateFilter.name}_${_startDate.millisecondsSinceEpoch}_p$_purchaseCurrentPage',
        ),
        children: [
          SizedBox(
            height: 2,
            child: _isLoadingPurchases
                ? const LinearProgressIndicator(
                    minHeight: 2,
                    color: AppColors.primary,
                  )
                : const SizedBox.shrink(),
          ),
          _buildPurchasesSummaryMetrics(currencyFormat, data!),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 140),
              transitionBuilder: (child, animation) {
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position:
                        Tween<Offset>(
                          begin: const Offset(0.0, 0.015),
                          end: Offset.zero,
                        ).animate(
                          CurvedAnimation(
                            parent: animation,
                            curve: Curves.easeOutCubic,
                          ),
                        ),
                    child: child,
                  ),
                );
              },
              child: ListView.builder(
                controller: _purchaseScrollController,
                key: ValueKey(
                  'purchases_list_${_purchaseSearchQuery}_p$_purchaseCurrentPage',
                ),
                padding: const EdgeInsets.all(16),
                physics: const BouncingScrollPhysics(),
                itemCount: entries.length + 1,
                itemBuilder: (context, idx) {
                  if (idx == entries.length) {
                    if (data.totalCount == 0 && data.totalPages <= 1) {
                      return const SizedBox(height: 16);
                    }
                    return _buildPaginationControl(
                      currentPage: data.currentPage,
                      totalPages: data.totalPages,
                      totalCount: data.totalCount,
                      onPrevious: () {
                        if (_purchaseCurrentPage > 1) {
                          HapticFeedback.lightImpact();
                          setState(() => _purchaseCurrentPage--);
                          _fetchPurchases();
                          if (_purchaseScrollController.hasClients) {
                            _purchaseScrollController.jumpTo(0);
                          }
                        }
                      },
                      onNext: () {
                        if (_purchaseCurrentPage < data.totalPages) {
                          HapticFeedback.lightImpact();
                          setState(() => _purchaseCurrentPage++);
                          _fetchPurchases();
                          if (_purchaseScrollController.hasClients) {
                            _purchaseScrollController.jumpTo(0);
                          }
                        }
                      },
                    );
                  }
                  final entry = entries[idx];
                  if (entry is _PurchaseReportEntry) {
                    final p = entry.purchase;
                    final supp = data.suppliersMap[p.supplierId];
                    final items = data.purchaseItemsMap[p.id] ?? const [];
                    final hasPending = p.amountOwed > 0.01;
                    return RepaintBoundary(
                      key: ValueKey('purchase_${p.id}'),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: TactileCard(
                          padding: const EdgeInsets.all(14),
                          color: idx.isOdd
                              ? const Color(0xFFF8FAFC)
                              : Colors.white,
                          border: Border.all(
                            color: idx.isOdd
                                ? const Color(0xFFE2E8F0)
                                : const Color(0xFFEAEEF4),
                            width: 1.1,
                          ),
                          onTap: () {
                            showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              backgroundColor: Colors.transparent,
                              builder: (sheetCtx) =>
                                  _PurchaseReportDetailModalSheet(
                                    purchase: p,
                                    supplier: supp,
                                    db: ref.read(databaseProvider),
                                  ),
                            );
                          },
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      supp?.name ?? 'Supplier #${p.supplierId}',
                                      style: GoogleFonts.outfit(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    currencyFormat.format(p.totalAmount),
                                    style: GoogleFonts.outfit(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.primaryDark,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${DateFormat('dd MMM yyyy').format(p.purchaseDate)} • Inv: ${p.invoiceNumber}',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 10),
                              const Divider(height: 1),
                              const SizedBox(height: 8),
                              Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                runSpacing: 4,
                                children: [
                                  Text(
                                    'Paid: ${currencyFormat.format(p.amountPaid)}',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.success,
                                    ),
                                  ),
                                  Text(
                                    'Amount Pending: ${currencyFormat.format(p.amountOwed)}',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: hasPending
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      color: hasPending
                                          ? AppColors.error
                                          : AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  Text(
                                    '${items.length} ${items.length == 1 ? "medicine" : "medicines"} • Tap to view',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      color: AppColors.textMuted,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  const Icon(
                                    LucideIcons.chevronRight,
                                    size: 13,
                                    color: AppColors.textMuted,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  } else if (entry is _SupplierPaymentReportEntry) {
                    final sp = entry.payment;
                    final supp = data.suppliersMap[sp.supplierId];
                    return RepaintBoundary(
                      key: ValueKey('supplier_payment_${sp.id}'),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: TactileCard(
                          padding: const EdgeInsets.all(14),
                          color: const Color(0xFFF0FDF4),
                          border: Border.all(
                            color: const Color(0xFFBBF7D0),
                            width: 1.1,
                          ),
                          onTap: () {
                            showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              backgroundColor: Colors.transparent,
                              builder: (sheetCtx) =>
                                  SupplierPaymentReceiptModalSheet(
                                    payment: sp,
                                    supplier: supp,
                                    db: ref.read(databaseProvider),
                                  ),
                            );
                          },
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFDCFCE7),
                                            borderRadius: BorderRadius.circular(
                                              AppRadii.xs,
                                            ),
                                            border: Border.all(
                                              color: const Color(0xFF86EFAC),
                                              width: 0.8,
                                            ),
                                          ),
                                          child: Text(
                                            'SUPPLIER PAYMENT',
                                            style: GoogleFonts.inter(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w800,
                                              color: const Color(0xFF15803D),
                                              letterSpacing: 0.3,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            sp.supplierName,
                                            style: GoogleFonts.outfit(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    currencyFormat.format(sp.amount),
                                    style: GoogleFonts.outfit(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      color: const Color(0xFF15803D),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${IndianDateFormatter.format(sp.paymentDate)} • Ref: SP-${sp.id}',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              if (sp.notes != null &&
                                  sp.notes!.trim().isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  'Notes: ${sp.notes}',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontStyle: FontStyle.italic,
                                    color: AppColors.textSecondary,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                              const SizedBox(height: 10),
                              const Divider(height: 1),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Settlement Paid',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: const Color(0xFF15803D),
                                    ),
                                  ),
                                  Row(
                                    children: [
                                      Text(
                                        'Receipt & Details',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          color: AppColors.textMuted,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      const Icon(
                                        LucideIcons.chevronRight,
                                        size: 13,
                                        color: AppColors.textMuted,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _exportPeriodReportPdf({
  required BuildContext context,
  required AppDatabase db,
  required bool isSales,
  required bool downloadOnly,
  required DateTime startDate,
  required DateTime endDate,
  String query = '',
  required bool Function() isMounted,
}) async {
  final service = BackupExportService(db);
  final store = await db.getSettings();
  final periodLabel =
      '${DateFormat('dd MMM yyyy').format(startDate)} - ${DateFormat('dd MMM yyyy').format(endDate)}';

  if (isSales) {
    final allSales = await db.getSalesForRange(
      startDate,
      endDate,
      query: query,
    );
    if (allSales.isEmpty) {
      if (isMounted() && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No sales records in selected date range.'),
          ),
        );
      }
      return;
    }
    final allSaleItemsMap = await db.getSaleItemsForSales(
      allSales.map((s) => s.id).toList(),
    );
    if (downloadOnly) {
      final file = await service.downloadSalesReportPdfDirect(
        sales: allSales,
        saleItemsMap: allSaleItemsMap,
        store: store,
        periodLabel: periodLabel,
      );
      if (isMounted() && context.mounted) {
        final filename = file.path.split('/').last;
        await showOperationSuccessDialog(
          context: context,
          title: 'Download Completed',
          subtitle: 'Sales report saved successfully.\nFile: $filename',
          buttonText: 'Done',
          useRootNavigator: true,
        );
      }
    } else {
      await service.exportSalesReportPdf(
        sales: allSales,
        saleItemsMap: allSaleItemsMap,
        store: store,
        periodLabel: periodLabel,
      );
    }
    return;
  }

  final allPurchases = await db.getPurchasesForRange(
    startDate,
    endDate,
    query: query,
  );
  final allItemsMap = await db.getPurchaseItemsForPurchases(
    allPurchases.map((p) => p.id).toList(),
  );
  var allPayments = await db.getSupplierPaymentsForRange(startDate, endDate);
  if (query.isNotEmpty) {
    final q = query.toLowerCase();
    allPayments = allPayments.where((sp) {
      return sp.supplierName.toLowerCase().contains(q) ||
          (sp.notes != null && sp.notes!.toLowerCase().contains(q)) ||
          'sp-${sp.id}'.contains(q) ||
          sp.id.toString().contains(q);
    }).toList();
  }
  if (allPurchases.isEmpty && allPayments.isEmpty) {
    if (isMounted() && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No purchase or payment records in selected date range.',
          ),
        ),
      );
    }
    return;
  }
  final allSuppliers = await db.getAllSuppliers();
  final suppliersMap = {for (final s in allSuppliers) s.id: s};

  if (downloadOnly) {
    final file = await service.downloadPurchasesReportPdfDirect(
      purchases: allPurchases,
      purchaseItemsMap: allItemsMap,
      suppliersMap: suppliersMap,
      store: store,
      periodLabel: periodLabel,
      supplierPayments: allPayments,
    );
    if (isMounted() && context.mounted) {
      final filename = file.path.split('/').last;
      await showOperationSuccessDialog(
        context: context,
        title: 'Download Completed',
        subtitle: 'Purchase report saved successfully.\nFile: $filename',
        buttonText: 'Done',
        useRootNavigator: true,
      );
    }
  } else {
    await service.exportPurchasesReportPdf(
      purchases: allPurchases,
      purchaseItemsMap: allItemsMap,
      suppliersMap: suppliersMap,
      store: store,
      periodLabel: periodLabel,
      supplierPayments: allPayments,
    );
  }
}

class _BackupDataTabContent extends ConsumerStatefulWidget {
  final VoidCallback onDataRestored;

  const _BackupDataTabContent({required this.onDataRestored});

  @override
  ConsumerState<_BackupDataTabContent> createState() =>
      _BackupDataTabContentState();
}

class _BackupDataTabContentState extends ConsumerState<_BackupDataTabContent> {
  bool _isExporting = false;
  bool _isSharing = false;
  bool _isRestoring = false;
  bool _isAutoBackupRunning = false;
  bool _isDownloadingSalesTimeFrame = false;
  bool _isDownloadingPurchaseTimeFrame = false;

  Future<void> _downloadTimeFrameReport({required bool isSales}) async {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final preset = await showDialog<({DateTime start, DateTime end})>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(
          isSales
              ? 'Select Time Frame — Sales Report (PDF)'
              : 'Select Time Frame — Purchasing Report (PDF)',
          style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Plain black-and-white ink-saving PDF will be saved to Downloads.',
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 10),
            ListTile(
              dense: true,
              leading: const Icon(LucideIcons.calendarDays, size: 18),
              title: const Text('Today'),
              onTap: () => Navigator.of(
                dialogCtx,
              ).pop((start: todayStart, end: now)),
            ),
            ListTile(
              dense: true,
              leading: const Icon(LucideIcons.calendarRange, size: 18),
              title: const Text('Last 7 Days'),
              onTap: () => Navigator.of(
                dialogCtx,
              ).pop((start: now.subtract(const Duration(days: 7)), end: now)),
            ),
            ListTile(
              dense: true,
              leading: const Icon(LucideIcons.calendarRange, size: 18),
              title: const Text('Last 30 Days'),
              onTap: () => Navigator.of(
                dialogCtx,
              ).pop((start: now.subtract(const Duration(days: 30)), end: now)),
            ),
            ListTile(
              dense: true,
              leading: const Icon(LucideIcons.calendarClock, size: 18),
              title: const Text('Last 1 Year'),
              onTap: () => Navigator.of(dialogCtx).pop((
                start: DateTime(now.year - 1, now.month, now.day),
                end: now,
              )),
            ),
            ListTile(
              dense: true,
              leading: const Icon(LucideIcons.slidersHorizontal, size: 18),
              title: const Text('Custom Date Range'),
              onTap: () async {
                final picked =
                    await IndianDateFormatter.showIndianDateRangeDialog(
                      context: dialogCtx,
                      initialStart: now.subtract(const Duration(days: 30)),
                      initialEnd: now,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2035),
                    );
                if (picked != null && dialogCtx.mounted) {
                  Navigator.of(
                    dialogCtx,
                  ).pop((start: picked.start, end: picked.end));
                }
              },
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (preset == null || !mounted) return;

    setState(() {
      if (isSales) {
        _isDownloadingSalesTimeFrame = true;
      } else {
        _isDownloadingPurchaseTimeFrame = true;
      }
    });
    try {
      await _exportPeriodReportPdf(
        context: context,
        db: ref.read(databaseProvider),
        isSales: isSales,
        downloadOnly: true,
        startDate: preset.start,
        endDate: preset.end,
        isMounted: () => mounted,
      );
    } catch (e) {
      if (mounted) {
        await showOperationSuccessDialog(
          context: context,
          title: 'Download Failed',
          subtitle: 'Report could not be downloaded: $e',
          isDestructive: true,
          buttonText: 'Done',
          useRootNavigator: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          if (isSales) {
            _isDownloadingSalesTimeFrame = false;
          } else {
            _isDownloadingPurchaseTimeFrame = false;
          }
        });
      }
    }
  }

  Future<void> _handleDownloadBackup() async {
    setState(() => _isExporting = true);
    final db = ref.read(databaseProvider);
    final service = BackupExportService(db);
    try {
      final file = await service.downloadBackupToFile();
      if (mounted) {
        await showOperationSuccessDialog(
          context: context,
          title: 'Backup Downloaded',
          subtitle:
              'Saved successfully to Downloads folder:\n${file.split('/').last}',
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Backup download failed: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _handleShareBackup() async {
    setState(() => _isSharing = true);
    final db = ref.read(databaseProvider);
    final service = BackupExportService(db);
    try {
      final path = await service.createAndShareBackup();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Backup ready: ${path.split('/').last}'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Backup share failed: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  Future<void> _handleRestoreBackup() async {
    final db = ref.read(databaseProvider);
    final lic = await LicenseManager.checkLicense(db);
    if (!lic.isAccessPermitted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Backup restore is disabled. An active license or trial is required.',
            ),
            backgroundColor: AppColors.error,
          ),
        );
      }
      return;
    }

    List<PlatformFile> files = [];
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json', 'db'],
      );
    } catch (_) {
      try {
        files = await FilePicker.pickFiles(type: FileType.any);
      } catch (_) {}
    }

    if (files.isEmpty) {
      return;
    }

    final picked = files.first;
    final content = await BackupExportService.extractContentFromPlatformFile(
      picked,
    );

    if (content == null || content.trim().isEmpty) {
      return;
    }

    final fileName = picked.name;

    setState(() => _isRestoring = true);

    Map<String, dynamic> parsedData;
    try {
      // Decode and verify checksum in background isolate via pure top-level compute worker
      parsedData = await BackupExportService.decodeAndVerifyInIsolate(content);
    } catch (e, st) {
      debugPrint('Backup validation error: $e\n$st');
      if (mounted) {
        setState(() => _isRestoring = false);
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.xl),
            ),
            title: Row(
              children: [
                const Icon(
                  LucideIcons.alertTriangle,
                  color: AppColors.error,
                  size: 22,
                ),
                const SizedBox(width: 8),
                Text(
                  'Restore Failed',
                  style: GoogleFonts.outfit(
                    fontWeight: FontWeight.w700,
                    color: AppColors.error,
                  ),
                ),
              ],
            ),
            content: Text(
              e is FormatException
                  ? e.message
                  : 'The selected backup file is corrupted or incomplete.',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textPrimary,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
      return;
    }

    if (!mounted) return;
    setState(() => _isRestoring = false);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Row(
          children: [
            const Icon(
              LucideIcons.refreshCw,
              color: AppColors.primaryDark,
              size: 24,
            ),
            const SizedBox(width: 8),
            Text(
              'Confirm Restore',
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Verified backup: "$fileName"',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '• Medicines: ${parsedData['medicines']}',
                    style: GoogleFonts.inter(fontSize: 12),
                  ),
                  Text(
                    '• Batches: ${parsedData['batches']}',
                    style: GoogleFonts.inter(fontSize: 12),
                  ),
                  Text(
                    '• Sales Invoices: ${parsedData['sales']}',
                    style: GoogleFonts.inter(fontSize: 12),
                  ),
                  Text(
                    '• Purchase Orders: ${parsedData['purchases']}',
                    style: GoogleFonts.inter(fontSize: 12),
                  ),
                  if (parsedData['exportedAt'] != null)
                    Text(
                      '• Backup Date: ${parsedData['exportedAt']}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.3),
                ),
              ),
              child: Text(
                'WARNING: Restoring will overwrite existing tables with data from this file. This action cannot be undone.',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.error,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Restore & Overwrite'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isRestoring = true);
    try {
      final db = ref.read(databaseProvider);
      await db.restoreBackupPayload(
        parsedData['payload'] as Map<String, dynamic>,
      );

      // Invalidate all Riverpod providers
      ref.invalidate(cartProvider);
      ref.invalidate(medicinesWithStockStreamProvider);
      ref.invalidate(activeMedicinesStreamProvider);
      ref.invalidate(sellMedicinesStreamProvider);
      ref.invalidate(purchaseMedicinesStreamProvider);
      ref.invalidate(batchesForSellingStreamProvider);
      ref.invalidate(storageMedicinesStreamProvider);
      ref.invalidate(storageSectionCountsStreamProvider);
      ref.invalidate(allBatchesWithMedicineStreamProvider);
      ref.invalidate(allStandaloneExpiryRecordsStreamProvider);
      ref.invalidate(recentTenBatchesStreamProvider);
      ref.invalidate(dashboardRecentMedicinesProvider);
      ref.invalidate(recentActivitiesStreamProvider);
      ref.invalidate(businessOverviewStatsProvider);
      ref.invalidate(notificationCountsStreamProvider);
      ref.invalidate(unseenNotificationCountsStreamProvider);
      ref.invalidate(seenReminderKeysStreamProvider);
      ref.invalidate(supplierSummariesStreamProvider);
      ref.invalidate(storeSettingsStreamProvider);
      ref.invalidate(ownerSignatureStreamProvider);
      ref.invalidate(pendingAiSessionsProvider);

      final restoredSettings = await db.getSettings();
      await AutoBackupManager.configureSchedule(
        enabled: restoredSettings.autoBackupEnabled,
        intervalHours: restoredSettings.autoBackupIntervalHours,
      );

      widget.onDataRestored();

      // Check restored security state
      final isPasswordEnabled = await db.isPasswordProtectionEnabled();
      final rec = await db.getRecoveryInfo();
      ref.read(passwordProtectionEnabledProvider.notifier).state =
          isPasswordEnabled;
      ref.read(recoveryInfoProvider.notifier).state = rec;

      if (mounted) {
        await showOperationSuccessDialog(
          context: context,
          title: 'Database Restored Successfully',
          subtitle: 'All medicines, inventory batches, and transactions have been successfully restored.',
        );

        if (isPasswordEnabled) {
          ref.read(authUnlockedProvider.notifier).state = false;
        } else {
          ref.read(authUnlockedProvider.notifier).state = true;
        }
      }
    } catch (e, st) {
      debugPrint('Database restore execution error: $e\n$st');
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.xl),
            ),
            title: Row(
              children: [
                const Icon(
                  LucideIcons.alertTriangle,
                  color: AppColors.error,
                  size: 22,
                ),
                const SizedBox(width: 8),
                Text(
                  'Restore Failed',
                  style: GoogleFonts.outfit(
                    fontWeight: FontWeight.w700,
                    color: AppColors.error,
                  ),
                ),
              ],
            ),
            content: Text(
              'The backup was validated, but the database could not be restored. No existing data was changed.',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textPrimary,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isRestoring = false);
    }
  }

  Future<void> _triggerImmediateAutoBackup() async {
    setState(() => _isAutoBackupRunning = true);
    try {
      final db = ref.read(databaseProvider);
      final service = BackupExportService(db);
      final file = await service.performAutomaticBackup();

      final settings = ref.read(storeSettingsStreamProvider).asData?.value;
      if (settings != null && settings.autoBackupEnabled) {
        await AutoBackupManager.configureSchedule(
          enabled: true,
          intervalHours: settings.autoBackupIntervalHours,
        );
      }

      if (mounted) {
        await showOperationSuccessDialog(
          context: context,
          title: 'Auto-Backup Completed',
          subtitle:
              'Saved directly to Downloads folder:\n${file.path.split('/').last}',
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Auto-backup error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isAutoBackupRunning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(storeSettingsStreamProvider);
    final settings = settingsAsync.asData?.value;
    final isAutoEnabled = settings?.autoBackupEnabled ?? true;
    final currentInterval = settings?.autoBackupIntervalHours ?? -5;

    const intervalOptions = [
      (label: '5 Minutes', hours: -5),
      (label: '1 Minute', hours: 0),
      (label: '1 Hour', hours: 1),
      (label: '6 Hours', hours: 6),
      (label: '12 Hours', hours: 12),
      (label: '1 Day', hours: 24),
      (label: '2 Days', hours: 48),
      (label: '7 Days', hours: 168),
    ];

    final bottomNavPadding = MediaQuery.viewPaddingOf(context).bottom;

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomNavPadding + 88),
      physics: const BouncingScrollPhysics(),
      children: [
        // -------------------------------------------------------------
        // CARD 1: FULL DATABASE BACKUP
        // -------------------------------------------------------------
        TactileCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                    child: const Icon(
                      LucideIcons.database,
                      color: AppColors.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Full Database Backup',
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Tamper-evident JSON snapshot with SHA-256 integrity check.',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    const Icon(
                      LucideIcons.shieldCheck,
                      size: 14,
                      color: AppColors.success,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Medicines • Batches • Sales • Purchases • Suppliers • Settings',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              // Button 1: Download Data Backup (Saves directly to Downloads without Share Sheet)
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _isExporting ? null : _handleDownloadBackup,
                  icon: _isExporting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(LucideIcons.download, size: 16),
                  label: Text(
                    _isExporting
                        ? 'Saving to Downloads...'
                        : 'Download Data Backup',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Button 2: Share Data Backup (Invokes native Android Share Sheet)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _isSharing ? null : _handleShareBackup,
                  icon: _isSharing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(LucideIcons.share2, size: 16),
                  label: Text(
                    _isSharing ? 'Preparing Share...' : 'Share Data Backup',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primaryDark,
                    side: const BorderSide(
                      color: AppColors.primary,
                      width: 1.5,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // -------------------------------------------------------------
        // CARD 2: RESTORE DATABASE
        // -------------------------------------------------------------
        TactileCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppColors.warningBg,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                    child: const Icon(
                      LucideIcons.refreshCw,
                      color: AppColors.warning,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Restore From Backup',
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Restore all records from a verified .json backup file.',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.warningBg,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(
                    color: AppColors.warning.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      LucideIcons.alertTriangle,
                      size: 15,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Restoring will replace current tables with data from the selected backup. Please verify your file before confirming.',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w500,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Builder(
                builder: (context) {
                  final licenseState = ref.watch(licenseStateProvider);
                  final canRestore = licenseState.isAccessPermitted;

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _isRestoring
                              ? null
                              : () => _handleRestoreBackup(),
                          icon: _isRestoring
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(
                                  canRestore
                                      ? LucideIcons.uploadCloud
                                      : LucideIcons.lock,
                                  size: 16,
                                ),
                          label: Text(
                            _isRestoring
                                ? 'Verifying & Restoring...'
                                : canRestore
                                ? 'Select File & Restore'
                                : 'Restore Backup [LOCKED]',
                            style: GoogleFonts.outfit(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: canRestore
                                  ? AppColors.primaryDark
                                  : AppColors.textSecondary,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: canRestore
                                ? AppColors.primaryDark
                                : AppColors.textSecondary,
                            side: BorderSide(
                              color: canRestore
                                  ? AppColors.primary
                                  : AppColors.border,
                              width: 1.5,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(AppRadii.md),
                            ),
                            backgroundColor: canRestore
                                ? Colors.transparent
                                : Colors.grey.withValues(alpha: 0.08),
                          ),
                        ),
                      ),
                      if (!canRestore) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Available after full activation',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // -------------------------------------------------------------
        // CARD 3: AUTOMATIC BACKGROUND BACKUP
        // -------------------------------------------------------------
        TactileCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: AppColors.successBg,
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                        child: const Icon(
                          LucideIcons.clock,
                          color: AppColors.success,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Automatic Backup',
                            style: GoogleFonts.outfit(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isAutoEnabled
                                ? 'Scheduled in background'
                                : 'Disabled',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isAutoEnabled
                                  ? AppColors.success
                                  : AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Switch(
                    value: isAutoEnabled,
                    activeThumbColor: AppColors.primary,
                    onChanged: (val) async {
                      final db = ref.read(databaseProvider);
                      await db.updateSettings(
                        StoreSettingsCompanion(autoBackupEnabled: Value(val)),
                      );
                      await AutoBackupManager.configureSchedule(
                        enabled: val,
                        intervalHours: currentInterval,
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Saves an updated copy on schedule without consuming unnecessary disk storage. Overwrites a single file.',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    const Icon(
                      LucideIcons.fileCode,
                      size: 14,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Target: Pharma Pro Plus Automatic Backup.json',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Backup Interval',
                style: GoogleFonts.outfit(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: intervalOptions.map((opt) {
                  final isSelected = currentInterval == opt.hours;
                  return ChoiceChip(
                    label: Text(opt.label),
                    selected: isSelected,
                    onSelected: isAutoEnabled
                        ? (selected) async {
                            if (!selected) return;
                            final db = ref.read(databaseProvider);
                            await db.updateSettings(
                              StoreSettingsCompanion(
                                autoBackupIntervalHours: Value(opt.hours),
                              ),
                            );
                            await AutoBackupManager.configureSchedule(
                              enabled: true,
                              intervalHours: opt.hours,
                            );
                          }
                        : null,
                    selectedColor: AppColors.primary,
                    backgroundColor: AppColors.surfaceElevated,
                    labelStyle: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isSelected
                          ? Colors.white
                          : (isAutoEnabled
                                ? AppColors.textPrimary
                                : AppColors.textMuted),
                    ),
                    side: BorderSide(
                      color: isSelected ? AppColors.primary : AppColors.border,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.full),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Last Auto-Backup',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        settings?.lastBackupTime != null
                            ? DateFormat('dd MMM yyyy, hh:mm a')
                                  .format(settings!.lastBackupTime!)
                            : 'Never',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  OutlinedButton.icon(
                    onPressed: _isAutoBackupRunning
                        ? null
                        : _triggerImmediateAutoBackup,
                    icon: _isAutoBackupRunning
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(LucideIcons.playCircle, size: 14),
                    label: Text(
                      _isAutoBackupRunning ? 'Backing up...' : 'Run Now',
                      style: GoogleFonts.outfit(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.full),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    const Icon(
                      LucideIcons.hardDrive,
                      size: 13,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Single Auto Override Destination: Downloads/Pharma Pro Plus Automatic Backup ${DateFormat('yyyy-MM-dd').format(DateTime.now())}.json',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Card 4: Time-Frame Ink-Saving Black & White PDF Reports
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(color: AppColors.border),
            boxShadow: AppShadows.soft,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                    child: const Icon(
                      LucideIcons.fileText,
                      color: AppColors.primary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Time-Frame PDF Reports',
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'Download plain black-and-white reports by custom period',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  key: const Key('btn_download_timeframe_sales_report'),
                  onPressed: _isDownloadingSalesTimeFrame
                      ? null
                      : () => _downloadTimeFrameReport(isSales: true),
                  icon: _isDownloadingSalesTimeFrame
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(LucideIcons.download, size: 16),
                  label: Text(
                    _isDownloadingSalesTimeFrame
                        ? 'Preparing Sales PDF...'
                        : 'Download Sales Report (PDF)',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('btn_download_timeframe_purchase_report'),
                  onPressed: _isDownloadingPurchaseTimeFrame
                      ? null
                      : () => _downloadTimeFrameReport(isSales: false),
                  icon: _isDownloadingPurchaseTimeFrame
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(LucideIcons.download, size: 16),
                  label: Text(
                    _isDownloadingPurchaseTimeFrame
                        ? 'Preparing Purchasing PDF...'
                        : 'Download Purchasing Report (PDF)',
                    style: GoogleFonts.outfit(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primaryDark,
                    side: const BorderSide(
                      color: AppColors.primary,
                      width: 1.5,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// -------------------------------------------------------------
// DETAILED SALE VIEW WITH RECEIPT DOWNLOAD (§30, §32, §33)
// -------------------------------------------------------------

class _SaleDetailModalSheet extends ConsumerStatefulWidget {
  final Sale sale;
  final List<SaleItem> items;
  final StoreSetting store;
  final AppDatabase db;
  final Map<int, Medicine>? initialMedicinesMap;
  final Map<int, MedicineBatch>? initialBatchesMap;
  final VoidCallback? onSaleUpdated;

  const _SaleDetailModalSheet({
    required this.sale,
    required this.items,
    required this.store,
    required this.db,
    this.initialMedicinesMap,
    this.initialBatchesMap,
    this.onSaleUpdated,
  });

  @override
  ConsumerState<_SaleDetailModalSheet> createState() =>
      _SaleDetailModalSheetState();
}

class _SaleDetailModalSheetState extends ConsumerState<_SaleDetailModalSheet>
    with WidgetsBindingObserver {
  late Sale _sale;
  late List<SaleItem> _items;
  bool _isPrinting = false;
  bool _isDownloading = false;
  bool _isSendingSms = false;
  bool _isSendingWhatsApp = false;
  String? _customerMobile;
  Map<int, Medicine> _medicinesMap = {};
  Map<int, MedicineBatch> _batchesMap = {};

  @override
  void initState() {
    super.initState();
    _sale = widget.sale;
    _items = List<SaleItem>.from(widget.items);
    _customerMobile = _sale.patientMobile?.trim();
    if (widget.initialMedicinesMap != null) {
      _medicinesMap = Map.from(widget.initialMedicinesMap!);
    }
    if (widget.initialBatchesMap != null) {
      _batchesMap = Map.from(widget.initialBatchesMap!);
    }
    WidgetsBinding.instance.addObserver(this);
    _loadMissingMetadata();
  }

  Future<void> _loadMissingMetadata({bool forceRefresh = false}) async {
    try {
      final medIds = _items.map((i) => i.medicineId).toSet().toList();
      final batchIds =
          _items.map((i) => i.batchId).whereType<int>().toSet().toList();

      final targetMedIds = forceRefresh
          ? medIds
          : medIds.where((id) => !_medicinesMap.containsKey(id)).toList();
      final targetBatchIds = forceRefresh
          ? batchIds
          : batchIds.where((id) => !_batchesMap.containsKey(id)).toList();

      bool didFetch = false;
      if (targetMedIds.isNotEmpty) {
        final meds = await (widget.db.select(widget.db.medicines)
              ..where((t) => t.id.isIn(targetMedIds)))
            .get();
        for (final m in meds) {
          _medicinesMap[m.id] = m;
        }
        didFetch = true;
      }

      if (targetBatchIds.isNotEmpty) {
        final batches = await (widget.db.select(widget.db.batches)
              ..where((t) => t.id.isIn(targetBatchIds)))
            .get();
        for (final b in batches) {
          _batchesMap[b.id] = b;
        }
        didFetch = true;
      }

      if (didFetch && mounted) {
        setState(() {});
      }
    } catch (_) {}
  }

  void _invalidateProvidersAfterSaleEdit() {
    ref.invalidate(medicinesWithStockStreamProvider);
    ref.invalidate(activeMedicinesStreamProvider);
    ref.invalidate(sellMedicinesStreamProvider);
    ref.invalidate(purchaseMedicinesStreamProvider);
    ref.invalidate(storageSectionCountsStreamProvider);
    ref.invalidate(storageMedicinesStreamProvider);
    ref.invalidate(allBatchesWithMedicineStreamProvider);
    ref.invalidate(recentTenBatchesStreamProvider);
    ref.invalidate(batchesForSellingStreamProvider);
    ref.invalidate(dashboardRecentMedicinesProvider);
    ref.invalidate(recentActivitiesStreamProvider);
    ref.invalidate(businessOverviewStatsProvider);
    ref.invalidate(notificationCountsStreamProvider);
    ref.invalidate(unseenNotificationCountsStreamProvider);
    ref.invalidate(seenReminderKeysStreamProvider);
  }

  Future<void> _handleEditTransaction() async {
    final updatedSale = await showDialog<Sale>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _EditSaleTransactionDialog(
        db: widget.db,
        sale: _sale,
        items: _items,
        initialMedicinesMap: _medicinesMap,
        initialBatchesMap: _batchesMap,
      ),
    );

    if (updatedSale == null || !mounted) return;

    final freshItems = await widget.db.getSaleItemsForSale(updatedSale.id);
    if (!mounted) return;

    setState(() {
      _sale = updatedSale;
      _items = freshItems;
      _customerMobile = updatedSale.patientMobile?.trim();
    });
    await _loadMissingMetadata(forceRefresh: true);
    _invalidateProvidersAfterSaleEdit();
    widget.onSaleUpdated?.call();

    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'Transaction #${updatedSale.invoiceNumber} updated and stock adjusted.',
          ),
          backgroundColor: AppColors.success,
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (mounted) {
        if (_isPrinting) setState(() => _isPrinting = false);
        if (_isDownloading) setState(() => _isDownloading = false);
        if (_isSendingSms) setState(() => _isSendingSms = false);
        if (_isSendingWhatsApp) setState(() => _isSendingWhatsApp = false);
      }
    }
  }

  Future<void> _handlePrintReceipt() async {
    setState(() => _isPrinting = true);
    try {
      final service = BackupExportService(widget.db);
      await service.printSaleReceiptPdf(
        store: widget.store,
        sale: _sale,
        items: _items,
        medicineMap: _medicinesMap,
        batchMap: _batchesMap,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Print error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  Future<void> _handleDownloadReceipt() async {
    setState(() => _isDownloading = true);
    try {
      final service = BackupExportService(widget.db);
      final savedPath = await service.downloadSaleReceiptPdf(
        store: widget.store,
        sale: _sale,
        items: _items,
        medicineMap: _medicinesMap,
        batchMap: _batchesMap,
      );
      if (mounted) {
        final filename = savedPath.split('/').last;
        await showOperationSuccessDialog(
          context: context,
          title: 'Download Completed',
          subtitle: 'Receipt saved successfully.\nFile: $filename',
          buttonText: 'Done',
          useRootNavigator: true,
        );
      }
    } catch (e) {
      if (mounted) {
        await showOperationSuccessDialog(
          context: context,
          title: 'Download Failed',
          subtitle: 'Receipt could not be downloaded: $e',
          isDestructive: true,
          buttonText: 'Done',
          useRootNavigator: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  Future<String?> _promptForMobileNumber({
    required String title,
    required String buttonText,
  }) async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
        contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: const Icon(
                LucideIcons.phone,
                size: 20,
                color: AppColors.primaryDark,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: GoogleFonts.outfit(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Enter customer mobile number to send the digital receipt:',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10),
                ],
                validator: (val) {
                  final trimmed = val?.trim() ?? '';
                  if (trimmed.length < 10) {
                    return 'Please enter a valid 10-digit mobile number';
                  }
                  return null;
                },
                decoration: InputDecoration(
                  prefixText: '+91 ',
                  prefixStyle: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                  labelText: 'Mobile Number',
                  hintText: '9876543210',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: Text(
              'Cancel',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(ctx, controller.text.trim());
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
            ),
            child: Text(
              buttonText,
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.w700,
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handleSendSmsReceipt() async {
    if (_isSendingSms) return;
    setState(() => _isSendingSms = true);
    try {
      String? mobile = _customerMobile?.trim();
      if (mobile == null || mobile.isEmpty) {
        mobile = await _promptForMobileNumber(
          title: 'Send SMS Receipt',
          buttonText: 'Send SMS',
        );
        if (mobile == null || mobile.trim().isEmpty) return;
        _customerMobile = mobile.trim();
        try {
          await (widget.db.update(widget.db.sales)
                ..where((t) => t.id.equals(_sale.id)))
              .write(SalesCompanion(patientMobile: Value(_customerMobile)));
          if (mounted) {
            setState(() {
              _sale = _sale.copyWith(patientMobile: Value(_customerMobile));
            });
          }
        } catch (_) {}
      }

      final service = BackupExportService(widget.db);
      final success = await service.sendSaleReceiptSms(
        store: widget.store,
        sale: _sale,
        items: _items,
        mobileNumber: mobile,
      );

      if (!success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open SMS application on this device.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('SMS error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSendingSms = false);
    }
  }

  Future<void> _handleSendWhatsAppReceipt() async {
    if (_isSendingWhatsApp) return;
    setState(() => _isSendingWhatsApp = true);
    try {
      String? mobile = _customerMobile?.trim();
      if (mobile == null || mobile.isEmpty) {
        mobile = await _promptForMobileNumber(
          title: 'Share on WhatsApp',
          buttonText: 'Open WhatsApp',
        );
        if (mobile == null || mobile.trim().isEmpty) return;
        _customerMobile = mobile.trim();
        try {
          await (widget.db.update(widget.db.sales)
                ..where((t) => t.id.equals(_sale.id)))
              .write(SalesCompanion(patientMobile: Value(_customerMobile)));
          if (mounted) {
            setState(() {
              _sale = _sale.copyWith(patientMobile: Value(_customerMobile));
            });
          }
        } catch (_) {}
      }

      final service = BackupExportService(widget.db);
      final success = await service.shareSaleReceiptWhatsApp(
        store: widget.store,
        sale: _sale,
        items: _items,
        mobileNumber: mobile,
      );

      if (!success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('WhatsApp could not be opened or is not installed.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('WhatsApp error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSendingWhatsApp = false);
    }
  }

  static Widget _buildDetailRow(
    String label,
    String value, {
    bool isBold = false,
    bool isHighlight = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: isHighlight ? AppColors.primaryDark : AppColors.textSecondary,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: isHighlight ? AppColors.primaryDark : AppColors.textPrimary,
                fontWeight: isBold ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showSaleItemDetails(BuildContext context, SaleItem item) async {
    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );

    Medicine? medicine = _medicinesMap[item.medicineId];
    if (medicine == null) {
      try {
        medicine = await (widget.db.select(widget.db.medicines)
              ..where((t) => t.id.equals(item.medicineId)))
            .getSingleOrNull();
      } catch (_) {}
    }

    MedicineBatch? batch = item.batchId != null ? _batchesMap[item.batchId] : null;
    if (batch == null && item.batchId != null) {
      try {
        batch = await (widget.db.select(widget.db.batches)
              ..where((t) => t.id.equals(item.batchId!)))
            .getSingleOrNull();
      } catch (_) {}
    }

    if (!context.mounted) return;

    final isRx = medicine?.isPrescriptionRequired ?? false;
    final batchNum = (batch?.batchNumber != null && batch!.batchNumber.isNotEmpty)
        ? batch.batchNumber
        : 'N/A';
    final expiryStr = batch != null
        ? IndianDateFormatter.format(batch.expiryDate)
        : 'N/A';
    final hsn = (medicine?.hsnCode != null && medicine!.hsnCode!.isNotEmpty)
        ? medicine.hsnCode!
        : 'N/A';
    final lineTotalMrp = item.unitPrice * item.quantitySold;
    final lineDiscount = item.discount > 0
        ? item.discount
        : math.max(0.0, lineTotalMrp - item.total);
    final ups = (medicine != null && medicine.unitsPerSheet > 1)
        ? medicine.unitsPerSheet
        : 1;
    final double unitMrp = (item.unitType == 'sheets' && ups > 1)
        ? (item.unitPrice > 0
            ? (item.unitPrice / ups)
            : (medicine?.sellingPrice ?? 0.0))
        : (item.unitPrice > 0 ? item.unitPrice : (medicine?.sellingPrice ?? 0.0));
    final double sheetMrp = (item.unitType == 'sheets' && item.unitPrice > 0)
        ? item.unitPrice
        : (unitMrp * ups);

    final taxableBase = item.total - item.tax;
    final totalGstRate = (medicine != null && medicine.gstPercentage != null && medicine.gstPercentage! > 0)
        ? medicine.gstPercentage!
        : ((item.subtotal > 0 && item.tax > 0)
            ? (item.tax / item.subtotal) * 100
            : (taxableBase > 0.0001 && item.tax > 0
                ? (item.tax / taxableBase) * 100
                : 0.0));
    final cgstRate = totalGstRate / 2;
    final sgstRate = totalGstRate / 2;
    final cgstAmount = item.tax / 2;
    final sgstAmount = item.tax / 2;
    String formatGstRate(double r) =>
        r > 0 ? '${r.toStringAsFixed(r.truncateToDouble() == r ? 0 : 1)}%' : '0%';
    final cgstStr = cgstAmount > 0
        ? '${currencyFormat.format(cgstAmount)} (${formatGstRate(cgstRate)})'
        : (cgstRate > 0 ? formatGstRate(cgstRate) : '0%');
    final sgstStr = sgstAmount > 0
        ? '${currencyFormat.format(sgstAmount)} (${formatGstRate(sgstRate)})'
        : (sgstRate > 0 ? formatGstRate(sgstRate) : '0%');

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        actionsPadding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    item.medicineName,
                    style: GoogleFonts.outfit(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.x, size: 18, color: AppColors.textSecondary),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
            if (isRx) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFEF4444)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(LucideIcons.alertCircle, size: 13, color: Color(0xFFB91C1C)),
                    const SizedBox(width: 4),
                    Text(
                      'H1 DRUG / PRESCRIPTION REQUIRED',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFFB91C1C),
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(LucideIcons.checkCircle2, size: 13, color: Color(0xFF475569)),
                    const SizedBox(width: 4),
                    Text(
                      'GENERAL MED / NO PRESCRIPTION REQUIRED',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF475569),
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        content: Container(
          width: double.maxFinite,
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Divider(height: 1),
              const SizedBox(height: 12),
              _buildDetailRow('Drug Schedule / Rx', isRx ? 'Schedule H1 (Prescription Required)' : 'General Medicine (No Prescription)'),
              _buildDetailRow('Batch Number', batchNum),
              _buildDetailRow('Expiry Date', expiryStr),
              _buildDetailRow('HSN Code', hsn),
              _buildDetailRow('Unit MRP', currencyFormat.format(unitMrp)),
              if (ups > 1)
                _buildDetailRow('Sheet MRP', currencyFormat.format(sheetMrp)),
              _buildDetailRow('Quantity Sold', '${item.quantitySold.toInt()} ${item.unitType}'),
              _buildDetailRow('Total MRP', currencyFormat.format(lineTotalMrp)),
              _buildDetailRow('Discount', lineDiscount > 0 ? '- ${currencyFormat.format(lineDiscount)}' : '₹0.00'),
              _buildDetailRow('CGST', cgstStr),
              _buildDetailRow('SGST', sgstStr),
              const SizedBox(height: 8),
              const Divider(height: 1),
              const SizedBox(height: 8),
              _buildDetailRow('Total Amount', currencyFormat.format(item.total), isBold: true, isHighlight: true),
            ],
          ),
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
              child: Text(
                'Close',
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final dateFormat = DateFormat('dd MMM yyyy, hh:mm a');
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    final hasPatient =
        _sale.patientName != null &&
        _sale.patientName!.trim().isNotEmpty;
    final hasMobile =
        _sale.patientMobile != null &&
        _sale.patientMobile!.trim().isNotEmpty;
    final hasDoctor =
        _sale.doctorName != null &&
        _sale.doctorName!.trim().isNotEmpty;

    final double originalItemsSum = _items.fold(
      0.0,
      (sum, i) => sum + (i.unitPrice * i.quantitySold),
    );
    final double medicineDiscountsSum = _items.fold(
      0.0,
      (sum, i) =>
          sum + (i.discount > 0 ? i.discount : math.max(0.0, (i.unitPrice * i.quantitySold) - i.total)),
    );
    final double subtotalAfterMedDisc =
        math.max(0.0, originalItemsSum - medicineDiscountsSum);
    final double overallDiscAmount = _sale.overallDiscountPercent > 0
        ? (subtotalAfterMedDisc * (_sale.overallDiscountPercent / 100))
        : math.max(0.0, _sale.discountAmount - medicineDiscountsSum);
    final double totalDiscountAll = medicineDiscountsSum + overallDiscAmount;
    final double taxableValue = math.max(0.0, originalItemsSum - totalDiscountAll);
    final double totalCgst = _sale.taxAmount / 2;
    final double totalSgst = _sale.taxAmount / 2;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      padding: EdgeInsets.fromLTRB(20, 16, 20, math.max(bottomInset, 16)),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(24),
          topRight: Radius.circular(24),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Header Row with Title & Close
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Invoice #${_sale.invoiceNumber}',
                      style: GoogleFonts.outfit(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${dateFormat.format(_sale.saleDate)} • ${_sale.paymentMode}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(
                  LucideIcons.x,
                  size: 20,
                  color: AppColors.textSecondary,
                ),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 14),

          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Patient & Doctor Information
                  if (hasPatient || hasMobile || hasDoctor) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                LucideIcons.user,
                                size: 14,
                                color: AppColors.primary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Patient & Prescriber Information',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primaryDark,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (hasPatient)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Patient Name: ',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      _sale.patientName!,
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (hasMobile)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Mobile Number: ',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      _sale.patientMobile!,
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (hasDoctor)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "Doctor's Name: ",
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    'Dr. ${_sale.doctorName!}',
                                    style: GoogleFonts.inter(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],

                  // Purchased Medicines Section
                  Text(
                    'Purchased Medicines (${_items.length})',
                    style: GoogleFonts.outfit(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),

                  ..._items.map((item) {
                    final med = _medicinesMap[item.medicineId];
                    final batch = item.batchId != null ? _batchesMap[item.batchId] : null;

                    final batchNum = (batch != null && batch.batchNumber.isNotEmpty)
                        ? batch.batchNumber
                        : (item.batchId != null ? 'B#${item.batchId}' : 'N/A');
                    final expiryStr = batch != null
                        ? IndianDateFormatter.formatMonthYear(batch.expiryDate)
                        : 'N/A';
                    final hsn = (med != null && med.hsnCode != null && med.hsnCode!.trim().isNotEmpty)
                        ? med.hsnCode!.trim()
                        : null;

                    final ups = (med != null && med.unitsPerSheet > 1)
                        ? med.unitsPerSheet
                        : 1;
                    final double unitMrp = (item.unitType == 'sheets' && ups > 1)
                        ? (item.unitPrice > 0
                            ? (item.unitPrice / ups)
                            : (med?.sellingPrice ?? 0.0))
                        : (item.unitPrice > 0
                            ? item.unitPrice
                            : (med?.sellingPrice ?? 0.0));
                    final double sheetMrp =
                        (item.unitType == 'sheets' && item.unitPrice > 0)
                        ? item.unitPrice
                        : (unitMrp * ups);

                    final lineTotalMrp = item.unitPrice * item.quantitySold;
                    final lineDiscount = item.discount > 0
                        ? item.discount
                        : math.max(0.0, lineTotalMrp - item.total);

                    final taxableBase = item.total - item.tax;
                    final totalGstRate = (med != null && med.gstPercentage != null && med.gstPercentage! > 0)
                        ? med.gstPercentage!
                        : ((item.subtotal > 0 && item.tax > 0)
                            ? (item.tax / item.subtotal) * 100
                            : (taxableBase > 0.0001 && item.tax > 0
                                ? (item.tax / taxableBase) * 100
                                : 0.0));
                    final cgstRate = totalGstRate / 2;
                    final sgstRate = totalGstRate / 2;
                    final cgstAmount = item.tax / 2;
                    final sgstAmount = item.tax / 2;
                    String formatRate(double r) =>
                        '${r.toStringAsFixed(r.truncateToDouble() == r ? 0 : 1)}%';

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          onTap: () => _showSaleItemDetails(context, item),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(AppRadii.md),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${item.medicineName}${item.strength.isNotEmpty ? " (${item.strength})" : ""}',
                                        style: GoogleFonts.outfit(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      currencyFormat.format(item.total),
                                      style: GoogleFonts.outfit(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.primaryDark,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 5),

                                // Badges: Batch, Expiry, HSN
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: AppColors.primarySoft,
                                        borderRadius: BorderRadius.circular(AppRadii.xs),
                                        border: Border.all(
                                          color: AppColors.primary.withValues(alpha: 0.3),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Text(
                                        'Batch: $batchNum',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.primaryDark,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF1F5F9),
                                        borderRadius: BorderRadius.circular(AppRadii.xs),
                                        border: Border.all(
                                          color: const Color(0xFFCBD5E1),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Text(
                                        'Exp: $expiryStr',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                    if (hsn != null && hsn.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFEF3C7),
                                          borderRadius: BorderRadius.circular(AppRadii.xs),
                                          border: Border.all(
                                            color: const Color(0xFFFDE68A),
                                            width: 0.8,
                                          ),
                                        ),
                                        child: Text(
                                          'HSN: $hsn',
                                          style: GoogleFonts.inter(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: const Color(0xFF92400E),
                                          ),
                                        ),
                                      ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: (med?.isPrescriptionRequired ?? false)
                                            ? const Color(0xFFFEE2E2)
                                            : const Color(0xFFF1F5F9),
                                        borderRadius: BorderRadius.circular(AppRadii.xs),
                                        border: Border.all(
                                          color: (med?.isPrescriptionRequired ?? false)
                                              ? const Color(0xFFEF4444)
                                              : const Color(0xFFCBD5E1),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Text(
                                        (med?.isPrescriptionRequired ?? false) ? 'H1 (Rx Req)' : 'General Med',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: (med?.isPrescriptionRequired ?? false)
                                              ? const Color(0xFFB91C1C)
                                              : const Color(0xFF475569),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),

                                // MRP & Quantity Row
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Unit MRP: ${currencyFormat.format(unitMrp)}${ups > 1 ? " • Sheet MRP: ${currencyFormat.format(sheetMrp)}" : ""} • Qty: ${item.quantitySold.toInt()} ${item.unitType}',
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                    if (lineDiscount > 0)
                                      Text(
                                        'Disc: ${currencyFormat.format(lineDiscount)}',
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.success,
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 3),

                                // GST (CGST + SGST) Breakdown Row
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        (item.tax > 0 || totalGstRate > 0)
                                            ? 'GST ${formatRate(totalGstRate)}: CGST ${formatRate(cgstRate)} (${currencyFormat.format(cgstAmount)}) + SGST ${formatRate(sgstRate)} (${currencyFormat.format(sgstAmount)})'
                                            : 'GST: 0% (₹0.00)',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    ),
                                    if (item.tax > 0)
                                      Text(
                                        'Tax: ${currencyFormat.format(item.tax)}',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 10),

                  // Bill Breakdown Box
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(
                        color: AppColors.primaryVibrant.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Total MRP:',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            Text(
                              currencyFormat.format(originalItemsSum),
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        if (totalDiscountAll > 0) ...[
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Total Discount:',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.success,
                                ),
                              ),
                              Text(
                                '- ${currencyFormat.format(totalDiscountAll)}',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.success,
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Taxable Value:',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            Text(
                              currencyFormat.format(taxableValue),
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        if (_sale.taxAmount > 0) ...[
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Total CGST:',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              Text(
                                '+ ${currencyFormat.format(totalCgst)}',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Total SGST:',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              Text(
                                '+ ${currencyFormat.format(totalSgst)}',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 6),
                        const Divider(height: 1),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Total Bill Amount:',
                              style: GoogleFonts.outfit(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              currencyFormat.format(_sale.grandTotal),
                              style: GoogleFonts.outfit(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primaryDark,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),

          // Action Row 0: Edit Transaction
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('btn_edit_sale_transaction'),
              onPressed: _handleEditTransaction,
              icon: const Icon(
                LucideIcons.pencil,
                size: 16,
                color: AppColors.primaryDark,
              ),
              label: Text(
                'Edit Transaction',
                style: GoogleFonts.outfit(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryDark,
                ),
              ),
              style: OutlinedButton.styleFrom(
                backgroundColor: AppColors.primarySoft,
                foregroundColor: AppColors.primaryDark,
                side: const BorderSide(color: AppColors.primary),
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),

          // Action buttons: Row 1 (Print & Download) | Row 2 (SMS & WhatsApp)
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _isPrinting ? null : _handlePrintReceipt,
                  icon: _isPrinting
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(LucideIcons.printer, size: 16),
                  label: Text(
                    _isPrinting ? 'Printing...' : 'Print Receipt',
                    style: GoogleFonts.outfit(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isDownloading ? null : _handleDownloadReceipt,
                  icon: _isDownloading
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(LucideIcons.download, size: 16),
                  label: Text(
                    _isDownloading ? 'Downloading...' : 'Download PDF',
                    style: GoogleFonts.outfit(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primaryDark,
                    side: const BorderSide(color: AppColors.primary),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isSendingSms ? null : _handleSendSmsReceipt,
                  icon: _isSendingSms
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.primaryDark,
                          ),
                        )
                      : const Icon(
                          LucideIcons.messageSquare,
                          size: 16,
                          color: AppColors.primaryDark,
                        ),
                  label: Text(
                    _isSendingSms ? 'Opening SMS...' : 'SMS Receipt',
                    style: GoogleFonts.outfit(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryDark,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColors.primaryDark),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isSendingWhatsApp ? null : _handleSendWhatsAppReceipt,
                  icon: _isSendingWhatsApp
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xFF25D366),
                          ),
                        )
                      : const Icon(
                          LucideIcons.messageCircle,
                          size: 16,
                          color: Color(0xFF25D366),
                        ),
                  label: Text(
                    _isSendingWhatsApp ? 'Opening...' : 'WhatsApp',
                    style: GoogleFonts.outfit(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF15803D),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF25D366)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------
// EDIT SALES HISTORY TRANSACTION MODAL
// -------------------------------------------------------------

class _EditableSaleLineItem {
  final int rowId;
  final int medicineId;
  final String medicineName;
  final String strength;
  final Medicine? medicine;
  final String unitType; // 'units' or 'sheets'
  final int unitsPerSheet;
  final double unitPrice;
  final double discountPercent;
  final double taxPercent;
  final int? originalBatchId;
  int? selectedBatchId;
  final List<MedicineBatch> availableBatches;
  final TextEditingController quantityController;

  _EditableSaleLineItem({
    required this.rowId,
    required this.medicineId,
    required this.medicineName,
    required this.strength,
    required this.medicine,
    required this.unitType,
    required this.unitsPerSheet,
    required this.unitPrice,
    required this.discountPercent,
    required this.taxPercent,
    required this.originalBatchId,
    required this.selectedBatchId,
    required this.availableBatches,
    required this.quantityController,
  });

  double get quantity => double.tryParse(quantityController.text.trim()) ?? 0.0;

  double get baseUnits =>
      (unitType == 'sheets' && unitsPerSheet > 1)
          ? (math.max(0.0, quantity) * unitsPerSheet)
          : math.max(0.0, quantity);

  double get lineSubtotal => math.max(0.0, quantity) * unitPrice;

  double get lineTax => lineSubtotal * (taxPercent.clamp(0.0, 100.0) / 100);

  double get lineTotal => lineSubtotal + lineTax;
}

class _EditSaleTransactionDialog extends StatefulWidget {
  final AppDatabase db;
  final Sale sale;
  final List<SaleItem> items;
  final Map<int, Medicine> initialMedicinesMap;
  final Map<int, MedicineBatch> initialBatchesMap;

  const _EditSaleTransactionDialog({
    required this.db,
    required this.sale,
    required this.items,
    required this.initialMedicinesMap,
    required this.initialBatchesMap,
  });

  @override
  State<_EditSaleTransactionDialog> createState() =>
      _EditSaleTransactionDialogState();
}

class _EditSaleTransactionDialogState
    extends State<_EditSaleTransactionDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _patientNameController;
  late final TextEditingController _patientMobileController;
  late final TextEditingController _doctorNameController;
  late final TextEditingController _overallDiscountController;
  late final TextEditingController _finalTotalController;

  late String _paymentMode;
  late List<String> _paymentModes;
  double _overallDiscountPercent = 0.0;
  double _initialFlatDiscount = 0.0;
  double _overallTaxPercent = 0.0;

  bool _isLoading = true;
  bool _isSaving = false;
  String? _errorMessage;

  final List<_EditableSaleLineItem> _lines = [];
  final Map<int, double> _originalBaseUnitsByBatch = {};
  final Map<int, double> _originalBaseUnitsByMedicine = {};
  final Map<int, Medicine> _medicinesMap = {};

  @override
  void initState() {
    super.initState();
    _patientNameController = TextEditingController(
      text: widget.sale.patientName ?? '',
    );
    _patientMobileController = TextEditingController(
      text: widget.sale.patientMobile ?? '',
    );
    _doctorNameController = TextEditingController(
      text: widget.sale.doctorName ?? '',
    );

    final baseModes = ['Cash', 'UPI', 'Card', 'Credit'];
    final existingMode = widget.sale.paymentMode.trim().isNotEmpty
        ? widget.sale.paymentMode.trim()
        : 'Cash';
    _paymentModes = baseModes.contains(existingMode)
        ? baseModes
        : [...baseModes, existingMode];
    _paymentMode = existingMode;

    _overallDiscountPercent =
        widget.sale.overallDiscountPercent.clamp(0.0, 100.0);
    if (_overallDiscountPercent <= 0 && widget.sale.discountAmount > 0) {
      _initialFlatDiscount = widget.sale.discountAmount;
    }

    final itemTaxesSum = widget.items.fold<double>(0.0, (s, i) => s + i.tax);
    final oldNetBeforeTax = math.max(
      0.0,
      widget.sale.subtotal - widget.sale.discountAmount,
    );
    if (itemTaxesSum <= 0.0001 &&
        widget.sale.taxAmount > 0.0001 &&
        oldNetBeforeTax > 0.0001) {
      _overallTaxPercent =
          ((widget.sale.taxAmount / oldNetBeforeTax) * 100).clamp(0.0, 100.0);
    }

    _overallDiscountController = TextEditingController(
      text: _overallDiscountPercent > 0
          ? _formatNumber(_overallDiscountPercent)
          : '',
    );
    _finalTotalController = TextEditingController(
      text: widget.sale.grandTotal.toStringAsFixed(2),
    );

    _medicinesMap.addAll(widget.initialMedicinesMap);
    _loadEditableData();
  }

  Future<void> _loadEditableData() async {
    try {
      final medIds = widget.items.map((i) => i.medicineId).toSet().toList();
      if (medIds.isNotEmpty) {
        final meds = await (widget.db.select(widget.db.medicines)
              ..where((m) => m.id.isIn(medIds)))
            .get();
        for (final m in meds) {
          _medicinesMap[m.id] = m;
        }
      }

      for (final oldItem in widget.items) {
        final med = _medicinesMap[oldItem.medicineId];
        final ups = (med != null && med.unitsPerSheet > 1)
            ? med.unitsPerSheet
            : 1;
        final oldBaseUnits =
            (oldItem.unitType == 'sheets' && ups > 1)
                ? (oldItem.quantitySold * ups)
                : oldItem.quantitySold;
        _originalBaseUnitsByMedicine[oldItem.medicineId] =
            (_originalBaseUnitsByMedicine[oldItem.medicineId] ?? 0.0) +
                oldBaseUnits;
        if (oldItem.batchId != null) {
          _originalBaseUnitsByBatch[oldItem.batchId!] =
              (_originalBaseUnitsByBatch[oldItem.batchId!] ?? 0.0) +
                  oldBaseUnits;
        }
      }

      final builtLines = <_EditableSaleLineItem>[];
      for (var i = 0; i < widget.items.length; i++) {
        final item = widget.items[i];
        final med = _medicinesMap[item.medicineId];
        final ups = (med != null && med.unitsPerSheet > 1)
            ? med.unitsPerSheet
            : 1;
        final editableBatches = await widget.db.getEditableBatchesForSaleItem(
          item.medicineId,
          item.batchId,
        );

        int? selectedBatchId = item.batchId;
        if (selectedBatchId != null &&
            !editableBatches.any((b) => b.id == selectedBatchId)) {
          selectedBatchId = null;
        }

        final double inferredTaxPct =
            (item.subtotal > 0.0001 && item.tax > 0.0001)
                ? ((item.tax / item.subtotal) * 100).clamp(0.0, 100.0)
                : 0.0;

        builtLines.add(
          _EditableSaleLineItem(
            rowId: i,
            medicineId: item.medicineId,
            medicineName: item.medicineName,
            strength: item.strength,
            medicine: med,
            unitType: item.unitType == 'sheets' ? 'sheets' : 'units',
            unitsPerSheet: ups,
            unitPrice: item.unitPrice,
            discountPercent: item.discountPercent,
            taxPercent: inferredTaxPct,
            originalBatchId: item.batchId,
            selectedBatchId: selectedBatchId,
            availableBatches: editableBatches,
            quantityController: TextEditingController(
              text: _formatNumber(item.quantitySold),
            ),
          ),
        );
      }

      if (mounted) {
        setState(() {
          _lines
            ..clear()
            ..addAll(builtLines);
          _isLoading = false;
        });
      } else {
        for (final line in builtLines) {
          line.quantityController.dispose();
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Failed to load editable sale details: $e';
        });
      }
    }
  }

  @override
  void dispose() {
    _patientNameController.dispose();
    _patientMobileController.dispose();
    _doctorNameController.dispose();
    _overallDiscountController.dispose();
    _finalTotalController.dispose();
    for (final line in _lines) {
      line.quantityController.dispose();
    }
    super.dispose();
  }

  static String _formatNumber(double value) {
    if ((value - value.roundToDouble()).abs() < 0.001) {
      return value.round().toString();
    }
    return value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  double _effectiveBatchBaseStock(MedicineBatch batch) {
    return batch.quantity + (_originalBaseUnitsByBatch[batch.id] ?? 0.0);
  }

  double _effectiveFifoBaseStock(_EditableSaleLineItem line) {
    final medInv = line.medicine?.inventoryQuantity ?? 0.0;
    final heldBySale = _originalBaseUnitsByMedicine[line.medicineId] ?? 0.0;
    final unexpiredBatchEffective = line.availableBatches
        .where((b) => !IndianDateFormatter.isBatchExpired(b.expiryDate))
        .fold<double>(0.0, (sum, b) => sum + _effectiveBatchBaseStock(b));
    return math.max(medInv + heldBySale, unexpiredBatchEffective);
  }

  double _toLineDisplayUnits(double baseUnits, _EditableSaleLineItem line) {
    if (line.unitType == 'sheets' && line.unitsPerSheet > 1) {
      return baseUnits / line.unitsPerSheet;
    }
    return baseUnits;
  }

  double get _liveSubtotal =>
      _lines.fold<double>(0.0, (sum, line) => sum + line.lineSubtotal);

  double get _liveDiscountAmount {
    if (_initialFlatDiscount > 0) {
      return _initialFlatDiscount.clamp(0.0, _liveSubtotal);
    }
    return _liveSubtotal * (_overallDiscountPercent.clamp(0.0, 100.0) / 100);
  }

  double get _liveNetSubtotal =>
      math.max(0.0, _liveSubtotal - _liveDiscountAmount);

  double get _liveTaxAmount {
    final itemTaxes = _lines.fold<double>(0.0, (sum, l) => sum + l.lineTax);
    if (itemTaxes > 0.0001) {
      return itemTaxes;
    }
    if (_overallTaxPercent > 0.0001) {
      return _liveNetSubtotal * (_overallTaxPercent.clamp(0.0, 100.0) / 100);
    }
    return 0.0;
  }

  double get _liveGrandTotal => math.max(0.0, _liveNetSubtotal + _liveTaxAmount);

  void _syncFinalTotalFromCalculated() {
    _finalTotalController.text = _liveGrandTotal.toStringAsFixed(2);
  }

  void _stepLineQuantity(_EditableSaleLineItem line, double delta) {
    final current = line.quantity;
    final next = math.max(1.0, current + delta);
    line.quantityController.text = _formatNumber(next);
    setState(() {
      _errorMessage = null;
      _syncFinalTotalFromCalculated();
    });
  }

  void _removeLineItem(_EditableSaleLineItem line) {
    if (_lines.length <= 1) return;
    setState(() {
      _lines.remove(line);
      line.quantityController.dispose();
      _errorMessage = null;
      _syncFinalTotalFromCalculated();
    });
  }

  String _cleanErrorMessage(Object error) {
    if (error is InsufficientStockException) {
      return error.toString();
    }
    final raw = error.toString();
    return raw.startsWith('Exception: ') ? raw.substring(11) : raw;
  }

  Future<void> _handleSave() async {
    if (_isSaving || _isLoading) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    if (_lines.isEmpty) {
      setState(() {
        _errorMessage = 'A sale must contain at least one item.';
      });
      return;
    }

    for (final line in _lines) {
      if (line.quantity <= 0) {
        setState(() {
          _errorMessage =
              'Please enter a valid quantity greater than 0 for ${line.medicineName}.';
        });
        return;
      }
    }

    final parsedFinalTotal = double.tryParse(_finalTotalController.text.trim());
    if (parsedFinalTotal == null || parsedFinalTotal < 0) {
      setState(() {
        _errorMessage = 'Please enter a valid Final Total amount.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final requests = _lines.map((line) {
        return SaleEditItemRequest(
          medicineId: line.medicineId,
          batchId: line.selectedBatchId,
          quantity: line.quantity,
          unitType: line.unitType,
          unitPrice: line.unitPrice,
          discountPercent: line.discountPercent,
          taxPercent: line.taxPercent,
        );
      }).toList();

      final updatedSale = await widget.db.editSaleTransaction(
        saleId: widget.sale.id,
        items: requests,
        subtotal: _liveSubtotal,
        overallDiscountPercent: _overallDiscountPercent.clamp(0.0, 100.0),
        discountAmount: _liveDiscountAmount,
        taxAmount: _liveTaxAmount,
        grandTotal: _liveGrandTotal,
        finalTotal: parsedFinalTotal,
        paymentMode: _paymentMode,
        patientName: _patientNameController.text.trim(),
        patientMobile: _patientMobileController.text.trim(),
        doctorName: _doctorNameController.text.trim(),
      );

      if (mounted) {
        Navigator.pop<Sale>(context, updatedSale);
      }
    } catch (e) {
      final msg = _cleanErrorMessage(e);
      if (mounted) {
        setState(() {
          _errorMessage = msg;
        });
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Widget _buildLineItemCard(
    _EditableSaleLineItem line,
    NumberFormat currencyFormat,
  ) {
    final now = DateTime.now();
    MedicineBatch? selectedBatch;
    if (line.selectedBatchId != null) {
      for (final b in line.availableBatches) {
        if (b.id == line.selectedBatchId) {
          selectedBatch = b;
          break;
        }
      }
    }

    final double effectiveBaseAvail = selectedBatch != null
        ? _effectiveBatchBaseStock(selectedBatch)
        : _effectiveFifoBaseStock(line);
    final double effectiveDisplayAvail =
        _toLineDisplayUnits(effectiveBaseAvail, line);
    final bool isSelectedBatchExpired = selectedBatch != null &&
        IndianDateFormatter.isBatchExpired(selectedBatch.expiryDate, now);
    final double originalHeldOnSelectedBatch = selectedBatch != null
        ? (_originalBaseUnitsByBatch[selectedBatch.id] ?? 0.0)
        : 0.0;
    final bool exceedsAvailable =
        line.baseUnits > effectiveBaseAvail + 0.0001 ||
            (isSelectedBatchExpired &&
                line.baseUnits > originalHeldOnSelectedBatch + 0.0001);

    final bool showAutoFifoOption =
        line.originalBatchId == null ||
            line.selectedBatchId == null ||
            line.availableBatches.isEmpty;

    final dropdownItems = <DropdownMenuItem<int?>>[
      if (showAutoFifoOption)
        DropdownMenuItem<int?>(
          value: null,
          child: Text(
            'Auto FIFO • Avail: ${_formatNumber(_toLineDisplayUnits(_effectiveFifoBaseStock(line), line))} ${line.unitType}',
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
            style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w500),
          ),
        ),
      ...line.availableBatches.map((b) {
        final expStr = IndianDateFormatter.formatMonthYear(b.expiryDate);
        final effBase = _effectiveBatchBaseStock(b);
        final effDisp = _toLineDisplayUnits(effBase, line);
        final isExp = IndianDateFormatter.isBatchExpired(b.expiryDate, now);
        final availLabel = line.unitType == 'sheets' && line.unitsPerSheet > 1
            ? '${_formatNumber(effDisp)} sheets (${_formatNumber(effBase)} u)'
            : '${_formatNumber(effDisp)} ${line.unitType}';
        return DropdownMenuItem<int?>(
          value: b.id,
          child: Text(
            '${b.batchNumber} • Exp $expStr • Avail: $availLabel${isExp ? " (Expired)" : ""}',
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: isExp ? AppColors.error : AppColors.textPrimary,
            ),
          ),
        );
      }),
    ];

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(
          color: exceedsAvailable ? AppColors.error : AppColors.border,
          width: exceedsAvailable ? 1.3 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${line.medicineName}${line.strength.isNotEmpty ? " (${line.strength})" : ""}',
                      style: GoogleFonts.outfit(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${currencyFormat.format(line.unitPrice)} / ${line.unitType == "sheets" ? "sheet" : "unit"}${line.unitType == "sheets" && line.unitsPerSheet > 1 ? " (${line.unitsPerSheet} units/sheet)" : ""}',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                currencyFormat.format(line.lineTotal),
                style: GoogleFonts.outfit(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primaryDark,
                ),
              ),
              if (_lines.length > 1) ...[
                const SizedBox(width: 4),
                IconButton(
                  key: ValueKey('btn_remove_edit_item_${line.rowId}'),
                  tooltip: 'Remove item',
                  icon: const Icon(
                    LucideIcons.trash2,
                    size: 16,
                    color: AppColors.error,
                  ),
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(),
                  onPressed: _isSaving ? null : () => _removeLineItem(line),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),

          // Batch Dropdown
          DropdownButtonFormField<int?>(
            key: ValueKey('dropdown_edit_item_batch_${line.rowId}'),
            initialValue: line.selectedBatchId,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Batch Number',
              labelStyle: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
              filled: true,
              fillColor: AppColors.background,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadii.sm),
                borderSide: const BorderSide(color: AppColors.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadii.sm),
                borderSide: const BorderSide(color: AppColors.border),
              ),
            ),
            items: dropdownItems,
            onChanged: _isSaving
                ? null
                : (val) {
                    setState(() {
                      line.selectedBatchId = val;
                      _errorMessage = null;
                    });
                  },
          ),
          const SizedBox(height: 10),

          // Quantity Control & Effective Stock Readout
          Row(
            children: [
              Text(
                'Qty (${line.unitType}):',
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                key: ValueKey('btn_dec_edit_item_qty_${line.rowId}'),
                borderRadius: BorderRadius.circular(AppRadii.xs),
                onTap: (_isSaving || line.quantity <= 1)
                    ? null
                    : () => _stepLineQuantity(line, -1),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(AppRadii.xs),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Icon(
                    LucideIcons.minus,
                    size: 14,
                    color: line.quantity <= 1
                        ? AppColors.textMuted
                        : AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 72,
                child: TextFormField(
                  key: ValueKey('input_edit_item_qty_${line.rowId}'),
                  controller: line.quantityController,
                  enabled: !_isSaving,
                  textAlign: TextAlign.center,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
                  ],
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadii.xs),
                    ),
                  ),
                  validator: (val) {
                    final parsed = double.tryParse(val?.trim() ?? '');
                    if (parsed == null || parsed <= 0) {
                      return '> 0';
                    }
                    return null;
                  },
                  onChanged: (_) {
                    setState(() {
                      _errorMessage = null;
                      _syncFinalTotalFromCalculated();
                    });
                  },
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                key: ValueKey('btn_inc_edit_item_qty_${line.rowId}'),
                borderRadius: BorderRadius.circular(AppRadii.xs),
                onTap: _isSaving ? null : () => _stepLineQuantity(line, 1),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(AppRadii.xs),
                    border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.4),
                    ),
                  ),
                  child: const Icon(
                    LucideIcons.plus,
                    size: 14,
                    color: AppColors.primaryDark,
                  ),
                ),
              ),
              const Spacer(),
              Flexible(
                child: Text(
                  isSelectedBatchExpired
                      ? 'Expired (Max ${_formatNumber(_toLineDisplayUnits(originalHeldOnSelectedBatch, line))} ${line.unitType})'
                      : 'Avail: ${_formatNumber(effectiveDisplayAvail)} ${line.unitType}',
                  textAlign: TextAlign.end,
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: exceedsAvailable
                        ? AppColors.error
                        : (isSelectedBatchExpired
                            ? AppColors.warning
                            : AppColors.primaryDark),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final currentFinalParsed =
        double.tryParse(_finalTotalController.text.trim());
    final hasManualTotalOverride = currentFinalParsed != null &&
        (currentFinalParsed - _liveGrandTotal).abs() > 0.01;

    return Dialog(
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 540,
          maxHeight: MediaQuery.of(context).size.height * 0.90,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Dialog Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                    ),
                    child: const Icon(
                      LucideIcons.pencil,
                      size: 18,
                      color: AppColors.primaryDark,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Edit Transaction',
                          style: GoogleFonts.outfit(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          'Invoice #${widget.sale.invoiceNumber}',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      LucideIcons.x,
                      size: 18,
                      color: AppColors.textSecondary,
                    ),
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 10),

              if (_isLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                Flexible(
                  child: Form(
                    key: _formKey,
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Line Items Section
                          Text(
                            'Line Items (${_lines.length})',
                            style: GoogleFonts.outfit(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ..._lines.map(
                            (line) => _buildLineItemCard(line, currencyFormat),
                          ),
                          const SizedBox(height: 8),

                          // Customer & Prescriber Section
                          Text(
                            'Customer & Prescriber Details',
                            style: GoogleFonts.outfit(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            key: const Key('input_edit_sale_patient_name'),
                            controller: _patientNameController,
                            enabled: !_isSaving,
                            decoration: InputDecoration(
                              labelText: 'Patient Name',
                              prefixIcon: const Icon(LucideIcons.user, size: 16),
                              isDense: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(AppRadii.sm),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextFormField(
                            key: const Key('input_edit_sale_patient_mobile'),
                            controller: _patientMobileController,
                            enabled: !_isSaving,
                            keyboardType: TextInputType.phone,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(10),
                            ],
                            decoration: InputDecoration(
                              labelText: 'Patient Mobile',
                              prefixIcon: const Icon(LucideIcons.phone, size: 16),
                              isDense: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(AppRadii.sm),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextFormField(
                            key: const Key('input_edit_sale_doctor_name'),
                            controller: _doctorNameController,
                            enabled: !_isSaving,
                            decoration: InputDecoration(
                              labelText: 'Doctor Name',
                              prefixIcon: const Icon(
                                LucideIcons.stethoscope,
                                size: 16,
                              ),
                              isDense: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(AppRadii.sm),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),

                          // Payment Mode Section
                          Text(
                            'Payment Mode',
                            style: GoogleFonts.outfit(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: _paymentModes.map((mode) {
                              final isSelected = _paymentMode == mode;
                              return ChoiceChip(
                                key: ValueKey('chip_edit_payment_$mode'),
                                label: Text(
                                  mode,
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: isSelected
                                        ? AppColors.primaryDark
                                        : AppColors.textSecondary,
                                  ),
                                ),
                                selected: isSelected,
                                selectedColor: AppColors.primarySoft,
                                side: BorderSide(
                                  color: isSelected
                                      ? AppColors.primary
                                      : AppColors.border,
                                ),
                                onSelected: _isSaving
                                    ? null
                                    : (selected) {
                                        if (selected) {
                                          setState(() => _paymentMode = mode);
                                        }
                                      },
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 14),

                          // Discount & Final Total Section
                          Text(
                            'Billing & Totals',
                            style: GoogleFonts.outfit(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  key: const Key(
                                    'input_edit_sale_discount_percent',
                                  ),
                                  controller: _overallDiscountController,
                                  enabled: !_isSaving,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  inputFormatters: [
                                    FilteringTextInputFormatter.allow(
                                      RegExp(r'^\d*\.?\d{0,2}'),
                                    ),
                                  ],
                                  decoration: InputDecoration(
                                    labelText: 'Overall Discount %',
                                    suffixText: '%',
                                    isDense: true,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.sm,
                                      ),
                                    ),
                                  ),
                                  onChanged: (val) {
                                    final parsed =
                                        double.tryParse(val.trim()) ?? 0.0;
                                    setState(() {
                                      _initialFlatDiscount = 0.0;
                                      _overallDiscountPercent =
                                          parsed.clamp(0.0, 100.0);
                                      _errorMessage = null;
                                      _syncFinalTotalFromCalculated();
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextFormField(
                                  key: const Key('input_edit_sale_final_total'),
                                  controller: _finalTotalController,
                                  enabled: !_isSaving,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  inputFormatters: [
                                    FilteringTextInputFormatter.allow(
                                      RegExp(r'^\d*\.?\d{0,2}'),
                                    ),
                                  ],
                                  decoration: InputDecoration(
                                    labelText: 'Final Total',
                                    prefixText: '₹ ',
                                    isDense: true,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(
                                        AppRadii.sm,
                                      ),
                                    ),
                                  ),
                                  validator: (val) {
                                    final parsed =
                                        double.tryParse(val?.trim() ?? '');
                                    if (parsed == null || parsed < 0) {
                                      return 'Invalid';
                                    }
                                    return null;
                                  },
                                  onChanged: (_) {
                                    setState(() {
                                      _errorMessage = null;
                                    });
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),

                          // Live Calculated Breakdown
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.primarySoft,
                              borderRadius: BorderRadius.circular(AppRadii.md),
                              border: Border.all(
                                color: AppColors.primaryVibrant.withValues(
                                  alpha: 0.3,
                                ),
                              ),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      'Subtotal:',
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                    Text(
                                      currencyFormat.format(_liveSubtotal),
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                                if (_liveDiscountAmount > 0.0001) ...[
                                  const SizedBox(height: 4),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'Discount${_overallDiscountPercent > 0 ? " (${_formatNumber(_overallDiscountPercent)}%)" : ""}:',
                                        style: GoogleFonts.inter(
                                          fontSize: 12.5,
                                          color: AppColors.success,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Text(
                                        '- ${currencyFormat.format(_liveDiscountAmount)}',
                                        style: GoogleFonts.inter(
                                          fontSize: 12.5,
                                          color: AppColors.success,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                                if (_liveTaxAmount > 0.0001) ...[
                                  const SizedBox(height: 4),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'Tax:',
                                        style: GoogleFonts.inter(
                                          fontSize: 12.5,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                      Text(
                                        '+ ${currencyFormat.format(_liveTaxAmount)}',
                                        style: GoogleFonts.inter(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                                const SizedBox(height: 6),
                                const Divider(height: 1),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      'Calculated Total:',
                                      style: GoogleFonts.outfit(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      currencyFormat.format(_liveGrandTotal),
                                      style: GoogleFonts.outfit(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.primaryDark,
                                      ),
                                    ),
                                  ],
                                ),
                                if (hasManualTotalOverride) ...[
                                  const SizedBox(height: 4),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      onPressed: _isSaving
                                          ? null
                                          : () => setState(
                                                _syncFinalTotalFromCalculated,
                                              ),
                                      style: TextButton.styleFrom(
                                        padding: EdgeInsets.zero,
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: Text(
                                        'Reset Final Total to Calculated',
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                  ),
                ),

              // Inline Error Banner
              if (_errorMessage != null) ...[
                const SizedBox(height: 8),
                Container(
                  key: const Key('edit_sale_error_banner'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.errorBg,
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    border: Border.all(
                      color: AppColors.error.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        LucideIcons.alertCircle,
                        size: 16,
                        color: AppColors.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 12),

              // Dialog Actions
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _isSaving ? null : () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textSecondary,
                        side: const BorderSide(color: AppColors.border),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                      child: Text(
                        'Cancel',
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      key: const Key('btn_save_edit_sale_transaction'),
                      onPressed: (_isSaving || _isLoading) ? null : _handleSave,
                      icon: _isSaving
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(LucideIcons.checkCircle2, size: 16),
                      label: Text(
                        _isSaving ? 'Saving...' : 'Save Changes',
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------
// PURCHASE REPORT DETAIL VIEW WITH PRINT & DOWNLOAD
// -------------------------------------------------------------

class _PurchaseReportDetailModalSheet extends StatefulWidget {
  final Purchase purchase;
  final Supplier? supplier;
  final AppDatabase db;

  const _PurchaseReportDetailModalSheet({
    required this.purchase,
    required this.supplier,
    required this.db,
  });

  @override
  State<_PurchaseReportDetailModalSheet> createState() =>
      _PurchaseReportDetailModalSheetState();
}

class _PurchaseReportDetailModalSheetState
    extends State<_PurchaseReportDetailModalSheet>
    with WidgetsBindingObserver {
  bool _isPrinting = false;
  bool _isDownloading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (mounted && (_isPrinting || _isDownloading)) {
        setState(() {
          _isPrinting = false;
          _isDownloading = false;
        });
      }
    }
  }

  Future<void> _handlePrint() async {
    setState(() => _isPrinting = true);
    try {
      final store = await widget.db.getSettings();
      final items = await widget.db.getPurchaseItemsWithMedicine(
        widget.purchase.id,
      );
      final supplier =
          widget.supplier ??
          (await widget.db.getAllSuppliers()).firstWhere(
            (s) => s.id == widget.purchase.supplierId,
            orElse: () => Supplier(
              id: widget.purchase.supplierId,
              name: 'Supplier #${widget.purchase.supplierId}',
              phone: '',
              address: '',
              details: null,
              createdAt: DateTime.now(),
            ),
          );
      final service = BackupExportService(widget.db);
      await service.printPurchaseReceiptPdf(
        store: store,
        supplier: supplier,
        purchase: widget.purchase,
        items: items,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Print error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  Future<void> _handleDownload() async {
    setState(() => _isDownloading = true);
    try {
      final store = await widget.db.getSettings();
      final items = await widget.db.getPurchaseItemsWithMedicine(
        widget.purchase.id,
      );
      final supplier =
          widget.supplier ??
          (await widget.db.getAllSuppliers()).firstWhere(
            (s) => s.id == widget.purchase.supplierId,
            orElse: () => Supplier(
              id: widget.purchase.supplierId,
              name: 'Supplier #${widget.purchase.supplierId}',
              phone: '',
              address: '',
              details: null,
              createdAt: DateTime.now(),
            ),
          );
      final service = BackupExportService(widget.db);
      final savedPath = await service.downloadPurchaseReceiptPdf(
        store: store,
        supplier: supplier,
        purchase: widget.purchase,
        items: items,
      );
      if (mounted) {
        final filename = savedPath.split('/').last;
        await showOperationSuccessDialog(
          context: context,
          title: 'Download Completed',
          subtitle: 'Receipt saved successfully.\nFile: $filename',
          buttonText: 'Done',
          useRootNavigator: true,
        );
      }
    } catch (e) {
      if (mounted) {
        await showOperationSuccessDialog(
          context: context,
          title: 'Download Failed',
          subtitle: 'Receipt could not be downloaded: $e',
          isDestructive: true,
          buttonText: 'Done',
          useRootNavigator: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  static Widget _buildDetailRow(
    String label,
    String value, {
    bool isBold = false,
    bool isHighlight = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: isHighlight ? AppColors.primaryDark : AppColors.textSecondary,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: isHighlight ? AppColors.primaryDark : AppColors.textPrimary,
                fontWeight: isBold ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showPurchaseItemDetails(BuildContext context, PurchaseItemWithMedicine row) {
    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final isRx = row.medicine.isPrescriptionRequired;
    final isSheets =
        row.medicine.soldAs != 'units' && row.medicine.unitsPerSheet > 1;
    final numSheets =
        isSheets ? row.item.quantity / row.medicine.unitsPerSheet : 0.0;
    final sheetsStr = isSheets
        ? (numSheets % 1 == 0
            ? '${numSheets.toInt()}'
            : numSheets.toStringAsFixed(1))
        : '-';
    final batchNum =
        row.item.batchNumber.isNotEmpty ? row.item.batchNumber : 'N/A';
    final expiryStr = IndianDateFormatter.formatMonthYear(row.item.expiryDate);
    final hsn = (row.medicine.hsnCode != null && row.medicine.hsnCode!.isNotEmpty)
        ? row.medicine.hsnCode!
        : 'N/A';
    final gstStr = row.medicine.gstPercentage != null
        ? '${row.medicine.gstPercentage!.toStringAsFixed(0)}%'
        : '0%';

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        actionsPadding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    row.medicine.strength.isNotEmpty
                        ? '${row.medicine.name} ${row.medicine.strength}'
                        : row.medicine.name,
                    style: GoogleFonts.outfit(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.x, size: 18, color: AppColors.textSecondary),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
            if (isRx) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFEF4444)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(LucideIcons.alertCircle, size: 13, color: Color(0xFFB91C1C)),
                    const SizedBox(width: 4),
                    Text(
                      'H1 DRUG / PRESCRIPTION REQUIRED',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFFB91C1C),
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(LucideIcons.checkCircle2, size: 13, color: Color(0xFF475569)),
                    const SizedBox(width: 4),
                    Text(
                      'GENERAL MED / NO PRESCRIPTION REQUIRED',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF475569),
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        content: Container(
          width: double.maxFinite,
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Divider(height: 1),
              const SizedBox(height: 12),
              _buildDetailRow('Drug Schedule / Rx', isRx ? 'Schedule H1 (Prescription Required)' : 'General Medicine (No Prescription)'),
              _buildDetailRow('Batch Number', batchNum),
              _buildDetailRow('Expiry Date', expiryStr),
              _buildDetailRow('HSN Code', hsn),
              _buildDetailRow('GST %', gstStr),
              _buildDetailRow('Quantity (Units)', '${row.item.quantity.toInt()} units'),
              _buildDetailRow('Quantity (Sheets)', isSheets ? '$sheetsStr sheets' : '-'),
              _buildDetailRow('Unit Price', currencyFormat.format(row.item.purchasePrice)),
              _buildDetailRow('Sheet Price', isSheets ? currencyFormat.format(row.item.purchasePrice * row.medicine.unitsPerSheet) : '-'),
              const SizedBox(height: 8),
              const Divider(height: 1),
              const SizedBox(height: 8),
              _buildDetailRow('Line Total', currencyFormat.format(row.item.totalAmount), isBold: true, isHighlight: true),
            ],
          ),
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
              child: Text(
                'Close',
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currencyFormat = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 2,
    );
    final dateFormat = DateFormat('dd MMM yyyy');
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      padding: EdgeInsets.fromLTRB(20, 16, 20, math.max(bottomInset, 16)),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(24),
          topRight: Radius.circular(24),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Invoice #${widget.purchase.invoiceNumber}',
                      style: GoogleFonts.outfit(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${dateFormat.format(widget.purchase.purchaseDate)} • ${widget.supplier?.name ?? "Supplier"}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(
                  LucideIcons.x,
                  size: 20,
                  color: AppColors.textSecondary,
                ),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 14),

          Expanded(
            child: FutureBuilder<List<PurchaseItemWithMedicine>>(
              future: widget.db.getPurchaseItemsWithMedicine(
                widget.purchase.id,
              ),
              builder: (ctx, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                final items = snapshot.data ?? [];
                return ListView.builder(
                  physics: const BouncingScrollPhysics(),
                  itemCount: items.length + 2,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          'Purchased Medicines (${items.length})',
                          style: GoogleFonts.outfit(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      );
                    }
                    if (index == items.length + 1) {
                      return Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 16),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(AppRadii.md),
                            border: Border.all(
                              color: AppColors.primaryVibrant.withValues(
                                alpha: 0.3,
                              ),
                            ),
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Total Amount:',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  Text(
                                    currencyFormat.format(
                                      widget.purchase.totalAmount,
                                    ),
                                    style: GoogleFonts.inter(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Amount Paid:',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      color: AppColors.success,
                                    ),
                                  ),
                                  Text(
                                    currencyFormat.format(
                                      widget.purchase.amountPaid,
                                    ),
                                    style: GoogleFonts.inter(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.success,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              const Divider(height: 1),
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Amount Pending:',
                                    style: GoogleFonts.outfit(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    currencyFormat.format(
                                      widget.purchase.amountOwed,
                                    ),
                                    style: GoogleFonts.outfit(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      color: widget.purchase.amountOwed > 0.01
                                          ? AppColors.error
                                          : AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    final row = items[index - 1];
                    final isSheets =
                        row.medicine.soldAs != 'units' &&
                        row.medicine.unitsPerSheet > 1;
                    final numSheets = isSheets
                        ? row.item.quantity / row.medicine.unitsPerSheet
                        : 0.0;
                    final sheetsStr = isSheets
                        ? (numSheets % 1 == 0
                              ? '${numSheets.toInt()}'
                              : numSheets.toStringAsFixed(1))
                        : '-';
                    final expStr = IndianDateFormatter.formatMonthYear(
                      row.item.expiryDate,
                    );
                    final batchStr = row.item.batchNumber.isNotEmpty
                        ? row.item.batchNumber
                        : '-';
                    final medTitle = row.medicine.strength.isNotEmpty
                        ? '${row.medicine.name} ${row.medicine.strength}'
                        : row.medicine.name;

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          onTap: () => _showPurchaseItemDetails(context, row),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(AppRadii.md),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        medTitle,
                                        style: GoogleFonts.outfit(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      currencyFormat.format(
                                        row.item.totalAmount,
                                      ),
                                      style: GoogleFonts.outfit(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.primaryDark,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  isSheets
                                      ? 'Batch: $batchStr • Exp: $expStr\nUnits: ${row.item.quantity.toInt()} • Sheets: $sheetsStr • Unit Price: ${currencyFormat.format(row.item.purchasePrice)} • Sheet Price: ${currencyFormat.format(row.item.purchasePrice * row.medicine.unitsPerSheet)}'
                                      : 'Batch: $batchStr • Exp: $expStr\nUnits: ${row.item.quantity.toInt()} • Sheets: - • Unit Price: ${currencyFormat.format(row.item.purchasePrice)} • Sheet Price: -',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),

          // Actions
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isPrinting ? null : _handlePrint,
              icon: _isPrinting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(LucideIcons.printer, size: 18),
              label: Text(
                _isPrinting ? 'Opening Print Dialog...' : 'Print Receipt',
                style: GoogleFonts.outfit(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _isDownloading ? null : _handleDownload,
              icon: _isDownloading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.download, size: 18),
              label: Text(
                _isDownloading ? 'Downloading...' : 'Download Receipt (PDF)',
                style: GoogleFonts.outfit(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryDark,
                side: const BorderSide(color: AppColors.primary),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------
// EXPLICIT DATE-RANGE DELETION DIALOG
// -------------------------------------------------------------

class _RangeDeleteDialog extends StatefulWidget {
  final bool isSales;
  final DateTime initialStartDate;
  final DateTime initialEndDate;
  final AppDatabase db;
  final VoidCallback onDeleted;

  const _RangeDeleteDialog({
    required this.isSales,
    required this.initialStartDate,
    required this.initialEndDate,
    required this.db,
    required this.onDeleted,
  });

  @override
  State<_RangeDeleteDialog> createState() => _RangeDeleteDialogState();
}

class _RangeDeleteDialogState extends State<_RangeDeleteDialog> {
  late DateTime _delStart;
  late DateTime _delEnd;
  int _recordCount = 0;
  bool _isLoadingCount = true;
  bool _isDeleting = false;

  @override
  void initState() {
    super.initState();
    _delStart = widget.initialStartDate;
    _delEnd = widget.initialEndDate;
    _updateCount();
  }

  Future<void> _updateCount() async {
    setState(() => _isLoadingCount = true);
    final count = widget.isSales
        ? (await widget.db.getSalesForRange(_delStart, _delEnd)).length
        : (await widget.db.getPurchasesForRange(_delStart, _delEnd)).length;
    if (mounted) {
      setState(() {
        _recordCount = count;
        _isLoadingCount = false;
      });
    }
  }

  Future<void> _pickRange() async {
    final picked = await IndianDateFormatter.showIndianDateRangeDialog(
      context: context,
      initialStart: _delStart,
      initialEnd: _delEnd,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null) {
      setState(() {
        _delStart = picked.start;
        _delEnd = picked.end;
      });
      _updateCount();
    }
  }

  Future<void> _executeDelete() async {
    if (_recordCount == 0) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        title: Row(
          children: [
            const Icon(
              LucideIcons.alertOctagon,
              color: AppColors.error,
              size: 24,
            ),
            const SizedBox(width: 8),
            Text(
              'Final Confirmation',
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.w700,
                color: AppColors.error,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Are you absolutely sure you want to permanently delete these records?',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.3),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Permanent Deletion Summary:',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.error,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '• Type: ${widget.isSales ? "Sales Invoices & Line Items" : "Purchase Records & Line Items"}\n• Count: $_recordCount records\n• Date Range: ${IndianDateFormatter.format(_delStart)} to ${IndianDateFormatter.format(_delEnd)}',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: AppColors.error,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'This action is irreversible and cannot be undone.',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.error,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Permanently Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isDeleting = true);
    try {
      final deletedCount = widget.isSales
          ? await widget.db.deleteSalesDataTransaction(_delStart, _delEnd)
          : await widget.db.deletePurchasesDataTransaction(_delStart, _delEnd);
      HapticFeedback.heavyImpact();
      widget.onDeleted();
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Successfully removed $deletedCount ${deletedCount == 1 ? 'record' : 'records'} safely.',
            ),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isDeleting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Delete error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      title: Row(
        children: [
          const Icon(
            LucideIcons.alertTriangle,
            color: AppColors.error,
            size: 24,
          ),
          const SizedBox(width: 8),
          Text(
            'Delete ${widget.isSales ? 'Sales' : 'Purchase'} Records',
            style: GoogleFonts.outfit(
              fontWeight: FontWeight.w700,
              color: AppColors.error,
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Select the explicit date range to delete records:',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),

            // Date Range Selector Card
            InkWell(
              onTap: _isDeleting ? null : _pickRange,
              borderRadius: BorderRadius.circular(AppRadii.md),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(color: AppColors.primary),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Start Date: ${IndianDateFormatter.format(_delStart)}',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'End Date: ${IndianDateFormatter.format(_delEnd)}',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const Icon(
                      LucideIcons.calendar,
                      size: 20,
                      color: AppColors.primary,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Impact Count
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  const Icon(
                    LucideIcons.fileText,
                    size: 16,
                    color: AppColors.textPrimary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _isLoadingCount
                        ? 'Counting matching records...'
                        : '$_recordCount records found to delete',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Safe Pruning Guarantee
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.errorBg,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.3),
                ),
              ),
              child: Text(
                'SAFE PRUNING GUARANTEE:\nThis action only removes historical transaction logs. Medicine profiles, current inventory stock, batches, and supplier records WILL NOT BE AFFECTED.',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.error,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isDeleting ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: (_isDeleting || _isLoadingCount || _recordCount == 0)
              ? null
              : _executeDelete,
          style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
          child: _isDeleting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text('Delete $_recordCount Records'),
        ),
      ],
    );
  }
}
